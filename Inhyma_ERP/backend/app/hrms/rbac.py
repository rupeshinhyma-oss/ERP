"""
HRMS Centralized Role-Based Access Control (RBAC).

Enforces the HRMS Access Model:
- ADMIN: Company-wide access across all modules, all employees, all departments.
- HR: Company-wide access within HRMS modules (Attendance, Leave, Assets, Expenses, Site Visits, Payroll).
      Admin can block/grant HR's access to individual HRMS modules.
      Salary Configuration and Payroll Approval permitted only if Admin granted.
      No User Management or ERP-wide admin access.
- DEPARTMENT MANAGER: Scope restricted strictly to employees belonging to their department or reporting to them.
- EMPLOYEE: Scope restricted strictly to their own records. Cannot access other employees' data.
"""

from __future__ import annotations

from datetime import date, datetime, timedelta, timezone
import uuid
from dataclasses import dataclass, field
from typing import Optional, Set

IST = timezone(timedelta(hours=5, minutes=30))

from fastapi import Depends, HTTPException, Request, status
from sqlalchemy import and_, func, or_, select
from sqlalchemy.ext.asyncio import AsyncSession

from app.auth.dependencies import get_auth_service
from app.auth.service import AuthService
from app.database.session import get_db_session
from app.rbac.models import Role, RoleAssignmentStatus, UserRole
from app.users.models import EmploymentStatus, User, UserStatus

CANONICAL_HRMS_MODULES: tuple[str, ...] = (
    "attendance",
    "leave",
    "expenses",
    "site_visits",
    "payroll",
    "assets",
    "setup",
)


def _normalize_hrms_module(module_name: str) -> str:
    mod = (module_name or "").strip().lower().replace("-", "_")
    if mod == "site_visit":
        return "site_visits"
    if mod == "asset":
        return "assets"
    if mod == "expense":
        return "expenses"
    if mod == "payroll_setup":
        return "setup"
    return mod


async def _load_employee_location_scope(
    db: AsyncSession, user_id: uuid.UUID
) -> tuple[set[uuid.UUID], set[str] | None]:
    """
    Resolve an employee's active assigned locations and effective location-allowed HRMS modules.

    Returns ``(assigned_location_ids, location_allowed_modules)``:
    - If employee has NO active assigned locations: ``(set(), None)`` — default role/permission
      rules apply (NEVER unrestricted access).
    - If employee has active assigned locations and ALL of them explicitly declare
      ``allowed_hrms_modules`` (non-null lists): returns the union of allowed module keys.
    - If ANY active assigned location has ``allowed_hrms_modules is None`` (legacy location
      with no module restrictions configured): returns ``None`` for backward compatibility.
    """
    from app.hrms.models import HrmsEmployeeLocation, HrmsLocation

    stmt = (
        select(HrmsLocation.id, HrmsLocation.allowed_hrms_modules)
        .join(HrmsEmployeeLocation, HrmsEmployeeLocation.location_id == HrmsLocation.id)
        .where(
            HrmsEmployeeLocation.user_id == user_id,
            HrmsLocation.deleted_at.is_(None),
            HrmsLocation.is_active.is_(True),
        )
    )
    rows = (await db.execute(stmt)).all()
    if not rows:
        return set(), None

    loc_ids: set[uuid.UUID] = set()
    union_modules: set[str] = set()
    has_unrestricted_legacy_location = False

    for loc_id, allowed_mods in rows:
        loc_ids.add(loc_id)
        if allowed_mods is None:
            has_unrestricted_legacy_location = True
        elif isinstance(allowed_mods, list):
            for m in allowed_mods:
                union_modules.add(_normalize_hrms_module(str(m)))

    if has_unrestricted_legacy_location:
        return loc_ids, None
    return loc_ids, union_modules


async def _has_assigned_site_visits(db: AsyncSession, user_id: uuid.UUID) -> bool:
    """Return True if the employee currently has at least one non-deleted assigned site visit."""
    from app.hrms.models import HrmsSiteVisit

    stmt = (
        select(HrmsSiteVisit.id)
        .where(
            HrmsSiteVisit.employee_id == user_id,
            HrmsSiteVisit.deleted_at.is_(None),
        )
        .limit(1)
    )
    return (await db.execute(stmt)).scalar_one_or_none() is not None


async def _resolve_is_manager_flag(
    db: AsyncSession,
    user_id: uuid.UUID,
    roles: list[str],
) -> bool:
    """
    Determine whether user_id is an authoritative manager (direct reports,
    active DepartmentLeadershipAssignment, or explicit ``department_manager`` role).
    Never uses arbitrary substring 'manager' matching (preserves RBAC-BUG-014).
    """
    today = date.today()
    direct_report = (
        await db.execute(
            select(User.id)
            .where(User.manager_id == user_id, User.deleted_at.is_(None))
            .limit(1)
        )
    ).scalar_one_or_none()
    if direct_report is not None:
        return True

    if any(r.lower() == "department_manager" for r in roles):
        return True

    from app.org_structure.models import DepartmentLeadershipAssignment, OrgRecordStatus

    leadership = (
        await db.execute(
            select(DepartmentLeadershipAssignment.id)
            .where(
                DepartmentLeadershipAssignment.employee_id == user_id,
                DepartmentLeadershipAssignment.status == OrgRecordStatus.ACTIVE,
                or_(
                    DepartmentLeadershipAssignment.effective_from.is_(None),
                    DepartmentLeadershipAssignment.effective_from <= today,
                ),
                or_(
                    DepartmentLeadershipAssignment.effective_to.is_(None),
                    DepartmentLeadershipAssignment.effective_to >= today,
                ),
            )
            .limit(1)
        )
    ).scalar_one_or_none()
    return leadership is not None


@dataclass
class HrmsUserContext:
    user_id: uuid.UUID
    username: str
    email: str
    display_name: str
    is_super_admin: bool
    is_admin: bool
    is_hr: bool
    is_manager: bool
    department: Optional[str]
    roles: list[str] = field(default_factory=list)
    permissions: Set[str] = field(default_factory=set)
    managed_employee_ids: Set[uuid.UUID] = field(default_factory=set)
    assigned_location_ids: Set[uuid.UUID] = field(default_factory=set)
    location_allowed_modules: Optional[Set[str]] = None
    has_assigned_site_visits: bool = False

    def is_denied(self, *codes: str) -> bool:
        """Return True if any of the given permission codes is explicitly denied/blocked."""
        for code in codes:
            if f"deny:{code}" in self.permissions or f"block:{code}" in self.permissions:
                return True
        return False

    def has_perm(self, code: str) -> bool:
        """Return True iff code is present in effective permissions and not explicitly denied."""
        if self.is_denied(code):
            return False
        return code in self.permissions

    def has_assigned_punch_location(self) -> bool:
        """
        True iff the user has at least one active assigned office location
        that is eligible for Attendance punch-in/punch-out.
        """
        if not self.assigned_location_ids:
            return False
        return self.is_module_allowed_by_location("attendance")

    def require_assigned_punch_location(self) -> None:
        """
        Backend enforcement: employees without an active assigned office location
        cannot Punch In or Punch Out (zero client-side bypass).
        """
        if not self.has_assigned_punch_location():
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail=(
                    "Punch action unavailable. You do not have an active office location assigned. "
                    "Please contact your administrator to assign an eligible office location."
                ),
            )

    def is_module_allowed_by_location(self, module_name: str) -> bool:
        """
        Verify whether ``module_name`` is eligible for the employee's assigned location(s).
        - Super Admin / explicitly authorized HRMS Administrators (``hrms.manage``) retain access.
        - Employees without an assigned location (``location_allowed_modules is None``) are governed
          solely by their default role & effective permissions (never unrestricted).
        - Employees assigned to location(s) with explicit ``allowed_hrms_modules`` can ONLY access
          modules present in that allowlist (permission alone cannot bypass location restriction).
        """
        if self.is_admin or (
            "hrms.manage" in self.permissions and "deny:hrms.manage" not in self.permissions
        ):
            return True
        if self.location_allowed_modules is None:
            return True
        mod = _normalize_hrms_module(module_name)
        return mod in self.location_allowed_modules

    def require_location_access(self, location_id: Optional[uuid.UUID]) -> None:
        """
        Prevent non-admin / non-HR employees from filtering or accessing records belonging to
        unauthorized office locations. Never trust a frontend-supplied location_id.
        """
        if location_id is None or self.is_admin or self.is_hr:
            return
        if location_id not in self.assigned_location_ids:
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail="Access denied. You are not authorized to access records for this office location.",
            )

    def can_access_module(self, module_name: str) -> bool:
        """
        Verify whether user is allowed to access this HRMS module:
        1. Explicit DENY always wins over inherited GRANTs and location assignment.
        2. Admin / Super Admin retains full access.
        3. Location eligibility MUST pass (permission alone cannot bypass location restriction).
        4. Effective permission MUST pass (location assignment alone never grants a permission).
        """
        mod = _normalize_hrms_module(module_name)

        # 1. Explicit deny / blocked tag (module-specific or global HRMS view deny)
        blocked_perms = {
            f"deny:hrms.{mod}",
            f"block:hrms.{mod}",
            f"deny:hrms.{mod}s",
            f"block:hrms.{mod}s",
            "deny:hrms.view",
            "block:hrms.view",
            "deny:hrms",
            "block:hrms",
        }
        if mod == "assets":
            # Denying hrms.assets blocks admin assets; if both assets & own_view are denied block completely
            if any(b in self.permissions for b in ("deny:hrms.view", "block:hrms.view", "deny:hrms", "block:hrms")):
                return False
            if ("deny:hrms.assets" in self.permissions or "block:hrms.assets" in self.permissions) and (
                "hrms.assets.own_view" not in self.permissions or "deny:hrms.assets.own_view" in self.permissions
            ):
                return False
        elif any(b in self.permissions for b in blocked_perms):
            return False

        # 2. Super Admin / Admin retains approved access
        if self.is_admin:
            return True

        # 3. Location-based eligibility check (intersection rule)
        if not self.is_module_allowed_by_location(mod):
            return False

        # 4. Module-specific permission rules (location alone NEVER grants a permission)
        has_hrms_manage = self.has_perm("hrms.manage")

        if mod == "setup":
            if has_hrms_manage:
                return True
            if self.has_perm("hrms.setup") or self.has_perm("hrms.setup.manage"):
                return True
            if self.has_perm("hrms.setup.view") and not self.is_denied("hrms.setup.view"):
                return True
            return False

        if mod == "site_visits":
            # Accessible to authorized site visit managers/viewers OR employees with an assigned site visit
            # (never exposes other employees' visits; explicit DENY & location allowlist always checked above).
            if has_hrms_manage:
                return True
            if self.has_perm("hrms.site_visits.manage") or self.has_perm("hrms.site_visits"):
                return True
            if self.has_perm("hrms.site_visits.own_view"):
                return True
            if self.has_assigned_site_visits and not self.is_denied("hrms.site_visits.own_view"):
                return True
            return False

        if mod == "assets":
            # Restricted to Admin/authorized asset administrators OR employees granted hrms.assets.own_view
            if has_hrms_manage:
                return True
            has_admin_assets = self.has_perm("hrms.assets")
            has_own_assets = self.has_perm("hrms.assets.own_view")
            return has_admin_assets or has_own_assets

        # Self-service baseline modules: attendance, leave, expenses, payroll (own payslips only)
        if mod in ("attendance", "leave", "expenses", "payroll"):
            own_code = f"hrms.{mod}.own_view"
            if mod == "payroll":
                elevated_perms = (
                    "hrms.payroll",
                    "hrms.payroll.review",
                    "hrms.payroll.configure",
                    "hrms.payroll.approve",
                    "hrms.manage",
                )
            else:
                elevated_perms = (
                    f"hrms.{mod}",
                    f"hrms.{mod}.approve",
                    f"hrms.{mod}.configure",
                    "hrms.manage",
                )
            has_elevated = any(self.has_perm(p) for p in elevated_perms)

            if self.is_denied(own_code) and not has_elevated:
                return False

            if self.is_hr:
                return has_elevated or self.has_perm(own_code)
            return True

        return False

    def can_administer_assets(self) -> bool:
        """
        True only for Admin, HR with hrms.assets/hrms.manage, or explicitly authorized
        users granted ``hrms.assets`` (distinct from employee-only ``hrms.assets.own_view``).
        """
        if self.is_admin:
            return True
        if not self.can_access_module("assets"):
            return False
        if self.is_denied("hrms.assets"):
            return False
        return self.has_perm("hrms.assets") or self.has_perm("hrms.manage")

    def can_review_company_payroll(self) -> bool:
        """True for Admin, HR with payroll access, or explicit ``hrms.payroll.review`` holders."""
        if self.is_admin:
            return True
        if not self.can_access_module("payroll"):
            return False
        if self.is_denied("hrms.payroll", "hrms.payroll.review"):
            return False
        if self.has_perm("hrms.manage") or self.has_perm("hrms.payroll.review"):
            return True
        if self.is_hr and self.has_perm("hrms.payroll"):
            return True
        return False

    def can_access_company_payroll(self) -> bool:
        """True for Admin, HR with payroll access, or explicitly authorized payroll reviewers/configurators/approvers."""
        if self.is_admin:
            return True
        if not self.can_access_module("payroll"):
            return False
        return (
            self.can_review_company_payroll()
            or self.can_configure_salary()
            or self.can_approve_payroll()
        )

    def can_view_setup(self) -> bool:
        """True for Admin or users granted ``hrms.setup.view``, ``hrms.setup.manage``, ``hrms.setup``, or ``hrms.manage``."""
        if self.is_admin:
            return True
        if not self.is_module_allowed_by_location("setup"):
            return False
        if self.is_denied("hrms.setup", "hrms.view", "hrms"):
            return False
        if self.has_perm("hrms.manage") or self.has_perm("hrms.setup") or self.has_perm("hrms.setup.manage"):
            return True
        return self.has_perm("hrms.setup.view")

    def can_modify_setup(self) -> bool:
        """True for Admin or users granted ``hrms.setup.manage``, ``hrms.setup``, or ``hrms.manage`` with write access."""
        if self.is_admin:
            return True
        if not self.can_view_setup():
            return False
        if self.is_denied("hrms.setup.manage", "hrms.setup"):
            return False
        if not self.can_write_hrms("setup", action="update"):
            return False
        return self.has_perm("hrms.manage") or self.has_perm("hrms.setup.manage") or self.has_perm("hrms.setup")

    def can_configure_attendance(self) -> bool:
        """Attendance policy & settings configuration (separate from viewing and approvals)."""
        if self.is_admin:
            return True
        if not self.is_module_allowed_by_location("attendance"):
            return False
        if self.is_denied("hrms.attendance", "hrms.attendance.configure"):
            return False
        if not self.can_write_hrms("attendance", action="update"):
            return False
        return (
            self.has_perm("hrms.manage")
            or self.has_perm("hrms.attendance.configure")
            or self.has_perm("hrms.setup.manage")
            or self.has_perm("hrms.setup")
        )

    def can_view_overtime(self) -> bool:
        """True if user can view calculated overtime minutes/hours in attendance & reports."""
        if self.is_admin:
            return True
        if not self.is_module_allowed_by_location("attendance"):
            return False
        if self.is_denied("hrms.attendance.overtime.view", "hrms.attendance.overtime", "hrms.attendance"):
            return False
        return (
            self.has_perm("hrms.manage")
            or self.has_perm("hrms.attendance.overtime.view")
            or self.has_perm("hrms.attendance.overtime")
            or self.has_perm("hrms.attendance.configure")
            or self.has_perm("hrms.attendance.approve")
            or self.has_perm("hrms.approve")
        )

    def can_configure_leave(self) -> bool:
        """Leave types, plans, holidays & balance adjustment configuration (separate from viewing and approvals)."""
        if self.is_admin:
            return True
        if not self.is_module_allowed_by_location("leave"):
            return False
        if self.is_denied("hrms.leave", "hrms.leave.configure"):
            return False
        if not self.can_write_hrms("leave", action="update"):
            return False
        return (
            self.has_perm("hrms.manage")
            or self.has_perm("hrms.leave.configure")
            or self.has_perm("hrms.setup.manage")
            or self.has_perm("hrms.setup")
        )

    def can_configure_expenses(self) -> bool:
        """Expense categories & claim workflow settings configuration (separate from viewing and approvals)."""
        if self.is_admin:
            return True
        if not self.is_module_allowed_by_location("expenses"):
            return False
        if self.is_denied("hrms.expenses", "hrms.expenses.configure"):
            return False
        if not self.can_write_hrms("expenses", action="update"):
            return False
        return (
            self.has_perm("hrms.manage")
            or self.has_perm("hrms.expenses.configure")
            or self.has_perm("hrms.setup.manage")
            or self.has_perm("hrms.setup")
        )

    def can_manage_site_visits(self) -> bool:
        """Site visit scheduling/reassignment/cancellation administration (separate from assigned employee self-view)."""
        if self.is_admin:
            return True
        if not self.can_access_module("site_visits"):
            return False
        if self.is_denied("hrms.site_visits", "hrms.site_visits.manage"):
            return False
        if not self.can_write_hrms("site_visits", action="update"):
            return False
        if self.has_perm("hrms.manage") or self.has_perm("hrms.site_visits.manage"):
            return True
        if self.is_hr and self.has_perm("hrms.site_visits"):
            return True
        if self.is_manager and (self.has_perm("hrms.site_visits") or self.has_perm("hrms.site_visits.manage")):
            return True
        return False

    def has_org_site_visit_scope(self) -> bool:
        """True if caller has company-wide Site Visit oversight (Admin, HR with site_visits, or non-manager site_visits.manage)."""
        if self.is_admin or self.has_perm("hrms.manage"):
            return True
        if self.is_hr and (self.has_perm("hrms.site_visits") or self.has_perm("hrms.site_visits.manage")):
            return True
        if self.has_perm("hrms.site_visits.manage") and not self.is_manager:
            return True
        return False

    def can_manage_employees(self) -> bool:
        """Company-wide HRMS employee directory / administration scope."""
        if self.is_admin:
            return True
        if self.is_denied("hrms.employees.manage", "hrms.manage"):
            return False
        return self.has_perm("hrms.manage") or self.has_perm("hrms.employees.manage")

    def has_explicit_module_approval_permission(self, module_name: str) -> bool:
        """
        True iff caller holds an explicit approval permission for ``module_name``
        (independent across attendance / leave / expenses / payroll).
        """
        mod = _normalize_hrms_module(module_name)
        if self.is_admin:
            return True
        if mod == "payroll":
            return self.can_approve_payroll()

        mod_specific: dict[str, tuple[str, ...]] = {
            "attendance": ("hrms.attendance.approve",),
            "leave": ("hrms.leave.approve",),
            "expenses": ("hrms.expenses.approve", "hrms.expense.approve"),
        }
        specific_codes = mod_specific.get(mod, (f"hrms.{mod}.approve",))
        if self.is_denied("hrms.approve", f"hrms.{mod}", *specific_codes):
            return False
        if not self.can_access_module(mod) or not self.can_write_hrms(mod, action="approve"):
            return False
        return any(self.has_perm(c) for c in (*specific_codes, "hrms.approve", "hrms:approval", "hrms.manage"))

    def can_approve_module(self, module_name: str) -> bool:
        """
        True iff caller can access the Approval tab/queue and process requests for ``module_name``.
        - Independent per module: an expense approver is NOT automatically a leave or attendance approver.
        - Preserves direct/department manager approval within assigned team scope unless approval is denied.
        """
        mod = _normalize_hrms_module(module_name)
        if self.is_admin:
            return True
        if mod == "payroll":
            return self.can_approve_payroll()
        if self.has_explicit_module_approval_permission(mod):
            return True
        # Manager-first approval within assigned team scope (only if not denied approval)
        if self.is_manager:
            if self.is_denied("hrms.approve", f"hrms.{mod}.approve", f"hrms.{mod}"):
                return False
            return self.can_access_module(mod) and self.can_write_hrms(mod, action="approve")
        return False

    def has_org_approval_scope(self, module_name: str) -> bool:
        """
        True iff caller has company-wide (or HR/delegated fallback) approval queue visibility for ``module_name``.
        Pure department/direct managers remain strictly scoped to ``self.managed_employee_ids``.
        """
        mod = _normalize_hrms_module(module_name)
        if self.is_admin:
            return True
        if self.is_hr and self.has_explicit_module_approval_permission(mod):
            return True
        if self.has_explicit_module_approval_permission(mod) and not self.is_manager:
            return True
        return False

    def require_module_access(self, module_name: str) -> None:
        """Raise 403 Forbidden if user cannot access the module."""
        if not self.can_access_module(module_name):
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail=f"Permission denied. You do not have access to the {module_name.replace('_', ' ').title()} module.",
            )

    def can_write_hrms(self, module_name: str, action: str = "create") -> bool:
        """Verify whether caller can create/update/delete within an HRMS module (blocks read-only & explicit write denies)."""
        if self.is_admin:
            return True
        if not self.can_access_module(module_name):
            return False

        mod = module_name.lower().replace("-", "_")
        act = action.lower().strip()
        write_denies = {
            f"deny:hrms.{act}",
            f"block:hrms.{act}",
            f"deny:hrms.{mod}.{act}",
            f"block:hrms.{mod}.{act}",
        }
        if act == "delete":
            write_denies.update({"deny:hrms.update", "block:hrms.update"})
        if any(d in self.permissions for d in write_denies):
            return False

        if any(r.lower() in ("read_only", "readonly", "viewer", "auditor", "hrms_viewer") for r in self.roles):
            return False

        # Users explicitly scoped to hrms.view without write permissions are read-only,
        # unless they hold an explicit module-specific write/admin permission for this module.
        module_write_perms: dict[str, tuple[str, ...]] = {
            "setup": ("hrms.setup", "hrms.setup.manage", "hrms.location_assignments.manage"),
            "payroll": ("hrms.payroll.configure", "hrms.payroll.approve"),
            "assets": ("hrms.assets",),
            "site_visits": ("hrms.site_visits", "hrms.site_visits.manage", "hrms.site_visits.own_view"),
            "attendance": ("hrms.attendance.own_view", "hrms.attendance.approve", "hrms.attendance.configure"),
            "leave": ("hrms.leave.own_view", "hrms.leave.approve", "hrms.leave.configure"),
            "expenses": ("hrms.expenses.own_view", "hrms.expenses.approve", "hrms.expenses.configure"),
        }
        allowed_write_markers = (
            "hrms.create",
            "hrms.update",
            "hrms.manage",
            "hrms.approve",
            "*",
            *module_write_perms.get(mod, ()),
        )
        if "hrms.view" in self.permissions and not any(
            p in self.permissions and f"deny:{p}" not in self.permissions for p in allowed_write_markers
        ):
            return False

        # Setup view-only users (hrms.setup.view without hrms.setup / hrms.setup.manage / hrms.manage)
        # cannot perform write operations on setup endpoints.
        if mod == "setup" and self.has_perm("hrms.setup.view") and not any(
            self.has_perm(p) for p in ("hrms.setup", "hrms.setup.manage", "hrms.manage", "hrms.location_assignments.manage")
        ):
            return False

        return True

    def require_write_access(self, module_name: str, action: str = "create") -> None:
        """Raise 403 Forbidden if caller is read-only or explicitly denied write operations."""
        if not self.can_write_hrms(module_name, action=action):
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail=f"Permission denied. Read-only accounts cannot {action} records in {module_name.replace('_', ' ').title()}.",
            )

    def can_access_employee(self, target_employee_id: uuid.UUID) -> bool:
        """Verify whether caller can view/modify records for target_employee_id."""
        if self.is_admin or self.is_hr:
            return True
        if target_employee_id == self.user_id:
            return True
        if self.is_manager and target_employee_id in self.managed_employee_ids:
            return True
        return False

    def require_employee_access(self, target_employee_id: uuid.UUID) -> None:
        """Raise 403 Forbidden if caller cannot access this employee's records."""
        if not self.can_access_employee(target_employee_id):
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail="Permission denied. You cannot view or modify another employee's records.",
            )

    def can_configure_salary(self) -> bool:
        """
        Admin or any explicitly authorized user granted ``hrms.payroll.configure``
        (or ``hrms.manage``), subject to explicit DENY, write access, and location rules.
        Preserves separation between configurator and approver.
        """
        if self.is_admin:
            return True
        if not self.is_module_allowed_by_location("payroll"):
            return False
        if (
            "deny:hrms.payroll" in self.permissions
            or "block:hrms.payroll" in self.permissions
            or "deny:hrms.payroll.configure" in self.permissions
            or "block:hrms.payroll.configure" in self.permissions
        ):
            return False
        if not self.can_write_hrms("payroll", action="update"):
            return False
        return (
            "hrms.payroll.configure" in self.permissions
            or ("hrms.manage" in self.permissions and "deny:hrms.manage" not in self.permissions)
        )

    def can_approve_payroll(self) -> bool:
        """
        Admin or any explicitly authorized user granted ``hrms.payroll.approve``
        (or ``hrms.manage``), subject to explicit DENY, write access, and location rules.
        Preserves separation between configurator and approver.
        """
        if self.is_admin:
            return True
        if not self.is_module_allowed_by_location("payroll"):
            return False
        if (
            "deny:hrms.payroll" in self.permissions
            or "block:hrms.payroll" in self.permissions
            or "deny:hrms.payroll.approve" in self.permissions
            or "block:hrms.payroll.approve" in self.permissions
        ):
            return False
        if not self.can_write_hrms("payroll", action="approve"):
            return False
        return (
            "hrms.payroll.approve" in self.permissions
            or ("hrms.manage" in self.permissions and "deny:hrms.manage" not in self.permissions)
        )

    def can_manage_location_assignments(self) -> bool:
        """
        Only Admin / Super Admin, or users explicitly granted hrms.location_assignments.manage.
        HR and Managers do NOT have this permission by default unless explicitly granted.
        """
        if self.is_admin:
            return True
        if (
            "deny:hrms.location_assignments.manage" in self.permissions
            or "block:hrms.location_assignments.manage" in self.permissions
        ):
            return False
        return "hrms.location_assignments.manage" in self.permissions


async def check_manager_availability(
    db: AsyncSession, manager_id: uuid.UUID | None, on_date: Optional[date] = None
) -> tuple[bool, str]:
    """
    Check if manager is assigned and available based on real system data:
    1. Manager ID is assigned
    2. Manager user is active and not soft-deleted
    3. Manager does not have an active approved leave on the given date (default today)
    Returns: (is_available: bool, reason: str)
    """
    if not manager_id:
        return False, "NO_MANAGER_ASSIGNED"

    manager = await db.get(User, manager_id)
    if (
        not manager
        or manager.deleted_at is not None
        or not manager.is_active
        or manager.status in (UserStatus.INACTIVE, UserStatus.SUSPENDED)
        or manager.employment_status in (EmploymentStatus.TERMINATED, EmploymentStatus.RESIGNED)
    ):
        return False, "MANAGER_INACTIVE"

    check_date = on_date or datetime.now(IST).date()
    from app.hrms.models import HrmsLeaveRequest
    leave_stmt = (
        select(func.count(HrmsLeaveRequest.id))
        .where(
            HrmsLeaveRequest.employee_id == manager_id,
            HrmsLeaveRequest.approval_status == "APPROVED",
            HrmsLeaveRequest.from_date <= check_date,
            HrmsLeaveRequest.to_date >= check_date,
        )
    )
    leave_count = (await db.execute(leave_stmt)).scalar() or 0
    if leave_count > 0:
        return False, "MANAGER_ON_LEAVE"

    return True, "AVAILABLE"


async def verify_approval_authorization(
    db: AsyncSession,
    ctx: HrmsUserContext,
    target_employee_id: uuid.UUID,
    module_name: str,
    action_label: str = "approve",
) -> None:
    """
    Enforce Manager-First Approval with HR Fallback / Admin full control:
    1. Caller cannot approve their own request (including Administrators).
    2. Admin/Super Admin has authorized full company-wide approval access for other employees.
    3. If employee's manager is assigned and available, ONLY that manager (or Admin) can approve.
       HR fallback cannot act while assigned manager is available.
    4. If manager is unassigned, inactive, or unavailable (on leave), authorized HR fallback can act.
       HR must hold both module permission (e.g. hrms.expenses, hrms.leave) and hrms.approve (or hrms.manage).
    5. Cross-department or unassigned managers cannot approve other employees' requests.
    """
    if ctx.user_id == target_employee_id:
        if module_name == "attendance":
            # Attendance Regularization Self-Approval:
            # 1. Admin / Super Admin can self-approve / self-reject.
            # 2. Explicitly authorized HRMS personnel holding approval permissions
            #    (hrms.approve, hrms.manage, hrms:approval, hrms.attendance.approve)
            #    without explicit denial can self-approve / self-reject.
            # 3. Regular employees and ordinary managers without explicit approval permission remain blocked.
            has_explicit_approval_perm = any(
                p in ctx.permissions
                for p in ("hrms.approve", "hrms.manage", "hrms:approval", "hrms.attendance.approve")
            )
            has_denial = any(
                d in ctx.permissions
                for d in ("deny:hrms.approve", "deny:hrms.attendance", "block:hrms.attendance")
            )
            can_self_regularize = (
                (ctx.is_admin or (ctx.is_hr and has_explicit_approval_perm) or has_explicit_approval_perm)
                and not has_denial
                and ctx.can_access_module("attendance")
            )
            if can_self_regularize:
                return

        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=f"Self-approval is not permitted. You cannot {action_label} your own {module_name} request.",
        )

    # 1. Admin/Super Admin full company-wide override
    if ctx.is_admin:
        return

    # 1b. Explicit DENY, module/location access, and read-only enforcement MUST run
    #     BEFORE any direct-manager or department-manager early return (RBAC-BUG-013).
    mod_norm = _normalize_hrms_module(module_name)
    if not ctx.can_access_module(mod_norm):
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail=f"Permission denied. You do not have access to the {mod_norm.replace('_', ' ').title()} module.",
        )
    approval_denies = {
        "deny:hrms.approve",
        "block:hrms.approve",
        f"deny:hrms.{mod_norm}.approve",
        f"block:hrms.{mod_norm}.approve",
    }
    if any(d in ctx.permissions for d in approval_denies) or not ctx.can_write_hrms(mod_norm, action="approve"):
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail=f"Permission denied. Approval privileges are explicitly denied or read-only for your account.",
        )

    # 2. Check Manager-First chain:
    #    - If caller IS emp.manager_id (assigned direct manager) -> authorized immediately.
    #    - If emp.manager_id is assigned and AVAILABLE, ONLY emp.manager_id (or Admin) can act
    #      (secondary department managers and HR fallback cannot bypass the available assigned manager).
    #    - If emp.manager_id is unassigned or unavailable, a Department Manager covering the employee
    #      or authorized HR fallback can act.
    emp = await db.get(User, target_employee_id)
    if not emp:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail=f"Employee record not found for approval validation.",
        )

    if emp.manager_id == ctx.user_id:
        return

    mgr_available = False
    if emp.manager_id:
        mgr_available, _ = await check_manager_availability(db, emp.manager_id)
        if mgr_available:
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail=f"This request is routed to the employee's assigned manager first. Other managers or HR fallback can only act if the assigned manager is unassigned or unavailable.",
            )

    # Assigned manager is either unassigned or unavailable -> allow covering Dept Manager in scope
    if ctx.is_manager and target_employee_id in ctx.managed_employee_ids:
        return

    # 3. Caller is NOT the manager. Check if caller qualifies as authorized HR Fallback
    #    or explicitly delegated module approver (independent per module: attendance/leave/expenses).
    mod_specific_approve: dict[str, tuple[str, ...]] = {
        "attendance": ("hrms.attendance.approve",),
        "leave": ("hrms.leave.approve",),
        "expenses": ("hrms.expenses.approve", "hrms.expense.approve"),
    }
    specific_codes = mod_specific_approve.get(mod_norm, (f"hrms.{mod_norm}.approve",))
    has_specific_perm = any(
        p in ctx.permissions and f"deny:{p}" not in ctx.permissions and f"block:{p}" not in ctx.permissions
        for p in specific_codes
    )
    has_legacy_broad = (
        ("hrms.approve" in ctx.permissions or "hrms:approval" in ctx.permissions or "hrms.manage" in ctx.permissions)
        and "deny:hrms.approve" not in ctx.permissions
        and "block:hrms.approve" not in ctx.permissions
    )
    is_delegated_or_hr_fallback = (
        ctx.can_access_module(mod_norm)
        and (
            has_specific_perm
            or (ctx.is_hr and has_legacy_broad)
            or ("hrms.manage" in ctx.permissions and "deny:hrms.manage" not in ctx.permissions)
        )
    )

    if not is_delegated_or_hr_fallback:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail=f"Permission denied. You are not authorized to {action_label} {module_name} requests for this employee.",
        )

    # Manager is unavailable / unassigned -> Authorized module approver / HR Fallback is permitted!
    return


async def get_hrms_user_context(
    request: Request,
    db: AsyncSession = Depends(get_db_session),
    auth_service: AuthService = Depends(get_auth_service),
) -> HrmsUserContext:
    """
    Resolve and validate authenticated HRMS user context.
    Strictly verifies Bearer token against PostgreSQL auth service.
    """
    auth_header = request.headers.get("Authorization")
    if not auth_header or not auth_header.startswith("Bearer "):
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Authentication required. Please provide a valid Bearer token.",
            headers={"WWW-Authenticate": "Bearer"},
        )

    token = auth_header.split(" ", 1)[1].strip()
    try:
        current_user = await auth_service.verify_access_token(token)
    except Exception:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Invalid or expired access token.",
            headers={"WWW-Authenticate": "Bearer"},
        )

    user = await db.get(User, current_user.id)
    if (
        not user
        or user.deleted_at is not None
        or not user.is_active
        or user.status in (UserStatus.INACTIVE, UserStatus.SUSPENDED)
        or user.employment_status in (EmploymentStatus.TERMINATED, EmploymentStatus.RESIGNED)
        or not user.can_login
    ):
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="User account is inactive, terminated, or not found.",
            headers={"WWW-Authenticate": "Bearer"},
        )

    # Fetch active, non-expired role assignments (enforce effective_from / effective_to)
    today = date.today()
    assignment_in_effect = and_(
        UserRole.status == RoleAssignmentStatus.ACTIVE,
        or_(UserRole.effective_from.is_(None), UserRole.effective_from <= today),
        or_(UserRole.effective_to.is_(None), UserRole.effective_to >= today),
    )
    roles_stmt = (
        select(Role.name)
        .join(UserRole, UserRole.role_id == Role.id)
        .where(
            UserRole.user_id == user.id,
            Role.deleted_at.is_(None),
            assignment_in_effect,
        )
    )
    roles = list((await db.execute(roles_stmt)).scalars().all())
    perms = set(current_user.permissions or [])

    is_super_admin = bool(
        current_user.is_super_admin
        or getattr(user, "is_super_admin", False)
        or "super_admin" in roles
    )

    # Retire legacy "admin" role super-admin backdoor (RBAC-BUG-005)
    is_admin = bool(is_super_admin or "*" in perms)

    is_hr = bool(
        is_admin
        or "HR" in roles
        or any(r.upper() == "HR" or r.lower() == "human_resources" for r in roles)
        or ("hrms.manage" in perms and "deny:hrms.manage" not in perms)
    )

    # Primary Department resolution:
    # First active role that is an organizational department (not a generic system role)
    dept = None
    for r in roles:
        if r.lower() not in ("user", "super_admin", "admin", "department_manager", "employee"):
            dept = r
            break
    if not dept:
        dept = getattr(user, "department", None) or "General"

    # Compute managed employees for department managers and team leaders
    managed_ids: set[uuid.UUID] = {user.id}
    # Direct reports (User.manager_id)
    reports_stmt = select(User.id).where(User.manager_id == user.id, User.deleted_at.is_(None))
    for uid in (await db.execute(reports_stmt)).scalars().all():
        managed_ids.add(uid)

    # Active DepartmentLeadershipAssignment rows (authoritative dept manager link;
    # NEVER escalate arbitrary role names containing substring "manager" like "Sales Manager" — RBAC-BUG-014)
    from app.org_structure.models import DepartmentLeadershipAssignment, OrgRecordStatus

    leadership_stmt = select(DepartmentLeadershipAssignment.department_id).where(
        DepartmentLeadershipAssignment.employee_id == user.id,
        DepartmentLeadershipAssignment.status == OrgRecordStatus.ACTIVE,
        or_(
            DepartmentLeadershipAssignment.effective_from.is_(None),
            DepartmentLeadershipAssignment.effective_from <= today,
        ),
        or_(
            DepartmentLeadershipAssignment.effective_to.is_(None),
            DepartmentLeadershipAssignment.effective_to >= today,
        ),
    )
    led_dept_ids = list((await db.execute(leadership_stmt)).scalars().all())

    is_dept_manager = bool(
        "department_manager" in [r.lower() for r in roles]
        or len(led_dept_ids) > 0
    )
    is_manager = bool(is_dept_manager or len(managed_ids) > 1)

    # Expand to department peers ONLY for explicitly led departments (or department_manager's dept)
    dept_role_ids: list[uuid.UUID] = list(led_dept_ids)
    if not dept_role_ids and "department_manager" in [r.lower() for r in roles] and dept and dept.lower() != "general":
        dept_roles_stmt = select(Role.id).where(func.lower(Role.name) == dept.lower(), Role.deleted_at.is_(None))
        dept_role_ids = list((await db.execute(dept_roles_stmt)).scalars().all())
    if dept_role_ids:
        dept_users_stmt = select(UserRole.user_id).where(
            UserRole.role_id.in_(dept_role_ids),
            assignment_in_effect,
        )
        for uid in (await db.execute(dept_users_stmt)).scalars().all():
            managed_ids.add(uid)

    assigned_loc_ids, loc_allowed_mods = await _load_employee_location_scope(db, user.id)
    has_assigned_visits = await _has_assigned_site_visits(db, user.id)

    return HrmsUserContext(
        user_id=user.id,
        username=user.username or "",
        email=user.email or "",
        display_name=user.full_name,
        is_super_admin=is_super_admin,
        is_admin=is_admin,
        is_hr=is_hr,
        is_manager=is_manager,
        department=dept,
        roles=roles,
        permissions=perms,
        managed_employee_ids=managed_ids,
        assigned_location_ids=assigned_loc_ids,
        location_allowed_modules=loc_allowed_mods,
        has_assigned_site_visits=has_assigned_visits,
    )


async def resolve_hrms_visibility_for_profile(
    db: AsyncSession,
    *,
    user_id: uuid.UUID,
    username: str,
    roles: list[str],
    permissions: set[str],
    is_super_admin: bool,
) -> tuple[list[str], list[str]]:
    """
    Compute server-authoritative ``(hrms_effective_modules, hrms_assigned_location_ids)``
    for ``/auth/login`` and ``/auth/profile`` using the exact same rules as ``HrmsUserContext``.
    """
    raw_perms = set(permissions or ())
    is_admin = bool(is_super_admin or "super_admin" in roles or "*" in raw_perms)
    is_hr = bool(
        is_admin
        or "HR" in roles
        or any(r.upper() == "HR" or r.lower() == "human_resources" for r in roles)
        or ("hrms.manage" in raw_perms and "deny:hrms.manage" not in raw_perms)
    )
    assigned_loc_ids, loc_allowed_mods = await _load_employee_location_scope(db, user_id)
    has_assigned_visits = await _has_assigned_site_visits(db, user_id)
    is_mgr = await _resolve_is_manager_flag(db, user_id, roles)
    ctx = HrmsUserContext(
        user_id=user_id,
        username=username,
        email="",
        display_name="",
        is_super_admin=is_super_admin,
        is_admin=is_admin,
        is_hr=is_hr,
        is_manager=is_mgr,
        department=None,
        roles=roles,
        permissions=raw_perms,
        assigned_location_ids=assigned_loc_ids,
        location_allowed_modules=loc_allowed_mods,
        has_assigned_site_visits=has_assigned_visits,
    )
    effective_mods = [m for m in CANONICAL_HRMS_MODULES if ctx.can_access_module(m)]
    # Surface "setup" in navigation when user holds location assignment or dedicated HRMS configuration permissions
    if (
        "setup" not in effective_mods
        and ctx.is_module_allowed_by_location("setup")
        and (
            ctx.can_manage_location_assignments()
            or ctx.can_view_setup()
            or ctx.can_configure_leave()
            or ctx.can_configure_expenses()
            or ctx.can_configure_attendance()
        )
    ):
        effective_mods.append("setup")
    return effective_mods, sorted(str(lid) for lid in assigned_loc_ids)


async def resolve_hrms_profile_flags(
    db: AsyncSession,
    *,
    user_id: uuid.UUID,
    roles: list[str],
) -> tuple[bool, bool]:
    """Return ``(hrms_is_manager, hrms_has_assigned_site_visits)`` for ProfileResponse."""
    is_mgr = await _resolve_is_manager_flag(db, user_id, roles)
    has_visits = await _has_assigned_site_visits(db, user_id)
    return is_mgr, has_visits


async def resolve_hrms_employee(
    db: AsyncSession, identifier: str | uuid.UUID | None
) -> Optional[User]:
    """
    Authoritatively resolve an employee identifier to a PostgreSQL User record.
    Supports:
    - uuid.UUID instance
    - UUID string (e.g. 'ea2b5763-5a4d-4f21-8bff-adc3e6cb8235')
    - Employee code (e.g. 'EMP-000', 'EMP-001')
    - Username (e.g. 'john', 'admin')
    Returns User if active and non-deleted, otherwise None.
    """
    if identifier is None:
        return None

    if isinstance(identifier, uuid.UUID):
        stmt = select(User).where(User.id == identifier, User.deleted_at.is_(None))
        return (await db.execute(stmt)).scalar_one_or_none()

    str_val = str(identifier).strip()
    if not str_val or str_val.upper() == "ALL":
        return None

    # 1. Try UUID parse
    try:
        uid = uuid.UUID(str_val)
        stmt = select(User).where(User.id == uid, User.deleted_at.is_(None))
        user = (await db.execute(stmt)).scalar_one_or_none()
        if user:
            return user
    except (ValueError, AttributeError):
        pass

    # 2. Try employee_code or username lookup (case-insensitive)
    stmt = (
        select(User)
        .where(
            User.deleted_at.is_(None),
            (func.lower(User.employee_code) == str_val.lower())
            | (func.lower(User.username) == str_val.lower()),
        )
    )
    return (await db.execute(stmt)).scalar_one_or_none()


async def resolve_hrms_employee_or_404(
    db: AsyncSession, identifier: str | uuid.UUID | None, error_label: str = "Employee"
) -> User:
    """
    Resolve identifier to User or raise HTTP 404 with a clear user-facing error message.
    """
    user = await resolve_hrms_employee(db, identifier)
    if not user:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail=f"No linked HRMS employee record found for {error_label.lower()} '{identifier}'.",
        )
    return user


def require_location_assignments_manage(
    ctx: HrmsUserContext = Depends(get_hrms_user_context),
) -> HrmsUserContext:
    """
    Enforce hrms.location_assignments.manage permission:
    - Admin / Super Admin: Full access
    - HR / Manager / Other authorized person: Only if explicitly granted
    - Employee: No assignment-management access
    """
    if not ctx.can_manage_location_assignments():
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Permission denied. Administrative or explicitly granted location assignment permissions required.",
        )
    return ctx
