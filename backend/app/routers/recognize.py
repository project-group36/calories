"""拍照辨識（⑥ → ⑦）。照片只在記憶體中處理，不儲存。"""
from __future__ import annotations

from typing import Literal

from fastapi import APIRouter, Depends, File, Form, HTTPException, UploadFile, status
from sqlalchemy.orm import Session

from ..db import get_db
from ..deps import current_user, recognizer
from ..models import User
from ..services.ai_gate import run_gated
from ..services.gemini import (
    GeminiUnavailable,
    Recognizer,
    RecognizeResponse,
    UserHints,
    hints_prompt,
    label_to_response,
    postprocess,
)

router = APIRouter(prefix="/foods/recognize", tags=["拍照辨識"])

MAX_IMAGE_BYTES = 6 * 1024 * 1024
ALLOWED_MIME = {"image/jpeg", "image/png", "image/webp", "image/heic"}


async def _read_image(image: UploadFile) -> tuple[bytes, str]:
    mime = image.content_type or "image/jpeg"
    if mime not in ALLOWED_MIME:
        raise HTTPException(status.HTTP_415_UNSUPPORTED_MEDIA_TYPE, "只支援 JPG、PNG、WEBP、HEIC 照片")
    data = await image.read()
    if not data:
        raise HTTPException(status.HTTP_400_BAD_REQUEST, "照片是空的，請重新拍攝")
    if len(data) > MAX_IMAGE_BYTES:
        raise HTTPException(status.HTTP_413_CONTENT_TOO_LARGE, "照片太大，請壓縮到 6 MB 以下")
    return data, mime


@router.post("", response_model=RecognizeResponse)
async def recognize(
    image: UploadFile = File(...),
    mode: Literal["food", "label"] = Form("food"),
    servings: float | None = Form(None),
    user: User = Depends(current_user),
    db: Session = Depends(get_db),
    rec: Recognizer = Depends(recognizer),
) -> RecognizeResponse:
    data, mime = await _read_image(image)
    try:
        if mode == "label":
            label = await run_gated(lambda: rec.read_label(data, mime))
            return label_to_response(label, servings)
        ai = await run_gated(lambda: rec.recognize_food(data, mime, None))
        return postprocess(db, ai)
    except GeminiUnavailable as exc:
        raise HTTPException(status.HTTP_503_SERVICE_UNAVAILABLE, str(exc)) from exc


@router.post("/refine", response_model=RecognizeResponse)
async def refine(
    image: UploadFile = File(...),
    name: str | None = Form(None),
    store: str | None = Form(None),
    portion: str | None = Form(None),
    sweetness: str | None = Form(None),
    ice: str | None = Form(None),
    note: str | None = Form(None),
    user: User = Depends(current_user),
    db: Session = Depends(get_db),
    rec: Recognizer = Depends(recognizer),
) -> RecognizeResponse:
    """⑦「更新評估」：帶著使用者補充的資訊和原照片重新估計。"""
    data, mime = await _read_image(image)
    hints = UserHints(name=name, store=store, portion=portion, sweetness=sweetness, ice=ice, note=note)
    try:
        ai = await run_gated(lambda: rec.recognize_food(data, mime, hints_prompt(hints)))
    except GeminiUnavailable as exc:
        raise HTTPException(status.HTTP_503_SERVICE_UNAVAILABLE, str(exc)) from exc
    return postprocess(db, ai, hints)
