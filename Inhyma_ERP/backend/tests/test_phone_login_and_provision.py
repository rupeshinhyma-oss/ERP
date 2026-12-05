"""Tests for normalized phone login and internal central user provisioning phone sync."""

from __future__ import annotations

import uuid
from datetime import datetime, timezone

import pytest
from sqlalchemy import select

from app.auth import routes as auth_routes
from app.auth.security import hash_password
from app.federation import erp_main_client
from app.users.models import User, UserStatus
from tests.test_internal_users_foreign_keys import AUTH, CRED, client, db  # noqa: F401

pytestmark = pytest.mark.asyncio
PW = "Str0ng!Passw0rd"


async def _central_down(_email):
    return None


@pytest.fixture(autouse=True)
def _no_real_central(monkeypatch: pytest.MonkeyPatch):
    monkeypatch.setattr(auth_routes, "open_central_session", _central_down)
    monkeypatch.setattr(erp_main_client, "_central_configured", lambda: False)


async def _seed_user(db, *, email: str, phone: str | None) -> User:
    user = User(
        id=uuid.uuid4(),
        first_name="Phone",
        last_name="Tester",
        display_name="Phone Tester",
        username=email.split("@")[0],
        email=email,
        phone=phone,
        has_login=True,
        password_hash=hash_password(PW),
        status=UserStatus.ACTIVE,
        is_active=True,
        must_change_password=False,
        failed_login_count=0,
        created_at=datetime.now(timezone.utc),
    )
    db.add(user)
    await db.commit()
    return user


async def test_login_accepts_exact_and_digit_normalized_phone(client, db):
    await _seed_user(db, email="phonetest@example.com", phone="+91 9876543210")

    r_exact = await client.post("/api/v1/auth/login", json={"identifier": "+91 9876543210", "password": PW})
    assert r_exact.status_code == 200, r_exact.text
    assert r_exact.json()["data"]["user"]["email"] == "phonetest@example.com"

    r_nospace = await client.post("/api/v1/auth/login", json={"identifier": "+919876543210", "password": PW})
    assert r_nospace.status_code == 200, r_nospace.text

    r_local10 = await client.post("/api/v1/auth/login", json={"identifier": "9876543210", "password": PW})
    assert r_local10.status_code == 200, r_local10.text


async def test_internal_provision_creates_and_updates_phone(client, db, monkeypatch: pytest.MonkeyPatch):
    monkeypatch.setenv("ERP_MAIN_SERVICE_CREDENTIAL", CRED)
    from app.core.config import settings

    monkeypatch.setattr(settings, "ERP_MAIN_SERVICE_CREDENTIAL", CRED)

    # 1. Create new user with phone from ERP_Main grant
    r1 = await client.post(
        "/api/v1/internal/users/provision",
        headers=AUTH,
        json={
            "email": "synced@example.com",
            "display_name": "Synced User",
            "phone": "+91 9988776655",
            "password": PW,
        },
    )
    assert r1.status_code == 201, r1.text
    assert r1.json()["data"]["phone"] == "+91 9988776655"

    # 2. Re-provision / sync updated phone for existing user
    r2 = await client.post(
        "/api/v1/internal/users/provision",
        headers=AUTH,
        json={
            "email": "synced@example.com",
            "display_name": "Synced User",
            "phone": "+91 9988776600",
        },
    )
    assert r2.status_code == 201, r2.text
    assert r2.json()["data"]["created"] is False
    assert r2.json()["data"]["phone"] == "+91 9988776600"

    saved = await db.scalar(select(User).where(User.email == "synced@example.com"))
    assert saved is not None and saved.phone == "+91 9988776600"

    # 3. User can now authenticate with synced phone
    r_login = await client.post("/api/v1/auth/login", json={"identifier": "9988776600", "password": PW})
    assert r_login.status_code == 200, r_login.text
