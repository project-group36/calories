from datetime import timedelta

import pytest

from app.models import Activity
from tests.test_gps import straight_north


def as_payload(points):
    return [{k: p[k] for k in ("lat", "lng", "acc", "t", "seg")} for p in points]


def test_run_flow_batches_equal_single_upload(client, auth, fake_elevation):
    fake_elevation.slope = 0.05
    pts = straight_north()
    run_id = client.post("/activities", headers=auth).json()["id"]

    last = None
    for i in range(0, len(pts), 2):  # 每次上傳 2 點（模擬每 10 秒一批）
        last = client.post(f"/activities/{run_id}/points", headers=auth, json={"points": as_payload(pts[i:i + 2])})
        assert last.status_code == 200
    live = last.json()
    assert live["distance_km"] == pytest.approx(2.0, abs=0.02)

    done = client.post(f"/activities/{run_id}/finish", headers=auth, json={"steps_during": 1800}).json()
    assert done["status"] == "finished"
    assert done["kcal"] == live["kcal"]
    assert done["elevation_gain_m"] == pytest.approx(100, abs=3)
    assert done["duration_s"] == 600
    assert len(done["route"]) == 1

    listing = client.get("/activities", headers=auth).json()
    assert [a["id"] for a in listing] == [run_id]
    assert client.get(f"/activities/{run_id}", headers=auth).json()["kcal"] == done["kcal"]

    summary = client.get("/summary/today", headers=auth).json()
    assert summary["run_burn"] == done["kcal"]


def test_cannot_add_points_after_finish(client, auth):
    run_id = client.post("/activities", headers=auth).json()["id"]
    client.post(f"/activities/{run_id}/finish", headers=auth, json={})
    r = client.post(f"/activities/{run_id}/points", headers=auth, json={"points": []})
    assert r.status_code == 409


def test_start_requires_profile(client):
    token = client.post("/auth/register", json={"display_name": "a", "username": "noprof", "password": "abc12345"})
    r = client.post("/activities", headers={"Authorization": f"Bearer {token.json()['token']}"})
    assert r.status_code == 400


def test_delete_run(client, auth):
    run_id = client.post("/activities", headers=auth).json()["id"]
    client.post(f"/activities/{run_id}/finish", headers=auth, json={"points": as_payload(straight_north(seconds=60))})
    assert client.delete(f"/activities/{run_id}", headers=auth).status_code == 204
    assert client.get("/activities", headers=auth).json() == []


def test_finish_uses_app_stopwatch_when_standing_still(client, auth, db_session):
    """站著不動 10 秒：GPS 沒有新點，時間仍要用 App 碼表的 10 秒，而不是 0 秒。"""
    run_id = client.post("/activities", headers=auth).json()["id"]
    a = db_session.get(Activity, run_id)
    a.started_at -= timedelta(seconds=10)  # 模擬 10 秒前按下開始
    db_session.commit()
    done = client.post(f"/activities/{run_id}/finish", headers=auth, json={"duration_s": 10}).json()
    assert done["duration_s"] == 10
    assert done["distance_km"] == 0
    assert client.get(f"/activities/{run_id}", headers=auth).json()["duration_s"] == 10


def test_finish_stopwatch_cannot_exceed_real_elapsed_time(client, auth):
    run_id = client.post("/activities", headers=auth).json()["id"]
    done = client.post(f"/activities/{run_id}/finish", headers=auth, json={"duration_s": 3600}).json()
    assert done["duration_s"] <= 6  # 剛開始就結束：最多實際經過時間 + 5 秒


def test_finish_rejects_negative_duration(client, auth):
    run_id = client.post("/activities", headers=auth).json()["id"]
    assert client.post(f"/activities/{run_id}/finish", headers=auth, json={"duration_s": -1}).status_code == 422
