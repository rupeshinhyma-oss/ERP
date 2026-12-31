"""Add biometric devices, employee enrollments, raw IN/OUT punch logs, and hybrid policy fields.

Revision ID: o1b2i3o4m5e6
Revises: n0f0r1c2e3p4
Create Date: 2026-12-31 12:15:00.000000
"""

from __future__ import annotations

from typing import Sequence, Union

import sqlalchemy as sa
from alembic import op

from app.database.base import GUID

revision: str = "o1b2i3o4m5e6"
down_revision: Union[str, Sequence[str], None] = "n0f0r1c2e3p4"
branch_labels: Union[str, Sequence[str], None] = None
depends_on: Union[str, Sequence[str], None] = None


def _has_table(inspector: sa.Inspector, name: str) -> bool:
    return name in inspector.get_table_names()


def _has_column(inspector: sa.Inspector, table: str, column: str) -> bool:
    return any(col["name"] == column for col in inspector.get_columns(table))


def upgrade() -> None:
    bind = op.get_bind()
    inspector = sa.inspect(bind)
    is_pg = bind.dialect.name == "postgresql"

    # 1. hrms_biometric_devices
    if not _has_table(inspector, "hrms_biometric_devices"):
        op.create_table(
            "hrms_biometric_devices",
            sa.Column("id", GUID(), primary_key=True, nullable=False),
            sa.Column("name", sa.String(length=150), nullable=False),
            sa.Column("serial_number", sa.String(length=120), nullable=False),
            sa.Column("vendor", sa.String(length=50), nullable=False, server_default="GENERIC"),
            sa.Column("location_id", GUID(), sa.ForeignKey("hrms_locations.id", ondelete="SET NULL"), nullable=True),
            sa.Column("direction", sa.String(length=20), nullable=False, server_default="BOTH"),
            sa.Column("is_door_access", sa.Boolean(), nullable=False, server_default=sa.text("true")),
            sa.Column("is_active", sa.Boolean(), nullable=False, server_default=sa.text("true")),
            sa.Column("api_key_hash", sa.String(length=128), nullable=False),
            sa.Column("hmac_secret_encrypted", sa.Text(), nullable=False),
            sa.Column("timezone", sa.String(length=64), nullable=False, server_default="Asia/Kolkata"),
            sa.Column("last_heartbeat_at", sa.DateTime(timezone=True), nullable=True),
            sa.Column("last_sync_at", sa.DateTime(timezone=True), nullable=True),
            sa.Column("notes", sa.Text(), nullable=True),
            sa.Column("version", sa.Integer(), nullable=False, server_default="1"),
            sa.Column("deleted_at", sa.DateTime(timezone=True), nullable=True),
            sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
            sa.Column("updated_at", sa.DateTime(timezone=True), nullable=False),
            sa.UniqueConstraint("serial_number", name="uq_hrms_biometric_devices_serial_number"),
            sa.UniqueConstraint("api_key_hash", name="uq_hrms_biometric_devices_api_key_hash"),
        )
        op.create_index("ix_hrms_biometric_devices_name", "hrms_biometric_devices", ["name"])
        op.create_index("ix_hrms_biometric_devices_serial_number", "hrms_biometric_devices", ["serial_number"])
        op.create_index("ix_hrms_biometric_devices_location_id", "hrms_biometric_devices", ["location_id"])
        op.create_index("ix_hrms_biometric_devices_is_active", "hrms_biometric_devices", ["is_active"])
        op.create_index("ix_hrms_biometric_devices_api_key_hash", "hrms_biometric_devices", ["api_key_hash"])

    # 2. hrms_employee_biometric_enrollments
    if not _has_table(inspector, "hrms_employee_biometric_enrollments"):
        op.create_table(
            "hrms_employee_biometric_enrollments",
            sa.Column("id", GUID(), primary_key=True, nullable=False),
            sa.Column("user_id", GUID(), sa.ForeignKey("users.id", ondelete="CASCADE"), nullable=False),
            sa.Column(
                "device_id",
                GUID(),
                sa.ForeignKey("hrms_biometric_devices.id", ondelete="CASCADE"),
                nullable=True,
            ),
            sa.Column("device_user_id", sa.String(length=100), nullable=False),
            sa.Column("rfid_card_no", sa.String(length=100), nullable=True),
            sa.Column("mobile_biometric_enabled", sa.Boolean(), nullable=False, server_default=sa.text("true")),
            sa.Column("is_active", sa.Boolean(), nullable=False, server_default=sa.text("true")),
            sa.Column("enrolled_by", GUID(), sa.ForeignKey("users.id", ondelete="SET NULL"), nullable=True),
            sa.Column("notes", sa.Text(), nullable=True),
            sa.Column("version", sa.Integer(), nullable=False, server_default="1"),
            sa.Column("deleted_at", sa.DateTime(timezone=True), nullable=True),
            sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
            sa.Column("updated_at", sa.DateTime(timezone=True), nullable=False),
        )
        op.create_index("ix_hrms_emp_bio_enroll_user_id", "hrms_employee_biometric_enrollments", ["user_id"])
        op.create_index("ix_hrms_emp_bio_enroll_device_id", "hrms_employee_biometric_enrollments", ["device_id"])
        op.create_index("ix_hrms_emp_bio_enroll_device_user_id", "hrms_employee_biometric_enrollments", ["device_user_id"])
        op.create_index("ix_hrms_emp_bio_enroll_rfid_card_no", "hrms_employee_biometric_enrollments", ["rfid_card_no"])
        op.create_index("ix_hrms_emp_bio_enroll_is_active", "hrms_employee_biometric_enrollments", ["is_active"])
        active_expr = "true" if is_pg else "1"
        op.create_index(
            "uq_hrms_bio_enroll_device_user",
            "hrms_employee_biometric_enrollments",
            ["device_id", "device_user_id"],
            unique=True,
            postgresql_where=sa.text(f"deleted_at IS NULL AND is_active = {active_expr} AND device_id IS NOT NULL"),
            sqlite_where=sa.text("deleted_at IS NULL AND is_active = 1 AND device_id IS NOT NULL"),
        )
        op.create_index(
            "uq_hrms_bio_enroll_global_user",
            "hrms_employee_biometric_enrollments",
            ["device_user_id"],
            unique=True,
            postgresql_where=sa.text(f"deleted_at IS NULL AND is_active = {active_expr} AND device_id IS NULL"),
            sqlite_where=sa.text("deleted_at IS NULL AND is_active = 1 AND device_id IS NULL"),
        )
        op.create_index(
            "uq_hrms_bio_enroll_user_scope",
            "hrms_employee_biometric_enrollments",
            ["user_id", "device_id"],
            unique=True,
            postgresql_where=sa.text("deleted_at IS NULL AND device_id IS NOT NULL"),
            sqlite_where=sa.text("deleted_at IS NULL AND device_id IS NOT NULL"),
        )

    # 3. hrms_attendance_punch_logs
    if not _has_table(inspector, "hrms_attendance_punch_logs"):
        op.create_table(
            "hrms_attendance_punch_logs",
            sa.Column("id", GUID(), primary_key=True, nullable=False),
            sa.Column("employee_id", GUID(), sa.ForeignKey("users.id", ondelete="CASCADE"), nullable=True),
            sa.Column("attendance_date", sa.Date(), nullable=False),
            sa.Column("event_time", sa.DateTime(timezone=True), nullable=False),
            sa.Column("received_at", sa.DateTime(timezone=True), nullable=False),
            sa.Column("direction", sa.String(length=10), nullable=False, server_default="AUTO"),
            sa.Column("resolved_direction", sa.String(length=10), nullable=True),
            sa.Column("source", sa.String(length=50), nullable=False),
            sa.Column("verification_method", sa.String(length=50), nullable=False),
            sa.Column(
                "device_id",
                GUID(),
                sa.ForeignKey("hrms_biometric_devices.id", ondelete="SET NULL"),
                nullable=True,
            ),
            sa.Column("device_event_id", sa.String(length=150), nullable=True),
            sa.Column("device_user_id_raw", sa.String(length=100), nullable=True),
            sa.Column("access_result", sa.String(length=20), nullable=False, server_default="GRANTED"),
            sa.Column("denial_reason", sa.String(length=255), nullable=True),
            sa.Column("location_id", GUID(), sa.ForeignKey("hrms_locations.id", ondelete="SET NULL"), nullable=True),
            sa.Column("latitude", sa.Float(), nullable=True),
            sa.Column("longitude", sa.Float(), nullable=True),
            sa.Column("accuracy_meters", sa.Float(), nullable=True),
            sa.Column("distance_meters", sa.Float(), nullable=True),
            sa.Column("clock_drift_seconds", sa.Integer(), nullable=True),
            sa.Column("is_debounced", sa.Boolean(), nullable=False, server_default=sa.text("false")),
            sa.Column("raw_payload", sa.JSON(), nullable=True),
            sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
            sa.Column("updated_at", sa.DateTime(timezone=True), nullable=False),
        )
        op.create_index("ix_hrms_punch_logs_employee_id", "hrms_attendance_punch_logs", ["employee_id"])
        op.create_index("ix_hrms_punch_logs_attendance_date", "hrms_attendance_punch_logs", ["attendance_date"])
        op.create_index("ix_hrms_punch_logs_event_time", "hrms_attendance_punch_logs", ["event_time"])
        op.create_index("ix_hrms_punch_logs_source", "hrms_attendance_punch_logs", ["source"])
        op.create_index("ix_hrms_punch_logs_device_id", "hrms_attendance_punch_logs", ["device_id"])
        op.create_index("ix_hrms_punch_logs_access_result", "hrms_attendance_punch_logs", ["access_result"])
        op.create_index(
            "ix_hrms_punch_logs_emp_date_time",
            "hrms_attendance_punch_logs",
            ["employee_id", "attendance_date", "event_time"],
        )
        op.create_index(
            "uq_hrms_punch_log_device_event",
            "hrms_attendance_punch_logs",
            ["device_id", "device_event_id"],
            unique=True,
            postgresql_where=sa.text("device_id IS NOT NULL AND device_event_id IS NOT NULL"),
            sqlite_where=sa.text("device_id IS NOT NULL AND device_event_id IS NOT NULL"),
        )

    # 4. Extend hrms_attendance_policies
    if _has_table(inspector, "hrms_attendance_policies"):
        policy_cols = [
            ("attendance_mode", sa.Column("attendance_mode", sa.String(length=50), nullable=False, server_default="BIOMETRIC_OR_GEOFENCE")),
            ("allow_mobile_biometric_punch", sa.Column("allow_mobile_biometric_punch", sa.Boolean(), nullable=False, server_default=sa.text("false"))),
            ("door_debounce_seconds", sa.Column("door_debounce_seconds", sa.Integer(), nullable=False, server_default="60")),
            ("pairing_rule", sa.Column("pairing_rule", sa.String(length=50), nullable=False, server_default="FIRST_IN_LAST_OUT")),
        ]
        for col_name, col_def in policy_cols:
            if not _has_column(inspector, "hrms_attendance_policies", col_name):
                op.add_column("hrms_attendance_policies", col_def)

    # 5. Extend hrms_attendance
    if _has_table(inspector, "hrms_attendance"):
        att_cols = [
            ("punch_in_source", sa.Column("punch_in_source", sa.String(length=50), nullable=True)),
            ("punch_out_source", sa.Column("punch_out_source", sa.String(length=50), nullable=True)),
            ("punch_in_device_id", sa.Column("punch_in_device_id", GUID(), nullable=True)),
            ("punch_out_device_id", sa.Column("punch_out_device_id", GUID(), nullable=True)),
            ("total_inside_minutes", sa.Column("total_inside_minutes", sa.Integer(), nullable=True, server_default="0")),
            ("total_outside_minutes", sa.Column("total_outside_minutes", sa.Integer(), nullable=True, server_default="0")),
            ("punch_count", sa.Column("punch_count", sa.Integer(), nullable=False, server_default="0")),
            ("has_unpaired_punch", sa.Column("has_unpaired_punch", sa.Boolean(), nullable=False, server_default=sa.text("false"))),
        ]
        for col_name, col_def in att_cols:
            if not _has_column(inspector, "hrms_attendance", col_name):
                op.add_column("hrms_attendance", col_def)
        if is_pg:
            existing_fks = {fk["name"] for fk in inspector.get_foreign_keys("hrms_attendance")}
            if "fk_hrms_attendance_punch_in_device" not in existing_fks:
                op.create_foreign_key(
                    "fk_hrms_attendance_punch_in_device",
                    "hrms_attendance",
                    "hrms_biometric_devices",
                    ["punch_in_device_id"],
                    ["id"],
                    ondelete="SET NULL",
                )
            if "fk_hrms_attendance_punch_out_device" not in existing_fks:
                op.create_foreign_key(
                    "fk_hrms_attendance_punch_out_device",
                    "hrms_attendance",
                    "hrms_biometric_devices",
                    ["punch_out_device_id"],
                    ["id"],
                    ondelete="SET NULL",
                )


def downgrade() -> None:
    bind = op.get_bind()
    inspector = sa.inspect(bind)
    is_pg = bind.dialect.name == "postgresql"

    if _has_table(inspector, "hrms_attendance"):
        if is_pg:
            existing_fks = {fk["name"] for fk in inspector.get_foreign_keys("hrms_attendance")}
            if "fk_hrms_attendance_punch_in_device" in existing_fks:
                op.drop_constraint("fk_hrms_attendance_punch_in_device", "hrms_attendance", type_="foreignkey")
            if "fk_hrms_attendance_punch_out_device" in existing_fks:
                op.drop_constraint("fk_hrms_attendance_punch_out_device", "hrms_attendance", type_="foreignkey")
        for col_name in (
            "has_unpaired_punch",
            "punch_count",
            "total_outside_minutes",
            "total_inside_minutes",
            "punch_out_device_id",
            "punch_in_device_id",
            "punch_out_source",
            "punch_in_source",
        ):
            if _has_column(inspector, "hrms_attendance", col_name):
                op.drop_column("hrms_attendance", col_name)

    if _has_table(inspector, "hrms_attendance_policies"):
        for col_name in (
            "pairing_rule",
            "door_debounce_seconds",
            "allow_mobile_biometric_punch",
            "attendance_mode",
        ):
            if _has_column(inspector, "hrms_attendance_policies", col_name):
                op.drop_column("hrms_attendance_policies", col_name)

    if _has_table(inspector, "hrms_attendance_punch_logs"):
        op.drop_table("hrms_attendance_punch_logs")
    if _has_table(inspector, "hrms_employee_biometric_enrollments"):
        op.drop_table("hrms_employee_biometric_enrollments")
    if _has_table(inspector, "hrms_biometric_devices"):
        op.drop_table("hrms_biometric_devices")
