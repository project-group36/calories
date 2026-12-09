"""並行閘門（排隊）：名額有空立刻跑，名額滿了排隊、等太久回 503。不需要真的 Gemini。"""
import asyncio
from types import SimpleNamespace

import pytest
from fastapi import HTTPException

from app.services import ai_gate


def _patch(monkeypatch, *, concurrency: int, wait_s: float):
    """換掉 ai_gate 讀的設定，並重建閘門以套用新的並行上限。"""
    monkeypatch.setattr(
        ai_gate, "settings", SimpleNamespace(ai_concurrency=concurrency, ai_queue_wait_s=wait_s)
    )
    monkeypatch.setattr(ai_gate, "_gate", None)


def test_runs_immediately_when_free(monkeypatch):
    """沒人在用：直接拿到名額、立刻執行，拿到回傳值。"""
    _patch(monkeypatch, concurrency=3, wait_s=5)
    result = asyncio.run(ai_gate.run_gated(lambda: "ok"))
    assert result == "ok"


def test_times_out_when_full(monkeypatch):
    """名額被占滿且短時間內空不出來：排隊等太久 → 回 503。"""
    _patch(monkeypatch, concurrency=1, wait_s=0.05)

    async def scenario():
        # 先占走唯一的名額，模擬「已經有人在用」。
        await ai_gate._get_gate().acquire()
        with pytest.raises(HTTPException) as exc:
            await ai_gate.run_gated(lambda: "should-not-run")
        assert exc.value.status_code == 503
        assert ai_gate.QUEUE_FULL_MESSAGE in exc.value.detail

    asyncio.run(scenario())


def test_queued_request_runs_after_slot_frees(monkeypatch):
    """名額滿了但很快放開：排隊的請求等到名額後仍會執行成功。"""
    _patch(monkeypatch, concurrency=1, wait_s=5)

    async def scenario():
        gate = ai_gate._get_gate()
        await gate.acquire()  # 占住唯一名額

        async def free_slot_soon():
            await asyncio.sleep(0.05)
            gate.release()

        freeing = asyncio.create_task(free_slot_soon())
        # 一開始拿不到名額，等 freeing 放開後才跑完。
        result = await ai_gate.run_gated(lambda: "done")
        await freeing
        assert result == "done"

    asyncio.run(scenario())


def test_limits_concurrency(monkeypatch):
    """同時最多只有 ai_concurrency 個請求在執行，其餘排隊。"""
    _patch(monkeypatch, concurrency=2, wait_s=5)

    running = 0
    peak = 0
    lock = None  # 於協程內建立

    def work():
        nonlocal running, peak
        running += 1
        peak = max(peak, running)
        # 用阻塞 sleep 模擬「正在打 AI」，因為會在背景執行緒跑。
        import time

        time.sleep(0.05)
        running -= 1
        return "x"

    async def scenario():
        tasks = [asyncio.create_task(ai_gate.run_gated(work)) for _ in range(6)]
        await asyncio.gather(*tasks)

    asyncio.run(scenario())
    assert peak <= 2
