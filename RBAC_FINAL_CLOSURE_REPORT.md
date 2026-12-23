# Inhyma ERP — Final RBAC Remediation & DBA Release Closure Report

**Date:** 2026-12-02 18:08 IST  
**Application Code Status:** **FROZEN — LOCAL VERIFIED (`23/24` RBAC bugs fixed locally)**  
**Database / Git Execution Boundary:** **Zero database connections or queries, zero SQL executions (including `SELECT`), zero migrations/stamps/upgrades/downgrades, zero staging/production writes, zero Git commits/pushes/deployments.**

---

## Final Release Decision

> ### **FINAL RELEASE DECISION: `C. BLOCKED — EXTERNAL DBA ACTION REQUIRED`**
> *(Selected strictly from: `A. READY FOR STAGING` | `B. READY FOR PRODUCTION` | `C. BLOCKED — EXTERNAL DBA ACTION REQUIRED`)*

| Release Authorization Gate | Status | Basis |
|---|---|---|
| **Local Application Verification** | **PASS (FINISHED)** | `23/24` RBAC bugs fixed (`RBAC-BUG-024` FIXED), `35/35` main PG18 scenarios PASS, `5/5` additional closure tests (7 gaps) PASS, `98/98` backend tests PASS, `24/24` frontend tests PASS, `0` TS errors, `37/37` final screenshots verified. |
| **Static DBA Cutover Package Readiness** | **PASS (STATIC ONLY — `NOT EXECUTED`)** | `AUDIT-FIND-002`–`007` statically closed (`8/8` static checks PASS; `18/18` strictly `SELECT` preflight queries; verified `INSERT` columns, 31-code deprecated set, permanent backup tables, `GATE 0A–0F`, `ROLLBACK;` default). Live execution remains **NOT VERIFIED**. |
| **Staging Authorized?** | **NO — BLOCKED** | Blocked by **`RBAC-BUG-022`** (unknown Alembic revision `c2c3d4e5f6a7` absent from all 289 workspace migration files and all 32 Git branches). |
| **Production Authorized?** | **NO — NOT VERIFIED / NOT READY** | Requires `RBAC-BUG-022` resolution, 3 signed approvals, approved staging cutover, and full staging security/regression PASS first. |

---

## Executive Closure Summary (What Is Finished, Verified, Blocked & Owned Next)

- **What Is Fully Finished:** All application-side RBAC security remediations (`23/24` bugs, including all 6 Critical, all 10 High, 5 of 6 Medium, and both Low bugs — `RBAC-BUG-024` FIXED), location-based HRMS access enforcement (`hrms_locations.allowed_hrms_modules` + `PUT /hrms/expenses/{id}` tampering guard), permanent PostgreSQL 18 closure tests, and static correction of the DBA cutover SQL & handoff package (`AUDIT-FIND-002`–`007`).
- **What Is Technically Verified (Local / Static Only):**
  - `35/35` main PostgreSQL 18.6 E2E UI + API scenarios (`RBAC-SC-001`–`035`, `37/37` verified `1440×900` PNGs) — **PASS**.
  - `5/5` additional PostgreSQL 18.6 closure tests covering all `7` required gaps (`test_rbac_closure_gaps_pg18.py`) — **PASS**.
  - `98/98` backend security & RBAC pytest tests (12 files) — **PASS**.
  - `24/24` frontend RBAC/Tasks/Reporting Vitest tests (7 files) + `npx tsc --noEmit` (`0` errors) — **PASS**.
  - `8/8` independent static SQL & handoff re-audit checks (`DBA_RBAC_PREFLIGHT_READONLY.sql` 18/18 `SELECT`-only; `DBA_RBAC_CUTOVER_PROPOSED_NOT_EXECUTED.sql` schema/constraint/backup/gate checks) — **PASS (Static Only; Live Execution NOT VERIFIED)**.
- **Separate Pre-Existing Non-RBAC Issue (Preserved Separately):** `tests/test_migrations_match_models.py` — `test_single_migration_head` **PASS** (`z9z6f7a8b9c0`); `test_empty_database_builds_from_migrations_and_matches_models` **FAIL** solely on pre-existing unrelated column **`organizations.logo_data`** (`0` missing tables; `0` missing RBAC, HRMS, CRM, Enterprise Tasks, or Feed columns).
- **What Remains Blocked:** **1 item — `RBAC-BUG-022` (`BLOCKED — DBA migration lineage reconciliation`)** due to unknown Alembic revision `c2c3d4e5f6a7` on live/staging DB and unverified staging/production database state.
- **Owner of Next Action:** **DBA Lead** jointly with **Engineering / Release Lead** (and **Product Owner / HR Lead** for `rupesh.inhyma` role sign-off & location rules).
- **Exact Evidence Needed to Unblock:** The 7-item Phase 2 DBA Evidence Package defined in [`DBA_RBAC_HANDOFF.md`](file:///c:/Users/om/Downloads/ERP%20(2)%20(1)/ERP/DBA_RBAC_HANDOFF.md) Section 1B (read-only output of all 18 queries in `DBA_RBAC_PREFLIGHT_READONLY.sql`, source & DDL of `c2c3d4e5f6a7`, SHA-256 migration file check, `pg_dump --schema-only` diff against local `z9y3c4d5e6f7`/`z9z4d5e6f7a8`, `\d+` constraints/triggers/RLS check, and verified target deployment identity).

---

## Phase 1 Forensics — Unknown Alembic Revision `c2c3d4e5f6a7`

Static repository and Git-history investigation established the following verified answers to all 6 forensic questions (zero guesswork, zero fabricated revisions):

| Forensic Question | Verified Static Finding |
|---|---|
| **1. Did `c2c3d4e5f6a7` exist in another branch or workspace repository?** | **NO (`0` matches).** Exhaustively scanned all **289** Alembic files (`Inhyma_ERP`: 194, `Yinglima_ERP`: 81, `ERP_Main`: 14), all **32** Git branches (`main`, `origin/main`, 30 `backup-*`), tags, `stash@{0}`, and `git log --all -S c2c3d4e5f6a7`. |
| **2. Was it deleted, renamed, squashed, or generated externally?** | **Authored/applied externally.** `git log --all --diff-filter=DR --summary -- "*/alembic/versions/*.py"` confirmed it was **never deleted or renamed** in local Git history. Its hand-numbered hex pattern (`*c3d4e5f6a7`) matches Inhyma's developer convention (`b2c3d4e5f6a7`, `q2c3d4e5f6a7`), indicating an unmerged external branch, external Render/CI deployment, or manual `alembic_version` edit outside this clone. |
| **3. Which revision preceded it and which followed it?** | **UNKNOWN from repository evidence.** Must be supplied by the external repository/developer/deployment log that applied `c2c3d4e5f6a7` (DBA Evidence Request Item #2). |
| **4. Does live schema contain changes associated with it?** | **PARTIALLY OBSERVED; FULL DIFF UNKNOWN.** Prior read-only snapshot (`live_rbac_discovery.json`, `2026-12-02 13:11:40 IST`) confirms permissions through `z9y3c4d5e6f7` exist and `report.view` is absent; prior read-only test confirmed `feed_media` (`z9z5e6f7a8b9`) is missing; `task_assignment_history` (`z9z4d5e6f7a8`) and any custom `c2c3d4e5f6a7` DDL remain **UNVERIFIED** until DBA runs Preflight + `pg_dump --schema-only` diff. |
| **5. Is local head `z9z6f7a8b9c0` compatible with target DB?** | **BLOCKED / NOT VERIFIED.** `z9z6f7a8b9c0` is idempotent locally, but Alembic cannot chain from `c2c3d4e5f6a7`, and `z9z6f7a8b9c0` depends on `z9z5e6f7a8b9` (`feed_media`) -> `z9z4d5e6f7a8` (`task_assignment_history`). Compatibility cannot be declared until lineage & schema diff are proven. |
| **6. Which ERP deployment lineage does the DB belong to?** | **Inhyma ERP Supabase project `kkqxkgdrmvnnvptpjpmi`.** Non-secret `.env` comparison confirmed 3 strictly separate Supabase projects: `Inhyma_ERP` = `kkqxkgdrmvnnvptpjpmi`, `Yinglima_ERP` = `mpvzjzunkiqchhhvxrza`, `ERP_Main` = `dwdqigpvkciolblcddcf`. Preflight `1F_TARGET_DEPLOYMENT_IDENTITY` still mandates explicit DBA confirmation before staging work. |

> [!CAUTION]
> **CRITICAL DEPLOYMENT HAZARD DISCOVERED IN PHASE 1 (`server.py` + `scripts/reconcile_alembic_version.py`):**  
> `Inhyma_ERP/backend/server.py:213–214` automatically runs `scripts/reconcile_alembic_version.py` (Runbook RB-03) on startup before `alembic upgrade heads`. When an unknown revision (`c2c3d4e5f6a7`) is found, `reconcile_alembic_version.py:105–119` **unconditionally overwrites `alembic_version` directly to `primary_head` (`z9z6f7a8b9c0`) WITHOUT executing `z9z4d5e6f7a8`, `z9z5e6f7a8b9`, or `z9z6f7a8b9c0`**!  
> **Operational Mandate (Application Code Frozen):** Do **NOT** deploy or launch `server.py` without `--skip-migrate` against staging or production while `c2c3d4e5f6a7` is in `alembic_version`. Reconcile lineage manually under DBA control first.

---

## Final 24/24 RBAC Bug Closure Matrix (`RBAC-BUG-001` – `RBAC-BUG-024`)

*(Local verification only for the 23 `FIXED` bugs; `RBAC-BUG-022` remains `BLOCKED` until DBA migration lineage reconciliation and staging verification pass.)*

| Bug ID | Severity | Module | Final Status | Verification Evidence (Local PG18 / Static) |
|---|---|---|---|---|
| **RBAC-BUG-001** | CRITICAL | Enterprise Tasks | **FIXED — LOCAL VERIFIED** | Employee baseline `task.view/create/assign/escalate` without delete/manage (`RBAC-SC-018`, `035`, Gap 1–3) |
| **RBAC-BUG-002** | CRITICAL | Enterprise Tasks | **FIXED — LOCAL VERIFIED** | Cross-department Dept Manager view + Direct Manager view + self-manager bug removed (`RBAC-SC-020`, `021`) |
| **RBAC-BUG-003** | CRITICAL | HRMS Site Visit & GPS | **FIXED — LOCAL VERIFIED** | Site Visit & Live GPS removed from self-service; gated behind `hrms.site_visits` + location (`RBAC-SC-012`, `013`) |
| **RBAC-BUG-004** | CRITICAL | CRM Leads & Quotations | **FIXED — LOCAL VERIFIED** | `crm.leads.view` strictly read-only; writes gated by `crm.leads.create/update/manage/import` (`RBAC-SC-017`) |
| **RBAC-BUG-005** | CRITICAL | RBAC / Privilege Escalation | **FIXED — LOCAL VERIFIED** | Legacy `admin` retired; 10/10 escalation vectors & inactive/expired role links blocked (`RBAC-SC-025`, `026`) |
| **RBAC-BUG-006** | CRITICAL | HRMS Assets | **FIXED — LOCAL VERIFIED** | Assets removed from self-service; 9 write routes locked; read-only `hrms.assets.own_view` (`RBAC-SC-022`) |
| **RBAC-BUG-007** | HIGH | HRMS Payroll | **FIXED — LOCAL VERIFIED** | `POST /hrms/payroll/preview` locked; strict configurator vs. approver separation (`RBAC-SC-010`, `011`, `032`) |
| **RBAC-BUG-008** | HIGH | HRMS Setup | **FIXED — LOCAL VERIFIED** | `hrms.view` removed from Setup; explicit `hrms.setup` & `hrms.location_assignments.manage` enforced (`RBAC-SC-023`, `024`, `034`) |
| **RBAC-BUG-009** | HIGH | Employee Permissions UI | **FIXED — LOCAL VERIFIED** | `feed.*` restored in Employee Permissions; `Grant All` limited to active visible codes (`RBAC-SC-033`) |
| **RBAC-BUG-010** | HIGH | RBAC Permission Catalog | **FIXED — LOCAL VERIFIED** | 31-code `DEPRECATED_PERMISSION_CODES` synced 1:1 backend/frontend; 0 retired leaks (`RBAC-SC-033`) |
| **RBAC-BUG-011** | HIGH | Explicit DENY Display | **FIXED — LOCAL VERIFIED** | `user_denies` separated from `effective_permissions`; `DIRECT DENIED` badge & counter fixed (`RBAC-SC-007`, `033`) |
| **RBAC-BUG-012** | HIGH | CRM Pipelines UI | **FIXED — LOCAL VERIFIED** | `/crm/pipelines` allowed for `crm.pipelines.view` in read-only mode (`RBAC-SC-017`, `017b`) |
| **RBAC-BUG-013** | HIGH | HRMS Approval Engine | **FIXED — LOCAL VERIFIED** | Explicit `DENY hrms.approve` & read-only checked before manager approval returns (`RBAC-SC-007`) |
| **RBAC-BUG-014** | HIGH | HRMS Role Scoping | **FIXED — LOCAL VERIFIED** | Substring `'manager'` auto-escalation removed (`RBAC-SC-031`) |
| **RBAC-BUG-015** | HIGH | Enterprise Tasks Bulk Delete | **FIXED — LOCAL VERIFIED** | `POST /tasks/bulk-action` (`DELETE`) & `DELETE /tasks/{id}` require `task.delete`/`task.manage` (`RBAC-SC-019`, Gap 3) |
| **RBAC-BUG-016** | HIGH | CRM Sales Manager Scope | **FIXED — LOCAL VERIFIED** | Standalone `Sales Manager` views Sales team leads without redundant `Sales` role or admin rights (`RBAC-SC-016`) |
| **RBAC-BUG-017** | MEDIUM | Permission Labels | **FIXED — LOCAL VERIFIED** | Plain-English unique CRM/HRMS labels with 0 duplicate keys (`RBAC-SC-033`) |
| **RBAC-BUG-018** | MEDIUM | Ghost Permission Codes | **FIXED — LOCAL VERIFIED** | 17 undeclared frontend ghost permission codes replaced with canonical codes (`RBAC-SC-030`, `032`, `033`) |
| **RBAC-BUG-019** | MEDIUM | Default `user` Role | **FIXED — LOCAL VERIFIED** | `user.view` & `position.view` removed from `USER_ROLE_PERMISSION_CODES` (`RBAC-SC-001`, `035`) |
| **RBAC-BUG-020** | MEDIUM | Seed Catalog Duplicates | **FIXED — LOCAL VERIFIED** | `BOOTSTRAP_PERMISSIONS` deduplicated; double-run `scripts.seed` yields 0 duplicates (`RBAC-SC-035`) |
| **RBAC-BUG-021** | MEDIUM | Frontend `/tasks` Guard | **FIXED — LOCAL VERIFIED** | Explicit task permissions prop added on `/tasks` route guard (`RBAC-SC-034`) |
| **RBAC-BUG-022** | MEDIUM | Live DB State Drift & Migration Lineage | **BLOCKED — DBA migration lineage reconciliation** | Unknown live/staging `alembic_version = c2c3d4e5f6a7` (0 matches in 289 files & 32 Git branches); live DB intentionally untouched; static cutover SQL & handoff ready (`NOT EXECUTED`) |
| **RBAC-BUG-023** | LOW | Wildcard Deny Handling | **FIXED — LOCAL VERIFIED** | `AdminPermissionSet.__contains__` handles negative `deny:`/`block:` checks accurately (`RBAC-SC-007`) |
| **RBAC-BUG-024** | LOW | Legacy `report.view` Refs | **FIXED — LOCAL VERIFIED** | All 11 runtime `report.view` references across 9 files replaced with canonical permissions (`0` remaining runtime hits; `98/98` backend + `24/24` frontend + `0` TS errors) |

*(Additional local security hardening completed during closure: `PUT /hrms/expenses/{expense_id}` location tampering guard added in `expense_routes.py:318–320` and verified in Gap Test #5; `tasks/service.py:309` explicit `task.update` regression fixed and verified in `98/98` backend pytest.)*

---

## Exact Outstanding DBA & Release Actions (To Unblock `RBAC-BUG-022`)

| Order | Owner | Exact Action Required | Deliverable / Command Reference |
|---:|---|---|---|
| **1** | **DBA Lead** | Run strictly read-only preflight (`18` `SELECT` queries) on a **staging clone of production** (do **not** launch `server.py` without `--skip-migrate`). | [`DBA_RBAC_PREFLIGHT_READONLY.sql`](file:///c:/Users/om/Downloads/ERP%20(2)%20(1)/ERP/DBA_RBAC_PREFLIGHT_READONLY.sql) (`1A`–`7A`) |
| **2** | **Engineering / Release Lead** | Trace external origin/DDL of `c2c3d4e5f6a7`, compare staging migration file SHA-256 checksums against `DBA_RBAC_HANDOFF.md` Section 1B, and diff `pg_dump --schema-only` against local `z9y3c4d5e6f7`/`z9z4d5e6f7a8`. | [`DBA_RBAC_HANDOFF.md`](file:///c:/Users/om/Downloads/ERP%20(2)%20(1)/ERP/DBA_RBAC_HANDOFF.md) Section 1B |
| **3** | **DBA Lead + Engineering Lead + Product Owner/HR** | Sign all 3 formal approvals (verified lineage plan — never blind `alembic stamp`, verified `pg_dump` archive, `rupesh.inhyma` Phase 1 vs. Phase 2 role decision, custom Sales role names, and office location `allowed_hrms_modules` plan). | [`DBA_RBAC_HANDOFF.md`](file:///c:/Users/om/Downloads/ERP%20(2)%20(1)/ERP/DBA_RBAC_HANDOFF.md) Section 4 |
| **4** | **DBA Lead** | On staging clone ONLY: take & verify `pg_dump --format=custom`, execute approved lineage reconciliation + upgrade to single head `z9z6f7a8b9c0`, run [`DBA_RBAC_CUTOVER_PROPOSED_NOT_EXECUTED.sql`](file:///c:/Users/om/Downloads/ERP%20(2)%20(1)/ERP/DBA_RBAC_CUTOVER_PROPOSED_NOT_EXECUTED.sql) dry-run (`ROLLBACK;`), verify `GATE 0` + `VERIFY_1`–`5`, then execute approved `COMMIT;` copy (which persists `public._rbac_cutover_backup_*_20261202`). | [`DBA_RBAC_HANDOFF.md`](file:///c:/Users/om/Downloads/ERP%20(2)%20(1)/ERP/DBA_RBAC_HANDOFF.md) Section 5 |
| **5** | **QA / Release Lead + DBA Lead** | Execute all 7 mandatory live staging persona smoke tests and rehearse rollback on the staging clone before requesting Production approval. | [`RBAC_PRODUCTION_RISK_ASSESSMENT.md`](file:///c:/Users/om/Downloads/ERP%20(2)%20(1)/ERP/RBAC_PRODUCTION_RISK_ASSESSMENT.md) Section 7 |

---

## Authoritative Deliverables Index (No Duplicate Sets Created)

- **Final Closure Report & 24/24 Matrix:** [`RBAC_FINAL_CLOSURE_REPORT.md`](file:///c:/Users/om/Downloads/ERP%20(2)%20(1)/ERP/RBAC_FINAL_CLOSURE_REPORT.md)
- **DBA Handoff & Phase 2 Evidence Request:** [`DBA_RBAC_HANDOFF.md`](file:///c:/Users/om/Downloads/ERP%20(2)%20(1)/ERP/DBA_RBAC_HANDOFF.md)
- **DBA Cutover Technical Package:** [`DBA_RBAC_CUTOVER_PACKAGE.md`](file:///c:/Users/om/Downloads/ERP%20(2)%20(1)/ERP/DBA_RBAC_CUTOVER_PACKAGE.md)
- **Read-Only Preflight SQL (`18` `SELECT` Queries):** [`DBA_RBAC_PREFLIGHT_READONLY.sql`](file:///c:/Users/om/Downloads/ERP%20(2)%20(1)/ERP/DBA_RBAC_PREFLIGHT_READONLY.sql)
- **Proposed Cutover SQL (`NOT EXECUTED`, `ROLLBACK;` Default):** [`DBA_RBAC_CUTOVER_PROPOSED_NOT_EXECUTED.sql`](file:///c:/Users/om/Downloads/ERP%20(2)%20(1)/ERP/DBA_RBAC_CUTOVER_PROPOSED_NOT_EXECUTED.sql)
- **Supporting Audit, Risk, SQL Correction & Evidence Files:** [`RBAC_DBA_SQL_CORRECTION_REPORT.md`](file:///c:/Users/om/Downloads/ERP%20(2)%20(1)/ERP/RBAC_DBA_SQL_CORRECTION_REPORT.md) · [`RBAC_PRODUCTION_RISK_ASSESSMENT.md`](file:///c:/Users/om/Downloads/ERP%20(2)%20(1)/ERP/RBAC_PRODUCTION_RISK_ASSESSMENT.md) · [`RBAC_FINAL_DELIVERY_AUDIT.md`](file:///c:/Users/om/Downloads/ERP%20(2)%20(1)/ERP/RBAC_FINAL_DELIVERY_AUDIT.md) · [`RBAC_FINAL_DELIVERY_INVENTORY.md`](file:///c:/Users/om/Downloads/ERP%20(2)%20(1)/ERP/RBAC_FINAL_DELIVERY_INVENTORY.md) · [`EVIDENCE_INDEX.md`](file:///c:/Users/om/Downloads/ERP%20(2)%20(1)/ERP/RBAC_FINAL_EVIDENCE/EVIDENCE_INDEX.md)
