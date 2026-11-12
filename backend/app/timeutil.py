"""時區工具：資料庫存 UTC，「今天」「哪一天」一律以台北時間判斷。"""
from __future__ import annotations

from datetime import UTC, date, datetime, time, timedelta

from .config import settings

TZ = settings.timezone


def utcnow() -> datetime:
    """目前 UTC 時間（不帶 tzinfo，直接存進資料庫）。"""
    return datetime.now(UTC).replace(tzinfo=None)


def to_local(dt_utc: datetime) -> datetime:
    return dt_utc.replace(tzinfo=UTC).astimezone(TZ)


def to_utc_naive(dt: datetime) -> datetime:
    """任何時間 → UTC naive。沒帶時區的視為台北時間。"""
    if dt.tzinfo is None:
        dt = dt.replace(tzinfo=TZ)
    return dt.astimezone(UTC).replace(tzinfo=None)


def local_today(now_utc: datetime | None = None) -> date:
    return to_local(now_utc or utcnow()).date()


def day_bounds_utc(day: date) -> tuple[datetime, datetime]:
    """台北時間某一天 00:00 到隔天 00:00，換成 UTC naive。"""
    start = datetime.combine(day, time.min, tzinfo=TZ)
    end = start + timedelta(days=1)
    return to_utc_naive(start), to_utc_naive(end)


def fraction_of_day_elapsed(day: date, now_utc: datetime | None = None) -> float:
    """這一天已經過了多少比例（0～1）。過去的日子回傳 1，未來回傳 0。"""
    start, end = day_bounds_utc(day)
    now = now_utc or utcnow()
    if now <= start:
        return 0.0
    if now >= end:
        return 1.0
    return (now - start).total_seconds() / (end - start).total_seconds()
