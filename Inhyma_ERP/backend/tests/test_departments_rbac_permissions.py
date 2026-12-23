"""Tests for the 6-permission Departments & Permissions RBAC model and /rbac/users/lookup."""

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
from app.rbac.models import DepartmentHierarchy, Permission, Role, RolePermission, UserPermission, UserRole  # noqa: F401
from app.rbac.repository import DEPRECATED_PERMISSION_CODES
from app.users.models import User, UserStatus  # noqa: F401
from scripts.seed import BOOTSTRAP_PERMISSIONS

pytestmark = pytest.mark.asyncio

NEEDED_TABLES = (
    "audit_logs",
    "permissions",
    "roles",
    "role_permissions",
    "user_permissions",
    "user_roles",
    "department_hierarchy",
    "users",
    "events",
)


@pytest.fixture
async def rbac_db():
    engine = create_async_engine("sqlite+aiosqlite:///:memory:", future=True)
    async with engine.begin() as conn:
        tables = [Base.metadata.tables[name] for name in NEEDED_TABLES if name in Base.metadata.tables]
        await conn.run_sync(Base.metadata.create_all, tables=tables)

    session_factory = async_sessionmaker(engine, expire_on_commit=False, class_=AsyncSession)
    async with session_factory() as s:
        p_view = Permission(
            id=uuid.uuid4(),
            code="company.view",
            module="company",
            page="companies",
            action="view",
            scope="ALL",
            description="View companies",
        )
        r_src = Role(id=uuid.uuid4(), name="Sales", description="Sales dept", is_system=False)
        r_dst = Role(id=uuid.uuid4(), name="Ops", description="Ops dept", is_system=False)
        r_actor = Role(id=uuid.uuid4(), name="ActorHolder", description="Holds company.view", is_system=False)
        actor_user = User(
            id=uuid.uuid4(),
            username="dept_tester",
            email="dept_tester@example.com",
            password_hash="x",
            is_active=True,
            status=UserStatus.ACTIVE,
        )
        s.add_all([p_view, r_src, r_dst, r_actor, actor_user])
        await s.flush()
        s.add(RolePermission(id=uuid.uuid4(), role_id=r_src.id, permission_id=p_view.id))
        s.add(RolePermission(id=uuid.uuid4(), role_id=r_actor.id, permission_id=p_view.id))
        s.add(UserRole(id=uuid.uuid4(), user_id=actor_user.id, role_id=r_actor.id))
        await s.commit()
        yield s, actor_user.id, r_src.id, r_dst.id, p_view.id
    await engine.dispose()


async def test_departments_6_permission_wiring_and_users_lookup(rbac_db):
    rp_codes = {row[0] for row in BOOTSTRAP_PERMISSIONS if row[1] == "roles_permissions"}
    assert rp_codes == {
        "roles_permissions.view",
        "roles_permissions.create",
        "roles_permissions.delete",
        "roles_permissions.clone",
        "roles_permissions.action",
        "roles_permissions.manage",
    }
    assert "roles_permissions.bulk_action" in DEPRECATED_PERMISSION_CODES
    assert not any(row[1] == "reporting" for row in BOOTSTRAP_PERMISSIONS)
    assert "reporting.view" in DEPRECATED_PERMISSION_CODES
    assert "reporting.manage" in DEPRECATED_PERMISSION_CODES

    session, actor_id, src_id, dst_id, perm_id = rbac_db
    active_perms: set[str] = set()
    app = create_application()

    async def _db():
        yield session

    app.dependency_overrides[get_db_session] = _db
    app.dependency_overrides[get_current_user] = lambda: CurrentUser(
        id=actor_id, username="dept_tester", permissions=set(active_perms)
    )

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://testserver") as ac:
        # 1. View only -> list roles, permissions, and /rbac/users/lookup succeed (no user.view required)
        active_perms.add("roles_permissions.view")
        assert (await ac.get("/api/v1/rbac/roles")).status_code == 200
        assert (await ac.get("/api/v1/rbac/permissions")).status_code == 200
        assert (await ac.get("/api/v1/rbac/users/lookup")).status_code == 200
        assert (await ac.get("/api/v1/users")).status_code == 403
        assert (await ac.post("/api/v1/rbac/roles", json={"name": "Blocked"})).status_code == 403
        assert (
            await ac.post(
                "/api/v1/rbac/clone-permissions",
                json={"source_type": "role", "source_id": str(src_id), "target_type": "role", "target_id": str(dst_id)},
            )
        ).status_code == 403
        assert (await ac.patch(f"/api/v1/rbac/roles/{dst_id}", json={"description": "x"})).status_code == 403
        assert (await ac.delete(f"/api/v1/rbac/roles/{dst_id}")).status_code == 403

        # 2. Add New (roles_permissions.create) creates role, cannot clone/delete/edit
        active_perms.clear()
        active_perms.add("roles_permissions.create")
        create_res = await ac.post("/api/v1/rbac/roles", json={"name": "Marketing"})
        assert create_res.status_code == 201
        created_id = create_res.json()["data"]["id"]
        assert (
            await ac.post(
                "/api/v1/rbac/clone-permissions",
                json={"source_type": "role", "source_id": str(src_id), "target_type": "role", "target_id": str(dst_id)},
            )
        ).status_code == 403
        assert (await ac.delete(f"/api/v1/rbac/roles/{created_id}")).status_code == 403

        # 3. Clone Department Permissions (roles_permissions.clone) clones without create/action/delete
        active_perms.clear()
        active_perms.add("roles_permissions.clone")
        clone_res = await ac.post(
            "/api/v1/rbac/clone-permissions",
            json={"source_type": "role", "source_id": str(src_id), "target_type": "role", "target_id": str(dst_id)},
        )
        assert clone_res.status_code == 200
        assert clone_res.json()["data"]["cloned_count"] == 1
        assert (await ac.post("/api/v1/rbac/roles", json={"name": "StillBlocked"})).status_code == 403

        # 4. Action (roles_permissions.action) updates role and permissions, cannot delete or clone
        active_perms.clear()
        active_perms.add("roles_permissions.action")
        assert (await ac.patch(f"/api/v1/rbac/roles/{dst_id}", json={"description": "Updated"})).status_code == 200
        assert (await ac.put(f"/api/v1/rbac/roles/{dst_id}/permissions/bulk", json={"permission_ids": [str(perm_id)]})).status_code == 200
        assert (await ac.delete(f"/api/v1/rbac/roles/{created_id}")).status_code == 403

        # 5. Delete (roles_permissions.delete) deletes role, cannot edit
        active_perms.clear()
        active_perms.add("roles_permissions.delete")
        assert (await ac.get(f"/api/v1/rbac/roles/{created_id}/deletion-impact")).status_code == 200
        assert (await ac.delete(f"/api/v1/rbac/roles/{created_id}")).status_code == 200
        assert (await ac.patch(f"/api/v1/rbac/roles/{dst_id}", json={"description": "Blocked"})).status_code == 403

        # 6. Manage All (roles_permissions.manage) unlocks all capabilities
        active_perms.clear()
        active_perms.add("roles_permissions.manage")
        assert (await ac.get("/api/v1/rbac/roles")).status_code == 200
        assert (await ac.post("/api/v1/rbac/roles", json={"name": "ManagedDept"})).status_code == 201
        assert (await ac.patch(f"/api/v1/rbac/roles/{dst_id}", json={"description": "Managed"})).status_code == 200
        assert (
            await ac.post(
                "/api/v1/rbac/clone-permissions",
                json={"source_type": "role", "source_id": str(src_id), "target_type": "role", "target_id": str(dst_id)},
            )
        ).status_code == 200
        assert (await ac.delete(f"/api/v1/rbac/roles/{dst_id}")).status_code == 200
