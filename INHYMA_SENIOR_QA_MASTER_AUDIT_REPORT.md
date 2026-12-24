# Inhyma ERP — Four-Module Master QA, Security, Code Quality, Database & Stress Audit Report

> **Audited Commit:** `4729e2b` (`main`, post-merge with `origin/main` `bb81bf3`)  
> **Scope:** **HRMS** · **CRM / Leads / Follow-Ups** · **Feed & Notifications** · **Enterprise Tasks** (Technical Tasks excluded)  
> **Report Generated:** `2026-12-23` (IST)  
> **Live Observatory Dashboard:** `http://127.0.0.1:8799` (running continuously against isolated SQLite through **18:45:00 IST** with real millisecond-timestamped SSE logs at `qa_dashboard/logs/qa_live.jsonl` and rolling automated snapshots at `INHYMA_FOUR_MODULE_MASTER_QA_REPORT.md`)  
> **Isolation Policy:** Strictly in-memory SQLite (`DATABASE_URL=sqlite+aiosqlite:///:memory:`, `ALLOW_LIVE_DB_TESTS` unset, SMTP/ERP_Main disabled). Zero production/Supabase data touched.

---

## 1. Executive Production-Readiness Scorecard

> **Transparency Note:** Automated route probes confirm **348/348 routes (100%)** require authentication with zero 5xx crashes. However, deep Senior QA manual code review uncovered **11 real P1 security/crash/workflow defects** and **17+ P2 integrity/concurrency/performance defects** that simple anonymous HTTP probes cannot detect. **Final statuses below reflect the stricter combined evidence**, not raw automated pass rates.

| Module | LOC (Py+TSX) | Automated Code Quality (kLOC-norm) | Automated DB Score | Automated Route Auth Guard | Senior QA Combined Status | Production Load Readiness |
|--------|-------------:|-----------------------------------:|-------------------:|---------------------------:|---------------------------|---------------------------|
| **HRMS** | 46,024 | `56.4/100` (D) — 5.13/kLOC | `66.2/100` (32 tables, 31 unindexed FKs, 0 float money / 5 float leave-day cols) | `100.0/100` (`162/162` guarded, 0 5xx) | **NEEDS FIXES** *(P1 crashes, escalation & upload DoS)* | **AT RISK** *(tracking `lazy="selectin"` GPS point cascade + unbounded queries)* |
| **CRM & Leads** *(incl. Follow-Ups)* | 40,077 | `68.8/100` (C) — 3.67/kLOC | `96.4/100` (19 tables, 4 unindexed FKs, 0 float money cols) | `100.0/100` (`87/87` guarded, 0 5xx) | **NEEDS FIXES** *(P1 SSRF/LFI/XML-inj in PDF, classic IDOR, fail-open deny)* | **READY WITH CAVEATS** *(CSV import N+1 & unbounded `file.read()`)* |
| **Feed & Notifications** | 9,260 | `86.1/100` (A-) — 1.63/kLOC | `98.8/100` (11 tables, 1 unindexed FK, 0 float money cols) | `100.0/100` (`31/31` guarded, 0 5xx) | **PASS WITH OBSERVATIONS** *(P2 DM polling/truncation, unpublish leak, LIKE redaction)* | **AT RISK** *(severe `lazy="selectin"` tree cascade + in-memory WS + full-file RAM read)* |
| **Enterprise Tasks** | 23,671 | `68.2/100` (C) — 3.74/kLOC | `90.0/100` (22 tables, 12 unindexed FKs, 0 float money cols) | `100.0/100` (`68/68` guarded, 0 5xx) | **NEEDS FIXES** *(P1 bulk DONE bypass, recurring approval bypass, file URL delete)* | **AT RISK** *(16 `lazy="selectin"` rels + recurring reminder N+1)* |

**Overall Verdict:** **DO NOT green-light full-scale production traffic until the 11 P1 defects and the top OOM/`lazy="selectin"` stress blockers are remediated and re-verified on a PostgreSQL 18 staging environment.**

---

## 2. Live Observatory Dashboard & Continuous Execution Engine

Built in `qa_dashboard/` (zero external build step, FastAPI + SSE + custom SVG/Canvas UI):
- **URL:** `http://127.0.0.1:8799`
- **Backend Engine:** `qa_dashboard/engine.py` & `qa_dashboard/server.py`
- **Frontend UI:** `qa_dashboard/static/index.html`, `styles.css`, `app.js`
- **Key Features:**
  - **Orbital Horizon Mission Arc** tracking execution progress toward **`18:45:00 IST`** with soak epoch counter, sweeping comet indicator, and live millisecond IST clock (`HH:MM:SS.mmm IST`).
  - **6-Stage Constellation Pipeline:** `CODE_QUALITY` → `DATABASE` → `API_SECURITY` → `BACKEND_TESTS` (real `pytest` subprocesses per file) → `FRONTEND_TESTS` (`tsc --noEmit` + `vitest --reporter=json`) → `STRESS_ENDURANCE` (`C=1 → 5 → 10 → 25 → 50` ramp + continuous soak epochs until `18:45:00 IST`).
  - **Real Millisecond Stream Console:** Genuine execution events only (zero synthetic filler), streamed over SSE (`/api/stream`), ring-buffered (2,500 lines in memory, capped 100 MB rolling JSONL disk log at `qa_dashboard/logs/qa_live.jsonl`), filterable by module, severity, and search query.
  - **Interactive Views:** Command Deck (4-module orbital rings + 60fps Canvas oscilloscope + 5-axis SVG radar), API & Security Matrix, Code Quality & DB (`EXPLAIN QUERY PLAN`), Stress & Load Lab, Defects & Remediation Explorer, Live Master Report preview/download.
  - **Live Rolling Automated Snapshot:** `INHYMA_FOUR_MODULE_MASTER_QA_REPORT.md` is automatically refreshed by the running engine after `FRONTEND_TESTS`, after the concurrency ramp, every 3 soak epochs, and finalized at `18:45:00 IST`.

*(Note on Browser Auto-Check: Chrome DevTools remote debugging was unavailable locally because `DevToolsActivePort` does not exist; open `http://127.0.0.1:8799` in Chrome directly. Live TCP check confirmed active listener & established SSE browser connections on `127.0.0.1:8799`.)*

---

## 3. Will It Handle Production Load? — Stress & Scalability Assessment

### Methodology Honesty
1. The live dashboard runs real async concurrency sweeps (`C=1/5/10/25/50`) and soak epochs against **in-process ASGI + in-memory SQLite**. That accurately measures FastAPI routing, Auth/RBAC middleware, Pydantic validation, SQLAlchemy ORM overhead, and Python heap drift (`tracemalloc`).
2. **It does NOT simulate multi-worker network TLS, real PostgreSQL 18 MVCC lock contention, PgBouncer transaction pooling, or physical mobile GPS accuracy.** Final capacity certification requires a staging PG18 load test (e.g. Locust/k6) after fixing the architectural bottlenecks below.

### Measured Production-Load Verdict: **Conditional — Will Saturate Quickly Under Real Scale Without Fixes**

| Bottleneck Class | Severity | Affected Modules | Concrete Evidence | Expected Prod Impact (100–500+ concurrent users) |
|------------------|----------|------------------|-------------------|--------------------------------------------------|
| **Model-level `lazy="selectin"` cascades** | **High** | Feed, HRMS, Tasks | `FeedPost` loads author, recipients, depts, comments, reactions, reads, media on every fetch; `FeedConversation.messages` recursively loads all message trees; `HrmsSiteVisit.tracking_sessions -> points/stops` loads tens of thousands of raw GPS rows; `HrmsAsset` loads full `history`/`maintenance_records`; `Task` has ~16 `lazy="selectin"` rels (`list_recurring_instances`, `check_task_deadlines`, `check_expired_holds`, `bulk_update_tasks` omit `noload`). | Latency spikes & massive DB bandwidth/RAM consumption as history grows past a few thousand rows. |
| **Unbounded upload / download buffering** | **High** | HRMS, CRM, Feed | `expense_routes.py:104`, `leave_routes.py:692`, `crm/import_routes.py:94,129` call `await file.read()` with no cap; `feed/service.py:684` reads up to 15 MB into RAM per GET/Range seek; `quotation_pdf.py:254` calls unbounded `resp.read()`. | **OOM kill risk** on 512 MB–1 GB Render/container instances under just a handful of concurrent uploads/media seeks/PDF builds. |
| **Sync blocking I/O in async event loop** | **High** | CRM | `quotation_pdf.py` runs synchronous `urllib.request.urlopen`, Pillow decode, and ReportLab rendering inside async `get_quotation_pdf`. | One slow image fetch (3s timeout) freezes **every** other HTTP/WS request on that worker. |
| **In-memory WebSocket manager** | **Med-High** | Feed, Tasks, Notifications | `app/events/manager.py` stores `_connections` & `_channel_subscribers` in process memory only. | Works on **1 worker only**; horizontal scaling (>1 replica/worker) silently drops real-time notifications across workers until moved to Redis Pub/Sub. |
| **Unbounded list endpoints** | **Medium** | HRMS, CRM, Tasks | Missing mandatory pagination on `get_regularizations`, `list_site_visits`, `list_site_visit_employees`, `list_assets` (optional), `get_all_calendar` (optional), `list_adjustments`, `list_employee_salaries`, `get_payslips` (admin), `list_leave_plans`, `list_holidays`, `get_lead_timeline`, `get_team_oversight`, `list_salespeople`, `list_recurring_schedules`, `get_workload`/`get_capacity`. | Slow serialization, large JSON payloads, browser stalls, memory spikes. |
| **N+1 query loops** | **Medium** | All 4 | `feed/service.py:list_conversations` (dept lookup per conv); `crm/import_service.py:confirm_import` (per-row engine instantiation inside 5k-row tx); `leads/follow_ups bulk_delete` (per-ID scope rebuild); `tasks/service.py:check_recurring_reminders_and_escalations` (`get_recurring_schedule` per task); `hrms/leave_service.py:evaluate_attendance_based_accrual` (nested loop + mid-loop commit); `hrms/asset_service.py:list_assignments`/`list_maintenance`. | Quadratic DB round-trip growth under bulk operations & cron ticks. |
| **Missing DB indexes & Full Scans** | **Medium** | HRMS, Tasks, CRM, Feed | Live EQP flagged `SCAN` + `USE TEMP B-TREE FOR ORDER BY` on `hrms_attendance`, `hrms_expenses`, `feed_posts`, `tasks`. Metadata scan found `31` unindexed FKs in HRMS, `12` in Tasks, `4` in CRM, `1` in Feed; missing composite indexes on `notifications(user_id, is_read, created_at)` and `(user_id, type, link, created_at)`, `hrms_leave_requests`, `hrms_tracking_points(session_id, recorded_at)`, `tasks(deleted_at, status, due_date)`. | Progressive slowdown once tables exceed 50k–100k rows. |

---

## 4. Database Schema & Financial Precision Summary

| Module | Tables | Missing FK Indexes | True Monetary Columns | Leave-Day / Non-Money `Float` Columns | Key Schema Gaps |
|--------|-------:|-------------------:|-----------------------|---------------------------------------|-----------------|
| **HRMS** | 32 | 31 | **All 18 `Numeric(14, 2)`** ✅ *(expenses, assets, maintenance, payroll)* | 5 token-matched leave cols (`annual_balance`, `accrual_amount`, `amount`, `previous_balance`, `new_balance`) + GPS coords | Missing partial unique index for pending regularizations; missing `deleted_at` filter on `HrmsMonthlyPayroll` queries & `HrmsHoliday` in payroll metrics; `uq_hrms_asset_active_assignment` missing from ORM `__table_args__`. |
| **CRM & Leads** | 19 | 4 | **All `Numeric(14, 2)` / `Numeric(12, 3)` qty / `Numeric(5, 2)` tax** ✅ | None | `crm_sales_quotations` table name check (not `crm_quotations`); `leads`/`follow_ups` bulk-delete IDs uncapped; leading-wildcard `ILIKE` search needs `pg_trgm` GIN verification. |
| **Feed & Notifications** | 11 | 1 | None | None | Missing composite index on `notifications(user_id, is_read, created_at)` and `(user_id, type, link, created_at)`; no index on `Notification.link`. |
| **Enterprise Tasks** | 22 | 12 | None | None | Missing composite `(deleted_at, status, due_date)` and `(deleted_at, status, hold_until)`; `resolve_tasks_departments` uses PG-only `DISTINCT ON` + `ANY(:task_ids)` string array typing. |

---

## 5. Automated Phase 1–3 Baseline & Live Test Snapshot

*(Captured directly from `qa_dashboard/logs/qa_live.jsonl` during initial sweep; live Pytest, Vitest, `tsc --noEmit`, Concurrency Ramp & Soak stats continue updating in `INHYMA_FOUR_MODULE_MASTER_QA_REPORT.md` through `18:45:00 IST`.)*

- **Phase 1 — Code Quality (`CODE_QUALITY`):** Completed — normalized per 1,000 LOC:
  - HRMS: `56.4/100 (D)` (`5.13/kLOC`, `46,024 LOC`)
  - CRM & Leads: `68.8/100 (C)` (`3.67/kLOC`, `40,077 LOC`)
  - Feed & Notifications: `86.1/100 (A-)` (`1.63/kLOC`, `9,260 LOC`)
  - Enterprise Tasks: `68.2/100 (C)` (`3.74/kLOC`, `23,671 LOC`)
  - Largest frontend monoliths flagged: `SetupPage.tsx` (4,569 LOC, 30 `any`), `AttendancePage.tsx` (4,566 LOC, 38 `any`), `LeavePage.tsx` (3,533 LOC, 15 `any`), `SiteVisitPage.tsx` (3,217 LOC, 22 `any`, 5 empty catches), `PayrollPage.tsx` (3,080 LOC), `TasksPage.tsx` (3,057 LOC), `LeadsPage.tsx` (2,942 LOC), `FollowUpsPage.tsx` (2,752 LOC), `TaskDrawer.tsx` (2,699 LOC, 28 `any`), `AssetPage.tsx` (1,925 LOC), `RecurringScheduleModal.tsx` (1,854 LOC), `ExpensesPage.tsx` (1,803 LOC), `CreateTaskModal.tsx` (1,725 LOC).
- **Phase 2 — Database Integrity (`DATABASE`):** Completed — **84 tables** inspected across the 4 modules; **4** `EXPLAIN QUERY PLAN` full-table scans flagged (`hrms_attendance`, `hrms_expenses`, `feed_posts`, `tasks`).
- **Phase 3 — API Security & Negative Probes (`API_SECURITY`):** Completed — **348/348 routes** auth-guarded (`FAIL=0`, `WARN=0`, zero 5xx crashes on anonymous, unprivileged-RBAC, and malformed-UUID probes).
- **Phase 4 — Backend Pytest (`BACKEND_TESTS`):** Actively streaming per-test results live. Early verified suites:
  - `test_attendance_regularization_self_approval.py`: **12/12 PASSED** *(confirms intentional policy allowing authorized HR/admin users to self-approve attendance regularization, while blocking all other modules and unauthorized roles).*
  - `test_crm_follow_up_notifications.py`: **8/8 PASSED**

---

## 6. Verified-Good Controls (HEAD `4729e2b`)

- **HRMS:**
  - `asset.asset_name` naming fixed consistently across `asset_service.py` (no `asset.name` crash).
  - Asset single-active-assignment uses `FOR UPDATE` + savepoint + PG partial unique index `uq_hrms_asset_active_assignment`.
  - Leave self-approval strictly blocked at route & service layers; `pg_advisory_xact_lock` + `FOR UPDATE` + overlap checks active.
  - Expense monetary columns migrated to `Numeric(14, 2)`; `validate_receipt_upload` validates extension, MIME, magic bytes, and Pillow `img.verify()`; HMAC-signed private download endpoint active.
  - Payroll batch `calculate`, `approve`, `reopen` use `FOR UPDATE`; `approve_monthly_payroll` blocks approving a batch containing approver's own payslip (`payroll_service.py:1435-1441`).
  - Attendance punch-in/out validate finite non-`(0,0)` coords, accuracy `<= 100m`, freshness (`60s`/`10s`), and advisory locking.
  - Site visit `start_tracking` enforces `uq_hrms_tracking_sessions_active_employee`; `record_tracking_points` caps batch at 500 and deduplicates retries.
- **CRM / Leads / Follow-Ups:**
  - Classic `leads/service.py` and `follow_ups/service.py` no longer call the dead `_is_manager_or_admin` methods; delegation goes through `CrmLeadService.get_actor_role_and_scope`.
  - Soft-delete `deleted_at.is_(None)` enforced across core list/get/quotation queries.
  - CSV duplicate privacy masking (`matched_lead_code`, `company_id`, etc.) works in both `preview_import` and `confirm_import` for `CRM_DUPLICATE` rows.
  - Quotation status transitions guarded under `FOR UPDATE`; deadlocks prevented via sorted `pg_advisory_xact_lock` in CSV imports.
- **Feed & Notifications:**
  - Comment delete permission parity aligned (`_can_actor_delete_comment` vs `comment.can_delete` in `FeedPostCard.tsx`).
  - Parent-post visibility enforced on comments, reactions, reads, and media downloads.
  - `feed/service.py:_batch_create_notifications` commits DB **before** publishing WebSocket events.
  - `feed/routes.py` uses bounded `max_bytes + 1` reads + CSP `sandbox` + `nosniff` headers.
  - `GET /notifications` envelope compatible with `NotificationBell`; `POST /notifications/{id}/read` scopes by `user_id`.
  - WebSocket user-channel subscription enforces `is_user_channel(channel, current_user.id)`.
- **Enterprise Tasks:**
  - `PATCH /tasks/{id}` blocks direct assignee edits, direct `approval_status` edits, retired `PENDING_APPROVAL` transitions, validates optimistic `version`, `hold_reason`, and blocking dependencies.
  - Recurring task worker uses PgBouncer-safe `pg_try_advisory_xact_lock`, deterministic lock ordering, savepoints, and partial unique index `uq_tasks_recurring_schedule_period`.
  - `tasks/routes.py:145` bounds file reads to `10 MB + 1`.

---

## 7. Complete Prioritized Defect & Remediation Register (Verified on `4729e2b`)

### P1 — Critical Security, Crash & Workflow Blockers (11 Total)

| ID | Module | Defect | Exact Location | Reproduction / Impact | Minimal Remediation |
|----|--------|--------|----------------|-----------------------|---------------------|
| **CRM-P1-01** | CRM | **SSRF, Path Traversal (LFR) & Event-Loop Blocking in Quotation PDF** | `crm/quotation_pdf.py:214-272, 382-427`, `crm/quotation_service.py:622,736` | `selected_image_url` accepts arbitrary `http(s)` URLs (`urlopen().read()` with no host/IP block or size cap) and `../` relative paths; sync I/O blocks event loop. | Allowlist `photo:<int>` or trusted prefixes/CDN; block private/loopback/link-local IPs & check redirects; enforce `os.path.realpath` containment; cap bytes (5 MB); run via `asyncio.to_thread`. |
| **CRM-P1-02** | CRM | **ReportLab XML/Markup Injection & HTTP 500 Crash** | `crm/quotation_pdf.py:669-715, 755-825, 960, 1055-1067` | Unescaped org branding, customer name/address, `uom`, `notes`, `terms` interpolated into `Paragraph(...)`. `&`/`<` crashes PDF generation (500); XML tags parsed. | Escape every dynamic string via `xml_escape(...)` (and quote attributes) before wrapping in ReportLab markup. |
| **CRM-P1-03** | CRM | **Post-Reassignment IDOR & `crm.leads.view` Write Gate (Classic Leads/Follow-Ups)** | `leads/service.py:206-218`, `follow_ups/service.py:192-202`, `leads/routes.py:120,145`, `follow_ups/routes.py:138,186` | Former creator/manager retains `GET`/`PUT`/`DELETE` access after reassignment; create/update routes allow read-only `crm.leads.view`. | Match repo query: check `created_by_user_id` **only when `owner_user_id is None`**; require create/update/manage perms on mutating routes. |
| **CRM-P1-04** | CRM | **Fail-Open Explicit Deny Lookup & Inverted Distribution Scope** | `crm/dependencies.py:117`, `crm/service.py:1001` | `except Exception: pass` discards `UserPermission(is_granted=False)` denies; non-manager with `crm.distribution.manage` gets global scope while manager with 1 report gets team-only scope. | Fail closed on DB errors in `load_explicit_crm_denies`; align explicit global distribution permission logic regardless of direct reports. |
| **CRM-P1-05** | CRM | **Overbroad CRM Manager Scoping via `crm.leads.manage`** | `crm/lead_service.py:265-288, 308` | Users with `crm.leads.manage` and no `DepartmentLeadershipAssignment` inherit all members of their roles plus all `sales`/`salesperson` roles; `get_actor_managed_departments` skips `effective_from`/`effective_to`. | Scope strictly via `DepartmentLeadershipAssignment` + `User.manager_id`; align effective date filters. |
| **HRMS-P1-01** | HRMS | **`evaluate_attendance_based_accrual` `AttributeError` Crash** | `hrms/leave_service.py:2551-2553`, `hrms/models.py:409-424` | Accesses non-existent `raw_bal.accrued` (model has `allocated/consumed/adjusted/available`) -> HTTP 500. | Lock `raw_bal` (`FOR UPDATE`), increment `adjusted`, call `recompute_available()`, set `source="ACCRUAL"` + `effective_date`. |
| **HRMS-P1-02** | HRMS | **Username-Prefix Escalation (`startswith("admin")`)** | `hrms/leave_service.py:1965-1990, 2125-2150`, `hrms/attendance_service.py:1555-1620` | Any user named `admin_intern` or `admin2` bypasses leave policies, cancels others' approved leaves, and adjusts balances; legacy role substring `"manager"` persists in `attendance_service`. | Delete username & role-substring checks; delegate solely to `hrms/rbac.py`. |
| **HRMS-P1-03** | HRMS | **Unbounded `file.read()` Upload DoS & Weak Leave Attachment Validation** | `hrms/expense_routes.py:104`, `hrms/leave_routes.py:692-700` | Full body buffered into RAM before size checks; leave upload allows 50 MB without magic-byte/MIME/script checks and has no download route. | Read `max_bytes + 1` and fail fast; validate leave uploads with magic-byte/MIME/content checks; add authorized download endpoint. |
| **TASK-P1-01** | Tasks | **`bulk_action` (`STATUS -> DONE`) Bypass & Transaction Poisoning** | `tasks/service.py:3323-3410`, `tasks/repository.py:2133-2193` | Skips blocker dependencies, approval checks, `lock_task_row`, `version`, and `begin_nested()` savepoints; unknown `action` returns success; `DELETE` omits `deleted_by`. | Allowlist `action`; reuse `update_task` dependency/approval guards under lock; wrap each item in `begin_nested()`; set `deleted_by`. |
| **TASK-P1-02** | Tasks | **`PATCH /tasks/{id}` Bypasses Recurring Task `approval_status == PENDING_APPROVAL`** | `tasks/service.py:1351-1357, 4469-4471` | Generated recurring tasks have `status=TODO` & `approval_status=PENDING_APPROVAL`, so assignee completes via PATCH directly while `action_approval` rejects them. | Check both `task.status` and `task.approval_status`; align `generate_recurring_tasks` with active `REVIEW` workflow. |
| **SEC-P1-03** | Tasks & HRMS | **Arbitrary `file_url`/`audio_url`/`receipt_url` & Cross-Record `TaskSubtaskAttachment` Deletion** | `tasks/routes.py:140-160, 758, 780, 815`, `tasks/service.py:1981-1996, 2098-2113`, `hrms/expense_service.py:244,271,464`, `hrms/leave_service.py:1889` | Accepts arbitrary external/`javascript:` URLs; deleting task attachment/voice note omits `TaskSubtaskAttachment` from `is_shared`, letting attacker delete another user's subtask file; `/tasks/upload-file` lacks magic-byte check. | Validate URLs against server-issued prefixes/upload tokens; include `TaskSubtaskAttachment` in `is_shared`; add magic-byte validation + authorized task media route. |

### P2 — Medium-High Security, Integrity & Reliability Defects

| ID | Module | Defect | Location | Remediation |
|----|--------|--------|----------|-------------|
| **CRM-P2-01** | CRM | Salesperson CSV self-import flips admin-disabled `CrmSalespersonConfig.is_eligible`/`is_active` back to `True`; solo manager misclassified | `crm/import_service.py:936-960` | Never mutate global eligibility during self-import; pass explicit role type. |
| **CRM-P2-02** | CRM | Unbounded `await file.read()` on CSV import `/preview` & `/confirm` | `crm/import_routes.py:94, 129` | Read `MAX_CSV_FILE_SIZE_BYTES + 1` and reject early. |
| **CRM-P2-03** | CRM/Notif | Pre-commit WS `NOTIFICATION_RECEIVED` broadcast from `NotificationService.notify_user` | `notifications/service.py:41-64`, `crm/notifications.py:92-103`, `tasks/service.py:1170,1190,4542+` | Buffer WS events and publish strictly after durable `session.commit()`. |
| **CRM-P2-04** | CRM | Untrusted `X-Forwarded-Host`/`Proto` injection in PDF specification links | `crm/quotation_routes.py:342-344`, `crm/quotation_service.py:1563-1567` | Require `settings.BACKEND_URL` or validate against explicit origin allowlist. |
| **CRM-P2-05** | CRM | `PATCH /crm/quotations/{id}` silently reopens terminal `accepted`/`cancelled` quotes as `draft` | `crm/quotation_service.py:1102-1104` | Reject edits to terminal statuses with `ConflictException`. |
| **CRM-P2-06** | CRM | `update_follow_up` lacks `FOR UPDATE` and mutates completed/cancelled follow-ups & linked Tasks | `crm/lead_service.py:1963-2031` | Add `.with_for_update()` and block edits on terminal follow-ups. |
| **CRM-P2-07** | CRM | Hardcoded `actor.username == "admin"` privilege checks | `crm/dependencies.py:161`, `crm/service.py:944`, `crm/import_service.py:260`, `leads/service.py:41,72`, `follow_ups/service.py:41,66`, `events/routes.py:87` | Remove username checks; use `is_super_admin` + RBAC permissions only. |
| **CRM-P2-08** | CRM | Class-level mutable `NumberedCanvas.current_company_name` / `current_quotation_number` race | `crm/quotation_pdf.py:93-94, 123, 131, 658` | Pass metadata per call via factory closure. |
| **FEED-P2-01** | Feed | `FeedDirectMessages.tsx`: 12s deep-link error toast loop, hidden-tab read polling, >100-msg truncation, duplicate send append | `frontend/src/pages/feed/FeedDirectMessages.tsx:174-219, 241, 278, 443` | Fix ref guard; skip poll when hidden; paginate latest messages; dedupe by `id`. |
| **FEED-P2-02** | Feed | Unpublish/Archive leaves plaintext title/snippet in `notifications`; `ARCHIVED` posts hidden from author | `feed/service.py:1319, 1477-1544` | Redact notifications whenever leaving `PUBLISHED`; expose `ARCHIVED` to author or block transition. |
| **FEED-P2-03** | Feed | Unescaped SQL `LIKE` in comment-deletion notification redaction | `feed/service.py:1951` | Use `autoescape=True` and store `comment_id` in notification metadata. |
| **HRMS-P2-01** | HRMS | Direct attendance regularization stamps `reviewed_by = employee_id` instead of `actor_id` | `hrms/attendance_service.py:1406, 1418, 1446` | Stamp `actor_id` and look up actor name. |
| **HRMS-P2-02** | HRMS | `edit_payroll_item` lacks `FOR UPDATE`, drops bonuses & manual deductions, accepts negative/inf values | `hrms/payroll_service.py:1259-1390`, `hrms/schemas.py:1703-1707` | Lock parent+item; preserve `additions_breakdown` & manual deductions; validate finite `>= 0`. |
| **HRMS-P2-03** | HRMS | Payroll maker-checker gap (`processed_by != admin_id`), soft-deleted holidays included, invalid month `"2026-13"` -> 500 | `hrms/payroll_service.py:659-665, 1406-1441`, `hrms/payroll_routes.py:235-248` | Add dual-control check, `HrmsHoliday.deleted_at.is_(None)`, validate `1 <= month <= 12`. |
| **HRMS-P2-04** | HRMS | HR `own_view` IDOR on site-visit evidence endpoints; `start_tracking` accepts foreign `site_visit_id` | `hrms/site_visit_routes.py:118-127, 410-425`, `hrms/site_visit_service.py:1091` | Enforce explicit site-visit scope; verify `site_visit_id` ownership. |
| **HRMS-P2-05** | HRMS | Multiple simultaneous `CHECKED_IN` visits allowed; `visit_date` unchecked; missing `actor_id` | `hrms/site_visit_service.py:822-985` | Per-employee advisory lock for active visit; validate `visit_date`; record `actor_id`. |
| **HRMS-P2-06** | HRMS | Cross-year leave pending sum & balance deduction bug | `hrms/leave_service.py:1863-1869, 2243-2246` | Filter pending sum by year; split/block cross-year requests. |
| **HRMS-P2-07** | HRMS | Regularization lacks advisory lock, holiday ignores branch/dept, `punch_out` lacks `FOR UPDATE`, optional `gps_timestamp`, `ADJUST_LEAVE` ignores deleted/inactive leave type | `hrms/attendance_service.py:860-910, 1287, 1311-1325, 1345-1435, 1796, 2299` | Add locks, scope holidays, catch `ValueError` -> 400, require `gps_timestamp`, validate leave type. |
| **HRMS-P2-08** | HRMS | Hardcoded fallback HMAC receipt signing secret | `common/storage.py:189-195` | Fail closed when `JWT_SECRET_KEY` empty; derive dedicated HMAC subkey. |
| **TASK-P2-01** | Tasks | `POST /tasks/check-holds` unrestricted & broadcasts task details on global WS channel | `tasks/routes.py:1037-1046`, `tasks/service.py:1531-1565` | Restrict to `task.manage`/super-admin; send to participant `user_channel`s only; return `notified_count`. |

### P3 / P4 — Notable Lower-Severity & Hygiene Items
- **HRMS:** `float('inf')` passes Pydantic `gt=0`/`ge=0` money schemas (`allow_inf_nan=False` / `Decimal` needed); missing `with_for_update()` on `asset_service.return_asset` & `move_branch`; `start_tracking` checks `lat`/`lng` keys but reads `latitude`/`longitude`; silent `except Exception: pass` in `process_stationary_stops`; `GET /hrms/attendance/assigned-office` mutates DB on GET; `payroll_service` omits `deleted_at.is_(None)` on `HrmsMonthlyPayroll`; maintenance `cost` visible to assigned employee.
- **CRM:** `FILE_DUPLICATE` rows leak company resolution metadata in `preview_import`; missing `sanitize_formula_text` on `clean_batch_name` & share activity; round-robin cursor advances before locked capacity check; `_format_currency` hardcodes `"Rs. "` in PDF; `create_stage` `+1000` shift collision; `CrmSalesQuotationUpdate.currency` missing `max_length=10`; `Company.deleted_at` unchecked in `create_quotation`; `allotted_to` clear leaves `owner_user_id` stale; dead `_is_manager_or_admin` methods remain in `leads/service.py` & `follow_ups/service.py`.
- **Feed & Notif:** Non-voice uploads lack magic-byte check & XSS scan only checks first 4 KB; default `inline` disposition on non-media types; `AppShell.tsx` bell poll race & unbounded `seenNotifIdsRef`; unused `FeedPostListResponse.pages?` & `Conversation.last_message?`.
- **Tasks:** `create_task` subtask notifications skip singular `assignee_id`; `duplicate_task` skips `_validate_eligible_active_users`; leaving `ON_HOLD` keeps stale `hold_reason`/`hold_until`; recurring schedule date/negative lead validation missing; `resolve_tasks_departments` PG-only SQL; `_assert_can_view_task` return value ignored in mutating calls; `date.today()` vs IST timezone mismatch.
- **Policy Note (Verified by Test):** `hrms/rbac.py:770-792` permits authorized HR/admin users to self-approve *attendance regularizations*. Live pytest `test_attendance_regularization_self_approval.py` (12/12 passed) proves this is **currently intended policy**, while Leave/Expenses/Payroll self-approval remain strictly blocked. Confirm with compliance if dual-control is desired later.

---

## 8. Prioritized Remediation Roadmap

1. **Immediate (Before Production Release — P1 Blockers):**
   - Fix **CRM-P1-01** (`quotation_pdf.py` SSRF/LFR/async), **CRM-P1-02** (ReportLab `xml_escape`), **CRM-P1-03** (classic leads/follow-ups IDOR + write perms), **CRM-P1-04** (fail-closed deny lookup & distribution scope), **CRM-P1-05** (`crm.leads.manage` scoping).
   - Fix **HRMS-P1-01** (`raw_bal.accrued` crash), **HRMS-P1-02** (`startswith("admin")` escalation), **HRMS-P1-03** (bounded uploads + leave attachment validation).
   - Fix **TASK-P1-01** (`bulk_action` validation + savepoints), **TASK-P1-02** (recurring `approval_status` bypass), **SEC-P1-03** (`file_url` validation + `TaskSubtaskAttachment` `is_shared`).
2. **Wave 2 (Reliability, Integrity & OOM Protection — P2):**
   - Move WS notification dispatch strictly post-commit across `notifications/service.py`, `crm/notifications.py`, and `tasks/service.py`.
   - Bound CSV import reads (`import_routes.py`) and stream Feed media downloads (`feed/service.py:684`).
   - Fix `FeedDirectMessages.tsx` deep-link loop / >100-msg truncation, `update_follow_up` locking, quotation terminal-state guards, `edit_payroll_item` locking/bonus preservation, `regularization` `actor_id` stamping, and `NumberedCanvas` thread safety.
3. **Wave 3 (Production Scale & Performance):**
   - Switch `lazy="selectin"` collections in `feed/models.py`, `notifications/models.py`, `hrms/models.py`, and `tasks/models.py` to explicit opt-in loading (`noload` / `selectinload`).
   - Add missing composite & FK indexes flagged in Section 4 (Alembic migration).
   - Introduce mandatory pagination caps on all unbounded admin/list routes and batch N+1 loops.
   - Add Redis Pub/Sub backing for `app/events/manager.py` before running >1 worker/replica.
   - Execute full PostgreSQL 18 staging load test + real-device GPS accuracy verification.

---

*Consolidated by Antigravity Senior QA Audit on `2026-12-23`. Automated live telemetry continues streaming at `http://127.0.0.1:8799` with rolling snapshots written to `INHYMA_FOUR_MODULE_MASTER_QA_REPORT.md` until `18:45:00 IST`.*
