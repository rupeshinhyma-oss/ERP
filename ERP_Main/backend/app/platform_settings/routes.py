"""Read-Only Runtime Platform Settings Endpoint (AUD-009).

Exposes live, non-secret control-plane configuration values so the Settings UI
reflects real backend runtime state instead of hardcoded mock inputs.
"""

from __future__ import annotations

from fastapi import APIRouter, Depends, Request

from app.core.config import settings
from app.core.responses import build_success_response
from app.platform_authz.dependencies import AuthorizedPrincipal, require_platform_permission

router = APIRouter(prefix="/global/settings", tags=["Platform Settings"])


@router.get("", summary="Get read-only control-plane runtime configuration")
async def get_runtime_settings(
    request: Request,
    _principal: AuthorizedPrincipal = Depends(require_platform_permission("platform.settings.view")),
) -> dict:
    """Return live non-secret runtime settings managed by deployment environment config."""
    data = {
        "read_only": True,
        "managed_by": "Environment variables & deployment configuration",
        "app_name": settings.APP_NAME,
        "app_version": settings.APP_VERSION,
        "environment": settings.ENVIRONMENT.value,
        "api_v1_prefix": settings.API_V1_PREFIX,
        "federation_issuer": settings.FEDERATION_ISSUER,
        "platform_access_token_expire_minutes": settings.PLATFORM_ACCESS_TOKEN_EXPIRE_MINUTES,
        "global_access_token_expire_minutes": getattr(settings, "GLOBAL_ACCESS_TOKEN_EXPIRE_MINUTES", 60),
        "global_refresh_token_expire_days": getattr(settings, "GLOBAL_REFRESH_TOKEN_EXPIRE_DAYS", 7),
        "ecosystem_session_revalidate_ttl_seconds": getattr(
            settings, "ECOSYSTEM_SESSION_REVALIDATE_TTL_SECONDS", 60
        ),
        "global_self_registration_enabled": getattr(settings, "GLOBAL_SELF_REGISTRATION_ENABLED", False),
        "cors_allowed_origins": settings.cors_allowed_origins_list,
    }
    return build_success_response(data, request_id=getattr(request.state, "request_id", ""))
