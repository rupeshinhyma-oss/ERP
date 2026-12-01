"""add granular deleted_orders, general_reports, and financial_planning permissions

Revision ID: z9y3c4d5e6f7
Revises: z9x2b3c4d5e6
Create Date: 2026-11-30 17:10:00.000000

Adds granular permissions for the REPORTS modules between Re-Order and Cargo Overview:
- deleted_orders: view, download, restore, manage
- general_reports: view, call_logs.view, monthly_summary.view, manage
- financial_planning: view, export, update_terms, record_payment, attach_invoice, manage
"""

from __future__ import annotations

from datetime import datetime, timezone
from typing import Sequence, Union
import uuid

from alembic import op
import sqlalchemy as sa
from sqlalchemy import inspect


# revision identifiers, used by Alembic.
revision: str = "z9y3c4d5e6f7"
down_revision: Union[str, None] = "z9x2b3c4d5e6"
branch_labels: Union[str, Sequence[str], None] = None
depends_on: Union[str, Sequence[str], None] = None

NEW_PERMISSIONS = [
    # Deleted Orders
    (
        "deleted_orders.view",
        "deleted_orders",
        "reports-deleted-orders",
        "view",
        "ALL",
        "View Deleted Orders report, search/filters, account info modal, and deletion timeline.",
    ),
    (
        "deleted_orders.download",
        "deleted_orders",
        "reports-deleted-orders",
        "download",
        "ALL",
        "View and download Sales Order PDF from Deleted Orders table or timeline drawer.",
    ),
    (
        "deleted_orders.restore",
        "deleted_orders",
        "reports-deleted-orders",
        "restore",
        "ALL",
        "Restore deleted sales orders back to active Sales Process.",
    ),
    (
        "deleted_orders.manage",
        "deleted_orders",
        "reports-deleted-orders",
        "manage",
        "ALL",
        "Full administrative control over Deleted Orders, including viewing, PDF access, and restoring orders.",
    ),
    # General Reports
    (
        "general_reports.view",
        "general_reports",
        "reports-general",
        "view",
        "ALL",
        "Access the General Reports module header and view authorized report tabs.",
    ),
    (
        "general_reports.call_logs.view",
        "general_reports",
        "reports-general",
        "view",
        "ALL",
        "View the Technical Call Log Report tab, filters, and call logs table inside General Reports.",
    ),
    (
        "general_reports.monthly_summary.view",
        "general_reports",
        "reports-general",
        "view",
        "ALL",
        "View the Open vs Closed Monthly Summary tab, KPI cards, chart, and monthly breakdown inside General Reports.",
    ),
    (
        "general_reports.manage",
        "general_reports",
        "reports-general",
        "manage",
        "ALL",
        "Full administrative control over General Reports, including Call Log Report and Monthly Summary.",
    ),
    # Financial Planning Report
    (
        "financial_planning.view",
        "financial_planning",
        "reports-financial-planning",
        "view",
        "ALL",
        "View Financial Planning Report, KPI cards, Pending/Cleared tabs, filters, and View Details drawer.",
    ),
    (
        "financial_planning.export",
        "financial_planning",
        "reports-financial-planning",
        "export",
        "ALL",
        "Show Export button and export Financial Planning Report data to CSV.",
    ),
    (
        "financial_planning.update_terms",
        "financial_planning",
        "reports-financial-planning",
        "update",
        "ALL",
        "Update Payment Terms, due date, remarks, and term attachments in Financial Planning Report.",
    ),
    (
        "financial_planning.record_payment",
        "financial_planning",
        "reports-financial-planning",
        "create",
        "ALL",
        "Record partial or full payments and attach payment receipts in Financial Planning Report.",
    ),
    (
        "financial_planning.attach_invoice",
        "financial_planning",
        "reports-financial-planning",
        "create",
        "ALL",
        "Upload and attach invoice or tax voucher files in Financial Planning Report.",
    ),
    (
        "financial_planning.manage",
        "financial_planning",
        "reports-financial-planning",
        "manage",
        "ALL",
        "Full administrative control over Financial Planning Report, including View, Export, Update Terms, Record Payment, and Attach Invoice.",
    ),
]

NEW_CODES = tuple(row[0] for row in NEW_PERMISSIONS)


def upgrade() -> None:
    bind = op.get_bind()
    insp = inspect(bind)

    if not insp.has_table("permissions"):
        return

    now = datetime.now(timezone.utc)
    admin_role_ids: list[uuid.UUID] = []
    if insp.has_table("roles"):
        role_rows = bind.execute(
            sa.text("SELECT id FROM roles WHERE LOWER(name) IN ('super_admin', 'admin') AND deleted_at IS NULL")
        ).fetchall()
        admin_role_ids = [r[0] for r in role_rows]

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
                    f"DELETE FROM {link_table} WHERE permission_id IN ("
                    f"SELECT id FROM permissions WHERE code IN ({placeholders}))"
                ),
                params,
            )

    bind.execute(sa.text(f"DELETE FROM permissions WHERE code IN ({placeholders})"), params)
