import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { MemoryRouter } from "react-router-dom";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { StatesPage } from "../masters/States";
import { invalidateLookupCache } from "@/lib/lookups";
import { friendlyPermissionLabel } from "@/lib/permissionLabels";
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
      profile: { id: "u-state", username: "state_user", display_name: "State User" },
    }),
    useModalHistorySync: vi.fn(),
    usePendingGuard: () => ({ isPending: () => false, guard: (fn: any) => fn }),
  };
});

const SAMPLE_STATES = [
  { id: "st-1", country_id: "c-in", name: "Gujarat", code: "GJ", status: "active" },
];

describe("StatesPage 8-permission RBAC & friendly labels", () => {
  beforeEach(() => {
    invalidateLookupCache();
    mockPermissions = [];
    vi.spyOn(api, "apiGet").mockImplementation(async (url: string) => {
      if (url.startsWith("/masters/countries/lookup")) {
        return { data: [{ id: "c-in", name: "India" }] } as any;
      }
      if (url.startsWith("/masters/states")) {
        return {
          data: SAMPLE_STATES,
          meta: { pagination: { page: 1, page_size: 50, total_records: 1, total_pages: 1 } },
        } as any;
      }
      return { data: [] } as any;
    });
  });

  afterEach(() => {
    cleanup();
    vi.restoreAllMocks();
    invalidateLookupCache();
  });

  it("maps the 8 State permission labels properly", () => {
    expect(friendlyPermissionLabel("state.view")).toBe("View");
    expect(friendlyPermissionLabel("state.manage")).toBe("Manage All");
    expect(friendlyPermissionLabel("state.create")).toBe("Add New");
    expect(friendlyPermissionLabel("state.import")).toBe("Import + Sample");
    expect(friendlyPermissionLabel("state.export")).toBe("Export");
    expect(friendlyPermissionLabel("state.bulk_action")).toBe("Bulk Actions");
    expect(friendlyPermissionLabel("state.update")).toBe("Edit");
    expect(friendlyPermissionLabel("state.delete")).toBe("Delete");
  });

  it("hides Add New, Imp/Exp, Bulk Actions, checkboxes, Edit, and Delete when only state.view is granted", async () => {
    mockPermissions = ["state.view"];
    render(
      <MemoryRouter>
        <StatesPage />
      </MemoryRouter>
    );

    await waitFor(() => expect(screen.getByText("Gujarat")).toBeTruthy());
    await waitFor(() => expect(screen.getAllByText("India").length).toBeGreaterThanOrEqual(1));
    expect(screen.queryByRole("button", { name: /\+ ADD NEW/i })).toBeNull();
    expect(screen.queryByText(/Imp \/ Exp|^Import$|^Export$/i)).toBeNull();
    expect(screen.queryByText(/Bulk Actions/i)).toBeNull();
    expect(screen.queryByTitle("Edit")).toBeNull();
    expect(screen.queryByTitle("Delete")).toBeNull();
    expect(screen.queryByRole("checkbox")).toBeNull();
  });

  it("shows Add New, Import + Sample, Export, Bulk Actions, Edit, and Delete independently", async () => {
    mockPermissions = ["state.view", "state.create", "state.bulk_action"];
    const { unmount } = render(
      <MemoryRouter>
        <StatesPage />
      </MemoryRouter>
    );

    await waitFor(() => {
      expect(screen.getByText("Gujarat")).toBeTruthy();
      expect(screen.getAllByText("India").length).toBeGreaterThanOrEqual(1);
    });
    const checkboxes = await waitFor(() => {
      const boxes = screen.getAllByRole("checkbox") as HTMLInputElement[];
      expect(boxes.length).toBeGreaterThanOrEqual(2);
      return boxes;
    });
    expect(screen.getByRole("button", { name: /\+ ADD NEW/i })).toBeTruthy();
    fireEvent.click(checkboxes[1]);
    fireEvent.click(screen.getByRole("button", { name: /Bulk Actions/i }));
    expect(screen.getByText(/Bulk Activate \(1\)/i)).toBeTruthy();
    expect(screen.getByText(/Bulk Inactive \(1\)/i)).toBeTruthy();
    expect(screen.queryByText(/Bulk Delete/i)).toBeNull();
    expect(screen.queryByTitle("Edit")).toBeNull();
    expect(screen.queryByTitle("Delete")).toBeNull();
    unmount();

    mockPermissions = ["state.view", "state.import"];
    const u2 = render(
      <MemoryRouter>
        <StatesPage />
      </MemoryRouter>
    );
    await waitFor(() => expect(screen.getByText("Gujarat")).toBeTruthy());
    fireEvent.click(screen.getByRole("button", { name: /^Import$/i }));
    expect(screen.getByRole("menuitem", { name: "SAMPLE FILE" })).toBeTruthy();
    expect(screen.getByRole("menuitem", { name: "IMPORT" })).toBeTruthy();
    expect(screen.queryByRole("menuitem", { name: "EXPORT" })).toBeNull();
    u2.unmount();

    mockPermissions = ["state.view", "state.export"];
    const u3 = render(
      <MemoryRouter>
        <StatesPage />
      </MemoryRouter>
    );
    await waitFor(() => expect(screen.getByText("Gujarat")).toBeTruthy());
    fireEvent.click(screen.getByRole("button", { name: /^Export$/i }));
    expect(screen.getByRole("menuitem", { name: "EXPORT" })).toBeTruthy();
    expect(screen.queryByRole("menuitem", { name: "SAMPLE FILE" })).toBeNull();
    u3.unmount();

    mockPermissions = ["state.view", "state.update"];
    const u4 = render(
      <MemoryRouter>
        <StatesPage />
      </MemoryRouter>
    );
    await waitFor(() => expect(screen.getByTitle("Edit")).toBeTruthy());
    expect(screen.queryByTitle("Delete")).toBeNull();
    u4.unmount();

    mockPermissions = ["state.view", "state.delete"];
    render(
      <MemoryRouter>
        <StatesPage />
      </MemoryRouter>
    );
    await waitFor(() => expect(screen.getByTitle("Delete")).toBeTruthy());
    expect(screen.queryByTitle("Edit")).toBeNull();
  });

  it("unlocks all State controls when state.manage is granted", async () => {
    mockPermissions = ["state.manage"];
    render(
      <MemoryRouter>
        <StatesPage />
      </MemoryRouter>
    );

    await waitFor(() => {
      expect(screen.getByText("Gujarat")).toBeTruthy();
      expect(screen.getByTitle("Edit")).toBeTruthy();
      expect(screen.getByTitle("Delete")).toBeTruthy();
    });
    expect(screen.getByRole("button", { name: /\+ ADD NEW/i })).toBeTruthy();
    expect(screen.getByText(/Imp \/ Exp/i)).toBeTruthy();
    expect(screen.getByText(/Bulk Actions/i)).toBeTruthy();
  });
});
