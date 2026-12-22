"""同一筆收支在首頁、每日明細、週報與月報應該能對得起來。"""

from datetime import date, datetime, timedelta

import pytest

from app.routers import logs, summary
from app.services import ledger


@pytest.fixture
def calendar(monkeypatch):
    # 固定台北時間 2028/3/1 中午，讓閏日、跨月與未來日期的測試不受執行日影響。
    now = datetime(2028, 3, 1, 4)
    monkeypatch.setattr(ledger, "utcnow", lambda: now)
    monkeypatch.setattr(logs, "utcnow", lambda: now)
    monkeypatch.setattr(logs, "local_today", lambda: date(2028, 3, 1))
    monkeypatch.setattr(summary, "local_today", lambda: date(2028, 3, 1))


pytestmark = pytest.mark.usefixtures("calendar")


def history(client, auth, unit, day):
    response = client.get("/history", headers=auth, params={"unit": unit, "on": day})
    assert response.status_code == 200, response.text
    return response.json()


def record(client, auth, resource, name, kcal, **fields):
    response = client.post(
        f"/{resource}", headers=auth, json={"name": name, "kcal": kcal, **fields}
    )
    assert response.status_code == 201, response.text
    return response.json()["id"]


@pytest.mark.parametrize(
    "timestamp,expected_day",
    [
        ("2028-02-29T23:59:59.999999+08:00", "2028-02-29"),
        ("2028-03-01T00:00:00", "2028-03-01"),
        ("2028-02-29T16:00:00Z", "2028-03-01"),
        ("2028-03-01T00:30:00+09:00", "2028-02-29"),
    ],
)
def test_midnight_records_appear_exactly_once(client, auth, timestamp, expected_day):
    record(client, auth, "foods", "宵夜", 320, eaten_at=timestamp)
    record(client, auth, "burns", "散步", 70, logged_at=timestamp)
    for day in ("2028-02-29", "2028-03-01"):
        detail = history(client, auth, "day", day)["day_detail"]
        if day == expected_day:
            assert detail["intake"] == 320
            assert detail["manual_burn"] == 70
            assert {e["name"] for e in detail["entries"]} == {"宵夜", "散步"}
            assert all(e["time"].startswith(day) for e in detail["entries"])
        else:
            assert detail["entries"] == []
            assert detail["intake"] == detail["manual_burn"] == 0


def test_summary_uses_displayed_numbers_after_edits(client, auth):
    # 每筆 100.4 顯示 100，兩筆明細相加應是 200，即使原始總數會進位。
    first = record(client, auth, "foods", "早餐", 100.4)
    record(client, auth, "foods", "點心", 100.4)
    exercise = record(client, auth, "burns", "球類", 20.6)
    record(client, auth, "burns", "伸展", 20.6)
    client.put("/steps/today", json={"steps": 3456}, headers=auth)

    def check(intake, manual):
        home = client.get("/summary/today", headers=auth).json()
        day = history(client, auth, "day", "2028-03-01")
        assert day["day_detail"] == home
        assert home["intake"] == intake
        assert home["manual_burn"] == manual
        assert home["steps_kcal"] > 0
        fixed = home["bmr"] + home["steps_kcal"]
        assert home["burn"] == manual + fixed
        assert home["net"] == sum(e["kcal"] for e in home["entries"]) - fixed
        assert home["net"] == day["total_net"] == day["avg_net"]

    check(200, 42)
    assert client.put(f"/foods/{first}", headers=auth, json={"kcal": 0}).is_success
    assert client.delete(f"/burns/{exercise}", headers=auth).status_code == 204
    check(100, 21)


def test_week_spans_leap_day_and_excludes_future_from_average(client, auth):
    record(client, auth, "foods", "晚餐", 673, eaten_at="2028-02-29T21:10:00")
    record(client, auth, "burns", "跳舞", 110)
    report = history(client, auth, "week", "2028-02-29")
    assert (report["start"], report["end"]) == ("2028-02-27", "2028-03-04")
    assert report["day_detail"] is None
    days = report["days"]
    assert [d["date"] for d in days] == [
        (date(2028, 2, 27) + timedelta(days=n)).isoformat() for n in range(7)
    ]
    assert days[2]["intake"] == 673
    assert days[3]["intake"] == 0
    assert all(d["future"] and d["net"] is None for d in days[4:])
    total = sum(d["net"] for d in days[:4])
    assert report["total_net"] == total
    assert report["avg_net"] == round(total / 4)
    feb = history(client, auth, "month", "2028-02-01")
    assert len(feb["days"]) == 29
    assert feb["days"][-1] == days[2]
    march = history(client, auth, "month", "2028-03-31")
    assert march["days"][0] == days[3]
    assert march["avg_net"] == march["total_net"] == days[3]["net"]


def test_month_without_account_or_entirely_in_future(client, auth):
    for day, flag in [("2025-12-31", "before_signup"), ("2028-04-01", "future")]:
        report = history(client, auth, "month", day)
        assert report["total_net"] == report["avg_net"] == 0
        assert report["days"]
        for entry in report["days"]:
            assert entry[flag]
            assert entry["intake"] is entry["burn"] is entry["net"] is None


def test_backdated_correction_changes_only_original_period(client, auth):
    path = "/summary/today"
    today = client.get(path, headers=auth).json()
    previous = history(client, auth, "month", "2028-02-20")
    food = record(client, auth, "foods", "補登", 450, eaten_at="2028-02-19T13:30:00")
    response = client.put(f"/foods/{food}", headers=auth, json={"name": "午餐", "kcal": 540})
    assert response.status_code == 200
    revised = history(client, auth, "month", "2028-02-20")
    assert revised["total_net"] - previous["total_net"] == 540
    assert revised["days"][18]["intake"] == 540
    assert client.get(path, headers=auth).json() == today
    assert client.delete(f"/foods/{food}", headers=auth).status_code == 204
    assert history(client, auth, "month", "2028-02-20") == previous
