"""騎車與游泳的熱量公式、API 流程。"""
import math

import pytest

from app.services import calc


# ---------- 騎車公式 ----------
def test_cycling_met_brackets():
    mps = lambda kmh: kmh * 1000 / 60  # km/h → m/min  # noqa: E731
    assert calc.cycling_met(mps(10)) == 4.0
    assert calc.cycling_met(mps(18)) == 6.8
    assert calc.cycling_met(mps(20)) == 8.0
    assert calc.cycling_met(mps(23)) == 10.0
    assert calc.cycling_met(mps(28)) == 12.0
    assert calc.cycling_met(mps(35)) == 15.8


def test_cycling_kcal_flat_is_met_times_weight_times_hours():
    # 20 km/h（MET 8.0）平地騎 30 分鐘、60 kg → 8 × 60 × 0.5 = 240
    speed = 20 * 1000 / 60
    assert calc.cycling_kcal(speed, grade=0.0, minutes=30, weight_kg=60) == pytest.approx(240)


def test_cycling_kcal_adds_hill_work():
    speed = 20 * 1000 / 60
    minutes = 30
    flat = calc.cycling_kcal(speed, 0.0, minutes, 60)
    # 坡度 5%：這段爬升 = 0.05 × 速度 × 分鐘
    rise = 0.05 * speed * minutes
    uphill = calc.cycling_kcal(speed, 0.05, minutes, 60)
    expected_hill = (60 + 8) * 9.81 * rise / 4184 / 0.24
    assert uphill - flat == pytest.approx(expected_hill)
    assert uphill > flat


def test_cycling_downhill_not_rewarded():
    speed = 20 * 1000 / 60
    assert calc.cycling_kcal(speed, -0.1, 30, 60) == pytest.approx(calc.cycling_kcal(speed, 0.0, 30, 60))


# ---------- 游泳公式 ----------
def test_swim_kcal_with_distance_excludes_rest():
    # 中等（MET 8.3）、游 600 m → 實際 600÷35 ≈ 17.14 分，和休息多久無關
    k = calc.swim_kcal("moderate", distance_m=600, elapsed_s=60 * 60, weight_kg=60)
    assert k == pytest.approx(8.3 * 60 * (600 / 35 / 60))


def test_swim_active_time_capped_by_elapsed():
    # 距離灌水（5000 m）但只游了 10 分鐘 → 以 10 分鐘為上限
    k = calc.swim_kcal("moderate", distance_m=5000, elapsed_s=600, weight_kg=60)
    assert k == pytest.approx(8.3 * 60 * (10 / 60))


def test_swim_harder_intensity_burns_more_for_same_distance():
    # 同樣距離，強度越高熱量越多（符合直覺：游越用力消耗越多）
    light = calc.swim_kcal("light", 500, 60 * 60, 60)
    moderate = calc.swim_kcal("moderate", 500, 60 * 60, 60)
    vigorous = calc.swim_kcal("vigorous", 500, 60 * 60, 60)
    assert light < moderate < vigorous


# ---------- API 流程 ----------
def _complete_profile(client, h):
    client.put("/users/me", json={"gender": "male", "birthday": "2004-01-01", "height_cm": 175, "weight_kg": 70},
               headers=h)


def test_cycle_flow_uses_cycling_formula(client, auth):
    _complete_profile(client, auth)
    a = client.post("/activities", json={"type": "cycle"}, headers=auth).json()
    assert a["type"] == "cycle"
    # 兩點相距約 20 km/h、60 秒
    pts = [
        {"lat": 24.7930, "lng": 120.9935, "t": 0, "seg": 0},
        {"lat": 24.7930, "lng": 120.9935 + 0.00328, "t": 60, "seg": 0},  # 約 333 m / 60 s ≈ 20 km/h
    ]
    client.post(f"/activities/{a['id']}/points", json={"points": pts}, headers=auth)
    done = client.post(f"/activities/{a['id']}/finish", json={"duration_s": 60}, headers=auth).json()
    assert done["status"] == "finished"
    assert done["kcal"] > 0
    assert done["distance_km"] > 0


def test_swim_flow_no_gps(client, auth):
    _complete_profile(client, auth)
    a = client.post("/activities", json={"type": "swim", "intensity": "moderate"}, headers=auth).json()
    assert a["type"] == "swim" and a["intensity"] == "moderate"
    # 游泳不能上傳 GPS
    assert client.post(f"/activities/{a['id']}/points",
                       json={"points": [{"lat": 24, "lng": 120, "t": 0}]}, headers=auth).status_code == 409
    done = client.post(f"/activities/{a['id']}/finish",
                       json={"duration_s": 20 * 60, "distance_m": 600}, headers=auth).json()
    assert done["type"] == "swim"
    assert done["distance_km"] == pytest.approx(0.6, abs=0.01)
    # 600 m ÷ 35 ≈ 17.14 分實際游泳時間（<20 分碼表，不觸發上限）
    assert done["kcal"] == round(8.3 * 70 * (600 / 35 / 60))


def test_swim_finish_requires_distance(client, auth):
    _complete_profile(client, auth)
    a = client.post("/activities", json={"type": "swim", "intensity": "light"}, headers=auth).json()
    # 沒有距離 → 擋下，不能結束
    r = client.post(f"/activities/{a['id']}/finish", json={"duration_s": 20 * 60}, headers=auth)
    assert r.status_code == 400
    assert "距離" in r.json()["detail"]
    # 補上距離就能結束
    done = client.post(f"/activities/{a['id']}/finish",
                       json={"duration_s": 60 * 60, "distance_m": 700}, headers=auth).json()
    assert done["status"] == "finished"
    assert done["kcal"] == round(6.0 * 70 * (700 / 35 / 60))


def test_cycle_and_swim_show_in_history(client, auth, db_session):
    from datetime import datetime

    from app.models import Activity
    from app.timeutil import to_utc_naive

    _complete_profile(client, auth)
    user = client.get("/users/me", headers=auth)
    uid = db_session.scalar(__import__("sqlalchemy").text("select id from users limit 1"))
    when = to_utc_naive(datetime(2026, 11, 20, 10, 0))
    db_session.add(Activity(user_id=uid, type="cycle", status="finished", started_at=when,
                            ended_at=when, duration_s=1200, distance_m=6000, kcal=160, points=[]))
    db_session.add(Activity(user_id=uid, type="swim", status="finished", started_at=when,
                            ended_at=when, duration_s=900, distance_m=600, kcal=130, points={"intensity": "moderate"}))
    db_session.commit()
    day = client.get("/history", params={"unit": "day", "on": "2026-11-20"}, headers=auth).json()
    names = [e["name"] for e in day["day_detail"]["entries"]]
    assert any("騎車" in n for n in names)
    assert any("游泳" in n for n in names)
