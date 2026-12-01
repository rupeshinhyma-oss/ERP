"""
Wave 3 Regression Tests for Inhyma_ERP Backup Security/Reliability & Test DB Guards.

Covers:
- AUD-025: pg_dump passes password ONLY via PGPASSWORD env (never CLI argv), fails loudly
  when pg_dump is missing or exits non-zero (never writes a fake 'completed' .snapshot stub),
  and trigger_backup returns 503 when backup fails without blocking the event loop.
- Test DB guard: _is_unsafe_hosted_db_url blocks hosted DB providers (Supabase, Neon, RDS, etc.).
"""

from __future__ import annotations

import subprocess
import uuid
from pathlib import Path
from unittest.mock import MagicMock, patch

import pytest
from httpx import ASGITransport, AsyncClient

from app.auth.dependencies import get_current_user
from app.auth.service import CurrentUser
from app.core.backup_service import BackupService
from app.core.config import settings
from app.main import create_application
from tests.conftest import _is_unsafe_hosted_db_url


def test_aud025_backup_passes_password_only_in_env_not_argv(tmp_path: Path, monkeypatch):
    monkeypatch.setattr(
        settings,
        "DATABASE_URL",
        "postgresql+asyncpg://erpuser:SuperSecretPass99@localhost:5432/inhyma_db?sslmode=require",
    )
    svc = BackupService(backup_dir=tmp_path)

    captured_cmd: list[str] = []
    captured_env: dict[str, str] = {}

    def fake_run(cmd, *, env=None, capture_output=True, text=True, timeout=300):
        captured_cmd.extend(cmd)
        captured_env.update(env or {})
        out_idx = cmd.index("-f") + 1
        Path(cmd[out_idx]).write_text("-- real SQL dump\nSELECT 1;\n", encoding="utf-8")
        return subprocess.CompletedProcess(cmd, 0, stdout="", stderr="")

    with patch("app.core.backup_service.shutil.which", return_value="/usr/bin/pg_dump"), patch(
        "app.core.backup_service.subprocess.run", side_effect=fake_run
    ):
        res = svc.create_backup(reason="unit_test")

    assert res["success"] is True
    assert res["filename"].endswith(".sql")
    # Password MUST NOT appear anywhere in argv (ps / /proc cmdline exposure)
    assert all("SuperSecretPass99" not in arg for arg in captured_cmd)
    # Password MUST be passed via PGPASSWORD env var
    assert captured_env.get("PGPASSWORD") == "SuperSecretPass99"
    assert captured_env.get("PGSSLMODE") == "require"


def test_aud025_backup_fails_loudly_without_fake_snapshot(tmp_path: Path, monkeypatch):
    monkeypatch.setattr(
        settings,
        "DATABASE_URL",
        "postgresql+asyncpg://erpuser:secret@localhost:5432/inhyma_db",
    )
    svc = BackupService(backup_dir=tmp_path)

    # 1) Missing pg_dump binary -> raises RuntimeError and writes zero .snapshot files
    with patch("app.core.backup_service.shutil.which", return_value=None):
        with pytest.raises(RuntimeError, match="pg_dump"):
            svc.create_backup(reason="missing_bin")
    assert list(tmp_path.iterdir()) == []

    # 2) pg_dump exits non-zero -> raises RuntimeError and removes any partial .sql file
    def fake_fail(cmd, **kwargs):
        out_idx = cmd.index("-f") + 1
        Path(cmd[out_idx]).write_text("", encoding="utf-8")
        return subprocess.CompletedProcess(cmd, 1, stdout="", stderr="connection refused")

    with patch("app.core.backup_service.shutil.which", return_value="/usr/bin/pg_dump"), patch(
        "app.core.backup_service.subprocess.run", side_effect=fake_fail
    ):
        with pytest.raises(RuntimeError, match="exited with code 1"):
            svc.create_backup(reason="pg_fail")
    assert list(tmp_path.iterdir()) == []


@pytest.mark.asyncio
async def test_aud025_trigger_backup_route_returns_503_on_failure():
    app = create_application()
    admin = CurrentUser(id=uuid.uuid4(), username="admin", is_super_admin=True, permissions={"system.manage"})
    app.dependency_overrides[get_current_user] = lambda: admin

    with patch(
        "app.core.backup_routes.backup_service.create_backup",
        side_effect=RuntimeError("pg_dump unavailable"),
    ):
        async with AsyncClient(transport=ASGITransport(app=app), base_url="http://testserver") as ac:
            res = await ac.post("/api/v1/system/backups")
    assert res.status_code == 503
    assert "pg_dump" in res.text


def test_inhyma_conftest_blocks_all_hosted_db_providers():
    assert _is_unsafe_hosted_db_url("sqlite+aiosqlite:///:memory:") is False
    assert _is_unsafe_hosted_db_url("postgresql+asyncpg://u:p@localhost:5432/testdb") is False
    for hosted in (
        "postgresql+asyncpg://u:p@aws-0-ap-south-1.pooler.supabase.com:6543/postgres",
        "postgresql://u:p@ep-abc.neon.tech/neondb",
        "postgresql://u:p@mydb.rds.amazonaws.com:5432/prod",
        "postgresql://u:p@dpg-123.oregon-postgres.render.com/db",
    ):
        assert _is_unsafe_hosted_db_url(hosted) is True
