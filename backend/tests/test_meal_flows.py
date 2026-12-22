"""模擬辨識結果與校園菜單，避免呼叫正式 AI 或使用真實照片。"""

import pytest

from app import deps
from app.main import app
from app.models import CampusFood
from app.routers.recognize import MAX_IMAGE_BYTES
from app.services.gemini import AiLabel, AiResult, UserHints, postprocess
from tests.test_recognize import FakeRecognizer, item, upload


@pytest.fixture
def menu(db_session):
    db_session.add_all([
        CampusFood(campus="NTHU", store="水木餐廳 青葉", item="鮭魚飯",
                   aliases="鮭魚丼|Salmon Bowl", kcal=640),
        CampusFood(campus="NYCU", store="第二餐廳 小島", item="鮭魚丼",
                   aliases="Salmon Bowl", kcal=780),
        CampusFood(campus="NTHU", store="水木餐廳 青葉", item="溏心蛋",
                   aliases="半熟蛋", kcal=75),
    ])
    db_session.commit()
    return db_session


@pytest.mark.parametrize(
    "store,kcal,source",
    [
        ("國立清華大學 水木餐廳 青葉", 320, "campus_db"),
        ("NTHU 水木 青葉", 320, "campus_db"),
        ("ＮＹＣＵ・小島", 390, "campus_db"),
        ("校外食堂", 400, "ai"),
        ("青", 400, "ai"),
        (None, 400, "ai"),
    ],
)
def test_ambiguous_alias_needs_a_matching_store(menu, store, kcal, source):
    # AI 報的是整張照片的 400 大卡，只有菜單標準值才要再乘半份。
    result = AiResult(is_food=True, items=[
        item(name="ＳＡＬＭＯＮ－Ｂｏｗｌ", kcal=400, store_guess=store, portion_ratio=0.5),
    ])
    meal = postprocess(menu, result)
    assert meal.items[0].source == source
    assert meal.items[0].kcal == meal.total_kcal == kcal


def test_correcting_store_switches_menu_without_saving_a_duplicate(client, auth, menu):
    fake = FakeRecognizer(AiResult(is_food=True, items=[
        item(name="鮭魚丼", store_guess="青葉", kcal=500),
    ]))
    app.dependency_overrides[deps.recognizer] = lambda: fake
    original = upload(client, auth)
    assert original.json()["total_kcal"] == 640
    corrected = upload(client, auth, "/foods/recognize/refine", {"store": "小島"})
    assert corrected.status_code == 200
    food = corrected.json()["items"][0]
    assert (food["kcal"], food["store"], food["source"]) == (780, "小島", "campus_db")
    assert client.get("/summary/today", headers=auth).json()["entries"] == []

    payload = {k: food[k] for k in ("name", "store", "portion", "kcal", "source")}
    saved = client.post("/foods", headers=auth, json=payload)
    assert saved.status_code == 201
    key = saved.json()["id"]
    edited = client.put(f"/foods/{key}", headers=auth, json={"kcal": 720})
    assert edited.status_code == 200
    today = client.get("/summary/today", headers=auth).json()
    assert today["intake"] == 720
    assert len(today["entries"]) == 1
    details = today["entries"][0]["extra"]
    assert details["source"] == "campus_db"
    assert details["store"] == "小島"
    assert details["portion"] == food["portion"]


@pytest.mark.parametrize(
    "sugar,expected", [("無糖", 80), ("微糖", 110), ("半糖", 130), ("少糖", 150), ("全糖", 180)]
)
def test_drink_options_do_not_change_other_items_in_photo(menu, sugar, expected):
    photo = AiResult(is_food=True, items=[
        item(name="半熟蛋", kcal=98),
        item(name="拿鐵", is_drink=True, base_kcal_without_sugar=80, sugar_kcal_full=100),
        item(name="水果沙拉", kcal=105.7),
    ])
    hints = UserHints(name="整份午餐", portion="兩人份", sweetness=sugar, ice="少冰")
    result = postprocess(menu, photo, hints)
    egg, drink, salad = result.items
    assert [i.name for i in result.items] == ["半熟蛋", "拿鐵", "水果沙拉"]
    assert egg.source == "campus_db" and egg.kcal == 75
    assert drink.sweetness == sugar and drink.ice == "少冰"
    assert drink.kcal == expected
    assert salad.kcal == 106
    for solid in (egg, salad):
        assert solid.ice is solid.sweetness is None
        assert solid.portion == "一人份"
    assert result.total_kcal == 75 + expected + 106


def test_unreliable_estimates_are_bounded(menu):
    photo = AiResult(is_food=True, items=[
        item(name="半熟蛋", portion_ratio=0, confidence=1.2),
        item(name="水", kcal=-3, confidence=-0.1),
    ])
    result = postprocess(menu, photo)
    assert [(i.kcal, i.confidence) for i in result.items] == [(75, 1), (0, 0)]
    assert result.total_kcal == 75


@pytest.mark.parametrize("servings,kcal", [(None, 360), ("0.5", 60), ("1.5", 180)])
def test_label_distinguishes_package_from_amount_consumed(client, auth, servings, kcal):
    label = AiLabel(is_label=True, name="燕麥", kcal_per_serving=120, servings_per_package=3)
    fake = FakeRecognizer(label=label)
    app.dependency_overrides[deps.recognizer] = lambda: fake
    form = {"mode": "label"}
    if servings is not None:
        form["servings"] = servings
    response = upload(client, auth, data=form)
    assert response.status_code == 200
    body = response.json()
    assert body["items"][0]["source"] == "label"
    assert body["total_kcal"] == kcal
    assert not fake.prompts


@pytest.mark.parametrize("path", ["/foods/recognize", "/foods/recognize/refine"])
def test_image_limit_before_ai_call(client, auth, path):
    fake = FakeRecognizer(AiResult(is_food=True, items=[item()]))
    app.dependency_overrides[deps.recognizer] = lambda: fake

    def send(size):
        image = ("meal.webp", b"x" * size, "image/webp")
        return client.post(path, files={"image": image}, headers=auth)

    assert send(MAX_IMAGE_BYTES + 1).status_code == 413
    assert not fake.prompts
    assert send(MAX_IMAGE_BYTES).status_code == 200
    assert len(fake.prompts) == 1


def test_failed_reassessment_does_not_change_saved_meal(client, auth):
    meal = {"name": "沙拉", "kcal": 275, "source": "ai"}
    assert client.post("/foods", headers=auth, json=meal).status_code == 201
    fake = FakeRecognizer(fail=True)
    app.dependency_overrides[deps.recognizer] = lambda: fake
    response = upload(client, auth, "/foods/recognize/refine", {"note": "加蛋"})
    assert response.status_code == 503
    summary = client.get("/summary/today", headers=auth).json()
    assert summary["intake"] == 275
    assert [row["name"] for row in summary["entries"]] == ["沙拉"]
