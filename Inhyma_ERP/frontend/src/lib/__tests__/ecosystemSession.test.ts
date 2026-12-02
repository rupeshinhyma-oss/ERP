import { describe, it, expect, beforeEach, vi, afterEach } from "vitest";
import {
  establishCentralEcosystemSession,
  verifyCentralEcosystemSession,
  initEcosystemSessionWatcher,
  resetEcosystemSessionCachesForTests,
} from "../ecosystemSession";

describe("Inhyma Ecosystem Session Resilience", () => {
  beforeEach(() => {
    localStorage.clear();
    sessionStorage.clear();
    document.cookie = "ihm_ecosystem_session=; path=/; max-age=0";
    resetEcosystemSessionCachesForTests();
    vi.restoreAllMocks();
  });

  afterEach(() => {
    vi.unstubAllEnvs();
    vi.restoreAllMocks();
  });

  it("never queries central API for local standalone sessions (ihm-sess-* or loc-*)", async () => {
    vi.stubEnv("VITE_CENTRAL_AUTH_API", "http://127.0.0.1:8000/api/v1/global/ecosystem-session");
    const fetchSpy = vi.spyOn(globalThis, "fetch");
    const res1 = await verifyCentralEcosystemSession("ihm-sess-1726550000000");
    const res2 = await verifyCentralEcosystemSession("loc-1726550000000");
    const res3 = await establishCentralEcosystemSession({
      email: "u@inhyma.com",
      source_erp: "inhyma",
      existing_session_id: "loc-1726550000000",
    });

    expect(fetchSpy).not.toHaveBeenCalled();
    expect(res1.active).toBe(true);
    expect(res1.revoked).toBe(false);
    expect(res2.active).toBe(true);
    expect(res2.revoked).toBe(false);
    expect(res3).toBeNull();
  });

  it("stops hammering ERP_Main with 401s once /establish or /{sid} returns 401 for an uncookied session", async () => {
    vi.stubEnv("VITE_CENTRAL_AUTH_API", "http://127.0.0.1:8000/api/v1/global/ecosystem-session");
    const sid = "11111111-2222-3333-4444-555555555555";
    const fetchSpy = vi.spyOn(globalThis, "fetch").mockResolvedValue({
      ok: false,
      status: 401,
      json: async () => ({ detail: "Unauthorized" }),
    } as Response);

    // First call hits 401 once
    const first = await establishCentralEcosystemSession({
      email: "admin@inhyma.com",
      source_erp: "inhyma",
      existing_session_id: sid,
    });
    expect(first).toBeNull();
    expect(fetchSpy).toHaveBeenCalledTimes(1);

    // Subsequent establish, verify, and watcher focus events must make ZERO extra network calls
    const second = await establishCentralEcosystemSession({
      email: "admin@inhyma.com",
      source_erp: "inhyma",
      existing_session_id: sid,
    });
    const verified = await verifyCentralEcosystemSession(sid);
    expect(second).toBeNull();
    expect(verified).toEqual({ active: true, revoked: false });
    expect(fetchSpy).toHaveBeenCalledTimes(1);

    const onRevoked = vi.fn();
    const cleanup = initEcosystemSessionWatcher(sid, onRevoked);
    window.dispatchEvent(new Event("focus"));
    await new Promise((r) => setTimeout(r, 20));
    expect(fetchSpy).toHaveBeenCalledTimes(1);
    expect(onRevoked).not.toHaveBeenCalled();
    cleanup();
  });

  it("does not treat notFound: true as revoked", async () => {
    vi.spyOn(globalThis, "fetch").mockResolvedValueOnce({
      ok: true,
      json: async () => ({
        success: true,
        data: { active: false, session_id: "non-existent-uuid", notFound: true },
      }),
    } as Response);

    const res = await verifyCentralEcosystemSession("c248eb3a-67a6-4b82-8495-a4f66a87799b");
    expect(res.active).toBe(true);
    expect(res.revoked).toBe(false);
  });

  it("only marks revoked if data.revoked === true", async () => {
    vi.spyOn(globalThis, "fetch").mockResolvedValueOnce({
      ok: true,
      json: async () => ({
        success: true,
        data: { active: false, session_id: "revoked-uuid", revoked: true },
      }),
    } as Response);

    const res = await verifyCentralEcosystemSession("c248eb3a-67a6-4b82-8495-a4f66a87799b");
    expect(res.active).toBe(false);
    expect(res.revoked).toBe(true);
  });

  it("does not log out when ecosystem cookie is missing or cleared", async () => {
    const onRevoked = vi.fn();
    const cleanup = initEcosystemSessionWatcher("ihm-sess-test", onRevoked);

    window.dispatchEvent(new Event("focus"));
    await new Promise((r) => setTimeout(r, 20));

    expect(onRevoked).not.toHaveBeenCalled();
    cleanup();
  });

  it("clears stale ihm_explicit_logout on watcher init and focus", async () => {
    sessionStorage.setItem("ihm_explicit_logout", "true");

    const onRevoked = vi.fn();
    const cleanup = initEcosystemSessionWatcher("ihm-sess-test", onRevoked);

    expect(sessionStorage.getItem("ihm_explicit_logout")).toBeNull();

    sessionStorage.setItem("ihm_explicit_logout", "true");
    window.dispatchEvent(new Event("focus"));
    await new Promise((r) => setTimeout(r, 20));

    expect(sessionStorage.getItem("ihm_explicit_logout")).toBeNull();
    expect(onRevoked).not.toHaveBeenCalled();
    cleanup();
  });
});
