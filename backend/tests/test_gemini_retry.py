"""Gemini 忙碌時的重試：換模型、指數退避、時間預算，不需要真的 Gemini。"""
import pytest

from app.services import gemini


@pytest.mark.parametrize(("key_list", "expected"), [
    ("", ["first", "second", "third"]),
    ("override,other", ["override", "other"]),
])
def test_recognizer_keys_accepts_individual_settings(monkeypatch, key_list, expected):
    from dataclasses import replace

    monkeypatch.setattr(gemini, "settings", replace(
        gemini.settings,
        gemini_api_keys=key_list,
        gemini_api_key="first",
        gemini_api_key_secondary="second",
        gemini_api_key_tertiary="third",
    ))
    assert gemini.recognizer_keys() == expected


class FakeError(Exception):
    def __init__(self, code):
        super().__init__(f"HTTP {code}")
        self.code = code


class Clock:
    """假時鐘＋假 sleep：sleep 直接推進時間，不真的等。"""

    def __init__(self):
        self.t = 0.0

    def now(self):
        return self.t

    def sleep(self, s):
        self.t += s


def run(models, generate_fn, budget_s=50.0):
    clock = Clock()
    return gemini.run_with_retries(
        models, generate_fn, budget_s=budget_s, per_call_ms=18000, max_backoff_s=8.0,
        sleep=clock.sleep, now=clock.now,
    )


def test_switches_to_next_model_when_busy():
    calls = []

    def gen(model, timeout_ms):
        calls.append(model)
        if model == "a":
            raise FakeError(503)  # 主要模型忙
        return f"ok-{model}"

    assert run(["a", "b"], gen) == "ok-b"
    assert calls == ["a", "b"]


def test_retries_same_model_after_backoff_then_succeeds():
    calls = []

    def gen(model, timeout_ms):
        calls.append(model)
        if len(calls) <= 2:
            raise FakeError(429)  # 前兩次（a、b）都忙
        return "ok"  # 退避後再試 a 成功

    assert run(["a", "b"], gen) == "ok"
    assert calls == ["a", "b", "a"]


def test_permanent_error_stops_immediately():
    calls = []

    def gen(model, timeout_ms):
        calls.append(model)
        raise FakeError(403)  # 金鑰錯：換模型也沒用

    with pytest.raises(FakeError):
        run(["a", "b"], gen)
    assert calls == ["a"]  # 不再往下試


def test_gives_up_after_budget():
    def gen(model, timeout_ms):
        raise FakeError(503)  # 一直忙

    with pytest.raises(FakeError):
        run(["a", "b"], gen, budget_s=20.0)


def test_recognizer_models_from_settings(monkeypatch):
    from types import SimpleNamespace

    # settings 是 frozen dataclass，改不了欄位；換掉 gemini 模組引用的 settings 即可
    monkeypatch.setattr(gemini, "settings",
                        SimpleNamespace(gemini_models="x, y ,x, z", gemini_model="main", gemini_fallback_model="back"))
    assert gemini.recognizer_models() == ["x", "y", "z"]  # 去重、去空白
    monkeypatch.setattr(gemini, "settings",
                        SimpleNamespace(gemini_models="", gemini_model="main", gemini_fallback_model="back"))
    assert gemini.recognizer_models() == ["main", "back"]
