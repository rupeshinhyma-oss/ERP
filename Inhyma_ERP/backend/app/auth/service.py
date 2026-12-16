"""
Auth Service.

All authentication business logic lives here: credential verification,
account lockout, login rate limiting, token issuance/rotation, session
tracking, and password change/reset. Routes only translate HTTP <->
these methods; repositories only translate these methods <-> SQL.
"""

from __future__ import annotations

import uuid
from dataclasses import dataclass, field
from datetime import datetime, timedelta, timezone

from sqlalchemy import update

from app.auth.models import Session
from app.auth.repository import PasswordHistoryRepository, SessionRepository, TokenBlacklistRepository
from app.auth.security import (
    InvalidTokenError,
    TokenType,
    create_access_token,
    create_refresh_token,
    decode_token,
    hash_password,
    needs_rehash,
    validate_password_strength,
    verify_password,
)
from app.cache.base import CacheBackend
from app.core.config import settings
from app.core.exceptions import ForbiddenException, TooManyRequestsException, UnauthorizedException, ValidationException
from app.rbac.repository import RoleRepository
from app.users.models import User, UserStatus
from app.users.repository import UserRepository


@dataclass
class LoginContext:
    """Request-derived context needed for lockout/rate-limiting and session tracking."""

    ip_address: str | None = None
    user_agent: str | None = None
    device_info: str | None = None


class AdminPermissionSet(set):
    """
    Permission set for administrator accounts.
    Allows positive permission checks to evaluate to True by default,
    while never fabricating negative/deny markers (``deny:``, ``block:``, ``!``, ``-``)
    that are not actually present in the set.
    """

    def __contains__(self, item: object) -> bool:
        if isinstance(item, str) and item.startswith(("deny:", "block:", "!", "-")):
            return super().__contains__(item)
        return True


LOCAL_SESSION_PREFIX = "loc-"


def new_local_session_id() -> str:
    """Fallback session id when ERP_Main could not be reached at login: valid in THIS ERP only."""
    return f"{LOCAL_SESSION_PREFIX}{uuid.uuid4().hex}"


@dataclass
class CurrentUser:
    """
    The resolved identity + authorization context of an authenticated request.

    Built once per request by ``app.auth.dependencies.get_current_user`` from
    a verified access token, and passed down to route handlers /
    ``require_permission`` checks.
    """

    id: uuid.UUID
    username: str
    permissions: set[str] = field(default_factory=set)
    access_token_jti: str = ""
    must_change_password: bool = False
    is_super_admin: bool = False
    session_id: str = ""  # the login (session) this request belongs to; "" for an older token without one
    display_name: str = ""
    full_name: str = ""

    @property
    def actor_label(self) -> str:
        """Primary human-readable identity (Display Name first, falling back to full_name then username)."""
        return self.display_name or self.full_name or self.username

    @property
    def is_admin(self) -> bool:
        return self.is_super_admin or self.username == settings.BOOTSTRAP_ADMIN_USERNAME


class AuthService:
    """Orchestrates authentication flows on top of the user/session/token repositories."""

    def __init__(
        self,
        user_repository: UserRepository,
        role_repository: RoleRepository,
        session_repository: SessionRepository,
        token_blacklist_repository: TokenBlacklistRepository,
        password_history_repository: PasswordHistoryRepository,
        cache: CacheBackend,
    ) -> None:
        """Bind this service to its repositories and the rate-limiting cache."""
        self.user_repository = user_repository
        self.role_repository = role_repository
        self.session_repository = session_repository
        self.token_blacklist_repository = token_blacklist_repository
        self.password_history_repository = password_history_repository
        self.cache = cache

    # --- Login rate limiting (per-identifier, independent of account lockout) ---
    def _rate_limit_key(self, identifier: str) -> str:
        """Build the cache key tracking login attempts for a given identifier."""
        return CacheBackend.build_key("login_rate_limit", identifier.lower())

    async def _check_rate_limit(self, identifier: str) -> None:
        """Reject the login attempt outright if the identifier has been hammered recently."""
        key = self._rate_limit_key(identifier)
        attempts = await self.cache.get(key) or 0
        if attempts >= settings.LOGIN_RATE_LIMIT_MAX_ATTEMPTS:
            raise TooManyRequestsException(
                "Too many login attempts. Please wait a few minutes before trying again."
            )

    async def _record_rate_limit_attempt(self, identifier: str) -> None:
        """Increment the login-attempt counter for an identifier within the rate-limit window."""
        key = self._rate_limit_key(identifier)
        attempts = (await self.cache.get(key) or 0) + 1
        await self.cache.set(key, attempts, ttl_seconds=settings.LOGIN_RATE_LIMIT_WINDOW_SECONDS)

    # --- Effective Permissions helper ---------------------------------------
    async def get_user_effective_permissions(self, user_id: uuid.UUID, *, force_refresh: bool = False) -> set[str]:
        """Fetch user's effective permissions with caching and immediate invalidation support."""
        cache_key = CacheBackend.build_key("user_perms", str(user_id))
        if not force_refresh:
            cached = await self.cache.get(cache_key)
            if cached is not None and isinstance(cached, list):
                if "*" in cached:
                    return AdminPermissionSet(cached)
                return set(cached)

        perms = await self.role_repository.get_permission_codes_for_user(user_id)
        if "*" in perms:
            perms = AdminPermissionSet(perms)
        await self.cache.set(cache_key, list(perms), ttl_seconds=3600)
        return perms

    # --- Login --------------------------------------------------------------
    async def login(
        self, *, identifier: str, password: str, context: LoginContext, session_resolver=None
    ) -> tuple[User, str, str]:
        """
        Verify credentials and, on success, issue a new access/refresh token pair.

        `session_resolver(user)` is awaited only AFTER the credentials are verified; it returns the central session id
        to put in the tokens (or None).  Any failure there is swallowed on purpose: a central problem must never
        block a legitimate login, the tokens then carry a clearly labelled local-only session id instead.
        """
        await self._check_rate_limit(identifier)

        user = await self.user_repository.get_by_identifier(identifier)
        if user is None or user.deleted_at is not None:
            await self._record_rate_limit_attempt(identifier)
            raise UnauthorizedException("Invalid username/email/phone number or password.")

        if user.locked_until is not None and not user.is_locked:
            # Temporary lock duration has expired; clear lockout state
            user.locked_until = None
            user.failed_login_count = 0
            if user.status == UserStatus.LOCKED:
                user.status = UserStatus.ACTIVE
            await self.user_repository.update(user)

        if user.is_locked or user.status == UserStatus.LOCKED:
            raise UnauthorizedException(
                "This account is temporarily locked due to repeated failed login attempts. "
                "Please try again later or contact an administrator."
            )

        if not user.has_login or user.password_hash is None:
            # A no-login user (Employee/User merge -- workforce member with
            # no ERP access) can never authenticate. Checked before
            # verify_password() specifically because password_hash is NULL
            # for these accounts, and passing None into the Argon2 verifier
            # raises TypeError rather than a clean mismatch -- this must be
            # rejected here, not fall through to that call.
            await self._record_rate_limit_attempt(identifier)
            raise UnauthorizedException("Invalid username/email/phone number or password.")

        if not verify_password(password, user.password_hash):
            await self._record_rate_limit_attempt(identifier)
            await self._register_failed_attempt(user)
            raise UnauthorizedException("Invalid username/email/phone number or password.")

        if not user.can_login:
            raise UnauthorizedException("This account is not active. Please contact an administrator.")

        if getattr(settings, "ENFORCE_CENTRAL_MEMBERSHIP_ON_LOGIN", False):
            from app.federation.erp_main_client import MembershipLookupError, lookup_membership_by_local_user

            try:
                membership = await lookup_membership_by_local_user(str(user.id))
            except MembershipLookupError as exc:
                raise UnauthorizedException("Access denied by central identity policy.") from exc

            if membership.get("status") != "ACTIVE":
                raise UnauthorizedException("Access denied by central identity policy.")
            if membership.get("global_user_status") and membership.get("global_user_status") != "ACTIVE":
                raise UnauthorizedException("Access denied by central identity policy.")

        # Success: reset failed-attempt counter and record login.
        stored_hash = user.password_hash
        user.failed_login_count = 0
        # Forced password change was removed (users change it from Profile when they want):
        # clear the flag / status on any account still carrying it from before.
        if user.must_change_password or user.status == UserStatus.PASSWORD_CHANGE_REQUIRED:
            user.must_change_password = False
            if user.status == UserStatus.PASSWORD_CHANGE_REQUIRED:
                user.status = UserStatus.ACTIVE
        user.locked_until = None
        if user.status == UserStatus.LOCKED:
            user.status = UserStatus.ACTIVE
        user.last_login_at = datetime.now(timezone.utc)
        await self.user_repository.update(user)

        # BUG-001: Safe conditional Argon2id upgrade on successful legacy login.
        # Matching WHERE password_hash = old_hash guarantees we never overwrite a
        # concurrent password change made in another transaction.
        if stored_hash and needs_rehash(stored_hash):
            upgraded_hash = hash_password(password)
            rehash_result = await self.user_repository.session.execute(
                update(User)
                .where(User.id == user.id, User.password_hash == stored_hash)
                .values(password_hash=upgraded_hash)
            )
            if (rehash_result.rowcount or 0) > 0:
                user.password_hash = upgraded_hash

        # Clear any prior force-logout timestamp upon successful login
        await self.cache.delete(CacheBackend.build_key("auth_force_logout", str(user.id)))

        central_session_id: str | None = None
        if session_resolver is not None:
            try:
                central_session_id = await session_resolver(user)
            except Exception:
                central_session_id = None
        access_token, refresh_token = await self._issue_token_pair(user, context, session_id=central_session_id)
        return user, access_token, refresh_token

    async def _register_failed_attempt(self, user: User) -> None:
        """Increment a user's failed-login counter, locking the account if threshold is hit."""
        user.failed_login_count += 1
        if user.failed_login_count >= settings.MAX_FAILED_LOGIN_ATTEMPTS:
            user.locked_until = datetime.now(timezone.utc) + timedelta(minutes=settings.ACCOUNT_LOCK_MINUTES)
            user.status = UserStatus.LOCKED
        await self.user_repository.update(user)

    async def _issue_token_pair(
        self, user: User, context: LoginContext, session_id: str | None = None
    ) -> tuple[str, str]:
        """Issue a fresh access + refresh token pair (both bound to ONE session id) and persist the session row."""
        sid = session_id or new_local_session_id()
        permissions = await self.get_user_effective_permissions(user.id, force_refresh=True)
        compact_perms = ["*"] if ("*" in permissions or isinstance(permissions, AdminPermissionSet)) else []
        access = create_access_token(user.id, permissions=compact_perms, session_id=sid)
        refresh = create_refresh_token(user.id, session_id=sid)

        await self.session_repository.create(
            user_id=user.id,
            refresh_token_jti=refresh.jti,
            device_info=context.device_info,
            user_agent=context.user_agent,
            ip_address=context.ip_address,
            is_revoked=False,
            expires_at=refresh.expires_at,
        )
        return access.token, refresh.token

    # --- Federated (SSO) login (Multi-ERP Platform, Phase 4) -------------------
    async def issue_session_for_federated_user(
        self, user: User, context: LoginContext, session_id: str | None = None
    ) -> tuple[str, str]:
        """
        Establish an existing-shape local session for a user resolved via federation (Phase 4 Step 27).

        This is the ENTIRE federation adapter's touch point into
        `app.auth`: everything before this call (verifying ERP_Main's
        token, resolving GlobalUser -> local_user_id via the trusted
        membership lookup) happens in `app.federation`, and everything
        after this call (JWT shape, session table, refresh, RBAC) is
        identical to direct password login -- this method exists only so
        `app.federation` doesn't need to duplicate `_issue_token_pair`'s
        logic or reach into a private method from outside this module.
        Still enforces `user.can_login` (Step 25: local user status
        remains authoritative even after a valid federated identity is
        presented) -- a disabled/locked local user is rejected here
        exactly as it would be on direct login, regardless of how valid
        the federation token was.
        """
        if not user.can_login:
            raise UnauthorizedException("This account is not active. Please contact an administrator.")
        return await self._issue_token_pair(user, context, session_id=session_id)

    # --- Refresh --------------------------------------------------------------
    async def refresh(self, *, refresh_token: str, context: LoginContext) -> tuple[str, str]:
        """Rotate a refresh token: verify it, revoke it, and issue a brand new pair."""
        try:
            payload = decode_token(refresh_token, expected_type=TokenType.REFRESH)
        except InvalidTokenError as exc:
            raise UnauthorizedException("Invalid or expired refresh token.") from exc

        jti = payload["jti"]
        if await self.token_blacklist_repository.is_blacklisted(jti):
            raise UnauthorizedException("This refresh token has been revoked.")
        sid = payload.get("sid")
        if sid:
            await self._ensure_session_active(str(sid))

        session = await self.session_repository.get_by_refresh_jti(jti)
        if session is None or not session.is_active:
            raise UnauthorizedException("This session is no longer active. Please log in again.")

        user = await self.user_repository.get_by_id(uuid.UUID(payload["sub"]))
        if user is None or not user.can_login:
            raise UnauthorizedException("This account is not active. Please contact an administrator.")

        # Rotate: revoke the old session/token, issue a fresh pair.
        await self.session_repository.revoke(session, reason="rotated_on_refresh")
        await self.token_blacklist_repository.blacklist(
            jti=jti,
            token_type=TokenType.REFRESH.value,
            user_id=user.id,
            expires_at=session.expires_at,
            reason="rotated_on_refresh",
        )
        session.last_used_at = datetime.now(timezone.utc)

        access_token, new_refresh_token = await self._issue_token_pair(user, context, session_id=str(sid) if sid else None)
        return access_token, new_refresh_token

    # --- Logout -----------------------------------------------------------------
    async def logout(self, *, access_token_jti: str, access_token_exp: datetime, refresh_token: str) -> None:
        """Blacklist the current access token and revoke the session behind the refresh token."""
        await self.token_blacklist_repository.blacklist(
            jti=access_token_jti,
            token_type=TokenType.ACCESS.value,
            user_id=None,
            expires_at=access_token_exp,
            reason="logout",
        )
        try:
            payload = decode_token(refresh_token, expected_type=TokenType.REFRESH)
        except InvalidTokenError:
            return

        session = await self.session_repository.get_by_refresh_jti(payload["jti"])
        if session is not None and session.is_active:
            await self.session_repository.revoke(session, reason="logout")
            await self.token_blacklist_repository.blacklist(
                jti=payload["jti"],
                token_type=TokenType.REFRESH.value,
                user_id=None,
                expires_at=session.expires_at,
                reason="logout",
            )

    async def force_logout_user(self, user_id: uuid.UUID, *, reason: str = "admin_force_logout") -> int:
        """Revoke every active session for a user, terminate live connections, and invalidate access tokens."""
        revoked_count = await self.session_repository.revoke_all_for_user(user_id, reason=reason)
        # Record revocation timestamp in cache to invalidate any in-flight access tokens
        logout_key = CacheBackend.build_key("auth_force_logout", str(user_id))
        now_ts = int(datetime.now(timezone.utc).timestamp())
        await self.cache.set(logout_key, now_ts, ttl_seconds=settings.ACCESS_TOKEN_EXPIRE_MINUTES * 60 * 2)
        # Disconnect any open WebSocket connections for this user in real time
        try:
            from app.events.manager import connection_manager
            await connection_manager.disconnect_user(user_id)
        except Exception:
            pass
        return revoked_count

    # --- Per-session revocation (one login = one session id) -----------------------
    @staticmethod
    def _sid_key(sid: str) -> str:
        return f"sid:{sid}"

    async def session_is_revoked(self, sid: str) -> bool:
        """Has this exact session id been signed out here?  (cached; the answer is also stored durably)"""
        cache_key = CacheBackend.build_key("session_revoked", sid)
        cached = await self.cache.get(cache_key)
        if cached is not None:
            return str(cached) == "1"
        revoked = await self.token_blacklist_repository.is_blacklisted(self._sid_key(sid))
        await self.cache.set(cache_key, 1 if revoked else 0, ttl_seconds=3600 if revoked else 5)
        return revoked

    async def revoke_session(self, sid: str, *, reason: str = "session_signed_out") -> None:
        """
        End ONE login: every access and refresh token carrying this session id stops working in this ERP, and the
        live connections of that session are closed.  Other sessions of the same person are untouched.
        """
        if not sid:
            return
        expires_at = (
            datetime.now(timezone.utc) + timedelta(minutes=settings.ACCESS_TOKEN_EXPIRE_MINUTES) + timedelta(days=1)
        )
        await self.token_blacklist_repository.blacklist(
            jti=self._sid_key(sid), token_type="session", user_id=None, expires_at=expires_at, reason=reason
        )
        await self.cache.set(CacheBackend.build_key("session_revoked", sid), 1, ttl_seconds=3600)
        try:
            from app.events.manager import connection_manager

            await connection_manager.disconnect_session(sid)
        except Exception:
            pass

    async def _ensure_session_active(self, sid: str) -> None:
        """
        Reject a token whose session was signed out.  Two independent safety nets, so a lost message can never leave
        a signed-out session alive: (1) ERP_Main pushes the revoke here; (2) for central sessions this ERP also asks
        ERP_Main now and then (cached ~45s, fail-open if ERP_Main is unreachable).
        """
        if await self.session_is_revoked(sid):
            raise UnauthorizedException("This session was signed out. Please log in again.")
        if sid.startswith(LOCAL_SESSION_PREFIX):
            return
        from app.federation.erp_main_client import central_session_state

        if await central_session_state(sid) == "revoked":
            await self.revoke_session(sid, reason="central_session_revoked")
            raise UnauthorizedException("This session was signed out. Please log in again.")

    # --- Sessions -----------------------------------------------------------------
    async def list_sessions(self, user_id: uuid.UUID) -> list[Session]:
        """List a user's currently active sessions."""
        return await self.session_repository.list_active_for_user(user_id)

    # --- Password management --------------------------------------------------------
    async def change_password(self, user: User, *, current_password: str, new_password: str) -> None:
        """Change a user's own password, verifying current password and strength policy."""
        if not user.has_login or user.password_hash is None:
            raise UnauthorizedException("This account does not have login access.")
        if not verify_password(current_password, user.password_hash):
            raise UnauthorizedException("Current password is incorrect.")
        await self._set_password(user, new_password, require_change_on_next_login=False)
        if user.status == UserStatus.PASSWORD_CHANGE_REQUIRED:
            user.status = UserStatus.ACTIVE
            await self.user_repository.update(user)
        await self.force_logout_user(user.id, reason="password_changed")

    async def admin_reset_password(self, user: User, new_password: str) -> None:
        """Admin-driven password reset."""
        await self._set_password(user, new_password)
        await self.user_repository.update(user)
        await self.force_logout_user(user.id, reason="password_reset")

    async def _set_password(
        self, user: User, new_password: str, *, require_change_on_next_login: bool = False
    ) -> None:
        """Validate strength + history, then hash and persist a new password for a user."""
        violations = validate_password_strength(new_password)
        if violations:
            raise ValidationException("The new password does not meet the password policy.", details=violations)

        recent_hashes = await self.password_history_repository.list_recent_for_user(
            user.id, limit=settings.PASSWORD_HISTORY_SIZE
        )
        if any(verify_password(new_password, entry.password_hash) for entry in recent_hashes):
            raise ValidationException(
                f"You cannot reuse any of your last {settings.PASSWORD_HISTORY_SIZE} passwords."
            )
        if user.password_hash is not None and verify_password(new_password, user.password_hash):
            raise ValidationException("The new password must be different from your current password.")

        new_hash = hash_password(new_password)
        if user.password_hash is not None:
            await self.password_history_repository.record(user.id, user.password_hash)
        user.password_hash = new_hash
        user.password_changed_at = datetime.now(timezone.utc)
        # ``require_change_on_next_login`` is accepted for compatibility but ignored: the system never forces a
        # password change any more.
        user.must_change_password = False
        if user.status == UserStatus.PASSWORD_CHANGE_REQUIRED:
            user.status = UserStatus.ACTIVE
        await self.user_repository.update(user)

    async def forgot_password(self, identifier: str) -> None:
        """Record a self-service password-reset request."""
        user = await self.user_repository.get_by_identifier(identifier)
        if user is None:
            return
        # The account itself is NOT changed (no forced password change).  Administrators get an in-app
        # notification (and a mobile push when push is enabled) so they can reset the password from Users.
        from datetime import date

        from sqlalchemy import and_, or_, select

        from app.notifications.models import Notification
        from app.rbac.models import Role, RoleAssignmentStatus, UserRole

        today = date.today()
        stmt = (
            select(UserRole.user_id)
            .join(Role, UserRole.role_id == Role.id)
            .where(
                Role.name.in_(["super_admin", "admin"]),
                Role.deleted_at.is_(None),
                UserRole.status == RoleAssignmentStatus.ACTIVE,
                or_(UserRole.effective_from.is_(None), UserRole.effective_from <= today),
                or_(UserRole.effective_to.is_(None), UserRole.effective_to >= today),
            )
            .distinct()
        )
        session = self.role_repository.session
        admin_ids = [row[0] for row in (await session.execute(stmt)).all() if row[0] != user.id]
        who = user.display_name or user.full_name or user.username or user.email or "A user"
        for admin_id in admin_ids:
            session.add(
                Notification(
                    user_id=admin_id,
                    type="PASSWORD_RESET_REQUEST",
                    title="Password reset requested",
                    message=f"{who} ({user.username or user.email}) asked for a password reset. Reset it from Users.",
                    link="/users",
                )
            )
        await session.flush()

    async def _is_user_super_admin(self, user_id: uuid.UUID) -> bool:
        """Check if user holds an active, non-expired super_admin role assignment."""
        from datetime import date
        from sqlalchemy import and_, or_, select
        from app.rbac.models import Role, RoleAssignmentStatus, UserRole

        today = date.today()
        assignment_in_effect = and_(
            UserRole.status == RoleAssignmentStatus.ACTIVE,
            or_(UserRole.effective_from.is_(None), UserRole.effective_from <= today),
            or_(UserRole.effective_to.is_(None), UserRole.effective_to >= today),
        )
        stmt = (
            select(Role.id)
            .join(UserRole, UserRole.role_id == Role.id)
            .where(
                UserRole.user_id == user_id,
                Role.name == "super_admin",
                Role.deleted_at.is_(None),
                assignment_in_effect,
            )
        )
        res = await self.role_repository.session.execute(stmt)
        return res.scalar_one_or_none() is not None

    # --- Access-token verification (used by get_current_user dependency) ---
    async def verify_access_token(self, token: str) -> CurrentUser:
        """Decode and verify an access token, checking blacklist and fetching live effective permissions."""
        try:
            payload = decode_token(token, expected_type=TokenType.ACCESS)
        except InvalidTokenError as exc:
            raise UnauthorizedException("Invalid or expired access token.") from exc

        if await self.token_blacklist_repository.is_blacklisted(payload["jti"]):
            raise UnauthorizedException("This access token has been revoked.")

        token_sid = payload.get("sid")
        if token_sid:
            await self._ensure_session_active(str(token_sid))

        user_id = uuid.UUID(payload["sub"])

        # Check if user was force-logged-out after this token was issued
        logout_key = CacheBackend.build_key("auth_force_logout", str(user_id))
        forced_ts = await self.cache.get(logout_key)
        if forced_ts is not None:
            token_iat = payload.get("iat", 0)
            if token_iat <= int(forced_ts):
                raise UnauthorizedException("Your session has been terminated by an administrator. Please log in again.")

        user = await self.user_repository.get_by_id(user_id)
        if user is None or user.deleted_at is not None:
            raise UnauthorizedException("User account no longer exists.")
        if not user.can_login:
            raise ForbiddenException("This account is not active.")

        # Dynamically fetch effective permissions (authoritative, live from DB/cache with instant invalidation)
        # Stale JWT claims must never override or resurrect revoked permissions or direct denials.
        live_permissions = await self.get_user_effective_permissions(user_id)
        jwt_perms = set(payload.get("perms") or [])

        # Only allow non-admin JWT perm fallback for pure ad-hoc tokens when the user has
        # zero RBAC rows in the database (never resurrect revoked/empty permissions for DB users).
        if not live_permissions and jwt_perms and "*" not in jwt_perms:
            from sqlalchemy import select as sa_select
            from sqlalchemy.ext.asyncio import AsyncSession as SAAsyncSession
            from app.rbac.models import UserPermission, UserRole

            session = getattr(self.role_repository, "session", None)
            has_db_rbac = False
            if isinstance(session, SAAsyncSession):
                ur_hit = (
                    await session.execute(sa_select(UserRole.id).where(UserRole.user_id == user_id).limit(1))
                ).scalar_one_or_none()
                up_hit = (
                    await session.execute(sa_select(UserPermission.id).where(UserPermission.user_id == user_id).limit(1))
                ).scalar_one_or_none()
                has_db_rbac = ur_hit is not None or up_hit is not None
            if not has_db_rbac:
                live_permissions = jwt_perms

        is_super = (
            user.username == settings.BOOTSTRAP_ADMIN_USERNAME
            or "*" in live_permissions
            or await self._is_user_super_admin(user.id)
        )

        if is_super:
            if not isinstance(live_permissions, AdminPermissionSet):
                live_permissions = AdminPermissionSet(live_permissions)
            live_permissions.add("*")

        return CurrentUser(
            id=user.id,
            username=user.username or user.email or str(user.id),
            permissions=live_permissions,
            access_token_jti=payload["jti"],
            must_change_password=user.must_change_password,
            is_super_admin=is_super,
            session_id=str(token_sid or ""),
            display_name=user.display_name or user.full_name or "",
            full_name=user.full_name or "",
        )