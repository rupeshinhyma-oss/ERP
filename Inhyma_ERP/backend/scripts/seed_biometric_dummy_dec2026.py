"""
Seed realistic December 2026 dummy biometric / door-access & geofence attendance
records for all active employees in Inhyma ERP PostgreSQL.

Safe & idempotent:
- Never overwrites existing (employee_id, attendance_date) rows that already have
  attendance or punch-log records (preserves user's manual PC simulator tests).
- Skips Sundays and declared December holidays (e.g., Dec 25 Christmas Day).
- Feeds every generated day through ``recompute_daily_attendance_from_logs`` so
  ``hrms_attendance`` matches ``hrms_attendance_punch_logs`` identically.

Run from ``Inhyma_ERP/backend``:
    python scripts/seed_biometric_dummy_dec2026.py
"""

from __future__ import annotations

import asyncio
import os
import random
import sys
import uuid
from datetime import date, datetime, time, timedelta, timezone

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from sqlalchemy import select
from app.database.engine import get_sessionmaker
from app.hrms.biometric_service import IST, recompute_daily_attendance_from_logs
from app.hrms.models import (
    HrmsAttendance,
    HrmsAttendancePolicy,
    HrmsAttendancePunchLog,
    HrmsBiometricDevice,
    HrmsEmployeeBiometricEnrollment,
    HrmsEmployeeLocation,
    HrmsHoliday,
    HrmsLocation,
)
from app.users.models import User, UserStatus


def ist_to_utc(d: date, hh: int, mm: int, ss: int = 0) -> datetime:
    base_ist = datetime.combine(d, time(0, 0, 0), tzinfo=IST) + timedelta(hours=hh, minutes=mm, seconds=ss)
    return base_ist.astimezone(timezone.utc)


def add_log(
    db,
    *,
    emp_id: uuid.UUID | None,
    d: date,
    ev_utc: datetime,
    direction: str,
    source: str,
    method: str,
    device_id: uuid.UUID | None,
    loc_id: uuid.UUID | None,
    access_result: str = "GRANTED",
    denial_reason: str | None = None,
    device_user_id_raw: str | None = None,
    lat: float | None = None,
    lon: float | None = None,
    accuracy: float | None = None,
    distance: float | None = None,
) -> None:
    db.add(
        HrmsAttendancePunchLog(
            employee_id=emp_id,
            attendance_date=d,
            event_time=ev_utc,
            received_at=ev_utc + timedelta(seconds=1),
            direction=direction,
            source=source,
            verification_method=method,
            device_id=device_id,
            device_event_id=f"seed-dec26-{uuid.uuid4().hex[:14]}",
            device_user_id_raw=device_user_id_raw,
            access_result=access_result,
            denial_reason=denial_reason,
            location_id=loc_id,
            latitude=lat,
            longitude=lon,
            accuracy_meters=accuracy,
            distance_meters=distance,
            raw_payload={"seeded_dummy_dec2026": True},
        )
    )


async def seed() -> None:
    from app.core.config import get_settings

    if get_settings().is_production:
        raise RuntimeError("Refusing to seed December 2026 dummy attendance records in production!")
    rng = random.Random(20261231)
    sm = get_sessionmaker()

    async with sm() as db:
        policy = (await db.execute(select(HrmsAttendancePolicy).limit(1))).scalar_one_or_none()
        if policy is None:
            policy = HrmsAttendancePolicy()
            db.add(policy)
            await db.flush()

        # Fetch active biometric device (prefer 'BOTH' direction)
        devices = list(
            (
                await db.execute(
                    select(HrmsBiometricDevice).where(
                        HrmsBiometricDevice.deleted_at.is_(None),
                        HrmsBiometricDevice.is_active.is_(True),
                    )
                )
            )
            .scalars()
            .all()
        )
        device = next((d for d in devices if d.direction == "BOTH"), devices[0] if devices else None)
        if device is None:
            raise RuntimeError("No active biometric device found. Create one in HRMS Setup first.")

        # Fetch office location (prefer device's assigned location)
        office = await db.get(HrmsLocation, device.location_id) if device.location_id else None
        if office is None:
            office = (
                await db.execute(
                    select(HrmsLocation).where(HrmsLocation.deleted_at.is_(None), HrmsLocation.is_active.is_(True)).limit(1)
                )
            ).scalar_one_or_none()
        if office is None:
            raise RuntimeError("No active office location found.")

        # Fetch users
        all_users = list(
            (await db.execute(select(User).where(User.deleted_at.is_(None)).order_by(User.first_name.asc()))).scalars().all()
        )
        active_users = [u for u in all_users if u.is_active and u.status == UserStatus.ACTIVE]
        suspended_users = [u for u in all_users if not u.is_active or u.status != UserStatus.ACTIVE]

        # Ensure primary location assignment & biometric enrollment for all active users
        pin_map: dict[uuid.UUID, str] = {}
        existing_enrs = list(
            (
                await db.execute(
                    select(HrmsEmployeeBiometricEnrollment).where(
                        HrmsEmployeeBiometricEnrollment.deleted_at.is_(None),
                        HrmsEmployeeBiometricEnrollment.device_id == device.id,
                    )
                )
            )
            .scalars()
            .all()
        )
        enr_by_user = {e.user_id: e for e in existing_enrs}
        existing_elocs = list((await db.execute(select(HrmsEmployeeLocation))).scalars().all())
        eloc_users = {e.user_id for e in existing_elocs}

        for idx, u in enumerate(active_users, start=1):
            if u.id not in eloc_users:
                db.add(HrmsEmployeeLocation(user_id=u.id, location_id=office.id, is_primary=True))
            if u.id in enr_by_user:
                enr = enr_by_user[u.id]
                enr.is_active = True
                pin_map[u.id] = enr.device_user_id
            else:
                slug = (u.employee_code or f"EMP-D{idx:02d}").strip()
                # Avoid PIN collision
                used_pins = set(pin_map.values()) | {e.device_user_id for e in existing_enrs}
                if slug in used_pins:
                    slug = f"EMP-{str(u.id)[:4].upper()}"
                db.add(
                    HrmsEmployeeBiometricEnrollment(
                        user_id=u.id,
                        device_id=device.id,
                        device_user_id=slug,
                        rfid_card_no=f"RFID-{1000 + idx}",
                        mobile_biometric_enabled=True,
                        is_active=True,
                        notes="Seeded for Dec 2026 attendance report demo",
                    )
                )
                pin_map[u.id] = slug
        await db.flush()

        # Holidays in Dec 2026
        dec_holidays = {
            h.holiday_date
            for h in (
                await db.execute(
                    select(HrmsHoliday).where(
                        HrmsHoliday.deleted_at.is_(None),
                        HrmsHoliday.is_active.is_(True),
                        HrmsHoliday.holiday_date >= date(2026, 12, 1),
                        HrmsHoliday.holiday_date <= date(2026, 12, 31),
                    )
                )
            )
            .scalars()
            .all()
        }

        # Existing attendance & punch log dates (preserve!)
        existing_att_keys = {
            (r.employee_id, r.attendance_date)
            for r in (
                await db.execute(
                    select(HrmsAttendance).where(
                        HrmsAttendance.attendance_date >= date(2026, 12, 1),
                        HrmsAttendance.attendance_date <= date(2026, 12, 31),
                    )
                )
            )
            .scalars()
            .all()
        }
        existing_log_keys = {
            (r.employee_id, r.attendance_date)
            for r in (
                await db.execute(
                    select(HrmsAttendancePunchLog).where(
                        HrmsAttendancePunchLog.attendance_date >= date(2026, 12, 1),
                        HrmsAttendancePunchLog.attendance_date <= date(2026, 12, 31),
                        HrmsAttendancePunchLog.employee_id.isnot(None),
                    )
                )
            )
            .scalars()
            .all()
        }
        skip_keys = existing_att_keys | existing_log_keys

        # Check if we already seeded denied logs (idempotency)
        already_has_unmatched = bool(
            (
                await db.execute(
                    select(HrmsAttendancePunchLog.id).where(
                        HrmsAttendancePunchLog.attendance_date >= date(2026, 12, 1),
                        HrmsAttendancePunchLog.attendance_date <= date(2026, 12, 31),
                        HrmsAttendancePunchLog.access_result == "DENIED",
                    ).limit(1)
                )
            ).scalar_one_or_none()
        )

        # Build workdays list (Dec 1 .. Dec 31, 2026, excluding Sundays & holidays)
        workdays: list[date] = []
        for day_num in range(1, 32):
            dt = date(2026, 12, day_num)
            if dt.strftime("%A") == "Sunday" or dt in dec_holidays:
                continue
            workdays.append(dt)

        created_days = 0
        created_logs = 0
        methods = ["FINGERPRINT", "FACE", "RFID"]

        # Define employee-specific absent days so report shows realistic metrics
        absent_map: dict[str, set[date]] = {}
        for u in active_users:
            nm = (u.full_name or "").lower()
            if "rupesh" in nm:
                absent_map[str(u.id)] = {date(2026, 12, 14)}
            elif "user a" in nm:
                absent_map[str(u.id)] = {date(2026, 12, 22)}
            else:
                absent_map[str(u.id)] = set()

        for u_idx, u in enumerate(active_users):
            pin = pin_map[u.id]
            base_method = methods[u_idx % len(methods)]
            u_absents = absent_map.get(str(u.id), set())

            for d_idx, d in enumerate(workdays):
                if (u.id, d) in skip_keys or d in u_absents:
                    continue

                pattern = (d_idx + u_idx * 3) % 12
                day_method = base_method if d_idx % 4 != 0 else methods[(u_idx + d_idx) % len(methods)]

                if pattern == 10:
                    # Pure GPS Geofence fallback day
                    in_h, in_m = 10, rng.randint(20, 38)
                    out_h, out_m = 19, rng.randint(2, 25)
                    add_log(
                        db, emp_id=u.id, d=d, ev_utc=ist_to_utc(d, in_h, in_m),
                        direction="IN", source="GEOFENCE", method="GPS", device_id=None, loc_id=office.id,
                        lat=office.latitude + rng.uniform(-0.00012, 0.00012),
                        lon=office.longitude + rng.uniform(-0.00012, 0.00012),
                        accuracy=round(rng.uniform(8.0, 26.0), 1),
                        distance=round(rng.uniform(12.0, 58.0), 1),
                    )
                    add_log(
                        db, emp_id=u.id, d=d, ev_utc=ist_to_utc(d, out_h, out_m),
                        direction="OUT", source="GEOFENCE", method="GPS", device_id=None, loc_id=office.id,
                        lat=office.latitude + rng.uniform(-0.00012, 0.00012),
                        lon=office.longitude + rng.uniform(-0.00012, 0.00012),
                        accuracy=round(rng.uniform(8.0, 28.0), 1),
                        distance=round(rng.uniform(14.0, 62.0), 1),
                    )
                    created_logs += 2

                elif pattern == 9:
                    # Late arrival + lunch break + evening exit
                    in_h, in_m = 10, rng.randint(52, 59)
                    if rng.random() > 0.5:
                        in_h, in_m = 11, rng.randint(2, 18)
                    l_out_m = rng.randint(5, 18)
                    l_in_m = l_out_m + rng.randint(32, 42)
                    out_m = rng.randint(15, 42)
                    add_log(db, emp_id=u.id, d=d, ev_utc=ist_to_utc(d, in_h, in_m), direction="IN", source="BIOMETRIC_TERMINAL", method=day_method, device_id=device.id, loc_id=office.id, device_user_id_raw=pin)
                    add_log(db, emp_id=u.id, d=d, ev_utc=ist_to_utc(d, 13, l_out_m), direction="OUT", source="BIOMETRIC_TERMINAL", method=day_method, device_id=device.id, loc_id=office.id, device_user_id_raw=pin)
                    add_log(db, emp_id=u.id, d=d, ev_utc=ist_to_utc(d, 13, l_in_m), direction="IN", source="BIOMETRIC_TERMINAL", method=day_method, device_id=device.id, loc_id=office.id, device_user_id_raw=pin)
                    add_log(db, emp_id=u.id, d=d, ev_utc=ist_to_utc(d, 19, out_m), direction="OUT", source="BIOMETRIC_TERMINAL", method=day_method, device_id=device.id, loc_id=office.id, device_user_id_raw=pin)
                    created_logs += 4

                elif pattern == 7:
                    # Half-day (arrived late morning, left afternoon)
                    add_log(db, emp_id=u.id, d=d, ev_utc=ist_to_utc(d, 11, rng.randint(38, 52)), direction="IN", source="BIOMETRIC_TERMINAL", method=day_method, device_id=device.id, loc_id=office.id, device_user_id_raw=pin)
                    add_log(db, emp_id=u.id, d=d, ev_utc=ist_to_utc(d, 15, rng.randint(25, 50)), direction="OUT", source="BIOMETRIC_TERMINAL", method=day_method, device_id=device.id, loc_id=office.id, device_user_id_raw=pin)
                    created_logs += 2

                elif pattern == 5:
                    # Hybrid day: Door IN + lunch break + GPS Geofence final OUT
                    add_log(db, emp_id=u.id, d=d, ev_utc=ist_to_utc(d, 10, rng.randint(18, 34)), direction="IN", source="BIOMETRIC_TERMINAL", method=day_method, device_id=device.id, loc_id=office.id, device_user_id_raw=pin)
                    add_log(db, emp_id=u.id, d=d, ev_utc=ist_to_utc(d, 13, rng.randint(0, 12)), direction="OUT", source="BIOMETRIC_TERMINAL", method=day_method, device_id=device.id, loc_id=office.id, device_user_id_raw=pin)
                    add_log(db, emp_id=u.id, d=d, ev_utc=ist_to_utc(d, 13, rng.randint(40, 52)), direction="IN", source="BIOMETRIC_TERMINAL", method=day_method, device_id=device.id, loc_id=office.id, device_user_id_raw=pin)
                    add_log(
                        db, emp_id=u.id, d=d, ev_utc=ist_to_utc(d, 19, rng.randint(5, 22)),
                        direction="OUT", source="GEOFENCE", method="GPS", device_id=None, loc_id=office.id,
                        lat=office.latitude + rng.uniform(-0.0001, 0.0001),
                        lon=office.longitude + rng.uniform(-0.0001, 0.0001),
                        accuracy=round(rng.uniform(9.0, 22.0), 1),
                        distance=round(rng.uniform(15.0, 55.0), 1),
                    )
                    created_logs += 4

                elif pattern in (2, 6):
                    # Busy door day: Morning IN + Lunch OUT/IN + Afternoon Tea Break OUT/IN + Evening OUT (6 swipes!)
                    in_m = rng.randint(16, 32)
                    l_out_m = rng.randint(0, 10)
                    l_in_m = l_out_m + rng.randint(36, 46)
                    t_out_m = rng.randint(10, 22)
                    t_in_m = t_out_m + rng.randint(15, 24)
                    out_m = rng.randint(8, 30)
                    add_log(db, emp_id=u.id, d=d, ev_utc=ist_to_utc(d, 10, in_m), direction="IN", source="BIOMETRIC_TERMINAL", method=day_method, device_id=device.id, loc_id=office.id, device_user_id_raw=pin)
                    # On pattern 2 add a realistic accidental double-tap (debounced!)
                    if pattern == 2:
                        add_log(db, emp_id=u.id, d=d, ev_utc=ist_to_utc(d, 10, in_m, 18), direction="IN", source="BIOMETRIC_TERMINAL", method=day_method, device_id=device.id, loc_id=office.id, device_user_id_raw=pin)
                        created_logs += 1
                    add_log(db, emp_id=u.id, d=d, ev_utc=ist_to_utc(d, 13, l_out_m), direction="OUT", source="BIOMETRIC_TERMINAL", method=day_method, device_id=device.id, loc_id=office.id, device_user_id_raw=pin)
                    add_log(db, emp_id=u.id, d=d, ev_utc=ist_to_utc(d, 13, l_in_m), direction="IN", source="BIOMETRIC_TERMINAL", method=day_method, device_id=device.id, loc_id=office.id, device_user_id_raw=pin)
                    add_log(db, emp_id=u.id, d=d, ev_utc=ist_to_utc(d, 16, t_out_m), direction="OUT", source="BIOMETRIC_TERMINAL", method=day_method, device_id=device.id, loc_id=office.id, device_user_id_raw=pin)
                    add_log(db, emp_id=u.id, d=d, ev_utc=ist_to_utc(d, 16, t_in_m), direction="IN", source="BIOMETRIC_TERMINAL", method=day_method, device_id=device.id, loc_id=office.id, device_user_id_raw=pin)
                    add_log(db, emp_id=u.id, d=d, ev_utc=ist_to_utc(d, 19, out_m), direction="OUT", source="BIOMETRIC_TERMINAL", method=day_method, device_id=device.id, loc_id=office.id, device_user_id_raw=pin)
                    created_logs += 6

                else:
                    # Standard full door day: Morning IN + Lunch OUT/IN + Evening OUT (4 swipes)
                    in_m = rng.randint(18, 40)
                    l_out_m = rng.randint(0, 12)
                    l_in_m = l_out_m + rng.randint(35, 48)
                    out_m = rng.randint(2, 26)
                    add_log(db, emp_id=u.id, d=d, ev_utc=ist_to_utc(d, 10, in_m), direction="IN", source="BIOMETRIC_TERMINAL", method=day_method, device_id=device.id, loc_id=office.id, device_user_id_raw=pin)
                    add_log(db, emp_id=u.id, d=d, ev_utc=ist_to_utc(d, 13, l_out_m), direction="OUT", source="BIOMETRIC_TERMINAL", method=day_method, device_id=device.id, loc_id=office.id, device_user_id_raw=pin)
                    add_log(db, emp_id=u.id, d=d, ev_utc=ist_to_utc(d, 13, l_in_m), direction="IN", source="BIOMETRIC_TERMINAL", method=day_method, device_id=device.id, loc_id=office.id, device_user_id_raw=pin)
                    add_log(db, emp_id=u.id, d=d, ev_utc=ist_to_utc(d, 19, out_m), direction="OUT", source="BIOMETRIC_TERMINAL", method=day_method, device_id=device.id, loc_id=office.id, device_user_id_raw=pin)
                    created_logs += 4

                await db.flush()
                await recompute_daily_attendance_from_logs(db, u.id, d, policy=policy)
                created_days += 1

        # Add realistic DENIED access attempts once for security / door-access audit log
        if not already_has_unmatched:
            if suspended_users:
                su = suspended_users[0]
                for denied_day in (date(2026, 12, 10), date(2026, 12, 21)):
                    add_log(
                        db, emp_id=su.id, d=denied_day, ev_utc=ist_to_utc(denied_day, 10, 40, 12),
                        direction="IN", source="BIOMETRIC_TERMINAL", method="RFID", device_id=device.id,
                        loc_id=office.id, access_result="DENIED", denial_reason="USER_INACTIVE",
                        device_user_id_raw="EMP-SUSP",
                    )
                    created_logs += 1

            add_log(
                db, emp_id=None, d=date(2026, 12, 18), ev_utc=ist_to_utc(date(2026, 12, 18), 11, 22, 5),
                direction="IN", source="BIOMETRIC_TERMINAL", method="RFID", device_id=device.id,
                loc_id=office.id, access_result="DENIED", denial_reason="UNENROLLED_USER",
                device_user_id_raw="CARD-9999",
            )
            created_logs += 1

            # Retry scenario: one invalid fingerprint denied for second employee
            if len(active_users) >= 2:
                emp2 = active_users[1]
                add_log(
                    db, emp_id=emp2.id, d=date(2026, 12, 16), ev_utc=ist_to_utc(date(2026, 12, 16), 10, 21, 5),
                    direction="IN", source="BIOMETRIC_TERMINAL", method="FINGERPRINT", device_id=device.id,
                    loc_id=office.id, access_result="DENIED", denial_reason="INVALID_FINGERPRINT",
                    device_user_id_raw=pin_map[emp2.id],
                )
                created_logs += 1

        await db.commit()
        print(f"SEED_OK: device='{device.name}', office='{office.name}', active_employees={len(active_users)}, created_days={created_days}, created_logs={created_logs}")


async def purge() -> None:
    """Remove only rows created by this Dec 2026 dummy seed script (safe in non-prod)."""
    from sqlalchemy import delete
    from app.core.config import get_settings

    if get_settings().is_production:
        raise RuntimeError("Refusing to purge dummy records in production!")
    sm = get_sessionmaker()
    async with sm() as db:
        seeded_logs = list(
            (
                await db.execute(
                    select(HrmsAttendancePunchLog).where(
                        HrmsAttendancePunchLog.device_event_id.like("seed-dec26-%")
                    )
                )
            )
            .scalars()
            .all()
        )
        affected = {(l.employee_id, l.attendance_date) for l in seeded_logs if l.employee_id is not None}
        await db.execute(
            delete(HrmsAttendancePunchLog).where(HrmsAttendancePunchLog.device_event_id.like("seed-dec26-%"))
        )
        deleted_att = 0
        for emp_id, att_date in affected:
            remaining = (
                await db.execute(
                    select(HrmsAttendancePunchLog.id).where(
                        HrmsAttendancePunchLog.employee_id == emp_id,
                        HrmsAttendancePunchLog.attendance_date == att_date,
                    ).limit(1)
                )
            ).scalar_one_or_none()
            if remaining is None:
                res = await db.execute(
                    delete(HrmsAttendance).where(
                        HrmsAttendance.employee_id == emp_id,
                        HrmsAttendance.attendance_date == att_date,
                    )
                )
                deleted_att += int(res.rowcount or 0)
        await db.commit()
        print(f"PURGE_OK: deleted_logs={len(seeded_logs)}, deleted_attendance={deleted_att}")


if __name__ == "__main__":
    if "--purge" in sys.argv:
        asyncio.run(purge())
    else:
        asyncio.run(seed())
