"""
Wave 5 Regression Tests for Inhyma_ERP Route Ordering (AUD-022).

Verifies GET /masters/adjustment-purposes/export and GET /masters/call-types/export
are not shadowed by /{id} UUID path parameters.
"""

from __future__ import annotations

import uuid

import pytest
from httpx import ASGITransport, AsyncClient
from sqlalchemy.ext.asyncio import async_sessionmaker, create_async_engine
from sqlalchemy.pool import StaticPool

from app.auth.dependencies import get_current_user
from app.auth.service import CurrentUser
from app.database.base import Base
from app.database.session import get_db_session
from app.main import create_application
from app.masters.adjustment_purposes.models import AdjustmentPurpose
from app.masters.call_types.models import CallType


@pytest.mark.asyncio
async def test_aud022_export_routes_are_not_shadowed_by_uuid_id_routes():
    engine = create_async_engine("sqlite+aiosqlite:///:memory:", poolclass=StaticPool)
    async with engine.begin() as conn:
        await conn.run_sync(
            lambda sc: Base.metadata.create_all(sc, tables=[AdjustmentPurpose.__table__, CallType.__table__])
        )
    sf = async_sessionmaker(engine, expire_on_commit=False)

    async def _db():
        async with sf() as s:
            yield s

    admin = CurrentUser(
        id=uuid.uuid4(),
        username="exporter",
        is_super_admin=True,
        permissions={"*", "adjustment_purpose.export", "call_type.export"},
    )
    app = create_application()
    app.dependency_overrides[get_db_session] = _db
    app.dependency_overrides[get_current_user] = lambda: admin

    try:
        async with AsyncClient(transport=ASGITransport(app=app), base_url="http://testserver") as ac:
            r_adj = await ac.get("/api/v1/masters/adjustment-purposes/export", params={"format": "csv"})
            assert r_adj.status_code == 200, r_adj.text
            assert "text/csv" in r_adj.headers.get("content-type", "")

            r_call = await ac.get("/api/v1/masters/call-types/export", params={"format": "csv"})
            assert r_call.status_code == 200, r_call.text
            assert "text/csv" in r_call.headers.get("content-type", "")
    finally:
        await engine.dispose()
