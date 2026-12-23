"""Global Audit Log Repository -- pure DB access, append-only."""

from __future__ import annotations

import uuid

from sqlalchemy import String, cast, desc, false, func, or_, select
from sqlalchemy.ext.asyncio import AsyncSession

from app.global_audit.models import AuditEventType, GlobalAuditLog


class GlobalAuditRepository:
    """Data access for the `global_audit_logs` table. No update/delete methods exist -- append-only."""

    def __init__(self, db: AsyncSession) -> None:
        """Store the request-scoped `AsyncSession`."""
        self.db = db

    async def create(self, entry: GlobalAuditLog) -> GlobalAuditLog:
        """Persist a new audit entry and flush so its generated id is available."""
        self.db.add(entry)
        await self.db.flush()
        await self.db.refresh(entry)
        return entry

    def _build_filters(
        self,
        *,
        event_type: AuditEventType | None = None,
        event_types: list[AuditEventType] | None = None,
        target_id: uuid.UUID | None = None,
        search: str | None = None,
    ) -> list:
        """Build reusable SQLAlchemy WHERE clauses shared between list and count queries."""
        filters = []
        if event_type is not None:
            filters.append(GlobalAuditLog.event_type == event_type)
        if event_types is not None:
            if not event_types:
                filters.append(false())
            else:
                filters.append(GlobalAuditLog.event_type.in_(event_types))
        if target_id is not None:
            filters.append(GlobalAuditLog.target_id == target_id)
        if search and search.strip():
            q = f"%{search.strip()}%"
            # Match raw enum values as well as humanized underscore-free queries (e.g. "global login").
            q_underscore = f"%{search.strip().replace(' ', '_')}%"
            filters.append(
                or_(
                    cast(GlobalAuditLog.event_type, String).ilike(q),
                    cast(GlobalAuditLog.event_type, String).ilike(q_underscore),
                    GlobalAuditLog.actor_label.ilike(q),
                    cast(GlobalAuditLog.actor_type, String).ilike(q),
                    GlobalAuditLog.target_type.ilike(q),
                    cast(GlobalAuditLog.target_id, String).ilike(q),
                )
            )
        return filters

    async def count_recent(
        self,
        *,
        event_type: AuditEventType | None = None,
        event_types: list[AuditEventType] | None = None,
        target_id: uuid.UUID | None = None,
        search: str | None = None,
    ) -> int:
        """Count audit entries matching the active filters using SQL COUNT(*)."""
        stmt = select(func.count(GlobalAuditLog.id))
        filters = self._build_filters(
            event_type=event_type,
            event_types=event_types,
            target_id=target_id,
            search=search,
        )
        if filters:
            stmt = stmt.where(*filters)
        result = await self.db.execute(stmt)
        return int(result.scalar_one())

    async def list_recent(
        self,
        *,
        limit: int | None = None,
        offset: int = 0,
        event_type: AuditEventType | None = None,
        event_types: list[AuditEventType] | None = None,
        target_id: uuid.UUID | None = None,
        search: str | None = None,
    ) -> list[GlobalAuditLog]:
        """List control-plane audit entries newest-first with optional filters, offset, and limit."""
        stmt = select(GlobalAuditLog).order_by(desc(GlobalAuditLog.created_at), desc(GlobalAuditLog.id))
        filters = self._build_filters(
            event_type=event_type,
            event_types=event_types,
            target_id=target_id,
            search=search,
        )
        if filters:
            stmt = stmt.where(*filters)
        if offset > 0:
            stmt = stmt.offset(offset)
        if limit is not None:
            stmt = stmt.limit(limit)
        result = await self.db.execute(stmt)
        return list(result.scalars().all())
