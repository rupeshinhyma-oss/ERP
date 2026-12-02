"""
Targeted PostgreSQL 18 RBAC Closure Gap Tests (Task 4).

Closes all 7 specific coverage gaps against a real isolated ephemeral PostgreSQL 18
database (with full `alembic upgrade head` + `scripts.seed` + unmodified FastAPI app):
  1. Employee sees a task assigned to them by another employee (list + detail).
  2. Employee cannot see unrelated tasks (excluded from list + 403 on detail).
  3. Assigned employee cannot delete the task without `task.delete` (DELETE + bulk DELETE -> 403; row preserved).
  4. Location-based HRMS access recalculates live after a location change AND profile/session refresh.
  5. Location ID tampering is rejected (HTTP 403) across EVERY restricted HRMS endpoint
     (`POST /hrms/expenses`, `PUT /hrms/expenses/{id}`, `GET /hrms/expenses/{id}`,
      `GET /hrms/assets?location_id=`, `GET /hrms/assets?branch_id=`, `GET /hrms/assets/{id}`,
      `GET /hrms/setup/employee-locations?location_id=`, `PUT /hrms/setup/employee-locations/{self}`).
  6. New location with `allowed_hrms_modules` unset/NULL preserves intentional backward-compatible
     behavior and NEVER grants access broader than the approved permission model.
  7. Explicit individual DENY overrides location-based eligibility on both `/auth/profile`
     (`hrms_effective_modules`) and direct HRMS API endpoints.

Runs automatically on any machine with PostgreSQL 18 installed (`C:\\Program Files\\PostgreSQL\\18\\bin`)
or when `ERP_CLOSURE_PG_BIN` points to PostgreSQL bin directory. Never touches port 5432 or live/staging DBs.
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
PG_PORT = 55436
PG_DB = "inhyma_rbac_closure_gaps"
API_PORT = 18018
BASE_API = f"http://127.0.0.1:{API_PORT}/api/v1"
TEST_PW = "ClosureGap!2026"


def _http(
    method: str,
    path: str,
    token: str | None = None,
    body: dict | list | None = None,
    timeout: float = 15.0,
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
            return e.code, raw[:300]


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
    raise RuntimeError("Closure gap test server did not become healthy in time")


@pytest.fixture(scope="module")
def pg18_env():
    if not (PG_BIN / "initdb.exe").exists():
        pytest.skip(f"Local PostgreSQL 18 binaries not found at {PG_BIN}")

    temp_root = Path(tempfile.mkdtemp(prefix="inhyma_pg18_closure_"))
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

        # Safety check: guarantee strict isolation to local PG_PORT
        subprocess.run(
            [sys.executable, "-c", f"from app.core.config import settings; assert '127.0.0.1:{PG_PORT}' in settings.sync_database_url"],
            cwd=str(BACKEND_DIR), env=env, stdin=subprocess.DEVNULL, check=True,
        )
        subprocess.run([sys.executable, "-m", "alembic", "upgrade", "head"], cwd=str(BACKEND_DIR), env=env, stdin=subprocess.DEVNULL, check=True, capture_output=True)
        subprocess.run([sys.executable, "-m", "scripts.seed"], cwd=str(BACKEND_DIR), env=env, stdin=subprocess.DEVNULL, check=True, capture_output=True)

        # Seed isolated users, locations, tasks, expenses & assets via subprocess so SQLAlchemy engine binds strictly to async_url
        seed_code = f"""
import asyncio, os, uuid
from datetime import date, datetime, timedelta, timezone
from sqlalchemy import select
from sqlalchemy.ext.asyncio import async_sessionmaker, create_async_engine
from app.auth.security import hash_password
from app.hrms.models import (
    HrmsAsset, HrmsAssetAssignment, HrmsAttendancePolicy, HrmsEmployeeLeaveBalance,
    HrmsEmployeeLocation, HrmsExpense, HrmsExpenseCategory, HrmsExpenseSettings,
    HrmsLeaveType, HrmsLocation,
)
from app.rbac.models import Permission, Role, RoleAssignmentStatus, RoleAssignmentType, RolePermission, UserPermission, UserRole
from app.tasks.models import Task, TaskAssignee, TaskPriority, TaskStatus
from app.users.models import EmploymentStatus, User, UserStatus

async def run():
    eng = create_async_engine(os.environ['DATABASE_URL'], future=True)
    S = async_sessionmaker(eng, expire_on_commit=False)
    pw = hash_password({TEST_PW!r})
    now = datetime.now(timezone.utc)
    today = date.today()
    async with S() as db:
        perms = {{p.code: p for p in (await db.scalars(select(Permission))).all()}}
        role_user = (await db.scalars(select(Role).where(Role.name == 'user'))).first()

        # Ensure basic HRMS master rows exist
        if not (await db.scalars(select(HrmsAttendancePolicy))).first():
            db.add(HrmsAttendancePolicy(shift_start_time='09:30', shift_end_time='18:30', grace_period_minutes=15, weekly_off='Sunday', geofence_radius_meters=250))
        if not (await db.scalars(select(HrmsExpenseCategory).where(HrmsExpenseCategory.name == 'Travel'))).first():
            db.add(HrmsExpenseCategory(name='Travel', is_active=True))
        if not (await db.scalars(select(HrmsExpenseSettings))).first():
            db.add(HrmsExpenseSettings(receipt_required=False))

        # Locations:
        # Loc A: restricted allowlist [attendance, leave, payroll] (NO expenses, NO site_visits, NO assets)
        loc_a = HrmsLocation(name='Gap Loc A', address='Plant A', latitude=28.61, longitude=77.20, radius_meters=200, is_active=True, allowed_hrms_modules=['attendance', 'leave', 'payroll'])
        # Loc B: expanded allowlist [attendance, leave, expenses, site_visits, payroll, assets]
        loc_b = HrmsLocation(name='Gap Loc B', address='Hub B', latitude=28.53, longitude=77.39, radius_meters=250, is_active=True, allowed_hrms_modules=['attendance', 'leave', 'expenses', 'site_visits', 'payroll', 'assets'])
        db.add_all([loc_a, loc_b])
        await db.flush()

        role_field = Role(name='Gap_FieldOps', description='Field ops role with site_visits and expenses', is_system=False)
        db.add(role_field)
        await db.flush()
        for rcode in ('hrms.site_visits', 'hrms.expenses'):
            db.add(RolePermission(role_id=role_field.id, permission_id=perms[rcode].id))
        await db.flush()

        seq = [500]
        async def mk_user(uname, display, grants=None, denies=None, loc=None, extra_roles=None):
            seq[0] += 1
            u = User(
                username=uname, email=f'{{uname}}@closure.local', employee_code=f'GAP-{{seq[0]}}',
                first_name=display.split()[0], last_name=display.split()[-1], display_name=display,
                password_hash=pw, status=UserStatus.ACTIVE, employment_status=EmploymentStatus.ACTIVE,
                is_active=True, has_login=True, must_change_password=False, password_changed_at=now,
            )
            db.add(u)
            await db.flush()
            db.add(UserRole(user_id=u.id, role_id=role_user.id, assignment_type=RoleAssignmentType.PRIMARY, is_primary=True, status=RoleAssignmentStatus.ACTIVE, assigned_at=now))
            for er in (extra_roles or []):
                db.add(UserRole(user_id=u.id, role_id=er.id, assignment_type=RoleAssignmentType.SECONDARY, is_primary=False, status=RoleAssignmentStatus.ACTIVE, assigned_at=now))
            for g in (grants or []):
                db.add(UserPermission(user_id=u.id, permission_id=perms[g].id, is_granted=True))
            for dn in (denies or []):
                db.add(UserPermission(user_id=u.id, permission_id=perms[dn].id, is_granted=False))
            if loc is not None:
                db.add(HrmsEmployeeLocation(user_id=u.id, location_id=loc.id, is_primary=True))
            await db.flush()
            return u

        u_assigner = await mk_user('gap_assigner', 'Task Assigner')
        u_assignee = await mk_user('gap_assignee', 'Task Assignee')
        u_unrelated = await mk_user('gap_unrelated', 'Unrelated Peer')
        u_mover = await mk_user('gap_loc_mover', 'Location Mover', grants=['hrms.site_visits', 'hrms.assets.own_view'], loc=loc_a)
        u_tamper_b = await mk_user('gap_tamper_b', 'Tamper LocB', grants=['hrms.assets.own_view'], loc=loc_b)
        u_tamper_noloc = await mk_user('gap_tamper_noloc', 'Tamper NoLoc', grants=['hrms.assets.own_view'])
        u_null_loc_emp = await mk_user('gap_null_loc_emp', 'NullLoc Employee')
        u_deny_loc_b = await mk_user('gap_deny_loc_b', 'Deny LocB', extra_roles=[role_field], denies=['hrms.expenses', 'hrms.site_visits'], loc=loc_b)

        # Unrelated task (created by & assigned to gap_unrelated)
        t_unrel = Task(title='Unrelated Private Task', description='Must stay hidden from gap_assignee', status=TaskStatus.TODO, priority=TaskPriority.LOW, created_by=u_unrelated.id, due_date=today + timedelta(days=5))
        db.add(t_unrel)
        await db.flush()
        db.add(TaskAssignee(task_id=t_unrel.id, user_id=u_unrelated.id, assignment_role='ASSIGNEE'))

        # Assets at Loc A and Loc B
        a_loc_a = HrmsAsset(asset_code='GAP-AST-A1', asset_name='LocA Scanner', asset_category='Scanner', status='ASSIGNED', location_id=loc_a.id, assigned_to_user_id=u_mover.id)
        a_loc_b = HrmsAsset(asset_code='GAP-AST-B1', asset_name='LocB Laptop', asset_category='Laptop', status='ASSIGNED', location_id=loc_b.id, assigned_to_user_id=u_tamper_b.id)
        db.add_all([a_loc_a, a_loc_b])
        await db.flush()
        db.add_all([
            HrmsAssetAssignment(asset_id=a_loc_a.id, employee_id=u_mover.id, assigned_at=now, assignment_status='ACTIVE'),
            HrmsAssetAssignment(asset_id=a_loc_b.id, employee_id=u_tamper_b.id, assigned_at=now, assignment_status='ACTIVE'),
        ])

        # Expense at Loc A owned by u_mover (for cross-location read tamper test)
        exp_loc_a = HrmsExpense(expense_code='EXP-GAP-A1', employee_id=u_mover.id, expense_date=today, category='Travel', amount=300.0, description='LocA Expense', status='SUBMITTED', location_id=loc_a.id)
        db.add(exp_loc_a)

        await db.commit()
        import json
        print(json.dumps({{
            'loc_a': str(loc_a.id), 'loc_b': str(loc_b.id),
            'u_assigner': str(u_assigner.id), 'u_assignee': str(u_assignee.id), 'u_unrelated': str(u_unrelated.id),
            'u_mover': str(u_mover.id), 'u_tamper_b': str(u_tamper_b.id), 'u_tamper_noloc': str(u_tamper_noloc.id),
            'u_null_loc_emp': str(u_null_loc_emp.id), 'u_deny_loc_b': str(u_deny_loc_b.id),
            'task_unrelated': str(t_unrel.id), 'asset_loc_a': str(a_loc_a.id), 'asset_loc_b': str(a_loc_b.id),
            'exp_loc_a': str(exp_loc_a.id),
        }}))
    await eng.dispose()

asyncio.run(run())
"""
        res = subprocess.run(
            [sys.executable, "-c", seed_code],
            cwd=str(BACKEND_DIR), env=env, stdin=subprocess.DEVNULL, capture_output=True, text=True,
        )
        if res.returncode != 0:
            raise RuntimeError(f"Fixture seed failed (rc={res.returncode}):\nSTDOUT:\n{res.stdout}\nSTDERR:\n{res.stderr}")
        fx = json.loads(res.stdout.strip().splitlines()[-1])

        be_log = open(temp_root / "backend.log", "w", encoding="utf-8")
        backend_proc = subprocess.Popen(
            [sys.executable, "-m", "uvicorn", "app.main:app", "--host", "127.0.0.1", "--port", str(API_PORT)],
            cwd=str(BACKEND_DIR), env=env, stdin=subprocess.DEVNULL, stdout=be_log, stderr=subprocess.STDOUT,
        )
        _wait_health(60.0)

        yield fx
    finally:
        if backend_proc and backend_proc.poll() is None:
            backend_proc.terminate()
            try:
                backend_proc.wait(timeout=8)
            except Exception:
                backend_proc.kill()
        if pgdata.exists():
            subprocess.run(
                [str(PG_BIN / "pg_ctl.exe"), "-D", str(pgdata), "-m", "fast", "stop"],
                stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=15,
            )
        shutil.rmtree(temp_root, ignore_errors=True)


def test_gap1_gap2_gap3_assigned_task_visibility_isolation_and_delete_protection(pg18_env):
    """
    Covers:
    - Gap 1: Employee sees a task assigned to them by another employee (list + detail).
    - Gap 2: Employee cannot see unrelated tasks (excluded from list + 403 on detail).
    - Gap 3: Assigned employee cannot delete the task without `task.delete` (DELETE + bulk DELETE -> 403; row preserved).
    """
    assigner = _login("gap_assigner")
    assignee = _login("gap_assignee")

    # Assigner creates a task and assigns it to gap_assignee
    c_create, b_create = _http(
        "POST", "/tasks", assigner["access_token"],
        body={
            "title": "Peer-Assigned Deliverable",
            "description": "Assigned by gap_assigner to gap_assignee",
            "priority": "HIGH",
            "assignee_ids": [pg18_env["u_assignee"]],
        },
    )
    assert c_create in (200, 201), f"Expected 201 creating task, got {c_create}: {b_create}"
    assigned_task_id = b_create["data"]["id"]

    # Gap 1: Assigned employee sees the task in list AND detail
    c_list, b_list = _http("GET", "/tasks?view=all&page_size=50", assignee["access_token"])
    assert c_list == 200
    visible_ids = {str(t["id"]) for t in (b_list["data"].get("items") or [])}
    assert assigned_task_id in visible_ids, "Assigned employee must see task assigned by another employee"

    c_detail, _ = _http("GET", f"/tasks/{assigned_task_id}", assignee["access_token"])
    assert c_detail == 200

    # Gap 2: Assigned employee CANNOT see unrelated task in list OR direct detail
    unrel_id = pg18_env["task_unrelated"]
    assert unrel_id not in visible_ids, "Employee must NOT see unrelated tasks in list"
    c_unrel_detail, _ = _http("GET", f"/tasks/{unrel_id}", assignee["access_token"])
    assert c_unrel_detail == 403, f"Expected 403 on unrelated task detail, got {c_unrel_detail}"

    # Gap 3: Assigned employee CANNOT delete the task (single DELETE or bulk-action DELETE)
    c_del, _ = _http("DELETE", f"/tasks/{assigned_task_id}", assignee["access_token"])
    assert c_del == 403, f"Assigned employee without task.delete must get 403 on DELETE, got {c_del}"

    c_bdel, _ = _http(
        "POST", "/tasks/bulk-action", assignee["access_token"],
        body={"task_ids": [assigned_task_id], "action": "DELETE"},
    )
    assert c_bdel == 403, f"Assigned employee without task.delete must get 403 on bulk DELETE, got {c_bdel}"

    # Confirm task still exists in PostgreSQL 18
    c_still, _ = _http("GET", f"/tasks/{assigned_task_id}", assigner["access_token"])
    assert c_still == 200


def test_gap4_location_change_recalculates_on_profile_and_session_refresh(pg18_env):
    """
    Gap 4: Location-based HRMS access after a location change and BOTH `/auth/profile`
    refresh AND fresh `/auth/login` session issuance.
    """
    sa = _login("superadmin")
    mover_session1 = _login("gap_loc_mover")
    tok1 = mover_session1["access_token"]

    # Initially at Location A: [attendance, leave, payroll] only (despite holding hrms.site_visits + hrms.assets.own_view)
    assert set(mover_session1["profile"]["hrms_effective_modules"]) == {"attendance", "leave", "payroll"}
    assert mover_session1["profile"]["hrms_assigned_location_ids"] == [pg18_env["loc_a"]]
    assert _http("GET", "/hrms/expenses", tok1)[0] == 403
    assert _http("GET", "/hrms/site-visits", tok1)[0] == 403
    assert _http("GET", "/hrms/assets", tok1)[0] == 403

    # Reassign mover from Location A -> Location B
    c_put, _ = _http(
        "PUT", f"/hrms/setup/employee-locations/{pg18_env['u_mover']}", sa["access_token"],
        body={"location_ids": [pg18_env["loc_b"]], "primary_location_id": pg18_env["loc_b"]},
    )
    assert c_put == 200

    # Existing session profile refresh immediately reflects Location B modules
    c_prof, b_prof = _http("GET", "/auth/profile", tok1)
    assert c_prof == 200
    assert set(b_prof["data"]["hrms_effective_modules"]) == {
        "attendance", "leave", "expenses", "site_visits", "payroll", "assets"
    }
    assert b_prof["data"]["hrms_assigned_location_ids"] == [pg18_env["loc_b"]]
    assert _http("GET", "/hrms/expenses", tok1)[0] == 200
    assert _http("GET", "/hrms/site-visits", tok1)[0] == 200
    assert _http("GET", "/hrms/assets", tok1)[0] == 200

    # Fresh session login also reflects Location B modules cleanly
    mover_session2 = _login("gap_loc_mover")
    assert set(mover_session2["profile"]["hrms_effective_modules"]) == {
        "attendance", "leave", "expenses", "site_visits", "payroll", "assets"
    }

    # Reassign back to Location A -> immediate revocation on both profile refresh and direct APIs
    assert _http(
        "PUT", f"/hrms/setup/employee-locations/{pg18_env['u_mover']}", sa["access_token"],
        body={"location_ids": [pg18_env["loc_a"]], "primary_location_id": pg18_env["loc_a"]},
    )[0] == 200
    _, b_prof_back = _http("GET", "/auth/profile", mover_session2["access_token"])
    assert set(b_prof_back["data"]["hrms_effective_modules"]) == {"attendance", "leave", "payroll"}
    assert _http("GET", "/hrms/expenses", mover_session2["access_token"])[0] == 403
    assert _http("GET", "/hrms/site-visits", mover_session2["access_token"])[0] == 403
    assert _http("GET", "/hrms/assets", mover_session2["access_token"])[0] == 403


def test_gap5_location_id_tampering_rejected_across_all_restricted_hrms_endpoints(pg18_env):
    """
    Gap 5: Server-side rejection (HTTP 403) of client-forged `location_id` / `branch_id`
    across EVERY restricted HRMS endpoint for both assigned (Loc B) and unassigned employees.
    """
    tamper_b = _login("gap_tamper_b")
    tamper_nl = _login("gap_tamper_noloc")
    loc_a = pg18_env["loc_a"]
    loc_b = pg18_env["loc_b"]

    # 1. POST /hrms/expenses with forged location_id (Loc B employee forging Loc A, and unassigned employee forging Loc A)
    assert _http(
        "POST", "/hrms/expenses", tamper_b["access_token"],
        body={"expense_date": str(date.today()), "category": "Travel", "amount": 100, "description": "Tamper1", "location_id": loc_a},
    )[0] == 403
    assert _http(
        "POST", "/hrms/expenses", tamper_nl["access_token"],
        body={"expense_date": str(date.today()), "category": "Travel", "amount": 100, "description": "Tamper2", "location_id": loc_a},
    )[0] == 403

    # 2. PUT /hrms/expenses/{id} trying to tamper location_id on an existing draft expense
    c_draft, b_draft = _http(
        "POST", "/hrms/expenses", tamper_b["access_token"],
        body={"expense_date": str(date.today()), "category": "Travel", "amount": 150, "description": "Legit draft", "is_submit": False},
    )
    assert c_draft in (200, 201)
    draft_id = b_draft["data"]["id"]
    c_put_tamper, _ = _http(
        "PUT", f"/hrms/expenses/{draft_id}", tamper_b["access_token"],
        body={"location_id": loc_a, "description": "Tampered draft location"},
    )
    assert c_put_tamper == 403, f"Expected 403 on PUT /hrms/expenses/{{id}} with forged location_id, got {c_put_tamper}"

    # 3. GET /hrms/expenses/{other_loc_expense} -> 403
    assert _http("GET", f"/hrms/expenses/{pg18_env['exp_loc_a']}", tamper_b["access_token"])[0] == 403

    # 4. GET /hrms/assets?location_id=LocA and ?branch_id=LocA -> 403 (for both Loc B and unassigned users)
    assert _http("GET", f"/hrms/assets?location_id={loc_a}", tamper_b["access_token"])[0] == 403
    assert _http("GET", f"/hrms/assets?branch_id={loc_a}", tamper_b["access_token"])[0] == 403
    assert _http("GET", f"/hrms/assets?location_id={loc_b}", tamper_nl["access_token"])[0] == 403
    assert _http("GET", f"/hrms/assets?branch_id={loc_b}", tamper_nl["access_token"])[0] == 403

    # 5. GET /hrms/assets/{other_loc_asset} -> 403
    assert _http("GET", f"/hrms/assets/{pg18_env['asset_loc_a']}", tamper_b["access_token"])[0] == 403

    # 6. GET /hrms/setup/employee-locations?location_id=LocA -> 403
    assert _http("GET", f"/hrms/setup/employee-locations?location_id={loc_a}", tamper_b["access_token"])[0] == 403

    # 7. PUT /hrms/setup/employee-locations/{self} trying to self-reassign location -> 403
    assert _http(
        "PUT", f"/hrms/setup/employee-locations/{pg18_env['u_tamper_b']}", tamper_b["access_token"],
        body={"location_ids": [loc_a], "primary_location_id": loc_a},
    )[0] == 403


def test_gap6_new_location_with_null_allowed_modules_never_broadens_permissions(pg18_env):
    """
    Gap 6: A newly created location with `allowed_hrms_modules` unset/NULL preserves
    backward compatibility for legacy locations AND strictly enforces the approved
    permission model (never silently grants site_visits, assets, setup, or payroll preview).
    """
    sa = _login("superadmin")

    # Create a brand-new location WITHOUT allowed_hrms_modules (stored as NULL)
    c_loc, b_loc = _http(
        "POST", "/hrms/setup/locations", sa["access_token"],
        body={
            "name": "Gap Null-Modules Office",
            "address": "Legacy Compatible Branch",
            "latitude": 28.70,
            "longitude": 77.10,
            "radius_meters": 200,
        },
    )
    assert c_loc in (200, 201), f"Failed creating NULL-modules location: {c_loc} {b_loc}"
    assert b_loc["data"].get("allowed_hrms_modules") is None
    null_loc_id = b_loc["data"]["id"]

    # Assign ordinary `user` employee to that NULL-modules location
    assert _http(
        "PUT", f"/hrms/setup/employee-locations/{pg18_env['u_null_loc_emp']}", sa["access_token"],
        body={"location_ids": [null_loc_id], "primary_location_id": null_loc_id},
    )[0] == 200

    emp = _login("gap_null_loc_emp")
    tok = emp["access_token"]

    # Profile MUST show ONLY default employee self-service modules (NEVER site_visits, assets, setup!)
    assert set(emp["profile"]["hrms_effective_modules"]) == {"attendance", "leave", "expenses", "payroll"}
    assert emp["profile"]["hrms_assigned_location_ids"] == [null_loc_id]

    # Permitted default self-service routes work (200)
    assert _http("GET", "/hrms/attendance/today", tok)[0] == 200
    assert _http("GET", "/hrms/leave/balances", tok)[0] == 200
    assert _http("GET", "/hrms/expenses", tok)[0] == 200
    assert _http("GET", "/hrms/payroll/payslips", tok)[0] == 200

    # Restricted modules remain STRICTLY DENIED (403) despite NULL location allowlist!
    assert _http("GET", "/hrms/site-visits", tok)[0] == 403
    assert _http("GET", "/hrms/tracking/active", tok)[0] == 403
    assert _http("GET", "/hrms/assets", tok)[0] == 403
    assert _http("GET", "/hrms/setup/locations", tok)[0] == 403
    assert _http("POST", "/hrms/payroll/preview", tok, body={"annual_ctc": 600000})[0] == 403


def test_gap7_explicit_deny_beats_location_based_eligibility(pg18_env):
    """
    Gap 7: Explicit individual DENY overrides (`DENY hrms.expenses`, `DENY hrms.site_visits`)
    always win even when the employee is assigned to Location B whose `allowed_hrms_modules`
    explicitly includes both `expenses` and `site_visits`.
    """
    emp = _login("gap_deny_loc_b")
    tok = emp["access_token"]
    eff_mods = set(emp["profile"]["hrms_effective_modules"])

    # Location B allows expenses & site_visits, yet explicit DENY removes both from profile
    assert "expenses" not in eff_mods
    assert "site_visits" not in eff_mods
    assert "attendance" in eff_mods and "leave" in eff_mods

    # Direct API calls to denied modules fail with 403 despite Location B eligibility
    assert _http("GET", "/hrms/expenses", tok)[0] == 403
    assert _http(
        "POST", "/hrms/expenses", tok,
        body={"expense_date": str(date.today()), "category": "Travel", "amount": 50, "description": "Denied exp"},
    )[0] == 403
    assert _http("GET", "/hrms/site-visits", tok)[0] == 403
    assert _http("GET", "/hrms/tracking/active", tok)[0] == 403

    # Non-denied modules at Location B continue working cleanly
    assert _http("GET", "/hrms/attendance/today", tok)[0] == 200
    assert _http("GET", "/hrms/leave/balances", tok)[0] == 200
