# Inhyma ERP — RBAC Final Delivery Inventory (Filesystem-Verified)

**Audit Timestamp:** 2026-12-02 17:46 IST  
**Verification Method:** Direct Python filesystem scan (`Path.stat()`, `PIL` verification record, `zipfile.testzip()`, `python-docx`, and full-text regex inspection). Zero assumptions taken from prior summaries.

---

## 1. Exact Resolution of the "9 vs. 11" File Count Discrepancy

**Neither `9` nor `11` is the complete top-level RBAC/DBA deliverable count.**  
Direct filesystem inspection establishes the exact counts:

| Scope Bucket | Exact Count | Breakdown |
|---|---:|---|
| **Repo Root RBAC / DBA Files** | **8** | `RBAC_FINAL_REPORT.md`, `RBAC_FINAL_REPORT.html`, `RBAC_FINAL_REPORT.docx`, `RBAC_FINAL_CLOSURE_REPORT.md`, `DBA_RBAC_HANDOFF.md`, `DBA_RBAC_CUTOVER_PACKAGE.md`, `DBA_RBAC_PREFLIGHT_READONLY.sql`, `DBA_RBAC_CUTOVER_PROPOSED_NOT_EXECUTED.sql` |
| **`RBAC_FINAL_EVIDENCE/` Index Files** | **2** | `RBAC_FINAL_EVIDENCE/EVIDENCE_INDEX.md`, `RBAC_FINAL_EVIDENCE/EVIDENCE_INDEX.json` |
| **Windows Desktop Word Copies** | **2** | `C:\Users\om\OneDrive\Desktop\Inhyma_ERP_RBAC_Complete_Combined_Report.docx`, `C:\Users\om\OneDrive\Desktop\Inhyma_ERP_RBAC_Final_Report.docx` |
| **TOTAL Top-Level RBAC / DBA Deliverable Files (Pre-Audit)** | **12** | **6 Markdown/HTML + 3 Word `.docx` + 2 SQL + 1 JSON** *(+3 new audit files produced by this audit = 15 after this audit)* |
| **Verified Final Screenshots (`RBAC_FINAL_EVIDENCE/**/*.png`)** | **37** | All 37 verified valid `1440×900` PNGs (`4,092,850` bytes total; `0` corrupt, `0` missing) |
| **Preserved Audit Baseline Screenshots (`RBAC_AUDIT_EVIDENCE/**/*.png`)** | **176** | All 176 preserved before-remediation PNGs (`16,103,971` bytes total; `0` corrupt) |
| **Permanent PG18 Closure Test Suite** | **1** | `Inhyma_ERP/backend/tests/test_rbac_closure_gaps_pg18.py` (5 test functions covering 7 gaps) |

### Why the Earlier "9 vs. 11" Discrepancy Occurred
1. **"9 report files reconciled"** referred strictly to the **9 human-readable report documents** checked by the consistency script (`6` Markdown/HTML files + `3` Word `.docx` files), **excluding** the `2` `.sql` scripts and `1` `.json` raw-run index (`9 + 2 + 1 = 12`).
2. **"11 deliverables"** counted those `9` narrative/Word files plus the `2` `.sql` scripts (`9 + 2 = 11`), **omitting** `RBAC_FINAL_EVIDENCE/EVIDENCE_INDEX.json` (`11 + 1 = 12`).
3. **Important byte-identity observation on the 3 `.docx` files:** All 3 `.docx` files (`RBAC_FINAL_REPORT.docx`, Desktop `Inhyma_ERP_RBAC_Complete_Combined_Report.docx`, and Desktop `Inhyma_ERP_RBAC_Final_Report.docx`) are **identical 4,411,232-byte copies** (synced intentionally so no older stale `22/24` Word file remains on disk).

---

## 2. Complete Filesystem Inventory Table (All 12 Pre-Audit Top-Level Files + Evidence & Test Assets)

| # | Location | File Name & Extension | Size (Bytes) | Last Modified (Local IST) | File Type | Actually Inspected? | Metrics & Status Wording Consistent? |
|---:|---|---|---:|---|---|---|---|
| 1 | Repo Root | [`RBAC_FINAL_REPORT.md`](file:///c:/Users/om/Downloads/ERP%20(2)%20(1)/ERP/RBAC_FINAL_REPORT.md) | 54,078 | 2026-12-02 17:39:30 | Markdown Report | **YES** (full text + regex) | **PASS** — 10/10 authoritative metrics match; 0 stale claims |
| 2 | Repo Root | [`RBAC_FINAL_REPORT.html`](file:///c:/Users/om/Downloads/ERP%20(2)%20(1)/ERP/RBAC_FINAL_REPORT.html) | 53,453 | 2026-12-02 17:39:30 | HTML Report | **YES** (full text + regex) | **PASS** — 10/10 authoritative metrics match; 0 stale claims |
| 3 | Repo Root | [`RBAC_FINAL_REPORT.docx`](file:///c:/Users/om/Downloads/ERP%20(2)%20(1)/ERP/RBAC_FINAL_REPORT.docx) | 4,411,232 | 2026-12-02 17:39:31 | Word Report (`.docx`, 42 PNGs) | **YES** (`python-docx` + `zipfile`) | **PASS** — 10/10 metrics match; 0 stale claims; valid zip |
| 4 | Repo Root | [`RBAC_FINAL_CLOSURE_REPORT.md`](file:///c:/Users/om/Downloads/ERP%20(2)%20(1)/ERP/RBAC_FINAL_CLOSURE_REPORT.md) | 27,309 | 2026-12-02 17:39:56 | Markdown Closure Report | **YES** (full text + regex) | **PASS** — 10/10 authoritative metrics match; 0 stale claims |
| 5 | Repo Root | [`DBA_RBAC_HANDOFF.md`](file:///c:/Users/om/Downloads/ERP%20(2)%20(1)/ERP/DBA_RBAC_HANDOFF.md) | 18,342 | 2026-12-02 17:37:10 *(updated in this audit)* | Markdown DBA Runbook | **YES** (line-by-line) | **FAIL -> CORRECTED IN AUDIT** — `3A` expected count was `1` vs. actual snapshot `3` (`cargo_overview.export`, `financial_planning.cleared.view`, `task.organization_view`), and lacked pre-execution warning for SQL `INSERT`/rollback defects found in Task 3 |
| 6 | Repo Root | [`DBA_RBAC_CUTOVER_PACKAGE.md`](file:///c:/Users/om/Downloads/ERP%20(2)%20(1)/ERP/DBA_RBAC_CUTOVER_PACKAGE.md) | 18,078 | 2026-12-02 17:39:56 | Markdown DBA Package | **YES** (line-by-line) | **PARTIAL FAIL** — Core status/blocker wording matches (`23/24`, `LOCAL VERIFIED`, `RBAC-BUG-022 BLOCKED — DBA migration lineage reconciliation`), **but** Section 3A & Section 7 under-report `super_admin` deprecated role grants as `1` instead of `3` (live snapshot holds `cargo_overview.export`, `financial_planning.cleared.view`, `task.organization_view`) |
| 7 | Repo Root | [`DBA_RBAC_PREFLIGHT_READONLY.sql`](file:///c:/Users/om/Downloads/ERP%20(2)%20(1)/ERP/DBA_RBAC_PREFLIGHT_READONLY.sql) | 12,732 | 2026-12-02 17:02:09 | SQL Preflight Script (16 queries) | **YES** (line-by-line + AST/keyword strip) | **PASS (Read-Only) / MINOR DRIFT** — 16/16 strictly `SELECT`/`WITH` statements (0 mutating keywords); minor internal drift: Query `3A` checks 18 deprecated codes while `3B`/`4A` check only 8 |
| 8 | Repo Root | [`DBA_RBAC_CUTOVER_PROPOSED_NOT_EXECUTED.sql`](file:///c:/Users/om/Downloads/ERP%20(2)%20(1)/ERP/DBA_RBAC_CUTOVER_PROPOSED_NOT_EXECUTED.sql) | 13,484 | 2026-12-02 17:02:12 | Proposed Cutover SQL (`NOT EXECUTED`) | **YES** (line-by-line vs ORM & migrations) | **FAIL (Technical SQL Defects)** — Clearly marked `NOT EXECUTED` with `ROLLBACK;` default, **but** contains critical schema bugs in Steps `2B`, `4A`, `4B` (`role_permissions` missing non-null `id`/`granted_at`; `user_permissions` references nonexistent `created_at`/`updated_at` & omits `granted_at` + active-user filter), temp vs. permanent rollback table mismatch, 18-vs-7 verify list drift, and `GATE 0` `LIMIT 1` split-head risk |
| 9 | `RBAC_FINAL_EVIDENCE/` | [`EVIDENCE_INDEX.md`](file:///c:/Users/om/Downloads/ERP%20(2)%20(1)/ERP/RBAC_FINAL_EVIDENCE/EVIDENCE_INDEX.md) | 27,455 | 2026-12-02 17:39:30 | Markdown Evidence Index | **YES** (full text + regex) | **PASS** — 10/10 authoritative metrics match; covers all 35 main scenarios + 5 closure tests (7 gaps) + 37 PNG links |
| 10 | `RBAC_FINAL_EVIDENCE/` | [`EVIDENCE_INDEX.json`](file:///c:/Users/om/Downloads/ERP%20(2)%20(1)/ERP/RBAC_FINAL_EVIDENCE/EVIDENCE_INDEX.json) | 34,577 | 2026-12-02 17:39:30 | Machine JSON (35-Scenario PG18 Raw Output) | **YES** (`json.loads` inspection) | **SCOPE-LIMITED PASS** — Consistent raw capture of the 35/35 PASS main PG18 run (`2026-12-02 16:32:14`, `z9z6f7a8b9c0`, `459` perms, `0` dups); does **not** include the later 5 closure tests (`test_rbac_closure_gaps_pg18.py`) or bug-level metadata (those live in `EVIDENCE_INDEX.md`) |
| 11 | Desktop | [`Inhyma_ERP_RBAC_Complete_Combined_Report.docx`](file:///C:/Users/om/OneDrive/Desktop/Inhyma_ERP_RBAC_Complete_Combined_Report.docx) | 4,411,232 | 2026-12-02 17:39:31 | Combined Word Report (`.docx`, 42 PNGs) | **YES** (`python-docx` + `zipfile`) | **PASS (Metrics) / NOTE** — 10/10 report metrics match & 0 stale claims; embeds pre-audit `DBA_RBAC_HANDOFF.md` & `DBA_RBAC_CUTOVER_PROPOSED_NOT_EXECUTED.sql` verbatim (see `AUDIT-FIND-002`–`007` in `RBAC_FINAL_DELIVERY_AUDIT.md`) |
| 12 | Desktop | [`Inhyma_ERP_RBAC_Final_Report.docx`](file:///C:/Users/om/OneDrive/Desktop/Inhyma_ERP_RBAC_Final_Report.docx) | 4,411,232 | 2026-12-02 17:39:31 | Synced Word Report (`.docx`, 42 PNGs) | **YES** (`python-docx` + `zipfile`) | **PASS (Metrics) / NOTE** — Byte-identical to #3 and #11 (reconciled from stale `22/24` copy); same DBA SQL caveat applies |
| — | `RBAC_FINAL_EVIDENCE/` | 37 Final Verification Screenshots (`*.png`) | 4,092,850 | 2026-12-02 16:28–16:32 | PNG Evidence Images (`1440×900`) | **YES** (`PIL.Image.verify()`) | **PASS** — 37/37 exist, non-empty, valid PNGs; 0 missing references |
| — | `RBAC_AUDIT_EVIDENCE/` | 176 Audit Baseline Screenshots (`*.png`) | 16,103,971 | 2026-12-02 (audit phase) | PNG Baseline Images | **YES** (`PIL.Image.verify()`) | **PASS** — 176/176 preserved untouched; 0 corrupt |
| — | `Inhyma_ERP/backend/tests/` | [`test_rbac_closure_gaps_pg18.py`](file:///c:/Users/om/Downloads/ERP%20(2)%20(1)/ERP/Inhyma_ERP/backend/tests/test_rbac_closure_gaps_pg18.py) | — | 2026-12-02 17:15 | Pytest PG18 Integration Suite | **YES** (executed 5/5 PASS in 51.37s) | **PASS** — Verified locally on isolated PG18 (`5/5` tests covering all `7` gaps) |

---

## 3. New Audit Deliverables Created by This Independent Audit

1. [`RBAC_FINAL_DELIVERY_AUDIT.md`](file:///c:/Users/om/Downloads/ERP%20(2)%20(1)/ERP/RBAC_FINAL_DELIVERY_AUDIT.md) — Independent audit findings register (`AUDIT-FIND-001`–`AUDIT-FIND-007`), Task 1–3 matrices, and PASS/FAIL/BLOCKED/NOT VERIFIED management summary.
2. [`RBAC_FINAL_DELIVERY_INVENTORY.md`](file:///c:/Users/om/Downloads/ERP%20(2)%20(1)/ERP/RBAC_FINAL_DELIVERY_INVENTORY.md) — This filesystem-verified inventory resolving the 9-vs-11-vs-12 count discrepancy.
3. [`RBAC_PRODUCTION_RISK_ASSESSMENT.md`](file:///c:/Users/om/Downloads/ERP%20(2)%20(1)/ERP/RBAC_PRODUCTION_RISK_ASSESSMENT.md) — Separate evidence-grounded risk assessment for `RBAC-BUG-022`.
4. [`DBA_RBAC_HANDOFF.md`](file:///c:/Users/om/Downloads/ERP%20(2)%20(1)/ERP/DBA_RBAC_HANDOFF.md) — Targeted documentation correction fixing the `3A` expected count (`1 -> 3`) and adding the mandatory Pre-Execution SQL Defect Notice (`AUDIT-FIND-002`–`007`) so no DBA runs the proposed cutover SQL before its column/rollback bugs are fixed.
