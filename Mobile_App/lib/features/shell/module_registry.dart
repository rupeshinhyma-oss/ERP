import 'package:flutter/widgets.dart';

import '../auth/state/session_state.dart';
import '../home/dashboard_screen.dart';
import '../modules/common/master_catalog.dart';
import '../modules/common/master_kit.dart';
import '../modules/common/product_master.dart';
import '../modules/common/rbac_screens.dart';
import '../modules/common/settings_screens.dart';
import '../modules/inhyma/price_list_screen.dart';
import '../modules/inhyma/setup_screens.dart';
import '../modules/yinglima/planning_screen.dart';
import '../modules/control_plane/audit_screen.dart';
import '../modules/control_plane/global_users_screen.dart';
import '../modules/common/finance_reports.dart';
import '../modules/common/reports_admin.dart';
import '../modules/inhyma/forms/sales_forms.dart';
import '../modules/inhyma/attendance_screen.dart';
import '../modules/inhyma/companies_screen.dart';
import '../modules/inhyma/contacts_extra_screens.dart';
import '../modules/inhyma/crm_leads_screen.dart';
import '../modules/inhyma/crm_pipelines_screen.dart';
import '../modules/inhyma/expenses_screen.dart';
import '../modules/inhyma/feed_screen.dart';
import '../modules/inhyma/inquiries_screen.dart';
import '../modules/inhyma/leave_screen.dart';
import '../modules/inhyma/payments_screen.dart';
import '../modules/inhyma/purchases_screen.dart';
import '../modules/inhyma/salesperson_config_screen.dart';
import '../modules/inhyma/product_stock_screen.dart';
import '../modules/inhyma/proforma_screen.dart';
import '../modules/inhyma/sales_process_screen.dart';
import '../modules/inhyma/site_visits_screen.dart';
import '../modules/inhyma/stock_screens.dart';
import '../modules/inhyma/tasks_screen.dart';
import '../modules/inhyma/technical_tasks_screen.dart';
import '../modules/inhyma/technician_ops_screen.dart';
import '../modules/yinglima/consignment_overview_screen.dart';
import '../modules/yinglima/contacts_screen.dart';
import '../modules/yinglima/product_prices_screen.dart';
import '../modules/yinglima/yl_sales_screen.dart';
import 'nav_models.dart';

/// Native mobile screens, keyed by `"<erpKey>/<navKey>"` (nav keys from the web sidebar).
/// Every menu entry now has a native screen; anything new on the web that is not here yet opens
/// ModuleScreen's "open in web" placeholder (automatic sign-in).
typedef ModuleBuilder = Widget Function(BuildContext context, ErpContext ctx, NavItem item);

final Map<String, ModuleBuilder> nativeModules = {
  // ---- Phase 1 (Inhyma) ----
  'inhyma/companies': (_, ctx, __) => CompaniesScreen(ctx: ctx),
  'inhyma/sales-process': (_, ctx, __) => SalesProcessScreen(ctx: ctx),
  'inhyma/proforma': (_, ctx, __) => ProformaScreen(ctx: ctx),
  'inhyma/product-stock': (_, ctx, __) => ProductStockScreen(ctx: ctx),
  'inhyma/technical-tasks': (_, ctx, __) => TechnicalTasksScreen(ctx: ctx),
  // ---- Phase 2 (Inhyma) ----  (Sales Process & Proforma stage changes live inside their Phase 1 screens)
  'inhyma/tasks': (_, ctx, __) => TasksScreen(ctx: ctx),
  'inhyma/crm-leads': (_, ctx, __) => CrmLeadsScreen(ctx: ctx),
  'inhyma/hrms-attendance': (_, ctx, __) => AttendanceScreen(ctx: ctx),
  'inhyma/hrms-leave': (_, ctx, __) => LeaveScreen(ctx: ctx),
  // ---- Phase 3 (Inhyma) ----  (SO / PI / gate pass PDFs live inside their screens)
  'inhyma/hrms-expenses': (_, ctx, __) => ExpensesScreen(ctx: ctx),
  'inhyma/hrms-site-visit': (_, ctx, __) => SiteVisitsScreen(ctx: ctx),
  'inhyma/feed': (_, ctx, __) => FeedScreen(ctx: ctx),
  // ---- Phase 6 (Inhyma) ----
  'inhyma/local-purchases': (_, ctx, __) => PurchasesScreen(ctx: ctx, kind: PurchaseKind.local),
  'inhyma/import-purchases': (_, ctx, __) => PurchasesScreen(ctx: ctx, kind: PurchaseKind.importOrder),
  'inhyma/stock-transfer': (_, ctx, __) => StockTransferScreen(ctx: ctx),
  'inhyma/stock-adjustment': (_, ctx, __) => StockAdjustmentScreen(ctx: ctx),
  'inhyma/discount-payments': (_, ctx, __) => DiscountPaymentsScreen(ctx: ctx),
  // ---- Phase 7 (Inhyma) ----
  'inhyma/technician-operations': (_, ctx, __) => TechnicianOpsScreen(ctx: ctx),
  'inhyma/payments': (_, ctx, __) => PaymentsScreen(ctx: ctx),
  'inhyma/purchase-suppliers': (_, ctx, __) => YlContactsScreen(ctx: ctx, kind: YlContactKind.supplier), // same /suppliers API shape
  'inhyma/reports-cargo-overview': (_, ctx, __) => YlConsignmentOverviewScreen(ctx: ctx, basePath: '/cargo-overview', title: 'Cargo Overview'),
  // ---- Reports & admin (Inhyma) ----
  'inhyma/product-gallery': (_, ctx, __) => ProductGalleryScreen(ctx: ctx),
  'inhyma/reports-re-order': (_, ctx, __) => reorderReport(ctx),
  'inhyma/reports-stock-transactions': (_, ctx, __) => StockTransactionsScreen(ctx: ctx),
  'inhyma/reports-deleted-orders': (_, ctx, __) => DeletedOrdersScreen(ctx: ctx),
  'inhyma/hrms-assets': (_, ctx, __) => assetsScreen(ctx),
  'inhyma/hrms-payroll': (_, ctx, __) => PayslipsScreen(ctx: ctx),
  'inhyma/users': (_, ctx, __) => usersAdmin(ctx),
  'inhyma/audit': (_, ctx, __) => auditLog(ctx),
  'inhyma/trash': (_, ctx, __) => TrashScreen(ctx: ctx),
  'inhyma/reports-general': (_, ctx, __) => GeneralReportsScreen(ctx: ctx),
  'inhyma/reports-financial-planning': (_, ctx, __) => FinancialPlanningScreen(ctx: ctx),
  'inhyma/agents': (_, ctx, __) => AgentsScreen(ctx: ctx),
  'inhyma/industrial-zones': (_, ctx, __) => IndustrialZonesScreen(ctx: ctx),
  // ---- Phase 4 (Yinglima) ----
  'yinglima/buyers': (_, ctx, __) => YlContactsScreen(ctx: ctx, kind: YlContactKind.buyer),
  'yinglima/suppliers': (_, ctx, __) => YlContactsScreen(ctx: ctx, kind: YlContactKind.supplier),
  'yinglima/sale-process': (_, ctx, __) => YlSaleProcessScreen(ctx: ctx),
  'yinglima/inquiries': (_, ctx, __) => InquiriesScreen(ctx: ctx), // same /inquiries API as Inhyma
  'yinglima/product-prices': (_, ctx, __) => YlProductPricesScreen(ctx: ctx),
  'yinglima/consignment-overview': (_, ctx, __) => YlConsignmentOverviewScreen(ctx: ctx),
  'yinglima/product-gallery': (_, ctx, __) => ProductGalleryScreen(ctx: ctx),
  'yinglima/local-purchases': (_, ctx, __) => ylLocalPurchases(ctx),
  'yinglima/stock-movement': (_, ctx, __) => ylStockMovements(ctx),
  'yinglima/users': (_, ctx, __) => usersAdmin(ctx),
  'yinglima/audit': (_, ctx, __) => auditLog(ctx),
  'yinglima/trash': (_, ctx, __) => TrashScreen(ctx: ctx),
  'yinglima/finance-report': (_, ctx, __) => YlFinanceReportScreen(ctx: ctx),
  'yinglima/vat-return': (_, ctx, __) => YlVatReturnScreen(ctx: ctx),
  // ---- Phase 5 (ERP_Main control plane) ----
  'control-plane/users': (_, ctx, __) => GlobalUsersScreen(ctx: ctx),
  'control-plane/audit': (_, ctx, __) => GlobalAuditScreen(ctx: ctx),
  'control-plane/roles': (_, ctx, __) => MasterListScreen(ctx: ctx, config: platformRolesConfig()),
  'control-plane/settings-general': (_, ctx, __) => PlatformSettingsScreen(ctx: ctx),
  // ---- Setup & masters (all three) ----
  'inhyma/dashboard': (_, ctx, __) => DashboardScreen(ctx: ctx),
  'yinglima/dashboard': (_, ctx, __) => DashboardScreen(ctx: ctx),
  'control-plane/dashboard': (_, ctx, __) => DashboardScreen(ctx: ctx),
  'inhyma/masters-products': (_, ctx, __) => MasterListScreen(ctx: ctx, config: productMasterConfig(ctx)),
  'yinglima/masters-products': (_, ctx, __) => MasterListScreen(ctx: ctx, config: productMasterConfig(ctx)),
  'inhyma/masters-price-list': (_, ctx, __) => PriceListScreen(ctx: ctx),
  'inhyma/positions': (_, ctx, __) => MasterListScreen(ctx: ctx, config: positionsConfig(ctx)),
  'yinglima/positions': (_, ctx, __) => MasterListScreen(ctx: ctx, config: positionsConfig(ctx)),
  'inhyma/rbac': (_, ctx, __) => MasterListScreen(ctx: ctx, config: departmentsConfig(ctx)),
  'yinglima/rbac': (_, ctx, __) => MasterListScreen(ctx: ctx, config: departmentsConfig(ctx)),
  'inhyma/organization': (_, ctx, __) => OrganizationSettingsScreen(ctx: ctx),
  'yinglima/organization': (_, ctx, __) => OrganizationSettingsScreen(ctx: ctx),
  'inhyma/crm-pipelines': (_, ctx, __) => CrmPipelinesScreen(ctx: ctx),
  'inhyma/crm-distribution': (_, ctx, __) => SalespersonConfigScreen(ctx: ctx),
  'inhyma/hrms-setup': (_, ctx, __) => HrmsSetupScreen(ctx: ctx),
  'yinglima/planning': (_, ctx, __) => PlanningScreen(ctx: ctx),
  'yinglima/notification-settings': (_, ctx, __) => NotificationRulesScreen(ctx: ctx),
  for (final e in inhymaMasters.entries) 'inhyma/${e.key}': (_, ctx, __) => MasterListScreen(ctx: ctx, config: e.value),
  for (final e in yinglimaMasters.entries) 'yinglima/${e.key}': (_, ctx, __) => MasterListScreen(ctx: ctx, config: e.value),
};

ModuleBuilder? nativeModuleFor(String erpKey, String navKey) => nativeModules['$erpKey/$navKey'];
