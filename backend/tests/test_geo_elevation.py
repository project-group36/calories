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


# 本島四極：富貴角、鵝鑾鼻、三貂角、國聖港燈塔
TAIWAN_EXTREMES = [(25.2972, 121.5380), (21.9020, 120.8520), (25.0084, 121.9990), (23.1010, 120.0350)]


@pytest.mark.parametrize("point", [NTHU, NYCU, (25.0330, 121.5654), (22.0, 120.8), *TAIWAN_EXTREMES])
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


# ── 全台 DTM 圖塊 ──
from app.services.elevation import TILE_NODATA, TiledDem, decode_tile, encode_tile  # noqa: E402


def test_tile_encoding_round_trips_including_nodata_and_extremes():
    m = np.array([[TILE_NODATA, 3952, -5, TILE_NODATA], [0, 1, TILE_NODATA, 32767]], dtype=np.int16)
    out = decode_tile(encode_tile(m))
    assert np.isnan(out[0, 0]) and np.isnan(out[0, 3]) and np.isnan(out[1, 2])
    assert out[0, 1] == 3952 and out[0, 2] == -5 and out[1, 1] == 1 and out[1, 3] == 32767


def _write_tiles(folder, plane, tile, missing=()):
    """把一張高度圖切成 tile×tile 的圖塊寫進 folder（missing 裡的圖塊當成整塊是海，不輸出）。"""
    import json

    rows, cols = plane.shape
    tiles = []
    for tr in range(0, rows // tile):
        for tc in range(0, cols // tile):
            if (tr, tc) in missing:
                continue
            block = plane[tr * tile:(tr + 1) * tile, tc * tile:(tc + 1) * tile].astype(np.int16)
            np.savez_compressed(folder / f"r{tr}_c{tc}.npz", d=encode_tile(block))
            tiles.append([tr, tc])
    x0, y0 = wgs84_to_twd97(*NTHU)
    (folder / "index.json").write_text(json.dumps(
        {"x0": x0, "y0": y0, "cell": 20.0, "tile": tile, "rows": rows, "cols": cols, "tiles": tiles}))
    return x0, y0


def test_tiled_dem_interpolates_across_tile_borders(tmp_path):
    rows = cols = 6
    plane = np.add.outer(10 * np.arange(rows), np.arange(cols))  # 高度 = 10×列 + 行
    x0, y0 = _write_tiles(tmp_path, plane, tile=3)
    dem = TiledDem(tmp_path, cache_tiles=2)
    # 第 2.5 列、第 2.5 行：四個角分屬四個圖塊
    assert dem.height_at_xy(x0 + 2.5 * 20, y0 - 2.5 * 20) == pytest.approx(27.5)
    assert dem.cell_value(4, 5) == 45
    assert dem.height_at_xy(x0 - 1, y0) is None  # 範圍外


def test_tiled_dem_missing_tile_is_none(tmp_path):
    plane = np.full((6, 6), 100)
    x0, y0 = _write_tiles(tmp_path, plane, tile=3, missing={(1, 1)})
    dem = TiledDem(tmp_path)
    assert dem.height_at_xy(x0 + 20, y0 - 20) == pytest.approx(100)
    assert dem.height_at_xy(x0 + 4 * 20, y0 - 4 * 20) is None  # 落在缺的圖塊（海）


def test_real_taiwan_tiles_match_campus_grid():
    from app.config import BACKEND_DIR

    data = BACKEND_DIR / "data"  # 直接用 repo 裡的檔案（conftest 為了其他測試把設定指到不存在的路徑）
    if not (data / "taiwan_dem" / "index.json").exists() or not (data / "campus_dem.npz").exists():
        pytest.skip("沒有全台圖塊或校園 DTM 檔")
    tw, campus = TiledDem(data / "taiwan_dem"), DemGrid.load(data / "campus_dem.npz")
    for p in (NTHU, NYCU, (24.7880, 120.9905)):
        assert tw.lookup([p])[0] == pytest.approx(campus.lookup([p])[0], abs=0.6)  # 只差四捨五入到 1 m
    assert tw.lookup([(24.5, 119.9)]) == [None]  # 台灣海峽
