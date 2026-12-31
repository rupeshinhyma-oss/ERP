"""Drop stale legacy hrms_employee_devices foreign keys on hrms_attendance.punch_{in,out}_device_id.

Revision ID: p2f3i4x5f6k7
Revises: o1b2i3o4m5e6
Create Date: 2026-12-31 13:07:30.000000
"""

from __future__ import annotations

from typing import Sequence, Union

import sqlalchemy as sa
from alembic import op

revision: str = "p2f3i4x5f6k7"
down_revision: Union[str, Sequence[str], None] = "o1b2i3o4m5e6"
branch_labels: Union[str, Sequence[str], None] = None
depends_on: Union[str, Sequence[str], None] = None


def upgrade() -> None:
    bind = op.get_bind()
    if bind.dialect.name != "postgresql":
        return
    inspector = sa.inspect(bind)
    if "hrms_attendance" not in inspector.get_table_names():
        return

    for fk in inspector.get_foreign_keys("hrms_attendance"):
        name = fk.get("name")
        referred = fk.get("referred_table")
        constrained = set(fk.get("constrained_columns") or [])
        if (
            name
            and referred == "hrms_employee_devices"
            and constrained & {"punch_in_device_id", "punch_out_device_id"}
        ):
            op.drop_constraint(name, "hrms_attendance", type_="foreignkey")


def downgrade() -> None:
    # Intentional no-op: do not restore stale FK pointing at legacy hrms_employee_devices.
    pass
