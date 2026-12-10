"""每日熱量提醒：後端的門檻判斷、提醒文字，以及設定的新增／更新／刪除與狀態查詢。"""
from __future__ import annotations

from datetime import date, datetime
from types import SimpleNamespace

from app.services import reminder


# ---------- 服務層：判斷邏輯（原本在 App 的 Dart，改到後端） ----------
def _pref(deficit: int, surplus: int, minute: int = 0, last_shown_day=None):
    return SimpleNamespace(
        deficit=deficit, surplus=surplus, minute=minute, last_shown_day=last_shown_day
    )


def test_classify_by_sign():
    assert reminder.classify(120) == reminder.SURPLUS
    assert reminder.classify(-120) == reminder.DEFICIT
    assert reminder.classify(0) == reminder.BALANCED


def test_title_matches_state():
    assert reminder.title_for(50) == "今日熱量收支為盈餘"
    assert reminder.title_for(-50) == "今日熱量收支為赤字"
    assert reminder.title_for(0) == "今日熱量收支平衡"


def test_out_of_range_boundaries():
    pref = _pref(deficit=300, surplus=200)
    # 落在 [-300, +200] 之內（含邊界）不算超出
    assert not reminder.is_out_of_range(0, pref)
    assert not reminder.is_out_of_range(-300, pref)
    assert not reminder.is_out_of_range(200, pref)
    # 超出區間
    assert reminder.is_out_of_range(-301, pref)
    assert reminder.is_out_of_range(201, pref)


def test_evaluate_within_range_has_no_warning():
    s = reminder.evaluate(-100.4, _pref(deficit=300, surplus=200))
    assert s.net == -100  # 會四捨五入
    assert s.state == reminder.DEFICIT
    assert s.title == "今日熱量收支為赤字"
    assert s.out_of_range is False
    assert s.warning is None
    assert s.note == reminder.ESTIMATE_NOTE


def test_evaluate_out_of_range_has_warning():
    s = reminder.evaluate(500, _pref(deficit=300, surplus=200))
    assert s.state == reminder.SURPLUS
    assert s.out_of_range is True
    assert s.warning == reminder.OUT_OF_RANGE_WARNING


def test_is_due_at_or_after_minute():
    pref = _pref(0, 0, minute=20 * 60)  # 20:00
    assert not reminder.is_due(pref, datetime(2026, 12, 10, 19, 59))
    assert reminder.is_due(pref, datetime(2026, 12, 10, 20, 0))
    assert reminder.is_due(pref, datetime(2026, 12, 10, 23, 30))


def test_is_shown_today_only_for_today_or_later():
    today = date(2026, 12, 10)
    assert not reminder.is_shown_today(_pref(0, 0, last_shown_day=None), today)
    assert not reminder.is_shown_today(_pref(0, 0, last_shown_day=date(2026, 12, 9)), today)
    assert reminder.is_shown_today(_pref(0, 0, last_shown_day=today), today)


def test_is_pending_requires_due_and_not_shown():
    now = datetime(2026, 12, 10, 21, 0)  # 已過 20:00
    assert reminder.is_pending(_pref(0, 0, minute=20 * 60, last_shown_day=None), now)
    # 今天已提醒過 → 不再 pending
    assert not reminder.is_pending(
        _pref(0, 0, minute=20 * 60, last_shown_day=date(2026, 12, 10)), now
    )
    # 還沒到時間 → 不 pending
    assert not reminder.is_pending(
        _pref(0, 0, minute=23 * 60, last_shown_day=None), datetime(2026, 12, 10, 21, 0)
    )


# ---------- 設定的新增／更新／刪除 ----------
def test_preference_default_disabled(client, auth):
    r = client.get("/reminder/preference", headers=auth)
    assert r.status_code == 200
    assert r.json() == {"enabled": False, "deficit": None, "surplus": None, "minute": None}


def test_put_then_get_preference(client, auth):
    body = {"deficit": 300, "surplus": 200, "minute": 21 * 60}  # 21:00
    r = client.put("/reminder/preference", json=body, headers=auth)
    assert r.status_code == 200
    assert r.json() == {"enabled": True, "deficit": 300, "surplus": 200, "minute": 1260}
    got = client.get("/reminder/preference", headers=auth).json()
    assert got == {"enabled": True, "deficit": 300, "surplus": 200, "minute": 1260}


def test_put_updates_existing(client, auth):
    client.put("/reminder/preference", json={"deficit": 300, "surplus": 200, "minute": 600}, headers=auth)
    client.put("/reminder/preference", json={"deficit": 100, "surplus": 500, "minute": 1200}, headers=auth)
    got = client.get("/reminder/preference", headers=auth).json()
    assert got == {"enabled": True, "deficit": 100, "surplus": 500, "minute": 1200}


def test_delete_preference(client, auth):
    client.put("/reminder/preference", json={"deficit": 300, "surplus": 200, "minute": 600}, headers=auth)
    r = client.delete("/reminder/preference", headers=auth)
    assert r.status_code == 200
    assert r.json()["enabled"] is False
    assert client.get("/reminder/preference", headers=auth).json()["enabled"] is False
    # 沒有設定時再刪一次也回成功
    assert client.delete("/reminder/preference", headers=auth).json()["enabled"] is False


def test_put_rejects_invalid(client, auth):
    for bad in (
        {"deficit": -1, "surplus": 200, "minute": 600},
        {"deficit": 300, "surplus": -5, "minute": 600},
        {"deficit": 300, "surplus": 200, "minute": 1440},
        {"deficit": 300, "surplus": 200, "minute": -1},
    ):
        assert client.put("/reminder/preference", json=bad, headers=auth).status_code == 422


def test_requires_auth(client):
    assert client.get("/reminder/preference").status_code == 401
    assert client.get("/reminder/status").status_code == 401
    assert client.put("/reminder/preference", json={"deficit": 0, "surplus": 0, "minute": 0}).status_code == 401


# ---------- 狀態 ----------
def test_status_without_preference_disabled(client, auth):
    r = client.get("/reminder/status", headers=auth)
    assert r.status_code == 200
    assert r.json()["enabled"] is False


def test_status_surplus_out_of_range(client, auth):
    # 設一個很窄的盈餘上限，再吃一大筆，淨熱量就會超出區間、狀態為盈餘
    client.put("/reminder/preference", json={"deficit": 2000, "surplus": 100, "minute": 600}, headers=auth)
    client.post("/foods", json={"name": "大餐", "kcal": 6000}, headers=auth)
    body = client.get("/reminder/status", headers=auth).json()
    assert body["enabled"] is True
    assert body["net"] > 100
    assert body["state"] == "surplus"
    assert body["out_of_range"] is True
    assert body["warning"] == reminder.OUT_OF_RANGE_WARNING
    assert body["title"] == "今日熱量收支為盈餘"


def test_status_deficit_within_range(client, auth):
    # 沒吃東西：淨熱量為負（基礎代謝），設一個寬的赤字上限 → 在區間內
    client.put("/reminder/preference", json={"deficit": 5000, "surplus": 5000, "minute": 600}, headers=auth)
    body = client.get("/reminder/status", headers=auth).json()
    assert body["enabled"] is True
    assert body["net"] < 0
    assert body["state"] == "deficit"
    assert body["out_of_range"] is False
    assert body["warning"] is None


# ---------- 提醒時間與跨裝置去重（due / pending / ack） ----------
def test_status_due_and_pending_then_ack(client, auth):
    # minute=0：今天一定已到提醒時間 → due 且尚未提醒過 → pending
    client.put("/reminder/preference", json={"deficit": 5000, "surplus": 5000, "minute": 0}, headers=auth)
    body = client.get("/reminder/status", headers=auth).json()
    assert body["due"] is True
    assert body["shown_today"] is False
    assert body["pending"] is True

    # 顯示後 ack：標記今天已提醒 → 不再 pending
    ack = client.post("/reminder/ack", headers=auth).json()
    assert ack["ok"] is True
    after = client.get("/reminder/status", headers=auth).json()
    assert after["shown_today"] is True
    assert after["pending"] is False


def test_status_not_due_is_not_pending(client, auth):
    # minute=1439（23:59）：除非正好在那一分鐘，否則今天尚未到時間 → 不 pending
    client.put("/reminder/preference", json={"deficit": 5000, "surplus": 5000, "minute": 1439}, headers=auth)
    body = client.get("/reminder/status", headers=auth).json()
    if body["due"]:  # 幾乎不會發生（剛好 23:59）；成立時 pending 也應為 True
        assert body["pending"] is True
    else:
        assert body["pending"] is False


def test_ack_without_preference_returns_false(client, auth):
    assert client.post("/reminder/ack", headers=auth).json()["ok"] is False


def test_ack_is_idempotent(client, auth):
    client.put("/reminder/preference", json={"deficit": 100, "surplus": 100, "minute": 0}, headers=auth)
    first = client.post("/reminder/ack", headers=auth).json()
    second = client.post("/reminder/ack", headers=auth).json()
    assert first["ok"] is True and second["ok"] is True
    assert first["last_shown_day"] == second["last_shown_day"]


def test_updating_preference_keeps_last_shown(client, auth):
    """改門檻或時間不應該讓『今天已提醒』失效（否則改設定會重複提醒）。"""
    client.put("/reminder/preference", json={"deficit": 100, "surplus": 100, "minute": 0}, headers=auth)
    client.post("/reminder/ack", headers=auth)
    client.put("/reminder/preference", json={"deficit": 500, "surplus": 500, "minute": 0}, headers=auth)
    assert client.get("/reminder/status", headers=auth).json()["shown_today"] is True


def test_delete_then_recreate_clears_last_shown(client, auth):
    """停用再重新設定，是全新的提醒：今天還沒提醒過。"""
    client.put("/reminder/preference", json={"deficit": 100, "surplus": 100, "minute": 0}, headers=auth)
    client.post("/reminder/ack", headers=auth)
    client.delete("/reminder/preference", headers=auth)
    client.put("/reminder/preference", json={"deficit": 100, "surplus": 100, "minute": 0}, headers=auth)
    assert client.get("/reminder/status", headers=auth).json()["shown_today"] is False


def test_status_net_reflects_food_and_burn(client, auth):
    client.put("/reminder/preference", json={"deficit": 100, "surplus": 100, "minute": 0}, headers=auth)
    before = client.get("/reminder/status", headers=auth).json()["net"]
    client.post("/foods", json={"name": "飯", "kcal": 800}, headers=auth)
    client.post("/burns", json={"name": "跑步", "kcal": 300}, headers=auth)
    after = client.get("/reminder/status", headers=auth).json()["net"]
    assert after == before + 800 - 300


def test_preferences_are_isolated_per_user(client, auth, db_session):
    """一個使用者的提醒設定不會影響到另一個使用者。"""
    from app.models import User
    from app.security import hash_password

    client.put("/reminder/preference", json={"deficit": 123, "surplus": 456, "minute": 60}, headers=auth)
    other = User(username="other", display_name="別人", password_hash=hash_password("abc12345"))
    db_session.add(other)
    db_session.commit()
    token = client.post("/auth/login", json={"username": "other", "password": "abc12345"}).json()["token"]
    other_auth = {"Authorization": f"Bearer {token}"}
    assert client.get("/reminder/preference", headers=other_auth).json()["enabled"] is False
    # 原使用者的設定不受影響
    assert client.get("/reminder/preference", headers=auth).json()["deficit"] == 123
