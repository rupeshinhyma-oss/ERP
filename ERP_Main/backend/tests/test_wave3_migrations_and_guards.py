"""
Wave 3 Regression Tests for ERP_Main Migrations & Test DB Safety Guards.

Covers:
- AUD-007: Alembic migration 0014 creates identity_conflicts idempotently and scrubs legacy plaintext
  password keys from global_users.metadata_json without deleting non-secret metadata
- Test DB guard blocks hosted/non-local database URLs
"""

from __future__ import annotations

import importlib.util
from pathlib import Path
import uuid

import pytest
import sqlalchemy as sa
from alembic.migration import MigrationContext
from alembic.operations import Operations

from tests.conftest import assert_safe_test_database_url

MIGRATION_0014 = (
    Path(__file__).resolve().parents[1]
    / "alembic"
    / "versions"
    / "0014_create_identity_conflicts_and_scrub_passwords.py"
)


def _load_0014():
    spec = importlib.util.spec_from_file_location("m0014", MIGRATION_0014)
    mod = importlib.util.module_from_spec(spec)
    assert spec and spec.loader
    spec.loader.exec_module(mod)
    return mod


def test_aud007_migration_0014_creates_identity_conflicts_and_scrubs_passwords():
    mod = _load_0014()
    assert mod.revision == "0014"
    assert mod.down_revision == "0013"

    engine = sa.create_engine("sqlite:///:memory:")
    with engine.begin() as conn:
        # Minimal prerequisite tables
        conn.execute(sa.text("CREATE TABLE erp_instances (id VARCHAR(36) PRIMARY KEY)"))
        conn.execute(sa.text("CREATE TABLE platform_admins (id VARCHAR(36) PRIMARY KEY)"))
        conn.execute(sa.text("CREATE TABLE global_users (id VARCHAR(36) PRIMARY KEY, metadata_json JSON)"))
        uid = str(uuid.uuid4())
        conn.execute(
            sa.text("INSERT INTO global_users (id, metadata_json) VALUES (:id, :meta)"),
            {
                "id": uid,
                "meta": '{"default_password": "LeakMe!123", "password": "Leak2", "department": "Finance"}',
            },
        )

        # First upgrade creates identity_conflicts and scrubs passwords
        with Operations.context(MigrationContext.configure(conn)):
            mod.upgrade()

        inspector = sa.inspect(conn)
        assert "identity_conflicts" in inspector.get_table_names()
        cols = {c["name"] for c in inspector.get_columns("identity_conflicts")}
        assert {"id", "erp_instance_id", "local_user_id", "normalized_email", "status", "conflict_type", "candidate_global_user_ids"} <= cols

        # Second upgrade is idempotent (no table-already-exists crash)
        with Operations.context(MigrationContext.configure(conn)):
            mod.upgrade()

        meta_raw = conn.execute(
            sa.text("SELECT metadata_json FROM global_users WHERE id = :id"),
            {"id": uid},
        ).scalar_one()
        assert "default_password" not in str(meta_raw)
        assert "LeakMe!123" not in str(meta_raw)
        assert "Finance" in str(meta_raw)

        # Downgrade drops identity_conflicts cleanly
        with Operations.context(MigrationContext.configure(conn)):
            mod.downgrade()
        assert "identity_conflicts" not in sa.inspect(conn).get_table_names()
    engine.dispose()


def test_erp_main_test_db_guard_blocks_hosted_hosts():
    assert_safe_test_database_url("sqlite+aiosqlite:///:memory:")
    assert_safe_test_database_url("postgresql+asyncpg://postgres:pw@localhost:5432/erp_test")
    for bad in (
        "postgresql+asyncpg://u:p@aws-0-ap-south-1.pooler.supabase.com:6543/postgres",
        "postgresql+asyncpg://u:p@ep-cool.neon.tech/neondb",
        "postgresql+asyncpg://u:p@prod-db.rds.amazonaws.com/prod",
        "postgresql+asyncpg://u:p@10.20.30.40:5432/erp",
    ):
        with pytest.raises(RuntimeError, match="SAFETY BLOCK"):
            assert_safe_test_database_url(bad)
