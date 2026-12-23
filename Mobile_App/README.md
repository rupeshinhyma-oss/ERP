# Mobile_App — Flutter app for ERP_Main, Inhyma ERP and Yinglima ERP

One app for every employee. It talks to the **same backends and databases** as the web apps
(no separate mobile backend) and switches between ERPs exactly like the web ecosystem.

## Where this folder lives

```
ERP/
├── ERP_Main/
├── Inhyma_ERP/
├── Yinglima_ERP/
└── Mobile_App/        ← this folder
```

`tool/gen_nav.js` reads the three web sidebars from `../<ERP>/frontend/src/lib/nav.ts`, so it must sit beside them.
Render deploys each service by its `rootDir`, so this folder never affects the web deploys.

## First-time setup (once, on your machine)

1. Install Flutter (3.27 or newer) and Android Studio / Xcode.
2. Generate the platform folders (keeps `lib/`, `pubspec.yaml`, `test/` as they are):
   ```bash
   cd Mobile_App
   flutter create --org com.inhymasolutions --project-name erp_mobile --platforms android,ios .
   del test\widget_test.dart        (macOS / Linux: rm test/widget_test.dart — Flutter's sample test, not part of this app)
   flutter pub get
   ```
   `flutter create` writes a plain Android setup. Replace `android/app/src/main/AndroidManifest.xml` and
   `android/app/src/main/kotlin/com/inhymasolutions/erp_mobile/MainActivity.kt` with the ones in this folder's
   `android/` (permissions + fingerprint support) — that covers step 4 for Android.
3. Create your env file (git-ignored) from the example and put in the ERP_Main **backend** address:
   ```bash
   cp env/production.example.json env/production.json
   ```
4. Android permissions — add inside `<manifest>` in `android/app/src/main/AndroidManifest.xml`:
   ```xml
   <uses-permission android:name="android.permission.INTERNET"/>
   <uses-permission android:name="android.permission.USE_BIOMETRIC"/>
   <uses-permission android:name="android.permission.POST_NOTIFICATIONS"/>
   <uses-permission android:name="android.permission.ACCESS_FINE_LOCATION"/>
   <uses-permission android:name="android.permission.ACCESS_COARSE_LOCATION"/>
   <uses-permission android:name="android.permission.CAMERA"/>
   <!-- live tracking during site visits (geolocator foreground service) -->
   <uses-permission android:name="android.permission.FOREGROUND_SERVICE"/>
   <uses-permission android:name="android.permission.FOREGROUND_SERVICE_LOCATION"/>
   <uses-permission android:name="android.permission.WAKE_LOCK"/>
   ```
   and change `MainActivity` to extend `FlutterFragmentActivity` (needed by fingerprint unlock).
   iOS: add to `ios/Runner/Info.plist`: `NSFaceIDUsageDescription` (fingerprint/face lock), `NSLocationWhenInUseUsageDescription`
   (attendance punch), `NSCameraUsageDescription` and `NSPhotoLibraryUsageDescription` (attaching PO / bills / LR). For live tracking with the screen off also add
   `NSLocationAlwaysAndWhenInUseUsageDescription` and enable Background Modes → Location updates in Xcode.
5. Run:
   ```bash
   flutter run
   ```
   `pubspec.yaml` bundles `env/` and `AppConfig.loadBundledEnv()` loads `env/production.json` automatically when `--dart-define-from-file` is omitted (also preconfigured in `.idea/runConfigurations/main_dart.xml`). You can still pass `--dart-define-from-file=env/local.json` (or `env/production.json`) explicitly to override at compile time.
   Release build: `flutter build apk --release --dart-define-from-file=env/production.json`
   (or `appbundle` for Play Store, `ipa` for iOS).

If `flutter pub get` reports newer major versions, `flutter pub upgrade --major-versions` is fine to try; the code uses
only stable APIs of these packages.

## Configuration (nothing hard-coded)

| Key | Required | Meaning |
| --- | --- | --- |
| `ERP_MAIN_API_URL` | yes | ERP_Main backend origin, e.g. `https://erp-main-backend.onrender.com` (with or without `/api/v1`) |
| `INHYMA_API_URL`, `YINGLIMA_API_URL` | no | Fallback only. Normally the app asks ERP_Main (`GET /api/v1/mobile/config`) for these |
| `APP_ENV` | no | `production` / `local` |

For local testing on a real phone use your PC's LAN IP (not `127.0.0.1`) in `env/local.json`.

## Push notifications (optional)

1. Create a Firebase project, add an Android app (package `com.inhymasolutions.erp_mobile`) and an iOS app.
2. Put `google-services.json` in `android/app/` and `GoogleService-Info.plist` in `ios/Runner/` and follow
   FlutterFire's Android Gradle plugin step (or run `flutterfire configure`).
3. On **each** spoke backend (Inhyma, Yinglima) set: `MOBILE_PUSH_ENABLED=true`, `FCM_PROJECT_ID=<id>`,
   `FCM_SERVICE_ACCOUNT_JSON=<service-account JSON or its base64>`.

Without these the app works normally, just without push.

## How sign-in works (same as the web)

* Email or phone number → ERP_Main login (`identifier`; global user, then platform admin) + ecosystem session.
  If ERP_Main does not accept it, the app tries each ERP's own `/auth/login`.
* Username → each ERP's own `/auth/login`, which opens the same central session.
* ERP_Main session calls are owner-only (BUG-003): the app keeps ERP_Main's signed session cookie
  (`ihm_eco_sid`, set by `establish` / `exchange`) in secure storage and sends it — plus the ERP_Main token when
  it has one — on `GET /global/ecosystem-session/{id}`, `/revoke` and `/exchange-code`.
  After a username sign-in to an ERP, the app binds that cookie with the ERP's `central_exchange_code`
  (`POST /exchange` with `bind_only: true`), exactly like the web.
* ERP_Main's landing decision picks the start screen (single ERP, dashboard, or "Choose ERP").
* Switching to an ERP → SSO handover with the central session. To ERP_Main → a single-use `exchange_code`
  (from ERP_Main, or from the ERP via `/auth/ecosystem-exchange-code`), then `/exchange`. No second password.
* ERP_Main tokens last 30 minutes: renewed with `POST /global/auth/refresh` while the central session is live.
* "Open in web" links carry the handover in the URL fragment (`#sso_handover=`); links to ERP_Main include a fresh
  exchange code.
* Sign out → ends the login in every ERP (global single sign-out).
* Tokens and the session cookie live in the Android Keystore / iOS Keychain. Optional fingerprint/face lock in Profile.

## Permissions (same as the web)

`lib/core/permissions/permission_policy.dart` mirrors each web `src/lib/auth.ts`. For Inhyma that includes the
server-computed profile fields: `hrms_effective_modules` decides which HRMS modules show, `hrms_is_manager` shows
the approvals queues, `hrms_has_assigned_site_visits` opens Site Visit, and `crm_is_active_salesperson` opens
Leads / Pipelines (`allowActiveSalesperson` on the menu item). Explicit `deny:` / `block:` grants always win.
Menus are regenerated from the web sidebars with `node tool/gen_nav.js` (see the header of that file).

## Project layout

```
doc/           SYSTEM_ARCHITECTURE_AND_API_DOCS.md (system design + full API reference)
env/           production.json (bundled fallback env), production.example.json
lib/
  core/        config (AppConfig build/asset/runtime cascade), theme, network (ApiClient, OfflineStore, LiveEvents),
               storage, session models, permissions (ported from each web auth.ts),
               widgets (PagedList, FormKit, LookupKit, UploadField, date presets, WorkflowActions), push
  features/
    auth/      ecosystem API, token handler, SessionController, login / setup / choose-ERP / lock screens
    shell/     nav registry (generated from the web), drawer, ERP switcher, module registry
    home/      module home with KPI dashboard tiles and search
    modules/   common (masters, product master, reports, RBAC, settings), control_plane, inhyma, yinglima
    profile/   profile, signed-in phones, biometric lock, sign out, offline queue
test/          unit & widget tests (startup_config_test, inhyma_parity_test, permission_policy_test, etc.)
tool/gen_nav.js   regenerates the menus from the web sidebars
```

## Modules available natively

| Phase | ERP | Module | What works in the app |
| --- | --- | --- | --- |
| 1 | Inhyma | Companies | Active/Inactive tabs, search, full demographic/business/date filters, inline grade & potential edit, bulk activate/deactivate/delete, CSV export & import; 4-tab detail (Overview, Contacts CRUD with call/WhatsApp, Leads, Call Logs); 2-step create/edit with GST prefix state detection, conditional B2C/import fields, media upload & inline city add |
| 1 | Inhyma | Sales Process | Stage tabs with live counts (same stage permissions as the web, incl. legacy approve/accounts/warehouse queues), search, order-date presets, full order detail: items, charges, billing & dispatch, documents (PO, Tally bill, E-way bill, LR), timeline |
| 1 | Inhyma | Proforma Invoice | Stage tabs from the configured workflow with counts, search, warehouse filter, full PI detail with items & approvals |
| 1 | Inhyma | Product Stock | Search, category / sub-category / brand / negative-stock filters, per-warehouse stock incl. transit & ordered, packaging, open orders |
| 1 | Inhyma | Technical Tasks | Tabs with live counts, search, sort, date presets, priority / service / payment filters, bulk status update & bulk delete; detail with call logs, task log, record payment, delete; **add call log**; **status updates**: approve & allot technician + visit date, mark completed (with payment collected, amount, Company Acc / Self collect), cancel (remarks mandatory), reopen cancelled tasks |

| 2 | Inhyma | Sales Process — stage changes | Next steps, labels, permissions and "reason required" come from the configured workflow; Sales Confirmed with optional PO photo/PDF, Acc. Confirmed with invoice no/date, Tally bill and E-way bill, Gatepass Created with gatepass no (auto-numbered)/date/handled by, LR with LR no/date/file, cancellations with reason |
| 2 | Inhyma | Proforma Invoice — stage changes | Same workflow-driven buttons; reason prompt where required |
| 2 | Inhyma | Tasks | Full web parity: My / Department / All / Backlog / Kanban Board / Calendar / Timeline / Recurring Schedules (create, preview, pause, resume, archive, generate, reminders), Quick & Saved filters, Bulk actions, Team Workload & Capacity, Sprints & Templates; Create/Edit with templates, watchers, labels, attachments & initial escalation; Detail tabs with subtasks CRUD + comments/attachments, reactions, comments, activity timeline, dependencies, escalations & approvals, plus deep-links |
| 2 | Inhyma | Lead Database (CRM) | `All Leads`, `Kanban`, `Unassigned` (with reasons), `Team Oversight`, and `History` tabs; CSV import preview/confirm, reassign, backfill company links; 5-tab Lead Detail (`Overview`, `Activities`, `Follow-ups` with edit & sync-task, `Quotations` with versioning/status/PDF/share-activity, and `History` timeline/stage-history) + interested products CRUD & one-tap call/WhatsApp |
| 2 | Inhyma | HRMS Attendance | Today card, **GPS punch in / out** (best-of-3 fixes, ≤100 m accuracy as the server requires; geofence & shift policy checked by the server), month calendar with late / irregular marks |
| 2 | Inhyma | HRMS Leave | Balances, own requests (cancel while pending), apply with server-calculated day count |

| 3 | Inhyma | SO / PI / Gate pass PDFs | Generated by the backend (same document for web and app), opened in the phone's PDF viewer to share or print; buttons follow the web download permissions |
| 3 | Inhyma | HRMS Expenses | My claims & approvals queue, status tabs, new claim with bill photo (draft or submit), submit / delete drafts, approve / reject (reason) / reimburse |
| 3 | Inhyma | HRMS Site Visit | Plan visits, GPS check-in / check-out, optional live tracking (30-second uploads, offline-safe buffer, Android foreground notification) |
| 3 | Inhyma | Inquiries | Companies → consignments → items, read-only, with CBM / weight / amount totals |
| 3 | Inhyma | Feed & Chats | Two tabs: **Announcements** (unread dot, reactions, comments add/edit/delete, department targeting, attachments, readership, post create/edit/delete when `feed.create`) and **Chats** (1:1 Direct Messages with live unread badge, conversation search, start new chat, send/edit/delete messages, attachments, and notification deep-links) |

| 4 | Yinglima | Buyers / Suppliers | Search; grade, status, potential and active filters; country names; full detail with every contact (call, WhatsApp, WeChat id) |
| 4 | Yinglima | Sale Process | Stage tabs with counts, search, date presets, order detail (items, consignment, container/BL, ports, ETD/ETA, freight, profit %); with `sale_process.approve`: confirm, back to pending, cancel (reason), dispatch (outward stock movement), mark LR |
| 4 | Yinglima | Inquiries | Same three-level view as Inhyma (companies → consignments → items) |
| 4 | Yinglima | Product Prices | Catalogue with best supplier price, priced / not-priced filter, all supplier quotes with MOQ and one-tap contact |
| 4 | Yinglima | Consignment Overview | Pending / cleared / all with counts, shipment dates, container/BL, forwarder, cargo remarks, checklist (read-only) |

| 5 | ERP_Main | Global Users | Search, status and "no ERP access" filters; user detail; activate / suspend / disable (`platform.user.disable`); ERP access per user with suspend / restore / revoke (`platform.user.update`) |
| 5 | ERP_Main | Global Audit Logs | Latest 500 control-plane events, text filter, full event details |

| 6 | Inhyma | Local / Import Purchase | Workflow tabs with counts, search, detail with items, landing values and every extra column, open the attached bill / invoice, rules-driven stage moves |
| 6 | Inhyma | Stock Transfer | Tabs with counts (per-stage view permissions), from / to filters, detail with items, mark Confirmed / Received / Pending / Cancel per `stock_transfer.<stage>` |
| 6 | Inhyma | Stock Adjustment | Stock IN / OUT, purpose and warehouse filters, detail with items (read-only) |
| 6 | Inhyma | Discount Payments | Pending / completed with counts, search, record a settlement amount |

| 7 | Inhyma | Technician Ops & Wallet | KPIs; Wallets tab showing **both** live technician wallet balances (cash in hand) and the inline **Wallet Transaction History Ledger** (record collection / deposit / expense); spare-parts gatepasses (create, returns, link SO / draft SO lookup); warranty registry (add, list, validate by serial) |
| 7 | Inhyma | Payments | Total / Paid / Due KPIs, `All` / `Pending` / `Completed` tabs, Record Payment with receipt upload, Add New Payment (creates chargeable task + optional upfront collection), and bulk delete |
| 7 | Inhyma | Purchase › Suppliers | Same supplier list / detail as Yinglima (shared /suppliers API) |
| 7 | Inhyma | Cargo Overview | Pending / cleared / all with counts, shipment dates, forwarder, clearing agent, checklist |

| 8 | All | Home dashboard | KPI tiles per ERP (attendance today, my tasks, technical tasks, pending SOs / PIs with amounts, leads, leave balance; Yinglima sale orders, pending consignments, inquiry buyers, buyers; ERP_Main users and latest audit event). Tiles follow menu permissions, refresh on pull-down, tap to open the module |

| Gap 2 | Inhyma | Create & edit | New technical task (company picker, serial-number lookup with warranty & past service, option-master dropdowns, third-party fields, chargeable service); new / edit company + activate / deactivate; new / edit lead + change stage (pipeline stages, lost reason); new task (assignees, dates, subtasks); My follow-ups (overdue / today / upcoming / done, call, complete, cancel) |
| Gap 2 | Inhyma | HRMS approvals | Attendance regularization request from the calendar (missing / late punch, on duty, WFH); manager approvals for leave and regularization (approve, reject with remarks / loss of pay) |

| Gap 3 | Inhyma | Sales on the road | New PI (company picker, warehouse, dates, delivery & payment, products from Product Stock with stock and minimum price, below-minimum warning, preview totals — final pricing by the server); new sale order from a confirmed PI (pre-filled, quantities editable) or without PI; dispatch photos / videos when moving an order to Dispatched; deleted orders report with restore |

| Gap 4 | Inhyma | Operations | New stock transfer (Pending or Received), receive a confirmed transfer into the main warehouse; technician gatepass: record returns per part (returned good / defective, consumed billed / warranty) and link the sale order; Inquiries procurement: add item (product master), edit qty / brand / specs, approve / revert, shift to another consignment code, procurement remarks, supplier quotations (add, approve, reject) — same in Yinglima |
| Gap 4 | Yinglima + Inhyma | Buyers / suppliers | New and edit buyer / supplier (country / state / city masters, contact, grade, status, potential), activate / deactivate; Inhyma purchase suppliers use the same form |
| Gap 4 | Yinglima | Sale order create | Organization, buyer, dates, currency, products from the price catalogue with best price, consignment code, remarks |

| Gap 5 | All | Offline | Screens you have opened show their last copy without signal (last 150 lists / records cached per ERP); changes made offline (status changes, call logs, comments, follow-ups, leave, expenses, creates…) are saved on the phone and sent in order when the connection returns; rejected ones stay in Profile › Offline changes with the server's message (retry / discard). Not queued on purpose: sign-in, GPS punches, live tracking, check-in/out and file uploads. Signing out clears this user's cache and queue (warns if anything is unsent) |
| Gap 5 | Inhyma, Yinglima | Live updates | Same `/api/v1/events/live` feed as the web; lists for technical tasks, tasks, companies, inquiries, product stock, buyers and suppliers refresh by themselves; the notification badge updates instantly |
| Gap 5 | All | Global search | Search icon on Home: searches every module the user can open through that module's own list API (server visibility rules apply), grouped by module, tap to open the record |

| Gap 6 | Inhyma, Yinglima | Reports & admin | Product Gallery (photo grid, full-screen photos with zoom, specs, specification document); Re-Order report (warehouse / short-fall / re-order filters); Stock Transactions ledger per product; Deleted Orders report; HRMS Assets; Payslips by month; Users admin (reset password, lock / suspend / activate / deactivate, sign out everywhere); Audit Log; Trash with restore; Yinglima Local Purchase and Stock Movement (list + full detail) |

| Gap 7 | Inhyma | Reports | General Reports (technical call-log report with date presets & search; open / closed monthly summary with bars); Financial Planning (KPIs, balance due / paid, search, payment history); Agents; Industrial Zones |
| Gap 7 | Yinglima | Finance | Financial Report (pending / cleared / all, local purchases & sale orders with section KPIs); VAT Return (stage tabs, financial year, RMB KPIs, receipts per EXP) |

| Setup | All | Dashboard menu entry | Full-screen KPI tiles (same as Home), pull to refresh, tap a tile to open the module |
| Setup | Inhyma, Yinglima | Masters | Every master on the web sidebar (Inhyma 27, Yinglima 14): list with search and active / inactive filter, detail, create / edit with the web form's fields and required checks (dependent country › state › district › city pickers, codes generated like the web), activate / deactivate, delete — each gated by the route's own permission codes. Inhyma masters that only have PUT routes are saved with PUT. Organization List includes branches |
| Setup | Inhyma, Yinglima | Product Master | Create / edit with the web rules (category › sub-category, HSN, UOM, gross weight > 0, CBM from L×W×H, Inhyma Machine / Spare Part from the category, Yinglima duplicate name / code check, organizations, VAT, MOQ…); photos, multi-package rows, spare-part machine links and spec documents are kept as they are |
| Setup | Inhyma | Price List | Priced / not-priced filter, prices ex / inc GST with margin, edit standard / minimum price and cost (ex or inc GST), supplier quotes (add, remove) |
| Setup | Inhyma, Yinglima | Positions; Departments & Permissions | Positions with holders; departments (create, edit, parent, delete except built-in) and the permission switches per department, grouped by module, with "grant all / clear all" |
| Setup | Inhyma, Yinglima | ERP Settings | Company profile (name, legal name, tax numbers, contact, address, time zone, currency, hours) and logo upload / remove |
| Setup | Inhyma | CRM setup | Dedicated **Pipeline Setup** (`crm_pipelines_screen.dart`: search, `All/Active/Inactive` tabs, stage/lead counts, Standard 5-stage Template vs Custom Draft Stage Builder, set default, toggle active, guarded delete, stage reorder/set-initial/toggle-active/add/edit/delete) and **Salesperson Configuration** (`salesperson_config_screen.dart`: view vs manage RBAC, KPI cards, search + Eligibility/Department/Territory filters, wildcard-aware `All Territories` vs `Specific Territories` editor, `ineligibility_reasons`, remaining capacity, bulk enable/disable with confirmation, inactive-user guard, Advanced Settings & unsaved-changes confirmation) |
| Setup | Inhyma | HRMS Setup | Leave types (all accrual / carry-forward / rule fields), expense categories and settings, office locations with "use my current location", employee office assignments, tracking defaults, per-employee detailed tracking and return timer — same tab permissions as the web |
| Setup | Yinglima | Shipment Planning | Sheets (create, rename, group label, duplicate, delete, history); items as a searchable list with organization filter; an item opens as a card of all its columns: edit manual values (text / number / date / Y-N), status colours (red / blue / green / custom tags), notes, item rename / delete / history; add rows from the item source; columns (add, rename, move, status colours, description, delete). Formulas, linked sources and column locks are configured on the web and shown here as they are |
| Setup | Yinglima | Notification Rules | Turn each event on / off and choose the departments and users who receive it |
| Setup | ERP_Main | Roles; System Settings | Platform roles (create, edit, activate, delete) with permission switches; the server's running settings (read only, as on the web) |
| Parity | Inhyma | Extended workflows & reports | Two-step company form + sub-contacts CRUD + duplicate phone check; Agents & Industrial Zones full forms + duplicate checks; standalone Call Log & Follow-Ups report (`/follow-ups`); Local & Import Purchase create/edit + bill upload; Proforma & Sale Order lead-source/salesperson filters + date range; Product Master category/sub-category/brand filters, package dimensions report, universal machine spares view & spec doc/image upload; General Reports Sales Summary tab |
| Parity | All | Empty states & dark-theme buttons | Standardized `No Data Available` (`noDataText`) empty states across all lists, tabs, tables, and reports, plus `inlineFilledStyle()` / `inlineOutlinedStyle()` helpers preventing full-width button overflows in `Row` / `Wrap` toolbars |

Every menu entry of all three ERPs now has a native screen. A menu entry added to the web later opens the web page, signed in automatically, until it is added here.

See [doc/SYSTEM_ARCHITECTURE_AND_API_DOCS.md](doc/SYSTEM_ARCHITECTURE_AND_API_DOCS.md) for full architecture diagrams and complete API documentation.

## Adding a module natively

Register it in `lib/features/shell/module_registry.dart` under `"<erpKey>/<navKey>"`
(e.g. `"inhyma/companies"`). Simple masters only need a `MasterConfig` in
`lib/features/modules/common/master_catalog.dart`; otherwise build the screen with `PagedList` + the module's existing REST endpoints, and keep
fields, validations and workflow stages identical to the web page. Until a module is registered, its menu entry
opens the web page signed in automatically.

## Tests

```bash
flutter analyze --no-fatal-infos
flutter test
```
67 tests covering startup URL validation/env fallback (`startup_config_test.dart`), Inhyma parity widgets, dark-theme rendering & forms (`inhyma_parity_test.dart` — incl. Feed & Chats, Tasks, Technical Tasks, Payments, Technician Ops & Warranty, Companies, CRM Leads/Quotations, Pipeline Setup, Salesperson Configuration), RBAC permission policies, workflows, offline queueing, masters, and utilities.
