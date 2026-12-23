import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { MemoryRouter } from "react-router-dom";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { PositionsPage } from "../org/Positions";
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
      profile: { id: "u-pos", username: "pos_user", display_name: "Pos User" },
    }),
    useModalHistorySync: vi.fn(),
    usePendingGuard: () => ({ isPending: () => false, guard: (fn: any) => fn }),
  };
});

const SAMPLE_POSITIONS = [
  {
    id: "pos-1",
    name: "Sales Executive",
    code: "SE",
    description: "Sales",
    status: "ACTIVE",
    employee_count: 0,
  },
];

describe("PositionsPage 7-permission RBAC & friendly labels", () => {
  beforeEach(() => {
    mockPermissions = [];
    vi.spyOn(api, "apiGet").mockImplementation(async (url: string) => {
      if (url.startsWith("/positions")) {
        return {
          data: SAMPLE_POSITIONS,
          meta: { pagination: { page: 1, page_size: 50, total_records: 1, total_pages: 1 } },
        } as any;
      }
      return { data: [] } as any;
    });
  });

  afterEach(() => {
    cleanup();
    vi.restoreAllMocks();
  });

  it("maps only the 7 approved Position labels and deprecates position.update/position.delete", () => {
    expect(DEPRECATED_PERMISSION_CODES.has("position.update")).toBe(true);
    expect(DEPRECATED_PERMISSION_CODES.has("position.delete")).toBe(true);
    expect(friendlyPermissionLabel("position.view")).toBe("View");
    expect(friendlyPermissionLabel("position.create")).toBe("Add New");
    expect(friendlyPermissionLabel("position.import")).toBe("Import + Sample");
    expect(friendlyPermissionLabel("position.export")).toBe("Export");
    expect(friendlyPermissionLabel("position.bulk_action")).toBe("Bulk Actions");
    expect(friendlyPermissionLabel("position.action")).toBe("Actions");
    expect(friendlyPermissionLabel("position.manage")).toBe("Manage All");
  });

  it("hides Add New, Imp/Exp, Bulk Actions, checkboxes, and Edit/Delete when only position.view is granted", async () => {
    mockPermissions = ["position.view"];
    render(
      <MemoryRouter>
        <PositionsPage />
      </MemoryRouter>
    );

    await waitFor(() => expect(screen.getByText("Sales Executive")).toBeTruthy());
    expect(screen.queryByRole("button", { name: /\+ ADD NEW/i })).toBeNull();
    expect(screen.queryByText(/Imp \/ Exp/i)).toBeNull();
    expect(screen.queryByText(/Bulk Actions/i)).toBeNull();
    expect(screen.queryByTitle("Edit")).toBeNull();
    expect(screen.queryByTitle("Delete")).toBeNull();
  });

  it("shows Edit and Delete buttons when position.action is granted", async () => {
    mockPermissions = ["position.view", "position.action"];
    render(
      <MemoryRouter>
        <PositionsPage />
      </MemoryRouter>
    );

    await waitFor(() => expect(screen.getByText("Sales Executive")).toBeTruthy());
    expect(screen.getByTitle("Edit")).toBeTruthy();
    expect(screen.getByTitle("Delete")).toBeTruthy();
    expect(screen.queryByRole("button", { name: /\+ ADD NEW/i })).toBeNull();
    expect(screen.queryByText(/Imp \/ Exp/i)).toBeNull();
    expect(screen.queryByText(/Bulk Actions/i)).toBeNull();
  });

  it("shows Bulk Actions (with Bulk Activate, Bulk Inactive, Bulk Delete) when position.bulk_action is granted without position.action", async () => {
    mockPermissions = ["position.view", "position.bulk_action"];
    render(
      <MemoryRouter>
        <PositionsPage />
      </MemoryRouter>
    );

    await waitFor(() => expect(screen.getByText("Sales Executive")).toBeTruthy());
    expect(screen.queryByRole("button", { name: /\+ ADD NEW/i })).toBeNull();
    expect(screen.queryByText(/Imp \/ Exp/i)).toBeNull();
    expect(screen.queryByTitle("Edit")).toBeNull();
    expect(screen.queryByTitle("Delete")).toBeNull();

    const checkboxes = screen.getAllByRole("checkbox");
    expect(checkboxes.length).toBeGreaterThanOrEqual(2);
    fireEvent.click(checkboxes[1]);
    fireEvent.click(screen.getByRole("button", { name: /Bulk Actions/i }));
    expect(screen.getByText(/Bulk Activate \(1\)/i)).toBeTruthy();
    expect(screen.getByText(/Bulk Inactive \(1\)/i)).toBeTruthy();
    expect(screen.getByText(/Bulk Delete \(1\)/i)).toBeTruthy();
  });

  it("shows Import (Sample + Import) and Export independently when position.import or position.export is granted", async () => {
    mockPermissions = ["position.view", "position.import"];
    const { unmount } = render(
      <MemoryRouter>
        <PositionsPage />
      </MemoryRouter>
    );
    await waitFor(() => expect(screen.getByText("Sales Executive")).toBeTruthy());
    fireEvent.click(screen.getByRole("button", { name: /^Import$/i }));
    expect(screen.getByRole("menuitem", { name: "SAMPLE FILE" })).toBeTruthy();
    expect(screen.getByRole("menuitem", { name: "IMPORT" })).toBeTruthy();
    expect(screen.queryByRole("menuitem", { name: "EXPORT" })).toBeNull();
    unmount();

    mockPermissions = ["position.view", "position.export"];
    render(
      <MemoryRouter>
        <PositionsPage />
      </MemoryRouter>
    );
    await waitFor(() => expect(screen.getByText("Sales Executive")).toBeTruthy());
    fireEvent.click(screen.getByRole("button", { name: /^Export$/i }));
    expect(screen.getByRole("menuitem", { name: "EXPORT" })).toBeTruthy();
    expect(screen.queryByRole("menuitem", { name: "SAMPLE FILE" })).toBeNull();
    expect(screen.queryByRole("menuitem", { name: "IMPORT" })).toBeNull();
  });

  it("shows Add New, Imp/Exp, Bulk Actions, and Actions independently and via position.manage", async () => {
    mockPermissions = ["position.manage"];
    render(
      <MemoryRouter>
        <PositionsPage />
      </MemoryRouter>
    );

    await waitFor(() => expect(screen.getByText("Sales Executive")).toBeTruthy());
    expect(screen.getByRole("button", { name: /\+ ADD NEW/i })).toBeTruthy();
    expect(screen.getByText(/Imp \/ Exp/i)).toBeTruthy();
    expect(screen.getByText(/Bulk Actions/i)).toBeTruthy();
    expect(screen.getByTitle("Edit")).toBeTruthy();
    expect(screen.getByTitle("Delete")).toBeTruthy();
  });
});
