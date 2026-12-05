import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import {
  bindCentralSessionWithExchangeCode,
  getEcosystemCookie,
  resetEcosystemSessionCachesForTests,
  verifyCentralEcosystemSession,
} from "../ecosystemSession";
import { rememberSignOutReason } from "../api";

const CENTRAL = "http://127.0.0.1:8000/api/v1/global/ecosystem-session";
const SID = "6df0cd40-9908-4657-8d9d-1a4598b6efcb";
const session = { session_id: SID, email: "admin@example.com", display_name: "Admin", role: "super_admin", user_type: "platform_admin", allowed_erps: ["*"] };
const json = (status: number, body: unknown) => new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json" } });

describe("central session: bind the browser after a direct sign-in, no 401 storm", () => {
  beforeEach(() => {
    localStorage.clear();
    sessionStorage.clear();
    document.cookie = "ihm_ecosystem_session=; path=/; max-age=0";
    resetEcosystemSessionCachesForTests();
    vi.stubEnv("VITE_CENTRAL_AUTH_API", CENTRAL);
  });
  afterEach(() => {
    vi.unstubAllEnvs();
    vi.restoreAllMocks();
  });

  it("binds with the single-use exchange code (bind_only), never a password", async () => {
    const fetchSpy = vi.spyOn(globalThis, "fetch").mockResolvedValue(json(200, { success: true, data: { session } }));
    const bound = await bindCentralSessionWithExchangeCode({ session_id: SID, email: "admin@example.com", exchange_code: "code-1" });
    expect(bound?.session_id).toBe(SID);
    const [url, init] = fetchSpy.mock.calls[0] as [string, RequestInit];
    expect(url).toBe(`${CENTRAL}/exchange`);
    expect(init.credentials).toBe("include");
    const sent = JSON.parse(String(init.body));
    expect(sent).toEqual({ session_id: SID, email: "admin@example.com", exchange_code: "code-1", bind_only: true });
    expect(sent.password).toBeUndefined();
    expect(getEcosystemCookie()?.email).toBe("admin@example.com");
  });

  it("returns null (so the login falls back) when ERP_Main refuses the code", async () => {
    vi.spyOn(globalThis, "fetch").mockResolvedValue(json(401, { detail: "used" }));
    expect(await bindCentralSessionWithExchangeCode({ session_id: SID, email: "a@b.c", exchange_code: "x" })).toBeNull();
  });

  it("simultaneous checks of one session share ONE request, and a refusal is not repeated", async () => {
    let release: (r: Response) => void = () => {};
    const fetchSpy = vi.spyOn(globalThis, "fetch").mockImplementation(() => new Promise<Response>((r) => { release = r; }));
    const checks = [verifyCentralEcosystemSession(SID), verifyCentralEcosystemSession(SID), verifyCentralEcosystemSession(SID)];
    release(json(401, { detail: "Authentication is required" }));
    const results = await Promise.all(checks);
    expect(fetchSpy).toHaveBeenCalledTimes(1);
    expect(results.every((r) => r.active === true)).toBe(true);
    await verifyCentralEcosystemSession(SID);
    expect(fetchSpy).toHaveBeenCalledTimes(1);
  });

  it("a forced sign-out tells the login page why", () => {
    rememberSignOutReason("This session was signed out. Please log in again.");
    expect(sessionStorage.getItem("ihm_login_notice")).toBe("This session was signed out. Please log in again.");
    rememberSignOutReason("something else");
    expect(sessionStorage.getItem("ihm_login_notice")).toBe("This session was signed out. Please log in again.");
    sessionStorage.clear();
    rememberSignOutReason("Invalid or expired access token.");
    expect(sessionStorage.getItem("ihm_login_notice")).toMatch(/session has expired/i);
  });
});
