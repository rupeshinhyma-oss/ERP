"""
Public start-up configuration for the Flutter mobile app.

The app is built knowing ONLY the ERP_Main API address (a build-time setting, never hard-coded in source).  On start it
calls ``GET /api/v1/mobile/config`` to learn the API address of every connected ERP, so moving an ERP to a new server
is an environment-variable change here and needs no new app release.

Address resolution per ERP key (first non-empty wins):
  1. ``MOBILE_<KEY>_API_URL``  -- public address phones can reach (set this if ``<KEY>_API_URL`` is a private/internal one)
  2. ``<KEY>_API_URL``         -- the address ERP_Main already uses (``settings.get_erp_api_url``)
ERPs without a resolvable address are left out.  Nothing secret is returned.
"""

from __future__ import annotations

import logging
import os

from fastapi import APIRouter, Depends, Request
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.config import settings
from app.core.responses import build_success_response
from app.database.session import get_db_session
from app.erp_registry.models import ErpInstance, ErpStatus

logger = logging.getLogger(__name__)

router = APIRouter(prefix="/mobile", tags=["Mobile App"])

_DEFAULT_ERPS: list[tuple[str, str]] = [("inhyma", "Inhyma ERP"), ("yinglima", "Yinglima ERP")]


def _clean_api_base(raw: str) -> str:
    cleaned = (raw or "").strip().rstrip("/")
    if cleaned.endswith("/api/v1"):
        cleaned = cleaned[: -len("/api/v1")].rstrip("/")
    return cleaned


def resolve_mobile_api_url(erp_key: str) -> str:
    """Public API origin (no trailing slash, no /api/v1) the phone should use for `erp_key`, or ""."""
    env_name = f"MOBILE_{erp_key.strip().upper().replace('-', '_')}_API_URL"
    explicit = _clean_api_base(os.environ.get(env_name, "") or str(getattr(settings, env_name, "") or ""))
    if explicit:
        return explicit
    return _clean_api_base(settings.get_erp_api_url(erp_key))


async def _registry(db: AsyncSession) -> list[tuple[str, str]]:
    try:
        rows = (
            await db.execute(
                select(ErpInstance.key, ErpInstance.display_name, ErpInstance.name).where(
                    ErpInstance.status == ErpStatus.ACTIVE
                )
            )
        ).all()
    except Exception as exc:  # noqa: BLE001 -- the app must still start if the registry is unavailable
        logger.warning("ERP registry unavailable for /mobile/config (%s); using defaults", exc)
        return list(_DEFAULT_ERPS)
    found = [((key or "").strip().lower(), (display or name or key or "").strip()) for key, display, name in rows if key]
    return found or list(_DEFAULT_ERPS)


@router.get("/config", summary="Public start-up configuration for the mobile app (ERP API addresses, versions)")
async def mobile_config(request: Request, db: AsyncSession = Depends(get_db_session)) -> dict:
    erps = []
    for key, name in await _registry(db):
        api_url = resolve_mobile_api_url(key)
        if api_url:
            erps.append({"key": key, "name": name, "api_url": api_url})
    data = {
        "control_plane": {"key": "control-plane", "name": "ERP Dashboard"},
        "erps": erps,
        "app_version": {
            "min_supported": settings.MOBILE_MIN_APP_VERSION,
            "latest": settings.MOBILE_LATEST_APP_VERSION,
        },
    }
    return build_success_response(data, request_id=getattr(request.state, "request_id", "-"))
