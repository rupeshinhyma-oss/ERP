// GENERATED from the web apps' src/lib/nav.ts (Inhyma_ERP, Yinglima_ERP, ERP_Main) -- do not edit by hand.
// Regenerate with tool/gen_nav.js whenever a web sidebar changes, so mobile menus stay identical to the web.
// ignore_for_file: lines_longer_than_80_chars
import 'nav_models.dart';

const List<NavSection> inhymaNav = [
  NavSection(label: "DASHBOARD", items: [
    NavItem(key: "dashboard", label: "Dashboard", path: "/dashboard", icon: "dashboard", ),
    NavItem(key: "feed", label: "Feed", path: "/feed", icon: "messageSquare", ),
  ]),
  NavSection(label: "TASK", items: [
    NavItem(key: "tasks", label: "Tasks", path: "/tasks", icon: "task", ),
    NavItem(key: "technical-tasks", label: "Technical Tasks", path: "/technical-task/list", icon: "wrench", permission: "technicaltask.view", ),
    NavItem(key: "payments", label: "Payments", path: "/payments", icon: "currency", permission: "payment.view", ),
    NavItem(key: "technician-operations", label: "Technician Ops & Wallet", path: "/technician-operations", icon: "truck", permission: "technician_operations.view", ),
  ]),
  NavSection(label: "CONTACT", items: [
    NavItem(key: "companies", label: "Companies", path: "/companies", icon: "building", permission: "company.view", ),
    NavItem(key: "agents", label: "Agents", path: "/agents", icon: "idCard", permission: "agent.view", ),
    NavItem(key: "industrial-zones", label: "Industrial Zones", path: "/industrial/zones/list", icon: "pin", permission: "zone.view", ),
  ]),
  NavSection(label: "CRM", items: [
    NavItem(key: "crm-leads", label: "Lead Database", path: "/crm/leads", icon: "lead", permission: "crm.leads.view", allowActiveSalesperson: "leads", ),
    NavItem(key: "crm-pipelines", label: "Pipeline Setup", path: "/crm/pipelines", icon: "pipeline", anyPermissions: ["crm.pipelines.view", "crm.pipelines.manage"], allowActiveSalesperson: "pipelines", ),
    NavItem(key: "crm-distribution", label: "Salesperson Configuration", path: "/crm/distribution", icon: "users", permission: "crm.distribution.view", ),
  ]),
  NavSection(label: "INVENTORY", items: [
    NavItem(key: "product-stock", label: "Product Stock", path: "/product-stock/list", icon: "stock", permission: "product_stock.view", ),
    NavItem(key: "stock-adjustment", label: "Stock Adjustment", path: "/stock-adjustment", icon: "sliders", permission: "stock_adjustment.view", ),
    NavItem(key: "stock-transfer", label: "Stock Transfer", path: "/stock-transfer", icon: "transfer", anyPermissions: ["stock_transfer.view", "stock_transfer.pending.view", "stock_transfer.confirmed.view", "stock_transfer.received.view", "stock_transfer.cancel.view", "stock_transfer.manage"], ),
    NavItem(key: "masters-products", label: "Product Master", path: "/product/list", icon: "box", permission: "product.view", ),
    NavItem(key: "product-gallery", label: "Product Gallery", path: "/product-gallery", icon: "image", permission: "productgallery.view", ),
    NavItem(key: "masters-categories", label: "Categories", path: "/masters/categories", icon: "layers", permission: "category.view", ),
    NavItem(key: "masters-subcategories", label: "Sub Categories", path: "/masters/subcategories", icon: "folderTree", permission: "subcategory.view", ),
    NavItem(key: "masters-brands", label: "Brands", path: "/masters/brands", icon: "award", permission: "brand.view", ),
  ]),
  NavSection(label: "SALE", items: [
    NavItem(key: "proforma", label: "Proforma", path: "/proforma-invoice/list", icon: "fileText", anyPermissions: ["proforma.view", "proforma.pending.view", "proforma.admin_approved.view", "proforma.confirmed.view", "proforma.cancelled.view", "proforma.manage"], ),
    NavItem(key: "sales-process", label: "Sales Process", path: "/sales/process", icon: "shoppingCart", anyPermissions: ["saleorder.view", "saleorder.pending.view", "saleorder.sales_confirmed.view", "saleorder.admin_approved.view", "saleorder.acc_confirmed.view", "saleorder.gatepass_created.view", "saleorder.dispatched.view", "saleorder.gatepass_cancelled.view", "saleorder.lr.view", "saleorder.cancelled.view", "saleorder.approve", "saleorder.accounts", "saleorder.warehouse", "saleorder.manage"], ),
    NavItem(key: "discount-payments", label: "Discount Payments", path: "/discount-payments/list", icon: "creditCard", anyPermissions: ["discount_payment.view", "discount_payment.pending.view", "discount_payment.completed.view", "discount_payment.manage"], ),
  ]),
  NavSection(label: "PURCHASE", items: [
    NavItem(key: "local-purchases", label: "Local Purchase", path: "/purchase/localpurchase", icon: "shoppingBag", anyPermissions: ["localpurchase.view", "localpurchase.manage"], ),
    NavItem(key: "import-purchases", label: "Import Purchase", path: "/purchase/importpurchase", icon: "ship", anyPermissions: ["importpurchase.view", "importpurchase.pending.view", "importpurchase.confirmed.view", "importpurchase.received.view", "importpurchase.closed.view", "importpurchase.manage"], ),
    NavItem(key: "purchase-suppliers", label: "Suppliers", path: "/purchase/suppliers", icon: "factory", anyPermissions: ["supplier.view", "supplier.manage"], ),
  ]),
  NavSection(label: "REPORTS", items: [
    NavItem(key: "reports-re-order", label: "Re-Order", path: "/reports/re-order", icon: "reorder", anyPermissions: ["reorder.view", "reorder.manage"], ),
    NavItem(key: "reports-stock-transactions", label: "Stock Transactions", path: "/reports/stock-transactions", icon: "refresh", anyPermissions: ["stock_transactions.view", "stock_transactions.manage"], ),
    NavItem(key: "reports-deleted-orders", label: "Deleted Orders", path: "/reports/deleted-orders", icon: "fileX", anyPermissions: ["deleted_orders.view", "deleted_orders.manage", "trash.view", "saleorder.view", "saleorder.approve", "saleorder.delete", "saleorder.manage"], ),
    NavItem(key: "reports-general", label: "General Reports", path: "/reports/general", icon: "pieChart", anyPermissions: ["general_reports.view", "general_reports.call_logs.view", "general_reports.monthly_summary.view", "general_reports.manage", "technicaltask.view", "technicaltask.call_logs.view", "technicaltask.manage"], ),
    NavItem(key: "reports-financial-planning", label: "Financial Planning Report", path: "/reports/financial-planning", icon: "barChart", anyPermissions: ["financial_planning.view", "financial_planning.cleared.view", "financial_planning.manage", "importpurchase.view", "importpurchase.manage", "localpurchase.view", "localpurchase.manage", "purchase.view", "saleorder.view", "saleorder.accounts", "saleorder.approve", "saleorder.manage"], ),
    NavItem(key: "reports-cargo-overview", label: "Cargo Overview", path: "/reports/cargo-overview", icon: "anchor", anyPermissions: ["cargo_overview.view", "cargo_overview.export", "cargo_overview.finance.view", "cargo_overview.gallery.view", "cargo_overview.gallery.upload", "cargo_overview.gallery.delete", "cargo_overview.cargo_status.view", "cargo_overview.cargo_status.edit", "cargo_overview.product_summary.view"], ),
  ]),
  NavSection(label: "HRMS", items: [
    NavItem(key: "hrms-attendance", label: "Attendance", path: "/hrms/attendance", icon: "userCheck", permission: "hrms.attendance", ),
    NavItem(key: "hrms-leave", label: "Leave", path: "/hrms/leave", icon: "calendar", permission: "hrms.leave", ),
    NavItem(key: "hrms-assets", label: "Asset Management", path: "/hrms/assets", icon: "barcode", permission: "hrms.assets", ),
    NavItem(key: "hrms-expenses", label: "Expense Management", path: "/hrms/expenses", icon: "receipt", permission: "hrms.expenses", ),
    NavItem(key: "hrms-site-visit", label: "Site Visit", path: "/hrms/site-visit", icon: "map", permission: "hrms.site_visits", ),
    NavItem(key: "hrms-payroll", label: "Payroll", path: "/hrms/payroll", icon: "coins", permission: "hrms.payroll", ),
    NavItem(key: "hrms-setup", label: "Setup", path: "/hrms/setup", icon: "userCog", permission: "hrms.setup", ),
  ]),
  NavSection(label: "USER MANAGEMENT", items: [
    NavItem(key: "users", label: "Users", path: "/users", icon: "user", anyPermissions: ["user.view", "user.manage"], ),
    NavItem(key: "positions", label: "Positions", path: "/positions", icon: "briefcase", anyPermissions: ["position.view", "position.manage"], ),
    NavItem(key: "rbac", label: "Departments & Permissions", path: "/rbac", icon: "shield", anyPermissions: ["roles_permissions.view", "roles_permissions.manage"], ),
  ]),
  NavSection(label: "SETTINGS", items: [
    NavItem(key: "masters-group", label: "Masters", path: "", icon: "database", children: [
          NavItem(key: "masters-cities", label: "Cities", path: "/masters/cities", icon: "", permission: "city.view", ),
          NavItem(key: "masters-districts", label: "Districts", path: "/masters/districts", icon: "", permission: "district.view", ),
          NavItem(key: "masters-states", label: "States", path: "/masters/states", icon: "", permission: "state.view", ),
          NavItem(key: "masters-countries", label: "Countries", path: "/masters/countries", icon: "", permission: "country.view", ),
          NavItem(key: "masters-currencies", label: "Currencies", path: "/masters/currencies", icon: "", permission: "currency.view", ),
          NavItem(key: "masters-taxes", label: "Taxes", path: "/masters/taxes", icon: "", permission: "tax.view", ),
          NavItem(key: "masters-price-list", label: "Price List", path: "/masters/price-list", icon: "", permission: "product.view", ),
          NavItem(key: "masters-additional-charges", label: "Additional Charges", path: "/masters/additional-charges", icon: "", permission: "additionalcharge.view", ),
          NavItem(key: "masters-social-media", label: "Social Media", path: "/masters/social-media", icon: "", permission: "socialmedia.view", ),
          NavItem(key: "masters-agent-types", label: "Agent Types", path: "/masters/agent-types", icon: "", permission: "agenttype.view", ),
          NavItem(key: "masters-company-categories", label: "Company Categories", path: "/masters/company-categories", icon: "", permission: "companycategory.view", ),
          NavItem(key: "masters-company-sectors", label: "Company Sectors", path: "/masters/company-sectors", icon: "", permission: "companysector.view", ),
          NavItem(key: "masters-supplier-types", label: "Supplier Types", path: "/masters/supplier-types", icon: "", permission: "suppliertype.view", ),
          NavItem(key: "masters-buyer-types", label: "Buyer Types", path: "/masters/buyer-types", icon: "", permission: "buyertype.view", ),
          NavItem(key: "masters-warehouses", label: "Warehouses", path: "/masters/warehouses", icon: "", permission: "warehouse.view", ),
          NavItem(key: "masters-uom", label: "UOM", path: "/masters/uom", icon: "", permission: "uom.view", ),
          NavItem(key: "masters-billing-company", label: "Billing Company", path: "/masters/billing-company", icon: "", permission: "billingcompany.view", ),
          NavItem(key: "masters-company-list", label: "Organization List", path: "/masters/company-list", icon: "", permission: "organizationlist.view", ),
          NavItem(key: "masters-technical-task-types", label: "Technical Task Types", path: "/masters/technical-task-types", icon: "", permission: "option_list.manage", ),
          NavItem(key: "masters-banks", label: "Bank", path: "/masters/banks", icon: "", permission: "bank.view", ),
          NavItem(key: "masters-transport", label: "Transport", path: "/masters/transport", icon: "", permission: "transport.view", ),
          NavItem(key: "masters-payment-terms", label: "Payment Terms", path: "/masters/payment-terms", icon: "", permission: "payment_term.view", ),
          NavItem(key: "masters-lead-sources", label: "Lead Sources", path: "/masters/lead-sources", icon: "", permission: "lead_source.view", ),
          NavItem(key: "masters-adjustment-purpose", label: "Adjustment Purpose", path: "/masters/adjustment-purpose", icon: "", permission: "adjustment_purpose.view", ),
          NavItem(key: "masters-call-types", label: "Call Types", path: "/masters/call-types", icon: "", permission: "call_type.view", ),
        ], ),
    NavItem(key: "organization", label: "ERP Settings", path: "/organization", icon: "settings", permission: "organization.manage", ),
    NavItem(key: "audit", label: "Audit Log", path: "/audit", icon: "clock", permission: "audit.view", ),
    NavItem(key: "trash", label: "Trash", path: "/trash", icon: "trash", permission: "trash.view", ),
  ]),
];

const List<NavSection> yinglimaNav = [
  NavSection(label: "DASHBOARD", items: [
    NavItem(key: "dashboard", label: "Dashboard", path: "/dashboard", icon: "dashboard", ),
  ]),
  NavSection(label: "CONTACT", items: [
    NavItem(key: "suppliers", label: "Suppliers", path: "/suppliers", icon: "factory", permission: "supplier.view", ),
    NavItem(key: "buyers", label: "Buyers", path: "/buyers", icon: "idCard", permission: "buyer.view", ),
  ]),
  NavSection(label: "INVENTORY", items: [
    NavItem(key: "masters-products", label: "Product Master", path: "/masters/products", icon: "box", permission: "product.view", ),
    NavItem(key: "product-prices", label: "Product Prices", path: "/inventory/product-prices", icon: "tag", permission: "product_price.view", ),
    NavItem(key: "product-gallery", label: "Product Gallery", path: "/product-gallery", icon: "image", anyPermissions: ["productgallery.products.view", "productgallery.suppliers.view", "productgallery.quotations.view"], ),
    NavItem(key: "stock-movement", label: "Stock Movement", path: "/inventory/stock-movements", icon: "stockMovement", anyPermissions: ["stock_movement.inward.view", "stock_movement.outward.view", "stock_movement.ledger.view"], ),
  ]),
  NavSection(label: "SALE", items: [
    NavItem(key: "sale-process", label: "Sale Process", path: "/sale/process", icon: "shoppingCart", permission: "sale_process.view", ),
    NavItem(key: "inquiries", label: "Inquiries", path: "/inquiries", icon: "fileText", permission: "inquiry.view", ),
  ]),
  NavSection(label: "PURCHASE", items: [
    NavItem(key: "local-purchases", label: "Local Purchase", path: "/purchase/local", icon: "shoppingBag", permission: "local_purchase.view", ),
  ]),
  NavSection(label: "PLANNING", items: [
    NavItem(key: "planning", label: "Shipment Planning", path: "/planning", icon: "truck", permission: "planning.view", ),
  ]),
  NavSection(label: "FINANCE", items: [
    NavItem(key: "finance-report", label: "Financial Report", path: "/finance/report", icon: "barChart", permission: "finance_report.view", ),
    NavItem(key: "consignment-overview", label: "Consignment Overview", path: "/finance/consignment-overview", icon: "clipboardList", permission: "consignment_overview.view", ),
    NavItem(key: "vat-return", label: "VAT Return", path: "/finance/vat-return", icon: "receipt", permission: "vat_return.view", ),
  ]),
  NavSection(label: "USER MANAGEMENT", items: [
    NavItem(key: "users", label: "Users", path: "/users", icon: "user", permission: "user.view", ),
    NavItem(key: "positions", label: "Positions", path: "/positions", icon: "briefcase", permission: "position.view", ),
    NavItem(key: "rbac", label: "Departments & Permissions", path: "/rbac", icon: "shield", permission: "roles_permissions.view", ),
  ]),
  NavSection(label: "SETTINGS", items: [
    NavItem(key: "masters-group", label: "Masters", path: "", icon: "database", children: [
          NavItem(key: "masters-cities", label: "Cities", path: "/masters/cities", icon: "", permission: "city.view", ),
          NavItem(key: "masters-states", label: "Provinces", path: "/masters/states", icon: "", permission: "state.view", ),
          NavItem(key: "masters-countries", label: "Countries", path: "/masters/countries", icon: "", permission: "country.view", ),
          NavItem(key: "masters-currencies", label: "Currencies", path: "/masters/currencies", icon: "", permission: "currency.view", ),
          NavItem(key: "masters-uom", label: "Units of Measurement", path: "/masters/uom", icon: "", permission: "uom.view", ),
          NavItem(key: "masters-hsn", label: "HSN Codes", path: "/masters/hsn", icon: "", permission: "hsn.view", ),
          NavItem(key: "masters-categories", label: "Categories", path: "/masters/categories", icon: "", permission: "category.view", ),
          NavItem(key: "masters-subcategories", label: "Sub Categories", path: "/masters/subcategories", icon: "", permission: "subcategory.view", ),
          NavItem(key: "masters-brands", label: "Brands", path: "/masters/brands", icon: "", permission: "brand.view", ),
          NavItem(key: "masters-supplier-types", label: "Supplier Types", path: "/masters/supplier-types", icon: "", permission: "suppliertype.view", ),
          NavItem(key: "masters-buyer-types", label: "Buyer Types", path: "/masters/buyer-types", icon: "", permission: "buyertype.view", ),
          NavItem(key: "masters-company-list", label: "Organization List", path: "/masters/company-list", icon: "", permission: "organizationlist.view", ),
          NavItem(key: "masters-payment-modes", label: "Payment Modes", path: "/masters/payment-modes", icon: "", permission: "payment_mode.view", ),
          NavItem(key: "masters-warehouses", label: "Warehouses", path: "/masters/warehouses", icon: "", permission: "warehouse.view", ),
        ], ),
    NavItem(key: "notification-settings", label: "Notification Rules", path: "/notification-settings", icon: "bell", permission: "notification_settings.view", ),
    NavItem(key: "organization", label: "ERP Settings", path: "/organization", icon: "settings", permission: "organization.manage", ),
    NavItem(key: "audit", label: "Audit Log", path: "/audit", icon: "clock", permission: "audit.view", ),
    NavItem(key: "trash", label: "Trash", path: "/trash", icon: "trash", permission: "trash.view", ),
  ]),
];

const List<NavSection> controlPlaneNav = [
  NavSection(label: "DASHBOARD", items: [
    NavItem(key: "dashboard", label: "Dashboard", path: "/dashboard", icon: "dashboard", ),
  ]),
  NavSection(label: "USERS & ACCESS", items: [
    NavItem(key: "users", label: "User & Access", path: "/access/users", icon: "users", permission: "platform.user.read", children: [
          NavItem(key: "users", label: "Global Users", path: "/access/users", icon: "users", permission: "platform.user.read", ),
          NavItem(key: "roles", label: "Roles", path: "/access/roles", icon: "userCheck", permission: "platform.system.manage", superAdminOnly: true, ),
        ], ),
  ]),
  NavSection(label: "MONITORING & AUDIT", items: [
    NavItem(key: "audit", label: "Global Audit Logs", path: "/monitoring/audit", icon: "fileText", permission: "platform.audit.view", ),
  ]),
  NavSection(label: "SETTINGS", items: [
    NavItem(key: "settings-general", label: "System Settings", path: "/settings", icon: "settings", permission: "platform.settings.view", ),
  ]),
];
