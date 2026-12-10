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
from typing import Protocol, TypeVar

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


TModel = TypeVar("TModel", bound=BaseModel)


# ---------- 呼叫 Gemini ----------
class Recognizer(Protocol):
    def recognize_food(self, image: bytes, mime: str, extra_prompt: str | None) -> AiResult: ...
    def read_label(self, image: bytes, mime: str) -> AiLabel: ...
    def complete_json(self, prompt: str, schema: type[TModel]) -> TModel: ...  # 純文字 → 結構化（飲食建議用）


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


def _dedupe(models: list[str]) -> list[str]:
    """去掉空字串與重複，保留順序。"""
    seen: set[str] = set()
    out = []
    for m in models:
        m = (m or "").strip()
        if m and m not in seen:
            seen.add(m)
            out.append(m)
    return out


def _is_busy(exc: Exception) -> bool:
    """忙碌／逾時（換模型或稍後重試可能會好）vs 金鑰錯、模型名稱錯（換也沒用）。"""
    code = getattr(exc, "code", None) or getattr(exc, "status_code", None)
    return code in BUSY_CODES or "timeout" in exc.__class__.__name__.lower()


def run_with_retries(targets, generate_fn, *, budget_s, per_call_ms, max_backoff_s, sleep=time.sleep, now=time.monotonic):
    """依序嘗試多個目標（每個目標是一組「金鑰＋模型」），忙碌（429／503／逾時）就換下一個；
    全部試過一輪還忙，就指數退避（2、4、8…秒，上限 max_backoff_s）再從頭試，直到成功或用完時間預算。

    多把免費金鑰輪替可以攤開每把金鑰各自的額度，尖峰時比較不會整個卡住。
    金鑰錯、模型名稱錯這類換也沒用的錯誤立刻停止。超過 budget_s 就放棄（budget 比 App 逾時短）。
    """
    deadline = now() + budget_s
    last_exc: Exception | None = None
    pause = 0.0
    attempt = 0
    while True:
        if pause:
            sleep(pause)
        remaining = deadline - now()
        if attempt > 0 and remaining <= 1:
            break
        target = targets[attempt % len(targets)]
        timeout_ms = int(min(per_call_ms, max(remaining * 1000, 2000)))
        try:
            return generate_fn(target, timeout_ms)
        except Exception as exc:  # 網路、額度、金鑰錯誤
            last_exc = exc
            code = getattr(exc, "code", None) or getattr(exc, "status_code", None)
            log.warning("Gemini target %s failed (%s)", target, code or exc.__class__.__name__)
            if not _is_busy(exc):
                break  # 金鑰錯、模型名稱錯：換也沒用
        attempt += 1
        # 每個目標都試過一輪後，開始指數退避再重來（給忙碌的服務恢復時間）
        pause = (2.0 if pause == 0 else min(max_backoff_s, pause * 2)) if attempt % len(targets) == 0 else 0.0
    raise last_exc if last_exc else GeminiUnavailable("AI 辨識無法使用")


class GeminiRecognizer:
    """忙碌（503／429／逾時）時換下一組「金鑰＋模型」，全部忙就指數退避再重試，直到成功或用完預算。

    金鑰清單用 settings.gemini_api_keys（逗號分隔）；模型清單用 settings.gemini_models 或主要＋備用。
    多把免費金鑰輪替＝攤開各自額度，尖峰時比較不會整個卡住。時間預算 50 秒，短於 App 的 60 秒逾時。
    目標（target）是 (金鑰索引, 模型) 的組合；先把同一個模型的每把金鑰都試過，再換下一個模型。
    """

    PER_CALL_MS = 18_000
    # 單次請求重試的總時間上限（秒）。前面還有「排隊」最多等 ai_queue_wait_s 秒，
    # 兩者相加須小於 App 端的逾時（辨識 60 秒），所以這裡抓 40，留 20 秒給排隊。
    BUDGET_S = 40.0
    MAX_BACKOFF_S = 8.0

    def __init__(self, api_keys: list[str], models: list[str], cache_size: int = 64):
        keys = _dedupe(api_keys)
        if not keys:
            raise GeminiUnavailable("尚未設定 GEMINI_API_KEY")
        self._models = _dedupe(models)
        if not self._models:
            raise GeminiUnavailable("尚未設定 GEMINI_MODEL")
        self._clients = [self._make_client(k) for k in keys]
        # 先同一模型輪替所有金鑰，再換下一個模型
        self._targets = [(ci, m) for m in self._models for ci in range(len(self._clients))]
        self._cache: OrderedDict[str, BaseModel] = OrderedDict()
        self._cache_size = cache_size
        self._sleep = time.sleep  # 測試可換成假時鐘
        self._now = time.monotonic

    @staticmethod
    def _make_client(api_key: str):
        from google import genai  # 延遲匯入，測試時不需要
        from google.genai import types

        return genai.Client(
            api_key=api_key,
            http_options=types.HttpOptions(
                timeout=GeminiRecognizer.PER_CALL_MS, retry_options=types.HttpRetryOptions(attempts=1)
            ),
        )

    def _generate(self, target, image: bytes, mime: str, prompt: str, schema: type[BaseModel], timeout_ms: int):
        from google.genai import types

        client_idx, model = target
        return self._clients[client_idx].models.generate_content(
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
        try:
            resp = run_with_retries(
                self._targets,
                lambda target, timeout_ms: self._generate(target, image, mime, prompt, schema, timeout_ms),
                budget_s=self.BUDGET_S, per_call_ms=self.PER_CALL_MS, max_backoff_s=self.MAX_BACKOFF_S,
                sleep=self._sleep, now=self._now,
            )
        except Exception as exc:
            raise GeminiUnavailable(friendly_error(exc)) from exc
        parsed = resp.parsed if isinstance(resp.parsed, schema) else schema.model_validate_json(resp.text)
        self._cache[key] = parsed
        if len(self._cache) > self._cache_size:
            self._cache.popitem(last=False)
        return parsed

    def _generate_text(self, target, prompt: str, schema: type[BaseModel], timeout_ms: int):
        from google.genai import types

        client_idx, model = target
        return self._clients[client_idx].models.generate_content(
            model=model,
            contents=[prompt],
            config=types.GenerateContentConfig(
                response_mime_type="application/json",
                response_schema=schema,
                temperature=0.4,
                http_options=types.HttpOptions(timeout=timeout_ms, retry_options=types.HttpRetryOptions(attempts=1)),
            ),
        )

    def complete_json(self, prompt: str, schema: type[TModel]) -> TModel:
        """純文字 → 結構化 JSON（飲食建議用）。同一份文字會走快取，不重複呼叫。"""
        key = hashlib.sha256(prompt.encode() + schema.__name__.encode()).hexdigest()
        if key in self._cache:
            self._cache.move_to_end(key)
            return self._cache[key]  # type: ignore[return-value]
        try:
            resp = run_with_retries(
                self._targets,
                lambda target, timeout_ms: self._generate_text(target, prompt, schema, timeout_ms),
                budget_s=self.BUDGET_S, per_call_ms=self.PER_CALL_MS, max_backoff_s=self.MAX_BACKOFF_S,
                sleep=self._sleep, now=self._now,
            )
        except Exception as exc:
            raise GeminiUnavailable(friendly_error(exc)) from exc
        parsed = resp.parsed if isinstance(resp.parsed, schema) else schema.model_validate_json(resp.text)
        self._cache[key] = parsed
        if len(self._cache) > self._cache_size:
            self._cache.popitem(last=False)
        return parsed  # type: ignore[return-value]

    def recognize_food(self, image: bytes, mime: str, extra_prompt: str | None) -> AiResult:
        prompt = FOOD_PROMPT + ("\n\n" + extra_prompt if extra_prompt else "")
        return self._call(image, mime, prompt, AiResult)  # type: ignore[return-value]

    def read_label(self, image: bytes, mime: str) -> AiLabel:
        return self._call(image, mime, LABEL_PROMPT, AiLabel)  # type: ignore[return-value]


_recognizer: Recognizer | None = None


def recognizer_models() -> list[str]:
    """要依序嘗試的模型清單：優先用 GEMINI_MODELS（逗號分隔），否則主要＋備用。"""
    if settings.gemini_models.strip():
        return _dedupe(settings.gemini_models.split(","))
    return _dedupe([settings.gemini_model, settings.gemini_fallback_model])


def recognizer_keys() -> list[str]:
    """優先採用逗號分隔的 GEMINI_API_KEYS，留空時讀取個別金鑰。"""
    if settings.gemini_api_keys.strip():
        return _dedupe(settings.gemini_api_keys.split(","))
    return _dedupe([
        settings.gemini_api_key,
        settings.gemini_api_key_secondary,
        settings.gemini_api_key_tertiary,
    ])


def get_recognizer() -> Recognizer:
    global _recognizer
    if _recognizer is None:
        _recognizer = GeminiRecognizer(recognizer_keys(), recognizer_models())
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
