"""API routes for the Cargo Overview module."""

from __future__ import annotations

import asyncio
import json
from datetime import date
from typing import Any

from fastapi import APIRouter, Depends, File, Query, Request, Response, UploadFile, status
from sqlalchemy.ext.asyncio import AsyncSession

from app.auth.service import CurrentUser
from app.cargo_overview.schemas import (
    CargoChecklistUpdatePayload,
    CargoOverviewCreatePayload,
    CargoStageLiteral,
)
from app.cargo_overview.service import CargoOverviewService
from app.core.responses import build_success_response
from app.database.session import get_db_session
from app.rbac.dependencies import require_any_permission

router = APIRouter(prefix="/cargo-overview", tags=["Reports - Cargo Overview"])

_GRANULAR_CARGO_PERMS = (
    "cargo_overview.view",
    "cargo_overview.export",
    "cargo_overview.finance.view",
    "cargo_overview.gallery.view",
    "cargo_overview.gallery.upload",
    "cargo_overview.gallery.delete",
    "cargo_overview.cargo_status.view",
    "cargo_overview.cargo_status.edit",
    "cargo_overview.product_summary.view",
)

_VIEW_PERMS = (
    *_GRANULAR_CARGO_PERMS,
    "cargo_overview.manage",
)

_EXPORT_PERMS = (
    "cargo_overview.export",
    "cargo_overview.manage",
)

_EDIT_CARGO_PERMS = (
    "cargo_overview.cargo_status.edit",
    "cargo_overview.manage",
)

_UPLOAD_DOC_PERMS = (
    "cargo_overview.gallery.upload",
    "cargo_overview.manage",
)

_DELETE_DOC_PERMS = (
    "cargo_overview.gallery.delete",
    "cargo_overview.manage",
)


def _section_access(user: CurrentUser) -> dict[str, bool]:
    """Compute effective section visibility flags for the authenticated caller."""
    perms = set(user.permissions or ())
    is_full = (
        bool(getattr(user, "is_super_admin", False))
        or "*" in perms
        or "cargo_overview.manage" in perms
    )
    if is_full:
        return {
            "finance": True,
            "gallery": True,
            "cargo_status": True,
            "product_summary": True,
        }
    return {
        "finance": "cargo_overview.finance.view" in perms,
        "gallery": any(
            p in perms
            for p in (
                "cargo_overview.gallery.view",
                "cargo_overview.gallery.upload",
                "cargo_overview.gallery.delete",
            )
        ),
        "cargo_status": ("cargo_overview.cargo_status.view" in perms)
        or ("cargo_overview.cargo_status.edit" in perms),
        "product_summary": "cargo_overview.product_summary.view" in perms,
    }


def _redact_item_dict(item: dict[str, Any], access: dict[str, bool]) -> None:
    """Strip unpermitted section payloads from serialized CargoOverviewRow dicts."""
    if not access["finance"]:
        item["finance_rows"] = []
    if not access["gallery"]:
        item["documents"] = []
        item["docs_uploaded_count"] = 0
    if not access["cargo_status"]:
        item["checklist"] = []
        item["checklist_yes_count"] = 0
        item["cargo_remarks"] = None
    if not access["product_summary"]:
        item["products"] = []


def _rid(request: Request) -> str:
    return getattr(request.state, "request_id", "-")


def _actor_name(user: CurrentUser) -> str:
    return (
        getattr(user, "full_name", None)
        or getattr(user, "username", None)
        or getattr(user, "email", None)
        or "Admin"
    )


def get_cargo_overview_service(
    session: AsyncSession = Depends(get_db_session),
) -> CargoOverviewService:
    return CargoOverviewService(session)


@router.get("", summary="List Cargo Overview consignments (List View)")
async def list_cargo_overviews(
    request: Request,
    stage: CargoStageLiteral = Query(default="all", description="Filter by stage: pending | cleared | all"),
    warehouse: str | None = Query(default=None),
    search: str | None = Query(default=None),
    page: int | None = Query(default=None, ge=1),
    page_size: int | None = Query(default=None, ge=1, le=500),
    current_user: CurrentUser = Depends(require_any_permission(*_VIEW_PERMS)),
    service: CargoOverviewService = Depends(get_cargo_overview_service),
) -> Response:
    access = _section_access(current_user)
    payload = await service.list_overviews_payload(
        stage=stage,
        warehouse=warehouse,
        search=search,
        page=page,
        page_size=page_size,
        include_finance=access["finance"],
        include_gallery=access["gallery"],
        include_cargo_status=access["cargo_status"],
        include_product_summary=access["product_summary"],
    )
    envelope = build_success_response(
        data=payload,
        message="Cargo overviews fetched successfully.",
        request_id=_rid(request),
    )
    raw_json = await asyncio.to_thread(
        lambda: json.dumps(envelope, separators=(",", ":"), ensure_ascii=False).encode("utf-8")
    )
    return Response(content=raw_json, media_type="application/json")


@router.get("/export", summary="Export Cargo Overview list as CSV")
async def export_cargo_overviews(
    stage: CargoStageLiteral = Query(default="all"),
    warehouse: str | None = Query(default=None),
    search: str | None = Query(default=None),
    current_user: CurrentUser = Depends(require_any_permission(*_EXPORT_PERMS)),
    service: CargoOverviewService = Depends(get_cargo_overview_service),
) -> Response:
    access = _section_access(current_user)
    csv_bytes = await service.export_csv(
        stage=stage,
        warehouse=warehouse,
        search=search,
        include_gallery=access["gallery"],
        include_cargo_status=access["cargo_status"],
        include_finance=access["finance"],
    )
    filename = f"Cargo_Overview_{date.today().isoformat()}.csv"
    return Response(
        content=csv_bytes,
        media_type="text/csv; charset=utf-8",
        headers={"Content-Disposition": f'attachment; filename="{filename}"'},
    )


@router.get("/detail", summary="Get single Cargo Overview detail by consignment_key")
async def get_cargo_overview_detail(
    request: Request,
    key: str = Query(..., description="Consignment key"),
    current_user: CurrentUser = Depends(require_any_permission(*_VIEW_PERMS)),
    service: CargoOverviewService = Depends(get_cargo_overview_service),
) -> dict[str, Any]:
    row = await service.get_overview(consignment_key=key)
    payload = row.model_dump(mode="json")
    access = _section_access(current_user)
    if not all(access.values()):
        _redact_item_dict(payload, access)
    return build_success_response(
        data=payload,
        message="Cargo overview detail fetched successfully.",
        request_id=_rid(request),
    )


@router.post(
    "",
    status_code=status.HTTP_201_CREATED,
    summary="Create or update a Cargo Overview record",
)
async def upsert_cargo_overview(
    request: Request,
    payload: CargoOverviewCreatePayload,
    current_user: CurrentUser = Depends(require_any_permission(*_EDIT_CARGO_PERMS)),
    service: CargoOverviewService = Depends(get_cargo_overview_service),
) -> dict[str, Any]:
    row = await service.upsert_overview(
        payload=payload,
        user_id=current_user.id,
        user_name=_actor_name(current_user),
    )
    return build_success_response(
        data=row.model_dump(mode="json"),
        message="Cargo overview saved successfully.",
        request_id=_rid(request),
    )


@router.patch(
    "/checklist",
    summary="Update Cargo Status checklist toggles (Yes/No), remarks, ETD/ETA, or forwarder/agent",
)
async def update_cargo_status(
    request: Request,
    payload: CargoChecklistUpdatePayload,
    key: str = Query(..., description="Consignment key"),
    current_user: CurrentUser = Depends(require_any_permission(*_EDIT_CARGO_PERMS)),
    service: CargoOverviewService = Depends(get_cargo_overview_service),
) -> dict[str, Any]:
    updated = await service.update_cargo_status(
        consignment_key=key,
        payload=payload,
        user_id=current_user.id,
        user_name=_actor_name(current_user),
    )
    return build_success_response(
        data=updated,
        message="Cargo status updated successfully.",
        request_id=_rid(request),
    )


@router.post(
    "/documents",
    status_code=status.HTTP_201_CREATED,
    summary="Upload a document file to a Consignment Gallery slot",
)
async def upload_cargo_document(
    request: Request,
    key: str = Query(..., description="Consignment key"),
    slot_key: str = Query(..., description="Document slot key"),
    file: UploadFile = File(...),
    current_user: CurrentUser = Depends(require_any_permission(*_UPLOAD_DOC_PERMS)),
    service: CargoOverviewService = Depends(get_cargo_overview_service),
) -> dict[str, Any]:
    file_bytes = await file.read()
    slot = await service.upload_document(
        consignment_key=key,
        slot_key=slot_key,
        file_bytes=file_bytes,
        filename=file.filename or f"{slot_key}.pdf",
        content_type=file.content_type,
        user_id=current_user.id,
        user_name=_actor_name(current_user),
    )
    return build_success_response(
        data=slot.model_dump(mode="json"),
        message="Document uploaded to Consignment Gallery.",
        request_id=_rid(request),
    )


@router.delete(
    "/documents",
    summary="Delete a manually uploaded document from a Consignment Gallery slot",
)
async def delete_cargo_document(
    request: Request,
    key: str = Query(..., description="Consignment key"),
    slot_key: str = Query(..., description="Document slot key"),
    current_user: CurrentUser = Depends(require_any_permission(*_DELETE_DOC_PERMS)),
    service: CargoOverviewService = Depends(get_cargo_overview_service),
) -> dict[str, Any]:
    res = await service.delete_document(
        consignment_key=key,
        slot_key=slot_key,
        user_id=current_user.id,
        user_name=_actor_name(current_user),
    )
    return build_success_response(
        data=res,
        message="Document removed from Consignment Gallery.",
        request_id=_rid(request),
    )
