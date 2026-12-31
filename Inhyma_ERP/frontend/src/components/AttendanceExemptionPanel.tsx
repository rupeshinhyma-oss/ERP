import { useCallback, useEffect, useState } from "react";
import { apiDelete, apiGet, apiPost, apiPut } from "@/lib/api";
import { useToast } from "@/lib/toast";

interface ExemptionRow {
  id: string;
  employee_id: string;
  employee_name: string;
  employee_code: string | null;
  reason: string;
  notes: string | null;
  exempt_from: string | null;
  exempt_to: string | null;
  is_active: boolean;
}

interface EmployeeOption {
  id: string;
  full_name?: string;
  display_name?: string;
  first_name?: string;
  last_name?: string;
  employee_code?: string;
  email?: string;
}

interface AttendanceExemptionPanelProps {
  employees: EmployeeOption[];
  canConfigure: boolean;
}

export function AttendanceExemptionPanel({ employees, canConfigure }: AttendanceExemptionPanelProps) {
  const toast = useToast();
  const [rows, setRows] = useState<ExemptionRow[]>([]);
  const [loading, setLoading] = useState(true);
  const [saving, setSaving] = useState(false);

  const [form, setForm] = useState({
    employee_id: "",
    reason: "Executive / Management Exemption",
    exempt_from: "",
    exempt_to: "",
    notes: "",
  });

  const load = useCallback(async () => {
    setLoading(true);
    try {
      const res = await apiGet<ExemptionRow[]>("/hrms/attendance/exemptions");
      setRows(Array.isArray(res?.data) ? res.data : []);
    } catch (err: any) {
      toast(err?.message || "Failed to load attendance exemptions.", "error");
    } finally {
      setLoading(false);
    }
  }, [toast]);

  useEffect(() => {
    load();
  }, []); // eslint-disable-line react-hooks/exhaustive-deps

  const handleAdd = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!form.employee_id) {
      toast("Select an employee to exempt.", "error");
      return;
    }
    if (form.exempt_from && form.exempt_to && form.exempt_from > form.exempt_to) {
      toast("From date cannot be after To date.", "error");
      return;
    }
    setSaving(true);
    try {
      await apiPost("/hrms/attendance/exemptions", {
        employee_id: form.employee_id,
        reason: form.reason.trim() || "Executive / Management Exemption",
        exempt_from: form.exempt_from || null,
        exempt_to: form.exempt_to || null,
        notes: form.notes.trim() || null,
      });
      toast("Employee added to attendance exemption.", "success");
      setForm({ employee_id: "", reason: "Executive / Management Exemption", exempt_from: "", exempt_to: "", notes: "" });
      await load();
    } catch (err: any) {
      toast(err?.message || "Failed to add exemption.", "error");
    } finally {
      setSaving(false);
    }
  };

  const handleToggle = async (row: ExemptionRow) => {
    try {
      await apiPut(`/hrms/attendance/exemptions/${row.id}`, { is_active: !row.is_active });
      toast(row.is_active ? "Exemption paused." : "Exemption re-activated.", "success");
      await load();
    } catch (err: any) {
      toast(err?.message || "Failed to update exemption.", "error");
    }
  };

  const handleRemove = async (row: ExemptionRow) => {
    if (!window.confirm(`Remove attendance exemption for "${row.employee_name}"?`)) return;
    try {
      await apiDelete(`/hrms/attendance/exemptions/${row.id}`);
      toast("Attendance exemption removed.", "success");
      await load();
    } catch (err: any) {
      toast(err?.message || "Failed to remove exemption.", "error");
    }
  };

  return (
    <div className="card" data-testid="attendance-exemption-panel">
      <div className="card-header">
        <div>
          <h2 className="hrms-section-title">Attendance Exemption</h2>
          <div className="hrms-section-desc">
            Exempted employees are always recorded as <strong>Complete / Present</strong> on working days in calendars &amp; reports — with <strong>0 Absent, 0 Late, 0 Early Exit, and 0 Half Day</strong>.
          </div>
        </div>
      </div>

      <div style={{ padding: "20px", display: "flex", flexDirection: "column", gap: "18px" }}>
        {canConfigure && (
          <form
            onSubmit={handleAdd}
            style={{
              background: "#f8fafc",
              border: "1px solid #e2e8f0",
              borderRadius: "10px",
              padding: "16px",
              display: "grid",
              gridTemplateColumns: "repeat(auto-fit, minmax(190px, 1fr))",
              gap: "12px",
              alignItems: "end",
            }}
          >
            <div>
              <label className="hrms-field-label">Employee *</label>
              <select
                className="hrms-field-input"
                value={form.employee_id}
                onChange={(e) => setForm((f) => ({ ...f, employee_id: e.target.value }))}
                required
                data-testid="exemption-employee-select"
              >
                <option value="">-- Select Employee --</option>
                {employees.map((emp) => (
                  <option key={emp.id} value={emp.id}>
                    {emp.display_name || emp.full_name || `${emp.first_name || ""} ${emp.last_name || ""}`.trim() || emp.email}
                    {emp.employee_code ? ` (${emp.employee_code})` : ""}
                  </option>
                ))}
              </select>
            </div>
            <div>
              <label className="hrms-field-label">Reason *</label>
              <input
                className="hrms-field-input"
                value={form.reason}
                onChange={(e) => setForm((f) => ({ ...f, reason: e.target.value }))}
                placeholder="e.g. Director / Field Role"
                required
                data-testid="exemption-reason-input"
              />
            </div>
            <div>
              <label className="hrms-field-label">From Date (optional)</label>
              <input
                type="date"
                className="hrms-field-input"
                value={form.exempt_from}
                onChange={(e) => setForm((f) => ({ ...f, exempt_from: e.target.value }))}
              />
            </div>
            <div>
              <label className="hrms-field-label">To Date (optional)</label>
              <input
                type="date"
                className="hrms-field-input"
                value={form.exempt_to}
                onChange={(e) => setForm((f) => ({ ...f, exempt_to: e.target.value }))}
              />
            </div>
            <div>
              <button
                type="submit"
                className="btn btn-primary"
                disabled={saving}
                data-testid="exemption-add-btn"
                style={{ width: "100%" }}
              >
                {saving ? "Adding..." : "+ Add Exemption"}
              </button>
            </div>
          </form>
        )}

        <div className="table-responsive">
          <table className="table">
            <thead>
              <tr>
                <th>Employee</th>
                <th>Reason</th>
                <th>Effective Period</th>
                <th>Status</th>
                {canConfigure && <th style={{ textAlign: "right" }}>Actions</th>}
              </tr>
            </thead>
            <tbody>
              {loading ? (
                <tr>
                  <td colSpan={canConfigure ? 5 : 4} style={{ textAlign: "center", padding: "18px", color: "#64748b" }}>
                    Loading attendance exemptions...
                  </td>
                </tr>
              ) : rows.length === 0 ? (
                <tr>
                  <td colSpan={canConfigure ? 5 : 4} style={{ textAlign: "center", padding: "22px", color: "#64748b" }}>
                    No employees are currently exempted from attendance penalties.
                  </td>
                </tr>
              ) : (
                rows.map((r) => (
                  <tr key={r.id}>
                    <td>
                      <div style={{ fontWeight: 600 }}>{r.employee_name}</div>
                      <div style={{ fontSize: "12px", color: "#64748b" }}>{r.employee_code || r.employee_id.slice(0, 8)}</div>
                    </td>
                    <td>{r.reason}</td>
                    <td>
                      {!r.exempt_from && !r.exempt_to
                        ? "Always (Indefinite)"
                        : `${r.exempt_from || "Start"} → ${r.exempt_to || "Ongoing"}`}
                    </td>
                    <td>
                      {r.is_active ? (
                        <span className="hrms-badge hrms-badge-success">Exempt Active</span>
                      ) : (
                        <span className="hrms-badge hrms-badge-neutral">Paused</span>
                      )}
                    </td>
                    {canConfigure && (
                      <td style={{ textAlign: "right", whiteSpace: "nowrap" }}>
                        <button type="button" className="hrms-btn-action" onClick={() => handleToggle(r)}>
                          {r.is_active ? "Pause" : "Enable"}
                        </button>{" "}
                        <button type="button" className="hrms-btn-action btn-danger" onClick={() => handleRemove(r)}>
                          Remove
                        </button>
                      </td>
                    )}
                  </tr>
                ))
              )}
            </tbody>
          </table>
        </div>
      </div>
    </div>
  );
}
