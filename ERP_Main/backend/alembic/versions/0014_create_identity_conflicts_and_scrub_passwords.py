"""Create identity_conflicts table (if missing) and scrub legacy plaintext password keys from global_users.metadata_json.

Revision ID: 0014
Revises: 0013
Create Date: 2026-11-30
"""

from __future__ import annotations

import json
from typing import Sequence, Union

import sqlalchemy as sa
from alembic import op

revision: str = "0014"
down_revision: Union[str, None] = "0013"
branch_labels: Union[str, Sequence[str], None] = None
depends_on: Union[str, Sequence[str], None] = None

_FORBIDDEN_METADATA_PASSWORD_KEYS = frozenset(
    {
        "password",
        "default_password",
        "initial_password",
        "plaintext_password",
        "plain_password",
        "raw_password",
    }
)


def upgrade() -> None:
    bind = op.get_bind()
    inspector = sa.inspect(bind)
    existing_tables = set(inspector.get_table_names())

    if "identity_conflicts" not in existing_tables:
        op.create_table(
            "identity_conflicts",
            sa.Column("id", sa.String(length=36), primary_key=True, nullable=False),
            sa.Column(
                "erp_instance_id",
                sa.String(length=36),
                sa.ForeignKey("erp_instances.id", ondelete="CASCADE"),
                nullable=False,
            ),
            sa.Column("local_user_id", sa.String(length=255), nullable=False),
            sa.Column("normalized_email", sa.String(length=255), nullable=False),
            sa.Column("status", sa.String(length=20), nullable=False, server_default="PENDING"),
            sa.Column("conflict_type", sa.String(length=20), nullable=False),
            sa.Column("candidate_global_user_ids", sa.JSON(), nullable=False),
            sa.Column("details_json", sa.JSON(), nullable=True),
            sa.Column("resolution_action", sa.String(length=50), nullable=True),
            sa.Column(
                "resolved_by",
                sa.String(length=36),
                sa.ForeignKey("platform_admins.id", ondelete="SET NULL"),
                nullable=True,
            ),
            sa.Column("resolved_at", sa.DateTime(timezone=True), nullable=True),
            sa.Column("created_at", sa.DateTime(timezone=True), nullable=False, server_default=sa.func.now()),
            sa.Column("updated_at", sa.DateTime(timezone=True), nullable=False, server_default=sa.func.now()),
        )
        op.create_index("ix_identity_conflicts_erp_instance_id", "identity_conflicts", ["erp_instance_id"])
        op.create_index("ix_identity_conflicts_local_user_id", "identity_conflicts", ["local_user_id"])
        op.create_index("ix_identity_conflicts_normalized_email", "identity_conflicts", ["normalized_email"])
        op.create_index("ix_identity_conflicts_status", "identity_conflicts", ["status"])

    # Scrub any legacy plaintext password keys from global_users.metadata_json (AUD-001 / AUD-007)
    if "global_users" in existing_tables:
        global_users = sa.table(
            "global_users",
            sa.column("id", sa.String()),
            sa.column("metadata_json", sa.JSON()),
        )
        rows = bind.execute(sa.select(global_users.c.id, global_users.c.metadata_json)).fetchall()
        for row_id, meta in rows:
            if meta is None:
                continue
            parsed = meta
            if isinstance(meta, str):
                try:
                    parsed = json.loads(meta)
                except Exception:
                    continue
            if not isinstance(parsed, dict):
                continue
            dirty = any(k.lower() in _FORBIDDEN_METADATA_PASSWORD_KEYS for k in parsed)
            if not dirty:
                continue
            cleaned = {
                k: v for k, v in parsed.items() if k.lower() not in _FORBIDDEN_METADATA_PASSWORD_KEYS
            }
            bind.execute(
                sa.update(global_users)
                .where(global_users.c.id == row_id)
                .values(metadata_json=cleaned)
            )


def downgrade() -> None:
    bind = op.get_bind()
    existing_tables = set(sa.inspect(bind).get_table_names())
    if "identity_conflicts" in existing_tables:
        op.drop_table("identity_conflicts")
