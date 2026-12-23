import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { MemoryRouter } from "react-router-dom";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { readFileSync } from "node:fs";
import { resolve } from "node:path";
import { friendlyPermissionLabel } from "@/lib/permissionLabels";
import { invalidateLookupCache } from "@/lib/lookups";
import { SocialMediaPage } from "../masters/SocialMedia";
import { AgentTypesPage } from "../masters/AgentTypes";
import { BillingCompaniesPage } from "../masters/BillingCompanies";
import { WarehousesPage } from "../masters/Warehouses";
import * as api from "@/lib/api";

let mockPermissions: string[] = [];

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
      hasPermission: (code: string) => mockPermissions.includes(code),
      isSuperAdmin: false,
      profile: { id: "u-master", username: "master_user", display_name: "Master User" },
    }),
    useModalHistorySync: vi.fn(),
    usePendingGuard: () => ({ isPending: () => false, guard: (fn: any) => fn }),
  };
});

const SETTINGS_MASTERS = [
  "city",
  "district",
  "state",
  "country",
  "currency",
  "tax",
  "additionalcharge",
  "socialmedia",
  "agenttype",
  "companycategory",
  "companysector",
  "suppliertype",
  "buyertype",
  "warehouse",
  "uom",
  "billingcompany",
  "organizationlist",
  "bank",
  "transport",
  "payment_term",
  "lead_source",
  "adjustment_purpose",
  "call_type",
];

describe("All 23 SETTINGS — MASTERS modules RBAC & label parity", () => {
  beforeEach(() => {
    invalidateLookupCache();
    mockPermissions = [];
  });

  afterEach(() => {
    cleanup();
    vi.restoreAllMocks();
    invalidateLookupCache();
  });

  it("maps the standardized 8-permission labels across all 23 Settings Masters", () => {
    for (const pfx of SETTINGS_MASTERS) {
      expect(friendlyPermissionLabel(`${pfx}.view`)).toBe("View");
      expect(friendlyPermissionLabel(`${pfx}.manage`)).toBe("Manage All");
      expect(friendlyPermissionLabel(`${pfx}.create`)).toBe("Add New");
      expect(friendlyPermissionLabel(`${pfx}.export`)).toBe("Export");
      expect(friendlyPermissionLabel(`${pfx}.import`)).toBe("Import + Sample");
      expect(friendlyPermissionLabel(`${pfx}.bulk_action`)).toBe("Bulk Actions");
      expect(friendlyPermissionLabel(`${pfx}.update`)).toBe("Edit");
      expect(friendlyPermissionLabel(`${pfx}.delete`)).toBe("Delete");
    }
  });

  it("guards all 23 /masters/* routes in App.tsx with view or manage permission", () => {
    const appSource = readFileSync(resolve(__dirname, "../../App.tsx"), "utf-8");
    const expectedRouteGuards: Array<[string, string]> = [
      ["/masters/company-list", "organizationlist"],
      ["/masters/countries", "country"],
      ["/masters/states", "state"],
      ["/masters/districts", "district"],
      ["/masters/cities", "city"],
      ["/masters/currencies", "currency"],
      ["/masters/uom", "uom"],
      ["/masters/supplier-types", "suppliertype"],
      ["/masters/buyer-types", "buyertype"],
      ["/masters/taxes", "tax"],
      ["/masters/additional-charges", "additionalcharge"],
      ["/masters/social-media", "socialmedia"],
      ["/masters/agent-types", "agenttype"],
      ["/masters/company-categories", "companycategory"],
      ["/masters/company-sectors", "companysector"],
      ["/masters/warehouses", "warehouse"],
      ["/masters/billing-company", "billingcompany"],
      ["/masters/banks", "bank"],
      ["/masters/transport", "transport"],
      ["/masters/payment-terms", "payment_term"],
      ["/masters/lead-sources", "lead_source"],
      ["/masters/adjustment-purpose", "adjustment_purpose"],
      ["/masters/call-types", "call_type"],
    ];

    for (const [routePath, pfx] of expectedRouteGuards) {
      expect(appSource).toContain(
        `<Route path="${routePath}" element={<HrmsRouteGuard anyPermissions={["${pfx}.view", "${pfx}.manage"]}>`
      );
    }
  });

  it("wires all 8 permissions independently and via manage on SocialMediaPage and AgentTypesPage", async () => {
    vi.spyOn(api, "apiGet").mockImplementation(async (url: string) => {
      if (url.startsWith("/masters/social-media")) {
        return {
          data: [{ id: "sm-1", name: "LinkedIn", status: "active" }],
          meta: { pagination: { page: 1, page_size: 50, total_records: 1, total_pages: 1 } },
        } as any;
      }
      if (url.startsWith("/masters/agent-types")) {
        return {
          data: [{ id: "at-1", name: "Dealer", status: "active" }],
          meta: { pagination: { page: 1, page_size: 50, total_records: 1, total_pages: 1 } },
        } as any;
      }
      return { data: [] } as any;
    });

    // Social Media with 4/8 active: view, create, bulk_action, export
    mockPermissions = ["socialmedia.view", "socialmedia.create", "socialmedia.bulk_action", "socialmedia.export"];
    const u1 = render(
      <MemoryRouter>
        <SocialMediaPage />
      </MemoryRouter>
    );
    await waitFor(() => expect(screen.getByText("LinkedIn")).toBeTruthy());
    expect(screen.getByRole("button", { name: /\+ ADD NEW/i })).toBeTruthy();
    expect(screen.getByRole("button", { name: /^Export$/i })).toBeTruthy();
    expect(screen.getByRole("button", { name: /Bulk Actions/i })).toBeTruthy();
    expect(screen.queryByTitle("Edit")).toBeNull();
    expect(screen.queryByTitle("Delete")).toBeNull();
    u1.unmount();

    // Agent Types with import only + bulk + update + delete
    mockPermissions = ["agenttype.view", "agenttype.import", "agenttype.bulk_action", "agenttype.update", "agenttype.delete"];
    const u2 = render(
      <MemoryRouter>
        <AgentTypesPage />
      </MemoryRouter>
    );
    await waitFor(() => expect(screen.getByText("Dealer")).toBeTruthy());
    expect(screen.queryByRole("button", { name: /\+ ADD NEW/i })).toBeNull();
    fireEvent.click(screen.getByRole("button", { name: /^Import$/i }));
    expect(screen.getByRole("menuitem", { name: "SAMPLE FILE" })).toBeTruthy();
    expect(screen.getByRole("menuitem", { name: "IMPORT" })).toBeTruthy();
    expect(screen.queryByRole("menuitem", { name: "EXPORT" })).toBeNull();
    expect(screen.getByTitle("Edit")).toBeTruthy();
    expect(screen.getByTitle("Delete")).toBeTruthy();
    u2.unmount();

    // Manage All unlocks everything
    mockPermissions = ["socialmedia.manage"];
    render(
      <MemoryRouter>
        <SocialMediaPage />
      </MemoryRouter>
    );
    await waitFor(() => expect(screen.getByTitle("Edit")).toBeTruthy());
    expect(screen.getByTitle("Delete")).toBeTruthy();
    expect(screen.getByRole("button", { name: /\+ ADD NEW/i })).toBeTruthy();
    expect(screen.getByText(/Imp \/ Exp/i)).toBeTruthy();
    expect(screen.getByText(/Bulk Actions/i)).toBeTruthy();
  });

  it("loads cross-master lookups via /lookup on BillingCompaniesPage and WarehousesPage without needing bank.view or billingcompany.view", async () => {
    const requestedUrls: string[] = [];
    vi.spyOn(api, "apiGet").mockImplementation(async (url: string) => {
      requestedUrls.push(url);
      if (url.startsWith("/masters/cities/lookup")) return { data: [{ id: "ct-1", name: "Surat" }] } as any;
      if (url.startsWith("/masters/banks/lookup")) return { data: [{ id: "bk-1", bank_name: "HDFC" }] } as any;
      if (url.startsWith("/masters/billing-companies/lookup")) return { data: [{ id: "bc-1", name: "Inhyma LLP" }] } as any;
      if (url.startsWith("/masters/billing-companies")) {
        return {
          data: [{ id: "bc-1", name: "Inhyma LLP", email: "a@b.com", status: "active" }],
          meta: { pagination: { page: 1, page_size: 50, total_records: 1, total_pages: 1 } },
        } as any;
      }
      if (url.startsWith("/masters/warehouses")) {
        return {
          data: [{ id: "wh-1", name: "Main WH", billing_company: "Inhyma LLP", over_selling: false, is_primary: true, status: "active" }],
          meta: { pagination: { page: 1, page_size: 50, total_records: 1, total_pages: 1 } },
        } as any;
      }
      return { data: [] } as any;
    });

    mockPermissions = ["billingcompany.view"];
    const u1 = render(
      <MemoryRouter>
        <BillingCompaniesPage />
      </MemoryRouter>
    );
    await waitFor(() => expect(screen.getByText("Inhyma LLP")).toBeTruthy());
    expect(requestedUrls.some((u) => u.startsWith("/masters/banks/lookup"))).toBe(true);
    u1.unmount();

    mockPermissions = ["warehouse.view"];
    render(
      <MemoryRouter>
        <WarehousesPage />
      </MemoryRouter>
    );
    await waitFor(() => expect(screen.getByText("Main WH")).toBeTruthy());
    expect(requestedUrls.some((u) => u.startsWith("/masters/billing-companies/lookup"))).toBe(true);
  });
});
