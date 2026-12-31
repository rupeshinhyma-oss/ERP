import { useState, useEffect, useCallback, useMemo } from "react";
import { useSearchParams } from "react-router-dom";
import { AppShell } from "@/components/AppShell";
import { Breadcrumb } from "@/components/Breadcrumb";
import { IconClock, IconCalendar, IconCheckSquare, IconSettings } from "@/components/icons";
import { apiGet, apiPost, apiPatch, apiPut } from "@/lib/api";
import { useAuth } from "@/lib/hooks";
import { PunchLogDrawer, formatPunchSourceLabel } from "@/components/PunchLogDrawer";
import { AttendanceExemptionPanel } from "@/components/AttendanceExemptionPanel";
import { OvertimeSettingsPanel } from "@/components/OvertimeSettingsPanel";
import "./hrms.css";

// ---------------------------------------------------------------------------
// TypeScript Interfaces
// ---------------------------------------------------------------------------
interface AttendancePolicy {
  id: string;
  shift_name: string;
  shift_start_time: string;
  shift_end_time: string;
  weekly_off: string;
  payroll_cycle: string;
  geofence_radius_meters: number;

  enable_grace: boolean;
  grace_period_minutes: number;
  grace_end_time: string;

  enable_late_marks: boolean;
  late_start_time: string;
  count_late_monthly: boolean;
  monthly_late_limit: number;
  third_late_action: string;

  enable_direct_half_day: boolean;
  direct_half_day_time: string;
  half_day_threshold_minutes: number;

  enable_early_exit: boolean;
  early_exit_buffer_minutes: number;
  mark_early_exit: boolean;
  auto_regularization_early_exit: boolean;

  missing_punch_out: boolean;
  missing_punch_in: boolean;
  auto_mark_irregular: boolean;
  require_regularization: boolean;

  consecutive_late_warning: boolean;
  auto_email_notification: boolean;
  auto_manager_notification: boolean;
  holiday_overtime: boolean;
  weekend_overtime: boolean;
  flexible_shift: boolean;
  grace_extension: boolean;
  attendance_mode?: string;
  allow_mobile_biometric_punch?: boolean;
  door_debounce_seconds?: number;
  enable_overtime?: boolean;
  overtime_after_minutes?: number;
  overtime_multiplier?: number;
}

interface AssignedOffice {
  id: string;
  name: string;
  address: string;
  latitude: number;
  longitude: number;
  radius_meters: number;
}

interface AttendanceRecord {
  id: string;
  employee_id: string;
  attendance_date: string;
  punch_in: string | null;
  punch_out: string | null;
  is_currently_in?: boolean;
  status: string;
  working_minutes: number;
  late_minutes: number;
  early_exit_minutes: number;
  office_location_id: string | null;
  office_name: string | null;
  latitude: number | null;
  longitude: number | null;
  punch_in_distance: number | null;
  punch_out_distance: number | null;
  punch_in_accuracy_meters?: number | null;
  punch_out_accuracy_meters?: number | null;
  punch_in_source?: string | null;
  punch_out_source?: string | null;
  total_inside_minutes?: number | null;
  total_outside_minutes?: number | null;
  punch_count?: number;
  has_unpaired_punch?: boolean;
  overtime_minutes?: number;
  can_view_overtime?: boolean;
  is_exempt?: boolean;
  is_irregular: boolean;
  regularization_status: string;
  regularization_reason?: string | null;
  regularization_note?: string | null;
  can_regularize: boolean;
}

interface TodayAttendanceResponse {
  id?: string | null;
  employee_id?: string | null;
  attendance_date: string;
  punched_in: boolean;
  punched_out: boolean;
  is_currently_in?: boolean;
  status: string;
  punch_in: string | null;
  punch_out: string | null;
  total_hours: string;
  working_minutes: number;
  late_minutes: number;
  early_exit_minutes: number;
  office_location_id?: string | null;
  office_name?: string | null;
  assigned_office?: AssignedOffice | null;
  permitted_offices?: AssignedOffice[];
  attendance_mode?: string;
  allow_mobile_biometric_punch?: boolean;
  can_mobile_biometric_punch?: boolean;
  punch_in_source?: string | null;
  punch_out_source?: string | null;
  total_inside_minutes?: number;
  total_outside_minutes?: number;
  punch_count?: number;
  has_unpaired_punch?: boolean;
  overtime_minutes?: number;
  can_view_overtime?: boolean;
  is_exempt?: boolean;
  is_irregular: boolean;
  regularization_status: string;
  can_regularize: boolean;
  attendance_record?: AttendanceRecord | null;
}

// Centralized GPS Accuracy Policy
export interface GpsAccuracyPolicy {
  HIGH_CONFIDENCE_THRESHOLD: number;
  GOOD_THRESHOLD: number;
  WARNING_THRESHOLD: number;
  PROMINENT_WARNING_THRESHOLD: number;
  MAX_ACCEPTABLE_THRESHOLD: number;
}

export const GPS_ACCURACY_POLICY: GpsAccuracyPolicy = {
  HIGH_CONFIDENCE_THRESHOLD: 10,
  GOOD_THRESHOLD: 25,
  WARNING_THRESHOLD: 50,
  PROMINENT_WARNING_THRESHOLD: 100,
  MAX_ACCEPTABLE_THRESHOLD: 100,
};

export type AccuracyLevel = "high" | "good" | "warning" | "prominent_warning" | "unacceptable";

export function evaluateGpsAccuracy(accuracyMeters: number | null | undefined): {
  level: AccuracyLevel;
  label: string;
  isAcceptable: boolean;
  message?: string;
  badgeStyle: { background: string; color: string; border?: string };
} {
  if (accuracyMeters === null || accuracyMeters === undefined || isNaN(accuracyMeters)) {
    return {
      level: "good",
      label: "GPS Acquired",
      isAcceptable: true,
      badgeStyle: { background: "#e0f2fe", color: "#0369a1" },
    };
  }
  if (accuracyMeters <= GPS_ACCURACY_POLICY.HIGH_CONFIDENCE_THRESHOLD) {
    return {
      level: "high",
      label: `High Confidence (±${Math.round(accuracyMeters)}m)`,
      isAcceptable: true,
      badgeStyle: { background: "#dcfce7", color: "#15803d", border: "1px solid #86efac" },
    };
  }
  if (accuracyMeters <= GPS_ACCURACY_POLICY.GOOD_THRESHOLD) {
    return {
      level: "good",
      label: `Good Accuracy (±${Math.round(accuracyMeters)}m)`,
      isAcceptable: true,
      badgeStyle: { background: "#e0f2fe", color: "#0369a1", border: "1px solid #7dd3fc" },
    };
  }
  if (accuracyMeters <= GPS_ACCURACY_POLICY.WARNING_THRESHOLD) {
    return {
      level: "warning",
      label: `Moderate Accuracy (±${Math.round(accuracyMeters)}m)`,
      isAcceptable: true,
      message: `GPS accuracy is moderate (±${Math.round(accuracyMeters)}m). Stand near a window or open area for better precision.`,
      badgeStyle: { background: "#fef3c7", color: "#92400e", border: "1px solid #fcd34d" },
    };
  }
  if (accuracyMeters <= GPS_ACCURACY_POLICY.PROMINENT_WARNING_THRESHOLD) {
    return {
      level: "prominent_warning",
      label: `Weak Signal (±${Math.round(accuracyMeters)}m)`,
      isAcceptable: true,
      message: `Warning: Weak GPS signal (±${Math.round(accuracyMeters)}m). Reading is imprecise. Consider clicking Refresh GPS.`,
      badgeStyle: { background: "#ffedd5", color: "#9a3412", border: "1px solid #fdba74" },
    };
  }
  if (accuracyMeters > 500) {
    return {
      level: "unacceptable",
      label: `Coarse Accuracy (±${Math.round(accuracyMeters)}m)`,
      isAcceptable: false,
      message: `GPS accuracy is coarse (±${Math.round(accuracyMeters)}m). Please enable Precise Location in your device browser settings.`,
      badgeStyle: { background: "#fee2e2", color: "#991b1b", border: "1px solid #fca5a5" },
    };
  }
  return {
    level: "unacceptable",
    label: `Poor Accuracy (±${Math.round(accuracyMeters)}m)`,
    isAcceptable: false,
    message: `GPS accuracy is too poor (±${Math.round(accuracyMeters)}m). Geofence validation requires accuracy within ${GPS_ACCURACY_POLICY.MAX_ACCEPTABLE_THRESHOLD}m. Please move to an open area and click Refresh GPS.`,
    badgeStyle: { background: "#fee2e2", color: "#991b1b", border: "1px solid #fca5a5" },
  };
}

interface CalendarDay {
  date: string;
  day_number: number;
  day_name: string;
  status: string;
  punch_in: string | null;
  punch_out: string | null;
  working_minutes: number | null;
  late_minutes: number;
  early_exit_minutes: number;
  is_irregular: boolean;
  regularization_status: string;
  can_regularize: boolean;
  attendance_id: string | null;
  holiday_name?: string | null;
  leave_type_name?: string | null;
  overtime_minutes?: number;
  can_view_overtime?: boolean;
  is_exempt?: boolean;
}

interface RegularizationItem {
  id: string;
  employee_id: string;
  employee_name: string;
  employee_email?: string | null;
  attendance_record_id?: string | null;
  attendance_date: string;
  request_type: string;
  reason: string;
  notes?: string | null;
  punch_in?: string | null;
  punch_out?: string | null;
  punch_in_time?: string | null;
  punch_out_time?: string | null;
  total_hours?: string | null;
  status: "PENDING" | "APPROVED" | "REJECTED" | "CANCELLED";
  regularization_status?: string | null;
  regularization_reason?: string | null;
  submitted_at: string;
  reviewed_at?: string | null;
  reviewed_by?: string | null;
  reviewed_by_name?: string | null;
  manager_remarks?: string | null;
  action_taken?: string | null;
}

// ---------------------------------------------------------------------------
// Helpers: Timing Formats and Computations
// ---------------------------------------------------------------------------
export const TIMEZONE_IST = "Asia/Kolkata";

export function formatDateTimeIST(
  dateVal: string | Date | null | undefined,
  options?: Intl.DateTimeFormatOptions
): string {
  if (!dateVal) return "—";
  try {
    const d = typeof dateVal === "string" ? new Date(dateVal) : dateVal;
    if (isNaN(d.getTime())) return typeof dateVal === "string" ? dateVal : "—";
    return d.toLocaleTimeString("en-IN", {
      timeZone: TIMEZONE_IST,
      hour: "2-digit",
      minute: "2-digit",
      hour12: true,
      ...options,
    });
  } catch {
    return "—";
  }
}

export function formatDateIST(
  dateVal: string | Date | null | undefined,
  options?: Intl.DateTimeFormatOptions
): string {
  if (!dateVal) return "—";
  try {
    const d = typeof dateVal === "string" ? new Date(dateVal) : dateVal;
    if (isNaN(d.getTime())) return typeof dateVal === "string" ? dateVal : "—";
    return d.toLocaleDateString("en-IN", {
      timeZone: TIMEZONE_IST,
      weekday: "short",
      day: "numeric",
      month: "short",
      year: "numeric",
      ...options,
    });
  } catch {
    return "—";
  }
}

function formatTime12h(timeStr: string): string {
  if (!timeStr) return "—";
  const parts = timeStr.trim().split(":");
  if (parts.length < 2) return timeStr;
  let h = parseInt(parts[0], 10);
  const m = parseInt(parts[1], 10);
  if (isNaN(h) || isNaN(m)) return timeStr;
  const ampm = h >= 12 ? "PM" : "AM";
  h = h % 12 || 12;
  return `${h}:${String(m).padStart(2, "0")} ${ampm}`;
}

function convertTo24h(timeStr: string): string {
  if (!timeStr) return "10:30";
  const clean = timeStr.trim();
  const match = clean.match(/^(\d{1,2}):(\d{2})(?::\d{2})?\s*(AM|PM)?$/i);
  if (!match) return clean.slice(0, 5);
  let h = parseInt(match[1], 10);
  const m = match[2];
  const meridiem = match[3]?.toUpperCase();
  if (meridiem === "PM" && h < 12) h += 12;
  if (meridiem === "AM" && h === 12) h = 0;
  return `${String(h).padStart(2, "0")}:${m}`;
}

function calculateGraceAndLateTimings(shiftStart: string, graceMins: number) {
  try {
    const [shStr, smStr] = (shiftStart || "10:30").split(":");
    const sh = parseInt(shStr, 10);
    const sm = parseInt(smStr, 10);
    if (isNaN(sh) || isNaN(sm)) return { graceEnd: "10:45", lateStart: "10:46" };
    const total = sh * 60 + sm + (graceMins || 0);
    const geh = Math.floor(total / 60) % 24;
    const gem = total % 60;
    const lTotal = total + 1;
    const lsh = Math.floor(lTotal / 60) % 24;
    const lsm = lTotal % 60;
    return {
      graceEnd: `${String(geh).padStart(2, "0")}:${String(gem).padStart(2, "0")}`,
      lateStart: `${String(lsh).padStart(2, "0")}:${String(lsm).padStart(2, "0")}`,
    };
  } catch {
    return { graceEnd: "10:45", lateStart: "10:46" };
  }
}

function calculateTotalHoursLive(inTime: string, outTime: string): string {
  if (!inTime || !outTime) return "—";
  const parseMins = (t: string): number | null => {
    if (!t) return null;
    const clean = t.trim();
    const match = clean.match(/^(\d{1,2}):(\d{2})(?::\d{2})?\s*(AM|PM)?$/i);
    if (!match) return null;
    let h = parseInt(match[1], 10);
    const m = parseInt(match[2], 10);
    const meridiem = match[3]?.toUpperCase();
    if (meridiem === "PM" && h < 12) h += 12;
    if (meridiem === "AM" && h === 12) h = 0;
    return h * 60 + m;
  };

  const inMins = parseMins(inTime);
  const outMins = parseMins(outTime);
  if (inMins === null || outMins === null || outMins <= inMins) {
    return "—";
  }
  const diff = outMins - inMins;
  const hours = Math.floor(diff / 60);
  const mins = diff % 60;
  return `${hours}h${String(mins).padStart(2, "0")}m`;
}

// ---------------------------------------------------------------------------
// Haversine Distance Calculation (Client-side mirror of backend)
// ---------------------------------------------------------------------------
function calculateHaversineDistance(
  lat1: number,
  lon1: number,
  lat2: number,
  lon2: number
): number {
  const R = 6371000; // Radius of Earth in meters
  const toRad = (deg: number) => (deg * Math.PI) / 180;
  const dLat = toRad(lat2 - lat1);
  const dLon = toRad(lon2 - lon1);
  const a =
    Math.sin(dLat / 2) * Math.sin(dLat / 2) +
    Math.cos(toRad(lat1)) * Math.cos(toRad(lat2)) * Math.sin(dLon / 2) * Math.sin(dLon / 2);
  const c = 2 * Math.atan2(Math.sqrt(a), Math.sqrt(1 - a));
  return R * c;
}

// Format duration in seconds to HH:MM:SS
function formatDuration(totalSeconds: number): string {
  const s = Math.max(0, Math.floor(totalSeconds));
  const hours = Math.floor(s / 3600);
  const minutes = Math.floor((s % 3600) / 60);
  const seconds = s % 60;
  return `${String(hours).padStart(2, "0")}:${String(minutes).padStart(2, "0")}:${String(seconds).padStart(2, "0")}`;
}

function AllCalendarSkeletonTable() {
  return (
    <div className="hrms-all-cal-table-wrap">
      <table className="hrms-all-cal-table">
        <thead>
          <tr>
            <th className="th-sticky-emp" style={{ minWidth: "220px", textAlign: "left" }}>
              Employee Details
            </th>
            <th style={{ minWidth: "38px", textAlign: "center" }}>P</th>
            <th style={{ minWidth: "38px", textAlign: "center" }}>A</th>
            <th style={{ minWidth: "38px", textAlign: "center" }}>L</th>
            <th style={{ minWidth: "38px", textAlign: "center" }}>HD</th>
            <th style={{ minWidth: "55px", textAlign: "center" }}>Hrs</th>
            {Array.from({ length: 30 }).map((_, i) => (
              <th key={i} style={{ minWidth: "38px", textAlign: "center" }}>{i + 1}</th>
            ))}
          </tr>
        </thead>
        <tbody>
          {Array.from({ length: 6 }).map((_, rIdx) => (
            <tr key={`cal-skel-${rIdx}`} className="skeleton-row" aria-hidden="true">
              <td className="td-sticky-emp" style={{ padding: "8px 12px" }}>
                <span className="skeleton-line" style={{ width: rIdx % 2 === 0 ? "70%" : "50%", height: 14 }} />
                <span className="skeleton-line" style={{ width: "40%", height: 11, marginTop: 4 }} />
              </td>
              <td><span className="skeleton-line" style={{ width: 20, height: 14, margin: "auto" }} /></td>
              <td><span className="skeleton-line" style={{ width: 20, height: 14, margin: "auto" }} /></td>
              <td><span className="skeleton-line" style={{ width: 20, height: 14, margin: "auto" }} /></td>
              <td><span className="skeleton-line" style={{ width: 20, height: 14, margin: "auto" }} /></td>
              <td><span className="skeleton-line" style={{ width: 28, height: 14, margin: "auto" }} /></td>
              {Array.from({ length: 30 }).map((_, cIdx) => (
                <td key={cIdx} style={{ padding: 6 }}>
                  <span className="skeleton-badge" style={{ width: 26, height: 22, borderRadius: 4, margin: "auto" }} />
                </td>
              ))}
            </tr>
          ))}
        </tbody>
      </table>
    </div>
  );
}

// ---------------------------------------------------------------------------
// AttendancePage Component
// ---------------------------------------------------------------------------
export function AttendancePage() {
  const [activeTab, setActiveTab] = useState<"view" | "approval" | "settings">("view");
  const [settingsSubTab, setSettingsSubTab] = useState<"policy" | "exemption" | "overtime">("policy");

  // Auth context for Admin vs Approver vs Configurator vs Employee actions
  const { profile, isSuperAdmin, hasPermission } = useAuth();
  const explicitPerms = Array.isArray(profile?.permissions) ? profile.permissions.map((p: any) => String(p)) : [];
  const rolesLower = Array.isArray(profile?.roles)
    ? profile.roles.map((r: any) => String(r?.name || r || "").toLowerCase())
    : [];
  const rawRoleLower = String((profile as any)?.role || "").toLowerCase();

  const isAdmin = Boolean(
    isSuperAdmin ||
    hasPermission("hrms:admin") ||
    hasPermission("hrms.manage") ||
    rawRoleLower === "admin" ||
    rawRoleLower === "super_admin" ||
    rolesLower.includes("super_admin") ||
    profile?.username === "admin"
  );

  const isAttendanceApproveDenied = Boolean(
    !isSuperAdmin &&
    (explicitPerms.includes("deny:hrms.attendance.approve") ||
      explicitPerms.includes("block:hrms.attendance.approve") ||
      explicitPerms.includes("deny:hrms.approve") ||
      explicitPerms.includes("block:hrms.approve") ||
      explicitPerms.includes("deny:hrms.attendance") ||
      explicitPerms.includes("block:hrms.attendance"))
  );

  const isAttendanceManager = Boolean(
    profile?.hrms_is_manager ||
    rawRoleLower === "department_manager" ||
    rawRoleLower === "manager" ||
    rolesLower.includes("department_manager")
  );

  const canApproveAttendance = Boolean(
    !isAttendanceApproveDenied && (
      isAdmin ||
      isAttendanceManager ||
      hasPermission("hrms.attendance.approve") ||
      hasPermission("hrms.approve") ||
      hasPermission("hrms:approval") ||
      hasPermission("hrms.manage")
    )
  );

  const isAttendanceConfigDenied = Boolean(
    !isSuperAdmin &&
    (explicitPerms.includes("deny:hrms.attendance.configure") ||
      explicitPerms.includes("block:hrms.attendance.configure") ||
      explicitPerms.includes("deny:hrms.attendance") ||
      explicitPerms.includes("block:hrms.attendance"))
  );

  const canConfigureAttendance = Boolean(
    !isAttendanceConfigDenied && (
      isAdmin ||
      hasPermission("hrms.attendance.configure") ||
      hasPermission("hrms.setup.manage") ||
      hasPermission("hrms.setup") ||
      hasPermission("hrms.manage")
    )
  );

  const canSelfApproveRegularization = Boolean(
    isAdmin ||
    hasPermission("hrms.approve") ||
    hasPermission("hrms:approval") ||
    hasPermission("hrms.manage") ||
    hasPermission("hrms.attendance.approve")
  );
  const isSelfApprovalAuthorized = canSelfApproveRegularization && !isAttendanceApproveDenied;

  const isPrivileged = Boolean(
    isAdmin ||
    canApproveAttendance ||
    canConfigureAttendance ||
    hasPermission("hrms.employees.manage") ||
    rawRoleLower === "hr" ||
    rolesLower.includes("hr") ||
    rolesLower.includes("human_resources")
  );

  // Enforce tab access if permissions change or unauthorized tab is requested
  useEffect(() => {
    if (activeTab === "approval" && !canApproveAttendance) {
      setActiveTab("view");
    } else if (activeTab === "settings" && !canConfigureAttendance) {
      setActiveTab("view");
    }
  }, [activeTab, canApproveAttendance, canConfigureAttendance]);

  const [hasAssignedLocation, setHasAssignedLocation] = useState<boolean>(true);

  const [searchParams, setSearchParams] = useSearchParams();
  const [employees, setEmployees] = useState<any[]>([]);
  const [selectedEmployeeId, setSelectedEmployeeId] = useState<string>(() => {
    return searchParams.get("employee_id") || "";
  });

  // Sync selectedEmployeeId, view mode, and regularization deep-link from URL search parameters
  useEffect(() => {
    const empParam = searchParams.get("employee_id");
    if (empParam !== null && empParam !== selectedEmployeeId) {
      setSelectedEmployeeId(empParam);
    }
    const viewParam = searchParams.get("view");
    if (viewParam === "all" || viewParam === "individual") {
      setCalendarViewMode((curr) => (curr !== viewParam ? viewParam : curr));
    }
    const regIdParam = searchParams.get("regularization_id");
    if (regIdParam && canApproveAttendance) {
      setActiveTab("approval");
    }
  }, [searchParams, canApproveAttendance]);

  // Handler to update selected employee both in state and URL search params
  const handleSelectEmployee = useCallback((empId: string) => {
    setSelectedEmployeeId(empId);
    setSearchParams((prev) => {
      const next = new URLSearchParams(prev);
      if (empId) {
        next.set("employee_id", empId);
      } else {
        next.delete("employee_id");
      }
      return next;
    }, { replace: true });
  }, [setSearchParams]);

  useEffect(() => {
    if (isPrivileged) {
      apiGet<any[]>("/hrms/employees").then((res) => {
        if (res?.data) {
          setEmployees(res.data);
        }
      }).catch((err) => console.error("Failed to load employees for attendance selector", err));
    }
  }, [isPrivileged]);

  // Master data
  const [policy, setPolicy] = useState<AttendancePolicy | null>(null);
  const [office, setOffice] = useState<AssignedOffice | null>(null);
  const [permittedOffices, setPermittedOffices] = useState<AssignedOffice[]>([]);
  const [gpsAccuracy, setGpsAccuracy] = useState<number | null>(null);
  const [, setGpsTimestamp] = useState<Date | null>(null);
  const [isAcquiringGps, setIsAcquiringGps] = useState<boolean>(false);
  const [todayRecord, setTodayRecord] = useState<AttendanceRecord | null>(null);
  const [calendarDays, setCalendarDays] = useState<CalendarDay[]>([]);
  const [regularizations, setRegularizations] = useState<RegularizationItem[]>([]);

  // View mode for Attendance Calendar: "individual" | "all"
  const [calendarViewMode, setCalendarViewMode] = useState<"individual" | "all">("individual");
  const [allCalData, setAllCalData] = useState<{
    year: number;
    month: number;
    month_name: string;
    total_days: number;
    departments: string[];
    branches: string[];
    employees: any[];
  } | null>(null);
  const [loadingAllCal, setLoadingAllCal] = useState<boolean>(false);
  const [allCalError, setAllCalError] = useState<string | null>(null);
  const [selectedDeptFilter, setSelectedDeptFilter] = useState<string>("");
  const [selectedBranchFilter, setSelectedBranchFilter] = useState<string>("");
  const [allCalEmpFilter, setAllCalEmpFilter] = useState<string>("");
  const [activeDayDetail, setActiveDayDetail] = useState<any | null>(null);

  // Selected employee entity resolution (from dropdown list or all-calendar matrix)
  const selectedEmployee = useMemo(() => {
    if (!selectedEmployeeId) return null;
    const directMatch = employees.find((e) => e.id === selectedEmployeeId || e.employee_id === selectedEmployeeId);
    if (directMatch) return directMatch;
    const matrixMatch = allCalData?.employees?.find((e: any) => e.employee_id === selectedEmployeeId);
    if (matrixMatch) {
      return {
        id: matrixMatch.employee_id,
        first_name: matrixMatch.employee_name?.split(" ")[0] || matrixMatch.employee_name,
        last_name: matrixMatch.employee_name?.split(" ").slice(1).join(" ") || "",
        employee_code: matrixMatch.employee_code,
        department: matrixMatch.department,
        branch: matrixMatch.branch,
      };
    }
    return null;
  }, [selectedEmployeeId, employees, allCalData]);

  const isViewingOtherEmployee = useMemo(() => {
    if (!selectedEmployeeId) return false;
    const myId = (profile as any)?.id;
    return Boolean(myId && selectedEmployeeId !== myId);
  }, [selectedEmployeeId, (profile as any)?.id]);

  // Policy Engine State (Part 1, 2, 3)
  const [policyForm, setPolicyForm] = useState<AttendancePolicy>({
    id: "",
    shift_name: "General Shift",
    shift_start_time: "10:30",
    shift_end_time: "19:00",
    weekly_off: "Sunday",
    payroll_cycle: "1st–End of Month",
    geofence_radius_meters: 150,
    enable_grace: true,
    grace_period_minutes: 15,
    grace_end_time: "10:45",
    enable_late_marks: true,
    late_start_time: "10:46",
    count_late_monthly: true,
    monthly_late_limit: 3,
    third_late_action: "Half Day",
    enable_direct_half_day: true,
    direct_half_day_time: "11:31",
    half_day_threshold_minutes: 61,
    enable_early_exit: true,
    early_exit_buffer_minutes: 15,
    mark_early_exit: true,
    auto_regularization_early_exit: true,
    missing_punch_out: true,
    missing_punch_in: true,
    auto_mark_irregular: true,
    require_regularization: true,
    consecutive_late_warning: false,
    auto_email_notification: false,
    auto_manager_notification: false,
    holiday_overtime: false,
    weekend_overtime: false,
    flexible_shift: false,
    grace_extension: false,
    enable_overtime: false,
    overtime_after_minutes: 30,
    overtime_multiplier: 1.5,
  });
  const [policySaving, setPolicySaving] = useState<boolean>(false);
  const [advancedExpanded, setAdvancedExpanded] = useState<boolean>(false);

  // Calendar year & month navigation
  const [selectedYear, setSelectedYear] = useState<number>(() => new Date().getFullYear());
  const [selectedMonth, setSelectedMonth] = useState<number>(() => new Date().getMonth() + 1);

  // Live timer tick (updates every 1 second)
  const [now, setNow] = useState<Date>(() => new Date());

  // Weekday offset for the 1st of the month (Monday-aligned grid)
  const firstDayWeekdayOffset = useMemo(() => {
    const d = new Date(selectedYear, selectedMonth - 1, 1).getDay();
    return (d + 6) % 7;
  }, [selectedYear, selectedMonth]);

  // Memoized weekly off set (e.g. {"sunday", "saturday"})
  const weeklyOffDays = useMemo(() => {
    const raw = (policy?.weekly_off || "Sunday").replace(/&/g, ",").replace(/\//g, ",");
    return new Set(
      raw
        .split(",")
        .map((s) => s.trim().toLowerCase())
        .filter(Boolean)
    );
  }, [policy?.weekly_off]);

  // Monthly calendar dates generator with API attendance record merging
  const monthlyGridDays = useMemo<CalendarDay[]>(() => {
    const daysInMonth = new Date(selectedYear, selectedMonth, 0).getDate();
    const todayYear = now.getFullYear();
    const todayMonth = now.getMonth() + 1;
    const todayDay = now.getDate();

    // Map existing records from API by date string and day_number
    const recordByDate = new Map<string, CalendarDay>();
    const recordByDayNum = new Map<number, CalendarDay>();
    for (const d of calendarDays) {
      if (d.date) recordByDate.set(d.date, d);
      if (typeof d.day_number === "number") recordByDayNum.set(d.day_number, d);
    }

    const dayNames = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"];
    const dayFullNames = [
      "monday",
      "tuesday",
      "wednesday",
      "thursday",
      "friday",
      "saturday",
      "sunday",
    ];

    const result: CalendarDay[] = [];

    for (let dayNum = 1; dayNum <= daysInMonth; dayNum++) {
      const dateStr = `${selectedYear}-${String(selectedMonth).padStart(2, "0")}-${String(dayNum).padStart(2, "0")}`;
      const existing = recordByDate.get(dateStr) || recordByDayNum.get(dayNum);

      const dObj = new Date(selectedYear, selectedMonth - 1, dayNum);
      const weekdayIdx = (dObj.getDay() + 6) % 7;
      const dayName = dayNames[weekdayIdx];
      const dayFullName = dayFullNames[weekdayIdx];
      const isWeekend = weeklyOffDays.size > 0 ? weeklyOffDays.has(dayFullName) : weekdayIdx === 6;

      const isFuture =
        selectedYear > todayYear ||
        (selectedYear === todayYear && selectedMonth > todayMonth) ||
        (selectedYear === todayYear && selectedMonth === todayMonth && dayNum > todayDay);

      const isPast =
        selectedYear < todayYear ||
        (selectedYear === todayYear && selectedMonth < todayMonth) ||
        (selectedYear === todayYear && selectedMonth === todayMonth && dayNum < todayDay);

      if (existing) {
        result.push({
          ...existing,
          date: existing.date || dateStr,
          day_number: existing.day_number || dayNum,
          day_name: existing.day_name || dayName,
        });
      } else {
        // Fallback when no attendance record is returned by the API
        let status = "NOT_PUNCHED";
        let canRegularize = false;

        if (isWeekend) {
          status = "WEEKEND";
        } else if (isFuture) {
          status = "FUTURE";
        } else if (isPast) {
          status = "ABSENT";
          canRegularize = true;
        }

        result.push({
          date: dateStr,
          day_number: dayNum,
          day_name: dayName,
          status,
          punch_in: null,
          punch_out: null,
          working_minutes: null,
          late_minutes: 0,
          early_exit_minutes: 0,
          is_irregular: false,
          regularization_status: "NONE",
          can_regularize: canRegularize,
          attendance_id: null,
        });
      }
    }

    return result;
  }, [selectedYear, selectedMonth, calendarDays, weeklyOffDays, now]);

  // GPS & Location Simulator State
  const [coords, setCoords] = useState<{ lat: number; lng: number; accuracy?: number } | null>(null);
  const [gpsStatus, setGpsStatus] = useState<"searching" | "connected" | "denied" | "simulated">("searching");
  const [_simulatorMode, setSimulatorMode] = useState<"real" | "inside" | "edge" | "outside">("real");

  // UI States
  const [actionLoading, setActionLoading] = useState<boolean>(false);
  const [alert, setAlert] = useState<{ type: "success" | "error" | "warning"; message: string } | null>(null);

  // Configurable Geofence Return Timer & Boundary Monitoring State
  const [geofenceStatus, setGeofenceStatus] = useState<{
    is_inside: boolean;
    distance_meters: number;
    boundary_radius_meters: number;
    status: "INSIDE" | "OUTSIDE_PENDING" | "EXPIRED" | "RESOLVED" | "POOR_ACCURACY";
    remaining_seconds: number | null;
    return_timer_seconds: number | null;
    is_unlimited: boolean;
    warning_message: string | null;
    violation_id: string | null;
  } | null>(null);
  const [timerRemainingSeconds, setTimerRemainingSeconds] = useState<number | null>(null);

  // One-Day Regularization Drawer State
  const [drawerOpen, setDrawerOpen] = useState<boolean>(false);
  const [punchLogDrawerDate, setPunchLogDrawerDate] = useState<string | null>(null);
  const [punchLogDrawerEmpId, setPunchLogDrawerEmpId] = useState<string | null>(null);
  const [todayLogCount, setTodayLogCount] = useState<number>(0);
  const [selectedDayForReg, setSelectedDayForReg] = useState<CalendarDay | null>(null);
  const [regRequestType, setRegRequestType] = useState<string>("LATE_PUNCH");
  const [regReason, setRegReason] = useState<string>("Traffic Delay");
  const [regNote, setRegNote] = useState<string>("");
  const [regPunchIn, setRegPunchIn] = useState<string>("10:30");
  const [regPunchOut, setRegPunchOut] = useState<string>("19:00");
  const [regSubmitting, setRegSubmitting] = useState<boolean>(false);

  // Approval Manager Remarks Modal State (Part 6)
  const [approvalModal, setApprovalModal] = useState<{
    isOpen: boolean;
    item: RegularizationItem | null;
    action: "APPROVE" | "REJECT_LOP" | "ADJUST_LEAVE";
    remarks: string;
  } | null>(null);

  // Regularization Evidence Modal State (Site Visit + Live Tracking Evidence)
  const [evidenceModal, setEvidenceModal] = useState<{
    isOpen: boolean;
    item: RegularizationItem | null;
    loading: boolean;
    remarks: string;
    evidence: {
      employee_id: string;
      employee_name?: string | null;
      date: string;
      reason?: string | null;
      attendance_issue?: string | null;
      site_visits: any[];
      tracking_sessions: any[];
    } | null;
  } | null>(null);

  // Route View Modal State
  const [viewRouteSession, setViewRouteSession] = useState<any | null>(null);

  // Auto-calculated Grace End and Late Starts
  const computedTimings = useMemo(() => {
    return calculateGraceAndLateTimings(policyForm.shift_start_time, policyForm.grace_period_minutes);
  }, [policyForm.shift_start_time, policyForm.grace_period_minutes]);

  // 1. Digital Clock Interval (1s)
  useEffect(() => {
    const timer = setInterval(() => {
      setNow(new Date());
    }, 1000);
    return () => clearInterval(timer);
  }, []);

  // 2. Fetch Regularizations (Persistent requests)
  const loadRegularizations = useCallback(async () => {
    try {
      const res = await apiGet<RegularizationItem[]>("/hrms/attendance/regularizations");
      if (res?.data) {
        setRegularizations(res.data);
      }
    } catch (err) {
      console.error("Failed to load attendance regularizations", err);
    }
  }, []);

  // 3. Fetch Today's Attendance Record (respecting selected employee or self)
  const loadTodayRecord = useCallback(async (empId?: string) => {
    try {
      const q = empId ? `?employee_id=${encodeURIComponent(empId)}` : "";
      const todayRes = await apiGet<TodayAttendanceResponse | AttendanceRecord | null>(`/hrms/attendance/today${q}`);
      if (todayRes?.data) {
        const raw = todayRes.data as any;
        if (raw.has_assigned_location === false) {
          setHasAssignedLocation(false);
          setOffice(null);
          setPermittedOffices([]);
        } else {
          if (raw.has_assigned_location === true) {
            setHasAssignedLocation(true);
          }
          if (raw.assigned_office) {
            setOffice(raw.assigned_office);
          }
          if (raw.permitted_offices && Array.isArray(raw.permitted_offices) && raw.permitted_offices.length > 0) {
            setPermittedOffices(raw.permitted_offices);
            setHasAssignedLocation(true);
          }
        }
        const rawLogCount = Array.isArray(raw.today_logs) ? raw.today_logs.length : Number(raw.punch_count || 0);
        setTodayLogCount(rawLogCount);
        if (raw.punch_in || raw.punched_in) {
          setTodayRecord({
            id: raw.id || raw.attendance_record?.id || "today",
            employee_id: raw.employee_id || raw.attendance_record?.employee_id || "",
            attendance_date: raw.attendance_date,
            punch_in: raw.punch_in,
            punch_out: raw.punch_out,
            is_currently_in: raw.is_currently_in ?? Boolean(raw.punch_in && !raw.punch_out),
            status: raw.status,
            working_minutes: raw.working_minutes || 0,
            late_minutes: raw.late_minutes || 0,
            early_exit_minutes: raw.early_exit_minutes || 0,
            office_location_id: raw.office_location_id || null,
            office_name: raw.office_name || null,
            latitude: raw.latitude ?? raw.attendance_record?.latitude ?? null,
            longitude: raw.longitude ?? raw.attendance_record?.longitude ?? null,
            punch_in_distance: raw.punch_in_distance ?? raw.attendance_record?.punch_in_distance ?? null,
            punch_out_distance: raw.punch_out_distance ?? raw.attendance_record?.punch_out_distance ?? null,
            punch_in_source: raw.punch_in_source ?? raw.attendance_record?.punch_in_source ?? null,
            punch_out_source: raw.punch_out_source ?? raw.attendance_record?.punch_out_source ?? null,
            total_inside_minutes: raw.total_inside_minutes ?? raw.attendance_record?.total_inside_minutes ?? 0,
            total_outside_minutes: raw.total_outside_minutes ?? raw.attendance_record?.total_outside_minutes ?? 0,
            punch_count: raw.punch_count ?? raw.attendance_record?.punch_count ?? 0,
            has_unpaired_punch: raw.has_unpaired_punch ?? raw.attendance_record?.has_unpaired_punch ?? false,
            overtime_minutes: raw.overtime_minutes ?? 0,
            can_view_overtime: raw.can_view_overtime ?? false,
            is_exempt: raw.is_exempt ?? false,
            is_irregular: raw.is_irregular ?? false,
            regularization_status: raw.regularization_status ?? "NONE",
            can_regularize: raw.can_regularize ?? false,
          });
        } else {
          setTodayRecord(null);
        }
      } else {
        setTodayRecord(null);
      }
    } catch (err) {
      console.error("Failed to load today's attendance record", err);
      setTodayRecord(null);
    }
  }, []);

  // Sync today's attendance record whenever selected employee changes
  useEffect(() => {
    loadTodayRecord(selectedEmployeeId || undefined);
  }, [selectedEmployeeId, loadTodayRecord]);

  // Fetch Initial Setup Data (Policy, Assigned Office, Regularizations)
  const loadInitialData = useCallback(async () => {
    try {
      const [policyRes, officeRes, permittedRes] = await Promise.all([
        apiGet<AttendancePolicy>("/hrms/attendance/policy"),
        apiGet<AssignedOffice>("/hrms/attendance/assigned-office"),
        apiGet<AssignedOffice[]>("/hrms/attendance/permitted-offices").catch(() => null),
      ]);

      if (policyRes?.data) {
        setPolicy(policyRes.data);
        setPolicyForm({
          ...policyRes.data,
          shift_start_time: convertTo24h(policyRes.data.shift_start_time || "10:30"),
          shift_end_time: convertTo24h(policyRes.data.shift_end_time || "19:00"),
          direct_half_day_time: convertTo24h(policyRes.data.direct_half_day_time || "11:31"),
          enable_overtime: Boolean(policyRes.data.enable_overtime),
          overtime_after_minutes: Number(policyRes.data.overtime_after_minutes ?? 30),
          overtime_multiplier: Number(policyRes.data.overtime_multiplier ?? 1.5),
        });
      }
      if (officeRes?.data) {
        setOffice(officeRes.data);
      }
      if (permittedRes?.data && Array.isArray(permittedRes.data)) {
        if (permittedRes.data.length > 0) {
          setPermittedOffices(permittedRes.data);
          setHasAssignedLocation(true);
        } else if (Array.isArray(profile?.hrms_assigned_location_ids) && profile.hrms_assigned_location_ids.length === 0) {
          setPermittedOffices([]);
          setOffice(null);
          setHasAssignedLocation(false);
        }
      }
      if (canApproveAttendance) {
        await loadRegularizations();
      }
    } catch (err: any) {
      console.error("Failed to load attendance initial data", err);
    }
  }, [loadRegularizations, canApproveAttendance, profile?.hrms_assigned_location_ids]);

  useEffect(() => {
    loadInitialData();
  }, [loadInitialData]);

  // Window Focus & Visibility Rehydration
  useEffect(() => {
    const handleRehydrate = () => {
      if (document.visibilityState === "visible") {
        loadTodayRecord(selectedEmployeeId || undefined);
      }
    };
    window.addEventListener("focus", handleRehydrate);
    document.addEventListener("visibilitychange", handleRehydrate);
    return () => {
      window.removeEventListener("focus", handleRehydrate);
      document.removeEventListener("visibilitychange", handleRehydrate);
    };
  }, [selectedEmployeeId, loadTodayRecord]);

  useEffect(() => {
    if (activeTab === "approval" && canApproveAttendance) {
      loadRegularizations();
    }
  }, [activeTab, canApproveAttendance, loadRegularizations]);

  // 3. Fetch Calendar Days
  const loadCalendar = useCallback(async (year: number, month: number, empId?: string) => {
    try {
      const q = empId ? `&employee_id=${empId}` : "";
      const res = await apiGet<CalendarDay[]>(`/hrms/attendance/calendar?year=${year}&month=${month}${q}`);
      if (res?.data) {
        setCalendarDays(res.data);
      }
    } catch (err) {
      console.error("Failed to fetch attendance calendar", err);
    }
  }, []);

  useEffect(() => {
    loadCalendar(selectedYear, selectedMonth, selectedEmployeeId);
  }, [selectedYear, selectedMonth, selectedEmployeeId, loadCalendar]);

  const loadAllCalendar = useCallback(
    async (year: number, month: number, dept?: string, branch?: string, search?: string, empId?: string) => {
      try {
        setLoadingAllCal(true);
        setAllCalError(null);
        let q = `/hrms/attendance/all-calendar?year=${year}&month=${month}`;
        if (empId && empId !== "all") q += `&employee_id=${encodeURIComponent(empId)}`;
        if (search && search.trim()) q += `&search=${encodeURIComponent(search.trim())}`;
        if (dept && dept !== "all") q += `&department=${encodeURIComponent(dept)}`;
        if (branch && branch !== "all") q += `&branch=${encodeURIComponent(branch)}`;
        const res = await apiGet<any>(q);
        if (res?.data) {
          setAllCalData(res.data);
        }
      } catch (err: any) {
        console.error("Failed to fetch all employees attendance calendar", err);
        setAllCalError(err?.message || "Failed to load all employees attendance calendar");
      } finally {
        setLoadingAllCal(false);
      }
    },
    []
  );

  useEffect(() => {
    if (calendarViewMode === "all" && isPrivileged) {
      loadAllCalendar(selectedYear, selectedMonth, selectedDeptFilter, selectedBranchFilter);
    }
  }, [calendarViewMode, isPrivileged, selectedYear, selectedMonth, selectedDeptFilter, selectedBranchFilter, loadAllCalendar]);

  // 4. Reusable Fresh GPS Acquisition Utility (Options: enableHighAccuracy: true, maximumAge: 0, timeout: 20000)
  const acquireFreshGps = useCallback(async (): Promise<{ lat: number; lng: number; accuracy: number; timestamp: Date }> => {
    if (!navigator.geolocation) {
      setGpsStatus("denied");
      throw new Error("Geolocation is not supported by your browser.");
    }

    setGpsStatus("searching");
    return new Promise((resolve, reject) => {
      navigator.geolocation.getCurrentPosition(
        (pos) => {
          const fresh = {
            lat: pos.coords.latitude,
            lng: pos.coords.longitude,
            accuracy: pos.coords.accuracy,
            timestamp: new Date(pos.timestamp || Date.now()),
          };
          setCoords({ lat: fresh.lat, lng: fresh.lng, accuracy: fresh.accuracy });
          setGpsAccuracy(fresh.accuracy);
          setGpsTimestamp(fresh.timestamp);
          setGpsStatus("connected");
          setSimulatorMode("real");
          resolve(fresh);
        },
        (err) => {
          setGpsStatus("denied");
          let msg = "Failed to acquire fresh GPS location. Please retry.";
          if (err.code === 1) {
            msg = "Location permission denied. Please allow GPS access in your browser settings to record attendance.";
          } else if (err.code === 2) {
            msg = "GPS location is currently unavailable. Please verify device location services are enabled.";
          } else if (err.code === 3) {
            msg = "GPS location request timed out (20s). Please check your signal and click Retry Location.";
          }
          reject(new Error(msg));
        },
        {
          enableHighAccuracy: true,
          maximumAge: 0,
          timeout: 20000,
        }
      );
    });
  }, []);

  const requestRealGps = useCallback(async () => {
    try {
      await acquireFreshGps();
      setAlert(null);
    } catch (err: any) {
      setAlert({
        type: "warning",
        message: err.message || "Failed to acquire GPS location.",
      });
    }
  }, [acquireFreshGps]);

  // Auto-acquire GPS once on mount when browser supports geolocation (so PC users aren't stuck on "Acquiring GPS...")
  useEffect(() => {
    if (isViewingOtherEmployee) return;
    if (typeof navigator !== "undefined" && navigator.geolocation) {
      acquireFreshGps().catch(() => {
        // Non-fatal: GPS status banner already shows denial/timeout state
      });
    }
  }, [isViewingOtherEmployee, acquireFreshGps]);

  // Simulator Presets
  const applySimulator = (mode: "inside" | "edge" | "outside") => { void applySimulator;
    if (!office) return;
    setSimulatorMode(mode);
    setGpsStatus("simulated");

    if (mode === "inside") {
      setCoords({ lat: office.latitude, lng: office.longitude, accuracy: 5.0 });
      setGpsAccuracy(5.0);
      setGpsTimestamp(new Date());
      setAlert({ type: "success", message: "Simulator set: Inside radius (0–10m from office)." });
    } else if (mode === "edge") {
      setCoords({ lat: office.latitude + 0.0012, lng: office.longitude, accuracy: 15.0 });
      setGpsAccuracy(15.0);
      setGpsTimestamp(new Date());
      setAlert({ type: "warning", message: "Simulator set: Edge of radius (~135m from office)." });
    } else if (mode === "outside") {
      setCoords({ lat: office.latitude + 0.0045, lng: office.longitude, accuracy: 35.0 });
      setGpsAccuracy(35.0);
      setGpsTimestamp(new Date());
      setAlert({ type: "error", message: "Simulator set: Outside radius (~500m from office)." });
    }
  };

  // 5. Multi-Location Distance and Geofence Evaluation
  const geofenceEvaluation = useMemo<{
    isInside: boolean;
    distance: number | null;
    matchingOffice: AssignedOffice | null;
    closestOffice: AssignedOffice | null;
  }>(() => {
    if (!coords) {
      return { isInside: false, distance: null, matchingOffice: null, closestOffice: office };
    }
    const allOffices = permittedOffices.length > 0 ? permittedOffices : (office ? [office] : []);
    if (allOffices.length === 0) {
      return { isInside: false, distance: null, matchingOffice: null, closestOffice: null };
    }

    let matched: AssignedOffice | null = null;
    let matchedDist: number | null = null;
    let closest: AssignedOffice = allOffices[0];
    let minDistance = Infinity;

    for (const off of allOffices) {
      const d = calculateHaversineDistance(coords.lat, coords.lng, off.latitude, off.longitude);
      const r = off.radius_meters || policy?.geofence_radius_meters || 150;
      if (d <= r) {
        if (!matched || d < (matchedDist || Infinity)) {
          matched = off;
          matchedDist = Math.round(d);
        }
      }
      if (d < minDistance) {
        minDistance = d;
        closest = off;
      }
    }

    if (matched) {
      return {
        isInside: true,
        distance: matchedDist,
        matchingOffice: matched,
        closestOffice: matched,
      };
    }

    return {
      isInside: false,
      distance: Math.round(minDistance),
      matchingOffice: null,
      closestOffice: closest,
    };
  }, [coords, permittedOffices, office, policy]);

  const currentDistance = geofenceEvaluation.distance;
  const isInsideGeofence = geofenceEvaluation.isInside;
  const activeOffice = geofenceEvaluation.matchingOffice || geofenceEvaluation.closestOffice || office;
  const allowedRadius = activeOffice?.radius_meters || policy?.geofence_radius_meters || 150;

  // 6. Live Working Timer Computation (Persists after refresh from DB timestamp)
  const liveWorkingSeconds = useMemo(() => {
    if (!todayRecord?.punch_in) return 0;
    if (todayRecord.punch_out) {
      const inTime = new Date(todayRecord.punch_in).getTime();
      const outTime = new Date(todayRecord.punch_out).getTime();
      return Math.max(0, Math.floor((outTime - inTime) / 1000));
    }
    const inTime = new Date(todayRecord.punch_in).getTime();
    return Math.max(0, Math.floor((now.getTime() - inTime) / 1000));
  }, [todayRecord, now]);

  // 6.1 Return Timer Check & Boundary Monitoring
  useEffect(() => {
    if (!coords || !office || !todayRecord?.punch_in || todayRecord.punch_out) {
      return;
    }

    let isCurrent = true;
    const req = apiPost<any>("/hrms/attendance/geofence-status", {
      latitude: coords.lat,
      longitude: coords.lng,
      accuracy: typeof coords.accuracy === "number" ? coords.accuracy : undefined,
      gps_timestamp: new Date().toISOString(),
      location_id: office.id,
    });
    if (req && typeof req.then === "function") {
      req
        .then((res) => {
          if (isCurrent && res?.data) {
            setGeofenceStatus(res.data);
            if (res.data.remaining_seconds !== null && res.data.remaining_seconds !== undefined) {
              setTimerRemainingSeconds(res.data.remaining_seconds);
            } else {
              setTimerRemainingSeconds(null);
            }
          }
        })
        .catch((err) => {
          console.warn("Geofence status check failed", err);
        });
    }

    return () => {
      isCurrent = false;
    };
  }, [coords, office, todayRecord?.punch_in, todayRecord?.punch_out]);

  // 6.2 Countdown interval for active return timer
  useEffect(() => {
    if (timerRemainingSeconds === null || timerRemainingSeconds <= 0) return;
    const interval = setInterval(() => {
      setTimerRemainingSeconds((prev) => {
        if (prev === null || prev <= 1) {
          if (coords && office) {
            apiPost<any>("/hrms/attendance/geofence-status", {
              latitude: coords.lat,
              longitude: coords.lng,
              accuracy: typeof coords.accuracy === "number" ? coords.accuracy : undefined,
              gps_timestamp: new Date().toISOString(),
              location_id: office.id,
            }).then((res) => {
              if (res?.data) {
                setGeofenceStatus(res.data);
                setTimerRemainingSeconds(res.data.remaining_seconds);
              }
            });
          }
          return 0;
        }
        return prev - 1;
      });
    }, 1000);
    return () => clearInterval(interval);
  }, [timerRemainingSeconds, coords, office]);

  // 7. Punch In Handler (Acquires fresh GPS immediately before punch, validates accuracy & multi-location)
  const handlePunchIn = async () => {
    if (actionLoading || isAcquiringGps) return;
    if (!navigator.geolocation) {
      setGpsStatus("denied");
      setAlert({
        type: "error",
        message: "Please enable browser GPS before punching in. Location is required for attendance.",
      });
      return;
    }
    setIsAcquiringGps(true);
    setActionLoading(true);
    setAlert(null);

    try {
      // 1. Acquire fresh GPS fix immediately before sending punch request
      const freshFix = await acquireFreshGps();

      // 2. Validate accuracy policy
      const accEval = evaluateGpsAccuracy(freshFix.accuracy);
      if (!accEval.isAcceptable) {
        throw new Error(accEval.message || "GPS accuracy is too poor. Please retry in an open area.");
      }

      // 3. Multi-location geofence evaluation on fresh coordinates
      const allOffices = permittedOffices.length > 0 ? permittedOffices : (office ? [office] : []);
      let matchedOffice: AssignedOffice | null = null;
      let minDistance = Infinity;
      let closestOffice: AssignedOffice | null = null;

      for (const off of allOffices) {
        const d = calculateHaversineDistance(freshFix.lat, freshFix.lng, off.latitude, off.longitude);
        const r = off.radius_meters || policy?.geofence_radius_meters || 150;
        if (d <= r) {
          matchedOffice = off;
          break;
        }
        if (d < minDistance) {
          minDistance = d;
          closestOffice = off;
        }
      }

      if (!matchedOffice && allOffices.length > 0) {
        const distRounded = Math.round(minDistance);
        const offName = closestOffice?.name || "assigned office";
        const maxR = closestOffice?.radius_meters || policy?.geofence_radius_meters || 150;
        throw new Error(`Outside Geofence: You are ${distRounded}m from ${offName} (Allowed radius: ${maxR}m). Punching is blocked.`);
      }

      // 4. Submit punch to authoritative backend
      const res = await apiPost<AttendanceRecord>("/hrms/attendance/punch-in", {
        latitude: freshFix.lat,
        longitude: freshFix.lng,
        accuracy: freshFix.accuracy,
        gps_timestamp: freshFix.timestamp.toISOString(),
      });

      if (res?.data) {
        setTodayRecord(res.data);
        const officeLabel = res.data.office_name ? ` at ${res.data.office_name}` : "";
        setAlert({
          type: "success",
          message: `Punched in successfully${officeLabel}! Status: ${res.data.status}. Working timer started.`,
        });
        loadCalendar(selectedYear, selectedMonth, selectedEmployeeId);
      }
    } catch (err: any) {
      const msg = err?.message || "Failed to punch in. Please try again.";
      setAlert({ type: "error", message: msg });
    } finally {
      setIsAcquiringGps(false);
      setActionLoading(false);
    }
  };

  // 8. Punch Out Handler (Acquires fresh GPS immediately before punch, validates accuracy & multi-location)
  const handlePunchOut = async () => {
    if (actionLoading || isAcquiringGps) return;
    if (!navigator.geolocation) {
      setGpsStatus("denied");
      setAlert({
        type: "error",
        message: "Please enable browser GPS before punching out. Location is required for attendance.",
      });
      return;
    }
    setIsAcquiringGps(true);
    setActionLoading(true);
    setAlert(null);

    try {
      // 1. Acquire fresh GPS fix immediately before sending punch request
      const freshFix = await acquireFreshGps();

      // 2. Validate accuracy policy
      const accEval = evaluateGpsAccuracy(freshFix.accuracy);
      if (!accEval.isAcceptable) {
        throw new Error(accEval.message || "GPS accuracy is too poor. Please retry in an open area.");
      }

      // 3. Multi-location geofence evaluation on fresh coordinates
      const allOffices = permittedOffices.length > 0 ? permittedOffices : (office ? [office] : []);
      let matchedOffice: AssignedOffice | null = null;
      let minDistance = Infinity;
      let closestOffice: AssignedOffice | null = null;

      for (const off of allOffices) {
        const d = calculateHaversineDistance(freshFix.lat, freshFix.lng, off.latitude, off.longitude);
        const r = off.radius_meters || policy?.geofence_radius_meters || 150;
        if (d <= r) {
          matchedOffice = off;
          break;
        }
        if (d < minDistance) {
          minDistance = d;
          closestOffice = off;
        }
      }

      if (!matchedOffice && allOffices.length > 0) {
        const distRounded = Math.round(minDistance);
        const offName = closestOffice?.name || "assigned office";
        const maxR = closestOffice?.radius_meters || policy?.geofence_radius_meters || 150;
        throw new Error(`Outside Geofence: You are ${distRounded}m from ${offName} (Allowed radius: ${maxR}m). Punching is blocked.`);
      }

      // 4. Submit punch to authoritative backend
      const res = await apiPost<AttendanceRecord>("/hrms/attendance/punch-out", {
        latitude: freshFix.lat,
        longitude: freshFix.lng,
        accuracy: freshFix.accuracy,
        gps_timestamp: freshFix.timestamp.toISOString(),
      });

      if (res?.data) {
        setTodayRecord(res.data);
        setAlert({
          type: "success",
          message: `Punched out successfully! Total working time: ${res.data.working_minutes} minutes. Attendance locked for today.`,
        });
        loadCalendar(selectedYear, selectedMonth, selectedEmployeeId);
      }
    } catch (err: any) {
      const msg = err?.message || "Failed to punch out.";
      setAlert({ type: "error", message: msg });
    } finally {
      setIsAcquiringGps(false);
      setActionLoading(false);
    }
  };

  // 9. Regularization Drawer Trigger
  const handleOpenRegularization = (day: CalendarDay) => {
    const isNeverEditable =
      day.status === "WEEKEND" ||
      day.status === "HOLIDAY" ||
      day.status === "FUTURE" ||
      day.status === "IN_PROGRESS" ||
      day.status === "NOT_PUNCHED" ||
      day.status === "SCHEDULED" ||
      day.status === "ON_LEAVE" ||
      day.status === "APPROVED_LEAVE" ||
      day.status === "LEAVE" ||
      day.regularization_status === "APPROVED" ||
      (day.status === "PRESENT" && !day.is_irregular && day.regularization_status !== "PENDING");

    if (isNeverEditable) {
      return;
    }

    setSelectedDayForReg(day);
    setRegPunchIn(day.punch_in ? convertTo24h(day.punch_in) : convertTo24h(policyForm.shift_start_time || "10:30"));
    setRegPunchOut(day.punch_out ? convertTo24h(day.punch_out) : convertTo24h(policyForm.shift_end_time || "19:00"));

    if (day.status === "ABSENT") {
      setRegRequestType("ABSENT_REGULARIZATION");
      setRegReason("Work From Home");
    } else if (day.status === "MISSING_PUNCH") {
      setRegRequestType("MISSING_PUNCH");
      setRegReason("Missing Punch");
    } else if (day.status === "LATE" || day.status === "HALF_DAY") {
      setRegRequestType("LATE_PUNCH");
      setRegReason("Traffic Delay");
    } else {
      setRegRequestType("LATE_PUNCH");
      setRegReason("Work From Home");
    }
    setRegNote("");
    setDrawerOpen(true);
  };

  const handleSubmitRegularization = async (e: React.FormEvent, isDirect = false) => {
    e.preventDefault();
    if (!selectedDayForReg) return;

    if (!regNote.trim() && !isDirect) {
      setAlert({ type: "error", message: "Remarks are required for attendance regularization." });
      return;
    }

    setRegSubmitting(true);
    try {
      const liveHours = calculateTotalHoursLive(regPunchIn, regPunchOut);
      const finalNote = regNote.trim() || (isDirect ? "Direct Regularization by Admin" : "Attendance Regularization");
      const payload: Record<string, any> = {
        attendance_id: selectedDayForReg.attendance_id,
        date: selectedDayForReg.date,
        reason: regReason,
        note: finalNote,
        notes: finalNote,
        punch_in: formatTime12h(regPunchIn),
        punch_out: formatTime12h(regPunchOut),
        punch_in_time: formatTime12h(regPunchIn),
        punch_out_time: formatTime12h(regPunchOut),
        total_hours: liveHours !== "—" ? liveHours : undefined,
      };

      if (selectedEmployeeId) {
        payload.employee_id = selectedEmployeeId;
      }
      if (regRequestType && regRequestType !== "LATE_PUNCH") {
        payload.request_type = regRequestType;
      }
      if (isDirect) {
        if (!isViewingOtherEmployee) {
          setAlert({
            type: "error",
            message: "Self-approval is not permitted. You cannot directly regularize your own attendance.",
          });
          setRegSubmitting(false);
          return;
        }
        payload.direct_regularize = true;
      }

      const res = await apiPost<any>("/hrms/attendance/regularization", payload);

      if (res?.data) {
        setAlert({
          type: "success",
          message: isDirect
            ? `Attendance for ${selectedDayForReg.date} regularized directly.`
            : `Regularization request for ${selectedDayForReg.date} submitted successfully (Status: PENDING).`,
        });
        setDrawerOpen(false);
        await Promise.all([
          loadCalendar(selectedYear, selectedMonth, selectedEmployeeId),
          loadRegularizations(),
          loadTodayRecord(selectedEmployeeId || undefined),
        ]);
      }
    } catch (err: any) {
      setAlert({ type: "error", message: err?.message || "Failed to submit regularization request." });
    } finally {
      setRegSubmitting(false);
    }
  };

  const handleApproveRequest = async (id: string, customRemarks = "Approved by Supervisor") => {
    setActionLoading(true);
    try {
      await apiPatch(`/hrms/attendance/regularizations/${id}/approve`, {
        action: "APPROVE",
        manager_remarks: customRemarks,
      });
      setAlert({ type: "success", message: "Regularization request approved successfully." });
      await Promise.all([
        loadRegularizations(),
        loadCalendar(selectedYear, selectedMonth, selectedEmployeeId),
        loadTodayRecord(selectedEmployeeId || undefined),
      ]);
    } catch (err: any) {
      setAlert({ type: "error", message: err?.message || "Failed to approve regularization." });
    } finally {
      setActionLoading(false);
    }
  };

  const handleRejectRequest = async (id: string, customRemarks = "Rejected (Mark LOP)") => {
    setActionLoading(true);
    try {
      await apiPatch(`/hrms/attendance/regularizations/${id}/reject`, {
        action: "REJECT_LOP",
        manager_remarks: customRemarks,
      });
      setAlert({ type: "warning", message: "Regularization request rejected and marked LOP." });
      await Promise.all([
        loadRegularizations(),
        loadCalendar(selectedYear, selectedMonth, selectedEmployeeId),
        loadTodayRecord(selectedEmployeeId || undefined),
      ]);
    } catch (err: any) {
      setAlert({ type: "error", message: err?.message || "Failed to reject regularization." });
    } finally {
      setActionLoading(false);
    }
  };

  const handleAdjustLeaveRequest = async (id: string, customRemarks = "Adjusted Against Leave Balance") => {
    setActionLoading(true);
    try {
      await apiPatch(`/hrms/attendance/regularizations/${id}/approve`, {
        action: "ADJUST_LEAVE",
        manager_remarks: customRemarks,
      });
      setAlert({ type: "success", message: "Regularization adjusted against employee leave balance." });
      await Promise.all([
        loadRegularizations(),
        loadCalendar(selectedYear, selectedMonth, selectedEmployeeId),
        loadTodayRecord(selectedEmployeeId || undefined),
      ]);
    } catch (err: any) {
      setAlert({ type: "error", message: err?.message || "Failed to adjust regularization against leave." });
    } finally {
      setActionLoading(false);
    }
  };

  const handleCancelRegularization = async (id: string) => {
    setActionLoading(true);
    try {
      await apiPatch(`/hrms/attendance/regularizations/${id}/cancel`, {
        reason: "Cancelled by employee",
      });
      setAlert({ type: "success", message: "Regularization request cancelled successfully." });
      setDrawerOpen(false);
      await Promise.all([
        loadRegularizations(),
        loadCalendar(selectedYear, selectedMonth, selectedEmployeeId),
        loadTodayRecord(selectedEmployeeId || undefined),
      ]);
    } catch (err: any) {
      setAlert({ type: "error", message: err?.message || "Failed to cancel regularization request." });
    } finally {
      setActionLoading(false);
    }
  };

  const handleConfirmApprovalAction = async () => {
    if (!approvalModal || !approvalModal.item) return;
    const { item, action, remarks } = approvalModal;
    if (action === "APPROVE") {
      await handleApproveRequest(item.id, remarks);
    } else if (action === "REJECT_LOP") {
      await handleRejectRequest(item.id, remarks);
    } else if (action === "ADJUST_LEAVE") {
      await handleAdjustLeaveRequest(item.id, remarks);
    }
    setApprovalModal(null);
  };

  const handleOpenEvidenceModal = async (item: RegularizationItem) => {
    setEvidenceModal({
      isOpen: true,
      item,
      loading: true,
      remarks: "Verified against site visit and live tracking records",
      evidence: null,
    });
    try {
      const res = await apiGet<any>(`/hrms/attendance/regularizations/${item.id}/evidence`);
      if (res?.data) {
        setEvidenceModal({
          isOpen: true,
          item,
          loading: false,
          remarks: "Verified against site visit and live tracking records",
          evidence: res.data,
        });
        return;
      }
    } catch {
      // Fallback
    }

    try {
      const fallbackRes = await apiGet<any>(
        `/hrms/site-visits/evidence?employee_id=${item.employee_id}&date=${item.attendance_date}`
      );
      setEvidenceModal({
        isOpen: true,
        item,
        loading: false,
        remarks: "Verified against site visit and live tracking records",
        evidence: fallbackRes?.data || {
          employee_id: item.employee_id,
          employee_name: item.employee_name,
          date: item.attendance_date,
          reason: item.reason,
          attendance_issue: "Missing Punch",
          site_visits: [],
          tracking_sessions: [],
        },
      });
    } catch {
      setEvidenceModal({
        isOpen: true,
        item,
        loading: false,
        remarks: "Verified against site visit and live tracking records",
        evidence: {
          employee_id: item.employee_id,
          employee_name: item.employee_name,
          date: item.attendance_date,
          reason: item.reason,
          attendance_issue: "Missing Punch",
          site_visits: [],
          tracking_sessions: [],
        },
      });
    }
  };

  const handleSavePolicy = async (e?: React.FormEvent) => {
    if (e) e.preventDefault();
    setPolicySaving(true);
    try {
      const payload = {
        ...policyForm,
        grace_end_time: computedTimings.graceEnd,
        late_start_time: computedTimings.lateStart,
        geofence_radius_meters: Number(policyForm.geofence_radius_meters) || 150,
        grace_period_minutes: Number(policyForm.grace_period_minutes) || 15,
        early_exit_buffer_minutes: Number(policyForm.early_exit_buffer_minutes) || 15,
        monthly_late_limit: Number(policyForm.monthly_late_limit) || 3,
        enable_overtime: Boolean(policyForm.enable_overtime),
        overtime_after_minutes: Math.max(0, Number(policyForm.overtime_after_minutes ?? 30)),
        overtime_multiplier: Math.max(1, Number(policyForm.overtime_multiplier ?? 1.5)),
      };
      const res = await apiPut<AttendancePolicy>("/hrms/attendance/policy", payload);
      if (res?.data) {
        setPolicy(res.data);
        setPolicyForm({
          ...res.data,
          shift_start_time: convertTo24h(res.data.shift_start_time || "10:30"),
          shift_end_time: convertTo24h(res.data.shift_end_time || "19:00"),
          direct_half_day_time: convertTo24h(res.data.direct_half_day_time || "11:31"),
          enable_overtime: Boolean(res.data.enable_overtime),
          overtime_after_minutes: Number(res.data.overtime_after_minutes ?? 30),
          overtime_multiplier: Number(res.data.overtime_multiplier ?? 1.5),
        });
        setAlert({
          type: "success",
          message: "Attendance Policy saved successfully to PostgreSQL. Rules updated for company.",
        });
        loadCalendar(selectedYear, selectedMonth);
      }
    } catch (err: any) {
      setAlert({ type: "error", message: err?.message || "Failed to save attendance policy." });
    } finally {
      setPolicySaving(false);
    }
  };

  // Calendar month change
  const handlePrevMonth = () => {
    if (selectedMonth === 1) {
      setSelectedYear((y) => y - 1);
      setSelectedMonth(12);
    } else {
      setSelectedMonth((m) => m - 1);
    }
  };

  const handleNextMonth = () => {
    if (selectedMonth === 12) {
      setSelectedYear((y) => y + 1);
      setSelectedMonth(1);
    } else {
      setSelectedMonth((m) => m + 1);
    }
  };

  const handleCurrentMonth = () => {
    const today = new Date();
    setSelectedYear(today.getFullYear());
    setSelectedMonth(today.getMonth() + 1);
  };

  const monthNames = [
    "January", "February", "March", "April", "May", "June",
    "July", "August", "September", "October", "November", "December",
  ];

  return (
    <AppShell activeKey="hrms-attendance">
      <main className="page">
        <Breadcrumb trail={["HRMS", "Attendance"]} />

        <div className="page-header">
          <div>
            <h1>Attendance</h1>
          </div>
        </div>

        {/* Screen Tabs — Approval and Settings strictly gated by separate RBAC permissions */}
        <div className="hrms-tabs-nav">
          <button
            type="button"
            className={`hrms-tab-btn ${activeTab === "view" ? "active" : ""}`}
            onClick={() => setActiveTab("view")}
          >
            <IconCalendar />
            <span>View</span>
          </button>
          {canApproveAttendance && (
            <button
              type="button"
              className={`hrms-tab-btn ${activeTab === "approval" ? "active" : ""}`}
              onClick={() => setActiveTab("approval")}
            >
              <IconCheckSquare />
              <span>Approval</span>
            </button>
          )}
          {canConfigureAttendance && (
            <button
              type="button"
              className={`hrms-tab-btn ${activeTab === "settings" ? "active" : ""}`}
              onClick={() => setActiveTab("settings")}
            >
              <IconSettings />
              <span>Settings</span>
            </button>
          )}
        </div>

        {/* View Tab (Day 3 Complete Employee Attendance Dashboard) */}
        {activeTab === "view" && (
          <div className="hrms-tab-content">
            {/* Global Alert Notification */}
            {alert && (
              <div
                className={`hrms-badge ${
                  alert.type === "success"
                    ? "hrms-badge-success"
                    : alert.type === "error"
                    ? "hrms-badge-danger"
                    : "hrms-badge-warning"
                }`}
                style={{
                  padding: "12px 18px",
                  borderRadius: "8px",
                  fontSize: "13.5px",
                  marginBottom: "16px",
                  display: "flex",
                  justifyContent: "space-between",
                  alignItems: "center",
                  width: "100%",
                }}
              >
                <span>{alert.message}</span>
                <button
                  type="button"
                  onClick={() => setAlert(null)}
                  style={{ background: "none", border: "none", cursor: "pointer", fontWeight: "bold" }}
                >
                  ✕
                </button>
              </div>
            )}

            <div className="hrms-attendance-container">
              {/* ================================================================
                  ORDER 1–4: Today's Date, Current Time, Assigned Office, GPS Status
                  ================================================================ */}
              <div className="hrms-top-status-bar">
                <div className="hrms-time-date-group">
                  {/* Order 1: Today's Date */}
                  <div className="hrms-date-chip">
                    <span className="hrms-date-chip-label">Today's Date</span>
                    <span className="hrms-date-chip-value">
                      {formatDateIST(now)}
                    </span>
                  </div>

                  {/* Order 2: Current Time */}
                  <div className="hrms-live-clock" title="Live System Time (IST)">
                    <span className="hrms-clock-pulse" />
                    <span>
                      {now.toLocaleTimeString("en-IN", {
                        timeZone: TIMEZONE_IST,
                        hour: "2-digit",
                        minute: "2-digit",
                        second: "2-digit",
                        hour12: true,
                      })}
                    </span>
                  </div>
                </div>

                <div className="hrms-office-gps-group">
                  {/* Order 3: Assigned Office & Multi-Location Indicator */}
                  <div className="hrms-office-pill" title="Assigned Office Locations">
                    <svg width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2">
                      <path d="M20 10c0 6-8 12-8 12s-8-6-8-12a8 8 0 0 1 16 0Z" />
                      <circle cx="12" cy="10" r="3" />
                    </svg>
                    <span>
                      {!hasAssignedLocation
                        ? "No Office Location Assigned"
                        : (activeOffice as any)?.name || (office as any)?.name || "Assigned Office"}
                    </span>
                    {!hasAssignedLocation ? (
                      <span style={{ background: "#fef2f2", color: "#b91c1c", fontSize: "11px", fontWeight: 700, padding: "1px 6px", borderRadius: "4px" }}>
                        Assignment Required
                      </span>
                    ) : permittedOffices.length > 1 ? (
                      <span style={{ background: "#e0f2fe", color: "#0369a1", fontSize: "11px", fontWeight: 700, padding: "1px 6px", borderRadius: "4px" }}>
                        {permittedOffices.length} offices permitted
                      </span>
                    ) : (
                      <span style={{ opacity: 0.7, fontSize: "11px" }}>({allowedRadius}m radius)</span>
                    )}
                  </div>

                  {/* Order 3.5: Accuracy Badge */}
                  {gpsAccuracy !== null && (
                    <div
                      className="hrms-office-pill"
                      style={evaluateGpsAccuracy(gpsAccuracy).badgeStyle}
                      title={`Reported GPS Accuracy: ±${Math.round(gpsAccuracy)}m`}
                    >
                      <span>{evaluateGpsAccuracy(gpsAccuracy).label}</span>
                    </div>
                  )}

                  {/* Order 4: GPS Status */}
                  <div
                    className={`hrms-gps-pill ${
                      gpsStatus === "denied"
                        ? "denied"
                        : currentDistance === null
                        ? "acquiring"
                        : isInsideGeofence
                        ? "inside"
                        : "outside"
                    }`}
                  >
                    <svg width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2">
                      <circle cx="12" cy="12" r="10" />
                      <circle cx="12" cy="12" r="4" />
                      <line x1="12" y1="2" x2="12" y2="4" />
                      <line x1="12" y1="20" x2="12" y2="22" />
                      <line x1="2" y1="12" x2="4" y2="12" />
                      <line x1="20" y1="12" x2="22" y2="12" />
                    </svg>
                    <span>
                      {gpsStatus === "denied"
                        ? "GPS Denied"
                        : currentDistance !== null
                        ? isInsideGeofence
                          ? `Inside (${currentDistance}m)`
                          : `Outside (${currentDistance}m)`
                        : "Acquiring GPS..."}
                    </span>
                  </div>

                  {/* Refresh / Retry Location Button */}
                  <button
                    type="button"
                    className="hrms-cal-nav-btn"
                    onClick={requestRealGps}
                    title="Refresh Real Device GPS"
                    style={{ padding: "6px 10px" }}
                  >
                    🔄 Refresh GPS
                  </button>
                </div>
              </div>

              {/* ================================================================
                  ORDER 5 & 6: Punch Card & Live Working Timer
                  ================================================================ */}
              <div className="hrms-punch-container">
                {/* Order 5: Punch Card */}
                <div className="hrms-punch-card">
                  <div style={{ display: "flex", justifyContent: "space-between", alignItems: "flex-start" }}>
                    <div>
                      <h2 className="hrms-section-title">Punch Card Container</h2>
                      <div className="hrms-section-desc">
                        {!todayRecord?.punch_in
                          ? "Verify your office geofence and punch in to begin your daily shift."
                          : !todayRecord?.punch_out
                          ? `Session started at ${formatDateTimeIST(todayRecord.punch_in)}`
                          : todayRecord.punch_in_source === "BIOMETRIC_TERMINAL" ||
                            todayRecord.punch_out_source === "BIOMETRIC_TERMINAL" ||
                            todayRecord.punch_in_source === "MOBILE_BIOMETRIC"
                          ? `Last door OUT at ${formatDateTimeIST(todayRecord.punch_out)} — swipe IN anytime to resume`
                          : `Punched out at ${formatDateTimeIST(todayRecord.punch_out)}`}
                      </div>
                    </div>

                    {todayRecord?.status && (
                      <span
                        className={`hrms-cal-status-badge ${
                          todayRecord.status === "PRESENT"
                            ? "status-present"
                            : todayRecord.status === "LATE"
                            ? "status-late"
                            : "status-half-day"
                        }`}
                      >
                        {todayRecord.status}
                      </span>
                    )}
                  </div>

                  <div className="hrms-punch-hero">
                    {isViewingOtherEmployee ? (
                      <div style={{ padding: "20px 24px", background: "#f8fafc", borderRadius: "10px", border: "1px solid #cbd5e1", textAlign: "center", width: "100%", margin: "8px 0" }}>
                        <div style={{ fontSize: "32px", marginBottom: "8px" }}>👤</div>
                        <h3 style={{ fontSize: "15px", fontWeight: 700, color: "#1e293b", margin: "0 0 6px 0" }}>
                          Viewing Attendance: {selectedEmployee ? `${selectedEmployee.display_name || selectedEmployee.full_name || `${selectedEmployee.first_name || ""} ${selectedEmployee.last_name || ""}`.trim() || selectedEmployee.email || "Selected Employee"} (${selectedEmployee.employee_code || selectedEmployee.code || "EMP"})` : "Selected Employee"}
                        </h3>
                        <p style={{ color: "#64748b", fontSize: "12.5px", margin: "0 0 12px 0" }}>
                          Punch In and Punch Out controls are restricted to your own personal employee session.
                        </p>
                        <button
                          type="button"
                          className="btn btn-sm btn-primary"
                          style={{ fontSize: "12px", padding: "5px 14px", borderRadius: "6px" }}
                          onClick={() => handleSelectEmployee("")}
                        >
                          Return to My Attendance
                        </button>
                      </div>
                    ) : !hasAssignedLocation && !todayRecord?.punch_in ? (
                      <div
                        data-testid="no-location-assigned-banner"
                        style={{
                          padding: "20px 24px",
                          background: "#fffbeb",
                          borderRadius: "10px",
                          border: "1px solid #fcd34d",
                          textAlign: "center",
                          width: "100%",
                          margin: "8px 0",
                        }}
                      >
                        <div style={{ fontSize: "28px", marginBottom: "8px" }}>📍</div>
                        <h3 style={{ fontSize: "15px", fontWeight: 700, color: "#92400e", margin: "0 0 6px 0" }}>
                          No Office Location Assigned
                        </h3>
                        <p style={{ color: "#78350f", fontSize: "12.5px", margin: 0 }}>
                          Punch In and Punch Out are unavailable until an administrator assigns an eligible office location to your account.
                        </p>
                      </div>
                    ) : !todayRecord?.punch_in ? (
                      // Before Punch In
                      <>
                        <button
                          type="button"
                          className="hrms-punch-btn in"
                          onClick={handlePunchIn}
                          disabled={actionLoading || isAcquiringGps || !isInsideGeofence}
                          title={
                            !isInsideGeofence
                              ? `Punch In blocked: You are outside the ${allowedRadius}m geofence.`
                              : "Punch In for Today (Acquires fresh GPS)"
                          }
                          data-testid="punch-in-button"
                        >
                          <span className="hrms-punch-btn-icon">⏱️</span>
                          <span className="hrms-punch-btn-label">
                            {isAcquiringGps ? "ACQUIRING GPS..." : actionLoading ? "VERIFYING..." : "PUNCH IN"}
                          </span>
                        </button>

                        <div className="hrms-punch-distance-chip">
                          {gpsStatus === "denied" || (typeof navigator !== "undefined" && !navigator.geolocation) ? (
                            <span style={{ color: "#dc2626" }}>
                              ✕ GPS Unavailable / Denied (Outside Geofence — enable browser GPS to punch in)
                            </span>
                          ) : isAcquiringGps || currentDistance === null ? (
                            <span style={{ color: "#1d4ed8" }}>
                              ⏳ Acquiring GPS location...
                            </span>
                          ) : isInsideGeofence ? (
                            <span style={{ color: "#059669" }}>
                              ✓ Inside Geofence: {activeOffice?.name || "Office"} ({currentDistance} m — {allowedRadius}m allowed)
                            </span>
                          ) : (
                            <span style={{ color: "#dc2626" }}>
                              ✕ Outside Geofence ({currentDistance} m from {activeOffice?.name || "office"} — {allowedRadius}m allowed)
                            </span>
                          )}
                        </div>

                        {gpsAccuracy !== null && evaluateGpsAccuracy(gpsAccuracy).message && (
                          <div style={{ fontSize: "12px", color: evaluateGpsAccuracy(gpsAccuracy).isAcceptable ? "#b45309" : "#b91c1c", marginTop: "6px", textAlign: "center" }}>
                            {evaluateGpsAccuracy(gpsAccuracy).message}
                          </div>
                        )}
                      </>
                    ) : !todayRecord?.punch_out ? (
                      // After Punch In (Active session -> Punch Out button)
                      <>
                        <button
                          type="button"
                          className="hrms-punch-btn out"
                          onClick={handlePunchOut}
                          disabled={actionLoading}
                          title="Punch Out and Lock Attendance for Today"
                          data-testid="punch-out-button"
                        >
                          <span className="hrms-punch-btn-icon">🚪</span>
                          <span className="hrms-punch-btn-label">
                            {actionLoading ? "LOCKING..." : "PUNCH OUT"}
                          </span>
                        </button>

                        <div className="hrms-punch-distance-chip">
                          <span style={{ color: "#0f172a" }}>
                            Punched in at {formatDateTimeIST(todayRecord.punch_in)} (
                            {todayRecord.punch_in_source === "BIOMETRIC_TERMINAL" || todayRecord.punch_in_source === "MOBILE_BIOMETRIC"
                              ? formatPunchSourceLabel(todayRecord.punch_in_source)
                              : `${todayRecord.punch_in_distance ?? currentDistance}m from office`}
                            )
                          </span>
                        </div>

                        {geofenceStatus && !geofenceStatus.is_inside && (
                          <div
                            style={{
                              marginTop: "10px",
                              padding: "10px 14px",
                              borderRadius: "8px",
                              background: geofenceStatus.status === "EXPIRED" ? "#fef2f2" : "#fffbeb",
                              border: `1px solid ${geofenceStatus.status === "EXPIRED" ? "#fecaca" : "#fde68a"}`,
                              color: geofenceStatus.status === "EXPIRED" ? "#991b1b" : "#92400e",
                              fontSize: "12.5px",
                              display: "flex",
                              flexDirection: "column",
                              gap: "4px",
                              textAlign: "left",
                            }}
                          >
                            <div style={{ display: "flex", justifyContent: "space-between", alignItems: "center" }}>
                              <strong style={{ display: "flex", alignItems: "center", gap: "6px" }}>
                                <span>{geofenceStatus.status === "EXPIRED" ? "🚨" : "⚠️"}</span>
                                <span>
                                  {geofenceStatus.status === "EXPIRED"
                                    ? "Boundary Return Timeout Expired"
                                    : "Outside Office Geofence Perimeter"}
                                </span>
                              </strong>
                              {geofenceStatus.status === "OUTSIDE_PENDING" && timerRemainingSeconds !== null && (
                                <span
                                  style={{
                                    background: timerRemainingSeconds < 30 ? "#dc2626" : "#d97706",
                                    color: "#ffffff",
                                    padding: "2px 8px",
                                    borderRadius: "12px",
                                    fontWeight: 800,
                                    fontSize: "11px",
                                  }}
                                >
                                  ⏱️ {timerRemainingSeconds}s remaining
                                </span>
                              )}
                            </div>
                            <div>
                              {geofenceStatus.warning_message ||
                                `Current distance: ${geofenceStatus.distance_meters}m (Permitted radius: ${geofenceStatus.boundary_radius_meters}m).`}
                            </div>
                            {geofenceStatus.status === "OUTSIDE_PENDING" && timerRemainingSeconds !== null && (
                              <div style={{ fontSize: "11px", opacity: 0.9 }}>
                                Return inside the office boundary before timer expiry to resolve this warning and prevent an automatic violation log.
                              </div>
                            )}
                          </div>
                        )}
                      </>
                    ) : todayRecord.punch_in_source === "BIOMETRIC_TERMINAL" ||
                      todayRecord.punch_out_source === "BIOMETRIC_TERMINAL" ||
                      todayRecord.punch_in_source === "MOBILE_BIOMETRIC" ? (
                      // Biometric / Door Access day (multiple IN -> OUT cycles allowed during working hours)
                      <div style={{ padding: "18px 12px", textAlign: "center" }} data-testid="door-tracking-status-card">
                        <div style={{ fontSize: "40px", marginBottom: "6px" }}>🚪</div>
                        <h3 style={{ fontSize: "17px", fontWeight: 700, color: "#1e3a8a", margin: 0 }}>
                          Currently Outside — Door Tracking Active
                        </h3>
                        <p style={{ color: "#475569", fontSize: "13px", marginTop: "6px", marginBottom: "12px" }}>
                          Last OUT at <strong>{formatDateTimeIST(todayRecord.punch_out)}</strong>.
                          Multiple IN / OUT door swipes are recorded automatically during working hours.
                        </p>
                        <div style={{ display: "flex", justifyContent: "center", gap: "10px", flexWrap: "wrap", marginBottom: "12px", fontSize: "12.5px" }}>
                          <span style={{ padding: "4px 10px", borderRadius: "999px", background: "#ecfdf5", color: "#065f46", border: "1px solid #a7f3d0" }}>
                            Inside: <strong>{Math.floor((todayRecord.total_inside_minutes || 0) / 60)}h {String((todayRecord.total_inside_minutes || 0) % 60).padStart(2, "0")}m</strong>
                          </span>
                          <span style={{ padding: "4px 10px", borderRadius: "999px", background: "#fffbeb", color: "#92400e", border: "1px solid #fde68a" }}>
                            Out / Break: <strong>{Math.floor((todayRecord.total_outside_minutes || 0) / 60)}h {String((todayRecord.total_outside_minutes || 0) % 60).padStart(2, "0")}m</strong>
                          </span>
                          <span style={{ padding: "4px 10px", borderRadius: "999px", background: "#eff6ff", color: "#1d4ed8", border: "1px solid #bfdbfe" }}>
                            Swipes: <strong>{Math.max(todayRecord.punch_count || 0, todayLogCount)}</strong>
                          </span>
                        </div>
                        <button
                          type="button"
                          className="btn btn-sm btn-secondary"
                          onClick={() => setPunchLogDrawerDate(todayRecord.attendance_date)}
                        >
                          View All IN / OUT Logs
                        </button>
                      </div>
                    ) : (
                      // Completed pure-Geofence Session
                      <div style={{ padding: "20px 0", textAlign: "center" }}>
                        <div style={{ fontSize: "48px", marginBottom: "8px" }}>✅</div>
                        <h3 style={{ fontSize: "18px", fontWeight: "bold", color: "#065f46" }}>
                          Attendance Locked for Today
                        </h3>
                        <p style={{ color: "#64748b", fontSize: "13px", marginTop: "4px" }}>
                          Total logged: {todayRecord.working_minutes} minutes. No further punches permitted.
                        </p>
                      </div>
                    )}
                  </div>

                  <div style={{ fontSize: "12px", color: "#64748b", textAlign: "center", marginTop: "10px" }}>
                    Shift Policy: {formatTime12h(policy?.shift_start_time || "10:30")} –{" "}
                    {formatTime12h(policy?.shift_end_time || "19:00")} • Grace up to{" "}
                    {formatTime12h(policy?.grace_end_time || "10:45")} • Half Day after{" "}
                    {formatTime12h(policy?.direct_half_day_time || "11:31")}
                  </div>
                </div>

                {/* Order 6: Working Timer */}
                <div className="hrms-timer-card">
                  <div>
                    <div className="hrms-timer-label">
                      <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2">
                        <circle cx="12" cy="12" r="10" />
                        <polyline points="12 6 12 12 16 14" />
                      </svg>
                      <span>
                        {!todayRecord?.punch_in
                          ? "Estimated Shift Hours"
                          : !todayRecord?.punch_out
                          ? "Live Working Timer"
                          : "Total Working Time Today"}
                      </span>
                    </div>

                    {/* Big Live Monospace Timer */}
                    <div className="hrms-timer-digits" data-testid="live-working-timer">
                      {formatDuration(liveWorkingSeconds)}
                    </div>

                    <div className="hrms-timer-digits-sub">
                      <span>Hours</span>
                      <span>Minutes</span>
                      <span>Seconds</span>
                    </div>
                  </div>

                  <div className="hrms-timer-status-row">
                    <span style={{ fontSize: "12.5px", color: "#94a3b8" }}>Session Status</span>
                    <span
                      style={{
                        fontSize: "12px",
                        fontWeight: 700,
                        color: !todayRecord?.punch_in
                          ? "#94a3b8"
                          : !todayRecord?.punch_out
                          ? "#38bdf8"
                          : "#4ade80",
                        textTransform: "uppercase",
                      }}
                    >
                      {!todayRecord?.punch_in
                        ? "Not Started"
                        : !todayRecord?.punch_out
                        ? "In Progress • Active"
                        : todayRecord.punch_in_source === "BIOMETRIC_TERMINAL" ||
                          todayRecord.punch_out_source === "BIOMETRIC_TERMINAL" ||
                          todayRecord.punch_in_source === "MOBILE_BIOMETRIC"
                        ? "Outside • Door Active"
                        : "Completed"}
                    </span>
                  </div>
                </div>
              </div>

              {/* ================================================================
                  ORDER 7: Today's Summary Card (Read-only)
                  ================================================================ */}
              <div className="hrms-summary-grid">
                {selectedEmployee && (
                  <div style={{ gridColumn: "1 / -1", padding: "8px 14px", background: "#eff6ff", border: "1px solid #bfdbfe", borderRadius: "8px", fontSize: "12.5px", color: "#1e40af", fontWeight: 600, display: "flex", justifyContent: "space-between", alignItems: "center" }}>
                    <span>
                      ℹ️ Displaying Today's Summary for: <strong>{selectedEmployee.display_name || selectedEmployee.full_name || `${selectedEmployee.first_name || ""} ${selectedEmployee.last_name || ""}`.trim() || "Employee"}</strong> ({selectedEmployee.employee_code || selectedEmployee.code || "EMP"} • {selectedEmployee.department || "General"})
                    </span>
                    <button
                      type="button"
                      onClick={() => handleSelectEmployee("")}
                      style={{ background: "none", border: "none", color: "#1d4ed8", cursor: "pointer", textDecoration: "underline", fontSize: "12px", fontWeight: 600 }}
                    >
                      Return to My Attendance
                    </button>
                  </div>
                )}
                <div className="hrms-summary-item">
                  <span className="hrms-summary-label">Punch In</span>
                  <span className="hrms-summary-value">
                    {todayRecord?.punch_in ? formatDateTimeIST(todayRecord.punch_in) : "—"}
                  </span>
                </div>

                <div className="hrms-summary-item">
                  <span className="hrms-summary-label">Punch Out</span>
                  <span className="hrms-summary-value">
                    {todayRecord?.punch_out
                      ? formatDateTimeIST(todayRecord.punch_out)
                      : todayRecord?.punch_in
                      ? "In Progress"
                      : "—"}
                  </span>
                </div>

                <div className="hrms-summary-item">
                  <span className="hrms-summary-label">Working Hours</span>
                  <span className="hrms-summary-value">
                    {todayRecord?.punch_in
                      ? `${Math.floor(liveWorkingSeconds / 3600)}h ${Math.floor((liveWorkingSeconds % 3600) / 60)}m`
                      : "0h 0m"}
                  </span>
                </div>

                <div className="hrms-summary-item">
                  <span className="hrms-summary-label">Late Minutes</span>
                  <span className="hrms-summary-value" style={{ color: !todayRecord?.is_exempt && (todayRecord?.late_minutes || 0) > 0 ? "#b45309" : "inherit" }}>
                    {todayRecord?.is_exempt
                      ? "0 mins (Exempt)"
                      : todayRecord?.late_minutes
                      ? `${todayRecord.late_minutes} mins`
                      : "0 mins"}
                  </span>
                </div>

                {todayRecord?.can_view_overtime && (
                  <div className="hrms-summary-item" data-testid="today-overtime-summary">
                    <span className="hrms-summary-label">Overtime</span>
                    <span className="hrms-summary-value" style={{ color: (todayRecord?.overtime_minutes || 0) > 0 ? "#1d4ed8" : "inherit" }}>
                      {(todayRecord?.overtime_minutes || 0) > 0
                        ? `+${Math.floor((todayRecord?.overtime_minutes || 0) / 60)}h ${String((todayRecord?.overtime_minutes || 0) % 60).padStart(2, "0")}m`
                        : "0h 00m"}
                    </span>
                  </div>
                )}

                <div className="hrms-summary-item">
                  <span className="hrms-summary-label">Office Name</span>
                  <span className="hrms-summary-value" style={{ fontSize: "13.5px" }}>
                    {office?.name || "Inhyma Thane Office"}
                  </span>
                </div>

                <div className="hrms-summary-item">
                  <span className="hrms-summary-label">Geofence Status</span>
                  <span className="hrms-summary-value" style={{ fontSize: "13.5px" }}>
                    {todayRecord?.punch_in_source === "BIOMETRIC_TERMINAL" ||
                    todayRecord?.punch_in_source === "MOBILE_BIOMETRIC"
                      ? `Exempt (${formatPunchSourceLabel(todayRecord.punch_in_source)})`
                      : isInsideGeofence
                      ? "Verified Inside"
                      : "Outside Zone"}
                  </span>
                </div>

                <div className="hrms-summary-item">
                  <span className="hrms-summary-label">Punch Source / Logs</span>
                  <span className="hrms-summary-value" style={{ fontSize: "12.5px", display: "flex", alignItems: "center", gap: "6px", flexWrap: "wrap" }}>
                    <span>
                      {todayRecord?.punch_in_source
                        ? formatPunchSourceLabel(todayRecord.punch_in_source)
                        : "Biometric or Geofence"}
                    </span>
                    <button
                      type="button"
                      className="btn btn-sm btn-secondary"
                      style={{ fontSize: "11px", padding: "2px 8px" }}
                      onClick={() =>
                        setPunchLogDrawerDate(
                          todayRecord?.attendance_date ||
                            new Date().toLocaleDateString("en-CA", { timeZone: "Asia/Kolkata" })
                        )
                      }
                      data-testid="open-punch-log-drawer-btn"
                    >
                      View IN/OUT ({Math.max(todayRecord?.punch_count || 0, todayLogCount)})
                    </button>
                  </span>
                </div>
              </div>

              {/* ================================================================
                  ORDER 8: Attendance Calendar Container (Monthly matrix & edit icon rules)
                  ================================================================ */}
              <div className="hrms-calendar-card">
                <div className="hrms-cal-header">
                  <div>
                    <h2 className="hrms-section-title">
                      {calendarViewMode === "all"
                        ? "All Employees Attendance Calendar"
                        : selectedEmployee
                        ? `${selectedEmployee.display_name || selectedEmployee.full_name || `${selectedEmployee.first_name || ""} ${selectedEmployee.last_name || ""}`.trim() || selectedEmployee.email || "Employee"} (${selectedEmployee.employee_code || selectedEmployee.code || "EMP"}) — Monthly Attendance Calendar`
                        : "Monthly Attendance Calendar"}
                    </h2>
                    <div className="hrms-section-desc">
                      {calendarViewMode === "all"
                        ? "Monthly matrix across all authorized employees with date details and filters."
                        : selectedEmployee
                        ? `Viewing detailed attendance history, punches, work duration, and regularizations for ${selectedEmployee.display_name || selectedEmployee.full_name || `${selectedEmployee.first_name || ""} ${selectedEmployee.last_name || ""}`.trim() || selectedEmployee.email || "Employee"} (${selectedEmployee.department || "General"}).`
                        : "Personal and authorized employee attendance calendar view."}
                    </div>
                  </div>

                  {isPrivileged && (
                    <div className="hrms-view-mode-toggle" style={{ display: "inline-flex", flexWrap: "wrap", maxWidth: "100%", background: "#f1f5f9", padding: "4px", borderRadius: "8px", gap: "4px" }}>
                      <button
                        type="button"
                        className={`btn btn-sm ${calendarViewMode === "individual" ? "btn-primary" : "btn-secondary"}`}
                        style={{ padding: "4px 12px", fontSize: "12px", borderRadius: "6px" }}
                        onClick={() => {
                          setCalendarViewMode("individual");
                          setSearchParams((prev) => {
                            const next = new URLSearchParams(prev);
                            next.set("view", "individual");
                            return next;
                          }, { replace: true });
                        }}
                      >
                        Individual Calendar
                      </button>
                      <button
                        type="button"
                        className={`btn btn-sm ${calendarViewMode === "all" ? "btn-primary" : "btn-secondary"}`}
                        style={{ padding: "4px 12px", fontSize: "12px", borderRadius: "6px" }}
                        onClick={() => {
                          setCalendarViewMode("all");
                          setSearchParams((prev) => {
                            const next = new URLSearchParams(prev);
                            next.set("view", "all");
                            return next;
                          }, { replace: true });
                        }}
                      >
                        All Employees Calendar
                      </button>
                    </div>
                  )}

                  {calendarViewMode === "individual" && isPrivileged && employees.length > 0 && (
                    <div style={{ display: "flex", flexWrap: "wrap", alignItems: "center", gap: "8px", maxWidth: "100%" }}>
                      <label htmlFor="attendance-emp-select" style={{ fontSize: "12px", fontWeight: 700, color: "#475569" }}>
                        Employee:
                      </label>
                      <select
                        id="attendance-emp-select"
                        value={selectedEmployeeId}
                        onChange={(e) => handleSelectEmployee(e.target.value)}
                        className="form-control"
                        style={{ width: "auto", minWidth: 0, maxWidth: "100%", fontWeight: 600, padding: "5px 10px", fontSize: "13px" }}
                      >
                        <option value="">My Attendance</option>
                        {employees.map((emp) => (
                          <option key={emp.id} value={emp.id}>
                            {emp.display_name || emp.full_name || `${emp.first_name || ""} ${emp.last_name || ""}`.trim() || emp.email || "Employee"} ({emp.employee_code || emp.code || "EMP"} • {emp.department || "No Dept"})
                          </option>
                        ))}
                      </select>
                      {selectedEmployeeId && (
                        <button
                          type="button"
                          className="btn btn-sm btn-outline"
                          style={{ fontSize: "11px", padding: "4px 8px", borderRadius: "6px" }}
                          onClick={() => handleSelectEmployee("")}
                          title="Switch back to My Attendance"
                        >
                          ✕ Back to My Attendance
                        </button>
                      )}
                    </div>
                  )}

                  <div className="hrms-cal-nav">
                    <button type="button" className="hrms-cal-nav-btn" onClick={handlePrevMonth}>
                      ‹ Prev
                    </button>
                    <div className="hrms-cal-month-title">
                      {monthNames[selectedMonth - 1]} {selectedYear}
                    </div>
                    <button type="button" className="hrms-cal-nav-btn" onClick={handleNextMonth}>
                      Next ›
                    </button>
                    <button type="button" className="hrms-cal-nav-btn" onClick={handleCurrentMonth}>
                      Today
                    </button>
                  </div>

                  {/* Status Color Legend */}
                  <div className="hrms-cal-legend">
                    <div className="hrms-cal-legend-item">
                      <span className="hrms-cal-legend-dot" style={{ background: "#10b981" }} />
                      <span>Present</span>
                    </div>
                    <div className="hrms-cal-legend-item">
                      <span className="hrms-cal-legend-dot" style={{ background: "#f59e0b" }} />
                      <span>Late</span>
                    </div>
                    <div className="hrms-cal-legend-item">
                      <span className="hrms-cal-legend-dot" style={{ background: "#f97316" }} />
                      <span>Half Day</span>
                    </div>
                    <div className="hrms-cal-legend-item">
                      <span className="hrms-cal-legend-dot" style={{ background: "#ef4444" }} />
                      <span>Missing / Absent</span>
                    </div>
                    <div className="hrms-cal-legend-item">
                      <span className="hrms-cal-legend-dot" style={{ background: "#d97706" }} />
                      <span>Leave</span>
                    </div>
                    <div className="hrms-cal-legend-item">
                      <span className="hrms-cal-legend-dot" style={{ background: "#8b5cf6" }} />
                      <span>Holiday</span>
                    </div>
                    <div className="hrms-cal-legend-item">
                      <span className="hrms-cal-legend-dot" style={{ background: "#94a3b8" }} />
                      <span>Weekend</span>
                    </div>
                  </div>
                </div>

                {/* Calendar Days Matrix (Individual View) */}
                {calendarViewMode === "individual" && (
                <div className="hrms-cal-grid">
                  {["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"].map((w) => (
                    <div key={w} className="hrms-cal-weekday">
                      {w}
                    </div>
                  ))}

                  {/* Leading offset empty cells for weekday alignment (Phase H) */}
                  {Array.from({ length: firstDayWeekdayOffset }).map((_, idx) => (
                    <div key={`pad-${idx}`} className="hrms-cal-day padding" />
                  ))}

                  {monthlyGridDays.map((day) => {
                    const isToday =
                      day.day_number === now.getDate() &&
                      selectedMonth === now.getMonth() + 1 &&
                      selectedYear === now.getFullYear();

                    const rawStatus = (day.status || "").trim().toUpperCase().replace(/\s+/g, "_");
                    const isWeekend = rawStatus === "WEEKEND";

                    // ==============================================================
                    // Day 3.6 — Regularize Button Rules:
                    // Show pencil on:
                    // Late, Half Day, Missing Punch, Outside Geofence (is_irregular),
                    // Pending, Absent.
                    // Never show on:
                    // Present, Holiday, Weekend, Future, Approved Leave, In Progress.
                    // ==============================================================
                    const isNeverEditable =
                      rawStatus === "WEEKEND" ||
                      rawStatus === "HOLIDAY" ||
                      rawStatus === "FUTURE" ||
                      rawStatus === "IN_PROGRESS" ||
                      rawStatus === "NOT_PUNCHED" ||
                      rawStatus === "APPROVED_LEAVE" ||
                      rawStatus === "LEAVE" ||
                      rawStatus === "ON_LEAVE" ||
                      day.regularization_status === "APPROVED" ||
                      (rawStatus === "PRESENT" && !day.is_irregular && day.regularization_status !== "PENDING");

                    const canEdit =
                      !isNeverEditable &&
                      (rawStatus === "LATE" ||
                        rawStatus === "HALF_DAY" ||
                        rawStatus === "MISSING_PUNCH" ||
                        rawStatus === "ABSENT" ||
                        rawStatus.includes("MISSING") ||
                        day.is_irregular ||
                        day.regularization_status === "PENDING" ||
                        day.can_regularize);

                    let badgeClass = "status-scheduled";
                    if (rawStatus === "PRESENT") badgeClass = "status-present";
                    else if (rawStatus === "LATE") badgeClass = "status-late";
                    else if (rawStatus === "HALF_DAY") badgeClass = "status-half-day";
                    else if (rawStatus === "MISSING_PUNCH" || rawStatus.includes("MISSING")) badgeClass = "status-missing-punch";
                    else if (rawStatus === "IN_PROGRESS") badgeClass = "status-in-progress";
                    else if (rawStatus === "WEEKEND") badgeClass = "status-weekend";
                    else if (rawStatus === "ABSENT") badgeClass = "status-absent";
                    else if (rawStatus === "HOLIDAY") badgeClass = "status-holiday";
                    else if (rawStatus === "LEAVE" || rawStatus === "APPROVED_LEAVE" || rawStatus === "ON_LEAVE") badgeClass = "status-leave";

                    if (day.regularization_status === "PENDING") {
                      badgeClass = "status-pending";
                    }

                    return (
                      <div
                        key={day.date}
                        className={`hrms-cal-day ${isToday ? "today" : ""} ${isWeekend ? "weekend" : ""} ${rawStatus === "FUTURE" ? "future" : ""}`}
                        data-testid={`calendar-day-${day.date}`}
                      >
                        {/* Top: Day number, Today pill, Pencil top-right (Phase I) */}
                        <div className="hrms-cal-day-top">
                          <div className="hrms-cal-day-top-left">
                            <span className="hrms-cal-day-num">{day.day_number}</span>
                            {isToday && <span className="hrms-today-pill">TODAY</span>}
                          </div>
                          {canEdit ? (
                            <button
                              type="button"
                              className="hrms-cal-pencil-btn"
                              onClick={() => handleOpenRegularization(day)}
                              title={
                                day.regularization_status === "PENDING"
                                  ? "Regularization Pending Review"
                                  : "Request Attendance Regularization"
                              }
                              data-testid={`regularize-btn-${day.date}`}
                            >
                              ✏️
                            </button>
                          ) : null}
                        </div>

                        {/* Middle: Status badge */}
                        <div className="hrms-cal-day-middle">
                          {rawStatus !== "FUTURE" && rawStatus !== "NOT_PUNCHED" ? (
                            <span className={`hrms-cal-status-badge ${badgeClass}`} title={rawStatus === "HOLIDAY" && day.holiday_name ? day.holiday_name : (day.leave_type_name || "")}>
                              {day.regularization_status === "PENDING"
                                ? "Pending Regularization"
                                : day.regularization_status === "APPROVED"
                                ? "APPROVED"
                                : rawStatus === "HOLIDAY"
                                ? (day.holiday_name ? `HOLIDAY: ${day.holiday_name}` : "HOLIDAY")
                                : (rawStatus === "LEAVE" || rawStatus === "APPROVED_LEAVE" || rawStatus === "ON_LEAVE")
                                ? (day.leave_type_name || "LEAVE")
                                : rawStatus === "HALF_DAY"
                                ? "Half Day"
                                : rawStatus === "MISSING_PUNCH" || rawStatus.includes("MISSING")
                                ? "Missing Punch"
                                : rawStatus === "IN_PROGRESS"
                                ? "In Progress"
                                : rawStatus === "WEEKEND"
                                ? "Weekend"
                                : rawStatus === "ABSENT"
                                ? "Absent"
                                : rawStatus === "PRESENT" && day.is_exempt
                                ? "Present (Exempt)"
                                : rawStatus === "PRESENT"
                                ? "Present"
                                : rawStatus === "LATE"
                                ? "Late"
                                : day.status}
                            </span>
                          ) : null}
                        </div>

                        {/* Bottom: Punch In, Punch Out, Total Hours, Late minutes */}
                        <div className="hrms-cal-day-bottom">
                          {day.punch_in && (
                            <div className="hrms-cal-timing-row">
                              <span className="hrms-cal-timing-label">In:</span>
                              <span className="hrms-cal-timing-val">{day.punch_in}</span>
                            </div>
                          )}
                          {day.punch_out && (
                            <div className="hrms-cal-timing-row">
                              <span className="hrms-cal-timing-label">Out:</span>
                              <span className="hrms-cal-timing-val">{day.punch_out}</span>
                            </div>
                          )}
                          {(day.working_minutes !== null && day.working_minutes !== undefined && day.working_minutes > 0) ? (
                            <div className="hrms-cal-timing-row">
                              <span className="hrms-cal-timing-label">Hours:</span>
                              <span className="hrms-cal-timing-val">
                                {Math.floor(day.working_minutes / 60)}h {day.working_minutes % 60}m
                              </span>
                            </div>
                          ) : (day as any).total_hours ? (
                            <div className="hrms-cal-timing-row">
                              <span className="hrms-cal-timing-label">Hours:</span>
                              <span className="hrms-cal-timing-val">{(day as any).total_hours}</span>
                            </div>
                          ) : null}
                          {day.late_minutes > 0 && (
                            <div className="hrms-cal-timing-row late">
                              <span className="hrms-cal-timing-label">Late:</span>
                              <span className="hrms-cal-timing-val">+{day.late_minutes}m</span>
                            </div>
                          )}
                          {day.early_exit_minutes > 0 && (
                            <div className="hrms-cal-timing-row early-exit">
                              <span className="hrms-cal-timing-label">Exit:</span>
                              <span className="hrms-cal-timing-val">-{day.early_exit_minutes}m</span>
                            </div>
                          )}
                          {day.can_view_overtime && (day.overtime_minutes || 0) > 0 && (
                            <div className="hrms-cal-timing-row" style={{ color: "#1d4ed8", fontWeight: 700 }} data-testid={`ot-badge-${day.date}`}>
                              <span className="hrms-cal-timing-label">OT:</span>
                              <span className="hrms-cal-timing-val">
                                +{Math.floor((day.overtime_minutes || 0) / 60)}h {String((day.overtime_minutes || 0) % 60).padStart(2, "0")}m
                              </span>
                            </div>
                          )}
                        </div>
                      </div>
                    );
                  })}
                </div>
                )}

                {/* All Employees Attendance Matrix View */}
                {calendarViewMode === "all" && (
                  <div className="hrms-all-cal-container" style={{ padding: "16px 20px" }}>
                    {/* Filter bar */}
                    <div className="hrms-all-cal-filter-bar">
                      <div className="hrms-filter-group">
                        <label className="hrms-filter-label">Filter Department:</label>
                        <select
                          className="form-control hrms-filter-select"
                          value={selectedDeptFilter}
                          onChange={(e) => setSelectedDeptFilter(e.target.value)}
                        >
                          <option value="">All Departments</option>
                          {(allCalData?.departments || []).map((d) => (
                            <option key={d} value={d}>{d}</option>
                          ))}
                        </select>
                      </div>

                      <div className="hrms-filter-group">
                        <label className="hrms-filter-label">Filter Branch:</label>
                        <select
                          className="form-control hrms-filter-select"
                          value={selectedBranchFilter}
                          onChange={(e) => setSelectedBranchFilter(e.target.value)}
                        >
                          <option value="">All Branches</option>
                          {(allCalData?.branches || []).map((b) => (
                            <option key={b} value={b}>{b}</option>
                          ))}
                        </select>
                      </div>

                      <div className="hrms-filter-group">
                        <label className="hrms-filter-label">Search Employee:</label>
                        <input
                          type="text"
                          className="form-control hrms-filter-input"
                          placeholder="Search name or ID..."
                          value={allCalEmpFilter}
                          onChange={(e) => setAllCalEmpFilter(e.target.value)}
                          style={{ minWidth: "180px" }}
                        />
                      </div>

                      {(selectedDeptFilter || selectedBranchFilter || allCalEmpFilter) && (
                        <button
                          type="button"
                          className="btn btn-secondary btn-sm"
                          onClick={() => {
                            setSelectedDeptFilter("");
                            setSelectedBranchFilter("");
                            setAllCalEmpFilter("");
                          }}
                        >
                          Reset Filters
                        </button>
                      )}

                      <div style={{ marginLeft: "auto", fontSize: "12px", color: "#64748b", fontWeight: 600 }}>
                        Showing {allCalData?.employees?.length || 0} employee(s) • {monthNames[selectedMonth - 1]} {selectedYear}
                      </div>
                    </div>

                    {loadingAllCal ? (
                      <AllCalendarSkeletonTable />
                    ) : allCalError ? (
                      <div className="alert alert-error" style={{ margin: "20px 0", display: "flex", alignItems: "center", justifyContent: "space-between" }}>
                        <span>{allCalError}</span>
                        <button
                          type="button"
                          className="btn btn-sm btn-secondary"
                          onClick={() => loadAllCalendar(selectedYear, selectedMonth, selectedDeptFilter, selectedBranchFilter)}
                        >
                          Retry
                        </button>
                      </div>
                    ) : !allCalData?.employees || allCalData.employees.length === 0 ? (
                      <div className="hrms-empty-state" style={{ padding: "48px 16px", textAlign: "center" }}>
                        <div style={{ fontSize: "16px", fontWeight: 600, color: "#334155" }}>
                          No attendance records found
                        </div>
                        <div style={{ fontSize: "13px", color: "#64748b", marginTop: "4px" }}>
                          There are no employees or attendance entries matching the selected month and filters.
                        </div>
                      </div>
                    ) : (
                      <div className="hrms-all-cal-table-wrap">
                        <table className="hrms-all-cal-table">
                          <thead>
                            <tr>
                              <th className="th-sticky-emp" style={{ minWidth: "220px", textAlign: "left" }}>
                                Employee Details
                              </th>
                              <th title="Total Present Days" style={{ minWidth: "38px", textAlign: "center", color: "#16a34a" }}>P</th>
                              <th title="Total Absent Days" style={{ minWidth: "38px", textAlign: "center", color: "#dc2626" }}>A</th>
                              <th title="Total Leave Days" style={{ minWidth: "38px", textAlign: "center", color: "#d97706" }}>L</th>
                              <th title="Total Half Days" style={{ minWidth: "38px", textAlign: "center", color: "#ea580c" }}>HD</th>
                              <th title="Total Hours Worked" style={{ minWidth: "55px", textAlign: "center" }}>Hrs</th>
                              {Array.from({ length: allCalData.total_days }, (_, i) => i + 1).map((d) => {
                                const dt = new Date(selectedYear, selectedMonth - 1, d);
                                const isSun = dt.getDay() === 0;
                                const isSat = dt.getDay() === 6;
                                return (
                                  <th
                                    key={d}
                                    style={{
                                      minWidth: "34px",
                                      textAlign: "center",
                                      padding: "6px 2px",
                                      background: isSun ? "#f1f5f9" : isSat ? "#f8fafc" : undefined,
                                      color: isSun ? "#94a3b8" : "#475569"
                                    }}
                                  >
                                    <div style={{ fontSize: "10px", fontWeight: 500, textTransform: "uppercase" }}>
                                      {["Su", "Mo", "Tu", "We", "Th", "Fr", "Sa"][dt.getDay()]}
                                    </div>
                                    <div style={{ fontSize: "12px", fontWeight: 700 }}>{d}</div>
                                  </th>
                                );
                              })}
                            </tr>
                          </thead>
                          <tbody>
                            {allCalData.employees
                              .filter((emp: any) => {
                                if (allCalEmpFilter.trim()) {
                                  const term = allCalEmpFilter.toLowerCase();
                                  const name = `${emp.employee_name || ""} ${emp.employee_id || ""}`.toLowerCase();
                                  if (!name.includes(term)) return false;
                                }
                                return true;
                              })
                              .map((emp: any) => (
                                <tr key={emp.employee_id}>
                                  <td className="td-sticky-emp">
                                    <div style={{ display: "flex", alignItems: "center", justifyContent: "space-between", gap: "8px" }}>
                                      <div style={{ minWidth: 0 }}>
                                        <div style={{ fontWeight: 600, color: "#1e293b", fontSize: "13px", whiteSpace: "nowrap", overflow: "hidden", textOverflow: "ellipsis" }}>
                                          {emp.employee_name}
                                        </div>
                                        <div style={{ fontSize: "11px", color: "#64748b", display: "flex", gap: "6px" }}>
                                          <span style={{ fontWeight: 600, color: "#0284c7" }}>{emp.employee_code || emp.employee_id}</span>
                                          {emp.department && <span>• {emp.department}</span>}
                                        </div>
                                      </div>
                                      <button
                                        type="button"
                                        className="btn btn-secondary btn-sm"
                                        style={{ fontSize: "11px", padding: "2px 6px", whiteSpace: "nowrap", flexShrink: 0 }}
                                        title={`Open ${emp.employee_name}'s individual calendar`}
                                        onClick={() => {
                                          handleSelectEmployee(emp.employee_id);
                                          setCalendarViewMode("individual");
                                          setSearchParams((prev) => {
                                            const next = new URLSearchParams(prev);
                                            next.set("employee_id", emp.employee_id);
                                            next.set("view", "individual");
                                            return next;
                                          }, { replace: true });
                                        }}
                                      >
                                        Open
                                      </button>
                                    </div>
                                  </td>
                                  <td style={{ textAlign: "center", fontWeight: 700, color: "#16a34a", fontSize: "12px" }}>
                                    {emp.summary?.present || 0}
                                  </td>
                                  <td style={{ textAlign: "center", fontWeight: 700, color: "#dc2626", fontSize: "12px" }}>
                                    {emp.summary?.absent || 0}
                                  </td>
                                  <td style={{ textAlign: "center", fontWeight: 700, color: "#d97706", fontSize: "12px" }}>
                                    {emp.summary?.leave || 0}
                                  </td>
                                  <td style={{ textAlign: "center", fontWeight: 700, color: "#ea580c", fontSize: "12px" }}>
                                    {emp.summary?.half_day || 0}
                                  </td>
                                  <td style={{ textAlign: "center", fontWeight: 600, color: "#475569", fontSize: "11px" }}>
                                    {emp.summary?.total_working_hours || "0h"}
                                  </td>
                                  {emp.days?.map((dInfo: any) => {
                                    let btnClass = "st-not-punched";
                                    let label = "—";
                                    if (dInfo.status === "PRESENT") {
                                      btnClass = dInfo.is_late ? "st-late" : "st-present";
                                      label = dInfo.is_late ? "L" : "P";
                                    } else if (dInfo.status === "HALF_DAY") {
                                      btnClass = "st-half-day";
                                      label = "HD";
                                    } else if (dInfo.status === "ON_LEAVE") {
                                      btnClass = "st-leave";
                                      label = "LV";
                                    } else if (dInfo.status === "HOLIDAY") {
                                      btnClass = "st-holiday";
                                      label = "H";
                                    } else if (dInfo.status === "WEEKEND") {
                                      btnClass = "st-weekend";
                                      label = "WE";
                                    } else if (dInfo.status === "ABSENT") {
                                      btnClass = "st-absent";
                                      label = "A";
                                    } else if (dInfo.status === "IN_PROGRESS") {
                                      btnClass = "st-in-progress";
                                      label = "IP";
                                    }

                                    return (
                                      <td key={dInfo.day} style={{ textAlign: "center", padding: "4px 2px" }}>
                                        <button
                                          type="button"
                                          className={`hrms-all-cal-cell-btn ${btnClass}`}
                                          title={`Day ${dInfo.day} (${dInfo.date}): ${dInfo.status}${dInfo.punch_in ? ` | In: ${dInfo.punch_in}` : ""}${dInfo.punch_out ? ` | Out: ${dInfo.punch_out}` : ""} - Click for details`}
                                          onClick={() => setActiveDayDetail({ employee: emp, day: dInfo })}
                                        >
                                          {label}
                                        </button>
                                      </td>
                                    );
                                  })}
                                </tr>
                              ))}
                          </tbody>
                        </table>
                      </div>
                    )}
                  </div>
                )}
              </div>
            </div>

            {/* Attendance Day Details Modal */}
            {activeDayDetail && (
              <div className="hrms-modal-overlay" onClick={() => setActiveDayDetail(null)}>
                <div className="hrms-modal-card" onClick={(e) => e.stopPropagation()}>
                  <div style={{ padding: "16px 20px", borderBottom: "1px solid #e2e8f0", display: "flex", justifyContent: "space-between", alignItems: "flex-start", background: "#f8fafc" }}>
                    <div>
                      <div style={{ fontSize: "16px", fontWeight: 700, color: "#1e293b" }}>
                        Attendance Day Details
                      </div>
                      <div style={{ fontSize: "12px", color: "#64748b", marginTop: "2px" }}>
                        {activeDayDetail.day.date} ({monthNames[selectedMonth - 1]} {activeDayDetail.day.day}, {selectedYear})
                      </div>
                    </div>
                    <button
                      type="button"
                      style={{ background: "none", border: "none", fontSize: "18px", color: "#64748b", cursor: "pointer" }}
                      onClick={() => setActiveDayDetail(null)}
                    >
                      ✕
                    </button>
                  </div>

                  <div style={{ padding: "20px" }}>
                    <div style={{ background: "#f1f5f9", padding: "12px 14px", borderRadius: "8px", marginBottom: "16px", display: "flex", justifyContent: "space-between", alignItems: "center" }}>
                      <div>
                        <div style={{ fontWeight: 700, fontSize: "14px", color: "#0f172a" }}>
                          {activeDayDetail.employee.employee_name}
                        </div>
                        <div style={{ fontSize: "12px", color: "#475569" }}>
                          ID: <span style={{ fontWeight: 600, color: "#0284c7" }}>{activeDayDetail.employee.employee_id}</span>
                          {activeDayDetail.employee.department && ` • Dept: ${activeDayDetail.employee.department}`}
                          {activeDayDetail.employee.branch && ` • Branch: ${activeDayDetail.employee.branch}`}
                        </div>
                      </div>
                      <div style={{ textAlign: "right" }}>
                        <span className={`hrms-badge ${
                          activeDayDetail.day.status === "PRESENT" ? "badge-success" :
                          activeDayDetail.day.status === "ABSENT" ? "badge-danger" :
                          activeDayDetail.day.status === "HALF_DAY" ? "badge-warning" :
                          activeDayDetail.day.status === "ON_LEAVE" ? "badge-warning" : "badge-neutral"
                        }`} style={{ fontSize: "12px", padding: "4px 8px" }}>
                          {activeDayDetail.day.status.replace(/_/g, " ")}
                        </span>
                      </div>
                    </div>

                    <div style={{ display: "grid", gridTemplateColumns: "1fr 1fr", gap: "12px", fontSize: "13px" }}>
                      <div style={{ background: "#f8fafc", padding: "10px", borderRadius: "6px", border: "1px solid #e2e8f0" }}>
                        <div style={{ color: "#64748b", fontSize: "11px", fontWeight: 600, textTransform: "uppercase" }}>Punch In</div>
                        <div style={{ fontWeight: 700, color: "#0f172a", marginTop: "2px" }}>
                          {activeDayDetail.day.punch_in || "—"}
                        </div>
                      </div>

                      <div style={{ background: "#f8fafc", padding: "10px", borderRadius: "6px", border: "1px solid #e2e8f0" }}>
                        <div style={{ color: "#64748b", fontSize: "11px", fontWeight: 600, textTransform: "uppercase" }}>Punch Out</div>
                        <div style={{ fontWeight: 700, color: "#0f172a", marginTop: "2px" }}>
                          {activeDayDetail.day.punch_out || "—"}
                        </div>
                      </div>

                      <div style={{ background: "#f8fafc", padding: "10px", borderRadius: "6px", border: "1px solid #e2e8f0" }}>
                        <div style={{ color: "#64748b", fontSize: "11px", fontWeight: 600, textTransform: "uppercase" }}>Working Hours</div>
                        <div style={{ fontWeight: 700, color: "#0f172a", marginTop: "2px" }}>
                          {activeDayDetail.day.working_hours || "0h 00m"} ({activeDayDetail.day.working_minutes || 0} mins)
                        </div>
                      </div>

                      <div style={{ background: "#f8fafc", padding: "10px", borderRadius: "6px", border: "1px solid #e2e8f0" }}>
                        <div style={{ color: "#64748b", fontSize: "11px", fontWeight: 600, textTransform: "uppercase" }}>Shift Timing</div>
                        <div style={{ fontWeight: 600, color: "#0f172a", marginTop: "2px" }}>
                          {activeDayDetail.day.shift_name || "General Shift"} ({activeDayDetail.day.shift_start || "10:30"} - {activeDayDetail.day.shift_end || "19:00"})
                        </div>
                      </div>

                      {(activeDayDetail.day.punch_count > 0 || activeDayDetail.day.punch_in_source) && (
                        <>
                          <div style={{ background: "#ecfdf5", padding: "10px", borderRadius: "6px", border: "1px solid #a7f3d0" }}>
                            <div style={{ color: "#065f46", fontSize: "11px", fontWeight: 600, textTransform: "uppercase" }}>Inside Working Time</div>
                            <div style={{ fontWeight: 700, color: "#065f46", marginTop: "2px" }}>
                              {activeDayDetail.day.inside_hours || "0h 00m"} ({activeDayDetail.day.punch_count || 0} swipes)
                            </div>
                          </div>

                          <div style={{ background: "#fffbeb", padding: "10px", borderRadius: "6px", border: "1px solid #fde68a" }}>
                            <div style={{ color: "#92400e", fontSize: "11px", fontWeight: 600, textTransform: "uppercase" }}>Out / Break &amp; Source</div>
                            <div style={{ fontWeight: 700, color: "#92400e", marginTop: "2px" }}>
                              {activeDayDetail.day.outside_hours || "0h 00m"} • {formatPunchSourceLabel(activeDayDetail.day.punch_in_source)}
                            </div>
                          </div>
                        </>
                      )}

                      {activeDayDetail.day.can_view_overtime && (activeDayDetail.day.overtime_minutes || 0) > 0 && (
                        <div style={{ background: "#eff6ff", padding: "10px", borderRadius: "6px", border: "1px solid #bfdbfe", gridColumn: "1 / -1" }}>
                          <div style={{ color: "#1e40af", fontSize: "11px", fontWeight: 600, textTransform: "uppercase" }}>Overtime (Permitted View)</div>
                          <div style={{ fontWeight: 700, color: "#1e3a8a", marginTop: "2px" }}>
                            +{Math.floor((activeDayDetail.day.overtime_minutes || 0) / 60)}h {String((activeDayDetail.day.overtime_minutes || 0) % 60).padStart(2, "0")}m ({activeDayDetail.day.overtime_minutes} mins)
                          </div>
                        </div>
                      )}
                    </div>

                    <div style={{ marginTop: "14px", display: "flex", flexDirection: "column", gap: "8px", fontSize: "12.5px" }}>
                      {activeDayDetail.day.is_exempt && (
                        <div style={{ background: "#dcfce7", color: "#166534", padding: "8px 12px", borderRadius: "6px", fontWeight: 600 }}>
                          ✓ Attendance Exempt: Marked Complete / Present automatically (excluded from Absent, Late &amp; Early Exit penalties).
                        </div>
                      )}
                      {activeDayDetail.day.is_late && (
                        <div style={{ background: "#fef9c3", color: "#854d0e", padding: "8px 12px", borderRadius: "6px", fontWeight: 500 }}>
                          ⚠️ Late Arrival: {activeDayDetail.day.late_minutes} minutes after grace threshold.
                        </div>
                      )}

                      {activeDayDetail.day.holiday_name && (
                        <div style={{ background: "#ede9fe", color: "#5b21b6", padding: "8px 12px", borderRadius: "6px", fontWeight: 500 }}>
                          🎉 Company Holiday: {activeDayDetail.day.holiday_name}
                        </div>
                      )}

                      {activeDayDetail.day.leave_info && (
                        <div style={{ background: "#fef3c7", color: "#92400e", padding: "8px 12px", borderRadius: "6px", fontWeight: 500 }}>
                          🏖️ Approved Leave: {activeDayDetail.day.leave_info.leave_type || "Leave"} ({activeDayDetail.day.leave_info.reason || "Approved"})
                        </div>
                      )}

                      {activeDayDetail.day.regularization_status && activeDayDetail.day.regularization_status !== "NONE" && (
                        <div style={{ background: "#e0f2fe", color: "#0369a1", padding: "8px 12px", borderRadius: "6px", fontWeight: 500 }}>
                          📝 Regularization: {activeDayDetail.day.regularization_status} {activeDayDetail.day.regularization_reason ? `(${activeDayDetail.day.regularization_reason})` : ""}
                        </div>
                      )}

                      {activeDayDetail.day.status === "ABSENT" && (
                        <div style={{ background: "#fee2e2", color: "#991b1b", padding: "8px 12px", borderRadius: "6px", fontWeight: 500 }}>
                          ⚠️ Absent: No check-in recorded. Impacted days are evaluated for LOP (Loss of Pay) deduction during monthly payroll.
                        </div>
                      )}

                      {activeDayDetail.day.status === "WEEKEND" && (
                        <div style={{ background: "#f1f5f9", color: "#475569", padding: "8px 12px", borderRadius: "6px" }}>
                          📅 Scheduled Weekly Off
                        </div>
                      )}
                    </div>
                  </div>

                  <div style={{ padding: "14px 20px", borderTop: "1px solid #e2e8f0", display: "flex", justifyContent: "space-between", gap: "8px", flexWrap: "wrap", background: "#f8fafc" }}>
                    <div style={{ display: "flex", gap: "8px", flexWrap: "wrap" }}>
                      <button
                        type="button"
                        className="btn btn-secondary btn-sm"
                        onClick={() => {
                          setSelectedEmployeeId(activeDayDetail.employee.employee_id);
                          setCalendarViewMode("individual");
                          setActiveDayDetail(null);
                        }}
                      >
                        Open {activeDayDetail.employee.employee_name}'s Full Calendar
                      </button>
                      <button
                        type="button"
                        className="btn btn-secondary btn-sm"
                        onClick={() => {
                          setPunchLogDrawerEmpId(activeDayDetail.employee.employee_id);
                          setPunchLogDrawerDate(activeDayDetail.day.date);
                          setActiveDayDetail(null);
                        }}
                        data-testid="day-detail-view-logs-btn"
                      >
                        View IN / OUT Logs
                      </button>
                    </div>
                    <button
                      type="button"
                      className="btn btn-primary btn-sm"
                      onClick={() => setActiveDayDetail(null)}
                    >
                      Close
                    </button>
                  </div>
                </div>
              </div>
            )}

            {/* ================================================================
                One-day Regularization Drawer (Single Day Only)
                ================================================================ */}
            {drawerOpen && selectedDayForReg && (
              <div className="hrms-drawer-backdrop" onClick={() => setDrawerOpen(false)}>
                <div className="hrms-drawer" onClick={(e) => e.stopPropagation()} data-testid="regularization-drawer">
                  <div className="hrms-drawer-header">
                    <div>
                      <h3 className="hrms-drawer-title">One-Day Regularization</h3>
                      <div className="hrms-drawer-desc">
                        Submit correction for {selectedDayForReg.date}
                      </div>
                    </div>
                    <button
                      type="button"
                      className="hrms-drawer-close"
                      onClick={() => setDrawerOpen(false)}
                    >
                      ✕
                    </button>
                  </div>

                  <form onSubmit={handleSubmitRegularization} style={{ display: "flex", flexDirection: "column", flex: 1 }}>
                    <div className="hrms-drawer-body">
                      {selectedDayForReg.regularization_status === "PENDING" && (
                        <div
                          style={{
                            background: "#fef3c7",
                            border: "1px solid #fde68a",
                            padding: "10px 14px",
                            borderRadius: "8px",
                            fontSize: "12.5px",
                            color: "#92400e",
                            display: "flex",
                            alignItems: "center",
                            gap: "8px",
                          }}
                        >
                          <span style={{ fontSize: "16px" }}>⏳</span>
                          <div>
                            <strong>Pending Supervisor Review:</strong> A regularization request has already been submitted for this date.
                          </div>
                        </div>
                      )}

                      <div style={{ background: "#f8fafc", padding: 12, borderRadius: 8, border: "1px solid #e2e8f0" }}>
                        <div style={{ fontSize: "12px", color: "#64748b", textTransform: "uppercase", fontWeight: 700 }}>
                          Selected Day
                        </div>
                        <div style={{ fontSize: "15px", fontWeight: 700, color: "#0f172a", marginTop: 2 }}>
                          {formatDateIST(selectedDayForReg.date, {
                            weekday: "long",
                            day: "numeric",
                            month: "long",
                            year: "numeric",
                          })}
                        </div>
                        <div style={{ fontSize: "13px", color: "#475569", marginTop: 4 }}>
                          Current Status: <strong>{selectedDayForReg.status}</strong>
                          {selectedDayForReg.late_minutes > 0 && ` (${selectedDayForReg.late_minutes}m late)`}
                          {selectedDayForReg.regularization_status === "PENDING" && " [Pending Regularization]"}
                        </div>
                      </div>

                      {/* Punch In and Punch Out Editable Times */}
                      <div className="hrms-fields-grid-2">
                        <div className="hrms-field-group">
                          <label className="hrms-field-label">Punch In Time *</label>
                          <input
                            type="time"
                            className="hrms-field-input"
                            value={regPunchIn}
                            onChange={(e) => setRegPunchIn(e.target.value)}
                            required
                            data-testid="regularization-punch-in-input"
                          />
                        </div>
                        <div className="hrms-field-group">
                          <label className="hrms-field-label">Punch Out Time *</label>
                          <input
                            type="time"
                            className="hrms-field-input"
                            value={regPunchOut}
                            onChange={(e) => setRegPunchOut(e.target.value)}
                            required
                            data-testid="regularization-punch-out-input"
                          />
                        </div>
                      </div>

                      {/* Total Hours Auto-Calculated */}
                      <div className="hrms-field-group">
                        <label className="hrms-field-label">Total Hours (Auto-Calculated)</label>
                        <div className="hrms-auto-badge" data-testid="regularization-total-hours">
                          ⏱ {calculateTotalHoursLive(regPunchIn, regPunchOut)}
                        </div>
                      </div>

                      {/* Reason Dropdown */}
                      <div className="hrms-field-group">
                        <label className="hrms-field-label">Reason *</label>
                        <select
                          className="hrms-field-input"
                          value={regReason}
                          onChange={(e) => setRegReason(e.target.value)}
                          required
                          data-testid="regularization-reason-select"
                        >
                          <option value="Work From Home">Work From Home</option>
                          <option value="Missing Punch">Missing Punch</option>
                          <option value="Customer site visit">Customer site visit</option>
                          <option value="Client Meeting">Client Meeting</option>
                          <option value="Medical Emergency">Medical Emergency</option>
                          <option value="Traffic Delay">Traffic Delay</option>
                          <option value="Traffic / Transit Delay">Traffic / Transit Delay</option>
                          <option value="GPS Issue">GPS Issue</option>
                          <option value="Other">Other</option>
                        </select>
                      </div>

                      {/* Remarks (Required) */}
                      <div className="hrms-field-group">
                        <label className="hrms-field-label">
                          Remarks * <span style={{ color: "#ef4444" }}>(Required)</span>
                        </label>
                        <textarea
                          rows={3}
                          className="hrms-field-input"
                          value={regNote}
                          onChange={(e) => setRegNote(e.target.value)}
                          placeholder="Provide explanation and remarks for the regularization (Mandatory)..."
                          required
                          data-testid="regularization-note-input"
                        />
                      </div>
                    </div>

                    <div className="hrms-drawer-footer">
                      <button
                        type="button"
                        className="hrms-cal-nav-btn"
                        onClick={() => setDrawerOpen(false)}
                        disabled={regSubmitting || actionLoading}
                      >
                        Cancel
                      </button>
                      {selectedDayForReg.regularization_status === "PENDING" && (() => {
                        const ownPendingReg = regularizations.find(
                          (r) =>
                            r.status === "PENDING" &&
                            r.attendance_date === selectedDayForReg.date &&
                            r.employee_id === (profile as any)?.id
                        );
                        if (!ownPendingReg) return null;
                        return (
                          <button
                            type="button"
                            className="hrms-btn-reject"
                            disabled={actionLoading || regSubmitting}
                            onClick={() => handleCancelRegularization(ownPendingReg.id)}
                            data-testid="drawer-cancel-reg-btn"
                            title="Cancel your pending regularization request"
                          >
                            {actionLoading ? "Cancelling..." : "Cancel Pending Request"}
                          </button>
                        );
                      })()}
                      {isAdmin ? (
                        <>
                          <button
                            type="button"
                            className="hrms-cal-nav-btn"
                            disabled={regSubmitting || selectedDayForReg.regularization_status === "PENDING"}
                            onClick={(e) => handleSubmitRegularization(e, false)}
                            data-testid="submit-regularization-btn"
                          >
                            Send Request
                          </button>
                          {isViewingOtherEmployee && (
                            <button
                              type="button"
                              className="hrms-sim-btn active"
                              disabled={regSubmitting}
                              onClick={(e) => handleSubmitRegularization(e, true)}
                              data-testid="direct-regularize-btn"
                              style={{ padding: "8px 18px", fontSize: "13px" }}
                            >
                              {regSubmitting ? "Processing..." : "Regularize Directly"}
                            </button>
                          )}
                        </>
                      ) : (
                        <button
                          type="submit"
                          className="hrms-sim-btn active"
                          disabled={regSubmitting || selectedDayForReg.regularization_status === "PENDING"}
                          style={{ padding: "8px 18px", fontSize: "13px" }}
                          data-testid="submit-regularization-btn"
                        >
                          {regSubmitting ? "Submitting..." : "Submit Request"}
                        </button>
                      )}
                    </div>
                  </form>
                </div>
              </div>
            )}
          </div>
        )}

        {/* Approval Tab (Live Attendance Regularizations — strictly gated by canApproveAttendance) */}
        {activeTab === "approval" && canApproveAttendance && (
          <div className="hrms-tab-content">
            <div className="hrms-grid-2">
              {/* Card 1: Pending Requests */}
              <div className="card">
                <div className="card-header">
                  <div>
                    <h2 className="hrms-section-title">Pending Requests</h2>
                    <div className="hrms-section-desc">Attendance regularizations and manual punch approvals</div>
                  </div>
                  <span className="hrms-badge-shell">
                    {regularizations.filter((r) => r.status === "PENDING").length} Pending
                  </span>
                </div>
                {regularizations.filter((r) => r.status === "PENDING").length === 0 ? (
                  <div className="hrms-placeholder-box">
                    <div className="hrms-placeholder-icon">
                      <IconClock />
                    </div>
                    <h3 className="hrms-placeholder-title">No Pending Requests</h3>
                    <p className="hrms-placeholder-text">
                      There are currently no attendance correction or regularization requests awaiting supervisor review.
                    </p>
                  </div>
                ) : (
                  <div className="hrms-approval-table-wrapper">
                    <table className="hrms-approval-table" data-testid="pending-approvals-table">
                      <thead>
                        <tr>
                          <th>Employee</th>
                          <th>Date</th>
                          <th>Punch In</th>
                          <th>Punch Out</th>
                          <th>Hours</th>
                          <th>Reason</th>
                          <th>Status</th>
                          <th>Actions</th>
                        </tr>
                      </thead>
                      <tbody>
                        {regularizations
                          .filter((r) => r.status === "PENDING")
                          .map((item) => (
                            <tr key={item.id} data-testid={`approval-row-${item.id}`}>
                              <td>
                                <div style={{ fontWeight: 600 }}>{item.employee_name}</div>
                                {item.employee_email && (
                                  <div style={{ fontSize: "11px", color: "var(--color-muted)" }}>
                                    {item.employee_email}
                                  </div>
                                )}
                              </td>
                              <td style={{ whiteSpace: "nowrap", fontWeight: 500 }}>{item.attendance_date}</td>
                              <td style={{ whiteSpace: "nowrap", fontSize: "12.5px" }}>
                                {item.punch_in_time || item.punch_in || "—"}
                              </td>
                              <td style={{ whiteSpace: "nowrap", fontSize: "12.5px" }}>
                                {item.punch_out_time || item.punch_out || "—"}
                              </td>
                              <td style={{ whiteSpace: "nowrap", fontWeight: 600 }}>
                                {item.total_hours || "—"}
                              </td>
                              <td>
                                <div style={{ fontWeight: 500 }}>{item.reason}</div>
                                {item.notes && (
                                  <div style={{ fontSize: "11.5px", color: "var(--color-muted)", marginTop: "2px" }}>
                                    {item.notes}
                                  </div>
                                )}
                              </td>
                              <td>
                                <span className="status-badge-pending">PENDING</span>
                              </td>
                              <td>
                                {item.employee_id === (profile as any)?.id && !isSelfApprovalAuthorized ? (
                                  <div style={{ display: "inline-flex", alignItems: "center", gap: "6px", flexWrap: "wrap" }}>
                                    <span
                                      className="status-badge-pending"
                                      style={{
                                        background: "#fef3c7",
                                        color: "#92400e",
                                        borderColor: "#fde68a",
                                        fontSize: "11px",
                                        padding: "4px 8px",
                                        display: "inline-block",
                                      }}
                                      data-testid={`self-approval-blocked-${item.id}`}
                                    >
                                      Self-Request (Cannot Self-Approve)
                                    </span>
                                    <button
                                      type="button"
                                      className="hrms-btn-reject"
                                      disabled={actionLoading}
                                      onClick={() => handleCancelRegularization(item.id)}
                                      data-testid={`cancel-reg-btn-${item.id}`}
                                      title="Cancel your own pending regularization request"
                                    >
                                      <span>Cancel Request</span>
                                    </button>
                                  </div>
                                ) : (
                                  <div className="hrms-approval-actions">
                                    <button
                                      type="button"
                                      className="hrms-cal-nav-btn"
                                      onClick={() => handleOpenEvidenceModal(item)}
                                      data-testid={`review-evidence-btn-${item.id}`}
                                      title="Review site visit and live tracking evidence"
                                      style={{
                                        display: "inline-flex",
                                        alignItems: "center",
                                        gap: "5px",
                                        background: item.reason === "Customer site visit" ? "#ecfdf5" : undefined,
                                        borderColor: item.reason === "Customer site visit" ? "#10b981" : undefined,
                                        color: item.reason === "Customer site visit" ? "#065f46" : undefined,
                                        fontWeight: 600,
                                        fontSize: "12px",
                                        padding: "5px 10px",
                                      }}
                                    >
                                      📍 Evidence
                                    </button>
                                    <button
                                      type="button"
                                      className="hrms-btn-approve"
                                      disabled={actionLoading}
                                      onClick={() => handleApproveRequest(item.id, "Approved by Supervisor")}
                                      data-testid={`approve-btn-${item.id}`}
                                      title="Approve regularization"
                                    >
                                      <IconCheckSquare />
                                      <span>Approve</span>
                                    </button>
                                    <button
                                      type="button"
                                      className="hrms-btn-reject"
                                      disabled={actionLoading}
                                      onClick={() => handleRejectRequest(item.id, "Rejected (Mark LOP)")}
                                      data-testid={`reject-btn-${item.id}`}
                                      title="Reject and mark Loss of Pay"
                                    >
                                      <span>Reject</span>
                                    </button>
                                    <button
                                      type="button"
                                      className="hrms-btn-adjust"
                                      disabled={actionLoading}
                                      onClick={() => handleAdjustLeaveRequest(item.id, "Adjusted Against Leave Balance")}
                                      data-testid={`adjust-leave-btn-${item.id}`}
                                      title="Adjust against leave balance"
                                    >
                                      <span>Adjust Leave</span>
                                    </button>
                                  </div>
                                )}
                              </td>
                            </tr>
                          ))}
                      </tbody>
                    </table>
                  </div>
                )}
              </div>

              {/* Card 2: Approved Requests */}
              <div className="card">
                <div className="card-header">
                  <div>
                    <h2 className="hrms-section-title">Approved Requests</h2>
                    <div className="hrms-section-desc">Recently processed attendance regularizations</div>
                  </div>
                  <span className="hrms-badge-shell">
                    {regularizations.filter((r) => r.status !== "PENDING").length} Processed
                  </span>
                </div>
                {regularizations.filter((r) => r.status !== "PENDING").length === 0 ? (
                  <div className="hrms-placeholder-box">
                    <div className="hrms-placeholder-icon">
                      <IconCheckSquare />
                    </div>
                    <h3 className="hrms-placeholder-title">No Approved Requests</h3>
                    <p className="hrms-placeholder-text">
                      No approved attendance modifications have been recorded for the current active cycle.
                    </p>
                  </div>
                ) : (
                  <div className="hrms-approval-table-wrapper">
                    <table className="hrms-approval-table" data-testid="approved-requests-table">
                      <thead>
                        <tr>
                          <th>Employee</th>
                          <th>Date</th>
                          <th>Punch In</th>
                          <th>Punch Out</th>
                          <th>Hours</th>
                          <th>Reason</th>
                          <th>Status</th>
                          <th>Reviewer</th>
                          <th>Remarks</th>
                        </tr>
                      </thead>
                      <tbody>
                        {regularizations
                          .filter((r) => r.status !== "PENDING")
                          .map((item) => (
                            <tr key={item.id}>
                              <td>
                                <div style={{ fontWeight: 600 }}>{item.employee_name}</div>
                              </td>
                              <td style={{ whiteSpace: "nowrap" }}>{item.attendance_date}</td>
                              <td style={{ whiteSpace: "nowrap", fontSize: "12.5px" }}>
                                {item.punch_in_time || item.punch_in || "—"}
                              </td>
                              <td style={{ whiteSpace: "nowrap", fontSize: "12.5px" }}>
                                {item.punch_out_time || item.punch_out || "—"}
                              </td>
                              <td style={{ whiteSpace: "nowrap", fontWeight: 600 }}>
                                {item.total_hours || "—"}
                              </td>
                              <td>
                                <div style={{ fontWeight: 500 }}>{item.reason}</div>
                              </td>
                              <td>
                                <span
                                  className={
                                    item.status === "APPROVED"
                                      ? "status-badge-approved"
                                      : item.status === "CANCELLED"
                                      ? "hrms-badge hrms-badge-neutral"
                                      : "status-badge-rejected"
                                  }
                                >
                                  {item.status}
                                </span>
                              </td>
                              <td>
                                <div style={{ fontSize: "12px", fontWeight: 500 }}>
                                  {item.reviewed_by_name || "Supervisor"}
                                </div>
                                {item.action_taken && (
                                  <div style={{ fontSize: "11px", color: "var(--color-muted)" }}>
                                    {item.action_taken}
                                  </div>
                                )}
                              </td>
                              <td style={{ fontSize: "12px", color: "var(--color-muted)" }}>
                                {item.manager_remarks || "—"}
                              </td>
                            </tr>
                          ))}
                      </tbody>
                    </table>
                  </div>
                )}
              </div>
            </div>

            {/* Modal for Required Manager Remarks */}
            {approvalModal && approvalModal.isOpen && approvalModal.item && (
              <div className="hrms-modal-backdrop" onClick={() => setApprovalModal(null)}>
                <div
                  className="hrms-action-modal-card"
                  onClick={(e) => e.stopPropagation()}
                  data-testid="approval-action-modal"
                >
                  <div className="hrms-action-modal-header">
                    <h3 style={{ margin: 0, fontSize: "16px", fontWeight: 700, color: "#0f172a" }}>
                      {approvalModal.action === "APPROVE"
                        ? "Approve Attendance Regularization"
                        : approvalModal.action === "REJECT_LOP"
                        ? "Reject Regularization (Mark LOP)"
                        : "Adjust Against Leave Balance"}
                    </h3>
                    <button
                      type="button"
                      onClick={() => setApprovalModal(null)}
                      style={{ background: "none", border: "none", fontSize: "18px", cursor: "pointer", color: "#64748b" }}
                    >
                      ✕
                    </button>
                  </div>

                  <div className="hrms-action-modal-body">
                    <div style={{ background: "#f8fafc", padding: "12px 14px", borderRadius: "8px", border: "1px solid #e2e8f0" }}>
                      <div style={{ fontSize: "14px", fontWeight: 700, color: "#0f172a" }}>
                        {approvalModal.item.employee_name}
                      </div>
                      <div style={{ fontSize: "12.5px", color: "#475569", marginTop: 4 }}>
                        Date: <strong>{approvalModal.item.attendance_date}</strong> | In:{" "}
                        <strong>{approvalModal.item.punch_in_time || approvalModal.item.punch_in || "—"}</strong> | Out:{" "}
                        <strong>{approvalModal.item.punch_out_time || approvalModal.item.punch_out || "—"}</strong> | Hours:{" "}
                        <strong>{approvalModal.item.total_hours || "—"}</strong>
                      </div>
                      <div style={{ fontSize: "12px", color: "#64748b", marginTop: 4 }}>
                        Reason: <strong>{approvalModal.item.reason}</strong>
                        {approvalModal.item.notes && ` (${approvalModal.item.notes})`}
                      </div>
                    </div>

                    <div className="hrms-field-group">
                      <label className="hrms-field-label">
                        Manager Remarks * <span style={{ color: "#ef4444" }}>(Mandatory)</span>
                      </label>
                      <textarea
                        rows={3}
                        className="hrms-field-input"
                        value={approvalModal.remarks}
                        onChange={(e) => setApprovalModal({ ...approvalModal, remarks: e.target.value })}
                        placeholder="Enter justification or remarks for this decision..."
                        required
                        data-testid="manager-remarks-input"
                      />
                    </div>
                  </div>

                  <div className="hrms-action-modal-footer">
                    <button
                      type="button"
                      className="hrms-cal-nav-btn"
                      onClick={() => setApprovalModal(null)}
                      disabled={actionLoading}
                    >
                      Cancel
                    </button>
                    <button
                      type="button"
                      className={`hrms-btn-${approvalModal.action === "APPROVE" ? "approve" : approvalModal.action === "REJECT_LOP" ? "reject" : "adjust"}`}
                      onClick={handleConfirmApprovalAction}
                      disabled={actionLoading || !approvalModal.remarks.trim()}
                      data-testid="confirm-approval-action-btn"
                      style={{ padding: "8px 16px" }}
                    >
                      {actionLoading ? "Processing..." : "Confirm Action"}
                    </button>
                  </div>
                </div>
              </div>
            )}
            {/* Regularization Evidence Modal (Site Visit + Live Tracking Evidence) */}
            {evidenceModal && evidenceModal.isOpen && evidenceModal.item && (
              <div className="hrms-modal-backdrop" onClick={() => setEvidenceModal(null)}>
                <div
                  className="hrms-action-modal-card"
                  style={{ maxWidth: "680px", width: "95%" }}
                  onClick={(e) => e.stopPropagation()}
                  data-testid="regularization-evidence-modal"
                >
                  <div className="hrms-action-modal-header">
                    <div>
                      <h3 style={{ margin: 0, fontSize: "17px", fontWeight: 700, color: "#0f172a" }}>
                        Attendance Regularization
                      </h3>
                      <div style={{ fontSize: "12px", color: "#64748b", marginTop: "2px" }}>
                        Review site visit verification &amp; live GPS tracking evidence
                      </div>
                    </div>
                    <button
                      type="button"
                      onClick={() => setEvidenceModal(null)}
                      style={{ background: "none", border: "none", fontSize: "18px", cursor: "pointer", color: "#64748b" }}
                    >
                      ✕
                    </button>
                  </div>

                  <div className="hrms-action-modal-body" style={{ maxHeight: "70vh", overflowY: "auto" }}>
                    {/* Basic details */}
                    <div style={{ background: "#f8fafc", padding: "14px", borderRadius: "8px", border: "1px solid #e2e8f0", marginBottom: "16px" }}>
                      <div style={{ display: "grid", gridTemplateColumns: "1fr 1fr", gap: "10px", fontSize: "13px" }}>
                        <div>
                          <span style={{ color: "#64748b" }}>Employee: </span>
                          <strong style={{ color: "#0f172a" }}>{evidenceModal.item.employee_name}</strong>
                        </div>
                        <div>
                          <span style={{ color: "#64748b" }}>Date: </span>
                          <strong style={{ color: "#0f172a" }}>{evidenceModal.item.attendance_date}</strong>
                        </div>
                        <div>
                          <span style={{ color: "#64748b" }}>Attendance Issue: </span>
                          <strong style={{ color: "#b45309" }}>
                            {evidenceModal.evidence?.attendance_issue || evidenceModal.item.request_type || "Missing Punch"}
                          </strong>
                        </div>
                        <div>
                          <span style={{ color: "#64748b" }}>Employee Reason: </span>
                          <strong style={{ color: "#2563eb" }}>{evidenceModal.item.reason}</strong>
                        </div>
                      </div>
                      {evidenceModal.item.notes && (
                        <div style={{ marginTop: "8px", fontSize: "12px", color: "#475569", borderTop: "1px dashed #cbd5e1", paddingTop: "6px" }}>
                          <span style={{ fontWeight: 600 }}>Remarks: </span>
                          {evidenceModal.item.notes}
                        </div>
                      )}
                    </div>

                    {/* Site Visit Evidence Section */}
                    <div style={{ border: "1px solid #e2e8f0", borderRadius: "8px", padding: "14px", marginBottom: "16px", background: "#fff" }}>
                      <div style={{ display: "flex", justifyContent: "space-between", alignItems: "center", marginBottom: "10px" }}>
                        <h4 style={{ margin: 0, fontSize: "14px", fontWeight: 700, color: "#0f172a", display: "flex", alignItems: "center", gap: "6px" }}>
                          📍 Site Visit Evidence
                        </h4>
                        <span style={{ fontSize: "11px", fontWeight: 600, color: "#059669", background: "#ecfdf5", padding: "2px 8px", borderRadius: "12px" }}>
                          {(evidenceModal.evidence?.site_visits?.length || 0)} Found
                        </span>
                      </div>

                      {evidenceModal.loading ? (
                        <div style={{ display: "flex", flexDirection: "column", gap: "10px" }} aria-hidden="true">
                          <div style={{ background: "#f8fafc", border: "1px solid #e2e8f0", borderRadius: "6px", padding: "12px" }}>
                            <div style={{ display: "flex", justifyContent: "space-between", marginBottom: "8px" }}>
                              <span className="skeleton-line" style={{ width: "40%", height: 16 }} />
                              <span className="skeleton-badge" style={{ width: 60, height: 20 }} />
                            </div>
                            <span className="skeleton-line" style={{ width: "65%", height: 13, marginBottom: 8 }} />
                            <div style={{ display: "grid", gridTemplateColumns: "1fr 1fr", gap: "8px", background: "#fff", padding: "8px 10px", borderRadius: "6px", border: "1px solid #f1f5f9" }}>
                              <span className="skeleton-line" style={{ width: "80%", height: 13 }} />
                              <span className="skeleton-line" style={{ width: "80%", height: 13 }} />
                            </div>
                          </div>
                        </div>
                      ) : !evidenceModal.evidence?.site_visits || evidenceModal.evidence.site_visits.length === 0 ? (
                        <div style={{ fontSize: "12.5px", color: "#64748b", padding: "8px", background: "#f8fafc", borderRadius: "6px" }}>
                          No scheduled site visits found for this employee on this date.
                        </div>
                      ) : (
                        <div style={{ display: "flex", flexDirection: "column", gap: "10px" }}>
                          {evidenceModal.evidence.site_visits.map((sv: any) => (
                            <div
                              key={sv.id}
                              style={{ background: "#f8fafc", border: "1px solid #e2e8f0", borderRadius: "6px", padding: "12px", fontSize: "12.5px" }}
                            >
                              <div style={{ display: "flex", justifyContent: "space-between", alignItems: "flex-start", marginBottom: "8px" }}>
                                <div>
                                  <span style={{ color: "#64748b" }}>Customer: </span>
                                  <strong style={{ color: "#0f172a", fontSize: "13.5px" }}>{sv.customer_site_name}</strong>
                                </div>
                                <span
                                  className={`status-badge-${sv.status === "COMPLETED" ? "approved" : sv.status === "CHECKED_IN" ? "pending" : "scheduled"}`}
                                  style={{ fontSize: "11px", padding: "2px 8px" }}
                                >
                                  {sv.status}
                                </span>
                              </div>
                              <div style={{ color: "#475569", marginBottom: "8px" }}>
                                Scheduled: <strong>{sv.planned_start_time || "—"} – {sv.planned_end_time || "—"}</strong>
                                {sv.site_address && ` | Location: ${sv.site_address}`}
                              </div>

                              <div style={{ display: "grid", gridTemplateColumns: "1fr 1fr", gap: "8px", background: "#fff", padding: "8px 10px", borderRadius: "6px", border: "1px solid #f1f5f9" }}>
                                <div>
                                  <div>Check-in: <strong>{sv.check_in_time ? formatDateTimeIST(sv.check_in_time) : "—"}</strong></div>
                                  <div style={{ fontSize: "11.5px", color: sv.check_in_latitude ? "#059669" : "#64748b" }}>
                                    Check-in Location: {sv.check_in_latitude ? `Captured (${sv.check_in_latitude.toFixed(4)}, ${sv.check_in_longitude.toFixed(4)})` : "Not captured"}
                                  </div>
                                </div>
                                <div>
                                  <div>Check-out: <strong>{sv.check_out_time ? formatDateTimeIST(sv.check_out_time) : "—"}</strong></div>
                                  <div style={{ fontSize: "11.5px", color: sv.check_out_latitude ? "#059669" : "#64748b" }}>
                                    Check-out Location: {sv.check_out_latitude ? `Captured (${sv.check_out_latitude.toFixed(4)}, ${sv.check_out_longitude.toFixed(4)})` : "Not captured"}
                                  </div>
                                </div>
                              </div>
                            </div>
                          ))}
                        </div>
                      )}
                    </div>

                    {/* Live Tracking Evidence Section */}
                    <div style={{ border: "1px solid #e2e8f0", borderRadius: "8px", padding: "14px", marginBottom: "16px", background: "#fff" }}>
                      <div style={{ display: "flex", justifyContent: "space-between", alignItems: "center", marginBottom: "10px" }}>
                        <h4 style={{ margin: 0, fontSize: "14px", fontWeight: 700, color: "#0f172a", display: "flex", alignItems: "center", gap: "6px" }}>
                          🛰️ Live Tracking Evidence
                        </h4>
                        <span style={{ fontSize: "11px", fontWeight: 600, color: "#2563eb", background: "#eff6ff", padding: "2px 8px", borderRadius: "12px" }}>
                          {(evidenceModal.evidence?.tracking_sessions?.length || 0)} Sessions
                        </span>
                      </div>

                      {evidenceModal.loading ? (
                        <div style={{ display: "flex", flexDirection: "column", gap: "10px" }} aria-hidden="true">
                          <div style={{ background: "#f8fafc", border: "1px solid #e2e8f0", borderRadius: "6px", padding: "12px" }}>
                            <div style={{ display: "flex", justifyContent: "space-between", marginBottom: "8px" }}>
                              <span className="skeleton-line" style={{ width: "35%", height: 16 }} />
                              <span className="skeleton-badge" style={{ width: 60, height: 20 }} />
                            </div>
                            <span className="skeleton-line" style={{ width: "50%", height: 13, marginBottom: 8 }} />
                            <div style={{ display: "grid", gridTemplateColumns: "repeat(3, 1fr)", gap: "8px", background: "#fff", padding: "8px 10px", borderRadius: "6px", border: "1px solid #f1f5f9" }}>
                              <span className="skeleton-line" style={{ width: "70%", height: 13 }} />
                              <span className="skeleton-line" style={{ width: "70%", height: 13 }} />
                              <span className="skeleton-line" style={{ width: "70%", height: 13 }} />
                            </div>
                          </div>
                        </div>
                      ) : !evidenceModal.evidence?.tracking_sessions || evidenceModal.evidence.tracking_sessions.length === 0 ? (
                        <div style={{ fontSize: "12.5px", color: "#64748b", padding: "8px", background: "#f8fafc", borderRadius: "6px" }}>
                          No live tracking recorded for this employee on this date.
                        </div>
                      ) : (
                        <div style={{ display: "flex", flexDirection: "column", gap: "10px" }}>
                          {evidenceModal.evidence.tracking_sessions.map((ts: any) => {
                            const hours = Math.floor((ts.total_duration_seconds || 0) / 3600);
                            const mins = Math.floor(((ts.total_duration_seconds || 0) % 3600) / 60);
                            const durationStr = `${hours}h ${mins}m`;
                            return (
                              <div
                                key={ts.id}
                                style={{ background: "#f8fafc", border: "1px solid #e2e8f0", borderRadius: "6px", padding: "12px", fontSize: "12.5px" }}
                              >
                                <div style={{ display: "grid", gridTemplateColumns: "repeat(4, 1fr)", gap: "8px", marginBottom: "10px" }}>
                                  <div>
                                    <div style={{ color: "#64748b", fontSize: "11px" }}>Started</div>
                                    <strong style={{ color: "#0f172a" }}>{ts.start_time ? formatDateTimeIST(ts.start_time) : "—"}</strong>
                                  </div>
                                  <div>
                                    <div style={{ color: "#64748b", fontSize: "11px" }}>Stopped</div>
                                    <strong style={{ color: "#0f172a" }}>{ts.end_time ? formatDateTimeIST(ts.end_time) : (ts.is_active ? "In Progress" : "—")}</strong>
                                  </div>
                                  <div>
                                    <div style={{ color: "#64748b", fontSize: "11px" }}>Duration</div>
                                    <strong style={{ color: "#0f172a" }}>{durationStr}</strong>
                                  </div>
                                  <div>
                                    <div style={{ color: "#64748b", fontSize: "11px" }}>Distance</div>
                                    <strong style={{ color: "#059669" }}>{(ts.approximate_distance_km || 0).toFixed(1)} km</strong>
                                  </div>
                                </div>

                                <div style={{ display: "flex", justifyContent: "flex-end" }}>
                                  <button
                                    type="button"
                                    className="hrms-cal-nav-btn"
                                    onClick={() => setViewRouteSession(ts)}
                                    data-testid={`view-route-btn-${ts.id}`}
                                    style={{
                                      fontSize: "12px",
                                      padding: "5px 12px",
                                      background: "#2563eb",
                                      color: "#fff",
                                      borderColor: "#2563eb",
                                      fontWeight: 600,
                                      cursor: "pointer",
                                    }}
                                  >
                                    🗺️ View Route
                                  </button>
                                </div>
                              </div>
                            );
                          })}
                        </div>
                      )}
                    </div>

                    {/* Manager Remarks */}
                    <div className="hrms-field-group">
                      <label className="hrms-field-label">Manager Remarks / Action Justification</label>
                      <textarea
                        rows={2}
                        className="hrms-field-input"
                        value={evidenceModal.remarks}
                        onChange={(e) => setEvidenceModal({ ...evidenceModal, remarks: e.target.value })}
                        placeholder="Verified against site visit and live tracking records..."
                        data-testid="evidence-manager-remarks-input"
                      />
                    </div>
                  </div>

                  <div className="hrms-action-modal-footer" style={{ display: "flex", justifyContent: "space-between" }}>
                    <button
                      type="button"
                      className="hrms-cal-nav-btn"
                      onClick={() => setEvidenceModal(null)}
                      disabled={actionLoading}
                      data-testid="close-evidence-modal-btn"
                    >
                      Close
                    </button>
                    <div style={{ display: "flex", gap: "8px" }}>
                      <button
                        type="button"
                        className="hrms-btn-adjust"
                        onClick={async () => {
                          const id = evidenceModal.item!.id;
                          const r = evidenceModal.remarks || "Adjusted against leave balance";
                          setEvidenceModal(null);
                          await handleAdjustLeaveRequest(id, r);
                        }}
                        disabled={actionLoading}
                        data-testid="evidence-adjust-leave-btn"
                        style={{ padding: "8px 14px", fontSize: "12.5px" }}
                      >
                        Adjust Against Leave
                      </button>
                      <button
                        type="button"
                        className="hrms-btn-reject"
                        onClick={async () => {
                          const id = evidenceModal.item!.id;
                          const r = evidenceModal.remarks || "Rejected (Mark LOP)";
                          setEvidenceModal(null);
                          await handleRejectRequest(id, r);
                        }}
                        disabled={actionLoading}
                        data-testid="evidence-reject-btn"
                        style={{ padding: "8px 14px", fontSize: "12.5px" }}
                      >
                        Reject / Mark LOP
                      </button>
                      <button
                        type="button"
                        className="hrms-btn-approve"
                        onClick={async () => {
                          const id = evidenceModal.item!.id;
                          const r = evidenceModal.remarks || "Approved based on site visit & tracking evidence";
                          setEvidenceModal(null);
                          await handleApproveRequest(id, r);
                        }}
                        disabled={actionLoading}
                        data-testid="evidence-approve-btn"
                        style={{ padding: "8px 16px", fontSize: "12.5px" }}
                      >
                        Approve
                      </button>
                    </div>
                  </div>
                </div>
              </div>
            )}

            {/* Route Map & Waypoints Modal */}
            {viewRouteSession && (
              <div className="hrms-modal-backdrop" onClick={() => setViewRouteSession(null)}>
                <div
                  className="hrms-action-modal-card"
                  style={{ maxWidth: "700px", width: "95%" }}
                  onClick={(e) => e.stopPropagation()}
                  data-testid="route-detail-modal"
                >
                  <div className="hrms-action-modal-header">
                    <div>
                      <h3 style={{ margin: 0, fontSize: "16px", fontWeight: 700, color: "#0f172a" }}>
                        Travel Route &amp; GPS Checkpoints
                      </h3>
                      <div style={{ fontSize: "12px", color: "#64748b", marginTop: "2px" }}>
                        {viewRouteSession.employee_name || "Employee"} • {viewRouteSession.session_date}
                      </div>
                    </div>
                    <button
                      type="button"
                      onClick={() => setViewRouteSession(null)}
                      style={{ background: "none", border: "none", fontSize: "18px", cursor: "pointer", color: "#64748b" }}
                    >
                      ✕
                    </button>
                  </div>

                  <div className="hrms-action-modal-body" style={{ maxHeight: "65vh", overflowY: "auto" }}>
                    <div style={{ display: "grid", gridTemplateColumns: "repeat(3, 1fr)", gap: "10px", marginBottom: "14px" }}>
                      <div style={{ background: "#f8fafc", padding: "10px", borderRadius: "6px", border: "1px solid #e2e8f0" }}>
                        <div style={{ fontSize: "11px", color: "#64748b" }}>Total Duration</div>
                        <div style={{ fontSize: "15px", fontWeight: 700, color: "#0f172a" }}>
                          {Math.floor(viewRouteSession.total_duration_seconds / 3600)}h {Math.floor((viewRouteSession.total_duration_seconds % 3600) / 60)}m
                        </div>
                      </div>
                      <div style={{ background: "#f8fafc", padding: "10px", borderRadius: "6px", border: "1px solid #e2e8f0" }}>
                        <div style={{ fontSize: "11px", color: "#64748b" }}>Distance</div>
                        <div style={{ fontSize: "15px", fontWeight: 700, color: "#2563eb" }}>
                          {viewRouteSession.approximate_distance_km.toFixed(1)} km
                        </div>
                      </div>
                      <div style={{ background: "#f8fafc", padding: "10px", borderRadius: "6px", border: "1px solid #e2e8f0" }}>
                        <div style={{ fontSize: "11px", color: "#64748b" }}>GPS Waypoints</div>
                        <div style={{ fontSize: "15px", fontWeight: 700, color: "#059669" }}>
                          {viewRouteSession.route_summary?.length || 0} Points
                        </div>
                      </div>
                    </div>

                    {/* Route Vector Visualization */}
                    <div style={{ background: "#0f172a", borderRadius: "8px", padding: "16px", color: "#fff", marginBottom: "14px" }}>
                      <div style={{ fontSize: "12px", color: "#94a3b8", marginBottom: "10px", display: "flex", justifyContent: "space-between" }}>
                        <span>📍 Route Plot (Waypoints Sequence)</span>
                        <span>{viewRouteSession.route_summary?.length ? "Route Recorded" : "No GPS trail"}</span>
                      </div>
                      <div style={{ height: "160px", display: "flex", alignItems: "center", justifyContent: "center", position: "relative" }}>
                        {viewRouteSession.route_summary && viewRouteSession.route_summary.length >= 2 ? (
                          <svg width="100%" height="100%" viewBox="0 0 400 140" preserveAspectRatio="none">
                            <defs>
                              <linearGradient id="routeLineGradEvidence" x1="0%" y1="0%" x2="100%" y2="0%">
                                <stop offset="0%" stopColor="#3b82f6" />
                                <stop offset="50%" stopColor="#10b981" />
                                <stop offset="100%" stopColor="#f59e0b" />
                              </linearGradient>
                            </defs>
                            {(() => {
                              const points = viewRouteSession.route_summary;
                              const minLat = Math.min(...points.map((p: any) => p.lat));
                              const maxLat = Math.max(...points.map((p: any) => p.lat));
                              const minLng = Math.min(...points.map((p: any) => p.lng));
                              const maxLng = Math.max(...points.map((p: any) => p.lng));
                              const latSpan = maxLat - minLat || 0.001;
                              const lngSpan = maxLng - minLng || 0.001;
                              const coords = points.map((p: any) => {
                                const x = 30 + ((p.lng - minLng) / lngSpan) * 340;
                                const y = 120 - ((p.lat - minLat) / latSpan) * 100;
                                return `${x},${y}`;
                              });
                              return (
                                <>
                                  <polyline fill="none" stroke="url(#routeLineGradEvidence)" strokeWidth="4" strokeLinecap="round" strokeLinejoin="round" points={coords.join(" ")} />
                                  {coords.map((pt: string, idx: number) => {
                                    const [cx, cy] = pt.split(",");
                                    const isFirst = idx === 0;
                                    const isLast = idx === coords.length - 1;
                                    return (
                                      <circle
                                        key={idx}
                                        cx={cx}
                                        cy={cy}
                                        r={isFirst || isLast ? 6 : 3}
                                        fill={isFirst ? "#22c55e" : isLast ? "#ef4444" : "#60a5fa"}
                                        stroke="#ffffff"
                                        strokeWidth="1.5"
                                      />
                                    );
                                  })}
                                </>
                              );
                            })()}
                          </svg>
                        ) : (
                          <div style={{ color: "#64748b", fontSize: "12px" }}>
                            Insufficient route points to render map path
                          </div>
                        )}
                      </div>
                      <div style={{ display: "flex", justifyContent: "space-between", fontSize: "11px", color: "#94a3b8", marginTop: "8px" }}>
                        <span style={{ color: "#22c55e" }}>🟢 Start Point</span>
                        <span style={{ color: "#60a5fa" }}>🔵 Waypoints</span>
                        <span style={{ color: "#ef4444" }}>🔴 End Point</span>
                      </div>
                    </div>

                    {/* Waypoints Sequence List */}
                    <div style={{ border: "1px solid #e2e8f0", borderRadius: "6px", padding: "10px" }}>
                      <div style={{ fontSize: "12px", fontWeight: 700, color: "#0f172a", marginBottom: "6px" }}>
                        Recorded Waypoint Coordinates
                      </div>
                      <div style={{ maxHeight: "150px", overflowY: "auto", fontSize: "11.5px", fontFamily: "monospace" }}>
                        {viewRouteSession.route_summary && viewRouteSession.route_summary.length > 0 ? (
                          viewRouteSession.route_summary.map((pt: any, i: number) => (
                            <div key={i} style={{ padding: "4px 6px", borderBottom: "1px solid #f1f5f9", display: "flex", justifyContent: "space-between" }}>
                              <span>#{i + 1} &bull; Lat: {pt.lat?.toFixed(5)}, Lng: {pt.lng?.toFixed(5)}</span>
                              <span style={{ color: "#64748b" }}>{pt.time ? formatDateTimeIST(pt.time) : "—"}</span>
                            </div>
                          ))
                        ) : (
                          <div style={{ color: "#94a3b8", padding: "6px" }}>No detailed coordinates saved.</div>
                        )}
                      </div>
                    </div>
                  </div>

                  <div className="hrms-action-modal-footer">
                    <button
                      type="button"
                      className="hrms-cal-nav-btn"
                      onClick={() => setViewRouteSession(null)}
                      style={{ padding: "6px 14px" }}
                      data-testid="close-route-modal-btn"
                    >
                      Close
                    </button>
                  </div>
                </div>
              </div>
            )}
          </div>
        )}

        {/* Settings Tab (strictly gated by canConfigureAttendance) */}
        {activeTab === "settings" && canConfigureAttendance && (
          <div className="hrms-tab-content">
            <div className="hrms-subtabs-nav">
              <button
                type="button"
                className={`hrms-subtab-btn ${settingsSubTab === "policy" ? "active" : ""}`}
                onClick={() => setSettingsSubTab("policy")}
              >
                Attendance Policy
              </button>
              <button
                type="button"
                className={`hrms-subtab-btn ${settingsSubTab === "exemption" ? "active" : ""}`}
                onClick={() => setSettingsSubTab("exemption")}
              >
                Attendance Exemption
              </button>
              <button
                type="button"
                className={`hrms-subtab-btn ${settingsSubTab === "overtime" ? "active" : ""}`}
                onClick={() => setSettingsSubTab("overtime")}
              >
                Overtime
              </button>
            </div>

            {settingsSubTab === "policy" && (
              <form onSubmit={handleSavePolicy}>
                <div style={{ display: "none" }}>Attendance Policy Configuration</div>
                <div className="hrms-policy-engine-grid">
                  {/* Left Column: Editable Policy Form */}
                  <div className="hrms-policy-form-col">
                    {/* Card 1: Basic Rules */}
                    <div className="hrms-rule-card">
                      <div className="hrms-rule-header">
                        <div>
                          <h3 className="hrms-rule-title">Basic Rules</h3>
                          <div className="hrms-rule-desc">
                            Core shift schedules, weekly offs, and geofence perimeter defaults
                          </div>
                        </div>
                      </div>
                      <div className="hrms-fields-grid-2">
                        <div className="hrms-field-group">
                          <label className="hrms-field-label">Shift Name</label>
                          <input
                            type="text"
                            className="hrms-field-input"
                            value={policyForm.shift_name}
                            onChange={(e) => setPolicyForm({ ...policyForm, shift_name: e.target.value })}
                            required
                            data-testid="policy-shift-name-input"
                          />
                        </div>
                        <div className="hrms-field-group">
                          <label className="hrms-field-label">Payroll Cycle</label>
                          <input
                            type="text"
                            className="hrms-field-input"
                            value={policyForm.payroll_cycle}
                            onChange={(e) => setPolicyForm({ ...policyForm, payroll_cycle: e.target.value })}
                            required
                            data-testid="policy-payroll-cycle-input"
                          />
                        </div>
                        <div className="hrms-field-group">
                          <label className="hrms-field-label">Shift Start Time</label>
                          <input
                            type="time"
                            className="hrms-field-input"
                            value={policyForm.shift_start_time}
                            onChange={(e) => setPolicyForm({ ...policyForm, shift_start_time: e.target.value })}
                            required
                            data-testid="policy-shift-start-input"
                          />
                        </div>
                        <div className="hrms-field-group">
                          <label className="hrms-field-label">Shift End Time</label>
                          <input
                            type="time"
                            className="hrms-field-input"
                            value={policyForm.shift_end_time}
                            onChange={(e) => setPolicyForm({ ...policyForm, shift_end_time: e.target.value })}
                            required
                            data-testid="policy-shift-end-input"
                          />
                        </div>
                        <div className="hrms-field-group">
                          <label className="hrms-field-label">Weekly Off (Weekend)</label>
                          <select
                            className="hrms-field-input"
                            value={policyForm.weekly_off}
                            onChange={(e) => setPolicyForm({ ...policyForm, weekly_off: e.target.value })}
                            data-testid="policy-weekly-off-select"
                          >
                            <option value="Sunday">Sunday Only</option>
                            <option value="Saturday, Sunday">Saturday &amp; Sunday</option>
                            <option value="Saturday">Saturday Only</option>
                            <option value="Friday, Saturday">Friday &amp; Saturday</option>
                          </select>
                        </div>
                        <div className="hrms-field-group">
                          <label className="hrms-field-label">Geofence Radius (meters)</label>
                          <input
                            type="number"
                            className="hrms-field-input"
                            value={policyForm.geofence_radius_meters}
                            onChange={(e) => setPolicyForm({ ...policyForm, geofence_radius_meters: Number(e.target.value) })}
                            min={10}
                            max={5000}
                            required
                            data-testid="policy-geofence-radius-input"
                          />
                        </div>
                      </div>
                    </div>

                    {/* Card 2: Grace Period for Punch-In */}
                    <div className="hrms-rule-card">
                      <div className="hrms-rule-header">
                        <div>
                          <h3 className="hrms-rule-title">Grace Period for Punch-In</h3>
                          <div className="hrms-rule-desc">
                            Allowed arrival window before late penalties apply
                          </div>
                        </div>
                        <label className="hrms-switch" title="Toggle Grace Period">
                          <input
                            type="checkbox"
                            checked={policyForm.enable_grace}
                            onChange={(e) => setPolicyForm({ ...policyForm, enable_grace: e.target.checked })}
                            data-testid="policy-enable-grace-toggle"
                          />
                          <span className="hrms-switch-slider" />
                        </label>
                      </div>
                      <div className="hrms-fields-grid-2">
                        <div className="hrms-field-group">
                          <label className="hrms-field-label">Grace Minutes</label>
                          <input
                            type="number"
                            className="hrms-field-input"
                            value={policyForm.grace_period_minutes}
                            onChange={(e) => setPolicyForm({ ...policyForm, grace_period_minutes: Number(e.target.value) })}
                            min={0}
                            max={120}
                            disabled={!policyForm.enable_grace}
                            data-testid="policy-grace-minutes-input"
                          />
                        </div>
                        <div className="hrms-field-group">
                          <label className="hrms-field-label">Grace Ends (Auto-Calculated)</label>
                          <div className="hrms-auto-badge" data-testid="policy-grace-ends-badge">
                            {formatTime12h(computedTimings.graceEnd)}
                          </div>
                        </div>
                      </div>
                    </div>

                    {/* Card 3: Late Attendance Rules */}
                    <div className="hrms-rule-card">
                      <div className="hrms-rule-header">
                        <div>
                          <h3 className="hrms-rule-title">Late Attendance Rules</h3>
                          <div className="hrms-rule-desc">
                            Monthly accumulation thresholds and recurring late penalties
                          </div>
                        </div>
                        <label className="hrms-switch" title="Toggle Late Marks">
                          <input
                            type="checkbox"
                            checked={policyForm.enable_late_marks}
                            onChange={(e) => setPolicyForm({ ...policyForm, enable_late_marks: e.target.checked })}
                            data-testid="policy-enable-late-toggle"
                          />
                          <span className="hrms-switch-slider" />
                        </label>
                      </div>
                      <div className="hrms-fields-grid-2">
                        <div className="hrms-field-group">
                          <label className="hrms-field-label">Late Starts After (Auto-Calculated)</label>
                          <div className="hrms-auto-badge" data-testid="policy-late-starts-badge">
                            {formatTime12h(computedTimings.lateStart)}
                          </div>
                        </div>
                        <div className="hrms-field-group">
                          <label className="hrms-field-label">Third Late Action</label>
                          <select
                            className="hrms-field-input"
                            value={policyForm.third_late_action}
                            onChange={(e) => setPolicyForm({ ...policyForm, third_late_action: e.target.value })}
                            data-testid="policy-third-late-action-select"
                          >
                            <option value="Half Day">Half Day</option>
                            <option value="Warning Only">Warning Only</option>
                            <option value="Leave Deduction">Leave Deduction</option>
                          </select>
                        </div>
                        <div className="hrms-field-group">
                          <label className="hrms-field-label">Count Late Marks Monthly</label>
                          <label className="hrms-switch">
                            <input
                              type="checkbox"
                              checked={policyForm.count_late_monthly}
                              onChange={(e) => setPolicyForm({ ...policyForm, count_late_monthly: e.target.checked })}
                              data-testid="policy-count-late-monthly-toggle"
                            />
                            <span className="hrms-switch-slider" />
                          </label>
                        </div>
                        <div className="hrms-field-group">
                          <label className="hrms-field-label">Monthly Counter Reset</label>
                          <div style={{ fontSize: "12px", color: "#64748b", marginTop: 6 }}>
                            Monthly counter resets every payroll cycle automatically.
                          </div>
                        </div>
                      </div>
                    </div>

                    {/* Card 4: Severe Late Arrival Rule */}
                    <div className="hrms-rule-card">
                      <div className="hrms-rule-header">
                        <div>
                          <h3 className="hrms-rule-title">Severe Late Arrival Rule</h3>
                          <div className="hrms-rule-desc">
                            Direct Half-Day threshold (arrival after this immediately converts without incrementing late counter)
                          </div>
                        </div>
                        <label className="hrms-switch" title="Toggle Direct Half Day">
                          <input
                            type="checkbox"
                            checked={policyForm.enable_direct_half_day}
                            onChange={(e) => setPolicyForm({ ...policyForm, enable_direct_half_day: e.target.checked })}
                            data-testid="policy-direct-half-day-toggle"
                          />
                          <span className="hrms-switch-slider" />
                        </label>
                      </div>
                      <div className="hrms-fields-grid-2">
                        <div className="hrms-field-group">
                          <label className="hrms-field-label">Trigger After (Time)</label>
                          <input
                            type="time"
                            className="hrms-field-input"
                            value={policyForm.direct_half_day_time}
                            onChange={(e) => setPolicyForm({ ...policyForm, direct_half_day_time: e.target.value })}
                            required
                            disabled={!policyForm.enable_direct_half_day}
                            data-testid="policy-direct-half-day-time-input"
                          />
                        </div>
                        <div className="hrms-field-group">
                          <label className="hrms-field-label">Action</label>
                          <div className="hrms-auto-badge" style={{ color: "#c2410c", background: "#fff7ed", borderColor: "#fed7aa" }}>
                            Half Day
                          </div>
                        </div>
                      </div>
                      <div style={{ fontSize: "12px", color: "#64748b", marginTop: 8 }}>
                        Behavior: Employee arriving after {formatTime12h(policyForm.direct_half_day_time)} immediately becomes Half Day. No late count increment.
                      </div>
                    </div>

                    {/* Card 5: Early Exit Policy */}
                    <div className="hrms-rule-card">
                      <div className="hrms-rule-header">
                        <div>
                          <h3 className="hrms-rule-title">Early Exit Policy</h3>
                          <div className="hrms-rule-desc">
                            Departure before shift end buffer and regularization enforcement
                          </div>
                        </div>
                        <label className="hrms-switch" title="Toggle Early Exit">
                          <input
                            type="checkbox"
                            checked={policyForm.enable_early_exit}
                            onChange={(e) => setPolicyForm({ ...policyForm, enable_early_exit: e.target.checked })}
                            data-testid="policy-early-exit-toggle"
                          />
                          <span className="hrms-switch-slider" />
                        </label>
                      </div>
                      <div className="hrms-fields-grid-3">
                        <div className="hrms-field-group">
                          <label className="hrms-field-label">Allowed Buffer (Mins)</label>
                          <input
                            type="number"
                            className="hrms-field-input"
                            value={policyForm.early_exit_buffer_minutes}
                            onChange={(e) => setPolicyForm({ ...policyForm, early_exit_buffer_minutes: Number(e.target.value) })}
                            min={0}
                            max={120}
                            data-testid="policy-early-exit-buffer-input"
                          />
                        </div>
                        <div className="hrms-field-group">
                          <label className="hrms-field-label">Mark as Early Exit</label>
                          <label className="hrms-switch" style={{ marginTop: 4 }}>
                            <input
                              type="checkbox"
                              checked={policyForm.mark_early_exit}
                              onChange={(e) => setPolicyForm({ ...policyForm, mark_early_exit: e.target.checked })}
                              data-testid="policy-mark-early-exit-toggle"
                            />
                            <span className="hrms-switch-slider" />
                          </label>
                        </div>
                        <div className="hrms-field-group">
                          <label className="hrms-field-label">Auto Regularization Req.</label>
                          <label className="hrms-switch" style={{ marginTop: 4 }}>
                            <input
                              type="checkbox"
                              checked={policyForm.auto_regularization_early_exit}
                              onChange={(e) => setPolicyForm({ ...policyForm, auto_regularization_early_exit: e.target.checked })}
                              data-testid="policy-auto-reg-early-exit-toggle"
                            />
                            <span className="hrms-switch-slider" />
                          </label>
                        </div>
                      </div>
                    </div>

                    {/* Card 6: Missing Punch Policy */}
                    <div className="hrms-rule-card">
                      <div className="hrms-rule-header">
                        <div>
                          <h3 className="hrms-rule-title">Missing Punch Policy</h3>
                          <div className="hrms-rule-desc">
                            Automated marking and regularization requirements for unclosed punches
                          </div>
                        </div>
                      </div>
                      <div className="hrms-fields-grid-2">
                        <div className="hrms-field-group">
                          <label className="hrms-field-label">Missing Punch Out Handling</label>
                          <label className="hrms-switch">
                            <input
                              type="checkbox"
                              checked={policyForm.missing_punch_out}
                              onChange={(e) => setPolicyForm({ ...policyForm, missing_punch_out: e.target.checked })}
                              data-testid="policy-missing-punch-out-toggle"
                            />
                            <span className="hrms-switch-slider" />
                          </label>
                        </div>
                        <div className="hrms-field-group">
                          <label className="hrms-field-label">Missing Punch In Handling</label>
                          <label className="hrms-switch">
                            <input
                              type="checkbox"
                              checked={policyForm.missing_punch_in}
                              onChange={(e) => setPolicyForm({ ...policyForm, missing_punch_in: e.target.checked })}
                              data-testid="policy-missing-punch-in-toggle"
                            />
                            <span className="hrms-switch-slider" />
                          </label>
                        </div>
                        <div className="hrms-field-group">
                          <label className="hrms-field-label">Auto Mark Irregular</label>
                          <label className="hrms-switch">
                            <input
                              type="checkbox"
                              checked={policyForm.auto_mark_irregular}
                              onChange={(e) => setPolicyForm({ ...policyForm, auto_mark_irregular: e.target.checked })}
                              data-testid="policy-auto-irregular-toggle"
                            />
                            <span className="hrms-switch-slider" />
                          </label>
                        </div>
                        <div className="hrms-field-group">
                          <label className="hrms-field-label">Require Regularization</label>
                          <label className="hrms-switch">
                            <input
                              type="checkbox"
                              checked={policyForm.require_regularization}
                              onChange={(e) => setPolicyForm({ ...policyForm, require_regularization: e.target.checked })}
                              data-testid="policy-require-reg-toggle"
                            />
                            <span className="hrms-switch-slider" />
                          </label>
                        </div>
                      </div>
                    </div>

                    {/* Card 7: Optional Advanced Attendance Rules (Collapsible) */}
                    <div className="hrms-rule-card">
                      <div
                        className="hrms-rule-header"
                        style={{ cursor: "pointer", userSelect: "none" }}
                        onClick={() => setAdvancedExpanded(!advancedExpanded)}
                      >
                        <div>
                          <h3 className="hrms-rule-title">
                            Advanced Attendance Rules (Optional) {advancedExpanded ? "▼" : "►"}
                          </h3>
                          <div className="hrms-rule-desc">
                            Notifications, overtime policies, flexible shifts, and role-based grace extensions
                          </div>
                        </div>
                        <button
                          type="button"
                          className="hrms-cal-nav-btn"
                          onClick={(e) => {
                            e.stopPropagation();
                            setAdvancedExpanded(!advancedExpanded);
                          }}
                        >
                          {advancedExpanded ? "Collapse" : "Expand"}
                        </button>
                      </div>

                      {advancedExpanded && (
                        <div className="hrms-fields-grid-2" style={{ marginTop: 14 }}>
                          <div className="hrms-field-group">
                            <label className="hrms-field-label">Consecutive late warning</label>
                            <label className="hrms-switch">
                              <input
                                type="checkbox"
                                checked={policyForm.consecutive_late_warning}
                                onChange={(e) => setPolicyForm({ ...policyForm, consecutive_late_warning: e.target.checked })}
                              />
                              <span className="hrms-switch-slider" />
                            </label>
                          </div>
                          <div className="hrms-field-group">
                            <label className="hrms-field-label">Auto email notification</label>
                            <label className="hrms-switch">
                              <input
                                type="checkbox"
                                checked={policyForm.auto_email_notification}
                                onChange={(e) => setPolicyForm({ ...policyForm, auto_email_notification: e.target.checked })}
                              />
                              <span className="hrms-switch-slider" />
                            </label>
                          </div>
                          <div className="hrms-field-group">
                            <label className="hrms-field-label">Auto manager notification</label>
                            <label className="hrms-switch">
                              <input
                                type="checkbox"
                                checked={policyForm.auto_manager_notification}
                                onChange={(e) => setPolicyForm({ ...policyForm, auto_manager_notification: e.target.checked })}
                              />
                              <span className="hrms-switch-slider" />
                            </label>
                          </div>
                          <div className="hrms-field-group">
                            <label className="hrms-field-label">Holiday overtime</label>
                            <label className="hrms-switch">
                              <input
                                type="checkbox"
                                checked={policyForm.holiday_overtime}
                                onChange={(e) => setPolicyForm({ ...policyForm, holiday_overtime: e.target.checked })}
                              />
                              <span className="hrms-switch-slider" />
                            </label>
                          </div>
                          <div className="hrms-field-group">
                            <label className="hrms-field-label">Weekend overtime</label>
                            <label className="hrms-switch">
                              <input
                                type="checkbox"
                                checked={policyForm.weekend_overtime}
                                onChange={(e) => setPolicyForm({ ...policyForm, weekend_overtime: e.target.checked })}
                              />
                              <span className="hrms-switch-slider" />
                            </label>
                          </div>
                          <div className="hrms-field-group">
                            <label className="hrms-field-label">Flexible shift</label>
                            <label className="hrms-switch">
                              <input
                                type="checkbox"
                                checked={policyForm.flexible_shift}
                                onChange={(e) => setPolicyForm({ ...policyForm, flexible_shift: e.target.checked })}
                              />
                              <span className="hrms-switch-slider" />
                            </label>
                          </div>
                          <div className="hrms-field-group">
                            <label className="hrms-field-label">Grace extension for specific employees</label>
                            <label className="hrms-switch">
                              <input
                                type="checkbox"
                                checked={policyForm.grace_extension}
                                onChange={(e) => setPolicyForm({ ...policyForm, grace_extension: e.target.checked })}
                              />
                              <span className="hrms-switch-slider" />
                            </label>
                          </div>
                        </div>
                      )}
                    </div>
                  </div>

                  {/* Right Column: Live Policy Preview (Part 3) */}
                  <div className="hrms-policy-preview-col">
                    <div className="hrms-preview-card">
                      <div className="hrms-preview-header">
                        <h4 className="hrms-preview-title">
                          <IconSettings />
                          <span>Live Policy Preview</span>
                        </h4>
                        <span className="hrms-preview-pill">● Active</span>
                      </div>

                      <div className="hrms-preview-list">
                        <div className="hrms-preview-item">
                          <span className="hrms-preview-key">Shift</span>
                          <span className="hrms-preview-val">
                            {formatTime12h(policyForm.shift_start_time)}–{formatTime12h(policyForm.shift_end_time)}
                          </span>
                        </div>

                        <div className="hrms-preview-item">
                          <span className="hrms-preview-key">Grace</span>
                          <span className="hrms-preview-val">
                            Until {formatTime12h(computedTimings.graceEnd)}
                          </span>
                        </div>

                        <div className="hrms-preview-item">
                          <span className="hrms-preview-key">Late Starts</span>
                          <span className="hrms-preview-val">
                            {formatTime12h(computedTimings.lateStart)}
                          </span>
                        </div>

                        <div className="hrms-preview-item">
                          <span className="hrms-preview-key">Third Late</span>
                          <span className="hrms-preview-val">
                            {policyForm.third_late_action}
                          </span>
                        </div>

                        <div className="hrms-preview-item">
                          <span className="hrms-preview-key">Direct Half Day</span>
                          <span className="hrms-preview-val">
                            {formatTime12h(policyForm.direct_half_day_time)}
                          </span>
                        </div>

                        <div className="hrms-preview-item">
                          <span className="hrms-preview-key">Weekly Off</span>
                          <span className="hrms-preview-val">
                            {policyForm.weekly_off}
                          </span>
                        </div>

                        <div className="hrms-preview-item">
                          <span className="hrms-preview-key">Radius</span>
                          <span className="hrms-preview-val">
                            {policyForm.geofence_radius_meters}m
                          </span>
                        </div>

                        <div className="hrms-preview-item">
                          <span className="hrms-preview-key">Payroll Cycle</span>
                          <span className="hrms-preview-val">
                            {policyForm.payroll_cycle}
                          </span>
                        </div>

                        <div className="hrms-preview-item">
                          <span className="hrms-preview-key">Overtime</span>
                          <span className="hrms-preview-val">
                            {policyForm.enable_overtime
                              ? `After +${policyForm.overtime_after_minutes}m (×${policyForm.overtime_multiplier})`
                              : "Disabled"}
                          </span>
                        </div>
                      </div>

                      <div style={{ marginTop: 24 }}>
                        <button
                          type="submit"
                          className="hrms-sim-btn active"
                          disabled={policySaving}
                          data-testid="save-policy-btn"
                          style={{ width: "100%", padding: "11px 18px", fontSize: "14px", fontWeight: 700 }}
                        >
                          {policySaving ? "Saving to PostgreSQL..." : "Save Policy Configuration"}
                        </button>
                      </div>
                    </div>
                  </div>
                </div>
              </form>
            )}

            {settingsSubTab === "exemption" && (
              <AttendanceExemptionPanel
                employees={employees}
                canConfigure={canConfigureAttendance}
              />
            )}

            {settingsSubTab === "overtime" && (
              <OvertimeSettingsPanel
                policyForm={{
                  shift_start_time: policyForm.shift_start_time,
                  shift_end_time: policyForm.shift_end_time,
                  enable_overtime: policyForm.enable_overtime ?? false,
                  overtime_after_minutes: policyForm.overtime_after_minutes ?? 30,
                  overtime_multiplier: policyForm.overtime_multiplier ?? 1.5,
                  weekend_overtime: policyForm.weekend_overtime ?? false,
                  holiday_overtime: policyForm.holiday_overtime ?? false,
                }}
                setPolicyForm={(patch) => setPolicyForm((prev) => ({ ...prev, ...patch }))}
                onSave={() => handleSavePolicy()}
                saving={policySaving}
                canConfigure={canConfigureAttendance}
              />
            )}
          </div>
        )}
        <PunchLogDrawer
          isOpen={Boolean(punchLogDrawerDate)}
          onClose={() => {
            setPunchLogDrawerDate(null);
            setPunchLogDrawerEmpId(null);
          }}
          employeeId={punchLogDrawerEmpId || selectedEmployeeId || null}
          targetDate={punchLogDrawerDate || ""}
        />
      </main>
    </AppShell>
  );
}
