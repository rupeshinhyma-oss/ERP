"""Focused performance & parity tests for Items D, G, H, and I."""

from __future__ import annotations

import uuid
from datetime import date, datetime, timezone

import openpyxl
import pytest

from app.crm import quotation_pdf
from app.hrms.attendance_export_builder import (
    _build_attendance_matrix_workbook_sync,
    validate_attendance_matrix_workbook,
)


def test_attendance_excel_export_prebaked_styles_and_validation_parity():
    """Verify optimized attendance workbook matches exact structure, colors, borders, and values."""
    date_list = [date(2026, 3, d) for d in range(1, 32)]
    u1 = uuid.uuid4()
    u2 = uuid.uuid4()
    user_rows = [
        {
            "id": u1,
            "emp_code": "EMP-001",
            "emp_name": "Alice Kumar",
            "emp_branch": "Thane",
            "emp_dept": "Engineering",
            "emp_type": "Full-Time",
            "doj_str": "2024-01-10",
        },
        {
            "id": u2,
            "emp_code": "EMP-002",
            "emp_name": "Bob Sharma",
            "emp_branch": "Thane",
            "emp_dept": "Sales",
            "emp_type": "Full-Time",
            "doj_str": "2024-06-15",
        },
    ]
    holiday_rows = [
        {
            "holiday_date": date(2026, 3, 25),
            "name": "Holi",
            "branch_app": "all branches",
            "dept_app": "all departments",
        }
    ]
    emp_att_map = {
        (u1, date(2026, 3, 2)): {
            "working_minutes": 525,
            "punch_in": datetime(2026, 3, 2, 5, 0, tzinfo=timezone.utc),
            "punch_out": datetime(2026, 3, 2, 13, 45, tzinfo=timezone.utc),
            "status": "PRESENT",
            "regularization_status": "NONE",
            "regularization_reason": None,
            "regularization_note": None,
            "late_minutes": 0,
            "early_exit_minutes": 0,
        },
        (u2, date(2026, 3, 2)): {
            "working_minutes": 480,
            "punch_in": datetime(2026, 3, 2, 5, 30, tzinfo=timezone.utc),
            "punch_out": datetime(2026, 3, 2, 13, 30, tzinfo=timezone.utc),
            "status": "LATE",
            "regularization_status": "NONE",
            "regularization_reason": None,
            "regularization_note": None,
            "late_minutes": 15,
            "early_exit_minutes": 0,
        },
    }

    buf = _build_attendance_matrix_workbook_sync(
        date_list=date_list,
        today=date(2026, 3, 26),
        shift_name="Inhyma General Shift",
        shift_minutes=510,
        weekly_off_days={"Sunday"},
        user_rows=user_rows,
        holiday_rows=holiday_rows,
        emp_leave_map={},
        emp_att_map=emp_att_map,
    )

    wb = openpyxl.load_workbook(buf)
    validate_attendance_matrix_workbook(wb, date_list)
    ws = wb["Attendance Matrix"]
    assert ws.max_row == 4
    assert ws.max_column == 17 + 31 * 7

    # Row 3 (u1): summary col 1 bold + summary_col_fill
    assert ws.cell(row=3, column=1).value == "EMP-001"
    assert ws.cell(row=3, column=1).font.bold is True
    assert ws.cell(row=3, column=1).fill.start_color.rgb.endswith("F8FAFC")

    # Day 2 (March 2, col 17 + 1 + 1*7 = 25): u1 PRESENT green badge, u2 LATE yellow badge
    day2_col = 17 + 1 + 1 * 7
    assert ws.cell(row=3, column=day2_col).value == "PRESENT"
    assert ws.cell(row=3, column=day2_col).fill.start_color.rgb.endswith("DCFCE7")
    assert ws.cell(row=4, column=day2_col).value == "LATE"
    assert ws.cell(row=4, column=day2_col).fill.start_color.rgb.endswith("FEF9C3")

    # Day 25 (Holi holiday, col 17 + 1 + 24*7 = 186): purple holiday fill
    day25_col = 17 + 1 + 24 * 7
    assert ws.cell(row=3, column=day25_col).value == "HOLIDAY"
    assert ws.cell(row=3, column=day25_col).fill.start_color.rgb.endswith("EDE9FE")
    assert ws.cell(row=3, column=day25_col + 1).fill.start_color.rgb.endswith("EDE9FE")


def test_quotation_pdf_remote_image_cache_bounded_lru(monkeypatch):
    """Verify _REMOTE_IMAGE_CACHE enforces item and byte ceilings and skips oversized entries."""
    with quotation_pdf._REMOTE_IMAGE_CACHE_LOCK:
        quotation_pdf._REMOTE_IMAGE_CACHE.clear()
        quotation_pdf._REMOTE_IMAGE_CACHE_BYTES = 0

    monkeypatch.setattr(quotation_pdf, "_REMOTE_IMAGE_CACHE_MAX_ITEMS", 3)
    monkeypatch.setattr(quotation_pdf, "_REMOTE_IMAGE_CACHE_MAX_BYTES", 20)
    monkeypatch.setattr(quotation_pdf, "_REMOTE_IMAGE_CACHE_MAX_ENTRY_BYTES", 10)

    # Oversized entry (>10 bytes) is skipped
    quotation_pdf._remote_image_cache_put("https://img/huge", b"x" * 15)
    assert quotation_pdf._remote_image_cache_get("https://img/huge") is None

    # Normal entries cached & LRU order updated on get
    quotation_pdf._remote_image_cache_put("https://img/1", b"a" * 8)
    quotation_pdf._remote_image_cache_put("https://img/2", b"b" * 8)
    assert quotation_pdf._remote_image_cache_get("https://img/1") == b"a" * 8  # promotes img/1

    # Adding 8 more bytes exceeds 20-byte ceiling -> evicts LRU (img/2), keeps img/1 + img/3
    quotation_pdf._remote_image_cache_put("https://img/3", b"c" * 8)
    assert quotation_pdf._remote_image_cache_get("https://img/2") is None
    assert quotation_pdf._remote_image_cache_get("https://img/1") == b"a" * 8
    assert quotation_pdf._remote_image_cache_get("https://img/3") == b"c" * 8
    assert quotation_pdf._REMOTE_IMAGE_CACHE_BYTES <= 20
    assert len(quotation_pdf._REMOTE_IMAGE_CACHE) <= 3

    # Clean up cache state
    with quotation_pdf._REMOTE_IMAGE_CACHE_LOCK:
        quotation_pdf._REMOTE_IMAGE_CACHE.clear()
        quotation_pdf._REMOTE_IMAGE_CACHE_BYTES = 0
