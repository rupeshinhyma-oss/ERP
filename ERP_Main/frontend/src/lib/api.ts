/**
 * Centralized API Client for ERP_Main Control Plane.
 *
 * All network calls funnel through here. Automatically attaches the
 * Bearer token from Auth and normalizes API error responses.
 */

import { Auth } from "./auth";
import type { ApiResponse } from "@/types";

/**
 * Backend origin. Leave VITE_API_ORIGIN empty in local dev (the Vite dev server
 * proxies /api to the backend). On a split deployment (e.g. Render: static
 * frontend + separate backend service) set it to the backend's public URL,
 * e.g. https://erp-main-backend-ti6d.onrender.com -- otherwise every API call,
 * including login, is sent to the static site itself and fails.
 */
export const API_ORIGIN: string = (import.meta.env.VITE_API_ORIGIN ?? "").replace(/\/+$/, "");
export const API_BASE = `${API_ORIGIN}/api/v1`;

export class ApiError extends Error {
  status: number;
  code?: string;
  details?: unknown;
  requestId?: string;

  constructor(message: string, status: number, code?: string, details?: unknown, requestId?: string) {
    super(message);
    this.name = "ApiError";
    this.status = status;
    this.code = code;
    this.details = details;
    this.requestId = requestId;
  }
}

export function isAbortError(err: unknown): boolean {
  return (
    (err instanceof DOMException && err.name === "AbortError") ||
    (err instanceof Error && err.name === "AbortError")
  );
}

export function errorMessage(err: unknown, fallback = "An unexpected error occurred."): string {
  if (!err) return fallback;
  if (typeof err === "string") return err;
  if (err instanceof ApiError) return err.message;
  if (err instanceof Error) return err.message;
  return fallback;
}

let unauthorizedHandler: (() => void) | null = null;

export function setUnauthorizedHandler(handler: (() => void) | null): void {
  unauthorizedHandler = handler;
}

export function invokeUnauthorizedHandler(): void {
  if (unauthorizedHandler) {
    unauthorizedHandler();
  }
}

interface RequestOptions extends RequestInit {
  timeoutMs?: number;
  /** Internal: set on the single retry after a silent token renewal. */
  _afterRefresh?: boolean;
}

/* ------------------------------------------------------------------ */
/* Silent access-token renewal                                         */
/* ------------------------------------------------------------------ */
// Access tokens last 30 minutes; the login itself (the central session) lasts 1 year.  Before a token runs out, and
// once after any 401, the dashboard asks POST /global/auth/refresh for a new token bound to the same session.  Only
// a definite "no" from the server (session signed out / ended / account disabled) logs the user out; a network
// problem never does.

const REFRESH_ENDPOINT = "/global/auth/refresh";
const RENEW_BEFORE_EXPIRY_MS = 2 * 60 * 1000;

type RefreshOutcome = "ok" | "rejected" | "unavailable";
let refreshInFlight: Promise<RefreshOutcome> | null = null;

function tokenExpiryMs(token: string): number | null {
  try {
    const part = token.split(".")[1];
    if (!part) return null;
    const json = atob(part.replace(/-/g, "+").replace(/_/g, "/"));
    const exp = Number(JSON.parse(json)?.exp);
    return Number.isFinite(exp) ? exp * 1000 : null;
  } catch {
    return null;
  }
}

function tokenNeedsRenewal(token: string): boolean {
  const exp = tokenExpiryMs(token);
  return exp !== null && exp - Date.now() <= RENEW_BEFORE_EXPIRY_MS;
}

/** Renew the access token once for everyone waiting (concurrent requests share one call). */
export function refreshAccessToken(): Promise<RefreshOutcome> {
  if (refreshInFlight) return refreshInFlight;
  const current = Auth.getAccessToken();
  if (!current) return Promise.resolve("rejected");
  refreshInFlight = (async (): Promise<RefreshOutcome> => {
    try {
      const res = await fetch(`${API_BASE}${REFRESH_ENDPOINT}`, {
        method: "POST",
        headers: { "Content-Type": "application/json", Authorization: `Bearer ${current}` },
      });
      if (res.status === 401 || res.status === 403) {
        // Another tab may have renewed (or signed in again) meanwhile: its token is still good.
        return Auth.getAccessToken() && Auth.getAccessToken() !== current ? "ok" : "rejected";
      }
      if (!res.ok) return "unavailable";
      const body = await res.json();
      const data = body?.data ?? body;
      if (!data?.access_token) return "unavailable";
      if (Auth.getAccessToken() === current) {
        Auth.replaceAccessToken(data.access_token, data.expires_at);
      }
      return "ok";
    } catch {
      return "unavailable";
    } finally {
      refreshInFlight = null;
    }
  })();
  return refreshInFlight;
}

async function requestEnvelope<T>(endpoint: string, options: RequestOptions = {}): Promise<ApiResponse<T>> {
  const { timeoutMs = 30000, _afterRefresh = false, ...fetchOptions } = options;

  const url = endpoint.startsWith("http")
    ? endpoint
    : `${API_BASE}${endpoint.startsWith("/") ? endpoint : `/${endpoint}`}`;

  const isAuthFlow =
    endpoint.includes("/auth/login") ||
    endpoint.includes("/user-auth/login") ||
    endpoint.includes("/ecosystem-session/") ||
    endpoint.includes(REFRESH_ENDPOINT);

  // Renew a token that is about to run out before using it (saves a 401 round trip).
  const existing = Auth.getAccessToken();
  if (existing && !isAuthFlow && !_afterRefresh && tokenNeedsRenewal(existing)) {
    await refreshAccessToken();
  }

  const headers = new Headers(fetchOptions.headers || {});
  if (!headers.has("Content-Type") && !(fetchOptions.body instanceof FormData)) {
    headers.set("Content-Type", "application/json");
  }

  const token = Auth.getAccessToken();
  if (token && !headers.has("Authorization")) {
    headers.set("Authorization", `Bearer ${token}`);
  }

  const controller = new AbortController();
  const timeoutId = setTimeout(() => controller.abort(), timeoutMs);

  if (fetchOptions.signal) {
    fetchOptions.signal.addEventListener("abort", () => controller.abort());
  }

  try {
    const response = await fetch(url, {
      ...fetchOptions,
      credentials: fetchOptions.credentials ?? "include",
      headers,
      signal: controller.signal,
    });

    clearTimeout(timeoutId);

    if (response.status === 401) {
      if (!isAuthFlow && Auth.isLoggedIn()) {
        // The 30-minute token ran out: renew it once and repeat this request.  Log out only when the server
        // definitely refuses renewal (session signed out / ended / account disabled), never on a network hiccup.
        const outcome = _afterRefresh ? "rejected" : await refreshAccessToken();
        if (outcome === "ok") {
          return requestEnvelope<T>(endpoint, { ...options, _afterRefresh: true });
        }
        if (outcome === "rejected") {
          Auth.clear();
          invokeUnauthorizedHandler();
        }
      }
      throw new ApiError("Unauthorized request.", 401, "UNAUTHORIZED");
    }

    if (response.status === 204) {
      return { success: true, data: null as unknown as T };
    }

    const contentType = response.headers.get("content-type") || "";
    const isJson = contentType.includes("application/json");

    if (!response.ok) {
      let errorMsg = `Request failed with status ${response.status}`;
      let errorCode = "HTTP_ERROR";
      let errorDetails: unknown = null;
      let reqId: string | undefined;

      if (isJson) {
        try {
          const body = (await response.json()) as ApiResponse<unknown>;
          reqId = body.request_id;
          if (body.error) {
            errorMsg = body.error.message || errorMsg;
            errorCode = body.error.code || errorCode;
            errorDetails = body.error.details;
          } else if (body.message) {
            errorMsg = body.message;
          }
        } catch {
          // ignore json parse error
        }
      }

      throw new ApiError(errorMsg, response.status, errorCode, errorDetails, reqId);
    }

    if (!isJson) {
      return { success: true, data: (await response.text()) as unknown as T };
    }

    const json = (await response.json()) as ApiResponse<T> | T;
    if (json && typeof json === "object" && "data" in json && "success" in json) {
      return json as ApiResponse<T>;
    }

    return { success: true, data: json as T };
  } catch (err: unknown) {
    clearTimeout(timeoutId);
    if (isAbortError(err)) {
      throw err;
    }
    if (err instanceof ApiError) {
      throw err;
    }
    throw new ApiError(errorMessage(err), 0, "NETWORK_ERROR");
  }
}

async function request<T>(endpoint: string, options: RequestOptions = {}): Promise<T> {
  const envelope = await requestEnvelope<T>(endpoint, options);
  return envelope.data;
}

export async function apiGet<T>(endpoint: string, options?: RequestOptions): Promise<T> {
  return request<T>(endpoint, { ...options, method: "GET" });
}

export async function apiGetEnvelope<T>(endpoint: string, options?: RequestOptions): Promise<ApiResponse<T>> {
  return requestEnvelope<T>(endpoint, { ...options, method: "GET" });
}

export async function apiPost<T>(endpoint: string, body?: unknown, options?: RequestOptions): Promise<T> {
  return request<T>(endpoint, {
    ...options,
    method: "POST",
    body: body ? JSON.stringify(body) : undefined,
  });
}

export async function apiPatch<T>(endpoint: string, body?: unknown, options?: RequestOptions): Promise<T> {
  return request<T>(endpoint, {
    ...options,
    method: "PATCH",
    body: body ? JSON.stringify(body) : undefined,
  });
}

export async function apiDelete<T>(endpoint: string, options?: RequestOptions): Promise<T> {
  return request<T>(endpoint, { ...options, method: "DELETE" });
}