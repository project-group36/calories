"""飲食建議：彙整近 7 天的飲食與收支，交給 Gemini 產生具體建議。

只送統計數字和品名給 AI，不送個資。分析由使用者在設定頁手動觸發（省 API 額度）；
同一份資料會走 Gemini 端的快取，不重複呼叫。
"""
from __future__ import annotations

from collections import Counter
from datetime import date, timedelta

from pydantic import BaseModel, Field
from sqlalchemy import select
from sqlalchemy.orm import Session

from ..models import FoodLog, User
from ..timeutil import day_bounds_utc, local_today, to_local
from .ledger import compute_days, daily_bmr, profile_complete

WINDOW_DAYS = 7


class DietAdvice(BaseModel):
    """Gemini 回傳的結構化建議（繁體中文）。"""

    overview: str = Field(description="一句話總評這週的飲食狀況")
    suggestions: list[str] = Field(description="2 到 4 條具體、可執行的建議")
    cautions: list[str] = Field(default_factory=list, description="0 到 3 條要特別注意的地方")


class DietStats(BaseModel):
    """近 7 天的統計（也回給 App 顯示數字）。"""

    days: int
    logged_days: int  # 有攝取紀錄的天數
    avg_intake: int
    avg_burn: int
    avg_net: int
    top_foods: list[str]  # 最常吃的品項
    food_entries: int  # 這週攝取筆數


class NoDietData(Exception):
    """近 7 天沒有任何攝取紀錄，無法分析。"""


def build_stats(db: Session, user: User, today: date | None = None) -> tuple[DietStats, list[FoodLog]]:
    today = today or local_today()
    start = today - timedelta(days=WINDOW_DAYS - 1)  # 含今天往前 7 天
    days = [d for d in compute_days(db, user, start, today) if not d.future]
    logged = [d for d in days if d.intake > 0]
    n = len(days) or 1
    lo, _ = day_bounds_utc(start)
    _, hi = day_bounds_utc(today)
    foods = list(db.scalars(
        select(FoodLog).where(FoodLog.user_id == user.id, FoodLog.eaten_at >= lo, FoodLog.eaten_at < hi)
    ))
    top = [name for name, _ in Counter(f.name for f in foods).most_common(5)]
    stats = DietStats(
        days=WINDOW_DAYS,
        logged_days=len(logged),
        avg_intake=round(sum(d.intake for d in days) / n),
        avg_burn=round(sum(d.burn for d in days) / n),
        avg_net=round(sum(d.net for d in days) / n),
        top_foods=top,
        food_entries=len(foods),
    )
    return stats, foods


def build_prompt(user: User, stats: DietStats, foods: list[FoodLog], today: date) -> str:
    who = []
    if user.gender:
        who.append("男性" if user.gender == "male" else "女性")
    if profile_complete(user):
        who.append(f"基礎代謝約 {round(daily_bmr(user, today))} kcal/天")
    profile = "、".join(who) if who else "未填完整個人資料"

    # 每天的品項清單（只給品名和熱量）
    by_day: dict[date, list[str]] = {}
    for f in foods:
        d = to_local(f.eaten_at).date()
        by_day.setdefault(d, []).append(f"{f.name}({round(f.kcal)})")
    day_lines = [f"{d.month}/{d.day}：" + "、".join(items) for d, items in sorted(by_day.items())]
    diary = "\n".join(day_lines) if day_lines else "（沒有紀錄）"

    return (
        "你是一位友善的營養師，請根據以下使用者近一週的飲食紀錄，用繁體中文給出具體、可執行的建議。\n"
        "請務必根據實際吃的品項給建議（例如點名高糖飲料、油炸、蔬菜不足等），不要講空泛的話。\n"
        "語氣鼓勵、不批評，這是估計值僅供參考、不是醫療診斷。\n\n"
        f"使用者：{profile}\n"
        f"近 {stats.days} 天：平均每日攝取 {stats.avg_intake} kcal、平均每日消耗 {stats.avg_burn} kcal、"
        f"平均每日淨熱量 {stats.avg_net} kcal（正為盈餘、負為赤字）；有記錄飲食的天數 {stats.logged_days} 天。\n"
        f"每日吃的品項（括號內為大卡）：\n{diary}\n\n"
        "請輸出：overview 一句總評；suggestions 2～4 條具體建議；cautions 0～3 條要注意的地方。"
    )


def generate_advice(
    recognizer, db: Session, user: User, today: date | None = None
) -> tuple[DietStats, DietAdvice]:
    today = today or local_today()
    stats, foods = build_stats(db, user, today)
    if stats.logged_days == 0:
        raise NoDietData
    advice = recognizer.complete_json(build_prompt(user, stats, foods, today), DietAdvice)
    return stats, advice
