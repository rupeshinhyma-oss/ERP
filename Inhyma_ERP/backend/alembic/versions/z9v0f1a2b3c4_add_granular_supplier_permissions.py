"""add supplier.manage granular permission and align supplier permission descriptions

Revision ID: z9v0f1a2b3c4
Revises: z9u9e0f1a2b3
Create Date: 2026-11-28 17:35:00.000000

Adds granular `supplier.manage` permission for the Suppliers module and
updates descriptions on existing `supplier.*` permissions to match the UI
controls (View, + Add New, Import + Sample, Export, Bulk Actions,
Edit Grade, Edit Potential, Action: Edit, Delete (Bulk), Manage All).
"""

from __future__ import annotations

from datetime import datetime, timezone
from typing import Sequence, Union
import uuid

from alembic import op
import sqlalchemy as sa
from sqlalchemy import inspect


# revision identifiers, used by Alembic.
revision: str = "z9v0f1a2b3c4"
down_revision: Union[str, None] = "z9u9e0f1a2b3"
branch_labels: Union[str, Sequence[str], None] = None
depends_on: Union[str, Sequence[str], None] = None

NEW_PERMISSIONS = [
    (
        "supplier.manage",
        "supplier",
        "suppliers",
        "manage",
        "ALL",
        "Full administrative control over Suppliers, including Add New, Edit Grade, Edit Potential, Import, Export, Bulk Actions, Action Edit, and Delete.",
    ),
]

UPDATED_DESCRIPTIONS = {
    "supplier.view": "View the supplier list and contacts; use search, filters, and the Active/Inactive tabs.",
    "supplier.create": "Show + ADD NEW button and create suppliers via the Add Supplier form.",
    "supplier.update": "Show Action column Edit button, edit suppliers (Action > Edit), and manage supplier contacts.",
    "supplier.delete": "Delete suppliers (Bulk Actions > Bulk Delete).",
    "supplier.export": "Show EXPORT option in Imp / Exp menu and export supplier data.",
    "supplier.import": "Show SAMPLE FILE and IMPORT options in Imp / Exp menu and import supplier data.",
    "supplier.bulk_action": "Show selection checkboxes and Bulk Actions menu (Bulk Activate / Bulk Deactivate) in the supplier list.",
    "supplier.grade_edit": "Edit the Grade dropdown in the supplier list (read-only without this).",
    "supplier.potential_edit": "Edit the Potential dropdown in the supplier list (read-only without this).",
}

NEW_CODES = tuple(row[0] for row in NEW_PERMISSIONS)


def upgrade() -> None:
    bind = op.get_bind()
    insp = inspect(bind)

    if not insp.has_table("permissions"):
        return

    now = datetime.now(timezone.utc)

    for code, desc in UPDATED_DESCRIPTIONS.items():
        bind.execute(
            sa.text("UPDATE permissions SET description = :desc, updated_at = :updated_at WHERE code = :code"),
            {"code": code, "desc": desc, "updated_at": now},
        )

    admin_role_ids: list[uuid.UUID] = []
    if insp.has_table("roles"):
        rows = bind.execute(
            sa.text("SELECT id FROM roles WHERE LOWER(name) IN ('super_admin', 'admin') AND deleted_at IS NULL")
        ).fetchall()
        admin_role_ids = [r[0] for r in rows]

    has_role_permissions = insp.has_table("role_permissions")

    for code, module, page, action, scope, desc in NEW_PERMISSIONS:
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


def downgrade() -> None:
    bind = op.get_bind()
    insp = inspect(bind)

    if not insp.has_table("permissions"):
        return

    placeholders = ", ".join(f":c{i}" for i in range(len(NEW_CODES)))
    params = {f"c{i}": code for i, code in enumerate(NEW_CODES)}

    for link_table in ("role_permissions", "user_permissions", "user_permission_overrides"):
        if insp.has_table(link_table):
            bind.execute(
                sa.text(
                    f"DELETE FROM {link_table} WHERE permission_id IN (SELECT id FROM permissions WHERE code IN ({placeholders}))"
                ),
                params,
            )

    bind.execute(sa.text(f"DELETE FROM permissions WHERE code IN ({placeholders})"), params)
