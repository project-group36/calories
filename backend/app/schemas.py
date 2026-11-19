"""API 的輸入輸出格式。輸入驗證（帳號、密碼規則等）都在這裡，App 端只做提示。"""
from __future__ import annotations

import re
from datetime import date, datetime
from typing import Literal

from pydantic import BaseModel, ConfigDict, Field, field_validator

USERNAME_RE = re.compile(r"^[a-z0-9._]{1,30}$")
PASSWORD_RE = re.compile(r"^(?=.*[A-Za-z])(?=.*\d)\S{8,64}$")


def normalize_username(v: str) -> str:
    """帳號規則比照 Instagram：不分大小寫（一律存小寫）、1–30 字元、只能用英文、數字、. 和 _，
    不能以 . 開頭或結尾，也不能有連續的 .。"""
    v = v.strip().lower()
    if not USERNAME_RE.fullmatch(v):
        raise ValueError("帳號需為 1–30 字元，只能使用英文、數字、. 和 _")
    if v.startswith(".") or v.endswith("."):
        raise ValueError("帳號不能以 . 開頭或結尾")
    if ".." in v:
        raise ValueError("帳號不能有連續的 .")
    return v


def check_password(v: str) -> str:
    """密碼 8–64 碼、不含空白，且同時有英文和數字（比 Instagram 的 6 碼再嚴格一點）。"""
    if not PASSWORD_RE.fullmatch(v):
        raise ValueError("密碼需為 8–64 碼、不含空白，且同時包含英文和數字")
    return v


# ---------- 帳號 ----------
class RegisterIn(BaseModel):
    display_name: str = Field(min_length=1, max_length=50)
    username: str
    password: str

    _username = field_validator("username")(normalize_username)
    _password = field_validator("password")(check_password)


class LoginIn(BaseModel):
    username: str
    password: str

    @field_validator("username")
    @classmethod
    def lower(cls, v: str) -> str:
        return v.strip().lower()


class UsernameIn(BaseModel):
    username: str

    _username = field_validator("username")(normalize_username)


class PasswordIn(BaseModel):
    current_password: str
    new_password: str

    _password = field_validator("new_password")(check_password)


class TokenOut(BaseModel):
    token: str
    profile_complete: bool


class ProfileIn(BaseModel):
    display_name: str | None = Field(default=None, min_length=1, max_length=50)
    gender: Literal["male", "female"] | None = None
    birthday: date | None = None
    height_cm: float | None = Field(default=None, gt=80, lt=250)
    weight_kg: float | None = Field(default=None, gt=20, lt=300)

    @field_validator("birthday")
    @classmethod
    def check_birthday(cls, v: date | None) -> date | None:
        if v is not None and not (date(1900, 1, 1) <= v <= date.today()):
            raise ValueError("生日不合理")
        return v


class ProfileOut(BaseModel):
    username: str
    display_name: str
    gender: str | None
    birthday: date | None
    height_cm: float | None
    weight_kg: float | None
    age: int | None
    bmi: float | None
    bmi_category: str | None
    bmr: float | None
    profile_complete: bool
    avatar_version: int | None = None  # 頭像更新時間（秒），App 用來判斷要不要重新下載


# ---------- 明細 ----------
class FoodIn(BaseModel):
    name: str = Field(min_length=1, max_length=100)
    kcal: float = Field(ge=0, le=10000)
    # 長度上限和資料表欄位一致：PostgreSQL 會強制檢查，超過時回 422 而不是 500
    store: str | None = Field(default=None, max_length=100)
    portion: str | None = Field(default=None, max_length=100)
    sweetness: str | None = Field(default=None, max_length=10)
    ice: str | None = Field(default=None, max_length=10)
    note: str | None = None
    source: Literal["manual", "ai", "campus_db", "label"] = "manual"
    eaten_at: datetime | None = None


class FoodUpdate(BaseModel):
    name: str | None = Field(default=None, min_length=1, max_length=100)
    kcal: float | None = Field(default=None, ge=0, le=10000)


class BurnIn(BaseModel):
    name: str = Field(min_length=1, max_length=100)
    kcal: float = Field(ge=0, le=10000)
    logged_at: datetime | None = None


class BurnUpdate(BaseModel):
    name: str | None = Field(default=None, min_length=1, max_length=100)
    kcal: float | None = Field(default=None, ge=0, le=10000)


class LogOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    id: int
    name: str
    kcal: float


class StepsIn(BaseModel):
    steps: int = Field(ge=0, le=200000)


class EntryOut(BaseModel):
    kind: Literal["food", "burn", "run"]
    id: int
    name: str
    kcal: float
    time: datetime
    editable: bool
    deletable: bool
    extra: dict = {}


class SummaryOut(BaseModel):
    date: date
    intake: float
    burn: float
    net: float
    bmr: float
    bmr_daily: float
    steps: int
    steps_kcal: float
    manual_burn: float
    run_burn: float
    equivalent_run_km: float
    profile_complete: bool
    entries: list[EntryOut]


class HistoryDay(BaseModel):
    date: date
    intake: float | None
    burn: float | None
    net: float | None
    future: bool


class HistoryOut(BaseModel):
    unit: Literal["day", "week", "month"]
    start: date
    end: date
    days: list[HistoryDay]
    total_net: float
    avg_net: float
    day_detail: SummaryOut | None = None


# ---------- 跑步 ----------
class PointIn(BaseModel):
    lat: float = Field(ge=-90, le=90)
    lng: float = Field(ge=-180, le=180)
    acc: float = Field(default=10, ge=0)
    t: float = Field(description="UNIX 時間（秒）")
    seg: int = Field(default=0, ge=0)


class PointsIn(BaseModel):
    points: list[PointIn] = Field(max_length=2000)


class FinishIn(BaseModel):
    steps_during: int = Field(default=0, ge=0)
    points: list[PointIn] = Field(default_factory=list, max_length=2000)


class ActivityOut(BaseModel):
    id: int
    type: str
    status: str
    started_at: datetime
    ended_at: datetime | None
    duration_s: float
    distance_km: float
    elevation_gain_m: float
    kcal: float
    route: list[list[list[float]]] = []
