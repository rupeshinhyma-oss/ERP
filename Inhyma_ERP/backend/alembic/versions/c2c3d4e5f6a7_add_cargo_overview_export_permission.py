"""add cargo_overview.export permission for Cargo Overview CSV export

Revision ID: c2c3d4e5f6a7
Revises: b1b2c3d4e5f6
Create Date: 2026-12-02 11:52:00.000000

Adds ``cargo_overview.export`` under REPORTS -> Cargo Overview (``cargo_overview``),
bringing Cargo Overview to 9 granular permissions:
- cargo_overview.view
- cargo_overview.export
- cargo_overview.finance.view
- cargo_overview.gallery.view
- cargo_overview.gallery.upload
- cargo_overview.gallery.delete
- cargo_overview.cargo_status.view
- cargo_overview.cargo_status.edit
- cargo_overview.product_summary.view
"""

from __future__ import annotations

from datetime import datetime, timezone
from typing import Sequence, Union
import uuid

from alembic import op
import sqlalchemy as sa
from sqlalchemy import inspect


revision: str = "c2c3d4e5f6a7"
down_revision: Union[str, None] = "b1b2c3d4e5f6"
branch_labels: Union[str, Sequence[str], None] = None
depends_on: Union[str, Sequence[str], None] = None

NEW_CODE = "cargo_overview.export"


def upgrade() -> None:
    bind = op.get_bind()
    insp = inspect(bind)

    if not insp.has_table("permissions"):
        return

    now = datetime.now(timezone.utc)
    perm_row = bind.execute(
        sa.text("SELECT id FROM permissions WHERE code = :code"),
        {"code": NEW_CODE},
    ).fetchone()

    if perm_row:
        perm_id = perm_row[0]
        bind.execute(
            sa.text(
                "UPDATE permissions SET module = :module, page = :page, action = :action, "
                "scope = :scope, description = :description, updated_at = :updated_at WHERE id = :id"
            ),
            {
                "id": perm_id,
                "module": "cargo_overview",
                "page": "reports-cargo-overview",
                "action": "export",
                "scope": "ALL",
                "description": "Show Export button and export Cargo Overview list to CSV.",
                "updated_at": now,
            },
        )
    else:
        perm_id = uuid.uuid4()
        bind.execute(
            sa.text(
                "INSERT INTO permissions (id, code, module, page, action, scope, description, created_at, updated_at) "
                "VALUES (:id, :code, :module, :page, :action, :scope, :description, :created_at, :updated_at)"
            ),
            {
                "id": perm_id,
                "code": NEW_CODE,
                "module": "cargo_overview",
                "page": "reports-cargo-overview",
                "action": "export",
                "scope": "ALL",
                "description": "Show Export button and export Cargo Overview list to CSV.",
                "created_at": now,
                "updated_at": now,
            },
        )

    if insp.has_table("roles") and insp.has_table("role_permissions"):
        role_rows = bind.execute(
            sa.text("SELECT id FROM roles WHERE LOWER(name) IN ('super_admin', 'admin') AND deleted_at IS NULL")
        ).fetchall()
        for (role_id,) in role_rows:
            existing_rp = bind.execute(
                sa.text("SELECT id FROM role_permissions WHERE role_id = :role_id AND permission_id = :perm_id"),
                {"role_id": role_id, "perm_id": perm_id},
            ).fetchone()
            if not existing_rp:
                bind.execute(
                    sa.text(
                        "INSERT INTO role_permissions (id, role_id, permission_id, granted_at) "
                        "VALUES (:id, :role_id, :perm_id, :granted_at)"
                    ),
                    {"id": uuid.uuid4(), "role_id": role_id, "perm_id": perm_id, "granted_at": now},
                )


def downgrade() -> None:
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
                {"code": NEW_CODE},
            )

    bind.execute(sa.text("DELETE FROM permissions WHERE code = :code"), {"code": NEW_CODE})
