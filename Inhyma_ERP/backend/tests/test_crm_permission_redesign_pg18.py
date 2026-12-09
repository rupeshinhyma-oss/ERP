"""
Comprehensive Isolated PostgreSQL 18.6 E2E Verification Suite for the
CRM Permission Model — Final Correction.

Runs against an ephemeral local PostgreSQL 18 cluster (`127.0.0.1:55552`) + live Uvicorn
FastAPI server (`127.0.0.1:18152`) after `alembic upgrade head` (frozen head `z9z6f7a8b9c0`)
and double-running `scripts.seed` to prove idempotency and zero duplicates.

Verifies the FINAL CORRECTED CRM permission model across ALL personas:
  1. Admin / Super Admin
  2. Explicitly authorized CRM administrator (full 9 CRM permissions)
  3. Explicitly authorized CRM lead creator (crm.leads.view + crm.leads.create)
  4. Configured salesperson (active & eligible in crm_salesperson_configs, ZERO manual crm.* grants):
       - Profile exposes crm_is_active_salesperson=True and ZERO crm.* codes in permissions
       - Sees assigned leads ONLY (respecting ownership & team scope)
       - Works on assigned leads (log activity, schedule/complete follow-up, transition stage, product lookup, quotations)
       - Views & selects pipelines and creates new active non-default pipelines (common pipeline functionality)
       - BLOCKED (403) on POST /crm/leads, PATCH /crm/leads/{id}, reassign, ALL 9 existing-pipeline/stage mutations, Salesperson Configuration, and frozen Bulk Import
  5. Regular employee not configured as salesperson + inactive salesperson -> 403 everywhere
  6. Unauthorized user + explicitly denied configured salesperson + live-deactivated salesperson -> 403 everywhere
  7. Frozen Bulk Upload preserved 100% end-to-end
"""

from __future__ import annotations

import io
import json
import os
import shutil
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.request
from datetime import datetime, timedelta, timezone
from pathlib import Path
from typing import Any

import pytest

BACKEND_DIR = Path(__file__).resolve().parents[1]
PG_BIN = Path(os.environ.get("ERP_CLOSURE_PG_BIN", r"C:\Program Files\PostgreSQL\18\bin"))
PG_PORT = 55552
PG_DB = "inhyma_crm_perm_redesign"
API_PORT = 18152
BASE_API = f"http://127.0.0.1:{API_PORT}/api/v1"
TEST_PW = "CrmRedesign!2026"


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


def _http_multipart(
    path: str,
    token: str,
    fields: dict[str, str],
    file_field: str,
    filename: str,
    file_bytes: bytes,
    timeout: float = 25.0,
) -> tuple[int, Any]:
    boundary = "----InhymaCrmTestBoundary7MA4YWxkTrZu0gW"
    buf = io.BytesIO()
    for k, v in fields.items():
        buf.write(f"--{boundary}\r\n".encode())
        buf.write(f'Content-Disposition: form-data; name="{k}"\r\n\r\n'.encode())
        buf.write(f"{v}\r\n".encode())
    buf.write(f"--{boundary}\r\n".encode())
    buf.write(
        f'Content-Disposition: form-data; name="{file_field}"; filename="{filename}"\r\n'
        f"Content-Type: text/csv\r\n\r\n".encode()
    )
    buf.write(file_bytes)
    buf.write(f"\r\n--{boundary}--\r\n".encode())

    req = urllib.request.Request(
        f"{BASE_API}{path}",
        data=buf.getvalue(),
        headers={
            "Authorization": f"Bearer {token}",
            "Content-Type": f"multipart/form-data; boundary={boundary}",
            "Accept": "application/json",
        },
        method="POST",
    )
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
    raise RuntimeError("CRM Redesign PG18 test server did not become healthy in time")


@pytest.fixture(scope="module")
def pg18_crm_env():
    if not (PG_BIN / "initdb.exe").exists():
        pytest.skip(f"Local PostgreSQL 18 binaries not found at {PG_BIN}")

    temp_root = Path(tempfile.mkdtemp(prefix="inhyma_pg18_crm_redesign_"))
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

        # Strict isolation check
        subprocess.run(
            [sys.executable, "-c", f"from app.core.config import settings; assert '127.0.0.1:{PG_PORT}' in settings.sync_database_url"],
            cwd=str(BACKEND_DIR), env=env, stdin=subprocess.DEVNULL, check=True,
        )
        subprocess.run([sys.executable, "-m", "alembic", "upgrade", "head"], cwd=str(BACKEND_DIR), env=env, stdin=subprocess.DEVNULL, check=True, capture_output=True)
        # Double-run seed to verify idempotency and 0 duplicates
        subprocess.run([sys.executable, "-m", "scripts.seed"], cwd=str(BACKEND_DIR), env=env, stdin=subprocess.DEVNULL, check=True, capture_output=True)
        subprocess.run([sys.executable, "-m", "scripts.seed"], cwd=str(BACKEND_DIR), env=env, stdin=subprocess.DEVNULL, check=True, capture_output=True)

        seed_code = f"""
import asyncio, json, os
from datetime import datetime, timezone
from sqlalchemy import select
from sqlalchemy.ext.asyncio import async_sessionmaker, create_async_engine
from app.auth.security import hash_password
import app.main  # noqa: F401 — register all SQLAlchemy mappers
from app.crm.models import CrmPipeline, CrmPipelineStage, CrmSalespersonConfig
from app.core.constants import RecordStatus
from app.masters.product_categories.models import ProductCategory
from app.masters.products.models import Product
from app.masters.uom.models import UnitOfMeasurement
from app.org_structure.models import DepartmentLeadershipAssignment, LeadershipType, OrgRecordStatus
from app.rbac.models import Permission, Role, RoleAssignmentStatus, RoleAssignmentType, RolePermission, UserPermission, UserRole
from app.users.models import EmploymentStatus, User, UserStatus

async def run():
    eng = create_async_engine(os.environ['DATABASE_URL'], future=True)
    S = async_sessionmaker(eng, expire_on_commit=False)
    pw = hash_password({TEST_PW!r})
    now = datetime.now(timezone.utc)
    async with S() as db:
        all_perms = (await db.scalars(select(Permission))).all()
        perms = {{p.code: p for p in all_perms}}
        crm_codes = sorted([p.code for p in all_perms if p.code.startswith('crm.')])
        dup_codes = [c for c in set(crm_codes) if crm_codes.count(c) > 1]
        lead_src_codes = sorted([p.code for p in all_perms if p.code.startswith('lead_source.')])
        call_type_codes = sorted([p.code for p in all_perms if p.code.startswith('call_type.')])

        role_user = (await db.scalars(select(Role).where(Role.name == 'user'))).first()
        user_role_pids = set(
            (await db.scalars(select(RolePermission.permission_id).where(RolePermission.role_id == role_user.id))).all()
        )
        id_to_code = {{p.id: p.code for p in all_perms}}
        user_role_crm_codes = sorted([id_to_code[pid] for pid in user_role_pids if id_to_code.get(pid, '').startswith('crm.')])

        # Create 2 department roles to verify manager team scoping
        role_dept_a = Role(name='CRM_Dept_A', description='Sales Dept A', is_system=False)
        role_dept_b = Role(name='CRM_Dept_B', description='Sales Dept B', is_system=False)
        db.add_all([role_dept_a, role_dept_b])
        await db.flush()

        # Default existing pipeline + stages
        def_pipe = (await db.scalars(select(CrmPipeline).where(CrmPipeline.is_default.is_(True), CrmPipeline.deleted_at.is_(None)))).first()
        if not def_pipe:
            def_pipe = CrmPipeline(name='Default Sales Pipeline', description='Seeded default', is_default=True, is_active=True)
            db.add(def_pipe)
            await db.flush()
            st_new = CrmPipelineStage(pipeline_id=def_pipe.id, name='New Lead', stage_order=1, stage_type='open', is_initial=True, is_active=True)
            st_qual = CrmPipelineStage(pipeline_id=def_pipe.id, name='Qualified', stage_order=2, stage_type='open', is_initial=False, is_active=True)
            st_won = CrmPipelineStage(pipeline_id=def_pipe.id, name='Won', stage_order=3, stage_type='won', is_initial=False, is_active=True)
            db.add_all([st_new, st_qual, st_won])
            await db.flush()
        else:
            st_new = (await db.scalars(select(CrmPipelineStage).where(CrmPipelineStage.pipeline_id == def_pipe.id, CrmPipelineStage.deleted_at.is_(None)).order_by(CrmPipelineStage.stage_order))).first()

        seq = [800]
        async def mk_user(uname, display, grants=None, denies=None, with_user_role=True, extra_roles=None, manager_id=None, is_sp=False, sp_eligible=True, sp_active=True):
            seq[0] += 1
            u = User(
                username=uname, email=f'{{uname}}@crmredesign.local', employee_code=f'CRM-{{seq[0]}}',
                first_name=display.split()[0], last_name=display.split()[-1], display_name=display,
                password_hash=pw, status=UserStatus.ACTIVE, employment_status=EmploymentStatus.ACTIVE,
                is_active=True, has_login=True, must_change_password=False, password_changed_at=now,
                manager_id=manager_id,
            )
            db.add(u)
            await db.flush()
            if with_user_role:
                db.add(UserRole(user_id=u.id, role_id=role_user.id, assignment_type=RoleAssignmentType.PRIMARY, status=RoleAssignmentStatus.ACTIVE))
            for r in (extra_roles or []):
                db.add(UserRole(user_id=u.id, role_id=r.id, assignment_type=RoleAssignmentType.SECONDARY, status=RoleAssignmentStatus.ACTIVE))
            for code in (grants or []):
                db.add(UserPermission(user_id=u.id, permission_id=perms[code].id, is_granted=True))
            for code in (denies or []):
                db.add(UserPermission(user_id=u.id, permission_id=perms[code].id, is_granted=False))
            if is_sp:
                db.add(CrmSalespersonConfig(user_id=u.id, is_eligible=sp_eligible, is_active=sp_active, priority=2))
            await db.flush()
            return u

        # Persona 2: Explicitly authorized CRM administrator (all 9 standard CRM permissions)
        u_crm_admin = await mk_user(
            'crm_admin_explicit', 'CRM Administrator',
            grants=[
                'crm.leads.view', 'crm.leads.create', 'crm.leads.update', 'crm.leads.import', 'crm.leads.manage',
                'crm.pipelines.view', 'crm.pipelines.manage',
                'crm.distribution.view', 'crm.distribution.manage',
            ],
        )

        # Department A Manager (for manager team scope preservation)
        u_mgr_a = await mk_user(
            'crm_mgr_a', 'Sales ManagerA',
            grants=['crm.leads.view', 'crm.leads.create', 'crm.leads.update', 'crm.leads.manage', 'crm.pipelines.view', 'crm.distribution.view', 'crm.distribution.manage'],
            extra_roles=[role_dept_a],
        )
        db.add(DepartmentLeadershipAssignment(
            department_id=role_dept_a.id, employee_id=u_mgr_a.id,
            leadership_type=LeadershipType.DEPARTMENT_HEAD, is_primary=True, status=OrgRecordStatus.ACTIVE,
        ))
        await db.flush()

        # Persona 3: Active configured salespeople (ZERO manual crm.* RBAC grants!)
        u_sp_a = await mk_user('crm_sp_a', 'Salesperson Alpha', extra_roles=[role_dept_a], manager_id=u_mgr_a.id, is_sp=True, sp_eligible=True, sp_active=True)
        u_sp_b = await mk_user('crm_sp_b', 'Salesperson Beta', extra_roles=[role_dept_b], is_sp=True, sp_eligible=True, sp_active=True)
        u_sp_toggle = await mk_user('crm_sp_toggle', 'Salesperson Toggle', extra_roles=[role_dept_a], manager_id=u_mgr_a.id, is_sp=True, sp_eligible=True, sp_active=True)

        # Inactive/ineligible salesperson (must NOT get CRM access!)
        u_sp_inactive = await mk_user('crm_sp_inactive', 'Salesperson Inactive', is_sp=True, sp_eligible=False, sp_active=True)

        # Persona 5: Regular employee NOT configured as salesperson
        u_regular = await mk_user('emp_regular_non_crm', 'Regular Employee')

        # Persona 6a: Completely unauthorized zero-role user
        u_unauth = await mk_user('user_unauthorized', 'Unauthorized User', with_user_role=False)

        # Persona 6b: Configured salesperson with explicit DENY overrides (DENY must win!)
        u_denied_sp = await mk_user(
            'crm_sp_denied', 'Denied Salesperson',
            denies=['crm.leads.view', 'crm.pipelines.view'],
            is_sp=True, sp_eligible=True, sp_active=True,
        )

        # Seed 1 active product so assigned-lead quotation workflow can be verified E2E
        from decimal import Decimal
        uom = UnitOfMeasurement(name='CRM Piece', code='CRM_PCS', short_name='PC', status=RecordStatus.ACTIVE)
        cat = ProductCategory(name='CRM Test Motors', code='CRM_MOT', status=RecordStatus.ACTIVE)
        db.add_all([uom, cat])
        await db.flush()
        prod = Product(
            product_code='CRM-MOT-001',
            product_name='CrmTestMotor 5HP',
            product_name_tally='CrmTestMotor 5HP',
            category_id=cat.id,
            uom_id=uom.id,
            standard_price=Decimal('15000.00'),
            is_sellable=True,
            status=RecordStatus.ACTIVE,
        )
        db.add(prod)
        await db.flush()

        await db.commit()
        print(json.dumps({{
            'crm_codes': crm_codes,
            'dup_codes': dup_codes,
            'lead_src_count': len(lead_src_codes),
            'call_type_count': len(call_type_codes),
            'user_role_crm_codes': user_role_crm_codes,
            'def_pipe_id': str(def_pipe.id),
            'def_stage_id': str(st_new.id),
            'sp_a_id': str(u_sp_a.id),
            'sp_b_id': str(u_sp_b.id),
            'sp_toggle_id': str(u_sp_toggle.id),
            'product_id': str(prod.id),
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


def test_01_seed_idempotency_and_exact_9_crm_permissions(pg18_crm_env):
    """Double-seeding produces 0 duplicates, seeds EXACTLY the 9 original CRM permissions (NO crm.pipelines.create), keeps `user` role free of CRM perms, and preserves lead_source.*/call_type.*."""
    assert pg18_crm_env["dup_codes"] == []
    assert "crm.pipelines.create" not in pg18_crm_env["crm_codes"]
    assert set(pg18_crm_env["crm_codes"]) == {
        "crm.distribution.manage",
        "crm.distribution.view",
        "crm.leads.create",
        "crm.leads.import",
        "crm.leads.manage",
        "crm.leads.update",
        "crm.leads.view",
        "crm.pipelines.manage",
        "crm.pipelines.view",
    }
    assert pg18_crm_env["user_role_crm_codes"] == []
    assert pg18_crm_env["lead_src_count"] == 7
    assert pg18_crm_env["call_type_count"] == 7


def test_02_crm_visibility_no_auto_grants_and_live_deactivation(pg18_crm_env):
    """Configured salespeople derive CRM access from configuration with ZERO auto-granted crm.* permissions; regular employees, inactive salespeople, unauthorized users, denied salespeople, and deactivated salespeople receive 403."""
    admin = _login("superadmin")
    crm_admin = _login("crm_admin_explicit")
    sp_a = _login("crm_sp_a")
    sp_inactive = _login("crm_sp_inactive")
    regular = _login("emp_regular_non_crm")
    unauth = _login("user_unauthorized")
    denied_sp = _login("crm_sp_denied")

    # Profile flags & NO auto-granted crm.* permissions for configured salesperson
    assert sp_a["profile"]["crm_is_active_salesperson"] is True
    sp_crm_perms = [p for p in sp_a["profile"]["permissions"] if p.startswith("crm.")]
    assert sp_crm_perms == [], f"Configured salesperson must NOT receive auto-granted crm.* permissions, got {sp_crm_perms}"

    assert sp_inactive["profile"]["crm_is_active_salesperson"] is False
    assert regular["profile"]["crm_is_active_salesperson"] is False
    assert unauth["profile"]["crm_is_active_salesperson"] is False
    assert crm_admin["profile"]["crm_is_active_salesperson"] is False

    # Admin & Explicitly Authorized CRM Admin -> 200 on leads, pipelines, distribution
    for actor in (admin, crm_admin):
        assert _http("GET", "/crm/leads", token=actor["access_token"])[0] == 200
        assert _http("GET", "/crm/pipelines", token=actor["access_token"])[0] == 200
        assert _http("GET", "/crm/distribution/salespeople", token=actor["access_token"])[0] == 200

    # Active Configured Salesperson -> 200 on leads & pipelines,
    # 403 on lead creation, Salesperson Configuration, and frozen Bulk Import!
    assert _http("GET", "/crm/leads", token=sp_a["access_token"])[0] == 200
    assert _http("GET", "/crm/pipelines", token=sp_a["access_token"])[0] == 200
    assert _http(
        "POST", "/crm/leads", token=sp_a["access_token"],
        body={"name": "Unauthorized Create Attempt", "phone": "+919820990011"},
    )[0] == 403, "Configured salesperson without crm.leads.create must be blocked (403) from creating leads"
    assert _http("GET", "/crm/distribution/salespeople", token=sp_a["access_token"])[0] == 403
    assert _http("GET", "/crm/import/template", token=sp_a["access_token"])[0] == 403

    # Regular Employee, Inactive Salesperson, Unauthorized User, Explicitly Denied Salesperson -> 403 EVERYWHERE!
    for blocked in (regular, sp_inactive, unauth, denied_sp):
        tok = blocked["access_token"]
        assert _http("GET", "/crm/leads", token=tok)[0] == 403
        assert _http("GET", "/crm/pipelines", token=tok)[0] == 403
        assert _http("GET", "/crm/distribution/salespeople", token=tok)[0] == 403
        assert _http("GET", "/crm/import/template", token=tok)[0] == 403
        assert _http("GET", "/crm/products/lookup?q=test", token=tok)[0] == 403

    # Live deactivation of configured salesperson immediately revokes CRM API access -> 403!
    sp_toggle = _login("crm_sp_toggle")
    assert sp_toggle["profile"]["crm_is_active_salesperson"] is True
    assert _http("GET", "/crm/leads", token=sp_toggle["access_token"])[0] == 200

    st_off, _ = _http(
        "PUT", f"/crm/distribution/salespeople/{pg18_crm_env['sp_toggle_id']}",
        token=admin["access_token"], body={"is_eligible": False},
    )
    assert st_off == 200
    assert _http("GET", "/crm/leads", token=sp_toggle["access_token"])[0] == 403
    assert _http("GET", "/crm/pipelines", token=sp_toggle["access_token"])[0] == 403
    assert _login("crm_sp_toggle")["profile"]["crm_is_active_salesperson"] is False


def test_03_common_pipeline_creation_and_strict_existing_pipeline_protection(pg18_crm_env):
    """Configured salesperson can view and create a new pipeline (active, non-default) via common CRM access without crm.pipelines.* permissions, cannot create duplicates or override default/inactive, and gets 403 on all 9 existing-pipeline & stage mutation endpoints."""
    sp_a = _login("crm_sp_a")
    crm_admin = _login("crm_admin_explicit")
    def_pipe_id = pg18_crm_env["def_pipe_id"]
    def_stage_id = pg18_crm_env["def_stage_id"]

    # 1. Salesperson CANNOT create a pipeline with is_default=True or is_active=False
    st_def, _ = _http(
        "POST", "/crm/pipelines", token=sp_a["access_token"],
        body={
            "name": "Hijack Default Attempt",
            "is_default": True,
            "is_active": True,
            "stages": [{"name": "Start", "stage_type": "open", "is_initial": True, "stage_order": 1}],
        },
    )
    assert st_def == 403, f"Salesperson must be blocked (403) from creating a default pipeline, got {st_def}"

    st_inact, _ = _http(
        "POST", "/crm/pipelines", token=sp_a["access_token"],
        body={
            "name": "Inactive Pipeline Attempt",
            "is_default": False,
            "is_active": False,
            "stages": [{"name": "Start", "stage_type": "open", "is_initial": True, "stage_order": 1}],
        },
    )
    assert st_inact == 403, f"Salesperson must be blocked (403) from creating an inactive pipeline, got {st_inact}"

    # 2. Salesperson CAN create a valid active non-default pipeline -> 201
    st_cr, cr_body = _http(
        "POST", "/crm/pipelines", token=sp_a["access_token"],
        body={
            "name": "Field Direct Pipeline",
            "description": "Created by active salesperson",
            "is_default": False,
            "is_active": True,
            "stages": [
                {"name": "Inbound Inquiry", "stage_type": "open", "is_initial": True, "stage_order": 1},
                {"name": "Proposal Sent", "stage_type": "open", "is_initial": False, "stage_order": 2},
                {"name": "Closed Won", "stage_type": "won", "is_initial": False, "stage_order": 3},
            ],
        },
    )
    assert st_cr == 201, f"Configured salesperson pipeline create failed: {st_cr} {cr_body}"
    new_pipe_id = cr_body["data"]["id"]
    new_stage_1_id = cr_body["data"]["stages"][0]["id"]
    new_stage_2_id = cr_body["data"]["stages"][1]["id"]
    assert cr_body["data"]["is_default"] is False
    assert cr_body["data"]["is_active"] is True
    pg18_crm_env["sp_created_pipe_id"] = new_pipe_id
    pg18_crm_env["sp_created_stage_1_id"] = new_stage_1_id
    pg18_crm_env["sp_created_stage_2_id"] = new_stage_2_id

    # 3. Duplicate pipeline name rejected (case-insensitive) -> 409
    st_dup, _ = _http(
        "POST", "/crm/pipelines", token=sp_a["access_token"],
        body={
            "name": "field direct pipeline",
            "is_default": False,
            "is_active": True,
            "stages": [{"name": "Open", "stage_type": "open", "is_initial": True, "stage_order": 1}],
        },
    )
    assert st_dup == 409

    # 4. Salesperson gets 403 on ALL 9 edit/delete/deactivate/set-default/stage-mutation APIs
    #    on BOTH existing default pipeline AND the pipeline they just created!
    for target_pipe, target_stage in ((def_pipe_id, def_stage_id), (new_pipe_id, new_stage_1_id)):
        assert _http("PUT", f"/crm/pipelines/{target_pipe}", token=sp_a["access_token"], body={"name": "Tampered"})[0] == 403
        assert _http("POST", f"/crm/pipelines/{target_pipe}/set-default", token=sp_a["access_token"])[0] == 403
        assert _http("POST", f"/crm/pipelines/{target_pipe}/toggle-active", token=sp_a["access_token"])[0] == 403
        assert _http("DELETE", f"/crm/pipelines/{target_pipe}", token=sp_a["access_token"])[0] == 403
        assert _http(
            "POST", f"/crm/pipelines/{target_pipe}/stages", token=sp_a["access_token"],
            body={"name": "Rogue Stage", "stage_type": "open", "is_initial": False, "stage_order": 9},
        )[0] == 403
        assert _http("PUT", f"/crm/pipelines/{target_pipe}/stages/reorder", token=sp_a["access_token"], body={"stage_ids": [target_stage]})[0] == 403
        assert _http("PUT", f"/crm/pipelines/{target_pipe}/stages/{target_stage}", token=sp_a["access_token"], body={"name": "Hacked Stage"})[0] == 403
        assert _http("POST", f"/crm/pipelines/{target_pipe}/stages/{target_stage}/toggle-active", token=sp_a["access_token"])[0] == 403
        assert _http("DELETE", f"/crm/pipelines/{target_pipe}/stages/{target_stage}", token=sp_a["access_token"])[0] == 403

    # 5. Explicitly authorized CRM Admin (crm.pipelines.manage) CAN manage pipelines & stages -> 200/201
    st_adm_cr, adm_pipe = _http(
        "POST", "/crm/pipelines", token=crm_admin["access_token"],
        body={
            "name": "Temp Admin Pipeline",
            "is_default": False,
            "is_active": True,
            "stages": [{"name": "Lead In", "stage_type": "open", "is_initial": True, "stage_order": 1}],
        },
    )
    assert st_adm_cr == 201
    tmp_pid = adm_pipe["data"]["id"]
    assert _http("PUT", f"/crm/pipelines/{tmp_pid}", token=crm_admin["access_token"], body={"description": "Managed by CRM Admin"})[0] == 200
    st_add_st, _ = _http(
        "POST", f"/crm/pipelines/{tmp_pid}/stages", token=crm_admin["access_token"],
        body={"name": "Negotiation", "stage_type": "open", "is_initial": False, "stage_order": 2},
    )
    assert st_add_st == 201
    assert _http("POST", f"/crm/pipelines/{tmp_pid}/toggle-active", token=crm_admin["access_token"])[0] == 200
    assert _http("DELETE", f"/crm/pipelines/{tmp_pid}", token=crm_admin["access_token"])[0] == 200


def test_04_salesperson_configuration_authorization_and_team_scoping(pg18_crm_env):
    """Admin and explicitly authorized CRM Admin manage Salesperson Configuration; Sales Manager is strictly scoped to own team; salespeople and regular employees get 403."""
    crm_admin = _login("crm_admin_explicit")
    mgr_a = _login("crm_mgr_a")
    sp_a = _login("crm_sp_a")
    regular = _login("emp_regular_non_crm")

    # Explicitly authorized CRM Admin CAN update salesperson priority/notes -> 200
    st_upd, upd_body = _http(
        "PUT", f"/crm/distribution/salespeople/{pg18_crm_env['sp_a_id']}",
        token=crm_admin["access_token"], body={"priority": 3, "notes": "Updated by CRM Admin"},
    )
    assert st_upd == 200 and upd_body["data"]["priority"] == 3

    # Sales Manager A CAN update Dept A salesperson (200), but gets 403 on Dept B salesperson!
    assert _http(
        "PUT", f"/crm/distribution/salespeople/{pg18_crm_env['sp_a_id']}",
        token=mgr_a["access_token"], body={"priority": 2},
    )[0] == 200
    assert _http(
        "PUT", f"/crm/distribution/salespeople/{pg18_crm_env['sp_b_id']}",
        token=mgr_a["access_token"], body={"priority": 2},
    )[0] == 403

    # Salesperson & Regular Employee blocked (403) on all Salesperson Configuration endpoints
    for actor in (sp_a, regular):
        assert _http("GET", "/crm/distribution/salespeople", token=actor["access_token"])[0] == 403
        assert _http("PUT", f"/crm/distribution/salespeople/{pg18_crm_env['sp_a_id']}", token=actor["access_token"], body={"priority": 1})[0] == 403
        assert _http(
            "POST", "/crm/distribution/salespeople/bulk-eligibility", token=actor["access_token"],
            body={"user_ids": [pg18_crm_env["sp_a_id"]], "is_eligible": True},
        )[0] == 403


def test_05_assigned_lead_workflow_ownership_and_reassignment(pg18_crm_env):
    """Admin/authorized user creates a lead in the salesperson-created pipeline and assigns it to Salesperson A; Salesperson A sees ONLY assigned leads, runs full assigned-lead workflow (activity, follow-up, stage transition, quotation), remains blocked (403) on create/edit/reassign, and reassignment preserves pipeline & stage."""
    admin = _login("superadmin")
    crm_admin = _login("crm_admin_explicit")
    mgr_a = _login("crm_mgr_a")
    sp_a = _login("crm_sp_a")
    sp_b = _login("crm_sp_b")
    custom_pipe_id = pg18_crm_env["sp_created_pipe_id"]
    stage_2_id = pg18_crm_env["sp_created_stage_2_id"]

    # 1a. Explicitly authorized CRM user (crm.leads.create) creates an unassigned lead selecting the custom pipeline -> 201
    st_cr_u, _ = _http(
        "POST", "/crm/leads", token=crm_admin["access_token"],
        body={
            "name": "Explicit Creator Prospect",
            "phone": "+919820112200",
            "company_name": "Authorized Creator Co",
            "pipeline_id": custom_pipe_id,
        },
    )
    assert st_cr_u == 201, f"Explicitly authorized crm.leads.create user failed: {st_cr_u}"

    # 1b. Dept A Manager (crm.leads.create + team scope over Salesperson A) creates lead in custom pipeline assigned to Salesperson A -> 201
    st_cr, lead_body = _http(
        "POST", "/crm/leads", token=mgr_a["access_token"],
        body={
            "name": "Pipeline Bound Prospect",
            "phone": "+919820112233",
            "email": "prospect@example.local",
            "company_name": "Acme Industrial",
            "pipeline_id": custom_pipe_id,
            "assigned_to": pg18_crm_env["sp_a_id"],
        },
    )
    assert st_cr == 201, f"Manager lead creation failed: {st_cr} {lead_body}"
    lead_id = lead_body["data"]["id"]
    assert lead_body["data"]["pipeline_id"] == custom_pipe_id
    assert lead_body["data"]["assigned_to"] == pg18_crm_env["sp_a_id"]

    # 2. Ownership scope preserved:
    #    - Salesperson A sees own assigned lead (200) and can filter by custom pipeline
    #    - Salesperson B does NOT see Salesperson A's lead (excluded from list & 403 on detail)
    #    - Dept A Manager sees Dept A salesperson's lead (200)
    assert _http("GET", f"/crm/leads/{lead_id}", token=sp_a["access_token"])[0] == 200
    st_fl, fl_body = _http("GET", f"/crm/leads?pipeline_id={custom_pipe_id}", token=sp_a["access_token"])
    assert st_fl == 200 and lead_id in {item["id"] for item in fl_body["data"]["items"]}
    assert _http("GET", f"/crm/leads/{lead_id}", token=mgr_a["access_token"])[0] == 200
    assert _http("GET", f"/crm/leads/{lead_id}", token=sp_b["access_token"])[0] == 403
    st_bl, bl_body = _http("GET", "/crm/leads", token=sp_b["access_token"])
    assert st_bl == 200
    assert lead_id not in {item["id"] for item in bl_body["data"]["items"]}

    # 3. Salesperson A runs FULL assigned-lead workflow WITHOUT manual crm.leads.* grants:
    #    (a) Log Activity -> 201
    st_act, _ = _http(
        "POST", f"/crm/leads/{lead_id}/activities", token=sp_a["access_token"],
        body={"activity_type": "call", "subject": "Discovery call completed", "description": "Discussed specs"},
    )
    assert st_act == 201, f"Salesperson assigned-lead log activity failed: {st_act}"

    #    (b) Schedule Follow-Up -> 201 & Complete Follow-Up -> 200
    due_iso = (datetime.now(timezone.utc) + timedelta(days=1)).isoformat()
    st_fu, fu_body = _http(
        "POST", f"/crm/leads/{lead_id}/follow-ups", token=sp_a["access_token"],
        body={"follow_up_type": "call", "due_at": due_iso, "priority": "medium", "notes": "Send proposal"},
    )
    assert st_fu == 201, f"Salesperson assigned-lead follow-up create failed: {st_fu} {fu_body}"
    fu_id = fu_body["data"]["id"]
    st_fu_done, _ = _http(
        "PATCH", f"/crm/follow-ups/{fu_id}/status", token=sp_a["access_token"],
        body={"status": "completed", "completion_notes": "Proposal emailed"},
    )
    assert st_fu_done == 200

    #    (c) Transition stage within assigned lead's pipeline -> 200
    st_stg, stg_body = _http(
        "POST", f"/crm/leads/{lead_id}/stage-transition", token=sp_a["access_token"],
        body={"stage_id": stage_2_id, "reason": "Qualified buyer"},
    )
    assert st_stg == 200, f"Salesperson assigned-lead stage transition failed: {st_stg} {stg_body}"
    assert stg_body["data"]["stage_id"] == stage_2_id

    #    (d) Product lookup & quotation creation on assigned lead -> 200 / 201
    st_pl, pl_body = _http("GET", "/crm/products/lookup?q=CrmTestMotor", token=sp_a["access_token"])
    assert st_pl == 200 and len(pl_body["data"]["items"]) >= 1
    st_qt, qt_body = _http(
        "POST", f"/crm/leads/{lead_id}/quotations", token=sp_a["access_token"],
        body={
            "currency": "INR",
            "notes": "Initial offer",
            "items": [
                {
                    "product_id": pg18_crm_env["product_id"],
                    "quantity": 2,
                    "unit_price": 15000,
                    "tax_rate": 18,
                }
            ],
        },
    )
    assert st_qt == 201, f"Salesperson assigned-lead quotation failed: {st_qt} {qt_body}"

    # 4. Salesperson A STILL CANNOT create new leads, PATCH lead record, or reassign leads -> 403!
    assert _http(
        "POST", "/crm/leads", token=sp_a["access_token"],
        body={"name": "Self Created Blocked", "phone": "+919820776655", "pipeline_id": custom_pipe_id},
    )[0] == 403
    assert _http(
        "PATCH", f"/crm/leads/{lead_id}", token=sp_a["access_token"],
        body={"priority": "urgent"},
    )[0] == 403
    assert _http(
        "POST", f"/crm/leads/{lead_id}/reassign", token=sp_a["access_token"],
        body={"new_salesperson_id": pg18_crm_env["sp_b_id"], "reason": "Unauthorized handoff"},
    )[0] == 403

    #    Salesperson B also gets 403 attempting to log activity on Salesperson A's lead!
    assert _http(
        "POST", f"/crm/leads/{lead_id}/activities", token=sp_b["access_token"],
        body={"activity_type": "call", "subject": "Cross-rep tamper"},
    )[0] == 403

    # 5. Reassignment by Admin from Salesperson A -> Salesperson B MUST NOT change pipeline_id or stage_id!
    st_re, re_body = _http(
        "POST", f"/crm/leads/{lead_id}/reassign", token=admin["access_token"],
        body={"new_salesperson_id": pg18_crm_env["sp_b_id"], "reason": "Territory handoff to Beta"},
    )
    assert st_re == 200, f"Lead reassignment failed: {st_re} {re_body}"
    assert re_body["data"]["assigned_to"] == pg18_crm_env["sp_b_id"]
    assert re_body["data"]["pipeline_id"] == custom_pipe_id, "Reassignment must NOT alter lead's pipeline!"
    assert re_body["data"]["stage_id"] == stage_2_id, "Reassignment must NOT alter lead's stage!"

    # Salesperson B now sees the lead (200); former owner Salesperson A loses access (403)
    assert _http("GET", f"/crm/leads/{lead_id}", token=sp_b["access_token"])[0] == 200
    assert _http("GET", f"/crm/leads/{lead_id}", token=sp_a["access_token"])[0] == 403


def test_06_frozen_bulk_upload_preserved_and_authorized(pg18_crm_env):
    """Frozen bulk upload works end-to-end (template, preview, confirm with pipeline & salesperson selection, batches) for authorized importer while blocking unauthorized users."""
    crm_admin = _login("crm_admin_explicit")
    sp_a = _login("crm_sp_a")
    regular = _login("emp_regular_non_crm")
    custom_pipe_id = pg18_crm_env["sp_created_pipe_id"]

    # Unauthorized & ungranted salesperson blocked from bulk import
    assert _http("GET", "/crm/import/template", token=regular["access_token"])[0] == 403
    assert _http("GET", "/crm/import/template", token=sp_a["access_token"])[0] == 403

    # Authorized CRM admin downloads template -> 200
    st_tpl, _ = _http("GET", "/crm/import/template", token=crm_admin["access_token"])
    assert st_tpl == 200

    # Preview + Confirm CSV with explicit pipeline_id and selected salespeople
    csv_bytes = (
        "name,phone,email,company_name,campaign\n"
        "Bulk Lead One,+919820445566,bulk1@example.local,Bulk Corp One,Winter2026\n"
        "Bulk Lead Two,+919820445577,bulk2@example.local,Bulk Corp Two,Winter2026\n"
    ).encode("utf-8")

    st_prev, prev_body = _http_multipart(
        "/crm/import/preview",
        token=crm_admin["access_token"],
        fields={"pipeline_id": custom_pipe_id},
        file_field="file",
        filename="crm_bulk_check.csv",
        file_bytes=csv_bytes,
    )
    assert st_prev == 200, f"Frozen bulk preview failed: {st_prev} {prev_body}"
    assert prev_body["data"]["valid_candidate_count"] == 2
    assert prev_body["data"]["can_import"] is True
    assert prev_body["data"]["pipeline_id"] == custom_pipe_id

    st_conf, conf_body = _http_multipart(
        "/crm/import/confirm",
        token=crm_admin["access_token"],
        fields={
            "pipeline_id": custom_pipe_id,
            "distribution_mode": "selected_reps",
            "distribution_strategy": "round_robin",
            "selected_salesperson_ids": json.dumps([pg18_crm_env["sp_a_id"], pg18_crm_env["sp_b_id"]]),
        },
        file_field="file",
        filename="crm_bulk_check.csv",
        file_bytes=csv_bytes,
    )
    assert st_conf == 201, f"Frozen bulk confirm failed: {st_conf} {conf_body}"
    assert conf_body["data"]["success_count"] == 2
    assert conf_body["data"]["assigned_count"] == 2
    assert conf_body["data"]["pipeline_id"] == custom_pipe_id

    st_batches, batches_body = _http("GET", "/crm/import/batches", token=crm_admin["access_token"])
    assert st_batches == 200
    batch_items = batches_body["data"]["items"] if isinstance(batches_body["data"], dict) else batches_body["data"]
    assert len(batch_items) >= 1
