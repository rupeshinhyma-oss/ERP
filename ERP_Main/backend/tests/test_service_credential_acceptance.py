"""
Rule: ERP_Main accepts every credential configured for an ERP (its own and its _PREVIOUS one during a rotation), and
the shared FEDERATION_SERVICE_CREDENTIAL only when that ERP has none of its own.  A refusal says why.
"""
from __future__ import annotations

import pytest

from app.core.config import settings

OWN = "yinglima-own-credential-0123456789"
PREVIOUS = "yinglima-previous-credential-0123456789"
SHARED = "shared-federation-credential-0123456789"


@pytest.fixture(autouse=True)
def _creds(monkeypatch):
    monkeypatch.setattr(settings, "ERP_MAIN_TO_YINGLIMA_SERVICE_CREDENTIAL", OWN)
    monkeypatch.setattr(settings, "ERP_MAIN_TO_YINGLIMA_SERVICE_CREDENTIAL_PREVIOUS", PREVIOUS)
    monkeypatch.setattr(settings, "ERP_MAIN_TO_INHYMA_SERVICE_CREDENTIAL", "")
    monkeypatch.setattr(settings, "ERP_MAIN_TO_INHYMA_SERVICE_CREDENTIAL_PREVIOUS", None)
    monkeypatch.setattr(settings, "FEDERATION_SERVICE_CREDENTIAL", SHARED)


async def _check(client, cred, key="yinglima"):
    return await client.get(
        "/api/v1/global/ecosystem-session/00000000-0000-0000-0000-000000000000",
        headers={"Authorization": f"Bearer {cred}", "X-ERP-Key": key},
    )


def test_accepted_list_per_erp():
    assert settings.get_accepted_service_credentials_for_erp("yinglima") == [OWN, PREVIOUS]
    assert settings.get_accepted_service_credentials_for_erp("erp-02") == [OWN, PREVIOUS]
    # Inhyma has no credential of its own here, so the shared one is its fallback.
    assert settings.get_accepted_service_credentials_for_erp("inhyma") == [SHARED]
    assert settings.get_accepted_service_credentials_for_erp("unknown-erp") == [SHARED]


def test_placeholders_are_never_accepted(monkeypatch):
    monkeypatch.setattr(settings, "ERP_MAIN_TO_YINGLIMA_SERVICE_CREDENTIAL", "CHANGE-ME-later")
    monkeypatch.setattr(settings, "ERP_MAIN_TO_YINGLIMA_SERVICE_CREDENTIAL_PREVIOUS", None)
    monkeypatch.setattr(settings, "FEDERATION_SERVICE_CREDENTIAL", "CHANGE-ME-IN-PRODUCTION")
    assert settings.get_accepted_service_credentials_for_erp("yinglima") == []


@pytest.mark.asyncio
async def test_own_and_previous_credentials_both_work(client):
    assert (await _check(client, OWN)).status_code == 200
    assert (await _check(client, PREVIOUS)).status_code == 200


@pytest.mark.asyncio
async def test_shared_credential_cannot_act_as_an_erp_that_has_its_own(client):
    res = await _check(client, SHARED, "yinglima")
    assert res.status_code == 401
    assert "does not match any credential" in res.text
    # ...but it still works for an ERP with no credential of its own (backward compatibility).
    assert (await _check(client, SHARED, "inhyma")).status_code == 200


@pytest.mark.asyncio
async def test_refusal_says_why(client, monkeypatch):
    assert "does not match any credential" in (await _check(client, "wrong-value")).text
    monkeypatch.setattr(settings, "FEDERATION_SERVICE_CREDENTIAL", "")
    assert "no credential configured" in (await _check(client, "x", "inhyma")).text
