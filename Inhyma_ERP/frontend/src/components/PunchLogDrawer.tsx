import { useEffect, useState } from "react";
import { apiGet, API_BASE } from "@/lib/api";
import { Auth } from "@/lib/auth";

export interface PunchLogEntry {
  id: string;
  event_time: string;
  direction: string;
  resolved_direction: string | null;
  source: string;
  verification_method: string;
  device_name: string | null;
  access_result: string;
  denial_reason: string | null;
  location_name: string | null;
  distance_meters: number | null;
  accuracy_meters: number | null;
  is_debounced: boolean;
}

export interface PunchSessionPair {
  in_time: string | null;
  out_time: string | null;
  duration_minutes: number;
  in_source: string | null;
  out_source: string | null;
  in_device_name: string | null;
  out_device_name: string | null;
  is_open: boolean;
  is_unpaired_out: boolean;
}

interface DailyTimeline {
  employee_id: string;
  attendance_date: string;
  first_in: string | null;
  last_out: string | null;
  total_inside_minutes: number;
  total_outside_minutes: number;
  span_minutes: number;
  punch_count: number;
  has_unpaired_punch: boolean;
  sessions: PunchSessionPair[];
  logs: PunchLogEntry[];
}

export function formatPunchSourceLabel(source?: string | null): string {
  switch ((source || "").toUpperCase()) {
    case "BIOMETRIC_TERMINAL":
      return "Biometric Machine";
    case "MOBILE_BIOMETRIC":
      return "Mobile FP (Test)";
    case "GEOFENCE":
      return "Office Geofence";
    case "REGULARIZATION":
      return "Regularized";
    default:
      return source || "—";
  }
}

function fmtTime(ts?: string | null): string {
  if (!ts) return "—";
  try {
    return new Date(ts).toLocaleTimeString("en-IN", {
      timeZone: "Asia/Kolkata",
      hour: "2-digit",
      minute: "2-digit",
      second: "2-digit",
      hour12: true,
    });
  } catch {
    return ts;
  }
}

function fmtMins(mins?: number | null): string {
  const m = Math.max(0, Math.round(mins || 0));
  return `${Math.floor(m / 60)}h ${String(m % 60).padStart(2, "0")}m`;
}

interface PunchLogDrawerProps {
  isOpen: boolean;
  onClose: () => void;
  employeeId?: string | null;
  targetDate: string;
  title?: string;
}

export function PunchLogDrawer({ isOpen, onClose, employeeId, targetDate, title }: PunchLogDrawerProps) {
  const [timeline, setTimeline] = useState<DailyTimeline | null>(null);
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState<string | null>(null);

  useEffect(() => {
    if (!isOpen || !targetDate) return;
    let cancelled = false;
    setLoading(true);
    setError(null);
    const params = new URLSearchParams({ date: targetDate });
    if (employeeId) params.set("employee_id", employeeId);
    apiGet<DailyTimeline>(`/hrms/attendance/punch-logs?${params.toString()}`)
      .then((res) => {
        if (!cancelled) setTimeline(res?.data || null);
      })
      .catch((err: any) => {
        if (!cancelled) setError(err?.message || "Failed to load IN/OUT punch logs.");
      })
      .finally(() => {
        if (!cancelled) setLoading(false);
      });
    return () => {
      cancelled = true;
    };
  }, [isOpen, employeeId, targetDate]);

  if (!isOpen) return null;

  const handleExport = async () => {
    try {
      const token = Auth.getAccessToken();
      const params = new URLSearchParams({ start_date: targetDate, end_date: targetDate });
      if (employeeId) params.set("employee_id", employeeId);
      const res = await fetch(`${API_BASE}/hrms/attendance/punch-logs/export?${params.toString()}`, {
        headers: token ? { Authorization: `Bearer ${token}` } : {},
      });
      if (!res.ok) {
        let msg = `Export failed (HTTP ${res.status})`;
        try {
          const errJson = await res.json();
          msg = errJson.detail || errJson.message || errJson.errors?.[0]?.message || msg;
        } catch {
          // ignore non-JSON body
        }
        throw new Error(msg);
      }
      const blob = await res.blob();
      const url = URL.createObjectURL(blob);
      const a = document.createElement("a");
      a.href = url;
      a.download = `punch_logs_${targetDate}.xlsx`;
      document.body.appendChild(a);
      a.click();
      document.body.removeChild(a);
      setTimeout(() => URL.revokeObjectURL(url), 1000);
    } catch (err: any) {
      setError(err?.message || "Could not export punch logs.");
    }
  };

  return (
    <div className="hrms-modal-overlay" onClick={onClose} style={{ justifyContent: "flex-end", padding: 0 }}>
      <div
        role="dialog"
        aria-modal="true"
        onClick={(e) => e.stopPropagation()}
        style={{
          width: "min(620px, 100vw)",
          height: "100vh",
          background: "#fff",
          display: "flex",
          flexDirection: "column",
          boxShadow: "-8px 0 28px rgba(15, 23, 42, 0.16)",
        }}
      >
        <div className="hrms-modal-header" style={{ borderBottom: "1px solid #e2e8f0" }}>
          <div>
            <h3 style={{ margin: 0 }}>{title || `IN / OUT Punch Log — ${targetDate}`}</h3>
            <div style={{ fontSize: "12px", color: "#64748b", marginTop: "2px" }}>
              Raw door swipes, biometric punches & geofence fallback events (IST)
            </div>
          </div>
          <div style={{ display: "flex", gap: "8px" }}>
            <button type="button" className="btn btn-sm btn-secondary" onClick={handleExport}>Export .xlsx</button>
            <button type="button" className="hrms-btn-action" onClick={onClose}>✕</button>
          </div>
        </div>

        <div style={{ flex: 1, overflowY: "auto", padding: "16px", display: "flex", flexDirection: "column", gap: "16px" }}>
          {loading ? (
            <div style={{ color: "#64748b", padding: "20px", textAlign: "center" }}>Loading IN/OUT timeline...</div>
          ) : error ? (
            <div style={{ color: "#b91c1c", background: "#fef2f2", padding: "12px", borderRadius: "8px" }}>{error}</div>
          ) : !timeline ? (
            <div style={{ color: "#64748b" }}>No data.</div>
          ) : (
            <>
              <div style={{ display: "grid", gridTemplateColumns: "repeat(4, 1fr)", gap: "10px" }}>
                <div style={{ background: "#f8fafc", padding: "10px", borderRadius: "8px", border: "1px solid #e2e8f0" }}>
                  <div style={{ fontSize: "11px", color: "#64748b" }}>First IN</div>
                  <div style={{ fontWeight: 700, fontSize: "13px" }}>{fmtTime(timeline.first_in)}</div>
                </div>
                <div style={{ background: "#f8fafc", padding: "10px", borderRadius: "8px", border: "1px solid #e2e8f0" }}>
                  <div style={{ fontSize: "11px", color: "#64748b" }}>Last OUT</div>
                  <div style={{ fontWeight: 700, fontSize: "13px" }}>{fmtTime(timeline.last_out)}</div>
                </div>
                <div style={{ background: "#ecfdf5", padding: "10px", borderRadius: "8px", border: "1px solid #a7f3d0" }}>
                  <div style={{ fontSize: "11px", color: "#047857" }}>Inside Time</div>
                  <div style={{ fontWeight: 700, fontSize: "13px", color: "#065f46" }}>{fmtMins(timeline.total_inside_minutes)}</div>
                </div>
                <div style={{ background: "#fffbeb", padding: "10px", borderRadius: "8px", border: "1px solid #fde68a" }}>
                  <div style={{ fontSize: "11px", color: "#b45309" }}>Out / Break</div>
                  <div style={{ fontWeight: 700, fontSize: "13px", color: "#92400e" }}>{fmtMins(timeline.total_outside_minutes)}</div>
                </div>
              </div>

              {timeline.has_unpaired_punch && (
                <div style={{ padding: "8px 12px", borderRadius: "6px", background: "#fef2f2", border: "1px solid #fecaca", color: "#991b1b", fontSize: "12.5px" }}>
                  Unpaired IN/OUT swipe detected for this day. Please review the raw timeline below.
                </div>
              )}

              <div>
                <h4 style={{ margin: "0 0 8px", fontSize: "13.5px" }}>Paired IN → OUT Sessions ({timeline.sessions.length})</h4>
                {timeline.sessions.length === 0 ? (
                  <div style={{ fontSize: "12.5px", color: "#64748b" }}>No paired sessions yet.</div>
                ) : (
                  <table className="table" style={{ fontSize: "12.5px" }}>
                    <thead>
                      <tr>
                        <th>IN</th>
                        <th>OUT</th>
                        <th>Duration</th>
                        <th>Source</th>
                      </tr>
                    </thead>
                    <tbody>
                      {timeline.sessions.map((s, idx) => (
                        <tr key={`sess-${idx}`}>
                          <td>{fmtTime(s.in_time)}</td>
                          <td>{s.is_open ? <span style={{ color: "#2563eb", fontWeight: 600 }}>Open</span> : fmtTime(s.out_time)}</td>
                          <td>{s.is_open || s.is_unpaired_out ? "—" : fmtMins(s.duration_minutes)}</td>
                          <td>
                            {formatPunchSourceLabel(s.in_source || s.out_source)}
                            {s.in_device_name || s.out_device_name ? ` (${s.in_device_name || s.out_device_name})` : ""}
                          </td>
                        </tr>
                      ))}
                    </tbody>
                  </table>
                )}
              </div>

              <div>
                <h4 style={{ margin: "0 0 8px", fontSize: "13.5px" }}>Raw Punch & Door Events ({timeline.logs.length})</h4>
                {timeline.logs.length === 0 ? (
                  <div style={{ fontSize: "12.5px", color: "#64748b" }}>No punch events recorded for this date.</div>
                ) : (
                  <table className="table" style={{ fontSize: "12.5px" }}>
                    <thead>
                      <tr>
                        <th>Time</th>
                        <th>Dir</th>
                        <th>Source / Method</th>
                        <th>Result</th>
                      </tr>
                    </thead>
                    <tbody>
                      {timeline.logs.map((l) => (
                        <tr key={l.id} style={{ opacity: l.is_debounced ? 0.6 : 1 }}>
                          <td style={{ whiteSpace: "nowrap" }}>{fmtTime(l.event_time)}</td>
                          <td>
                            <span className={`hrms-badge ${(l.resolved_direction || l.direction) === "IN" ? "hrms-badge-success" : "hrms-badge-info"}`}>
                              {l.resolved_direction || l.direction}
                            </span>
                          </td>
                          <td>
                            <div>{formatPunchSourceLabel(l.source)} · {l.verification_method}</div>
                            <div style={{ fontSize: "11px", color: "#64748b" }}>
                              {l.device_name || l.location_name || ""}
                              {l.distance_meters != null ? ` • ${l.distance_meters}m` : ""}
                              {l.is_debounced ? " • Debounced" : ""}
                            </div>
                          </td>
                          <td>
                            {l.access_result === "GRANTED" ? (
                              <span className="hrms-badge hrms-badge-success">GRANTED</span>
                            ) : (
                              <div>
                                <span className="hrms-badge hrms-badge-danger">DENIED</span>
                                {l.denial_reason && <div style={{ fontSize: "11px", color: "#991b1b" }}>{l.denial_reason}</div>}
                              </div>
                            )}
                          </td>
                        </tr>
                      ))}
                    </tbody>
                  </table>
                )}
              </div>
            </>
          )}
        </div>
      </div>
    </div>
  );
}
