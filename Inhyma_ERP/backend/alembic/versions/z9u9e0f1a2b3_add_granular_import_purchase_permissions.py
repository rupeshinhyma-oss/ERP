"""add granular import_purchase 16-permission rbac matrix

Revision ID: z9u9e0f1a2b3
Revises: z9t8d9e0f1a2
Create Date: 2026-11-28 13:05:00.000000

Adds granular Import Purchase permissions (`importpurchase.view`,
`importpurchase.pending.view`, `importpurchase.confirmed.view`,
`importpurchase.received.view`, `importpurchase.closed.view`,
`importpurchase.create`, `importpurchase.import`, `importpurchase.export`,
`importpurchase.bulk_action`, `importpurchase.download`, `importpurchase.update`,
`importpurchase.confirm`, `importpurchase.receive`, `importpurchase.close`,
`importpurchase.delete`, `importpurchase.manage`) and updates `option_lists`
(`purchase.import.status`) so every stage view, stage transition, edit, and
delete rule is governed by its corresponding `importpurchase.*` permission.
"""

from __future__ import annotations

import json
from datetime import datetime, timezone
from typing import Any, Sequence, Union
import uuid

from alembic import op
import sqlalchemy as sa
from sqlalchemy import inspect


revision: str = "z9u9e0f1a2b3"
down_revision: Union[str, Sequence[str], None] = "z9t8d9e0f1a2"
branch_labels: Union[str, Sequence[str], None] = None
depends_on: Union[str, Sequence[str], None] = None

NEW_PERMISSIONS = [
    ("importpurchase.view", "importpurchase", "purchase-import", "view", "ALL", "View Import Purchase module, All summary card, All tab, consignments table, and consignment details modal."),
    ("importpurchase.pending.view", "importpurchase", "purchase-import", "pending.view", "ALL", "View the Pending summary card and Pending status tab in Import Purchase."),
    ("importpurchase.confirmed.view", "importpurchase", "purchase-import", "confirmed.view", "ALL", "View the Confirmed summary card and Confirmed status tab in Import Purchase."),
    ("importpurchase.received.view", "importpurchase", "purchase-import", "received.view", "ALL", "View the Received summary card and Received status tab in Import Purchase."),
    ("importpurchase.closed.view", "importpurchase", "purchase-import", "closed.view", "ALL", "View the Closed summary card and Closed status tab in Import Purchase."),
    ("importpurchase.create", "importpurchase", "purchase-import", "create", "ALL", "Show ADD NEW button and create new import purchase consignments."),
    ("importpurchase.import", "importpurchase", "purchase-import", "import", "ALL", "Show Sample File and Import options in Imp / Exp menu and import consignments from CSV/Excel."),
    ("importpurchase.export", "importpurchase", "purchase-import", "export", "ALL", "Show Export option in Imp / Exp menu and export import purchases to CSV."),
    ("importpurchase.bulk_action", "importpurchase", "purchase-import", "bulk_action", "ALL", "Show row selection checkboxes and Bulk Actions dropdown on Import Purchase."),
    ("importpurchase.download", "importpurchase", "purchase-import", "download", "ALL", "Show Download Purchase in Action menu, clickable Invoice file links, View PDF/Invoice button, and Import Purchase bill viewer."),
    ("importpurchase.update", "importpurchase", "purchase-import", "update", "ALL", "Show Edit in Action menu (permitted stages) and update import purchases, late inward expenses, and invoice attachments."),
    ("importpurchase.confirm", "importpurchase", "purchase-import", "confirm", "ALL", "Move Pending import consignments to Confirmed stage (Action menu & Bulk Actions)."),
    ("importpurchase.receive", "importpurchase", "purchase-import", "receive", "ALL", "Move Confirmed import consignments to Received stage (Action menu & Bulk Actions)."),
    ("importpurchase.close", "importpurchase", "purchase-import", "close", "ALL", "Move Received import consignments to Closed stage (Action menu & Bulk Actions)."),
    ("importpurchase.delete", "importpurchase", "purchase-import", "delete", "ALL", "Show Delete in Action menu (permitted stages) / Bulk Actions and delete import purchases (reverses stock)."),
    ("importpurchase.manage", "importpurchase", "purchase-import", "manage", "ALL", "Full administrative control over Import Purchase, including View, all 4 stage views, Add New, Import + Sample, Export, Bulk Actions, Download Purchase, Edit, Confirm, Receive, Close, and Delete."),
]

NEW_CODES = tuple(row[0] for row in NEW_PERMISSIONS)

_STATUS_UPGRADE = {
    "pending": {
        "perm_to": {"confirmed": "importpurchase.confirm"},
        "edit": "perm:importpurchase.update",
        "delete": "perm:importpurchase.delete",
    },
    "confirmed": {
        "perm_to": {"received": "importpurchase.receive"},
        "edit": "admin",
        "delete": "admin",
    },
    "received": {
        "admin_only_to": [],
        "perm_to": {"closed": "importpurchase.close"},
        "edit": "perm:importpurchase.update",
        "delete": "none",
    },
    "closed": {
        "edit": "perm:importpurchase.update",
        "delete": "none",
    },
}

_STATUS_DOWNGRADE = {
    "pending": {
        "perm_to": {},
        "edit": "any",
        "delete": "any",
    },
    "confirmed": {
        "perm_to": {},
        "edit": "admin",
        "delete": "admin",
    },
    "received": {
        "admin_only_to": ["closed"],
        "perm_to": {},
        "edit": "any",
        "delete": "none",
    },
    "closed": {
        "edit": "any",
        "delete": "none",
    },
}


def _patch_import_status_rules(bind: Any, insp: Any, updates: dict[str, dict[str, Any]], now: datetime) -> None:
    if not insp.has_table("option_lists"):
        return
    for status_val, patch in updates.items():
        row = bind.execute(
            sa.text(
                "SELECT id, meta FROM option_lists "
                "WHERE group_key = 'purchase.import.status' AND value = :val AND deleted_at IS NULL"
            ),
            {"val": status_val},
        ).fetchone()
        if row is None:
            continue
        raw_meta = row[1]
        meta_dict = json.loads(raw_meta) if isinstance(raw_meta, str) else dict(raw_meta or {})
        meta_dict.update(patch)
        bind.execute(
            sa.text("UPDATE option_lists SET meta = :meta, updated_at = :now WHERE id = :id"),
            {"meta": json.dumps(meta_dict), "now": now, "id": row[0]},
        )


def upgrade() -> None:
    bind = op.get_bind()
    insp = inspect(bind)
    now = datetime.now(timezone.utc)

    _patch_import_status_rules(bind, insp, _STATUS_UPGRADE, now)

    if not insp.has_table("permissions"):
        return

    admin_role_ids: list[uuid.UUID] = []
    if insp.has_table("roles"):
        rows = bind.execute(
            sa.text("SELECT id FROM roles WHERE LOWER(name) IN ('super_admin', 'admin') AND deleted_at IS NULL")
        ).fetchall()
        admin_role_ids = [r[0] for r in rows]

    has_role_permissions = insp.has_table("role_permissions")
    is_sqlite = bind.dialect.name == "sqlite"

    def _bind_id(val: Any) -> Any:
        return str(val) if is_sqlite else val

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
                    "id": _bind_id(perm_id),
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
                    "id": _bind_id(perm_id),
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
                    {"role_id": _bind_id(role_id), "perm_id": _bind_id(perm_id)},
                ).fetchone()
                if not existing_rp:
                    bind.execute(
                        sa.text(
                            "INSERT INTO role_permissions (id, role_id, permission_id, granted_at) "
                            "VALUES (:id, :role_id, :perm_id, :granted_at)"
                        ),
                        {"id": _bind_id(uuid.uuid4()), "role_id": _bind_id(role_id), "perm_id": _bind_id(perm_id), "granted_at": now},
                    )


def downgrade() -> None:
    bind = op.get_bind()
    insp = inspect(bind)
    now = datetime.now(timezone.utc)

    _patch_import_status_rules(bind, insp, _STATUS_DOWNGRADE, now)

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
