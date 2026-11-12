import numpy as np
import pytest

from app.services.elevation import ChainProvider, DemGrid, NullProvider
from app.services.geo import haversine_m, twd97_to_wgs84, wgs84_to_twd97

NTHU = (24.7961, 120.9967)  # 清大校園附近
NYCU = (24.7869, 120.9975)  # 交大光復校區附近


def test_central_meridian_on_equator_maps_to_false_easting():
    x, y = wgs84_to_twd97(0.0, 121.0)
    assert x == pytest.approx(250000, abs=1e-6)
    assert y == pytest.approx(0, abs=1e-6)


def test_hsinchu_is_in_expected_twd97_range():
    x, y = wgs84_to_twd97(*NTHU)
    assert 245_000 < x < 252_000
    assert 2_740_000 < y < 2_746_000


@pytest.mark.parametrize("point", [NTHU, NYCU, (25.0330, 121.5654), (22.0, 120.8)])
def test_round_trip_is_sub_centimetre(point):
    lat, lng = twd97_to_wgs84(*wgs84_to_twd97(*point))
    assert haversine_m(lat, lng, *point) < 0.01


def test_projected_distance_matches_haversine():
    # haversine 把地球當正球體，在台灣南北向距離會多估約 0.4%（橢球的子午線曲率半徑較小），
    # 對跑步距離來說可以接受；投影座標用的是 GRS80 橢球，比較準。
    x1, y1 = wgs84_to_twd97(*NTHU)
    x2, y2 = wgs84_to_twd97(*NYCU)
    assert np.hypot(x2 - x1, y2 - y1) == pytest.approx(haversine_m(*NTHU, *NYCU), rel=0.006)


def _grid_around(lat, lng, size=5, cell=20.0):
    """以 (lat, lng) 為中心的小網格，高度 = 東座標相對值 × 0.1（往東 5% 坡）。"""
    cx, cy = wgs84_to_twd97(lat, lng)
    x0, y0 = cx - cell * (size // 2), cy + cell * (size // 2)
    cols = np.arange(size) * cell
    heights = np.tile(50 + cols * 0.05, (size, 1))
    return DemGrid(heights, x0, y0, cell), cx, cy


def test_dem_bilinear_interpolation():
    grid, cx, cy = _grid_around(*NTHU)
    assert grid.height_at_xy(cx, cy) == pytest.approx(52.0)  # 中心格
    assert grid.height_at_xy(cx + 10, cy - 7) == pytest.approx(52.5)  # 格子之間


def test_dem_outside_returns_none_and_nodata_is_ignored():
    grid, cx, cy = _grid_around(*NTHU)
    assert grid.height_at_xy(cx + 1000, cy) is None
    grid.h[2, 2] = np.nan
    assert grid.height_at_xy(cx, cy) is None


def test_dem_lookup_by_latlng():
    grid, *_ = _grid_around(*NTHU)
    assert grid.lookup([NTHU])[0] == pytest.approx(52.0, abs=0.01)


def test_dem_load_from_npz(tmp_path):
    grid, *_ = _grid_around(*NTHU)
    path = tmp_path / "dem.npz"
    np.savez(path, heights=grid.h, x0=grid.x0, y0=grid.y0, cell=grid.cell)
    assert DemGrid.load(path).lookup([NTHU])[0] == pytest.approx(52.0, abs=0.01)


def test_chain_provider_falls_back_only_for_missing_points():
    class Fixed:
        def __init__(self, value):
            self.value, self.calls = value, []

        def lookup(self, coords):
            self.calls.append(list(coords))
            return [self.value if c[0] > 0 else None for c in coords]

    first, second = Fixed(10.0), Fixed(99.0)
    chain = ChainProvider([first, Fixed(None), second])
    assert chain.lookup([(1, 1), (-1, 1)]) == [10.0, None]
    assert second.calls == [[(-1, 1)]]
    assert NullProvider().lookup([(1, 1)]) == [None]
