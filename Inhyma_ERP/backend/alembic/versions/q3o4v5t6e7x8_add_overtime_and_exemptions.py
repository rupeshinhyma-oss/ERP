"""Add overtime threshold config, overtime_minutes, and attendance exemptions table.

Revision ID: q3o4v5t6e7x8
Revises: p2f3i4x5f6k7
Create Date: 2026-12-31 17:00:00.000000
"""

from alembic import op
import sqlalchemy as sa

revision = "q3o4v5t6e7x8"
down_revision = "p2f3i4x5f6k7"
branch_labels = None
depends_on = None


def upgrade() -> None:
    bind = op.get_bind()
    insp = sa.inspect(bind)

    # 1. hrms_attendance_policies: overtime config columns
    pol_cols = {c["name"] for c in insp.get_columns("hrms_attendance_policies")}
    if "enable_overtime" not in pol_cols:
        op.add_column(
            "hrms_attendance_policies",
            sa.Column("enable_overtime", sa.Boolean(), nullable=False, server_default=sa.text("false")),
        )
    if "overtime_after_minutes" not in pol_cols:
        op.add_column(
            "hrms_attendance_policies",
            sa.Column("overtime_after_minutes", sa.Integer(), nullable=False, server_default="30"),
        )
    if "overtime_multiplier" not in pol_cols:
        op.add_column(
            "hrms_attendance_policies",
            sa.Column("overtime_multiplier", sa.Float(), nullable=False, server_default="1.5"),
        )

    # 2. hrms_attendance: overtime_minutes column
    att_cols = {c["name"] for c in insp.get_columns("hrms_attendance")}
    if "overtime_minutes" not in att_cols:
        op.add_column(
            "hrms_attendance",
            sa.Column("overtime_minutes", sa.Integer(), nullable=False, server_default="0"),
        )

    # 3. hrms_attendance_exemptions table
    if not insp.has_table("hrms_attendance_exemptions"):
        op.create_table(
            "hrms_attendance_exemptions",
            sa.Column("id", sa.UUID(), primary_key=True, nullable=False),
            sa.Column("employee_id", sa.UUID(), sa.ForeignKey("users.id", ondelete="CASCADE"), nullable=False),
            sa.Column("reason", sa.String(length=255), nullable=False, server_default="Executive / Field Exemption"),
            sa.Column("notes", sa.Text(), nullable=True),
            sa.Column("exempt_from", sa.Date(), nullable=True),
            sa.Column("exempt_to", sa.Date(), nullable=True),
            sa.Column("is_active", sa.Boolean(), nullable=False, server_default=sa.text("true")),
            sa.Column("created_by", sa.UUID(), sa.ForeignKey("users.id", ondelete="SET NULL"), nullable=True),
            sa.Column("created_at", sa.DateTime(timezone=True), nullable=False, server_default=sa.func.now()),
            sa.Column("updated_at", sa.DateTime(timezone=True), nullable=False, server_default=sa.func.now()),
            sa.Column("deleted_at", sa.DateTime(timezone=True), nullable=True),
            sa.Column("version", sa.Integer(), nullable=False, server_default="1"),
        )
        op.create_index("ix_hrms_attendance_exemptions_employee_id", "hrms_attendance_exemptions", ["employee_id"])
        op.create_index("ix_hrms_attendance_exemptions_is_active", "hrms_attendance_exemptions", ["is_active"])
        op.create_index(
            "uq_hrms_att_exemption_emp_active",
            "hrms_attendance_exemptions",
            ["employee_id"],
            unique=True,
            postgresql_where=sa.text("deleted_at IS NULL AND is_active = true"),
            sqlite_where=sa.text("deleted_at IS NULL AND is_active = 1"),
        )


def downgrade() -> None:
    bind = op.get_bind()
    insp = sa.inspect(bind)
    if insp.has_table("hrms_attendance_exemptions"):
        op.drop_index("uq_hrms_att_exemption_emp_active", table_name="hrms_attendance_exemptions")
        op.drop_index("ix_hrms_attendance_exemptions_is_active", table_name="hrms_attendance_exemptions")
        op.drop_index("ix_hrms_attendance_exemptions_employee_id", table_name="hrms_attendance_exemptions")
        op.drop_table("hrms_attendance_exemptions")
    att_cols = {c["name"] for c in insp.get_columns("hrms_attendance")}
    if "overtime_minutes" in att_cols:
        op.drop_column("hrms_attendance", "overtime_minutes")
    pol_cols = {c["name"] for c in insp.get_columns("hrms_attendance_policies")}
    for col in ("overtime_multiplier", "overtime_after_minutes", "enable_overtime"):
        if col in pol_cols:
            op.drop_column("hrms_attendance_policies", col)
