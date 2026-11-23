"""⑪ 公式列表的內容。由後端提供，App 只負責顯示，公式修改時不用重新發布 App。"""
from __future__ import annotations

from .gps import GRADE_WINDOW_M, MAX_ACCURACY_M, MAX_SPEED_M_S

FORMULAS: list[dict] = [
    {
        "title": "BMI",
        "formula": "BMI = 體重(kg) ÷ 身高(m)²",
        "note": "成人分級（國健署）：< 18.5 過輕、18.5–24 正常、24–27 過重、≥ 27 肥胖。",
    },
    {
        "title": "基礎代謝（Mifflin-St Jeor）",
        "formula": "男 = 10W + 6.25H − 5A + 5\n女 = 10W + 6.25H − 5A − 161",
        "note": "W 體重 kg、H 身高 cm、A 年齡（由生日換算）。首頁依今天已經過的時間比例累加（建立帳號當天從註冊那一刻起算）。"
        "不乘活動係數，活動消耗由步數與跑步另外計算，避免重複。",
    },
    {
        "title": "步數熱量",
        "formula": "距離(km) = 步數 × 身高 × 0.413（女）／0.415（男）\n熱量 = 0.5 × 體重(kg) × 距離(km)",
        "note": "跑步期間的步數會從當天步數扣除，因為已經算在跑步熱量裡。",
    },
    {
        "title": "跑步熱量（ACSM，含坡度）",
        "formula": "VO₂ = 0.2v + 0.9v × 坡度（跑）\nVO₂ = 0.1v + 1.8v × 坡度（走）\nkcal = VO₂ × 體重 ÷ 1000 × 5 × 分鐘",
        "note": f"v 為速度（公尺／分鐘），時速 8 km 以上用跑步公式。每 {GRADE_WINDOW_M:g} 公尺算一次坡度，"
        "高度由內政部 20 公尺數值地形模型（DTM）查詢，下坡以 0 計。"
        "使用淨攝氧量（不含靜止的 3.5），避免和基礎代謝重複。",
    },
    {
        "title": "GPS 軌跡清理",
        "formula": f"精度 > {MAX_ACCURACY_M:g} m 的點不用；兩點速度 > {MAX_SPEED_M_S:g} m/s 視為跳點；移動 < 3 m 視為原地抖動",
        "note": "暫停後的軌跡另成一段，前後兩段之間不計距離。",
    },
    {
        "title": "約要跑幾公里才消耗完",
        "formula": "公里數 = 淨熱量 ÷ 每公里消耗\n每公里消耗 ≈ 體重(kg) kcal（時速 8 km 平地慢跑）",
        "note": "只在淨熱量為正時顯示。",
    },
    {
        "title": "說明",
        "formula": "",
        "note": "本 App 的數字皆為估計值，僅供參考，不是醫療建議。",
    },
]
