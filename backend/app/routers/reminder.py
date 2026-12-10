"""每日熱量提醒設定與狀態。門檻判斷和提醒文字都在後端算，App 端只排程與顯示。"""
from __future__ import annotations

from fastapi import APIRouter, Depends
from sqlalchemy.orm import Session

from ..db import get_db
from ..deps import current_user
from ..models import ReminderPreference, User
from ..schemas import (
    ReminderAckOut,
    ReminderPreferenceIn,
    ReminderPreferenceOut,
    ReminderStatusOut,
)
from ..services.ledger import compute_day
from ..services.reminder import evaluate, is_due, is_pending, is_shown_today
from ..timeutil import local_today, to_local, utcnow
from .summary import rounded

router = APIRouter(prefix="/reminder", tags=["每日提醒"])


def _pref_out(pref: ReminderPreference | None) -> ReminderPreferenceOut:
    if pref is None:
        return ReminderPreferenceOut(enabled=False)
    return ReminderPreferenceOut(
        enabled=True, deficit=pref.deficit, surplus=pref.surplus, minute=pref.minute
    )


@router.get("/preference", response_model=ReminderPreferenceOut)
def get_preference(
    user: User = Depends(current_user), db: Session = Depends(get_db)
) -> ReminderPreferenceOut:
    return _pref_out(db.get(ReminderPreference, user.id))


@router.put("/preference", response_model=ReminderPreferenceOut)
def put_preference(
    body: ReminderPreferenceIn,
    user: User = Depends(current_user),
    db: Session = Depends(get_db),
) -> ReminderPreferenceOut:
    """新增或更新提醒設定（一個使用者一筆）。"""
    pref = db.get(ReminderPreference, user.id)
    if pref is None:
        pref = ReminderPreference(
            user_id=user.id, deficit=body.deficit, surplus=body.surplus, minute=body.minute
        )
        db.add(pref)
    else:
        pref.deficit, pref.surplus, pref.minute = body.deficit, body.surplus, body.minute
    db.commit()
    return ReminderPreferenceOut(
        enabled=True, deficit=body.deficit, surplus=body.surplus, minute=body.minute
    )


@router.delete("/preference", response_model=ReminderPreferenceOut)
def delete_preference(
    user: User = Depends(current_user), db: Session = Depends(get_db)
) -> ReminderPreferenceOut:
    """停用提醒：刪掉設定。沒有設定時也回成功（結果一致）。"""
    pref = db.get(ReminderPreference, user.id)
    if pref is not None:
        db.delete(pref)
        db.commit()
    return ReminderPreferenceOut(enabled=False)


@router.get("/status", response_model=ReminderStatusOut)
def reminder_status(
    user: User = Depends(current_user), db: Session = Depends(get_db)
) -> ReminderStatusOut:
    """今天的提醒內容：淨熱量、盈餘／赤字／平衡、是否超出設定區間與警示文字，
    以及是否已到提醒時間（due）、今天是否已提醒過（shown_today）、現在是否該顯示（pending）。
    沒有設定提醒時回 enabled=False。"""
    pref = db.get(ReminderPreference, user.id)
    if pref is None:
        return ReminderStatusOut(enabled=False)
    now_local = to_local(utcnow())
    net = rounded(compute_day(db, user, now_local.date())).net
    s = evaluate(net, pref)
    due = is_due(pref, now_local)
    shown = is_shown_today(pref, now_local.date())
    return ReminderStatusOut(
        enabled=True,
        net=s.net,
        state=s.state,
        title=s.title,
        out_of_range=s.out_of_range,
        warning=s.warning,
        note=s.note,
        due=due,
        shown_today=shown,
        pending=due and not shown,
    )


@router.post("/ack", response_model=ReminderAckOut)
def ack(
    user: User = Depends(current_user), db: Session = Depends(get_db)
) -> ReminderAckOut:
    """標記今天已提醒過（顯示提醒視窗後呼叫），避免同一天重複提醒。"""
    pref = db.get(ReminderPreference, user.id)
    if pref is None:
        return ReminderAckOut(ok=False)
    today = local_today()
    pref.last_shown_day = today
    db.commit()
    return ReminderAckOut(ok=True, last_shown_day=today)
