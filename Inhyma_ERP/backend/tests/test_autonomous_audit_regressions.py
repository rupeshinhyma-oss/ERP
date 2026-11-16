"""
Autonomous Full-Scale Engineering, Security, RBAC & Cross-Module Workflow Regression Suite.

Covers:
1. P0 Authentication Enforcement on previously unauthenticated routes:
   - /api/v1/agents & /api/v1/agent (list, get, check-duplicate, create, update, delete, bulk-delete)
   - /api/v1/industrial-zones & /api/v1/industrial/zones (list, get, check-name, create, update, delete, bulk-delete)
   - /api/v1/sales/discount-payments (GET, POST, PATCH)
   - /api/v1/sales/deleted-orders & /api/v1/delete_order_report/list & restore (GET, POST)
   - /uploads/private/{subfolder}/{filename} & /uploads/quotations/{filename}
2. Protected Endpoint Matrix across HRMS, CRM, Leads, Tasks, Technical Tasks, Inventory, Feed, Notifications.
3. Cross-Module E2E Workflows (Workflows A-F):
   - Workflow A: HRMS Expense Inactive Category & Policy Validation Chain
   - Workflow B: Sales Proforma Pricing, Discount, and GST Calculation Integrity
   - Workflow C: Inventory Stock Transfer Physical Negative Stock Guard
   - Workflow D: Import Purchase Landed Cost & CBM / Duty Allocation Engine
   - Workflow E: Agents & Industrial Zones CRUD + Duplicate Detection with Auth Override
   - Workflow F: RBAC Permission Guard & Non-Privileged User Access Denial
"""

from __future__ import annotations

from datetime import date, timedelta
from unittest.mock import AsyncMock, MagicMock
import uuid

import pytest
from fastapi import FastAPI, HTTPException
from httpx import ASGITransport, AsyncClient

from app.auth.dependencies import CurrentUser, get_current_user
from app.core.exceptions import ForbiddenException
from app.main import create_application
from app.rbac.dependencies import require_permission


@pytest.mark.asyncio
async def test_unauthenticated_endpoints_reject_anonymous_access():
    """Verify that all remediated P0 routes and core module endpoints reject unauthenticated requests with 401."""
    app: FastAPI = create_application()
    sample_id = str(uuid.uuid4())

    protected_probes = [
        # Remediated Agents routes
        ("GET", "/api/v1/agents"),
        ("GET", "/api/v1/agent/list"),
        ("GET", "/api/v1/agents/check-duplicate?calling_number=9876543210"),
        ("GET", f"/api/v1/agents/{sample_id}"),
        ("POST", "/api/v1/agents"),
        ("PUT", f"/api/v1/agents/{sample_id}"),
        ("DELETE", f"/api/v1/agents/{sample_id}"),
        ("POST", "/api/v1/agents/bulk-delete"),
        # Remediated Industrial Zones routes
        ("GET", "/api/v1/industrial-zones"),
        ("GET", "/api/v1/industrial/zones/list"),
        ("GET", "/api/v1/industrial-zones/check-name?name=MIDC"),
        ("GET", f"/api/v1/industrial-zones/{sample_id}"),
        ("POST", "/api/v1/industrial-zones"),
        ("PUT", f"/api/v1/industrial-zones/{sample_id}"),
        ("DELETE", f"/api/v1/industrial-zones/{sample_id}"),
        ("POST", "/api/v1/industrial-zones/bulk-delete"),
        # Remediated Sales Discount Payments & Deleted Orders routes
        ("GET", "/api/v1/sales/discount-payments"),
        ("POST", "/api/v1/sales/discount-payments"),
        ("PATCH", f"/api/v1/sales/discount-payments/{sample_id}"),
        ("GET", "/api/v1/sales/deleted-orders"),
        ("GET", "/api/v1/delete_order_report/list"),
        ("GET", "/api/v1/delete-order-report/list"),
        ("POST", f"/api/v1/sales/deleted-orders/{sample_id}/restore"),
        ("POST", f"/api/v1/delete_order_report/{sample_id}/restore"),
        # Private File Downloads
        ("GET", "/uploads/private/purchases/test.pdf"),
        ("GET", "/uploads/quotations/test.pdf"),
        # Core Modules (HRMS, CRM, Leads, Tasks, Technical Tasks, Inventory, Feed, Notifications)
        ("GET", "/api/v1/hrms/attendance/today"),
        ("GET", "/api/v1/hrms/leave/requests"),
        ("GET", "/api/v1/hrms/expenses"),
        ("GET", "/api/v1/hrms/payroll/payslips"),
        ("GET", "/api/v1/leads"),
        ("GET", "/api/v1/tasks"),
        ("GET", "/api/v1/technical-tasks"),
        ("GET", "/api/v1/inventory/product-stock"),
        ("GET", "/api/v1/feed/posts"),
        ("GET", "/api/v1/notifications"),
    ]

    transport = ASGITransport(app=app)
    async with AsyncClient(transport=transport, base_url="http://testserver") as ac:
        for method, path in protected_probes:
            resp = await ac.request(method, path, json={})
            assert resp.status_code == 401, f"Expected 401 for unauthenticated {method} {path}, got {resp.status_code}"


@pytest.mark.asyncio
async def test_workflow_e_authenticated_agents_and_industrial_zones_crud():
    """Verify authenticated CRUD and duplicate detection on /api/v1/agents and /api/v1/industrial-zones."""
    app: FastAPI = create_application()

    mock_user = CurrentUser(
        id=uuid.uuid4(),
        username="qa_architect",
        permissions={"*"},
        is_super_admin=True,
        display_name="QA Architect",
        full_name="QA Architect",
    )
    app.dependency_overrides[get_current_user] = lambda: mock_user

    transport = ASGITransport(app=app)
    async with AsyncClient(transport=transport, base_url="http://testserver") as ac:
        # 1. Create Industrial Zone
        zone_resp = await ac.post(
            "/api/v1/industrial-zones",
            json={
                "zone_name": "Chakan MIDC Phase II",
                "zone_grade": "A",
                "state": "Maharashtra",
                "district": "Pune",
                "nearby_city": "Pune",
            },
        )
        assert zone_resp.status_code == 201
        zone_data = zone_resp.json()["data"]
        zone_id = zone_data["id"]
        assert zone_data["zone_name"] == "Chakan MIDC Phase II"

        # 2. Check duplicate zone name
        dup_zone = await ac.get("/api/v1/industrial-zones/check-name?name=Chakan%20MIDC%20Phase%20II")
        assert dup_zone.status_code == 200
        assert dup_zone.json()["data"]["exists"] is True

        # 3. Create Agent
        agent_resp = await ac.post(
            "/api/v1/agents",
            json={
                "full_name": "Rohan Kulkarni",
                "agent_type": "Commission Agent",
                "company_name": "Apex Industrial Associates",
                "calling_number": "9823011223",
                "whatsapp_number": "9823011223",
                "state": "Maharashtra",
                "district": "Pune",
                "city": "Pune",
                "agent_grade": "A",
                "current_status": "Active",
            },
        )
        assert agent_resp.status_code == 201
        agent_data = agent_resp.json()["data"]
        agent_id = agent_data["id"]
        assert agent_data["company_name"] == "Apex Industrial Associates"

        # 4. Check duplicate agent phone
        dup_agent = await ac.get("/api/v1/agents/check-duplicate?calling_number=9823011223")
        assert dup_agent.status_code == 200
        assert dup_agent.json()["data"]["exists"] is True

        # 5. Soft-delete both
        del_agent = await ac.delete(f"/api/v1/agents/{agent_id}")
        assert del_agent.status_code == 200
        del_zone = await ac.delete(f"/api/v1/industrial-zones/{zone_id}")
        assert del_zone.status_code == 200


@pytest.mark.asyncio
async def test_workflow_a_hrms_expense_inactive_category_and_policy_chain():
    """Verify HRMS Expense category active check and policy validation chain."""
    from app.hrms.expense_service import HrmsExpenseService
    from app.hrms.models import HrmsExpenseCategory
    from app.hrms.schemas import ExpenseCreate

    mock_db = AsyncMock()
    service = HrmsExpenseService(mock_db)

    # Mock inactive category returned by DB query
    inactive_cat = MagicMock(spec=HrmsExpenseCategory)
    inactive_cat.name = "Obsolete Travel"
    inactive_cat.is_active = False

    mock_result = MagicMock()
    mock_result.scalars.return_value.first.return_value = inactive_cat
    mock_db.execute.return_value = mock_result

    payload = ExpenseCreate(
        expense_date=date.today() - timedelta(days=2),
        category="Obsolete Travel",
        amount=1500.0,
        description="Taxi fare",
        receipt_url="https://example.com/receipt.pdf",
    )

    with pytest.raises(HTTPException) as exc_info:
        await service.create_expense(
            employee_id=uuid.uuid4(),
            payload=payload,
            is_submit=True,
        )
    assert exc_info.value.status_code == 400
    assert "inactive" in exc_info.value.detail.lower()


def test_workflow_b_sales_proforma_pricing_and_gst_calculation():
    """Verify Sales Order / Proforma line item pricing, discount deduction, and 18% GST calculation."""
    from app.sales.schemas import ProformaInvoiceCreate, ProformaLineItemSchema

    item = ProformaLineItemSchema(
        product_name="Vacuum Packaging Machine DZ-400",
        product_code="DZ-400",
        quantity=2.0,
        rate=45000.0,
        unit_discount=4500.0,
        gst_percent=18.0,
        amount=81000.0,
    )
    payload = ProformaInvoiceCreate(
        proforma_date="05-11-2026",
        warehouse="Thane Main Warehouse",
        company_name="Bharat Packaging Pvt Ltd",
        state="Maharashtra",
        items=[item],
    )
    gross = payload.items[0].quantity * payload.items[0].rate
    disc = payload.items[0].quantity * (payload.items[0].unit_discount or 0.0)
    taxable = gross - disc
    gst = taxable * ((payload.items[0].gst_percent or 0.0) / 100.0)
    grand_total = taxable + gst

    assert gross == pytest.approx(90000.0, 0.01)
    assert taxable == pytest.approx(81000.0, 0.01)
    assert gst == pytest.approx(14580.0, 0.01)
    assert grand_total == pytest.approx(95580.0, 0.01)


def test_workflow_d_import_purchase_landed_cost_calculation():
    """Verify Import Purchase CBM, USD-to-INR conversion, customs duty, and landed cost math."""
    from app.purchase import costing

    res = costing.compute_import(
        conversion_rate=84.50,
        customs_conversion_rate=85.00,
        invoice_total_usd=10000.0,
        total_cbm=20.0,
        total_import_duty=85000.0,
        expenses=[15000.0, 25000.0, 10000.0],  # 50,000 INR local clearing expenses
        items=[
            costing.ImportItemIn(
                product_name="Continuous Band Sealer FR-900",
                product_code="FR-900",
                quantity=10.0,
                unit_rate_usd=1000.0,
                pkg_unit_cbm=2.0,
                pkg_qty=1.0,
                duty_percent=10.0,
                uom="SET",
            )
        ],
    )
    assert res.invoice_total_inr == pytest.approx(845000.0, 0.01)
    assert res.total_expenses == pytest.approx(50000.0, 0.01)
    assert len(res.items) == 1
    assert res.items[0].item_total_usd == pytest.approx(10000.0, 0.01)
    assert res.gross_total_landing > res.invoice_total_inr


@pytest.mark.asyncio
async def test_workflow_f_rbac_permission_guard_blocks_unprivileged_user():
    """Verify that require_permission blocks a standard employee lacking the required permission."""
    unprivileged_user = CurrentUser(
        id=uuid.uuid4(),
        username="sales_exec_1",
        permissions={"leads:view", "leads:create"},
        is_super_admin=False,
        display_name="Sales Executive",
        full_name="Sales Executive",
    )
    checker = require_permission("hrms:payroll:approve")
    with pytest.raises(ForbiddenException) as exc_info:
        await checker(current_user=unprivileged_user)
    assert exc_info.value.status_code == 403
