"""
Targeted, Safe HRMS Excessive Grant Audit & Cleanup Utility.

Purpose:
- Identifies excessive broad/administrative HRMS permissions assigned to:
  1. The default normal employee role (``user``), OR
  2. Direct user overrides (``user_permissions`` with ``is_granted=True``) on
     ordinary non-Admin, non-HR employee accounts (when targeted explicitly or
     via safe employee-only scope).

STRICT SAFETY GUARANTEES:
- DRY-RUN BY DEFAULT: makes ZERO database modifications unless ``--apply`` is explicitly passed.
- NEVER deletes rows from the ``permissions`` catalog.
- NEVER modifies ``super_admin``, ``admin``, or ``HR`` roles or users holding those roles.
- NEVER revokes non-HRMS operational/department direct grants (e.g. CRM, Sales, Purchase, Inventory, Tasks).
- NEVER deletes or overwrites explicit ``DENY`` overrides (``is_granted=False``).
"""

from __future__ import annotations

import argparse
import asyncio
import json
from typing import Any

from sqlalchemy import delete, select

from app.core.logging import configure_logging, get_logger
from app.database.engine import dispose_engine, get_sessionmaker
from app.rbac.models import Permission, Role, RoleAssignmentStatus, RolePermission, UserPermission, UserRole
from app.users.models import User

logger = get_logger(__name__)

# Codes that do NOT belong on the default `user` role (only own_view self-service belongs on `user`)
USER_ROLE_DISALLOWED_HRMS_CODES: frozenset[str] = frozenset(
    {
        "hrms.view",
        "hrms.create",
        "hrms.update",
        "hrms.approve",
        "hrms.manage",
        "hrms.setup",
        "hrms.setup.view",
        "hrms.setup.manage",
        "hrms.location_assignments.manage",
        "hrms.assets",
        "hrms.site_visits",
        "hrms.site_visits.manage",
        "hrms.payroll",
        "hrms.payroll.review",
        "hrms.payroll.configure",
        "hrms.payroll.approve",
        "hrms.attendance",
        "hrms.attendance.approve",
        "hrms.attendance.configure",
        "hrms.leave",
        "hrms.leave.approve",
        "hrms.leave.configure",
        "hrms.expenses",
        "hrms.expenses.approve",
        "hrms.expenses.configure",
        "hrms.employees.manage",
    }
)

# Legacy overly broad HRMS direct grants to clean from normal employees without touching
# intentional granular approver/configurator overrides (e.g. hrms.leave.approve, hrms.expenses.approve)
LEGACY_EXCESSIVE_DIRECT_HRMS_CODES: frozenset[str] = frozenset(
    {
        "hrms.view",
        "hrms.create",
        "hrms.update",
        "hrms.approve",
        "hrms.manage",
        "hrms.setup",
        "hrms.payroll",
        "hrms.assets",
    }
)

# Clean Employee Self-Service permissions that belong on the default `user` role
SELF_SERVICE_HRMS_CODES: tuple[str, ...] = (
    "hrms.attendance.own_view",
    "hrms.leave.own_view",
    "hrms.expenses.own_view",
    "hrms.payroll.own_view",
)

PROTECTED_ROLE_NAMES: frozenset[str] = frozenset({"super_admin", "admin", "hr", "human_resources"})


async def run_cleanup(*, apply: bool = False, usernames: list[str] | None = None) -> dict[str, Any]:
    configure_logging()
    session_factory = get_sessionmaker()
    report: dict[str, Any] = {
        "mode": "APPLY" if apply else "DRY_RUN",
        "default_user_role_removed": [],
        "default_user_role_added": [],
        "direct_overrides_removed": [],
        "preserved_protected_users": [],
        "preserved_non_hrms_grants_count": 0,
    }

    async with session_factory() as session:
        all_perms = {p.code: p for p in (await session.scalars(select(Permission))).all()}

        # 1. Inspect / clean default `user` role
        user_role = (
            await session.scalars(select(Role).where(Role.name == "user", Role.deleted_at.is_(None)))
        ).first()
        if user_role is not None:
            rp_rows = (
                await session.execute(
                    select(RolePermission, Permission.code)
                    .join(Permission, Permission.id == RolePermission.permission_id)
                    .where(RolePermission.role_id == user_role.id)
                )
            ).all()
            current_codes = {code for _, code in rp_rows}

            for rp, code in rp_rows:
                if code in USER_ROLE_DISALLOWED_HRMS_CODES:
                    report["default_user_role_removed"].append(code)
                    if apply:
                        await session.delete(rp)

            for ss_code in SELF_SERVICE_HRMS_CODES:
                if ss_code not in current_codes and ss_code in all_perms:
                    report["default_user_role_added"].append(ss_code)
                    if apply:
                        session.add(RolePermission(role_id=user_role.id, permission_id=all_perms[ss_code].id))

        # 2. Inspect / clean ONLY excessive HRMS direct grants (is_granted=True) on non-protected normal employees
        users_stmt = select(User).where(User.deleted_at.is_(None))
        if usernames:
            lowered = {u.strip().lower() for u in usernames if u.strip()}
            users = [u for u in (await session.scalars(users_stmt)).all() if (u.username or "").lower() in lowered]
        else:
            users = list((await session.scalars(users_stmt)).all())

        for u in users:
            role_names = set(
                (
                    await session.scalars(
                        select(Role.name)
                        .join(UserRole, UserRole.role_id == Role.id)
                        .where(
                            UserRole.user_id == u.id,
                            UserRole.status == RoleAssignmentStatus.ACTIVE,
                            Role.deleted_at.is_(None),
                        )
                    )
                ).all()
            )
            role_names_lower = {r.strip().lower() for r in role_names}
            if getattr(u, "is_super_admin", False) or (role_names_lower & PROTECTED_ROLE_NAMES):
                report["preserved_protected_users"].append(
                    {"username": u.username, "roles": sorted(role_names)}
                )
                continue

            up_rows = (
                await session.execute(
                    select(UserPermission, Permission.code)
                    .join(Permission, Permission.id == UserPermission.permission_id)
                    .where(UserPermission.user_id == u.id)
                )
            ).all()

            removed_for_user: list[str] = []
            for up, code in up_rows:
                # NEVER touch explicit DENY overrides (is_granted == False)
                if not up.is_granted:
                    continue
                # NEVER touch non-HRMS operational grants
                if not code.startswith("hrms."):
                    report["preserved_non_hrms_grants_count"] += 1
                    continue
                # Only target legacy overly broad HRMS codes on normal employees (preserving deliberate
                # granular overrides such as hrms.leave.approve / hrms.expenses.approve / hrms.location_assignments.manage)
                is_targeted_employee = bool(usernames) or (role_names_lower <= {"user", "employee"})
                if is_targeted_employee and code in LEGACY_EXCESSIVE_DIRECT_HRMS_CODES:
                    removed_for_user.append(code)
                    if apply:
                        await session.execute(delete(UserPermission).where(UserPermission.id == up.id))

            if removed_for_user:
                report["direct_overrides_removed"].append(
                    {
                        "username": u.username,
                        "roles": sorted(role_names),
                        "removed_hrms_codes": sorted(removed_for_user),
                    }
                )

        if apply:
            await session.commit()

    return report


def main() -> None:
    parser = argparse.ArgumentParser(description="Safely audit/clean excessive HRMS grants on normal employees.")
    parser.add_argument("--apply", action="store_true", help="Commit changes (default is read-only dry-run).")
    parser.add_argument(
        "--users",
        nargs="*",
        default=None,
        help="Optional specific usernames to inspect/clean (protected Admin/HR accounts are always skipped).",
    )
    args = parser.parse_args()

    async def _run() -> None:
        try:
            res = await run_cleanup(apply=args.apply, usernames=args.users)
            print(json.dumps(res, indent=2))
        finally:
            await dispose_engine()

    asyncio.run(_run())


if __name__ == "__main__":
    main()
