"""remove unused reporting.view and reporting.manage permissions

Revision ID: aa11bb22cc33
Revises: f5f6a7b8c9d0
Create Date: 2026-12-05 18:30:00.000000

Retires ``reporting.view`` and ``reporting.manage`` (the Org Chart screen was
previously retired and redirected to ``/users``, leaving no Reporting & Org Chart
UI module). User profile reporting-line lookups in ``Users.tsx`` now authorize
via ``user.view`` / ``user.action``.
"""

from __future__ import annotations

from datetime import datetime, timezone
from typing import Any, Sequence, Union
import uuid

from alembic import op
import sqlalchemy as sa
from sqlalchemy import inspect


revision: str = "aa11bb22cc33"
down_revision: Union[str, Sequence[str], None] = "f5f6a7b8c9d0"
branch_labels: Union[str, Sequence[str], None] = None
depends_on: Union[str, Sequence[str], None] = None

RETIRED_CODES = ("reporting.view", "reporting.manage")


def upgrade() -> None:
    bind = op.get_bind()
    insp = inspect(bind)

    if not insp.has_table("permissions"):
        return

    for link_table in ("role_permissions", "user_permissions", "user_permission_overrides"):
        if insp.has_table(link_table):
            bind.execute(
                sa.text(
                    f"DELETE FROM {link_table} WHERE permission_id IN ("
                    "SELECT id FROM permissions WHERE code IN ('reporting.view', 'reporting.manage'))"
                )
            )

    bind.execute(
        sa.text("DELETE FROM permissions WHERE code IN ('reporting.view', 'reporting.manage')")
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
        ("reporting.view", "reporting", "org-chart", "view", "ALL", "View reporting relationships and the organization chart."),
        ("reporting.manage", "reporting", "org-chart", "manage", "ALL", "Create, change, or remove employee reporting relationships."),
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
