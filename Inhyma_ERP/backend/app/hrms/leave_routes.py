"""
HRMS Leave Management Endpoints (Phase 1).

Mounts under ``/api/v1/hrms/leave``:
- Leave Types CRUD
- Leave Plans CRUD (Branch + Department + Assigned Leave Types)
- Holiday Master CRUD (Branch-specific and global)
- Leave Balances & Matrix overview
- Leave Adjustments with audit trail & history
- Employee Leave Requests (Validation, overlaps, max consecutive days)
- Leave Approvals queue (Approve/Reject with remarks & balance adjustments)
"""

from __future__ import annotations

import uuid
from datetime import date
from typing import List, Optional

from fastapi import APIRouter, Depends, File, HTTPException, Query, Request, UploadFile, status
from pydantic import BaseModel, Field
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.auth.dependencies import get_auth_service
from app.auth.service import AuthService
from app.common.storage import save_uploaded_file
from app.core.responses import build_success_response
from app.database.session import get_db_session
from app.hrms.leave_service import HrmsLeaveService, get_current_ist_date, get_current_ist_year
from app.hrms.schemas import (
    EmployeeLeaveAdjustmentRow,
    EmployeeLeaveBalanceRead,
    HolidayCreate,
    HolidayRead,
    HolidayUpdate,
    LeaveAdjustmentCreate,
    LeaveAdjustmentHistoryRead,
    LeaveApprovalAction,
    LeavePlanCreate,
    LeavePlanRead,
    LeavePlanStatusUpdate,
    LeavePlanUpdate,
    LeaveRequestCreate,
    LeaveRequestRead,
    LeaveTypeCreate,
    LeaveTypeRead,
    LeaveTypeStatusUpdate,
    LeaveTypeUpdate,
)

router = APIRouter(prefix="/hrms/leave", tags=["HRMS - Leave"])


def get_leave_service(db: AsyncSession = Depends(get_db_session)) -> HrmsLeaveService:
    return HrmsLeaveService(db)


from app.hrms.models import HrmsLeaveRequest
from app.hrms.rbac import (
    HrmsUserContext,
    get_hrms_user_context,
    resolve_hrms_employee_or_404,
    verify_approval_authorization,
)


async def _resolve_scoped_employee_id(
    db: AsyncSession,
    ctx: HrmsUserContext,
    employee_id: Optional[str],
    *,
    default_to_self: bool = True,
) -> Optional[uuid.UUID]:
    """Resolve UUID / employee_code / username and strictly enforce employee ownership / team scope."""
    if not employee_id or not str(employee_id).strip():
        return ctx.user_id if default_to_self else None

    raw = str(employee_id).strip()
    if not (ctx.is_admin or ctx.is_hr):
        try:
            parsed_uuid = uuid.UUID(raw)
            ctx.require_employee_access(parsed_uuid)
        except ValueError:
            pass

    target_user = await resolve_hrms_employee_or_404(db, raw, error_label="employee")
    ctx.require_employee_access(target_user.id)
    return target_user.id


async def get_current_user_context(
    ctx: HrmsUserContext = Depends(get_hrms_user_context),
) -> tuple[uuid.UUID, bool]:
    ctx.require_module_access("leave")
    return ctx.user_id, ctx.can_configure_leave()


# ===========================================================================
# 1. Leave Types Master
# ===========================================================================

@router.get("/types")
async def list_leave_types(
    active_only: bool = Query(default=False),
    service: HrmsLeaveService = Depends(get_leave_service),
    ctx: HrmsUserContext = Depends(get_hrms_user_context),
):
    ctx.require_module_access("leave")
    leaves = await service.list_leave_types(active_only=active_only)
    return build_success_response(
        data=[LeaveTypeRead.model_validate(l).model_dump(mode="json") for l in leaves],
        message="Leave types retrieved successfully.",
    )


@router.get("/applicable-types")
async def list_applicable_leave_types(
    employee_id: Optional[str] = Query(default=None),
    service: HrmsLeaveService = Depends(get_leave_service),
    ctx: HrmsUserContext = Depends(get_hrms_user_context),
    db: AsyncSession = Depends(get_db_session),
):
    ctx.require_module_access("leave")
    target_emp = await _resolve_scoped_employee_id(db, ctx, employee_id, default_to_self=True)
    types = await service.get_applicable_leave_types(target_emp)
    return build_success_response(
        data=[LeaveTypeRead.model_validate(t).model_dump(mode="json") for t in types],
        message="Applicable leave types retrieved successfully.",
    )


@router.post("/types", status_code=status.HTTP_201_CREATED)
async def create_leave_type(
    payload: LeaveTypeCreate,
    service: HrmsLeaveService = Depends(get_leave_service),
    ctx: tuple[uuid.UUID, bool] = Depends(get_current_user_context),
):
    _, is_admin = ctx
    if not is_admin:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Permission denied. Only HR administrators can manage Leave Types.",
        )
    lt = await service.create_leave_type(payload)
    return build_success_response(
        data=LeaveTypeRead.model_validate(lt).model_dump(mode="json"),
        message="Leave type created successfully.",
    )


@router.get("/types/{leave_type_id}")
async def get_leave_type(
    leave_type_id: uuid.UUID,
    service: HrmsLeaveService = Depends(get_leave_service),
    ctx: HrmsUserContext = Depends(get_hrms_user_context),
):
    ctx.require_module_access("leave")
    lt = await service.get_leave_type(leave_type_id)
    return build_success_response(
        data=LeaveTypeRead.model_validate(lt).model_dump(mode="json"),
        message="Leave type retrieved successfully.",
    )


@router.put("/types/{leave_type_id}")
async def update_leave_type(
    leave_type_id: uuid.UUID,
    payload: LeaveTypeUpdate,
    service: HrmsLeaveService = Depends(get_leave_service),
    ctx: tuple[uuid.UUID, bool] = Depends(get_current_user_context),
):
    _, is_admin = ctx
    if not is_admin:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Permission denied. Only HR administrators can manage Leave Types.",
        )
    lt = await service.update_leave_type(leave_type_id, payload)
    return build_success_response(
        data=LeaveTypeRead.model_validate(lt).model_dump(mode="json"),
        message="Leave type updated successfully.",
    )


@router.patch("/types/{leave_type_id}/status")
async def set_leave_type_status(
    leave_type_id: uuid.UUID,
    payload: LeaveTypeStatusUpdate,
    service: HrmsLeaveService = Depends(get_leave_service),
    ctx: tuple[uuid.UUID, bool] = Depends(get_current_user_context),
):
    _, is_admin = ctx
    if not is_admin:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Permission denied. Only HR administrators can manage Leave Types.",
        )
    lt = await service.set_leave_type_status(leave_type_id, payload.is_active)
    return build_success_response(
        data=LeaveTypeRead.model_validate(lt).model_dump(mode="json"),
        message="Leave type status updated successfully.",
    )


@router.delete("/types/{leave_type_id}", status_code=status.HTTP_200_OK)
async def delete_leave_type(
    leave_type_id: uuid.UUID,
    service: HrmsLeaveService = Depends(get_leave_service),
    ctx: tuple[uuid.UUID, bool] = Depends(get_current_user_context),
):
    _, is_admin = ctx
    if not is_admin:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Permission denied. Only HR administrators can manage Leave Types.",
        )
    await service.delete_leave_type(leave_type_id)
    return build_success_response(data=None, message="Leave type soft-deleted successfully.")


# ===========================================================================
# 2. Leave Plans
# ===========================================================================

@router.get("/plans")
async def list_leave_plans(
    service: HrmsLeaveService = Depends(get_leave_service),
    ctx: HrmsUserContext = Depends(get_hrms_user_context),
):
    ctx.require_module_access("leave")
    plans = await service.list_leave_plans()
    return build_success_response(
        data=[p.model_dump(mode="json") for p in plans],
        message="Leave plans retrieved successfully.",
    )


@router.post("/plans", status_code=status.HTTP_201_CREATED)
async def create_leave_plan(
    payload: LeavePlanCreate,
    service: HrmsLeaveService = Depends(get_leave_service),
    ctx: tuple[uuid.UUID, bool] = Depends(get_current_user_context),
):
    user_id, is_admin = ctx
    if not is_admin:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Permission denied. Only HR administrators can manage Leave Plans.",
        )
    plan = await service.create_leave_plan(payload, user_id=user_id)
    return build_success_response(
        data=plan.model_dump(mode="json"),
        message="Leave plan created successfully.",
    )


@router.get("/plans/{plan_id}")
async def get_leave_plan(
    plan_id: uuid.UUID,
    service: HrmsLeaveService = Depends(get_leave_service),
    ctx: HrmsUserContext = Depends(get_hrms_user_context),
):
    ctx.require_module_access("leave")
    plan = await service.get_leave_plan(plan_id)
    return build_success_response(
        data=plan.model_dump(mode="json"),
        message="Leave plan retrieved successfully.",
    )


@router.put("/plans/{plan_id}")
async def update_leave_plan(
    plan_id: uuid.UUID,
    payload: LeavePlanUpdate,
    service: HrmsLeaveService = Depends(get_leave_service),
    ctx: tuple[uuid.UUID, bool] = Depends(get_current_user_context),
):
    user_id, is_admin = ctx
    if not is_admin:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Permission denied. Only HR administrators can manage Leave Plans.",
        )
    plan = await service.update_leave_plan(plan_id, payload, user_id=user_id)
    return build_success_response(
        data=plan.model_dump(mode="json"),
        message="Leave plan updated successfully.",
    )


@router.patch("/plans/{plan_id}/status")
async def set_leave_plan_status(
    plan_id: uuid.UUID,
    payload: LeavePlanStatusUpdate,
    service: HrmsLeaveService = Depends(get_leave_service),
    ctx: tuple[uuid.UUID, bool] = Depends(get_current_user_context),
):
    _, is_admin = ctx
    if not is_admin:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Permission denied. Only HR administrators can manage Leave Plans.",
        )
    plan = await service.set_leave_plan_status(plan_id, payload.is_active)
    return build_success_response(
        data=plan.model_dump(mode="json"),
        message="Leave plan status updated successfully.",
    )


@router.delete("/plans/{plan_id}")
async def delete_leave_plan(
    plan_id: uuid.UUID,
    service: HrmsLeaveService = Depends(get_leave_service),
    ctx: tuple[uuid.UUID, bool] = Depends(get_current_user_context),
):
    _, is_admin = ctx
    if not is_admin:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Permission denied. Only HR administrators can manage Leave Plans.",
        )
    await service.delete_leave_plan(plan_id)
    return build_success_response(data=None, message="Leave plan deleted successfully.")


# ===========================================================================
# 3. Holiday Master
# ===========================================================================

@router.get("/holidays")
async def list_holidays(
    branch: Optional[str] = Query(default=None),
    service: HrmsLeaveService = Depends(get_leave_service),
    ctx: HrmsUserContext = Depends(get_hrms_user_context),
):
    ctx.require_module_access("leave")
    holidays = await service.list_holidays(branch=branch)
    return build_success_response(
        data=[h.model_dump(mode="json") for h in holidays],
        message="Holidays retrieved successfully.",
    )


@router.post("/holidays", status_code=status.HTTP_201_CREATED)
async def create_holiday(
    payload: HolidayCreate,
    service: HrmsLeaveService = Depends(get_leave_service),
    ctx: tuple[uuid.UUID, bool] = Depends(get_current_user_context),
):
    user_id, is_admin = ctx
    if not is_admin:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Permission denied. Only HR administrators can manage Holidays.",
        )
    holiday = await service.create_holiday(payload, user_id=user_id)
    return build_success_response(
        data=holiday.model_dump(mode="json"),
        message="Holiday created successfully.",
    )


@router.get("/holidays/{holiday_id}")
async def get_holiday(
    holiday_id: uuid.UUID,
    service: HrmsLeaveService = Depends(get_leave_service),
    ctx: HrmsUserContext = Depends(get_hrms_user_context),
):
    ctx.require_module_access("leave")
    holiday = await service.get_holiday(holiday_id)
    return build_success_response(
        data=holiday.model_dump(mode="json"),
        message="Holiday retrieved successfully.",
    )


@router.put("/holidays/{holiday_id}")
async def update_holiday(
    holiday_id: uuid.UUID,
    payload: HolidayUpdate,
    service: HrmsLeaveService = Depends(get_leave_service),
    ctx: tuple[uuid.UUID, bool] = Depends(get_current_user_context),
):
    user_id, is_admin = ctx
    if not is_admin:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Permission denied. Only HR administrators can manage Holidays.",
        )
    holiday = await service.update_holiday(holiday_id, payload, user_id=user_id)
    return build_success_response(
        data=holiday.model_dump(mode="json"),
        message="Holiday updated successfully.",
    )


@router.delete("/holidays/{holiday_id}")
async def delete_holiday(
    holiday_id: uuid.UUID,
    service: HrmsLeaveService = Depends(get_leave_service),
    ctx: tuple[uuid.UUID, bool] = Depends(get_current_user_context),
):
    _, is_admin = ctx
    if not is_admin:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Permission denied. Only HR administrators can manage Holidays.",
        )
    await service.delete_holiday(holiday_id)
    return build_success_response(data=None, message="Holiday deleted successfully.")


# ===========================================================================
# 4. Leave Calculations & Balances
# ===========================================================================

@router.get("/calculate-days")
async def calculate_days(
    from_date: date = Query(...),
    to_date: date = Query(...),
    employee_id: Optional[str] = Query(default=None),
    leave_type_id: Optional[uuid.UUID] = Query(default=None),
    is_half_day: bool = Query(default=False),
    service: HrmsLeaveService = Depends(get_leave_service),
    ctx: HrmsUserContext = Depends(get_hrms_user_context),
    db: AsyncSession = Depends(get_db_session),
):
    ctx.require_module_access("leave")
    target_emp = await _resolve_scoped_employee_id(db, ctx, employee_id, default_to_self=True)
    num_days = await service.calculate_leave_days(
        from_date=from_date,
        to_date=to_date,
        employee_id=target_emp,
        leave_type_id=leave_type_id,
        is_half_day=is_half_day,
    )
    return build_success_response(
        data={
            "number_of_days": num_days,
            "from_date": from_date,
            "to_date": to_date,
            "is_half_day": is_half_day,
        },
        message="Leave days calculated successfully.",
    )


@router.get("/balances")
async def get_employee_balances(
    employee_id: Optional[str] = Query(default=None),
    year: Optional[int] = Query(default=None),
    service: HrmsLeaveService = Depends(get_leave_service),
    ctx: HrmsUserContext = Depends(get_hrms_user_context),
    db: AsyncSession = Depends(get_db_session),
):
    ctx.require_module_access("leave")
    target_emp = await _resolve_scoped_employee_id(db, ctx, employee_id, default_to_self=True)
    target_year = year if isinstance(year, int) else get_current_ist_year()
    balances = await service.get_or_create_employee_balances(target_emp, year=target_year)
    return build_success_response(
        data=[b.model_dump(mode="json") for b in balances],
        message="Employee leave balances retrieved successfully.",
    )


@router.get("/balances/{employee_id}")
async def get_employee_balances_by_id(
    employee_id: str,
    year: Optional[int] = Query(default=None),
    service: HrmsLeaveService = Depends(get_leave_service),
    ctx: HrmsUserContext = Depends(get_hrms_user_context),
    db: AsyncSession = Depends(get_db_session),
):
    ctx.require_module_access("leave")
    target_emp = await _resolve_scoped_employee_id(db, ctx, employee_id, default_to_self=False)
    target_year = year if isinstance(year, int) else get_current_ist_year()
    balances = await service.get_or_create_employee_balances(target_emp, year=target_year)
    return build_success_response(
        data=[b.model_dump(mode="json") for b in balances],
        message="Employee leave balances retrieved successfully.",
    )


@router.get("/matrix")
@router.get("/adjustments/matrix")
async def get_leave_adjustment_matrix(
    year: Optional[int] = Query(default=None),
    search: Optional[str] = Query(default=None),
    department: Optional[str] = Query(default=None),
    branch: Optional[str] = Query(default=None),
    employee_id: Optional[str] = Query(default=None),
    service: HrmsLeaveService = Depends(get_leave_service),
    ctx: HrmsUserContext = Depends(get_hrms_user_context),
    db: AsyncSession = Depends(get_db_session),
):
    ctx.require_module_access("leave")
    if not (ctx.can_configure_leave() or ctx.is_admin or ctx.is_hr or ctx.is_manager):
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Employees cannot access organization-wide Leave Adjustment.",
        )
    target_emp = await _resolve_scoped_employee_id(db, ctx, employee_id, default_to_self=False)
    target_year = year if isinstance(year, int) else get_current_ist_year()
    matrix = await service.get_leave_adjustment_matrix(
        year=target_year,
        search=search,
        department=department,
        branch=branch,
        employee_id=target_emp,
        user_id=ctx.user_id,
        is_admin=ctx.is_admin or ctx.is_hr or ctx.can_configure_leave(),
    )
    return build_success_response(
        data=[row.model_dump(mode="json") for row in matrix],
        message="Leave adjustment matrix retrieved successfully.",
    )


@router.post("/adjustments", status_code=status.HTTP_201_CREATED)
async def create_leave_adjustment(
    payload: LeaveAdjustmentCreate,
    service: HrmsLeaveService = Depends(get_leave_service),
    ctx: tuple[uuid.UUID, bool] = Depends(get_current_user_context),
):
    user_id, is_admin = ctx
    can_adjust = is_admin or (await service.is_user_authorized_to_adjust(user_id))
    if not can_adjust:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Employees cannot adjust leave balances.",
        )

    if payload.employee_id == user_id:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Self-adjustment of leave balances is prohibited. Another authorized administrator must adjust your leave.",
        )

    audit = await service.create_adjustment(payload, adjusted_by=user_id)
    return build_success_response(
        data=audit.model_dump(mode="json"),
        message="Leave balance adjusted successfully.",
    )


@router.get("/adjustments")
async def get_adjustments(
    employee_id: Optional[str] = Query(default=None),
    leave_type_id: Optional[uuid.UUID] = Query(default=None),
    service: HrmsLeaveService = Depends(get_leave_service),
    ctx: HrmsUserContext = Depends(get_hrms_user_context),
    db: AsyncSession = Depends(get_db_session),
):
    ctx.require_module_access("leave")
    if employee_id and employee_id.strip():
        target = await _resolve_scoped_employee_id(db, ctx, employee_id, default_to_self=False)
    else:
        target = None if (ctx.is_admin or ctx.is_hr) else ctx.user_id

    history = await service.get_adjustment_history(employee_id=target, leave_type_id=leave_type_id)
    return build_success_response(
        data=[h.model_dump(mode="json") for h in history],
        message="Adjustment audit history retrieved successfully.",
    )


@router.get("/adjustments/history")
async def get_adjustment_history(
    employee_id: Optional[str] = Query(default=None),
    leave_type_id: Optional[uuid.UUID] = Query(default=None),
    service: HrmsLeaveService = Depends(get_leave_service),
    ctx: HrmsUserContext = Depends(get_hrms_user_context),
    db: AsyncSession = Depends(get_db_session),
):
    ctx.require_module_access("leave")
    if employee_id and employee_id.strip():
        target = await _resolve_scoped_employee_id(db, ctx, employee_id, default_to_self=False)
    else:
        target = None if (ctx.is_admin or ctx.is_hr) else ctx.user_id

    history = await service.get_adjustment_history(employee_id=target, leave_type_id=leave_type_id)
    return build_success_response(
        data=[h.model_dump(mode="json") for h in history],
        message="Adjustment audit history retrieved successfully.",
    )


@router.get("/adjustments/{employee_id}")
async def get_adjustments_by_employee(
    employee_id: str,
    leave_type_id: Optional[uuid.UUID] = Query(default=None),
    service: HrmsLeaveService = Depends(get_leave_service),
    ctx: HrmsUserContext = Depends(get_hrms_user_context),
    db: AsyncSession = Depends(get_db_session),
):
    ctx.require_module_access("leave")
    target = await _resolve_scoped_employee_id(db, ctx, employee_id, default_to_self=False)
    history = await service.get_adjustment_history(employee_id=target, leave_type_id=leave_type_id)
    return build_success_response(
        data=[h.model_dump(mode="json") for h in history],
        message="Adjustment audit history retrieved successfully.",
    )


# ===========================================================================
# 5. Leave Requests & Approvals
# ===========================================================================

@router.get("/requests")
async def list_leave_requests(
    employee_id: Optional[str] = Query(default=None),
    status_filter: Optional[str] = Query(default=None, alias="status"),
    skip: int = Query(default=0, ge=0),
    limit: int = Query(default=200, ge=1, le=500),
    service: HrmsLeaveService = Depends(get_leave_service),
    ctx: HrmsUserContext = Depends(get_hrms_user_context),
    db: AsyncSession = Depends(get_db_session),
):
    ctx.require_module_access("leave")
    target_emp = await _resolve_scoped_employee_id(db, ctx, employee_id, default_to_self=True)
    requests = await service.list_leave_requests(
        employee_id=target_emp,
        status_filter=status_filter,
        skip=skip,
        limit=limit,
    )
    return build_success_response(
        data=[r.model_dump(mode="json") for r in requests],
        message="Leave requests retrieved successfully.",
    )


@router.get("/requests/{request_id}")
async def get_leave_request(
    request_id: uuid.UUID,
    service: HrmsLeaveService = Depends(get_leave_service),
    ctx: HrmsUserContext = Depends(get_hrms_user_context),
):
    ctx.require_module_access("leave")
    req = await service.get_leave_request(request_id)
    ctx.require_employee_access(req.employee_id)
    return build_success_response(
        data=req.model_dump(mode="json"),
        message="Leave request retrieved successfully.",
    )


@router.post("/requests", status_code=status.HTTP_201_CREATED)
async def create_leave_request(
    payload: LeaveRequestCreate,
    employee_id: Optional[str] = Query(default=None),
    service: HrmsLeaveService = Depends(get_leave_service),
    ctx: HrmsUserContext = Depends(get_hrms_user_context),
    db: AsyncSession = Depends(get_db_session),
):
    ctx.require_module_access("leave")
    ctx.require_write_access("leave", action="create")
    raw_emp = employee_id if (employee_id and employee_id.strip()) else (str(payload.employee_id) if payload.employee_id else None)
    target_emp = await _resolve_scoped_employee_id(db, ctx, raw_emp, default_to_self=True)
    req = await service.create_leave_request(target_emp, payload, user_id=ctx.user_id)
    return build_success_response(
        data=req.model_dump(mode="json"),
        message="Leave request submitted successfully.",
    )


@router.patch("/requests/{request_id}/cancel")
async def cancel_leave_request(
    request_id: uuid.UUID,
    service: HrmsLeaveService = Depends(get_leave_service),
    ctx: HrmsUserContext = Depends(get_hrms_user_context),
):
    ctx.require_module_access("leave")
    ctx.require_write_access("leave", action="update")
    is_admin = ctx.can_configure_leave()
    req = await service.cancel_leave_request(request_id, user_id=ctx.user_id, is_admin=is_admin)
    return build_success_response(
        data=req.model_dump(mode="json"),
        message="Leave request cancelled successfully.",
    )


@router.post("/upload-attachment")
async def upload_leave_attachment(
    file: UploadFile = File(...),
    ctx: HrmsUserContext = Depends(get_hrms_user_context),
):
    ctx.require_module_access("leave")
    ctx.require_write_access("leave", action="create")
    content = await file.read()
    public_url, stored_name = await save_uploaded_file(
        content=content,
        original_filename=file.filename or "leave_attachment",
        bucket="leave-attachments",
        local_subfolder="leave",
        content_type=file.content_type,
    )
    return build_success_response(
        data={
            "file_url": public_url,
            "file_name": file.filename or stored_name,
            "file_size": len(content),
            "file_type": file.content_type or "application/octet-stream",
        },
        message="Leave attachment uploaded successfully.",
    )


@router.get("/approvals")
async def list_leave_approvals(
    employee_id: Optional[str] = Query(default=None),
    leave_type_id: Optional[uuid.UUID] = Query(default=None),
    status_filter: Optional[str] = Query(default=None, alias="status"),
    from_date: Optional[date] = Query(default=None),
    to_date: Optional[date] = Query(default=None),
    skip: int = Query(default=0, ge=0),
    limit: int = Query(default=200, ge=1, le=500),
    service: HrmsLeaveService = Depends(get_leave_service),
    ctx: HrmsUserContext = Depends(get_hrms_user_context),
    db: AsyncSession = Depends(get_db_session),
):
    ctx.require_module_access("leave")
    if not ctx.can_approve_module("leave"):
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Permission denied. Leave approval permission is required to access the leave approval queue.",
        )

    has_org_scope = ctx.has_org_approval_scope("leave")
    if employee_id and employee_id.strip():
        if has_org_scope:
            target_user = await resolve_hrms_employee_or_404(db, employee_id.strip(), error_label="employee")
            target_emp = target_user.id
        else:
            target_emp = await _resolve_scoped_employee_id(db, ctx, employee_id, default_to_self=False)
    else:
        target_emp = None

    approvals = await service.list_leave_approvals(
        employee_id=target_emp,
        leave_type_id=leave_type_id,
        status_filter=status_filter,
        from_date=from_date,
        to_date=to_date,
        reviewer_id=ctx.user_id,
        is_admin=has_org_scope,
        skip=skip,
        limit=limit,
    )
    return build_success_response(
        data=[a.model_dump(mode="json") for a in approvals],
        message="Leave approval queue retrieved successfully.",
    )


@router.patch("/approvals/{request_id}/approve")
@router.post("/approvals/{request_id}/approve")
async def approve_leave_request(
    request_id: uuid.UUID,
    payload: LeaveApprovalAction = LeaveApprovalAction(),
    service: HrmsLeaveService = Depends(get_leave_service),
    ctx: HrmsUserContext = Depends(get_hrms_user_context),
    db: AsyncSession = Depends(get_db_session),
):
    ctx.require_module_access("leave")
    req = await db.scalar(select(HrmsLeaveRequest).where(HrmsLeaveRequest.id == request_id))
    if not req:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Leave request not found.")

    if req.approval_status != "PENDING":
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=f"Leave request is already {req.approval_status}.",
        )

    # Check self-approval: strictly forbidden for all users
    if ctx.user_id == req.employee_id:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Self-approval is not permitted. Employees cannot approve their own leave request.",
        )

    await verify_approval_authorization(
        db=db,
        ctx=ctx,
        target_employee_id=req.employee_id,
        module_name="leave",
        action_label="approve",
    )

    approved = await service.approve_leave_request(
        request_id,
        reviewer_id=ctx.user_id,
        remarks=payload.approval_remarks,
        is_admin=ctx.is_admin,
    )
    return build_success_response(
        data=approved.model_dump(mode="json"),
        message="Leave request approved successfully.",
    )


@router.patch("/approvals/{request_id}/reject")
@router.post("/approvals/{request_id}/reject")
async def reject_leave_request(
    request_id: uuid.UUID,
    payload: LeaveApprovalAction = LeaveApprovalAction(),
    service: HrmsLeaveService = Depends(get_leave_service),
    ctx: HrmsUserContext = Depends(get_hrms_user_context),
    db: AsyncSession = Depends(get_db_session),
):
    ctx.require_module_access("leave")
    req = await db.scalar(select(HrmsLeaveRequest).where(HrmsLeaveRequest.id == request_id))
    if not req:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Leave request not found.")

    if req.approval_status != "PENDING":
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=f"Leave request is already {req.approval_status}.",
        )

    if ctx.user_id == req.employee_id:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Self-approval is not permitted. Employees cannot reject their own leave request.",
        )

    await verify_approval_authorization(
        db=db,
        ctx=ctx,
        target_employee_id=req.employee_id,
        module_name="leave",
        action_label="reject",
    )

    rejected = await service.reject_leave_request(
        request_id,
        reviewer_id=ctx.user_id,
        remarks=payload.approval_remarks,
        is_admin=ctx.is_admin,
    )
    return build_success_response(
        data=rejected.model_dump(mode="json"),
        message="Leave request rejected successfully.",
    )


class AttendanceAccrualPayload(BaseModel):
    employee_id: Optional[uuid.UUID] = None
    year: int = Field(default_factory=get_current_ist_year)
    month: int = Field(default_factory=lambda: get_current_ist_date().month)


@router.post("/evaluate-attendance-accrual")
async def evaluate_attendance_accrual(
    payload: AttendanceAccrualPayload,
    service: HrmsLeaveService = Depends(get_leave_service),
    ctx: tuple[uuid.UUID, bool] = Depends(get_current_user_context),
):
    user_id, is_admin = ctx
    if not is_admin:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Only admins can trigger attendance-based accrual evaluation.",
        )
    result = await service.evaluate_attendance_based_accrual(
        employee_id=payload.employee_id, year=payload.year, month=payload.month
    )
    return build_success_response(data=result, message=result.get("message", "Accrual evaluated."))
