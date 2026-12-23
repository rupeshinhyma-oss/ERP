"""remove report.view and add granular reorder permissions

Revision ID: z9w1a2b3c4d5
Revises: z9v0f1a2b3c4
Create Date: 2026-11-30 12:35:00.000000

Replaces the broad `report.view` ("Reports & Analytics") permission with
3 granular Re-Order permissions under module `reorder` ("Re-Order"):
- reorder.view (View)
- reorder.export (Export)
- reorder.manage (Manage All)
"""

from __future__ import annotations

from datetime import datetime, timezone
from typing import Sequence, Union
import uuid

from alembic import op
import sqlalchemy as sa
from sqlalchemy import inspect


# revision identifiers, used by Alembic.
revision: str = "z9w1a2b3c4d5"
down_revision: Union[str, None] = "z9v0f1a2b3c4"
branch_labels: Union[str, Sequence[str], None] = None
depends_on: Union[str, Sequence[str], None] = None

REMOVED_PERMISSIONS = [
    (
        "report.view",
        "report",
        "reports",
        "view",
        "ALL",
        "View Reports & Analytics modules (Re-Order, Stock Transactions, Deleted Orders, General Reports, Financial Planning Report, Cargo Overview).",
    ),
]

NEW_PERMISSIONS = [
    (
        "reorder.view",
        "reorder",
        "reports-re-order",
        "view",
        "ALL",
        "View the Re-Order report, pipeline stock columns, warehouse scope, and stock breakup details.",
    ),
    (
        "reorder.export",
        "reorder",
        "reports-re-order",
        "export",
        "ALL",
        "Show Export button and export the Re-Order table to CSV.",
    ),
    (
        "reorder.manage",
        "reorder",
        "reports-re-order",
        "manage",
        "ALL",
        "Full administrative control over Re-Order, including viewing the report, editing Re-Order/MOQ thresholds, and exporting CSV.",
    ),
]

REMOVED_CODES = tuple(row[0] for row in REMOVED_PERMISSIONS)
NEW_CODES = tuple(row[0] for row in NEW_PERMISSIONS)


def _upsert_permissions(bind, insp, rows: list[tuple[str, str, str, str, str, str]]) -> None:
    now = datetime.now(timezone.utc)
    admin_role_ids: list[uuid.UUID] = []
    if insp.has_table("roles"):
        role_rows = bind.execute(
            sa.text("SELECT id FROM roles WHERE LOWER(name) IN ('super_admin', 'admin') AND deleted_at IS NULL")
        ).fetchall()
        admin_role_ids = [r[0] for r in role_rows]

    has_role_permissions = insp.has_table("role_permissions")

    for code, module, page, action, scope, desc in rows:
        perm_row = bind.execute(
            sa.text("SELECT id FROM permissions WHERE code = :code"),
            {"code": code},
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
                    "module": module,
                    "page": page,
                    "action": action,
                    "scope": scope,
                    "description": desc,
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
                    "code": code,
                    "module": module,
                    "page": page,
                    "action": action,
                    "scope": scope,
                    "description": desc,
                    "created_at": now,
                    "updated_at": now,
                },
            )

        if has_role_permissions and admin_role_ids:
            for role_id in admin_role_ids:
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


def _delete_permissions(bind, insp, codes: tuple[str, ...]) -> None:
    if not codes:
        return
    placeholders = ", ".join(f":c{i}" for i in range(len(codes)))
    params = {f"c{i}": code for i, code in enumerate(codes)}

    for link_table in ("role_permissions", "user_permissions", "user_permission_overrides"):
        if insp.has_table(link_table):
            bind.execute(
                sa.text(
                    f"DELETE FROM {link_table} WHERE permission_id IN ("
                    f"SELECT id FROM permissions WHERE code IN ({placeholders}))"
                ),
                params,
            )

    bind.execute(sa.text(f"DELETE FROM permissions WHERE code IN ({placeholders})"), params)


def upgrade() -> None:
    bind = op.get_bind()
    insp = inspect(bind)

    if not insp.has_table("permissions"):
        return

    _delete_permissions(bind, insp, REMOVED_CODES)
    _upsert_permissions(bind, insp, NEW_PERMISSIONS)


def downgrade() -> None:
    bind = op.get_bind()
    insp = inspect(bind)

    if not insp.has_table("permissions"):
        return

    _delete_permissions(bind, insp, NEW_CODES)
    _upsert_permissions(bind, insp, REMOVED_PERMISSIONS)
