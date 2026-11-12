"""用錄好的 GPX 軌跡測試跑步計算，不用真的去跑。

兩種模式：
1. 本機比較（預設）：同一條路線，比較「有坡度修正」「當作平地」「只用步數估算」三種熱量。
   這是報告時展示坡度修正效果用的。
2. 模擬上傳（--server）：照 App 的方式每 10 秒一批打後端 API，印出每批回傳的即時數字。

用法（在 repo 根目錄）：
  backend\\.venv\\Scripts\\python tools\\gps_simulator.py 路線.gpx --weight 52 --height 160 --gender female
  backend\\.venv\\Scripts\\python tools\\gps_simulator.py 路線.gpx --server http://localhost:8000 --username demo --password demo1234
"""
from __future__ import annotations

import argparse
import sys
import xml.etree.ElementTree as ET
from datetime import datetime
from pathlib import Path

import httpx

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "backend"))

from app.services import calc  # noqa: E402
from app.services.elevation import default_provider  # noqa: E402
from app.services.gps import compute_run  # noqa: E402

BATCH_SECONDS = 10


def read_gpx(path: Path) -> list[dict]:
    """讀 GPX 的 trkpt。每個 trkseg 當作一段（暫停）。沒有時間的點以每 5 秒補上。"""
    ns = {"g": "http://www.topografix.com/GPX/1/1"}
    root = ET.parse(path).getroot()
    if not root.tag.endswith("gpx"):
        sys.exit("不是 GPX 檔")
    if "1/0" in root.tag:
        ns = {"g": "http://www.topografix.com/GPX/1/0"}
    points, fallback_t = [], 1_700_000_000.0
    for seg_no, seg in enumerate(root.iterfind(".//g:trkseg", ns)):
        for pt in seg.iterfind("g:trkpt", ns):
            t_el = pt.find("g:time", ns)
            if t_el is not None and t_el.text:
                t = datetime.fromisoformat(t_el.text.replace("Z", "+00:00")).timestamp()
            else:
                fallback_t += 5
                t = fallback_t
            points.append({"lat": float(pt.get("lat")), "lng": float(pt.get("lon")), "acc": 5.0, "t": t, "seg": seg_no})
    if len(points) < 2:
        sys.exit("GPX 中的軌跡點少於 2 個")
    return points


def compare(points: list[dict], weight: float, height: float, gender: str) -> None:
    with_slope = compute_run([dict(p) for p in points], weight, default_provider())
    flat = compute_run([dict(p) for p in points], weight, None)
    steps = int(flat.distance_m / calc.stride_m(gender, height))
    steps_only = calc.walking_kcal_from_steps(steps, gender, height, weight)
    minutes = flat.duration_s / 60
    print(f"距離 {flat.distance_km:.2f} km，時間 {minutes:.1f} 分，累計爬升 {with_slope.elevation_gain_m:.0f} m")
    print(f"  有坡度修正（ACSM + 高度資料）：{with_slope.kcal:6.0f} kcal")
    print(f"  當作平地（ACSM）            ：{flat.kcal:6.0f} kcal")
    print(f"  只用步數估算（約 {steps} 步）  ：{steps_only:6.0f} kcal")
    if flat.kcal:
        print(f"  坡度讓消耗增加 {100 * (with_slope.kcal / flat.kcal - 1):.1f}%")


def simulate(points: list[dict], server: str, username: str, password: str) -> None:
    with httpx.Client(base_url=server, timeout=30) as c:
        r = c.post("/auth/login", json={"username": username, "password": password})
        r.raise_for_status()
        c.headers["Authorization"] = f"Bearer {r.json()['token']}"
        run = c.post("/activities").raise_for_status().json()
        t0 = points[0]["t"]
        batch: list[dict] = []
        for p in points:
            batch.append(p)
            if p["t"] - batch[0]["t"] >= BATCH_SECONDS:
                live = c.post(f"/activities/{run['id']}/points", json={"points": batch}).raise_for_status().json()
                print(f"[{(p['t'] - t0) / 60:5.1f} 分] {live['distance_km']:.2f} km  {live['kcal']:.0f} kcal")
                batch = []
        done = c.post(f"/activities/{run['id']}/finish", json={"points": batch}).raise_for_status().json()
        print(f"結束：{done['distance_km']} km，{done['kcal']} kcal，爬升 {done['elevation_gain_m']} m（id {done['id']}）")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("gpx", type=Path)
    parser.add_argument("--weight", type=float, default=60)
    parser.add_argument("--height", type=float, default=165)
    parser.add_argument("--gender", choices=["male", "female"], default="female")
    parser.add_argument("--server")
    parser.add_argument("--username")
    parser.add_argument("--password")
    args = parser.parse_args()

    points = read_gpx(args.gpx)
    if args.server:
        if not (args.username and args.password):
            sys.exit("--server 模式需要 --username 和 --password")
        simulate(points, args.server, args.username, args.password)
    else:
        compare(points, args.weight, args.height, args.gender)


if __name__ == "__main__":
    main()
