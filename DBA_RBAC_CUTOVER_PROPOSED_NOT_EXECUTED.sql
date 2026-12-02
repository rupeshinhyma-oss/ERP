-- ============================================================================
-- INHYMA ERP — PROPOSED RBAC STAGING / PRODUCTION CUTOVER SQL
-- ============================================================================
-- STATUS:    *** NOT EXECUTED — STATICALLY CORRECTED PROPOSAL ONLY ***
-- AUDIT FIX: Addresses AUDIT-FIND-002, AUDIT-FIND-003, AUDIT-FIND-005,
--            AUDIT-FIND-006, and AUDIT-FIND-007 from RBAC_FINAL_DELIVERY_AUDIT.md.
--
-- DO NOT RUN DIRECTLY ON PRODUCTION OR STAGING WITHOUT:
--   1. Completing DBA_RBAC_PREFLIGHT_READONLY.sql on a staging clone first
--   2. Resolving the RBAC-BUG-022 migration lineage blocker (`c2c3d4e5f6a7`
--      origin + full schema diff verified by Engineering + DBA — NEVER blind
--      stamp!) and applying migration `z9z6f7a8b9c0`
--   3. Obtaining explicit written approval from Engineering Lead, DBA Lead,
--      and Product Owner / HR Lead (see DBA_RBAC_HANDOFF.md Section 4)
--   4. Taking and verifying a full point-in-time `pg_dump --format=custom` backup
--
-- SAFETY DEFAULT:
--   This script ends with ROLLBACK; so running it as-is performs a DRY RUN
--   (including testing permanent backup table creation, which rolls back cleanly).
--   Only change the final ROLLBACK; to COMMIT; in an approved execution copy
--   AFTER reviewing every GATE 0 notice, affected_rows count, and VERIFY_1..5 output.
-- ============================================================================

BEGIN;

-- ----------------------------------------------------------------------------
-- GATE 0: HARD PREREQUISITE & MIGRATION LINEAGE GATE (AUDIT-FIND-007)
-- Aborts immediately if:
--   - alembic_version is empty or has >1 row (multiple migration heads)
--   - alembic_version is unknown revision `c2c3d4e5f6a7` (RBAC-BUG-022 BLOCKED)
--   - alembic_version is anything other than verified single head `z9z6f7a8b9c0`
--   - gen_random_uuid() is unavailable (PostgreSQL < 13 without pgcrypto)
--   - any required table or non-null column from the local migration chain
--     (`z9z4d5e6f7a8`, `z9z5e6f7a8b9`, `z9z6f7a8b9c0`) is missing or mistyped
--   - any required permission from `z9w1..z9y3` or `z9z6f7a8b9c0` is missing
--   - permanent backup tables already exist (prevents clobbering an earlier backup)
-- ----------------------------------------------------------------------------
DO $$
DECLARE
    v_rev_count      INT;
    v_rev            TEXT;
    v_pg_ver         INT;
    v_missing_tbls   TEXT;
    v_missing_cols   TEXT;
    v_missing_perms  TEXT;
    v_loc_col_type   TEXT;
BEGIN
    -- 0A. Enforce single-row alembic_version (blocks empty table and split/multiple heads)
    SELECT COUNT(*) INTO v_rev_count FROM public.alembic_version;
    IF v_rev_count = 0 THEN
        RAISE EXCEPTION
            'ABORTED (GATE 0A): public.alembic_version contains 0 rows. Refusing to proceed on unversioned database.';
    END IF;
    IF v_rev_count > 1 THEN
        RAISE EXCEPTION
            'ABORTED (GATE 0A): public.alembic_version contains % rows (multiple migration heads detected). Resolve split heads before cutover.',
            v_rev_count;
    END IF;

    SELECT version_num INTO v_rev FROM public.alembic_version;
    IF v_rev = 'c2c3d4e5f6a7' THEN
        RAISE EXCEPTION
            'ABORTED (GATE 0A — RBAC-BUG-022 BLOCKED): alembic_version is unknown revision c2c3d4e5f6a7. Do NOT stamp blindly; trace c2c3d4e5f6a7 lineage and verify full schema diff with DBA + Engineering approval first.';
    END IF;
    IF v_rev IS DISTINCT FROM 'z9z6f7a8b9c0' THEN
        RAISE EXCEPTION
            'ABORTED (GATE 0A): alembic_version is % (expected single verified head z9z6f7a8b9c0).',
            COALESCE(v_rev, '<NULL>');
    END IF;

    -- 0B. Verify PostgreSQL runtime capability for gen_random_uuid() (repo UUID standard)
    SELECT current_setting('server_version_num')::int INTO v_pg_ver;
    IF to_regprocedure('gen_random_uuid()') IS NULL THEN
        RAISE EXCEPTION
            'ABORTED (GATE 0B): gen_random_uuid() is not available on PostgreSQL server_version_num=%. Requires PostgreSQL >= 13 (or pgcrypto).',
            v_pg_ver;
    END IF;

    -- 0C. Verify all required tables exist (catches missing migrations even if alembic_version were stamped)
    SELECT string_agg(req.table_name, ', ' ORDER BY req.table_name)
      INTO v_missing_tbls
    FROM (VALUES
        ('roles'),
        ('permissions'),
        ('role_permissions'),
        ('user_roles'),
        ('user_permissions'),
        ('users'),
        ('hrms_locations'),
        ('hrms_employee_locations'),
        ('task_assignment_history'),   -- z9z4d5e6f7a8
        ('feed_media')                 -- z9z5e6f7a8b9
    ) AS req(table_name)
    WHERE NOT EXISTS (
        SELECT 1 FROM information_schema.tables t
        WHERE t.table_schema = 'public' AND t.table_name = req.table_name
    );
    IF v_missing_tbls IS NOT NULL THEN
        RAISE EXCEPTION
            'ABORTED (GATE 0C): Required table(s) missing from public schema: %. Migration lineage is incomplete.',
            v_missing_tbls;
    END IF;

    -- 0D. Verify exact required columns on RBAC, users, and hrms_locations tables
    SELECT string_agg(req.table_name || '.' || req.column_name, ', ' ORDER BY req.table_name, req.column_name)
      INTO v_missing_cols
    FROM (VALUES
        ('hrms_locations',   'allowed_hrms_modules'),
        ('role_permissions', 'id'),
        ('role_permissions', 'role_id'),
        ('role_permissions', 'permission_id'),
        ('role_permissions', 'granted_at'),
        ('user_permissions', 'id'),
        ('user_permissions', 'user_id'),
        ('user_permissions', 'permission_id'),
        ('user_permissions', 'is_granted'),
        ('user_permissions', 'granted_at'),
        ('users',            'id'),
        ('users',            'username'),
        ('users',            'is_active'),
        ('users',            'deleted_at'),
        ('roles',            'id'),
        ('roles',            'name'),
        ('roles',            'deleted_at')
    ) AS req(table_name, column_name)
    WHERE NOT EXISTS (
        SELECT 1 FROM information_schema.columns c
        WHERE c.table_schema = 'public'
          AND c.table_name   = req.table_name
          AND c.column_name  = req.column_name
    );
    IF v_missing_cols IS NOT NULL THEN
        RAISE EXCEPTION
            'ABORTED (GATE 0D): Required column(s) missing from public schema: %.',
            v_missing_cols;
    END IF;

    SELECT c.data_type INTO v_loc_col_type
    FROM information_schema.columns c
    WHERE c.table_schema = 'public'
      AND c.table_name   = 'hrms_locations'
      AND c.column_name  = 'allowed_hrms_modules';
    IF v_loc_col_type NOT IN ('json', 'jsonb') THEN
        RAISE EXCEPTION
            'ABORTED (GATE 0D): hrms_locations.allowed_hrms_modules has unexpected data_type=% (expected json or jsonb).',
            COALESCE(v_loc_col_type, '<NULL>');
    END IF;

    -- Verify unique constraints/indexes exist on (role_id, permission_id) & (user_id, permission_id)
    -- required for idempotent ON CONFLICT DO NOTHING semantics in Steps 2B, 4A, and 4B
    IF NOT EXISTS (
        SELECT 1
        FROM pg_index i
        JOIN pg_class tbl ON tbl.oid = i.indrelid
        JOIN pg_namespace ns ON ns.oid = tbl.relnamespace
        WHERE ns.nspname = 'public'
          AND tbl.relname = 'role_permissions'
          AND i.indisunique = TRUE
          AND (
              SELECT array_agg(a.attname::text ORDER BY a.attname::text)
              FROM unnest(i.indkey) AS k(attnum)
              JOIN pg_attribute a ON a.attrelid = tbl.oid AND a.attnum = k.attnum
          ) = ARRAY['permission_id', 'role_id']
    ) THEN
        RAISE EXCEPTION
            'ABORTED (GATE 0D): Unique index/constraint on public.role_permissions(role_id, permission_id) is missing.';
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM pg_index i
        JOIN pg_class tbl ON tbl.oid = i.indrelid
        JOIN pg_namespace ns ON ns.oid = tbl.relnamespace
        WHERE ns.nspname = 'public'
          AND tbl.relname = 'user_permissions'
          AND i.indisunique = TRUE
          AND (
              SELECT array_agg(a.attname::text ORDER BY a.attname::text)
              FROM unnest(i.indkey) AS k(attnum)
              JOIN pg_attribute a ON a.attrelid = tbl.oid AND a.attnum = k.attnum
          ) = ARRAY['permission_id', 'user_id']
    ) THEN
        RAISE EXCEPTION
            'ABORTED (GATE 0D): Unique index/constraint on public.user_permissions(user_id, permission_id) is missing.';
    END IF;

    -- 0E. Verify required permissions from z9w1..z9y3, employee task baseline, and z9z6f7a8b9c0 exist
    SELECT string_agg(req.code, ', ' ORDER BY req.code)
      INTO v_missing_perms
    FROM (VALUES
        ('reorder.view'),
        ('stock_transactions.view'),
        ('deleted_orders.view'),
        ('financial_planning.view'),
        ('general_reports.view'),
        ('task.view'),
        ('task.create'),
        ('task.assign'),
        ('task.escalate'),
        ('crm.leads.create'),
        ('crm.leads.update'),
        ('hrms.assets.own_view')
    ) AS req(code)
    WHERE NOT EXISTS (SELECT 1 FROM public.permissions p WHERE p.code = req.code);
    IF v_missing_perms IS NOT NULL THEN
        RAISE EXCEPTION
            'ABORTED (GATE 0E): Required permission(s) missing from public.permissions: %.',
            v_missing_perms;
    END IF;

    -- 0F. Protect against overwriting pre-existing permanent rollback backup tables
    IF to_regclass('public._rbac_cutover_backup_role_permissions_20261202') IS NOT NULL
       OR to_regclass('public._rbac_cutover_backup_user_permissions_20261202') IS NOT NULL THEN
        RAISE EXCEPTION
            'ABORTED (GATE 0F): Permanent backup table(s) _rbac_cutover_backup_*_20261202 already exist. Archive or choose a new dated backup suffix before re-running.';
    END IF;

    RAISE NOTICE 'GATE 0 PASSED: single alembic_version=%, pg_ver=%, all tables/columns/permissions verified, backup tables clear.',
        v_rev, v_pg_ver;
END $$;

-- ----------------------------------------------------------------------------
-- SECTION 0: PERMANENT PRE-MUTATION BACKUP TABLES (AUDIT-FIND-005)
-- Created INSIDE the transaction BEFORE any DELETE/INSERT:
--   - During ROLLBACK; dry-run: verifies creation cleanly and rolls back.
--   - During approved COMMIT; run: persists permanently after disconnect so
--     DBA_RBAC_HANDOFF.md Section 6A logical rollback references the exact same
--     permanent backup tables (never session-scoped TEMP tables).
-- ----------------------------------------------------------------------------
CREATE TABLE public._rbac_cutover_backup_role_permissions_20261202 AS
SELECT * FROM public.role_permissions;

CREATE TABLE public._rbac_cutover_backup_user_permissions_20261202 AS
SELECT * FROM public.user_permissions;

SELECT '0A_BACKUP_ROLE_PERMISSIONS_CAPTURED' AS step,
       COUNT(*) AS backed_up_rows
FROM public._rbac_cutover_backup_role_permissions_20261202
UNION ALL
SELECT '0B_BACKUP_USER_PERMISSIONS_CAPTURED' AS step,
       COUNT(*) AS backed_up_rows
FROM public._rbac_cutover_backup_user_permissions_20261202;

-- ----------------------------------------------------------------------------
-- SECTION 1: REVOKE AUTHORITATIVE 31 DEPRECATED / ORPHAN PERMISSIONS (AUDIT-FIND-006)
-- Exact 1:1 match with DEPRECATED_PERMISSION_CODES in:
--   - Inhyma_ERP/backend/app/rbac/repository.py (lines 34-70)
--   - Inhyma_ERP/frontend/src/lib/permissionLabels.ts (lines 392-425)
-- Preserves historical `permissions` master rows; revokes only active grants.
-- ----------------------------------------------------------------------------
WITH deleted_rp AS (
    DELETE FROM public.role_permissions rp
    USING public.permissions p
    WHERE rp.permission_id = p.id
      AND p.code IN (
          'cargo_overview.export',
          'discount_payment.action.view',
          'financial_planning.cleared.view',
          'inquiry.approve',
          'inquiry.create',
          'inquiry.delete',
          'inquiry.update',
          'inquiry.view',
          'planning.action',
          'planning.approvaldate.edit',
          'planning.bulk_action',
          'planning.cell.edit',
          'planning.colorstatusgreen.edit',
          'planning.colorstatusred.edit',
          'planning.column.manage',
          'planning.create',
          'planning.delete',
          'planning.export',
          'planning.import',
          'planning.manage',
          'planning.row.manage',
          'planning.sheet.manage',
          'planning.textyn.edit',
          'planning.update',
          'planning.view',
          'quotation.approve',
          'quotation.create',
          'quotation.delete',
          'report.view',
          'task.organization_view',
          'technician_operations.create'
      )
    RETURNING rp.role_id, p.code
)
SELECT '1A_REVOKED_DEPRECATED_ROLE_GRANTS' AS step, COUNT(*) AS affected_rows FROM deleted_rp;

WITH deleted_up AS (
    DELETE FROM public.user_permissions up
    USING public.permissions p
    WHERE up.permission_id = p.id
      AND p.code IN (
          'cargo_overview.export',
          'discount_payment.action.view',
          'financial_planning.cleared.view',
          'inquiry.approve',
          'inquiry.create',
          'inquiry.delete',
          'inquiry.update',
          'inquiry.view',
          'planning.action',
          'planning.approvaldate.edit',
          'planning.bulk_action',
          'planning.cell.edit',
          'planning.colorstatusgreen.edit',
          'planning.colorstatusred.edit',
          'planning.column.manage',
          'planning.create',
          'planning.delete',
          'planning.export',
          'planning.import',
          'planning.manage',
          'planning.row.manage',
          'planning.sheet.manage',
          'planning.textyn.edit',
          'planning.update',
          'planning.view',
          'quotation.approve',
          'quotation.create',
          'quotation.delete',
          'report.view',
          'task.organization_view',
          'technician_operations.create'
      )
    RETURNING up.user_id, p.code
)
SELECT '1B_REVOKED_DEPRECATED_USER_OVERRIDES' AS step, COUNT(*) AS affected_rows FROM deleted_up;

-- ----------------------------------------------------------------------------
-- SECTION 2: REMOVE `user.view` & `position.view` FROM DEFAULT `user` ROLE
-- AND ENSURE BASELINE EMPLOYEE TASK PERMISSIONS ON `user` ROLE
-- Schema verified against 4c3819d53ab8_phase2_auth_and_rbac.py & app/rbac/models.py:
--   role_permissions(id UUID NOT NULL PK, role_id UUID NOT NULL FK,
--                    permission_id UUID NOT NULL FK, granted_at TIMESTAMPTZ NOT NULL)
--   UNIQUE (role_id, permission_id) [uq_role_permission]
-- ----------------------------------------------------------------------------
WITH removed_user_view AS (
    DELETE FROM public.role_permissions rp
    USING public.roles r, public.permissions p
    WHERE rp.role_id = r.id
      AND rp.permission_id = p.id
      AND r.name = 'user'
      AND r.deleted_at IS NULL
      AND p.code IN ('user.view', 'position.view')
    RETURNING p.code
)
SELECT '2A_REMOVED_FROM_DEFAULT_USER_ROLE' AS step, COUNT(*) AS affected_rows FROM removed_user_view;

-- AUDIT-FIND-002 FIX: Supply required non-null `id` (gen_random_uuid()) & `granted_at` (NOW())
WITH added_task_baseline AS (
    INSERT INTO public.role_permissions (id, role_id, permission_id, granted_at)
    SELECT gen_random_uuid(), r.id, p.id, NOW()
    FROM public.roles r
    JOIN public.permissions p
      ON p.code IN ('task.view', 'task.create', 'task.assign', 'task.escalate')
    WHERE r.name = 'user'
      AND r.deleted_at IS NULL
      AND NOT EXISTS (
          SELECT 1 FROM public.role_permissions rp
          WHERE rp.role_id = r.id AND rp.permission_id = p.id
      )
    ON CONFLICT (role_id, permission_id) DO NOTHING
    RETURNING permission_id
)
SELECT '2B_ADDED_TASK_BASELINE_TO_USER_ROLE' AS step, COUNT(*) AS affected_rows FROM added_task_baseline;

-- ----------------------------------------------------------------------------
-- SECTION 3: SAFE, SELECTIVE CLEANUP OF REDUNDANT DIRECT OVERRIDES ON `rupesh.inhyma`
-- IMPORTANT: NEVER blindly delete all 418 overrides!
--   - Step 3A ONLY removes redundant GRANT overrides (is_granted = TRUE) already
--     provided by `rupesh.inhyma`'s active roles (e.g., feed.view, feed.interact,
--     task.view, task.create, task.assign, task.escalate). Preserves any explicit
--     DENY (is_granted = FALSE). Zero net permission loss!
--   - Step 3B (commented out below) MUST ONLY be uncommented AFTER Product Owner
--     assigns Rupesh an approved department/admin role covering his operational
--     needs and explicitly signs off on retiring remaining direct grants.
-- ----------------------------------------------------------------------------
WITH rupesh_redundant_removed AS (
    DELETE FROM public.user_permissions up
    USING public.users u, public.permissions p
    WHERE up.user_id = u.id
      AND up.permission_id = p.id
      AND u.username = 'rupesh.inhyma'
      AND u.deleted_at IS NULL
      AND up.is_granted = TRUE
      AND EXISTS (
          SELECT 1
          FROM public.user_roles ur
          JOIN public.roles r             ON r.id = ur.role_id AND r.deleted_at IS NULL
          JOIN public.role_permissions rp ON rp.role_id = r.id
          WHERE ur.user_id = u.id
            AND ur.status = 'ACTIVE'
            AND (ur.effective_from IS NULL OR ur.effective_from <= CURRENT_DATE)
            AND (ur.effective_to   IS NULL OR ur.effective_to   >= CURRENT_DATE)
            AND rp.permission_id = up.permission_id
      )
    RETURNING p.code
)
SELECT '3A_REMOVED_REDUNDANT_RUPESH_OVERRIDES' AS step, COUNT(*) AS affected_rows FROM rupesh_redundant_removed;

-- OPTIONAL STEP 3B — REQUIRES EXPLICIT PRODUCT OWNER ROLE-ASSIGNMENT APPROVAL:
-- Do NOT uncomment or execute until Rupesh is assigned his approved replacement
-- role(s) and effective permissions diff is reviewed by Rupesh + Product Owner.
--
-- DELETE FROM public.user_permissions up
-- USING public.users u
-- WHERE up.user_id = u.id
--   AND u.username = 'rupesh.inhyma'
--   AND u.deleted_at IS NULL
--   AND up.is_granted = TRUE;

-- ----------------------------------------------------------------------------
-- SECTION 4: CRM SALES & SALES MANAGER TRANSITION (`crm.leads.create` & `update`)
-- Grants granular write rights ONLY to active Sales / Sales Manager roles
-- (NEVER to read_only / viewer / auditor / CRM_ReadOnly roles).
-- ----------------------------------------------------------------------------

-- AUDIT-FIND-002 FIX: Supply required non-null `id` (gen_random_uuid()) & `granted_at` (NOW())
WITH sales_grants AS (
    INSERT INTO public.role_permissions (id, role_id, permission_id, granted_at)
    SELECT gen_random_uuid(), r.id, p.id, NOW()
    FROM public.roles r
    JOIN public.permissions p
      ON p.code IN ('crm.leads.create', 'crm.leads.update')
    WHERE r.deleted_at IS NULL
      AND LOWER(r.name) IN ('sales', 'sales manager', 'sales_manager')
      AND NOT EXISTS (
          SELECT 1 FROM public.role_permissions rp
          WHERE rp.role_id = r.id AND rp.permission_id = p.id
      )
    ON CONFLICT (role_id, permission_id) DO NOTHING
    RETURNING role_id, permission_id
)
SELECT '4A_GRANTED_CRM_WRITE_TO_SALES_ROLES' AS step, COUNT(*) AS affected_rows FROM sales_grants;

-- AUDIT-FIND-003 FIX:
-- Schema verified against h2i3j4k5l6m7 + g6a7b8c9d0e1 + app/rbac/models.py:
--   user_permissions(id UUID NOT NULL PK, user_id UUID NOT NULL FK,
--                    permission_id UUID NOT NULL FK, is_granted BOOLEAN NOT NULL,
--                    granted_at TIMESTAMPTZ NOT NULL, granted_by UUID NULL FK)
--   UNIQUE (user_id, permission_id) [uq_user_permission]
--   NO created_at or updated_at columns exist on user_permissions!
-- Semantics preserved:
--   - Active, non-deleted users only (u.is_active = TRUE AND u.deleted_at IS NULL)
--   - Only users holding an active GRANT (up.is_granted = TRUE) on `crm.leads.manage`
--   - NOT EXISTS + ON CONFLICT DO NOTHING ensures any pre-existing row (including
--     an explicit DENY where is_granted = FALSE) is NEVER overwritten or duplicated.
WITH direct_crm_mgr_grants AS (
    INSERT INTO public.user_permissions (id, user_id, permission_id, is_granted, granted_at)
    SELECT gen_random_uuid(), up.user_id, p_new.id, TRUE, NOW()
    FROM public.user_permissions up
    JOIN public.users u
      ON u.id = up.user_id
     AND u.is_active = TRUE
     AND u.deleted_at IS NULL
    JOIN public.permissions p_mgr
      ON p_mgr.id = up.permission_id
     AND p_mgr.code = 'crm.leads.manage'
    JOIN public.permissions p_new
      ON p_new.code IN ('crm.leads.create', 'crm.leads.update')
    WHERE up.is_granted = TRUE
      AND NOT EXISTS (
          SELECT 1 FROM public.user_permissions existing
          WHERE existing.user_id = up.user_id
            AND existing.permission_id = p_new.id
      )
    ON CONFLICT (user_id, permission_id) DO NOTHING
    RETURNING user_id, permission_id
)
SELECT '4B_GRANTED_CRM_WRITE_TO_DIRECT_CRM_MANAGERS' AS step, COUNT(*) AS affected_rows FROM direct_crm_mgr_grants;

-- ----------------------------------------------------------------------------
-- SECTION 5: LOCATION MODULE ELIGIBILITY (NO AUTOMATIC CHANGES)
-- All existing `hrms_locations` rows intentionally retain `allowed_hrms_modules = NULL`
-- (backward-compatible default: employee effective permissions still govern access,
-- never broader than the approved RBAC model).
-- Configure explicit location allowlists via HRMS Setup -> Geo Fencing -> Edit Location
-- ONLY after HR/Operations approves per-office module matrices.
-- ----------------------------------------------------------------------------

-- ----------------------------------------------------------------------------
-- SECTION 6: POST-CUTOVER VERIFICATION QUERIES (RUN BEFORE COMMIT)
-- Uses the identical authoritative 31-code deprecated set as Section 1 (AUDIT-FIND-006).
-- ----------------------------------------------------------------------------
SELECT 'VERIFY_1_ZERO_DEPRECATED_ROLE_GRANTS' AS check_name,
       COUNT(*) AS remaining_deprecated_role_grants
FROM public.role_permissions rp
JOIN public.permissions p ON p.id = rp.permission_id
WHERE p.code IN (
    'cargo_overview.export',
    'discount_payment.action.view',
    'financial_planning.cleared.view',
    'inquiry.approve',
    'inquiry.create',
    'inquiry.delete',
    'inquiry.update',
    'inquiry.view',
    'planning.action',
    'planning.approvaldate.edit',
    'planning.bulk_action',
    'planning.cell.edit',
    'planning.colorstatusgreen.edit',
    'planning.colorstatusred.edit',
    'planning.column.manage',
    'planning.create',
    'planning.delete',
    'planning.export',
    'planning.import',
    'planning.manage',
    'planning.row.manage',
    'planning.sheet.manage',
    'planning.textyn.edit',
    'planning.update',
    'planning.view',
    'quotation.approve',
    'quotation.create',
    'quotation.delete',
    'report.view',
    'task.organization_view',
    'technician_operations.create'
);

SELECT 'VERIFY_2_ZERO_DEPRECATED_USER_OVERRIDES' AS check_name,
       COUNT(*) AS remaining_deprecated_user_overrides
FROM public.user_permissions up
JOIN public.permissions p ON p.id = up.permission_id
WHERE p.code IN (
    'cargo_overview.export',
    'discount_payment.action.view',
    'financial_planning.cleared.view',
    'inquiry.approve',
    'inquiry.create',
    'inquiry.delete',
    'inquiry.update',
    'inquiry.view',
    'planning.action',
    'planning.approvaldate.edit',
    'planning.bulk_action',
    'planning.cell.edit',
    'planning.colorstatusgreen.edit',
    'planning.colorstatusred.edit',
    'planning.column.manage',
    'planning.create',
    'planning.delete',
    'planning.export',
    'planning.import',
    'planning.manage',
    'planning.row.manage',
    'planning.sheet.manage',
    'planning.textyn.edit',
    'planning.update',
    'planning.view',
    'quotation.approve',
    'quotation.create',
    'quotation.delete',
    'report.view',
    'task.organization_view',
    'technician_operations.create'
);

SELECT 'VERIFY_3_DEFAULT_USER_ROLE_NO_USER_VIEW' AS check_name,
       COUNT(*) FILTER (WHERE p.code IN ('user.view', 'position.view')) AS disallowed_count,
       COUNT(*) FILTER (WHERE p.code IN ('task.view', 'task.create', 'task.assign', 'task.escalate')) AS task_baseline_count
FROM public.roles r
JOIN public.role_permissions rp ON rp.role_id = r.id
JOIN public.permissions p       ON p.id = rp.permission_id
WHERE r.name = 'user' AND r.deleted_at IS NULL;

SELECT 'VERIFY_4_RUPESH_REMAINING_OVERRIDES' AS check_name,
       COUNT(*) FILTER (WHERE up.is_granted = TRUE)  AS remaining_grants,
       COUNT(*) FILTER (WHERE up.is_granted = FALSE) AS remaining_denies
FROM public.user_permissions up
JOIN public.users u ON u.id = up.user_id
WHERE u.username = 'rupesh.inhyma'
  AND u.deleted_at IS NULL;

SELECT 'VERIFY_5_SALES_ROLES_CRM_WRITE' AS check_name,
       r.name,
       BOOL_OR(p.code = 'crm.leads.create') AS has_create,
       BOOL_OR(p.code = 'crm.leads.update') AS has_update
FROM public.roles r
LEFT JOIN public.role_permissions rp ON rp.role_id = r.id
LEFT JOIN public.permissions p       ON p.id = rp.permission_id
WHERE r.deleted_at IS NULL
  AND LOWER(r.name) IN ('sales', 'sales manager', 'sales_manager')
GROUP BY r.name;

-- ============================================================================
-- DRY-RUN SAFETY: ROLLBACK BY DEFAULT!
-- STATUS: *** NOT EXECUTED ***
-- Change ROLLBACK; to COMMIT; ONLY in an approved execution copy after DBA Lead,
-- Engineering Lead, and Product Owner review & sign off on staging dry-run output.
-- ============================================================================
ROLLBACK;
