"""跑步軌跡處理：清除 GPS 飄移、分段（暫停）、距離、坡度、熱量。

手機每 10 秒把新座標批次上傳；後端把所有原始點存起來，每次都從頭重新計算，
所以結果和點的上傳順序、批次大小無關。

一個點的格式：{"lat": float, "lng": float, "acc": float, "t": float(UNIX 秒), "seg": int, "ele"?: float|None}
seg 為分段編號：使用者按暫停再繼續，手機就把 seg + 1，兩段之間不連線、不算距離。
"""
from __future__ import annotations

from collections.abc import Iterable
from dataclasses import dataclass, field
from itertools import groupby

from . import calc
from .elevation import ElevationProvider
from .geo import haversine_m

MAX_ACCURACY_M = 20.0  # 精度比 20 m 差的點不用
MAX_SPEED_M_S = 7.0  # 兩點換算速度超過 7 m/s（約 25 km/h）視為跳點
MIN_STEP_M = 3.0  # 移動不到 3 m 視為原地抖動
REANCHOR_POINTS = 3  # 起點之後連續幾個合理的點都對不上起點，就判定起點錯誤
GRADE_WINDOW_M = 40.0  # 每累積 40 m 水平距離算一次坡度，避免坡度亂跳


@dataclass
class RunStats:
    distance_m: float = 0.0
    duration_s: float = 0.0
    elevation_gain_m: float = 0.0
    kcal: float = 0.0
    route: list[list[list[float]]] = field(default_factory=list)  # 每段一條 [[lat, lng, t], ...]（t 給地圖依配速上色）

    @property
    def distance_km(self) -> float:
        return self.distance_m / 1000


def _step(a: dict, b: dict) -> tuple[float, float]:
    """回傳 (兩點距離 m, 時間差 s)。"""
    return haversine_m(a["lat"], a["lng"], b["lat"], b["lng"]), b["t"] - a["t"]


def clean_segment(points: list[dict]) -> list[dict]:
    """過濾單一分段：精度差、跳點、原地抖動。points 需已依時間排序。

    起點錯誤的處理：手機剛開始定位時，第一個點常是舊的快取位置，可能離真正位置幾百公尺。
    若只跟上一個保留點比速度，後面所有正確的點都會被當成跳點丟掉，距離一直是 0。
    所以把被判成跳點的點另外串起來；若連續 REANCHOR_POINTS 個彼此合理、只有起點對不上，
    就判定是起點錯了，丟掉起點改用這一串。
    """
    kept: list[dict] = []
    pending: list[dict] = []  # 被當成跳點、但彼此之間移動合理的連續點
    for p in points:
        if p.get("acc", 0) > MAX_ACCURACY_M:
            continue
        if not kept:
            kept.append(p)
            continue
        d, dt = _step(kept[-1], p)
        if dt <= 0:
            continue
        if d / dt <= MAX_SPEED_M_S:
            if d >= MIN_STEP_M:
                kept.append(p)
                pending = []
            continue
        # 速度過快：跳點，或者其實是起點錯了
        if pending:
            pd, pdt = _step(pending[-1], p)
            if pdt <= 0 or pd < MIN_STEP_M:
                continue
            if pd / pdt > MAX_SPEED_M_S:
                pending = []
        pending.append(p)
        if len(kept) == 1 and len(pending) >= REANCHOR_POINTS:
            kept, pending = pending, []
    return kept


def split_segments(points: Iterable[dict]) -> list[list[dict]]:
    ordered = sorted(points, key=lambda p: (p.get("seg", 0), p["t"]))
    return [list(g) for _, g in groupby(ordered, key=lambda p: p.get("seg", 0))]


def fill_elevation(points: list[dict], provider: ElevationProvider) -> None:
    """只對還沒有 "ele" 的點查高度，結果直接寫回點上（避免每批重查）。"""
    missing = [p for p in points if "ele" not in p]
    if not missing:
        return
    heights = provider.lookup([(p["lat"], p["lng"]) for p in missing])
    for p, h in zip(missing, heights, strict=True):
        p["ele"] = h


def _run_kcal(speed: float, grade: float, minutes: float, weight_kg: float) -> float:
    """跑步／走路：速度達慢跑門檻用跑步公式，否則走路公式。"""
    return calc.acsm_kcal(speed, grade, minutes, weight_kg, running=calc.is_running_speed(speed))


# 依運動種類選熱量公式（簽名都是 speed_m_min, grade, minutes, weight_kg）
KCAL_FN = {"run": _run_kcal, "cycle": calc.cycling_kcal}


def _segment_kcal(seg: list[dict], weight_kg: float, kcal_fn=_run_kcal) -> tuple[float, float, float]:
    """回傳 (距離 m, 爬升 m, 熱量 kcal)。每累積 GRADE_WINDOW_M 結算一個區塊。"""
    distance = gain = kcal = 0.0
    anchor = seg[0]
    chunk_d = 0.0
    for prev, cur in zip(seg, seg[1:]):
        d = haversine_m(prev["lat"], prev["lng"], cur["lat"], cur["lng"])
        distance += d
        chunk_d += d
        is_last = cur is seg[-1]
        if chunk_d >= GRADE_WINDOW_M or is_last:
            minutes = (cur["t"] - anchor["t"]) / 60
            if minutes > 0 and chunk_d > 0:
                rise = 0.0
                if anchor.get("ele") is not None and cur.get("ele") is not None:
                    rise = cur["ele"] - anchor["ele"]
                grade = rise / chunk_d
                gain += max(rise, 0.0)
                speed = chunk_d / minutes
                kcal += kcal_fn(speed, grade, minutes, weight_kg)
            anchor, chunk_d = cur, 0.0
    return distance, gain, kcal


def compute_run(
    points: list[dict], weight_kg: float, provider: ElevationProvider | None = None, activity_type: str = "run"
) -> RunStats:
    """跑步或騎車（兩者都有 GPS 軌跡）。activity_type 決定用哪個熱量公式。"""
    kcal_fn = KCAL_FN.get(activity_type, _run_kcal)
    stats = RunStats()
    for raw_seg in split_segments(points):
        stats.duration_s += max(raw_seg[-1]["t"] - raw_seg[0]["t"], 0.0)
        seg = clean_segment(raw_seg)
        if len(seg) < 2:
            continue
        if provider is not None:
            fill_elevation(seg, provider)
        d, g, k = _segment_kcal(seg, weight_kg, kcal_fn)
        stats.distance_m += d
        stats.elevation_gain_m += g
        stats.kcal += k
        stats.route.append([[p["lat"], p["lng"], p["t"]] for p in seg])
    return stats
