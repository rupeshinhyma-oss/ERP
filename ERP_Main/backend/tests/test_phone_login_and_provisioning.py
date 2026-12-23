"""Tests for compulsory Global User phone number, phone+password login in ERP_Main, and ERP provisioning phone sync."""

from __future__ import annotations

import pytest
from httpx import Response

from app.identity_linking.adapters.registry import get_adapter_registry


@pytest.mark.asyncio
async def test_global_user_requires_compulsory_phone_and_rejects_duplicates(admin_client):
    missing = await admin_client.post(
        "/api/v1/global/users",
        json={"display_name": "No Phone User", "primary_email": "nophone@example.com"},
    )
    assert missing.status_code == 422

    blank = await admin_client.post(
        "/api/v1/global/users",
        json={"display_name": "Blank Phone", "primary_email": "blankphone@example.com", "phone": "   "},
    )
    assert blank.status_code == 422

    first = await admin_client.post(
        "/api/v1/global/users",
        json={"display_name": "Phone One", "primary_email": "p1@example.com", "phone": "+91 9876543210"},
    )
    assert first.status_code == 201, first.text
    assert first.json()["data"]["phone"] == "+91 9876543210"

    dup = await admin_client.post(
        "/api/v1/global/users",
        json={"display_name": "Phone Two", "primary_email": "p2@example.com", "phone": "+919876543210"},
    )
    assert dup.status_code == 409


@pytest.mark.asyncio
async def test_global_user_search_and_phone_password_login(admin_client, client):
    created = await admin_client.post(
        "/api/v1/global/users",
        json={"display_name": "Phone Login User", "primary_email": "plogin@example.com", "phone": "+91 9811122233"},
    )
    assert created.status_code == 201
    uid = created.json()["data"]["id"]
    await admin_client.patch(f"/api/v1/global/users/{uid}", json={"metadata": {"password": "Str0ng!Passw0rd"}})

    # Search by phone fragment
    searched = await admin_client.get("/api/v1/global/users?search=9811122233")
    assert searched.status_code == 200
    assert any(u["id"] == uid for u in searched.json()["data"])

    # Login via /global/user-auth/login using exact, no-space, and 10-digit local formats
    for ident in ("+91 9811122233", "+919811122233", "9811122233"):
        resp = await client.post("/api/v1/global/user-auth/login", json={"identifier": ident, "password": "Str0ng!Passw0rd"})
        assert resp.status_code == 200, resp.text
        token = resp.json()["data"]["access_token"]
        me = await client.get("/api/v1/global/user-auth/me", headers={"Authorization": f"Bearer {token}"})
        assert me.status_code == 200
        assert me.json()["data"]["primary_email"] == "plogin@example.com"
        assert me.json()["data"]["phone"] == "+91 9811122233"

    # Login via /global/ecosystem-session/establish using phone number
    eco = await client.post(
        "/api/v1/global/ecosystem-session/establish",
        json={"email": "9811122233", "password": "Str0ng!Passw0rd", "source_erp": "inhyma"},
    )
    assert eco.status_code == 200, eco.text
    assert eco.json()["data"]["email"] == "plogin@example.com"


@pytest.mark.asyncio
async def test_platform_admin_login_by_phone(super_admin_client, client):
    created = await super_admin_client.post(
        "/api/v1/global/auth/admins",
        json={
            "email": "phone-admin@platform.example",
            "display_name": "Phone Admin",
            "phone": "+91 9822233344",
            "password": "Another-Strong-Pass1!",
            "role": "PLATFORM_ADMIN",
        },
    )
    assert created.status_code == 201, created.text
    assert created.json()["data"]["phone"] == "+91 9822233344"

    login_resp = await client.post(
        "/api/v1/global/auth/login",
        json={"identifier": "9822233344", "password": "Another-Strong-Pass1!"},
    )
    assert login_resp.status_code == 200, login_resp.text
    token = login_resp.json()["data"]["access_token"]
    me = await client.get("/api/v1/global/auth/me", headers={"Authorization": f"Bearer {token}"})
    assert me.status_code == 200
    assert me.json()["data"]["email"] == "phone-admin@platform.example"
    assert me.json()["data"]["phone"] == "+91 9822233344"

    eco = await client.post(
        "/api/v1/global/ecosystem-session/establish",
        json={"email": "+919822233344", "password": "Another-Strong-Pass1!", "source_erp": "control-plane"},
    )
    assert eco.status_code == 200, eco.text
    assert eco.json()["data"]["email"] == "phone-admin@platform.example"
    assert eco.json()["data"]["user_type"] == "platform_admin"


@pytest.mark.asyncio
async def test_granting_erp_access_and_updating_phone_passes_phone_over_http_adapter(admin_client, monkeypatch):
    erp_resp = await admin_client.post(
        "/api/v1/global/erps",
        json={
            "key": "inhyma",
            "name": "Inhyma ERP",
            "display_name": "Inhyma ERP",
            "base_url": "http://127.0.0.1:8002",
            "status": "ACTIVE",
        },
    )
    assert erp_resp.status_code == 201
    erp_id = erp_resp.json()["data"]["id"]

    user_resp = await admin_client.post(
        "/api/v1/global/users",
        json={
            "display_name": "ERP Phone User",
            "primary_email": "erpphone@example.com",
            "phone": "+91 9833344455",
        },
    )
    assert user_resp.status_code == 201
    uid = user_resp.json()["data"]["id"]

    sent_payloads: list[tuple[str, dict]] = []

    import httpx

    orig_post = httpx.AsyncClient.post

    async def fake_post(self, url, json=None, headers=None, **kwargs):
        url_str = str(url)
        if "127.0.0.1:8002" not in url_str:
            return await orig_post(self, url, json=json, headers=headers, **kwargs)
        sent_payloads.append((url_str, dict(json or {})))
        if url_str.endswith("/check"):
            return Response(200, json={"data": {"exists": False}})
        if url_str.endswith("/provision"):
            return Response(201, json={"data": {"local_user_id": "loc-phone-1", "created": True}})
        return Response(200, json={"data": {}})

    monkeypatch.setattr(httpx.AsyncClient, "post", fake_post)
    monkeypatch.setenv("INHYMA_API_URL", "http://127.0.0.1:8002")
    monkeypatch.setenv("ERP_MAIN_TO_INHYMA_SERVICE_CREDENTIAL", "test-service-secret-1234")
    from app.core.config import settings

    monkeypatch.setattr(settings, "INHYMA_API_URL", "http://127.0.0.1:8002")
    monkeypatch.setattr(settings, "ERP_MAIN_TO_INHYMA_SERVICE_CREDENTIAL", "test-service-secret-1234")

    # Reset any non-HTTP test registry override
    _ = get_adapter_registry()

    prov = await admin_client.post(f"/api/v1/global/users/{uid}/provision", json={"erp_instance_id": erp_id})
    assert prov.status_code == 201, prov.text

    provision_calls = [body for url, body in sent_payloads if url.endswith("/internal/users/provision")]
    assert len(provision_calls) == 1
    assert provision_calls[0]["email"] == "erpphone@example.com"
    assert provision_calls[0]["phone"] == "+91 9833344455"

    # Updating GlobalUser phone also pushes updated phone to provisioned active ERPs
    patch_resp = await admin_client.patch(
        f"/api/v1/global/users/{uid}",
        json={"phone": "+91 9844455566"},
    )
    assert patch_resp.status_code == 200
    assert patch_resp.json()["data"]["phone"] == "+91 9844455566"

    provision_calls = [body for url, body in sent_payloads if url.endswith("/internal/users/provision")]
    assert len(provision_calls) == 2
    assert provision_calls[1]["phone"] == "+91 9844455566"
