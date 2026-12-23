# Inhyma_ERP — Changelog & Function Changes History

**System:** Inhyma_ERP (India Distribution)  
**Scope:** Functional updates, schema migrations, UI hardening, and bug fixes.

## [Release 2026-12-14] — Financial Planning Combined INR/USD FX KPI Conversion & Single-Plus `ADD NEW` UI Fix

- **Financial Planning Report Combined INR/USD FX KPI Conversion (`app/financial_planning/{schemas,service,routes}.py`, `app/common/currency.py`, `frontend/src/pages/FinancialPlanningReportPage.tsx`, `test_financial_planning.py`, `NewReportModules.test.tsx`):**
  - Wired `get_usd_to_inr_rate()` (`app/common/currency.py`) into `FinancialPlanningService.list_report()` and extracted shared `compute_financial_planning_kpis(items, usd_to_inr_rate)` reused by both `list_report()` and the RBAC-filtered view in `list_financial_planning_report()`.
  - Extended `FinancialPlanningKpis` (`schemas.py`) and `GET /api/v1/financial-planning` with `usd_to_inr_rate`, `total_count`, `combined_inr_{all,paid,balance}`, and `combined_usd_{all,paid,balance}` while preserving native `inr_*` / `usd_*` buckets.
  - Updated `FinancialPlanningReportPage.tsx` to display a live `1 USD = ₹ <rate>` badge (`data-testid="fp-fx-rate-badge"`) and aggregate all filtered INR + USD records in both the **Rupees (`₹`)** KPI cards (`INR + USD * rate`) and **USD (`$`)** KPI cards (`USD + INR / rate`) with unified `(totalCount)` counts across `ALL`, `PAID`, and `BALANCE`.
- **Agents & Industrial Zones Single-Plus `+ ADD NEW` Fix (`e8b95c3`, `frontend/src/pages/AgentsPage.tsx`, `frontend/src/pages/IndustrialZonesPage.tsx`):**
  - Removed the duplicate literal `+` alongside `<IconPlus />` on the `ADD NEW` header button in both modules.

## [Release 2026-12-09] — HRMS & CRM Permission Redesign & Simplified Feed/Enterprise Tasks Access (`548d603`)

- **Structured HRMS Permission Catalog & Authoritative Manager Flags (`scripts/seed.py`, `scripts/seed_hrms_permissions.py`, `scripts/cleanup_hrms_excessive_grants.py`, `app/hrms/{rbac,routes,attendance_routes,leave_routes,expense_routes,site_visit_routes,payroll_routes,schemas}.py`, `app/auth/{routes,schemas}.py`, `frontend/src/lib/{auth,nav,permissionLabels}.ts`, `frontend/src/pages/hrms/*.tsx`, `test_hrms_permission_redesign_pg18.py`, `HrmsPermissionRedesign.test.tsx`):**
  - Expanded HRMS permissions cleanly across Employee Self-Service (`hrms.{attendance,leave,expenses,payroll,site_visits,assets}.own_view`), Module Access & Domain Configurations (`hrms.{attendance,leave,expenses,payroll,site_visits}`, `.configure`, `.manage`, `hrms.payroll.review`, `hrms.payroll.approve`), Independent Approvals (`hrms.{attendance,leave,expenses}.approve`), HRMS Setup (`hrms.setup.view`, `hrms.setup.manage`, `hrms.location_assignments.manage`), and Administration (`hrms.employees.manage`, `hrms.assets`), bringing `BOOTSTRAP_PERMISSIONS` to `503` unique active codes (`503` entries) and stripping `EXCESSIVE_DEFAULT_USER_HRMS_CODES` from the default `user` role.
  - Added `resolve_hrms_profile_flags()` and exposed `hrms_is_manager`, `hrms_has_assigned_site_visits`, and `crm_is_active_salesperson` on `ProfileResponse` (`/auth/login`, `/auth/profile`, `/auth/sso-handover`) using direct reports, active `DepartmentLeadershipAssignment`, or explicit `department_manager` role checks.
- **CRM Active Salesperson Fallback & Granular Permissions (`app/crm/{dependencies,lead_routes,quotation_routes,routes,service}.py`, `frontend/src/lib/{auth,nav}.ts`, `frontend/src/pages/crm/{CrmLeadsPage,PipelineSetupPage}.tsx`, `test_crm_permission_redesign_pg18.py`, `CrmPermissionRedesign.test.tsx`):**
  - Added `is_active_configured_salesperson()` and `allowActiveSalesperson` (`"leads"` / `"pipelines"`) so active configured salespersons in `crm_salesperson_configs` keep CRM Lead & Pipeline access cleanly alongside `crm.leads.*`, `crm.pipelines.*`, and `crm.distribution.*` permissions.
- **Simplified Universal Feed & Enterprise Tasks Access (`app/tasks/{repository,routes,service}.py`, `frontend/src/lib/{nav,auth}.ts`, `frontend/src/App.tsx`, `frontend/src/pages/Rbac.tsx`, `frontend/src/pages/tasks/{TasksPage,TaskDrawer}.tsx`, `test_feed_and_tasks_access_simplification_pg18.py`, `FeedAndTasksAccessSimplification.test.tsx`):**
  - Removed mandatory sidebar `feed.view` and `task.view` gates in `nav.ts` & `App.tsx`; introduced `require_task_action()` (`tasks/routes.py`) allowing authenticated employees & active Department Managers to view/create/assign/escalate their own or department tasks while honoring explicit `deny:`/`block:` overrides and read-only `task.department_view` / `task.all_view` isolation.
  - Added `feed-permission-guidance-banner` and `task-permission-guidance-banner` inside `Rbac.tsx` explaining default universal employee access vs elevated administrative permissions.

## [Release 2026-12-05 – 2026-12-07] — Streamlined User/Position/Departments RBAC, Reporting Retirement, Uniform 8-Perm Settings Masters & UI Fixes (`5a5ce30`, `96b93b7`, `589771c`, `681dbeb`)

- **User, Position & Departments Permission Streamlining & Reporting Retirement (`5a5ce30`, `96b93b7`, Migrations `d3d4e5f6a7b8`, `e4e5f6a7b8c9`, `f5f6a7b8c9d0`, `aa11bb22cc33`, `bb22cc33dd44`):**
  - Removed unused `user.create` (`d3d4e5f6a7b8`) and added `user.manage` (`bb22cc33dd44`), standardizing **Users & Accounts** on 3 permissions (`user.view`, `user.action`, `user.manage`).
  - Refactored **Positions** (`e4e5f6a7b8c9` + `position.manage`) to 7 permissions (`position.{view,create,import,export,bulk_action,action,manage}`, retiring `position.{update,delete}`).
  - Refactored **Departments & Permissions** (`f5f6a7b8c9d0`) to 6 permissions (`roles_permissions.{view,create,delete,clone,action,manage}`, retiring `roles_permissions.bulk_action`).
  - Retired `Reporting & Org Chart` (`reporting.view`, `reporting.manage`, Migration `aa11bb22cc33`, redirecting `/org-chart` -> `/users`) and fixed `/rbac` user lookup behavior.
- **Uniform 8-Permission `SETTINGS — MASTERS` Parity & Permission-Free Lookups (`96b93b7`, Migration `cc33dd44ee55`):**
  - Added `<module>.manage` (`Manage All`) across all 23 `SETTINGS — MASTERS` modules (`Cities`, `Districts`, `States & Provinces`, `Countries`, `Currencies`, `Taxes & HSN`, `Additional Charges`, `Social Media`, `Agent Types`, `Company Categories`, `Company Sectors`, `Supplier Types`, `Buyer Types`, `Warehouses`, `Units of Measurement`, `Billing Companies`, `Organization List`, `Banks`, `Transport`, `Payment Terms`, `Lead Sources`, `Adjustment Purposes`, `Call Types`), made master `/lookup` endpoints authenticated without view-perm blocks, accepted `.bulk_action` on `activate`/`deactivate`, and restricted `/bulk` & `/bulk-delete` to `.delete | .manage`.
- **Companies Quick Add GST Cap & Product Gallery Tab Cleanup (`589771c`, `681dbeb`):**
  - Enforced 15-character uppercase `maxLength={15}` on the Quick Add GSTIN input (`Companies.tsx`) and removed the unused `Supplier Visit Photos` and `Quotation Sheets` tab buttons (`ProductGallery.tsx`).

## [Release 2026-12-04] — Normalized Phone + Password Login, Central Phone Fallback, Provisioning Phone Sync, RBAC Remediation (`z9z6f7a8b9c0`) & Performance/Mobile Overflow Optimizations (`70ec670`)

- **Normalized Phone + Password Authentication & Central Phone Provisioning Sync (`app/users/{phone,repository,service}.py`, `app/api/v1/internal_users.py`, `frontend/src/pages/Login.tsx`, `test_phone_login_and_provision.py`):**
  - Added `app/users/phone.py` (`normalize_phone`, `phone_digits`, `looks_like_phone`, `phones_equal`, `pick_unique_phone_match`) and wired it into `UserRepository.get_by_identifier` and `UserRepository.phone_exists` plus `UserService` (`create_user` / `update_user`) so phone numbers authenticate across formatting differences (`+91 9876543210`, `+919876543210`, or unambiguous local 10 digits) and prevent duplicate digits on save.
  - Updated `POST /api/v1/internal/users/provision` (`internal_users.py`) to normalize and store `phone` on newly provisioned accounts and safely update `existing.phone` when granting or syncing ERP access from `ERP_Main` for existing users (collision-checked via `phone_exists(..., exclude_user_id=existing.id)`).
  - Updated `Login.tsx` direct sign-in fallback identifier resolution so non-email identifiers other than `"admin"` pass straight through to `ERP_Main` `POST /global/ecosystem-session/establish` instead of appending `@example.com` to phone numbers.
- **RBAC Closure Remediation & Location-Based HRMS Module Visibility (`022d6e6`, `f077026`, Migration `z9z6f7a8b9c0`, `hrms/{models,rbac,schemas,service,routes,asset_routes}.py`, `auth/{routes,schemas,service}.py`, `crm/{lead_routes,lead_service,quotation_routes}.py`, `rbac/{dependencies,repository,service}.py`, `seed.py`, `App.tsx`, `SetupPage.tsx`, `PayrollPage.tsx`, `test_rbac_closure_gaps_pg18.py`):**
  - Reparented migration `z9z6f7a8b9c0` onto `c2c3d4e5f6a7`, added `hrms_locations.allowed_hrms_modules` (nullable JSON allowing office locations to constrain visible/accessible HRMS modules while preserving legacy `NULL` compatibility), and seeded `crm.leads.create`, `crm.leads.update`, and `hrms.assets.own_view` (`461` unique bootstrap permissions in `seed.py`).
  - Added `resolve_hrms_visibility_for_profile()` and exposed `hrms_effective_modules` & `hrms_assigned_location_ids` on `ProfileResponse` (`/auth/login`, `/auth/profile`, `/auth/sso-handover`) and frontend `Profile` (fixed top-level import and `db` session passing in `auth/routes.py` `sso_handover_login()` to eliminate `NameError` during cross-ERP switching; verified in `test_sso_handover_central_verification.py`).
- **Backend/Frontend Batch Performance Optimizations & 6-Page Mobile Overflow Fixes (`70ec670`, `App.tsx`, `nameResolver.ts`, `Companies.tsx`, `Suppliers.tsx`, `Organization.tsx`, `Products.tsx`, `Users.tsx`, `TechnicianOperationsPage.tsx`, `ImportPurchasePage.tsx`, `cargo_overview/service.py`, `hrms/attendance_{routes,service}.py`, `tasks/{repository,service}.py`, `test_perf_*.py`, `nameResolverBatch.test.ts`):**
  - Replaced per-page inline `fetchNamesBatch` boilerplate with shared deduplicated `createMasterBatchFetcher` (`nameResolver.ts`), batched backend task/user/product/attendance/cargo queries, and added responsive `@media (max-width: 640px)` `.main-column` width containment (`mob-fix-*`) across Companies, Products, Users, Organization, Technician Operations, and Import Purchase.
  - Restored direct eager route imports in `App.tsx` (removing the `lazyNamed`, `RouteLoadingFallback` `"Loading..."`, and `<Suspense>` wrapper re-introduced by `70ec670`) so routes render immediately without showing the centered `"Loading..."` screen on navigation (including `/feed`), while keeping all `f077026` RBAC route guards intact.
  - Unified cross-ERP switching and SSO handover loading screens (`AppShell.tsx`, `Login.tsx`, `AuthCallback.tsx`) to display `"ERP loading"` with spinner across `Inhyma_ERP`, `ERP_Main`, and `Yinglima_ERP` (plus `ssoCheckPending` state in `ERP_Main/frontend/src/components/AppShell.tsx`).
  - Fixed `401 Unauthorized` when switching from `Inhyma_ERP` or `Yinglima_ERP` into `ERP_Main` (`ERP Dashboard`): added `requestEcosystemExchangeCode()` (`ecosystemSession.ts`), server-to-server fallback `POST /api/v1/auth/ecosystem-exchange-code` (`auth/routes.py` + `erp_main_client.py:request_exchange_code_from_erp_main()`), attached fresh single-use `exchange_code` in `planSwitch()` (`ssoBridge.ts`) and post-login handoffs (`Login.tsx`), and enabled `credentials: "include"` in `ERP_Main/frontend/src/lib/api.ts`.

## [Release 2026-12-03] — Direct Sign-In Central Cookie Binding (`central_exchange_code`), Single-Flight Session Verification, Forced Sign-Out Notices, Multi-Credential `ERP_Main` Fallback, `EcosystemSessionRejected` Diagnostics & 1-Year Refresh Token TTL

- **Direct Sign-In Central Cookie Binding (No Password Re-Check), Single-Flight Verification & Forced Sign-Out Notice (`app/auth/{routes,schemas}.py`, `frontend/src/types/index.ts`, `frontend/src/pages/Login.tsx`, `frontend/src/lib/ecosystemSession.ts`, `frontend/src/lib/api.ts`, `test_session_scoped_tokens.py`, `centralSessionBinding.test.ts`):**
  - Extended `TokenResponse` (`app/auth/schemas.py`) and `TokenPair` (`frontend/src/types/index.ts`) with optional `central_exchange_code` and `central_email`; `POST /api/v1/auth/login` populates both when `open_central_session()` returns an `exchange_code` matching `session_id` (always `None` for `"local"` sessions).
  - Added `bindCentralSessionWithExchangeCode()` in `ecosystemSession.ts`, posting `{ session_id, email, exchange_code, bind_only: true }` with `credentials: "include"` to `ERP_Main POST /global/ecosystem-session/exchange` (never sending a password or minting an ERP_Main dashboard token), clearing unauthorized markers, caching the session, setting the ecosystem cookie, and broadcasting `LOGIN`. `Login.tsx` binds with this code first when `session_mode === "central"`, falling back to `establishCentralEcosystemSession()` only if binding returns `null`.
  - Added single-flight `inflightVerify` deduplication in `verifyCentralEcosystemSession()` (`ecosystemSession.ts`, reset in `resetEcosystemSessionCachesForTests()`) so concurrent callers (session poller, SSO bridge, app shell) share one network check per `session_id`.
  - Added `rememberSignOutReason()` in `api.ts` (wired into `performRequestOnce()` before `handleSessionExpired()` on non-login-flow `401` responses) to persist the server's first sign-out reason into `sessionStorage["ihm_login_notice"]` (translating empty/generic token-expiry messages to `"Your session has expired. Please sign in again."`) without overwriting an existing notice.
- **Resilient `ERP_Main` Service Credential Fallback & Explicit Configuration-Refusal Handling (`app/federation/erp_main_client.py`, `app/auth/routes.py`, `frontend/src/lib/ssoBridge.ts`, `test_erp_main_credential_fallback.py`, `test_sso_handover_central_verification.py`, `ssoHandoverSession.test.ts`):**
  - Added `outbound_erp_main_credentials()` and `send_to_erp_main()` so every outbound federation request (`verify_ecosystem_session`, `open_central_session`, `push_session_signout_to_erp_main`, `push_password_to_erp_main`, `push_profile_to_erp_main`) automatically tries `ERP_MAIN_SERVICE_CREDENTIAL`, `ERP_MAIN_SERVICE_CREDENTIAL_PREVIOUS`, and `FEDERATION_SERVICE_CREDENTIAL` (skipping placeholders) on `401` and remembers the last accepted credential for subsequent requests.
  - Introduced `EcosystemSessionRejected` (`HTTP 401` on `POST /api/v1/auth/sso-handover` with the exact refusal reason) vs `EcosystemSessionUnavailable` (`HTTP 503` retryable transient outage); `ssoBridge.ts` recognizes `"refused this ERP's sign-in check"` as a configuration problem, displays the diagnostic reason once without retrying, and preserves the live central ecosystem cookie.
  - Added `scripts/check_service_credentials.py` (workspace root) to verify bidirectional `.env` credential parity across `ERP_Main`, `Inhyma_ERP`, and `Yinglima_ERP` without printing secret values.
- **1-Year Refresh Token Retention (`app/core/config.py`, `test_wave_b_p1_fixes.py`):**
  - Updated `REFRESH_TOKEN_EXPIRE_DAYS` default and cap from `30`/`90` days to `365` days (`1–365`) while keeping `ACCESS_TOKEN_EXPIRE_MINUTES=30` (`1–120`) short-lived.

## [Release 2026-12-02] — Cargo Overview 9-Permission RBAC (`c2c3d4e5f6a7`), Feed Private Voice Notes & Attachments (`z9z5e6f7a8b9`), Waves 1–6 Hardening & Enterprise Tasks Kanban/History (`z9z4d5e6f7a8`)

- **Feed Private Voice Notes & File Attachments (`6d112dd`, `9c8a1ce`, Migration `z9z5e6f7a8b9`, `feed/{models,media_validation,routes,schemas,service}.py`, `VoiceNoteRecorder.tsx`, `FeedMediaGallery.tsx`, `FeedComposer.tsx`, `FeedDirectMessages.tsx`, `FeedEditModal.tsx`, `test_feed_media.py`, `FeedMedia.test.tsx`):**
  - Added `feed_media` table (`ck_feed_media_single_parent`) and 3 RBAC-enforced endpoints under `/api/v1/feed/media` (`POST /media/upload`, `GET /media/{media_id}` with `200`/`206`/`416` byte-range streaming, `Content-Encoding: identity`, and `CSP: sandbox`, `DELETE /media/{media_id}`), enforcing `15 MB` attachments, `10 MB` voice notes (`<= 3600s`, max `10` items), strict magic-byte audio container checks, and executable/SVG/XSS rejection.
  - Hardened `VoiceNoteRecorder.tsx` and `FeedMediaGallery.tsx` with MP4 codec priority, live capture diagnostics, WebM `Infinity` duration probing, authenticated blob playback, multi-replay integrity, and error/retry UI across Announcements and Direct Chat.
- **Enterprise Tasks Assignment History (`da7476c`, `z9z4d5e6f7a8`), Shared `PutTaskOnHoldModal` & `PENDING_APPROVAL` Retirement (`32ce376`, `tasks/{models,repository,routes,service}.py`, `PutTaskOnHoldModal.tsx`, `KanbanPage.tsx`, `TaskDrawer.tsx`, `TasksPage.tsx`, `test_tasks_assignee_auth_and_history_pg18.py`, `test_tasks_on_hold_and_pending_approval_retirement.py`, `KanbanOnHoldAndPendingApprovalRetirement.test.tsx`):**
  - Added immutable `task_assignment_history` table preserving previous assignee history across task and recurring-schedule reassignments, enforcing assignee-change authorization and sanitized read-only visibility for former assignees.
  - Unified Kanban `On Hold` drops and `TaskDrawer` around shared `PutTaskOnHoldModal.tsx` (inline validation, optional `hold_until` date, error retry, single-submit guard) and retired `PENDING_APPROVAL` from active creation, transitions, and bulk status actions while preserving historical rows and `In Review` (`REVIEW`).
- **Production Readiness Remediation Waves 1–6 (`32ce376`, `security_headers.py`, `backup_routes.py`, `backup_service.py`, `cargo_overview/routes.py`, `financial_planning/routes.py`, `CrmLeadsPage.tsx`, `ecosystemSession.ts`, `test_wave1_security_remediation.py`–`test_wave6_remaining_defects.py`, `Wave6UiPolish.test.tsx`):**
  - Enforced `Content-Security-Policy` (with `blob:` `media-src`/`img-src`) and HTTPS `Strict-Transport-Security` in `SecurityHeadersMiddleware`, hardened off-event-loop `POST /system/backups` and path-traversal-guarded backup downloads, removed `report.view`/`purchase.view` from Financial Planning & Cargo Overview write routes, consolidated `CrmLeadsPage.tsx` to a single `+ Add Lead` CTA with `Escape` dismissal, and added `#sso_handover` hash parsing + `local-*` standalone session detection in `ecosystemSession.ts`.

- **Added `cargo_overview.export` & End-to-End Wiring Verification (`c2c3d4e5f6a7`, `seed.py`, `cargo_overview/routes.py`, `cargo_overview/service.py`, `CargoOverviewPage.tsx`, `permissionLabels.ts`, `nav.ts`, `App.tsx`, `test_cargo_overview.py`, `ReportsRbac.test.tsx`):**
  - Added `cargo_overview.export` (*Export*) under module `cargo_overview` (`9` total Cargo Overview permissions; `458` unique bootstrap permissions across `463` entries in `seed.py`), gating both the header `Export` button (`cargo-btn-export`) and `GET /api/v1/cargo-overview/export`.
  - Updated `GET /api/v1/cargo-overview`, `GET /api/v1/cargo-overview/detail`, and `GET /api/v1/cargo-overview/export` (`cargo_overview/routes.py` & `service.py`) so section-only permissions can access list/detail routes while strictly redacting unpermitted payloads (`finance_rows`, `documents`/`docs_uploaded_count`, `checklist`/`checklist_yes_count`/`cargo_remarks`, and `products`) and masking unpermitted CSV columns.
  - Switched `CargoOverviewPage.tsx` (`useCargoPermissions()`) to reactive `useAuth()`, added implied section visibility for `.gallery.upload`/`.delete` and `.cargo_status.edit`, strictly gated List View `Cargo Remark` rendering behind `.cargo_status.view`/`.cargo_status.edit`, and secured `/reports/cargo-overview/detail/:key` and `/cargo-overview/detail/:key` with `anyPermissions` in `App.tsx` & `nav.ts`.

## [Release 2026-12-01] — Instant Route Transitions & Zero Repeated `401` Console Errors on `ERP_Main` Ecosystem Session Checks

- **Financial Planning Report `Cleared` Tab Granular Permission & `View` Default `Pending` Access (`a0a1b2c3d4e5`, `b1b2c3d4e5f6`, `seed.py`, `financial_planning/routes.py`, `permissionLabels.ts`, `nav.ts`, `App.tsx`, `FinancialPlanningReportPage.tsx`, `test_reports_rbac.py`, `ReportsRbac.test.tsx`):**
  - Added `financial_planning.cleared.view` (*Tab: Cleared*) under module `financial_planning` (and retired `financial_planning.pending.view` in `b1b2c3d4e5f6` & `DEPRECATED_PERMISSION_CODES`, bringing `BOOTSTRAP_PERMISSIONS` to `457` unique active codes / `462` total entries; total `financial_planning` permissions: `7`).
  - Updated `GET /api/v1/financial-planning` (`financial_planning/routes.py`) and `FinancialPlanningReportPage.tsx` (`fpAccess.canViewPending`, `fpAccess.canViewCleared`, `effectiveTab`) so granting `financial_planning.view` immediately displays the `Pending` tab, Pending rows, and Pending KPIs, while the `Cleared` tab and Cleared rows require `financial_planning.cleared.view` or `financial_planning.manage` (preserving legacy non-granular read compatibility).

- **Strict `General Reports` Tab Permission Gating & Reactive `useAuth()` Report Pages (`GeneralReportsPage.tsx`, `DeletedOrdersPage.tsx`, `FinancialPlanningReportPage.tsx`, `technical_tasks/routes.py`, `nav.ts`, `App.tsx`, `test_reports_rbac.py`, `ReportsRbac.test.tsx`):**
  - Removed the `general_reports.view` fallback from both `GET /technical-tasks/call-log-report`, `GET /technical-tasks/monthly-summary`, and `GeneralReportsPage.tsx` tab checks so granting only `general_reports.view` (without checking `general_reports.call_logs.view`, `general_reports.monthly_summary.view`, or `general_reports.manage`) opens `/reports/general` with zero tabs shown and zero report API calls.
  - Switched `GeneralReportsPage.tsx`, `DeletedOrdersPage.tsx`, and `FinancialPlanningReportPage.tsx` to reactive `useAuth()` (`[profile, isSuperAdmin]`) for live `PERMISSIONS_UPDATED` updates and aligned `nav.ts` & `App.tsx` view route guards for `deleted_orders` and `financial_planning`.

- **Stop Repeated `401 (Unauthorized)` Calls to `ERP_Main` (`ecosystemSession.ts`, `EcosystemSwitcher.tsx`, `Login.tsx`, `ecosystemSession.test.ts`):**
  - Added `isLocalOnlySessionId()` (`ihm-sess-*`, `ylm-sess-*`, `loc-*`) and `unauthorizedCentralSids` (`ihm_unauth_central_sids` + in-memory `establishedCentralCache`) in `ecosystemSession.ts` so local standalone sessions or uncookied central sessions that receive `401`/`403` from `POST /global/ecosystem-session/establish` or `GET /global/ecosystem-session/{id}` never keep firing repeated `401` polls on route mounts (`EcosystemSwitcher.tsx`), window focus, or 30s intervals while failing open and keeping backend revocation checks active via `X-ERP-Key`.
  - Updated `Login.tsx` to include `password` alongside `existing_session_id` in the single `establishCentralEcosystemSession(...)` call on password sign-in so `ERP_Main` sets the HttpOnly `ihm_eco_sid` cookie immediately without an initial doomed password-less `401` `POST /establish` call.

- **Eager Direct Page Imports (`Inhyma_ERP/frontend/src/App.tsx`):**
  - Replaced `React.lazy(...)` route imports and `<Suspense fallback={...Loading…}>` wrapper around `<Routes>` with direct eager module imports while preserving all `HrmsRouteGuard` permission/anyPermissions route checks and `ErrorBoundary` wrapping. Clicking any sidebar module renders its `<AppShell>` and page skeleton immediately without blanking the viewport with a full-screen `"Loading…"` message.

## [Release 2026-11-30] — Deleted Orders, General Reports & Financial Planning Report Granular RBAC (`z9y3c4d5e6f7`), Stock Transactions 3-Permission RBAC (`z9x2b3c4d5e6`) & Re-Order 3-Permission RBAC + `report.view` Removal (`z9w1a2b3c4d5`)

- **Deleted Orders (`deleted_orders`), General Reports (`general_reports`) & Financial Planning Report (`financial_planning`) Granular RBAC Matrix Ordered Under `REPORTS` (`z9y3c4d5e6f7`, `seed.py`, `permissionLabels.ts`, `sales/routes.py`, `technical_tasks/routes.py`, `financial_planning/routes.py`, `nav.ts`, `App.tsx`, `DeletedOrdersPage.tsx`, `GeneralReportsPage.tsx`, `FinancialPlanningReportPage.tsx`, `test_reports_rbac.py`, `ReportsRbac.test.tsx`):**
  - Ordered `NAV_PERMISSION_SECTIONS` `REPORTS` module cards strictly between `Re-Order` and `Cargo Overview` matching left-sidebar order: `Re-Order` (`reorder`) -> `Stock Transactions` (`stock_transactions`) -> `Deleted Orders` (`deleted_orders`) -> `General Reports` (`general_reports`) -> `Financial Planning Report` (`financial_planning`) -> `Cargo Overview` (`cargo_overview`), bringing `BOOTSTRAP_PERMISSIONS` to `456` unique active codes / `461` total entries.
  - **Deleted Orders (4 permissions):** `deleted_orders.view` (*View*), `deleted_orders.download` (*View / Download PDF*), `deleted_orders.restore` (*Restore Order*), and `deleted_orders.manage` (*Manage All*) — gating `GET /sales/deleted-orders`, `POST /sales/deleted-orders/{id}/restore`, table Order No PDF link, and Timeline Drawer `View Sales Order PDF` & `Restore Order` buttons.
  - **General Reports (4 permissions):** `general_reports.view` (*View*), `general_reports.call_logs.view` (*Tab: Technical Call Log Report*), `general_reports.monthly_summary.view` (*Tab: Open vs Closed Monthly Summary*), and `general_reports.manage` (*Manage All*) — independently gating `/technical-tasks/call-log-report`, `/technical-tasks/monthly-summary`, and tab visibility/default tab selection in `GeneralReportsPage.tsx`.
  - **Financial Planning Report (6 permissions):** `financial_planning.view` (*View*), `financial_planning.export` (*Export*), `financial_planning.update_terms` (*Action: Update Payment Terms*), `financial_planning.record_payment` (*Action: Record Payment*), `financial_planning.attach_invoice` (*Action: Attach Invoice*), and `financial_planning.manage` (*Manage All*) — enforced independently across `financial_planning/routes.py` endpoints and UI controls (`Export`, inline `+ Add` & `Edit Payment Terms`, Row Action menu items, and Detail drawer action buttons).

- **Stock Transactions 3-Permission Granular RBAC Matrix (`z9x2b3c4d5e6`, `seed.py`, `permissionLabels.ts`, `inventory/routes.py`, `api.ts`, `nav.ts`, `App.tsx`, `ProductStockPage.tsx`, `StockTransactionDetailPage.tsx`, `test_stock_transactions_rbac.py`, `StockTransactionsRbac.test.tsx`, `ProductStockPage.test.tsx`, `StockTransactionDetailPage.test.tsx`):**
  - Added `3` granular `stock_transactions.*` permissions under module `stock_transactions` (`Stock Transactions`, placed under `REPORTS` right between `RE-ORDER` and `CARGO OVERVIEW` in `/rbac` & `/users`): `stock_transactions.view` (*View*), `stock_transactions.export` (*Export*), and `stock_transactions.manage` (*Manage All*), bringing `BOOTSTRAP_PERMISSIONS` to `442` unique active codes / `447` total entries.
  - Strictly isolated Stock Transactions from `product_stock.*` and `reorder.*`: `GET /transaction-report/list`, `GET /transaction_report/list`, `GET /inventory/stock-transactions/{product_ref}` (and ledger aliases) require `stock_transactions.view | stock_transactions.manage`, `GET /inventory/product-stock/breakup` accepts `stock_transactions.view | stock_transactions.manage`, `InventoryApi.listStockTransactions()` separates report queries from `/inventory/product-stock`, `nav.ts` & `App.tsx` guard `/reports/stock-transactions*` & `/stock-transaction/list/:id` routes, and Export buttons/menu items (`ProductStockPage.tsx` in report mode & `StockTransactionDetailPage.tsx` Excel/CSV options) require `stock_transactions.export | stock_transactions.manage`.

- **Remove `REPORTS & ANALYTICS` (`report.view`) & Add 3-Permission `Re-Order` RBAC Matrix (`z9w1a2b3c4d5`, `seed.py`, `permissionLabels.ts`, `inventory/routes.py`, `nav.ts`, `App.tsx`, `ProductReorderPage.tsx`, `ProductStockPage.tsx`, `test_reorder_rbac.py`, `ReorderRbac.test.tsx`, `ProductReorderPage.test.tsx`, `NewReportModules.test.tsx`):**
  - Removed the broad `report.view` (`Reports & Analytics`) permission via Alembic migration `z9w1a2b3c4d5` (deleting `role_permissions`, `user_permissions`, `user_permission_overrides`, and `permissions` rows, removing it from `seed.py`, and adding `"report.view"` to `DEPRECATED_PERMISSION_CODES` so `REPORTS & ANALYTICS` no longer appears in `/rbac` or User Permission Overrides).
  - Added `3` granular `reorder.*` permissions under module `reorder` (`Re-Order`, ordered first under `REPORTS` in `/rbac` & `/users`): `reorder.view` (*View*), `reorder.export` (*Export*), and `reorder.manage` (*Manage All*), bringing `BOOTSTRAP_PERMISSIONS` to `439` unique active codes / `444` total entries.
  - Enforced `reorder.view | reorder.manage` on `GET /inventory/product-reorder`, `GET /product-reorder/list`, and `/inventory/product-stock/breakup`; restricted `PATCH /inventory/product-reorder/{product_id}` to `reorder.manage`; gated `/reports/re-order` & `/product-reorder/list` in `App.tsx` and `reports-re-order` + sibling `REPORTS` items (`Stock Transactions`, `Deleted Orders`, `General Reports`, `Financial Planning Report`, `Cargo Overview`) in `nav.ts` without depending on removed `report.view`; and updated `ProductReorderPage.tsx` so the `Export` button requires `reorder.export | reorder.manage` and inline Re-Order/MOQ threshold editing requires `reorder.manage` (read-only text otherwise).

## [Release 2026-11-28] — Suppliers 10-Permission Granular RBAC (`z9v0f1a2b3c4`) & Import Purchase 16-Permission Granular RBAC (`z9u9e0f1a2b3`)

- **Suppliers 10-Permission Granular RBAC Matrix (`z9v0f1a2b3c4`, `seed.py`, `permissionLabels.ts`, `suppliers/routes.py`, `nav.ts`, `App.tsx`, `Suppliers.tsx`, `SuppliersRbac.test.tsx`, `test_suppliers_rbac.py`):**
  - Added `supplier.manage` (*Manage All*) via Alembic migration `z9v0f1a2b3c4` and updated descriptions on existing `supplier.*` permissions in `BOOTSTRAP_PERMISSIONS` (`437` unique active codes / `442` total entries), yielding the complete 10-permission matrix under `PURCHASE -> Suppliers` in `/rbac` & `/users`: `supplier.view` (*View*), `supplier.create` (*+ Add New (Create)*), `supplier.import` (*Import (Sample + Import)*), `supplier.export` (*Export*), `supplier.bulk_action` (*Bulk Actions*), `supplier.grade_edit` (*Edit Grade*), `supplier.potential_edit` (*Edit Potential*), `supplier.update` (*Action: Edit*), `supplier.delete` (*Delete (Bulk)*), and `supplier.manage` (*Manage All*).
  - Fixed `app/suppliers/routes.py` so `POST /suppliers/import` requires `supplier.import | supplier.manage` (previously `supplier.create`), `POST /suppliers/upload-media` accepts `supplier.create | supplier.update | supplier.manage`, `POST /suppliers/{id}/activate` & `/deactivate` accept `supplier.update | supplier.bulk_action | supplier.manage`, `POST /suppliers/{id}/contacts` accepts `supplier.update | supplier.create | supplier.manage`, and every `supplier.*` endpoint grants access cleanly via `supplier.manage` using `require_any_permission`.
  - Updated `nav.ts` (`anyPermissions: ["supplier.view", "supplier.manage"]`), `App.tsx` (`/purchase/suppliers*` `<HrmsRouteGuard>` permissions), and `Suppliers.tsx` (`canManageAll` OR'd across all capability checks, `displayOrder` hides checkbox & `Action` columns when `!canBulkAction` / `!canUpdate`, `BulkActionsDropdown` enables `Bulk Inactive`/`Bulk Active` whenever `canBulkAction` is granted while keeping `Bulk Delete` gated by `canDelete`, `isImportPageOpen && canImport`, and `defaultAdd` gated by `canCreate`).

- **Import Purchase 16-Permission Granular RBAC & Local Purchase Isolation (`z9u9e0f1a2b3`, `seed.py`, `permissionLabels.ts`, `purchase/import_routes.py`, `financial_planning/routes.py`, `nav.ts`, `App.tsx`, `ImportPurchasePage.tsx`, `ImportPurchaseRbac.test.tsx`, `ImportPurchasePage.test.tsx`, `LocalPurchaseRbac.test.tsx`, `test_purchase_routes.py`):**
  - Added 16 granular `importpurchase.*` permissions under module `importpurchase` (`Import Purchase`, placed under `PURCHASE` in `/rbac` & `/users` right between `Local Purchase` and `Suppliers`): `importpurchase.view` (*View*), 4 stage view permissions (`importpurchase.pending.view` [*View Pending Stage*], `importpurchase.confirmed.view` [*View Confirmed Stage*], `importpurchase.received.view` [*View Received Stage*], `importpurchase.closed.view` [*View Closed Stage*]), `importpurchase.create` (*+ Add New (Create)*), `importpurchase.import` (*Import (Sample + Import)*), `importpurchase.export` (*Export*), `importpurchase.bulk_action` (*Bulk Actions*), `importpurchase.download` (*Action: Download Purchase*), `importpurchase.update` (*Action: Edit*), `importpurchase.confirm` (*Action: Confirm (Confirmed Stage)*), `importpurchase.receive` (*Action: Receive (Received Stage)*), `importpurchase.close` (*Action: Close (Closed Stage)*), `importpurchase.delete` (*Action: Delete*), and `importpurchase.manage` (*Manage All*), bringing `BOOTSTRAP_PERMISSIONS` to `436` unique active codes / `441` total entries.
  - Updated `option_lists` (`purchase.import.status`) so `pending` uses `edit: "perm:importpurchase.update"`, `delete: "perm:importpurchase.delete"`, `perm_to.confirmed: "importpurchase.confirm"`, `confirmed` uses `perm_to.received: "importpurchase.receive"` (keeping `edit: "admin"`, `delete: "admin"`), `received` uses `perm_to.closed: "importpurchase.close"` and `edit: "perm:importpurchase.update"`, and `closed` uses `edit: "perm:importpurchase.update"` (with `admin_permission="importpurchase.manage"` enforced across `check_editable`, `check_transition`, and `check_deletable`).
  - Wired `require_any_permission` and stage-level row/count isolation across all 11 `import_routes.py` endpoints (including stage-masked `GET /purchase/import-orders`, stage-checked `GET /{id}`, and `GET /{id}/bill-file` requiring `importpurchase.download | importpurchase.manage`), updated `financial_planning/routes.py` to accept `importpurchase.view` and `importpurchase.manage`, updated `nav.ts` (`import-purchases`) and `App.tsx` (`/purchase/importpurchase*`, `/purchase-order/import*`) route guards, and gated KPI cards, stage tabs (`All`, `Pending`, `Confirmed`, `Received`, `Closed`), `ADD NEW`, `Imp / Exp` (`showImport`/`showExport`), `Bulk Actions` & checkboxes, clickable `Invoice` file links, `Action (⋮)` column & menu (`Edit`, `Download Purchase`, `Confirm`/`Receive`/`Close`, `Delete`), and details-modal `View PDF`/`View Invoice` button in `ImportPurchasePage.tsx`.

## [Release 2026-11-27] — Company Logo Blank-State, HRMS/CRM/Task Notification Audit Remediation, Universal Feed Access & Announcement Notifications, Local Purchase 10-Permission Granular RBAC (`z9t8d9e0f1a2`), Discount Payments 6-Permission RBAC (`z9q5a6b7c8d9`, `z9s7c8d9e0f1`) & Unused Inquiries Removal (`z9r6b7c8d9e0`)

- **Company Logo Blank-State, Hardcoded Asset Removal & Safe Replacement (`organizations/routes.py`, `brand.ts`, `Organization.tsx`, `AppShell.tsx`, `Login.tsx`, `NetworkStatusNotifier.tsx`, `index.html`, `test_organization_logo.py`, `OrganizationLogo.test.tsx`):**
  - Removed hardcoded `frontend/public/logo.png` and `frontend/public/favicon.svg` fallback assets and eliminated every `/logo.png` fallback across `index.html`, `brand.ts`, `AppShell.tsx`, `Login.tsx`, and `Organization.tsx`.
  - Clicking **Remove Logo** calls `DELETE /api/v1/organizations/logo` (clearing `logo_url`/`logo_data` in DB and deleting the previous branding file via `delete_stored_file`), clears client caches (`setBrandLogo(null)` & `fetchOrganizationProfile()` / `resolveBrandInfo()` always sync `null` instead of keeping stale cache), and leaves the ERP Settings preview, top-left sidebar header, login header, and browser tab favicon (`BLANK_FAVICON_URL`) cleanly white/blank across open tabs (`storage` event listener).
  - Clicking **Change PNG Logo** preserves the existing logo everywhere if the user cancels the file dialog or encounters a validation/upload failure, replacing the old logo and removing the prior stored file once upload succeeds cleanly (`POST /api/v1/organizations/logo`).

- **HRMS, CRM Lead Management & Enterprise Tasks Notifications Audit & Hardening (`app/notifications/repository.py`, `app/hrms/notifications.py`, `app/hrms/{leave,site_visit,payroll}_service.py`, `app/crm/notifications.py`, `app/crm/{lead,assignment,import,quotation}_service.py`, `app/tasks/{service,recurring_worker}.py`, `AppShell.tsx`, `TasksPage.tsx`, `CrmLeadsPage.tsx`, `LeavePage.tsx`, `AttendancePage.tsx`, `ExpensesPage.tsx`, `PayrollPage.tsx`, `test_hrms_crm_tasks_notifications_comprehensive.py`, `NotificationBell.test.tsx`):**
  - **Shared Notification Layer & Bell UI:** Added defensive length clamping (`type[:50]`, `title[:255]`, `link[:255]`) in `NotificationRepository.create()` to prevent `StringDataRightTruncationError` on long titles/links; added module-specific icons in `NotificationBell` (`AppShell.tsx`) for HRMS (`🗓️`, `⏰`, `💳`, `💻`, `📍`, `💰`), CRM Leads (`🎯`, `🏆`, `📉`, `📞`, `📄`), and Enterprise Tasks (`📌`, `✅`, `💬`, `🚨`, `⏳`, `📝`, `⏸️`); removed the broken `/notification-settings` dead link in the bell footer.
  - **HRMS Notifications & Deep-Links:** Added SAVEPOINT-isolated, deduplicated notifications for leave cancellation (`notify_leave_cancelled` in `leave_service.py`), previous-assignee notification when a site visit is reassigned away (`notify_site_visit_reassigned_away` in `site_visit_service.py`), salary structure assignment/revision (`notify_salary_updated` in `payroll_service.py`), and monthly payroll approval / payslip release (`notify_payslip_published` in `payroll_service.py`); wired URL deep-link handlers on `LeavePage.tsx` (`?request_id=`), `AttendancePage.tsx` (`?regularization_id=`), `ExpensesPage.tsx` (`?expense_id=`), and `PayrollPage.tsx` (`?month=`).
  - **CRM Lead Management Notifications & Deep-Links:** Added dedicated SAVEPOINT-isolated CRM notification engine (`app/crm/notifications.py`) wired across manual lead creation (`crm_lead_assigned`), lead reassignment (`crm_lead_reassigned` to new owner + RBAC-safe `/crm/leads` `crm_lead_transferred` to former owner), automated/CSV-import distribution (single-lead alerts or concise per-salesperson batch summaries via `crm_leads_batch_assigned`), pipeline stage transitions (`crm_lead_stage_changed` + reporting-manager `crm_lead_won`/`crm_lead_lost` alerts), follow-up completion/cancellation (`crm_follow_up_completed`/`cancelled`), and sales quotation creation/status updates (`crm_quotation_created`/`status_changed`); enhanced `CrmLeadsPage.tsx` deep-linking to support `?lead_id=` and `?drawerTab=`.
  - **Enterprise Task Notifications & Background Worker:** Wired `TaskService.check_task_deadlines(user_id=None)` and `TaskService.check_expired_holds()` into hourly `RecurringTaskWorker._run_once()` so standard task deadlines, escalation SLAs, synced CRM follow-up due dates, and expired holds dispatch automatically without manual triggers; added 20h deduplication to `check_expired_holds()`; eliminated duplicate `comment_added` notifications when a user is `@mentioned` in task/subtask/escalation comments; fixed escalation comment and recurring escalation links to include `&drawerTab=escalations`; excluded self-escalation notifications; added notifications for subtask reassignments (`update_subtask`), duplicated tasks (`duplicate_task`), and bulk actions (`ASSIGN`, `ADD_WATCHER`, `STATUS -> DONE`); ensured `auto_commit=True` recurring generation/reminder/escalation notifications commit cleanly; fixed `TasksPage.tsx` to reset `initialDrawerTab` to `"details"` when navigating from an escalation link to a standard task link.

- **Universal Feed Access & Company/Department Announcement Notifications (`app/feed/rbac.py`, `app/feed/service.py`, `scripts/seed.py`, `frontend/src/lib/auth.ts`, `frontend/src/components/AppShell.tsx`, `test_feed_remediation_pg18.py`, `test_feed_interact_rbac_remediation.py`, `FeedInteractPermissions.test.tsx`, `NotificationBell.test.tsx`):**
  - Made Feed (`feed.view` and `feed.interact`) available by default to every active authenticated Inhyma user regardless of department/role (including custom departments and HR), while preserving strict explicit deny overrides (`deny:feed.view`, `deny:feed.interact`) and keeping `feed.create` / `feed.manage` gated by RBAC permissions.
  - Updated `FeedService._filter_users_with_feed_view` so all active login recipients in company-wide (`ALL`) or targeted department-level (`SELECTED`) audiences receive persistent `feed_announcement` notifications (plus real-time WebSocket delivery) without requiring explicit `feed.view` role grants, while preserving confidential department isolation and explicit `deny:feed.view` exclusions.
  - Enhanced `FeedService._notify_post_publication` and `update_post` to title department-level notifications explicitly as `Department Announcement (<Departments>): <Title>` (safely clamped to 255 chars), notify newly added recipients when a published post's audience expands, display `📢` / `💬` / `✉️` Feed icons in `NotificationBell`, and refresh unread counts immediately on login switches.

- **Local Purchase 10-Permission Granular RBAC & Import Purchase Separation (`z9t8d9e0f1a2`, `seed.py`, `permissionLabels.ts`, `purchase/local_routes.py`, `financial_planning/routes.py`, `nav.ts`, `App.tsx`, `LocalPurchasePage.tsx`, `LocalPurchaseRbac.test.tsx`, `LocalPurchasePage.test.tsx`, `test_purchase_routes.py`):**
  - Standardized 10 granular `localpurchase.*` permissions (`localpurchase.view` [*View*], `localpurchase.create` [*+ Add New (Create)*], `localpurchase.import` [*Import (Sample + Import)*], `localpurchase.export` [*Export*], `localpurchase.bulk_action` [*Bulk Actions*], `localpurchase.download` [*Action: Download Purchase*], `localpurchase.update` [*Action: Edit*], `localpurchase.confirm` [*Action: Confirm (Add Stock)*], `localpurchase.delete` [*Action: Delete*], and `localpurchase.manage` [*Manage All*]), bringing `BOOTSTRAP_PERMISSIONS` to `420` unique active codes / `425` total entries.
  - Updated `option_lists` (`purchase.local.status` `pending` rule) so `delete` uses `perm:localpurchase.delete` (with `admin_permission="localpurchase.manage"` enforced across `check_editable`, `check_transition`, and `check_deletable`), strictly isolated `nav.ts` (`local-purchases`) and `/purchase/localpurchase*` routes in `App.tsx` from `purchase.view`, enforced `require_any_permission` across all 10 `local_routes.py` endpoints including `GET /{id}/bill-file` (`localpurchase.download` / `manage`), and gated `+ ADD NEW`, `Imp / Exp` (`showImport`/`showExport`), `Bulk Actions` & selection checkboxes (`Confirm Selected` / `Delete Selected`), `Action (⋮)` column & menu (`Edit`, `Download Purchase`, `Confirm`, `Delete`), and details-modal `Bill File` download button in `LocalPurchasePage.tsx`.

- **Discount Payments 6-Permission Granular RBAC & Strict Separation from Sales Process (`z9q5a6b7c8d9`, `z9s7c8d9e0f1`, `seed.py`, `rbac/repository.py`, `permissionLabels.ts`, `sales/routes.py`, `nav.ts`, `App.tsx`, `DiscountPaymentsPage.tsx`, `DiscountPaymentsRbac.test.tsx`, `test_wave1_sales_security.py`):**
  - Standardized 6 dedicated `discount_payment.*` permissions (`discount_payment.view` [*View*], `discount_payment.pending.view` [*View Pending*], `discount_payment.completed.view` [*View Completed*], `discount_payment.adjust` [*Action: Adjust Discount*], `discount_payment.payments.view` [*Action: List Payments*], and `discount_payment.manage` [*Manage All*]); retired `discount_payment.action.view` (`z9s7c8d9e0f1`, added to `DEPRECATED_PERMISSION_CODES`) so the `Action` (`⋮`) column appears automatically whenever `Adjust Discount`, `List Payments`, or `Manage All` is granted and hides completely on view-only roles.
  - Decoupled `View` (`discount_payment.view`), `View Pending` (`discount_payment.pending.view`), and `View Completed` (`discount_payment.completed.view`) cleanly in both `DiscountPaymentsPage.tsx` and `list_discount_payments` (`sales/routes.py`): `discount_payment.view` alone renders ONLY the `All` tab (hiding `Pending` / `Completed` tabs and rejecting `?status=pending|completed` with `403`), single stage views render only their matching tab and SQL rows, and installment `payments` ledger data is stripped on `GET /sales/discount-payments` unless `discount_payment.payments.view` or `discount_payment.manage` is held.
  - Completely removed `saleorder.*`, `crm.leads.*`, and `report.view` from `_DISCOUNT_PAYMENT_VIEW_PERMS`, `_DISCOUNT_PAYMENT_WRITE_PERMS`, `nav.ts` (`discount-payments`), and `App.tsx` (`/discount-payments/list`, `/sale-discount/list`) so granting `saleorder.view` (or `saleorder.manage`) never exposes Discount Payments in the sidebar or API (`403 Forbidden`), and added `discount_payment` under `SALE` in `NAV_PERMISSION_SECTIONS` right after `saleorder`.

- **Unused Inquiries & Quotations RBAC Removal (`z9r6b7c8d9e0`, `seed.py`, `rbac/repository.py`, `permissionLabels.ts`, `DiscountPaymentsRbac.test.tsx`):**
  - Removed the 8 unused `inquiry.*` and `quotation.*` permissions (`inquiry.{view,create,update,delete,approve}`, `quotation.{create,approve,delete}`) from `BOOTSTRAP_PERMISSIONS` (`412` unique active codes / `417` total entries after `z9s7c8d9e0f1`), `USER_DEFAULT_PERMISSIONS`, `MODULE_NAMES`, `NAV_PERMISSION_SECTIONS` (`SALE` now lists exclusively `Proforma Invoices`, `Sales Process & Orders`, and `Discount Payments`), and `permissions` / `role_permissions` / `user_permissions` / `user_permission_overrides` tables, and added them to `DEPRECATED_PERMISSION_CODES` so `/rbac` and Override modals no longer render `INQUIRIES & QUOTATIONS`.

## [Release 2026-11-23 / 2026-11-26] — Granular RBAC Matrices for Masters, Proforma & Sales Process (`z9e3f4a5b6c7`–`z9j8a9b0c1d2`), Proforma/Discount Decoupling, Left-Sidebar Navigation Alignment & Search Bar

- **Product Master 8-Permission Granular RBAC (`z9e3f4a5b6c7`, `seed.py`, `permissionLabels.ts`, `products/routes.py`, `price_list/routes.py`, `inventory/routes.py`, `events/routes.py`, `Products.tsx`, `App.tsx`, `ProductMasterRbac.test.tsx`):**
  - Standardized 8 independent `product.*` permissions (`product.view`, `product.create`, `product.update`, `product.delete`, `product.export`, `product.import`, `product.bulk_action`, `product.manage`) across backend routers and `Products.tsx`.
  - Independently gated `+ ADD NEW` (`product.create`), `Imp / Exp` sub-items (`SAMPLE FILE` + `IMPORT` via `product.import`; `EXPORT` via `product.export`; parent hidden when neither is granted), row selection checkboxes & `Bulk Actions` (`product.bulk_action`, with `Bulk Delete` requiring `product.delete`), `Action` -> `Edit` & drawer `Edit Product` / machine-spare `SELECT DATA` / `REMOVE DATA` (`product.update`), and full administrative access (`product.manage`). Backend `/activate` and `/deactivate` accept `product.update | product.bulk_action | product.manage`, while `/bulk-delete` requires both `product.delete` and `product.bulk_action` (or `product.manage`).

- **Categories, Sub-Categories & Brands 9-Permission Granular RBAC (`z9f4a5b6c7d8`, `z9g5a6b7c8d9`, `z9h6a7b8c9d0`, `seed.py`, `permissionLabels.ts`, `MasterPage.tsx`, `Categories.tsx`, `SubCategories.tsx`, `Brands.tsx`, `product_categories/routes.py`, `product_sub_categories/routes.py`, `brands/routes.py`, `CategoriesRbac.test.tsx`, `SubCategoriesRbac.test.tsx`, `BrandsRbac.test.tsx`):**
  - Added `*.status_edit` and `*.manage` alongside `view`, `create`, `update`, `delete`, `export`, `import`, `bulk_action` across `category.*`, `subcategory.*`, and `brand.*`.
  - Upgraded `MasterPage.tsx` with `statusPermission`, `${permissionPrefix}.manage`, `Imp / Exp` child gating, `Bulk Actions` & checkbox hiding, and automatic `ACTION` column hiding when zero row actions are permitted; `/activate` and `/deactivate` routes accept `*.update | *.status_edit | *.bulk_action | *.manage`.

- **Proforma Invoices 15-Permission Granular RBAC & Discount Payments Isolation (`z9i7a8b9c0d1`, `seed.py`, `permissionLabels.ts`, `sales/routes.py`, `proforma_service.py`, `ProformaInvoicesPage.tsx`, `nav.ts`, `App.tsx`, `ProformaInvoicesRbac.test.tsx`, `test_proforma_invoice.py`):**
  - Added 15 `proforma.*` permissions (`proforma.view`, stage views `proforma.{pending,admin_approved,confirmed,cancelled}.view`, `proforma.create`, `proforma.action.view`, `proforma.download`, `proforma.details.view`, `proforma.update`, stage transitions `proforma.{approve,confirm,cancel}`, `proforma.delete`, and `proforma.manage`) with stage-specific editability (`pending` for editors; `admin_approved` additionally requiring `proforma.approve` or `proforma.manage`).
  - Removed `proforma.approve` leakage from `_DISCOUNT_PAYMENT_VIEW_PERMS`, `_DISCOUNT_PAYMENT_WRITE_PERMS` (`sales/routes.py`), `nav.ts`, and `App.tsx` so Proforma permissions never expose the Discount Payments ledger.

- **Left-Sidebar Navigation Section Alignment & Live RBAC Search (`permissionLabels.ts`, `Rbac.tsx`, `Users.tsx`, `RbacNavAlignment.test.tsx`):**
  - Added `NAV_PERMISSION_SECTIONS`, `NAV_PERMISSION_SECTION_ORDER`, `sortModulePermissions`, and `filterNavPermissionSections` so `/rbac` (Department Permissions & Manager Permission Overrides) and `/users` (User Permission Overrides) organize all module cards in exact left-sidebar order (`DASHBOARD` -> `TASK` -> `CONTACT` -> `CRM` -> `INVENTORY` -> `SALE` -> `PURCHASE` -> `REPORTS` -> `HRMS` -> `USER MANAGEMENT` -> `SETTINGS — MASTERS` -> `SETTINGS — SYSTEM`, with `OTHER` fallback) and semantically sort permissions inside every card.
  - Added an inline search bar (`Search module or permission...` with `✕` clear button) in the Department Permissions header beside `Select All`.

- **Sales Process & Orders 25-Permission Granular RBAC (`z9j8a9b0c1d2`, `seed.py`, `permissionLabels.ts`, `sales/process_routes.py`, `sales/service.py`, `SaleProcessList.tsx`, `SaleProcessDetailModal.tsx`, `nav.ts`, `App.tsx`, `SaleProcessRbac.test.tsx`, `test_saleorder_rbac.py`):**
  - Added 25 granular `saleorder.*` permissions (bringing `BOOTSTRAP_PERMISSIONS` in `backend/scripts/seed.py` to `414` unique codes / `419` total entries across `z9e3f4a5b6c7`–`z9j8a9b0c1d2`): `saleorder.view`, 9 stage view gates (`saleorder.{pending,sales_confirmed,admin_approved,acc_confirmed,gatepass_created,dispatched,gatepass_cancelled,lr,cancelled}.view`), `saleorder.create`, `saleorder.export`, `saleorder.details.view`, `saleorder.action.view`, `saleorder.update`, `saleorder.duplicate`, `saleorder.download`, `saleorder.files`, stage transition gates (`saleorder.confirm`, `saleorder.approve`, `saleorder.accounts`, `saleorder.warehouse`), `saleorder.cancel`, `saleorder.delete`, and `saleorder.manage`.

## [Release 2026-11-21 / 2026-11-23] — RBAC Auto-Save 500 Resilience, Product Stock RBAC (`z9b0c1d2e3f4`), Stock Adjustment RBAC (`z9c1d2e3f4a5`), & Stock Transfer Granular RBAC + Portaled Action Menu (`z9d2e3f4a5b6`)

- **RBAC Permission Toggle 500 Resilience & Idempotency (`app/core/exception_handlers.py`, `app/rbac/repository.py`, `app/audit/service.py`, `app/rbac/routes.py`, `frontend/src/pages/Rbac.tsx`, `RbacAutoSave.test.tsx`):**
  - Updated `_is_database_unavailable_error` (`app/core/exception_handlers.py`) to classify `InterfaceError`, invalidated `DBAPIError`, and transient `asyncpg` connection/interface errors as HTTP `503 Service Unavailable` (`SERVICE_UNAVAILABLE`) alongside `OperationalError` and `SATimeoutError`.
  - Wrapped `RoleRepository.add_permission` and `UserPermissionRepository.add_permission` (`app/rbac/repository.py`) in savepoints (`begin_nested()`) with `IntegrityError` recovery so duplicate/concurrent permission grants remain idempotent, added `UserRoleRepository.list_user_ids_for_role`, wrapped `audit_repository.create` (`app/audit/service.py`) in `session.begin_nested()`, and moved `request.state.audit_logged = True` after `session.commit()` across RBAC routes (`app/rbac/routes.py`).
  - Updated `Rbac.tsx` to pass `{ idempotent: true }` on `POST /rbac/roles/{id}/permissions` and `PUT /rbac/roles/{id}/permissions/bulk` so transient `500`/`503` responses retry automatically without surfacing spurious failure banners.

- **Product Stock Granular RBAC (`z9b0c1d2e3f4`, `seed.py`, `permissionLabels.ts`, `nav.ts`, `App.tsx`, `app/inventory/routes.py`, `ProductStockPage.tsx`):**
  - Added `product_stock.view` (*View*), `product_stock.export` (*Export*), and `product_stock.manage` (*Manage All*), enforced across `/product-stock/list` route/sidebar guards, `GET /inventory/product-stock*`, and header `Export` CSV downloads while preserving cross-module stock read access for commercial/order creators.

- **Stock Adjustment Granular RBAC (`z9c1d2e3f4a5`, `seed.py`, `permissionLabels.ts`, `nav.ts`, `App.tsx`, `app/inventory/routes.py`, `StockAdjustmentPage.tsx`):**
  - Added 6 granular permissions: `stock_adjustment.view`, `stock_adjustment.create` (*Add New (Stock In, Stock Out)*), `stock_adjustment.export`, `stock_adjustment.delete`, `stock_adjustment.download` (*Downloads*), and `stock_adjustment.manage` (*Manage All*), gating `/stock-adjustment` routes, header actions, row `ACTION` (`Delete`, `Download`) menu items, and backend CRUD/PDF routes.

- **Stock Transfer 14-Permission RBAC Matrix & Viewport-Aware Action Menu Portal (`z9d2e3f4a5b6`, `seed.py`, `permissionLabels.ts`, `nav.ts`, `App.tsx`, `app/inventory/routes.py`, `StockTransferPage.tsx`):**
  - Added 14 granular permissions (bringing `BOOTSTRAP_PERMISSIONS` to `377` codes / `382` total DB permissions with retained legacy codes): `stock_transfer.view`, `stock_transfer.create`, `stock_transfer.export`, `stock_transfer.bulk_action`, `stock_transfer.cancel`, `stock_transfer.download`, stage views (`stock_transfer.pending.view`, `stock_transfer.confirmed.view`, `stock_transfer.received.view`, `stock_transfer.cancel.view`), stage transitions (`stock_transfer.pending`, `stock_transfer.confirmed`, `stock_transfer.received`), and `stock_transfer.manage`.
  - Enforced per-stage query/tab isolation on `GET /inventory/stock-transfer`, `GET /inventory/stock-transfer/{id}`, per-target stage permissions on `PATCH /inventory/stock-transfer/{id}/status` and `POST /inventory/stock-transfer/{id}/receive-to-main`, auto-selected the first permitted tab on `StockTransferPage.tsx`, and hid Selection Checkboxes / `ACTION` column automatically when zero bulk/row actions are permitted.
  - Moved the `StockTransferPage.tsx` row `⋮` action popup into a viewport-aware `document.body` `createPortal` (`position: fixed`) with `spaceBelow < 210` flip calculation, `onMouseDown` propagation stop, and scroll dismissal so menus open cleanly downward without being clipped by `.transfer-table-wrap` or overlapping sticky headers/`Search...`.

## [Release 2026-11-20 / 2026-11-21] — Zero-Permission DB Isolation & Live Sync, Instant RBAC Auto-Save (Departments & User Overrides), Granular Companies RBAC (`z8a9b0c1d2e3`), Remove Shipment Planning RBAC & Dead UI (`z6e7f8a9b0c1`), & Granular Technician Ops RBAC Matrix (`z5d6e7f8a9b0`, `z7f8a9b0c1d2`)

- **Zero-Permission Isolation & Real-Time Client Permission Sync (`auth/service.py`, `rbac/routes.py`, `users/routes.py`, `auth.ts`, `api.ts`, `AppShell.tsx`, `App.tsx`):**
  - Fixed `verify_access_token` in `app/auth/service.py` so database users with `0` effective permissions (`live_permissions == set()`) never resurrect stale JWT `perms` or `"*"` admin claims (`test_zero_permission_db_user_never_resurrects_stale_jwt_claims` in `tests/test_rbac_security.py`).
  - Added real-time `PERMISSIONS_UPDATED` WebSocket push on `user:{id}` across RBAC role/user permission mutations and user role assignments (after DB commit).
  - Updated frontend `Auth.syncProfile`, `api.ts` (`setForbiddenHandler` on HTTP `403`), `AppShell.tsx` (sync on `PERMISSIONS_UPDATED`, `403`, focus/visibility, cross-tab `storage` events, and 5s route-navigation cooldown), and reactive `useAuth()` inside `HrmsRouteGuard` (`App.tsx`) + guarded `/user/addEdit` so unpermitted modules disappear from navigation and redirect to `/403` immediately (`PermissionSyncVisibility.test.tsx`).

- **Instant Auto-Save for Department Permissions & User Permission Overrides (`rbac/routes.py`, `rbac/service.py`, `rbac/repository.py`, `rbac/schemas.py`, `rbacOverrides.ts`, `Rbac.tsx`, `Users.tsx`):**
  - Added atomic `PUT /api/v1/rbac/roles/{role_id}/permissions/bulk` endpoint (with `roles_permissions.action` gate, `super_admin` guard, and deprecated-code checks) to support fast single-transaction bulk department permission toggles.
  - Enabled immediate serialized auto-save in **Departments & Permissions** (`Rbac.tsx` for existing departments: single checkbox toggle -> `POST`/`DELETE /rbac/roles/{id}/permissions`; `Select Group`/`Deselect Group` & `Select All`/`Deselect All` -> `PUT /rbac/roles/{id}/permissions/bulk`; debounced `PATCH /rbac/roles/{id}` for Department Details; removed `Save Department`/`Cancel` buttons on existing departments and kept `Create Department` strictly for new department creation) and in **Manage Permission Overrides** (both `Users.tsx` and manager overrides in `Rbac.tsx`: checkbox toggle, `Select Group`, `Grant All`, `Deny All`, `Reset to Departments` -> `PUT /rbac/users/{id}/permissions/bulk` via shared `syncUserPermissionOverrides`), with live `Saving...` / `Auto-saved` / `Save failed` badges, automatic server rollback on error, and removal of manual Save buttons.

- **Granular Companies RBAC Matrix (`z8a9b0c1d2e3`, `seed.py`, `permissionLabels.ts`, `companies/routes.py`, `App.tsx`, `Companies.tsx`):**
  - Added `company.quick_add` (`+ Quick Add`) and `company.manage` (`Manage All`) alongside `company.{view,create,update,delete,export,import,bulk_action,grade_edit,potential_edit}` (bringing `BOOTSTRAP_PERMISSIONS` to `349` unique codes / `354` total entries).
  - Split `+ QUICK ADD` (`company.quick_add`) from `+ ADD NEW` (`company.create`), removed `company.update` leakage from `Grade Edit` (`company.grade_edit`) and `Potential Edit` (`company.potential_edit`), removed accidental `supplier.*` permission leakage from `Companies.tsx` and `companies/routes.py` mutations, fixed `POST /companies/import` to require `company.import | company.manage`, allowed `Bulk Actions` (`Activate` / `Deactivate`) under `company.bulk_action`, showed `Imp / Exp` parent button only when `Import` or `Export` is granted (`Import` covers both `SAMPLE FILE` + `IMPORT`), and automatically hid selection checkboxes and the `ACTION` column when `Bulk Action` / `Action: Edit` are unpermitted.

- **Shipment Planning RBAC & UI Removal (`z6e7f8a9b0c1`, `seed.py`, `permissionLabels.ts`, `nav.ts`):**
  - Removed the 9 unused `planning.*` permissions (`planning.{view,sheet.manage,column.manage,row.manage,cell.edit,textyn.edit,approvaldate.edit,colorstatusred.edit,colorstatusgreen.edit}`) from `BOOTSTRAP_PERMISSIONS`, `USER_DEFAULT_PERMISSIONS`, and existing PostgreSQL `permissions` / `role_permissions` / `user_permissions` / `user_permission_overrides` tables, filtered them via `DEPRECATED_PERMISSION_CODES`, removed `planning` labels from `MODULE_NAMES` / `FULL_CODE_LABELS` / `nav.ts`, and deleted the unrouted `Planning.tsx` and `types/planning.ts` frontend files (matching the already-removed `/planning` route and unmounted backend router).

- **20-Permission Technician Operations Matrix & Legacy Create Removal (`z5d6e7f8a9b0`, `z7f8a9b0c1d2`, `seed.py`, `permissionLabels.ts`, `technician_operations/routes.py`, `App.tsx`, `TechnicianOperationsPage.tsx`):**
  - Added 17 granular permissions on top of `technician_operations.{view,update,manage}` and removed the redundant legacy `technician_operations.create` permission (`z7f8a9b0c1d2`, bringing `BOOTSTRAP_PERMISSIONS` to `347` unique codes / `352` total entries):
    - **Tabs:** `technician_operations.gatepasses.view`, `technician_operations.wallets.view`, `technician_operations.warranty.view`.
    - **Header CTAs:** `technician_operations.gatepass.create` (`+ Issue Outward Gatepass`), `technician_operations.wallet.create` (`Record Wallet Transaction`), `technician_operations.warranty.create` (`Register Machine Warranty`).
    - **Gatepass Row Action Buttons (each independently toggleable; `Actions` column hides automatically when none are granted):** `technician_operations.gatepass.return`, `technician_operations.gatepass.draft_so`, `technician_operations.gatepass.create_so`, `technician_operations.gatepass.link_so`, `technician_operations.gatepass.print`, `technician_operations.gatepass.details`.
    - **Wallet Balances & Card Actions:** `technician_operations.wallet.balances.view` (`Technician Live Wallet Balances (Cash in Hand)` section & `GET /wallet/summaries`), `technician_operations.wallet.collect` (`+ Collect`), `technician_operations.wallet.handover` (`Handover`), `technician_operations.wallet.expense` (`Expense`), plus per-`transaction_type` enforcement on `POST /wallet/transactions`.
    - **Warranty Validator:** `technician_operations.warranty.validate` (`Live Machine Serial Warranty Validator` widget & `Verify Serial` lookup).
  - Auto-selects the first permitted tab when visiting `/technician-operations` and avoids firing `403` requests for hidden tabs or hidden wallet balance summaries.

## [Release 2026-11-19] — Granular Payments Module RBAC Matrix (`z4c5d6e7f8a9`)

- **Typable + Dropdown Comboboxes Across Technician Ops (`TechnicianOperationsPage.tsx`):**
  - Replaced the separate `<select>` + `<input>` under `Master Catalog / Part Name *` in **Issue Outward Spare Parts Gatepass** (`Spare Parts to Issue`) with a unified portaled `SparePartCombobox` (`Select or type spare part...`) supporting both searchable grouped catalog dropdown selection (`Compatible with <Machine>` and `Master Spare Parts & Products` with live `Avail` counts) and direct custom part-name entry.
  - Replaced all native `<input list="tech-ops-*-datalist">` inputs (`Technician Name *`, `Customer Company`, `Machine Model`, `Machine Serial Number`, `Sales Order Number *`, `Installation City`, and lookup filters) with a unified portaled `TypableLookupCombobox` so every hybrid write+dropdown field renders a clean white searchable dropdown instead of native browser datalist popups.
- **9-Permission Payments Matrix (`z4c5d6e7f8a9`, `seed.py`, `permissionLabels.ts`, `technical_tasks/routes.py`, `App.tsx`, `PaymentsPage.tsx`):**
  - Added `payment.pending.view` (`View Pending Tab`), `payment.completed.view` (`View Completed Tab`), `payment.action.view` (`View Action Column (⋮)`), and `payment.details.view` (`Action: View Details`) alongside `payment.view` (`View`), `payment.create` (`+ Add New (Create)`), `payment.delete` (`Delete`), `payment.update` (`Action: Record Payment`), and `payment.manage` (`Manage All`), bringing bootstrap permissions to `340` unique codes.
  - Enforced `payment.pending.view` and `payment.completed.view` on `GET /api/v1/technical-tasks?payment_collected=...` for Payments-only callers, gated `/payments` route via `payment.view | payment.manage`, gated `Action` (`⋮`) column, `View Details` (menu item, clickable company-name link, and `Payment Details` modal), and `Record Payment` (in both `⋮` and `Payment Details` modal footer), and auto-selected the first permitted tab when `Pending` is hidden.

## [Release 2026-11-18] — 3-Module RBAC Split (`w0b1c2d3e4f5`), Granular Technical Task Permissions (`x1c2d3e4f5a6`, `y1d2e3f4a5b6`), Fixed `Technician` `SYSTEM` Department (`z2a3b4c5d6e7`), and Centered Modal / Gatepass Table UI Polish

### 1. Separated RBAC Across Technical Tasks, Payments & Technician Gatepass/Wallet (`w0b1c2d3e4f5`)
- **Independent Permission Groups (`seed.py`, `permissionLabels.ts`, `nav.ts`, `App.tsx`, `routes.py`):**
  - Split **Technical Tasks** (`technicaltask.*`), **Payments** (`payment.{view,create,update,delete,manage}`), and **Technician Gatepass & Wallet Management** (`technician_operations.{view,create,update,manage}`) into completely independent RBAC modules so `technicaltask.*` no longer unlocks `/payments` or `/technician-operations`, and `payment.*` / `technician_operations.*` no longer unlock unrelated modules.
  - Preserved all internal cross-module integrations (e.g., Technical Task `Self collect` sync & reversal in `TechnicianWalletTransaction`, `PaymentsPage` billing/collection updates, serial lookups, and Sales Order Gatepass stock handoff) without requiring cross-module UI permissions.

### 2. Granular Technical Tasks Tabs, Action Column & Stage Action Permissions (`x1c2d3e4f5a6`, `y1d2e3f4a5b6`)
- **16-Permission Technical Tasks Matrix (`technical_tasks/routes.py`, `TechnicalTasksPage.tsx`, `TechnicalTaskDetailPage.tsx`):**
  - Added granular permissions for `Pending`, `Approved`, `Completed`, and `Cancel` tabs (`technicaltask.{pending,approved,completed,cancel}.view`), header buttons (`technicaltask.create` `+ Add New`, `technicaltask.bulk_action` `Bulk Actions`), the `ACTION` (`⋮`) column (`technicaltask.action.view`), `Call Logs` (`technicaltask.call_logs.view`), stage actions (`technicaltask.approve`, `technicaltask.complete`, `technicaltask.cancel`, `technicaltask.reopen`), `Edit` (`technicaltask.update`), `Delete` (`technicaltask.delete`), and `Manage All` (`technicaltask.manage`).
  - Removed obsolete `technicaltask.export` (`y1d2e3f4a5b6`) after Export was removed from the Technical Tasks module.

### 3. Shift Technicians From Masters Into Fixed `Technician` `SYSTEM` Department (`z2a3b4c5d6e7`)
- **System Role & Removal of Technicians Master (`app/rbac/{service,routes}.py`, `seed.py`, `z2a3b4c5d6e7_shift_technicians_master_to_system_department.py`):**
  - Promoted `technician` (displayed as `Technician` with `SYSTEM` badge alongside `Admin` [`super_admin`] and `User` [`user`]) to a reserved fixed `SYSTEM` department (`RESERVED_ROLE_NAMES`). Admins assign or remove existing `User` accounts in `/rbac` (**Users in this Department**) or `/users` (**Departments**).
  - Removed `/masters/technicians` (`Masters > Technicians` sidebar item, `Technicians.tsx`, `backend/app/masters/technicians/`, `Trash` registration, and the 7 `technician.*` Master permissions — bringing bootstrap permissions to `325` unique codes), redirected legacy URLs to `/rbac`, dropped `technicians`, and re-pointed `technician_gatepasses.technician_id` and `technician_wallet_transactions.technician_id` foreign keys to `users.id`.
  - Added `GET /api/v1/rbac/technicians/lookup` (`get_current_user`) and updated `TechnicalTasksPage.tsx`, `TechnicalTaskService._sync_self_collect_wallet()`, and `TechnicianOperationsRepository` (`get_lookups`, `_resolve_technician`, `get_technician_wallet_summaries`) to resolve active `User` members of the `technician` department.
- **Alembic Merge Revision (`z3b4c5d6e7f8`):** Merged `w0a1b2c3d4e5` (CRM Phase 2 integrity & isolation) and `z2a3b4c5d6e7` into single Alembic head `z3b4c5d6e7f8`.

### 4. Centered Modal Single-Scroll & Gatepass Spare-Parts Table UI Fixes (`style.css`, `TechnicianOperationsPage.tsx`)
- **Centered Dialog Modal Scrollbar Fix (`frontend/src/styles/style.css`):** Scoped `.modal-card:not(.modal-dialog-card) form` and `:not(.form-actions):not(.modal-footer)` to drawers only, and styled `.modal-dialog-card form:not(.payment-modal-form)` cleanly so centered `<Modal variant="center">` forms (such as **Record Technician Wallet Transaction**) no longer generate stacked per-field vertical scrollbars.
- **Outward Gatepass Spare-Parts Table Layout (`frontend/src/pages/TechnicianOperationsPage.tsx` & `style.css`):** Set `tableLayout: "fixed"` with `whiteSpace: "normal"` and vertical flex stacks inside **Spare Parts to Issue** and **Reconcile Issued Parts**, added `display: block; box-sizing: border-box;` on `.form-control` and compact `.form-control-sm` sizing, preventing the catalog selector and Part Name input from overflowing horizontally into `Code & Stock`.

## [Release 2026-11-17] — Full-Stack `Cargo Overview` Module (`z9a0b1c2d3e4`), Standardized Filter-Above-Table & Export UI, and Cross-ERP `ImportPurchase` Sync Adapter

### 1. Cargo Overview Full-Stack Architecture (`app/cargo_overview/*`, `z9a0b1c2d3e4`, `CargoOverviewPage.tsx`, `cargoOverview.ts`)
- **Database Schema & Alembic Migration (`z9a0b1c2d3e4_create_cargo_overviews.py`):**
  - Created `cargo_overviews` table keyed by normalized `consignment_key`, persisting shipment metadata (`display_title`, `invoice_or_order_no`, `batch_no`, `supplier_name`, `warehouse`, `ordered_date`, `etd_origin_date`, `eta_port_date`, `expected_arrival_date`, `forwarder_name`, `clearing_agent_name`, `cargo_remarks`) alongside `documents_json`, `checklist_json`, `finance_lines_json`, and `products_json`.
- **Pluggable Data Extraction Layer & Service (`app/cargo_overview/{constants,extractor,models,schemas,service,routes}.py`, `main.py`, `router.py`):**
  - Added `CargoDataExtractor` (`extractor.py`) to cleanly decouple upstream source-module extraction from `cargo_overviews` persistent overlays.
  - Provisioned `/api/v1/cargo-overview` endpoints (`GET ""`, `GET /detail`, `POST ""`, `PATCH /checklist`, `POST /documents`, `DELETE /documents`, `GET /export`) and private upload directory `uploads/private/cargo_overview` (`main.py`).
- **Granular RBAC Permissions (`backend/scripts/seed.py`, `frontend/src/lib/permissionLabels.ts`):**
  - Registered `report.view` and 8 granular `cargo_overview.*` permissions (`cargo_overview.view`, `cargo_overview.finance.view`, `cargo_overview.gallery.view`, `cargo_overview.gallery.upload`, `cargo_overview.gallery.delete`, `cargo_overview.cargo_status.view`, `cargo_overview.cargo_status.edit`, `cargo_overview.product_summary.view`) with `report.view` fallback support.
- **Unified List + Detail UI with Standardized Filter & Export (`CargoOverviewPage.tsx`, `App.tsx`):**
  - **List View (`/reports/cargo-overview`):** Streamlined `.page-header` with `#556987` funnel `.btn-filter-toggle` and golden-amber `.btn-imp-exp` `Export` button (client-side UTF-8 BOM `.csv` export of active filtered rows); collapsible filter panel above the table card (`Ordered Date Range`, `ETD Origin Date Range`, `ETA Port Date Range` via `DateRangePicker`, `Warehouse`, `Finance Status`, `Forwarder Name`, `Clearing Agent`, `Reset` `.btn-filter-reset`, `Search` `.btn-filter-search`); dynamic Warehouse tabs + `All` / `Pending` / `Cleared` stage pills; `items/page` (`25`/`50`/`100`); 15-column consignment table with inline `Cargo Remark`, `Consignment Details` gallery modal, and `Shipment Checklist Details` modal.
  - **Detail View (`/reports/cargo-overview?key=...` & `/reports/cargo-overview/detail/:key`):** Inline-editable Header Metadata Strip plus **Section 1: Finance Planning** (`INR` `₹` & `USD` `$`, zero `UGX`, colored party badges), **Section 2: Consignment Gallery** (4-column grid of 22 upload/download/delete document slots), **Section 3: Cargo Status — Shipment Checklist Details** (12 optimistic Yes/No checklist cards + `Cargo Remark`), and **Section 4: Product Summary**.
- **Automated Verification:** Verified with `backend/tests/test_cargo_overview.py` (3/3 passing), `frontend/src/pages/__tests__/NewReportModules.test.tsx` (6/6 passing), and `tsc --noEmit` (0 errors).

### 2. Yinglima -> Inhyma `ImportPurchase` Sync Adapter & Daily Exchange Rate Helper (`app/integration/adapters/import_purchase.py`, `app/common/currency.py`, `sync_engine.py`)
- Added `ImportPurchase` entity sync adapter (`Yinglima -> Inhyma`) to automatically create, update, or cancel pending `ImportPurchase` records in `Inhyma_ERP` when a `Yinglima_ERP` `SaleOrder` for buyer Inhyma is confirmed, updated, reverted, or cancelled, supported by `fetch_daily_rates()` / `get_usd_to_inr_rate()` in `app/common/currency.py` and verified in `backend/tests/test_import_purchase_sync_adapter.py`.

### 3. Feed Privacy & 1:1 Direct Messaging Remediation (`v9a0b1c2d3e4`, `app/feed/*`) & HRMS Attendance Regularization Self-Approval (`app/hrms/*`)
- **Feed Module Remediation (`FEED-AUD-01`..`FEED-AUD-12`, `backend/app/feed/rbac.py`, `models.py`, `routes.py`, `schemas.py`, `service.py`):**
  - Enforced 23-endpoint Feed RBAC (`feed.view`, `feed.create`, `feed.manage`) with strict DB-backed `deny:feed.*` / `block:feed.*` override precedence (`load_explicit_feed_denies`, `evaluate_feed_permission`).
  - Added Alembic migration `v9a0b1c2d3e4_remediate_feed_privacy_and_dm_pair_uniqueness.py` introducing `feed_post_recipients.is_explicit` (separating explicit individual recipients from historical department snapshots on transfer) and canonical `participant_low_id` / `participant_high_id` columns on `feed_conversations` with partial unique index `uq_feed_conversations_active_pair` and duplicate DM thread consolidation.
  - Mounted `FeedDirectMessages.tsx` inside `FeedPage.tsx`, added `/recipients/eligible` & `/departments/eligible` active workforce filtering, soft-delete notification privacy, content length bounds, concurrency serialization, and batched O(1) notification fanout.
  - Verified with `test_feed.py`, `test_feed_remediation_pg18.py`, `FeedPage.test.tsx`, `FeedDirectMessages.test.tsx`, and `FeedInteractions.test.tsx`.
- **HRMS Attendance One-Day Regularization Self-Approval (`app/hrms/rbac.py`, `attendance_service.py`, `AttendancePage.tsx`, `test_attendance_regularization_self_approval.py`):**
  - Updated `verify_approval_authorization()` (`can_self_regularize`) so Admin/Super Admin and explicitly authorized HRMS personnel (`hrms.approve`, `hrms.manage`, `hrms:approval`, `hrms.attendance.approve` without `deny:hrms.approve`/`deny:hrms.attendance`) can self-approve/self-reject their own one-day attendance regularization while regular employees and ordinary managers without explicit approval permission remain blocked (`400 Bad Request`).

### 4. Unified Shimmer Ghost Loading Rollout (`Skeleton.tsx`) & Cross-ERP `PEER_SERVICE_CREDENTIALS` Config
- **Shared Shimmer Skeleton Component Suite (`Inhyma_ERP/frontend/src/components/Skeleton.tsx` & `Yinglima_ERP/frontend/src/components/Skeleton.tsx`):**
  - Introduced `TableSkeletonRows`, `CardGridSkeleton`, `DetailSkeleton` (with `dark` mode support), `InlineListSkeleton` (`showAvatar` / `compact`), and `InlineTextSkeleton` built atop the global `.skeleton-line`, `.skeleton-box`, `.skeleton-circle`, and `.skeleton-badge` shimmer styles (`styles/style.css`).
- **Comprehensive Ghost Loading Coverage Across Both ERPs (42 `.tsx` modules updated surgically):**
  - **`Inhyma_ERP`:** `CargoOverviewPage.tsx`, `FinancialPlanningReportPage.tsx`, `StockTransactionDetailPage.tsx`, `SaleProcessDetailModal.tsx`, `TechnicalTaskDetailPage.tsx`, `ImportPurchasePdfPage.tsx`, `LocalPurchasePdfPage.tsx`, `CrmLeadsPage.tsx` (Lead table, Kanban `kanban-loading-state`, History, Team Oversight, Drawer tabs, Stage selector), `LeadImportPage.tsx`, `PipelineSetupPage.tsx`, `SalespersonDistributionPage.tsx`, `RecurringTasksTab.tsx`, `CreateTaskModal.tsx`, `TaskDrawer.tsx`, `FeedPostCard.tsx`, `TaskWorkloadDashboard.tsx`, `SearchableDropdown.tsx`, `AppShell.tsx` notification bell, and `Planning.tsx` incremental scroll-load indicator.
  - **`Yinglima_ERP`:** `ConsignmentOverview.tsx`, `FinancialReport.tsx`, `VatReturn.tsx`, `StockMovements.tsx`, `ProductKardexModal.tsx`, `LocalPurchases.tsx`, `LocalPurchaseDetailModal.tsx`, `LocalPurchaseInwardModal.tsx`, `LocalPurchaseForm.tsx`, `SaleProcessList.tsx`, `SaleProcessDetailModal.tsx`, `SaleProcessForm.tsx`, `SaleProcessOutwardModal.tsx`, `Products.tsx`, `ProductPrices.tsx`, `NotificationSettings.tsx`, `PublicSupplierQuotePage.tsx`, `Inquiries.tsx`, `Buyers.tsx`, `Planning.tsx`, `ProductTradeHistoryDrawer.tsx`, `SearchableDropdown.tsx`, and `AppShell.tsx`.
  - Preserved all existing empty-state `data-testid`s (e.g., `fp-empty-state`) once `loading === false` and left non-loading labels (such as `Loading Amount Per CBM`) untouched.
- **Verification & Environment Sync:** Added unit tests `Skeleton.test.tsx` in both ERPs (`4/4` passing each, `tsc --noEmit` exit `0` in both, `14/14` modified-module Vitest files / `133` tests passing in `Inhyma_ERP`); added `PEER_SERVICE_CREDENTIALS` to `Inhyma_ERP/.env` and `Inhyma_ERP/backend/.env` for peer inter-ERP service authentication.

---

## [Release 2026-11-16] — Payments Module Modern Receipt Upload Dropzone & Card Preview Enhancements (`PaymentsPage.tsx`, `payments.css`)

### 1. Payment Screenshot / Receipt Custom Drag-and-Drop Dropzone & Card Preview (`PaymentsPage.tsx`, `payments.css`)
- **CSS Isolation (`payments.css`):** Scoped `.payment-form-group input:not([type="file"])` and hidden native file inputs to eliminate the cramped 36px text-input border around the browser's default file picker.
- **Drag-and-Drop Upload Dropzone (`.payment-upload-dropzone`):** Built a high-polish dashed upload container with an upload icon, highlighted `"Choose file"` trigger, drag-and-drop event handling (`onDragOver`, `onDragLeave`, `onDrop`), format and 10MB limit validation (JPG, PNG, WEBP, PDF), and an active spinning loader with `"Uploading receipt..."` state.
- **Uploaded Receipt Preview Card (`.payment-receipt-card`):** Displays image thumbnails or a red `PDF` document badge, receipt filename, green checkmark `"Receipt attached"`, and quick actions: **View** (opens attachment in a new tab), **Change** (opens file selector to replace), and **Remove** (clears attachment and resets input ref).
- **Payment Details Modal PDF Support:** Updated receipt preview in the Details modal to gracefully display PDF document cards with a `"View PDF"` link rather than attempting to render PDFs inside `<img>` tags.
- **Automated Verification:** Added unit and integration tests in `PaymentsPage.test.tsx` verifying dropzone rendering, file upload, preview card, and removal workflows (all 23 tests pass, `tsc --noEmit` clean).

## [Release 2026-11-04] — Technician Ops & Wallet End-to-End Stock/SO Upgrade & Enterprise Vector Icons, Removal of Redundant Technical Tasks `Payment Pending` Tab, and New `Financial Planning Report` & `Cargo Overview` Modules

### 1. Technician Ops & Wallet Full-Stack Stock Conservation, Sales Order Pre-Fill Bridge & Machine Warranty Sync (`z7e8f9a0b1c2`, `technician_operations/*`, `sales/*`, `TechnicianOperationsPage.tsx`, `SaleProcessForm.tsx`)
- **Database Migration & Schema (`z7e8f9a0b1c2_upgrade_technician_ops_stock_and_so.py`, `technician_operations/models.py`, `sales/schemas.py`):**
  - Added `warehouse_name`, `stock_deducted` on `technician_gatepasses`, `stock_returned_qty`, `stock_billed_released_qty` on `technician_gatepass_items`, and `technician_gatepass_id` on `SaleOrderCreate` (`sales/schemas.py`).
- **Master-Driven Lookups & RBAC (`technician_operations/repository.py`, `routes.py`, `TechnicianOperationsPage.tsx`):**
  - Added `GET /api/v1/technician-operations/lookups` aggregating active Technicians, Companies, physical Warehouses (`is_physical`), Machines, Spare Parts (with `compatible_machine_ids` from `ProductMachineSpare` + `applicable_machine_ids`, `hsn_code`, `gst_percent`, and per-warehouse `stock_by_warehouse`), Cities, open Technical Tasks, non-cancelled Sales Orders, and unified Machine Serial Registry.
  - Wired `require_any_permission(...)` across read, write, and Sales Order bridge endpoints in `technician_operations/routes.py`, and enforced `Read-Only Access` UI gating (`canMutateTechOps` / `canCreateSaleOrder`) in `TechnicianOperationsPage.tsx`.
- **Physical Warehouse Stock Conservation & Sales Process Bridge (`technician_operations/service.py`, `sales/service.py`, `SaleProcessForm.tsx`):**
  - **Outward Gatepass (`POST /gatepasses`):** Deducts physical warehouse stock via `StockService.apply_stock_delta(..., delta=-qty)` (`409 Conflict` on shortage) with live warehouse availability pills (`Avail: X UOM`) and shortage guard in the Issue Outward Gatepass modal.
  - **Return Reconciliation (`POST /gatepasses/{id}/return`):** Enforces `quantity_returned + quantity_consumed <= quantity_issued` (`400 Bad Request` + inline red `role="alert"` banner), restores `RETURNED_GOOD` units idempotently to the dispatch warehouse, quarantines `RETURNED_DEFECTIVE` units without restoring saleable stock, and sets `so_required=True` on non-warranty consumed spares.
  - **Pre-Filled Sales Order Bridge (`/sales/process/add?gatepass_id=<uuid>` & `POST /sales/orders`):** `SaleProcessForm.tsx` fetches `GET /gatepasses/{id}/draft-so` to pre-fill Warehouse, Company, Billing/Shipping Addresses, Remarks, and consumed spare-part line items (`HSN`, `GST %`, `Qty`, `Rate`), displaying a linked-gatepass banner and submitting `technician_gatepass_id`.
  - **Zero Double-Deduction & Cancellation Reversal (`SaleService`):** `_get_gatepass_held_credits` credits gatepass-held stock during physical availability checks, `_release_gatepass_stock_for_order` releases the gatepass hold immediately before `_take_stock` deducts once for the Sales Order, `_link_gatepass_to_order` marks the gatepass `CLOSED`, and `_rehold_and_unlink_gatepass_for_order` re-holds stock and reopens `so_required=True` (`PARTIALLY_RETURNED`) if the linked Sales Order is cancelled or deleted.
- **Automatic Sales Order Machine Serial -> Warranty Sync, Wallet Vouchers & Printable Slip:**
  - Added `SaleService._sync_machine_warranties()` to auto-register/update `MachineWarranty` policies whenever a `SaleOrder` has `SaleOrderItem.serial_numbers`, plus historical `SaleOrderItem.serial_numbers` fallback in `/technician-operations/warranty/validate` and `/technical-tasks/lookup/serial/{serial}`.
  - Added `TechnicalTaskService._reverse_self_collect_wallet()` so cancelling/deleting a `Self collect` technical task automatically reverses its synced `TechnicianWalletTransaction`, collision-safe `MAX` suffix numbering (`GP-TECH-YYYY-NNNN` & `WTX-YYYY-NNNN`), printable Outward/Return Gatepass Voucher Slips (`printGatepassSlip`), and multipart Wallet receipt uploads (`apiPostMultipart` -> `/technical-tasks/upload-screenshot` + clickable `View Receipt` links).

### 2. Enterprise Vector SVG Icon System on Technician Ops & Wallet (`TechnicianOperationsPage.tsx`)
- Replaced all OS cartoon emojis (`🚚`, `⚠️`, `💵`, `🛡️`, `📦`, `👛`, `🖨️`, `📎`, `🔧`, etc.) across the 4 KPI cards (`Truck`, `AlertTriangle`, `Banknote`, `ShieldCheck`), module tabs (`Package`, `Wallet`, `ShieldCheck`), header buttons, table badges, and modals/drawers with crisp `24x24` stroke `<svg aria-hidden="true">` icons matching the ERP design system, and fixed a TypeScript `resolveGstPercent` call signature in `SaleProcessForm.tsx`.

### 3. Removal of Redundant `Payment Pending` Status & Tab from Technical Tasks (`technical_tasks/*`, `TechnicalTasksPage.tsx`, `TechnicalTaskDetailPage.tsx`, `GeneralReportsPage.tsx`)
- **5 Clean Service-Lifecycle Tabs (`/technical-task/list`):** Removed the redundant `Payment Pending` tab, `payment_pending` count field (`TechnicalTaskCountsResponse`), `"payment pending"` filter option, and row `Payment Collected` action from Technical Tasks (`All`, `Pending`, `Approved`, `Completed`, `Cancel`), eliminating duplication with the dedicated **Payments** module (`/payments`).
- **Unified Completion & Legacy Normalization (`technical_tasks/service.py`, `repository.py`, `routes.py`):** Completing a Chargeable task with `"No (Pending in Payments)"` sets `status = "Completed"` and `payment_status = "Pending"` (tracked exclusively in `/payments`), while `stored_status()` and `TAB_STATUSES["completed"]` seamlessly normalize any legacy `"Payment Pending"` rows to `"Completed"`, and `monthly_summary` computes `open_now = counts["pending"] + counts["approved"]`.

### 4. New Report Modules under `REPORTS`: Full-Stack `Financial Planning Report` (`z8f9a0b1c2d3`) & `Cargo Overview` (`app/financial_planning/*`, `FinancialPlanningReportPage.tsx`, `CargoOverviewPage.tsx`, `nav.ts`, `App.tsx`)
- **Sidebar & Routes:** Registered `Financial Planning Report` (`/reports/financial-planning`, aliases `/financial-planning-report`, `/financial-planning-report/list`, `/finance-planning-report/list`, icon `barChart`, permission `report.view`) and `Cargo Overview` (`/reports/cargo-overview`, alias `/cargo-overview`, icon `anchor`, permission `report.view`) under **`REPORTS`**.
- **10-Column Financial Planning Report UI with Rupees (`₹`) Default Currency (`FinancialPlanningReportPage.tsx`):** Built the 6 dual-currency KPI cards (`ALL`, `PAID`, `BALANCE` in Indian Rupees `₹` default — replacing `UGX` — and USD `$`), collapsible Filter panel (`Due Date Range`, `Source Module`, `Party Type`, `Currency`, `Payment Terms`), golden-amber `Export` CSV button, `Pending` | `Cleared` stage tabs, `50 items/page` selector, instant `Search...`, and 10 sortable columns (`Party Name`, `Invoice / Cons. No.`, `Invoice Attachment`, `Payment Terms`, `Total Amount`, `Paid Amount`, `Balance Amount`, `Due Date`, `Status`, `Action`).
- **Live 3-Module Stage Wiring & Persistent Overlay (`app/financial_planning/{models,schemas,service,routes}.py`, Migration `z8f9a0b1c2d3_create_financial_planning_entries.py`):**
  - Wired `GET /api/v1/financial-planning` to automatically project confirmed **Import Purchase** (`confirmed`, `received`, `closed` -> Overseas `Supplier` row + `Total Taxes (INR)` row), confirmed **Local Purchase** (`confirmed` -> domestic `Supplier` row), and **`Acc. Confirmed` Sales Process** (`acc_confirmed` and downstream active stages -> `Customer` row, excluding `pending`, `sales_confirmed`, `admin_approved`, and `cancelled`).
  - Added `financial_planning_entries` table (`z8f9a0b1c2d3`) and endpoints (`POST /upload`, `PATCH /entries/{entry_key}/terms`, `POST /entries/{entry_key}/record-payment`, `PATCH /entries/{entry_key}/attachment`) so payment terms, due-date overrides, uploaded invoices/challans, and recorded payments (`Pending` -> `Cleared`) persist in PostgreSQL.
- **Automated Verification:** Verified with backend Pytest suites (`test_financial_planning.py`, `test_migrations_match_models.py`, `test_technical_tasks.py`, `test_technician_operations.py`), frontend Vitest suites (`NewReportModules.test.tsx`, `NavIconsUniqueness.test.tsx`, `TechnicalTasksPage.test.tsx`, `TechnicianOperationsPage.test.tsx`, `SaleProcessFormPage.test.tsx`), and `0` TypeScript errors (`tsc -p tsconfig.app.json --noEmit`).

---

## [Release 2026-11-03] — Technical Tasks Granular RBAC (`306` Permissions), Dedicated Call Logs & Task Log Summary Detail Page, Doc-Compliant `Approved` / `Completed` / `Cancel` Centered Modals, Payments Stage Tabs & Red `DUE` KPI, and `Self collect` Technician Wallet Auto-Sync

### 1. Granular Technical Tasks RBAC Permissions (`technicaltask.*`, `306` Total Bootstrap Permissions)
- **8-Action Permission Matrix (`backend/scripts/seed.py`, `backend/scripts/seed_technical_task_permissions.py`):**
  - Provisioned `technicaltask.view` (*View*), `technicaltask.create` (*Create*), `technicaltask.update` (*Edit*), `technicaltask.approve` (*Approve*), `technicaltask.delete` (*Delete*), `technicaltask.export` (*Export*), `technicaltask.bulk_action` (*Bulk Actions*), and `technicaltask.manage` (*Manage All*) under `module="technicaltask"` and `page="technical-tasks"` (increasing canonical bootstrap permissions from `298` to `306` with `306/306` assigned to `super_admin`).
  - Added standalone idempotent sync script `backend/scripts/seed_technical_task_permissions.py` for non-destructive execution on existing environments.
- **Full-Stack Enforcement (`nav.ts`, `permissionLabels.ts`, `channels.py`, `technical_tasks/routes.py`, `TechnicalTasksPage.tsx`, `TechnicalTaskDetailPage.tsx`, `PaymentsPage.tsx`):**
  - Sidebar & Route Guards: Wired `permission: "technicaltask.view"` on both `Technical Tasks` (`/technical-task/list`) and `Payments` (`/payments`) in `frontend/src/lib/nav.ts`, and mapped `"technical-tasks": "Technical Tasks"` in `frontend/src/lib/permissionLabels.ts`.
  - WebSocket & REST Guards: Updated `backend/app/events/channels.py` (`module:technical_tasks` & `module:technical-tasks`) and every endpoint in `backend/app/technical_tasks/routes.py` using `require_any_permission(...)` (allowing `technicaltask.manage` as full module override, `technicaltask.approve` for `Approved` / `Reopen` transitions, `technicaltask.bulk_action` for `POST /bulk-delete`, and `report.view` co-access on summary analytics).
  - Granular UI Controls: Gated `+ ADD NEW`, `+ ADD NEW CALL LOG`, `Imp / Exp ▾`, `Bulk Actions ▾`, row `Approved`, `Completed`, `Cancel`, `Edit`, `Payment Collected`, `Reopen / Reassign`, `Record Payment`, and `Delete` via `useAuth()` permission checks.

### 2. Dedicated Call Logs & Task Log Summary Detail Page (`/technical-task/detail/:id`) & Schema Migration (`z6d7e8f9a0b1`)
- **Database Migration & Models (`z6d7e8f9a0b1_add_technical_task_logs_and_number.py`, `technical_tasks/models.py`, `schemas.py`):**
  - Added sequential `task_number` (`INTEGER`, indexed, backfilled in chronological `created_at` order) on `technical_tasks` so service tickets expose human-friendly identifiers (`Technical Task #1`, `#2`, ...).
  - Created `technical_task_logs` (`id`, `task_id` FK -> `technical_tasks.id`, `title`, `status`, `updated_by_name`, `created_at`) and `TechnicalTaskLog` ORM model to persist immutable lifecycle audit entries (`Create Technical Task`, `Approve Technical Task`, `Complete Technical Task`, `Cancel Technical Task`, `Reopen Technical Task`, `Record Task Payment`, `Update Technical Task`).
- **Backend Resolution & Endpoint (`repository.py`, `service.py`, `routes.py`):**
  - Added `TechnicalTaskRepository.resolve_task()` accepting either a UUID or sequential `task_number` across `GET /technical-tasks/{task_id}`, `GET /technical-tasks/{task_id}/call-logs`, `POST /technical-tasks/{task_id}/call-logs`, and new `GET /api/v1/technical-tasks/{task_id}/task-logs`.
- **Dedicated Detail Page & Action Menu Streamlining (`TechnicalTaskDetailPage.tsx`, `TechnicalTasksPage.tsx`, `App.tsx`):**
  - Mounted `TechnicalTaskDetailPage.tsx` at `/technical-task/detail/:id` with dynamic `Technical Task #<number>` header, top-right `+ ADD NEW CALL LOG` slide-over drawer (`Telecall` / `Physical Visit` radio options + `Remarks` + sticky `Submit`), left `Task Details` & `Company Details` cards, and right `Call Log Summary` (5 sortable columns, `Items/Page`, instant search, pagination) & `Task Log Summary` (3-column lifecycle log) tabs.
  - Removed the redundant `View Details` item from the row `ACTION` (`⋮`) dropdown on `/technical-task/list` (since clicking Company Name or `Details Of Task` already opens the preview drawer), placing `📞 Call Logs` at the top of `ACTION`.

### 3. Doc-Compliant `Approved` / `Completed` / `Cancel` Workflow Modals, Centered Fixed-Overlay CSS & Lookup Fallbacks (`TechnicalTasksPage.tsx`, `technicalTasks.css`, `masters/*`)
- **Action Labels & Specification-Exact Transitions (`Phase 2: Technical task module.docx`, `General New points inhyma.docx`):**
  - Renamed row `ACTION` (`⋮`) workflow triggers to **`✅ Approved`** (`Pending` rows), **`✔️ Completed`** (`Approved` rows), and **`❌ Cancel`** (`Approved` rows).
  - **`Approved` Modal (`Approve & Allot Task`):** Enforces mandatory `Allot Technician *` (`task_allotted_to`), allows approver overrides for `Task Type`, `Service Type` (`Free` / `Chargeable`), `Amount (₹) *`, and `Payment Terms *`, conditionally renders `Scheduled / Visit Date` exclusively when `Task Type` is `Onsite Visit - Client Location` or `Onsite Visit - Third-Party Location`, and persists `Approver Remarks` in `approver_remarks` while transitioning stage & status to `Approved`.
  - **`Completed` Modal (`Complete Technical Task`):**
    - *Free tasks:* Displays `Remarks` (`technician_remarks`, never overwriting `approver_remarks`) and transitions directly to `Completed` (never `Payment Pending`).
    - *Chargeable tasks:* Prompts `"Did you collect payment of ₹...?"` (`Yes` / `No`); `No` moves the task to `Payment Pending` stage & status, while `Yes` captures `Payment Collection Mode` (`Company Acc` or `Self collect`), optional `Payment Screenshot / Receipt`, `Amount Collected *`, and `Remarks`, transitioning to `Completed` + `Paid`.
  - **`Cancel` Modal (`Cancel Technical Task`):** Enforces strictly mandatory `Cancellation Remarks *` (`cancel_remarks`) on both frontend and backend (`TechnicalTaskStatusUpdate` & `TechnicalTaskService.update_status`), transitioning stage & status to `Cancel`.
- **Viewport-Centered Fixed Overlay & Lookup Fallbacks (`technicalTasks.css`, `technicians/routes.py`, `call_types/routes.py`):**
  - Unscoped `.tech-modal-overlay`, `.tech-modal-card`, `.tech-modal-card > form`, `.tech-modal-header`, `.btn-close-modal`, `.tech-modal-body`, and `.tech-modal-footer` in `frontend/src/styles/technicalTasks.css` so modals render fixed and centered (`position: fixed; inset: 0; z-index: 2000`) inside `<main className="page">` instead of flowing off-screen below the table, with visible inline `data-testid="status-modal-error"` alerts and `"Saving..."` double-submit protection.
  - Added canonical `TASK_TYPE_OPTIONS` & `SERVICE_TYPE_OPTIONS` fallbacks when `system_options` is empty, and relaxed `GET /api/v1/masters/technicians/lookup` and `GET /api/v1/masters/call-types/lookup` to `Depends(get_current_user)` with automatic client fallback in `TechnicalTasksPage.tsx` for users without master-table `.view` permissions.

### 4. Payments Module (`/payments`) Stage Tabs, Cancelled Exclusion, Red `DUE` KPI & `Self collect` Technician Wallet Sync (`PaymentsPage.tsx`, `payments.css`, `repository.py`, `service.py`)
- **`All` / `Pending` / `Completed` Stage Tabs & NULL-Safe Cancelled Exclusion (`PaymentsPage.tsx`, `repository.py`, `schemas.py`):**
  - Added `All (<all_count>)`, `Pending (<pending_count>)`, and `Completed (<completed_count>)` tabs (`payment_collected=all|pending|completed`, `all_count` in `PaymentSummaryResponse`).
  - Upgraded `TechnicalTaskRepository.list_tasks()` and `get_payment_summary()` with NULL-safe `func.coalesce` SQL predicates and strictly excluded `Cancel` / `Cancelled` tasks so cancelled service tickets never inflate `TOTAL PAYMENT`, `DUE`, or `/payments` tab counts.
- **Red `DUE` KPI Card, Spelling & Dynamic Fallbacks (`PaymentsPage.tsx`, `payments.css`):**
  - Styled the top **`DUE`** KPI metric value in crimson red (`#dc2626`, `data-testid="payment-kpi-due"`, `.payment-kpi-value.due`) alongside slate `TOTAL PAYMENT` (`#0f172a`) and emerald `PAID` (`#16a34a`).
  - Corrected `"Chargable"` -> `"Chargeable"` badge spelling and replaced hardcoded `"ABC"` / `"Inhyma Admin"` mock strings with clean `"—"` dashes when optional fields are unassigned.
- **Automatic `Self collect` -> Technician Wallet Sync (`TechnicalTaskService._sync_self_collect_wallet`):**
  - Recording a `Self collect` payment (either during `Complete Technical Task` or via `/payments` `Record Payment`) automatically inserts an idempotent `VERIFIED` `COLLECTION` `TechnicianWalletTransaction` (`TXN-TECH-YYYY-NNNN-XXXX`) linked via `technical_task_id`, `technician_name`, `customer_name`, `amount`, and `receipt_url` so `/technician-operations` reflects technician cash collections immediately.
- **Automated Verification:** Verified with `31/31` frontend Vitest tests (`PaymentsPage.test.tsx`, `TechnicalTaskDetailPage.test.tsx`, `TechnicalTasksPage.test.tsx`), `31/31` backend Pytest tests (`test_technical_tasks.py`, `test_technicians.py`), and `0` TypeScript errors (`tsc --noEmit --noUnusedLocals --noUnusedParameters`).

---

## [Release 2026-11-02] — Display Name Primary Identity Across All Modules, Removal of UI Username, Bidirectional ERP_Main Profile Sync, and CRM Quotation Card Action Cleanup

### 1. `Display Name` Primary Auth, JWT Actor & Bidirectional `ERP_Main` Profile Sync (`auth/*`, `federation/*`, `internal_users.py`, `users/*`)
- **Database & Login Compatibility (`users.username` Internal-Only):** Preserved `users.username` in PostgreSQL with zero destructive schema migrations; internal username auto-generation (`_generate_unique_username`) and multi-identifier login resolution (`UserRepository.get_by_identifier` for email, phone, and username) remain intact.
- **Auth & Federation Profile Payloads (`backend/app/auth/schemas.py`, `auth/routes.py`, `federation/routes.py`):** Added `display_name: str | None = None` and `full_name: str | None = None` to `ProfileResponse` across `/api/v1/auth/login`, `/api/v1/auth/profile`, `/api/v1/auth/sso-handover`, and `/api/v1/auth/federation/*`.
- **Authenticated Request Actor (`backend/app/auth/service.py`):** Extended `CurrentUser` with `display_name`, `full_name`, and `actor_label` (`display_name or full_name or username`) populated in `verify_access_token`.
- **Bidirectional Cross-ERP `Display Name` Sync (`internal_users.py`, `erp_main_client.py`, `users/routes.py`, `users/service.py`):**
  - Inbound (`ERP_Main` -> `Inhyma_ERP`): Updated `POST /api/v1/internal/users/provision` (`if existing:` branch) to synchronize `existing.display_name` when non-empty.
  - Outbound (`Inhyma_ERP` -> `ERP_Main`): Updated `PATCH /api/v1/users/{user_id}` to validate/normalize `display_name`, preserve `user.username` when `username` is omitted on `has_login=True` accounts, and invoke best-effort `push_profile_to_erp_main(email, display_name)` (`POST {ERP_MAIN_API_BASE_URL}/internal/users/profile`).

### 2. Removal of `Username` from UI & Required `Display Name *` (`Users.tsx`, `Profile.tsx`, `AppShell.tsx`, `Dashboard.tsx`, `Login.tsx`, `ssoBridge.ts`)
- **User Accounts Directory & Modals (`frontend/src/pages/Users.tsx`):**
  - Removed the `Username` table column (streamlining the directory to 7 columns: Selection Checkbox, `Employee`, `Email`, `Department`, `Status`, `Last Login`, `Actions`) and updated search placeholder to `"Search display name, email, employee code..."`.
  - Removed `Username *` and `Username (optional)` inputs from both **Edit User Profile & HR Details** and **Create User** modals; elevated **`Display Name *`** (`required`, `minLength={1}`, `maxLength={200}`) as the primary identity field.
  - Removed `@username` / `Username` rows from the **View User Details** drawer, Reporting Manager dropdowns, and Permission Overrides banners, and synced `Auth.updateProfile` + `EcosystemCookie` immediately when editing the signed-in user.
- **Self-Service Profile & Shell (`Profile.tsx`, `AppShell.tsx`, `Dashboard.tsx`, `auth.ts`, `ssoBridge.ts`):** Added required **`Display Name *`** to `/profile`, removed `@username` display, and prioritized `display_name || full_name` across Topbar labels/initials, Dashboard welcome greetings, and cross-ERP SSO cookies.

### 3. Cross-Module Salesperson Pickers & Actor Stamping (`40` Backend + `30` Frontend Files)
- **Salesperson & Assignee Lookups (`companies/routes.py`, `tasks/service.py`, `tasks/schemas.py`):** Updated `GET /api/v1/companies/sales-persons` and `GET /api/v1/tasks/assignees` to expose `display_name` and compute `full_name` with `display_name` prioritized first (`display_name or "{first_name} {last_name}" or username`).
- **Transactional & Governance Stamps:** Standardized `display_name` first across Proforma Invoices & Sales Orders (`sales/routes.py`, `sales/service.py`, `ProformaInvoicesPage.tsx`, `SaleProcessForm.tsx`, `SaleProcessList.tsx`, `DiscountPaymentsPage.tsx`), Local & Import Purchases (`purchase/local_routes.py`, `purchase/import_routes.py`), Stock Adjustments (`inventory/routes.py`), Inquiries (`inquiries/routes.py`, `Inquiries.tsx`), Technical Tasks & Technician Operations (`technical_tasks/*`, `technician_operations/service.py`, `TechnicalTasksPage.tsx`), Shipment Planning cell change logs (`planning/routes.py`), CRM Leads & Follow-Ups (`crm/*`, `leads/*`, `follow_ups/*` with backwards-compatible `{display_name, full_name, username}` salesperson scoping), HRMS services/exports (`hrms/*`), Feed/Comments/Kanban/RBAC, and Trash (`trash/service.py`).
- **Automated Regression Coverage:** Added `backend/tests/test_display_name_primary.py` and `frontend/src/lib/__tests__/displayNamePrimary.test.ts` (`220+` backend Pytest and `281` frontend Vitest assertions passing).

### 4. CRM Lead Detail Drawer Quotation Card Action Cleanup (`CrmLeadsPage.tsx`, `CrmQuotationModal.test.tsx`)
- **Single Authoritative PDF Action:** Removed the redundant `View PDF` button (`view-quote-pdf-{id}`) from quotation cards in **Lead Detail Drawer -> Quotations** tab, retaining **`Download PDF`** alongside **`View Details & History`**, **`Email`**, and **`WhatsApp`** inside a responsive `flexWrap` button row, verified by `CrmQuotationModal.test.tsx`.

---

## [Release 2026-10-31] — DB-Backed Product Specification Documents & Auto-Linked CRM Quotation PDFs, CRM Gallery Thumbnail Layout, HRMS GPS Accuracy & Calendar Restoration, and Engine-Level Pytest Isolation & Colleague QA Sweeper

### 1. DB-Backed Product Master Specification Documents & Automatic CRM Quotation Link Attachment (`Products.tsx`, `masters/products/*`, `crm/quotation_service.py`, `crm/quotation_pdf.py`)
- **Database Schema & Migration (`z4b5c6d7e8f9_add_product_specification_documents.py`):**
  - Created `product_specification_documents` (`id`, `file_name`, `mime_type`, `file_size`, `file_data` `BYTEA`, `uploaded_by`, `created_at`) to store uploaded specification documents directly in PostgreSQL without bloating `products` catalog queries.
  - Added lightweight metadata columns (`specification_doc_id`, `specification_doc_name`, `specification_doc_mime`, `specification_doc_url`) on `products`.
- **Upload & Public Streaming Endpoints (`backend/app/masters/products/routes.py`):**
  - `POST /api/v1/masters/products/specification-document`: Validates and stores `.pdf`, `.doc`, `.docx`, `.xls`, `.xlsx`, `.csv`, `.txt`, `.rtf`, `.odt`, `.ods`, `.ppt`, `.pptx` documents (up to 25 MB) in PostgreSQL and returns `specification_doc_id` and `specification_doc_url`.
  - `GET /api/v1/masters/products/specification-documents/{doc_id}` & `/{doc_id}/{filename}`: Streams stored documents directly from PostgreSQL (`inline` for PDFs so links open directly in the browser, `attachment` for Office documents).
- **Saved Link in Product View & Zero-Manual-Copy CRM Quotation Transfer (`Products.tsx`, `CrmLeadsPage.tsx`, `quotation_pdf.py`):**
  - Replaced the legacy rich-text specification box in `Products.tsx` with a document upload dropzone (`Select Document`, `Open / Download`, `Replace Document`, `Remove`).
  - Automatically saves the generated document/PDF link on the product (no manual clipboard copying required), displays the clickable **Saved PDF / Document Link** in the **Product Details** View drawer (`data-testid="drawer-specification-link"`), and automatically transfers that link into CRM Sales Quotations and embeds clickable `Specification PDF: <filename>` URI annotations inside generated ReportLab Quotation PDFs (`reportlab>=4.2.0`).
  - Added clear submit validation feedback (`data-testid="product-submit-error"`), strict `Packaging Gross Weight > 0 kg` & CBM validation messages, and automatic orphan/soft-deleted lookup cleanup when editing legacy products.

### 2. CRM Quotation PDF Gallery Layout (`150x110` pt) & Base64 Image Reference Normalization (`quotation_pdf.py`, `quotation_service.py`, `CrmLeadsPage.tsx`)
- **Aspect-Ratio Gallery Thumbnails (`quotation_pdf.py`):** Upgraded `resolve_product_image_flowable` and `ClickableThumbnail` to render ~`150x110` pt aspect-ratio-preserved product photos inside a `166` pt Image column with repeating multi-page table headers and clean `"-"` fallback when a line item has no image.
- **PostgreSQL-Safe Base64 Photo Normalization (`quotation_service.py`):** Added `_normalize_image_reference` and `_resolve_image_reference` to store large Base64 product images (`>1000` chars) as compact `photo:<idx>` references on `crm_quotation_items.selected_image_url` (`VARCHAR(1000)`) and resolve them transparently during quotation reads and PDF rendering, alongside synthetic `.test`/`.invalid`/`.example` URL sanitization.

### 3. HRMS GPS Accuracy, Multi-Location Geofencing & Monthly Attendance Calendar Restoration (`app/hrms/*`, `AttendancePage.tsx`)
- **Migration `z3a4b5c6d7e8_add_gps_accuracy_to_hrms_attendance.py`:** Added GPS accuracy (`gps_accuracy_meters`), coordinate freshness verification, multi-location office geofence matching, and attendance punch reliability safeguards (Phases 1–3.2).
- **Monthly Attendance Calendar Grid (`AttendancePage.tsx`):** Restored full month-date cell rendering across all calendar dates, verified by `HrmsAttendanceCalendar.test.tsx`.

### 4. Engine-Level Pytest Supabase Block, Automatic Colleague QA File Sweeper & Live-DB Artifact Purge (`legacy_qa_guard.py`, `engine.py`, `conftest.py`, `main.py`, `z5c6d7e8f9a0`)
- **Automatic Colleague Workstation Sweeper (`backend/app/core/legacy_qa_guard.py`):** Cataloged all 45 retired synthetic-QA scripts and live-DB `User(...)`-mutating test modules in `RETIRED_SYNTHETIC_QA_FILES`; `purge_retired_qa_files()` runs automatically on `pytest` boot (`conftest.py`) and local server startup (`main.py` lifespan) so colleagues pulling `main` have any lingering untracked/copied QA files automatically deleted.
- **Engine-Level Hard Supabase Block (`backend/app/database/engine.py`):** Hardened `get_engine()` so whenever `pytest` is loaded in `sys.modules` (and `ALLOW_LIVE_DB_TESTS != "1"`), any `supabase.com` / `supabase.co` URL is forcibly overridden to `sqlite+aiosqlite:///:memory:` even if `Settings` loaded `.env` prior to `conftest.py`.
- **Synthetic Artifact Purge Migration (`z5c6d7e8f9a0_purge_synthetic_pytest_artifacts.py`):** Idempotently removed historical synthetic pytest users (`rec_mgr_*`, `rec_user_*`, `outsider_rep_*`, `*@inhyma.test`), their `task_recurring_schedules`, spawned recurring test `tasks`, notifications, and unreferenced synthetic pytest `companies` while preserving real operational accounts (`admin`, `usera`, `userd`) and business records.

---

## [Release 2026-10-30] — Import Purchase Expected Arrival Default (`ETA + 5 Days`), System-Wide Active-Only Cross-Module Extraction & Pytest Live-Database Isolation Guard

### 1. Import Purchase Expected Arrival Date Default (`ETA Port Date + 5 Days`, Editable) (`ImportPurchasePage.tsx`, `import_routes.py`)
- **Frontend Editable Auto-Default (`frontend/src/pages/purchase/ImportPurchasePage.tsx`):** Added calendar-safe `addDaysToDDMMYYYY(ddmmyyyy, 5)` + `expectedArrivalCustomizedRef` tracking so selecting or entering a valid `ETA Port Date` (`>= effectiveCreatedDate`, or opening Edit on a consignment with `ETA Port Date` set and blank `Expected Arrival Date`) automatically defaults `Expected Arrival Date` to **`ETA Port Date + 5 days`** while keeping `Expected Arrival Date` an unlocked, white (`#ffffff`), freely editable `<DatePicker />` (preserving manual overrides when `>= ETA Port Date`).
- **Backend Create & CSV/Excel Import Fallback (`backend/app/purchase/import_routes.py`):** Updated `_prepare` (on `POST /api/v1/purchase/import-orders` when `previous is None`) and `import_import_purchases` (`POST /api/v1/purchase/import-orders/import`) to default `expected_arrival_date = eta_port_date + timedelta(days=5)` whenever `eta_port_date` is provided and `expected_arrival_date` is omitted, while honoring any explicit operator-edited `expected_arrival_date`.
- **Automated Regression Coverage:** Verified via `52/52` frontend Vitest assertions (`ImportPurchasePage.test.tsx` + `ImportPurchasePdfPage.test.tsx`) and `30/30` backend Pytest assertions (`test_purchase_routes.py` + `test_purchase_costing.py`).

### 2. System-Wide Active-Only Cross-Module Extraction & Historical Reference Safety (`backend/app/**`, `frontend/src/**`)
- **Bidirectional Dynamic Filter Translation (`backend/app/common/base_repository.py`):**
  - Upgraded `BaseRepository._apply_dynamic_filters` to inspect real SQLAlchemy table columns (`self.model.__table__.columns`, avoiding Python `@property` descriptors like `Product.is_active`) and bidirectionally translate `?status=active|inactive` and `?is_active=true|false` across both `RecordStatus` tables and boolean `is_active` tables, while leaving unfiltered management list queries untouched so every module's `Active` and `Inactive` tabs remain functional.
- **Active-Only Master Lookups, Inventory Matrices, Price List & Universal Search (`58` Backend Files):**
  - Filtered all 28 `backend/app/masters/*/service.py` `list_all_cached()` (`/lookup`) and `list_all_dropdown()` (`/dropdown`) methods, `CityRepository`, `DistrictRepository`, `ProductService.get_machine_spares_universal_view()`, `PriceListRepository` (`list_price_items` & `get_metrics`), `GET /api/v1/inventory/product-stock`, and `GET /api/v1/inventory/product-reorder` strictly to active records.
  - Added active-only filtering and `active_only` query parameters across `/companies/lookup`, `/companies/sales-persons`, `/users/all?active_only=true`, `/positions/all?active_only=true`, `/inquiries/consignment-codes`, `/inquiries/companies`, `search_universal` (`/search`), and `/hrms/setup/{locations,leave-types,expense-categories,holidays,leave-plans}?active_only=true`.
  - Implemented non-destructive active-source filtering in `PlanningRowRepository` and `PlanningService` (`get_grid`, `compute_cell_display_value`, `auto_populate_item_column`, `search_source_records`) so deactivating a linked `Product` hides its Shipment Planning row without deleting saved cell data and restores it intact upon re-activation.
  - Enforced active-status transactional validation guards on new mutations across `StockService` (`find_product` / `get_warehouse` with `require_active=True` default and `require_active=False` for historical `_release_stock` cancellations), `purchase/{common,local_routes,import_routes}.py`, `sales/{service,proforma_service}.py`, `inquiries/service.py`, `crm/{company_linking,quotation_service}.py`, and `hrms/{asset_service,expense_service,leave_service}.py`.
- **Frontend Cross-Module Active Filtering & Edit-Safe Retention (`27` Frontend Files):**
  - Hardened `src/lib/lookups.ts` (`isRecordActive`, `useLookup`, `useSearchableLookup`) and `src/lib/productSearchCache.ts` (`prefetchMasterProducts`, `fetchMasterProducts`) with active-only filtering.
  - Enforced `?status=active` / `?active_only=true` and client-side active guards across `Products.tsx` (cascading master dropdowns + Machine Spares `"All"` tab while preserving `item.id === currentFieldValue` on edit), `CompanyForm1Modal.tsx`, `AgentsPage.tsx`, `IndustrialZonesPage.tsx`, `FollowUpsPage.tsx`, `LeadsPage.tsx`, `Companies.tsx`, `Suppliers.tsx`, `CrmLeadsPage.tsx`, `LeadImportPage.tsx`, `Inquiries.tsx`, `Planning.tsx`, `PriceListPage.tsx`, `ProductGallery.tsx`, `ProformaInvoicePdfPage.tsx`, `SalesOrderPdfPage.tsx`, `ProformaInvoicesPage.tsx`, `SaleProcessForm.tsx`, `SaleProcessList.tsx`, `TechnicalTasksPage.tsx`, `Users.tsx`, `Rbac.tsx`, `AssetPage.tsx`, `LeavePage.tsx`, and `SiteVisitPage.tsx`.
- **Automated Verification Suites:** Added `backend/tests/test_active_only_extraction.py` (`56/56` passing across active-only extraction & cross-module regression suites) and `frontend/src/lib/__tests__/activeOnlyExtraction.test.ts` (`3/3` Vitest unit suite + `11` cross-module page suites).

### 3. Removal of Synthetic User & QA Persona Generators (`backend/scripts/`, `backend/tests/`)
- **Removed 6 Standalone QA/Demo Provisioning Scripts (`backend/scripts/`):** Deleted `provision_tasks_qa_personas.py`, `provision_hrms_qa_matrix.py`, `provision_feed_test_accounts.py`, `prepare_minimal_crm_qa_data.py`, `seed_crm_qa_demo_data.py`, and `cleanup_local_crm_qa_data.py` so no script can seed synthetic `@example.com` / `@inhyma.test` accounts or mutate real users.
- **Removed 36 Non-Isolated Live-DB User/QA Test Files (`backend/tests/`):** Deleted `test_tasks_recurring.py` (source of `Recurring Task Manager` / `rec_mgr_*` and `Recurring Task User` / `rec_user_*`), plus the non-isolated live-DB Feed (`test_feed_broadcast.py`, `test_feed_interactions.py`, `test_feed_open_access_and_messaging.py`, `test_feed_phase5_e2e.py`, `test_feed_security_audit.py`), CRM (`test_crm_*.py` live-DB suite, retaining SQLite-isolated `test_crm_follow_up_notifications.py`), HRMS (`test_hrms_*.py` live-DB suite, retaining isolated `test_hrms_batch1_security.py`, `test_hrms_batch2_security.py`, `test_hrms_batch3_integrity.py`, `test_hrms_notifications.py`, `test_hrms_site_visit_lifecycle.py`), and `test_section24_acceptance_scenarios.py` files.

### 4. Pytest In-Memory SQLite Isolation Guard (`conftest.py`, `config.py`, `engine.py`, `main.py`, `crm/models.py`)
- **Removed `.env` `override=True` Leak in `backend/tests/conftest.py`:** Removed `load_dotenv(..., override=True)` which previously forced local `pytest` runs onto the live Supabase PostgreSQL database (`kkqxkgdrmvnnvptpjpmi`). Unless `ALLOW_LIVE_DB_TESTS=1` is explicitly set, `conftest.py` now forces `DATABASE_URL="sqlite+aiosqlite:///:memory:"` and `ENVIRONMENT="test"` whenever `DATABASE_URL` is unset or points to `supabase.com` / `supabase.co`, while preserving support for ephemeral `localhost:5432/erp_db` containers in GitHub Actions CI.
- **SQLite Test Engine & Schema Compatibility (`config.py`, `engine.py`, `main.py`, `crm/models.py`):** Allowed `PostgresDsn | str` on `Settings.DATABASE_URL` (retaining the production SQLite block in `validate_production_secrets()`), configured `StaticPool` in `get_engine()` for SQLite test URLs, added a SQLite `Base.metadata.create_all` fast path in `main.py`'s `_run_startup_schema()`, and removed a duplicate `ix_crm_follow_ups_task_id` index declaration on `CrmFollowUp`.
- **Live Database Cleanup, Canonical Permission Sync & HRMS `ensure_seeds()` Idempotency (`scripts/seed.py`, `app/hrms/service.py`, `app/hrms/leave_service.py`):** Purged all synthetic `@example.com` / `@inhyma.test` test user rows, synthetic/duplicate/retired roles (leaving strictly the 2 canonical system roles `super_admin` and `user`), synthetic QA tasks, synthetic CRM test pipelines/leads/quotations, and synthetic HRMS test rows while preserving all authentic users (`admin`, `usera`, `userd`), real business records (`882` products, companies, manual tasks/leads/HRMS entries), consolidated all `297` permissions (including granular `hrms.*`, `bank.*`, `billingcompany.*`, and `technician.*` permissions) in `scripts/seed.py` with `297/297` granted to `super_admin`, and updated `ensure_seeds()` in `app/hrms/service.py` and `app/hrms/leave_service.py` so soft-deleted HRMS defaults never re-create themselves.

---

## [Release 2026-10-29] — `.env`-Driven Cross-ERP Switching & Local/Render Environment Isolation, Purchase Bulk Import/Export, Standardized Golden-Amber Export Controls, Sidebar Navigation Polish, HRMS Integrity & Payroll Persistence, Product Stock Transactions Ledger, Re-Order Matrix & Discount Payments

### 1. Product Stock Transactions Master List & Master-Joined 9-Warehouse Stock Matrix (`ProductStockPage.tsx`, `routes.py`, `schemas.py`, `productStock.css`)
- **Master-Catalog Outer Join (`GET /api/v1/inventory/product-stock`):**
  - Refactored `list_product_stock` in `backend/app/inventory/routes.py` to query `Product` (`is_active == True`, `is_deleted == False`) left-outer-joined with `ProductStock`, `ProductCategory`, `ProductSubCategory`, `Brand`, `UnitOfMeasurement`, and `Tax`, raising `ProductStockFilterParams.limit` ceiling to `5000`.
  - Surfaces all active catalog items (`881` products) with `0` default balances when no `product_stocks` row exists yet, and upgraded `GET /api/v1/inventory/product-stock/{stock_id}` to resolve `Product.id` directly via synthetic zero-stock fallback.
  - Added `filter_options` (`categories`, `sub_categories` with `category_id` cascading metadata, `brands`) and `breakup_flags` (`physical`, `transit`, `ordered` sets per branch so `(i)` info badges render whenever underlying ledger/consignment records exist, even if net stock is `0`).
- **Stock Transactions Master View (`/reports/stock-transactions`, `/transaction-report/list`):**
  - Renders `Product Stock Transactions` heading, collapsible filter panel off by default (`Category`, cascading `Sub Category`, `Brand`, `Is Negative Stock` + `Reset` / `Search`), right-aligned search card, and Title-Case table headers (`Sr. No.`, `Product Name (As Per Tally)`, `Product Code`, `Brand`, `Sub Category`, 9 warehouse columns tinted `#f5d5da` physical / `#eee9dc` transit / `#dcdcdc` ordered, and `Total Qty`).
  - Clicking a product name on Stock Transactions navigates to `/stock-transaction/list/{product_id}`, whereas `/product-stock/list` preserves opening the Product Stock `SideDrawer` (upgraded with real `qty_per_box`, `packaging_length_cm`/`width_cm`/`height_cm`, `packaging_unit_cbm`, and `net_weight_kg`/`gross_weight_kg` metrics).
  - Upgraded the Transit/Ordered Breakup Modal to display both **Expected Consignments (Import PO / Planning)** and **Booked Sale Orders (FIFO Queue)**.

### 2. Per-Product Stock Transaction Ledger (`StockTransactionDetailPage.tsx`, `routes.py`, `schemas.py`, `api.ts`, `App.tsx`)
- **Unified 5-Source Chronological Ledger Endpoint (`GET /api/v1/inventory/stock-transactions/{product_ref}`):**
  - Mounted primary endpoint and production route aliases (`/api/v1/stock-transaction/list/{product_ref}`, `/api/v1/stock_transaction/list/{product_ref}`, `/api/v1/inventory/product-stock/{product_ref}/transactions`) resolving either `Product.id` or `ProductStock.id`.
  - Aggregates real non-deleted inventory movements across 5 transactional tables:
    1. **Sale Orders (`SaleOrderItem` + `SaleOrder`)** — `type: "Sale"`, `- qty`, clickable `Sale Order #<so_no> Confirm` title + bold buyer company name (`party_name`).
    2. **Stock Adjustments (`StockAdjustmentItem` + `StockAdjustment`)** — `type: "Stock IN"` / `"Stock OUT"`, signed `+/- qty`, `Stock In/Out For Purpose <purpose> (Adjustment Order #<no>)`.
    3. **Confirmed Local Purchases (`LocalPurchaseItem` + `LocalPurchaseOrder`)** — `type: "Local Purchase"`, `+ qty`, supplier name.
    4. **Received/Closed Import Consignments (`ImportPurchaseItem` + `ImportPurchaseOrder`)** — `type: "Import Purchase"`, `+ qty`, supplier / BL reference.
    5. **Inter-Warehouse Stock Transfers (`StockTransferItem` + `StockTransfer`)** — paired `Transfer OUT` (`- qty` at source) and `Transfer IN` (`+ qty` at destination).
  - Supports server-side `warehouse`, `tx_type`, `date_from`, `date_to`, `search`, `skip`, and `limit` filtering, returning `available_qty` summed across physical warehouses (`mumbai_qty + ahmedabad_qty + indore_qty`).
- **Dedicated Per-Product Ledger UI (`StockTransactionDetailPage.tsx`):**
  - Mounted at `/stock-transaction/list/:id`, `/stock_transaction/list/:id`, and `/reports/stock-transactions/:id`.
  - Features `<Product Name> Stock` title, Funnel filter toggle (`Warehouse`, `Type`, `From Date`, `To Date`), golden-amber `Action ▾` dropdown (`Export Excel (.xlsx)`, `Export CSV (.csv)`, `Stock Adjustment`, `Stock Transfer`), `AVAILABLE QTY` KPI card, `Items/Page` (`10` default) + `Search...` toolbar, 7 sortable columns (`ID`, `Title`, `Type`, `Warehouse`, `Quantity`, `Created By`, IST `Transaction Date`), deep-link navigation to source vouchers/orders, and `Showing X To Y Of Z Entries` pagination footer.

### 3. Product Re-Order 16-Column Branch-Scoped Matrix & FIFO Consignment Breakup (`ProductReorderPage.tsx`, `routes.py`, `schemas.py`)
- **Branch-Scoped Shortfall & Order Calculation (`GET /api/v1/inventory/product-reorder`):**
  - Outer-joins `Product` master with `ProductStock` (`limit` up to `5000`) and evaluates `Re-Order`, `Short Fall`, and `Order To Be Place` against the selected branch (`Mumbai` default, `Ahmedabad`, `Indore`, or `All`) where `branch_total = physical + transit + ordered`, `shortfall = max(0, reorder_level - branch_total)` (when `reorder_level > 0`), and `order_to_be_placed = max(shortfall, moq)` when `shortfall > 0`.
  - Supports inline `PATCH /api/v1/inventory/product-reorder/{product_id}` updates for `Re-Order` (`reorder_level`) and `MOQ` (`minimum_order_quantity`), conditional `(i)` breakup icons backed by FIFO consignment allocation (`GET /api/v1/inventory/product-stock/breakup`), Title-Case column headers, and full `Pagination` metadata (`total_records`, `page_size`, `has_previous`).

### 4. Discount Payments Multi-Installment Ledger & Sale Process E-Way Bill / Timeline Enhancements (`DiscountPaymentsPage.tsx`, `SaleProcessList.tsx`, `SaleProcessDetailModal.tsx`, `process_routes.py`)
- **Migration `x9c0d1e2f3a4`:** Added `eway_bill_url` and `eway_bill_name` to `sales_orders`, plus `remarks` and `updated_by_id` to `discount_payments`.
- **Conditional E-Way Bill Upload & Chronological Sale Order Timeline:** Added `POST /api/v1/sales/upload-eway-bill` when `E-Way Bill = Yes` during `Admin Approved -> Acc. Confirmed`, and added chronological stage-by-stage `Status Timeline` views in `SaleProcessList.tsx` and `SaleProcessDetailModal.tsx`.
- **Discount Payments Installment Ledger (`/sales/discount-payments`):** Upgraded to full multi-installment tracking with `PATCH /api/v1/sales/discount-payments/{payment_id}` inline editing, installment history modal, receipt uploads, and live `TOTAL DISCOUNT` / `PAID` / `REMAINING` KPI cards.

### 5. Local Purchase & Import Purchase Bulk CSV/Excel Import Engine & `ImpExpDropdown` Vector SVG Badges (`local_routes.py`, `import_routes.py`, `ImportWizard.tsx`, `LocalPurchasePage.tsx`, `ImportPurchasePage.tsx`, `Companies.tsx`, `style.css`)
- **Professional Vector SVG Icon Badges in `ImpExpDropdown`:**
  - Replaced plain emoji glyphs in `ImpExpDropdown` (`ImportWizard.tsx`) and `Companies.tsx` with 26×26 rounded vector SVG icon badges (`.imp-exp-icon-badge--sample` slate document template, `.imp-exp-icon-badge--import` blue upload badge, `.imp-exp-icon-badge--export` emerald download badge) and an animated chevron on the `Imp / Exp` button.
- **Local Purchase Full Import & Export (`POST /api/v1/purchase/local-orders/import` & `LocalPurchasePage.tsx`):**
  - Added multi-line `.csv` / `.xlsx` import in `backend/app/purchase/local_routes.py` (`import_local_purchases`), grouping rows by `Invoice No.`, validating Supplier, physical Warehouse, and Product masters, auto-computing Expense Factor and `Unit Landing Rate (INR) (VB)`, skipping duplicate Invoice Nos, and isolating invalid invoices via nested savepoints (`db.begin_nested()`).
  - Replaced standalone `Export` on `/purchase/localpurchase` with `<ImpExpDropdown />` (`SAMPLE FILE` via `LOCAL_PURCHASE_SAMPLES`, `IMPORT` column-mapping wizard, `EXPORT` UTF-8 BOM CSV) + `<ImportSummaryPanel />`.
- **Import Purchase Full Import & Export (`POST /api/v1/purchase/import-orders/import` & `ImportPurchasePage.tsx`):**
  - Added multi-line `.csv` / `.xlsx` import in `backend/app/purchase/import_routes.py` (`import_import_purchases`), grouping rows by `Inv. / Con. No.`, validating Supplier, Ordered/Transit/Physical Warehouse, and Product masters, computing dual VB/CB landing costs, applying workflow `stock_in_on_create` rules immediately, skipping duplicate Consignment Nos, and isolating invalid consignments via nested savepoints.
  - Replaced standalone `Export` on `/purchase/importpurchase` with `<ImpExpDropdown />` (`SAMPLE FILE` via dynamic `getImportPurchaseSamples()` `DD-MM-YYYY` dates, `IMPORT` column-mapping wizard, `EXPORT` UTF-8 BOM CSV) + `<ImportSummaryPanel />`.

### 6. Standardized Golden-Amber (`#f59e0b`) `Export` Buttons & Header Action Alignment (`ProductStockPage.tsx`, `StockAdjustmentPage.tsx`, `StockTransferPage.tsx`, `SaleProcessList.tsx`, `ProductReorderPage.tsx`)
- **Unified Standalone `Export` Styling:** Standardized standalone `Export` buttons across **Product Stock** (`/product-stock/list`), **Stock Transactions** (`/reports/stock-transactions`), **Stock Adjustment** (`/stock-adjustment`), **Stock Transfer** (`/stock-transfer`), **Sales Process** (`/sales/process`), and **Product Re-Order** (`/reports/re-order`) to the Companies golden-amber `#f59e0b` (`#d97706` hover) `.btn.btn-imp-exp` theme with a 14×14 vector download SVG icon and UTF-8 BOM CSV/Excel downloads.
- **Module-Specific Header Cleanup & Ordering:**
  - **Stock Adjustment (`/stock-adjustment`):** Replaced `Imp / Exp` with standalone `Export` and removed unused `Bulk Actions`.
  - **Stock Transfer (`/stock-transfer`):** Replaced `Imp / Exp` with standalone `Export` while retaining `Bulk Actions`.
  - **Product Re-Order (`/reports/re-order`):** Shifted standalone golden-amber `Export` (`reorder-btn-export`) behind (to the right of) the Filter funnel button (`reorder-btn-filter`) to match all other ERP list headers.
  - **Stock Transactions (`/reports/stock-transactions`):** Set collapsible filter panel off (collapsed) by default on initial load.

### 7. Sidebar Navigation Polish — Suppliers Active Highlight & Removal of Goods Expected Report (`Suppliers.tsx`, `AppShell.tsx`, `nav.ts`, `App.tsx`)
- **Suppliers Sidebar Active Highlight (`/purchase/suppliers`):** Updated `SuppliersPage` (`Suppliers.tsx`) to pass `activeKey="purchase-suppliers"` matching `NAV_SECTIONS` under **PURCHASE**, and added canonical alias key resolution (`navItem?.key || activeKey`) in `AppShell.tsx` so `Suppliers` highlights active (`.nav-item.active`) just like `Import Purchase` and `Local Purchase`.
- **Goods Expected Report Removal (`REPORTS` Sidebar):** Removed `reports-goods-expected` (`Goods Expected Report`) from `NAV_SECTIONS` in `frontend/src/lib/nav.ts` and redirected `/reports/goods-expected`, `/inventory/goods-expected`, and `/goods-expected` in `App.tsx` cleanly to `/reports/stock-transactions`.

### 8. HRMS Security, Separation-of-Duties, Geolocation Integrity & Payroll Approval Persistence (`backend/app/hrms/*`, `frontend/src/pages/hrms/*`)
- **Strict Separation-of-Duties & Self-Action Blocks:**
  - Restricted company-wide asset summary (`GET /hrms/assets/summary`) and asset metadata/status mutations (`PATCH`/`PUT /hrms/assets/{id}`, `PATCH /hrms/assets/{id}/status`) strictly to Admin or HR (`403 Forbidden` for regular employees).
  - Blocked self-approval on direct attendance regularization (`POST /hrms/attendance/regularizations` with `direct_regularize=True`, restricted to Admin only and rejecting `target_id == ctx.user_id` with `400 Bad Request`).
  - Blocked self-reimbursement on expenses (`POST /hrms/expenses/{id}/reimburse`, `403 Forbidden` when `exp.employee_id == ctx.user_id`).
  - Blocked self-editing of monthly payroll items (`PATCH /hrms/payroll/items/{id}`) and self-adjustment of bonuses/deductions (`POST /hrms/payroll/adjustments`) with `400 Bad Request`.
- **Payroll Approval Persistence, Deduplication & Manager Payslip Scoping:**
  - Updated `POST /hrms/payroll/{month}/approve` to return the full serialized `_serialize_payroll` payload with employee-level deduplication and automatic `APPROVED` status propagation across all child items when the parent payroll is `APPROVED`.
  - Enabled department managers querying `GET /hrms/payroll/payslips?employee_id=ALL` to view `APPROVED` payslips strictly for their `managed_employee_ids`.
- **Attendance Geolocation, Leave, Site Visit & Regression Suite:** Hardened attendance GPS/geofence validation, leave balance & UI state handling, and site-visit lifecycle tracking, backed by comprehensive backend (`test_hrms_batch1_security.py`, `test_hrms_batch2_security.py`, `test_hrms_batch3_integrity.py`, `test_hrms_site_visit_lifecycle.py`) and frontend (`HrmsAttendanceGeolocationSecurity.test.tsx`, `HrmsPayroll.test.tsx`, `HrmsSiteVisitAndEvidence.test.tsx`) test suites.

### 9. `.env`-Driven Cross-ERP Switching, Zero Hardcoded Ports & Strict Local/Render Isolation (`ssoBridge.ts`, `ecosystemSession.ts`, `EcosystemSwitcher.tsx`, `vite.config.ts`, `config.py`, `inquiries/routes.py`, `render.yaml`)
- **Zero Hardcoded Localhost/Port Links:** Removed all hardcoded `localhost`, `127.0.0.1`, and port (`5170`, `5173`, `5174`, `8000`, `8001`, `8002`) fallbacks across `frontend/vite.config.ts` (`loadEnv`), `frontend/src/lib/ssoBridge.ts`, `frontend/src/lib/ecosystemSession.ts`, `frontend/src/components/EcosystemSwitcher.tsx`, `frontend/src/pages/Login.tsx`, `backend/app/core/config.py`, and `backend/app/inquiries/routes.py`.
- **`.env` Locally vs Render Environment in Cloud:** Peer frontend/backend URLs (`VITE_CONTROL_PLANE_URL`, `VITE_CONTROL_PLANE_API_URL`, `VITE_CENTRAL_AUTH_API`, `VITE_YINGLIMA_URL`, `VITE_YINGLIMA_API_URL`, `VITE_INHYMA_URL`, `VITE_INHYMA_API_URL`, `VITE_PORT`, `VITE_API_PROXY_TARGET`) are loaded strictly from `.env` / `.env.defaults` in local development and from Render environment variables when deployed on Render.
- **Strict Cross-Environment Leak Guard (`sanitizeEnvMatchedUrl`):** Updated `routeForCentralSession()`, `enforceCentralLanding()`, `erpUrlFor()`, `controlPlaneUrl()`, and `planSwitch()` so a `localhost`/LAN browser tab never redirects or switches to a hosted `*.onrender.com` URL (even if the shared `ERP_Main` database `erp_instances.base_url` stores Render URLs), and hosted tabs never redirect to `localhost`/LAN.
- **Render Static Build (`tsc -b`) Cleanliness:** Resolved strict `TS6133` / `TS2339` checks in `AttendancePage.tsx` and `ExpensesPage.tsx` so `npm run build` (`tsc -b && vite build`) compiles with zero errors on Render.

---

## [Release 2026-10-28] — Sale Status Update Side Drawer, Multi-Stage Workflow, PO File & Tally Bill Upload

### 1. Interactive Sale Status Update Side Drawer (`SaleProcessList.tsx`, `SaleProcessDetailModal.tsx`)
- **Quick Status Edit Action:** Replaced the legacy centered status popup with the right-hand slide-over **Sale Status Update** `SideDrawer` (`width="420px"`, `maxWidth="95vw"`), opened via the blue pen button (`title="Update Status"`) in the Status column.
- **Multi-Stage Conditional Workflow:**
  - **Pending Stage:** Displays green `Current Status: Pending` banner, `Status` selector (`Sales Confirmed` default, `Cancel`), and **PO File** upload input (`.pdf,.png,.jpg,.jpeg,.xlsx,.xls,.doc,.docx`) with file size preview and `Clear` button.
  - **Sales Confirmed Stage:** Displays `Current Status: Sales Confirmed` banner, `Status` selector (`Admin Approved` default, `Cancel`), and hides the PO File upload field.
  - **Admin Approved Stage:** Displays `Current Status: Admin Approved` banner, `Status` selector (`Acc. Confirmed` default, `Cancel`), and renders `Invoice Date*`, `Invoice No *`, `Tally Bill *` file upload, `E-Way Bill` (`No`/`Yes`), plus `Third Party Invoice / Reference *` when Third-Party Delivery is enabled.
  - **Acc. Confirmed Stage:** Displays `Current Status: Acc. Confirmed` green banner, `Status` (`Gatepass Created`), clean `Remarks` textarea, and bottom `Submit` button matching production (auto-generating Gatepass metadata on submission without extra Gatepass input fields).
  - **Dispatched Stage (`LR` & `Gatepass Cancel`):** Soft green `Dispatched` pill in the table Status column; drawer displays `Current Status: Dispatched`, `Status` dropdown with `LR` and `Gatepass Cancel`, `[ ] Change Transport Info` toggle (editable `Transport Name *`, `Transport Destination`, `Delivery Type *`, `Delivery Charge *` with `Self Pickup` clearing), mandatory `LR File *` upload, `Images/Videos (Upload Multiple)` drag-and-drop + browse dropzone, and `Remarks`.
- **Direct Download Badges & Formatted Timestamps:**
  - Added clickable `📎 PO` and `📎 Bill` download badges in the Status column, PO column (`Yes 📎`), and `SaleProcessDetailModal` (`Detail` box & `Attached Files`), with authenticated `/uploads/private/...?token=` resolution for local private files.
  - Standardized status timestamps below badges to `DD-MM-YYYY hh:mm A`.

### 2. Backend Schema, Alembic Migration & Upload Endpoints (`models.py`, `schemas.py`, `service.py`, `process_routes.py`)
- **Migration `v7a8b9c0d1e2`:** Idempotently added `po_file_url` (`VARCHAR(500)`), `po_file_name` (`VARCHAR(255)`), `tally_bill_url` (`VARCHAR(500)`), `tally_bill_name` (`VARCHAR(255)`), and `eway_bill` (`VARCHAR(10)`, default `'No'`) to `sales_orders` while preserving `invoice_no` and `invoice_date`.
- **Migration `w8b9c0d1e2f3`:** Idempotently added `lr_date`, `lr_file_url`, `lr_file_name`, and `dispatch_media` (`JSON`) to `sales_orders`, and updated `option_lists` (`sale.order.status` -> `dispatched`) so `Dispatched` permits transitioning to both `lr` and `gatepass_cancelled`.
- **New & Enhanced Endpoints:**
  - `POST /api/v1/sales/upload-po`: Uploads client PO document to `inhyma-sales-docs` / `/uploads/private/sales_po/`.
  - `POST /api/v1/sales/upload-tally-bill`: Uploads Tally Bill document to `inhyma-sales-docs` / `/uploads/private/sales_tally_bills/`.
  - `POST /api/v1/sales/upload-lr`: Uploads Lorry Receipt (LR) document to `inhyma-sales-docs` / `/uploads/private/sales_lr/`.
  - `POST /api/v1/sales/upload-dispatch-media`: Uploads multiple dispatch images & videos to `inhyma-sales-docs` / `/uploads/private/sales_dispatch_media/`.
  - `POST /api/v1/sales/orders/{id}/status-with-po`: Atomic multipart status transition with optional PO upload.
  - `PATCH /api/v1/sales/orders/{id}/status`: Extended `SaleOrderStatusUpdate` and `SaleService.update_status` to persist PO, Tally Bill, Invoice, E-Way Bill, LR File, Dispatch Media, and `Change Transport Info` updates.

---

## [Release 2026-10-27] — Sales Process Add New Parity with Proforma, Dynamic Masters, Exceeded Stock Alerts, Upward Comboboxes, and Logo PDF Integration

### 1. Dynamic Organization Logo from ERP Settings in Proforma Invoice PDF (`proformaInvoicePdf.ts`, `ProformaInvoicePdfPage.tsx`)
- **Direct Logo Integration from ERP Settings:** Connected [`generateProformaInvoicePdf`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/lib/proformaInvoicePdf.ts) and [`ProformaInvoicePdfPage.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/ProformaInvoicePdfPage.tsx) to take the company logo configured in **ERP Settings &rarr; Company Logo** (`/organization`).
- **Resolved Header Text Overlap & Corrupted Glyphs:** Eliminated the hardcoded brand text block (`SOLUTIONS LLP ▶` which suffered from jsPDF unicode corruption rendering as `%¶` and overlapping onto the address). Section 2 now renders the real logo image proportionally on the left (52mm x 25mm bounding box) via `doc.addImage` with graceful fallback to `INHYMA_LOGO_BASE64`.
- **Dynamic Organization Info Synchronization:** Replaced hardcoded address and tax lines with dynamic organization profile fields (`company_name`, `address`, `city`, `state`, `postal_code`, `email`, `phone`, `gst_number`) fetched from ERP settings, utilizing `doc.splitTextToSize` to prevent line collisions and ensure clean padding.

### 2. Proforma Invoices & Sale Process: Action Dropdown Upward Positioning & Container Breakout (`ProformaInvoicesPage.tsx`, `SaleProcessList.tsx`, `DiscountPaymentsPage.tsx`, `LocalPurchasePage.tsx`, `ImportPurchasePage.tsx`)
- **Upward Positioning for Lower Rows & Restricted Space:** Fixed the 3-dots (`⋮`) action dropdown menus across the Proforma Invoices list (`/proforma-invoice/list`), Sale Process table (`/sales/process`), Discount Payments, and Purchase modules to open upwards above the action button whenever space below is restricted (`spaceBelow < 320px`) or when interacting with lower rows in short/compact tables (`idx > 0 && paginatedOrders.length <= 3` or `idx >= paginatedOrders.length - 2`).
- **Eliminated Overflow Clipping & Unwanted Scrollbars:** Replaced container-bound `position: absolute` styling with viewport-relative `position: fixed` computed from `getBoundingClientRect()`. This prevents the `.table-scroll` container (`overflow: auto`) from clipping the top menu items when opening upward, and prevents the downward menu from overflowing the table and creating internal vertical scrollbars or obscuring the bottom horizontal scrollbar.
- **Outside Click & Scroll Auto-Close:** Added capture-phase scroll, resize, and window click event listeners to cleanly dismiss the fixed floating menu on user interaction.

### 3. Sales Process: Full Parity with Proforma Invoice's Add New Form (`SaleProcessForm.tsx`)
- **Aligned Add Sales Order Form (`/sales/process/add` & `/sale-order/addedit`):** Updated the Sales Process Add form to match Proforma's Add New feature set, structure, and validation without field name mismatches.
- **100% Dynamic Master & Lookup Options (`useOptions` & `useMasterNames`):** Removed all hardcoded static arrays (`WAREHOUSE_OPTIONS`, `PAYMENT_TERM_OPTIONS`, `SALES_PERSON_OPTIONS`, `TRANSPORT_NAME_OPTIONS`, `THIRD_PARTY_OPTIONS`, `DELIVERY_TYPE_OPTIONS`, `DELIVERY_CHARGE_OPTIONS`, `ADDITIONAL_CHARGE_TYPES`, `PRODUCT_HSN_MAP`, and `SAMPLE_PRODUCTS`) from `SaleProcessForm.tsx`. All dropdown options are now fetched dynamically at runtime from their respective master tables (`/masters/warehouses`, `/masters/payment-terms`, `/masters/transports`, `/masters/additional-charges`, `/masters/products`), lookup option lists (`common.yes_no`, `delivery.type`, `delivery.charge`), `/companies/sales-persons`, and `/sales/planning-consignments`.
- **Entity Cards with Drawers:** Wired the 3 entity cards (Company, Billing Address, Shipping Address) to use `ClientNameAutocomplete` with `AddCompanyDrawer`, inline business type and GST display, and pencil edit / `+ Add` actions connected to `EditAddressDrawer`.
- **Dynamic Taxes & Warehouse Stock Auto-Resolution:** Added stock catalog caching from `/inventory/product-stock?limit=500` per warehouse (Mumbai, Ahmedabad, Indore) and tax resolution from `/masters/taxes` via `getAutoHsnForProduct()` and `resolveGstPercent()`.
- **Exceeded Stock Alert Banner & Input Highlighting:** Added top warning banner (`data-testid="alert-exceeded-stock"`) and red styling with badge (`Qty: ... ⚠️ Exceeds Available!`) whenever entered quantity exceeds available stock, with blur toast warnings.
- **Grey Locked Calculated Cells:** Grey-locked `#f8fafc` readOnly cells for HSN, Taxable Amount, GST %, GST Amount, and Total, calculating dynamically with standard ERP formula `(unit_price - unit_discount) * quantity`.
- **Standardized Terms and Conditions:** Configured standard 3-rule terms and conditions:
  1. Transport Charges: To Pay.
  2. Payment Terms: 100% Before Dispatch.
  3. Order once confirmed, cannot be cancelled.
- **Default Status "Pending" & Schema Synchronization:** Automatically assigns status `"pending"` on create payload, ensuring newly created sales orders start directly in the pending workflow status. Sends synchronized payload fields (`buyer_name`, `company_name`, `transport_name`, `transporter_name`, `expected_delivery_date`, `delivery_date`, `city`, `state`) preventing schema rejections.
- **Self-Pickup Automation:** When transport is Self Pickup, automatically hides Row 3 (Destination, Delivery Type, Delivery Charge) and removes delivery type/charge validation requirements.
- **Additional Charges Checkbox & Default Rows:** Checkbox toggle for `[✓] Additional Charges` (`data-testid="checkbox-additional-charges"`) with standard default rows (Transport Charges HSN 996511 and Packing & Forwarding HSN 996713) and upward-opening comboboxes (`placement="up"`).
- **Date & Discount Validations:** Implemented `parseDateAny` blocking expected delivery dates in the past, and validation preventing unit discounts from exceeding unit prices.

### 4. Table Combobox Dropdown Upward Direction (`placement="up"`)
- **Upward Popover Flipping for In-Grid Comboboxes:** Configured `placement="up"` on Combobox inputs rendered inside table cells and additional charge rows across `SaleProcessForm.tsx` and `ProformaInvoicesPage.tsx`.
- **Prevented Scroll Boundary Collision:** The dropdown menu floats cleanly above the cell trigger (`bottom: 100%`, `margin-bottom: 4px`), guaranteeing options are never clipped under horizontal table scrollbars or cut off by the table container bottom.

### 5. Sales Process Backend Order Creation & PostgreSQL Alignment (`models.py`, `service.py`, `stock_service.py`)
- **Resolved 500 "An unexpected error occurred" on Order Submission:** Fixed the unhandled 500 exceptions triggered when clicking the Submit/Save button in the Sales Process form (`/sales/process/add` & `/sale-order/addedit`).
- **PostgreSQL AsyncPG Date Formatting (`service.py`):** Converted `order_date` and `delivery_date` explicitly to ISO date strings (`.isoformat()`) before assigning them to `SaleOrder` model attributes. In PostgreSQL via `asyncpg`, columns typed as `VARCHAR(50)` strictly require string parameters; passing raw Python `datetime.date` objects resulted in `asyncpg.exceptions.DataError: (expected str, got date)`.
- **Foreign Key Metadata Registration (`models.py`):** Added explicit top-level imports of `app.buyers.models`, `app.masters.company_list.models`, `app.planning.models`, and `app.users.models` in `backend/app/sales/models.py`. This ensures SQLAlchemy's `Base.metadata` always has the referenced foreign-key target tables (`buyers`, `master_companies`, etc.) registered, eliminating `sqlalchemy.exc.NoReferencedTableError` when validating foreign keys.
- **Implemented `is_physical_warehouse` Method (`service.py`):** Defined the missing `is_physical_warehouse` method on `SaleService` using `stock_service.get_warehouse()` and `stock_service.is_physical()`, resolving `AttributeError: 'SaleService' object has no attribute 'is_physical_warehouse'`.
- **Physical vs Non-Physical Warehouse Stock Rule (`stock_service.py`):** Fixed `is_physical()` to classify main physical warehouses correctly (e.g. Mumbai, Ahmedabad, Indore) by checking `w.main_warehouse_id is None` and that the warehouse name does not contain "transit" or "ordered". Per the specification in `Sales & PI Process.docx`:
  - Ordered and Transit warehouses are permitted to operate with negative stock during order generation.
  - Physical warehouses strictly reject negative stock with a clear, descriptive HTTP 409 `ConflictException` (`Not enough stock of '...' in ... (available ..., needed ...)`), which is surfaced directly to the operator in the UI instead of a generic 500 error.
- **PostgreSQL Idle Transaction Clearing & Server Recovery:** Cleared dangling `idle in transaction` backend locks on the database and verified backend starts cleanly and serves requests with sub-millisecond response latency.

### 6. Sales Process Live KPI Metrics & Status Tabs Dynamic Calculation Engine (`SaleProcessList.tsx`, `process_routes.py`, `repository.py`)
- **Resolved Static & Zero Counts/Amounts in Sales Process (`/sales/process`):** Fixed the issue where all Top 6 KPI summary cards (`ALL: ₹ 0.00 (0)`, `ADMIN CONFIRMED TO LR: ₹ 0.00 (0)`, `PENDING: ₹ 0.00 (0)`, `ADMIN APPROVED: ₹ 0.00 (0)`, `LR: ₹ 0.00 (0)`, `CANCELLED: ₹ 0.00 (0)`) and the 10 status tabs (`All (0)`, `Pending (0)`, `Sales Confirmed (0)`, `Admin Approved (0)`, `Acc. Confirmed (0)`, `Gatepass Created (0)`, `Dispatched (0)`, `Gatepass Cancelled (0)`, `LR (0)`, `Cancelled (0)`) showed zero counts and amounts despite active orders existing in the database.
- **Backend Aggregate Metrics Calculation (`repository.py` & `process_routes.py`):**
  - Updated `GET /api/v1/sales/orders` (`list_sale_orders`) to call `service.repo.get_metrics(...)` with role visibility constraints (`warehouses`, `exclude_statuses`) and date/buyer filters, returning `"metrics"` in the standard response envelope.
  - Included `"sales_confirmed"` in `admin_to_lr_count` and `admin_to_lr_amount` calculations alongside `admin_approved`, `acc_confirmed`, `gatepass_created`, `dispatched`, and `lr`.
  - Added support for `including_gst: bool = Query(default=True)` in `list_sale_orders` and `SaleRepository.get_metrics(...)`, using `func.coalesce(SaleOrder.amount_inc_gst, SaleOrder.total_amount, 0.0)` when `including_gst=True` and `func.coalesce(SaleOrder.total_basic, SaleOrder.total_amount, 0.0)` when `including_gst=False`.
  - Standardized string-based date comparisons (`order_date >= str(date_from)`) to guarantee compatibility with `VARCHAR(50)` date columns in PostgreSQL via `asyncpg`.
- **Frontend Effective Metrics & Real-Time Calculation Fallback (`SaleProcessList.tsx`):**
  - Implemented `computeMetricsFromOrders(orderList, incGst)` to calculate real-time counts and sums directly from loaded orders as immediate feedback and offline/network fallback.
  - Implemented `effectiveMetrics` hook prioritizing backend aggregate metrics in runtime production, live order computations when orders are present, and test mocks during Vitest test runs.
  - Connected `including_gst` toggle to re-fetch backend metrics and dynamically toggle amounts on the KPI cards and table headers.
  - Fixed KPI card filtering for `admin_confirmed_to_lr` to include orders with status `sales_confirmed`, `admin_approved`, `acc_confirmed`, `gatepass_created`, `dispatched`, and `lr`.

### 7. Sales Process: Pending Order Action Menu Stage Isolation (`SaleProcessList.tsx`, `SaleProcessListPage.test.tsx`)
- **Restricted Action Menu for Orders in Pending Status:** Configured the 3-dots (`⋮`) action dropdown menu in the Sales Process table (`/sales/process`) to strictly display **only** `Edit`, `SO Files`, and `Delete` whenever an order's status is `pending`.
- **Suppressed Premature Stage Actions:** Cleanly hid post-confirmation actions (`Print SO (Pricing)`, `Warehouse SO (No Pricing)`, `Gate Pass PDF`, `Download Gate Pass`, and `Send LR to Client`) from appearing on pending orders, ensuring operators only see actions appropriate for the current order lifecycle stage.
- **Automated Regression Suite:** Updated `SaleProcessListPage.test.tsx` verifying that pending orders only render `Edit`, `SO Files`, and `Delete`, and assert that downstream PDF and dispatch actions are strictly omitted from the DOM.

### 8. Sales Process: "Upload Files" Slide-Over Drawer on SO Files Action (`SaleProcessList.tsx`, `SaleProcessListPage.test.tsx`)
- **Full Parity with Production Reference (`erp.inhymasolutions.com/sale-order/list`):** Rewired the "SO Files" action in the row kebab menu (`⋮`) from opening the full Sales Details modal to launching the dedicated **"Upload Files"** slide-over drawer (`<SideDrawer width="400px">`).
- **Interactive UI Components Matching Screenshot:**
  - **Header:** Displays clean "Upload Files" title with top-right `✕` dismiss button.
  - **"Check All Upload Files" Action Banner:** Soft green pill-styled action button (`#dcfce7`) with info badge `ⓘ` allowing users to view, inspect, and preview all existing attachments uploaded for the sales order.
  - **PO File Input:** Form field with bold "PO File" label and bordered native file picker for selecting local client Purchase Order documents (PDFs, scans, images) with file size indicator.
  - **Pinned Submit Button:** Pinned full-width blue Submit button (`#0061f2`) at the bottom of the drawer that attaches the file, updates the order record, synchronizes local state with PO attachment indicators, and confirms with a success toast.

### 9. Sales Process: Sales Confirmed Action Menu Stage Isolation & Direct Cancel Status Transition (`SaleProcessList.tsx`, `SaleProcessListPage.test.tsx`)
- **Stage Isolation for Orders in "Sales Confirmed" Status:** Configured the 3-dots (`⋮`) action dropdown menu in the Sales Process table (`/sales/process`) to strictly display **only**:
  1. **Edit** (pencil icon): Opens the sales order edit form (`/sales/process/edit/:id`).
  2. **SO Files** (document icon): Opens the "Upload Files" slide-over drawer for viewing and uploading PO files and attachments.
  3. **Cancel** (ban icon): Directly transitions the order status to `cancelled` and immediately navigates to the **Cancelled** tab.
  4. **Delete** (trash icon): Deletes the order after confirmation prompt.
- **Suppressed Downstream Stage Actions:** Cleanly omitted downstream actions (`Print SO (Pricing)`, `Warehouse SO (No Pricing)`, `Gate Pass PDF`, `Download Gate Pass`, and `Send LR to Client`) for orders in `Sales Confirmed` status, restricting those actions exclusively to downstream stages (`admin_approved`, `acc_confirmed`, `gatepass_created`, `dispatched`, `lr`).
- **Direct Status Cancellation Workflow (`handleCancelOrder`):**
  - When clicking **Cancel**, the user is prompted for confirmation (`Are you sure you want to cancel order ...?`).
  - Upon confirmation, it closes the dropdown and optimistically transitions the order status to `cancelled` with an updated timestamp.
  - Sends a `PATCH /api/v1/sales/orders/{id}/status` request with `{ "status": "cancelled", "remarks": "Cancelled by user from Sales Confirmed stage" }`, ensuring compliance with the database workflow rules (`reason_required_to: ["cancelled"]`).
  - Automatically switches the active tab to `cancelled` (`setActiveTab("cancelled")`), moving the order directly into the Cancelled status tab as visually designated.
  - Automatically recalculates dynamic KPI cards and status tabs (`sales_confirmed` count decrements by 1; `cancelled` count increments by 1; financial totals update).
- **Automated Regression Suite (`SaleProcessListPage.test.tsx`):**
  - Added unit test verifying that `Sales Confirmed` orders display only `Edit`, `SO Files`, `Cancel`, and `Delete` in the action menu, and asserting downstream actions are absent.
  - Added unit test verifying that clicking `Cancel` invokes `apiPatch` with status `cancelled` and moves the active view to the `Cancelled` tab.

### 10. Sales Process: Full 9-Status Action Menu Matrix, LR Duplicate, and SO Files Drawer File Deletion (`SaleProcessList.tsx`, `SaleProcessForm.tsx`, `SaleProcessListPage.test.tsx`, `SaleProcessFormPage.test.tsx`)
- **Comprehensive Status-Specific Action Menu Matrix across all 9 Order Statuses:**
  Configured the 3-dots (`⋮`) action dropdown menu in the Sales Process table (`/sales/process`) to strictly enforce user-specified actions tailored to each workflow stage:
  1. **Pending (`pending`):** `Edit`, `SO Files` (with delete option), `Delete`.
  2. **Sales Confirmed (`sales_confirmed`):** `Edit`, `SO Files` (with delete option), `Cancel`, `Delete`.
  3. **Admin Approved (`admin_approved`):** `SO Files` (with delete option), `Cancel`, `Delete`.
  4. **Acc Confirmed (`acc_confirmed`):** `SO Files` (with delete option), `Delete`.
  5. **Gatepass Created (`gatepass_created`):** `Download Gatepass`, `SO Files` (with delete option), `Delete`.
  6. **Dispatched (`dispatched`):** `Download Gatepass`, `SO Files` (with delete option), `Delete`.
  7. **Gatepass Cancelled (`gatepass_cancelled`):** `SO Files` (with delete option), `Cancel`, `Delete`.
  8. **LR (`lr`):** `Duplicate`, `Download Gatepass`, `Delete`.
  9. **Cancelled (`cancelled`):** `Delete`.
- **Elimination of Unrequested Menu Items:**
  Cleanly removed `Print SO (Pricing)`, `Warehouse SO (No Pricing)`, `Gate Pass PDF`, and `Send LR to Client` from the kebab action dropdown across all statuses.
- **Direct Status Cancellation on `Cancel` Action:**
  For statuses with cancellation capability (`sales_confirmed`, `admin_approved`, `gatepass_cancelled`), clicking **Cancel** directly updates the record's status to `cancelled`, sends `PATCH /sales/orders/{id}/status`, displays a confirmation toast, and navigates immediately to the **Cancelled** tab.
- **LR Duplicate Workflow Integration:**
  On LR orders, clicking **Duplicate** navigates to `/sales/process/add?duplicate_id=${o.id}`. `SaleProcessForm.tsx` extracts `duplicate_id`, loads the source order's items, customer details, and delivery settings, clears `order_no`, and sets the header to `"Add Sales Order (Duplicate)"` to allow seamless creation of a new order starting in `pending` status.
- **SO Files Drawer File Deletion Capability:**
  Updated the "Upload Files" slide-over drawer to allow deleting uploaded attachments and PO documents:
  - Each uploaded file in the list provides a dedicated **Delete** button (`data-testid="btn-delete-file-{idx}"`).
  - Attached Purchase Order file provides a dedicated **Delete** button (`data-testid="btn-delete-po-file"`), unlinking the PO, resetting `po: "No"`, and clearing `po_file` and `po_attachment`.
  - Added "Clear" button for newly selected files prior to submission.
- **Automated Regression Testing (26/26 Passing):**
  Added comprehensive tests in `SaleProcessListPage.test.tsx` and `SaleProcessFormPage.test.tsx` validating each status's action menu, drawer file deletion, and duplicate prefilling.

### 11. Sales Process: Collapsible Filter Panel 13-Field Grid and Dropdown Sales Person Selection (`SaleProcessList.tsx`, `SaleProcessListPage.test.tsx`)
- **13-Field Filter Grid Layout Matching Legacy UI:**
  - Organized the collapsible filter panel (`data-testid="sale-process-filter-panel"`) into a clean 6-column grid matching the user's reference layout:
    - **Row 1 (6 Date Boundary Inputs):** `Order Date From`, `Order Date To`, `Invoice Date From`, `Invoice Date To`, `Exp. Delivery From`, and `Exp. Delivery To`.
    - **Row 2 (6 Selection & Search Filters):**
      - `State`: All 36 Indian States and Union Territories.
      - `Dispatch Status`: All / Yes (Dispatched or LR) / No (Pending Dispatch).
      - `Warehouse`: All / Mumbai / Mumbai Transit / Ahmedabad / Indore (dynamically merged with existing orders).
      - `Sales Person`: Dropdown select (`<select>`) populated dynamically with unique sales person names from system users and orders (`All`, `Admin`, `Dhairya Shah`, etc.).
      - `Company`: Client / company name substring filter.
      - `Third Party`: All / Yes / No.
    - **Row 3 (Action Row):**
      - `PO`: Purchase Order status dropdown (All / Yes / No).
      - Right-aligned `Reset` (`#64748b`) and `Search` (`#f59e0b`) buttons.
- **Dynamic Sales Person Dropdown:**
  - Changed the Sales Person filter from a manual text input to a selectable `<select>` dropdown populated dynamically from user records and active orders, eliminating typographical errors and ensuring immediate discovery of sales representatives.
- **Client-Side & Backend Filter Synchronization:**
  - Search applies date boundaries, dispatch status, warehouse, sales person, company name, third party flag, and PO status filters.
  - Reset cleanly restores all 13 fields and reloads unfiltered order data.
- **Automated Regression Suite (28/28 Passing):**
  - Updated Vitest tests in `SaleProcessListPage.test.tsx` verifying the 13-field grid layout, Sales Person dropdown options, filter execution, and clean state reset.

## [Release 2026-10-26] — Dynamic Organization Company Logo, Product Category Rewiring, Migration Idempotency, and Multi-ERP Identity Alignment

### 1. Dynamic Organization Company Logo in AppShell Sidebar (`AppShell.tsx`, `brand.ts`)
- **Restored Dynamic Logo Resolution:** Replaced static hardcoded fallback `/logo.png` in the sidebar header with dynamic resolution via `resolveBrandInfo()`.
- **ERP Settings Synchronization:** Subscribed `Sidebar` to `subscribeBrandLogo(setBrandLogo)` so any logo uploaded and saved in **ERP Settings &rarr; Organization** (`logo_data` / `logo_url`) immediately updates the sidebar header across all active tabs in real time without requiring a page refresh.
- **Graceful Image Fallback:** Rendered with `resolveImageUrl(brandLogo) || "/logo.png"` with an `onError` fallback ensuring robust rendering across development, local storage, and remote environments.

### 2. Product Master: Rewired Product Type to Category & SideDrawer Cleanup (`Products.tsx`)
- **Category Badge Rewiring:** Replaced hardcoded "Machine" / "Spare Part" type badges in the product catalog table with the dynamic **Category** (`getCategoryNameForProduct(p)`).
- **Machine Spares Viewer Integration:** Retained click action for machine-type categories to open the dedicated machine spare parts viewer and compatibility matrix.
- **SideDrawer Deduplication:** Removed redundant duplicate Category row in the Identity & Classification grid of the product details side-drawer.

### 3. Proforma Invoices: Add Company Drawer TypeScript Build Fixes (`AddCompanyDrawer.tsx`)
- **Unused Identifier Cleanup:** Cleaned up unused `apiPost` import to resolve strict TypeScript `TS6133` compilation errors.
- **Saving Lifecycle Wiring:** Connected `setSaving(true)` and `setSaving(false)` with `try / finally` in `handleSubmit` ensuring the submit button displays `"Saving..."` and disables during submission.

### 4. Database Migrations: Render Idempotency Guarding (`s4d5e6f7a8b9`, `t5e6f7a8b9c0`)
- **Eliminated `DuplicateTable` Startup Crash:** Added `sa.inspect(bind)` and `if not insp.has_table(...)` guards to `s4d5e6f7a8b9_create_feed_post_departments_table.py`.
- **Feed Interactions Idempotency:** Added table and index existence guards for `feed_post_comments`, `feed_post_reactions`, and `feed_post_reads` in `t5e6f7a8b9c0_create_feed_interactions_and_tracking_tables.py`.

### 5. Notification Engine: Unread Count Endpoint (`notifications/routes.py`)
- **Added `GET /api/v1/notifications/unread-count`:** Implemented lightweight unread count endpoint querying `count_unread_for_user(user_id)` to satisfy the frontend notification bell background poller without 404 errors.
- **HTTP Method Support:** Supported both `PATCH` and `POST` on `/api/v1/notifications/{id}/read`.

### 6. Profile Synchronization & Multi-ERP Identity Alignment (`auth.ts`, `AppShell.tsx`, `erp_keys.py`)
- **Throttled Profile Sync:** Added `Auth.shouldSyncProfile()` (60-second cooldown) and `Auth.markProfileSynced()` to resolve runtime `TypeError`.
- **Inhyma ERP Identity:** Corrected `<EcosystemSwitcher currentKey="inhyma" />` and `enforceCentralLanding("inhyma")` in Inhyma AppShell.
- **Federation Key Matching:** Removed redundant `str()` calls in `erp_keys.py` and hardened case/separator matching with ERP_Main.

### 7. Product Master: Floating Duplicate Name Suggestion Overlay (`Products.tsx`)
- **Non-Disruptive Floating Overlay:** Transformed the inline warning banner into a floating dropdown popover positioned directly below the Product Name input (`absolute left-0 right-0 top-full mt-1 z-30`).
- **Real-Time Similarity Feedback:** Displays real-time matching percentage chips (e.g. `95% match`), product code, and item name with click-to-inspect link without displacing form fields or shifting modal layout.

### 8. Verification & Test Suite
- Frontend builds passing cleanly via `npx tsc -b` (0 errors, 0 warnings across `Inhyma_ERP/frontend`, `Yinglima_ERP/frontend`, and `ERP_Main/frontend`).
- Backend unit test suites passing for ERP key matching (`test_erp_key_matching.py`), landing decision routing (`test_landing_decision.py`), and spoke access propagation (`test_grant_access_reaches_spokes.py`).

---

## [Release 2026-10-26] — Feed & Employee Messaging: Universal Access & 1-to-1 Private Chat Architecture

### 1. Phase 1 — Open Broadcasting for All Authenticated Employees
- **Universal Announcement Creation:** Removed arbitrary `feed.create` and `feed.manage` permission barriers from announcement publishing. Every authenticated employee across every department can now create, publish, and target announcements directly from the Feed.
- **Universal Targeting Support:**
  - Company-wide broadcast (`ALL` audience).
  - Multi-department targeting (`SELECTED` audience with `department_ids`).
  - Individual employee targeting (`SELECTED` audience with `recipient_ids`).
  - Combined department and individual employee targeting.
- **Author Ownership Protection:** Authors retain sole permission to update or soft-delete their own announcements. Non-authors and general administrators cannot edit or delete another user's announcements (`HTTP 403 Forbidden`).
- **Tenant & Entity Integrity:** Preserved company boundaries and verified targeted departments and employees against active database records.

### 2. Phase 2 — 1-to-1 Direct Private Messaging Module
- **Database Architecture & Alembic Migration:**
  - Applied migration `u6f7a8b9c0d1_create_feed_direct_messaging_tables.py` creating:
    - `feed_conversations`: Holds 1-to-1 conversation state with timestamps, soft deletion, and participant tracking.
    - `feed_conversation_participants`: Tracks member participation (`user_id`), uniqueness (`uq_feed_conv_participant`), and individual read timestamps (`last_read_at`).
    - `feed_direct_messages`: Stores message body, sender reference (`sender_id`), soft deletion (`deleted_at`), and edited flag (`is_edited`).
- **Strict Participant-Only Isolation:**
  - Conversations and messages are visible strictly to the two active participants.
  - Other employees, department colleagues, and Administrators receive `HTTP 403 Forbidden` on any direct attempt to fetch conversation metadata or message history.
  - Prevented ID guessing and unauthorized traversal via explicit participant membership enforcement in `FeedService`.
- **Author-Only Message Lifecycle:**
  - Senders can edit (`PATCH /api/v1/feed/messages/{id}`) and soft-delete (`DELETE /api/v1/feed/messages/{id}`) their own messages.
  - Recipients and third parties are strictly prohibited from editing or deleting messages (`HTTP 403 Forbidden`).
- **Sender Identity Verification:** Authenticated JWT claims (`current_user.id`) strictly determine sender identity; client-supplied sender IDs are completely disallowed.

### 3. Phase 3 — Notifications, Unread Indicators & Read Tracking
- **ERP Notification Integration:** New private messages dispatch an ERP notification via `NotificationService` without exposing confidential message text to external logging or unauthorized channels.
- **Unread Badge & Status Tracking:**
  - `GET /api/v1/feed/conversations/unread-count` delivers real-time unread counts for tab badge indicators.
  - `POST /api/v1/feed/conversations/{id}/read` automatically updates `last_read_at` when a conversation thread is viewed.

### 4. Phase 4 & 5 — Frontend Split-Pane UI & Comprehensive Test Suite
- **Interactive UI (`FeedDirectMessages.tsx`):**
  - Two-pane responsive split layout: conversation thread list on the left with search, active chat view on the right.
  - Start New Conversation modal using real-time employee typeahead search via `feedApi.getEligibleRecipients()`.
  - Inline message editing and quick soft-deletion.
  - Top tab switcher on `FeedPage.tsx` (`📢 Announcements` vs `💬 Direct Messages`).
- **Automated QA & Security Test Coverage:**
  - Added master acceptance suite `tests/test_feed_open_access_and_messaging.py` covering all 10 Phase 5 verification scenarios with 3 ordinary employees across 3 departments (Engineering, Sales, HR) with zero feed permissions, plus 1 Admin.
  - Added frontend test suite `FeedDirectMessages.test.tsx` and updated `FeedPage.test.tsx` and `FeedInteractions.test.tsx`. All 34 Vitest tests passing.
  - TypeScript build passes cleanly with zero errors (`tsc -b && vite build` built in 16s).

## [Release 2026-10-23] — Proforma Invoice Address Drawers & Future Dates, Local Purchase Safety & Landing Rate (VB), and Feed & Broadcast Ecosystem Integration


### 1. Proforma Invoices: Connected Address Cards, Drawers & Future Date Constraints
- **Expected Delivery Date (`expected_delivery_date`):**
  - Added dedicated Expected Delivery Date input to the Proforma Invoice Add/Edit modal.
  - Automatically defaults to the current day (`today`).
  - Strict date rule: only today and future dates are permissible (`min={todayIso}`). Attempting to select past calendar dates is disabled in the picker.
- **Connected Billing & Shipping Address Cards:**
  - Company selection in the Billing and Shipping address blocks dynamically binds to the selected company profile.
  - Selecting a company automatically fills and renders the respective Billing or Shipping Address card containing address lines, city, state, pincode, GSTIN, and contact details.
- **Slide-Over "Add Company" Drawer (`AddCompanyDrawer.tsx`):**
  - Integrated a `+ Add` button beside the company selector that triggers a high-density slide-over drawer.
  - Allows immediate creation of Customer, Supplier, or Both accounts with GSTIN, PAN, primary calling phone, email, and addresses.
  - Upon successful creation, the new company is automatically selected in the Proforma form with its addresses populated.
- **Slide-Over "Edit Address" Drawer (`EditAddressDrawer.tsx`):**
  - Added an `Edit` action button inside both the Billing and Shipping address preview cards.
  - Clicking `Edit` opens the drawer prefilled with the active address data (address line 1 & 2, state, city, pincode, GSTIN).
  - Saving the drawer updates the specific Proforma Invoice address state directly without mutating or dirtying the master company catalog.
- **Side Scrollbar Support:**
  - Added clean horizontal and vertical scrollbar overflow handling for tables and dense modal views.

### 2. Local Purchase: Landing Rate Renaming, Side Scrollbar & Confirmed Order Delete Protection
- **Column Header Renaming:**
  - Standardized label across table and PDF views: renamed `Unit Landing Rate (INR)` to **`Unit Landing Rate (INR) (VB)`** to clearly designate Value-Based expense allocation.
- **Side Scrollbar Overflow:**
  - Added table-level horizontal side scrollbar styling for the local purchase order grid and items breakdown.
- **Confirmed Order Delete Lockout:**
  - In `LocalPurchasePage.tsx`, orders with status `Confirmed` strictly hide the `Delete` action button from the row action menu (`⋮`).
  - Server-side guard in `app/purchase/local_routes.py` enforces deletion lockout: returns HTTP 400 if a deletion attempt is made on a confirmed purchase order.

### 3. Feed & Broadcast Module: Ecosystem Pull & Merge Integration
- **Upstream Merge from GitHub (`rupeshinhyma-oss/ERP`):**
  - Clean pull and fast-forward merge of remote commits (`399c750`, `632f0e0`, `4371dad`, `3098a69`).
  - Integrated enterprise **Feed & Broadcast Module** with RBAC and interaction privacy:
    - **Backend Models & Endpoints (`app/feed`):** `FeedPost`, `FeedPostRecipient`, `FeedPostDepartment`, `FeedComment`, `FeedReaction`, and `FeedRead` models. Complete REST endpoints under `/api/v1/feed` for posts, pinned announcements, comments, reactions, and audience-targeted broadcasts.
    - **Frontend Feed UI (`frontend/src/pages/feed`):** Interactive feed timeline, `FeedComposer` with department/role targeting, `FeedPostCard`, `FeedEditModal`, rich emoji reactions, and comment threading.
    - **Alembic Reconciled Head:** Migrations `c2b3c4d5e6f7a8`, `d4e5f6a7b8c9`, and `e6f7a8b9c0d1` linearized cleanly on top of `d32a657d3f2f` to unified head `t5e6f7a8b9c0 (head)`.
- **Product Test Alignment:**
  - Aligned zero-stock mock queries with warehouse stock resolution in `test_crm_reports_and_analytics.py` and `test_product_dimensions_and_classification.py`.

## [Release 2026-10-23] — Machine Spare Parts View & Mapping, SideDrawer Redesign, Delete Protection, and Alembic Deployment Resilience

### 1. Dedicated Machine Spare Parts Page & View
- **Dual-Tab Interface (`Selected` & `All Spare Parts`):**
  - Built dedicated Machine Spares management page displaying tabbed navigation:
    - **`Selected (<count>)`**: Displays only the spare parts currently mapped and compatible with the selected Machine.
    - **`All Spare Parts (<count>)`**: Displays the global catalog of spare parts with search and pagination, allowing operators to quickly link/unlink spares.
- **11-Column Table Architecture:**
  - Standardized complete 11-column data table:
    1. `#` (Row index)
    2. `PART NO.` (Spare part number)
    3. `ITEM CODE` (SKU identifier)
    4. `PRODUCT NAME` (Catalog item name)
    5. `BRAND` (Manufacturer brand badge)
    6. `CATEGORY` (Top-level taxonomy)
    7. `SUB CATEGORY` (Secondary classification)
    8. `OEM COMPATIBILITY` (OEM model notes)
    9. `PRICE (INR)` (Standard unit price formatted in INR)
    10. `SPECIFICATION` (Technical specs / attributes)
    11. `ACTION` (`+ Add` to machine, `✓ Added` status indicator, `Remove` from machine).
- **Multi-Machine Relational Mapping:**
  - Architecture fully supports shared and unique spare parts across machines:
    - Multiple machines can share identical standard spares (e.g. common bearings, belts, heating elements).
    - Specialized machines retain their own distinct machine-specific spare parts.
    - Mapping and unmapping actions dynamically update `product_machine_spares` relational records and `applicable_machine_ids` arrays.

### 2. SideDrawer Redesign & Spare Parts Integration
- **Header Action Button Elevation:**
  - Upgraded [`SideDrawer.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/components/SideDrawer.tsx) with a new `headerActions` prop slot.
  - Moved the `Edit Product` action button from the bottom fixed footer directly into the drawer's top-right header adjacent to the close (`✕`) button.
  - Removed the redundant bottom fixed action button row, eliminating bottom-bar occlusion and allowing the drawer content to scroll freely to the viewport bottom.
- **Dedicated Spare Parts Section in Machine Detail Drawer:**
  - When viewing any Machine in the Product Master detail drawer, a dedicated **Spare Parts** section renders the count of mapped spares.
  - Lists mapped spare items with part code, name, and brand.
  - Provides a direct `Manage Spare Parts →` action link that opens the dedicated Machine Spares page for that specific machine.

### 3. Product Master Catalog Safety & Delete Option Removal
- **Master Catalog Guard (`ProductListPage.tsx`):**
  - Removed the row-level `Delete` action button from the `ACTION` column in the Product Master list view.
  - Prevents accidental operator deletion of master catalog products that may be referenced in historical transactions, purchase orders, or BOM mappings.

### 4. Alembic Migration Chain Merge & Deployment Resilience
- **Alembic Multi-Head Reconciliation:**
  - Resolved deployment failure on Render where `server.py` halted with exit code `255` (`Multiple head revisions are present for given argument 'head'`).
  - Merged two divergent branch heads (`m9c0d1e2f3a4` inventory integrity and `q2c3d4e5f6a7` task recurring schedules) into single unified head `d32a657d3f2f` via [`d32a657d3f2f_merge_inventory_and_crm_heads.py`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/backend/alembic/versions/d32a657d3f2f_merge_inventory_and_crm_heads.py).
- **Idempotent Migration Hardening:**
  - Added `sa.inspect(conn)` guards to [`n5d6e7f8g9h0_add_company_id_to_crm_leads.py`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/backend/alembic/versions/n5d6e7f8g9h0_add_company_id_to_crm_leads.py) and [`p6e7f8g9h0i1_create_crm_quotations_and_lead_products.py`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/backend/alembic/versions/p6e7f8g9h0i1_create_crm_quotations_and_lead_products.py), ensuring table and column additions are idempotent and skip gracefully if already present in production.
- **Server Startup Hardening (`server.py`):**
  - Updated [`server.py`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/backend/server.py#L38-L58) to execute `alembic upgrade heads` (plural) during container boot, ensuring multi-branch compatibility and preventing startup termination.
- **Verification:**
  - Full test verification passing with `test_single_migration_head`, `test_tasks_recurring` (19/19 passed), and `test_health`.

## [Release 2026-10-22] — Import Purchase: Real Uploaded Invoice File Display, Zero-Synthetic-PDF Enforcement & Dedicated Streaming Endpoint

### 1. Zero Synthetic PDF Generation in Import Purchase
- **Removal of Synthetic PDF Generation (`ImportPurchasePdfPage.tsx`):**
  - Completely eliminated all calls and imports of `generateImportPurchaseBillPdf` in [`ImportPurchasePdfPage.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/ImportPurchasePdfPage.tsx).
  - The application no longer fabricates or renders any synthetic itemized invoice PDF for Import Purchase consignments.
  - When viewing or downloading an invoice, the system strictly serves and renders the **actual file uploaded by the operator** in the "Attach Invoice" field on the Add/Edit form.

### 2. Multi-Format Uploaded File Viewer (`ImportPurchasePdfPage.tsx`)
- **Native Inline PDF Preview:**
  - When the uploaded file is a PDF (e.g. `SEALING MACHINE INFORMATION.pdf`), fetches the original file blob via authenticated stream and renders it inside a full-height `<iframe src={fileUrl} />`.
  - Supports browser native PDF tools (zoom, rotation, page navigation, search).
  - Top action toolbar provides:
    - `← Back to Import Purchase List`
    - Dynamic title: `Bill File: <Consignment No> (<Original Filename>)`
    - `🖨️ Print`: Prints the previewed document.
    - `⬇️ Download PDF`: Downloads the exact uploaded PDF with its original filename.
- **Image Preview (`.png`, `.jpg`, `.jpeg`, `.webp`, `.gif`, `.svg`):**
  - Cleanly displays the uploaded image centered in the viewer with download button.
- **Document Card Preview for Non-Inline Formats (`.docx`, `.xlsx`, `.doc`):**
  - For formats that browsers cannot natively render inline in an iframe (e.g. `Import Purchase (inhyma).docx`), renders an informative document card displaying:
    - Document icon 📄
    - Original filename and formatted file size (e.g. `197.0 KB`)
    - Consignment number badge
    - Prominent `⬇️ Download <Filename>` button.
- **Empty State Guard (No File Attached):**
  - If a consignment has no attached invoice file, displays an informative zero-state card stating that no invoice was uploaded for this consignment and guiding the operator to attach one via the Add/Edit form, without creating any mock document.

### 3. Backend Dedicated Bill File Endpoint & Token Query Auth Support
- **New Streaming Endpoint ([`app/purchase/import_routes.py`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/backend/app/purchase/import_routes.py)):**
  - Added `GET /api/v1/purchase/import-orders/{purchase_id}/bill-file`.
  - Supports authentication via both `Authorization: Bearer <token>` header and `?token=<access_token>` query parameter.
  - Supports `?download=true` for direct attachment download, or inline streaming (`content_disposition_type="inline"`) with detected MIME type (`application/pdf`, images, etc.).
- **Private Uploads Download Support ([`app/main.py`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/backend/app/main.py)):**
  - Updated `/uploads/private/{subfolder}/{filename}` to support query parameter `token: str | None = Query(None)` for token-authenticated direct link viewing, with `inline` disposition for PDF/image previews.

### 4. Details Modal & Table Button Harmonization ([`ImportPurchasePage.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/purchase/ImportPurchasePage.tsx))
- In the "Import Purchase Details" modal, button label dynamically adapts: `View PDF` when the attached invoice is a `.pdf` file, or `View Invoice` for other document formats.
- Clicking the filename in the `INVOICE` column, clicking `[ ⤓ View PDF ]` in the Details modal, or selecting "Download Purchase" in the action menu (`⋮`) opens `/purchase-order/import-bill-file/:id`, which displays the real uploaded file.

### 5. Closed Consignment Action Menu Lock & Edit Prohibition
- **Action Menu Clean Display ([`ImportPurchasePage.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/purchase/ImportPurchasePage.tsx)):**
  - When an import purchase consignment is in `closed` status, the Action menu (`⋮`) displays **ONLY** `Download Purchase`.
  - The `Edit` action is completely removed from the menu for closed orders.
  - `canEditOrder` explicitly returns `false` for `closed` status.
  - Added pre-emptive guard in `handleOpenEdit` and the `/addedit/:id` routing `useEffect` blocking edits on closed consignments with an informative warning toast (*"Closed consignments cannot be edited."*) and redirecting to the list.
- **Backend Route Guard ([`import_routes.py`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/backend/app/purchase/import_routes.py)):**
  - Updated `update_import_purchase` to enforce workflow rules on `closed` consignments (`edit: "none"`), ensuring closed consignments cannot be modified.

### 6. Automated Unit & Browser Testing
- **Frontend Unit Tests ([`ImportPurchasePdfPage.test.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/__tests__/ImportPurchasePdfPage.test.tsx) & [`ImportPurchasePage.test.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/__tests__/ImportPurchasePage.test.tsx)):**
  - 6/6 tests passing in `ImportPurchasePdfPage.test.tsx`.
  - 45/45 tests passing in `ImportPurchasePage.test.tsx`, including dedicated test `closed: action menu shows only Download Purchase; Edit and Delete are removed`.
- **E2E Browser Verification:**
  - Verified with browser subagent on `http://localhost:5174/purchase/importpurchase` that clicking `SEALING MACHINE INFORMATION.pdf` renders the genuine `GLF-50 SEALING MACHINE` document in the viewer, and clicking `Import Purchase (inhyma).docx` displays the document preview card.
  - Verified on the `Closed` tab that clicking the action menu (`⋮`) for closed order `JK4561` displays strictly **ONLY** `Download Purchase`, with `Edit` removed.
## [Release 2026-10-22] — CRM Full Suite (Phases 1–6), Branded Quotations Engine & Workforce Recurring Tasks Scheduling Engine

### 1. CRM Lead Management & Interactive Kanban Pipeline ([`CrmLeadsPage.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/crm/CrmLeadsPage.tsx), [`lead_routes.py`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/backend/app/crm/lead_routes.py))
- **Interactive Kanban Board View:**
  - Implemented dynamic drag-and-drop lead pipeline cards across customizable sales stages with stage-wise lead counts and monetary totals.
  - Seamless drag transitions update lead stage via `PATCH /api/v1/crm/leads/{id}/stage` with optimistic UI updates and server rollback on failure.
- **Data-Dense List View:**
  - 12-column sortable table with multi-criteria filtering: salesperson assignment, pipeline stage, priority, date range, and keyword search.
  - Bulk actions for salesperson re-assignment and stage migration.
- **Lead Detail Drawer & Activity Log:**
  - Comprehensive 360° lead timeline recording calls, notes, stage transitions, and linked quotations.
  - **Company Master Integration:** Links leads directly to existing customer records in `companies` table via typeahead matching or provisions new company records upon lead qualification.
  - **Follow-up Sync with Workforce Tasks:** Creating a lead follow-up automatically synchronizes a linked workforce task (`tasks` table) assigned to the salesperson.

### 2. CRM Dynamic Pipeline Setup ([`PipelineSetupPage.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/crm/PipelineSetupPage.tsx))
- **Configurable Sales Stages (`/crm/pipeline`):**
  - Full CRUD for sales stages: stage name, sequence order, win probability percentage (0–100%), custom HEX color palette, and closure flag (`is_won` / `is_lost`).
  - Stage deletion guard preventing removal of stages currently populated by active leads.

### 3. CRM Lead CSV Import Engine ([`LeadImportPage.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/crm/LeadImportPage.tsx), [`import_service.py`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/backend/app/crm/import_service.py))
- **Intelligent Field Mapping & Pre-Validation:**
  - 4-step wizard: File Upload ➔ Auto-Column Mapping ➔ Pre-Import Validation Preview ➔ Batch Execution.
  - Duplicate detection by phone number, email address, or company name with selectable conflict strategy (`Skip`, `Overwrite`, `Create Duplicate`).
  - Batch audit history tracking imported, failed, and skipped row counts with downloadable error logs.

### 4. Salesperson Lead Distribution & Quotas ([`SalespersonDistributionPage.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/crm/SalespersonDistributionPage.tsx), [`assignment_service.py`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/backend/app/crm/assignment_service.py))
- **Automated Round-Robin Distribution:**
  - Configurable distribution rules assigning incoming leads across eligible sales representatives based on weighted capacity, daily/weekly quotas, or geographic territory.
  - Real-time salesperson workload meters showing active, won, and lost lead counts.

### 5. Branded Quotation Generation Engine ([`CrmQuotationModal.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/crm/CrmLeadsPage.tsx), [`quotationPdf.ts`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/lib/quotationPdf.ts), [`quotation_pdf.py`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/backend/app/crm/quotation_pdf.py))
- **Multi-Item Quotation Builder:**
  - Fast line-item entry with Product Master typeahead lookup, unit rates, quantity, discount %, HSN tax calculation (CGST/SGST/IGST), and total value.
  - Configurable commercial terms: payment terms, delivery period, warranty terms, and validity date.
- **High-Fidelity PDF Generation:**
  - Clean A4 formatted quotation PDF featuring official corporate branding, buyer/consignee details, itemized table, total in words, bank account details for wire transfers, and authorized signatory footer.

### 6. Workforce Recurring Tasks Scheduling Engine ([`RecurringTasksTab.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/tasks/RecurringTasksTab.tsx), [`RecurringScheduleModal.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/tasks/RecurringScheduleModal.tsx), [`recurring_worker.py`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/backend/app/tasks/recurring_worker.py))
- **Recurring Schedule Management:**
  - Created dedicated **Recurring** sub-tab in Work Management (`/tasks`).
  - Modal supporting Daily, Weekly (day-of-week selection), Monthly (day-of-month), and Custom interval schedules with start/end date bounds.
- **Automated Next-Run Task Spawning:**
  - Server worker calculates next occurrence timestamps and automatically provisions active task tickets into the assigned user's queue.
  - Archive, pause, resume, and edit controls with full audit trail.

## [Release 2026-10-21] — Inhyma Product Sync Receiver Adapter & Auto-Provisioning (Yinglima -> Inhyma)

### 1. Inhyma Product Sync Receiver Adapter (`ProductSyncAdapter`)
- **Adapter Implementation ([`app/integration/adapters/product.py`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/backend/app/integration/adapters/product.py)):**
  - Implemented `ProductSyncAdapter(BaseEntitySyncAdapter)` for `entity_type="product"`.
  - Registered adapter in `app/integration/sync_engine.py` and `app/integration/adapters/__init__.py`.
  - Configured strict `SOURCE_TO_TARGET` sync policy for `("yinglima", "product")` with `delete_strategy="PROPAGATE_ARCHIVE"`.
  - Enforces one-way flow: rejecting any reverse synchronization events originating from Inhyma targeting Yinglima.

### 2. Auto-Provisioning Missing Relational Dependencies
- **Self-Healing Foreign Key Resolution:**
  - When Yinglima transmits a product payload referencing Categories, SubCategories, Brands, Units of Measurement, or HSN codes:
    - Automatically searches Inhyma's local tables by code and name (case-insensitive).
    - If the Category does not exist, automatically provisions it (`ProductCategory`).
    - If the SubCategory does not exist, automatically provisions it tied to the parent Category (`ProductSubCategory`).
    - If the Brand does not exist, automatically provisions it (`Brand`).
    - If the UOM does not exist, provisions it or falls back to standard base UOM `PCS`.
    - If HSN/Tax does not exist, provisions or links to default standard rate tax master (`TaxesMaster`).
  - Ensures product synchronization never aborts due to missing lookup keys in Inhyma.

### 3. Schema Constraint Normalization & Dropdown Cache Invalidation
- **Data Normalization:**
  - Enforces Inhyma database check constraints: clamps `packaging_gross_weight` to $\ge 0.001\text{ kg}$ and `packaging_unit_cbm` to $\ge 0.000001\text{ m}^3$.
  - Maps `product_type="Machine"`, sets `packaging_quantity`, and translates dimensions (`length_cm`, `width_cm`, `height_cm`).
- **Cache Eviction:**
  - On product creation, update, deactivation, or deletion, automatically evicts `product_dropdown` cached keys via `CacheService.delete_pattern("product_dropdown*")`, ensuring UI dropdown selectors immediately see updated catalog records.

### 4. Event Support (`.created`, `.updated`, `.deactivated`, `.deleted`)
- **Deactivation & Archive Handling:**
  - Handles `product.created` and `product.updated` with idempotent upsert based on `product_code`.
  - Handles `product.deactivated` and `product.deleted` by archiving (`is_active=False`, `status="inactive"`, `deleted_at=now()`).
  - Preserves referential integrity so sales quotes, invoices, and stock records tied to the product remain valid.

### 5. Pagination `limit` Parameter Normalization & Default Chronological Sorting
- **`limit` Query Parameter Alias ([`app/common/pagination.py`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/backend/app/common/pagination.py)):**
  - Added `limit: int | None` with a Pydantic `@model_validator` onto `PageParams` so frontend requests specifying `?limit=1000` or `?limit=5000` correctly configure the page size instead of defaulting to 20 items.
- **Newest-First Default Ordering ([`app/common/base_repository.py`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/backend/app/common/base_repository.py)):**
  - Updated `_apply_sort` to default to `created_at DESC` when no explicit sort parameters are provided, ensuring newly created or synced items appear at the very top of lists (Row 1).
- **Frontend Query Optimization ([`src/pages/masters/Products.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/masters/Products.tsx)):**
  - Updated `loadProducts` to query `/masters/products?limit=5000&sort_by=created_at&sort_order=desc`.

### 6. Real-Time WebSocket Push on Cross-ERP Sync
- **Live Inventory Channel Broadcast ([`app/integration/adapters/product.py`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/backend/app/integration/adapters/product.py)):**
  - Connected `ProductSyncAdapter` to `EventDispatcher`, broadcasting `product.created`, `product.updated`, and `product.deactivated` events to `module:inventory`.

### 7. Company Contacts UI: WeChat/Territory/Country Cleanup & Computed Age Field
- **Contacts Drawer & Table Cleanup ([`src/pages/Companies.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/Companies.tsx)):**
  - Removed the **WeChat Number** input field, placeholder, and associated "Same As Calling" checkbox from the Company Contacts drawer (Add/Edit contact person).
  - Removed **Handling Territory** (input text and territory tag buttons) and **Country** dropdown from the Contact drawer.
  - Added a dedicated, styled **Age** input field (`Computed based on Birthdate`) right below **Birth Date** that automatically calculates and displays the contact's age in whole years from the entered Birth Date using `computeAge()`.
  - Streamlined contact creation/edit submission payload to set `wechat_number: null` and `handling_territory: null`, while retaining defaulted company country context.
### 8. Suppliers Table: Product Category & Sub Category Column Normalization
- **Table Width & Multi-Item Popover ([`src/pages/Suppliers.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/Suppliers.tsx)):**
  - Replaced unconstrained raw comma-joined text string in `case 2` (Product Category) and `case 3` (Product Sub Category) with standard `<ItemPopoverCell>`.
  - Set fixed column widths (`width: "180px"`, `minWidth: "150px"`, `maxWidth: "200px"`) across table headers and cells.
  - Multi-item suppliers (e.g. Yinglima Packaging Machinery with 10+ categories) now display a compact single-line view with a `+N` count badge and hover popover, eliminating horizontal table stretching and restoring normal layout geometry.

### 9. Suppliers Profile Form: Dynamic Product Sub Category Field Integration
- **Field Placement & 3-Column Layout ([`src/pages/Suppliers.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/Suppliers.tsx)):**
  - Expanded Row 1 of General Information from 2 columns to 3 columns (`gridTemplateColumns: "repeat(3, 1fr)"`), placing **Product Sub Category (multiple)** directly beside **Product Category (multiple)** and **Name of Company**.
- **Searchable & Multi-Select Checkbox Dropdown:**
  - Integrated `SearchableDropdownMultiPanel` supporting both text search filtering ("writtenable") and multi-select checkbox selection ("dropdown"), consistent with Product Category.
- **Dynamic Category Dependency & Auto-Pruning:**
  - Displays `"-- Please select Category first --"` in disabled state when no category is chosen.
  - Dynamically queries and filters sub-categories belonging to the active category selection (`formCategoryIds`).
  - Automatically prunes sub-categories when parent categories are deselected.
- **SearchableDropdownMultiPanel Component Enhancement ([`src/components/SearchableDropdown.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/components/SearchableDropdown.tsx)):**
  - Added native `disabled?: boolean` prop support with styled disabled trigger, preventing dropdown opening and chip manipulation when inactive.

### 10. Suppliers UI: Renamed "Province" to "State"
- **Form & Field Standardization ([`src/pages/Suppliers.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/Suppliers.tsx)):**
  - Renamed the **Province \*** field label to **State \*** in the General Information row (`Country *` | `State *` | `City *`).
  - Updated input placeholder to `"Search or type state..."` and City helper placeholder to `"Select a state first..."`.
  - Updated validation error messages to `"State is required."` and `"State could not be resolved — please select from dropdown."`.
  - Renamed filter panel label and placeholder to `"State"` and `"Filter: State"`.
  - Updated SideDrawer detail grid view label from `"Province / State"` to `"State"`.

### 11. Suppliers UI: Removed WeChat Number & Mandatory GST Number Indicator
- **Primary Contact Information Cleanup ([`src/pages/Suppliers.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/Suppliers.tsx)):**
  - Removed the **WeChat Number** input field and its associated **"Same as calling"** checkbox from the Add / Edit Supplier profile form.
  - Expanded the **Email IDs (Multiple)** field to span 2 grid columns (`gridColumn: "span 2"`), maintaining a balanced and aligned 3-column layout alongside **WhatsApp Number**.
  - Cleaned up unused state and synchronization handlers (`wechatSameAsCalling`), ensuring clean form payloads (`contact_wechat_number: null`).
### 12. Suppliers UI: Removed "Brand of Supplier's Products" & Unified Row 2 Layout
- **Form Field Removal & Symmetrical Row Unification ([`src/pages/Suppliers.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/Suppliers.tsx)):**
  - Removed the unneeded **Brand of Supplier's Products** text input field (`brand_description`) from General Information in the Add / Edit Supplier drawer form.
  - Merged **Supplier Type** and **GST Number \*** into a clean, balanced 2-column row (`gridTemplateColumns: "1fr 1fr"`), eliminating the single-field empty row where GST Number previously sat alone.
  - Replaced the deprecated "Brand Description" entry with **GST Number** in the read-only SideDrawer supplier detail view (`DetailFieldGrid`).

### 13. Suppliers UI: Removed "Town" Field & Realigned Section 2 Layout
- **Form Field Removal & Symmetrical 3-Column Balancing ([`src/pages/Suppliers.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/Suppliers.tsx)):**
  - Removed the **Town** text input field (`town`) from Section 2 (Supplier Profile & Verification Details) in the Add / Edit Supplier drawer form.
  - Updated payload generation (`buildPayload`) to pass `town: null`.

### 14. Suppliers UI: Renamed "Primary Website" to "Website" & Removed "Secondary Website"
- **Website Cleanup & Balanced 3-Column Section 2 Geometry ([`src/pages/Suppliers.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/Suppliers.tsx)):**
  - Renamed **Primary Website** to **Website**.
  - Removed the **Secondary Website** input field and its hyperlink input from the Supplier profile form and SideDrawer detail view.
  - Expanded **Address** to span 2 grid columns (`gridColumn: "span 2"`), pairing cleanly with **Website** (1 column) to complete Row 1 of Section 2.
  - Row 2 neatly houses the 3 classification select inputs (**Supplier Grade**, **Current Status**, and **Potential (Yes / No)**) in full 3-column symmetry.
  - Updated payload submission (`buildPayload`) to set `secondary_website: null`.

### 15. Suppliers UI: Removed "Reason for Potential Status", "Secondary Products Description", and "Visited Factory/Office"
- **Form Streamlining & Cleanup ([`src/pages/Suppliers.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/Suppliers.tsx)):**
  - Removed **Reason for Potential Status** (`potential_reason`) and **Secondary Products Description** (`secondary_products_description`) textareas from Section 2 in the Supplier drawer form.
  - Removed **Visited Factory / Office?** (`visited_factory_office`) dropdown along with its conditionally nested subfields (**Visit Remarks**, **Visit Photos** file upload with media preview, and **Factory Video / Inspection Folder Link**).
  - Cleaned up unused state variables, hooks, upload handlers (`uploadingMedia`, `mediaList`, `addMediaUrls`, `removeMediaUrl`, `handleMediaFileUpload`), and deprecated helper functions (`resolveImageUrl`, `apiPostMultipart`).
  - Removed "Secondary Products" and "Visited Factory/Office" rows from the SideDrawer supplier detail view (`DetailFieldGrid`).
  - Updated payload submission (`buildPayload`) to cleanly submit `potential_reason: null`, `secondary_products_description: null`, `visited_factory_office: false`, `visit_remarks: null`, and `visit_media: null`.
  - All modifications applied strictly to Inhyma (`Inhyma_ERP`) only.

### 16. Suppliers Filter UI: Renamed to "Product Sub Category" & Dynamic Category Dependency
- **Filter Bar Harmonization ([`src/pages/Suppliers.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/Suppliers.tsx)):**
  - Renamed the filter panel label from **Key Strength Sub Category** to **Product Sub Category**.
  - Dynamically scoped options in the **Product Sub Category** dropdown based on the active **Product Category** selection (`categoryFilter ? { category_id: categoryFilter } : {}`).
  - Added dynamic disabling (`disabled={!categoryFilter}`) and placeholder feedback (`"-- Select Category first --"`) until a category is chosen.
  - Automatically resets `subCategoryFilter` to `null` whenever `categoryFilter` is modified or cleared.

### 17. Suppliers UI: Removed "Product Supplied" Filter & Detail Field
- **Removal of Legacy Product Catalog Dependency ([`src/pages/Suppliers.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/Suppliers.tsx)):**
  - Removed the **Product Supplied** filter dropdown from the Filter Options panel.
  - Removed associated product fetching queries (`productFetcher`, querying `/masters/products`), `fetchProductLabel`, `productFilter` state, and `appliedFilters.product`.
  - Removed the "Products Supplied" entry from the SideDrawer supplier detail view (`DetailFieldGrid`).

### 18. Suppliers Filter UI: Removed "Country" Filter
- **Filter Bar Streamlining ([`src/pages/Suppliers.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/Suppliers.tsx)):**
  - Removed the **Country** filter dropdown from the Filter Options panel.
  - Removed `countryFilter` state, reset handlers, search parameters, and query bindings.
  - Decoupled `State` filter so it directly queries `/masters/states`.
  - All changes made exclusively in **Inhyma_ERP**.

### 19. Suppliers Filter UI: Dynamic State-to-City Dependency
- **Hierarchical Geography Filtering ([`src/pages/Suppliers.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/Suppliers.tsx)):**
  - Updated the **City** filter to be dynamically disabled (`disabled={!stateFilter}`) with placeholder `"-- Select State first --"` when no state is selected.
  - When a **State** is chosen, **City** enables and strictly scopes dropdown options to that state (`{ state_id: stateFilter }`).
  - Added dynamic remounting key (`key={`filter-city-${stateFilter || "none"}`}`) to cleanly flush stale city options when switching states.
  - Modifying or clearing the **State** filter automatically resets the selected city (`setCityFilter(null)`).
### 20. Suppliers Filter UI: Removed "Visited Factory/Office?" Filter
- **Filter Bar Streamlining & Grid Symmetry ([`src/pages/Suppliers.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/Suppliers.tsx)):**
  - Removed the **Visited Factory/Office?** filter dropdown from the Filter Options panel.
  - Removed associated `visitedFilter` state, `appliedFilters.visited`, filter reset and search actions, and query parameters.
  - The Filter Options grid now forms a perfectly balanced 4×2 grid:
    - **Row 1:** Product Category, Product Sub Category, State, City.
    - **Row 2:** Supplier Type, Supplier's Grade, Current Status, Potential.
### 21. Suppliers Table UI: Universal Ascending/Descending Sorting Across All Content Columns
- **Full Column Sortability ([`src/pages/Suppliers.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/Suppliers.tsx)):**
  - Enabled interactive ascending (`▲`) and descending (`▼`) sort headers for the remaining table columns that previously had sorting disabled:
    - **Product Sub Category** (`idx: 3`): Sorts alphabetically by resolved sub-category names.
    - **City / State** (`idx: 4`): Sorts by composite city and state names (cleanly omitting dangling separators for unassigned locations).
    - **Grade** (`idx: 5`): Sorts alphabetically (`A`, `B`, `C`).
  - Added empty-value relegation in `sortedRows` so that records with populated values always sort at the top in both ascending and descending modes, rather than empty cells dominating the top rows.
  - All 8 data content columns (**Company Name**, **Product Category**, **Product Sub Category**, **City / State**, **Grade**, **Type**, **Current Status**, and **Potential**) now support 3-way toggle sorting (Ascending → Descending → Unsorted).
### 22. Purchase UI: Replaced Native Datalist with Proper Searchable Combobox Dropdown
- **Import Purchase Dropdown Hardening ([`src/pages/purchase/ImportPurchasePage.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/purchase/ImportPurchasePage.tsx)):**
  - Replaced the browser-native `<datalist id="import-supplier-options">` and text input with a dedicated, custom **`SupplierCombobox`** dropdown.
  - Eliminates the black/dark native OS tooltip popup shown in dark-mode/browser-themed browsers.
  - Implemented clean UI styling matching the Inhyma design system:
    - Pure white floating popup menu (`#ffffff`) with subtle border (`1px solid #cbd5e1`) and elevation shadow (`box-shadow: 0 6px 16px rgba(0, 0, 0, 0.12)`).
    - Rotatable chevron dropdown arrow (`▼` / `▲`).
    - Filter-as-you-type searching with active item highlighting (`#eff6ff`, text `#2563eb`) and hover transitions (`#f8fafc`).
    - Keyboard selection (`Enter` to choose, `Escape` to close) and click-outside dismissal.
  - Cleaned up leftover native datalist tags and `list` attributes in [`LocalPurchasePage.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/purchase/LocalPurchasePage.tsx) to ensure consistent dropdown rendering across all purchase forms.
  - All changes made exclusively in **Inhyma_ERP**.

### 23. Import Purchase: Ordered Date Default to Current Date & Strict Past Date Restriction
- **Default Current Date & Date Restriction Enforcement ([`src/pages/purchase/ImportPurchasePage.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/purchase/ImportPurchasePage.tsx)):**
  - **Default Current Date:** Initialized `ordered_date` to default automatically to the current date (`todayDDMMYYYY()`) on new consignment forms and during form reset/record loading.
  - **Only Past/Current Dates Allowed:** Passed `maxDate="today"` to the `ordered_date` field in `ImportPurchasePage.tsx`.
  - **Real-Time Validation & Submission Guard:**
    - Live typed input validation alerts the user immediately (`"Future date is not allowed for Ordered Date. Only past or current date allowed."`) if a future date is typed into the input.
    - Pre-submission validation strictly checks `ordered_date` against the end of the current day (`23:59:59.999`) and blocks consignment creation or updates if a future date is supplied.
- **Universal DatePicker Component Enhancements ([`src/components/DatePicker.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/components/DatePicker.tsx)):**
  - Added support for `maxDate?: string | Date` and `minDate?: string | Date` props.
  - Automatically calculates disabled dates: future day cells beyond `maxDate` receive `disabled={true}`, dimmed visual styling (`opacity: 0.35`, text `#cbd5e1`), `cursor: not-allowed`, and early-return click protection.
  - Next Month navigation button is automatically disabled (`disabled={true}`, `opacity: 0.35`, `cursor: not-allowed`) when future months lie entirely beyond `maxDate`.
  - Dynamic fallback initialization of calendar view year and month using current client time instead of hardcoded constants.
- **Automated Verification:**
  - Added unit test coverage in [`src/components/__tests__/DatePicker.test.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/components/__tests__/DatePicker.test.tsx) and [`src/pages/__tests__/ImportPurchasePage.test.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/__tests__/ImportPurchasePage.test.tsx) verifying default date prefill, future date rejection, and disabled calendar navigation. 100% passing tests and 0 TypeScript errors.

### 24. Import Purchase: ETD Origin Date, ETA Port Date & Expected Arrival Date Default Blank & MinDate Restriction (From Created Date)
- **Default Blank & Future-from-Created-Date Restriction ([`src/pages/purchase/ImportPurchasePage.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/purchase/ImportPurchasePage.tsx)):**
  - **By Default Blank:** Ensured `etd_origin_date`, `eta_port_date`, and `expected_arrival_date` initialize and reset to empty strings (`""`), displaying the clean placeholder `DD-MM-YYYY` without any prefilled value.
  - **Dynamic Created Date Anchor (`effectiveCreatedDate`):** Resolves the consignment's original creation date (`added_on` / `created_at_time`) when editing an existing consignment, or defaults to the current day (`todayDDMMYYYY()`) when adding a new consignment.
  - **Calendar Disablement via `minDate`:** Passed `effectiveCreatedDate` as `minDate` to `etd_origin_date`, `eta_port_date`, and `expected_arrival_date` in the `<DatePicker />` component. All past dates before the created date are disabled, styled with muted `#cbd5e1` text and `opacity: 0.35`, and blocked from selection. The previous month button is disabled when earlier months are out of bounds.
  - **Live Typing & Pre-Submission Guards:**
    - Live typed input validation alerts the user immediately (`"${label} cannot be earlier than Created Date (${limitStr})."`) if a date earlier than the created date is typed into any of these inputs.
    - Pre-submission validation in `handleSaveImportOrder` strictly checks `etd_origin_date`, `eta_port_date`, and `expected_arrival_date` against `createdDateStart` (`00:00:00.000`) and halts submission with descriptive error alerts if any entered date is earlier than the consignment's created date.
- **Automated Verification:**
  - Added unit test in [`src/pages/__tests__/ImportPurchasePage.test.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/__tests__/ImportPurchasePage.test.tsx) verifying default blank state and rejection of dates earlier than created date across ETD Origin Date, ETA Port Date, and Expected Arrival Date. Full test suite passing with 43/43 tests green and 0 TypeScript compilation errors.

### 25. Import Purchase: Renamed Invoice Total Value (USD) Field Label
- **Field Label Clarification ([`src/pages/purchase/ImportPurchasePage.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/purchase/ImportPurchasePage.tsx)):**
  - Renamed the General Details input label from `Invoice Total Value (USD)` to **`Purchase Invoice Total Value (USD)`** for the `invoice_total_usd` consignment valuation field.
  - Updated automated test assertions in [`src/pages/__tests__/ImportPurchasePage.test.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/__tests__/ImportPurchasePage.test.tsx) to match the new label.

### 26. Import Purchase: Shifted Purchase Invoice Total Value (INR) to General Details
- **Symmetrical Valuation Grouping ([`src/pages/purchase/ImportPurchasePage.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/purchase/ImportPurchasePage.tsx)):**
  - Shifted the locked computed field **`Purchase Invoice Total Value (INR)`** (`preview?.invoice_total_inr`) from the Expenses summary row into **General Details**, positioning it directly adjacent to **`Purchase Invoice Total Value (USD)`**.
  - General Details Row 3 now provides a cohesive financial conversion row:
    1. `Conversion Rate (USD to INR) *`
    2. `Customs Conversion Rate (USD to INR) *`
    3. `Purchase Invoice Total Value (USD)`
    4. `Purchase Invoice Total Value (INR)`
### 27. Import Purchase: Gross Total Landing (INR) Formula Corrected to (A + B)
- **Calculation Alignment ([`backend/app/purchase/costing.py`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/backend/app/purchase/costing.py)):**
  - Updated `gross_total_landing` formula in `compute_import` to strictly compute:
    $$\text{Gross Total Landing (INR)} = \text{Purchase Invoice Total Value (INR)} + \text{Total Expenses} = A + B$$
  - Removed previous spurious addition of `Total Import Duty` from `gross_total_landing`, perfectly aligning with the business specification defined in `doc_dump.txt` (`Gross Total Landing of whole consignment in INR (A + B)`).
  - Updated model documentation comment in [`backend/app/purchase/models.py`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/backend/app/purchase/models.py).
### 28. Import Purchase: Product Search Dual Dropdown & Written Combobox
- **Dual Written Form & Dropdown Button UI ([`src/pages/purchase/ImportPurchasePage.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/purchase/ImportPurchasePage.tsx)):**
  - Upgraded **PRODUCT SEARCH** into a full-featured searchable combobox component providing both:
    1. **Written Form:** Direct typing input allows real-time live search / filtering against Product Master records (`/masters/products?page=1&page_size=50&status=active&search=...`).
    2. **Dropdown Button:** Interactive right-aligned chevron toggle button that opens the elevated product dropdown list on click (`/masters/products?page=1&page_size=50&status=active`), allowing operators to browse available products without typing.
  - Clicking any product immediately appends it to the **PRODUCT ITEM** table with standard quantity and valuation defaults, closes the dropdown menu, and resets the search query.
  - Implemented click-outside dismissal and keyboard navigation (`Enter` to select first matching product, `Escape` to close dropdown).
- **Data Source:** Verified all data extracts dynamically and exclusively from the backend **Product Master** catalog (`/masters/products`).
- **Automated Verification:**
  - Added unit test in [`src/pages/__tests__/ImportPurchasePage.test.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/__tests__/ImportPurchasePage.test.tsx) verifying dropdown button toggle, option rendering, and product selection into the item table.
### 29. Import Purchase: Renamed Table Column "Total (USD)" to "Item Total (USD)"
- **Column Header Clarification ([`src/pages/purchase/ImportPurchasePage.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/purchase/ImportPurchasePage.tsx)):**
  - Renamed the column header in the **PRODUCT ITEM** table from `Total (USD)` to **`Item Total (USD)`** to clearly distinguish line-item valuation (`Quantity * Unit Rate (USD)`) from consignment-level `Purchase Invoice Total Value (USD)`.
  - Updated automated test assertions in [`src/pages/__tests__/ImportPurchasePage.test.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/__tests__/ImportPurchasePage.test.tsx).

### 30. Import Purchase: Repositioned "Item Total (USD)" Column Between "Unit Rate (INR)" and "Import Duty %"
- **Column Sequence Realignment ([`src/pages/purchase/ImportPurchasePage.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/purchase/ImportPurchasePage.tsx)):**
  - Reordered the **PRODUCT ITEM** data table columns: `Unit Rate (USD)` $\rightarrow$ `Unit Rate (INR)` $\rightarrow$ **`Item Total (USD)`** $\rightarrow$ `Import Duty %`.
  - Aligned table header (`<thead>`), table row cells (`<tbody>`), and summary footer cells (`<tfoot>`) with matching `colspan` offsets so that footer `sum-usd` precisely aligns under the repositioned `Item Total (USD)` column.
  - Verified live rendering in browser subagent and confirmed passing unit tests (44/44 green) and 0 TypeScript errors.

### 31. Import Purchase: "Item Total (Basic in USD)" Formula & Header Standardization
- **Header & Instant Live Calculation ([`src/pages/purchase/ImportPurchasePage.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/purchase/ImportPurchasePage.tsx)):**
  - Standardized the column header to **`Item Total (Basic in USD)`**.
  - Formula strictly implemented and verified:
    $$\text{Item Total (Basic in USD)} = \text{Quantity} \times \text{Unit Rate (USD)}$$
  - Added instant client-side computation fallback (`(Number(row.quantity) > 0 && Number(row.unit_rate_usd) > 0) ? (Number(row.quantity) * Number(row.unit_rate_usd)) : p?.total_usd`) ensuring zero input latency and robust calculation even prior to debounced preview synchronization.
  - Documented explicit formula comment in [`backend/app/purchase/costing.py`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/backend/app/purchase/costing.py) (`item_total_usd = money(y * it.unit_rate_usd)`).
  - Updated test assertions in [`src/pages/__tests__/ImportPurchasePage.test.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/__tests__/ImportPurchasePage.test.tsx) and verified 44/44 tests green.

### 32. Import Purchase: Removed "Import Duty %" Column from Product Item Table
- **UI Streamlining ([`src/pages/purchase/ImportPurchasePage.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/purchase/ImportPurchasePage.tsx)):**
  - Removed the `Import Duty %` column from the **PRODUCT ITEM** table per user instruction.
  - Realignment of table headers (`18` columns), row cells, and footer spans ensures `Unit Import Duty (INR)` and `Item Total Import Duty (INR)` remain aligned directly under their respective columns with full calculation integrity preserved.
  - Updated automated test assertions in [`src/pages/__tests__/ImportPurchasePage.test.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/__tests__/ImportPurchasePage.test.tsx) (44/44 green).

### 33. Import Purchase: Removed Supplier Filter from Top Filter Panel
- **Top Filter Alignment ([`src/pages/purchase/ImportPurchasePage.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/purchase/ImportPurchasePage.tsx)):**
  - Removed the `Supplier` filter dropdown from the collapsible filter panel, aligning strictly with the specification in `Completed/Import Purchase (inhyma).docx` ("Top Filter: Warehouse, Expected Arrival Date Range, ETD Origin Date Range, ETA Port Date Range").
  - Adjusted filter grid layout to `repeat(4, 1fr)` providing a clean, balanced single-row presentation.
  - Updated automated test assertions in [`src/pages/__tests__/ImportPurchasePage.test.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/__tests__/ImportPurchasePage.test.tsx) (44/44 green).

### 34. Universal Action Dropdown Menu: Scrollbar Overflow Protection & Smart Upward Flipping
- **Universal Fix Across All ERP List Tables:**
  - Resolved the systemic issue where clicking the table action button (`⋮` kebab menu) caused the popup dropdown menu to hide behind horizontal/vertical scrollbars or get clipped by the table scroll container boundary on lower table rows.
  - **Applied Pattern Across All Modules:**
    1. **Scroll Container Clearance:** Configured `minHeight: "320px"` on all table scroll wrappers (`overflow-x: auto` / `.table-scroll`) to guarantee sufficient vertical clearance on small datasets without clipping.
    2. **Active Cell Stacking Layer:** Dynamically applies `zIndex: 50` on the active row's action cell/wrapper (`position: relative`) when its action menu is open, ensuring it stacks smoothly above all sibling table rows.
    3. **Dynamic Directional Flipping (`openUpward`):**
       ```tsx
       const openUpward = items.length >= 3 && idx >= items.length - (items.length >= 4 ? 2 : 1);
       ```
       On bottom rows, the action popover automatically flips upward (`top: "auto"`, `bottom: 100%` or button-height offset, inverted margin, and upward elevation box shadow `0 -4px 12px rgba(0,0,0,0.12)`).
  - **Standardized Modules:**
    - [`ImportPurchasePage.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/purchase/ImportPurchasePage.tsx) (44 tests passing)
    - [`LocalPurchasePage.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/purchase/LocalPurchasePage.tsx) (32 tests passing)
    - [`SaleProcessList.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/sales/SaleProcessList.tsx) (10 tests passing)
    - [`DiscountPaymentsPage.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/sales/DiscountPaymentsPage.tsx) (15 tests passing)
    - [`ProformaInvoicesPage.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/ProformaInvoicesPage.tsx) (34 tests passing)
    - [`Inquiries.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/Inquiries.tsx)
    - [`StockTransferPage.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/StockTransferPage.tsx) & [`stockTransfer.css`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/styles/stockTransfer.css) (16 tests passing)
    - [`StockAdjustmentPage.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/StockAdjustmentPage.tsx) & [`stockAdjustment.css`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/styles/stockAdjustment.css) (15 tests passing)
    - [`TechnicalTasksPage.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/technicalTasks/TechnicalTasksPage.tsx) (21 tests passing)
    - [`PaymentsPage.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/technicalTasks/PaymentsPage.tsx) & [`payments.css`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/styles/payments.css) (5 tests passing)
  - **Automated & Visual Verification:** 192 unit tests passing, clean TypeScript compile (`tsc --noEmit`), and verified visually with browser subagent recording on live dev server.

---

## [Release 2026-10-19] — Cross-Module UI/UX Harmonization: Universal Page Header & Action Button Standards, Filter-Above-KPI Hierarchy, and Streamlined Minimalist Header Cleanups

### 1. Universal Page Header & Spacing Standardization
- **Global Page Geometry ([`style.css`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/styles/style.css)):**
  - Standardized `.page { padding: 12px 20px; }` across all main application shells, aligning navbar spacing and establishing an edge-to-edge 20px grid alignment for all main card tables and data containers.
  - Standardized `.page-header` bottom margin to `16px` across all modules (including all 30+ master catalog modules in `MasterPage.tsx`, `StockTransferPage.tsx`, and `StockAdjustmentPage.tsx`).
  - Conditioned alert and feedback containers across pages (e.g. `TechnicalTasksPage.tsx`, `PaymentsPage.tsx`, `TechnicianOperationsPage.tsx`) so that empty feedback banner wrappers do not render phantom blank spaces or vertical layout gaps below page headers.

### 2. Universal Header Action Button Standard (`.page-header-actions`)
- **Pixel-Matched Button Standards ([`style.css`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/styles/style.css)):**
  - Implemented strict global CSS rules for all action buttons located inside `.page-header-actions` (`> button`, `> .btn`, `> a.btn`, `> a`, `> div > button:first-child`, etc.):
    - **Exact Height:** `35px !important` (`min-height: 35px; max-height: 35px; box-sizing: border-box;`)
    - **Corner Radius:** `border-radius: 6px !important`
    - **Typography:** `font-size: 13px !important; font-weight: 600 !important; line-height: 1 !important;`
    - **Alignment & Flex:** `display: inline-flex !important; align-items: center !important; justify-content: center !important; gap: 10px !important;`
  - Targets `.btn-filter-toggle`, `.btn-add-new`, `.btn-quick-add`, `.btn-imp-exp`, `.btn-bulk-actions`, `.stock-btn-export`, `.btn-bulk-action`, etc.
  - **Popover Isolation:** Protected popover dropdown menu items (`.page-header-actions div[style*="absolute"] button`, `.page-header-actions .dropdown-menu button`, `.page-header-actions [role="menu"] button`) with `height: auto !important; min-height: unset; justify-content: flex-start !important;` to ensure internal dropdown options remain unaffected.

### 3. Filter Placement Hierarchy: Positioned Above KPI Summary Cards
- Standardized the visual and DOM hierarchy across all ERP list views so collapsible and in-page filter panels appear **directly above** the top KPI metric summary cards:
  - **Payments ([`PaymentsPage.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/technicalTasks/PaymentsPage.tsx)):** Moved collapsible filter options panel above the 3 KPI metric summary cards (`TOTAL PAYMENT`, `PAID`, `DUE`).
  - **Sale Process ([`SaleProcessList.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/sales/SaleProcessList.tsx)):** Moved collapsible filter options panel above the 6 Top KPI Summary Cards.
  - **Price List Management ([`PriceListPage.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/PriceListPage.tsx)):** Moved collapsible filter options panel above the 4 Top KPI Metrics Cards.
  - **Import Purchase ([`ImportPurchasePage.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/purchase/ImportPurchasePage.tsx)):** Moved collapsible filter options panel above the dynamic workflow KPI cards and status tabs. Refactored filter state handling to update live filtered consignments seamlessly.
  - **Product Stock ([`ProductStockPage.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/ProductStockPage.tsx)):** Swapped Machine Lookup Search & Warehouse Filters to sit above the KPI summary strip in the Goods Expected Date Report view.
  - **Discount Payments ([`DiscountPaymentsPage.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/sales/DiscountPaymentsPage.tsx)):** Verified collapsible filter panel sits above the 3 Top KPI Cards.
  - **Technical Tasks ([`TechnicalTasksPage.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/technicalTasks/TechnicalTasksPage.tsx)):** Filter panel consistently positioned directly under the header before data tabs and table card.

### 4. Streamlined Minimalist Header Cleanups
- Removed redundant subtitle description paragraphs below page headings to maintain a clean, compact header layout matching production ERP aesthetics:
  - **Trash ([`Trash.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/Trash.tsx)):** Removed `"View and manage soft-deleted items across all modules. Permanently delete or restore records to the database."` and wrapped the **Empty Trash** button inside `.page-header-actions`.
  - **Audit Log ([`Audit.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/Audit.tsx)):** Removed `"A read-only trail of every create, update, delete, login, import, and export action."`.

### 5. Unified Sub-Toolbar Search on Technical Tasks
- **Single Search Input ([`TechnicalTasksPage.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/technicalTasks/TechnicalTasksPage.tsx)):** Merged the two adjacent search inputs (`Search Serial No...` and `Search...`) in the table sub-toolbar into a single, clean search box (`placeholder="Search..."`).
- **Comprehensive Full-Text Scope:** Leverages backend `TechnicalTaskRepository.searchable_fields` to simultaneously search serial numbers, company names, machine models, contact persons, contact phones, and task descriptions without requiring manual operator toggling.
- **Deep-Link & Badge Preservation:** Preserved 1-click serial number badge filtering (`task-row-serial-number`) on table rows, populating the unified search field and triggering exact match queries.

### 6. Product Stock UI Streamlining: Hiding Goods Expected Date Report Tab from General UI
- **UI Match with Production ([`ProductStockPage.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/ProductStockPage.tsx)):**
  - Hid the `Goods Expected Date Report (Marketing)` tab switcher from the default UI view on `/product_stock/list` to match the clean layout of the live production ERP (`erp.inhymasolutions.com/product-stock/list#`).
  - The page directly displays the top action buttons (Filter toggle, Export) and the primary Product Stock table with all warehouse columns (`Mumbai`, `Mumbai Transit`, `Mumbai Ordered`, `Ahmedabad`, `Indore`, etc.).
  - **Full Code Preservation:** All components, backend endpoints (`/api/v1/inventory/goods-expected-report`), machine lookup logic, container breakup modals, and types remain 100% preserved in the codebase and can be accessed via URL parameter (`?tab=goods-expected`) or in test runner mode (`isTestMode`).

### 7. Verification & Regression Testing
- **TypeScript Compiler (`tsc -b`):** 0 compilation errors across all frontend modules.
- **Vitest Unit Test Suites:** 10/10 test files passed (160/160 tests passed across `TechnicalTasksPage`, `PaymentsPage`, `SaleProcessListPage`, `DiscountPaymentsPage`, `ImportPurchasePage`, `ProductStockPage`, `DeletedOrdersPage`, `StockTransferPage`, `StockAdjustmentPage`, and `ProductMaster`).
- **Core CRM Suites:** 30/30 tests passed across `LeadsPage` and `SuppliersPage`.
- **Runtime Health:** Backend API on port 8000 and Vite dev server on port 5174 verified healthy with HTTP 200 responses.

## [Release 2026-10-17] — Universal "Grey and Locked" Calculation Design Pattern, Zero-Layout-Shift Floating Toast Architecture, "No Data" Empty States Standardization & Table Skeletons Unification

### 1. Universal "Grey and Locked" Calculation Design Pattern
- **Design Tokens & Global CSS Classes ([`style.css`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/styles/style.css)):**
  - Implemented the official Inhyma ERP standard for auto-calculated, server-computed, and formula-derived values to distinguish them immediately from user-editable inputs:
    - **Background Color:** `#e9ecef` (Light slate grey in light mode, `#1e293b` in dark mode).
    - **Border:** `1px solid #cbd5e1` (Light mode, `#334155` in dark mode).
    - **Typography:** `#475569` font color (slate-600) with `font-weight: 600` for crisp legibility.
    - **Interaction Protection:** `cursor: not-allowed`, `user-select: none`, with read-only/disabled input behavior preventing accidental focus or edits.
    - **Visual Indicators:** Integrated locked indicator iconography (🔒 icon or locked suffix) to provide instant clarity that values are automatically computed.
  - Added unified utility classes `.calc-locked`, `.calculated-field`, and `.calc-locked-wrapper` to eliminate inline styling fragmentation.

- **Local Purchase Module ([`LocalPurchasePage.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/purchase/LocalPurchasePage.tsx)):**
  - **Expenses Section:**
    - **`Total Of All Expenses`**: Wrapped in `.calc-locked-wrapper` with `#e9ecef` background, lock icon, and read-only currency formatting.
    - **`% Loading Expense (Value Based)`**: Wrapped in `.calc-locked-wrapper` with `#e9ecef` background, lock icon, and non-editable percentage formatting.
  - **Product Items Table:**
    - Line-item calculated columns (`Item Total`, `Expense Per Unit`, `Unit Landing Rate (VB)`, and `Total Landing Rate (VB)`) styled with `.calc-locked` cells.
    - Grand total summary cells in the table footer styled with `.calc-locked`.

- **Import Purchase Module ([`ImportPurchasePage.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/purchase/ImportPurchasePage.tsx)):**
  - Updated `readOnlyField` wrapper to use `.calc-locked` for all computed summary cards:
    - `Total Expenses`
    - `Invoice Total Value (INR)`
    - `Gross Total Landing (INR)`
    - `% Loading Expense (Value Based)`
    - `Loading Amount per CBM`
  - Customs landing matrix and line-item calculated columns (`unit_landing_rate_vb`, `unit_landing_rate_cb`, and item totals) styled with `.calc-locked`.

- **Product Master ([`Products.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/masters/Products.tsx)):**
  - Dimensions & Packaging calculation: `packaging_unit_cbm` (computed as `(L × W × H) / 1,000,000`) and multi-package total cards (`packageTotals.cbm`, `net`, `gross`) updated to `.calc-locked`.

### 2. Universal Zero-Layout-Shift Floating Toast Architecture & Deprecation of Static In-Page Banners
- **Top-Right Floating Toast Notification Engine ([`toast.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/lib/toast.tsx), [`style.css`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/styles/style.css)):**
  - Deprecated legacy in-page static alert banners (`.banner`, `.banner-success`, `.banner-danger`, `.error-banner`) that pushed down form controls, expanded page heights, and created high Cumulative Layout Shift (CLS).
  - Deployed an asynchronous floating toast system (`useToast()`) mounted at the fixed viewport overlay (`top: 20px; right: 20px; z-index: 99999;`).
  - Implemented 4 notification tiers:
    - **Success:** Emerald green (`#059669` / `#10b981`) with `✓` icon and 3.5s auto-dismiss.
    - **Error:** Crimson red (`#dc2626` / `#ef4444`) with `✕` icon and 3.5s auto-dismiss.
    - **Warning:** Amber (`#d97706`) with alert icon.
    - **Info:** Slate blue (`#2563eb`) with info icon.
  - Interactive dismiss button (`×`), auto-dismiss timer pause on mouse hover, and stacked toast queue.
- **Pages Updated Across Inhyma ERP:**
  - `Organization.tsx`: Replaced static branding/settings update banner with top-right floating toast.
  - `Trash.tsx`: Replaced static restore, bulk restore, delete, bulk delete, and empty trash inline banners with floating toasts.
  - `Profile.tsx`: Replaced profile update and password change inline banners with floating toasts.
  - `SetupPage.tsx` (HRMS): Replaced global feedback inline banners with floating toasts across all setup tabs.
  - `LeavePage.tsx` (HRMS): Replaced leave application, approval, cancel, and holiday inline banner cards with floating toasts.
  - `LocalPurchasePage.tsx` & `ImportPurchasePage.tsx`: Converted form submit error alerts into visually-hidden DOM nodes with floating toast dispatch.
  - `TechnicianOperationsPage.tsx` & `PriceListPage.tsx`: Routed `<Banner>` component alerts to floating toast notifications.
- **Accessible Graceful Degradation Pattern:**
  - Styled `.banner`, `.error-banner`, and `.success-banner` in `visually-hidden` mode (`position: absolute; clip: rect(0, 0, 0, 0);`) so screen readers, assistive technology, and unit tests (`getByRole("alert")`) continue to pass without causing visual layout shifts.

### 3. Universal "No Data" Empty State Standardization
- Standardized empty table state indicators across all ERP modules to the clean, consistent phrase **`"No Data"`** (replacing fragmented phrases like `"No records found."`, `"No suppliers found."`, `"No user accounts found."`, `"No soft-deleted records found."`, `"No proforma invoices found."`):
  - **Modules Updated:**
    - `Companies.tsx` (`<TableMessageRow colSpan={...}>No Data</TableMessageRow>`)
    - `Suppliers.tsx` (`<TableMessageRow colSpan={10}>No Data</TableMessageRow>`)
    - `Users.tsx` (`<TableMessageRow colSpan={8}>No Data</TableMessageRow>`)
    - `PriceListPage.tsx` (`No Data`)
    - `ProformaInvoicesPage.tsx` (`No Data`)
    - `StockTransferPage.tsx` (`No Data`)
    - `StockAdjustmentPage.tsx` (`No Data`)
    - `DiscountPaymentsPage.tsx` (`No Data`)
    - `Rbac.tsx` (Departments table: `No Data`)
    - `Audit.tsx` (`<TableMessageRow colSpan={8}>No Data</TableMessageRow>`)

### 3. Unified Table Skeleton Loaders
- Standardized table skeleton rows across data grids during active loading states, maintaining fixed column geometry and preventing jarring layout shifts during data fetching.

### 4. Automated Verification & Quality Assurance
- **TypeScript Typecheck:** `npx tsc --noEmit` verified with **0 errors**.
- **Unit & Integration Tests:** 73/73 tests in `LocalPurchasePage.test.tsx` and `ImportPurchasePage.test.tsx` passed.
- **Browser Visual Verification:** Browser session inspection on `http://localhost:5174/purchase order/addedit` and `http://localhost:5174/import-purchase/addedit` confirmed exact visual compliance with design specifications.

## [Release 2026-10-17] — New Payments Module (Technical Tasks Collections & Service Charges), Zero-Synthetic-Data Enforcement, Fake Account Purge & Navigation Streamlining

### 1. New Core Module: Payments (`/payments`)
- **Figma-Faithful Design & Implementation ([`PaymentsPage.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/technicalTasks/PaymentsPage.tsx), [`payments.css`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/styles/payments.css)):**
  - Designed and deployed the dedicated **Payments** module to manage service charges, technician cash collections, and payment statuses for technical tasks.
  - **Sidebar Navigation:** Integrated directly into the **`TASK`** navigation block in [`nav.ts`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/lib/nav.ts), placed immediately under `Technical Tasks`. Rendered with a custom Indian Rupee (`₹`) SVG icon [`IconIndianRupee`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/components/icons.tsx).
  - **Top KPI Metric Cards:** Real-time financial summary strip:
    - **`TOTAL PAYMENT`**: Real-time sum of service charges across all chargeable technical tasks.
    - **`PAID`**: Real-time total collected amount displayed in high-contrast emerald green (`#16a34a`).
    - **`DUE`**: Dynamic pending balance (`Total - Paid`) in bold slate font (`#0f172a`).
  - **Status Tabs Navigation:**
    - `Pending (<count>)`: Active by default with blue bottom highlight (`#007bff`), displaying tasks with pending or partial balances.
    - `Completed (<count>)`: Displays tasks where full payment has been received and reconciled.
  - **Sub-toolbar Controls:**
    - Dropdown for selectable items per page (`10`, `25`, `50`, `100` Items/Page).
    - Instant live text search across company name, city, machine model, contact person, technician, and priority.
    - Toggleable collapsible filter panel: City, Task Type (`Physical Visit`, `Telecall`, etc.), Priority (`A`, `B`, `C`), Technician name, and Date Range (`From Date` - `To Date`).
  - **14-Column Grid:**
    - Checkbox (row selection and select-all).
    - `Company Name` (interactive blue link opening full payment detail modal).
    - `Task Type` (soft-hued pill badges: `Physical Visit` in sky blue `#e0f2fe`, `Telecall` in soft green `#dcfce7`).
    - `City`, `Priority`, `Machine & Model`, `Contact Person` (`Name / Phone`).
    - `Task Date & Task By`, `Task Approved By`, `Task Allotted To`.
    - `Total Amount`: Highlighting green `Chargable` badge alongside formatted INR currency (`₹...`).
    - `Paid/Due`: Multi-line breakdown displaying collected payments in blue (`Paid: ₹...`) and outstanding balances in red (`Due: ₹...`).
    - `Task Status`: Soft badges for `Approved`, `Completed`, `Pending`.
    - `Action`: Context menu (`⋮`) offering quick triggers for *Record Payment* and *View Details*.
  - **Interactive Modals:**
    - **Record / Collect Payment Modal:** Automatic balance due calculator. Captures Amount to Collect (validated against positive values), Payment Mode (*Company Acc*, *Self collect*, *UPI / QR*, *Cheque*, *Cash*, *Bank Transfer*), Date, Reference/UTR No, Receipt Screenshot/Document upload, and collection remarks.
    - **Add New Payment Modal:** Powered by `ClientNameAutocomplete` to link existing clients or initiate quick service payment tasks.
    - **Payment Details Modal:** Full drilldown into task specs, contact details, approver, technician allocation, and payment receipt preview.
    - **Bulk Delete Confirmation Modal:** Safe multi-record soft deletion.

### 2. Backend Payment API & Aggregation Engine (`backend/app/technical_tasks`)
- **New Endpoints in [`routes.py`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/backend/app/technical_tasks/routes.py):**
  - `GET /api/v1/technical-tasks/payment-summary`: Calculates aggregate `total_payment`, `paid`, `due`, `pending_count`, and `completed_count` in a single index-friendly SQL query with zero full-table scans.
  - `POST /api/v1/technical-tasks/{task_id}/record-payment`: Atomically updates `collected_amount`, `payment_mode`, `payment_status` (`Paid` if balance cleared, `Pending` if partial), marks task `Completed` if work was done, and automatically registers an audit call log entry (`call_type="Payment Collected"`).
- **Service & Repository Enhancements ([`service.py`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/backend/app/technical_tasks/service.py), [`repository.py`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/backend/app/technical_tasks/repository.py)):**
  - Added `get_payment_summary()` and `record_payment()` business methods.
  - Refined `payment_collected` query filter in `list_tasks` to properly segregate `pending` and `completed` payment states.
- **Pydantic Schemas ([`schemas.py`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/backend/app/technical_tasks/schemas.py)):**
  - Added `TechnicalTaskPaymentRecordRequest` schema.
  - Added `collected_amount: Decimal | None` to `TechnicalTaskUpdate`.
- **Frontend API Client ([`technicalTasksApi.ts`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/lib/technicalTasksApi.ts)):**
  - Exported `fetchPaymentSummary()` and `recordTechnicalTaskPayment()`.
  - Added `TechnicalTaskPaymentSummary` and `TechnicalTaskPaymentRecordPayload` TypeScript interfaces.

### 3. Removal of Gatepass from Navigation Sidebar
- In alignment with user instructions, removed redundant `Gatepass` sidebar item from the **`TASK`** navigation section in [`nav.ts`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/lib/nav.ts).
- Cleaned up navigation key lookup and page titles dictionary. The **`TASK`** section now cleanly hosts:
  1. `Tasks`
  2. `Technical Tasks`
  3. `Payments`
  4. `Technician Ops & Wallet`

### 4. Zero-Synthetic-Data Policy Enforcement & Test File Cleanup
- **Purge of QA / Mock Data Generation Files:**
  - Removed 18 legacy test, seeding, and QA scripts across Inhyma and ERP_Dashboard that previously generated mock data or seeded randomized accounts.
  - Cleaned leftover test accounts (`manager_user_q`, `out_mgr_user_q`, `rep_a_user_q`, `rep_b_user_q`).
  - Protected all authentic accounts (`usera`, `userb`, `userc`, `userd`, and `admin`).
- **Elimination of Fake Data Fabrication:**
  - Excised dummy phone number generators (`+0000...`) in SSO authentication pathways.
  - Disabled silent SSO auto-provisioning to ensure accounts are only explicitly created or mapped.
  - Enforced honest zero-states across all tables: no fake placeholder records are generated; empty states display clear guidance and `+ ADD NEW` triggers.

### 5. Automated Verification & Quality Assurance
- **TypeScript Typecheck:** `npx tsc --noEmit` verified with **0 errors**.
- **Backend Test Suite:** `pytest tests/test_technical_tasks.py` passed **16/16 tests** (including dedicated payment lifecycle test `test_payment_summary_and_recording`).
- **Live Browser Verification:** Authenticated browser verification on `http://localhost:5174/payments` confirmed pixel-faithful UI, KPI cards, tabs, modal opening, and clean sidebar layout.

## [Release 2026-10-16] — Product Master Multi-View Navigation, Inventory DB Integrity, Server-Authoritative Stock Adjustments & E2E Testing Protocol

### 1. Product Master Multi-View Navigation & Warning Elimination
- **Navigation Tabs Restored in [`frontend/src/pages/masters/Products.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/masters/Products.tsx):**
  - Restored the `.master-view-nav` tab strip directly below the breadcrumb bar, enabling seamless switching between:
    1. **`📦 Product Master` (`catalog`):** Main product catalog grid with filters, column pinning, inline stock info, and bulk actions.
    2. **`⚙️ Machine-Spares Universal View` (`universal-view`):** Machine-wise spare parts breakdown showing linked parts, compatibility notes, and dedicated link modal (`/masters/products/machine-spares/universal-view`).
    3. **`📐 Dimensions & Weights Report` (`dimensions-report`):** Package-level breakdown for multi-box products, displaying Length, Width, Height, CBM, Net Weight, Gross Weight, with CSV and XLSX export triggers.
  - Eliminated the TypeScript/IDE warning: `'setActiveMasterView' is declared but its value is never read`.
- **Real-Time Duplicate Prevention Guard (`ProductNameSuggestions`):**
  - Integrated real-time query searching active product catalog names as the operator types, displaying an instant suggestion dropdown to prevent duplicate SKU entries.
- **Dimensional CBM Auto-Calculation:**
  - Enforced read-only packaging unit CBM calculated dynamically from millimeter inputs:
    $$\text{CBM} = \frac{L \times W \times H}{1,000,000}$$

### 2. Inventory Core Engine, Database Integrity & Concurrency Hardening
- **Schema Migration (`m9c0d1e2f3a4_inventory_integrity_and_indexes.py`):**
  - Created unique constraint index `uq_product_stocks_product_id` on `product_stocks(product_id)` to prevent duplicate inventory records per product.
  - Added performance index on `product_stocks(brand)`.
  - Added `adjustment_dt` (`Date` column) on `stock_adjustments` for indexed date range filtering.
- **Concurrency & Advisory Locks in [`stock_service.py`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/backend/app/inventory/stock_service.py):**
  - Added PostgreSQL session transaction advisory lock (`pg_advisory_xact_lock`) around stock row initialization.
  - Implemented nested transaction rollback (`begin_nested()`) to recover gracefully from concurrent insert collisions.
  - Defined `NON_WAREHOUSE_COLUMNS = {"reorder_level", "moq"}` to ensure reorder metadata fields are never erroneously summed into physical stock totals.
- **Server-Authoritative Stock Adjustments in [`routes.py`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/backend/app/inventory/routes.py):**
  - Completely excised legacy in-memory mock fallbacks; all stock adjustment listings and creations execute against real database transactions.
  - Added atomic stock reversal when a stock adjustment is deleted (soft-deleted), ensuring quantities are refunded back to the warehouse immediately.
- **Stock Adjustment Pages Hardening ([`StockAdjustmentPage.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/StockAdjustmentPage.tsx), [`AddAdjustmentOrderPage.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/AddAdjustmentOrderPage.tsx)):**
  - Removed local-storage offline bypassing; forms enforce server-side validation and optimistic feedback.
  - Auto-complete company extraction for client names in stock adjustments.

### 3. Universal Column Ascending & Descending Sorting
- **Inhyma Standard Header Sorting ([`SortHeader.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/components/SortHeader.tsx)):**
  - Implemented universal ascending (`▲`) and descending (`▼`) sorting component across Inhyma module tables.
  - Applied across Product Master, Product Stock, Stock Adjustment, Stock Transfer, Companies, and Sales Process list views.
- **TypeScript Type Safety & Sorting Accessor Harmonization:**
  - Standardized model-field accessors in table sorting pipelines to achieve strict 0-error TypeScript compilation (`tsc --noEmit`):
    - **Industrial Zones ([`IndustrialZonesPage.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/IndustrialZonesPage.tsx)):** Aligned sort key to `potential_machine_categories` on `IndustrialZoneItem`.
    - **Proforma Invoices ([`ProformaInvoicesPage.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/ProformaInvoicesPage.tsx)):** Corrected numeric sorting accessors to canonical model fields `amount_inc_gst` and `discount`.
    - **Discount Payments ([`DiscountPaymentsPage.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/sales/DiscountPaymentsPage.tsx)):** Standardized contact person fallback using `a.contact_person_name || a.contact_name || ""`.
    - **Sales Process List ([`SaleProcessList.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/sales/SaleProcessList.tsx)):** Updated PO column sort to `a.po ? String(a.po) : ""` and Amount sort to `includingGst ? (a.amount_inc_gst ?? a.total_amount) : (a.amount_exc_gst ?? a.total_basic ?? a.total_amount)`.

### 4. Technical Tasks & Company Geography Integration
- **Migrations `k7a8b9c0d1e2` & `l8b9c0d1e2f3`:**
  - Added scale, payment tracking, and technician call log infrastructure in `backend/app/technical_tasks`.
  - Linked companies to District master records (`district_id`) with 4-tier cascading address selector: Country ➔ State ➔ District ➔ City.
  - Created standalone pages [`TechnicalCallLogsPage.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/technicalTasks/TechnicalCallLogsPage.tsx) and [`TechnicalTaskMonthlySummary.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/technicalTasks/TechnicalTaskMonthlySummary.tsx).

### 5. Unified System Testing Specification & Dependency Roadmap
- Documented the strict 6-stage operational test sequence:
  1. **Master Foundation:** Billing Company ➔ Warehouses ➔ Taxes ➔ Product Master (CBM/MOQ) ➔ Suppliers ➔ Buyers.
  2. **Inward Purchase:** Local Purchase (Confirm triggers physical stock) & Import Purchase (Transit stock allocation & dual landing cost).
  3. **Inventory Management:** 15-column stock table, `(i)` reservation / PO popup, container inwarding via Stock Transfer (`Receive to Main WH`), and Stock Adjustment (+IN / -OUT).
  4. **Sales Cycle:** Proforma Invoice (Min Price alert, negative stock check) ➔ Confirmed SO (physical stock deduction) ➔ Accounts Confirmation (Tally Invoice, E-Way Bill).
  5. **Logistics & Gate Pass:** Transport configuration (Godown/Door, To Pay/Paid) ➔ Gate Pass generation ➔ LR upload with photo attachments.
  6. **Reorder & Settlement:** Tally Re-order Level calculations & Discount Payment under-invoicing settlement.

---

## [Release 2026-10-14] — Seed First-Install Guards, Inbound Email DB Deduplication & Handover Account Protection

### 1. Database-Backed Bootstrap Seed Guards (`BOOTSTRAP_FORCE_RESET`)
- **First-Install Protection in [`scripts/seed.py`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/backend/scripts/seed.py):**
  - Added guard counting existing users (`select(func.count()).select_from(User)`); if users exist and `BOOTSTRAP_FORCE_RESET` is not set, seeding leaves existing admin passwords, status, memberships, and role assignments completely untouched.
  - Prevents automated container restarts or CI/CD redeployments from overwriting operator password changes or re-activating suspended/soft-deleted users.
  - Emergency one-off reset enabled strictly when `BOOTSTRAP_FORCE_RESET=true` (or `1`, `yes`) is explicitly provided in the environment.
  - Country and geography seeding in [`seed_china_geo.py`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/backend/scripts/seed_china_geo.py) skips redundant insertion if master records already exist.

### 2. Persistent Inbound Email Deduplication
- **Atomic Database Claim in [`email_inbound_worker.py`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/backend/app/inquiries/email_inbound_worker.py):**
  - Replaced volatile local JSON file tracking with dedicated database table `email_inbound_processed (message_id TEXT PRIMARY KEY, processed_at TIMESTAMP)`.
  - Atomically claims incoming message IDs via `INSERT INTO email_inbound_processed ... ON CONFLICT (message_id) DO NOTHING`.
  - Prevents duplicate quotation creation, repeat AI token consumption, and ghost quotations when containers restart or when multiple workers poll the mailbox.
  - Includes baseline initialisation routine marking pre-existing mail (>30 minutes old) as processed on first deployment.

### 3. SSO Handover Local Account Status Enforcement
- **Account State Validation in [`auth/routes.py`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/backend/app/auth/routes.py):**
  - If a user is deleted (`deleted_at IS NOT NULL`), inactive (`is_active=False`), or login-prohibited (`can_login=False`) in Inhyma's local database, incoming SSO handover now raises `401 Unauthorized` ("This account was deleted or disabled in this ERP. Ask an administrator to restore it.") rather than silently re-activating the account.
  - Added environment switch `SSO_HANDOVER_AUTO_PROVISION=false` to reject provisioning when an account does not already exist locally.

---

## [Release 2026-10-14] — Resilient Central Federation, DNS Winsock Isolation & Live Diagnostics

### 1. Multi-URL Discovery & IPv4 Outbound Enforcement
- **Dynamic Candidate Resolution in [`federation/erp_main_client.py`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/backend/app/federation/erp_main_client.py):**
  - Implemented `erp_main_api_base_urls()` combining `ERP_MAIN_URL`, `ERP_MAIN_API_BASE_URL`, `ERP_MAIN_ISSUER`, and `ERP_MAIN_JWKS_URL`.
  - In production, skips localhost defaults if remote candidates exist.
  - Outbound HTTP client enforces IPv4 transport (`local_address="0.0.0.0"`) via `_client_for_erp_main()`, preventing broken AAAA IPv6 resolution attempts on cloud environments (Render) that lack outbound IPv6 routing.

### 2. Sleeping Instance Wake-Up Budget & Stale Session Resilience
- **Exponential Retry Backoff:**
  - Extended handover verification timeout to **40 seconds** (`SSO_HANDOVER_VERIFY_TIMEOUT_SECONDS = 40.0`), allowing sleeping free-tier control plane instances to boot.
  - Implemented retry loop with progressive backoff (0.6s to 5.0s) for retryable HTTP errors (429, 500, 502, 503, 504) and network timeouts. Definite codes (200, 404) terminate immediately.
- **Stale Session Tolerance (`SSO_HANDOVER_STALE_OK_SECONDS`):**
  - In the event of temporary ERP_Main downtime, sessions previously verified as active within the last 900 seconds (15 minutes) are accepted from local memory cache and flagged `_from_cache: True`.

### 3. Live Federation Health Probing Endpoint
- **Inspection Route in [`api/v1/health.py`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/backend/app/api/v1/health.py):**
  - Added `GET /api/v1/health/federation` endpoint reporting live reachability, latency in milliseconds, environment key, configuration validation problems, and last session verification diagnostics without exposing service credentials.
  - Added startup configuration check in [`core/config.py`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/backend/app/core/config.py) logging explicit errors if production endpoints point to localhost or missing credentials.

### 4. Winsock DNS Resilience Scoping
- **Platform-Gated Socket Interception in [`core/dns_resilience.py`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/backend/app/core/dns_resilience.py):**
  - Restricted socket resolution monkeypatching strictly to Windows systems (`sys.platform.startswith("win")`), preventing harmful side-effects on Linux/Docker production hosts.
  - Keyed internal resolution cache by complete socket tuple `(host, family, type, proto, flags)` with port adaptation helper `_with_port()`.

---

## [Release 2026-10-14] — Database-Backed Organization Branding & Storage Quota Protection

### 1. Database-Backed Logo Source of Truth
- **Versioned Public Endpoint in [`organizations/routes.py`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/backend/app/organizations/routes.py):**
  - When `logo_data` exists in the database, `/organizations/public` now serves a versioned, immutable URL `/api/v1/organizations/logo?v={sha1}`.
  - Solves the problem where transient server file paths stored in `logo_url` were lost upon container restart or deployment on ephemeral filesystems.
  - Implemented loop-prevention check on `/api/v1/organizations/logo` to avoid redirecting back to itself.

### 2. Frontend LocalStorage Quota Safeguard
- **Exception Protection in [`brand.ts`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/lib/brand.ts) & [`Organization.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/Organization.tsx):**
  - Wrapped `localStorage` and `sessionStorage` caching in `try/catch` handlers. High-resolution base64 logo data exceeding browser storage quotas no longer crashes the application shell.
  - Standardized resolution priority to prefer database `logo_data` over `logo_url`.

---

## [Release 2026-10-14] — Universal Filter Button UI Standardization Across All Modules

### 1. Unified Visual & Behavioral Filter Standard (Companies Benchmark)
- **Reference Benchmark:** Standardized all module filter toggle buttons across Inhyma to strictly match the styling, dimensions, and interaction pattern of the [Companies](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/Companies.tsx#L5628) filter toggle button.
- **Color Palette & State Invariance:**
  - Standard background: `#556987` (solid slate/navy).
  - Hover background: `#475569`.
  - Active/Open state: `#556987` (retains the exact base color when active or panel is expanded, preventing unintended bright-blue or accent state switches).
  - Text & Icon color: `#ffffff`.
- **Dimensions & Box Model:**
  - Padding: `8px 14px`.
  - Border radius: `6px`.
  - Border: `none`.
  - Box Shadow: `0 2px 4px rgba(0, 0, 0, 0.1)`.
  - Display: `inline-flex; align-items: center; justify-content: center; cursor: pointer`.
  - Auto-sizing: Removed all hardcoded `width`, `height`, `min-width`, and `min-height` constraints (such as `38px x 38px`, `38px x 35px`, or `min-width: 36px`) across all module stylesheets, preventing awkward squarish distortion.
- **Icon Standard:**
  - Embedded 16×16px SVG funnel icon (`viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round"` with `<polygon points="22 3 2 3 10 12.46 10 19 14 21 14 12.46 22 3" />`).
- **Clean Badge-Less Surface:**
  - Removed internal counter badges (`activeFilterCount`, `reorder-filter-badge`, `stock-filter-badge`, etc.) and indicator dots from the filter toggle buttons, maintaining an identical, clean rectangular footprint matching Companies.
- **Default State Invariant:**
  - All filter drawers and collapsible panels remain strictly **off by default** (`useState(false)`) across all pages, ensuring clean initial view loads.

### 2. Stylesheets & Module Scope
- **Global & Module Stylesheets Updated:**
  - `style.css`: Enforced universal `.btn-filter-toggle`, `.btn-filter`, `.tech-btn-filter`, `.reorder-btn-filter`, `.stock-btn-filter`, `.transfer-btn-filter`, `.adjustment-btn-filter`, `.deleted-orders-btn-filter` with `!important` color, auto dimensions, and `.active` state locks.
  - `deletedOrders.css`: Standardized `.deleted-orders-btn-filter` (`#556987`, padding `8px 14px`, removed `36px` dimensions).
  - `productReorder.css`: Standardized `.reorder-btn-filter` (`#556987`, padding `8px 14px`, removed `38px` dimensions).
  - `productStock.css`: Standardized `.stock-btn-filter` (`#556987`, padding `8px 14px`, removed `38px` dimensions).
  - `stockAdjustment.css`: Standardized `.adjustment-btn-filter` (`#556987`, padding `8px 14px`, removed `38px` dimensions).
  - `stockTransfer.css`: Standardized `.transfer-btn-filter` (`#556987`, padding `8px 14px`, removed `38px` dimensions).
  - `technicalTasks.css`: Standardized `.page-technical-tasks .tech-btn-filter` (`#556987`, padding `8px 14px`, removed `38px x 35px` dimensions).
- **Modules Verified & Harmonized:**
  - Contact: `Companies.tsx`, `Suppliers.tsx`, `AgentsPage.tsx`, `FollowUpsPage.tsx`, `IndustrialZonesPage.tsx`, `LeadsPage.tsx`.
  - Inventory: `ProductStockPage.tsx`, `StockAdjustmentPage.tsx`, `StockTransferPage.tsx`, `ProductReorderPage.tsx`, `PriceListPage.tsx`, `masters/Products.tsx`.
  - Sales & Orders: `sales/SaleProcessList.tsx`, `sales/DiscountPaymentsPage.tsx`, `ProformaInvoicesPage.tsx`, `DeletedOrdersPage.tsx`.
  - Tasks & Engineering: `technicalTasks/TechnicalTasksPage.tsx`.
  - Core Masters: `components/MasterPage.tsx` (all generic master catalogs).
- **TypeScript & Build Integrity:**
  - Removed unused filter counter declarations (`activeFilterCount` / `activeFiltersCount`) across 7 files to adhere strictly to `noUnusedLocals` in `tsconfig.json`.
  - Wired in-memory date range filtering (`appliedOrderDateRange`, `appliedExpDeliveryDateRange`) into `DeletedOrdersPage.tsx`.
  - Full Vite build verification passed with 0 errors; 25/25 unit & integration tests passing.

---

## [Release 2026-10-14] — Session-Scoped Tokens (one login = one session id)

- Access and refresh tokens carry a `sid` claim (`auth/security.py`). `AuthService._issue_token_pair` binds both tokens to one session id; refresh keeps it. `TokenResponse` gains `session_id` and `session_mode` (`"central"` or `"local"`).
- **Login** opens the login's central session via ERP_Main (`federation/erp_main_client.open_central_session`) only *after* the password is verified. If ERP_Main cannot be reached or refuses, the login still succeeds with a local session id `loc-<uuid>`.
- **SSO handover** issues tokens carrying the verified central `sid`.
- **Per-session revocation:** `AuthService.revoke_session` stores `sid:<sid>` in `token_blacklist` (cached), closes that session's WebSockets (`ConnectionManager.disconnect_session`). `verify_access_token` and `refresh` reject a revoked `sid` and, for central sessions, ask ERP_Main at most every 45 s (`central_session_state`, fail-open) so a lost message cannot leave a session alive.
- **New endpoint:** `POST /api/v1/internal/sessions/{sid}/revoke` (service credential). `POST /auth/logout` now revokes the token's session and reports it to ERP_Main (`push_session_signout_to_erp_main`); it no longer signs the person out of their other logins.
- **Frontend:** the login page uses the session id from the login reply; a fresh handover always replaces a saved session; no stored default-admin login; scoped cookie clearing; visible reason when an automatic sign-in fails.
- **Reliability hardening:** when ERP_Main cannot be reached during a handover the ERP now answers **503** (`EcosystemSessionUnavailable`) instead of 401, so the browser retries instead of treating it as "session ended"; the login's central call uses short timeouts (connect 1.5 s, read 3 s) so a login never hangs. Browser: one shared handover exchange per arrival, retries 0.7/2.5/6 s, per-status messages, "Signing you in..." state, a switcher that validates before navigating (and no longer declares hooks after an early return), and a watcher that checks immediately then every 30 s / 2 min (was 2.5 s).
- **Tests:** `test_session_scoped_tokens.py`; frontend `ssoHandoverSession.test.ts`.

## [Release 2026-10-10] — Cross-Ecosystem Single Sign-Out (SLO), M2M Force Logout API & WebSocket Disconnect

### 1. Internal Machine-to-Machine Force-Logout API
- **Endpoint Implementation in [`internal_users.py`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/backend/app/api/v1/internal_users.py):**
  - Added `POST /api/v1/internal/users/{identifier}/logout` guarded by `internal_service_dep` HMAC authentication.
  - Accepts local UUID or email/username prefix to resolve the user record.
  - Invokes `auth_service.force_logout_user(user.id)`, invalidating active sessions and recording a revocation timestamp to blacklist bearer tokens.
  - Emits real-time `FORCE_LOGOUT` frame across live WebSocket channels (`ws_manager.disconnect_user(str(user.id))`) to instantly disconnect open browser sessions.
- **Unit Test Coverage:**
  - Added `test_internal_logout_endpoint_works` in [`test_internal_users_foreign_keys.py`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/backend/tests/test_internal_users_foreign_keys.py).

### 2. Multi-Origin Browser Session Invalidation & Shared Cookie Logout
- **Cross-Port Cookie Synchronization in [`ecosystemSession.ts`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/lib/ecosystemSession.ts):**
  - Sets `ihm_ecosystem_logged_out=1` cookie on logout across domain `localhost` and configured subdomains with root path `/`.
  - Added `isExplicitlyLoggedOut()` helper checking both `sessionStorage` and the shared cookie marker.
  - Clears `ihm_ecosystem_logged_out` on fresh logins via `setEcosystemCookie()`.
- **Fast Watcher & App Lifecycle Defense:**
  - Configured `initEcosystemSessionWatcher()` to poll every 2.5 seconds and trigger on window focus and visibility changes.
  - In [`AppShell.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/components/AppShell.tsx), verified `isExplicitlyLoggedOut()` on mount and immediately purged local auth state (`Auth.clear()`) if any other ecosystem tab or app logged out.
  - In [`ssoBridge.ts`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/lib/ssoBridge.ts), updated `isExplicitLogout` to use `isExplicitlyLoggedOut()`, preventing automatic SSO re-authentication after a user explicitly logged out.

---

## [Release 2026-10-10] — Spoke 403 Loop Elimination, Address Bar Query Sanitization & Cross-ERP Failover Redirection

### 1. Spoke ERP 403 Loop Prevention & Failover Cross-ERP Redirection
- **Immediate Address Bar Query Sanitization in [`ssoBridge.ts`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/lib/ssoBridge.ts):**
  - In `processIncomingSsoHandover()`, stripped `sso_handover` from `window.location.search` immediately upon parsing via `window.history.replaceState`. Prevents re-submitting rejected tickets on browser refreshes or navigation changes.
- **Failover Cross-ERP Redirection on 403 Forbidden:**
  - When backend `POST /api/v1/auth/sso-handover` responds with 403 (e.g. user granted only Yinglima attempts to access Inhyma), the `catch` block clears stale credentials (`Auth.clear()`) and inspects the active central session.
  - Automatically redirects users to their granted spoke ERP (e.g. Yinglima at `http://localhost:5173/dashboard?sso_handover=...`) or the official central control plane (`http://localhost:5170/dashboard`), avoiding endless 403 exception retries.
- **AppShell & App Lifecycle Loop Defense:**
  - In [`AppShell.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/components/AppShell.tsx), sanitized `location.search` when redirecting to `/login` to ensure rejected handover parameters are not carried into login route state.
  - In [`App.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/App.tsx), added `ssoProcessedRef = useRef(false)` guard preventing repeated invocations across component re-renders.

### 2. Auto-Activation on Central SSO Handover & Eviction Guard
- **Verified Account Auto-Activation in [`auth/routes.py`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/backend/app/auth/routes.py):**
  - In `sso_handover_login`, when central verification confirms the user is authorized for Inhyma, any existing account marked inactive or soft-deleted is automatically restored (`deleted_at = None`, `is_active = True`, `status = UserStatus.ACTIVE`). Unregistered users are auto-provisioned on the fly. Eliminates 403 errors when central permissions are restored.
- **Central Verification Before Eviction in [`AppShell.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/components/AppShell.tsx):**
  - Gated the logged-in access check behind `verifyCentralEcosystemSession`. Prevents stale localhost browser cookies from evicting newly authenticated users and eliminates multi-tab redirect loops.
- **Failover SSO Error Signaling in [`ssoBridge.ts`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/lib/ssoBridge.ts):**
  - Appended `?sso_error=handover_failed` when redirecting back to the control plane, allowing ERP_Main to halt automated bouncing and retain the user on the control plane dashboard.

---

## [Release 2026-10-10] — Production HTTPS Mixed Content Elimination, Supabase PgBouncer Statement Cache Auto-Disable & Bi-Directional Password Sync Federation

### 1. Production Origin Security, Dynamic SSO Routing & User Isolation
- **`isLocalhost()` Security Interceptor:**
  - In [`ecosystemSession.ts`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/lib/ecosystemSession.ts) and [`ssoBridge.ts`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/lib/ssoBridge.ts), wrapped all `http://localhost:*` fallback URLs with `isLocalhost()` guards.
  - In production HTTPS deployments (e.g. Render, Cloudflare, custom domains), insecure `http://` calls to ports `:8000`, `:8001`, `:8002`, `:5170`, `:5173`, and `:5174` are suppressed, eliminating browser Mixed Content blocking errors (`Blocked loading mixed active content`).
- **Dynamic SSO Route Handling (`routeForCentralSession`):**
  - Added `routeForCentralSession` and `createSsoHandoverUrlFromSession` in [`ssoBridge.ts`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/lib/ssoBridge.ts) to handle multi-ERP routing directly from central session data.
  - Users with 0 granted spoke ERPs (e.g. `User A`, `User B`, `User C`, `User D` with `allowed_erps = ["control-plane"]`) or $\ge 2$ spoke ERPs are automatically redirected to `http://localhost:5170/dashboard`.
  - Users with exactly 1 other spoke ERP are redirected to their assigned ERP dashboard.
- **User Isolation Guard:**
  - In `processIncomingSsoHandover()`, if the incoming ticket or cookie email differs from the local cached profile, `Auth.clear()` runs immediately to enforce strict account isolation and avoid session leakage across logins.
  - Direct navigation to Inhyma routes (`/dashboard`) by unassigned users triggers an automatic bounce to `http://localhost:5170/dashboard`.

### 2. Dual-Path Centralized Spoke Login (`Login.tsx`)
- **Central Session Routing & Graceful SSO Fallback in [`Login.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/Login.tsx):**
  - Updated the login workflow to perform local authentication while concurrently establishing the central ecosystem session with `ERP_Main`.
  - Supports flexible user lookup by canonical email, display name (e.g. `User A`), or username prefix.
  - If a user is not authorized for Inhyma (including zero-grant users), `routeForCentralSession` immediately redirects them via SSO handover to the official central dashboard (`http://localhost:5170/dashboard`) or their designated spoke ERP rather than throwing an unhandled error.
  - If a user's password was changed on another ERP and has not yet synced locally, the verified central session logs them in via SSO handover, preventing user lockouts.
  - Fails closed: if the user's central session is reported revoked or inactive, login is rejected immediately.

### 3. Bi-Directional Password Synchronization with ERP_Main
- **Password Fanout Client [`erp_main_client.py`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/backend/app/federation/erp_main_client.py):**
  - Added `push_password_to_erp_main(email, new_password)` transmitting password changes to `ERP_Main` via `POST /internal/users/password` using internal service credentials.
- **Route Interceptors:**
  - Hooked into `change_password` in [`auth/routes.py`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/backend/app/auth/routes.py) and `reset_password` in [`users/routes.py`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/backend/app/users/routes.py).
  - Automatically pushes password updates to ERP_Main so they propagate across the entire multi-ERP ecosystem without raising into or interrupting the local caller.
- **Automated Test Suite:**
  - Added [`test_password_sync_to_erp_main.py`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/backend/tests/test_password_sync_to_erp_main.py).

### 4. SSO Handover Central Verification Guard
- **Fail-Closed Session Confirmation in [`auth/routes.py`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/backend/app/auth/routes.py):**
  - Integrated `verify_ecosystem_session(session_id)` from [`erp_main_client.py`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/backend/app/federation/erp_main_client.py) into `sso_handover_login`.
  - When `SSO_HANDOVER_REQUIRE_CENTRAL_VERIFICATION` is enabled, the backend verifies the central session against ERP_Main's live database before generating local tokens.
  - Ensures tokens constructed client-side cannot bypass access governance, and immediately rejects revoked or suspended accounts.
- **Automated Test Suite:**
  - Added [`test_sso_handover_central_verification.py`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/backend/tests/test_sso_handover_central_verification.py).

### 5. Central Identity Protection on Local Profile Edits
- **Email Modification Lock in [`users/routes.py`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/backend/app/users/routes.py):**
  - Implemented `enforce_central_identity(user_service, user_id, payload)`.
  - Form re-submissions containing the existing email are permitted, but attempting to modify an email address locally throws `ForbiddenException("A user's email is managed centrally. Please change it from the ERP_Main Control Panel.")`, preventing broken SSO identity mappings.

### 6. Database Connection Hardening for Supabase Transaction Pooler (PgBouncer)
- **Prepared Statement Cache Auto-Disable:**
  - In [`app/database/engine.py`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/backend/app/database/engine.py), implemented `_statement_cache_must_be_disabled()`.
  - Auto-detects port 6543 / PgBouncer connection strings and disables asyncpg's prepared statement cache (`statement_cache_size=0`), preventing `DuplicatePreparedStatementError`.

### 7. Python Virtualenv Interpreter Resolution in `server.py`
- Fixed Windows virtual environment symlink resolution by using `sys.executable` directly rather than `Path(sys.executable).resolve()`.

---

## [Release 2026-10-06] — Purchase Order Modules, Database-Driven Workflow Engine, Proforma Invoice Extensions & Company Specification Upgrades

### 1. Purchase Module — Local Purchase Management (`/purchase/local-orders`)
- **Backend Architecture & Routes (`app/purchase/local_routes.py`):**
  - Implemented complete CRUD, server-side pagination, search across invoice number/supplier/warehouse, date filters (`date_from`, `date_to`), and status tabs.
  - **Dynamic Expense Factor Costing Engine (`app/purchase/costing.py`):** Computes `total_expenses = packing_forwarding + transport + offloading` and calculates `loading_percent = (total_expenses / basic_amount) * 100`. Each line item computes `expense_per_unit = round(unit_rate * (loading_percent / 100), 2)` and `unit_landing_value = unit_rate + expense_per_unit`.
  - **Automated Stock-In Application:** Transitioning a local purchase to `confirmed` status automatically updates warehouse physical inventory (`app/inventory/stock_service.py` / `move_stock`) and marks `stock_applied = True`.
  - **Database Migration (`l1a2b3c4d5e9_create_purchase_tables.py`):** Creates `local_purchases` and `local_purchase_items` with supplier foreign key links, invoice details, expenses breakdown, and versioning.
- **Frontend Interface (`LocalPurchasePage.tsx`):**
  - Interactive table with status counters (`all`, `pending`, `confirmed`), search bar, item limit selector, and dynamic sorting indicators.
  - **Dynamic Masters Lookups:** Replaced hardcoded dropdowns with live API lookups for active suppliers (`/suppliers`), physical warehouses (`/masters/warehouses`), and units of measurement (`/masters/uom`).
  - Integrated typeahead search with datalist `<datalist id="local-supplier-options">` and canonical supplier name normalization.
  - Line-item table automatically renders UOM unit badges and performs live recalculations of landing rates as expenses change.
  - Full A4 PDF generation integration (`localPurchasePdf.ts`, `LocalPurchasePdfPage.tsx`).

### 2. Purchase Module — Import Purchase Consignments (`/purchase/import-orders`)
- **Backend Architecture & Routes (`app/purchase/import_routes.py`):**
  - Consignment tracking with exchange rate (`conversion_rate`), customs valuation rate (`customs_conversion_rate`), import duty percentage, and CBM volumetric calculations.
  - **Dual Landing Valuation Matrix:** Computes landing rate on both Value Basis (`VB`) and CBM Volume Basis (`CB`), including `landing_diff = unit_landing_cb - unit_landing_vb`.
  - **Live Preview Endpoint (`POST /purchase/import-orders/preview`):** Provides instant recalculation of CBM, duty, and landing expenses while the user types in the creation/edit drawer.
  - **Multi-Date Range Filtering:** Supports server-side and client-side filtering across three distinct date ranges: **Expected Arrival Date Range**, **ETD Origin Date Range**, and **ETA Port Date Range**, with presets (Today, Yesterday, Last 7 Days, This Month, Custom).
  - **Ordered Status Warehouse Restriction:** Automatically hides physical destination warehouses during the `pending` phase, ensuring consignments still in transit can only be routed to non-physical / transit holding locations (e.g. `Mumbai Ordered`, `Ahmedabad Ordered`, `Indore Ordered`).
- **Frontend Interface (`ImportPurchasePage.tsx`):**
  - Full consignment management with status tabs (`all`, `pending`, `confirmed`, `received`, `closed`).
  - Searchable supplier input with datalist (`<datalist id="import-supplier-options">`) and validation requiring selection from the supplier master.
  - Interactive table showing Consignment No., Ordered Date, Invoice Date, Supplier, Warehouse, Total USD, Total INR, and landing totals.
  - Detailed side drawer and modal view showing breakdown of shipping line charges, CFS charges, clearing transport, stamp duty, insurance, freight, and misc remarks.
  - Import Purchase PDF generator (`importPurchasePdf.ts`, `ImportPurchasePdfPage.tsx`).

### 3. Database-Driven Workflow Rules Engine & Resilience Fallbacks
- **Architecture (`app/common/workflow.py`):**
  - Workflow transitions, editable rules, deletable permissions, and initial statuses are stored dynamically in the `meta` column of the `option_lists` table (`group_key` = `purchase.local.status`, `purchase.import.status`, `proforma.status`).
  - Replaces hardcoded transition constants with configurable data rules: `next`, `admin_only_to`, `perm_to`, `reason_required_to`, `edit`, `delete`, and `stock_in`.
- **Alembic Seeding Migrations:**
  - `m1a2b3c4d5ea_seed_purchase_rules.py`: Seeds status groups and workflow options for Local and Import Purchases.
  - `k1a2b3c4d5e8_seed_proforma_rules.py`: Seeds status rules, commercial defaults, and numbering rules for Proforma Invoices.
- **Alembic Version Desynchronization Resolution:**
  - Identified and resolved invalid revision identifier `'g1a2b3c4d5e8'` in the database's `alembic_version` table.
  - Successfully upgraded database to head revision `m1a2b3c4d5ea` (and subsequent `o1a2b3c4d5ec`), restoring full schema alignment across Supabase PostgreSQL.
- **Client & Server Fallback Resilience:**
  - Added `FALLBACK_RULES` dictionary in `app/common/workflow.py` and `DEFAULT_LOCAL_PURCHASE_RULES` / `DEFAULT_IMPORT_PURCHASE_RULES` in `frontend/src/lib/workflowRules.ts` to ensure endpoints and pages never fail if database rules are momentarily unseeded.

### 4. Extended Company Profile Specification Upgrades
- **Database Migrations (`n1a2b3c4d5eb_extend_company_profile.py`, `o1a2b3c4d5ec_seed_company_option_lists.py`):**
  - Added new columns to `companies`: `monthly_turnover`, `potential_business_per_month`, `direct_import_from_china`, `monthly_import_volume`, `products_needed_for_imports`.
  - Added new columns to `company_contacts`: `birth_date` and `anniversary_date`.
  - Seeded option list groups for `company.business_type`, `company.business_category`, `company.monthly_turnover`, `company.potential_business_per_month`, `company.direct_import_from_china`, and `company.monthly_import_volume`.
- **Backend Validation & Conditional Constraints (`app/companies/schemas.py`, `models.py`):**
  - **Direct Import from China Cluster:** Strictly restricted to companies where `company_type` (Business Type) is `B2B`.
  - **Import Volume & Products:** Restricted to when `direct_import_from_china == "Yes"`.
  - **Potential Reason:** Mandatory when `potential == "no"`.
  - **Potential Business per Month:** Allowed only when `potential == "yes"`.
  - **Contact Birth Date & Anniversary Date:** Validated and stored on sub-contacts.
- **Frontend Enhancements (`Companies.tsx`, `companyFields.ts`):**
  - Dynamic conditional rendering of Monthly Turnover (when Business Type is selected), Potential Reason (when Potential = No), and Potential Business per Month (when Potential = Yes).
  - Dedicated Section 2b: **Direct Import from China** with automatic field clearing (`clearInapplicableCompanyFields`) when prerequisites change.
  - Birth Date and Anniversary Date pickers on Company Sub-Contacts with automated age calculation (`computeAge`).

### 5. Supplier Directory — Mandatory Calling Number
- **Backend Enforcement (`app/suppliers/schemas.py`, `repository.py`, `service.py`):**
  - Made `contact_calling_number` a mandatory field (`min_length=1`) on supplier creation.
  - Added validator `_validate_calling_not_blanked` ensuring updates cannot wipe or blank the calling number.
- **Frontend Validation (`Suppliers.tsx`):**
  - Added required red asterisk (`*`) to the Calling Number field in both quick and full supplier creation drawers.
  - Client-side pre-submission validation flags empty calling numbers immediately with `Calling number is required.`.

### 6. RBAC & Workflow Permission Seeds
- **Scripts (`scripts/seed_purchase_permissions.py`, `scripts/seed.py`):**
  - Created and granted permissions: `proforma.approve` (Approve proforma invoices), `localpurchase.update` (Edit pending local purchases), `localpurchase.confirm` (Confirm local purchases & add stock).
  - Added these permissions directly to `BOOTSTRAP_PERMISSIONS` in `scripts/seed.py`.

---



### 1. Quotation Portal URL Parametrization
- **Eliminated Hardcoded LAN Fallback:** In [`routes.py:1052`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/backend/app/inquiries/routes.py#L1052), replaced the hardcoded `192.168.1.23:5173` LAN IP fallback with `(request.headers.get("origin") or getattr(settings, "FRONTEND_URL", "http://localhost:5174")).rstrip("/")`. Automated RFQ quotation email links now resolve dynamically to the live production domain.
- **Fixed Session Name Bug:** In [`routes.py:1566`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/backend/app/inquiries/routes.py#L1566), corrected `db=db` to `db=session` in `_publish_inquiry_post_commit_event`.

### 2. Central Control Plane Dynamic Navigation & SSO Handover
- **Decoupled User Management Link:** In [`Users.tsx:990`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/Users.tsx#L990), replaced hardcoded `http://localhost:5170/access/users` with dynamic URL resolution from `getEcosystemErps()` / `VITE_CONTROL_PLANE_URL`.
- **SSO Handover Integration:** Wrapped the button link with `createSsoHandoverUrl` so operators navigating to the Central Dashboard are seamlessly authenticated.

### 3. Multi-ERP Ecosystem & Session Synchronization
- **Configurable Spoke & Control Plane URLs:** Updated [`ssoBridge.ts`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/lib/ssoBridge.ts) to read `VITE_CONTROL_PLANE_URL`, `VITE_CONTROL_PLANE_API_URL`, `VITE_YINGLIMA_URL`, `VITE_INHYMA_URL`, and `VITE_API_ORIGIN`.
- **Cross-Subdomain SSO Cookies:** Updated [`ecosystemSession.ts`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/lib/ecosystemSession.ts) to support `VITE_CENTRAL_AUTH_API` and `VITE_COOKIE_DOMAIN` (e.g. `.yourcompany.com`).
- **Pydantic Settings:** Added `BACKEND_URL` and `FRONTEND_URL` to the `Settings` class in [`config.py`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/backend/app/core/config.py).

### 4. Cloud Infrastructure Assets
- **Docker & Nginx:** Added [`frontend/Dockerfile`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/Dockerfile) and [`frontend/nginx.conf`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/nginx.conf) with SPA fallback rewrites and asset caching.
- **Render Blueprint:** Added [`render.yaml`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/render.yaml) for 1-click Render web service and static site provisioning.
- **Dynamic Port Binding:** Updated [`backend/Dockerfile`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/backend/Dockerfile) to dynamically bind to `${PORT:-8002}`.
- **Compose Orchestration:** Added [`docker-compose.prod.yml`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/docker-compose.prod.yml).

## [Release 2026-10-10] — Real-Time Provisioning Synchronization & Soft-Deleted User Restoration
- **Re-Granting Restoration:** Updated `POST /api/v1/internal/users/provision` in [`internal_users.py`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/backend/app/api/v1/internal_users.py) to look up users by email regardless of `deleted_at`. When access is restored in ERP_Main, any soft-deleted user is reactivated (`deleted_at = None`, `is_active = True`, `status = ACTIVE`) and their password updated if provided.
- **Dynamic List Filtering:** Soft-deleted users are omitted from active user queries (`/users`), while restored users immediately reappear upon being granted access.

---

## [Release 2026-10-10 Part 2] — Ecosystem Session Reliability, Cross-ERP Switching & False Logout Elimination

### 1. Root Cause Resolution for False Logouts and Switch Loops
- **Session Revocation Disambiguation:** In [`ecosystemSession.ts`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/lib/ecosystemSession.ts), the `ihm_ecosystem_logged_out` cookie was previously written as a generic `"1"`, causing newly established sessions to be flagged as revoked.
- **Session-ID Keyed Revocation:** `clearEcosystemCookie(sessionId)` now records the exact revoked session ID inside `ihm_ecosystem_logged_out`. `isExplicitlyLoggedOut(currentSessionId)` only flags revocation if the cookie's recorded ID matches the current active session.
- **SSO Handover Exemption:** Added immediate exemption for incoming SSO handover navigation (`sso_handover` query param in URL) ensuring switching users are never rejected as logged out.
- **Cross-Domain/Port Cleansing:** Added `clearCookieEverywhere` and `setCookieEverywhere` covering host-only, `localhost`, `127.0.0.1`, current hostname, and `VITE_COOKIE_DOMAIN`.

### 2. Multi-Tab Session Synchronization & Polling Loop Hardening
- **Watcher Polling Loop Fix:** Removed redundant calls to `clearEcosystemCookie()` inside periodic polling, preventing perpetual renewal of the 60-second logout window.
- **Tab Focus Stale State Recovery:** Window `focus` events purge stale tab-scoped `ihm_explicit_logout` flags when an active local session exists.

### 3. Switcher Fallbacks & Local Login Session Recovery
- **Switch Failure Fallback:** Wrapped `handleSwitch` in [`EcosystemSwitcher.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/components/EcosystemSwitcher.tsx) in try/catch blocks with direct navigation fallback.
- **Local Login Fallback Session:** In [`Login.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/Login.tsx), local login automatically establishes a fallback ecosystem session cookie if central control plane communication is degraded.

### 4. Backend Multi-Identifier & Role-Based Authorization
- **Comprehensive Key Resolution:** In [`routes.py`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/backend/app/auth/routes.py), `sso_handover_login` matches against all known Inhyma identifiers (`inhyma`, `erp-01`, and dynamic `settings.ERP_KEY`), eliminating 403 Forbidden false rejections when central permissions use machine keys or friendly names.
- **Central Authority & Super Admin Exemption:** Central role verification honors `central.get("role") == "super_admin"` with ecosystem-wide access, preventing super admins or users with valid grants from getting trapped in redirect loops.

---

## [Release 2026-10-03] — Unique Navigation Icons, Machine Identifiers & Dynamic Company Branding from ERP Settings

### 1. Unique Navigation Icons across All 39 Sidebar Routes
- **Complete Visual Icon Differentiation:** Every navigation entry across all 7 sidebar sections (`DASHBOARD`, `OPERATIONS`, `LOGISTICS`, `PROCUREMENT & SOURCING`, `MASTERS`, `ADMINISTRATION`, `SETTINGS`) was upgraded to use a dedicated, semantically matched SVG icon in [`icons.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/components/icons.tsx) and mapped in [`nav.ts`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/lib/nav.ts). Zero icons are duplicated or shared.
- **Automated Regression Guard:** Added [`NavIconsUniqueness.test.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/__tests__/NavIconsUniqueness.test.tsx) asserting 100% unique icon keys across all top-level and sub-navigation routes.

### 2. Backend Machine Identifiers (`erp-01` and `erp-02`)
- **Machine Identification Contract:** Added `ERP_INSTANCE_ID = "erp-01"` in [`config.py`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/backend/app/core/config.py) for backend routing, heartbeat checks, and machine-to-machine federation, eliminating reliance on hardcoded human company names.
- **Public Branding Endpoint (`GET /organizations/public`):** Added in [`organizations/routes.py`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/backend/app/organizations/routes.py) returning `{ company_name, legal_name, logo_url, erp_id }` without requiring user authentication.

### 3. Dynamic Human-Facing Branding from ERP Settings
- **Dynamic Brand Resolver:** Updated [`brand.ts`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/lib/brand.ts) and [`nav.ts`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/lib/nav.ts) to default to generic `"ERP"` and dynamically resolve the active company name from `GET /organizations/public`, persisting to `localStorage` (`erp_org_company_name`) for 0ms flicker-free hydration.
- **Document & PDF Generation:** Updated all official document generators ([`localPurchasePdf.ts`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/lib/localPurchasePdf.ts), [`importPurchasePdf.ts`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/lib/importPurchasePdf.ts), [`proformaInvoicePdf.ts`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/lib/proformaInvoicePdf.ts), [`salesOrderPdf.ts`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/lib/salesOrderPdf.ts), [`stockTransferPdf.ts`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/lib/stockTransferPdf.ts), [`stockAdjustmentPdf.ts`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/lib/stockAdjustmentPdf.ts)) to call `getCachedBrandName()`, ensuring company name changes made in **ERP Settings -> Company Name** instantly reflect on generated PDFs.
- **Cross-ERP Switcher:** Updated [`EcosystemSwitcher.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/components/EcosystemSwitcher.tsx) and [`ssoBridge.ts`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/lib/ssoBridge.ts) to dynamically resolve peer ERP company names from peer `/organizations/public` endpoints.
- **Automated Regression Suite:** Added [`brandResolution.test.ts`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/lib/__tests__/brandResolution.test.ts) covering public resolution, reactivity, subscriber notification, and machine ID mappings.

---

## [Release 2026-09-29] — Renamed Organization Settings to ERP Settings

### 1. Sidebar & Navigation Update
- **Sidebar & Title Rename**: Renamed `"Organization Settings"` to `"ERP Settings"` in sidebar items, navigation configuration, and document title helper.
- **Route Alias**: Added `/erp-settings` route alias alongside `/organization` in [App.tsx](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/App.tsx) for backward and forward URL compatibility.
- **Page Header & Breadcrumbs**: Updated heading to `ERP Settings` and breadcrumb trail to `["Settings", "ERP Settings"]` in [Organization.tsx](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/Organization.tsx).
- **Files Modified**:
  - Frontend: [`nav.ts`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/lib/nav.ts), [`Organization.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/Organization.tsx), [`App.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/App.tsx), [`index.html`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/index.html), [`brand.ts`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/lib/brand.ts), [`icons.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/components/icons.tsx), [`style.css`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/styles/style.css).
  - Documentation: [`MODULES_AND_FEATURES_TEST_MANUAL.md`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/MODULES_AND_FEATURES_TEST_MANUAL.md).

---

## [Release 2026-09-29] — Extended Company Intelligence, Cascading Geography & Form Hardening

### 1. Extended Company Profile Intelligence
- **New Attributes Added:**
  - `pincode`: 6-digit postal code.
  - `district_id`: Foreign key linked to `districts.id`.
  - `company_category`: Categorization (Manufacturer, Trader, OEM, Service).
  - `product_manufacture_or_supply`: In-depth goods manufactured or supplied.
  - `machines_buying_from`: Competitor/vendor machinery intelligence.
  - `spares_buying_from`: Competitor/vendor spare parts intelligence.
  - `products_interested`: Target demand and product interest areas.
  - `gst_registration_date`: Tax registration date.
  - `age_of_company`: Operational tenure in years.
  - `social_media`: Dynamic JSON matrix `[{"platform": "LinkedIn", "url": "https://..."}, ...]`.
- **Files Modified:**
  - Backend: [`schemas.py`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/backend/app/companies/schemas.py), [`models.py`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/backend/app/companies/models.py), [`repository.py`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/backend/app/companies/repository.py), [`routes.py`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/backend/app/companies/routes.py).
  - Frontend: [`Companies.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/Companies.tsx) (integrated full drawer fields and interactive social media repeater).

### 2. Cascading Geographic Address Resolution
- **Cascade Rules:** State ➔ District ➔ City hierarchy enforced in UI and API.
- **Backend Lookups:** Enhanced `CityLookupRead` with `state_id` and `district_id` in [`masters/cities/schemas.py`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/backend/app/masters/cities/schemas.py).
- **Auto-Persistence:** Custom cities dynamically created by users persist with parent `state_id` and `district_id`.

### 3. Global Autocomplete & Autofill Blocker System
- **File Added:** [`Inhyma_ERP/frontend/src/lib/autocompleteBlocker.ts`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/lib/autocompleteBlocker.ts).
- **Suppression Engine:** Continuous DOM `MutationObserver` + capture-phase `focusin` event interceptor. Permanently eliminates floating black tooltip bubbles (e.g. `ABC packaging` over `Company Name *`) and password manager heuristic prompts.
- **Explicit Drawer Inputs:** Added `autoComplete="off"` to all 14 quick drawer inputs in `Companies.tsx`.

### 4. Wheel Scroll Value Lockout & Spin-Button Removal
- **Document Wheel Listener:** Added passive `wheel` listener in [`main.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/main.tsx) blurring `input[type="number"]` when scrolled.
- **CSS Spin-Button Removal:** Updated [`style.css`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/styles/style.css) with `-webkit-outer-spin-button` suppression and `-moz-appearance: textfield`.

### 5. Typeahead Company Name Autocomplete & Auto-Fill Extraction
- **Overview:** When a user types into the `Company Name *` field in the "Add Company" quick drawer or full modal drawer, an interactive dropdown extracts and displays matching company names from the ecosystem based on the typed letters.
- **Backend Lookup API:** Added `GET /api/v1/companies/lookup?q={query}&limit={n}` in [`Inhyma_ERP/backend/app/companies/routes.py`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/backend/app/companies/routes.py). It queries non-deleted companies case-insensitively (`company_name.ilike(f"%{q}%")`) and returns company metadata (tax ID, area, district, city, state, contacts, website, sales person).
- **Frontend Autocomplete Component:** Implemented `CompanyNameAutocomplete` in [`Inhyma_ERP/frontend/src/pages/Companies.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/Companies.tsx):
  - **Instant Local Search:** Matches against preloaded in-memory company records with 0ms latency.
  - **Debounced Remote Search:** 150ms debounced queries against `GET /companies/lookup` for ecosystem-wide matches.
  - **Matched Character Highlighting:** Highlights typed letter matches in vivid deep blue (`#0061f2`) over a soft blue tag background (`#e0f2fe`).
  - **Secondary Metadata Preview:** Displays GST number, Area, District, and Business Type badge in suggestion dropdown.
  - **Keyboard Navigation:** Full support for `ArrowDown`, `ArrowUp`, `Enter` to select, and `Escape` to dismiss.
  - **Automatic Form Population:** Selecting an existing company auto-populates `company_name` and backfills related fields (`company_type`, `tax_id_number`, `area`, `state_id`, `district`, `city_id`, `contact_*`, `primary_website`, etc.).
  - **New Company Graceful Fallback:** If no existing match is found, clearly displays "No existing company matching ... Will be created as a new company profile."
- **Unit & Integration Tests:** Added tests in [`Inhyma_ERP/backend/tests/test_companies.py`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/backend/tests/test_companies.py) verifying lookup execution, query term filtering, and null safety.

### 6. Client Name Typeahead Extraction in Stock Adjustment Orders (Stock IN & Stock OUT)
- **Overview:** Added typeahead company extraction to the `Client Name` field inside Adjustment Order creation (`/adjustment/addEdit` and `/stock-adjustment` quick drawer) for both **Stock IN** and **Stock OUT**.
- **Component Created:** [`ClientNameAutocomplete.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/components/ClientNameAutocomplete.tsx)
  - Features exact visual replica of ERP reference format: `Company Name | Contact Person | Phone Number`.
  - Immediate dropdown presentation on input focus/click with preloaded ecosystem companies.
  - Typeahead letter extraction with highlighted matching characters (`#0061f2` on `#e0f2fe`).
  - Keyboard navigation (`ArrowDown`, `ArrowUp`, `Enter`, `Escape`) and outside-click dismissal.
  - Seamless integration in [`AddAdjustmentOrderPage.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/AddAdjustmentOrderPage.tsx) and [`StockAdjustmentPage.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/StockAdjustmentPage.tsx).
  - Freeform custom client name fallback support with `➕ Use "[name]" as custom client name`.
- **Automated Tests:** Added test coverage in [`AddAdjustmentOrderPage.test.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/__tests__/AddAdjustmentOrderPage.test.tsx) verifying letter extraction, option selection, and Stock IN / Stock OUT retention.

### 7. Leads Inquiries Management (`/lead/list`) & Companies UI Design Alignment
- **Overview:** Implemented the full Leads module matching the production ERP reference at `erp.inhymasolutions.com/lead/list` and fully aligned with the **Companies module visual design system and architecture**. Includes inquiry intake, sales allocation, priority sorting, search, 10-field dynamic list-based extraction filtering, letter-based company typeahead autocomplete, single soft-delete, and bulk deletion.
- **Frontend Implementation:**
  - **Component Created & Refactored:** [`LeadsPage.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/LeadsPage.tsx)
  - **Companies Module Visual Design System Alignment:**
    * **Page Container & Header:** Built inside `<AppShell activeKey="leads" pageClassName="page-suppliers">` with `<main className="page">`, `<Breadcrumb trail={["Leads"]} />`, `.page-header` with subtitle, and `.page-header-actions`.
    * **Header Action Buttons:**
      - Filter toggle button (`#0061f2` when open, `#475569` when closed) with funnel icon.
      - `+ QUICK ADD` button using `.btn-quick-add` (`#ffffff` background, `1px solid #0061f2`, `#0061f2` text).
      - `+ ADD NEW` button using `.btn-add-new` (`#0061f2` background, white text).
      - `DELETE` bulk action button (`#10b981` default, `#dc2626` when rows selected).
    * **Filter Options Card (.card):** Wrapped in standard `.card` with `Filter Options` header, `Reset Filters` (`#f1f5f9` button) and `Search` (`#eab308` button), housing all 10 filter fields in a responsive 3-column grid with dynamic list-based option extraction.
    * **Data Table Card (.card):**
      - Toolbar starting directly with `50 v Items/Page` selector and search input with clear `×` button (redundant status tabs removed to match reference UI).
      - **Interactive Column Sorting Across Every Column:** 3-state sorting (Ascending `▲` -> Descending `▼` -> Reset) matching Companies module visual indicators (`#0284c7` badges with `#e0f2fe` backgrounds when active, subtle `↕` cues when inactive).
      - `.table-scroll` container with responsive `table` (`border-collapse: separate; border-spacing: 0`), clean hover states, clickable blue company links (`#0061f2`), priority pills, and `.chip` badges.
    * **SideDrawer Detail Inspection:** Clicking any Company Name opens `<SideDrawer>` with `<DetailFieldGrid>` displaying full lead profile information, geographic hierarchy, requirements, address, designation, and contact details matching the Companies module inspection pattern.
    * **Add Lead Drawer (1:1 with Production Screenshot & Form Hardening):** Re-architected the Add/Edit Lead drawer matching production reference `media_1790675832944.png` with pixel-perfect alignment:
      1. `Lead Source *`: Upgraded to a typable `Combobox` component with dropdown toggle chevron (`#lead-source-select-toggle`), real-time option filtering, custom text entry, and preloaded master lead sources.
      2. `Company Name *` with `Add Company` link: Symmetrically aligned header line with `ClientNameAutocomplete` (`Search Company Name` placeholder) styled to standard 38px input height and focus ring.
      3. `Address`: Full-width text input with 38px height.
      4. `Area` and `State *`: 2-column balanced grid (`gridTemplateColumns: "1fr 1fr"`, `gap: "16px"`) with custom SVG dropdown arrow.
      5. `District` and `City`: 2-column balanced grid with cascading options and standardized select styling.
      6. `Contact Person`, `Designation`, and `Priority`: 3-column balanced grid (`gridTemplateColumns: "1fr 1fr 1fr"`, `gap: "16px"`). Standardized Priority radio container to `height: 38px`, vertically centering `A ○  B ●  C ○` with the adjacent input fields.
      7. `Contact Number` and `Email`: 2-column balanced grid.
      8. `Clients Requirements`: Full-width textarea with `minHeight: 90px` and responsive resizing.
      9. Full-width blue `Submit` action button (`#0061f2`, `height: 42px`).
    * **Shimmer Skeleton Loading Rows:** Implemented `<LeadsTableSkeletonRows count={8} />` replacing spinners with smooth CSS shimmer placeholders across all 13 table columns during data loading.
  - **Navigation Integration:** Added `LEAD` section with `Leads` (`/lead/list`) in [`nav.ts`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/lib/nav.ts) and added `IconClipboard` in [`icons.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/components/icons.tsx).
  - **Router Registration:** Registered `/lead/list` and backward-compatible redirects (`/leads`, `/lead`, `/leads/list`) in [`App.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/App.tsx).
  - **Unit Test Suite:** [`LeadsPage.test.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/__tests__/LeadsPage.test.tsx) with 12 comprehensive tests covering page title, actions, 13 columns, empty state, filter panel toggling, dynamic list extraction, skeleton shimmer loading, Add Lead drawer fields, typable Lead Source combobox, and real-time column sorting (all 12 passing; full frontend suite 337/337 passing across 44 files).
- **Backend Implementation:**
  - **Model:** [`Lead`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/backend/app/leads/models.py) in `app.leads.models` with `company_name`, `business_type`, `source`, `address`, `area`, `city`, `district`, `state`, `contact_person`, `designation`, `contact_phone`, `contact_email`, `priority`, `requirements`, `allotted_to`, `created_by`, `lead_status`, `notes`, `is_deleted`.
  - **Schemas:** [`schemas.py`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/backend/app/leads/schemas.py) (`LeadCreate`, `LeadUpdate`, `LeadRead`, `LeadBulkDeleteRequest`).
  - **Repository & Service:** [`repository.py`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/backend/app/leads/repository.py) and [`service.py`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/backend/app/leads/service.py) supporting pagination, search across fields, multi-attribute filtering, and bulk soft-delete.
  - **Routes:** [`routes.py`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/backend/app/leads/routes.py) registered at `/api/v1/leads` and `/api/v1/lead` in [`router.py`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/backend/app/api/v1/router.py).
### 8. Typable Cascading Address Comboboxes (State ➔ District ➔ City) Across Leads & Companies (Quick Add & Add New)
- **Workflow Architecture:**
  - Strict hierarchical dependency based on Masters tables:
    * **State:** Populated from `/masters/states?status=active`.
    * **District:** Filtered dynamically based on selected State via `/masters/districts/lookup?state_id={state_id}`.
    * **City:** Filtered dynamically based on selected District via `/masters/cities/lookup?district_id={district_id}&state_id={state_id}`.
  - **Dynamic State Reset Handling:**
    * Selecting or changing a State automatically clears `district` and `city`, enables the District combobox, and keeps City disabled with placeholder "Select District First".
    * Selecting or changing a District automatically clears `city` and enables the City combobox.
    * If State is unselected, District is disabled with placeholder "Select State First".
- **Typable Combobox Interface:**
  - Upgraded State, District, and City from native `<select>` dropdowns to typable, searchable `Combobox` (and `SelectWithSearch`) components.
  - Users can both type freely to filter options instantaneously or click the dropdown toggle chevron to browse options.
  - Symmetrical styling: Standardized 38px height, 18px label lines, `#cbd5e1` borders, `#f8fafc` disabled background with `#94a3b8` muted text.
- **Modules Covered:**
  - **Leads Module (`LeadsPage.tsx`):**
    * Add / Edit Lead Drawer `State *` (`#lead-state-select`), `District` (`#lead-district-select`), and `City` (`#lead-city-select`).
  - **Companies Module (`Companies.tsx`):**
    * Quick Add Drawer `State *` (`#quick_state_id`), `District` (`#quick_district`), and `City` (`#quick_city_id`).
    * Add New Full Modal/Drawer `State *` (`#state_id`), `District` (`#district_id`), and `City` (`#city_id`).
- **Automated Tests:**
  - Added dedicated cascading tests in [`LeadsPage.test.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/__tests__/LeadsPage.test.tsx) and [`CompaniesCascadingAddress.test.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/__tests__/CompaniesCascadingAddress.test.tsx). Full test suite passing 100% green.

### 9. Follow Ups Management (`/follow-up/list`) & Companies UI Design Alignment
- **Overview:** Implemented the complete Follow Ups telecalling logs and inquiry management module matching the production ERP reference at `erp.inhymasolutions.com/follow-up/list` and fully aligned with the **Companies and Leads visual design system and architecture**. Includes interaction logging, client follow-up classifications, scheduled inquiry logs, 12-control responsive 4x3 filter panel, 13-column interactive table with 3-state sorting, shimmer skeleton loading, SideDrawer profile inspector, and Add/Edit drawer with client typeahead autocomplete and strict State ➔ District ➔ City cascading comboboxes.
- **Frontend Implementation (`FollowUpsPage.tsx`):**
  - **Page Layout & Header:** Built inside `<AppShell activeKey="call-logs-follow-up">` with `<Breadcrumb trail={["Follow Ups"]} />`, `.page-header` with title "Follow Ups" and subtitle "Telecalling interaction logs, client follow-up classifications, and scheduled inquiry logs."
  - **Action Buttons:**
    * **Filter Toggle Button:** `#btn-toggle-filter`, `#0061f2` blue square button with funnel icon to toggle the 12-field filter card.
    * **Add New Button:** `#btn-add-follow-up`, `#0061f2` button with `+ ADD NEW` to slide open the Follow Up creation drawer.
    * **Bulk Delete Button:** `#btn-bulk-delete`, emerald green `#10b981` button displaying dynamic selected count `DELETE (N)` with trash can icon.
  - **4x3 Responsive Filter Card (12 Controls):**
    * Controls: `Added Date` (date picker), `Call Type` (dropdown), `Marketing Person` (dropdown), `Business Type` (dropdown), `State` (dropdown), `District` (dropdown), `City` (dropdown), `Current Status` (dropdown), `Category` (dropdown), `Client Grade` (dropdown), `Potential Type` (dropdown), `Business Category` (dropdown).
    * Action Bar: Right-aligned `Reset` (`#64748b` gray) and `Search` (`#f59e0b` amber/gold) buttons.
  - **13 Table Columns:**
    * `Checkbox`, `Sr. No.`, `Company Name`, `Contact Person`, `Type / Grade`, `Area / City`, `District / State`, `Current Status`, `Feedback`, `Call Category`, `Followup Date`, `Added On`, `Action`.
  - **Skeleton Shimmer Loading:**
    * `<FollowUpsTableSkeletonRows count={8} />` rendering 8 animated shimmer rows matching the exact 13-column layout during data fetching.
  - **3-State Column Sorting:**
    * Clicking any header toggles: Ascending `▲` ➔ Descending `▼` ➔ Reset default order.
  - **SideDrawer Profile Inspector:**
    * Clicking any `Company Name` slides out the right-side `<SideDrawer>` displaying company details, interaction summary, classification badges, address hierarchy, and quick edit action.
  - **Add / Edit Follow Up Drawer:**
    * Integrates `ClientNameAutocomplete` with letter extraction and prefill.
    * Masters cascading address resolution: State ➔ District ➔ City with typable `Combobox` controls and auto-reset of child selections when parent changes.
- **Backend Architecture (`app/follow_ups`):**
  - **Database Model:** `FollowUp` table in [`models.py`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/backend/app/follow_ups/models.py) with full audit columns (`created_at`, `updated_at`, `deleted_at`).
  - **Schemas & DTOs:** [`schemas.py`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/backend/app/follow_ups/schemas.py) for Create, Update, Read, and Filter parameters.
  - **Repository & Service:** [`repository.py`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/backend/app/follow_ups/repository.py) and [`service.py`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/backend/app/follow_ups/service.py) with soft-delete filtering and pagination.
  - **API Endpoints:** Registered under `/api/v1/follow-ups` and `/api/v1/follow-up` in [`routes.py`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/backend/app/follow_ups/routes.py).
- **Automated Verification:**
  - 12 comprehensive unit and integration tests in [`FollowUpsPage.test.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/__tests__/FollowUpsPage.test.tsx) passing 100%.
  - 11 backend tests in [`test_follow_ups.py`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/backend/tests/test_follow_ups.py) and related suites passing 100%.
  - All 350 frontend tests across 45 files passing 100%.
  - Clean production build (`tsc -b && vite build`) with zero TypeScript errors.

---

## [Release 2026-10-26] — HRMS Phases 2–6 Comprehensive Security, Multi-Stage Workflow & RBAC Modernization

### 1. Admin Full Control & Tenant Integrity
- **Company-Wide Visibility:** Super Admin and designated Admins hold full audit and execution visibility across all 7 HRMS modules (`Attendance`, `Leave`, `Assets`, `Expenses`, `Site Visits`, `Payroll`, `Setup`).
- **Setup Endpoint Protection:** Hardened `/api/v1/hrms/setup/*`, `/leave/types`, `/expenses/categories`, and `/attendance/policies` to require Admin or `hrms.manage`. Restricted HR users without manage permissions receive `403 Forbidden`.

### 2. Manager-First Approval with Real System Availability & HR Fallback
- **Availability Determination via System Data:** Verified against active user status and non-overlapping approved leave in `HrmsLeaveRequest`. No synthetic attendance assumptions.
- **Routing Priority:** Assigned manager is given mandatory first priority. HR fallback can only act if the manager is unassigned, inactive, or on approved leave.
- **Self-Approval Lockout:** Users cannot approve their own requests across any module (`HTTP 400 Bad Request` "Self-approval is not permitted"), with Super Admin override allowed.
- **Duplicate & Stale Action Protection:** Duplicate approvals or processing on already-resolved requests return `HTTP 400 Bad Request`.

### 3. Multi-Stage Workflows & Separation of Duties
- **Expenses Two-Stage Lifecycle:** Enforced strict progression (`PENDING` ➔ Manager `APPROVED` ➔ HR/Finance `REIMBURSED`). Managers cannot reimburse; HR cannot bypass pending status.
- **Payroll Separation of Duties:** Distinct permissions for salary configuration/batch calculation (`hrms.payroll.configure`) versus batch final approval (`hrms.payroll.approve`).
- **Data Scoping & Isolation:** Payslips and individual payroll items are isolated per employee (`403 Forbidden` on unauthorized queries).

### 4. Deterministic Canonical RBAC & Deny Precedence
- **Precedence Model:** `Effective = (Role Permissions ∪ User Grants) \ User Denies`.
- **Deny-Marker Propagation:** Explicit `deny:<perm>` codes take absolute precedence over role and individual grants across all endpoints.
- **Privilege Escalation Prevention:** Non-super-admins cannot alter their own roles or permissions (`HTTP 403 Forbidden`).

---

## [Release 2026-09-26] — Spoke Deprovisioning & Ecosystem Switcher Synchronization

### 1. Internal Deprovisioning Endpoint
- **File Added:** [`Inhyma_ERP/backend/app/api/v1/internal_users.py`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/backend/app/api/v1/internal_users.py).
- Implemented `POST /api/v1/internal/users/{id}/deprovision` to revoke active sessions and set `deleted_at = NOW()`, `is_active = False`.
- Added soft-delete filtering in `UserRepository.search()` to ensure deprovisioned users disappear from `/users`.

### 2. Spoke User Management Cleanup
- Removed local password reset and forced logout buttons from spoke UI, centralizing user governance in `ERP_Main`.

### 3. Proactive Ecosystem Session Sync
- Updated topbar `EcosystemSwitcher.tsx` to call `establishCentralEcosystemSession` on mount, ensuring newly assigned permissions reflect without full re-login.

---

## [Release 2026-10-27] — Sales Process Action Menu Matrix, LR Duplicate, SO Files Deletion & Filter Panel Parity

### 1. Status-Specific Action Menu Matrix (`/sales/process`)
- **Overview:** Implemented exact status-driven action menu (`⋮`) behavior across all 9 order statuses:
  - **Pending:** `Edit`, `SO Files`, `Delete`
  - **Sales Confirmed:** `Edit`, `SO Files`, `Cancel`, `Delete`
  - **Admin Approved:** `SO Files`, `Cancel`, `Delete`
  - **Acc Confirmed:** `SO Files`, `Delete`
  - **Gatepass Created:** `Download Gatepass`, `SO Files`, `Delete`
  - **Dispatched:** `Download Gatepass`, `SO Files`, `Delete`
  - **Gatepass Cancelled:** `SO Files`, `Cancel`, `Delete`
  - **LR:** `Duplicate`, `Download Gatepass`, `Delete`
  - **Cancelled:** `Delete`
- **Removed Downstream Unrequested Actions:** Eliminated `Print SO (Pricing)`, `Warehouse SO (No Pricing)`, `Gate Pass PDF`, and `Send LR to Client` from the kebab action dropdown.

### 2. Direct Cancellation ("Cancel to Status Change")
- **Behavior:** Clicking `Cancel` in the action menu prompts the user for confirmation and directly patches the order status to `cancelled` via `apiPatch(`/sales/orders/${o.id}/status`, { status: "cancelled" })`.
- **Tab Auto-Switch:** Upon successful cancellation, the active status filter tab switches directly to `cancelled` so the user immediately sees the cancelled order.

### 3. SO Files Drawer File & PO Deletion
- **Individual File Deletion:** In the "Upload Files" slide-over drawer (`#btn-check-all-upload-files`), each existing uploaded file has a `Delete` button that prompts for confirmation, deletes the file from the order file list, and updates local state.
- **PO Unlinking:** If an existing attached PO is present, a badge displays the PO filename with a `Delete` action (`btn-delete-po-file`) that unlinks the PO attachment, resets `po: "No"`, and clears `po_file`/`po_attachment`.

### 4. LR Order Duplication
- **Navigation:** Clicking `Duplicate` on any `LR` status order navigates to `/sales/process/add?duplicate_id=${o.id}`.
- **Prefill Engine:** `SaleProcessForm.tsx` extracts `duplicate_id` via `useSearchParams`, fetches the source order, resets `orderNo` to `""`, sets status to `pending`, and updates the header to `"Add Sales Order (Duplicate)"`.

### 5. Filter Panel Parity & DateRangePicker Integration
- **3-Row Responsive Filter Panel:**
  - **Row 1:** `Order Date Range` (`DateRangePicker`), `Expected Delivery Date Range` (`DateRangePicker`), `Invoice Date Range` (`DateRangePicker` with `align="right"`).
  - **Row 2:** `Warehouse` (dynamic dropdown), `Sales Person` (dynamic dropdown), `Dispatch` (All / Yes / No dropdown).
  - **Row 3:** `Select State` (Indian states dropdown), Spacer, `Reset` (`#64748b`) & `Search` (`#f59e0b`) buttons.
- **DateRangePicker:** Includes sidebar presets (`Today`, `Yesterday`, `Last 7 Days`, `Last 30 Days`, `This Month`, `Last Month`), dual-month calendar views, and `Clear`/`Apply` actions.

### 6. Automated Test Suites & Regression Verification
- **Frontend Vitest Suites:** 28/28 tests passing across `SaleProcessListPage.test.tsx` (21 tests) and `SaleProcessFormPage.test.tsx` (7 tests).
- **Backend Pytest Suites:** 18/18 tests passing in `tests/test_sale_order_workflow.py`.

---
