import { cleanup, render, screen, waitFor } from "@testing-library/react";
import { MemoryRouter } from "react-router-dom";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { RbacPage } from "../Rbac";
import { DEPRECATED_PERMISSION_CODES, friendlyPermissionLabel } from "@/lib/permissionLabels";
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
      profile: { id: "u-rbac", username: "rbac_user", display_name: "RBAC User" },
    }),
    useModalHistorySync: vi.fn(),
    usePendingGuard: () => ({ isPending: () => false, guard: (fn: any) => fn }),
  };
});

const SAMPLE_ROLES = [
  { id: "r-admin", name: "super_admin", description: "System admin", is_system: true, permissions: [], created_at: "2026-11-24T10:00:00Z" },
  { id: "r-sales", name: "Sales", description: "Sales team", is_system: false, permissions: [], created_at: "2026-11-24T10:00:00Z" },
];

describe("Departments & Permissions 6-permission RBAC & wiring", () => {
  let getSpy: any;

  beforeEach(() => {
    mockPermissions = [];
    getSpy = vi.spyOn(api, "apiGet").mockImplementation(async (url: string) => {
      if (url === "/rbac/permissions") return { data: [] } as any;
      if (url === "/rbac/roles") return { data: SAMPLE_ROLES } as any;
      if (url === "/rbac/users/lookup") return { data: { items: [], total: 0 } } as any;
      return { data: [] } as any;
    });
  });

  afterEach(() => {
    cleanup();
    vi.restoreAllMocks();
  });

  it("maps strictly the 6 approved labels and deprecates roles_permissions.bulk_action", () => {
    expect(DEPRECATED_PERMISSION_CODES.has("roles_permissions.bulk_action")).toBe(true);
    expect(DEPRECATED_PERMISSION_CODES.has("reporting.view")).toBe(true);
    expect(DEPRECATED_PERMISSION_CODES.has("reporting.manage")).toBe(true);
    expect(friendlyPermissionLabel("roles_permissions.view")).toBe("View");
    expect(friendlyPermissionLabel("roles_permissions.create")).toBe("Add New");
    expect(friendlyPermissionLabel("roles_permissions.delete")).toBe("Delete");
    expect(friendlyPermissionLabel("roles_permissions.clone")).toBe("Clone Department Permissions");
    expect(friendlyPermissionLabel("roles_permissions.action")).toBe("Action");
    expect(friendlyPermissionLabel("roles_permissions.manage")).toBe("Manage All");
    expect(friendlyPermissionLabel("user.view")).toBe("View");
    expect(friendlyPermissionLabel("user.action")).toBe("Actions");
    expect(friendlyPermissionLabel("user.manage")).toBe("Manage All");
  });

  it("with only roles_permissions.view: uses /rbac/users/lookup (never /users?) and hides checkboxes, Add New, DELETE, Clone, and Action column", async () => {
    mockPermissions = ["roles_permissions.view"];
    render(
      <MemoryRouter>
        <RbacPage />
      </MemoryRouter>
    );

    await waitFor(() => expect(screen.getByText("Sales")).toBeTruthy());
    expect(getSpy.mock.calls.some(([u]: any[]) => String(u).startsWith("/users"))).toBe(false);
    expect(getSpy).toHaveBeenCalledWith("/rbac/users/lookup");
    expect(screen.queryByRole("button", { name: /\+ ADD NEW/i })).toBeNull();
    expect(screen.queryByRole("button", { name: /^DELETE$/i })).toBeNull();
    expect(screen.queryByRole("button", { name: /Clone Department Permissions/i })).toBeNull();
    expect(document.querySelectorAll('input[type="checkbox"]').length).toBe(0);
    expect(screen.queryByText(/^Action$/i)).toBeNull();
  });

  it("gates Add New, Clone Department Permissions, Delete, Action, and Manage All independently", async () => {
    mockPermissions = ["roles_permissions.view", "roles_permissions.clone"];
    const { rerender } = render(
      <MemoryRouter>
        <RbacPage />
      </MemoryRouter>
    );
    await waitFor(() => expect(screen.getByText("Sales")).toBeTruthy());
    expect(screen.getByRole("button", { name: /Clone Department Permissions/i })).toBeTruthy();
    expect(screen.queryByRole("button", { name: /\+ ADD NEW/i })).toBeNull();
    expect(screen.queryByRole("button", { name: /^DELETE$/i })).toBeNull();

    mockPermissions = ["roles_permissions.manage"];
    rerender(
      <MemoryRouter>
        <RbacPage />
      </MemoryRouter>
    );
    await waitFor(() => expect(screen.getByRole("button", { name: /\+ ADD NEW/i })).toBeTruthy());
    expect(screen.getByRole("button", { name: /^DELETE$/i })).toBeTruthy();
    expect(screen.getByRole("button", { name: /Clone Department Permissions/i })).toBeTruthy();
    expect(document.querySelectorAll('input[type="checkbox"]').length).toBeGreaterThan(0);
    expect(screen.getByText(/^Action$/i)).toBeTruthy();
  });
});
