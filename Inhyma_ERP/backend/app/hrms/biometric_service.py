"""
HRMS Biometric Attendance, Door Access & Unified IN/OUT Punch Log Service.

Supports:
- Vendor-agnostic physical biometric machines & door-access controllers
  (push HTTPS JSON batches authenticated via per-device API key + HMAC-SHA256).
- Post-development mobile fingerprint / face testing punch (gated strictly by
  ``HrmsAttendancePolicy.allow_mobile_biometric_punch``).
- Hybrid ``BIOMETRIC_OR_GEOFENCE`` attendance: either biometric machine (or test
  mobile fingerprint when enabled) OR assigned office geofence GPS punch.
- Append-only ``HrmsAttendancePunchLog`` ledger with debouncing, AUTO direction
  alternation, paired IN -> OUT sessions, inside/outside duration tracking, and
  consistent FIRST_IN_LAST_OUT projection onto daily ``HrmsAttendance``.

Security notes:
- Raw biometric templates (fingerprints / face embeddings) are NEVER stored.
- Device HMAC secrets are Fernet-encrypted at rest; API keys are SHA-256 hashed.
"""

from __future__ import annotations

import base64
import hashlib
import hmac
import io
import secrets
import uuid
from dataclasses import dataclass, field
from datetime import date, datetime, timedelta, timezone
from typing import Any, Iterable, Optional

import openpyxl
from cryptography.fernet import Fernet
from openpyxl.styles import Alignment, Font, PatternFill
from sqlalchemy import and_, delete, func, or_, select, text
from sqlalchemy.exc import IntegrityError
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.config import get_settings
from app.core.exceptions import (
    BadRequestException,
    ConflictException,
    ForbiddenException,
    NotFoundException,
    UnauthorizedException,
)
from app.hrms.biometric_schemas import (
    BiometricDeviceCreate,
    BiometricDeviceRead,
    BiometricDeviceUpdate,
    BiometricDeviceWithCredentials,
    BiometricEnrollmentCreate,
    BiometricEnrollmentRead,
    BiometricEnrollmentUpdate,
    DailyPunchTimelineRead,
    DeviceEventBatchRequest,
    DeviceEventIngestResult,
    DeviceEventItem,
    DeviceHeartbeatRequest,
    EmployeeBiometricMachinesAssignPayload,
    MobileBiometricPunchRequest,
    PunchLogRead,
    PunchSessionPairRead,
    SimulateDeviceEventRequest,
)
from app.hrms.models import (
    HrmsAttendance,
    HrmsAttendanceExemption,
    HrmsAttendancePolicy,
    HrmsAttendancePunchLog,
    HrmsBiometricDevice,
    HrmsEmployeeBiometricEnrollment,
    HrmsHoliday,
    HrmsLocation,
)
from app.hrms.schemas import AssignedOfficeRead, AttendanceRecordRead
from app.users.models import EmploymentStatus, User, UserStatus

try:
    from zoneinfo import ZoneInfo

    IST = ZoneInfo("Asia/Kolkata")
except Exception:  # pragma: no cover
    IST = timezone(timedelta(hours=5, minutes=30))

DEVICE_ONLINE_WINDOW_SECONDS = 300
DEVICE_SIGNATURE_MAX_SKEW_SECONDS = 300
MAX_EVENT_FUTURE_SECONDS = 24 * 3600       # Reject device clocks >24h ahead of server
MAX_EVENT_PAST_SECONDS = 90 * 24 * 3600    # Reject device events older than 90 days
BIOMETRIC_SOURCES = ("BIOMETRIC_TERMINAL", "MOBILE_BIOMETRIC")


# ---------------------------------------------------------------------------
# Crypto & Time Helpers
# ---------------------------------------------------------------------------

def _hash_api_key(raw_key: str) -> str:
    return hashlib.sha256(raw_key.encode("utf-8")).hexdigest()


def _fernet_from_seed(seed: str) -> Fernet:
    digest = hashlib.sha256(f"hrms-biometric-hmac:{seed}".encode("utf-8")).digest()
    return Fernet(base64.urlsafe_b64encode(digest))


def _fernet() -> Fernet:
    settings = get_settings()
    primary = (getattr(settings, "BIOMETRIC_ENCRYPTION_KEY", None) or "").strip()
    return _fernet_from_seed(primary or settings.JWT_SECRET_KEY)


def encrypt_hmac_secret(raw_secret: str) -> str:
    return _fernet().encrypt(raw_secret.encode("utf-8")).decode("utf-8")


def decrypt_hmac_secret(encrypted: str) -> str:
    settings = get_settings()
    primary = (getattr(settings, "BIOMETRIC_ENCRYPTION_KEY", None) or "").strip()
    if primary:
        try:
            return _fernet_from_seed(primary).decrypt(encrypted.encode("utf-8")).decode("utf-8")
        except Exception:
            # Backward-compatible decrypt fallback for devices paired before key split
            return _fernet_from_seed(settings.JWT_SECRET_KEY).decrypt(encrypted.encode("utf-8")).decode("utf-8")
    return _fernet_from_seed(settings.JWT_SECRET_KEY).decrypt(encrypted.encode("utf-8")).decode("utf-8")


def generate_device_credentials() -> tuple[str, str]:
    api_key = f"bio_{secrets.token_urlsafe(24)}"
    hmac_secret = secrets.token_hex(32)
    return api_key, hmac_secret


def verify_device_hmac_signature(
    raw_secret: str,
    timestamp_header: str,
    body_bytes: bytes,
    signature_header: str,
    now_utc: datetime | None = None,
) -> bool:
    """
    Verify ``X-Device-Signature = hex(HMAC-SHA256(secret, f"{timestamp}.{raw_body}"))``
    with replay protection window ``±300s``.
    """
    try:
        ts_int = int(timestamp_header.strip())
    except (ValueError, AttributeError):
        return False
    now = now_utc or datetime.now(timezone.utc)
    if abs(int(now.timestamp()) - ts_int) > DEVICE_SIGNATURE_MAX_SKEW_SECONDS:
        return False

    provided = (signature_header or "").strip().lower()
    if provided.startswith("sha256="):
        provided = provided[7:]
    message = f"{ts_int}.".encode("utf-8") + body_bytes
    expected = hmac.new(raw_secret.encode("utf-8"), message, hashlib.sha256).hexdigest().lower()
    return hmac.compare_digest(expected, provided)


def _to_utc(dt: datetime) -> datetime:
    if dt.tzinfo is None:
        return dt.replace(tzinfo=timezone.utc)
    return dt.astimezone(timezone.utc)


def _to_ist(dt: datetime | None) -> datetime | None:
    if dt is None:
        return None
    return _to_utc(dt).astimezone(IST)


def _safe_excel_cell(value: Any) -> Any:
    """Prevent CSV/Excel formula injection on untrusted string cells."""
    if isinstance(value, str) and value and value not in ("-", "—", "N/A") and value[0] in ("=", "+", "-", "@", "\t", "\r"):
        return "'" + value
    return value


async def _acquire_punch_lock(db: AsyncSession, employee_id: uuid.UUID, target_date: date) -> None:
    if isinstance(db, AsyncSession):
        bind = db.get_bind()
        if bind is not None and bind.dialect.name == "postgresql":
            await db.execute(
                text("SELECT pg_advisory_xact_lock(hashtext(:lock_key))"),
                {"lock_key": f"hrms_punch:{employee_id}:{target_date.isoformat()}"},
            )


# ---------------------------------------------------------------------------
# Shared Shift / Late / Early Exit / Weekend / Overtime / Exemption Helpers
# ---------------------------------------------------------------------------

def parse_weekly_off_days(weekly_off: str | None) -> set[str]:
    raw = (weekly_off or "Sunday").replace("&", ",").replace("/", ",")
    days = {d.strip().capitalize() for d in raw.split(",") if d.strip()}
    return days or {"Sunday"}


def compute_shift_minutes(policy: Any) -> int:
    try:
        raw_start = getattr(policy, "shift_start_time", None)
        raw_end = getattr(policy, "shift_end_time", None)
        s = raw_start if isinstance(raw_start, str) and ":" in raw_start else "10:30"
        e = raw_end if isinstance(raw_end, str) and ":" in raw_end else "19:00"
        sh, sm = map(int, s.split(":")[:2])
        eh, em = map(int, e.split(":")[:2])
        mins = (eh * 60 + em) - (sh * 60 + sm)
        return mins if mins > 0 else 510
    except Exception:
        return 510


def calculate_overtime_minutes(
    working_minutes: int,
    policy: Any,
    *,
    is_weekend: bool = False,
    is_holiday: bool = False,
) -> int:
    wm = max(0, int(working_minutes or 0))
    if not getattr(policy, "enable_overtime", False):
        return 0
    if is_holiday and getattr(policy, "holiday_overtime", False):
        return wm
    if is_weekend and getattr(policy, "weekend_overtime", False):
        return wm
    shift_mins = compute_shift_minutes(policy)
    raw_thr = getattr(policy, "overtime_after_minutes", 30)
    threshold = max(0, int(raw_thr)) if isinstance(raw_thr, (int, float)) else 30
    extra = max(0, wm - shift_mins)
    return max(0, extra - threshold)


def is_date_exempt(exemption: Any | None, target_date: date) -> bool:
    if exemption is None:
        return False
    if getattr(exemption, "deleted_at", None) is not None:
        return False
    if not getattr(exemption, "is_active", False):
        return False
    ef = getattr(exemption, "exempt_from", None)
    et = getattr(exemption, "exempt_to", None)
    if ef is not None and target_date < ef:
        return False
    if et is not None and target_date > et:
        return False
    return True


async def evaluate_punch_in_status(
    db: AsyncSession,
    employee_id: uuid.UUID,
    target_date: date,
    punch_in_ist: datetime,
    policy: HrmsAttendancePolicy,
) -> tuple[str, int, bool]:
    """
    Shared policy classification for punch-in across Geofence, Biometric Terminal,
    and Mobile Fingerprint punches. Returns ``(status, late_minutes, is_irregular)``.
    """
    start_str = policy.shift_start_time if policy.shift_start_time and ":" in policy.shift_start_time else "10:30"
    start_h, start_m = map(int, start_str.split(":")[:2])
    shift_start_mins = start_h * 60 + start_m
    current_mins = punch_in_ist.hour * 60 + punch_in_ist.minute

    direct_half_day_triggered = False
    if policy.enable_direct_half_day:
        direct_str = (
            policy.direct_half_day_time if policy.direct_half_day_time and ":" in policy.direct_half_day_time else "11:31"
        )
        direct_h, direct_m = map(int, direct_str.split(":")[:2])
        direct_mins = direct_h * 60 + direct_m
        if current_mins >= direct_mins:
            direct_half_day_triggered = True

    if direct_half_day_triggered:
        return "HALF_DAY", max(0, current_mins - shift_start_mins), True

    grace_mins = policy.grace_period_minutes if policy.enable_grace else 0
    if current_mins <= (shift_start_mins + grace_mins):
        return "PRESENT", 0, False

    late_minutes = current_mins - shift_start_mins
    is_irregular = True
    if policy.enable_late_marks and policy.count_late_monthly:
        month_start = date(target_date.year, target_date.month, 1)
        count_res = await db.execute(
            select(func.count(HrmsAttendance.id)).where(
                HrmsAttendance.employee_id == employee_id,
                HrmsAttendance.attendance_date >= month_start,
                HrmsAttendance.attendance_date < target_date,
                HrmsAttendance.status == "LATE",
            )
        )
        prior_lates = count_res.scalar() or 0
        if (prior_lates + 1) >= policy.monthly_late_limit:
            action = (policy.third_late_action or "Half Day").strip()
            if action in ("Half Day", "Leave Deduction"):
                return "HALF_DAY", late_minutes, is_irregular
    return "LATE", late_minutes, is_irregular


def evaluate_early_exit_minutes(
    punch_in_ist: datetime,
    punch_out_ist: datetime,
    working_mins: int,
    policy: HrmsAttendancePolicy,
) -> int:
    """Shared early-exit evaluation across all punch sources."""
    if getattr(policy, "enable_early_exit", True) is False:
        return 0
    raw_buf = getattr(policy, "early_exit_buffer_minutes", 0)
    buffer_mins = max(0, int(raw_buf)) if isinstance(raw_buf, (int, float)) else 0
    raw_end = getattr(policy, "shift_end_time", None)
    end_str = raw_end if isinstance(raw_end, str) and ":" in raw_end else "19:00"
    end_h, end_m = map(int, end_str.split(":")[:2])
    shift_end_mins = end_h * 60 + end_m

    raw_start = getattr(policy, "shift_start_time", None)
    start_str = raw_start if isinstance(raw_start, str) and ":" in raw_start else "10:30"
    start_h, start_m = map(int, start_str.split(":")[:2])
    shift_start_mins = start_h * 60 + start_m
    required_shift_mins = max(0, shift_end_mins - shift_start_mins)
    current_mins = punch_out_ist.hour * 60 + punch_out_ist.minute

    if getattr(policy, "flexible_shift", False) is True and required_shift_mins > 0:
        shortfall = required_shift_mins - working_mins
        return shortfall if shortfall > buffer_mins else 0

    cutoff_mins = shift_end_mins - buffer_mins
    if current_mins < cutoff_mins:
        return shift_end_mins - current_mins
    return 0


# ---------------------------------------------------------------------------
# Pure IN / OUT Session Pairing Engine
# ---------------------------------------------------------------------------

@dataclass
class ComputedDayPunches:
    first_in: datetime | None = None
    last_out: datetime | None = None
    first_in_log: Any | None = None
    last_out_log: Any | None = None
    total_inside_minutes: int = 0
    total_outside_minutes: int = 0
    span_minutes: int = 0
    punch_count: int = 0
    has_unpaired_punch: bool = False
    is_currently_in: bool = False
    sessions: list[dict[str, Any]] = field(default_factory=list)
    resolved_directions: dict[Any, tuple[str | None, bool]] = field(default_factory=dict)


def compute_punch_sessions(
    logs: Iterable[Any],
    debounce_seconds: int = 60,
    device_names: dict[uuid.UUID, str] | None = None,
) -> ComputedDayPunches:
    """
    Pair raw chronological punch logs into IN -> OUT sessions.

    Rules:
    - Only ``access_result == "GRANTED"`` events participate in attendance pairing.
    - ``direction == "AUTO"`` alternates ``IN -> OUT -> IN -> OUT`` based on open state.
    - Duplicate taps with the same resolved direction within ``debounce_seconds`` are
      flagged ``is_debounced=True`` and skipped for pairing.
    - Consecutive ``IN`` events close the prior session as open/unpaired and start a new one.
    - An ``OUT`` with no open ``IN`` is recorded as an unpaired OUT event.
    """
    result = ComputedDayPunches()
    dev_map = device_names or {}
    debounce_s = max(0, int(debounce_seconds or 0))

    ordered = sorted(
        list(logs),
        key=lambda l: (
            _to_utc(l.event_time),
            _to_utc(getattr(l, "created_at", None) or l.event_time),
            str(getattr(l, "id", "")),
        ),
    )

    open_session: dict[str, Any] | None = None
    last_valid_dir: str | None = None
    last_valid_time: datetime | None = None
    last_closed_out: datetime | None = None

    for log in ordered:
        log_key = getattr(log, "id", id(log))
        if (getattr(log, "access_result", "GRANTED") or "GRANTED").upper() != "GRANTED":
            result.resolved_directions[log_key] = (None, False)
            continue

        ev_time = _to_utc(log.event_time)
        raw_dir = (getattr(log, "direction", "AUTO") or "AUTO").upper()
        if raw_dir in ("IN", "OUT"):
            resolved_dir = raw_dir
        else:
            # AUTO: if we just saw an open session, next swipe is OUT; else IN.
            resolved_dir = "OUT" if open_session is not None else "IN"

        # Double-tap debounce for same direction within window
        if (
            debounce_s > 0
            and last_valid_dir == resolved_dir
            and last_valid_time is not None
            and (ev_time - last_valid_time).total_seconds() < debounce_s
        ):
            result.resolved_directions[log_key] = (resolved_dir, True)
            continue

        result.resolved_directions[log_key] = (resolved_dir, False)
        last_valid_dir = resolved_dir
        last_valid_time = ev_time
        result.punch_count += 1

        dev_id = getattr(log, "device_id", None)
        dev_name = dev_map.get(dev_id) if dev_id else None
        src = getattr(log, "source", None)

        if resolved_dir == "IN":
            if result.first_in is None:
                result.first_in = ev_time
                result.first_in_log = log
            if open_session is not None:
                # Two consecutive INs without an OUT
                result.has_unpaired_punch = True
                result.sessions.append(open_session)
            elif last_closed_out is not None and ev_time > last_closed_out:
                result.total_outside_minutes += int((ev_time - last_closed_out).total_seconds() / 60)

            open_session = {
                "in_time": ev_time.astimezone(IST),
                "out_time": None,
                "duration_minutes": 0,
                "in_source": src,
                "out_source": None,
                "in_device_name": dev_name,
                "out_device_name": None,
                "is_open": True,
                "is_unpaired_out": False,
            }
        else:  # OUT
            result.last_out = ev_time
            result.last_out_log = log
            if open_session is not None:
                in_utc = _to_utc(open_session["in_time"])
                dur = max(0, int((ev_time - in_utc).total_seconds() / 60))
                open_session["out_time"] = ev_time.astimezone(IST)
                open_session["duration_minutes"] = dur
                open_session["out_source"] = src
                open_session["out_device_name"] = dev_name
                open_session["is_open"] = False
                result.total_inside_minutes += dur
                result.sessions.append(open_session)
                open_session = None
                last_closed_out = ev_time
            else:
                result.has_unpaired_punch = True
                result.sessions.append(
                    {
                        "in_time": None,
                        "out_time": ev_time.astimezone(IST),
                        "duration_minutes": 0,
                        "in_source": None,
                        "out_source": src,
                        "in_device_name": None,
                        "out_device_name": dev_name,
                        "is_open": False,
                        "is_unpaired_out": True,
                    }
                )

    if open_session is not None:
        result.sessions.append(open_session)
        result.is_currently_in = True

    if result.first_in is not None and result.last_out is not None and result.last_out >= result.first_in:
        result.span_minutes = int((result.last_out - result.first_in).total_seconds() / 60)

    return result


# ---------------------------------------------------------------------------
# Recompute Daily HrmsAttendance Projection From Punch Logs
# ---------------------------------------------------------------------------

async def recompute_daily_attendance_from_logs(
    db: AsyncSession,
    employee_id: uuid.UUID,
    target_date: date,
    policy: HrmsAttendancePolicy | None = None,
) -> HrmsAttendance | None:
    """
    Project all ``HrmsAttendancePunchLog`` rows for ``(employee_id, target_date)``
    onto the single daily ``HrmsAttendance`` row using ``FIRST_IN_LAST_OUT`` plus
    inside/outside session totals.
    """
    if policy is None:
        pol_res = await db.execute(select(HrmsAttendancePolicy).limit(1))
        policy = pol_res.scalar_one_or_none()
        if policy is None:
            policy = HrmsAttendancePolicy()

    logs_res = await db.execute(
        select(HrmsAttendancePunchLog)
        .where(
            HrmsAttendancePunchLog.employee_id == employee_id,
            HrmsAttendancePunchLog.attendance_date == target_date,
        )
        .order_by(HrmsAttendancePunchLog.event_time.asc(), HrmsAttendancePunchLog.created_at.asc())
    )
    logs = list(logs_res.scalars().all())
    if not logs:
        return None

    computed = compute_punch_sessions(logs, debounce_seconds=policy.door_debounce_seconds or 60)

    # Persist resolved_direction / is_debounced flags on logs
    for log in logs:
        res_dir, deb = computed.resolved_directions.get(log.id, (None, False))
        log.resolved_direction = res_dir
        log.is_debounced = deb

    att_res = await db.execute(
        select(HrmsAttendance).where(
            HrmsAttendance.employee_id == employee_id,
            HrmsAttendance.attendance_date == target_date,
        )
    )
    record = att_res.scalar_one_or_none()

    # If no valid GRANTED IN or OUT events exist (e.g., all DENIED), only update if record exists
    if computed.first_in is None and computed.last_out is None:
        return record

    # Preserve approved regularization times; only refresh multi-punch metrics
    if record and record.regularization_status == "APPROVED":
        record.total_inside_minutes = computed.total_inside_minutes
        record.total_outside_minutes = computed.total_outside_minutes
        record.punch_count = computed.punch_count
        record.has_unpaired_punch = computed.has_unpaired_punch
        await db.flush()
        return record

    first_in_ist = _to_ist(computed.first_in)
    last_out_ist = _to_ist(computed.last_out)
    in_log = computed.first_in_log
    out_log = computed.last_out_log

    if first_in_ist is not None:
        status_str, late_mins, is_irregular = await evaluate_punch_in_status(
            db, employee_id, target_date, first_in_ist, policy
        )
    else:
        status_str, late_mins, is_irregular = "MISSING_PUNCH", 0, True

    working_mins = 0
    early_exit_mins = 0
    if computed.is_currently_in:
        # Mid-day return (IN -> OUT -> IN): employee is back inside, so keep the
        # daily shift OPEN (punch_out=None) while preserving earlier closed OUTs
        # in hrms_attendance_punch_logs and today_sessions.
        working_mins = computed.total_inside_minutes
        early_exit_mins = 0
    elif first_in_ist is not None and last_out_ist is not None and last_out_ist >= first_in_ist:
        working_mins = max(0, int((last_out_ist - first_in_ist).total_seconds() / 60))
        early_exit_mins = evaluate_early_exit_minutes(first_in_ist, last_out_ist, working_mins, policy)
        if early_exit_mins > 0 and getattr(policy, "mark_early_exit", True) is not False:
            is_irregular = True
        else:
            early_exit_mins = 0

    if computed.has_unpaired_punch:
        is_irregular = True

    # Check if employee is attendance-exempt on this date
    ex_res = await db.execute(
        select(HrmsAttendanceExemption).where(
            HrmsAttendanceExemption.employee_id == employee_id,
            HrmsAttendanceExemption.deleted_at.is_(None),
            HrmsAttendanceExemption.is_active.is_(True),
        )
    )
    exempt_active = is_date_exempt(ex_res.scalar_one_or_none(), target_date)
    if exempt_active:
        status_str = "PRESENT"
        late_mins = 0
        early_exit_mins = 0
        is_irregular = False

    # Compute overtime minutes respecting weekly off, holidays, and policy threshold
    weekly_off_days = parse_weekly_off_days(getattr(policy, "weekly_off", "Sunday"))
    is_weekend = target_date.strftime("%A") in weekly_off_days
    hol_res = await db.execute(
        select(HrmsHoliday.id).where(
            HrmsHoliday.deleted_at.is_(None),
            HrmsHoliday.is_active.is_(True),
            HrmsHoliday.holiday_date == target_date,
        ).limit(1)
    )
    is_holiday = hol_res.scalar_one_or_none() is not None
    ot_mins = calculate_overtime_minutes(
        working_mins, policy, is_weekend=is_weekend, is_holiday=is_holiday
    )

    if record is None:
        record = HrmsAttendance(
            employee_id=employee_id,
            attendance_date=target_date,
            regularization_status="NONE",
        )
        db.add(record)

    record.punch_in = computed.first_in
    if computed.is_currently_in:
        record.punch_out = None
    else:
        record.punch_out = (
            computed.last_out
            if (computed.first_in is None or (computed.last_out and computed.last_out >= computed.first_in))
            else None
        )
    record.status = status_str
    record.working_minutes = working_mins
    record.late_minutes = late_mins
    record.early_exit_minutes = early_exit_mins
    record.is_irregular = is_irregular
    record.total_inside_minutes = computed.total_inside_minutes
    record.total_outside_minutes = computed.total_outside_minutes
    record.punch_count = computed.punch_count
    record.has_unpaired_punch = computed.has_unpaired_punch
    record.overtime_minutes = ot_mins

    if in_log is not None:
        record.punch_in_source = in_log.source
        record.punch_in_device_id = in_log.device_id
        if in_log.location_id is not None:
            record.office_location_id = in_log.location_id
        if in_log.latitude is not None:
            record.latitude = in_log.latitude
        if in_log.longitude is not None:
            record.longitude = in_log.longitude
        if in_log.distance_meters is not None:
            record.punch_in_distance = round(float(in_log.distance_meters), 1)
        if in_log.accuracy_meters is not None:
            record.punch_in_accuracy_meters = round(float(in_log.accuracy_meters), 2)

    if out_log is not None and not computed.is_currently_in:
        record.punch_out_source = out_log.source
        record.punch_out_device_id = out_log.device_id
        if out_log.distance_meters is not None:
            record.punch_out_distance = round(float(out_log.distance_meters), 1)
        if out_log.accuracy_meters is not None:
            record.punch_out_accuracy_meters = round(float(out_log.accuracy_meters), 2)
    else:
        record.punch_out_source = None
        record.punch_out_device_id = None

    await db.flush()
    return record


# ---------------------------------------------------------------------------
# Service Class
# ---------------------------------------------------------------------------

class HrmsBiometricService:
    def __init__(self, db: AsyncSession):
        self.db = db

    def _to_device_read(self, dev: HrmsBiometricDevice, enrollments_count: int = 0) -> BiometricDeviceRead:
        now = datetime.now(timezone.utc)
        last_seen = dev.last_heartbeat_at or dev.last_sync_at
        is_online = False
        if last_seen is not None:
            is_online = (now - _to_utc(last_seen)).total_seconds() <= DEVICE_ONLINE_WINDOW_SECONDS
        return BiometricDeviceRead(
            id=dev.id,
            name=dev.name,
            serial_number=dev.serial_number,
            vendor=dev.vendor,
            location_id=dev.location_id,
            location_name=dev.location.name if dev.location else None,
            direction=dev.direction,
            is_door_access=dev.is_door_access,
            is_active=dev.is_active,
            timezone=dev.timezone,
            last_heartbeat_at=dev.last_heartbeat_at,
            last_sync_at=dev.last_sync_at,
            is_online=is_online,
            enrollments_count=enrollments_count,
            notes=dev.notes,
            created_at=dev.created_at,
            updated_at=dev.updated_at,
        )

    def _to_enrollment_read(self, enr: HrmsEmployeeBiometricEnrollment) -> BiometricEnrollmentRead:
        user = enr.user
        emp_name = user.full_name if user else "Unknown"
        emp_code = user.employee_code if user else None
        return BiometricEnrollmentRead(
            id=enr.id,
            user_id=enr.user_id,
            employee_name=emp_name,
            employee_code=emp_code,
            device_id=enr.device_id,
            device_name=enr.device.name if enr.device else "All Devices",
            device_user_id=enr.device_user_id,
            rfid_card_no=enr.rfid_card_no,
            mobile_biometric_enabled=enr.mobile_biometric_enabled,
            is_active=enr.is_active,
            notes=enr.notes,
            created_at=enr.created_at,
            updated_at=enr.updated_at,
        )

    # -----------------------------------------------------------------------
    # Device CRUD
    # -----------------------------------------------------------------------

    async def list_devices(self, active_only: bool = False) -> list[BiometricDeviceRead]:
        stmt = select(HrmsBiometricDevice).where(HrmsBiometricDevice.deleted_at.is_(None))
        if active_only:
            stmt = stmt.where(HrmsBiometricDevice.is_active.is_(True))
        stmt = stmt.order_by(HrmsBiometricDevice.created_at.desc())
        devices = list((await self.db.execute(stmt)).scalars().all())
        if not devices:
            return []

        counts_res = await self.db.execute(
            select(
                HrmsEmployeeBiometricEnrollment.device_id,
                func.count(HrmsEmployeeBiometricEnrollment.id),
            )
            .where(
                HrmsEmployeeBiometricEnrollment.deleted_at.is_(None),
                HrmsEmployeeBiometricEnrollment.is_active.is_(True),
            )
            .group_by(HrmsEmployeeBiometricEnrollment.device_id)
        )
        counts: dict[uuid.UUID | None, int] = dict(counts_res.all())
        global_count = counts.get(None, 0)
        return [self._to_device_read(d, counts.get(d.id, 0) + global_count) for d in devices]

    async def create_device(self, payload: BiometricDeviceCreate) -> BiometricDeviceWithCredentials:
        serial = payload.serial_number.strip()
        existing = await self.db.execute(
            select(HrmsBiometricDevice).where(func.lower(HrmsBiometricDevice.serial_number) == serial.lower())
        )
        if existing.scalar_one_or_none():
            raise ConflictException(f"Biometric device with serial number '{serial}' already exists.")

        if payload.location_id is not None:
            loc = await self.db.get(HrmsLocation, payload.location_id)
            if not loc or loc.deleted_at is not None:
                raise BadRequestException("Referenced office location not found.")

        api_key, hmac_secret = generate_device_credentials()
        dev = HrmsBiometricDevice(
            name=payload.name.strip(),
            serial_number=serial,
            vendor=payload.vendor,
            location_id=payload.location_id,
            direction=payload.direction,
            is_door_access=payload.is_door_access,
            is_active=payload.is_active,
            api_key_hash=_hash_api_key(api_key),
            hmac_secret_encrypted=encrypt_hmac_secret(hmac_secret),
            timezone=payload.timezone.strip() or "Asia/Kolkata",
            notes=payload.notes,
        )
        self.db.add(dev)
        await self.db.commit()
        await self.db.refresh(dev)
        base = self._to_device_read(dev, 0)
        return BiometricDeviceWithCredentials(**base.model_dump(), api_key=api_key, hmac_secret=hmac_secret)

    async def update_device(self, device_id: uuid.UUID, payload: BiometricDeviceUpdate) -> BiometricDeviceRead:
        dev = await self.db.get(HrmsBiometricDevice, device_id)
        if not dev or dev.deleted_at is not None:
            raise NotFoundException("Biometric device not found.")
        if payload.name is not None:
            dev.name = payload.name.strip()
        if payload.vendor is not None:
            dev.vendor = payload.vendor
        if "location_id" in payload.model_fields_set:
            if payload.location_id is not None:
                loc = await self.db.get(HrmsLocation, payload.location_id)
                if not loc or loc.deleted_at is not None:
                    raise BadRequestException("Referenced office location not found.")
            dev.location_id = payload.location_id
        if payload.direction is not None:
            dev.direction = payload.direction
        if payload.is_door_access is not None:
            dev.is_door_access = payload.is_door_access
        if payload.is_active is not None:
            dev.is_active = payload.is_active
        if payload.timezone is not None:
            dev.timezone = payload.timezone.strip() or "Asia/Kolkata"
        if "notes" in payload.model_fields_set:
            dev.notes = payload.notes
        dev.version = (dev.version or 1) + 1
        await self.db.commit()
        await self.db.refresh(dev)
        return self._to_device_read(dev)

    async def set_device_status(self, device_id: uuid.UUID, is_active: bool) -> BiometricDeviceRead:
        dev = await self.db.get(HrmsBiometricDevice, device_id)
        if not dev or dev.deleted_at is not None:
            raise NotFoundException("Biometric device not found.")
        dev.is_active = is_active
        dev.version = (dev.version or 1) + 1
        await self.db.commit()
        await self.db.refresh(dev)
        return self._to_device_read(dev)

    async def rotate_device_credentials(self, device_id: uuid.UUID) -> BiometricDeviceWithCredentials:
        dev = await self.db.get(HrmsBiometricDevice, device_id)
        if not dev or dev.deleted_at is not None:
            raise NotFoundException("Biometric device not found.")
        api_key, hmac_secret = generate_device_credentials()
        dev.api_key_hash = _hash_api_key(api_key)
        dev.hmac_secret_encrypted = encrypt_hmac_secret(hmac_secret)
        dev.version = (dev.version or 1) + 1
        await self.db.commit()
        await self.db.refresh(dev)
        base = self._to_device_read(dev)
        return BiometricDeviceWithCredentials(**base.model_dump(), api_key=api_key, hmac_secret=hmac_secret)

    async def delete_device(self, device_id: uuid.UUID) -> None:
        dev = await self.db.get(HrmsBiometricDevice, device_id)
        if not dev or dev.deleted_at is not None:
            raise NotFoundException("Biometric device not found.")
        dev.deleted_at = datetime.now(timezone.utc)
        dev.is_active = False
        dev.version = (dev.version or 1) + 1
        await self.db.commit()

    # -----------------------------------------------------------------------
    # Device Authentication (API Key + HMAC-SHA256)
    # -----------------------------------------------------------------------

    async def authenticate_device(
        self,
        api_key: str,
        timestamp_header: str,
        signature_header: str,
        raw_body: bytes,
    ) -> HrmsBiometricDevice:
        if not api_key or not api_key.strip():
            raise UnauthorizedException("Missing X-Device-Key header.")
        key_hash = _hash_api_key(api_key.strip())
        res = await self.db.execute(
            select(HrmsBiometricDevice).where(
                HrmsBiometricDevice.api_key_hash == key_hash,
                HrmsBiometricDevice.deleted_at.is_(None),
            )
        )
        dev = res.scalar_one_or_none()
        if dev is None:
            raise UnauthorizedException("Invalid biometric device API key.")
        if not dev.is_active:
            raise ForbiddenException("Biometric device is disabled.")

        try:
            secret = decrypt_hmac_secret(dev.hmac_secret_encrypted)
        except Exception as exc:
            raise UnauthorizedException("Unable to verify device signing secret.") from exc

        if not verify_device_hmac_signature(secret, timestamp_header, raw_body, signature_header):
            raise UnauthorizedException("Invalid or expired device HMAC signature.")
        return dev

    # -----------------------------------------------------------------------
    # Enrollment CRUD
    # -----------------------------------------------------------------------

    async def list_enrollments(
        self,
        user_id: uuid.UUID | None = None,
        device_id: uuid.UUID | None = None,
    ) -> list[BiometricEnrollmentRead]:
        stmt = select(HrmsEmployeeBiometricEnrollment).where(
            HrmsEmployeeBiometricEnrollment.deleted_at.is_(None)
        )
        if user_id is not None:
            stmt = stmt.where(HrmsEmployeeBiometricEnrollment.user_id == user_id)
        if device_id is not None:
            stmt = stmt.where(HrmsEmployeeBiometricEnrollment.device_id == device_id)
        stmt = stmt.order_by(HrmsEmployeeBiometricEnrollment.created_at.desc())
        rows = list((await self.db.execute(stmt)).scalars().all())
        return [self._to_enrollment_read(r) for r in rows]

    async def create_enrollment(
        self, payload: BiometricEnrollmentCreate, enrolled_by: uuid.UUID
    ) -> BiometricEnrollmentRead:
        user = await self.db.get(User, payload.user_id)
        if not user or user.deleted_at is not None:
            raise NotFoundException("Employee not found.")
        if payload.device_id is not None:
            dev = await self.db.get(HrmsBiometricDevice, payload.device_id)
            if not dev or dev.deleted_at is not None:
                raise BadRequestException("Biometric device not found.")

        dev_uid = payload.device_user_id.strip()
        rfid = payload.rfid_card_no.strip() if payload.rfid_card_no else None

        dup_q = select(HrmsEmployeeBiometricEnrollment).where(
            HrmsEmployeeBiometricEnrollment.deleted_at.is_(None),
            HrmsEmployeeBiometricEnrollment.is_active.is_(True),
            HrmsEmployeeBiometricEnrollment.device_user_id == dev_uid,
            HrmsEmployeeBiometricEnrollment.device_id == payload.device_id
            if payload.device_id is not None
            else HrmsEmployeeBiometricEnrollment.device_id.is_(None),
        )
        if (await self.db.execute(dup_q)).scalar_one_or_none():
            raise ConflictException(f"Device user ID '{dev_uid}' is already enrolled in this scope.")

        enr = HrmsEmployeeBiometricEnrollment(
            user_id=payload.user_id,
            device_id=payload.device_id,
            device_user_id=dev_uid,
            rfid_card_no=rfid,
            mobile_biometric_enabled=payload.mobile_biometric_enabled,
            is_active=payload.is_active,
            enrolled_by=enrolled_by,
            notes=payload.notes,
        )
        self.db.add(enr)
        try:
            await self.db.commit()
            await self.db.refresh(enr)
        except IntegrityError as exc:
            await self.db.rollback()
            raise ConflictException("Employee biometric enrollment conflicts with an existing record.") from exc
        return self._to_enrollment_read(enr)

    async def update_enrollment(
        self, enrollment_id: uuid.UUID, payload: BiometricEnrollmentUpdate
    ) -> BiometricEnrollmentRead:
        enr = await self.db.get(HrmsEmployeeBiometricEnrollment, enrollment_id)
        if not enr or enr.deleted_at is not None:
            raise NotFoundException("Biometric enrollment not found.")
        if payload.device_user_id is not None:
            enr.device_user_id = payload.device_user_id.strip()
        if "rfid_card_no" in payload.model_fields_set:
            enr.rfid_card_no = payload.rfid_card_no.strip() if payload.rfid_card_no else None
        if payload.mobile_biometric_enabled is not None:
            enr.mobile_biometric_enabled = payload.mobile_biometric_enabled
        if payload.is_active is not None:
            enr.is_active = payload.is_active
        if "notes" in payload.model_fields_set:
            enr.notes = payload.notes
        enr.version = (enr.version or 1) + 1
        try:
            await self.db.commit()
            await self.db.refresh(enr)
        except IntegrityError as exc:
            await self.db.rollback()
            raise ConflictException("Device user ID is already assigned to another employee.") from exc
        return self._to_enrollment_read(enr)

    async def delete_enrollment(self, enrollment_id: uuid.UUID) -> None:
        enr = await self.db.get(HrmsEmployeeBiometricEnrollment, enrollment_id)
        if not enr or enr.deleted_at is not None:
            raise NotFoundException("Biometric enrollment not found.")
        enr.deleted_at = datetime.now(timezone.utc)
        enr.is_active = False
        enr.version = (enr.version or 1) + 1
        await self.db.commit()

    async def sync_employee_devices(
        self,
        user_id: uuid.UUID,
        payload: EmployeeBiometricMachinesAssignPayload,
        assigned_by: uuid.UUID,
    ) -> list[BiometricEnrollmentRead]:
        """
        Atomically assign/unassign biometric machines for an employee — mirroring
        ``update_employee_locations`` so admins assign locations & machines in one modal.
        """
        user = await self.db.get(User, user_id)
        if not user or user.deleted_at is not None:
            raise NotFoundException("Employee not found.")

        selected_ids: list[uuid.UUID] = []
        seen: set[uuid.UUID] = set()
        for did in payload.device_ids:
            if did not in seen:
                seen.add(did)
                selected_ids.append(did)

        if selected_ids:
            dev_res = await self.db.execute(
                select(HrmsBiometricDevice).where(
                    HrmsBiometricDevice.id.in_(selected_ids),
                    HrmsBiometricDevice.deleted_at.is_(None),
                )
            )
            found_devs = {d.id: d for d in dev_res.scalars().all()}
            missing = [str(did) for did in selected_ids if did not in found_devs]
            if missing:
                raise BadRequestException(f"One or more biometric devices were not found: {', '.join(missing)}")

        existing_res = await self.db.execute(
            select(HrmsEmployeeBiometricEnrollment).where(
                HrmsEmployeeBiometricEnrollment.user_id == user_id,
                HrmsEmployeeBiometricEnrollment.deleted_at.is_(None),
                HrmsEmployeeBiometricEnrollment.device_id.is_not(None),
            )
        )
        existing_by_device = {e.device_id: e for e in existing_res.scalars().all()}

        # Resolve PIN / device_user_id: explicit -> existing -> employee_code -> short UUID
        existing_pin = next((e.device_user_id for e in existing_by_device.values() if e.device_user_id), None)
        pin = (
            payload.device_user_id.strip()
            if payload.device_user_id and payload.device_user_id.strip()
            else (existing_pin or user.employee_code or f"BIO-{str(user.id)[:6].upper()}")
        )
        rfid_provided = "rfid_card_no" in payload.model_fields_set
        rfid = (
            (payload.rfid_card_no.strip() if payload.rfid_card_no and payload.rfid_card_no.strip() else None)
            if rfid_provided
            else next((e.rfid_card_no for e in existing_by_device.values() if e.rfid_card_no), None)
        )

        # Check conflicts for selected devices before mutating
        for dev_id in selected_ids:
            dup_res = await self.db.execute(
                select(HrmsEmployeeBiometricEnrollment).where(
                    HrmsEmployeeBiometricEnrollment.deleted_at.is_(None),
                    HrmsEmployeeBiometricEnrollment.is_active.is_(True),
                    HrmsEmployeeBiometricEnrollment.device_id == dev_id,
                    HrmsEmployeeBiometricEnrollment.device_user_id == pin,
                    HrmsEmployeeBiometricEnrollment.user_id != user_id,
                )
            )
            if dup_res.scalar_one_or_none() is not None:
                raise ConflictException(
                    f"Device User ID / PIN '{pin}' is already assigned to another employee on the selected machine."
                )

        now = datetime.now(timezone.utc)
        selected_set = set(selected_ids)

        # Soft-delete deselected device enrollments
        for dev_id, enr in existing_by_device.items():
            if dev_id not in selected_set:
                enr.deleted_at = now
                enr.is_active = False
                enr.version = (enr.version or 1) + 1

        # Upsert selected device enrollments
        for dev_id in selected_ids:
            enr = existing_by_device.get(dev_id)
            if enr is not None:
                enr.device_user_id = pin
                if rfid_provided:
                    enr.rfid_card_no = rfid
                enr.is_active = True
                if payload.notes is not None:
                    enr.notes = payload.notes
                enr.version = (enr.version or 1) + 1
            else:
                self.db.add(
                    HrmsEmployeeBiometricEnrollment(
                        user_id=user_id,
                        device_id=dev_id,
                        device_user_id=pin,
                        rfid_card_no=rfid,
                        mobile_biometric_enabled=True,
                        is_active=True,
                        enrolled_by=assigned_by,
                        notes=payload.notes,
                    )
                )

        try:
            await self.db.commit()
        except IntegrityError as exc:
            await self.db.rollback()
            raise ConflictException("Biometric machine assignment conflicts with an existing PIN/mapping.") from exc
        return await self.list_enrollments(user_id=user_id)

    async def simulate_device_event(
        self,
        device_id: uuid.UUID,
        payload: SimulateDeviceEventRequest,
        server_now: datetime | None = None,
    ) -> dict[str, Any]:
        """
        PC testing helper (for machines without physical fingerprint hardware):
        feeds a real event through ``ingest_device_events`` so Attendance, Calendar,
        and the IN/OUT punch log update identically to a real hardware swipe.
        """
        dev = await self.db.get(HrmsBiometricDevice, device_id)
        if not dev or dev.deleted_at is not None:
            raise NotFoundException("Biometric device not found.")
        if not dev.is_active:
            raise BadRequestException("Cannot simulate a punch on a disabled biometric device.")

        user = await self.db.get(User, payload.user_id)
        if not user or user.deleted_at is not None:
            raise NotFoundException("Employee not found.")

        # Prefer active enrollment on this device (or global)
        enr_res = await self.db.execute(
            select(HrmsEmployeeBiometricEnrollment)
            .where(
                HrmsEmployeeBiometricEnrollment.user_id == payload.user_id,
                HrmsEmployeeBiometricEnrollment.deleted_at.is_(None),
                HrmsEmployeeBiometricEnrollment.is_active.is_(True),
                or_(
                    HrmsEmployeeBiometricEnrollment.device_id == device_id,
                    HrmsEmployeeBiometricEnrollment.device_id.is_(None),
                ),
            )
            .order_by(HrmsEmployeeBiometricEnrollment.device_id.is_(None).asc())
        )
        enr = enr_res.scalars().first()
        if enr is None:
            raise BadRequestException(
                f"{user.full_name} is not assigned to '{dev.name}'. "
                "Assign this machine to the employee in Employee Location Assignment first."
            )

        ev_time = payload.event_time or server_now or datetime.now(timezone.utc)
        ev_utc = _to_utc(ev_time)
        batch = DeviceEventBatchRequest(
            events=[
                DeviceEventItem(
                    event_id=f"pc-sim-{uuid.uuid4().hex[:12]}",
                    device_user_id=enr.device_user_id,
                    rfid_card_no=enr.rfid_card_no,
                    event_time=ev_utc,
                    direction=payload.direction,
                    verification_method=payload.verification_method,
                    access_result=payload.access_result,
                    denial_reason=payload.denial_reason,
                    raw_payload={"simulated_pc_test": True},
                )
            ]
        )
        ingest_res = await self.ingest_device_events(dev, batch, server_now=server_now)
        att_date = ev_utc.astimezone(IST).date()
        timeline = await self.get_employee_day_timeline(user.id, att_date)
        return {
            "ingest": ingest_res.model_dump(mode="json"),
            "employee_name": user.full_name,
            "device_name": dev.name,
            "attendance_date": att_date.isoformat(),
            "timeline": timeline.model_dump(mode="json"),
        }

    async def clear_test_logs(
        self,
        target_date: date,
        employee_id: uuid.UUID | None = None,
    ) -> dict[str, Any]:
        """Clear punch logs and daily attendance rows for a date (non-production PC testing reset)."""
        log_stmt = delete(HrmsAttendancePunchLog).where(
            HrmsAttendancePunchLog.attendance_date == target_date
        )
        att_stmt = delete(HrmsAttendance).where(
            HrmsAttendance.attendance_date == target_date
        )
        if employee_id is not None:
            log_stmt = log_stmt.where(HrmsAttendancePunchLog.employee_id == employee_id)
            att_stmt = att_stmt.where(HrmsAttendance.employee_id == employee_id)

        log_res = await self.db.execute(log_stmt)
        att_res = await self.db.execute(att_stmt)
        await self.db.commit()
        return {
            "date": target_date.isoformat(),
            "employee_id": str(employee_id) if employee_id else None,
            "deleted_logs": int(log_res.rowcount or 0),
            "deleted_attendance": int(att_res.rowcount or 0),
        }

    # -----------------------------------------------------------------------
    # Device Heartbeat & Batch Event Ingestion
    # -----------------------------------------------------------------------

    async def record_heartbeat(self, device: HrmsBiometricDevice, payload: DeviceHeartbeatRequest) -> dict[str, Any]:
        now = datetime.now(timezone.utc)
        device.last_heartbeat_at = now
        await self.db.commit()
        return {
            "device_id": str(device.id),
            "status": "OK",
            "server_time": now.isoformat(),
        }

    async def _resolve_enrolled_user(
        self,
        device_id: uuid.UUID,
        device_user_id: str | None,
        rfid_card_no: str | None,
    ) -> User | None:
        filters = []
        if device_user_id and device_user_id.strip():
            filters.append(HrmsEmployeeBiometricEnrollment.device_user_id == device_user_id.strip())
        if rfid_card_no and rfid_card_no.strip():
            filters.append(HrmsEmployeeBiometricEnrollment.rfid_card_no == rfid_card_no.strip())
        if not filters:
            return None

        # Prefer device-specific enrollment over global (device_id IS NULL)
        res = await self.db.execute(
            select(HrmsEmployeeBiometricEnrollment)
            .where(
                HrmsEmployeeBiometricEnrollment.deleted_at.is_(None),
                HrmsEmployeeBiometricEnrollment.is_active.is_(True),
                or_(
                    HrmsEmployeeBiometricEnrollment.device_id == device_id,
                    HrmsEmployeeBiometricEnrollment.device_id.is_(None),
                ),
                or_(*filters),
            )
            .order_by(HrmsEmployeeBiometricEnrollment.device_id.is_(None).asc())
        )
        enr = res.scalars().first()
        if not enr:
            return None
        return await self.db.get(User, enr.user_id)

    async def ingest_device_events(
        self,
        device: HrmsBiometricDevice,
        payload: DeviceEventBatchRequest,
        server_now: datetime | None = None,
    ) -> DeviceEventIngestResult:
        now = _to_utc(server_now or datetime.now(timezone.utc))
        result = DeviceEventIngestResult()
        affected_days: set[tuple[uuid.UUID, date]] = set()

        for ev in payload.events:
            # Idempotency check
            dup_res = await self.db.execute(
                select(HrmsAttendancePunchLog.id).where(
                    HrmsAttendancePunchLog.device_id == device.id,
                    HrmsAttendancePunchLog.device_event_id == ev.event_id,
                )
            )
            if dup_res.scalar_one_or_none() is not None:
                result.duplicates_skipped += 1
                continue

            ev_utc = _to_utc(ev.event_time)
            ev_ist = ev_utc.astimezone(IST)
            att_date = ev_ist.date()
            drift = int((now - ev_utc).total_seconds())

            user = await self._resolve_enrolled_user(device.id, ev.device_user_id, ev.rfid_card_no)
            access_result = ev.access_result
            denial_reason = ev.denial_reason
            emp_id: uuid.UUID | None = None

            if drift < -MAX_EVENT_FUTURE_SECONDS or drift > MAX_EVENT_PAST_SECONDS:
                emp_id = user.id if user is not None else None
                access_result = "DENIED"
                denial_reason = denial_reason or "CLOCK_OUT_OF_RANGE"
            elif user is None:
                access_result = "DENIED"
                denial_reason = denial_reason or "UNENROLLED_USER"
                result.unmatched_users += 1
            elif (
                user.deleted_at is not None
                or not user.is_active
                or user.status != UserStatus.ACTIVE
                or user.employment_status in (EmploymentStatus.TERMINATED, EmploymentStatus.RESIGNED)
            ):
                emp_id = user.id
                access_result = "DENIED"
                denial_reason = denial_reason or "USER_INACTIVE"
            else:
                emp_id = user.id

            direction = device.direction if device.direction in ("IN", "OUT") else ev.direction
            log = HrmsAttendancePunchLog(
                employee_id=emp_id,
                attendance_date=att_date,
                event_time=ev_utc,
                received_at=now,
                direction=direction,
                source="BIOMETRIC_TERMINAL",
                verification_method=ev.verification_method,
                device_id=device.id,
                device_event_id=ev.event_id,
                device_user_id_raw=(ev.device_user_id or ev.rfid_card_no or "").strip() or None,
                access_result=access_result,
                denial_reason=denial_reason,
                location_id=device.location_id,
                clock_drift_seconds=drift,
                raw_payload=ev.raw_payload,
            )
            try:
                async with self.db.begin_nested():
                    self.db.add(log)
                    await self.db.flush()
            except IntegrityError:
                result.duplicates_skipped += 1
                continue

            if access_result == "GRANTED" and emp_id is not None:
                result.accepted += 1
                affected_days.add((emp_id, att_date))
            else:
                result.denied_logged += 1

        device.last_heartbeat_at = now
        device.last_sync_at = now

        # Recompute affected daily attendance rows deterministically
        pol_res = await self.db.execute(select(HrmsAttendancePolicy).limit(1))
        policy = pol_res.scalar_one_or_none()
        for emp_id, att_date in sorted(affected_days, key=lambda x: (str(x[0]), x[1])):
            await _acquire_punch_lock(self.db, emp_id, att_date)
            await recompute_daily_attendance_from_logs(self.db, emp_id, att_date, policy=policy)

        result.affected_days = len(affected_days)
        await self.db.commit()
        return result

    # -----------------------------------------------------------------------
    # Mobile Fingerprint / Face Testing Punch
    # -----------------------------------------------------------------------

    async def record_mobile_biometric_punch(
        self,
        user_id: uuid.UUID,
        payload: MobileBiometricPunchRequest,
        server_now: datetime | None = None,
    ) -> AttendanceRecordRead:
        from app.hrms.attendance_service import HrmsAttendanceService

        att_svc = HrmsAttendanceService(self.db)
        policy = await att_svc.get_policy()

        if not getattr(policy, "allow_mobile_biometric_punch", False):
            raise ForbiddenException(
                "Mobile fingerprint punch is disabled. Enable it in HRMS Attendance Policy for testing or use an assigned office biometric machine / geofence."
            )
        if getattr(policy, "attendance_mode", "BIOMETRIC_OR_GEOFENCE") == "GEOFENCE_ONLY":
            raise BadRequestException("Biometric punch is disabled while attendance mode is GEOFENCE_ONLY.")

        # If an enrollment row exists and explicitly disables mobile biometric, honor it.
        enr_res = await self.db.execute(
            select(HrmsEmployeeBiometricEnrollment).where(
                HrmsEmployeeBiometricEnrollment.user_id == user_id,
                HrmsEmployeeBiometricEnrollment.deleted_at.is_(None),
                HrmsEmployeeBiometricEnrollment.is_active.is_(True),
            )
        )
        enr_rows = list(enr_res.scalars().all())
        if enr_rows and not any(e.mobile_biometric_enabled for e in enr_rows):
            raise ForbiddenException("Mobile biometric punch is disabled for your enrollment.")

        now_utc = _to_utc(server_now or datetime.now(timezone.utc))
        local_dt = now_utc.astimezone(IST)
        today = local_dt.date()

        await _acquire_punch_lock(self.db, user_id, today)

        # Fetch today's existing logs to guard duplicate explicit direction
        existing_res = await self.db.execute(
            select(HrmsAttendancePunchLog)
            .where(
                HrmsAttendancePunchLog.employee_id == user_id,
                HrmsAttendancePunchLog.attendance_date == today,
            )
            .order_by(HrmsAttendancePunchLog.event_time.asc())
        )
        existing_logs = list(existing_res.scalars().all())
        computed_before = compute_punch_sessions(
            existing_logs, debounce_seconds=policy.door_debounce_seconds or 60
        )

        # Determine effective direction
        if payload.direction == "AUTO":
            resolved_req_dir = "OUT" if computed_before.is_currently_in else "IN"
        else:
            resolved_req_dir = payload.direction

        if resolved_req_dir == "IN" and computed_before.is_currently_in:
            raise BadRequestException("Already punched in. Punch out before punching in again.")
        if resolved_req_dir == "OUT" and not computed_before.is_currently_in:
            raise BadRequestException("Cannot punch out without an active punch in.")

        # Attach primary office location ID purely for reference (NO geofence radius block!)
        loc_id: uuid.UUID | None = None
        try:
            primary_office, _ = await att_svc.get_permitted_locations(user_id)
            loc_id = primary_office.id if primary_office else None
        except Exception:
            loc_id = None

        log = HrmsAttendancePunchLog(
            employee_id=user_id,
            attendance_date=today,
            event_time=now_utc,
            received_at=now_utc,
            direction=resolved_req_dir,
            resolved_direction=resolved_req_dir,
            source="MOBILE_BIOMETRIC",
            verification_method=payload.verification_method,
            access_result="GRANTED",
            location_id=loc_id,
            latitude=payload.latitude,
            longitude=payload.longitude,
            accuracy_meters=round(payload.accuracy, 2) if payload.accuracy is not None else None,
            raw_payload={"device_label": payload.device_label} if payload.device_label else None,
        )
        self.db.add(log)
        await self.db.flush()

        await recompute_daily_attendance_from_logs(self.db, user_id, today, policy=policy)
        await self.db.commit()

        rec = await att_svc.get_today_attendance(user_id, today)
        if rec is None:
            raise BadRequestException("Unable to load attendance record after punch.")
        return rec

    # -----------------------------------------------------------------------
    # Timeline & Raw Log Queries + Export
    # -----------------------------------------------------------------------

    async def get_employee_day_timeline(
        self, employee_id: uuid.UUID, target_date: date
    ) -> DailyPunchTimelineRead:
        pol_res = await self.db.execute(select(HrmsAttendancePolicy).limit(1))
        policy = pol_res.scalar_one_or_none()
        debounce = policy.door_debounce_seconds if policy else 60

        logs_res = await self.db.execute(
            select(HrmsAttendancePunchLog)
            .where(
                HrmsAttendancePunchLog.employee_id == employee_id,
                HrmsAttendancePunchLog.attendance_date == target_date,
            )
            .order_by(HrmsAttendancePunchLog.event_time.asc(), HrmsAttendancePunchLog.created_at.asc())
        )
        logs = list(logs_res.scalars().all())
        device_names = {l.device_id: l.device.name for l in logs if l.device_id and l.device}
        computed = compute_punch_sessions(logs, debounce_seconds=debounce, device_names=device_names)

        log_reads = [self._to_log_read(l, computed.resolved_directions.get(l.id)) for l in logs]
        session_reads = [PunchSessionPairRead(**s) for s in computed.sessions]
        return DailyPunchTimelineRead(
            employee_id=employee_id,
            attendance_date=target_date.isoformat(),
            first_in=_to_ist(computed.first_in),
            last_out=_to_ist(computed.last_out),
            total_inside_minutes=computed.total_inside_minutes,
            total_outside_minutes=computed.total_outside_minutes,
            span_minutes=computed.span_minutes,
            punch_count=computed.punch_count,
            has_unpaired_punch=computed.has_unpaired_punch,
            sessions=session_reads,
            logs=log_reads,
        )

    def _to_log_read(
        self,
        log: HrmsAttendancePunchLog,
        resolved_override: tuple[str | None, bool] | None = None,
    ) -> PunchLogRead:
        r_dir = log.resolved_direction
        deb = log.is_debounced
        if resolved_override is not None:
            r_dir = resolved_override[0] if resolved_override[0] is not None else r_dir
            deb = resolved_override[1]
        return PunchLogRead(
            id=log.id,
            employee_id=log.employee_id,
            employee_name=log.employee.full_name if log.employee else None,
            employee_code=log.employee.employee_code if log.employee else None,
            attendance_date=log.attendance_date.isoformat(),
            event_time=_to_ist(log.event_time) or log.event_time,
            received_at=_to_ist(log.received_at) or log.received_at,
            direction=log.direction,
            resolved_direction=r_dir,
            source=log.source,
            verification_method=log.verification_method,
            device_id=log.device_id,
            device_name=log.device.name if log.device else None,
            device_event_id=log.device_event_id,
            device_user_id_raw=log.device_user_id_raw,
            access_result=log.access_result,
            denial_reason=log.denial_reason,
            location_id=log.location_id,
            location_name=log.location.name if log.location else None,
            latitude=log.latitude,
            longitude=log.longitude,
            accuracy_meters=log.accuracy_meters,
            distance_meters=log.distance_meters,
            clock_drift_seconds=log.clock_drift_seconds,
            is_debounced=deb,
        )

    async def list_punch_logs(
        self,
        start_date: date,
        end_date: date,
        employee_id: uuid.UUID | None = None,
        allowed_employee_ids: set[uuid.UUID] | None = None,
        include_unmatched: bool = False,
        limit: int = 500,
    ) -> list[PunchLogRead]:
        stmt = select(HrmsAttendancePunchLog).where(
            HrmsAttendancePunchLog.attendance_date >= start_date,
            HrmsAttendancePunchLog.attendance_date <= end_date,
        )
        if employee_id is not None:
            stmt = stmt.where(HrmsAttendancePunchLog.employee_id == employee_id)
        elif allowed_employee_ids is not None:
            if include_unmatched:
                stmt = stmt.where(
                    or_(
                        HrmsAttendancePunchLog.employee_id.in_(allowed_employee_ids),
                        HrmsAttendancePunchLog.employee_id.is_(None),
                    )
                )
            else:
                stmt = stmt.where(HrmsAttendancePunchLog.employee_id.in_(allowed_employee_ids))
        elif not include_unmatched:
            stmt = stmt.where(HrmsAttendancePunchLog.employee_id.isnot(None))

        stmt = stmt.order_by(
            HrmsAttendancePunchLog.attendance_date.desc(),
            HrmsAttendancePunchLog.event_time.desc(),
        ).limit(max(1, min(limit, 2000)))
        logs = list((await self.db.execute(stmt)).scalars().all())
        return [self._to_log_read(l) for l in logs]

    async def build_punch_logs_excel(
        self,
        start_date: date,
        end_date: date,
        employee_id: uuid.UUID | None = None,
        allowed_employee_ids: set[uuid.UUID] | None = None,
        include_unmatched: bool = False,
    ) -> tuple[bytes, int]:
        logs = await self.list_punch_logs(
            start_date=start_date,
            end_date=end_date,
            employee_id=employee_id,
            allowed_employee_ids=allowed_employee_ids,
            include_unmatched=include_unmatched,
            limit=2000,
        )
        wb = openpyxl.Workbook()
        ws = wb.active
        ws.title = "IN-OUT Punch Logs"
        headers = [
            "Date",
            "Time (IST)",
            "Employee Code",
            "Employee Name",
            "Direction",
            "Resolved",
            "Source",
            "Method",
            "Device",
            "Access Result",
            "Denial Reason",
            "Location",
            "Accuracy (m)",
            "Distance (m)",
            "Debounced",
        ]
        hdr_fill = PatternFill(start_color="1E293B", end_color="1E293B", fill_type="solid")
        hdr_font = Font(name="Calibri", size=10, bold=True, color="FFFFFF")
        for col_idx, h in enumerate(headers, start=1):
            cell = ws.cell(row=1, column=col_idx, value=h)
            cell.fill = hdr_fill
            cell.font = hdr_font
            cell.alignment = Alignment(horizontal="center", vertical="center")
        ws.freeze_panes = "A2"

        for r_idx, l in enumerate(logs, start=2):
            ev_ist = _to_ist(l.event_time) or l.event_time
            row = [
                l.attendance_date,
                ev_ist.strftime("%I:%M:%S %p"),
                l.employee_code or l.device_user_id_raw or "",
                l.employee_name or "Unenrolled / Unknown",
                l.direction,
                l.resolved_direction or "",
                l.source,
                l.verification_method,
                l.device_name or "",
                l.access_result,
                l.denial_reason or "",
                l.location_name or "",
                l.accuracy_meters if l.accuracy_meters is not None else "",
                l.distance_meters if l.distance_meters is not None else "",
                "Yes" if l.is_debounced else "No",
            ]
            for c_idx, val in enumerate(row, start=1):
                ws.cell(row=r_idx, column=c_idx, value=_safe_excel_cell(val))

        for c_idx in range(1, len(headers) + 1):
            ws.column_dimensions[openpyxl.utils.get_column_letter(c_idx)].width = 18

        buf = io.BytesIO()
        wb.save(buf)
        return buf.getvalue(), len(logs)
