/**
 * Global Audit Log Explorer for ERP_Main Control Plane (Phase 7).
 *
 * Provides a tamper-evident audit trail of all security, identity,
 * integration, and operational actions executed across the control plane.
 */

import { useCallback, useEffect, useRef, useState } from "react";
import { apiGetEnvelope, isAbortError } from "@/lib/api";
import { AppShell } from "@/components/AppShell";
import { LoadingSpinner, Banner, Modal, EmptyState } from "@/components/ui";
import { Pagination } from "@/components/Pagination";
import { ICONS } from "@/components/icons";
import type { GlobalAuditEvent } from "@/types";

export function GlobalAudit() {
  const [events, setEvents] = useState<GlobalAuditEvent[]>([]);
  const [totalRecords, setTotalRecords] = useState(0);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<unknown>(null);
  const requestSeqRef = useRef(0);

  // Filters & Pagination (server-side so all events are reachable beyond the per-request cap)
  const [search, setSearch] = useState("");
  const [categoryFilter, setCategoryFilter] = useState<string>("ALL");
  const [page, setPage] = useState(1);
  const [pageSize, setPageSize] = useState(25);

  // Detail Inspection Drawer
  const [selectedAudit, setSelectedAudit] = useState<GlobalAuditEvent | null>(null);

  const fetchAudit = useCallback(
    async (silent = false, signal?: AbortSignal) => {
      const seq = ++requestSeqRef.current;
      if (!silent) {
        setLoading(true);
      }
      setError(null);
      try {
        const params = new URLSearchParams();
        params.set("limit", String(pageSize));
        params.set("offset", String((page - 1) * pageSize));
        if (categoryFilter !== "ALL") {
          params.set("category", categoryFilter);
        }
        if (search.trim() !== "") {
          params.set("search", search.trim());
        }

        const res = await apiGetEnvelope<GlobalAuditEvent[]>(
          `/global/audit?${params.toString()}`,
          signal ? { signal } : undefined
        );
        if (seq !== requestSeqRef.current) return;
        const items = Array.isArray(res) ? res : Array.isArray(res?.data) ? res.data : [];
        const metaTotal = !Array.isArray(res) ? res?.meta?.pagination?.total_records : undefined;
        setEvents(items);
        setTotalRecords(typeof metaTotal === "number" ? metaTotal : items.length);
      } catch (err) {
        if (seq !== requestSeqRef.current || isAbortError(err)) return;
        setError(err);
      } finally {
        if (seq === requestSeqRef.current && !silent) {
          setLoading(false);
        }
      }
    },
    [page, pageSize, categoryFilter, search]
  );

  useEffect(() => {
    const controller = new AbortController();
    fetchAudit(false, controller.signal);

    // Conservative 30s monitoring poll that pauses when hidden
    const interval = setInterval(() => {
      if (document.visibilityState === "hidden") return;
      fetchAudit(true);
    }, 30000);

    const handleVisibilityChange = () => {
      if (document.visibilityState === "visible") {
        fetchAudit(true);
      }
    };
    document.addEventListener("visibilitychange", handleVisibilityChange);

    return () => {
      controller.abort();
      clearInterval(interval);
      document.removeEventListener("visibilitychange", handleVisibilityChange);
    };
  }, [fetchAudit]);

  const totalPages = Math.max(1, Math.ceil(totalRecords / pageSize));
  const startItem = totalRecords > 0 ? (page - 1) * pageSize + 1 : 0;
  const endItem = totalRecords > 0 ? Math.min((page - 1) * pageSize + events.length, totalRecords) : 0;

  return (
    <AppShell
      activeKey="audit"
      pageTitle="Global Audit Log"
    >
      <Banner error={error} />

      {/* Filter Bar */}
      <div
        className="card"
        style={{
          padding: "16px 20px",
          marginBottom: "20px",
          display: "flex",
          justifyContent: "space-between",
          alignItems: "center",
          flexWrap: "wrap",
          gap: "12px",
        }}
      >
        <div style={{ display: "flex", alignItems: "center", gap: "12px", flexWrap: "wrap", flex: 1 }}>
          <div style={{ position: "relative", minWidth: "260px", maxWidth: "400px" }}>
            <ICONS.search
              width={16}
              height={16}
              style={{ position: "absolute", left: "10px", top: "10px", color: "var(--color-muted)" }}
            />
            <input
              type="text"
              className="form-input"
              style={{ paddingLeft: "32px", height: "36px", width: "100%" }}
              placeholder="Search by event type, actor, or target..."
              value={search}
              onChange={(e) => {
                setSearch(e.target.value);
                setPage(1);
              }}
            />
          </div>

          <select
            aria-label="Filter by category"
            className="form-select"
            style={{ width: "auto", height: "36px" }}
            value={categoryFilter}
            onChange={(e) => {
              setCategoryFilter(e.target.value);
              setPage(1);
            }}
          >
            <option value="ALL">All Categories</option>
            <option value="IDENTITY">Identity &amp; Users</option>
            <option value="AUTHZ">Platform RBAC</option>
            <option value="SYSTEM">System &amp; Federation</option>
            <option value="INTEGRATION">Cross-ERP Integration</option>
            <option value="REPORTING">Reporting &amp; Reconciliation</option>
            <option value="SECURITY">Security Warnings</option>
          </select>
        </div>

        <div style={{ fontSize: "13px", color: "var(--color-muted)" }}>
          Showing <strong>{totalRecords === 0 ? 0 : `${startItem}–${endItem}`}</strong> of{" "}
          <strong>{totalRecords}</strong> logged control plane events
        </div>
      </div>

      {loading ? (
        <LoadingSpinner text="Loading global audit log..." />
      ) : events.length === 0 ? (
        <EmptyState
          title="No Audit Events Found"
          description={
            search || categoryFilter !== "ALL"
              ? "No audit records matched your current filters."
              : "No audit events recorded in the control plane yet."
          }
        />
      ) : (
        <div className="card" style={{ padding: 0, overflow: "hidden", marginBottom: "20px" }}>
          <div className="table-wrap">
            <table className="table">
              <thead>
                <tr>
                  <th>Timestamp</th>
                  <th>Event Type</th>
                  <th>Actor</th>
                  <th>Actor Type</th>
                  <th>Target Type</th>
                  <th>Target ID</th>
                  <th style={{ textAlign: "right" }}>Inspect</th>
                </tr>
              </thead>
              <tbody>
                {events.map((evt) => (
                  <tr key={evt.id}>
                    <td style={{ fontSize: "12px", color: "var(--color-muted)", whiteSpace: "nowrap" }}>
                      {new Date(evt.created_at || evt.occurred_at || "").toLocaleString([], {
                        dateStyle: "short",
                        timeStyle: "medium",
                      })}
                    </td>
                    <td>
                      <span style={{ fontWeight: 700, fontSize: "13px", color: "var(--color-primary)" }}>
                        {(evt.event_type || evt.action || "").replace(/_/g, " ")}
                      </span>
                    </td>
                    <td>
                      <span style={{ fontWeight: 600, fontSize: "13px" }}>
                        {evt.actor_label || evt.actor_email || "System"}
                      </span>
                    </td>
                    <td>
                      <span className="badge badge-neutral" style={{ textTransform: "uppercase", fontSize: "11px" }}>
                        {evt.actor_type}
                      </span>
                    </td>
                    <td style={{ fontSize: "13px" }}>{evt.target_type || "N/A"}</td>
                    <td>
                      <code style={{ fontSize: "11px", color: "var(--color-muted)" }}>
                        {evt.target_id ? `${evt.target_id.slice(0, 8)}...` : "—"}
                      </code>
                    </td>
                    <td style={{ textAlign: "right" }}>
                      <button
                        type="button"
                        className="btn btn-sm btn-secondary"
                        onClick={() => setSelectedAudit(evt)}
                      >
                        Inspect
                      </button>
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>

          <Pagination
            pagination={{
              current_page: page,
              total_pages: totalPages,
              total_records: totalRecords,
              page_size: pageSize,
              has_previous: page > 1,
              has_next: page < totalPages,
            }}
            pageSize={pageSize}
            pageSizeOptions={[25, 50, 100, 200, 500]}
            onPageChange={(p) => setPage(p)}
            onPageSizeChange={(size) => {
              setPageSize(size);
              setPage(1);
            }}
          />
        </div>
      )}

      {/* Audit Event Detail Drawer */}
      <Modal
        open={Boolean(selectedAudit)}
        onClose={() => setSelectedAudit(null)}
        title="Audit Event Inspection"
        variant="drawer"
        cardStyle={{ width: "520px" }}
      >
        {selectedAudit && (
          <div style={{ display: "flex", flexDirection: "column", gap: "16px", fontSize: "13px" }}>
            <div>
              <span className="drawer-detail-label">EVENT TYPE</span>
              <h3 style={{ margin: "4px 0 0", fontSize: "17px", color: "var(--color-primary)" }}>
                {(selectedAudit.event_type || selectedAudit.action || "").replace(/_/g, " ")}
              </h3>
            </div>

            <div className="drawer-detail-grid">
              <div className="drawer-detail-row">
                <span className="drawer-detail-label">TIMESTAMP</span>
                <div>{new Date(selectedAudit.created_at || selectedAudit.occurred_at || "").toLocaleString()}</div>
              </div>

              <div className="drawer-detail-row">
                <span className="drawer-detail-label">ACTOR</span>
                <div style={{ fontWeight: 600 }}>{selectedAudit.actor_label || selectedAudit.actor_email || "System"}</div>
                <div style={{ fontSize: "11px", color: "var(--color-muted)" }}>
                  Type: {selectedAudit.actor_type} &bull; ID: {selectedAudit.actor_id || "N/A"}
                </div>
              </div>

              <div className="drawer-detail-row">
                <span className="drawer-detail-label">TARGET ENTITY</span>
                <div>Type: <strong>{selectedAudit.target_type || "N/A"}</strong></div>
                {selectedAudit.target_id && (
                  <code style={{ fontSize: "11px" }}>UUID: {selectedAudit.target_id}</code>
                )}
              </div>

              <div className="drawer-detail-row" style={{ borderBottom: "none" }}>
                <span className="drawer-detail-label" style={{ marginBottom: "6px" }}>
                  AUDIT EVENT METADATA
                </span>
                <pre className="json-preview" style={{ maxHeight: "240px", overflow: "auto" }}>
                  {selectedAudit.details && Object.keys(selectedAudit.details).length > 0
                    ? JSON.stringify(selectedAudit.details, null, 2)
                    : "No structured metadata recorded with this audit entry."}
                </pre>
              </div>
            </div>

            <div style={{ display: "flex", justifyContent: "flex-end", marginTop: "12px" }}>
              <button type="button" className="btn btn-secondary" onClick={() => setSelectedAudit(null)}>
                Close
              </button>
            </div>
          </div>
        )}
      </Modal>
    </AppShell>
  );
}
