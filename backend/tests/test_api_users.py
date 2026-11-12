import pytest


def register(client, username="new.user_1", password="abc12345", name="小明"):
    return client.post("/auth/register", json={"display_name": name, "username": username, "password": password})


def test_register_then_profile_incomplete(client):
    r = register(client)
    assert r.status_code == 201
    assert r.json()["profile_complete"] is False
    me = client.get("/users/me", headers={"Authorization": f"Bearer {r.json()['token']}"}).json()
    assert me["username"] == "new.user_1"
    assert me["bmr"] is None and me["profile_complete"] is False


@pytest.mark.parametrize("username", ["", "Upper", "has space", "a" * 31, "中文", "dash-no"])
def test_username_rules(client, username):
    assert register(client, username=username).status_code == 422


@pytest.mark.parametrize("password", ["short1", "allletters", "12345678"])
def test_password_rules(client, password):
    assert register(client, password=password).status_code == 422


def test_duplicate_username(client):
    register(client)
    r = register(client)
    assert r.status_code == 409
    assert "已經有人使用" in r.json()["detail"]


def test_login_wrong_password(client, user):
    r = client.post("/auth/login", json={"username": "jiachen", "password": "wrong1234"})
    assert r.status_code == 401


def test_requires_token(client):
    assert client.get("/users/me").status_code == 401
    assert client.get("/users/me", headers={"Authorization": "Bearer nonsense"}).status_code == 401


def test_password_not_stored_in_plain_text(db_session, client):
    register(client, username="plain", password="secret123")
    from app.models import User

    stored = db_session.query(User).filter_by(username="plain").one().password_hash
    assert "secret123" not in stored


def test_update_profile_computes_bmi_and_bmr(client):
    token = register(client).json()["token"]
    h = {"Authorization": f"Bearer {token}"}
    r = client.put("/users/me", headers=h, json={
        "gender": "female", "birthday": "2005-03-18", "height_cm": 160, "weight_kg": 52,
    })
    assert r.status_code == 200
    body = r.json()
    assert body["profile_complete"] is True
    assert body["bmi"] == 20.3
    assert body["bmi_category"] == "正常範圍"
    assert body["bmr"] in (1254, 1259)  # 依測試當天是否過了生日而定（21 或 20 歲）


def test_profile_validation(client, auth):
    assert client.put("/users/me", headers=auth, json={"height_cm": 20}).status_code == 422
    assert client.put("/users/me", headers=auth, json={"gender": "other"}).status_code == 422
    assert client.put("/users/me", headers=auth, json={"birthday": "2999-01-01"}).status_code == 422
