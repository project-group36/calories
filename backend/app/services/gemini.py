"""食物辨識：呼叫 Gemini，用結構化輸出（JSON schema）取得結果，再由 Python 做後處理。

流程：
1. 照片 → Gemini（只回傳品名、熱量、份量比例、是否飲料等，不要三大營養素）
2. 每一項先查校園食物資料庫，查到就用資料庫熱量 × 份量比例
3. 飲料：Gemini 分開估「不含添加糖的熱量」和「全糖時的添加糖熱量」，Python 依甜度換算
4. 使用者補充資訊後按「更新評估」，把照片和補充資訊一起再送一次

照片不儲存；Gemini API Key 只存在後端環境變數。
"""
from __future__ import annotations

import hashlib
import logging
import time
from collections import OrderedDict
from typing import Protocol

from pydantic import BaseModel, Field
from sqlalchemy.orm import Session

from ..config import settings
from . import calc, campus_food

log = logging.getLogger(__name__)


# ---------- Gemini 回傳的結構 ----------
class AiItem(BaseModel):
    name: str = Field(description="品項名稱，使用台灣常用的繁體中文")
    kcal: float = Field(description="這一項的總熱量（大卡）。飲料請填依目前甜度估計的總熱量")
    portion: str = Field(description="份量描述，例如「一人份」「大杯 700ml」「半碗」")
    portion_ratio: float = Field(description="相對於台灣一般外食一人份的比例，一般份量為 1.0")
    is_drink: bool = Field(description="是否為飲料")
    store_guess: str | None = Field(default=None, description="若能從包裝或餐盒辨認出店家則填寫，否則為 null")
    base_kcal_without_sugar: float | None = Field(default=None, description="僅飲料：不含添加糖的熱量")
    sugar_kcal_full: float | None = Field(default=None, description="僅飲料：全糖時添加糖的熱量")
    confidence: float = Field(description="0 到 1 的信心程度")


class AiResult(BaseModel):
    is_food: bool = Field(description="照片中是否有食物或飲料")
    items: list[AiItem]


class AiLabel(BaseModel):
    is_label: bool = Field(description="照片是否為營養標示")
    name: str = Field(description="產品名稱，看不出來就填「包裝食品」")
    kcal_per_serving: float
    servings_per_package: float


# ---------- 給 App 的結構 ----------
class RecognizedItem(BaseModel):
    name: str
    kcal: float
    portion: str = "一人份"
    is_drink: bool = False
    store: str | None = None
    sweetness: str | None = None
    ice: str | None = None
    source: str = "ai"  # ai | campus_db | label
    confidence: float = 0.5


class RecognizeResponse(BaseModel):
    is_food: bool
    items: list[RecognizedItem]
    total_kcal: float
    message: str | None = None


class UserHints(BaseModel):
    """⑦ 頁使用者可編輯的補充欄位。"""

    name: str | None = None
    store: str | None = None
    portion: str | None = None
    sweetness: str | None = None
    ice: str | None = None
    note: str | None = None


# ---------- Prompt ----------
FOOD_PROMPT = """你是台灣的營養師。請辨識照片中的食物與飲料，估計熱量。
規則：
- 以台灣一般外食份量為基準（例如自助餐便當、牛肉麵、手搖飲）。
- 一張照片若有多樣明顯分開的餐點（例如一個便當和一杯飲料），分成多個 items；同一個便當裡的配菜算同一項。
- 飲料請另外估計 base_kcal_without_sugar 和 sugar_kcal_full（全糖時添加糖的熱量），非飲料這兩欄填 null。
- 照片中沒有食物時，is_food 填 false，items 為空陣列。
- 名稱使用繁體中文。"""

LABEL_PROMPT = """請讀取照片中的營養標示，回傳每一份量的熱量（大卡）與本包裝含幾份。
若照片不是營養標示，is_label 填 false，數字填 0。"""


def hints_prompt(h: UserHints) -> str:
    lines = ["使用者補充了以下資訊，請以這些資訊為準重新估計："]
    for label, value in [
        ("品名", h.name), ("店家", h.store), ("份量", h.portion),
        ("甜度", h.sweetness), ("冰塊", h.ice), ("備註", h.note),
    ]:
        if value:
            lines.append(f"- {label}：{value}")
    return "\n".join(lines)


# ---------- 呼叫 Gemini ----------
class Recognizer(Protocol):
    def recognize_food(self, image: bytes, mime: str, extra_prompt: str | None) -> AiResult: ...
    def read_label(self, image: bytes, mime: str) -> AiLabel: ...


class GeminiUnavailable(RuntimeError):
    pass


def friendly_error(exc: Exception) -> str:
    """把 Gemini 的錯誤轉成使用者看得懂、知道下一步怎麼做的訊息。"""
    code = getattr(exc, "code", None) or getattr(exc, "status_code", None)
    if code in (500, 502, 503, 504):
        return "AI 目前使用的人太多，請等幾秒後按「更新評估」或重新拍攝"
    if code == 429:
        return "AI 辨識今天的免費額度用完了，請先手動輸入熱量"
    if code in (401, 403):
        return "AI 金鑰無效，請通知管理員檢查 GEMINI_API_KEY"
    if code == 404:
        return "AI 模型名稱設定錯誤，請通知管理員檢查 GEMINI_MODEL"
    return "AI 辨識暫時無法使用，請稍後再試或先手動輸入熱量"


BUSY_CODES = {429, 500, 502, 503, 504}


class GeminiRecognizer:
    """主要模型忙碌（503／429 等）時改用備用模型，兩個都忙就隔 RETRY_PAUSE_S 秒再試主要模型一次。

    嘗試順序與每次最多等多久見 _plan()：20 + 15 + 2 + 15 ≈ 52 秒，仍短於 App 端的 60 秒逾時。
    金鑰錯、模型名稱錯這類換模型也沒用的錯誤，不再往下試。
    """

    FIRST_TIMEOUT_MS = 20_000
    LATER_TIMEOUT_MS = 15_000
    RETRY_PAUSE_S = 2.0

    def __init__(self, api_key: str, model: str, fallback_model: str | None = None, cache_size: int = 64):
        if not api_key:
            raise GeminiUnavailable("尚未設定 GEMINI_API_KEY")
        from google import genai  # 延遲匯入，測試時不需要
        from google.genai import types

        self._client = genai.Client(
            api_key=api_key,
            http_options=types.HttpOptions(
                timeout=self.FIRST_TIMEOUT_MS, retry_options=types.HttpRetryOptions(attempts=1)
            ),
        )
        self._model, self._fallback = model, (fallback_model if fallback_model != model else None)
        self._cache: OrderedDict[str, BaseModel] = OrderedDict()
        self._cache_size = cache_size

    def _plan(self) -> list[tuple[str, int, float]]:
        """(模型, 最多等幾毫秒, 開始前先等幾秒)"""
        plan = [(self._model, self.FIRST_TIMEOUT_MS, 0.0)]
        if self._fallback:
            plan.append((self._fallback, self.LATER_TIMEOUT_MS, 0.0))
        plan.append((self._model, self.LATER_TIMEOUT_MS, self.RETRY_PAUSE_S))
        return plan

    def _generate(self, model: str, image: bytes, mime: str, prompt: str, schema: type[BaseModel], timeout_ms: int):
        from google.genai import types

        return self._client.models.generate_content(
            model=model,
            contents=[types.Part.from_bytes(data=image, mime_type=mime), prompt],
            config=types.GenerateContentConfig(
                response_mime_type="application/json",
                response_schema=schema,
                temperature=0.2,
                http_options=types.HttpOptions(timeout=timeout_ms, retry_options=types.HttpRetryOptions(attempts=1)),
            ),
        )

    def _call(self, image: bytes, mime: str, prompt: str, schema: type[BaseModel]) -> BaseModel:
        key = hashlib.sha256(image + prompt.encode() + schema.__name__.encode()).hexdigest()
        if key in self._cache:  # 同一張照片、同樣的補充資訊不重複呼叫
            self._cache.move_to_end(key)
            return self._cache[key]
        resp, last_exc = None, None
        for model, timeout_ms, pause_s in self._plan():
            if pause_s:
                time.sleep(pause_s)
            try:
                resp = self._generate(model, image, mime, prompt, schema, timeout_ms)
                break
            except Exception as exc:  # 網路、額度、金鑰錯誤
                last_exc = exc
                code = getattr(exc, "code", None) or getattr(exc, "status_code", None)
                log.warning("Gemini model %s failed (%s)", model, code or exc.__class__.__name__)
                timed_out = "timeout" in exc.__class__.__name__.lower()
                if code not in BUSY_CODES and not timed_out:
                    break  # 金鑰錯、模型名稱錯：換模型也沒用
        if resp is None:
            raise GeminiUnavailable(friendly_error(last_exc)) from last_exc
        parsed = resp.parsed if isinstance(resp.parsed, schema) else schema.model_validate_json(resp.text)
        self._cache[key] = parsed
        if len(self._cache) > self._cache_size:
            self._cache.popitem(last=False)
        return parsed

    def recognize_food(self, image: bytes, mime: str, extra_prompt: str | None) -> AiResult:
        prompt = FOOD_PROMPT + ("\n\n" + extra_prompt if extra_prompt else "")
        return self._call(image, mime, prompt, AiResult)  # type: ignore[return-value]

    def read_label(self, image: bytes, mime: str) -> AiLabel:
        return self._call(image, mime, LABEL_PROMPT, AiLabel)  # type: ignore[return-value]


_recognizer: Recognizer | None = None


def get_recognizer() -> Recognizer:
    global _recognizer
    if _recognizer is None:
        _recognizer = GeminiRecognizer(settings.gemini_api_key, settings.gemini_model, settings.gemini_fallback_model)
    return _recognizer


# ---------- 後處理（純 Python） ----------
def postprocess(db: Session, ai: AiResult, hints: UserHints | None = None) -> RecognizeResponse:
    if not ai.is_food or not ai.items:
        return RecognizeResponse(is_food=False, items=[], total_kcal=0, message="照片中找不到食物，請重新拍攝")

    hints = hints or UserHints()
    single = len(ai.items) == 1
    items: list[RecognizedItem] = []
    for it in ai.items:
        # 只有一項時，使用者在 ⑦ 改的品名／店家直接套用
        name = (hints.name if single and hints.name else it.name).strip()
        store = hints.store if single and hints.store else it.store_guess
        sweetness = hints.sweetness if it.is_drink else None
        ice = hints.ice if it.is_drink else None
        ratio = it.portion_ratio if it.portion_ratio > 0 else 1.0

        kcal, source = it.kcal, "ai"
        match = campus_food.find(db, name, store)
        if match is not None:
            kcal, source = match.kcal * ratio, "campus_db"
            store = store or match.store
        elif it.is_drink and it.base_kcal_without_sugar is not None and it.sugar_kcal_full is not None:
            kcal = calc.drink_kcal(it.base_kcal_without_sugar, it.sugar_kcal_full, sweetness)

        items.append(
            RecognizedItem(
                name=name,
                kcal=round(max(kcal, 0.0)),
                portion=(hints.portion if single and hints.portion else it.portion),
                is_drink=it.is_drink,
                store=store,
                sweetness=sweetness,
                ice=ice,
                source=source,
                confidence=max(0.0, min(it.confidence, 1.0)),
            )
        )
    return RecognizeResponse(is_food=True, items=items, total_kcal=sum(i.kcal for i in items))


def label_to_response(label: AiLabel, servings: float | None) -> RecognizeResponse:
    if not label.is_label:
        return RecognizeResponse(is_food=False, items=[], total_kcal=0, message="看不到營養標示，請對準標示表重拍")
    n = servings if servings and servings > 0 else label.servings_per_package
    kcal = round(label.kcal_per_serving * n)
    item = RecognizedItem(name=label.name, kcal=kcal, portion=f"{n:g} 份", source="label", confidence=0.9)
    return RecognizeResponse(is_food=True, items=[item], total_kcal=kcal)
