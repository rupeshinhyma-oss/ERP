"""
Rule: a login lasts 1 year (the central session); access tokens last 30 minutes and are renewed silently through
POST /global/auth/refresh while that session is live.  Signing out, an ended session or a disabled account stops
renewal at once.
"""
from __future__ import annotations

from datetime import datetime, timedelta, timezone

import jwt
import pytest
from sqlalchemy import update

import app.database.engine as engine_module
from app.core.config import Settings, settings
from app.global_auth.models import GlobalSession
from app.global_auth.security import decode_global_access_token
from app.platform_auth.security import decode_platform_access_token

PW = "Str0ng!Passw0rd"
ADMIN_PW = "Test-Password-123!"
REFRESH = "/api/v1/global/auth/refresh"


def _h(tok):
    return {"Authorization": f"Bearer {tok}"}


def _expired_copy(token: str, *, secret: str, algorithm: str) -> str:
    """The same token, re-signed with an `exp` in the past (what the browser holds after 30 minutes)."""
    claims = jwt.decode(token, secret, algorithms=[algorithm], options={"verify_signature": False})
    claims["exp"] = int((datetime.now(timezone.utc) - timedelta(minutes=5)).timestamp())
    claims["iat"] = int((datetime.now(timezone.utc) - timedelta(minutes=35)).timestamp())
    return jwt.encode(claims, secret, algorithm=algorithm)


async def _set_session(sid: str, **values) -> None:
    import uuid

    async with engine_module._sessionmaker() as db:
        await db.execute(update(GlobalSession).where(GlobalSession.id == uuid.UUID(sid)).values(**values))
        await db.commit()


async def _admin_login(client, super_admin_client):
    email = (await super_admin_client.get("/api/v1/global/auth/me")).json()["data"]["email"]
    return (await client.post("/api/v1/global/auth/login", json={"email": email, "password": ADMIN_PW})).json()["data"]


async def _user_login(admin_client, client, email):
    uid = (await admin_client.post("/api/v1/global/users", json={"display_name": "U", "primary_email": email, "phone": f"+919{sum((i+1)*(i+7)*ord(ch) for i, ch in enumerate(email)) % 10**9:09d}"})).json()["data"]["id"]
    await admin_client.patch(f"/api/v1/global/users/{uid}", json={"metadata": {"default_password": PW}})
    data = (await client.post("/api/v1/global/user-auth/login", json={"email": email, "password": PW})).json()["data"]
    return uid, data


# ----------------------------------------------------------------------------- lifetimes
def test_session_lasts_one_year_and_tokens_stay_short():
    assert settings.GLOBAL_SESSION_MAX_LIFETIME_HOURS == 8760
    assert Settings(GLOBAL_SESSION_MAX_LIFETIME_HOURS=87600).GLOBAL_SESSION_MAX_LIFETIME_HOURS == 8760
    assert Settings(GLOBAL_SESSION_MAX_LIFETIME_HOURS=0).GLOBAL_SESSION_MAX_LIFETIME_HOURS == 8760
    assert Settings(GLOBAL_SESSION_MAX_LIFETIME_HOURS=168).GLOBAL_SESSION_MAX_LIFETIME_HOURS == 168
    assert settings.PLATFORM_ACCESS_TOKEN_EXPIRE_MINUTES <= 120
    assert settings.GLOBAL_ACCESS_TOKEN_EXPIRE_MINUTES <= 120


# ----------------------------------------------------------------------------- admins
@pytest.mark.asyncio
async def test_admin_expired_token_is_renewed_with_the_same_session(super_admin_client, client):
    login = await _admin_login(client, super_admin_client)
    old = _expired_copy(login["access_token"], secret=settings.PLATFORM_JWT_SECRET_KEY, algorithm=settings.PLATFORM_JWT_ALGORITHM)
    assert (await client.get("/api/v1/global/auth/me", headers=_h(old))).status_code == 401

    res = await client.post(REFRESH, headers=_h(old))
    assert res.status_code == 200, res.text
    data = res.json()["data"]
    assert data["principal_type"] == "platform_admin" and data["session_id"] == login["session_id"]
    assert decode_platform_access_token(data["access_token"])["sid"] == login["session_id"]
    assert (await client.get("/api/v1/global/auth/me", headers=_h(data["access_token"]))).status_code == 200
    # The session itself runs about a year from login.
    left = datetime.fromisoformat(data["session_expires_at"]) - datetime.now(timezone.utc)
    assert timedelta(days=364) < left <= timedelta(days=366)


@pytest.mark.asyncio
async def test_admin_cannot_renew_after_signing_out(super_admin_client, client):
    login = await _admin_login(client, super_admin_client)
    assert (await client.post("/api/v1/global/auth/logout", headers=_h(login["access_token"]))).status_code == 200
    assert (await client.post(REFRESH, headers=_h(login["access_token"]))).status_code == 401


@pytest.mark.asyncio
async def test_admin_cannot_renew_after_the_year_is_over(super_admin_client, client):
    login = await _admin_login(client, super_admin_client)
    await _set_session(login["session_id"], expires_at=datetime.now(timezone.utc) - timedelta(seconds=1))
    assert (await client.post(REFRESH, headers=_h(login["access_token"]))).status_code == 401


@pytest.mark.asyncio
async def test_forged_or_garbage_tokens_are_refused(client):
    assert (await client.post(REFRESH)).status_code == 401
    assert (await client.post(REFRESH, headers=_h("not-a-token"))).status_code == 401
    forged = jwt.encode(
        {"sub": "x", "type": "platform_access", "iat": 1, "sid": "y", "iss": settings.PLATFORM_JWT_ISSUER},
        "wrong-secret-wrong-secret-wrong-secret",
        algorithm="HS256",
    )
    assert (await client.post(REFRESH, headers=_h(forged))).status_code == 401


# ----------------------------------------------------------------------------- global users
@pytest.mark.asyncio
async def test_global_user_expired_token_is_renewed(admin_client, client):
    _uid, login = await _user_login(admin_client, client, "renew@example.com")
    old = _expired_copy(login["access_token"], secret=settings.GLOBAL_AUTH_JWT_SECRET_KEY, algorithm=settings.GLOBAL_AUTH_JWT_ALGORITHM)
    res = await client.post(REFRESH, headers=_h(old))
    assert res.status_code == 200, res.text
    data = res.json()["data"]
    assert data["principal_type"] == "global_user"
    assert decode_global_access_token(data["access_token"])["jti"] == login["session_id"]
    assert (await client.get("/api/v1/global/user-auth/me", headers=_h(data["access_token"]))).status_code == 200


@pytest.mark.asyncio
async def test_global_user_cannot_renew_after_logout_or_revoke(admin_client, client):
    uid, a = await _user_login(admin_client, client, "stop@example.com")
    assert (await client.post("/api/v1/global/user-auth/logout", headers=_h(a["access_token"]), json={})).status_code == 200
    assert (await client.post(REFRESH, headers=_h(a["access_token"]))).status_code == 401

    b = (await client.post("/api/v1/global/user-auth/login", json={"email": "stop@example.com", "password": PW})).json()["data"]
    await _set_session(b["session_id"], revoked_at=datetime.now(timezone.utc))
    assert (await client.post(REFRESH, headers=_h(b["access_token"]))).status_code == 401
