import { describe, it, expect, vi, beforeEach, afterEach } from "vitest";
import { render, screen, fireEvent, waitFor, cleanup } from "@testing-library/react";
import { MemoryRouter, Route, Routes } from "react-router-dom";
import { ProductStockPage, INITIAL_STOCK_ITEMS } from "../ProductStockPage";
import { StockTransactionDetailPage } from "../StockTransactionDetailPage";
import { NAV_SECTIONS } from "@/lib/nav";
import {
  MODULE_NAMES,
  friendlyPermissionLabel,
  groupPermissionsByModule,
  groupPermissionsIntoNavSections,
} from "@/lib/permissionLabels";
import { InventoryApi } from "@/lib/api";
import { App } from "@/App";

const authState: { perms: string[]; isSuperAdmin: boolean } = {
  perms: ["stock_transactions.view"],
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
        id: "u-st",
        username: "st_tester",
        display_name: "ST Tester",
        full_name: "ST Tester",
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
      id: "u-st",
      username: "st_tester",
      display_name: "ST Tester",
      full_name: "ST Tester",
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

describe("Stock Transactions 3-Permission RBAC (View, Export, Manage All)", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    vi.spyOn(InventoryApi, "listStockTransactions").mockResolvedValue({
      data: { items: INITIAL_STOCK_ITEMS },
    } as any);
    vi.spyOn(InventoryApi, "listProductStock").mockResolvedValue({
      data: { items: INITIAL_STOCK_ITEMS },
    } as any);
    vi.spyOn(InventoryApi, "getProductStockTransactions").mockResolvedValue({
      data: {
        product: {
          id: "prod-1",
          product_id: "prod-1",
          stock_id: "stock-1",
          sr_no: 1,
          product_name_tally: "Band Sealer ST",
          product_code: "BS-1",
          brand: "Inhyma",
          category: "Machines",
          sub_category: "Band Sealer",
          uom: "NOS",
          available_qty: 5,
          filtered_available_qty: 5,
          physical_qty: 5,
          warehouses: {
            mumbai: 5,
            mumbai_transit: 0,
            mumbai_ordered: 0,
            ahmedabad: 0,
            ahmedabad_transit: 0,
            ahmedabad_ordered: 0,
            indore: 0,
            indore_transit: 0,
            indore_ordered: 0,
          },
        },
        entries: [],
        available_tx_types: [],
      },
    } as any);
  });

  afterEach(() => {
    cleanup();
  });

  it("places Stock Transactions right between Re-Order and Cargo Overview under REPORTS with View, Export, Manage All", () => {
    expect(MODULE_NAMES.stock_transactions).toBe("Stock Transactions");
    expect(friendlyPermissionLabel("stock_transactions.view")).toBe("View");
    expect(friendlyPermissionLabel("stock_transactions.export")).toBe("Export");
    expect(friendlyPermissionLabel("stock_transactions.manage")).toBe("Manage All");

    const reportsNav = NAV_SECTIONS.find((s) => s.label === "REPORTS");
    const stNav = reportsNav?.items.find((i) => i.key === "reports-stock-transactions");
    expect(stNav?.anyPermissions).toEqual(["stock_transactions.view", "stock_transactions.manage"]);

    const grouped = groupPermissionsByModule([
      { id: "1", code: "reorder.view", module: "reorder", page: "reports-re-order", action: "view" } as any,
      { id: "2", code: "stock_transactions.manage", module: "stock_transactions", page: "reports-stock-transactions", action: "manage" } as any,
      { id: "3", code: "stock_transactions.export", module: "stock_transactions", page: "reports-stock-transactions", action: "export" } as any,
      { id: "4", code: "stock_transactions.view", module: "stock_transactions", page: "reports-stock-transactions", action: "view" } as any,
      { id: "5", code: "cargo_overview.view", module: "cargo_overview", page: "reports-cargo-overview", action: "view" } as any,
    ]);
    const sections = groupPermissionsIntoNavSections(grouped);
    const reportsSec = sections.find((s) => s.id === "reports");
    expect(reportsSec?.moduleKeys).toEqual(["reorder", "stock_transactions", "cargo_overview"]);
    expect(grouped.stock_transactions.map((p) => p.code)).toEqual([
      "stock_transactions.view",
      "stock_transactions.export",
      "stock_transactions.manage",
    ]);
  });

  it("redirects product_stock.view-only user to /403 for Stock Transactions list and detail routes", async () => {
    authState.perms = ["product_stock.view", "product_stock.manage", "product.view"];
    const { unmount } = render(
      <MemoryRouter initialEntries={["/reports/stock-transactions"]}>
        <App />
      </MemoryRouter>
    );
    await waitFor(() => expect(screen.getByText(/Access Restricted|403/i)).toBeTruthy());
    unmount();

    render(
      <MemoryRouter initialEntries={["/stock-transaction/list/prod-1"]}>
        <App />
      </MemoryRouter>
    );
    await waitFor(() => expect(screen.getByText(/Access Restricted|403/i)).toBeTruthy());
  });

  it("gates Export on Product Stock Transactions list & Detail Action menu cleanly", async () => {
    authState.perms = ["stock_transactions.view"];
    const { rerender } = render(
      <MemoryRouter initialEntries={["/reports/stock-transactions"]}>
        <ProductStockPage />
      </MemoryRouter>
    );
    await screen.findByText("Product Stock Transactions");
    expect(screen.queryByTitle("Export to Excel")).toBeNull();

    authState.perms = ["stock_transactions.view", "stock_transactions.export"];
    rerender(
      <MemoryRouter initialEntries={["/reports/stock-transactions"]}>
        <ProductStockPage />
      </MemoryRouter>
    );
    expect(screen.getByTitle("Export to Excel")).toBeTruthy();

    authState.perms = ["stock_transactions.manage"];
    rerender(
      <MemoryRouter initialEntries={["/reports/stock-transactions"]}>
        <ProductStockPage />
      </MemoryRouter>
    );
    expect(screen.getByTitle("Export to Excel")).toBeTruthy();

    cleanup();
    authState.perms = ["stock_transactions.view"];
    const detail = render(
      <MemoryRouter initialEntries={["/stock-transaction/list/prod-1"]}>
        <Routes>
          <Route path="/stock-transaction/list/:id" element={<StockTransactionDetailPage />} />
        </Routes>
      </MemoryRouter>
    );
    await screen.findByText("Band Sealer ST Stock");
    fireEvent.click(screen.getByRole("button", { name: /Action/i }));
    expect(screen.queryByText("Export to Excel (.xlsx)")).toBeNull();
    expect(screen.queryByText("Export to CSV (.csv)")).toBeNull();

    authState.perms = ["stock_transactions.manage"];
    detail.rerender(
      <MemoryRouter initialEntries={["/stock-transaction/list/prod-1"]}>
        <Routes>
          <Route path="/stock-transaction/list/:id" element={<StockTransactionDetailPage />} />
        </Routes>
      </MemoryRouter>
    );
    expect(screen.getByText("Export to Excel (.xlsx)")).toBeTruthy();
    expect(screen.getByText("Export to CSV (.csv)")).toBeTruthy();
  });
});
