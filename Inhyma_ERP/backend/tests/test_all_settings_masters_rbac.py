"""Comprehensive 8-permission RBAC & lookup parity tests across all 23 SETTINGS — MASTERS modules."""

from __future__ import annotations

import ast
from datetime import datetime, timezone
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import AsyncMock
import uuid

import pytest
from httpx import ASGITransport, AsyncClient

from app.audit.dependencies import get_audit_service
from app.auth.dependencies import get_current_user
from app.auth.service import CurrentUser
from app.core.constants import RecordStatus
from app.database.session import get_db_session
from app.main import create_application
from app.masters.additional_charges.dependencies import get_additional_charge_service
from app.masters.adjustment_purposes.dependencies import get_adjustment_purpose_service
from app.masters.banks.dependencies import get_bank_service
from app.masters.billing_companies.dependencies import get_billing_company_service
from app.masters.buyer_types.dependencies import get_buyer_type_service
from app.masters.countries.dependencies import get_country_service
from app.masters.currencies.dependencies import get_currency_service
from app.masters.districts.dependencies import get_district_service
from app.masters.lead_sources.dependencies import get_lead_source_service
from app.masters.payment_terms.dependencies import get_payment_term_service
from app.masters.supplier_types.dependencies import get_supplier_type_service
from app.masters.taxes.dependencies import get_tax_service
from app.masters.transports.dependencies import get_transport_service
from app.masters.uom.dependencies import get_uom_service
from scripts.seed import BOOTSTRAP_PERMISSIONS

SETTINGS_MASTERS = {
    "additional_charges": "additionalcharge",
    "adjustment_purposes": "adjustment_purpose",
    "agent_types": "agenttype",
    "banks": "bank",
    "billing_companies": "billingcompany",
    "buyer_types": "buyertype",
    "call_types": "call_type",
    "cities": "city",
    "company_categories": "companycategory",
    "company_list": "organizationlist",
    "company_sectors": "companysector",
    "countries": "country",
    "currencies": "currency",
    "districts": "district",
    "lead_sources": "lead_source",
    "payment_terms": "payment_term",
    "social_media": "socialmedia",
    "states": "state",
    "supplier_types": "suppliertype",
    "taxes": "tax",
    "transports": "transport",
    "uom": "uom",
    "warehouses": "warehouse",
}

EXPECTED_ACTIONS = {"view", "create", "update", "delete", "export", "import", "bulk_action", "manage"}


def test_all_23_settings_masters_have_8_permissions_in_seed_and_consistent_router_guards():
    by_mod: dict[str, set[str]] = {}
    for code, mod, *_ in BOOTSTRAP_PERMISSIONS:
        by_mod.setdefault(mod, set()).add(code)

    masters_root = Path(__file__).resolve().parents[1] / "app" / "masters"

    for folder, pfx in SETTINGS_MASTERS.items():
        expected_codes = {f"{pfx}.{act}" for act in EXPECTED_ACTIONS}
        assert by_mod.get(pfx) == expected_codes, f"Seed permissions mismatch for {pfx}"

        tree = ast.parse((masters_root / folder / "routes.py").read_text(encoding="utf-8"))
        seen_lookup = False
        for node in tree.body:
            if not isinstance(node, ast.AsyncFunctionDef):
                continue
            routes = [ast.unparse(d) for d in node.decorator_list if "router." in ast.unparse(d)]
            if not routes:
                continue
            rstr = " | ".join(routes)
            deps = [
                ast.unparse(a)
                for a in node.args.defaults + node.args.kw_defaults
                if a and ("require_" in ast.unparse(a) or "get_current_user" in ast.unparse(a))
            ]
            dstr = " ".join(deps)

            if "/lookup" in rstr:
                seen_lookup = True
                assert "get_current_user" in dstr, f"{folder}.{node.name}: /lookup must use get_current_user"
            elif "/export" in rstr:
                assert f"{pfx}.export" in dstr and f"{pfx}.manage" in dstr
            elif "/import" in rstr:
                assert f"{pfx}.import" in dstr and f"{pfx}.manage" in dstr
            elif "bulk_status" == node.name or "/bulk-status" in rstr:
                assert f"{pfx}.bulk_action" in dstr and f"{pfx}.manage" in dstr
            elif "/bulk-delete" in rstr:
                assert f"{pfx}.delete" in dstr and f"{pfx}.manage" in dstr
            elif "/bulk" in rstr:
                assert f"{pfx}.bulk_action" in dstr and f"{pfx}.manage" in dstr
            elif "/activate" in rstr or "/deactivate" in rstr:
                for req in (f"{pfx}.update", f"{pfx}.bulk_action", f"{pfx}.manage"):
                    assert req in dstr, f"{folder}.{node.name} missing {req}"
            elif "router.post(" in rstr:
                assert f"{pfx}.create" in dstr and f"{pfx}.manage" in dstr
            elif "router.patch(" in rstr or "router.put(" in rstr:
                assert f"{pfx}.update" in dstr and f"{pfx}.manage" in dstr
            elif "router.delete(" in rstr:
                assert f"{pfx}.delete" in dstr and f"{pfx}.manage" in dstr
            elif "router.get(" in rstr:
                if "/dropdown" in rstr:
                    assert "get_current_user" in dstr
                elif "{" in rstr:
                    for req in (f"{pfx}.view", f"{pfx}.update", f"{pfx}.manage"):
                        assert req in dstr, f"{folder}.{node.name} missing {req}"
                else:
                    assert f"{pfx}.view" in dstr and f"{pfx}.manage" in dstr

        assert seen_lookup, f"{folder} missing /lookup route"


@pytest.mark.asyncio
async def test_settings_masters_fixes_live_route_enforcement():
    app = create_application()
    active_perms: set[str] = set()
    now = datetime.now(timezone.utc)
    uid = uuid.uuid4()

    item_ns = SimpleNamespace(
        id=uid,
        name="Test Item",
        code="TI-1",
        phone_code="+91",
        symbol="$",
        hsn_number="9988",
        gst_percent=18.0,
        rate=18.0,
        short_name="NOS",
        decimal_places=2,
        description=None,
        bank_name="HDFC",
        account_number="1234",
        account_holder_name="Holder",
        ifsc_code="HDFC0001",
        branch="Main",
        gst_number="27AAA",
        mobile="9999999999",
        status=RecordStatus.ACTIVE,
        created_at=now,
        updated_at=now,
        version=1,
    )

    def _mock_svc():
        svc = AsyncMock()
        svc.list_all_cached.return_value = [item_ns]
        svc.get_by_id_or_raise.return_value = item_ns
        svc.activate.return_value = item_ns
        svc.deactivate.return_value = item_ns
        svc.delete.return_value = None
        svc.import_file.return_value = SimpleNamespace(
            created=1,
            failed=0,
            as_dict=lambda: {
                "total_rows": 1,
                "created": 1,
                "updated": 0,
                "skipped": 0,
                "failed": 0,
                "errors": [],
                "duplicates": [],
            },
        )
        return svc

    async def _noop_db():
        yield AsyncMock()

    app.dependency_overrides[get_db_session] = _noop_db
    app.dependency_overrides[get_audit_service] = lambda: AsyncMock()
    app.dependency_overrides[get_current_user] = lambda: CurrentUser(
        id=uuid.uuid4(),
        username="masters_tester",
        permissions=set(active_perms),
    )
    for dep in (
        get_additional_charge_service,
        get_adjustment_purpose_service,
        get_bank_service,
        get_billing_company_service,
        get_buyer_type_service,
        get_country_service,
        get_currency_service,
        get_district_service,
        get_lead_source_service,
        get_payment_term_service,
        get_supplier_type_service,
        get_tax_service,
        get_transport_service,
        get_uom_service,
    ):
        app.dependency_overrides[dep] = _mock_svc

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://testserver") as ac:
        # 1. All Settings Master /lookup endpoints work with zero master permissions (only authenticated)
        active_perms.clear()
        for path in (
            "/api/v1/masters/countries/lookup",
            "/api/v1/masters/currencies/lookup",
            "/api/v1/masters/buyer-types/lookup",
            "/api/v1/masters/supplier-types/lookup",
            "/api/v1/masters/banks/lookup",
            "/api/v1/masters/billing-companies/lookup",
            "/api/v1/masters/adjustment-purposes/lookup",
            "/api/v1/masters/lead-sources/lookup",
            "/api/v1/masters/payment-terms/lookup",
            "/api/v1/masters/transports/lookup",
        ):
            r = await ac.get(path)
            assert r.status_code == 200, f"Expected 200 for {path}, got {r.status_code}"

        # Country lookup carries phone_code for Companies/Suppliers contact forms
        c_rows = (await ac.get("/api/v1/masters/countries/lookup")).json()["data"]
        assert c_rows[0]["phone_code"] == "+91"

        # 2. Districts import requires district.import (NOT district.create)
        active_perms.clear()
        active_perms.add("district.create")
        r_imp_deny = await ac.post(
            "/api/v1/masters/districts/import",
            files={"file": ("districts.csv", b"Country Code,State Name,District Name\nIN,GJ,Surat\n", "text/csv")},
        )
        assert r_imp_deny.status_code == 403

        active_perms.clear()
        active_perms.add("district.import")
        r_imp_ok = await ac.post(
            "/api/v1/masters/districts/import",
            files={"file": ("districts.csv", b"Country Code,State Name,District Name\nIN,GJ,Surat\n", "text/csv")},
        )
        assert r_imp_ok.status_code == 200

        # 3. GET /{id} blocked without view/update/manage on previously unguarded endpoints
        active_perms.clear()
        active_perms.add("product.view")
        for path in (
            f"/api/v1/masters/countries/{uid}",
            f"/api/v1/masters/currencies/{uid}",
            f"/api/v1/masters/taxes/{uid}",
            f"/api/v1/masters/uom/{uid}",
            f"/api/v1/masters/buyer-types/{uid}",
            f"/api/v1/masters/supplier-types/{uid}",
        ):
            assert (await ac.get(path)).status_code == 403

        # 4. Bulk Actions works on activate/deactivate, while bulk delete strictly requires delete/manage
        active_perms.clear()
        active_perms.update({"additionalcharge.bulk_action", "bank.bulk_action", "currency.bulk_action"})
        assert (await ac.post(f"/api/v1/masters/additional-charges/{uid}/activate")).status_code == 200
        assert (await ac.post(f"/api/v1/masters/banks/{uid}/deactivate")).status_code == 200
        assert (await ac.post(f"/api/v1/masters/currencies/{uid}/activate")).status_code == 200
        assert (await ac.post("/api/v1/masters/additional-charges/bulk-delete", json={"ids": [str(uid)]})).status_code == 403
        assert (await ac.post("/api/v1/masters/banks/bulk-action", json={"ids": [str(uid)], "action": "delete"})).status_code == 403

        active_perms.add("additionalcharge.delete")
        assert (await ac.post("/api/v1/masters/additional-charges/bulk-delete", json={"ids": [str(uid)]})).status_code == 200
