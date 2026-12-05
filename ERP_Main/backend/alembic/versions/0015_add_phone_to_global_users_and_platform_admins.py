"""Add phone column and unique index to global_users and platform_admins.

Revision ID: 0015
Revises: 0014
Create Date: 2026-12-04
"""

from __future__ import annotations

from typing import Sequence, Union

import sqlalchemy as sa
from alembic import op

revision: str = "0015"
down_revision: Union[str, None] = "0014"
branch_labels: Union[str, Sequence[str], None] = None
depends_on: Union[str, Sequence[str], None] = None


def _ensure_phone_column(table_name: str) -> None:
    bind = op.get_bind()
    inspector = sa.inspect(bind)
    if table_name not in inspector.get_table_names():
        return
    columns = {col["name"] for col in inspector.get_columns(table_name)}
    if "phone" not in columns:
        op.add_column(table_name, sa.Column("phone", sa.String(length=30), nullable=True))
    existing_indexes = {idx["name"] for idx in inspector.get_indexes(table_name)}
    index_name = f"ix_{table_name}_phone"
    if index_name not in existing_indexes:
        op.create_index(index_name, table_name, ["phone"], unique=True)


def upgrade() -> None:
    _ensure_phone_column("global_users")
    _ensure_phone_column("platform_admins")


def downgrade() -> None:
    bind = op.get_bind()
    inspector = sa.inspect(bind)
    for table_name in ("platform_admins", "global_users"):
        if table_name not in inspector.get_table_names():
            continue
        index_name = f"ix_{table_name}_phone"
        if index_name in {idx["name"] for idx in inspector.get_indexes(table_name)}:
            op.drop_index(index_name, table_name=table_name)
        if "phone" in {col["name"] for col in inspector.get_columns(table_name)}:
            op.drop_column(table_name, "phone")
