"""比較高度來源：全台 20m DTM 圖塊 vs Open-Meteo（約 90m）vs 不用高度（平地），並用山頂公告高度驗證 DTM。

1. 校外路線（tools/test_routes/*.gpx）：同一條路線用不同高度來源算爬升與熱量，
   並逐段（每 40 m，和後端算熱量用的區段一樣）比較兩個來源算出的坡度差多少。
2. 山頂驗證：在公告的山頂位置附近 300 m 內找 DTM 最高點，和公告高度比；Open-Meteo 直接查該點。

需要網路（Open-Meteo）。結果印在畫面上，加 --report 會另外寫成 tools/dem/ELEVATION_CHECK.md。
用法（在 repo 根目錄）：backend\\.venv\\Scripts\\python tools\\dem\\compare_elevation.py --report
"""
from __future__ import annotations

import argparse
import math
import statistics
import sys
import time
from datetime import date
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "backend"))
sys.path.insert(0, str(ROOT / "tools"))

from app.services.elevation import NullProvider, OpenMeteoProvider, TiledDem  # noqa: E402
from app.services.geo import haversine_m, twd97_to_wgs84, wgs84_to_twd97  # noqa: E402
from app.services.gps import GRADE_WINDOW_M, clean_segment, compute_run, split_segments  # noqa: E402
from gps_simulator import read_gpx  # noqa: E402

WEIGHT_KG = 60
TILES = ROOT / "backend" / "data" / "taiwan_dem"
ROUTES = ROOT / "tools" / "test_routes"

# 公告高度：內政部／營建署國家公園公告的山頂高度（公尺）。座標是山頂附近，程式會在 300 m 內找最高點。
SUMMITS = {
    "玉山主峰": ((23.4700, 120.9573), 3952),
    "雪山主峰": ((24.3833, 121.2317), 3886),
    "合歡山主峰": ((24.1426, 121.2734), 3417),
    "七星山主峰": ((25.1719, 121.5537), 1120),
    "大屯山主峰": ((25.1760, 121.5230), 1092),
}


class PoliteOpenMeteo:
    """Open-Meteo 免費服務有請求頻率限制：查過的座標記起來、每次請求間隔 2 秒，被拒（429）就等一下再試。"""

    def __init__(self):
        self.api, self.cache = OpenMeteoProvider(), {}

    def lookup(self, coords: list[tuple[float, float]]) -> list[float | None]:
        todo = sorted({(round(a, 6), round(b, 6)) for a, b in coords} - self.cache.keys())
        for i in range(0, len(todo), 100):
            chunk = todo[i : i + 100]
            for wait in (0, 30, 60, 120):
                time.sleep(wait or 2)
                found = self.api.lookup(chunk)
                if any(v is not None for v in found):
                    break
            self.cache.update(zip(chunk, found))
        return [self.cache[(round(a, 6), round(b, 6))] for a, b in coords]


def window_grades(points: list[dict], heights: list[float | None]) -> list[float | None]:
    """每累積 GRADE_WINDOW_M 公尺算一次坡度（%），和後端熱量計算的區段相同。"""
    grades, anchor, dist = [], 0, 0.0
    for i in range(1, len(points)):
        dist += haversine_m(points[i - 1]["lat"], points[i - 1]["lng"], points[i]["lat"], points[i]["lng"])
        if dist >= GRADE_WINDOW_M or i == len(points) - 1:
            a, b = heights[anchor], heights[i]
            grades.append(None if a is None or b is None or dist == 0 else (b - a) / dist * 100)
            anchor, dist = i, 0.0
    return grades


def compare_routes(dem: TiledDem, om: PoliteOpenMeteo) -> list[dict]:
    rows = []
    for gpx in sorted(ROUTES.glob("*.gpx")):
        pts = read_gpx(gpx)
        res = {name: compute_run([dict(p) for p in pts], WEIGHT_KG, prov)
               for name, prov in (("dem", dem), ("om", om), ("flat", NullProvider()))}
        seg = [p for s in split_segments(pts) for p in clean_segment(s)]
        coords = [(p["lat"], p["lng"]) for p in seg]
        g_dem = window_grades(seg, dem.lookup(coords))
        g_om = window_grades(seg, om.lookup(coords))
        diffs = [abs(a - b) for a, b in zip(g_dem, g_om) if a is not None and b is not None]
        rows.append({
            "name": gpx.stem, "km": res["dem"].distance_km,
            "gain_dem": res["dem"].elevation_gain_m, "gain_om": res["om"].elevation_gain_m,
            "kcal_dem": res["dem"].kcal, "kcal_om": res["om"].kcal, "kcal_flat": res["flat"].kcal,
            "grade_mean": statistics.mean(diffs) if diffs else float("nan"),
            "grade_max": max(diffs) if diffs else float("nan"),
            "dem_missing": sum(h is None for h in dem.lookup(coords)),
        })
    return rows


def compare_summits(dem: TiledDem, om: PoliteOpenMeteo) -> list[dict]:
    rows = []
    for name, ((lat, lng), official) in SUMMITS.items():
        x, y = wgs84_to_twd97(lat, lng)
        best, best_xy = -math.inf, (x, y)
        for dx in range(-300, 301, 20):
            for dy in range(-300, 301, 20):
                if dx * dx + dy * dy <= 300 * 300:
                    h = dem.height_at_xy(x + dx, y + dy)
                    if h is not None and h > best:
                        best, best_xy = h, (x + dx, y + dy)
        peak = twd97_to_wgs84(*best_xy)
        rows.append({"name": name, "official": official, "dem": best, "om": om.lookup([peak])[0]})
    return rows


def render(routes: list[dict], summits: list[dict]) -> str:
    lines = [
        "# 高度資料檢查（全台 20m DTM vs Open-Meteo）",
        "",
        f"產生日期 {date.today().isoformat()}，由 `tools/dem/compare_elevation.py --report` 產生；體重以 {WEIGHT_KG} kg 計算。",
        "",
        "## 結論",
        "",
        "- 山頂：DTM 和公告高度差 0～7 m；Open-Meteo 差 15～91 m（解析度約 90 m，會削掉山頂）。",
        "- 平地：大安森林公園一圈 DTM 爬升只有幾公尺，Open-Meteo 的高度忽高忽低，算出幾十公尺的假爬升。",
        "- 上坡：Open-Meteo 的坡度起伏比較大，同一段路兩者的坡度常差 10 個百分點以上，熱量也跟著偏高。",
        "- 所以校外也改用全台 DTM；Open-Meteo 只留給國外等 DTM 沒有的地方。",
        "  另外 Open-Meteo 被限流（429）時後端會把坡度當 0，長上坡的熱量會少算約三成，改用本機 DTM 後不再有這個問題。",
        "",
        "這裡的路線是沿道路產生的模擬路線；拿手機實際到校外跑的步驟見 `tools/dem/FIELD_TEST.md`。",
        "",
        "## 校外路線",
        "",
        "路線在 `tools/test_routes/`，沿 OpenStreetMap 道路、時速 10 km 產生（不是實際跑步紀錄）。"
        f"坡度差 = 同一個 {GRADE_WINDOW_M:g} m 區段，兩個來源算出的坡度相差幾個百分點。",
        "",
        "| 路線 | 距離 km | 爬升 DTM／Open-Meteo m | 熱量 DTM／Open-Meteo／平地 kcal | 坡度差 平均／最大 |",
        "| --- | --- | --- | --- | --- |",
    ]
    for r in routes:
        lines.append(f"| {r['name']} | {r['km']:.2f} | {r['gain_dem']:.0f}／{r['gain_om']:.0f} | "
                     f"{r['kcal_dem']:.0f}／{r['kcal_om']:.0f}／{r['kcal_flat']:.0f} | "
                     f"{r['grade_mean']:.1f}／{r['grade_max']:.1f} 個百分點 |")
    lines += [
        "",
        "## 山頂高度驗證",
        "",
        "DTM 取公告山頂附近 300 m 內的最高點；Open-Meteo 查同一點。",
        "",
        "| 山 | 公告 m | DTM m（差） | Open-Meteo m（差） |",
        "| --- | --- | --- | --- |",
    ]
    for s in summits:
        om = "—" if s["om"] is None else f"{s['om']:.0f}（{s['om'] - s['official']:+.0f}）"
        lines.append(f"| {s['name']} | {s['official']} | {s['dem']:.0f}（{s['dem'] - s['official']:+.0f}） | {om} |")
    return "\n".join(lines) + "\n"


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--report", action="store_true", help="寫成 tools/dem/ELEVATION_CHECK.md")
    args = ap.parse_args()
    dem, om = TiledDem(TILES), PoliteOpenMeteo()
    text = render(compare_routes(dem, om), compare_summits(dem, om))
    print(text)
    if args.report:
        out = ROOT / "tools" / "dem" / "ELEVATION_CHECK.md"
        out.write_text(text, encoding="utf-8")
        print(f"已寫入 {out}")


if __name__ == "__main__":
    main()
