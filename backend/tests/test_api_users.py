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


@pytest.mark.parametrize("username", ["", "has space", "a" * 31, "中文", "dash-no", ".dot", "dot.", "two..dots"])
def test_username_rules(client, username):
    assert register(client, username=username).status_code == 422


def test_username_is_case_insensitive(client):
    """比照 Instagram：大寫會轉成小寫，所以 Ming 和 ming 是同一個帳號。"""
    assert register(client, username="Ming.Chen").status_code == 201
    assert register(client, username="ming.chen").status_code == 409
    r = client.post("/auth/login", json={"username": "MING.CHEN", "password": "abc12345"})
    assert r.status_code == 200


@pytest.mark.parametrize("password", ["short1", "allletters", "12345678", "has space1", "a1" * 33])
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


# ---------- 帳號設定 ----------
def test_change_username(client, auth):
    r = client.put("/users/me/username", headers=auth, json={"username": "Jia.Chen_05"})
    assert r.status_code == 200 and r.json()["username"] == "jia.chen_05"
    # 原本的 token 仍可用；之後用新帳號登入
    assert client.get("/users/me", headers=auth).json()["username"] == "jia.chen_05"
    assert client.post("/auth/login", json={"username": "jia.chen_05", "password": "abc12345"}).status_code == 200
    assert client.post("/auth/login", json={"username": "jiachen", "password": "abc12345"}).status_code == 401


def test_change_username_rules_and_conflict(client, auth):
    register(client, username="taken")
    assert client.put("/users/me/username", headers=auth, json={"username": "taken"}).status_code == 409
    assert client.put("/users/me/username", headers=auth, json={"username": "bad..name"}).status_code == 422
    assert client.put("/users/me/username", headers=auth, json={"username": "jiachen"}).status_code == 200  # 沒改也 OK


def test_change_password(client, auth):
    bad = client.put("/users/me/password", headers=auth, json={"current_password": "wrong1234", "new_password": "newpass99"})
    assert bad.status_code == 400 and "目前的密碼" in bad.json()["detail"]
    same = client.put("/users/me/password", headers=auth, json={"current_password": "abc12345", "new_password": "abc12345"})
    assert same.status_code == 400
    weak = client.put("/users/me/password", headers=auth, json={"current_password": "abc12345", "new_password": "short"})
    assert weak.status_code == 422
    ok = client.put("/users/me/password", headers=auth, json={"current_password": "abc12345", "new_password": "newpass99"})
    assert ok.status_code == 204
    assert client.post("/auth/login", json={"username": "jiachen", "password": "abc12345"}).status_code == 401
    assert client.post("/auth/login", json={"username": "jiachen", "password": "newpass99"}).status_code == 200


JPEG = b"\xff\xd8\xff\xe0" + b"0" * 100


def test_avatar_upload_get_delete(client, auth):
    assert client.get("/users/me").status_code == 401
    assert client.get("/users/me/avatar", headers=auth).status_code == 404
    assert client.get("/users/me", headers=auth).json()["avatar_version"] is None

    r = client.put("/users/me/avatar", headers=auth, files={"image": ("a.jpg", JPEG, "image/jpeg")})
    assert r.status_code == 200 and r.json()["avatar_version"] is not None
    got = client.get("/users/me/avatar", headers=auth)
    assert got.status_code == 200 and got.content == JPEG and got.headers["content-type"] == "image/jpeg"

    assert client.delete("/users/me/avatar", headers=auth).json()["avatar_version"] is None
    assert client.get("/users/me/avatar", headers=auth).status_code == 404


def test_avatar_rejects_non_images_and_large_files(client, auth):
    fake = client.put("/users/me/avatar", headers=auth, files={"image": ("a.jpg", b"<html>", "image/jpeg")})
    assert fake.status_code == 415
    big = client.put("/users/me/avatar", headers=auth, files={"image": ("a.jpg", JPEG + b"0" * 1_000_000, "image/jpeg")})
    assert big.status_code == 413
