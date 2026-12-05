"""
Rule: after a person signs in directly on an ERP, ERP_Main opens their central session server-to-server and hands the
ERP a single-use exchange code.  The browser uses it (bind_only) to receive ERP_Main's session cookie -- without
sending a password to ERP_Main and without being given an ERP_Main dashboard token.  The code works once, only for
that person and that session.
"""
from __future__ import annotations

import uuid
from datetime import datetime, timezone

import pytest
from sqlalchemy import update

import app.database.engine as engine_module
from app.core.config import settings
from app.global_auth import ecosystem_session as es
from app.global_auth.models import GlobalSession

CRED = "inhyma-service-credential-0123456789"
ADMIN_PW = "Test-Password-123!"
EXCHANGE = "/api/v1/global/ecosystem-session/exchange"


@pytest.fixture(autouse=True)
def _wiring(monkeypatch):
    es._ECOSYSTEM_SESSION_STORE.clear()
    monkeypatch.setattr(settings, "ERP_MAIN_TO_INHYMA_SERVICE_CREDENTIAL", CRED)


async def _open_for_admin(super_admin_client, client):
    email = (await super_admin_client.get("/api/v1/global/auth/me")).json()["data"]["email"]
    res = await client.post(
        "/api/v1/internal/sessions/open",
        json={"email": email},
        headers={"Authorization": f"Bearer {CRED}", "X-ERP-Key": "inhyma"},
    )
    assert res.status_code == 200, res.text
    return res.json()["data"]


@pytest.mark.asyncio
async def test_bind_only_sets_the_cookie_and_issues_no_dashboard_token(super_admin_client, client):
    opened = await _open_for_admin(super_admin_client, client)
    client.cookies.clear()
    res = await client.post(
        EXCHANGE,
        json={"session_id": opened["session_id"], "email": opened["email"], "exchange_code": opened["exchange_code"], "bind_only": True},
    )
    assert res.status_code == 200, res.text
    data = res.json()["data"]
    assert data["session"]["session_id"] == opened["session_id"]
    assert "access_token" not in data
    assert res.cookies.get("ihm_eco_sid") or client.cookies.get("ihm_eco_sid")

    # With the cookie, the browser's own session check now works (it was a 401 before).
    check = await client.get(f"/api/v1/global/ecosystem-session/{opened['session_id']}")
    assert check.status_code == 200 and check.json()["data"]["active"] is True


@pytest.mark.asyncio
async def test_bind_only_code_is_single_use_and_bound_to_person_and_session(super_admin_client, client):
    first = await _open_for_admin(super_admin_client, client)
    second = await _open_for_admin(super_admin_client, client)
    body = {"session_id": first["session_id"], "email": first["email"], "exchange_code": first["exchange_code"], "bind_only": True}
    assert (await client.post(EXCHANGE, json=body)).status_code == 200
    assert (await client.post(EXCHANGE, json=body)).status_code == 401, "a code works once"

    wrong_email = {**body, "email": "someone.else@example.com", "exchange_code": second["exchange_code"], "session_id": second["session_id"]}
    assert (await client.post(EXCHANGE, json=wrong_email)).status_code == 401
    other_session = {**body, "exchange_code": second["exchange_code"]}
    assert (await client.post(EXCHANGE, json=other_session)).status_code == 401


@pytest.mark.asyncio
async def test_bind_only_refuses_a_signed_out_session(super_admin_client, client):
    opened = await _open_for_admin(super_admin_client, client)
    es._ECOSYSTEM_SESSION_STORE.clear()
    async with engine_module._sessionmaker() as db:
        await db.execute(
            update(GlobalSession).where(GlobalSession.id == uuid.UUID(opened["session_id"])).values(revoked_at=datetime.now(timezone.utc))
        )
        await db.commit()
    res = await client.post(
        EXCHANGE,
        json={"session_id": opened["session_id"], "email": opened["email"], "exchange_code": opened["exchange_code"], "bind_only": True},
    )
    assert res.status_code == 401


@pytest.mark.asyncio
async def test_an_expired_dashboard_token_does_not_hide_a_valid_session_cookie(super_admin_client, client):
    """The dashboard's 30-minute token runs out while the page sits open: the browser's session cookie still counts."""
    import time

    import jwt

    opened = await _open_for_admin(super_admin_client, client)
    client.cookies.clear()
    assert (await client.post(
        EXCHANGE,
        json={"session_id": opened["session_id"], "email": opened["email"], "exchange_code": opened["exchange_code"], "bind_only": True},
    )).status_code == 200
    expired = jwt.encode(
        {"sub": "x", "type": "platform_access", "iat": int(time.time()) - 3600, "exp": int(time.time()) - 1800,
         "iss": settings.PLATFORM_JWT_ISSUER},
        settings.PLATFORM_JWT_SECRET_KEY,
        algorithm=settings.PLATFORM_JWT_ALGORITHM,
    )
    url = f"/api/v1/global/ecosystem-session/{opened['session_id']}"
    with_cookie = await client.get(url, headers={"Authorization": f"Bearer {expired}"})
    assert with_cookie.status_code == 200 and with_cookie.json()["data"]["active"] is True

    client.cookies.clear()
    without_cookie = await client.get(url, headers={"Authorization": f"Bearer {expired}"})
    assert without_cookie.status_code == 401
    assert "expired" in without_cookie.text.lower()
