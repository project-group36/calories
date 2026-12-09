"""限制同時打 AI 的請求數量（把尖峰攤平）。

沒人用、或同時使用的人數低於上限時，請求會立刻送去辨識、完全不用等。
只有在名額被占滿時，後面的請求才會排隊；排隊最多等 settings.ai_queue_wait_s 秒，
等不到就回 503 請使用者稍後再試（不讓他們一直卡到 App 逾時）。
"""
from __future__ import annotations

import asyncio
from typing import Awaitable, Callable, TypeVar

from fastapi import HTTPException, status

from ..config import settings

T = TypeVar("T")

_gate: asyncio.Semaphore | None = None

# 排隊等不到名額時回給前端的訊息。
QUEUE_FULL_MESSAGE = "AI 現在使用的人太多，請稍後再試"


def _get_gate() -> asyncio.Semaphore:
    """取得（必要時建立）全域的並行閘門。第一次用到時才依設定建立。"""
    global _gate
    if _gate is None:
        _gate = asyncio.Semaphore(settings.ai_concurrency)
    return _gate


async def run_gated(fn: Callable[[], T]) -> T:
    """在並行上限內執行 fn（會阻塞的同步函式，丟到背景執行緒跑）。

    - 名額有空：立刻拿到、立刻執行。
    - 名額滿了：排隊等，最多 settings.ai_queue_wait_s 秒；等不到就丟 503。
    """
    gate = _get_gate()
    try:
        await asyncio.wait_for(gate.acquire(), timeout=settings.ai_queue_wait_s)
    except asyncio.TimeoutError:
        raise HTTPException(
            status.HTTP_503_SERVICE_UNAVAILABLE, QUEUE_FULL_MESSAGE
        ) from None
    try:
        return await asyncio.to_thread(fn)
    finally:
        gate.release()
