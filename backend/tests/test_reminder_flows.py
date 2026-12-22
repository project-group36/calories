"""以相同的台北時間比對首頁和提醒視窗，測試不依賴電腦時區。"""

from datetime import datetime, timedelta

import pytest

from app.routers import logs, reminder, summary
from app.services import ledger
from app.timeutil import local_today


@pytest.fixture
def clock(monkeypatch):
    def move_to(local_time):
        now = datetime.fromisoformat(local_time) - timedelta(hours=8)
        for module in (reminder, ledger, logs):
            monkeypatch.setattr(module, "utcnow", lambda: now)
        for module in (reminder, summary, logs):
            monkeypatch.setattr(module, "local_today", lambda: local_today(now))

    move_to("2027-01-01T12:00:00")
    return move_to


def enable(client, auth, minute):
    settings = {"minute": minute, "surplus": 100, "deficit": 200}
    response = client.put("/reminder/preference", headers=auth, json=settings)
    assert response.status_code == 200
    assert response.json()["enabled"]


def status(client, auth):
    response = client.get("/reminder/status", headers=auth)
    assert response.status_code == 200
    return response.json()


def test_last_minute_reminder_resets_at_new_year(client, auth, clock):
    clock("2026-12-31T23:58:59")
    enable(client, auth, 1439)
    assert not status(client, auth)["due"]
    clock("2026-12-31T23:59:00")
    assert status(client, auth)["pending"]
    ack = client.post("/reminder/ack", headers=auth)
    assert ack.json()["last_shown_day"] == "2026-12-31"
    assert not status(client, auth)["pending"]

    clock("2027-01-01T00:00:00")
    midnight = status(client, auth)
    assert not midnight["shown_today"]
    assert not midnight["pending"]
    assert midnight["net"] == 0
    clock("2027-01-01T23:59:59")
    assert status(client, auth)["pending"]


@pytest.mark.parametrize(
    "target,state,warning",
    [
        (-201, "deficit", True),
        (-200, "deficit", False),
        (0, "balanced", False),
        (100, "surplus", False),
        (101, "surplus", True),
    ],
)
def test_warning_uses_same_rounded_balance_as_dashboard(client, auth, clock, target, state, warning):
    enable(client, auth, 720)
    client.put("/steps/today", headers=auth, json={"steps": 4500})
    burn = client.get("/summary/today", headers=auth).json()["burn"]
    # 兩筆各有 0.4 的尾數。若先加總才取整，剛好在門檻的數字會偏一。
    for amount in (100.4, burn + target - 100 + 0.4):
        response = client.post("/foods", headers=auth, json={"name": "輕食", "kcal": amount})
        assert response.status_code == 201
    home = client.get("/summary/today", headers=auth).json()
    notice = status(client, auth)
    assert notice["net"] == home["net"] == target
    assert notice["state"] == state
    assert notice["out_of_range"] is warning
    assert bool(notice["warning"]) is warning
    assert notice["pending"]


def test_correction_after_ack_updates_balance_but_does_not_alert_twice(client, auth, clock):
    enable(client, auth, 0)
    before = status(client, auth)
    assert before["pending"]
    client.post("/reminder/ack", headers=auth)
    response = client.post("/foods", headers=auth, json={"name": "午餐", "kcal": 750})
    assert response.status_code == 201
    after = status(client, auth)
    assert after["net"] == before["net"] + 750
    assert after["shown_today"] and not after["pending"]
    path = "/foods/" + str(response.json()["id"])
    assert client.delete(path, headers=auth).status_code == 204
    corrected = status(client, auth)
    assert corrected["net"] == before["net"]
    assert not corrected["pending"]
