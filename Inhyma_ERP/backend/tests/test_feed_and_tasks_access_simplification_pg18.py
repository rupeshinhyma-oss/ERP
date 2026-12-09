"""
Comprehensive Isolated PostgreSQL 18.6 E2E Verification Suite for
Feed & Enterprise Tasks Access Simplification (Inhyma_ERP ONLY).

Runs against an ephemeral local PostgreSQL 18.6 cluster (`127.0.0.1:55554`) + live Uvicorn
FastAPI server (`127.0.0.1:18154`) after `alembic upgrade head` (head `z9z6f7a8b9c0`)
and `scripts.seed` — zero touches to port 5432, Supabase, or production/staging.

Tests ALL required personas (with ZERO manual `feed.*` / `task.*` permission overrides
for non-admin personas):
  1. Admin (`super_admin`)
  2. Department Manager A (active leadership on DeptAlpha)
  3. Department Manager B (active leadership on DeptBeta)
  4. Employee A1 (DeptAlpha member)
  5. Employee A2 (DeptAlpha peer member — verifies same-department peer isolation)
  6. Employee B1 (DeptBeta member)
  7. Employee NoDept (no department assignment)
  8. Employee ExpiredDept (expired DeptAlpha role assignment — verifies safe invalid-assignment handling)
  9. Employee DeletedDept (soft-deleted department role — verifies safe invalid-assignment handling)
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
from datetime import date, timedelta
from pathlib import Path
from typing import Any

import pytest

BACKEND_DIR = Path(__file__).resolve().parents[1]
PG_BIN = Path(os.environ.get("ERP_CLOSURE_PG_BIN", r"C:\Program Files\PostgreSQL\18\bin"))
PG_PORT = 55554
PG_DB = "inhyma_feed_tasks_simplify"
API_PORT = 18154
BASE_API = f"http://127.0.0.1:{API_PORT}/api/v1"
TEST_PW = "FeedTasks!2026"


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
            try:
                return resp.status, json.loads(raw) if raw else None
            except Exception:
                return resp.status, raw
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
    raise RuntimeError("Feed/Tasks PG18 test server did not become healthy in time")


@pytest.fixture(scope="module")
def pg18_env():
    if not (PG_BIN / "initdb.exe").exists():
        pytest.skip(f"Local PostgreSQL 18 binaries not found at {PG_BIN}")

    temp_root = Path(tempfile.mkdtemp(prefix="inhyma_pg18_feed_tasks_"))
    pgdata = temp_root / "pgdata"
    pglog = temp_root / "postgres.log"
    backend_proc: subprocess.Popen | None = None
    be_log = None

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

        subprocess.run([sys.executable, "-m", "alembic", "upgrade", "head"], cwd=str(BACKEND_DIR), env=env, stdin=subprocess.DEVNULL, check=True, capture_output=True)
        subprocess.run([sys.executable, "-m", "scripts.seed"], cwd=str(BACKEND_DIR), env=env, stdin=subprocess.DEVNULL, check=True, capture_output=True)

        seed_code = f"""
import asyncio, json, os
from datetime import date, datetime, timedelta, timezone
from sqlalchemy.ext.asyncio import async_sessionmaker, create_async_engine
import app.main  # noqa: F401
from app.auth.security import hash_password
from app.org_structure.models import DepartmentLeadershipAssignment, LeadershipType, OrgRecordStatus
from app.rbac.models import Role, RoleAssignmentStatus, RoleAssignmentType, UserRole
from app.users.models import EmploymentStatus, User, UserStatus

async def run():
    eng = create_async_engine(os.environ['DATABASE_URL'], future=True)
    S = async_sessionmaker(eng, expire_on_commit=False)
    pw = hash_password({TEST_PW!r})
    now = datetime.now(timezone.utc)
    yesterday = date.today() - timedelta(days=1)

    async with S() as db:
        # Departments with ZERO feed.*/task.* role permissions!
        dept_alpha = Role(name='DeptAlpha', code='DALPHA', description='Department Alpha', is_system=False)
        dept_beta = Role(name='DeptBeta', code='DBETA', description='Department Beta', is_system=False)
        dept_deleted = Role(name='DeptDeleted', code='DDEL', description='Soft-deleted dept', is_system=False, deleted_at=now)
        db.add_all([dept_alpha, dept_beta, dept_deleted])
        await db.flush()

        seq = [900]
        async def mk_user(uname, display, dept_role=None, eff_to=None):
            seq[0] += 1
            u = User(
                username=uname,
                email=f'{{uname}}@feedtasks.local',
                employee_code=f'FT-{{seq[0]}}',
                first_name=display.split()[0],
                last_name=display.split()[-1],
                display_name=display,
                password_hash=pw,
                status=UserStatus.ACTIVE,
                employment_status=EmploymentStatus.ACTIVE,
                is_active=True,
                has_login=True,
                must_change_password=False,
                password_changed_at=now,
            )
            db.add(u)
            await db.flush()
            # Intentionally NO `user` role and NO manual feed.*/task.* overrides — proves zero-permission module access!
            if dept_role is not None:
                db.add(UserRole(
                    user_id=u.id,
                    role_id=dept_role.id,
                    assignment_type=RoleAssignmentType.PRIMARY,
                    status=RoleAssignmentStatus.ACTIVE,
                    is_primary=True,
                    effective_to=eff_to,
                ))
            await db.flush()
            return u

        mgr_a = await mk_user('ft_mgr_a', 'Manager Alpha', dept_role=dept_alpha)
        mgr_b = await mk_user('ft_mgr_b', 'Manager Beta', dept_role=dept_beta)
        emp_a1 = await mk_user('ft_emp_a1', 'Employee AlphaOne', dept_role=dept_alpha)
        emp_a2 = await mk_user('ft_emp_a2', 'Employee AlphaTwo', dept_role=dept_alpha)
        emp_b1 = await mk_user('ft_emp_b1', 'Employee BetaOne', dept_role=dept_beta)
        emp_nodept = await mk_user('ft_emp_nodept', 'Employee NoDept', dept_role=None)
        emp_expired = await mk_user('ft_emp_expired', 'Employee ExpiredDept', dept_role=dept_alpha, eff_to=yesterday)
        emp_deldept = await mk_user('ft_emp_deldept', 'Employee DeletedDept', dept_role=dept_deleted)

        db.add_all([
            DepartmentLeadershipAssignment(
                department_id=dept_alpha.id,
                employee_id=mgr_a.id,
                leadership_type=LeadershipType.PRIMARY_MANAGER,
                is_primary=True,
                status=OrgRecordStatus.ACTIVE,
            ),
            DepartmentLeadershipAssignment(
                department_id=dept_beta.id,
                employee_id=mgr_b.id,
                leadership_type=LeadershipType.PRIMARY_MANAGER,
                is_primary=True,
                status=OrgRecordStatus.ACTIVE,
            ),
        ])
        await db.commit()
        print(json.dumps({{
            'async_url': os.environ['DATABASE_URL'],
            'dept_alpha_id': str(dept_alpha.id),
            'dept_beta_id': str(dept_beta.id),
            'dept_deleted_id': str(dept_deleted.id),
            'mgr_a_id': str(mgr_a.id),
            'mgr_b_id': str(mgr_b.id),
            'emp_a1_id': str(emp_a1.id),
            'emp_a2_id': str(emp_a2.id),
            'emp_b1_id': str(emp_b1.id),
            'emp_nodept_id': str(emp_nodept.id),
            'emp_expired_id': str(emp_expired.id),
            'emp_deldept_id': str(emp_deldept.id),
        }}))
    await eng.dispose()

asyncio.run(run())
"""
        seed_res = subprocess.run(
            [sys.executable, "-c", seed_code],
            cwd=str(BACKEND_DIR), env=env, stdin=subprocess.DEVNULL, capture_output=True, text=True,
        )
        if seed_res.returncode != 0:
            raise RuntimeError(f"Seed failed: {seed_res.stdout}\n{seed_res.stderr}")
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
        if be_log is not None:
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


def _run_db_script(env: dict[str, str], code: str) -> str:
    res = subprocess.run(
        [sys.executable, "-c", code],
        cwd=str(BACKEND_DIR), env=env, stdin=subprocess.DEVNULL, capture_output=True, text=True,
    )
    assert res.returncode == 0, f"DB helper failed:\nSTDOUT: {res.stdout}\nSTDERR: {res.stderr}"
    return res.stdout.strip()


def test_01_feed_universal_access_for_all_authenticated_personas(pg18_env):
    """Every authenticated persona (with ZERO feed.* permissions) accesses Feed, reads posts, reacts, comments, and replies in own DMs; unauthenticated gets 401; feed.create/manage stay protected."""
    admin = _login("superadmin")
    mgr_a = _login("ft_mgr_a")
    mgr_b = _login("ft_mgr_b")
    emp_a1 = _login("ft_emp_a1")
    emp_a2 = _login("ft_emp_a2")
    emp_b1 = _login("ft_emp_b1")
    emp_nodept = _login("ft_emp_nodept")

    # Confirm non-admin personas have ZERO feed.* permissions and ZERO admin/cross-dept task.* permissions
    # (rbac/repository.py baseline provides only self-service task.* baseline; zero DB user_permissions/role_permissions exist)
    for p in (mgr_a, mgr_b, emp_a1, emp_a2, emp_b1, emp_nodept):
        perms = set(p["profile"]["permissions"])
        assert not any(code.startswith("feed.") for code in perms), f"Unexpected feed.* grant for {p['profile']['username']}: {perms}"
        assert not ({"task.all_view", "task.department_view", "task.manage", "task.delete"} & perms), (
            f"Unexpected elevated task.* grant for {p['profile']['username']}: {perms}"
        )

    # Unauthenticated request blocked (401)
    assert _http("GET", "/feed/posts")[0] == 401

    # Admin publishes company-wide announcement
    st_p, post_body = _http(
        "POST", "/feed/posts", token=admin["access_token"],
        body={"title": "All Hands Update", "content": "Welcome everyone to Q4.", "audience_type": "ALL", "status": "PUBLISHED"},
    )
    assert st_p == 201, f"Admin feed post failed: {st_p} {post_body}"
    post_id = post_body["data"]["id"]

    # Admin starts DM with Employee without department
    st_c, conv_body = _http(
        "POST", "/feed/conversations", token=admin["access_token"],
        body={"recipient_id": pg18_env["emp_nodept_id"]},
    )
    assert st_c == 201, f"Admin DM start failed: {st_c} {conv_body}"
    conv_id = conv_body["data"]["id"]

    # EVERY authenticated persona (with ZERO feed.* perms!) views posts, reacts, comments, and checks DMs
    for actor in (admin, mgr_a, mgr_b, emp_a1, emp_a2, emp_b1, emp_nodept):
        tok = actor["access_token"]
        st_l, list_body = _http("GET", "/feed/posts", token=tok)
        assert st_l == 200 and any(p["id"] == post_id for p in list_body["data"]["items"])
        assert _http("GET", f"/feed/posts/{post_id}", token=tok)[0] == 200
        assert _http("POST", f"/feed/posts/{post_id}/reactions", token=tok, body={"reaction_type": "LIKE"})[0] == 200
        st_cm, cm_body = _http("POST", f"/feed/posts/{post_id}/comments", token=tok, body={"content": f"Noted by {actor['profile']['username']}"})
        assert st_cm == 201, f"Comment failed for {actor['profile']['username']}: {st_cm} {cm_body}"
        assert _http("GET", "/feed/conversations", token=tok)[0] == 200
        assert _http("GET", "/feed/conversations/unread-count", token=tok)[0] == 200

    # Employee without department replies in their own DM -> 201
    st_dm, _ = _http(
        "POST", f"/feed/conversations/{conv_id}/messages", token=emp_nodept["access_token"],
        body={"content": "Received loud and clear!"},
    )
    assert st_dm == 201

    # Broadcast publishing (`feed.create`) & moderation (`feed.manage`) remain preserved
    assert _http("POST", "/feed/posts", token=emp_a1["access_token"], body={"title": "Blocked", "content": "No", "audience_type": "ALL"})[0] == 403
    assert _http("DELETE", f"/feed/posts/{post_id}", token=emp_a1["access_token"])[0] == 403


def test_02_enterprise_tasks_universal_module_access_and_department_lists(pg18_env):
    """Every authenticated persona opens Enterprise Tasks without task.view; /tasks/departments enforces Admin=all, DeptManager=own dept ONLY, Employee=empty."""
    admin = _login("superadmin")
    mgr_a = _login("ft_mgr_a")
    mgr_b = _login("ft_mgr_b")
    emp_a1 = _login("ft_emp_a1")
    emp_nodept = _login("ft_emp_nodept")

    assert _http("GET", "/tasks")[0] == 401

    for actor in (admin, mgr_a, mgr_b, emp_a1, emp_nodept):
        tok = actor["access_token"]
        assert _http("GET", "/tasks", token=tok)[0] == 200
        assert _http("GET", "/tasks/labels", token=tok)[0] == 200
        assert _http("GET", "/tasks/sprints", token=tok)[0] == 200
        assert _http("GET", "/tasks/templates", token=tok)[0] == 200
        assert _http("GET", "/tasks/saved-filters", token=tok)[0] == 200
        assert _http("GET", "/tasks/assignees", token=tok)[0] == 200
        assert _http("GET", "/tasks/escalate-options", token=tok)[0] == 200
        assert _http("GET", "/tasks/workload", token=tok)[0] == 200

    # /tasks/departments scoping
    admin_depts = {d["id"] for d in _http("GET", "/tasks/departments", token=admin["access_token"])[1]["data"]}
    assert pg18_env["dept_alpha_id"] in admin_depts
    assert pg18_env["dept_beta_id"] in admin_depts
    assert pg18_env["dept_deleted_id"] not in admin_depts

    mgr_a_depts = [d["id"] for d in _http("GET", "/tasks/departments", token=mgr_a["access_token"])[1]["data"]]
    assert mgr_a_depts == [pg18_env["dept_alpha_id"]], f"Manager A must see ONLY DeptAlpha, got {mgr_a_depts}"

    mgr_b_depts = [d["id"] for d in _http("GET", "/tasks/departments", token=mgr_b["access_token"])[1]["data"]]
    assert mgr_b_depts == [pg18_env["dept_beta_id"]], f"Manager B must see ONLY DeptBeta, got {mgr_b_depts}"

    assert _http("GET", "/tasks/departments", token=emp_a1["access_token"])[1]["data"] == []
    assert _http("GET", "/tasks/departments", token=emp_nodept["access_token"])[1]["data"] == []


def test_03_task_visibility_cross_department_isolation_and_invalid_dept_safety(pg18_env):
    """Admin sees all tasks; Dept Managers automatically see own + assigned dept tasks ONLY (strict cross-dept isolation); employees see own tasks only; missing/expired/deleted dept tasks are never exposed to unrelated managers."""
    admin = _login("superadmin")
    mgr_a = _login("ft_mgr_a")
    mgr_b = _login("ft_mgr_b")
    emp_a1 = _login("ft_emp_a1")
    emp_a2 = _login("ft_emp_a2")
    emp_b1 = _login("ft_emp_b1")
    emp_nodept = _login("ft_emp_nodept")
    emp_expired = _login("ft_emp_expired")
    emp_deldept = _login("ft_emp_deldept")

    def mk_task(actor, title, assignees=None):
        body = {"title": title, "priority": "MEDIUM", "status": "TODO"}
        if assignees:
            body["assignee_ids"] = assignees
        st, res = _http("POST", "/tasks", token=actor["access_token"], body=body)
        assert st == 201, f"Create task '{title}' failed for {actor['profile']['username']}: {st} {res}"
        return res["data"]["id"]

    t_a1 = mk_task(emp_a1, "Alpha Emp1 Private Task", [pg18_env["emp_a1_id"]])
    t_a2 = mk_task(emp_a2, "Alpha Emp2 Private Task", [pg18_env["emp_a2_id"]])
    t_b1 = mk_task(emp_b1, "Beta Emp1 Secret Task", [pg18_env["emp_b1_id"]])
    t_nodept = mk_task(emp_nodept, "NoDept Employee Task", [pg18_env["emp_nodept_id"]])
    t_expired = mk_task(emp_expired, "Expired Dept Assignment Task", [pg18_env["emp_expired_id"]])
    t_deldept = mk_task(emp_deldept, "Deleted Dept Assignment Task", [pg18_env["emp_deldept_id"]])
    t_mgr_a_own = mk_task(mgr_a, "Manager Alpha Own Task", [pg18_env["mgr_a_id"]])

    pg18_env.update({
        "t_a1": t_a1, "t_a2": t_a2, "t_b1": t_b1,
        "t_nodept": t_nodept, "t_expired": t_expired, "t_deldept": t_deldept,
    })

    # 1. Admin sees ALL 7 tasks across all departments and can filter by any department
    st_adm, adm_list = _http("GET", "/tasks?view=all", token=admin["access_token"])
    assert st_adm == 200
    adm_ids = {t["id"] for t in adm_list["data"]["items"]}
    assert {t_a1, t_a2, t_b1, t_nodept, t_expired, t_deldept, t_mgr_a_own}.issubset(adm_ids)
    assert _http("GET", f"/tasks?department_id={pg18_env['dept_beta_id']}", token=admin["access_token"])[0] == 200

    # 2. Department Manager A AUTOMATICALLY sees DeptAlpha tasks + own tasks, ZERO DeptBeta / NoDept / Expired / DeletedDept tasks!
    st_ma, ma_list = _http("GET", "/tasks?view=department", token=mgr_a["access_token"])
    assert st_ma == 200
    ma_ids = {t["id"] for t in ma_list["data"]["items"]}
    assert {t_a1, t_a2, t_mgr_a_own}.issubset(ma_ids)
    assert t_b1 not in ma_ids
    assert t_nodept not in ma_ids
    assert t_expired not in ma_ids
    assert t_deldept not in ma_ids

    # Even with view=all or search or assignee_id, Manager A gets ZERO cross-department leakage
    st_ma_all, ma_all = _http("GET", "/tasks?view=all&search=Beta%20Emp1", token=mgr_a["access_token"])
    assert st_ma_all == 200 and ma_all["data"]["items"] == []
    assert _http("GET", f"/tasks?department_id={pg18_env['dept_beta_id']}", token=mgr_a["access_token"])[0] == 403
    assert _http("GET", "/tasks?view=organization", token=mgr_a["access_token"])[0] == 403
    assert _http("GET", f"/tasks/{t_b1}", token=mgr_a["access_token"])[0] == 403
    assert _http("GET", f"/tasks/{t_nodept}", token=mgr_a["access_token"])[0] == 403
    assert _http("GET", f"/tasks/{t_expired}", token=mgr_a["access_token"])[0] == 403
    assert _http("GET", f"/tasks/{t_deldept}", token=mgr_a["access_token"])[0] == 403

    # Manager A in view=my sees ONLY own tasks (not t_a1/t_a2)
    ma_my_ids = {t["id"] for t in _http("GET", "/tasks?view=my", token=mgr_a["access_token"])[1]["data"]["items"]}
    assert t_mgr_a_own in ma_my_ids and t_a1 not in ma_my_ids

    # 3. Department Manager B sees DeptBeta task ONLY, blocked (403) on DeptAlpha / NoDept / Expired / DeletedDept
    mb_ids = {t["id"] for t in _http("GET", "/tasks?view=department", token=mgr_b["access_token"])[1]["data"]["items"]}
    assert t_b1 in mb_ids
    assert {t_a1, t_a2, t_nodept, t_expired, t_deldept}.isdisjoint(mb_ids)
    assert _http("GET", f"/tasks/{t_a1}", token=mgr_b["access_token"])[0] == 403
    assert _http("GET", f"/tasks?department_id={pg18_env['dept_alpha_id']}", token=mgr_b["access_token"])[0] == 403

    # 4. Normal Employee A1 sees ONLY own task t_a1 — NEVER same-dept peer t_a2 or other dept t_b1!
    ea1_ids = {t["id"] for t in _http("GET", "/tasks?view=my", token=emp_a1["access_token"])[1]["data"]["items"]}
    assert ea1_ids == {t_a1}
    assert _http("GET", f"/tasks/{t_a2}", token=emp_a1["access_token"])[0] == 403
    assert _http("GET", f"/tasks/{t_b1}", token=emp_a1["access_token"])[0] == 403
    assert _http("GET", "/tasks?view=department", token=emp_a1["access_token"])[0] == 403
    assert _http("GET", f"/tasks?department_id={pg18_env['dept_alpha_id']}", token=emp_a1["access_token"])[0] == 403

    # 5. Employee without department sees ONLY own task t_nodept
    nd_ids = {t["id"] for t in _http("GET", "/tasks", token=emp_nodept["access_token"])[1]["data"]["items"]}
    assert nd_ids == {t_nodept}
    assert _http("GET", f"/tasks/{t_a1}", token=emp_nodept["access_token"])[0] == 403


def test_04_dynamic_department_change_updates_manager_visibility_automatically(pg18_env):
    """Moving an employee from DeptAlpha -> DeptBeta immediately revokes DeptAlpha Manager visibility and automatically grants DeptBeta Manager visibility (zero manual grants)."""
    mgr_a = _login("ft_mgr_a")
    mgr_b = _login("ft_mgr_b")
    t_a1 = pg18_env["t_a1"]

    # Before move: Manager A sees t_a1 (200), Manager B blocked (403)
    assert _http("GET", f"/tasks/{t_a1}", token=mgr_a["access_token"])[0] == 200
    assert _http("GET", f"/tasks/{t_a1}", token=mgr_b["access_token"])[0] == 403

    # Transfer emp_a1 from DeptAlpha -> DeptBeta in DB (deactivate DeptAlpha UserRole, add active DeptBeta UserRole)
    _run_db_script(
        pg18_env["env"],
        f"""
import asyncio, os, uuid
from sqlalchemy import update
from sqlalchemy.ext.asyncio import async_sessionmaker, create_async_engine
import app.main  # noqa: F401
from app.rbac.models import RoleAssignmentStatus, RoleAssignmentType, UserRole

async def run():
    eng = create_async_engine(os.environ['DATABASE_URL'], future=True)
    S = async_sessionmaker(eng, expire_on_commit=False)
    async with S() as db:
        await db.execute(
            update(UserRole)
            .where(UserRole.user_id == uuid.UUID({pg18_env['emp_a1_id']!r}), UserRole.role_id == uuid.UUID({pg18_env['dept_alpha_id']!r}))
            .values(status=RoleAssignmentStatus.INACTIVE)
        )
        db.add(UserRole(
            user_id=uuid.UUID({pg18_env['emp_a1_id']!r}),
            role_id=uuid.UUID({pg18_env['dept_beta_id']!r}),
            assignment_type=RoleAssignmentType.PRIMARY,
            status=RoleAssignmentStatus.ACTIVE,
            is_primary=True,
        ))
        await db.commit()
    await eng.dispose()
asyncio.run(run())
""",
    )

    # Immediately after transfer (with SAME existing tokens, ZERO manual permission edits):
    # - Manager A loses access (403 & excluded from list)
    # - Manager B automatically gains access (200 & included in DeptBeta list)!
    assert _http("GET", f"/tasks/{t_a1}", token=mgr_a["access_token"])[0] == 403
    ma_ids_after = {t["id"] for t in _http("GET", "/tasks?view=department", token=mgr_a["access_token"])[1]["data"]["items"]}
    assert t_a1 not in ma_ids_after

    assert _http("GET", f"/tasks/{t_a1}", token=mgr_b["access_token"])[0] == 200
    mb_ids_after = {t["id"] for t in _http("GET", "/tasks?view=department", token=mgr_b["access_token"])[1]["data"]["items"]}
    assert t_a1 in mb_ids_after

    # Move emp_a1 back to DeptAlpha for remaining workflow tests
    _run_db_script(
        pg18_env["env"],
        f"""
import asyncio, os, uuid
from sqlalchemy import delete, update
from sqlalchemy.ext.asyncio import async_sessionmaker, create_async_engine
import app.main  # noqa: F401
from app.rbac.models import RoleAssignmentStatus, UserRole

async def run():
    eng = create_async_engine(os.environ['DATABASE_URL'], future=True)
    S = async_sessionmaker(eng, expire_on_commit=False)
    async with S() as db:
        await db.execute(
            delete(UserRole)
            .where(UserRole.user_id == uuid.UUID({pg18_env['emp_a1_id']!r}), UserRole.role_id == uuid.UUID({pg18_env['dept_beta_id']!r}))
        )
        await db.execute(
            update(UserRole)
            .where(UserRole.user_id == uuid.UUID({pg18_env['emp_a1_id']!r}), UserRole.role_id == uuid.UUID({pg18_env['dept_alpha_id']!r}))
            .values(status=RoleAssignmentStatus.ACTIVE)
        )
        await db.commit()
    await eng.dispose()
asyncio.run(run())
""",
    )
    assert _http("GET", f"/tasks/{t_a1}", token=mgr_a["access_token"])[0] == 200
    assert _http("GET", f"/tasks/{t_a1}", token=mgr_b["access_token"])[0] == 403


def test_05_task_actions_assignment_completion_and_same_dept_peer_protection(pg18_env):
    """Employees create/update/complete own tasks; assignees cannot reassign; same-dept peer cannot modify/delete another employee's task; Dept Manager acts within own dept only; delete stays protected (RBAC-BUG-015)."""
    admin = _login("superadmin")
    mgr_a = _login("ft_mgr_a")
    mgr_b = _login("ft_mgr_b")
    emp_a1 = _login("ft_emp_a1")
    emp_a2 = _login("ft_emp_a2")
    t_a1 = pg18_env["t_a1"]
    t_b1 = pg18_env["t_b1"]

    # 1. Employee A1 creates a task and assigns it to Employee A2
    st_cr, body_cr = _http(
        "POST", "/tasks", token=emp_a1["access_token"],
        body={"title": "DeptAlpha Collaborative Deliverable", "priority": "HIGH", "status": "TODO"},
    )
    assert st_cr == 201
    collab_id = body_cr["data"]["id"]

    st_asg, _ = _http(
        "POST", f"/tasks/{collab_id}/assign", token=emp_a1["access_token"],
        body={"user_ids": [pg18_env["emp_a2_id"]], "assignment_role": "ASSIGNEE"},
    )
    assert st_asg == 200

    # 2. Employee A2 (active assignee) updates, adds subtask, comments, and completes the task -> 200
    assert _http("PATCH", f"/tasks/{collab_id}", token=emp_a2["access_token"], body={"status": "IN_PROGRESS"})[0] == 200
    assert _http("POST", f"/tasks/{collab_id}/subtasks", token=emp_a2["access_token"], body={"title": "Verify checklist"})[0] in (200, 201)
    assert _http("POST", f"/tasks/{collab_id}/comment", token=emp_a2["access_token"], body={"message": "Completed verification"})[0] in (200, 201)
    assert _http("PATCH", f"/tasks/{collab_id}", token=emp_a2["access_token"], body={"status": "DONE"})[0] == 200

    # 3. Employee A2 (active assignee, NOT creator, NOT manager) CANNOT reassign -> 403!
    assert _http(
        "POST", f"/tasks/{collab_id}/assign", token=emp_a2["access_token"],
        body={"user_ids": [pg18_env["emp_a1_id"]], "assignment_role": "ASSIGNEE"},
    )[0] == 403

    # 4. Same-department peer isolation: Emp A2 CANNOT modify, comment on, assign, or delete Emp A1's private task t_a1!
    assert _http("PATCH", f"/tasks/{t_a1}", token=emp_a2["access_token"], body={"title": "Peer Tamper"})[0] == 403
    assert _http("POST", f"/tasks/{t_a1}/comment", token=emp_a2["access_token"], body={"message": "Peer Spy"})[0] == 403
    assert _http("POST", f"/tasks/{t_a1}/assign", token=emp_a2["access_token"], body={"user_ids": [pg18_env["emp_a2_id"]], "assignment_role": "ASSIGNEE"})[0] == 403
    assert _http("DELETE", f"/tasks/{t_a1}", token=emp_a2["access_token"])[0] == 403

    # 5. Dept Manager A acts within DeptAlpha (update + assign -> 200), CANNOT delete without task.delete (403), CANNOT touch DeptBeta (403)!
    assert _http("PATCH", f"/tasks/{t_a1}", token=mgr_a["access_token"], body={"priority": "HIGH"})[0] == 200
    assert _http("POST", f"/tasks/{t_a1}/assign", token=mgr_a["access_token"], body={"user_ids": [pg18_env["emp_a1_id"]], "assignment_role": "ASSIGNEE"})[0] == 200
    assert _http("DELETE", f"/tasks/{t_a1}", token=mgr_a["access_token"])[0] == 403
    assert _http("PATCH", f"/tasks/{t_b1}", token=mgr_a["access_token"], body={"priority": "LOW"})[0] == 403
    assert _http("PATCH", f"/tasks/{t_a1}", token=mgr_b["access_token"], body={"priority": "LOW"})[0] == 403

    # 6. Admin can manage & soft-delete across departments
    assert _http("DELETE", f"/tasks/{collab_id}", token=admin["access_token"])[0] == 200


def test_06_escalation_workflow_hierarchy_and_audit_history(pg18_env):
    """Employees escalate own assigned tasks through the existing escalation hierarchy with audit history preserved; peers and cross-dept managers are blocked (403)."""
    mgr_a = _login("ft_mgr_a")
    mgr_b = _login("ft_mgr_b")
    emp_a1 = _login("ft_emp_a1")
    emp_a2 = _login("ft_emp_a2")
    t_a1 = pg18_env["t_a1"]
    sla_date = (date.today() + timedelta(days=2)).isoformat()

    # Escalation options for emp_a1 list ONLY their current department's manager (mgr_a) in department_managers
    st_opt, opt_body = _http("GET", "/tasks/escalate-options", token=emp_a1["access_token"])
    assert st_opt == 200
    dept_mgr_ids = {m["user_id"] for m in opt_body["data"]["department_managers"]}
    assert pg18_env["mgr_a_id"] in dept_mgr_ids
    assert pg18_env["mgr_b_id"] not in dept_mgr_ids

    # emp_a1 escalates own assigned task t_a1 to mgr_a -> 200
    st_esc, esc_body = _http(
        "POST", f"/tasks/{t_a1}/escalate", token=emp_a1["access_token"],
        body={
            "to_user": pg18_env["mgr_a_id"],
            "reason": "Vendor approval blocker on DeptAlpha deliverable",
            "escalation_type": "DEPARTMENT_MANAGER",
            "due_date": sla_date,
        },
    )
    assert st_esc in (200, 201), f"Employee own-task escalation failed: {st_esc} {esc_body}"
    esc_id = esc_body["data"]["id"]

    # Verify timeline records TASK_ESCALATED and audit_logs persists TaskEscalation entry
    st_tl, tl_body = _http("GET", f"/tasks/{t_a1}/timeline", token=emp_a1["access_token"])
    assert st_tl == 200
    assert any(ev["event_type"] == "TASK_ESCALATED" for ev in tl_body["data"])

    audit_count = _run_db_script(
        pg18_env["env"],
        f"""
import asyncio, os
from sqlalchemy import func, select
from sqlalchemy.ext.asyncio import async_sessionmaker, create_async_engine
import app.main  # noqa: F401
from app.audit.models import AuditLog

async def run():
    eng = create_async_engine(os.environ['DATABASE_URL'], future=True)
    S = async_sessionmaker(eng, expire_on_commit=False)
    async with S() as db:
        cnt = await db.scalar(select(func.count()).select_from(AuditLog).where(AuditLog.entity_type == 'TaskEscalation', AuditLog.entity_id == {esc_id!r}))
        print(cnt or 0)
    await eng.dispose()
asyncio.run(run())
""",
    )
    assert int(audit_count) >= 1, "TaskEscalation audit history record missing!"

    # Same-dept peer emp_a2 and cross-dept Manager B CANNOT escalate t_a1 -> 403!
    assert _http(
        "POST", f"/tasks/{t_a1}/escalate", token=emp_a2["access_token"],
        body={"to_user": pg18_env["mgr_a_id"], "reason": "Unauthorized peer escalation", "due_date": sla_date},
    )[0] == 403
    assert _http(
        "POST", f"/tasks/{t_a1}/escalate", token=mgr_b["access_token"],
        body={"to_user": pg18_env["mgr_a_id"], "reason": "Cross-dept manager escalation", "due_date": sla_date},
    )[0] == 403

    # Dept Manager A CAN escalate own department task t_a1 -> 200
    st_me, _ = _http(
        "POST", f"/tasks/{t_a1}/escalate", token=mgr_a["access_token"],
        body={"to_user": pg18_env["mgr_b_id"], "reason": "Escalating cross-team dependency", "due_date": sla_date},
    )
    assert st_me in (200, 201)


def test_07_technical_tasks_remains_strictly_permission_gated(pg18_env):
    """Technical Tasks was NOT modified and continues to require technicaltask.* permissions."""
    emp_a1 = _login("ft_emp_a1")
    st, _ = _http("GET", "/technical-tasks", token=emp_a1["access_token"])
    assert st == 403, f"Technical Tasks must remain permission-gated (403), got {st}"
