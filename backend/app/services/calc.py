"""所有熱量相關公式。純函式，不依賴 FastAPI 或資料庫，方便單獨測試。

避免重複計算的原則：
- 基礎代謝（BMR）不乘活動係數，活動全部靠步數與運動紀錄另外計算。
- 步數熱量與運動熱量都用「淨消耗」，不含靜止時本來就會消耗的部分（已算在 BMR 裡）。
- 跑步期間計步器也在數，所以當天步數要扣掉跑步期間的步數。
"""
from __future__ import annotations

from datetime import date

KCAL_PER_LITER_O2 = 5.0
RUN_REFERENCE_SPEED_M_MIN = 8000 / 60  # 「≈ 跑幾公里」用時速 8 km 平地慢跑換算


def age_from_birthday(birthday: date, today: date) -> int:
    before_birthday = (today.month, today.day) < (birthday.month, birthday.day)
    return today.year - birthday.year - int(before_birthday)


def bmr_mifflin(gender: str, weight_kg: float, height_cm: float, age: int) -> float:
    """Mifflin-St Jeor 基礎代謝（kcal/天）。"""
    base = 10 * weight_kg + 6.25 * height_cm - 5 * age
    return base + 5 if gender == "male" else base - 161


def bmi(weight_kg: float, height_cm: float) -> float:
    return weight_kg / (height_cm / 100) ** 2


def bmi_category(value: float) -> str:
    """衛福部國健署成人 BMI 分級。"""
    if value < 18.5:
        return "過輕"
    if value < 24:
        return "正常範圍"
    if value < 27:
        return "過重"
    return "肥胖"


def stride_m(gender: str, height_cm: float) -> float:
    """步長估計（公尺）。"""
    return height_cm * (0.415 if gender == "male" else 0.413) / 100


def steps_distance_km(steps: int, gender: str, height_cm: float) -> float:
    return max(steps, 0) * stride_m(gender, height_cm) / 1000


def walking_kcal_from_steps(steps: int, gender: str, height_cm: float, weight_kg: float) -> float:
    """平地走路淨消耗：約 0.5 kcal × 體重 × 公里。"""
    return 0.5 * weight_kg * steps_distance_km(steps, gender, height_cm)


def acsm_net_vo2(speed_m_min: float, grade: float, running: bool) -> float:
    """ACSM 代謝公式的淨攝氧量（ml/kg/min），不含靜止的 3.5。下坡視為 0。"""
    grade = max(grade, 0.0)
    if running:
        return 0.2 * speed_m_min + 0.9 * speed_m_min * grade
    return 0.1 * speed_m_min + 1.8 * speed_m_min * grade


def acsm_kcal(speed_m_min: float, grade: float, minutes: float, weight_kg: float, running: bool = True) -> float:
    vo2 = acsm_net_vo2(speed_m_min, grade, running)
    return vo2 * weight_kg / 1000 * KCAL_PER_LITER_O2 * max(minutes, 0.0)


def is_running_speed(speed_m_min: float) -> bool:
    """ACSM 建議：時速約 8 km 以上用跑步公式，以下用走路公式。"""
    return speed_m_min >= 134


def run_kcal_per_km(weight_kg: float) -> float:
    """平地慢跑每公里淨消耗，約等於體重（kcal）。"""
    minutes_per_km = 1000 / RUN_REFERENCE_SPEED_M_MIN
    return acsm_kcal(RUN_REFERENCE_SPEED_M_MIN, 0.0, minutes_per_km, weight_kg, running=True)


def equivalent_run_km(net_kcal: float, weight_kg: float) -> float:
    """淨熱量為正時，大約要跑幾公里才消耗完。淨熱量 ≤ 0 回傳 0。"""
    if net_kcal <= 0 or weight_kg <= 0:
        return 0.0
    return net_kcal / run_kcal_per_km(weight_kg)


SWEETNESS_RATIO = {"無糖": 0.0, "微糖": 0.3, "半糖": 0.5, "少糖": 0.7, "全糖": 1.0}


def drink_kcal(base_kcal: float, sugar_kcal_full: float, sweetness: str | None) -> float:
    """飲料熱量 = 不含添加糖的熱量 + 全糖添加糖熱量 × 甜度比例。甜度未知時以全糖計。"""
    ratio = SWEETNESS_RATIO.get(sweetness or "全糖", 1.0)
    return base_kcal + sugar_kcal_full * ratio
