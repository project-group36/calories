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


# 以下檢查都在 mode="before" 執行，錯誤訊息才會是中文（App 直接顯示第一則訊息）；
# 不用 Field(gt=...) 等內建限制，因為 pydantic 內建的訊息是英文。
def check_display_name(v: object) -> str:
    if not isinstance(v, str) or not v.strip():
        raise ValueError("請輸入名字")
    v = v.strip()
    if len(v) > 50:
        raise ValueError("名字最多 50 個字")
    return v


def _number_in_range(label: str, unit: str, lo: float, hi: float):
    def check(v: object) -> float | None:
        if v is None:
            return None
        if isinstance(v, bool):
            raise ValueError(f"{label}請輸入數字")
        try:
            num = float(v)  # type: ignore[arg-type]
        except (TypeError, ValueError):
            raise ValueError(f"{label}請輸入數字") from None
        if not lo < num < hi:
            raise ValueError(f"{label}需介於 {lo:g}–{hi:g} {unit}")
        return num

    return check


def check_gender(v: object) -> str | None:
    if v is not None and v not in ("male", "female"):
        raise ValueError("性別只能選男或女")
    return v  # type: ignore[return-value]


def check_birthday(v: object) -> date | None:
    from .timeutil import local_today  # 「今天」以台北時間為準（伺服器可能是 UTC）

    if v is None:
        return None
    if isinstance(v, datetime):
        v = v.date()
    if not isinstance(v, date):
        try:
            v = date.fromisoformat(str(v))
        except ValueError:
            raise ValueError("生日格式不正確") from None
    if not date(1900, 1, 1) <= v <= local_today():
        raise ValueError("生日不合理")
    return v


# ---------- 帳號 ----------
class RegisterIn(BaseModel):
    display_name: str
    username: str
    password: str

    _display_name = field_validator("display_name", mode="before")(check_display_name)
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
    display_name: str | None = None
    gender: Literal["male", "female"] | None = None
    birthday: date | None = None
    height_cm: float | None = None  # 80–250 公分（不含）
    weight_kg: float | None = None  # 20–300 公斤（不含）

    @field_validator("display_name", mode="before")
    @classmethod
    def _display_name(cls, v: object) -> str | None:
        return None if v is None else check_display_name(v)

    _gender = field_validator("gender", mode="before")(check_gender)
    _birthday = field_validator("birthday", mode="before")(check_birthday)
    _height = field_validator("height_cm", mode="before")(_number_in_range("身高", "公分", 80, 250))
    _weight = field_validator("weight_kg", mode="before")(_number_in_range("體重", "公斤", 20, 300))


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


# ---------- 每日熱量提醒 ----------
def _non_negative_int(label: str):
    def check(v: object) -> int:
        try:
            n = int(v)  # type: ignore[arg-type]
        except (TypeError, ValueError):
            raise ValueError(f"{label}需為 0 或正整數")
        if n < 0:
            raise ValueError(f"{label}需為 0 或正整數")
        return n

    return check


def _check_minute(v: object) -> int:
    try:
        n = int(v)  # type: ignore[arg-type]
    except (TypeError, ValueError):
        raise ValueError("提醒時間不正確")
    if not 0 <= n < 1440:
        raise ValueError("提醒時間需在 0 到 1439 分之間")
    return n


class ReminderPreferenceIn(BaseModel):
    deficit: int  # 赤字上限（≥0）
    surplus: int  # 盈餘上限（≥0）
    minute: int  # 台北時間當天第幾分鐘提醒（0..1439）

    _deficit = field_validator("deficit", mode="before")(_non_negative_int("赤字上限"))
    _surplus = field_validator("surplus", mode="before")(_non_negative_int("盈餘上限"))
    _minute = field_validator("minute", mode="before")(_check_minute)


class ReminderPreferenceOut(BaseModel):
    enabled: bool  # 有沒有設定提醒
    deficit: int | None = None
    surplus: int | None = None
    minute: int | None = None


class ReminderStatusOut(BaseModel):
    enabled: bool  # 有沒有設定提醒；沒有時其餘欄位為 None
    net: int | None = None
    state: Literal["surplus", "deficit", "balanced"] | None = None
    title: str | None = None
    out_of_range: bool | None = None
    warning: str | None = None
    note: str | None = None
    due: bool | None = None  # 今天是否已到提醒時間
    shown_today: bool | None = None  # 今天是否已提醒過
    pending: bool | None = None  # 現在是否該顯示（已到時間且今天還沒提醒）


class ReminderAckOut(BaseModel):
    ok: bool  # 有沒有成功標記（沒有設定提醒時為 False）
    last_shown_day: date | None = None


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
    walking_steps: int = 0  # 不含跑步期間的步數（步數熱量依此計算）
    steps_kcal: float
    manual_burn: float
    run_burn: float
    equivalent_run_km: float
    equivalent_cycle_km: float = 0  # 換算成騎車要幾公里
    equivalent_swim_min: dict[str, float] = {}  # 換算成游泳各強度要幾分鐘：{light, moderate, vigorous}
    profile_complete: bool
    entries: list[EntryOut]


class HistoryDay(BaseModel):
    date: date
    intake: float | None
    burn: float | None
    net: float | None
    future: bool
    before_signup: bool = False  # 建立帳號以前的日子，沒有資料


class HistoryOut(BaseModel):
    unit: Literal["day", "week", "month"]
    start: date
    end: date
    days: list[HistoryDay]
    signup_date: date  # 建立帳號那天；App 用它決定還能不能往前翻
    total_net: float
    avg_net: float
    day_detail: SummaryOut | None = None


# ---------- 運動（跑步、騎車、游泳）----------
SwimIntensity = Literal["light", "moderate", "vigorous"]


class StartIn(BaseModel):
    """開始一次運動。跑步、騎車走 GPS 流程；游泳開始時就選好強度。"""

    type: Literal["run", "cycle", "swim"] = "run"
    intensity: SwimIntensity | None = None  # 僅游泳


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
    # App 碼表時間（秒，已扣掉暫停）。沒給就用 GPS 點的時間差
    duration_s: float | None = Field(default=None, ge=0, le=86400)
    # 僅游泳：結束時選填的總距離（公尺）；沒填就假設整段都在游
    distance_m: float | None = Field(default=None, ge=0, le=100000)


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
    intensity: str | None = None  # 僅游泳
    route: list[list[list[float]]] = []
