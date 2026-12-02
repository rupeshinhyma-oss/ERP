"""remove financial_planning.pending.view so financial_planning.view shows Pending by default

Revision ID: b1b2c3d4e5f6
Revises: a0a1b2c3d4e5
Create Date: 2026-12-01 17:08:00.000000

Retires ``financial_planning.pending.view`` so Financial Planning Report has the
7-permission set (``financial_planning.view``, ``financial_planning.cleared.view``,
``financial_planning.export``, ``financial_planning.update_terms``,
``financial_planning.record_payment``, ``financial_planning.attach_invoice``,
``financial_planning.manage``) where ``financial_planning.view`` shows Pending
entries directly and ``financial_planning.cleared.view`` gates the Cleared tab.
"""

from __future__ import annotations

from datetime import datetime, timezone
from typing import Any, Sequence, Union
import uuid

from alembic import op
import sqlalchemy as sa
from sqlalchemy import inspect


revision: str = "b1b2c3d4e5f6"
down_revision: Union[str, Sequence[str], None] = "a0a1b2c3d4e5"
branch_labels: Union[str, Sequence[str], None] = None
depends_on: Union[str, Sequence[str], None] = None

TARGET_CODE = "financial_planning.pending.view"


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
                "module": "financial_planning",
                "page": "reports-financial-planning",
                "action": "pending.view",
                "scope": "ALL",
                "description": "View the Pending stage tab and pending entries inside Financial Planning Report.",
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
