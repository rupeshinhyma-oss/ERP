import { describe, it, expect, vi, beforeEach, afterEach } from "vitest";
import { render, screen, fireEvent, waitFor, cleanup } from "@testing-library/react";
import { MemoryRouter } from "react-router-dom";
import { DeletedOrdersPage, INITIAL_DELETED_ORDERS } from "../DeletedOrdersPage";
import { GeneralReportsPage } from "../GeneralReportsPage";
import {
  FinancialPlanningReportPage,
  type FinancialPlanningRecord,
} from "../FinancialPlanningReportPage";
import { CargoOverviewPage } from "../CargoOverviewPage";
import type { CargoOverviewListResponse } from "@/types/cargoOverview";
import { NAV_SECTIONS } from "@/lib/nav";
import {
  MODULE_NAMES,
  filterNavPermissionSections,
  friendlyPermissionLabel,
  groupPermissionsByModule,
} from "@/lib/permissionLabels";
import { DeletedOrdersApi } from "@/lib/api";
import * as technicalTasksApi from "@/lib/technicalTasksApi";

const authState: { perms: string[]; isSuperAdmin: boolean } = {
  perms: [],
  isSuperAdmin: false,
};

vi.mock("@/components/AppShell", () => ({
  AppShell: ({ children }: { children: React.ReactNode }) => (
    <div data-testid="app-shell">{children}</div>
  ),
}));

vi.mock("@/lib/hooks", async (importOriginal) => {
  const actual = await importOriginal<typeof import("@/lib/hooks")>();
  return {
    ...actual,
    useAuth: () => ({
      isSuperAdmin: authState.isSuperAdmin,
      hasPermission: (p?: string | null) =>
        Boolean(p && (authState.isSuperAdmin || authState.perms.includes(p))),
      hasAnyPermission: (...ps: string[]) =>
        authState.isSuperAdmin || ps.some((p) => authState.perms.includes(p)),
      profile: {
        id: "u-rep",
        username: "reports_tester",
        display_name: "Reports Tester",
        full_name: "Reports Tester",
        permissions: authState.isSuperAdmin ? ["*"] : authState.perms,
        is_super_admin: authState.isSuperAdmin,
      },
    }),
  };
});

vi.mock("@/lib/auth", async (importOriginal) => {
  const actual = await importOriginal<typeof import("@/lib/auth")>();
  const mockAuth = {
    ...actual.Auth,
    isAuthenticated: () => true,
    isLoggedIn: () => true,
    hasPermission: (p?: string | null) =>
      Boolean(p && (authState.isSuperAdmin || authState.perms.includes(p))),
    hasAnyPermission: (...ps: string[]) =>
      authState.isSuperAdmin || ps.some((p) => authState.perms.includes(p)),
    isSuperAdmin: () => authState.isSuperAdmin,
    getProfile: () => ({
      id: "u-rep",
      username: "reports_tester",
      display_name: "Reports Tester",
      full_name: "Reports Tester",
      permissions: authState.isSuperAdmin ? ["*"] : authState.perms,
      is_super_admin: authState.isSuperAdmin,
    }),
    syncProfile: vi.fn().mockResolvedValue(null),
    subscribe: () => () => {},
  };
  return {
    ...actual,
    Auth: mockAuth,
    auth: mockAuth,
  };
});

const SAMPLE_FP_RECORDS: FinancialPlanningRecord[] = [
  {
    id: "fp-1",
    party_name: "ACME SUPPLIER",
    party_type: "Supplier",
    source_module: "local_purchase",
    source_label: "Local Purchase",
    source_stage: "Confirmed",
    invoice_no: "LP-001",
    payment_terms: "30 Days",
    currency: "INR",
    total_amount: 10000,
    paid_amount: 2000,
    balance_amount: 8000,
    due_date: "30-11-2026",
    status: "Pending",
    allow_invoice_upload: true,
    payments_history: [],
  },
  {
    id: "fp-2",
    party_name: "BETA IMPORTS",
    party_type: "Customer",
    source_module: "sale_order",
    source_label: "Sale Order",
    source_stage: "Cleared",
    invoice_no: "SO-009",
    payment_terms: "Advance",
    currency: "INR",
    total_amount: 5000,
    paid_amount: 5000,
    balance_amount: 0,
    due_date: "01-12-2026",
    status: "Cleared",
    allow_invoice_upload: true,
    payments_history: [],
  },
];

describe("REPORTS Granular RBAC (Stock Transactions, Deleted Orders, General Reports, Financial Planning Report)", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    authState.perms = [];
    authState.isSuperAdmin = false;
    vi.spyOn(DeletedOrdersApi, "listDeletedOrders").mockResolvedValue({
      data: { items: INITIAL_DELETED_ORDERS },
    } as any);
    vi.spyOn(technicalTasksApi, "fetchCallLogReport").mockResolvedValue({
      data: [],
      meta: { total: 0, page: 1, page_size: 50, total_pages: 1 } as any,
    });
    vi.spyOn(technicalTasksApi, "fetchMonthlySummary").mockResolvedValue({
      months: [],
      open_now: 0,
      closed_now: 0,
    });
  });

  afterEach(() => {
    cleanup();
  });

  it("places Stock Transactions, Deleted Orders, General Reports, and Financial Planning Report strictly between Re-Order and Cargo Overview", () => {
    const mockCatalog = [
      { id: "r1", code: "reorder.view", module: "reorder", page: "reports-re-order", action: "view" },
      { id: "s1", code: "stock_transactions.view", module: "stock_transactions", page: "reports-stock-transactions", action: "view" },
      { id: "d1", code: "deleted_orders.view", module: "deleted_orders", page: "reports-deleted-orders", action: "view" },
      { id: "d2", code: "deleted_orders.download", module: "deleted_orders", page: "reports-deleted-orders", action: "download" },
      { id: "d3", code: "deleted_orders.restore", module: "deleted_orders", page: "reports-deleted-orders", action: "restore" },
      { id: "d4", code: "deleted_orders.manage", module: "deleted_orders", page: "reports-deleted-orders", action: "manage" },
      { id: "g1", code: "general_reports.view", module: "general_reports", page: "reports-general", action: "view" },
      { id: "g2", code: "general_reports.call_logs.view", module: "general_reports", page: "reports-general", action: "view" },
      { id: "g3", code: "general_reports.monthly_summary.view", module: "general_reports", page: "reports-general", action: "view" },
      { id: "g4", code: "general_reports.manage", module: "general_reports", page: "reports-general", action: "manage" },
      { id: "f1", code: "financial_planning.view", module: "financial_planning", page: "reports-financial-planning", action: "view" },
      { id: "f1c", code: "financial_planning.cleared.view", module: "financial_planning", page: "reports-financial-planning", action: "view" },
      { id: "f2", code: "financial_planning.export", module: "financial_planning", page: "reports-financial-planning", action: "export" },
      { id: "f3", code: "financial_planning.update_terms", module: "financial_planning", page: "reports-financial-planning", action: "update" },
      { id: "f4", code: "financial_planning.record_payment", module: "financial_planning", page: "reports-financial-planning", action: "create" },
      { id: "f5", code: "financial_planning.attach_invoice", module: "financial_planning", page: "reports-financial-planning", action: "create" },
      { id: "f6", code: "financial_planning.manage", module: "financial_planning", page: "reports-financial-planning", action: "manage" },
      { id: "c1", code: "cargo_overview.view", module: "cargo_overview", page: "reports-cargo-overview", action: "view" },
      { id: "c2", code: "cargo_overview.export", module: "cargo_overview", page: "reports-cargo-overview", action: "export" },
      { id: "c3", code: "cargo_overview.finance.view", module: "cargo_overview", page: "reports-cargo-overview", action: "view" },
      { id: "c4", code: "cargo_overview.gallery.view", module: "cargo_overview", page: "reports-cargo-overview", action: "view" },
      { id: "c5", code: "cargo_overview.gallery.upload", module: "cargo_overview", page: "reports-cargo-overview", action: "create" },
      { id: "c6", code: "cargo_overview.gallery.delete", module: "cargo_overview", page: "reports-cargo-overview", action: "delete" },
      { id: "c7", code: "cargo_overview.cargo_status.view", module: "cargo_overview", page: "reports-cargo-overview", action: "view" },
      { id: "c8", code: "cargo_overview.cargo_status.edit", module: "cargo_overview", page: "reports-cargo-overview", action: "update" },
      { id: "c9", code: "cargo_overview.product_summary.view", module: "cargo_overview", page: "reports-cargo-overview", action: "view" },
    ] as any;

    const groups = groupPermissionsByModule(mockCatalog);
    const sections = filterNavPermissionSections(groups, "");
    const reportsSection = sections.find((s) => s.id === "reports");

    expect(reportsSection?.modules.map((m) => m.modKey)).toEqual([
      "reorder",
      "stock_transactions",
      "deleted_orders",
      "general_reports",
      "financial_planning",
      "cargo_overview",
    ]);
    expect(reportsSection?.modules.map((m) => MODULE_NAMES[m.modKey])).toEqual([
      "Re-Order",
      "Stock Transactions",
      "Deleted Orders",
      "General Reports",
      "Financial Planning Report",
      "Cargo Overview",
    ]);

    expect(friendlyPermissionLabel("deleted_orders.restore")).toBe("Restore Order");
    expect(friendlyPermissionLabel("general_reports.call_logs.view")).toBe("Tab: Technical Call Log Report");
    expect(friendlyPermissionLabel("financial_planning.cleared.view")).toBe("Tab: Cleared");
    expect(friendlyPermissionLabel("financial_planning.record_payment")).toBe("Action: Record Payment");
    expect(friendlyPermissionLabel("cargo_overview.export")).toBe("Export");

    const reportsNav = NAV_SECTIONS.find((s) => s.label === "REPORTS");
    expect(reportsNav?.items.map((i) => i.key)).toEqual([
      "reports-re-order",
      "reports-stock-transactions",
      "reports-deleted-orders",
      "reports-general",
      "reports-financial-planning",
      "reports-cargo-overview",
    ]);
    expect(reportsNav?.items.find((i) => i.key === "reports-deleted-orders")?.anyPermissions).toContain("deleted_orders.view");
    expect(reportsNav?.items.find((i) => i.key === "reports-general")?.anyPermissions).toContain("general_reports.view");
    expect(reportsNav?.items.find((i) => i.key === "reports-financial-planning")?.anyPermissions).toContain("financial_planning.view");
    expect(reportsNav?.items.find((i) => i.key === "reports-cargo-overview")?.anyPermissions).toContain("cargo_overview.export");
  });

  it("enforces Deleted Orders PDF and Restore permissions in Timeline drawer and table", async () => {
    authState.perms = ["deleted_orders.view"];
    render(
      <MemoryRouter>
        <DeletedOrdersPage />
      </MemoryRouter>
    );

    await waitFor(() => expect(screen.getByText("SO-MP/26-27/0618")).toBeTruthy());
    // Order No renders as plain span without PDF link
    expect(screen.getByText("SO-MP/26-27/0618").tagName.toLowerCase()).toBe("span");

    fireEvent.click(screen.getAllByRole("button", { name: "Timeline" })[0]);
    expect(screen.queryByRole("button", { name: /View Sales Order PDF/i })).toBeNull();
    expect(screen.queryByRole("button", { name: /Restore Order/i })).toBeNull();
    cleanup();

    authState.perms = ["deleted_orders.view", "deleted_orders.download", "deleted_orders.restore"];
    render(
      <MemoryRouter>
        <DeletedOrdersPage />
      </MemoryRouter>
    );
    await waitFor(() => expect(screen.getByText("SO-MP/26-27/0618")).toBeTruthy());
    expect(screen.getByText("SO-MP/26-27/0618").tagName.toLowerCase()).toBe("a");
    fireEvent.click(screen.getAllByRole("button", { name: "Timeline" })[0]);
    expect(screen.getByRole("button", { name: /View Sales Order PDF/i })).toBeTruthy();
    expect(screen.getByRole("button", { name: /Restore Order/i })).toBeTruthy();
  });

  it("enforces General Reports tab permissions independently (general_reports.view alone shows 0 tabs)", async () => {
    const callLogSpy = vi.spyOn(technicalTasksApi, "fetchCallLogReport");
    const summarySpy = vi.spyOn(technicalTasksApi, "fetchMonthlySummary");

    // Only general_reports.view checked, neither tab permission checked -> 0 tabs and 0 API calls
    authState.perms = ["general_reports.view"];
    render(
      <MemoryRouter initialEntries={["/reports/general"]}>
        <GeneralReportsPage />
      </MemoryRouter>
    );
    expect(screen.queryByTestId("tab-call-logs")).toBeNull();
    expect(screen.queryByTestId("tab-monthly-summary")).toBeNull();
    expect(screen.getByTestId("general-reports-no-tabs")).toBeTruthy();
    expect(callLogSpy).not.toHaveBeenCalled();
    expect(summarySpy).not.toHaveBeenCalled();
    cleanup();

    authState.perms = ["general_reports.view", "general_reports.monthly_summary.view"];
    render(
      <MemoryRouter initialEntries={["/reports/general"]}>
        <GeneralReportsPage />
      </MemoryRouter>
    );

    expect(screen.queryByTestId("tab-call-logs")).toBeNull();
    expect(screen.getByTestId("tab-monthly-summary")).toBeTruthy();
    await waitFor(() => expect(screen.getByTestId("section-monthly-summary")).toBeTruthy());
    cleanup();

    authState.perms = ["general_reports.call_logs.view"];
    render(
      <MemoryRouter initialEntries={["/reports/general"]}>
        <GeneralReportsPage />
      </MemoryRouter>
    );
    expect(screen.getByTestId("tab-call-logs")).toBeTruthy();
    expect(screen.queryByTestId("tab-monthly-summary")).toBeNull();
    cleanup();

    authState.perms = ["general_reports.manage"];
    render(
      <MemoryRouter initialEntries={["/reports/general"]}>
        <GeneralReportsPage />
      </MemoryRouter>
    );
    expect(screen.getByTestId("tab-call-logs")).toBeTruthy();
    expect(screen.getByTestId("tab-monthly-summary")).toBeTruthy();
  });

  it("enforces Financial Planning Report stage tabs, Export, Update Terms, Record Payment, and Attach Invoice buttons", async () => {
    authState.perms = ["financial_planning.view"];
    render(
      <MemoryRouter>
        <FinancialPlanningReportPage initialRecords={SAMPLE_FP_RECORDS} />
      </MemoryRouter>
    );

    expect(screen.getByTestId("fp-tab-pending")).toBeTruthy();
    expect(screen.getByText(/ACME SUPPLIER/)).toBeTruthy();
    expect(screen.queryByTestId("fp-tab-cleared")).toBeNull();
    expect(screen.queryByTestId("fp-btn-export")).toBeNull();
    expect(screen.queryByTestId("fp-add-invoice-fp-1")).toBeNull();
    expect(screen.queryByTestId("fp-edit-terms-fp-1")).toBeNull();
    fireEvent.click(screen.getByTestId("fp-action-btn-fp-1"));
    expect(screen.getByRole("menuitem", { name: /View Details/i })).toBeTruthy();
    expect(screen.queryByRole("menuitem", { name: /Update Payment Terms/i })).toBeNull();
    expect(screen.queryByRole("menuitem", { name: /Record Payment/i })).toBeNull();
    expect(screen.queryByRole("menuitem", { name: /Attach Invoice/i })).toBeNull();
    cleanup();

    authState.perms = ["financial_planning.cleared.view"];
    render(
      <MemoryRouter>
        <FinancialPlanningReportPage initialRecords={SAMPLE_FP_RECORDS} />
      </MemoryRouter>
    );
    expect(screen.queryByTestId("fp-tab-pending")).toBeNull();
    expect(screen.getByTestId("fp-tab-cleared")).toBeTruthy();
    expect(screen.getByText(/BETA IMPORTS/)).toBeTruthy();
    cleanup();

    authState.perms = [
      "financial_planning.view",
      "financial_planning.export",
      "financial_planning.record_payment",
    ];
    render(
      <MemoryRouter>
        <FinancialPlanningReportPage initialRecords={SAMPLE_FP_RECORDS} />
      </MemoryRouter>
    );
    expect(screen.getByTestId("fp-tab-pending")).toBeTruthy();
    expect(screen.queryByTestId("fp-tab-cleared")).toBeNull();
    expect(screen.getByTestId("fp-btn-export")).toBeTruthy();
    expect(screen.queryByTestId("fp-edit-terms-fp-1")).toBeNull();
    expect(screen.queryByTestId("fp-add-invoice-fp-1")).toBeNull();
    fireEvent.click(screen.getByTestId("fp-action-btn-fp-1"));
    expect(screen.getByRole("menuitem", { name: /Record Payment/i })).toBeTruthy();
    expect(screen.queryByRole("menuitem", { name: /Update Payment Terms/i })).toBeNull();
    expect(screen.queryByRole("menuitem", { name: /Attach Invoice/i })).toBeNull();
  });

  it("enforces all 9 Cargo Overview permissions across Export, List columns, Gallery upload/delete, Cargo Status view/edit, Finance, and Product Summary", () => {
    const sampleCargoData: CargoOverviewListResponse = {
      total_consignments: 1,
      pending_consignments: 1,
      cleared_consignments: 0,
      warehouses: ["Mumbai Main"],
      items: [
        {
          consignment_key: "CARGO-RBAC-1",
          display_title: "CARGO-RBAC-1",
          invoice_or_order_summary: "CARGO-RBAC-1",
          batch_no: "B-1",
          supplier_summary: "OVERSEAS SUPPLIER",
          warehouse: "Mumbai Main",
          ordered_date: "2026-10-10",
          cargo_remarks: "Private cargo remark",
          overall_stage: "pending",
          docs_uploaded_count: 1,
          docs_total_count: 22,
          checklist_yes_count: 1,
          checklist_total_count: 12,
          finance_rows: [
            {
              id: "cf-1",
              role: "Supplier",
              party_name: "OVERSEAS SUPPLIER",
              doc_no: "CARGO-RBAC-1",
              currency: "USD",
              total_amount: 5000,
              paid_amount: 0,
              balance_amount: 5000,
              stage: "pending",
            },
          ],
          documents: [
            {
              slot_key: "proforma_invoice",
              label: "Proforma Invoices File",
              file_url: "/files/pi.pdf",
              filename: "pi.pdf",
              is_auto_linked: false,
            },
          ],
          checklist: [
            { key: "draft_bl_received", label: "Draft Approved BL Received", value: false },
          ],
          products: [
            {
              sr_no: 1,
              product_name: "Shrink Wrapper",
              quantity: 2,
              uom: "PCS",
              batch_no: "B-1",
            },
          ],
        },
      ],
    };

    // 1. cargo_overview.view only: Export hidden, remark hidden, all 4 detail sections hidden
    authState.perms = ["cargo_overview.view"];
    render(
      <MemoryRouter initialEntries={["/reports/cargo-overview"]}>
        <CargoOverviewPage initialData={sampleCargoData} />
      </MemoryRouter>
    );
    expect(screen.queryByTestId("cargo-btn-export")).toBeNull();
    expect(screen.queryByLabelText(/Cargo Remark for CARGO-RBAC-1/i)).toBeNull();
    expect(screen.queryByText(/Private cargo remark/)).toBeNull();
    fireEvent.click(screen.getByTestId("cargo-action-btn-CARGO-RBAC-1"));
    expect(screen.queryByRole("menuitem", { name: /Consignment Gallery/i })).toBeNull();
    expect(screen.queryByRole("menuitem", { name: /Shipment Checklist Details/i })).toBeNull();
    fireEvent.click(screen.getByRole("menuitem", { name: /Open Cargo Overview/i }));
    expect(screen.queryByTestId("cargo-section-finance")).toBeNull();
    expect(screen.queryByTestId("cargo-section-gallery")).toBeNull();
    expect(screen.queryByTestId("cargo-section-status")).toBeNull();
    expect(screen.queryByTestId("cargo-section-products")).toBeNull();
    expect(screen.getByText(/None of the 4 Cargo Overview detail sections/i)).toBeTruthy();
    cleanup();

    // 2. View + Export + Finance + Product Summary only
    authState.perms = [
      "cargo_overview.view",
      "cargo_overview.export",
      "cargo_overview.finance.view",
      "cargo_overview.product_summary.view",
    ];
    render(
      <MemoryRouter initialEntries={["/reports/cargo-overview?key=CARGO-RBAC-1"]}>
        <CargoOverviewPage initialData={sampleCargoData} />
      </MemoryRouter>
    );
    expect(screen.getByTestId("cargo-section-finance")).toBeTruthy();
    expect(screen.getByTestId("cargo-section-products")).toBeTruthy();
    expect(screen.queryByTestId("cargo-section-gallery")).toBeNull();
    expect(screen.queryByTestId("cargo-section-status")).toBeNull();
    cleanup();

    // 3. Export button on list + Gallery upload vs delete gating
    authState.perms = ["cargo_overview.view", "cargo_overview.export", "cargo_overview.gallery.view"];
    render(
      <MemoryRouter initialEntries={["/reports/cargo-overview"]}>
        <CargoOverviewPage initialData={sampleCargoData} />
      </MemoryRouter>
    );
    expect(screen.getByTestId("cargo-btn-export")).toBeTruthy();
    fireEvent.click(screen.getByTestId("cargo-action-btn-CARGO-RBAC-1"));
    expect(screen.getByRole("menuitem", { name: /Consignment Gallery/i })).toBeTruthy();
    fireEvent.click(screen.getByRole("menuitem", { name: /Open Cargo Overview/i }));
    expect(screen.getByTestId("cargo-section-gallery")).toBeTruthy();
    expect(screen.queryByText(/Choose File/i)).toBeNull();
    expect(screen.queryByTitle("Delete uploaded file")).toBeNull();
    cleanup();

    authState.perms = [
      "cargo_overview.gallery.upload",
      "cargo_overview.gallery.delete",
      "cargo_overview.cargo_status.edit",
    ];
    render(
      <MemoryRouter initialEntries={["/reports/cargo-overview?key=CARGO-RBAC-1"]}>
        <CargoOverviewPage initialData={sampleCargoData} />
      </MemoryRouter>
    );
    expect(screen.getByText(/Choose File/i)).toBeTruthy();
    expect(screen.getByTitle("Delete uploaded file")).toBeTruthy();
    expect((screen.getByTestId("cargo-check-draft_bl_received") as HTMLButtonElement).disabled).toBe(false);
  });
});
