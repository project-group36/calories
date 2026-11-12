from __future__ import annotations

from datetime import date

from fastapi import APIRouter, Depends, HTTPException, status
from sqlalchemy import select
from sqlalchemy.orm import Session

from ..db import get_db
from ..deps import current_user
from ..models import User
from ..schemas import LoginIn, ProfileIn, ProfileOut, RegisterIn, TokenOut
from ..security import create_token, hash_password, verify_password
from ..services import calc
from ..services.ledger import profile_complete
from ..timeutil import local_today

router = APIRouter(tags=["帳號"])


@router.post("/auth/register", response_model=TokenOut, status_code=201)
def register(body: RegisterIn, db: Session = Depends(get_db)) -> TokenOut:
    if db.scalar(select(User).where(User.username == body.username)):
        raise HTTPException(status.HTTP_409_CONFLICT, "這個帳號已經有人使用")
    user = User(username=body.username, display_name=body.display_name, password_hash=hash_password(body.password))
    db.add(user)
    db.commit()
    return TokenOut(token=create_token(user.id), profile_complete=False)


@router.post("/auth/login", response_model=TokenOut)
def login(body: LoginIn, db: Session = Depends(get_db)) -> TokenOut:
    user = db.scalar(select(User).where(User.username == body.username))
    if user is None or not verify_password(body.password, user.password_hash):
        raise HTTPException(status.HTTP_401_UNAUTHORIZED, "帳號或密碼錯誤")
    return TokenOut(token=create_token(user.id), profile_complete=profile_complete(user))


def profile_out(user: User, today: date | None = None) -> ProfileOut:
    today = today or local_today()
    complete = profile_complete(user)
    age = calc.age_from_birthday(user.birthday, today) if user.birthday else None
    bmi = calc.bmi(user.weight_kg, user.height_cm) if user.weight_kg and user.height_cm else None
    return ProfileOut(
        username=user.username,
        display_name=user.display_name,
        gender=user.gender,
        birthday=user.birthday,
        height_cm=user.height_cm,
        weight_kg=user.weight_kg,
        age=age,
        bmi=round(bmi, 1) if bmi else None,
        bmi_category=calc.bmi_category(bmi) if bmi else None,
        bmr=round(calc.bmr_mifflin(user.gender, user.weight_kg, user.height_cm, age)) if complete else None,
        profile_complete=complete,
    )


@router.get("/users/me", response_model=ProfileOut)
def get_me(user: User = Depends(current_user)) -> ProfileOut:
    return profile_out(user)


@router.put("/users/me", response_model=ProfileOut)
def update_me(body: ProfileIn, user: User = Depends(current_user), db: Session = Depends(get_db)) -> ProfileOut:
    for key, value in body.model_dump(exclude_unset=True).items():
        if value is not None:
            setattr(user, key, value)
    db.commit()
    return profile_out(user)
