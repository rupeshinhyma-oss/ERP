import { describe, it, expect, vi, beforeEach } from "vitest";

const apiGetMock = vi.fn();

vi.mock("@/lib/api", () => ({
  apiGet: (...args: unknown[]) => apiGetMock(...args),
  toQueryString: (params: Record<string, unknown>) => {
    const search = new URLSearchParams();
    for (const [k, v] of Object.entries(params)) {
      if (v !== undefined && v !== null && v !== "") search.set(k, String(v));
    }
    const str = search.toString();
    return str ? `?${str}` : "";
  },
}));

import {
  clearMasterBatchCache,
  createMasterBatchFetcher,
  createNameResolver,
} from "@/lib/nameResolver";

describe("createMasterBatchFetcher & createNameResolver (Item B)", () => {
  beforeEach(() => {
    apiGetMock.mockReset();
    clearMasterBatchCache();
    createNameResolver({}).clear();
  });

  it("resolves 1,500 linked product IDs via a single /lookup call with zero per-ID fan-out", async () => {
    const items = Array.from({ length: 1500 }, (_, i) => ({
      id: `prod-${i}`,
      product_name: `Product ${i}`,
      name: `Product ${i}`,
    }));

    apiGetMock.mockImplementation(async (url: string) => {
      if (url === "/masters/products/lookup") {
        return { data: items };
      }
      throw new Error(`Unexpected HTTP call: ${url}`);
    });

    const resolver = createNameResolver({
      products: createMasterBatchFetcher(
        "/masters/products",
        (d) => (d.product_name ?? d.name ?? "") as string
      ),
    });

    // First batch (page 1)
    await resolver.resolve(
      "products",
      items.slice(0, 500).map((x) => x.id)
    );
    // Second batch (page 2 — previously triggered unbounded individual GET /{id} calls!)
    await resolver.resolve(
      "products",
      items.slice(500, 1500).map((x) => x.id)
    );

    expect(apiGetMock).toHaveBeenCalledTimes(1);
    expect(apiGetMock).toHaveBeenCalledWith("/masters/products/lookup");
    expect(resolver.get("products", "prod-0")).toBe("Product 0");
    expect(resolver.get("products", "prod-749")).toBe("Product 749");
    expect(resolver.get("products", "prod-1499")).toBe("Product 1499");
  });

  it("deduplicates concurrent in-flight resolve() calls across callers", async () => {
    let resolveLookup!: (v: { data: { id: string; name: string }[] }) => void;
    const lookupPromise = new Promise<{ data: { id: string; name: string }[] }>(
      (res) => {
        resolveLookup = res;
      }
    );

    apiGetMock.mockImplementation((url: string) => {
      if (url === "/masters/countries/lookup") return lookupPromise;
      throw new Error(`Unexpected call: ${url}`);
    });

    const resolver = createNameResolver({
      countries: createMasterBatchFetcher("/masters/countries"),
    });

    const p1 = resolver.resolve("countries", ["c1", "c2"]);
    const p2 = resolver.resolve("countries", ["c1", "c2", "c3"]);

    resolveLookup({
      data: [
        { id: "c1", name: "India" },
        { id: "c2", name: "Germany" },
        { id: "c3", name: "Japan" },
      ],
    });

    await Promise.all([p1, p2]);

    expect(apiGetMock).toHaveBeenCalledTimes(1);
    expect(resolver.get("countries", "c1")).toBe("India");
    expect(resolver.get("countries", "c3")).toBe("Japan");
  });

  it("caps fallback per-ID requests to maxConcurrency and drops zero valid records", async () => {
    let activeRequests = 0;
    let maxObservedConcurrency = 0;

    apiGetMock.mockImplementation(async (url: string) => {
      if (url.startsWith("/masters/custom/lookup")) {
        throw new Error("404 not found");
      }
      if (url.startsWith("/masters/custom?")) {
        // First 2 items returned by paginated fallback
        return {
          data: [
            { id: "id-0", name: "Item 0" },
            { id: "id-1", name: "Item 1" },
          ],
        };
      }
      // Individual fallback
      activeRequests += 1;
      maxObservedConcurrency = Math.max(maxObservedConcurrency, activeRequests);
      await new Promise((r) => setTimeout(r, 5));
      activeRequests -= 1;
      const id = url.split("/").pop()!;
      return { data: { id, name: `Name-${id}` } };
    });

    const resolver = createNameResolver({
      custom: createMasterBatchFetcher("/masters/custom", undefined, {
        maxConcurrency: 4,
      }),
    });

    const requested = Array.from({ length: 20 }, (_, i) => `id-${i}`);
    await resolver.resolve("custom", requested);

    expect(maxObservedConcurrency).toBeLessThanOrEqual(4);
    expect(resolver.get("custom", "id-0")).toBe("Item 0");
    for (let i = 2; i < 20; i++) {
      expect(resolver.get("custom", `id-${i}`)).toBe(`Name-id-${i}`);
    }
  });
});
