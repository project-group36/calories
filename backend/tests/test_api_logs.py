from app.timeutil import local_today


def test_food_crud_and_summary(client, auth):
    r = client.post("/foods", headers=auth, json={"name": "牛肉麵", "kcal": 850})
    assert r.status_code == 201
    food_id = r.json()["id"]

    s = client.get("/summary/today", headers=auth).json()
    assert s["intake"] == 850
    assert s["entries"][0] == {**s["entries"][0], "kind": "food", "name": "牛肉麵", "kcal": 850, "editable": True}

    r = client.put(f"/foods/{food_id}", headers=auth, json={"name": "牛肉湯麵", "kcal": 700})
    assert r.json() == {"id": food_id, "name": "牛肉湯麵", "kcal": 700}
    assert client.get("/summary/today", headers=auth).json()["intake"] == 700

    assert client.delete(f"/foods/{food_id}", headers=auth).status_code == 204
    assert client.get("/summary/today", headers=auth).json()["intake"] == 0
    assert client.delete(f"/foods/{food_id}", headers=auth).status_code == 404


def test_burn_crud(client, auth):
    burn_id = client.post("/burns", headers=auth, json={"name": "羽球", "kcal": 200}).json()["id"]
    s = client.get("/summary/today", headers=auth).json()
    assert s["manual_burn"] == 200
    burn_entry = next(e for e in s["entries"] if e["kind"] == "burn")
    assert burn_entry["kcal"] == -200

    client.put(f"/burns/{burn_id}", headers=auth, json={"kcal": 150})
    assert client.get("/summary/today", headers=auth).json()["manual_burn"] == 150
    assert client.delete(f"/burns/{burn_id}", headers=auth).status_code == 204


def test_cannot_touch_other_users_records(client, auth):
    food_id = client.post("/foods", headers=auth, json={"name": "a", "kcal": 1}).json()["id"]
    other = client.post("/auth/register", json={"display_name": "b", "username": "bob", "password": "abc12345"})
    h2 = {"Authorization": f"Bearer {other.json()['token']}"}
    assert client.put(f"/foods/{food_id}", headers=h2, json={"kcal": 5}).status_code == 404
    assert client.delete(f"/foods/{food_id}", headers=h2).status_code == 404


def test_food_validation(client, auth):
    assert client.post("/foods", headers=auth, json={"name": "", "kcal": 10}).status_code == 422
    assert client.post("/foods", headers=auth, json={"name": "x", "kcal": -1}).status_code == 422


def test_steps_only_increase(client, auth):
    assert client.put("/steps/today", headers=auth, json={"steps": 3000}).json()["steps"] == 3000
    assert client.put("/steps/today", headers=auth, json={"steps": 2000}).json()["steps"] == 3000
    s = client.get("/summary/today", headers=auth).json()
    assert s["steps"] == 3000 and s["steps_kcal"] > 0


def test_summary_net_and_equivalent_km(client, auth):
    client.post("/foods", headers=auth, json={"name": "大餐", "kcal": 5000})
    s = client.get("/summary/today", headers=auth).json()
    assert s["net"] == s["intake"] - s["burn"]
    assert s["equivalent_run_km"] > 0
    assert s["date"] == local_today().isoformat()


def test_history_week_and_month(client, auth):
    client.post("/foods", headers=auth, json={"name": "x", "kcal": 500})
    w = client.get("/history", headers=auth, params={"unit": "week"}).json()
    assert len(w["days"]) == 7
    assert any(d["intake"] == 500 for d in w["days"])
    m = client.get("/history", headers=auth, params={"unit": "month", "on": "2026-02-10"}).json()
    assert m["start"] == "2026-02-01" and len(m["days"]) == 28
    d = client.get("/history", headers=auth, params={"unit": "day"}).json()
    assert d["day_detail"]["intake"] == 500
    assert client.get("/history", headers=auth, params={"unit": "year"}).status_code == 422


def test_formulas_public(client):
    titles = [f["title"] for f in client.get("/formulas").json()]
    assert "BMI" in titles and any("ACSM" in t for t in titles)
