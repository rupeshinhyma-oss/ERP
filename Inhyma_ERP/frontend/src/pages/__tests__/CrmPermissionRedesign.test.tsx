import { describe, it, expect, vi, beforeEach, afterEach } from "vitest";
import { render, screen, fireEvent, waitFor, cleanup } from "@testing-library/react";
import { MemoryRouter } from "react-router-dom";
import * as apiModule from "@/lib/api";
import { Auth } from "@/lib/auth";
import { NAV_SECTIONS } from "@/lib/nav";
import {
  DEPRECATED_PERMISSION_CODES,
  friendlyPermissionLabel,
  friendlyPermissionDescription,
  groupPermissionsByModule,
  filterNavPermissionSections,
} from "@/lib/permissionLabels";
import { PipelineSetupPage } from "@/pages/crm/PipelineSetupPage";

vi.mock("@/components/AppShell", () => ({
  AppShell: ({ children, activeKey }: { children: React.ReactNode; activeKey: string }) => (
    <div data-testid="app-shell" data-active-key={activeKey}>
      {children}
    </div>
  ),
}));

vi.mock("@/lib/api", () => ({
  API_BASE: "/api/v1",
  apiGet: vi.fn(),
  apiPost: vi.fn(),
  apiPut: vi.fn(),
  apiPatch: vi.fn(),
  apiDelete: vi.fn(),
  errorMessage: (e: any) => e?.message || "Error",
}));

const mockToast = vi.fn();
vi.mock("@/lib/toast", () => ({
  useToast: () => mockToast,
}));

const samplePipelines = [
  {
    id: "pipe-default-1",
    name: "Default Sales Pipeline",
    description: "Main pipeline",
    is_default: true,
    is_active: true,
    stage_count: 2,
    lead_count: 4,
    created_at: "2026-12-01T00:00:00Z",
    updated_at: "2026-12-01T00:00:00Z",
  },
  {
    id: "pipe-other-2",
    name: "Enterprise Deals",
    description: "Enterprise team workflow",
    is_default: false,
    is_active: true,
    stage_count: 3,
    lead_count: 1,
    created_at: "2026-12-02T00:00:00Z",
    updated_at: "2026-12-02T00:00:00Z",
  },
];

/** Mirrors AppShell.tsx sidebar visibility check including allowActiveSalesperson. */
function visibleCrmNavKeys(): string[] {
  const crmSection = NAV_SECTIONS.find((s) => s.label === "CRM");
  if (!crmSection) return [];
  return crmSection.items
    .filter((item) => {
      if (item.allowActiveSalesperson && Auth.isActiveSalesperson(item.allowActiveSalesperson)) {
        return true;
      }
      if (item.permission && !Auth.hasPermission(item.permission)) return false;
      if (
        item.anyPermissions &&
        item.anyPermissions.length > 0 &&
        !item.anyPermissions.some((p) => Auth.hasPermission(p))
      ) {
        return false;
      }
      return true;
    })
    .map((item) => item.key);
}

beforeEach(() => {
  vi.clearAllMocks();
  localStorage.clear();
  (apiModule.apiGet as any).mockImplementation((url: string) => {
    if (url.includes("/crm/pipelines/pipe-default-1")) {
      return Promise.resolve({
        data: {
          ...samplePipelines[0],
          stages: [
            { id: "st-1", pipeline_id: "pipe-default-1", name: "New", stage_order: 1, stage_type: "open", is_initial: true, is_active: true, lead_count: 2 },
            { id: "st-2", pipeline_id: "pipe-default-1", name: "Won", stage_order: 2, stage_type: "won", is_initial: false, is_active: true, lead_count: 2 },
          ],
        },
      });
    }
    if (url.includes("/crm/pipelines")) {
      return Promise.resolve({ data: samplePipelines });
    }
    return Promise.resolve({ data: [] });
  });
  (apiModule.apiPost as any).mockResolvedValue({
    data: { id: "pipe-new-3", name: "Salesperson Custom Pipeline", is_default: false, is_active: true, stages: [] },
  });
});

afterEach(() => {
  cleanup();
  localStorage.clear();
});

describe("CRM Permission Model (Final Correction) — 6 Personas, Sidebar Visibility & Permission Catalog", () => {
  it("derives salesperson CRM access from active configuration WITHOUT auto-granting individual crm.leads.* or crm.pipelines.* permissions", () => {
    // 1. Admin / Super Admin
    Auth.updateProfile({
      id: "u-admin",
      username: "admin",
      roles: ["super_admin"],
      permissions: ["*"],
      crm_is_active_salesperson: false,
    } as any);
    expect(visibleCrmNavKeys()).toEqual(["crm-leads", "crm-pipelines", "crm-distribution"]);
    expect(Auth.hasPermission("crm.leads.manage")).toBe(true);
    expect(Auth.hasPermission("crm.pipelines.manage")).toBe(true);
    expect(Auth.hasPermission("crm.distribution.manage")).toBe(true);

    // 2. Explicitly authorized CRM administrator (9 standard CRM permissions)
    Auth.updateProfile({
      id: "u-crm-admin",
      username: "crm_admin",
      roles: ["user"],
      permissions: [
        "crm.leads.view",
        "crm.leads.create",
        "crm.leads.update",
        "crm.leads.import",
        "crm.leads.manage",
        "crm.pipelines.view",
        "crm.pipelines.manage",
        "crm.distribution.view",
        "crm.distribution.manage",
      ],
      crm_is_active_salesperson: false,
    } as any);
    expect(visibleCrmNavKeys()).toEqual(["crm-leads", "crm-pipelines", "crm-distribution"]);
    expect(Auth.hasPermission("crm.leads.create")).toBe(true);
    expect(Auth.hasPermission("crm.leads.update")).toBe(true);
    expect(Auth.hasPermission("crm.pipelines.manage")).toBe(true);
    expect(Auth.hasPermission("crm.distribution.manage")).toBe(true);

    // 3. Configured salesperson (NO manual crm.* RBAC grants)
    //    Gets Leads + Pipelines nav via active salesperson config, NOT via auto-granted permissions!
    Auth.updateProfile({
      id: "u-sp",
      username: "salesperson1",
      roles: ["user"],
      permissions: ["hrms.attendance.own_view", "task.view"],
      crm_is_active_salesperson: true,
    } as any);
    expect(visibleCrmNavKeys()).toEqual(["crm-leads", "crm-pipelines"]);
    expect(Auth.isActiveSalesperson()).toBe(true);
    expect(Auth.isActiveSalesperson("leads")).toBe(true);
    expect(Auth.isActiveSalesperson("pipelines")).toBe(true);
    // Must NEVER auto-grant ANY individual crm.* RBAC permissions!
    expect(Auth.hasPermission("crm.leads.view")).toBe(false);
    expect(Auth.hasPermission("crm.leads.create")).toBe(false);
    expect(Auth.hasPermission("crm.leads.update")).toBe(false);
    expect(Auth.hasPermission("crm.leads.manage")).toBe(false);
    expect(Auth.hasPermission("crm.leads.import")).toBe(false);
    expect(Auth.hasPermission("crm.pipelines.view")).toBe(false);
    expect(Auth.hasPermission("crm.pipelines.manage")).toBe(false);
    expect(Auth.hasPermission("crm.distribution.view")).toBe(false);
    expect(Auth.hasPermission("crm.distribution.manage")).toBe(false);

    // 4. Regular employee NOT configured as salesperson
    Auth.updateProfile({
      id: "u-emp",
      username: "regular_emp",
      roles: ["user"],
      permissions: ["hrms.attendance.own_view", "task.view", "lead_source.view"],
      crm_is_active_salesperson: false,
    } as any);
    expect(visibleCrmNavKeys()).toEqual([]);
    expect(Auth.isActiveSalesperson()).toBe(false);
    expect(Auth.hasPermission("crm.leads.view")).toBe(false);
    expect(Auth.hasPermission("crm.pipelines.view")).toBe(false);
    expect(Auth.hasPermission("crm.distribution.view")).toBe(false);

    // 5. Explicitly denied salesperson (DENY overrides active salesperson config)
    Auth.updateProfile({
      id: "u-denied-sp",
      username: "denied_sp",
      roles: ["user"],
      permissions: ["deny:crm.leads.view", "deny:crm.pipelines.view"],
      crm_is_active_salesperson: true,
    } as any);
    expect(visibleCrmNavKeys()).toEqual([]);
    expect(Auth.isActiveSalesperson("leads")).toBe(false);
    expect(Auth.isActiveSalesperson("pipelines")).toBe(false);
    expect(Auth.hasPermission("crm.leads.view")).toBe(false);
    expect(Auth.hasPermission("crm.pipelines.view")).toBe(false);

    // 6. Unauthorized user (empty permissions)
    Auth.updateProfile({
      id: "u-unauth",
      username: "unauth_user",
      roles: [],
      permissions: [],
      crm_is_active_salesperson: false,
    } as any);
    expect(visibleCrmNavKeys()).toEqual([]);
  });

  it("excludes crm.pipelines.create from the permission catalog and clearly describes the 9 CRM permissions for Admins & explicitly authorized users", () => {
    expect(DEPRECATED_PERMISSION_CODES.has("crm.pipelines.create")).toBe(true);

    const sampleCatalog = [
      { id: "1", code: "crm.leads.view", module: "crm" },
      { id: "2", code: "crm.leads.create", module: "crm" },
      { id: "3", code: "crm.leads.update", module: "crm" },
      { id: "4", code: "crm.leads.import", module: "crm" },
      { id: "5", code: "crm.leads.manage", module: "crm" },
      { id: "6", code: "crm.pipelines.view", module: "crm" },
      { id: "7", code: "crm.pipelines.create", module: "crm" }, // legacy stale row must be filtered out
      { id: "8", code: "crm.pipelines.manage", module: "crm" },
      { id: "9", code: "crm.distribution.view", module: "crm" },
      { id: "10", code: "crm.distribution.manage", module: "crm" },
    ] as any;

    const grouped = groupPermissionsByModule(sampleCatalog);
    const crmCodes = grouped.crm.map((p) => p.code);
    expect(crmCodes).not.toContain("crm.pipelines.create");
    expect(crmCodes).toHaveLength(9);

    expect(friendlyPermissionLabel("crm.leads.view")).toContain("Authorized");
    expect(friendlyPermissionDescription("crm.leads.view")).toContain("not required for active configured salespeople");
    expect(friendlyPermissionDescription("crm.leads.create")).toContain("not automatically granted to salespeople");
    expect(friendlyPermissionDescription("crm.pipelines.view")).toContain("active configured salespeople already have common pipeline access");

    const filtered = filterNavPermissionSections(grouped, "Salesperson Configuration");
    expect(filtered.some((s) => s.modules.some((m) => m.items.some((p) => p.code === "crm.distribution.manage")))).toBe(true);
    expect(filtered.some((s) => s.modules.some((m) => m.items.some((p) => p.code === "crm.pipelines.create")))).toBe(false);
  });
});

describe("CRM Permission Model (Final Correction) — PipelineSetupPage Salesperson vs Pipeline Manager UI", () => {
  it("Configured salesperson (with ZERO crm.* permissions) can view pipelines, inspect stages read-only, and create a new pipeline without default/edit/delete controls", async () => {
    Auth.updateProfile({
      id: "u-sp-1",
      username: "salesperson1",
      roles: ["user"],
      permissions: [],
      crm_is_active_salesperson: true,
    } as any);

    render(
      <MemoryRouter>
        <PipelineSetupPage />
      </MemoryRouter>
    );

    await waitFor(() => expect(screen.getByText("Enterprise Deals")).toBeDefined());

    // Salesperson CAN click Add Pipeline through common salesperson CRM access
    const addBtn = screen.getByRole("button", { name: /Add Pipeline/i });
    expect(addBtn).toBeDefined();

    // Salesperson CANNOT edit, delete, deactivate, or make existing pipelines default
    expect(screen.queryByTitle("Edit Pipeline")).toBeNull();
    expect(screen.queryByTitle("Delete Pipeline")).toBeNull();
    expect(screen.queryByTitle("Deactivate Pipeline")).toBeNull();
    expect(screen.queryByTitle("Set as Default Pipeline")).toBeNull();
    // Stage button is strictly read-only "View Stages"
    expect(screen.getAllByRole("button", { name: /View Stages/i }).length).toBeGreaterThan(0);
    expect(screen.queryByRole("button", { name: /Manage Stages/i })).toBeNull();

    // Open Create Pipeline drawer: Default Pipeline & Active Pipeline checkboxes are hidden
    fireEvent.click(addBtn);
    await waitFor(() => expect(screen.getByLabelText(/Pipeline Name/i)).toBeDefined());
    expect(screen.queryByRole("checkbox", { name: /Default Pipeline/i })).toBeNull();
    expect(screen.queryByRole("checkbox", { name: /Active Pipeline/i })).toBeNull();

    // Submit a new pipeline -> sends is_default: false, is_active: true
    fireEvent.change(screen.getByLabelText(/Pipeline Name/i), { target: { value: "My Field Pipeline" } });
    fireEvent.click(screen.getByRole("button", { name: /^Create Pipeline$/i }));

    await waitFor(() => expect(apiModule.apiPost).toHaveBeenCalledTimes(1));
    const [url, payload] = (apiModule.apiPost as any).mock.calls[0];
    expect(url).toBe("/api/v1/crm/pipelines");
    expect(payload.name).toBe("My Field Pipeline");
    expect(payload.is_default).toBe(false);
    expect(payload.is_active).toBe(true);
  });

  it("Authorized pipeline manager sees Edit, Delete, Deactivate, Make Default, Manage Stages, and Default Pipeline toggle", async () => {
    Auth.updateProfile({
      id: "u-pm",
      username: "pipeline_mgr",
      roles: ["user"],
      permissions: ["crm.pipelines.view", "crm.pipelines.manage"],
      crm_is_active_salesperson: false,
    } as any);

    render(
      <MemoryRouter>
        <PipelineSetupPage />
      </MemoryRouter>
    );

    await waitFor(() => expect(screen.getByText("Enterprise Deals")).toBeDefined());
    expect(screen.getByRole("button", { name: /Add Pipeline/i })).toBeDefined();
    expect(screen.getAllByTitle("Edit Pipeline").length).toBeGreaterThan(0);
    expect(screen.getByTitle("Delete Pipeline")).toBeDefined();
    expect(screen.getAllByTitle("Deactivate Pipeline").length).toBeGreaterThan(0);
    expect(screen.getByTitle("Set as Default Pipeline")).toBeDefined();
    expect(screen.getAllByRole("button", { name: /Manage Stages/i }).length).toBeGreaterThan(0);
  });
});
