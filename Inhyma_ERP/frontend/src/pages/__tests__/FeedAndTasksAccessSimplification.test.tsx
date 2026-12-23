import { describe, it, expect, vi, beforeEach, afterEach } from "vitest";
import { render, screen, waitFor, cleanup } from "@testing-library/react";
import { MemoryRouter } from "react-router-dom";
import { NAV_SECTIONS } from "@/lib/nav";
import { Auth } from "@/lib/auth";
import { friendlyPermissionDescription } from "@/lib/permissionLabels";
import { TasksPage } from "@/pages/tasks/TasksPage";
import { tasksApi } from "@/lib/tasksApi";

vi.mock("@/components/AppShell", () => ({
  AppShell: ({ children, activeKey }: { children: React.ReactNode; activeKey: string }) => (
    <div data-testid="app-shell" data-active-key={activeKey}>
      {children}
    </div>
  ),
}));

vi.mock("@/lib/tasksApi", () => ({
  tasksApi: {
    getTasks: vi.fn().mockResolvedValue({ items: [], total: 0, page: 1, page_size: 20 }),
    getAvailableAssignees: vi.fn().mockResolvedValue([]),
    fetchTaskDepartments: vi.fn().mockResolvedValue([]),
    fetchLabels: vi.fn().mockResolvedValue([]),
    fetchSavedFilters: vi.fn().mockResolvedValue([]),
    fetchSprints: vi.fn().mockResolvedValue([]),
    checkTaskDeadlines: vi.fn().mockResolvedValue({ notifications_sent: 0 }),
  },
}));

vi.mock("@/lib/api", () => ({
  API_BASE: "/api/v1",
  apiGet: vi.fn().mockResolvedValue({ data: [] }),
  apiPost: vi.fn().mockResolvedValue({ data: {} }),
  apiPatch: vi.fn().mockResolvedValue({ data: {} }),
}));

vi.mock("@/lib/live/liveClient", () => ({
  liveClient: {
    subscribe: vi.fn(),
    unsubscribe: vi.fn(),
    onEvent: () => () => {},
  },
}));

let mockProfile: any = { id: "u-bare", username: "bare_emp", roles: [], permissions: [] };
let mockSuperAdmin = false;

vi.mock("@/lib/hooks", () => ({
  useAuth: () => ({
    profile: mockProfile,
    isSuperAdmin: mockSuperAdmin,
    hasPermission: (code?: string | null) => {
      if (!code) return true;
      if (mockSuperAdmin) return true;
      return Array.isArray(mockProfile?.permissions) && mockProfile.permissions.includes(code);
    },
  }),
}));

function visibleNavKeysFor(profile: any): string[] {
  Auth.updateProfile(profile);
  return NAV_SECTIONS.flatMap((sec) => sec.items)
    .filter((item) => {
      if (item.superAdminOnly && !Auth.isSuperAdmin()) return false;
      if (item.allowActiveSalesperson && Auth.isActiveSalesperson(item.allowActiveSalesperson)) return true;
      if (item.permission && !Auth.hasPermission(item.permission)) return false;
      if (item.anyPermissions?.length && !item.anyPermissions.some((p) => Auth.hasPermission(p))) return false;
      return true;
    })
    .map((item) => item.key);
}

beforeEach(() => {
  vi.clearAllMocks();
  localStorage.clear();
  vi.mocked(tasksApi.getTasks).mockResolvedValue({ items: [], total: 0, page: 1, page_size: 20 });
  vi.mocked(tasksApi.fetchTaskDepartments).mockResolvedValue([]);
  vi.mocked(tasksApi.getAvailableAssignees).mockResolvedValue([]);
});

afterEach(() => {
  cleanup();
  localStorage.clear();
});

describe("Feed & Enterprise Tasks Access Simplification", () => {
  it("exposes Feed and Enterprise Tasks in navigation to every authenticated employee without separate module permissions, leaving Technical Tasks untouched", () => {
    const allItems = NAV_SECTIONS.flatMap((s) => s.items);
    const feedNav = allItems.find((i) => i.key === "feed");
    const tasksNav = allItems.find((i) => i.key === "tasks");
    const techTasksNav = allItems.find((i) => i.key === "technical-tasks");

    expect(feedNav?.permission).toBeUndefined();
    expect(feedNav?.anyPermissions).toBeUndefined();
    expect(tasksNav?.permission).toBeUndefined();
    expect(tasksNav?.anyPermissions).toBeUndefined();
    // Technical Tasks must remain untouched
    expect(techTasksNav?.permission).toBe("technicaltask.view");

    // Employee with ZERO permissions and NO department still sees Feed & Tasks (not Technical Tasks)
    const bareKeys = visibleNavKeysFor({
      id: "emp-no-dept",
      username: "emp_no_dept",
      roles: [],
      permissions: [],
    });
    expect(bareKeys).toContain("feed");
    expect(bareKeys).toContain("tasks");
    expect(bareKeys).not.toContain("technical-tasks");
  });

  it("documents universal Feed/Tasks access and automatic department manager visibility clearly in permissionLabels", () => {
    expect(friendlyPermissionDescription("feed.view")).toContain("accessible to every authenticated employee");
    expect(friendlyPermissionDescription("task.view")).toContain("accessible to every authenticated employee");
    expect(friendlyPermissionDescription("task.department_view")).toContain("Department Managers already receive automatic");
  });

  it("Normal employee without task.view or department assignment opens Tasks cleanly in My Tasks scope", async () => {
    mockSuperAdmin = false;
    mockProfile = { id: "emp-nodept", username: "emp_nodept", roles: [], permissions: [] };

    render(
      <MemoryRouter initialEntries={["/tasks"]}>
        <TasksPage />
      </MemoryRouter>
    );

    expect(screen.queryByText("Access Denied")).toBeNull();
    expect(screen.getByTestId("tasks-tab-my")).toBeDefined();
    expect(screen.queryByTestId("tasks-tab-department")).toBeNull();
    expect(screen.queryByTestId("tasks-tab-all")).toBeNull();
    expect(screen.queryByTestId("tasks-dept-filter")).toBeNull();

    await waitFor(() => {
      expect(tasksApi.getTasks).toHaveBeenCalledWith(expect.objectContaining({ view: "my" }));
    });
  });

  it("Department Manager (with ZERO manual task.* grants) automatically receives My Tasks + Department scope only (never All Tasks)", async () => {
    mockSuperAdmin = false;
    mockProfile = { id: "mgr-a", username: "dept_mgr_a", roles: ["Sales"], permissions: [] };
    vi.mocked(tasksApi.fetchTaskDepartments).mockResolvedValue([
      { id: "dept-sales", name: "Sales", code: "SALES", is_managed: true },
    ]);

    render(
      <MemoryRouter initialEntries={["/tasks"]}>
        <TasksPage />
      </MemoryRouter>
    );

    await waitFor(() => {
      expect(screen.getByTestId("scope-dept-btn")).toBeDefined();
    });
    expect(screen.getByTestId("scope-my-btn")).toBeDefined();
    expect(screen.queryByTestId("scope-all-btn")).toBeNull();
    expect(screen.queryByTestId("tasks-tab-all")).toBeNull();
    expect(screen.queryByTestId("tasks-dept-filter")).toBeNull();
  });

  it("Admin sees All Tasks + My Tasks + Department filter across all departments", async () => {
    mockSuperAdmin = true;
    mockProfile = { id: "admin-1", username: "superadmin", roles: ["super_admin"], permissions: ["*"] };
    vi.mocked(tasksApi.fetchTaskDepartments).mockResolvedValue([
      { id: "dept-sales", name: "Sales", code: "SALES", is_managed: true },
      { id: "dept-ops", name: "Operations", code: "OPS", is_managed: true },
    ]);

    render(
      <MemoryRouter initialEntries={["/tasks"]}>
        <TasksPage />
      </MemoryRouter>
    );

    await waitFor(() => {
      expect(screen.getByTestId("tasks-dept-filter")).toBeDefined();
    });
    expect(screen.getByTestId("scope-all-btn")).toBeDefined();
    expect(screen.getByTestId("scope-my-btn")).toBeDefined();
  });
});
