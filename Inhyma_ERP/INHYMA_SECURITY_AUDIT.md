# INHYMA ERP — APPLICATION SECURITY & RBAC AUDIT REPORT

**Date:** 2026-11-05  
**Scope:** Authentication, JWT & Session Management, Cross-ERP SSO Handover, RBAC Permission Enforcement (306 permissions), IDOR & Data Isolation, File Upload Security, and SQL Injection Prevention across 1,246 API routes.

---

## 1. Executive Security Summary

| Security Domain | Pre-Audit Status | Post-Remediation Status | Severity of Findings Fixed |
|---|---|---|---|
| **Endpoint Authentication Coverage** | 41 business routes lacked `get_current_user` | **100% Enforced** across all business routes | **P0 Critical (Fixed)** |
| **RBAC & Permission Matrix** | 306 permissions seeded; self-approval blocks in HRMS | **Verified & Enforced** | **P1 High (Verified)** |
| **Cross-User / Self-Approval Prevention** | Enforced in Leave, Expense, Payroll, and Attendance | **Verified & Regression Tested** | **P1 High (Fixed/Verified)** |
| **Private File & Attachment Access** | Protected by Bearer / token verification + `sanitize_filename` | **Verified & Regression Tested** | **P1 High (Verified)** |
| **SQL Injection & Input Validation** | Parameterized SQLAlchemy 2.0 queries + Pydantic v2 schemas | **Pass (0 raw string SQLi)** | **Pass** |
| **Cross-Environment SSO Isolation** | `sanitizeEnvMatchedUrl` blocks localhost-to-Render leaks | **Fixed local/test fallback & Verified** | **P2 Medium (Fixed)** |

---

## 2. Critical Security Vulnerabilities Discovered & Remediated

### SEC-01 (P0 — FIXED): Unauthenticated Access to Agents Module (`/api/v1/agents` & `/api/v1/agent`)
- **Location:** `Inhyma_ERP/backend/app/agents/routes.py` (line 26)
- **Vulnerability:** `get_current_user` was imported on line 23 (`from app.auth.dependencies import CurrentUser, get_current_user`), but `dependencies=[Depends(get_current_user)]` was omitted from `APIRouter`. As a result, all 16 routes (including `POST /api/v1/agents`, `PUT /api/v1/agents/{id}`, `DELETE /api/v1/agents/{id}`, and `POST /api/v1/agents/bulk-delete`) were accessible without a Bearer token.
- **Remediation:** Attached `dependencies=[Depends(get_current_user)]` to the Agents `APIRouter`.
- **Verification:** Confirmed `401 Unauthorized` on anonymous `GET`, `POST`, `PUT`, `DELETE`, and `bulk-delete` requests in `tests/test_autonomous_audit_regressions.py`.

### SEC-02 (P0 — FIXED): Unauthenticated Access to Industrial Zones Module (`/api/v1/industrial-zones` & `/api/v1/industrial/zones`)
- **Location:** `Inhyma_ERP/backend/app/industrial_zones/routes.py` (line 25)
- **Vulnerability:** Identical to `SEC-01`, `get_current_user` was imported on line 13 but omitted from `APIRouter`, leaving all 16 routes (including creation, modification, soft-deletion, and bulk deletion of industrial zones) unauthenticated.
- **Remediation:** Attached `dependencies=[Depends(get_current_user)]` to the Industrial Zones `APIRouter`.
- **Verification:** Confirmed `401 Unauthorized` on all anonymous requests and `200/201` on authenticated requests in `tests/test_autonomous_audit_regressions.py`.

### SEC-03 (P0 — FIXED): Unauthenticated Financial Discount Payment & Deleted Order Restoration Endpoints
- **Location:** `Inhyma_ERP/backend/app/sales/routes.py` (lines 830, 936, 1009, 1292–1294, 1369–1371)
- **Vulnerability:**
  1. `GET /api/v1/sales/discount-payments` and `POST /api/v1/sales/discount-payments` had no authentication dependency.
  2. `PATCH /api/v1/sales/discount-payments/{payment_id}` (`update_discount_payment_settlement`) checked `request.headers.get("authorization")` optionally to resolve `actor_name` and silently fell back to `actor_name = "Admin"` when no token was provided, allowing unauthenticated callers to settle financial discount records.
  3. `GET /api/v1/sales/deleted-orders` (plus `/delete_order_report/list` and `/delete-order-report/list`) and `POST /api/v1/sales/deleted-orders/{order_id}/restore` had no authentication dependency.
- **Remediation:** Added `dependencies=[Depends(get_current_user)]` to all 9 route decorators.
- **Verification:** Confirmed `401 Unauthorized` across all 9 routes when called without a valid JWT in `tests/test_autonomous_audit_regressions.py`.

### SEC-04 (P1 — FIXED): Outgoing Password Sync Using Incoming Peer Credentials When Unconfigured
- **Location:** `Inhyma_ERP/backend/app/federation/erp_main_client.py` (lines 239–245)
- **Vulnerability:** `push_password_to_erp_main` called `settings.get_expected_erp_main_credentials()`, which includes default `PEER_SERVICE_CREDENTIALS` intended for incoming peer verification. Even when `ERP_MAIN_SERVICE_CREDENTIAL` was set to a `"CHANGE-ME"` placeholder and `FEDERATION_SERVICE_CREDENTIAL` was empty, it attempted outbound HTTP requests using peer credentials.
- **Remediation:** Restricted `push_password_to_erp_main` to only use configured `ERP_MAIN_SERVICE_CREDENTIAL` or `FEDERATION_SERVICE_CREDENTIAL` (excluding `"CHANGE-ME"` placeholders).
- **Verification:** `tests/test_password_sync_to_erp_main.py` (3/3 passed).

---

## 3. Intentionally Public vs. Protected Endpoint Matrix

Following remediation of `SEC-01`, `SEC-02`, and `SEC-03`, the only routes in the application that do not require `Depends(get_current_user)` are:
1. **Health & Readiness Probes:** `/api/v1/health`, `/api/v1/health/live`, `/api/v1/health/ready`
2. **Authentication & SSO Entrypoints:** `/api/v1/auth/login`, `/api/v1/auth/refresh`, `/api/v1/auth/forgot-password`, `/api/v1/auth/reset-password`, `/api/v1/auth/sso-handover`, `/api/v1/auth/sso-exchange`, `/api/v1/auth/session-revoked`
3. **Public Organization Branding:** `GET /api/v1/organizations/public` (returns non-sensitive company display name, logo, and ERP ID for the login screen)
4. **Machine-to-Machine Federation & Integration Webhooks:** `/api/v1/federation/*` and `/api/v1/integration/*` (protected by `X-Service-Credential` / `Bearer` machine service credentials verified against `settings.get_expected_erp_main_credentials()`)
5. **Token-Verified File Streams:**
   - `GET /uploads/private/{subfolder}/{filename}` (`app/main.py`): Explicitly verifies `Authorization: Bearer <token>` or `?token=<jwt>` via `auth_service.verify_access_token` and enforces path traversal containment (`target.startswith(base_path)`).
   - `GET /api/v1/purchase/local-orders/{id}/bill-file` and `GET /api/v1/purchase/import-orders/{id}/bill-file`: Explicitly verify JWT via `auth_service.verify_access_token` and return `401 Unauthorized` when missing or invalid.
   - `GET /api/v1/masters/products/specification-documents/{doc_id}`: Serves public product specification datasheets by unguessable UUIDv4.

---

## 4. HRMS & Business Logic Authorization Controls Verified

- **Expense Self-Approval & Self-Reimbursement Prevention:**
  - `HrmsExpenseService.approve_expense` blocks self-approval (`expense.employee_id == reviewer_id`) with `400 Bad Request` even if `is_admin=True`.
  - `HrmsExpenseService.reimburse_expense` blocks self-reimbursement (`expense.employee_id == user_id`) with `403 Forbidden` even if `is_admin=True`.
- **Payroll Self-Modification & Cross-Employee Payslip Isolation:**
  - `HrmsPayrollService` blocks self-assignment of salary structures, self-editing of monthly payroll items, and self-adjustment of bonuses/deductions (`400 Bad Request`).
  - Employees cannot read another employee's payslip (`403 Forbidden`) or view unapproved draft payslips (`403 Forbidden`).
- **Leave Balance Self-Adjustment & Concurrency Locking:**
  - `HrmsLeaveService` blocks self-adjustment of leave balances (`400 Bad Request`), prevents negative paid leave balances, blocks oversubscribing leave quotas across pending + approved requests, and acquires row-level locks (`with_for_update()`) during balance mutations.
- **Attendance Self-Regularization Guard:**
  - `AttendancePage.tsx` disables direct self-regularization for administrators viewing their own attendance calendar (`data-testid="direct-regularize-self-blocked-btn"`), requiring supervisor workflow submission.

