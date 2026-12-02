# Inhyma ERP — RBAC DBA SQL Static Correction & Independent Re-Audit Report

**Date:** 2026-12-02 17:59 IST  
**Scope:** Static correction and independent static re-audit of findings `AUDIT-FIND-002` through `AUDIT-FIND-007` from [`RBAC_FINAL_DELIVERY_AUDIT.md`](file:///c:/Users/om/Downloads/ERP%20(2)%20(1)/ERP/RBAC_FINAL_DELIVERY_AUDIT.md).  
**Safety Compliance:** **Zero database connections or queries** (not even `SELECT`), **zero SQL executions**, **zero migrations / `alembic stamp` / `upgrade` / `downgrade`**, **zero application code / ORM / migration edits**, and **zero Git commits, pushes, or deployments**.

---

## 1. Executive Status Summary (`PASS` / `FAIL` / `BLOCKED` / `NOT VERIFIED`)

| Domain | Status | Evidence / Scope |
|---|---|---|
| **Static Corrections (`AUDIT-FIND-002` – `AUDIT-FIND-007`)** | **PASS** *(Static Only)* | All 6 findings statically corrected across both SQL scripts and both DBA documents; **8/8** automated independent static re-audit checks **PASS**. |
| **Preflight Read-Only Safety (`DBA_RBAC_PREFLIGHT_READONLY.sql`)** | **PASS** *(Static Only)* | **17/17** statements strictly `SELECT` / `WITH ... SELECT`; **`0`** mutating keywords outside comments/strings; all 3 deprecated lists (`3A`, `3B`, `4A`) match the authoritative 31-code set. |
| **Proposed Cutover SQL Schema & Guard Readiness (`DBA_RBAC_CUTOVER_PROPOSED_NOT_EXECUTED.sql`)** | **PASS** *(Static Only — `NOT EXECUTED`)* | All `INSERT`s match exact ORM + migration DDL (`4c3819d53ab8`, `h2i3j4k5l6m7`, `g6a7b8c9d0e1`), `GATE 0A–0F` guards all heads/revisions/tables/columns/unique-indexes/permissions/backup-collisions, permanent backup tables match rollback SQL 1:1, and script defaults to `ROLLBACK;`. |
| **Live / Staging SQL Execution & Dry-Run** | **NOT VERIFIED** | Zero SQL executed against any database during this audit; live server version, live constraints/triggers/Supabase RLS policies, and live dry-run deltas remain **NOT VERIFIED** until an authorized DBA runs Preflight on a staging clone. |
| **Staging Cutover (`RBAC-BUG-022`)** | **BLOCKED** | **`BLOCKED — DBA migration lineage reconciliation`** for unknown live/staging `alembic_version = c2c3d4e5f6a7`. Must remain blocked until Engineering + DBA prove origin & schema diff of `c2c3d4e5f6a7` and all 3 formal approvals are signed. |
| **Production Verification & Deployment** | **NOT VERIFIED** | Zero production checks performed; cannot proceed until Staging Verification is **PASS**. |
| **Application Code & Pre-Existing `organizations.logo_data`** | **FROZEN / UNCHANGED** | Application code remains frozen (`23/24` local verified, `RBAC-BUG-024` FIXED); `organizations.logo_data` remains tracked separately as a pre-existing non-RBAC issue. |

---

## 2. Finding-by-Finding Closure Table (`AUDIT-FIND-002` – `AUDIT-FIND-007`)

| Finding ID | Severity | Original Defect | Static Correction Applied | Static Audit Status | Live DB Execution Status |
|---|---|---|---|---|---|
| **`AUDIT-FIND-002`** | CRITICAL | `DBA_RBAC_CUTOVER_PROPOSED_NOT_EXECUTED.sql` Steps `2B` & `4A` inserted into `role_permissions (role_id, permission_id)` omitting non-null `id` and `granted_at` (no DB server defaults in `4c3819d53ab8` or `app/rbac/models.py`). | Updated Steps `2B` & `4A` to `INSERT INTO public.role_permissions (id, role_id, permission_id, granted_at) SELECT gen_random_uuid(), r.id, p.id, NOW() ...` with `NOT EXISTS` + `ON CONFLICT (role_id, permission_id) DO NOTHING`. Added `gen_random_uuid()` check (`GATE 0B`) and unique-index check (`GATE 0D`). | **PASS** | **NOT VERIFIED** *(SQL not executed)* |
| **`AUDIT-FIND-003`** | CRITICAL | Step `4B` inserted into nonexistent `user_permissions.created_at`/`updated_at`, omitted non-null `granted_at`, and lacked active-user filtering (`u.is_active = TRUE AND u.deleted_at IS NULL`). | Updated Step `4B` to `INSERT INTO public.user_permissions (id, user_id, permission_id, is_granted, granted_at) SELECT gen_random_uuid(), up.user_id, p_new.id, TRUE, NOW()` joined to active non-deleted `public.users`, preserving nullable `granted_by = NULL` and explicit `DENY` (`is_granted = FALSE`) via `NOT EXISTS` + `ON CONFLICT (user_id, permission_id) DO NOTHING`. | **PASS** | **NOT VERIFIED** *(SQL not executed)* |
| **`AUDIT-FIND-004`** | HIGH | `DBA_RBAC_HANDOFF.md` & `DBA_RBAC_CUTOVER_PACKAGE.md` stated expected `3A_DEPRECATED_ROLE_GRANTS` = `1` row on `super_admin` instead of actual snapshot count `3`, and lacked snapshot timestamp provenance & universal-count disclaimer. | Corrected snapshot count to **`3` rows** on `super_admin` (`cargo_overview.export`, `financial_planning.cleared.view`, `task.organization_view`), documented exact snapshot provenance (**`live_rbac_discovery.json`, `2026-12-02 13:11:40 IST`, `.env` `DIRECT_URL` Supabase**), explicitly stated counts are **NOT universal production expectations**, and defined DBA investigation triggers in both docs. | **PASS** | **NOT VERIFIED** *(Preflight not executed)* |
| **`AUDIT-FIND-005`** | HIGH | Cutover SQL created session-scoped `CREATE TEMP TABLE _backup_*` (auto-dropped on disconnect), while `DBA_RBAC_HANDOFF.md` Section 6A referenced permanent tables `_rbac_cutover_backup_*`. | Replaced `TEMP TABLE` with permanent pre-mutation backup tables **`public._rbac_cutover_backup_role_permissions_20261202`** and **`public._rbac_cutover_backup_user_permissions_20261202`** created in Cutover Section 0 (guarded by `GATE 0F` collision check + Preflight `1E`), matched identically in `DBA_RBAC_HANDOFF.md` Section 6A and `DBA_RBAC_CUTOVER_PACKAGE.md` Section 8, and clearly distinguished **Logical Data Rollback (6A)** vs. **Schema Rollback (6B)** vs. **Full Point-in-Time Restore (6C)**. | **PASS** | **NOT VERIFIED** *(SQL not executed)* |
| **`AUDIT-FIND-006`** | MEDIUM | Deprecated permission lists drifted across SQL queries: `18` codes (`3A`, `1A`, `1B`), `8` codes (`3B`, `4A`), and `7` codes (`VERIFY_1`, `VERIFY_2`), none matching the full `31`-code catalog. | Established the single authoritative **31-code `DEPRECATED_PERMISSION_CODES`** set from `app/rbac/repository.py:34–70` & `frontend/src/lib/permissionLabels.ts:392–425` (verified `BE == FE == 31`, `0` overlap in `scripts/seed.py`) and aligned all 7 SQL blocks (`3A`, `3B`, `4A`, `1A`, `1B`, `VERIFY_1`, `VERIFY_2`) 1:1. | **PASS** | **NOT VERIFIED** *(SQL not executed)* |
| **`AUDIT-FIND-007`** | MEDIUM | `GATE 0` used `LIMIT 1` on `alembic_version` (could mask split heads), lacked checks for missing tables/columns/unique-indexes/`gen_random_uuid()`, and handoff contained an `alembic stamp <VERIFIED_BASE_REV>` command template. | Hardened `GATE 0` into **`0A`–`0F`** (asserts `COUNT(*) = 1`, explicitly blocks `c2c3d4e5f6a7`, requires single head `z9z6f7a8b9c0`, verifies `gen_random_uuid()`, verifies 10 required tables incl. `task_assignment_history` & `feed_media`, verifies 17 required columns + JSON type + unique indexes on `(role_id, permission_id)` & `(user_id, permission_id)`, verifies 12 required permissions, and checks backup table collision). Removed `alembic stamp` command template from docs so `c2c3d4e5f6a7` remains strictly **BLOCKED** until lineage is proven. | **PASS** *(Static Gate)* | **BLOCKED** *(`c2c3d4e5f6a7` lineage unresolved)* |

---

## 3. Authoritative Deprecated Permission List Reconciliation (`AUDIT-FIND-006`)

### Why Previous Lists Contained `18`, `8`, and `7` Entries
1. **Actual Authoritative Source (`31` codes):** Both [`Inhyma_ERP/backend/app/rbac/repository.py`](file:///c:/Users/om/Downloads/ERP%20(2)%20(1)/ERP/Inhyma_ERP/backend/app/rbac/repository.py#L34-L70) and [`Inhyma_ERP/frontend/src/lib/permissionLabels.ts`](file:///c:/Users/om/Downloads/ERP%20(2)%20(1)/ERP/Inhyma_ERP/frontend/src/lib/permissionLabels.ts#L392-L425) define an identical **31-code** `DEPRECATED_PERMISSION_CODES` set (`0` of which exist in `scripts/seed.py`).
2. **Why `18` appeared earlier (`3A`, `1A`, `1B`):** Hand-assembled subset that included 12 `planning.*` codes plus `report.view`, `inquiry.view`, `task.organization_view`, `technician_operations.create`, `cargo_overview.export`, and `financial_planning.cleared.view` — omitting `13` valid deprecated codes (`discount_payment.action.view`, `inquiry.approve/create/delete/update`, `planning.action/bulk_action/export/import/manage`, `quotation.approve/create/delete`).
3. **Why `8` appeared earlier (`3B`, `4A`):** Further shortened subset that dropped 10 `planning.*` sub-permissions (`planning.create`, `planning.update`, `planning.delete`, `planning.column.manage`, `planning.row.manage`, `planning.cell.edit`, `planning.textyn.edit`, `planning.approvaldate.edit`, `planning.colorstatusred.edit`, `planning.colorstatusgreen.edit`).
4. **Why `7` appeared earlier (`VERIFY_1`, `VERIFY_2`):** Even shorter verification filter that also dropped `planning.sheet.manage`.

### Single Authoritative 31-Code Set (Now Identical Across Backend, Frontend, Preflight & Cutover SQL)
`cargo_overview.export`, `discount_payment.action.view`, `financial_planning.cleared.view`, `inquiry.approve`, `inquiry.create`, `inquiry.delete`, `inquiry.update`, `inquiry.view`, `planning.action`, `planning.approvaldate.edit`, `planning.bulk_action`, `planning.cell.edit`, `planning.colorstatusgreen.edit`, `planning.colorstatusred.edit`, `planning.column.manage`, `planning.create`, `planning.delete`, `planning.export`, `planning.import`, `planning.manage`, `planning.row.manage`, `planning.sheet.manage`, `planning.textyn.edit`, `planning.update`, `planning.view`, `quotation.approve`, `quotation.create`, `quotation.delete`, `report.view`, `task.organization_view`, `technician_operations.create`.

---

## 4. Complete SQL Statement Classification (Task 6)

### A. `DBA_RBAC_PREFLIGHT_READONLY.sql` (17 Statements — 100% Read-Only)

| # | Query Identifier | SQL Type | Purpose | Mutates DB? |
|---:|---|---|---|---|
| 1 | `1A_ALEMBIC_VERSION` | `SELECT` | Report `alembic_version` row count (split-head check) and `version_num` (`c2c3d4e5f6a7`) | NO |
| 2 | `1B_KEY_TABLES_PRESENT` | `SELECT` | Verify presence of 10 core RBAC/HRMS/lineage tables (`task_assignment_history`, `feed_media`, etc.) | NO |
| 3 | `1C_KEY_COLUMNS_PRESENT` | `SELECT` | Inspect 12 key columns (`allowed_hrms_modules`, `organizations.logo_data`, `role_permissions.*`, `user_permissions.*`) | NO |
| 4 | `1D_MARKER_PERMISSIONS_PRESENT` | `SELECT` | Verify marker permissions from `z9w1..z9y3` vs. `z9z6f7a8b9c0` | NO |
| 5 | `1E_PG_RUNTIME_AND_SAFETY_CHECKS` | `SELECT` | Verify PG version, `gen_random_uuid()`, backup table name availability, and external FKs referencing `role_permissions`/`user_permissions` | NO |
| 6 | `2A_ROLES_SUMMARY` | `SELECT` | Inventory all roles, permission counts, and active user counts | NO |
| 7 | `2B_DEFAULT_USER_ROLE_PERMS` | `SELECT` | Inspect exact permissions currently attached to default `user` role | NO |
| 8 | `2C_LEGACY_ADMIN_ROLE_HOLDERS` | `SELECT` | Detect any users holding legacy `admin` role | NO |
| 9 | `3A_DEPRECATED_ROLE_GRANTS` | `WITH ... SELECT` | Dry-run count of active role grants across all **31** deprecated codes | NO |
| 10 | `3B_DEPRECATED_USER_OVERRIDES` | `WITH ... SELECT` | Dry-run list of direct user overrides across all **31** deprecated codes | NO |
| 11 | `4A_USER_OVERRIDE_CLASSIFICATION` | `WITH ... SELECT` | Classify all direct user overrides (using the **31**-code deprecated set) | NO |
| 12 | `4B_CONFLICTING_OR_DENY_OVERRIDES` | `SELECT` | List all explicit `is_granted = FALSE` DENY overrides to preserve | NO |
| 13 | `5A_CRM_ROLES_AND_GRANTS` | `SELECT` | Audit `Sales`/`Sales Manager`/CRM roles for `crm.leads.*` flags | NO |
| 14 | `5B_USERS_WITH_DIRECT_CRM_LEADS_OVERRIDES` | `SELECT` | Audit direct `crm.leads.*` users with `is_active`, `deleted_at`, and explicit write-deny flags | NO |
| 15 | `6A_OFFICE_LOCATIONS_INVENTORY` | `SELECT` | Inventory `hrms_locations` rows and assigned employee counts | NO |
| 16 | `6B_EMPLOYEES_WITHOUT_LOCATION_COUNT` | `SELECT` | Count active employees with no active location assignment | NO |
| 17 | `7A_INACTIVE_OR_EXPIRED_ROLE_ASSIGNMENTS` | `SELECT` | Audit inactive or date-expired `user_roles` assignments | NO |

### B. `DBA_RBAC_CUTOVER_PROPOSED_NOT_EXECUTED.sql` (18 Statements — `NOT EXECUTED`, Defaults to `ROLLBACK;`)

| # | Section / Step | SQL Type | Purpose |
|---:|---|---|---|
| 1 | Transaction Start | `BEGIN` | Opens atomic transaction |
| 2 | `GATE 0` (`0A`–`0F`) | `DO $$ ... $$` (Read-Only Gate) | Enforces single `alembic_version = z9z6f7a8b9c0` (explicitly blocks `c2c3d4e5f6a7` & multi-heads), `gen_random_uuid()`, 10 required tables, 17 required columns + JSON type + unique indexes, 12 required permissions, and no backup-table collision |
| 3 | Section `0` | `CREATE TABLE ... AS SELECT` | Creates permanent pre-mutation backup `public._rbac_cutover_backup_role_permissions_20261202` |
| 4 | Section `0` | `CREATE TABLE ... AS SELECT` | Creates permanent pre-mutation backup `public._rbac_cutover_backup_user_permissions_20261202` |
| 5 | `0A` / `0B` | `SELECT` | Reports row counts captured in both permanent backup tables |
| 6 | Step `1A` | `WITH ... DELETE ... SELECT` | Revokes grants in `public.role_permissions` matching the **31** deprecated codes |
| 7 | Step `1B` | `WITH ... DELETE ... SELECT` | Revokes overrides in `public.user_permissions` matching the **31** deprecated codes |
| 8 | Step `2A` | `WITH ... DELETE ... SELECT` | Defensively removes `user.view` & `position.view` from default `user` role |
| 9 | Step `2B` | `WITH ... INSERT ... SELECT` | Inserts 4 task baseline grants into `public.role_permissions (id, role_id, permission_id, granted_at)` for `user` role (`gen_random_uuid()`, `NOW()`, `ON CONFLICT DO NOTHING`) |
| 10 | Step `3A` | `WITH ... DELETE ... SELECT` | Removes only active-role-redundant `is_granted = TRUE` overrides on `rupesh.inhyma` (preserves denies & operational grants) |
| 11 | Step `4A` | `WITH ... INSERT ... SELECT` | Inserts `crm.leads.create` & `crm.leads.update` into `public.role_permissions (id, role_id, permission_id, granted_at)` for active `Sales` / `Sales Manager` roles |
| 12 | Step `4B` | `WITH ... INSERT ... SELECT` | Inserts `crm.leads.create` & `crm.leads.update` into `public.user_permissions (id, user_id, permission_id, is_granted, granted_at)` for active non-deleted `crm.leads.manage` holders (preserving any explicit `DENY`) |
| 13 | `VERIFY_1` | `SELECT` | Verifies `0` remaining deprecated grants in `public.role_permissions` (all **31** codes) |
| 14 | `VERIFY_2` | `SELECT` | Verifies `0` remaining deprecated overrides in `public.user_permissions` (all **31** codes) |
| 15 | `VERIFY_3` | `SELECT` | Verifies default `user` role has `0` `user.view`/`position.view` and `4` task baseline grants |
| 16 | `VERIFY_4` | `SELECT` | Reports `rupesh.inhyma` remaining grants and denies |
| 17 | `VERIFY_5` | `SELECT` | Verifies `has_create = t` and `has_update = t` on active `Sales`/`Sales Manager` roles |
| 18 | Transaction End | `ROLLBACK` | Safety dry-run default (`0` `COMMIT;` statements in delivered file) |

---

## 5. Independent Static Re-Audit Results (`8/8` Static Checks PASS)

Executed purely against repository source files (ORM models, Alembic DDL, frontend `permissionLabels.ts`, and DBA files — zero DB connections):

1. **`[CHECK 1] PASS`** — Authoritative `DEPRECATED_PERMISSION_CODES`: Backend (`repository.py`) == Frontend (`permissionLabels.ts`) == **31 codes** (`0` in `scripts/seed.py`).
2. **`[CHECK 2] PASS`** — `DBA_RBAC_PREFLIGHT_READONLY.sql`: **17/17** strictly `SELECT`/`WITH` statements, **`0`** mutating SQL keywords outside comments/strings, and **3/3** deprecated lists == exact **31 codes**.
3. **`[CHECK 3] PASS`** — Permanent backup tables (`public._rbac_cutover_backup_role_permissions_20261202` & `public._rbac_cutover_backup_user_permissions_20261202`) match 1:1 across all 4 DBA files with **`0` `TEMP TABLE`** statements.
4. **`[CHECK 4] PASS`** — All 5 `INSERT` statements (3 in Cutover SQL + 2 in Handoff Section 6A rollback) verified against `RolePermission` and `UserPermission` SQLAlchemy metadata: **0 unknown columns**, **0 missing required non-null columns**, active-user filter (`u.is_active = TRUE AND u.deleted_at IS NULL`) verified in Step `4B`, and `ON CONFLICT DO NOTHING` verified across `2B`, `4A`, `4B`.
5. **`[CHECK 5] PASS`** — All 4 deprecated `IN (...)` blocks in `DBA_RBAC_CUTOVER_PROPOSED_NOT_EXECUTED.sql` (`1A`, `1B`, `VERIFY_1`, `VERIFY_2`) == exact **31 codes**.
6. **`[CHECK 6] PASS`** — `GATE 0A–0F` verified complete, file ends in `ROLLBACK;`, **`0` uncommented `COMMIT;`**, clearly marked **`NOT EXECUTED`**.
7. **`[CHECK 7] PASS`** — `DBA_RBAC_HANDOFF.md` & `DBA_RBAC_CUTOVER_PACKAGE.md` aligned: zero blind `alembic stamp` command templates, `2026-12-02 13:11:40 IST` snapshot provenance explicit, non-universal expectation caveat explicit, and `super_admin` snapshot deprecated count corrected to **`3`**.
8. **`[CHECK 8] PASS`** — Zero unresolved `<PLACEHOLDER>` tokens in active SQL.

### Remaining Technical Uncertainties (`NOT VERIFIED` Until DBA Runs Preflight on Staging Clone)
- Exact PostgreSQL version, live triggers, Supabase RLS policies, and any out-of-band constraints on staging/production cannot be confirmed statically without running `DBA_RBAC_PREFLIGHT_READONLY.sql` (specifically Queries `1A`–`1E`).
- Exact DDL history of unknown revision `c2c3d4e5f6a7` remains **UNKNOWN / BLOCKED** until Engineering locates its source and performs a `pg_dump --schema-only` comparison on staging.
