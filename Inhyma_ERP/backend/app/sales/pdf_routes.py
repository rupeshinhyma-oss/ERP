"""
Download endpoints for server-generated PDFs (see app/sales/pdf_documents.py).

* GET /sales/orders/{id}/pdf?copy=customer|warehouse
* GET /sales/orders/{id}/gatepass/pdf
* GET /proforma-invoice/{proforma_id}/pdf

Visibility is exactly the detail endpoint's (same permission dependency, same warehouse / stage scoping); on top of
that the download permissions the web uses are required (saleorder.download, saleorder.warehouse for the warehouse copy
and gate pass, proforma.download), administrators always pass.
"""

from __future__ import annotations

import re
import uuid

from fastapi import APIRouter, Depends, Query
from fastapi.responses import Response
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.auth.service import CurrentUser
from app.core.exceptions import BadRequestException, ForbiddenException, NotFoundException
from app.database.session import get_db_session
from app.masters.banks.models import Bank
from app.organizations.dependencies import get_organization_service
from app.organizations.service import OrganizationService
from app.sales.pdf_documents import gate_pass_pdf, proforma_invoice_pdf, sales_order_pdf
from app.sales.process_routes import _REQUIRE_SALEORDER_GET, get_sale_service
from app.sales.routes import _REQUIRE_PROFORMA_GET, _is_proforma_privileged, _resolve_proforma, _serialize_proforma
from app.sales.schemas import SaleOrderDetailResponse
from app.sales.service import SaleService

router = APIRouter(tags=["Sales - PDF documents"])


def _is_admin(user: CurrentUser) -> bool:
    perms = set(user.permissions or ())
    return bool(getattr(user, "is_super_admin", False) or getattr(user, "is_admin", False) or "*" in perms)


def can_download(user: CurrentUser, kind: str) -> bool:
    """Download rules mirrored from the web (canDownload / route guards)."""
    perms = set(user.permissions or ())
    if _is_admin(user):
        return True
    if kind == "so_customer":
        return bool({"saleorder.manage", "saleorder.download"} & perms)
    if kind in ("so_warehouse", "gatepass"):
        return bool({"saleorder.manage", "saleorder.download", "saleorder.warehouse"} & perms)
    if kind == "proforma":
        return bool({"proforma.manage", "proforma.download"} & perms)
    return False


def _pdf(content: bytes, filename: str) -> Response:
    safe = re.sub(r"[^A-Za-z0-9._-]+", "_", filename)
    return Response(content=content, media_type="application/pdf", headers={"Content-Disposition": f'inline; filename="{safe}"'})


async def _org(organization_service: OrganizationService) -> dict:
    try:
        o = await organization_service.get_or_raise()
    except Exception:  # noqa: BLE001 -- a document must still print without branding
        return {}
    return {k: getattr(o, k, None) for k in ("company_name", "legal_name", "gst_number", "phone", "email", "address", "website")}


async def _bank(db: AsyncSession, warehouse: str | None) -> dict | None:
    """Same choice as the web: the active bank whose branch mentions the warehouse, else the first active bank."""
    try:
        rows = (await db.execute(select(Bank).where(Bank.deleted_at.is_(None)))).scalars().all()
    except Exception:  # noqa: BLE001
        return None
    def _status(b: Bank) -> str:
        st = getattr(b, "status", "active")
        return str(getattr(st, "value", st) or "active").lower()

    active = [b for b in rows if _status(b) == "active"]
    if not active:
        return None
    wh = (warehouse or "").strip().lower()
    chosen = next((b for b in active if wh and wh in (b.branch or "").lower()), active[0])
    return {k: getattr(chosen, k, None) for k in ("bank_name", "account_number", "account_holder_name", "ifsc_code", "branch")}


async def _visible_order(service: SaleService, order_id: uuid.UUID, user: CurrentUser) -> dict:
    order = await service.repo.get_by_id(order_id)
    if not order:
        raise NotFoundException(f"Sale order {order_id} not found.")
    visibility = await service.visible_filters(user)
    if visibility:
        wh_list = visibility.get("warehouses")
        excl = visibility.get("exclude_statuses") or []
        if (wh_list is not None and order.warehouse not in wh_list) or order.status in excl:
            raise NotFoundException(f"Sale order {order_id} not found.")
    return SaleOrderDetailResponse.model_validate(order).model_dump(mode="json")


@router.get("/sales/orders/{id}/pdf", summary="Sales Order PDF (customer or warehouse copy)")
async def sale_order_pdf(
    id: uuid.UUID,
    copy: str = Query("customer", pattern="^(customer|warehouse)$"),
    service: SaleService = Depends(get_sale_service),
    db: AsyncSession = Depends(get_db_session),
    organization_service: OrganizationService = Depends(get_organization_service),
    current_user: CurrentUser = _REQUIRE_SALEORDER_GET,
) -> Response:
    warehouse = copy == "warehouse"
    if not can_download(current_user, "so_warehouse" if warehouse else "so_customer"):
        raise ForbiddenException("Downloading this sales order requires the 'saleorder.download' permission.")
    order = await _visible_order(service, id, current_user)
    content = sales_order_pdf(order, await _org(organization_service), None if warehouse else await _bank(db, order.get("warehouse")), warehouse_copy=warehouse)
    return _pdf(content, f"{'Warehouse_' if warehouse else ''}Sale_No_{order.get('order_no') or id}.pdf")


@router.get("/sales/orders/{id}/gatepass/pdf", summary="Outward Gate Pass PDF")
async def sale_order_gatepass_pdf(
    id: uuid.UUID,
    service: SaleService = Depends(get_sale_service),
    organization_service: OrganizationService = Depends(get_organization_service),
    current_user: CurrentUser = _REQUIRE_SALEORDER_GET,
) -> Response:
    if not can_download(current_user, "gatepass"):
        raise ForbiddenException("Downloading the gate pass requires the 'saleorder.warehouse' or 'saleorder.download' permission.")
    order = await _visible_order(service, id, current_user)
    if not order.get("gatepass_no"):
        raise BadRequestException("This order has no gate pass yet.")
    return _pdf(gate_pass_pdf(order, await _org(organization_service)), f"Gatepass_{order.get('gatepass_no')}.pdf")


@router.get("/proforma-invoice/{proforma_id}/pdf", summary="Proforma Invoice PDF")
async def proforma_pdf(
    proforma_id: str,
    db: AsyncSession = Depends(get_db_session),
    organization_service: OrganizationService = Depends(get_organization_service),
    current_user: CurrentUser = _REQUIRE_PROFORMA_GET,
) -> Response:
    if not (_is_proforma_privileged(current_user) or can_download(current_user, "proforma")):
        raise ForbiddenException("Downloading a proforma invoice requires the 'proforma.download' permission.")
    record = await _resolve_proforma(db, proforma_id)
    pi = _serialize_proforma(record)
    content = proforma_invoice_pdf(pi, await _org(organization_service), await _bank(db, pi.get("warehouse")))
    return _pdf(content, f"PI_{pi.get('proforma_no') or proforma_id}.pdf")
