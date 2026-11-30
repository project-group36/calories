"""每日熱量收支計算（首頁 ① 與歷史頁 ⑩ 共用）。

「每日歸零」不刪資料：資料一律保留，「今天」就是查詢台北時間今天範圍內的紀錄。
基礎代謝不存資料庫，即時計算：今天 = 全天 BMR × 今天已過的比例；過去的日子 = 全天 BMR。
建立帳號那天以前沒有任何資料（連基礎代謝也不算），見 signup_day。
"""
from __future__ import annotations

import calendar
from collections import defaultdict
from dataclasses import dataclass, field
from datetime import date, datetime, timedelta

from sqlalchemy import select
from sqlalchemy.orm import Session

from ..models import Activity, BurnLog, DailySteps, FoodLog, User
from ..timeutil import day_bounds_utc, fraction_of_day_elapsed, local_today, to_local, utcnow
from . import calc


@dataclass
class Entry:
    """明細的一筆。kcal 帶正負號：攝取為正、消耗為負。"""

    kind: str  # food | burn | run
    id: int
    name: str
    kcal: float
    time: datetime  # 台北時間
    editable: bool
    deletable: bool
    extra: dict = field(default_factory=dict)


@dataclass
class DayTotals:
    day: date
    intake: float = 0.0
    bmr: float = 0.0
    steps: int = 0  # 計步器記錄的全天步數（含跑步）
    walking_steps: int = 0  # 扣掉跑步期間的步數，步數熱量用這個算
    steps_kcal: float = 0.0
    manual_burn: float = 0.0
    run_burn: float = 0.0
    future: bool = False
    before_signup: bool = False  # 建立帳號以前的日子：沒有資料，畫面上和未來的日子一樣留白
    entries: list[Entry] = field(default_factory=list)

    @property
    def burn(self) -> float:
        return self.bmr + self.steps_kcal + self.manual_burn + self.run_burn

    @property
    def net(self) -> float:
        return self.intake - self.burn


def _activity_name(a: Activity) -> str:
    """明細上的運動名稱：跑步／騎車顯示距離，游泳顯示距離或時間。"""
    km = a.distance_m / 1000
    if a.type == "cycle":
        return f"騎車 {km:.2f} km"
    if a.type == "swim":
        return f"游泳 {a.distance_m:.0f} m" if a.distance_m > 0 else f"游泳 {a.duration_s / 60:.0f} 分鐘"
    return f"跑步 {km:.2f} km"


def profile_complete(user: User) -> bool:
    return all([user.gender, user.birthday, user.height_cm, user.weight_kg])


def signup_day(user: User) -> date:
    """建立帳號那天（台北時間）。這天以前的日子不算收支。"""
    return to_local(user.created_at).date() if user.created_at else date.min


def daily_bmr(user: User, day: date) -> float:
    if not profile_complete(user):
        return 0.0
    age = calc.age_from_birthday(user.birthday, day)
    return calc.bmr_mifflin(user.gender, user.weight_kg, user.height_cm, age)


def compute_days(db: Session, user: User, start: date, end: date, now_utc: datetime | None = None) -> list[DayTotals]:
    """計算 [start, end] 每一天（含首尾）的收支。一次查出整段資料再依台北日期分組。"""
    now = now_utc or utcnow()
    today = local_today(now)
    lo, _ = day_bounds_utc(start)
    _, hi = day_bounds_utc(end)

    days = {start + timedelta(n): DayTotals(day=start + timedelta(n)) for n in range((end - start).days + 1)}

    foods = db.scalars(
        select(FoodLog).where(FoodLog.user_id == user.id, FoodLog.eaten_at >= lo, FoodLog.eaten_at < hi)
    )
    for f in foods:
        local = to_local(f.eaten_at)
        d = days.get(local.date())
        if d:
            d.intake += f.kcal
            d.entries.append(
                Entry("food", f.id, f.name, f.kcal, local, True, True,
                      {"source": f.source, "store": f.store, "portion": f.portion,
                       "sweetness": f.sweetness, "ice": f.ice, "note": f.note})
            )

    burns = db.scalars(
        select(BurnLog).where(BurnLog.user_id == user.id, BurnLog.logged_at >= lo, BurnLog.logged_at < hi)
    )
    for b in burns:
        local = to_local(b.logged_at)
        d = days.get(local.date())
        if d:
            d.manual_burn += b.kcal
            d.entries.append(Entry("burn", b.id, b.name, -b.kcal, local, True, True))

    runs = db.scalars(
        select(Activity).where(
            Activity.user_id == user.id, Activity.status == "finished",
            Activity.started_at >= lo, Activity.started_at < hi,
        )
    )
    steps_during: dict[date, int] = defaultdict(int)
    for a in runs:
        local = to_local(a.started_at)
        d = days.get(local.date())
        if d:
            d.run_burn += a.kcal
            steps_during[local.date()] += a.steps_during
            d.entries.append(
                Entry("run", a.id, _activity_name(a), -a.kcal, local, False, True,
                      {"distance_m": a.distance_m, "duration_s": a.duration_s, "activity_type": a.type})
            )

    step_rows = db.scalars(
        select(DailySteps).where(DailySteps.user_id == user.id, DailySteps.day >= start, DailySteps.day <= end)
    )
    for s in step_rows:
        d = days.get(s.day)
        if d:
            d.steps = s.steps

    first_day = signup_day(user)
    for day, d in days.items():
        if day < first_day:
            # 帳號還不存在的日子：不算基礎代謝、步數，也不列任何紀錄（例如手動補登到建帳號前的資料）
            days[day] = DayTotals(day=day, before_signup=True)
            continue
        d.future = day > today
        if d.future:
            continue
        elapsed = fraction_of_day_elapsed(day, now)
        if day == first_day and user.created_at:
            # 建立帳號當天：基礎代謝從註冊那一刻才開始累計（晚上才註冊，不會一開始就扣掉大半天）
            elapsed -= fraction_of_day_elapsed(day, user.created_at)
        d.bmr = daily_bmr(user, day) * max(elapsed, 0.0)
        d.walking_steps = max(d.steps - steps_during[day], 0)  # 跑步期間的步數已算在跑步熱量裡
        if profile_complete(user):
            d.steps_kcal = calc.walking_kcal_from_steps(d.walking_steps, user.gender, user.height_cm, user.weight_kg)
        d.entries.sort(key=lambda e: e.time, reverse=True)

    return [days[k] for k in sorted(days)]


def compute_day(db: Session, user: User, day: date, now_utc: datetime | None = None) -> DayTotals:
    return compute_days(db, user, day, day, now_utc)[0]


def period_range(unit: str, anchor: date) -> tuple[date, date]:
    """日：當天；週：週日到週六（和月曆一致）；月：整個月。"""
    if unit == "day":
        return anchor, anchor
    if unit == "week":
        start = anchor - timedelta(days=(anchor.weekday() + 1) % 7)
        return start, start + timedelta(days=6)
    if unit == "month":
        last = calendar.monthrange(anchor.year, anchor.month)[1]
        return anchor.replace(day=1), anchor.replace(day=last)
    raise ValueError(f"unknown unit: {unit}")
