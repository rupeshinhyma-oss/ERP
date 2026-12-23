import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { verifyCentralEcosystemSession } from "@/lib/ecosystemSession";

const SID = "8268c408-3401-4476-a558-50770222e8be";
function jwtWithExp(secondsFromNow: number): string {
  const b64 = (o: object) => btoa(JSON.stringify(o)).replace(/=+$/, "").replace(/\+/g, "-").replace(/\//g, "_");
  return `${b64({ alg: "HS256" })}.${b64({ sub: "a", exp: Math.floor(Date.now() / 1000) + secondsFromNow })}.sig`;
}
const ok = () => new Response(JSON.stringify({ success: true, data: { active: true, session_id: SID } }), { status: 200 });

describe("ERP_Main background session check", () => {
  beforeEach(() => {
    localStorage.clear();
    vi.stubEnv("VITE_CENTRAL_AUTH_API", "http://localhost:8000/api/v1/global/ecosystem-session");
  });
  afterEach(() => {
    vi.unstubAllEnvs();
    vi.restoreAllMocks();
  });

  it("does not send a token that already ran out (the session cookie proves the session)", async () => {
    localStorage.setItem("erp_main_access_token", jwtWithExp(-60));
    const fetchSpy = vi.spyOn(globalThis, "fetch").mockResolvedValue(ok());
    await verifyCentralEcosystemSession(SID);
    const init = fetchSpy.mock.calls[0][1] as RequestInit;
    expect(new Headers(init.headers).get("Authorization")).toBeNull();
    expect(init.credentials).toBe("include");
  });

  it("still sends a valid token", async () => {
    const tok = jwtWithExp(600);
    localStorage.setItem("erp_main_access_token", tok);
    const fetchSpy = vi.spyOn(globalThis, "fetch").mockResolvedValue(ok());
    await verifyCentralEcosystemSession(SID);
    expect(new Headers((fetchSpy.mock.calls[0][1] as RequestInit).headers).get("Authorization")).toBe(`Bearer ${tok}`);
  });

  it("simultaneous checks of one session share ONE request", async () => {
    let release: (r: Response) => void = () => {};
    const fetchSpy = vi.spyOn(globalThis, "fetch").mockImplementation(() => new Promise<Response>((r) => { release = r; }));
    const checks = [verifyCentralEcosystemSession(SID), verifyCentralEcosystemSession(SID), verifyCentralEcosystemSession(SID)];
    release(ok());
    await Promise.all(checks);
    expect(fetchSpy).toHaveBeenCalledTimes(1);
  });
});
