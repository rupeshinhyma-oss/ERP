"""Tests for the 7-permission Position RBAC model (View, Add New, Import + Sample, Export, Bulk Actions, Actions, Manage All)."""

from __future__ import annotations

import uuid

import pytest
from httpx import ASGITransport, AsyncClient
from sqlalchemy.ext.asyncio import AsyncSession, async_sessionmaker, create_async_engine

from app.audit.models import AuditLog  # noqa: F401
from app.auth.dependencies import get_current_user
from app.auth.service import CurrentUser
from app.database.base import Base
from app.database.session import get_db_session
from app.main import create_application
from app.org_structure.models import EmployeePositionAssignment, OrgRecordStatus, Position  # noqa: F401
from app.rbac.repository import DEPRECATED_PERMISSION_CODES
from app.users.models import User  # noqa: F401
from scripts.seed import BOOTSTRAP_PERMISSIONS

pytestmark = pytest.mark.asyncio

NEEDED_TABLES = (
    "audit_logs",
    "positions",
    "employee_position_assignments",
    "users",
    "roles",
)


@pytest.fixture
async def pos_db():
    engine = create_async_engine("sqlite+aiosqlite:///:memory:", future=True)
    async with engine.begin() as conn:
        tables = [Base.metadata.tables[name] for name in NEEDED_TABLES if name in Base.metadata.tables]
        await conn.run_sync(Base.metadata.create_all, tables=tables)

    session_factory = async_sessionmaker(engine, expire_on_commit=False, class_=AsyncSession)
    async with session_factory() as s:
        pos = Position(id=uuid.uuid4(), name="Sales Engineer", code="SE", status=OrgRecordStatus.ACTIVE)
        staff = User(id=uuid.uuid4(), username="staff_user", display_name="Staff User")
        s.add(pos)
        s.add(staff)
        await s.commit()
        yield s, pos.id, staff.id
    await engine.dispose()


async def test_position_7_permission_seed_and_deprecated_legacy_codes(pos_db):
    pos_codes = {row[0] for row in BOOTSTRAP_PERMISSIONS if row[1] == "position"}
    assert pos_codes == {
        "position.view",
        "position.create",
        "position.import",
        "position.export",
        "position.bulk_action",
        "position.action",
        "position.manage",
    }
    assert "position.update" in DEPRECATED_PERMISSION_CODES
    assert "position.delete" in DEPRECATED_PERMISSION_CODES

    session, pos_id, staff_id = pos_db
    active_perms: set[str] = set()
    app = create_application()

    async def _db():
        yield session

    app.dependency_overrides[get_db_session] = _db
    app.dependency_overrides[get_current_user] = lambda: CurrentUser(
        id=uuid.uuid4(), username="pos_tester", permissions=set(active_perms)
    )

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://testserver") as ac:
        # 1. View only -> GET list/all/single allowed; create/import/export/patch/activate/delete blocked
        active_perms.add("position.view")
        assert (await ac.get("/api/v1/positions")).status_code == 200
        assert (await ac.get("/api/v1/positions/all")).status_code == 200
        assert (await ac.get(f"/api/v1/positions/{pos_id}")).status_code == 200
        assert (await ac.post("/api/v1/positions", json={"name": "Blocked"})).status_code == 403
        assert (await ac.get("/api/v1/positions/export?format=csv")).status_code == 403
        assert (await ac.patch(f"/api/v1/positions/{pos_id}", json={"name": "Blocked"})).status_code == 403
        assert (await ac.post(f"/api/v1/positions/{pos_id}/deactivate")).status_code == 403
        assert (await ac.delete(f"/api/v1/positions/{pos_id}")).status_code == 403

        # 1b. Unauthenticated/unrelated permissions cannot read single position
        active_perms.clear()
        active_perms.add("brand.view")
        assert (await ac.get(f"/api/v1/positions/{pos_id}")).status_code == 403
        assert (await ac.get("/api/v1/positions/all")).status_code == 403

        # 1c. User-management permissions can read position dropdowns & holder lookups for /users
        active_perms.clear()
        active_perms.add("user.view")
        assert (await ac.get("/api/v1/positions/all")).status_code == 200
        assert (await ac.get(f"/api/v1/positions/holders-for-user/{staff_id}")).status_code == 200
        assert (await ac.get(f"/api/v1/positions/{pos_id}")).status_code == 403
        assert (
            await ac.post(
                "/api/v1/positions/assignments",
                json={"employee_id": str(staff_id), "position_id": str(pos_id)},
            )
        ).status_code == 403

        active_perms.clear()
        active_perms.add("user.action")
        assign_res = await ac.post(
            "/api/v1/positions/assignments",
            json={"employee_id": str(staff_id), "position_id": str(pos_id)},
        )
        assert assign_res.status_code == 201
        assignment_id = assign_res.json()["data"]["id"]
        assert (await ac.delete(f"/api/v1/positions/assignments/{assignment_id}")).status_code == 200

        # 2. Add New (position.create)
        active_perms.clear()
        active_perms.add("position.create")
        create_res = await ac.post("/api/v1/positions", json={"name": "Support Lead", "code": "SL"})
        assert create_res.status_code == 201
        created_pos_id = create_res.json()["data"]["id"]

        # 3. Export (position.export)
        active_perms.clear()
        active_perms.add("position.export")
        exp_res = await ac.get("/api/v1/positions/export?format=csv")
        assert exp_res.status_code == 200
        assert "Sales Engineer" in exp_res.text

        # 4. Import (position.import)
        active_perms.clear()
        active_perms.add("position.import")
        csv_bytes = b"Position Name,Code,Description,Status\nField Tech,FT,Field role,ACTIVE\n"
        imp_res = await ac.post(
            "/api/v1/positions/import",
            files={"file": ("positions.csv", csv_bytes, "text/csv")},
        )
        assert imp_res.status_code == 200
        assert imp_res.json()["data"]["created"] == 1

        # 5. Bulk Actions (position.bulk_action) allows activate/deactivate AND bulk delete, not edit
        active_perms.clear()
        active_perms.add("position.bulk_action")
        assert (await ac.post(f"/api/v1/positions/{pos_id}/deactivate")).status_code == 200
        assert (await ac.post(f"/api/v1/positions/{pos_id}/activate")).status_code == 200
        assert (await ac.patch(f"/api/v1/positions/{pos_id}", json={"name": "Nope"})).status_code == 403
        assert (await ac.delete(f"/api/v1/positions/{created_pos_id}")).status_code == 200

        # 6. Actions (position.action) allows get-for-edit, edit, activate/deactivate, and delete
        active_perms.clear()
        active_perms.add("position.action")
        assert (await ac.get(f"/api/v1/positions/{pos_id}")).status_code == 200
        assert (await ac.patch(f"/api/v1/positions/{pos_id}", json={"name": "Senior Sales Engineer"})).status_code == 200
        assert (await ac.delete(f"/api/v1/positions/{pos_id}")).status_code == 200

        # 7. Manage All (position.manage) unlocks all endpoints
        active_perms.clear()
        active_perms.add("position.manage")
        assert (await ac.get("/api/v1/positions")).status_code == 200
        assert (await ac.get("/api/v1/positions/export?format=csv")).status_code == 200
        assert (await ac.post("/api/v1/positions", json={"name": "Manager Managed", "code": "MM"})).status_code == 201
