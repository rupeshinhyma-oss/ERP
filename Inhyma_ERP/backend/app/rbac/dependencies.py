"""
RBAC Dependencies.

Exposes :func:`require_permission`, the single enforcement point every
permission-protected route in the application depends on, plus the
:class:`RBACService` factory used by the roles/permissions management API.
"""

from __future__ import annotations

from collections.abc import Callable, Coroutine
from typing import Any

from fastapi import Depends
from sqlalchemy.ext.asyncio import AsyncSession

from app.auth.dependencies import get_current_user
from app.auth.service import CurrentUser
from app.cache.base import CacheBackend
from app.cache.dependency import get_cache
from app.core.exceptions import ForbiddenException
from app.database.session import get_db_session
from app.rbac.repository import PermissionRepository, RoleRepository, UserRoleRepository
from app.rbac.service import RBACService


def get_rbac_service(
    db: AsyncSession = Depends(get_db_session),
    cache: CacheBackend = Depends(get_cache),
) -> RBACService:
    """Build a request-scoped :class:`RBACService` wired to its repositories."""
    return RBACService(
        role_repository=RoleRepository(db),
        permission_repository=PermissionRepository(db),
        user_role_repository=UserRoleRepository(db),
        cache=cache,
    )


def _is_explicitly_denied(raw_perms: set[str], permission_code: str) -> bool:
    return (
        f"deny:{permission_code}" in raw_perms
        or f"block:{permission_code}" in raw_perms
        or f"!{permission_code}" in raw_perms
        or f"-{permission_code}" in raw_perms
    )


def require_permission(permission_code: str) -> Callable[..., Coroutine[Any, Any, CurrentUser]]:
    """
    Build a FastAPI dependency that authorizes a request against a single permission code,
    enforcing explicit DENY precedence over inherited grants.
    """

    async def _checker(current_user: CurrentUser = Depends(get_current_user)) -> CurrentUser:
        raw_perms = set(current_user.permissions or ())
        if _is_explicitly_denied(raw_perms, permission_code):
            raise ForbiddenException(f"Access to {permission_code!r} is explicitly denied for your account.")
        if current_user.is_super_admin or "*" in raw_perms:
            return current_user
        if permission_code not in raw_perms:
            raise ForbiddenException(f"This action requires the {permission_code!r} permission.")
        return current_user

    return _checker


def assert_user_has_any_permission(current_user: CurrentUser, *permission_codes: str) -> None:
    """Enforce that ``current_user`` holds at least one non-denied permission in ``permission_codes``."""
    raw_perms = set(current_user.permissions or ())
    if permission_codes and all(_is_explicitly_denied(raw_perms, code) for code in permission_codes):
        codes_display = " or ".join(repr(c) for c in permission_codes)
        raise ForbiddenException(f"Access to {codes_display} is explicitly denied for your account.")
    if current_user.is_super_admin or "*" in raw_perms:
        return
    if not any(
        (code in raw_perms) and not _is_explicitly_denied(raw_perms, code)
        for code in permission_codes
    ):
        codes_display = " or ".join(repr(c) for c in permission_codes)
        raise ForbiddenException(f"This action requires one of the following permissions: {codes_display}.")


def require_any_permission(*permission_codes: str) -> Callable[..., Coroutine[Any, Any, CurrentUser]]:
    """
    Build a FastAPI dependency that authorizes a request if the user holds ANY ONE of several
    permission codes (as opposed to :func:`require_permission`, which requires exactly one fixed code),
    while honoring explicit DENY overrides.
    """

    async def _checker(current_user: CurrentUser = Depends(get_current_user)) -> CurrentUser:
        assert_user_has_any_permission(current_user, *permission_codes)
        return current_user

    return _checker


def require_super_admin() -> Callable[..., Coroutine[Any, Any, CurrentUser]]:
    """
    Build a FastAPI dependency that verifies the current user has the super_admin role.
    """

    async def _checker(
        current_user: CurrentUser = Depends(get_current_user),
        rbac_service: RBACService = Depends(get_rbac_service),
    ) -> CurrentUser:
        if current_user.is_super_admin:
            return current_user
        roles = await rbac_service.list_roles_for_user(current_user.id)
        if not any(r.name == "super_admin" for r in roles):
            raise ForbiddenException("Only Super Administrators can perform this action.")
        return current_user

    return _checker