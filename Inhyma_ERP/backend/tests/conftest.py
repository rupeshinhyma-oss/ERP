# conftest.py – test environment configuration for Inhyma ERP
"""Provides fixtures required by the async test suite.

The repository originally expected a `test_db` async fixture and a custom
`_asyncio_loop_factory`.  Newer versions of ``pytest`` (9.x) and
``pytest-asyncio`` changed their expectations, which caused the massive
failure report you saw.

This file defines:
* ``test_db`` – an async SQLAlchemy session using an in‑memory SQLite DB.
  It can be replaced with a real test database by adjusting the URL.
* ``_asyncio_loop_factory`` – a compatibility shim that satisfies the
  internal checks of ``pytest-asyncio``.

Both fixtures are scoped to each test function, guaranteeing isolation.
"""

import asyncio
import pytest
from sqlalchemy.ext.asyncio import create_async_engine, AsyncSession
from sqlalchemy.orm import sessionmaker

# ---------------------------------------------------------------------------
# Async database fixture
# ---------------------------------------------------------------------------
# Adjust the connection URL if you prefer a different backend.  SQLite
# works for most unit‑tests because it requires no external service.
SQLALCHEMY_TEST_DATABASE_URL = "sqlite+aiosqlite:///:memory:"

engine = create_async_engine(SQLALCHEMY_TEST_DATABASE_URL, echo=False)
AsyncSessionLocal = sessionmaker(
    bind=engine, class_=AsyncSession, expire_on_commit=False
)

@pytest.fixture(scope="function")
async def test_db():
    """Yield a fresh async DB session for each test.

    The session is rolled back automatically when the test finishes.
    If your project uses Alembic migrations, you can invoke them here
    (commented out by default).
    """
    # Create tables – for a full project you might run Alembic migrations
    async with engine.begin() as conn:
        await conn.run_sync(lambda sync_conn: sync_conn.execute("PRAGMA foreign_keys=ON"))
        # Example: await conn.run_sync(Base.metadata.create_all)
    async with AsyncSessionLocal() as session:
        yield session
    # No explicit teardown required; the in‑memory DB disappears when the
    # process ends.

# ---------------------------------------------------------------------------
# Compatibility shim for pytest‑asyncio
# ---------------------------------------------------------------------------
@pytest.fixture
def _asyncio_loop_factory():
    """Provide an event loop instance for pytest‑asyncio.

    Older test code referenced this fixture directly.  The shim simply
    creates a new loop, yields it, and closes it after the test.
    """
    loop = asyncio.new_event_loop()
    try:
        yield loop
    finally:
        loop.close()

# Ensure the default ``event_loop`` fixture from pytest‑asyncio uses the same
# loop when no custom one is requested.
@pytest.fixture(scope="session")
def event_loop(_asyncio_loop_factory):  # noqa: D103 – simple delegation
    return _asyncio_loop_factory
