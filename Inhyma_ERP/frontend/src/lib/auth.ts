/**
 * Session + permission store.
 *
 * Ported from the `Auth` object in the original api.js. Tokens and the cached
 * profile still live in localStorage under the same keys, so an existing
 * logged-in session survives the migration to this app.
 *
 * The original broadcast a DOM `auth:permissions-updated` CustomEvent whenever
 * the profile changed, and listeners re-ran `applyPermissionVisibility()` to
 * hide buttons the user may no longer use. Here the same signal drives React
 * state via a tiny subscribe/notify store (see useAuth), so permission changes
 * re-render the sidebar and any permission-gated control declaratively rather
 * than by mutating the DOM after the fact.
 */

import type { Profile, TokenPair } from "@/types";

const ACCESS_TOKEN_KEY = "erp_access_token";
const REFRESH_TOKEN_KEY = "erp_refresh_token";
const PROFILE_KEY = "erp_profile";
const SESSION_ID_KEY = "erp_session_id";

type Listener = (profile: Profile | null) => void;

const listeners = new Set<Listener>();

function notify(profile: Profile | null): void {
  listeners.forEach((listener) => listener(profile));
}

let lastProfileSyncTime = 0;
let profileSyncInFlight: Promise<Profile | null> | null = null;
const PROFILE_SYNC_COOLDOWN_MS = 5000;

if (typeof window !== "undefined") {
  window.addEventListener("storage", (e) => {
    if (e.key === PROFILE_KEY) {
      notify(Auth.getProfile());
    }
  });
}

export const Auth = {
  /** Check if profile sync is needed (throttled to at most once per 5 seconds). */
  shouldSyncProfile(): boolean {
    return Date.now() - lastProfileSyncTime > PROFILE_SYNC_COOLDOWN_MS;
  },

  markProfileSynced(): void {
    lastProfileSyncTime = Date.now();
  },

  resetProfileSyncCooldown(): void {
    lastProfileSyncTime = 0;
  },

  /** Single-flight profile/permissions sync, honoring the short cooldown unless `force` is true. */
  async syncProfile(
    fetcher: () => Promise<Profile | null | undefined>,
    force = false
  ): Promise<Profile | null> {
    if (!force && !this.shouldSyncProfile()) {
      return this.getProfile();
    }
    if (profileSyncInFlight) {
      return profileSyncInFlight;
    }
    profileSyncInFlight = (async () => {
      try {
        const nextProfile = await fetcher();
        if (nextProfile) {
          this.updateProfile(nextProfile);
          this.markProfileSynced();
          return nextProfile;
        }
      } catch {
        /* ignore background profile sync errors */
      } finally {
        profileSyncInFlight = null;
      }
      return this.getProfile();
    })();
    return profileSyncInFlight;
  },

  /** Subscribe to profile/permission changes. Returns an unsubscribe fn. */
  subscribe(listener: Listener): () => void {
    listeners.add(listener);
    return () => listeners.delete(listener);
  },

  getAccessToken(): string | null {
    return localStorage.getItem(ACCESS_TOKEN_KEY);
  },

  getRefreshToken(): string | null {
    return localStorage.getItem(REFRESH_TOKEN_KEY);
  },

  getProfile(): Profile | null {
    const raw = localStorage.getItem(PROFILE_KEY);
    if (!raw) return null;
    try {
      return JSON.parse(raw) as Profile;
    } catch {
      return null;
    }
  },

  getSessionId(): string | null {
    return localStorage.getItem(SESSION_ID_KEY);
  },

  setSessionId(sessionId: string): void {
    localStorage.setItem(SESSION_ID_KEY, sessionId);
  },

  setSession(tokens: TokenPair, profile?: Profile, sessionId?: string): void {
    localStorage.setItem(ACCESS_TOKEN_KEY, tokens.access_token);
    localStorage.setItem(REFRESH_TOKEN_KEY, tokens.refresh_token);
    if (sessionId) {
      localStorage.setItem(SESSION_ID_KEY, sessionId);
    }
    if (profile) {
      this.updateProfile(profile);
    }
  },

  updateProfile(profile: Profile): void {
    const oldRaw = localStorage.getItem(PROFILE_KEY);
    const nextRaw = JSON.stringify(profile);
    localStorage.setItem(PROFILE_KEY, nextRaw);
    if (oldRaw !== nextRaw) {
      notify(profile);
    }
  },

  clear(): void {
    localStorage.removeItem(ACCESS_TOKEN_KEY);
    localStorage.removeItem(REFRESH_TOKEN_KEY);
    localStorage.removeItem(PROFILE_KEY);
    localStorage.removeItem(SESSION_ID_KEY);
    notify(null);
  },

  isLoggedIn(): boolean {
    return Boolean(this.getAccessToken());
  },

  isSuperAdmin(): boolean {
    const profile = this.getProfile();
    if (!profile) return false;
    if (profile.username === "admin") return true;
    if (Array.isArray(profile.roles)) {
      if (profile.roles.includes("super_admin")) {
        return true;
      }
    }
    if (Array.isArray(profile.permissions) && profile.permissions.includes("*")) {
      return true;
    }
    return false;
  },

  /**
   * Permission check with the backend's alias fallbacks. The Admin
   * (super_admin) role passes everything; otherwise a code matches if it is
   * granted directly or via view<->read alias.
   */
  hasPermission(code?: string | null): boolean {
    if (!code) return true;
    const profile = this.getProfile();
    if (!profile) return false;
    const rawPerms = Array.isArray(profile.permissions) ? profile.permissions : [];

    // Explicit deny or block check always takes precedence (including over super_admin)
    if (rawPerms.includes(`deny:${code}`) || rawPerms.includes(`block:${code}`)) return false;
    if (code.startsWith("feed.") && (rawPerms.includes("deny:feed.view") || rawPerms.includes("block:feed.view"))) {
      return false;
    }
    if (
      (code.startsWith("crm.leads.") || code.startsWith("leads.")) &&
      (rawPerms.includes("deny:crm.leads.view") ||
        rawPerms.includes("block:crm.leads.view") ||
        rawPerms.includes("deny:leads.view") ||
        rawPerms.includes("block:leads.view"))
    ) {
      return false;
    }
    if (
      code.startsWith("crm.pipelines.") &&
      (rawPerms.includes("deny:crm.pipelines.view") || rawPerms.includes("block:crm.pipelines.view"))
    ) {
      return false;
    }
    if (
      code.startsWith("crm.distribution.") &&
      (rawPerms.includes("deny:crm.distribution.view") || rawPerms.includes("block:crm.distribution.view"))
    ) {
      return false;
    }

    if (this.isSuperAdmin()) return true;

    // Universal Feed access for all authenticated Inhyma users (unless explicitly denied above)
    if (code === "feed.view" || code === "feed.interact") {
      return true;
    }

    if (!Array.isArray(profile.permissions)) return false;
    const perms = profile.permissions;

    // Server-authoritative HRMS module visibility (intersects effective permissions,
    // explicit DENY overrides, AND assigned location eligibility — never bypassable client-side).
    const hrmsModuleMap: Record<string, string> = {
      "hrms.attendance": "attendance",
      "hrms.leave": "leave",
      "hrms.expenses": "expenses",
      "hrms.site_visits": "site_visits",
      "hrms.payroll": "payroll",
      "hrms.assets": "assets",
      "hrms.setup": "setup",
    };
    const mappedHrmsMod = hrmsModuleMap[code];
    if (mappedHrmsMod && Array.isArray(profile.hrms_effective_modules)) {
      return profile.hrms_effective_modules.includes(mappedHrmsMod);
    }

    if (perms.includes("*") || perms.includes(code)) return true;

    // Legacy Leads <-> Modern CRM Leads compatibility
    if (code === "crm.leads.view" && (perms.includes("leads.view") || perms.includes("leads.manage"))) {
      return true;
    }
    if (code === "crm.leads.manage" && perms.includes("leads.manage")) {
      return true;
    }

    // View <-> Read compatibility alias
    if (code.endsWith(".view")) {
      const readAlias = code.replace(/\.view$/, ".read");
      const manageAlias = code.replace(/\.view$/, ".manage");
      if (perms.includes(readAlias) || perms.includes(manageAlias)) return true;
    }
    if (code.endsWith(".read")) {
      const viewAlias = code.replace(/\.read$/, ".view");
      if (perms.includes(viewAlias)) return true;
    }

    // Dedicated HRMS permissions requiring explicit grant (never implicitly conferred by broad module/view codes)
    const explicitOnlyHrmsCodes = new Set([
      "hrms.location_assignments.manage",
      "hrms.attendance.approve",
      "hrms.attendance.configure",
      "hrms.leave.approve",
      "hrms.leave.configure",
      "hrms.expenses.approve",
      "hrms.expenses.configure",
      "hrms.payroll.review",
      "hrms.payroll.configure",
      "hrms.payroll.approve",
      "hrms.site_visits.manage",
      "hrms.setup.view",
      "hrms.setup.manage",
      "hrms.employees.manage",
    ]);
    if (explicitOnlyHrmsCodes.has(code)) {
      if (code === "hrms.location_assignments.manage") {
        return perms.includes("hrms.location_assignments.manage");
      }
      if (code === "hrms.setup.view") {
        return (
          perms.includes("hrms.setup.view") ||
          perms.includes("hrms.setup.manage") ||
          perms.includes("hrms.setup") ||
          perms.includes("hrms.manage")
        );
      }
      if (code === "hrms.setup.manage") {
        return (
          perms.includes("hrms.setup.manage") ||
          perms.includes("hrms.setup") ||
          perms.includes("hrms.manage")
        );
      }
      return perms.includes(code) || perms.includes("hrms.manage");
    }
    if (code === "hrms.site_visits") {
      return (
        perms.includes("hrms.site_visits") ||
        perms.includes("hrms.site_visits.manage") ||
        perms.includes("hrms.site_visits.own_view") ||
        perms.includes("hrms.manage") ||
        Boolean(profile.hrms_has_assigned_site_visits)
      );
    }
    if (code === "hrms.assets") {
      return (
        perms.includes("hrms.assets") ||
        perms.includes("hrms.assets.own_view") ||
        perms.includes("hrms.manage")
      );
    }
    if (code === "hrms.setup") {
      return (
        perms.includes("hrms.setup") ||
        perms.includes("hrms.setup.view") ||
        perms.includes("hrms.setup.manage") ||
        perms.includes("hrms.manage") ||
        perms.includes("hrms.location_assignments.manage") ||
        perms.includes("hrms.leave.configure") ||
        perms.includes("hrms.expenses.configure") ||
        perms.includes("hrms.attendance.configure")
      );
    }

    // HRMS module defaults (fallback when hrms_effective_modules is not in profile)
    const isHr =
      Array.isArray(profile.roles) &&
      (profile.roles.includes("HR") || profile.roles.some((r: any) => String(r).toLowerCase() === "hr"));
    if (isHr) {
      if (code.startsWith("hrms.")) {
        const baseCode = code.replace(/\.view$/, "").replace(/\.read$/, "");
        return perms.includes(code) || perms.includes(baseCode) || perms.includes(baseCode + "s");
      }
      return false;
    }

    // Baseline self-service HRMS modules ONLY: Attendance, Leave, Expenses, Payroll (own payslips)
    // Site Visits & Assets are intentionally EXCLUDED (RBAC-BUG-003, RBAC-BUG-006).
    const hrmsBaselineModules = ["hrms.attendance", "hrms.leave", "hrms.expenses", "hrms.payroll"];
    if (hrmsBaselineModules.includes(code)) {
      return true;
    }

    return false;
  },

  /**
   * True iff the signed-in user is an active configured CRM salesperson
   * (enabled in Salesperson Configuration) and NOT explicitly denied on ``scope``.
   * Used for common salesperson CRM access without auto-granting RBAC permissions.
   */
  isActiveSalesperson(scope?: "leads" | "pipelines"): boolean {
    const profile = this.getProfile();
    if (!profile || !profile.crm_is_active_salesperson) return false;
    const rawPerms = Array.isArray(profile.permissions) ? profile.permissions : [];
    if (scope === "leads") {
      if (
        rawPerms.includes("deny:crm.leads.view") ||
        rawPerms.includes("block:crm.leads.view") ||
        rawPerms.includes("deny:leads.view") ||
        rawPerms.includes("block:leads.view")
      ) {
        return false;
      }
    }
    if (scope === "pipelines") {
      if (
        rawPerms.includes("deny:crm.pipelines.view") ||
        rawPerms.includes("block:crm.pipelines.view")
      ) {
        return false;
      }
    }
    return true;
  },

  can(action: string, page?: string | null): boolean {
    if (!page) return false;
    return this.hasPermission(`${page}.${action}`);
  },
};

export const auth = Auth;

/** Resolve the primary human-readable display name for a user profile. */
export function userDisplayName(profile?: Profile | null): string {
  if (!profile) return "User";
  const dn = typeof profile.display_name === "string" ? profile.display_name.trim() : "";
  if (dn) return dn;
  const fn = typeof profile.full_name === "string" ? profile.full_name.trim() : "";
  if (fn) return fn;
  const joined = [profile.first_name, profile.last_name]
    .filter((p): p is string => typeof p === "string" && p.trim().length > 0)
    .map((p) => p.trim())
    .join(" ");
  if (joined) return joined;
  return profile.email || "User";
}

/** Two-letter initials, prioritizing display_name / full_name first. */
export function initials(name?: string | null): string {
  if (!name) return "U";
  const parts = name.trim().split(/\s+/);
  if (parts.length >= 2 && parts[0] && parts[parts.length - 1]) {
    return (parts[0][0] + parts[parts.length - 1][0]).toUpperCase();
  }
  return name.trim().slice(0, 2).toUpperCase() || "U";
}

/** Two-letter initials from a Profile object, prioritizing display_name || full_name first. */
export function userInitials(profile?: Profile | null): string {
  if (!profile) return "U";
  return initials(userDisplayName(profile));
}

/**
 * Human-readable role label shown under the username in the sidebar.
 *
 * "super_admin" is the system's internal name for the single hardcoded
 * bootstrap admin account's role, but it's shown to users simply as
 * "Admin" everywhere in the UI (see the matching `roleDisplayName()`
 * helpers in Rbac.tsx / Users.tsx). The separate "admin" role name is only
 * checked here for backward compatibility with a database that hasn't yet
 * run `scripts/migrate_retire_business_roles.py`.
 */
export function roleLabel(profile: Profile | null): string {
  if (!profile || !Array.isArray(profile.roles)) return "User";
  if (profile.roles.includes("super_admin") || profile.roles.includes("admin")) {
    return "Admin";
  }
  return "User";
}