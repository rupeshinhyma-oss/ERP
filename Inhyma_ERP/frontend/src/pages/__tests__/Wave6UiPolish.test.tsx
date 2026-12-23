import { describe, it, expect, vi, beforeEach, afterEach } from "vitest";
import { render, screen, fireEvent, waitFor, cleanup } from "@testing-library/react";
import { BrowserRouter } from "react-router-dom";
import { CrmLeadsPage } from "../crm/CrmLeadsPage";
import * as apiModule from "@/lib/api";
import { Auth } from "@/lib/auth";
import {
  isLocalStandaloneSessionId,
  verifyCentralEcosystemSession,
} from "@/lib/ecosystemSession";

vi.mock("@/components/AppShell", () => ({
  AppShell: ({ children, activeKey }: { children: React.ReactNode; activeKey: string }) => (
    <div data-testid="app-shell" data-active-key={activeKey}>
      {children}
    </div>
  ),
}));

const mockToast = vi.fn();
vi.mock("@/lib/toast", () => ({
  useToast: () => mockToast,
}));

describe("Wave 4 & 6 Inhyma Frontend Remediations (AUD-024 & AUD-032a)", () => {
  beforeEach(() => {
    vi.restoreAllMocks();
    cleanup();
  });

  afterEach(() => {
    vi.restoreAllMocks();
    cleanup();
  });

  it("AUD-032a: CrmLeadsPage renders a single '+ Add Lead' CTA and dismisses Create Lead modal on Escape", async () => {
    vi.spyOn(Auth, "hasPermission").mockReturnValue(true);
    vi.spyOn(Auth, "isSuperAdmin").mockReturnValue(true);
    vi.spyOn(Auth, "getProfile").mockReturnValue({
      id: "admin-1",
      username: "admin",
      roles: ["super_admin"],
    } as any);

    vi.spyOn(apiModule, "apiGet").mockImplementation(async (url: string) => {
      if (url.includes("/api/v1/crm/pipelines/p1")) {
        return {
          data: {
            id: "p1",
            name: "Default",
            stages: [
              { id: "st-1", pipeline_id: "p1", name: "New", stage_order: 1, stage_type: "open", is_initial: true, is_active: true },
            ],
          },
        };
      }
      if (url.includes("/api/v1/crm/pipelines")) {
        return { data: [{ id: "p1", name: "Default" }] };
      }
      if (url.includes("salespeople")) {
        return { data: [] };
      }
      if (url.includes("/api/v1/crm/leads")) {
        return { data: { items: [], total: 0, page: 1, page_size: 25, total_pages: 1 } };
      }
      return { data: {} };
    });

    render(
      <BrowserRouter>
        <CrmLeadsPage />
      </BrowserRouter>
    );

    await waitFor(() => {
      expect(apiModule.apiGet).toHaveBeenCalledWith(expect.stringContaining("/api/v1/crm/pipelines"));
    });

    const addButtons = screen.getAllByRole("button", { name: /\+ Add Lead/i });
    expect(addButtons.length).toBe(1);

    fireEvent.click(addButtons[0]);
    expect(await screen.findByRole("dialog")).toBeTruthy();

    fireEvent.keyDown(window, { key: "Escape" });
    await waitFor(() => expect(screen.queryByRole("dialog")).toBeNull());
  });

  it("AUD-024: local standalone session skips central polling and terminal 401 halts repeat retries", async () => {
    expect(isLocalStandaloneSessionId("ihm-sess-abc123")).toBe(true);
    expect(isLocalStandaloneSessionId("local-123")).toBe(true);

    const fetchSpy = vi.spyOn(globalThis, "fetch").mockResolvedValue({
      ok: false,
      status: 401,
      json: async () => ({ detail: "Unauthorized" }),
    } as Response);

    const localRes = await verifyCentralEcosystemSession("ihm-sess-standalone-1");
    expect(localRes.active).toBe(true);
    expect(fetchSpy).not.toHaveBeenCalled();

    const first = await verifyCentralEcosystemSession("central-dead-999");
    expect(first.active).toBe(true);
    expect(first.revoked).toBe(false);
    expect(fetchSpy).toHaveBeenCalledTimes(1);

    // Second call for same dead session must NOT hit network again
    const second = await verifyCentralEcosystemSession("central-dead-999");
    expect(second.active).toBe(true);
    expect(second.revoked).toBe(false);
    expect(fetchSpy).toHaveBeenCalledTimes(1);
  });
});
