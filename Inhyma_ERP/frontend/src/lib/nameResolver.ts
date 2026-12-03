/**
 * Bounded name-resolution cache, keyed by "tableKey:id".
 *
 * Used by list tables to show a related entity's name (e.g. a supplier's
 * Category names) without preloading the entire related table. Only resolves
 * IDs it hasn't already seen this session, and only for the IDs actually
 * present in the current page of results -- so cost scales with page size, not
 * with how large the underlying master table is.
 *
 * Ported from the NameResolver IIFE in dropdown-search.js. Each fetcher turns a
 * list of ids into [id, label] pairs; a fetcher that resolves ids one-by-one
 * with Promise.all works just as well as one hitting a batch endpoint, since
 * the cache only cares about the final pairs.
 */

import { apiGet, toQueryString } from "./api";

/**
 * Shared global in-memory name resolution cache, keyed by "tableKey:id".
 * Preserved across components and re-renders during the user session.
 */
const globalCache: Record<string, Record<string, string>> = {};

/**
 * Tracks in-flight resolution promises per "tableKey:id" so concurrent callers
 * (e.g. double-mount or overlapping pagination fetches) await the same request
 * instead of firing duplicate HTTP calls.
 */
const inFlightByKey: Map<string, Promise<void>> = new Map();

export type NameFetcher = (ids: string[]) => Promise<[string, string][]>;

export interface NameResolverInstance {
  get(tableKey: string, id?: string | null): string | undefined;
  resolve(tableKey: string, ids: (string | null | undefined)[]): Promise<void>;
  set(tableKey: string, id: string, name: string): void;
  clear(tableKey?: string): void;
}

export function createNameResolver(
  fetchers: Record<string, NameFetcher>
): NameResolverInstance {
  return {
    get(tableKey, id) {
      if (!id) return undefined;
      return globalCache[tableKey]?.[id];
    },

    set(tableKey, id, name) {
      if (!id || !name) return;
      globalCache[tableKey] = globalCache[tableKey] || {};
      globalCache[tableKey][id] = name;
    },

    clear(tableKey) {
      if (tableKey) {
        delete globalCache[tableKey];
        for (const key of [...inFlightByKey.keys()]) {
          if (key.startsWith(`${tableKey}:`)) inFlightByKey.delete(key);
        }
      } else {
        Object.keys(globalCache).forEach((k) => delete globalCache[k]);
        inFlightByKey.clear();
      }
    },

    async resolve(tableKey, ids) {
      const fetcher = fetchers[tableKey];
      if (!fetcher) return;
      globalCache[tableKey] = globalCache[tableKey] || {};
      const table = globalCache[tableKey];

      const uniqueRequested = [...new Set(ids)].filter(
        (id): id is string => Boolean(id) && !(id as string in table)
      );
      if (!uniqueRequested.length) return;

      const waitPromises: Promise<void>[] = [];
      const toFetch: string[] = [];

      for (const id of uniqueRequested) {
        const key = `${tableKey}:${id}`;
        const existing = inFlightByKey.get(key);
        if (existing) {
          waitPromises.push(existing);
        } else {
          toFetch.push(id);
        }
      }

      if (toFetch.length > 0) {
        const batchPromise = (async () => {
          try {
            const pairs = await fetcher(toFetch);
            for (const [id, label] of pairs) {
              if (id && label) {
                table[id] = label;
              }
            }
          } catch {
            /* best-effort -- fallback shown for unresolved ids */
          } finally {
            for (const id of toFetch) {
              inFlightByKey.delete(`${tableKey}:${id}`);
            }
          }
        })();

        for (const id of toFetch) {
          inFlightByKey.set(`${tableKey}:${id}`, batchPromise);
        }
        waitPromises.push(batchPromise);
      }

      if (waitPromises.length > 0) {
        await Promise.all(waitPromises);
      }
    },
  };
}

/* -------------------------------------------------------------------------- */
/* Persistent, bounded-concurrency master batch fetcher                       */
/* -------------------------------------------------------------------------- */

const DEFAULT_MAX_CONCURRENCY = 6;
const DEFAULT_LOOKUP_CHUNK_SIZE = 100;

interface EndpointBatchState {
  cache: Map<string, string>;
  failedIds: Set<string>;
  bulkLoaded: boolean;
  bulkInFlight: Promise<void> | null;
  itemInFlight: Map<string, Promise<string | null>>;
}

const masterBatchStates = new Map<string, EndpointBatchState>();

function getOrCreateEndpointState(apiBase: string): EndpointBatchState {
  let state = masterBatchStates.get(apiBase);
  if (!state) {
    state = {
      cache: new Map<string, string>(),
      failedIds: new Set<string>(),
      bulkLoaded: false,
      bulkInFlight: null,
      itemInFlight: new Map<string, Promise<string | null>>(),
    };
    masterBatchStates.set(apiBase, state);
  }
  return state;
}

export function clearMasterBatchCache(apiBase?: string): void {
  if (apiBase) {
    masterBatchStates.delete(apiBase);
  } else {
    masterBatchStates.clear();
  }
}

async function runWithConcurrency<T>(
  items: T[],
  limit: number,
  worker: (item: T) => Promise<void>
): Promise<void> {
  if (!items.length) return;
  const workerCount = Math.max(1, Math.min(limit, items.length));
  let cursor = 0;
  const runners = Array.from({ length: workerCount }, async () => {
    while (cursor < items.length) {
      const idx = cursor++;
      await worker(items[idx]);
    }
  });
  await Promise.all(runners);
}

export interface MasterBatchFetcherOptions {
  maxConcurrency?: number;
  chunkSize?: number;
}

/**
 * Create a bounded, cached NameFetcher for a master endpoint such as
 * `/masters/products` or `/masters/countries`.
 *
 * Guarantees:
 * 1. Performs at most one deduplicated bulk load per endpoint (`/lookup` first,
 *    falling back to `?page=1&page_size=250&sort_order=asc`) and persists all
 *    resolved IDs in a shared Map across calls and renders.
 * 2. Resolves any IDs not returned by the bulk load (e.g. inactive/archived or
 *    tail records) via a bounded concurrency worker pool (default max 6 in-flight
 *    requests), deduplicating concurrent per-ID fetches and never dropping valid
 *    linked records.
 */
export function createMasterBatchFetcher(
  apiBase: string,
  labelFn?: (d: Record<string, unknown>) => string,
  options?: MasterBatchFetcherOptions
): NameFetcher {
  const maxConcurrency = options?.maxConcurrency ?? DEFAULT_MAX_CONCURRENCY;
  const chunkSize = options?.chunkSize ?? DEFAULT_LOOKUP_CHUNK_SIZE;

  const extractLabel = (item: Record<string, unknown>): string => {
    const raw = labelFn ? labelFn(item) : item.name ?? item.code ?? "";
    return typeof raw === "string" ? raw : raw ? String(raw) : "";
  };

  return async (ids: string[]): Promise<[string, string][]> => {
    const state = getOrCreateEndpointState(apiBase);

    // 1. Ensure the initial bulk load completes once (deduplicated across callers)
    let justRanFullLookup = false;
    if (!state.bulkLoaded) {
      if (!state.bulkInFlight) {
        state.bulkInFlight = (async () => {
          try {
            let data: Record<string, unknown>[] | undefined;
            try {
              const lookupRes = await apiGet<Record<string, unknown>[]>(`${apiBase}/lookup`);
              if (Array.isArray(lookupRes?.data)) {
                data = lookupRes.data;
                justRanFullLookup = true;
              }
            } catch {
              /* fall back to standard list endpoint */
            }

            if (!data) {
              const listRes = await apiGet<Record<string, unknown>[]>(
                `${apiBase}${toQueryString({ page: 1, page_size: 250, sort_order: "asc" })}`
              );
              if (Array.isArray(listRes?.data)) {
                data = listRes.data;
              }
            }

            if (Array.isArray(data)) {
              for (const item of data) {
                const itemId = String(item.id || "");
                const itemLabel = extractLabel(item);
                if (itemId && itemLabel) {
                  state.cache.set(itemId, itemLabel);
                }
              }
            }
          } catch {
            /* best-effort bulk load; missing IDs fall through to bounded resolution */
          } finally {
            state.bulkLoaded = true;
            state.bulkInFlight = null;
          }
        })();
      }
      await state.bulkInFlight;
    }

    // 2. Collect already-cached pairs (returning the entire cached set ensures
    //    NameResolver's globalCache is warmed for every entry loaded in bulk)
    const results: [string, string][] = [];
    for (const [cachedId, cachedLabel] of state.cache.entries()) {
      results.push([cachedId, cachedLabel]);
    }

    // 3. Resolve any specifically requested IDs still absent from the persistent cache
    let missingIds = ids.filter(
      (id) => Boolean(id) && !state.cache.has(id) && !state.failedIds.has(id)
    );

    // 3a. If many IDs are missing (e.g. newly created items since initial bulk load
    //     or fallback list was truncated at 250), try chunked /lookup?ids=...
    if (missingIds.length > 1 && !justRanFullLookup) {
      const chunks: string[][] = [];
      for (let i = 0; i < missingIds.length; i += chunkSize) {
        chunks.push(missingIds.slice(i, i + chunkSize));
      }
      let chunkLookupSupported = true;
      for (const chunk of chunks) {
        if (!chunkLookupSupported) break;
        try {
          const res = await apiGet<Record<string, unknown>[]>(
            `${apiBase}/lookup${toQueryString({ ids: chunk.join(",") })}`
          );
          if (Array.isArray(res?.data)) {
            for (const item of res.data) {
              const itemId = String(item.id || "");
              const itemLabel = extractLabel(item);
              if (itemId && itemLabel) {
                state.cache.set(itemId, itemLabel);
                results.push([itemId, itemLabel]);
              }
            }
          } else {
            chunkLookupSupported = false;
          }
        } catch {
          chunkLookupSupported = false;
        }
      }
      missingIds = missingIds.filter(
        (id) => !state.cache.has(id) && !state.failedIds.has(id)
      );
    }

    // 3b. Bounded-concurrency fallback for any remaining IDs (e.g. soft-deleted or
    //     master endpoints without /lookup), capped at `maxConcurrency` in-flight calls.
    if (missingIds.length > 0) {
      await runWithConcurrency(missingIds, maxConcurrency, async (id) => {
        if (state.cache.has(id) || state.failedIds.has(id)) return;
        let pending = state.itemInFlight.get(id);
        if (!pending) {
          pending = (async (): Promise<string | null> => {
            try {
              const { data } = await apiGet<Record<string, unknown>>(`${apiBase}/${id}`);
              const label = data ? extractLabel(data) : "";
              if (label) {
                state.cache.set(id, label);
                return label;
              }
              state.failedIds.add(id);
              return null;
            } catch {
              state.failedIds.add(id);
              return null;
            } finally {
              state.itemInFlight.delete(id);
            }
          })();
          state.itemInFlight.set(id, pending);
        }
        const label = await pending;
        if (label) {
          results.push([id, label]);
        }
      });
    }

    return results;
  };
}
