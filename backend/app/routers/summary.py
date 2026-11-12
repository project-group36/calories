"""首頁收支（①）、歷史（⑩）、公式列表（⑪）。"""
from __future__ import annotations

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
from ..services.ledger import DayTotals, compute_day, compute_days, daily_bmr, period_range, profile_complete
from ..timeutil import local_today

router = APIRouter(tags=["收支"])


def summary_out(user: User, d: DayTotals) -> SummaryOut:
    weight = user.weight_kg or 0
    return SummaryOut(
        date=d.day,
        intake=round(d.intake),
        burn=round(d.burn),
        net=round(d.net),
        bmr=round(d.bmr),
        bmr_daily=round(daily_bmr(user, d.day)),
        steps=d.steps,
        steps_kcal=round(d.steps_kcal),
        manual_burn=round(d.manual_burn),
        run_burn=round(d.run_burn),
        equivalent_run_km=round(calc.equivalent_run_km(d.net, weight), 1),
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
    past = [d for d in days if not d.future]
    total = sum(d.net for d in past)
    return HistoryOut(
        unit=unit,
        start=start,
        end=end,
        days=[
            HistoryDay(
                date=d.day,
                intake=None if d.future else round(d.intake),
                burn=None if d.future else round(d.burn),
                net=None if d.future else round(d.net),
                future=d.future,
            )
            for d in days
        ],
        total_net=round(total),
        avg_net=round(total / len(past)) if past else 0,
        day_detail=summary_out(user, days[0]) if unit == "day" else None,
    )


@router.get("/formulas")
def formulas() -> list[dict]:
    return FORMULAS
