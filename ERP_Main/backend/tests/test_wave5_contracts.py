"""
Wave 5 Regression Tests for ERP_Main Contracts (AUD-009 & AUD-012).
"""

from __future__ import annotations

import pytest


@pytest.mark.asyncio
async def test_aud009_runtime_settings_endpoint_is_auth_gated_and_non_secret(client, super_admin_client):
    r_unauth = await client.get("/api/v1/global/settings")
    assert r_unauth.status_code in (401, 403)

    r_ok = await super_admin_client.get("/api/v1/global/settings")
    assert r_ok.status_code == 200, r_ok.text
    data = r_ok.json()["data"]
    assert data["read_only"] is True
    assert "app_name" in data
    assert "environment" in data
    assert "platform_access_token_expire_minutes" in data
    assert "cors_allowed_origins" in data
    # Never expose secrets
    serialized = str(data).lower()
    assert "secret" not in serialized
    assert "password" not in serialized
    assert "database_url" not in serialized


@pytest.mark.asyncio
async def test_aud012_report_catalog_aligns_supplier_product_and_inquiry_reports(super_admin_client):
    r_cat = await super_admin_client.get("/api/v1/global/reports/definitions")
    assert r_cat.status_code == 200, r_cat.text
    catalog = {item["report_key"]: item for item in r_cat.json()["data"]}

    assert catalog["global_supplier_summary"]["is_available"] is True
    assert catalog["global_supplier_summary"]["status"] == "AVAILABLE"
    assert catalog["global_product_catalog"]["is_available"] is True
    assert catalog["global_product_catalog"]["status"] == "AVAILABLE"
    assert catalog["global_inquiry_pipeline"]["is_available"] is True

    # Both canonical key and legacy alias execute cleanly
    for key in ("global_supplier_summary", "global_product_catalog", "global_product_summary", "global_inquiry_pipeline"):
        r_prev = await super_admin_client.get(f"/api/v1/global/reports/{key}/preview")
        assert r_prev.status_code == 200, f"{key}: {r_prev.text}"
