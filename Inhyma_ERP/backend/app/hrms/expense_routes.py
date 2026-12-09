"""
HRMS Expense Management Endpoints.

Mounts under ``/api/v1/hrms/expenses``:
- List & search expense claims (My Expenses vs Approvals)
- Summary statistics (GET /hrms/expenses/summary)
- Create expense claim (Save Draft or Direct Submit)
- Upload receipt attachment (POST /hrms/expenses/upload-receipt)
- Get expense claim by ID
- Update draft expense (PUT /hrms/expenses/{id})
- Delete / Cancel draft expense (DELETE /hrms/expenses/{id})
- Submit draft expense (POST /hrms/expenses/{id}/submit)
- Approve expense claim (POST /hrms/expenses/{id}/approve)
- Reject expense claim (POST /hrms/expenses/{id}/reject)
- Mark reimbursed (POST /hrms/expenses/{id}/reimburse)
"""

from __future__ import annotations

from datetime import date
import time
from typing import List, Optional
from urllib.parse import unquote, urlparse
import uuid

from fastapi import APIRouter, Depends, File, HTTPException, Query, Request, Response, UploadFile, status
from sqlalchemy.ext.asyncio import AsyncSession

from app.auth.dependencies import get_auth_service
from app.auth.service import AuthService
from app.common.storage import (
    create_receipt_signature,
    guess_content_type,
    read_private_file_bytes,
    sanitize_filename,
    save_uploaded_file,
    validate_receipt_upload,
    verify_receipt_signature,
)
from app.core.responses import build_success_response
from app.database.session import get_db_session
from app.hrms.expense_service import HrmsExpenseService
from app.hrms.models import HrmsExpense
from app.hrms.rbac import (
    HrmsUserContext,
    get_hrms_user_context,
    verify_approval_authorization,
)
from app.hrms.schemas import (
    ExpenseCreate,
    ExpenseRead,
    ExpenseRejectPayload,
    ExpenseReimbursePayload,
    ExpenseSummaryRead,
    ExpenseUpdate,
)

router = APIRouter(prefix="/hrms/expenses", tags=["HRMS - Expenses"])


def get_expense_service(db: AsyncSession = Depends(get_db_session)) -> HrmsExpenseService:
    return HrmsExpenseService(db)


# ===========================================================================
# 1. Summary Statistics
# ===========================================================================

@router.get("/summary", summary="Get expense summary metrics")
async def get_expense_summary(
    view_mode: str = Query(default="my", description="'my' for employee self-service, 'approvals' for organization"),
    service: HrmsExpenseService = Depends(get_expense_service),
    ctx: HrmsUserContext = Depends(get_hrms_user_context),
):
    ctx.require_module_access("expenses")
    is_approver = ctx.can_approve_module("expenses")
    has_org_scope = ctx.has_org_approval_scope("expenses")
    allowed_ids = None if has_org_scope else ctx.managed_employee_ids

    summary = await service.get_summary(
        current_user_id=ctx.user_id,
        is_admin=has_org_scope,
        view_mode=view_mode,
        is_approver=is_approver,
        allowed_employee_ids=allowed_ids,
    )
    return build_success_response(
        data=summary.model_dump(mode="json"),
        message="Expense summary retrieved successfully.",
    )


# ===========================================================================
# 2. Receipt Attachment Upload
# ===========================================================================

@router.post("/upload-receipt", summary="Upload receipt file attachment")
async def upload_expense_receipt(
    file: UploadFile = File(...),
    ctx: HrmsUserContext = Depends(get_hrms_user_context),
):
    ctx.require_module_access("expenses")
    ctx.require_write_access("expenses", action="create")
    content = await file.read()
    orig_name = file.filename or "receipt.pdf"
    verified_mime = validate_receipt_upload(
        filename=orig_name,
        content=content,
        declared_content_type=file.content_type,
    )
    private_ref, stored_name = await save_uploaded_file(
        content=content,
        original_filename=orig_name,
        bucket="expense-receipts",
        local_subfolder="expenses",
        content_type=verified_mime,
    )
    return build_success_response(
        data={
            "file_url": private_ref,
            "file_name": orig_name or stored_name,
            "file_size": len(content),
            "file_type": verified_mime,
        },
        message="Receipt uploaded successfully.",
    )


# ===========================================================================
# 3. List Expenses
# ===========================================================================

@router.get("", summary="List expenses with filtering and scoping")
async def list_expenses(
    view_mode: str = Query(default="my", description="'my' or 'approvals'"),
    search: Optional[str] = Query(default=None),
    status: Optional[str] = Query(default=None),
    category: Optional[str] = Query(default=None),
    start_date: Optional[date] = Query(default=None),
    end_date: Optional[date] = Query(default=None),
    skip: int = Query(default=0, ge=0),
    limit: int = Query(default=100, ge=1, le=500),
    service: HrmsExpenseService = Depends(get_expense_service),
    ctx: HrmsUserContext = Depends(get_hrms_user_context),
):
    ctx.require_module_access("expenses")
    is_approver = ctx.can_approve_module("expenses")
    has_org_scope = ctx.has_org_approval_scope("expenses")
    allowed_ids = None if has_org_scope else ctx.managed_employee_ids

    expenses = await service.list_expenses(
        current_user_id=ctx.user_id,
        is_admin=has_org_scope,
        view_mode=view_mode,
        search=search,
        status_filter=status,
        category=category,
        start_date=start_date,
        end_date=end_date,
        skip=skip,
        limit=limit,
        is_approver=is_approver,
        allowed_employee_ids=allowed_ids,
    )
    data = [service.to_read_dto(e).model_dump(mode="json") for e in expenses]
    return build_success_response(
        data=data,
        message="Expenses retrieved successfully.",
    )


# ===========================================================================
# 4. Create Expense
# ===========================================================================

@router.post("", status_code=status.HTTP_201_CREATED, summary="Create expense claim")
async def create_expense(
    payload: ExpenseCreate,
    submit: bool = Query(default=False, description="Set True to directly submit as PENDING"),
    service: HrmsExpenseService = Depends(get_expense_service),
    ctx: HrmsUserContext = Depends(get_hrms_user_context),
):
    ctx.require_module_access("expenses")
    ctx.require_write_access("expenses", action="create")
    ctx.require_location_access(getattr(payload, "location_id", None))
    # Backend strictly sets employee_id to the authenticated caller
    exp = await service.create_expense(employee_id=ctx.user_id, payload=payload, is_submit=submit)
    dto = service.to_read_dto(exp)
    return build_success_response(
        data=dto.model_dump(mode="json"),
        message="Expense claim created successfully.",
    )


# ===========================================================================
# 5. Get Expense by ID & Authorized Receipt Retrieval
# ===========================================================================

def _extract_stored_receipt_name(receipt_url: str) -> str:
    parsed = urlparse(receipt_url)
    path = unquote(parsed.path or receipt_url)
    return sanitize_filename(path.rsplit("/", 1)[-1])


@router.get("/{expense_id}/receipt-url", summary="Generate short-lived signed URL for an expense receipt")
async def get_expense_receipt_signed_url(
    expense_id: uuid.UUID,
    service: HrmsExpenseService = Depends(get_expense_service),
    ctx: HrmsUserContext = Depends(get_hrms_user_context),
):
    ctx.require_module_access("expenses")
    has_org_scope = ctx.is_admin or ctx.is_hr or ctx.has_org_approval_scope("expenses")
    allowed_ids = None if has_org_scope else ctx.managed_employee_ids
    exp = await service.get_expense(
        expense_id=expense_id,
        current_user_id=ctx.user_id,
        is_admin=has_org_scope,
        allowed_employee_ids=allowed_ids,
    )
    if not exp.receipt_url:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="No receipt attached to this expense claim.")

    expires_at = int(time.time()) + 300
    sig = create_receipt_signature(str(expense_id), expires_at)
    return build_success_response(
        data={
            "signed_url": f"/api/v1/hrms/expenses/{expense_id}/receipt?exp={expires_at}&sig={sig}",
            "expires_in_seconds": 300,
        },
        message="Signed receipt URL generated successfully.",
    )


@router.get("/{expense_id}/receipt", summary="Download confidential expense receipt (RBAC or short-lived signed URL)")
async def download_expense_receipt(
    expense_id: uuid.UUID,
    request: Request,
    exp: Optional[int] = Query(default=None),
    sig: Optional[str] = Query(default=None),
    service: HrmsExpenseService = Depends(get_expense_service),
    db: AsyncSession = Depends(get_db_session),
    auth_service: AuthService = Depends(get_auth_service),
):
    expense: HrmsExpense | None = None
    if sig is not None or exp is not None:
        if exp is None or not sig or not verify_receipt_signature(str(expense_id), exp, sig):
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail="Invalid or expired signed receipt URL.",
            )
        expense = await db.get(HrmsExpense, expense_id)
        if not expense or getattr(expense, "deleted_at", None) is not None:
            raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Expense claim not found.")
    else:
        ctx = await get_hrms_user_context(request=request, db=db, auth_service=auth_service)
        ctx.require_module_access("expenses")
        has_org_scope = ctx.is_admin or ctx.is_hr or ctx.has_org_approval_scope("expenses")
        allowed_ids = None if has_org_scope else ctx.managed_employee_ids
        expense = await service.get_expense(
            expense_id=expense_id,
            current_user_id=ctx.user_id,
            is_admin=has_org_scope,
            allowed_employee_ids=allowed_ids,
        )

    if not expense.receipt_url:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="No receipt attached to this expense claim.")

    stored_name = _extract_stored_receipt_name(expense.receipt_url)
    data = await read_private_file_bytes("expense-receipts", "expenses", stored_name)
    if data is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Receipt file not found in private storage.")

    display_name = sanitize_filename(expense.receipt_filename or stored_name)
    media_type = guess_content_type(display_name)
    return Response(
        content=data,
        media_type=media_type,
        headers={
            "Content-Disposition": f'inline; filename="{display_name}"',
            "Cache-Control": "private, no-store",
            "Referrer-Policy": "no-referrer",
            "X-Content-Type-Options": "nosniff",
        },
    )


@router.get("/{expense_id}", summary="Get expense detail by ID")
async def get_expense_by_id(
    expense_id: uuid.UUID,
    service: HrmsExpenseService = Depends(get_expense_service),
    ctx: HrmsUserContext = Depends(get_hrms_user_context),
):
    ctx.require_module_access("expenses")
    has_org_scope = ctx.is_admin or ctx.is_hr or ctx.has_org_approval_scope("expenses")
    allowed_ids = None if has_org_scope else ctx.managed_employee_ids
    exp = await service.get_expense(
        expense_id=expense_id,
        current_user_id=ctx.user_id,
        is_admin=has_org_scope,
        allowed_employee_ids=allowed_ids,
    )
    ctx.require_location_access(getattr(exp, "location_id", None))
    dto = service.to_read_dto(exp)
    return build_success_response(
        data=dto.model_dump(mode="json"),
        message="Expense claim retrieved successfully.",
    )


# ===========================================================================
# 6. Update Draft Expense
# ===========================================================================

@router.put("/{expense_id}", summary="Update draft expense")
async def update_expense(
    expense_id: uuid.UUID,
    payload: ExpenseUpdate,
    service: HrmsExpenseService = Depends(get_expense_service),
    ctx: HrmsUserContext = Depends(get_hrms_user_context),
):
    ctx.require_module_access("expenses")
    ctx.require_write_access("expenses", action="update")
    ctx.require_location_access(getattr(payload, "location_id", None))
    exp = await service.update_expense(
        expense_id=expense_id,
        current_user_id=ctx.user_id,
        is_admin=ctx.is_admin,
        payload=payload,
    )
    dto = service.to_read_dto(exp)
    return build_success_response(
        data=dto.model_dump(mode="json"),
        message="Expense claim updated successfully.",
    )


# ===========================================================================
# 7. Delete / Cancel Draft Expense
# ===========================================================================

@router.delete("/{expense_id}", summary="Delete draft expense")
async def delete_expense(
    expense_id: uuid.UUID,
    service: HrmsExpenseService = Depends(get_expense_service),
    ctx: HrmsUserContext = Depends(get_hrms_user_context),
):
    ctx.require_module_access("expenses")
    ctx.require_write_access("expenses", action="delete")
    await service.delete_expense(expense_id=expense_id, current_user_id=ctx.user_id, is_admin=ctx.is_admin)
    return build_success_response(
        data={"deleted": True, "id": str(expense_id)},
        message="Expense claim deleted successfully.",
    )


# ===========================================================================
# 8. Submit Draft Expense
# ===========================================================================

@router.post("/{expense_id}/submit", summary="Submit draft expense claim")
async def submit_expense(
    expense_id: uuid.UUID,
    service: HrmsExpenseService = Depends(get_expense_service),
    ctx: HrmsUserContext = Depends(get_hrms_user_context),
):
    ctx.require_module_access("expenses")
    ctx.require_write_access("expenses", action="update")
    exp = await service.submit_expense(expense_id=expense_id, current_user_id=ctx.user_id, is_admin=ctx.is_admin)
    dto = service.to_read_dto(exp)
    return build_success_response(
        data=dto.model_dump(mode="json"),
        message="Expense claim submitted successfully for approval.",
    )


# ===========================================================================
# 9. Approve Expense
# ===========================================================================

@router.post("/{expense_id}/approve", summary="Approve pending expense claim")
async def approve_expense(
    expense_id: uuid.UUID,
    service: HrmsExpenseService = Depends(get_expense_service),
    ctx: HrmsUserContext = Depends(get_hrms_user_context),
    db: AsyncSession = Depends(get_db_session),
):
    ctx.require_module_access("expenses")
    exp = await db.get(HrmsExpense, expense_id)
    if not exp or getattr(exp, "deleted_at", None) is not None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail=f"Expense claim {expense_id} not found.")

    if exp.status != "PENDING":
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=f"Expense claim cannot be approved. Current status is {exp.status}.",
        )

    await verify_approval_authorization(
        db=db,
        ctx=ctx,
        target_employee_id=exp.employee_id,
        module_name="expenses",
        action_label="approve",
    )

    exp_approved = await service.approve_expense(
        expense_id=expense_id,
        reviewer_id=ctx.user_id,
        is_admin=ctx.is_admin,
        is_approver=True,
        allowed_employee_ids=None,
    )
    dto = service.to_read_dto(exp_approved)
    return build_success_response(
        data=dto.model_dump(mode="json"),
        message="Expense claim approved successfully.",
    )


# ===========================================================================
# 10. Reject Expense
# ===========================================================================

@router.post("/{expense_id}/reject", summary="Reject pending expense claim")
async def reject_expense(
    expense_id: uuid.UUID,
    payload: ExpenseRejectPayload,
    service: HrmsExpenseService = Depends(get_expense_service),
    ctx: HrmsUserContext = Depends(get_hrms_user_context),
    db: AsyncSession = Depends(get_db_session),
):
    ctx.require_module_access("expenses")
    exp = await db.get(HrmsExpense, expense_id)
    if not exp or getattr(exp, "deleted_at", None) is not None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail=f"Expense claim {expense_id} not found.")

    if exp.status != "PENDING":
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=f"Expense claim cannot be rejected. Current status is {exp.status}.",
        )

    await verify_approval_authorization(
        db=db,
        ctx=ctx,
        target_employee_id=exp.employee_id,
        module_name="expenses",
        action_label="reject",
    )

    exp_rejected = await service.reject_expense(
        expense_id=expense_id,
        reviewer_id=ctx.user_id,
        is_admin=ctx.is_admin,
        rejection_reason=payload.rejection_reason,
        is_approver=True,
        allowed_employee_ids=None,
    )
    dto = service.to_read_dto(exp_rejected)
    return build_success_response(
        data=dto.model_dump(mode="json"),
        message="Expense claim rejected successfully.",
    )


# ===========================================================================
# 11. Reimburse Expense
# ===========================================================================

@router.post("/{expense_id}/reimburse", summary="Mark approved expense as reimbursed")
async def reimburse_expense(
    expense_id: uuid.UUID,
    payload: ExpenseReimbursePayload = ExpenseReimbursePayload(),
    service: HrmsExpenseService = Depends(get_expense_service),
    ctx: HrmsUserContext = Depends(get_hrms_user_context),
    db: AsyncSession = Depends(get_db_session),
):
    ctx.require_module_access("expenses")
    has_reimburse_perm = ctx.is_admin or ctx.has_explicit_module_approval_permission("expenses")
    if not has_reimburse_perm:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Only Admin or users with Expense Approval permission can mark expenses as reimbursed.",
        )

    exp = await db.get(HrmsExpense, expense_id)
    if not exp or getattr(exp, "deleted_at", None) is not None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail=f"Expense claim {expense_id} not found.")

    if exp.status != "APPROVED":
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=f"Only approved expenses can be reimbursed. Current status is {exp.status}.",
        )

    if exp.employee_id == ctx.user_id:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Self-reimbursement is not permitted. Reimbursements must be processed by another authorized officer.",
        )

    exp_reimbursed = await service.reimburse_expense(
        expense_id=expense_id,
        user_id=ctx.user_id,
        is_admin=True,
        notes=payload.notes,
    )
    dto = service.to_read_dto(exp_reimbursed)
    return build_success_response(
        data=dto.model_dump(mode="json"),
        message="Expense claim marked as reimbursed successfully.",
    )
