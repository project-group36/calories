"""騎車的地圖與坡度已是全台範圍：騎車和跑步共用同一條管線
（compute_run 帶 provider，provider 會查全台 20m DTM 圖塊），所以校園以外也有坡度修正。

這裡用組員放的台北仰德大道（士林→陽明山，長上坡）測試路線，確認騎車在校園以外仍抓得到爬升、
而且上坡會多算熱量。地圖底圖是國土測繪中心全台通用電子地圖，跑步騎車共用，不需另外測。
"""
import xml.etree.ElementTree as ET
from pathlib import Path

import pytest

from app.config import BACKEND_DIR
from app.services.elevation import TiledDem
from app.services.gps import compute_run

# 直接指向真實資料夾：conftest 把全域 TAIWAN_DEM_DIR 設成假路徑（其他測試不依賴地形），
# 但這個測試就是要驗證真的全台 DTM，所以自己讀真實圖塊。用絕對路徑，不靠 __file__／cwd。
TAIWAN_DEM = BACKEND_DIR / "data" / "taiwan_dem"
ROUTE = BACKEND_DIR.parent / "tools" / "test_routes" / "taipei_yangde_climb.gpx"
GPX = "{http://www.topografix.com/GPX/1/1}"

pytestmark = pytest.mark.skipif(
    not (TAIWAN_DEM / "index.json").exists() or not ROUTE.exists(),
    reason="需要全台 DTM 圖塊與測試路線",
)


def load_points(path: Path) -> list[dict]:
    """GPX 軌跡點 → compute_run 用的點。每點間隔 3 秒（檔頭註明），時間用索引換算即可。"""
    root = ET.parse(path).getroot()
    pts = []
    for i, tp in enumerate(root.iter(f"{GPX}trkpt")):
        pts.append({"lat": float(tp.get("lat")), "lng": float(tp.get("lon")),
                    "acc": 5.0, "t": i * 3.0, "seg": 0})
    return pts


def test_cycle_gets_slope_off_campus_in_taiwan():
    provider = TiledDem(TAIWAN_DEM)
    assert len(load_points(ROUTE)) > 50

    # 各自用新的點：fill_elevation 會把高度寫回點上，兩次共用同一份會互相汙染
    hill = compute_run(load_points(ROUTE), weight_kg=70, provider=provider, activity_type="cycle")
    flat = compute_run(load_points(ROUTE), weight_kg=70, provider=None, activity_type="cycle")

    assert hill.distance_m > 500
    # 仰德大道是長上坡：全台 DTM 應抓到明顯爬升（校園 DEM 不涵蓋台北）
    assert hill.elevation_gain_m > 30
    assert flat.elevation_gain_m == 0  # 沒有 provider 就沒有坡度
    # 有坡度 → 騎車上坡比當成平地多算熱量
    assert hill.kcal > flat.kcal


def test_taiwan_dem_covers_a_taipei_point():
    # 確認全台圖塊真的查得到台北的高度（不是靠 Open-Meteo 網路備援）
    provider = TiledDem(TAIWAN_DEM)
    (height,) = provider.lookup([(25.137, 121.545)])  # 陽明山一帶
    assert height is not None and height > 100
