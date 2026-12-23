"""
Regression & SQL-count tests for batched Users API serialization (`_users_with_roles_batch`).
Verifies constant SQL round-trips (<=4 queries for 25 users) and 100% field parity with
`_user_with_roles` including active role effective-date windows, manager resolution,
primary vs fallback positions, and default `["user"]` role fallback.
"""

from __future__ import annotations

import uuid
from datetime import date, timedelta

import pytest
from sqlalchemy import event
from sqlalchemy.ext.asyncio import AsyncSession, async_sessionmaker, create_async_engine

from app.database.base import Base
from app.org_structure.models import EmployeePositionAssignment, OrgRecordStatus, Position, PositionAssignmentType
from app.rbac.models import Role, RoleAssignmentStatus, UserRole
from app.rbac.repository import PermissionRepository, RoleRepository, UserPermissionRepository, UserRoleRepository
from app.rbac.service import RBACService
from app.users.models import User, UserStatus
from app.users.routes import _user_with_roles, _users_with_roles_batch


@pytest.mark.asyncio
async def test_users_with_roles_batch_parity_and_constant_sql_count():
    engine = create_async_engine("sqlite+aiosqlite:///:memory:")
    async with engine.begin() as conn:
        await conn.run_sync(Base.metadata.create_all)

    session_factory = async_sessionmaker(engine, expire_on_commit=False, class_=AsyncSession)

    async with session_factory() as db:
        role_sales = Role(id=uuid.uuid4(), name="Sales", description="Sales dept", is_system=False)
        role_expired = Role(id=uuid.uuid4(), name="ExpiredRole", description="Old", is_system=False)
        pos_primary = Position(id=uuid.uuid4(), name="Senior Executive", code="SE-01")
        pos_fallback = Position(id=uuid.uuid4(), name="Associate", code="AS-01")
        db.add_all([role_sales, role_expired, pos_primary, pos_fallback])

        mgr = User(
            id=uuid.uuid4(),
            username="mgr_one",
            email="mgr@example.com",
            first_name="Priya",
            last_name="Sharma",
            display_name="Priya Sharma",
            password_hash="x",
            status=UserStatus.ACTIVE,
            is_active=True,
        )
        db.add(mgr)
        await db.flush()

        users: list[User] = []
        for i in range(25):
            u = User(
                id=uuid.uuid4(),
                username=f"emp_{i:02d}",
                email=f"emp_{i:02d}@example.com",
                first_name=f"Emp{i}",
                last_name="Test",
                display_name=f"Emp{i} Test",
                password_hash="x",
                status=UserStatus.ACTIVE,
                is_active=True,
                manager_id=mgr.id if i % 2 == 0 else None,
            )
            users.append(u)
            db.add(u)
        await db.flush()

        today = date.today()
        for i, u in enumerate(users):
            if i % 3 != 0:
                db.add(
                    UserRole(
                        user_id=u.id,
                        role_id=role_sales.id,
                        status=RoleAssignmentStatus.ACTIVE,
                    )
                )
            # Expired assignment must never appear
            db.add(
                UserRole(
                    user_id=u.id,
                    role_id=role_expired.id,
                    status=RoleAssignmentStatus.ACTIVE,
                    effective_to=today - timedelta(days=1),
                )
            )
            if i % 4 == 0:
                db.add(
                    EmployeePositionAssignment(
                        employee_id=u.id,
                        position_id=pos_fallback.id,
                        assignment_type=PositionAssignmentType.SECONDARY,
                        is_primary=False,
                        status=OrgRecordStatus.ACTIVE,
                    )
                )
                db.add(
                    EmployeePositionAssignment(
                        employee_id=u.id,
                        position_id=pos_primary.id,
                        assignment_type=PositionAssignmentType.PRIMARY,
                        is_primary=True,
                        status=OrgRecordStatus.ACTIVE,
                    )
                )
            elif i % 4 == 1:
                db.add(
                    EmployeePositionAssignment(
                        employee_id=u.id,
                        position_id=pos_fallback.id,
                        assignment_type=PositionAssignmentType.SECONDARY,
                        is_primary=False,
                        status=OrgRecordStatus.ACTIVE,
                    )
                )
        await db.commit()

        rbac_service = RBACService(
            role_repository=RoleRepository(db),
            permission_repository=PermissionRepository(db),
            user_role_repository=UserRoleRepository(db),
            user_permission_repository=UserPermissionRepository(db),
        )

        # Count SQL statements during batched shaping of 25 users
        sql_log: list[str] = []

        @event.listens_for(engine.sync_engine, "before_cursor_execute")
        def _count(_conn, _cursor, statement, _params, _ctx, _em):
            sql_log.append(statement)

        batched = await _users_with_roles_batch(users, db=db)
        batch_sql_count = len(sql_log)
        event.remove(engine.sync_engine, "before_cursor_execute", _count)

        assert batch_sql_count <= 3, f"Expected <=3 batched SQL queries for 25 users, got {batch_sql_count}"

        # Compare field-by-field against legacy per-user helper
        expected = [await _user_with_roles(u, rbac_service, db=db) for u in users]
        assert [b.model_dump(mode="json") for b in batched] == [e.model_dump(mode="json") for e in expected]

        # Spot-check specific invariants
        assert batched[0].roles == ["user"]  # i=0 fallback
        assert batched[0].manager_name == mgr.full_name
        assert batched[0].position_id == pos_primary.id
        assert batched[0].position_name == "Senior Executive"
        assert batched[1].roles == ["Sales"]
        assert batched[1].position_id == pos_fallback.id
        assert batched[1].position_name == "Associate"
        assert batched[2].position_id is None

    await engine.dispose()
