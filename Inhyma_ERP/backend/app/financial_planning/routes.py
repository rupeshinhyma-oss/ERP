"""API routes for the Financial Planning Report module."""

from __future__ import annotations

from typing import Any

from fastapi import APIRouter, Depends, File, Request, UploadFile
from sqlalchemy.ext.asyncio import AsyncSession

from app.auth.service import CurrentUser
from app.common.storage import save_uploaded_file
from app.core.responses import build_success_response
from app.database.session import get_db_session
from app.financial_planning.schemas import (
    FinancialPlanningAttachmentUpdate,
    FinancialPlanningPaymentRecord,
    FinancialPlanningTermsUpdate,
)
from app.financial_planning.service import FinancialPlanningService
from app.rbac.dependencies import require_any_permission

router = APIRouter(prefix="/financial-planning", tags=["Reports - Financial Planning"])

_LEGACY_READ_PERMS = (
    "report.view",
    "purchase.view",
    "importpurchase.view",
    "importpurchase.manage",
    "localpurchase.view",
    "localpurchase.manage",
    "saleorder.view",
    "saleorder.accounts",
    "saleorder.approve",
    "saleorder.manage",
)

_VIEW_PERMS = (
    "financial_planning.view",
    "financial_planning.cleared.view",
    "financial_planning.manage",
    *_LEGACY_READ_PERMS,
)

_LEGACY_WRITE_PERMS = (
    "purchase.create",
    "purchase.update",
    "localpurchase.update",
    "localpurchase.manage",
    "importpurchase.update",
    "importpurchase.manage",
    "saleorder.accounts",
    "saleorder.update",
    "saleorder.approve",
)

_UPLOAD_PERMS = (
    "financial_planning.update_terms",
    "financial_planning.record_payment",
    "financial_planning.attach_invoice",
    "financial_planning.manage",
    *_LEGACY_WRITE_PERMS,
)
_TERMS_PERMS = ("financial_planning.update_terms", "financial_planning.manage", *_LEGACY_WRITE_PERMS)
_PAYMENT_PERMS = ("financial_planning.record_payment", "financial_planning.manage", *_LEGACY_WRITE_PERMS)
_ATTACH_PERMS = ("financial_planning.attach_invoice", "financial_planning.manage", *_LEGACY_WRITE_PERMS)


def _rid(request: Request) -> str:
    return getattr(request.state, "request_id", "-")


def _actor_name(user: CurrentUser) -> str:
    return (
        getattr(user, "full_name", None)
        or getattr(user, "username", None)
        or getattr(user, "email", None)
        or "Finance User"
    )


def get_financial_planning_service(
    session: AsyncSession = Depends(get_db_session),
) -> FinancialPlanningService:
    return FinancialPlanningService(session)


@router.get("", summary="List live Financial Planning Report entries across confirmed modules")
async def list_financial_planning_report(
    request: Request,
    service: FinancialPlanningService = Depends(get_financial_planning_service),
    current_user: CurrentUser = Depends(require_any_permission(*_VIEW_PERMS)),
) -> dict[str, Any]:
    data = await service.list_report()
    perms = set(current_user.permissions or ())
    is_admin_or_legacy = (
        getattr(current_user, "is_super_admin", False)
        or "*" in perms
        or "financial_planning.manage" in perms
        or any(p in perms for p in _LEGACY_READ_PERMS)
    )
    if not is_admin_or_legacy:
        can_pending = "financial_planning.view" in perms
        can_cleared = "financial_planning.cleared.view" in perms
        all_items = data.get("items", [])
        visible_items = [
            row
            for row in all_items
            if (row.get("status") == "Cleared" and can_cleared)
            or (row.get("status") != "Cleared" and can_pending)
        ]
        if len(visible_items) != len(all_items):
            data["items"] = visible_items
            inr_all = inr_paid = inr_bal = 0.0
            inr_cnt = 0
            usd_all = usd_paid = usd_bal = 0.0
            usd_cnt = 0
            pending_cnt = cleared_cnt = 0
            for row in visible_items:
                total = float(row.get("total_amount") or 0.0)
                paid = float(row.get("paid_amount") or 0.0)
                bal = float(row.get("balance_amount") or 0.0)
                if str(row.get("currency") or "").upper() == "USD":
                    usd_all += total
                    usd_paid += paid
                    usd_bal += bal
                    usd_cnt += 1
                else:
                    inr_all += total
                    inr_paid += paid
                    inr_bal += bal
                    inr_cnt += 1
                if row.get("status") == "Cleared":
                    cleared_cnt += 1
                else:
                    pending_cnt += 1
            data["kpis"] = {
                "inr_all": round(inr_all, 2),
                "inr_paid": round(inr_paid, 2),
                "inr_balance": round(inr_bal, 2),
                "inr_count": inr_cnt,
                "usd_all": round(usd_all, 2),
                "usd_paid": round(usd_paid, 2),
                "usd_balance": round(usd_bal, 2),
                "usd_count": usd_cnt,
                "pending_count": pending_cnt,
                "cleared_count": cleared_cnt,
            }
    return build_success_response(data=data, request_id=_rid(request))


@router.post("/upload", summary="Upload an invoice or payment attachment for Financial Planning")
async def upload_financial_planning_file(
    request: Request,
    file: UploadFile = File(...),
    _current_user: CurrentUser = Depends(require_any_permission(*_UPLOAD_PERMS)),
) -> dict[str, Any]:
    content = await file.read()
    original_name = file.filename or "attachment.pdf"
    file_url, stored_name = await save_uploaded_file(
        content=content,
        original_filename=original_name,
        bucket="financial-planning",
        local_subfolder="financial_planning",
        content_type=file.content_type,
    )
    return build_success_response(
        data={
            "file_url": file_url,
            "file_name": file.filename or stored_name,
        },
        message="Attachment uploaded.",
        request_id=_rid(request),
    )


@router.patch(
    "/entries/{entry_key}/terms",
    summary="Update Payment Terms, Due Date, and Remarks on a Financial Planning entry",
)
async def update_entry_terms(
    entry_key: str,
    payload: FinancialPlanningTermsUpdate,
    request: Request,
    service: FinancialPlanningService = Depends(get_financial_planning_service),
    current_user: CurrentUser = Depends(require_any_permission(*_TERMS_PERMS)),
) -> dict[str, Any]:
    record = await service.update_terms(entry_key, payload, actor_name=_actor_name(current_user))
    return build_success_response(
        data=record,
        message="Payment terms updated.",
        request_id=_rid(request),
    )


@router.post(
    "/entries/{entry_key}/record-payment",
    summary="Record a partial or full payment against a Financial Planning entry",
)
async def record_entry_payment(
    entry_key: str,
    payload: FinancialPlanningPaymentRecord,
    request: Request,
    service: FinancialPlanningService = Depends(get_financial_planning_service),
    current_user: CurrentUser = Depends(require_any_permission(*_PAYMENT_PERMS)),
) -> dict[str, Any]:
    record = await service.record_payment(entry_key, payload, actor_name=_actor_name(current_user))
    return build_success_response(
        data=record,
        message="Payment recorded.",
        request_id=_rid(request),
    )


@router.patch(
    "/entries/{entry_key}/attachment",
    summary="Attach an invoice or payment voucher URL to a Financial Planning entry",
)
async def update_entry_attachment(
    entry_key: str,
    payload: FinancialPlanningAttachmentUpdate,
    request: Request,
    service: FinancialPlanningService = Depends(get_financial_planning_service),
    current_user: CurrentUser = Depends(require_any_permission(*_ATTACH_PERMS)),
) -> dict[str, Any]:
    record = await service.update_attachment(entry_key, payload, actor_name=_actor_name(current_user))
    return build_success_response(
        data=record,
        message="Attachment saved.",
        request_id=_rid(request),
    )

