# Mobile_App — System Architecture Design & API Documentation

> **Platform**: Flutter (`>= 3.27.0`, Dart SDK `>= 3.6.0 < 4.0.0`)  
> **Application ID**: `com.inhymasolutions.erp_mobile`  
> **Backends**: Direct FastAPI integration with `ERP_Main` (Control Plane), `Inhyma_ERP` (`inhyma` / `erp-01`), and `Yinglima_ERP` (`yinglima` / `erp-02`) under `/api/v1`.  
> **Last Verified Against Codebase**: December 19, 2026 (`Mobile_App/lib/**`, `Mobile_App/tool/gen_nav.js`, `Mobile_App/pubspec.yaml`)

---

## Table of Contents

1. [System Overview](#1-system-overview)
2. [System Architecture Design](#2-system-architecture-design)
   - [2.1 High-Level Ecosystem Diagram](#21-high-level-ecosystem-diagram)
   - [2.2 Folder & Module Layout](#22-folder--module-layout)
   - [2.3 Configuration & Build Pipeline (`AppConfig`)](#23-configuration--build-pipeline-appconfig)
   - [2.4 Startup & Routing Lifecycle (`ErpApp` & `GoRouter`)](#24-startup--routing-lifecycle-erpapp--gorouter)
   - [2.5 Authentication, Multi-ERP SSO & Token Lifecycle](#25-authentication-multi-erp-sso--token-lifecycle)
   - [2.6 Navigation Codegen & RBAC Parity Engine](#26-navigation-codegen--rbac-parity-engine)
   - [2.7 Networking, Offline Store, Live Events & Push](#27-networking-offline-store-live-events--push)
   - [2.8 Security, Biometric Lock & Storage Schema](#28-security-biometric-lock--storage-schema)
3. [API Conventions & Protocols](#3-api-conventions--protocols)
   - [3.1 Request Headers & Timeouts](#31-request-headers--timeouts)
   - [3.2 Response Envelope & Error Mapping (`ApiException`)](#32-response-envelope--error-mapping-apiexception)
   - [3.3 WebSocket Protocol (`LiveEvents`)](#33-websocket-protocol-liveevents)
4. [Control Plane (`ERP_Main`) API Reference](#4-control-plane-erp_main-api-reference)
5. [Shared Spoke Infrastructure APIs (`Inhyma_ERP` & `Yinglima_ERP`)](#5-shared-spoke-infrastructure-apis-inhyma_erp--yinglima_erp)
6. [`Inhyma_ERP` Module API Reference](#6-inhyma_erp-module-api-reference)
   - [6.1 Companies, Contacts, Agents & Industrial Zones](#61-companies-contacts-agents--industrial-zones)
   - [6.2 CRM Leads, Follow-Ups, Pipelines & Distribution](#62-crm-leads-follow-ups-pipelines--distribution)
   - [6.3 Proforma Invoice, Sales Orders & Discount Payments](#63-proforma-invoice-sales-orders--discount-payments)
   - [6.4 Purchases (Local, Import) & Inquiries](#64-purchases-local-import--inquiries)
   - [6.5 Inventory, Product Master, Price List & Stock Operations](#65-inventory-product-master-price-list--stock-operations)
   - [6.6 Technical Tasks, Technician Ops, Wallet & Payments](#66-technical-tasks-technician-ops-wallet--payments)
   - [6.7 HRMS (Attendance, Leave, Expenses, Site Visits, Tracking, Assets, Payroll, Setup)](#67-hrms-attendance-leave-expenses-site-visits-tracking-assets-payroll-setup)
   - [6.8 Feed, Tasks, Finance & Operations Reports](#68-feed-tasks-finance--operations-reports)
   - [6.9 Inhyma Masters & Positions](#69-inhyma-masters--positions)
7. [`Yinglima_ERP` Module API Reference](#7-yinglima_erp-module-api-reference)
   - [7.1 Buyers & Suppliers](#71-buyers--suppliers)
   - [7.2 Sale Process & Dispatch](#72-sale-process--dispatch)
   - [7.3 Procurement, Stock Movement & Product Catalog](#73-procurement-stock-movement--product-gallery--prices)
   - [7.4 Shipment Planning (`/planning/*`)](#74-shipment-planning-planning)
   - [7.5 Yinglima Finance & Reports](#75-yinglima-finance--reports)
   - [7.6 Yinglima Masters](#76-yinglima-masters)
8. [Recent Changes & Parity Extensions](#8-recent-changes--parity-extensions)

---

## 1. System Overview

`Mobile_App` is a single multi-tenant, multi-ERP Flutter application designed to maintain **functional, RBAC, and workflow parity** with the three web portals without introducing a separate mobile BFF (Backend-For-Frontend):

- **Control Plane (`ERP_Main`, key `control-plane`)**: Central directory for global user identities, ecosystem SSO establishment/exchange, ERP discovery (`/mobile/config`), platform admins, audit logs, and global authorization roles.
- **Inhyma ERP (`Inhyma_ERP`, key `inhyma`, alias `erp-01`)**: Full domestic operations ERP (Companies, CRM Leads/Pipelines/Follow-ups, Proforma & Sales Order stage workflows, Technical Tasks & Technician Wallet/Gatepasses, Product Master/Price List/Stock/Transfers/Adjustments, Local & Import Purchases, Inquiries, Feed, Enterprise Tasks, and full HRMS with GPS Attendance, Site Visits, Live Tracking, Leave, Expenses, Payroll, and Setup).
- **Yinglima ERP (`Yinglima_ERP`, key `yinglima`, alias `erp-02`)**: International trade & sourcing ERP (Buyers, Suppliers, Sale Process & Dispatch, Inquiries, Product Prices & Gallery, Local Purchase, Stock Movement, Spreadsheet-backed Shipment Planning, Consignment Overview, Financial Report, and VAT Returns).

### Key Architectural Guarantees
1. **Strict Spoke Token & Cache Isolation**: `ERP_Main`, `Inhyma_ERP`, and `Yinglima_ERP` each receive an isolated `ApiClient` bound to their resolved origin, keyed independently in `FlutterSecureStorage` (`session.central`, `session.erp.inhyma`, `session.erp.yinglima`, `session.erp.control-plane`), and tagged separately in `OfflineStore` (`erpKey`).
2. **Server-Driven Navigation Parity**: `tool/gen_nav.js` bundles each web app's `frontend/src/lib/nav.ts` into `lib/features/shell/nav_registry.g.dart`. `PermissionPolicy` ports each web frontend's `Auth.hasPermission` rules verbatim.
3. **Resilient Connectivity**: Exponential-backoff `GET` retries (`600ms * 2^attempt`), offline `GET` read cache (max 150 entries), and persistent FIFO offline write queue (`OfflineStore`) for safe idempotent/form mutations while bypassing realtime/auth paths (`_noQueue`).

---

## 2. System Architecture Design

### 2.1 High-Level Ecosystem Diagram

```mermaid
flowchart LR
    subgraph Mobile["Mobile_App (Flutter + Riverpod)"]
        UI["UI Shell / GoRouter / Modules"]
        SC["SessionController"]
        PP["PermissionPolicy & NavRegistry"]
        EC["EcosystemApi"]
        AC["ApiClient (Dio per ERP)"]
        OFF["OfflineStore (Cache + Write Queue)"]
        WS["LiveEvents (WebSocket)"]
        FCM["PushService (FCM) & Biometric AppLock"]
        SEC["SecureStore (Encrypted Prefs + SharedPrefs)"]
    end

    subgraph Backends["FastAPI Backends (/api/v1)"]
        MAIN["ERP_Main (Control Plane)"]
        INH["Inhyma_ERP Spoke (inhyma / erp-01)"]
        YIN["Yinglima_ERP Spoke (yinglima / erp-02)"]
    end

    UI --> SC
    UI --> PP
    UI --> AC
    SC --> EC
    SC --> WS
    SC --> SEC
    EC --> MAIN
    EC --> INH
    EC --> YIN
    AC --> OFF
    AC --> INH
    AC --> YIN
    AC --> MAIN
    WS -. "wss://.../api/v1/events/live" .-> INH
    WS -. "wss://.../api/v1/events/live" .-> YIN
    FCM -. "/mobile/devices" .-> INH
    FCM -. "/mobile/devices" .-> YIN
```

### 2.2 Folder & Module Layout

```text
Mobile_App/
├── .idea/runConfigurations/
│   └── main_dart.xml                 # Default IDE run config with --dart-define-from-file=env/production.json
├── env/
│   ├── production.json               # Git-ignored runtime config (bundled as asset for bare `flutter run`)
│   └── production.example.json       # Template env file
├── tool/
│   └── gen_nav.js                    # Bundles ../<ERP>/frontend/src/lib/nav.ts -> nav_registry.g.dart
├── doc/
│   └── SYSTEM_ARCHITECTURE_AND_API_DOCS.md
└── lib/
    ├── main.dart                     # Portrait lock + ProviderScope(child: ErpApp())
    ├── app.dart                      # Startup hook, FCM & Offline toast listeners, MaterialApp.router, AppLock
    ├── router.dart                   # GoRouter routes + auth/state redirect guard
    ├── core/
    │   ├── config/app_config.dart    # Build defines -> bundled env JSON -> runtime SetupScreen URL fallback
    │   ├── providers.dart            # Global Riverpod providers (SecureStore, DeviceIdentity, EcosystemApi, PushService)
    │   ├── network/
    │   │   ├── api_client.dart       # Dio wrapper, Bearer injection, 401 single-flight renew, retries, offline integration
    │   │   ├── api_exception.dart    # FastAPI & Dio error normalization
    │   │   ├── live_events.dart      # WebSocket listener for entity & user notifications
    │   │   └── offline.dart          # OfflineStore (offline.cache.v1 & offline.queue.v1)
    │   ├── permissions/
    │   │   └── permission_policy.dart# InhymaPermissionPolicy, YinglimaPermissionPolicy, ControlPlanePermissionPolicy
    │   ├── push/push_service.dart    # Firebase Cloud Messaging wrapper (optional; safe if unconfigured)
    │   ├── session/models.dart       # ErpTarget, CentralSession, ErpAuth, UserProfile, Branding, ErpBootstrap
    │   ├── storage/
    │   │   ├── secure_store.dart     # FlutterSecureStorage + SharedPreferences wrapper & StoreKeys
    │   │   └── device_identity.dart  # Persistent UUID install_id + app/device metadata
    │   ├── theme/app_theme.dart      # Light & Dark Material themes + palette
    │   ├── utils/                    # format.dart, link_resolver.dart
    │   └── widgets/                  # common.dart, form_kit.dart, lookup_kit.dart, module_widgets.dart,
    │                                 # paged_list.dart, file_upload.dart, pdf_download.dart, workflow.dart, date_range_filter.dart
    └── features/
        ├── auth/                     # data/{ecosystem_api,erp_auth_handler}.dart, state/{session_controller,session_state}.dart, ui/*
        ├── home/                     # home_screen.dart, dashboard_screen.dart, dashboard_cards.dart
        ├── notifications/            # notifications_screen.dart
        ├── offline/                  # offline_queue_screen.dart
        ├── profile/                  # profile_screen.dart (session info, password change, registered devices, theme, biometric toggle)
        ├── search/                   # global_search_screen.dart (permission-scoped federated search)
        ├── shell/                    # app_drawer.dart, erp_switcher.dart, nav_models.dart, nav_registry.g.dart, nav_icons.dart, module_registry.dart
        └── modules/
            ├── common/               # master_catalog.dart, master_kit.dart, product_master.dart, branches_editor.dart, rbac_screens.dart, reports_admin.dart, settings_screens.dart, finance_reports.dart
            ├── control_plane/        # global_users_screen.dart, audit_screen.dart
            ├── inhyma/               # domain screens + modular helpers/tabs (companies_{helpers,detail_tabs}, crm_{leads_helpers,lead_tabs,quotations_tab,pipelines_screen}, feed_chats_tab, salesperson_config_screen, task_{detail_screen,helpers,recurring,views}, technical_tasks_helpers) + forms/{company_form,crm_forms,hrms_forms,ops_forms,purchase_forms,sales_forms,task_form,technical_task_form}.dart
            └── yinglima/             # contacts_screen.dart, consignment_overview_screen.dart, planning_screen.dart, product_prices_screen.dart, yl_sales_screen.dart, yl_order_form.dart
```

### 2.3 Configuration & Build Pipeline (`AppConfig`)

`lib/core/config/app_config.dart` resolves the API base URLs across a three-tier priority cascade so both explicit CI/production defines and bare `flutter run` work reliably:

1. **Build-time `--dart-define` / `--dart-define-from-file`**: Checked via `String.fromEnvironment(...)` for `ERP_MAIN_API_URL`, `INHYMA_API_URL`, `YINGLIMA_API_URL`, `APP_ENV`, `PLAY_STORE_URL`, and `APP_STORE_URL`.
2. **Bundled Asset Fallback (`env/production.json`)**: During `SessionController.start()`, `AppConfig.loadBundledEnv()` reads `env/production.json` (declared in `pubspec.yaml` under `assets: - env/`) if build-time defines were omitted (e.g., bare `flutter run`).
3. **Runtime Server Override (`StoreKeys.erpMainApiUrl`)**: If neither build-time nor bundled asset provides a valid URL, `SessionController.start()` enters `SessionStatus.misconfigured` (`/setup`), where `SetupScreen` lets the user enter and test the `ERP_Main` URL and persist it in `SecureStore`.

**URL Normalization (`cleanApiBase`)**:
- Rejects relative paths (like bare `/api/v1`) or URLs lacking `http://`/`https://` + host (`isValidApiBase`), preventing `Dio` `Invalid argument (baseUrl)` crashes on mobile.
- Strips trailing `/`, normalizes or appends `/api/v1` (`https://example.com` -> `https://example.com/api/v1`), and prevents duplicate `/api/v1/api/v1`.
- Falls back to `INHYMA_API_URL` / `YINGLIMA_API_URL` if `ERP_Main` cannot be reached during `mobileConfig()` or SSO discovery (`fallbackErpApis`).

### 2.4 Startup & Routing Lifecycle (`ErpApp` & `GoRouter`)

```mermaid
flowchart TD
    Start["main() -> ErpApp -> SessionController.start()"] --> Env["Load bundled env/production.json & saved Server URL"]
    Env --> Valid{"AppConfig.isConfigured?"}
    Valid -- No --> Misconf["SessionStatus.misconfigured -> /setup"]
    Valid -- Yes --> Init["Init OfflineStore & Load /mobile/config (cached fallback)"]
    Init --> Auth{"Central or Local Spoke session in SecureStore?"}
    Auth -- None --> SignedOut["SessionStatus.signedOut -> /login"]
    Auth -- "Single target OR remembered last_erp" --> Act["Verify/Exchange & Fetch /mobile/bootstrap"]
    Auth -- "Multiple ERPs accessible & no default" --> Choose["SessionStatus.choosingErp -> /choose-erp"]
    Act --> Ready["SessionStatus.ready -> /home (or /update if force_update=true)"]
```

**Declared `GoRouter` Routes (`lib/router.dart`)**:
- `/splash` (`SplashScreen`)
- `/setup` (`SetupScreen`)
- `/login` (`LoginScreen`)
- `/choose-erp` (`ChooseErpScreen`)
- `/update` (`UpdateRequiredScreen`) — Shown if `ErpBootstrap.forceUpdate` is `true`
- `/home` (`HomeScreen`) — Shell with dashboard (`DashboardScreen`), `AppDrawer`, and `ErpSwitcher`
- `/profile` (`ProfileScreen`)
- `/notifications` (`NotificationsScreen`)
- `/search` (`GlobalSearchScreen`)
- `/offline` (`OfflineQueueScreen`)
- `/m/:key` (`moduleScreen(ctx, navKey)`) — Resolves any leaf `NavItem.key` through `module_registry.dart`

### 2.5 Authentication, Multi-ERP SSO & Token Lifecycle

`Mobile_App` supports two authentication models orchestrated by `SessionController` and `EcosystemApi`:

1. **Central Ecosystem Login (`ERP_Main`)** — Primary path:
   - Calls `POST /global/user-auth/login` (falls back to `POST /global/auth/login` for Platform Admin credentials).
   - Stores central JWTs (`access_token`, `refresh_token`), expiry, landing permissions (`Landing` with accessible `erps`), and extracts any `Set-Cookie` (`ihm_eco`) into `StoreKeys.centralCookie` (sent via `Cookie` header on subsequent central calls because mobile clients do not share browser cookie jars).
   - **Switching Into a Spoke ERP**:
     1. Calls `POST /global/ecosystem-session/establish` (passing `erp_key`, e.g., `'inhyma'` or `'yinglima'`) to mint a server ecosystem session.
     2. Calls `POST /global/ecosystem-session/exchange-code` (fallback: `POST /auth/ecosystem-exchange-code` or `POST /global/ecosystem-session/exchange`) to obtain a short-lived one-time exchange code.
     3. Exchanges the code on the target spoke (`POST /auth/ecosystem-exchange-code` fallback `POST /auth/sso-handover` via HMAC-signed handover payload) to receive spoke-native JWTs (`access_token`, `refresh_token`, stored under `session.erp.<key>`).
   - Switching to `control-plane` reuses the verified central bearer token directly without issuing spoke exchange requests.

2. **Direct Spoke Fallback (`isLocalOnly = true`)**:
   - Used if central authentication rejects or `ERP_Main` is unreachable; probes configured fallback targets (`inhyma`, `yinglima`) sequentially via `POST /auth/login`.
   - Sets `CentralSession.isLocalOnly = true` and builds synthetic `ErpTarget` entries.

3. **Single-Flight Token Renewal (`ErpAuthHandler`)**:
   - Whenever an `ApiClient` call returns `401` (`_onError`), `ApiClient._tryRenew()` delegates to `ErpAuthHandler.renew()`.
   - Concurrent `401` responses await the same in-flight `Completer<RenewResult>`, preventing refresh-token race conditions.
   - `SessionController._makeHandler` executes in order:
     1. `POST /auth/refresh` (spoke refresh token) or `POST /global/auth/refresh` (central).
     2. If spoke refresh fails and central SSO is still valid, mints a fresh exchange code from `ERP_Main` and re-exchanges with the spoke transparently.
     3. If unrecoverable, logs out the session (`SessionStatus.signedOut`).

### 2.6 Navigation Codegen & RBAC Parity Engine

- **Code Generation (`tool/gen_nav.js`)**:
  - Uses `esbuild` to bundle `../Inhyma_ERP/frontend/src/lib/nav.ts`, `../Yinglima_ERP/frontend/src/lib/nav.ts`, and `../ERP_Main/frontend/src/lib/nav.ts`.
  - Emits `lib/features/shell/nav_registry.g.dart` containing `inhymaNav`, `yinglimaNav`, and `controlPlaneNav` (`List<NavSection>`).
  - For `controlPlaneNav`, populates children of `users` from `ACCESS_SECTION_TABS`.
- **Runtime Filtering (`nav_models.dart`)**:
  - `visibleNav(ErpContext ctx)` evaluates every `NavItem` through `isNavItemVisible(item, ctx)`:
    1. `superAdminOnly` requires `ctx.isSuperAdmin`.
    2. `allowActiveSalesperson` (`'leads'` or `'pipelines'`) allows configured CRM salespeople (`UserProfile.crmIsActiveSalesperson`) unless explicitly denied.
    3. `anyPermissions` checks `ctx.canAny(...)`; `permission` checks `ctx.can(...)`.
    4. Empty groups and empty sections are pruned dynamically.
- **RBAC Policies (`lib/core/permissions/permission_policy.dart`)**:
  - **`InhymaPermissionPolicy`**:
    - Explicit `deny:<code_or_prefix>` and `block:<code_or_prefix>` always override even `super_admin` (`username == 'admin'`, role `'super_admin'`, or `'*'`).
    - Universal `feed.view` and `feed.interact` unless denied.
    - Delegates `hrms.*` module visibility to server-computed `profile.hrmsEffectiveModules` when present; keeps `_explicitOnlyHrms` (approvals, configs, setup, location assignments, employees) strict; includes `_hrmsBaseline` (`hrms.attendance`, `hrms.leave`, `hrms.expenses`, `hrms.payroll`).
    - Handles legacy aliases (`leads.view`/`leads.manage` <-> `crm.leads.*`, `.view` <-> `.read`/`.manage`).
  - **`YinglimaPermissionPolicy`**:
    - `super_admin` bypass; exact code match plus `.view` <-> `.read` equivalence.
  - **`ControlPlanePermissionPolicy`**:
    - Evaluates `SUPER_ADMIN` / `PLATFORM_SUPER_ADMIN` and role-matrix mapping for `PlatformAdmin` (`PLATFORM_ADMIN`, `OPERATOR`, `AUDITOR`) and `GlobalUser` (`PLATFORM_ADMIN`, `PLATFORM_OPERATOR`, `PLATFORM_VIEWER`).

### 2.7 Networking, Offline Store, Live Events & Push

- **HTTP Client (`ApiClient`, `lib/core/network/api_client.dart`)**:
  - Backed by `Dio` (`connectTimeout: 30s`, `receiveTimeout: 75s`, `sendTimeout: 75s`, `validateStatus < 400`).
  - Retries failed idempotent `GET` requests up to 2 times (for `connectionTimeout`, `connectionError`, `receiveTimeout`, `502`, `503`, `504`) with backoff `600ms * 2^attempt`.
  - Automatically attaches `Authorization: Bearer <token>`, `X-Request-ID` (`Uuid().v4()`), and `X-Client: InhymaMobile/<appVersion>`.
  - Unwraps standard `{ "success": true, "data": ... }` response envelopes automatically in `.get()/.post()/.put()/.patch()/.delete()` (use `.getEnvelope()` when needing `meta` or top-level pagination alongside `data`).
- **Offline Cache & Write Queue (`OfflineStore`, `lib/core/network/offline.dart`)**:
  - **Read Cache (`offline.cache.v1`)**: Stores successful `GET` responses in `SharedPreferences` keyed by `<erpKey>|<path>?<sortedQuery>` up to `150` entries (`_maxCache`). On offline `connectionError`/`connectionTimeout`, `.get()` serves cached data (unless bypassed) and emits `OfflineEventKind.servedCached`.
  - **Write Queue (`offline.queue.v1`)**: When offline (`connectionError`/`connectionTimeout`), non-`GET` JSON mutations (`POST`, `PUT`, `PATCH`, `DELETE`) enqueue a `QueuedWrite` item if the path does **not** match `_noQueue`:
    ```regex
    ^/(auth|mobile|global)/|/punch-(in|out)|/tracking/|/check-(in|out)|upload|/read(-all)?$
    ```
  - **Auto-Replay**: Replays in FIFO order via `SessionController.flushOffline()` on app startup/resume (`onResume`) and `connectivity_plus` reconnect, or manually via `OfflineQueueScreen` (`/offline`). Validation (`4xx`) failures mark the queued item as `status = 'failed'` with the server message for user retry or discard.
- **WebSocket Live Events (`LiveEvents`, `lib/core/network/live_events.dart`)**:
  - Converts active `https://.../api/v1` to `wss://.../api/v1/events/live?token=<accessToken>`.
  - Subscribes on connect to `{ "action": "subscribe", "channels": [...bootstrap.moduleChannels, "user:<id>"] }`.
  - Streams parsed `LiveEvent(event, channel, entity, id, payload)` to subscribed list widgets (`PagedList` refreshes matching `liveEntities`) and triggers `4s`/`8s` fallback behavior via reconnect backoff `[2, 5, 10, 30, 60]s`.
  - Note: Does not connect on `control-plane` (`ErpTarget.controlPlaneKey`).
- **Push Notifications & Device Identity (`PushService` & `DeviceIdentity`)**:
  - `DeviceIdentity` mints and persists a UUID `install_id` (`StoreKeys.installId`) plus `app_version`, `build_number`, `platform`, `device_name`, and `os_version`.
  - `PushService` gracefully initializes `Firebase.initializeApp()` + `FirebaseMessaging` if configured in native Firebase config files; registers FCM token via `POST /mobile/devices`, handles tap deep-links through `routeForLink` (`link_resolver.dart`), and deregisters token on logout (`DELETE` / `deleteToken`).

### 2.8 Security, Biometric Lock & Storage Schema

- **`AppLock` (`lib/features/auth/ui/app_lock.dart`)**: Wraps `MaterialApp.router` builder; when `StoreKeys.biometricLock` is `'1'` and `local_auth` hardware is enrolled, prompts device biometric/PIN unlock on cold launch and app resume (`didChangeAppLifecycleState`).
- **Persistence Keys (`StoreKeys` in `lib/core/storage/secure_store.dart`)**:

| Key Constant | Storage Engine | Purpose |
| --- | --- | --- |
| `session.central` | `FlutterSecureStorage` | JSON `CentralSession` (tokens, expiry, user, landing ERPs, `localOnly`) |
| `session.central_cookie` | `FlutterSecureStorage` | `ihm_eco` session cookie value for `ERP_Main` |
| `session.erp.<key>` | `FlutterSecureStorage` | JSON `ErpAuth` for `inhyma`, `yinglima`, or `control-plane` |
| `session.last_erp` | `SharedPreferences` | Last active ERP key selected by the user |
| `login.identifier`, `login.password`, `login.remember` | `FlutterSecureStorage` | Remembered sign-in credentials (only stored when "Remember me" is enabled) |
| `security.biometric_lock` | `FlutterSecureStorage` | `'1'`/`'0'` toggle for biometric app lock |
| `device.install_id` | `FlutterSecureStorage` | Persistent UUIDv4 installation identifier |
| `cache.mobile_config` | `SharedPreferences` | Last `/mobile/config` JSON payload for offline/resilient startup |
| `config.erp_main_api_url` | `SharedPreferences` | Runtime `ERP_Main` URL override saved from `SetupScreen` |
| `ui.theme_mode` | `SharedPreferences` | `'system'`, `'light'`, or `'dark'` |
| `offline.cache.v1`, `offline.queue.v1` | `SharedPreferences` | Offline GET response cache (max 150) & FIFO pending mutation queue |

---

## 3. API Conventions & Protocols

### 3.1 Request Headers & Timeouts

All REST requests target `<baseUrl>/api/v1<path>` unless noted otherwise (`downloadFile` also passes bearer auth directly).

| Header | Value / Rule |
| --- | --- |
| `Accept` | `application/json` |
| `Content-Type` | `application/json` (or `multipart/form-data` for `postMultipart` / file uploads) |
| `Authorization` | `Bearer <access_token>` (unless `withAuth: false`, e.g., `/mobile/config`, `/organizations/public`, login) |
| `Cookie` | `ihm_eco=<value>` (attached automatically on central `ERP_Main` requests when cookie was returned) |
| `X-Request-ID` | Fresh UUIDv4 per request |
| `X-Client` | `InhymaMobile/<appVersion>` |

- **Timeouts**: `connectTimeout = 30s`, `receiveTimeout = 75s`, `sendTimeout = 75s`.

### 3.2 Response Envelope & Error Mapping (`ApiException`)

Backends return either:
1. Wrapped envelope: `{ "success": true, "data": <payload>, "message": "...", "meta": { ... } }`
2. Raw JSON object/array (e.g., paginated `{ "items": [...], "total": 100, "page": 1, "page_size": 25 }` or `{ "data": [...], "total": ... }`)

`ApiClient.unwrap()` returns `body['data']` if `body` is a Map containing `success == true` and key `'data'`; otherwise returns `body` untouched. `getPage()` normalizes `items`/`data` arrays and `total`/`page`/`page_size`/`total_pages` metadata.

**Error Normalization (`ApiException`)**:
- Checks wrapped errors (`{ "success": false, "message": "...", "errors": ... }`) and FastAPI `detail` (string or Pydantic `[ { "loc": [...], "msg": "..." } ]` validation error list).
- Maps status codes to `kind`: `400/422 -> validation`, `401 -> unauthorized`, `403 -> forbidden`, `404 -> notFound`, `409 -> conflict`, `429 -> rateLimited`, `503 -> maintenance`, network timeouts/disconnects -> `offline`.

### 3.3 WebSocket Protocol (`LiveEvents`)

- **Endpoint**: `ws(s)://<erp_host>/api/v1/events/live?token=<access_token>`
- **Client -> Server Subscribe Frame**:
  ```json
  {
    "action": "subscribe",
    "channels": ["sales", "crm", "hrms", "user:<user_id>"]
  }
  ```
- **Server -> Client Event Frame**:
  ```json
  {
    "event": "updated",
    "channel": "sales",
    "entity": "sales_order",
    "id": "uuid",
    "payload": {}
  }
  ```

---

## 4. Control Plane (`ERP_Main`) API Reference

Base URL: `AppConfig.erpMainApiBase` (e.g. `https://<erp-main-host>/api/v1`).

| Method | Endpoint | Purpose | Caller |
| --- | --- | --- | --- |
| `GET` | `/mobile/config` | Unauthenticated app config (`erps` discovery list, `minimum_version`, `latest_version`, store links) | `ecosystem_api.dart` |
| `POST` | `/global/user-auth/login` | Global employee login (`identifier`, `password`, `client: 'mobile'`); captures `ihm_eco` cookie | `ecosystem_api.dart` |
| `POST` | `/global/auth/login` | Platform Admin fallback login (`email`/`username`, `password`) | `ecosystem_api.dart` |
| `POST` | `/global/auth/refresh` | Refresh central/platform admin bearer token (`refresh_token`) | `ecosystem_api.dart` |
| `GET` | `/global/user-auth/me` | Verify active Global User session & memberships (`control-plane` check) | `ecosystem_api.dart` |
| `GET` | `/global/auth/me` | Verify active Platform Admin session | `ecosystem_api.dart` |
| `POST` | `/global/user-auth/logout` | Log out global user central session (`withAuth: true`) | `session_controller.dart` |
| `POST` | `/global/auth/logout` | Log out platform admin session | `session_controller.dart` |
| `POST` | `/global/ecosystem-session/establish` | Establish ecosystem SSO session (`erp_key`) | `ecosystem_api.dart` |
| `GET` | `/global/ecosystem-session/{sessionId}` | Inspect current ecosystem session state | `ecosystem_api.dart` |
| `POST` | `/global/ecosystem-session/exchange-code` | Issue short-lived SSO exchange code for target spoke (`erp_key`) | `ecosystem_api.dart` |
| `POST` | `/global/ecosystem-session/exchange` | Legacy direct SSO token exchange (`erp_key`) | `ecosystem_api.dart` |
| `POST` | `/global/ecosystem-session/{sessionId}/revoke` | Revoke ecosystem SSO session (`reason: 'mobile_logout'`) | `ecosystem_api.dart` |
| `GET` | `/organizations/public` | Fetch org branding (`logo_url`, name) on login/pre-auth (`withAuth: false`) | `session_controller.dart` |
| `GET` | `/global/users` | Paginated global users directory (`search`, `limit`, filters) | `global_users_screen.dart`, `dashboard_cards.dart`, `global_search_screen.dart` |
| `GET` | `/global/users/{id}` | Global user detail | `global_users_screen.dart` |
| `GET` | `/global/users/{id}/memberships` | User's ERP memberships & statuses | `global_users_screen.dart` |
| `PATCH` | `/global/users/{id}/status` | Enable/disable global user (`{ status }`) | `global_users_screen.dart` |
| `POST` | `/global/memberships/{id}/{action}` | Suspend/activate/approve/reject ERP membership (`{ reason? }`) | `global_users_screen.dart` |
| `GET` | `/global/authz/roles` | List platform authorization roles | `rbac_screens.dart` |
| `GET` | `/global/authz/roles/{id}` | Platform role detail & assigned permissions | `rbac_screens.dart` |
| `GET` | `/global/authz/permissions` | List all platform permission codes | `rbac_screens.dart` |
| `GET` | `/global/audit` | Platform audit trail | `audit_screen.dart`, `dashboard_cards.dart` |
| `GET` | `/global/settings` | Control-plane global configuration view | `settings_screens.dart` |

---

## 5. Shared Spoke Infrastructure APIs (`Inhyma_ERP` & `Yinglima_ERP`)

Both spoke backends expose these shared endpoints on their respective `<spoke_base>/api/v1`:

### 5.1 Spoke Authentication, Bootstrap & Mobile Devices

| Method | Endpoint | Purpose | Caller |
| --- | --- | --- | --- |
| `POST` | `/auth/login` | Direct spoke username/email + password login (`{ username, password }`) | `ecosystem_api.dart` |
| `POST` | `/auth/ecosystem-exchange-code` | Exchange `ERP_Main` SSO `code` + `erp_key` for spoke JWTs | `ecosystem_api.dart`, `session_controller.dart` |
| `POST` | `/auth/sso-handover` | Fallback HMAC-signed `handover_token` SSO into spoke | `ecosystem_api.dart` |
| `POST` | `/auth/refresh` | Renew spoke `access_token` using `refresh_token` | `ecosystem_api.dart` |
| `POST` | `/auth/logout` | Invalidate spoke refresh session | `session_controller.dart` |
| `POST` | `/auth/forgot-password` | Request password reset email (`{ email }`) | `session_controller.dart` |
| `POST` | `/auth/change-password` | Change signed-in user's spoke password | `profile_screen.dart` |
| `POST` | `/global/user-auth/change-password` | Change password when active on `control-plane` | `profile_screen.dart` |
| `GET` | `/auth/profile` | Fallback profile fetch if `/mobile/bootstrap` returns partial data | `session_controller.dart` |
| `GET` | `/mobile/bootstrap` | Combined initial load: `profile`, `branding`, `workflow_rules`, `module_channels`, `unread_notifications`, version enforcement (`minimum_version`, `latest_version`, `force_update`, store URLs) | `session_controller.dart` |
| `POST` | `/mobile/devices` | Register device metadata & FCM push token (`DeviceIdentity.registrationPayload`) | `session_controller.dart` |
| `GET` | `/mobile/devices` | List registered mobile sessions/devices for current user | `profile_screen.dart` |
| `DELETE` | `/mobile/devices/{id}` | Unlink/remove a registered mobile device | `profile_screen.dart` |

### 5.2 Notifications, Organizations, Users, RBAC, Audit & Trash

| Method | Endpoint | Purpose | Caller |
| --- | --- | --- | --- |
| `GET` | `/notifications` | Paginated notifications feed | `notifications_screen.dart` |
| `GET` | `/notifications/unread-count` | Badge unread count (`live` updates) | `notifications_screen.dart` |
| `POST` | `/notifications/{id}/read` | Mark single notification as read (not queued offline) | `notifications_screen.dart` |
| `POST` | `/notifications/read-all` | Mark all notifications as read (not queued offline) | `notifications_screen.dart` |
| `GET` | `/notifications/rules` | List configurable notification rules | `settings_screens.dart` |
| `PUT` | `/notifications/rules/{event_key}` | Update recipients/channels/enabled state for an event key | `settings_screens.dart` |
| `GET` | `/notifications/roles` | List roles selectable for notification rules | `settings_screens.dart` |
| `GET` | `/notifications/users` | List users selectable for notification rules | `settings_screens.dart` |
| `GET` | `/organizations` | List organization/company settings | `settings_screens.dart` |
| `POST` / `PATCH` | `/organizations` | Create or update organization profile/settings | `settings_screens.dart` |
| `POST` / `DELETE` | `/organizations/logo` | Upload (multipart) or delete organization logo | `settings_screens.dart` |
| `GET` | `/users` | Paginated users list (`search`, `status`: `ACTIVE`/`INACTIVE`/`SUSPENDED`/`LOCKED`) | `reports_admin.dart` |
| `GET` | `/users/all` | Unpaginated/full user lookup list | `settings_screens.dart` |
| `GET` | `/users/{id}` | User detail (roles, login history, status) | `reports_admin.dart` |
| `POST` | `/users/{id}/{action}` | Actions: `reset-password`, `unlock`, `suspend`, `unsuspend`, `activate`, `deactivate`, `force-logout` | `reports_admin.dart` |
| `GET` | `/rbac/roles` | List RBAC roles | `rbac_screens.dart`, `settings_screens.dart` |
| `GET` | `/rbac/roles/{id}` | Role detail with assigned permissions | `rbac_screens.dart` |
| `GET` | `/rbac/permissions` | Catalog of all permission codes | `rbac_screens.dart` |
| `POST` | `/rbac/roles/{roleId}/permissions` | Assign single permission to role | `rbac_screens.dart` |
| `PUT` | `/rbac/roles/{roleId}/permissions/bulk` | Bulk update role permissions | `rbac_screens.dart` |
| `DELETE` | `/rbac/roles/{roleId}/permissions/{key}` | Revoke permission from role | `rbac_screens.dart` |
| `GET` | `/rbac/technicians/lookup` | Technician user dropdown lookup (`Inhyma_ERP`) | `technical_tasks_screen.dart` |
| `GET` | `/audit` | Spoke audit log list (`search`) | `reports_admin.dart` |
| `GET` | `/audit/{id}` | Audit entry detail | `reports_admin.dart` |
| `GET` | `/trash` | Soft-deleted records awaiting retention purge | `reports_admin.dart` |
| `POST` | `/trash/restore` | Restore soft-deleted record (`{ items: [{ entity_type, id }] }`) | `reports_admin.dart` |

---

## 6. `Inhyma_ERP` Module API Reference

Base URL: Resolved `inhyma` (`erp-01`) API URL + `/api/v1`.

### 6.1 Companies, Contacts, Agents & Industrial Zones

| Method | Endpoint | Purpose | Caller |
| --- | --- | --- | --- |
| `GET` | `/companies` | Paginated companies with full filters (`company_type`, `state_id`, `district_id`, `city_id`, `current_status`, `company_category`, `company_grade`, `potential`, `potential_business_per_month`, `monthly_turnover`, `sector`, `business_category`, `direct_import_from_china`, `monthly_import_volume`, `sales_person_id`, `is_active`, date range) | `companies_screen.dart`, `technical_task_form.dart`, `global_search_screen.dart` |
| `GET` | `/companies/{id}` | Company full detail including sub-contacts and social links | `companies_screen.dart` |
| `POST` | `/companies` | Create company | `company_form.dart` |
| `PATCH` | `/companies/{id}` | Update company | `company_form.dart` |
| `DELETE` | `/companies/{id}` | Soft-delete company | `companies_screen.dart` |
| `GET` | `/companies/lookup` | Fast company search lookup | `company_form.dart` |
| `POST` | `/companies/upload-media` | Multipart upload company media/attachments | `company_form.dart` |
| `POST` | `/companies/{id}/activate` / `deactivate` | Toggle company active state (also used by bulk selection) | `companies_screen.dart` |
| `PATCH` | `/companies/{id}/grade` | Inline update `company_grade` from list or detail | `companies_screen.dart` |
| `PATCH` | `/companies/{id}/potential` | Inline update `potential` from list or detail | `companies_screen.dart` |
| `GET` | `/companies/export` | Export companies list (`downloadFile`) | `companies_helpers.dart` |
| `POST` | `/companies/import` | Multipart bulk import companies (`?update_existing=...`) | `companies_helpers.dart` |
| `GET` | `/companies/check-contact-number` | Duplicate phone validation check before create/save | `company_form.dart` |
| `GET` | `/companies/sales-persons` | Salespeople dropdown lookup | `companies_screen.dart`, `company_form.dart`, `companies_helpers.dart`, `contacts_extra_screens.dart`, `follow_ups_screen.dart`, `proforma_screen.dart` |
| `POST` | `/companies/{id}/contacts` | Add sub-contact under a company | `companies_detail_tabs.dart` |
| `PATCH` | `/companies/{id}/contacts/{contactId}` | Update sub-contact | `companies_detail_tabs.dart` |
| `DELETE` | `/companies/{id}/contacts/{contactId}` | Remove sub-contact | `companies_screen.dart` |
| `GET` / `POST` | `/leads` | List & create company-linked leads inside Company Detail | `companies_detail_tabs.dart` |
| `GET` / `POST` | `/follow-ups` | Standalone & company-linked call logs / follow-ups (list & create) | `follow_ups_screen.dart`, `companies_detail_tabs.dart` |
| `POST` | `/masters/cities` | Inline quick-create missing city directly inside Company form | `company_form.dart` |
| `GET` / `POST` | `/agents` | List (filtered/paged) & create commission agents | `contacts_extra_screens.dart`, `finance_reports.dart` |
| `GET` / `PUT` / `DELETE` | `/agents/{id}` | Read, update, delete agent | `contacts_extra_screens.dart` |
| `GET` | `/agents/check-duplicate` | Check duplicate agent phone/name | `contacts_extra_screens.dart` |
| `GET` / `POST` | `/industrial-zones` | List & create industrial zones | `contacts_extra_screens.dart`, `finance_reports.dart` |
| `GET` / `PUT` / `DELETE` | `/industrial-zones/{id}` | Read, update, delete industrial zone | `contacts_extra_screens.dart` |
| `GET` | `/industrial-zones/check-name` | Check duplicate industrial zone name | `contacts_extra_screens.dart` |

### 6.2 CRM Leads, Follow-Ups, Pipelines & Distribution

| Method | Endpoint | Purpose | Caller |
| --- | --- | --- | --- |
| `GET` | `/crm/leads` | Paginated/filtered CRM leads list (also used by Kanban view with `pipeline_id`) | `crm_leads_screen.dart`, `crm_lead_tabs.dart`, `dashboard_cards.dart`, `global_search_screen.dart` |
| `POST` | `/crm/leads` | Create new CRM lead | `crm_forms.dart` |
| `GET` | `/crm/leads/{id}` | Lead detail (`pipeline_name`, `stage_name`, company/source metadata) | `crm_leads_screen.dart` |
| `PATCH` | `/crm/leads/{id}` | Edit lead details | `crm_forms.dart` |
| `POST` | `/crm/leads/{id}/stage` | Move lead across pipeline stages (supports win/loss reasons) | `crm_forms.dart` |
| `POST` | `/crm/leads/{id}/reassign` | Reassign lead owner | `crm_leads_helpers.dart` |
| `POST` | `/crm/leads/backfill-companies` | Backfill missing company links on CRM leads (`crm.leads.manage`) | `crm_leads_screen.dart` |
| `POST` | `/crm/import/preview` | Multipart CSV lead import validation & preview | `crm_leads_helpers.dart` |
| `POST` | `/crm/import/confirm` | Multipart confirm CSV lead import | `crm_leads_helpers.dart` |
| `GET` | `/crm/team-oversight` | Manager/team lead counts, overdue/due follow-ups & stage distribution | `crm_lead_tabs.dart` |
| `GET` | `/crm/daily-work/summary` | Daily CRM work summary metrics | `crm_lead_tabs.dart` |
| `GET` | `/crm/assignment-history` | Paginated lead assignment audit history (global or filtered by `lead_id`) | `crm_lead_tabs.dart` |
| `GET` / `POST` | `/crm/leads/{id}/activities` | View lead activity timeline & log new activity (call, meeting, note) | `crm_leads_screen.dart`, `crm_forms.dart` |
| `GET` | `/crm/leads/{id}/timeline` | Combined lead activity/event timeline | `crm_lead_tabs.dart` |
| `GET` | `/crm/leads/{id}/stage-history` | Stage movement history for a lead | `crm_lead_tabs.dart` |
| `GET` / `POST` / `DELETE` | `/crm/leads/{id}/products` (`/{productId}`) | List, attach & detach interested products on a lead | `crm_lead_tabs.dart` |
| `GET` / `POST` | `/crm/leads/{id}/quotations` | List & create CRM lead quotations | `crm_quotations_tab.dart` |
| `GET` / `PUT` | `/crm/quotations/{id}` | Fetch & update CRM quotation | `crm_quotations_tab.dart` |
| `GET` | `/crm/quotations/{id}/versions` | Quotation revision history | `crm_quotations_tab.dart` |
| `PATCH` | `/crm/quotations/{id}/status` | Update quotation status | `crm_quotations_tab.dart` |
| `POST` | `/crm/quotations/{id}/share-activity` | Log quotation share (WhatsApp/email/PDF) as lead activity | `crm_quotations_tab.dart` |
| `GET` | `/crm/quotations/{id}/pdf` | Download quotation PDF (`downloadFile`) | `crm_quotations_tab.dart` |
| `GET` | `/crm/products/lookup` | Product search lookup for CRM quotations | `crm_quotations_tab.dart` |
| `GET` | `/crm/leads/{id}/follow-ups` | Follow-ups attached to a lead (fallback) | `crm_leads_screen.dart` |
| `GET` / `POST` | `/crm/follow-ups` | Global CRM follow-ups list & schedule new follow-up | `crm_leads_screen.dart`, `crm_forms.dart` |
| `PATCH` | `/crm/follow-ups/{id}` | Edit scheduled CRM follow-up | `crm_forms.dart` |
| `PATCH` | `/crm/follow-ups/{id}/status` | Complete or cancel follow-up (`{ status, completion_notes? }`) | `crm_leads_screen.dart`, `crm_forms.dart` |
| `POST` | `/crm/follow-ups/{id}/sync-task` | Sync CRM follow-up into Enterprise Tasks | `crm_leads_screen.dart`, `crm_forms.dart` |
| `GET` / `POST` | `/follow-ups` | Standalone customer follow-ups list & creation (company/salesperson/region filters) | `follow_ups_screen.dart` |
| `DELETE` | `/follow-ups/{id}` | Delete standalone follow-up | `follow_ups_screen.dart` |
| `GET` / `POST` | `/crm/pipelines` | List pipelines (with stage/lead counts) & create pipeline with draft stages | `crm_pipelines_screen.dart`, `crm_forms.dart` |
| `GET` / `PUT` / `DELETE` | `/crm/pipelines/{id}` | Pipeline detail (ordered stages), update & guarded delete | `crm_pipelines_screen.dart`, `crm_lead_tabs.dart`, `crm_leads_helpers.dart`, `crm_forms.dart` |
| `POST` | `/crm/pipelines/{id}/set-default` | Mark an active pipeline as default | `crm_pipelines_screen.dart` |
| `POST` | `/crm/pipelines/{id}/toggle-active` | Activate or deactivate a pipeline | `crm_pipelines_screen.dart` |
| `POST` | `/crm/pipelines/{id}/stages` | Add stage (`name`, `stage_order`, `stage_type`, `is_initial`, `is_active`) | `crm_pipelines_screen.dart` |
| `PUT` | `/crm/pipelines/{id}/stages/reorder` | Reorder pipeline stages (`{ stages: [{ id, stage_order }] }`) | `crm_pipelines_screen.dart` |
| `PUT` / `DELETE` | `/crm/pipelines/{id}/stages/{stageId}` | Edit stage (incl. quick `is_initial: true`) & guarded delete | `crm_pipelines_screen.dart` |
| `POST` | `/crm/pipelines/{id}/stages/{stageId}/toggle-active` | Activate or deactivate an individual stage | `crm_pipelines_screen.dart` |
| `GET` | `/crm/distribution/salespeople` | List salespeople with eligibility, territories, `ineligibility_reasons`, capacity & CRM workload | `salesperson_config_screen.dart` |
| `PUT` | `/crm/distribution/salespeople/{user_id}` | Update eligibility, `is_active`, priority (`1-1000`), capacity, notes & `territory_state_ids` (`[]` = All Territories) | `salesperson_config_screen.dart` |
| `POST` | `/crm/distribution/salespeople/bulk-eligibility` | Confirmed bulk enable/disable lead assignment (`{ user_ids, is_eligible }`) | `salesperson_config_screen.dart` |
| `GET` | `/masters/states/lookup` | State master lookup for territory filters & configuration | `salesperson_config_screen.dart` |

### 6.3 Proforma Invoice, Sales Orders & Discount Payments

| Method | Endpoint | Purpose | Caller |
| --- | --- | --- | --- |
| `GET` | `/proforma-invoice/list` | Stage-filtered (`status`), searchable, warehouse-filtered Proforma list with stage counts | `proforma_screen.dart`, `sales_forms.dart`, `dashboard_cards.dart`, `global_search_screen.dart` |
| `POST` | `/proforma-invoice` | Create Proforma Invoice with line items & GST | `sales_forms.dart` |
| `GET` | `/proforma-invoice/{id}` | Proforma detail (`items`, totals, taxes, status history) | `proforma_screen.dart`, `sales_forms.dart` |
| `PATCH` | `/proforma-invoice/{id}` | Edit Proforma Invoice | `sales_forms.dart` |
| `DELETE` | `/proforma-invoice/{id}` | Delete Proforma Invoice | `proforma_screen.dart` |
| `PATCH` | `/proforma-invoice/{id}/status` | Transition status (`pending`, `admin_approved`, `confirmed`, `cancelled`, `{ status, reason? }`) | `workflow_actions.dart` |
| `GET` | `/proforma-invoice/{id}/pdf` | Download Proforma PDF (`downloadFile`) | `proforma_screen.dart` |
| `GET` | `/sales/metrics` | Per-stage counts and totals (date-filtered) | `dashboard_cards.dart`, `finance_reports.dart` |
| `GET` | `/sales/orders` | List sales orders (`search`, `status`, date filters, `page_size`) | `sales_process_screen.dart`, `sales_forms.dart`, `ops_forms.dart`, `dashboard_cards.dart`, `global_search_screen.dart` |
| `POST` | `/sales/orders` | Create Sale Order (directly or seeded from Proforma) | `sales_forms.dart` |
| `GET` | `/sales/orders/{id}` | Sale Order full detail (lines, PO/invoice/Tally/E-Way/gatepass/LR/dispatch media) | `sales_process_screen.dart` |
| `PATCH` | `/sales/orders/{id}` | Edit Sale Order | `sales_forms.dart` |
| `DELETE` | `/sales/orders/{id}` | Soft-delete Sale Order | `sales_process_screen.dart` |
| `PATCH` | `/sales/orders/{id}/status` | Stage transition (`sales_confirmed`, `acc_confirmed`, `gatepass_created`, `dispatched`, `lr`, cancelled) with stage docs | `workflow_actions.dart` |
| `GET` | `/sales/orders/{id}/pdf` | Download Sale Order PDF (`downloadFile`) | `sales_process_screen.dart` |
| `GET` | `/sales/orders/{id}/gatepass/pdf` | Download Gatepass PDF (`downloadFile`) | `sales_process_screen.dart` |
| `GET` | `/sales/next-gatepass-no` | Auto-generate next sequential gatepass number | `workflow_actions.dart` |
| `POST` | `/sales/upload-po` | Multipart upload Purchase Order attachment | `workflow_actions.dart` |
| `POST` | `/sales/upload-tally-bill` | Multipart upload Tally bill attachment | `workflow_actions.dart` |
| `POST` | `/sales/upload-eway-bill` | Multipart upload E-Way Bill attachment | `workflow_actions.dart` |
| `POST` | `/sales/upload-dispatch-media` | Multipart upload dispatch photos/video | `workflow_actions.dart` |
| `POST` | `/sales/upload-lr` | Multipart upload LR document | `workflow_actions.dart` |
| `GET` | `/sales/deleted-orders` | List soft-deleted Sale Orders | `sales_forms.dart` |
| `POST` | `/sales/deleted-orders/{id}/restore` | Restore a deleted Sale Order | `sales_forms.dart` |
| `GET` | `/sales/discount-payments` | List discount payment adjustments | `stock_screens.dart` |
| `PATCH` | `/sales/discount-payments/{id}` | Update discount payment `{ amount }` | `stock_screens.dart` |

### 6.4 Purchases (Local, Import) & Inquiries

| Method | Endpoint | Purpose | Caller |
| --- | --- | --- | --- |
| `GET` / `POST` | `/purchase/local-orders` | List & create Inhyma local purchase orders | `purchases_screen.dart`, `purchase_forms.dart` |
| `PUT` | `/purchase/local-orders/{id}` | Update local purchase order | `purchase_forms.dart` |
| `POST` | `/purchase/local-orders/{id}/bill` | Multipart upload bill attachment for local purchase order | `purchase_forms.dart` |
| `GET` / `POST` | `/purchase/import-orders` | List & create Inhyma import purchase orders | `purchases_screen.dart`, `purchase_forms.dart` |
| `PUT` | `/purchase/import-orders/{id}` | Update import purchase order | `purchase_forms.dart` |
| `POST` | `/purchase/import-orders/{id}/bill` | Multipart upload bill attachment for import purchase order | `purchase_forms.dart` |
| `GET` | `/suppliers` | Paginated suppliers list (shared path across Inhyma & Yinglima) | `inquiries_screen.dart`, `price_list_screen.dart`, `product_master.dart`, `purchase_forms.dart`, `contacts_screen.dart` |
| `GET` | `/inquiries/companies` | Inquiry summary grouped by company | `inquiries_screen.dart`, `dashboard_cards.dart` |
| `GET` | `/inquiries/companies/{buyerId}` | Consignments belonging to a buyer/company | `inquiries_screen.dart` |
| `GET` | `/inquiries/{id}` | Inquiry consignment line items | `inquiries_screen.dart` |
| `GET` | `/inquiries/consignment-codes` | List available consignment codes for shifting | `inquiries_screen.dart` |
| `POST` | `/inquiries/items` | Add item to inquiry | `inquiries_screen.dart` |
| `PATCH` | `/inquiries/{id}/items/{itemId}` | Update inquiry item qty/brand/specs | `inquiries_screen.dart` |
| `POST` | `/inquiries/{id}/items/{itemId}/approve` | Approve inquiry item | `inquiries_screen.dart` |
| `POST` | `/inquiries/{id}/items/{itemId}/revert` | Revert approved item back to proposed | `inquiries_screen.dart` |
| `POST` | `/inquiries/{id}/items/{itemId}/shift` | Move item to another consignment (`{ to_consignment_code_id }`) | `inquiries_screen.dart` |
| `PATCH` | `/inquiries/{id}/items/{itemId}/procurement-remarks` | Save procurement remarks (`{ remarks }`) | `inquiries_screen.dart` |
| `GET` / `POST` | `/inquiries/items/{itemId}/quotations` | List or submit supplier quotations (`supplier_id`, `quantity`, `unit_price`, `total_cost`, `currency`, `remarks`) | `inquiries_screen.dart` |
| `PATCH` | `/inquiries/quotations/{quoteId}/status` | Approve or reject supplier quotation (`{ status }`) | `inquiries_screen.dart` |

### 6.5 Inventory, Product Master, Price List & Stock Operations

| Method | Endpoint | Purpose | Caller |
| --- | --- | --- | --- |
| `GET` / `POST` | `/masters/products` | List & create product catalog items | `product_master.dart`, `inquiries_screen.dart`, `product_stock_screen.dart`, `reports_admin.dart` |
| `PATCH` | `/masters/products/{id}` | Edit product catalog record | `product_master.dart` |
| `POST` | `/masters/products/upload-image` | Multipart upload product image | `product_master.dart` |
| `POST` | `/masters/products/specification-document` | Multipart upload technical specification document | `product_master.dart` |
| `GET` | `/masters/products/names-lookup` | Product names lookup for dropdowns | `product_master.dart` |
| `GET` | `/masters/products/package-dimensions/report` | Package dimensions report | `product_master.dart` |
| `GET` | `/masters/products/machine-spares/universal-view` | Machine <-> spares compatibility mapping view | `product_master.dart` |
| `GET` | `/masters/price-list` | Paginated product price list | `price_list_screen.dart` |
| `GET` | `/masters/price-list/metrics` | Price list KPI summary | `price_list_screen.dart` |
| `GET` / `PATCH` | `/masters/price-list/{id}` | Read / update price list item | `price_list_screen.dart` |
| `GET` / `POST` | `/masters/price-list/{id}/suppliers` | List or link supplier quote to price list item | `price_list_screen.dart` |
| `DELETE` | `/masters/price-list/suppliers/{linkId}` | Unlink supplier quote | `price_list_screen.dart` |
| `GET` | `/inventory/product-stock` | Live stock balances across warehouses | `product_stock_screen.dart`, `reports_admin.dart`, `sales_forms.dart`, `global_search_screen.dart` |
| `GET` | `/inventory/product-stock/breakup` | Warehouse-by-warehouse stock breakup | `product_stock_screen.dart` |
| `GET` | `/inventory/goods-expected-report` | Expected inbound goods report | `product_stock_screen.dart` |
| `GET` | `/inventory/product-reorder` | Re-order level alerts & shortage quantities | `reports_admin.dart` |
| `GET` | `/inventory/stock-transactions/{productCodeOrId}` | Ledger of inward/outward stock movements per product (`warehouse` filter) | `reports_admin.dart` |
| `GET` | `/inventory/stock-adjustment` (`/{id}`) | List & view stock adjustments | `stock_screens.dart` |
| `GET` / `POST` | `/inventory/stock-transfer` | List & create warehouse stock transfers | `stock_screens.dart`, `ops_forms.dart` |
| `GET` | `/inventory/stock-transfer/{id}` | Stock transfer detail | `stock_screens.dart` |
| `PATCH` | `/inventory/stock-transfer/{id}/status` | Update stock transfer status (`Pending` -> `Received` etc.) | `stock_screens.dart` |
| `POST` | `/inventory/stock-transfer/{id}/receive-to-main` | Receive transferred stock into main warehouse | `stock_screens.dart` |

### 6.6 Technical Tasks, Technician Ops, Wallet & Payments

| Method | Endpoint | Purpose | Caller |
| --- | --- | --- | --- |
| `GET` / `POST` | `/technical-tasks` | List & create technical service tasks | `technical_tasks_screen.dart`, `technical_task_form.dart`, `payments_screen.dart`, `global_search_screen.dart` |
| `GET` | `/technical-tasks/counts` | Task status badge counts | `technical_tasks_screen.dart`, `dashboard_cards.dart` |
| `GET` / `PATCH` / `DELETE` | `/technical-tasks/{id}` | Task detail, update & delete | `technical_tasks_screen.dart`, `technical_task_form.dart` |
| `POST` | `/technical-tasks/bulk-delete` | Bulk delete selected technical tasks (`{ task_ids }`) | `technical_tasks_screen.dart`, `payments_screen.dart` |
| `PATCH` | `/technical-tasks/{id}/status` | Transition technical task stage/completion (also used for bulk status updates) | `technical_tasks_screen.dart` |
| `POST` | `/technical-tasks/{id}/reopen` | Reopen closed/completed technical task | `technical_tasks_screen.dart` |
| `POST` | `/technical-tasks/{id}/record-payment` | Record payment collection (amount, mode, receipt upload) for a chargeable task | `technical_tasks_helpers.dart`, `payments_screen.dart` |
| `GET` / `POST` | `/technical-tasks/{id}/call-logs` | List & log technician phone calls | `technical_tasks_screen.dart` |
| `GET` | `/technical-tasks/{id}/task-logs` | Activity & stage history log | `technical_tasks_screen.dart` |
| `GET` | `/technical-tasks/serial-lookup/{serial}` | Lookup customer & machine info by serial number | `technical_task_form.dart` |
| `GET` | `/technical-tasks/payment-summary` | Payment collection summary KPIs (Total / Paid / Due) | `payments_screen.dart` |
| `GET` | `/technical-tasks/monthly-summary` | Technical tasks monthly summary report | `finance_reports.dart` |
| `GET` | `/technical-tasks/call-log-report` | Call-log analytics report | `finance_reports.dart` |
| `GET` | `/technician-operations/metrics` | Gatepasses, reconciliations, pending SOs, total cash held, active warranties | `technician_ops_screen.dart` |
| `GET` | `/technician-operations/lookups` | Technicians, warehouses, and spare-parts lookup data for Ops & Warranty forms | `technician_ops_screen.dart`, `ops_forms.dart` |
| `GET` | `/technician-operations/wallet/summaries` | Technician wallet balances list | `technician_ops_screen.dart` |
| `GET` / `POST` | `/technician-operations/wallet/transactions` | Wallet transaction ledger (`technician_name` filter) & record collection/deposit/expense | `technician_ops_screen.dart`, `ops_forms.dart` |
| `GET` / `POST` | `/technician-operations/gatepasses` | List spare-parts gatepasses (`search`) & create new gatepass | `technician_ops_screen.dart`, `ops_forms.dart` |
| `GET` | `/technician-operations/gatepasses/{id}` | Gatepass detail & issued items | `technician_ops_screen.dart` |
| `GET` | `/technician-operations/gatepasses/{id}/draft-so` | Prefill draft Sale Order data from consumed billable gatepass parts | `ops_forms.dart` |
| `POST` | `/technician-operations/gatepasses/{id}/return` | Reconcile returned good/defective & consumed billed/warranty parts | `ops_forms.dart` |
| `POST` | `/technician-operations/gatepasses/{id}/link-so` | Link gatepass consumed parts to a Sale Order | `ops_forms.dart` |
| `GET` / `POST` | `/technician-operations/warranty` | List & register tracked machine warranties | `technician_ops_screen.dart`, `ops_forms.dart` |
| `GET` | `/technician-operations/warranty/validate` | Validate warranty status by serial (`?serial=...`) | `technician_ops_screen.dart`, `ops_forms.dart` |

### 6.7 HRMS (Attendance, Leave, Expenses, Site Visits, Tracking, Assets, Payroll, Setup)

| Method | Endpoint | Purpose | Caller |
| --- | --- | --- | --- |
| `GET` | `/hrms/attendance/today` | Current user's today punch state, shift, & hours | `attendance_screen.dart`, `dashboard_cards.dart` |
| `GET` | `/hrms/attendance/calendar` | Month calendar attendance records (`year`, `month`) | `attendance_screen.dart` |
| `POST` | `/hrms/attendance/punch-in` | GPS punch-in (`latitude`, `longitude`, `accuracy <= 100m`, timestamp; not offline-queued) | `attendance_screen.dart` |
| `POST` | `/hrms/attendance/punch-out` | GPS punch-out (same geofence/accuracy checks; not offline-queued) | `attendance_screen.dart` |
| `GET` / `POST` | `/hrms/attendance/regularizations` | List & request attendance regularization | `hrms_forms.dart` |
| `PATCH` | `/hrms/attendance/regularizations/{id}/approve` or `reject` | Approver decision on regularization | `hrms_forms.dart` |
| `GET` | `/hrms/leave/applicable-types` | Leave types eligible for current employee | `leave_screen.dart` |
| `GET` | `/hrms/leave/balances` | Leave balances per leave type | `leave_screen.dart`, `dashboard_cards.dart` |
| `GET` | `/hrms/leave/calculate-days` | Server-side working/holiday calculation for date range | `leave_screen.dart` |
| `GET` / `POST` | `/hrms/leave/requests` | List & submit employee leave requests | `leave_screen.dart` |
| `PATCH` | `/hrms/leave/requests/{id}/cancel` | Cancel pending leave request | `leave_screen.dart` |
| `GET` | `/hrms/leave/approvals` | Manager leave approval queue | `hrms_forms.dart` |
| `PATCH` | `/hrms/leave/approvals/{id}/approve` or `reject` | Approve or reject leave request (`{ approval_remarks? }`) | `hrms_forms.dart` |
| `GET` / `POST` | `/hrms/expenses` | List claims (`view_mode=my|approvals`, `status`, `search`) & create draft/submitted claim | `expenses_screen.dart` |
| `DELETE` | `/hrms/expenses/{id}` | Delete draft claim | `expenses_screen.dart` |
| `POST` | `/hrms/expenses/{id}/{action}` | Actions: `submit`, `approve`, `reject` (`{ rejection_reason }`), `reimburse` (`{ notes? }`) | `expenses_screen.dart` |
| `POST` | `/hrms/expenses/upload-receipt` | Multipart bill/receipt upload (not queued offline) | `expenses_screen.dart` |
| `GET` / `POST` | `/hrms/site-visits` | List & plan customer site visits | `site_visits_screen.dart` |
| `POST` | `/hrms/site-visits/{id}/check-in` or `check-out` | GPS check-in / check-out at customer site (`<= 100m` accuracy; not offline-queued) | `site_visits_screen.dart` |
| `POST` | `/hrms/site-visits/{id}/cancel` | Cancel planned site visit | `site_visits_screen.dart` |
| `GET` | `/hrms/tracking/active` | Check for an active live GPS tracking session to resume | `site_visits_screen.dart` |
| `POST` | `/hrms/tracking/start` | Start live route tracking (`site_visit_id?`, `start_location`; not offline-queued) | `site_visits_screen.dart` |
| `POST` | `/hrms/tracking/points` | Batch upload buffered GPS route breadcrumbs every `30s` (not offline-queued) | `site_visits_screen.dart` |
| `POST` | `/hrms/tracking/{id}/stop` | Stop live route tracking (`end_location?`; not offline-queued) | `site_visits_screen.dart` |
| `GET` | `/hrms/assets` (`/{id}`) | Assigned / company assets list (`assigned_status`, `status`) & detail | `reports_admin.dart` |
| `GET` | `/hrms/payroll/payslips` (`/{id}`) | Employee payslips by `payroll_month=YYYY-MM` & payslip detail | `reports_admin.dart` |
| `GET` / `POST` / `PUT` / `DELETE` | `/hrms/setup/locations` | Manage office/geofence attendance locations | `setup_screens.dart` |
| `GET` | `/hrms/setup/employee-locations` | List per-employee geofence overrides | `setup_screens.dart` |
| `PUT` | `/hrms/setup/employee-locations/{employeeId}` | Update employee geofence location assignments | `setup_screens.dart` |
| `GET` / `POST` / `PUT` / `DELETE` | `/hrms/setup/leave-types` | Configure leave types | `setup_screens.dart` |
| `GET` / `POST` / `PUT` / `DELETE` | `/hrms/setup/expense-categories` | Configure expense categories | `setup_screens.dart`, `expenses_screen.dart` |
| `GET` / `PUT` | `/hrms/setup/expense-settings` | Global expense claim policies | `setup_screens.dart` |
| `GET` / `PUT` | `/hrms/setup/tracking-settings` (`org-default`) | Organization GPS tracking configuration | `setup_screens.dart` |
| `GET` / `POST` / `DELETE` | `/hrms/setup/detailed-tracking/employees` | Manage employees opted into detailed tracking | `setup_screens.dart` |
| `GET` / `POST` / `DELETE` | `/hrms/setup/return-timer/employees` | Manage employees under return-timer policy | `setup_screens.dart` |

### 6.8 Feed, Tasks, Finance & Operations Reports

| Method | Endpoint | Purpose | Caller |
| --- | --- | --- | --- |
| `GET` / `POST` | `/feed/posts` | Paginated announcements feed (`page`, `page_size`, `search`) & publish post (`feed.create`, `ALL`/`SELECTED` departments, `media_ids`) | `feed_screen.dart` |
| `PATCH` / `DELETE` | `/feed/posts/{id}` | Edit or soft-delete announcement (`feed.create` / `feed.manage`) | `feed_screen.dart` |
| `POST` | `/feed/posts/{id}/read` | Mark announcement read (not offline-queued) | `feed_screen.dart` |
| `GET` | `/feed/posts/{id}/readership` | List announcement readers (`is_author` / `feed.manage`) | `feed_screen.dart` |
| `POST` | `/feed/posts/{id}/reactions` | Toggle `LIKE`, `CELEBRATE`, or `SUPPORT` reaction | `feed_screen.dart` |
| `GET` / `POST` | `/feed/posts/{id}/comments` | List & add announcement comments | `feed_screen.dart` |
| `PATCH` / `DELETE` | `/feed/posts/{id}/comments/{cid}` | Edit or delete comment | `feed_screen.dart` |
| `GET` | `/feed/departments/eligible` | Eligible departments & live counts for targeted announcements | `feed_screen.dart` |
| `GET` | `/feed/recipients/eligible` | Searchable active colleagues for starting new direct chats | `feed_chats_tab.dart` |
| `GET` / `POST` | `/feed/conversations` | List 1:1 conversations (`page`, `page_size`) or start/open chat (`{ recipient_id }`, requires `feed.create`) | `feed_chats_tab.dart` |
| `GET` | `/feed/conversations/unread-count` | Total unread direct message count for Chats tab badge | `feed_screen.dart`, `feed_chats_tab.dart` |
| `GET` | `/feed/conversations/{id}` | Fetch conversation metadata (used on notification deep-links) | `feed_chats_tab.dart` |
| `GET` / `POST` | `/feed/conversations/{id}/messages` | List messages & send direct message (`{ content, media_ids? }`) | `feed_chats_tab.dart` |
| `POST` | `/feed/conversations/{id}/read` | Mark conversation read (not offline-queued) | `feed_chats_tab.dart` |
| `PATCH` / `DELETE` | `/feed/messages/{id}` | Edit or delete own direct message | `feed_chats_tab.dart` |
| `POST` / `GET` / `DELETE` | `/feed/media/upload`, `/feed/media/{id}` | Multipart attachment upload (`POST`/`DIRECT_MESSAGE` scope), download/open, or delete staged media | `feed_chats_tab.dart`, `feed_screen.dart` |
| `GET` / `POST` | `/tasks` | List tasks (`view`: `my`/`department`/`all`/`kanban`/`calendar`, `is_backlog`, `department_id`, `status`, `priority`, `issue_type`, `assignee_id`, `label_id`, `sprint_id`, `approval_status`, `due_date_from`, `due_date_to`, `search`) & create task (templates, labels, sprint, watchers, attachments, initial escalation) | `tasks_screen.dart`, `task_form.dart`, `dashboard_cards.dart`, `global_search_screen.dart` |
| `GET` / `PATCH` / `DELETE` | `/tasks/{id}` | Task detail, full edit (dates, hold_until, sprint, parent, completion_notes) & delete | `task_detail_screen.dart`, `task_form.dart` |
| `POST` | `/tasks/{id}/duplicate`, `/tasks/{id}/assign` | Duplicate task (with options) & update assignees/watchers | `task_detail_screen.dart` |
| `POST` | `/tasks/{id}/escalate`, `/tasks/escalate-options`, `/tasks/escalations/{eid}/comments` | Escalation candidates, create escalation, & discuss escalations | `task_detail_screen.dart`, `task_form.dart` |
| `POST` | `/tasks/{id}/submit-approval`, `/tasks/{id}/action-approval` | Submit for approval & approve/reject with notes | `task_detail_screen.dart` |
| `POST` / `DELETE` | `/tasks/{id}/dependencies`, `/tasks/dependencies/{did}` | Add/remove `BLOCKS` / `BLOCKED_BY` / `RELATES_TO` links | `task_detail_screen.dart` |
| `GET` | `/tasks/{id}/timeline` | Task audit & event timeline | `task_detail_screen.dart` |
| `POST` / `DELETE` | `/tasks/upload-file`, `/tasks/{id}/attachments`, `/tasks/attachments/{aid}`, `/tasks/voice-notes/{vid}` | Upload/attach/delete task files & play/delete voice notes | `tasks_helpers.dart`, `task_detail_screen.dart`, `task_form.dart` |
| `POST` | `/tasks/{id}/reactions`, `/tasks/comments/{cid}/reactions` | Toggle emoji reactions on tasks and comments | `task_detail_screen.dart`, `tasks_helpers.dart` |
| `POST` / `PATCH` / `DELETE` | `/tasks/{id}/subtasks`, `/tasks/subtasks/{sid}` | Add/toggle/delete subtasks | `task_detail_screen.dart` |
| `GET` / `POST` | `/tasks/subtasks/{sid}/comments`, `/tasks/subtasks/{sid}/attachments` | Subtask-level comments & attachments | `task_detail_screen.dart` |
| `POST` | `/tasks/{id}/comment` | Post task comment (`{ message, attachments? }`) | `task_detail_screen.dart` |
| `GET` | `/tasks/departments`, `/tasks/assignees`, `/tasks/workload`, `/tasks/capacity` | Departments, assignable users, team workload & capacity matrix | `tasks_screen.dart`, `task_form.dart`, `tasks_views.dart` |
| `GET` / `POST` / `PATCH` / `DELETE` | `/tasks/labels`, `/tasks/sprints`, `/tasks/templates`, `/tasks/saved-filters` | Task labels, sprints, templates & saved filter presets | `task_form.dart`, `tasks_views.dart`, `tasks_screen.dart` |
| `POST` | `/tasks/bulk-action`, `/tasks/check-deadlines`, `/tasks/check-holds` | Multi-select bulk actions & manual deadline/hold checks | `tasks_screen.dart` |
| `GET` / `POST` / `PATCH` / `DELETE` | `/tasks/recurring/schedules` (`/{id}`, `/history`, `/pause`, `/resume`, `/archive`, `/unarchive`), `/tasks/recurring/preview`, `/tasks/recurring/generate`, `/tasks/recurring/instances`, `/tasks/recurring/check-reminders` | Full recurring task schedule management, live preview & generated instances | `tasks_recurring.dart` |
| `GET` | `/financial-planning` | Financial planning dashboard/report | `finance_reports.dart` |
| `GET` | `/cargo-overview` | Cargo & shipment overview report | `module_registry.dart` |

### 6.9 Inhyma Masters & Positions

Generic CRUD pattern (`GET`, `POST`, `PATCH`/`PUT`, `DELETE`, `activate`/`deactivate`) and lightweight `/lookup` dropdown endpoints exposed by `master_catalog.dart` and `master_kit.dart`:

- **Geographic**: `/masters/countries` (`/lookup`), `/masters/states` (`/lookup`), `/masters/districts` (`/lookup`), `/masters/cities` (`/lookup`)
- **Organization & Finance**: `/masters/company-list`, `/masters/billing-companies` (`/lookup`), `/masters/banks` (`/lookup`), `/masters/currencies`, `/masters/taxes`, `/masters/hsn`, `/masters/payment-modes`, `/masters/payment-terms`, `/masters/additional-charges` (`/lookup`)
- **Company & CRM**: `/masters/company-categories` (`/lookup`), `/masters/company-sectors` (`/lookup`), `/masters/buyer-types`, `/masters/supplier-types` (`/lookup`), `/masters/agent-types` (`/lookup`), `/masters/lead-sources` (`/lookup`), `/masters/social-media`, `/masters/call-types` (`/lookup`), `/masters/options` (`/lookup`)
- **Inventory & Logistics**: `/masters/brands` (`/lookup`), `/masters/product-categories` (`/lookup`), `/masters/product-sub-categories` (`/lookup`), `/masters/uom`, `/masters/warehouses` (`/lookup`), `/masters/transports`, `/masters/adjustment-purposes`
- **HR Organization**: `/positions` (`/{id}`)

---

## 7. `Yinglima_ERP` Module API Reference

Base URL: Resolved `yinglima` (`erp-02`) API URL + `/api/v1`.

### 7.1 Buyers & Suppliers

| Method | Endpoint | Purpose | Caller |
| --- | --- | --- | --- |
| `GET` / `POST` / `PATCH` | `/buyers` (`/{id}`) | Paginated buyers list, detail, create & update | `contacts_screen.dart`, `contact_form.dart`, `yl_order_form.dart`, `dashboard_cards.dart`, `global_search_screen.dart` |
| `DELETE` | `/buyers/{id}` | Soft-delete buyer | `contacts_screen.dart` |
| `POST` | `/buyers/{id}/activate` or `deactivate` | Toggle buyer active state | `contacts_screen.dart` |
| `GET` / `POST` / `PATCH` | `/suppliers` (`/{id}`) | Paginated suppliers list, detail, create & update | `contacts_screen.dart`, `contact_form.dart`, `global_search_screen.dart` |
| `DELETE` | `/suppliers/{id}` | Soft-delete supplier | `contacts_screen.dart` |
| `POST` | `/suppliers/{id}/activate` or `deactivate` | Toggle supplier active state | `contacts_screen.dart` |

### 7.2 Sale Process & Dispatch

| Method | Endpoint | Purpose | Caller |
| --- | --- | --- | --- |
| `GET` | `/sales/metrics` | Yinglima stage metrics (`all`, `pending`, `confirmed`/`sales_confirmed`, `dispatched`, `lr`, `cancelled`) | `yl_sales_screen.dart`, `dashboard_cards.dart` |
| `GET` / `POST` | `/sales/orders` | List stage/date-filtered orders & create multi-currency export Sale Order | `yl_sales_screen.dart`, `yl_order_form.dart`, `global_search_screen.dart` |
| `GET` | `/sales/orders/{id}` | Sale order items & shipment metadata | `yl_sales_screen.dart` |
| `PATCH` | `/sales/orders/{id}/status` | Stage transition (`confirmed`, `pending`, `cancelled`, `lr`) | `yl_sales_screen.dart` |
| `POST` | `/sales/orders/{id}/dispatch` | Dispatch order (triggers outward stock movement) | `yl_sales_screen.dart` |
| `GET` | `/masters/company-list/dropdown` | Issuing organization selector in Yinglima order form | `yl_order_form.dart` |

### 7.3 Procurement, Stock Movement, Product Gallery & Prices

| Method | Endpoint | Purpose | Caller |
| --- | --- | --- | --- |
| `GET` | `/inquiries/companies` | Export inquiries grouped by buyer | `inquiries_screen.dart`, `dashboard_cards.dart` |
| `GET` | `/inquiries/companies/{buyerId}` | Consignments per buyer | `inquiries_screen.dart` |
| `GET` | `/inquiries/{id}` | Consignment line items & quotations (`POST /inquiries/items/{id}/quotations`, `PATCH /inquiries/quotations/{id}/status`, etc.) | `inquiries_screen.dart` |
| `GET` | `/inventory/product-prices` | Paginated/searchable product prices (`search`, `page_size`) | `product_prices_screen.dart`, `yl_order_form.dart`, `global_search_screen.dart` |
| `GET` | `/inventory/product-prices/{productId}/suppliers` | Multi-supplier quoted costs for a product | `product_prices_screen.dart` |
| `GET` | `/purchases/local` (`/{id}`) | Yinglima local purchases list & detail | `reports_admin.dart` |
| `GET` | `/stock/movements` (`/{id}`) | Stock movements (`movement_type=inward|outward`, `source_type=local_purchase|sale_process|direct`) & detail | `reports_admin.dart` |

### 7.4 Shipment Planning (`/planning/*`)

| Method | Endpoint | Purpose | Caller |
| --- | --- | --- | --- |
| `GET` / `POST` | `/planning/sheets` | List & create planning sheets (`name`, `mum_group_label`, `organization_id`, `description`) | `planning_screen.dart` |
| `PATCH` / `DELETE` | `/planning/sheets/{id}` | Rename (`version` optimistic concurrency) or delete planning sheet | `planning_screen.dart` |
| `PATCH` | `/planning/sheets/{id}/group-label` | Update grouped column header (`mum_group_label`) | `planning_screen.dart` |
| `POST` | `/planning/sheets/{id}/duplicate` | Duplicate planning sheet structure/rows | `planning_screen.dart` |
| `GET` | `/planning/sheets/{id}/grid` | Paginated spreadsheet rows & columns (`offset`, `limit`) | `planning_screen.dart` |
| `GET` | `/planning/sheets/{id}/history` | Change audit history for a planning sheet | `planning_screen.dart` |
| `POST` | `/planning/sheets/{id}/item-source/auto-populate` | Populate rows from linked item source | `planning_screen.dart` |
| `GET` | `/planning/status-tags` | Custom cell/row status tags and hex colors | `planning_screen.dart` |
| `PATCH` / `DELETE` | `/planning/sheets/{id}/columns/{colId}` | Rename or delete planning column | `planning_screen.dart` |
| `POST` | `/planning/sheets/{id}/columns/{colId}/move` | Reorder column (`{ position }`) | `planning_screen.dart` |
| `PUT` | `/planning/sheets/{id}/columns/{colId}/description` | Update column description/tooltip | `planning_screen.dart` |
| `PUT` | `/planning/sheets/{id}/columns/{colId}/status-color-enabled` | Enable/disable cell status colors for column | `planning_screen.dart` |
| `PUT` | `/planning/sheets/{id}/rows/{rowId}/columns/{colId}/value` | Update cell manual/TEST/APPROVAL DATE value | `planning_screen.dart` |
| `PUT` | `/planning/sheets/{id}/rows/{rowId}/columns/{colId}/status` | Set cell status color & custom tag (`status_color`, `custom_status_tag_id`) | `planning_screen.dart` |
| `PUT` | `/planning/sheets/{id}/rows/{rowId}/columns/{colId}/description` | Save cell-level note/description | `planning_screen.dart` |

### 7.5 Yinglima Finance & Reports

| Method | Endpoint | Purpose | Caller |
| --- | --- | --- | --- |
| `GET` | `/finance/consignment-overview` | Consignment financial summary & receivables | `consignment_overview_screen.dart`, `dashboard_cards.dart` |
| `GET` | `/finance/report` | Yinglima consolidated financial report | `finance_reports.dart` |
| `GET` | `/finance/vat-returns` | VAT return filings & summary | `finance_reports.dart` |

### 7.6 Yinglima Masters

Shared catalog routes managed through `master_catalog.dart` and `master_kit.dart`:
- `/masters/countries` (`/lookup`), `/masters/states` (`/lookup`), `/masters/cities` (`/lookup`), `/masters/company-list`
- `/masters/currencies`, `/masters/banks` (`/lookup`), `/masters/buyer-types`, `/masters/supplier-types` (`/lookup`)
- `/masters/product-categories` (`/lookup`), `/masters/product-sub-categories` (`/lookup`), `/masters/brands` (`/lookup`), `/masters/uom`, `/masters/payment-terms`, `/masters/warehouses` (`/lookup`)

---

## 8. Recent Changes & Parity Extensions

Summary of changes applied in `Mobile_App/` beyond the initial commit:

1. **Startup Crash Fix & Zero-Flag `flutter run` Support**:
   - `AppConfig` (`lib/core/config/app_config.dart`): Added strict `isValidApiBase()` / `cleanApiBase()` URL validation to reject relative paths (such as bare `/api/v1`) and prevent `Dio` `Invalid argument (baseUrl)` crashes on startup.
   - Bundled `env/` assets in `pubspec.yaml` and added `AppConfig.loadBundledEnv()` (called at the start of `SessionController.start()`), so running bare `flutter run` automatically loads `env/production.json` without needing `--dart-define-from-file`.
   - Added `.idea/runConfigurations/main_dart.xml` for Android Studio / IntelliJ default launch configuration and verified behavior in `test/startup_config_test.dart`.
2. **ERP Switcher & Shared Lookup/Filter Widgets**:
   - Introduced `lib/core/widgets/lookup_kit.dart` (`fetchLookup`, `showSearchPicker`, `showMultiPicker`, `lookupLabel`) for consistent searchable dropdown/multi-select pickers across Inhyma and Yinglima forms.
   - Extended `MasterConfig` (`lib/features/modules/common/master_kit.dart`) with optional async `filterFields` support for master list screens.
3. **Inhyma Document-Parity Additions (`lib/features/modules/inhyma/**` & `common/**`)**:
   - **Companies & Contacts (`companies_screen.dart`, `company_form.dart`)**: Full demographic/business/potential filter sheet, date range filters, two-step form, duplicate phone check (`/companies/check-contact-number`), activate/deactivate, delete, and full sub-contacts CRUD (`/companies/{id}/contacts`).
   - **Agents & Industrial Zones (`contacts_extra_screens.dart`)**: Dedicated searchable lists with filters, detail screens, create/edit forms, delete actions, and duplicate checks (`/agents/check-duplicate`, `/industrial-zones/check-name`).
   - **Follow-Ups & CRM (`follow_ups_screen.dart`, `crm_leads_screen.dart`, `crm_forms.dart`)**: Standalone Call Log & Follow-Ups report (`/follow-ups`) plus CRM stage transitions (`/crm/leads/{id}/stage-transition`).
   - **Sales & Proforma (`proforma_screen.dart`, `sales_process_screen.dart`, `sales_forms.dart`)**: Lead source, salesperson, and date-range filters; Proforma/Sale Order creation & editing parity; Deleted Orders restore (`/sales/deleted-orders/{id}/restore`).
   - **Purchases (`purchases_screen.dart`, `purchase_forms.dart`)**: Native Local & Import Purchase order creation/editing forms (`/purchase/local-orders`, `/purchase/import-orders`) with multipart bill uploads.
   - **Product Master & Stock (`product_master.dart`, `product_stock_screen.dart`, `stock_screens.dart`)**: Category/sub-category/brand filters (`MasterConfig.filterFields`), image & spec document upload, package dimensions report, universal machine spares view, Goods Expected report, and stock transfer/adjustment/discount-payment refinements.
   - **Reports (`finance_reports.dart`)**: Added `Sales summary` tab (`/sales/metrics`) alongside Call Log Report and Monthly Summary in `GeneralReportsScreen`.
   - **Tests (`test/inhyma_parity_test.dart`)**: Added widget and parity unit test coverage across new forms, filters, and registries.
4. **Android AGP 9 / Built-in Kotlin Plugin Upgrades**:
   - Upgraded `device_info_plus` (`^13.3.0`), `package_info_plus` (`^10.2.2`), `file_picker` (`^13.6.3`), and `flutter_secure_storage` (`^11.2.0`) in `pubspec.yaml` to eliminate Flutter's Kotlin Gradle Plugin (KGP) deprecation warning and remove discontinued `flutter_secure_storage_macos` / `js` transitive packages.
   - Updated `lib/core/widgets/file_upload.dart` to use `FilePicker.pickFile(...)` (removing `FilePicker.platform` / `FilePickerResult` removed in `file_picker` 12+/13.x).
   - Updated `lib/core/storage/secure_store.dart` to use `AndroidOptions()` (RSA-OAEP + AES-GCM defaults, removing deprecated `encryptedSharedPreferences: true` dropped in `flutter_secure_storage` 11.x).
5. **Feed Announcements & Direct Messaging (Chats) Parity (`feed_screen.dart`, `feed_chats_tab.dart`)**:
   - Upgraded `FeedScreen` to match the web `FeedPage` dual-tab experience: **Announcements** + **Chats** (Direct Messages) with a live unread badge on the Chats tab.
   - Added full 1:1 Direct Messaging in `feed_chats_tab.dart`: searchable conversation list, colleague picker (`GET /feed/recipients/eligible`, `POST /feed/conversations`), real-time polling + WebSocket refresh, chat thread (`ChatThreadScreen`), message copy/edit/delete, media attachments (`POST /feed/media/upload`, `GET /feed/media/{id}`), and mark-read tracking.
   - Enhanced Announcements with department targeting (`ALL`/`SELECTED`), attachment uploads, edit/delete post & comments, and readership list viewer (`/feed/posts/{id}/readership`), plus notification query deep-linking (`link_resolver.dart`, `router.dart`, `module_screen.dart`) to `/m/feed?tab=messages&conversation_id=...`.
6. **Enterprise Tasks Full Parity (`tasks_screen.dart`, `task_detail_screen.dart`, `tasks_views.dart`, `tasks_recurring.dart`, `tasks_helpers.dart`, `forms/task_form.dart`)**:
   - Added complete scope & planning views: `My Tasks`, `Department` (`/tasks/departments`), `All Visible`, `Backlog`, `Kanban Board`, `Calendar` (with day due list & quick date creation), `Timeline` (progress bars), and `Recurring` schedules/instances.
   - Added multi-facet & saved filters, quick date presets (`Overdue`, `Due today`, `Next 7 days`, `Previously mine`), multi-select bulk actions (`/tasks/bulk-action`), `Workload & Capacity` dashboard, `Sprints`, and `Task Templates` managers.
   - Upgraded task creation/editing & detail tabs (`Details`, `Subtasks`, `Activity`, `Links`) with labels, watchers, parent/sprint links, subtask CRUD & collaboration, task/comment attachments & reactions, activity timeline, assignment history, escalations + discussion, approvals workflow, duplicate/delete, and notification deep-linking (`/m/tasks?task_id=...`).
7. **Technical Tasks Parity & Type Fix (`technical_tasks_screen.dart`, `technical_tasks_helpers.dart`, `forms/technical_task_form.dart`)**:
   - Extracted shared `TechTaskAccess` permission helpers into `technical_tasks_helpers.dart` (resolving the duplicate-class runtime `_TypeError`).
   - Added multi-select bulk status update & bulk delete (`POST /technical-tasks/bulk-delete`), single-task delete (`DELETE /technical-tasks/{id}`), record payment action (`POST /technical-tasks/{id}/record-payment`), enhanced filters/sort/tabs with live counts, and full call-log/task-log detail actions.
8. **Payments Module Parity (`payments_screen.dart`)**:
   - Added Total / Paid / Due KPI cards (`GET /technical-tasks/payment-summary`), `All` / `Pending` / `Completed` tabs, Record Payment dialog (`POST /technical-tasks/{id}/record-payment` with receipt upload), Add New Payment flow (`POST /technical-tasks` + optional immediate upfront collection), and bulk delete (`POST /technical-tasks/bulk-delete`).
9. **Technician Ops & Wallet Parity + Warranty Tab Fix (`technician_ops_screen.dart`, `forms/ops_forms.dart`)**:
   - Displays **both** Technician Live Wallet Balances and the **Wallet Transaction History Ledger** inline under the Wallets tab.
   - Added gatepass creation (`POST /technician-operations/gatepasses`), draft SO lookup (`GET .../draft-so`), warranty registration (`POST /technician-operations/warranty`), lookups (`GET /technician-operations/lookups`), and fixed warranty validation query param (`?serial=...`).
   - Fixed the blank Warranty tab / inline button layout crash under `AppTheme.dark()` by scoping inline buttons via `inlineFilledStyle()` / `inlineOutlinedStyle()`.
10. **Standardized Empty States & Dark-Theme Inline Button Styles (`common.dart`, `paged_list.dart`)**:
    - Added global `noDataText = 'No Data Available'` constant in `lib/core/widgets/common.dart` and updated `PagedList` and list/tab/report screens across `Mobile_App` to render `No Data Available` consistently when datasets are empty.
    - Added `inlineFilledStyle()` and `inlineOutlinedStyle()` helpers so `FilledButton` / `OutlinedButton` inside `Row` / `Wrap` toolbars do not inherit `Size.fromHeight(...)` (`width: double.infinity`) from `AppTheme`.
11. **Companies Full Parity (`companies_screen.dart`, `companies_detail_tabs.dart`, `companies_helpers.dart`, `forms/company_form.dart`)**:
    - Added Active/Inactive tabs, inline grade (`PATCH /companies/{id}/grade`) & potential (`PATCH /companies/{id}/potential`) editing, bulk selection (activate/deactivate/delete), CSV export (`/companies/export`) & import (`/companies/import?update_existing=...`).
    - Upgraded Company Detail to 4 tabs including **Contacts** CRUD, **Leads** (`GET/POST /leads`), and **Call Logs** (`GET/POST /follow-ups`).
    - Enhanced the 2-step Company form with local GST prefix state detection (**Fetch Data**), conditional B2C Monthly Turnover / import fields, `products_interested` string serialization, company lookup (`/companies/lookup`), media upload (`/companies/upload-media`), and inline city creation (`POST /masters/cities`).
12. **CRM Lead Database, Pipeline Setup & Salesperson Configuration Parity**:
    - **CRM Lead Database (`crm_leads_screen.dart`, `crm_lead_tabs.dart`, `crm_quotations_tab.dart`, `crm_leads_helpers.dart`, `forms/crm_forms.dart`)**: Added `All Leads`, `Kanban`, `Unassigned` (with reasons), `Team Oversight` (`/crm/team-oversight`, `/crm/daily-work/summary`), and `History` (`/crm/assignment-history`); 5-tab Lead Detail (`Overview`, `Activities`, `Follow-ups`, `Quotations` with versioning/status/PDF/share-activity & `/crm/products/lookup`, and `History` timeline/stage-history); interested products CRUD; CSV import preview/confirm; reassign; follow-up edit & sync-task; and backfill company links.
    - **CRM Pipeline Setup (`crm_pipelines_screen.dart`, `module_registry.dart`, `crm_leads_screen.dart`, `setup_screens.dart`)**: Replaced generic `MasterListScreen` with dedicated `CrmPipelinesScreen`, `CrmPipelineFormScreen` (**Standard Template (5 stages)** vs **Custom Pipeline** with interactive Draft Stage Builder & validation), and `CrmPipelineStagesScreen` (stage reorder via `PUT .../stages/reorder`, quick **Set Initial**, toggle-active, modal add/edit, guarded delete), plus `CrmPipelineAccess` matching backend permissions.
    - **Salesperson Configuration (`salesperson_config_screen.dart`, `module_registry.dart`, `crm_leads_screen.dart`, `setup_screens.dart`)**: Replaced basic form/list with `SalespersonConfigScreen` & `SalespersonConfigureScreen`: `SalespersonDistributionAccess` (`crm.distribution.view` vs `crm.distribution.manage`), KPI cards (**Eligible**, **Territories**, **Active Leads**), search + `All | Eligible | Not Eligible` tabs + Department & Territory dropdowns (wildcard-aware), bulk eligibility selection/confirmation (`POST /crm/distribution/salespeople/bulk-eligibility`), rich cards (`ineligibility_reasons`, remaining capacity, lead counts, `All Territories` badge), inactive-user lock guard, `All Territories` vs `Specific Territories` mode with searchable state list, collapsible Advanced Settings, and `PopScope` unsaved-changes guard.

---

## Verification Notes

- Verified against static analysis (`flutter analyze --no-fatal-infos --no-pub`: `ANALYZE_EXIT=0`, 0 errors/warnings; only pre-existing Flutter SDK deprecation/style infos) and widget/unit tests (`flutter test --no-pub`: `67` tests passing, `TEST_EXIT=0`) in `Mobile_App/`.
- Whenever a web sidebar (`../<ERP>/frontend/src/lib/nav.ts`) changes, regenerate mobile menus via `node tool/gen_nav.js` and update this document if new endpoints or architectural components are added.
