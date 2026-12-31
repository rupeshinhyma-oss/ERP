import { useCallback, useEffect, useState } from "react";
import { apiGet, API_BASE } from "@/lib/api";
import { Auth } from "@/lib/auth";
import { useToast } from "@/lib/toast";
import { PunchLogDrawer } from "@/components/PunchLogDrawer";

interface ReportEmployeeRow {
  employee_id: string;
  emp_code: string;
  emp_name: string;
  emp_branch: string;
  emp_dept: string;
  is_exempt?: boolean;
  days_logged: number;
  present_days: number;
  absent_days: number;
  late_days: number;
  half_days: number;
  span_hours: string;
  inside_hours: string;
  outside_hours: string;
  overtime_hours: string;
  total_swipes: number;
  biometric_swipes: number;
  mobile_swipes: number;
  geofence_swipes: number;
  denied_attempts: number;
  debounced_taps: number;
  unpaired_days: number;
}

interface ReportSessionRow {
  date: string;
  emp_code: string;
  emp_name: string;
  session_no: number;
  in_time: string;
  out_time: string;
  duration_minutes: number;
  break_before_minutes: number;
  in_source: string;
  in_place: string;
  out_source: string;
  out_place: string;
  status: string;
}

interface ReportDeniedRow {
  date: string;
  time_ist: string;
  emp_code: string;
  emp_name: string;
  direction: string;
  method: string;
  device_name: string;
  denial_reason: string;
}

interface ReportSummaryPayload {
  start_date: string;
  end_date: string;
  can_view_overtime?: boolean;
  employees: ReportEmployeeRow[];
  totals: {
    employees: number;
    days_logged: number;
    inside_hours: string;
    outside_hours: string;
    total_swipes: number;
    biometric_swipes: number;
    geofence_swipes: number;
    denied_attempts: number;
    total_sessions: number;
    total_raw_logs: number;
  };
  recent_sessions: ReportSessionRow[];
  recent_denied_logs: ReportDeniedRow[];
}

interface AttendanceReportSummaryPanelProps {
  startDate: string;
  endDate: string;
  employeeId: string;
}

function fmtMins(mins?: number | null): string {
  const m = Math.max(0, Math.round(mins || 0));
  return `${Math.floor(m / 60)}h ${String(m % 60).padStart(2, "0")}m`;
}

export function AttendanceReportSummaryPanel({
  startDate,
  endDate,
  employeeId,
}: AttendanceReportSummaryPanelProps) {
  const toast = useToast();
  const [data, setData] = useState<ReportSummaryPayload | null>(null);
  const [loading, setLoading] = useState(false);
  const [view, setView] = useState<"summary" | "sessions" | "denied">("summary");
  const [drawerTarget, setDrawerTarget] = useState<{ employeeId: string; date: string } | null>(null);

  const load = useCallback(async () => {
    if (!startDate || !endDate || startDate > endDate) return;
    setLoading(true);
    try {
      const params = new URLSearchParams({ start_date: startDate, end_date: endDate });
      if (employeeId && employeeId !== "ALL") {
        params.set("employee_id", employeeId);
      }
      const res = await apiGet<ReportSummaryPayload>(`/hrms/attendance/report-summary?${params.toString()}`);
      setData(res?.data || null);
    } catch {
      setData(null);
    } finally {
      setLoading(false);
    }
  }, [startDate, endDate, employeeId]);

  useEffect(() => {
    load();
  }, [load]);

  const handleExportRawPunchLogs = async () => {
    try {
      const token = Auth.getAccessToken();
      const params = new URLSearchParams({ start_date: startDate, end_date: endDate, include_unmatched: "true" });
      if (employeeId && employeeId !== "ALL") params.set("employee_id", employeeId);
      const res = await fetch(`${API_BASE}/hrms/attendance/punch-logs/export?${params.toString()}`, {
        headers: { Authorization: token ? `Bearer ${token}` : "" },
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
      const url = window.URL.createObjectURL(blob);
      const a = document.createElement("a");
      a.href = url;
      a.download = `inhyma_punch_logs_${startDate}_to_${endDate}.xlsx`;
      document.body.appendChild(a);
      a.click();
      document.body.removeChild(a);
      setTimeout(() => window.URL.revokeObjectURL(url), 1000);
      toast("Raw IN/OUT punch log exported.", "success");
    } catch (err: any) {
      toast(err?.message || "Failed to export raw punch logs.", "error");
    }
  };

  return (
    <div className="card" style={{ marginTop: "20px" }} data-testid="attendance-report-preview-card">
      <div className="card-header" style={{ display: "flex", justifyContent: "space-between", alignItems: "center", flexWrap: "wrap", gap: "10px" }}>
        <div>
          <h3 className="hrms-section-title" style={{ margin: 0 }}>
            Live Biometric &amp; Attendance Report Preview
          </h3>
          <div className="hrms-section-desc">
            Period: <strong>{startDate}</strong> to <strong>{endDate}</strong> — includes entry/exit sessions, inside working time, out/break time, and door access denials.
          </div>
        </div>
        <div style={{ display: "flex", gap: "8px", flexWrap: "wrap" }}>
          <button type="button" className="btn btn-sm btn-secondary" onClick={load} disabled={loading}>
            {loading ? "Loading..." : "Refresh"}
          </button>
          <button type="button" className="btn btn-sm btn-secondary" onClick={handleExportRawPunchLogs}>
            Raw Punch Log (.xlsx)
          </button>
        </div>
      </div>

      <div style={{ padding: "16px 20px" }}>
        {/* KPI Totals */}
        <div style={{ display: "grid", gridTemplateColumns: "repeat(auto-fit, minmax(150px, 1fr))", gap: "10px", marginBottom: "16px" }}>
          <div style={{ padding: "10px 12px", borderRadius: "8px", border: "1px solid #e2e8f0", background: "#f8fafc" }}>
            <div style={{ fontSize: "11px", color: "#64748b", fontWeight: 600 }}>Employees</div>
            <div style={{ fontSize: "18px", fontWeight: 800, color: "#0f172a" }}>{data?.totals.employees ?? 0}</div>
          </div>
          <div style={{ padding: "10px 12px", borderRadius: "8px", border: "1px solid #a7f3d0", background: "#ecfdf5" }}>
            <div style={{ fontSize: "11px", color: "#065f46", fontWeight: 600 }}>Inside Working</div>
            <div style={{ fontSize: "18px", fontWeight: 800, color: "#065f46" }}>{data?.totals.inside_hours ?? "0h 00m"}</div>
          </div>
          <div style={{ padding: "10px 12px", borderRadius: "8px", border: "1px solid #fde68a", background: "#fffbeb" }}>
            <div style={{ fontSize: "11px", color: "#92400e", fontWeight: 600 }}>Out / Break Time</div>
            <div style={{ fontSize: "18px", fontWeight: 800, color: "#92400e" }}>{data?.totals.outside_hours ?? "0h 00m"}</div>
          </div>
          <div style={{ padding: "10px 12px", borderRadius: "8px", border: "1px solid #bfdbfe", background: "#eff6ff" }}>
            <div style={{ fontSize: "11px", color: "#1e40af", fontWeight: 600 }}>Valid Swipes</div>
            <div style={{ fontSize: "18px", fontWeight: 800, color: "#1e40af" }}>
              {data?.totals.total_swipes ?? 0}{" "}
              <span style={{ fontSize: "11px", fontWeight: 600 }}>
                (Door {data?.totals.biometric_swipes ?? 0} / GPS {data?.totals.geofence_swipes ?? 0})
              </span>
            </div>
          </div>
          <div style={{ padding: "10px 12px", borderRadius: "8px", border: "1px solid #fecaca", background: "#fef2f2" }}>
            <div style={{ fontSize: "11px", color: "#991b1b", fontWeight: 600 }}>Denied Access</div>
            <div style={{ fontSize: "18px", fontWeight: 800, color: "#991b1b" }}>{data?.totals.denied_attempts ?? 0}</div>
          </div>
        </div>

        {/* Sub-view Switcher */}
        <div style={{ display: "flex", gap: "8px", marginBottom: "12px", flexWrap: "wrap" }}>
          <button
            type="button"
            className={`btn btn-sm ${view === "summary" ? "btn-primary" : "btn-outline"}`}
            onClick={() => setView("summary")}
          >
            Employee Summary ({data?.employees.length ?? 0})
          </button>
          <button
            type="button"
            className={`btn btn-sm ${view === "sessions" ? "btn-primary" : "btn-outline"}`}
            onClick={() => setView("sessions")}
          >
            Recent Entry → Exit Sessions ({data?.recent_sessions.length ?? 0})
          </button>
          <button
            type="button"
            className={`btn btn-sm ${view === "denied" ? "btn-primary" : "btn-outline"}`}
            onClick={() => setView("denied")}
          >
            Denied Door Attempts ({data?.recent_denied_logs.length ?? 0})
          </button>
        </div>

        {loading ? (
          <div style={{ padding: "18px", textAlign: "center", color: "#64748b", fontSize: "13px" }}>
            Loading attendance &amp; biometric report...
          </div>
        ) : view === "summary" ? (
          <div className="table-responsive">
            <table className="table" style={{ fontSize: "12.5px" }}>
              <thead>
                <tr>
                  <th>Employee</th>
                  <th>P / A / L / HD</th>
                  <th>Span (IN–OUT)</th>
                  <th>Inside Working</th>
                  <th>Out / Break</th>
                  <th>Overtime</th>
                  <th>Swipes (Door / GPS)</th>
                  <th>Denied / Deb.</th>
                  <th>Action</th>
                </tr>
              </thead>
              <tbody>
                {!data?.employees?.length ? (
                  <tr>
                    <td colSpan={9} style={{ textAlign: "center", padding: "16px", color: "#64748b" }}>
                      No employee attendance records found for this range.
                    </td>
                  </tr>
                ) : (
                  data.employees.map((row) => (
                    <tr key={row.employee_id}>
                      <td>
                        <div style={{ fontWeight: 700, display: "flex", alignItems: "center", gap: "6px", flexWrap: "wrap" }}>
                          <span>{row.emp_name}</span>
                          {row.is_exempt && (
                            <span className="hrms-badge hrms-badge-success" style={{ fontSize: "10px", padding: "1px 6px" }}>
                              Exempt
                            </span>
                          )}
                        </div>
                        <div style={{ fontSize: "11px", color: "#64748b" }}>
                          {row.emp_code} • {row.emp_branch}
                        </div>
                      </td>
                      <td>
                        {row.present_days} / {row.absent_days} / {row.late_days} / {row.half_days}
                      </td>
                      <td>{row.span_hours}</td>
                      <td style={{ fontWeight: 700, color: "#065f46" }}>{row.inside_hours}</td>
                      <td style={{ color: "#92400e" }}>{row.outside_hours}</td>
                      <td>{data?.can_view_overtime === false ? "—" : row.overtime_hours}</td>
                      <td>
                        <strong>{row.total_swipes}</strong>{" "}
                        <span style={{ fontSize: "11px", color: "#64748b" }}>
                          ({row.biometric_swipes} / {row.geofence_swipes})
                        </span>
                      </td>
                      <td>
                        <span style={{ color: row.denied_attempts > 0 ? "#dc2626" : "#64748b" }}>
                          {row.denied_attempts}
                        </span>{" "}
                        / {row.debounced_taps}
                      </td>
                      <td>
                        <button
                          type="button"
                          className="hrms-btn-action"
                          style={{ color: "#1d4ed8", fontWeight: 600 }}
                          onClick={() => setDrawerTarget({ employeeId: row.employee_id, date: endDate })}
                        >
                          Day Log
                        </button>
                      </td>
                    </tr>
                  ))
                )}
              </tbody>
            </table>
          </div>
        ) : view === "sessions" ? (
          <div className="table-responsive">
            <table className="table" style={{ fontSize: "12.5px" }}>
              <thead>
                <tr>
                  <th>Date</th>
                  <th>Employee</th>
                  <th>#</th>
                  <th>Entry (IST)</th>
                  <th>Exit (IST)</th>
                  <th>Inside</th>
                  <th>Break Before</th>
                  <th>Source / Place</th>
                  <th>Status</th>
                </tr>
              </thead>
              <tbody>
                {!data?.recent_sessions?.length ? (
                  <tr>
                    <td colSpan={9} style={{ textAlign: "center", padding: "16px", color: "#64748b" }}>
                      No paired IN → OUT sessions in this range.
                    </td>
                  </tr>
                ) : (
                  data.recent_sessions.map((s, idx) => (
                    <tr key={`rs-${idx}`}>
                      <td>{s.date}</td>
                      <td>{s.emp_name}</td>
                      <td>{s.session_no}</td>
                      <td>{s.in_time}</td>
                      <td>{s.out_time}</td>
                      <td style={{ fontWeight: 600, color: "#065f46" }}>{fmtMins(s.duration_minutes)}</td>
                      <td style={{ color: "#92400e" }}>{s.break_before_minutes > 0 ? fmtMins(s.break_before_minutes) : "—"}</td>
                      <td>{s.in_source === s.out_source ? `${s.in_source} (${s.in_place})` : `${s.in_source} → ${s.out_source}`}</td>
                      <td>
                        <span className={`hrms-badge ${s.status === "CLOSED" ? "hrms-badge-neutral" : s.status === "OPEN" ? "hrms-badge-success" : "hrms-badge-danger"}`}>
                          {s.status}
                        </span>
                      </td>
                    </tr>
                  ))
                )}
              </tbody>
            </table>
          </div>
        ) : (
          <div className="table-responsive">
            <table className="table" style={{ fontSize: "12.5px" }}>
              <thead>
                <tr>
                  <th>Date</th>
                  <th>Time (IST)</th>
                  <th>Employee / Card</th>
                  <th>Dir</th>
                  <th>Method</th>
                  <th>Device</th>
                  <th>Denial Reason</th>
                </tr>
              </thead>
              <tbody>
                {!data?.recent_denied_logs?.length ? (
                  <tr>
                    <td colSpan={7} style={{ textAlign: "center", padding: "16px", color: "#64748b" }}>
                      No denied door access attempts in this range.
                    </td>
                  </tr>
                ) : (
                  data.recent_denied_logs.map((d, idx) => (
                    <tr key={`dn-${idx}`}>
                      <td>{d.date}</td>
                      <td>{d.time_ist}</td>
                      <td>{d.emp_name} ({d.emp_code})</td>
                      <td>{d.direction}</td>
                      <td>{d.method}</td>
                      <td>{d.device_name}</td>
                      <td><span className="hrms-badge hrms-badge-danger">{d.denial_reason}</span></td>
                    </tr>
                  ))
                )}
              </tbody>
            </table>
          </div>
        )}
      </div>

      <PunchLogDrawer
        isOpen={Boolean(drawerTarget)}
        onClose={() => setDrawerTarget(null)}
        employeeId={drawerTarget?.employeeId || null}
        targetDate={drawerTarget?.date || endDate}
      />
    </div>
  );
}
