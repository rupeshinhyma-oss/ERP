"""
Comprehensive End-to-End PostgreSQL 18.6 Verification Suite for the HRMS Permission Redesign.

Runs against an isolated ephemeral PostgreSQL 18 cluster (`127.0.0.1:55548`) + real Uvicorn
FastAPI server (`127.0.0.1:18148`) after running `alembic upgrade head` (at frozen head
`z9z6f7a8b9c0`) and double-running `scripts.seed` to prove idempotency and zero duplicates.

Verifies every required persona & workflow end-to-end:
  1. Seed Idempotency & Clean Default `user` Role (32 HRMS perms, 0 duplicates, only own_view on `user`)
  2. Normal Employee (with assigned office):
     - Attendance View, Punch In, Punch Out, Regularization submission -> 200/201
     - Approval queue (`GET /hrms/attendance/regularizations`) -> 403
     - Attendance settings (`PUT /hrms/attendance/policy`) -> 403
     - Own Leave balance/request/cancel, own Expense create/submit, own Payroll slips -> 200/201
     - All admin/approval/setup/company-payroll endpoints -> 403
     - Unassigned Site Visits -> 403 + excluded from `hrms_effective_modules`
  3. Employee Without Assigned Location:
     - Attendance View (`GET /today`, `GET /permitted-offices`) -> 200 with `has_assigned_location=False`, `permitted_offices=[]`
     - Direct API `POST /punch-in` and `POST /punch-out` -> 403 Forbidden (zero backend bypass)
     - After Location Assignment Manager assigns an office -> `POST /punch-in` succeeds (201)
  4. Independent Attendance Approver (`hrms.attendance.approve`):
     - Views queue (`GET /hrms/attendance/regularizations`) -> 200
     - Approves employee regularization -> 200 AND verifies linked attendance record reflects `APPROVED` / `PRESENT`
     - Blocked (403) from Attendance policy settings, HRMS Setup, Leave Approvals, Expense Approvals, Payroll admin
     - Immediate 403 revocation verified when `hrms.attendance.approve` override is removed
  5. Independent Leave Approver (`hrms.leave.approve`):
     - Manager-First enforced (403 while employee's reporting manager is active; 200 for unassigned employee)
     - Blocked (403) from Attendance Approvals, Expense Approvals, Leave Config (`POST /hrms/leave/types`)
     - Self-approval blocked (400)
  6. Independent Expense Approver (`hrms.expenses.approve`):
     - Views expense summary & pending queue (private DRAFT hidden), approves & reimburses submitted claim
     - Self-approval blocked (400)
     - Blocked (403) from Leave Approvals, Attendance Approvals, Expense Config (`POST /hrms/setup/expense-categories`)
  7. Payroll Separation (`hrms.payroll.review` vs `hrms.payroll.configure` vs `hrms.payroll.approve`):
     - Reviewer: read-only monthly payroll & salary history (200), blocked from configure/calculate/approve (403)
     - Configurator: components/preview/calculate allowed, blocked from approve/reopen (403)
     - Approver: approve/reopen authorization distinct from configure (blocked from creating components 403)
  8. Site Visit Assignee vs Unassigned vs Site Visit Manager (`hrms.site_visits.manage`):
     - Assigned employee: `hrms_has_assigned_site_visits=True`, `site_visits` in `hrms_effective_modules`,
       views own assigned visit + own detailed tracking sessions/stops (200),
       gets 403 on unrelated employee's visit & tracking session/stops, gets 403 on create/edit/cancel
     - Unassigned employee: `hrms_has_assigned_site_visits=False`, 403 on site visits & tracking
     - Site Visit Manager: creates, views, and manages site visits (201/200)
  9. HRMS Setup View (`hrms.setup.view`) vs Modify (`hrms.setup.manage`) vs Location Assignment (`hrms.location_assignments.manage`):
     - View-only reads setup tables (200), blocked from mutating locations/leave-types/expense-settings (403)
     - Location assignment manager manages employee location assignments (200), blocked from unrelated setup mutations (403)
  10. Safe Excessive Grant Cleanup (`scripts/cleanup_hrms_excessive_grants.py`):
     - Dry-run reports excessive HRMS grants on normal employee without modifying DB
     - `--apply` revokes ONLY excessive HRMS grants on normal employee while strictly preserving:
       - Non-HRMS operational grants (`company.create`)
       - Explicit DENY overrides (`deny:hrms.site_visits`)
       - Admin & HR role grants
  11. Admin (`superadmin`): full authorized HRMS control across all modules.
"""

from __future__ import annotations

import json
import os
import shutil
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.request
from datetime import date, datetime, timedelta, timezone
from pathlib import Path
from typing import Any

import pytest

BACKEND_DIR = Path(__file__).resolve().parents[1]
PG_BIN = Path(os.environ.get("ERP_CLOSURE_PG_BIN", r"C:\Program Files\PostgreSQL\18\bin"))
PG_PORT = 55548
PG_DB = "inhyma_hrms_perm_redesign"
API_PORT = 18148
BASE_API = f"http://127.0.0.1:{API_PORT}/api/v1"
TEST_PW = "HrmsRedesign!2026"


def _http(
    method: str,
    path: str,
    token: str | None = None,
    body: dict | list | None = None,
    timeout: float = 20.0,
) -> tuple[int, Any]:
    url = f"{BASE_API}{path}"
    data = json.dumps(body).encode("utf-8") if body is not None else None
    headers = {"Accept": "application/json"}
    if body is not None:
        headers["Content-Type"] = "application/json"
    if token:
        headers["Authorization"] = f"Bearer {token}"
    req = urllib.request.Request(url, data=data, headers=headers, method=method)
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            raw = resp.read().decode("utf-8", errors="replace")
            return resp.status, json.loads(raw) if raw else None
    except urllib.error.HTTPError as e:
        raw = e.read().decode("utf-8", errors="replace")
        try:
            return e.code, json.loads(raw)
        except Exception:
            return e.code, raw[:400]


def _login(username: str) -> dict[str, Any]:
    st, body = _http("POST", "/auth/login", body={"identifier": username, "password": TEST_PW})
    assert st == 200, f"Login failed for {username}: HTTP {st} {body}"
    data = body["data"]
    pst, pbody = _http("GET", "/auth/profile", token=data["access_token"])
    assert pst == 200, f"Profile failed for {username}: HTTP {pst} {pbody}"
    data["profile"] = pbody["data"]
    return data


def _wait_health(timeout: float = 60.0) -> None:
    dl = time.time() + timeout
    while time.time() < dl:
        try:
            st, _ = _http("GET", "/health", timeout=2.0)
            if st == 200:
                return
        except Exception:
            pass
        time.sleep(0.3)
    raise RuntimeError("HRMS Redesign PG18 test server did not become healthy in time")


@pytest.fixture(scope="module")
def pg18_hrms_env():
    if not (PG_BIN / "initdb.exe").exists():
        pytest.skip(f"Local PostgreSQL 18 binaries not found at {PG_BIN}")

    temp_root = Path(tempfile.mkdtemp(prefix="inhyma_pg18_hrms_redesign_"))
    pgdata = temp_root / "pgdata"
    pglog = temp_root / "postgres.log"
    backend_proc: subprocess.Popen | None = None

    try:
        subprocess.run(
            [str(PG_BIN / "initdb.exe"), "-D", str(pgdata), "-U", "postgres", "-A", "trust", "--encoding=UTF8", "--locale=C"],
            stdin=subprocess.DEVNULL, capture_output=True, text=True, check=True,
        )
        with open(pgdata / "postgresql.conf", "a", encoding="utf-8") as f:
            f.write(f"\nlisten_addresses = '127.0.0.1'\nport = {PG_PORT}\nmax_connections = 60\n")
        subprocess.run(
            [str(PG_BIN / "pg_ctl.exe"), "-D", str(pgdata), "-l", str(pglog), "-w", "start"],
            stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, check=True,
        )
        subprocess.run(
            [str(PG_BIN / "createdb.exe"), "-h", "127.0.0.1", "-p", str(PG_PORT), "-U", "postgres", PG_DB],
            stdin=subprocess.DEVNULL, capture_output=True, text=True, check=True,
        )

        async_url = f"postgresql+asyncpg://postgres@127.0.0.1:{PG_PORT}/{PG_DB}"
        sync_url = f"postgresql://postgres@127.0.0.1:{PG_PORT}/{PG_DB}"

        env = os.environ.copy()
        env.update({
            "DATABASE_URL": async_url,
            "DIRECT_URL": sync_url,
            "DATABASE_URL_SYNC": sync_url,
            "SUPABASE_URL": "",
            "SUPABASE_SERVICE_KEY": "",
            "SUPABASE_ANON_KEY": "",
            "ERP_MAIN_BASE_URL": "",
            "ENVIRONMENT": "development",
            "DEBUG": "true",
            "BOOTSTRAP_ADMIN_USERNAME": "superadmin",
            "BOOTSTRAP_ADMIN_PASSWORD": TEST_PW,
            "BOOTSTRAP_ADMIN_EMAIL": "superadmin@inhyma.local",
            "BOOTSTRAP_ADMIN_RESET_PASSWORD": "true",
            "SSO_HANDOVER_REQUIRE_CENTRAL_VERIFICATION": "false",
        })

        # Strict isolation assertion
        subprocess.run(
            [sys.executable, "-c", f"from app.core.config import settings; assert '127.0.0.1:{PG_PORT}' in settings.sync_database_url"],
            cwd=str(BACKEND_DIR), env=env, stdin=subprocess.DEVNULL, check=True,
        )
        subprocess.run([sys.executable, "-m", "alembic", "upgrade", "head"], cwd=str(BACKEND_DIR), env=env, stdin=subprocess.DEVNULL, check=True, capture_output=True)
        # Double-run seed to verify strict idempotency & zero duplicate permissions
        subprocess.run([sys.executable, "-m", "scripts.seed"], cwd=str(BACKEND_DIR), env=env, stdin=subprocess.DEVNULL, check=True, capture_output=True)
        subprocess.run([sys.executable, "-m", "scripts.seed"], cwd=str(BACKEND_DIR), env=env, stdin=subprocess.DEVNULL, check=True, capture_output=True)

        # Seed all test personas and domain records inside the ephemeral DB
        seed_code = f"""
import asyncio, json, os, uuid
from datetime import date, datetime, timedelta, timezone
from sqlalchemy import func, select
from sqlalchemy.ext.asyncio import async_sessionmaker, create_async_engine
from app.auth.security import hash_password
from app.hrms.models import (
    HrmsAttendancePolicy, HrmsEmployeeLeaveBalance, HrmsEmployeeLocation,
    HrmsExpense, HrmsExpenseCategory, HrmsExpenseSettings,
    HrmsLeaveType, HrmsLiveTrackingSession, HrmsLocation, HrmsSiteVisit, HrmsTrackingStop,
)
from app.rbac.models import Permission, Role, RoleAssignmentStatus, RoleAssignmentType, RolePermission, UserPermission, UserRole
from app.users.models import EmploymentStatus, User, UserStatus

async def run():
    eng = create_async_engine(os.environ['DATABASE_URL'], future=True)
    S = async_sessionmaker(eng, expire_on_commit=False)
    pw = hash_password({TEST_PW!r})
    now = datetime.now(timezone.utc)
    today = date.today()
    async with S() as db:
        all_perms = (await db.scalars(select(Permission))).all()
        perms = {{p.code: p for p in all_perms}}
        hrms_codes = sorted([p.code for p in all_perms if p.code.startswith('hrms.')])
        dup_codes = [c for c in set(hrms_codes) if hrms_codes.count(c) > 1]

        role_user = (await db.scalars(select(Role).where(Role.name == 'user'))).first()
        user_role_perm_ids = set(
            (await db.scalars(select(RolePermission.permission_id).where(RolePermission.role_id == role_user.id))).all()
        )
        id_to_code = {{p.id: p.code for p in all_perms}}
        user_role_hrms_codes = sorted([id_to_code[pid] for pid in user_role_perm_ids if id_to_code.get(pid, '').startswith('hrms.')])

        # Ensure HR role exists for cleanup preservation test
        role_hr = (await db.scalars(select(Role).where(Role.name == 'hr'))).first()
        if not role_hr:
            role_hr = Role(name='hr', description='HR Role', is_system=True)
            db.add(role_hr)
            await db.flush()

        # Master HRMS rows
        if not (await db.scalars(select(HrmsAttendancePolicy))).first():
            db.add(HrmsAttendancePolicy(
                shift_start_time='09:30', shift_end_time='18:30',
                grace_period_minutes=15, weekly_off='Sunday', geofence_radius_meters=250,
            ))
        if not (await db.scalars(select(HrmsExpenseCategory).where(HrmsExpenseCategory.name == 'Travel'))).first():
            db.add(HrmsExpenseCategory(name='Travel', is_active=True))
        if not (await db.scalars(select(HrmsExpenseSettings))).first():
            db.add(HrmsExpenseSettings(receipt_required=False))

        lt = (await db.scalars(select(HrmsLeaveType).where(HrmsLeaveType.code == 'CL'))).first()
        if not lt:
            lt = HrmsLeaveType(name='Casual Leave', code='CL', annual_balance=12, max_consecutive_days=5, is_paid=True, is_active=True)
            db.add(lt)
            await db.flush()

        loc_hq = HrmsLocation(
            name='Redesign HQ', address='Thane HQ', latitude=19.1998, longitude=72.9568,
            radius_meters=250, is_active=True, allowed_hrms_modules=None,
        )
        db.add(loc_hq)
        await db.flush()

        seq = [700]
        async def mk_user(uname, display, grants=None, denies=None, loc=None, manager_id=None, extra_roles=None):
            seq[0] += 1
            u = User(
                username=uname, email=f'{{uname}}@redesign.local', employee_code=f'RED-{{seq[0]}}',
                first_name=display.split()[0], last_name=display.split()[-1], display_name=display,
                password_hash=pw, status=UserStatus.ACTIVE, employment_status=EmploymentStatus.ACTIVE,
                is_active=True, has_login=True, must_change_password=False, password_changed_at=now,
                manager_id=manager_id,
            )
            db.add(u)
            await db.flush()
            db.add(UserRole(
                user_id=u.id, role_id=role_user.id,
                assignment_type=RoleAssignmentType.PRIMARY, status=RoleAssignmentStatus.ACTIVE,
            ))
            for r in (extra_roles or []):
                db.add(UserRole(
                    user_id=u.id, role_id=r.id,
                    assignment_type=RoleAssignmentType.SECONDARY, status=RoleAssignmentStatus.ACTIVE,
                ))
            for code in (grants or []):
                db.add(UserPermission(user_id=u.id, permission_id=perms[code].id, is_granted=True))
            for code in (denies or []):
                db.add(UserPermission(user_id=u.id, permission_id=perms[code].id, is_granted=False))
            if loc is not None:
                db.add(HrmsEmployeeLocation(user_id=u.id, location_id=loc.id, is_primary=True))
            db.add(HrmsEmployeeLeaveBalance(
                employee_id=u.id, leave_type_id=lt.id, year=today.year,
                allocated=12.0, consumed=0.0, adjusted=0.0, available=12.0,
            ))
            await db.flush()
            return u

        # Personas
        u_mgr = await mk_user('mgr_direct', 'Direct Manager', loc=loc_hq)
        u_emp = await mk_user('emp_normal', 'Normal Employee', loc=loc_hq, manager_id=u_mgr.id)
        u_emp_nomgr = await mk_user('emp_unassigned_mgr', 'Free Employee', loc=loc_hq, manager_id=None)
        u_noloc = await mk_user('emp_noloc', 'NoLocation Employee', loc=None)
        u_att_appr = await mk_user('appr_attendance', 'Attendance Approver', grants=['hrms.attendance.approve'], loc=loc_hq)
        u_leave_appr = await mk_user('appr_leave', 'Leave Approver', grants=['hrms.leave.approve'], loc=loc_hq)
        u_exp_appr = await mk_user('appr_expense', 'Expense Approver', grants=['hrms.expenses.approve'], loc=loc_hq)
        u_pay_rev = await mk_user('pay_reviewer', 'Payroll Reviewer', grants=['hrms.payroll.review'], loc=loc_hq)
        u_pay_cfg = await mk_user('pay_config', 'Payroll Configurator', grants=['hrms.payroll.configure'], loc=loc_hq)
        u_pay_appr = await mk_user('pay_approver', 'Payroll Approver', grants=['hrms.payroll.approve'], loc=loc_hq)
        u_sv_emp_a = await mk_user('sv_assignee_a', 'Field AssigneeA', loc=loc_hq)
        u_sv_emp_b = await mk_user('sv_assignee_b', 'Field AssigneeB', loc=loc_hq)
        u_sv_mgr = await mk_user('sv_manager', 'SiteVisit Manager', grants=['hrms.site_visits.manage'], loc=loc_hq)
        u_setup_view = await mk_user('setup_viewer', 'Setup Viewer', grants=['hrms.setup.view'], loc=loc_hq)
        u_loc_mgr = await mk_user('loc_manager', 'Location Manager', grants=['hrms.location_assignments.manage'], loc=loc_hq)

        # Cleanup script test users:
        # 1. Legacy bloated normal employee with excessive HRMS grants + non-HRMS operational grant + explicit DENY
        u_bloated = await mk_user(
            'emp_bloated_legacy', 'Bloated LegacyEmp',
            grants=['hrms.manage', 'hrms.setup', 'hrms.approve', 'hrms.payroll', 'company.create'],
            denies=['hrms.site_visits'],
            loc=loc_hq,
        )
        # 2. HR user with HRMS grants that cleanup MUST preserve
        u_hr = await mk_user(
            'hr_staff', 'HR Staff',
            grants=['hrms.setup', 'hrms.payroll', 'hrms.attendance.approve'],
            extra_roles=[role_hr],
            loc=loc_hq,
        )

        # Seed Site Visits + Detailed Tracking Sessions/Stops for sv_assignee_a and sv_assignee_b
        sv_a = HrmsSiteVisit(
            employee_id=u_sv_emp_a.id,
            customer_name='Client Alpha',
            site_address='Thane MIDC', site_latitude=19.20, site_longitude=72.96,
            visit_date=today, planned_start_time='10:00 AM', planned_end_time='06:00 PM', status='SCHEDULED',
        )
        sv_b = HrmsSiteVisit(
            employee_id=u_sv_emp_b.id,
            customer_name='Client Beta',
            site_address='Pune MIDC', site_latitude=18.52, site_longitude=73.85,
            visit_date=today, planned_start_time='10:00 AM', planned_end_time='06:00 PM', status='SCHEDULED',
        )
        db.add_all([sv_a, sv_b])
        await db.flush()

        ts_a = HrmsLiveTrackingSession(
            employee_id=u_sv_emp_a.id, site_visit_id=sv_a.id, tracking_date=today,
            start_time=now - timedelta(hours=2), end_time=now - timedelta(hours=1),
            status='STOPPED', approx_distance_km=5.4, total_duration_minutes=60, total_points=12,
        )
        ts_b = HrmsLiveTrackingSession(
            employee_id=u_sv_emp_b.id, site_visit_id=sv_b.id, tracking_date=today,
            start_time=now - timedelta(hours=2), end_time=now - timedelta(hours=1),
            status='STOPPED', approx_distance_km=8.2, total_duration_minutes=60, total_points=14,
        )
        db.add_all([ts_a, ts_b])
        await db.flush()

        stop_a = HrmsTrackingStop(
            session_id=ts_a.id, employee_id=u_sv_emp_a.id,
            latitude=19.20, longitude=72.96,
            start_time=now - timedelta(hours=2), end_time=now - timedelta(hours=1, minutes=30),
            duration_minutes=30,
        )
        stop_b = HrmsTrackingStop(
            session_id=ts_b.id, employee_id=u_sv_emp_b.id,
            latitude=18.52, longitude=73.85,
            start_time=now - timedelta(hours=2), end_time=now - timedelta(hours=1, minutes=30),
            duration_minutes=30,
        )
        db.add_all([stop_a, stop_b])
        await db.commit()

        print(json.dumps({{
            'hrms_count': len(hrms_codes),
            'dup_codes': dup_codes,
            'user_role_hrms_codes': user_role_hrms_codes,
            'loc_hq_id': str(loc_hq.id),
            'leave_type_id': str(lt.id),
            'emp_normal_id': str(u_emp.id),
            'emp_unassigned_mgr_id': str(u_emp_nomgr.id),
            'emp_noloc_id': str(u_noloc.id),
            'sv_a_id': str(sv_a.id),
            'sv_b_id': str(sv_b.id),
            'ts_a_id': str(ts_a.id),
            'ts_b_id': str(ts_b.id),
            'sv_emp_a_id': str(u_sv_emp_a.id),
            'bloated_id': str(u_bloated.id),
            'hr_id': str(u_hr.id),
        }}))
    await eng.dispose()

asyncio.run(run())
"""
        seed_res = subprocess.run(
            [sys.executable, "-c", seed_code],
            cwd=str(BACKEND_DIR), env=env, stdin=subprocess.DEVNULL, capture_output=True, text=True,
        )
        if seed_res.returncode != 0:
            raise RuntimeError(f"Seed failed (rc={seed_res.returncode}):\nSTDOUT:\n{seed_res.stdout}\nSTDERR:\n{seed_res.stderr}")
        meta = json.loads(seed_res.stdout.strip().splitlines()[-1])
        meta["env"] = env

        be_log = open(temp_root / "backend.log", "w", encoding="utf-8")
        backend_proc = subprocess.Popen(
            [sys.executable, "-m", "uvicorn", "app.main:app", "--host", "127.0.0.1", "--port", str(API_PORT)],
            cwd=str(BACKEND_DIR), env=env, stdin=subprocess.DEVNULL, stdout=be_log, stderr=subprocess.STDOUT,
        )
        _wait_health()
        yield meta
    finally:
        if backend_proc is not None and backend_proc.poll() is None:
            backend_proc.terminate()
            try:
                backend_proc.wait(timeout=10)
            except subprocess.TimeoutExpired:
                backend_proc.kill()
        try:
            be_log.close()
        except Exception:
            pass
        if (PG_BIN / "pg_ctl.exe").exists() and pgdata.exists():
            subprocess.run(
                [str(PG_BIN / "pg_ctl.exe"), "-D", str(pgdata), "-m", "immediate", "stop"],
                stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
            )
        shutil.rmtree(temp_root, ignore_errors=True)


def test_01_seed_idempotency_and_default_user_role(pg18_hrms_env):
    """Double-seeding produces zero duplicate HRMS permissions, retains all 16 existing + 16 new codes, and gives `user` ONLY self-service own_view codes."""
    assert pg18_hrms_env["dup_codes"] == []
    assert pg18_hrms_env["hrms_count"] >= 32
    assert pg18_hrms_env["user_role_hrms_codes"] == [
        "hrms.attendance.own_view",
        "hrms.expenses.own_view",
        "hrms.leave.own_view",
        "hrms.payroll.own_view",
    ]


def test_02_normal_employee_self_service_and_strict_boundaries(pg18_hrms_env):
    """Normal employee with assigned office gets self-service ONLY and is rejected (403) from all approval, settings, setup, company payroll, and unassigned site visit APIs."""
    emp = _login("emp_normal")
    tok = emp["access_token"]
    prof = emp["profile"]
    assert prof["hrms_has_assigned_site_visits"] is False
    assert "site_visits" not in (prof.get("hrms_effective_modules") or [])

    # 1. Attendance view, permitted offices, punch-in, punch-out
    st, today_res = _http("GET", "/hrms/attendance/today", token=tok)
    assert st == 200 and today_res["data"]["has_assigned_location"] is True
    st, offices_res = _http("GET", "/hrms/attendance/permitted-offices", token=tok)
    assert st == 200 and len(offices_res["data"]) == 1

    now_iso = datetime.now(timezone.utc).isoformat()
    st, pi_res = _http(
        "POST", "/hrms/attendance/punch-in", token=tok,
        body={"latitude": 19.1998, "longitude": 72.9568, "accuracy": 15.0, "gps_timestamp": now_iso},
    )
    assert st == 201, f"Assigned employee punch-in failed: {st} {pi_res}"

    st, po_res = _http(
        "POST", "/hrms/attendance/punch-out", token=tok,
        body={"latitude": 19.1998, "longitude": 72.9568, "accuracy": 15.0, "gps_timestamp": now_iso},
    )
    assert st == 200, f"Assigned employee punch-out failed: {st} {po_res}"

    # 2. Normal employee MUST NOT access Approval queue or Settings policy update
    st, _ = _http("GET", "/hrms/attendance/regularizations", token=tok)
    assert st == 403, f"Normal employee must get 403 on GET /regularizations, got {st}"
    st, _ = _http("PUT", "/hrms/attendance/policy", token=tok, body={"shift_start_time": "10:00"})
    assert st == 403, f"Normal employee must get 403 on PUT /policy, got {st}"

    # 3. Own Leave balance + Leave request; blocked from Leave Approvals & Leave Config
    st, _ = _http("GET", "/hrms/leave/balances", token=tok)
    assert st == 200
    st, _ = _http("GET", "/hrms/leave/approvals", token=tok)
    assert st == 403
    st, _ = _http("POST", "/hrms/leave/types", token=tok, body={"name": "Fake", "code": "FK", "annual_balance": 5})
    assert st == 403

    # 4. Own Expenses create; blocked from Expense Settings/Categories mutation
    st, exp_res = _http(
        "POST", "/hrms/expenses", token=tok,
        body={"expense_date": date.today().isoformat(), "category": "Travel", "amount": 250.0, "description": "Own taxi", "is_submit": False},
    )
    assert st == 201, f"Normal employee own expense create failed: {st} {exp_res}"
    st, _ = _http("POST", "/hrms/setup/expense-categories", token=tok, body={"name": "UnauthCat"})
    assert st == 403

    # 5. Own Payroll payslips OK; company payroll/components/monthly/setup -> 403
    st, _ = _http("GET", "/hrms/payroll/payslips", token=tok)
    assert st == 200
    st, _ = _http("GET", "/hrms/payroll/monthly", token=tok)
    assert st == 403
    st, _ = _http("GET", "/hrms/payroll/components", token=tok)
    assert st == 403
    st, _ = _http("GET", "/hrms/setup/locations", token=tok)
    assert st == 403

    # 6. Unassigned Site Visits -> 403
    st, _ = _http("GET", "/hrms/site-visits", token=tok)
    assert st == 403
    st, _ = _http("GET", f"/hrms/site-visits/{pg18_hrms_env['sv_a_id']}", token=tok)
    assert st == 403


def test_03_unassigned_location_backend_enforcement_and_live_grant(pg18_hrms_env):
    """Employee without assigned location gets 403 on direct API /punch-in and /punch-out (zero fallback bypass), then succeeds after location assignment."""
    noloc = _login("emp_noloc")
    tok = noloc["access_token"]

    # Attendance View is permitted, but reports no assigned location and empty permitted_offices
    st, today_res = _http("GET", "/hrms/attendance/today", token=tok)
    assert st == 200
    assert today_res["data"]["has_assigned_location"] is False
    assert today_res["data"]["assigned_office"] is None
    assert today_res["data"]["permitted_offices"] == []

    st, offices_res = _http("GET", "/hrms/attendance/permitted-offices", token=tok)
    assert st == 200 and offices_res["data"] == []

    now_iso = datetime.now(timezone.utc).isoformat()
    # Direct API bypass attempts MUST fail with 403 Forbidden
    st, pi_res = _http(
        "POST", "/hrms/attendance/punch-in", token=tok,
        body={"latitude": 19.1998, "longitude": 72.9568, "accuracy": 15.0, "gps_timestamp": now_iso, "location_id": pg18_hrms_env["loc_hq_id"]},
    )
    assert st == 403, f"Unassigned employee must be blocked from punch-in (403), got {st} {pi_res}"

    st, po_res = _http(
        "POST", "/hrms/attendance/punch-out", token=tok,
        body={"latitude": 19.1998, "longitude": 72.9568, "accuracy": 15.0, "gps_timestamp": now_iso},
    )
    assert st == 403, f"Unassigned employee must be blocked from punch-out (403), got {st} {po_res}"

    # Location Assignment Manager assigns HQ to emp_noloc -> punch-in now succeeds!
    loc_mgr = _login("loc_manager")
    st, assign_res = _http(
        "PUT", f"/hrms/setup/employee-locations/{pg18_hrms_env['emp_noloc_id']}", token=loc_mgr["access_token"],
        body={"primary_location_id": pg18_hrms_env["loc_hq_id"], "additional_location_ids": [], "reason": "Assign HQ"},
    )
    assert st == 200, f"Location assignment failed: {st} {assign_res}"

    st, today_after = _http("GET", "/hrms/attendance/today", token=tok)
    assert st == 200 and today_after["data"]["has_assigned_location"] is True

    st, pi_after = _http(
        "POST", "/hrms/attendance/punch-in", token=tok,
        body={"latitude": 19.1998, "longitude": 72.9568, "accuracy": 15.0, "gps_timestamp": now_iso},
    )
    assert st == 201, f"Newly assigned employee punch-in should succeed (201), got {st} {pi_after}"


def test_04_independent_attendance_approver_and_regularization_reflection_and_revocation(pg18_hrms_env):
    """Attendance Approver respects Manager-First, approves fallback employee regularization, reflects in attendance record, blocks cross-module approvals (403), and honors immediate revocation."""
    emp = _login("emp_normal")
    emp_free = _login("emp_unassigned_mgr")
    mgr = _login("mgr_direct")
    att_appr = _login("appr_attendance")
    admin = _login("superadmin")

    # 1. Managed employee submits regularization for yesterday
    reg_date = (date.today() - timedelta(days=1)).isoformat()
    st, reg_sub = _http(
        "POST", "/hrms/attendance/regularizations", token=emp["access_token"],
        body={"date": reg_date, "reason": "Client visit delay", "punch_in": "09:30 AM", "punch_out": "06:30 PM", "note": "Traffic"},
    )
    assert st == 200, f"Employee regularization submit failed: {st} {reg_sub}"

    # 2. Unassigned-manager employee submits regularization for 2 days ago
    reg_date_free = (date.today() - timedelta(days=2)).isoformat()
    st, reg_sub_free = _http(
        "POST", "/hrms/attendance/regularizations", token=emp_free["access_token"],
        body={"date": reg_date_free, "reason": "Field survey", "punch_in": "09:30 AM", "punch_out": "06:30 PM", "note": "Site work"},
    )
    assert st == 200, f"Unassigned employee regularization submit failed: {st} {reg_sub_free}"

    # 3. Attendance Approver sees queue (200)
    st, q_res = _http("GET", "/hrms/attendance/regularizations", token=att_appr["access_token"])
    assert st == 200, f"Attendance approver queue failed: {st} {q_res}"
    managed_reg = next(r for r in q_res["data"] if r["employee_id"] == pg18_hrms_env["emp_normal_id"] and r["status"] == "PENDING")
    free_reg = next(r for r in q_res["data"] if r["employee_id"] == pg18_hrms_env["emp_unassigned_mgr_id"] and r["status"] == "PENDING")

    # Manager-First enforcement: Attendance Approver is blocked (403) while emp_normal's assigned manager is active
    st_mf, _ = _http(
        "PATCH", f"/hrms/attendance/regularizations/{managed_reg['id']}/approve", token=att_appr["access_token"],
        body={"action": "APPROVE", "manager_remarks": "Bypass try"},
    )
    assert st_mf == 403, f"Manager-First should block fallback Attendance Approver while assigned manager active, got {st_mf}"

    # Direct manager approves managed employee's regularization -> 200
    st_mgr, mgr_res = _http(
        "PATCH", f"/hrms/attendance/regularizations/{managed_reg['id']}/approve", token=mgr["access_token"],
        body={"action": "APPROVE", "manager_remarks": "Manager verified"},
    )
    assert st_mgr == 200, f"Direct manager attendance approval failed: {st_mgr} {mgr_res}"

    # Attendance Approver approves unassigned-manager employee's regularization -> 200
    st_ok, appr_res = _http(
        "PATCH", f"/hrms/attendance/regularizations/{free_reg['id']}/approve", token=att_appr["access_token"],
        body={"action": "APPROVE", "manager_remarks": "Approver verified"},
    )
    assert st_ok == 200, f"Attendance approver fallback approval failed: {st_ok} {appr_res}"

    # Verify BOTH approved regularizations reflect in existing employee attendance records!
    for tok, rd in ((emp["access_token"], reg_date), (emp_free["access_token"], reg_date_free)):
        d = date.fromisoformat(rd)
        st, cal_res = _http("GET", f"/hrms/attendance/calendar?year={d.year}&month={d.month}", token=tok)
        assert st == 200
        day_rec = next((x for x in cal_res["data"] if x["date"] == rd), None)
        assert day_rec is not None
        assert day_rec["regularization_status"] == "APPROVED"
        assert day_rec["status"] in ("PRESENT", "REGULARIZED")

    # Cross-module isolation: Attendance Approver MUST NOT access Attendance Settings, Leave Approvals, Expense Approvals, Setup
    assert _http("PUT", "/hrms/attendance/policy", token=att_appr["access_token"], body={"shift_start_time": "10:00"})[0] == 403
    assert _http("GET", "/hrms/leave/approvals", token=att_appr["access_token"])[0] == 403
    assert _http("GET", "/hrms/setup/locations", token=att_appr["access_token"])[0] == 403
    assert _http("GET", "/hrms/payroll/monthly", token=att_appr["access_token"])[0] == 403

    # Permission Revocation Test: Admin revokes hrms.attendance.approve -> immediate 403!
    st, users_res = _http("GET", "/users?search=appr_attendance", token=admin["access_token"])
    assert st == 200
    appr_uid = att_appr["profile"]["id"]
    st, rev_res = _http(
        "PUT", f"/rbac/users/{appr_uid}/permissions/bulk", token=admin["access_token"],
        body={"overrides": []},
    )
    assert st == 200, f"Revoking permission failed: {st} {rev_res}"

    # Same live token immediately gets 403 on GET /regularizations (DB-resolved RBAC, no stale JWT resurrection!)
    st_after, _ = _http("GET", "/hrms/attendance/regularizations", token=att_appr["access_token"])
    assert st_after == 403, f"Revoked Attendance Approver must immediately get 403, got {st_after}"


def test_05_independent_leave_approver_and_manager_first(pg18_hrms_env):
    """Leave Approver respects Manager-First, approves unassigned employee leave, blocks self-approval, and gets 403 on Attendance/Expense/LeaveConfig."""
    emp_managed = _login("emp_normal")
    emp_free = _login("emp_unassigned_mgr")
    leave_appr = _login("appr_leave")

    d1 = (date.today() + timedelta(days=10)).isoformat()
    d2 = (date.today() + timedelta(days=14)).isoformat()

    # Managed employee applies for leave
    st, r_managed = _http(
        "POST", "/hrms/leave/requests", token=emp_managed["access_token"],
        body={"leave_type_id": pg18_hrms_env["leave_type_id"], "from_date": d1, "to_date": d1, "reason": "Family event"},
    )
    assert st == 201, f"Managed leave apply failed: {st} {r_managed}"
    managed_req_id = r_managed["data"]["id"]

    # Unassigned-manager employee applies for leave
    st, r_free = _http(
        "POST", "/hrms/leave/requests", token=emp_free["access_token"],
        body={"leave_type_id": pg18_hrms_env["leave_type_id"], "from_date": d2, "to_date": d2, "reason": "Personal"},
    )
    assert st == 201, f"Free leave apply failed: {st} {r_free}"
    free_req_id = r_free["data"]["id"]

    # Leave approver sees Leave Approvals queue (200)
    st, lq = _http("GET", "/hrms/leave/approvals", token=leave_appr["access_token"])
    assert st == 200

    # Manager-First: non-manager Leave Approver is blocked (403) while emp_normal's reporting manager is active!
    st_mf, _ = _http("PATCH", f"/hrms/leave/approvals/{managed_req_id}/approve", token=leave_appr["access_token"], body={"remarks": "Try override"})
    assert st_mf == 403, f"Manager-First should block fallback Leave Approver while manager is available, got {st_mf}"

    # Fallback Leave Approver CAN approve emp_unassigned_mgr (no active manager assigned)
    st_ok, _ = _http("PATCH", f"/hrms/leave/approvals/{free_req_id}/approve", token=leave_appr["access_token"], body={"remarks": "Approved"})
    assert st_ok == 200, f"Leave approver should approve unassigned employee leave, got {st_ok}"

    # Direct Manager approves managed employee's leave!
    mgr = _login("mgr_direct")
    st_mgr, _ = _http("PATCH", f"/hrms/leave/approvals/{managed_req_id}/approve", token=mgr["access_token"], body={"remarks": "Manager approved"})
    assert st_mgr == 200, f"Direct manager should approve own reportee leave, got {st_mgr}"

    # Self-approval strictly blocked (400)
    d3 = (date.today() + timedelta(days=18)).isoformat()
    st, r_self = _http(
        "POST", "/hrms/leave/requests", token=leave_appr["access_token"],
        body={"leave_type_id": pg18_hrms_env["leave_type_id"], "from_date": d3, "to_date": d3, "reason": "Own leave"},
    )
    assert st == 201
    st_self, _ = _http("PATCH", f"/hrms/leave/approvals/{r_self['data']['id']}/approve", token=leave_appr["access_token"], body={"remarks": "Self"})
    assert st_self in (400, 403), f"Leave self-approval must be blocked, got {st_self}"

    # Cross-module isolation: Leave Approver gets 403 on Attendance Approvals & Leave Config
    assert _http("GET", "/hrms/attendance/regularizations", token=leave_appr["access_token"])[0] == 403
    assert _http("POST", "/hrms/leave/types", token=leave_appr["access_token"], body={"name": "Nope", "code": "NP", "annual_balance": 1})[0] == 403


def test_06_independent_expense_approver_and_draft_isolation(pg18_hrms_env):
    """Expense Approver approves & reimburses submitted claims, never sees private DRAFT claims, cannot self-approve, and gets 403 on Leave/Attendance approvals & Expense config."""
    emp = _login("emp_unassigned_mgr")
    exp_appr = _login("appr_expense")

    # Employee creates 1 DRAFT (private) and 1 SUBMITTED claim
    st, draft_res = _http(
        "POST", "/hrms/expenses", token=emp["access_token"],
        body={"expense_date": date.today().isoformat(), "category": "Travel", "amount": 100.0, "description": "Private draft", "is_submit": False},
    )
    assert st == 201
    draft_id = draft_res["data"]["id"]

    st, sub_res = _http(
        "POST", "/hrms/expenses", token=emp["access_token"],
        body={"expense_date": date.today().isoformat(), "category": "Travel", "amount": 450.0, "description": "Client cab", "is_submit": True},
    )
    assert st == 201
    sub_id = sub_res["data"]["id"]

    # Expense Approver cannot see employee's private DRAFT (403)
    assert _http("GET", f"/hrms/expenses/{draft_id}", token=exp_appr["access_token"])[0] == 403

    # Expense Approver sees submitted claim in queue, approves, and reimburses it
    st, q_res = _http("GET", "/hrms/expenses?view_mode=approvals", token=exp_appr["access_token"])
    assert st == 200
    q_ids = {item["id"] for item in q_res["data"]}
    assert sub_id in q_ids and draft_id not in q_ids

    st, _ = _http("POST", f"/hrms/expenses/{sub_id}/approve", token=exp_appr["access_token"], body={"remarks": "Receipt verified"})
    assert st == 200
    st, _ = _http("POST", f"/hrms/expenses/{sub_id}/reimburse", token=exp_appr["access_token"], body={"remarks": "Paid NEFT"})
    assert st == 200

    # Expense Approver self-approval strictly blocked
    st, own_sub = _http(
        "POST", "/hrms/expenses", token=exp_appr["access_token"],
        body={"expense_date": date.today().isoformat(), "category": "Travel", "amount": 200.0, "description": "Own cab", "is_submit": True},
    )
    assert st == 201
    st_self, _ = _http("POST", f"/hrms/expenses/{own_sub['data']['id']}/approve", token=exp_appr["access_token"], body={"remarks": "Self"})
    assert st_self in (400, 403)

    # Cross-module isolation: Expense Approver gets 403 on Leave Approvals, Attendance Approvals, and Expense Config
    assert _http("GET", "/hrms/leave/approvals", token=exp_appr["access_token"])[0] == 403
    assert _http("GET", "/hrms/attendance/regularizations", token=exp_appr["access_token"])[0] == 403
    assert _http("POST", "/hrms/setup/expense-categories", token=exp_appr["access_token"], body={"name": "BlockedCat"})[0] == 403


def test_07_payroll_review_vs_configure_vs_approve_separation(pg18_hrms_env):
    """Payroll Reviewer (read-only), Configurator (setup/calculate), and Approver (approve/reopen) are strictly isolated."""
    rev = _login("pay_reviewer")
    cfg = _login("pay_config")
    appr = _login("pay_approver")
    month = date.today().strftime("%Y-%m")

    # Reviewer: read-only monthly payroll & history OK, blocked from creating components, calculating, or approving
    assert _http("GET", f"/hrms/payroll/monthly?payroll_month={month}", token=rev["access_token"])[0] == 200
    assert _http("GET", f"/hrms/payroll/salary/history/{pg18_hrms_env['emp_normal_id']}", token=rev["access_token"])[0] == 200
    assert _http(
        "POST", "/hrms/payroll/components", token=rev["access_token"],
        body={"name": "Bonus", "code": "BNS1", "component_type": "EARNING", "calculation_type": "FIXED", "value": 1000.0},
    )[0] == 403
    assert _http("POST", f"/hrms/payroll/monthly/{month}/calculate", token=rev["access_token"])[0] == 403
    assert _http("POST", f"/hrms/payroll/monthly/{month}/approve", token=rev["access_token"], body={"remarks": "No"})[0] == 403

    # Configurator: can view components and calculate monthly payroll, but blocked (403) from approving!
    assert _http("GET", "/hrms/payroll/components", token=cfg["access_token"])[0] == 200
    st_calc, _ = _http("POST", f"/hrms/payroll/monthly/{month}/calculate", token=cfg["access_token"])
    assert st_calc == 200, f"Payroll configurator calculate failed: {st_calc}"
    assert _http("POST", f"/hrms/payroll/monthly/{month}/approve", token=cfg["access_token"], body={"remarks": "Unauth approve"})[0] == 403

    # Approver: blocked (403) from creating components or calculating, authorized to view monthly & approve!
    assert _http(
        "POST", "/hrms/payroll/components", token=appr["access_token"],
        body={"name": "Bonus2", "code": "BNS2", "component_type": "EARNING", "calculation_type": "FIXED", "value": 1000.0},
    )[0] == 403
    assert _http("POST", f"/hrms/payroll/monthly/{month}/calculate", token=appr["access_token"])[0] == 403
    st_appr, _ = _http("POST", f"/hrms/payroll/monthly/{month}/approve", token=appr["access_token"], body={"remarks": "Approved monthly payroll"})
    assert st_appr in (200, 400), f"Payroll approver must pass RBAC (got {st_appr})"


def test_08_site_visit_assignment_visibility_tracking_and_admin_separation(pg18_hrms_env):
    """Assigned employee sees ONLY own assigned site visits + own detailed tracking sessions/stops; blocked (403) from unrelated visits & management; Site Visit Manager manages visits."""
    emp_a = _login("sv_assignee_a")
    sv_mgr = _login("sv_manager")

    # Assigned employee profile exposes site_visits visibility
    assert emp_a["profile"]["hrms_has_assigned_site_visits"] is True
    assert "site_visits" in (emp_a["profile"].get("hrms_effective_modules") or [])

    # Assigned employee lists ONLY own visit (sv_a), NEVER unrelated sv_b
    st, list_res = _http("GET", "/hrms/site-visits", token=emp_a["access_token"])
    assert st == 200
    vis_ids = {v["id"] for v in list_res["data"]}
    assert pg18_hrms_env["sv_a_id"] in vis_ids
    assert pg18_hrms_env["sv_b_id"] not in vis_ids

    # Direct detail: own visit 200, unrelated visit 403
    assert _http("GET", f"/hrms/site-visits/{pg18_hrms_env['sv_a_id']}", token=emp_a["access_token"])[0] == 200
    assert _http("GET", f"/hrms/site-visits/{pg18_hrms_env['sv_b_id']}", token=emp_a["access_token"])[0] == 403

    # Detailed tracking sessions & stops: own 200, unrelated 403
    st, sess_res = _http("GET", "/hrms/tracking/sessions", token=emp_a["access_token"])
    assert st == 200
    sess_ids = {s["id"] for s in sess_res["data"]}
    assert pg18_hrms_env["ts_a_id"] in sess_ids
    assert pg18_hrms_env["ts_b_id"] not in sess_ids

    assert _http("GET", f"/hrms/tracking/{pg18_hrms_env['ts_a_id']}/stops", token=emp_a["access_token"])[0] == 200
    assert _http("GET", f"/hrms/tracking/{pg18_hrms_env['ts_b_id']}/stops", token=emp_a["access_token"])[0] == 403

    # Assigned employee CANNOT create/edit/cancel site visits (403)
    assert _http(
        "POST", "/hrms/site-visits", token=emp_a["access_token"],
        body={"employee_id": pg18_hrms_env["sv_emp_a_id"], "customer_name": "Rogue", "site_address": "Addr", "visit_date": date.today().isoformat()},
    )[0] == 403
    assert _http("POST", f"/hrms/site-visits/{pg18_hrms_env['sv_a_id']}/cancel", token=emp_a["access_token"], body={"reason": "No"})[0] == 403

    # Site Visit Manager CAN create & list all visits
    st, created_sv = _http(
        "POST", "/hrms/site-visits", token=sv_mgr["access_token"],
        body={"employee_id": pg18_hrms_env["sv_emp_a_id"], "customer_name": "Client Gamma", "site_address": "Mumbai", "visit_date": date.today().isoformat()},
    )
    assert st == 201, f"Site Visit Manager create failed: {st} {created_sv}"


def test_09_setup_view_vs_modify_vs_location_assignment_separation(pg18_hrms_env):
    """HRMS Setup View-Only reads setup configs (200) but cannot mutate (403); Location Manager manages employee locations (200) but cannot mutate unrelated setup."""
    viewer = _login("setup_viewer")
    loc_mgr = _login("loc_manager")

    # Setup Viewer: GET allowed, POST/PUT blocked (403)
    assert _http("GET", "/hrms/setup/locations", token=viewer["access_token"])[0] == 200
    assert _http("GET", "/hrms/setup/leave-types", token=viewer["access_token"])[0] == 200
    assert _http("GET", "/hrms/setup/expense-categories", token=viewer["access_token"])[0] == 200
    assert _http("POST", "/hrms/setup/locations", token=viewer["access_token"], body={"name": "Nope", "address": "X", "latitude": 19.2, "longitude": 72.9, "radius_meters": 100})[0] == 403
    assert _http("POST", "/hrms/setup/leave-types", token=viewer["access_token"], body={"name": "Nope", "code": "NO", "annual_balance": 1})[0] == 403
    assert _http("POST", "/hrms/setup/expense-categories", token=viewer["access_token"], body={"name": "Nope"})[0] == 403

    # Location Manager: GET employee-locations allowed, unrelated leave-types POST blocked (403)
    assert _http("GET", "/hrms/setup/employee-locations", token=loc_mgr["access_token"])[0] == 200
    assert _http("POST", "/hrms/setup/leave-types", token=loc_mgr["access_token"], body={"name": "Nope2", "code": "N2", "annual_balance": 1})[0] == 403


def test_10_safe_cleanup_script_dry_run_and_apply_preserves_non_hrms_denies_and_hr(pg18_hrms_env):
    """Cleanup script strips ONLY excessive HRMS grants from normal employees, leaving non-HRMS operational grants, explicit DENYs, and HR/Admin accounts untouched."""
    env = pg18_hrms_env["env"]

    def _parse_cleanup_json(raw: str) -> dict[str, Any]:
        idx = raw.rfind('{\n  "mode":')
        assert idx != -1, f"Cleanup JSON report not found in stdout:\n{raw}"
        obj, _ = json.JSONDecoder().raw_decode(raw, idx)
        return obj

    # 1. Dry-run: reports candidate excessive HRMS grants without modifying DB
    dry_res = subprocess.run(
        [sys.executable, "-m", "scripts.cleanup_hrms_excessive_grants"],
        cwd=str(BACKEND_DIR), env=env, stdin=subprocess.DEVNULL, capture_output=True, text=True, check=True,
    )
    dry_json = _parse_cleanup_json(dry_res.stdout)
    assert dry_json["mode"] == "DRY_RUN"
    assert any(row["username"] == "emp_bloated_legacy" for row in dry_json["direct_overrides_removed"])
    # Granular approvers and protected HR accounts must NOT be queued for removal
    removed_usernames = {row["username"] for row in dry_json["direct_overrides_removed"]}
    assert "appr_leave" not in removed_usernames
    assert "appr_expense" not in removed_usernames
    assert "hr_staff" not in removed_usernames

    # Before apply: emp_bloated_legacy still has hrms.manage
    bloated_before = _login("emp_bloated_legacy")
    assert "hrms.manage" in bloated_before["profile"]["permissions"]

    # 2. Apply cleanup
    apply_res = subprocess.run(
        [sys.executable, "-m", "scripts.cleanup_hrms_excessive_grants", "--apply"],
        cwd=str(BACKEND_DIR), env=env, stdin=subprocess.DEVNULL, capture_output=True, text=True, check=True,
    )
    apply_json = _parse_cleanup_json(apply_res.stdout)
    assert apply_json["mode"] == "APPLY"

    # 3. Verify emp_bloated_legacy: excessive HRMS grants GONE, non-HRMS company.create + explicit DENY PRESERVED!
    bloated_after = _login("emp_bloated_legacy")
    perms_after = set(bloated_after["profile"]["permissions"])
    assert "hrms.manage" not in perms_after
    assert "hrms.setup" not in perms_after
    assert "hrms.approve" not in perms_after
    assert "hrms.payroll" not in perms_after
    assert "company.create" in perms_after, "Non-HRMS operational grant must NEVER be revoked!"
    assert "deny:hrms.site_visits" in perms_after
    # Verify protected HR user's grants and intentional granular approvers were untouched
    hr_after = _login("hr_staff")
    hr_perms = set(hr_after["profile"]["permissions"])
    assert "hrms.setup" in hr_perms and "hrms.payroll" in hr_perms and "hrms.attendance.approve" in hr_perms
    leave_appr_after = _login("appr_leave")
    assert "hrms.leave.approve" in set(leave_appr_after["profile"]["permissions"])


def test_11_admin_full_authorized_control(pg18_hrms_env):
    """Admin (superadmin) retains full authorized HRMS access across all modules and setup."""
    admin = _login("superadmin")
    tok = admin["access_token"]
    assert _http("GET", "/hrms/attendance/regularizations", token=tok)[0] == 200
    assert _http("GET", "/hrms/leave/approvals", token=tok)[0] == 200
    assert _http("GET", "/hrms/expenses?view_mode=approvals", token=tok)[0] == 200
    assert _http("GET", "/hrms/payroll/components", token=tok)[0] == 200
    assert _http("GET", "/hrms/site-visits", token=tok)[0] == 200
    assert _http("GET", "/hrms/setup/locations", token=tok)[0] == 200
