"""飲食建議（設定頁手動觸發）。彙整近 7 天飲食交給 Gemini 分析。"""
from __future__ import annotations

from fastapi import APIRouter, Depends, HTTPException, status
from pydantic import BaseModel
from sqlalchemy.orm import Session

from ..db import get_db
from ..deps import current_user, recognizer
from ..models import User
from ..services.ai_gate import run_gated
from ..services.diet_advice import DietAdvice, DietStats, NoDietData, generate_advice
from ..services.gemini import GeminiUnavailable, Recognizer

router = APIRouter(prefix="/advice", tags=["飲食建議"])


class DietAdviceOut(BaseModel):
    has_data: bool
    stats: DietStats | None = None
    advice: DietAdvice | None = None
    message: str | None = None  # 沒有資料時的提示


@router.get("/diet", response_model=DietAdviceOut)
async def diet_advice(
    user: User = Depends(current_user),
    db: Session = Depends(get_db),
    rec: Recognizer = Depends(recognizer),
) -> DietAdviceOut:
    try:
        stats, advice = await run_gated(lambda: generate_advice(rec, db, user))
    except NoDietData:
        return DietAdviceOut(has_data=False, message="最近 7 天還沒有飲食紀錄，先記錄幾餐再回來看看吧。")
    except GeminiUnavailable as exc:
        raise HTTPException(status.HTTP_503_SERVICE_UNAVAILABLE, str(exc)) from exc
    return DietAdviceOut(has_data=True, stats=stats, advice=advice)
