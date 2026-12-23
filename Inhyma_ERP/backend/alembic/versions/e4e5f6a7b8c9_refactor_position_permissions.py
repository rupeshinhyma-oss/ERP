"""refactor position permissions to 7-permission set

Revision ID: e4e5f6a7b8c9
Revises: d3d4e5f6a7b8
Create Date: 2026-12-05 17:45:00.000000

Replaces ``position.update`` and ``position.delete`` with ``position.action``,
and adds ``position.import``, ``position.export``, ``position.bulk_action``,
and ``position.manage`` so Positions exposes exactly:
``position.view``, ``position.create``, ``position.import``,
``position.export``, ``position.bulk_action``, ``position.action``, and
``position.manage``.
"""

from __future__ import annotations

from datetime import datetime, timezone
from typing import Any, Sequence, Union
import uuid

from alembic import op
import sqlalchemy as sa
from sqlalchemy import inspect


revision: str = "e4e5f6a7b8c9"
down_revision: Union[str, Sequence[str], None] = "d3d4e5f6a7b8"
branch_labels: Union[str, Sequence[str], None] = None
depends_on: Union[str, Sequence[str], None] = None

NEW_PERMISSIONS = [
    ("position.import", "position", "positions", "import", "ALL", "Download sample template and import positions/designations."),
    ("position.export", "position", "positions", "export", "ALL", "Export positions/designations to CSV/Excel."),
    ("position.bulk_action", "position", "positions", "bulk_action", "ALL", "Show selection checkboxes and Bulk Actions on Positions."),
    ("position.action", "position", "positions", "action", "ALL", "Edit, delete, toggle status, and manage employee assignments on Positions."),
    ("position.manage", "position", "positions", "manage", "ALL", "Full administrative control over Positions & Designations."),
]

RETIRED_CODES = ("position.update", "position.delete")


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

    # Carry over existing role/user grants of position.update / position.delete to position.action
    action_perm_id = perm_ids["position.action"]
    retired_rows = bind.execute(
        sa.text("SELECT id FROM permissions WHERE code IN ('position.update', 'position.delete')")
    ).fetchall()
    retired_ids = [r[0] for r in retired_rows]

    if retired_ids:
        if insp.has_table("role_permissions"):
            role_rows = bind.execute(
                sa.text(
                    "SELECT DISTINCT role_id FROM role_permissions "
                    "WHERE permission_id IN (SELECT id FROM permissions WHERE code IN ('position.update', 'position.delete'))"
                )
            ).fetchall()
            for (role_id,) in role_rows:
                exists_rp = bind.execute(
                    sa.text("SELECT id FROM role_permissions WHERE role_id = :role_id AND permission_id = :perm_id"),
                    {"role_id": role_id, "perm_id": action_perm_id},
                ).fetchone()
                if not exists_rp:
                    bind.execute(
                        sa.text(
                            "INSERT INTO role_permissions (id, role_id, permission_id, granted_at) "
                            "VALUES (:id, :role_id, :perm_id, :granted_at)"
                        ),
                        {"id": _bind_id(uuid.uuid4()), "role_id": role_id, "perm_id": action_perm_id, "granted_at": now},
                    )

        if insp.has_table("user_permission_overrides"):
            override_rows = bind.execute(
                sa.text(
                    "SELECT DISTINCT user_id, effect FROM user_permission_overrides "
                    "WHERE permission_id IN (SELECT id FROM permissions WHERE code IN ('position.update', 'position.delete'))"
                )
            ).fetchall()
            for user_id, effect in override_rows:
                exists_ov = bind.execute(
                    sa.text(
                        "SELECT id FROM user_permission_overrides WHERE user_id = :user_id AND permission_id = :perm_id"
                    ),
                    {"user_id": user_id, "perm_id": action_perm_id},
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
                            "perm_id": action_perm_id,
                            "effect": effect,
                            "created_at": now,
                            "updated_at": now,
                        },
                    )

    # Grant all 5 new permissions to super_admin / admin roles
    if insp.has_table("roles") and insp.has_table("role_permissions"):
        admin_roles = bind.execute(
            sa.text("SELECT id FROM roles WHERE LOWER(name) IN ('super_admin', 'admin') AND deleted_at IS NULL")
        ).fetchall()
        for (role_id,) in admin_roles:
            for code in perm_ids:
                pid = perm_ids[code]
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

    # Remove retired position.update and position.delete
    for link_table in ("role_permissions", "user_permissions", "user_permission_overrides"):
        if insp.has_table(link_table):
            bind.execute(
                sa.text(
                    f"DELETE FROM {link_table} WHERE permission_id IN ("
                    "SELECT id FROM permissions WHERE code IN ('position.update', 'position.delete'))"
                )
            )

    bind.execute(
        sa.text("DELETE FROM permissions WHERE code IN ('position.update', 'position.delete')")
    )


def downgrade() -> None:
    bind = op.get_bind()
    insp = inspect(bind)

    if not insp.has_table("permissions"):
        return

    now = datetime.now(timezone.utc)
    is_sqlite = bind.dialect.name == "sqlite"

    def _bind_id(val: Any) -> Any:
        return str(val) if is_sqlite else val

    restored = [
        ("position.update", "position", "positions", "update", "ALL", "Edit positions, and manage employee position assignments."),
        ("position.delete", "position", "positions", "delete", "ALL", "Delete positions/designations."),
    ]
    restored_ids: list[Any] = []
    for code, module, page, action, scope, description in restored:
        row = bind.execute(
            sa.text("SELECT id FROM permissions WHERE code = :code"),
            {"code": code},
        ).fetchone()
        if row:
            restored_ids.append(row[0])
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
            restored_ids.append(_bind_id(pid))

    if insp.has_table("roles") and insp.has_table("role_permissions"):
        admin_roles = bind.execute(
            sa.text("SELECT id FROM roles WHERE LOWER(name) IN ('super_admin', 'admin') AND deleted_at IS NULL")
        ).fetchall()
        for (role_id,) in admin_roles:
            for pid in restored_ids:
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
                    "SELECT id FROM permissions WHERE code IN ('position.import', 'position.export', 'position.bulk_action', 'position.action', 'position.manage'))"
                )
            )

    bind.execute(
        sa.text(
            "DELETE FROM permissions WHERE code IN ('position.import', 'position.export', 'position.bulk_action', 'position.action', 'position.manage')"
        )
    )
