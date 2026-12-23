import { cleanup, render, screen, waitFor } from "@testing-library/react";
import { MemoryRouter } from "react-router-dom";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { CitiesPage } from "../masters/Cities";
import { invalidateLookupCache, useLookup } from "@/lib/lookups";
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
      profile: { id: "u-city", username: "user_a", display_name: "User A" },
    }),
    useModalHistorySync: vi.fn(),
    usePendingGuard: () => ({ isPending: () => false, guard: (fn: any) => fn }),
  };
});

describe("CitiesPage permission-safe master lookups", () => {
  beforeEach(() => {
    invalidateLookupCache();
    mockPermissions = ["city.view"];
  });

  afterEach(() => {
    cleanup();
    vi.restoreAllMocks();
    invalidateLookupCache();
  });

  it("displays District, State, and Country names using /lookup endpoints when user only has city.view", async () => {
    const requestedUrls: string[] = [];
    vi.spyOn(api, "apiGet").mockImplementation(async (url: string) => {
      requestedUrls.push(url);
      if (url.startsWith("/masters/countries/lookup")) {
        return { data: [{ id: "c-in", name: "India" }] } as any;
      }
      if (url.startsWith("/masters/states/lookup")) {
        return { data: [{ id: "s-rj", country_id: "c-in", name: "Rajasthan" }] } as any;
      }
      if (url.startsWith("/masters/districts/lookup")) {
        return { data: [{ id: "d-tnk", country_id: "c-in", state_id: "s-rj", name: "Tonk District" }] } as any;
      }
      if (url.startsWith("/masters/cities")) {
        return {
          data: [
            {
              id: "city-1",
              country_id: "c-in",
              state_id: "s-rj",
              district_id: "d-tnk",
              name: "Tonk",
              status: "active",
            },
          ],
          meta: { pagination: { page: 1, page_size: 50, total_records: 1, total_pages: 1 } },
        } as any;
      }
      return { data: [] } as any;
    });

    render(
      <MemoryRouter>
        <CitiesPage />
      </MemoryRouter>
    );

    await waitFor(() => {
      expect(screen.getByText("Tonk")).toBeTruthy();
      expect(screen.getByText("Tonk District")).toBeTruthy();
      expect(screen.getByText("Rajasthan")).toBeTruthy();
      expect(screen.getByText("India")).toBeTruthy();
    });

    // Must hit /lookup endpoints directly rather than /masters/countries, /states, or /districts
    expect(requestedUrls.some((u) => u.startsWith("/masters/countries/lookup"))).toBe(true);
    expect(requestedUrls.some((u) => u.startsWith("/masters/states/lookup"))).toBe(true);
    expect(requestedUrls.some((u) => u.startsWith("/masters/districts/lookup"))).toBe(true);
    expect(requestedUrls.some((u) => /^\/masters\/(countries|states|districts)(\?|$)/.test(u))).toBe(false);
  });

  it("useLookup automatically falls back to <apiBase>/lookup when full master list returns 403", async () => {
    vi.spyOn(api, "apiGet").mockImplementation(async (url: string) => {
      if (url.startsWith("/masters/product-categories/lookup")) {
        return { data: [{ id: "cat-1", name: "Machines" }] } as any;
      }
      if (url.startsWith("/masters/product-categories")) {
        throw new api.ApiError("Permission denied", 403);
      }
      return { data: [] } as any;
    });

    function Probe() {
      const res = useLookup<{ id: string; name: string }>("/masters/product-categories", 250, true);
      return <div>{res.loaded ? res.items.map((i) => i.name).join(",") : "loading"}</div>;
    }

    render(<Probe />);
    await waitFor(() => expect(screen.getByText("Machines")).toBeTruthy());
  });

  it("maps <master>.manage to 'Manage All' and unlocks all Cities controls when only city.manage is granted", async () => {
    const prefixes = [
      "city", "district", "state", "country", "currency", "tax",
      "additionalcharge", "socialmedia", "agenttype", "companycategory",
      "companysector", "suppliertype", "buyertype", "warehouse", "uom",
      "billingcompany", "organizationlist", "bank", "transport",
      "payment_term", "lead_source", "adjustment_purpose", "call_type",
    ];
    for (const p of prefixes) {
      expect(friendlyPermissionLabel(`${p}.manage`)).toBe("Manage All");
    }

    mockPermissions = ["city.manage"];
    vi.spyOn(api, "apiGet").mockImplementation(async (url: string) => {
      if (url.startsWith("/masters/countries/lookup")) return { data: [{ id: "c-in", name: "India" }] } as any;
      if (url.startsWith("/masters/states/lookup")) return { data: [{ id: "s-rj", country_id: "c-in", name: "Rajasthan" }] } as any;
      if (url.startsWith("/masters/districts/lookup")) return { data: [{ id: "d-tnk", country_id: "c-in", state_id: "s-rj", name: "Tonk District" }] } as any;
      if (url.startsWith("/masters/cities")) {
        return {
          data: [{ id: "city-1", country_id: "c-in", state_id: "s-rj", district_id: "d-tnk", name: "Tonk", status: "active" }],
          meta: { pagination: { page: 1, page_size: 50, total_records: 1, total_pages: 1 } },
        } as any;
      }
      return { data: [] } as any;
    });

    render(
      <MemoryRouter>
        <CitiesPage />
      </MemoryRouter>
    );

    await waitFor(() => {
      expect(screen.getByText("Tonk")).toBeTruthy();
      expect(screen.getByText("Tonk District")).toBeTruthy();
      expect(screen.getByTitle("Edit")).toBeTruthy();
      expect(screen.getByTitle("Delete")).toBeTruthy();
    });
    expect(screen.getByRole("button", { name: /\+ ADD NEW/i })).toBeTruthy();
    expect(screen.getByText(/Imp \/ Exp/i)).toBeTruthy();
    expect(screen.getByText(/Bulk Actions/i)).toBeTruthy();
  });
});
