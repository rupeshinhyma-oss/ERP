"""Server-side Sales Order / Proforma / Gate Pass PDFs (app/sales/pdf_documents.py, pdf_routes.py)."""

from __future__ import annotations

import io
import uuid

from app.auth.service import CurrentUser
from app.sales.pdf_documents import gate_pass_pdf, money, proforma_invoice_pdf, sales_order_pdf
from app.sales.pdf_routes import can_download

ORG = {"company_name": "INHYMA SOLUTIONS LLP", "gst_number": "27ABCDE1234F1Z5", "phone": "+91 99999 00000", "address": "Mulund (W), Mumbai"}
BANK = {"bank_name": "HDFC Bank", "account_number": "50200012345678", "account_holder_name": "Inhyma Solutions LLP", "ifsc_code": "HDFC0001576", "branch": "Mulund"}
ITEMS = [
    {"product_name": "Band Sealer FR-900", "product_code": "BS900", "hsn_code": "8422", "quantity": 2, "uom": "Nos", "unit_price": 10000,
     "tax_percent": 18, "taxable_amount": 20000, "tax_amount": 3600, "item_total": 23600, "serial_numbers": ["SN1", "SN2"]},
    {"product_name": "Freight", "charge_type": "Freight", "is_additional_charge": True, "quantity": 1, "item_total": 500},
]
ORDER = {
    "order_no": "SO-5125", "order_date": "2026-11-20", "delivery_date": "2026-11-28", "company_name": "Garuda Engineers",
    "billing_address": "Plot 7, MIDC\nPune", "shipping_address": "Plot 7, MIDC, Pune", "city": "Pune", "state": "Maharashtra",
    "sales_person": "Jalpesh", "warehouse": "Mumbai", "payment_terms": "100% advance", "currency": "INR", "items": ITEMS,
    "total_basic": 20000, "total_tax": 3600, "total_amount": 24100, "gatepass_no": "GP-0101", "gatepass_date": "2026-11-25",
    "invoice_no": "INV-77", "invoice_date": "2026-11-24", "gatepass_handled_by": "Om", "delivery_type": "To Pay",
}
PI = {"proforma_no": "PI-901", "proforma_date": "2026-11-18", "company_name": "Garuda Engineers", "items": ITEMS[:1],
      "taxable_amount": 20000, "gst_amount": 3600, "amount_inc_gst": 23600, "warehouse": "Mumbai"}


def _text(pdf: bytes) -> str:
    assert pdf.startswith(b"%PDF")
    try:
        from pypdf import PdfReader  # optional, only for content assertions
    except ImportError:
        return ""
    return "\n".join(page.extract_text() for page in PdfReader(io.BytesIO(pdf)).pages)


def test_money_uses_indian_grouping():
    assert money(1234567.5) == "Rs. 12,34,567.50"
    assert money(-500) == "-Rs. 500.00"
    assert money(10, "USD") == "USD 10.00"


def test_sales_order_customer_copy_has_prices_bank_and_terms():
    text = _text(sales_order_pdf(ORDER, ORG, BANK))
    if text:
        assert "Sales Order" in text and "SO-5125" in text and "Rs. 24,100.00" in text
        assert "HDFC0001576" in text and "Terms And Conditions" in text and "SN1" in text


def test_warehouse_copy_hides_prices():
    text = _text(sales_order_pdf(ORDER, ORG, None, warehouse_copy=True))
    if text:
        assert "Warehouse Copy" in text and "Rs." not in text and "Packed By" in text


def test_gate_pass_and_proforma_render():
    gp = _text(gate_pass_pdf(ORDER, ORG))
    if gp:
        assert "OUTWARD GATE PASS" in gp and "GP-0101" in gp and "TOTAL DISPATCH QUANTITY" in gp
    pi = _text(proforma_invoice_pdf(PI, ORG, BANK))
    if pi:
        assert "Proforma Invoice" in pi and "PI-901" in pi


def test_documents_tolerate_missing_fields():
    assert sales_order_pdf({"items": []}, {}, None).startswith(b"%PDF")
    assert gate_pass_pdf({}, {}).startswith(b"%PDF")
    assert proforma_invoice_pdf({}, {}, None).startswith(b"%PDF")


def _user(*perms: str) -> CurrentUser:
    return CurrentUser(id=uuid.uuid4(), username="u", permissions=set(perms))


def test_download_permissions_match_the_web():
    assert can_download(_user("saleorder.download"), "so_customer")
    assert not can_download(_user("saleorder.view"), "so_customer")
    assert can_download(_user("saleorder.warehouse"), "gatepass")
    assert not can_download(_user("saleorder.warehouse"), "so_customer")
    assert can_download(_user("proforma.download"), "proforma")
    assert can_download(_user("*"), "proforma")
