"""
Platform Admin Service.

Business rules for platform-admin authentication and account management:

- Login verifies credentials and issues a short-lived session token.
- Creating a new platform admin requires an existing SUPER_ADMIN caller
  (Phase 3 Step 20's minimal authorization boundary) -- EXCEPT for the
  very first admin account ever created, which has no caller to require
  (see `bootstrap_first_admin`, used only by
  `scripts/seed_platform_admin.py`, never exposed over HTTP).
- Every login attempt (success or failure) and every admin creation is
  recorded to the global audit log (Phase 3 Step 41/19).
"""

from __future__ import annotations

import uuid
from datetime import datetime

from fastapi import HTTPException, status
from sqlalchemy import update

from app.core.config import settings
from app.core.exceptions import ConflictException, ForbiddenException, UnauthorizedException
from app.global_audit.models import AuditActorType, AuditEventType
from app.global_audit.service import GlobalAuditService
from app.global_auth.rate_limit import RateLimiter
from app.platform_auth.models import PlatformAdmin, PlatformAdminRole
from app.platform_auth.repository import PlatformAdminRepository
from app.platform_auth.schemas import PlatformAdminCreate
from app.platform_auth.security import create_platform_access_token, hash_password, needs_rehash, verify_password

_platform_admin_login_limiter = RateLimiter(
    max_attempts=settings.GLOBAL_LOGIN_RATE_LIMIT_MAX_ATTEMPTS,
    window_seconds=settings.GLOBAL_LOGIN_RATE_LIMIT_WINDOW_SECONDS,
)


class PlatformAuthService:
    """Orchestrates platform-admin login and account management."""

    def __init__(self, repository: PlatformAdminRepository, audit: GlobalAuditService) -> None:
        """Wire the service to its repository and the global audit service."""
        self.repository = repository
        self.audit = audit

    async def login_with_session(
        self, *, email: str, password: str, ip: str | None = None, user_agent: str | None = None
    ) -> tuple[PlatformAdmin, str, datetime, str]:
        """
        Verify credentials, open ONE new central session for this login, and issue a token bound to it.

        Returns (admin, token, expires_at, session_id).  Two logins of the same admin get two different session ids,
        so signing out of one never signs out the other.
        """
        from app.global_auth.session_ops import open_admin_session

        admin = await self._authenticate(email=email, password=password)
        session_id = await open_admin_session(self.repository.db, admin, ip=ip, user_agent=user_agent)
        issued = create_platform_access_token(admin.id, role=admin.role.value, session_id=session_id)
        await self.audit.record(
            event_type=AuditEventType.PLATFORM_ADMIN_LOGIN_SUCCEEDED,
            actor_type=AuditActorType.HUMAN_ADMIN,
            actor_id=admin.id,
            actor_label=admin.email,
        )
        return admin, issued.token, issued.expires_at, session_id

    async def login(self, *, email: str, password: str) -> tuple[PlatformAdmin, str, datetime]:
        """
        Verify credentials and issue a session token.

        Uses one identical error message and constant-shape response
        for both "no such admin" and "wrong password" so a caller can't
        enumerate valid admin emails by observing which failure they got
        -- the same pattern Yinglima's own login endpoint follows.
        """
        admin = await self._authenticate(email=email, password=password)
        issued = create_platform_access_token(admin.id, role=admin.role.value)
        await self.audit.record(
            event_type=AuditEventType.PLATFORM_ADMIN_LOGIN_SUCCEEDED,
            actor_type=AuditActorType.HUMAN_ADMIN,
            actor_id=admin.id,
            actor_label=admin.email,
        )
        return admin, issued.token, issued.expires_at

    async def _authenticate(self, *, email: str, password: str) -> PlatformAdmin:
        """Check the credentials (identical error for unknown admin and wrong password) and return the admin."""
        rate_key = f"platform_admin:{(email or '').strip().lower()}"
        if not _platform_admin_login_limiter.check_and_record(rate_key):
            raise HTTPException(
                status_code=status.HTTP_429_TOO_MANY_REQUESTS,
                detail="Too many login attempts. Please wait and try again.",
            )
        admin = await self.repository.get_by_identifier(email)
        if admin is None or not admin.is_active or not verify_password(password, admin.password_hash):
            await self.audit.record(
                event_type=AuditEventType.PLATFORM_ADMIN_LOGIN_FAILED,
                actor_type=AuditActorType.HUMAN_ADMIN,
                actor_label=email,
            )
            await self.repository.db.commit()
            raise UnauthorizedException("Invalid email, phone number, or password.")
        _platform_admin_login_limiter.reset(rate_key)
        # BUG-001: Safe conditional Argon2id upgrade on successful legacy login.
        stored_hash = admin.password_hash
        if stored_hash and needs_rehash(stored_hash):
            upgraded_hash = hash_password(password)
            rehash_result = await self.repository.db.execute(
                update(PlatformAdmin)
                .where(PlatformAdmin.id == admin.id, PlatformAdmin.password_hash == stored_hash)
                .values(password_hash=upgraded_hash)
            )
            if (rehash_result.rowcount or 0) > 0:
                admin.password_hash = upgraded_hash
        return admin

    async def create_admin(self, payload: PlatformAdminCreate, *, created_by: PlatformAdmin) -> PlatformAdmin:
        """Create a new platform admin. Caller must already be an authenticated SUPER_ADMIN."""
        if created_by.role != PlatformAdminRole.SUPER_ADMIN:
            raise ForbiddenException("Only a SUPER_ADMIN can create platform admin accounts.")
        return await self._create(payload, actor_id=created_by.id, actor_label=created_by.email)

    async def bootstrap_first_admin(self, payload: PlatformAdminCreate) -> PlatformAdmin:
        """
        Create the very first platform admin account, with no caller to authorize against.

        Only ever invoked from `scripts/seed_platform_admin.py` (never
        from an HTTP route) and only succeeds while zero admin accounts
        exist -- see the guard in `_create`'s caller here vs.
        `create_admin` above, which always requires a SUPER_ADMIN.
        """
        existing_count = await self.repository.count()
        if existing_count > 0:
            raise ConflictException(
                "Platform admin accounts already exist; use create_admin (as an existing "
                "SUPER_ADMIN) instead of bootstrap_first_admin."
            )
        return await self._create(payload, actor_id=None, actor_label="bootstrap")

    async def _create(self, payload: PlatformAdminCreate, *, actor_id: uuid.UUID | None, actor_label: str) -> PlatformAdmin:
        """Shared creation logic for both `create_admin` and `bootstrap_first_admin`."""
        existing = await self.repository.get_by_email(payload.email)
        if existing is not None:
            raise ConflictException(f"A platform admin with email {payload.email!r} already exists.")
        if payload.phone and await self.repository.phone_exists(payload.phone):
            raise ConflictException(f"A platform admin with phone number {payload.phone!r} already exists.")

        admin = PlatformAdmin(
            email=payload.email,
            display_name=payload.display_name,
            phone=payload.phone,
            password_hash=hash_password(payload.password),
            role=payload.role,
        )
        created = await self.repository.create(admin)
        await self.audit.record(
            event_type=AuditEventType.PLATFORM_ADMIN_CREATED,
            actor_type=AuditActorType.HUMAN_ADMIN if actor_id else AuditActorType.SYSTEM,
            actor_id=actor_id,
            actor_label=actor_label,
            target_type="platform_admin",
            target_id=created.id,
            details={"role": payload.role.value},
        )
        return created
