"""Tests verifying removal of the unused `user.create` permission."""

from __future__ import annotations

import uuid

import pytest
from httpx import ASGITransport, AsyncClient

from app.auth.dependencies import get_current_user
from app.auth.service import CurrentUser
from app.main import create_application
from app.rbac.repository import DEPRECATED_PERMISSION_CODES
from scripts.seed import BOOTSTRAP_PERMISSIONS


def test_user_create_removed_from_bootstrap_and_deprecated():
    all_codes = {row[0] for row in BOOTSTRAP_PERMISSIONS}
    user_codes = {row[0] for row in BOOTSTRAP_PERMISSIONS if row[1] == "user"}

    assert "user.create" not in all_codes
    assert user_codes == {"user.view", "user.action"}
    assert "user.create" in DEPRECATED_PERMISSION_CODES


@pytest.mark.asyncio
async def test_post_users_still_blocked_centrally_without_user_create_permission():
    app = create_application()
    app.dependency_overrides[get_current_user] = lambda: CurrentUser(
        id=uuid.uuid4(),
        username="admin_tester",
        permissions={"user.view", "user.action"},
    )

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://testserver") as ac:
        res = await ac.post(
            "/api/v1/users",
            json={
                "first_name": "Blocked",
                "display_name": "Blocked User",
                "email": "blocked@example.com",
                "phone": "+919876543210",
                "password": "TempPassword123!",
            },
        )
    assert res.status_code == 403
    assert "ERP_Main" in res.text
