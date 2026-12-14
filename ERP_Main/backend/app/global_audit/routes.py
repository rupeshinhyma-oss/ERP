"""
Global Audit Log Routes.

Read-only. Entries are written internally by other services calling
`GlobalAuditService.record(...)` directly -- there is no `POST` route
here, since an audit log that could be written arbitrarily over HTTP
would not be trustworthy as an audit log.

Phase 5 (Section 22): uses `require_platform_permission("platform.audit.read")`
instead of `require_platform_admin` directly -- additive, not a
narrowing; a PlatformAdmin still satisfies this exactly as before.
"""

from __future__ import annotations

import uuid

from fastapi import APIRouter, Depends, Query, Request

from app.core.responses import build_success_response
from app.global_audit.dependencies import get_global_audit_service
from app.global_audit.models import AuditEventType
from app.global_audit.schemas import GlobalAuditLogRead
from app.global_audit.service import GlobalAuditService
from app.platform_authz.dependencies import AuthorizedPrincipal, require_platform_permission

router = APIRouter(prefix="/global/audit", tags=["Global Audit"])


def _request_id(request: Request) -> str:
    """Return the request's correlation ID set by `RequestIdMiddleware`."""
    return getattr(request.state, "request_id", "")


@router.get("", summary="List recent control-plane audit entries")
async def list_audit_entries(
    request: Request,
    limit: int = Query(default=200, ge=1, le=500),
    offset: int = Query(default=0, ge=0),
    event_type: AuditEventType | None = None,
    category: str | None = Query(default=None, max_length=40),
    search: str | None = Query(default=None, max_length=200),
    target_id: uuid.UUID | None = None,
    _principal: AuthorizedPrincipal = Depends(require_platform_permission("platform.audit.view")),
    service: GlobalAuditService = Depends(get_global_audit_service),
) -> dict:
    """List control-plane audit entries newest-first with server-side filtering and pagination metadata."""
    entries = await service.list_recent(
        limit=limit,
        offset=offset,
        event_type=event_type,
        target_id=target_id,
        search=search,
        category=category,
    )
    total_records = await service.count_recent(
        event_type=event_type,
        target_id=target_id,
        search=search,
        category=category,
    )
    data = [GlobalAuditLogRead.model_validate(e).model_dump(mode="json") for e in entries]
    total_pages = max(1, (total_records + limit - 1) // limit)
    current_page = (offset // limit) + 1
    pagination = {
        "current_page": current_page,
        "total_pages": total_pages,
        "total_records": total_records,
        "page_size": limit,
        "offset": offset,
        "has_previous": offset > 0,
        "has_next": (offset + len(data)) < total_records,
    }
    return build_success_response(data, request_id=_request_id(request), pagination=pagination)
