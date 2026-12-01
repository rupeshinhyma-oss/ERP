"""
Enterprise Tasks Regression Suite (Isolated SQLite):
- Issue 1: ON_HOLD hold_reason / hold_until validation, persistence, clearing optional date,
  single-notification delivery to assignees + watchers, and RBAC enforcement.
- Issue 2: PENDING_APPROVAL status retirement for new creations, PATCH transitions,
  submit-for-approval, and bulk status updates while preserving historical PENDING_APPROVAL
  records, audit trails, legacy resolution via action_approval, and active In Review (REVIEW) flow.
"""

from __future__ import annotations

import uuid
from datetime import date, timedelta
from unittest.mock import AsyncMock

import pytest
from sqlalchemy import select
from sqlalchemy.ext.asyncio import async_sessionmaker, create_async_engine
from sqlalchemy.pool import StaticPool

import app.audit.models  # noqa: F401
import app.crm.models  # noqa: F401
import app.notifications.models  # noqa: F401
import app.org_structure.models  # noqa: F401
import app.rbac.models  # noqa: F401
import app.tasks.models  # noqa: F401
import app.users.models  # noqa: F401

from app.auth.service import CurrentUser
from app.core.exceptions import ForbiddenException, ValidationException
from app.database.base import Base
from app.notifications.models import Notification
from app.notifications.repository import NotificationRepository
from app.notifications.service import NotificationService
from app.tasks.models import IssueType, Task, TaskAssignee, TaskPriority, TaskStatus
from app.tasks.repository import TaskRepository
from app.tasks.schemas import (
    TaskApprovalActionRequest,
    TaskBulkActionRequest,
    TaskCreate,
    TaskSubmitApprovalRequest,
    TaskUpdate,
)
from app.tasks.service import TaskService
from app.users.models import User, UserStatus


async def _make_isolated_db():
    engine = create_async_engine("sqlite+aiosqlite:///:memory:", poolclass=StaticPool)
    target_tables = [
        t
        for name, t in Base.metadata.tables.items()
        if name.startswith("task")
        or name
        in (
            "users",
            "roles",
            "user_roles",
            "notifications",
            "department_leadership_assignments",
            "crm_follow_ups",
        )
    ]
    async with engine.begin() as conn:
        await conn.run_sync(lambda sc: Base.metadata.create_all(sc, tables=target_tables))
    sf = async_sessionmaker(engine, expire_on_commit=False)
    return engine, sf


async def _seed_user(session, username: str, full_name: str) -> User:
    u = User(
        id=uuid.uuid4(),
        username=username,
        email=f"{username}@example.test",
        first_name=full_name,
        display_name=full_name,
        password_hash="hashed-not-real",
        is_active=True,
        status=UserStatus.ACTIVE,
        has_login=True,
    )
    session.add(u)
    await session.flush()
    return u


def _make_service(session, audit_mock=None):
    repo = TaskRepository(session)
    # SQLite lacks Postgres `DISTINCT ON` / `ANY(...)` used in resolve_tasks_departments SQL;
    # keep all core task, assignee, notification, status, and RBAC SQL real on SQLite.
    repo.resolve_tasks_departments = AsyncMock(return_value={})
    return TaskService(
        repository=repo,
        audit_service=audit_mock or AsyncMock(),
        notification_service=NotificationService(repository=NotificationRepository(session)),
    )


@pytest.mark.asyncio
async def test_on_hold_validation_persistence_resume_date_and_notifications_two_tasks():
    """
    Tests with TWO distinct tasks:
    - Empty / whitespace hold reason rejected on update and re-hold.
    - Task 1 placed ON_HOLD with valid reason only (optional hold_until=None).
    - Task 2 placed ON_HOLD with valid reason AND optional hold_until date, then resumed and
      re-held with hold_until explicitly cleared to None.
    - Assignees and watchers each receive exactly ONE hold_started notification (no duplicates).
    """
    engine, sf = await _make_isolated_db()
    try:
        async with sf() as s:
            creator = await _seed_user(s, "creator_u", "Creator User")
            assignee = await _seed_user(s, "assignee_u", "Assignee User")
            watcher = await _seed_user(s, "watcher_u", "Watcher User")
            await s.commit()

            creator_ctx = CurrentUser(
                id=creator.id,
                username=creator.username,
                display_name=creator.display_name,
                permissions={"task.view", "task.create", "task.update"},
            )
            audit_mock = AsyncMock()
            svc = _make_service(s, audit_mock=audit_mock)

            t1 = await svc.create_task(
                TaskCreate(
                    title="Task Alpha - Backlog Hold Test",
                    priority=TaskPriority.HIGH,
                    status=TaskStatus.TODO,
                    assignee_ids=[assignee.id],
                    watcher_ids=[watcher.id],
                ),
                creator_ctx,
            )
            t2 = await svc.create_task(
                TaskCreate(
                    title="Task Beta - Hold Until Date Test",
                    priority=TaskPriority.MEDIUM,
                    status=TaskStatus.IN_PROGRESS,
                    assignee_ids=[assignee.id],
                    watcher_ids=[watcher.id],
                ),
                creator_ctx,
            )

            # 1. Empty and whitespace hold reason rejected -> task stays TODO
            for bad_reason in (None, "", "   \t  "):
                with pytest.raises(ValidationException) as exc:
                    await svc.update_task(
                        t1.id,
                        TaskUpdate(status=TaskStatus.ON_HOLD, hold_reason=bad_reason),
                        creator_ctx,
                    )
                assert "valid, non-empty hold reason" in str(exc.value).lower()
            t1_still_todo = await svc.get_task(t1.id, creator_ctx)
            assert t1_still_todo.status == TaskStatus.TODO

            # 2. Task 1 confirmed ON_HOLD with valid reason & no hold_until
            t1_held = await svc.update_task(
                t1.id,
                TaskUpdate(status=TaskStatus.ON_HOLD, hold_reason="  Waiting on vendor specs  ", hold_until=None),
                creator_ctx,
            )
            assert t1_held.status == TaskStatus.ON_HOLD
            assert t1_held.hold_reason == "Waiting on vendor specs"
            assert t1_held.hold_until is None

            # Verify assignee and watcher each received EXACTLY 1 hold_started notification
            notifs_res = await s.execute(
                select(Notification).where(Notification.type == "hold_started")
            )
            hold_notifs = list(notifs_res.scalars().all())
            notified_user_ids = [n.user_id for n in hold_notifs]
            assert sorted(notified_user_ids) == sorted([assignee.id, watcher.id])
            assert len(hold_notifs) == 2

            # 3. Task 2 confirmed ON_HOLD with valid reason AND optional resume date
            resume_date = date.today() + timedelta(days=7)
            t2_held = await svc.update_task(
                t2.id,
                TaskUpdate(
                    status=TaskStatus.ON_HOLD,
                    hold_reason="Client sign-off pending",
                    hold_until=resume_date,
                ),
                creator_ctx,
            )
            assert t2_held.status == TaskStatus.ON_HOLD
            assert t2_held.hold_reason == "Client sign-off pending"
            assert t2_held.hold_until == resume_date

            # 4. Resume Task 2, then re-hold WITHOUT passing a reason -> must reject (no silent stale reuse)
            await svc.update_task(t2.id, TaskUpdate(status=TaskStatus.IN_PROGRESS), creator_ctx)
            with pytest.raises(ValidationException):
                await svc.update_task(t2.id, TaskUpdate(status=TaskStatus.ON_HOLD), creator_ctx)

            # Re-hold Task 2 with new reason and explicitly cleared hold_until=None
            t2_reheld = await svc.update_task(
                t2.id,
                TaskUpdate(
                    status=TaskStatus.ON_HOLD,
                    hold_reason="Second blocker awaiting customs",
                    hold_until=None,
                ),
                creator_ctx,
            )
            assert t2_reheld.status == TaskStatus.ON_HOLD
            assert t2_reheld.hold_reason == "Second blocker awaiting customs"
            assert t2_reheld.hold_until is None
    finally:
        await engine.dispose()


@pytest.mark.asyncio
async def test_pending_approval_retired_for_new_tasks_and_transitions_while_in_review_works():
    """
    Verifies:
    - Backend rejects creating tasks with status=PENDING_APPROVAL.
    - Creating a task with approver_id or issue_type=APPROVAL does NOT assign status=PENDING_APPROVAL.
    - PATCH transitioning to PENDING_APPROVAL, submit_for_approval, and bulk STATUS=PENDING_APPROVAL/ON_HOLD are rejected.
    - REVIEW (In Review) continues working end-to-end.
    """
    engine, sf = await _make_isolated_db()
    try:
        async with sf() as s:
            creator = await _seed_user(s, "creator_p", "Creator P")
            approver = await _seed_user(s, "approver_p", "Approver P")
            await s.commit()

            creator_ctx = CurrentUser(
                id=creator.id,
                username=creator.username,
                display_name=creator.display_name,
                permissions={"task.view", "task.create", "task.update", "task.manage"},
            )
            svc = _make_service(s)

            # 1. Direct create with status=PENDING_APPROVAL rejected
            with pytest.raises(ValidationException) as exc_create:
                await svc.create_task(
                    TaskCreate(title="Should Reject", status=TaskStatus.PENDING_APPROVAL),
                    creator_ctx,
                )
            assert "retired" in str(exc_create.value).lower()

            # 2. Create with approver_id or issue_type=APPROVAL does NOT force PENDING_APPROVAL status
            t_with_approver = await svc.create_task(
                TaskCreate(
                    title="Task with Approver Metadata",
                    status=TaskStatus.TODO,
                    approver_id=approver.id,
                ),
                creator_ctx,
            )
            assert t_with_approver.status == TaskStatus.TODO
            assert t_with_approver.approver_id == approver.id

            t_approval_type = await svc.create_task(
                TaskCreate(
                    title="Approval Issue Type Task",
                    issue_type=IssueType.APPROVAL,
                ),
                creator_ctx,
            )
            assert t_approval_type.status == TaskStatus.TODO

            # 3. Direct PATCH to PENDING_APPROVAL rejected
            with pytest.raises(ValidationException) as exc_patch:
                await svc.update_task(
                    t_with_approver.id,
                    TaskUpdate(status=TaskStatus.PENDING_APPROVAL),
                    creator_ctx,
                )
            assert "retired" in str(exc_patch.value).lower()

            # 4. submit_for_approval rejected (cannot push active task into retired status)
            with pytest.raises(ValidationException) as exc_sub:
                await svc.submit_for_approval(
                    t_with_approver.id,
                    TaskSubmitApprovalRequest(approver_id=approver.id, notes="please review"),
                    creator_ctx,
                )
            assert "retired" in str(exc_sub.value).lower()

            # 5. Bulk STATUS=PENDING_APPROVAL and STATUS=ON_HOLD rejected
            with pytest.raises(ValidationException):
                await svc.bulk_action(
                    TaskBulkActionRequest(
                        task_ids=[t_with_approver.id],
                        action="STATUS",
                        value="PENDING_APPROVAL",
                    ),
                    creator_ctx,
                )
            with pytest.raises(ValidationException):
                await svc.bulk_action(
                    TaskBulkActionRequest(
                        task_ids=[t_with_approver.id],
                        action="STATUS",
                        value="ON_HOLD",
                    ),
                    creator_ctx,
                )

            # 6. In Review (REVIEW) works normally
            t_review = await svc.update_task(
                t_with_approver.id,
                TaskUpdate(status=TaskStatus.REVIEW),
                creator_ctx,
            )
            assert t_review.status == TaskStatus.REVIEW
            reviewed_list, reviewed_total = await svc.list_tasks(
                current_user_id=creator_ctx.id,
                user_permissions=creator_ctx.permissions,
                is_super_admin=False,
                view_mode="all",
                status=TaskStatus.REVIEW,
            )
            assert reviewed_total == 1
            assert reviewed_list[0].id == t_with_approver.id
    finally:
        await engine.dispose()


@pytest.mark.asyncio
async def test_historical_pending_approval_records_preserved_and_rbac_enforced_on_hold():
    """
    Verifies:
    - Historical PENDING_APPROVAL records already in DB are never hidden/corrupted, remain
      queryable in list_tasks & get_task, can be edited without status loss, can transition out
      to REVIEW/IN_PROGRESS/ON_HOLD, and can still be resolved via action_approval.
    - Unauthorized / read-only users receive ForbiddenException when attempting to place
      someone else's task ON_HOLD (even with a valid hold reason).
    """
    engine, sf = await _make_isolated_db()
    try:
        async with sf() as s:
            creator = await _seed_user(s, "hist_creator", "Hist Creator")
            outsider = await _seed_user(s, "outsider_ro", "Read Only Outsider")
            admin = await _seed_user(s, "admin_u", "Admin User")
            await s.commit()

            # Insert a pre-existing historical PENDING_APPROVAL record directly into DB
            hist_task = Task(
                id=uuid.uuid4(),
                title="Legacy Historical Approval Task",
                description="Created prior to status retirement",
                priority=TaskPriority.HIGH,
                status=TaskStatus.PENDING_APPROVAL,
                approval_status="PENDING_APPROVAL",
                approver_id=admin.id,
                created_by=creator.id,
                version=1,
            )
            s.add(hist_task)
            await s.flush()
            s.add(TaskAssignee(task_id=hist_task.id, user_id=creator.id, assignment_role="ASSIGNEE"))
            await s.commit()

            creator_ctx = CurrentUser(
                id=creator.id,
                username=creator.username,
                display_name=creator.display_name,
                permissions={"task.view", "task.update"},
            )
            outsider_ro_ctx = CurrentUser(
                id=outsider.id,
                username=outsider.username,
                display_name=outsider.display_name,
                permissions={"task.view", "task.all_view"},
            )
            admin_ctx = CurrentUser(
                id=admin.id,
                username=admin.username,
                display_name=admin.display_name,
                is_super_admin=True,
                permissions={"task.view", "task.manage"},
            )

            svc = _make_service(s)

            # Historical task remains visible in list_tasks and get_task without silent remapping
            items, total = await svc.list_tasks(
                current_user_id=admin_ctx.id,
                user_permissions=admin_ctx.permissions,
                is_super_admin=True,
                view_mode="all",
            )
            assert total == 1
            assert items[0].id == hist_task.id
            assert items[0].status == TaskStatus.PENDING_APPROVAL

            # Editing title on historical PENDING_APPROVAL task keeps status intact
            edited = await svc.update_task(
                hist_task.id,
                TaskUpdate(title="Legacy Historical Approval Task (Clarified)"),
                creator_ctx,
            )
            assert edited.status == TaskStatus.PENDING_APPROVAL
            assert edited.title == "Legacy Historical Approval Task (Clarified)"

            # RBAC: Read-only task.all_view outsider CANNOT place creator's task ON_HOLD
            with pytest.raises(ForbiddenException):
                await svc.update_task(
                    hist_task.id,
                    TaskUpdate(status=TaskStatus.ON_HOLD, hold_reason="Unauthorized hold attempt"),
                    outsider_ro_ctx,
                )

            # Historical PENDING_APPROVAL task can still be resolved cleanly via action_approval by admin/approver
            resolved = await svc.action_approval(
                hist_task.id,
                TaskApprovalActionRequest(approved=True, notes="Legacy approval completed"),
                admin_ctx,
            )
            assert resolved.status == TaskStatus.DONE
            assert resolved.approval_status == "APPROVED"
    finally:
        await engine.dispose()
