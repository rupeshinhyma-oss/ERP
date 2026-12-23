import { describe, it, expect, vi, beforeEach, afterEach } from "vitest";
import { render, screen, fireEvent, waitFor, cleanup } from "@testing-library/react";
import { MemoryRouter } from "react-router-dom";
import * as apiModule from "@/lib/api";
import { Auth } from "@/lib/auth";
import {
  MODULE_NAMES,
  HRMS_PERMISSION_GROUP_MAP,
  friendlyPermissionLabel,
  friendlyPermissionDescription,
  groupPermissionsByModule,
  groupPermissionsIntoNavSections,
  filterNavPermissionSections,
} from "@/lib/permissionLabels";
import { AttendancePage } from "@/pages/hrms/AttendancePage";
import { LeavePage } from "@/pages/hrms/LeavePage";
import { ExpensesPage } from "@/pages/hrms/ExpensesPage";
import { PayrollPage } from "@/pages/hrms/PayrollPage";
import { SiteVisitPage } from "@/pages/hrms/SiteVisitPage";
import { SetupPage } from "@/pages/hrms/SetupPage";

let mockAuthState: any = {
  profile: {
    id: "emp-1",
    username: "employee1",
    role: "user",
    roles: [{ id: "r-user", name: "user" }],
    permissions: [
      "hrms.attendance.own_view",
      "hrms.leave.own_view",
      "hrms.expenses.own_view",
      "hrms.payroll.own_view",
    ],
    hrms_is_manager: false,
    hrms_has_assigned_site_visits: false,
  },
  isSuperAdmin: false,
  hasPermission: (perm: string) =>
    (mockAuthState.profile?.permissions || []).includes(perm) &&
    !(mockAuthState.profile?.permissions || []).includes(`deny:${perm}`),
};

function setMockPersona(opts: {
  id?: string;
  username?: string;
  role?: string;
  roles?: string[];
  permissions: string[];
  isSuperAdmin?: boolean;
  hrms_is_manager?: boolean;
  hrms_has_assigned_site_visits?: boolean;
}) {
  const perms = opts.permissions;
  mockAuthState = {
    profile: {
      id: opts.id || "emp-1",
      username: opts.username || "employee1",
      role: opts.role || "user",
      roles: (opts.roles || [opts.role || "user"]).map((name, i) => ({ id: `r-${i}`, name })),
      permissions: perms,
      hrms_is_manager: Boolean(opts.hrms_is_manager),
      hrms_has_assigned_site_visits: Boolean(opts.hrms_has_assigned_site_visits),
    },
    isSuperAdmin: Boolean(opts.isSuperAdmin),
    hasPermission: (perm: string) => {
      if (opts.isSuperAdmin) return true;
      if (perms.includes(`deny:${perm}`) || perms.includes(`block:${perm}`)) return false;
      return perms.includes(perm);
    },
  };
}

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
  apiPostMultipart: vi.fn(),
  errorMessage: (e: any) => e?.message || "Error",
}));

vi.mock("@/lib/toast", () => ({
  useToast: () => vi.fn(),
}));

vi.mock("@/lib/hooks", async (importOriginal) => {
  const actual = await importOriginal<any>();
  return {
    ...actual,
    useAuth: () => mockAuthState,
  };
});

vi.mock("@/lib/googleMaps", () => ({
  loadGoogleMapsSdk: vi.fn(async () => ({})),
  searchGooglePlaces: vi.fn(async () => []),
  fetchGooglePlaceDetails: vi.fn(async () => null),
  reverseGeocodeGoogle: vi.fn(async () => null),
}));

beforeEach(() => {
  vi.clearAllMocks();
  localStorage.clear();
  setMockPersona({
    permissions: [
      "hrms.attendance.own_view",
      "hrms.leave.own_view",
      "hrms.expenses.own_view",
      "hrms.payroll.own_view",
    ],
  });
  Object.defineProperty(globalThis.navigator, "geolocation", {
    configurable: true,
    value: {
      getCurrentPosition: vi.fn(),
      watchPosition: vi.fn(() => 1),
      clearWatch: vi.fn(),
    },
  });
});

afterEach(() => {
  cleanup();
  localStorage.clear();
});

describe("HRMS Permission Redesign — Grouping, Descriptions & Auth Helpers", () => {
  it("organizes all HRMS permissions into exact groups A through I with clear descriptions", () => {
    const expectedGroups: Array<[string, string, string]> = [
      ["hrms.attendance.own_view", "hrms_self_service", "A. Employee Self-Service"],
      ["hrms.leave.own_view", "hrms_self_service", "A. Employee Self-Service"],
      ["hrms.expenses.own_view", "hrms_self_service", "A. Employee Self-Service"],
      ["hrms.payroll.own_view", "hrms_self_service", "A. Employee Self-Service"],
      ["hrms.assets.own_view", "hrms_self_service", "A. Employee Self-Service"],
      ["hrms.attendance", "hrms_attendance", "B. Attendance"],
      ["hrms.attendance.configure", "hrms_attendance", "B. Attendance"],
      ["hrms.leave", "hrms_leave", "C. Leave"],
      ["hrms.leave.configure", "hrms_leave", "C. Leave"],
      ["hrms.expenses", "hrms_expenses", "D. Expenses"],
      ["hrms.expenses.configure", "hrms_expenses", "D. Expenses"],
      ["hrms.payroll", "hrms_payroll", "E. Payroll"],
      ["hrms.payroll.review", "hrms_payroll", "E. Payroll"],
      ["hrms.payroll.configure", "hrms_payroll", "E. Payroll"],
      ["hrms.site_visits.own_view", "hrms_self_service", "A. Employee Self-Service"],
      ["hrms.site_visits", "hrms_site_visits", "F. Site Visits"],
      ["hrms.site_visits.manage", "hrms_site_visits", "F. Site Visits"],
      ["hrms.attendance.approve", "hrms_approvals", "G. Approvals"],
      ["hrms.leave.approve", "hrms_approvals", "G. Approvals"],
      ["hrms.expenses.approve", "hrms_approvals", "G. Approvals"],
      ["hrms.payroll.approve", "hrms_approvals", "G. Approvals"],
      ["hrms.approve", "hrms_approvals", "G. Approvals"],
      ["hrms.setup.view", "hrms_setup", "H. HRMS Setup"],
      ["hrms.setup.manage", "hrms_setup", "H. HRMS Setup"],
      ["hrms.setup", "hrms_setup", "H. HRMS Setup"],
      ["hrms.location_assignments.manage", "hrms_setup", "H. HRMS Setup"],
      ["hrms.employees.manage", "hrms_admin", "I. Administration"],
      ["hrms.assets", "hrms_admin", "I. Administration"],
      ["hrms.manage", "hrms_admin", "I. Administration"],
    ];

    for (const [code, expectedGroupKey, expectedGroupLabel] of expectedGroups) {
      expect(HRMS_PERMISSION_GROUP_MAP[code]).toBe(expectedGroupKey);
      expect(MODULE_NAMES[expectedGroupKey]).toBe(expectedGroupLabel);
      expect(friendlyPermissionLabel(code).length).toBeGreaterThan(3);
      expect(friendlyPermissionDescription(code).length).toBeGreaterThan(15);
    }

    // Verify deterministic A -> I group order in grouped navigation sections
    const samplePerms = expectedGroups.map(([code], idx) => ({
      id: `p-${idx}`,
      code,
      module: "hrms",
      description: friendlyPermissionDescription(code),
    }));
    const grouped = groupPermissionsByModule(samplePerms as any);
    const sections = groupPermissionsIntoNavSections(grouped);
    const hrmsSection = sections.find((s) => s.id === "hrms");
    expect(hrmsSection).toBeDefined();
    expect(hrmsSection!.moduleKeys).toEqual([
      "hrms_self_service",
      "hrms_attendance",
      "hrms_leave",
      "hrms_expenses",
      "hrms_payroll",
      "hrms_site_visits",
      "hrms_approvals",
      "hrms_setup",
      "hrms_admin",
    ]);

    // Search matches clear descriptions as well as labels/codes
    const regFiltered = filterNavPermissionSections(grouped, "regularization");
    expect(
      regFiltered.some((s) =>
        s.modules.some((m) => m.items.some((p) => p.code === "hrms.attendance.approve"))
      )
    ).toBe(true);
    const locFiltered = filterNavPermissionSections(grouped, "eligible office");
    expect(
      locFiltered.some((s) =>
        s.modules.some((m) => m.items.some((p) => p.code === "hrms.location_assignments.manage"))
      )
    ).toBe(true);
  });

  it("Auth.hasPermission keeps granular HRMS permissions explicit-only and honors assigned site visits + DENY", () => {
    Auth.updateProfile({
      id: "u1",
      username: "normal_emp",
      role: "user",
      permissions: ["hrms.view", "hrms.attendance.own_view"],
      hrms_has_assigned_site_visits: false,
    } as any);
    expect(Auth.hasPermission("hrms.attendance.approve")).toBe(false);
    expect(Auth.hasPermission("hrms.leave.approve")).toBe(false);
    expect(Auth.hasPermission("hrms.expenses.approve")).toBe(false);
    expect(Auth.hasPermission("hrms.payroll.approve")).toBe(false);
    expect(Auth.hasPermission("hrms.setup.view")).toBe(false);
    expect(Auth.hasPermission("hrms.setup.manage")).toBe(false);
    expect(Auth.hasPermission("hrms.site_visits")).toBe(false);

    // Assigned site visit makes Site Visits accessible
    Auth.updateProfile({
      id: "u2",
      username: "field_emp",
      role: "user",
      permissions: ["hrms.attendance.own_view"],
      hrms_has_assigned_site_visits: true,
    } as any);
    expect(Auth.hasPermission("hrms.site_visits")).toBe(true);
    expect(Auth.hasPermission("hrms.site_visits.manage")).toBe(false);

    // Explicit DENY overrides assigned site visits
    Auth.updateProfile({
      id: "u3",
      username: "denied_emp",
      role: "user",
      permissions: ["hrms.attendance.own_view", "deny:hrms.site_visits"],
      hrms_has_assigned_site_visits: true,
    } as any);
    expect(Auth.hasPermission("hrms.site_visits")).toBe(false);
  });
});

describe("HRMS Permission Redesign — Attendance Page Personas", () => {
  const mockAttendanceApis = (opts: { hasAssignedLocation: boolean }) => {
    const calledUrls: string[] = [];
    (apiModule.apiGet as any).mockImplementation((url: string) => {
      calledUrls.push(url);
      if (url.includes("/hrms/attendance/policy")) {
        return Promise.resolve({
          data: {
            id: "pol-1",
            shift_name: "General",
            shift_start_time: "09:30",
            shift_end_time: "18:30",
            geofence_radius_meters: 150,
            enable_early_exit: true,
            early_exit_buffer_minutes: 15,
          },
        });
      }
      if (url.includes("/hrms/attendance/permitted-offices")) {
        return Promise.resolve({
          data: opts.hasAssignedLocation
            ? [{ id: "loc-1", name: "Thane HQ", address: "Thane", latitude: 19.2, longitude: 72.95, radius_meters: 150 }]
            : [],
        });
      }
      if (url.includes("/hrms/attendance/today")) {
        return Promise.resolve({
          data: {
            attendance_date: "2026-12-05",
            punched_in: false,
            punched_out: false,
            status: "NOT_PUNCHED",
            punch_in: null,
            punch_out: null,
            total_hours: "0h 0m",
            working_minutes: 0,
            late_minutes: 0,
            early_exit_minutes: 0,
            is_irregular: false,
            regularization_status: "NONE",
            has_assigned_location: opts.hasAssignedLocation,
            assigned_office: opts.hasAssignedLocation
              ? { id: "loc-1", name: "Thane HQ", address: "Thane", latitude: 19.2, longitude: 72.95, radius_meters: 150 }
              : null,
            permitted_offices: opts.hasAssignedLocation
              ? [{ id: "loc-1", name: "Thane HQ", address: "Thane", latitude: 19.2, longitude: 72.95, radius_meters: 150 }]
              : [],
          },
        });
      }
      return Promise.resolve({ data: [] });
    });
    return calledUrls;
  };

  it("Normal employee sees ONLY View tab (no Approval, no Settings) and never fetches /regularizations", async () => {
    const calledUrls = mockAttendanceApis({ hasAssignedLocation: true });
    render(
      <MemoryRouter>
        <AttendancePage />
      </MemoryRouter>
    );

    await waitFor(() => expect(screen.getByRole("button", { name: /^View$/i })).toBeDefined());
    expect(screen.queryByRole("button", { name: /approval/i })).toBeNull();
    expect(screen.queryByRole("button", { name: /settings/i })).toBeNull();
    expect(calledUrls.some((u) => u.includes("/regularizations"))).toBe(false);
    expect(screen.queryByTestId("no-location-assigned-banner")).toBeNull();
  });

  it("Employee without assigned location sees No Office Location Assigned banner and NO Punch In button", async () => {
    mockAttendanceApis({ hasAssignedLocation: false });
    render(
      <MemoryRouter>
        <AttendancePage />
      </MemoryRouter>
    );

    const banner = await screen.findByTestId("no-location-assigned-banner");
    expect(banner.textContent).toContain("No Office Location Assigned");
    expect(screen.queryByRole("button", { name: /^Punch In$/i })).toBeNull();
    expect(screen.queryByRole("button", { name: /^Punch Out$/i })).toBeNull();
  });

  it("Authorized Attendance Approver sees View + Approval tabs (no Settings); Expense Approver sees ONLY View", async () => {
    mockAttendanceApis({ hasAssignedLocation: true });
    setMockPersona({ permissions: ["hrms.attendance.own_view", "hrms.attendance.approve"] });
    render(
      <MemoryRouter>
        <AttendancePage />
      </MemoryRouter>
    );

    await waitFor(() => expect(screen.getByRole("button", { name: /approval/i })).toBeDefined());
    expect(screen.queryByRole("button", { name: /settings/i })).toBeNull();

    cleanup();
    setMockPersona({ permissions: ["hrms.attendance.own_view", "hrms.expenses.approve"] });
    render(
      <MemoryRouter>
        <AttendancePage />
      </MemoryRouter>
    );

    await waitFor(() => expect(screen.getByRole("button", { name: /^View$/i })).toBeDefined());
    expect(screen.queryByRole("button", { name: /approval/i })).toBeNull();
    expect(screen.queryByRole("button", { name: /settings/i })).toBeNull();
  });
});

describe("HRMS Permission Redesign — Independent Leave, Expense, Payroll, Site Visit & Setup Personas", () => {
  it("LeavePage isolates normal employee, Leave Approver, Leave Configurator, and Expense Approver", async () => {
    (apiModule.apiGet as any).mockResolvedValue({ data: [] });

    // Expense Approver must NOT see Leave Approvals or Leave Config
    setMockPersona({ permissions: ["hrms.leave.own_view", "hrms.expenses.approve"] });
    render(
      <MemoryRouter>
        <LeavePage />
      </MemoryRouter>
    );
    expect(screen.getByRole("button", { name: /My Leaves/i })).toBeDefined();
    expect(screen.queryByRole("button", { name: /Leave Approvals/i })).toBeNull();
    expect(screen.queryByRole("button", { name: /Leave Types/i })).toBeNull();
    expect(screen.queryByRole("button", { name: /Holiday/i })).toBeNull();
    expect(screen.queryByRole("button", { name: /Leave Adjustment/i })).toBeNull();

    // Leave Approver sees My Leaves + Leave Approvals ONLY
    cleanup();
    setMockPersona({ permissions: ["hrms.leave.own_view", "hrms.leave.approve"] });
    render(
      <MemoryRouter>
        <LeavePage />
      </MemoryRouter>
    );
    expect(screen.getByRole("button", { name: /My Leaves/i })).toBeDefined();
    expect(screen.getByRole("button", { name: /Leave Approvals/i })).toBeDefined();
    expect(screen.queryByRole("button", { name: /Leave Types/i })).toBeNull();
    expect(screen.queryByRole("button", { name: /Holiday/i })).toBeNull();

    // Leave Configurator sees config tabs without Leave Approvals
    cleanup();
    setMockPersona({ permissions: ["hrms.leave.own_view", "hrms.leave.configure"] });
    render(
      <MemoryRouter>
        <LeavePage />
      </MemoryRouter>
    );
    expect(screen.queryByRole("button", { name: /Leave Approvals/i })).toBeNull();
    expect(screen.getByRole("button", { name: /Leave Types/i })).toBeDefined();
    expect(screen.getByRole("button", { name: /Holiday/i })).toBeDefined();
    expect(screen.getByRole("button", { name: /Leave Adjustment/i })).toBeDefined();
  });

  it("ExpensesPage grants Approvals tab ONLY to authorized Expense Approvers (not Leave Approvers)", async () => {
    (apiModule.apiGet as any).mockImplementation((url: string) => {
      if (url.includes("/summary")) {
        return Promise.resolve({
          data: {
            total_claims: 0,
            total_amount: 0,
            pending_count: 0,
            pending_amount: 0,
            approved_count: 0,
            approved_amount: 0,
            reimbursed_count: 0,
            reimbursed_amount: 0,
          },
        });
      }
      return Promise.resolve({ data: [] });
    });

    // Leave Approver must NOT see Expense Approvals tab
    setMockPersona({ permissions: ["hrms.expenses.own_view", "hrms.leave.approve"] });
    render(
      <MemoryRouter>
        <ExpensesPage />
      </MemoryRouter>
    );
    expect(screen.getByRole("button", { name: /My Expenses/i })).toBeDefined();
    expect(screen.queryByRole("button", { name: /^Approvals/i })).toBeNull();

    // Expense Approver DOES see Approvals tab
    cleanup();
    setMockPersona({ permissions: ["hrms.expenses.own_view", "hrms.expenses.approve"] });
    render(
      <MemoryRouter>
        <ExpensesPage />
      </MemoryRouter>
    );
    expect(screen.getByRole("button", { name: /My Expenses/i })).toBeDefined();
    expect(screen.getByRole("button", { name: /Approvals/i })).toBeDefined();
  });

  it("PayrollPage cleanly separates Normal Employee, Payroll Reviewer, Configurator, and Approver", async () => {
    (apiModule.apiGet as any).mockResolvedValue({ data: [] });

    // Normal employee sees My Approved Salary Slips only
    setMockPersona({ permissions: ["hrms.payroll.own_view"] });
    render(
      <MemoryRouter>
        <PayrollPage />
      </MemoryRouter>
    );
    expect(screen.getByText(/My Approved Salary Slips/i)).toBeDefined();
    expect(screen.queryByRole("button", { name: /1\. Setup/i })).toBeNull();
    expect(screen.queryByRole("button", { name: /2\. Salary/i })).toBeNull();
    expect(screen.queryByRole("button", { name: /3\. Monthly Payroll/i })).toBeNull();

    // Payroll Reviewer sees Monthly Payroll ONLY (no Setup / Salary config tabs)
    cleanup();
    setMockPersona({ permissions: ["hrms.payroll.own_view", "hrms.payroll.review"] });
    render(
      <MemoryRouter>
        <PayrollPage />
      </MemoryRouter>
    );
    expect(screen.getByRole("button", { name: /3\. Monthly Payroll/i })).toBeDefined();
    expect(screen.queryByRole("button", { name: /1\. Setup/i })).toBeNull();
    expect(screen.queryByRole("button", { name: /2\. Salary/i })).toBeNull();

    // Payroll Approver sees Monthly Payroll ONLY (no Setup / Salary config tabs)
    cleanup();
    setMockPersona({ permissions: ["hrms.payroll.own_view", "hrms.payroll.approve"] });
    render(
      <MemoryRouter>
        <PayrollPage />
      </MemoryRouter>
    );
    expect(screen.getByRole("button", { name: /3\. Monthly Payroll/i })).toBeDefined();
    expect(screen.queryByRole("button", { name: /1\. Setup/i })).toBeNull();
    expect(screen.queryByRole("button", { name: /2\. Salary/i })).toBeNull();

    // Payroll Configurator sees Setup + Salary + Monthly Payroll
    cleanup();
    setMockPersona({ permissions: ["hrms.payroll.own_view", "hrms.payroll.configure"] });
    render(
      <MemoryRouter>
        <PayrollPage />
      </MemoryRouter>
    );
    expect(screen.getByRole("button", { name: /1\. Setup/i })).toBeDefined();
    expect(screen.getByRole("button", { name: /2\. Salary/i })).toBeDefined();
    expect(screen.getByRole("button", { name: /3\. Monthly Payroll/i })).toBeDefined();
  });

  it("SiteVisitPage allows assigned employee to view own visits & tracking records without admin controls", async () => {
    (apiModule.apiGet as any).mockResolvedValue({ data: [] });

    // Assigned employee (even with manager-like role substring e.g. sales_manager must NOT escalate!)
    setMockPersona({
      role: "sales_manager",
      permissions: ["hrms.attendance.own_view", "hrms.approve"],
      hrms_has_assigned_site_visits: true,
    });
    render(
      <MemoryRouter>
        <SiteVisitPage />
      </MemoryRouter>
    );
    expect(screen.queryByRole("button", { name: /\+ Schedule Site Visit/i })).toBeNull();

    // Switch to Live Tracking tab -> assigned employee sees own tracking records section
    fireEvent.click(screen.getByRole("button", { name: /Live Tracking/i }));
    expect(await screen.findByText(/My Visit Tracking Records/i)).toBeDefined();

    // Site Visit Manager sees Schedule Site Visit button
    cleanup();
    setMockPersona({ permissions: ["hrms.site_visits.manage"] });
    render(
      <MemoryRouter>
        <SiteVisitPage />
      </MemoryRouter>
    );
    expect(screen.getByRole("button", { name: /\+ Schedule Site Visit/i })).toBeDefined();
  });

  it("SetupPage separates View-Only Setup, Location-Assignments-Only, and No-Access users cleanly", async () => {
    const calledUrls: string[] = [];
    (apiModule.apiGet as any).mockImplementation((url: string) => {
      calledUrls.push(url);
      return Promise.resolve({ data: [] });
    });

    // 1. Setup Viewer (hrms.setup.view): sees read-only banner and tabs, NO + Add Leave Type button
    setMockPersona({ permissions: ["hrms.setup.view"] });
    render(
      <MemoryRouter>
        <SetupPage />
      </MemoryRouter>
    );
    expect(screen.getByTestId("setup-readonly-banner")).toBeDefined();
    expect(screen.getByRole("button", { name: /Leave Types/i })).toBeDefined();
    expect(screen.queryByRole("button", { name: /\+ Add Leave Type/i })).toBeNull();

    // 2. Location Assignments Only: auto-switches to Employee Location Assignment, zero leave-type fetch
    cleanup();
    calledUrls.length = 0;
    setMockPersona({ permissions: ["hrms.location_assignments.manage"] });
    render(
      <MemoryRouter>
        <SetupPage />
      </MemoryRouter>
    );
    await waitFor(() =>
      expect(screen.getByRole("button", { name: /Employee Location Assignment/i })).toBeDefined()
    );
    expect(screen.queryByRole("button", { name: /Leave Types/i })).toBeNull();
    expect(screen.queryByRole("button", { name: /Expense Settings/i })).toBeNull();
    expect(calledUrls.some((u) => u.includes("/hrms/setup/leave-types"))).toBe(false);

    // 3. Normal Employee with no setup perms: sees restricted message and zero setup API calls
    cleanup();
    calledUrls.length = 0;
    setMockPersona({ permissions: ["hrms.attendance.own_view"] });
    render(
      <MemoryRouter>
        <SetupPage />
      </MemoryRouter>
    );
    expect(screen.getByTestId("setup-no-access-card")).toBeDefined();
    expect(calledUrls).toHaveLength(0);
  });
});
