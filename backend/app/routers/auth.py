from __future__ import annotations

from datetime import date

from fastapi import APIRouter, Depends, File, HTTPException, Response, UploadFile, status
from sqlalchemy import select
from sqlalchemy.orm import Session

from ..db import get_db
from ..deps import current_user
from ..models import Avatar, User
from ..schemas import LoginIn, PasswordIn, ProfileIn, ProfileOut, RegisterIn, TokenOut, UsernameIn
from ..security import create_token, hash_password, verify_password
from ..services import calc
from ..services.ledger import profile_complete
from ..timeutil import local_today, utcnow

MAX_AVATAR_BYTES = 1_000_000
# 用檔頭判斷格式，不相信上傳時宣稱的 Content-Type
AVATAR_MAGIC = {b"\xff\xd8\xff": "image/jpeg", b"\x89PNG\r\n\x1a\n": "image/png"}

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


def profile_out(user: User, today: date | None = None, db: Session | None = None) -> ProfileOut:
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
        avatar_version=_avatar_version(db, user),
    )


def _avatar_version(db: Session | None, user: User) -> int | None:
    if db is None:
        return None
    avatar = db.get(Avatar, user.id)
    return int(avatar.updated_at.timestamp()) if avatar else None


@router.get("/users/me", response_model=ProfileOut)
def get_me(user: User = Depends(current_user), db: Session = Depends(get_db)) -> ProfileOut:
    return profile_out(user, db=db)


@router.put("/users/me", response_model=ProfileOut)
def update_me(body: ProfileIn, user: User = Depends(current_user), db: Session = Depends(get_db)) -> ProfileOut:
    for key, value in body.model_dump(exclude_unset=True).items():
        if value is not None:
            setattr(user, key, value)
    db.commit()
    return profile_out(user, db=db)


# ---------- 帳號設定（頭像、帳號、密碼） ----------
@router.put("/users/me/username", response_model=ProfileOut)
def change_username(body: UsernameIn, user: User = Depends(current_user), db: Session = Depends(get_db)) -> ProfileOut:
    if body.username != user.username:
        if db.scalar(select(User).where(User.username == body.username)):
            raise HTTPException(status.HTTP_409_CONFLICT, "這個帳號已經有人使用")
        user.username = body.username
        db.commit()
    return profile_out(user, db=db)  # token 綁的是使用者編號，改帳號不用重新登入


@router.put("/users/me/password", status_code=204)
def change_password(body: PasswordIn, user: User = Depends(current_user), db: Session = Depends(get_db)) -> Response:
    if not verify_password(body.current_password, user.password_hash):
        raise HTTPException(status.HTTP_400_BAD_REQUEST, "目前的密碼不正確")
    if body.new_password == body.current_password:
        raise HTTPException(status.HTTP_400_BAD_REQUEST, "新密碼不能和目前的密碼相同")
    user.password_hash = hash_password(body.new_password)
    db.commit()
    return Response(status_code=204)


@router.put("/users/me/avatar", response_model=ProfileOut)
async def upload_avatar(image: UploadFile = File(...), user: User = Depends(current_user),
                        db: Session = Depends(get_db)) -> ProfileOut:
    data = await image.read()
    if len(data) > MAX_AVATAR_BYTES:
        raise HTTPException(status.HTTP_413_CONTENT_TOO_LARGE, "頭像太大，請小於 1 MB")
    mime = next((m for magic, m in AVATAR_MAGIC.items() if data.startswith(magic)), None)
    if mime is None:
        raise HTTPException(status.HTTP_415_UNSUPPORTED_MEDIA_TYPE, "頭像只支援 JPG 或 PNG")
    avatar = db.get(Avatar, user.id) or Avatar(user_id=user.id)
    avatar.image, avatar.mime, avatar.updated_at = data, mime, utcnow()
    db.add(avatar)
    db.commit()
    return profile_out(user, db=db)


@router.get("/users/me/avatar")
def get_avatar(user: User = Depends(current_user), db: Session = Depends(get_db)) -> Response:
    avatar = db.get(Avatar, user.id)
    if avatar is None:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "還沒有設定頭像")
    return Response(avatar.image, media_type=avatar.mime, headers={"Cache-Control": "private, no-cache"})


@router.delete("/users/me/avatar", response_model=ProfileOut)
def delete_avatar(user: User = Depends(current_user), db: Session = Depends(get_db)) -> ProfileOut:
    avatar = db.get(Avatar, user.id)
    if avatar is not None:
        db.delete(avatar)
        db.commit()
    return profile_out(user, db=db)
