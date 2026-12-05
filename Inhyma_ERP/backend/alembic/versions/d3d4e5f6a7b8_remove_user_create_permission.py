"""remove unused user.create permission

Revision ID: d3d4e5f6a7b8
Revises: z9z6f7a8b9c0
Create Date: 2026-12-05 17:38:00.000000

Retires ``user.create`` because direct local user creation is disabled in
Inhyma_ERP (users are provisioned centrally via ERP_Main). Removes the row
from ``permissions`` and its link tables so Users & Accounts exposes only
``user.view`` and ``user.action``.
"""

from __future__ import annotations

from datetime import datetime, timezone
from typing import Any, Sequence, Union
import uuid

from alembic import op
import sqlalchemy as sa
from sqlalchemy import inspect


revision: str = "d3d4e5f6a7b8"
down_revision: Union[str, Sequence[str], None] = "z9z6f7a8b9c0"
branch_labels: Union[str, Sequence[str], None] = None
depends_on: Union[str, Sequence[str], None] = None

TARGET_CODE = "user.create"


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
                    "SELECT id FROM permissions WHERE code = :code)"
                ),
                {"code": TARGET_CODE},
            )

    bind.execute(
        sa.text("DELETE FROM permissions WHERE code = :code"),
        {"code": TARGET_CODE},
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

    existing = bind.execute(
        sa.text("SELECT id FROM permissions WHERE code = :code"),
        {"code": TARGET_CODE},
    ).fetchone()
    if existing:
        perm_id = existing[0]
    else:
        perm_id = uuid.uuid4()
        bind.execute(
            sa.text(
                "INSERT INTO permissions (id, code, module, page, action, scope, description, created_at, updated_at) "
                "VALUES (:id, :code, :module, :page, :action, :scope, :description, :created_at, :updated_at)"
            ),
            {
                "id": _bind_id(perm_id),
                "code": TARGET_CODE,
                "module": "user",
                "page": "users",
                "action": "create",
                "scope": "ALL",
                "description": "Create user accounts.",
                "created_at": now,
                "updated_at": now,
            },
        )

    if insp.has_table("roles") and insp.has_table("role_permissions"):
        role_rows = bind.execute(
            sa.text("SELECT id FROM roles WHERE LOWER(name) IN ('super_admin', 'admin') AND deleted_at IS NULL")
        ).fetchall()
        for (role_id,) in role_rows:
            exists_rp = bind.execute(
                sa.text("SELECT id FROM role_permissions WHERE role_id = :role_id AND permission_id = :perm_id"),
                {"role_id": role_id, "perm_id": perm_id},
            ).fetchone()
            if not exists_rp:
                bind.execute(
                    sa.text(
                        "INSERT INTO role_permissions (id, role_id, permission_id, granted_at) "
                        "VALUES (:id, :role_id, :perm_id, :granted_at)"
                    ),
                    {"id": _bind_id(uuid.uuid4()), "role_id": role_id, "perm_id": perm_id, "granted_at": now},
                )
