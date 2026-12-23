"""Add feed_media table for announcement and direct-chat voice notes and attachments

Revision ID: z9z5e6f7a8b9
Revises: z9z4d5e6f7a8
Create Date: 2026-12-01 17:40:00.000000

Adds the ``feed_media`` table storing private file attachments and recorded
voice notes bound to either a ``feed_posts`` announcement or a
``feed_direct_messages`` direct chat message (or temporarily staged by the
uploader prior to publishing/sending).
"""

from __future__ import annotations

from typing import Sequence, Union

import sqlalchemy as sa
from alembic import op
from sqlalchemy.dialects import postgresql

revision: str = "z9z5e6f7a8b9"
down_revision: Union[str, None] = "z9z4d5e6f7a8"
branch_labels: Union[str, Sequence[str], None] = None
depends_on: Union[str, Sequence[str], None] = None


def _guid_type(bind) -> sa.types.TypeEngine:
    if bind.dialect.name == "postgresql":
        return postgresql.UUID(as_uuid=True)
    return sa.String(length=36)


def upgrade() -> None:
    bind = op.get_bind()
    inspector = sa.inspect(bind)
    existing_tables = set(inspector.get_table_names())
    guid = _guid_type(bind)

    if "feed_media" not in existing_tables:
        op.create_table(
            "feed_media",
            sa.Column("id", guid, primary_key=True, nullable=False),
            sa.Column(
                "uploaded_by",
                guid,
                sa.ForeignKey("users.id", ondelete="CASCADE"),
                nullable=False,
            ),
            sa.Column("scope", sa.String(length=20), nullable=False, server_default="POST"),
            sa.Column(
                "post_id",
                guid,
                sa.ForeignKey("feed_posts.id", ondelete="CASCADE"),
                nullable=True,
            ),
            sa.Column(
                "message_id",
                guid,
                sa.ForeignKey("feed_direct_messages.id", ondelete="CASCADE"),
                nullable=True,
            ),
            sa.Column(
                "media_kind",
                sa.String(length=20),
                nullable=False,
                server_default="ATTACHMENT",
            ),
            sa.Column("file_name", sa.String(length=255), nullable=False),
            sa.Column("stored_name", sa.String(length=255), nullable=False),
            sa.Column("storage_ref", sa.String(length=1000), nullable=False),
            sa.Column("file_type", sa.String(length=120), nullable=False),
            sa.Column("file_size", sa.Integer(), nullable=False),
            sa.Column("duration_seconds", sa.Integer(), nullable=True),
            sa.Column(
                "created_at",
                sa.DateTime(timezone=True),
                nullable=False,
                server_default=sa.func.now(),
            ),
            sa.Column("deleted_at", sa.DateTime(timezone=True), nullable=True),
            sa.CheckConstraint(
                "NOT (post_id IS NOT NULL AND message_id IS NOT NULL)",
                name="ck_feed_media_single_parent",
            ),
        )

    existing_indexes = (
        {idx["name"] for idx in sa.inspect(bind).get_indexes("feed_media")}
        if "feed_media" in set(sa.inspect(bind).get_table_names())
        else set()
    )

    index_defs = [
        ("ix_feed_media_uploaded_by", ["uploaded_by"]),
        ("ix_feed_media_scope", ["scope"]),
        ("ix_feed_media_post_id", ["post_id"]),
        ("ix_feed_media_message_id", ["message_id"]),
        ("ix_feed_media_media_kind", ["media_kind"]),
        ("ix_feed_media_deleted_at", ["deleted_at"]),
        ("ix_feed_media_post_created", ["post_id", "created_at"]),
        ("ix_feed_media_message_created", ["message_id", "created_at"]),
        ("ix_feed_media_uploader_scope", ["uploaded_by", "scope"]),
    ]
    for idx_name, cols in index_defs:
        if idx_name not in existing_indexes:
            op.create_index(idx_name, "feed_media", cols, unique=False)


def downgrade() -> None:
    bind = op.get_bind()
    inspector = sa.inspect(bind)
    if "feed_media" in set(inspector.get_table_names()):
        op.drop_table("feed_media")
