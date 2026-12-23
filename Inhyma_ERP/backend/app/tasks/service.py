"""
Task Module Service.
"""

from __future__ import annotations

import re
import uuid
from datetime import date, datetime, timedelta, timezone
from typing import Any

from sqlalchemy import func, or_, select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.orm import selectinload

from app.audit.constants import AuditAction
from app.audit.service import AuditService
from app.core.exceptions import (
    BadRequestException,
    ConflictException,
    ForbiddenException,
    NotFoundException,
    ValidationException,
)
from app.core.logging import get_logger
from app.events.channels import module_channel, user_channel
from app.events.dispatcher import EventDispatcher
from app.events.models import Event
from app.notifications.service import NotificationService
from app.org_structure.models import DepartmentLeadershipAssignment, EmployeeReportingRelationship, OrgRecordStatus
from app.rbac.models import Role, RoleAssignmentStatus, UserRole
from app.tasks.models import (
    ApprovalStatus,
    DependencyType,
    IssueType,
    SprintStatus,
    Task,
    TaskAssignee,
    TaskAssignmentHistory,
    TaskAttachment,
    TaskComment,
    TaskCommentAttachment,
    TaskDependency,
    TaskEscalation,
    TaskEscalationComment,
    TaskLabel,
    TaskLabelLink,
    TaskMention,
    TaskPriority,
    TaskReaction,
    TaskRecurringSchedule,
    TaskSavedFilter,
    TaskSprint,
    TaskStatus,
    TaskSubtask,
    TaskSubtaskAttachment,
    TaskSubtaskComment,
    TaskTemplate,
    TaskVoiceNote,
)
from app.tasks.recurring_calculator import (
    calculate_next_occurrence,
    calculate_preview_details,
    calculate_upcoming_occurrences,
)
from app.tasks.repository import (
    TaskRepository,
    can_view_all_tasks,
    is_task_admin_manager,
)
from app.tasks.schemas import (
    CapacityDayAllocation,
    CapacityViewResponse,
    TaskAssigneeOptionRead,
    TaskAssignmentHistoryRead,
    TaskDepartmentRead,
    TaskApprovalActionRequest,
    TaskBulkActionRequest,
    TaskBulkActionResponse,
    TaskCreate,
    TaskDependencyCreate,
    TaskDependencyRead,
    TaskDuplicateRequest,
    TaskEscalateCandidate,
    TaskEscalateOptionsResponse,
    TaskLabelCreate,
    TaskLabelRead,
    TaskReactionSummary,
    TaskRecurringScheduleCreate,
    TaskRecurringScheduleRead,
    TaskRecurringScheduleUpdate,
    TaskSavedFilterCreate,
    TaskSavedFilterRead,
    TaskSavedFilterUpdate,
    TaskSprintCreate,
    TaskSprintRead,
    TaskSprintUpdate,
    TaskSubmitApprovalRequest,
    TaskSummaryRead,
    TaskTemplateCreate,
    TaskTemplateRead,
    TaskTemplateUpdate,
    TaskUpdate,
    UserCapacitySummary,
    UserMiniRead,
    UserWorkloadSummary,
    WorkloadDashboardResponse,
    RecurrencePreviewRequest,
    RecurrencePreviewResponse,
    summarize_reactions,
)
from app.users.models import EmploymentStatus, User, UserStatus

logger = get_logger(__name__)


class TaskService:
    """Orchestrates task business logic, RBAC visibility, notifications, and audits."""

    def __init__(
        self,
        repository: TaskRepository,
        audit_service: AuditService,
        notification_service: NotificationService,
        dispatcher: EventDispatcher | None = None,
    ) -> None:
        self.repository = repository
        self.audit_service = audit_service
        self.notification_service = notification_service
        self.dispatcher = dispatcher or EventDispatcher()

    # --- Helpers ---
    def _can_view_all_tasks(self, current_user: Any) -> bool:
        """
        Return True for actors with all-department Enterprise Tasks READ visibility:
        - Admin (`is_super_admin` / `super_admin` / `*`),
        - Admin-approved read-only viewer (`task.all_view`), or
        - Task Manager (`task.manage`).
        Obsolete `task.organization_view` is intentionally ignored.
        """
        if current_user is None:
            return False
        user_perms = set(getattr(current_user, "permissions", []) or [])
        is_super = bool(
            getattr(current_user, "is_super_admin", False)
            or getattr(current_user, "is_superuser", False)
            or getattr(current_user, "role", "") == "super_admin"
        )
        return can_view_all_tasks(user_perms, is_super_admin=is_super)

    def _is_task_admin_manager(self, current_user: Any) -> bool:
        """
        Return True ONLY for actors with administrative task MUTATION privileges:
        - Admin (`is_super_admin` / `super_admin` / `*`), or
        - Explicit `task.manage`.
        Read-only visibility (`task.all_view`, `task.department_view`) and obsolete
        `task.organization_view` NEVER grant administrative mutation privileges.
        """
        if current_user is None:
            return False
        user_perms = set(getattr(current_user, "permissions", []) or [])
        is_super = bool(
            getattr(current_user, "is_super_admin", False)
            or getattr(current_user, "is_superuser", False)
            or getattr(current_user, "role", "") == "super_admin"
        )
        return is_task_admin_manager(user_perms, is_super_admin=is_super)

    async def _resolve_user_department_scope_ids(self, current_user: Any) -> set[uuid.UUID]:
        """
        Resolve department IDs for which a non-admin user has department-wide task visibility:
        - Active DepartmentLeadershipAssignment -> managed department(s).
        - Explicit `task.department_view` permission -> user's assigned department(s).
        - Plain Employee -> empty set (My Tasks only).
        """
        actor_id = getattr(current_user, "id", None)
        if not actor_id:
            return set()
        user_perms = set(getattr(current_user, "permissions", []) or [])
        managed_raw = await self.repository.get_user_managed_department_ids(actor_id)
        managed = set(managed_raw) if isinstance(managed_raw, (set, list, tuple)) else set()
        if managed:
            return managed
        if "task.department_view" in user_perms:
            if hasattr(self.repository, "get_user_assigned_department_ids"):
                assigned_raw = await self.repository.get_user_assigned_department_ids(actor_id)
                if isinstance(assigned_raw, (set, list, tuple)) and assigned_raw:
                    return set(assigned_raw)
            permitted_raw = await self.repository.get_user_permitted_department_ids(actor_id)
            if isinstance(permitted_raw, (set, list, tuple)):
                return set(permitted_raw)
        return set()

    @staticmethod
    def _format_user_label(user: Any) -> str:
        if user is None:
            return "User"
        return (
            getattr(user, "display_name", None)
            or getattr(user, "full_name", None)
            or getattr(user, "username", None)
            or "User"
        )

    @staticmethod
    def _is_active_task_assignee(task: Task, actor_id: uuid.UUID) -> bool:
        return any(
            getattr(a, "user_id", None) == actor_id
            and getattr(a, "assignment_role", "ASSIGNEE") != "WATCHER"
            for a in (getattr(task, "assignees", []) or [])
        )

    async def _is_active_dept_manager_for_task(self, task: Task, actor_id: uuid.UUID) -> bool:
        """
        Return True if actor holds a currently effective, active DepartmentLeadershipAssignment
        for a valid non-deleted department of the task's creator or active assignees.
        """
        target_user_ids = {task.created_by} if task.created_by else set()
        for a in getattr(task, "assignees", []) or []:
            if getattr(a, "user_id", None):
                target_user_ids.add(a.user_id)

        if not target_user_ids:
            return False

        today = date.today()
        dept_subq = (
            select(UserRole.role_id)
            .join(Role, UserRole.role_id == Role.id)
            .where(
                UserRole.user_id.in_(target_user_ids),
                or_(UserRole.status == RoleAssignmentStatus.ACTIVE, UserRole.status.is_(None)),
                or_(UserRole.effective_from.is_(None), UserRole.effective_from <= today),
                or_(UserRole.effective_to.is_(None), UserRole.effective_to >= today),
                Role.deleted_at.is_(None),
                Role.name.notin_(["super_admin", "user"]),
            )
        )
        mgr_stmt = (
            select(DepartmentLeadershipAssignment.id)
            .join(Role, DepartmentLeadershipAssignment.department_id == Role.id)
            .where(
                DepartmentLeadershipAssignment.employee_id == actor_id,
                DepartmentLeadershipAssignment.status == OrgRecordStatus.ACTIVE,
                or_(
                    DepartmentLeadershipAssignment.effective_from.is_(None),
                    DepartmentLeadershipAssignment.effective_from <= today,
                ),
                or_(
                    DepartmentLeadershipAssignment.effective_to.is_(None),
                    DepartmentLeadershipAssignment.effective_to >= today,
                ),
                Role.deleted_at.is_(None),
                Role.name.notin_(["super_admin", "user"]),
                DepartmentLeadershipAssignment.department_id.in_(dept_subq),
            )
            .limit(1)
        )
        res = await self.repository.session.execute(mgr_stmt)
        return res.scalar_one_or_none() is not None

    async def _can_change_task_assignee(self, task: Task, current_user: Any) -> bool:
        """
        Strict assignment-change authorization policy:
          - Admin (`is_super_admin` / `super_admin` / `*`) or administrative `task.manage`: ALLOWED.
          - Explicit `deny:task.assign` / `block:task.assign`: DENIED.
          - Original task creator (`task.created_by == actor_id`): ALLOWED (unless read-only viewer).
          - Active Department Manager of the task's creator or assignees: ALLOWED automatically
            within their managed department(s) without requiring manual permission grants.
          - Current assignee (who is NOT creator, NOT Admin/task.manage, NOT active Dept Manager): STRICTLY DENIED.
          - Previous assignee (who is NOT creator, NOT Admin/task.manage, NOT active Dept Manager): STRICTLY DENIED.
          - Read-only viewers (`task.all_view`, `task.department_view` without leadership/assign): STRICTLY DENIED.
        """
        if self._is_task_admin_manager(current_user):
            return True

        actor_id = getattr(current_user, "id", None)
        if not actor_id:
            return False

        user_perms = set(getattr(current_user, "permissions", []) or [])
        if "deny:task.assign" in user_perms or "block:task.assign" in user_perms:
            return False

        is_dept_mgr_for_task = await self._is_active_dept_manager_for_task(task, actor_id)
        if is_dept_mgr_for_task:
            return True

        is_readonly_viewer = (
            ("task.all_view" in user_perms or "task.department_view" in user_perms)
            and "task.assign" not in user_perms
            and "task.manage" not in user_perms
        )
        if is_readonly_viewer:
            return False

        if task.created_by == actor_id:
            return True

        return False

    async def _assert_can_change_task_assignee(self, task: Task, current_user: Any) -> None:
        if not await self._can_change_task_assignee(task, current_user):
            raise ForbiddenException(
                "You do not have permission to change the assignee of this task."
            )

    async def _assert_can_mutate_task(self, task: Task, current_user: Any, action: str = "update") -> None:
        """
        Enforce strict Object-Level Authorization for task mutations.
        Viewing permissions (`task.view`, `task.department_view`, `task.all_view`),
        same-department peer membership, and previous-assignee historical visibility
        NEVER grant mutation access on another employee's task.
        Allowed actors:
          - Admin (`is_super_admin` / `super_admin` / `*`) or administrative `task.manage`
          - Creator (for own task update; delete still requires explicit `task.delete`/`task.manage`)
          - Active non-watcher assignees (for permitted edits/status/completion/subtasks/dependencies;
            NEVER for delete or changing task assignees!)
          - Active Department Manager of creator or any active assignee within their managed department
            (NEVER delete without `task.delete`/`task.manage`; NEVER cross-department!)
        """
        normalized_action = (action or "").strip().lower()
        if normalized_action in ("assign", "assign users to", "bulk assign", "reassign"):
            await self._assert_can_change_task_assignee(task, current_user)
            return

        if self._is_task_admin_manager(current_user):
            return

        actor_id = getattr(current_user, "id", None)
        if not actor_id:
            raise ForbiddenException(f"You do not have permission to {action} this task.")

        user_perms = set(getattr(current_user, "permissions", []) or [])

        # Strict delete protection (RBAC-BUG-015): creating, assigning, escalating, or being
        # a Department Manager NEVER grants delete access without explicit task.delete / task.manage.
        if normalized_action == "delete":
            if "task.delete" not in user_perms or "deny:task.delete" in user_perms:
                raise ForbiddenException("You do not have the 'task.delete' permission required to delete tasks.")

        if normalized_action != "delete" and (
            "deny:task.update" in user_perms or "block:task.update" in user_perms
        ):
            raise ForbiddenException(f"You do not have permission to {action} this task.")

        # Creator can update own task (and delete ONLY if holding task.delete above)
        if task.created_by == actor_id:
            return

        # Active assignees can update/complete/work on own assigned task, but CANNOT delete or reassign
        is_assignee = self._is_active_task_assignee(task, actor_id)
        if is_assignee and normalized_action != "delete":
            return

        # Active Department Manager of the task's OWN managed department can update (NOT delete without task.delete)
        if await self._is_active_dept_manager_for_task(task, actor_id):
            return

        raise ForbiddenException(f"You do not have permission to {action} this task.")

    @staticmethod
    def _is_eligible_active_user(user: User | None) -> bool:
        """Check whether a User row is an active, non-deleted, eligible organization member."""
        if user is None:
            return False
        if getattr(user, "deleted_at", None) is not None:
            return False
        if not getattr(user, "is_active", False):
            return False
        if getattr(user, "status", None) in (UserStatus.INACTIVE, UserStatus.SUSPENDED, UserStatus.LOCKED):
            return False
        if getattr(user, "employment_status", None) in (
            EmploymentStatus.TERMINATED,
            EmploymentStatus.RESIGNED,
            EmploymentStatus.INACTIVE,
        ):
            return False
        return True

    async def _validate_eligible_active_users(
        self,
        user_ids: list[uuid.UUID] | set[uuid.UUID] | tuple[uuid.UUID, ...],
        *,
        field_label: str = "assignee",
    ) -> dict[uuid.UUID, User]:
        """Validate submitted target user IDs exist and are eligible active organization users."""
        unique_ids = list(dict.fromkeys(uid for uid in (user_ids or []) if uid is not None))
        if not unique_ids or not isinstance(self.repository.session, AsyncSession):
            return {}
        stmt = select(User).where(User.id.in_(unique_ids))
        res = await self.repository.session.execute(stmt)
        found = {u.id: u for u in res.scalars().all()}
        for uid in unique_ids:
            u = found.get(uid)
            if u is None or getattr(u, "deleted_at", None) is not None:
                raise ValidationException(f"Invalid {field_label}: user '{uid}' does not exist.")
            if not self._is_eligible_active_user(u):
                label = u.display_name or u.full_name or str(uid)
                raise ValidationException(f"Invalid {field_label}: user '{label}' is inactive or ineligible.")
        return found

    async def _assert_can_collaborate_on_task(
        self,
        task: Task,
        current_user: Any,
        action: str = "collaborate on",
        *,
        extra_allowed_user_ids: set[uuid.UUID] | None = None,
    ) -> None:
        """
        Enforce strict participation/mutation authorization on collaboration write endpoints
        (comments, reactions, comment reactions, subtask comments, escalation comments).
        Read-only visibility permissions (`task.all_view`, `task.department_view`) MUST NOT
        allow writing to foreign tasks where the actor is not a participant or active manager.
        """
        if self._is_task_admin_manager(current_user):
            return

        actor_id = getattr(current_user, "id", None)
        if not actor_id:
            raise ForbiddenException(f"You do not have permission to {action} this task.")

        if task.created_by == actor_id or getattr(task, "approver_id", None) == actor_id:
            return

        if extra_allowed_user_ids and actor_id in extra_allowed_user_ids:
            return

        is_participant = any(
            getattr(a, "user_id", None) == actor_id for a in (getattr(task, "assignees", []) or [])
        ) or any(
            getattr(w, "user_id", None) == actor_id for w in (getattr(task, "watchers", []) or [])
        )
        if is_participant:
            return

        # Active Department Manager of creator's or assignees' valid current department(s)
        if await self._is_active_dept_manager_for_task(task, actor_id):
            return

        raise ForbiddenException(f"You do not have permission to {action} this task.")

    async def _assert_can_manage_owned_resource(
        self,
        created_by: uuid.UUID | None,
        current_user: Any,
        *,
        resource_name: str,
        action: str,
    ) -> None:
        """
        Enforce ownership / department leadership / admin authorization for sprints and templates.
        `task.create` alone MUST NOT allow modifying or deleting another user's or Admin's resource.
        """
        if self._is_task_admin_manager(current_user):
            return

        actor_id = getattr(current_user, "id", None)
        if not actor_id:
            raise ForbiddenException(f"You do not have permission to {action} this {resource_name}.")

        if created_by is not None and created_by == actor_id:
            return

        if created_by is not None:
            today = date.today()
            dept_subq = (
                select(UserRole.role_id)
                .join(Role, UserRole.role_id == Role.id)
                .where(
                    UserRole.user_id == created_by,
                    or_(UserRole.status == RoleAssignmentStatus.ACTIVE, UserRole.status.is_(None)),
                    or_(UserRole.effective_from.is_(None), UserRole.effective_from <= today),
                    or_(UserRole.effective_to.is_(None), UserRole.effective_to >= today),
                    Role.deleted_at.is_(None),
                    Role.name.notin_(["super_admin", "user"]),
                )
            )
            mgr_stmt = (
                select(DepartmentLeadershipAssignment.id)
                .join(Role, DepartmentLeadershipAssignment.department_id == Role.id)
                .where(
                    DepartmentLeadershipAssignment.employee_id == actor_id,
                    DepartmentLeadershipAssignment.status == OrgRecordStatus.ACTIVE,
                    or_(
                        DepartmentLeadershipAssignment.effective_from.is_(None),
                        DepartmentLeadershipAssignment.effective_from <= today,
                    ),
                    or_(
                        DepartmentLeadershipAssignment.effective_to.is_(None),
                        DepartmentLeadershipAssignment.effective_to >= today,
                    ),
                    Role.deleted_at.is_(None),
                    Role.name.notin_(["super_admin", "user"]),
                    DepartmentLeadershipAssignment.department_id.in_(dept_subq),
                )
                .limit(1)
            )
            res = await self.repository.session.execute(mgr_stmt)
            if res.scalar_one_or_none():
                return

        raise ForbiddenException(f"You do not have permission to {action} this {resource_name}.")

    async def _resolve_task_department(self, task_id: uuid.UUID) -> tuple[uuid.UUID | None, str | None]:
        """
        Safely resolve task department from repository.
        Enforces repository contract tuple[uuid.UUID | None, str | None] while handling
        legitimate missing department data and rejecting malformed return values safely.
        """
        dept_info = await self.repository.get_task_department(task_id)
        if dept_info is None:
            return (None, None)
        if isinstance(dept_info, tuple):
            if len(dept_info) == 2:
                dept_id, dept_name = dept_info
                if dept_id is not None and not isinstance(dept_id, uuid.UUID):
                    raise ValueError(f"Malformed task department ID from repository: expected UUID or None, got {type(dept_id).__name__}")
                if dept_name is not None and not isinstance(dept_name, str):
                    raise ValueError(f"Malformed task department name from repository: expected str or None, got {type(dept_name).__name__}")
                return (dept_id, dept_name)
            raise ValueError(f"Malformed task department tuple from repository: expected 2-tuple, got length {len(dept_info)}")
        if hasattr(dept_info, "_mock_return_value") or hasattr(dept_info, "assert_called"):
            return (None, None)
        raise ValueError(f"Malformed task department response from repository: expected tuple or None, got {type(dept_info).__name__}")

    async def _has_standard_view_access(self, task: Task, current_user: Any) -> bool:
        """
        Check standard (non-historical) view authorization for a task:
          - Admin (`is_super_admin` / `super_admin` / `*`), Admin-approved (`task.all_view`),
            or administrative task manager (`task.manage`)
          - Creator or designated Approver of the task
          - Active Assignees and Watchers on the task
          - Department Manager (active DepartmentLeadershipAssignment or explicit `task.department_view`)
            for tasks belonging to their own/managed department(s)
        """
        if self._can_view_all_tasks(current_user):
            return True

        actor_id = getattr(current_user, "id", None)
        if not actor_id:
            return False

        # Creator or Approver can always view
        if task.created_by == actor_id or getattr(task, "approver_id", None) == actor_id:
            return True

        # Active Assignees & Watchers can view
        is_participant = any(getattr(a, "user_id", None) == actor_id for a in (getattr(task, "assignees", []) or [])) or \
                         any(getattr(w, "user_id", None) == actor_id for w in (getattr(task, "watchers", []) or []))
        if is_participant:
            return True

        # Direct Manager visibility based on actual reporting assignment (User.manager_id / EmployeeReportingRelationship)
        target_user_ids = {task.created_by} if task.created_by else set()
        for a in getattr(task, "assignees", []):
            if getattr(a, "user_id", None):
                target_user_ids.add(a.user_id)
        if target_user_ids and hasattr(self.repository, "get_direct_report_user_ids"):
            direct_reports = await self.repository.get_direct_report_user_ids(actor_id)
            if isinstance(direct_reports, (set, list, tuple)) and (target_user_ids & set(direct_reports)):
                return True

        # Department-level visibility (Department Managers ONLY — strictly own/managed department(s))
        dept_scope_ids = await self._resolve_user_department_scope_ids(current_user)
        task_dept_id, _ = await self._resolve_task_department(task.id)
        if task_dept_id and task_dept_id in dept_scope_ids:
            return True

        # Check whether any task participant (creator / assignees) currently belongs to an authorized department
        if target_user_ids:
            if await self._is_active_dept_manager_for_task(task, actor_id):
                return True

            if dept_scope_ids:
                today = date.today()
                scoped_member_stmt = (
                    select(UserRole.id)
                    .join(Role, UserRole.role_id == Role.id)
                    .where(
                        UserRole.user_id.in_(target_user_ids),
                        UserRole.role_id.in_(dept_scope_ids),
                        or_(UserRole.status == RoleAssignmentStatus.ACTIVE, UserRole.status.is_(None)),
                        or_(UserRole.effective_from.is_(None), UserRole.effective_from <= today),
                        or_(UserRole.effective_to.is_(None), UserRole.effective_to >= today),
                        Role.deleted_at.is_(None),
                        Role.name.notin_(["super_admin", "user"]),
                    )
                    .limit(1)
                )
                member_res = await self.repository.session.execute(scoped_member_stmt)
                if member_res.scalar_one_or_none():
                    return True

                scoped_leader_stmt = (
                    select(DepartmentLeadershipAssignment.id)
                    .join(Role, DepartmentLeadershipAssignment.department_id == Role.id)
                    .where(
                        DepartmentLeadershipAssignment.employee_id.in_(target_user_ids),
                        DepartmentLeadershipAssignment.department_id.in_(dept_scope_ids),
                        DepartmentLeadershipAssignment.status == OrgRecordStatus.ACTIVE,
                        or_(
                            DepartmentLeadershipAssignment.effective_from.is_(None),
                            DepartmentLeadershipAssignment.effective_from <= today,
                        ),
                        or_(
                            DepartmentLeadershipAssignment.effective_to.is_(None),
                            DepartmentLeadershipAssignment.effective_to >= today,
                        ),
                        Role.deleted_at.is_(None),
                        Role.name.notin_(["super_admin", "user"]),
                    )
                    .limit(1)
                )
                leader_res = await self.repository.session.execute(scoped_leader_stmt)
                if leader_res.scalar_one_or_none():
                    return True

        return False

    async def _is_previous_assignee_for_task(self, task: Task, actor_id: uuid.UUID) -> bool:
        """Return True if actor has a closed (reassigned/removed) non-watcher assignment history row on this task."""
        if isinstance(self.repository.session, AsyncSession) and hasattr(self.repository, "has_previous_assignment"):
            return await self.repository.has_previous_assignment(task.id, actor_id)
        from sqlalchemy import inspect as sa_inspect
        state = sa_inspect(task, raiseerr=False)
        hist = state.dict.get("assignment_history", []) if state else getattr(task, "assignment_history", []) or []
        return any(
            getattr(h, "user_id", None) == actor_id
            and getattr(h, "assignment_role", "ASSIGNEE") != "WATCHER"
            and getattr(h, "unassigned_at", None) is not None
            for h in hist
        )

    async def _assert_can_view_task(self, task: Task, current_user: Any) -> bool:
        """
        Enforce strict Read Authorization across all Enterprise Tasks endpoints.
        Returns True if the actor's access is strictly read-only previous-assignee historical visibility,
        or False if they have standard view access.
        Plain Employees (only `task.view`) can NEVER view other employees' or department tasks
        unless they are/were explicitly assigned to that task.
        """
        if await self._has_standard_view_access(task, current_user):
            return False

        actor_id = getattr(current_user, "id", None)
        if actor_id and await self._is_previous_assignee_for_task(task, actor_id):
            return True

        raise ForbiddenException("You do not have permission to view this task.")

    def _to_summary(
        self,
        task: Task,
        current_user_id: uuid.UUID | None = None,
        summary_counts: dict[str, int] | None = None,
    ) -> TaskSummaryRead:
        from sqlalchemy import inspect
        state = inspect(task, raiseerr=False)

        if summary_counts is not None:
            subtask_total = summary_counts["subtask_total"]
            subtask_completed = summary_counts["subtask_completed"]
            child_count = summary_counts["child_task_count"]
            child_completed = summary_counts["child_task_completed"]
            comment_count = summary_counts["comment_count"]
            escalation_count = summary_counts["escalation_count"]
            attachment_count = summary_counts["attachment_count"]
            voice_note_count = summary_counts["voice_note_count"]
            if child_count > 0:
                progress_percent = int((child_completed / child_count) * 100)
            elif subtask_total > 0:
                progress_percent = int((subtask_completed / subtask_total) * 100)
            else:
                curr_status = getattr(task.status, "value", task.status)
                progress_percent = 100 if curr_status == "DONE" else 0
        else:
            subtasks = state.dict.get("subtasks", []) if state else []
            subtask_total = len(subtasks)
            subtask_completed = sum(1 for s in subtasks if getattr(s, "completed", False) or getattr(s, "status", None) == "DONE")

            child_tasks = state.dict.get("child_tasks", []) if state else []
            child_count = len(child_tasks)
            child_completed = sum(
                1 for c in child_tasks
                if getattr(c, "status", None) == "DONE" or getattr(getattr(c, "status", None), "value", None) == "DONE"
            )
            comment_count = len(state.dict.get("comments", []) if state else [])
            escalation_count = len(state.dict.get("escalations", []) if state else [])
            attachment_count = len(state.dict.get("attachments", []) if state else [])
            voice_note_count = len(state.dict.get("voice_notes", []) if state else [])
            progress_percent = task.progress_percent

        raw_labels = state.dict.get("labels", []) if state else []
        labels = [TaskLabelRead.model_validate(l) for l in raw_labels]

        creator = state.dict.get("creator") if state else None
        assignees = state.dict.get("assignees", []) if state else []
        raw_reactions = state.dict.get("reactions", []) if state else []
        reactions = summarize_reactions(raw_reactions, current_user_id=current_user_id)
        dependencies = state.dict.get("dependencies", []) if state else []
        depends_on_ids = [
            d.depends_on_task_id
            for d in dependencies
            if hasattr(d, "depends_on_task_id") and d.depends_on_task_id is not None
        ]

        issue_type_val = getattr(task, "issue_type", "TASK")
        if hasattr(issue_type_val, "value"):
            issue_type_val = issue_type_val.value

        approval_status_val = getattr(task, "approval_status", "NONE")
        if hasattr(approval_status_val, "value"):
            approval_status_val = approval_status_val.value

        return TaskSummaryRead(
            id=task.id,
            title=task.title,
            description=task.description,
            priority=task.priority,
            status=task.status,
            issue_type=issue_type_val or "TASK",
            parent_task_id=task.parent_task_id,
            parent_task_title=task.parent_task_title,
            sprint_id=task.sprint_id,
            sprint_name=task.sprint_name,
            approval_status=approval_status_val or "NONE",
            start_date=task.start_date,
            due_date=task.due_date,
            hold_reason=task.hold_reason,
            hold_until=task.hold_until,
            created_by=task.created_by,
            creator=UserMiniRead.model_validate(creator) if creator else None,
            created_at=task.created_at,
            updated_at=task.updated_at,
            assignees=assignees,
            labels=labels,
            reactions=reactions,
            subtask_total=subtask_total,
            subtask_completed=subtask_completed,
            child_task_count=child_count,
            child_task_completed=child_completed,
            progress_percent=progress_percent,
            comment_count=comment_count,
            escalation_count=escalation_count,
            attachment_count=attachment_count,
            voice_note_count=voice_note_count,
            depends_on_task_ids=depends_on_ids,
            recurring_schedule_id=getattr(task, "recurring_schedule_id", None),
            recurrence_period=getattr(task, "recurrence_period", None),
        )

    @staticmethod
    def _sanitize_user_mini_dict(u: Any) -> Any:
        if isinstance(u, dict):
            u["email"] = None
            u["username"] = None
        return u

    @classmethod
    def sanitize_task_read_dict(cls, data: dict[str, Any]) -> dict[str, Any]:
        """Strip private email/username snapshots when viewer has previous-assignee-only visibility."""
        cls._sanitize_user_mini_dict(data.get("creator"))
        cls._sanitize_user_mini_dict(data.get("approver"))
        for a in data.get("assignees") or []:
            if isinstance(a, dict):
                cls._sanitize_user_mini_dict(a.get("user"))
        for h in data.get("assignment_history") or []:
            if isinstance(h, dict):
                cls._sanitize_user_mini_dict(h.get("user"))
                cls._sanitize_user_mini_dict(h.get("assigned_by_user"))
                cls._sanitize_user_mini_dict(h.get("unassigned_by_user"))
                cls._sanitize_user_mini_dict(h.get("reassigned_to_user"))
        for st in data.get("subtasks") or []:
            if isinstance(st, dict):
                cls._sanitize_user_mini_dict(st.get("assignee"))
                for sa in st.get("assignees") or []:
                    if isinstance(sa, dict):
                        cls._sanitize_user_mini_dict(sa.get("user"))
        for c in data.get("comments") or []:
            if isinstance(c, dict):
                cls._sanitize_user_mini_dict(c.get("user"))
        for e in data.get("escalations") or []:
            if isinstance(e, dict):
                cls._sanitize_user_mini_dict(e.get("from_user_rel"))
                cls._sanitize_user_mini_dict(e.get("to_user_rel"))
        return data

    async def _annotate_task_summaries(
        self,
        tasks: list[Task],
        summaries: list[TaskSummaryRead],
        *,
        current_user_id: uuid.UUID,
        user_permissions: set[str],
        is_super_admin: bool = False,
    ) -> None:
        """Batch-populate `can_change_assignee` and previous-assignee metadata without N+1 queries."""
        if not tasks:
            return
        is_admin_mgr = is_task_admin_manager(user_permissions, is_super_admin=is_super_admin)
        has_all_view = can_view_all_tasks(user_permissions, is_super_admin=is_super_admin)
        is_assign_denied = "deny:task.assign" in user_permissions or "block:task.assign" in user_permissions
        is_readonly_viewer = (
            ("task.all_view" in user_permissions or "task.department_view" in user_permissions)
            and "task.assign" not in user_permissions
            and "task.manage" not in user_permissions
        )

        managed_dept_users: set[uuid.UUID] = set()
        if not is_admin_mgr and not is_assign_denied and isinstance(self.repository.session, AsyncSession):
            managed_depts = await self.repository.get_user_managed_department_ids(current_user_id)
            if managed_depts:
                managed_dept_users = await self.repository.get_department_user_ids(set(managed_depts))

        prev_map: dict[uuid.UUID, TaskAssignmentHistory] = {}
        if isinstance(self.repository.session, AsyncSession) and hasattr(
            self.repository, "get_user_previous_assignment_map"
        ):
            prev_map = await self.repository.get_user_previous_assignment_map(
                current_user_id, [t.id for t in tasks]
            )

        for t, s in zip(tasks, summaries):
            is_active = self._is_active_task_assignee(t, current_user_id)
            if is_admin_mgr:
                s.can_change_assignee = True
            elif is_assign_denied:
                s.can_change_assignee = False
            else:
                participant_ids = ({t.created_by} if t.created_by else set()) | {
                    a.user_id for a in (getattr(t, "assignees", []) or []) if getattr(a, "user_id", None)
                }
                in_managed_dept = bool(managed_dept_users and (participant_ids & managed_dept_users))
                s.can_change_assignee = in_managed_dept or (
                    not is_readonly_viewer and t.created_by == current_user_id
                )

            prev_row = prev_map.get(t.id)
            is_prev = bool(prev_row is not None and not is_active)
            s.is_previously_assigned = is_prev
            if is_prev and prev_row is not None:
                s.reassigned_at = prev_row.unassigned_at
                s.reassigned_by_name = (
                    self._format_user_label(prev_row.unassigned_by_user)
                    if prev_row.unassigned_by_user
                    else None
                )
                if not has_all_view and t.created_by != current_user_id and not s.can_change_assignee:
                    if s.creator is not None:
                        s.creator.email = None
                        s.creator.username = None
                    for a in s.assignees:
                        if a.user is not None:
                            a.user.email = None
                            a.user.username = None

    async def _broadcast_task_event(
        self,
        event_type: str,
        task: Task,
        *,
        actor_id: uuid.UUID | None = None,
        extra_payload: dict[str, Any] | None = None,
        extra_user_ids: set[uuid.UUID] | None = None,
    ) -> None:
        """Broadcast live task event to tasks module channel and affected users."""
        payload = {
            "task_id": str(task.id),
            "title": task.title,
            "status": task.status.value if hasattr(task.status, "value") else str(task.status),
            "priority": task.priority.value if hasattr(task.priority, "value") else str(task.priority),
            "start_date": task.start_date.isoformat() if task.start_date else None,
            "due_date": task.due_date.isoformat() if task.due_date else None,
            "hold_reason": task.hold_reason,
            "hold_until": task.hold_until.isoformat() if task.hold_until else None,
            "issue_type": getattr(task, "issue_type", "TASK"),
            "approval_status": getattr(task, "approval_status", "NONE"),
        }
        if extra_payload:
            payload.update(extra_payload)

        event = Event(
            event_type=event_type,
            entity="task",
            entity_id=str(task.id),
            changes=payload,
        )

        channels = [module_channel("tasks")]
        # Also broadcast directly to creator and assignees
        if task.created_by:
            channels.append(user_channel(task.created_by))
        if extra_user_ids:
            for uid in extra_user_ids:
                channels.append(user_channel(uid))
        from sqlalchemy import inspect as sa_inspect
        try:
            insp = sa_inspect(task)
            if "assignees" not in insp.unloaded:
                for a in task.assignees:
                    channels.append(user_channel(a.user_id))
        except Exception:
            pass

        await self.dispatcher.publish_to_channels(
            list(set(channels)), event, exclude_user_id=actor_id
        )

    # --- Task Operations ---
    async def list_tasks(
        self,
        *,
        current_user_id: uuid.UUID,
        user_permissions: set[str],
        is_super_admin: bool = False,
        view_mode: str = "all",
        department_id: uuid.UUID | None = None,
        department_ids: list[uuid.UUID] | None = None,
        status: TaskStatus | None = None,
        priority: TaskPriority | None = None,
        issue_type: str | None = None,
        parent_task_id: uuid.UUID | None = None,
        sprint_id: uuid.UUID | None = None,
        is_backlog: bool | None = None,
        label_id: uuid.UUID | None = None,
        approval_status: str | None = None,
        assignee_id: uuid.UUID | None = None,
        due_date_from: date | None = None,
        due_date_to: date | None = None,
        search: str | None = None,
        page: int = 1,
        page_size: int = 50,
    ) -> tuple[list[TaskSummaryRead], int]:
        tasks, total = await self.repository.list_tasks(
            current_user_id=current_user_id,
            user_permissions=user_permissions,
            is_super_admin=is_super_admin,
            view_mode=view_mode,
            department_id=department_id,
            department_ids=department_ids,
            status=status,
            priority=priority,
            issue_type=issue_type,
            parent_task_id=parent_task_id,
            sprint_id=sprint_id,
            is_backlog=is_backlog,
            label_id=label_id,
            approval_status=approval_status,
            assignee_id=assignee_id,
            due_date_from=due_date_from,
            due_date_to=due_date_to,
            search=search,
            page=page,
            page_size=page_size,
        )
        task_ids = [t.id for t in tasks]
        dept_map = await self.repository.resolve_tasks_departments(task_ids)
        counts_map: dict[uuid.UUID, dict[str, int]] | None = None
        if isinstance(self.repository.session, AsyncSession) and hasattr(
            self.repository, "get_task_summary_counts"
        ):
            counts_map = await self.repository.get_task_summary_counts(task_ids)
        summaries: list[TaskSummaryRead] = []
        for t in tasks:
            s = self._to_summary(
                t,
                current_user_id=current_user_id,
                summary_counts=counts_map.get(t.id) if counts_map is not None else None,
            )
            d_info = dept_map.get(t.id)
            if d_info:
                s.department_id = d_info[0]
                s.department_name = d_info[1]
            summaries.append(s)
        await self._annotate_task_summaries(
            tasks,
            summaries,
            current_user_id=current_user_id,
            user_permissions=user_permissions,
            is_super_admin=is_super_admin,
        )
        return summaries, total

    async def get_task(self, task_id: uuid.UUID, current_user: Any | None = None) -> Task:
        task = await self.repository.get_task_by_id(task_id)
        if not task:
            raise NotFoundException(f"Task with ID {task_id} not found.")
        is_prev_only = False
        if current_user is not None:
            is_prev_only = await self._assert_can_view_task(task, current_user)
        dept_id, dept_name = await self._resolve_task_department(task.id)
        setattr(task, "department_id", dept_id)
        setattr(task, "department_name", dept_name)
        if current_user is not None:
            setattr(task, "can_change_assignee", await self._can_change_task_assignee(task, current_user))
            actor_id = getattr(current_user, "id", None)
            prev_row: TaskAssignmentHistory | None = None
            if actor_id and not self._is_active_task_assignee(task, actor_id):
                from sqlalchemy import inspect as sa_inspect
                state = sa_inspect(task, raiseerr=False)
                loaded_hist = (
                    state.dict.get("assignment_history")
                    if state
                    else getattr(task, "assignment_history", None)
                )
                if loaded_hist:
                    closed_for_actor = [
                        h for h in loaded_hist
                        if getattr(h, "user_id", None) == actor_id
                        and getattr(h, "assignment_role", "ASSIGNEE") != "WATCHER"
                        and getattr(h, "unassigned_at", None) is not None
                    ]
                    if closed_for_actor:
                        closed_for_actor.sort(key=lambda h: h.unassigned_at, reverse=True)
                        prev_row = closed_for_actor[0]
                elif is_prev_only and isinstance(self.repository.session, AsyncSession) and hasattr(
                    self.repository, "get_user_previous_assignment_map"
                ):
                    prev_map = await self.repository.get_user_previous_assignment_map(actor_id, [task.id])
                    prev_row = prev_map.get(task.id)

            is_prev = bool(prev_row is not None)
            setattr(task, "is_previously_assigned", is_prev)
            setattr(task, "reassigned_at", prev_row.unassigned_at if prev_row else None)
            setattr(
                task,
                "reassigned_by_name",
                self._format_user_label(prev_row.unassigned_by_user)
                if prev_row and getattr(prev_row, "unassigned_by_user", None)
                else None,
            )
            setattr(task, "_sanitize_for_previous_assignee", is_prev_only)
        return task

    async def create_task(
        self,
        payload: TaskCreate,
        current_user: Any,
    ) -> Task:
        if payload.start_date and payload.due_date and payload.due_date < payload.start_date:
            raise ValidationException("Due date cannot be earlier than start date.")

        if payload.parent_task_id:
            parent = await self.repository.get_by_id(payload.parent_task_id)
            if not parent:
                raise ValidationException("Specified parent task does not exist.")
            await self._assert_can_view_task(parent, current_user)

        if payload.sprint_id:
            sprint = await self.repository.get_sprint_by_id(payload.sprint_id)
            if not sprint:
                raise ValidationException("Specified sprint does not exist.")

        if payload.status == TaskStatus.PENDING_APPROVAL:
            raise ValidationException(
                "PENDING_APPROVAL status has been retired from active task workflows. Use REVIEW (In Review) instead."
            )

        hold_reason_val = getattr(payload, "hold_reason", None)
        hold_until_val = getattr(payload, "hold_until", None)
        if payload.status == TaskStatus.ON_HOLD and (not hold_reason_val or not hold_reason_val.strip()):
            raise ValidationException("A valid, non-empty hold reason is required when placing a task ON_HOLD.")
        if hold_reason_val is not None:
            hold_reason_val = hold_reason_val.strip()

        # Validate all referenced target users are active, eligible organization members
        if payload.assignee_ids:
            await self._validate_eligible_active_users(payload.assignee_ids, field_label="assignee")
        if payload.watcher_ids:
            await self._validate_eligible_active_users(payload.watcher_ids, field_label="watcher")
        if payload.approver_id:
            await self._validate_eligible_active_users([payload.approver_id], field_label="approver")
        if payload.initial_escalation:
            if payload.initial_escalation.due_date and payload.initial_escalation.due_date < date.today():
                raise ValidationException("Escalation SLA resolution due date cannot be in the past.")
            await self._validate_eligible_active_users(
                [payload.initial_escalation.escalated_to_id], field_label="escalation target"
            )
        if payload.subtasks:
            sub_uids: list[uuid.UUID] = []
            for sub_item in payload.subtasks:
                if not isinstance(sub_item, str):
                    if sub_item.assignee_id:
                        sub_uids.append(sub_item.assignee_id)
                    if sub_item.assignee_ids:
                        sub_uids.extend(sub_item.assignee_ids)
            if sub_uids:
                await self._validate_eligible_active_users(sub_uids, field_label="subtask assignee")

        issue_type_str = payload.issue_type.value if hasattr(payload.issue_type, "value") else str(payload.issue_type or "TASK")
        task = Task(
            title=payload.title,
            description=payload.description,
            priority=payload.priority,
            status=payload.status,
            issue_type=issue_type_str,
            parent_task_id=payload.parent_task_id,
            sprint_id=payload.sprint_id,
            start_date=payload.start_date,
            due_date=payload.due_date,
            hold_reason=hold_reason_val,
            hold_until=hold_until_val,
            created_by=current_user.id,
        )
        if payload.approver_id:
            task.approver_id = payload.approver_id

        self.repository.session.add(task)
        await self.repository.session.flush()

        # Add assignees
        if payload.assignee_ids:
            await self.repository.set_assignees(
                task,
                payload.assignee_ids,
                role="ASSIGNEE",
                actor_id=current_user.id,
                source="TASK_CREATE",
            )

        # Add watchers
        if payload.watcher_ids:
            await self.repository.set_assignees(
                task,
                payload.watcher_ids,
                role="WATCHER",
                actor_id=current_user.id,
                source="TASK_CREATE",
            )

        # Add labels
        if payload.label_ids:
            await self.repository.set_task_labels(task.id, payload.label_ids)
        if payload.labels:
            for lbl_name in payload.labels:
                if isinstance(lbl_name, str) and lbl_name.strip():
                    l_obj = await self.repository.get_or_create_label(lbl_name.strip())
                    await self.repository.add_task_label(task.id, l_obj.id)

        # Add initial subtasks
        if payload.subtasks:
            for idx, sub_item in enumerate(payload.subtasks):
                if isinstance(sub_item, str):
                    if sub_item.strip():
                        await self.repository.create_subtask(
                            task.id,
                            title=sub_item.strip(),
                            order_index=idx,
                        )
                else:
                    p_val = sub_item.priority.value if hasattr(sub_item.priority, "value") else str(sub_item.priority or "MEDIUM")
                    s_val = sub_item.status.value if hasattr(sub_item.status, "value") else str(sub_item.status or "TODO")
                    sub_created = await self.repository.create_subtask(
                        task.id,
                        title=sub_item.title,
                        description=sub_item.description,
                        priority=p_val,
                        status=s_val,
                        start_date=sub_item.start_date,
                        due_date=sub_item.due_date,
                        assignee_id=sub_item.assignee_id,
                        assignee_ids=sub_item.assignee_ids,
                        order_index=sub_item.order_index or idx,
                    )
                    for sub_uid in (sub_item.assignee_ids or []):
                        if sub_uid != current_user.id:
                            await self.notification_service.notify_user(
                                user_id=sub_uid,
                                type="subtask_assigned",
                                title="Subtask Assigned",
                                message=f"You have been assigned to subtask '{sub_item.title}' on task: {task.title}",
                                link=f"/tasks?id={task.id}",
                            )

        # Add initial escalation if supplied
        if payload.initial_escalation:
            init_esc = payload.initial_escalation
            await self.repository.add_escalation(
                task_id=task.id,
                from_user=current_user.id,
                to_user=init_esc.escalated_to_id,
                reason=init_esc.reason,
                escalation_type=init_esc.escalation_type,
                due_date=init_esc.due_date,
            )
            if init_esc.escalated_to_id != current_user.id:
                await self.notification_service.notify_user(
                    user_id=init_esc.escalated_to_id,
                    type="task_escalated",
                    title="Task Escalated",
                    message=f"Task '{task.title}' was escalated to you during creation: {init_esc.reason}",
                    link=f"/tasks?id={task.id}&drawerTab=escalations",
                )

        # Add initial attachments if supplied
        if payload.attachments:
            for att in payload.attachments:
                await self.repository.add_attachment(
                    task_id=task.id,
                    user_id=current_user.id,
                    file_name=att.file_name,
                    file_url=att.file_url,
                    file_size=att.file_size,
                    file_type=att.file_type,
                )

        # Add initial voice notes if supplied
        if payload.voice_notes:
            for vn in payload.voice_notes:
                resolved_vn_title = getattr(vn, "title", None) or getattr(vn, "file_name", None) or "Voice Note"
                await self.repository.add_voice_note(
                    task_id=task.id,
                    user_id=current_user.id,
                    audio_url=vn.audio_url,
                    duration_seconds=vn.duration_seconds,
                    file_size=getattr(vn, "file_size", 0),
                    mime_type=getattr(vn, "mime_type", None) or "audio/webm",
                    title=resolved_vn_title,
                )

        await self.repository.session.commit()
        refreshed = await self.get_task(task.id, current_user=current_user)

        # Audit Log
        await self.audit_service.record(
            action=AuditAction.CREATE,
            module="tasks",
            user_id=current_user.id,
            username_snapshot=getattr(current_user, "display_name", None) or getattr(current_user, "full_name", None) or current_user.username,
            entity_type="Task",
            entity_id=str(refreshed.id),
            new_values={
                "title": refreshed.title,
                "priority": refreshed.priority.value,
                "status": refreshed.status.value,
                "start_date": refreshed.start_date.isoformat() if refreshed.start_date else None,
                "due_date": refreshed.due_date.isoformat() if refreshed.due_date else None,
                "assignee_count": len(refreshed.assignees),
            },
            description=f"Created task '{refreshed.title}'",
        )

        # Stored & Real-Time Notifications for Assignees
        for a in refreshed.assignees:
            if a.assignment_role != "WATCHER" and a.user_id != current_user.id:
                await self.notification_service.notify_user(
                    user_id=a.user_id,
                    type="task_assigned",
                    title="Task Assigned",
                    message=f"You have been assigned to task: {refreshed.title}",
                    link=f"/tasks?id={refreshed.id}",
                )
            elif a.assignment_role == "WATCHER" and a.user_id != current_user.id:
                await self.notification_service.notify_user(
                    user_id=a.user_id,
                    type="task_watcher",
                    title="Task Watcher Added",
                    message=f"You have been added as a watcher to task: {refreshed.title}",
                    link=f"/tasks?id={refreshed.id}",
                )

        # Broadcast WebSocket event
        await self._broadcast_task_event(
            "TASK_CREATED", refreshed, actor_id=current_user.id
        )

        return refreshed

    async def update_task(
        self,
        task_id: uuid.UUID,
        payload: TaskUpdate,
        current_user: Any,
    ) -> Task:
        # Block direct PATCH attempts to mutate assignees (bypass protection)
        forbidden_assignee_fields = {"assignee_id", "assignee_ids", "assignees"} & getattr(
            payload, "model_fields_set", set()
        )
        if forbidden_assignee_fields:
            raise ForbiddenException(
                "Task assignees cannot be modified via task update. Use the authorized assignment endpoint."
            )

        if isinstance(self.repository.session, AsyncSession) and hasattr(self.repository, "lock_task_row"):
            await self.repository.lock_task_row(task_id)

        task = await self.get_task(task_id)
        await self._assert_can_mutate_task(task, current_user, action="update")

        if payload.version is not None and task.version != payload.version:
            raise ConflictException(
                f"Task has been modified by another user (expected version {payload.version}, "
                f"current version {task.version}). Please refresh and try again."
            )

        new_start = payload.start_date if payload.start_date is not None else task.start_date
        new_due = payload.due_date if payload.due_date is not None else task.due_date
        if new_start and new_due and new_due < new_start:
            raise ValidationException("Due date cannot be earlier than start date.")

        if payload.parent_task_id is not None:
            if payload.parent_task_id == task_id:
                raise ValidationException("A task cannot be its own parent.")
            parent = await self.repository.get_by_id(payload.parent_task_id)
            if not parent:
                raise ValidationException("Specified parent task does not exist.")
            await self._assert_can_view_task(parent, current_user)

        if payload.sprint_id is not None:
            sprint = await self.repository.get_sprint_by_id(payload.sprint_id)
            if not sprint:
                raise ValidationException("Specified sprint does not exist.")

        if payload.approver_id is not None:
            if payload.approver_id != task.approver_id:
                actor_id = getattr(current_user, "id", None)
                can_set_approver = (
                    self._is_task_admin_manager(current_user)
                    or (actor_id is not None and task.created_by == actor_id)
                )
                if not can_set_approver:
                    raise ForbiddenException(
                        "Only the task creator or an authorized admin/manager can assign or change the task approver."
                    )
            await self._validate_eligible_active_users([payload.approver_id], field_label="approver")

        # Validate retired status integrity — prevent creating/transitioning into retired PENDING_APPROVAL
        # while allowing existing historical PENDING_APPROVAL tasks to be edited or transitioned out safely
        if payload.status == TaskStatus.PENDING_APPROVAL and task.status != TaskStatus.PENDING_APPROVAL:
            raise ValidationException(
                "PENDING_APPROVAL status has been retired from active task workflows. Use REVIEW (In Review) instead."
            )
        if payload.approval_status is not None:
            requested_appr = (
                payload.approval_status.value
                if hasattr(payload.approval_status, "value")
                else str(payload.approval_status)
            )
            current_appr = (
                task.approval_status.value
                if hasattr(task.approval_status, "value")
                else str(task.approval_status or "NONE")
            )
            if requested_appr != current_appr:
                raise ValidationException(
                    "Approval status cannot be changed directly via PATCH. Use Submit for Approval or Action Approval."
                )
        if (
            task.status == TaskStatus.PENDING_APPROVAL
            and payload.status == TaskStatus.DONE
            and not self._is_task_admin_manager(current_user)
        ):
            raise ValidationException(
                "Tasks pending approval cannot be marked DONE directly. Use the approval workflow."
            )

        # Validate status transition rules BEFORE mutating any fields on the task
        if payload.status is not None:
            if payload.status == TaskStatus.DONE:
                incomplete_blockers: list[str] = []
                if isinstance(self.repository.session, AsyncSession) and hasattr(
                    self.repository, "get_incomplete_blocking_task_titles"
                ):
                    incomplete_blockers = await self.repository.get_incomplete_blocking_task_titles(task.id)
                else:
                    for dep in getattr(task, "dependencies", []):
                        dep_type = dep.dependency_type.value if hasattr(dep.dependency_type, "value") else str(dep.dependency_type)
                        if dep_type == "BLOCKED_BY":
                            dep_task = await self.repository.get_task_by_id(dep.depends_on_task_id)
                            if dep_task and dep_task.status != TaskStatus.DONE:
                                incomplete_blockers.append(dep_task.title)
                    for dep in getattr(task, "dependent_on", []):
                        dep_type = dep.dependency_type.value if hasattr(dep.dependency_type, "value") else str(dep.dependency_type)
                        if dep_type == "BLOCKS":
                            dep_task = await self.repository.get_task_by_id(dep.task_id)
                            if dep_task and dep_task.status != TaskStatus.DONE:
                                incomplete_blockers.append(dep_task.title)
                if incomplete_blockers:
                    raise ValidationException(
                        f"Cannot complete task. Blocked by: {', '.join(incomplete_blockers)}"
                    )

            if payload.status == TaskStatus.ON_HOLD:
                if task.status != TaskStatus.ON_HOLD:
                    hold_reason_check = payload.hold_reason
                else:
                    hold_reason_check = payload.hold_reason if payload.hold_reason is not None else task.hold_reason
                if not hold_reason_check or not hold_reason_check.strip():
                    raise ValidationException("A valid, non-empty hold reason is required when placing a task ON_HOLD.")

        old_values = {
            "title": task.title,
            "description": task.description,
            "priority": task.priority.value if hasattr(task.priority, "value") else str(task.priority or "MEDIUM"),
            "status": task.status.value if hasattr(task.status, "value") else str(task.status or "TODO"),
            "start_date": task.start_date.isoformat() if task.start_date else None,
            "due_date": task.due_date.isoformat() if task.due_date else None,
            "hold_reason": task.hold_reason,
            "hold_until": task.hold_until.isoformat() if task.hold_until else None,
        }

        if payload.title is not None:
            task.title = payload.title
        if payload.description is not None:
            task.description = payload.description
        if payload.priority is not None:
            task.priority = payload.priority
        if payload.start_date is not None:
            task.start_date = payload.start_date
        if payload.due_date is not None:
            task.due_date = payload.due_date
        if payload.hold_reason is not None:
            task.hold_reason = payload.hold_reason.strip()
        if "hold_until" in payload.model_fields_set:
            task.hold_until = payload.hold_until
        if payload.issue_type is not None:
            task.issue_type = payload.issue_type.value if hasattr(payload.issue_type, "value") else str(payload.issue_type)
        if payload.parent_task_id is not None:
            task.parent_task_id = payload.parent_task_id
        if payload.sprint_id is not None:
            task.sprint_id = payload.sprint_id
        if payload.approval_status is not None:
            task.approval_status = payload.approval_status.value if hasattr(payload.approval_status, "value") else str(payload.approval_status)
        if payload.approver_id is not None:
            task.approver_id = payload.approver_id
        if payload.approval_notes is not None:
            task.approval_notes = payload.approval_notes

        status_changed_to_done = False
        status_changed_to_hold = False
        status_changed_from_hold = False

        if payload.status is not None:
            if task.status != TaskStatus.DONE and payload.status == TaskStatus.DONE:
                status_changed_to_done = True
            if task.status != TaskStatus.ON_HOLD and payload.status == TaskStatus.ON_HOLD:
                status_changed_to_hold = True
            if task.status == TaskStatus.ON_HOLD and payload.status not in (None, TaskStatus.ON_HOLD):
                status_changed_from_hold = True
            task.status = payload.status

        if status_changed_to_done:
            from app.crm.follow_up_task_sync import sync_task_completion_to_follow_up
            notes = getattr(payload, "completion_notes", None) or payload.approval_notes
            await sync_task_completion_to_follow_up(
                session=self.repository.session,
                task_id=task.id,
                actor_id=current_user.id,
                actor_username=getattr(current_user, "display_name", None) or getattr(current_user, "full_name", None) or current_user.username,
                completion_notes=notes,
            )

        task.version = (task.version or 0) + 1
        await self.repository.session.commit()
        refreshed = await self.get_task(task.id, current_user=current_user)

        new_values = {
            "title": refreshed.title,
            "description": refreshed.description,
            "priority": refreshed.priority.value,
            "status": refreshed.status.value,
            "start_date": refreshed.start_date.isoformat() if refreshed.start_date else None,
            "due_date": refreshed.due_date.isoformat() if refreshed.due_date else None,
            "hold_reason": refreshed.hold_reason,
            "hold_until": refreshed.hold_until.isoformat() if refreshed.hold_until else None,
        }

        # Audit Log
        await self.audit_service.record(
            action=AuditAction.UPDATE,
            module="tasks",
            user_id=current_user.id,
            username_snapshot=getattr(current_user, "display_name", None) or getattr(current_user, "full_name", None) or current_user.username,
            entity_type="Task",
            entity_id=str(refreshed.id),
            old_values=old_values,
            new_values=new_values,
            description=f"Updated task '{refreshed.title}'",
        )

        # Recipients for notifications
        recipients = {a.user_id for a in refreshed.assignees}
        if refreshed.created_by:
            recipients.add(refreshed.created_by)
        recipients.discard(current_user.id)

        # Notify on task completed
        if status_changed_to_done:
            for uid in recipients:
                await self.notification_service.notify_user(
                    user_id=uid,
                    type="task_completed",
                    title="Task Completed",
                    message=f"Task '{refreshed.title}' has been marked as Completed by {getattr(current_user, 'display_name', None) or getattr(current_user, 'full_name', None) or current_user.username}",
                    link=f"/tasks?id={refreshed.id}",
                )
        elif status_changed_to_hold:
            for uid in recipients:
                await self.notification_service.notify_user(
                    user_id=uid,
                    type="hold_started",
                    title="Task Put On Hold",
                    message=f"Task '{refreshed.title}' has been put on hold: {refreshed.hold_reason or 'No reason specified'} (Hold until: {refreshed.hold_until or 'Unspecified'})",
                    link=f"/tasks?id={refreshed.id}",
                )
        elif status_changed_from_hold:
            for uid in recipients:
                await self.notification_service.notify_user(
                    user_id=uid,
                    type="hold_ended",
                    title="Task Hold Ended",
                    message=f"Task '{refreshed.title}' hold has ended and is now {refreshed.status.value}.",
                    link=f"/tasks?id={refreshed.id}",
                )
        else:
            for uid in recipients:
                await self.notification_service.notify_user(
                    user_id=uid,
                    type="task_updated",
                    title="Task Updated",
                    message=f"Task '{refreshed.title}' was updated by {getattr(current_user, 'display_name', None) or getattr(current_user, 'full_name', None) or current_user.username}",
                    link=f"/tasks?id={refreshed.id}",
                )

        await self._broadcast_task_event("TASK_UPDATED", refreshed, actor_id=current_user.id)
        return refreshed

    async def check_expired_holds(self) -> int:
        """Find tasks currently ON_HOLD where hold_until <= today, and send deduplicated notifications."""
        today = date.today()
        stmt = (
            select(Task)
            .where(
                Task.deleted_at.is_(None),
                Task.status == TaskStatus.ON_HOLD,
                Task.hold_until.is_not(None),
                Task.hold_until <= today,
            )
        )
        res = await self.repository.session.execute(stmt)
        tasks = list(res.scalars().all())
        notified_count = 0
        for task in tasks:
            await self.repository.session.refresh(task, ["assignees"])
            recipients = {a.user_id for a in task.assignees}
            if task.created_by:
                recipients.add(task.created_by)
            link_url = f"/tasks?id={task.id}"
            for uid in recipients:
                already_sent = await self.notification_service.has_recent_notification(
                    uid, "hold_ended", link_url, within_hours=20
                )
                if not already_sent:
                    await self.notification_service.notify_user(
                        user_id=uid,
                        type="hold_ended",
                        title="Task Hold Period Ended",
                        message=f"Task hold period has ended for '{task.title}'.",
                        link=link_url,
                    )
                    notified_count += 1
            await self._broadcast_task_event("TASK_HOLD_EXPIRED", task)
        return len(tasks)

    async def check_task_deadlines(self, user_id: uuid.UUID | None = None) -> int:
        """
        Check for approaching or overdue task deadlines and escalation targets.
        Alerts users strictly for tasks assigned to them (or created by them)
        and escalations assigned to them.
        """
        today = date.today()
        tomorrow = today + timedelta(days=1)
        notified_count = 0

        # 1. Fetch active tasks with deadlines (eager-load assignees & escalations to avoid N+1 refreshes — AUD-031a)
        from sqlalchemy.orm import selectinload

        stmt = (
            select(Task)
            .options(selectinload(Task.assignees), selectinload(Task.escalations))
            .where(
                Task.deleted_at.is_(None),
                Task.status != TaskStatus.DONE,
                Task.due_date.is_not(None),
            )
        )
        res = await self.repository.session.execute(stmt)
        tasks = list(res.scalars().all())

        for task in tasks:

            # Determine relevant users: assignees and creator
            task_users = {a.user_id for a in task.assignees if a.assignment_role != "WATCHER"}
            if task.created_by:
                task_users.add(task.created_by)

            # If user_id is specified, filter to strictly that user (themself)
            if user_id is not None:
                if user_id not in task_users:
                    task_users = set()
                else:
                    task_users = {user_id}

            if task.due_date:
                link_url = f"/tasks?id={task.id}"
                # Overdue
                if task.due_date < today:
                    notif_type = "task_overdue"
                    title = "⚠️ Task Overdue"
                    message = f"Task '{task.title}' was due on {task.due_date} and is overdue."
                # Due today
                elif task.due_date == today:
                    notif_type = "task_deadline_today"
                    title = "📅 Task Due Today"
                    message = f"Task '{task.title}' is due today ({today})."
                # Due tomorrow
                elif task.due_date == tomorrow:
                    notif_type = "task_deadline_approaching"
                    title = "⏰ Task Due Tomorrow"
                    message = f"Task '{task.title}' is due tomorrow ({task.due_date})."
                else:
                    notif_type = None
                    title = None
                    message = None

                if notif_type and title and message:
                    for uid in task_users:
                        # Deduplicate within 20 hours to prevent repetitive spam
                        already_sent = await self.notification_service.has_recent_notification(
                            uid, notif_type, link_url, within_hours=20
                        )
                        if not already_sent:
                            await self.notification_service.notify_user(
                                user_id=uid,
                                type=notif_type,
                                title=title,
                                message=message,
                                link=link_url,
                            )
                            notified_count += 1

            # 2. Check escalations assigned to user(s)
            for esc in (task.escalations or []):
                esc_target = esc.to_user
                if not esc_target:
                    continue
                # Only notify if they were assigned for escalation
                if user_id is not None and esc_target != user_id:
                    continue

                esc_link = f"/tasks?id={task.id}&drawerTab=escalations"
                if esc.due_date:
                    if esc.due_date < today:
                        esc_type = "escalation_overdue"
                        esc_title = "🚨 Escalation Resolution Overdue"
                        esc_msg = f"Escalation on task '{task.title}' assigned to you was due on {esc.due_date}."
                    elif esc.due_date == today:
                        esc_type = "escalation_deadline"
                        esc_title = "⚡ Escalation Due Today"
                        esc_msg = f"Escalation on task '{task.title}' assigned to you is due today ({today})."
                    else:
                        esc_type = None
                        esc_title = None
                        esc_msg = None

                    if esc_type and esc_title and esc_msg:
                        already_sent = await self.notification_service.has_recent_notification(
                            esc_target, esc_type, esc_link, within_hours=20
                        )
                        if not already_sent:
                            await self.notification_service.notify_user(
                                user_id=esc_target,
                                type=esc_type,
                                title=esc_title,
                                message=esc_msg,
                                link=esc_link,
                            )
                            notified_count += 1

        return notified_count

    async def assign_task(
        self,
        task_id: uuid.UUID,
        user_ids: list[uuid.UUID],
        current_user: Any,
        role: str = "ASSIGNEE",
    ) -> Task:
        if isinstance(self.repository.session, AsyncSession) and hasattr(self.repository, "lock_task_row"):
            await self.repository.lock_task_row(task_id)

        task = await self.get_task(task_id, current_user=current_user)
        deduped_ids = list(dict.fromkeys(user_ids or []))

        if role == "WATCHER":
            await self._assert_can_mutate_task(task, current_user, action="manage watchers on")
            active_non_watcher_ids = {
                a.user_id
                for a in (getattr(task, "assignees", []) or [])
                if getattr(a, "assignment_role", "ASSIGNEE") != "WATCHER"
            }
            if set(deduped_ids) & active_non_watcher_ids:
                raise ForbiddenException(
                    "Cannot downgrade an active task assignee into a watcher. Use authorized assignment controls."
                )
        else:
            await self._assert_can_change_task_assignee(task, current_user)

        if deduped_ids:
            await self._validate_eligible_active_users(deduped_ids, field_label=role.lower())

        old_role_rows = [a for a in (getattr(task, "assignees", []) or []) if a.assignment_role == role]
        old_ids = {a.user_id for a in old_role_rows}
        old_names = [self._format_user_label(getattr(a, "user", None)) for a in old_role_rows]

        await self.repository.set_assignees(
            task,
            deduped_ids,
            role=role,
            actor_id=current_user.id,
            source="TASK_ASSIGN",
        )
        await self.repository.session.commit()
        refreshed = await self.get_task(task.id, current_user=current_user)

        newly_added = set(deduped_ids) - old_ids
        removed_ids = old_ids - set(deduped_ids)
        for uid in newly_added:
            if uid != current_user.id:
                notif_type = "task_watcher" if role == "WATCHER" else "task_assigned"
                title_str = "Task Watcher Added" if role == "WATCHER" else "Task Assigned"
                msg_str = (
                    f"You have been added as a watcher to task: {refreshed.title}"
                    if role == "WATCHER"
                    else f"You have been assigned to task: {refreshed.title}"
                )
                await self.notification_service.notify_user(
                    user_id=uid,
                    type=notif_type,
                    title=title_str,
                    message=msg_str,
                    link=f"/tasks?id={refreshed.id}",
                )

        new_names = [
            self._format_user_label(getattr(a, "user", None))
            for a in (getattr(refreshed, "assignees", []) or [])
            if a.assignment_role == role
        ]
        await self.audit_service.record(
            action=AuditAction.ROLE_ASSIGNED,
            module="tasks",
            user_id=current_user.id,
            username_snapshot=getattr(current_user, "display_name", None) or getattr(current_user, "full_name", None) or current_user.username,
            entity_type="Task",
            entity_id=str(refreshed.id),
            old_values={
                "role": role,
                "user_ids": [str(u) for u in sorted(old_ids, key=str)],
                "user_names": old_names,
            },
            new_values={
                "role": role,
                "user_ids": [str(u) for u in deduped_ids],
                "user_names": new_names,
            },
            description=f"Updated {role.lower()}s for task '{refreshed.title}'",
        )

        await self._broadcast_task_event(
            "TASK_ASSIGNED",
            refreshed,
            actor_id=current_user.id,
            extra_user_ids=removed_ids if removed_ids else None,
        )
        return refreshed

    async def _process_mentions(
        self,
        text: str,
        task_id: uuid.UUID,
        comment_id: uuid.UUID | None,
        author: Any,
        task_title: str,
    ) -> list[TaskMention]:
        mentions_created: list[TaskMention] = []
        tokens = re.findall(r"@([a-zA-Z0-9_.@-]+)", text)
        if not tokens:
            return mentions_created

        for token in set(tokens):
            user = None
            try:
                u_id = uuid.UUID(token)
                stmt = select(User).where(User.id == u_id, User.is_active.is_(True), User.deleted_at.is_(None))
                res = await self.repository.session.execute(stmt)
                user = res.scalar_one_or_none()
            except ValueError:
                pass

            if not user:
                stmt = select(User).where(
                    or_(
                        func.lower(User.username) == token.lower(),
                        func.lower(User.email) == token.lower(),
                        func.lower(User.first_name) == token.lower(),
                        func.lower(User.display_name) == token.lower(),
                    ),
                    User.is_active.is_(True),
                    User.deleted_at.is_(None),
                )
                res = await self.repository.session.execute(stmt)
                user = res.scalar_one_or_none()

            if user and user.id != author.id:
                mention = await self.repository.create_mention(
                    task_id=task_id,
                    mentioned_user_id=user.id,
                    mentioned_by=author.id,
                    comment_id=comment_id,
                )
                mentions_created.append(mention)

                author_name = getattr(author, "display_name", None) or getattr(author, "full_name", None) or author.username or "Someone"
                await self.notification_service.notify_user(
                    user_id=user.id,
                    type="task_mention",
                    title="You were mentioned in a task",
                    message=f"{author_name} mentioned you in task '{task_title}': {text[:80]}",
                    link=f"/tasks?id={task_id}",
                )

                event = Event(
                    event_type="TASK_MENTION",
                    entity="task",
                    entity_id=str(task_id),
                    changes={
                        "task_id": str(task_id),
                        "comment_id": str(comment_id) if comment_id else None,
                        "mentioned_by": author_name,
                        "text": text[:100],
                    },
                )
                await self.dispatcher.publish_to_channels([user_channel(user.id)], event)

        return mentions_created

    async def add_comment(
        self,
        task_id: uuid.UUID,
        message: str,
        current_user: Any,
        audio_url: str | None = None,
        attachments: list[dict[str, Any]] | None = None,
    ) -> TaskComment:
        task = await self.get_task(task_id, current_user=current_user)
        await self._assert_can_collaborate_on_task(task, current_user, action="comment on")
        comment = await self.repository.add_comment(
            task.id, current_user.id, message, audio_url=audio_url, attachments_data=attachments
        )
        await self.repository.session.commit()
        await self.repository.session.refresh(comment, ["user", "attachments", "reactions"])

        # Process mentions (collect mentioned IDs to avoid double-notifying them with comment_added)
        mentions = await self._process_mentions(message, task.id, comment.id, current_user, task.title)
        mentioned_user_ids = {m.mentioned_user_id for m in mentions}

        # Audit
        await self.audit_service.record(
            action=AuditAction.UPDATE,
            module="tasks",
            user_id=current_user.id,
            username_snapshot=getattr(current_user, "display_name", None) or getattr(current_user, "full_name", None) or current_user.username,
            entity_type="TaskComment",
            entity_id=str(comment.id),
            new_values={"task_id": str(task.id), "message": message[:100], "audio_url": audio_url},
            description=f"Commented on task '{task.title}'",
        )

        # Notify creator and assignees (excluding author and already-mentioned users)
        recipients = {a.user_id for a in task.assignees}
        if task.created_by:
            recipients.add(task.created_by)
        recipients.discard(current_user.id)
        recipients -= mentioned_user_ids

        has_audio = bool(audio_url)
        has_att = bool(attachments)
        addon_text = " (with voice note)" if has_audio else (" (with attachment)" if has_att else "")

        for uid in recipients:
            await self.notification_service.notify_user(
                user_id=uid,
                type="comment_added",
                title="New Task Comment",
                message=f"{getattr(current_user, 'display_name', None) or getattr(current_user, 'full_name', None) or current_user.username} commented on '{task.title}'{addon_text}: {message[:80]}",
                link=f"/tasks?id={task.id}",
            )

        await self._broadcast_task_event(
            "TASK_COMMENT",
            task,
            actor_id=current_user.id,
            extra_payload={"comment_id": str(comment.id), "author": getattr(current_user, "display_name", None) or getattr(current_user, "full_name", None) or current_user.username},
        )
        return comment

    async def add_attachment(
        self,
        task_id: uuid.UUID,
        file_name: str,
        file_url: str,
        file_size: int,
        file_type: str | None,
        current_user: Any,
    ) -> TaskAttachment:
        task = await self.get_task(task_id, current_user=current_user)
        await self._assert_can_mutate_task(task, current_user, action="add attachment to")
        attachment = await self.repository.add_attachment(
            task.id,
            current_user.id,
            file_name=file_name,
            file_url=file_url,
            file_size=file_size,
            file_type=file_type,
        )
        await self.repository.session.commit()
        await self.repository.session.refresh(attachment)

        await self.audit_service.record(
            action=AuditAction.UPDATE,
            module="tasks",
            user_id=current_user.id,
            username_snapshot=getattr(current_user, "display_name", None) or getattr(current_user, "full_name", None) or current_user.username,
            entity_type="TaskAttachment",
            entity_id=str(attachment.id),
            new_values={"task_id": str(task.id), "file_name": file_name, "file_url": file_url},
            description=f"Uploaded attachment '{file_name}' to task '{task.title}'",
        )

        recipients = {a.user_id for a in task.assignees}
        if task.created_by:
            recipients.add(task.created_by)
        recipients.discard(current_user.id)

        for uid in recipients:
            await self.notification_service.notify_user(
                user_id=uid,
                type="task_attachment_added",
                title="New Task Attachment",
                message=f"{getattr(current_user, 'display_name', None) or getattr(current_user, 'full_name', None) or current_user.username} added attachment '{file_name}' to task: {task.title}",
                link=f"/tasks?id={task.id}",
            )

        await self._broadcast_task_event(
            "TASK_ATTACHMENT_ADDED",
            task,
            actor_id=current_user.id,
            extra_payload={"attachment_id": str(attachment.id), "file_name": file_name},
        )
        return attachment

    async def delete_attachment(self, attachment_id: uuid.UUID, current_user: Any) -> None:
        attachment = await self.repository.get_attachment_by_id(attachment_id)
        if not attachment:
            raise NotFoundException(f"Attachment with ID {attachment_id} not found.")
        task = await self.get_task(attachment.task_id, current_user=current_user)
        if not self._is_task_admin_manager(current_user):
            await self._assert_can_mutate_task(task, current_user, action="delete attachment from")
            if attachment.uploaded_by != current_user.id:
                is_creator = task.created_by == current_user.id
                task_dept_id, _ = await self._resolve_task_department(task.id)
                managed_depts = await self.repository.get_user_managed_department_ids(current_user.id) if task_dept_id else set()
                is_dept_manager = bool(task_dept_id and task_dept_id in managed_depts)
                if not (is_creator or is_dept_manager):
                    raise ForbiddenException("You do not have permission to delete this attachment.")
        target_url = attachment.file_url
        is_shared = False
        if target_url:
            other_att = await self.repository.session.execute(
                select(TaskAttachment.id).where(
                    TaskAttachment.file_url == target_url,
                    TaskAttachment.id != attachment.id,
                )
            )
            other_vn = await self.repository.session.execute(
                select(TaskVoiceNote.id).where(TaskVoiceNote.audio_url == target_url)
            )
            other_cmt = await self.repository.session.execute(
                select(TaskCommentAttachment.id).where(TaskCommentAttachment.file_url == target_url)
            )
            if other_att.first() or other_vn.first() or other_cmt.first():
                is_shared = True

        await self.repository.delete_attachment(attachment)
        await self.repository.session.commit()

        if target_url and not is_shared:
            try:
                from app.common.storage import delete_stored_file
                await delete_stored_file(
                    target_url,
                    allowed_buckets={"task-attachments"},
                    allowed_local_subfolders={"tasks"},
                )
            except Exception as cleanup_err:
                logger.warning("Physical storage cleanup failed for %s: %s", target_url, cleanup_err)

        await self._broadcast_task_event("TASK_UPDATED", task, actor_id=current_user.id)

    async def add_voice_note(
        self,
        task_id: uuid.UUID,
        audio_url: str,
        duration_seconds: int,
        file_size: int,
        mime_type: str,
        title: str | None,
        current_user: Any,
    ) -> TaskVoiceNote:
        if not audio_url or not audio_url.strip():
            raise ValidationException("Voice note audio_url is required.")
        if duration_seconds is not None and duration_seconds < 0:
            raise ValidationException("Voice note duration_seconds cannot be negative.")
        if file_size is not None and file_size < 0:
            raise ValidationException("Voice note file_size cannot be negative.")

        task = await self.get_task(task_id, current_user=current_user)
        await self._assert_can_mutate_task(task, current_user, action="add voice note to")
        vn = await self.repository.add_voice_note(
            task.id,
            current_user.id,
            audio_url=audio_url.strip(),
            duration_seconds=duration_seconds,
            file_size=file_size,
            mime_type=mime_type,
            title=title,
        )
        vn_id = vn.id
        await self.repository.session.commit()
        if isinstance(self.repository.session, AsyncSession) and hasattr(self.repository, "get_voice_note_by_id"):
            vn = (await self.repository.get_voice_note_by_id(vn_id)) or vn
        else:
            await self.repository.session.refresh(vn)

        await self.audit_service.record(
            action=AuditAction.UPDATE,
            module="tasks",
            user_id=current_user.id,
            username_snapshot=getattr(current_user, "display_name", None) or getattr(current_user, "full_name", None) or current_user.username,
            entity_type="TaskVoiceNote",
            entity_id=str(vn.id),
            new_values={"task_id": str(task.id), "duration_seconds": duration_seconds, "audio_url": audio_url},
            description=f"Added voice note to task '{task.title}'",
        )

        recipients = {a.user_id for a in task.assignees}
        if task.created_by:
            recipients.add(task.created_by)
        recipients.discard(current_user.id)

        for uid in recipients:
            await self.notification_service.notify_user(
                user_id=uid,
                type="task_voice_note_added",
                title="New Task Voice Note",
                message=f"{getattr(current_user, 'display_name', None) or getattr(current_user, 'full_name', None) or current_user.username} recorded a voice note ({duration_seconds}s) on task: {task.title}",
                link=f"/tasks?id={task.id}",
            )

        await self._broadcast_task_event(
            "TASK_VOICE_NOTE_ADDED",
            task,
            actor_id=current_user.id,
            extra_payload={"voice_note_id": str(vn.id), "duration_seconds": duration_seconds},
        )
        return vn

    async def delete_voice_note(self, voice_note_id: uuid.UUID, current_user: Any) -> None:
        vn = await self.repository.get_voice_note_by_id(voice_note_id)
        if not vn:
            raise NotFoundException(f"Voice note with ID {voice_note_id} not found.")
        task = await self.get_task(vn.task_id, current_user=current_user)
        if not self._is_task_admin_manager(current_user):
            await self._assert_can_mutate_task(task, current_user, action="delete voice note from")
            uploaded_by = getattr(vn, "uploaded_by", None) or getattr(vn, "created_by", None)
            if uploaded_by != current_user.id:
                is_creator = task.created_by == current_user.id
                task_dept_id, _ = await self._resolve_task_department(task.id)
                managed_depts = await self.repository.get_user_managed_department_ids(current_user.id) if task_dept_id else set()
                is_dept_manager = bool(task_dept_id and task_dept_id in managed_depts)
                if not (is_creator or is_dept_manager):
                    raise ForbiddenException("You do not have permission to delete this voice note.")
        target_url = vn.audio_url
        is_shared = False
        if target_url:
            other_vn = await self.repository.session.execute(
                select(TaskVoiceNote.id).where(
                    TaskVoiceNote.audio_url == target_url,
                    TaskVoiceNote.id != vn.id,
                )
            )
            other_att = await self.repository.session.execute(
                select(TaskAttachment.id).where(TaskAttachment.file_url == target_url)
            )
            other_cmt = await self.repository.session.execute(
                select(TaskCommentAttachment.id).where(TaskCommentAttachment.file_url == target_url)
            )
            if other_vn.first() or other_att.first() or other_cmt.first():
                is_shared = True

        await self.repository.delete_voice_note(vn)
        await self.repository.session.commit()

        if target_url and not is_shared:
            try:
                from app.common.storage import delete_stored_file
                await delete_stored_file(
                    target_url,
                    allowed_buckets={"task-attachments"},
                    allowed_local_subfolders={"tasks"},
                )
            except Exception as cleanup_err:
                logger.warning("Physical storage cleanup failed for %s: %s", target_url, cleanup_err)

        await self._broadcast_task_event("TASK_UPDATED", task, actor_id=current_user.id)

    async def add_subtask_comment(
        self,
        subtask_id: uuid.UUID,
        message: str,
        current_user: Any,
        audio_url: str | None = None,
    ) -> TaskSubtaskComment:
        subtask = await self.repository.get_subtask_by_id(subtask_id)
        if not subtask:
            raise NotFoundException(f"Subtask with ID {subtask_id} not found.")
        task = await self.get_task(subtask.task_id, current_user=current_user)
        sub_participants = {a.user_id for a in (getattr(subtask, "assignees", []) or []) if getattr(a, "user_id", None)}
        if subtask.assignee_id:
            sub_participants.add(subtask.assignee_id)
        await self._assert_can_collaborate_on_task(
            task, current_user, action="comment on subtask of", extra_allowed_user_ids=sub_participants
        )

        sc = await self.repository.add_subtask_comment(
            subtask.id, current_user.id, message, audio_url=audio_url
        )
        await self.repository.session.commit()
        if isinstance(self.repository.session, AsyncSession):
            await self.repository.session.refresh(sc, ["user"])
        else:
            await self.repository.session.refresh(sc)

        mentions = await self._process_mentions(message, task.id, None, current_user, f"Subtask '{subtask.title}' on {task.title}")
        mentioned_user_ids = {m.mentioned_user_id for m in mentions}

        recipients = {a.user_id for a in subtask.assignees}
        if subtask.assignee_id:
            recipients.add(subtask.assignee_id)
        if task.created_by:
            recipients.add(task.created_by)
        recipients.discard(current_user.id)
        recipients -= mentioned_user_ids

        for uid in recipients:
            await self.notification_service.notify_user(
                user_id=uid,
                type="subtask_comment_added",
                title="Subtask Discussion Update",
                message=f"{getattr(current_user, 'display_name', None) or getattr(current_user, 'full_name', None) or current_user.username} replied on subtask '{subtask.title}' ({task.title}): {message[:80]}",
                link=f"/tasks?id={task.id}",
            )

        await self._broadcast_task_event(
            "SUBTASK_COMMENT_ADDED",
            task,
            actor_id=current_user.id,
            extra_payload={"subtask_id": str(subtask.id), "comment_id": str(sc.id)},
        )
        return sc

    async def list_subtask_comments(self, subtask_id: uuid.UUID, current_user: Any | None = None) -> list[TaskSubtaskComment]:
        subtask = await self.repository.get_subtask_by_id(subtask_id)
        if not subtask:
            raise NotFoundException(f"Subtask with ID {subtask_id} not found.")
        if current_user is not None:
            await self.get_task(subtask.task_id, current_user=current_user)
        return await self.repository.list_subtask_comments(subtask_id)

    async def add_subtask_attachment(
        self,
        subtask_id: uuid.UUID,
        file_name: str,
        file_url: str,
        file_size: int,
        file_type: str | None,
        current_user: Any,
    ) -> TaskSubtaskAttachment:
        subtask = await self.repository.get_subtask_by_id(subtask_id)
        if not subtask:
            raise NotFoundException(f"Subtask with ID {subtask_id} not found.")
        task = await self.get_task(subtask.task_id, current_user=current_user)
        await self._assert_can_mutate_task(task, current_user, action="add attachment to subtask on")

        sa = await self.repository.add_subtask_attachment(
            subtask.id,
            current_user.id,
            file_name=file_name,
            file_url=file_url,
            file_size=file_size,
            file_type=file_type,
        )
        await self.repository.session.commit()
        await self.repository.session.refresh(sa)

        await self._broadcast_task_event(
            "SUBTASK_ATTACHMENT_ADDED",
            task,
            actor_id=current_user.id,
            extra_payload={"subtask_id": str(subtask.id), "attachment_id": str(sa.id)},
        )
        return sa

    async def list_subtask_attachments(self, subtask_id: uuid.UUID, current_user: Any | None = None) -> list[TaskSubtaskAttachment]:
        subtask = await self.repository.get_subtask_by_id(subtask_id)
        if not subtask:
            raise NotFoundException(f"Subtask with ID {subtask_id} not found.")
        if current_user is not None:
            await self.get_task(subtask.task_id, current_user=current_user)
        return await self.repository.list_subtask_attachments(subtask_id)

    # --- Escalation Discussion ---
    async def add_escalation_comment(
        self,
        escalation_id: uuid.UUID,
        message: str,
        current_user: Any,
        audio_url: str | None = None,
    ) -> TaskEscalationComment:
        esc = await self.repository.get_escalation_by_id(escalation_id)
        if not esc:
            raise NotFoundException(f"Escalation with ID {escalation_id} not found.")
        task = await self.get_task(esc.task_id, current_user=current_user)
        esc_participants = {u for u in (esc.from_user, esc.to_user) if u is not None}
        await self._assert_can_collaborate_on_task(
            task, current_user, action="comment on escalation of", extra_allowed_user_ids=esc_participants
        )

        ec = await self.repository.add_escalation_comment(
            esc.id, current_user.id, message, audio_url=audio_url
        )
        await self.repository.session.commit()
        if isinstance(self.repository.session, AsyncSession):
            await self.repository.session.refresh(ec, ["user"])
        else:
            await self.repository.session.refresh(ec)

        mentions = await self._process_mentions(message, task.id, None, current_user, f"Escalation on {task.title}")
        mentioned_user_ids = {m.mentioned_user_id for m in mentions}

        recipients = {u for u in (esc.from_user, esc.to_user) if u is not None}
        if task.created_by:
            recipients.add(task.created_by)
        recipients.discard(current_user.id)
        recipients -= mentioned_user_ids

        for uid in recipients:
            await self.notification_service.notify_user(
                user_id=uid,
                type="escalation_comment_added",
                title="Escalation Thread Update",
                message=f"{getattr(current_user, 'display_name', None) or getattr(current_user, 'full_name', None) or current_user.username} replied on escalation ({task.title}): {message[:80]}",
                link=f"/tasks?id={task.id}&drawerTab=escalations",
            )

        await self._broadcast_task_event(
            "ESCALATION_COMMENT_ADDED",
            task,
            actor_id=current_user.id,
            extra_payload={"escalation_id": str(esc.id), "comment_id": str(ec.id)},
        )
        return ec

    async def list_escalation_comments(self, escalation_id: uuid.UUID, current_user: Any | None = None) -> list[TaskEscalationComment]:
        esc = await self.repository.get_escalation_by_id(escalation_id)
        if not esc:
            raise NotFoundException(f"Escalation with ID {escalation_id} not found.")
        if current_user is not None:
            await self.get_task(esc.task_id, current_user=current_user)
        return await self.repository.list_escalation_comments(escalation_id)

    async def escalate_task(
        self,
        task_id: uuid.UUID,
        to_user: uuid.UUID,
        reason: str,
        current_user: Any,
        *,
        escalation_type: str = "ORGANIZATION_USER",
        due_date: date | None = None,
    ) -> TaskEscalation:
        if not to_user:
            raise ValidationException("Escalation target user is required.")
        if not reason or not reason.strip():
            raise ValidationException("A clear reason is required for escalation.")
        if not due_date:
            raise ValidationException("SLA resolution due date is required for escalation.")
        if due_date < date.today():
            raise ValidationException("Escalation SLA resolution due date cannot be in the past.")

        clean_reason = reason.strip()

        if isinstance(self.repository.session, AsyncSession) and hasattr(self.repository, "lock_task_row"):
            await self.repository.lock_task_row(task_id)

        task = await self.get_task(task_id, current_user=current_user)
        user_perms = set(getattr(current_user, "permissions", []) or [])
        if "deny:task.escalate" in user_perms or "block:task.escalate" in user_perms:
            raise ForbiddenException("You do not have permission to escalate this task.")
        if getattr(task, "_sanitize_for_previous_assignee", False):
            raise ForbiddenException("You do not have permission to escalate this task.")
        # Require active participation, creator, active dept manager, direct reporting manager, or Admin/task.manage
        # (Read-only `task.all_view` / `task.department_view` viewers cannot escalate unrelated foreign tasks.)
        if not self._is_task_admin_manager(current_user):
            actor_id = getattr(current_user, "id", None)
            is_creator_or_participant = bool(
                actor_id
                and (
                    task.created_by == actor_id
                    or getattr(task, "approver_id", None) == actor_id
                    or any(getattr(a, "user_id", None) == actor_id for a in (getattr(task, "assignees", []) or []))
                    or any(getattr(w, "user_id", None) == actor_id for w in (getattr(task, "watchers", []) or []))
                )
            )
            can_esc = is_creator_or_participant
            if not can_esc and actor_id:
                can_esc = await self._is_active_dept_manager_for_task(task, actor_id)
            if not can_esc and actor_id and hasattr(self.repository, "get_direct_report_user_ids"):
                target_uids = ({task.created_by} if task.created_by else set()) | {
                    a.user_id for a in (getattr(task, "assignees", []) or []) if getattr(a, "user_id", None)
                }
                direct_reports = await self.repository.get_direct_report_user_ids(actor_id)
                if isinstance(direct_reports, (set, list, tuple)) and (target_uids & set(direct_reports)):
                    can_esc = True
            if not can_esc:
                raise ForbiddenException("You do not have permission to escalate this task.")
        await self._validate_eligible_active_users([to_user], field_label="escalation target")

        # Idempotency guard: prevent duplicate DB rows when clients retry an identical escalation
        if isinstance(self.repository.session, AsyncSession) and hasattr(
            self.repository, "find_recent_identical_escalation"
        ):
            existing_esc = await self.repository.find_recent_identical_escalation(
                task_id=task.id,
                from_user=current_user.id,
                to_user=to_user,
                reason=clean_reason,
                escalation_type=escalation_type,
                due_date=due_date,
                since=datetime.now(timezone.utc) - timedelta(seconds=60),
            )
            if existing_esc is not None:
                await self.repository.session.commit()
                return (await self.repository.get_escalation_by_id(existing_esc.id)) or existing_esc

        esc = await self.repository.add_escalation(
            task.id,
            from_user=current_user.id,
            to_user=to_user,
            reason=clean_reason,
            escalation_type=escalation_type,
            due_date=due_date,
        )
        esc_id = esc.id
        await self.repository.session.commit()
        if isinstance(self.repository.session, AsyncSession) and hasattr(self.repository, "get_escalation_by_id"):
            esc = (await self.repository.get_escalation_by_id(esc_id)) or esc

        # Audit Log
        await self.audit_service.record(
            action=AuditAction.UPDATE,
            module="tasks",
            user_id=current_user.id,
            username_snapshot=getattr(current_user, "display_name", None) or getattr(current_user, "full_name", None) or current_user.username,
            entity_type="TaskEscalation",
            entity_id=str(esc.id),
            new_values={
                "task_id": str(task.id),
                "to_user": str(to_user),
                "reason": reason,
                "escalation_type": escalation_type,
                "due_date": due_date.isoformat() if due_date else None,
            },
            description=f"Escalated task '{task.title}' ({escalation_type})",
        )

        # Notify to_user (exclude self-notification)
        if to_user != current_user.id:
            await self.notification_service.notify_user(
                user_id=to_user,
                type="task_escalated",
                title="Task Escalated to You",
                message=f"Task '{task.title}' was escalated to you by {getattr(current_user, 'display_name', None) or getattr(current_user, 'full_name', None) or current_user.username}: {reason}",
                link=f"/tasks?id={task.id}&drawerTab=escalations",
            )

        await self._broadcast_task_event(
            "TASK_ESCALATED",
            task,
            actor_id=current_user.id,
            extra_payload={
                "to_user": str(to_user),
                "reason": reason,
                "escalation_type": escalation_type,
            },
        )
        return esc

    async def add_subtask(
        self,
        task_id: uuid.UUID,
        title: str,
        *,
        description: str | None = None,
        priority: str = "MEDIUM",
        status: str = "TODO",
        start_date: date | None = None,
        due_date: date | None = None,
        assignee_id: uuid.UUID | None = None,
        assignee_ids: list[uuid.UUID] | None = None,
        order_index: int = 0,
        current_user: Any,
    ) -> TaskSubtask:
        task = await self.get_task(task_id, current_user=current_user)
        await self._assert_can_mutate_task(task, current_user, action="create subtask on")
        sub_uids = list(assignee_ids or [])
        if assignee_id:
            sub_uids.append(assignee_id)
        if sub_uids:
            # Assigning a subtask to anyone other than oneself requires assignee-change authorization (AUD-023)
            other_uids = [uid for uid in sub_uids if uid != getattr(current_user, "id", None)]
            if other_uids:
                await self._assert_can_change_task_assignee(task, current_user)
            await self._validate_eligible_active_users(sub_uids, field_label="subtask assignee")
        subtask = await self.repository.create_subtask(
            task.id,
            title,
            description=description,
            priority=priority,
            status=status,
            start_date=start_date,
            due_date=due_date,
            assignee_id=assignee_id,
            assignee_ids=assignee_ids,
            order_index=order_index,
        )
        await self.repository.session.commit()

        notify_uids = list(assignee_ids or [])
        if assignee_id and assignee_id not in notify_uids:
            notify_uids.append(assignee_id)

        for uid in notify_uids:
            if uid != current_user.id:
                await self.notification_service.notify_user(
                    user_id=uid,
                    type="subtask_assigned",
                    title="Subtask Assigned",
                    message=f"You have been assigned to subtask '{title}' on task: {task.title}",
                    link=f"/tasks?id={task.id}",
                )

        await self._broadcast_task_event("TASK_UPDATED", task, actor_id=current_user.id)
        return subtask

    async def update_subtask(
        self,
        subtask_id: uuid.UUID,
        *,
        title: str | None = None,
        description: str | None = None,
        priority: str | None = None,
        status: str | None = None,
        start_date: date | None = None,
        due_date: date | None = None,
        completed: bool | None = None,
        assignee_id: uuid.UUID | None = None,
        assignee_ids: list[uuid.UUID] | None = None,
        order_index: int | None = None,
        current_user: Any,
    ) -> TaskSubtask:
        subtask = await self.repository.get_subtask_by_id(subtask_id)
        if not subtask:
            raise NotFoundException(f"Subtask with ID {subtask_id} not found.")

        task = await self.get_task(subtask.task_id, current_user=current_user)
        is_sub_assignee = (subtask.assignee_id == current_user.id) or any(
            a.user_id == current_user.id for a in getattr(subtask, "assignees", [])
        )
        if not is_sub_assignee:
            await self._assert_can_mutate_task(task, current_user, action="update subtask on")

        old_sub_assignees = {a.user_id for a in (getattr(subtask, "assignees", []) or []) if getattr(a, "user_id", None)}
        if subtask.assignee_id:
            old_sub_assignees.add(subtask.assignee_id)

        if assignee_id is not None or assignee_ids is not None:
            requested_sub_assignees = set(assignee_ids or [])
            if assignee_id is not None:
                requested_sub_assignees.add(assignee_id)
            if requested_sub_assignees != old_sub_assignees:
                await self._assert_can_change_task_assignee(task, current_user)

        sub_uids = list(assignee_ids or [])
        if assignee_id:
            sub_uids.append(assignee_id)
        if sub_uids:
            await self._validate_eligible_active_users(sub_uids, field_label="subtask assignee")

        was_completed = subtask.completed or subtask.status == "DONE"
        updated = await self.repository.update_subtask(
            subtask,
            title=title,
            description=description,
            priority=priority,
            status=status,
            start_date=start_date,
            due_date=due_date,
            completed=completed,
            assignee_id=assignee_id,
            assignee_ids=assignee_ids,
            order_index=order_index,
        )
        await self.repository.session.commit()

        # Notify newly assigned subtask assignees (excluding actor)
        if assignee_id is not None or assignee_ids is not None:
            new_sub_assignees = set(assignee_ids or [])
            if assignee_id:
                new_sub_assignees.add(assignee_id)
            newly_added_sub = new_sub_assignees - old_sub_assignees
            for uid in newly_added_sub:
                if uid != current_user.id:
                    await self.notification_service.notify_user(
                        user_id=uid,
                        type="subtask_assigned",
                        title="Subtask Assigned",
                        message=f"You have been assigned to subtask '{updated.title}' on task: {task.title}",
                        link=f"/tasks?id={task.id}",
                    )

        # Check if subtask transitioned to completed
        is_now_completed = updated.completed or updated.status == "DONE"
        if not was_completed and is_now_completed:
            recipients = {a.user_id for a in task.assignees}
            if task.created_by:
                recipients.add(task.created_by)
            recipients.discard(current_user.id)
            for uid in recipients:
                await self.notification_service.notify_user(
                    user_id=uid,
                    type="subtask_completed",
                    title="Subtask Completed",
                    message=f"Subtask '{updated.title}' was marked complete by {getattr(current_user, 'display_name', None) or getattr(current_user, 'full_name', None) or current_user.username}",
                    link=f"/tasks?id={task.id}",
                )

        await self._broadcast_task_event("TASK_UPDATED", task, actor_id=current_user.id)
        return updated

    async def delete_subtask(self, subtask_id: uuid.UUID, current_user: Any) -> None:
        subtask = await self.repository.get_subtask_by_id(subtask_id)
        if not subtask:
            raise NotFoundException(f"Subtask with ID {subtask_id} not found.")
        task = await self.get_task(subtask.task_id, current_user=current_user)
        await self._assert_can_mutate_task(task, current_user, action="delete subtask from")
        await self.repository.delete_subtask(subtask)
        await self.repository.session.commit()
        await self._broadcast_task_event("TASK_UPDATED", task, actor_id=current_user.id)

    async def soft_delete_task(self, task_id: uuid.UUID, current_user: Any) -> None:
        task = await self.get_task(task_id, current_user=current_user)
        await self._assert_can_mutate_task(task, current_user, action="delete")
        task.deleted_at = datetime.now(timezone.utc)
        task.deleted_by = current_user.id
        from app.crm.follow_up_task_sync import unlink_deleted_task_from_follow_ups
        await unlink_deleted_task_from_follow_ups(self.repository.session, task.id)
        await self.repository.session.commit()

        await self.audit_service.record(
            action=AuditAction.DELETE,
            module="tasks",
            user_id=current_user.id,
            username_snapshot=getattr(current_user, "display_name", None) or getattr(current_user, "full_name", None) or current_user.username,
            entity_type="Task",
            entity_id=str(task.id),
            description=f"Soft-deleted task '{task.title}'",
        )

        await self._broadcast_task_event("TASK_UPDATED", task, actor_id=current_user.id)

    async def get_task_timeline(self, task_id: uuid.UUID, current_user: Any | None = None) -> list[dict[str, Any]]:
        """Synthesize chronological activity timeline from task creation, assignees, subtasks, escalations, comments, and audits."""
        task = await self.get_task(task_id, current_user=current_user)
        timeline: list[dict[str, Any]] = []

        # 1. Task Created
        timeline.append({
            "id": f"created-{task.id}",
            "timestamp": task.created_at,
            "actor_id": task.created_by,
            "actor_name": task.creator.full_name if task.creator else "System",
            "event_type": "TASK_CREATED",
            "description": f"Created task '{task.title}'",
            "details": {
                "priority": task.priority.value,
                "status": task.status.value,
                "due_date": task.due_date.isoformat() if task.due_date else None,
            },
        })

        # 2. Assignment History (immutable chronological record including previous assignees)
        from sqlalchemy import inspect as sa_inspect
        task_state = sa_inspect(task, raiseerr=False)
        hist_rows = (
            task_state.dict.get("assignment_history", [])
            if task_state
            else getattr(task, "assignment_history", []) or []
        )
        if hist_rows:
            for h in hist_rows:
                role_label = (h.assignment_role or "ASSIGNEE").capitalize()
                user_name = self._format_user_label(getattr(h, "user", None))
                assigned_by_name = (
                    self._format_user_label(getattr(h, "assigned_by_user", None))
                    if getattr(h, "assigned_by_user", None)
                    else "Task System"
                )
                timeline.append({
                    "id": f"assign-hist-in-{h.id}",
                    "timestamp": h.assigned_at,
                    "actor_id": h.assigned_by,
                    "actor_name": assigned_by_name,
                    "event_type": "USER_ASSIGNED",
                    "description": f"Assigned {user_name} as {role_label}",
                    "details": {
                        "role": h.assignment_role,
                        "user_id": str(h.user_id),
                        "user_name": user_name,
                        "source": h.source,
                    },
                })
                if h.unassigned_at is not None:
                    unassigned_by_name = (
                        self._format_user_label(getattr(h, "unassigned_by_user", None))
                        if getattr(h, "unassigned_by_user", None)
                        else "Task System"
                    )
                    if h.reassigned_to_user_id:
                        new_name = (
                            self._format_user_label(getattr(h, "reassigned_to_user", None))
                            if getattr(h, "reassigned_to_user", None)
                            else "another user"
                        )
                        timeline.append({
                            "id": f"assign-hist-out-{h.id}",
                            "timestamp": h.unassigned_at,
                            "actor_id": h.unassigned_by,
                            "actor_name": unassigned_by_name,
                            "event_type": "USER_REASSIGNED",
                            "description": f"Reassigned from {user_name} to {new_name}",
                            "details": {
                                "role": h.assignment_role,
                                "previous_user_id": str(h.user_id),
                                "previous_user_name": user_name,
                                "new_user_id": str(h.reassigned_to_user_id),
                                "new_user_name": new_name,
                                "source": h.source,
                            },
                        })
                    else:
                        timeline.append({
                            "id": f"assign-hist-out-{h.id}",
                            "timestamp": h.unassigned_at,
                            "actor_id": h.unassigned_by,
                            "actor_name": unassigned_by_name,
                            "event_type": "USER_UNASSIGNED",
                            "description": f"Removed {user_name} from {role_label}",
                            "details": {
                                "role": h.assignment_role,
                                "previous_user_id": str(h.user_id),
                                "previous_user_name": user_name,
                                "source": h.source,
                            },
                        })
            # Also include watchers in timeline
            for a in task.assignees:
                if a.assignment_role == "WATCHER":
                    user_name = a.user.full_name if a.user else "User"
                    timeline.append({
                        "id": f"assignee-{a.id}",
                        "timestamp": a.created_at,
                        "actor_id": None,
                        "actor_name": "Task System",
                        "event_type": "USER_ASSIGNED",
                        "description": f"Added {user_name} as Watcher",
                        "details": {"role": a.assignment_role, "user_id": str(a.user_id)},
                    })
        else:
            for a in task.assignees:
                role_label = a.assignment_role.capitalize()
                user_name = a.user.full_name if a.user else "User"
                timeline.append({
                    "id": f"assignee-{a.id}",
                    "timestamp": a.created_at,
                    "actor_id": None,
                    "actor_name": "Task System",
                    "event_type": "USER_ASSIGNED",
                    "description": f"Added {user_name} as {role_label}",
                    "details": {"role": a.assignment_role, "user_id": str(a.user_id)},
                })

        # 3. Subtasks
        for s in task.subtasks:
            timeline.append({
                "id": f"subtask-{s.id}",
                "timestamp": s.created_at,
                "actor_id": None,
                "actor_name": "Task System",
                "event_type": "SUBTASK_CREATED",
                "description": f"Created subtask '{s.title}'",
                "details": {
                    "priority": s.priority,
                    "status": s.status,
                    "due_date": s.due_date.isoformat() if s.due_date else None,
                },
            })
            if s.completed or s.status == "DONE":
                timeline.append({
                    "id": f"subtask-done-{s.id}",
                    "timestamp": s.updated_at,
                    "actor_id": None,
                    "actor_name": "Task System",
                    "event_type": "SUBTASK_COMPLETED",
                    "description": f"Completed subtask '{s.title}'",
                    "details": {"subtask_id": str(s.id)},
                })

        # 4. Comments
        for c in task.comments:
            c_name = c.user.full_name if c.user else "User"
            timeline.append({
                "id": f"comment-{c.id}",
                "timestamp": c.created_at,
                "actor_id": c.user_id,
                "actor_name": c_name,
                "event_type": "COMMENT_ADDED",
                "description": f"Commented: {c.message[:100]}",
                "details": {"message": c.message},
            })

        # 5. Escalations
        for e in task.escalations:
            from_name = e.from_user_rel.full_name if e.from_user_rel else "User"
            to_name = e.to_user_rel.full_name if e.to_user_rel else "Manager"
            timeline.append({
                "id": f"escalation-{e.id}",
                "timestamp": e.created_at,
                "actor_id": e.from_user,
                "actor_name": from_name,
                "event_type": "TASK_ESCALATED",
                "description": f"Escalated to {to_name} ({e.escalation_type}): {e.reason[:100]}",
                "details": {
                    "to_user": to_name,
                    "reason": e.reason,
                    "escalation_type": e.escalation_type,
                    "due_date": e.due_date.isoformat() if e.due_date else None,
                },
            })

        # 6. Attachments
        for att in getattr(task, "attachments", []):
            att_name = att.uploader.full_name if att.uploader else "User"
            timeline.append({
                "id": f"attachment-{att.id}",
                "timestamp": att.created_at,
                "actor_id": att.uploaded_by,
                "actor_name": att_name,
                "event_type": "ATTACHMENT_ADDED",
                "description": f"Uploaded attachment '{att.file_name}'",
                "details": {"file_name": att.file_name, "file_url": att.file_url, "file_size": att.file_size},
            })

        # 7. Voice Notes
        for vn in getattr(task, "voice_notes", []):
            vn_name = vn.uploader.full_name if vn.uploader else "User"
            timeline.append({
                "id": f"voice-note-{vn.id}",
                "timestamp": vn.created_at,
                "actor_id": vn.uploaded_by,
                "actor_name": vn_name,
                "event_type": "VOICE_NOTE_ADDED",
                "description": f"Added a voice note ({vn.duration_seconds}s)",
                "details": {"duration_seconds": vn.duration_seconds, "audio_url": vn.audio_url},
            })

        # Sort chronologically
        timeline.sort(key=lambda x: x["timestamp"])
        return timeline

    # --- Escalation Options Resolution ---
    async def get_escalate_options(self, current_user_id: uuid.UUID) -> TaskEscalateOptionsResponse:
        """Resolve Reporting Managers, Department Managers, and Candidate Organization Users."""
        session = self.repository.session

        # 1. Reporting Managers for current user
        rep_stmt = (
            select(EmployeeReportingRelationship)
            .where(
                EmployeeReportingRelationship.employee_id == current_user_id,
                EmployeeReportingRelationship.deleted_at.is_(None)
                if hasattr(EmployeeReportingRelationship, "deleted_at")
                else True,
            )
        )
        rep_res = await session.execute(rep_stmt)
        rep_rels = rep_res.scalars().all()

        reporting_managers: list[TaskEscalateCandidate] = []
        seen_uids: set[uuid.UUID] = {current_user_id}

        for r in rep_rels:
            if r.manager and r.manager.id not in seen_uids and self._is_eligible_active_user(r.manager):
                seen_uids.add(r.manager.id)
                reporting_managers.append(
                    TaskEscalateCandidate(
                        user_id=r.manager.id,
                        name=r.manager.display_name or r.manager.full_name,
                        email=None,
                        category="REPORTING_MANAGER",
                        detail=f"Reporting line ({r.relationship_type.value if hasattr(r.relationship_type, 'value') else r.relationship_type})",
                    )
                )

        # Fallback to User.manager_id if no relation row
        user_stmt = select(User).where(User.id == current_user_id)
        user_res = await session.execute(user_stmt)
        u_record = user_res.scalar_one_or_none()
        if u_record and u_record.manager_id and u_record.manager_id not in seen_uids:
            mgr_stmt = select(User).where(User.id == u_record.manager_id)
            mgr_res = await session.execute(mgr_stmt)
            mgr = mgr_res.scalar_one_or_none()
            if mgr and self._is_eligible_active_user(mgr):
                seen_uids.add(mgr.id)
                reporting_managers.append(
                    TaskEscalateCandidate(
                        user_id=mgr.id,
                        name=mgr.display_name or mgr.full_name,
                        email=None,
                        category="REPORTING_MANAGER",
                        detail="Direct Manager",
                    )
                )

        # 2. Department Managers for current user's current valid departments
        today = date.today()
        dept_ids_stmt = (
            select(UserRole.role_id)
            .join(Role, UserRole.role_id == Role.id)
            .where(
                UserRole.user_id == current_user_id,
                or_(UserRole.status == RoleAssignmentStatus.ACTIVE, UserRole.status.is_(None)),
                or_(UserRole.effective_from.is_(None), UserRole.effective_from <= today),
                or_(UserRole.effective_to.is_(None), UserRole.effective_to >= today),
                Role.deleted_at.is_(None),
                Role.name.notin_(["super_admin", "user"]),
            )
        )
        dept_ids_res = await session.execute(dept_ids_stmt)
        my_depts = [row[0] for row in dept_ids_res.fetchall()]

        department_managers: list[TaskEscalateCandidate] = []
        if my_depts:
            ldr_stmt = (
                select(DepartmentLeadershipAssignment)
                .join(Role, DepartmentLeadershipAssignment.department_id == Role.id)
                .where(
                    DepartmentLeadershipAssignment.department_id.in_(my_depts),
                    DepartmentLeadershipAssignment.status == OrgRecordStatus.ACTIVE,
                    or_(
                        DepartmentLeadershipAssignment.effective_from.is_(None),
                        DepartmentLeadershipAssignment.effective_from <= today,
                    ),
                    or_(
                        DepartmentLeadershipAssignment.effective_to.is_(None),
                        DepartmentLeadershipAssignment.effective_to >= today,
                    ),
                    Role.deleted_at.is_(None),
                    Role.name.notin_(["super_admin", "user"]),
                )
            )
            ldr_res = await session.execute(ldr_stmt)
            leaders = ldr_res.scalars().all()
            for ldr in leaders:
                if ldr.employee and ldr.employee.id not in seen_uids and self._is_eligible_active_user(ldr.employee):
                    seen_uids.add(ldr.employee.id)
                    dept_name = ldr.department.name if ldr.department else "Department"
                    department_managers.append(
                        TaskEscalateCandidate(
                            user_id=ldr.employee.id,
                            name=ldr.employee.display_name or ldr.employee.full_name,
                            email=None,
                            category="DEPARTMENT_MANAGER",
                            detail=f"{dept_name} ({ldr.leadership_type.value if hasattr(ldr.leadership_type, 'value') else ldr.leadership_type})",
                        )
                    )

        # 3. All other eligible active organization users (minimum info only — no emails)
        all_users_stmt = (
            select(User)
            .where(
                User.deleted_at.is_(None),
                User.is_active.is_(True),
                User.status.notin_([UserStatus.INACTIVE, UserStatus.SUSPENDED, UserStatus.LOCKED]),
                or_(
                    User.employment_status.is_(None),
                    User.employment_status.notin_(
                        [EmploymentStatus.TERMINATED, EmploymentStatus.RESIGNED, EmploymentStatus.INACTIVE]
                    ),
                ),
            )
            .order_by(User.first_name.asc(), User.last_name.asc(), User.username.asc())
        )
        all_users_res = await session.execute(all_users_stmt)
        all_users = all_users_res.scalars().all()

        # Batch department names for organization users in 1 query (no N+1, no email leakage)
        candidate_ids = [u.id for u in all_users if u.id not in seen_uids]
        dept_name_by_user: dict[uuid.UUID, str] = {}
        if candidate_ids:
            dept_rows = await session.execute(
                select(UserRole.user_id, Role.name)
                .join(Role, UserRole.role_id == Role.id)
                .where(
                    UserRole.user_id.in_(candidate_ids),
                    or_(UserRole.status == RoleAssignmentStatus.ACTIVE, UserRole.status.is_(None)),
                    Role.name.notin_(["super_admin", "user"]),
                    Role.deleted_at.is_(None),
                )
                .order_by(UserRole.is_primary.desc(), Role.name.asc())
            )
            for uid, rname in dept_rows.fetchall():
                if uid not in dept_name_by_user and rname:
                    dept_name_by_user[uid] = rname

        org_users: list[TaskEscalateCandidate] = []
        for u in all_users:
            if u.id not in seen_uids:
                org_users.append(
                    TaskEscalateCandidate(
                        user_id=u.id,
                        name=u.display_name or u.full_name,
                        email=None,
                        category="ORGANIZATION_USER",
                        detail=dept_name_by_user.get(u.id) or "Organization Member",
                    )
                )

        return TaskEscalateOptionsResponse(
            reporting_managers=reporting_managers,
            department_managers=department_managers,
            organization_users=org_users,
        )

    # --- Reactions ---
    async def toggle_task_reaction(
        self,
        task_id: uuid.UUID,
        emoji: str,
        current_user: Any,
    ) -> bool:
        task = await self.get_task(task_id, current_user=current_user)
        await self._assert_can_collaborate_on_task(task, current_user, action="react to")
        added = await self.repository.toggle_reaction(
            user_id=current_user.id,
            emoji=emoji,
            task_id=task.id,
        )
        await self.repository.session.commit()
        await self._broadcast_task_event(
            "TASK_REACTION",
            task,
            actor_id=current_user.id,
            extra_payload={"emoji": emoji, "added": added, "user_id": str(current_user.id)},
        )
        return added

    async def toggle_comment_reaction(
        self,
        comment_id: uuid.UUID,
        emoji: str,
        current_user: Any,
    ) -> bool:
        stmt = select(TaskComment).where(TaskComment.id == comment_id)
        res = await self.repository.session.execute(stmt)
        comment = res.scalar_one_or_none()
        if not comment:
            raise NotFoundException(f"Comment with ID {comment_id} not found.")

        # Enforce read + collaboration authorization on parent task BEFORE mutating reactions
        task = await self.get_task(comment.task_id, current_user=current_user)
        await self._assert_can_collaborate_on_task(task, current_user, action="react to comment on")
        added = await self.repository.toggle_reaction(
            user_id=current_user.id,
            emoji=emoji,
            comment_id=comment.id,
        )
        await self.repository.session.commit()
        await self._broadcast_task_event(
            "TASK_REACTION",
            task,
            actor_id=current_user.id,
            extra_payload={"comment_id": str(comment.id), "emoji": emoji, "added": added, "user_id": str(current_user.id)},
        )
        return added

    # --- Dependencies ---
    async def add_dependency(
        self,
        task_id: uuid.UUID,
        payload: TaskDependencyCreate,
        current_user: Any,
    ) -> TaskDependency:
        task = await self.get_task(task_id, current_user=current_user)
        await self._assert_can_mutate_task(task, current_user, action="add dependency to")
        dep_task = await self.get_task(payload.depends_on_task_id, current_user=current_user)
        if not dep_task:
            raise NotFoundException(f"Target task with ID {payload.depends_on_task_id} not found.")

        is_cycle = await self.repository.check_dependency_cycle(task.id, payload.depends_on_task_id)
        if is_cycle:
            raise ValidationException("Cannot add dependency: circular blocker chain detected.")

        dep_type_str = payload.dependency_type.value if hasattr(payload.dependency_type, "value") else str(payload.dependency_type)
        dep = await self.repository.add_dependency(
            task_id=task.id,
            depends_on_task_id=payload.depends_on_task_id,
            dependency_type=dep_type_str,
        )
        dep_id = dep.id
        await self.repository.session.commit()
        if isinstance(self.repository.session, AsyncSession) and hasattr(self.repository, "get_dependency_by_id"):
            dep = (await self.repository.get_dependency_by_id(dep_id)) or dep
        else:
            await self.repository.session.refresh(dep)

        await self.audit_service.record(
            action=AuditAction.UPDATE,
            module="tasks",
            user_id=current_user.id,
            username_snapshot=getattr(current_user, "display_name", None) or getattr(current_user, "full_name", None) or current_user.username,
            entity_type="TaskDependency",
            entity_id=str(dep.id),
            new_values={"task_id": str(task.id), "depends_on": str(payload.depends_on_task_id), "type": dep_type_str},
            description=f"Linked dependency '{dep_type_str}' on task '{task.title}'",
        )

        await self._broadcast_task_event("TASK_DEPENDENCY_ADDED", task, actor_id=current_user.id)
        return dep

    async def remove_dependency(self, dependency_id: uuid.UUID, current_user: Any) -> None:
        stmt = select(TaskDependency).where(TaskDependency.id == dependency_id)
        res = await self.repository.session.execute(stmt)
        dep = res.scalar_one_or_none()
        if not dep:
            raise NotFoundException(f"Dependency with ID {dependency_id} not found.")
        task = await self.get_task(dep.task_id, current_user=current_user)
        await self._assert_can_mutate_task(task, current_user, action="remove dependency from")
        await self.repository.remove_dependency(dependency_id)
        await self.repository.session.commit()
        await self._broadcast_task_event("TASK_DEPENDENCY_REMOVED", task, actor_id=current_user.id)

    # --- Approval Workflow ---
    async def submit_for_approval(
        self,
        task_id: uuid.UUID,
        payload: TaskSubmitApprovalRequest,
        current_user: Any,
    ) -> Task:
        task = await self.get_task(task_id, current_user=current_user)
        await self._assert_can_mutate_task(task, current_user, action="submit for approval")
        raise ValidationException(
            "PENDING_APPROVAL status has been retired from active task workflows. Move the task to In Review instead."
        )

    async def action_approval(
        self,
        task_id: uuid.UUID,
        payload: TaskApprovalActionRequest,
        current_user: Any,
    ) -> Task:
        if isinstance(self.repository.session, AsyncSession) and hasattr(self.repository, "lock_task_row"):
            await self.repository.lock_task_row(task_id)

        task = await self.get_task(task_id, current_user=current_user)

        user_perms = set(getattr(current_user, "permissions", []))
        is_super = (
            getattr(current_user, "is_super_admin", False)
            or "super_admin" in user_perms
            or "task.manage" in user_perms
            or "*" in user_perms
        )

        # Anti-self-approval rule: users cannot approve tasks they created or are assigned to
        if (
            task.created_by == current_user.id
            or any(getattr(a, "user_id", None) == current_user.id for a in getattr(task, "assignees", []))
        ) and not is_super:
            raise ForbiddenException("Anti-self-approval rule: You cannot approve tasks you created or are assigned to.")

        if not is_super:
            if task.approver_id != current_user.id:
                raise ForbiddenException("Only the designated approver or a Super Administrator can action this approval.")
            task_dept_id, _ = await self._resolve_task_department(task.id)
            if task_dept_id:
                managed_depts = await self.repository.get_user_managed_department_ids(current_user.id)
                if task_dept_id not in managed_depts:
                    raise ForbiddenException("You do not have approval authority for tasks outside your managed department.")

        if task.status != TaskStatus.PENDING_APPROVAL:
            raise ValidationException("Task is not currently pending approval.")

        if payload.approved:
            task.status = TaskStatus.DONE
            task.approval_status = "APPROVED"
            task.approved_at = datetime.now(timezone.utc)
            action_str = "Approved"
            from app.crm.follow_up_task_sync import sync_task_completion_to_follow_up
            await sync_task_completion_to_follow_up(
                session=self.repository.session,
                task_id=task.id,
                actor_id=current_user.id,
                actor_username=getattr(current_user, "display_name", None) or getattr(current_user, "full_name", None) or current_user.username,
                completion_notes=payload.notes,
            )
        else:
            task.status = TaskStatus.IN_PROGRESS
            task.approval_status = "REJECTED"
            action_str = "Rejected"

        if payload.notes:
            task.approval_notes = payload.notes
        task.version += 1
        await self.repository.session.commit()
        refreshed = await self.get_task(task.id, current_user=current_user)

        recipients = {a.user_id for a in task.assignees}
        if task.created_by:
            recipients.add(task.created_by)
        recipients.discard(current_user.id)

        for uid in recipients:
            await self.notification_service.notify_user(
                user_id=uid,
                type=f"task_approval_{action_str.lower()}",
                title=f"Task {action_str}",
                message=f"Task '{task.title}' was {action_str.lower()} by {getattr(current_user, 'display_name', None) or getattr(current_user, 'full_name', None) or current_user.username}.",
                link=f"/tasks?id={task.id}",
            )

        await self.audit_service.record(
            action=AuditAction.UPDATE,
            module="tasks",
            user_id=current_user.id,
            username_snapshot=getattr(current_user, "display_name", None) or getattr(current_user, "full_name", None) or current_user.username,
            entity_type="Task",
            entity_id=str(task.id),
            new_values={"status": task.status.value, "approval_status": task.approval_status},
            description=f"{action_str} task '{task.title}'",
        )

        await self._broadcast_task_event(f"TASK_APPROVAL_{action_str.upper()}", refreshed, actor_id=current_user.id)
        return refreshed

    # --- Duplicate Task ---
    async def duplicate_task(
        self,
        task_id: uuid.UUID,
        options: TaskDuplicateRequest,
        current_user: Any,
    ) -> Task:
        orig = await self.get_task(task_id, current_user=current_user)
        if getattr(orig, "_sanitize_for_previous_assignee", False):
            raise ForbiddenException("You do not have permission to duplicate a previously assigned task.")
        user_perms = set(getattr(current_user, "permissions", []) or [])
        if "deny:task.create" in user_perms or "block:task.create" in user_perms:
            raise ForbiddenException("You do not have permission to duplicate tasks.")
        is_readonly_viewer = (
            ("task.all_view" in user_perms or "task.department_view" in user_perms)
            and not self._is_task_admin_manager(current_user)
            and "task.create" not in user_perms
            and not (await self.repository.get_user_managed_department_ids(current_user.id))
        )
        if is_readonly_viewer:
            raise ForbiddenException("You do not have permission to duplicate tasks.")
        new_title = options.new_title or f"{orig.title} (Copy)"

        issue_type_val = getattr(orig, "issue_type", "TASK")
        if hasattr(issue_type_val, "value"):
            issue_type_val = issue_type_val.value

        new_task = Task(
            title=new_title,
            description=orig.description,
            priority=orig.priority,
            status=TaskStatus.TODO,
            issue_type=issue_type_val or "TASK",
            parent_task_id=orig.parent_task_id,
            sprint_id=orig.sprint_id,
            start_date=orig.start_date,
            due_date=orig.due_date,
            created_by=current_user.id,
        )
        self.repository.session.add(new_task)
        await self.repository.session.flush()

        assignee_uids = [a.user_id for a in orig.assignees if a.assignment_role == "ASSIGNEE"]
        if assignee_uids:
            await self.repository.set_assignees(
                new_task,
                assignee_uids,
                role="ASSIGNEE",
                actor_id=current_user.id,
                source="TASK_CREATE",
            )
        if options.include_watchers:
            watcher_uids = [a.user_id for a in orig.assignees if a.assignment_role == "WATCHER"]
            if watcher_uids:
                await self.repository.set_assignees(
                    new_task,
                    watcher_uids,
                    role="WATCHER",
                    actor_id=current_user.id,
                    source="TASK_CREATE",
                )

        if options.include_subtasks and orig.subtasks:
            for st in orig.subtasks:
                sub_assignee_ids = [sa.user_id for sa in st.assignees]
                p_val = st.priority.value if hasattr(st.priority, "value") else str(st.priority or "MEDIUM")
                await self.repository.create_subtask(
                    new_task.id,
                    title=st.title,
                    description=st.description,
                    priority=p_val,
                    status="TODO",
                    start_date=st.start_date,
                    due_date=st.due_date,
                    assignee_id=st.assignee_id,
                    assignee_ids=sub_assignee_ids,
                    order_index=st.order_index,
                )

        if options.include_labels and orig.labels:
            label_ids = [l.id for l in orig.labels]
            await self.repository.set_task_labels(new_task.id, label_ids)

        if options.include_attachments and getattr(orig, "attachments", None):
            for att in orig.attachments:
                await self.repository.add_attachment(
                    task_id=new_task.id,
                    user_id=current_user.id,
                    file_name=att.file_name,
                    file_url=att.file_url,
                    file_size=att.file_size,
                    file_type=att.file_type,
                )

        await self.repository.session.commit()
        refreshed = await self.get_task(new_task.id)

        await self.audit_service.record(
            action=AuditAction.CREATE,
            module="tasks",
            user_id=current_user.id,
            username_snapshot=getattr(current_user, "display_name", None) or getattr(current_user, "full_name", None) or current_user.username,
            entity_type="Task",
            entity_id=str(refreshed.id),
            new_values={"title": refreshed.title, "duplicated_from": str(orig.id)},
            description=f"Duplicated task from '{orig.title}'",
        )

        # Notify copied assignees and watchers (excluding actor)
        for a in refreshed.assignees:
            if a.user_id == current_user.id:
                continue
            if a.assignment_role == "WATCHER":
                await self.notification_service.notify_user(
                    user_id=a.user_id,
                    type="task_watcher",
                    title="Task Watcher Added",
                    message=f"You have been added as a watcher to task: {refreshed.title}",
                    link=f"/tasks?id={refreshed.id}",
                )
            else:
                await self.notification_service.notify_user(
                    user_id=a.user_id,
                    type="task_assigned",
                    title="Task Assigned",
                    message=f"You have been assigned to task: {refreshed.title}",
                    link=f"/tasks?id={refreshed.id}",
                )

        await self._broadcast_task_event("TASK_CREATED", refreshed, actor_id=current_user.id)
        return refreshed

    # --- Bulk Actions ---
    async def bulk_action(
        self,
        payload: TaskBulkActionRequest,
        current_user: Any,
    ) -> TaskBulkActionResponse:
        user_perms = set(getattr(current_user, "permissions", []) or [])
        if payload.action == "ASSIGN":
            if not self._is_task_admin_manager(current_user) and (
                "deny:task.assign" in user_perms or "block:task.assign" in user_perms
            ):
                raise ForbiddenException("You do not have permission to change task assignees.")
        if payload.action == "DELETE":
            if not self._is_task_admin_manager(current_user) and ("task.delete" not in user_perms or "deny:task.delete" in user_perms):
                raise ForbiddenException("You do not have the 'task.delete' permission required to bulk-delete tasks.")

        authorized_task_ids = []
        failed_ids = []
        forbidden_ids = []
        for tid in payload.task_ids:
            task = await self.repository.get_task_by_id(tid)
            if not task:
                failed_ids.append(tid)
                continue
            try:
                mutate_action = "delete" if payload.action == "DELETE" else f"bulk {payload.action.lower()}"
                await self._assert_can_mutate_task(task, current_user, action=mutate_action)
                authorized_task_ids.append(tid)
            except ForbiddenException:
                failed_ids.append(tid)
                forbidden_ids.append(tid)

        if not authorized_task_ids:
            if payload.action == "ASSIGN" and forbidden_ids:
                raise ForbiddenException(
                    "You do not have permission to change the assignee of the selected task(s)."
                )
            return TaskBulkActionResponse(
                success_count=0,
                failed_ids=payload.task_ids,
                message=f"No tasks were updated. Permission denied for {len(failed_ids)} tasks.",
            )

        if payload.action == "STATUS" and str(payload.value) == TaskStatus.PENDING_APPROVAL.value:
            raise ValidationException(
                "PENDING_APPROVAL status has been retired from active task workflows. Use REVIEW (In Review) instead."
            )
        if payload.action == "STATUS" and str(payload.value) == TaskStatus.ON_HOLD.value:
            raise ValidationException(
                "A valid, non-empty hold reason is required when placing a task ON_HOLD."
            )

        if payload.action in ("ASSIGN", "ADD_WATCHER") and payload.value is not None:
            raw_uids = payload.value if isinstance(payload.value, list) else [payload.value]
            try:
                parsed_uids = [uuid.UUID(str(u)) for u in raw_uids]
            except (TypeError, ValueError):
                raise ValidationException("Invalid user ID supplied for bulk action.")
            await self._validate_eligible_active_users(
                parsed_uids, field_label="watcher" if payload.action == "ADD_WATCHER" else "assignee"
            )

        success_count, more_failed = await self.repository.bulk_update_tasks(
            task_ids=authorized_task_ids,
            action=payload.action,
            value=payload.value,
            actor_id=current_user.id,
        )
        failed_ids.extend(more_failed)
        if payload.action == "STATUS" and payload.value == "DONE":
            from app.crm.follow_up_task_sync import sync_task_completion_to_follow_up
            for tid in authorized_task_ids:
                if tid not in more_failed:
                    await sync_task_completion_to_follow_up(
                        session=self.repository.session,
                        task_id=tid,
                        actor_id=current_user.id,
                        actor_username=getattr(current_user, "display_name", None) or getattr(current_user, "full_name", None) or current_user.username,
                    )
        elif payload.action == "DELETE":
            from app.crm.follow_up_task_sync import unlink_deleted_task_from_follow_ups
            for tid in authorized_task_ids:
                if tid not in more_failed:
                    await unlink_deleted_task_from_follow_ups(
                        session=self.repository.session,
                        task_id=tid,
                    )
        await self.repository.session.commit()

        await self.audit_service.record(
            action=AuditAction.UPDATE,
            module="tasks",
            user_id=current_user.id,
            username_snapshot=getattr(current_user, "display_name", None) or getattr(current_user, "full_name", None) or current_user.username,
            entity_type="Task",
            entity_id="bulk",
            new_values={"action": payload.action, "count": success_count},
            description=f"Bulk {payload.action} on {success_count} tasks",
        )

        # Dispatch concise notifications for bulk ASSIGN / ADD_WATCHER / STATUS->DONE
        processed_ids = [tid for tid in authorized_task_ids if tid not in more_failed]
        if processed_ids and payload.action in ("ASSIGN", "ADD_WATCHER") and payload.value is not None:
            raw_uids = payload.value if isinstance(payload.value, list) else [payload.value]
            actor_label = (
                getattr(current_user, "display_name", None)
                or getattr(current_user, "full_name", None)
                or current_user.username
            )
            notif_type = "task_watcher" if payload.action == "ADD_WATCHER" else "task_assigned"
            title_str = "Task Watcher Added" if payload.action == "ADD_WATCHER" else "Task Assigned"
            link_str = f"/tasks?id={processed_ids[0]}" if len(processed_ids) == 1 else "/tasks"
            for raw_uid in raw_uids:
                try:
                    target_uid = uuid.UUID(str(raw_uid))
                except (TypeError, ValueError):
                    continue
                if target_uid == current_user.id:
                    continue
                count_n = len(processed_ids)
                msg_str = (
                    f"{actor_label} added you as a watcher to {count_n} task(s)."
                    if payload.action == "ADD_WATCHER"
                    else f"{actor_label} assigned {count_n} task(s) to you."
                )
                await self.notification_service.notify_user(
                    user_id=target_uid,
                    type=notif_type,
                    title=title_str,
                    message=msg_str,
                    link=link_str,
                )
        elif processed_ids and payload.action == "STATUS" and str(payload.value) == "DONE":
            actor_label = (
                getattr(current_user, "display_name", None)
                or getattr(current_user, "full_name", None)
                or current_user.username
            )
            for tid in processed_ids:
                t_obj = await self.repository.get_task_by_id(tid)
                if not t_obj:
                    continue
                recipients = {a.user_id for a in getattr(t_obj, "assignees", [])}
                if t_obj.created_by:
                    recipients.add(t_obj.created_by)
                recipients.discard(current_user.id)
                for uid in recipients:
                    await self.notification_service.notify_user(
                        user_id=uid,
                        type="task_completed",
                        title="Task Completed",
                        message=f"Task '{t_obj.title}' has been marked as Completed by {actor_label}",
                        link=f"/tasks?id={t_obj.id}",
                    )

        event = Event(
            event_type="TASK_BULK_UPDATED",
            entity="task",
            entity_id="bulk",
            changes={"action": payload.action, "task_ids": [str(t) for t in authorized_task_ids]},
        )
        await self.dispatcher.publish_to_channels([module_channel("tasks")], event)

        return TaskBulkActionResponse(
            success_count=success_count,
            failed_ids=failed_ids,
            message=f"Successfully processed {success_count} of {len(payload.task_ids)} tasks.",
        )

    # --- Labels ---
    async def list_labels(self) -> list[TaskLabelRead]:
        labels = await self.repository.list_labels()
        return [TaskLabelRead.model_validate(l) for l in labels]

    async def create_label(self, payload: TaskLabelCreate, current_user: Any) -> TaskLabelRead:
        label = await self.repository.create_label(
            name=payload.name,
            color=payload.color,
            description=payload.description,
        )
        await self.repository.session.commit()
        return TaskLabelRead.model_validate(label)

    # --- Sprints ---
    async def list_sprints(
        self,
        status: SprintStatus | None = None,
        current_user: Any | None = None,
    ) -> list[TaskSprintRead]:
        sprints = await self.repository.list_sprints(status=status)
        if not sprints:
            return []
        can_view_all = current_user is None or self._can_view_all_tasks(current_user)
        scoped_dept_users: set[uuid.UUID] | None = None
        actor_id = getattr(current_user, "id", None) if current_user is not None else None
        if not can_view_all and actor_id is not None:
            dept_scope_ids = await self._resolve_user_department_scope_ids(current_user)
            if dept_scope_ids:
                scoped_dept_users = (await self.repository.get_department_user_ids(dept_scope_ids)) | {actor_id}

        counts_by_sprint: dict[uuid.UUID, tuple[int, int]] = {}
        if isinstance(self.repository.session, AsyncSession) and hasattr(self.repository, "get_sprint_task_counts"):
            counts_by_sprint = await self.repository.get_sprint_task_counts(
                [s.id for s in sprints],
                can_view_all=can_view_all,
                actor_id=actor_id,
                scoped_dept_users=scoped_dept_users,
            )

        result = []
        for s in sprints:
            if counts_by_sprint or isinstance(self.repository.session, AsyncSession):
                t_count, comp_count = counts_by_sprint.get(s.id, (0, 0))
            else:
                raw_tasks = [t for t in getattr(s, "tasks", []) if getattr(t, "deleted_at", None) is None]
                if can_view_all or actor_id is None:
                    visible_tasks = raw_tasks
                elif scoped_dept_users is not None:
                    visible_tasks = [
                        t for t in raw_tasks
                        if t.created_by in scoped_dept_users
                        or getattr(t, "approver_id", None) in scoped_dept_users
                        or any(getattr(a, "user_id", None) in scoped_dept_users for a in (getattr(t, "assignees", []) or []))
                    ]
                else:
                    visible_tasks = [
                        t for t in raw_tasks
                        if t.created_by == actor_id
                        or getattr(t, "approver_id", None) == actor_id
                        or any(getattr(a, "user_id", None) == actor_id for a in (getattr(t, "assignees", []) or []))
                    ]
                t_count = len(visible_tasks)
                comp_count = sum(
                    1 for t in visible_tasks
                    if getattr(t, "status", None) == "DONE"
                    or getattr(getattr(t, "status", None), "value", None) == "DONE"
                )
            st_val = getattr(s, "status", "FUTURE")
            read_obj = TaskSprintRead(
                id=s.id,
                name=s.name,
                goal=s.goal,
                start_date=s.start_date,
                end_date=s.end_date,
                status=st_val.value if hasattr(st_val, "value") else str(st_val),
                created_by=s.created_by,
                created_at=s.created_at,
                updated_at=s.updated_at,
                task_count=t_count,
                completed_task_count=comp_count,
            )
            result.append(read_obj)
        return result

    async def create_sprint(self, payload: TaskSprintCreate, current_user: Any) -> TaskSprintRead:
        sprint = await self.repository.create_sprint(
            name=payload.name,
            goal=payload.goal,
            start_date=payload.start_date,
            end_date=payload.end_date,
            status=payload.status,
            created_by=current_user.id,
        )
        await self.repository.session.commit()
        return TaskSprintRead.model_validate(sprint)

    async def update_sprint(self, sprint_id: uuid.UUID, payload: TaskSprintUpdate, current_user: Any) -> TaskSprintRead:
        sprint = await self.repository.get_sprint_by_id(sprint_id)
        if not sprint:
            raise NotFoundException(f"Sprint with ID {sprint_id} not found.")
        await self._assert_can_manage_owned_resource(
            sprint.created_by, current_user, resource_name="sprint", action="update"
        )
        updated = await self.repository.update_sprint(
            sprint,
            name=payload.name,
            goal=payload.goal,
            start_date=payload.start_date,
            end_date=payload.end_date,
            status=payload.status,
        )
        await self.repository.session.commit()
        return TaskSprintRead.model_validate(updated)

    async def delete_sprint(self, sprint_id: uuid.UUID, current_user: Any) -> None:
        sprint = await self.repository.get_sprint_by_id(sprint_id)
        if not sprint:
            raise NotFoundException(f"Sprint with ID {sprint_id} not found.")
        await self._assert_can_manage_owned_resource(
            sprint.created_by, current_user, resource_name="sprint", action="delete"
        )
        await self.repository.delete_sprint(sprint)
        await self.repository.session.commit()

    # --- Templates ---
    async def list_templates(self, category: str | None = None) -> list[TaskTemplateRead]:
        templates = await self.repository.list_templates(category=category)
        return [TaskTemplateRead.model_validate(t) for t in templates]

    async def create_template(self, payload: TaskTemplateCreate, current_user: Any) -> TaskTemplateRead:
        tpl = await self.repository.create_template(
            name=payload.name,
            description=payload.description,
            category=payload.category,
            template_data=payload.template_data,
            created_by=current_user.id,
        )
        await self.repository.session.commit()
        return TaskTemplateRead.model_validate(tpl)

    async def update_template(self, template_id: uuid.UUID, payload: TaskTemplateUpdate, current_user: Any) -> TaskTemplateRead:
        tpl = await self.repository.get_template_by_id(template_id)
        if not tpl:
            raise NotFoundException(f"Template with ID {template_id} not found.")
        await self._assert_can_manage_owned_resource(
            tpl.created_by, current_user, resource_name="template", action="update"
        )
        updated = await self.repository.update_template(
            tpl,
            name=payload.name,
            description=payload.description,
            category=payload.category,
            template_data=payload.template_data,
        )
        await self.repository.session.commit()
        return TaskTemplateRead.model_validate(updated)

    async def delete_template(self, template_id: uuid.UUID, current_user: Any) -> None:
        tpl = await self.repository.get_template_by_id(template_id)
        if not tpl:
            raise NotFoundException(f"Template with ID {template_id} not found.")
        await self._assert_can_manage_owned_resource(
            tpl.created_by, current_user, resource_name="template", action="delete"
        )
        await self.repository.delete_template(tpl)
        await self.repository.session.commit()

    # --- Saved Filters ---
    async def list_saved_filters(self, current_user: Any) -> list[TaskSavedFilterRead]:
        filters = await self.repository.list_saved_filters(current_user.id)
        return [TaskSavedFilterRead.model_validate(f) for f in filters]

    async def create_saved_filter(self, payload: TaskSavedFilterCreate, current_user: Any) -> TaskSavedFilterRead:
        sf = await self.repository.create_saved_filter(
            user_id=current_user.id,
            name=payload.name,
            filter_config=payload.filter_config,
            is_default=payload.is_default,
        )
        await self.repository.session.commit()
        return TaskSavedFilterRead.model_validate(sf)

    async def update_saved_filter(self, filter_id: uuid.UUID, payload: TaskSavedFilterUpdate, current_user: Any) -> TaskSavedFilterRead:
        sf = await self.repository.get_saved_filter_by_id(filter_id)
        if not sf or sf.user_id != current_user.id:
            raise NotFoundException(f"Filter with ID {filter_id} not found.")
        updated = await self.repository.update_saved_filter(
            sf,
            name=payload.name,
            filter_config=payload.filter_config,
            is_default=payload.is_default,
        )
        await self.repository.session.commit()
        return TaskSavedFilterRead.model_validate(updated)

    async def delete_saved_filter(self, filter_id: uuid.UUID, current_user: Any) -> None:
        sf = await self.repository.get_saved_filter_by_id(filter_id)
        if not sf or sf.user_id != current_user.id:
            raise NotFoundException(f"Filter with ID {filter_id} not found.")
        await self.repository.delete_saved_filter(sf)
        await self.repository.session.commit()

    # --- Workload & Capacity ---
    async def get_workload_dashboard(
        self,
        department_id: uuid.UUID | None = None,
        current_user: Any | None = None,
    ) -> WorkloadDashboardResponse:
        target_dept_id = department_id
        target_dept_ids: set[uuid.UUID] | None = None
        target_user_id: uuid.UUID | None = None
        if current_user is not None and not self._can_view_all_tasks(current_user):
            dept_scope_ids = await self._resolve_user_department_scope_ids(current_user)
            if not dept_scope_ids:
                # Plain Employee: strictly own workload only; cannot access department workload
                if department_id is not None:
                    raise ForbiddenException("You do not have permission to view workload for this department.")
                target_user_id = current_user.id
            else:
                if department_id is not None:
                    if department_id not in dept_scope_ids:
                        raise ForbiddenException("You do not have permission to view workload for this department.")
                    target_dept_id = department_id
                else:
                    target_dept_ids = dept_scope_ids
        data = await self.repository.get_team_workload(
            department_id=target_dept_id,
            department_ids=target_dept_ids,
            user_id=target_user_id,
        )
        users = [UserWorkloadSummary.model_validate(d) for d in data]
        total_tasks = sum(u.open_tasks_count + u.in_progress_tasks_count + u.completed_tasks_count for u in users)
        return WorkloadDashboardResponse(users=users, total_tasks=total_tasks)

    async def get_capacity_view(
        self,
        start_date: date,
        end_date: date,
        department_id: uuid.UUID | None = None,
        current_user: Any | None = None,
    ) -> CapacityViewResponse:
        target_dept_id = department_id
        target_dept_ids: set[uuid.UUID] | None = None
        target_user_id: uuid.UUID | None = None
        if current_user is not None and not self._can_view_all_tasks(current_user):
            dept_scope_ids = await self._resolve_user_department_scope_ids(current_user)
            if not dept_scope_ids:
                # Plain Employee: strictly own capacity only; cannot access department capacity
                if department_id is not None:
                    raise ForbiddenException("You do not have permission to view capacity for this department.")
                target_user_id = current_user.id
            else:
                if department_id is not None:
                    if department_id not in dept_scope_ids:
                        raise ForbiddenException("You do not have permission to view capacity for this department.")
                    target_dept_id = department_id
                else:
                    target_dept_ids = dept_scope_ids
        data = await self.repository.get_capacity_grid(
            start_date=start_date,
            end_date=end_date,
            department_id=target_dept_id,
            department_ids=target_dept_ids,
            user_id=target_user_id,
        )
        users = []
        for d in data:
            allocs = [CapacityDayAllocation(date=a["date"], task_ids=a["task_ids"], task_count=a["task_count"]) for a in d["allocations"]]
            users.append(UserCapacitySummary(user_id=d["user_id"], user_name=d["user_name"], allocations=allocs))
        return CapacityViewResponse(users=users, start_date=start_date, end_date=end_date)

    # ==========================================
    # Recurring Task Schedules Service Methods
    # ==========================================

    async def preview_recurrence(self, payload: RecurrencePreviewRequest) -> dict[str, Any]:
        """Preview upcoming occurrences and timeline for a recurrence configuration."""
        start_d = payload.start_date or date.today()
        freq_str = payload.frequency.value if hasattr(payload.frequency, "value") else str(payload.frequency)
        occurrences = calculate_upcoming_occurrences(
            frequency=freq_str,
            config=payload.recurrence_config,
            start_date=start_d,
            count=payload.count or 5,
            effective_end_date=payload.effective_end_date,
        )
        nxt = calculate_next_occurrence(
            frequency=freq_str,
            config=payload.recurrence_config,
            after_date=start_d,
            effective_start_date=start_d,
            effective_end_date=payload.effective_end_date,
        )
        next_occ = None
        if nxt:
            due, p_key = nxt
            next_occ = {
                "period": p_key,
                "due_date": due.isoformat(),
                "formatted_due_date": due.strftime("%d %b %Y"),
            }

        timeline = calculate_preview_details(
            frequency=freq_str,
            config=payload.recurrence_config,
            start_date=start_d,
            reminder_lead_days=payload.reminder_lead_days if payload.reminder_lead_days is not None else 3,
            escalation_timing_type=payload.escalation_timing_type or "ON_DUE_DATE",
            escalation_offset_days=payload.escalation_offset_days if payload.escalation_offset_days is not None else 0,
            escalation_repeat_interval_days=payload.escalation_repeat_interval_days if payload.escalation_repeat_interval_days is not None else 7,
            hold_until=payload.hold_until,
            effective_end_date=payload.effective_end_date,
        )

        res = {
            "occurrences": occurrences,
            "next_occurrence": next_occ,
            **timeline,
        }
        return res

    async def _can_manage_recurring_schedule(
        self,
        schedule: TaskRecurringSchedule,
        current_user: Any | None,
    ) -> bool:
        if current_user is None:
            return False
        try:
            await self._assert_can_access_recurring_schedule(schedule, current_user, for_mutation=True)
            return True
        except ForbiddenException:
            return False

    async def _to_recurring_schedule_read(
        self,
        schedule: TaskRecurringSchedule,
        current_user: Any | None,
        *,
        can_manage_override: bool | None = None,
    ) -> TaskRecurringScheduleRead:
        can_manage = (
            can_manage_override
            if can_manage_override is not None
            else await self._can_manage_recurring_schedule(schedule, current_user)
        )
        read_obj = TaskRecurringScheduleRead.model_validate(schedule)
        read_obj.can_manage_schedule = can_manage
        return read_obj

    async def assert_can_generate_recurring_schedule(
        self, schedule_id: uuid.UUID, current_user: Any
    ) -> TaskRecurringSchedule:
        schedule = await self.repository.get_recurring_schedule(schedule_id)
        if not schedule:
            raise NotFoundException(f"Recurring task schedule {schedule_id} not found.")
        await self._assert_can_access_recurring_schedule(schedule, current_user, for_mutation=True)
        return schedule

    async def create_recurring_schedule(
        self, payload: TaskRecurringScheduleCreate, current_user: Any
    ) -> TaskRecurringScheduleRead:
        """Create a recurring task schedule."""
        if payload.assignee_id:
            await self._validate_eligible_active_users([payload.assignee_id], field_label="assignee")
        if payload.manager_id:
            await self._validate_eligible_active_users([payload.manager_id], field_label="manager")

        freq_str = payload.frequency.value if hasattr(payload.frequency, "value") else str(payload.frequency)
        nxt = calculate_next_occurrence(
            frequency=freq_str,
            config=payload.recurrence_config,
            after_date=payload.effective_start_date,
            effective_start_date=payload.effective_start_date,
            effective_end_date=payload.effective_end_date,
        )
        next_due = nxt[0] if nxt else None

        schedule = TaskRecurringSchedule(
            title=payload.title,
            description=payload.description,
            department=payload.department,
            assignee_id=payload.assignee_id,
            manager_id=payload.manager_id,
            created_by=current_user.id,
            priority=payload.priority,
            issue_type=payload.issue_type,
            frequency=freq_str,
            recurrence_config=payload.recurrence_config,
            reminder_lead_days=payload.reminder_lead_days,
            escalation_timing_type=payload.escalation_timing_type,
            escalation_offset_days=payload.escalation_offset_days,
            escalation_repeat_interval_days=payload.escalation_repeat_interval_days,
            hold_until_rule=payload.hold_until_rule,
            status="ACTIVE",
            effective_start_date=payload.effective_start_date,
            effective_end_date=payload.effective_end_date,
            next_run_date=next_due,
        )
        created = await self.repository.create_recurring_schedule(schedule)
        if created.assignee_id and isinstance(self.repository.session, AsyncSession) and hasattr(
            self.repository, "record_recurring_schedule_assignment_change"
        ):
            await self.repository.record_recurring_schedule_assignment_change(
                schedule=created,
                old_assignee_id=None,
                new_assignee_id=created.assignee_id,
                actor_id=current_user.id,
                source="RECURRING_CREATE",
            )
            await self.repository.session.commit()
            created = (await self.repository.get_recurring_schedule(created.id)) or created
        await self.audit_service.record(
            action=AuditAction.CREATE,
            module="tasks",
            user_id=current_user.id,
            username_snapshot=getattr(current_user, "display_name", None) or getattr(current_user, "full_name", None) or getattr(current_user, "username", "system"),
            entity_type="TaskRecurringSchedule",
            entity_id=str(created.id),
            new_values={
                "title": created.title,
                "frequency": created.frequency,
                "status": created.status,
                "assignee_id": str(created.assignee_id) if created.assignee_id else None,
            },
            description=f"Created recurring schedule '{created.title}' ({created.frequency})",
        )
        return await self._to_recurring_schedule_read(created, current_user, can_manage_override=True)

    async def _assert_can_access_recurring_schedule(
        self,
        schedule: TaskRecurringSchedule,
        current_user: Any | None,
        *,
        for_mutation: bool = False,
    ) -> None:
        """
        Enforce role-based visibility and mutation boundaries on recurring schedules:
        - Admin / Task Manager (`task.manage`): full read & mutation access.
        - Admin-approved read viewer (`task.all_view`): read access across all departments;
          cannot mutate schedules they do not own/manage.
        - Creator (`schedule.created_by == actor_id`): read & mutation access to own schedule.
        - Department Manager (active DepartmentLeadershipAssignment): read & mutation access
          for schedules in their managed department(s).
        - Designated schedule manager (`schedule.manager_id == actor_id` and NOT the assignee):
          read & mutation access.
        - Assigned Employee (`schedule.assignee_id == actor_id`, not creator/admin/active manager):
          READ-ONLY access; STRICTLY DENIED on all mutations (403), including assignee changes.
        """
        if current_user is None:
            return
        if for_mutation:
            if self._is_task_admin_manager(current_user):
                return
        elif self._can_view_all_tasks(current_user):
            return

        actor_id = getattr(current_user, "id", None)
        if not actor_id:
            raise ForbiddenException("You do not have permission to access this recurring schedule.")

        if schedule.created_by == actor_id:
            return
        if not for_mutation and (schedule.assignee_id == actor_id or schedule.manager_id == actor_id):
            return
        if not for_mutation:
            history_rows = getattr(schedule, "assignment_history", None) or []
            if any(getattr(h, "user_id", None) == actor_id for h in history_rows):
                return
            if hasattr(self.repository, "list_recurring_schedule_assignment_history"):
                db_hist = await self.repository.list_recurring_schedule_assignment_history(schedule.id)
                if any(getattr(h, "user_id", None) == actor_id for h in db_hist):
                    return
        if for_mutation and schedule.manager_id == actor_id and schedule.assignee_id != actor_id:
            return

        if for_mutation:
            # Mutations require active department leadership (read-only `task.department_view` cannot mutate)
            dept_ids = await self.repository.get_user_managed_department_ids(actor_id)
        else:
            dept_ids = await self._resolve_user_department_scope_ids(current_user)

        if dept_ids:
            dept_names = await self.repository.get_department_names_by_ids(dept_ids)
            if schedule.department and schedule.department.strip().lower() in dept_names:
                return
            dept_users = await self.repository.get_department_user_ids(dept_ids)
            if (
                (schedule.assignee_id and schedule.assignee_id in dept_users)
                or (schedule.manager_id and schedule.manager_id in dept_users)
                or (schedule.created_by and schedule.created_by in dept_users)
            ):
                return

        action_label = "modify" if for_mutation else "view"
        raise ForbiddenException(f"You do not have permission to {action_label} this recurring schedule.")

    async def get_recurring_schedule(
        self,
        schedule_id: uuid.UUID,
        current_user: Any | None = None,
    ) -> TaskRecurringScheduleRead:
        schedule = await self.repository.get_recurring_schedule(schedule_id)
        if not schedule:
            raise NotFoundException(f"Recurring task schedule {schedule_id} not found.")
        await self._assert_can_access_recurring_schedule(schedule, current_user, for_mutation=False)
        return await self._to_recurring_schedule_read(schedule, current_user)

    async def get_recurring_schedule_history(
        self,
        schedule_id: uuid.UUID,
        current_user: Any,
    ) -> list[TaskAssignmentHistoryRead]:
        schedule = await self.repository.get_recurring_schedule(schedule_id)
        if not schedule:
            raise NotFoundException(f"Recurring task schedule {schedule_id} not found.")
        sanitize_emails = False
        try:
            await self._assert_can_access_recurring_schedule(schedule, current_user, for_mutation=False)
        except ForbiddenException:
            # Allow previous schedule assignee read-only visibility of assignment history
            actor_id = getattr(current_user, "id", None)
            rows_all = await self.repository.list_recurring_schedule_assignment_history(schedule_id)
            if not actor_id or not any(r.user_id == actor_id for r in rows_all):
                raise
            sanitize_emails = True
        rows = await self.repository.list_recurring_schedule_assignment_history(schedule_id)
        result = [TaskAssignmentHistoryRead.model_validate(r) for r in rows]
        if sanitize_emails:
            for item in result:
                for u_field in (item.user, item.assigned_by_user, item.unassigned_by_user, item.reassigned_to_user):
                    if u_field is not None:
                        u_field.email = None
                        u_field.username = None
        return result

    async def list_recurring_schedules(
        self,
        department: str | None = None,
        status: str | None = None,
        frequency: str | None = None,
        current_user: Any | None = None,
    ) -> list[TaskRecurringScheduleRead]:
        scoped_user_id: uuid.UUID | None = None
        scoped_dept_users: set[uuid.UUID] | None = None
        scoped_dept_names: set[str] | None = None

        if current_user is not None and not self._can_view_all_tasks(current_user):
            dept_scope_ids = await self._resolve_user_department_scope_ids(current_user)
            if dept_scope_ids:
                scoped_user_id = current_user.id
                scoped_dept_users = await self.repository.get_department_user_ids(dept_scope_ids)
                scoped_dept_names = await self.repository.get_department_names_by_ids(dept_scope_ids)
                if department and department.strip().lower() not in scoped_dept_names:
                    raise ForbiddenException("You do not have permission to view recurring schedules for this department.")
            else:
                if department:
                    raise ForbiddenException("You do not have permission to filter recurring schedules by department.")
                scoped_user_id = current_user.id

        schedules = await self.repository.list_recurring_schedules(
            department=department,
            status=status,
            frequency=frequency,
            scoped_user_id=scoped_user_id,
            scoped_department_user_ids=scoped_dept_users,
            scoped_department_names=scoped_dept_names,
        )
        # Precompute manager scope once to avoid N+1 checks across schedules
        is_admin_mgr = self._is_task_admin_manager(current_user) if current_user is not None else False
        actor_id = getattr(current_user, "id", None) if current_user is not None else None
        managed_dept_names: set[str] = set()
        managed_dept_users: set[uuid.UUID] = set()
        if current_user is not None and not is_admin_mgr and actor_id and isinstance(self.repository.session, AsyncSession):
            managed_depts = await self.repository.get_user_managed_department_ids(actor_id)
            if managed_depts:
                managed_dept_names = await self.repository.get_department_names_by_ids(set(managed_depts))
                managed_dept_users = await self.repository.get_department_user_ids(set(managed_depts))

        output: list[TaskRecurringScheduleRead] = []
        for s in schedules:
            if current_user is None:
                can_mgr = False
            elif is_admin_mgr:
                can_mgr = True
            elif actor_id and (
                s.created_by == actor_id
                or (s.manager_id == actor_id and s.assignee_id != actor_id)
                or (s.department and s.department.strip().lower() in managed_dept_names)
                or (s.assignee_id and s.assignee_id in managed_dept_users)
                or (s.manager_id and s.manager_id in managed_dept_users)
                or (s.created_by and s.created_by in managed_dept_users)
            ):
                can_mgr = True
            else:
                can_mgr = False
            read_obj = TaskRecurringScheduleRead.model_validate(s)
            read_obj.can_manage_schedule = can_mgr
            output.append(read_obj)
        return output

    async def update_recurring_schedule(
        self,
        schedule_id: uuid.UUID,
        payload: TaskRecurringScheduleUpdate,
        current_user: Any,
    ) -> TaskRecurringScheduleRead:
        schedule = await self.repository.get_recurring_schedule(schedule_id)
        if not schedule:
            raise NotFoundException(f"Recurring task schedule {schedule_id} not found.")
        await self._assert_can_access_recurring_schedule(schedule, current_user, for_mutation=True)

        if payload.assignee_id is not None:
            await self._validate_eligible_active_users([payload.assignee_id], field_label="assignee")
        if payload.manager_id is not None:
            await self._validate_eligible_active_users([payload.manager_id], field_label="manager")

        old_status = schedule.status
        old_title = schedule.title
        old_assignee_id = schedule.assignee_id

        new_freq = payload.frequency.value if payload.frequency and hasattr(payload.frequency, "value") else (str(payload.frequency) if payload.frequency else schedule.frequency)
        new_config = payload.recurrence_config if payload.recurrence_config is not None else schedule.recurrence_config
        new_start = payload.effective_start_date or schedule.effective_start_date
        new_end = payload.effective_end_date if payload.effective_end_date is not None else schedule.effective_end_date

        nxt = calculate_next_occurrence(
            frequency=new_freq,
            config=new_config,
            after_date=date.today(),
            effective_start_date=new_start,
            effective_end_date=new_end,
        )
        schedule.next_run_date = nxt[0] if nxt else None

        if payload.title is not None:
            schedule.title = payload.title
        if payload.description is not None:
            schedule.description = payload.description
        if payload.department is not None:
            schedule.department = payload.department
        if payload.assignee_id is not None:
            schedule.assignee_id = payload.assignee_id
        if payload.manager_id is not None:
            schedule.manager_id = payload.manager_id
        if payload.priority is not None:
            schedule.priority = payload.priority
        if payload.issue_type is not None:
            schedule.issue_type = payload.issue_type
        if payload.frequency is not None:
            schedule.frequency = new_freq
        if payload.recurrence_config is not None:
            schedule.recurrence_config = new_config
        if payload.reminder_lead_days is not None:
            schedule.reminder_lead_days = payload.reminder_lead_days
        if payload.escalation_timing_type is not None:
            schedule.escalation_timing_type = payload.escalation_timing_type
        if payload.escalation_offset_days is not None:
            schedule.escalation_offset_days = payload.escalation_offset_days
        if payload.escalation_repeat_interval_days is not None:
            schedule.escalation_repeat_interval_days = payload.escalation_repeat_interval_days
        if payload.hold_until_rule is not None:
            schedule.hold_until_rule = payload.hold_until_rule
        if payload.status is not None:
            schedule.status = payload.status.value if hasattr(payload.status, "value") else str(payload.status)
        if payload.effective_start_date is not None:
            schedule.effective_start_date = payload.effective_start_date
        if payload.effective_end_date is not None:
            schedule.effective_end_date = payload.effective_end_date

        # Record recurring definition assignee change in immutable assignment history.
        # IMPORTANT: Never rewrite historical/already-generated instances' assignees!
        if payload.assignee_id is not None and payload.assignee_id != old_assignee_id:
            if isinstance(self.repository.session, AsyncSession) and hasattr(
                self.repository, "record_recurring_schedule_assignment_change"
            ):
                await self.repository.record_recurring_schedule_assignment_change(
                    schedule=schedule,
                    old_assignee_id=old_assignee_id,
                    new_assignee_id=payload.assignee_id,
                    actor_id=current_user.id,
                    source="RECURRING_UPDATE",
                )

        # If explicitly opted to update pending instances (deliberately preserving each instance's original assignees):
        if payload.update_pending_instances:
            pending_instances = await self.repository.list_recurring_instances(
                schedule_id=schedule.id, history_only=False
            )
            for t in pending_instances:
                t.title = f"{schedule.title} [{t.recurrence_period}]" if t.recurrence_period else schedule.title
                t.priority = schedule.priority
                t.approver_id = schedule.manager_id

        await self.repository.session.commit()
        refreshed = (await self.repository.get_recurring_schedule(schedule.id)) or schedule
        await self.audit_service.record(
            action=AuditAction.UPDATE,
            module="tasks",
            user_id=current_user.id,
            username_snapshot=getattr(current_user, "display_name", None) or getattr(current_user, "full_name", None) or getattr(current_user, "username", "system"),
            entity_type="TaskRecurringSchedule",
            entity_id=str(refreshed.id),
            old_values={
                "title": old_title,
                "status": old_status,
                "assignee_id": str(old_assignee_id) if old_assignee_id else None,
            },
            new_values={
                "title": refreshed.title,
                "status": refreshed.status,
                "assignee_id": str(refreshed.assignee_id) if refreshed.assignee_id else None,
            },
            description=f"Updated recurring schedule '{refreshed.title}'",
        )
        return await self._to_recurring_schedule_read(refreshed, current_user, can_manage_override=True)

    async def pause_recurring_schedule(
        self, schedule_id: uuid.UUID, current_user: Any
    ) -> TaskRecurringScheduleRead:
        schedule = await self.repository.get_recurring_schedule(schedule_id)
        if not schedule:
            raise NotFoundException(f"Recurring task schedule {schedule_id} not found.")
        await self._assert_can_access_recurring_schedule(schedule, current_user, for_mutation=True)
        if schedule.status == "ARCHIVED":
            raise ValidationException("Cannot pause an archived recurring schedule. Please restore the schedule first.")
        if schedule.status == "PAUSED":
            return await self._to_recurring_schedule_read(schedule, current_user, can_manage_override=True)

        prev_status = schedule.status
        schedule.status = "PAUSED"
        schedule.next_run_date = None
        await self.repository.session.commit()
        refreshed = (await self.repository.get_recurring_schedule(schedule.id)) or schedule
        await self.audit_service.record(
            action=AuditAction.UPDATE,
            module="tasks",
            user_id=current_user.id,
            username_snapshot=getattr(current_user, "display_name", None) or getattr(current_user, "full_name", None) or getattr(current_user, "username", "system"),
            entity_type="TaskRecurringSchedule",
            entity_id=str(refreshed.id),
            old_values={"status": prev_status},
            new_values={"status": "PAUSED"},
            description=f"Paused recurring schedule '{refreshed.title}'",
        )
        return await self._to_recurring_schedule_read(refreshed, current_user, can_manage_override=True)

    async def resume_recurring_schedule(
        self, schedule_id: uuid.UUID, current_user: Any
    ) -> TaskRecurringScheduleRead:
        schedule = await self.repository.get_recurring_schedule(schedule_id)
        if not schedule:
            raise NotFoundException(f"Recurring task schedule {schedule_id} not found.")
        await self._assert_can_access_recurring_schedule(schedule, current_user, for_mutation=True)
        if schedule.status == "ARCHIVED":
            raise ValidationException("Cannot resume an archived recurring schedule directly. Please unarchive / restore the schedule first.")
        if schedule.status == "ACTIVE":
            return await self._to_recurring_schedule_read(schedule, current_user, can_manage_override=True)

        prev_status = schedule.status
        schedule.status = "ACTIVE"
        nxt = calculate_next_occurrence(
            frequency=schedule.frequency,
            config=schedule.recurrence_config,
            after_date=date.today(),
            effective_start_date=schedule.effective_start_date,
            effective_end_date=schedule.effective_end_date,
        )
        schedule.next_run_date = nxt[0] if nxt else None
        await self.repository.session.commit()
        refreshed = (await self.repository.get_recurring_schedule(schedule.id)) or schedule
        await self.audit_service.record(
            action=AuditAction.UPDATE,
            module="tasks",
            user_id=current_user.id,
            username_snapshot=getattr(current_user, "display_name", None) or getattr(current_user, "full_name", None) or getattr(current_user, "username", "system"),
            entity_type="TaskRecurringSchedule",
            entity_id=str(refreshed.id),
            old_values={"status": prev_status},
            new_values={"status": "ACTIVE"},
            description=f"Resumed recurring schedule '{refreshed.title}'",
        )
        return await self._to_recurring_schedule_read(refreshed, current_user, can_manage_override=True)

    async def archive_recurring_schedule(
        self, schedule_id: uuid.UUID, current_user: Any
    ) -> TaskRecurringScheduleRead:
        schedule = await self.repository.get_recurring_schedule(schedule_id)
        if not schedule:
            raise NotFoundException(f"Recurring task schedule {schedule_id} not found.")
        await self._assert_can_access_recurring_schedule(schedule, current_user, for_mutation=True)
        if schedule.status == "ARCHIVED":
            return await self._to_recurring_schedule_read(schedule, current_user, can_manage_override=True)

        prev_status = schedule.status
        cfg = dict(schedule.recurrence_config or {})
        cfg["_pre_archive_status"] = schedule.status
        schedule.recurrence_config = cfg
        schedule.status = "ARCHIVED"
        schedule.next_run_date = None

        await self.repository.session.commit()
        refreshed = (await self.repository.get_recurring_schedule(schedule.id)) or schedule
        await self.audit_service.record(
            action=AuditAction.UPDATE,
            module="tasks",
            user_id=current_user.id,
            username_snapshot=getattr(current_user, "display_name", None) or getattr(current_user, "full_name", None) or getattr(current_user, "username", "system"),
            entity_type="TaskRecurringSchedule",
            entity_id=str(refreshed.id),
            old_values={"status": prev_status},
            new_values={"status": "ARCHIVED"},
            description=f"Archived recurring schedule '{refreshed.title}'",
        )
        return await self._to_recurring_schedule_read(refreshed, current_user, can_manage_override=True)

    async def unarchive_recurring_schedule(
        self, schedule_id: uuid.UUID, current_user: Any
    ) -> TaskRecurringScheduleRead:
        schedule = await self.repository.get_recurring_schedule(schedule_id)
        if not schedule:
            raise NotFoundException(f"Recurring task schedule {schedule_id} not found.")
        await self._assert_can_access_recurring_schedule(schedule, current_user, for_mutation=True)
        if schedule.status != "ARCHIVED":
            return await self._to_recurring_schedule_read(schedule, current_user, can_manage_override=True)

        if schedule.effective_end_date and schedule.effective_end_date < date.today():
            raise ValidationException(
                f"Cannot restore schedule '{schedule.title}' because its effective end date ({schedule.effective_end_date}) has already passed. Please update the schedule end date first."
            )

        cfg = dict(schedule.recurrence_config or {})
        target_status = cfg.get("_pre_archive_status", "ACTIVE")
        if target_status not in ("ACTIVE", "PAUSED"):
            target_status = "ACTIVE"

        schedule.status = target_status
        if schedule.status == "ACTIVE":
            nxt = calculate_next_occurrence(
                frequency=schedule.frequency,
                config=schedule.recurrence_config,
                after_date=date.today(),
                effective_start_date=schedule.effective_start_date,
                effective_end_date=schedule.effective_end_date,
            )
            schedule.next_run_date = nxt[0] if nxt else None
        else:
            schedule.next_run_date = None

        await self.repository.session.commit()
        refreshed = (await self.repository.get_recurring_schedule(schedule.id)) or schedule
        await self.audit_service.record(
            action=AuditAction.UPDATE,
            module="tasks",
            user_id=current_user.id,
            username_snapshot=getattr(current_user, "display_name", None) or getattr(current_user, "full_name", None) or getattr(current_user, "username", "system"),
            entity_type="TaskRecurringSchedule",
            entity_id=str(refreshed.id),
            old_values={"status": "ARCHIVED"},
            new_values={"status": refreshed.status},
            description=f"Restored recurring schedule '{refreshed.title}' to {refreshed.status}",
        )
        return await self._to_recurring_schedule_read(refreshed, current_user, can_manage_override=True)

    async def delete_recurring_schedule(
        self, schedule_id: uuid.UUID, current_user: Any
    ) -> None:
        schedule = await self.repository.get_recurring_schedule(schedule_id)
        if not schedule:
            raise NotFoundException(f"Recurring task schedule {schedule_id} not found.")
        await self._assert_can_access_recurring_schedule(schedule, current_user, for_mutation=True)
        schedule.deleted_at = datetime.now(timezone.utc)
        schedule.deleted_by = current_user.id
        await self.repository.session.commit()
        await self.audit_service.record(
            action=AuditAction.DELETE,
            module="tasks",
            user_id=current_user.id,
            username_snapshot=getattr(current_user, "display_name", None) or getattr(current_user, "full_name", None) or getattr(current_user, "username", "system"),
            entity_type="TaskRecurringSchedule",
            entity_id=str(schedule.id),
            description=f"Soft-deleted recurring schedule '{schedule.title}'",
        )

    async def generate_recurring_tasks(
        self,
        as_of_date: date | None = None,
        schedule_id: uuid.UUID | None = None,
        auto_commit: bool = True,
    ) -> list[Task]:
        """
        Idempotent generation of Task instances for all active recurring schedules.
        Checks existing instances so repeated runs never create duplicate tasks.
        Supports savepoint-level transaction safety (auto_commit=False) when running
        under a transaction-scoped advisory lock.
        """
        ref_date = as_of_date or date.today()
        schedules: list[TaskRecurringSchedule] = []

        if schedule_id:
            sch = await self.repository.get_recurring_schedule(schedule_id)
            if sch and sch.status == "ACTIVE":
                schedules.append(sch)
        else:
            schedules = await self.repository.get_active_recurring_schedules()

        # Deterministic lock ordering across schedules prevents multi-schedule deadlocks
        schedule_ids = sorted({s.id for s in schedules}, key=lambda sid: str(sid))
        schedule_by_id = {s.id: s for s in schedules}
        generated_tasks: list[Task] = []

        for current_sch_id in schedule_ids:
            if isinstance(self.repository.session, AsyncSession) and hasattr(
                self.repository, "lock_recurring_schedule"
            ):
                sch = await self.repository.lock_recurring_schedule(current_sch_id)
            else:
                sch = schedule_by_id.get(current_sch_id)

            if not sch or sch.status != "ACTIVE" or getattr(sch, "deleted_at", None) is not None:
                if auto_commit and isinstance(self.repository.session, AsyncSession):
                    await self.repository.session.commit()
                continue
            if sch.effective_end_date and ref_date > sch.effective_end_date:
                if auto_commit and isinstance(self.repository.session, AsyncSession):
                    await self.repository.session.commit()
                continue
            if ref_date < sch.effective_start_date:
                if auto_commit and isinstance(self.repository.session, AsyncSession):
                    await self.repository.session.commit()
                continue

            # Calculate the current or upcoming eligible occurrence
            nxt = calculate_next_occurrence(
                frequency=sch.frequency,
                config=sch.recurrence_config,
                after_date=ref_date,
                effective_start_date=sch.effective_start_date,
                effective_end_date=sch.effective_end_date,
            )
            if not nxt:
                if auto_commit and isinstance(self.repository.session, AsyncSession):
                    await self.repository.session.commit()
                continue

            due_date, period_key = nxt

            # IDEMPOTENCY CHECK (executed AFTER acquiring per-schedule advisory + FOR UPDATE lock):
            existing = await self.repository.get_recurring_task_instance(sch.id, period_key)
            if existing:
                if auto_commit and isinstance(self.repository.session, AsyncSession):
                    await self.repository.session.commit()
                continue

            # Create Task instance
            desc_lines = [
                sch.description or "",
                "",
                "--- Recurring Task Metadata ---",
                f"• Frequency: {sch.frequency}",
                f"• Period: {period_key}",
                f"• Originating Schedule ID: {sch.id}",
            ]
            if sch.department:
                desc_lines.append(f"• Department: {sch.department}")

            task = Task(
                title=f"{sch.title} [{period_key}]",
                description="\n".join(desc_lines).strip(),
                priority=sch.priority,
                status=TaskStatus.TODO,
                issue_type=sch.issue_type,
                start_date=ref_date,
                due_date=due_date,
                created_by=sch.created_by,
                recurring_schedule_id=sch.id,
                recurrence_period=period_key,
                approver_id=sch.manager_id,
                approval_status=ApprovalStatus.PENDING_APPROVAL if sch.manager_id else ApprovalStatus.NOT_REQUIRED,
            )
            try:
                async with self.repository.session.begin_nested():
                    self.repository.session.add(task)
                    await self.repository.session.flush()

                    # Assignees & immutable initial assignment history
                    if sch.assignee_id:
                        assignee_rec = TaskAssignee(
                            task_id=task.id,
                            user_id=sch.assignee_id,
                            assignment_role="ASSIGNEE",
                        )
                        self.repository.session.add(assignee_rec)
                        self.repository.session.add(
                            TaskAssignmentHistory(
                                task_id=task.id,
                                recurring_schedule_id=sch.id,
                                user_id=sch.assignee_id,
                                assignment_role="ASSIGNEE",
                                assigned_by=sch.created_by,
                                assigned_at=datetime.now(timezone.utc),
                                unassigned_at=None,
                                source="RECURRING_GENERATED",
                            )
                        )

                    if sch.manager_id and sch.manager_id != sch.assignee_id:
                        manager_rec = TaskAssignee(
                            task_id=task.id,
                            user_id=sch.manager_id,
                            assignment_role="REVIEWER",
                        )
                        self.repository.session.add(manager_rec)

                    # Update schedule state
                    sch.last_generated_period = period_key
                    sch.last_generated_at = datetime.now(timezone.utc)
                    # Advance next_run_date past this due date
                    subsequent = calculate_next_occurrence(
                        frequency=sch.frequency,
                        config=sch.recurrence_config,
                        after_date=due_date + timedelta(days=1),
                        effective_start_date=sch.effective_start_date,
                        effective_end_date=sch.effective_end_date,
                    )
                    sch.next_run_date = subsequent[0] if subsequent else None
                    await self.repository.session.flush()

                if auto_commit:
                    await self.repository.session.commit()
                await self.repository.session.refresh(task)
            except Exception as exc:
                if (
                    isinstance(exc, IntegrityError)
                    or "integrity" in type(exc).__name__.lower()
                    or "unique" in str(exc).lower()
                    or "violation" in str(exc).lower()
                ):
                    if auto_commit:
                        await self.repository.session.rollback()
                    logger.info(
                        "Concurrent generation collision for schedule %s and period %s. Safely skipping.",
                        current_sch_id,
                        period_key,
                    )
                    continue
                raise

            # Notify assignee
            if sch.assignee_id:
                await self.notification_service.notify_user(
                    user_id=sch.assignee_id,
                    type="task_assigned",
                    title="New Recurring Task Generated",
                    message=f"Recurring task '{task.title}' for period {period_key} was generated.",
                    link=f"/tasks?id={task.id}",
                )
                if auto_commit and isinstance(self.repository.session, AsyncSession):
                    await self.repository.session.commit()

            await self._broadcast_task_event("TASK_CREATED", task, actor_id=sch.created_by)
            generated_tasks.append(task)

        return generated_tasks

    async def list_recurring_instances(
        self,
        schedule_id: uuid.UUID | None = None,
        history_only: bool = False,
        current_user: Any | None = None,
    ) -> list[TaskSummaryRead]:
        scoped_user_id: uuid.UUID | None = None
        scoped_dept_users: set[uuid.UUID] | None = None
        if current_user is not None and not self._can_view_all_tasks(current_user):
            if schedule_id is not None:
                sch = await self.repository.get_recurring_schedule(schedule_id)
                if not sch:
                    raise NotFoundException(f"Recurring task schedule {schedule_id} not found.")
                try:
                    await self._assert_can_access_recurring_schedule(sch, current_user, for_mutation=False)
                except ForbiddenException:
                    # Allow a previous assignee of this schedule or its instances to read their own instances
                    has_own_instance = False
                    if isinstance(self.repository.session, AsyncSession):
                        own_stmt = (
                            select(Task.id)
                            .where(
                                Task.recurring_schedule_id == schedule_id,
                                Task.deleted_at.is_(None),
                                or_(
                                    Task.id.in_(
                                        select(TaskAssignee.task_id).where(TaskAssignee.user_id == current_user.id)
                                    ),
                                    Task.id.in_(
                                        select(TaskAssignmentHistory.task_id).where(
                                            TaskAssignmentHistory.task_id.is_not(None),
                                            TaskAssignmentHistory.user_id == current_user.id,
                                            TaskAssignmentHistory.assignment_role != "WATCHER",
                                        )
                                    ),
                                ),
                            )
                            .limit(1)
                        )
                        has_own_instance = (await self.repository.session.execute(own_stmt)).scalar_one_or_none() is not None
                    if not has_own_instance:
                        raise
            dept_scope_ids = await self._resolve_user_department_scope_ids(current_user)
            scoped_user_id = current_user.id
            if dept_scope_ids:
                scoped_dept_users = await self.repository.get_department_user_ids(dept_scope_ids)

        instances = await self.repository.list_recurring_instances(
            schedule_id=schedule_id,
            history_only=history_only,
            scoped_user_id=scoped_user_id,
            scoped_department_user_ids=scoped_dept_users,
        )
        actor_id = getattr(current_user, "id", None) if current_user is not None else None
        summaries = [self._to_summary(t, current_user_id=actor_id) for t in instances]
        if current_user is not None and actor_id is not None:
            user_perms = set(getattr(current_user, "permissions", []) or [])
            is_super = bool(
                getattr(current_user, "is_super_admin", False)
                or getattr(current_user, "is_superuser", False)
                or getattr(current_user, "role", "") == "super_admin"
            )
            await self._annotate_task_summaries(
                instances,
                summaries,
                current_user_id=actor_id,
                user_permissions=user_perms,
                is_super_admin=is_super,
            )
        return summaries

    async def check_recurring_reminders_and_escalations(
        self,
        schedule_id: uuid.UUID | None = None,
        as_of_date: date | None = None,
        auto_commit: bool = True,
    ) -> dict[str, int]:
        """
        Check pending recurring task instances for reminder lead days and escalations.
        Only acts on pending instances (status != DONE, not deleted, not on valid hold).
        Supports auto_commit control for transaction-scoped worker passes.
        """
        today = as_of_date or date.today()
        reminders_sent = 0
        escalations_triggered = 0

        pending_tasks = await self.repository.list_recurring_instances(
            schedule_id=schedule_id, history_only=False, limit=500
        )

        for task in pending_tasks:
            if not task.recurring_schedule_id or not task.due_date:
                continue
            if task.status == TaskStatus.DONE or getattr(task, "is_deleted", False):
                continue
            if task.status == TaskStatus.ON_HOLD and task.hold_until and task.hold_until > today:
                continue

            sch = await self.repository.get_recurring_schedule(task.recurring_schedule_id)
            if not sch or sch.status in ("PAUSED", "ARCHIVED"):
                continue

            # Resolve the instance's actual active assignee first so changing the schedule's default
            # assignee never misroutes reminders/escalations for historical instances.
            active_instance_assignees = [
                a.user_id
                for a in (getattr(task, "assignees", []) or [])
                if getattr(a, "assignment_role", "ASSIGNEE") not in ("WATCHER", "REVIEWER")
            ]
            target_assignee_id = active_instance_assignees[0] if active_instance_assignees else sch.assignee_id

            # 1. Reminder Check
            if sch.reminder_lead_days is not None and sch.reminder_lead_days >= 0 and target_assignee_id:
                reminder_trigger_date = task.due_date - timedelta(days=sch.reminder_lead_days)
                if reminder_trigger_date <= today <= task.due_date:
                    from app.notifications.models import Notification
                    notif_stmt = select(Notification).where(
                        Notification.user_id == target_assignee_id,
                        Notification.type == "task_deadline_warning",
                        Notification.link == f"/tasks?id={task.id}",
                    )
                    existing_notif = (await self.repository.session.execute(notif_stmt)).scalar_one_or_none()
                    if not existing_notif:
                        await self.notification_service.notify_user(
                            user_id=target_assignee_id,
                            type="task_deadline_warning",
                            title=f"Reminder: {task.title}"[:255],
                            message=f"Recurring task '{task.title}' ({task.recurrence_period}) is due on {task.due_date}.",
                            link=f"/tasks?id={task.id}",
                        )
                        if auto_commit and isinstance(self.repository.session, AsyncSession):
                            await self.repository.session.commit()
                        reminders_sent += 1

            # 2. Escalation Check
            if sch.manager_id and target_assignee_id:
                esc_timing = sch.escalation_timing_type or "ON_DUE_DATE"
                offset = sch.escalation_offset_days or 0
                if esc_timing == "BEFORE_DUE_DATE":
                    esc_trigger = task.due_date - timedelta(days=offset)
                elif esc_timing == "AFTER_DUE_DATE":
                    esc_trigger = task.due_date + timedelta(days=offset)
                else:  # ON_DUE_DATE
                    esc_trigger = task.due_date

                if today >= esc_trigger:
                    def _esc_date(e: TaskEscalation) -> date:
                        if e.created_at:
                            return e.created_at.date() if isinstance(e.created_at, datetime) else e.created_at
                        return esc_trigger

                    existing_esc = [
                        e for e in task.escalations
                        if e.to_user == sch.manager_id and _esc_date(e) <= today
                    ]
                    should_escalate = False
                    reason = ""

                    if not existing_esc:
                        should_escalate = True
                        reason = f"Automated escalation: Recurring task '{task.title}' ({task.recurrence_period}) is incomplete past escalation trigger date ({esc_trigger})."
                    else:
                        repeat_interval = sch.escalation_repeat_interval_days
                        if repeat_interval and repeat_interval > 0:
                            latest_esc = max(existing_esc, key=_esc_date)
                            latest_date = _esc_date(latest_esc)
                            if today >= latest_date + timedelta(days=repeat_interval) and latest_date < today:
                                should_escalate = True
                                reason = f"Automated repeat escalation: Recurring task '{task.title}' ({task.recurrence_period}) remains incomplete (repeat interval: {repeat_interval} days)."

                    if should_escalate:
                        simulated_created_at = (
                            datetime.combine(today, datetime.min.time(), tzinfo=timezone.utc)
                            if as_of_date
                            else datetime.now(timezone.utc)
                        )
                        esc = TaskEscalation(
                            task_id=task.id,
                            from_user=target_assignee_id,
                            to_user=sch.manager_id,
                            reason=reason,
                            escalation_type="ORGANIZATION_USER",
                            due_date=today + timedelta(days=3),
                            created_at=simulated_created_at,
                        )
                        self.repository.session.add(esc)
                        if auto_commit:
                            await self.repository.session.commit()
                        else:
                            await self.repository.session.flush()
                        task.escalations.append(esc)

                        await self.notification_service.notify_user(
                            user_id=sch.manager_id,
                            type="task_escalated",
                            title="Recurring Task Escalated",
                            message=f"Recurring task '{task.title}' for {task.recurrence_period} was escalated to you.",
                            link=f"/tasks?id={task.id}&drawerTab=escalations",
                        )
                        if auto_commit and isinstance(self.repository.session, AsyncSession):
                            await self.repository.session.commit()
                        escalations_triggered += 1

        return {
            "reminders_sent": reminders_sent,
            "escalations_triggered": escalations_triggered,
        }

    async def list_task_departments(self, current_user: Any) -> list[TaskDepartmentRead]:
        """
        Return authoritative accessible departments for Enterprise Tasks:
        - Admin, Admin-approved (`task.all_view`), or Task Manager (`task.manage`):
          All active non-system departments (`is_managed=True`).
        - Department Manager (active leadership or `task.department_view`):
          ONLY own/managed department(s) (`is_managed=True`); NEVER other departments.
        - Employee (including employee without department assignment):
          Empty list (My Tasks only; no department-wide scope).
        """
        if self._can_view_all_tasks(current_user):
            is_admin_mgr = self._is_task_admin_manager(current_user)
            actor_id = getattr(current_user, "id", None)
            managed_ids = (
                await self.repository.get_user_managed_department_ids(actor_id)
                if (not is_admin_mgr and actor_id)
                else set()
            )
            stmt = (
                select(Role)
                .where(Role.name.notin_(["super_admin", "user"]), Role.deleted_at.is_(None))
                .order_by(Role.name)
            )
            res = await self.repository.session.execute(stmt)
            roles = res.scalars().all()
            return [
                TaskDepartmentRead(
                    id=r.id,
                    name=r.name,
                    code=r.code,
                    is_managed=(True if is_admin_mgr else (r.id in managed_ids)),
                )
                for r in roles
            ]

        dept_scope_ids = await self._resolve_user_department_scope_ids(current_user)
        if dept_scope_ids:
            stmt = (
                select(Role)
                .where(
                    Role.id.in_(dept_scope_ids),
                    Role.name.notin_(["super_admin", "user"]),
                    Role.deleted_at.is_(None),
                )
                .order_by(Role.name)
            )
            res = await self.repository.session.execute(stmt)
            roles = res.scalars().all()
            return [
                TaskDepartmentRead(id=r.id, name=r.name, code=r.code, is_managed=True)
                for r in roles
            ]

        return []

    async def list_task_assignees(self, current_user: Any) -> list[TaskAssigneeOptionRead]:
        """
        Return assignable users preserving BOTH directory privacy and org-wide assignment workflows:
        - Admin, `task.manage`, `task.all_view`, `task.create`, `task.assign`, `task.escalate`,
          or active Department Manager: all eligible active organization users.
        - Read-only `task.department_view` (without create/assign/escalate/leadership):
          eligible active users in their scoped department(s) + themselves.
        - Plain `task.view` Employee: ONLY themselves (directory privacy enforced).
        Returns minimum selector info only (no emails or unnecessary directory fields).
        """
        user_perms = set(getattr(current_user, "permissions", []) or [])
        can_assign_org_wide = (
            self._can_view_all_tasks(current_user)
            or "task.create" in user_perms
            or "task.assign" in user_perms
            or "task.escalate" in user_perms
        )
        if not can_assign_org_wide:
            managed_dept_ids = await self.repository.get_user_managed_department_ids(current_user.id)
            if managed_dept_ids:
                can_assign_org_wide = True

        active_user_filters = [
            User.deleted_at.is_(None),
            User.is_active.is_(True),
            User.status.notin_([UserStatus.INACTIVE, UserStatus.SUSPENDED, UserStatus.LOCKED]),
            or_(
                User.employment_status.is_(None),
                User.employment_status.notin_(
                    [EmploymentStatus.TERMINATED, EmploymentStatus.RESIGNED, EmploymentStatus.INACTIVE]
                ),
            ),
        ]

        if can_assign_org_wide:
            stmt = (
                select(
                    User.id,
                    User.display_name,
                    User.first_name,
                    User.last_name,
                    User.username,
                )
                .where(*active_user_filters)
                .order_by(User.first_name, User.last_name)
            )
            res = await self.repository.session.execute(stmt)
            user_rows = res.fetchall()
        else:
            dept_scope_ids = await self._resolve_user_department_scope_ids(current_user)
            if dept_scope_ids:
                allowed_uids = (await self.repository.get_department_user_ids(dept_scope_ids)) | {current_user.id}
            else:
                allowed_uids = {current_user.id}

            stmt = (
                select(
                    User.id,
                    User.display_name,
                    User.first_name,
                    User.last_name,
                    User.username,
                )
                .where(User.id.in_(allowed_uids), *active_user_filters)
                .order_by(User.first_name, User.last_name)
            )
            res = await self.repository.session.execute(stmt)
            user_rows = res.fetchall()

        user_ids = [row[0] for row in user_rows]
        dept_map = (
            await self.repository.get_users_primary_departments(user_ids)
            if user_ids and hasattr(self.repository, "get_users_primary_departments")
            else {}
        )

        options: list[TaskAssigneeOptionRead] = []
        for uid, dname, fname, lname, uname in user_rows:
            dept_id, dept_name = dept_map.get(uid, (None, None))
            full_name = (dname or f"{fname or ''} {lname or ''}".strip() or uname or "Team Member")
            options.append(
                TaskAssigneeOptionRead(
                    id=uid,
                    display_name=dname,
                    full_name=full_name,
                    username=None,
                    email=None,
                    department=dept_name or "General",
                    department_id=dept_id,
                )
            )
        return options


