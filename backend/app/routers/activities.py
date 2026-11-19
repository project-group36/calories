"""跑步紀錄（⑧ ⑫ ⑬）。

流程：POST /activities 開始 → 每 10 秒 POST /activities/{id}/points 上傳一批座標（回傳目前累計）
→ POST /activities/{id}/finish 結束（回傳結果）。
"""
from __future__ import annotations

from fastapi import APIRouter, Depends, HTTPException, Response, status
from sqlalchemy import select
from sqlalchemy.orm import Session

from ..db import get_db
from ..deps import current_user, elevation_provider
from ..models import Activity, User
from ..schemas import ActivityOut, FinishIn, PointIn, PointsIn
from ..services.elevation import ElevationProvider
from ..services.gps import RunStats, compute_run
from ..services.ledger import profile_complete
from ..timeutil import utcnow

router = APIRouter(prefix="/activities", tags=["運動"])


def _owned(db: Session, activity_id: int, user: User) -> Activity:
    a = db.get(Activity, activity_id)
    if a is None or a.user_id != user.id:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "找不到這筆運動紀錄")
    return a


def _out(a: Activity, stats: RunStats | None = None) -> ActivityOut:
    route = stats.route if stats else compute_run(a.points, weight_kg=0).route
    return ActivityOut(
        id=a.id, type=a.type, status=a.status, started_at=a.started_at, ended_at=a.ended_at,
        duration_s=round(a.duration_s), distance_km=round(a.distance_m / 1000, 2),
        elevation_gain_m=round(a.elevation_gain_m), kcal=round(a.kcal), route=route,
    )


def _append_and_recompute(a: Activity, new_points: list[PointIn], user: User, provider: ElevationProvider) -> RunStats:
    points = [dict(p) for p in (a.points or [])]
    points.extend(p.model_dump() for p in new_points)
    stats = compute_run(points, weight_kg=user.weight_kg or 60, provider=provider)
    a.points = points  # 重新指定，讓 SQLAlchemy 偵測到 JSON 欄位改變（含快取的高度）
    a.distance_m, a.duration_s = stats.distance_m, stats.duration_s
    a.elevation_gain_m, a.kcal = stats.elevation_gain_m, stats.kcal
    return stats


@router.post("", response_model=ActivityOut, status_code=201)
def start(user: User = Depends(current_user), db: Session = Depends(get_db)) -> ActivityOut:
    if not profile_complete(user):
        raise HTTPException(status.HTTP_400_BAD_REQUEST, "請先填寫個人資料，才能計算運動熱量")
    a = Activity(user_id=user.id, type="run", status="active", points=[])
    db.add(a)
    db.commit()
    return _out(a)


@router.post("/{activity_id}/points", response_model=ActivityOut)
def add_points(
    activity_id: int, body: PointsIn,
    user: User = Depends(current_user), db: Session = Depends(get_db),
    provider: ElevationProvider = Depends(elevation_provider),
) -> ActivityOut:
    a = _owned(db, activity_id, user)
    if a.status != "active":
        raise HTTPException(status.HTTP_409_CONFLICT, "這次運動已經結束")
    stats = _append_and_recompute(a, body.points, user, provider)
    db.commit()
    return _out(a, stats)


@router.post("/{activity_id}/finish", response_model=ActivityOut)
def finish(
    activity_id: int, body: FinishIn,
    user: User = Depends(current_user), db: Session = Depends(get_db),
    provider: ElevationProvider = Depends(elevation_provider),
) -> ActivityOut:
    a = _owned(db, activity_id, user)
    if a.status != "active":
        raise HTTPException(status.HTTP_409_CONFLICT, "這次運動已經結束")
    stats = _append_and_recompute(a, body.points, user, provider)
    a.status, a.ended_at, a.steps_during = "finished", utcnow(), body.steps_during
    if body.duration_s is not None:
        # GPS 只有移動 5 m 才給點，站著不動、剛開始還沒定位、定位中斷時都沒有點，
        # 用點的時間差會少算（不動 10 秒會變 0 秒）。改用 App 碼表，但不超過實際經過的時間。
        elapsed = (a.ended_at - a.started_at).total_seconds()
        a.duration_s = min(body.duration_s, elapsed + 5)
    db.commit()
    return _out(a, stats)


@router.get("", response_model=list[ActivityOut])
def list_activities(user: User = Depends(current_user), db: Session = Depends(get_db)) -> list[ActivityOut]:
    rows = db.scalars(
        select(Activity)
        .where(Activity.user_id == user.id, Activity.status == "finished")
        .order_by(Activity.started_at.desc())
        .limit(100)
    )
    return [_out(a) for a in rows]


@router.get("/{activity_id}", response_model=ActivityOut)
def get_activity(activity_id: int, user: User = Depends(current_user), db: Session = Depends(get_db)) -> ActivityOut:
    return _out(_owned(db, activity_id, user))


@router.delete("/{activity_id}", status_code=204)
def delete_activity(activity_id: int, user: User = Depends(current_user), db: Session = Depends(get_db)) -> Response:
    db.delete(_owned(db, activity_id, user))
    db.commit()
    return Response(status_code=204)
