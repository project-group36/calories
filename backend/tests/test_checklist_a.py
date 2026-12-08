"""電腦 A 測試清單（帳號、個人資料、帳號設定、歷史紀錄、公式）的後端自動化測試。

對照「熱量收支 App 分工測試清單」電腦 A 的每一項；畫面上的行為（輸入過濾、按鈕狀態、顏色）
另外在 mobile/test/checklist_a_test.dart 用 Flutter widget test 測。
"""
from __future__ import annotations

import re
from datetime import date, timedelta

import pytest
from sqlalchemy import select

from app.models import User
from app.timeutil import local_today

from .test_tools import seed_tool

CJK = re.compile(r"[一-鿿]")


def register(client, username="new.user", password="abc12345", name="小明"):
    return client.post("/auth/register", json={"display_name": name, "username": username, "password": password})


def login(client, username, password):
    return client.post("/auth/login", json={"username": username, "password": password})


def bearer(token: str) -> dict:
    return {"Authorization": f"Bearer {token}"}


def error_msg(resp) -> str:
    """和 App（api.dart 的 _errorMessage）一樣取出第一則錯誤訊息。"""
    detail = resp.json()["detail"]
    if isinstance(detail, str):
        return detail
    return detail[0]["msg"].replace("Value error, ", "")


PROFILE = {"gender": "female", "birthday": "2005-03-18", "height_cm": 160, "weight_kg": 52}


@pytest.fixture
def new_user(client):
    """新註冊、已填好個人資料的帳號。"""
    token = register(client, username="Test.User1").json()["token"]
    client.put("/users/me", headers=bearer(token), json=PROFILE)
    return bearer(token)


# ======================= 註冊與登入 =======================
def test_a1_uppercase_username_stored_lowercase(client):
    r = register(client, username="Test.User1")
    assert r.status_code == 201
    me = client.get("/users/me", headers=bearer(r.json()["token"])).json()
    assert me["username"] == "test.user1"  # 設定頁顯示 @test.user1


@pytest.mark.parametrize("username", [".abc", "abc.", "a..b", "中文", "a-b", "a" * 31])
def test_a2_bad_usernames_rejected_with_reason(client, username):
    r = register(client, username=username)
    assert r.status_code == 422
    assert CJK.search(error_msg(r)), f"錯誤訊息應為中文說明：{error_msg(r)!r}"


@pytest.mark.parametrize("password", ["abc1234", "abcdefgh", "12345678", "abc 12345"])
def test_a3_bad_passwords_rejected(client, password):
    r = register(client, password=password)
    assert r.status_code == 422
    assert CJK.search(error_msg(r))


@pytest.mark.parametrize("second", ["test.user1", "TEST.USER1", "Test.User1"])
def test_a4_duplicate_username_any_case(client, second):
    assert register(client, username="Test.User1").status_code == 201
    r = register(client, username=second)
    assert r.status_code == 409
    assert error_msg(r) == "這個帳號已經有人使用"


def test_a5_new_account_must_fill_profile_first(client):
    r = register(client)
    assert r.json()["profile_complete"] is False
    h = bearer(r.json()["token"])
    assert client.get("/users/me", headers=h).json()["profile_complete"] is False
    # 個人資料沒填完前不能開始跑步（避免算不出熱量）
    assert client.post("/activities", headers=h).status_code == 400
    client.put("/users/me", headers=h, json=PROFILE)
    assert login(client, "new.user", "abc12345").json()["profile_complete"] is True


def test_a6_wrong_password_and_uppercase_login(client):
    register(client, username="Test.User1")
    bad = login(client, "test.user1", "wrong1234")
    assert bad.status_code == 401 and error_msg(bad) == "帳號或密碼錯誤"
    nobody = login(client, "nobody", "abc12345")
    assert nobody.status_code == 401 and error_msg(nobody) == "帳號或密碼錯誤"  # 不洩漏帳號是否存在
    assert login(client, "TEST.USER1", "abc12345").status_code == 200
    assert login(client, "  Test.User1 ", "abc12345").status_code == 200


def test_a7_token_keeps_login_and_bad_token_rejected(client):
    token = register(client).json()["token"]
    # 「關掉 App 再開」= 用存起來的同一個 token 再呼叫
    assert client.get("/users/me", headers=bearer(token)).status_code == 200
    assert client.get("/users/me", headers=bearer(token)).status_code == 200
    assert client.get("/users/me", headers=bearer(token + "x")).status_code == 401
    assert client.get("/users/me").status_code == 401


def test_a7_register_missing_name_has_chinese_reason(client):
    r = register(client, name="")
    assert r.status_code == 422
    assert CJK.search(error_msg(r)), f"錯誤訊息應為中文：{error_msg(r)!r}"


# ======================= 個人資料 =======================
def test_a8_profile_shows_bmi_category_bmr_age(client, new_user):
    me = client.get("/users/me", headers=new_user).json()
    today = local_today()
    age = today.year - 2005 - ((today.month, today.day) < (3, 18))
    bmr = 10 * 52 + 6.25 * 160 - 5 * age - 161
    assert me["age"] == age
    assert me["bmi"] == round(52 / 1.6**2, 1) == 20.3
    assert me["bmi_category"] == "正常範圍"
    assert me["bmr"] == round(bmr)


@pytest.mark.parametrize(
    "field,value",
    [("height_cm", 20), ("weight_kg", 500), ("birthday", (date.today() + timedelta(days=1)).isoformat())],
)
def test_a9_unreasonable_profile_rejected_with_chinese_reason(client, new_user, field, value):
    r = client.put("/users/me", headers=new_user, json={field: value})
    assert r.status_code == 422
    assert CJK.search(error_msg(r)), f"錯誤訊息應為中文：{error_msg(r)!r}"
    assert client.get("/users/me", headers=new_user).json()[field] != value  # 沒有被存進去


@pytest.mark.parametrize("field,value", [("height_cm", "abc"), ("gender", "other"), ("birthday", "2005-13-40")])
def test_a9_malformed_profile_values_have_chinese_reason(client, new_user, field, value):
    r = client.put("/users/me", headers=new_user, json={field: value})
    assert r.status_code == 422
    assert CJK.search(error_msg(r)), f"錯誤訊息應為中文：{error_msg(r)!r}"


def test_a10_weight_change_updates_home_bmr(client, new_user):
    before = client.get("/summary/today", headers=new_user).json()
    client.put("/users/me", headers=new_user, json={"weight_kg": 62})
    after = client.get("/summary/today", headers=new_user).json()
    assert after["bmr_daily"] - before["bmr_daily"] == 100  # Mifflin：每公斤 10 kcal
    assert after["bmr"] >= before["bmr"]  # 累計基礎代謝（今天已過比例）也跟著變大


# ======================= 帳號設定 =======================
JPEG = b"\xff\xd8\xff\xe0" + b"1" * 200
PNG = b"\x89PNG\r\n\x1a\n" + b"2" * 200


def test_a11_avatar_change_remove_and_survives_relogin(client, new_user):
    up = client.put("/users/me/avatar", headers=new_user, files={"image": ("a.jpg", JPEG, "image/jpeg")})
    assert up.status_code == 200 and up.json()["avatar_version"] is not None
    # 登出再登入（新 token）頭像還在
    token2 = login(client, "test.user1", "abc12345").json()["token"]
    assert client.get("/users/me/avatar", headers=bearer(token2)).content == JPEG
    # 換成 PNG
    client.put("/users/me/avatar", headers=new_user, files={"image": ("b.png", PNG, "image/png")})
    got = client.get("/users/me/avatar", headers=new_user)
    assert got.content == PNG and got.headers["content-type"] == "image/png"
    # 移除頭像 → 沒有 avatar_version，App 改顯示名字最後一個字
    gone = client.delete("/users/me/avatar", headers=new_user).json()
    assert gone["avatar_version"] is None and gone["display_name"][-1] == "明"
    assert client.get("/users/me/avatar", headers=new_user).status_code == 404


def test_a11_avatar_of_other_user_not_visible(client, new_user):
    client.put("/users/me/avatar", headers=new_user, files={"image": ("a.jpg", JPEG, "image/jpeg")})
    other = bearer(register(client, username="someone").json()["token"])
    assert client.get("/users/me/avatar", headers=other).status_code == 404


@pytest.mark.parametrize("username", ["", " ", "has space", "中文", "a-b", "a..b", ".abc", "abc.", "a" * 31])
def test_a12_change_username_bad_values(client, new_user, username):
    r = client.put("/users/me/username", headers=new_user, json={"username": username})
    assert r.status_code == 422
    assert CJK.search(error_msg(r))


def test_a13_change_username_to_taken(client, new_user):
    register(client, username="demo")
    for name in ("demo", "DEMO"):
        r = client.put("/users/me/username", headers=new_user, json={"username": name})
        assert r.status_code == 409 and error_msg(r) == "這個帳號已經有人使用"


def test_a14_change_username_keeps_login_and_switches_login_name(client, new_user):
    r = client.put("/users/me/username", headers=new_user, json={"username": "New.Name_2"})
    assert r.status_code == 200 and r.json()["username"] == "new.name_2"
    assert client.get("/users/me", headers=new_user).status_code == 200  # 仍維持登入
    assert login(client, "new.name_2", "abc12345").status_code == 200
    assert login(client, "test.user1", "abc12345").status_code == 401
    # 舊帳號名稱釋出後別人可以註冊
    assert register(client, username="test.user1").status_code == 201


def test_a15_change_password_flow(client, new_user):
    bad = client.put("/users/me/password", headers=new_user,
                     json={"current_password": "wrong1234", "new_password": "newpass99"})
    assert bad.status_code == 400 and error_msg(bad) == "目前的密碼不正確"
    for weak in ("abc1234", "abcdefgh", "12345678", "abc 12345"):
        r = client.put("/users/me/password", headers=new_user,
                       json={"current_password": "abc12345", "new_password": weak})
        assert r.status_code == 422, weak
    ok = client.put("/users/me/password", headers=new_user,
                    json={"current_password": "abc12345", "new_password": "newpass99"})
    assert ok.status_code == 204
    assert login(client, "test.user1", "newpass99").status_code == 200
    assert login(client, "test.user1", "abc12345").status_code == 401


# ======================= 歷史紀錄（demo 帳號） =======================
@pytest.fixture
def demo(client, db_session, monkeypatch):
    """照清單步驟 4 執行 seed_demo（21 天），回傳 demo 帳號的 header。"""

    class _Ctx:
        def __enter__(self):
            return db_session

        def __exit__(self, *a):
            return False

    monkeypatch.setattr(seed_tool, "SessionLocal", _Ctx)
    monkeypatch.setattr(seed_tool, "init_db", lambda: None)
    seed_tool.seed(days=21, username="demo", password="demo1234", reset=True)
    assert db_session.scalar(select(User).where(User.username == "demo")) is not None
    return bearer(login(client, "demo", "demo1234").json()["token"])


def hist(client, h, unit, on: date | None = None):
    params = {"unit": unit}
    if on:
        params["on"] = on.isoformat()
    r = client.get("/history", headers=h, params=params)
    assert r.status_code == 200, r.text
    return r.json()


def test_a16_switch_units_and_arrows(client, demo):
    today = local_today()
    d = hist(client, demo, "day")
    assert d["start"] == d["end"] == today.isoformat() and len(d["days"]) == 1
    # 左右箭頭：日 ±1、週 ±7、月換月
    assert hist(client, demo, "day", today - timedelta(days=1))["start"] == (today - timedelta(days=1)).isoformat()
    w = hist(client, demo, "week")
    start = date.fromisoformat(w["start"])
    assert start.weekday() == 6 and len(w["days"]) == 7  # 週日開頭
    prev = hist(client, demo, "week", today - timedelta(days=7))
    assert date.fromisoformat(prev["start"]) == start - timedelta(days=7)
    m = hist(client, demo, "month")
    assert date.fromisoformat(m["start"]) == today.replace(day=1)
    first_prev = (today.replace(day=1) - timedelta(days=1)).replace(day=1)
    pm = hist(client, demo, "month", first_prev)
    assert pm["start"] == first_prev.isoformat()
    assert date.fromisoformat(pm["end"]) == today.replace(day=1) - timedelta(days=1)


def test_a17_week_has_values_future_empty_and_totals(client, demo):
    today = local_today()
    w = hist(client, demo, "week", today - timedelta(days=7))  # 上週一定全部有資料
    for d in w["days"]:
        assert d["future"] is False
        assert d["intake"] > 0 and d["burn"] > 0
        assert d["net"] == d["intake"] - d["burn"]
    assert w["total_net"] == sum(d["net"] for d in w["days"])
    assert w["avg_net"] == round(w["total_net"] / 7)

    this = hist(client, demo, "week")
    for d in this["days"]:
        is_future = date.fromisoformat(d["date"]) > today
        assert d["future"] is is_future
        if is_future:
            assert d["intake"] is None and d["burn"] is None and d["net"] is None
    past = [d for d in this["days"] if not d["future"]]
    assert this["avg_net"] == round(this["total_net"] / len(past))


def test_a18_month_colors_and_future_days(client, demo, db_session):
    from datetime import datetime, time

    from sqlalchemy import select

    from app.models import BurnLog, FoodLog, User
    from app.timeutil import to_utc_naive

    today = local_today()
    m = hist(client, demo, "month")
    for d in m["days"]:
        day = date.fromisoformat(d["date"])
        assert d["future"] is (day > today)

    # 不靠隨機示範資料是否剛好有紅有綠：自己放可控資料，確保綠（攝取>消耗）和紅（消耗>攝取）各一天。
    uid = db_session.scalar(select(User.id).where(User.username == "demo"))
    noon = lambda d: to_utc_naive(datetime.combine(d, time(12, 0)))  # noqa: E731
    green_day, red_day = today - timedelta(days=2), today - timedelta(days=1)
    db_session.add(FoodLog(user_id=uid, name="大餐", kcal=5000, eaten_at=noon(green_day), source="manual"))
    db_session.add(BurnLog(user_id=uid, name="馬拉松", kcal=5000, logged_at=noon(red_day)))
    db_session.commit()

    assert hist(client, demo, "day", green_day)["days"][0]["net"] > 0  # 綠
    assert hist(client, demo, "day", red_day)["days"][0]["net"] < 0  # 紅


def test_a19_day_detail_lists_bmr_and_steps(client, demo):
    today = local_today()
    past = hist(client, demo, "day", today - timedelta(days=3))["day_detail"]
    assert past["bmr"] == past["bmr_daily"]  # 過去的日子 = 全天
    assert past["steps"] > 0 and past["steps_kcal"] > 0
    now = hist(client, demo, "day")["day_detail"]
    assert now["bmr"] <= now["bmr_daily"]  # 今天 = 截至目前
    # 使用者紀錄可以改刪；跑步不能改只能刪；基礎代謝和步數不在 entries 裡（App 另外列出，不能改刪）
    for e in past["entries"]:
        assert e["kind"] in {"food", "burn", "run"}
        assert e["editable"] is (e["kind"] != "run")


def test_a19_step_row_counts_walking_steps_only(client, demo, db_session):
    """日檢視「步數」寫「N 步（不含跑步）」，N 必須扣掉跑步期間的步數，和步數熱量一致。"""
    from app.models import Activity
    from app.timeutil import to_local

    runs = db_session.scalars(select(Activity)).all()
    assert runs, "demo 資料應有跑步紀錄"
    for a in runs:
        day = to_local(a.started_at).date()
        d = hist(client, demo, "day", day)["day_detail"]
        assert d["walking_steps"] == d["steps"] - a.steps_during
        assert d["steps_kcal"] == round(52 * 0.5 * d["walking_steps"] * 160 * 0.413 / 100 / 1000)


@pytest.mark.parametrize("back", range(0, 22))
def test_a20_day_detail_adds_up_to_totals(client, demo, back):
    """清單：挑一天手算，明細加總等於上方攝取、消耗和 Total。21 天全部驗。

    日檢視上方的數字來自 days[0]，明細來自 day_detail（基礎代謝、步數、各筆紀錄），兩者都是四捨五入後的整數。
    """
    h = hist(client, demo, "day", local_today() - timedelta(days=back))
    top = h["days"][0]
    d = h["day_detail"]
    rows = [-d["bmr"], -d["steps_kcal"]] + [e["kcal"] for e in d["entries"]]
    assert sum(r for r in rows if r > 0) == top["intake"]
    assert -sum(r for r in rows if r < 0) == top["burn"]
    assert sum(rows) == top["net"]
    # 首頁（summary）用的是同一份數字
    assert (d["intake"], d["burn"], d["net"]) == (top["intake"], top["burn"], top["net"])


def test_a20_history_requires_login_and_hides_others(client, demo):
    assert client.get("/history").status_code == 401
    other = bearer(register(client, username="someone").json()["token"])
    w = hist(client, other, "week", local_today() - timedelta(days=7))
    assert not any(d["intake"] for d in w["days"])  # 看不到 demo 的資料（0 或建帳號前的空白）


@pytest.mark.parametrize("params", [{"unit": "year"}, {"unit": "week", "on": "2026-02-30"}])
def test_a20_history_bad_params_rejected(client, demo, params):
    assert client.get("/history", headers=demo, params=params).status_code == 422


# ======================= 詳細資訊 =======================
def test_a21_formulas_cover_all_calculations(client):
    r = client.get("/formulas")
    assert r.status_code == 200
    items = r.json()
    titles = " ".join(f["title"] for f in items)
    for keyword in ("BMI", "基礎代謝", "步數", "跑步", "GPS", "跑幾公里"):
        assert keyword in titles, keyword
    for f in items:
        assert set(f) == {"title", "formula", "note"}
        assert f["title"].strip() and f["note"].strip()
    assert any("不是醫療建議" in f["note"] for f in items)
