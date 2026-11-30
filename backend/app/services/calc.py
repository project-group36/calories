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


# ---------- 腳踏車 ----------
# 騎車省力，不適用跑步的 ACSM 公式；改用運動界通用的 MET 法
# （Compendium of Physical Activities，依速度分級）。
BIKE_WEIGHT_KG = 8.0  # 連人帶車估一台約 8 kg，用於爬坡做功
GRAVITY = 9.81
JOULE_PER_KCAL = 4184.0
CYCLING_EFFICIENCY = 0.24  # 騎車把代謝能轉成前進／爬升的效率約 24%


def cycling_met(speed_m_min: float) -> float:
    """依騎乘速度查 MET。速度為每分鐘公尺，換成時速後分級。"""
    kmh = speed_m_min * 60 / 1000
    if kmh < 16:
        return 4.0
    if kmh < 19:
        return 6.8
    if kmh < 22:
        return 8.0
    if kmh < 25:
        return 10.0
    if kmh < 30:
        return 12.0
    return 15.8


def cycling_kcal(speed_m_min: float, grade: float, minutes: float, weight_kg: float) -> float:
    """騎車淨消耗 = 速度 MET 的基礎消耗 + 上坡抬升做功。

    和跑步一樣下坡不加分（grade 取正）。簽名與 acsm_kcal 相同，方便依運動種類替換。
    """
    minutes = max(minutes, 0.0)
    base = cycling_met(speed_m_min) * weight_kg * (minutes / 60)
    rise = max(grade, 0.0) * speed_m_min * minutes  # 這段爬升高度 = 坡度 × 水平距離
    hill = (weight_kg + BIKE_WEIGHT_KG) * GRAVITY * rise / JOULE_PER_KCAL / CYCLING_EFFICIENCY
    return base + hill


# ---------- 游泳 ----------
# 沒有 GPS。強度只決定 MET（用力程度），所以「游越用力熱量越多」符合直覺；
# 總距離（必填）用來估「實際游了多久」（休息沒有距離，自然排除），用一個固定的游泳均速換算。
SWIM_MET: dict[str, float] = {
    "light": 6.0,      # 輕鬆：慢、換氣多
    "moderate": 8.3,   # 中等：穩定持續
    "vigorous": 9.8,   # 激烈：用力快游
}
SWIM_PACE_M_MIN = 35.0  # 一般游泳均速，只用來把距離換成實際游泳時間


def swim_kcal(intensity: str, distance_m: float, elapsed_s: float, weight_kg: float) -> float:
    """游泳淨消耗 = MET × 體重 × 實際游泳時間。

    實際時間 = 距離 ÷ 均速，上限為碼表總時間（避免亂填超大距離；休息沒有距離，自然排除）。
    距離為必填（App 與 API 都會擋）；若傳入非正值則以 0 計。
    """
    met = SWIM_MET.get(intensity, SWIM_MET["moderate"])
    elapsed_min = max(elapsed_s, 0.0) / 60
    active_min = min(max(distance_m, 0.0) / SWIM_PACE_M_MIN, elapsed_min)
    return met * weight_kg * (active_min / 60)


# ---------- 首頁「還要運動多少才消耗完」----------
# 淨熱量為正（攝取 > 消耗）時，換算成各種運動大約要做多少。淨熱量 ≤ 0 一律回傳 0。
CYCLE_REFERENCE_SPEED_KMH = 20.0  # 平地一般騎乘速度，對應 MET 8.0


def equivalent_cycle_km(net_kcal: float, weight_kg: float) -> float:
    """大約要騎幾公里（以平地一般速度估）。"""
    if net_kcal <= 0 or weight_kg <= 0:
        return 0.0
    met = cycling_met(CYCLE_REFERENCE_SPEED_KMH * 1000 / 60)
    kcal_per_km = met * weight_kg / CYCLE_REFERENCE_SPEED_KMH  # MET×體重=每小時；除以時速=每公里
    return net_kcal / kcal_per_km


def equivalent_swim_minutes(net_kcal: float, weight_kg: float, intensity: str) -> float:
    """某強度下，大約要游幾分鐘。"""
    if net_kcal <= 0 or weight_kg <= 0:
        return 0.0
    met = SWIM_MET.get(intensity, SWIM_MET["moderate"])
    return net_kcal / (met * weight_kg) * 60


SWEETNESS_RATIO = {"無糖": 0.0, "微糖": 0.3, "半糖": 0.5, "少糖": 0.7, "全糖": 1.0}


def drink_kcal(base_kcal: float, sugar_kcal_full: float, sweetness: str | None) -> float:
    """飲料熱量 = 不含添加糖的熱量 + 全糖添加糖熱量 × 甜度比例。甜度未知時以全糖計。"""
    ratio = SWEETNESS_RATIO.get(sweetness or "全糖", 1.0)
    return base_kcal + sugar_kcal_full * ratio
