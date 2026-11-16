# INHYMA ERP — COMPLETE SYSTEM ARCHITECTURE & CODEBASE AUDIT

**Repository:** `Inhyma_ERP` (`c:\Users\om\OneDrive\Desktop\ERP\Inhyma_ERP`)  
**Commit Baseline:** `1b576e7` (`main`)  
**Audit Scope:** Full-stack discovery across all 41 backend modules, 1,246 FastAPI routes, 195 SQLAlchemy ORM tables (200 live PostgreSQL tables / 45,132 live rows / 327 Foreign Keys), 153 Alembic migrations, 306 RBAC permissions, 109 React pages, 40 reusable UI components, and 199 automated test suites (97 backend + 102 frontend).

---

## 1. Executive Architecture Summary

Inhyma ERP is a multi-company, multi-branch industrial machinery and enterprise operations platform built on:
- **Backend:** Python 3.13, FastAPI, SQLAlchemy 2.0 Async ORM (`asyncpg` for PostgreSQL / `aiosqlite` for isolated test execution), Pydantic v2, Alembic migrations, JWT + federated SSO authentication, durable PostgreSQL event bus (`LISTEN/NOTIFY`), background task workers, and Supabase Storage / local static fallback.
- **Frontend:** React 18, TypeScript, Vite, React Router v6, custom CSS design system, Lucide icons, and Vitest + React Testing Library.
- **Ecosystem Integration:** Bi-directional and one-way synchronization (`GenericSyncEngine`, `IntegrationInbox`, `IntegrationOutbox`) with `ERP_Main` (Control Plane) and `Yinglima_ERP` (ERP-02).

---

## 2. Complete Module Inventory & Dependency Map (41 Backend Modules)

| # | Module | Backend Package | Primary ORM Models / Tables | API Prefix / Mount | Key Dependencies |
|---|---|---|---|---|---|
| 1 | **Authentication & SSO** | `app/auth` | `UserSession`, `PasswordResetToken`, `LoginAttempt` | `/api/v1/auth` | `users`, `rbac`, `federation`, `audit` |
| 2 | **User Management** | `app/users` | `User`, `UserRole`, `UserOrganization` | `/api/v1/users` | `auth`, `rbac`, `org_structure`, `federation` |
| 3 | **RBAC & Permissions** | `app/rbac` | `Role`, `Permission`, `RolePermission`, `UserPermissionOverride` | `/api/v1/rbac`, `/api/v1/roles`, `/api/v1/permissions` | `auth`, `users`, `audit` |
| 4 | **Organizations** | `app/organizations` | `Organization`, `OrganizationBranch` | `/api/v1/organizations` | `auth`, `rbac`, `masters` |
| 5 | **Org Structure** | `app/org_structure` | `CompanyEntity`, `BranchOffice`, `DepartmentUnit`, `TeamUnit` | `/api/v1/org-structure` | `users`, `hrms`, `rbac` |
| 6 | **HRMS (Attendance, Leave, Assets, Expenses, Site Visits, Payroll, Setup)** | `app/hrms` | `HrmsAttendanceRecord`, `HrmsAttendancePolicy`, `HrmsRegularizationRequest`, `HrmsLeaveType`, `HrmsLeavePlan`, `HrmsEmployeeLeaveBalance`, `HrmsLeaveRequest`, `HrmsAsset`, `HrmsExpense`, `HrmsSiteVisit`, `HrmsLiveTrackingSession`, `HrmsSalaryStructure`, `HrmsMonthlyPayroll` (31 tables) | `/api/v1/hrms` | `users`, `rbac`, `notifications`, `org_structure` |
| 7 | **CRM (Pipelines, Quotations, Activities, AI Assistant)** | `app/crm` | `CrmPipeline`, `CrmStage`, `CrmDeal`, `CrmQuotation`, `CrmQuotationItem`, `CrmActivity`, `CrmChatbotSession` (29 tables) | `/api/v1/crm` | `leads`, `masters/products`, `buyers`, `notifications` |
| 8 | **Lead Management & Distribution** | `app/leads` | `Lead`, `LeadAssignmentRule`, `LeadHistory`, `LeadImportBatch` | `/api/v1/leads`, `/api/v1/lead` | `crm`, `follow_ups`, `users`, `notifications` |
| 9 | **Follow-Ups** | `app/follow_ups` | `FollowUp` | `/api/v1/follow-ups` | `leads`, `crm`, `tasks`, `notifications` |
| 10 | **Enterprise Tasks** | `app/tasks` | `Task`, `TaskAssignee`, `TaskWatcher`, `TaskComment`, `TaskAttachment`, `TaskSubtask`, `TaskChecklist`, `TaskTimeLog`, `TaskActivity`, `RecurringTaskTemplate` (15 tables) | `/api/v1/tasks` | `users`, `rbac`, `notifications`, `org_structure` |
| 11 | **Technical Tasks (Service & FSM)** | `app/technical_tasks` | `TechnicalTask`, `TechnicalTaskStatusHistory`, `TechnicalTaskLog` | `/api/v1/technical-tasks` | `users`, `rbac`, `masters/products`, `companies` |
| 12 | **Technician Operations** | `app/technician_operations` | `TechnicianFieldVisit`, `MachineCommissioning`, `ServiceTicket` (11 tables) | `/api/v1/technician-operations` | `technical_tasks`, `hrms`, `users` |
| 13 | **Inventory & Warehousing** | `app/inventory` | `ProductStock`, `StockAdjustment`, `StockAdjustmentLineItem`, `StockTransfer`, `StockTransferLineItem`, `WarehouseStockLedger` (13 tables) | `/api/v1/inventory`, `/api/v1/product-stock` | `masters/products`, `masters/warehouses`, `sales`, `purchase` |
| 14 | **Sales, Proforma Invoices & Gatepass** | `app/sales` | `ProformaInvoice`, `ProformaInvoiceLineItem`, `SaleOrder`, `SaleOrderItem`, `GatePass`, `GatePassItem`, `SalesPayment`, `SalesFollowup`, `DiscountPayment`, `CustomerWallet` (11 tables) | `/api/v1/sales`, `/api/v1/proforma-invoice` | `inventory`, `companies`, `masters/products`, `buyers` |
| 15 | **Purchase (Local & Import)** | `app/purchase` | `LocalPurchase`, `LocalPurchaseItem`, `ImportPurchase`, `ImportPurchaseItem` | `/api/v1/purchase` | `suppliers`, `inventory`, `masters/products`, `masters/warehouses` |
| 16 | **Product Enquiries & Inbound AI Quotation Worker** | `app/inquiries` | `ProductInquiry`, `ProductInquiryItem`, `SupplierQuotation`, `SupplierQuotationItem` (6 tables) | `/api/v1/inquiries`, `/api/v1/product-enquiries` | `suppliers`, `masters/products`, `purchase` |
| 17 | **Companies (CRM/Sales Accounts)** | `app/companies` | `Company`, `CompanyContact`, `CompanyAddress` | `/api/v1/companies`, `/api/v1/company` | `masters`, `users`, `sales` |
| 18 | **Buyers** | `app/buyers` | `Buyer`, `BuyerContact` | `/api/v1/buyers` | `masters/countries`, `integration` |
| 19 | **Suppliers** | `app/suppliers` | `Supplier`, `SupplierContact` | `/api/v1/suppliers`, `/api/v1/supplier` | `masters`, `purchase`, `inquiries` |
| 20 | **Agents** | `app/agents` | `Agent` | `/api/v1/agents`, `/api/v1/agent` | `auth`, `masters` |
| 21 | **Industrial Zones** | `app/industrial_zones` | `IndustrialZone` | `/api/v1/industrial-zones`, `/api/v1/industrial/zones` | `auth`, `masters` |
| 22 | **Masters (Products, Categories, Brands, HSN, UOM, Geo, Warehouses, Banks, Option Lists)** | `app/masters` | `Product`, `ProductSpecificationDocument`, `ProductCategory`, `ProductSubCategory`, `Brand`, `HsnCode`, `Uom`, `Country`, `State`, `District`, `City`, `Warehouse`, `BankAccount`, `OptionList` (21 tables) | `/api/v1/masters/*` | `auth`, `rbac`, `audit`, `inventory` |
| 23 | **Company Feed & Direct Messaging** | `app/feed` | `FeedPost`, `FeedComment`, `FeedReaction`, `FeedAttachment`, `FeedConversation`, `FeedConversationParticipant`, `FeedDirectMessage` (8 tables) | `/api/v1/feed` | `users`, `notifications`, `events` |
| 24 | **Notifications & WebSocket Push** | `app/notifications` | `Notification` | `/api/v1/notifications` | `events`, `durable_events`, `users` |
| 25 | **Reports & Analytics** | `app/reports` | Read-only aggregation across `SaleOrder`, `Purchase`, `Inventory`, `HRMS` | `/api/v1/reports` | `sales`, `purchase`, `inventory`, `hrms` |
| 26 | **Planning & Production** | `app/planning` | `ProductionPlan`, `IndentRequest` (4 tables) | `/api/v1/planning` | `inventory`, `masters/products` |
| 27 | **Global Search** | `app/search` | Cross-entity search index queries | `/api/v1/search` | `masters`, `companies`, `leads`, `sales` |
| 28 | **Trash & Retention Purge Worker** | `app/trash` | Soft-delete inspection & restoration across entities | `/api/v1/trash` | `audit`, `rbac`, `sales`, `masters` |
| 29 | **Cross-ERP Integration & Sync Engine** | `app/integration` | `IntegrationOutbox`, `IntegrationInbox`, `ProcessedIntegrationEvent`, `SyncedBuyerSource`, `SyncedEntityMapping` (5 tables) | `/api/v1/integration` | `queue`, `buyers`, `masters/products`, `federation` |
| 30 | **Federation & Central Session Client** | `app/federation` | `FederatedIdentity` | `/api/v1/federation` | `auth`, `users`, `rbac` |
| 31 | **Durable Events Bus** | `app/durable_events` | `DurableEvent`, `EventConsumer`, `EventDelivery` | Internal + Lifespan Worker | `events`, `notifications` |
| 32 | **In-Memory WebSocket Events** | `app/events` | WebSocket connection manager | `/api/v1/events/ws` | `auth`, `notifications`, `feed` |
| 33 | **Background Job Queue** | `app/queue` | `BackgroundJob` | Internal + Lifespan Worker | `integration`, `database` |
| 34 | **Application Cache** | `app/cache` | `CacheEntry` | Internal + Lifespan Worker | `database` |
| 35 | **Audit Trail** | `app/audit` | `AuditLog` | `/api/v1/audit-logs` | `auth`, `middleware` |
| 36–41 | **Infrastructure (`api`, `common`, `core`, `database`, `middleware`, `root`)** | `app/core`, `app/database`, `app/middleware` | Engine, Session, Security Headers, CORS, GZip, Backup Service | `/health`, `/uploads/*` | All modules |

---

## 3. Background Workers & Scheduled Jobs (Lifespan Managed)

All 7 background workers are started cleanly in `app/main.py::lifespan` and drained on shutdown:
1. **`QueueWorker` (`app/queue/worker.py`):** Polls `background_jobs` with `FOR UPDATE SKIP LOCKED` and exponential backoff.
2. **`DurableEventWorker` (`app/durable_events/worker.py`):** PostgreSQL `LISTEN/NOTIFY` + polling consumer dispatch for durable events.
3. **`IntegrationInboxPollJob` (`app/integration/jobs.py`):** Self-reenqueuing job that synchronizes cross-ERP outbox/inbox events.
4. **`CacheCleanupWorker` (`app/cache/dependency.py`):** Periodically purges expired rows from `cache_entries`.
5. **`TrashPurgeWorker` (`app/trash/purge_worker.py`):** Enforces 4-year retention policy (`TRASH_RETENTION_DAYS`) on soft-deleted records.
6. **`EmailInboundWorker` (`app/inquiries/email_inbound_worker.py`):** Polls IMAP inbox for supplier quotation replies and extracts pricing via AI. No-ops safely when `SMTP_USER`/`SMTP_PASSWORD` are unset.
7. **`BackupService` (`app/core/backup_service.py`) & `RecurringTaskWorker` (`app/tasks/recurring_worker.py`):** Runs daily 8:00 PM IST automated backups and generates recurring tasks/reminders/escalations.

---

## 4. Architectural Findings & Code Hygiene Summary

1. **Duplicate Route Mounting (Compatibility Aliases):**
   - Several routers are mounted at both plural and singular/legacy paths in `app/api/v1/router.py` (e.g., `/agents` & `/agent`, `/companies` & `/company`, `/suppliers` & `/supplier`, `/leads` & `/lead`, `/industrial-zones` & `/industrial/zones`) to maintain backward compatibility with legacy frontend paths and external integrations.
2. **Alembic Migration Lineage Divergence:**
   - 153 migration files exist in `Inhyma_ERP/backend/alembic/versions/`, with multiple unmerged branch heads (`119ca9cccff9`, `74aa72246464`, `a1b2c3d4e5f7`, `z6d7e8f9a0b1`), while the live Supabase PostgreSQL database `alembic_version` is stamped at `z7e8f9a0b1c2` and `app/main.py::_run_startup_schema()` applies idempotent `ALTER TABLE ... ADD COLUMN IF NOT EXISTS` statements on boot.
3. **Floating-Point Financial Columns:**
   - 189 `Mapped[float]` / `Float` columns exist across `hrms`, `inventory`, and `sales` models alongside `Numeric` columns. Services currently mitigate precision drift via explicit `round(..., 2)` at calculation boundaries, and future schema tightening should migrate remaining `Float` monetary columns to `Numeric(14, 2)`.
4. **Frontend Route Alias Cleanup:**
   - `App.tsx` redirects `/effective-permissions` to `/rbac` (`<Navigate to="/rbac" replace />`), consolidating effective permission inspection inside `RbacManagementPage`.

