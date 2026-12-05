import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { apiGet, setUnauthorizedHandler } from "@/lib/api";
import { Auth } from "@/lib/auth";

function jwtWithExp(expSecondsFromNow: number, tag: string): string {
  const b64 = (o: object) => btoa(JSON.stringify(o)).replace(/=+$/, "").replace(/\+/g, "-").replace(/\//g, "_");
  const exp = Math.floor(Date.now() / 1000) + expSecondsFromNow;
  return `${b64({ alg: "HS256", typ: "JWT" })}.${b64({ sub: tag, exp })}.sig`;
}

function jsonResponse(status: number, body: unknown): Response {
  return new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json" } });
}

describe("ERP_Main silent token renewal (30-minute tokens, 1-year login)", () => {
  let onUnauthorized: ReturnType<typeof vi.fn>;

  beforeEach(() => {
    localStorage.clear();
    onUnauthorized = vi.fn();
    setUnauthorizedHandler(onUnauthorized);
  });

  afterEach(() => {
    vi.unstubAllGlobals();
    setUnauthorizedHandler(null);
  });

  it("renews once on a 401 and repeats the request instead of logging out", async () => {
    const oldToken = jwtWithExp(30 * 60, "old");
    const newToken = jwtWithExp(30 * 60, "new");
    Auth.setSession(oldToken, undefined, "platform_admin", undefined, "sid-1");

    const fetchMock = vi.fn(async (url: string, init?: RequestInit) => {
      const auth = new Headers(init?.headers).get("Authorization");
      if (url.endsWith("/global/auth/refresh")) {
        return jsonResponse(200, { success: true, data: { access_token: newToken, expires_at: "2099-01-01T00:00:00Z" } });
      }
      return auth === `Bearer ${newToken}`
        ? jsonResponse(200, { success: true, data: { ok: true } })
        : jsonResponse(401, { success: false });
    });
    vi.stubGlobal("fetch", fetchMock);

    await expect(apiGet<{ ok: boolean }>("/global/auth/me")).resolves.toEqual({ ok: true });
    expect(Auth.getAccessToken()).toBe(newToken);
    expect(Auth.getSessionId()).toBe("sid-1");
    expect(onUnauthorized).not.toHaveBeenCalled();
    expect(fetchMock.mock.calls.filter(([u]) => String(u).endsWith("/global/auth/refresh"))).toHaveLength(1);
  });

  it("renews a token that is about to run out before using it", async () => {
    const soon = jwtWithExp(30, "soon");
    const fresh = jwtWithExp(30 * 60, "fresh");
    Auth.setSession(soon, undefined, "global_user", undefined, "sid-2");
    const seen: string[] = [];
    vi.stubGlobal(
      "fetch",
      vi.fn(async (url: string, init?: RequestInit) => {
        if (url.endsWith("/global/auth/refresh")) {
          return jsonResponse(200, { success: true, data: { access_token: fresh } });
        }
        seen.push(new Headers(init?.headers).get("Authorization") || "");
        return jsonResponse(200, { success: true, data: [] });
      }),
    );
    await apiGet("/global/users");
    expect(seen).toEqual([`Bearer ${fresh}`]);
  });

  it("logs out only when the server refuses renewal (signed out / session over)", async () => {
    Auth.setSession(jwtWithExp(30 * 60, "t"), undefined, "platform_admin", undefined, "sid-3");
    vi.stubGlobal("fetch", vi.fn(async () => jsonResponse(401, { success: false })));
    await expect(apiGet("/global/auth/me")).rejects.toMatchObject({ status: 401 });
    expect(Auth.getAccessToken()).toBeNull();
    expect(onUnauthorized).toHaveBeenCalledTimes(1);
  });

  it("keeps the user signed in when renewal fails because of the network", async () => {
    const token = jwtWithExp(30 * 60, "t");
    Auth.setSession(token, undefined, "platform_admin", undefined, "sid-4");
    vi.stubGlobal(
      "fetch",
      vi.fn(async (url: string) => {
        if (url.endsWith("/global/auth/refresh")) throw new TypeError("Failed to fetch");
        return jsonResponse(401, { success: false });
      }),
    );
    await expect(apiGet("/global/auth/me")).rejects.toMatchObject({ status: 401 });
    expect(Auth.getAccessToken()).toBe(token);
    expect(onUnauthorized).not.toHaveBeenCalled();
  });
});
