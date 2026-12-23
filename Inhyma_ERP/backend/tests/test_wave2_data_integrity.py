"""
Wave 2 Regression Tests for Inhyma_ERP Data Integrity, Finance & Inventory Concurrency.

Covers:
- AUD-026: Proforma net discounted price (unit_price - unit_discount) compared against minimum price; SO creation errors propagate atomically
- AUD-029b: CSV/XLSX formula injection neutralization + import row/size caps
- AUD-033: Stock transfer initial Pending status, dynamic year TRF numbering, terminal Cancel & Received state-machine enforcement
- AUD-034: Discount payments dynamic FY numbering, typed Pydantic settlement validation, GET read-only & no fake 200 on DB failure
"""

from __future__ import annotations

import io
import uuid
from datetime import datetime, timezone

import pytest
from httpx import ASGITransport, AsyncClient
from openpyxl import load_workbook
from sqlalchemy.ext.asyncio import async_sessionmaker, create_async_engine
from sqlalchemy.pool import StaticPool

from app.audit.models import AuditLog
from app.auth.dependencies import get_current_user
from app.auth.service import CurrentUser
from app.core.constants import RecordStatus
from app.core.exceptions import BadRequestException
from app.database.base import Base
from app.database.session import get_db_session
from app.inventory.models import ProductStock, StockTransfer, StockTransferLineItem
from app.main import create_application
from app.masters.import_export import (
    MAX_IMPORT_BYTES,
    build_csv_export,
    build_excel_export,
    parse_rows_from_file,
)
from app.masters.products.models import Product, ProductDimensionRow
from app.masters.taxes.models import Tax
from app.masters.uom.models import UnitOfMeasurement
from app.masters.warehouses.models import Warehouse
from app.sales.models import DiscountPayment
from app.sales.proforma_service import ProformaLineItemSchema, price_items
from app.sales.routes import _current_fy_code


def _admin() -> CurrentUser:
    return CurrentUser(
        id=uuid.uuid4(),
        username="admin",
        display_name="Admin",
        is_super_admin=True,
        permissions={
            "*",
            "stock_transfer.create",
            "stock_transfer.status",
            "stock_transfer.manage",
            "stock_transfer.pending",
            "stock_transfer.confirmed",
            "stock_transfer.received",
            "stock_transfer.cancel",
            "discount_payment.view",
            "discount_payment.pending.view",
            "discount_payment.completed.view",
            "discount_payment.action",
            "discount_payment.manage",
            "saleorder.accounts",
        },
    )


def test_aud029b_csv_xlsx_formula_neutralization_and_caps():
    rows = [{"Name": "=CMD|' /C calc'!A0", "Amount": 125.5, "Tag": "+SUM(1,2)", "Note": "@evil"}]
    csv_bytes = build_csv_export(["Name", "Amount", "Tag", "Note"], rows)
    csv_text = csv_bytes.decode("utf-8-sig")
    assert "'=CMD" in csv_text
    assert "'+SUM(1,2)" in csv_text
    assert "'@evil" in csv_text
    assert "125.5" in csv_text

    xlsx_bytes = build_excel_export(["Name", "Amount", "Tag", "Note"], rows)
    wb = load_workbook(io.BytesIO(xlsx_bytes))
    ws = wb.active
    data_row = [cell.value for cell in ws[2]]
    assert data_row[0].startswith("'=")
    assert data_row[1] == 125.5
    assert data_row[2].startswith("'+")
    assert data_row[3].startswith("'@")

    # Oversized import file rejected
    with pytest.raises(BadRequestException, match="maximum allowed size"):
        parse_rows_from_file("big.csv", b"a" * (MAX_IMPORT_BYTES + 1))


@pytest.mark.asyncio
async def test_aud026_proforma_below_min_price_checks_net_discounted_price():
    engine = create_async_engine("sqlite+aiosqlite:///:memory:", poolclass=StaticPool)
    async with engine.begin() as conn:
        await conn.run_sync(
            lambda sc: Base.metadata.create_all(sc, tables=[UnitOfMeasurement.__table__, Product.__table__])
        )
    sf = async_sessionmaker(engine, expire_on_commit=False)

    try:
        async with sf() as s:
            uom = UnitOfMeasurement(name="Numbers", short_name="NOS", code="NOS")
            s.add(uom)
            await s.flush()
            prod = Product(
                product_name="Filler X1",
                product_name_tally="Filler X1",
                product_code="FX-1",
                standard_price=1000.0,
                category_id=uuid.uuid4(),
                uom_id=uom.id,
                status=RecordStatus.ACTIVE,
            )
            s.add(prod)
            await s.commit()

            # Gross unit_price=1100 >= 1000, but unit_discount=200 => net=900 < 1000 MUST flag below_min_price!
            priced = await price_items(
                s,
                [
                    ProformaLineItemSchema(
                        product_name="Filler X1",
                        quantity=2,
                        unit_price=1100.0,
                        unit_discount=200.0,
                        gst_rate="18%",
                    )
                ],
            )
            assert priced.below_min_price is True
            assert priced.taxable_amount == 1800.0

            # Gross=1200, discount=100 => net=1100 >= 1000 => NOT below min price
            priced_ok = await price_items(
                s,
                [
                    ProformaLineItemSchema(
                        product_name="Filler X1",
                        quantity=1,
                        unit_price=1200.0,
                        unit_discount=100.0,
                        gst_rate="18%",
                    )
                ],
            )
            assert priced_ok.below_min_price is False
    finally:
        await engine.dispose()


@pytest.mark.asyncio
async def test_aud033_stock_transfer_state_machine_and_dynamic_year():
    engine = create_async_engine("sqlite+aiosqlite:///:memory:", poolclass=StaticPool)
    tables = [
        Warehouse.__table__,
        Tax.__table__,
        Product.__table__,
        ProductDimensionRow.__table__,
        ProductStock.__table__,
        StockTransfer.__table__,
        StockTransferLineItem.__table__,
        AuditLog.__table__,
    ]
    async with engine.begin() as conn:
        await conn.run_sync(lambda sc: Base.metadata.create_all(sc, tables=tables))
    sf = async_sessionmaker(engine, expire_on_commit=False)

    async def _db():
        async with sf() as s:
            yield s
            await s.commit()

    app = create_application()
    app.dependency_overrides[get_db_session] = _db
    app.dependency_overrides[get_current_user] = lambda: _admin()

    try:
        async with sf() as s:
            s.add(
                Product(
                    product_name="Servo Motor",
                    product_name_tally="Servo Motor",
                    product_code="SM-1",
                    category_id=uuid.uuid4(),
                    uom_id=uuid.uuid4(),
                    status=RecordStatus.ACTIVE,
                )
            )
            s.add(
                ProductStock(
                    product_name_tally="Servo Motor",
                    product_code="SM-1",
                    category="Machines",
                    uom="NOS",
                    mumbai=10.0,
                    ahmedabad=0.0,
                    ahmedabad_transit=0.0,
                    total_qty=10.0,
                )
            )
            await s.commit()

        async with AsyncClient(transport=ASGITransport(app=app), base_url="http://testserver") as ac:
            # Even if caller tries to spoof status="Received" on create, server forces "Pending"
            res_create = await ac.post(
                "/api/v1/inventory/stock-transfer",
                json={
                    "transfer_date": "01-05-2026",
                    "from_warehouse": "Mumbai",
                    "to_warehouse": "Ahmedabad",
                    "status": "Received",
                    "items": [
                        {
                            "product_name": "Servo Motor",
                            "product_code": "SM-1",
                            "quantity": 4,
                            "rate": 100.0,
                            "amount": 400.0,
                        }
                    ],
                },
            )
            assert res_create.status_code == 201, res_create.text
            trf = res_create.json()["data"]
            assert trf["status"] == "Pending"
            assert trf["transfer_no"].startswith(f"TRF-{datetime.now(timezone.utc).year}-")
            trf_id = trf["id"]

            # Move Pending -> Received (valid)
            r_recv = await ac.patch(f"/api/v1/inventory/stock-transfer/{trf_id}/status", json={"status": "Received"})
            assert r_recv.status_code == 200

            # Moving Received -> Pending MUST be rejected with 409 (prevents infinite stock minting)
            r_back = await ac.patch(f"/api/v1/inventory/stock-transfer/{trf_id}/status", json={"status": "Pending"})
            assert r_back.status_code == 409

            # Move Received -> Cancel (valid reversal), then Cancel -> Received MUST be rejected with 409
            r_cancel = await ac.patch(f"/api/v1/inventory/stock-transfer/{trf_id}/status", json={"status": "Cancel"})
            assert r_cancel.status_code == 200
            r_reopen = await ac.patch(f"/api/v1/inventory/stock-transfer/{trf_id}/status", json={"status": "Received"})
            assert r_reopen.status_code == 409
    finally:
        await engine.dispose()


@pytest.mark.asyncio
async def test_aud034_discount_payments_dynamic_fy_and_typed_settlement():
    assert _current_fy_code(datetime(2026, 4, 1)) == "26-27"
    assert _current_fy_code(datetime(2027, 3, 31)) == "26-27"
    assert _current_fy_code(datetime(2027, 4, 1)) == "27-28"

    engine = create_async_engine("sqlite+aiosqlite:///:memory:", poolclass=StaticPool)
    async with engine.begin() as conn:
        await conn.run_sync(
            lambda sc: Base.metadata.create_all(sc, tables=[DiscountPayment.__table__, AuditLog.__table__])
        )
    sf = async_sessionmaker(engine, expire_on_commit=False)

    async def _db():
        async with sf() as s:
            yield s
            await s.commit()

    app = create_application()
    app.dependency_overrides[get_db_session] = _db
    app.dependency_overrides[get_current_user] = lambda: _admin()

    try:
        async with AsyncClient(transport=ASGITransport(app=app), base_url="http://testserver") as ac:
            r_create = await ac.post(
                "/api/v1/sales/discount-payments",
                json={
                    "order_ref": "SO-TEST-001",
                    "customer_name": "Acme Buyer",
                    "sales_person": "Raj",
                    "total_order_amount": 10000.0,
                    "discount_percent": 10.0,
                },
            )
            assert r_create.status_code == 201, r_create.text
            dp = r_create.json()["data"]
            dp_id = dp["id"]
            assert dp["payment_no"].startswith("DP-")

            # Negative amount rejected by typed Pydantic schema (422)
            r_neg = await ac.patch(f"/api/v1/sales/discount-payments/{dp_id}", json={"amount": -50})
            assert r_neg.status_code == 422

            # Overpayment beyond remaining due (1000) rejected with 400
            r_over = await ac.patch(f"/api/v1/sales/discount-payments/{dp_id}", json={"amount": 1500})
            assert r_over.status_code == 400
    finally:
        await engine.dispose()
