"""tools/ 底下腳本的測試：DTM 裁切、校園食物匯入、GPX 讀取、Demo 資料。"""
from __future__ import annotations

import importlib.util
import sys
from pathlib import Path

import numpy as np
import pytest
from sqlalchemy import func, select

from app.models import Activity, CampusFood, DailySteps, FoodLog, User
from app.services.geo import wgs84_to_twd97

TOOLS = Path(__file__).resolve().parents[2] / "tools"


def load_tool(rel: str):
    path = TOOLS / rel
    spec = importlib.util.spec_from_file_location(path.stem, path)
    module = importlib.util.module_from_spec(spec)
    sys.modules[path.stem] = module
    spec.loader.exec_module(module)
    return module


dem_tool = load_tool("dem/build_campus_dem.py")
food_tool = load_tool("campus_food/import_campus_food.py")
gps_tool = load_tool("gps_simulator.py")
seed_tool = load_tool("seed_demo.py")

NTHU = (24.7961, 120.9967)


# ---------- DTM ----------
def test_bbox_covers_both_campuses():
    xmin, ymin, xmax, ymax = dem_tool.bbox_twd97()
    for lat, lng in [NTHU, (24.7869, 121.0000)]:
        x, y = wgs84_to_twd97(lat, lng)
        assert xmin < x < xmax and ymin < y < ymax


def write_xyz(path: Path, sep: str = " ", header: bool = True, cell: float = 20.0, n: int = 9):
    cx, cy = wgs84_to_twd97(*NTHU)
    x0, y0 = round(cx / cell) * cell - cell * (n // 2), round(cy / cell) * cell + cell * (n // 2)
    lines = ["X Y Z"] if header else []
    for r in range(n):
        for c in range(n):
            x, y = x0 + c * cell, y0 - r * cell
            lines.append(sep.join([f"{x:.1f}", f"{y:.1f}", f"{50 + c * 1.0:.2f}"]))  # 往東每格升 1 m
    lines.append(sep.join(["0", "0", "999"]))  # 範圍外的點要被丟掉
    path.write_text("\n".join(lines), encoding="utf-8")
    return x0, y0


@pytest.mark.parametrize("sep", [" ", ","])
def test_read_xyz_builds_grid(tmp_path, sep):
    f = tmp_path / "dem.xyz"
    x0, y0 = write_xyz(f, sep=sep)
    grid = dem_tool.read_xyz(f, dem_tool.bbox_twd97())
    assert (grid.rows, grid.cols) == (9, 9)
    assert (grid.x0, grid.y0, grid.cell) == (x0, y0, 20.0)
    assert grid.height_at_xy(x0 + 30, y0 - 20) == pytest.approx(51.5)
    assert grid.lookup([NTHU])[0] is not None


def test_read_xyz_merges_tile_folder(tmp_path):
    """內政部「分幅」下載：多個 .grd 圖幅放在同一個資料夾，要合併成一張網格。"""
    whole = tmp_path / "whole.xyz"
    write_xyz(whole, header=False)
    lines = [ln for ln in whole.read_text(encoding="utf-8").splitlines() if not ln.startswith("0 ")]
    tiles = tmp_path / "tiles"
    tiles.mkdir()
    (tiles / "a_dem.grd").write_text("\n".join(lines[:40]), encoding="utf-8")
    (tiles / "b_dem.grd").write_text("\n".join(lines[40:]), encoding="utf-8")
    (tiles / "a_dem.hdr").write_text("青草湖\n95221089\nTWD97[2020]", encoding="utf-8")  # 要被忽略
    (tiles / "manifest.csv").write_text("a_dem.grd\n", encoding="utf-8")
    merged = dem_tool.read_xyz(tiles, dem_tool.bbox_twd97())
    single = dem_tool.read_xyz(whole, dem_tool.bbox_twd97())
    assert np.array_equal(merged.h, single.h)
    assert len(dem_tool.xyz_files(tiles)) == 2


def test_read_xyz_outside_area_exits(tmp_path):
    f = tmp_path / "far.xyz"
    f.write_text("100 100 5\n120 100 6\n", encoding="utf-8")
    with pytest.raises(SystemExit):
        dem_tool.read_xyz(f, dem_tool.bbox_twd97())


def test_dem_main_writes_npz(tmp_path, monkeypatch, capsys):
    src, out = tmp_path / "dem.xyz", tmp_path / "out" / "campus.npz"
    write_xyz(src)
    monkeypatch.setattr(sys, "argv", ["build", str(src), "--out", str(out)])
    dem_tool.main()
    data = np.load(out)
    assert data["heights"].shape == (9, 9)
    assert "已寫入" in capsys.readouterr().out


# ---------- 校園食物 ----------
def write_csv(path: Path, body: str) -> Path:
    path.write_text("campus,store,item,kcal,aliases\n" + body, encoding="utf-8")
    return path


def test_load_csv_ok(tmp_path):
    rows = food_tool.load_csv(write_csv(tmp_path / "f.csv", "NTHU,水木餐廳,雞腿便當,850,雞腿飯|炸雞腿便當\nNYCU,二餐,咖哩飯,720,\n"))
    assert rows[0] == {"campus": "NTHU", "store": "水木餐廳", "item": "雞腿便當", "kcal": 850.0, "aliases": "雞腿飯|炸雞腿便當"}
    assert rows[1]["aliases"] == ""


@pytest.mark.parametrize(
    ("body", "message"),
    [("NTHU,店,品,abc,\n", "kcal 不是數字"), ("NTU,店,品,100,\n", "NTHU 或 NYCU")],
)
def test_load_csv_errors(tmp_path, body, message):
    with pytest.raises(ValueError, match=message):
        food_tool.load_csv(write_csv(tmp_path / "f.csv", body))


def test_load_csv_missing_column(tmp_path):
    f = tmp_path / "f.csv"
    f.write_text("campus,store,item\nNTHU,a,b\n", encoding="utf-8")
    with pytest.raises(ValueError, match="kcal"):
        food_tool.load_csv(f)


def test_check_finds_duplicates_and_suspicious_kcal():
    rows = [
        {"campus": "NTHU", "store": "水木 餐廳", "item": "雞腿便當", "kcal": 850, "aliases": ""},
        {"campus": "NTHU", "store": "水木餐廳", "item": "雞腿便當 ", "kcal": 860, "aliases": ""},
        {"campus": "NTHU", "store": "水木餐廳", "item": "白飯", "kcal": 8166, "aliases": ""},
        {"campus": "NYCU", "store": "第二餐廳 茶壜", "item": "無糖綠茶", "kcal": 0, "aliases": ""},
    ]
    problems = food_tool.check(rows)
    assert any("重複" in p for p in problems)
    assert any("可疑" in p and "白飯" in p for p in problems)
    assert not any("無糖綠茶" in p for p in problems)  # 無糖茶、黑咖啡本來就是 0 kcal


def test_replace_all_and_find(db_session):
    from app.services import campus_food

    rows = [
        {"campus": "NTHU", "store": "水木餐廳", "item": "雞腿便當", "kcal": 850, "aliases": "雞腿飯"},
        {"campus": "NYCU", "store": "二餐 便當", "item": "雞腿便當", "kcal": 800, "aliases": ""},
        {"campus": "NYCU", "store": "二餐", "item": "咖哩飯", "kcal": 720, "aliases": ""},
    ]
    assert campus_food.replace_all(db_session, rows) == 3
    assert campus_food.replace_all(db_session, rows) == 3  # 整批取代，不會重複
    assert db_session.scalar(select(func.count()).select_from(CampusFood)) == 3

    assert campus_food.find(db_session, "雞腿飯", "水木").kcal == 850  # 別名 + 店家
    assert campus_food.find(db_session, "雞腿便當", "二餐").kcal == 800
    assert campus_food.find(db_session, "雞腿便當") is None  # 沒店家又有兩筆，不猜
    assert campus_food.find(db_session, "咖哩飯").kcal == 720  # 全資料庫只有一筆
    assert campus_food.find(db_session, "ｃｕｒｒｙ") is None
    assert campus_food.find(db_session, "") is None


def test_find_store_must_be_on_campus(db_session):
    """有填店家就只在那家校內店找；校外店家不拿校內熱量來套。"""
    from app.services import campus_food

    campus_food.replace_all(db_session, [
        {"campus": "NYCU", "store": "第二餐廳 茶壜", "item": "珍珠奶茶", "kcal": 475.4, "aliases": ""},
        {"campus": "NTHU", "store": "小吃部 麥當勞", "item": "大麥克", "kcal": 602, "aliases": ""},
        {"campus": "NTHU", "store": "水木餐廳 利諍和食", "item": "鮭魚丼", "kcal": 700, "aliases": ""},
    ])
    find = lambda item, store=None: campus_food.find(db_session, item, store)  # noqa: E731
    # 校外店家 → 交給 AI
    assert find("珍珠奶茶", "路邊飲料店") is None
    assert find("珍珠奶茶", "Bubbles N.Y.") is None
    assert find("大麥克", "某某小吃部") is None  # 只有「小吃部」三個字相同不算
    # 校內店家但沒有這個品項 → 不拿別家的
    assert find("珍珠奶茶", "麥當勞") is None
    # 校內店家的各種寫法
    assert find("珍珠奶茶", "茶壜").kcal == 475.4
    assert find("大麥克", "麥當勞").kcal == 602
    assert find("大麥克", "清大麥當勞").kcal == 602
    assert find("大麥克", "小吃部").kcal == 602
    assert find("鮭魚丼", "水木 利諍").kcal == 700
    assert find("鮭魚丼", "水木餐廳 利諍和食").kcal == 700
    # 沒填店家：維持原本規則（全資料庫恰好一筆才用）
    assert find("珍珠奶茶").kcal == 475.4
    assert find("珍珠奶茶", "   ").kcal == 475.4


def test_normalize():
    from app.services.campus_food import normalize

    assert normalize("麥當勞 大麥克（套餐）") == normalize("麥當勞大麥克(套餐)")
    assert normalize("ＡＢＣ") == "abc"
    assert normalize(None) == ""


# ---------- GPX ----------
GPX = """<?xml version="1.0"?>
<gpx version="1.1" xmlns="http://www.topografix.com/GPX/1/1"><trk>
<trkseg>
  <trkpt lat="24.7900" lon="120.9900"><time>2026-11-12T07:00:00Z</time></trkpt>
  <trkpt lat="24.7901" lon="120.9900"><time>2026-11-12T07:00:05Z</time></trkpt>
</trkseg>
<trkseg>
  <trkpt lat="24.7950" lon="120.9900"><time>2026-11-12T07:10:00Z</time></trkpt>
  <trkpt lat="24.7951" lon="120.9900"/>
</trkseg>
</trk></gpx>"""


def test_read_gpx_segments_and_times(tmp_path):
    f = tmp_path / "run.gpx"
    f.write_text(GPX, encoding="utf-8")
    pts = gps_tool.read_gpx(f)
    assert [p["seg"] for p in pts] == [0, 0, 1, 1]
    assert pts[1]["t"] - pts[0]["t"] == 5
    assert pts[0]["lat"] == 24.79 and pts[0]["lng"] == 120.99


def test_read_gpx_rejects_non_gpx(tmp_path):
    f = tmp_path / "x.gpx"
    f.write_text("<kml></kml>", encoding="utf-8")
    with pytest.raises(SystemExit):
        gps_tool.read_gpx(f)


def test_compare_prints_three_estimates(tmp_path, capsys, monkeypatch):
    from tests.conftest import FakeElevation

    monkeypatch.setattr(gps_tool, "default_provider", lambda: FakeElevation(0.05))
    from tests.test_gps import straight_north

    gps_tool.compare(straight_north(), weight=52, height=160, gender="female")
    out = capsys.readouterr().out
    assert "有坡度修正" in out and "當作平地" in out and "只用步數估算" in out
    assert "坡度讓消耗增加" in out


# ---------- Demo 資料 ----------
def test_seed_demo_creates_history(db_session, monkeypatch):
    class _Ctx:
        def __enter__(self):
            return db_session

        def __exit__(self, *a):
            return False

    monkeypatch.setattr(seed_tool, "SessionLocal", _Ctx)
    monkeypatch.setattr(seed_tool, "init_db", lambda: None)
    seed_tool.seed(days=14, username="demo", password="demo1234", reset=False)

    user = db_session.scalar(select(User).where(User.username == "demo"))
    assert user is not None
    assert db_session.scalar(select(func.count()).select_from(DailySteps)) == 14
    assert db_session.scalar(select(func.count()).select_from(FoodLog)) >= 14 * 3
    runs = db_session.scalars(select(Activity)).all()
    assert all(a.status == "finished" and a.kcal > 0 for a in runs)

    with pytest.raises(SystemExit):  # 已存在且沒有 --reset
        seed_tool.seed(days=1, username="demo", password="demo1234", reset=False)
    seed_tool.seed(days=3, username="demo", password="demo1234", reset=True)
    assert db_session.scalar(select(func.count()).select_from(DailySteps)) == 3


def test_loop_route_distance_matches_requested():
    from app.services.gps import compute_run

    pts = seed_tool.loop_route(km=4.0, start_ts=0, pace_min_per_km=6.5, seed=1)
    stats = compute_run(pts, 52)
    assert stats.distance_km == pytest.approx(4.0, rel=0.03)
    assert stats.duration_s == pytest.approx(4.0 * 6.5 * 60, abs=5)
