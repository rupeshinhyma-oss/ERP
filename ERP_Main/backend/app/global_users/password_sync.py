"""
One password per person, shared across ERP_Main and every ERP they may use.

* ERP_Main -> ERPs: when a person's password is changed in ERP_Main, `push_password_to_memberships`
  re-provisions it into every ERP where their membership is ACTIVE (the ERP's provisioning endpoint
  already updates an existing user's password).
* ERP -> ERP_Main: an ERP that changes a password calls `POST /internal/users/password` (below); ERP_Main
  stores it centrally and fans it out to the person's OTHER ERPs.

Everything here is best-effort and never raises into the caller: a password change that succeeded where
the user made it must not fail because another ERP was asleep.  Sign-in on any ERP also falls back to a
central check, so a missed push does not lock anybody out.
"""

from __future__ import annotations

import hmac
import logging
from typing import Any

from fastapi import APIRouter, Depends, Header, Request
from pydantic import BaseModel, Field
from sqlalchemy import func, select
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.config import settings
from app.core.exceptions import NotFoundException, UnauthorizedException
from app.core.responses import build_success_response
from app.database.session import get_db_session
from app.erp_memberships.models import ErpMembership, ErpMembershipStatus
from app.erp_registry.models import ErpInstance
from app.global_auth.models import GlobalUserCredential
from app.global_users.models import GlobalUser, GlobalUserStatus
from app.identity_linking.adapters.registry import get_adapter_registry
from app.platform_auth.models import PlatformAdmin

logger = logging.getLogger(__name__)

router = APIRouter(prefix="/internal/users", tags=["Internal (service credential)"])


async def push_password_to_memberships(
    db: AsyncSession, user: GlobalUser, new_password: str | None = None, *, exclude_erp_key: str | None = None
) -> dict[str, list[str]]:
    """Push `display_name` (and optional `new_password`) to every ERP the user has an ACTIVE membership in. Never raises."""
    result: dict[str, list[str]] = {"synced": [], "failed": []}
    try:
        rows = (
            await db.execute(
                select(ErpInstance)
                .join(ErpMembership, ErpMembership.erp_instance_id == ErpInstance.id)
                .where(
                    ErpMembership.global_user_id == user.id,
                    ErpMembership.status == ErpMembershipStatus.ACTIVE,
                )
            )
        ).scalars().all()
    except Exception:  # pragma: no cover - defensive
        logger.exception("Could not list memberships for password push.")
        return result
    skip = (exclude_erp_key or "").strip().lower()
    for erp in rows:
        if skip and (erp.key or "").strip().lower() == skip:
            continue
        try:
            adapter = get_adapter_registry().get_adapter(erp)
            kwargs: dict[str, Any] = {
                "email": user.primary_email,
                "display_name": user.display_name,
                "password": new_password,
            }
            if user.phone:
                import inspect

                try:
                    sig = inspect.signature(adapter.provision_local_user)
                    if "phone" in sig.parameters or any(
                        p.kind == inspect.Parameter.VAR_KEYWORD for p in sig.parameters.values()
                    ):
                        kwargs["phone"] = user.phone
                except Exception:
                    pass
            res = await adapter.provision_local_user(erp, **kwargs)
            (result["synced"] if res is not None else result["failed"]).append(erp.key)
        except Exception:
            logger.warning("Password push to ERP %s failed; sign-in falls back to a central check.", erp.key)
            result["failed"].append(erp.key)
    return result


_SENSITIVE_METADATA_KEYS = frozenset({"default_password", "password", "password_hash", "plain_password", "raw_password"})


def strip_sensitive_metadata(metadata: dict[str, Any] | None) -> dict[str, Any] | None:
    """Return a copy of metadata with all plaintext password fields removed."""
    if not metadata:
        return None
    cleaned = {k: v for k, v in metadata.items() if str(k).lower() not in _SENSITIVE_METADATA_KEYS}
    return cleaned or None


def store_central_password(db_user: GlobalUser, credential: GlobalUserCredential | None, new_password: str, db: AsyncSession):
    """Record the person's password centrally with Argon2id hashing in credentials table -- never store plaintext in metadata_json."""
    from app.global_auth.security import hash_password as hash_global_password

    db_user.metadata_json = strip_sensitive_metadata(db_user.metadata_json)
    hashed = hash_global_password(new_password)
    if credential is None:
        db.add(GlobalUserCredential(global_user_id=db_user.id, password_hash=hashed, must_change_password=False))
    else:
        credential.password_hash = hashed
        credential.must_change_password = False


class PasswordSyncRequest(BaseModel):
    email: str = Field(..., min_length=3, max_length=320)
    new_password: str = Field(..., min_length=1, max_length=256)


def _verify_erp_caller(authorization: str | None, erp_key: str | None) -> str:
    """
    Authenticate an ERP by its service credential.

    Any credential configured for that ERP is accepted (its own credential, the _PREVIOUS one during a rotation, or
    the shared fallback when it has none of its own) -- see `Settings.get_accepted_service_credentials_for_erp`.
    Every candidate is compared in constant time, and the error says which kind of problem it is.
    """
    key = (erp_key or "").strip().lower()
    presented = (authorization or "")
    presented = presented[7:].strip() if presented.lower().startswith("bearer ") else ""
    if not key:
        raise UnauthorizedException("Invalid service credential: the X-ERP-Key header is missing.")
    accepted = settings.get_accepted_service_credentials_for_erp(key)
    if not accepted:
        raise UnauthorizedException(
            f"Invalid service credential: ERP_Main has no credential configured for ERP '{key}'."
        )
    if not presented:
        raise UnauthorizedException("Invalid service credential: no bearer credential was sent.")
    matched = False
    for candidate in accepted:
        # No early exit: the time taken does not reveal which (if any) candidate matched.
        matched = hmac.compare_digest(presented.encode(), candidate.encode()) or matched
    if not matched:
        raise UnauthorizedException(
            f"Invalid service credential: the credential sent by ERP '{key}' does not match any credential "
            f"ERP_Main has for it."
        )
    return key


@router.post("/password", summary="An ERP reports that a user's password changed there")
async def sync_password_from_erp(
    payload: PasswordSyncRequest,
    request: Request,
    authorization: str | None = Header(default=None),
    x_erp_key: str | None = Header(default=None, alias="X-ERP-Key"),
    db: AsyncSession = Depends(get_db_session),
) -> dict:
    """Store the new password centrally and fan it out to the person's other ERPs (best effort)."""
    erp_key = _verify_erp_caller(authorization, x_erp_key)
    email = payload.email.strip().lower()
    user = await db.scalar(select(GlobalUser).where(func.lower(GlobalUser.primary_email) == email))
    if user is None or user.status != GlobalUserStatus.ACTIVE:
        raise NotFoundException("No active central user for that email.")

    credential = await db.scalar(select(GlobalUserCredential).where(GlobalUserCredential.global_user_id == user.id))
    store_central_password(user, credential, payload.new_password, db)
    admin = await db.scalar(select(PlatformAdmin).where(func.lower(PlatformAdmin.email) == email))
    if admin is not None:
        from app.platform_auth.security import hash_password as hash_platform_password

        admin.password_hash = hash_platform_password(payload.new_password)
    await db.flush()
    await db.commit()  # persist before any network fan-out

    fanout = await push_password_to_memberships(db, user, payload.new_password, exclude_erp_key=erp_key)
    data: dict[str, Any] = {"stored": True, "pushed_to": fanout["synced"], "push_failed": fanout["failed"]}
    return build_success_response(data, request_id=getattr(request.state, "request_id", ""))


class ProfileSyncRequest(BaseModel):
    email: str = Field(..., min_length=3, max_length=320)
    display_name: str = Field(..., min_length=1, max_length=200)


@router.post("/profile", summary="An ERP reports that a user's display name changed there")
async def sync_profile_from_erp(
    payload: ProfileSyncRequest,
    request: Request,
    authorization: str | None = Header(default=None),
    x_erp_key: str | None = Header(default=None, alias="X-ERP-Key"),
    db: AsyncSession = Depends(get_db_session),
) -> dict:
    """Store the updated display_name centrally and fan it out to the person's other ERPs (best effort)."""
    erp_key = _verify_erp_caller(authorization, x_erp_key)
    email = payload.email.strip().lower()
    clean_name = payload.display_name.strip()
    user = await db.scalar(select(GlobalUser).where(func.lower(GlobalUser.primary_email) == email))
    if user is None or user.status != GlobalUserStatus.ACTIVE:
        raise NotFoundException("No active central user for that email.")

    user.display_name = clean_name
    admin = await db.scalar(select(PlatformAdmin).where(func.lower(PlatformAdmin.email) == email))
    if admin is not None:
        admin.display_name = clean_name
    await db.flush()
    await db.commit()

    fanout = await push_password_to_memberships(db, user, None, exclude_erp_key=erp_key)
    data: dict[str, Any] = {"stored": True, "pushed_to": fanout["synced"], "push_failed": fanout["failed"]}
    return build_success_response(data, request_id=getattr(request.state, "request_id", ""))


class SignOutRequest(BaseModel):
    email: str = Field(..., min_length=3, max_length=320)


@router.post("/signout", summary="An ERP reports that a person signed out there: sign them out everywhere")
async def signout_from_erp(
    payload: SignOutRequest,
    request: Request,
    authorization: str | None = Header(default=None),
    x_erp_key: str | None = Header(default=None, alias="X-ERP-Key"),
    db: AsyncSession = Depends(get_db_session),
) -> dict:
    """
    Server-to-server twin of the browser's central sign-out.  Works even if the browser never reached ERP_Main
    (no central session id, ERP_Main briefly unreachable from the page, cross-site blocking).
    """
    _verify_erp_caller(authorization, x_erp_key)
    from app.global_auth.ecosystem_session import sign_out_everywhere

    summary = await sign_out_everywhere(db, payload.email)
    return build_success_response(summary, request_id=getattr(request.state, "request_id", ""))