"""Add allowed_hrms_modules to hrms_locations and seed granular CRM/HRMS asset permissions

Revision ID: z9z6f7a8b9c0
Revises: c2c3d4e5f6a7
Create Date: 2026-12-02 15:30:00.000000

Backward-compatible schema extension:
1. Adds nullable JSON column ``allowed_hrms_modules`` to ``hrms_locations`` so office
   locations can explicitly restrict which HRMS modules are eligible for employees
   assigned to that location (NULL = no extra restriction for legacy locations).
2. Idempotently ensures canonical granular permissions exist in ``permissions``:
   - ``crm.leads.create`` (separate from read-only ``crm.leads.view``)
   - ``crm.leads.update`` (separate from read-only ``crm.leads.view``)
   - ``hrms.assets.own_view`` (approved permission for viewing own assigned assets)
"""

from __future__ import annotations

import uuid
from datetime import datetime, timezone
from typing import Sequence, Union

import sqlalchemy as sa
from alembic import op

revision: str = "z9z6f7a8b9c0"
down_revision: Union[str, None] = "c2c3d4e5f6a7"
branch_labels: Union[str, Sequence[str], None] = None
depends_on: Union[str, Sequence[str], None] = None


NEW_PERMISSIONS = [
    ("crm.leads.create", "crm", "Create CRM leads within authorized scope"),
    ("crm.leads.update", "crm", "Update CRM leads, follow-ups, and activities within authorized scope"),
    ("hrms.assets.own_view", "hrms", "View own assigned company assets (read-only)"),
]


def upgrade() -> None:
    bind = op.get_bind()
    inspector = sa.inspect(bind)
    existing_tables = set(inspector.get_table_names())

    if "hrms_locations" in existing_tables:
        cols = {c["name"] for c in inspector.get_columns("hrms_locations")}
        if "allowed_hrms_modules" not in cols:
            op.add_column(
                "hrms_locations",
                sa.Column("allowed_hrms_modules", sa.JSON(), nullable=True),
            )

    if "permissions" in existing_tables:
        perm_cols = {c["name"] for c in inspector.get_columns("permissions")}
        now_utc = datetime.now(timezone.utc)
        for code, module, description in NEW_PERMISSIONS:
            exists = bind.execute(
                sa.text("SELECT id FROM permissions WHERE code = :code"),
                {"code": code},
            ).first()
            if not exists:
                col_names = ["id", "code", "module", "description"]
                params: dict[str, object] = {
                    "id": str(uuid.uuid4()),
                    "code": code,
                    "module": module,
                    "description": description,
                }
                if "created_at" in perm_cols:
                    col_names.append("created_at")
                    params["created_at"] = now_utc
                if "updated_at" in perm_cols:
                    col_names.append("updated_at")
                    params["updated_at"] = now_utc
                cols_sql = ", ".join(col_names)
                vals_sql = ", ".join(f":{c}" for c in col_names)
                bind.execute(
                    sa.text(f"INSERT INTO permissions ({cols_sql}) VALUES ({vals_sql})"),
                    params,
                )


def downgrade() -> None:
    bind = op.get_bind()
    inspector = sa.inspect(bind)
    existing_tables = set(inspector.get_table_names())

    if "hrms_locations" in existing_tables:
        cols = {c["name"] for c in inspector.get_columns("hrms_locations")}
        if "allowed_hrms_modules" in cols:
            op.drop_column("hrms_locations", "allowed_hrms_modules")
