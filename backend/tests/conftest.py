from __future__ import annotations

import os

os.environ.setdefault("PASSWORD_ITERATIONS", "1000")  # 測試時加快密碼雜湊
os.environ.setdefault("ELEVATION_FALLBACK", "none")
os.environ.setdefault("DEM_PATH", "__no_dem__.npz")
os.environ.setdefault("TAIWAN_DEM_DIR", "__no_taiwan_dem__")  # 其他測試不依賴地形資料

from datetime import date, datetime  # noqa: E402

import pytest  # noqa: E402
from fastapi.testclient import TestClient  # noqa: E402
from sqlalchemy.orm import sessionmaker  # noqa: E402
from sqlalchemy.pool import StaticPool  # noqa: E402

from app import deps  # noqa: E402
from app.db import Base, get_db, make_engine  # noqa: E402
from app.main import app  # noqa: E402
from app.models import User  # noqa: E402
from app.security import hash_password  # noqa: E402


class FakeElevation:
    """測試用高度：依緯度線性變化，往北每 100 m 升高 5 m（5% 坡）。"""

    def __init__(self, slope_per_m: float = 0.0):
        self.slope = slope_per_m

    def lookup(self, coords):
        return [100 + (lat - 24.79) * 111_000 * self.slope for lat, _ in coords]


@pytest.fixture
def db_session():
    engine = make_engine("sqlite://", poolclass=StaticPool)
    Base.metadata.create_all(engine)
    Session = sessionmaker(bind=engine, autoflush=False, expire_on_commit=False)
    session = Session()
    yield session
    session.close()


@pytest.fixture
def fake_elevation():
    return FakeElevation()


@pytest.fixture
def client(db_session, fake_elevation):
    app.dependency_overrides[get_db] = lambda: db_session
    app.dependency_overrides[deps.elevation_provider] = lambda: fake_elevation
    with TestClient(app) as c:
        yield c
    app.dependency_overrides.clear()


@pytest.fixture
def user(db_session):
    u = User(
        username="jiachen", display_name="家溱", password_hash=hash_password("abc12345"),
        gender="female", birthday=date(2005, 3, 18), height_cm=160, weight_kg=52,
        # 歷史只顯示建立帳號後的日子；測試會查 2026 年各種日期，所以當作很早就註冊
        created_at=datetime(2026, 1, 1),
    )
    db_session.add(u)
    db_session.commit()
    return u


@pytest.fixture
def auth(client, user):
    token = client.post("/auth/login", json={"username": "jiachen", "password": "abc12345"}).json()["token"]
    return {"Authorization": f"Bearer {token}"}
