"""
Server-side PDF documents for Sale Orders, Proforma Invoices and Gate Passes.

Until now these PDFs were drawn in the browser (frontend/src/lib/salesOrderPdf.ts, proformaInvoicePdf.ts,
gatePassPdf.ts).  Generating them here gives the web app and the mobile app the SAME document from the same data.
The sections, labels and wording follow the web documents; amounts print as "Rs." because the standard PDF fonts
have no rupee glyph.

Pure functions: they take plain dicts (the same dicts the JSON endpoints return) and return PDF bytes, so they are
easy to test and never touch the database.
"""

from __future__ import annotations

import io
from datetime import date, datetime
from typing import Any
from xml.sax.saxutils import escape

from reportlab.lib import colors
from reportlab.lib.enums import TA_CENTER, TA_RIGHT
from reportlab.lib.pagesizes import A4
from reportlab.lib.styles import ParagraphStyle, getSampleStyleSheet
from reportlab.lib.units import mm
from reportlab.platypus import KeepTogether, Paragraph, SimpleDocTemplate, Spacer, Table, TableStyle

PRIMARY = colors.HexColor("#0061F2")
GRID = colors.HexColor("#CBD5E1")
HEAD_BG = colors.HexColor("#EEF4FF")
MUTED = colors.HexColor("#475569")

_styles = getSampleStyleSheet()
S_BASE = ParagraphStyle("base", parent=_styles["Normal"], fontName="Helvetica", fontSize=8.5, leading=11)
S_SMALL = ParagraphStyle("small", parent=S_BASE, fontSize=7.5, leading=9.5, textColor=MUTED)
S_BOLD = ParagraphStyle("bold", parent=S_BASE, fontName="Helvetica-Bold")
S_HEAD = ParagraphStyle("head", parent=S_BASE, fontName="Helvetica-Bold", textColor=colors.white, fontSize=8)
S_TITLE = ParagraphStyle("title", parent=S_BASE, fontName="Helvetica-Bold", fontSize=15, leading=18, alignment=TA_CENTER, textColor=PRIMARY)
S_ORG = ParagraphStyle("org", parent=S_BASE, fontName="Helvetica-Bold", fontSize=13, leading=16)
S_RIGHT = ParagraphStyle("right", parent=S_BASE, alignment=TA_RIGHT)
S_RIGHT_BOLD = ParagraphStyle("rightb", parent=S_BOLD, alignment=TA_RIGHT)


# --------------------------------------------------------------------------- helpers
def _t(value: Any, fallback: str = "-") -> str:
    if value is None:
        return fallback
    text = str(value).strip()
    return text if text and text.lower() != "none" else fallback


def _p(text: Any, style: ParagraphStyle = S_BASE) -> Paragraph:
    return Paragraph(escape(_t(text, "")).replace("\n", "<br/>"), style)


def _num(value: Any) -> float:
    try:
        return float(value or 0)
    except (TypeError, ValueError):
        return 0.0


def money(value: Any, currency: str | None = None) -> str:
    """Indian grouping (12,34,567.89) with Rs. prefix; other currencies keep their code."""
    n = _num(value)
    neg = n < 0
    whole, frac = f"{abs(n):.2f}".split(".")
    if len(whole) > 3:
        head, tail = whole[:-3], whole[-3:]
        groups = []
        while len(head) > 2:
            groups.insert(0, head[-2:])
            head = head[:-2]
        if head:
            groups.insert(0, head)
        whole = ",".join(groups + [tail])
    cur = (currency or "INR").upper()
    prefix = "Rs. " if cur == "INR" else f"{cur} "
    return f"{'-' if neg else ''}{prefix}{whole}.{frac}"


def qty(value: Any) -> str:
    n = _num(value)
    return str(int(n)) if n == int(n) else f"{n:.2f}"


def dmy(value: Any) -> str:
    if value in (None, ""):
        return "-"
    if isinstance(value, (datetime, date)):
        return value.strftime("%d-%m-%Y")
    text = str(value)
    for fmt in ("%Y-%m-%d", "%Y-%m-%dT%H:%M:%S", "%d-%m-%Y"):
        try:
            return datetime.strptime(text[: len(datetime.now().strftime(fmt))], fmt).strftime("%d-%m-%Y")
        except ValueError:
            continue
    return text[:10]


def _grid(data: list[list[Any]], widths: list[float], header: bool = True, align_right_from: int | None = None) -> Table:
    table = Table(data, colWidths=widths, repeatRows=1 if header else 0)
    style = [
        ("GRID", (0, 0), (-1, -1), 0.5, GRID),
        ("VALIGN", (0, 0), (-1, -1), "TOP"),
        ("TOPPADDING", (0, 0), (-1, -1), 3),
        ("BOTTOMPADDING", (0, 0), (-1, -1), 3),
    ]
    if header:
        style.append(("BACKGROUND", (0, 0), (-1, 0), PRIMARY))
    if align_right_from is not None:
        style.append(("ALIGN", (align_right_from, 0), (-1, -1), "RIGHT"))
    table.setStyle(TableStyle(style))
    return table


def _org_header(org: dict, title: str, width: float) -> list:
    lines = [org.get("address"), " | ".join(x for x in [f"GST No: {org['gst_number']}" if org.get("gst_number") else None, f"Phone: {org['phone']}" if org.get("phone") else None, org.get("email")] if x)]
    left = [_p(org.get("company_name") or "INHYMA SOLUTIONS LLP", S_ORG)]
    if org.get("legal_name") and org.get("legal_name") != org.get("company_name"):
        left.append(_p(org["legal_name"], S_SMALL))
    left += [_p(line, S_SMALL) for line in lines if line]
    head = Table([[left]], colWidths=[width])
    head.setStyle(TableStyle([("LINEBELOW", (0, 0), (-1, -1), 1.2, PRIMARY), ("BOTTOMPADDING", (0, 0), (-1, -1), 6)]))
    return [head, Spacer(1, 4 * mm), _p(title, S_TITLE), Spacer(1, 3 * mm)]


def _kv_block(pairs: list[tuple[str, Any]]) -> list[Paragraph]:
    return [Paragraph(f"<b>{escape(k)}</b> {escape(_t(v))}", S_BASE) for k, v in pairs if _t(v, "") != ""]


def _two_col(left: list, right: list, width: float) -> Table:
    t = Table([[left, right]], colWidths=[width / 2, width / 2])
    t.setStyle(TableStyle([("BOX", (0, 0), (-1, -1), 0.5, GRID), ("INNERGRID", (0, 0), (-1, -1), 0.5, GRID), ("VALIGN", (0, 0), (-1, -1), "TOP")]))
    return t


def _bank_block(bank: dict | None) -> list:
    if not bank:
        return []
    return [
        _p("Bank Details", S_BOLD),
        *_kv_block([
            ("Name :", bank.get("account_holder_name")),
            ("Bank Name :", bank.get("bank_name")),
            ("A/c No. :", bank.get("account_number")),
            ("Branch & IFSC Code :", " & ".join(x for x in [bank.get("branch"), bank.get("ifsc_code")] if x)),
        ]),
    ]


def _build(story: list) -> bytes:
    buf = io.BytesIO()
    doc = SimpleDocTemplate(buf, pagesize=A4, leftMargin=12 * mm, rightMargin=12 * mm, topMargin=12 * mm, bottomMargin=14 * mm)

    def _footer(canvas, _doc):
        canvas.saveState()
        canvas.setFont("Helvetica", 7)
        canvas.setFillColor(MUTED)
        canvas.drawString(12 * mm, 8 * mm, "This is a computer-generated document.")
        canvas.drawRightString(A4[0] - 12 * mm, 8 * mm, f"Page {canvas.getPageNumber()}")
        canvas.restoreState()

    doc.build(story, onFirstPage=_footer, onLaterPages=_footer)
    return buf.getvalue()


CONTENT_WIDTH = A4[0] - 24 * mm


def _items_table(items: list[dict], currency: str | None, hide_pricing: bool) -> tuple[Table, float, float, float]:
    """Goods table; returns (table, taxable, tax, total)."""
    if hide_pricing:
        rows = [[_p(h, S_HEAD) for h in ["Sr.", "Item(s) / Description", "HSN Code", "Qty", "UOM"]]]
        widths = [10 * mm, CONTENT_WIDTH - 70 * mm, 25 * mm, 18 * mm, 17 * mm]
    else:
        rows = [[_p(h, S_HEAD) for h in ["Sr.", "Item(s)", "HSN", "Qty", "Price", "Tax", "Total"]]]
        widths = [10 * mm, CONTENT_WIDTH - 118 * mm, 20 * mm, 16 * mm, 26 * mm, 16 * mm, 30 * mm]
    taxable = tax = total = 0.0
    for i, it in enumerate(items, 1):
        q = _num(it.get("quantity"))
        price = _num(it.get("unit_price") if it.get("unit_price") is not None else it.get("rate") or it.get("unit_rate"))
        rate = _num(it.get("tax_percent") if it.get("tax_percent") is not None else it.get("gst_rate") or it.get("gst_percent"))
        line_taxable = _num(it.get("taxable_amount")) or q * price
        line_tax = _num(it.get("tax_amount") or it.get("gst_amount")) or line_taxable * rate / 100
        line_total = _num(it.get("item_total") or it.get("total") or it.get("amount")) or line_taxable + line_tax
        taxable, tax, total = taxable + line_taxable, tax + line_tax, total + line_total
        name = _t(it.get("product_name") or it.get("charge_type"))
        desc = [name]
        if it.get("product_code"):
            desc.append(f"Code: {it['product_code']}")
        serials = it.get("serial_numbers")
        if serials:
            desc.append("S/N: " + ", ".join(str(s) for s in serials))
        hsn = it.get("hsn_code") or it.get("hsn")
        if hide_pricing:
            rows.append([_p(i), _p("\n".join(desc)), _p(hsn), _p(qty(q), S_RIGHT), _p(it.get("uom") or "Nos")])
        else:
            rows.append([_p(i), _p("\n".join(desc)), _p(hsn), _p(f"{qty(q)} {it.get('uom') or ''}".strip(), S_RIGHT), _p(money(price, currency), S_RIGHT), _p(f"{qty(rate)}%", S_RIGHT), _p(money(line_total, currency), S_RIGHT)])
    return _grid(rows, widths), taxable, tax, total


def _totals(rows: list[tuple[str, str]], bold_last: bool = True) -> Table:
    data = [[_p(k, S_RIGHT_BOLD if bold_last and n == len(rows) - 1 else S_RIGHT), _p(v, S_RIGHT_BOLD if bold_last and n == len(rows) - 1 else S_RIGHT)] for n, (k, v) in enumerate(rows)]
    t = Table(data, colWidths=[CONTENT_WIDTH - 45 * mm, 45 * mm])
    t.setStyle(TableStyle([("LINEABOVE", (0, -1), (-1, -1), 0.8, PRIMARY), ("TOPPADDING", (0, 0), (-1, -1), 2), ("BOTTOMPADDING", (0, 0), (-1, -1), 2)]))
    return t


def _signatures(labels: list[str]) -> Table:
    t = Table([[_p(l, S_SMALL) for l in labels]], colWidths=[CONTENT_WIDTH / len(labels)] * len(labels), rowHeights=[22 * mm])
    t.setStyle(TableStyle([("BOX", (0, 0), (-1, -1), 0.5, GRID), ("INNERGRID", (0, 0), (-1, -1), 0.5, GRID), ("VALIGN", (0, 0), (-1, -1), "BOTTOM")]))
    return t


# --------------------------------------------------------------------------- documents
def sales_order_pdf(order: dict, org: dict, bank: dict | None = None, *, warehouse_copy: bool = False) -> bytes:
    """Sales Order (customer copy) or Warehouse copy (no prices), like salesOrderPdf.ts."""
    cur = order.get("currency")
    all_items = order.get("items") or []
    goods = [i for i in all_items if not i.get("is_additional_charge")]
    charges = [i for i in all_items if i.get("is_additional_charge")]
    title = "Warehouse Copy - Sales Order" if warehouse_copy else "Sales Order"
    story = _org_header(org, title, CONTENT_WIDTH)
    story.append(_two_col(
        [_p("Details", S_BOLD), *_kv_block([
            ("Sale No:", order.get("order_no")), ("Date:", dmy(order.get("order_date"))),
            ("Exp. Dispatch Date:", dmy(order.get("delivery_date"))), ("PI No:", order.get("proforma_no")),
            ("Sales Person:", order.get("sales_person")), ("Warehouse:", order.get("warehouse")),
            ("Payment Terms:", order.get("payment_terms")),
        ])],
        [_p("Bill To", S_BOLD), _p(order.get("company_name") or order.get("buyer_name"), S_BOLD), _p(order.get("billing_address")),
         _p(", ".join(x for x in [order.get("city"), order.get("state")] if x)),
         Spacer(1, 2 * mm), _p("Delivery", S_BOLD), _p(order.get("shipping_address")),
         *_kv_block([("Transport Name:", order.get("transport_destination")), ("Delivery Type:", order.get("delivery_type")),
                     ("Delivery Charge:", None if warehouse_copy or order.get("delivery_charge") is None else money(order.get("delivery_charge"), cur))])],
        CONTENT_WIDTH,
    ))
    story.append(Spacer(1, 3 * mm))
    table, taxable, tax, total = _items_table(goods, cur, warehouse_copy)
    story.append(table)
    if warehouse_copy:
        story.append(Spacer(1, 2 * mm))
        story.append(_totals([("Total Quantity", qty(sum(_num(i.get("quantity")) for i in goods)))]))
        story.append(Spacer(1, 3 * mm))
        story += [_p("Dispatch Remarks", S_BOLD), _p(order.get("booking_remarks") or "-"),
                  *_kv_block([("Gatepass Ref:", order.get("gatepass_no"))]), Spacer(1, 2 * mm),
                  _p("1. All items must be physically verified against packing list before dispatch.", S_SMALL),
                  _p("2. Ensure serial number tags, accessories, and user manuals are packed with each machine.", S_SMALL),
                  _p("3. Transporter driver must verify package condition and sign before departure.", S_SMALL),
                  Spacer(1, 4 * mm), _signatures(["Packed By", "Driver / Transporter Signature", "Consignee / Customer Delivery Acknowledgment"])]
        return _build(story)

    charge_total = sum(_num(c.get("item_total") or c.get("total") or c.get("amount")) for c in charges)
    discount = _num(order.get("discount"))
    grand = _num(order.get("total_amount")) or (total + charge_total - discount)
    rows = [("Subtotal", money(order.get("total_basic") or taxable, cur)), ("Tax", money(order.get("total_tax") or tax, cur))]
    rows += [(_t(c.get("charge_type") or c.get("product_name"), "Charge"), money(c.get("item_total") or c.get("total") or c.get("amount"), cur)) for c in charges]
    if discount:
        rows.append(("Discount", money(-discount, cur)))
    rows.append(("Total", money(grand, cur)))
    story += [Spacer(1, 2 * mm), _totals(rows), Spacer(1, 4 * mm)]
    terms = order.get("terms_and_conditions") or (
        f"1. Transport Charges: {_t(order.get('delivery_type'), 'To Pay')}.\n2. Payment Terms: {_t(order.get('payment_terms'), '100% Before Dispatch')}.\n3. Order once confirmed, cannot be cancelled."
    )
    story.append(KeepTogether([_two_col([_p("Terms And Conditions", S_BOLD), _p(terms, S_SMALL)], _bank_block(bank) or [_p("")], CONTENT_WIDTH),
                               Spacer(1, 4 * mm), _signatures(["Approved by", "Received by"])]))
    return _build(story)


def proforma_invoice_pdf(pi: dict, org: dict, bank: dict | None = None) -> bytes:
    """Proforma Invoice, like proformaInvoicePdf.ts."""
    story = _org_header(org, "Proforma Invoice", CONTENT_WIDTH)
    story.append(_two_col(
        [_p("Details", S_BOLD), *_kv_block([
            ("PI No:", pi.get("proforma_no")), ("Date:", dmy(pi.get("proforma_date"))),
            ("Exp. Dispatch Date:", dmy(pi.get("expected_delivery_date"))), ("Sales Person:", pi.get("sales_person")),
            ("Warehouse:", pi.get("warehouse")), ("Payment Terms:", pi.get("payment_terms")),
        ])],
        [_p("Bill To", S_BOLD), _p(pi.get("company_name"), S_BOLD), _p(pi.get("billing_address")),
         _p(", ".join(x for x in [pi.get("city"), pi.get("state")] if x)), Spacer(1, 2 * mm),
         _p("Delivery", S_BOLD), _p(pi.get("shipping_address")),
         *_kv_block([("Transport Name:", " -> ".join(x for x in [pi.get("transport_name"), pi.get("transport_destination")] if x)),
                     ("Delivery Type:", pi.get("delivery_type"))])],
        CONTENT_WIDTH,
    ))
    story.append(Spacer(1, 3 * mm))
    table, taxable, tax, total = _items_table(pi.get("items") or [], None, False)
    story.append(table)
    rows = [("Subtotal", money(pi.get("taxable_amount") or taxable)), ("Tax", money(pi.get("gst_amount") or tax))]
    if _num(pi.get("delivery_charge")):
        rows.append(("Delivery", money(pi.get("delivery_charge"))))
    if _num(pi.get("discount")):
        rows.append(("Discount", money(-_num(pi.get("discount")))))
    rows.append(("Total", money(pi.get("amount_inc_gst") or total)))
    story += [Spacer(1, 2 * mm), _totals(rows), Spacer(1, 4 * mm)]
    terms = pi.get("terms_and_conditions") or "1. Transport Charges: To Pay.\n2. Payment Terms: 100% Before Dispatch.\n3. Order once confirmed, cannot be cancelled."
    story.append(KeepTogether([_two_col([_p("Terms And Conditions", S_BOLD), _p(terms, S_SMALL)], _bank_block(bank) or [_p("")], CONTENT_WIDTH),
                               Spacer(1, 4 * mm), _signatures(["Approved by", "Received by"])]))
    return _build(story)


def gate_pass_pdf(order: dict, org: dict) -> bytes:
    """Outward Gate Pass / Dispatch Permit, like gatePassPdf.ts (no prices)."""
    story = _org_header(org, "OUTWARD GATE PASS / DISPATCH PERMIT", CONTENT_WIDTH)
    story.append(_two_col(
        _kv_block([("Gatepass No :", order.get("gatepass_no")), ("Gatepass Date :", dmy(order.get("gatepass_date"))),
                   ("Sales Order No :", order.get("order_no")), ("SO Date :", dmy(order.get("order_date"))),
                   ("Sales Person :", order.get("sales_person"))]),
        _kv_block([("Tax Invoice No :", order.get("invoice_no")), ("Invoice Date :", dmy(order.get("invoice_date"))),
                   ("Warehouse :", order.get("warehouse")), ("Handled By :", order.get("gatepass_handled_by")),
                   ("Status :", "AUTHORIZED FOR OUTWARD")]),
        CONTENT_WIDTH,
    ))
    story.append(Spacer(1, 3 * mm))
    story.append(_two_col(
        [_p("Party / Consignee Details :", S_BOLD), _p(_t(order.get("company_name") or order.get("buyer_name")).upper(), S_BOLD), _p(order.get("billing_address"))],
        [_p("Shipping & Delivery Address :", S_BOLD), _p(order.get("shipping_address") or order.get("billing_address"))],
        CONTENT_WIDTH,
    ))
    story.append(Spacer(1, 3 * mm))
    transport = [[_p(h, S_HEAD) for h in ["TRANSPORT NAME", "DESTINATION", "DELIVERY TYPE", "DELIVERY CHARGES"]],
                 [_p(order.get("transport_name") or order.get("transport_destination")), _p(order.get("transport_destination") or order.get("city")),
                  _p(order.get("delivery_type")), _p("-" if order.get("delivery_charge") is None else money(order.get("delivery_charge")))]]
    story.append(_grid(transport, [CONTENT_WIDTH / 4] * 4))
    story.append(Spacer(1, 3 * mm))
    goods = [i for i in (order.get("items") or []) if not i.get("is_additional_charge")]
    rows = [[_p(h, S_HEAD) for h in ["#", "Description of Goods", "HSN Code", "Quantity", "UOM", "Remarks"]]]
    for n, it in enumerate(goods, 1):
        desc = _t(it.get("product_name"))
        if it.get("serial_numbers"):
            desc += "\nS/N: " + ", ".join(str(s) for s in it["serial_numbers"])
        rows.append([_p(n), _p(desc), _p(it.get("hsn_code")), _p(qty(it.get("quantity")), S_RIGHT), _p(it.get("uom") or "Nos"), _p(it.get("remarks") or "")])
    rows.append(["", _p("TOTAL DISPATCH QUANTITY", S_BOLD), "", _p(qty(sum(_num(i.get("quantity")) for i in goods)), S_RIGHT_BOLD), "", ""])
    story.append(_grid(rows, [10 * mm, CONTENT_WIDTH - 108 * mm, 24 * mm, 20 * mm, 16 * mm, 38 * mm]))
    story += [
        Spacer(1, 4 * mm),
        _p("Important Security & Gate Pass Instructions :", S_BOLD),
        _p("1. Security personnel must inspect physical goods, serial number barcodes, and box count against this Gate Pass.", S_SMALL),
        _p("2. Transporter driver must verify package integrity before departure and sign acknowledging custody.", S_SMALL),
        _p("3. This Gate Pass is valid only for the designated transport and destination specified above.", S_SMALL),
        Spacer(1, 5 * mm),
        _signatures(["Store / Warehouse\nSign: __________________", "Security\nAuthorized Sign: _______", "Driver Name: ___________\nVehicle No: ____________\nSign & Mob: ____________"]),
    ]
    return _build(story)
