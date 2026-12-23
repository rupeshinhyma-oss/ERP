"""
Wave 4 Regression Tests for Inhyma_ERP Performance & Log-Storm Prevention.

Covers:
- AUD-031a: TaskService.check_task_deadlines eager-loads assignees & escalations (no per-task session.refresh N+1)
- AUD-031b: GET /api/v1/notifications caps limit <= 200
- AUD-015/046: get_db_session suppresses logger.exception on expected HTTP/validation/app errors
"""

from __future__ import annotations

import uuid
from datetime import date, timedelta
from unittest.mock import AsyncMock, patch

import pytest
from fastapi import HTTPException
from fastapi.exceptions import RequestValidationError
from httpx import ASGITransport, AsyncClient
from sqlalchemy.ext.asyncio import async_sessionmaker, create_async_engine
from sqlalchemy.pool import StaticPool

from app.auth.dependencies import get_current_user
from app.auth.service import CurrentUser
from app.core.exceptions import NotFoundException
from app.database.base import Base
from app.database.session import get_db_session
from app.main import create_application
from app.notifications.models import Notification
from app.notifications.repository import NotificationRepository
from app.notifications.service import NotificationService
from app.tasks.models import Task, TaskAssignee, TaskEscalation, TaskPriority, TaskStatus
from app.tasks.repository import TaskRepository
from app.tasks.service import TaskService


@pytest.mark.asyncio
async def test_aud031b_notifications_limit_is_bounded():
    app = create_application()
    user = CurrentUser(id=uuid.uuid4(), username="u1", is_super_admin=False, permissions=set())
    app.dependency_overrides[get_current_user] = lambda: user

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://testserver") as ac:
        r_huge = await ac.get("/api/v1/notifications", params={"limit": 5000})
        assert r_huge.status_code == 422
        r_zero = await ac.get("/api/v1/notifications", params={"limit": 0})
        assert r_zero.status_code == 422


@pytest.mark.asyncio
async def test_aud031a_check_task_deadlines_uses_selectinload_without_n_plus_1_refresh():
    import app.tasks.models  # noqa: F401
    import app.users.models  # noqa: F401
    engine = create_async_engine("sqlite+aiosqlite:///:memory:", poolclass=StaticPool)
    task_tables = [
        t for name, t in Base.metadata.tables.items()
        if name.startswith("task") or name in ("notifications", "users")
    ]
    async with engine.begin() as conn:
        await conn.run_sync(lambda sc: Base.metadata.create_all(sc, tables=task_tables))
    sf = async_sessionmaker(engine, expire_on_commit=False)

    try:
        uid = uuid.uuid4()
        async with sf() as s:
            t = Task(
                title="Overdue Demo Task",
                created_by=uid,
                status=TaskStatus.TODO,
                priority=TaskPriority.HIGH,
                due_date=date.today() - timedelta(days=1),
            )
            s.add(t)
            await s.flush()
            s.add(TaskAssignee(task_id=t.id, user_id=uid, assignment_role="ASSIGNEE"))
            await s.commit()

        async with sf() as s:
            svc = TaskService(
                repository=TaskRepository(s),
                audit_service=AsyncMock(),
                notification_service=NotificationService(repository=NotificationRepository(s)),
            )
            with patch.object(s, "refresh", side_effect=AssertionError("must not call per-task session.refresh")):
                notified = await svc.check_task_deadlines(user_id=uid)
            assert notified >= 1
    finally:
        await engine.dispose()


@pytest.mark.asyncio
async def test_inhyma_db_session_suppresses_traceback_for_expected_http_errors():
    with patch("app.database.session.logger.exception") as mock_log_exc:
        for exc in (
            HTTPException(status_code=403, detail="Forbidden"),
            NotFoundException("missing"),
            RequestValidationError([]),
        ):
            gen = get_db_session()
            await anext(gen)
            with pytest.raises(type(exc)):
                await gen.athrow(exc)
        assert mock_log_exc.call_count == 0
