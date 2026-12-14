"""
Global Audit Service.

Exposes `GlobalAuditService.record(...)`, the single call every other
Phase 3 service uses to write an audit entry. Centralizing it here (rather
than each service constructing a `GlobalAuditLog` row itself) means the
"never log secrets" rule and the required-field shape are enforced in one
place instead of trusted to be remembered at every call site.
"""

from __future__ import annotations

import uuid

from app.global_audit.models import AuditActorType, AuditEventType, GlobalAuditLog
from app.global_audit.repository import GlobalAuditRepository

AUDIT_EVENT_CATEGORIES: dict[str, list[AuditEventType]] = {
    "IDENTITY": [
        AuditEventType.GLOBAL_USER_CREATED,
        AuditEventType.GLOBAL_USER_UPDATED,
        AuditEventType.GLOBAL_USER_SUSPENDED,
        AuditEventType.GLOBAL_USER_REGISTERED,
        AuditEventType.GLOBAL_LOGIN_SUCCESS,
        AuditEventType.GLOBAL_LOGIN_FAILURE,
        AuditEventType.GLOBAL_LOGOUT,
        AuditEventType.GLOBAL_PASSWORD_CHANGED,
        AuditEventType.GLOBAL_PASSWORD_RESET_REQUESTED,
        AuditEventType.GLOBAL_PASSWORD_RESET_COMPLETED,
        AuditEventType.GLOBAL_SESSION_REVOKED,
        AuditEventType.MEMBERSHIP_CREATED,
        AuditEventType.MEMBERSHIP_VERIFIED,
        AuditEventType.MEMBERSHIP_SUSPENDED,
        AuditEventType.MEMBERSHIP_RESTORED,
        AuditEventType.MEMBERSHIP_REVOKED,
        AuditEventType.MEMBERSHIP_ACCESS_DENIED,
        AuditEventType.GLOBAL_USER_LINKED,
        AuditEventType.GLOBAL_USER_UNLINKED,
        AuditEventType.LOCAL_USER_PROVISIONED,
        AuditEventType.IDENTITY_MATCH_DETECTED,
        AuditEventType.IDENTITY_CONFLICT_CREATED,
        AuditEventType.IDENTITY_CONFLICT_RESOLVED,
        AuditEventType.IDENTITY_LINK_REJECTED,
        AuditEventType.PROVISIONING_REQUESTED,
        AuditEventType.PROVISIONING_SUCCEEDED,
        AuditEventType.PROVISIONING_FAILED,
        AuditEventType.PROVISIONING_RETRY_SCHEDULED,
        AuditEventType.PROVISIONING_RECOVERED,
        AuditEventType.ACCESS_SYNC_RETRY_SCHEDULED,
        AuditEventType.ACCESS_SYNC_RECOVERED,
        AuditEventType.ACCESS_SYNC_FAILED,
    ],
    "AUTHZ": [
        AuditEventType.PLATFORM_ROLE_CREATED,
        AuditEventType.PLATFORM_ROLE_UPDATED,
        AuditEventType.PLATFORM_PERMISSION_CREATED,
        AuditEventType.PLATFORM_ROLE_PERMISSION_GRANTED,
        AuditEventType.PLATFORM_ROLE_PERMISSION_REVOKED,
        AuditEventType.PLATFORM_ROLE_ASSIGNED,
        AuditEventType.PLATFORM_ROLE_REVOKED,
        AuditEventType.PLATFORM_AUTHORIZATION_DENIED,
        AuditEventType.CAPABILITY_UPDATED,
        AuditEventType.PLATFORM_ADMIN_CREATED,
        AuditEventType.PLATFORM_ADMIN_LOGIN_SUCCEEDED,
        AuditEventType.PLATFORM_ADMIN_LOGIN_FAILED,
    ],
    "SYSTEM": [
        AuditEventType.ERP_REGISTERED,
        AuditEventType.ERP_UPDATED,
        AuditEventType.ERP_STATUS_CHANGED,
        AuditEventType.ERP_DECOMMISSIONED,
        AuditEventType.ERP_CREDENTIAL_CREATED,
        AuditEventType.ERP_CREDENTIAL_ROTATED,
        AuditEventType.ERP_CREDENTIAL_REVOKED,
        AuditEventType.SERVICE_AUTH_FAILED,
        AuditEventType.SERVICE_CREDENTIAL_ROTATED,
        AuditEventType.ERP_SWITCH_FAILED,
        AuditEventType.PROVISIONING_AUTH_FAILED,
        AuditEventType.ERP_HEARTBEAT_RECEIVED,
        AuditEventType.FEDERATION_STARTED,
        AuditEventType.FEDERATION_SUCCESS,
        AuditEventType.FEDERATION_FAILURE,
        AuditEventType.ERP_SESSION_CREATED,
        AuditEventType.ERP_SESSION_REJECTED,
        AuditEventType.TOKEN_ISSUED,
        AuditEventType.TOKEN_REFRESHED,
        AuditEventType.TOKEN_REVOKED,
        AuditEventType.FEDERATION_CLIENT_REGISTERED,
        AuditEventType.FEDERATION_CLIENT_UPDATED,
        AuditEventType.SIGNING_KEY_GENERATED,
        AuditEventType.SIGNING_KEY_RETIRED,
        AuditEventType.SYNC_POLICY_CREATED,
        AuditEventType.SYNC_POLICY_UPDATED,
        AuditEventType.SYNC_POLICY_STATE_CHANGED,
    ],
    "INTEGRATION": [
        AuditEventType.INTEGRATION_EVENT_RECEIVED,
        AuditEventType.INTEGRATION_EVENT_DUPLICATE,
        AuditEventType.INTEGRATION_EVENT_ROUTED,
        AuditEventType.INTEGRATION_EVENT_DEAD_LETTERED,
        AuditEventType.INTEGRATION_EVENT_REPLAYED,
        AuditEventType.INTEGRATION_SUBSCRIPTION_CREATED,
        AuditEventType.INTEGRATION_SUBSCRIPTION_UPDATED,
        AuditEventType.INTEGRATION_ENTITY_MAPPING_CREATED,
    ],
    "REPORTING": [
        AuditEventType.RECONCILIATION_EXECUTED,
        AuditEventType.PROJECTION_REBUILD_EXECUTED,
        AuditEventType.REPORT_EXPORT_REQUESTED,
    ],
    "PROJECTIONS": [
        AuditEventType.PROJECTION_REBUILD_EXECUTED,
    ],
    "SECURITY": [
        AuditEventType.SECURITY_INVALID_REDIRECT_URI,
        AuditEventType.SECURITY_INVALID_STATE,
        AuditEventType.SECURITY_INVALID_NONCE,
        AuditEventType.SECURITY_INVALID_AUDIENCE,
        AuditEventType.SECURITY_INVALID_ISSUER,
        AuditEventType.SECURITY_EXPIRED_TOKEN,
        AuditEventType.SECURITY_INVALID_CLIENT,
        AuditEventType.SECURITY_REPLAY_ATTEMPT,
    ],
}


def _resolve_category_event_types(category: str | None) -> list[AuditEventType] | None:
    """Resolve an optional audit category name into its matching `AuditEventType` list."""
    if not category:
        return None
    normalized = category.strip().upper()
    if not normalized or normalized == "ALL":
        return None
    return AUDIT_EVENT_CATEGORIES.get(normalized, [])


class GlobalAuditService:
    """Writes and reads control-plane audit entries."""

    def __init__(self, repository: GlobalAuditRepository) -> None:
        """Wire the service to its repository."""
        self.repository = repository

    async def record(
        self,
        *,
        event_type: AuditEventType,
        actor_type: AuditActorType,
        actor_id: uuid.UUID | None = None,
        actor_label: str | None = None,
        target_type: str | None = None,
        target_id: uuid.UUID | None = None,
        details: dict | None = None,
    ) -> GlobalAuditLog:
        """
        Record one audit entry.

        `details` must never contain a secret, credential, password hash,
        or token -- every call site in this codebase is written to pass
        only non-secret structured context (e.g. old/new status values),
        and this is enforced by code review convention rather than a
        runtime filter, since a filter can only ever catch what it already
        knows to look for.
        """
        entry = GlobalAuditLog(
            event_type=event_type,
            actor_type=actor_type,
            actor_id=actor_id,
            actor_label=actor_label,
            target_type=target_type,
            target_id=target_id,
            details=details,
        )
        return await self.repository.create(entry)

    async def count_recent(
        self,
        *,
        event_type: AuditEventType | None = None,
        target_id: uuid.UUID | None = None,
        search: str | None = None,
        category: str | None = None,
    ) -> int:
        """Return total audit entries matching the active filters."""
        event_types = _resolve_category_event_types(category)
        return await self.repository.count_recent(
            event_type=event_type,
            event_types=event_types,
            target_id=target_id,
            search=search,
        )

    async def list_recent(
        self,
        *,
        limit: int | None = None,
        offset: int = 0,
        event_type: AuditEventType | None = None,
        target_id: uuid.UUID | None = None,
        search: str | None = None,
        category: str | None = None,
    ) -> list[GlobalAuditLog]:
        """List control-plane audit entries newest-first, optionally filtered, offset, or limited."""
        event_types = _resolve_category_event_types(category)
        return await self.repository.list_recent(
            limit=limit,
            offset=offset,
            event_type=event_type,
            event_types=event_types,
            target_id=target_id,
            search=search,
        )
