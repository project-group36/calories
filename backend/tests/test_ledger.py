from datetime import date, datetime

import pytest

from app.models import Activity, BurnLog, DailySteps, FoodLog
from app.services import calc
from app.services.ledger import compute_day, compute_days, period_range
from app.timeutil import day_bounds_utc, fraction_of_day_elapsed, to_utc_naive

DAY = date(2026, 11, 12)
NOW = to_utc_naive(datetime(2026, 11, 12, 12, 0))  # 台北時間中午 = 一天過一半


def taipei(h, m=0, day=DAY):
    return to_utc_naive(datetime(day.year, day.month, day.day, h, m))


def test_day_bounds_are_taipei_midnight():
    start, end = day_bounds_utc(DAY)
    assert start == datetime(2026, 11, 11, 16, 0)
    assert end == datetime(2026, 11, 12, 16, 0)


def test_fraction_of_day():
    assert fraction_of_day_elapsed(DAY, NOW) == pytest.approx(0.5)
    assert fraction_of_day_elapsed(date(2026, 11, 11), NOW) == 1
    assert fraction_of_day_elapsed(date(2026, 11, 13), NOW) == 0


def test_early_morning_counts_as_today_not_yesterday(db_session, user):
    # 台北 07:30 = UTC 前一天 23:30，必須算在台北的今天
    db_session.add(FoodLog(user_id=user.id, name="早餐", kcal=400, eaten_at=taipei(7, 30)))
    db_session.commit()
    d = compute_day(db_session, user, DAY, NOW)
    assert d.intake == 400
    assert compute_day(db_session, user, date(2026, 11, 11), NOW).intake == 0


def test_full_day_ledger(db_session, user):
    db_session.add_all([
        FoodLog(user_id=user.id, name="麥當勞早餐", kcal=650, eaten_at=taipei(8, 10)),
        FoodLog(user_id=user.id, name="牛肉麵", kcal=850, eaten_at=taipei(11, 20)),
        BurnLog(user_id=user.id, name="羽球", kcal=150, logged_at=taipei(10)),
        DailySteps(user_id=user.id, day=DAY, steps=8000),
        Activity(user_id=user.id, status="finished", started_at=taipei(9), kcal=225, distance_m=4320,
                 steps_during=3000, points=[]),
        Activity(user_id=user.id, status="active", started_at=taipei(11), kcal=999, points=[]),  # 進行中不算
    ])
    db_session.commit()
    d = compute_day(db_session, user, DAY, NOW)

    bmr_full = calc.bmr_mifflin("female", 52, 160, 21)
    assert d.bmr == pytest.approx(bmr_full / 2)
    assert d.intake == 1500
    assert d.manual_burn == 150
    assert d.run_burn == 225
    # 步數扣掉跑步期間的 3000 步
    assert d.steps_kcal == pytest.approx(calc.walking_kcal_from_steps(5000, "female", 160, 52))
    assert d.net == pytest.approx(1500 - (bmr_full / 2 + d.steps_kcal + 150 + 225))
    assert [e.name for e in d.entries] == ["牛肉麵", "羽球", "跑步 4.32 km", "麥當勞早餐"]
    signs = {e.kind: e.kcal > 0 for e in d.entries}
    assert signs == {"food": True, "burn": False, "run": False}
    run = next(e for e in d.entries if e.kind == "run")
    assert run.editable is False and run.deletable is True


def test_other_users_data_is_invisible(db_session, user):
    from app.models import User

    other = User(username="other", display_name="x", password_hash="x")
    db_session.add(other)
    db_session.commit()
    db_session.add(FoodLog(user_id=other.id, name="別人的", kcal=999, eaten_at=taipei(9)))
    db_session.commit()
    assert compute_day(db_session, user, DAY, NOW).intake == 0


def test_incomplete_profile_has_no_bmr(db_session):
    from app.models import User

    u = User(username="nobody", display_name="x", password_hash="x")
    db_session.add(u)
    db_session.commit()
    db_session.add(DailySteps(user_id=u.id, day=DAY, steps=5000))
    db_session.commit()
    d = compute_day(db_session, u, DAY, NOW)
    assert d.bmr == 0 and d.steps_kcal == 0


def test_future_days_are_marked_and_empty(db_session, user):
    days = compute_days(db_session, user, date(2026, 11, 11), date(2026, 11, 14), NOW)
    assert [d.future for d in days] == [False, False, True, True]
    assert days[0].bmr == pytest.approx(calc.bmr_mifflin("female", 52, 160, 21))
    assert days[2].bmr == 0


@pytest.mark.parametrize(
    ("unit", "anchor", "expected"),
    [
        ("day", date(2026, 11, 12), (date(2026, 11, 12), date(2026, 11, 12))),
        ("week", date(2026, 11, 12), (date(2026, 11, 8), date(2026, 11, 14))),  # 週日到週六
        ("week", date(2026, 11, 8), (date(2026, 11, 8), date(2026, 11, 14))),
        ("week", date(2026, 11, 14), (date(2026, 11, 8), date(2026, 11, 14))),
        ("month", date(2026, 11, 12), (date(2026, 11, 1), date(2026, 11, 30))),
        ("month", date(2028, 2, 3), (date(2028, 2, 1), date(2028, 2, 29))),  # 閏年
    ],
)
def test_period_range(unit, anchor, expected):
    assert period_range(unit, anchor) == expected


def test_period_range_rejects_year():
    with pytest.raises(ValueError):
        period_range("year", DAY)
