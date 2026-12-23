import { describe, it, expect, vi, beforeEach, afterEach } from "vitest";
import { render, screen, waitFor, cleanup } from "@testing-library/react";
import { MemoryRouter } from "react-router-dom";
import { ProductReorderPage, INITIAL_REORDER_ITEMS } from "../ProductReorderPage";
import { NAV_SECTIONS } from "@/lib/nav";
import {
  DEPRECATED_PERMISSION_CODES,
  MODULE_NAMES,
  friendlyPermissionLabel,
  groupPermissionsByModule,
  groupPermissionsIntoNavSections,
} from "@/lib/permissionLabels";
import { InventoryApi } from "@/lib/api";
import { App } from "@/App";

const authState: { perms: string[]; isSuperAdmin: boolean } = {
  perms: ["reorder.view"],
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
        id: "u-ro",
        username: "ro_tester",
        display_name: "RO Tester",
        full_name: "RO Tester",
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
      id: "u-ro",
      username: "ro_tester",
      display_name: "RO Tester",
      full_name: "RO Tester",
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

describe("Re-Order 3-Permission RBAC & report.view Removal", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    vi.spyOn(InventoryApi, "listProductReorder").mockResolvedValue({
      data: { items: INITIAL_REORDER_ITEMS },
    } as any);
  });

  afterEach(() => {
    cleanup();
  });

  it("removes report.view and maps Re-Order nav & 3 labels (View, Export, Manage All) under REPORTS", () => {
    expect(DEPRECATED_PERMISSION_CODES.has("report.view")).toBe(true);
    expect(MODULE_NAMES.reorder).toBe("Re-Order");
    expect(friendlyPermissionLabel("reorder.view")).toBe("View");
    expect(friendlyPermissionLabel("reorder.export")).toBe("Export");
    expect(friendlyPermissionLabel("reorder.manage")).toBe("Manage All");

    const reportsNav = NAV_SECTIONS.find((s) => s.label === "REPORTS");
    const reorderNav = reportsNav?.items.find((i) => i.key === "reports-re-order");
    expect(reorderNav?.anyPermissions).toEqual(["reorder.view", "reorder.manage"]);

    const grouped = groupPermissionsByModule([
      { id: "0", code: "report.view", module: "report", page: "reports", action: "view" } as any,
      { id: "1", code: "reorder.manage", module: "reorder", page: "reports-re-order", action: "manage" } as any,
      { id: "2", code: "reorder.export", module: "reorder", page: "reports-re-order", action: "export" } as any,
      { id: "3", code: "reorder.view", module: "reorder", page: "reports-re-order", action: "view" } as any,
      { id: "4", code: "cargo_overview.view", module: "cargo_overview", page: "reports-cargo-overview", action: "view" } as any,
    ]);
    const sections = groupPermissionsIntoNavSections(grouped);
    const reportsSec = sections.find((s) => s.id === "reports");
    expect(reportsSec?.moduleKeys).toEqual(["reorder", "cargo_overview"]);
    expect(grouped.reorder.map((p) => p.code)).toEqual([
      "reorder.view",
      "reorder.export",
      "reorder.manage",
    ]);
  });

  it("redirects users lacking reorder.view or reorder.manage to /403", async () => {
    authState.perms = ["product.view", "product_stock.view"];
    render(
      <MemoryRouter initialEntries={["/reports/re-order"]}>
        <App />
      </MemoryRouter>
    );
    await waitFor(() => expect(screen.getByText(/Access Restricted|403/i)).toBeTruthy());
  });

  it("gates Export button and Re-Order/MOQ threshold editing cleanly on ProductReorderPage", async () => {
    // 1. reorder.view only -> Export hidden, thresholds read-only
    authState.perms = ["reorder.view"];
    const { rerender } = render(
      <MemoryRouter>
        <ProductReorderPage />
      </MemoryRouter>
    );
    await screen.findByText("Product Re-Order");
    expect(document.querySelector(".reorder-btn-export")).toBeNull();
    expect(screen.queryByTitle(/Click to edit Re-Order Level threshold/i)).toBeNull();

    // 2. reorder.view + reorder.export -> Export visible, thresholds still read-only
    authState.perms = ["reorder.view", "reorder.export"];
    rerender(
      <MemoryRouter>
        <ProductReorderPage />
      </MemoryRouter>
    );
    expect(document.querySelector(".reorder-btn-export")).toBeTruthy();
    expect(screen.queryByTitle(/Click to edit Re-Order Level threshold/i)).toBeNull();

    // 3. reorder.manage -> Export visible AND thresholds editable
    authState.perms = ["reorder.manage"];
    rerender(
      <MemoryRouter>
        <ProductReorderPage />
      </MemoryRouter>
    );
    expect(document.querySelector(".reorder-btn-export")).toBeTruthy();
    expect(screen.getAllByTitle(/Click to edit Re-Order Level threshold/i).length).toBeGreaterThan(0);
  });
});
