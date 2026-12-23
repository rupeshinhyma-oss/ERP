"""Regression tests for Global Audit Log listing without artificial row caps."""

from __future__ import annotations

import pytest

from app.database.session import get_db_session
from app.global_audit.models import AuditActorType, AuditEventType, GlobalAuditLog


@pytest.mark.asyncio
async def test_list_audit_entries_returns_all_rows_by_default(super_admin_client):
    """GET /api/v1/global/audit returns all DB audit rows when no limit query parameter is passed."""
    gen = get_db_session()
    db = await anext(gen)
    db.add_all(
        [
            GlobalAuditLog(
                event_type=AuditEventType.GLOBAL_LOGIN_SUCCESS,
                actor_type=AuditActorType.SYSTEM,
                actor_label=f"user-{idx}@example.com",
                target_type="global_session",
            )
            for idx in range(250)
        ]
    )
    try:
        await anext(gen)
    except StopAsyncIteration:
        pass

    resp = await super_admin_client.get("/api/v1/global/audit")
    assert resp.status_code == 200
    data = resp.json()["data"]
    assert len(data) == 200  # AUD-013 bounded default page size

    larger_resp = await super_admin_client.get("/api/v1/global/audit", params={"limit": 300})
    assert larger_resp.status_code == 200
    assert len(larger_resp.json()["data"]) >= 252  # 250 seeded + bootstrap admin creation + login

    limited_resp = await super_admin_client.get("/api/v1/global/audit", params={"limit": 10})
    assert limited_resp.status_code == 200
    assert len(limited_resp.json()["data"]) == 10

    unbounded_resp = await super_admin_client.get("/api/v1/global/audit", params={"limit": 5000})
    assert unbounded_resp.status_code == 422

    # Pagination metadata & offset traversal allow reading beyond the 200-row page cap
    meta = resp.json()["meta"]["pagination"]
    assert meta["total_records"] >= 252
    assert meta["page_size"] == 200
    assert meta["current_page"] == 1
    assert meta["has_next"] is True
    assert meta["has_previous"] is False

    page2_resp = await super_admin_client.get("/api/v1/global/audit", params={"limit": 200, "offset": 200})
    assert page2_resp.status_code == 200
    page2_data = page2_resp.json()["data"]
    page2_meta = page2_resp.json()["meta"]["pagination"]
    assert len(page2_data) == meta["total_records"] - 200
    assert page2_meta["current_page"] == 2
    assert page2_meta["has_previous"] is True
    assert page2_meta["has_next"] is False
    # No overlap between page 1 and page 2
    assert {e["id"] for e in data}.isdisjoint({e["id"] for e in page2_data})


@pytest.mark.asyncio
async def test_list_audit_entries_supports_search_and_category_filters(super_admin_client):
    """Server-side category and search filtering paginate cleanly over the entire audit log."""
    gen = get_db_session()
    db = await anext(gen)
    db.add_all(
        [
            GlobalAuditLog(
                event_type=AuditEventType.SECURITY_REPLAY_ATTEMPT,
                actor_type=AuditActorType.SYSTEM,
                actor_label="special-attacker@example.com",
                target_type="federation_request",
            ),
            GlobalAuditLog(
                event_type=AuditEventType.GLOBAL_LOGIN_SUCCESS,
                actor_type=AuditActorType.SYSTEM,
                actor_label="normal-user@example.com",
                target_type="global_session",
            ),
        ]
    )
    try:
        await anext(gen)
    except StopAsyncIteration:
        pass

    sec_resp = await super_admin_client.get("/api/v1/global/audit", params={"category": "SECURITY"})
    assert sec_resp.status_code == 200
    sec_body = sec_resp.json()
    assert sec_body["meta"]["pagination"]["total_records"] >= 1
    assert all(row["event_type"].startswith("SECURITY_") for row in sec_body["data"])

    search_resp = await super_admin_client.get("/api/v1/global/audit", params={"search": "special-attacker"})
    assert search_resp.status_code == 200
    search_body = search_resp.json()
    assert search_body["meta"]["pagination"]["total_records"] == 1
    assert search_body["data"][0]["actor_label"] == "special-attacker@example.com"

