"""
Shared Pytest Fixtures.

Provides an ``httpx.AsyncClient`` bound directly to the FastAPI ASGI app
(no real network socket needed) for fast, isolated endpoint tests.

Safety Policy:
- NEVER load ``.env`` with ``override=True`` during pytest.
- Unless ``ALLOW_LIVE_DB_TESTS=1`` is explicitly set, local test runs are
  strictly isolated onto an in-memory SQLite database so ``pytest`` can never
  connect to or insert synthetic test data into a live Supabase database.
- Ephemeral non-Supabase PostgreSQL test containers (e.g. GitHub Actions CI
  ``localhost:5432/erp_db``) remain supported when explicitly provided via
  ``DATABASE_URL``.
"""

from __future__ import annotations

import os
from collections.abc import AsyncGenerator
from urllib.parse import urlparse

_FORBIDDEN_DB_HOST_FRAGMENTS: tuple[str, ...] = (
    "supabase.com",
    "supabase.co",
    "pooler.supabase",
    "render.com",
    "neon.tech",
    "rds.amazonaws.com",
    "database.azure.com",
    "cloudsql",
    "aivencloud.com",
    "elephantsql.com",
    "railway.app",
    "heroku.com",
)
_ALLOWED_LOCAL_PG_HOSTS: set[str] = {"localhost", "127.0.0.1", "::1", "postgres", "db"}


def _is_unsafe_hosted_db_url(url: str) -> bool:
    raw = (url or "").strip()
    if not raw:
        return True
    lowered = raw.lower()
    if lowered.startswith("sqlite"):
        return False
    if any(frag in lowered for frag in _FORBIDDEN_DB_HOST_FRAGMENTS):
        return True
    host = (urlparse(raw).hostname or "").lower()
    return host not in _ALLOWED_LOCAL_PG_HOSTS


def assert_safe_test_database_url(url: str) -> None:
    """Raise RuntimeError if url points to a hosted or non-local database."""
    if _is_unsafe_hosted_db_url(url):
        raise RuntimeError(f"SAFETY BLOCK: Refusing to run Inhyma pytest against non-local/hosted database URL.")


_configured_db_url = os.environ.get("DATABASE_URL", "").strip()
if os.environ.get("ALLOW_LIVE_DB_TESTS") != "1" and _is_unsafe_hosted_db_url(_configured_db_url):
    os.environ["DATABASE_URL"] = "sqlite+aiosqlite:///:memory:"
    os.environ["DIRECT_URL"] = ""
    os.environ.setdefault("ENVIRONMENT", "test")

import pytest
import pytest_asyncio
from httpx import ASGITransport, AsyncClient

import app.database.engine as engine_module
from app.core.config import settings
from app.core.legacy_qa_guard import purge_retired_qa_files
from app.main import create_application

# Automatically remove any retired live-DB QA test/script files that might
# still exist as untracked copies on a developer/colleague machine.
purge_retired_qa_files()

# Also enforce isolation if Settings was imported before conftest ran.
if os.environ.get("ALLOW_LIVE_DB_TESTS") != "1" and _is_unsafe_hosted_db_url(str(settings.DATABASE_URL)):
    object.__setattr__(settings, "DATABASE_URL", "sqlite+aiosqlite:///:memory:")


@pytest.fixture(autouse=True)
def isolate_sqlite_test_engine():
    """Dispose any lazily created SQLite test engine between tests without conflicting with module-scoped event loops."""
    is_sqlite = str(settings.DATABASE_URL).lower().startswith("sqlite")
    yield
    if is_sqlite and engine_module._engine is not None:
        try:
            engine_module._engine.sync_engine.dispose()
        except Exception:
            pass
        engine_module._engine = None
        engine_module._sessionmaker = None


@pytest_asyncio.fixture
async def client() -> AsyncGenerator[AsyncClient, None]:
    """Yield an async test client wired to a fresh application instance."""
    app = create_application()
    transport = ASGITransport(app=app)
    async with AsyncClient(transport=transport, base_url="http://testserver") as ac:
        async with app.router.lifespan_context(app):
            yield ac


@pytest.fixture
def anyio_backend() -> str:
    """Restrict async tests to the asyncio backend only."""
    return "asyncio"


def pytest_runtest_setup(item: pytest.Item) -> None:
    """Skip @pytest.mark.postgres tests when running under SQLite without an explicit local PG test DB."""
    if "postgres" in item.keywords:
        db_url = str(settings.DATABASE_URL).lower()
        pg_override = os.environ.get("TEST_DATABASE_URL", "").strip().lower()
        if db_url.startswith("sqlite") and not pg_override.startswith("postgresql"):
            pytest.skip(
                "PostgreSQL-only test skipped on SQLite (run with isolated local PostgreSQL DATABASE_URL / TEST_DATABASE_URL)."
            )


@pytest.fixture(autouse=True)
def reset_singletons():
    """Ensure process-wide worker singletons are cleanly reset between test functions."""
    from app.cache import dependency as c_dep
    from app.durable_events import notify as d_notify
    from app.durable_events import worker as d_worker
    from app.queue import worker as q_worker

    q_worker._worker = None
    c_dep._cleanup_worker = None
    d_worker._worker = None
    d_notify._listener = None
    yield
    q_worker._worker = None
    c_dep._cleanup_worker = None
    d_worker._worker = None
    d_notify._listener = None
