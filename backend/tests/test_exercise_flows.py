"""測試手機分批上傳、修正與刪除時，運動清單和首頁是否一致。"""

import pytest

from tests.test_gps import straight_north


def start(client, auth, sport):
    result = client.post("/activities", headers=auth, json={"type": sport})
    assert result.status_code == 201, result.text
    return f"/activities/{result.json()['id']}"


def today(client, auth):
    result = client.get("/summary/today", headers=auth)
    assert result.status_code == 200
    return result.json()


def upload(client, auth, path, points):
    return client.post(f"{path}/points", headers=auth, json={"points": points})


def finish(client, auth, path, **fields):
    response = client.post(f"{path}/finish", headers=auth, json=fields)
    assert response.status_code == 200, response.text
    return response.json()


@pytest.mark.parametrize("sport", ["run", "cycle", "swim"])
def test_second_finish_does_not_replace_first_result(client, auth, sport):
    path = start(client, auth, sport)
    if sport == "swim":
        result = finish(client, auth, path, duration_s=900, distance_m=400)
    else:
        result = finish(client, auth, path, points=straight_north())
    assert result["kcal"] > 0
    # 第一次回覆遺失後，使用者再按完成，甚至改了數字。
    repeat = client.post(
        f"{path}/finish", headers=auth,
        json={"duration_s": 20, "steps_during": 300, "distance_m": 25},
    )
    assert repeat.status_code == 409
    assert client.get(path, headers=auth).json() == result
    assert client.get("/activities", headers=auth).json() == [result]
    summary = today(client, auth)
    assert summary["run_burn"] == result["kcal"]
    assert len(summary["entries"]) == 1
    entry = summary["entries"][0]
    assert entry["extra"]["activity_type"] == sport
    assert entry["kcal"] == -result["kcal"]
    assert entry["deletable"] and not entry["editable"]


def test_invalid_point_rejects_whole_batch_and_allows_resuming(client, auth):
    path = start(client, auth, "run")
    points = straight_north()
    saved = upload(client, auth, path, points[:30]).json()
    assert saved["distance_km"] > 0
    batch = points[30:60]
    damaged = [*batch, dict(points[60], lat=91)]
    assert upload(client, auth, path, damaged).status_code == 422
    assert client.get(path, headers=auth).json() == saved
    assert upload(client, auth, path, batch).status_code == 200
    result = finish(client, auth, path, points=points[60:])
    assert result["distance_km"] == pytest.approx(2, abs=0.02)
    assert result["duration_s"] == 600


def test_pause_between_two_locations_does_not_count_the_gap(client, auth):
    path = start(client, auth, "cycle")
    first = straight_north(meters_per_s=5, seconds=100)
    second = straight_north(meters_per_s=5, seconds=100, start_m=3000, seg=1, t0=1_001_000)
    assert upload(client, auth, path, first).status_code == 200
    result = finish(client, auth, path, points=second)
    # 兩段各 500 公尺，中間移動的 2.5 公里、休息的 900 秒都不算。
    assert result["distance_km"] == pytest.approx(1, abs=0.02)
    assert result["duration_s"] == 200
    assert len(result["route"]) == 2
    assert client.get(path, headers=auth).json()["route"] == result["route"]


def test_live_workout_can_be_discarded_without_affecting_daily_totals(client, auth):
    path = start(client, auth, "run")
    live = upload(client, auth, path, straight_north()).json()
    assert live["kcal"] > 0
    assert client.get("/activities", headers=auth).json() == []
    assert today(client, auth)["run_burn"] == 0
    assert client.delete(path, headers=auth).status_code == 204
    assert upload(client, auth, path, straight_north()).status_code == 404
    assert client.post(f"{path}/finish", headers=auth, json={}).status_code == 404
    assert today(client, auth)["entries"] == []


def test_late_step_sync_and_deleted_run_reconcile(client, auth):
    def sync(count):
        response = client.put("/steps/today", headers=auth, json={"steps": count})
        assert response.status_code == 200
        return today(client, auth)

    # 計步器比運動資料晚到。此時不能把步行熱量算成負數。
    sync(400)
    first = start(client, auth, "run")
    second = start(client, auth, "run")
    a = finish(client, auth, first, steps_during=900, points=straight_north(seconds=300))
    b = finish(client, auth, second, steps_during=1200, points=straight_north(seconds=400))
    early = today(client, auth)
    assert early["walking_steps"] == early["steps_kcal"] == 0
    current = sync(5000)
    assert current["walking_steps"] == 2900
    assert current["run_burn"] == a["kcal"] + b["kcal"]
    assert sync(800)["walking_steps"] == 2900

    # 刪除誤記的第一段，這段的步數應重新列入步行。
    assert client.delete(first, headers=auth).status_code == 204
    corrected = today(client, auth)
    assert corrected["walking_steps"] == 3800
    assert corrected["steps"] == 5000
    assert corrected["steps_kcal"] > current["steps_kcal"]
    assert corrected["run_burn"] == b["kcal"]


def test_two_people_using_one_device_keep_separate_workouts(client, auth):
    signup = client.post(
        "/auth/register",
        json={"display_name": "同行者", "username": "runner2", "password": "abc12345"},
    )
    other = {"Authorization": f"Bearer {signup.json()['token']}"}
    path = start(client, auth, "run")
    original = upload(client, auth, path, straight_north()).json()
    assert client.get(path, headers=other).status_code == 404
    assert upload(client, other, path, straight_north()).status_code == 404
    assert client.post(f"{path}/finish", headers=other, json={}).status_code == 404
    assert client.delete(path, headers=other).status_code == 404
    assert client.get(path, headers=auth).json() == original

    mine = finish(client, auth, path)
    assert client.get("/activities", headers=other).json() == []
    assert today(client, other)["entries"] == []
    assert client.get("/activities", headers=auth).json() == [mine]
