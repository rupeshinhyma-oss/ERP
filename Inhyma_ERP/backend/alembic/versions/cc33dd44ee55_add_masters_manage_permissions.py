"""add manage all permissions to settings masters

Revision ID: cc33dd44ee55
Revises: bb22cc33dd44
Create Date: 2026-12-07 12:15:00.000000

Adds ``<module>.manage`` ("Manage All") across all 23 SETTINGS — MASTERS
modules so every master module offers full-access Manage All control alongside
granular permissions.
"""

from __future__ import annotations

from datetime import datetime, timezone
from typing import Any, Sequence, Union
import uuid

from alembic import op
import sqlalchemy as sa
from sqlalchemy import inspect


revision: str = "cc33dd44ee55"
down_revision: Union[str, Sequence[str], None] = "bb22cc33dd44"
branch_labels: Union[str, Sequence[str], None] = None
depends_on: Union[str, Sequence[str], None] = None

NEW_MASTER_MANAGE_PERMISSIONS: list[tuple[str, str, str, str]] = [
    ("city.manage", "city", "masters-cities", "Full administrative control over Cities."),
    ("district.manage", "district", "masters-districts", "Full administrative control over Districts."),
    ("state.manage", "state", "masters-states", "Full administrative control over States & Provinces."),
    ("country.manage", "country", "masters-countries", "Full administrative control over Countries."),
    ("currency.manage", "currency", "masters-currencies", "Full administrative control over Currencies."),
    ("tax.manage", "tax", "masters-taxes", "Full administrative control over Taxes & HSN."),
    ("additionalcharge.manage", "additionalcharge", "masters-additional-charges", "Full administrative control over Additional Charges."),
    ("socialmedia.manage", "socialmedia", "masters-social-media", "Full administrative control over Social Media."),
    ("agenttype.manage", "agenttype", "masters-agent-types", "Full administrative control over Agent Types."),
    ("companycategory.manage", "companycategory", "masters-company-categories", "Full administrative control over Company Categories."),
    ("companysector.manage", "companysector", "masters-company-sectors", "Full administrative control over Company Sectors."),
    ("suppliertype.manage", "suppliertype", "supplier-types", "Full administrative control over Supplier Types."),
    ("buyertype.manage", "buyertype", "buyer-types", "Full administrative control over Buyer Types."),
    ("warehouse.manage", "warehouse", "masters-warehouses", "Full administrative control over Warehouses."),
    ("uom.manage", "uom", "masters-uom", "Full administrative control over Units of Measurement."),
    ("billingcompany.manage", "billingcompany", "masters-billing-company", "Full administrative control over Billing Companies."),
    ("organizationlist.manage", "organizationlist", "masters-company-list", "Full administrative control over Organization List."),
    ("bank.manage", "bank", "masters-banks", "Full administrative control over Banks."),
    ("transport.manage", "transport", "masters-transport", "Full administrative control over Transport."),
    ("payment_term.manage", "payment_term", "masters-payment-terms", "Full administrative control over Payment Terms."),
    ("lead_source.manage", "lead_source", "masters-lead-sources", "Full administrative control over Lead Sources."),
    ("adjustment_purpose.manage", "adjustment_purpose", "masters-adjustment-purpose", "Full administrative control over Adjustment Purposes."),
    ("call_type.manage", "call_type", "masters-call-types", "Full administrative control over Call Types."),
]


def upgrade() -> None:
    bind = op.get_bind()
    insp = inspect(bind)

    if not insp.has_table("permissions"):
        return

    now = datetime.now(timezone.utc)
    is_sqlite = bind.dialect.name == "sqlite"

    def _bind_id(val: Any) -> Any:
        return str(val) if is_sqlite else val

    inserted_ids: list[Any] = []
    for code, module, page, description in NEW_MASTER_MANAGE_PERMISSIONS:
        existing = bind.execute(
            sa.text("SELECT id FROM permissions WHERE code = :code"),
            {"code": code},
        ).fetchone()
        if existing:
            inserted_ids.append(existing[0])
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
                    "action": "manage",
                    "scope": "ALL",
                    "description": description,
                    "created_at": now,
                    "updated_at": now,
                },
            )
            inserted_ids.append(_bind_id(pid))

    if insp.has_table("roles") and insp.has_table("role_permissions"):
        admin_roles = bind.execute(
            sa.text("SELECT id FROM roles WHERE LOWER(name) IN ('super_admin', 'admin') AND deleted_at IS NULL")
        ).fetchall()
        for (role_id,) in admin_roles:
            for perm_id in inserted_ids:
                exists_rp = bind.execute(
                    sa.text(
                        "SELECT id FROM role_permissions WHERE role_id = :role_id AND permission_id = :perm_id"
                    ),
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


def downgrade() -> None:
    bind = op.get_bind()
    insp = inspect(bind)

    if not insp.has_table("permissions"):
        return

    codes = [row[0] for row in NEW_MASTER_MANAGE_PERMISSIONS]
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
