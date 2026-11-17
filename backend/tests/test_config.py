from pathlib import Path

from app import config


def test_relative_sqlite_path_is_anchored_to_backend(monkeypatch):
    monkeypatch.setenv("DATABASE_URL", "sqlite:///./dev.db")
    url = config._database_url()
    assert Path(url.removeprefix("sqlite:///")) == (config.BACKEND_DIR / "dev.db").resolve()


def test_absolute_and_other_urls_unchanged(monkeypatch, tmp_path):
    absolute = f"sqlite:///{tmp_path / 'x.db'}"
    monkeypatch.setenv("DATABASE_URL", absolute)
    assert config._database_url() == absolute
    monkeypatch.setenv("DATABASE_URL", "postgresql://u:p@host/db")
    assert config._database_url() == "postgresql://u:p@host/db"
    monkeypatch.setenv("DATABASE_URL", "sqlite://")
    assert config._database_url() == "sqlite://"
