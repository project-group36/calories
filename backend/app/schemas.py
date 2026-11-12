"""API 的輸入輸出格式。輸入驗證（帳號、密碼規則等）都在這裡，App 端只做提示。"""
from __future__ import annotations

import re
from datetime import date, datetime
from typing import Literal

from pydantic import BaseModel, ConfigDict, Field, field_validator

USERNAME_RE = re.compile(r"^[a-z0-9._]{1,30}$")
PASSWORD_RE = re.compile(r"^(?=.*[A-Za-z])(?=.*\d).{8,}$")


# ---------- 帳號 ----------
class RegisterIn(BaseModel):
    display_name: str = Field(min_length=1, max_length=50)
    username: str
    password: str

    @field_validator("username")
    @classmethod
    def check_username(cls, v: str) -> str:
        if not USERNAME_RE.fullmatch(v):
            raise ValueError("帳號需為 1–30 字元，只能使用小寫英文、數字、. 和 _")
        return v

    @field_validator("password")
    @classmethod
    def check_password(cls, v: str) -> str:
        if not PASSWORD_RE.fullmatch(v):
            raise ValueError("密碼至少 8 碼，且需同時包含英文和數字")
        return v


class LoginIn(BaseModel):
    username: str
    password: str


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


# ---------- 明細 ----------
class FoodIn(BaseModel):
    name: str = Field(min_length=1, max_length=100)
    kcal: float = Field(ge=0, le=10000)
    store: str | None = None
    portion: str | None = None
    sweetness: str | None = None
    ice: str | None = None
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
