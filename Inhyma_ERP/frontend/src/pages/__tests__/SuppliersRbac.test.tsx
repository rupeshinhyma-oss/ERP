import { describe, it, expect, vi, beforeEach, afterEach } from "vitest";
import { render, screen, fireEvent, waitFor, within, cleanup } from "@testing-library/react";
import { MemoryRouter } from "react-router-dom";
import { SuppliersPage } from "../Suppliers";
import { NAV_SECTIONS } from "@/lib/nav";
import { MODULE_NAMES, friendlyPermissionLabel } from "@/lib/permissionLabels";
import { App } from "@/App";

const authState: { perms: string[]; isSuperAdmin: boolean } = {
  perms: ["supplier.view"],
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
        id: "u-sup",
        username: "sup_tester",
        display_name: "Sup Tester",
        full_name: "Sup Tester",
        permissions: authState.isSuperAdmin ? ["*"] : authState.perms,
        is_super_admin: authState.isSuperAdmin,
      },
    }),
    useSrNoJump: () => ({ request: vi.fn(), clear: vi.fn(), applyTo: vi.fn() }),
    usePendingGuard: () => ({ isPending: () => false, guard: (fn: any) => fn }),
    useModalHistorySync: vi.fn(),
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
      id: "u-sup",
      username: "sup_tester",
      display_name: "Sup Tester",
      full_name: "Sup Tester",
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

vi.mock("@/lib/api", async (importOriginal) => {
  const actual = await importOriginal<typeof import("@/lib/api")>();
  const SUPPLIERS = [
    {
      id: "sup-1",
      company_name: "Ningbo Packaging Machinery Co.",
      supplier_type: "manufacturer",
      supplier_grade: "A",
      current_status: "existing",
      potential: "yes",
      city_name: "Ningbo",
      state_name: "Zhejiang",
      is_active: true,
      category_ids: [],
      sub_category_ids: [],
      product_ids: [],
      tax_id_number: "TAX-NB-1",
    },
  ];
  return {
    ...actual,
    apiGet: vi.fn().mockImplementation(async (url: string) => {
      if (url.startsWith("/suppliers?")) {
        return {
          data: SUPPLIERS,
          meta: {
            pagination: {
              current_page: 1,
              page_size: 10,
              total_records: 1,
              total_pages: 1,
              has_next: false,
              has_previous: false,
            },
          },
        };
      }
      if (url === "/suppliers/sup-1") {
        return { data: SUPPLIERS[0] };
      }
      return { data: [] };
    }),
    apiPost: vi.fn().mockResolvedValue({ data: {} }),
    apiPatch: vi.fn().mockResolvedValue({ data: {} }),
    apiDelete: vi.fn().mockResolvedValue({ data: { deleted: true } }),
    downloadExport: vi.fn().mockResolvedValue(undefined),
  };
});

describe("Suppliers RBAC parity (View, Manage All, Grade, Potential, Action Edit, Add New, Import+Sample, Export, Bulk Action)", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    Element.prototype.scrollIntoView = vi.fn();
  });

  afterEach(() => {
    cleanup();
  });

  it("maps supplier nav and all 10 friendly labels cleanly", () => {
    const purchaseSection = NAV_SECTIONS.find((s) => s.label === "PURCHASE");
    const supNav = purchaseSection?.items.find((i) => i.key === "purchase-suppliers");
    expect(supNav?.anyPermissions).toEqual(["supplier.view", "supplier.manage"]);

    expect(MODULE_NAMES.supplier).toBe("Suppliers");
    expect(friendlyPermissionLabel("supplier.view")).toBe("View");
    expect(friendlyPermissionLabel("supplier.create")).toBe("+ Add New (Create)");
    expect(friendlyPermissionLabel("supplier.import")).toBe("Import (Sample + Import)");
    expect(friendlyPermissionLabel("supplier.export")).toBe("Export");
    expect(friendlyPermissionLabel("supplier.bulk_action")).toBe("Bulk Actions");
    expect(friendlyPermissionLabel("supplier.grade_edit")).toBe("Edit Grade");
    expect(friendlyPermissionLabel("supplier.potential_edit")).toBe("Edit Potential");
    expect(friendlyPermissionLabel("supplier.update")).toBe("Action: Edit");
    expect(friendlyPermissionLabel("supplier.delete")).toBe("Delete (Bulk)");
    expect(friendlyPermissionLabel("supplier.manage")).toBe("Manage All");
  });

  it("redirects company.view-only user to /403 when navigating to /purchase/suppliers", async () => {
    authState.perms = ["company.view"];
    render(
      <MemoryRouter initialEntries={["/purchase/suppliers"]}>
        <App />
      </MemoryRouter>
    );
    await waitFor(() => expect(screen.getByText(/Access Restricted|403/i)).toBeTruthy());
  });

  it("redirects supplier.view-only user to /403 for add/edit routes", async () => {
    authState.perms = ["supplier.view"];
    const { unmount } = render(
      <MemoryRouter initialEntries={["/purchase/suppliers/add"]}>
        <App />
      </MemoryRouter>
    );
    await waitFor(() => expect(screen.getByText(/Access Restricted|403/i)).toBeTruthy());
    unmount();

    render(
      <MemoryRouter initialEntries={["/purchase/suppliers/addedit/sup-1"]}>
        <App />
      </MemoryRouter>
    );
    await waitFor(() => expect(screen.getByText(/Access Restricted|403/i)).toBeTruthy());
  });

  it("enforces all supplier permissions independently on SuppliersPage", async () => {
    // 1. View-only: no + ADD NEW, no Imp/Exp, no Bulk Actions, no checkboxes/Action column, Grade & Potential are read-only text
    authState.perms = ["supplier.view"];
    const { rerender } = render(
      <MemoryRouter>
        <SuppliersPage />
      </MemoryRouter>
    );
    await screen.findByText("Ningbo Packaging Machinery Co.");

    expect(screen.queryByRole("button", { name: /\+ ADD NEW/i })).toBeNull();
    expect(screen.queryByRole("button", { name: /imp \/ exp|import|export/i })).toBeNull();
    expect(screen.queryByRole("button", { name: /bulk actions/i })).toBeNull();
    expect(screen.queryByTitle("Edit Supplier")).toBeNull();
    expect(screen.queryByRole("columnheader", { name: "Action" })).toBeNull();
    // Only the page-size <select> exists (no inline Grade or Potential selects)
    expect(screen.getAllByRole("combobox")).toHaveLength(1);

    // 2. Import only vs Export only
    authState.perms = ["supplier.view", "supplier.import"];
    rerender(<MemoryRouter><SuppliersPage /></MemoryRouter>);
    const importBtn = screen.getByRole("button", { name: /^Import$/i });
    fireEvent.click(importBtn);
    const impMenu = screen.getByRole("menu");
    expect(within(impMenu).getByText("SAMPLE FILE")).toBeTruthy();
    expect(within(impMenu).getByText("IMPORT")).toBeTruthy();
    expect(within(impMenu).queryByText("EXPORT")).toBeNull();
    fireEvent.click(importBtn);

    authState.perms = ["supplier.view", "supplier.export"];
    rerender(<MemoryRouter><SuppliersPage /></MemoryRouter>);
    const exportBtn = screen.getByRole("button", { name: /^Export$/i });
    fireEvent.click(exportBtn);
    const expMenu = screen.getByRole("menu");
    expect(within(expMenu).getByText("EXPORT")).toBeTruthy();
    expect(within(expMenu).queryByText("IMPORT")).toBeNull();
    fireEvent.click(exportBtn);

    // 3. Edit Grade only vs Edit Potential only
    authState.perms = ["supplier.view", "supplier.grade_edit"];
    rerender(<MemoryRouter><SuppliersPage /></MemoryRouter>);
    expect(screen.getAllByRole("combobox")).toHaveLength(2); // page size + Grade

    authState.perms = ["supplier.view", "supplier.potential_edit"];
    rerender(<MemoryRouter><SuppliersPage /></MemoryRouter>);
    expect(screen.getAllByRole("combobox")).toHaveLength(2); // page size + Potential

    // 4. Create + Action Edit (without Grade/Potential/Bulk)
    authState.perms = ["supplier.view", "supplier.create", "supplier.update"];
    rerender(<MemoryRouter><SuppliersPage /></MemoryRouter>);
    expect(screen.getByRole("button", { name: /\+ ADD NEW/i })).toBeTruthy();
    expect(screen.getByTitle("Edit Supplier")).toBeTruthy();
    expect(screen.queryByRole("button", { name: /bulk actions/i })).toBeNull();

    // 5. Bulk Action without Delete vs with Delete
    authState.perms = ["supplier.view", "supplier.bulk_action"];
    rerender(<MemoryRouter><SuppliersPage /></MemoryRouter>);
    const bulkBtn = screen.getByRole("button", { name: /Bulk Actions/i });
    const rowCheckbox = document.querySelector("input.row-select") as HTMLInputElement;
    expect(rowCheckbox).toBeTruthy();
    fireEvent.click(rowCheckbox);
    fireEvent.click(bulkBtn);
    expect(screen.getByText(/Bulk Inactive/i)).toBeTruthy();
    expect(screen.queryByText(/Bulk Delete/i)).toBeNull();
    fireEvent.click(screen.getByRole("button", { name: /Bulk Actions/i }));

    authState.perms = ["supplier.view", "supplier.bulk_action", "supplier.delete"];
    rerender(<MemoryRouter><SuppliersPage /></MemoryRouter>);
    fireEvent.click(screen.getByRole("button", { name: /Bulk Actions/i }));
    expect(screen.getByText(/Bulk Inactive/i)).toBeTruthy();
    expect(screen.getByText(/Bulk Delete/i)).toBeTruthy();
    fireEvent.click(screen.getByRole("button", { name: /Bulk Actions/i }));

    // 6. supplier.manage unlocks everything
    authState.perms = ["supplier.manage"];
    rerender(<MemoryRouter><SuppliersPage /></MemoryRouter>);
    expect(screen.getByRole("button", { name: /\+ ADD NEW/i })).toBeTruthy();
    expect(screen.getByRole("button", { name: /Imp \/ Exp/i })).toBeTruthy();
    expect(screen.getByRole("button", { name: /Bulk Actions/i })).toBeTruthy();
    expect(screen.getByTitle("Edit Supplier")).toBeTruthy();
    expect(screen.getAllByRole("combobox")).toHaveLength(3); // page size + Grade + Potential
  });
});
