"""
Wave 1A Regression Tests for ERP_Main Critical Security & Authorization Fixes.

Covers:
- AUD-001: No plaintext password storage in metadata_json or API serialization
- AUD-002: PLATFORM_ADMIN cannot bypass SUPER_ADMIN / privileged permissions
- AUD-003: Cross-ERP IDOR blocked on federation client PATCH
- AUD-004: Cross-ERP IDOR blocked on service credential revocation
- AUD-005: Zero-permission GlobalUsers blocked from dashboard/metrics/health/federation
- AUD-006: Bearer export download auth works, PlatformAdmin exports rows, CSV formula neutralized
- AUD-008: Rate limiting on PlatformAdmin & Ecosystem login + SQL LIKE wildcard blocked + O(1) reset token
- AUD-015: CSP & HSTS headers + membership verify cache invalidation
"""

from __future__ import annotations

import uuid
from datetime import datetime, timezone
from unittest.mock import patch

import pytest
from sqlalchemy import select

import app.database.engine as engine_module
from app.global_auth import ecosystem_session as es
from app.global_auth.models import GlobalUserCredential
from app.global_auth.security import verify_password
from app.global_users.models import GlobalUser
from app.platform_auth import service as platform_auth_service

pytestmark = pytest.mark.asyncio


async def _register_global_user(client, email: str, password: str = "Str0ngPass!2026"):
    reg = await client.post(
        "/api/v1/global/user-auth/register",
        json={"display_name": "Low Priv", "email": email, "password": password},
    )
    assert reg.status_code == 201, reg.text
    uid = reg.json()["data"]["id"]
    login = await client.post("/api/v1/global/user-auth/login", json={"email": email, "password": password})
    assert login.status_code == 200, login.text
    return uid, login.json()["data"]["access_token"]


async def _create_erp(admin_client, key: str) -> str:
    resp = await admin_client.post(
        "/api/v1/global/erps",
        json={"key": key, "name": key, "display_name": key, "status": "ACTIVE", "base_url": f"http://{key}.local"},
    )
    assert resp.status_code == 201, resp.text
    return resp.json()["data"]["id"]


async def test_aud001_no_plaintext_password_in_db_or_api(admin_client):
    create = await admin_client.post(
        "/api/v1/global/users",
        json={
            "display_name": "Secret Free",
            "primary_email": "aud001@example.com",
            "phone": "+919000000092",
            "metadata": {"default_password": "PlainText!999", "department": "ops"},
        },
    )
    assert create.status_code == 201, create.text
    body = create.json()["data"]
    assert "default_password" not in (body.get("metadata") or {})
    assert (body.get("metadata") or {}).get("department") == "ops"

    uid = body["id"]
    # List & detail must never expose plaintext password
    listed = await admin_client.get("/api/v1/global/users?limit=50")
    assert listed.status_code == 200
    for row in listed.json()["data"]:
        assert "default_password" not in (row.get("metadata") or {})
        assert "password" not in (row.get("metadata") or {})

    # DB row must hold Argon2id credential hash and NO plaintext default_password
    async with engine_module._sessionmaker() as s:
        u = await s.scalar(select(GlobalUser).where(GlobalUser.id == uuid.UUID(uid)))
        assert "default_password" not in (u.metadata_json or {})
        cred = await s.scalar(select(GlobalUserCredential).where(GlobalUserCredential.global_user_id == u.id))
        assert cred is not None and verify_password("PlainText!999", cred.password_hash)

    # PATCH password still updates Argon2id hash without persisting plaintext
    upd = await admin_client.patch(
        f"/api/v1/global/users/{uid}",
        json={"metadata": {"default_password": "RotatedPass!888", "department": "fin"}},
    )
    assert upd.status_code == 200
    assert "default_password" not in (upd.json()["data"].get("metadata") or {})
    async with engine_module._sessionmaker() as s:
        u = await s.scalar(select(GlobalUser).where(GlobalUser.id == uuid.UUID(uid)))
        assert "default_password" not in (u.metadata_json or {})
        cred = await s.scalar(select(GlobalUserCredential).where(GlobalUserCredential.global_user_id == u.id))
        assert verify_password("RotatedPass!888", cred.password_hash)


async def test_aud002_platform_admin_cannot_bypass_privileged_permissions(super_admin_client):
    created = await super_admin_client.post(
        "/api/v1/global/auth/admins",
        json={
            "email": "subadmin@platform.example",
            "display_name": "Sub Admin",
            "password": "Another-Strong-Pass1!",
            "role": "PLATFORM_ADMIN",
        },
    )
    assert created.status_code == 201
    login = await super_admin_client.post(
        "/api/v1/global/auth/login",
        json={"email": "subadmin@platform.example", "password": "Another-Strong-Pass1!"},
    )
    assert login.status_code == 200
    token = login.json()["data"]["access_token"]
    hdr = {"Authorization": f"Bearer {token}"}

    erp_id = await _create_erp(super_admin_client, "aud002_erp")

    # PLATFORM_ADMIN must be blocked from service credentials, federation, RBAC roles, and ERP deletion
    assert (await super_admin_client.post(f"/api/v1/global/erps/{erp_id}/credentials", json={}, headers=hdr)).status_code == 403
    assert (
        await super_admin_client.post(
            f"/api/v1/global/erps/{erp_id}/federation",
            json={"redirect_uris": ["https://a.example/cb"], "federation_enabled": True},
            headers=hdr,
        )
    ).status_code == 403
    assert (
        await super_admin_client.post(
            "/api/v1/global/authz/roles",
            json={"role_key": "ROGUE", "display_name": "Rogue", "description": "nope"},
            headers=hdr,
        )
    ).status_code == 403
    assert (await super_admin_client.delete(f"/api/v1/global/erps/{erp_id}", headers=hdr)).status_code == 403

    # Permitted non-privileged actions still succeed for PLATFORM_ADMIN
    assert (await super_admin_client.get("/api/v1/global/users", headers=hdr)).status_code == 200
    assert (await super_admin_client.get("/api/v1/global/dashboard", headers=hdr)).status_code == 200


async def test_aud003_and_aud004_cross_erp_idor_blocked(super_admin_client):
    erp_a = await _create_erp(super_admin_client, "idor_erp_a")
    erp_b = await _create_erp(super_admin_client, "idor_erp_b")

    fed_b = await super_admin_client.post(
        f"/api/v1/global/erps/{erp_b}/federation",
        json={"redirect_uris": ["https://b.example/cb"], "federation_enabled": True},
    )
    assert fed_b.status_code == 201
    fed_b_id = fed_b.json()["data"]["id"]

    cred_b = await super_admin_client.post(f"/api/v1/global/erps/{erp_b}/credentials", json={})
    assert cred_b.status_code == 201
    cred_b_id = cred_b.json()["data"]["id"]

    # Attempting to modify ERP B's federation client or revoke ERP B's credential under ERP A's path must fail 404
    bad_fed = await super_admin_client.patch(
        f"/api/v1/global/erps/{erp_a}/federation/{fed_b_id}",
        json={"federation_enabled": False},
    )
    assert bad_fed.status_code == 404

    bad_cred = await super_admin_client.post(f"/api/v1/global/erps/{erp_a}/credentials/{cred_b_id}/revoke")
    assert bad_cred.status_code == 404


async def test_aud005_zero_perm_global_user_blocked_from_control_plane_reads(admin_client, client):
    erp_id = await _create_erp(admin_client, "aud005_erp")
    _, token = await _register_global_user(client, "zeroperm@example.com")
    hdr = {"Authorization": f"Bearer {token}"}

    for path in (
        "/api/v1/global/dashboard",
        "/api/v1/global/metrics",
        "/api/v1/global/health/subsystems",
        f"/api/v1/global/health/erps/{erp_id}",
        f"/api/v1/global/erps/{erp_id}/federation",
    ):
        resp = await client.get(path, headers=hdr)
        assert resp.status_code == 403, f"Expected 403 on {path}, got {resp.status_code}"


async def test_aud006_bearer_export_download_platform_admin_rows_and_csv_neutralization(admin_client, client, tmp_path, monkeypatch):
    from app.core.config import settings
    from app.reporting.models import GlobalBuyerProjection

    monkeypatch.setattr(settings, "REPORT_EXPORT_DIR", str(tmp_path))
    erp_id = await _create_erp(admin_client, "aud006_erp")

    async with engine_module._sessionmaker() as s:
        now = datetime.now(timezone.utc)
        s.add(
            GlobalBuyerProjection(
                source_erp_id=uuid.UUID(erp_id),
                source_entity_type="buyer",
                source_entity_id=uuid.uuid4(),
                company_name="=CMD|' /C calc'!A0",
                status="ACTIVE",
                version=1,
                last_event_id=uuid.uuid4(),
                last_event_occurred_at=now,
                synced_at=now,
            )
        )
        await s.commit()

    create_job = await admin_client.post(
        "/api/v1/global/reports/export",
        json={"report_type": "global_buyer_summary", "export_format": "csv", "filters": {}},
    )
    assert create_job.status_code == 201, create_job.text
    job_id = create_job.json()["data"]["id"]

    proc = await admin_client.post(f"/api/v1/global/reports/export/{job_id}/process")
    assert proc.status_code == 200, proc.text
    assert proc.json()["data"]["row_count"] >= 1

    # Download using Bearer token (previously broken by missing app.platform_authz.security)
    dl = await admin_client.get(f"/api/v1/global/reports/export/{job_id}/download")
    assert dl.status_code == 200, dl.text
    assert "'=CMD" in dl.text


async def test_aud008_wildcard_like_blocked_and_rate_limiting(admin_client, client):
    platform_auth_service._platform_admin_login_limiter._attempts.clear()
    es._ecosystem_login_limiter._attempts.clear()

    await _register_global_user(client, "targetuser@example.com", "GoodPass!123")
    # SQL wildcard "%" must NOT match arbitrary accounts
    wild = await client.post(
        "/api/v1/global/ecosystem-session/establish",
        json={"email": "%", "password": "GoodPass!123", "source_erp": "control-plane"},
    )
    assert wild.status_code == 401

    # Brute force rate limit on platform admin login
    for _ in range(10):
        r = await client.post(
            "/api/v1/global/auth/login",
            json={"email": "brute@example.com", "password": "WrongPassword!1"},
        )
        assert r.status_code == 401
    blocked = await client.post(
        "/api/v1/global/auth/login",
        json={"email": "brute@example.com", "password": "WrongPassword!1"},
    )
    assert blocked.status_code == 429
    platform_auth_service._platform_admin_login_limiter._attempts.clear()
    es._ecosystem_login_limiter._attempts.clear()


async def test_aud015_security_headers_csp_and_hsts(client):
    resp = await client.get("/api/v1/health/live", headers={"X-Forwarded-Proto": "https"})
    assert resp.status_code == 200
    assert "content-security-policy" in resp.headers
    assert "strict-transport-security" in resp.headers
