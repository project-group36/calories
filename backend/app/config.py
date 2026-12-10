"""讀取環境變數設定。所有機密（DB 密碼、Gemini Key、JWT secret）都只放在環境變數或 .env。"""
from __future__ import annotations

import os
from dataclasses import dataclass, field
from pathlib import Path
from zoneinfo import ZoneInfo

BACKEND_DIR = Path(__file__).resolve().parent.parent


def _load_dotenv(path: Path) -> None:
    """極簡 .env 讀取：KEY=VALUE 一行一個，已存在的環境變數不覆蓋。"""
    if not path.exists():
        return
    for raw in path.read_text(encoding="utf-8").splitlines():
        line = raw.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        key, value = line.split("=", 1)
        os.environ.setdefault(key.strip(), value.strip().strip('"').strip("'"))


_load_dotenv(BACKEND_DIR / ".env")


def _database_url() -> str:
    """SQLite 的相對路徑一律以 backend/ 為基準，避免從不同資料夾執行工具時寫到不同的檔案。"""
    url = os.getenv("DATABASE_URL", "sqlite:///dev.db")
    prefix = "sqlite:///"
    if url.startswith(prefix) and url != "sqlite://":
        path = Path(url[len(prefix):])
        if not path.is_absolute():
            return f"{prefix}{(BACKEND_DIR / path).resolve()}"
    return url


@dataclass(frozen=True)
class Settings:
    database_url: str = field(default_factory=_database_url)
    jwt_secret: str = field(default_factory=lambda: os.getenv("JWT_SECRET", "dev-only-secret-change-me-in-production-0000"))
    jwt_expire_days: int = field(default_factory=lambda: int(os.getenv("JWT_EXPIRE_DAYS", "30")))
    gemini_api_key: str = field(default_factory=lambda: os.getenv("GEMINI_API_KEY", ""))
    gemini_api_key_secondary: str = field(default_factory=lambda: os.getenv("GEMINI_API_KEY_SECONDARY", ""))
    gemini_api_key_tertiary: str = field(default_factory=lambda: os.getenv("GEMINI_API_KEY_TERTIARY", ""))
    # 可選：用逗號列出多把金鑰輪替。沒設就讀取上面的個別變數。
    gemini_api_keys: str = field(default_factory=lambda: os.getenv("GEMINI_API_KEYS", ""))
    # 同時最多幾個請求打 AI（其他排隊）；排隊最多等幾秒，等不到就回「稍後再試」。把尖峰攤平。
    ai_concurrency: int = field(default_factory=lambda: int(os.getenv("AI_CONCURRENCY", "3")))
    ai_queue_wait_s: float = field(default_factory=lambda: float(os.getenv("AI_QUEUE_WAIT_S", "15")))
    gemini_model: str = field(default_factory=lambda: os.getenv("GEMINI_MODEL", "gemini-3.5-flash-lite"))
    gemini_fallback_model: str = field(default_factory=lambda: os.getenv("GEMINI_FALLBACK_MODEL", "gemini-3.1-flash-lite"))
    # 可選：用逗號列出要依序嘗試的模型（忙碌就換下一個）。沒設就用上面主要＋備用兩個。
    gemini_models: str = field(default_factory=lambda: os.getenv("GEMINI_MODELS", ""))
    dem_path: Path = field(default_factory=lambda: Path(os.getenv("DEM_PATH", str(BACKEND_DIR / "data" / "campus_dem.npz"))))
    taiwan_dem_dir: Path = field(default_factory=lambda: Path(os.getenv("TAIWAN_DEM_DIR", str(BACKEND_DIR / "data" / "taiwan_dem"))))
    elevation_fallback: str = field(default_factory=lambda: os.getenv("ELEVATION_FALLBACK", "open-meteo"))
    password_iterations: int = field(default_factory=lambda: int(os.getenv("PASSWORD_ITERATIONS", "390000")))
    timezone: ZoneInfo = field(default_factory=lambda: ZoneInfo("Asia/Taipei"))


settings = Settings()
