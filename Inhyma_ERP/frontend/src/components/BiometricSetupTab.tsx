import { useCallback, useEffect, useRef, useState } from "react";
import { useNavigate } from "react-router-dom";
import { apiDelete, apiGet, apiPatch, apiPost, apiPut } from "@/lib/api";
import { useToast } from "@/lib/toast";

export interface BiometricDevice {
  id: string;
  name: string;
  serial_number: string;
  vendor: string;
  location_id: string | null;
  location_name: string | null;
  direction: string;
  is_door_access: boolean;
  is_active: boolean;
  timezone: string;
  last_heartbeat_at: string | null;
  last_sync_at: string | null;
  is_online: boolean;
  enrollments_count: number;
  notes: string | null;
}

interface HybridPolicy {
  attendance_mode: "BIOMETRIC_OR_GEOFENCE" | "GEOFENCE_ONLY" | "BIOMETRIC_ONLY";
  door_debounce_seconds: number;
  pairing_rule: "FIRST_IN_LAST_OUT";
}

interface BiometricSetupTabProps {
  canConfigure: boolean;
  locations: Array<{ id: string; name: string; is_active?: boolean }>;
  onDevicesChanged?: () => void;
  onGoToAssignments?: () => void;
}

const VENDORS = ["GENERIC", "ZKTECO", "ESSL", "HIKVISION", "MATRIX", "SUPREMA"] as const;
const DIRECTIONS = ["BOTH", "IN", "OUT"] as const;

export function BiometricSetupTab({
  canConfigure,
  locations,
  onDevicesChanged,
  onGoToAssignments,
}: BiometricSetupTabProps) {
  const navigate = useNavigate();
  const toast = useToast();
  const toastRef = useRef(toast);
  toastRef.current = toast;

  const [policy, setPolicy] = useState<HybridPolicy>({
    attendance_mode: "BIOMETRIC_OR_GEOFENCE",
    door_debounce_seconds: 60,
    pairing_rule: "FIRST_IN_LAST_OUT",
  });
  const [savingPolicy, setSavingPolicy] = useState(false);

  const [devices, setDevices] = useState<BiometricDevice[]>([]);
  const [loading, setLoading] = useState(true);

  const [deviceModalOpen, setDeviceModalOpen] = useState(false);
  const [editingDevice, setEditingDevice] = useState<BiometricDevice | null>(null);
  const [deviceForm, setDeviceForm] = useState({
    name: "",
    serial_number: "",
    vendor: "GENERIC",
    location_id: "",
    direction: "BOTH",
    is_door_access: true,
    notes: "",
  });
  const [savingDevice, setSavingDevice] = useState(false);

  const [revealedCreds, setRevealedCreds] = useState<{
    deviceName: string;
    api_key: string;
    hmac_secret: string;
  } | null>(null);

  const loadAll = useCallback(async () => {
    setLoading(true);
    try {
      const [polRes, devRes] = await Promise.all([
        apiGet<any>("/hrms/attendance/policy"),
        apiGet<BiometricDevice[]>("/hrms/setup/biometric-devices"),
      ]);
      if (polRes?.data) {
        setPolicy({
          attendance_mode: polRes.data.attendance_mode || "BIOMETRIC_OR_GEOFENCE",
          door_debounce_seconds: Number(polRes.data.door_debounce_seconds ?? 60),
          pairing_rule: polRes.data.pairing_rule || "FIRST_IN_LAST_OUT",
        });
      }
      setDevices(Array.isArray(devRes?.data) ? devRes.data : []);
    } catch (err: any) {
      toastRef.current(err?.message || "Failed to load biometric configuration.", "error");
    } finally {
      setLoading(false);
    }
  }, []);

  useEffect(() => {
    loadAll();
  }, [loadAll]);

  const handleSavePolicy = async () => {
    setSavingPolicy(true);
    try {
      await apiPut("/hrms/attendance/policy", policy);
      toast("Biometric & geofence attendance policy saved.", "success");
    } catch (err: any) {
      toast(err?.message || "Failed to save policy.", "error");
    } finally {
      setSavingPolicy(false);
    }
  };

  const openAddDevice = () => {
    setEditingDevice(null);
    setDeviceForm({
      name: "",
      serial_number: "",
      vendor: "GENERIC",
      location_id: "",
      direction: "BOTH",
      is_door_access: true,
      notes: "",
    });
    setDeviceModalOpen(true);
  };

  const openEditDevice = (dev: BiometricDevice) => {
    setEditingDevice(dev);
    setDeviceForm({
      name: dev.name,
      serial_number: dev.serial_number,
      vendor: dev.vendor,
      location_id: dev.location_id || "",
      direction: dev.direction,
      is_door_access: dev.is_door_access,
      notes: dev.notes || "",
    });
    setDeviceModalOpen(true);
  };

  const handleSaveDevice = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!deviceForm.name.trim() || (!editingDevice && !deviceForm.serial_number.trim())) {
      toast("Device name and serial number are required.", "error");
      return;
    }
    setSavingDevice(true);
    try {
      const payload = {
        name: deviceForm.name.trim(),
        vendor: deviceForm.vendor,
        location_id: deviceForm.location_id || null,
        direction: deviceForm.direction,
        is_door_access: deviceForm.is_door_access,
        notes: deviceForm.notes || null,
      };
      if (editingDevice) {
        await apiPut(`/hrms/setup/biometric-devices/${editingDevice.id}`, payload);
        toast("Biometric machine updated.", "success");
      } else {
        const res = await apiPost<any>("/hrms/setup/biometric-devices", {
          ...payload,
          serial_number: deviceForm.serial_number.trim(),
        });
        toast("Biometric machine registered.", "success");
        if (res?.data?.api_key && res?.data?.hmac_secret) {
          setRevealedCreds({
            deviceName: res.data.name,
            api_key: res.data.api_key,
            hmac_secret: res.data.hmac_secret,
          });
        }
      }
      setDeviceModalOpen(false);
      await loadAll();
      onDevicesChanged?.();
    } catch (err: any) {
      toast(err?.message || "Failed to save biometric machine.", "error");
    } finally {
      setSavingDevice(false);
    }
  };

  const handleToggleDevice = async (dev: BiometricDevice) => {
    try {
      await apiPatch(`/hrms/setup/biometric-devices/${dev.id}/status`, { is_active: !dev.is_active });
      toast(dev.is_active ? "Machine disabled." : "Machine enabled.", "success");
      await loadAll();
      onDevicesChanged?.();
    } catch (err: any) {
      toast(err?.message || "Failed to update machine status.", "error");
    }
  };

  const handleRotateSecret = async (dev: BiometricDevice) => {
    if (
      !window.confirm(
        `Rotate API key & HMAC secret for "${dev.name}"? Any existing bridge using the old secret will stop working immediately.`
      )
    ) {
      return;
    }
    try {
      const res = await apiPost<any>(`/hrms/setup/biometric-devices/${dev.id}/rotate-secret`, {});
      if (res?.data?.api_key && res?.data?.hmac_secret) {
        setRevealedCreds({
          deviceName: dev.name,
          api_key: res.data.api_key,
          hmac_secret: res.data.hmac_secret,
        });
      }
      toast("Machine credentials rotated.", "success");
    } catch (err: any) {
      toast(err?.message || "Failed to rotate credentials.", "error");
    }
  };

  const handleDeleteDevice = async (dev: BiometricDevice) => {
    if (!window.confirm(`Remove biometric machine "${dev.name}"? Historical punch logs will be preserved.`)) return;
    try {
      await apiDelete(`/hrms/setup/biometric-devices/${dev.id}`);
      toast("Biometric machine removed.", "success");
      await loadAll();
      onDevicesChanged?.();
    } catch (err: any) {
      toast(err?.message || "Failed to delete machine.", "error");
    }
  };

  const formatLastSeen = (ts: string | null) => {
    if (!ts) return "Never";
    try {
      return new Date(ts).toLocaleString("en-IN", { timeZone: "Asia/Kolkata", hour12: true });
    } catch {
      return ts;
    }
  };

  return (
    <div className="hrms-tab-content" style={{ display: "flex", flexDirection: "column", gap: "18px" }}>
      {/* Info bar tying Biometric Machines -> Employee Location Assignment */}
      <div
        style={{
          padding: "12px 16px",
          borderRadius: "8px",
          background: "#eff6ff",
          border: "1px solid #bfdbfe",
          color: "#1e3a8a",
          fontSize: "13px",
          display: "flex",
          justifyContent: "space-between",
          alignItems: "center",
          gap: "12px",
          flexWrap: "wrap",
        }}
      >
        <span>
          <strong>Workflow:</strong> Configure your biometric machines here (just like <em>Geo Fencing</em>), assign both <strong>office locations &amp; biometric machines</strong> to employees in <strong>Employee Location Assignment</strong>, then use the standalone <strong>Door Simulator</strong> (with separate <strong>IN</strong> and <strong>OUT</strong> door readers) to test from this PC.
        </span>
        <div style={{ display: "flex", gap: "8px", flexWrap: "wrap" }}>
          {canConfigure && (
            <button
              type="button"
              className="btn btn-sm btn-secondary"
              onClick={() => navigate("/hrms/biometric-simulator")}
              data-testid="open-door-simulator-btn"
            >
              Open Door Simulator
            </button>
          )}
          {onGoToAssignments && (
            <button type="button" className="btn btn-sm btn-primary" onClick={onGoToAssignments}>
              Go to Employee Assignments →
            </button>
          )}
        </div>
      </div>

      {/* Section 1: Hybrid Attendance Policy */}
      <div className="card">
        <div className="card-header">
          <div>
            <h2 className="hrms-section-title">Biometric + Geofence Policy</h2>
            <div className="hrms-section-desc">
              Control whether employees can punch IN/OUT using their assigned biometric machine, assigned GPS geofence, or either.
            </div>
          </div>
          {canConfigure && (
            <button
              type="button"
              className="btn btn-primary"
              onClick={handleSavePolicy}
              disabled={savingPolicy}
              data-testid="save-biometric-policy-btn"
            >
              {savingPolicy ? "Saving..." : "Save Policy"}
            </button>
          )}
        </div>
        <div style={{ padding: "16px", display: "grid", gridTemplateColumns: "repeat(auto-fit, minmax(260px, 1fr))", gap: "16px" }}>
          <div>
            <label className="form-label">Attendance Mode</label>
            <select
              className="form-control"
              value={policy.attendance_mode}
              disabled={!canConfigure}
              onChange={(e) =>
                setPolicy((p) => ({
                  ...p,
                  attendance_mode: e.target.value as HybridPolicy["attendance_mode"],
                }))
              }
              data-testid="attendance-mode-select"
            >
              <option value="BIOMETRIC_OR_GEOFENCE">Biometric Machine OR Assigned Geofence (Recommended)</option>
              <option value="GEOFENCE_ONLY">Assigned Geofence Only</option>
              <option value="BIOMETRIC_ONLY">Biometric Machine Only</option>
            </select>
          </div>
          <div>
            <label className="form-label">Door Double-Tap Debounce (seconds)</label>
            <input
              type="number"
              className="form-control"
              min={0}
              max={600}
              value={policy.door_debounce_seconds}
              disabled={!canConfigure}
              onChange={(e) =>
                setPolicy((p) => ({ ...p, door_debounce_seconds: Math.max(0, Number(e.target.value || 0)) }))
              }
            />
          </div>
        </div>
      </div>

      {/* Section 2: Biometric Machines & Door Controllers */}
      <div className="card">
        <div className="card-header">
          <div>
            <h2 className="hrms-section-title">Biometric Machines &amp; Door Controllers</h2>
            <div className="hrms-section-desc">
              Register machines (ZKTeco, eSSL, Hikvision, Matrix, Suprema, or generic bridge). Raw fingerprint/face templates are never stored.
            </div>
          </div>
          {canConfigure && (
            <div style={{ display: "flex", gap: "8px", flexWrap: "wrap" }}>
              <button
                type="button"
                className="btn btn-secondary"
                onClick={() => navigate("/hrms/biometric-simulator")}
              >
                Open Door Simulator
              </button>
              <button type="button" className="btn btn-primary" onClick={openAddDevice} data-testid="add-biometric-device-btn">
                + Add Machine
              </button>
            </div>
          )}
        </div>
        <div className="table-responsive">
          <table className="table">
            <thead>
              <tr>
                <th>Machine</th>
                <th>Vendor / Direction</th>
                <th>Office Location</th>
                <th>Status</th>
                <th>Last Seen (IST)</th>
                <th>Assigned Employees</th>
                <th style={{ textAlign: "right" }}>Actions</th>
              </tr>
            </thead>
            <tbody>
              {loading ? (
                <tr>
                  <td colSpan={7} style={{ textAlign: "center", padding: "20px", color: "#64748b" }}>
                    Loading biometric machines...
                  </td>
                </tr>
              ) : devices.length === 0 ? (
                <tr>
                  <td colSpan={7} style={{ textAlign: "center", padding: "24px", color: "#64748b" }}>
                    No biometric machines configured yet. Click <strong>+ Add Machine</strong> to register one (then assign it to employees in <strong>Employee Location Assignment</strong> and test it from this PC).
                  </td>
                </tr>
              ) : (
                devices.map((dev) => (
                  <tr key={dev.id}>
                    <td>
                      <div style={{ fontWeight: 600 }}>{dev.name}</div>
                      <div style={{ fontSize: "12px", color: "#64748b" }}>SN: {dev.serial_number}</div>
                    </td>
                    <td>
                      <span className="hrms-badge hrms-badge-neutral">{dev.vendor}</span>{" "}
                      <span className="hrms-badge hrms-badge-info">{dev.direction}</span>
                      {dev.is_door_access && (
                        <div style={{ fontSize: "11px", color: "#475569", marginTop: "2px" }}>Door Access</div>
                      )}
                    </td>
                    <td>{dev.location_name || "Unassigned"}</td>
                    <td>
                      {!dev.is_active ? (
                        <span className="hrms-badge hrms-badge-danger">Disabled</span>
                      ) : dev.is_online ? (
                        <span className="hrms-badge hrms-badge-success">Online</span>
                      ) : (
                        <span className="hrms-badge hrms-badge-neutral">Offline</span>
                      )}
                    </td>
                    <td style={{ fontSize: "12.5px" }}>{formatLastSeen(dev.last_heartbeat_at || dev.last_sync_at)}</td>
                    <td>{dev.enrollments_count}</td>
                    <td style={{ textAlign: "right", whiteSpace: "nowrap" }}>
                      {canConfigure && (
                        <>
                          <button
                            type="button"
                            className="hrms-btn-action"
                            style={{ color: "#1d4ed8", fontWeight: 600 }}
                            disabled={!dev.is_active}
                            onClick={() => navigate(`/hrms/biometric-simulator?device_id=${encodeURIComponent(dev.id)}`)}
                            data-testid={`open-door-simulator-${dev.id}`}
                          >
                            Door Simulator
                          </button>{" "}
                          <button type="button" className="hrms-btn-action" onClick={() => openEditDevice(dev)}>Edit</button>{" "}
                          <button type="button" className="hrms-btn-action" onClick={() => handleRotateSecret(dev)}>Key</button>{" "}
                          <button type="button" className="hrms-btn-action" onClick={() => handleToggleDevice(dev)}>
                            {dev.is_active ? "Disable" : "Enable"}
                          </button>{" "}
                          <button type="button" className="hrms-btn-action btn-danger" onClick={() => handleDeleteDevice(dev)}>Delete</button>
                        </>
                      )}
                    </td>
                  </tr>
                ))
              )}
            </tbody>
          </table>
        </div>
      </div>

      {/* Add / Edit Machine Modal */}
      {deviceModalOpen && (
        <div className="hrms-modal-overlay" onClick={() => setDeviceModalOpen(false)}>
          <div className="hrms-modal-card" style={{ maxWidth: "520px" }} onClick={(e) => e.stopPropagation()}>
            <div className="hrms-modal-header">
              <h3>{editingDevice ? "Edit Biometric Machine" : "Register Biometric Machine"}</h3>
              <button type="button" className="hrms-btn-action" onClick={() => setDeviceModalOpen(false)}>✕</button>
            </div>
            <form onSubmit={handleSaveDevice} className="hrms-modal-form">
              <div className="hrms-modal-body" style={{ display: "flex", flexDirection: "column", gap: "12px" }}>
                <div>
                  <label className="form-label">Machine Name *</label>
                  <input
                    className="form-control"
                    required
                    value={deviceForm.name}
                    onChange={(e) => setDeviceForm((f) => ({ ...f, name: e.target.value }))}
                    placeholder="e.g. Thane Main Entrance Door"
                  />
                </div>
                {!editingDevice && (
                  <div>
                    <label className="form-label">Serial Number *</label>
                    <input
                      className="form-control"
                      required
                      value={deviceForm.serial_number}
                      onChange={(e) => setDeviceForm((f) => ({ ...f, serial_number: e.target.value }))}
                      placeholder="e.g. BIO-2026-0001"
                    />
                  </div>
                )}
                <div style={{ display: "grid", gridTemplateColumns: "1fr 1fr", gap: "12px" }}>
                  <div>
                    <label className="form-label">Vendor</label>
                    <select className="form-control" value={deviceForm.vendor} onChange={(e) => setDeviceForm((f) => ({ ...f, vendor: e.target.value }))}>
                      {VENDORS.map((v) => <option key={v} value={v}>{v}</option>)}
                    </select>
                  </div>
                  <div>
                    <label className="form-label">Direction</label>
                    <select className="form-control" value={deviceForm.direction} onChange={(e) => setDeviceForm((f) => ({ ...f, direction: e.target.value }))}>
                      {DIRECTIONS.map((d) => <option key={d} value={d}>{d}</option>)}
                    </select>
                  </div>
                </div>
                <div>
                  <label className="form-label">Office Location</label>
                  <select className="form-control" value={deviceForm.location_id} onChange={(e) => setDeviceForm((f) => ({ ...f, location_id: e.target.value }))}>
                    <option value="">-- Unassigned --</option>
                    {locations.filter((l) => l.is_active !== false).map((l) => (
                      <option key={l.id} value={l.id}>{l.name}</option>
                    ))}
                  </select>
                </div>
                <label style={{ display: "flex", alignItems: "center", gap: "8px", fontSize: "13px" }}>
                  <input
                    type="checkbox"
                    checked={deviceForm.is_door_access}
                    onChange={(e) => setDeviceForm((f) => ({ ...f, is_door_access: e.target.checked }))}
                  />
                  Door Access Control terminal (tracks GRANTED / DENIED access events)
                </label>
              </div>
              <div className="hrms-modal-footer">
                <button type="button" className="btn btn-secondary" onClick={() => setDeviceModalOpen(false)}>Cancel</button>
                <button type="submit" className="btn btn-primary" disabled={savingDevice}>
                  {savingDevice ? "Saving..." : editingDevice ? "Update Machine" : "Register Machine"}
                </button>
              </div>
            </form>
          </div>
        </div>
      )}

      {/* One-time Credentials Reveal Modal */}
      {revealedCreds && (
        <div className="hrms-modal-overlay" onClick={() => setRevealedCreds(null)}>
          <div className="hrms-modal-card" style={{ maxWidth: "560px" }} onClick={(e) => e.stopPropagation()}>
            <div className="hrms-modal-header">
              <h3>Machine Credentials — {revealedCreds.deviceName}</h3>
              <button type="button" className="hrms-btn-action" onClick={() => setRevealedCreds(null)}>✕</button>
            </div>
            <div className="hrms-modal-body" style={{ display: "flex", flexDirection: "column", gap: "12px" }}>
              <div style={{ padding: "10px 12px", background: "#fef2f2", border: "1px solid #fecaca", borderRadius: "6px", color: "#991b1b", fontSize: "12.5px" }}>
                Save these credentials now for when your real biometric machine connects. The HMAC secret is encrypted at rest and will <strong>not</strong> be shown again.
              </div>
              <div>
                <label className="form-label">X-Device-Key</label>
                <input className="form-control" readOnly value={revealedCreds.api_key} />
              </div>
              <div>
                <label className="form-label">HMAC-SHA256 Secret</label>
                <input className="form-control" readOnly value={revealedCreds.hmac_secret} />
              </div>
              <div style={{ fontSize: "12px", color: "#475569" }}>
                Push endpoint: <code>POST /api/v1/hrms/attendance/device-events</code><br />
                Signature: <code>X-Device-Signature = hex(HMAC-SHA256(secret, &quot;&#123;X-Device-Timestamp&#125;.&#123;raw_body&#125;&quot;))</code>
              </div>
            </div>
            <div className="hrms-modal-footer">
              <button type="button" className="btn btn-primary" onClick={() => setRevealedCreds(null)}>I Have Saved These</button>
            </div>
          </div>
        </div>
      )}
    </div>
  );
}
