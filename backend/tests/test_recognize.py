import pytest

from app import deps
from app.main import app
from app.models import CampusFood
from app.services.gemini import AiItem, AiLabel, AiResult, GeminiUnavailable, UserHints, hints_prompt, postprocess

JPEG = b"\xff\xd8\xff\xe0fake-jpeg"


def item(**kw):
    base = dict(name="雞腿便當", kcal=780, portion="一人份", portion_ratio=1.0, is_drink=False, confidence=0.8)
    return AiItem(**{**base, **kw})


class FakeRecognizer:
    def __init__(self, result=None, label=None, fail=False):
        self.result, self.label, self.fail = result, label, fail
        self.prompts = []

    def recognize_food(self, image, mime, extra_prompt):
        if self.fail:
            raise GeminiUnavailable("AI 辨識暫時無法使用")
        self.prompts.append(extra_prompt)
        return self.result

    def read_label(self, image, mime):
        return self.label


@pytest.fixture
def fake_ai(client):
    fake = FakeRecognizer(AiResult(is_food=True, items=[item()]))
    app.dependency_overrides[deps.recognizer] = lambda: fake
    return fake


def upload(client, auth, path="/foods/recognize", data=None, mime="image/jpeg"):
    return client.post(path, headers=auth, files={"image": ("a.jpg", JPEG, mime)}, data=data or {})


def test_recognize_uses_ai_estimate(client, auth, fake_ai):
    body = upload(client, auth).json()
    assert body["is_food"] is True
    assert body["items"][0] | {"name": "雞腿便當", "kcal": 780, "source": "ai"} == body["items"][0]
    assert body["total_kcal"] == 780


def test_campus_db_overrides_ai_with_portion_ratio(client, auth, fake_ai, db_session):
    db_session.add(CampusFood(campus="NTHU", store="水木餐廳", item="雞腿便當", kcal=900, aliases="雞腿飯"))
    db_session.commit()
    fake_ai.result = AiResult(is_food=True, items=[item(name="雞腿飯", store_guess="水木", portion_ratio=0.8)])
    it = upload(client, auth).json()["items"][0]
    assert it["source"] == "campus_db"
    assert it["kcal"] == 720
    assert it["store"] == "水木"


def test_drink_sweetness_conversion(db_session):
    drink = item(name="珍珠奶茶", kcal=600, is_drink=True, base_kcal_without_sugar=300, sugar_kcal_full=200)
    res = postprocess(db_session, AiResult(is_food=True, items=[drink]), UserHints(sweetness="半糖", ice="微冰"))
    assert res.items[0].kcal == 400
    assert res.items[0].sweetness == "半糖" and res.items[0].ice == "微冰"


def test_off_campus_store_uses_ai_and_sweetness(db_session):
    """校內有同名飲料，但店家填校外店：不套校內熱量，甜度要影響熱量。"""
    db_session.add(CampusFood(campus="NYCU", store="第二餐廳 茶壜", item="珍珠奶茶", kcal=475.4, aliases=""))
    db_session.commit()
    drink = item(name="珍珠奶茶", kcal=600, is_drink=True, base_kcal_without_sugar=300, sugar_kcal_full=200)
    kcal = {}
    for s in ("無糖", "全糖"):
        it = postprocess(db_session, AiResult(is_food=True, items=[drink]), UserHints(store="路邊飲料店", sweetness=s)).items[0]
        assert it.source == "ai" and it.store == "路邊飲料店"
        kcal[s] = it.kcal
    assert kcal == {"無糖": 300, "全糖": 500}
    # 同一杯填校內店家 → 仍用校內資料
    it = postprocess(db_session, AiResult(is_food=True, items=[drink]), UserHints(store="茶壜")).items[0]
    assert it.source == "campus_db" and it.kcal == 475


def test_hints_only_apply_name_when_single_item(db_session):
    two = AiResult(is_food=True, items=[item(name="便當"), item(name="紅茶", is_drink=True, kcal=100)])
    res = postprocess(db_session, two, UserHints(name="改名"))
    assert [i.name for i in res.items] == ["便當", "紅茶"]
    assert res.total_kcal == 880
    assert res.items[0].sweetness is None


def test_not_food(client, auth, fake_ai):
    fake_ai.result = AiResult(is_food=False, items=[])
    body = upload(client, auth).json()
    assert body["is_food"] is False and "重新拍攝" in body["message"]


def test_refine_sends_user_hints(client, auth, fake_ai):
    upload(client, auth, "/foods/recognize/refine", {"name": "滷雞腿便當", "portion": "飯少一半", "note": "去皮"})
    prompt = fake_ai.prompts[-1]
    assert "滷雞腿便當" in prompt and "飯少一半" in prompt and "去皮" in prompt


def test_label_mode(client, auth, fake_ai):
    fake_ai.label = AiLabel(is_label=True, name="洋芋片", kcal_per_serving=150, servings_per_package=3)
    body = upload(client, auth, data={"mode": "label"}).json()
    assert body["total_kcal"] == 450 and body["items"][0]["source"] == "label"
    body = upload(client, auth, data={"mode": "label", "servings": "1.5"}).json()
    assert body["total_kcal"] == 225


def test_rejects_non_image_and_empty(client, auth, fake_ai):
    assert upload(client, auth, mime="application/pdf").status_code == 415
    r = client.post("/foods/recognize", headers=auth, files={"image": ("a.jpg", b"", "image/jpeg")})
    assert r.status_code == 400


def test_gemini_failure_returns_503(client, auth):
    app.dependency_overrides[deps.recognizer] = lambda: FakeRecognizer(fail=True)
    r = upload(client, auth)
    assert r.status_code == 503 and "AI" in r.json()["detail"]


@pytest.mark.parametrize(
    ("code", "words"),
    [(503, "使用的人太多"), (429, "額度"), (403, "金鑰"), (404, "模型名稱"), (None, "暫時無法使用")],
)
def test_friendly_error_messages(code, words):
    from app.services.gemini import friendly_error

    class Err(Exception):
        pass

    e = Err()
    e.code = code
    assert words in friendly_error(e)


class _ApiErr(Exception):
    def __init__(self, code):
        super().__init__(code)
        self.code = code


def _scripted(outcomes):
    """GeminiRecognizer，但不真的連網：依模型名稱回傳預先設定的結果或錯誤。

    值可以是 list：同一個模型第 1、2… 次被呼叫時依序取用；用完後重複最後一個（方便測「一直忙」）。
    用假時鐘，退避不真的等；時間預算設短一點，讓一直忙的情況很快放棄。
    """
    from types import SimpleNamespace

    from app.services.gemini import GeminiRecognizer

    class Clock:
        def __init__(self):
            self.t = 0.0

        def now(self):
            return self.t

        def sleep(self, s):
            self.t += s

    class Scripted(GeminiRecognizer):
        BUDGET_S = 12.0
        calls: list = []

        @staticmethod
        def _make_client(api_key):
            return api_key  # 不真的連網

        def _generate(self, target, image, mime, prompt, schema, timeout_ms):
            _, model = target
            self.calls.append(model)
            out = outcomes[model]
            if isinstance(out, list):
                out = out[min(self.calls.count(model) - 1, len(out) - 1)]
            if isinstance(out, Exception):
                raise out
            return SimpleNamespace(parsed=out, text="")

    Scripted.calls = []
    rec = Scripted(["fake-key"], ["main-model", "backup-model"])
    clock = Clock()
    rec._sleep, rec._now = clock.sleep, clock.now
    return rec


def test_busy_main_model_falls_back():
    ok = AiResult(is_food=True, items=[item()])
    rec = _scripted({"main-model": _ApiErr(503), "backup-model": ok})
    assert rec.recognize_food(JPEG, "image/jpeg", None) == ok
    assert rec.calls == ["main-model", "backup-model"]


def test_both_busy_retries_main_after_backoff():
    ok = AiResult(is_food=True, items=[item()])
    rec = _scripted({"main-model": [_ApiErr(503), ok], "backup-model": _ApiErr(504)})
    assert rec.recognize_food(JPEG, "image/jpeg", None) == ok
    # 主要忙 → 備用也忙 → 退避後再試主要就成功
    assert rec.calls == ["main-model", "backup-model", "main-model"]


def test_bad_key_does_not_try_backup():
    rec = _scripted({"main-model": _ApiErr(403), "backup-model": AiResult(is_food=False, items=[])})
    with pytest.raises(GeminiUnavailable, match="金鑰"):
        rec.recognize_food(JPEG, "image/jpeg", None)
    assert rec.calls == ["main-model"]  # 換模型也沒用，不往下試


def test_all_busy_gives_up_with_friendly_message():
    rec = _scripted({"main-model": _ApiErr(429), "backup-model": _ApiErr(429)})
    with pytest.raises(GeminiUnavailable, match="額度"):
        rec.recognize_food(JPEG, "image/jpeg", None)
    assert rec.calls[:2] == ["main-model", "backup-model"]  # 兩個都試過才放棄


def test_same_photo_is_cached():
    ok = AiResult(is_food=True, items=[item()])
    rec = _scripted({"main-model": ok, "backup-model": ok})
    rec.recognize_food(JPEG, "image/jpeg", None)
    rec.recognize_food(JPEG, "image/jpeg", None)
    assert rec.calls == ["main-model"]  # 同一張照片第二次走快取


def test_rotates_api_keys_when_one_is_rate_limited():
    """第一把免費金鑰額度用完（429），自動換第二把金鑰（同一個模型）就成功。"""
    from types import SimpleNamespace

    from app.services.gemini import GeminiRecognizer

    ok = AiResult(is_food=True, items=[item()])

    class Scripted(GeminiRecognizer):
        tried: list = []

        @staticmethod
        def _make_client(api_key):
            return api_key

        def _generate(self, target, image, mime, prompt, schema, timeout_ms):
            self.tried.append(target)
            client_idx, _ = target
            if client_idx == 0:
                raise _ApiErr(429)  # 第一把金鑰額度用完
            return SimpleNamespace(parsed=ok, text="")

    Scripted.tried = []
    rec = Scripted(["key0", "key1"], ["main-model"])
    assert rec.recognize_food(JPEG, "image/jpeg", None) == ok
    assert rec.tried == [(0, "main-model"), (1, "main-model")]  # 先試金鑰0、再試金鑰1


def test_hints_prompt_skips_empty():
    p = hints_prompt(UserHints(name="A", store=None, note=""))
    assert "品名：A" in p and "店家" not in p and "備註" not in p
