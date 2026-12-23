"""End-to-end RBAC tests for States & Provinces 8-permission wiring."""

from __future__ import annotations

from datetime import datetime, timezone
import uuid
from unittest.mock import AsyncMock

import pytest
from httpx import ASGITransport, AsyncClient

from app.audit.dependencies import get_audit_service
from app.auth.dependencies import get_current_user
from app.auth.service import CurrentUser
from app.core.constants import RecordStatus
from app.database.session import get_db_session
from app.main import create_application
from app.masters.states.dependencies import get_state_service
from app.masters.states.models import State
from app.masters.import_export import ImportSummary
from scripts.seed import BOOTSTRAP_PERMISSIONS

pytestmark = pytest.mark.asyncio


async def test_state_8_permissions_seed_and_route_enforcement():
    state_codes = {row[0] for row in BOOTSTRAP_PERMISSIONS if row[1] == "state"}
    assert state_codes == {
        "state.view",
        "state.create",
        "state.import",
        "state.export",
        "state.bulk_action",
        "state.update",
        "state.delete",
        "state.manage",
    }

    app = create_application()
    active_perms: set[str] = set()
    cid = uuid.uuid4()
    sid = uuid.uuid4()
    now = datetime.now(timezone.utc)
    state_obj = State(
        id=sid,
        country_id=cid,
        name="Gujarat",
        code="GJ",
        status=RecordStatus.ACTIVE,
        created_at=now,
        updated_at=now,
    )

    svc = AsyncMock()
    svc.list_paginated.return_value = ([state_obj], 1)
    svc.list_all_cached.return_value = [state_obj]
    svc.get_by_id_or_raise.return_value = state_obj
    svc.create.return_value = state_obj
    svc.update.return_value = state_obj
    svc.activate.return_value = state_obj
    svc.deactivate.return_value = state_obj
    svc.delete.return_value = None
    svc.export_file.return_value = b"name,code\nGujarat,GJ\n"
    svc.import_file.return_value = ImportSummary(total_rows=1, created=1, failed=0, errors=[])

    async def _noop_db():
        yield AsyncMock()

    app.dependency_overrides[get_db_session] = _noop_db
    app.dependency_overrides[get_audit_service] = lambda: AsyncMock()
    app.dependency_overrides[get_state_service] = lambda: svc
    app.dependency_overrides[get_current_user] = lambda: CurrentUser(
        id=uuid.uuid4(),
        username="state_tester",
        permissions=set(active_perms),
    )

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://testserver") as ac:
        # Unrelated perm -> all guarded State routes blocked
        active_perms.add("brand.view")
        assert (await ac.get("/api/v1/masters/states")).status_code == 403
        assert (await ac.get(f"/api/v1/masters/states/{sid}")).status_code == 403
        assert (await ac.post("/api/v1/masters/states", json={"country_id": str(cid), "name": "X"})).status_code == 403
        assert (await ac.get("/api/v1/masters/states/export?format=csv")).status_code == 403
        assert (await ac.patch(f"/api/v1/masters/states/{sid}", json={"name": "Y"})).status_code == 403
        assert (await ac.post(f"/api/v1/masters/states/{sid}/activate")).status_code == 403
        assert (await ac.post(f"/api/v1/masters/states/{sid}/deactivate")).status_code == 403
        assert (await ac.delete(f"/api/v1/masters/states/{sid}")).status_code == 403

        # 1. View (state.view)
        active_perms.clear()
        active_perms.add("state.view")
        assert (await ac.get("/api/v1/masters/states")).status_code == 200
        assert (await ac.get(f"/api/v1/masters/states/{sid}")).status_code == 200
        assert (await ac.post("/api/v1/masters/states", json={"country_id": str(cid), "name": "X"})).status_code == 403
        assert (await ac.patch(f"/api/v1/masters/states/{sid}", json={"name": "Y"})).status_code == 403
        assert (await ac.post(f"/api/v1/masters/states/{sid}/activate")).status_code == 403
        assert (await ac.delete(f"/api/v1/masters/states/{sid}")).status_code == 403

        # 2. Add New (state.create)
        active_perms.clear()
        active_perms.add("state.create")
        assert (await ac.post("/api/v1/masters/states", json={"country_id": str(cid), "name": "Goa"})).status_code == 201
        assert (await ac.get("/api/v1/masters/states")).status_code == 403

        # 3. Export (state.export)
        active_perms.clear()
        active_perms.add("state.export")
        assert (await ac.get("/api/v1/masters/states/export?format=csv")).status_code == 200

        # 4. Import + Sample (state.import)
        active_perms.clear()
        active_perms.add("state.import")
        imp = await ac.post(
            "/api/v1/masters/states/import",
            files={"file": ("states.csv", b"Country Code,State Name\nIN,Goa\n", "text/csv")},
        )
        assert imp.status_code == 200

        # 5. Bulk Actions (state.bulk_action) allows activate/deactivate, not PATCH/DELETE
        active_perms.clear()
        active_perms.add("state.bulk_action")
        assert (await ac.post(f"/api/v1/masters/states/{sid}/activate")).status_code == 200
        assert (await ac.post(f"/api/v1/masters/states/{sid}/deactivate")).status_code == 200
        assert (await ac.patch(f"/api/v1/masters/states/{sid}/activate")).status_code == 200
        assert (await ac.patch(f"/api/v1/masters/states/{sid}", json={"name": "Y"})).status_code == 403
        assert (await ac.delete(f"/api/v1/masters/states/{sid}")).status_code == 403

        # 6. Edit (state.update) allows get-for-edit, patch, activate/deactivate, not DELETE
        active_perms.clear()
        active_perms.add("state.update")
        assert (await ac.get(f"/api/v1/masters/states/{sid}")).status_code == 200
        assert (await ac.patch(f"/api/v1/masters/states/{sid}", json={"name": "GJ"})).status_code == 200
        assert (await ac.post(f"/api/v1/masters/states/{sid}/deactivate")).status_code == 200
        assert (await ac.delete(f"/api/v1/masters/states/{sid}")).status_code == 403

        # 7. Delete (state.delete) allows DELETE, not PATCH
        active_perms.clear()
        active_perms.add("state.delete")
        assert (await ac.delete(f"/api/v1/masters/states/{sid}")).status_code == 200
        assert (await ac.patch(f"/api/v1/masters/states/{sid}", json={"name": "Y"})).status_code == 403

        # 8. Manage All (state.manage) unlocks all 8 operations
        active_perms.clear()
        active_perms.add("state.manage")
        assert (await ac.get("/api/v1/masters/states")).status_code == 200
        assert (await ac.get(f"/api/v1/masters/states/{sid}")).status_code == 200
        assert (await ac.post("/api/v1/masters/states", json={"country_id": str(cid), "name": "Ker"})).status_code == 201
        assert (await ac.get("/api/v1/masters/states/export?format=csv")).status_code == 200
        assert (
            await ac.post(
                "/api/v1/masters/states/import",
                files={"file": ("states.csv", b"Country Code,State Name\nIN,Goa\n", "text/csv")},
            )
        ).status_code == 200
        assert (await ac.patch(f"/api/v1/masters/states/{sid}", json={"name": "Gujarat"})).status_code == 200
        assert (await ac.post(f"/api/v1/masters/states/{sid}/activate")).status_code == 200
        assert (await ac.delete(f"/api/v1/masters/states/{sid}")).status_code == 200
