"""
Seed HRMS permissions:
- hrms.view
- hrms.create
- hrms.update
- hrms.approve
- hrms.manage

Grants these permissions to super_admin and admin roles.
"""

from __future__ import annotations

import asyncio
from sqlalchemy import select

from app.core.logging import configure_logging, get_logger
from app.database.engine import dispose_engine, get_sessionmaker
import app.users.models  # noqa: F401
from app.rbac.models import Permission, Role, RolePermission
from app.rbac.repository import PermissionRepository, RoleRepository

logger = get_logger(__name__)

NEW_PERMISSIONS = [
    # A. Employee Self-Service
    ("hrms.attendance.own_view", "hrms", "attendance", "view", "OWN", "View own attendance calendar, punch in/out when assigned an eligible office location, and submit own regularization requests."),
    ("hrms.leave.own_view", "hrms", "leave", "view", "OWN", "View own permitted leave balances and history, and submit or cancel own leave requests."),
    ("hrms.expenses.own_view", "hrms", "expenses", "view", "OWN", "View own expense claims and create, edit, or submit own expense claims."),
    ("hrms.payroll.own_view", "hrms", "payroll", "view", "OWN", "View and download own approved monthly payslips and permitted personal payroll statements."),
    ("hrms.site_visits.own_view", "hrms", "site_visits", "view", "OWN", "View own assigned site visits, detailed visit tracking, and check in/out on assigned visits only."),
    ("hrms.assets.own_view", "hrms", "assets", "view", "OWN", "View own assigned company assets (read-only)."),
    # B–F. Module Access & Configuration
    ("hrms.attendance", "hrms", "attendance", "view", "ALL", "Access HRMS Attendance module (view own attendance; no Approval or Settings tabs unless separately authorized)."),
    ("hrms.attendance.configure", "hrms", "attendance", "manage", "ALL", "Access Attendance Settings tab and configure shift timings, grace rules, late/half-day thresholds, and return-timer policies."),
    ("hrms.leave", "hrms", "leave", "view", "ALL", "Access HRMS Leave module for employee leave balances and requests."),
    ("hrms.leave.configure", "hrms", "leave", "manage", "ALL", "Configure Leave Types, Leave Plans, Holiday Master, and Employee Leave Balance Adjustments."),
    ("hrms.expenses", "hrms", "expenses", "view", "ALL", "Access HRMS Expense Management module for employee expense claims."),
    ("hrms.expenses.configure", "hrms", "expenses", "manage", "ALL", "Configure Expense Categories and Expense Claim Settings/Workflow Rules."),
    ("hrms.payroll", "hrms", "payroll", "view", "ALL", "Access HRMS Payroll module (own approved payslips for employees; company review for authorized HR)."),
    ("hrms.payroll.review", "hrms", "payroll", "view", "ALL", "Review company-wide employee salary structures, monthly payroll snapshots, and adjustments in read-only mode."),
    ("hrms.payroll.configure", "hrms", "payroll", "manage", "ALL", "Configure payroll components, preview salary rules, assign/revise employee salaries, edit items, add adjustments, and calculate monthly payroll."),
    ("hrms.payroll.approve", "hrms", "payroll", "approve", "ALL", "Approve and lock calculated monthly payroll runs, or reopen approved payroll runs with audit history."),
    ("hrms.site_visits", "hrms", "site_visits", "view", "ALL", "Access HRMS Site Visit and GPS tracking module within assigned or managed scope."),
    ("hrms.site_visits.manage", "hrms", "site_visits", "manage", "ALL", "Administer Site Visits: create, edit, reassign, and cancel visits and oversee tracking within authorized scope."),
    # G. Independent Approvals
    ("hrms.attendance.approve", "hrms", "attendance", "approve", "ALL", "Access Attendance Approval tab and approve or reject attendance regularization requests within authorized scope."),
    ("hrms.leave.approve", "hrms", "leave", "approve", "ALL", "Access Leave Approvals tab and approve or reject employee leave requests within authorized scope."),
    ("hrms.expenses.approve", "hrms", "expenses", "approve", "ALL", "Access Expense Approvals view and approve, reject, or reimburse expense claims within authorized scope."),
    ("hrms.approve", "hrms", "hrms", "approve", "ALL", "Legacy broad approval permission covering Attendance, Leave, and Expense approvals (prefer independent per-module approval permissions)."),
    # H. HRMS Setup
    ("hrms.setup.view", "hrms", "setup", "view", "ALL", "View HRMS Setup configurations (Locations, Leave Types, Expense Settings, Tracking, Return Timer) in read-only mode."),
    ("hrms.setup.manage", "hrms", "setup", "manage", "ALL", "Modify global HRMS Setup configurations (Geo-Fencing Locations, Tracking Defaults/Overrides, Return Timers, Leave & Expense setup)."),
    ("hrms.setup", "hrms", "setup", "manage", "ALL", "Legacy combined access to view and modify HRMS Setup configuration (Admin / authorized Setup Admins only)."),
    ("hrms.location_assignments.manage", "hrms", "hrms-setup", "manage", "ALL", "Assign primary and additional eligible office locations to employees and inspect assignment history."),
    # I. Administration
    ("hrms.employees.manage", "hrms", "hrms", "manage", "ALL", "Company-wide HRMS employee directory and workforce administration access."),
    ("hrms.assets", "hrms", "assets", "manage", "ALL", "Administer HRMS Asset Management module (company-wide asset inventory, assignments, returns, and maintenance)."),
    ("hrms.view", "hrms", "hrms", "view", "ALL", "Legacy base HRMS read-only marker (not required for employee self-service)."),
    ("hrms.create", "hrms", "hrms", "create", "ALL", "Legacy broad HRMS create marker (not required for employee self-service)."),
    ("hrms.update", "hrms", "hrms", "update", "ALL", "Legacy broad HRMS edit marker (not required for employee self-service)."),
    ("hrms.manage", "hrms", "hrms", "manage", "ALL", "Full administrative control over all HRMS modules, approvals, configurations, and global setup."),
]


async def seed_permissions() -> None:
    configure_logging()
    session_factory = get_sessionmaker()

    async with session_factory() as session:
        permission_repo = PermissionRepository(session)
        created_perms: list[Permission] = []

        for code, module, page, action, scope, description in NEW_PERMISSIONS:
            existing = await permission_repo.get_by_code(code)
            if existing is None:
                perm = Permission(
                    code=code,
                    module=module,
                    page=page,
                    action=action,
                    scope=scope,
                    description=description,
                )
                session.add(perm)
                created_perms.append(perm)
                logger.info(f"Created permission: {code}")
            else:
                if (
                    existing.page != page
                    or existing.action != action
                    or existing.scope != scope
                    or existing.description != description
                ):
                    existing.page = page
                    existing.action = action
                    existing.scope = scope
                    existing.description = description
                created_perms.append(existing)

        await session.flush()

        # Grant to super_admin and any admin role
        role_stmt = select(Role)
        all_roles = (await session.execute(role_stmt)).scalars().all()
        for role in all_roles:
            if role.name in ("super_admin", "admin") or "admin" in role.name.lower():
                for perm in created_perms:
                    existing_grant_stmt = select(RolePermission).where(
                        RolePermission.role_id == role.id,
                        RolePermission.permission_id == perm.id,
                    )
                    has_perm = (await session.execute(existing_grant_stmt)).scalar_one_or_none()
                    if has_perm is None:
                        session.add(RolePermission(role_id=role.id, permission_id=perm.id))
                        logger.info(f"Granted {perm.code} to {role.name}")

        await session.commit()
        logger.info("HRMS permissions seeded successfully.")


if __name__ == "__main__":
    try:
        asyncio.run(seed_permissions())
    finally:
        asyncio.run(dispose_engine())
