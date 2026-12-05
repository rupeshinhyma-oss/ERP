"""
Silent access-token renewal for ERP_Main (platform admins and global users).

Access tokens are short-lived (30 minutes by default, at most 120).  The long-lived credential is the central
session (`GlobalSession`, 1 year by default): as long as THAT session is live -- not signed out, not revoked, not past
its own expiry -- and the account is still active, the dashboard may swap its (possibly expired) access token for a
fresh one carrying the same session id.

Why this is safe:
  * the token's signature, issuer and type are still fully verified -- only its 30-minute `exp` is ignored here;
  * the session row in the database is the authority: signing out, "sign out everywhere", a disabled account or a
    session past its 1-year expiry all stop renewal immediately;
  * a token issued before an admin's "sign out everywhere" can never be renewed;
  * a token without a session id (very old logins) cannot be renewed: that user signs in once more.
"""

from __future__ import annotations

import uuid
from datetime import datetime, timezone
from typing import Any

import jwt
from fastapi import APIRouter, Depends, Request
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.config import settings
from app.core.exceptions import UnauthorizedException
from app.core.responses import build_success_response
from app.database.session import get_db_session
from app.global_auth.models import GlobalSession
from app.global_users.models import GlobalUser, GlobalUserStatus
from app.platform_auth.models import PlatformAdmin

router = APIRouter(prefix="/global/auth", tags=["Platform Admin Auth"])

_EXPIRED_OK = {"verify_exp": False, "require": ["iat", "sub", "type"]}


def _utc(dt: datetime) -> datetime:
    return dt if dt.tzinfo is not None else dt.replace(tzinfo=timezone.utc)


def _bearer(request: Request) -> str:
    header = (request.headers.get("authorization") or "").strip()
    if not header.lower().startswith("bearer "):
        raise UnauthorizedException("Sign in again: no session token was sent.")
    token = header[7:].strip()
    if not token:
        raise UnauthorizedException("Sign in again: no session token was sent.")
    return token


def _decode_ignoring_expiry(token: str, *, secret: str, algorithm: str, issuer: str, token_type: str) -> dict | None:
    try:
        claims = jwt.decode(token, secret, algorithms=[algorithm], issuer=issuer, options=_EXPIRED_OK)
    except jwt.PyJWTError:
        return None
    return claims if claims.get("type") == token_type else None


async def _live_session(db: AsyncSession, raw_sid: Any) -> GlobalSession:
    try:
        sid = uuid.UUID(str(raw_sid))
    except (TypeError, ValueError, AttributeError):
        raise UnauthorizedException("This login cannot be renewed. Please sign in again.") from None
    row = await db.scalar(select(GlobalSession).where(GlobalSession.id == sid))
    if row is None or row.revoked_at is not None:
        raise UnauthorizedException("This session was signed out. Please sign in again.")
    if _utc(row.expires_at) <= datetime.now(timezone.utc):
        raise UnauthorizedException("Your session has ended. Please sign in again.")
    return row


@router.post("/refresh", summary="Renew the dashboard access token while the central session is live")
async def refresh_access_token(request: Request, db: AsyncSession = Depends(get_db_session)) -> dict:
    """Swap a (possibly expired) ERP_Main access token for a fresh one bound to the same central session."""
    from app.global_auth.security import create_global_access_token
    from app.platform_auth.dependencies import admin_token_was_signed_out
    from app.platform_auth.security import create_platform_access_token

    token = _bearer(request)
    rid = getattr(request.state, "request_id", "")
    now = datetime.now(timezone.utc)

    # 1. Platform admin token.
    claims = _decode_ignoring_expiry(
        token,
        secret=settings.PLATFORM_JWT_SECRET_KEY,
        algorithm=settings.PLATFORM_JWT_ALGORITHM,
        issuer=settings.PLATFORM_JWT_ISSUER,
        token_type="platform_access",
    )
    if claims is not None:
        if not claims.get("sid"):
            raise UnauthorizedException("This login cannot be renewed. Please sign in again.")
        try:
            admin_id = uuid.UUID(str(claims.get("sub")))
        except (TypeError, ValueError):
            raise UnauthorizedException("Invalid session token subject.") from None
        admin = await db.scalar(select(PlatformAdmin).where(PlatformAdmin.id == admin_id))
        if admin is None or not admin.is_active:
            raise UnauthorizedException("This platform admin account no longer exists or is inactive.")
        if admin_token_was_signed_out(admin, claims):
            raise UnauthorizedException("This session was signed out. Please sign in again.")
        row = await _live_session(db, claims["sid"])
        row.last_activity_at = now
        await db.commit()
        issued = create_platform_access_token(admin.id, role=admin.role.value, session_id=str(row.id))
        return build_success_response(
            {
                "access_token": issued.token,
                "token_type": "bearer",
                "expires_at": issued.expires_at.isoformat(),
                "session_id": str(row.id),
                "session_expires_at": _utc(row.expires_at).isoformat(),
                "principal_type": "platform_admin",
            },
            request_id=rid,
        )

    # 2. Global user token (`jti` is the session id).
    claims = _decode_ignoring_expiry(
        token,
        secret=settings.GLOBAL_AUTH_JWT_SECRET_KEY,
        algorithm=settings.GLOBAL_AUTH_JWT_ALGORITHM,
        issuer=settings.GLOBAL_AUTH_JWT_ISSUER,
        token_type="global_access",
    )
    if claims is None:
        raise UnauthorizedException("Invalid session token. Please sign in again.")
    try:
        user_id = uuid.UUID(str(claims.get("sub")))
    except (TypeError, ValueError):
        raise UnauthorizedException("Invalid session token subject.") from None
    row = await _live_session(db, claims.get("jti"))
    if row.global_user_id != user_id:
        raise UnauthorizedException("This session belongs to another account. Please sign in again.")
    user = await db.scalar(select(GlobalUser).where(GlobalUser.id == user_id))
    if user is None or user.status != GlobalUserStatus.ACTIVE:
        raise UnauthorizedException("This account is no longer active.")
    row.last_activity_at = now
    await db.commit()
    issued = create_global_access_token(global_user_id=user.id, session_id=row.id)
    return build_success_response(
        {
            "access_token": issued.token,
            "token_type": "bearer",
            "expires_at": issued.expires_at.isoformat(),
            "session_id": str(row.id),
            "session_expires_at": _utc(row.expires_at).isoformat(),
            "principal_type": "global_user",
        },
        request_id=rid,
    )