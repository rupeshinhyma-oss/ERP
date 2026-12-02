"""Granular RBAC tests for REPORTS modules: Deleted Orders, General Reports, and Financial Planning Report."""

from __future__ import annotations

import importlib.util
import io
import uuid
from datetime import date, datetime, timezone
from pathlib import Path

import pytest
from alembic.migration import MigrationContext
from alembic.operations import Operations
from fastapi import FastAPI
from httpx import ASGITransport, AsyncClient
from sqlalchemy.ext.asyncio import AsyncSession, async_sessionmaker, create_async_engine
from sqlalchemy.pool import StaticPool

from app.auth.dependencies import get_current_user
from app.auth.service import CurrentUser
from app.core.constants import RecordStatus
from app.core.exception_handlers import register_exception_handlers
from app.database.base import Base
from app.database.session import get_db_session
from app.financial_planning.routes import router as financial_planning_router
from app.main import create_application  # noqa: F401 - ensures all ORM models are registered
from app.purchase.models import LocalPurchase
from app.sales.models import SaleOrder
from app.sales.routes import router as sales_router
from app.technical_tasks.routes import router as technical_tasks_router

VERSIONS = Path(__file__).resolve().parents[1] / "alembic" / "versions"
FP_MIGRATION = "z8f9a0b1c2d3_create_financial_planning_entries.py"


def _migrate(sync_conn, filename: str, direction: str = "upgrade") -> None:
    spec = importlib.util.spec_from_file_location(filename[:-3], VERSIONS / filename)
    module = importlib.util.module_from_spec(spec)
    assert spec and spec.loader
    spec.loader.exec_module(module)
    with Operations.context(MigrationContext.configure(sync_conn)):
        getattr(module, direction)()


def test_reports_bootstrap_permissions_and_order():
    from scripts.seed import BOOTSTRAP_PERMISSIONS

    by_mod: dict[str, set[str]] = {}
    for code, module, *_ in BOOTSTRAP_PERMISSIONS:
        by_mod.setdefault(module, set()).add(code)

    assert by_mod["deleted_orders"] == {
        "deleted_orders.view",
        "deleted_orders.download",
        "deleted_orders.restore",
        "deleted_orders.manage",
    }
    assert by_mod["general_reports"] == {
        "general_reports.view",
        "general_reports.call_logs.view",
        "general_reports.monthly_summary.view",
        "general_reports.manage",
    }
    assert by_mod["financial_planning"] == {
        "financial_planning.view",
        "financial_planning.cleared.view",
        "financial_planning.export",
        "financial_planning.update_terms",
        "financial_planning.record_payment",
        "financial_planning.attach_invoice",
        "financial_planning.manage",
    }


@pytest.fixture
async def reports_env():
    engine = create_async_engine(
        "sqlite+aiosqlite://",
        poolclass=StaticPool,
        connect_args={"check_same_thread": False},
    )
    needed_tables = [
        "users",
        "roles",
        "permissions",
        "role_permissions",
        "user_permissions",
        "user_permission_overrides",
        "brands",
        "product_categories",
        "product_sub_categories",
        "units_of_measurement",
        "taxes",
        "warehouses",
        "products",
        "master_companies",
        "buyers",
        "payment_terms",
        "planning_sheets",
        "planning_columns",
        "planning_rows",
        "local_purchases",
        "local_purchase_items",
        "import_purchases",
        "import_purchase_items",
        "sales_orders",
        "sales_order_items",
        "discount_payments",
        "technical_tasks",
        "technical_task_call_logs",
        "technical_task_logs",
    ]
    tables = [Base.metadata.tables[t] for t in needed_tables if t in Base.metadata.tables]
    async with engine.begin() as conn:
        await conn.run_sync(lambda c: Base.metadata.create_all(c, tables=tables))
        await conn.run_sync(_migrate, FP_MIGRATION, "upgrade")

    maker = async_sessionmaker(bind=engine, class_=AsyncSession, expire_on_commit=False)

    order_id = uuid.uuid4()
    lp_id = uuid.uuid4()
    async with maker() as s:
        s.add(
            SaleOrder(
                id=order_id,
                order_no="SO-DEL-RBAC-01",
                buyer_name="Deleted Buyer",
                company_name="Deleted Buyer",
                warehouse="Mumbai",
                order_date="30-11-2026",
                currency="INR",
                status="pending",
                total_basic=1000.0,
                total_tax=180.0,
                total_amount=1180.0,
                amount_inc_gst=1180.0,
                total_quantity=1.0,
                deleted_at=datetime.now(timezone.utc),
            )
        )
        s.add(
            LocalPurchase(
                id=lp_id,
                supplier_name="SUPPLIER FP RBAC",
                warehouse="Mumbai",
                invoice_no="LP-FP-01",
                invoice_date=date(2026, 11, 30),
                invoice_value_ex_gst=5000.0,
                invoice_value_inc_gst=5900.0,
                status="confirmed",
                created_by="Admin",
            )
        )
        await s.commit()

    app = FastAPI()
    register_exception_handlers(app)
    app.include_router(sales_router, prefix="/api/v1")
    app.include_router(technical_tasks_router, prefix="/api/v1")
    app.include_router(financial_planning_router, prefix="/api/v1")

    state: dict[str, CurrentUser] = {
        "user": CurrentUser(id=uuid.uuid4(), username="none", permissions=set())
    }

    async def _db():
        async with maker() as session:
            try:
                yield session
                await session.commit()
            except BaseException:
                await session.rollback()
                raise

    app.dependency_overrides[get_db_session] = _db
    app.dependency_overrides[get_current_user] = lambda: state["user"]

    def _set_perms(*perms: str) -> None:
        state["user"] = CurrentUser(id=uuid.uuid4(), username="tester", permissions=set(perms))

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        yield {
            "client": client,
            "set_perms": _set_perms,
            "order_id": order_id,
            "lp_entry_key": f"local_purchase:{lp_id}:supplier",
        }

    await engine.dispose()


@pytest.mark.asyncio
async def test_deleted_orders_granular_rbac(reports_env):
    client: AsyncClient = reports_env["client"]
    set_perms = reports_env["set_perms"]
    order_id = reports_env["order_id"]

    set_perms()
    assert (await client.get("/api/v1/sales/deleted-orders")).status_code == 403
    assert (await client.post(f"/api/v1/sales/deleted-orders/{order_id}/restore")).status_code == 403

    set_perms("deleted_orders.view")
    assert (await client.get("/api/v1/sales/deleted-orders")).status_code == 200
    assert (await client.post(f"/api/v1/sales/deleted-orders/{order_id}/restore")).status_code == 403

    set_perms("deleted_orders.restore")
    assert (await client.get("/api/v1/sales/deleted-orders")).status_code == 403
    res = await client.post(f"/api/v1/sales/deleted-orders/{order_id}/restore")
    assert res.status_code == 200
    assert res.json()["data"]["restored"] is True


@pytest.mark.asyncio
async def test_general_reports_granular_rbac(reports_env):
    client: AsyncClient = reports_env["client"]
    set_perms = reports_env["set_perms"]

    set_perms()
    assert (await client.get("/api/v1/technical-tasks/call-log-report")).status_code == 403
    assert (await client.get("/api/v1/technical-tasks/monthly-summary")).status_code == 403

    # general_reports.view alone opens the page route but must NOT unlock either tab endpoint
    set_perms("general_reports.view")
    assert (await client.get("/api/v1/technical-tasks/call-log-report")).status_code == 403
    assert (await client.get("/api/v1/technical-tasks/monthly-summary")).status_code == 403

    set_perms("general_reports.call_logs.view")
    assert (await client.get("/api/v1/technical-tasks/call-log-report")).status_code == 200
    assert (await client.get("/api/v1/technical-tasks/monthly-summary")).status_code == 403

    set_perms("general_reports.monthly_summary.view")
    assert (await client.get("/api/v1/technical-tasks/call-log-report")).status_code == 403
    assert (await client.get("/api/v1/technical-tasks/monthly-summary")).status_code == 200

    set_perms("general_reports.manage")
    assert (await client.get("/api/v1/technical-tasks/call-log-report")).status_code == 200
    assert (await client.get("/api/v1/technical-tasks/monthly-summary")).status_code == 200


@pytest.mark.asyncio
async def test_financial_planning_granular_rbac(reports_env):
    client: AsyncClient = reports_env["client"]
    set_perms = reports_env["set_perms"]
    key = reports_env["lp_entry_key"]

    set_perms()
    assert (await client.get("/api/v1/financial-planning")).status_code == 403
    assert (await client.patch(f"/api/v1/financial-planning/entries/{key}/terms", json={"payment_terms": "Net 15"})).status_code == 403
    assert (await client.post(f"/api/v1/financial-planning/entries/{key}/record-payment", json={"amount": 100})).status_code == 403
    assert (await client.patch(f"/api/v1/financial-planning/entries/{key}/attachment", json={"attachment_type": "invoice", "file_url": "/u/a.pdf", "file_name": "a.pdf"})).status_code == 403

    # View only: returns Pending entries directly, excludes Cleared entries, rejects all writes 403
    set_perms("financial_planning.view")
    fp_view_only = await client.get("/api/v1/financial-planning")
    assert fp_view_only.status_code == 200
    pending_items = fp_view_only.json()["data"]["items"]
    assert any(item["id"] == key for item in pending_items)
    assert all(item["status"] != "Cleared" for item in pending_items)
    assert (await client.patch(f"/api/v1/financial-planning/entries/{key}/terms", json={"payment_terms": "Net 15"})).status_code == 403
    assert (await client.post(f"/api/v1/financial-planning/entries/{key}/record-payment", json={"amount": 100})).status_code == 403
    assert (await client.patch(f"/api/v1/financial-planning/entries/{key}/attachment", json={"attachment_type": "invoice", "file_url": "/u/a.pdf", "file_name": "a.pdf"})).status_code == 403
    assert (await client.post("/api/v1/financial-planning/upload", files={"file": ("t.pdf", io.BytesIO(b"%PDF-1.4"), "application/pdf")})).status_code == 403

    # Cleared tab permission only: Pending entries filtered out, Cleared only
    set_perms("financial_planning.cleared.view")
    fp_cleared = await client.get("/api/v1/financial-planning")
    assert fp_cleared.status_code == 200
    cleared_items = fp_cleared.json()["data"]["items"]
    assert all(item["status"] == "Cleared" for item in cleared_items)
    assert key not in [item["id"] for item in cleared_items]

    # Update terms only
    set_perms("financial_planning.view", "financial_planning.update_terms")
    assert (await client.patch(f"/api/v1/financial-planning/entries/{key}/terms", json={"payment_terms": "Net 15"})).status_code == 200
    assert (await client.post(f"/api/v1/financial-planning/entries/{key}/record-payment", json={"amount": 100})).status_code == 403
    assert (await client.patch(f"/api/v1/financial-planning/entries/{key}/attachment", json={"attachment_type": "invoice", "file_url": "/u/a.pdf", "file_name": "a.pdf"})).status_code == 403

    # Record payment only
    set_perms("financial_planning.view", "financial_planning.record_payment")
    assert (await client.post(f"/api/v1/financial-planning/entries/{key}/record-payment", json={"amount": 100})).status_code == 200
    assert (await client.patch(f"/api/v1/financial-planning/entries/{key}/terms", json={"payment_terms": "Net 30"})).status_code == 403

    # Attach invoice only
    set_perms("financial_planning.view", "financial_planning.attach_invoice")
    assert (await client.patch(f"/api/v1/financial-planning/entries/{key}/attachment", json={"attachment_type": "invoice", "file_url": "/u/a.pdf", "file_name": "a.pdf"})).status_code == 200
    assert (await client.patch(f"/api/v1/financial-planning/entries/{key}/terms", json={"payment_terms": "Net 30"})).status_code == 403

    # Manage All unlocks everything
    set_perms("financial_planning.manage")
    assert (await client.get("/api/v1/financial-planning")).status_code == 200
    assert (await client.patch(f"/api/v1/financial-planning/entries/{key}/terms", json={"payment_terms": "Advance"})).status_code == 200
    assert (await client.post(f"/api/v1/financial-planning/entries/{key}/record-payment", json={"amount": 50})).status_code == 200
    assert (await client.patch(f"/api/v1/financial-planning/entries/{key}/attachment", json={"attachment_type": "invoice", "file_url": "/u/b.pdf", "file_name": "b.pdf"})).status_code == 200
