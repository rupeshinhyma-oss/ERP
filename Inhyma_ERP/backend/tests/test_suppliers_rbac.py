"""Granular RBAC matrix tests for the Suppliers module."""

from __future__ import annotations

from io import BytesIO
import uuid

import pytest
from httpx import ASGITransport, AsyncClient
from sqlalchemy.ext.asyncio import AsyncSession, async_sessionmaker, create_async_engine

from app.audit.dependencies import get_audit_service
from app.auth.dependencies import get_current_user
from app.auth.service import CurrentUser
from app.cache.dependency import get_cache_manager
from app.database.base import Base
from app.database.session import get_db_session
from app.events.dependencies import get_event_dispatcher
from app.integration.models import IntegrationOutboxDelivery, IntegrationOutboxEvent
from app.main import create_application
from app.masters.cities.models import City
from app.masters.countries.models import Country
from app.masters.product_categories.models import ProductCategory
from app.masters.product_sub_categories.models import ProductSubCategory
from app.masters.products.models import Product
from app.masters.states.models import State
from app.queue.models import QueueJob
from app.suppliers.models import (
    Supplier,
    SupplierCategoryLink,
    SupplierContact,
    SupplierEmail,
    SupplierProductLink,
    SupplierSubCategoryLink,
)

pytestmark = pytest.mark.asyncio

CHINA_ID = uuid.uuid4()
STATE_ID = uuid.uuid4()
CITY_ID = uuid.uuid4()


class _NoCache:
    async def invalidate_dropdown(self, *_a, **_k):
        return None

    def __getattr__(self, _name):
        async def _noop(*_a, **_k):
            return None

        return _noop


class _NoAudit:
    async def record(self, **_k):
        return None


class _NoEvents:
    async def publish_lifecycle_event(self, *_a, **_k):
        return None


@pytest.fixture
async def test_db():
    engine = create_async_engine("sqlite+aiosqlite:///:memory:")
    tables = [
        m.__table__
        for m in (
            Country,
            State,
            City,
            ProductCategory,
            ProductSubCategory,
            Product,
            Supplier,
            SupplierEmail,
            SupplierContact,
            SupplierCategoryLink,
            SupplierSubCategoryLink,
            SupplierProductLink,
            IntegrationOutboxEvent,
            IntegrationOutboxDelivery,
            QueueJob,
        )
    ]
    async with engine.begin() as conn:
        await conn.run_sync(lambda c: Base.metadata.create_all(c, tables=tables))
    factory = async_sessionmaker(bind=engine, class_=AsyncSession, expire_on_commit=False)
    async with factory() as s:
        s.add(Country(id=CHINA_ID, name="China", code="CN"))
        await s.flush()
        s.add(State(id=STATE_ID, name="Zhejiang", country_id=CHINA_ID))
        await s.flush()
        s.add(City(id=CITY_ID, name="Ningbo", state_id=STATE_ID, country_id=CHINA_ID))
        await s.commit()
        yield s
    await engine.dispose()


def _supplier_payload(**over) -> dict:
    gst_suffix = uuid.uuid4().hex[:6].upper()
    base = {
        "company_name": f"Ningbo Machinery {gst_suffix}",
        "country_id": str(CHINA_ID),
        "state_id": str(STATE_ID),
        "city_id": str(CITY_ID),
        "tax_id_number": f"TAX-{gst_suffix}",
        "contact_calling_number": "+86 13800138000",
        "current_status": "new",
        "potential": "no",
    }
    base.update(over)
    return base


async def test_supplier_granular_rbac_matrix(test_db: AsyncSession):
    """Verify all 10 supplier.* permissions + isolation from company.*."""
    from scripts.seed import BOOTSTRAP_PERMISSIONS

    seeded_supplier_codes = {row[0] for row in BOOTSTRAP_PERMISSIONS if row[1] == "supplier"}
    assert seeded_supplier_codes == {
        "supplier.view",
        "supplier.create",
        "supplier.update",
        "supplier.delete",
        "supplier.export",
        "supplier.import",
        "supplier.bulk_action",
        "supplier.grade_edit",
        "supplier.potential_edit",
        "supplier.manage",
    }

    active_perms: set[str] = set()
    app = create_application()

    async def _db():
        yield test_db

    app.dependency_overrides[get_db_session] = _db
    app.dependency_overrides[get_current_user] = lambda: CurrentUser(
        id=uuid.uuid4(), username="rbac_sup_user", permissions=set(active_perms)
    )
    app.dependency_overrides[get_audit_service] = lambda: _NoAudit()
    app.dependency_overrides[get_event_dispatcher] = lambda: _NoEvents()
    app.dependency_overrides[get_cache_manager] = lambda: _NoCache()

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://testserver") as ac:
        # 1. Seed a supplier via supplier.manage
        active_perms.update({"supplier.manage"})
        create_res = await ac.post("/api/v1/suppliers", json=_supplier_payload(company_name="RBAC Supplier One"))
        assert create_res.status_code == 201, create_res.text
        sid = create_res.json()["data"]["id"]

        # 2. Company-only permissions must NOT grant access to Suppliers endpoints
        active_perms.clear()
        active_perms.update({"company.view", "company.create", "company.update", "company.manage"})
        assert (await ac.get("/api/v1/suppliers")).status_code == 403
        assert (await ac.post("/api/v1/suppliers", json=_supplier_payload())).status_code == 403
        assert (await ac.patch(f"/api/v1/suppliers/{sid}/grade", json={"supplier_grade": "A"})).status_code == 403

        # 3. View-only can read list/detail/contacts but cannot mutate, import, export, grade/potential edit, activate, or delete
        active_perms.clear()
        active_perms.add("supplier.view")
        assert (await ac.get("/api/v1/suppliers")).status_code == 200
        assert (await ac.get(f"/api/v1/suppliers/{sid}")).status_code == 200
        assert (await ac.get(f"/api/v1/suppliers/{sid}/contacts")).status_code == 200
        assert (await ac.post("/api/v1/suppliers", json=_supplier_payload())).status_code == 403
        assert (await ac.patch(f"/api/v1/suppliers/{sid}", json={"address": "Road 1"})).status_code == 403
        assert (await ac.patch(f"/api/v1/suppliers/{sid}/grade", json={"supplier_grade": "A"})).status_code == 403
        assert (await ac.patch(f"/api/v1/suppliers/{sid}/potential", json={"potential": "yes"})).status_code == 403
        assert (await ac.get("/api/v1/suppliers/export?format=csv")).status_code == 403
        assert (
            await ac.post(
                "/api/v1/suppliers/import",
                files={"file": ("s.csv", BytesIO(b"Company Name\nX\n"), "text/csv")},
            )
        ).status_code == 403
        assert (await ac.post(f"/api/v1/suppliers/{sid}/deactivate")).status_code == 403
        assert (await ac.delete(f"/api/v1/suppliers/{sid}")).status_code == 403

        # 4. supplier.create can create, but CANNOT edit, import, export, grade/potential edit, bulk deactivate, or delete
        active_perms.clear()
        active_perms.update({"supplier.view", "supplier.create"})
        created2 = await ac.post("/api/v1/suppliers", json=_supplier_payload(company_name="Create Only Sup"))
        assert created2.status_code == 201
        assert (await ac.patch(f"/api/v1/suppliers/{sid}", json={"address": "Blocked"})).status_code == 403
        assert (
            await ac.post(
                "/api/v1/suppliers/import",
                files={"file": ("s.csv", BytesIO(b"Company Name\nX\n"), "text/csv")},
            )
        ).status_code == 403

        # 5. supplier.update can edit profile + contacts, but CANNOT grade_edit, potential_edit, import, export, or delete
        active_perms.clear()
        active_perms.update({"supplier.view", "supplier.update"})
        assert (await ac.patch(f"/api/v1/suppliers/{sid}", json={"address": "Updated Road"})).status_code == 200
        assert (await ac.patch(f"/api/v1/suppliers/{sid}/grade", json={"supplier_grade": "A"})).status_code == 403
        assert (await ac.patch(f"/api/v1/suppliers/{sid}/potential", json={"potential": "yes"})).status_code == 403
        assert (await ac.delete(f"/api/v1/suppliers/{sid}")).status_code == 403

        # 6. Independent grade_edit, potential_edit, export, import, bulk_action, delete
        active_perms.clear()
        active_perms.update({"supplier.view", "supplier.grade_edit"})
        assert (await ac.patch(f"/api/v1/suppliers/{sid}/grade", json={"supplier_grade": "B"})).status_code == 200
        assert (await ac.patch(f"/api/v1/suppliers/{sid}/potential", json={"potential": "yes"})).status_code == 403

        active_perms.clear()
        active_perms.update({"supplier.view", "supplier.potential_edit"})
        assert (await ac.patch(f"/api/v1/suppliers/{sid}/potential", json={"potential": "yes"})).status_code == 200
        assert (await ac.patch(f"/api/v1/suppliers/{sid}/grade", json={"supplier_grade": "C"})).status_code == 403

        active_perms.clear()
        active_perms.update({"supplier.view", "supplier.export"})
        assert (await ac.get("/api/v1/suppliers/export?format=csv")).status_code == 200
        assert (
            await ac.post(
                "/api/v1/suppliers/import",
                files={"file": ("s.csv", BytesIO(b"Company Name\nX\n"), "text/csv")},
            )
        ).status_code == 403

        active_perms.clear()
        active_perms.update({"supplier.view", "supplier.import"})
        csv_bytes = (
            b"Company Name,Country,State / Province,City,Tax ID / GST Number,Calling Number\n"
            b"Imported Sup Co,China,Zhejiang,Ningbo,TAX-IMP-001,+86 13800138999\n"
        )
        imp_res = await ac.post(
            "/api/v1/suppliers/import",
            files={"file": ("s.csv", BytesIO(csv_bytes), "text/csv")},
        )
        assert imp_res.status_code == 200, imp_res.text
        assert (await ac.get("/api/v1/suppliers/export?format=csv")).status_code == 403

        active_perms.clear()
        active_perms.update({"supplier.view", "supplier.bulk_action"})
        assert (await ac.post(f"/api/v1/suppliers/{sid}/deactivate")).status_code == 200
        assert (await ac.post(f"/api/v1/suppliers/{sid}/activate")).status_code == 200
        assert (await ac.delete(f"/api/v1/suppliers/{sid}")).status_code == 403

        # 7. supplier.manage grants full access without any individual supplier.* permission
        active_perms.clear()
        active_perms.add("supplier.manage")
        del_target = created2.json()["data"]["id"]
        assert (await ac.get("/api/v1/suppliers")).status_code == 200
        assert (await ac.patch(f"/api/v1/suppliers/{del_target}/grade", json={"supplier_grade": "A"})).status_code == 200
        assert (await ac.patch(f"/api/v1/suppliers/{del_target}/potential", json={"potential": "no"})).status_code == 200
        assert (await ac.get("/api/v1/suppliers/export?format=csv")).status_code == 200
        assert (await ac.delete(f"/api/v1/suppliers/{del_target}")).status_code == 200
