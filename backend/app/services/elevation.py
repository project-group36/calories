"""高度查詢。

優先使用內政部 20m DTM（由 tools/dem/build_campus_dem.py 裁出清大、交大範圍，存成 .npz）；
沒有 DTM 檔或座標不在範圍內時，改用 Open-Meteo Elevation API；都不能用時回傳 None（坡度當 0）。
"""
from __future__ import annotations

import logging
from functools import lru_cache
from pathlib import Path
from typing import Protocol

import httpx
import numpy as np

from ..config import settings
from .geo import wgs84_to_twd97

log = logging.getLogger(__name__)

NODATA_THRESHOLD = -1000.0  # DTM 以 -32767 或 NaN 表示海面／無資料


class ElevationProvider(Protocol):
    def lookup(self, coords: list[tuple[float, float]]) -> list[float | None]: ...


class DemGrid:
    """規則網格 DTM。array[row, col]，row 0 在最北邊。座標為 TWD97 TM2。

    x0, y0 是左上角那一格「中心點」的座標，cell 是格距（公尺）。
    """

    def __init__(self, heights: np.ndarray, x0: float, y0: float, cell: float):
        self.h = heights.astype(np.float64)
        self.h[~np.isfinite(self.h) | (self.h < NODATA_THRESHOLD)] = np.nan
        self.x0, self.y0, self.cell = x0, y0, cell
        self.rows, self.cols = self.h.shape

    @classmethod
    def load(cls, path: Path) -> DemGrid:
        data = np.load(path)
        return cls(data["heights"], float(data["x0"]), float(data["y0"]), float(data["cell"]))

    def height_at_xy(self, x: float, y: float) -> float | None:
        """雙線性插值。範圍外或附近有無資料格時回傳 None。"""
        col_f = (x - self.x0) / self.cell
        row_f = (self.y0 - y) / self.cell
        c0, r0 = int(np.floor(col_f)), int(np.floor(row_f))
        if c0 < 0 or r0 < 0 or c0 + 1 >= self.cols or r0 + 1 >= self.rows:
            return None
        dc, dr = col_f - c0, row_f - r0
        q = self.h[r0 : r0 + 2, c0 : c0 + 2]
        if np.isnan(q).any():
            return None
        top = q[0, 0] * (1 - dc) + q[0, 1] * dc
        bottom = q[1, 0] * (1 - dc) + q[1, 1] * dc
        return float(top * (1 - dr) + bottom * dr)

    def lookup(self, coords: list[tuple[float, float]]) -> list[float | None]:
        return [self.height_at_xy(*wgs84_to_twd97(lat, lng)) for lat, lng in coords]


class OpenMeteoProvider:
    """Open-Meteo Elevation API（約 90m 解析度，免 Key）。一次最多 100 點。"""

    URL = "https://api.open-meteo.com/v1/elevation"

    def __init__(self, client: httpx.Client | None = None, timeout: float = 8.0):
        self.client = client or httpx.Client(timeout=timeout)

    def lookup(self, coords: list[tuple[float, float]]) -> list[float | None]:
        out: list[float | None] = []
        for i in range(0, len(coords), 100):
            chunk = coords[i : i + 100]
            try:
                resp = self.client.get(
                    self.URL,
                    params={
                        "latitude": ",".join(f"{lat:.6f}" for lat, _ in chunk),
                        "longitude": ",".join(f"{lng:.6f}" for _, lng in chunk),
                    },
                )
                resp.raise_for_status()
                out.extend(float(v) for v in resp.json()["elevation"])
            except (httpx.HTTPError, KeyError, ValueError) as exc:
                log.warning("Open-Meteo elevation failed: %s", exc)
                out.extend([None] * len(chunk))
        return out


class NullProvider:
    def lookup(self, coords: list[tuple[float, float]]) -> list[float | None]:
        return [None] * len(coords)


class ChainProvider:
    """依序嘗試多個來源，前一個查不到的點才交給下一個。"""

    def __init__(self, providers: list[ElevationProvider]):
        self.providers = providers

    def lookup(self, coords: list[tuple[float, float]]) -> list[float | None]:
        result: list[float | None] = [None] * len(coords)
        for provider in self.providers:
            missing = [i for i, v in enumerate(result) if v is None]
            if not missing:
                break
            found = provider.lookup([coords[i] for i in missing])
            for i, v in zip(missing, found, strict=True):
                result[i] = v
        return result


@lru_cache(maxsize=1)
def default_provider() -> ElevationProvider:
    providers: list[ElevationProvider] = []
    if settings.dem_path.exists():
        providers.append(DemGrid.load(settings.dem_path))
    else:
        log.warning("DEM file not found at %s; using fallback only", settings.dem_path)
    if settings.elevation_fallback == "open-meteo":
        providers.append(OpenMeteoProvider())
    return ChainProvider(providers) if providers else NullProvider()
