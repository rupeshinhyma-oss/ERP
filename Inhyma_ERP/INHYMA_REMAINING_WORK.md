# INHYMA ERP — REMAINING WORK & POST-LAUNCH ENHANCEMENT ROADMAP

**Date:** 2026-11-05  
**Target System:** Inhyma Enterprise ERP (`Inhyma_ERP`)  
**Blocking P0 / P1 / P2 Issues Remaining:** **0 (All Fixed & Verified)**

---

## 1. Status of Remediated Items

All **P0 (Critical Security)**, **P1 (High Functional / Build / Service)**, and **P2 (Medium SSO / UI / Test Infrastructure)** issues discovered during the autonomous engineering audit have been fixed directly in the codebase and verified via automated tests:

- **Fixed P0-1:** Added `Depends(get_current_user)` to `app/agents/routes.py` (16 endpoints).
- **Fixed P0-2:** Added `Depends(get_current_user)` to `app/industrial_zones/routes.py` (16 endpoints).
- **Fixed P0-3:** Added `Depends(get_current_user)` to 9 unauthenticated endpoints in `app/sales/routes.py` (`/sales/discount-payments` and `/sales/deleted-orders` + aliases).
- **Fixed P1-1:** Fixed `AgentService` (`app/agents/service.py`) and `IndustrialZoneService` (`app/industrial_zones/service.py`) `BaseRepository.create(**data)`, `update(instance, **update_data)`, and `delete(instance)` signatures.
- **Fixed P1-2:** Fixed `HrmsExpenseService.create_expense` category active validation in `app/hrms/expense_service.py`.
- **Fixed P1-3:** Fixed outbound federation credential isolation in `app/federation/erp_main_client.py`.
- **Fixed P1-4:** Fixed SQLite test engine schema initialization (`Base.metadata.create_all` + `conn.commit()`) in `app/database/engine.py`.
- **Fixed P1-5:** Fixed `AttendancePage.tsx` `punch-in-button` initial disabled deadlock when `coords === null`.
- **Fixed P1-6:** Fixed `TechnicalTaskDetailPage.test.tsx` `PaginationMeta` (`current_page: 1`) so `npm run build` (`tsc -b && vite build`) succeeds with zero errors.
- **Fixed P2-1 to P2-5:** Fixed `ssoBridge.ts`, `ecosystemSession.ts`, `DateRangePicker.tsx`, `StockAdjustmentPage.tsx`, and `HrmsDay35PolicyEngine.test.tsx`.

---

## 2. Non-Blocking Post-Launch Enhancements (P3)

### 2.1 Frontend Code-Splitting & Bundle Chunk Optimization (P3)
- **Current State:** `npm run build` succeeds cleanly in 9.76s, producing a single main bundle chunk (`dist/assets/index-Dp9A7te5.js` at 4,025 kB minified / 923 kB gzip) alongside separate chunks for `xlsx` (429 kB) and `html2canvas` (201 kB).
- **Recommended Enhancement:**
  1. Convert route-level page imports in `frontend/src/App.tsx` to `React.lazy(() => import(...))` wrapped in `<Suspense>`.
  2. Configure `build.rollupOptions.output.manualChunks` in `frontend/vite.config.ts` to split `hrms`, `crm`, `inventory`, `purchase`, and `sales` into domain chunks (< 350 kB each).
  3. Unify `import("../lib/api")` in `frontend/src/lib/purchaseApi.ts` to a static import so Vite does not emit a mixed static/dynamic import notice.

### 2.2 PostgreSQL Geo-Distance Index for High-Volume Site Visit Logs (P3)
- **Current State:** Haversine distance calculations for HRMS Attendance and Site Visits run in Python over active office locations (fast for < 100 offices).
- **Recommended Enhancement:** If site visit historical queries scale beyond 1M+ rows, add a composite B-tree index on `(employee_id, visit_date, status)` in `hrms_site_visits`.

### 2.3 React Router v7 Future Flags Opt-In (P3)
- **Current State:** Vitest logs informational React Router v6 deprecation warnings (`v7_startTransition` and `v7_relativeSplatPath`).
- **Recommended Enhancement:** Pass `future={{ v7_startTransition: true, v7_relativeSplatPath: true }}` to `<BrowserRouter>` in `src/main.tsx` and `<MemoryRouter>` in test helpers.

