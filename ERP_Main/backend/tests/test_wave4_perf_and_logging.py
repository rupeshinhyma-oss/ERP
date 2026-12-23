"""
Wave 4 Regression Tests for ERP_Main Performance & Log-Storm Prevention.

Covers:
- AUD-013: /global/audit enforces limit <= 500; DashboardService.get_dashboard uses SQL COUNT(*) instead of loading 100k rows
- AUD-015: get_db_session suppresses logger.exception on HTTPException / AppException / RequestValidationError
"""

from __future__ import annotations

from unittest.mock import MagicMock, patch

import pytest
from fastapi import HTTPException
from fastapi.exceptions import RequestValidationError

from app.core.exceptions import NotFoundException
from app.database.session import get_db_session
from app.reporting.service import DashboardService


@pytest.mark.asyncio
async def test_aud013_global_audit_limit_enforced_and_dashboard_uses_sql_count(super_admin_client):
    r_bad = await super_admin_client.get("/api/v1/global/audit", params={"limit": 5000})
    assert r_bad.status_code == 422

    r_ok = await super_admin_client.get("/api/v1/global/audit", params={"limit": 50})
    assert r_ok.status_code == 200

    # Dashboard uses SQL COUNT(*): list_all(100_000) / list_recent(10_000) / list_unreplayed(10_000) must NOT be called
    with (
        patch("app.global_users.repository.GlobalUserRepository.list_all", side_effect=AssertionError("should use SQL COUNT")),
        patch("app.integration.repository.IntegrationInboxRepository.list_recent", side_effect=AssertionError("should use SQL COUNT")),
        patch("app.integration.repository.IntegrationDeadLetterRepository.list_unreplayed", side_effect=AssertionError("should use SQL COUNT")),
    ):
        r_dash = await super_admin_client.get("/api/v1/global/dashboard")
        assert r_dash.status_code == 200, r_dash.text
        data = r_dash.json()["data"]
        assert isinstance(data["global_users"], int)
        assert isinstance(data["events_received_total"], int)
        assert isinstance(data["events_dead_lettered_total"], int)


@pytest.mark.asyncio
async def test_aud015_db_session_skips_exception_traceback_for_expected_http_errors(test_app):
    with patch("app.database.session.logger.exception") as mock_log_exc:
        for exc in (
            HTTPException(status_code=401, detail="Unauthorized"),
            NotFoundException("missing"),
            RequestValidationError([]),
        ):
            gen = get_db_session()
            await anext(gen)
            with pytest.raises(type(exc)):
                await gen.athrow(exc)
        assert mock_log_exc.call_count == 0

        # Unexpected RuntimeError SHOULD still log traceback
        gen = get_db_session()
        await anext(gen)
        with pytest.raises(RuntimeError):
            await gen.athrow(RuntimeError("unexpected crash"))
        assert mock_log_exc.call_count == 1
