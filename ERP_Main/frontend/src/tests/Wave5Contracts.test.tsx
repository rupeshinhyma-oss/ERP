import { describe, it, expect, vi, beforeEach } from "vitest";
import { render, screen, fireEvent, waitFor } from "@testing-library/react";
import { MemoryRouter, Route, Routes } from "react-router-dom";
import { ErpRegistry } from "@/pages/ErpRegistry";
import { ErpDetail } from "@/pages/ErpDetail";
import { SettingsHub } from "@/pages/SettingsHub";
import { Modal } from "@/components/ui";

const mockApiGet = vi.fn();

vi.mock("@/lib/api", () => ({
  apiGet: (...args: unknown[]) => mockApiGet(...args),
  apiPost: vi.fn(),
  apiPatch: vi.fn(),
  apiDelete: vi.fn(),
  ApiError: class extends Error {},
  setUnauthorizedHandler: vi.fn(),
}));

vi.mock("@/lib/toast", () => ({
  useToast: () => vi.fn(),
}));

vi.mock("@/lib/session", () => ({
  useGlobalSession: () => ({
    userType: "platform_admin",
    role: "SUPER_ADMIN",
    isSuperAdmin: true,
    memberships: [],
    loading: false,
    user: { id: "1", email: "admin@test.com", display_name: "Admin" },
    hasPermission: () => true,
    logout: vi.fn(),
    refresh: vi.fn(),
  }),
}));

vi.mock("@/components/AppShell", () => ({
  AppShell: ({ children, actions, pageTitle }: any) => (
    <div>
      <h1>{pageTitle}</h1>
      <div data-testid="actions">{actions}</div>
      {children}
    </div>
  ),
}));

describe("Wave 5 Frontend Contracts (AUD-009 & AUD-011)", () => {
  beforeEach(() => {
    mockApiGet.mockReset();
  });

  it("AUD-011: ErpRegistry handles missing erp_key (uses key fallback) and searching 'zzz' does not crash", async () => {
    mockApiGet.mockResolvedValue([
      {
        id: "erp-1",
        key: "inhyma",
        name: "Inhyma ERP",
        status: "ACTIVE",
        version: "1.0.0",
        base_url: "http://localhost:5174",
        capabilities: [],
        created_at: "2026-01-01T00:00:00Z",
      },
    ]);

    render(
      <MemoryRouter>
        <ErpRegistry />
      </MemoryRouter>
    );

    await waitFor(() => expect(screen.getByText("Inhyma ERP")).toBeTruthy());
    const searchInput = screen.getByPlaceholderText(/Search ERPs/i);
    fireEvent.change(searchInput, { target: { value: "zzz" } });
    expect(screen.getByText("No ERP instances found")).toBeTruthy();
  });

  it("AUD-011: ErpDetail Back to Registry link points to /erps/registry", async () => {
    mockApiGet.mockImplementation((path: string) => {
      if (path.endsWith("/members")) return Promise.resolve([]);
      return Promise.resolve({
        id: "erp-1",
        key: "yinglima",
        name: "Yinglima ERP",
        status: "ACTIVE",
        version: "1.0.0",
        base_url: "http://localhost:5173",
        capabilities: [],
        created_at: "2026-01-01T00:00:00Z",
      });
    });

    render(
      <MemoryRouter initialEntries={["/erps/erp-1"]}>
        <Routes>
          <Route path="/erps/:id" element={<ErpDetail />} />
        </Routes>
      </MemoryRouter>
    );

    await waitFor(() => expect(screen.getByText(/Back to Registry/i)).toBeTruthy());
    const backLink = screen.getByText(/Back to Registry/i).closest("a");
    expect(backLink?.getAttribute("href")).toBe("/erps/registry");
  });

  it("AUD-009: SettingsHub displays live read-only settings from /global/settings with no fake Save button", async () => {
    mockApiGet.mockResolvedValue({
      app_name: "ERP_Main - Global Control Plane",
      app_version: "0.1.0",
      environment: "production",
      federation_issuer: "https://erp.example.com",
      platform_access_token_expire_minutes: 30,
      global_access_token_expire_minutes: 30,
      ecosystem_session_revalidate_ttl_seconds: 10,
      global_self_registration_enabled: false,
      cors_allowed_origins: ["https://erp.example.com"],
      read_only: true,
    });

    render(
      <MemoryRouter>
        <SettingsHub />
      </MemoryRouter>
    );

    await waitFor(() => expect(screen.getByText("ERP_Main - Global Control Plane")).toBeTruthy());
    expect(screen.getByText(/Read-Only/i)).toBeTruthy();
    expect(screen.queryByRole("button", { name: /Save Changes/i })).toBeNull();
  });

  it("AUD-014a: Modal dismisses cleanly when pressing Escape key", () => {
    const onClose = vi.fn();
    render(
      <Modal open={true} onClose={onClose} title="Create Global User">
        <div>Form Body</div>
      </Modal>
    );
    expect(screen.getByText("Create Global User")).toBeTruthy();
    fireEvent.keyDown(window, { key: "Escape" });
    expect(onClose).toHaveBeenCalledTimes(1);
  });
});
