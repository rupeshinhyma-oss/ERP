"""Performance & parity tests for Enterprise Tasks list_tasks (Item F)."""

from __future__ import annotations

import uuid

import pytest
from sqlalchemy import event
from sqlalchemy.ext.asyncio import async_sessionmaker, create_async_engine
from sqlalchemy.pool import StaticPool

from app.database.base import Base
from app.tasks.models import (
    Task,
    TaskAssignee,
    TaskAttachment,
    TaskComment,
    TaskDependency,
    TaskEscalation,
    TaskLabel,
    TaskLabelLink,
    TaskPriority,
    TaskReaction,
    TaskStatus,
    TaskSubtask,
    TaskVoiceNote,
)
from app.tasks.repository import TaskRepository
from app.tasks.service import TaskService
from app.users.models import User


@pytest.mark.asyncio
async def test_tasks_list_sql_count_and_summary_parity():
    engine = create_async_engine(
        "sqlite+aiosqlite:///:memory:",
        connect_args={"check_same_thread": False},
        poolclass=StaticPool,
    )
    async with engine.begin() as conn:
        await conn.run_sync(Base.metadata.create_all)

    session_factory = async_sessionmaker(engine, expire_on_commit=False)

    creator_id = uuid.uuid4()
    assignee_id = uuid.uuid4()
    parent_id = uuid.uuid4()
    dep_id = uuid.uuid4()
    main_id = uuid.uuid4()
    child_done_id = uuid.uuid4()
    child_open_id = uuid.uuid4()

    async with session_factory() as db:
        db.add(
            User(
                id=creator_id,
                username="task_creator",
                email="creator@test.local",
                password_hash="x",
                first_name="Task",
                last_name="Creator",
                is_active=True,
            )
        )
        db.add(
            User(
                id=assignee_id,
                username="task_assignee",
                email="assignee@test.local",
                password_hash="x",
                first_name="Task",
                last_name="Assignee",
                is_active=True,
            )
        )
        label = TaskLabel(id=uuid.uuid4(), name="Urgent", color="#ef4444", created_by=creator_id)
        db.add(label)
        await db.flush()

        db.add(
            Task(
                id=parent_id,
                title="Parent Epic",
                status=TaskStatus.IN_PROGRESS,
                priority=TaskPriority.HIGH,
                created_by=creator_id,
            )
        )
        db.add(
            Task(
                id=dep_id,
                title="Blocker Task",
                status=TaskStatus.TODO,
                priority=TaskPriority.MEDIUM,
                created_by=creator_id,
            )
        )
        db.add(
            Task(
                id=main_id,
                title="Main Task",
                status=TaskStatus.IN_PROGRESS,
                priority=TaskPriority.HIGH,
                parent_task_id=parent_id,
                created_by=creator_id,
            )
        )
        await db.flush()

        db.add(
            Task(
                id=child_done_id,
                title="Child Done",
                status=TaskStatus.DONE,
                priority=TaskPriority.LOW,
                parent_task_id=main_id,
                created_by=creator_id,
            )
        )
        db.add(
            Task(
                id=child_open_id,
                title="Child Open",
                status=TaskStatus.TODO,
                priority=TaskPriority.LOW,
                parent_task_id=main_id,
                created_by=creator_id,
            )
        )
        db.add(TaskAssignee(task_id=main_id, user_id=assignee_id))
        db.add(TaskLabelLink(task_id=main_id, label_id=label.id))
        db.add(TaskDependency(task_id=main_id, depends_on_task_id=dep_id, created_by=creator_id))
        db.add(TaskReaction(task_id=main_id, user_id=creator_id, emoji="👍"))
        db.add(TaskSubtask(task_id=main_id, title="Sub 1", completed=True, status="DONE"))
        db.add(TaskSubtask(task_id=main_id, title="Sub 2", completed=False, status="TODO"))
        db.add(TaskComment(task_id=main_id, user_id=creator_id, message="First comment"))
        db.add(TaskComment(task_id=main_id, user_id=assignee_id, message="Second comment"))
        db.add(
            TaskEscalation(
                task_id=main_id,
                from_user=creator_id,
                to_user=assignee_id,
                reason="Escalated",
            )
        )
        db.add(
            TaskAttachment(
                task_id=main_id,
                file_name="spec.pdf",
                file_url="/uploads/spec.pdf",
                file_type="application/pdf",
                uploaded_by=creator_id,
            )
        )
        db.add(
            TaskVoiceNote(
                task_id=main_id,
                file_name="note.webm",
                audio_url="/uploads/note.webm",
                duration_seconds=12,
                uploaded_by=creator_id,
            )
        )
        await db.commit()

    async with session_factory() as db:
        repo = TaskRepository(db)
        # resolve_tasks_departments uses PostgreSQL DISTINCT ON / ANY() syntax;
        # stub only that PG-specific helper in this SQLite unit test.
        async def _no_dept_map(_task_ids):
            return {}

        repo.resolve_tasks_departments = _no_dept_map  # type: ignore[method-assign]
        service = TaskService(repo, audit_service=None, notification_service=None)
        sql_statements: list[str] = []

        def _capture(conn, cursor, statement, parameters, context, executemany):
            sql_statements.append(statement)

        event.listen(engine.sync_engine, "before_cursor_execute", _capture)
        try:
            summaries, total = await service.list_tasks(
                current_user_id=creator_id,
                user_permissions={"*"},
                is_super_admin=True,
                page=1,
                page_size=20,
            )
        finally:
            event.remove(engine.sync_engine, "before_cursor_execute", _capture)

        assert total == 5
        # Previously 25+ SQL queries (and 40+ with nested relations); now <= 11!
        assert len(sql_statements) <= 11, f"Expected <=11 SQL queries, got {len(sql_statements)}: {sql_statements}"

        main_summary = next(s for s in summaries if s.id == main_id)
        assert main_summary.parent_task_title == "Parent Epic"
        assert main_summary.creator is not None and main_summary.creator.id == creator_id
        assert len(main_summary.assignees) == 1 and main_summary.assignees[0].user_id == assignee_id
        assert len(main_summary.labels) == 1 and main_summary.labels[0].name == "Urgent"
        assert main_summary.subtask_total == 2
        assert main_summary.subtask_completed == 1
        assert main_summary.child_task_count == 2
        assert main_summary.child_task_completed == 1
        assert main_summary.progress_percent == 50
        assert main_summary.comment_count == 2
        assert main_summary.escalation_count == 1
        assert main_summary.attachment_count == 1
        assert main_summary.voice_note_count == 1
        assert len(main_summary.reactions) == 1 and main_summary.reactions[0].emoji == "👍"

    await engine.dispose()
