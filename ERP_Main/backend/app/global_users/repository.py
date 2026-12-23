"""Global User Repository -- pure DB access, no business rules."""

from __future__ import annotations

import uuid

from sqlalchemy import func, or_, select
from sqlalchemy.ext.asyncio import AsyncSession

from app.global_users.models import GlobalUser
from app.global_users.phone import looks_like_phone, normalize_phone, phone_digits, phones_equal, pick_unique_phone_match


class GlobalUserRepository:
    """Data access for the `global_users` table."""

    def __init__(self, db: AsyncSession) -> None:
        """Store the request-scoped `AsyncSession`."""
        self.db = db

    async def get_by_id(self, user_id: uuid.UUID) -> GlobalUser | None:
        """Fetch a single Global User by id, or None if not found."""
        result = await self.db.execute(select(GlobalUser).where(GlobalUser.id == user_id))
        return result.scalar_one_or_none()

    async def get_by_email(self, primary_email: str) -> GlobalUser | None:
        """Fetch a single Global User by primary email (case-insensitive), or None if not found."""
        clean = (primary_email or "").strip().lower()
        if not clean:
            return None
        result = await self.db.execute(select(GlobalUser).where(func.lower(GlobalUser.primary_email) == clean))
        return result.scalar_one_or_none()

    async def get_by_phone(self, phone: str) -> GlobalUser | None:
        """Fetch a single Global User by phone number (exact normalized or unambiguous digit match)."""
        clean = normalize_phone(phone)
        if not clean:
            return None
        result = await self.db.execute(select(GlobalUser).where(GlobalUser.phone == clean))
        exact = result.scalar_one_or_none()
        if exact is not None:
            return exact
        if not looks_like_phone(clean):
            return None
        rows = (await self.db.execute(select(GlobalUser).where(GlobalUser.phone.is_not(None)))).scalars().all()
        return pick_unique_phone_match(rows, clean, lambda u: u.phone)

    async def get_by_identifier(self, identifier: str) -> GlobalUser | None:
        """Fetch a Global User by primary_email or phone number."""
        clean = (identifier or "").strip()
        if not clean:
            return None
        by_email = await self.get_by_email(clean)
        if by_email is not None:
            return by_email
        if looks_like_phone(clean):
            return await self.get_by_phone(clean)
        return None

    async def phone_exists(self, phone: str, *, exclude_user_id: uuid.UUID | None = None) -> bool:
        """Return True if another Global User already owns this phone number."""
        clean = normalize_phone(phone)
        if not clean:
            return False
        stmt = select(GlobalUser).where(GlobalUser.phone.is_not(None))
        if exclude_user_id is not None:
            stmt = stmt.where(GlobalUser.id != exclude_user_id)
        rows = (await self.db.execute(stmt)).scalars().all()
        return any(phones_equal(row.phone, clean) for row in rows)

    async def count_all(self) -> int:
        """Return total count of global users via SQL COUNT(*) without materializing rows."""
        result = await self.db.execute(select(func.count(GlobalUser.id)))
        return int(result.scalar_one() or 0)

    async def list_all(
        self,
        *,
        limit: int = 100,
        offset: int = 0,
        search: str | None = None,
        status: str | None = None,
        erp_id: uuid.UUID | None = None,
        no_erp: bool = False,
    ) -> list[GlobalUser]:
        """List Global Users, paged; optional name/email search, status filter (comma list) and ERP filters."""
        stmt = select(GlobalUser)
        if search and search.strip():
            like = f"%{search.strip().lower()}%"
            search_clauses = [
                func.lower(GlobalUser.primary_email).like(like),
                func.lower(GlobalUser.display_name).like(like),
                func.lower(func.coalesce(GlobalUser.phone, "")).like(like),
            ]
            digits = phone_digits(search)
            if len(digits) >= 4:
                search_clauses.append(func.coalesce(GlobalUser.phone, "").like(f"%{digits}%"))
            stmt = stmt.where(or_(*search_clauses))
        if status and status.strip().upper() not in ("", "ALL"):
            wanted = [s.strip().upper() for s in status.split(",") if s.strip()]
            if wanted:
                stmt = stmt.where(GlobalUser.status.in_(wanted))
        if erp_id is not None or no_erp:
            from app.erp_memberships.models import ErpMembership, ErpMembershipStatus

            live = select(ErpMembership.id).where(
                ErpMembership.global_user_id == GlobalUser.id, ErpMembership.status != ErpMembershipStatus.REVOKED
            )
            if erp_id is not None:
                stmt = stmt.where(live.where(ErpMembership.erp_instance_id == erp_id).exists())
            else:
                stmt = stmt.where(~live.exists())
        result = await self.db.execute(stmt.order_by(GlobalUser.created_at, GlobalUser.id).limit(limit).offset(offset))
        return list(result.scalars().all())

    async def create(self, user: GlobalUser) -> GlobalUser:
        """Persist a new `GlobalUser` row and flush so its generated id is available."""
        self.db.add(user)
        await self.db.flush()
        await self.db.refresh(user)
        return user