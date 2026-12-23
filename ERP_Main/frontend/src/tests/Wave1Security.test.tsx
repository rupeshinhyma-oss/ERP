import { describe, it, expect, beforeEach, vi } from "vitest";
import { render, screen } from "@testing-library/react";
import { MemoryRouter } from "react-router-dom";
import { Auth } from "../lib/auth";
import { apiGet, setUnauthorizedHandler } from "../lib/api";
import { GlobalSessionProvider, useGlobalSession } from "../lib/session";
import {
  createSsoHandoverUrl,
  hasSsoHandoverInLocation,
  processIncomingSsoHandover,
  resetIncomingSsoHandoverForTests,
} from "../lib/ssoBridge";
import * as apiModule from "../lib/api";
import globalUsersSource from "../pages/GlobalUsers.tsx?raw";

function SuperAdminProbe() {
  const { isSuperAdmin } = useGlobalSession();
  return <div data-testid="is-super-admin">{isSuperAdmin ? "yes" : "no"}</div>;
}

describe("Wave 1A Frontend Security Remediations (AUD-001, AUD-002, AUD-010)", () => {
  beforeEach(() => {
    localStorage.clear();
    sessionStorage.clear();
    Auth.clear();
    setUnauthorizedHandler(null);
    resetIncomingSsoHandoverForTests();
    window.history.pushState({}, "", "/login");
    vi.restoreAllMocks();
  });

  it("AUD-001: GlobalUsers page does not contain hardcoded default passwords or plaintext reveal UI", () => {
    expect(globalUsersSource).not.toContain("ChangeMe!12345");
    expect(globalUsersSource).not.toContain("default_password");
    expect(globalUsersSource).not.toContain("showDrawerPassword");
  });

  it("AUD-002: PLATFORM_ADMIN is NOT treated as SUPER_ADMIN in GlobalSessionProvider", () => {
    Auth.setSession(
      "platform-admin-token",
      {
        id: "pa-1",
        email: "ops@platform.local",
        display_name: "Ops Admin",
        role: "PLATFORM_ADMIN",
        is_active: true,
        created_at: new Date().toISOString(),
      },
      "platform_admin"
    );

    render(
      <MemoryRouter>
        <GlobalSessionProvider>
          <SuperAdminProbe />
        </GlobalSessionProvider>
      </MemoryRouter>
    );

    expect(screen.getByTestId("is-super-admin").textContent).toBe("no");
    expect(Auth.isSuperAdmin()).toBe(false);
  });

  it("AUD-010: Auth.isExpired honors past and future expiresAt timestamps", () => {
    Auth.setSession(
      "tok-past",
      { id: "u1", display_name: "U", primary_email: "u@x.com", status: "ACTIVE" },
      "global_user",
      new Date(Date.now() - 60_000).toISOString()
    );
    expect(Auth.isExpired()).toBe(true);

    Auth.setSession(
      "tok-future",
      { id: "u1", display_name: "U", primary_email: "u@x.com", status: "ACTIVE" },
      "global_user",
      new Date(Date.now() + 3_600_000).toISOString()
    );
    expect(Auth.isExpired()).toBe(false);
  });

  it("AUD-010: 401 response on protected endpoint clears local session and triggers unauthorized handler", async () => {
    Auth.setSession(
      "revoked-token",
      { id: "u1", display_name: "U", primary_email: "u@x.com", status: "ACTIVE" },
      "global_user"
    );
    const onUnauth = vi.fn();
    setUnauthorizedHandler(onUnauth);
    // The request is refused AND the server refuses to renew the token (session revoked): sign out.
    vi.spyOn(globalThis, "fetch").mockImplementation(async () =>
      new Response(JSON.stringify({ detail: "Token revoked" }), {
        status: 401,
        headers: { "Content-Type": "application/json" },
      })
    );

    await expect(apiGet("/global/users")).rejects.toThrow();
    expect(Auth.isLoggedIn()).toBe(false);
    expect(onUnauth).toHaveBeenCalledTimes(1);
  });

  it("AUD-010: createSsoHandoverUrl places sso_handover in URL hash fragment instead of query string", () => {
    Auth.setSession(
      "tok",
      { id: "u1", display_name: "U", primary_email: "u@x.com", status: "ACTIVE" },
      "global_user",
      undefined,
      "sess-hash-123"
    );
    const built = createSsoHandoverUrl("http://localhost:5174/dashboard");
    const parsed = new URL(built);
    expect(parsed.searchParams.get("sso_handover")).toBeNull();
    const hashParams = new URLSearchParams(parsed.hash.replace(/^#/, ""));
    const raw = hashParams.get("sso_handover");
    expect(raw).toBeTruthy();
    const payload = JSON.parse(atob(raw!));
    expect(payload.session_id).toBe("sess-hash-123");
  });

  it("AUD-010: processIncomingSsoHandover consumes and cleans #sso_handover hash fragment", async () => {
    const ticket = btoa(
      JSON.stringify({
        sig: "ihm_erp_sso_v1",
        ts: Date.now(),
        session_id: "HASH-SESS-1",
        email: "u@x.com",
        user: "U",
        role: "global_user",
        allowed_erps: ["*"],
      })
    );
    window.history.pushState({}, "", `/login#sso_handover=${encodeURIComponent(ticket)}`);
    expect(hasSsoHandoverInLocation()).toBe(true);

    vi.spyOn(apiModule, "apiPost").mockResolvedValue({
      data: {
        principal_type: "global_user",
        access_token: "A-HASH-SESS-1",
        expires_at: "2099-01-01T00:00:00Z",
        session: {
          email: "u@x.com",
          display_name: "U",
          role: "global_user",
          user_type: "global_user",
          allowed_erps: ["*"],
        },
      },
    } as never);

    expect(await processIncomingSsoHandover()).toBe("logged-in");
    expect(Auth.getSessionId()).toBe("HASH-SESS-1");
    expect(window.location.hash).not.toContain("sso_handover");
  });
});
