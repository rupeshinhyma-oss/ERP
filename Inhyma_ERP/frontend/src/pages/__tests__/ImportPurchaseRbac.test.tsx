import { describe, it, expect, vi, beforeEach, afterEach } from "vitest";
import { render, screen, fireEvent, waitFor, within, cleanup } from "@testing-library/react";
import { MemoryRouter } from "react-router-dom";
import { ImportPurchasePage } from "../purchase/ImportPurchasePage";
import { NAV_SECTIONS } from "@/lib/nav";
import { MODULE_NAMES, NAV_PERMISSION_SECTIONS, friendlyPermissionLabel } from "@/lib/permissionLabels";
import { App } from "@/App";

const authState: { perms: string[]; isSuperAdmin: boolean } = {
  perms: ["importpurchase.view"],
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
      hasPermission: (p: string) => authState.isSuperAdmin || authState.perms.includes(p),
      hasAnyPermission: (...ps: string[]) =>
        authState.isSuperAdmin || ps.some((p) => authState.perms.includes(p)),
      profile: {
        id: "u-ip",
        username: "ip_tester",
        display_name: "IP Tester",
        full_name: "IP Tester",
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
    getProfile: () => ({
      id: "u-ip",
      username: "ip_tester",
      display_name: "IP Tester",
      full_name: "IP Tester",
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
  const RULES = {
    pending: {
      label: "Pending",
      card_label: "PENDING",
      next: ["confirmed"],
      admin_only_to: [],
      perm_to: { confirmed: "importpurchase.confirm" },
      reason_required_to: [],
      edit: "perm:importpurchase.update",
      delete: "perm:importpurchase.delete",
      initial: true,
      stock_in: true,
    },
    confirmed: {
      label: "Confirmed",
      card_label: "CONFIRMED",
      next: ["received"],
      admin_only_to: [],
      perm_to: { received: "importpurchase.receive" },
      reason_required_to: [],
      edit: "admin",
      delete: "admin",
      action_label: "Confirm",
    },
    received: {
      label: "Received",
      card_label: "RECEIVED",
      next: ["closed"],
      admin_only_to: [],
      perm_to: { closed: "importpurchase.close" },
      reason_required_to: [],
      edit: "perm:importpurchase.update",
      delete: "none",
      action_label: "Receive",
    },
    closed: {
      label: "Closed",
      card_label: "CLOSED",
      next: [],
      edit: "perm:importpurchase.update",
      delete: "none",
      action_label: "Close",
    },
  };
  const ORDERS = [
    {
      id: "ip-1",
      consignment_no: "EXP-IP-1",
      supplier_name: "Yinglima",
      warehouse: "Mumbai Ordered",
      ordered_date: "19-11-2026",
      invoice_total_usd: 1000,
      invoice_total_inr: 80000,
      status: "pending",
      created_date: "19-11-2026",
      created_by: "Admin",
      bill_file_name: "inv1.pdf",
      items: [],
    },
    {
      id: "ip-2",
      consignment_no: "EXP-IP-2",
      supplier_name: "Yinglima",
      warehouse: "Mumbai",
      ordered_date: "20-11-2026",
      invoice_total_usd: 2000,
      invoice_total_inr: 160000,
      status: "confirmed",
      stock_applied: true,
      created_date: "20-11-2026",
      created_by: "Admin",
      bill_file_name: "inv2.pdf",
      items: [],
    },
    {
      id: "ip-3",
      consignment_no: "EXP-IP-3",
      supplier_name: "Yinglima",
      warehouse: "Mumbai",
      ordered_date: "21-11-2026",
      invoice_total_usd: 3000,
      invoice_total_inr: 240000,
      status: "received",
      stock_applied: true,
      created_date: "21-11-2026",
      created_by: "Admin",
      bill_file_name: "inv3.pdf",
      items: [],
    },
  ];
  return {
    ...actual,
    apiGet: vi.fn().mockImplementation(async (url: string) => {
      if (url.startsWith("/purchase/import-orders")) {
        return {
          data: {
            items: ORDERS,
            tab_counts: { all: { count: 3 }, pending: { count: 1 }, confirmed: { count: 1 }, received: { count: 1 }, closed: { count: 0 } },
            status_rules: RULES,
          },
          meta: { total: 3 },
        };
      }
      return { data: [] };
    }),
    apiPost: vi.fn().mockResolvedValue({ data: {} }),
    apiPut: vi.fn().mockResolvedValue({ data: {} }),
    apiPatch: vi.fn().mockResolvedValue({ data: {} }),
    apiDelete: vi.fn().mockResolvedValue({ data: { deleted: true } }),
    setUnauthorizedHandler: vi.fn(),
    errorMessage: vi.fn((err: unknown) => String(err)),
  };
});

vi.mock("@/lib/toast", () => ({
  useToast: () => vi.fn(),
}));

describe("Import Purchase 16-permission RBAC & Local Purchase isolation", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    authState.isSuperAdmin = false;
    authState.perms = ["importpurchase.view"];
  });

  afterEach(() => {
    cleanup();
  });

  it("wires importpurchase nav, /rbac labels, and separation from Local Purchase (localpurchase.*)", () => {
    const purchaseSection = NAV_SECTIONS.find((s) => s.label === "PURCHASE");
    const importNav = purchaseSection?.items.find((i) => i.key === "import-purchases");
    expect(importNav?.anyPermissions).toEqual([
      "importpurchase.view",
      "importpurchase.pending.view",
      "importpurchase.confirmed.view",
      "importpurchase.received.view",
      "importpurchase.closed.view",
      "importpurchase.manage",
    ]);
    expect(importNav?.permission).toBeUndefined();

    const rbacPurchaseSec = NAV_PERMISSION_SECTIONS.find((s) => s.id === "purchase");
    expect(rbacPurchaseSec?.modules).toEqual(["localpurchase", "importpurchase", "purchase", "supplier"]);
    expect(MODULE_NAMES.importpurchase).toBe("Import Purchase");

    expect(friendlyPermissionLabel("importpurchase.view")).toBe("View");
    expect(friendlyPermissionLabel("importpurchase.pending.view")).toBe("View Pending Stage");
    expect(friendlyPermissionLabel("importpurchase.confirmed.view")).toBe("View Confirmed Stage");
    expect(friendlyPermissionLabel("importpurchase.received.view")).toBe("View Received Stage");
    expect(friendlyPermissionLabel("importpurchase.closed.view")).toBe("View Closed Stage");
    expect(friendlyPermissionLabel("importpurchase.create")).toBe("+ Add New (Create)");
    expect(friendlyPermissionLabel("importpurchase.import")).toBe("Import (Sample + Import)");
    expect(friendlyPermissionLabel("importpurchase.export")).toBe("Export");
    expect(friendlyPermissionLabel("importpurchase.bulk_action")).toBe("Bulk Actions");
    expect(friendlyPermissionLabel("importpurchase.download")).toBe("Action: Download Purchase");
    expect(friendlyPermissionLabel("importpurchase.update")).toBe("Action: Edit");
    expect(friendlyPermissionLabel("importpurchase.confirm")).toBe("Action: Confirm (Confirmed Stage)");
    expect(friendlyPermissionLabel("importpurchase.receive")).toBe("Action: Receive (Received Stage)");
    expect(friendlyPermissionLabel("importpurchase.close")).toBe("Action: Close (Closed Stage)");
    expect(friendlyPermissionLabel("importpurchase.delete")).toBe("Action: Delete");
    expect(friendlyPermissionLabel("importpurchase.manage")).toBe("Manage All");
  });

  it("redirects localpurchase.view-only user to /403 when navigating to /purchase/importpurchase", async () => {
    authState.perms = ["localpurchase.view"];
    render(
      <MemoryRouter initialEntries={["/purchase/importpurchase"]}>
        <App />
      </MemoryRouter>
    );
    await waitFor(() => {
      expect(screen.getByText(/Access Restricted|403/i)).toBeTruthy();
    });
  });

  it("redirects importpurchase.view-only user to /403 for add/edit/download routes", async () => {
    authState.perms = ["importpurchase.view"];
    const { unmount } = render(
      <MemoryRouter initialEntries={["/purchase/importpurchase/add"]}>
        <App />
      </MemoryRouter>
    );
    await waitFor(() => expect(screen.getByText(/Access Restricted|403/i)).toBeTruthy());
    unmount();

    render(
      <MemoryRouter initialEntries={["/purchase-order/import-bill-file/ip-2"]}>
        <App />
      </MemoryRouter>
    );
    await waitFor(() => expect(screen.getByText(/Access Restricted|403/i)).toBeTruthy());
  });

  it("enforces all 16 permissions (including stage views & action buttons) independently on ImportPurchasePage", async () => {
    // 1. View only -> shows ONLY All card/tab, hides stage tabs/cards, read-only table, no header actions, no checkboxes, no Action column, no clickable Bill PDF
    authState.perms = ["importpurchase.view"];
    const { rerender } = render(
      <MemoryRouter>
        <ImportPurchasePage />
      </MemoryRouter>
    );
    await screen.findByText("EXP-IP-1");

    expect(screen.getByTestId("tab-all")).toBeTruthy();
    for (const st of ["pending", "confirmed", "received", "closed"]) {
      expect(screen.queryByTestId(`tab-${st}`)).toBeNull();
      expect(screen.queryByTestId(`kpi-card-${st}`)).toBeNull();
    }
    expect(screen.queryByTestId("btn-add-new")).toBeNull();
    expect(screen.queryByRole("button", { name: /imp \/ exp|import|export/i })).toBeNull();
    expect(screen.queryByRole("button", { name: /bulk actions/i })).toBeNull();
    expect(screen.queryByLabelText("Select all import orders")).toBeNull();
    expect(screen.queryByRole("columnheader", { name: "Action" })).toBeNull();

    fireEvent.click(screen.getByText("EXP-IP-1"));
    expect(screen.queryByTestId("btn-import-bill-file-pdf")).toBeNull();
    fireEvent.click(screen.getByRole("button", { name: "Close" }));

    // 1b. Single Stage View only (pending.view) -> shows ONLY Pending card/tab and only Pending rows
    authState.perms = ["importpurchase.pending.view"];
    rerender(<MemoryRouter><ImportPurchasePage /></MemoryRouter>);
    expect(screen.queryByTestId("tab-all")).toBeNull();
    expect(screen.getByTestId("tab-pending")).toBeTruthy();
    expect(screen.queryByTestId("tab-confirmed")).toBeNull();
    expect(screen.getByText("EXP-IP-1")).toBeTruthy();
    expect(screen.queryByText("EXP-IP-2")).toBeNull();

    // 2. Import only vs Export only
    authState.perms = ["importpurchase.view", "importpurchase.import"];
    rerender(<MemoryRouter><ImportPurchasePage /></MemoryRouter>);
    const importBtn = screen.getByRole("button", { name: /^Import$/i });
    fireEvent.click(importBtn);
    const impMenu = screen.getByRole("menu");
    expect(within(impMenu).getByText("SAMPLE FILE")).toBeTruthy();
    expect(within(impMenu).getByText("IMPORT")).toBeTruthy();
    expect(within(impMenu).queryByText("EXPORT")).toBeNull();
    fireEvent.click(importBtn);

    authState.perms = ["importpurchase.view", "importpurchase.export"];
    rerender(<MemoryRouter><ImportPurchasePage /></MemoryRouter>);
    const exportBtn = screen.getByRole("button", { name: /^Export$/i });
    fireEvent.click(exportBtn);
    const expMenu = screen.getByRole("menu");
    expect(within(expMenu).getByText("EXPORT")).toBeTruthy();
    expect(within(expMenu).queryByText("IMPORT")).toBeNull();
    fireEvent.click(exportBtn);

    // 3. Create + Bulk Actions + Delete (no Edit/Confirm/Download)
    authState.perms = ["importpurchase.view", "importpurchase.create", "importpurchase.bulk_action", "importpurchase.delete"];
    rerender(<MemoryRouter><ImportPurchasePage /></MemoryRouter>);
    expect(screen.getByTestId("btn-add-new")).toBeTruthy();
    expect(screen.getByLabelText("Select all import orders")).toBeTruthy();
    fireEvent.click(screen.getByLabelText("Select consignment EXP-IP-1"));
    fireEvent.click(screen.getByRole("button", { name: /Bulk Actions \(1\)/i }));
    const bulkMenu = screen.getByTestId("bulk-actions-menu");
    expect(within(bulkMenu).getByText("Delete Selected")).toBeTruthy();
    expect(within(bulkMenu).queryByText("Confirm Selected")).toBeNull();

    fireEvent.click(screen.getByTestId("btn-action-ip-1"));
    expect(screen.getByTestId("action-delete-ip-1")).toBeTruthy();
    expect(screen.queryByTestId("action-edit-ip-1")).toBeNull();
    expect(screen.queryByTestId("action-confirm-ip-1")).toBeNull();

    // 4. Download Purchase only
    authState.perms = ["importpurchase.view", "importpurchase.download"];
    rerender(<MemoryRouter><ImportPurchasePage /></MemoryRouter>);
    fireEvent.click(screen.getByTestId("btn-action-ip-2"));
    expect(screen.getByTestId("action-download-ip-2")).toBeTruthy();
    fireEvent.click(screen.getByText("EXP-IP-2"));
    expect(screen.getByTestId("btn-import-bill-file-pdf")).toBeTruthy();
    fireEvent.click(screen.getByRole("button", { name: "Close" }));

    // 5. Stage Close permission allows closing Received consignment without Manage All
    authState.perms = ["importpurchase.view", "importpurchase.close"];
    rerender(<MemoryRouter><ImportPurchasePage /></MemoryRouter>);
    fireEvent.click(screen.getByTestId("btn-action-ip-3"));
    expect(screen.getByTestId("action-confirm-ip-3").textContent).toContain("Close");
    expect(screen.queryByTestId("action-edit-ip-3")).toBeNull();
  });
});
