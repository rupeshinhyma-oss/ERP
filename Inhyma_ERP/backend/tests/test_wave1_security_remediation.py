"""
Wave 1B Regression Tests for Inhyma_ERP Critical Security & Authorization Fixes (Non-HRMS).

Covers:
- AUD-035: No hardcoded PEER_SERVICE_CREDENTIALS defaults; fail-closed production check
- AUD-042: Explicit non-wildcard CORS defaults + CSP & HSTS headers
- AUD-016: Import Purchase RBAC enforced on all endpoints + received edit check
- AUD-017: Trash /restore, /permanent-delete, /empty gated by trash permissions
- AUD-018: Product specification documents require auth or signed URL; GET /products/{id} gated
- AUD-019: Self-PATCH /users/{own_id} blocks administrative/employment fields (position_id, manager_id, etc.)
- AUD-020: Financial Planning & Cargo Overview read-only permissions cannot execute mutations
- AUD-021: Organization logo upload rejects SVG & non-raster files; GET /logo emits CSP sandbox + nosniff
- AUD-023: Previous recurring assignee retains visibility; add_subtask blocks assignee bypass; PATCH task blocks approver_id & approval_status bypass
- AUD-028: /uploads/private/{subfolder}/{filename} enforces per-subfolder RBAC & path confinement
- AUD-031a: POST /tasks/check-deadlines gated by task.manage / task.escalate
"""

from __future__ import annotations

import uuid
from datetime import datetime, timezone
from pathlib import Path
from unittest.mock import AsyncMock

import pytest
from httpx import ASGITransport, AsyncClient
from sqlalchemy.ext.asyncio import async_sessionmaker, create_async_engine
from sqlalchemy.pool import StaticPool

from app.auth.dependencies import get_auth_service, get_current_user
from app.auth.service import CurrentUser
from app.core.config import Settings
from app.database.base import Base
from app.database.session import get_db_session
from app.main import create_application
from app.organizations.models import Organization
from app.tasks.models import (
    ApprovalStatus,
    Task,
    TaskAssignee,
    TaskAssignmentHistory,
    TaskPriority,
    TaskRecurringSchedule,
    TaskStatus,
)
from app.tasks.repository import TaskRepository
from app.tasks.schemas import TaskUpdate
from app.tasks.service import TaskService
from app.users.models import User


def _zero_perm_user(uid: uuid.UUID | None = None) -> CurrentUser:
    return CurrentUser(
        id=uid or uuid.uuid4(),
        username="lowpriv",
        display_name="Low Priv",
        is_super_admin=False,
        permissions=set(),
    )


def _report_viewer() -> CurrentUser:
    return CurrentUser(
        id=uuid.uuid4(),
        username="viewer",
        display_name="Report Viewer",
        is_super_admin=False,
        permissions={"financial_planning.view", "cargo_overview.view", "purchase.view"},
    )


def _admin_user(uid: uuid.UUID | None = None) -> CurrentUser:
    return CurrentUser(
        id=uid or uuid.uuid4(),
        username="admin",
        display_name="Admin",
        is_super_admin=True,
        permissions={"*"},
    )


def test_aud035_and_aud042_no_hardcoded_peer_creds_and_no_wildcard_cors(monkeypatch):
    for var in (
        "PEER_SERVICE_CREDENTIALS",
        "ERP_MAIN_SERVICE_CREDENTIAL",
        "ERP_MAIN_SERVICE_CREDENTIAL_PREVIOUS",
        "FEDERATION_SERVICE_CREDENTIAL",
        "CORS_ALLOWED_ORIGINS",
    ):
        monkeypatch.delenv(var, raising=False)
    s = Settings(_env_file=None)
    assert s.PEER_SERVICE_CREDENTIALS == ""
    assert s.get_expected_erp_main_credentials() == []
    assert "*" not in s.cors_allowed_origins_list
    assert "http://localhost:5174" in s.cors_allowed_origins_list

    prod = Settings(
        _env_file=None,
        ENVIRONMENT="production",
        JWT_SECRET_KEY="s" * 40,
        MEMBER_PASSWORD_ENCRYPTION_KEY="k" * 40,
        DATABASE_URL="postgresql+asyncpg://u:p@db.local:5432/app",
    )
    with pytest.raises(RuntimeError, match="ERP_MAIN_SERVICE_CREDENTIAL"):
        prod.validate_production_secrets()


@pytest.mark.asyncio
async def test_aud042_security_headers_include_csp_and_https_hsts():
    app = create_application()
    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://testserver") as ac:
        r_http = await ac.get("/health")
        assert r_http.status_code == 200
        assert "content-security-policy" in r_http.headers
        assert "frame-ancestors 'none'" in r_http.headers["content-security-policy"]
        assert r_http.headers.get("x-content-type-options") == "nosniff"
        assert "strict-transport-security" not in r_http.headers

        r_https = await ac.get("/health", headers={"X-Forwarded-Proto": "https"})
        assert "strict-transport-security" in r_https.headers


@pytest.mark.asyncio
async def test_aud016_aud017_aud018_aud020_aud031a_rbac_enforcement():
    app = create_application()
    low = _zero_perm_user()
    app.dependency_overrides[get_current_user] = lambda: low

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://testserver") as ac:
        # AUD-016: Import purchase endpoints reject zero-perm user
        assert (await ac.get("/api/v1/purchase/import-orders")).status_code == 403
        assert (await ac.post("/api/v1/purchase/import-orders", json={})).status_code == 403
        assert (await ac.delete(f"/api/v1/purchase/import-orders/{uuid.uuid4()}")).status_code == 403
        assert (await ac.patch(f"/api/v1/purchase/import-orders/{uuid.uuid4()}/status", json={"status": "confirmed"})).status_code == 403

        # AUD-017: Trash mutation endpoints reject zero-perm user
        assert (await ac.post("/api/v1/trash/restore", json={"items": []})).status_code == 403
        assert (await ac.post("/api/v1/trash/permanent-delete", json={"items": []})).status_code == 403
        assert (await ac.post("/api/v1/trash/empty")).status_code == 403

        # AUD-018: GET /masters/products/{id} rejects zero-perm user; unsigned spec doc rejected with 401
        assert (await ac.get(f"/api/v1/masters/products/{uuid.uuid4()}")).status_code == 403
        assert (await ac.get(f"/api/v1/masters/products/specification-documents/{uuid.uuid4()}")).status_code == 401

        # AUD-031a: POST /tasks/check-deadlines rejects zero-perm user
        assert (await ac.post("/api/v1/tasks/check-deadlines")).status_code == 403

        # AUD-020: Read-only report.view + purchase.view cannot mutate Financial Planning or Cargo Overview
        viewer = _report_viewer()
        app.dependency_overrides[get_current_user] = lambda: viewer
        assert (
            await ac.patch(
                "/api/v1/financial-planning/entries/local_purchase:00000000-0000-0000-0000-000000000001:supplier/terms",
                json={"payment_terms": "Net 30"},
            )
        ).status_code == 403
        assert (
            await ac.patch(
                "/api/v1/cargo-overview/checklist",
                params={"key": "test-consignment"},
                json={"bl_received": True},
            )
        ).status_code == 403


@pytest.mark.asyncio
async def test_aud019_self_patch_blocks_privileged_fields():
    app = create_application()
    own_id = uuid.uuid4()
    low = _zero_perm_user(uid=own_id)
    app.dependency_overrides[get_current_user] = lambda: low

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://testserver") as ac:
        for bad_payload in (
            {"position_id": str(uuid.uuid4())},
            {"manager_id": str(uuid.uuid4())},
            {"employee_code": "EMP-ADMIN"},
            {"employment_status": "ACTIVE"},
        ):
            res = await ac.patch(f"/api/v1/users/{own_id}", json=bad_payload)
            assert res.status_code == 403, f"Expected 403 for {bad_payload}, got {res.status_code}: {res.text}"


@pytest.mark.asyncio
async def test_aud021_org_logo_rejects_svg_and_sets_csp_sandbox(tmp_path, monkeypatch):
    from app.audit.models import AuditLog

    monkeypatch.chdir(tmp_path)
    engine = create_async_engine("sqlite+aiosqlite:///:memory:", poolclass=StaticPool)
    async with engine.begin() as conn:
        await conn.run_sync(lambda sc: Base.metadata.create_all(sc, tables=[Organization.__table__, AuditLog.__table__]))
    sf = async_sessionmaker(engine, expire_on_commit=False)

    async def _db():
        async with sf() as s:
            yield s
            await s.commit()

    app = create_application()
    app.dependency_overrides[get_db_session] = _db
    app.dependency_overrides[get_current_user] = lambda: _admin_user()

    try:
        async with sf() as s:
            s.add(Organization(company_name="Inhyma Test"))
            await s.commit()

        async with AsyncClient(transport=ASGITransport(app=app), base_url="http://testserver") as ac:
            svg_payload = b'<svg xmlns="http://www.w3.org/2000/svg"><script>alert(1)</script></svg>'
            res_svg = await ac.post(
                "/api/v1/organizations/logo",
                files={"file": ("evil.svg", svg_payload, "image/svg+xml")},
            )
            assert res_svg.status_code == 400

            # Disguised SVG with .png extension must also be rejected by magic-byte inspection
            res_fake_png = await ac.post(
                "/api/v1/organizations/logo",
                files={"file": ("evil.png", svg_payload, "image/png")},
            )
            assert res_fake_png.status_code == 400

            # Valid PNG succeeds and GET /logo emits nosniff + sandbox CSP
            valid_png = b"\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR\x00\x00\x00\x01\x00\x00\x00\x01\x08\x02\x00\x00\x00\x90wS\xde"
            res_ok = await ac.post(
                "/api/v1/organizations/logo",
                files={"file": ("logo.png", valid_png, "image/png")},
            )
            assert res_ok.status_code == 200, res_ok.text
            logo_get = await ac.get("/api/v1/organizations/logo")
            assert logo_get.status_code == 200
            assert logo_get.headers.get("x-content-type-options") == "nosniff"
            assert "sandbox" in logo_get.headers.get("content-security-policy", "")
    finally:
        await engine.dispose()


@pytest.mark.asyncio
async def test_aud028_private_uploads_enforces_subfolder_rbac(tmp_path):
    app = create_application()
    low = _zero_perm_user()

    fake_auth = AsyncMock()
    fake_auth.verify_access_token = AsyncMock(return_value=low)
    app.dependency_overrides[get_auth_service] = lambda: fake_auth

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://testserver") as ac:
        res_fin = await ac.get(
            "/uploads/private/financial_planning/secret.pdf",
            headers={"Authorization": "Bearer fake-token"},
        )
        assert res_fin.status_code == 403

        res_unknown = await ac.get(
            "/uploads/private/arbitrary_folder/secret.pdf",
            headers={"Authorization": "Bearer fake-token"},
        )
        assert res_unknown.status_code == 403


@pytest.mark.asyncio
async def test_aud023_task_approver_subtask_and_previous_recurring_assignee():
    from app.org_structure import models as _org_models  # noqa: F401
    from app.rbac import models as _rbac_models  # noqa: F401
    from app.tasks import models as _task_models  # noqa: F401

    engine = create_async_engine("sqlite+aiosqlite:///:memory:", poolclass=StaticPool)
    async with engine.begin() as conn:
        await conn.run_sync(Base.metadata.create_all)
    sf = async_sessionmaker(engine, expire_on_commit=False)

    creator_id = uuid.uuid4()
    emp_a_id = uuid.uuid4()
    emp_b_id = uuid.uuid4()

    try:
        async with sf() as s:
            for uid, uname, email in (
                (creator_id, "creator", "creator@test.local"),
                (emp_a_id, "emp_a", "empa@test.local"),
                (emp_b_id, "emp_b", "empb@test.local"),
            ):
                s.add(
                    User(
                        id=uid,
                        username=uname,
                        email=email,
                        password_hash="x",
                        first_name=uname,
                        status="ACTIVE",
                        is_active=True,
                    )
                )
            task = Task(
                id=uuid.uuid4(),
                title="Approval Protected Task",
                priority=TaskPriority.MEDIUM,
                status=TaskStatus.PENDING_APPROVAL,
                approval_status=ApprovalStatus.PENDING.value,
                approver_id=creator_id,
                created_by=creator_id,
            )
            s.add(task)
            await s.flush()
            s.add(TaskAssignee(task_id=task.id, user_id=emp_a_id))

            sched = TaskRecurringSchedule(
                id=uuid.uuid4(),
                title="Weekly Report",
                frequency="WEEKLY",
                status="ACTIVE",
                assignee_id=emp_b_id,
                created_by=creator_id,
            )
            s.add(sched)
            await s.flush()
            s.add(
                TaskAssignmentHistory(
                    recurring_schedule_id=sched.id,
                    user_id=emp_a_id,
                    assigned_by=creator_id,
                    unassigned_by=creator_id,
                    unassigned_at=datetime.now(timezone.utc),
                    reassigned_to_user_id=emp_b_id,
                )
            )
            await s.commit()

            repo = TaskRepository(s)
            repo.resolve_tasks_departments = AsyncMock(return_value={})
            svc = TaskService(repo, audit_service=AsyncMock(), notification_service=AsyncMock())

            emp_a = CurrentUser(
                id=emp_a_id,
                username="emp_a",
                is_super_admin=False,
                permissions={"task.view", "task.update"},
            )

            # 1. Assigned employee cannot hijack approver_id to themselves
            from app.core.exceptions import ForbiddenException, ValidationException

            with pytest.raises(ForbiddenException):
                await svc.update_task(task.id, TaskUpdate(approver_id=emp_a_id), emp_a)

            # 2. Assigned employee cannot reset approval_status from PENDING to NONE
            with pytest.raises(ValidationException):
                await svc.update_task(task.id, TaskUpdate(approval_status="NONE"), emp_a)

            # 3. Assigned employee cannot delegate subtask to another colleague
            with pytest.raises(ForbiddenException):
                await svc.add_subtask(task.id, "Delegate", assignee_id=emp_b_id, current_user=emp_a)

            # 4. Previous recurring schedule assignee retains read visibility in list & detail, but still blocked from mutating
            listed = await repo.list_recurring_schedules(scoped_user_id=emp_a_id)
            assert any(item.id == sched.id for item in listed)
            await svc._assert_can_access_recurring_schedule(sched, emp_a, for_mutation=False)
            with pytest.raises(ForbiddenException):
                await svc._assert_can_access_recurring_schedule(sched, emp_a, for_mutation=True)
    finally:
        await engine.dispose()
