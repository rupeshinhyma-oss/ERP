# Inhyma ERP — DBA RBAC Cutover Package (`RBAC-BUG-022`: `BLOCKED — DBA migration lineage reconciliation`)

> **EXECUTION STATUS: NOT EXECUTED (STATICALLY CORRECTED PREPARATION PACKAGE ONLY)**  
> **Final Release Decision:** **`C. BLOCKED — EXTERNAL DBA ACTION REQUIRED`** *(Local: VERIFIED · Staging Authorized: **NO** · Production Authorized: **NO**)*  
> **Bug Status:** `RBAC-BUG-022` — **`BLOCKED — DBA migration lineage reconciliation`** (sole remaining blocker; `23/24` bugs including `RBAC-BUG-024` are `FIXED` locally).  
> **Phase 1 Forensics:** Exhaustive scan of all **289** workspace Alembic files (`Inhyma_ERP` 194, `Yinglima_ERP` 81, `ERP_Main` 14), all **32** Git branches, and full Git history returned **0 matches** for `c2c3d4e5f6a7`. Target DB belongs to Inhyma Supabase project `kkqxkgdrmvnnvptpjpmi` (separate from Yinglima & ERP_Main), meaning `c2c3d4e5f6a7` originated externally outside this repository clone.  
> **CRITICAL STARTUP HAZARD:** Do **NOT** start `Inhyma_ERP/backend/server.py` without `--skip-migrate` while `alembic_version = c2c3d4e5f6a7`, because `scripts/reconcile_alembic_version.py` unconditionally overwrites `alembic_version` to `z9z6f7a8b9c0` without applying pending migrations!  
> **Static Audit Alignment:** `AUDIT-FIND-002`–`007` statically closed (`RBAC_DBA_SQL_CORRECTION_REPORT.md`); Phase 2 DBA Evidence Request & migration tail SHA-256 checksums are in [`DBA_RBAC_HANDOFF.md`](file:///c:/Users/om/Downloads/ERP%20(2)%20(1)/ERP/DBA_RBAC_HANDOFF.md).  
> No staging or production database was connected to or modified. All SQL in [`DBA_RBAC_CUTOVER_PROPOSED_NOT_EXECUTED.sql`](file:///c:/Users/om/Downloads/ERP%20(2)%20(1)/ERP/DBA_RBAC_CUTOVER_PROPOSED_NOT_EXECUTED.sql) defaults to `ROLLBACK;` until approved and executed on a staging clone first.

---

## HARD STAGING BLOCKER — READ FIRST

> [!CAUTION]
> **Alembic Lineage Blocker (`c2c3d4e5f6a7` Missing From Repository — `RBAC-BUG-022`)**  
> During earlier safety checks, `.env`'s `DIRECT_URL` (live/staging Supabase PostgreSQL) reported `alembic_version = c2c3d4e5f6a7`.  
> **Static investigation result**: Searching all **194** Alembic revisions in `Inhyma_ERP/backend/alembic/versions/`, all **81** revisions in `Yinglima_ERP/backend/alembic/versions/`, and the entire local `git log --all -S c2c3d4e5f6a7` returned **0 matches**.  
> Furthermore, a prior read-only test (`test_feed_interact_rbac_remediation.py`) showed `feed_media` (created by local `z9z5e6f7a8b9`) is absent from that database, whereas the read-only snapshot `live_rbac_discovery.json` (`2026-12-02 13:11:40 IST`) showed permissions seeded through `z9y3c4d5e6f7` (`reorder.*`, `stock_transactions.*`, `deleted_orders.*`, `financial_planning.*`, `general_reports.*`) are present.
>
> **Consequence**: Running `alembic upgrade head` directly against staging/production **will abort immediately** with `FAILED: Can't locate revision identified by 'c2c3d4e5f6a7'`.  
> **Mandatory Rule**: `c2c3d4e5f6a7` **remains BLOCKED** until Engineering locates its authoring commit/file and verifies a full schema diff (`pg_dump --schema-only`). **Do NOT invent a replacement revision and do NOT run `alembic stamp` without verified lineage and explicit written Engineering + DBA approval.**

---

## 1. Exact Migration Dependency & Lineage Analysis

### Local Repository Migration Tail (`Inhyma_ERP/backend/alembic/versions/`)
- Total revisions in repository: **194** (single linear head confirmed by `test_single_migration_head`).
- Recent lineage leading to the new RBAC migration:
  ```text
  z9v0f1a2b3c4 -> z9w1a2b3c4d5  (remove report.view and add granular reorder permissions)
  z9w1a2b3c4d5 -> z9x2b3c4d5e6  (add granular stock_transactions permissions)
  z9x2b3c4d5e6 -> z9y3c4d5e6f7  (add granular deleted_orders, general_reports, financial_planning permissions)
  z9y3c4d5e6f7 -> z9z4d5e6f7a8  (add immutable task_assignment_history table)
  z9z4d5e6f7a8 -> z9z5e6f7a8b9  (add feed_media table for announcement/DM voice notes & attachments)
  z9z5e6f7a8b9 -> z9z6f7a8b9c0  [HEAD — NEW] Add hrms_locations.allowed_hrms_modules (JSON, nullable)
                                + idempotently insert crm.leads.create, crm.leads.update, hrms.assets.own_view
  ```
- **Observed Live DB Drift vs. Local Tail (Snapshot `2026-12-02 13:11:40 IST`):**
  - `alembic_version` = `c2c3d4e5f6a7` (**not found in repo or git history**).
  - Permissions from `z9w1a2b3c4d5`..`z9y3c4d5e6f7` exist in the snapshot and `report.view` is absent.
  - `feed_media` (`z9z5e6f7a8b9`) is missing; `task_assignment_history` (`z9z4d5e6f7a8`) is unverified until Preflight `1B` runs.
  - Separate pre-existing non-RBAC drift: `organizations.logo_data` exists in SQLAlchemy ORM (`app/organizations/models.py`) without an Alembic migration (checked read-only in Preflight `1C`).
- **Hardened `GATE 0` (`0A`–`0F`) in Cutover SQL:** Blocks empty/multi-head `alembic_version`, explicitly blocks `c2c3d4e5f6a7`, requires single head `z9z6f7a8b9c0`, checks `gen_random_uuid()`, verifies all 10 required tables (including `task_assignment_history` & `feed_media`), verifies exact columns/types & unique indexes on `role_permissions(role_id, permission_id)` and `user_permissions(user_id, permission_id)`, verifies all 12 required marker permissions, and aborts if permanent backup tables already exist.

---

## 2. Read-Only Preflight SQL (`18` Strictly `SELECT` / `WITH` Queries)

- Standalone file: [`DBA_RBAC_PREFLIGHT_READONLY.sql`](file:///c:/Users/om/Downloads/ERP%20(2)%20(1)/ERP/DBA_RBAC_PREFLIGHT_READONLY.sql)
- Contains **zero DDL and zero DML** (18 pure `SELECT` / `WITH ... SELECT` queries):
  1. `1A`–`1F`: `alembic_version` row count & revision, 10 key tables, 12 key columns (`hrms_locations.allowed_hrms_modules`, `organizations.logo_data`, exact `role_permissions` & `user_permissions` columns), 9 marker permissions, PostgreSQL version / `gen_random_uuid()` / backup table availability / external FK check, and target ERP deployment identity (`organizations.company_name` & user counts).
  2. `2A`–`2C`: Complete role inventory, default `user` role permissions, and legacy `admin` role holders.
  3. `3A`–`3B`: Authoritative **31-code** deprecated/orphan permission grants in `role_permissions` and `user_permissions`.
  4. `4A`–`4B`: Classification of every direct override in `user_permissions` (using the exact same **31-code** deprecated set) and explicit `is_granted = FALSE` denies.
  5. `5A`–`5B`: CRM `Sales` / `Sales Manager` role existence & direct `crm.leads.*` users (including `is_active`, `deleted_at`, and explicit write denies).
  6. `6A`–`6B`: Active `hrms_locations` inventory and unassigned employee counts.
  7. `7A`: Inactive or expired `user_roles` assignments.

---

## 3. Snapshot-Derived Impact & Classification Analysis (Non-Universal Baseline)

> **Provenance Warning (`AUDIT-FIND-004`):** All counts in Sections 3 and 7 come strictly from the read-only snapshot **`live_rbac_discovery.json` captured `2026-12-02 13:11:40 IST`** against `.env`'s `DIRECT_URL` (live/staging Supabase PostgreSQL: `459` permissions, `4` roles, `6` users — `3` active: `admin`, `rupesh.inhyma`, `usera`; `3` inactive/suspended: `shailu`, `userc`, `userd`). **These are NOT universal production expectations** — live staging/production must always be measured fresh using `DBA_RBAC_PREFLIGHT_READONLY.sql`.

### A. Authoritative 31-Code Deprecated Permission Grants Observed in `2026-12-02 13:11:40 IST` Snapshot
*(Canonical 31-code set defined identically in `app/rbac/repository.py:34–70` and `frontend/src/lib/permissionLabels.ts:392–425`; zero overlap with `scripts/seed.py`.)*

| Table | Target (In `2026-12-02 13:11:40 IST` Snapshot) | Exact Snapshot Row Count | Exact Codes Observed | Notes |
|---|---|---:|---|---|
| `public.role_permissions` | `super_admin` role | **3 rows** *(corrected from prior 1-row estimate — `AUDIT-FIND-004`)* | `cargo_overview.export`, `financial_planning.cleared.view`, `task.organization_view` | Safe to revoke; `super_admin` never requires deprecated/orphan codes. |
| `public.user_permissions` | `rupesh.inhyma` | **1 row** | `task.organization_view` (`is_granted = TRUE`) | Safe to revoke; already ignored at runtime via `DEPRECATED_PERMISSION_CODES`. |

### B. Default `user` Role (`693e3af8-4bf8-4b9d-b137-1b26e156eeaa`)
- **Snapshot actual grants (`2026-12-02 13:11:40 IST`, 4 codes):** `company.view`, `district.view`, `feed.interact`, `feed.view`.
- **`user.view` / `position.view`:** Absent in snapshot (`0` rows), but Section `2A` defensively deletes them if present in target staging/production.
- **Task baseline alignment:** Section `2B` idempotently inserts `task.view`, `task.create`, `task.assign`, `task.escalate` using verified columns `(id, role_id, permission_id, granted_at)` with `gen_random_uuid()` and `NOW()` (`AUDIT-FIND-002` fix).

### C. Detailed Classification of `rupesh.inhyma`'s 418 Direct Overrides (`2026-12-02 13:11:40 IST` Snapshot — NEVER Blindly Delete All 418!)
- User: `rupesh.inhyma` (`9822792f-4f89-400c-babb-c13448f8cf47`), active roles: `technician` (`0` perms) + `user` (`4` live perms). Direct overrides: **418 `is_granted = TRUE`**, **0 `is_granted = FALSE`**.

| Classification Bucket (Matches Preflight `4A` SQL `CASE`) | Snapshot Count (`2026-12-02 13:11:40 IST`) | Codes / Scope | Cutover Recommendation |
|---|---:|---|---|
| **1. `DEPRECATED_SAFE_REVOKE`** | **1** | `task.organization_view` (evaluated against all 31 deprecated codes) | **Revoke in Step `1B`** (already ignored at runtime; zero functional change). |
| **2. `REDUNDANT_COVERED_BY_CURRENT_ROLE`** | **2** | `feed.view`, `feed.interact` | **Revoke in Step `3A`** (already inherited from active `user` role; zero functional change). |
| **3. `REDUNDANT_COVERED_BY_EMPLOYEE_BASELINE`** | **4** | `task.view`, `task.create`, `task.assign`, `task.escalate` | **Revoke in Step `3A`** once Step `2B` adds them to `user` role (zero functional change). |
| **4. `HIGH_PRIVILEGE_REVIEW_REQUIRED`** | **77** | `roles_permissions.*` (4), `user.*` (3), `organization.manage` (1), `audit.view` (1), `trash.view` (1), `hrms.payroll.configure/approve`, `hrms.setup`, `hrms.manage`, `crm.*.manage`, `task.delete`, `task.manage`, `*.delete`, `*.manage` | **DO NOT delete blindly.** Product Owner must confirm intended role before any Phase 2 retirement. |
| **5. `OPERATIONAL_REQUIRED_UNTIL_ROLE_MIGRATION`** | **334** *(19 seed-`user` + 315 operational)* | Active operational grants across 53 modules (`saleorder`, `proforma`, `localpurchase`, `stock_*`, `technicaltask`, `crm`, `hrms`, `masters`, etc.) | **Retain in Phase 1 cutover** until clean department role(s) are assigned in Phase 2. |
| **6. `EXPLICIT_DENY_PRESERVE`** | **0** | None in snapshot (`is_granted = FALSE` is never deleted or overwritten by Steps `3A` / `4B`) | Preserve any explicit denies present in target environment. |
| **TOTAL** | **418** | `1 + 2 + 4 + 77 + 334 + 0 = 418` | **Safe Phase 1 removal = 7 rows; 411 preserved pending Role Migration sign-off.** |

---

## 4. Proposed Permission Cleanup SQL (Statically Corrected — NOT EXECUTED)

- Implemented in Sections 0–3 of [`DBA_RBAC_CUTOVER_PROPOSED_NOT_EXECUTED.sql`](file:///c:/Users/om/Downloads/ERP%20(2)%20(1)/ERP/DBA_RBAC_CUTOVER_PROPOSED_NOT_EXECUTED.sql) (**NOT EXECUTED**, `ROLLBACK;` default).
- Strictly preserves historical `public.permissions` master rows (audit/FK integrity).
- Uses verified columns for every `INSERT`:
  - `public.role_permissions (id, role_id, permission_id, granted_at)` with `gen_random_uuid()`, `NOW()`, `NOT EXISTS`, and `ON CONFLICT (role_id, permission_id) DO NOTHING` (`AUDIT-FIND-002` fix).
  - `public.user_permissions (id, user_id, permission_id, is_granted, granted_at)` with `gen_random_uuid()`, `TRUE`, `NOW()`, active non-deleted `users` join, `NOT EXISTS`, and `ON CONFLICT (user_id, permission_id) DO NOTHING` (`AUDIT-FIND-003` fix).

---

## 5. Proposed Sales Permission Transition SQL

- **Snapshot observation (`2026-12-02 13:11:40 IST`):** Neither `Sales` nor `Sales Manager` roles existed in that snapshot (`rupesh.inhyma` held direct `crm.leads.manage`), whereas staging/production may have active Sales roles.
- **Section 4 of Cutover SQL:**
  - `4A`: Idempotently inserts `crm.leads.create` & `crm.leads.update` into `public.role_permissions` for active non-deleted roles named `sales`, `sales manager`, or `sales_manager` (never read-only roles).
  - `4B`: Idempotently inserts `crm.leads.create` & `crm.leads.update` into `public.user_permissions` strictly for **active, non-deleted users** (`u.is_active = TRUE AND u.deleted_at IS NULL`) holding `crm.leads.manage` (`is_granted = TRUE`), without overwriting any existing row (preserving explicit `DENY` where `is_granted = FALSE`).

---

## 6. Location Configuration Review (`hrms_locations.allowed_hrms_modules`)

- Migration `z9z6f7a8b9c0` adds `allowed_hrms_modules JSON NULL`. Existing locations start as `NULL`.
- **Security Guarantee:** `NULL` preserves backward compatibility (no additional location-level subtraction beyond effective RBAC permissions) and **NEVER** broadens access beyond the approved RBAC model (verified locally in `test_rbac_closure_gaps_pg18.py` Gap Test #6).
- Configure explicit JSON allowlists via **HRMS Setup -> Geo Fencing -> Edit Office Location** only after HR/Operations approves per-site module rules.

---

## 7. Snapshot Baseline Before / After Deltas (`2026-12-02 13:11:40 IST` `.env` Snapshot Only)

*(Reference projection for the `2026-12-02 13:11:40 IST` snapshot — actual staging/production deltas must be validated from fresh Preflight + `ROLLBACK;` dry-run output.)*

| Target Table & Slice | Snapshot Before (`2026-12-02 13:11:40 IST`) | Projected After Phase 1 Cutover (Safe Mode) | Delta |
|---|---:|---:|---:|
| `public.permissions` total rows | 459 | **462** (`+crm.leads.create`, `+crm.leads.update`, `+hrms.assets.own_view`) | +3 |
| Deprecated grants in `public.role_permissions` (31-code set) | **3** (`super_admin`: `cargo_overview.export`, `financial_planning.cleared.view`, `task.organization_view`) | **0** | **-3** |
| Deprecated grants in `public.user_permissions` (31-code set) | **1** (`rupesh.inhyma`: `task.organization_view`) | **0** | **-1** |
| `user` role `user.view` / `position.view` rows | 0 (in snapshot) | **0** (defensively enforced) | 0 |
| `user` role task baseline (`task.view/create/assign/escalate`) | 0 | **4** | +4 |
| `rupesh.inhyma` direct `user_permissions` grants | 418 | **411** (`-7` safe cleanup; **413** with Step `4B` `+2` `crm.leads.create/update`) | -5 net |
| `rupesh.inhyma` direct `user_permissions` denies | 0 | **0** (any future denies preserved) | 0 |
| `Sales` / `Sales Manager` `crm.leads.create` & `update` rows | 0 (roles absent in snapshot) | **2 per matching active role** if present | +0 to +2N |
| `hrms_locations` with `allowed_hrms_modules = NULL` | Column absent pre-`z9z6f7a8b9c0` | **100% of existing locations** until HR configures allowlists | Backward-compatible |

---

## 8. Backup, Transaction & Rollback Strategy (`AUDIT-FIND-005` Aligned)

1. **Mandatory External Backup:** Take and verify a full `pg_dump --format=custom` backup (`pg_restore --list`) BEFORE touching migrations or cutover SQL.
2. **Permanent Pre-Mutation Backup Tables (Inside Cutover Section 0):**
   - `public._rbac_cutover_backup_role_permissions_20261202` (exact copy of `public.role_permissions` before Section 1)
   - `public._rbac_cutover_backup_user_permissions_20261202` (exact copy of `public.user_permissions` before Section 1)
   - Never uses session-scoped `TEMP` tables; `GATE 0F` aborts if either table already exists.
3. **Dry-Run First (`ROLLBACK;` Default):** Run `DBA_RBAC_CUTOVER_PROPOSED_NOT_EXECUTED.sql` as-is on staging first; Section 0 backup creation and Sections 1–6 execute and roll back cleanly. Only after reviewing `GATE 0`, `0A`/`0B`, `1A`–`4B`, and `VERIFY_1`–`VERIFY_5` may the DBA run an approved copy ending in `COMMIT;`.
4. **Clear Distinction Between Logical Data Rollback vs. Full Point-in-Time Restore:**
   - **Logical Data Rollback (`DBA_RBAC_HANDOFF.md` Section 6A):** Restores `public.role_permissions` & `public.user_permissions` rows ONLY from `public._rbac_cutover_backup_*_20261202` (requires Preflight `1E` `external_fk_referencing_rp_or_up = 0`; does NOT revert DDL or `alembic_version`).
   - **Schema Rollback (`DBA_RBAC_HANDOFF.md` Section 6B):** `alembic downgrade z9z5e6f7a8b9` drops `hrms_locations.allowed_hrms_modules` ONLY (requires app code rolled back first).
   - **Full Point-in-Time Restore (`DBA_RBAC_HANDOFF.md` Section 6C):** `pg_restore --clean --if-exists` from the verified `pg_dump` archive — required to revert schema, `alembic_version`, permissions, and all data completely.

---

## 9. Post-Cutover Verification Queries (`VERIFY_1` – `VERIFY_5`)

Included at the end of [`DBA_RBAC_CUTOVER_PROPOSED_NOT_EXECUTED.sql`](file:///c:/Users/om/Downloads/ERP%20(2)%20(1)/ERP/DBA_RBAC_CUTOVER_PROPOSED_NOT_EXECUTED.sql):
- `VERIFY_1`: `0` deprecated grants remaining in `public.role_permissions` across all **31** authoritative deprecated codes.
- `VERIFY_2`: `0` deprecated overrides remaining in `public.user_permissions` across all **31** authoritative deprecated codes.
- `VERIFY_3`: `user` role has `disallowed_count = 0` (`user.view`/`position.view`) and `task_baseline_count = 4`.
- `VERIFY_4`: `rupesh.inhyma` remaining grant & deny counts match expected delta.
- `VERIFY_5`: Every active `Sales` / `Sales Manager` role has `has_create = t` and `has_update = t`.
- Followed by the mandatory 7-persona staging application smoke check (`RBAC_PRODUCTION_RISK_ASSESSMENT.md` Section 7).

---

## 10. Exact Approvals Required Before Execution

1. **Engineering / Release Lead:** Proven lineage & schema diff for `c2c3d4e5f6a7` and approved reconciliation strategy (**never blind `alembic stamp`**).
2. **DBA Lead:** Reviewed `DBA_RBAC_PREFLIGHT_READONLY.sql` capture (`1A`–`7A`), verified `pg_dump` archive, and reviewed staging `ROLLBACK;` dry-run output.
3. **Product Owner / HR Lead:** Approved Phase 1 safe override cleanup, separate Phase 2 role decision for `rupesh.inhyma`, confirmed Sales role names, and approved per-location `allowed_hrms_modules` plan.
