# Inhyma ERP — DBA RBAC Handoff & Migration Lineage Reconciliation Runbook

> [!CAUTION]
> **EXECUTION STATUS: NOT EXECUTED (STATICALLY CORRECTED HANDOFF ONLY)**  
> **Bug ID:** `RBAC-BUG-022` — **`BLOCKED — DBA migration lineage reconciliation`**  
> **Zero database connections, zero SQL executions (not even `SELECT`), zero migrations, zero Alembic stamps, zero Git commits/pushes, and zero deployments have been executed.**  
> All application code changes (**23/24 bugs fixed**, including `RBAC-BUG-024` **FIXED**) are **`LOCAL VERIFIED`** only. **Staging and Production verification have NOT been executed.**

---

## 1. Handoff Summary, Hard Blocker & Static Audit Closure

| Item | Status / Value |
|---|---|
| **Final Release Decision** | **`C. BLOCKED — EXTERNAL DBA ACTION REQUIRED`** *(Staging Authorized: **NO** · Production Authorized: **NO** · Local: **VERIFIED**)* |
| **Sole Remaining Blocker** | **`RBAC-BUG-022` — `BLOCKED — DBA migration lineage reconciliation`** |
| **Phase 1 Forensics on `c2c3d4e5f6a7`** | **0 matches** across all **289** workspace Alembic files (`Inhyma_ERP` 194, `Yinglima_ERP` 81, `ERP_Main` 14), all **32** Git branches, `stash@{0}`, and full `git log --all` (never deleted/renamed in local Git). Observed on `Inhyma_ERP`'s Supabase project **`kkqxkgdrmvnnvptpjpmi`** (isolated from `Yinglima_ERP` `mpvzjzunkiqchhhvxrza` and `ERP_Main` `dwdqigpvkciolblcddcf`); authored/applied externally outside this repository clone. |
| **Local Repository Head** | `z9z6f7a8b9c0` (single linear head across 194 revisions: `z9y3c4d5e6f7 -> z9z4d5e6f7a8 -> z9z5e6f7a8b9 -> z9z6f7a8b9c0`) |
| **Baseline Snapshot Provenance (Non-Universal Reference Only)** | Read-only snapshot `live_rbac_discovery.json` captured **`2026-12-02 13:11:40 IST`** from `.env`'s `DIRECT_URL` (live/staging Supabase PostgreSQL). **All counts cited from this snapshot are point-in-time observations for that snapshot only — NOT universal production expectations.** |
| **Authoritative Deprecated Permission Set** | **31 codes** (exact 1:1 match across `app/rbac/repository.py:34–70`, `frontend/src/lib/permissionLabels.ts:392–425`, `DBA_RBAC_PREFLIGHT_READONLY.sql` Queries `3A`/`3B`/`4A`, and `DBA_RBAC_CUTOVER_PROPOSED_NOT_EXECUTED.sql` Steps `1A`/`1B`/`VERIFY_1`/`VERIFY_2`) |
| **Permanent Cutover Backup Tables (Pre-Mutation)** | `public._rbac_cutover_backup_role_permissions_20261202` and `public._rbac_cutover_backup_user_permissions_20261202` (created inside cutover Section 0 before any `DELETE`/`INSERT`; never session-scoped `TEMP` tables) |
| **Separate Pre-Existing Non-RBAC Issue** | `organizations.logo_data` exists in SQLAlchemy ORM (`app/organizations/models.py`) but is not created by any Alembic migration (causes separate `test_migrations_match_models.py` parity failure; **not** part of RBAC changes; checked read-only in Preflight `1C`) |
| **Static SQL Corrections Applied (`AUDIT-FIND-002`–`007`)** | All 6 static SQL/handoff defects caught by `RBAC_FINAL_DELIVERY_AUDIT.md` have been corrected statically in `DBA_RBAC_CUTOVER_PROPOSED_NOT_EXECUTED.sql`, `DBA_RBAC_PREFLIGHT_READONLY.sql`, this handoff, and `DBA_RBAC_CUTOVER_PACKAGE.md` (see [`RBAC_DBA_SQL_CORRECTION_REPORT.md`](file:///c:/Users/om/Downloads/ERP%20(2)%20(1)/ERP/RBAC_DBA_SQL_CORRECTION_REPORT.md)). **Still NOT EXECUTED on any database.** |
| **Companion Files** | [DBA_RBAC_PREFLIGHT_READONLY.sql](file:///c:/Users/om/Downloads/ERP%20(2)%20(1)/ERP/DBA_RBAC_PREFLIGHT_READONLY.sql) · [DBA_RBAC_CUTOVER_PROPOSED_NOT_EXECUTED.sql](file:///c:/Users/om/Downloads/ERP%20(2)%20(1)/ERP/DBA_RBAC_CUTOVER_PROPOSED_NOT_EXECUTED.sql) · [DBA_RBAC_CUTOVER_PACKAGE.md](file:///c:/Users/om/Downloads/ERP%20(2)%20(1)/ERP/DBA_RBAC_CUTOVER_PACKAGE.md) · [RBAC_DBA_SQL_CORRECTION_REPORT.md](file:///c:/Users/om/Downloads/ERP%20(2)%20(1)/ERP/RBAC_DBA_SQL_CORRECTION_REPORT.md) · [RBAC_PRODUCTION_RISK_ASSESSMENT.md](file:///c:/Users/om/Downloads/ERP%20(2)%20(1)/ERP/RBAC_PRODUCTION_RISK_ASSESSMENT.md) |

**Hard Lineage Rule (Non-Negotiable):**  
Revision **`c2c3d4e5f6a7` remains `BLOCKED` until its authoring commit/repository and exact schema diff are proven**. Do **NOT** run `alembic upgrade head`, do **NOT** invent a replacement revision, and do **NOT** use `alembic stamp` as a shortcut without verified schema lineage and explicit written approval from both Engineering Lead and DBA Lead.

> [!CAUTION]
> **CRITICAL OPERATIONAL HAZARD — DO NOT START `Inhyma_ERP/backend/server.py` (WITHOUT `--skip-migrate`) AGAINST STAGING OR PRODUCTION WHILE `alembic_version = c2c3d4e5f6a7`!**  
> Static inspection of `Inhyma_ERP/backend/server.py:213–214` and `Inhyma_ERP/backend/scripts/reconcile_alembic_version.py:105–119` revealed that startup runs Runbook RB-03 auto-recovery automatically before `alembic upgrade heads`. When an unknown revision (`c2c3d4e5f6a7`) is detected, `reconcile_alembic_version.py` **unconditionally executes `DELETE FROM alembic_version; INSERT INTO alembic_version VALUES ('z9z6f7a8b9c0')`**, falsely marking the database at head **WITHOUT applying `z9z4d5e6f7a8` (`task_assignment_history`), `z9z5e6f7a8b9` (`feed_media`), or `z9z6f7a8b9c0` (`hrms_locations.allowed_hrms_modules` + 3 new permissions)**!  
> **Required DBA / Release Protection:** Deploy/start new application code ONLY AFTER migration lineage is manually reconciled and verified by DBA, or start strictly with `--skip-migrate` during pre-cutover diagnostics. (`GATE 0C`/`0D`/`0E` in `DBA_RBAC_CUTOVER_PROPOSED_NOT_EXECUTED.sql` will also abort if `reconcile_alembic_version.py` silently forged `z9z6f7a8b9c0` without creating the required tables/columns/permissions.)

---

## 1B. Phase 2 — Exact DBA Evidence Request & Migration Tail Checksums (Required to Unblock `RBAC-BUG-022`)

Because `c2c3d4e5f6a7` does not exist in any local repository branch or Git history, the **DBA Lead + Engineering/Release Lead** must collect and sign off on ALL 7 items below on a **staging clone of production** before any lineage change is approved:

1. **Actual `alembic_version` Rows & All Heads:** Output of Preflight `1A_ALEMBIC_VERSION` confirming exact row count and revision string(s).
2. **Authoring Source of `c2c3d4e5f6a7`:** Locate the external repository, unmerged branch, developer clone, Render/CI build artifact, or manual SQL log that authored `c2c3d4e5f6a7`, including its `down_revision` and full `upgrade()` DDL.
3. **Migration Files & SHA-256 Checksum Comparison:** Compare deployed server migration files against the local `Inhyma_ERP/backend/alembic/versions/` tail below (confirming zero tampered/divergent files):

| Local Migration File | Size (Bytes) | SHA-256 Checksum |
|---|---:|---|
| `z9w1a2b3c4d5_replace_report_view_with_reorder_permissions.py` | 6,131 | `0b9bad2bda429fe690d7c6531a06bf59396c9d10f8fe5aca0838a031bd1edd26` |
| `z9x2b3c4d5e6_add_stock_transactions_permissions.py` | 5,458 | `7d72f8c5111a47f1832c004bf3a7898777d84aa4aa8b73721dacc472c6cb30ec` |
| `z9y3c4d5e6f7_add_reports_granular_permissions.py` | 8,426 | `21765ad6f9043baf04104f66eda45b35c0e43dc4d48b1f4222eac6a11718063b` |
| `z9z4d5e6f7a8_add_task_assignment_history.py` | 7,372 | `7cfa93b7b34a43fabba5efbddb30bb44291dc384369cf8132dbe96680ae92d78` |
| `z9z5e6f7a8b9_add_feed_media_table.py` | 4,090 | `3c37f7dae88b53c95553709ba197375ed900a06ad1e70c1dd9691a23e0bf6683` |
| `z9z6f7a8b9c0_add_location_allowed_hrms_modules.py` | 3,546 | `de9c21fb24a891af8e7029058360d0b3da08910814423ebf896606994e068972` |

4. **Schema-to-Migration Consistency Diff:** Capture `pg_dump --schema-only --no-owner --no-acl` of the staging clone and diff it against a clean local PostgreSQL 18 schema built at `z9y3c4d5e6f7` and `z9z4d5e6f7a8` to prove every table, column, constraint, and index delta.
5. **Required Tables, Columns, Constraints & Indexes:** Output of Preflight `1B`, `1C`, `1D`, `1E` plus `\d+ role_permissions`, `\d+ user_permissions`, `\d+ hrms_locations` (confirming unique indexes on `(role_id, permission_id)` & `(user_id, permission_id)` and checking triggers/Supabase RLS policies).
6. **Manual / Omitted Migrations Check:** Explicitly list any tables/columns present in staging that are missing from local migrations (including confirming `organizations.logo_data` status) or local migrations omitted from staging (such as `feed_media` and possibly `task_assignment_history`).
7. **Target Deployment Identity Verification:** Output of Preflight `1F_TARGET_DEPLOYMENT_IDENTITY` confirming database name, `public.organizations.company_name`, user counts, and Supabase project ref (`kkqxkgdrmvnnvptpjpmi` for Inhyma ERP — NOT Yinglima ERP or ERP_Main).

---

## 2. Step 1 — Exact Read-Only Preflight SQL (18 Strictly `SELECT` / `WITH` Queries)

Run [`DBA_RBAC_PREFLIGHT_READONLY.sql`](file:///c:/Users/om/Downloads/ERP%20(2)%20(1)/ERP/DBA_RBAC_PREFLIGHT_READONLY.sql) (**18 strictly read-only statements** across sections `1A`–`1F`, `2A`–`2C`, `3A`–`3B`, `4A`–`4B`, `5A`–`5B`, `6A`–`6B`, `7A`; zero DDL/DML) against a **staging clone of production first**:

```bash
psql "$STAGING_DIRECT_URL" \
  -v ON_ERROR_STOP=1 \
  -f "DBA_RBAC_PREFLIGHT_READONLY.sql" \
  > "preflight_staging_$(date +%Y%m%d_%H%M%S).txt"
```

---

## 3. Preflight Reference Outputs, Investigation Triggers & DBA Decision Matrix (`1A` – `7A`)

> **Important Provenance Note (`AUDIT-FIND-004`):** Any numeric count below labeled *"Snapshot Baseline"* comes strictly from the read-only discovery snapshot `live_rbac_discovery.json` captured **`2026-12-02 13:11:40 IST`** against `.env`'s `DIRECT_URL` (live/staging Supabase PostgreSQL). **Do NOT treat snapshot counts as universal production expectations** — live staging/production may differ if roles, users, or overrides changed after `2026-12-02 13:11:40 IST`. Any deviation from expected invariants or unexplained count drift triggers DBA investigation.

| Query ID | Reference Output (From `2026-12-02 13:11:40 IST` `.env` Snapshot or Schema Invariant) | Required DBA Action | Mandatory `STOP` / Investigation Trigger |
|---|---|---|---|
| **`1A_ALEMBIC_VERSION`** | Snapshot baseline: `alembic_version_row_count = 1`, `version_num = c2c3d4e5f6a7`. Target post-lineage state before cutover SQL: `row_count = 1`, `version_num = z9z6f7a8b9c0`. | Confirms `RBAC-BUG-022` blocker. Keep cutover **BLOCKED** until Engineering proves origin of `c2c3d4e5f6a7` and produces a full `pg_dump --schema-only` diff. | **STOP** if `alembic_version_row_count = 0`, `> 1` (split heads), or any unknown revision without proven lineage. |
| **`1B_KEY_TABLES_PRESENT`** | Schema invariant: `roles`, `permissions`, `role_permissions`, `user_roles`, `user_permissions`, `hrms_locations`, `hrms_employee_locations`, `organizations` = `t`. Prior read-only test observed `feed_media = f`; `task_assignment_history` is currently **UNVERIFIED** on live/staging. | Record exact `t`/`f` presence for `task_assignment_history` (`z9z4d5e6f7a8`) and `feed_media` (`z9z5e6f7a8b9`) to support Engineering's lineage proof. | **STOP & INVESTIGATE** if any core RBAC/HRMS table is `f`, or if `feed_media = t` while `alembic_version = c2c3d4e5f6a7` (indicates manual/divergent DDL). |
| **`1C_KEY_COLUMNS_PRESENT`** | Schema invariant pre-`z9z6f7a8b9c0`: `hrms_locations.allowed_hrms_modules` = `NULL` (absent); `role_permissions(id, role_id, permission_id, granted_at)` & `user_permissions(id, user_id, permission_id, is_granted, granted_at, granted_by)` present with matching types (`uuid`, `timestamp with time zone`, `boolean`). `organizations.logo_data` recorded separately. | Confirm RBAC column names/types match `DBA_RBAC_CUTOVER_PROPOSED_NOT_EXECUTED.sql`. Log `organizations.logo_data` separately as a pre-existing non-RBAC finding. | **STOP & INVESTIGATE** if any `role_permissions` or `user_permissions` column is missing or differently typed, or if `allowed_hrms_modules` already exists as a non-JSON type. |
| **`1D_MARKER_PERMISSIONS_PRESENT`** | Snapshot baseline (`2026-12-02 13:11:40 IST`): `reorder.view`, `stock_transactions.view`, `deleted_orders.view`, `financial_planning.view`, `general_reports.view` = `t`; `report.view`, `crm.leads.create`, `crm.leads.update`, `hrms.assets.own_view` = `f`. | Confirms permissions through `z9y3c4d5e6f7` exist and `z9z6f7a8b9c0` permissions are pending. | **STOP & INVESTIGATE** if any `z9w1..z9y3` marker is `f` (database is behind `z9y3c4d5e6f7`). |
| **`1E_PG_RUNTIME_AND_SAFETY_CHECKS`** | Schema invariant required for cutover: `server_version_num >= 130000`, `has_gen_random_uuid = t`, `backup_rp_exists = f`, `backup_up_exists = f`, `external_fk_referencing_rp_or_up = 0`. | Confirms `gen_random_uuid()` works, permanent backup table names are free, and no external FK blocks logical data rollback. | **STOP** if `has_gen_random_uuid = f`, either backup table already exists (`t`), or `external_fk_referencing_rp_or_up > 0` (logical `DELETE`/`INSERT` rollback cannot be used; full `pg_restore` required). |
| **`1F_TARGET_DEPLOYMENT_IDENTITY`** | Expected: Inhyma ERP organization profile (`organizations.company_name`) on Inhyma Supabase project `kkqxkgdrmvnnvptpjpmi` (NOT Yinglima `mpvzjzunkiqchhhvxrza` or ERP_Main `dwdqigpvkciolblcddcf`). | Confirms the target database belongs to the intended Inhyma ERP deployment before any staging action. | **STOP IMMEDIATELY** if `organization_names` or user counts indicate Yinglima ERP, ERP_Main, or an unintended environment. |
| **`2A_ROLES_SUMMARY`** | Snapshot baseline (`2026-12-02 13:11:40 IST`): 4 roles (`super_admin`, `technician`, `user`, `Test`). Target staging/production may have additional roles. | Record baseline role inventory for post-cutover diff. | Investigate any unexpected high-privilege or soft-deleted role with active users. |
| **`2B_DEFAULT_USER_ROLE_PERMS`** | Snapshot baseline (`2026-12-02 13:11:40 IST`): 4 codes (`company.view`, `district.view`, `feed.interact`, `feed.view`); `user.view` & `position.view` absent. | Cutover `2A` defensively removes `user.view`/`position.view` if present; `2B` adds 4 employee task baseline codes (`task.view/create/assign/escalate`). | Investigate if `user` role holds unexpected admin/HRMS/CRM permissions in target environment. |
| **`2C_LEGACY_ADMIN_ROLE_HOLDERS`** | Snapshot baseline (`2026-12-02 13:11:40 IST`): `0` rows (no `admin` role in snapshot). | If `0` rows, no legacy `admin` transition required. | **ESCALATE to Product Owner** if `> 0` active users hold a role named `admin` (`RBAC-BUG-005` retired legacy `admin` Super Admin equivalence). |
| **`3A_DEPRECATED_ROLE_GRANTS`** | Snapshot baseline (`2026-12-02 13:11:40 IST`, `.env` Supabase): **3 rows** on `super_admin` (`cargo_overview.export`, `financial_planning.cleared.view`, `task.organization_view` — `1` row each across the authoritative 31-code set). *Not a universal production constant; live staging/production may have `>= 0` rows.* | Verify every returned code is in the 31-code deprecated set; Cutover Step `1A` revokes all returned rows so `VERIFY_1 = 0`. | **INVESTIGATE** if non-`super_admin` roles hold deprecated grants or if count differs unexpectedly from the `2026-12-02 13:11:40 IST` snapshot — confirm no active workflow depends on those grants before proceeding. |
| **`3B_DEPRECATED_USER_OVERRIDES`** | Snapshot baseline (`2026-12-02 13:11:40 IST`): **1 row** (`rupesh.inhyma` -> `task.organization_view`, `is_granted = t`). *Not universal; staging/production may differ.* | Cutover Step `1B` revokes all returned rows (across all 31 deprecated codes) so `VERIFY_2 = 0`. | **INVESTIGATE** if additional users or `is_granted = f` deprecated overrides appear. |
| **`4A_USER_OVERRIDE_CLASSIFICATION`** | Snapshot baseline (`2026-12-02 13:11:40 IST`) for `rupesh.inhyma` (`418` total grants, `0` denies): `DEPRECATED_SAFE_REVOKE = 1`, `REDUNDANT_COVERED_BY_CURRENT_ROLE = 2`, `REDUNDANT_COVERED_BY_EMPLOYEE_BASELINE = 4`, `HIGH_PRIVILEGE_REVIEW_REQUIRED = 77`, `OPERATIONAL_REQUIRED_UNTIL_ROLE_MIGRATION = 334`. *Snapshot observation only.* | Phase 1 safe cutover removes **only** deprecated + active-role-redundant grants (`7` rows in snapshot; `0` net permission loss). Retain operational & high-privilege grants until Product Owner signs off on Phase 2 role migration. | **STOP** if unexpected users hold large direct-override sets or if anyone proposes bulk-deleting overrides without an approved replacement role first. |
| **`4B_CONFLICTING_OR_DENY_OVERRIDES`** | Snapshot baseline (`2026-12-02 13:11:40 IST`): `0` rows. | Any returned `is_granted = FALSE` row **MUST be preserved** (Cutover Steps `3A` and `4B` never delete or overwrite `is_granted = FALSE`). | Investigate any explicit `DENY` on `crm.leads.create`/`update` or `task.*` so Product Owner confirms intended restriction. |
| **`5A_CRM_ROLES_AND_GRANTS`** | Snapshot baseline (`2026-12-02 13:11:40 IST`): `0` rows (`Sales`/`Sales Manager` absent in snapshot). Staging/production may have `Sales`/`Sales Manager` with `has_leads_view = t`, `create/update = f`. | Cutover Step `4A` grants `crm.leads.create` + `crm.leads.update` to active `Sales` / `Sales Manager` roles (excluding read-only roles). | **ESCALATE** if active sales roles use different custom names (e.g., `BDM`, `Field Sales`) so Step `4A` is updated before approval. |
| **`5B_USERS_WITH_DIRECT_CRM_LEADS_OVERRIDES`** | Snapshot baseline (`2026-12-02 13:11:40 IST`): `rupesh.inhyma` (`is_active = t`, `deleted_at = NULL`, `direct_view = t`, `direct_manage = t`). | Cutover Step `4B` adds `crm.leads.create` + `crm.leads.update` strictly for active, non-deleted users with direct `crm.leads.manage` GRANT (never overwriting an explicit `DENY`). | **ESCALATE to Product Owner** for any active user with `direct_view = t` AND `direct_manage = f` (confirm Read-Only vs. Sales write intent). |
| **`6A_OFFICE_LOCATIONS_INVENTORY`** | Environment-specific list of active `hrms_locations` & assigned employee counts. | Share with HR/Product Owner to decide which locations (if any) need explicit `allowed_hrms_modules` allowlists via HRMS Setup UI after migration. | Investigate inactive/deleted locations that still hold employee assignments. |
| **`6B_EMPLOYEES_WITHOUT_LOCATION_COUNT`** | Environment-specific count of active users with no active location assignment. | Informational for HR; unassigned employees safely see default self-service modules only. | None (informational). |
| **`7A_INACTIVE_OR_EXPIRED_ROLE_ASSIGNMENTS`** | Environment-specific list of inactive/expired `user_roles` rows. | Runtime code already excludes inactive/expired links (`RBAC-SC-026`); housekeeping review only. | **STOP & INVESTIGATE** if an active system administrator has an expired `super_admin` link. |

---

## 4. Mandatory Approvals Required Before Any Staging / Production Write

Do **NOT** execute any migration lineage action, `alembic upgrade head`, or `DBA_RBAC_CUTOVER_PROPOSED_NOT_EXECUTED.sql` (`COMMIT;`) until **all 3 approvals** are signed:

| # | Approver Role | Required Evidence & Written Sign-Off | Status |
|---|---|---|---|
| **1** | **Engineering / Release Lead** | Written lineage report proving the origin and exact DDL of `c2c3d4e5f6a7`, full `pg_dump --schema-only` diff against local repository revisions, and formal approval of the reconciliation method (bridge migration vs. verified alignment — **never blind `alembic stamp`**). | `[ ] Pending` |
| **2** | **DBA Lead** | Verified `DBA_RBAC_PREFLIGHT_READONLY.sql` capture (`1A`–`7A`), verified `pg_dump --format=custom` backup (`pg_restore --list`), and reviewed staging `ROLLBACK;` dry-run output of `DBA_RBAC_CUTOVER_PROPOSED_NOT_EXECUTED.sql` (`GATE 0` PASS + `0A`/`0B` backup counts + `1A`–`4B` deltas + `VERIFY_1`–`VERIFY_5`). | `[ ] Pending` |
| **3** | **Product Owner / HR Lead** | (a) Approved Phase 1 safe cleanup (deprecated + active-role-redundant overrides only); (b) separate written role-mapping approval before any optional Phase 2 (`Step 3B`) override retirement on `rupesh.inhyma`; (c) confirmed any custom Sales role names needing `crm.leads.create`/`update`; (d) approved list of office locations (if any) for restricted `allowed_hrms_modules`. | `[ ] Pending` |

---

## 5. Ordered Staging-First Execution Procedure (After Approvals Only — NOT EXECUTED)

1. **Read-Only Preflight (Staging Clone First):** Run `DBA_RBAC_PREFLIGHT_READONLY.sql`, inspect every query (`1A`–`7A`) against Section 3, and attach output to the change ticket.
2. **Full Point-in-Time Backup (Mandatory Before Any Write):**
   ```bash
   pg_dump "$STAGING_DIRECT_URL" --format=custom --no-owner --no-acl \
     -f "inhyma_staging_pre_rbac_cutover_$(date +%Y%m%d_%H%M%S).dump"
   # Immediately verify archive readability:
   pg_restore --list "inhyma_staging_pre_rbac_cutover_<TIMESTAMP>.dump" | head -n 30
   ```
3. **Migration Lineage Resolution (`RBAC-BUG-022` — BLOCKED Until Approval #1):**
   - **Do NOT guess a revision or blindly run `alembic stamp`.**
   - Engineering Lead + DBA Lead trace `c2c3d4e5f6a7`, compare full schema dump (`pg_dump --schema-only`) of staging against local repository revisions, and reconcile via the approved lineage plan (either authoring a verified bridge migration from `c2c3d4e5f6a7` or aligning to a **proven-identical** base revision under written Approval #1 + #2), then apply migrations through `z9z6f7a8b9c0` (`alembic current` must show a single row: `z9z6f7a8b9c0 (head)`).
4. **Dry-Run Cutover SQL (`ROLLBACK;` Default — Zero Persisted Changes):**
   ```bash
   psql "$STAGING_DIRECT_URL" -v ON_ERROR_STOP=1 \
     -f "DBA_RBAC_CUTOVER_PROPOSED_NOT_EXECUTED.sql" \
     > "cutover_dryrun_rollback_$(date +%Y%m%d_%H%M%S).txt"
   ```
   - Confirm `GATE 0 PASSED` (`0A`–`0F`), `0A_BACKUP_ROLE_PERMISSIONS_CAPTURED` & `0B_BACKUP_USER_PERMISSIONS_CAPTURED` counts match preflight totals, `VERIFY_1 = 0`, `VERIFY_2 = 0`, `VERIFY_3` shows `disallowed_count = 0` & `task_baseline_count = 4`, `VERIFY_4` confirms zero accidental wipe of `rupesh.inhyma` operational grants, and `VERIFY_5` shows `has_create = t, has_update = t` for every matching Sales role.
5. **Approved Staging Cutover (`COMMIT;`):**
   - Copy `DBA_RBAC_CUTOVER_PROPOSED_NOT_EXECUTED.sql` to an approved execution copy, change ONLY the final `ROLLBACK;` to `COMMIT;`, execute with `-v ON_ERROR_STOP=1`, and archive stdout.
   - Note: Section 0 of the script automatically creates and commits the permanent pre-mutation backup tables **`public._rbac_cutover_backup_role_permissions_20261202`** and **`public._rbac_cutover_backup_user_permissions_20261202`** BEFORE executing any `DELETE` or `INSERT`.
6. **Mandatory Staging Application Smoke Tests (Required Before `STAGING VERIFIED`):**
   - Verify live on staging across all 7 required personas documented in [`RBAC_PRODUCTION_RISK_ASSESSMENT.md`](file:///c:/Users/om/Downloads/ERP%20(2)%20(1)/ERP/RBAC_PRODUCTION_RISK_ASSESSMENT.md) Section 7, plus rehearse rollback on the staging clone.
7. **Production Promotion:** Only after Staging Verification is signed off as **PASS**, repeat Steps 1–6 against Production in an approved maintenance window.

---

## 6. Exact Rollback Instructions (Logical Data vs. Schema vs. Full Point-in-Time Restore)

Choose the exact rollback tier required for the failure scope. **Do NOT confuse logical data rollback with full point-in-time restore:**

| Rollback Tier | What It Restores | What It Does **NOT** Restore | Prerequisites |
|---|---|---|---|
| **6A. Logical Data Rollback** | Restores `public.role_permissions` and `public.user_permissions` rows to exact pre-cutover state from permanent tables `public._rbac_cutover_backup_*_20261202`. | Does **NOT** drop `hrms_locations.allowed_hrms_modules`, does **NOT** remove rows inserted into `permissions` by `z9z6f7a8b9c0`, and does **NOT** revert `alembic_version`. | Cutover committed Section 0 permanent backup tables AND Preflight `1E` confirmed `external_fk_referencing_rp_or_up = 0`. |
| **6B. Schema-Only Rollback** | Drops `hrms_locations.allowed_hrms_modules` via `alembic downgrade z9z5e6f7a8b9`. | Does **NOT** revert `role_permissions`/`user_permissions` mutations and does **NOT** revert `alembic_version` back to `c2c3d4e5f6a7`. | Application code rolled back first (current code selects `allowed_hrms_modules`). |
| **6C. Full Point-in-Time Database Restore** | **Everything:** schema, `alembic_version`, `permissions`, `role_permissions`, `user_permissions`, `hrms_locations`, and all application tables restored cleanly to exact pre-cutover snapshot. | Nothing — complete database state revert (any writes occurring after backup timestamp are lost, so run during maintenance window). | Verified `pg_dump --format=custom` archive from Step 2; application stopped / maintenance mode enabled. |

### 6A. Logical Data Rollback SQL (Permanent Backup Tables Created in Cutover Section 0)

*Run ONLY if `external_fk_referencing_rp_or_up = 0` was confirmed in Preflight `1E` and `public._rbac_cutover_backup_*_20261202` tables exist. Leave `ROLLBACK;` until verification counts match, then switch to `COMMIT;`.*

```sql
BEGIN;

-- Guard: confirm permanent backup tables exist before deleting live rows
DO $$
BEGIN
    IF to_regclass('public._rbac_cutover_backup_role_permissions_20261202') IS NULL
       OR to_regclass('public._rbac_cutover_backup_user_permissions_20261202') IS NULL THEN
        RAISE EXCEPTION 'ABORTED: Permanent backup tables _rbac_cutover_backup_*_20261202 not found. Use Section 6C pg_restore instead.';
    END IF;
END $$;

DELETE FROM public.role_permissions;
INSERT INTO public.role_permissions (id, role_id, permission_id, granted_at)
SELECT id, role_id, permission_id, granted_at
FROM public._rbac_cutover_backup_role_permissions_20261202;

DELETE FROM public.user_permissions;
INSERT INTO public.user_permissions (id, user_id, permission_id, is_granted, granted_at, granted_by)
SELECT id, user_id, permission_id, is_granted, granted_at, granted_by
FROM public._rbac_cutover_backup_user_permissions_20261202;

-- Verify restored counts match backup tables identically before committing
SELECT 'RESTORE_CHECK_ROLE_PERMS' AS check_name,
       (SELECT COUNT(*) FROM public.role_permissions) AS live_count,
       (SELECT COUNT(*) FROM public._rbac_cutover_backup_role_permissions_20261202) AS backup_count
UNION ALL
SELECT 'RESTORE_CHECK_USER_PERMS' AS check_name,
       (SELECT COUNT(*) FROM public.user_permissions) AS live_count,
       (SELECT COUNT(*) FROM public._rbac_cutover_backup_user_permissions_20261202) AS backup_count;

-- Change ROLLBACK; to COMMIT; ONLY after confirming live_count = backup_count for both tables
ROLLBACK;
```

### 6B. Schema-Only Rollback (`z9z6f7a8b9c0` -> `z9z5e6f7a8b9`)

```bash
# Stop updated app version first so queries do not reference allowed_hrms_modules
alembic downgrade z9z5e6f7a8b9
alembic current
# Expected: z9z5e6f7a8b9
```

### 6C. Full Point-in-Time Database Restore (Complete Clean Recovery)

```bash
# Maintenance mode / application stopped:
pg_restore --clean --if-exists --no-owner --no-acl \
  -d "$TARGET_DIRECT_URL" \
  "inhyma_staging_pre_rbac_cutover_<TIMESTAMP>.dump"

# Post-restore verification:
psql "$TARGET_DIRECT_URL" -c "SELECT COUNT(*) AS rev_rows, MIN(version_num) AS version_num FROM public.alembic_version;"
psql "$TARGET_DIRECT_URL" -c "SELECT COUNT(*) AS permissions FROM public.permissions; SELECT COUNT(*) AS role_perms FROM public.role_permissions; SELECT COUNT(*) AS user_overrides FROM public.user_permissions;"
```
