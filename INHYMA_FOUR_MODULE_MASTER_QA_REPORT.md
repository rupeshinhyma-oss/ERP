# Inhyma ERP — Four-Module Master QA, Security, Code Quality, DB & Stress Report

> **Status:** FINAL LOCKED REPORT  
> **Generated:** 2026-12-23 18:45:00 IST  
> **Mission Window:** 2026-12-23 11:16 IST → 2026-12-23 18:45 IST  
> **Isolation Mode:** `SQLite in-memory (live DB strictly blocked)` (no production/Supabase DB touched)  
> **Composite Production Score:** **84.9/100 (B+)**

---

## 1. Executive Production-Readiness Scorecard

| Module | Functionality | API & Security | Code Quality | Database | Stress Load | Overall | Grade | Stress Verdict | Status |
|--------|--------------|----------------|--------------|----------|-------------|---------|-------|----------------|--------|
| **HRMS** | 90.6 | 100.0 | 56.4 | 66.2 | 83.7 | **82.8** | B+ | READY WITH CAVEATS | **PASS WITH OBSERVATIONS** |
| **CRM & Leads** | 98.1 | 100.0 | 68.8 | 96.4 | 56.0 | **85.5** | A- | AT RISK | **PASS** |
| **Feed & Notifications** | 93.4 | 100.0 | 86.1 | 98.8 | 56.0 | **87.3** | A- | AT RISK | **PASS** |
| **Enterprise Tasks** | 92.8 | 100.0 | 68.2 | 90.0 | 60.2 | **84.0** | B+ | AT RISK | **PASS WITH OBSERVATIONS** |

### Telemetry Totals
- **Automated Tests Executed:** `742` (`648` passed, `52` failed, `42` skipped)
- **TypeScript (`tsc --noEmit`):** `PASS` (`0` errors, `16248.3 ms`)
- **Routes Discovered & Probed:** `348` / `348`
- **Database Tables Inspected:** `84`
- **Total HTTP Probes + Stress Requests:** `202160` (`0` errors)
- **Findings Register:** `253` total (`P0`: 0, `P1`: 15, `P2`: 137, `P3`: 101, `P4`: 0)
- **Python Heap Memory (`tracemalloc`):** baseline `0.22 MB` → current `56.26 MB` (peak `63.67 MB`)

> **Methodology Honesty Note:** In-process ASGI + SQLite load testing accurately measures FastAPI routing, Auth/RBAC middleware, Pydantic validation, SQLAlchemy ORM overhead, and memory drift. **It does NOT replace staging PostgreSQL 18 multi-worker concurrency tests** (connection pooler contention, row-lock races, TLS/network latency, real GPS hardware accuracy).

---

## 2. Will It Handle Production Load? — Stress Ramp Benchmark

| Stage | Concurrency | Requests | RPS | p50 (ms) | p95 (ms) | p99 (ms) | Max (ms) | Error % | Heap (MB) |
|-------|-------------|----------|-----|----------|----------|----------|----------|---------|-----------|
| RAMP-C1 | C=1 | 18 | 9.07 | 86.66 | 215.65 | 255.55 | 265.52 | 0.0% | 31.79 |
| RAMP-C5 | C=5 | 27 | 17.43 | 265.92 | 540.64 | 616.98 | 639.34 | 0.0% | 32.18 |
| RAMP-C10 | C=10 | 36 | 29.4 | 260.65 | 552.36 | 613.02 | 639.9 | 0.0% | 32.4 |
| RAMP-C25 | C=25 | 45 | 22.27 | 667.07 | 1796.66 | 1825.11 | 1838.05 | 0.0% | 32.99 |
| RAMP-C50 | C=50 | 54 | 30.67 | 1420.36 | 1654.92 | 1693.67 | 1708.51 | 0.0% | 33.75 |

### Endurance Soak Summary
- **Epochs Completed:** `11192`
- **Sustained RPS:** avg `50.15`, min `3.27`, max `98.83`
- **p95 Latency (ms):** avg `397.76`, max `4019.61`
- **Max Error Rate:** `0.0%`

---

## 3. Database Schema & Query Plan Audit

| Module | Table | Cols | FKs | Indexes | Missing FK Indexes | Float Money Cols | Soft Delete | Version |
|--------|-------|------|-----|---------|--------------------|------------------|-------------|---------|
| CRM & Leads | `crm_activities` | 9 | 2 | 4 | — | — | No | No |
| CRM & Leads | `crm_assignment_configs` | 8 | 0 | 0 | — | — | No | No |
| CRM & Leads | `crm_assignment_history` | 9 | 5 | 7 | — | — | No | No |
| CRM & Leads | `crm_follow_ups` | 14 | 4 | 6 | — | — | Yes | Yes |
| CRM & Leads | `crm_import_batches` | 13 | 2 | 3 | — | — | No | No |
| CRM & Leads | `crm_lead_products` | 7 | 3 | 2 | created_by | — | No | No |
| CRM & Leads | `crm_leads` | 30 | 5 | 17 | — | — | Yes | Yes |
| CRM & Leads | `crm_pipeline_stages` | 11 | 1 | 1 | — | — | Yes | Yes |
| CRM & Leads | `crm_pipelines` | 10 | 1 | 5 | — | — | Yes | Yes |
| CRM & Leads | `crm_quotation_items` | 22 | 2 | 2 | — | — | No | No |
| CRM & Leads | `crm_quotation_versions` | 8 | 2 | 1 | created_by | — | No | Yes |
| CRM & Leads | `crm_round_robin_cursors` | 5 | 1 | 1 | last_assigned_user_id | — | No | No |
| CRM & Leads | `crm_sales_quotations` | 27 | 4 | 6 | updated_by | — | Yes | Yes |
| CRM & Leads | `crm_salesperson_configs` | 9 | 1 | 3 | — | — | No | No |
| CRM & Leads | `crm_salesperson_territories` | 5 | 2 | 2 | — | — | No | No |
| CRM & Leads | `crm_stage_history` | 7 | 4 | 5 | — | — | No | No |
| Feed & Notifications | `feed_conversation_participants` | 6 | 2 | 3 | — | — | No | No |
| Feed & Notifications | `feed_conversations` | 9 | 3 | 4 | last_message_sender_id | — | Yes | No |
| Feed & Notifications | `feed_direct_messages` | 7 | 2 | 4 | — | — | Yes | No |
| Feed & Notifications | `feed_media` | 14 | 3 | 8 | — | — | Yes | No |
| Feed & Notifications | `feed_post_comments` | 7 | 2 | 3 | — | — | Yes | No |
| Feed & Notifications | `feed_post_departments` | 4 | 2 | 3 | — | — | No | No |
| Feed & Notifications | `feed_post_reactions` | 5 | 2 | 3 | — | — | No | No |
| Feed & Notifications | `feed_post_reads` | 4 | 2 | 3 | — | — | No | No |
| Feed & Notifications | `feed_post_recipients` | 5 | 2 | 4 | — | — | No | No |
| Feed & Notifications | `feed_posts` | 10 | 1 | 6 | — | — | Yes | No |
| CRM & Leads | `follow_ups` | 35 | 2 | 21 | — | — | Yes | Yes |
| HRMS | `hrms_asset_assignments` | 15 | 4 | 5 | assigned_by, returned_by | — | No | No |
| HRMS | `hrms_asset_history` | 10 | 3 | 2 | user_id, performed_by | — | No | No |
| HRMS | `hrms_asset_maintenance` | 14 | 3 | 3 | created_by, updated_by | — | No | No |
| HRMS | `hrms_assets` | 23 | 4 | 7 | created_by, updated_by | — | Yes | Yes |
| HRMS | `hrms_attendance` | 23 | 2 | 6 | — | — | No | Yes |
| HRMS | `hrms_attendance_policies` | 35 | 0 | 0 | — | — | No | No |
| HRMS | `hrms_attendance_regularizations` | 19 | 3 | 4 | reviewed_by | — | No | Yes |
| HRMS | `hrms_employee_leave_balances` | 10 | 2 | 3 | — | — | No | No |
| HRMS | `hrms_employee_locations` | 7 | 3 | 3 | assigned_by | — | No | No |
| HRMS | `hrms_employee_salaries` | 14 | 3 | 3 | created_by, updated_by | — | Yes | Yes |
| HRMS | `hrms_expense_categories` | 9 | 0 | 2 | — | — | Yes | Yes |
| HRMS | `hrms_expense_settings` | 10 | 0 | 0 | — | — | No | No |
| HRMS | `hrms_expenses` | 23 | 4 | 6 | reviewed_by, reimbursed_by | — | Yes | Yes |
| HRMS | `hrms_geofence_violations` | 16 | 4 | 6 | — | — | No | No |
| HRMS | `hrms_holidays` | 13 | 2 | 3 | created_by, updated_by | — | Yes | Yes |
| HRMS | `hrms_leave_adjustments` | 14 | 3 | 2 | adjusted_by | amount, previous_balance, new_balance | No | No |
| HRMS | `hrms_leave_plan_types` | 5 | 2 | 2 | — | — | No | No |
| HRMS | `hrms_leave_plans` | 13 | 2 | 2 | created_by, updated_by | — | Yes | Yes |
| HRMS | `hrms_leave_requests` | 16 | 5 | 6 | created_by, updated_by, approved_by | — | No | No |
| HRMS | `hrms_leave_types` | 35 | 0 | 2 | — | annual_balance, accrual_amount | Yes | Yes |
| HRMS | `hrms_location_assignment_history` | 9 | 3 | 3 | performed_by | — | No | No |
| HRMS | `hrms_locations` | 13 | 0 | 2 | — | — | Yes | Yes |
| HRMS | `hrms_monthly_payroll_items` | 24 | 3 | 3 | salary_id | — | No | No |
| HRMS | `hrms_monthly_payrolls` | 21 | 2 | 4 | processed_by, approved_by | — | Yes | Yes |
| HRMS | `hrms_payroll_adjustments` | 10 | 2 | 2 | created_by | — | No | No |
| HRMS | `hrms_payroll_components` | 16 | 0 | 3 | — | — | Yes | Yes |
| HRMS | `hrms_site_visit_checkins` | 11 | 2 | 3 | — | — | No | No |
| HRMS | `hrms_site_visits` | 26 | 2 | 4 | created_by | — | Yes | Yes |
| HRMS | `hrms_tracking_points` | 9 | 2 | 3 | — | — | No | No |
| HRMS | `hrms_tracking_sessions` | 20 | 2 | 5 | — | — | No | Yes |
| HRMS | `hrms_tracking_settings` | 14 | 2 | 1 | updated_by | — | No | Yes |
| HRMS | `hrms_tracking_stops` | 15 | 4 | 3 | start_point_id, end_point_id | — | No | Yes |
| CRM & Leads | `lead_sources` | 7 | 0 | 1 | — | — | Yes | Yes |
| CRM & Leads | `leads` | 28 | 2 | 12 | — | — | Yes | Yes |
| Feed & Notifications | `notifications` | 9 | 1 | 3 | — | — | No | No |
| Enterprise Tasks | `task_assignees` | 6 | 2 | 2 | — | — | No | No |
| Enterprise Tasks | `task_assignment_history` | 11 | 6 | 7 | assigned_by, unassigned_by, reassigned_to_user_id | — | No | No |
| Enterprise Tasks | `task_attachments` | 9 | 2 | 2 | — | — | No | No |
| Enterprise Tasks | `task_comment_attachments` | 8 | 1 | 1 | — | — | No | No |
| Enterprise Tasks | `task_comments` | 7 | 2 | 2 | — | — | No | No |
| Enterprise Tasks | `task_dependencies` | 6 | 3 | 2 | created_by | — | No | No |
| Enterprise Tasks | `task_escalation_comments` | 7 | 2 | 2 | — | — | No | No |
| Enterprise Tasks | `task_escalations` | 9 | 3 | 3 | — | — | No | No |
| Enterprise Tasks | `task_label_links` | 4 | 2 | 2 | — | — | No | No |
| Enterprise Tasks | `task_labels` | 7 | 1 | 1 | created_by | — | No | No |
| Enterprise Tasks | `task_mentions` | 7 | 4 | 2 | comment_id, mentioned_by | — | No | No |
| Enterprise Tasks | `task_reactions` | 6 | 3 | 3 | — | — | No | No |
| Enterprise Tasks | `task_recurring_schedules` | 26 | 4 | 8 | deleted_by | — | Yes | No |
| Enterprise Tasks | `task_saved_filters` | 7 | 1 | 1 | — | — | No | No |
| Enterprise Tasks | `task_sprints` | 9 | 1 | 1 | created_by | — | No | No |
| Enterprise Tasks | `task_subtask_assignees` | 5 | 2 | 2 | — | — | No | No |
| Enterprise Tasks | `task_subtask_attachments` | 9 | 2 | 2 | — | — | No | No |
| Enterprise Tasks | `task_subtask_comments` | 7 | 2 | 2 | — | — | No | No |
| Enterprise Tasks | `task_subtasks` | 13 | 2 | 3 | — | — | No | No |
| Enterprise Tasks | `task_templates` | 12 | 1 | 0 | created_by | — | No | No |
| Enterprise Tasks | `task_voice_notes` | 10 | 4 | 3 | uploaded_by | — | No | No |
| Enterprise Tasks | `tasks` | 24 | 6 | 15 | deleted_by | — | Yes | Yes |

### SQLite `EXPLAIN QUERY PLAN` Sample
| Module | Scan Type | Query | Plan |
|--------|-----------|-------|------|
| HRMS | **FULL SCAN** | `SELECT id, status FROM hrms_attendance ORDER BY created_at DESC LIMIT 50` | `4 | 0 | 216 | SCAN hrms_attendance ; 17 | 0 | 0 | USE TEMP B-TREE FOR ORDER BY` |
| HRMS | **INDEXED** | `SELECT id, status FROM hrms_leave_requests WHERE status = 'pending' LIMIT 50` | `4 | 0 | 61 | SEARCH hrms_leave_requests USING INDEX ix_hrms_leave_requests_status (status=?)` |
| HRMS | **FULL SCAN** | `SELECT id, amount FROM hrms_expenses WHERE deleted_at IS NULL LIMIT 50` | `3 | 0 | 216 | SCAN hrms_expenses` |
| CRM & Leads | **INDEXED** | `SELECT id, status FROM crm_leads WHERE deleted_at IS NULL ORDER BY created_at DESC LIMIT 50` | `5 | 0 | 222 | SCAN crm_leads USING INDEX ix_crm_leads_created_at` |
| CRM & Leads | **INDEXED** | `SELECT id FROM crm_quotations WHERE deleted_at IS NULL LIMIT 50` | `N/A ((sqlite3.OperationalError) no such table: crm_quotations
[SQL: EXPLAIN QUERY PLAN SELECT id FROM crm_quotations WHE` |
| Feed & Notifications | **FULL SCAN** | `SELECT id FROM feed_posts WHERE deleted_at IS NULL ORDER BY created_at DESC LIMIT 30` | `4 | 0 | 216 | SCAN feed_posts ; 18 | 0 | 0 | USE TEMP B-TREE FOR ORDER BY` |
| Feed & Notifications | **INDEXED** | `SELECT id, is_read FROM notifications WHERE is_read = 0 LIMIT 50` | `4 | 0 | 60 | SEARCH notifications USING INDEX ix_notifications_is_read (is_read=?)` |
| Enterprise Tasks | **FULL SCAN** | `SELECT id, status FROM tasks WHERE deleted_at IS NULL ORDER BY created_at DESC LIMIT 50` | `4 | 0 | 216 | SCAN tasks ; 19 | 0 | 0 | USE TEMP B-TREE FOR ORDER BY` |

---

## 4. Module-Wise Detailed Test & Route Summary

### 4.1 HRMS
- **Files Scanned:** `22` Python, `7` TS/TSX (`46024` total LOC)
- **Routes:** `162/162` auth-guarded (`0` probe failures)
- **Backend Pytest:** `166` passed, `33` failed, `5` skipped
- **Frontend Vitest:** `152` passed, `0` failed, `0` skipped
- **Stress Stats:** RPS `8.49`, p50 `196.88ms`, p95 `223.01ms`, p99 `223.6ms`, error `0.0%` → **READY WITH CAVEATS**

| Kind | Suite | Passed | Failed | Skipped | Duration (ms) |
|------|-------|--------|--------|---------|---------------|
| backend | `test_hrms_batch1_security.py` | 24 | 0 | 0 | 33596.4 |
| backend | `test_hrms_batch2_security.py` | 19 | 0 | 0 | 37444.9 |
| backend | `test_hrms_batch3_integrity.py` | 24 | 1 | 0 | 25898.3 |
| backend | `test_hrms_crm_tasks_notifications_comprehensive.py` | 12 | 0 | 0 | 31831.9 |
| backend | `test_hrms_employee_locations.py` | 11 | 0 | 0 | 33122.0 |
| backend | `test_hrms_final_gps_and_tracking_validation_pg18.py` | 0 | 0 | 5 | 24896.7 |
| backend | `test_hrms_gps_accuracy_attendance.py` | 17 | 0 | 0 | 19504.9 |
| backend | `test_hrms_leave_overlap_remediation.py` | 0 | 3 | 0 | 37884.7 |
| backend | `test_hrms_notifications.py` | 12 | 0 | 0 | 12560.7 |
| backend | `test_hrms_permission_redesign_pg18.py` | 10 | 1 | 0 | 54539.5 |
| backend | `test_hrms_site_visit_gps_proximity.py` | 16 | 0 | 0 | 12071.5 |
| backend | `test_hrms_site_visit_lifecycle.py` | 8 | 0 | 0 | 12613.2 |
| backend | `test_hrms_wave1_p0_remediation_pg18.py` | 1 | 6 | 0 | 45990.9 |
| backend | `test_hrms_wave2_p1_remediation_pg18.py` | 0 | 6 | 0 | 34457.5 |
| backend | `test_hrms_wave3_p2_p3_remediation_pg18.py` | 0 | 11 | 0 | 11617.1 |
| backend | `test_tracking_and_export_acceptance.py` | 0 | 5 | 0 | 175482.2 |
| frontend | `HrmsAssetManagement.test.tsx` | 9 | 0 | 0 | 9930.0 |
| frontend | `HrmsAttendanceCalendar.test.tsx` | 10 | 0 | 0 | 45983.3 |
| frontend | `HrmsAttendanceCalendarSwitching.test.tsx` | 5 | 0 | 0 | 9006.1 |
| frontend | `HrmsAttendanceGeolocationSecurity.test.tsx` | 4 | 0 | 0 | 10369.9 |
| frontend | `HrmsAttendanceGpsAccuracyAndMultiLocation.test.tsx` | 5 | 0 | 0 | 9322.7 |
| frontend | `HrmsDay35PolicyEngine.test.tsx` | 3 | 0 | 0 | 6914.5 |
| frontend | `HrmsDay36AbsentRegularization.test.tsx` | 2 | 0 | 0 | 2166.1 |
| frontend | `HrmsEmployeeLocationAssignment.test.tsx` | 5 | 0 | 0 | 10932.4 |
| frontend | `HrmsExpensesPhase2.test.tsx` | 12 | 0 | 0 | 13350.6 |
| frontend | `HrmsFinalGpsGoogleMapsValidation.test.tsx` | 4 | 0 | 0 | 3170.3 |
| frontend | `HrmsLeavePhase1.test.tsx` | 5 | 0 | 0 | 4514.7 |
| frontend | `HrmsLeavePhase2.test.tsx` | 6 | 0 | 0 | 8108.8 |
| frontend | `HrmsLeaveUiFix.test.tsx` | 4 | 0 | 0 | 8148.4 |
| frontend | `HrmsPayroll.test.tsx` | 9 | 0 | 0 | 9422.1 |
| frontend | `HrmsPermissionRedesign.test.tsx` | 10 | 0 | 0 | 13261.8 |
| frontend | `HrmsPhase1Foundation.test.tsx` | 8 | 0 | 0 | 8377.9 |
| frontend | `HrmsRegularizationApproval.test.tsx` | 8 | 0 | 0 | 10111.2 |
| frontend | `HrmsSetupDay2.test.tsx` | 9 | 0 | 0 | 13034.5 |
| frontend | `HrmsSetupDay3.test.tsx` | 8 | 0 | 0 | 10761.8 |
| frontend | `HrmsSiteVisitAndEvidence.test.tsx` | 8 | 0 | 0 | 10713.5 |
| frontend | `HrmsSiteVisitGpsProximity.test.tsx` | 8 | 0 | 0 | 9080.9 |
| frontend | `HrmsWave1P0Remediation.test.tsx` | 4 | 0 | 0 | 4201.2 |
| frontend | `HrmsWave2P1Remediation.test.tsx` | 2 | 0 | 0 | 762.3 |
| frontend | `HrmsWave3P2P3Remediation.test.tsx` | 4 | 0 | 0 | 9069.3 |

### 4.2 CRM & Leads
- **Files Scanned:** `30` Python, `7` TS/TSX (`40077` total LOC)
- **Routes:** `87/87` auth-guarded (`0` probe failures)
- **Backend Pytest:** `38` passed, `2` failed, `36` skipped
- **Frontend Vitest:** `63` passed, `0` failed, `0` skipped
- **Stress Stats:** RPS `8.49`, p50 `474.26ms`, p95 `559.73ms`, p99 `561.79ms`, error `0.0%` → **AT RISK**

| Kind | Suite | Passed | Failed | Skipped | Duration (ms) |
|------|-------|--------|--------|---------|---------------|
| backend | `test_crm_follow_up_notifications.py` | 8 | 0 | 0 | 37701.7 |
| backend | `test_crm_permission_redesign_pg18.py` | 5 | 1 | 0 | 167403.0 |
| backend | `test_crm_phase2_remediation_pg18.py` | 0 | 1 | 0 | 41850.4 |
| backend | `test_crm_quotation_gallery_pdf.py` | 12 | 0 | 0 | 37999.1 |
| backend | `test_crm_wave1_security_remediation_pg18.py` | 0 | 0 | 6 | 36806.1 |
| backend | `test_crm_wave2_reliability_concurrency_pg18.py` | 0 | 0 | 7 | 35816.4 |
| backend | `test_crm_wave3_rbac_distribution_timeline_pg18.py` | 0 | 0 | 9 | 34910.4 |
| backend | `test_crm_wave4_perf_validation_quality_pg18.py` | 0 | 0 | 8 | 35273.0 |
| backend | `test_crm_wave5_cross_dept_privacy_pg18.py` | 0 | 0 | 6 | 34780.9 |
| backend | `test_follow_ups.py` | 3 | 0 | 0 | 32806.6 |
| backend | `test_leads.py` | 2 | 0 | 0 | 11855.0 |
| backend | `test_leads_security.py` | 8 | 0 | 0 | 20393.4 |
| frontend | `FollowUpsPage.test.tsx` | 17 | 0 | 0 | 10058.2 |
| frontend | `LeadImportPage.test.tsx` | 12 | 0 | 0 | 8649.7 |
| frontend | `LeadsPage.test.tsx` | 20 | 0 | 0 | 12456.2 |
| frontend | `PipelineSetupPage.test.tsx` | 14 | 0 | 0 | 15075.2 |

### 4.3 Feed & Notifications
- **Files Scanned:** `13` Python, `7` TS/TSX (`9260` total LOC)
- **Routes:** `31/31` auth-guarded (`0` probe failures)
- **Backend Pytest:** `16` passed, `8` failed, `0` skipped
- **Frontend Vitest:** `97` passed, `0` failed, `0` skipped
- **Stress Stats:** RPS `5.66`, p50 `401.66ms`, p95 `592.3ms`, p99 `614.47ms`, error `0.0%` → **AT RISK**

| Kind | Suite | Passed | Failed | Skipped | Duration (ms) |
|------|-------|--------|--------|---------|---------------|
| backend | `test_feed.py` | 3 | 0 | 0 | 38073.0 |
| backend | `test_feed_and_tasks_access_simplification_pg18.py` | 7 | 0 | 0 | 336803.4 |
| backend | `test_feed_interact_rbac_remediation.py` | 1 | 1 | 0 | 49247.6 |
| backend | `test_feed_media.py` | 5 | 0 | 0 | 84248.3 |
| backend | `test_feed_remediation_pg18.py` | 0 | 7 | 0 | 93196.6 |
| frontend | `NotificationBell.test.tsx` | 12 | 0 | 0 | 2750.8 |
| frontend | `TaskNotificationsAndDrawer.test.tsx` | 16 | 0 | 0 | 1164.9 |
| frontend | `FeedAndTasksAccessSimplification.test.tsx` | 5 | 0 | 0 | 1561.5 |
| frontend | `FeedDirectMessages.test.tsx` | 8 | 0 | 0 | 2847.4 |
| frontend | `FeedFullWidthLayout.test.tsx` | 5 | 0 | 0 | 16.6 |
| frontend | `FeedInteractions.test.tsx` | 10 | 0 | 0 | 2213.8 |
| frontend | `FeedInteractPermissions.test.tsx` | 7 | 0 | 0 | 3108.2 |
| frontend | `FeedMedia.test.tsx` | 9 | 0 | 0 | 3811.9 |
| frontend | `FeedPage.test.tsx` | 25 | 0 | 0 | 6289.7 |

### 4.4 Enterprise Tasks
- **Files Scanned:** `8` Python, `10` TS/TSX (`23671` total LOC)
- **Routes:** `68/68` auth-guarded (`0` probe failures)
- **Backend Pytest:** `67` passed, `9` failed, `1` skipped
- **Frontend Vitest:** `49` passed, `0` failed, `0` skipped
- **Stress Stats:** RPS `2.83`, p50 `323.7ms`, p95 `458.45ms`, p99 `470.43ms`, error `0.0%` → **AT RISK**

| Kind | Suite | Passed | Failed | Skipped | Duration (ms) |
|------|-------|--------|--------|---------|---------------|
| backend | `test_perf_tasks_list.py` | 1 | 0 | 0 | 12696.1 |
| backend | `test_task_deadlines_notifications.py` | 2 | 0 | 0 | 15454.2 |
| backend | `test_tasks_assignee_auth_and_history_pg18.py` | 3 | 0 | 0 | 34856.4 |
| backend | `test_tasks_audit_remediation_pg18.py` | 11 | 4 | 0 | 83815.4 |
| backend | `test_tasks_department_conflicts.py` | 0 | 0 | 1 | 11691.8 |
| backend | `test_tasks_on_hold_and_pending_approval_retirement.py` | 3 | 0 | 0 | 12823.2 |
| backend | `test_tasks_phase6_blockers_pg18.py` | 1 | 2 | 0 | 62982.5 |
| backend | `test_tasks_rbac_security.py` | 32 | 1 | 0 | 27796.8 |
| backend | `test_tasks_storage_cleanup.py` | 5 | 0 | 0 | 92629.0 |
| backend | `test_tasks_validation.py` | 5 | 1 | 0 | 249595.8 |
| backend | `test_tasks_visibility_simplification_pg18.py` | 4 | 1 | 0 | 176456.7 |
| frontend | `CreateTaskModal.test.tsx` | 6 | 0 | 0 | 2447.8 |
| frontend | `EscalateTaskModal.test.tsx` | 3 | 0 | 0 | 4482.0 |
| frontend | `KanbanOnHoldAndPendingApprovalRetirement.test.tsx` | 5 | 0 | 0 | 6226.0 |
| frontend | `RecurringTasksTab.test.tsx` | 8 | 0 | 0 | 5100.5 |
| frontend | `TaskAssigneeAuthAndHistory.test.tsx` | 5 | 0 | 0 | 4008.8 |
| frontend | `TasksAuditRemediation.test.tsx` | 4 | 0 | 0 | 5806.4 |
| frontend | `TasksDeepLink.test.tsx` | 6 | 0 | 0 | 5354.9 |
| frontend | `TasksPageRefresh.test.tsx` | 3 | 0 | 0 | 2296.7 |
| frontend | `TasksRbacAccess.test.tsx` | 9 | 0 | 0 | 6079.0 |

---

## 5. Discovered Bugs, Security Risks & Remediation Register

| ID | Severity | Module | Category | Title | Location | Remediation |
|----|----------|--------|----------|-------|----------|-------------|
| `CRM-0238` | **P1** | CRM & Leads | functional | Backend test failed: test_crm_permission_redesign_pg18.py | `test_crm_permission_redesign_pg18.py` | Inspect failing test traceback and fix root cause. |
| `CRM-0239` | **P1** | CRM & Leads | functional | Backend test failed: test_crm_phase2_remediation_pg18.py | `test_crm_phase2_remediation_pg18.py` | Inspect failing test traceback and fix root cause. |
| `FEED-0240` | **P1** | Feed & Notifications | functional | Backend test failed: test_feed_interact_rbac_remediation.py | `test_feed_interact_rbac_remediation.py` | Inspect failing test traceback and fix root cause. |
| `FEED-0241` | **P1** | Feed & Notifications | functional | Backend test failed: test_feed_remediation_pg18.py | `test_feed_remediation_pg18.py` | Inspect failing test traceback and fix root cause. |
| `HRMS-0242` | **P1** | HRMS | functional | Backend test failed: test_hrms_batch3_integrity.py | `test_hrms_batch3_integrity.py` | Inspect failing test traceback and fix root cause. |
| `HRMS-0243` | **P1** | HRMS | functional | Backend test failed: test_hrms_leave_overlap_remediation.py | `test_hrms_leave_overlap_remediation.py` | Inspect failing test traceback and fix root cause. |
| `HRMS-0244` | **P1** | HRMS | functional | Backend test failed: test_hrms_permission_redesign_pg18.py | `test_hrms_permission_redesign_pg18.py` | Inspect failing test traceback and fix root cause. |
| `HRMS-0245` | **P1** | HRMS | functional | Backend test failed: test_hrms_wave1_p0_remediation_pg18.py | `test_hrms_wave1_p0_remediation_pg18.py` | Inspect failing test traceback and fix root cause. |
| `HRMS-0246` | **P1** | HRMS | functional | Backend test failed: test_hrms_wave2_p1_remediation_pg18.py | `test_hrms_wave2_p1_remediation_pg18.py` | Inspect failing test traceback and fix root cause. |
| `HRMS-0253` | **P1** | HRMS | functional | Backend test failed: test_tracking_and_export_acceptance.py | `test_tracking_and_export_acceptance.py` | Inspect failing test traceback and fix root cause. |
| `TASKS-0248` | **P1** | Enterprise Tasks | functional | Backend test failed: test_tasks_audit_remediation_pg18.py | `test_tasks_audit_remediation_pg18.py` | Inspect failing test traceback and fix root cause. |
| `TASKS-0249` | **P1** | Enterprise Tasks | functional | Backend test failed: test_tasks_phase6_blockers_pg18.py | `test_tasks_phase6_blockers_pg18.py` | Inspect failing test traceback and fix root cause. |
| `TASKS-0250` | **P1** | Enterprise Tasks | functional | Backend test failed: test_tasks_rbac_security.py | `test_tasks_rbac_security.py` | Inspect failing test traceback and fix root cause. |
| `TASKS-0251` | **P1** | Enterprise Tasks | functional | Backend test failed: test_tasks_validation.py | `test_tasks_validation.py` | Inspect failing test traceback and fix root cause. |
| `TASKS-0252` | **P1** | Enterprise Tasks | functional | Backend test failed: test_tasks_visibility_simplification_pg18.py | `test_tasks_visibility_simplification_pg18.py` | Inspect failing test traceback and fix root cause. |
| `CRM-0096` | **P2** | CRM & Leads | code_quality | High cyclomatic complexity (CC=35) in `assign_lead` | `backend/app/crm/assignment_service.py:371` | Decompose complex conditional branches into pure helper functions with unit tests. |
| `CRM-0098` | **P2** | CRM & Leads | code_quality | High cyclomatic complexity (CC=30) in `assign_lead_to_candidates` | `backend/app/crm/assignment_service.py:621` | Decompose complex conditional branches into pure helper functions with unit tests. |
| `CRM-0100` | **P2** | CRM & Leads | code_quality | High cyclomatic complexity (CC=32) in `resolve_or_create_company` | `backend/app/crm/company_linking.py:145` | Decompose complex conditional branches into pure helper functions with unit tests. |
| `CRM-0101` | **P2** | CRM & Leads | code_quality | High cyclomatic complexity (CC=43) in `batch_resolve_companies` | `backend/app/crm/company_linking.py:304` | Decompose complex conditional branches into pure helper functions with unit tests. |
| `CRM-0104` | **P2** | CRM & Leads | code_quality | High cyclomatic complexity (CC=29) in `sync_follow_up_to_task` | `backend/app/crm/follow_up_task_sync.py:61` | Decompose complex conditional branches into pure helper functions with unit tests. |
| `CRM-0107` | **P2** | CRM & Leads | code_quality | Oversized backend module (1752 LOC) | `backend/app/crm/import_service.py` | Split domain responsibilities into cohesive sub-services/helpers. |
| `CRM-0108` | **P2** | CRM & Leads | code_quality | High cyclomatic complexity (CC=67) in `preview_import` | `backend/app/crm/import_service.py:494` | Decompose complex conditional branches into pure helper functions with unit tests. |
| `CRM-0110` | **P2** | CRM & Leads | code_quality | High cyclomatic complexity (CC=114) in `confirm_import` | `backend/app/crm/import_service.py:896` | Decompose complex conditional branches into pure helper functions with unit tests. |
| `CRM-0112` | **P2** | CRM & Leads | code_quality | Oversized backend module (3109 LOC) | `backend/app/crm/lead_service.py` | Split domain responsibilities into cohesive sub-services/helpers. |
| `CRM-0113` | **P2** | CRM & Leads | code_quality | High cyclomatic complexity (CC=32) in `list_leads` | `backend/app/crm/lead_service.py:483` | Decompose complex conditional branches into pure helper functions with unit tests. |
| `CRM-0114` | **P2** | CRM & Leads | code_quality | High cyclomatic complexity (CC=67) in `create_lead` | `backend/app/crm/lead_service.py:774` | Decompose complex conditional branches into pure helper functions with unit tests. |
| `CRM-0116` | **P2** | CRM & Leads | code_quality | High cyclomatic complexity (CC=45) in `update_lead` | `backend/app/crm/lead_service.py:1060` | Decompose complex conditional branches into pure helper functions with unit tests. |
| `CRM-0117` | **P2** | CRM & Leads | code_quality | High cyclomatic complexity (CC=28) in `list_assignment_history` | `backend/app/crm/lead_service.py:1202` | Decompose complex conditional branches into pure helper functions with unit tests. |
| `CRM-0118` | **P2** | CRM & Leads | code_quality | High cyclomatic complexity (CC=58) in `update_follow_up_status` | `backend/app/crm/lead_service.py:1750` | Decompose complex conditional branches into pure helper functions with unit tests. |
| `CRM-0120` | **P2** | CRM & Leads | code_quality | High cyclomatic complexity (CC=40) in `update_follow_up` | `backend/app/crm/lead_service.py:1963` | Decompose complex conditional branches into pure helper functions with unit tests. |
| `CRM-0121` | **P2** | CRM & Leads | code_quality | High cyclomatic complexity (CC=41) in `list_follow_ups` | `backend/app/crm/lead_service.py:2145` | Decompose complex conditional branches into pure helper functions with unit tests. |
| `CRM-0122` | **P2** | CRM & Leads | code_quality | High cyclomatic complexity (CC=61) in `get_lead_timeline` | `backend/app/crm/lead_service.py:2444` | Decompose complex conditional branches into pure helper functions with unit tests. |
| `CRM-0126` | **P2** | CRM & Leads | code_quality | High cyclomatic complexity (CC=129) in `generate_crm_quotation_pdf_bytes` | `backend/app/crm/quotation_pdf.py:450` | Decompose complex conditional branches into pure helper functions with unit tests. |
| `CRM-0132` | **P2** | CRM & Leads | code_quality | Oversized backend module (1664 LOC) | `backend/app/crm/quotation_service.py` | Split domain responsibilities into cohesive sub-services/helpers. |
| `CRM-0133` | **P2** | CRM & Leads | code_quality | High cyclomatic complexity (CC=63) in `resolve_customer_details` | `backend/app/crm/quotation_service.py:244` | Decompose complex conditional branches into pure helper functions with unit tests. |
| `CRM-0134` | **P2** | CRM & Leads | code_quality | High cyclomatic complexity (CC=28) in `update_quotation` | `backend/app/crm/quotation_service.py:1066` | Decompose complex conditional branches into pure helper functions with unit tests. |
| `CRM-0135` | **P2** | CRM & Leads | code_quality | High cyclomatic complexity (CC=53) in `generate_quotation_pdf` | `backend/app/crm/quotation_service.py:1448` | Decompose complex conditional branches into pure helper functions with unit tests. |
| `CRM-0138` | **P2** | CRM & Leads | code_quality | High cyclomatic complexity (CC=32) in `update_pipeline` | `backend/app/crm/service.py:295` | Decompose complex conditional branches into pure helper functions with unit tests. |
| `CRM-0139` | **P2** | CRM & Leads | code_quality | High cyclomatic complexity (CC=33) in `update_stage` | `backend/app/crm/service.py:620` | Decompose complex conditional branches into pure helper functions with unit tests. |
| `CRM-0140` | **P2** | CRM & Leads | code_quality | High cyclomatic complexity (CC=58) in `list_salespeople` | `backend/app/crm/service.py:1038` | Decompose complex conditional branches into pure helper functions with unit tests. |
| `CRM-0142` | **P2** | CRM & Leads | code_quality | High cyclomatic complexity (CC=41) in `list_leads` | `backend/app/leads/repository.py:68` | Decompose complex conditional branches into pure helper functions with unit tests. |
| `CRM-0144` | **P2** | CRM & Leads | code_quality | High cyclomatic complexity (CC=70) in `list_follow_ups` | `backend/app/follow_ups/repository.py:115` | Decompose complex conditional branches into pure helper functions with unit tests. |
| `CRM-0203` | **P2** | CRM & Leads | database | Unindexed FK column(s) in `crm_lead_products` | `crm_lead_products (created_by)` | Add B-tree index (`index=True`) or Alembic migration for each FK column. |
| `CRM-0204` | **P2** | CRM & Leads | database | Unindexed FK column(s) in `crm_quotation_versions` | `crm_quotation_versions (created_by)` | Add B-tree index (`index=True`) or Alembic migration for each FK column. |
| `CRM-0205` | **P2** | CRM & Leads | database | Unindexed FK column(s) in `crm_round_robin_cursors` | `crm_round_robin_cursors (last_assigned_user_id)` | Add B-tree index (`index=True`) or Alembic migration for each FK column. |
| `CRM-0206` | **P2** | CRM & Leads | database | Unindexed FK column(s) in `crm_sales_quotations` | `crm_sales_quotations (updated_by)` | Add B-tree index (`index=True`) or Alembic migration for each FK column. |
| `FEED-0146` | **P2** | Feed & Notifications | code_quality | Oversized backend module (2847 LOC) | `backend/app/feed/service.py` | Split domain responsibilities into cohesive sub-services/helpers. |
| `FEED-0147` | **P2** | Feed & Notifications | code_quality | High cyclomatic complexity (CC=49) in `update_post` | `backend/app/feed/service.py:1401` | Decompose complex conditional branches into pure helper functions with unit tests. |
| `FEED-0148` | **P2** | Feed & Notifications | code_quality | High cyclomatic complexity (CC=34) in `send_message` | `backend/app/feed/service.py:2518` | Decompose complex conditional branches into pure helper functions with unit tests. |
| `FEED-0207` | **P2** | Feed & Notifications | database | Unindexed FK column(s) in `feed_conversations` | `feed_conversations (last_message_sender_id)` | Add B-tree index (`index=True`) or Alembic migration for each FK column. |
| `HRMS-0001` | **P2** | HRMS | code_quality | High cyclomatic complexity (CC=33) in `_to_assignment_read` | `backend/app/hrms/asset_service.py:181` | Decompose complex conditional branches into pure helper functions with unit tests. |
| `HRMS-0002` | **P2** | HRMS | code_quality | High cyclomatic complexity (CC=55) in `_to_asset_read` | `backend/app/hrms/asset_service.py:310` | Decompose complex conditional branches into pure helper functions with unit tests. |
| `HRMS-0003` | **P2** | HRMS | code_quality | High cyclomatic complexity (CC=34) in `list_assets` | `backend/app/hrms/asset_service.py:471` | Decompose complex conditional branches into pure helper functions with unit tests. |
| `HRMS-0004` | **P2** | HRMS | code_quality | High cyclomatic complexity (CC=31) in `create_asset` | `backend/app/hrms/asset_service.py:698` | Decompose complex conditional branches into pure helper functions with unit tests. |
| `HRMS-0005` | **P2** | HRMS | code_quality | High cyclomatic complexity (CC=30) in `update_asset` | `backend/app/hrms/asset_service.py:818` | Decompose complex conditional branches into pure helper functions with unit tests. |
| `HRMS-0006` | **P2** | HRMS | code_quality | High cyclomatic complexity (CC=76) in `_build_attendance_matrix_workbook_sync` | `backend/app/hrms/attendance_export_builder.py:201` | Decompose complex conditional branches into pure helper functions with unit tests. |
| `HRMS-0008` | **P2** | HRMS | code_quality | High cyclomatic complexity (CC=57) in `build_monthly_attendance_excel` | `backend/app/hrms/attendance_export_builder.py:638` | Decompose complex conditional branches into pure helper functions with unit tests. |
| `HRMS-0012` | **P2** | HRMS | code_quality | High cyclomatic complexity (CC=41) in `export_attendance` | `backend/app/hrms/attendance_routes.py:612` | Decompose complex conditional branches into pure helper functions with unit tests. |
| `HRMS-0018` | **P2** | HRMS | code_quality | Oversized backend module (2903 LOC) | `backend/app/hrms/attendance_service.py` | Split domain responsibilities into cohesive sub-services/helpers. |
| `HRMS-0019` | **P2** | HRMS | code_quality | High cyclomatic complexity (CC=33) in `update_policy` | `backend/app/hrms/attendance_service.py:299` | Decompose complex conditional branches into pure helper functions with unit tests. |
| `HRMS-0020` | **P2** | HRMS | code_quality | High cyclomatic complexity (CC=30) in `punch_in` | `backend/app/hrms/attendance_service.py:643` | Decompose complex conditional branches into pure helper functions with unit tests. |
| `HRMS-0022` | **P2** | HRMS | code_quality | High cyclomatic complexity (CC=28) in `punch_out` | `backend/app/hrms/attendance_service.py:857` | Decompose complex conditional branches into pure helper functions with unit tests. |
| `HRMS-0023` | **P2** | HRMS | code_quality | High cyclomatic complexity (CC=56) in `get_calendar` | `backend/app/hrms/attendance_service.py:1023` | Decompose complex conditional branches into pure helper functions with unit tests. |
| `HRMS-0025` | **P2** | HRMS | code_quality | High cyclomatic complexity (CC=45) in `submit_regularization` | `backend/app/hrms/attendance_service.py:1280` | Decompose complex conditional branches into pure helper functions with unit tests. |
| `HRMS-0027` | **P2** | HRMS | code_quality | High cyclomatic complexity (CC=32) in `get_regularizations` | `backend/app/hrms/attendance_service.py:1474` | Decompose complex conditional branches into pure helper functions with unit tests. |
| `HRMS-0028` | **P2** | HRMS | code_quality | High cyclomatic complexity (CC=32) in `_resolve_hrms_context_for_user` | `backend/app/hrms/attendance_service.py:1555` | Decompose complex conditional branches into pure helper functions with unit tests. |
| `HRMS-0029` | **P2** | HRMS | code_quality | High cyclomatic complexity (CC=53) in `approve_regularization` | `backend/app/hrms/attendance_service.py:1672` | Decompose complex conditional branches into pure helper functions with unit tests. |
| `HRMS-0031` | **P2** | HRMS | code_quality | High cyclomatic complexity (CC=34) in `reject_regularization` | `backend/app/hrms/attendance_service.py:1911` | Decompose complex conditional branches into pure helper functions with unit tests. |
| `HRMS-0032` | **P2** | HRMS | code_quality | High cyclomatic complexity (CC=39) in `cancel_regularization` | `backend/app/hrms/attendance_service.py:2030` | Decompose complex conditional branches into pure helper functions with unit tests. |
| `HRMS-0033` | **P2** | HRMS | code_quality | High cyclomatic complexity (CC=49) in `check_geofence_status` | `backend/app/hrms/attendance_service.py:2198` | Decompose complex conditional branches into pure helper functions with unit tests. |
| `HRMS-0035` | **P2** | HRMS | code_quality | High cyclomatic complexity (CC=123) in `get_all_employees_calendar` | `backend/app/hrms/attendance_service.py:2449` | Decompose complex conditional branches into pure helper functions with unit tests. |
| `HRMS-0037` | **P2** | HRMS | code_quality | High cyclomatic complexity (CC=43) in `_assemble_calendar_matrix` | `backend/app/hrms/attendance_service.py:2666` | Decompose complex conditional branches into pure helper functions with unit tests. |
| `HRMS-0041` | **P2** | HRMS | code_quality | High cyclomatic complexity (CC=43) in `list_hrms_employees` | `backend/app/hrms/employee_routes.py:32` | Decompose complex conditional branches into pure helper functions with unit tests. |
| `HRMS-0044` | **P2** | HRMS | code_quality | High cyclomatic complexity (CC=29) in `create_expense` | `backend/app/hrms/expense_service.py:182` | Decompose complex conditional branches into pure helper functions with unit tests. |
| `HRMS-0047` | **P2** | HRMS | code_quality | Oversized backend module (2717 LOC) | `backend/app/hrms/leave_service.py` | Split domain responsibilities into cohesive sub-services/helpers. |
| `HRMS-0049` | **P2** | HRMS | code_quality | High cyclomatic complexity (CC=49) in `update_leave_type` | `backend/app/hrms/leave_service.py:534` | Decompose complex conditional branches into pure helper functions with unit tests. |
| `HRMS-0050` | **P2** | HRMS | code_quality | High cyclomatic complexity (CC=35) in `calculate_leave_days` | `backend/app/hrms/leave_service.py:907` | Decompose complex conditional branches into pure helper functions with unit tests. |
| `HRMS-0051` | **P2** | HRMS | code_quality | High cyclomatic complexity (CC=28) in `get_or_create_employee_balances` | `backend/app/hrms/leave_service.py:1162` | Decompose complex conditional branches into pure helper functions with unit tests. |
| `HRMS-0052` | **P2** | HRMS | code_quality | High cyclomatic complexity (CC=62) in `get_leave_adjustment_matrix` | `backend/app/hrms/leave_service.py:1325` | Decompose complex conditional branches into pure helper functions with unit tests. |
| `HRMS-0054` | **P2** | HRMS | code_quality | High cyclomatic complexity (CC=29) in `create_adjustment` | `backend/app/hrms/leave_service.py:1529` | Decompose complex conditional branches into pure helper functions with unit tests. |
| `HRMS-0055` | **P2** | HRMS | code_quality | High cyclomatic complexity (CC=31) in `create_leave_request` | `backend/app/hrms/leave_service.py:1735` | Decompose complex conditional branches into pure helper functions with unit tests. |
| `HRMS-0056` | **P2** | HRMS | code_quality | High cyclomatic complexity (CC=37) in `evaluate_attendance_based_accrual` | `backend/app/hrms/leave_service.py:2424` | Decompose complex conditional branches into pure helper functions with unit tests. |
| `HRMS-0057` | **P2** | HRMS | code_quality | High cyclomatic complexity (CC=30) in `_to_leave_request_reads_batch` | `backend/app/hrms/leave_service.py:2576` | Decompose complex conditional branches into pure helper functions with unit tests. |
| `HRMS-0058` | **P2** | HRMS | code_quality | High cyclomatic complexity (CC=98) in `build_monthly_payroll_excel` | `backend/app/hrms/payroll_export_builder.py:59` | Decompose complex conditional branches into pure helper functions with unit tests. |
| `HRMS-0066` | **P2** | HRMS | code_quality | Oversized backend module (1543 LOC) | `backend/app/hrms/payroll_service.py` | Split domain responsibilities into cohesive sub-services/helpers. |
| `HRMS-0067` | **P2** | HRMS | code_quality | High cyclomatic complexity (CC=37) in `calculate_preview` | `backend/app/hrms/payroll_service.py:189` | Decompose complex conditional branches into pure helper functions with unit tests. |
| `HRMS-0069` | **P2** | HRMS | code_quality | High cyclomatic complexity (CC=32) in `get_employee_salaries` | `backend/app/hrms/payroll_service.py:451` | Decompose complex conditional branches into pure helper functions with unit tests. |
| `HRMS-0070` | **P2** | HRMS | code_quality | High cyclomatic complexity (CC=110) in `calculate_monthly_payroll` | `backend/app/hrms/payroll_service.py:688` | Decompose complex conditional branches into pure helper functions with unit tests. |
| `HRMS-0072` | **P2** | HRMS | code_quality | High cyclomatic complexity (CC=33) in `edit_payroll_item` | `backend/app/hrms/payroll_service.py:1259` | Decompose complex conditional branches into pure helper functions with unit tests. |
| `HRMS-0075` | **P2** | HRMS | code_quality | High cyclomatic complexity (CC=35) in `verify_approval_authorization` | `backend/app/hrms/rbac.py:753` | Decompose complex conditional branches into pure helper functions with unit tests. |
| `HRMS-0076` | **P2** | HRMS | code_quality | High cyclomatic complexity (CC=37) in `get_hrms_user_context` | `backend/app/hrms/rbac.py:888` | Decompose complex conditional branches into pure helper functions with unit tests. |
| `HRMS-0077` | **P2** | HRMS | code_quality | High cyclomatic complexity (CC=35) in `can_access_module` | `backend/app/hrms/rbac.py:250` | Decompose complex conditional branches into pure helper functions with unit tests. |
| `HRMS-0079` | **P2** | HRMS | code_quality | Oversized backend module (1743 LOC) | `backend/app/hrms/schemas.py` | Split domain responsibilities into cohesive sub-services/helpers. |
| `HRMS-0080` | **P2** | HRMS | code_quality | Oversized backend module (1608 LOC) | `backend/app/hrms/service.py` | Split domain responsibilities into cohesive sub-services/helpers. |
| `HRMS-0082` | **P2** | HRMS | code_quality | High cyclomatic complexity (CC=49) in `list_employee_locations` | `backend/app/hrms/service.py:1203` | Decompose complex conditional branches into pure helper functions with unit tests. |
| `HRMS-0087` | **P2** | HRMS | code_quality | Oversized backend module (1684 LOC) | `backend/app/hrms/site_visit_service.py` | Split domain responsibilities into cohesive sub-services/helpers. |
| `HRMS-0088` | **P2** | HRMS | code_quality | High cyclomatic complexity (CC=28) in `validate_site_visit_gps` | `backend/app/hrms/site_visit_service.py:95` | Decompose complex conditional branches into pure helper functions with unit tests. |
| `HRMS-0089` | **P2** | HRMS | code_quality | High cyclomatic complexity (CC=32) in `to_site_visit_read` | `backend/app/hrms/site_visit_service.py:215` | Decompose complex conditional branches into pure helper functions with unit tests. |
| `HRMS-0090` | **P2** | HRMS | code_quality | High cyclomatic complexity (CC=54) in `to_tracking_session_read` | `backend/app/hrms/site_visit_service.py:293` | Decompose complex conditional branches into pure helper functions with unit tests. |
| `HRMS-0091` | **P2** | HRMS | code_quality | High cyclomatic complexity (CC=30) in `update_site_visit` | `backend/app/hrms/site_visit_service.py:570` | Decompose complex conditional branches into pure helper functions with unit tests. |
| `HRMS-0092` | **P2** | HRMS | code_quality | High cyclomatic complexity (CC=29) in `stop_tracking` | `backend/app/hrms/site_visit_service.py:1273` | Decompose complex conditional branches into pure helper functions with unit tests. |
| `HRMS-0208` | **P2** | HRMS | database | Unindexed FK column(s) in `hrms_asset_assignments` | `hrms_asset_assignments (assigned_by, returned_by)` | Add B-tree index (`index=True`) or Alembic migration for each FK column. |
| `HRMS-0209` | **P2** | HRMS | database | Unindexed FK column(s) in `hrms_asset_history` | `hrms_asset_history (user_id, performed_by)` | Add B-tree index (`index=True`) or Alembic migration for each FK column. |
| `HRMS-0210` | **P2** | HRMS | database | Unindexed FK column(s) in `hrms_asset_maintenance` | `hrms_asset_maintenance (created_by, updated_by)` | Add B-tree index (`index=True`) or Alembic migration for each FK column. |
| `HRMS-0211` | **P2** | HRMS | database | Unindexed FK column(s) in `hrms_assets` | `hrms_assets (created_by, updated_by)` | Add B-tree index (`index=True`) or Alembic migration for each FK column. |
| `HRMS-0212` | **P2** | HRMS | database | Unindexed FK column(s) in `hrms_attendance_regularizations` | `hrms_attendance_regularizations (reviewed_by)` | Add B-tree index (`index=True`) or Alembic migration for each FK column. |
| `HRMS-0213` | **P2** | HRMS | database | Unindexed FK column(s) in `hrms_employee_locations` | `hrms_employee_locations (assigned_by)` | Add B-tree index (`index=True`) or Alembic migration for each FK column. |
| `HRMS-0214` | **P2** | HRMS | database | Unindexed FK column(s) in `hrms_employee_salaries` | `hrms_employee_salaries (created_by, updated_by)` | Add B-tree index (`index=True`) or Alembic migration for each FK column. |
| `HRMS-0215` | **P2** | HRMS | database | Unindexed FK column(s) in `hrms_expenses` | `hrms_expenses (reviewed_by, reimbursed_by)` | Add B-tree index (`index=True`) or Alembic migration for each FK column. |
| `HRMS-0216` | **P2** | HRMS | database | Unindexed FK column(s) in `hrms_holidays` | `hrms_holidays (created_by, updated_by)` | Add B-tree index (`index=True`) or Alembic migration for each FK column. |
| `HRMS-0217` | **P2** | HRMS | database | Unindexed FK column(s) in `hrms_leave_adjustments` | `hrms_leave_adjustments (adjusted_by)` | Add B-tree index (`index=True`) or Alembic migration for each FK column. |
| `HRMS-0218` | **P2** | HRMS | database | Floating-point monetary column(s) in `hrms_leave_adjustments` | `hrms_leave_adjustments (amount, previous_balance, new_balance)` | Migrate monetary columns to `Numeric(14, 2)` / `DECIMAL` and compute with `Decimal`. |
| `HRMS-0219` | **P2** | HRMS | database | Unindexed FK column(s) in `hrms_leave_plans` | `hrms_leave_plans (created_by, updated_by)` | Add B-tree index (`index=True`) or Alembic migration for each FK column. |
| `HRMS-0220` | **P2** | HRMS | database | Unindexed FK column(s) in `hrms_leave_requests` | `hrms_leave_requests (created_by, updated_by, approved_by)` | Add B-tree index (`index=True`) or Alembic migration for each FK column. |
| `HRMS-0221` | **P2** | HRMS | database | Floating-point monetary column(s) in `hrms_leave_types` | `hrms_leave_types (annual_balance, accrual_amount)` | Migrate monetary columns to `Numeric(14, 2)` / `DECIMAL` and compute with `Decimal`. |
| `HRMS-0222` | **P2** | HRMS | database | Unindexed FK column(s) in `hrms_location_assignment_history` | `hrms_location_assignment_history (performed_by)` | Add B-tree index (`index=True`) or Alembic migration for each FK column. |
| `HRMS-0223` | **P2** | HRMS | database | Unindexed FK column(s) in `hrms_monthly_payroll_items` | `hrms_monthly_payroll_items (salary_id)` | Add B-tree index (`index=True`) or Alembic migration for each FK column. |
| `HRMS-0224` | **P2** | HRMS | database | Unindexed FK column(s) in `hrms_monthly_payrolls` | `hrms_monthly_payrolls (processed_by, approved_by)` | Add B-tree index (`index=True`) or Alembic migration for each FK column. |
| `HRMS-0225` | **P2** | HRMS | database | Unindexed FK column(s) in `hrms_payroll_adjustments` | `hrms_payroll_adjustments (created_by)` | Add B-tree index (`index=True`) or Alembic migration for each FK column. |
| `HRMS-0226` | **P2** | HRMS | database | Unindexed FK column(s) in `hrms_site_visits` | `hrms_site_visits (created_by)` | Add B-tree index (`index=True`) or Alembic migration for each FK column. |
| `HRMS-0227` | **P2** | HRMS | database | Unindexed FK column(s) in `hrms_tracking_settings` | `hrms_tracking_settings (updated_by)` | Add B-tree index (`index=True`) or Alembic migration for each FK column. |
| `HRMS-0228` | **P2** | HRMS | database | Unindexed FK column(s) in `hrms_tracking_stops` | `hrms_tracking_stops (start_point_id, end_point_id)` | Add B-tree index (`index=True`) or Alembic migration for each FK column. |
| `HRMS-0247` | **P2** | HRMS | functional | Backend test error: test_hrms_wave3_p2_p3_remediation_pg18.py | `test_hrms_wave3_p2_p3_remediation_pg18.py` | Check fixture/environment requirement (e.g. PG18-only test) or code error. |
| `TASKS-0152` | **P2** | Enterprise Tasks | code_quality | High cyclomatic complexity (CC=32) in `calculate_next_occurrence` | `backend/app/tasks/recurring_calculator.py:133` | Decompose complex conditional branches into pure helper functions with unit tests. |
| `TASKS-0154` | **P2** | Enterprise Tasks | code_quality | Oversized backend module (2698 LOC) | `backend/app/tasks/repository.py` | Split domain responsibilities into cohesive sub-services/helpers. |
| `TASKS-0155` | **P2** | Enterprise Tasks | code_quality | High cyclomatic complexity (CC=46) in `list_tasks` | `backend/app/tasks/repository.py:501` | Decompose complex conditional branches into pure helper functions with unit tests. |
| `TASKS-0157` | **P2** | Enterprise Tasks | code_quality | Oversized backend module (4913 LOC) | `backend/app/tasks/service.py` | Split domain responsibilities into cohesive sub-services/helpers. |
| `TASKS-0158` | **P2** | Enterprise Tasks | code_quality | High cyclomatic complexity (CC=28) in `_to_summary` | `backend/app/tasks/service.py:654` | Decompose complex conditional branches into pure helper functions with unit tests. |
| `TASKS-0159` | **P2** | Enterprise Tasks | code_quality | High cyclomatic complexity (CC=32) in `_annotate_task_summaries` | `backend/app/tasks/service.py:791` | Decompose complex conditional branches into pure helper functions with unit tests. |
| `TASKS-0160` | **P2** | Enterprise Tasks | code_quality | High cyclomatic complexity (CC=65) in `create_task` | `backend/app/tasks/service.py:1038` | Decompose complex conditional branches into pure helper functions with unit tests. |
| `TASKS-0162` | **P2** | Enterprise Tasks | code_quality | High cyclomatic complexity (CC=105) in `update_task` | `backend/app/tasks/service.py:1272` | Decompose complex conditional branches into pure helper functions with unit tests. |
| `TASKS-0164` | **P2** | Enterprise Tasks | code_quality | High cyclomatic complexity (CC=45) in `escalate_task` | `backend/app/tasks/service.py:2296` | Decompose complex conditional branches into pure helper functions with unit tests. |
| `TASKS-0165` | **P2** | Enterprise Tasks | code_quality | High cyclomatic complexity (CC=31) in `update_subtask` | `backend/app/tasks/service.py:2480` | Decompose complex conditional branches into pure helper functions with unit tests. |
| `TASKS-0166` | **P2** | Enterprise Tasks | code_quality | High cyclomatic complexity (CC=32) in `get_task_timeline` | `backend/app/tasks/service.py:2606` | Decompose complex conditional branches into pure helper functions with unit tests. |
| `TASKS-0168` | **P2** | Enterprise Tasks | code_quality | High cyclomatic complexity (CC=32) in `get_escalate_options` | `backend/app/tasks/service.py:2816` | Decompose complex conditional branches into pure helper functions with unit tests. |
| `TASKS-0169` | **P2** | Enterprise Tasks | code_quality | High cyclomatic complexity (CC=35) in `duplicate_task` | `backend/app/tasks/service.py:3191` | Decompose complex conditional branches into pure helper functions with unit tests. |
| `TASKS-0170` | **P2** | Enterprise Tasks | code_quality | High cyclomatic complexity (CC=63) in `bulk_action` | `backend/app/tasks/service.py:3323` | Decompose complex conditional branches into pure helper functions with unit tests. |
| `TASKS-0171` | **P2** | Enterprise Tasks | code_quality | High cyclomatic complexity (CC=30) in `list_sprints` | `backend/app/tasks/service.py:3506` | Decompose complex conditional branches into pure helper functions with unit tests. |
| `TASKS-0172` | **P2** | Enterprise Tasks | code_quality | High cyclomatic complexity (CC=31) in `_assert_can_access_recurring_schedule` | `backend/app/tasks/service.py:3921` | Decompose complex conditional branches into pure helper functions with unit tests. |
| `TASKS-0173` | **P2** | Enterprise Tasks | code_quality | High cyclomatic complexity (CC=29) in `list_recurring_schedules` | `backend/app/tasks/service.py:4028` | Decompose complex conditional branches into pure helper functions with unit tests. |
| `TASKS-0174` | **P2** | Enterprise Tasks | code_quality | High cyclomatic complexity (CC=41) in `update_recurring_schedule` | `backend/app/tasks/service.py:4093` | Decompose complex conditional branches into pure helper functions with unit tests. |
| `TASKS-0175` | **P2** | Enterprise Tasks | code_quality | High cyclomatic complexity (CC=46) in `generate_recurring_tasks` | `backend/app/tasks/service.py:4376` | Decompose complex conditional branches into pure helper functions with unit tests. |
| `TASKS-0176` | **P2** | Enterprise Tasks | code_quality | High cyclomatic complexity (CC=43) in `check_recurring_reminders_and_escalations` | `backend/app/tasks/service.py:4628` | Decompose complex conditional branches into pure helper functions with unit tests. |
| `TASKS-0229` | **P2** | Enterprise Tasks | database | Unindexed FK column(s) in `task_assignment_history` | `task_assignment_history (assigned_by, unassigned_by, reassigned_to_user_id)` | Add B-tree index (`index=True`) or Alembic migration for each FK column. |
| `TASKS-0230` | **P2** | Enterprise Tasks | database | Unindexed FK column(s) in `task_dependencies` | `task_dependencies (created_by)` | Add B-tree index (`index=True`) or Alembic migration for each FK column. |
| `TASKS-0231` | **P2** | Enterprise Tasks | database | Unindexed FK column(s) in `task_labels` | `task_labels (created_by)` | Add B-tree index (`index=True`) or Alembic migration for each FK column. |
| `TASKS-0232` | **P2** | Enterprise Tasks | database | Unindexed FK column(s) in `task_mentions` | `task_mentions (comment_id, mentioned_by)` | Add B-tree index (`index=True`) or Alembic migration for each FK column. |
| `TASKS-0233` | **P2** | Enterprise Tasks | database | Unindexed FK column(s) in `task_recurring_schedules` | `task_recurring_schedules (deleted_by)` | Add B-tree index (`index=True`) or Alembic migration for each FK column. |
| `TASKS-0234` | **P2** | Enterprise Tasks | database | Unindexed FK column(s) in `task_sprints` | `task_sprints (created_by)` | Add B-tree index (`index=True`) or Alembic migration for each FK column. |
| `TASKS-0235` | **P2** | Enterprise Tasks | database | Unindexed FK column(s) in `task_templates` | `task_templates (created_by)` | Add B-tree index (`index=True`) or Alembic migration for each FK column. |
| `TASKS-0236` | **P2** | Enterprise Tasks | database | Unindexed FK column(s) in `task_voice_notes` | `task_voice_notes (uploaded_by)` | Add B-tree index (`index=True`) or Alembic migration for each FK column. |
| `TASKS-0237` | **P2** | Enterprise Tasks | database | Unindexed FK column(s) in `tasks` | `tasks (deleted_by)` | Add B-tree index (`index=True`) or Alembic migration for each FK column. |
| `CRM-0097` | **P3** | CRM & Leads | code_quality | Very long function `assign_lead` (212 lines) | `backend/app/crm/assignment_service.py:371` | Extract logical phases into smaller testable functions. |
| `CRM-0099` | **P3** | CRM & Leads | code_quality | Very long function `assign_lead_to_candidates` (182 lines) | `backend/app/crm/assignment_service.py:621` | Extract logical phases into smaller testable functions. |
| `CRM-0102` | **P3** | CRM & Leads | code_quality | Very long function `batch_resolve_companies` (181 lines) | `backend/app/crm/company_linking.py:304` | Extract logical phases into smaller testable functions. |
| `CRM-0103` | **P3** | CRM & Leads | code_quality | Silent exception swallow (`except ...: pass`) | `backend/app/crm/dependencies.py:117` | Log exception context or handle explicit expected error types. |
| `CRM-0105` | **P3** | CRM & Leads | code_quality | Silent exception swallow (`except ...: pass`) | `backend/app/crm/follow_up_task_sync.py:256` | Log exception context or handle explicit expected error types. |
| `CRM-0106` | **P3** | CRM & Leads | code_quality | Silent exception swallow (`except ...: pass`) | `backend/app/crm/follow_up_task_sync.py:316` | Log exception context or handle explicit expected error types. |
| `CRM-0109` | **P3** | CRM & Leads | code_quality | Very long function `preview_import` (397 lines) | `backend/app/crm/import_service.py:494` | Extract logical phases into smaller testable functions. |
| `CRM-0111` | **P3** | CRM & Leads | code_quality | Very long function `confirm_import` (711 lines) | `backend/app/crm/import_service.py:896` | Extract logical phases into smaller testable functions. |
| `CRM-0115` | **P3** | CRM & Leads | code_quality | Very long function `create_lead` (285 lines) | `backend/app/crm/lead_service.py:774` | Extract logical phases into smaller testable functions. |
| `CRM-0119` | **P3** | CRM & Leads | code_quality | Very long function `update_follow_up_status` (212 lines) | `backend/app/crm/lead_service.py:1750` | Extract logical phases into smaller testable functions. |
| `CRM-0123` | **P3** | CRM & Leads | code_quality | Very long function `get_lead_timeline` (242 lines) | `backend/app/crm/lead_service.py:2444` | Extract logical phases into smaller testable functions. |
| `CRM-0124` | **P3** | CRM & Leads | code_quality | Very long function `get_team_oversight` (309 lines) | `backend/app/crm/lead_service.py:2799` | Extract logical phases into smaller testable functions. |
| `CRM-0125` | **P3** | CRM & Leads | code_quality | Silent exception swallow (`except ...: pass`) | `backend/app/crm/lead_service.py:795` | Log exception context or handle explicit expected error types. |
| `CRM-0127` | **P3** | CRM & Leads | code_quality | Very long function `generate_crm_quotation_pdf_bytes` (673 lines) | `backend/app/crm/quotation_pdf.py:450` | Extract logical phases into smaller testable functions. |
| `CRM-0128` | **P3** | CRM & Leads | code_quality | Silent exception swallow (`except ...: pass`) | `backend/app/crm/quotation_pdf.py:416` | Log exception context or handle explicit expected error types. |
| `CRM-0129` | **P3** | CRM & Leads | code_quality | Silent exception swallow (`except ...: pass`) | `backend/app/crm/quotation_pdf.py:377` | Log exception context or handle explicit expected error types. |
| `CRM-0130` | **P3** | CRM & Leads | code_quality | Silent exception swallow (`except ...: pass`) | `backend/app/crm/quotation_pdf.py:444` | Log exception context or handle explicit expected error types. |
| `CRM-0131` | **P3** | CRM & Leads | code_quality | Silent exception swallow (`except ...: pass`) | `backend/app/crm/quotation_pdf.py:278` | Log exception context or handle explicit expected error types. |
| `CRM-0136` | **P3** | CRM & Leads | code_quality | Silent exception swallow (`except ...: pass`) | `backend/app/crm/quotation_service.py:595` | Log exception context or handle explicit expected error types. |
| `CRM-0137` | **P3** | CRM & Leads | code_quality | Silent exception swallow (`except ...: pass`) | `backend/app/crm/quotation_service.py:670` | Log exception context or handle explicit expected error types. |
| `CRM-0141` | **P3** | CRM & Leads | code_quality | Very long function `list_salespeople` (204 lines) | `backend/app/crm/service.py:1038` | Extract logical phases into smaller testable functions. |
| `CRM-0143` | **P3** | CRM & Leads | code_quality | Silent exception swallow (`except ...: pass`) | `backend/app/leads/service.py:149` | Log exception context or handle explicit expected error types. |
| `CRM-0145` | **P3** | CRM & Leads | code_quality | Silent exception swallow (`except ...: pass`) | `backend/app/follow_ups/service.py:136` | Log exception context or handle explicit expected error types. |
| `CRM-0179` | **P3** | CRM & Leads | code_quality | Large React component (9144 LOC) | `frontend/src/pages/crm/CrmLeadsPage.tsx` | Decompose into smaller memoized subcomponents and custom hooks. |
| `CRM-0180` | **P3** | CRM & Leads | code_quality | Heavy `any` typing usage (45 occurrences) | `frontend/src/pages/crm/CrmLeadsPage.tsx` | Replace `any` with typed API response interfaces. |
| `CRM-0181` | **P3** | CRM & Leads | code_quality | Large React component (2667 LOC) | `frontend/src/pages/crm/LeadImportPage.tsx` | Decompose into smaller memoized subcomponents and custom hooks. |
| `CRM-0182` | **P3** | CRM & Leads | code_quality | Large React component (2808 LOC) | `frontend/src/pages/crm/PipelineSetupPage.tsx` | Decompose into smaller memoized subcomponents and custom hooks. |
| `CRM-0183` | **P3** | CRM & Leads | code_quality | Large React component (1935 LOC) | `frontend/src/pages/crm/SalespersonDistributionPage.tsx` | Decompose into smaller memoized subcomponents and custom hooks. |
| `CRM-0184` | **P3** | CRM & Leads | code_quality | Large React component (2752 LOC) | `frontend/src/pages/FollowUpsPage.tsx` | Decompose into smaller memoized subcomponents and custom hooks. |
| `CRM-0197` | **P3** | CRM & Leads | code_quality | Large React component (2942 LOC) | `frontend/src/pages/LeadsPage.tsx` | Decompose into smaller memoized subcomponents and custom hooks. |
| `FEED-0149` | **P3** | Feed & Notifications | code_quality | Silent exception swallow (`except ...: pass`) | `backend/app/feed/service.py:2349` | Log exception context or handle explicit expected error types. |
| `FEED-0150` | **P3** | Feed & Notifications | code_quality | Silent exception swallow (`except ...: pass`) | `backend/app/feed/service.py:1000` | Log exception context or handle explicit expected error types. |
| `FEED-0151` | **P3** | Feed & Notifications | code_quality | Silent exception swallow (`except ...: pass`) | `backend/app/feed/service.py:2092` | Log exception context or handle explicit expected error types. |
| `HRMS-0007` | **P3** | HRMS | code_quality | Very long function `_build_attendance_matrix_workbook_sync` (435 lines) | `backend/app/hrms/attendance_export_builder.py:201` | Extract logical phases into smaller testable functions. |
| `HRMS-0009` | **P3** | HRMS | code_quality | Very long function `build_monthly_attendance_excel` (215 lines) | `backend/app/hrms/attendance_export_builder.py:638` | Extract logical phases into smaller testable functions. |
| `HRMS-0010` | **P3** | HRMS | code_quality | Silent exception swallow (`except ...: pass`) | `backend/app/hrms/attendance_export_builder.py:727` | Log exception context or handle explicit expected error types. |
| `HRMS-0011` | **P3** | HRMS | code_quality | Silent exception swallow (`except ...: pass`) | `backend/app/hrms/attendance_export_builder.py:740` | Log exception context or handle explicit expected error types. |
| `HRMS-0013` | **P3** | HRMS | code_quality | Silent exception swallow (`except ...: pass`) | `backend/app/hrms/attendance_routes.py:158` | Log exception context or handle explicit expected error types. |
| `HRMS-0014` | **P3** | HRMS | code_quality | Silent exception swallow (`except ...: pass`) | `backend/app/hrms/attendance_routes.py:214` | Log exception context or handle explicit expected error types. |
| `HRMS-0015` | **P3** | HRMS | code_quality | Silent exception swallow (`except ...: pass`) | `backend/app/hrms/attendance_routes.py:299` | Log exception context or handle explicit expected error types. |
| `HRMS-0016` | **P3** | HRMS | code_quality | Silent exception swallow (`except ...: pass`) | `backend/app/hrms/attendance_routes.py:352` | Log exception context or handle explicit expected error types. |
| `HRMS-0017` | **P3** | HRMS | code_quality | Silent exception swallow (`except ...: pass`) | `backend/app/hrms/attendance_routes.py:654` | Log exception context or handle explicit expected error types. |
| `HRMS-0021` | **P3** | HRMS | code_quality | Very long function `punch_in` (210 lines) | `backend/app/hrms/attendance_service.py:643` | Extract logical phases into smaller testable functions. |
| `HRMS-0024` | **P3** | HRMS | code_quality | Very long function `get_calendar` (253 lines) | `backend/app/hrms/attendance_service.py:1023` | Extract logical phases into smaller testable functions. |
| `HRMS-0026` | **P3** | HRMS | code_quality | Very long function `submit_regularization` (193 lines) | `backend/app/hrms/attendance_service.py:1280` | Extract logical phases into smaller testable functions. |
| `HRMS-0030` | **P3** | HRMS | code_quality | Very long function `approve_regularization` (238 lines) | `backend/app/hrms/attendance_service.py:1672` | Extract logical phases into smaller testable functions. |
| `HRMS-0034` | **P3** | HRMS | code_quality | Very long function `check_geofence_status` (219 lines) | `backend/app/hrms/attendance_service.py:2198` | Extract logical phases into smaller testable functions. |
| `HRMS-0036` | **P3** | HRMS | code_quality | Very long function `get_all_employees_calendar` (453 lines) | `backend/app/hrms/attendance_service.py:2449` | Extract logical phases into smaller testable functions. |
| `HRMS-0038` | **P3** | HRMS | code_quality | Very long function `_assemble_calendar_matrix` (221 lines) | `backend/app/hrms/attendance_service.py:2666` | Extract logical phases into smaller testable functions. |
| `HRMS-0039` | **P3** | HRMS | code_quality | Silent exception swallow (`except ...: pass`) | `backend/app/hrms/attendance_service.py:2517` | Log exception context or handle explicit expected error types. |
| `HRMS-0040` | **P3** | HRMS | code_quality | Silent exception swallow (`except ...: pass`) | `backend/app/hrms/attendance_service.py:2530` | Log exception context or handle explicit expected error types. |
| `HRMS-0042` | **P3** | HRMS | code_quality | Silent exception swallow (`except ...: pass`) | `backend/app/hrms/employee_routes.py:98` | Log exception context or handle explicit expected error types. |
| `HRMS-0043` | **P3** | HRMS | code_quality | Silent exception swallow (`except ...: pass`) | `backend/app/hrms/employee_routes.py:113` | Log exception context or handle explicit expected error types. |
| `HRMS-0045` | **P3** | HRMS | code_quality | Silent exception swallow (`except ...: pass`) | `backend/app/hrms/expense_service.py:119` | Log exception context or handle explicit expected error types. |
| `HRMS-0046` | **P3** | HRMS | code_quality | Silent exception swallow (`except ...: pass`) | `backend/app/hrms/leave_routes.py:84` | Log exception context or handle explicit expected error types. |
| `HRMS-0048` | **P3** | HRMS | code_quality | Very long function `ensure_seeds` (197 lines) | `backend/app/hrms/leave_service.py:86` | Extract logical phases into smaller testable functions. |
| `HRMS-0053` | **P3** | HRMS | code_quality | Very long function `get_leave_adjustment_matrix` (203 lines) | `backend/app/hrms/leave_service.py:1325` | Extract logical phases into smaller testable functions. |
| `HRMS-0059` | **P3** | HRMS | code_quality | Very long function `build_monthly_payroll_excel` (379 lines) | `backend/app/hrms/payroll_export_builder.py:59` | Extract logical phases into smaller testable functions. |
| `HRMS-0060` | **P3** | HRMS | code_quality | Silent exception swallow (`except ...: pass`) | `backend/app/hrms/payroll_export_builder.py:146` | Log exception context or handle explicit expected error types. |
| `HRMS-0061` | **P3** | HRMS | code_quality | Silent exception swallow (`except ...: pass`) | `backend/app/hrms/payroll_export_builder.py:158` | Log exception context or handle explicit expected error types. |
| `HRMS-0062` | **P3** | HRMS | code_quality | Silent exception swallow (`except ...: pass`) | `backend/app/hrms/payroll_routes.py:776` | Log exception context or handle explicit expected error types. |
| `HRMS-0063` | **P3** | HRMS | code_quality | Silent exception swallow (`except ...: pass`) | `backend/app/hrms/payroll_routes.py:289` | Log exception context or handle explicit expected error types. |
| `HRMS-0064` | **P3** | HRMS | code_quality | Silent exception swallow (`except ...: pass`) | `backend/app/hrms/payroll_routes.py:608` | Log exception context or handle explicit expected error types. |
| `HRMS-0065` | **P3** | HRMS | code_quality | Silent exception swallow (`except ...: pass`) | `backend/app/hrms/payroll_routes.py:721` | Log exception context or handle explicit expected error types. |
| `HRMS-0068` | **P3** | HRMS | code_quality | Very long function `calculate_preview` (196 lines) | `backend/app/hrms/payroll_service.py:189` | Extract logical phases into smaller testable functions. |
| `HRMS-0071` | **P3** | HRMS | code_quality | Very long function `calculate_monthly_payroll` (570 lines) | `backend/app/hrms/payroll_service.py:688` | Extract logical phases into smaller testable functions. |
| `HRMS-0073` | **P3** | HRMS | code_quality | Silent exception swallow (`except ...: pass`) | `backend/app/hrms/payroll_service.py:523` | Log exception context or handle explicit expected error types. |
| `HRMS-0074` | **P3** | HRMS | code_quality | Silent exception swallow (`except ...: pass`) | `backend/app/hrms/payroll_service.py:538` | Log exception context or handle explicit expected error types. |
| `HRMS-0078` | **P3** | HRMS | code_quality | Silent exception swallow (`except ...: pass`) | `backend/app/hrms/rbac.py:1140` | Log exception context or handle explicit expected error types. |
| `HRMS-0081` | **P3** | HRMS | code_quality | Very long function `ensure_seeds` (209 lines) | `backend/app/hrms/service.py:73` | Extract logical phases into smaller testable functions. |
| `HRMS-0083` | **P3** | HRMS | code_quality | Silent exception swallow (`except ...: pass`) | `backend/app/hrms/service.py:1241` | Log exception context or handle explicit expected error types. |
| `HRMS-0084` | **P3** | HRMS | code_quality | Silent exception swallow (`except ...: pass`) | `backend/app/hrms/service.py:1255` | Log exception context or handle explicit expected error types. |
| `HRMS-0085` | **P3** | HRMS | code_quality | Silent exception swallow (`except ...: pass`) | `backend/app/hrms/service.py:958` | Log exception context or handle explicit expected error types. |
| `HRMS-0086` | **P3** | HRMS | code_quality | Silent exception swallow (`except ...: pass`) | `backend/app/hrms/service.py:1086` | Log exception context or handle explicit expected error types. |
| `HRMS-0093` | **P3** | HRMS | code_quality | Silent exception swallow (`except ...: pass`) | `backend/app/hrms/site_visit_service.py:458` | Log exception context or handle explicit expected error types. |
| `HRMS-0094` | **P3** | HRMS | code_quality | Silent exception swallow (`except ...: pass`) | `backend/app/hrms/site_visit_service.py:1428` | Log exception context or handle explicit expected error types. |
| `HRMS-0095` | **P3** | HRMS | code_quality | Silent exception swallow (`except ...: pass`) | `backend/app/hrms/site_visit_service.py:1268` | Log exception context or handle explicit expected error types. |
| `HRMS-0185` | **P3** | HRMS | code_quality | Large React component (1925 LOC) | `frontend/src/pages/hrms/AssetPage.tsx` | Decompose into smaller memoized subcomponents and custom hooks. |
| `HRMS-0186` | **P3** | HRMS | code_quality | Large React component (4566 LOC) | `frontend/src/pages/hrms/AttendancePage.tsx` | Decompose into smaller memoized subcomponents and custom hooks. |
| `HRMS-0187` | **P3** | HRMS | code_quality | Heavy `any` typing usage (38 occurrences) | `frontend/src/pages/hrms/AttendancePage.tsx` | Replace `any` with typed API response interfaces. |
| `HRMS-0188` | **P3** | HRMS | code_quality | Large React component (1803 LOC) | `frontend/src/pages/hrms/ExpensesPage.tsx` | Decompose into smaller memoized subcomponents and custom hooks. |
| `HRMS-0189` | **P3** | HRMS | code_quality | Large React component (3533 LOC) | `frontend/src/pages/hrms/LeavePage.tsx` | Decompose into smaller memoized subcomponents and custom hooks. |
| `HRMS-0190` | **P3** | HRMS | code_quality | Heavy `any` typing usage (15 occurrences) | `frontend/src/pages/hrms/LeavePage.tsx` | Replace `any` with typed API response interfaces. |
| `HRMS-0191` | **P3** | HRMS | code_quality | Large React component (3080 LOC) | `frontend/src/pages/hrms/PayrollPage.tsx` | Decompose into smaller memoized subcomponents and custom hooks. |
| `HRMS-0192` | **P3** | HRMS | code_quality | Large React component (4569 LOC) | `frontend/src/pages/hrms/SetupPage.tsx` | Decompose into smaller memoized subcomponents and custom hooks. |
| `HRMS-0193` | **P3** | HRMS | code_quality | Heavy `any` typing usage (30 occurrences) | `frontend/src/pages/hrms/SetupPage.tsx` | Replace `any` with typed API response interfaces. |
| `HRMS-0194` | **P3** | HRMS | code_quality | Large React component (3217 LOC) | `frontend/src/pages/hrms/SiteVisitPage.tsx` | Decompose into smaller memoized subcomponents and custom hooks. |
| `HRMS-0195` | **P3** | HRMS | code_quality | Heavy `any` typing usage (22 occurrences) | `frontend/src/pages/hrms/SiteVisitPage.tsx` | Replace `any` with typed API response interfaces. |
| `HRMS-0196` | **P3** | HRMS | code_quality | Empty catch block (5x) | `frontend/src/pages/hrms/SiteVisitPage.tsx` | Surface error banner/toast or log diagnostic details. |
| `TASKS-0153` | **P3** | Enterprise Tasks | code_quality | Silent exception swallow (`except ...: pass`) | `backend/app/tasks/recurring_worker.py:66` | Log exception context or handle explicit expected error types. |
| `TASKS-0156` | **P3** | Enterprise Tasks | code_quality | Very long function `list_tasks` (295 lines) | `backend/app/tasks/repository.py:501` | Extract logical phases into smaller testable functions. |
| `TASKS-0161` | **P3** | Enterprise Tasks | code_quality | Very long function `create_task` (233 lines) | `backend/app/tasks/service.py:1038` | Extract logical phases into smaller testable functions. |
| `TASKS-0163` | **P3** | Enterprise Tasks | code_quality | Very long function `update_task` (258 lines) | `backend/app/tasks/service.py:1272` | Extract logical phases into smaller testable functions. |
| `TASKS-0167` | **P3** | Enterprise Tasks | code_quality | Very long function `get_task_timeline` (208 lines) | `backend/app/tasks/service.py:2606` | Extract logical phases into smaller testable functions. |
| `TASKS-0177` | **P3** | Enterprise Tasks | code_quality | Silent exception swallow (`except ...: pass`) | `backend/app/tasks/service.py:905` | Log exception context or handle explicit expected error types. |
| `TASKS-0178` | **P3** | Enterprise Tasks | code_quality | Silent exception swallow (`except ...: pass`) | `backend/app/tasks/service.py:1801` | Log exception context or handle explicit expected error types. |
| `TASKS-0198` | **P3** | Enterprise Tasks | code_quality | Large React component (1725 LOC) | `frontend/src/pages/tasks/CreateTaskModal.tsx` | Decompose into smaller memoized subcomponents and custom hooks. |
| `TASKS-0199` | **P3** | Enterprise Tasks | code_quality | Large React component (1854 LOC) | `frontend/src/pages/tasks/RecurringScheduleModal.tsx` | Decompose into smaller memoized subcomponents and custom hooks. |

*Showing top 250 of 253 total findings. Full JSON export available via dashboard API `/api/details/findings`.*

---

## 6. Code Quality Hotspots

| Module | Severity | Metric | Value | File |
|--------|----------|--------|-------|------|
| Enterprise Tasks | P2 | `LOC` | 4913 | `backend/app/tasks/service.py` |
| CRM & Leads | P2 | `LOC` | 3109 | `backend/app/crm/lead_service.py` |
| HRMS | P2 | `LOC` | 2903 | `backend/app/hrms/attendance_service.py` |
| Feed & Notifications | P2 | `LOC` | 2847 | `backend/app/feed/service.py` |
| HRMS | P2 | `LOC` | 2717 | `backend/app/hrms/leave_service.py` |
| Enterprise Tasks | P2 | `LOC` | 2698 | `backend/app/tasks/repository.py` |
| CRM & Leads | P2 | `LOC` | 1752 | `backend/app/crm/import_service.py` |
| HRMS | P2 | `LOC` | 1743 | `backend/app/hrms/schemas.py` |
| HRMS | P2 | `LOC` | 1684 | `backend/app/hrms/site_visit_service.py` |
| CRM & Leads | P2 | `LOC` | 1664 | `backend/app/crm/quotation_service.py` |
| HRMS | P2 | `LOC` | 1608 | `backend/app/hrms/service.py` |
| HRMS | P2 | `LOC` | 1543 | `backend/app/hrms/payroll_service.py` |
| CRM & Leads | P2 | `CC:generate_crm_quotation_pdf_bytes` | 129 | `backend/app/crm/quotation_pdf.py:450` |
| HRMS | P2 | `CC:get_all_employees_calendar` | 123 | `backend/app/hrms/attendance_service.py:2449` |
| CRM & Leads | P2 | `CC:confirm_import` | 114 | `backend/app/crm/import_service.py:896` |
| HRMS | P2 | `CC:calculate_monthly_payroll` | 110 | `backend/app/hrms/payroll_service.py:688` |
| Enterprise Tasks | P2 | `CC:update_task` | 105 | `backend/app/tasks/service.py:1272` |
| HRMS | P2 | `CC:build_monthly_payroll_excel` | 98 | `backend/app/hrms/payroll_export_builder.py:59` |
| HRMS | P2 | `CC:_build_attendance_matrix_workbook_sync` | 76 | `backend/app/hrms/attendance_export_builder.py:201` |
| CRM & Leads | P2 | `CC:list_follow_ups` | 70 | `backend/app/follow_ups/repository.py:115` |
| CRM & Leads | P2 | `CC:preview_import` | 67 | `backend/app/crm/import_service.py:494` |
| CRM & Leads | P2 | `CC:create_lead` | 67 | `backend/app/crm/lead_service.py:774` |
| Enterprise Tasks | P2 | `CC:create_task` | 65 | `backend/app/tasks/service.py:1038` |
| CRM & Leads | P2 | `CC:resolve_customer_details` | 63 | `backend/app/crm/quotation_service.py:244` |
| Enterprise Tasks | P2 | `CC:bulk_action` | 63 | `backend/app/tasks/service.py:3323` |
| HRMS | P2 | `CC:get_leave_adjustment_matrix` | 62 | `backend/app/hrms/leave_service.py:1325` |
| CRM & Leads | P2 | `CC:get_lead_timeline` | 61 | `backend/app/crm/lead_service.py:2444` |
| CRM & Leads | P2 | `CC:update_follow_up_status` | 58 | `backend/app/crm/lead_service.py:1750` |
| CRM & Leads | P2 | `CC:list_salespeople` | 58 | `backend/app/crm/service.py:1038` |
| HRMS | P2 | `CC:build_monthly_attendance_excel` | 57 | `backend/app/hrms/attendance_export_builder.py:638` |
| HRMS | P2 | `CC:get_calendar` | 56 | `backend/app/hrms/attendance_service.py:1023` |
| HRMS | P2 | `CC:_to_asset_read` | 55 | `backend/app/hrms/asset_service.py:310` |
| HRMS | P2 | `CC:to_tracking_session_read` | 54 | `backend/app/hrms/site_visit_service.py:293` |
| HRMS | P2 | `CC:approve_regularization` | 53 | `backend/app/hrms/attendance_service.py:1672` |
| CRM & Leads | P2 | `CC:generate_quotation_pdf` | 53 | `backend/app/crm/quotation_service.py:1448` |
| HRMS | P2 | `CC:check_geofence_status` | 49 | `backend/app/hrms/attendance_service.py:2198` |
| HRMS | P2 | `CC:update_leave_type` | 49 | `backend/app/hrms/leave_service.py:534` |
| HRMS | P2 | `CC:list_employee_locations` | 49 | `backend/app/hrms/service.py:1203` |
| Feed & Notifications | P2 | `CC:update_post` | 49 | `backend/app/feed/service.py:1401` |
| Enterprise Tasks | P2 | `CC:list_tasks` | 46 | `backend/app/tasks/repository.py:501` |

---
*Report generated automatically by Inhyma QA Command Engine (`qa_dashboard/engine.py`).*
