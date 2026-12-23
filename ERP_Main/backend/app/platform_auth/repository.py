"""Platform Admin Repository -- pure DB access, no business rules."""

from __future__ import annotations

import uuid

from sqlalchemy import func, select
from sqlalchemy.ext.asyncio import AsyncSession

from app.global_users.models import GlobalUser
from app.global_users.phone import looks_like_phone, normalize_phone, phones_equal, pick_unique_phone_match
from app.platform_auth.models import PlatformAdmin


class PlatformAdminRepository:
    """Data access for the `platform_admins` table."""

    def __init__(self, db: AsyncSession) -> None:
        """Store the request-scoped `AsyncSession`."""
        self.db = db

    async def get_by_id(self, admin_id: uuid.UUID) -> PlatformAdmin | None:
        """Fetch a single platform admin by id, or None if not found."""
        result = await self.db.execute(select(PlatformAdmin).where(PlatformAdmin.id == admin_id))
        return result.scalar_one_or_none()

    async def get_by_email(self, email: str) -> PlatformAdmin | None:
        """Fetch a single platform admin by email (case-insensitive), or None if not found."""
        clean = (email or "").strip().lower()
        if not clean:
            return None
        result = await self.db.execute(select(PlatformAdmin).where(func.lower(PlatformAdmin.email) == clean))
        return result.scalar_one_or_none()

    async def get_by_phone(self, phone: str) -> PlatformAdmin | None:
        """Fetch a single platform admin by phone (including mirrored GlobalUser phone fallback)."""
        clean = normalize_phone(phone)
        if not clean or not looks_like_phone(clean):
            return None
        admins = (await self.db.execute(select(PlatformAdmin))).scalars().all()
        matched = pick_unique_phone_match(admins, clean, lambda a: a.phone)
        if matched is not None:
            return matched
        mirror_rows = (
            await self.db.execute(select(GlobalUser).where(GlobalUser.phone.is_not(None)))
        ).scalars().all()
        mirror = pick_unique_phone_match(mirror_rows, clean, lambda u: u.phone)
        if mirror is not None:
            return await self.get_by_email(mirror.primary_email)
        return None

    async def get_by_identifier(self, identifier: str) -> PlatformAdmin | None:
        """Fetch a platform admin by email or phone number."""
        clean = (identifier or "").strip()
        if not clean:
            return None
        admin = await self.get_by_email(clean)
        if admin is not None:
            return admin
        if looks_like_phone(clean):
            return await self.get_by_phone(clean)
        return None

    async def phone_exists(self, phone: str) -> bool:
        """Return True if an active or existing platform admin already owns this phone number."""
        clean = normalize_phone(phone)
        if not clean:
            return False
        admins = (
            await self.db.execute(select(PlatformAdmin).where(PlatformAdmin.phone.is_not(None)))
        ).scalars().all()
        return any(phones_equal(a.phone, clean) for a in admins)

    async def count(self) -> int:
        """Return how many platform admin rows currently exist (used to gate bootstrap)."""
        result = await self.db.execute(select(PlatformAdmin))
        return len(result.scalars().all())

    async def create(self, admin: PlatformAdmin) -> PlatformAdmin:
        """Persist a new `PlatformAdmin` row and flush so its generated id is available."""
        self.db.add(admin)
        await self.db.flush()
        await self.db.refresh(admin)
        return admin
