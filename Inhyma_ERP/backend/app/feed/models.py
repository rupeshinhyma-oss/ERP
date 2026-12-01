"""
Feed and Broadcast Messaging ORM Models.

Provides models for centralized company-wide and targeted employee feed posts:
- FeedPost: The announcement or message post.
- FeedPostRecipient: Explicit recipient links for SELECTED audience posts.
"""

from __future__ import annotations

import uuid
from datetime import datetime, timezone
from enum import Enum
from typing import TYPE_CHECKING

from sqlalchemy import Boolean, CheckConstraint, DateTime, ForeignKey, Index, Integer, String, Text, UniqueConstraint, text
from sqlalchemy.orm import Mapped, mapped_column, relationship

from app.database.base import GUID, Base, SoftDeleteMixin, TimestampMixin, UUIDPrimaryKeyMixin, _utcnow

if TYPE_CHECKING:
    from app.users.models import User
    from app.rbac.models import Role


class FeedAudienceType(str, Enum):
    """Audience scope for a feed post."""

    ALL = "ALL"
    SELECTED = "SELECTED"


class FeedPostStatus(str, Enum):
    """Lifecycle state of a feed post."""

    DRAFT = "DRAFT"
    PUBLISHED = "PUBLISHED"
    ARCHIVED = "ARCHIVED"


class FeedReactionType(str, Enum):
    """Supported lightweight reactions for feed posts."""

    LIKE = "LIKE"
    CELEBRATE = "CELEBRATE"
    SUPPORT = "SUPPORT"


class FeedMediaKind(str, Enum):
    """Classification of uploaded Feed media assets."""

    ATTACHMENT = "ATTACHMENT"
    VOICE_NOTE = "VOICE_NOTE"


class FeedMediaScope(str, Enum):
    """Target domain of a Feed media upload (prevents cross-scope reuse)."""

    POST = "POST"
    DIRECT_MESSAGE = "DIRECT_MESSAGE"


class FeedPost(Base, UUIDPrimaryKeyMixin, TimestampMixin, SoftDeleteMixin):
    """
    Feed announcement / broadcast post record.
    """

    __tablename__ = "feed_posts"

    author_id: Mapped[uuid.UUID] = mapped_column(
        GUID(), ForeignKey("users.id", ondelete="CASCADE"), nullable=False, index=True
    )
    title: Mapped[str | None] = mapped_column(String(255), nullable=True)
    content: Mapped[str] = mapped_column(Text, nullable=False)
    audience_type: Mapped[str] = mapped_column(
        String(20), default=FeedAudienceType.ALL.value, nullable=False, index=True
    )
    status: Mapped[str] = mapped_column(
        String(20), default=FeedPostStatus.PUBLISHED.value, nullable=False, index=True
    )
    published_at: Mapped[datetime | None] = mapped_column(
        DateTime(timezone=True), nullable=True, index=True
    )

    # Relationships
    author: Mapped["User"] = relationship("User", foreign_keys=[author_id], lazy="selectin")
    recipients: Mapped[list["FeedPostRecipient"]] = relationship(
        "FeedPostRecipient",
        back_populates="post",
        cascade="all, delete-orphan",
        lazy="selectin",
        order_by="FeedPostRecipient.created_at",
    )
    targeted_departments: Mapped[list["FeedPostDepartment"]] = relationship(
        "FeedPostDepartment",
        back_populates="post",
        cascade="all, delete-orphan",
        lazy="selectin",
        order_by="FeedPostDepartment.created_at",
    )
    comments: Mapped[list["FeedPostComment"]] = relationship(
        "FeedPostComment",
        back_populates="post",
        cascade="all, delete-orphan",
        lazy="selectin",
        order_by="FeedPostComment.created_at",
    )
    reactions: Mapped[list["FeedPostReaction"]] = relationship(
        "FeedPostReaction",
        back_populates="post",
        cascade="all, delete-orphan",
        lazy="selectin",
    )
    reads: Mapped[list["FeedPostReadRecord"]] = relationship(
        "FeedPostReadRecord",
        back_populates="post",
        cascade="all, delete-orphan",
        lazy="selectin",
    )
    media_items: Mapped[list["FeedMedia"]] = relationship(
        "FeedMedia",
        back_populates="post",
        cascade="all, delete-orphan",
        lazy="selectin",
        order_by="FeedMedia.created_at",
    )

    __table_args__ = (
        Index("ix_feed_posts_status_published_at", "status", "published_at"),
        Index("ix_feed_posts_author_status", "author_id", "status"),
    )

    def __repr__(self) -> str:
        return f"<FeedPost id={self.id} author_id={self.author_id} audience={self.audience_type} status={self.status}>"


class FeedPostRecipient(Base, UUIDPrimaryKeyMixin):
    """
    Explicitly selected individual recipient link for a feed post.

    Only populated for explicitly chosen individual recipients when
    ``post.audience_type == 'SELECTED'``. Department-targeted membership is
    resolved dynamically from ``FeedPostDepartment`` + active ``UserRole``
    assignments; historical pre-remediation department-snapshot rows carry
    ``is_explicit=False`` and do not grant post access after transfer.
    """

    __tablename__ = "feed_post_recipients"

    post_id: Mapped[uuid.UUID] = mapped_column(
        GUID(), ForeignKey("feed_posts.id", ondelete="CASCADE"), nullable=False, index=True
    )
    recipient_id: Mapped[uuid.UUID] = mapped_column(
        GUID(), ForeignKey("users.id", ondelete="CASCADE"), nullable=False, index=True
    )
    is_explicit: Mapped[bool] = mapped_column(
        Boolean, default=True, server_default="true", nullable=False
    )
    created_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), default=_utcnow, nullable=False
    )

    # Relationships
    post: Mapped["FeedPost"] = relationship("FeedPost", back_populates="recipients")
    recipient: Mapped["User"] = relationship("User", foreign_keys=[recipient_id], lazy="selectin")

    __table_args__ = (
        UniqueConstraint("post_id", "recipient_id", name="uq_feed_post_recipients_post_user"),
        Index("ix_feed_post_recipients_recipient_post", "recipient_id", "post_id"),
        Index("ix_feed_post_recipients_post_explicit", "post_id", "is_explicit"),
    )

    def __repr__(self) -> str:
        return f"<FeedPostRecipient id={self.id} post_id={self.post_id} recipient_id={self.recipient_id}>"


class FeedPostDepartment(Base, UUIDPrimaryKeyMixin):
    """
    Targeted department link for a feed post.
    Records which department(s) were targeted at creation/publication time.
    """

    __tablename__ = "feed_post_departments"

    post_id: Mapped[uuid.UUID] = mapped_column(
        GUID(), ForeignKey("feed_posts.id", ondelete="CASCADE"), nullable=False, index=True
    )
    department_id: Mapped[uuid.UUID] = mapped_column(
        GUID(), ForeignKey("roles.id", ondelete="CASCADE"), nullable=False, index=True
    )
    created_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), default=_utcnow, nullable=False
    )

    # Relationships
    post: Mapped["FeedPost"] = relationship("FeedPost", back_populates="targeted_departments")
    department: Mapped["Role"] = relationship("app.rbac.models.Role", lazy="selectin")

    __table_args__ = (
        UniqueConstraint("post_id", "department_id", name="uq_feed_post_department"),
        Index("ix_feed_post_departments_department_post", "department_id", "post_id"),
    )

    def __repr__(self) -> str:
        return f"<FeedPostDepartment id={self.id} post_id={self.post_id} department_id={self.department_id}>"


class FeedPostComment(Base, UUIDPrimaryKeyMixin, TimestampMixin, SoftDeleteMixin):
    """
    Comment on a published feed announcement.
    """

    __tablename__ = "feed_post_comments"

    post_id: Mapped[uuid.UUID] = mapped_column(
        GUID(), ForeignKey("feed_posts.id", ondelete="CASCADE"), nullable=False, index=True
    )
    author_id: Mapped[uuid.UUID] = mapped_column(
        GUID(), ForeignKey("users.id", ondelete="CASCADE"), nullable=False, index=True
    )
    content: Mapped[str] = mapped_column(Text, nullable=False)

    # Relationships
    post: Mapped["FeedPost"] = relationship("FeedPost", back_populates="comments")
    author: Mapped["User"] = relationship("User", foreign_keys=[author_id], lazy="selectin")

    __table_args__ = (
        Index("ix_feed_post_comments_post_created", "post_id", "created_at"),
    )

    def __repr__(self) -> str:
        return f"<FeedPostComment id={self.id} post_id={self.post_id} author_id={self.author_id}>"


class FeedPostReaction(Base, UUIDPrimaryKeyMixin):
    """
    Lightweight reaction on a feed post.
    """

    __tablename__ = "feed_post_reactions"

    post_id: Mapped[uuid.UUID] = mapped_column(
        GUID(), ForeignKey("feed_posts.id", ondelete="CASCADE"), nullable=False, index=True
    )
    user_id: Mapped[uuid.UUID] = mapped_column(
        GUID(), ForeignKey("users.id", ondelete="CASCADE"), nullable=False, index=True
    )
    reaction_type: Mapped[str] = mapped_column(String(20), nullable=False)
    created_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), default=_utcnow, nullable=False
    )

    # Relationships
    post: Mapped["FeedPost"] = relationship("FeedPost", back_populates="reactions")
    user: Mapped["User"] = relationship("User", foreign_keys=[user_id], lazy="selectin")

    __table_args__ = (
        UniqueConstraint("post_id", "user_id", name="uq_feed_post_reactions_post_user"),
        Index("ix_feed_post_reactions_post_type", "post_id", "reaction_type"),
    )

    def __repr__(self) -> str:
        return f"<FeedPostReaction id={self.id} post_id={self.post_id} user_id={self.user_id} type={self.reaction_type}>"


class FeedPostReadRecord(Base, UUIDPrimaryKeyMixin):
    """
    Read tracking record for a feed post.
    """

    __tablename__ = "feed_post_reads"

    post_id: Mapped[uuid.UUID] = mapped_column(
        GUID(), ForeignKey("feed_posts.id", ondelete="CASCADE"), nullable=False, index=True
    )
    user_id: Mapped[uuid.UUID] = mapped_column(
        GUID(), ForeignKey("users.id", ondelete="CASCADE"), nullable=False, index=True
    )
    read_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), default=_utcnow, nullable=False
    )

    # Relationships
    post: Mapped["FeedPost"] = relationship("FeedPost", back_populates="reads")
    user: Mapped["User"] = relationship("User", foreign_keys=[user_id], lazy="selectin")

    __table_args__ = (
        UniqueConstraint("post_id", "user_id", name="uq_feed_post_reads_post_user"),
        Index("ix_feed_post_reads_post_read_at", "post_id", "read_at"),
    )

    def __repr__(self) -> str:
        return f"<FeedPostReadRecord id={self.id} post_id={self.post_id} user_id={self.user_id}>"


# ==============================================================================
# Employee-to-Employee Direct Messaging Models
# ==============================================================================

class FeedConversation(Base, UUIDPrimaryKeyMixin, TimestampMixin, SoftDeleteMixin):
    """
    Direct messaging 1:1 conversation thread between employees.
    Strictly isolated to participants with canonical ordered participant-pair identity.
    """

    __tablename__ = "feed_conversations"

    participant_low_id: Mapped[uuid.UUID | None] = mapped_column(
        GUID(), ForeignKey("users.id", ondelete="CASCADE"), nullable=True, index=True
    )
    participant_high_id: Mapped[uuid.UUID | None] = mapped_column(
        GUID(), ForeignKey("users.id", ondelete="CASCADE"), nullable=True, index=True
    )
    last_message_at: Mapped[datetime | None] = mapped_column(
        DateTime(timezone=True), nullable=True, index=True
    )
    last_message_preview: Mapped[str | None] = mapped_column(Text, nullable=True)
    last_message_sender_id: Mapped[uuid.UUID | None] = mapped_column(
        GUID(), ForeignKey("users.id", ondelete="SET NULL"), nullable=True
    )

    # Relationships
    participants: Mapped[list["FeedConversationParticipant"]] = relationship(
        "FeedConversationParticipant",
        back_populates="conversation",
        cascade="all, delete-orphan",
        lazy="selectin",
        order_by="FeedConversationParticipant.created_at",
    )
    messages: Mapped[list["FeedDirectMessage"]] = relationship(
        "FeedDirectMessage",
        back_populates="conversation",
        cascade="all, delete-orphan",
        lazy="selectin",
        order_by="FeedDirectMessage.created_at",
    )

    __table_args__ = (
        CheckConstraint(
            "participant_low_id IS NULL OR participant_high_id IS NULL OR participant_low_id <> participant_high_id",
            name="ck_feed_conversations_pair_distinct",
        ),
        Index(
            "uq_feed_conversations_active_pair",
            "participant_low_id",
            "participant_high_id",
            unique=True,
            postgresql_where=text(
                "deleted_at IS NULL AND participant_low_id IS NOT NULL AND participant_high_id IS NOT NULL"
            ),
        ),
    )

    def __repr__(self) -> str:
        return f"<FeedConversation id={self.id} last_message_at={self.last_message_at}>"


class FeedConversationParticipant(Base, UUIDPrimaryKeyMixin):
    """
    Authorized participant link in a direct messaging conversation.
    """

    __tablename__ = "feed_conversation_participants"

    conversation_id: Mapped[uuid.UUID] = mapped_column(
        GUID(), ForeignKey("feed_conversations.id", ondelete="CASCADE"), nullable=False, index=True
    )
    user_id: Mapped[uuid.UUID] = mapped_column(
        GUID(), ForeignKey("users.id", ondelete="CASCADE"), nullable=False, index=True
    )
    last_read_at: Mapped[datetime | None] = mapped_column(
        DateTime(timezone=True), nullable=True
    )
    unread_count: Mapped[int] = mapped_column(Integer, default=0, nullable=False)
    created_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), default=_utcnow, nullable=False
    )

    # Relationships
    conversation: Mapped["FeedConversation"] = relationship("FeedConversation", back_populates="participants")
    user: Mapped["User"] = relationship("User", foreign_keys=[user_id], lazy="selectin")

    __table_args__ = (
        UniqueConstraint("conversation_id", "user_id", name="uq_feed_conv_participant"),
        Index("ix_feed_conv_participants_user_conv", "user_id", "conversation_id"),
    )

    def __repr__(self) -> str:
        return f"<FeedConversationParticipant id={self.id} conversation_id={self.conversation_id} user_id={self.user_id}>"


class FeedDirectMessage(Base, UUIDPrimaryKeyMixin, TimestampMixin, SoftDeleteMixin):
    """
    Individual private message sent within a conversation.
    """

    __tablename__ = "feed_direct_messages"

    conversation_id: Mapped[uuid.UUID] = mapped_column(
        GUID(), ForeignKey("feed_conversations.id", ondelete="CASCADE"), nullable=False, index=True
    )
    sender_id: Mapped[uuid.UUID] = mapped_column(
        GUID(), ForeignKey("users.id", ondelete="CASCADE"), nullable=False, index=True
    )
    content: Mapped[str] = mapped_column(Text, nullable=False)

    # Relationships
    conversation: Mapped["FeedConversation"] = relationship("FeedConversation", back_populates="messages")
    sender: Mapped["User"] = relationship("User", foreign_keys=[sender_id], lazy="selectin")
    media_items: Mapped[list["FeedMedia"]] = relationship(
        "FeedMedia",
        back_populates="message",
        cascade="all, delete-orphan",
        lazy="selectin",
        order_by="FeedMedia.created_at",
    )

    __table_args__ = (
        Index("ix_feed_direct_messages_conv_created", "conversation_id", "created_at"),
        Index("ix_feed_direct_messages_sender", "sender_id"),
    )

    def __repr__(self) -> str:
        return f"<FeedDirectMessage id={self.id} conversation_id={self.conversation_id} sender_id={self.sender_id}>"


class FeedMedia(Base, UUIDPrimaryKeyMixin, SoftDeleteMixin):
    """
    Private file attachment or recorded voice note attached to either a Feed
    Announcement (`post_id`) or a Direct Message (`message_id`), or temporarily
    staged (`post_id IS NULL AND message_id IS NULL`) by its uploader prior to
    publishing/sending.
    """

    __tablename__ = "feed_media"

    uploaded_by: Mapped[uuid.UUID] = mapped_column(
        GUID(), ForeignKey("users.id", ondelete="CASCADE"), nullable=False, index=True
    )
    scope: Mapped[str] = mapped_column(
        String(20), default=FeedMediaScope.POST.value, nullable=False, index=True
    )
    post_id: Mapped[uuid.UUID | None] = mapped_column(
        GUID(), ForeignKey("feed_posts.id", ondelete="CASCADE"), nullable=True, index=True
    )
    message_id: Mapped[uuid.UUID | None] = mapped_column(
        GUID(), ForeignKey("feed_direct_messages.id", ondelete="CASCADE"), nullable=True, index=True
    )
    media_kind: Mapped[str] = mapped_column(
        String(20), default=FeedMediaKind.ATTACHMENT.value, nullable=False, index=True
    )
    file_name: Mapped[str] = mapped_column(String(255), nullable=False)
    stored_name: Mapped[str] = mapped_column(String(255), nullable=False)
    storage_ref: Mapped[str] = mapped_column(String(1000), nullable=False)
    file_type: Mapped[str] = mapped_column(String(120), nullable=False)
    file_size: Mapped[int] = mapped_column(Integer, nullable=False)
    duration_seconds: Mapped[int | None] = mapped_column(Integer, nullable=True)
    created_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), default=_utcnow, nullable=False
    )

    # Relationships
    uploader: Mapped["User"] = relationship("User", foreign_keys=[uploaded_by], lazy="selectin")
    post: Mapped["FeedPost | None"] = relationship("FeedPost", back_populates="media_items")
    message: Mapped["FeedDirectMessage | None"] = relationship(
        "FeedDirectMessage", back_populates="media_items"
    )

    __table_args__ = (
        CheckConstraint(
            "NOT (post_id IS NOT NULL AND message_id IS NOT NULL)",
            name="ck_feed_media_single_parent",
        ),
        Index("ix_feed_media_post_created", "post_id", "created_at"),
        Index("ix_feed_media_message_created", "message_id", "created_at"),
        Index("ix_feed_media_uploader_scope", "uploaded_by", "scope"),
    )

    def __repr__(self) -> str:
        return (
            f"<FeedMedia id={self.id} scope={self.scope} kind={self.media_kind} "
            f"file_name={self.file_name!r}>"
        )

