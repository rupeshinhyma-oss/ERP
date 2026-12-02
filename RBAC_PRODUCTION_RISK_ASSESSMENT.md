# Inhyma ERP — Production Risk Assessment (`RBAC-BUG-022`)

**Date:** 2026-12-02  
**Bug Reference:** `RBAC-BUG-022` — **`BLOCKED — DBA migration lineage reconciliation`**  
**Current Verification Status:** Local = **PASS** (`23/24` fixed) | Staging = **NOT EXECUTED** | Production = **NOT VERIFIED / NOT READY**  
**Important Scope Statement:** This assessment makes **no unverified claims** of an active security breach, data exposure incident, production outage, or active privilege escalation. Every risk below is separated strictly into **Confirmed Facts** vs. **Unverified Unknowns** vs. **Potential Risks**.

---

## 1. What Is Confirmed (Evidence-Backed)

1. **Application Code Status (Local Only):**
   - All **23 application code RBAC defects** (`RBAC-BUG-001`–`021`, `023`, `024`) plus the `PUT /hrms/expenses/{id}` location tampering fix are verified locally on an isolated **PostgreSQL 18.6** database (`35/35` main scenarios PASS, `5/5` additional closure tests covering 7 gaps PASS, `98/98` backend tests PASS, `24/24` frontend tests PASS, `0` TypeScript errors, `37/37` final screenshots verified).
2. **Alembic Lineage Mismatch (Confirmed Read-Only):**
   - `.env`'s `DIRECT_URL` (live/staging Supabase PostgreSQL) reported `alembic_version = c2c3d4e5f6a7`.
   - Exhaustive search of all **194** Alembic files in `Inhyma_ERP/backend/alembic/versions/`, all **81** Alembic files in `Yinglima_ERP/backend/alembic/versions/`, and full local `git log --all -S c2c3d4e5f6a7` returned **0 matches**.
   - Local repository head is `z9z6f7a8b9c0` (single linear head: `z9y3c4d5e6f7 -> z9z4d5e6f7a8 -> z9z5e6f7a8b9 -> z9z6f7a8b9c0`).
3. **Observed Live Schema & RBAC State (From Read-Only Snapshot `live_rbac_discovery.json` & Prior Read-Only Test):**
   - Permissions table holds `459` rows, including permissions seeded through `z9y3c4d5e6f7` (`reorder.view`, `stock_transactions.view`, `deleted_orders.view`, `financial_planning.view`, `general_reports.view`) and excluding `report.view` (`False`), while missing the 3 new permissions from `z9z6f7a8b9c0` (`crm.leads.create`, `crm.leads.update`, `hrms.assets.own_view`).
   - Table `feed_media` (created in local `z9z5e6f7a8b9`) was confirmed missing in that database during prior read-only test execution (`test_feed_interact_rbac_remediation.py`).
   - Live roles in snapshot: `4` roles (`super_admin`, `technician`, `user`, `Test`); `user` role holds `4` permissions (`company.view`, `district.view`, `feed.interact`, `feed.view`); `super_admin` holds `3` deprecated permission rows (`cargo_overview.export`, `financial_planning.cleared.view`, `task.organization_view`).
   - User `rupesh.inhyma` holds active roles `technician` (0 perms) + `user` (4 perms) plus **418 direct `user_permissions` grants** (`0` denies): `1` deprecated (`task.organization_view`), `2` redundant with live `user` role, `4` redundant with employee task baseline, `77` high-privilege admin/delete/manage grants, and `334` operational/baseline grants (`19` seed-`user` + `315` operational).
4. **Separate Pre-Existing Non-RBAC Issue (Confirmed Locally):**
   - `tests/test_migrations_match_models.py` fails solely on pre-existing missing column `organizations.logo_data` (`test_single_migration_head` passes; `0` missing tables and `0` missing RBAC/HRMS/CRM/Tasks/Feed columns).
5. **Proposed Cutover SQL Technical Defects (Confirmed by Static Schema Review in Task 3):**
   - `DBA_RBAC_CUTOVER_PROPOSED_NOT_EXECUTED.sql` was **NOT** executed and **MUST NOT** be executed in its current form because Steps `2B`, `4A`, and `4B` have verified `INSERT` column mismatches against the PostgreSQL schema (`role_permissions` requires non-null `id` and `granted_at`; `user_permissions` uses `granted_at`, not `created_at`/`updated_at`).

---

## 2. What Remains Unknown

1. **Origin and Exact DDL of `c2c3d4e5f6a7`:** Which repository, branch, developer, or service authored `c2c3d4e5f6a7`, and what exact tables, columns, indexes, constraints, or data mutations it applied to the live/staging database.
2. **Whether `task_assignment_history` (`z9z4d5e6f7a8`) and `organizations.logo_data` Exist in Live/Staging:** Not directly queried during this audit (blocked by strict read-only/no-DB-execution boundary; covered by Preflight Queries `1B` and `1C`).
3. **Current Live Production Roles, Users, and Locations Beyond the Prior Snapshot:** Whether additional roles (e.g., `Sales`, `Sales Manager`, custom `admin` roles), additional users with `crm.leads.view`-only grants, explicit `DENY` overrides (`is_granted = FALSE`), or office locations (`hrms_locations`) exist in production today that differed from or were added after the snapshot.
4. **Supabase / Production-Specific Database Objects:** Whether production PostgreSQL has custom Row-Level Security (RLS) policies, triggers, views, or foreign keys referencing `role_permissions`, `user_permissions`, or `hrms_locations`, and the exact PostgreSQL major version running on staging/production (`gen_random_uuid()` availability).
5. **Intended Business Role for `rupesh.inhyma`:** Whether the Product Owner intends `rupesh.inhyma` to retain administrative/delete permissions (`77` high-privilege direct grants) under a formal role or be scoped down to a technician/operational role.

---

## 3. Potential Authorization Risks (If Deployed Without Proper Cutover)

1. **Over-Privilege Persistence on Ad-Hoc Overrides (`rupesh.inhyma`):** Leaving 418 individual direct overrides (including 77 admin/delete/manage grants) bypasses clean role-based governance and makes auditability difficult. Conversely, **blindly deleting** all 418 overrides without first assigning an approved replacement role would cause an immediate operational lockout for `rupesh.inhyma`.
2. **Legitimate Salesperson Lockout (Post-`RBAC-BUG-004` Separation):** Because `crm.leads.view` is now strictly read-only in application code, any live salesperson or Sales Manager holding only `crm.leads.view` (without `crm.leads.create` / `crm.leads.update` / `crm.leads.manage`) would receive `HTTP 403` when creating or editing leads until the Sales permission transition is applied.
3. **Legacy `admin` Role Breakage (If Any Live User Holds `admin`):** Because `RBAC-BUG-005` retired legacy `admin` Super Admin equivalence, any live user relying solely on a role named `admin` (if one exists in production) would lose admin access unless migrated to `super_admin` or granted explicit permissions.
4. **Deprecated Permission Hygiene:** Deprecated grants (`task.organization_view`, `cargo_overview.export`, `financial_planning.cleared.view`) remain in DB tables until cleaned; while runtime code ignores deprecated codes via `DEPRECATED_PERMISSION_CODES`, database audits and direct SQL reports will continue showing stale grants until removed.
5. **Location-Based HRMS Enforcement Rollout Risk:** Existing locations default to `allowed_hrms_modules = NULL` (intentionally backward-compatible — does **not** broaden access beyond RBAC permissions, verified in Gap Test #6). However, misconfiguring a restrictive JSON allowlist on a production office location before HR approves per-site module requirements could hide legitimate modules from employees at that site.

---

## 4. Potential Migration & Deployment Risks

1. **Immediate Migration Failure (`alembic upgrade head`):** Attempting to deploy and run `alembic upgrade head` against a database at `c2c3d4e5f6a7` will **abort immediately** (`Can't locate revision identified by 'c2c3d4e5f6a7'`), blocking deployment.
2. **Application Runtime Failure If Code Deploys Before Schema Migration `z9z6f7a8b9c0`:** Deploying the updated backend code without first adding `hrms_locations.allowed_hrms_modules` will cause SQLAlchemy `SELECT` queries against `hrms_locations` (including `/auth/login`, `/auth/profile`, and HRMS endpoints) to fail with `UndefinedColumnError: column hrms_locations.allowed_hrms_modules does not exist`.
3. **Unsafe Stamping Without Schema Diff:** Running `alembic stamp` blindly without verifying what `c2c3d4e5f6a7` actually created could either skip required DDL (`task_assignment_history`, `feed_media`) or collide with already-existing tables/columns (`DuplicateTable` / `DuplicateColumn`) on `alembic upgrade head`.
4. **Proposed Cutover SQL Execution Failure (If Uncorrected):** Executing `DBA_RBAC_CUTOVER_PROPOSED_NOT_EXECUTED.sql` as currently written would fail on PostgreSQL at Steps `2B`/`4A` (`NotNullViolation` on `role_permissions.id`/`granted_at`) and Step `4B` (`UndefinedColumn` on `user_permissions.created_at`), and its session-scoped `TEMP TABLE` backups would disappear upon disconnect.

---

## 5. Has Current Production Impact Been Verified?

**NO — Current production impact has NOT been verified.**
- Production database and production application endpoints were **strictly untouched** in compliance with non-modification rules.
- Zero writes, zero staging/production smoke tests, and zero live production RBAC tests have been executed.
- All verification evidence to date is strictly **Local Verified** (isolated PostgreSQL 18.6 + local Chromium).

---

## 6. Evidence DBA Must Obtain Before Approving Staging Cutover

1. **Full Read-Only Preflight Capture:** Executed output of all 16 queries (`1A`–`7A`) from [`DBA_RBAC_PREFLIGHT_READONLY.sql`](file:///c:/Users/om/Downloads/ERP%20(2)%20(1)/ERP/DBA_RBAC_PREFLIGHT_READONLY.sql) on a **staging clone of production** (with Queries `3B` and `4A` verified against all 18 deprecated codes).
2. **Origin & Schema Diff of `c2c3d4e5f6a7`:** Written Engineering/Release Lead verification identifying the source of `c2c3d4e5f6a7` plus a `pg_dump --schema-only` comparison against an isolated local PostgreSQL database at `z9y3c4d5e6f7` / `z9z4d5e6f7a8` confirming zero uncaptured DDL drift.
3. **PostgreSQL Environment & Constraint Check:** Server version (`SELECT version();`), `\d+ role_permissions`, `\d+ user_permissions`, `\d+ hrms_locations`, and confirmation of zero unexpected foreign keys, triggers, or Supabase RLS conflicts.
4. **Verified Restorable Backup:** Completed `pg_dump --format=custom` archive verified via `pg_restore --list`.
5. **Corrected Cutover SQL Dry-Run (`ROLLBACK;`):** Revised version of `DBA_RBAC_CUTOVER_PROPOSED_NOT_EXECUTED.sql` fixing `AUDIT-FIND-002` through `AUDIT-FIND-007`, executed on the staging clone ending in `ROLLBACK;`, with `GATE 0` PASS and `VERIFY_1`–`VERIFY_5` matching expected deltas (`3` deprecated grants removed from `super_admin`, `1` from `rupesh.inhyma`, `0` deprecated remaining, `user` role `0` `user.view` + `4` task baseline, `rupesh.inhyma` active operational grants preserved).
6. **Three Signed Approvals:** Engineering/Release Lead (lineage), DBA Lead (backup + preflight + dry-run), and Product Owner/HR (`rupesh.inhyma` role decision, Sales role names, and office location `allowed_hrms_modules` plan).

---

## 7. Staging Tests That Must Pass Before Production Approval

Only after staging migration (`alembic current = z9z6f7a8b9c0 (head)`) and approved staging cutover (`COMMIT;`) succeed, ALL of the following live staging verification checks must **PASS** before production sign-off:

1. **Ordinary Employee (`user`):** Logs in cleanly; `/auth/profile` returns accurate `hrms_effective_modules`; can create, cross-department assign, and escalate tasks; sees peer-assigned tasks; cannot see unrelated tasks (`403`); cannot delete or bulk-delete tasks (`403`); blocked (`403`) on Users, RBAC, CRM, Site Visits/GPS, Assets, Payroll Preview, and HRMS Setup.
2. **Location-Restricted Employee & Tampering Check:** Assigned to a location with restricted `allowed_hrms_modules`; UI and API enforce exact intersection; reassigning location updates access immediately on `/auth/profile` and fresh login; forged `location_id`/`branch_id` (including `POST /hrms/expenses`, `PUT /hrms/expenses/{id}`, `GET /hrms/assets`) returns `403`; new location with `NULL` `allowed_hrms_modules` never broadens access.
3. **`rupesh.inhyma` Continuity Check:** Confirms uninterrupted login and operational workflows matching Product Owner sign-off (zero accidental lockout).
4. **CRM Salesperson, Standalone Sales Manager & CRM Read-Only:** Salesperson creates/updates own leads (`200`/`201`) and is blocked (`403`) on peer leads; standalone Sales Manager views team leads without admin access; CRM Read-Only views leads & pipelines (`200`) with write/import actions blocked (`403`).
5. **Department Manager & Explicit `DENY`:** Department Manager views cross-department tasks (read-only on foreign tasks); explicit `DENY` overrides both role grants and location eligibility (`403`).
6. **Payroll Separation & HRMS Setup / Location Manager:** Payroll Configurator cannot approve (`403`); Payroll Approver cannot configure/preview (`403`); HR without Setup is blocked (`403`) on Setup routes; non-HR Location Assignment Manager manages assignments (`200`) without creating office locations (`403`).
7. **Rollback Rehearsal on Staging Clone:** Verified ability to restore `role_permissions`, `user_permissions`, and schema cleanly from backup before scheduling the production maintenance window.
