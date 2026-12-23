"""refactor roles_permissions to 6-permission set

Revision ID: f5f6a7b8c9d0
Revises: e4e5f6a7b8c9
Create Date: 2026-12-05 18:10:00.000000

Replaces ``roles_permissions.bulk_action`` with ``roles_permissions.delete``,
adds ``roles_permissions.clone`` and ``roles_permissions.manage``, so
Departments & Permissions exposes strictly:
``roles_permissions.view``, ``roles_permissions.create``,
``roles_permissions.delete``, ``roles_permissions.clone``,
``roles_permissions.action``, and ``roles_permissions.manage``.
"""

from __future__ import annotations

from datetime import datetime, timezone
from typing import Any, Sequence, Union
import uuid

from alembic import op
import sqlalchemy as sa
from sqlalchemy import inspect


revision: str = "f5f6a7b8c9d0"
down_revision: Union[str, Sequence[str], None] = "e4e5f6a7b8c9"
branch_labels: Union[str, Sequence[str], None] = None
depends_on: Union[str, Sequence[str], None] = None

NEW_PERMISSIONS = [
    ("roles_permissions.delete", "roles_permissions", "rbac", "delete", "ALL", "Delete departments (selection checkboxes, bulk DELETE, and row Delete action)."),
    ("roles_permissions.clone", "roles_permissions", "rbac", "clone", "ALL", "Clone permissions between departments (Clone Department Permissions)."),
    ("roles_permissions.manage", "roles_permissions", "rbac", "manage", "ALL", "Full administrative control over Departments & Permissions."),
]

RETIRED_CODE = "roles_permissions.bulk_action"


def upgrade() -> None:
    bind = op.get_bind()
    insp = inspect(bind)

    if not insp.has_table("permissions"):
        return

    now = datetime.now(timezone.utc)
    is_sqlite = bind.dialect.name == "sqlite"

    def _bind_id(val: Any) -> Any:
        return str(val) if is_sqlite else val

    perm_ids: dict[str, Any] = {}
    for code, module, page, action, scope, description in NEW_PERMISSIONS:
        row = bind.execute(
            sa.text("SELECT id FROM permissions WHERE code = :code"),
            {"code": code},
        ).fetchone()
        if row:
            perm_ids[code] = row[0]
        else:
            pid = uuid.uuid4()
            bind.execute(
                sa.text(
                    "INSERT INTO permissions (id, code, module, page, action, scope, description, created_at, updated_at) "
                    "VALUES (:id, :code, :module, :page, :action, :scope, :description, :created_at, :updated_at)"
                ),
                {
                    "id": _bind_id(pid),
                    "code": code,
                    "module": module,
                    "page": page,
                    "action": action,
                    "scope": scope,
                    "description": description,
                    "created_at": now,
                    "updated_at": now,
                },
            )
            perm_ids[code] = _bind_id(pid)

    # Carry roles_permissions.bulk_action -> roles_permissions.delete
    delete_perm_id = perm_ids["roles_permissions.delete"]
    clone_perm_id = perm_ids["roles_permissions.clone"]

    if insp.has_table("role_permissions"):
        bulk_roles = bind.execute(
            sa.text(
                "SELECT DISTINCT role_id FROM role_permissions "
                "WHERE permission_id IN (SELECT id FROM permissions WHERE code = :code)"
            ),
            {"code": RETIRED_CODE},
        ).fetchall()
        for (role_id,) in bulk_roles:
            exists_rp = bind.execute(
                sa.text("SELECT id FROM role_permissions WHERE role_id = :role_id AND permission_id = :perm_id"),
                {"role_id": role_id, "perm_id": delete_perm_id},
            ).fetchone()
            if not exists_rp:
                bind.execute(
                    sa.text(
                        "INSERT INTO role_permissions (id, role_id, permission_id, granted_at) "
                        "VALUES (:id, :role_id, :perm_id, :granted_at)"
                    ),
                    {"id": _bind_id(uuid.uuid4()), "role_id": role_id, "perm_id": delete_perm_id, "granted_at": now},
                )

        # Preserve clone ability for roles that held roles_permissions.create
        create_roles = bind.execute(
            sa.text(
                "SELECT DISTINCT role_id FROM role_permissions "
                "WHERE permission_id IN (SELECT id FROM permissions WHERE code = 'roles_permissions.create')"
            )
        ).fetchall()
        for (role_id,) in create_roles:
            exists_rp = bind.execute(
                sa.text("SELECT id FROM role_permissions WHERE role_id = :role_id AND permission_id = :perm_id"),
                {"role_id": role_id, "perm_id": clone_perm_id},
            ).fetchone()
            if not exists_rp:
                bind.execute(
                    sa.text(
                        "INSERT INTO role_permissions (id, role_id, permission_id, granted_at) "
                        "VALUES (:id, :role_id, :perm_id, :granted_at)"
                    ),
                    {"id": _bind_id(uuid.uuid4()), "role_id": role_id, "perm_id": clone_perm_id, "granted_at": now},
                )

    if insp.has_table("user_permission_overrides"):
        override_rows = bind.execute(
            sa.text(
                "SELECT DISTINCT user_id, effect FROM user_permission_overrides "
                "WHERE permission_id IN (SELECT id FROM permissions WHERE code = :code)"
            ),
            {"code": RETIRED_CODE},
        ).fetchall()
        for user_id, effect in override_rows:
            exists_ov = bind.execute(
                sa.text(
                    "SELECT id FROM user_permission_overrides WHERE user_id = :user_id AND permission_id = :perm_id"
                ),
                {"user_id": user_id, "perm_id": delete_perm_id},
            ).fetchone()
            if not exists_ov:
                bind.execute(
                    sa.text(
                        "INSERT INTO user_permission_overrides (id, user_id, permission_id, effect, created_at, updated_at) "
                        "VALUES (:id, :user_id, :perm_id, :effect, :created_at, :updated_at)"
                    ),
                    {
                        "id": _bind_id(uuid.uuid4()),
                        "user_id": user_id,
                        "perm_id": delete_perm_id,
                        "effect": effect,
                        "created_at": now,
                        "updated_at": now,
                    },
                )

    # Grant all 3 new permissions to super_admin / admin roles
    if insp.has_table("roles") and insp.has_table("role_permissions"):
        admin_roles = bind.execute(
            sa.text("SELECT id FROM roles WHERE LOWER(name) IN ('super_admin', 'admin') AND deleted_at IS NULL")
        ).fetchall()
        for (role_id,) in admin_roles:
            for pid in perm_ids.values():
                exists_rp = bind.execute(
                    sa.text("SELECT id FROM role_permissions WHERE role_id = :role_id AND permission_id = :perm_id"),
                    {"role_id": role_id, "perm_id": pid},
                ).fetchone()
                if not exists_rp:
                    bind.execute(
                        sa.text(
                            "INSERT INTO role_permissions (id, role_id, permission_id, granted_at) "
                            "VALUES (:id, :role_id, :perm_id, :granted_at)"
                        ),
                        {"id": _bind_id(uuid.uuid4()), "role_id": role_id, "perm_id": pid, "granted_at": now},
                    )

    for link_table in ("role_permissions", "user_permissions", "user_permission_overrides"):
        if insp.has_table(link_table):
            bind.execute(
                sa.text(
                    f"DELETE FROM {link_table} WHERE permission_id IN ("
                    "SELECT id FROM permissions WHERE code = :code)"
                ),
                {"code": RETIRED_CODE},
            )

    bind.execute(sa.text("DELETE FROM permissions WHERE code = :code"), {"code": RETIRED_CODE})


def downgrade() -> None:
    bind = op.get_bind()
    insp = inspect(bind)

    if not insp.has_table("permissions"):
        return

    now = datetime.now(timezone.utc)
    is_sqlite = bind.dialect.name == "sqlite"

    def _bind_id(val: Any) -> Any:
        return str(val) if is_sqlite else val

    row = bind.execute(
        sa.text("SELECT id FROM permissions WHERE code = :code"),
        {"code": RETIRED_CODE},
    ).fetchone()
    if row:
        restored_id = row[0]
    else:
        pid = uuid.uuid4()
        bind.execute(
            sa.text(
                "INSERT INTO permissions (id, code, module, page, action, scope, description, created_at, updated_at) "
                "VALUES (:id, :code, :module, :page, :action, :scope, :description, :created_at, :updated_at)"
            ),
            {
                "id": _bind_id(pid),
                "code": RETIRED_CODE,
                "module": "roles_permissions",
                "page": "rbac",
                "action": "manage",
                "scope": "ALL",
                "description": "Bulk-delete selected roles (the green DELETE button).",
                "created_at": now,
                "updated_at": now,
            },
        )
        restored_id = _bind_id(pid)

    if insp.has_table("roles") and insp.has_table("role_permissions"):
        admin_roles = bind.execute(
            sa.text("SELECT id FROM roles WHERE LOWER(name) IN ('super_admin', 'admin') AND deleted_at IS NULL")
        ).fetchall()
        for (role_id,) in admin_roles:
            exists_rp = bind.execute(
                sa.text("SELECT id FROM role_permissions WHERE role_id = :role_id AND permission_id = :perm_id"),
                {"role_id": role_id, "perm_id": restored_id},
            ).fetchone()
            if not exists_rp:
                bind.execute(
                    sa.text(
                        "INSERT INTO role_permissions (id, role_id, permission_id, granted_at) "
                        "VALUES (:id, :role_id, :perm_id, :granted_at)"
                    ),
                    {"id": _bind_id(uuid.uuid4()), "role_id": role_id, "perm_id": restored_id, "granted_at": now},
                )

    for link_table in ("role_permissions", "user_permissions", "user_permission_overrides"):
        if insp.has_table(link_table):
            bind.execute(
                sa.text(
                    f"DELETE FROM {link_table} WHERE permission_id IN ("
                    "SELECT id FROM permissions WHERE code IN ('roles_permissions.delete', 'roles_permissions.clone', 'roles_permissions.manage'))"
                )
            )

    bind.execute(
        sa.text(
            "DELETE FROM permissions WHERE code IN ('roles_permissions.delete', 'roles_permissions.clone', 'roles_permissions.manage')"
        )
    )
