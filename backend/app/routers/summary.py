"""首頁收支（①）、歷史（⑩）、公式列表（⑪）。"""
from __future__ import annotations

from dataclasses import dataclass
from datetime import date
from typing import Literal

from fastapi import APIRouter, Depends, Query
from sqlalchemy.orm import Session

from ..db import get_db
from ..deps import current_user
from ..models import User
from ..schemas import EntryOut, HistoryDay, HistoryOut, SummaryOut
from ..services import calc
from ..services.formulas import FORMULAS
from ..services.ledger import (
    DayTotals, compute_day, compute_days, daily_bmr, period_range, profile_complete, signup_day,
)
from ..timeutil import local_today

router = APIRouter(tags=["收支"])


@dataclass(frozen=True)
class RoundedDay:
    """畫面上顯示的整數。先把每一列（基礎代謝、步數、每筆紀錄）四捨五入，
    總數再由這些整數加總，使用者手算明細時才會剛好等於上方的攝取、消耗和 Total。"""

    intake: int
    bmr: int
    steps_kcal: int
    manual_burn: int
    run_burn: int

    @property
    def burn(self) -> int:
        return self.bmr + self.steps_kcal + self.manual_burn + self.run_burn

    @property
    def net(self) -> int:
        return self.intake - self.burn


def rounded(d: DayTotals) -> RoundedDay:
    by_kind = lambda kind: sum(round(e.kcal) for e in d.entries if e.kind == kind)  # noqa: E731
    return RoundedDay(
        intake=by_kind("food"),
        bmr=round(d.bmr),
        steps_kcal=round(d.steps_kcal),
        manual_burn=-by_kind("burn"),
        run_burn=-by_kind("run"),
    )


def summary_out(user: User, d: DayTotals) -> SummaryOut:
    weight = user.weight_kg or 0
    r = rounded(d)
    return SummaryOut(
        date=d.day,
        intake=r.intake,
        burn=r.burn,
        net=r.net,
        bmr=r.bmr,
        bmr_daily=round(daily_bmr(user, d.day)),
        steps=d.steps,
        walking_steps=d.walking_steps,
        steps_kcal=r.steps_kcal,
        manual_burn=r.manual_burn,
        run_burn=r.run_burn,
        equivalent_run_km=round(calc.equivalent_run_km(r.net, weight), 1),
        equivalent_cycle_km=round(calc.equivalent_cycle_km(r.net, weight), 1),
        equivalent_swim_min={k: round(calc.equivalent_swim_minutes(r.net, weight, k)) for k in calc.SWIM_MET},
        profile_complete=profile_complete(user),
        entries=[
            EntryOut(kind=e.kind, id=e.id, name=e.name, kcal=round(e.kcal), time=e.time,
                     editable=e.editable, deletable=e.deletable, extra=e.extra)
            for e in d.entries
        ],
    )


@router.get("/summary/today", response_model=SummaryOut)
def today_summary(user: User = Depends(current_user), db: Session = Depends(get_db)) -> SummaryOut:
    return summary_out(user, compute_day(db, user, local_today()))


@router.get("/history", response_model=HistoryOut)
def history(
    unit: Literal["day", "week", "month"] = "week",
    on: date | None = Query(default=None, description="期間內任一天，預設今天"),
    user: User = Depends(current_user),
    db: Session = Depends(get_db),
) -> HistoryOut:
    anchor = on or local_today()
    start, end = period_range(unit, anchor)
    days = compute_days(db, user, start, end)
    # 只有「建立帳號後、而且已經到了」的日子有數字；累計和平均也只算這些天
    shown = {d.day: rounded(d) for d in days if not d.future and not d.before_signup}
    total = sum(r.net for r in shown.values())  # 等於畫面上每天淨熱量的加總
    return HistoryOut(
        unit=unit,
        start=start,
        end=end,
        signup_date=signup_day(user),
        days=[
            HistoryDay(
                date=d.day,
                intake=shown[d.day].intake if d.day in shown else None,
                burn=shown[d.day].burn if d.day in shown else None,
                net=shown[d.day].net if d.day in shown else None,
                future=d.future,
                before_signup=d.before_signup,
            )
            for d in days
        ],
        total_net=total,
        avg_net=round(total / len(shown)) if shown else 0,
        day_detail=summary_out(user, days[0]) if unit == "day" else None,
    )


@router.get("/formulas")
def formulas() -> list[dict]:
    return FORMULAS
