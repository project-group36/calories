"""沿著真實道路產生測試用的跑步路線（GPX），給模擬器播放或 gps_simulator.py 使用。

路線由 OpenStreetMap 的步行路徑規劃服務（routing.openstreetmap.de，FOSSGIS 提供）算出，
再以固定配速、每 3 秒一點重新取樣。只是「沿著道路」的路線，不是實際跑步紀錄。

用法（在 repo 根目錄）：
  backend\\.venv\\Scripts\\python tools\\test_routes\\make_route.py            # 產生下面 ROUTES 裡全部
  backend\\.venv\\Scripts\\python tools\\test_routes\\make_route.py taipei_daan_park_loop
"""
from __future__ import annotations

import math
import sys
from datetime import datetime, timedelta, timezone
from pathlib import Path

import httpx

OUT = Path(__file__).resolve().parent
API = "https://routing.openstreetmap.de/routed-foot/route/v1/foot/"
SPEED_KMH = 10.0
STEP_S = 3

# 名稱: (說明, 途經點 [(lat, lng), ...])
ROUTES = {
    "taipei_daan_park_loop": ("台北 大安森林公園外圍一圈（平地）",
                              [(25.0332, 121.5329), (25.0334, 121.5378), (25.0283, 121.5378), (25.0285, 121.5330), (25.0332, 121.5329)]),
    "taipei_yangde_climb": ("台北 仰德大道 士林→陽明山（長上坡）", [(25.1050, 121.5310), (25.1360, 121.5410)]),
    "taichung_dakeng_climb": ("台中 大坑 東山路往山區（上坡）", [(24.1750, 120.7180), (24.1790, 120.7470)]),
    "kaohsiung_shoushan_climb": ("高雄 鼓山 萬壽路往壽山（上坡）", [(22.6370, 120.2810), (22.6335, 120.2740)]),
}


def haversine_m(a: tuple[float, float], b: tuple[float, float]) -> float:
    r = 6371008.8
    p1, p2 = math.radians(a[0]), math.radians(b[0])
    dp, dl = p2 - p1, math.radians(b[1] - a[1])
    return 2 * r * math.asin(math.sqrt(math.sin(dp / 2) ** 2 + math.cos(p1) * math.cos(p2) * math.sin(dl / 2) ** 2))


def fetch(waypoints: list[tuple[float, float]]) -> list[tuple[float, float]]:
    coords = ";".join(f"{lng},{lat}" for lat, lng in waypoints)
    r = httpx.get(API + coords, params={"overview": "full", "geometries": "geojson"}, timeout=60,
                  headers={"User-Agent": "calorie-app-test-routes"})
    r.raise_for_status()
    return [(lat, lng) for lng, lat in r.json()["routes"][0]["geometry"]["coordinates"]]


def resample(line: list[tuple[float, float]], step_m: float) -> list[tuple[float, float]]:
    """沿折線每 step_m 公尺取一點。"""
    out, carry = [line[0]], 0.0
    for a, b in zip(line, line[1:]):
        seg = haversine_m(a, b)
        d = step_m - carry
        while d <= seg:
            f = d / seg
            out.append((a[0] + (b[0] - a[0]) * f, a[1] + (b[1] - a[1]) * f))
            d += step_m
        carry = seg - (d - step_m)
    if haversine_m(out[-1], line[-1]) > 1:
        out.append(line[-1])
    return out


def write_gpx(name: str, note: str, pts: list[tuple[float, float]]) -> Path:
    t0 = datetime(2026, 11, 30, 7, 0, tzinfo=timezone.utc)
    rows = "\n".join(
        f'      <trkpt lat="{lat:.6f}" lon="{lng:.6f}"><time>{(t0 + timedelta(seconds=STEP_S * i)).strftime("%Y-%m-%dT%H:%M:%SZ")}</time></trkpt>'
        for i, (lat, lng) in enumerate(pts))
    path = OUT / f"{name}.gpx"
    path.write_text(
        '<?xml version="1.0" encoding="UTF-8"?>\n'
        '<gpx version="1.1" creator="calorie-app test route" xmlns="http://www.topografix.com/GPX/1/1">\n'
        f"  <!-- {note}。路線來自 OpenStreetMap 步行路徑規劃（© OpenStreetMap contributors），"
        f"時速 {SPEED_KMH:g} km、每 {STEP_S} 秒一點。測試用，不是實際跑步紀錄。 -->\n"
        f"  <trk><name>{name}</name><trkseg>\n{rows}\n  </trkseg></trk>\n</gpx>\n", encoding="utf-8")
    return path


def main() -> None:
    names = sys.argv[1:] or list(ROUTES)
    step = SPEED_KMH * 1000 / 3600 * STEP_S
    for name in names:
        note, wps = ROUTES[name]
        pts = resample(fetch(wps), step)
        km = sum(haversine_m(a, b) for a, b in zip(pts, pts[1:])) / 1000
        path = write_gpx(name, note, pts)
        print(f"{name}: {km:.2f} km、{len(pts)} 點、約 {len(pts) * STEP_S / 60:.0f} 分鐘 → {path.name}")


if __name__ == "__main__":
    main()
