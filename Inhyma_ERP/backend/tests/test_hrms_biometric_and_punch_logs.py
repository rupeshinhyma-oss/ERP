"""
Tests for HRMS Biometric Attendance, Door Access & Unified IN/OUT Punch Logs.

Uses an isolated in-memory async SQLite database with the real ORM schema so
every test exercises real SQL constraints, idempotency indexes, pairing logic,
HMAC authentication, cross-source punches, and policy gating with zero mocks.
"""

from __future__ import annotations

import hashlib
import hmac
import json
import uuid
from datetime import date, datetime, timedelta, timezone

import pytest
import pytest_asyncio
from sqlalchemy.ext.asyncio import AsyncSession, async_sessionmaker, create_async_engine

from app.database.base import Base
from app.core.exceptions import (
    BadRequestException,
    ConflictException,
    ForbiddenException,
    UnauthorizedException,
)
from app.hrms.attendance_service import HrmsAttendanceService, IST
from app.hrms.biometric_schemas import (
    BiometricDeviceCreate,
    BiometricEnrollmentCreate,
    DeviceEventBatchRequest,
    DeviceEventItem,
    MobileBiometricPunchRequest,
)
from app.hrms.biometric_service import (
    HrmsBiometricService,
    compute_punch_sessions,
    verify_device_hmac_signature,
)
from app.hrms.models import (
    HrmsAttendance,
    HrmsAttendanceExemption,
    HrmsAttendancePolicy,
    HrmsAttendancePunchLog,
    HrmsEmployeeLocation,
    HrmsHoliday,
    HrmsLeaveRequest,
    HrmsLeaveType,
    HrmsLocation,
)
from app.hrms.schemas import (
    AttendanceExemptionCreate,
    AttendanceExemptionUpdate,
    AttendancePolicyUpdate,
    PunchInRequest,
    PunchOutRequest,
)
from app.rbac.models import Role, UserRole
from app.users.models import EmploymentStatus, User, UserStatus


@pytest_asyncio.fixture
async def db_session():
    engine = create_async_engine("sqlite+aiosqlite:///:memory:", future=True)
    async with engine.begin() as conn:
        await conn.run_sync(
            Base.metadata.create_all,
            tables=[
                User.__table__,
                Role.__table__,
                UserRole.__table__,
                HrmsLocation.__table__,
                HrmsEmployeeLocation.__table__,
                HrmsAttendancePolicy.__table__,
                HrmsAttendance.__table__,
                HrmsAttendancePunchLog.__table__,
                HrmsAttendanceExemption.__table__,
                HrmsHoliday.__table__,
                HrmsLeaveType.__table__,
                HrmsLeaveRequest.__table__,
                __import__("app.hrms.models", fromlist=["HrmsBiometricDevice"]).HrmsBiometricDevice.__table__,
                __import__("app.hrms.models", fromlist=["HrmsEmployeeBiometricEnrollment"]).HrmsEmployeeBiometricEnrollment.__table__,
                __import__("app.hrms.models", fromlist=["HrmsTrackingSettings"]).HrmsTrackingSettings.__table__,
                __import__("app.hrms.models", fromlist=["HrmsGeofenceViolation"]).HrmsGeofenceViolation.__table__,
            ],
        )
    maker = async_sessionmaker(engine, expire_on_commit=False, class_=AsyncSession)
    async with maker() as session:
        yield session
    await engine.dispose()


async def _seed_user_and_office(db: AsyncSession, active: bool = True):
    emp = User(
        id=uuid.uuid4(),
        first_name="Asha",
        last_name="Patel",
        display_name="Asha Patel",
        employee_code=f"EMP-{uuid.uuid4().hex[:6]}",
        username=f"asha_{uuid.uuid4().hex[:6]}",
        email=f"asha_{uuid.uuid4().hex[:6]}@example.com",
        has_login=True,
        is_active=active,
        status=UserStatus.ACTIVE if active else UserStatus.INACTIVE,
        employment_status=EmploymentStatus.ACTIVE if active else EmploymentStatus.RESIGNED,
    )
    loc = HrmsLocation(
        id=uuid.uuid4(),
        name="Thane HQ",
        location_type="HEAD_OFFICE",
        address="Thane West",
        latitude=19.199824,
        longitude=72.956795,
        radius_meters=150.0,
        is_active=True,
    )
    db.add_all([emp, loc])
    await db.flush()
    db.add(HrmsEmployeeLocation(user_id=emp.id, location_id=loc.id, is_primary=True))
    await db.commit()
    return emp, loc


def test_compute_punch_sessions_pairs_breaks_debounce_denied_and_auto():
    base = datetime(2026, 12, 31, 4, 55, tzinfo=timezone.utc)  # 10:25 IST

    class FakeLog:
        def __init__(self, idx, offset_min, direction, result="GRANTED", source="BIOMETRIC_TERMINAL", offset_sec=0):
            self.id = f"log-{idx}"
            self.event_time = base + timedelta(minutes=offset_min, seconds=offset_sec)
            self.created_at = self.event_time
            self.direction = direction
            self.access_result = result
            self.source = source
            self.device_id = None

    logs = [
        FakeLog(1, 0, "AUTO"),                      # 10:25 IN
        FakeLog(2, 0, "IN", offset_sec=20),         # 10:25:20 debounced duplicate IN
        FakeLog(3, 5, "AUTO", result="DENIED"),     # denied swipe ignored
        FakeLog(4, 150, "AUTO"),                    # 12:55 OUT (2h30m inside)
        FakeLog(5, 195, "AUTO"),                    # 13:40 IN (45m outside/break)
        FakeLog(6, 515, "AUTO"),                    # 19:00 OUT (5h20m inside)
    ]

    computed = compute_punch_sessions(logs, debounce_seconds=60)
    assert computed.punch_count == 4
    assert computed.total_inside_minutes == 150 + 320  # 470
    assert computed.total_outside_minutes == 45
    assert computed.span_minutes == 515
    assert computed.has_unpaired_punch is False
    assert computed.is_currently_in is False
    assert len(computed.sessions) == 2
    assert computed.resolved_directions["log-2"] == ("IN", True)
    assert computed.resolved_directions["log-3"] == (None, False)


def test_verify_device_hmac_signature_checks_sig_and_skew():
    secret = "super-secret-hex"
    now = datetime(2026, 12, 31, 6, 0, tzinfo=timezone.utc)
    ts = str(int(now.timestamp()))
    body = b'{"events":[]}'
    sig = hmac.new(secret.encode(), f"{ts}.".encode() + body, hashlib.sha256).hexdigest()

    assert verify_device_hmac_signature(secret, ts, body, sig, now_utc=now) is True
    assert verify_device_hmac_signature(secret, ts, body, f"sha256={sig}", now_utc=now) is True
    assert verify_device_hmac_signature(secret, ts, body, "bad-sig", now_utc=now) is False

    stale_ts = str(int((now - timedelta(seconds=600)).timestamp()))
    stale_sig = hmac.new(secret.encode(), f"{stale_ts}.".encode() + body, hashlib.sha256).hexdigest()
    assert verify_device_hmac_signature(secret, stale_ts, body, stale_sig, now_utc=now) is False


@pytest.mark.asyncio
async def test_device_ingest_idempotent_denied_inactive_and_daily_projection(db_session: AsyncSession):
    active_emp, loc = await _seed_user_and_office(db_session, active=True)
    inactive_emp, _ = await _seed_user_and_office(db_session, active=False)

    bio = HrmsBiometricService(db_session)
    dev_read = await bio.create_device(
        BiometricDeviceCreate(
            name="Main Gate Door",
            serial_number="SN-GATE-01",
            vendor="ZKTECO",
            location_id=loc.id,
            direction="BOTH",
            is_door_access=True,
        )
    )
    assert dev_read.api_key.startswith("bio_")
    assert len(dev_read.hmac_secret) == 64

    # Duplicate serial blocked
    with pytest.raises(ConflictException):
        await bio.create_device(BiometricDeviceCreate(name="Dup", serial_number="SN-GATE-01"))

    await bio.create_enrollment(
        BiometricEnrollmentCreate(user_id=active_emp.id, device_id=dev_read.id, device_user_id="1001"),
        enrolled_by=active_emp.id,
    )
    await bio.create_enrollment(
        BiometricEnrollmentCreate(user_id=inactive_emp.id, device_id=dev_read.id, device_user_id="1002"),
        enrolled_by=active_emp.id,
    )

    from app.hrms.models import HrmsBiometricDevice

    dev_row = await db_session.get(HrmsBiometricDevice, dev_read.id)
    assert dev_row is not None

    # Authenticate with real headers
    raw_body = b'{"events":[]}'
    now = datetime(2026, 12, 31, 5, 0, tzinfo=timezone.utc)
    ts = str(int(datetime.now(timezone.utc).timestamp()))
    sig = hmac.new(dev_read.hmac_secret.encode(), f"{ts}.".encode() + raw_body, hashlib.sha256).hexdigest()
    authed = await bio.authenticate_device(dev_read.api_key, ts, sig, raw_body)
    assert authed.id == dev_row.id

    with pytest.raises(UnauthorizedException):
        await bio.authenticate_device("wrong-key", ts, sig, raw_body)

    # 10:25 IST IN, 13:00 IST OUT, 13:45 IST IN, 19:00 IST OUT + inactive user + unknown user
    t_in_1 = datetime(2026, 12, 31, 4, 55, tzinfo=timezone.utc)
    t_out_1 = datetime(2026, 12, 31, 7, 30, tzinfo=timezone.utc)
    t_in_2 = datetime(2026, 12, 31, 8, 15, tzinfo=timezone.utc)
    t_out_2 = datetime(2026, 12, 31, 13, 30, tzinfo=timezone.utc)

    batch = DeviceEventBatchRequest(
        events=[
            DeviceEventItem(event_id="e1", device_user_id="1001", event_time=t_in_1, direction="AUTO"),
            DeviceEventItem(event_id="e2", device_user_id="1001", event_time=t_out_1, direction="AUTO"),
            DeviceEventItem(event_id="e3", device_user_id="1001", event_time=t_in_2, direction="AUTO"),
            DeviceEventItem(event_id="e4", device_user_id="1001", event_time=t_out_2, direction="AUTO"),
            DeviceEventItem(event_id="e5", device_user_id="1002", event_time=t_in_1, direction="IN"),
            DeviceEventItem(event_id="e6", device_user_id="9999", event_time=t_in_1, direction="IN"),
        ]
    )
    res = await bio.ingest_device_events(dev_row, batch, server_now=now)
    assert res.accepted == 4
    assert res.denied_logged == 2
    assert res.unmatched_users == 1
    assert res.affected_days == 1

    # Re-ingest same batch -> 100% deduplicated
    res_dup = await bio.ingest_device_events(dev_row, batch, server_now=now)
    assert res_dup.accepted == 0
    assert res_dup.duplicates_skipped == 6

    timeline = await bio.get_employee_day_timeline(active_emp.id, date(2026, 12, 31))
    assert timeline.punch_count == 4
    assert timeline.total_inside_minutes == 155 + 315  # 470
    assert timeline.total_outside_minutes == 45
    assert timeline.has_unpaired_punch is False
    assert len(timeline.sessions) == 2

    att_svc = HrmsAttendanceService(db_session)
    att = await att_svc.get_today_attendance(active_emp.id, date(2026, 12, 31))
    assert att is not None
    assert att.status == "PRESENT"
    assert att.punch_in_source == "BIOMETRIC_TERMINAL"
    assert att.punch_out_source == "BIOMETRIC_TERMINAL"
    assert att.total_inside_minutes == 470
    assert att.total_outside_minutes == 45

    xlsx_bytes, total = await bio.build_punch_logs_excel(
        start_date=date(2026, 12, 31),
        end_date=date(2026, 12, 31),
        include_unmatched=True,
    )
    assert total == 6
    assert xlsx_bytes[:2] == b"PK"


@pytest.mark.asyncio
async def test_mobile_fingerprint_testing_and_geofence_fallback_rules(db_session: AsyncSession):
    emp, loc = await _seed_user_and_office(db_session, active=True)
    att_svc = HrmsAttendanceService(db_session)
    bio_svc = HrmsBiometricService(db_session)

    # Disabled by default -> 403
    with pytest.raises(ForbiddenException):
        await bio_svc.record_mobile_biometric_punch(
            emp.id,
            MobileBiometricPunchRequest(direction="IN", verification_method="FINGERPRINT"),
        )

    # Enable mobile fingerprint test mode
    await att_svc.update_policy(
        AttendancePolicyUpdate(attendance_mode="BIOMETRIC_OR_GEOFENCE", allow_mobile_biometric_punch=True)
    )

    t_in = datetime(2026, 12, 31, 5, 0, tzinfo=timezone.utc)  # 10:30 IST
    rec_in = await bio_svc.record_mobile_biometric_punch(
        emp.id,
        MobileBiometricPunchRequest(direction="IN", verification_method="FINGERPRINT"),
        server_now=t_in,
    )
    assert rec_in.status == "PRESENT"
    assert rec_in.punch_in_source == "MOBILE_BIOMETRIC"

    # Duplicate IN rejected
    with pytest.raises(BadRequestException):
        await bio_svc.record_mobile_biometric_punch(
            emp.id,
            MobileBiometricPunchRequest(direction="IN", verification_method="FINGERPRINT"),
            server_now=t_in + timedelta(minutes=5),
        )

    # Cross-source fallback: punch OUT via assigned office geofence GPS
    t_out = datetime(2026, 12, 31, 13, 35, tzinfo=timezone.utc)  # 19:05 IST
    rec_out = await att_svc.punch_out(
        emp.id,
        PunchOutRequest(
            latitude=loc.latitude,
            longitude=loc.longitude,
            accuracy=10.0,
            gps_timestamp=t_out,
        ),
        server_now=t_out,
    )
    assert rec_out.punch_in_source == "MOBILE_BIOMETRIC"
    assert rec_out.punch_out_source == "GEOFENCE"
    assert rec_out.working_minutes == 515

    # BIOMETRIC_ONLY mode rejects geofence punch-in on a fresh day
    await att_svc.update_policy(AttendancePolicyUpdate(attendance_mode="BIOMETRIC_ONLY"))
    t_next = datetime(2027, 1, 1, 5, 0, tzinfo=timezone.utc)
    with pytest.raises(BadRequestException):
        await att_svc.punch_in(
            emp.id,
            PunchInRequest(
                latitude=loc.latitude,
                longitude=loc.longitude,
                accuracy=10.0,
                gps_timestamp=t_next,
            ),
            server_now=t_next,
        )


@pytest.mark.asyncio
async def test_sync_employee_devices_and_pc_simulator(db_session: AsyncSession):
    from app.hrms.biometric_schemas import (
        EmployeeBiometricMachinesAssignPayload,
        SimulateDeviceEventRequest,
    )

    emp, loc = await _seed_user_and_office(db_session, active=True)
    bio = HrmsBiometricService(db_session)
    dev1 = await bio.create_device(
        BiometricDeviceCreate(name="Main Door", serial_number="PC-DEV-1", location_id=loc.id)
    )
    dev2 = await bio.create_device(
        BiometricDeviceCreate(name="Back Door", serial_number="PC-DEV-2", location_id=loc.id)
    )

    # Unassigned employee cannot simulate a punch on dev1
    with pytest.raises(BadRequestException, match="not assigned"):
        await bio.simulate_device_event(
            dev1.id,
            SimulateDeviceEventRequest(user_id=emp.id, direction="IN"),
        )

    # Assign BOTH machines in one shot (auto-uses employee_code as PIN when omitted)
    assigned = await bio.sync_employee_devices(
        emp.id,
        EmployeeBiometricMachinesAssignPayload(device_ids=[dev1.id, dev2.id], rfid_card_no="CARD-01"),
        assigned_by=emp.id,
    )
    assert len(assigned) == 2
    assert {a.device_id for a in assigned} == {dev1.id, dev2.id}
    assert all(a.rfid_card_no == "CARD-01" for a in assigned)

    # Simulate IN on dev1 (10:20 IST) and OUT on dev2 (19:00 IST)
    t_in = datetime(2026, 12, 31, 4, 50, tzinfo=timezone.utc)
    t_out = datetime(2026, 12, 31, 13, 30, tzinfo=timezone.utc)
    sim1 = await bio.simulate_device_event(
        dev1.id,
        SimulateDeviceEventRequest(user_id=emp.id, direction="AUTO", event_time=t_in),
        server_now=t_in,
    )
    assert sim1["timeline"]["punch_count"] == 1
    sim2 = await bio.simulate_device_event(
        dev2.id,
        SimulateDeviceEventRequest(user_id=emp.id, direction="AUTO", event_time=t_out),
        server_now=t_out,
    )
    assert sim2["timeline"]["punch_count"] == 2
    assert sim2["timeline"]["total_inside_minutes"] == 520

    # Attendance record updated cleanly
    att = await HrmsAttendanceService(db_session).get_today_attendance(emp.id, date(2026, 12, 31))
    assert att is not None
    assert att.punch_in_source == "BIOMETRIC_TERMINAL"
    assert att.punch_out_source == "BIOMETRIC_TERMINAL"
    assert att.working_minutes == 520

    # Unassign dev2 -> only dev1 remains active
    remaining = await bio.sync_employee_devices(
        emp.id,
        EmployeeBiometricMachinesAssignPayload(device_ids=[dev1.id]),
        assigned_by=emp.id,
    )
    assert [r.device_id for r in remaining] == [dev1.id]


@pytest.mark.asyncio
async def test_midday_return_keeps_shift_open_and_clear_test_logs(db_session: AsyncSession):
    from app.hrms.biometric_schemas import (
        EmployeeBiometricMachinesAssignPayload,
        SimulateDeviceEventRequest,
    )

    emp, loc = await _seed_user_and_office(db_session, active=True)
    bio = HrmsBiometricService(db_session)
    att_svc = HrmsAttendanceService(db_session)
    dev = await bio.create_device(
        BiometricDeviceCreate(name="Office Door", serial_number="DOOR-MID-1", location_id=loc.id, direction="BOTH")
    )
    await bio.sync_employee_devices(
        emp.id,
        EmployeeBiometricMachinesAssignPayload(device_ids=[dev.id]),
        assigned_by=emp.id,
    )

    target_dt = date(2026, 12, 31)
    t1 = datetime(2026, 12, 31, 4, 55, tzinfo=timezone.utc)   # 10:25 IST IN
    t2 = datetime(2026, 12, 31, 7, 30, tzinfo=timezone.utc)   # 13:00 IST OUT (lunch)
    t3 = datetime(2026, 12, 31, 8, 15, tzinfo=timezone.utc)   # 13:45 IST IN (return)
    t4 = datetime(2026, 12, 31, 13, 30, tzinfo=timezone.utc)  # 19:00 IST OUT (end)

    await bio.simulate_device_event(dev.id, SimulateDeviceEventRequest(user_id=emp.id, direction="IN", event_time=t1), server_now=t1)
    att1 = await att_svc.get_today_attendance(emp.id, target_dt)
    assert att1 is not None and att1.punch_out is None and att1.punch_count == 1

    await bio.simulate_device_event(dev.id, SimulateDeviceEventRequest(user_id=emp.id, direction="OUT", event_time=t2), server_now=t2)
    att2 = await att_svc.get_today_attendance(emp.id, target_dt)
    assert att2 is not None and att2.punch_out is not None
    assert att2.total_inside_minutes == 155 and att2.punch_count == 2

    # Return from lunch: punch_out MUST reopen to None while preserving prior OUT in punch logs
    res3 = await bio.simulate_device_event(dev.id, SimulateDeviceEventRequest(user_id=emp.id, direction="IN", event_time=t3), server_now=t3)
    att3 = await att_svc.get_today_attendance(emp.id, target_dt)
    assert att3 is not None and att3.punch_out is None and att3.punch_out_source is None
    assert att3.total_inside_minutes == 155 and att3.total_outside_minutes == 45 and att3.punch_count == 3
    assert len(res3["timeline"]["sessions"]) == 2
    assert res3["timeline"]["sessions"][0]["is_open"] is False
    assert res3["timeline"]["sessions"][1]["is_open"] is True

    # Final evening OUT closes the day
    await bio.simulate_device_event(dev.id, SimulateDeviceEventRequest(user_id=emp.id, direction="OUT", event_time=t4), server_now=t4)
    att4 = await att_svc.get_today_attendance(emp.id, target_dt)
    assert att4 is not None and att4.punch_out is not None
    assert att4.punch_out_source == "BIOMETRIC_TERMINAL"
    assert att4.total_inside_minutes == 470 and att4.total_outside_minutes == 45
    assert att4.working_minutes == 515 and att4.punch_count == 4

    # Reset test logs clears both tables cleanly
    cleared = await bio.clear_test_logs(target_dt, employee_id=emp.id)
    assert cleared["deleted_logs"] == 4
    assert cleared["deleted_attendance"] == 1
    assert await att_svc.get_today_attendance(emp.id, target_dt) is None


@pytest.mark.asyncio
async def test_security_hardening_controls(db_session: AsyncSession, monkeypatch):
    from pydantic import ValidationError
    from app.core.config import EnvironmentEnum, get_settings
    from app.hrms.attendance_export_builder import _safe_excel_cell
    from app.hrms.biometric_schemas import DeviceHeartbeatRequest
    from app.hrms.biometric_service import encrypt_hmac_secret, decrypt_hmac_secret
    from app.hrms.models import HrmsBiometricDevice

    # 1. Raw metadata / payload > 4 KB rejected
    with pytest.raises(ValidationError):
        DeviceEventItem(
            event_id="big-1",
            device_user_id="1001",
            event_time=datetime.now(timezone.utc),
            raw_payload={"blob": "x" * 5000},
        )
    with pytest.raises(ValidationError):
        DeviceHeartbeatRequest(metadata={"blob": "y" * 5000})

    # 2. Excel formula-injection neutralization preserves dash placeholders
    assert _safe_excel_cell("=SUM(A1:A2)") == "'=SUM(A1:A2)"
    assert _safe_excel_cell("+cmd|' /C calc'!A0") == "'+cmd|' /C calc'!A0"
    assert _safe_excel_cell("-") == "-"
    assert _safe_excel_cell("—") == "—"

    # 3. Dedicated BIOMETRIC_ENCRYPTION_KEY round-trip + JWT fallback decrypt
    settings = get_settings()
    legacy_enc = encrypt_hmac_secret("legacy-secret-123")
    monkeypatch.setattr(settings, "BIOMETRIC_ENCRYPTION_KEY", "dedicated-prod-bio-key-999")
    assert decrypt_hmac_secret(legacy_enc) == "legacy-secret-123"
    new_enc = encrypt_hmac_secret("new-secret-456")
    assert decrypt_hmac_secret(new_enc) == "new-secret-456"

    # 4. Extreme clock drift events denied safely without corrupting attendance
    emp, loc = await _seed_user_and_office(db_session, active=True)
    bio = HrmsBiometricService(db_session)
    dev_read = await bio.create_device(
        BiometricDeviceCreate(name="Drift Door", serial_number="DRIFT-01", location_id=loc.id)
    )
    await bio.create_enrollment(
        BiometricEnrollmentCreate(user_id=emp.id, device_id=dev_read.id, device_user_id="DR-1"),
        enrolled_by=emp.id,
    )
    dev_row = await db_session.get(HrmsBiometricDevice, dev_read.id)
    now = datetime(2026, 12, 31, 6, 0, tzinfo=timezone.utc)
    bad_batch = DeviceEventBatchRequest(
        events=[
            DeviceEventItem(event_id="future-1", device_user_id="DR-1", event_time=now + timedelta(days=3), direction="IN"),
            DeviceEventItem(event_id="past-1", device_user_id="DR-1", event_time=now - timedelta(days=120), direction="IN"),
        ]
    )
    res = await bio.ingest_device_events(dev_row, bad_batch, server_now=now)
    assert res.accepted == 0
    assert res.denied_logged == 2
    assert res.affected_days == 0

    # 5. Production mode blocks simulate-event & my-machine-punch & weak BIOMETRIC_ENCRYPTION_KEY
    from fastapi import HTTPException
    from starlette.requests import Request as StarletteRequest
    from app.common.rate_limit import RateLimiter, enforce_rate_limit
    from app.hrms.biometric_routes import simulate_biometric_device_event, my_biometric_machine_punch
    from app.hrms.biometric_schemas import MyMachinePunchRequest, SimulateDeviceEventRequest

    fake_req = StarletteRequest(scope={"type": "http", "client": ("127.0.0.1", 12345), "headers": []})
    monkeypatch.setattr(settings, "ENVIRONMENT", EnvironmentEnum.PRODUCTION)
    monkeypatch.setattr(settings, "ALLOW_BIOMETRIC_SIMULATOR", False)
    with pytest.raises(HTTPException) as exc1:
        await simulate_biometric_device_event(
            fake_req,
            dev_read.id,
            SimulateDeviceEventRequest(user_id=emp.id, direction="IN"),
            _=None,
            service=bio,
        )
    assert exc1.value.status_code == 403

    class FakeCtx:
        user_id = emp.id
        is_admin = True
        def require_module_access(self, _m): return None
        def require_write_access(self, _m, action=None): return None
        def can_configure_attendance(self): return True

    with pytest.raises(HTTPException) as exc2:
        await my_biometric_machine_punch(
            fake_req,
            MyMachinePunchRequest(device_id=dev_read.id, direction="IN"),
            ctx=FakeCtx(),
            service=bio,
        )
    assert exc2.value.status_code == 403

    # 6. Rate limiter raises 429 on abuse
    tiny_limiter = RateLimiter(max_attempts=2, window_seconds=60)
    enforce_rate_limit(tiny_limiter, fake_req, key_suffix="test")
    enforce_rate_limit(tiny_limiter, fake_req, key_suffix="test")
    with pytest.raises(HTTPException) as exc3:
        enforce_rate_limit(tiny_limiter, fake_req, key_suffix="test")
    assert exc3.value.status_code == 429

    # 7. Weak BIOMETRIC_ENCRYPTION_KEY refused in production
    monkeypatch.setattr(settings, "JWT_SECRET_KEY", "x" * 48)
    monkeypatch.setattr(settings, "MEMBER_PASSWORD_ENCRYPTION_KEY", "y" * 48)
    monkeypatch.setattr(settings, "CORS_ALLOWED_ORIGINS", "https://erp.example.com")
    monkeypatch.setattr(settings, "BIOMETRIC_ENCRYPTION_KEY", "short")
    with pytest.raises(RuntimeError, match="BIOMETRIC_ENCRYPTION_KEY"):
        settings.validate_production_secrets()


@pytest.mark.asyncio
async def test_weekend_overtime_permission_and_exemption(db_session: AsyncSession):
    import io
    from types import SimpleNamespace
    import openpyxl

    from app.hrms.attendance_export_builder import (
        build_attendance_report_summary,
        build_monthly_attendance_excel,
    )
    from app.hrms.biometric_service import (
        calculate_overtime_minutes,
        parse_weekly_off_days,
    )
    from app.hrms.rbac import HrmsUserContext

    # 1. Weekend / Weekly Off parser
    assert parse_weekly_off_days("Sunday") == {"Sunday"}
    assert parse_weekly_off_days("Saturday, Sunday") == {"Saturday", "Sunday"}
    assert parse_weekly_off_days("Saturday & Sunday") == {"Saturday", "Sunday"}
    assert parse_weekly_off_days("Friday, Saturday") == {"Friday", "Saturday"}
    assert parse_weekly_off_days("Saturday/Sunday") == {"Saturday", "Sunday"}

    # 2. Overtime calculation thresholds & toggles
    base_policy = SimpleNamespace(
        shift_start_time="10:30",
        shift_end_time="19:00",  # 510m shift
        enable_overtime=False,
        overtime_after_minutes=30,
        weekend_overtime=True,
        holiday_overtime=True,
    )
    assert calculate_overtime_minutes(600, base_policy) == 0

    enabled_policy = SimpleNamespace(
        shift_start_time="10:30",
        shift_end_time="19:00",
        enable_overtime=True,
        overtime_after_minutes=30,
        weekend_overtime=True,
        holiday_overtime=True,
    )
    assert calculate_overtime_minutes(530, enabled_policy) == 0
    assert calculate_overtime_minutes(540, enabled_policy) == 0
    assert calculate_overtime_minutes(600, enabled_policy) == 60
    assert calculate_overtime_minutes(240, enabled_policy, is_weekend=True) == 240
    assert calculate_overtime_minutes(180, enabled_policy, is_holiday=True) == 180

    # 3. Permission check for viewing overtime
    def _mk_ctx(perms: set[str], *, is_admin: bool = False) -> HrmsUserContext:
        return HrmsUserContext(
            user_id=uuid.uuid4(),
            username="u",
            email="u@example.com",
            display_name="User",
            is_super_admin=False,
            is_admin=is_admin,
            is_hr=False,
            is_manager=False,
            department="Ops",
            permissions=perms,
        )

    assert _mk_ctx({"hrms.attendance.own_view"}).can_view_overtime() is False
    assert _mk_ctx({"hrms.attendance.overtime.view"}).can_view_overtime() is True
    assert _mk_ctx({"hrms.attendance.approve", "deny:hrms.attendance.overtime.view"}).can_view_overtime() is False
    assert _mk_ctx(set(), is_admin=True).can_view_overtime() is True

    # 4. Seed two employees + configure policy with Sat & Sun off + OT threshold 30m
    exempt_emp, loc = await _seed_user_and_office(db_session, active=True)
    ot_emp, _ = await _seed_user_and_office(db_session, active=True)
    att_svc = HrmsAttendanceService(db_session)
    await att_svc.update_policy(
        AttendancePolicyUpdate(
            shift_start_time="10:30",
            shift_end_time="19:00",
            weekly_off="Saturday & Sunday",
            enable_overtime=True,
            overtime_after_minutes=30,
            overtime_multiplier=2.0,
            weekend_overtime=True,
            holiday_overtime=True,
        ),
    )

    # 5. Exemption CRUD lifecycle
    created = await att_svc.create_exemption(
        AttendanceExemptionCreate(employee_id=exempt_emp.id, reason="Director Exemption"),
        created_by=exempt_emp.id,
    )
    listed = await att_svc.list_exemptions()
    assert any(r.id == created.id and r.is_active for r in listed)
    paused = await att_svc.update_exemption(created.id, AttendanceExemptionUpdate(is_active=False))
    assert paused.is_active is False
    reactivated = await att_svc.update_exemption(created.id, AttendanceExemptionUpdate(is_active=True))
    assert reactivated.is_active is True

    # Add a late+long attendance day for both employees on a known past weekday (Dec 1, 2026 = Tuesday)
    work_day = date(2026, 12, 1)
    # 10:30 IST = 05:00 UTC -> 20:30 IST = 15:00 UTC (600m worked -> 60m OT after 30m threshold)
    p_in = datetime(2026, 12, 1, 5, 0, tzinfo=timezone.utc)
    p_out = datetime(2026, 12, 1, 15, 0, tzinfo=timezone.utc)
    db_session.add(
        HrmsAttendance(
            employee_id=ot_emp.id,
            attendance_date=work_day,
            punch_in=p_in,
            punch_out=p_out,
            working_minutes=600,
            late_minutes=0,
            early_exit_minutes=0,
            overtime_minutes=60,
            status="PRESENT",
            office_location_id=loc.id,
            punch_in_source="BIOMETRIC_TERMINAL",
            punch_out_source="BIOMETRIC_TERMINAL",
            punch_count=2,
            total_inside_minutes=600,
            total_outside_minutes=0,
        )
    )
    # Give exempt employee a LATE record to verify exemption overrides late penalty
    db_session.add(
        HrmsAttendance(
            employee_id=exempt_emp.id,
            attendance_date=work_day,
            punch_in=p_in + timedelta(minutes=40),
            punch_out=p_out,
            working_minutes=560,
            late_minutes=40,
            early_exit_minutes=0,
            overtime_minutes=20,
            status="LATE",
            office_location_id=loc.id,
            punch_in_source="BIOMETRIC_TERMINAL",
            punch_out_source="BIOMETRIC_TERMINAL",
            punch_count=2,
            total_inside_minutes=560,
            total_outside_minutes=0,
        )
    )
    await db_session.commit()

    # 6. Calendar checks: exempt defaults to PRESENT/510m/0 late, weekends Sat & Sun, OT masked w/o perm
    ex_cal = await att_svc.get_calendar(exempt_emp.id, 2026, 12, can_view_overtime=True)
    ex_by_day = {d.date: d for d in ex_cal}
    assert ex_by_day["2026-12-01"].is_exempt is True
    assert ex_by_day["2026-12-01"].status == "PRESENT"
    assert ex_by_day["2026-12-01"].late_minutes == 0
    assert ex_by_day["2026-12-02"].is_exempt is True
    assert ex_by_day["2026-12-02"].status == "PRESENT"
    assert ex_by_day["2026-12-02"].working_minutes == 510
    assert ex_by_day["2026-12-05"].status == "WEEKEND"  # Saturday
    assert ex_by_day["2026-12-06"].status == "WEEKEND"  # Sunday

    ot_cal_allowed = await att_svc.get_calendar(ot_emp.id, 2026, 12, can_view_overtime=True)
    ot_cal_denied = await att_svc.get_calendar(ot_emp.id, 2026, 12, can_view_overtime=False)
    assert next(d for d in ot_cal_allowed if d.date == "2026-12-01").overtime_minutes == 60
    assert next(d for d in ot_cal_allowed if d.date == "2026-12-01").can_view_overtime is True
    assert next(d for d in ot_cal_denied if d.date == "2026-12-01").overtime_minutes == 0
    assert next(d for d in ot_cal_denied if d.date == "2026-12-01").can_view_overtime is False

    # 7. Report summary checks
    sum_allowed = await build_attendance_report_summary(
        db_session, date(2026, 12, 1), date(2026, 12, 10), is_admin=True, include_overtime=True
    )
    sum_denied = await build_attendance_report_summary(
        db_session, date(2026, 12, 1), date(2026, 12, 10), is_admin=True, include_overtime=False
    )
    assert sum_allowed["can_view_overtime"] is True
    assert sum_denied["can_view_overtime"] is False
    ex_row = next(r for r in sum_allowed["employees"] if r["employee_id"] == str(exempt_emp.id))
    assert ex_row["is_exempt"] is True
    assert ex_row["absent_days"] == 0
    assert ex_row["late_days"] == 0
    ot_row_allowed = next(r for r in sum_allowed["employees"] if r["employee_id"] == str(ot_emp.id))
    ot_row_denied = next(r for r in sum_denied["employees"] if r["employee_id"] == str(ot_emp.id))
    assert ot_row_allowed["overtime_minutes"] == 60
    assert ot_row_denied["overtime_minutes"] == 0

    # 8. 4-tab Excel checks (Exempt col + OT masking)
    buf_allowed, _, _ = await build_monthly_attendance_excel(
        db_session,
        date(2026, 12, 1),
        date(2026, 12, 10),
        is_admin=True,
        include_biometric_details=True,
        include_overtime=True,
    )
    buf_denied, _, _ = await build_monthly_attendance_excel(
        db_session,
        date(2026, 12, 1),
        date(2026, 12, 10),
        is_admin=True,
        include_biometric_details=True,
        include_overtime=False,
    )
    wb_a = openpyxl.load_workbook(io.BytesIO(buf_allowed.getvalue()), data_only=True)
    wb_d = openpyxl.load_workbook(io.BytesIO(buf_denied.getvalue()), data_only=True)
    ws_a = wb_a["Biometric & Working Summary"]
    ws_d = wb_d["Biometric & Working Summary"]
    headers = [ws_a.cell(row=1, column=c).value for c in range(1, ws_a.max_column + 1)]
    assert "Exempt" in headers
    ex_col = headers.index("Exempt") + 1
    ot_col = next(i + 1 for i, h in enumerate(headers) if h and "Overtime" in str(h))
    ex_vals = [ws_a.cell(row=r, column=ex_col).value for r in range(2, ws_a.max_row + 1)]
    assert "Yes" in ex_vals
    ot_vals_a = [ws_a.cell(row=r, column=ot_col).value for r in range(2, ws_a.max_row + 1)]
    ot_vals_d = [ws_d.cell(row=r, column=ot_col).value for r in range(2, ws_d.max_row + 1)]
    assert "1h 00m" in ot_vals_a
    assert "—" in ot_vals_d
    assert "1h 00m" not in ot_vals_d

    # Soft delete exemption cleanup
    await att_svc.delete_exemption(created.id)
    assert all(r.id != created.id for r in await att_svc.list_exemptions())

