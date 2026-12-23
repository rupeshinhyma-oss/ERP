"""Tests for permission-free /lookup endpoints and parent-ID projections across Masters."""

from __future__ import annotations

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
from app.masters.brands.dependencies import get_brand_service
from app.masters.brands.models import Brand
from app.masters.cities.dependencies import get_city_service
from app.masters.cities.models import City
from app.masters.countries.dependencies import get_country_service
from app.masters.countries.models import Country
from app.masters.districts.dependencies import get_district_service
from app.masters.districts.models import District
from app.masters.product_sub_categories.dependencies import get_product_sub_category_service
from app.masters.product_sub_categories.models import ProductSubCategory
from app.masters.states.dependencies import get_state_service
from app.masters.states.models import State
from app.masters.taxes.dependencies import get_tax_service
from app.masters.taxes.models import Tax
from app.masters.uom.dependencies import get_uom_service
from app.masters.uom.models import UnitOfMeasurement

pytestmark = pytest.mark.asyncio


async def test_master_lookups_expose_parent_ids_without_target_view_permission():
    app = create_application()
    app.dependency_overrides[get_current_user] = lambda: CurrentUser(
        id=uuid.uuid4(),
        username="city_viewer",
        permissions={"city.view"},
    )

    cid = uuid.uuid4()
    sid = uuid.uuid4()
    did = uuid.uuid4()
    city_id = uuid.uuid4()
    cat_id = uuid.uuid4()
    sub_id = uuid.uuid4()
    brand_id = uuid.uuid4()
    uom_id = uuid.uuid4()
    tax_id = uuid.uuid4()

    country_svc = AsyncMock()
    country_svc.list_all_cached.return_value = [
        Country(id=cid, name="India", code="IN", status=RecordStatus.ACTIVE)
    ]
    state_svc = AsyncMock()
    state_svc.list_all_cached.return_value = [
        State(id=sid, country_id=cid, name="Rajasthan", code="RJ", status=RecordStatus.ACTIVE)
    ]
    district_svc = AsyncMock()
    district_svc.list_all_cached.return_value = [
        District(id=did, country_id=cid, state_id=sid, name="Tonk District", code="TNK", status=RecordStatus.ACTIVE)
    ]
    city_svc = AsyncMock()
    city_svc.list_all_cached.return_value = [
        City(id=city_id, country_id=cid, state_id=sid, district_id=did, name="Tonk", status=RecordStatus.ACTIVE)
    ]
    sub_svc = AsyncMock()
    sub_svc.list_all_cached.return_value = [
        ProductSubCategory(id=sub_id, category_id=cat_id, code="SC-1", name="Sealers", status=RecordStatus.ACTIVE)
    ]
    brand_svc = AsyncMock()
    brand_svc.list_all_cached.return_value = [
        Brand(id=brand_id, code="BR-1", name="Inhyma", status=RecordStatus.ACTIVE)
    ]
    uom_svc = AsyncMock()
    uom_svc.list_all_cached.return_value = [
        UnitOfMeasurement(id=uom_id, code="NOS", name="Numbers", short_name="Nos", status=RecordStatus.ACTIVE)
    ]
    tax_svc = AsyncMock()
    tax_svc.list_all_cached.return_value = [
        Tax(id=tax_id, hsn_number="84229090", gst_percent=18.0, import_duty_percent=7.5, status=RecordStatus.ACTIVE)
    ]

    app.dependency_overrides[get_country_service] = lambda: country_svc
    app.dependency_overrides[get_state_service] = lambda: state_svc
    app.dependency_overrides[get_district_service] = lambda: district_svc
    async def _noop_db():
        yield AsyncMock()

    app.dependency_overrides[get_db_session] = _noop_db
    app.dependency_overrides[get_audit_service] = lambda: AsyncMock()
    app.dependency_overrides[get_city_service] = lambda: city_svc
    app.dependency_overrides[get_product_sub_category_service] = lambda: sub_svc
    app.dependency_overrides[get_brand_service] = lambda: brand_svc
    app.dependency_overrides[get_uom_service] = lambda: uom_svc
    app.dependency_overrides[get_tax_service] = lambda: tax_svc

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://testserver") as ac:
        r_countries = await ac.get("/api/v1/masters/countries/lookup")
        assert r_countries.status_code == 200
        assert r_countries.json()["data"] == [{"id": str(cid), "name": "India", "phone_code": None}]

        r_states = await ac.get("/api/v1/masters/states/lookup")
        assert r_states.status_code == 200
        assert r_states.json()["data"] == [{"id": str(sid), "country_id": str(cid), "name": "Rajasthan"}]

        r_districts = await ac.get("/api/v1/masters/districts/lookup")
        assert r_districts.status_code == 200
        assert r_districts.json()["data"] == [
            {"id": str(did), "country_id": str(cid), "state_id": str(sid), "name": "Tonk District"}
        ]

        r_cities = await ac.get("/api/v1/masters/cities/lookup")
        assert r_cities.status_code == 200
        assert r_cities.json()["data"] == [
            {
                "id": str(city_id),
                "name": "Tonk",
                "country_id": str(cid),
                "state_id": str(sid),
                "district_id": str(did),
            }
        ]

        r_subs = await ac.get("/api/v1/masters/product-sub-categories/lookup")
        assert r_subs.status_code == 200
        assert r_subs.json()["data"] == [{"id": str(sub_id), "category_id": str(cat_id), "name": "Sealers"}]

        r_brands = await ac.get("/api/v1/masters/brands/lookup")
        assert r_brands.status_code == 200
        assert r_brands.json()["data"] == [{"id": str(brand_id), "name": "Inhyma"}]

        r_uom = await ac.get("/api/v1/masters/uom/lookup")
        assert r_uom.status_code == 200
        assert r_uom.json()["data"] == [{"id": str(uom_id), "name": "Numbers", "short_name": "Nos"}]

        r_taxes = await ac.get("/api/v1/masters/taxes/lookup")
        assert r_taxes.status_code == 200
        assert r_taxes.json()["data"] == [
            {"id": str(tax_id), "hsn_number": "84229090", "gst_percent": 18.0, "import_duty_percent": 7.5}
        ]


SETTINGS_MASTER_PREFIXES = (
    "city",
    "district",
    "state",
    "country",
    "currency",
    "tax",
    "additionalcharge",
    "socialmedia",
    "agenttype",
    "companycategory",
    "companysector",
    "suppliertype",
    "buyertype",
    "warehouse",
    "uom",
    "billingcompany",
    "organizationlist",
    "bank",
    "transport",
    "payment_term",
    "lead_source",
    "adjustment_purpose",
    "call_type",
)


async def test_settings_masters_manage_all_seeded_and_authorized():
    from scripts.seed import BOOTSTRAP_PERMISSIONS

    codes = [row[0] for row in BOOTSTRAP_PERMISSIONS]
    assert len(codes) == len(set(codes)) == 487
    code_set = set(codes)
    for prefix in SETTINGS_MASTER_PREFIXES:
        assert f"{prefix}.manage" in code_set, f"Missing {prefix}.manage in BOOTSTRAP_PERMISSIONS"

    app = create_application()
    active_perms: set[str] = set()
    app.dependency_overrides[get_current_user] = lambda: CurrentUser(
        id=uuid.uuid4(),
        username="master_manager",
        permissions=set(active_perms),
    )

    city_svc = AsyncMock()
    city_svc.list_paginated.return_value = ([], 0)
    city_svc.export_file.return_value = b"name\n"
    district_svc = AsyncMock()
    district_svc.list_paginated.return_value = ([], 0)
    state_svc = AsyncMock()
    state_svc.list_paginated.return_value = ([], 0)

    async def _noop_db():
        yield AsyncMock()

    app.dependency_overrides[get_db_session] = _noop_db
    app.dependency_overrides[get_audit_service] = lambda: AsyncMock()
    app.dependency_overrides[get_city_service] = lambda: city_svc
    app.dependency_overrides[get_district_service] = lambda: district_svc
    app.dependency_overrides[get_state_service] = lambda: state_svc

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://testserver") as ac:
        active_perms.clear()
        active_perms.add("city.manage")
        assert (await ac.get("/api/v1/masters/cities")).status_code == 200
        assert (await ac.get("/api/v1/masters/cities/export?format=csv")).status_code == 200
        assert (await ac.get("/api/v1/masters/districts")).status_code == 403

        active_perms.clear()
        active_perms.add("district.manage")
        assert (await ac.get("/api/v1/masters/districts")).status_code == 200

        active_perms.clear()
        active_perms.add("state.manage")
        assert (await ac.get("/api/v1/masters/states")).status_code == 200
