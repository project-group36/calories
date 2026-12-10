"""FastAPI 進入點。本機啟動：

    cd backend
    .venv\\Scripts\\uvicorn app.main:app --reload --host 0.0.0.0 --port 8000

API 文件：http://localhost:8000/docs
"""
from __future__ import annotations

from contextlib import asynccontextmanager

from fastapi import FastAPI

from .db import init_db
from .routers import activities, advice, auth, logs, recognize, reminder, summary


@asynccontextmanager
async def lifespan(app: FastAPI):
    init_db()
    yield


app = FastAPI(title="熱量收支 API", version="0.1.0", lifespan=lifespan)

for r in (auth.router, logs.router, summary.router, activities.router, recognize.router, advice.router, reminder.router):
    app.include_router(r)


@app.get("/health", tags=["系統"])
def health() -> dict:
    return {"ok": True}
