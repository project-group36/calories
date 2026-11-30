"""高度查詢，依序嘗試：

1. 全台 20m DTM 圖塊（tools/dem/build_taiwan_dem.py 產生，backend/data/taiwan_dem/）：臺灣本島。
2. 校園 20m DTM（tools/dem/build_campus_dem.py 產生，backend/data/campus_dem.npz）：沒有全台圖塊時的備援。
3. Open-Meteo Elevation API（約 90m）：上面都沒有的地方，例如國外。
都查不到時回傳 None（坡度當 0）。DTM 來源：內政部，政府資料開放授權條款－第1版。
"""
from __future__ import annotations

import logging
import json
import threading
from collections import OrderedDict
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


TILE_NODATA = -32768  # 全台圖塊裡「海面／無資料」的值（int16 最小值）


def encode_tile(meters: np.ndarray) -> np.ndarray:
    """int16 高度（公尺）→ 每列和前一格的差（int16，溢位就讓它繞回）。地形平滑，差值多半很小，壓縮後小很多。"""
    with np.errstate(over="ignore"):
        return np.diff(meters.astype(np.int16), axis=1, prepend=np.int16(0)).astype(np.int16)


def decode_tile(deltas: np.ndarray) -> np.ndarray:
    """encode_tile 的反運算，回傳 float32 高度（無資料為 NaN）。int16 累加同樣會繞回，所以結果和原值完全相同。"""
    meters = np.cumsum(deltas, axis=1, dtype=np.int16)
    out = meters.astype(np.float32)
    out[meters == TILE_NODATA] = np.nan
    return out


class TiledDem:
    """全台 DTM：切成 500×500 格的圖塊，用到哪塊才讀哪塊，最近用過的留在記憶體（每塊約 1 MB）。"""

    def __init__(self, folder: Path, cache_tiles: int = 24):
        meta = json.loads((folder / "index.json").read_text(encoding="utf-8"))
        self.folder = folder
        self.x0, self.y0, self.cell = float(meta["x0"]), float(meta["y0"]), float(meta["cell"])
        self.tile, self.rows, self.cols = int(meta["tile"]), int(meta["rows"]), int(meta["cols"])
        self.available = {(r, c) for r, c in meta["tiles"]}
        self._cache: OrderedDict[tuple[int, int], np.ndarray] = OrderedDict()
        self._cache_tiles = cache_tiles
        self._lock = threading.Lock()  # API 同時處理多個請求，快取要上鎖

    def _tile(self, tr: int, tc: int) -> np.ndarray | None:
        key = (tr, tc)
        if key not in self.available:
            return None  # 整塊都是海，沒有輸出
        with self._lock:
            if key in self._cache:
                self._cache.move_to_end(key)
                return self._cache[key]
            with np.load(self.folder / f"r{tr}_c{tc}.npz") as f:
                data = decode_tile(f["d"])
            self._cache[key] = data
            if len(self._cache) > self._cache_tiles:
                self._cache.popitem(last=False)
            return data

    def cell_value(self, row: int, col: int) -> float:
        """全圖第 row 列、第 col 行那一格的高度；範圍外或無資料是 NaN。"""
        if not (0 <= row < self.rows and 0 <= col < self.cols):
            return float("nan")
        data = self._tile(row // self.tile, col // self.tile)
        return float("nan") if data is None else float(data[row % self.tile, col % self.tile])

    def height_at_xy(self, x: float, y: float) -> float | None:
        """雙線性插值（四個角可能分屬不同圖塊）。範圍外或附近有無資料格時回傳 None。"""
        col_f = (x - self.x0) / self.cell
        row_f = (self.y0 - y) / self.cell
        c0, r0 = int(np.floor(col_f)), int(np.floor(row_f))
        q = [[self.cell_value(r0 + i, c0 + j) for j in (0, 1)] for i in (0, 1)]
        if any(np.isnan(v) for row in q for v in row):
            return None
        dc, dr = col_f - c0, row_f - r0
        top = q[0][0] * (1 - dc) + q[0][1] * dc
        bottom = q[1][0] * (1 - dc) + q[1][1] * dc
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
    if (settings.taiwan_dem_dir / "index.json").exists():
        providers.append(TiledDem(settings.taiwan_dem_dir))
    else:
        log.warning("Taiwan DEM tiles not found at %s", settings.taiwan_dem_dir)
    if settings.dem_path.exists():
        providers.append(DemGrid.load(settings.dem_path))
    else:
        log.warning("DEM file not found at %s; using fallback only", settings.dem_path)
    if settings.elevation_fallback == "open-meteo":
        providers.append(OpenMeteoProvider())
    return ChainProvider(providers) if providers else NullProvider()
