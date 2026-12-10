"""資料表。時間一律存 UTC（不帶時區），換算「哪一天」時才轉成台北時間。"""
from __future__ import annotations

from datetime import date, datetime

from sqlalchemy import JSON, Date, DateTime, Float, ForeignKey, Integer, LargeBinary, String, Text, UniqueConstraint
from sqlalchemy.orm import Mapped, mapped_column, relationship

from .db import Base
from .timeutil import utcnow


class User(Base):
    __tablename__ = "users"

    id: Mapped[int] = mapped_column(primary_key=True)
    username: Mapped[str] = mapped_column(String(30), unique=True, index=True)
    display_name: Mapped[str] = mapped_column(String(50))
    password_hash: Mapped[str] = mapped_column(String(255))
    gender: Mapped[str | None] = mapped_column(String(10))  # "male" | "female"
    birthday: Mapped[date | None] = mapped_column(Date)
    height_cm: Mapped[float | None] = mapped_column(Float)
    weight_kg: Mapped[float | None] = mapped_column(Float)
    created_at: Mapped[datetime] = mapped_column(DateTime, default=utcnow)


class Avatar(Base):
    """使用者頭像（App 端已縮到 512px JPEG，約 50 KB）。另開一張表，users 表不用改結構。"""

    __tablename__ = "avatars"

    user_id: Mapped[int] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), primary_key=True)
    image: Mapped[bytes] = mapped_column(LargeBinary)
    mime: Mapped[str] = mapped_column(String(20))
    updated_at: Mapped[datetime] = mapped_column(DateTime, default=utcnow)


class FoodLog(Base):
    """攝取紀錄（手動輸入、AI 辨識確認、校園資料庫）。"""

    __tablename__ = "food_logs"

    id: Mapped[int] = mapped_column(primary_key=True)
    user_id: Mapped[int] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), index=True)
    name: Mapped[str] = mapped_column(String(100))
    kcal: Mapped[float] = mapped_column(Float)
    store: Mapped[str | None] = mapped_column(String(100))
    portion: Mapped[str | None] = mapped_column(String(100))
    sweetness: Mapped[str | None] = mapped_column(String(10))
    ice: Mapped[str | None] = mapped_column(String(10))
    note: Mapped[str | None] = mapped_column(Text)
    source: Mapped[str] = mapped_column(String(20), default="manual")  # manual | ai | campus_db
    eaten_at: Mapped[datetime] = mapped_column(DateTime, default=utcnow, index=True)


class BurnLog(Base):
    """手動輸入的消耗（④）。"""

    __tablename__ = "burn_logs"

    id: Mapped[int] = mapped_column(primary_key=True)
    user_id: Mapped[int] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), index=True)
    name: Mapped[str] = mapped_column(String(100))
    kcal: Mapped[float] = mapped_column(Float)
    logged_at: Mapped[datetime] = mapped_column(DateTime, default=utcnow, index=True)


class DailySteps(Base):
    __tablename__ = "daily_steps"
    __table_args__ = (UniqueConstraint("user_id", "day"),)

    id: Mapped[int] = mapped_column(primary_key=True)
    user_id: Mapped[int] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), index=True)
    day: Mapped[date] = mapped_column(Date)  # 台北時間的日期
    steps: Mapped[int] = mapped_column(Integer, default=0)
    updated_at: Mapped[datetime] = mapped_column(DateTime, default=utcnow, onupdate=utcnow)


class Activity(Base):
    """跑步紀錄。座標存在 points（JSON），結算結果存在欄位上。"""

    __tablename__ = "activities"

    id: Mapped[int] = mapped_column(primary_key=True)
    user_id: Mapped[int] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), index=True)
    type: Mapped[str] = mapped_column(String(20), default="run")
    status: Mapped[str] = mapped_column(String(20), default="active")  # active | finished
    started_at: Mapped[datetime] = mapped_column(DateTime, default=utcnow, index=True)
    ended_at: Mapped[datetime | None] = mapped_column(DateTime)
    duration_s: Mapped[float] = mapped_column(Float, default=0)
    distance_m: Mapped[float] = mapped_column(Float, default=0)
    elevation_gain_m: Mapped[float] = mapped_column(Float, default=0)
    kcal: Mapped[float] = mapped_column(Float, default=0)
    steps_during: Mapped[int] = mapped_column(Integer, default=0)
    points: Mapped[list] = mapped_column(JSON, default=list)

    user: Mapped[User] = relationship()


class ReminderPreference(Base):
    """每日熱量提醒設定。門檻判斷與提醒文字都在後端算（services/reminder.py），
    App 只負責前景排程與顯示。一個使用者一筆（user_id 為主鍵）。"""

    __tablename__ = "reminder_preferences"

    user_id: Mapped[int] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), primary_key=True)
    deficit: Mapped[int] = mapped_column(Integer)  # 赤字上限（≥0）：淨熱量低於 −deficit 就算超出
    surplus: Mapped[int] = mapped_column(Integer)  # 盈餘上限（≥0）：淨熱量高於 +surplus 就算超出
    minute: Mapped[int] = mapped_column(Integer)  # 台北時間當天第幾分鐘提醒（0..1439）
    last_shown_day: Mapped[date | None] = mapped_column(Date)  # 最後一次顯示提醒的台北日期（跨裝置去重）
    updated_at: Mapped[datetime] = mapped_column(DateTime, default=utcnow, onupdate=utcnow)


class CampusFood(Base):
    __tablename__ = "campus_foods"

    id: Mapped[int] = mapped_column(primary_key=True)
    campus: Mapped[str] = mapped_column(String(10))  # NTHU | NYCU
    store: Mapped[str] = mapped_column(String(100), index=True)
    item: Mapped[str] = mapped_column(String(100), index=True)
    kcal: Mapped[float] = mapped_column(Float)
    aliases: Mapped[str] = mapped_column(Text, default="")  # 以 | 分隔的別名
