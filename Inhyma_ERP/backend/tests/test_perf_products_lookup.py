"""Regression and performance tests for GET /api/v1/masters/products/lookup (Item B)."""

from __future__ import annotations

import uuid

import pytest
from httpx import ASGITransport, AsyncClient
from sqlalchemy import event
from sqlalchemy.ext.asyncio import async_sessionmaker, create_async_engine
from sqlalchemy.pool import StaticPool

from app.auth.dependencies import get_current_user
from app.auth.service import CurrentUser
from app.database.base import Base
from app.database.session import get_db_session
from app.main import create_application
from app.masters.product_categories.models import ProductCategory
from app.masters.products.models import Product
from app.masters.uom.models import UnitOfMeasurement


def _make_user(perms: set[str], *, is_super_admin: bool = False) -> CurrentUser:
    return CurrentUser(
        id=uuid.uuid4(),
        username="tester",
        display_name="Tester",
        is_super_admin=is_super_admin,
        permissions=perms,
    )


@pytest.mark.asyncio
async def test_products_lookup_rbac_and_single_query():
    engine = create_async_engine(
        "sqlite+aiosqlite:///:memory:",
        connect_args={"check_same_thread": False},
        poolclass=StaticPool,
    )
    async with engine.begin() as conn:
        await conn.run_sync(Base.metadata.create_all)

    session_factory = async_sessionmaker(engine, expire_on_commit=False)

    cat_id = uuid.uuid4()
    uom_id = uuid.uuid4()
    prod_ids: list[uuid.UUID] = []

    async with session_factory() as db:
        db.add(ProductCategory(id=cat_id, name="Machines", code="CAT-M"))
        db.add(UnitOfMeasurement(id=uom_id, name="Piece", code="PCS"))
        await db.flush()
        for idx in range(15):
            pid = uuid.uuid4()
            prod_ids.append(pid)
            db.add(
                Product(
                    id=pid,
                    product_code=f"PRD-{idx:03d}",
                    product_name=f"CNC Machine {idx:03d}",
                    product_name_tally=f"CNC Machine {idx:03d}",
                    category_id=cat_id,
                    uom_id=uom_id,
                )
            )
        await db.commit()

    app = create_application()

    async def _override_db():
        async with session_factory() as session:
            yield session

    app.dependency_overrides[get_db_session] = _override_db

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://testserver") as ac:
        # 1. Zero-perm user MUST be rejected with 403 (exact same RBAC boundary as GET /products/{id})
        app.dependency_overrides[get_current_user] = lambda: _make_user(set())
        denied = await ac.get("/api/v1/masters/products/lookup")
        assert denied.status_code == 403

        # 2. Authorized user gets all 15 products in 1 SQL query
        app.dependency_overrides[get_current_user] = lambda: _make_user({"product.view"})
        sql_count = 0

        def _count_sql(conn, cursor, statement, parameters, context, executemany):
            nonlocal sql_count
            sql_count += 1

        event.listen(engine.sync_engine, "before_cursor_execute", _count_sql)
        try:
            res_all = await ac.get("/api/v1/masters/products/lookup")
        finally:
            event.remove(engine.sync_engine, "before_cursor_execute", _count_sql)

        assert res_all.status_code == 200
        body = res_all.json()["data"]
        assert len(body) == 15
        assert sql_count == 1
        assert {"id", "name", "product_name", "product_code"} <= set(body[0].keys())

        # 3. Optional ?ids= filters cleanly to requested IDs
        subset = [str(prod_ids[1]), str(prod_ids[7])]
        res_subset = await ac.get(
            "/api/v1/masters/products/lookup",
            params={"ids": ",".join(subset)},
        )
        assert res_subset.status_code == 200
        subset_ids = {row["id"] for row in res_subset.json()["data"]}
        assert subset_ids == set(subset)

    await engine.dispose()
