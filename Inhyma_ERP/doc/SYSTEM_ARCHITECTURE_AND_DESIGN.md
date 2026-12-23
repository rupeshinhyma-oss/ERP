# Inhyma_ERP — System Architecture & Design Specification

**System Role:** India Distribution, Production Planning, B2B Accounts & Field Service Engineering  
**Architecture Type:** Modular Async Monolith (FastAPI) + React 18 SPA (Vite) + WebSocket Real-Time Event Bus  
**Database:** PostgreSQL (Supabase Cloud Pooler / Dedicated Database Schema)  
**Location:** `Inhyma_ERP/`

---

## 1. System Topology & Architectural Pattern

`Inhyma_ERP` manages domestic India distribution, B2B corporate customer directories, stock reconciliation, and field service dispatching.

```mermaid
flowchart TD
    subgraph Client["Client Tier (React 18 SPA - Port :5174)"]
        UI["React 18 Pages & Modals"]
        BL["Autocomplete & Autofill Blocker"]
        WL["Wheel Scroll Value Lockout"]
        WS_CLI["Live WebSocket Client"]
    end

    subgraph AppTier["FastAPI Application Tier (Port :8002)"]
        MW["Middleware (CORS, Rate Limiting, Security)"]
        COMP["Companies & Intelligence Service"]
        GEO["Cascading Geography Engine"]
        STK["Stock & Adjustment Engine (A4 PDF)"]
        TSK["Technical Tasks & Dispatch Service"]
        DEP["Internal Deprovisioning Endpoint"]
        WS_MGR["WebSocket Connection Manager"]
    end

    subgraph Storage["Persistence & Caching"]
        DB[(PostgreSQL: inhyma_erp)]
        CACHE[(Redis / Memory Cache)]
        STORAGE[(Supabase Storage / Local Uploads)]
    end

    UI --> MW
    MW --> COMP
    MW --> GEO
    MW --> STK
    MW --> TSK
    MW --> DEP
    COMP --> DB
    GEO --> DB
    STK --> DB
    TSK --> DB
    DEP --> DB

    COMP -. Broadcast .- WS_MGR
    WS_MGR -. Real-time Mutations .-> WS_CLI
    STK --> STORAGE
```

---

## 2. Core Domain Architectures

### 2.1 B2B Company Domain & Extended Corporate Intelligence
- **Entity Overview:** Complete legal, commercial, and operational profile for domestic clients and suppliers.
- **Extended Intelligence Matrix:**
  - `pincode`: 6-digit postal code.
  - `district_id`: Relational foreign key referencing `districts.id`.
  - `company_category`: Corporate categorization (`Manufacturer`, `Trader`, `OEM`, `Service`).
  - `product_manufacture_or_supply`: In-depth goods manufactured or supplied.
  - `machines_buying_from`: Competitor and vendor intelligence tracking for machinery.
  - `spares_buying_from`: Intelligence tracking for spare parts and tooling.
  - `products_interested`: Target demand and product interest areas.
  - `gst_registration_date`: Tax authority registration timestamp.
  - `age_of_company`: Operational tenure in years.
  - `social_media`: Dynamic JSON matrix `[{"platform": "LinkedIn", "url": "https://..."}, ...]` with an interactive repeater in the UI.

### 2.2 Cascading Geographic Hierarchy (State ➔ District ➔ City)
- **Hierarchical Dependency:** Strict 3-level geographical cascade:
  1. `State` (`/masters/states/lookup`) unlocks `District`.
  2. `District` (`/masters/districts/lookup?state_id=...`) unlocks `City`.
  3. `City` (`/masters/cities/lookup?district_id=...&state_id=...`) filters cities belonging to that district.
- **Cascading Reset:** Changing State resets District and City; changing District resets City.
- **Dynamic City Creation:** Adding a custom city on the fly automatically persists with parent `state_id` and `district_id`.

### 2.3 Inventory, Multi-Warehouse Stock Matrix, Re-Order Engine & Stock Transaction Ledger
- **Master-Joined 9-Warehouse Stock Matrix (`/product-stock/list` & `/reports/stock-transactions`):** Left-outer-joins active `Product` master (`is_active == True`, `is_deleted == False`) with `ProductStock` across 3 operational branches (`Mumbai`, `Ahmedabad`, `Indore`) × 3 stock buckets (`Physical` `#f5d5da`, `Transit` `#eee9dc`, `Ordered` `#dcdcdc`), surfacing the full catalog (`881` items) with cascading `Category` -> `Sub Category` filters, `breakup_flags`-driven `(i)` badges, and FIFO booked-order / expected-consignment breakup modals.
- **Per-Product 5-Source Stock Transaction Ledger (`/stock-transaction/list/:id`):** Chronologically aggregates all non-deleted inventory movements for a product across **Sale Orders**, **Stock Adjustments**, **Confirmed Local Purchases**, **Received/Closed Import Consignments**, and **Inter-Warehouse Stock Transfers** (`StockTransactionDetailPage.tsx`), with `AVAILABLE QTY` KPI, deep-linked document titles + bold party names, IST timestamps, and `.xlsx`/`.csv` export.
- **Branch-Scoped Product Re-Order Matrix (`/reports/re-order`):** 16-column shortfall planning engine evaluating `branch_total = physical + transit + ordered` against `reorder_level` and `minimum_order_quantity` (`MOQ`) for `Mumbai` (default), `Ahmedabad`, `Indore`, or `All`, with inline `PATCH` editing and FIFO consignment allocation inspection.
- **Stock Adjustment & Stock Transfer Vouchers:** Formal reconciliation vouchers (`Stock IN` / `Stock OUT`) and atomic inter-warehouse `StockTransfer` movements (`from_warehouse` -> `to_warehouse`), backed by client-side A4 PDF generation (`jsPDF` + `jspdf-autotable`).

### 2.4 Technical Tasks, Field Service Dispatch & Payments Engine (`/payments`)
- **Field Service Tickets:** Service call dispatch tracking machine models, serial numbers, warranty status, and problem descriptions.
- **Workflow Progression:** `Pending` $\rightarrow$ `Allotted` $\rightarrow$ `Under Process` $\rightarrow$ `Completed` / `Cancelled`.
- **Searchable Technician Allotment:** Technician assignments linked to employee roster.
- **Dedicated Payments Module (`/payments`):**
  - **Financial Summary Strip:** Dynamic KPI cards for `TOTAL PAYMENT` (aggregate service charges across all chargeable tasks), `PAID` (total collected in emerald green `#16a34a`), and `DUE` (outstanding balance in slate `#0f172a`).
  - **Dual Tab Architecture:** `Pending` (unpaid or partially paid tasks) and `Completed` (fully reconciled payments).
  - **Dual Amount Visualization:** Clear separation between billable service charge (`Chargable: ₹...`) and payment status (`Paid: ₹...` / `Due: ₹...`).
  - **Payment Collection & Recording Modal:** Live balance due computation, payment mode selection (*Company Acc*, *Self collect*, *UPI / QR*, *Cheque*, *Cash*, *Bank Transfer*), UTR/cheque reference, receipt document upload, and automated call log history generation (`call_type="Payment Collected"`).
- **Navigation & Workflow Streamlining:**
  - Integrated directly into the **`TASK`** sidebar navigation under `Technical Tasks` with custom `₹` currency icon (`IconIndianRupee`).
  - Deprecated and removed legacy `Gatepass` navigation link to maintain a focused task execution dashboard.
- **Zero-Synthetic-Data Enforcement:** Strict repository-wide policy banning automated mock/fake data generation scripts. Preserves authentic system users (`User A, B, C, D`, `Admin`) and ensures honest zero states across all tables.

### 2.5 Customer Relationship Management (CRM) Full Suite & Branded Quotation Engine (`/crm`)
- **Complete Inbound Lead Acquisition:** Multi-channel capture (`IndiaMart`, `Website`, `Exhibition`, `Cold Call`, `Referral`, etc.) with comprehensive lead intelligence (company, contacts, priority, deal valuation, estimated closing dates).
- **Dynamic Lifecycle Pipeline Stages:** Configurable progression stages (`PipelineStage`) with SLA targets, color coding, and win/loss qualification tracking.
- **Interactive Drag-and-Drop Kanban Board:** Visual stage board with real-time deal movement, optimistic drag feedback, and stage sum metrics.
- **Bulk CSV/Excel Import Wizard:** Self-service data onboarding with header fuzzy matching, custom column mapping, preview validations, and duplicate prevention.
- **Round-Robin Sales Distribution Engine:** Automated rules assigning incoming leads fairly across sales team members by geography, source, or rotation index.
- **360° Lead Activity Timeline:** Unified timeline consolidating chronological interaction events (phone calls, meetings, notes, stage advancements, quotation dispatches, and linked tasks).
- **1-Click B2B Company Master Conversion:** Converts qualified leads into permanent enterprise `Company` accounts in the B2B directory, retaining full contact rosters and historical context.
- **Workforce Task Synchronization:** Setting follow-up deadlines auto-provisions assigned tickets in the Workforce Task module with bidirectional linkbacks.
- **Branded ReportLab Quotation PDF & Auto-Attached Product Specification Links (`quotation_pdf.py`, `quotation_service.py`):** Server-side ReportLab engine generating official A4 sales quotations (`GET /api/v1/crm/quotations/{id}/pdf`) with corporate headers, `150x110` pt aspect-ratio-preserved Product Gallery photograph thumbnails (`photo:<idx>` Base64 reference normalization), itemized pricing, tax breakdowns, commercial terms, signature blocks, and automatic clickable `Specification PDF: <filename>` hyperlinks pointing directly to DB-stored Product Master specification documents. Saved quotation cards inside the Lead Detail Drawer (`CrmLeadsPage.tsx`) expose `View Details & History`, `Download PDF` (single authoritative PDF action with redundant `View PDF` removed), `Email`, and `WhatsApp` in a responsive `flexWrap` action bar.

### 2.6 Purchase Management & Costing Engine (`/purchase/localpurchase` & `/purchase/importpurchase`)
- **Local Purchase Orders:** Full domestic PO workflow with overhead expense absorption (Freight, Handling, Insurance). Calculates dynamic itemized landing costs via the Expense Factor formula and supports atomic inventory stock-in into destination warehouses.
- **Import Consignments:** Multi-currency international purchase tracking with live exchange rates, shipping logistics (`Ordered Date` capped at `maxDate="today"`, `ETD Origin Date` / `ETA Port Date` / `Expected Arrival Date` anchored to `minDate=effectiveCreatedDate`), automatic **`Expected Arrival Date = ETA Port Date + 5 days`** editable default (`addDaysToDDMMYYYY(val, 5)` on `ImportPurchasePage.tsx` and `eta_port_date + timedelta(days=5)` fallback on `POST /api/v1/purchase/import-orders` & `POST /api/v1/purchase/import-orders/import` when omitted, while keeping the `<DatePicker />` unlocked and freely editable), Indian Customs statutory tariff computation (Assessable Value, BCD, SWS 10%, IGST), and dual landing cost matrices (with vs. without statutory duty/tax).
- **Multi-Line Bulk CSV/Excel Import Engine (`POST /api/v1/purchase/local-orders/import` & `POST /api/v1/purchase/import-orders/import`):**
  - Both Local Purchase (`LocalPurchasePage.tsx`) and Import Purchase (`ImportPurchasePage.tsx`) integrate the shared `ImpExpDropdown` (`SAMPLE FILE`, `IMPORT` column-mapping `WizardModal`, `EXPORT` UTF-8 BOM CSV) and `ImportSummaryPanel`.
  - Multi-line invoices/consignments in `.csv` or `.xlsx` uploads are grouped by `Invoice No.` / `Inv. / Con. No.`, validated against live Supplier, Warehouse, and Product masters, costed through the server landing-rate engine, isolated per invoice/consignment via nested SQLAlchemy savepoints (`db.begin_nested()`), and checked against duplicate invoice/consignment numbers.
- **Uploaded Invoice File Streaming & Zero-Synthetic-PDF Policy:**
  - Dedicated endpoint `GET /api/v1/purchase/import-orders/{purchase_id}/bill-file` streams the **actual uploaded file** attached by the operator in the Add/Edit form.
  - Zero-synthetic PDF policy strictly prohibits generating mock or fabricated invoice PDFs.
  - Multi-format viewer (`ImportPurchasePdfPage.tsx`): renders PDFs in native browser `<iframe>`, images with centered preview, and Word/Excel documents (`.docx`, `.xlsx`) as direct download cards with zero-state notices.
  - Supports `Authorization: Bearer <token>` and `?token=<access_token>` query auth for seamless embedding.
  - **Closed State Action Menu Lock:** When an import consignment reaches `closed` status, the row action menu (`⋮`) is strictly locked to show **ONLY** `Download Purchase`, stripping Edit, Confirm, and Delete operations.

### 2.7 Sales Proforma Invoices & Commercial Terms (`/proforma-invoice/list`)
- Formal B2B quotation and Proforma Invoice lifecycle with independent Billing and Shipping address routing.
- Extended commercial terms: payment terms, delivery timelines, transport carrier, dispatch port, and dynamic RTGS/NEFT corporate bank detail embedding.
- Automatic intra-state (CGST+SGST) vs. inter-state (IGST) tax resolution based on dispatch and delivery state combinations.

### 2.8 Database-Driven Workflow Rules Engine (`app_workflow_rules`)
- Universal status transition framework replacing hardcoded status graphs.
- Enforces role-based permissions (`purchase.local.status`, `purchase.import.status`, `proforma.status`) alongside granular module stage gates (`proforma.{approve,confirm,cancel,manage}`, `saleorder.{confirm,approve,accounts,warehouse,cancel,manage}`) before permitting entity state mutations.

### 2.9 Federated Authentication, Central Verification & Password Synchronization
- **Central Session Routing & Graceful Login:** Spoke login authenticates locally and simultaneously establishes an ecosystem session with `ERP_Main`. If a user is not authorized for Inhyma, they are redirected automatically to their assigned spoke or to the Central Control Plane. If a recent password change hasn't synced locally, the verified central session completes authentication via SSO handover.
- **Bi-Directional Password Synchronization:** Local password changes (`/auth/change-password` and `/users/{id}/reset-password`) are securely transmitted to `ERP_Main` via `POST /internal/users/password` using internal service credentials, fanning out updates across the ecosystem.
- **Bi-Directional `Display Name` Synchronization:** Local `display_name` updates (`PATCH /api/v1/users/{id}`) push best-effort to `ERP_Main` via `push_profile_to_erp_main()` (`POST /api/v1/internal/users/profile`), which updates `GlobalUser` / `PlatformAdmin` centrally and fans out to peer ERPs; conversely, `ERP_Main` `display_name` updates re-provision active memberships via `POST /api/v1/internal/users/provision`, updating `existing.display_name` locally.
- **Fail-Closed Central Session Verification:** Inbound SSO handover logins verify the central session against ERP_Main's live database via `verify_ecosystem_session()`. Revoked or suspended accounts cannot bypass security checks.
- **Central Identity Protection:** User email addresses are locked to the central control plane (`enforce_central_identity`), preventing local edits from breaking global SSO mappings.

### 2.10 Multi-Identifier Spoke Recognition & Resilient SSO Switching
- **Multi-Identifier Spoke Resolution:** The SSO handover route (`/auth/sso-handover`) accepts any registered alias for the spoke (`{"inhyma", "erp-01", settings.ERP_KEY, settings.ERP_INSTANCE_ID}`). This eliminates cross-ERP switching failures when ERP_Main issues access grants under varying keys.
- **Super Administrator Omnipresence:** Users holding central `super_admin` or `platform_admin` roles are exempt from spoke restriction checks, guaranteeing unconditional administrative access across all nodes.
- **Watcher Polling Loop Protection:** Frontend session watcher (`ecosystemSession.ts`) distinguishes between an unauthenticated state (`notFound: true`) and an active revocation (`revoked: true`). Unauthenticated states retain local sessions and do not trigger infinite reload loops.
- **SSO Switching Fallbacks:** `ssoBridge.ts` passes the caller's target path (`/login?sso_handover=...`) and gracefully falls back to direct navigation if the destination already holds a valid local session.

### 2.11 Workforce Recurring Tasks Scheduling Engine & Automated Worker
- **Dedicated Recurring Sub-Tab (`/tasks`):** Centralized view displaying scheduled repeating tasks, recurrence cadences, active status toggles, and next execution clocks.
- **Flexible Recurrence Scheduling:** Supports Daily, Weekly on selected days, Monthly on specific dates, and custom Cron schedules with interval math.
- **Background Daemon Worker (`recurring_worker.py`):** Asynchronous background worker inspecting active schedules, instantiating transactional tasks upon schedule maturity (`next_run_at <= utcnow()`), applying checklist blueprints and watchers, and advancing execution timestamps safely.
- **Manual Trigger & Lifecycle Management:** Supervisors can manually trigger immediate task creation outside schedule windows, pause running schedules, or archive completed recurring workloads.

### 2.12 Product Sync Integration (Yinglima -> Inhyma) & Relational Provisioning Adapter
- **Cross-ERP Product Sync Adapter:** Connects China Sourcing (`Yinglima_ERP`) with India Distribution (`Inhyma_ERP`) over authenticated REST APIs.
- **Dynamic Dependency Auto-Provisioning:** If an incoming product references a Category, Subcategory, Brand, UOM, or Tax rate not yet present in Inhyma, the adapter automatically provisions the relational master record before inserting the product, ensuring zero foreign key collisions.
- **Deterministic Pagination & Real-Time Broadcast:** Enforces standard `limit` parameter handling, newest-first sorting (`created_at DESC`), and WebSocket push event dispatching (`PRODUCT_SYNCED`) to notify all active client sessions.

### 2.13 Sales Process & Sales Order Lifecycle Architecture (`/sales/process`)
- **Add & Edit Sales Order Engine (`SaleProcessForm.tsx`):**
  - **Proforma Invoice Parity:** Built with strict feature and design parity with `ProformaInvoicesPage.tsx`, ensuring uniform commercial terms, drawer modals, calculation standards, and entity resolution.
  - **Dynamic Masters Integration:** Utilizes `useMasterNames` to dynamically pull active master lists from `/masters/warehouses`, `/masters/payment-terms`, `/masters/transports`, and `/masters/additional-charges`, seamlessly merging them with standard operational fallbacks.
  - **Slide-Over Drawers:**
    - `AddCompanyDrawer`: Integrated alongside `ClientNameAutocomplete` to rapidly register new B2B client profiles without navigating away.
    - `EditAddressDrawer`: Integrated into Billing and Shipping address cards to customize dispatch addresses non-destructively for the order.
  - **Warehouse-Aware Stock Protection & Real-Time Alerts:**
    - Queries `/inventory/product-stock?limit=500` for the selected warehouse (`mumbai`, `ahmedabad`, `indore`).
    - If user enters quantity exceeding available stock: displays prominent top banner (`data-testid="alert-exceeded-stock"`), in-table warning alert, red input border, red warning badge (`Qty: ... ⚠️ Exceeds Available!`), and blur toast warnings.
  - **Grey-Locked Calculation Cells (`#f8fafc`):**
    - Line-item HSN, Taxable Amount, GST %, GST Amount, and Total are readOnly, styled with grey locked styling, dynamically computed as `(unit_price - unit_discount) * quantity`.
  - **Combobox Upward Placement (`placement="up"`):**
    - Combobox dropdowns within table rows open upward, eliminating overflow clipping and scrollbar issues in tables.
  - **Self-Pickup Automation:**
    - Automatically hides Row 3 (Destination, Delivery Type, Delivery Charge) when Transport Name is `Self Pickup` / `Self Pick-up` and relaxes delivery validations.
  - **Default Status Invariant:**
    - Newly created sales orders default to `status: "pending"`.
  - **Payload & Schema Harmonization:**
    - Dual field synchronization (`buyer_name` + `company_name`, `transport_name` + `transporter_name`, `expected_delivery_date` + `delivery_date`, `city`, and `state`) ensures 100% interoperability with backend Pydantic models.

### 2.14 Machine-Spares Compatibility & Component Association Architecture
- **Domain Modeling:** Products are classified by `product_type` (`Machine` vs. `Spare Part`).
- **Relational Mapping (`product_machine_spares`):**
  - High-performance relational join table (`machine_id`, `spare_part_id`, `remarks`, `created_at`) backed by composite uniqueness constraints.
  - Multi-machine compatibility: Standard spare parts (bearings, belts, heating elements) can be simultaneously linked to multiple distinct machine models.
  - Dedicated Machine Spares Page (`MachineSparesModal` / `/masters/products/machine-spares/:machineId`):
    - `Selected` tab: Shows strictly mapped spare components for this machine with rapid unlinking.
    - `All Spare Parts` tab: Global 11-column spare catalog with debounced keyword search and quick `+ Add` / `✓ Added` mapping actions.
- **SideDrawer Elevated Action Header & Saved Specification Link:**
  - `SideDrawer.tsx` features a top-right `headerActions` slot positioning primary editing controls (`Edit Product`) next to the drawer close icon.
  - Machine products display an embedded **Spare Parts** section detailing linked parts with direct `Manage Spare Parts →` routing.
  - **DB-Backed Specification Document Architecture (`product_specification_documents`):** Product Master replaces the legacy rich-text specification editor with direct PostgreSQL `BYTEA` document storage (`POST /api/v1/masters/products/specification-document`), saves the generated public document URL (`specification_doc_url`) on `products`, renders the clickable saved link in the Product Details View drawer (`drawer-specification-link`), and automatically transfers that link into CRM Sales Quotations and embeds clickable hyperlinks inside generated ReportLab Quotation PDFs.
- **Master Catalog Safety:**
  - Row-level `Delete` action button removed from the Product Master list view (`ProductListPage.tsx`) to guard against accidental deletion of core catalog records.

---

## 3. Frontend Architecture & Platform Hardening

### 3.1 Global Autocomplete & Autofill Blocker (`lib/autocompleteBlocker.ts`)
- Continuously enforces `autocomplete="off"`, `autocapitalize="off"`, `spellcheck="false"`, `data-lpignore="true"` (LastPass blocker), and `data-form-type="other"` (1Password/Bitwarden disabler) across all DOM elements via a `MutationObserver`.
- Capture-phase `focusin` listener intercepts user interactions before browser suggestion tooltips render, permanently removing floating black tooltip bubbles (e.g. `ABC packaging`).

### 3.2 Wheel Scroll Value Lockout & Spin-Button Elimination
- Document-level passive `wheel` listener blurs `input[type="number"]` elements on mouse wheel scroll.
- Universal CSS removes webkit outer/inner spin buttons and sets `-moz-appearance: textfield`.

---

## 4. Directory Layout

```
Inhyma_ERP/
├── backend/
│   ├── app/
│   │   ├── companies/            # B2B company models, routes, intelligence schemas
│   │   ├── crm/                  # CRM leads, pipelines, Kanban, distribution, quotations
│   │   ├── masters/cities/       # City master with cascading state_id & district_id
│   │   ├── masters/districts/    # District lookup and relations
│   │   ├── masters/states/       # State lookup and relations
│   │   ├── inventory/            # Product Stock matrix, Re-Order engine, 5-source Stock Transactions ledger, Adjustments & Transfers
│   │   ├── products/             # Product models, specs, machine-spares, and sync_adapter (Yinglima)
│   │   ├── purchase/             # Local & Import PO models, costing, streaming & routes
│   │   ├── sales/                # Proforma invoices, Sales Orders, Gatepass, Discount Payments & routes
│   │   ├── tasks/                # Workforce tasks, Jira board & recurring_worker.py
│   │   ├── common/workflow.py    # Database-driven workflow transition validator
│   │   ├── suppliers/            # Supplier directory with mandatory calling number
│   │   ├── technical_tasks/      # Field service tickets, sequential task_number, call/task logs & payments
│   │   ├── technician_operations/# Spare parts gatepass stock conservation, wallet ledger & machine warranty
│   │   ├── api/v1/internal_users.py # Spoke user deprovisioning endpoint
│   │   ├── events/               # WebSocket connection manager & broadcast
│   │   ├── feed/                 # Internal broadcast announcements & 1-to-1 employee messaging
│   │   ├── hrms/                 # Attendance, Leave, Assets, Expenses, Site Visits, Payroll & RBAC
│   │   ├── rbac/                 # Departments & Permissions (super_admin + user + technician system roles)
│   │   └── users/                # Unified employee & user directory + ERP_Main identity sync
│   ├── alembic/                  # Database migrations (single-head invariant, head z9t8d9e0f1a2)
│   ├── scripts/                  # Idempotent bootstrap seed.py (420 unique bootstrap permissions / 425 entries, 3 system roles) & maintenance utilities
│   └── tests/                    # SQLite-isolated backend test suites (conftest.py live-DB guard)
├── frontend/
│   ├── src/
│   │   ├── components/           # UI design tokens, SideDrawer, ActionMenu, Kanban, Pagination
│   │   ├── lib/                  # autocompleteBlocker.ts, api.ts, purchaseApi.ts, workflowRules.ts
│   │   ├── pages/                # Companies, Suppliers, LocalPurchase, ImportPurchase,
│   │   │                         # ProductStockPage, StockTransactionDetailPage, ProductReorderPage,
│   │   │                         # SaleProcessList, DiscountPaymentsPage, crm/*, tasks/TasksPage,
│   │   │                         # TechnicianOperationsPage, FinancialPlanningReportPage, CargoOverviewPage,
│   │   │                         # technicalTasks/{TechnicalTasksPage,TechnicalTaskDetailPage,PaymentsPage}
│   │   ├── styles/               # style.css, productStock.css, technicalTasks.css, payments.css
│   │   ├── App.tsx               # App lifecycle, routes & blocker initialization
│   │   └── main.tsx              # Wheel scroll lockout listener
│   └── package.json
└── doc/                          # System documentation
```

---

## 5. Machine Identifiers vs. Dynamic Human Branding

To achieve complete decoupling between infrastructure routing and organizational branding:

1. **Unique Machine Identifier (`erp-01`):**
   - The backend instance identifier `ERP_INSTANCE_ID = "erp-01"` is defined in [`backend/app/core/config.py`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/backend/app/core/config.py).
   - Used for inter-ERP service-to-service authentication, health reporting, and identity sync across the ecosystem.

2. **Public Branding Contract (`GET /organizations/public` & `/organizations/logo`):**
   - Unauthenticated endpoint serving `{ company_name, legal_name, logo_url, logo_data, erp_id }` (`logo_url` and `logo_data` are `null` when no logo is configured or after **Remove Logo**).
   - `GET /organizations/logo` streams DB-backed logo bytes (or returns `404` when absent); `POST /organizations/logo` and `DELETE /organizations/logo` (`organization.manage`) replace/clear `logo_data`/`logo_url` and clean up old branding files via `delete_stored_file`.

3. **Dynamic Single Source of Truth (`ERP Settings -> Company Name & Logo`):**
   - The human-facing brand name and logo are never hardcoded in static public assets (`/logo.png`, `/favicon.svg` removed).
   - Frontend components synchronize via `getCachedBrandName()`, `getCachedBrandLogo()`, `subscribeBrandLogo()`, and cross-tab `storage` events; when removed or unset, ERP Settings, sidebar header, login header, and browser tab favicon (`BLANK_FAVICON_URL`) render blank white cleanly, and **Change PNG Logo** preserves the prior logo until upload succeeds.

---

## 6. Database Connection Resilience & Production Security

1. **PgBouncer / Supabase Transaction Pooler Statement Cache Auto-Disable:**
   - In [`app/database/engine.py`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/backend/app/database/engine.py), `_statement_cache_must_be_disabled()` automatically detects port 6543 / PgBouncer and sets `statement_cache_size=0` on asyncpg, preventing PostgreSQL `DuplicatePreparedStatementError`.
2. **Production HTTPS Origin Protection & Mixed Content Elimination:**
   - In [`ecosystemSession.ts`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/lib/ecosystemSession.ts) and [`ssoBridge.ts`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/lib/ssoBridge.ts), `isLocalhost()` guards prevent fallback to insecure `http://localhost:*` URLs when served on HTTPS domains (Render, custom domains).

---

## 7. Frontend UI Standard: Universal Filter Control Architecture

To ensure consistent ergonomics, styling, and predictable state across all ERP modules:

1. **Benchmark Reference ([`Companies.tsx`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/pages/Companies.tsx#L5628)):**
   - Header filter toggle buttons across all 20+ modules conform to the exact visual specification of the Companies page filter.
2. **Design Tokens & Constraints:**
   - **Color:** `#556987` solid background (hover `#475569`), invariant across active/open states (never changes to primary blue).
   - **Geometry:** `padding: 8px 14px; border-radius: 6px; border: none; box-shadow: 0 2px 4px rgba(0, 0, 0, 0.1);`.
   - **Dimensions:** Auto width and height (`width: auto; height: auto; min-width: unset`). Removed fixed square dimensions (`38px x 38px`, `min-width: 36px`, etc.).
   - **Iconography:** 16×16px SVG funnel polygon (`points="22 3 2 3 10 12.46 10 19 14 21 14 12.46 22 3"`).
   - **Clean Button Model:** Counter badges and notification dots inside buttons are eliminated to preserve uniform dimensions.
3. **State Invariant:**
   - All filter panels, cards, and drawers are initialized closed (`useState(false)`). Filter panels only expand upon explicit user interaction.

---

## 8. Central Ecosystem Federation & Spoke Resilience

To ensure high availability across multi-ERP control planes (Central ERP_Main, Inhyma, Yinglima):

1. **Candidate URL Discovery (`erp_main_api_base_urls()`):**
   - Combines `ERP_MAIN_URL`, `ERP_MAIN_API_BASE_URL`, `ERP_MAIN_ISSUER`, and `ERP_MAIN_JWKS_URL`.
   - In production, localhost defaults are deprioritized in favor of remote URLs to eliminate configuration drift.
2. **Outbound IPv4 Binding (`_client_for_erp_main`):**
   - Outbound HTTP transports bind to IPv4 (`0.0.0.0`) to avoid unreachable AAAA routing failures on platforms (such as Render) lacking outbound IPv6.
3. **Sleeping Free-Tier Wake-Up Budget:**
   - `SSO_HANDOVER_VERIFY_TIMEOUT_SECONDS` is set to **40 seconds**, accommodating the cold-start spin-up latency of sleeping free-tier control plane containers.
   - Retry loops apply exponential backoff (0.6s to 5.0s) exclusively for transient network errors and 5xx/429 status codes; definite answers (200, 404) terminate immediately.
4. **Stale Session Tolerance (`SSO_HANDOVER_STALE_OK_SECONDS = 900`):**
   - If ERP_Main remains unreachable after exhaustive retries, previously active sessions verified by this ERP within the last 15 minutes are honored from in-memory cache (`_from_cache: True`), preventing user lockouts during transient network blips.
5. **Observability Endpoint (`GET /api/v1/health/federation`):**
   - Provides runtime inspection of live ERP_Main connectivity, probe latencies, environment, and configuration warnings without leaking secrets.

---

## 9. Inbound Email Processing & Atomic Database Deduplication

1. **Database-Backed State (`email_inbound_processed`):**
   - Mail polling deduplication is persisted directly in PostgreSQL (`message_id TEXT PRIMARY KEY, processed_at TIMESTAMP`).
   - Volatile local JSON files are completely eliminated, preventing historical quotation re-creation and runaway AI token consumption upon container reboots.
2. **Atomic Inbound Claiming (`_claim_message_id`):**
   - Uses `INSERT INTO email_inbound_processed ... ON CONFLICT (message_id) DO NOTHING`.
   - Thread-safe and process-safe across multiple background workers.
3. **Cold-Start Baseline:**
   - On the first deployment against a fresh database, emails older than 30 minutes are automatically marked processed to prevent historical message flooding.

---

## 10. Idempotent Deployment & First-Install Seed Protection

1. **Deploy Guard (`BOOTSTRAP_FORCE_RESET`):**
   - On container startup or deployment, [`scripts/seed.py`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/backend/scripts/seed.py) verifies if user accounts already exist.
   - If users are present, bootstrap admin creation, password updates, status toggles, and role link overrides are skipped completely. The active database state is treated as authoritative.
   - Emergency resets require setting `BOOTSTRAP_FORCE_RESET=true` explicitly in environment variables.
2. **Master Geography Protection:**
   - Geography seed scripts verify whether country records already exist, avoiding redundant re-seeding cycles on every release.

---

## 11. Frontend UI Standard: Computed Fields "Grey and Locked" Pattern & Universal Empty States

### 11.1 Auto-Calculated and Locked Fields (`.calc-locked`)
To eliminate ambiguity between user-editable inputs and system-calculated or formula-derived values across forms (Local Purchase, Import Purchase, Product Master):

1. **Design Tokens & Specification:**
   - **Background:** `#e9ecef` (light slate grey, immediately recognizable as non-editable compared to pure `#ffffff` user inputs).
   - **Border:** `1px solid #cbd5e1` (slate-300).
   - **Text Color:** `#475569` (slate-600) with `font-weight: 600`.
   - **Interaction:** `cursor: not-allowed`, `user-select: none`.
   - **Iconography:** Optional lock indicator (🔒 or SVG lock icon) on summary cards and expense loading fields.
   - **Dark Mode Token:** `[data-theme="dark"] .calc-locked` (`background: #1e293b; border-color: #334155; color: #94a3b8;`).

2. **Standard CSS Classes ([`style.css`](file:///c:/Users/Inhyma%20Solutions/OneDrive/Desktop/ERP/Inhyma_ERP/frontend/src/styles/style.css)):**
   - `.calc-locked`: Standard class applied to read-only `<input>` elements or `<td>` table cells.
   - `.calc-locked-wrapper`: Flexbox input wrapper with styled prefix/suffix adornments (e.g. `₹` currency symbol, `%` symbol, and lock indicator).
   - `.calculated-field`: Legacy alias maintaining backward compatibility.

3. **Domain Applications:**
   - **Local Purchase Costing:**
     - `Total Of All Expenses` = $\sum(\text{Packing} + \text{Transport} + \text{Offloading})$
     - `% Loading Expense (VB)` = $(\text{Total Expenses} / \text{Invoice Total Without GST}) \times 100$
     - Table columns: `item_total`, `expense_per_unit`, `unit_landing_rate`, `total_landing_rate`.
   - **Import Purchase Customs Costing:**
     - Computed summary cards: `Total Expenses`, `Invoice Total Value (INR)`, `Gross Total Landing (INR)`, `% Loading Expense (VB)`, `Loading Amount per CBM`.
     - Customs Matrix columns: `unit_landing_rate_vb`, `unit_landing_rate_cb`, and line totals.
   - **Product Master:**
     - Dimensions: `packaging_unit_cbm` ($(\text{Length} \times \text{Width} \times \text{Height}) / 1,000,000$).
     - Multi-package totals: `packageTotals.cbm`, `net`, `gross`.

4. **Locked Formula Fields vs. Editable Auto-Defaulted Fields:**
   - Strictly formula-derived monetary/CBM outputs (`Purchase Invoice Total Value (INR)`, `Total Expenses`, `Gross Total Landing (INR)`, line-item landing rates) use `.calc-locked` (`#e9ecef` + lock icon) and cannot be typed into.
   - Smart operational defaults that operators must remain free to adjust—such as Import Purchase **`Expected Arrival Date`** auto-defaulting to **`ETA Port Date + 5 days`**—render as standard unlocked `#ffffff` `<DatePicker />` inputs without `.calc-locked`, preserving manual operator overrides (`expectedArrivalCustomizedRef`).

### 11.2 Universal Empty State Standard (`"No Data"`)
1. **Rule of Engagement:**
   - When a data table has completed loading and contains zero matching records, the empty state row MUST display the exact, standardized message: **`"No Data"`**.
   - Fragmented variations (`"No records found."`, `"No suppliers found."`, `"No user accounts found."`, `"No soft-deleted records found."`) are prohibited.
2. **Implementation Pattern:**
   - Full column span: `<td colSpan={columnCount} style={{ textAlign: "center", padding: "36px", color: "#64748b" }}>No Data</td>` or `<TableMessageRow colSpan={columns.length}>No Data</TableMessageRow>`.

---

## 12. Zero-Layout-Shift Floating Toast Architecture & Deprecation of Static In-Page Banners

### 12.1 Architectural Problem & Rationale
Legacy web forms often rendered static inline banners (`.banner`, `.banner-success`, `.banner-danger`, `.error-banner`) directly above cards or form inputs upon saving or error states. This pattern caused severe user-experience degradation:
1. **Jarring Layout Shifts (High Cumulative Layout Shift - CLS):** An inline banner pushes all underlying form controls downward by 40–80 pixels when mounted, causing user mis-clicks and disorientation.
2. **Visual Clutter:** Green or red banners occupied permanent vertical real estate until manually closed or navigated away.
3. **Screen Real Estate Wastage:** On mobile devices or smaller desktop viewports, inline banners push submit buttons below the fold.

### 12.2 Modern Floating Toast Architecture (`toast.tsx`)
Inhyma ERP standardized on an asynchronous floating toast system mounted at the top-level app boundary:
1. **Fixed Viewport Overlay (`.toast-container`):**
   - Positioned fixed at `top: 20px; right: 20px; z-index: 99999;`.
   - Floating notifications do not occupy document flow, guaranteeing **Cumulative Layout Shift = 0**.
2. **Toast Token & Design Specifications:**
   - **Success (`.toast-success`):** Emerald green background (`#059669` / `#10b981`), white bold typography, checkmark icon (`✓`).
   - **Error (`.toast-error`):** Crimson red background (`#dc2626` / `#ef4444`), white typography, alert icon (`✕` / `⚠`).
   - **Warning (`.toast-warning`):** Amber background (`#d97706`), dark slate typography.
   - **Info (`.toast-info`):** Slate blue background (`#2563eb`), white typography.
   - **Typography & Geometry:** Font size `14px`, `font-weight: 500`, padding `12px 18px`, border radius `8px`, with soft drop-shadow (`box-shadow: 0 10px 15px -3px rgba(0, 0, 0, 0.1), 0 4px 6px -4px rgba(0, 0, 0, 0.1)`).
3. **Lifecycle & Micro-Interactions:**
   - **Auto-Dismiss:** Automatically fades out and unmounts after `3500ms` (3.5 seconds).
   - **Manual Dismiss:** Interactive close button (`×`) for instant dismissal.
   - **Hover Pausing:** Pauses auto-dismiss countdown when the user hovers over the notification to read complex error messages.

### 12.3 Accessible Graceful Degradation Pattern
To ensure screen readers, assistive technology, and automated unit test suites (`@testing-library/react`, Vitest) that assert on banner roles (`role="alert"`) or error messages continue to function seamlessly:
- Legacy inline `<Banner>` components render their DOM elements in **`visually-hidden`** mode:
  ```css
  .banner, .error-banner, .success-banner {
    position: absolute;
    width: 1px;
    height: 1px;
    padding: 0;
    margin: -1px;
    overflow: hidden;
    clip: rect(0, 0, 0, 0);
    white-space: nowrap;
    border: 0;
  }
  ```
- Additionally, `<Banner>` mounts a `useEffect` trigger that automatically dispatches the message to `useToast()` if provided.
- This guarantees 100% test compatibility (zero broken tests across 160+ unit tests) and full WCAG accessibility while giving end users an ultra-smooth, modern floating toast experience.

---

## 13. Universal Page Header, Action Buttons Standard & Filter Hierarchy

### 13.1 Page Header Geometry & Spacing
To ensure pixel-perfect vertical alignment and zero visual discrepancies across all ERP modules:
1. **Container Padding (`.page`):** Standardized to `padding: 12px 20px;`, establishing a consistent 20px horizontal margin matching the edges of tables, filter panels, and KPI cards.
2. **Page Header Spacing (`.page-header`):** Standardized with `margin-bottom: 16px; display: flex; justify-content: space-between; align-items: center;`.
3. **Phantom Gap Elimination:** Feedback banner wrapper elements are conditionally rendered only when an error or success message exists (`{(error || success) && ...}`), preventing empty vertical voids below headers.

### 13.2 Universal Header Action Buttons (`.page-header-actions`)
All primary and secondary actions in top-level page headers adhere to a strict universal geometry:
1. **Geometry & Font Tokens:**
   - Exact `height: 35px !important;` (`min-height: 35px; max-height: 35px; box-sizing: border-box;`).
   - Exact `border-radius: 6px !important;`.
   - Typography: `font-size: 13px !important; font-weight: 600 !important; line-height: 1 !important;`.
   - Layout: `display: inline-flex !important; align-items: center !important; justify-content: center !important; gap: 10px !important;`.
2. **Targeted Controls & Export/Import Theme:** Applied uniformly across `.btn-filter-toggle` (`#556987`, always positioned before Export), `.btn-add-new`, `.btn-quick-add`, `.btn-imp-exp` / `.stock-btn-export` / `.reorder-btn-export` (golden-amber `#f59e0b`, hover `#d97706`, 14×14 vector download SVG on standalone `Export` buttons, and 26×26 `.imp-exp-icon-badge` vector SVG badges inside `Imp / Exp` dropdowns), and `.btn-bulk-actions`.
3. **Dropdown Popover Isolation:** Dropdown menu buttons inside absolute popovers (`.page-header-actions div[style*="absolute"] button`) are explicitly isolated with `height: auto !important; min-height: unset; justify-content: flex-start !important;` so menu item layout remains unconstrained.

### 13.3 Filter-Above-KPI Architectural Hierarchy
Across all listing and operational views containing KPI summary statistics, the DOM and visual hierarchy places filter panels **directly above** KPI metric summary cards:
1. **User Workflow Rationale:** Users refine their search and scoping criteria before analyzing aggregated numerical totals. Placing filters above KPI cards ensures users intuitively understand that the metrics below reflect the active filter parameters.
2. **Implemented Modules:**
   - **Payments:** Filter Panel ➔ 3 Top KPI Cards (`TOTAL PAYMENT`, `PAID`, `DUE`) ➔ Data Table.
   - **Sale Process:** Filter Panel ➔ 6 Top KPI Summary Cards ➔ Status Tabs & Table.
   - **Price List:** Filter Panel ➔ 4 Top KPI Cards ➔ Table.
   - **Import Purchase:** Filter Panel ➔ Dynamic Workflow KPI Cards ➔ Status Tabs & Table.
   - **Product Stock:** Machine Lookup & Warehouse Filters ➔ KPI Strip ➔ Data Table.
   - **Discount Payments:** Filter Panel ➔ 3 Top KPI Cards ➔ Table.
   - **Technical Tasks:** Filter Panel ➔ Status Tabs & Main Card.

### 13.4 Minimalist Header Standard
To eliminate visual clutter on high-frequency operational pages, verbose descriptive subtitles under main page headings (e.g. on `Trash.tsx` and `Audit.tsx`) are removed, keeping page titles bold, focused, and immediately scannable.

---

## 14. Database Migration Governance & Container Deployment Lifecycle

### 14.1 Alembic Single-Head Invariant
- **Single-Head Contract:**
  - Automated tests (`tests/test_migrations_match_models.py::test_single_migration_head`) strictly enforce `len(heads) == 1`.
  - Divergent branches generated by independent feature developments must be reconciled with an explicit merge migration (e.g., `alembic/versions/d32a657d3f2f_merge_inventory_and_crm_heads.py`).
- **Idempotent DDL Design (`sa.inspect`):**
  - Migration scripts inspect the database metadata via `sa.inspect(conn)` before executing `op.create_table` or `op.add_column`, ensuring safe re-execution on production databases with pre-existing schemas.

### 14.2 Container Bootstrapping Pipeline (`server.py`)
During Render/Docker container boot, `python server.py` executes a four-phase initialization pipeline:
1. **RB-03 Version Reconciliation (`scripts.reconcile_alembic_version`):**
   - Detects orphaned or corrupt version hashes in `alembic_version` table and re-aligns them with applied schema state.
2. **Schema Upgrade (`alembic upgrade heads`):**
   - Executes `alembic upgrade heads` (plural), upgrading all active branch heads to current state without terminating container execution on branch divergences.
3. **Idempotent Bootstrap Seeding (`scripts.seed`):**
   - Provisions strictly the 3 system roles (`super_admin` displayed as `Admin`, `user` displayed as `User`, and `technician` displayed as `Technician`), all `503` unique active bootstrap permissions (`503` entries in `seed.py` through Migration `cc33dd44ee55` and HRMS/CRM redesign `548d603`, granted 100% to `super_admin` while stripping `EXCESSIVE_DEFAULT_USER_HRMS_CODES` from default `user`), geography, and default super-admin credentials on fresh install only—never seeding hardcoded business departments.
4. **ASGI Process Launch (`uvicorn app.main:app`):**
   - Starts API server with DNS resilience and graceful shutdown signal handlers.

---

## 15. Environment-Isolated Cross-ERP URL Resolution & Zero-Hardcoded-Port Architecture

1. **Zero Hardcoded Host or Port Fallbacks:**
   - Neither backend (`app/core/config.py`, `app/inquiries/routes.py`) nor frontend (`vite.config.ts`, `src/lib/ssoBridge.ts`, `src/lib/ecosystemSession.ts`, `src/components/EcosystemSwitcher.tsx`) embeds hardcoded `localhost`, `127.0.0.1`, or port (`5170`, `5173`, `5174`, `8000`, `8001`, `8002`) URLs.
   - Local development reads peer addresses from `.env` / `.env.defaults` (`VITE_CONTROL_PLANE_URL`, `VITE_CONTROL_PLANE_API_URL`, `VITE_CENTRAL_AUTH_API`, `VITE_YINGLIMA_URL`, `VITE_YINGLIMA_API_URL`, `VITE_INHYMA_URL`, `VITE_INHYMA_API_URL`, `VITE_PORT`, `VITE_API_PROXY_TARGET`); Render deployments read from Render's injected environment variables.
2. **Strict Local vs Cloud Origin Parity (`sanitizeEnvMatchedUrl`):**
   - Even when local developers and Render cloud instances share a single `ERP_Main` database whose `erp_instances.base_url` rows hold `https://*.onrender.com/dashboard`, `ERP_Main` (`landing.py`) prioritizes `<KEY>_FRONTEND_URL` from its active environment and rejects cross-environment DB URLs (`LOCAL` vs `PRODUCTION`).
   - On the client, `sanitizeEnvMatchedUrl()` verifies that every SSO landing redirect (`routeForCentralSession`, `enforceCentralLanding`) and switcher target (`planSwitch`, `erpUrlFor`, `controlPlaneUrl`) belongs to the same network class as `window.location.hostname`—blocking `localhost` <-> `*.onrender.com` jumps while adapting `localhost` hostnames to the active LAN IP when accessed over Wi-Fi/LAN.

---

## 16. Pytest Live-Database Isolation, Engine-Level Supabase Guard, Colleague QA Sweeper & Canonical RBAC Bootstrap

1. **Dual-Layer In-Memory SQLite Pytest Guard (`backend/tests/conftest.py` + `app/database/engine.py`):**
   - `conftest.py` never calls `load_dotenv(..., override=True)`. Whenever `DATABASE_URL` is unset or targets `supabase.com` / `supabase.co` (unless `ALLOW_LIVE_DB_TESTS=1`), `conftest.py` forces `DATABASE_URL="sqlite+aiosqlite:///:memory:"` and `ENVIRONMENT="test"` before `app.core.config.settings` loads.
   - `get_engine()` in `app/database/engine.py` enforces a second hard runtime guard: whenever `pytest` is loaded in `sys.modules` (and `ALLOW_LIVE_DB_TESTS != "1"`), any `supabase.com` / `supabase.co` URL—even if loaded early from `.env`—is forcibly diverted to `sqlite+aiosqlite:///:memory:`.
2. **Automatic Colleague Workstation QA Sweeper & Canonical 3-Role Bootstrap (`legacy_qa_guard.py`, `scripts/seed.py`, `z5c6d7e8f9a0`, `z2a3b4c5d6e7`):**
   - `app/core/legacy_qa_guard.py` (`purge_retired_qa_files()`) runs automatically on `pytest` startup and local FastAPI server startup to sweep and delete any lingering untracked/copied copies of all 45 retired synthetic-QA scripts and live-DB test modules on developer/colleague workstations after `git pull`, backed by idempotent DB cleanup migration `z5c6d7e8f9a0_purge_synthetic_pytest_artifacts.py`.
   - `scripts/seed.py` seeds strictly three `is_system=True` roles (`super_admin` = `Admin`, `user` = `User`, and `technician` = `Technician`) and `503` unique active bootstrap granular permissions (`503` entries in `BOOTSTRAP_PERMISSIONS` through Migration `cc33dd44ee55` + `548d603`, with savepoint-guarded idempotent grants in `rbac/repository.py`, `503` transient DB mapping in `core/exception_handlers.py`, and `{ idempotent: true }` client retries in `Rbac.tsx`); all other organizational departments are created dynamically by administrators (`is_system=False`). Across `/rbac` and `/users`, module cards align strictly with left-sidebar navigation sections (`NAV_PERMISSION_SECTIONS`), sort semantically (`sortModulePermissions`), and support live search filtering (`filterNavPermissionSections`).
   - **Zero-Permission DB Isolation & Real-Time `PERMISSIONS_UPDATED` Sync (`auth/service.py`, `rbac/routes.py`, `users/routes.py`, `AppShell.tsx`, `HrmsRouteGuard`):** `verify_access_token()` never resurrects stale JWT `perms` or `"*"` claims for DB users holding `UserRole` or `UserPermission` rows when `live_permissions` is empty; RBAC/role mutations publish `PERMISSIONS_UPDATED` on `user:{id}`, while the frontend auto-saves Departments (`PUT /rbac/roles/{id}/permissions/bulk`) and User Overrides (`PUT /rbac/users/{id}/permissions/bulk`) without manual Save buttons and reacts immediately via WebSocket, HTTP `403`, focus, cross-tab `storage`, and 5s navigation sync.
3. **HRMS Soft-Delete Non-Recreation (`app/hrms/service.py`, `app/hrms/leave_service.py`):**
   - `ensure_seeds()` checks total row counts (including soft-deleted records) across `HrmsLocation`, `HrmsLeaveType`, `HrmsExpenseCategory`, `HrmsHoliday`, and `HrmsLeavePlan` so user-deleted defaults never re-create on subsequent requests.

---

## 17. System-Wide Active-Only Cross-Module Extraction & Historical Reference Architecture

1. **Two-Boundary Lifecycle Contract:**
   - **Boundary 1 (Own Management Views):** Every Master and Directory module (`Product Master`, all 28 `MasterPage` catalogs, `Companies`, `Suppliers`, `Buyers`, `Users`, `Positions`, HRMS `Setup`, CRM `Pipeline Setup` & `Salesperson Configuration`, HRMS `Payroll`) loads **both** `Active` and `Inactive` records in its own unfiltered management view so `Active (N)` and `Inactive (M)` tabs and re-activation toggles work without regression.
   - **Boundary 2 (Cross-Module Extraction):** Whenever any operational, reporting, commercial, CRM, HRMS, directory, or search module extracts records from another module, **strictly `Active` records are returned and validated**.
2. **Bidirectional Dynamic Filter Translation (`app/common/base_repository.py`):**
   - `BaseRepository._apply_dynamic_filters` inspects real SQLAlchemy columns (`self.model.__table__.columns`, avoiding Python `@property` descriptors such as `Product.is_active`) and bidirectionally translates `?status=active|inactive` and `?is_active=true|false` across `RecordStatus` tables (`products`, `banks`, `warehouses`, all 28 masters) and boolean `is_active` tables (`companies`, `suppliers`, `buyers`).
3. **Active-Only Lookups, Matrices & Non-Destructive Shipment Planning:**
   - All 28 `app/masters/*/service.py` `/lookup` & `/dropdown` methods, cascading geography repositories (`CityRepository`, `DistrictRepository`), `ProductService.get_machine_spares_universal_view()`, `GET /api/v1/inventory/product-stock`, `GET /api/v1/inventory/product-reorder`, `PriceListRepository`, `ProductGallery.tsx`, `search_universal` (`/search`), and `?active_only=true` directory/HRMS endpoints filter strictly to active records.
   - *(Note on `Inhyma_ERP` `z6e7f8a9b0c1`:)* Shipment Planning UI (`Planning.tsx`, `types/planning.ts`), `/api/v1/planning` routes, and `planning.*` permissions were subsequently removed in `Inhyma_ERP`; only internal SQLAlchemy models remain referenced by `sales/service.py` (`/sales/planning-consignments`) and `trash/service.py`.
4. **Frontend Shared Hooks & Historical / Cancellation Safety:**
   - `useLookup` (`includeInactive = false` default), `useSearchableLookup` (`src/lib/lookups.ts`), and `productSearchCache.ts` (`prefetchMasterProducts`, `fetchMasterProducts`) enforce both `?status=active` query parameters and client-side `isRecordActive` filtering, while edit forms retain `item.id === currentSelectedId` so historical selections display cleanly.
   - Single-record `GET /api/v1/.../{id}` endpoints remain unrestricted for historical orders/PDFs, and `StockService.find_product(..., require_active=False)` / `get_warehouse(..., require_active=False)` during order cancellation (`_release_stock`) allows reversing stock on historical orders even if a SKU or warehouse was deactivated afterwards.

---

## 18. `Display Name` Primary Identity & Internal-Only `Username` Governance

1. **Internal-Only `users.username` Schema Preservation:**
   - `users.username` remains intact in PostgreSQL with automatic backend generation (`_generate_unique_username`) and multi-identifier login resolution (`UserRepository.get_by_identifier` supporting email, mobile phone, or internal username), guaranteeing zero breakage to historical references or existing credentials.
   - All user-facing UI surfaces (`Users.tsx` directory table, Create/Edit User modals, View User drawer, Reporting Manager dropdowns, `Rbac.tsx` override banners, and `/profile` `Profile.tsx`) omit `Username` / `@username` and enforce **`Display Name *`** (`minLength=1`, `maxLength=200`) as the primary required identity field.
2. **End-to-End `Display Name` Resolution Chain:**
   - `User.full_name` (`app/users/models.py`), `ProfileResponse` (`app/auth/schemas.py`), and `CurrentUser.actor_label` (`app/auth/service.py`) resolve `display_name` first (`display_name -> first/middle/last -> username -> employee_code`).
   - Cross-module pickers (`GET /api/v1/companies/sales-persons`, `GET /api/v1/tasks/assignees`, `SearchableUserSelect.tsx`, `Companies.tsx`) and transactional actor stamps (Proforma Invoices, Sales Orders, Local/Import Purchases, Stock Adjustments, Inquiries, Technical Tasks, Technician Operations, Shipment Planning change logs, CRM Leads/Follow-Ups, HRMS modules & Excel exports, and Trash) consistently display and stamp `display_name` first, while scoped repositories match `{display_name, full_name, username}` so historical records remain visible.

---

## 19. Technical Tasks Lifecycle, Granular RBAC & Technician Wallet Auto-Sync Architecture

1. **Separated Independent & Granular Multi-Module RBAC (`w0b1c2d3e4f5`, `x1c2d3e4f5a6`, `y1d2e3f4a5b6`, `z4c5d6e7f8a9`, `z5d6e7f8a9b0`, `z6e7f8a9b0c1`, `z7f8a9b0c1d2`, `z8a9b0c1d2e3`):**
   - Enforces completely independent RBAC modules across **Technical Tasks** (`16` permissions: `technicaltask.{view,pending.view,approved.view,completed.view,cancel.view,create,bulk_action,action.view,call_logs.view,approve,complete,cancel,reopen,update,delete,manage}`), **Payments** (`9` permissions: `payment.{view,pending.view,completed.view,create,delete,action.view,details.view,update,manage}`), **Technician Gatepass & Wallet Management** (`20` permissions: `technician_operations.{view,gatepasses.view,gatepass.create,gatepass.return,gatepass.draft_so,gatepass.create_so,gatepass.link_so,gatepass.print,gatepass.details,wallets.view,wallet.create,wallet.balances.view,wallet.collect,wallet.handover,wallet.expense,warranty.view,warranty.create,warranty.validate,update,manage}` — removing redundant `technician_operations.create`), and **Companies** (`11` permissions: `company.{view,quick_add,create,update,delete,export,import,bulk_action,grade_edit,potential_edit,manage}`, strictly isolated from `supplier.*`), while removing the unused **Shipment Planning** UI, router, and `9` `planning.*` permissions (`z6e7f8a9b0c1`). Internal cross-module sync/lookups continue functioning without requiring sibling module UI permissions.
   - Synchronized end-to-end across sidebar navigation (`nav.ts`), WebSocket subscriptions (`app/events/channels.py`), FastAPI route dependencies (`require_any_permission`), and React tab/header/menu visibility (`TechnicalTasksPage.tsx`, `TechnicalTaskDetailPage.tsx`, `PaymentsPage.tsx`, `TechnicianOperationsPage.tsx`).
   - Technician dropdowns resolve active Users assigned to the fixed `Technician` `SYSTEM` department via `GET /api/v1/rbac/technicians/lookup` (`Depends(get_current_user)`), alongside `/masters/cities/lookup` and `/masters/call-types/lookup`.
2. **Sequential `task_number`, Call Logs & Immutable Lifecycle Logs (`z6d7e8f9a0b1`):**
   - `technical_tasks.task_number` (`INTEGER`, indexed) assigns sequential human-readable ticket numbers (`#1`, `#2`, ...) resolved interchangeably with UUIDs via `TechnicalTaskRepository.resolve_task()`.
   - `technical_task_logs` records an immutable lifecycle audit trail (`Create Technical Task`, `Approve Technical Task`, `Complete Technical Task`, `Cancel Technical Task`, `Reopen Technical Task`, `Record Task Payment`, `Update Technical Task`) surfaced alongside technician `Telecall` / `Physical Visit` call logs on `/technical-task/detail/:id`.
3. **Doc-Compliant 5-Tab State Machine & Viewport-Centered Fixed Modals:**
   - Technical Tasks (`/technical-task/list`) exposes the 5 clean service-lifecycle tabs (`All`, `Pending`, `Approved`, `Completed`, `Cancel`), removing the redundant `Payment Pending` tab while routing unpaid chargeable collections exclusively to `/payments` (legacy `Payment Pending` rows normalize automatically to `Completed`).
   - `Pending` ➔ **`Approved`** (mandatory `task_allotted_to`, approver commercial overrides, Onsite-only `scheduled_visit_date`, separate `approver_remarks`).
   - `Approved` ➔ **`Completed`** (*Free* tasks go directly to `Completed` with `technician_remarks`; *Chargeable* tasks branch on payment collection: `No (Pending in Payments)` ➔ `status="Completed"`, `payment_status="Pending"` tracked in `/payments`, `Yes` ➔ `status="Completed"`, `payment_status="Paid"` via `Company Acc` or `Self collect`) OR **`Cancel`** (strictly mandatory `cancel_remarks`).
   - `.tech-modal-overlay` and `.tech-modal-card` in `technicalTasks.css` are unscoped fixed overlays (`position: fixed; inset: 0; z-index: 2000`) so workflow modals always open centered inside `<main className="page">` with inline `status-modal-error` validation banners.
4. **Payments Stage Tabs, Cancelled-Task Exclusion & `Self collect` Wallet Auto-Sync / Reversal:**
   - `/payments` (`PaymentsPage.tsx`) exposes `All (<all_count>)`, `Pending (<pending_count>)`, and `Completed (<completed_count>)` tabs with slate `TOTAL PAYMENT` (`#0f172a`), emerald `PAID` (`#16a34a`), and crimson red **`DUE`** (`#dc2626`) KPI cards, strictly excluding `Cancel` / `Cancelled` tasks via NULL-safe `func.coalesce` SQL predicates.
   - Whenever a payment is recorded with `payment_mode == "Self collect"` (during task completion or `/payments` `Record Payment`), `TechnicalTaskService._sync_self_collect_wallet()` atomically inserts an idempotent `VERIFIED` `COLLECTION` `TechnicianWalletTransaction` (`TXN-TECH-YYYY-NNNN-XXXX`) linked by `technical_task_id` for immediate field-cash reconciliation in `/technician-operations`; cancelling or deleting the task invokes `_reverse_self_collect_wallet()` to remove stale wallet balances.

---

## 20. Technician Ops & Wallet — Physical Stock Conservation, Sales Order Bridge & Machine Warranty Architecture (`z7e8f9a0b1c2`)

1. **Physical Warehouse Stock Conservation Invariant (`technician_operations/*`, `sales/service.py`):**
   - **Outward Gatepass Issuance (`POST /gatepasses`):** Validates physical warehouse availability and deducts `quantity_issued` via `StockService.apply_stock_delta(..., delta=-qty)` (`409 Conflict` on shortage), stamping `warehouse_name` and `stock_deducted=True`.
   - **Return Reconciliation (`POST /gatepasses/{id}/return`):** Enforces `quantity_returned + quantity_consumed <= quantity_issued` (`400 Bad Request`). Restores positive deltas of `RETURNED_GOOD` units back to the dispatch warehouse (`stock_returned_qty`), quarantines `RETURNED_DEFECTIVE` units without inflating saleable stock, and flags `so_required=True` whenever non-warranty spare parts are consumed.
   - **Sales Order Pre-Fill Bridge & Zero Double-Deduction (`/sales/process/add?gatepass_id=<uuid>`, `POST /sales/orders`):** `SaleProcessForm.tsx` loads `GET /gatepasses/{id}/draft-so` (Warehouse, Company, Addresses, Remarks, and consumed spare parts with `HSN`, `GST %`, `Qty`, `Rate`) and submits `technician_gatepass_id`. In `SaleService`, `_get_gatepass_held_credits` credits gatepass-held stock during physical availability checks, `_release_gatepass_stock_for_order` releases the gatepass hold immediately before `_take_stock` deducts once for the Sales Order (`stock_billed_released_qty`), and `_link_gatepass_to_order` marks the gatepass `CLOSED`. Cancelling or soft-deleting the linked Sales Order invokes `_rehold_and_unlink_gatepass_for_order` to re-hold stock and reopen `so_required=True` (`PARTIALLY_RETURNED`).
2. **Automatic Sales Order Machine Serial -> `MachineWarranty` Sync:**
   - `SaleService._sync_machine_warranties()` automatically registers/updates `MachineWarranty` policies whenever a `SaleOrder` is created or updated with `SaleOrderItem.serial_numbers`, while `/technician-operations/warranty/validate` and `/technical-tasks/lookup/serial/{serial}` fall back to historical `SaleOrderItem.serial_numbers`.
3. **Enterprise Vector SVG Icon System, Printable Vouchers & RBAC (`TechnicianOperationsPage.tsx`):**
   - All KPI ribbon cards (`Truck`, `AlertTriangle`, `Banknote`, `ShieldCheck`), module tabs (`Package`, `Wallet`, `ShieldCheck`), row badges, and modals render crisp `24x24` stroke `<svg aria-hidden="true">` icons (zero OS emojis), paired with 1-click printable Gatepass Voucher Slips (`printGatepassSlip`), multipart Wallet receipt uploads (`View Receipt`), collision-safe `MAX` suffix document numbering, and `technicaltask.view` read-only vs write/SO RBAC gating.

---

## 21. Financial Planning Report (Live 3-Module Stage Aggregation `z8f9a0b1c2d3`) & Cargo Overview (`z9a0b1c2d3e4`)

1. **Sidebar Registration & Granular `REPORTS` RBAC (`nav.ts`, `App.tsx`, `permissionLabels.ts`, Migrations `z9w1a2b3c4d5`–`c2c3d4e5f6a7`):**
   - Replaced legacy `report.view` (`Reports & Analytics`) with isolated module permission sets ordered strictly matching the left sidebar: **Re-Order** (`reorder.*`, 3 perms), **Stock Transactions** (`stock_transactions.*`, 3 perms), **Deleted Orders** (`deleted_orders.*`, 4 perms), **General Reports** (`general_reports.*`, 4 perms with strict tab isolation), **Financial Planning Report** (`financial_planning.*`, 7 perms: `.view` shows `Pending`, `.cleared.view` gates `Cleared`, plus `.export`, `.update_terms`, `.record_payment`, `.attach_invoice`, `.manage`), and **Cargo Overview** (`cargo_overview.*`, 9 perms including `.export`, with backend section redaction, CSV masking, and guarded `/detail/:key` routes), preserving global top-level icon uniqueness (`NavIconsUniqueness.test.tsx`).
2. **Live Source-Stage Projection + Persistent Overlay Pattern (`app/financial_planning/*`, Migration `z8f9a0b1c2d3`):**
   - Instead of duplicating transactional headers via brittle write-hooks, `FinancialPlanningService.list_report()` queries the three authoritative source tables live and merges persistent Finance mutations from `financial_planning_entries` by deterministic `entry_key`:
     - **Import Purchase (`import_purchases`):** `deleted_at IS NULL` and `lower(status) IN ('confirmed', 'received', 'closed')` -> emits `import_purchase:{id}:supplier` (`USD` `$` or `INR` `₹`) and paired `import_purchase:{id}:taxes` (`Total Taxes (INR)`, `INR` `₹`) when duty/stamp tax `> 0`.
     - **Local Purchase (`local_purchases`):** `deleted_at IS NULL` and `lower(status) IN ('confirmed', 'received', 'closed')` -> emits `local_purchase:{id}:supplier` (`INR` `₹`).
     - **Sales Process (`sales_orders`):** `deleted_at IS NULL` and normalized `status` in `{'acc_confirmed', 'account_confirmed', 'gatepass_created', 'dispatched', 'lr', 'lr_mandatory', 'completed', 'delivered'}` -> emits `sales_process:{id}:client` (`Customer`, `INR` `₹` default or `USD` `$`).
   - Guarantees instant visibility whenever any order reaches its confirmed / `Acc. Confirmed` stage, automatic exclusion if cancelled or soft-deleted, **Indian Rupees (`₹` / `INR`)** default currency alongside **USD (`$`)** with live daily FX conversion (`get_usd_to_inr_rate()` in `app/common/currency.py`, `compute_financial_planning_kpis()`, `fp-fx-rate-badge` showing `1 USD = ₹ <rate>`, and combined INR & USD KPI totals across all filtered rows), and durable PostgreSQL persistence for payment terms, due dates, attachments, and multi-installment `payments_history` settlements.
3. **Cargo Overview Unified Architecture (`app/cargo_overview/*`, Migration `z9a0b1c2d3e4`, `CargoOverviewPage.tsx`):**
   - **Persistent Table + Pluggable Extractor:** `cargo_overviews` stores per-consignment document uploads (22 slots in `cargo-overview` Supabase Storage / `uploads/private/cargo_overview`), 12 Yes/No shipment checklist states, `cargo_remarks`, ETD/ETA/Expected Arrival dates, forwarder/clearing-agent metadata, and Finance/Product overlays, while `CargoDataExtractor` (`extractor.py`) provides a clean adapter boundary to merge upstream module data.
   - **Unified List & Detail UI + Granular RBAC:** Features standardized `.btn-filter-toggle` / `.btn-imp-exp` header actions, filter-above-table panel (`DateRangePicker` ranges + Warehouse + Stage + Forwarder + Clearing Agent), dynamic Warehouse tabs, List-to-Detail navigation (`Overview — <key>`), and 9 granular `cargo_overview.*` section/action/export permissions (`seed.py`, `permissionLabels.ts`, Migration `c2c3d4e5f6a7`) with backend payload redaction and reactive `useAuth()`.

---

## 22. Feed Remediation (`v9a0b1c2d3e4`), Canonical 1:1 Direct Messages & HRMS Attendance Regularization Self-Approval

1. **Feed RBAC & Dynamic Department Privacy (`app/feed/rbac.py`, `v9a0b1c2d3e4`):**
   - `load_explicit_feed_denies()` and `evaluate_feed_permission()` enforce `feed.view`, `feed.create`, and `feed.manage` across all 23 Feed endpoints with strict `deny:feed.*` / `block:feed.*` DB override precedence.
   - `feed_post_recipients.is_explicit` distinguishes explicit individual recipients from historical department-snapshot rows so transferring out of a department revokes access to department-targeted posts (`is_explicit = FALSE`) while preserving explicit individual shares (`is_explicit = TRUE`).
2. **Canonical 1:1 Direct Messaging (`feed_conversations`, `FeedDirectMessages.tsx`):**
   - `participant_low_id` / `participant_high_id` with partial unique index `uq_feed_conversations_active_pair` ensures a single canonical 1:1 DM thread per active user pair, paired with participant-only isolation, batched notification fanout, and soft-delete notification privacy.
3. **HRMS Attendance Regularization Self-Approval (`app/hrms/rbac.py`):**
   - `verify_approval_authorization()` authorizes Admin/Super Admin and explicitly permitted HRMS approvers (`hrms.approve`, `hrms.manage`, `hrms:approval`, `hrms.attendance.approve`, unless explicitly denied) to self-approve/self-reject their own one-day attendance regularization (`can_self_regularize`), while continuing to block self-approval on Leave, Expenses, and Payroll.

---

## 23. Unified Ghost / Shimmer Loading Architecture & Peer Federation Credentials

1. **Reusable Ghost Loading Primitives (`frontend/src/components/Skeleton.tsx`):**
   - Both `Inhyma_ERP` and `Yinglima_ERP` share a modular `Skeleton.tsx` primitive suite (`TableSkeletonRows`, `CardGridSkeleton`, `DetailSkeleton`, `InlineListSkeleton`, `InlineTextSkeleton`) built atop global CSS shimmer animations (`.skeleton-line`, `.skeleton-box`, `.skeleton-circle`, `.skeleton-badge` in `styles/style.css`), covering 42 data-fetching views, modals, drawers, Kanban boards, PDF viewers, and async dropdowns while keeping empty-state `data-testid` assertions cleanly gated behind `!loading`.
2. **Peer Inter-ERP Service Authentication, Multi-Credential Fallback, Direct Cookie Binding & 1-Year Refresh Tokens (`app/federation/erp_main_client.py`, `app/auth/{routes,schemas}.py`, `app/core/config.py`, `frontend/src/pages/Login.tsx`, `frontend/src/lib/{ssoBridge,ecosystemSession,api}.ts`):**
   - Configured `PEER_SERVICE_CREDENTIALS` alongside `PEER_ERP_ENDPOINTS` for incoming cross-ERP sync webhooks, while outbound calls to `ERP_Main` route through `send_to_erp_main()` trying `ERP_MAIN_SERVICE_CREDENTIAL`, `ERP_MAIN_SERVICE_CREDENTIAL_PREVIOUS`, and `FEDERATION_SERVICE_CREDENTIAL` in order and caching the accepted credential.
   - Explicit `ERP_Main` refusals raise `EcosystemSessionRejected` (`HTTP 401` with exact diagnostic reason on `POST /auth/sso-handover`, rendered once without retry and keeping the central cookie), distinct from transient `EcosystemSessionUnavailable` (`HTTP 503`); spoke refresh tokens default to 1 year (`REFRESH_TOKEN_EXPIRE_DAYS=365`).
   - On direct password login, `POST /auth/login` returns `central_exchange_code` and `central_email` when `ERP_Main` opened the central session, enabling `Login.tsx` -> `bindCentralSessionWithExchangeCode()` to bind ERP_Main's HttpOnly cookie via `POST /global/ecosystem-session/exchange` (`bind_only: true`, zero password re-check); `rememberSignOutReason()` (`lib/api.ts`) persists forced `401` sign-out notices in `sessionStorage["ihm_login_notice"]`.
   - **Phone Number Login & Central Sync (`app/users/{phone,repository,service}.py`, `internal_users.py`, `Login.tsx`):** `UserRepository.get_by_identifier` and `phone_exists` normalize whitespace/punctuation via `app/users/phone.py` for unambiguous phone-number authentication across `+91` / digit formats; `POST /api/v1/internal/users/provision` persists `phone` from `ERP_Main` access grants on both new and existing users; and `Login.tsx` passes phone numbers unmodified to central fallback checks instead of appending `@example.com`.
   - **Location-Based HRMS Visibility & Batch/Mobile Hardening (`z9z6f7a8b9c0`, `hrms/rbac.py`, `auth/routes.py`, `nameResolver.ts`, `70ec670`):** `hrms_locations.allowed_hrms_modules` and `resolve_hrms_visibility_for_profile()` expose `hrms_effective_modules` and `hrms_assigned_location_ids` on `ProfileResponse`, `createMasterBatchFetcher` (`nameResolver.ts`) deduplicates master name resolution across table pages, and `mob-fix-*` media queries clamp `.main-column` width at `<= 640px` across 6 high-density pages (`Companies`, `Products`, `Users`, `Organization`, `TechnicianOperations`, `ImportPurchase`).

---

## 24. Feed Private Media/Voice Notes (`z9z5e6f7a8b9`), Enterprise Tasks History & Kanban Hardening (`z9z4d5e6f7a8`), Waves 1–6 Security & Eager Route Transitions

1. **Feed Private Voice Notes & Attachments (`feed_media`, Migration `z9z5e6f7a8b9`, `media_validation.py`, `VoiceNoteRecorder.tsx`, `FeedMediaGallery.tsx`):**
   - Stores private announcement (`POST`) and direct-chat (`DM`) attachments (`<= 15 MB`) and voice notes (`<= 10 MB`, `<= 3600s`, max `10` per item) with `ck_feed_media_single_parent` integrity, strict magic-byte/MIME/extension/XSS/SVG validation, authenticated `200`/`206`/`416` byte-range streaming (`Content-Encoding: identity`, `CSP: sandbox`), MP4 codec priority, WebM `Infinity` duration probing, and multi-replay playback.
2. **Enterprise Tasks Assignment History (`z9z4d5e6f7a8`), Shared `PutTaskOnHoldModal` & `PENDING_APPROVAL` Retirement:**
   - `task_assignment_history` preserves immutable reassignment audit history across tasks and recurring schedules with strict assignee-change authorization and sanitized read-only previous-assignee views.
   - Kanban **On Hold** drops and `TaskDrawer` reuse `PutTaskOnHoldModal.tsx` (inline validation, optional `hold_until`, error retry, single-submit guard), and `PENDING_APPROVAL` is retired from active creation, transitions, and bulk status actions (routing reviews through `In Review` / `REVIEW` while preserving historical rows).
3. **Waves 1–6 Hardening & Eager SPA Routing (`security_headers.py`, `backup_routes.py`, `App.tsx`, `ecosystemSession.ts`):**
   - `SecurityHeadersMiddleware` emits `Content-Security-Policy` (supporting `blob:` audio/image playback) and HTTPS `Strict-Transport-Security`; `/api/v1/system/backups` enforces `system.view`/`system.manage`, off-event-loop `asyncio.to_thread` dumps, and path-traversal checks.
   - `App.tsx` uses direct eager page imports (eliminating full-viewport `Suspense` `"Loading…"` flashes on sidebar navigation), and `ecosystemSession.ts` caches unauthorized/terminal central session IDs, deduplicates concurrent `verifyCentralEcosystemSession()` calls per `session_id` via `inflightVerify`, and guards local standalone prefixes (`ihm-sess-*`, `ylm-sess-*`, `loc-*`, `local-*`) to eliminate repeated `401`/`404` console polling.

---

## 25. Streamlined Settings/Users/Positions RBAC (`5a5ce30`, `96b93b7`) & HRMS/CRM/Feed/Tasks Redesign (`548d603`)

1. **Streamlined User, Position, Departments & 23 Masters (`d3d4e5f6a7b8`–`cc33dd44ee55`):**
   - Retired `reporting.*` (`aa11bb22cc33`), `user.create` (`d3d4e5f6a7b8`), `position.{update,delete}` (`e4e5f6a7b8c9`), and `roles_permissions.bulk_action` (`f5f6a7b8c9d0`), added `user.manage` (`bb22cc33dd44`) and `<module>.manage` (`cc33dd44ee55`) across all 23 `SETTINGS — MASTERS` modules, and kept master `/lookup` endpoints authenticated without view-perm friction.
2. **HRMS Self-Service vs Approvals/Config & Profile Authoritative Flags (`548d603`):**
   - Split HRMS permissions into employee self-service (`*.own_view`), module access/configurations (`hrms.{attendance,leave,expenses,payroll,site_visits}` & `.configure`/`.manage`), independent approvals (`hrms.{attendance,leave,expenses}.approve`), and setup (`hrms.setup.{view,manage}`), enforcing `EXCESSIVE_DEFAULT_USER_HRMS_CODES` stripping on `user` role and surfacing `hrms_is_manager`, `hrms_has_assigned_site_visits`, and `crm_is_active_salesperson` on `ProfileResponse`.
3. **CRM Active Salesperson Access & Universal Feed / Tasks Access (`allowActiveSalesperson`, `require_task_action`):**
   - Grants active `CrmSalespersonConfig` users Lead/Pipeline access (`allowActiveSalesperson`), exposes universal `/feed` & `/tasks` sidebar access while preserving explicit `deny:`/`block:` overrides and read-only `task.{department_view,all_view}` isolation, and documents universal access in `Rbac.tsx` guidance banners (`feed-permission-guidance-banner`, `task-permission-guidance-banner`).
