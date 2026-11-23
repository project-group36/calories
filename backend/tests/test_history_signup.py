"""歷史紀錄只從建立帳號那天開始有資料。"""
from datetime import date, datetime

import pytest

from app.models import DailySteps, FoodLog, User
from app.security import hash_password
from app.services import calc
from app.services.ledger import compute_day, compute_days
from app.timeutil import to_utc_naive

NOW = to_utc_naive(datetime(2026, 11, 12, 12, 0))  # 台北時間 11/12 中午
SIGNUP = to_utc_naive(datetime(2026, 11, 10, 18, 0))  # 台北時間 11/10 晚上 6 點註冊
BMR_FULL = calc.bmr_mifflin("female", 52, 160, 21)


@pytest.fixture
def newbie(db_session):
    u = User(
        username="newbie", display_name="新同學", password_hash=hash_password("abc12345"),
        gender="female", birthday=date(2005, 3, 18), height_cm=160, weight_kg=52, created_at=SIGNUP,
    )
    db_session.add(u)
    db_session.commit()
    return u


def taipei(day, h):
    return to_utc_naive(datetime(2026, 11, day, h, 0))


def test_days_before_signup_are_empty(db_session, newbie):
    # 有人用 API 補登到註冊前的資料，也不會出現在歷史裡
    db_session.add_all([
        FoodLog(user_id=newbie.id, name="註冊前", kcal=500, eaten_at=taipei(9, 12)),
        DailySteps(user_id=newbie.id, day=date(2026, 11, 9), steps=8000),
    ])
    db_session.commit()
    days = compute_days(db_session, newbie, date(2026, 11, 8), date(2026, 11, 12), NOW)
    assert [d.before_signup for d in days] == [True, True, False, False, False]
    for d in days[:2]:
        assert d.intake == 0 and d.bmr == 0 and d.steps == 0 and d.entries == []


def test_signup_day_bmr_starts_at_signup_time(db_session, newbie):
    # 18:00 註冊 → 當天只算 18:00～24:00 的 1/4 天
    assert compute_day(db_session, newbie, date(2026, 11, 10), NOW).bmr == pytest.approx(BMR_FULL / 4)
    assert compute_day(db_session, newbie, date(2026, 11, 11), NOW).bmr == pytest.approx(BMR_FULL)


def test_signup_today_bmr_starts_from_zero(db_session, newbie):
    newbie.created_at = NOW  # 中午才註冊，中午看首頁
    db_session.commit()
    assert compute_day(db_session, newbie, date(2026, 11, 12), NOW).bmr == pytest.approx(0)


def test_history_api_hides_days_before_signup(client, db_session):
    client.post("/auth/register", json={"username": "fresh", "password": "abc12345", "display_name": "新"})
    token = client.post("/auth/login", json={"username": "fresh", "password": "abc12345"}).json()["token"]
    h = {"Authorization": f"Bearer {token}"}
    client.put("/users/me", json={"gender": "female", "birthday": "2005-03-18", "height_cm": 160, "weight_kg": 52},
               headers=h)

    month = client.get("/history", params={"unit": "month"}, headers=h).json()
    signup = date.fromisoformat(month["signup_date"])
    for d in month["days"]:
        before = date.fromisoformat(d["date"]) < signup
        assert d["before_signup"] is before
        if before:
            assert d["intake"] is None and d["burn"] is None and d["net"] is None
    # 累計只算註冊後已經到的日子
    shown = [d["net"] for d in month["days"] if d["net"] is not None]
    assert month["total_net"] == sum(shown)
    assert month["avg_net"] == round(sum(shown) / len(shown))

    # 上個月整個都在註冊前：沒有任何數字，累計 0
    prev = date(signup.year - (signup.month == 1), (signup.month - 2) % 12 + 1, 15)
    old = client.get("/history", params={"unit": "month", "on": prev.isoformat()}, headers=h).json()
    assert all(d["before_signup"] and d["net"] is None for d in old["days"])
    assert old["total_net"] == 0 and old["avg_net"] == 0

    day = client.get("/history", params={"unit": "day", "on": prev.isoformat()}, headers=h).json()
    assert day["days"][0]["before_signup"] is True
    assert day["day_detail"]["entries"] == [] and day["day_detail"]["bmr"] == 0
