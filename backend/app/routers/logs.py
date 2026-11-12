"""攝取（foods）、手動消耗（burns）、步數（steps）的新增、修改、刪除。"""
from __future__ import annotations

from fastapi import APIRouter, Depends, HTTPException, Response, status
from sqlalchemy import select
from sqlalchemy.orm import Session

from ..db import get_db
from ..deps import current_user
from ..models import BurnLog, DailySteps, FoodLog, User
from ..schemas import BurnIn, BurnUpdate, FoodIn, FoodUpdate, LogOut, StepsIn
from ..timeutil import local_today, to_utc_naive, utcnow

router = APIRouter(tags=["明細"])


def _owned(db: Session, model, item_id: int, user: User):
    obj = db.get(model, item_id)
    if obj is None or obj.user_id != user.id:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "找不到這筆紀錄")
    return obj


@router.post("/foods", response_model=LogOut, status_code=201)
def add_food(body: FoodIn, user: User = Depends(current_user), db: Session = Depends(get_db)) -> FoodLog:
    data = body.model_dump(exclude={"eaten_at"})
    food = FoodLog(user_id=user.id, eaten_at=to_utc_naive(body.eaten_at) if body.eaten_at else utcnow(), **data)
    db.add(food)
    db.commit()
    return food


@router.put("/foods/{food_id}", response_model=LogOut)
def update_food(food_id: int, body: FoodUpdate, user: User = Depends(current_user), db: Session = Depends(get_db)):
    food = _owned(db, FoodLog, food_id, user)
    for key, value in body.model_dump(exclude_none=True).items():
        setattr(food, key, value)
    db.commit()
    return food


@router.delete("/foods/{food_id}", status_code=204)
def delete_food(food_id: int, user: User = Depends(current_user), db: Session = Depends(get_db)) -> Response:
    db.delete(_owned(db, FoodLog, food_id, user))
    db.commit()
    return Response(status_code=204)


@router.post("/burns", response_model=LogOut, status_code=201)
def add_burn(body: BurnIn, user: User = Depends(current_user), db: Session = Depends(get_db)) -> BurnLog:
    burn = BurnLog(
        user_id=user.id, name=body.name, kcal=body.kcal,
        logged_at=to_utc_naive(body.logged_at) if body.logged_at else utcnow(),
    )
    db.add(burn)
    db.commit()
    return burn


@router.put("/burns/{burn_id}", response_model=LogOut)
def update_burn(burn_id: int, body: BurnUpdate, user: User = Depends(current_user), db: Session = Depends(get_db)):
    burn = _owned(db, BurnLog, burn_id, user)
    for key, value in body.model_dump(exclude_none=True).items():
        setattr(burn, key, value)
    db.commit()
    return burn


@router.delete("/burns/{burn_id}", status_code=204)
def delete_burn(burn_id: int, user: User = Depends(current_user), db: Session = Depends(get_db)) -> Response:
    db.delete(_owned(db, BurnLog, burn_id, user))
    db.commit()
    return Response(status_code=204)


@router.put("/steps/today")
def put_steps(body: StepsIn, user: User = Depends(current_user), db: Session = Depends(get_db)) -> dict:
    """App 開啟或回到前景時上傳今日步數。步數只會變多，避免舊資料覆蓋新資料。"""
    today = local_today()
    row = db.scalar(select(DailySteps).where(DailySteps.user_id == user.id, DailySteps.day == today))
    if row is None:
        row = DailySteps(user_id=user.id, day=today, steps=body.steps)
        db.add(row)
    else:
        row.steps = max(row.steps, body.steps)
    db.commit()
    return {"date": today.isoformat(), "steps": row.steps}
