-- ============================================================================
-- INHYMA ERP — RBAC STAGING / PRODUCTION PREFLIGHT & DRY-RUN IMPACT SQL
-- ============================================================================
-- MODE:      STRICTLY READ-ONLY (SELECT / WITH ... SELECT ONLY — ZERO DDL, ZERO DML, ZERO WRITES)
-- STATUS:    NOT EXECUTED (FOR DBA READ-ONLY EXECUTION ON STAGING CLONE FIRST)
-- PURPOSE:   Run BEFORE any Alembic lineage reconciliation or RBAC cutover SQL to:
--              1. Inspect unknown live Alembic revision `c2c3d4e5f6a7` vs schema state
--              2. Verify PostgreSQL version, gen_random_uuid(), exact RBAC table columns & FKs
--              3. Measure exact dry-run row counts using the authoritative 31-code
--                 DEPRECATED_PERMISSION_CODES set (1:1 with app/rbac/repository.py
--                 and frontend/src/lib/permissionLabels.ts)
--              4. Classify all direct user overrides (including rupesh.inhyma)
--              5. Audit existing Sales / Sales Manager roles and Office Locations
-- TARGET:    Staging clone of production FIRST, then Production (read-only)
-- ============================================================================

-- ----------------------------------------------------------------------------
-- 1. ALEMBIC REVISION, SCHEMA LINEAGE & RUNTIME CAPABILITY PROBE
--    (BLOCKER CHECK: c2c3d4e5f6a7 — RBAC-BUG-022)
-- ----------------------------------------------------------------------------
SELECT '1A_ALEMBIC_VERSION' AS check_name,
       COUNT(*) OVER () AS alembic_version_row_count,
       version_num
FROM public.alembic_version;

SELECT '1B_KEY_TABLES_PRESENT' AS check_name,
       req.table_name,
       EXISTS (
           SELECT 1 FROM information_schema.tables t
           WHERE t.table_schema = 'public' AND t.table_name = req.table_name
       ) AS exists_in_db
FROM (VALUES
    ('task_assignment_history'),   -- Expected from z9z4d5e6f7a8
    ('feed_media'),                -- Expected from z9z5e6f7a8b9
    ('hrms_locations'),            -- Existing HRMS locations table
    ('hrms_employee_locations'),   -- Existing employee-to-location table
    ('roles'),                     -- Core RBAC roles table
    ('permissions'),               -- Core RBAC permissions table
    ('role_permissions'),          -- Core RBAC role->permission join table
    ('user_roles'),                -- Core RBAC user->role join table
    ('user_permissions'),          -- Core RBAC direct user overrides table
    ('organizations')              -- Check organizations.logo_data separate pre-existing drift
) AS req(table_name);

SELECT '1C_KEY_COLUMNS_PRESENT' AS check_name,
       req.table_name,
       req.column_name,
       c.data_type,
       c.is_nullable,
       c.column_default
FROM (VALUES
    ('hrms_locations',   'allowed_hrms_modules'), -- Expected from z9z6f7a8b9c0
    ('organizations',    'logo_data'),            -- Separate pre-existing non-RBAC drift check
    ('role_permissions', 'id'),                   -- Required non-null PK (UUID)
    ('role_permissions', 'role_id'),              -- Required non-null FK
    ('role_permissions', 'permission_id'),        -- Required non-null FK
    ('role_permissions', 'granted_at'),           -- Required non-null TIMESTAMPTZ
    ('user_permissions', 'id'),                   -- Required non-null PK (UUID)
    ('user_permissions', 'user_id'),              -- Required non-null FK
    ('user_permissions', 'permission_id'),        -- Required non-null FK
    ('user_permissions', 'is_granted'),           -- Required non-null BOOLEAN
    ('user_permissions', 'granted_at'),           -- Required non-null TIMESTAMPTZ
    ('user_permissions', 'granted_by')            -- Nullable FK
) AS req(table_name, column_name)
LEFT JOIN information_schema.columns c
       ON c.table_schema = 'public'
      AND c.table_name   = req.table_name
      AND c.column_name  = req.column_name
ORDER BY req.table_name, req.column_name;

-- Check whether migrations up through z9y3c4d5e6f7 already seeded their permissions
SELECT '1D_MARKER_PERMISSIONS_PRESENT' AS check_name,
       req.code,
       req.expected_migration,
       (p.id IS NOT NULL) AS exists_in_permissions
FROM (VALUES
    ('reorder.view',            'z9w1a2b3c4d5'),
    ('stock_transactions.view', 'z9x2b3c4d5e6'),
    ('deleted_orders.view',     'z9y3c4d5e6f7'),
    ('financial_planning.view', 'z9y3c4d5e6f7'),
    ('general_reports.view',    'z9y3c4d5e6f7'),
    ('crm.leads.create',        'z9z6f7a8b9c0'),
    ('crm.leads.update',        'z9z6f7a8b9c0'),
    ('hrms.assets.own_view',    'z9z6f7a8b9c0'),
    ('report.view',             'REMOVED_IN_z9w1a2b3c4d5')
) AS req(code, expected_migration)
LEFT JOIN public.permissions p ON p.code = req.code
ORDER BY req.expected_migration, req.code;

-- Verify PostgreSQL version, gen_random_uuid() availability, backup table name freedom,
-- and check whether any foreign key references role_permissions or user_permissions
SELECT '1E_PG_RUNTIME_AND_SAFETY_CHECKS' AS check_name,
       version() AS pg_version,
       current_setting('server_version_num')::int AS server_version_num,
       (to_regprocedure('gen_random_uuid()') IS NOT NULL) AS has_gen_random_uuid,
       (to_regclass('public._rbac_cutover_backup_role_permissions_20261202') IS NOT NULL) AS backup_rp_exists,
       (to_regclass('public._rbac_cutover_backup_user_permissions_20261202') IS NOT NULL) AS backup_up_exists,
       (
           SELECT COUNT(*)
           FROM pg_constraint c
           WHERE c.contype = 'f'
             AND c.confrelid IN (
                 to_regclass('public.role_permissions'),
                 to_regclass('public.user_permissions')
             )
       ) AS external_fk_referencing_rp_or_up;

-- Verify target database belongs to the expected Inhyma ERP deployment (Phase 2)
SELECT '1F_TARGET_DEPLOYMENT_IDENTITY' AS check_name,
       current_database() AS db_name,
       current_user AS db_user,
       (SELECT string_agg(o.company_name, ', ' ORDER BY o.company_name) FROM public.organizations o) AS organization_names,
       (SELECT COUNT(*) FROM public.users u WHERE u.deleted_at IS NULL) AS non_deleted_users,
       (SELECT COUNT(*) FROM public.users u WHERE u.deleted_at IS NULL AND u.is_active = TRUE) AS active_users;

-- ----------------------------------------------------------------------------
-- 2. ROLE INVENTORY & LIVE PERMISSION COUNTS
-- ----------------------------------------------------------------------------
SELECT '2A_ROLES_SUMMARY' AS check_name,
       r.id,
       r.name,
       r.is_system,
       r.deleted_at,
       COUNT(DISTINCT rp.permission_id) AS role_permission_count,
       COUNT(DISTINCT ur.user_id) FILTER (
           WHERE ur.status = 'ACTIVE'
             AND (ur.effective_from IS NULL OR ur.effective_from <= CURRENT_DATE)
             AND (ur.effective_to   IS NULL OR ur.effective_to   >= CURRENT_DATE)
       ) AS active_assigned_users
FROM public.roles r
LEFT JOIN public.role_permissions rp ON rp.role_id = r.id
LEFT JOIN public.user_roles ur       ON ur.role_id = r.id
GROUP BY r.id, r.name, r.is_system, r.deleted_at
ORDER BY r.is_system DESC, r.name;

-- Inspect exact permissions currently on default `user` role (check for user.view / position.view)
SELECT '2B_DEFAULT_USER_ROLE_PERMS' AS check_name,
       p.code,
       p.module
FROM public.roles r
JOIN public.role_permissions rp ON rp.role_id = r.id
JOIN public.permissions p       ON p.id = rp.permission_id
WHERE r.name = 'user'
  AND r.deleted_at IS NULL
ORDER BY p.code;

-- Check if any legacy `admin` role exists and who holds it
SELECT '2C_LEGACY_ADMIN_ROLE_HOLDERS' AS check_name,
       u.username,
       u.email,
       u.is_active,
       r.name AS role_name,
       ur.status,
       ur.effective_from,
       ur.effective_to
FROM public.user_roles ur
JOIN public.roles r ON r.id = ur.role_id
JOIN public.users u ON u.id = ur.user_id
WHERE LOWER(r.name) = 'admin'
  AND r.deleted_at IS NULL;

-- ----------------------------------------------------------------------------
-- 3. DRY-RUN IMPACT: AUTHORITATIVE 31 DEPRECATED / ORPHAN PERMISSIONS IN USE
--    Exact 1:1 match with DEPRECATED_PERMISSION_CODES in:
--      - Inhyma_ERP/backend/app/rbac/repository.py (lines 34-70)
--      - Inhyma_ERP/frontend/src/lib/permissionLabels.ts (lines 392-425)
-- ----------------------------------------------------------------------------
WITH deprecated_codes(code) AS (
    VALUES
        ('cargo_overview.export'),
        ('discount_payment.action.view'),
        ('financial_planning.cleared.view'),
        ('inquiry.approve'),
        ('inquiry.create'),
        ('inquiry.delete'),
        ('inquiry.update'),
        ('inquiry.view'),
        ('planning.action'),
        ('planning.approvaldate.edit'),
        ('planning.bulk_action'),
        ('planning.cell.edit'),
        ('planning.colorstatusgreen.edit'),
        ('planning.colorstatusred.edit'),
        ('planning.column.manage'),
        ('planning.create'),
        ('planning.delete'),
        ('planning.export'),
        ('planning.import'),
        ('planning.manage'),
        ('planning.row.manage'),
        ('planning.sheet.manage'),
        ('planning.textyn.edit'),
        ('planning.update'),
        ('planning.view'),
        ('quotation.approve'),
        ('quotation.create'),
        ('quotation.delete'),
        ('report.view'),
        ('task.organization_view'),
        ('technician_operations.create')
)
SELECT '3A_DEPRECATED_ROLE_GRANTS' AS check_name,
       r.name AS role_name,
       p.code AS permission_code,
       COUNT(*) AS row_count
FROM public.role_permissions rp
JOIN public.roles r       ON r.id = rp.role_id
JOIN public.permissions p ON p.id = rp.permission_id
JOIN deprecated_codes d   ON d.code = p.code
GROUP BY r.name, p.code
ORDER BY r.name, p.code;

WITH deprecated_codes(code) AS (
    VALUES
        ('cargo_overview.export'),
        ('discount_payment.action.view'),
        ('financial_planning.cleared.view'),
        ('inquiry.approve'),
        ('inquiry.create'),
        ('inquiry.delete'),
        ('inquiry.update'),
        ('inquiry.view'),
        ('planning.action'),
        ('planning.approvaldate.edit'),
        ('planning.bulk_action'),
        ('planning.cell.edit'),
        ('planning.colorstatusgreen.edit'),
        ('planning.colorstatusred.edit'),
        ('planning.column.manage'),
        ('planning.create'),
        ('planning.delete'),
        ('planning.export'),
        ('planning.import'),
        ('planning.manage'),
        ('planning.row.manage'),
        ('planning.sheet.manage'),
        ('planning.textyn.edit'),
        ('planning.update'),
        ('planning.view'),
        ('quotation.approve'),
        ('quotation.create'),
        ('quotation.delete'),
        ('report.view'),
        ('task.organization_view'),
        ('technician_operations.create')
)
SELECT '3B_DEPRECATED_USER_OVERRIDES' AS check_name,
       u.username,
       p.code AS permission_code,
       up.is_granted
FROM public.user_permissions up
JOIN public.users u       ON u.id = up.user_id
JOIN public.permissions p ON p.id = up.permission_id
JOIN deprecated_codes d   ON d.code = p.code
ORDER BY u.username, p.code;

-- ----------------------------------------------------------------------------
-- 4. DRY-RUN IMPACT: CLASSIFICATION OF ALL DIRECT USER OVERRIDES (rupesh.inhyma)
--    Uses the identical authoritative 31-code deprecated set as 3A & 3B.
-- ----------------------------------------------------------------------------
WITH deprecated_codes(code) AS (
    VALUES
        ('cargo_overview.export'),
        ('discount_payment.action.view'),
        ('financial_planning.cleared.view'),
        ('inquiry.approve'),
        ('inquiry.create'),
        ('inquiry.delete'),
        ('inquiry.update'),
        ('inquiry.view'),
        ('planning.action'),
        ('planning.approvaldate.edit'),
        ('planning.bulk_action'),
        ('planning.cell.edit'),
        ('planning.colorstatusgreen.edit'),
        ('planning.colorstatusred.edit'),
        ('planning.column.manage'),
        ('planning.create'),
        ('planning.delete'),
        ('planning.export'),
        ('planning.import'),
        ('planning.manage'),
        ('planning.row.manage'),
        ('planning.sheet.manage'),
        ('planning.textyn.edit'),
        ('planning.update'),
        ('planning.view'),
        ('quotation.approve'),
        ('quotation.create'),
        ('quotation.delete'),
        ('report.view'),
        ('task.organization_view'),
        ('technician_operations.create')
),
user_role_perms AS (
    SELECT DISTINCT ur.user_id, rp.permission_id
    FROM public.user_roles ur
    JOIN public.roles r            ON r.id = ur.role_id AND r.deleted_at IS NULL
    JOIN public.role_permissions rp ON rp.role_id = r.id
    WHERE ur.status = 'ACTIVE'
      AND (ur.effective_from IS NULL OR ur.effective_from <= CURRENT_DATE)
      AND (ur.effective_to   IS NULL OR ur.effective_to   >= CURRENT_DATE)
),
classified AS (
    SELECT
        u.username,
        p.code,
        p.module,
        up.is_granted,
        CASE
            WHEN up.is_granted = FALSE THEN 'EXPLICIT_DENY_PRESERVE'
            WHEN EXISTS (SELECT 1 FROM deprecated_codes d WHERE d.code = p.code)
                THEN 'DEPRECATED_SAFE_REVOKE'
            WHEN urp.permission_id IS NOT NULL
                THEN 'REDUNDANT_COVERED_BY_CURRENT_ROLE'
            WHEN p.code IN ('task.view', 'task.create', 'task.assign', 'task.escalate')
                THEN 'REDUNDANT_COVERED_BY_EMPLOYEE_BASELINE'
            WHEN p.code LIKE 'roles_permissions.%'
              OR p.code LIKE 'user.%'
              OR p.code LIKE 'organization.%'
              OR p.code LIKE 'audit.%'
              OR p.code LIKE 'trash.%'
              OR p.code LIKE 'hrms.payroll.%'
              OR p.code IN ('hrms.setup', 'hrms.manage')
              OR p.code LIKE '%.delete'
              OR p.code LIKE '%.manage'
                THEN 'HIGH_PRIVILEGE_REVIEW_REQUIRED'
            ELSE 'OPERATIONAL_REQUIRED_UNTIL_ROLE_MIGRATION'
        END AS classification
    FROM public.user_permissions up
    JOIN public.users u       ON u.id = up.user_id
    JOIN public.permissions p ON p.id = up.permission_id
    LEFT JOIN user_role_perms urp
           ON urp.user_id = up.user_id AND urp.permission_id = up.permission_id
)
SELECT '4A_USER_OVERRIDE_CLASSIFICATION' AS check_name,
       username,
       classification,
       COUNT(*) AS override_count
FROM classified
GROUP BY username, classification
ORDER BY username, classification;

-- Check for any explicit DENY overrides (MUST be preserved across cutover)
SELECT '4B_CONFLICTING_OR_DENY_OVERRIDES' AS check_name,
       u.username,
       p.code,
       up.is_granted
FROM public.user_permissions up
JOIN public.users u       ON u.id = up.user_id
JOIN public.permissions p ON p.id = up.permission_id
WHERE up.is_granted = FALSE
ORDER BY u.username, p.code;

-- ----------------------------------------------------------------------------
-- 5. DRY-RUN IMPACT: CRM SALES / SALES MANAGER TRANSITION READINESS
-- ----------------------------------------------------------------------------
SELECT '5A_CRM_ROLES_AND_GRANTS' AS check_name,
       r.name AS role_name,
       BOOL_OR(p.code = 'crm.leads.view')   AS has_leads_view,
       BOOL_OR(p.code = 'crm.leads.create') AS has_leads_create,
       BOOL_OR(p.code = 'crm.leads.update') AS has_leads_update,
       BOOL_OR(p.code = 'crm.leads.manage') AS has_leads_manage,
       BOOL_OR(p.code = 'crm.leads.import') AS has_leads_import
FROM public.roles r
LEFT JOIN public.role_permissions rp ON rp.role_id = r.id
LEFT JOIN public.permissions p       ON p.id = rp.permission_id
WHERE r.deleted_at IS NULL
  AND (
      LOWER(r.name) IN ('sales', 'sales manager', 'sales_manager')
      OR EXISTS (
          SELECT 1 FROM public.role_permissions rp2
          JOIN public.permissions p2 ON p2.id = rp2.permission_id
          WHERE rp2.role_id = r.id AND p2.code LIKE 'crm.%'
      )
  )
GROUP BY r.name
ORDER BY r.name;

SELECT '5B_USERS_WITH_DIRECT_CRM_LEADS_OVERRIDES' AS check_name,
       u.username,
       u.is_active,
       u.deleted_at,
       BOOL_OR(p.code = 'crm.leads.view'   AND up.is_granted) AS direct_view,
       BOOL_OR(p.code = 'crm.leads.create' AND up.is_granted) AS direct_create,
       BOOL_OR(p.code = 'crm.leads.update' AND up.is_granted) AS direct_update,
       BOOL_OR(p.code = 'crm.leads.manage' AND up.is_granted) AS direct_manage,
       BOOL_OR(p.code IN ('crm.leads.create', 'crm.leads.update') AND up.is_granted = FALSE) AS has_explicit_write_deny
FROM public.user_permissions up
JOIN public.users u       ON u.id = up.user_id
JOIN public.permissions p ON p.id = up.permission_id
WHERE p.code LIKE 'crm.leads.%'
GROUP BY u.username, u.is_active, u.deleted_at
ORDER BY u.username;

-- ----------------------------------------------------------------------------
-- 6. LOCATION-BASED HRMS CONFIGURATION REVIEW
-- ----------------------------------------------------------------------------
SELECT '6A_OFFICE_LOCATIONS_INVENTORY' AS check_name,
       l.id,
       l.name,
       l.is_active,
       l.deleted_at,
       COUNT(el.id) AS assigned_employee_count
FROM public.hrms_locations l
LEFT JOIN public.hrms_employee_locations el ON el.location_id = l.id
GROUP BY l.id, l.name, l.is_active, l.deleted_at
ORDER BY l.is_active DESC, l.name;

SELECT '6B_EMPLOYEES_WITHOUT_LOCATION_COUNT' AS check_name,
       COUNT(*) AS active_users_without_location
FROM public.users u
WHERE u.deleted_at IS NULL
  AND u.is_active = TRUE
  AND NOT EXISTS (
      SELECT 1 FROM public.hrms_employee_locations el
      JOIN public.hrms_locations l ON l.id = el.location_id
      WHERE el.user_id = u.id
        AND l.deleted_at IS NULL
        AND l.is_active = TRUE
  );

-- ----------------------------------------------------------------------------
-- 7. INACTIVE / EXPIRED USER_ROLE ASSIGNMENTS AUDIT
-- ----------------------------------------------------------------------------
SELECT '7A_INACTIVE_OR_EXPIRED_ROLE_ASSIGNMENTS' AS check_name,
       u.username,
       r.name AS role_name,
       ur.status,
       ur.effective_from,
       ur.effective_to
FROM public.user_roles ur
JOIN public.users u ON u.id = ur.user_id
JOIN public.roles r ON r.id = ur.role_id
WHERE ur.status <> 'ACTIVE'
   OR (ur.effective_from IS NOT NULL AND ur.effective_from > CURRENT_DATE)
   OR (ur.effective_to   IS NOT NULL AND ur.effective_to   < CURRENT_DATE)
ORDER BY u.username, r.name;
