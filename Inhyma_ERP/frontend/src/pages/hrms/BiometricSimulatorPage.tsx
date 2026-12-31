import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import { useNavigate, useSearchParams } from "react-router-dom";
import { AppShell } from "@/components/AppShell";
import { Breadcrumb } from "@/components/Breadcrumb";
import { apiDelete, apiGet, apiPost } from "@/lib/api";
import { useToast } from "@/lib/toast";
import "./hrms.css";

interface SimulatorDevice {
  id: string;
  name: string;
  serial_number: string;
  vendor: string;
  direction: string;
  is_door_access: boolean;
  is_active: boolean;
  location_name: string | null;
}

interface SimulatorEnrollment {
  id: string;
  user_id: string;
  employee_name: string;
  employee_code: string | null;
  device_id: string | null;
  device_name: string | null;
  device_user_id: string;
  rfid_card_no: string | null;
  is_active: boolean;
}

interface PunchSessionItem {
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

interface PunchLogItem {
  id: string;
  event_time: string;
  direction: string;
  resolved_direction: string | null;
  source: string;
  verification_method: string;
  device_name: string | null;
  access_result: string;
  denial_reason: string | null;
  is_debounced: boolean;
}

interface DayTimeline {
  employee_id: string;
  attendance_date: string;
  first_in: string | null;
  last_out: string | null;
  total_inside_minutes: number;
  total_outside_minutes: number;
  span_minutes: number;
  punch_count: number;
  has_unpaired_punch: boolean;
  sessions: PunchSessionItem[];
  logs: PunchLogItem[];
}

function getTodayIstDate(): string {
  return new Date().toLocaleDateString("en-CA", { timeZone: "Asia/Kolkata" });
}

function currentIstInputValue(): string {
  const now = new Date();
  const ist = new Date(now.toLocaleString("en-US", { timeZone: "Asia/Kolkata" }));
  const pad = (n: number) => String(n).padStart(2, "0");
  return `${ist.getFullYear()}-${pad(ist.getMonth() + 1)}-${pad(ist.getDate())}T${pad(ist.getHours())}:${pad(ist.getMinutes())}`;
}

function formatTimeIst(iso: string | null | undefined): string {
  if (!iso) return "—";
  try {
    return new Date(iso).toLocaleTimeString("en-IN", {
      timeZone: "Asia/Kolkata",
      hour: "2-digit",
      minute: "2-digit",
      second: "2-digit",
      hour12: true,
    });
  } catch {
    return iso;
  }
}

function fmtMins(mins?: number | null): string {
  const m = Math.max(0, Math.round(mins || 0));
  return `${Math.floor(m / 60)}h ${String(m % 60).padStart(2, "0")}m`;
}

function formatSourceShort(src?: string | null): string {
  if (src === "BIOMETRIC_TERMINAL") return "Door Machine";
  if (src === "MOBILE_BIOMETRIC") return "Mobile FP";
  if (src === "GEOFENCE") return "GPS Geofence";
  return src || "—";
}

export function BiometricSimulatorPage() {
  const navigate = useNavigate();
  const [searchParams] = useSearchParams();
  const toast = useToast();
  const toastRef = useRef(toast);
  toastRef.current = toast;

  const [devices, setDevices] = useState<SimulatorDevice[]>([]);
  const [enrollments, setEnrollments] = useState<SimulatorEnrollment[]>([]);
  const [loading, setLoading] = useState(true);

  const [selectedDeviceId, setSelectedDeviceId] = useState<string>(searchParams.get("device_id") || "");
  const [selectedEmployeeId, setSelectedEmployeeId] = useState<string>("");
  const [method, setMethod] = useState<"FINGERPRINT" | "FACE" | "RFID" | "PIN">("FINGERPRINT");
  const [timeMode, setTimeMode] = useState<"LIVE" | "CUSTOM">("LIVE");
  const [customTimeLocal, setCustomTimeLocal] = useState<string>(currentIstInputValue());
  const [clockText, setClockText] = useState<string>(() =>
    new Date().toLocaleTimeString("en-IN", { timeZone: "Asia/Kolkata", hour12: true })
  );

  const [busyReader, setBusyReader] = useState<"IN" | "OUT" | "CLEAR" | null>(null);
  const [timeline, setTimeline] = useState<DayTimeline | null>(null);
  const [loadingTimeline, setLoadingTimeline] = useState(false);

  const [flashBanner, setFlashBanner] = useState<{
    kind: "IN" | "OUT" | "DENIED";
    title: string;
    subtitle: string;
  } | null>(null);

  useEffect(() => {
    const id = window.setInterval(() => {
      setClockText(
        new Date().toLocaleTimeString("en-IN", { timeZone: "Asia/Kolkata", hour12: true })
      );
    }, 1000);
    return () => window.clearInterval(id);
  }, []);

  const loadConfig = useCallback(async () => {
    setLoading(true);
    try {
      const [devRes, enrRes] = await Promise.all([
        apiGet<SimulatorDevice[]>("/hrms/setup/biometric-devices"),
        apiGet<SimulatorEnrollment[]>("/hrms/setup/biometric-enrollments"),
      ]);
      const devList = (Array.isArray(devRes?.data) ? devRes.data : []).filter((d) => d.is_active);
      const enrList = (Array.isArray(enrRes?.data) ? enrRes.data : []).filter((e) => e.is_active);
      setDevices(devList);
      setEnrollments(enrList);

      const paramDevId = searchParams.get("device_id");
      const chosenDev =
        (paramDevId && devList.find((d) => d.id === paramDevId)) || devList[0] || null;
      if (chosenDev) {
        setSelectedDeviceId((prev) => (prev && devList.some((d) => d.id === prev) ? prev : chosenDev.id));
      }
    } catch (err: any) {
      toastRef.current(err?.message || "Failed to load biometric machines.", "error");
    } finally {
      setLoading(false);
    }
  }, [searchParams]);

  useEffect(() => {
    loadConfig();
  }, [loadConfig]);

  const selectedDevice = useMemo(
    () => devices.find((d) => d.id === selectedDeviceId) || null,
    [devices, selectedDeviceId]
  );

  const assignedEmployees = useMemo(() => {
    if (!selectedDevice) return [];
    const seen = new Set<string>();
    return enrollments
      .filter((e) => e.device_id === selectedDevice.id || e.device_id === null)
      .filter((e) => {
        if (seen.has(e.user_id)) return false;
        seen.add(e.user_id);
        return true;
      });
  }, [selectedDevice, enrollments]);

  useEffect(() => {
    if (assignedEmployees.length === 0) {
      setSelectedEmployeeId("");
      return;
    }
    if (!assignedEmployees.some((e) => e.user_id === selectedEmployeeId)) {
      setSelectedEmployeeId(assignedEmployees[0].user_id);
    }
  }, [assignedEmployees, selectedEmployeeId]);

  const activeDate = useMemo(() => {
    if (timeMode === "CUSTOM" && customTimeLocal && customTimeLocal.length >= 10) {
      return customTimeLocal.slice(0, 10);
    }
    return getTodayIstDate();
  }, [timeMode, customTimeLocal]);

  const loadTimeline = useCallback(async (empId: string, dt: string) => {
    if (!empId) {
      setTimeline(null);
      return;
    }
    setLoadingTimeline(true);
    try {
      const res = await apiGet<DayTimeline>(
        `/hrms/attendance/punch-logs?date=${encodeURIComponent(dt)}&employee_id=${encodeURIComponent(empId)}`
      );
      setTimeline(res?.data || null);
    } catch {
      setTimeline(null);
    } finally {
      setLoadingTimeline(false);
    }
  }, []);

  useEffect(() => {
    loadTimeline(selectedEmployeeId, activeDate);
  }, [selectedEmployeeId, activeDate, loadTimeline]);

  const isCurrentlyIn = useMemo(() => {
    if (!timeline || !timeline.sessions || timeline.sessions.length === 0) return false;
    return Boolean(timeline.sessions[timeline.sessions.length - 1]?.is_open);
  }, [timeline]);

  const selectedEmployee = useMemo(
    () => assignedEmployees.find((e) => e.user_id === selectedEmployeeId) || null,
    [assignedEmployees, selectedEmployeeId]
  );

  const handleScan = async (direction: "IN" | "OUT", accessResult: "GRANTED" | "DENIED" = "GRANTED") => {
    if (!selectedDevice || !selectedEmployeeId) {
      toastRef.current("Select an active machine and assigned employee first.", "error");
      return;
    }
    setBusyReader(direction);
    try {
      const eventTimeIso =
        timeMode === "CUSTOM" && customTimeLocal ? `${customTimeLocal}:00+05:30` : undefined;
      const res = await apiPost<any>(`/hrms/setup/biometric-devices/${selectedDevice.id}/simulate-event`, {
        user_id: selectedEmployeeId,
        direction,
        verification_method: method,
        access_result: accessResult,
        event_time: eventTimeIso,
        denial_reason: accessResult === "DENIED" ? "INVALID_FINGERPRINT" : null,
      });
      const data = res?.data;
      if (data?.timeline) {
        setTimeline(data.timeline);
      } else {
        await loadTimeline(selectedEmployeeId, activeDate);
      }
      const empLabel = data?.employee_name || selectedEmployee?.employee_name || "Employee";
      const timeLabel = timeMode === "CUSTOM" ? customTimeLocal.replace("T", " ") + " IST" : clockText;

      if (accessResult === "DENIED") {
        setFlashBanner({
          kind: "DENIED",
          title: `ACCESS DENIED — DOOR ${direction}`,
          subtitle: `${empLabel} at ${timeLabel} • Logged to audit trail (attendance unchanged)`,
        });
      } else if (direction === "IN") {
        setFlashBanner({
          kind: "IN",
          title: "ACCESS GRANTED — WELCOME IN",
          subtitle: `${empLabel} scanned IN on ${selectedDevice.name} (${method}) at ${timeLabel}`,
        });
      } else {
        setFlashBanner({
          kind: "OUT",
          title: "DOOR UNLOCKED — LOGGED OUT",
          subtitle: `${empLabel} scanned OUT on ${selectedDevice.name} (${method}) at ${timeLabel}`,
        });
      }
    } catch (err: any) {
      toastRef.current(err?.message || "Failed to send simulated door scan.", "error");
    } finally {
      setBusyReader(null);
    }
  };

  const applyPresetTime = (hhmm: string) => {
    const dt = activeDate || getTodayIstDate();
    setTimeMode("CUSTOM");
    setCustomTimeLocal(`${dt}T${hhmm}`);
  };

  const handleClearTodayLogs = async () => {
    const empLabel = selectedEmployee ? selectedEmployee.employee_name : "all employees";
    if (!window.confirm(`Clear test punch logs and attendance for ${empLabel} on ${activeDate}?`)) {
      return;
    }
    setBusyReader("CLEAR");
    try {
      const params = new URLSearchParams({ date: activeDate });
      if (selectedEmployeeId) params.set("employee_id", selectedEmployeeId);
      const res = await apiDelete<{ deleted_logs?: number; deleted_attendance?: number }>(
        `/hrms/setup/biometric-test-logs?${params.toString()}`
      );
      const msg =
        typeof res?.data?.deleted_logs === "number"
          ? `Cleared ${res.data.deleted_logs} punch log(s) and ${res.data.deleted_attendance ?? 0} attendance record(s).`
          : ((res as { message?: string } | null)?.message || "Test logs cleared.");
      toastRef.current(msg, "success");
      setFlashBanner(null);
      await loadTimeline(selectedEmployeeId, activeDate);
    } catch (err: any) {
      toastRef.current(err?.message || "Failed to clear test logs.", "error");
    } finally {
      setBusyReader(null);
    }
  };

  const readerCardBase: React.CSSProperties = {
    borderRadius: "18px",
    padding: "22px",
    background: "linear-gradient(160deg, #0f172a 0%, #1e293b 100%)",
    color: "#f8fafc",
    boxShadow: "0 18px 36px rgba(15, 23, 42, 0.25)",
    display: "flex",
    flexDirection: "column",
    gap: "16px",
    position: "relative",
    overflow: "hidden",
  };

  return (
    <AppShell activeKey="hrms-setup">
      <main className="page">
        <Breadcrumb trail={["HRMS", "Setup", "Door Machine Simulator"]} />

        <div className="page-header" style={{ display: "flex", justifyContent: "space-between", alignItems: "flex-start", flexWrap: "wrap", gap: "12px" }}>
          <div>
            <h1 className="page-title">Biometric Door Machine Simulator</h1>
            <p style={{ color: "#64748b", fontSize: "13.5px", margin: "4px 0 0" }}>
              Virtual wall-mounted <strong>IN</strong> and <strong>OUT</strong> door readers for PC testing. Every swipe feeds the real attendance &amp; punch-log engine — while keeping the Attendance page GPS button simple.
            </p>
          </div>
          <div style={{ display: "flex", gap: "8px", flexWrap: "wrap" }}>
            <button type="button" className="btn btn-secondary" onClick={() => navigate("/hrms/setup")}>
              ← Back to Setup
            </button>
            <button type="button" className="btn btn-secondary" onClick={() => navigate("/hrms/attendance")}>
              Open Attendance Page →
            </button>
            <button
              type="button"
              className="btn btn-secondary"
              style={{ color: "#dc2626", borderColor: "#fecaca" }}
              onClick={handleClearTodayLogs}
              disabled={busyReader !== null || loading}
              data-testid="sim-clear-logs-btn"
            >
              {busyReader === "CLEAR" ? "Clearing..." : `Clear Logs (${activeDate})`}
            </button>
          </div>
        </div>

        {/* Controls Bar */}
        <div className="card" style={{ marginBottom: "18px", padding: "16px" }}>
          {loading ? (
            <div style={{ color: "#64748b", fontSize: "13px" }}>Loading configured biometric machines...</div>
          ) : devices.length === 0 ? (
            <div style={{ padding: "14px", borderRadius: "8px", background: "#fffbeb", border: "1px solid #fcd34d", color: "#92400e", fontSize: "13px" }}>
              No active biometric machines found. Go to <strong>HRMS → Setup → Biometric &amp; Doors</strong> to add a machine first.
            </div>
          ) : (
            <div style={{ display: "grid", gridTemplateColumns: "repeat(auto-fit, minmax(210px, 1fr))", gap: "14px", alignItems: "end" }}>
              <div>
                <label className="form-label">Biometric Machine</label>
                <select
                  className="form-control"
                  value={selectedDeviceId}
                  onChange={(e) => setSelectedDeviceId(e.target.value)}
                  data-testid="sim-page-device-select"
                >
                  {devices.map((d) => (
                    <option key={d.id} value={d.id}>
                      {d.name} ({d.serial_number})
                    </option>
                  ))}
                </select>
              </div>
              <div>
                <label className="form-label">Assigned Employee</label>
                <select
                  className="form-control"
                  value={selectedEmployeeId}
                  onChange={(e) => setSelectedEmployeeId(e.target.value)}
                  disabled={assignedEmployees.length === 0}
                  data-testid="sim-page-employee-select"
                >
                  {assignedEmployees.length === 0 ? (
                    <option value="">No employees assigned to this machine</option>
                  ) : (
                    assignedEmployees.map((emp) => (
                      <option key={emp.user_id} value={emp.user_id}>
                        {emp.employee_name} ({emp.device_user_id})
                      </option>
                    ))
                  )}
                </select>
              </div>
              <div>
                <label className="form-label">Verification Method</label>
                <select
                  className="form-control"
                  value={method}
                  onChange={(e) => setMethod(e.target.value as any)}
                >
                  <option value="FINGERPRINT">Fingerprint</option>
                  <option value="FACE">Face Recognition</option>
                  <option value="RFID">RFID Card</option>
                  <option value="PIN">PIN Keypad</option>
                </select>
              </div>
              <div>
                <label className="form-label">Clock Mode</label>
                <div style={{ display: "flex", gap: "6px" }}>
                  <button
                    type="button"
                    className={`btn btn-sm ${timeMode === "LIVE" ? "btn-primary" : "btn-secondary"}`}
                    onClick={() => setTimeMode("LIVE")}
                    style={{ flex: 1 }}
                  >
                    Live Now
                  </button>
                  <button
                    type="button"
                    className={`btn btn-sm ${timeMode === "CUSTOM" ? "btn-primary" : "btn-secondary"}`}
                    onClick={() => {
                      setTimeMode("CUSTOM");
                      setCustomTimeLocal(currentIstInputValue());
                    }}
                    style={{ flex: 1 }}
                  >
                    Custom Time
                  </button>
                </div>
              </div>
            </div>
          )}

          {selectedDevice && (selectedDevice.direction === "IN" || selectedDevice.direction === "OUT") && (
            <div style={{ marginTop: "10px", fontSize: "12px", color: "#92400e", background: "#fffbeb", border: "1px solid #fde68a", padding: "6px 10px", borderRadius: "6px" }}>
              Note: This machine is configured as a single-direction <strong>{selectedDevice.direction}-only</strong> reader, so hardware ingest forces direction to <strong>{selectedDevice.direction}</strong>. Switch it to <strong>BOTH</strong> in Setup if you want both IN &amp; OUT buttons to log on this single machine.
            </div>
          )}

          {timeMode === "CUSTOM" && (
            <div style={{ marginTop: "12px", display: "flex", gap: "8px", alignItems: "center", flexWrap: "wrap" }}>
              <input
                type="datetime-local"
                className="form-control"
                style={{ width: "220px" }}
                value={customTimeLocal}
                onChange={(e) => setCustomTimeLocal(e.target.value)}
              />
              <span style={{ fontSize: "12px", color: "#64748b" }}>Quick shift presets:</span>
              <button type="button" className="btn btn-sm btn-secondary" onClick={() => applyPresetTime("10:25")}>10:25 AM</button>
              <button type="button" className="btn btn-sm btn-secondary" onClick={() => applyPresetTime("13:00")}>01:00 PM</button>
              <button type="button" className="btn btn-sm btn-secondary" onClick={() => applyPresetTime("13:45")}>01:45 PM</button>
              <button type="button" className="btn btn-sm btn-secondary" onClick={() => applyPresetTime("19:00")}>07:00 PM</button>
            </div>
          )}

          {!loading && selectedDevice && assignedEmployees.length === 0 && (
            <div style={{ marginTop: "12px", padding: "10px 14px", borderRadius: "8px", background: "#fffbeb", border: "1px solid #fcd34d", color: "#92400e", fontSize: "12.5px" }}>
              No employee is assigned to <strong>{selectedDevice.name}</strong> yet. Go to <strong>HRMS → Setup → Employee Location Assignment</strong>, click <strong>Assign / Edit</strong>, and check this machine.
            </div>
          )}
        </div>

        {/* Access Feedback Banner */}
        {flashBanner && (
          <div
            data-testid="sim-flash-banner"
            style={{
              marginBottom: "18px",
              padding: "14px 18px",
              borderRadius: "10px",
              display: "flex",
              justifyContent: "space-between",
              alignItems: "center",
              gap: "12px",
              background:
                flashBanner.kind === "IN"
                  ? "#ecfdf5"
                  : flashBanner.kind === "OUT"
                  ? "#eff6ff"
                  : "#fef2f2",
              border: `1px solid ${
                flashBanner.kind === "IN"
                  ? "#6ee7b7"
                  : flashBanner.kind === "OUT"
                  ? "#93c5fd"
                  : "#fca5a5"
              }`,
              color:
                flashBanner.kind === "IN"
                  ? "#065f46"
                  : flashBanner.kind === "OUT"
                  ? "#1e3a8a"
                  : "#991b1b",
            }}
          >
            <div>
              <div style={{ fontWeight: 800, fontSize: "14px" }}>{flashBanner.title}</div>
              <div style={{ fontSize: "12.5px", marginTop: "2px" }}>{flashBanner.subtitle}</div>
            </div>
            <button
              type="button"
              className="hrms-btn-action"
              onClick={() => setFlashBanner(null)}
              aria-label="Dismiss status banner"
            >
              ✕
            </button>
          </div>
        )}

        {/* Two Side-by-Side Physical Door Readers */}
        <div
          style={{
            display: "grid",
            gridTemplateColumns: "repeat(auto-fit, minmax(290px, 1fr))",
            gap: "20px",
            marginBottom: "22px",
          }}
        >
          {/* DOOR IN Reader */}
          <div style={{ ...readerCardBase, border: "2px solid #10b981" }} data-testid="door-in-reader">
            <div style={{ display: "flex", justifyContent: "space-between", alignItems: "center" }}>
              <div>
                <div style={{ fontSize: "11px", letterSpacing: "0.14em", textTransform: "uppercase", color: "#6ee7b7", fontWeight: 700 }}>
                  Entry Reader
                </div>
                <h2 style={{ margin: "2px 0 0", fontSize: "22px", fontWeight: 800, color: "#ffffff" }}>
                  DOOR IN
                </h2>
              </div>
              <span
                style={{
                  width: "14px",
                  height: "14px",
                  borderRadius: "999px",
                  background: "#10b981",
                  boxShadow: "0 0 12px #10b981",
                  display: "inline-block",
                }}
              />
            </div>

            <div
              style={{
                background: "rgba(15, 23, 42, 0.7)",
                border: "1px solid rgba(16, 185, 129, 0.35)",
                borderRadius: "10px",
                padding: "12px 14px",
                fontFamily: "ui-monospace, SFMono-Regular, Menlo, monospace",
                display: "flex",
                justifyContent: "space-between",
                alignItems: "center",
              }}
            >
              <span style={{ fontSize: "18px", fontWeight: 700, color: "#d1fae5" }}>
                {timeMode === "CUSTOM" ? customTimeLocal.slice(11, 16) : clockText}
              </span>
              <span style={{ fontSize: "11.5px", color: "#6ee7b7" }}>{method}</span>
            </div>

            <button
              type="button"
              onClick={() => handleScan("IN", "GRANTED")}
              disabled={busyReader !== null || !selectedDevice || !selectedEmployeeId}
              data-testid="door-in-btn"
              style={{
                width: "100%",
                padding: "22px 16px",
                borderRadius: "14px",
                border: "none",
                background: "linear-gradient(135deg, #059669 0%, #10b981 100%)",
                color: "#ffffff",
                fontWeight: 800,
                fontSize: "18px",
                letterSpacing: "0.06em",
                cursor: busyReader !== null || !selectedDevice || !selectedEmployeeId ? "not-allowed" : "pointer",
                opacity: busyReader !== null || !selectedDevice || !selectedEmployeeId ? 0.55 : 1,
                boxShadow: "0 10px 24px rgba(16, 185, 129, 0.35)",
              }}
            >
              {busyReader === "IN" ? "SCANNING..." : "SCAN IN (ENTER DOOR)"}
            </button>

            <div style={{ display: "flex", justifyContent: "space-between", alignItems: "center", fontSize: "12px", color: "#94a3b8" }}>
              <span>{selectedDevice ? `${selectedDevice.name}` : "No machine selected"}</span>
              <button
                type="button"
                onClick={() => handleScan("IN", "DENIED")}
                disabled={busyReader !== null || !selectedDevice || !selectedEmployeeId}
                style={{ background: "none", border: "none", color: "#fca5a5", cursor: "pointer", fontSize: "11.5px", textDecoration: "underline", padding: 0 }}
              >
                Test Denied Entry
              </button>
            </div>
          </div>

          {/* DOOR OUT Reader */}
          <div style={{ ...readerCardBase, border: "2px solid #f59e0b" }} data-testid="door-out-reader">
            <div style={{ display: "flex", justifyContent: "space-between", alignItems: "center" }}>
              <div>
                <div style={{ fontSize: "11px", letterSpacing: "0.14em", textTransform: "uppercase", color: "#fcd34d", fontWeight: 700 }}>
                  Exit Reader
                </div>
                <h2 style={{ margin: "2px 0 0", fontSize: "22px", fontWeight: 800, color: "#ffffff" }}>
                  DOOR OUT
                </h2>
              </div>
              <span
                style={{
                  width: "14px",
                  height: "14px",
                  borderRadius: "999px",
                  background: "#f59e0b",
                  boxShadow: "0 0 12px #f59e0b",
                  display: "inline-block",
                }}
              />
            </div>

            <div
              style={{
                background: "rgba(15, 23, 42, 0.7)",
                border: "1px solid rgba(245, 158, 11, 0.35)",
                borderRadius: "10px",
                padding: "12px 14px",
                fontFamily: "ui-monospace, SFMono-Regular, Menlo, monospace",
                display: "flex",
                justifyContent: "space-between",
                alignItems: "center",
              }}
            >
              <span style={{ fontSize: "18px", fontWeight: 700, color: "#fef3c7" }}>
                {timeMode === "CUSTOM" ? customTimeLocal.slice(11, 16) : clockText}
              </span>
              <span style={{ fontSize: "11.5px", color: "#fcd34d" }}>{method}</span>
            </div>

            <button
              type="button"
              onClick={() => handleScan("OUT", "GRANTED")}
              disabled={busyReader !== null || !selectedDevice || !selectedEmployeeId}
              data-testid="door-out-btn"
              style={{
                width: "100%",
                padding: "22px 16px",
                borderRadius: "14px",
                border: "none",
                background: "linear-gradient(135deg, #d97706 0%, #ef4444 100%)",
                color: "#ffffff",
                fontWeight: 800,
                fontSize: "18px",
                letterSpacing: "0.06em",
                cursor: busyReader !== null || !selectedDevice || !selectedEmployeeId ? "not-allowed" : "pointer",
                opacity: busyReader !== null || !selectedDevice || !selectedEmployeeId ? 0.55 : 1,
                boxShadow: "0 10px 24px rgba(239, 68, 68, 0.32)",
              }}
            >
              {busyReader === "OUT" ? "SCANNING..." : "SCAN OUT (EXIT DOOR)"}
            </button>

            <div style={{ display: "flex", justifyContent: "space-between", alignItems: "center", fontSize: "12px", color: "#94a3b8" }}>
              <span>{selectedDevice ? `${selectedDevice.name}` : "No machine selected"}</span>
              <button
                type="button"
                onClick={() => handleScan("OUT", "DENIED")}
                disabled={busyReader !== null || !selectedDevice || !selectedEmployeeId}
                style={{ background: "none", border: "none", color: "#fca5a5", cursor: "pointer", fontSize: "11.5px", textDecoration: "underline", padding: 0 }}
              >
                Test Denied Exit
              </button>
            </div>
          </div>
        </div>

        {/* Live Status & Paired IN -> OUT Timeline */}
        <div className="card" style={{ padding: "16px" }}>
          <div style={{ display: "flex", justifyContent: "space-between", alignItems: "center", flexWrap: "wrap", gap: "12px", marginBottom: "14px" }}>
            <div>
              <h2 className="hrms-section-title" style={{ margin: 0 }}>
                Live Door Status — {selectedEmployee?.employee_name || "No Employee"} ({activeDate})
              </h2>
              <div className="hrms-section-desc">
                Supports unlimited mid-day IN → OUT → IN → OUT cycles (lunch, tea breaks, meetings).
              </div>
            </div>
            <span
              data-testid="sim-presence-badge"
              style={{
                padding: "6px 14px",
                borderRadius: "999px",
                fontSize: "12.5px",
                fontWeight: 800,
                background: isCurrentlyIn ? "#dcfce7" : "#f1f5f9",
                color: isCurrentlyIn ? "#166534" : "#334155",
                border: `1px solid ${isCurrentlyIn ? "#86efac" : "#cbd5e1"}`,
              }}
            >
              {isCurrentlyIn ? "● INSIDE OFFICE" : "○ OUTSIDE OFFICE"}
            </span>
          </div>

          <div style={{ display: "grid", gridTemplateColumns: "repeat(auto-fit, minmax(140px, 1fr))", gap: "10px", marginBottom: "16px" }}>
            <div style={{ padding: "10px 12px", borderRadius: "8px", border: "1px solid #e2e8f0" }}>
              <div style={{ fontSize: "11px", color: "#64748b" }}>First IN</div>
              <div style={{ fontWeight: 700, fontSize: "14px" }}>{formatTimeIst(timeline?.first_in)}</div>
            </div>
            <div style={{ padding: "10px 12px", borderRadius: "8px", border: "1px solid #e2e8f0" }}>
              <div style={{ fontSize: "11px", color: "#64748b" }}>Last OUT</div>
              <div style={{ fontWeight: 700, fontSize: "14px" }}>{formatTimeIst(timeline?.last_out)}</div>
            </div>
            <div style={{ padding: "10px 12px", borderRadius: "8px", border: "1px solid #a7f3d0", background: "#ecfdf5" }}>
              <div style={{ fontSize: "11px", color: "#065f46" }}>Inside Time</div>
              <div style={{ fontWeight: 700, fontSize: "14px", color: "#065f46" }}>{fmtMins(timeline?.total_inside_minutes)}</div>
            </div>
            <div style={{ padding: "10px 12px", borderRadius: "8px", border: "1px solid #fde68a", background: "#fffbeb" }}>
              <div style={{ fontSize: "11px", color: "#92400e" }}>Out / Break</div>
              <div style={{ fontWeight: 700, fontSize: "14px", color: "#92400e" }}>{fmtMins(timeline?.total_outside_minutes)}</div>
            </div>
            <div style={{ padding: "10px 12px", borderRadius: "8px", border: "1px solid #bfdbfe", background: "#eff6ff" }}>
              <div style={{ fontSize: "11px", color: "#1e40af" }}>Total Swipes</div>
              <div style={{ fontWeight: 700, fontSize: "14px", color: "#1e40af" }}>{timeline?.punch_count ?? 0}</div>
            </div>
          </div>

          {loadingTimeline ? (
            <div style={{ color: "#64748b", fontSize: "13px" }}>Refreshing timeline...</div>
          ) : (
            <div style={{ display: "grid", gridTemplateColumns: "repeat(auto-fit, minmax(320px, 1fr))", gap: "16px" }}>
              <div>
                <h3 style={{ fontSize: "13.5px", fontWeight: 700, margin: "0 0 8px" }}>
                  Paired IN → OUT Sessions ({timeline?.sessions?.length || 0})
                </h3>
                {!timeline?.sessions?.length ? (
                  <div style={{ fontSize: "12.5px", color: "#64748b", padding: "10px", background: "#f8fafc", borderRadius: "6px" }}>
                    No paired sessions yet. Click <strong>SCAN IN</strong> to enter the office.
                  </div>
                ) : (
                  <table className="table" style={{ fontSize: "12.5px" }}>
                    <thead>
                      <tr>
                        <th>IN</th>
                        <th>OUT</th>
                        <th>Duration</th>
                        <th>State</th>
                      </tr>
                    </thead>
                    <tbody>
                      {timeline.sessions.map((s, idx) => (
                        <tr key={`sess-${idx}`}>
                          <td>{formatTimeIst(s.in_time)}</td>
                          <td>{s.is_open ? "Still inside" : formatTimeIst(s.out_time)}</td>
                          <td>{s.is_open ? "—" : fmtMins(s.duration_minutes)}</td>
                          <td>
                            {s.is_open ? (
                              <span className="hrms-badge hrms-badge-success">OPEN</span>
                            ) : s.is_unpaired_out ? (
                              <span className="hrms-badge hrms-badge-danger">UNPAIRED OUT</span>
                            ) : (
                              <span className="hrms-badge hrms-badge-neutral">CLOSED</span>
                            )}
                          </td>
                        </tr>
                      ))}
                    </tbody>
                  </table>
                )}
              </div>

              <div>
                <h3 style={{ fontSize: "13.5px", fontWeight: 700, margin: "0 0 8px" }}>
                  Raw Door &amp; Punch Events ({timeline?.logs?.length || 0})
                </h3>
                {!timeline?.logs?.length ? (
                  <div style={{ fontSize: "12.5px", color: "#64748b", padding: "10px", background: "#f8fafc", borderRadius: "6px" }}>
                    No raw swipes recorded for this date.
                  </div>
                ) : (
                  <table className="table" style={{ fontSize: "12.5px" }}>
                    <thead>
                      <tr>
                        <th>Time (IST)</th>
                        <th>Dir</th>
                        <th>Source</th>
                        <th>Result</th>
                      </tr>
                    </thead>
                    <tbody>
                      {timeline.logs.map((l) => (
                        <tr key={l.id}>
                          <td>{formatTimeIst(l.event_time)}</td>
                          <td>
                            <strong>{l.resolved_direction || l.direction}</strong>
                            {l.is_debounced && <span style={{ marginLeft: "4px", fontSize: "10.5px", color: "#b45309" }}>(Debounced)</span>}
                          </td>
                          <td>{formatSourceShort(l.source)} • {l.verification_method}</td>
                          <td>
                            {l.access_result === "DENIED" ? (
                              <span className="hrms-badge hrms-badge-danger">DENIED</span>
                            ) : (
                              <span className="hrms-badge hrms-badge-success">GRANTED</span>
                            )}
                          </td>
                        </tr>
                      ))}
                    </tbody>
                  </table>
                )}
              </div>
            </div>
          )}
        </div>
      </main>
    </AppShell>
  );
}
