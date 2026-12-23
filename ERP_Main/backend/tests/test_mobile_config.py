"""Tests for GET /api/v1/mobile/config (public start-up configuration for the Flutter app)."""

from __future__ import annotations

import pytest
from fastapi import FastAPI
from httpx import ASGITransport, AsyncClient

from app.core.config import settings
from app.database.session import get_db_session
from app.mobile.routes import router as mobile_router


class _BrokenDb:
    async def execute(self, *_a, **_k):
        raise RuntimeError("registry unavailable")


class _Rows:
    def __init__(self, rows):
        self._rows = rows

    def all(self):
        return self._rows


class _RegistryDb:
    async def execute(self, *_a, **_k):
        return _Rows([("inhyma", "Inhyma ERP", "inhyma"), ("yinglima", "Yinglima ERP", "yinglima"), ("newerp", "", "New ERP")])


def _app(db) -> FastAPI:
    app = FastAPI()
    app.include_router(mobile_router, prefix="/api/v1")

    async def _db():
        yield db

    app.dependency_overrides[get_db_session] = _db
    return app


@pytest.mark.asyncio
async def test_config_uses_public_override_then_internal_url_and_skips_unresolved(monkeypatch):
    monkeypatch.setattr(settings, "INHYMA_API_URL", "https://inhyma-internal.example.com/api/v1/")
    monkeypatch.setattr(settings, "YINGLIMA_API_URL", "https://yinglima.example.com")
    monkeypatch.setenv("MOBILE_INHYMA_API_URL", "https://inhyma-api.example.com/")
    monkeypatch.setattr(settings, "MOBILE_MIN_APP_VERSION", "1.1.0")
    async with AsyncClient(transport=ASGITransport(app=_app(_RegistryDb())), base_url="http://t") as c:
        body = (await c.get("/api/v1/mobile/config")).json()
    data = body["data"]
    assert body["success"] is True
    assert data["erps"] == [
        {"key": "inhyma", "name": "Inhyma ERP", "api_url": "https://inhyma-api.example.com"},
        {"key": "yinglima", "name": "Yinglima ERP", "api_url": "https://yinglima.example.com"},
    ]
    assert data["app_version"]["min_supported"] == "1.1.0"
    assert data["control_plane"]["key"] == "control-plane"


@pytest.mark.asyncio
async def test_config_falls_back_to_defaults_when_registry_unavailable(monkeypatch):
    monkeypatch.setattr(settings, "INHYMA_API_URL", "http://127.0.0.1:8002")
    monkeypatch.setattr(settings, "YINGLIMA_API_URL", "")
    monkeypatch.delenv("MOBILE_INHYMA_API_URL", raising=False)
    monkeypatch.delenv("MOBILE_YINGLIMA_API_URL", raising=False)
    monkeypatch.delenv("YINGLIMA_API_URL", raising=False)
    async with AsyncClient(transport=ASGITransport(app=_app(_BrokenDb())), base_url="http://t") as c:
        data = (await c.get("/api/v1/mobile/config")).json()["data"]
    assert data["erps"] == [{"key": "inhyma", "name": "Inhyma ERP", "api_url": "http://127.0.0.1:8002"}]
