"""
HRMS Biometric Devices, Enrollments, Hardware Push Ingest, Mobile Fingerprint
Testing Punch, and IN/OUT Punch Log Routes.
"""

from __future__ import annotations

import uuid
from datetime import date, datetime, timedelta, timezone
from typing import Optional

from fastapi import APIRouter, Depends, Header, HTTPException, Query, Request, Response, status
from sqlalchemy.ext.asyncio import AsyncSession

from app.common.rate_limit import (
    biometric_device_limiter,
    biometric_sim_limiter,
    enforce_rate_limit,
)
from app.core.responses import build_success_response
from app.database.session import get_db_session
from app.hrms.biometric_schemas import (
    BiometricDeviceCreate,
    BiometricDeviceStatusUpdate,
    BiometricDeviceUpdate,
    BiometricEnrollmentCreate,
    BiometricEnrollmentUpdate,
    DeviceEventBatchRequest,
    DeviceHeartbeatRequest,
    EmployeeBiometricMachinesAssignPayload,
    MobileBiometricPunchRequest,
    MyMachinePunchRequest,
    SimulateDeviceEventRequest,
)
from app.hrms.biometric_service import HrmsBiometricService, IST
from app.hrms.rbac import HrmsUserContext, get_hrms_user_context, resolve_hrms_employee_or_404
from app.hrms.routes import require_attendance_config_manage, require_attendance_config_read

router = APIRouter(tags=["HRMS - Biometric & Punch Logs"])

MAX_DEVICE_PAYLOAD_BYTES = 1_048_576  # 1 MB ceiling for heartbeat / event batch requests


async def _read_bounded_body(request: Request, max_bytes: int = MAX_DEVICE_PAYLOAD_BYTES) -> bytes:
    cl = request.headers.get("content-length")
    if cl:
        try:
            if int(cl) > max_bytes:
                raise HTTPException(
                    status_code=status.HTTP_413_REQUEST_ENTITY_TOO_LARGE,
                    detail=f"Request payload exceeds {max_bytes} bytes.",
                )
        except ValueError:
            pass
    raw_body = await request.body()
    if len(raw_body) > max_bytes:
        raise HTTPException(
            status_code=status.HTTP_413_REQUEST_ENTITY_TOO_LARGE,
            detail=f"Request payload exceeds {max_bytes} bytes.",
        )
    return raw_body


def get_biometric_service(db: AsyncSession = Depends(get_db_session)) -> HrmsBiometricService:
    return HrmsBiometricService(db)


def require_biometric_read(ctx: HrmsUserContext = Depends(get_hrms_user_context)) -> HrmsUserContext:
    """Allow Setup viewers, Attendance configurers, OR Location Assignment managers."""
    if ctx.is_admin or ctx.can_view_setup() or ctx.can_configure_attendance() or ctx.can_manage_location_assignments():
        return ctx
    raise HTTPException(
        status_code=status.HTTP_403_FORBIDDEN,
        detail="Permission denied. Biometric setup or location assignment permission is required.",
    )


def require_biometric_assign(ctx: HrmsUserContext = Depends(get_hrms_user_context)) -> HrmsUserContext:
    """Allow assigning biometric machines to employees alongside office locations."""
    if (
        ctx.is_admin
        or ctx.can_manage_location_assignments()
        or ctx.can_modify_setup()
        or ctx.can_configure_attendance()
    ):
        return ctx
    raise HTTPException(
        status_code=status.HTTP_403_FORBIDDEN,
        detail="Permission denied. Location assignment or attendance configuration permission is required.",
    )


# ===========================================================================
# 1. Setup: Biometric Machines & Door Access Controllers (Admin / Config)
# ===========================================================================

@router.get("/hrms/setup/biometric-devices")
async def list_biometric_devices(
    active_only: bool = Query(default=False),
    _: HrmsUserContext = Depends(require_biometric_read),
    service: HrmsBiometricService = Depends(get_biometric_service),
):
    devices = await service.list_devices(active_only=active_only)
    return build_success_response(
        data=[d.model_dump(mode="json") for d in devices],
        message="Biometric devices retrieved successfully.",
    )


@router.post("/hrms/setup/biometric-devices", status_code=status.HTTP_201_CREATED)
async def create_biometric_device(
    payload: BiometricDeviceCreate,
    _: HrmsUserContext = Depends(require_attendance_config_manage),
    service: HrmsBiometricService = Depends(get_biometric_service),
):
    dev = await service.create_device(payload)
    return build_success_response(
        data=dev.model_dump(mode="json"),
        message="Biometric device registered. Save the API key and HMAC secret now; they will not be shown again.",
    )


@router.put("/hrms/setup/biometric-devices/{device_id}")
async def update_biometric_device(
    device_id: uuid.UUID,
    payload: BiometricDeviceUpdate,
    _: HrmsUserContext = Depends(require_attendance_config_manage),
    service: HrmsBiometricService = Depends(get_biometric_service),
):
    dev = await service.update_device(device_id, payload)
    return build_success_response(
        data=dev.model_dump(mode="json"),
        message="Biometric device updated successfully.",
    )


@router.patch("/hrms/setup/biometric-devices/{device_id}/status")
async def set_biometric_device_status(
    device_id: uuid.UUID,
    payload: BiometricDeviceStatusUpdate,
    _: HrmsUserContext = Depends(require_attendance_config_manage),
    service: HrmsBiometricService = Depends(get_biometric_service),
):
    dev = await service.set_device_status(device_id, payload.is_active)
    return build_success_response(
        data=dev.model_dump(mode="json"),
        message="Biometric device status updated.",
    )


@router.post("/hrms/setup/biometric-devices/{device_id}/rotate-secret")
async def rotate_biometric_device_secret(
    device_id: uuid.UUID,
    _: HrmsUserContext = Depends(require_attendance_config_manage),
    service: HrmsBiometricService = Depends(get_biometric_service),
):
    dev = await service.rotate_device_credentials(device_id)
    return build_success_response(
        data=dev.model_dump(mode="json"),
        message="Device credentials rotated. Update your bridge agent immediately.",
    )


@router.delete("/hrms/setup/biometric-devices/{device_id}")
async def delete_biometric_device(
    device_id: uuid.UUID,
    _: HrmsUserContext = Depends(require_attendance_config_manage),
    service: HrmsBiometricService = Depends(get_biometric_service),
):
    await service.delete_device(device_id)
    return build_success_response(data=None, message="Biometric device removed successfully.")


# ===========================================================================
# 2. Setup: Employee Biometric Enrollments (User <-> Machine PIN / RFID)
# ===========================================================================

@router.get("/hrms/setup/biometric-enrollments")
async def list_biometric_enrollments(
    user_id: Optional[uuid.UUID] = Query(default=None),
    device_id: Optional[uuid.UUID] = Query(default=None),
    _: HrmsUserContext = Depends(require_biometric_read),
    service: HrmsBiometricService = Depends(get_biometric_service),
):
    rows = await service.list_enrollments(user_id=user_id, device_id=device_id)
    return build_success_response(
        data=[r.model_dump(mode="json") for r in rows],
        message="Biometric enrollments retrieved successfully.",
    )


@router.post("/hrms/setup/biometric-enrollments", status_code=status.HTTP_201_CREATED)
async def create_biometric_enrollment(
    payload: BiometricEnrollmentCreate,
    ctx: HrmsUserContext = Depends(require_attendance_config_manage),
    service: HrmsBiometricService = Depends(get_biometric_service),
):
    row = await service.create_enrollment(payload, enrolled_by=ctx.user_id)
    return build_success_response(
        data=row.model_dump(mode="json"),
        message="Employee enrolled for biometric attendance.",
    )


@router.put("/hrms/setup/biometric-enrollments/{enrollment_id}")
async def update_biometric_enrollment(
    enrollment_id: uuid.UUID,
    payload: BiometricEnrollmentUpdate,
    _: HrmsUserContext = Depends(require_attendance_config_manage),
    service: HrmsBiometricService = Depends(get_biometric_service),
):
    row = await service.update_enrollment(enrollment_id, payload)
    return build_success_response(
        data=row.model_dump(mode="json"),
        message="Biometric enrollment updated successfully.",
    )


@router.delete("/hrms/setup/biometric-enrollments/{enrollment_id}")
async def delete_biometric_enrollment(
    enrollment_id: uuid.UUID,
    _: HrmsUserContext = Depends(require_attendance_config_manage),
    service: HrmsBiometricService = Depends(get_biometric_service),
):
    await service.delete_enrollment(enrollment_id)
    return build_success_response(data=None, message="Biometric enrollment removed successfully.")


@router.put("/hrms/setup/employee-biometric-machines/{user_id}")
async def sync_employee_biometric_machines(
    user_id: uuid.UUID,
    payload: EmployeeBiometricMachinesAssignPayload,
    ctx: HrmsUserContext = Depends(require_biometric_assign),
    service: HrmsBiometricService = Depends(get_biometric_service),
):
    rows = await service.sync_employee_devices(user_id, payload, assigned_by=ctx.user_id)
    return build_success_response(
        data=[r.model_dump(mode="json") for r in rows],
        message="Assigned biometric machines updated successfully.",
    )


@router.get("/hrms/attendance/my-biometric-machines")
async def get_my_biometric_machines(
    ctx: HrmsUserContext = Depends(get_hrms_user_context),
    service: HrmsBiometricService = Depends(get_biometric_service),
    db: AsyncSession = Depends(get_db_session),
):
    """Return active biometric machines assigned to the current employee (or global enrollments)."""
    from sqlalchemy import or_, select
    from app.hrms.models import HrmsBiometricDevice, HrmsEmployeeBiometricEnrollment

    ctx.require_module_access("attendance")
    enr_res = await db.execute(
        select(HrmsEmployeeBiometricEnrollment).where(
            HrmsEmployeeBiometricEnrollment.user_id == ctx.user_id,
            HrmsEmployeeBiometricEnrollment.deleted_at.is_(None),
            HrmsEmployeeBiometricEnrollment.is_active.is_(True),
        )
    )
    enr_rows = list(enr_res.scalars().all())
    if not enr_rows:
        return build_success_response(data=[], message="No biometric machines assigned.")

    has_global = any(e.device_id is None for e in enr_rows)
    dev_ids = [e.device_id for e in enr_rows if e.device_id is not None]
    pin_by_dev = {e.device_id: e.device_user_id for e in enr_rows}
    global_pin = next((e.device_user_id for e in enr_rows if e.device_id is None), None)

    dev_stmt = select(HrmsBiometricDevice).where(
        HrmsBiometricDevice.deleted_at.is_(None),
        HrmsBiometricDevice.is_active.is_(True),
    )
    if not has_global:
        dev_stmt = dev_stmt.where(HrmsBiometricDevice.id.in_(dev_ids))
    devices = list((await db.execute(dev_stmt)).scalars().all())

    return build_success_response(
        data=[
            {
                "id": str(d.id),
                "name": d.name,
                "serial_number": d.serial_number,
                "vendor": d.vendor,
                "direction": d.direction,
                "location_name": d.location.name if d.location else None,
                "device_user_id": pin_by_dev.get(d.id) or global_pin or "",
            }
            for d in devices
        ],
        message="Assigned biometric machines retrieved.",
    )


@router.post("/hrms/attendance/my-machine-punch", status_code=status.HTTP_200_OK)
async def my_biometric_machine_punch(
    request: Request,
    payload: MyMachinePunchRequest,
    ctx: HrmsUserContext = Depends(get_hrms_user_context),
    service: HrmsBiometricService = Depends(get_biometric_service),
):
    """
    Record a biometric machine punch for the current user on an assigned machine.
    Allowed in non-production environments (PC testing without hardware) or for
    authorized Admin / Attendance Configurers.
    """
    from app.core.config import get_settings
    from app.hrms.attendance_service import HrmsAttendanceService

    enforce_rate_limit(biometric_sim_limiter, request, key_suffix=str(ctx.user_id))
    ctx.require_module_access("attendance")
    ctx.require_write_access("attendance", action="create")

    settings = get_settings()
    if settings.is_production and not settings.ALLOW_BIOMETRIC_SIMULATOR:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Self-service simulated machine punch is disabled in production. Use the physical biometric terminal or assigned office GPS.",
        )

    att_svc = HrmsAttendanceService(service.db)
    policy = await att_svc.get_policy()
    if getattr(policy, "attendance_mode", "BIOMETRIC_OR_GEOFENCE") == "GEOFENCE_ONLY":
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Biometric punch is disabled while attendance mode is GEOFENCE_ONLY.",
        )

    res = await service.simulate_device_event(
        payload.device_id,
        SimulateDeviceEventRequest(
            user_id=ctx.user_id,
            direction=payload.direction,
            verification_method=payload.verification_method,
            access_result="GRANTED",
        ),
    )
    return build_success_response(
        data=res,
        message=f"Biometric punch recorded on {res.get('device_name', 'machine')}.",
    )


@router.post("/hrms/setup/biometric-devices/{device_id}/simulate-event")
async def simulate_biometric_device_event(
    request: Request,
    device_id: uuid.UUID,
    payload: SimulateDeviceEventRequest,
    _: HrmsUserContext = Depends(require_attendance_config_manage),
    service: HrmsBiometricService = Depends(get_biometric_service),
):
    from app.core.config import get_settings

    enforce_rate_limit(biometric_sim_limiter, request, key_suffix=str(device_id))
    settings = get_settings()
    if settings.is_production and not settings.ALLOW_BIOMETRIC_SIMULATOR:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Simulated biometric events are disabled in production.",
        )
    res = await service.simulate_device_event(device_id, payload)
    return build_success_response(
        data=res,
        message="Simulated biometric punch processed through the attendance engine.",
    )


@router.delete("/hrms/setup/biometric-test-logs")
async def clear_biometric_test_logs(
    target_date: Optional[date] = Query(default=None, alias="date"),
    employee_id: Optional[uuid.UUID] = Query(default=None),
    _: HrmsUserContext = Depends(require_attendance_config_manage),
    service: HrmsBiometricService = Depends(get_biometric_service),
):
    """Non-production reset helper to clear simulated test logs & attendance for a date."""
    from app.core.config import get_settings

    if get_settings().is_production:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Clearing test attendance logs is disabled in production.",
        )
    dt = target_date or datetime.now(IST).date()
    res = await service.clear_test_logs(dt, employee_id=employee_id)
    return build_success_response(
        data=res,
        message=f"Cleared {res['deleted_logs']} punch log(s) and {res['deleted_attendance']} attendance record(s) for {dt.isoformat()}.",
    )


# ===========================================================================
# 3. Hardware Device Push Endpoints (Per-device API key + HMAC-SHA256)
# ===========================================================================

@router.post("/hrms/biometric/devices/heartbeat")
async def device_heartbeat(
    request: Request,
    x_device_key: str = Header(default="", alias="X-Device-Key"),
    x_device_timestamp: str = Header(default="", alias="X-Device-Timestamp"),
    x_device_signature: str = Header(default="", alias="X-Device-Signature"),
    service: HrmsBiometricService = Depends(get_biometric_service),
):
    enforce_rate_limit(biometric_device_limiter, request, key_suffix=x_device_key[:16])
    raw_body = await _read_bounded_body(request)
    device = await service.authenticate_device(x_device_key, x_device_timestamp, x_device_signature, raw_body)
    try:
        payload = DeviceHeartbeatRequest.model_validate_json(raw_body) if raw_body.strip() else DeviceHeartbeatRequest()
    except Exception as exc:
        raise HTTPException(
            status_code=status.HTTP_422_UNPROCESSABLE_ENTITY,
            detail=f"Invalid heartbeat payload: {exc}",
        ) from exc
    res = await service.record_heartbeat(device, payload)
    return build_success_response(data=res, message="Heartbeat recorded.")


@router.post("/hrms/biometric/devices/events")
@router.post("/hrms/attendance/device-events")
async def ingest_biometric_device_events(
    request: Request,
    x_device_key: str = Header(default="", alias="X-Device-Key"),
    x_device_timestamp: str = Header(default="", alias="X-Device-Timestamp"),
    x_device_signature: str = Header(default="", alias="X-Device-Signature"),
    service: HrmsBiometricService = Depends(get_biometric_service),
):
    enforce_rate_limit(biometric_device_limiter, request, key_suffix=x_device_key[:16])
    raw_body = await _read_bounded_body(request)
    device = await service.authenticate_device(x_device_key, x_device_timestamp, x_device_signature, raw_body)
    try:
        payload = DeviceEventBatchRequest.model_validate_json(raw_body)
    except Exception as exc:
        raise HTTPException(
            status_code=status.HTTP_422_UNPROCESSABLE_ENTITY,
            detail=f"Invalid device event payload: {exc}",
        ) from exc
    result = await service.ingest_device_events(device, payload)
    return build_success_response(
        data=result.model_dump(mode="json"),
        message=f"Processed {len(payload.events)} device event(s).",
    )


# ===========================================================================
# 4. Mobile Fingerprint / Face Testing Punch (User JWT, policy-gated)
# ===========================================================================

@router.post("/hrms/attendance/biometric-punch", status_code=status.HTTP_200_OK)
async def mobile_biometric_punch(
    request: Request,
    payload: MobileBiometricPunchRequest,
    ctx: HrmsUserContext = Depends(get_hrms_user_context),
    service: HrmsBiometricService = Depends(get_biometric_service),
):
    enforce_rate_limit(biometric_sim_limiter, request, key_suffix=str(ctx.user_id))
    ctx.require_module_access("attendance")
    ctx.require_write_access("attendance", action="create")
    record = await service.record_mobile_biometric_punch(ctx.user_id, payload)
    return build_success_response(
        data=record.model_dump(mode="json"),
        message="Mobile biometric punch recorded successfully.",
    )


# ===========================================================================
# 5. Raw IN/OUT Punch Logs, Paired Timeline & Export
# ===========================================================================

@router.get("/hrms/attendance/punch-logs")
async def get_punch_logs(
    employee_id: Optional[str] = Query(default=None),
    target_date: Optional[date] = Query(default=None, alias="date"),
    start_date: Optional[date] = Query(default=None),
    end_date: Optional[date] = Query(default=None),
    include_unmatched: bool = Query(default=False),
    limit: int = Query(default=500, ge=1, le=2000),
    ctx: HrmsUserContext = Depends(get_hrms_user_context),
    service: HrmsBiometricService = Depends(get_biometric_service),
    db: AsyncSession = Depends(get_db_session),
):
    ctx.require_module_access("attendance")

    # Single-day timeline mode for an employee
    if target_date is not None:
        if employee_id and employee_id.strip():
            raw_id = employee_id.strip()
            if not (ctx.is_admin or ctx.is_hr):
                try:
                    ctx.require_employee_access(uuid.UUID(raw_id))
                except ValueError:
                    pass
            target_user = await resolve_hrms_employee_or_404(db, raw_id, error_label="employee")
            ctx.require_employee_access(target_user.id)
            emp_uuid = target_user.id
        else:
            emp_uuid = ctx.user_id

        timeline = await service.get_employee_day_timeline(emp_uuid, target_date)
        return build_success_response(
            data=timeline.model_dump(mode="json"),
            message="Daily IN/OUT punch timeline retrieved successfully.",
        )

    today = datetime.now(IST).date()
    sd = start_date or (today - timedelta(days=7))
    ed = end_date or today
    if sd > ed:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="start_date must be <= end_date.")
    if (ed - sd).days > 93:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Date range cannot exceed 93 days.")

    target_emp_id: uuid.UUID | None = None
    allowed_ids: set[uuid.UUID] | None = None
    allow_unmatched = False

    if employee_id and employee_id.strip() and employee_id.strip().upper() != "ALL":
        raw_id = employee_id.strip()
        if not (ctx.is_admin or ctx.is_hr):
            try:
                ctx.require_employee_access(uuid.UUID(raw_id))
            except ValueError:
                pass
        target_user = await resolve_hrms_employee_or_404(db, raw_id, error_label="employee")
        ctx.require_employee_access(target_user.id)
        target_emp_id = target_user.id
    elif ctx.is_admin or ctx.is_hr:
        allowed_ids = None
        allow_unmatched = include_unmatched
    elif ctx.is_manager:
        allowed_ids = ctx.managed_employee_ids
    else:
        allowed_ids = {ctx.user_id}

    rows = await service.list_punch_logs(
        start_date=sd,
        end_date=ed,
        employee_id=target_emp_id,
        allowed_employee_ids=allowed_ids,
        include_unmatched=allow_unmatched,
        limit=limit,
    )
    return build_success_response(
        data=[r.model_dump(mode="json") for r in rows],
        message="Punch logs retrieved successfully.",
    )


@router.get("/hrms/attendance/punch-logs/export")
async def export_punch_logs_excel(
    employee_id: Optional[str] = Query(default=None),
    start_date: Optional[date] = Query(default=None),
    end_date: Optional[date] = Query(default=None),
    include_unmatched: bool = Query(default=False),
    ctx: HrmsUserContext = Depends(get_hrms_user_context),
    service: HrmsBiometricService = Depends(get_biometric_service),
    db: AsyncSession = Depends(get_db_session),
):
    ctx.require_module_access("attendance")
    today = datetime.now(IST).date()
    sd = start_date or date(today.year, today.month, 1)
    ed = end_date or today
    if sd > ed:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="start_date must be <= end_date.")
    if (ed - sd).days > 93:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Export range cannot exceed 93 days.")

    target_emp_id: uuid.UUID | None = None
    allowed_ids: set[uuid.UUID] | None = None
    allow_unmatched = False
    if employee_id and employee_id.strip() and employee_id.strip().upper() != "ALL":
        raw_id = employee_id.strip()
        if not (ctx.is_admin or ctx.is_hr):
            try:
                ctx.require_employee_access(uuid.UUID(raw_id))
            except ValueError:
                pass
        target_user = await resolve_hrms_employee_or_404(db, raw_id, error_label="employee")
        ctx.require_employee_access(target_user.id)
        target_emp_id = target_user.id
    elif ctx.is_admin or ctx.is_hr:
        allowed_ids = None
        allow_unmatched = include_unmatched
    elif ctx.is_manager:
        allowed_ids = ctx.managed_employee_ids
    else:
        allowed_ids = {ctx.user_id}

    xlsx_bytes, total = await service.build_punch_logs_excel(
        start_date=sd,
        end_date=ed,
        employee_id=target_emp_id,
        allowed_employee_ids=allowed_ids,
        include_unmatched=allow_unmatched,
    )
    fname = f"inhyma_punch_logs_{sd.isoformat()}_to_{ed.isoformat()}.xlsx"
    return Response(
        content=xlsx_bytes,
        media_type="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
        headers={
            "Content-Disposition": f'attachment; filename="{fname}"',
            "X-Total-Count": str(total),
            "Access-Control-Expose-Headers": "Content-Disposition, X-Total-Count",
            "Cache-Control": "no-cache, no-store, must-revalidate",
        },
    )
