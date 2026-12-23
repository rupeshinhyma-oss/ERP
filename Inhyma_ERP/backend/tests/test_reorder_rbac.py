"""Granular 3-permission RBAC tests for Re-Order and removal of report.view."""

from __future__ import annotations

import uuid

import pytest
from httpx import ASGITransport, AsyncClient
from sqlalchemy.ext.asyncio import AsyncSession, async_sessionmaker, create_async_engine

from app.audit.models import AuditLog  # noqa: F401
from app.auth.dependencies import get_current_user
from app.auth.service import CurrentUser
from app.core.constants import RecordStatus
from app.database.base import Base
from app.database.session import get_db_session
from app.main import create_application
from app.masters.brands.models import Brand  # noqa: F401
from app.masters.product_categories.models import ProductCategory  # noqa: F401
from app.masters.product_sub_categories.models import ProductSubCategory  # noqa: F401
from app.masters.products.models import Product
from app.masters.taxes.models import Tax  # noqa: F401
from app.masters.uom.models import UnitOfMeasurement  # noqa: F401
from app.masters.warehouses.models import Warehouse  # noqa: F401
from app.inventory.models import (  # noqa: F401
    ProductStock,
    StockAdjustment,
    StockAdjustmentLineItem,
    StockTransfer,
    StockTransferLineItem,
)
from app.purchase.models import ImportPurchase, ImportPurchaseItem, LocalPurchase, LocalPurchaseItem  # noqa: F401
from app.sales.models import SaleOrder, SaleOrderItem  # noqa: F401

pytestmark = pytest.mark.asyncio

NEEDED_TABLES = (
    "brands",
    "product_categories",
    "product_sub_categories",
    "units_of_measurement",
    "taxes",
    "warehouses",
    "products",
    "product_dimension_rows",
    "product_machine_spares",
    "product_stocks",
    "stock_adjustments",
    "stock_adjustment_items",
    "stock_transfers",
    "stock_transfer_items",
    "sales_orders",
    "sales_order_items",
    "import_purchases",
    "import_purchase_items",
    "local_purchases",
    "local_purchase_items",
    "audit_logs",
)


@pytest.fixture
async def db():
    engine = create_async_engine("sqlite+aiosqlite:///:memory:")
    tables = [Base.metadata.tables[t] for t in NEEDED_TABLES if t in Base.metadata.tables]
    async with engine.begin() as conn:
        await conn.run_sync(lambda c: Base.metadata.create_all(c, tables=tables))
    maker = async_sessionmaker(bind=engine, class_=AsyncSession, expire_on_commit=False)
    async with maker() as s:
        p_id = uuid.uuid4()
        s.add(
            Product(
                id=p_id,
                product_name="Band Sealer RBAC",
                product_name_tally="Band Sealer RBAC",
                product_code="BS-RBAC-1",
                category_id=uuid.uuid4(),
                uom_id=uuid.uuid4(),
                status=RecordStatus.ACTIVE,
            )
        )
        await s.commit()
        yield s, p_id
    await engine.dispose()


async def test_reorder_granular_rbac_and_report_view_removal(db):
    from scripts.seed import BOOTSTRAP_PERMISSIONS

    all_codes = [row[0] for row in BOOTSTRAP_PERMISSIONS]
    assert "report.view" not in all_codes
    reorder_codes = {row[0] for row in BOOTSTRAP_PERMISSIONS if row[1] == "reorder"}
    assert reorder_codes == {"reorder.view", "reorder.export", "reorder.manage"}

    session, product_id = db
    active_perms: set[str] = set()
    app = create_application()

    async def _db():
        yield session

    app.dependency_overrides[get_db_session] = _db
    app.dependency_overrides[get_current_user] = lambda: CurrentUser(
        id=uuid.uuid4(), username="reorder_tester", permissions=set(active_perms)
    )

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://testserver") as ac:
        # 1. Product Stock or Product Master permissions alone must NOT grant Re-Order access
        active_perms.update({"product.view", "product_stock.view", "product_stock.manage"})
        assert (await ac.get("/api/v1/inventory/product-reorder")).status_code == 403
        assert (await ac.get("/api/v1/product-reorder/list")).status_code == 403
        assert (
            await ac.patch(
                f"/api/v1/inventory/product-reorder/{product_id}",
                json={"reorder_level": 5, "minimum_order_quantity": 2},
            )
        ).status_code == 403

        # 2. reorder.view can list Re-Order and inspect breakup, cannot view Product Stock list or edit thresholds
        active_perms.clear()
        active_perms.add("reorder.view")
        assert (await ac.get("/api/v1/inventory/product-reorder")).status_code == 200
        assert (await ac.get("/api/v1/product-reorder/list")).status_code == 200
        assert (
            await ac.get(
                "/api/v1/inventory/product-stock/breakup",
                params={"product_name": "Band Sealer RBAC", "warehouse": "Mumbai", "type": "physical"},
            )
        ).status_code == 200
        assert (await ac.get("/api/v1/inventory/product-stock")).status_code == 403
        assert (
            await ac.patch(
                f"/api/v1/inventory/product-reorder/{product_id}",
                json={"reorder_level": 5, "minimum_order_quantity": 2},
            )
        ).status_code == 403

        # 3. reorder.export alone cannot mutate thresholds
        active_perms.clear()
        active_perms.update({"reorder.view", "reorder.export"})
        assert (await ac.get("/api/v1/inventory/product-reorder")).status_code == 200
        assert (
            await ac.patch(
                f"/api/v1/inventory/product-reorder/{product_id}",
                json={"reorder_level": 5, "minimum_order_quantity": 2},
            )
        ).status_code == 403

        # 4. reorder.manage grants full access: list, breakup, and threshold edit
        active_perms.clear()
        active_perms.add("reorder.manage")
        assert (await ac.get("/api/v1/inventory/product-reorder")).status_code == 200
        assert (
            await ac.get(
                "/api/v1/inventory/product-stock/breakup",
                params={"product_name": "Band Sealer RBAC", "warehouse": "Mumbai", "type": "physical"},
            )
        ).status_code == 200
        patch_res = await ac.patch(
            f"/api/v1/inventory/product-reorder/{product_id}",
            json={"reorder_level": 12, "minimum_order_quantity": 4},
        )
        assert patch_res.status_code == 200
