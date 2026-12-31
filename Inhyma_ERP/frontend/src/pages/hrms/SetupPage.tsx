import { useEffect, useMemo, useRef, useState } from "react";
import { AppShell } from "@/components/AppShell";
import { Breadcrumb } from "@/components/Breadcrumb";
import {
  IconCalendar,
  IconCreditCard,
  IconPin,
  IconMap,
  IconClock,
  IconFileText,
} from "@/components/icons";
import { apiGet, apiPost, apiPut, apiPatch, apiDelete, API_BASE } from "@/lib/api";
import { Auth } from "@/lib/auth";
import { useAuth } from "@/lib/hooks";
import { useToast } from "@/lib/toast";
import * as googleMapsLib from "@/lib/googleMaps";
import {
  loadGoogleMapsSdk,
  searchGooglePlaces,
  fetchGooglePlaceDetails,
  reverseGeocodeGoogle,
  UnifiedPlacePrediction,
} from "@/lib/googleMaps";
import "./hrms.css";
import { BiometricSetupTab } from "@/components/BiometricSetupTab";
import { AttendanceReportSummaryPanel } from "@/components/AttendanceReportSummaryPanel";

// ---------------------------------------------------------------------------
// Type Definitions
// ---------------------------------------------------------------------------

export interface DetailedTrackingEmployee {
  employee_id: string;
  employee_name: string;
  employee_code?: string | null;
  department?: string | null;
  is_detailed_tracking_enabled: boolean;
  detailed_interval_minutes: number;
  detailed_stop_threshold_minutes: number;
  updated_at?: string | null;
}

export interface ReturnTimerEmployee {
  employee_id: string;
  employee_name: string;
  employee_code?: string | null;
  department?: string | null;
  use_org_default: boolean;
  return_timer_seconds: number | null;
  is_unlimited: boolean;
  effective_seconds: number | null;
  updated_at?: string | null;
}

export interface HrmsTrackingSettingsData {
  id?: string;
  employee_id?: string | null;
  detailed_stop_threshold_minutes: number;
  stop_detection_radius_meters: number;
  max_gps_accuracy_meters: number;
  return_timer_seconds: number | null;
  is_unlimited_return: boolean;
  applies_stop_detection: boolean;
  notes?: string | null;
  created_at?: string;
  updated_at?: string;
}

export interface EmployeeSettingsResponse {
  org_default: HrmsTrackingSettingsData;
  employee_override: HrmsTrackingSettingsData | null;
  effective: HrmsTrackingSettingsData;
}

export interface EmployeeLocationItem {
  location_id: string;
  location_name: string;
  location_type?: string | null;
  address?: string | null;
  is_primary: boolean;
  is_active: boolean;
  radius_meters: number;
}

export interface EmployeeLocationOverview {
  employee_id: string;
  employee_name: string;
  employee_code?: string | null;
  department?: string | null;
  email?: string | null;
  primary_location?: EmployeeLocationItem | null;
  additional_locations: EmployeeLocationItem[];
  total_permitted_locations: number;
  updated_at?: string | null;
}

export interface EmployeeLocationHistoryItem {
  id: string;
  user_id: string;
  location_id: string;
  location_name: string;
  action: string;
  is_primary: boolean;
  performed_by?: string | null;
  performed_by_name?: string | null;
  notes?: string | null;
  created_at: string;
}


interface HrmsLocation {
  id: string;
  name: string;
  location_type: string;
  address: string;
  latitude: number;
  longitude: number;
  radius_meters: number;
  is_active: boolean;
  allowed_hrms_modules?: string[] | null;
  employees_assigned: number;
  created_at: string;
  updated_at: string;
  version: number;
}

interface HrmsLeaveType {
  id: string;
  name: string;
  code?: string;
  description?: string;
  leave_type: string;
  is_paid: boolean;
  annual_balance: number;
  carry_forward_allowed?: boolean;
  carry_forward_days: number;
  max_consecutive_days: number;
  monthly_accrual: boolean;
  accrual_amount?: number;
  min_notice_days?: number;
  allow_half_day?: boolean;
  allow_backdated?: boolean;
  require_attachment?: boolean;
  attendance_based_accrual?: boolean;
  attendance_based_condition?: string;
  attendance_based_reward?: number;
  attendance_based_departments?: string;
  is_active: boolean;
  created_at: string;
  updated_at: string;
  version: number;
}

interface HrmsExpenseCategory {
  id: string;
  name: string;
  code?: string;
  description?: string;
  is_active: boolean;
  created_at: string;
  updated_at: string;
  version: number;
}

interface HrmsExpenseSettings {
  id?: string;
  approval_team_lead: boolean;
  approval_manager: boolean;
  approval_accounts: boolean;
  max_claim_amount: number;
  receipt_required: boolean;
  auto_approval_limit: number;
  submission_window_days: number;
}

const RADIUS_OPTIONS = [50, 100, 150, 200, 250, 500, 1000];

// Default Inhyma Thane coordinates (Lodha Supremus, Wagle Estate)
const DEFAULT_THANE_LAT = 19.199824;
const DEFAULT_THANE_LNG = 72.956795;

function SetupLeaveTypesSkeletonRows({ rowCount = 4 }: { rowCount?: number }) {
  return (
    <>
      {Array.from({ length: rowCount }).map((_, index) => (
        <tr key={`setup-leave-skel-${index}`} className="skeleton-row" aria-hidden="true">
          <td><span className="skeleton-line" style={{ width: index % 2 === 0 ? "70%" : "50%", height: 14 }} /></td>
          <td><span className="skeleton-badge" style={{ width: 50, height: 20 }} /></td>
          <td><span className="skeleton-line" style={{ width: 70, height: 14 }} /></td>
          <td><span className="skeleton-badge" style={{ width: 48, height: 20 }} /></td>
          <td><span className="skeleton-line" style={{ width: 35, height: 14 }} /></td>
          <td><span className="skeleton-line" style={{ width: 35, height: 14 }} /></td>
          <td><span className="skeleton-badge" style={{ width: 45, height: 20 }} /></td>
          <td><span className="skeleton-badge" style={{ width: 55, height: 20 }} /></td>
          <td style={{ textAlign: "right" }}>
            <span className="skeleton-box" style={{ width: 45, height: 26, borderRadius: 4, display: "inline-block" }} />
          </td>
        </tr>
      ))}
    </>
  );
}

function SetupExpensesSkeletonRows({ rowCount = 4 }: { rowCount?: number }) {
  return (
    <>
      {Array.from({ length: rowCount }).map((_, index) => (
        <tr key={`setup-exp-skel-${index}`} className="skeleton-row" aria-hidden="true">
          <td><span className="skeleton-line" style={{ width: index % 2 === 0 ? "70%" : "55%", height: 14 }} /></td>
          <td><span className="skeleton-badge" style={{ width: 50, height: 20 }} /></td>
          <td><span className="skeleton-line" style={{ width: "80%", height: 14 }} /></td>
          <td><span className="skeleton-badge" style={{ width: 55, height: 20 }} /></td>
          <td style={{ textAlign: "right" }}>
            <span className="skeleton-box" style={{ width: 45, height: 26, borderRadius: 4, display: "inline-block" }} />
          </td>
        </tr>
      ))}
    </>
  );
}

function SetupLocationsSkeletonRows({ rowCount = 4 }: { rowCount?: number }) {
  return (
    <>
      {Array.from({ length: rowCount }).map((_, index) => (
        <tr key={`setup-loc-skel-${index}`} className="skeleton-row" aria-hidden="true">
          <td><span className="skeleton-line" style={{ width: index % 2 === 0 ? "70%" : "50%", height: 14 }} /></td>
          <td>
            <div style={{ display: "flex", flexDirection: "column", gap: 4 }}>
              <span className="skeleton-line" style={{ width: "80%", height: 14 }} />
              <span className="skeleton-line" style={{ width: "50%", height: 11 }} />
            </div>
          </td>
          <td className="hrms-th-center"><span className="skeleton-badge" style={{ width: 50, height: 20, margin: "auto" }} /></td>
          <td><span className="skeleton-line" style={{ width: 40, height: 14 }} /></td>
          <td><span className="skeleton-badge" style={{ width: 55, height: 20 }} /></td>
          <td style={{ textAlign: "right" }}>
            <span className="skeleton-box" style={{ width: 50, height: 26, borderRadius: 4, display: "inline-block" }} />
          </td>
        </tr>
      ))}
    </>
  );
}

function SetupEmployeeLocationsSkeletonRows({ rowCount = 5 }: { rowCount?: number }) {
  return (
    <>
      {Array.from({ length: rowCount }).map((_, index) => (
        <tr key={`emp-loc-skel-${index}`} className="skeleton-row" aria-hidden="true">
          <td><span className="skeleton-line" style={{ width: 140, height: 16 }} /></td>
          <td><span className="skeleton-badge" style={{ width: 80, height: 20 }} /></td>
          <td><span className="skeleton-badge" style={{ width: 120, height: 24 }} /></td>
          <td><span className="skeleton-line" style={{ width: 100, height: 16 }} /></td>
          <td><span className="skeleton-badge" style={{ width: 90, height: 20 }} /></td>
          <td><span className="skeleton-badge" style={{ width: 60, height: 20 }} /></td>
          <td><span className="skeleton-line" style={{ width: 90, height: 28 }} /></td>
        </tr>
      ))}
    </>
  );
}

function SetupDetailedEmployeesSkeletonRows({ rowCount = 5 }: { rowCount?: number }) {
  return (
    <>
      {Array.from({ length: rowCount }).map((_, index) => (
        <tr key={`setup-det-skel-${index}`} className="skeleton-row" aria-hidden="true">
          <td>
            <div style={{ display: "flex", flexDirection: "column", gap: 4 }}>
              <span className="skeleton-line" style={{ width: index % 2 === 0 ? "75%" : "55%", height: 14 }} />
              <span className="skeleton-line" style={{ width: "45%", height: 11 }} />
            </div>
          </td>
          <td><span className="skeleton-line" style={{ width: 80, height: 14 }} /></td>
          <td><span className="skeleton-badge" style={{ width: 60, height: 22 }} /></td>
          <td><span className="skeleton-box" style={{ width: 85, height: 28, borderRadius: 4 }} /></td>
          <td><span className="skeleton-badge" style={{ width: 65, height: 20 }} /></td>
        </tr>
      ))}
    </>
  );
}

function SetupReturnTimerSkeletonRows({ rowCount = 5 }: { rowCount?: number }) {
  return (
    <>
      {Array.from({ length: rowCount }).map((_, index) => (
        <tr key={`setup-ret-skel-${index}`} className="skeleton-row" aria-hidden="true">
          <td>
            <div style={{ display: "flex", flexDirection: "column", gap: 4 }}>
              <span className="skeleton-line" style={{ width: index % 2 === 0 ? "75%" : "55%", height: 14 }} />
              <span className="skeleton-line" style={{ width: "45%", height: 11 }} />
            </div>
          </td>
          <td><span className="skeleton-line" style={{ width: 80, height: 14 }} /></td>
          <td><span className="skeleton-badge" style={{ width: 70, height: 20 }} /></td>
          <td><span className="skeleton-box" style={{ width: 85, height: 28, borderRadius: 4 }} /></td>
          <td><span className="skeleton-line" style={{ width: 70, height: 14 }} /></td>
          <td><span className="skeleton-box" style={{ width: 65, height: 26, borderRadius: 4 }} /></td>
        </tr>
      ))}
    </>
  );
}

export function SetupPage() {
  const [activeTab, setActiveTab] = useState<
    "leaveTypes" | "expenseSettings" | "geoFencing" | "biometric" | "detailedTracking" | "returnTimer" | "attendanceDownload" | "employeeLocations"
  >("leaveTypes");

  // Notifications -> Floating Toasts
  const toast = useToast();

  const showSuccess = (msg: string) => {
    toast(msg, "success");
  };

  const showError = (msg: string) => {
    toast(msg, "error");
  };

  const showWarning = (msg: string) => {
    toast(msg, "warning");
  };

  // Auth context for separate HRMS Setup viewing, modification, location assignment & domain configuration permissions
  const { profile, isSuperAdmin, hasPermission } = useAuth();
  const explicitPerms = Array.isArray(profile?.permissions) ? profile.permissions.map((p: any) => String(p)) : [];
  const isAdmin = Boolean(
    isSuperAdmin ||
    profile?.role === "ADMIN" ||
    profile?.username === "admin" ||
    hasPermission("hrms:admin")
  );
  const canModifySetup = Boolean(
    isAdmin ||
    (!explicitPerms.includes("deny:hrms.setup.manage") &&
      !explicitPerms.includes("deny:hrms.setup") &&
      (hasPermission("hrms.setup.manage") || hasPermission("hrms.setup") || hasPermission("hrms.manage")))
  );
  const canViewSetup = Boolean(
    canModifySetup ||
    (!explicitPerms.includes("deny:hrms.setup.view") &&
      !explicitPerms.includes("deny:hrms.setup") &&
      hasPermission("hrms.setup.view"))
  );
  const canManageLocationAssignments = Boolean(
    isSuperAdmin ||
    profile?.role === "ADMIN" ||
    profile?.username === "admin" ||
    hasPermission("hrms.location_assignments.manage")
  );
  const canConfigureLeave = Boolean(canModifySetup || hasPermission("hrms.leave.configure"));
  const canConfigureExpenses = Boolean(canModifySetup || hasPermission("hrms.expenses.configure"));
  const canConfigureAttendance = Boolean(canModifySetup || hasPermission("hrms.attendance.configure"));

  const canSeeLeaveTypesTab = canViewSetup || canConfigureLeave;
  const canSeeExpenseSettingsTab = canViewSetup || canConfigureExpenses;
  const canSeeGeoFencingTab = canViewSetup || canConfigureAttendance;
  const canSeeBiometricTab = canViewSetup || canConfigureAttendance;
  const canSeeEmployeeLocationsTab = canViewSetup || canManageLocationAssignments;
  const canSeeDetailedTrackingTab = canViewSetup || canConfigureAttendance;
  const canSeeReturnTimerTab = canViewSetup || canConfigureAttendance;
  const canSeeAttendanceDownloadTab = canViewSetup || canConfigureAttendance || hasPermission("hrms.employees.manage");

  const isExportPrivileged = Boolean(
    isAdmin ||
    canModifySetup ||
    hasPermission("hrms.employees.manage") ||
    String((profile as any)?.role || "").toLowerCase() === "hr" ||
    String((profile as any)?.role || "").toLowerCase() === "department_manager" ||
    profile?.roles?.some((r: any) =>
      ["admin", "hr", "department_manager"].includes(String(r.name || r).toLowerCase())
    ) ||
    hasPermission("hrms:admin") ||
    hasPermission("hrms.manage")
  );

  // Auto-select the first permitted tab when user holds only specific setup capabilities (e.g. Location Assignments only)
  useEffect(() => {
    const permittedTabs: Array<typeof activeTab> = [];
    if (canSeeLeaveTypesTab) permittedTabs.push("leaveTypes");
    if (canSeeExpenseSettingsTab) permittedTabs.push("expenseSettings");
    if (canSeeGeoFencingTab) permittedTabs.push("geoFencing");
    if (canSeeBiometricTab) permittedTabs.push("biometric");
    if (canSeeEmployeeLocationsTab) permittedTabs.push("employeeLocations");
    if (canSeeDetailedTrackingTab) permittedTabs.push("detailedTracking");
    if (canSeeReturnTimerTab) permittedTabs.push("returnTimer");
    if (canSeeAttendanceDownloadTab) permittedTabs.push("attendanceDownload");
    if (permittedTabs.length > 0 && !permittedTabs.includes(activeTab)) {
      setActiveTab(permittedTabs[0]);
    }
  }, [
    activeTab,
    canSeeLeaveTypesTab,
    canSeeExpenseSettingsTab,
    canSeeGeoFencingTab,
    canSeeBiometricTab,
    canSeeEmployeeLocationsTab,
    canSeeDetailedTrackingTab,
    canSeeReturnTimerTab,
    canSeeAttendanceDownloadTab,
  ]);

  // -------------------------------------------------------------------------
  // COMMON: EMPLOYEES DIRECTORY
  // -------------------------------------------------------------------------
  const [employeesList, setEmployeesList] = useState<any[]>([]);

  const fetchEmployeesList = async () => {
    try {
      const res = await apiGet<any[]>("/hrms/employees");
      if (res?.data) {
        setEmployeesList(res.data);
      }
    } catch (err: any) {
      console.error("Failed to load employees for Setup selector", err);
    }
  };

  // -------------------------------------------------------------------------
  // SUB-TAB: EMPLOYEE LOCATION ASSIGNMENTS STATE & HANDLERS
  // -------------------------------------------------------------------------
  const [employeeLocations, setEmployeeLocations] = useState<EmployeeLocationOverview[]>([]);
  const [loadingEmployeeLocations, setLoadingEmployeeLocations] = useState(false);
  const [empLocSearch, setEmpLocSearch] = useState("");
  const [empLocDeptFilter, setEmpLocDeptFilter] = useState("");
  const [empLocOfficeFilter, setEmpLocOfficeFilter] = useState("");
  const [biometricDevicesList, setBiometricDevicesList] = useState<Array<{ id: string; name: string; serial_number: string; vendor: string; direction: string; location_name?: string | null; is_active: boolean }>>([]);
  const [biometricEnrollmentsList, setBiometricEnrollmentsList] = useState<Array<{ id: string; user_id: string; device_id: string | null; device_name?: string | null; device_user_id: string; rfid_card_no?: string | null; is_active: boolean }>>([]);

  // Modal: Assign / Edit (Office Locations + Biometric Machines)
  const [assignModalOpen, setAssignModalOpen] = useState(false);
  const [selectedEmpLocation, setSelectedEmpLocation] = useState<EmployeeLocationOverview | null>(null);
  const [assignPrimaryId, setAssignPrimaryId] = useState("");
  const [assignAdditionalIds, setAssignAdditionalIds] = useState<string[]>([]);
  const [assignDeviceIds, setAssignDeviceIds] = useState<string[]>([]);
  const [assignDevicePin, setAssignDevicePin] = useState("");
  const [assignRfidCard, setAssignRfidCard] = useState("");
  const [locationToAddId, setLocationToAddId] = useState("");
  const [assignNotes, setAssignNotes] = useState("");
  const [isSavingAssignments, setIsSavingAssignments] = useState(false);
  const [assignModalError, setAssignModalError] = useState<string | null>(null);

  // Modal: History
  const [historyModalOpen, setHistoryModalOpen] = useState(false);
  const [historyEmp, setHistoryEmp] = useState<EmployeeLocationOverview | null>(null);
  const [historyItems, setHistoryItems] = useState<EmployeeLocationHistoryItem[]>([]);
  const [loadingHistory, setLoadingHistory] = useState(false);

  const fetchEmployeeLocations = async (search = empLocSearch, dept = empLocDeptFilter, locId = empLocOfficeFilter) => {
    setLoadingEmployeeLocations(true);
    try {
      const params = new URLSearchParams();
      if (search.trim()) params.append("search", search.trim());
      if (dept.trim()) params.append("department", dept.trim());
      if (locId.trim() && locId !== "unassigned") params.append("location_id", locId.trim());
      const res = await apiGet<EmployeeLocationOverview[]>(
        `/hrms/setup/employee-locations${params.toString() ? `?${params.toString()}` : ""}`
      );
      if (res?.data) {
        let data = res.data;
        if (locId === "unassigned") {
          data = data.filter((item) => !item.primary_location);
        }
        setEmployeeLocations(data);
      }
    } catch (err: any) {
      console.error("Failed to load employee locations", err);
      showError(err.message || "Failed to load employee location assignments.");
    } finally {
      setLoadingEmployeeLocations(false);
    }
  };

  const fetchBiometricAssignmentData = async () => {
    try {
      const [devRes, enrRes] = await Promise.all([
        apiGet<any[]>("/hrms/setup/biometric-devices"),
        apiGet<any[]>("/hrms/setup/biometric-enrollments"),
      ]);
      setBiometricDevicesList(Array.isArray(devRes?.data) ? devRes.data : []);
      setBiometricEnrollmentsList(Array.isArray(enrRes?.data) ? enrRes.data : []);
    } catch {
      // Non-fatal: location assignments still render cleanly
    }
  };

  const handleOpenAssignModal = (emp: EmployeeLocationOverview) => {
    if (locations.length === 0) {
      fetchLocations();
    }
    fetchBiometricAssignmentData();
    setSelectedEmpLocation(emp);
    setAssignPrimaryId(emp.primary_location?.location_id || "");
    setAssignAdditionalIds(emp.additional_locations?.map((l) => l.location_id) || []);
    const empEnrollments = biometricEnrollmentsList.filter(
      (e) => e.user_id === emp.employee_id && e.is_active && e.device_id
    );
    setAssignDeviceIds(Array.from(new Set(empEnrollments.map((e) => e.device_id as string))));
    setAssignDevicePin(empEnrollments[0]?.device_user_id || emp.employee_code || "");
    setAssignRfidCard(empEnrollments[0]?.rfid_card_no || "");
    setLocationToAddId("");
    setAssignNotes("");
    setAssignModalError(null);
    setAssignModalOpen(true);
  };

  const handleSaveAssignments = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!selectedEmpLocation) return;
    if (!assignPrimaryId) {
      setAssignModalError("Please select a primary office location. Every assigned employee must have a primary location.");
      return;
    }
    setIsSavingAssignments(true);
    setAssignModalError(null);
    try {
      const payload = {
        primary_location_id: assignPrimaryId,
        additional_location_ids: assignAdditionalIds.filter((id) => id !== assignPrimaryId),
        notes: assignNotes.trim() || undefined,
      };
      const res = await apiPut<EmployeeLocationOverview>(
        `/hrms/setup/employee-locations/${selectedEmpLocation.employee_id}`,
        payload
      );
      // Sync assigned biometric machines alongside office locations when machines exist
      if (biometricDevicesList.length > 0 || assignDeviceIds.length > 0) {
        await apiPut(`/hrms/setup/employee-biometric-machines/${selectedEmpLocation.employee_id}`, {
          device_ids: assignDeviceIds,
          device_user_id: assignDevicePin.trim() || undefined,
          rfid_card_no: assignRfidCard.trim() || null,
          notes: assignNotes.trim() || undefined,
        });
      }
      if (res?.data) {
        showSuccess(`Locations & biometric machines updated for ${selectedEmpLocation.employee_name}.`);
        setAssignModalOpen(false);
        fetchEmployeeLocations();
        fetchBiometricAssignmentData();
      }
    } catch (err: any) {
      setAssignModalError(err.message || "Failed to update employee location & machine assignment.");
    } finally {
      setIsSavingAssignments(false);
    }
  };

  const handleOpenHistoryModal = async (emp: EmployeeLocationOverview) => {
    setHistoryEmp(emp);
    setHistoryModalOpen(true);
    setLoadingHistory(true);
    try {
      const res = await apiGet<EmployeeLocationHistoryItem[]>(
        `/hrms/setup/employee-locations/${emp.employee_id}/history`
      );
      setHistoryItems(res.data || []);
    } catch (err: any) {
      console.error("Failed to load history", err);
      showError(err.message || "Failed to load location assignment history.");
      setHistoryItems([]);
    } finally {
      setLoadingHistory(false);
    }
  };

  // -------------------------------------------------------------------------
  // SUB-TAB 1: DETAILED TRACKING STATE & HANDLERS
  // -------------------------------------------------------------------------
  const [detailedEmployees, setDetailedEmployees] = useState<DetailedTrackingEmployee[]>([]);
  const [loadingDetailedEmployees, setLoadingDetailedEmployees] = useState(false);
  const [detailedSearchQuery, setDetailedSearchQuery] = useState("");
  const [savingDetailedEmpId, setSavingDetailedEmpId] = useState<string | null>(null);
  const [detailedFeedback, setDetailedFeedback] = useState<{ [id: string]: string }>({});

  const fetchDetailedTrackingEmployees = async (query = detailedSearchQuery) => {
    setLoadingDetailedEmployees(true);
    try {
      const params = new URLSearchParams();
      if (query.trim()) params.append("search", query.trim());
      const res = await apiGet<DetailedTrackingEmployee[]>(
        `/hrms/setup/detailed-tracking/employees${params.toString() ? `?${params.toString()}` : ""}`
      );
      if (res?.data) {
        setDetailedEmployees(res.data);
      }
    } catch (err: any) {
      showError(err.message || "Failed to load detailed tracking employees.");
    } finally {
      setLoadingDetailedEmployees(false);
    }
  };

  const handleToggleDetailedTracking = async (emp: DetailedTrackingEmployee) => {
    const newEnabled = !emp.is_detailed_tracking_enabled;
    setSavingDetailedEmpId(emp.employee_id);
    setDetailedEmployees((prev) =>
      prev.map((e) =>
        e.employee_id === emp.employee_id
          ? { ...e, is_detailed_tracking_enabled: newEnabled }
          : e
      )
    );
    try {
      const res = await apiPut<DetailedTrackingEmployee>(
        `/hrms/setup/detailed-tracking/employee/${emp.employee_id}`,
        {
          is_detailed_tracking_enabled: newEnabled,
          detailed_interval_minutes: emp.detailed_interval_minutes || 5,
          detailed_stop_threshold_minutes: emp.detailed_stop_threshold_minutes || 5.0,
        }
      );
      if (res?.data) {
        setDetailedEmployees((prev) =>
          prev.map((e) => (e.employee_id === emp.employee_id ? res.data! : e))
        );
      }
      setDetailedFeedback((prev) => ({
        ...prev,
        [emp.employee_id]: newEnabled ? "Detailed Active" : "Standard (OFF)",
      }));
      showSuccess(
        `Detailed tracking ${newEnabled ? "enabled (ON)" : "disabled (OFF)"} for ${emp.employee_name}.`
      );
    } catch (err: any) {
      setDetailedEmployees((prev) =>
        prev.map((e) =>
          e.employee_id === emp.employee_id
            ? { ...e, is_detailed_tracking_enabled: emp.is_detailed_tracking_enabled }
            : e
        )
      );
      showError(err.message || "Failed to update detailed tracking status.");
    } finally {
      setSavingDetailedEmpId(null);
    }
  };

  const handleChangeDetailedInterval = async (
    emp: DetailedTrackingEmployee,
    newInterval: number
  ) => {
    setSavingDetailedEmpId(emp.employee_id);
    setDetailedEmployees((prev) =>
      prev.map((e) =>
        e.employee_id === emp.employee_id
          ? { ...e, detailed_interval_minutes: newInterval }
          : e
      )
    );
    try {
      const res = await apiPut<DetailedTrackingEmployee>(
        `/hrms/setup/detailed-tracking/employee/${emp.employee_id}`,
        {
          is_detailed_tracking_enabled: emp.is_detailed_tracking_enabled,
          detailed_interval_minutes: newInterval,
          detailed_stop_threshold_minutes: emp.detailed_stop_threshold_minutes || 5.0,
        }
      );
      if (res?.data) {
        setDetailedEmployees((prev) =>
          prev.map((e) => (e.employee_id === emp.employee_id ? res.data! : e))
        );
      }
      setDetailedFeedback((prev) => ({
        ...prev,
        [emp.employee_id]: `Interval ${newInterval}m saved`,
      }));
      showSuccess(`Interval updated to ${newInterval} minutes for ${emp.employee_name}.`);
    } catch (err: any) {
      showError(err.message || "Failed to update tracking interval.");
    } finally {
      setSavingDetailedEmpId(null);
    }
  };

  // -------------------------------------------------------------------------
  // SUB-TAB 2: RETURN TIMER STATE & HANDLERS
  // -------------------------------------------------------------------------
  const [orgReturnTimerSeconds, setOrgReturnTimerSeconds] = useState<number>(30);
  const [orgReturnTimerUnlimited, setOrgReturnTimerUnlimited] = useState<boolean>(false);
  const [savingOrgReturnTimer, setSavingOrgReturnTimer] = useState<boolean>(false);
  const [returnTimerEmployees, setReturnTimerEmployees] = useState<ReturnTimerEmployee[]>([]);
  const [loadingReturnTimerEmployees, setLoadingReturnTimerEmployees] = useState(false);
  const [returnTimerSearchQuery, setReturnTimerSearchQuery] = useState("");
  const [savingReturnTimerEmpId, setSavingReturnTimerEmpId] = useState<string | null>(null);
  const [returnTimerFeedback, setReturnTimerFeedback] = useState<{ [id: string]: string }>({});

  const [timerEdits, setTimerEdits] = useState<{
    [id: string]: { use_org_default: boolean; return_timer_seconds: number; is_unlimited: boolean };
  }>({});

  const fetchReturnTimerData = async (query = returnTimerSearchQuery) => {
    setLoadingReturnTimerEmployees(true);
    try {
      const orgRes = await apiGet<any>("/hrms/setup/tracking-settings");
      if (orgRes?.data?.org_default) {
        setOrgReturnTimerSeconds(orgRes.data.org_default.return_timer_seconds ?? 30);
        setOrgReturnTimerUnlimited(Boolean(orgRes.data.org_default.is_unlimited_return));
      }
      const params = new URLSearchParams();
      if (query.trim()) params.append("search", query.trim());
      const res = await apiGet<ReturnTimerEmployee[]>(
        `/hrms/setup/return-timer/employees${params.toString() ? `?${params.toString()}` : ""}`
      );
      if (res?.data) {
        setReturnTimerEmployees(res.data);
        const initialEdits: any = {};
        res.data.forEach((emp) => {
          initialEdits[emp.employee_id] = {
            use_org_default: emp.use_org_default,
            return_timer_seconds: emp.return_timer_seconds ?? 30,
            is_unlimited: emp.is_unlimited,
          };
        });
        setTimerEdits(initialEdits);
      }
    } catch (err: any) {
      showError(err.message || "Failed to load return timer data.");
    } finally {
      setLoadingReturnTimerEmployees(false);
    }
  };

  const handleSaveOrgReturnTimer = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!orgReturnTimerUnlimited && (orgReturnTimerSeconds === null || orgReturnTimerSeconds < 0)) {
      showError("Return timer duration cannot be negative. Enter 0 for immediate expiry or check 'No limit'.");
      return;
    }
    setSavingOrgReturnTimer(true);
    try {
      await apiPut("/hrms/setup/tracking-settings/org-default", {
        return_timer_seconds: orgReturnTimerUnlimited ? null : Number(orgReturnTimerSeconds),
        is_unlimited_return: Boolean(orgReturnTimerUnlimited),
      });
      showSuccess("Organization default return timer saved successfully.");
      fetchReturnTimerData();
    } catch (err: any) {
      showError(err.message || "Failed to save organization return timer default.");
    } finally {
      setSavingOrgReturnTimer(false);
    }
  };

  const handleSaveEmployeeReturnTimer = async (empId: string) => {
    const edit = timerEdits[empId];
    if (!edit) return;

    if (!edit.use_org_default && !edit.is_unlimited && (edit.return_timer_seconds === null || edit.return_timer_seconds < 0)) {
      showError("Duration cannot be negative. Enter 0 for immediate expiry or select 'No limit'.");
      return;
    }

    setSavingReturnTimerEmpId(empId);
    try {
      const res = await apiPut<ReturnTimerEmployee>(
        `/hrms/setup/return-timer/employee/${empId}`,
        {
          use_org_default: edit.use_org_default,
          return_timer_seconds: edit.is_unlimited ? null : Number(edit.return_timer_seconds),
          is_unlimited: edit.is_unlimited,
        }
      );
      if (res?.data) {
        setReturnTimerEmployees((prev) =>
          prev.map((e) => (e.employee_id === empId ? res.data! : e))
        );
        setTimerEdits((prev) => ({
          ...prev,
          [empId]: {
            use_org_default: res.data!.use_org_default,
            return_timer_seconds: res.data!.return_timer_seconds ?? 30,
            is_unlimited: res.data!.is_unlimited,
          },
        }));
      }
      setReturnTimerFeedback((prev) => ({
        ...prev,
        [empId]: edit.use_org_default ? "Default Inherited" : "Saved",
      }));
      showSuccess(`Return timer saved for employee.`);
    } catch (err: any) {
      showError(err.message || "Failed to update employee return timer.");
    } finally {
      setSavingReturnTimerEmpId(null);
    }
  };

  // -------------------------------------------------------------------------
  // TAB 5: ATTENDANCE EXPORT STATE & HANDLERS
  // -------------------------------------------------------------------------
  // Attendance Excel Export State & Handlers
  // Supports:
  // 1. Calendar Month (dynamically calculates days per month & year, leap-year aware)
  // 2. Custom Date Range (from-date to to-date)
  // 3. Single Day (start_date = end_date)
  // -------------------------------------------------------------------------
  const now = new Date();
  const currentYearNum = now.getFullYear();
  const currentMonthNum = now.getMonth() + 1; // 1 to 12
  const todayStr = now.toISOString().split("T")[0];

  const [exportMode, setExportMode] = useState<"calendar_month" | "custom_range" | "single_day">("calendar_month");
  const [exportYear, setExportYear] = useState<number>(currentYearNum);
  const [exportMonth, setExportMonth] = useState<number>(currentMonthNum);

  const [exportStartDate, setExportStartDate] = useState<string>(`${currentYearNum}-${String(currentMonthNum).padStart(2, "0")}-01`);
  const [exportEndDate, setExportEndDate] = useState<string>(todayStr);
  const [exportSingleDate, setExportSingleDate] = useState<string>(todayStr);

  const [exportEmployeeId, setExportEmployeeId] = useState<string>("ALL");
  const [includeBiometricDetails, setIncludeBiometricDetails] = useState<boolean>(true);
  const [isExporting, setIsExporting] = useState<boolean>(false);
  const [exportStatusText, setExportStatusText] = useState<string | null>(null);
  const [lastExportEmptyNotice, setLastExportEmptyNotice] = useState<string | null>(null);

  const MONTH_NAMES = [
    "January", "February", "March", "April", "May", "June",
    "July", "August", "September", "October", "November", "December"
  ];

  // Leap-year aware day calculation using JavaScript's native Date(year, month, 0)
  const daysInSelectedMonth = useMemo(() => {
    return new Date(exportYear, exportMonth, 0).getDate();
  }, [exportYear, exportMonth]);

  const calendarMonthStartDate = `${exportYear}-${String(exportMonth).padStart(2, "0")}-01`;
  const calendarMonthEndDate = `${exportYear}-${String(exportMonth).padStart(2, "0")}-${String(daysInSelectedMonth).padStart(2, "0")}`;
  const isLeapYear = (exportYear % 4 === 0 && exportYear % 100 !== 0) || (exportYear % 400 === 0);

  // Sync exportEmployeeId for non-privileged employees
  useEffect(() => {
    if (!isExportPrivileged && employeesList.length > 0) {
      const selfEmp = employeesList.find((e) => e.id === profile?.id) || employeesList[0];
      if (selfEmp && exportEmployeeId === "ALL") {
        setExportEmployeeId(selfEmp.id);
      }
    }
  }, [employeesList, isExportPrivileged, profile?.id, exportEmployeeId]);

  const handleSelectQuickMonth = (preset: "thisMonth" | "lastMonth") => {
    const today = new Date();
    if (preset === "thisMonth") {
      setExportYear(today.getFullYear());
      setExportMonth(today.getMonth() + 1);
    } else {
      const prev = new Date(today.getFullYear(), today.getMonth() - 1, 1);
      setExportYear(prev.getFullYear());
      setExportMonth(prev.getMonth() + 1);
    }
    setExportMode("calendar_month");
  };

  const handleExportExcel = async () => {
    setIsExporting(true);
    setExportStatusText("Querying PostgreSQL attendance records and generating Monthly Attendance Matrix...");
    setLastExportEmptyNotice(null);

    try {
      const token = Auth.getAccessToken();
      const params = new URLSearchParams();

      let periodLabel = "";
      if (exportMode === "calendar_month") {
        params.append("year", String(exportYear));
        params.append("month", String(exportMonth));
        periodLabel = `${MONTH_NAMES[exportMonth - 1]} ${exportYear} (${calendarMonthStartDate} to ${calendarMonthEndDate})`;
      } else if (exportMode === "single_day") {
        if (!exportSingleDate) {
          showError("Please select a date for the single day export.");
          setIsExporting(false);
          setExportStatusText(null);
          return;
        }
        params.append("start_date", exportSingleDate);
        params.append("end_date", exportSingleDate);
        periodLabel = `${exportSingleDate} (Single Day)`;
      } else {
        if (!exportStartDate || !exportEndDate) {
          showError("Please select both a start date and an end date.");
          setIsExporting(false);
          setExportStatusText(null);
          return;
        }
        if (exportStartDate > exportEndDate) {
          showError("Start date cannot be after end date.");
          setIsExporting(false);
          setExportStatusText(null);
          return;
        }
        params.append("start_date", exportStartDate);
        params.append("end_date", exportEndDate);
        periodLabel = `${exportStartDate} to ${exportEndDate}`;
      }

      if (exportEmployeeId && exportEmployeeId !== "ALL") {
        params.append("employee_id", exportEmployeeId);
      }
      if (includeBiometricDetails) {
        params.append("include_biometric_details", "true");
      }

      params.append("_t", Date.now().toString());

      const res = await fetch(`${API_BASE}/hrms/attendance/export?${params.toString()}`, {
        method: "GET",
        cache: "no-store",
        headers: {
          Authorization: token ? `Bearer ${token}` : "",
        },
      });

      if (!res.ok) {
        let errorMsg = `Export failed with status HTTP ${res.status}`;
        try {
          const errJson = await res.json();
          errorMsg = errJson.detail || errJson.message || errJson.errors?.[0]?.message || errorMsg;
        } catch {
          const errText = await res.text().catch(() => "");
          if (errText) errorMsg = errText;
        }
        throw new Error(errorMsg);
      }

      const contentType = res.headers.get("content-type") || "";
      if (contentType.includes("application/json")) {
        const json = await res.json().catch(() => ({}));
        const msg = json.detail || json.message || json.errors?.[0]?.message || "Received a JSON response instead of an Excel file.";
        throw new Error(msg);
      }

      const disposition = res.headers.get("Content-Disposition");
      const countHeader = res.headers.get("X-Total-Count");
      const recordCount = countHeader !== null ? parseInt(countHeader, 10) : 0;
      const empCountHeader = res.headers.get("X-Employee-Count");
      const employeeCount = empCountHeader !== null ? parseInt(empCountHeader, 10) : 0;

      let filename = `attendance_export_${exportMode}.xlsx`;
      if (disposition && disposition.includes("filename=")) {
        const match = disposition.match(/filename="?([^";]+)"?/);
        if (match && match[1]) {
          filename = match[1];
        }
      }

      const blob = await res.blob();
      const url = window.URL.createObjectURL(blob);
      const link = document.createElement("a");
      link.href = url;
      link.download = filename;
      document.body.appendChild(link);
      link.click();
      document.body.removeChild(link);
      setTimeout(() => window.URL.revokeObjectURL(url), 1000);

      if (recordCount === 0) {
        setLastExportEmptyNotice(
          `No actual attendance punch records found in PostgreSQL for ${periodLabel}. An attendance workbook with calendar workdays and 0 punch records was downloaded.`
        );
        showWarning(
          `No attendance punch records found in PostgreSQL for ${periodLabel}. The report workbook contains scheduled workdays with 0 punch records.`
        );
      } else {
        setLastExportEmptyNotice(null);
        showSuccess(
          `Successfully exported monthly attendance report for ${periodLabel} (${employeeCount} employee${employeeCount === 1 ? "" : "s"}, ${recordCount} record${recordCount === 1 ? "" : "s"}) to ${filename}.`
        );
      }
      setExportStatusText(null);
    } catch (err: any) {
      showError(err.message || "Failed to download attendance Excel report.");
      setExportStatusText(null);
    } finally {
      setIsExporting(false);
    }
  };


  // -------------------------------------------------------------------------
  // TAB 1: LEAVE TYPES STATE & HANDLERS
  // -------------------------------------------------------------------------
  const [leaveTypes, setLeaveTypes] = useState<HrmsLeaveType[]>([]);
  const [loadingLeaves, setLoadingLeaves] = useState(false);
  const [leaveModalOpen, setLeaveModalOpen] = useState(false);
  const [editingLeave, setEditingLeave] = useState<HrmsLeaveType | null>(null);

  const defaultLeaveForm = {
    name: "",
    code: "",
    description: "",
    leave_type: "REGULAR",
    is_paid: true,
    annual_balance: 12,
    monthly_accrual: false,
    accrual_amount: 1,
    max_consecutive_days: 5,
    min_notice_days: 0,
    allow_half_day: true,
    allow_backdated: false,
    require_attachment: false,
    carry_forward_allowed: false,
    carry_forward_days: 0,
    attendance_based_accrual: false,
    attendance_based_condition: "Full Month Present",
    attendance_based_reward: 1,
    attendance_based_departments: "All Departments",
    is_active: true,
  };

  const [leaveForm, setLeaveForm] = useState(defaultLeaveForm);

  const fetchLeaveTypes = async () => {
    setLoadingLeaves(true);
    try {
      const res = await apiGet<HrmsLeaveType[]>("/hrms/setup/leave-types");
      if (res.data) setLeaveTypes(res.data);
    } catch (err: any) {
      showError(err.message || "Failed to load leave types.");
    } finally {
      setLoadingLeaves(false);
    }
  };

  const openAddLeaveModal = () => {
    setEditingLeave(null);
    setLeaveForm(defaultLeaveForm);
    setLeaveModalOpen(true);
  };

  const openEditLeaveModal = (item: HrmsLeaveType) => {
    setEditingLeave(item);
    setLeaveForm({
      name: item.name,
      code: item.code || "",
      description: item.description || "",
      leave_type: item.leave_type || "REGULAR",
      is_paid: item.is_paid,
      annual_balance: item.annual_balance ?? 12,
      monthly_accrual: Boolean(item.monthly_accrual),
      accrual_amount: item.accrual_amount ?? 1,
      max_consecutive_days: item.max_consecutive_days ?? 5,
      min_notice_days: item.min_notice_days ?? 0,
      allow_half_day: item.allow_half_day ?? true,
      allow_backdated: item.allow_backdated ?? false,
      require_attachment: item.require_attachment ?? false,
      carry_forward_allowed: Boolean(item.carry_forward_allowed || (item.carry_forward_days && item.carry_forward_days > 0)),
      carry_forward_days: item.carry_forward_days ?? 0,
      attendance_based_accrual: Boolean(item.attendance_based_accrual),
      attendance_based_condition: item.attendance_based_condition || "Full Month Present",
      attendance_based_reward: item.attendance_based_reward ?? 1,
      attendance_based_departments: item.attendance_based_departments || "All Departments",
      is_active: item.is_active,
    });
    setLeaveModalOpen(true);
  };

  const handleSaveLeave = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!leaveForm.name.trim()) {
      showError("Please enter a leave name.");
      return;
    }

    try {
      if (editingLeave) {
        await apiPut(`/hrms/setup/leave-types/${editingLeave.id}`, leaveForm);
        showSuccess(`Leave type "${leaveForm.name}" updated successfully.`);
      } else {
        await apiPost("/hrms/setup/leave-types", leaveForm);
        showSuccess(`Leave type "${leaveForm.name}" added successfully.`);
      }
      setLeaveModalOpen(false);
      fetchLeaveTypes();
    } catch (err: any) {
      showError(err.message || "Failed to save leave type.");
    }
  };

  const toggleLeaveStatus = async (item: HrmsLeaveType) => {
    try {
      await apiPatch(`/hrms/setup/leave-types/${item.id}/status`, { is_active: !item.is_active });
      showSuccess(`Leave type "${item.name}" ${!item.is_active ? "enabled" : "disabled"}.`);
      fetchLeaveTypes();
    } catch (err: any) {
      showError(err.message || "Failed to update leave type status.");
    }
  };

  const handleDeleteLeave = async (item: HrmsLeaveType) => {
    if (!window.confirm(`Are you sure you want to remove "${item.name}"?`)) return;
    try {
      await apiDelete(`/hrms/setup/leave-types/${item.id}`);
      showSuccess(`Leave type "${item.name}" removed successfully.`);
      fetchLeaveTypes();
    } catch (err: any) {
      showError(err.message || "Failed to remove leave type.");
    }
  };

  // -------------------------------------------------------------------------
  // TAB 2: EXPENSE SETTINGS STATE & HANDLERS
  // -------------------------------------------------------------------------
  const [expenseCategories, setExpenseCategories] = useState<HrmsExpenseCategory[]>([]);
  const [loadingExpenses, setLoadingExpenses] = useState(false);
  const [categoryModalOpen, setCategoryModalOpen] = useState(false);
  const [editingCategory, setEditingCategory] = useState<HrmsExpenseCategory | null>(null);

  const [categoryForm, setCategoryForm] = useState({
    name: "",
    code: "",
    description: "",
    is_active: true,
  });

  const [expenseSettings, setExpenseSettings] = useState<HrmsExpenseSettings>({
    approval_team_lead: true,
    approval_manager: true,
    approval_accounts: true,
    max_claim_amount: 50000,
    receipt_required: true,
    auto_approval_limit: 500,
    submission_window_days: 30,
  });
  const [savingSettings, setSavingSettings] = useState(false);

  const fetchExpenseData = async () => {
    setLoadingExpenses(true);
    try {
      const [catsRes, setRes] = await Promise.all([
        apiGet<HrmsExpenseCategory[]>("/hrms/setup/expense-categories"),
        apiGet<HrmsExpenseSettings>("/hrms/setup/expense-settings"),
      ]);
      if (catsRes.data) setExpenseCategories(catsRes.data);
      if (setRes.data) setExpenseSettings(setRes.data);
    } catch (err: any) {
      showError(err.message || "Failed to load expense settings.");
    } finally {
      setLoadingExpenses(false);
    }
  };

  const openAddCategoryModal = () => {
    setEditingCategory(null);
    setCategoryForm({ name: "", code: "", description: "", is_active: true });
    setCategoryModalOpen(true);
  };

  const openEditCategoryModal = (cat: HrmsExpenseCategory) => {
    setEditingCategory(cat);
    setCategoryForm({
      name: cat.name,
      code: cat.code || "",
      description: cat.description || "",
      is_active: cat.is_active,
    });
    setCategoryModalOpen(true);
  };

  const handleSaveCategory = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!categoryForm.name.trim()) {
      showError("Please enter a category name.");
      return;
    }

    try {
      if (editingCategory) {
        await apiPut(`/hrms/setup/expense-categories/${editingCategory.id}`, categoryForm);
        showSuccess(`Category "${categoryForm.name}" updated successfully.`);
      } else {
        await apiPost("/hrms/setup/expense-categories", categoryForm);
        showSuccess(`Category "${categoryForm.name}" added successfully.`);
      }
      setCategoryModalOpen(false);
      fetchExpenseData();
    } catch (err: any) {
      showError(err.message || "Failed to save category.");
    }
  };

  const toggleCategoryStatus = async (cat: HrmsExpenseCategory) => {
    try {
      await apiPatch(`/hrms/setup/expense-categories/${cat.id}/status`, { is_active: !cat.is_active });
      showSuccess(`Category "${cat.name}" ${!cat.is_active ? "enabled" : "disabled"}.`);
      fetchExpenseData();
    } catch (err: any) {
      showError(err.message || "Failed to update category status.");
    }
  };

  const handleDeleteCategory = async (cat: HrmsExpenseCategory) => {
    if (!window.confirm(`Are you sure you want to remove "${cat.name}"?`)) return;
    try {
      await apiDelete(`/hrms/setup/expense-categories/${cat.id}`);
      showSuccess(`Category "${cat.name}" removed successfully.`);
      fetchExpenseData();
    } catch (err: any) {
      showError(err.message || "Failed to remove category.");
    }
  };

  const handleSaveExpenseSettings = async (e: React.FormEvent) => {
    e.preventDefault();
    setSavingSettings(true);
    try {
      const res = await apiPut<HrmsExpenseSettings>("/hrms/setup/expense-settings", expenseSettings);
      if (res.data) setExpenseSettings(res.data);
      showSuccess("Expense workflow and claim rules updated successfully.");
    } catch (err: any) {
      showError(err.message || "Failed to save expense settings.");
    } finally {
      setSavingSettings(false);
    }
  };

  // -------------------------------------------------------------------------
  // TAB 3: GEO FENCING (OFFICE LOCATIONS) STATE & HANDLERS
  // -------------------------------------------------------------------------
  const [locations, setLocations] = useState<HrmsLocation[]>([]);
  const [loadingLocations, setLoadingLocations] = useState(false);
  const [officeModalOpen, setOfficeModalOpen] = useState(false);
  const [editingOffice, setEditingOffice] = useState<HrmsLocation | null>(null);

  // Office Form State
  const [officeForm, setOfficeForm] = useState<{
    name: string;
    address: string;
    latitude: number;
    longitude: number;
    radius_meters: number;
    is_active: boolean;
    allowed_hrms_modules: string[] | null;
  }>({
    name: "",
    address: "",
    latitude: DEFAULT_THANE_LAT,
    longitude: DEFAULT_THANE_LNG,
    radius_meters: 150,
    is_active: true,
    allowed_hrms_modules: null,
  });

  // Places Search State
  const [searchQuery, setSearchQuery] = useState("");
  const [predictions, setPredictions] = useState<UnifiedPlacePrediction[]>([]);
  const [searchingPlaces, setSearchingPlaces] = useState(false);
  const [loadingMapSdk, setLoadingMapSdk] = useState(false);
  const [mapSdkError, setMapSdkError] = useState<string | null>(null);
  const [selectedOffice, setSelectedOffice] = useState<HrmsLocation | null>(null);

  // Map Refs & Objects
  const mapCanvasRef = useRef<HTMLDivElement | null>(null);
  const googleMapInstanceRef = useRef<google.maps.Map | null>(null);
  const markerInstanceRef = useRef<google.maps.Marker | null>(null);
  const circleInstanceRef = useRef<google.maps.Circle | null>(null);

  const fetchLocations = async () => {
    setLoadingLocations(true);
    try {
      const res = await apiGet<HrmsLocation[]>("/hrms/setup/locations");
      if (res.data) {
        setLocations(res.data);
        if (res.data.length > 0) {
          setSelectedOffice((prev) => {
            if (prev) {
              const found = res.data.find((l) => l.id === prev.id);
              return found || null;
            }
            return null;
          });
        } else {
          setSelectedOffice(null);
        }
      }
    } catch (err: any) {
      showError(err.message || "Failed to load office locations.");
    } finally {
      setLoadingLocations(false);
    }
  };

  // Open modal for Adding an office
  const openAddOfficeModal = () => {
    setEditingOffice(null);
    setSearchQuery("");
    setPredictions([]);
    setOfficeForm({
      name: "",
      address: "Office No 421, 4th Floor, Lodha Supremus, Road Number 22, Wagle Industrial Estate, Thane West, Maharashtra 400604",
      latitude: DEFAULT_THANE_LAT,
      longitude: DEFAULT_THANE_LNG,
      radius_meters: 150,
      is_active: true,
      allowed_hrms_modules: null,
    });
    setOfficeModalOpen(true);
  };

  // Open modal for Editing an office
  const openEditOfficeModal = (loc: HrmsLocation) => {
    setEditingOffice(loc);
    setSearchQuery("");
    setPredictions([]);
    setOfficeForm({
      name: loc.name,
      address: loc.address,
      latitude: loc.latitude,
      longitude: loc.longitude,
      radius_meters: loc.radius_meters,
      is_active: loc.is_active,
      allowed_hrms_modules: loc.allowed_hrms_modules ?? null,
    });
    setOfficeModalOpen(true);
  };

  // Initialize or update Google Map in Modal
  useEffect(() => {
    if (!officeModalOpen) return;

    let isMounted = true;
    setMapSdkError(null);

    const unsubscribeMapsError = Object.keys(googleMapsLib).includes("subscribeGoogleMapsError")
      ? googleMapsLib.subscribeGoogleMapsError((errDetail) => {
          if (isMounted) {
            setMapSdkError(errDetail.message || "Google Maps authentication or network error.");
            setLoadingMapSdk(false);
          }
        })
      : () => {};

    const initMap = async () => {
      setLoadingMapSdk(true);
      try {
        const maps = await loadGoogleMapsSdk();
        if (!isMounted || !mapCanvasRef.current) return;

        const centerPos = { lat: officeForm.latitude, lng: officeForm.longitude };

        // 1. Create or re-center Map (only once per modal open)
        let map = googleMapInstanceRef.current;
        if (!map) {
          map = new maps.Map(mapCanvasRef.current, {
            center: centerPos,
            zoom: 16,
            disableDefaultUI: false,
            zoomControl: true,
            mapTypeControl: false,
            streetViewControl: false,
            fullscreenControl: false,
            gestureHandling: "cooperative",
          });
          googleMapInstanceRef.current = map;
        } else {
          map.setCenter(centerPos);
          map.setZoom(16);
        }

        // 2. Create or move Draggable Marker
        let marker = markerInstanceRef.current;
        if (!marker) {
          marker = new maps.Marker({
            position: centerPos,
            map,
            draggable: true,
            title: "Drag marker to refine exact office center",
          });
          markerInstanceRef.current = marker;

          // Drag event: smoothly sync circle & coordinates in real time
          marker.addListener("drag", () => {
            const pos = marker?.getPosition();
            if (pos) {
              const curLat = typeof pos.lat === "function" ? pos.lat() : (pos.lat as unknown as number);
              const curLng = typeof pos.lng === "function" ? pos.lng() : (pos.lng as unknown as number);
              if (circleInstanceRef.current) {
                circleInstanceRef.current.setCenter({ lat: curLat, lng: curLng });
              }
              setOfficeForm((prev) => ({ ...prev, latitude: curLat, longitude: curLng }));
            }
          });

          // Drag end event: update coordinates & reverse geocode for address
          marker.addListener("dragend", async () => {
            const pos = marker?.getPosition();
            if (pos) {
              const newLat = typeof pos.lat === "function" ? pos.lat() : (pos.lat as unknown as number);
              const newLng = typeof pos.lng === "function" ? pos.lng() : (pos.lng as unknown as number);
              setOfficeForm((prev) => ({ ...prev, latitude: newLat, longitude: newLng }));
              if (circleInstanceRef.current) {
                circleInstanceRef.current.setCenter({ lat: newLat, lng: newLng });
              }
              try {
                const geoRes = await reverseGeocodeGoogle(newLat, newLng);
                if (geoRes?.formatted_address) {
                  setOfficeForm((prev) => ({ ...prev, address: geoRes.formatted_address }));
                }
              } catch {
                // Silently retain current address if reverse geocoding is unavailable
              }
            }
          });
        } else {
          marker.setPosition(centerPos);
        }

        // 3. Create or update Geofence Circle
        let circle = circleInstanceRef.current;
        if (!circle) {
          circle = new maps.Circle({
            map,
            center: centerPos,
            radius: officeForm.radius_meters,
            fillColor: "#0061f2",
            fillOpacity: 0.16,
            strokeColor: "#0061f2",
            strokeOpacity: 0.85,
            strokeWeight: 2,
          });
          circleInstanceRef.current = circle;
        } else {
          circle.setCenter(centerPos);
          circle.setRadius(officeForm.radius_meters);
        }
      } catch (mapErr: any) {
        console.warn("Google Maps SDK could not be initialized inside modal canvas:", mapErr);
        if (isMounted) {
          setMapSdkError(mapErr?.message || "Unable to load Google Maps interactive geofence canvas.");
        }
      } finally {
        if (isMounted) {
          setLoadingMapSdk(false);
        }
      }
    };

    // Initialize cleanly on animation frame for immediate, jank-free modal render
    const frameId = requestAnimationFrame(() => {
      initMap();
    });

    return () => {
      isMounted = false;
      unsubscribeMapsError();
      cancelAnimationFrame(frameId);
      // Clean up detached Google Maps overlays/refs on modal close or unmount
      if (markerInstanceRef.current) {
        if (typeof markerInstanceRef.current.setMap === "function") {
          markerInstanceRef.current.setMap(null);
        }
        markerInstanceRef.current = null;
      }
      if (circleInstanceRef.current) {
        if (typeof circleInstanceRef.current.setMap === "function") {
          circleInstanceRef.current.setMap(null);
        }
        circleInstanceRef.current = null;
      }
      googleMapInstanceRef.current = null;
    };
  }, [officeModalOpen]);

  // Update circle radius when radius buttons clicked — strictly alters circle, does NOT recreate map
  const handleRadiusChange = (meters: number) => {
    setOfficeForm((prev) => ({ ...prev, radius_meters: meters }));
    if (circleInstanceRef.current) {
      circleInstanceRef.current.setRadius(meters);
    }
  };

  // Google Places Autocomplete search (fast 180ms debounce)
  useEffect(() => {
    if (!searchQuery.trim()) {
      setPredictions([]);
      return;
    }

    const handler = setTimeout(async () => {
      setSearchingPlaces(true);
      try {
        const results = await searchGooglePlaces(searchQuery);
        setPredictions(results);
      } catch {
        setPredictions([]);
      } finally {
        setSearchingPlaces(false);
      }
    }, 180);

    return () => clearTimeout(handler);
  }, [searchQuery]);

  // Handle selection of a Place prediction — instantly updates map, marker, circle, address & coords
  const handleSelectPrediction = async (prediction: UnifiedPlacePrediction) => {
    setSearchQuery("");
    setPredictions([]);
    try {
      const details = await fetchGooglePlaceDetails(prediction.place_id, prediction.toPlace);
      const lat =
        typeof details.location?.lat === "function" ? details.location.lat() : details.location?.lat;
      const lng =
        typeof details.location?.lng === "function" ? details.location.lng() : details.location?.lng;

      const formattedAddress = details.formatted_address || prediction.description;

      if (lat !== undefined && lng !== undefined) {
        setOfficeForm((prev) => ({
          ...prev,
          address: formattedAddress,
          latitude: lat,
          longitude: lng,
        }));

        // Instantly re-center map, marker, and circle
        if (googleMapInstanceRef.current) {
          googleMapInstanceRef.current.setCenter({ lat, lng });
          googleMapInstanceRef.current.setZoom(17);
        }
        if (markerInstanceRef.current) {
          markerInstanceRef.current.setPosition({ lat, lng });
        }
        if (circleInstanceRef.current) {
          circleInstanceRef.current.setCenter({ lat, lng });
        }
      }
    } catch {
      showError("Could not resolve location coordinates for selected place.");
    }
  };

  // Save Office
  const handleSaveOffice = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!officeForm.name.trim()) {
      showError("Please enter an office name.");
      return;
    }
    if (!officeForm.address.trim()) {
      showError("Please enter or search for an office address.");
      return;
    }

    try {
      if (editingOffice) {
        await apiPut(`/hrms/setup/locations/${editingOffice.id}`, officeForm);
        showSuccess(`Office "${officeForm.name}" updated successfully.`);
      } else {
        await apiPost("/hrms/setup/locations", officeForm);
        showSuccess(`Office "${officeForm.name}" created successfully.`);
      }
      setOfficeModalOpen(false);
      googleMapInstanceRef.current = null;
      markerInstanceRef.current = null;
      circleInstanceRef.current = null;
      fetchLocations();
    } catch (err: any) {
      showError(err.message || "Failed to save office location.");
    }
  };

  const toggleLocationStatus = async (loc: HrmsLocation) => {
    try {
      await apiPatch(`/hrms/setup/locations/${loc.id}/status`, { is_active: !loc.is_active });
      showSuccess(`Office "${loc.name}" ${!loc.is_active ? "enabled" : "disabled"}.`);
      fetchLocations();
    } catch (err: any) {
      showError(err.message || "Failed to update office status.");
    }
  };

  const handleDeleteLocation = async (loc: HrmsLocation) => {
    if (!window.confirm(`Are you sure you want to remove "${loc.name}"? Inactive offices are excluded from attendance.`)) {
      return;
    }
    try {
      await apiDelete(`/hrms/setup/locations/${loc.id}`);
      showSuccess(`Office "${loc.name}" soft-deleted successfully.`);
      fetchLocations();
    } catch (err: any) {
      showError(err.message || "Failed to delete office location.");
    }
  };

  // Initial load based on tab (strictly gated by tab capability to avoid unauthorized fetches)
  useEffect(() => {
    if (activeTab === "leaveTypes" && canSeeLeaveTypesTab) fetchLeaveTypes();
    else if (activeTab === "expenseSettings" && canSeeExpenseSettingsTab) fetchExpenseData();
    else if (activeTab === "geoFencing" && canSeeGeoFencingTab) fetchLocations();
    else if (activeTab === "biometric" && canSeeBiometricTab) {
      fetchLocations();
      fetchEmployeesList();
    }
    else if (activeTab === "detailedTracking" && canSeeDetailedTrackingTab) {
      fetchDetailedTrackingEmployees();
    } else if (activeTab === "returnTimer" && canSeeReturnTimerTab) {
      fetchReturnTimerData();
    } else if (activeTab === "attendanceDownload" && canSeeAttendanceDownloadTab) {
      fetchEmployeesList();
    } else if (activeTab === "employeeLocations" && canSeeEmployeeLocationsTab) {
      fetchEmployeeLocations();
      fetchLocations();
      fetchBiometricAssignmentData();
    }
  }, [
    activeTab,
    canSeeLeaveTypesTab,
    canSeeExpenseSettingsTab,
    canSeeGeoFencingTab,
    canSeeBiometricTab,
    canSeeDetailedTrackingTab,
    canSeeReturnTimerTab,
    canSeeAttendanceDownloadTab,
    canSeeEmployeeLocationsTab,
  ]);

  return (
    <AppShell activeKey="hrms-setup">
      <main className="page">
        <Breadcrumb trail={["HRMS", "Setup"]} />

        <div className="page-header">
          <div>
            <h1>HRMS Setup</h1>
          </div>
        </div>



        {/* Read-only notice when user holds hrms.setup.view without modification rights */}
        {canViewSetup && !canModifySetup && (
          <div
            data-testid="setup-readonly-banner"
            style={{
              background: "#eff6ff",
              border: "1px solid #bfdbfe",
              color: "#1e40af",
              borderRadius: "8px",
              padding: "10px 14px",
              fontSize: "13px",
              marginBottom: "14px",
              fontWeight: 500,
            }}
          >
            Read-Only HRMS Setup Mode — You have Setup Viewing access without global modification permissions.
          </div>
        )}

        {/* Setup Internal Screen Tabs — gated individually by capability */}
        <div className="hrms-tabs-nav">
          {canSeeLeaveTypesTab && (
            <button
              type="button"
              className={`hrms-tab-btn ${activeTab === "leaveTypes" ? "active" : ""}`}
              onClick={() => setActiveTab("leaveTypes")}
            >
              <IconCalendar />
              <span>Leave Types</span>
            </button>
          )}
          {canSeeExpenseSettingsTab && (
            <button
              type="button"
              className={`hrms-tab-btn ${activeTab === "expenseSettings" ? "active" : ""}`}
              onClick={() => setActiveTab("expenseSettings")}
            >
              <IconCreditCard />
              <span>Expense Settings</span>
            </button>
          )}
          {canSeeGeoFencingTab && (
            <button
              type="button"
              className={`hrms-tab-btn ${activeTab === "geoFencing" ? "active" : ""}`}
              onClick={() => setActiveTab("geoFencing")}
            >
              <IconPin />
              <span>Geo Fencing</span>
            </button>
          )}
          {canSeeBiometricTab && (
            <button
              type="button"
              className={`hrms-tab-btn ${activeTab === "biometric" ? "active" : ""}`}
              onClick={() => setActiveTab("biometric")}
              data-testid="tab-biometric-setup"
            >
              <IconClock />
              <span>Biometric Machines</span>
            </button>
          )}
          {canSeeEmployeeLocationsTab && (
            <button
              type="button"
              className={`hrms-tab-btn ${activeTab === "employeeLocations" ? "active" : ""}`}
              onClick={() => setActiveTab("employeeLocations")}
            >
              <IconMap />
              <span>Employee Location Assignment</span>
            </button>
          )}
          {canSeeDetailedTrackingTab && (
            <button
              type="button"
              className={`hrms-tab-btn ${activeTab === "detailedTracking" ? "active" : ""}`}
              onClick={() => setActiveTab("detailedTracking")}
            >
              <IconMap />
              <span>Detailed Tracking</span>
            </button>
          )}
          {canSeeReturnTimerTab && (
            <button
              type="button"
              className={`hrms-tab-btn ${activeTab === "returnTimer" ? "active" : ""}`}
              onClick={() => setActiveTab("returnTimer")}
            >
              <IconClock />
              <span>Return Timer</span>
            </button>
          )}
          {canSeeAttendanceDownloadTab && (
            <button
              type="button"
              className={`hrms-tab-btn ${activeTab === "attendanceDownload" ? "active" : ""}`}
              onClick={() => setActiveTab("attendanceDownload")}
            >
              <IconFileText />
              <span>Attendance Download</span>
            </button>
          )}
        </div>

        {/* ================================================================= */}
        {/* NO ACCESS FALLBACK                                                */}
        {/* ================================================================= */}
        {!canSeeLeaveTypesTab &&
          !canSeeExpenseSettingsTab &&
          !canSeeGeoFencingTab &&
          !canSeeBiometricTab &&
          !canSeeEmployeeLocationsTab &&
          !canSeeDetailedTrackingTab &&
          !canSeeReturnTimerTab &&
          !canSeeAttendanceDownloadTab && (
            <div className="card" data-testid="setup-no-access-card" style={{ padding: "24px", textAlign: "center" }}>
              <h2 className="hrms-section-title">HRMS Setup Access Restricted</h2>
              <p className="hrms-section-desc" style={{ marginTop: "6px" }}>
                You do not have permission to view or manage HRMS Setup configurations.
              </p>
            </div>
          )}

        {/* ================================================================= */}
        {/* TAB 1: LEAVE TYPES                                                */}
        {/* ================================================================= */}
        {activeTab === "leaveTypes" && canSeeLeaveTypesTab && (
          <div className="hrms-tab-content">
            <div className="card">
              <div className="card-header">
                <div>
                  <h2 className="hrms-section-title">Leave Types & Entitlements</h2>
                  <div className="hrms-section-desc">Manage standard organizational leave categories and accrual rules</div>
                </div>
                {canConfigureLeave && (
                  <button type="button" className="btn btn-primary" onClick={openAddLeaveModal}>
                    + Add Leave Type
                  </button>
                )}
              </div>

              {loadingLeaves ? (
                <div className="hrms-table-container">
                  <table className="hrms-table">
                    <thead>
                      <tr>
                        <th>Leave Name</th>
                        <th>Code</th>
                        <th>Category</th>
                        <th>Pay Type</th>
                        <th>Annual Balance</th>
                        <th>Max Consecutive</th>
                        <th>Carry Forward</th>
                        <th>Status</th>
                        <th style={{ textAlign: "right" }}>Actions</th>
                      </tr>
                    </thead>
                    <tbody>
                      <SetupLeaveTypesSkeletonRows />
                    </tbody>
                  </table>
                </div>
              ) : leaveTypes.length === 0 ? (
                <div className="hrms-placeholder-box">
                  <div className="hrms-placeholder-icon">
                    <IconCalendar />
                  </div>
                  <h3 className="hrms-placeholder-title">No Leave Types Configured</h3>
                  <p className="hrms-placeholder-text">Click "+ Add Leave Type" to set up your corporate leave policies.</p>
                </div>
              ) : (
                <div className="hrms-table-container">
                  <table className="hrms-table">
                    <thead>
                      <tr>
                        <th>Leave Name</th>
                        <th>Code</th>
                        <th>Category</th>
                        <th>Pay Type</th>
                        <th>Annual Balance</th>
                        <th>Max Consecutive</th>
                        <th>Carry Forward</th>
                        <th>Status</th>
                        <th style={{ textAlign: "right" }}>Actions</th>
                      </tr>
                    </thead>
                    <tbody>
                      {leaveTypes.map((item) => (
                        <tr key={item.id}>
                          <td style={{ fontWeight: 600 }}>{item.name}</td>
                          <td>
                            <span className="hrms-badge hrms-badge-info" style={{ fontFamily: "monospace" }}>
                              {item.code || "—"}
                            </span>
                          </td>
                          <td>
                            <span className="hrms-badge hrms-badge-neutral">{item.leave_type}</span>
                          </td>
                          <td>
                            {item.is_paid ? (
                              <span className="hrms-badge hrms-badge-success">Paid</span>
                            ) : (
                              <span className="hrms-badge hrms-badge-neutral">Unpaid</span>
                            )}
                          </td>
                          <td>
                            <div>
                              <strong>{item.annual_balance} days</strong>
                              {item.monthly_accrual && (
                                <span style={{ fontSize: 11, color: "var(--color-muted)", display: "block" }}>
                                  ({item.accrual_amount ?? 1}d/mo)
                                </span>
                              )}
                              {item.attendance_based_accrual && (
                                <span style={{ fontSize: 10, background: "#e0f2fe", color: "#0369a1", padding: "1px 5px", borderRadius: 4, display: "inline-block", marginTop: 2 }}>
                                  +{item.attendance_based_reward ?? 1}d Attn Reward
                                </span>
                              )}
                            </div>
                          </td>
                          <td>
                            <strong>{item.max_consecutive_days}</strong> days
                          </td>
                          <td>{item.carry_forward_days > 0 ? `${item.carry_forward_days} days` : "No"}</td>
                          <td>
                            {item.is_active ? (
                              <span className="hrms-badge hrms-badge-success">Active</span>
                            ) : (
                              <span className="hrms-badge hrms-badge-danger">Inactive</span>
                            )}
                          </td>
                          <td style={{ textAlign: "right" }}>
                            <div style={{ display: "inline-flex", gap: "6px" }}>
                              <button
                                type="button"
                                className="hrms-btn-action"
                                onClick={() => openEditLeaveModal(item)}
                              >
                                Edit
                              </button>
                              <button
                                type="button"
                                className="hrms-btn-action"
                                onClick={() => toggleLeaveStatus(item)}
                              >
                                {item.is_active ? "Disable" : "Enable"}
                              </button>
                              <button
                                type="button"
                                className="hrms-btn-action btn-danger"
                                onClick={() => handleDeleteLeave(item)}
                              >
                                Delete
                              </button>
                            </div>
                          </td>
                        </tr>
                      ))}
                    </tbody>
                  </table>
                </div>
              )}
            </div>
          </div>
        )}

        {/* ================================================================= */}
        {/* TAB 2: EXPENSE SETTINGS                                           */}
        {/* ================================================================= */}
        {activeTab === "expenseSettings" && canSeeExpenseSettingsTab && (
          <div className="hrms-tab-content">
            {/* Section A: Expense Categories */}
            <div className="card">
              <div className="card-header">
                <div>
                  <h2 className="hrms-section-title">Expense Categories</h2>
                  <div className="hrms-section-desc">Manage reimbursable expense codes and classifications</div>
                </div>
                {canConfigureExpenses && (
                  <button type="button" className="btn btn-primary" onClick={openAddCategoryModal}>
                    + Add Category
                  </button>
                )}
              </div>

              {loadingExpenses ? (
                <div className="hrms-table-container">
                  <table className="hrms-table">
                    <thead>
                      <tr>
                        <th>Category Name</th>
                        <th>Code</th>
                        <th>Description</th>
                        <th>Status</th>
                        <th style={{ textAlign: "right" }}>Actions</th>
                      </tr>
                    </thead>
                    <tbody>
                      <SetupExpensesSkeletonRows />
                    </tbody>
                  </table>
                </div>
              ) : expenseCategories.length === 0 ? (
                <div className="hrms-placeholder-box">
                  <div className="hrms-placeholder-icon">
                    <IconCreditCard />
                  </div>
                  <h3 className="hrms-placeholder-title">No Expense Categories</h3>
                  <p className="hrms-placeholder-text">Click "+ Add Category" to define expense codes.</p>
                </div>
              ) : (
                <div className="hrms-table-container">
                  <table className="hrms-table">
                    <thead>
                      <tr>
                        <th>Category Name</th>
                        <th>Code</th>
                        <th>Description</th>
                        <th>Status</th>
                        <th style={{ textAlign: "right" }}>Actions</th>
                      </tr>
                    </thead>
                    <tbody>
                      {expenseCategories.map((cat) => (
                        <tr key={cat.id}>
                          <td style={{ fontWeight: 600 }}>{cat.name}</td>
                          <td>
                            <span className="hrms-badge hrms-badge-info">{cat.code || "—"}</span>
                          </td>
                          <td style={{ color: "var(--color-muted)", maxWidth: "340px" }}>
                            {cat.description || "—"}
                          </td>
                          <td>
                            {cat.is_active ? (
                              <span className="hrms-badge hrms-badge-success">Active</span>
                            ) : (
                              <span className="hrms-badge hrms-badge-danger">Inactive</span>
                            )}
                          </td>
                          <td style={{ textAlign: "right" }}>
                            <div style={{ display: "inline-flex", gap: "6px" }}>
                              <button
                                type="button"
                                className="hrms-btn-action"
                                onClick={() => openEditCategoryModal(cat)}
                              >
                                Edit
                              </button>
                              <button
                                type="button"
                                className="hrms-btn-action"
                                onClick={() => toggleCategoryStatus(cat)}
                              >
                                {cat.is_active ? "Disable" : "Enable"}
                              </button>
                              <button
                                type="button"
                                className="hrms-btn-action btn-danger"
                                onClick={() => handleDeleteCategory(cat)}
                              >
                                Delete
                              </button>
                            </div>
                          </td>
                        </tr>
                      ))}
                    </tbody>
                  </table>
                </div>
              )}
            </div>

            {/* Section B & C: Approval Workflow & Claim Rules */}
            <form onSubmit={handleSaveExpenseSettings}>
              <div className="hrms-grid-2">
                {/* Approval Workflow */}
                <div className="card">
                  <div className="card-header">
                    <div>
                      <h2 className="hrms-section-title">Approval Workflow</h2>
                      <div className="hrms-section-desc">Multi-tier hierarchy for claim verification and sign-off</div>
                    </div>
                  </div>

                  <div style={{ display: "flex", flexDirection: "column", gap: "14px", marginTop: "8px" }}>
                    <label
                      style={{
                        display: "flex",
                        alignItems: "center",
                        gap: "12px",
                        padding: "12px 14px",
                        background: expenseSettings.approval_team_lead ? "#eff6ff" : "var(--color-bg)",
                        border: "1px solid var(--color-border)",
                        borderRadius: "8px",
                        cursor: "pointer",
                      }}
                    >
                      <input
                        type="checkbox"
                        checked={Boolean(expenseSettings.approval_team_lead)}
                        onChange={(e) =>
                          setExpenseSettings((prev) => ({ ...prev, approval_team_lead: e.target.checked }))
                        }
                        style={{ width: "18px", height: "18px", cursor: "pointer" }}
                      />
                      <div>
                        <div style={{ fontWeight: 600, color: "var(--color-text)" }}>Level 1: Team Lead Review</div>
                        <div style={{ fontSize: "12.5px", color: "var(--color-muted)" }}>
                          Initial check by the employee's direct reporting lead
                        </div>
                      </div>
                    </label>

                    <label
                      style={{
                        display: "flex",
                        alignItems: "center",
                        gap: "12px",
                        padding: "12px 14px",
                        background: expenseSettings.approval_manager ? "#eff6ff" : "var(--color-bg)",
                        border: "1px solid var(--color-border)",
                        borderRadius: "8px",
                        cursor: "pointer",
                      }}
                    >
                      <input
                        type="checkbox"
                        checked={Boolean(expenseSettings.approval_manager)}
                        onChange={(e) =>
                          setExpenseSettings((prev) => ({ ...prev, approval_manager: e.target.checked }))
                        }
                        style={{ width: "18px", height: "18px", cursor: "pointer" }}
                      />
                      <div>
                        <div style={{ fontWeight: 600, color: "var(--color-text)" }}>Level 2: Department Manager</div>
                        <div style={{ fontSize: "12.5px", color: "var(--color-muted)" }}>
                          Departmental budget authorization and project alignment
                        </div>
                      </div>
                    </label>

                    <label
                      style={{
                        display: "flex",
                        alignItems: "center",
                        gap: "12px",
                        padding: "12px 14px",
                        background: expenseSettings.approval_accounts ? "#eff6ff" : "var(--color-bg)",
                        border: "1px solid var(--color-border)",
                        borderRadius: "8px",
                        cursor: "pointer",
                      }}
                    >
                      <input
                        type="checkbox"
                        checked={Boolean(expenseSettings.approval_accounts)}
                        onChange={(e) =>
                          setExpenseSettings((prev) => ({ ...prev, approval_accounts: e.target.checked }))
                        }
                        style={{ width: "18px", height: "18px", cursor: "pointer" }}
                      />
                      <div>
                        <div style={{ fontWeight: 600, color: "var(--color-text)" }}>Level 3: Accounts & Finance</div>
                        <div style={{ fontSize: "12.5px", color: "var(--color-muted)" }}>
                          Tax verification, invoice audit, and reimbursement disbursement
                        </div>
                      </div>
                    </label>
                  </div>
                </div>

                {/* Claim Rules */}
                <div className="card">
                  <div className="card-header">
                    <div>
                      <h2 className="hrms-section-title">Claim Rules</h2>
                      <div className="hrms-section-desc">Monetary thresholds, receipt obligations, and deadlines</div>
                    </div>
                  </div>

                  <div style={{ display: "flex", flexDirection: "column", gap: "14px" }}>
                    <div className="hrms-form-group">
                      <label>Maximum Single Claim Amount (₹)</label>
                      <input
                        type="number"
                        min="0"
                        value={expenseSettings.max_claim_amount ?? 0}
                        onChange={(e) =>
                          setExpenseSettings((prev) => ({ ...prev, max_claim_amount: Number(e.target.value) }))
                        }
                      />
                    </div>

                    <div className="hrms-form-group">
                      <label>Auto-Approval Threshold (₹)</label>
                      <input
                        type="number"
                        min="0"
                        value={expenseSettings.auto_approval_limit ?? 0}
                        onChange={(e) =>
                          setExpenseSettings((prev) => ({ ...prev, auto_approval_limit: Number(e.target.value) }))
                        }
                      />
                      <span style={{ fontSize: "12px", color: "var(--color-muted)" }}>
                        Claims below this amount bypass intermediate manager reviews.
                      </span>
                    </div>

                    <div className="hrms-form-group">
                      <label>Submission Window (Days)</label>
                      <input
                        type="number"
                        min="1"
                        max="365"
                        value={expenseSettings.submission_window_days ?? 30}
                        onChange={(e) =>
                          setExpenseSettings((prev) => ({
                            ...prev,
                            submission_window_days: Number(e.target.value),
                          }))
                        }
                      />
                      <span style={{ fontSize: "12px", color: "var(--color-muted)" }}>
                        Maximum allowed days from expense date to submission.
                      </span>
                    </div>

                    <label
                      style={{
                        display: "flex",
                        alignItems: "center",
                        gap: "10px",
                        cursor: "pointer",
                        marginTop: "4px",
                      }}
                    >
                      <input
                        type="checkbox"
                        checked={Boolean(expenseSettings.receipt_required)}
                        onChange={(e) =>
                          setExpenseSettings((prev) => ({ ...prev, receipt_required: e.target.checked }))
                        }
                        style={{ width: "17px", height: "17px" }}
                      />
                      <span style={{ fontWeight: 600, fontSize: "13px" }}>Mandatory Receipt / Tax Invoice Upload</span>
                    </label>
                  </div>
                </div>
              </div>

              {canConfigureExpenses && (
                <div style={{ display: "flex", justifyContent: "flex-end", marginBottom: "20px" }}>
                  <button type="submit" className="btn btn-primary" disabled={savingSettings}>
                    {savingSettings ? "Saving Settings..." : "Save Expense Settings"}
                  </button>
                </div>
              )}
            </form>
          </div>
        )}

        {/* ================================================================= */}
        {/* TAB 3: GEO FENCING (OFFICE LOCATIONS)                             */}
        {/* ================================================================= */}
        {activeTab === "geoFencing" && canSeeGeoFencingTab && (
          <div className="hrms-tab-content">
            <div className="card">
              <div className="card-header">
                <div>
                  <h2 className="hrms-section-title">Geo Fencing Parameters</h2>
                  <div className="hrms-section-desc">Office boundary coordinates, GPS radius, and geofenced punch enforcement</div>
                </div>
                {canModifySetup && (
                  <button type="button" className="btn btn-primary" onClick={openAddOfficeModal}>
                    + Add Office
                  </button>
                )}
              </div>

              {/* Part 5 — Verified Summary Card for Inspected / Selected Office */}
              {selectedOffice && (
                <div className="hrms-summary-card" style={{ marginBottom: "16px", marginTop: "4px" }}>
                  <div className="hrms-summary-header">
                    <div className="hrms-summary-title">
                      <IconPin />
                      <span>{selectedOffice.name}</span>
                    </div>
                    <div style={{ display: "flex", gap: "8px", alignItems: "center" }}>
                      <span className="hrms-verified-badge">
                        ✓ GPS Verified
                      </span>
                      {canModifySetup && (
                        <button
                          type="button"
                          className="hrms-btn-action"
                          onClick={() => openEditOfficeModal(selectedOffice)}
                        >
                          Edit Geofence
                        </button>
                      )}
                    </div>
                  </div>
                  <div className="hrms-summary-address">
                    {selectedOffice.address}
                  </div>
                  <div className="hrms-summary-meta">
                    <div className="hrms-summary-coords">
                      Lat: {selectedOffice.latitude.toFixed(6)}, Lng: {selectedOffice.longitude.toFixed(6)}
                    </div>
                    <div className="hrms-summary-radius">
                      Geofence Radius: <strong>{selectedOffice.radius_meters}m</strong>
                    </div>
                    <div style={{ color: "var(--color-muted)" }}>
                      {selectedOffice.employees_assigned} assigned
                    </div>
                    <a
                      href={`https://www.google.com/maps/search/?api=1&query=${selectedOffice.latitude},${selectedOffice.longitude}`}
                      target="_blank"
                      rel="noopener noreferrer"
                      className="hrms-summary-link"
                    >
                      View on Google Maps ↗
                    </a>
                  </div>
                </div>
              )}

              {loadingLocations ? (
                <div className="hrms-table-container">
                  <table className="hrms-table">
                    <thead>
                      <tr>
                        <th>Office Name</th>
                        <th style={{ minWidth: "280px" }}>Address & Coordinates</th>
                        <th className="hrms-th-center">Radius</th>
                        <th>Employees Assigned</th>
                        <th>Status</th>
                        <th style={{ textAlign: "right" }}>Actions</th>
                      </tr>
                    </thead>
                    <tbody>
                      <SetupLocationsSkeletonRows />
                    </tbody>
                  </table>
                </div>
              ) : locations.length === 0 ? (
                <div className="hrms-placeholder-box">
                  <div className="hrms-placeholder-icon">
                    <IconPin />
                  </div>
                  <h3 className="hrms-placeholder-title">No Office Locations Configured</h3>
                  <p className="hrms-placeholder-text">
                    Add your company office or branches to establish geofenced attendance boundaries.
                  </p>
                </div>
              ) : (
                <div className="hrms-table-container">
                  <table className="hrms-table">
                    <thead>
                      <tr>
                        <th>Office Name</th>
                        <th style={{ minWidth: "280px" }}>Address & Coordinates</th>
                        <th className="hrms-th-center">Radius</th>
                        <th>Employees Assigned</th>
                        <th>Status</th>
                        <th style={{ textAlign: "right" }}>Actions</th>
                      </tr>
                    </thead>
                    <tbody>
                      {locations.map((loc) => {
                        const isSelected = selectedOffice?.id === loc.id;
                        return (
                          <tr
                            key={loc.id}
                            onClick={() => setSelectedOffice(loc)}
                            style={{
                              cursor: "pointer",
                              background: isSelected ? "#f8fafc" : undefined,
                            }}
                          >
                            <td style={{ fontWeight: 600, whiteSpace: "nowrap" }}>
                              <div style={{ display: "flex", alignItems: "center", gap: "8px" }}>
                                <IconPin />
                                <span>{loc.name}</span>
                              </div>
                            </td>
                            <td
                              style={{
                                maxWidth: "380px",
                                wordBreak: "break-word",
                                whiteSpace: "normal",
                                lineHeight: 1.45,
                              }}
                            >
                              <div style={{ color: "var(--color-text)" }}>{loc.address}</div>
                              <div className="hrms-table-coords">
                                <span>📍</span>
                                <span>{loc.latitude.toFixed(6)}, {loc.longitude.toFixed(6)}</span>
                              </div>
                            </td>
                            <td className="hrms-td-center">
                              <span className="hrms-badge hrms-badge-info hrms-radius-pill">{loc.radius_meters} m</span>
                            </td>
                            <td style={{ color: "var(--color-muted)" }}>
                              {loc.employees_assigned} assigned
                            </td>
                            <td>
                              {loc.is_active ? (
                                <span className="hrms-badge hrms-badge-success">
                                  <span className="hrms-status-dot active" />
                                  Active
                                </span>
                              ) : (
                                <span className="hrms-badge hrms-badge-danger">
                                  <span className="hrms-status-dot inactive" />
                                  Inactive
                                </span>
                              )}
                            </td>
                            <td style={{ textAlign: "right", whiteSpace: "nowrap" }} onClick={(e) => e.stopPropagation()}>
                              <div style={{ display: "inline-flex", gap: "6px" }}>
                                <button
                                  type="button"
                                  className="hrms-btn-action"
                                  onClick={() => openEditOfficeModal(loc)}
                                >
                                  Edit
                                </button>
                                <button
                                  type="button"
                                  className="hrms-btn-action"
                                  onClick={() => toggleLocationStatus(loc)}
                                >
                                  {loc.is_active ? "Disable" : "Enable"}
                                </button>
                                <button
                                  type="button"
                                  className="hrms-btn-action btn-danger"
                                  onClick={() => handleDeleteLocation(loc)}
                                >
                                  Delete
                                </button>
                              </div>
                            </td>
                          </tr>
                        );
                      })}
                    </tbody>
                  </table>
                </div>
              )}
            </div>
          </div>
        )}

        {/* ================================================================= */}
        {/* SUB-TAB 1: DETAILED TRACKING                                      */}
        {/* ================================================================= */}
        {activeTab === "detailedTracking" && canSeeDetailedTrackingTab && (
          <div className="hrms-tab-content">
            {/* Header info */}
            <div className="card" style={{ marginBottom: "20px" }}>
              <div className="card-header" style={{ borderBottom: "1px solid var(--color-border, #e2e8f0)" }}>
                <div>
                  <h2 className="hrms-section-title">Detailed GPS Tracking</h2>
                  <div className="hrms-section-desc">
                    Select individual existing employees to receive high-frequency GPS tracking and stationary stop detection. Standard 5-minute collection and 30-minute route summaries remain unchanged when OFF.
                  </div>
                </div>
              </div>

              <div style={{ padding: "20px" }}>
                {/* Search Bar */}
                <div style={{ display: "flex", gap: "12px", alignItems: "center", marginBottom: "20px", flexWrap: "wrap" }}>
                  <div style={{ position: "relative", flex: 1, minWidth: "280px" }}>
                    <input
                      type="text"
                      className="form-control"
                      placeholder="Search employees by name, employee ID, or department..."
                      value={detailedSearchQuery}
                      onChange={(e) => {
                        setDetailedSearchQuery(e.target.value);
                        fetchDetailedTrackingEmployees(e.target.value);
                      }}
                      style={{ paddingLeft: "36px" }}
                    />
                    <span style={{ position: "absolute", left: "12px", top: "50%", transform: "translateY(-50%)", color: "#94a3b8" }}>
                      🔍
                    </span>
                    {detailedSearchQuery && (
                      <button
                        type="button"
                        onClick={() => {
                          setDetailedSearchQuery("");
                          fetchDetailedTrackingEmployees("");
                        }}
                        style={{ position: "absolute", right: "12px", top: "50%", transform: "translateY(-50%)", background: "none", border: "none", cursor: "pointer", color: "#94a3b8", fontSize: "14px" }}
                      >
                        ✕
                      </button>
                    )}
                  </div>
                  <button
                    type="button"
                    className="btn btn-outline"
                    onClick={() => fetchDetailedTrackingEmployees(detailedSearchQuery)}
                    disabled={loadingDetailedEmployees}
                    style={{ minWidth: "100px" }}
                  >
                    {loadingDetailedEmployees ? "Loading..." : "Refresh"}
                  </button>
                </div>

                {/* Employees Table */}
                {loadingDetailedEmployees ? (
                  <div className="hrms-table-container">
                    <table className="hrms-table">
                      <thead>
                        <tr>
                          <th>Employee</th>
                          <th>Department</th>
                          <th>Detailed Tracking</th>
                          <th>GPS Sampling Interval</th>
                          <th>Status / Feedback</th>
                        </tr>
                      </thead>
                      <tbody>
                        <SetupDetailedEmployeesSkeletonRows />
                      </tbody>
                    </table>
                  </div>
                ) : detailedEmployees.length === 0 ? (
                  <div className="hrms-placeholder-box" style={{ padding: "40px 20px" }}>
                    <div className="hrms-placeholder-icon">
                      <IconMap />
                    </div>
                    <h4 className="hrms-placeholder-title">No Employees Found</h4>
                    <p className="hrms-placeholder-text">
                      {detailedSearchQuery
                        ? `No real employee records match "${detailedSearchQuery}". Try clearing search.`
                        : "No eligible employees found in the PostgreSQL database for your authorized scope."}
                    </p>
                  </div>
                ) : (
                  <div className="hrms-table-container">
                    <table className="hrms-table">
                      <thead>
                        <tr>
                          <th>Employee</th>
                          <th>Department</th>
                          <th>Detailed Tracking</th>
                          <th>GPS Sampling Interval</th>
                          <th>Status / Feedback</th>
                        </tr>
                      </thead>
                      <tbody>
                        {detailedEmployees.map((emp) => {
                          const isBusy = savingDetailedEmpId === emp.employee_id;
                          const feedback = detailedFeedback[emp.employee_id];
                          return (
                            <tr key={emp.employee_id}>
                              <td>
                                <div style={{ display: "flex", alignItems: "center", gap: "10px" }}>
                                  <div
                                    style={{
                                      width: "36px",
                                      height: "36px",
                                      borderRadius: "50%",
                                      background: emp.is_detailed_tracking_enabled ? "#eff6ff" : "#f1f5f9",
                                      color: emp.is_detailed_tracking_enabled ? "#1d4ed8" : "#64748b",
                                      display: "flex",
                                      alignItems: "center",
                                      justifyContent: "center",
                                      fontWeight: 700,
                                      fontSize: "13px",
                                      border: `1px solid ${emp.is_detailed_tracking_enabled ? "#bfdbfe" : "#cbd5e1"}`,
                                    }}
                                  >
                                    {(emp.employee_name || "E").charAt(0).toUpperCase()}
                                  </div>
                                  <div>
                                    <div style={{ fontWeight: 600, color: "var(--color-text, #0f172a)", fontSize: "13.5px" }}>
                                      {emp.employee_name}
                                    </div>
                                    <div style={{ fontSize: "11.5px", color: "var(--color-muted, #64748b)" }}>
                                      {emp.employee_code || `EMP-${emp.employee_id.slice(0, 6).toUpperCase()}`}
                                    </div>
                                  </div>
                                </div>
                              </td>
                              <td>
                                <span className="hrms-badge hrms-badge-info" style={{ fontWeight: 600 }}>
                                  {emp.department || "General"}
                                </span>
                              </td>
                              <td>
                                <label style={{ display: "inline-flex", alignItems: "center", gap: "10px", cursor: isBusy ? "not-allowed" : "pointer" }}>
                                  <input
                                    type="checkbox"
                                    checked={emp.is_detailed_tracking_enabled}
                                    onChange={() => handleToggleDetailedTracking(emp)}
                                    disabled={isBusy || !isAdmin}
                                    style={{ width: "18px", height: "18px", cursor: "pointer" }}
                                  />
                                  <span
                                    style={{
                                      fontSize: "13px",
                                      fontWeight: 700,
                                      color: emp.is_detailed_tracking_enabled ? "#16a34a" : "#64748b",
                                    }}
                                  >
                                    {emp.is_detailed_tracking_enabled ? "ON" : "OFF"}
                                  </span>
                                </label>
                              </td>
                              <td>
                                <select
                                  className="form-control"
                                  value={emp.detailed_interval_minutes || 5}
                                  onChange={(e) => handleChangeDetailedInterval(emp, Number(e.target.value))}
                                  disabled={!emp.is_detailed_tracking_enabled || isBusy || !isAdmin}
                                  style={{
                                    maxWidth: "180px",
                                    fontSize: "12.5px",
                                    fontWeight: 600,
                                    opacity: emp.is_detailed_tracking_enabled ? 1 : 0.55,
                                  }}
                                >
                                  <option value={5}>5 Minutes (Default)</option>
                                  <option value={10}>10 Minutes</option>
                                  <option value={15}>15 Minutes</option>
                                  <option value={30}>30 Minutes</option>
                                </select>
                              </td>
                              <td>
                                {isBusy ? (
                                  <span style={{ fontSize: "12px", color: "#2563eb", display: "inline-flex", alignItems: "center", gap: "6px" }}>
                                    <div style={{ width: "12px", height: "12px", border: "2px solid #93c5fd", borderTopColor: "#2563eb", borderRadius: "50%", animation: "spin 0.8s linear infinite" }} />
                                    Saving...
                                  </span>
                                ) : feedback ? (
                                  <span className="hrms-badge hrms-badge-success" style={{ fontWeight: 700 }}>
                                    ✓ {feedback}
                                  </span>
                                ) : emp.is_detailed_tracking_enabled ? (
                                  <span className="hrms-badge hrms-badge-success" style={{ fontWeight: 600 }}>
                                    Detailed ({emp.detailed_interval_minutes}m)
                                  </span>
                                ) : (
                                  <span className="hrms-badge hrms-badge-secondary" style={{ color: "#64748b" }}>
                                    Standard (OFF)
                                  </span>
                                )}
                              </td>
                            </tr>
                          );
                        })}
                      </tbody>
                    </table>
                  </div>
                )}

                {/* Technical Note */}
                <div style={{ marginTop: "18px", padding: "12px 16px", background: "#f8fafc", borderRadius: "8px", border: "1px solid #e2e8f0", fontSize: "12px", color: "#475569" }}>
                  <strong>Technical note:</strong> Detailed tracking activates stationary stop detection for stops lasting &gt;5 minutes. Settings persist in PostgreSQL and survive page refreshes, logouts, and server restarts. Standard 5-minute sampling &amp; 30-minute summary pipeline is maintained for employees with detailed tracking OFF.
                </div>
              </div>
            </div>

            <div style={{ maxWidth: "1100px", margin: "0 auto" }}>
              <AttendanceReportSummaryPanel
                startDate={
                  exportMode === "calendar_month"
                    ? calendarMonthStartDate
                    : exportMode === "single_day"
                    ? exportSingleDate
                    : exportStartDate
                }
                endDate={
                  exportMode === "calendar_month"
                    ? calendarMonthEndDate
                    : exportMode === "single_day"
                    ? exportSingleDate
                    : exportEndDate
                }
                employeeId={exportEmployeeId}
              />
            </div>
          </div>
        )}

        {/* ================================================================= */}
        {/* SUB-TAB 2: RETURN TIMER                                           */}
        {/* ================================================================= */}
        {activeTab === "returnTimer" && canSeeReturnTimerTab && (
          <div className="hrms-tab-content">
            {/* Card 1: Organization Default */}
            <div className="card" style={{ marginBottom: "24px" }}>
              <div className="card-header" style={{ borderBottom: "1px solid var(--color-border, #e2e8f0)" }}>
                <div>
                  <h3 style={{ fontSize: "16px", fontWeight: 700, margin: 0, color: "var(--color-text, #0f172a)" }}>
                    🏢 Organization Default Return Timer
                  </h3>
                  <div style={{ fontSize: "12.5px", color: "var(--color-muted, #64748b)", marginTop: "3px" }}>
                    The default boundary exit return timer is 30 seconds for all company employees, unless individually overridden below.
                  </div>
                </div>
              </div>

              <form onSubmit={handleSaveOrgReturnTimer} style={{ padding: "20px", display: "flex", flexDirection: "column", gap: "16px", maxWidth: "600px" }}>
                <div className="hrms-form-group">
                  <label style={{ fontWeight: 700, fontSize: "13px", color: "#1e293b", marginBottom: "8px", display: "block" }}>
                    Default Return Timer Duration *
                  </label>

                  <div style={{ display: "flex", flexDirection: "column", gap: "10px" }}>
                    <label style={{ display: "flex", alignItems: "center", gap: "8px", fontSize: "13px", cursor: "pointer" }}>
                      <input
                        type="checkbox"
                        checked={orgReturnTimerUnlimited}
                        onChange={(e) => setOrgReturnTimerUnlimited(e.target.checked)}
                        disabled={!isAdmin}
                      />
                      <span><strong>No limit</strong> (No automatic timeout or exit violation event)</span>
                    </label>

                    {!orgReturnTimerUnlimited && (
                      <div style={{ display: "flex", alignItems: "center", gap: "10px", marginTop: "4px" }}>
                        <input
                          type="number"
                          min="0"
                          max="86400"
                          required
                          className="form-control"
                          style={{ maxWidth: "160px", fontWeight: 600 }}
                          value={orgReturnTimerSeconds}
                          onChange={(e) => setOrgReturnTimerSeconds(Math.max(0, Number(e.target.value) || 0))}
                          disabled={!isAdmin}
                        />
                        <span style={{ fontSize: "13px", color: "#475569", fontWeight: 600 }}>seconds</span>
                        <span style={{ fontSize: "12px", color: "#64748b" }}>
                          ({Math.round((orgReturnTimerSeconds / 60) * 10) / 10} minutes)
                        </span>
                      </div>
                    )}
                  </div>

                  <div style={{ fontSize: "12px", color: "var(--color-muted, #64748b)", marginTop: "8px", lineHeight: 1.5 }}>
                    Enter <strong>30 seconds</strong> (standard default), <strong>0 seconds</strong> for immediate expiry on confirmed exit, or a positive duration. Returning within the boundary before expiry cancels the pending violation. Expiry records exactly 1 violation event.
                  </div>
                </div>

                {isAdmin && (
                  <div style={{ display: "flex", justifyContent: "flex-start", marginTop: "4px" }}>
                    <button type="submit" className="btn btn-primary" disabled={savingOrgReturnTimer}>
                      {savingOrgReturnTimer ? "Saving Default..." : "Save Organization Default"}
                    </button>
                  </div>
                )}
              </form>
            </div>

            {/* Card 2: Per-Employee Timer Overrides */}
            <div className="card">
              <div className="card-header" style={{ borderBottom: "1px solid var(--color-border, #e2e8f0)" }}>
                <div>
                  <h3 style={{ fontSize: "16px", fontWeight: 700, margin: 0, color: "var(--color-text, #0f172a)" }}>
                    👤 Per-Employee Return Timer Configuration
                  </h3>
                  <div style={{ fontSize: "12.5px", color: "var(--color-muted, #64748b)", marginTop: "3px" }}>
                    Configure custom return timer duration for specific employees or let them inherit the 30-second organization default.
                  </div>
                </div>
              </div>

              <div style={{ padding: "20px" }}>
                {/* Search Bar */}
                <div style={{ display: "flex", gap: "12px", alignItems: "center", marginBottom: "20px", flexWrap: "wrap" }}>
                  <div style={{ position: "relative", flex: 1, minWidth: "280px" }}>
                    <input
                      type="text"
                      className="form-control"
                      placeholder="Search employees by name, employee ID, or department..."
                      value={returnTimerSearchQuery}
                      onChange={(e) => {
                        setReturnTimerSearchQuery(e.target.value);
                        fetchReturnTimerData(e.target.value);
                      }}
                      style={{ paddingLeft: "36px" }}
                    />
                    <span style={{ position: "absolute", left: "12px", top: "50%", transform: "translateY(-50%)", color: "#94a3b8" }}>
                      🔍
                    </span>
                    {returnTimerSearchQuery && (
                      <button
                        type="button"
                        onClick={() => {
                          setReturnTimerSearchQuery("");
                          fetchReturnTimerData("");
                        }}
                        style={{ position: "absolute", right: "12px", top: "50%", transform: "translateY(-50%)", background: "none", border: "none", cursor: "pointer", color: "#94a3b8", fontSize: "14px" }}
                      >
                        ✕
                      </button>
                    )}
                  </div>
                  <button
                    type="button"
                    className="btn btn-outline"
                    onClick={() => fetchReturnTimerData(returnTimerSearchQuery)}
                    disabled={loadingReturnTimerEmployees}
                    style={{ minWidth: "100px" }}
                  >
                    {loadingReturnTimerEmployees ? "Loading..." : "Refresh"}
                  </button>
                </div>

                {/* Table */}
                {loadingReturnTimerEmployees ? (
                  <div className="hrms-table-container">
                    <table className="hrms-table">
                      <thead>
                        <tr>
                          <th>Employee</th>
                          <th>Department</th>
                          <th>Inheritance</th>
                          <th>Individual Duration</th>
                          <th>Effective Timeout</th>
                          <th>Action</th>
                        </tr>
                      </thead>
                      <tbody>
                        <SetupReturnTimerSkeletonRows />
                      </tbody>
                    </table>
                  </div>
                ) : returnTimerEmployees.length === 0 ? (
                  <div className="hrms-placeholder-box" style={{ padding: "40px 20px" }}>
                    <div className="hrms-placeholder-icon">
                      <IconClock />
                    </div>
                    <h4 className="hrms-placeholder-title">No Employees Found</h4>
                    <p className="hrms-placeholder-text">
                      {returnTimerSearchQuery
                        ? `No real employee records match "${returnTimerSearchQuery}".`
                        : "No eligible employees found in PostgreSQL."}
                    </p>
                  </div>
                ) : (
                  <div className="hrms-table-container">
                    <table className="hrms-table">
                      <thead>
                        <tr>
                          <th>Employee</th>
                          <th>Department</th>
                          <th>Inheritance</th>
                          <th>Individual Duration</th>
                          <th>Effective Timeout</th>
                          <th>Action</th>
                        </tr>
                      </thead>
                      <tbody>
                        {returnTimerEmployees.map((emp) => {
                          const edit = timerEdits[emp.employee_id] || {
                            use_org_default: emp.use_org_default,
                            return_timer_seconds: emp.return_timer_seconds ?? 30,
                            is_unlimited: emp.is_unlimited,
                          };
                          const isBusy = savingReturnTimerEmpId === emp.employee_id;
                          const feedback = returnTimerFeedback[emp.employee_id];

                          return (
                            <tr key={emp.employee_id}>
                              <td>
                                <div style={{ display: "flex", alignItems: "center", gap: "10px" }}>
                                  <div
                                    style={{
                                      width: "36px",
                                      height: "36px",
                                      borderRadius: "50%",
                                      background: "#f8fafc",
                                      color: "#334155",
                                      display: "flex",
                                      alignItems: "center",
                                      justifyContent: "center",
                                      fontWeight: 700,
                                      fontSize: "13px",
                                      border: "1px solid #cbd5e1",
                                    }}
                                  >
                                    {(emp.employee_name || "E").charAt(0).toUpperCase()}
                                  </div>
                                  <div>
                                    <div style={{ fontWeight: 600, color: "var(--color-text, #0f172a)", fontSize: "13.5px" }}>
                                      {emp.employee_name}
                                    </div>
                                    <div style={{ fontSize: "11.5px", color: "var(--color-muted, #64748b)" }}>
                                      {emp.employee_code || `EMP-${emp.employee_id.slice(0, 6).toUpperCase()}`}
                                    </div>
                                  </div>
                                </div>
                              </td>
                              <td>
                                <span className="hrms-badge hrms-badge-info" style={{ fontWeight: 600 }}>
                                  {emp.department || "General"}
                                </span>
                              </td>
                              <td>
                                <label style={{ display: "inline-flex", alignItems: "center", gap: "8px", cursor: isBusy ? "not-allowed" : "pointer" }}>
                                  <input
                                    type="checkbox"
                                    checked={edit.use_org_default}
                                    onChange={(e) => {
                                      setTimerEdits({
                                        ...timerEdits,
                                        [emp.employee_id]: {
                                          ...edit,
                                          use_org_default: e.target.checked,
                                        },
                                      });
                                    }}
                                    disabled={isBusy || !isAdmin}
                                  />
                                  <span style={{ fontSize: "12.5px", fontWeight: 600, color: edit.use_org_default ? "#065f46" : "#475569" }}>
                                    {edit.use_org_default ? "Use Org Default" : "Custom Override"}
                                  </span>
                                </label>
                              </td>
                              <td>
                                {!edit.use_org_default ? (
                                  <div style={{ display: "flex", alignItems: "center", gap: "8px", flexWrap: "wrap" }}>
                                    <label style={{ display: "flex", alignItems: "center", gap: "4px", fontSize: "12px", cursor: "pointer" }}>
                                      <input
                                        type="checkbox"
                                        checked={edit.is_unlimited}
                                        onChange={(e) => {
                                          setTimerEdits({
                                            ...timerEdits,
                                            [emp.employee_id]: {
                                              ...edit,
                                              is_unlimited: e.target.checked,
                                            },
                                          });
                                        }}
                                        disabled={isBusy || !isAdmin}
                                      />
                                      <span>No limit</span>
                                    </label>
                                    {!edit.is_unlimited && (
                                      <div style={{ display: "inline-flex", alignItems: "center", gap: "6px" }}>
                                        <input
                                          type="number"
                                          min="0"
                                          max="86400"
                                          className="form-control"
                                          style={{ width: "90px", padding: "4px 8px", fontSize: "12.5px" }}
                                          value={edit.return_timer_seconds}
                                          onChange={(e) => {
                                            setTimerEdits({
                                              ...timerEdits,
                                              [emp.employee_id]: {
                                                ...edit,
                                                return_timer_seconds: Math.max(0, Number(e.target.value) || 0),
                                              },
                                            });
                                          }}
                                          disabled={isBusy || !isAdmin}
                                        />
                                        <span style={{ fontSize: "12px", color: "#64748b" }}>sec</span>
                                      </div>
                                    )}
                                  </div>
                                ) : (
                                  <span style={{ fontSize: "12px", color: "#94a3b8", fontStyle: "italic" }}>
                                    Inherits {orgReturnTimerUnlimited ? "No limit" : `${orgReturnTimerSeconds}s`}
                                  </span>
                                )}
                              </td>
                              <td>
                                {emp.is_unlimited ? (
                                  <span className="hrms-badge hrms-badge-secondary">No limit</span>
                                ) : emp.effective_seconds === 0 ? (
                                  <span className="hrms-badge hrms-badge-warning" style={{ fontWeight: 700 }}>
                                    Immediate (0s)
                                  </span>
                                ) : (
                                  <span className="hrms-badge hrms-badge-success" style={{ fontWeight: 700 }}>
                                    {emp.effective_seconds ?? 30}s {emp.use_org_default ? "(Default)" : "(Custom)"}
                                  </span>
                                )}
                              </td>
                              <td>
                                {isAdmin && (
                                  <button
                                    type="button"
                                    className="btn btn-outline"
                                    style={{ fontSize: "12px", padding: "4px 12px" }}
                                    onClick={() => handleSaveEmployeeReturnTimer(emp.employee_id)}
                                    disabled={isBusy}
                                  >
                                    {isBusy ? "Saving..." : feedback || "Save"}
                                  </button>
                                )}
                              </td>
                            </tr>
                          );
                        })}
                      </tbody>
                    </table>
                  </div>
                )}
              </div>
            </div>
          </div>
        )}

        {/* ================================================================= */}
        {/* SUB-TAB 3: ATTENDANCE DOWNLOAD                                    */}
        {/* ================================================================= */}
        {activeTab === "attendanceDownload" && canSeeAttendanceDownloadTab && (
          <div className="hrms-tab-content">
            <div className="card" style={{ maxWidth: "1100px", margin: "0 auto" }}>
              <div className="card-header" style={{ borderBottom: "1px solid var(--color-border, #e2e8f0)" }}>
                <div>
                  <h2 className="hrms-section-title">Attendance Excel Export</h2>
                  <div className="hrms-section-desc">
                    Download authentic attendance records generated directly from PostgreSQL database to Excel (.xlsx).
                  </div>
                </div>
              </div>

              <div style={{ padding: "24px", display: "flex", flexDirection: "column", gap: "20px" }}>
                {/* Employee Scope Selector */}
                <div className="hrms-form-group">
                  <label style={{ fontWeight: 700, fontSize: "13px", color: "#1e293b" }}>
                    Select Export Scope / Employee *
                  </label>
                  <select
                    className="form-control"
                    value={exportEmployeeId}
                    onChange={(e) => setExportEmployeeId(e.target.value)}
                    style={{ fontWeight: 600, padding: "8px 12px" }}
                  >
                    {isExportPrivileged && (
                      <option value="ALL">
                        ★ All Employees ({employeesList.length} total across authorized scope)
                      </option>
                    )}
                    {employeesList.map((emp) => (
                      <option key={emp.id} value={emp.id}>
                        {emp.display_name || emp.full_name || `${emp.first_name || ""} ${emp.last_name || ""}`.trim() || emp.email || "Employee"} ({emp.employee_code || emp.code || emp.id.slice(0, 8)}) — {emp.department || "General"}
                      </option>
                    ))}
                  </select>
                  <div style={{ fontSize: "11.5px", color: "var(--color-muted, #64748b)", marginTop: "4px" }}>
                    {isExportPrivileged
                      ? "Authorized role: Administrators export company-wide; HR and Managers export within reporting scope."
                      : "Employee self-export: Scoped strictly to your own authenticated attendance records."}
                  </div>
                </div>

                {/* Date Selection Mode Selector */}
                <div>
                  <label style={{ fontWeight: 700, fontSize: "13px", color: "#1e293b", marginBottom: "8px", display: "block" }}>
                    Select Date Range Mode *
                  </label>
                  <div style={{ display: "flex", gap: "8px", flexWrap: "wrap", marginBottom: "16px" }}>
                    <button
                      type="button"
                      className={`btn ${exportMode === "calendar_month" ? "btn-primary" : "btn-outline"}`}
                      style={{ fontSize: "12.5px", padding: "6px 16px", fontWeight: 600, display: "inline-flex", alignItems: "center", gap: "6px" }}
                      onClick={() => setExportMode("calendar_month")}
                    >
                      <span>📅 By Calendar Month</span>
                    </button>
                    <button
                      type="button"
                      className={`btn ${exportMode === "custom_range" ? "btn-primary" : "btn-outline"}`}
                      style={{ fontSize: "12.5px", padding: "6px 16px", fontWeight: 600, display: "inline-flex", alignItems: "center", gap: "6px" }}
                      onClick={() => setExportMode("custom_range")}
                    >
                      <span>📆 Custom Date Range</span>
                    </button>
                    <button
                      type="button"
                      className={`btn ${exportMode === "single_day" ? "btn-primary" : "btn-outline"}`}
                      style={{ fontSize: "12.5px", padding: "6px 16px", fontWeight: 600, display: "inline-flex", alignItems: "center", gap: "6px" }}
                      onClick={() => setExportMode("single_day")}
                    >
                      <span>📌 Single Day</span>
                    </button>
                  </div>

                  {/* Mode 1: Calendar Month Controls */}
                  {exportMode === "calendar_month" && (
                    <div style={{ background: "#f8fafc", border: "1px solid #e2e8f0", borderRadius: "8px", padding: "16px", display: "flex", flexDirection: "column", gap: "12px" }}>
                      <div style={{ display: "grid", gridTemplateColumns: "1fr 1fr", gap: "16px" }}>
                        <div className="hrms-form-group" style={{ marginBottom: 0 }}>
                          <label style={{ fontWeight: 600, fontSize: "12.5px" }}>Calendar Month *</label>
                          <select
                            className="form-control"
                            value={exportMonth}
                            onChange={(e) => setExportMonth(parseInt(e.target.value, 10))}
                            style={{ fontWeight: 600 }}
                          >
                            {MONTH_NAMES.map((mname, idx) => (
                              <option key={idx + 1} value={idx + 1}>
                                {mname} ({String(idx + 1).padStart(2, "0")})
                              </option>
                            ))}
                          </select>
                        </div>
                        <div className="hrms-form-group" style={{ marginBottom: 0 }}>
                          <label style={{ fontWeight: 600, fontSize: "12.5px" }}>Calendar Year *</label>
                          <select
                            className="form-control"
                            value={exportYear}
                            onChange={(e) => setExportYear(parseInt(e.target.value, 10))}
                            style={{ fontWeight: 600 }}
                          >
                            {[2024, 2025, 2026, 2027, 2028, 2029].map((yr) => (
                              <option key={yr} value={yr}>
                                {yr}
                              </option>
                            ))}
                          </select>
                        </div>
                      </div>

                      {/* Quick Month Selectors */}
                      <div style={{ display: "flex", gap: "8px", alignItems: "center" }}>
                        <span style={{ fontSize: "12px", color: "#64748b", fontWeight: 500 }}>Quick Select:</span>
                        <button
                          type="button"
                          className="btn btn-outline"
                          style={{ fontSize: "11.5px", padding: "3px 10px" }}
                          onClick={() => handleSelectQuickMonth("thisMonth")}
                        >
                          This Month ({MONTH_NAMES[currentMonthNum - 1]} {currentYearNum})
                        </button>
                        <button
                          type="button"
                          className="btn btn-outline"
                          style={{ fontSize: "11.5px", padding: "3px 10px" }}
                          onClick={() => handleSelectQuickMonth("lastMonth")}
                        >
                          Last Month ({MONTH_NAMES[new Date(currentYearNum, currentMonthNum - 2, 1).getMonth()]} {new Date(currentYearNum, currentMonthNum - 2, 1).getFullYear()})
                        </button>
                      </div>

                      {/* Dynamic Month Range Preview Card */}
                      <div style={{ background: "#ecfdf5", border: "1px solid #a7f3d0", borderRadius: "6px", padding: "10px 14px", display: "flex", alignItems: "center", gap: "8px" }}>
                        <span style={{ fontSize: "16px" }}>📅</span>
                        <div>
                          <div style={{ fontSize: "12.5px", fontWeight: 700, color: "#065f46" }}>
                            Selected Period: {MONTH_NAMES[exportMonth - 1]} 1, {exportYear} to {MONTH_NAMES[exportMonth - 1]} {daysInSelectedMonth}, {exportYear} ({daysInSelectedMonth} days)
                            {isLeapYear && exportMonth === 2 ? " • Leap Year (29 Days)" : ""}
                          </div>
                          <div style={{ fontSize: "11px", color: "#047857" }}>
                            Safe calendar-month query: [{calendarMonthStartDate} through {calendarMonthEndDate} inclusive]. No rolling offsets.
                          </div>
                        </div>
                      </div>
                    </div>
                  )}

                  {/* Mode 2: Custom Date Range Inputs */}
                  {exportMode === "custom_range" && (
                    <div style={{ background: "#f8fafc", border: "1px solid #e2e8f0", borderRadius: "8px", padding: "16px", display: "flex", flexDirection: "column", gap: "12px" }}>
                      <div style={{ display: "grid", gridTemplateColumns: "1fr 1fr", gap: "16px" }}>
                        <div className="hrms-form-group" style={{ marginBottom: 0 }}>
                          <label style={{ fontWeight: 600, fontSize: "12.5px" }}>From Date *</label>
                          <input
                            type="date"
                            className="form-control"
                            value={exportStartDate}
                            onChange={(e) => setExportStartDate(e.target.value)}
                            required
                          />
                        </div>
                        <div className="hrms-form-group" style={{ marginBottom: 0 }}>
                          <label style={{ fontWeight: 600, fontSize: "12.5px" }}>To Date *</label>
                          <input
                            type="date"
                            className="form-control"
                            value={exportEndDate}
                            onChange={(e) => setExportEndDate(e.target.value)}
                            required
                          />
                        </div>
                      </div>
                      <div style={{ fontSize: "12px", color: "#475569" }}>
                        Custom Range: <strong>{exportStartDate}</strong> to <strong>{exportEndDate}</strong>
                      </div>
                    </div>
                  )}

                  {/* Mode 3: Single Day Input */}
                  {exportMode === "single_day" && (
                    <div style={{ background: "#f8fafc", border: "1px solid #e2e8f0", borderRadius: "8px", padding: "16px", display: "flex", flexDirection: "column", gap: "12px" }}>
                      <div className="hrms-form-group" style={{ marginBottom: 0 }}>
                        <label style={{ fontWeight: 600, fontSize: "12.5px" }}>Select Single Date *</label>
                        <input
                          type="date"
                          className="form-control"
                          value={exportSingleDate}
                          onChange={(e) => setExportSingleDate(e.target.value)}
                          required
                        />
                      </div>
                      <div style={{ fontSize: "12px", color: "#475569" }}>
                        Single Day Audit: <strong>{exportSingleDate}</strong> (start and end date are identical)
                      </div>
                    </div>
                  )}
                </div>

                {/* Empty State Warning Alert */}
                {lastExportEmptyNotice && (
                  <div style={{ background: "#fffbeb", border: "1px solid #fde68a", padding: "12px 16px", borderRadius: "8px", color: "#92400e", fontSize: "13px", display: "flex", alignItems: "flex-start", gap: "10px" }}>
                    <span style={{ fontSize: "18px", lineHeight: "1" }}>⚠️</span>
                    <div>
                      <strong style={{ display: "block", marginBottom: "2px" }}>Empty Export Notice:</strong>
                      {lastExportEmptyNotice}
                    </div>
                  </div>
                )}

                {/* Include Biometric & Door Details Toggle */}
                <label
                  style={{
                    display: "flex",
                    alignItems: "flex-start",
                    gap: "10px",
                    padding: "12px 14px",
                    borderRadius: "8px",
                    background: "#eff6ff",
                    border: "1px solid #bfdbfe",
                    cursor: "pointer",
                    fontSize: "13px",
                    color: "#1e3a8a",
                  }}
                >
                  <input
                    type="checkbox"
                    checked={includeBiometricDetails}
                    onChange={(e) => setIncludeBiometricDetails(e.target.checked)}
                    data-testid="include-biometric-details-checkbox"
                    style={{ marginTop: "3px" }}
                  />
                  <span>
                    <strong>Include Biometric &amp; Door IN/OUT Details (4-Tab Complete Report)</strong>
                    <div style={{ fontSize: "12px", color: "#3b82f6", marginTop: "2px" }}>
                      Adds <em>Biometric &amp; Working Summary</em> (inside vs out/break time, swipe counts), <em>Daily Entry &amp; Exit Sessions</em> (every lunch/break pair), and <em>Raw Door &amp; Punch Log</em> (incl. denied &amp; debounced swipes). Uncheck for the classic 1-tab Attendance Matrix.
                    </div>
                  </span>
                </label>

                {/* Fields Included Preview Card */}
                <div style={{ background: "#f8fafc", border: "1px solid #e2e8f0", borderRadius: "8px", padding: "16px" }}>
                  <div style={{ fontSize: "12px", fontWeight: 700, color: "#334155", marginBottom: "8px", textTransform: "uppercase" }}>
                    {includeBiometricDetails
                      ? "📋 Complete Biometric & Attendance Workbook (.xlsx — 4 Worksheets)"
                      : "📋 Unified Attendance Matrix Workbook (.xlsx — 1 Worksheet)"}
                  </div>
                  <div style={{ display: "flex", flexDirection: "column", gap: "10px", fontSize: "12px", color: "#475569" }}>
                    <div>
                      <strong style={{ color: "#0f172a" }}>Worksheet 1: Attendance Matrix</strong> — Employee identification, payroll reconciliation totals, and calendar day attendance (Day 1 to {daysInSelectedMonth}).
                      <div style={{ display: "grid", gridTemplateColumns: "repeat(auto-fit, minmax(180px, 1fr))", gap: "4px", marginTop: "6px", color: "#64748b" }}>
                        <div>• Employee Code & Name (Frozen)</div>
                        <div>• Branch & Department</div>
                        <div>• Total Working Days & Paid Days</div>
                        <div>• Present & Absent Days</div>
                        <div>• Paid & Unpaid Leave</div>
                        <div>• Daily Status, In/Out (IST) & Hours</div>
                        <div>• Daily Shift, OT & Regularization</div>
                        {includeBiometricDetails && <div>• Door / GPS Source & Break Summary</div>}
                      </div>
                    </div>
                    {includeBiometricDetails && (
                      <>
                        <div><strong style={{ color: "#0f172a" }}>Worksheet 2: Biometric &amp; Working Summary</strong> — Actual inside working time, total out/break time, span hours, biometric vs GPS swipes, denied &amp; debounced counts per employee.</div>
                        <div><strong style={{ color: "#0f172a" }}>Worksheet 3: Daily Entry &amp; Exit Sessions</strong> — Every paired IN → OUT session across lunch, tea, and mid-day exits with duration and machine/office name.</div>
                        <div><strong style={{ color: "#0f172a" }}>Worksheet 4: Raw Door &amp; Punch Log</strong> — Complete chronological audit trail of all swipes including denied access attempts and GPS accuracy/distance.</div>
                      </>
                    )}
                  </div>
                  <div style={{ fontSize: "11px", color: "#059669", marginTop: "10px", borderTop: "1px solid #e2e8f0", paddingTop: "8px", fontWeight: 600 }}>
                    {includeBiometricDetails
                      ? "✓ 4 structured worksheets with frozen headers, formula-safe cells, and color-coded status/denial highlights."
                      : "✓ Exactly one worksheet. Frozen header rows & employee identification with full horizontal and vertical scrolling."}
                  </div>
                </div>

                {/* Status Message */}
                {exportStatusText && (
                  <div style={{ background: "#eff6ff", border: "1px solid #bfdbfe", padding: "12px 16px", borderRadius: "8px", color: "#1d4ed8", fontSize: "13px", display: "flex", alignItems: "center", gap: "8px" }}>
                    <div style={{ width: "14px", height: "14px", border: "2px solid #93c5fd", borderTopColor: "#1d4ed8", borderRadius: "50%", animation: "spin 0.8s linear infinite" }} />
                    <span>{exportStatusText}</span>
                  </div>
                )}

                {/* Download Button */}
                <div style={{ display: "flex", justifyContent: "flex-end", marginTop: "8px" }}>
                  <button
                    type="button"
                    className="btn btn-primary"
                    style={{ display: "inline-flex", alignItems: "center", gap: "8px", padding: "10px 24px", fontSize: "14px", fontWeight: 700 }}
                    onClick={handleExportExcel}
                    disabled={isExporting}
                  >
                    <IconFileText />
                    <span>{isExporting ? "Generating Excel..." : "Download Excel (.xlsx)"}</span>
                  </button>
                </div>
              </div>
            </div>

            <div style={{ maxWidth: "1100px", margin: "0 auto" }}>
              <AttendanceReportSummaryPanel
                startDate={
                  exportMode === "calendar_month"
                    ? calendarMonthStartDate
                    : exportMode === "single_day"
                    ? exportSingleDate
                    : exportStartDate
                }
                endDate={
                  exportMode === "calendar_month"
                    ? calendarMonthEndDate
                    : exportMode === "single_day"
                    ? exportSingleDate
                    : exportEndDate
                }
                employeeId={exportEmployeeId}
              />
            </div>
          </div>
        )}

        {/* ================================================================= */}
        {/* SUB-TAB: BIOMETRIC MACHINES & DOOR ACCESS                         */}
        {/* ================================================================= */}
        {activeTab === "biometric" && canSeeBiometricTab && (
          <BiometricSetupTab
            canConfigure={canConfigureAttendance}
            locations={locations}
            onDevicesChanged={fetchBiometricAssignmentData}
            onGoToAssignments={
              canSeeEmployeeLocationsTab ? () => setActiveTab("employeeLocations") : undefined
            }
          />
        )}

        {/* ================================================================= */}
        {/* SUB-TAB 7: EMPLOYEE LOCATION ASSIGNMENT                           */}
        {/* ================================================================= */}
        {activeTab === "employeeLocations" && canSeeEmployeeLocationsTab && (
          <div className="hrms-tab-content">
            <div className="card">
              <div className="card-header">
                <div>
                  <h2 className="hrms-section-title">Employee Location Assignment</h2>
                  <div className="hrms-section-desc">
                    Assign primary and additional authorized office locations for employee multi-location attendance and geofence verification.
                  </div>
                </div>
              </div>

              <div style={{ padding: "20px" }}>
                {!canManageLocationAssignments && (
                  <div
                    style={{
                      background: "#fffbeb",
                      border: "1px solid #fef3c7",
                      borderRadius: "8px",
                      padding: "12px 16px",
                      marginBottom: "16px",
                      color: "#92400e",
                      fontSize: "13px",
                      display: "flex",
                      alignItems: "center",
                      gap: "8px",
                    }}
                  >
                    <span>🔒</span>
                    <span>
                      <strong>View-Only Access:</strong> You are viewing location assignments. Only Administrators or personnel explicitly granted the <code>hrms.location_assignments.manage</code> permission can modify assignments.
                    </span>
                  </div>
                )}

                {/* Filter / Search Bar */}
                <div style={{ display: "flex", gap: "12px", alignItems: "center", marginBottom: "20px", flexWrap: "wrap" }}>
                  {/* Search Box */}
                  <div style={{ position: "relative", flex: 2, minWidth: "260px" }}>
                    <input
                      type="text"
                      className="form-control"
                      placeholder="Search by name, employee code, or department..."
                      value={empLocSearch}
                      onChange={(e) => {
                        setEmpLocSearch(e.target.value);
                        fetchEmployeeLocations(e.target.value, empLocDeptFilter, empLocOfficeFilter);
                      }}
                      style={{ paddingLeft: "36px" }}
                    />
                    <span style={{ position: "absolute", left: "12px", top: "50%", transform: "translateY(-50%)", color: "#94a3b8" }}>
                      🔍
                    </span>
                    {empLocSearch && (
                      <button
                        type="button"
                        onClick={() => {
                          setEmpLocSearch("");
                          fetchEmployeeLocations("", empLocDeptFilter, empLocOfficeFilter);
                        }}
                        style={{ position: "absolute", right: "12px", top: "50%", transform: "translateY(-50%)", background: "none", border: "none", cursor: "pointer", color: "#94a3b8", fontSize: "14px" }}
                      >
                        ✕
                      </button>
                    )}
                  </div>

                  {/* Department Filter */}
                  <div style={{ minWidth: "160px" }}>
                    <select
                      className="form-control"
                      value={empLocDeptFilter}
                      onChange={(e) => {
                        setEmpLocDeptFilter(e.target.value);
                        fetchEmployeeLocations(empLocSearch, e.target.value, empLocOfficeFilter);
                      }}
                    >
                      <option value="">All Departments</option>
                      {Array.from(new Set(employeeLocations.map((e) => e.department).filter(Boolean))).sort().map((d) => (
                        <option key={d} value={d!}>{d}</option>
                      ))}
                    </select>
                  </div>

                  {/* Office Location Filter */}
                  <div style={{ minWidth: "180px" }}>
                    <select
                      className="form-control"
                      value={empLocOfficeFilter}
                      onChange={(e) => {
                        setEmpLocOfficeFilter(e.target.value);
                        fetchEmployeeLocations(empLocSearch, empLocDeptFilter, e.target.value);
                      }}
                    >
                      <option value="">All Office Locations</option>
                      <option value="unassigned">⚠️ Unassigned Only</option>
                      {locations.filter((l) => l.is_active).map((l) => (
                        <option key={l.id} value={l.id}>{l.name}</option>
                      ))}
                    </select>
                  </div>

                  <button
                    type="button"
                    className="btn btn-outline"
                    onClick={() => fetchEmployeeLocations(empLocSearch, empLocDeptFilter, empLocOfficeFilter)}
                    disabled={loadingEmployeeLocations}
                    style={{ minWidth: "90px" }}
                  >
                    {loadingEmployeeLocations ? "Loading..." : "Refresh"}
                  </button>
                </div>

                {/* Table */}
                {loadingEmployeeLocations ? (
                  <div className="hrms-table-container">
                    <table className="hrms-table">
                      <thead>
                        <tr>
                          <th>Employee</th>
                          <th>Department</th>
                          <th>Primary Location</th>
                          <th>Additional Locations</th>
                          <th>Biometric Machines</th>
                          <th>Permitted Offices</th>
                          <th>Actions</th>
                        </tr>
                      </thead>
                      <tbody>
                        <SetupEmployeeLocationsSkeletonRows />
                      </tbody>
                    </table>
                  </div>
                ) : employeeLocations.length === 0 ? (
                  <div className="hrms-placeholder-box" style={{ padding: "40px 20px" }}>
                    <div className="hrms-placeholder-icon">
                      <IconPin />
                    </div>
                    <h4 className="hrms-placeholder-title">No Employees Found</h4>
                    <p className="hrms-placeholder-text">
                      {empLocSearch || empLocDeptFilter || empLocOfficeFilter
                        ? "No employee records match the selected filters. Try clearing filters."
                        : "No employees found in the authorized scope."}
                    </p>
                  </div>
                ) : (
                  <div className="hrms-table-container">
                    <table className="hrms-table">
                      <thead>
                        <tr>
                          <th>Employee</th>
                          <th>Department</th>
                          <th>Primary Location</th>
                          <th>Additional Locations</th>
                          <th>Biometric Machines</th>
                          <th>Permitted Offices</th>
                          <th>Actions</th>
                        </tr>
                      </thead>
                      <tbody>
                        {employeeLocations.map((emp) => {
                          const hasPrimary = Boolean(emp.primary_location);
                          const addCount = emp.additional_locations?.length || 0;
                          return (
                            <tr key={emp.employee_id}>
                              <td>
                                <div style={{ display: "flex", alignItems: "center", gap: "10px" }}>
                                  <div
                                    style={{
                                      width: "36px",
                                      height: "36px",
                                      borderRadius: "50%",
                                      background: hasPrimary ? "#eff6ff" : "#fef3c7",
                                      color: hasPrimary ? "#1d4ed8" : "#b45309",
                                      display: "flex",
                                      alignItems: "center",
                                      justifyContent: "center",
                                      fontWeight: 700,
                                      fontSize: "13px",
                                      border: `1px solid ${hasPrimary ? "#bfdbfe" : "#fde68a"}`,
                                    }}
                                  >
                                    {(emp.employee_name || "E").charAt(0).toUpperCase()}
                                  </div>
                                  <div>
                                    <div style={{ fontWeight: 600, color: "var(--color-text, #0f172a)", fontSize: "13.5px" }}>
                                      {emp.employee_name}
                                    </div>
                                    <div style={{ fontSize: "11.5px", color: "var(--color-muted, #64748b)" }}>
                                      {emp.employee_code || `EMP-${emp.employee_id.slice(0, 6).toUpperCase()}`}
                                      {emp.email ? ` • ${emp.email}` : ""}
                                    </div>
                                  </div>
                                </div>
                              </td>
                              <td>
                                <span className="hrms-badge hrms-badge-info" style={{ fontWeight: 600 }}>
                                  {emp.department || "General"}
                                </span>
                              </td>
                              <td>
                                {emp.primary_location ? (
                                  <div style={{ display: "inline-flex", alignItems: "center", gap: "6px" }}>
                                    <span
                                      style={{
                                        display: "inline-flex",
                                        alignItems: "center",
                                        gap: "4px",
                                        background: "#f0fdf4",
                                        border: "1px solid #bbf7d0",
                                        color: "#15803d",
                                        borderRadius: "6px",
                                        padding: "3px 8px",
                                        fontSize: "12px",
                                        fontWeight: 700,
                                      }}
                                    >
                                      <span>★</span>
                                      <span>{emp.primary_location.location_name}</span>
                                      <span style={{ fontSize: "11px", color: "#16a34a", fontWeight: 500 }}>
                                        ({emp.primary_location.radius_meters}m)
                                      </span>
                                    </span>
                                  </div>
                                ) : (
                                  <span
                                    style={{
                                      display: "inline-flex",
                                      alignItems: "center",
                                      gap: "4px",
                                      background: "#fff1f2",
                                      border: "1px solid #fecdd3",
                                      color: "#be123c",
                                      borderRadius: "6px",
                                      padding: "3px 8px",
                                      fontSize: "12px",
                                      fontWeight: 600,
                                    }}
                                  >
                                    <span>⚠️</span> Unassigned
                                  </span>
                                )}
                              </td>
                              <td>
                                {addCount > 0 ? (
                                  <div style={{ display: "flex", flexDirection: "column", gap: "4px" }}>
                                    <div style={{ display: "flex", flexWrap: "wrap", gap: "4px" }}>
                                      {emp.additional_locations.map((loc) => (
                                        <span
                                          key={loc.location_id}
                                          style={{
                                            background: "#f1f5f9",
                                            border: "1px solid #cbd5e1",
                                            color: "#334155",
                                            borderRadius: "4px",
                                            padding: "2px 6px",
                                            fontSize: "11.5px",
                                            fontWeight: 500,
                                          }}
                                        >
                                          {loc.location_name} ({loc.radius_meters}m)
                                        </span>
                                      ))}
                                    </div>
                                    <span style={{ fontSize: "11px", color: "var(--color-muted, #64748b)" }}>
                                      {addCount} additional {addCount === 1 ? "office" : "offices"}
                                    </span>
                                  </div>
                                ) : (
                                  <span style={{ fontSize: "12px", color: "#94a3b8" }}>— None</span>
                                )}
                              </td>
                              <td>
                                {(() => {
                                  const empMachines = biometricEnrollmentsList.filter(
                                    (e) => e.user_id === emp.employee_id && e.is_active && e.device_id
                                  );
                                  if (empMachines.length === 0) {
                                    return <span style={{ fontSize: "12px", color: "#94a3b8" }}>— None</span>;
                                  }
                                  return (
                                    <div style={{ display: "flex", flexWrap: "wrap", gap: "4px" }}>
                                      {empMachines.map((m) => (
                                        <span
                                          key={m.id}
                                          style={{
                                            background: "#eff6ff",
                                            border: "1px solid #bfdbfe",
                                            color: "#1e40af",
                                            borderRadius: "4px",
                                            padding: "2px 6px",
                                            fontSize: "11.5px",
                                            fontWeight: 600,
                                          }}
                                        >
                                          {m.device_name || "Machine"} ({m.device_user_id})
                                        </span>
                                      ))}
                                    </div>
                                  );
                                })()}
                              </td>
                              <td>
                                <span
                                  style={{
                                    display: "inline-block",
                                    padding: "2px 8px",
                                    borderRadius: "12px",
                                    fontSize: "12px",
                                    fontWeight: 700,
                                    background: emp.total_permitted_locations > 0 ? "#e0f2fe" : "#f1f5f9",
                                    color: emp.total_permitted_locations > 0 ? "#0369a1" : "#64748b",
                                  }}
                                >
                                  {emp.total_permitted_locations} {emp.total_permitted_locations === 1 ? "location" : "locations"}
                                </span>
                              </td>
                              <td>
                                <div style={{ display: "flex", gap: "6px", alignItems: "center" }}>
                                  {canManageLocationAssignments ? (
                                    <button
                                      type="button"
                                      className="btn btn-outline"
                                      style={{ fontSize: "12px", padding: "4px 10px" }}
                                      onClick={() => handleOpenAssignModal(emp)}
                                    >
                                      Assign / Edit
                                    </button>
                                  ) : (
                                    <button
                                      type="button"
                                      className="btn btn-outline"
                                      style={{ fontSize: "12px", padding: "4px 10px", opacity: 0.7 }}
                                      onClick={() => handleOpenAssignModal(emp)}
                                      title="View details"
                                    >
                                      View
                                    </button>
                                  )}
                                  <button
                                    type="button"
                                    className="btn btn-outline"
                                    style={{ fontSize: "12px", padding: "4px 8px" }}
                                    onClick={() => handleOpenHistoryModal(emp)}
                                    title="View audit history"
                                  >
                                    History
                                  </button>
                                </div>
                              </td>
                            </tr>
                          );
                        })}
                      </tbody>
                    </table>
                  </div>
                )}
              </div>
            </div>
          </div>
        )}

        {/* ================================================================= */}

        {/* MODAL 1: ADD / EDIT LEAVE TYPE                                    */}
        {/* ================================================================= */}
        {leaveModalOpen && (
          <div className="hrms-modal-backdrop" onClick={() => setLeaveModalOpen(false)}>
            <div className="hrms-modal-card" onClick={(e) => e.stopPropagation()}>
              <div className="hrms-modal-header">
                <h3>{editingLeave ? "Edit Leave Type" : "Add Leave Type"}</h3>
                <button
                  type="button"
                  className="hrms-modal-close-btn"
                  onClick={() => setLeaveModalOpen(false)}
                >
                  ✕
                </button>
              </div>

              <form onSubmit={handleSaveLeave} className="hrms-modal-form">
                <div className="hrms-modal-body" style={{ maxHeight: "72vh", overflowY: "auto", paddingRight: 8 }}>
                  {/* Section 1: Basic Information */}
                  <div style={{ marginBottom: 16 }}>
                    <h4 style={{ margin: "0 0 10px 0", fontSize: 13, fontWeight: 700, color: "var(--color-primary, #0284c7)", textTransform: "uppercase", letterSpacing: "0.5px" }}>
                      Basic Information
                    </h4>
                    <div className="hrms-form-row">
                      <div className="hrms-form-group" style={{ flex: 2 }}>
                        <label>Leave Name *</label>
                        <input
                          type="text"
                          required
                          placeholder="e.g. Casual Leave, Sick Leave, Earned Leave"
                          value={leaveForm.name}
                          onChange={(e) => setLeaveForm({ ...leaveForm, name: e.target.value })}
                        />
                      </div>
                      <div className="hrms-form-group" style={{ flex: 1 }}>
                        <label>Leave Code</label>
                        <input
                          type="text"
                          placeholder="e.g. CL, SL, EL"
                          value={leaveForm.code}
                          onChange={(e) => setLeaveForm({ ...leaveForm, code: e.target.value })}
                        />
                      </div>
                    </div>

                    <div className="hrms-form-row">
                      <div className="hrms-form-group">
                        <label>Category</label>
                        <select
                          value={leaveForm.leave_type}
                          onChange={(e) => setLeaveForm({ ...leaveForm, leave_type: e.target.value })}
                        >
                          <option value="REGULAR">Regular</option>
                          <option value="MEDICAL">Medical / Sick</option>
                          <option value="EARNED">Earned / Privilege</option>
                          <option value="SPECIAL">Special / Maternity</option>
                        </select>
                      </div>
                      <div className="hrms-form-group">
                        <label>Compensation</label>
                        <select
                          value={leaveForm.is_paid ? "paid" : "unpaid"}
                          onChange={(e) => setLeaveForm({ ...leaveForm, is_paid: e.target.value === "paid" })}
                        >
                          <option value="paid">Paid Leave</option>
                          <option value="unpaid">Unpaid Leave</option>
                        </select>
                      </div>
                    </div>

                    <div className="hrms-form-group">
                      <label>Description</label>
                      <textarea
                        rows={2}
                        placeholder="Purpose, policy context, or notes for employees..."
                        value={leaveForm.description}
                        onChange={(e) => setLeaveForm({ ...leaveForm, description: e.target.value })}
                      />
                    </div>
                  </div>

                  {/* Section 2: Entitlement & Accrual */}
                  <div style={{ marginBottom: 16, borderTop: "1px solid var(--color-border, #e2e8f0)", paddingTop: 14 }}>
                    <h4 style={{ margin: "0 0 10px 0", fontSize: 13, fontWeight: 700, color: "var(--color-primary, #0284c7)", textTransform: "uppercase", letterSpacing: "0.5px" }}>
                      Entitlement & Accrual
                    </h4>
                    <div className="hrms-form-row">
                      <div className="hrms-form-group">
                        <label>Annual Quota (Days) *</label>
                        <input
                          type="number"
                          min="0"
                          step="0.5"
                          required
                          value={leaveForm.annual_balance}
                          onChange={(e) =>
                            setLeaveForm({ ...leaveForm, annual_balance: Number(e.target.value) })
                          }
                        />
                      </div>
                      <div className="hrms-form-group">
                        <label>Monthly Accrual Amount (Days/mo)</label>
                        <input
                          type="number"
                          min="0"
                          step="0.25"
                          disabled={!leaveForm.monthly_accrual}
                          value={leaveForm.accrual_amount}
                          onChange={(e) =>
                            setLeaveForm({ ...leaveForm, accrual_amount: Number(e.target.value) })
                          }
                        />
                      </div>
                    </div>
                    <label style={{ display: "flex", alignItems: "center", gap: "8px", cursor: "pointer", marginBottom: 6 }}>
                      <input
                        type="checkbox"
                        checked={leaveForm.monthly_accrual}
                        onChange={(e) => setLeaveForm({ ...leaveForm, monthly_accrual: e.target.checked })}
                        style={{ width: "16px", height: "16px" }}
                      />
                      <span style={{ fontSize: "13px", fontWeight: 500 }}>
                        Enable Monthly Accrual (Distribute quota monthly rather than lump-sum)
                      </span>
                    </label>
                  </div>

                  {/* Section 3: Rules & Policy Constraints */}
                  <div style={{ marginBottom: 16, borderTop: "1px solid var(--color-border, #e2e8f0)", paddingTop: 14 }}>
                    <h4 style={{ margin: "0 0 10px 0", fontSize: 13, fontWeight: 700, color: "var(--color-primary, #0284c7)", textTransform: "uppercase", letterSpacing: "0.5px" }}>
                      Rules & Application Constraints
                    </h4>
                    <div className="hrms-form-row">
                      <div className="hrms-form-group">
                        <label>Maximum Consecutive Days *</label>
                        <input
                          type="number"
                          min="1"
                          required
                          placeholder="e.g. 3, 5, 15, 30"
                          value={leaveForm.max_consecutive_days}
                          onChange={(e) =>
                            setLeaveForm({ ...leaveForm, max_consecutive_days: Number(e.target.value) })
                          }
                        />
                        <span style={{ fontSize: 11, color: "var(--color-muted)" }}>Fully configurable limit per leave type</span>
                      </div>
                      <div className="hrms-form-group">
                        <label>Minimum Notice Days</label>
                        <input
                          type="number"
                          min="0"
                          value={leaveForm.min_notice_days}
                          onChange={(e) =>
                            setLeaveForm({ ...leaveForm, min_notice_days: Number(e.target.value) })
                          }
                        />
                        <span style={{ fontSize: 11, color: "var(--color-muted)" }}>Days before leave start date</span>
                      </div>
                    </div>

                    <div style={{ display: "grid", gridTemplateColumns: "1fr 1fr", gap: 10, marginTop: 8 }}>
                      <label style={{ display: "flex", alignItems: "center", gap: "8px", cursor: "pointer" }}>
                        <input
                          type="checkbox"
                          checked={leaveForm.allow_half_day}
                          onChange={(e) => setLeaveForm({ ...leaveForm, allow_half_day: e.target.checked })}
                          style={{ width: "16px", height: "16px" }}
                        />
                        <span style={{ fontSize: "13px" }}>Allow Half Day</span>
                      </label>
                      <label style={{ display: "flex", alignItems: "center", gap: "8px", cursor: "pointer" }}>
                        <input
                          type="checkbox"
                          checked={leaveForm.allow_backdated}
                          onChange={(e) => setLeaveForm({ ...leaveForm, allow_backdated: e.target.checked })}
                          style={{ width: "16px", height: "16px" }}
                        />
                        <span style={{ fontSize: "13px" }}>Allow Backdated Leave</span>
                      </label>
                      <label style={{ display: "flex", alignItems: "center", gap: "8px", cursor: "pointer" }}>
                        <input
                          type="checkbox"
                          checked={leaveForm.require_attachment}
                          onChange={(e) => setLeaveForm({ ...leaveForm, require_attachment: e.target.checked })}
                          style={{ width: "16px", height: "16px" }}
                        />
                        <span style={{ fontSize: "13px" }}>Require Attachment / Proof</span>
                      </label>
                    </div>
                  </div>

                  {/* Section 4: Carry Forward */}
                  <div style={{ marginBottom: 16, borderTop: "1px solid var(--color-border, #e2e8f0)", paddingTop: 14 }}>
                    <h4 style={{ margin: "0 0 10px 0", fontSize: 13, fontWeight: 700, color: "var(--color-primary, #0284c7)", textTransform: "uppercase", letterSpacing: "0.5px" }}>
                      Carry Forward
                    </h4>
                    <div className="hrms-form-row" style={{ alignItems: "center" }}>
                      <div className="hrms-form-group">
                        <label style={{ display: "flex", alignItems: "center", gap: "8px", cursor: "pointer" }}>
                          <input
                            type="checkbox"
                            checked={leaveForm.carry_forward_allowed}
                            onChange={(e) => setLeaveForm({ ...leaveForm, carry_forward_allowed: e.target.checked })}
                            style={{ width: "16px", height: "16px" }}
                          />
                          <span style={{ fontSize: "13px", fontWeight: 600 }}>Allow Carry Forward to Next Year</span>
                        </label>
                      </div>
                      <div className="hrms-form-group">
                        <label>Max Carry Forward Days</label>
                        <input
                          type="number"
                          min="0"
                          disabled={!leaveForm.carry_forward_allowed}
                          value={leaveForm.carry_forward_days}
                          onChange={(e) =>
                            setLeaveForm({ ...leaveForm, carry_forward_days: Number(e.target.value) })
                          }
                        />
                      </div>
                    </div>
                  </div>

                  {/* Section 5: Attendance-Based Extra Leave Accrual (Requirement 8) */}
                  <div style={{ marginBottom: 16, borderTop: "1px solid var(--color-border, #e2e8f0)", paddingTop: 14, background: "#f8fafc", padding: "12px 14px", borderRadius: 8 }}>
                    <div style={{ display: "flex", justifyContent: "space-between", alignItems: "center", marginBottom: 8 }}>
                      <h4 style={{ margin: 0, fontSize: 13, fontWeight: 700, color: "#0369a1", textTransform: "uppercase", letterSpacing: "0.5px" }}>
                        Attendance-Based Extra Leave Accrual
                      </h4>
                      <label style={{ display: "flex", alignItems: "center", gap: "6px", cursor: "pointer" }}>
                        <input
                          type="checkbox"
                          checked={leaveForm.attendance_based_accrual}
                          onChange={(e) => setLeaveForm({ ...leaveForm, attendance_based_accrual: e.target.checked })}
                          style={{ width: "16px", height: "16px" }}
                        />
                        <span style={{ fontSize: "12px", fontWeight: 700, color: leaveForm.attendance_based_accrual ? "#059669" : "var(--color-muted)" }}>
                          {leaveForm.attendance_based_accrual ? "ENABLED" : "DISABLED"}
                        </span>
                      </label>
                    </div>
                    {leaveForm.attendance_based_accrual && (
                      <div style={{ display: "grid", gridTemplateColumns: "1fr 1fr 1fr", gap: 10, marginTop: 8 }}>
                        <div className="hrms-form-group">
                          <label style={{ fontSize: 11 }}>Eligibility Condition</label>
                          <input
                            type="text"
                            placeholder="Full Month Present"
                            value={leaveForm.attendance_based_condition}
                            onChange={(e) => setLeaveForm({ ...leaveForm, attendance_based_condition: e.target.value })}
                          />
                        </div>
                        <div className="hrms-form-group">
                          <label style={{ fontSize: 11 }}>Reward (Days)</label>
                          <input
                            type="number"
                            min="0.5"
                            step="0.5"
                            value={leaveForm.attendance_based_reward}
                            onChange={(e) => setLeaveForm({ ...leaveForm, attendance_based_reward: Number(e.target.value) })}
                          />
                        </div>
                        <div className="hrms-form-group">
                          <label style={{ fontSize: 11 }}>Applicable Departments</label>
                          <input
                            type="text"
                            placeholder="All Departments or Technical, Operations"
                            value={leaveForm.attendance_based_departments}
                            onChange={(e) => setLeaveForm({ ...leaveForm, attendance_based_departments: e.target.value })}
                          />
                        </div>
                      </div>
                    )}
                  </div>

                  {/* Section 6: Status */}
                  <div className="hrms-form-group" style={{ borderTop: "1px solid var(--color-border, #e2e8f0)", paddingTop: 14 }}>
                    <label>Status</label>
                    <select
                      value={leaveForm.is_active ? "active" : "inactive"}
                      onChange={(e) =>
                        setLeaveForm({ ...leaveForm, is_active: e.target.value === "active" })
                      }
                    >
                      <option value="active">Active</option>
                      <option value="inactive">Inactive</option>
                    </select>
                  </div>
                </div>

                <div className="hrms-modal-footer">
                  <button type="button" className="btn btn-secondary" onClick={() => setLeaveModalOpen(false)}>
                    Cancel
                  </button>
                  <button type="submit" className="btn btn-primary">
                    {editingLeave ? "Save Changes" : "Create Leave Type"}
                  </button>
                </div>
              </form>
            </div>
          </div>
        )}

        {/* ================================================================= */}
        {/* MODAL 2: ADD / EDIT EXPENSE CATEGORY                              */}
        {/* ================================================================= */}
        {categoryModalOpen && (
          <div className="hrms-modal-backdrop" onClick={() => setCategoryModalOpen(false)}>
            <div className="hrms-modal-card" onClick={(e) => e.stopPropagation()}>
              <div className="hrms-modal-header">
                <h3>{editingCategory ? "Edit Expense Category" : "Add Expense Category"}</h3>
                <button
                  type="button"
                  className="hrms-modal-close-btn"
                  onClick={() => setCategoryModalOpen(false)}
                >
                  ✕
                </button>
              </div>

              <form onSubmit={handleSaveCategory} className="hrms-modal-form">
                <div className="hrms-modal-body">
                  <div className="hrms-form-group">
                    <label>Category Name *</label>
                    <input
                      type="text"
                      required
                      placeholder="e.g. Travel, Meals, Fuel, Lodging"
                      value={categoryForm.name}
                      onChange={(e) => setCategoryForm({ ...categoryForm, name: e.target.value })}
                    />
                  </div>

                  <div className="hrms-form-row">
                    <div className="hrms-form-group">
                      <label>Category Code</label>
                      <input
                        type="text"
                        placeholder="e.g. TRV, MLS"
                        value={categoryForm.code}
                        onChange={(e) => setCategoryForm({ ...categoryForm, code: e.target.value })}
                      />
                    </div>

                    <div className="hrms-form-group">
                      <label>Status</label>
                      <select
                        value={categoryForm.is_active ? "active" : "inactive"}
                        onChange={(e) =>
                          setCategoryForm({ ...categoryForm, is_active: e.target.value === "active" })
                        }
                      >
                        <option value="active">Active</option>
                        <option value="inactive">Inactive</option>
                      </select>
                    </div>
                  </div>

                  <div className="hrms-form-group">
                    <label>Description</label>
                    <textarea
                      rows={3}
                      placeholder="Explain what expenses qualify under this category..."
                      value={categoryForm.description}
                      onChange={(e) => setCategoryForm({ ...categoryForm, description: e.target.value })}
                    />
                  </div>
                </div>

                <div className="hrms-modal-footer">
                  <button type="button" className="btn btn-secondary" onClick={() => setCategoryModalOpen(false)}>
                    Cancel
                  </button>
                  <button type="submit" className="btn btn-primary">
                    {editingCategory ? "Save Changes" : "Create Category"}
                  </button>
                </div>
              </form>
            </div>
          </div>
        )}

        {/* ================================================================= */}
        {/* MODAL 3: ADD / EDIT OFFICE (GEO FENCING)                          */}
        {/* ================================================================= */}
        {officeModalOpen && (
          <div className="hrms-modal-backdrop" onClick={() => setOfficeModalOpen(false)}>
            <div className="hrms-modal-card hrms-office-modal" onClick={(e) => e.stopPropagation()}>
              <div className="hrms-modal-header">
                <h3>{editingOffice ? "Edit Office Location" : "Add Office Location"}</h3>
                <button
                  type="button"
                  className="hrms-modal-close-btn"
                  onClick={() => {
                    setOfficeModalOpen(false);
                    googleMapInstanceRef.current = null;
                    markerInstanceRef.current = null;
                    circleInstanceRef.current = null;
                  }}
                >
                  ✕
                </button>
              </div>

              <form onSubmit={handleSaveOffice} className="hrms-modal-form">
                <div className="hrms-modal-body">
                  <div className="hrms-form-row">
                    <div className="hrms-form-group">
                      <label>Office Name *</label>
                      <input
                        type="text"
                        required
                        placeholder="e.g. Inhyma Thane Office, Pune Branch"
                        value={officeForm.name}
                        onChange={(e) => setOfficeForm({ ...officeForm, name: e.target.value })}
                      />
                    </div>

                    <div className="hrms-form-group">
                      <label>Status</label>
                      <select
                        value={officeForm.is_active ? "active" : "inactive"}
                        onChange={(e) =>
                          setOfficeForm({ ...officeForm, is_active: e.target.value === "active" })
                        }
                      >
                        <option value="active">Active (Available for Attendance)</option>
                        <option value="inactive">Inactive</option>
                      </select>
                    </div>
                  </div>

                  {/* Address Search via Google Places */}
                  <div className="hrms-form-group">
                    <label>Search Address (Google Maps Places)</label>
                    <div className="hrms-autocomplete-container">
                      <input
                        type="text"
                        placeholder="Search street, building, or landmark..."
                        value={searchQuery}
                        onChange={(e) => setSearchQuery(e.target.value)}
                      />
                      {searchQuery && (
                        <button
                          type="button"
                          style={{
                            position: "absolute",
                            right: searchingPlaces ? "90px" : "12px",
                            top: "50%",
                            transform: "translateY(-50%)",
                            background: "transparent",
                            border: "none",
                            color: "var(--color-muted)",
                            cursor: "pointer",
                            fontSize: "14px",
                            padding: "4px",
                          }}
                          onClick={() => {
                            setSearchQuery("");
                            setPredictions([]);
                          }}
                          title="Clear search"
                        >
                          ✕
                        </button>
                      )}
                      {searchingPlaces && (
                        <div
                          style={{
                            position: "absolute",
                            right: "12px",
                            top: "50%",
                            transform: "translateY(-50%)",
                            fontSize: "12px",
                            color: "var(--color-muted)",
                          }}
                        >
                          Searching...
                        </div>
                      )}
                      {predictions.length > 0 && (
                        <div className="hrms-suggestions-dropdown">
                          {predictions.map((p) => {
                            const mainText = p.structured_formatting?.main_text || p.description;
                            const subText = p.structured_formatting?.secondary_text || "";
                            return (
                              <div
                                key={p.place_id}
                                className="hrms-suggestion-item"
                                onClick={() => handleSelectPrediction(p)}
                              >
                                <IconPin />
                                <div style={{ display: "flex", flexDirection: "column", overflow: "hidden" }}>
                                  <span className="hrms-suggestion-main">{mainText}</span>
                                  {subText && <span className="hrms-suggestion-sub">{subText}</span>}
                                </div>
                              </div>
                            );
                          })}
                        </div>
                      )}
                    </div>
                  </div>

                  {/* Google Map Container with Draggable Marker & Live Circle & Skeleton */}
                  <div className="hrms-form-group">
                    <label style={{ display: "flex", justifyContent: "space-between", alignItems: "center" }}>
                      <span>Interactive Geofence Map</span>
                      <span style={{ fontSize: "12px", color: "var(--color-muted)" }}>
                        Drag marker to refine exact office center
                      </span>
                    </label>
                    <div className="hrms-map-wrapper">
                      {loadingMapSdk && (
                        <div className="hrms-map-skeleton">
                          <div className="hrms-map-skeleton-icon">
                            <IconPin />
                          </div>
                          <div style={{ fontWeight: 600, fontSize: "13.5px", color: "var(--color-text)" }}>
                            Connecting to Google Maps Platform...
                          </div>
                          <div style={{ fontSize: "12px", color: "var(--color-muted)" }}>
                            Loading interactive geofence canvas
                          </div>
                        </div>
                      )}
                      {mapSdkError && (
                        <div
                          className="hrms-map-skeleton"
                          role="alert"
                          style={{ background: "#fff1f2", color: "#991b1b" }}
                        >
                          <div style={{ fontWeight: 600, fontSize: "13.5px" }}>
                            Google Maps Unavailable
                          </div>
                          <div style={{ fontSize: "12px", color: "#64748b", padding: "0 16px", textAlign: "center" }}>
                            {mapSdkError}
                          </div>
                        </div>
                      )}
                      <div ref={mapCanvasRef} className="hrms-map-canvas" />
                    </div>
                  </div>

                  {/* Radius Selection Buttons */}
                  <div className="hrms-form-group">
                    <label>
                      Geofence Radius: <strong>{officeForm.radius_meters} meters</strong>
                    </label>
                    <div className="hrms-radius-buttons-group">
                      {RADIUS_OPTIONS.map((r) => (
                        <button
                          key={r}
                          type="button"
                          className={`hrms-radius-btn ${officeForm.radius_meters === r ? "active" : ""}`}
                          onClick={() => handleRadiusChange(r)}
                        >
                          {r}m
                        </button>
                      ))}
                    </div>
                  </div>

                  {/* Physical Address Text */}
                  <div className="hrms-form-group">
                    <label>Physical Address *</label>
                    <textarea
                      rows={2}
                      required
                      placeholder="Full physical address..."
                      value={officeForm.address}
                      onChange={(e) => setOfficeForm({ ...officeForm, address: e.target.value })}
                    />
                  </div>

                  {/* Coordinates Preview (Latitude / Longitude) */}
                  <div className="hrms-coords-preview">
                    <div>
                      Lat: <strong>{officeForm.latitude.toFixed(6)}</strong>
                    </div>
                    <div>
                      Lng: <strong>{officeForm.longitude.toFixed(6)}</strong>
                    </div>
                  </div>

                  {/* Location-Based Eligible HRMS Modules */}
                  <div className="hrms-form-group" style={{ marginTop: 10 }}>
                    <label style={{ display: "flex", alignItems: "center", justifyContent: "space-between", gap: 8 }}>
                      <span>Eligible HRMS Modules at This Location</span>
                      <label style={{ fontSize: 12, fontWeight: 500, display: "inline-flex", alignItems: "center", gap: 5, cursor: "pointer" }}>
                        <input
                          type="checkbox"
                          checked={officeForm.allowed_hrms_modules === null}
                          onChange={(e) =>
                            setOfficeForm((prev) => ({
                              ...prev,
                              allowed_hrms_modules: e.target.checked
                                ? null
                                : ["attendance", "leave", "expenses", "payroll"],
                            }))
                          }
                        />
                        Use Default (No Location Restriction)
                      </label>
                    </label>
                    {officeForm.allowed_hrms_modules !== null && (
                      <div style={{ display: "flex", flexWrap: "wrap", gap: 8, marginTop: 6 }}>
                        {[
                          { key: "attendance", label: "Attendance" },
                          { key: "leave", label: "Leave" },
                          { key: "expenses", label: "Expenses" },
                          { key: "payroll", label: "Payroll" },
                          { key: "site_visits", label: "Site Visit" },
                          { key: "assets", label: "Assets" },
                          { key: "setup", label: "Setup" },
                        ].map((m) => {
                          const selected = officeForm.allowed_hrms_modules?.includes(m.key) ?? false;
                          return (
                            <label
                              key={m.key}
                              style={{
                                display: "inline-flex",
                                alignItems: "center",
                                gap: 5,
                                fontSize: 12,
                                padding: "4px 8px",
                                borderRadius: 6,
                                border: selected ? "1px solid #2563eb" : "1px solid #cbd5e1",
                                background: selected ? "#eff6ff" : "#ffffff",
                                cursor: "pointer",
                              }}
                            >
                              <input
                                type="checkbox"
                                checked={selected}
                                onChange={(e) => {
                                  const curr = new Set(officeForm.allowed_hrms_modules || []);
                                  if (e.target.checked) curr.add(m.key);
                                  else curr.delete(m.key);
                                  setOfficeForm((prev) => ({
                                    ...prev,
                                    allowed_hrms_modules: Array.from(curr),
                                  }));
                                }}
                              />
                              {m.label}
                            </label>
                          );
                        })}
                      </div>
                    )}
                  </div>

                  {/* Part 5 — Verified Summary Card inside Modal */}
                  {officeForm.address && officeForm.latitude && officeForm.longitude && (
                    <div className="hrms-summary-card">
                      <div className="hrms-summary-header">
                        <div className="hrms-summary-title">
                          <IconPin />
                          <span>{officeForm.name.trim() || "Target Location Preview"}</span>
                        </div>
                        <span className="hrms-verified-badge">
                          ✓ GPS Verified
                        </span>
                      </div>
                      <div className="hrms-summary-address">
                        {officeForm.address}
                      </div>
                      <div className="hrms-summary-meta">
                        <div className="hrms-summary-coords">
                          Lat: {officeForm.latitude.toFixed(6)}, Lng: {officeForm.longitude.toFixed(6)}
                        </div>
                        <div className="hrms-summary-radius">
                          Radius: <strong>{officeForm.radius_meters}m</strong>
                        </div>
                        <a
                          href={`https://www.google.com/maps/search/?api=1&query=${officeForm.latitude},${officeForm.longitude}`}
                          target="_blank"
                          rel="noopener noreferrer"
                          className="hrms-summary-link"
                        >
                          View on Google Maps ↗
                        </a>
                      </div>
                    </div>
                  )}
                </div>

                <div className="hrms-modal-footer">
                  <button
                    type="button"
                    className="btn btn-secondary"
                    onClick={() => {
                      setOfficeModalOpen(false);
                      googleMapInstanceRef.current = null;
                      markerInstanceRef.current = null;
                      circleInstanceRef.current = null;
                    }}
                  >
                    Cancel
                  </button>
                  <button type="submit" className="btn btn-primary">
                    {editingOffice ? "Save Changes" : "Save Office"}
                  </button>
                </div>
              </form>
            </div>
          </div>
        )}
        {/* ================================================================= */}
        {/* MODAL: ASSIGN / EDIT EMPLOYEE LOCATIONS                           */}
        {/* ================================================================= */}
        {assignModalOpen && selectedEmpLocation && (
          <div className="hrms-modal-backdrop" onClick={() => setAssignModalOpen(false)}>
            <div className="hrms-modal-card" style={{ maxWidth: "600px" }} onClick={(e) => e.stopPropagation()}>
              <div className="hrms-modal-header">
                <div>
                  <h3 style={{ margin: 0, fontSize: "16px" }}>
                    {canManageLocationAssignments
                      ? "Manage Office Locations & Biometric Machines"
                      : "View Office Locations & Biometric Machines"}
                  </h3>
                  <div style={{ fontSize: "12px", color: "var(--color-muted, #64748b)", marginTop: "2px" }}>
                    {selectedEmpLocation.employee_name} ({selectedEmpLocation.employee_code || selectedEmpLocation.employee_id}) • {selectedEmpLocation.department || "General"}
                  </div>
                </div>
                <button
                  type="button"
                  className="hrms-modal-close-btn"
                  onClick={() => setAssignModalOpen(false)}
                >
                  ✕
                </button>
              </div>

              <form onSubmit={handleSaveAssignments} className="hrms-modal-form">
                <div className="hrms-modal-body" style={{ maxHeight: "72vh", overflowY: "auto", padding: "20px" }}>
                  {assignModalError && (
                    <div style={{ background: "#fee2e2", border: "1px solid #fca5a5", color: "#b91c1c", padding: "10px 14px", borderRadius: "6px", fontSize: "13px", marginBottom: "16px" }}>
                      {assignModalError}
                    </div>
                  )}

                  {/* Section 1: Primary Location */}
                  <div style={{ marginBottom: "20px" }}>
                    <label style={{ display: "block", fontWeight: 700, fontSize: "13px", color: "#1e293b", marginBottom: "6px" }}>
                      Primary Office Location *
                    </label>
                    <div style={{ fontSize: "12px", color: "#64748b", marginBottom: "8px" }}>
                      Every employee must have exactly one primary office location. This serves as their main work site and default geofence reference.
                    </div>
                    <select
                      className="form-control"
                      id="primary-office-select"
                      aria-label="Primary Office Location"
                      value={assignPrimaryId}
                      onChange={(e) => {
                        const newPrimary = e.target.value;
                        const oldPrimary = assignPrimaryId;
                        setAssignPrimaryId(newPrimary);
                        // Changing the primary location preserves other additional assignments wherever valid
                        setAssignAdditionalIds((prev) => {
                          let updated = prev.filter((id) => id !== newPrimary);
                          if (oldPrimary && oldPrimary !== newPrimary && !updated.includes(oldPrimary)) {
                            updated = [...updated, oldPrimary];
                          }
                          return updated;
                        });
                      }}
                      disabled={!canManageLocationAssignments || isSavingAssignments}
                      required
                      style={{ fontWeight: 600 }}
                    >
                      <option value="">-- Select Primary Office --</option>
                      {locations
                        .filter((l) => l.is_active)
                        .map((loc) => (
                          <option key={loc.id} value={loc.id}>
                            {loc.name} ({loc.location_type || "Office"}){loc.address ? ` — ${loc.address.slice(0, 45)}...` : ""} [Radius: {loc.radius_meters}m]
                          </option>
                        ))}
                    </select>
                  </div>

                  {/* Section 2: Additional Permitted Locations */}
                  <div style={{ marginBottom: "20px" }}>
                    <div style={{ display: "flex", justifyContent: "space-between", alignItems: "baseline", marginBottom: "6px" }}>
                      <label style={{ fontWeight: 700, fontSize: "13px", color: "#1e293b" }}>
                        Additional Permitted Locations
                      </label>
                      {assignAdditionalIds.length > 0 && canManageLocationAssignments && (
                        <button
                          type="button"
                          style={{ background: "none", border: "none", color: "#0284c7", fontSize: "12px", cursor: "pointer", fontWeight: 600 }}
                          onClick={() => setAssignAdditionalIds([])}
                          disabled={isSavingAssignments}
                        >
                          Clear all additional
                        </button>
                      )}
                    </div>
                    <div style={{ fontSize: "12px", color: "#64748b", marginBottom: "10px" }}>
                      Select zero or more branch offices where this employee is authorized to punch in and punch out.
                    </div>

                    {/* Part 3: Explicit Add Location interaction */}
                    {canManageLocationAssignments && (
                      <div style={{ display: "flex", gap: "8px", alignItems: "center", marginBottom: "12px" }}>
                        <select
                          className="form-control"
                          id="add-permitted-location-select"
                          aria-label="Add another permitted location"
                          value={locationToAddId}
                          onChange={(e) => setLocationToAddId(e.target.value)}
                          disabled={isSavingAssignments}
                          style={{ flex: 1, fontSize: "13px" }}
                        >
                          <option value="">-- Select an office location to add --</option>
                          {locations
                            .filter((l) => l.is_active && l.id !== assignPrimaryId && !assignAdditionalIds.includes(l.id))
                            .map((loc) => (
                              <option key={loc.id} value={loc.id}>
                                + {loc.name} ({loc.location_type || "Office"}) — Radius: {loc.radius_meters}m
                              </option>
                            ))}
                        </select>
                        <button
                          type="button"
                          className="btn btn-outline"
                          style={{ whiteSpace: "nowrap", padding: "6px 14px", fontWeight: 600, fontSize: "12.5px" }}
                          disabled={!locationToAddId || isSavingAssignments}
                          onClick={() => {
                            if (locationToAddId && !assignAdditionalIds.includes(locationToAddId)) {
                              setAssignAdditionalIds((prev) => [...prev, locationToAddId]);
                              setLocationToAddId("");
                            }
                          }}
                        >
                          + Add Location
                        </button>
                      </div>
                    )}

                    {locations.filter((l) => l.is_active && l.id !== assignPrimaryId).length === 0 ? (
                      <div style={{ background: "#f8fafc", border: "1px dashed #cbd5e1", padding: "16px", borderRadius: "6px", fontSize: "12.5px", color: "#64748b", textAlign: "center" }}>
                        {assignPrimaryId
                          ? "No other active office locations available in your authorized company scope."
                          : "Please select a primary office first to see available additional locations."}
                      </div>
                    ) : (
                      <div style={{ display: "flex", flexDirection: "column", gap: "8px", maxHeight: "200px", overflowY: "auto", border: "1px solid #e2e8f0", borderRadius: "6px", padding: "10px", background: "#ffffff" }}>
                        {locations
                          .filter((l) => l.is_active && l.id !== assignPrimaryId)
                          .map((loc) => {
                            const isChecked = assignAdditionalIds.includes(loc.id);
                            return (
                              <label
                                key={loc.id}
                                style={{
                                  display: "flex",
                                  alignItems: "flex-start",
                                  gap: "10px",
                                  padding: "8px 10px",
                                  borderRadius: "6px",
                                  background: isChecked ? "#f0fdf4" : "#f8fafc",
                                  border: `1px solid ${isChecked ? "#bbf7d0" : "#e2e8f0"}`,
                                  cursor: canManageLocationAssignments ? "pointer" : "default",
                                  transition: "all 0.15s ease",
                                }}
                              >
                                <input
                                  type="checkbox"
                                  checked={isChecked}
                                  disabled={!canManageLocationAssignments || isSavingAssignments}
                                  onChange={(e) => {
                                    if (e.target.checked) {
                                      setAssignAdditionalIds((prev) => [...prev, loc.id]);
                                    } else {
                                      setAssignAdditionalIds((prev) => prev.filter((id) => id !== loc.id));
                                    }
                                  }}
                                  style={{ width: "16px", height: "16px", marginTop: "2px" }}
                                />
                                <div style={{ flex: 1 }}>
                                  <div style={{ display: "flex", alignItems: "center", gap: "6px", flexWrap: "wrap" }}>
                                    <span style={{ fontWeight: 700, fontSize: "13px", color: "#0f172a" }}>
                                      {loc.name}
                                    </span>
                                    <span style={{ background: "#e2e8f0", color: "#334155", fontSize: "11px", fontWeight: 600, padding: "1px 6px", borderRadius: "4px" }}>
                                      {loc.location_type || "BRANCH"}
                                    </span>
                                    <span style={{ background: "#e0f2fe", color: "#0369a1", fontSize: "11px", fontWeight: 600, padding: "1px 6px", borderRadius: "4px" }}>
                                      Radius: {loc.radius_meters}m
                                    </span>
                                    {isChecked && (
                                      <span style={{ color: "#16a34a", fontSize: "11.5px", fontWeight: 700, marginLeft: "auto" }}>
                                        ✓ Permitted
                                      </span>
                                    )}
                                  </div>
                                  {loc.address && (
                                    <div style={{ fontSize: "11.5px", color: "#64748b", marginTop: "2px", lineHeight: "1.4" }}>
                                      {loc.address}
                                    </div>
                                  )}
                                </div>
                              </label>
                            );
                          })}
                      </div>
                    )}
                  </div>

                  {/* Section 3: Assigned Biometric Machines (Punch via Machine OR GPS) */}
                  <div style={{ marginBottom: "20px" }}>
                    <div style={{ display: "flex", justifyContent: "space-between", alignItems: "baseline", marginBottom: "6px" }}>
                      <label style={{ fontWeight: 700, fontSize: "13px", color: "#1e293b" }}>
                        Assigned Biometric Machines (Optional)
                      </label>
                      {assignDeviceIds.length > 0 && canManageLocationAssignments && (
                        <button
                          type="button"
                          style={{ background: "none", border: "none", color: "#0284c7", fontSize: "12px", cursor: "pointer", fontWeight: 600 }}
                          onClick={() => setAssignDeviceIds([])}
                          disabled={isSavingAssignments}
                        >
                          Clear machines
                        </button>
                      )}
                    </div>
                    <div style={{ fontSize: "12px", color: "#64748b", marginBottom: "10px" }}>
                      Assign one or more biometric/door machines. Employees can punch IN/OUT using any assigned machine OR any permitted GPS office location above.
                    </div>
                    {biometricDevicesList.filter((d) => d.is_active).length === 0 ? (
                      <div style={{ background: "#f8fafc", border: "1px dashed #cbd5e1", padding: "12px", borderRadius: "6px", fontSize: "12.5px", color: "#64748b", textAlign: "center" }}>
                        No active biometric machines configured yet. Add one in the <strong>Biometric Machines</strong> tab first.
                      </div>
                    ) : (
                      <>
                        <div style={{ display: "grid", gridTemplateColumns: "1fr 1fr", gap: "10px", marginBottom: "10px" }}>
                          <div>
                            <label style={{ fontSize: "11.5px", fontWeight: 600, color: "#475569", display: "block", marginBottom: "3px" }}>
                              Machine User ID / PIN
                            </label>
                            <input
                              type="text"
                              className="form-control"
                              placeholder={selectedEmpLocation.employee_code || "Auto-assigned"}
                              value={assignDevicePin}
                              onChange={(e) => setAssignDevicePin(e.target.value)}
                              disabled={!canManageLocationAssignments || isSavingAssignments}
                            />
                          </div>
                          <div>
                            <label style={{ fontSize: "11.5px", fontWeight: 600, color: "#475569", display: "block", marginBottom: "3px" }}>
                              RFID Card No (Optional)
                            </label>
                            <input
                              type="text"
                              className="form-control"
                              placeholder="e.g. 00123456"
                              value={assignRfidCard}
                              onChange={(e) => setAssignRfidCard(e.target.value)}
                              disabled={!canManageLocationAssignments || isSavingAssignments}
                            />
                          </div>
                        </div>
                        <div style={{ display: "flex", flexDirection: "column", gap: "8px", maxHeight: "180px", overflowY: "auto", border: "1px solid #e2e8f0", borderRadius: "6px", padding: "10px", background: "#ffffff" }}>
                          {biometricDevicesList
                            .filter((d) => d.is_active)
                            .map((dev) => {
                              const isChecked = assignDeviceIds.includes(dev.id);
                              return (
                                <label
                                  key={dev.id}
                                  style={{
                                    display: "flex",
                                    alignItems: "center",
                                    gap: "10px",
                                    padding: "8px 10px",
                                    borderRadius: "6px",
                                    background: isChecked ? "#eff6ff" : "#f8fafc",
                                    border: `1px solid ${isChecked ? "#bfdbfe" : "#e2e8f0"}`,
                                    cursor: canManageLocationAssignments ? "pointer" : "default",
                                  }}
                                >
                                  <input
                                    type="checkbox"
                                    checked={isChecked}
                                    disabled={!canManageLocationAssignments || isSavingAssignments}
                                    onChange={(e) => {
                                      if (e.target.checked) {
                                        setAssignDeviceIds((prev) => (prev.includes(dev.id) ? prev : [...prev, dev.id]));
                                      } else {
                                        setAssignDeviceIds((prev) => prev.filter((id) => id !== dev.id));
                                      }
                                    }}
                                    style={{ width: "16px", height: "16px" }}
                                  />
                                  <div style={{ flex: 1 }}>
                                    <div style={{ display: "flex", alignItems: "center", gap: "6px", flexWrap: "wrap" }}>
                                      <span style={{ fontWeight: 700, fontSize: "13px", color: "#0f172a" }}>{dev.name}</span>
                                      <span style={{ background: "#e2e8f0", color: "#334155", fontSize: "11px", fontWeight: 600, padding: "1px 6px", borderRadius: "4px" }}>
                                        {dev.vendor} • {dev.direction}
                                      </span>
                                      {dev.location_name && (
                                        <span style={{ fontSize: "11.5px", color: "#64748b" }}>{dev.location_name}</span>
                                      )}
                                      {isChecked && (
                                        <span style={{ color: "#1d4ed8", fontSize: "11.5px", fontWeight: 700, marginLeft: "auto" }}>
                                          ✓ Assigned
                                        </span>
                                      )}
                                    </div>
                                    <div style={{ fontSize: "11px", color: "#64748b" }}>SN: {dev.serial_number}</div>
                                  </div>
                                </label>
                              );
                            })}
                        </div>
                      </>
                    )}
                  </div>

                  {/* Section 4: Improved Authorized Locations Summary */}
                  {assignPrimaryId && (
                    <div style={{ background: "#f8fafc", border: "1px solid #e2e8f0", borderRadius: "8px", padding: "14px", marginBottom: "16px" }}>
                      <div style={{ fontWeight: 700, fontSize: "12px", textTransform: "uppercase", color: "#475569", marginBottom: "8px", letterSpacing: "0.5px" }}>
                        Authorized Locations Summary
                      </div>
                      <ul style={{ margin: "0 0 10px 0", paddingLeft: "18px", listStyleType: "disc", fontSize: "13px", color: "#1e293b", lineHeight: "1.6" }}>
                        <li>
                          <strong style={{ color: "#15803d" }}>★ Primary:</strong> {locations.find((l) => l.id === assignPrimaryId)?.name || "Primary Location"}
                          {locations.find((l) => l.id === assignPrimaryId) && (
                            <span style={{ fontSize: "11.5px", color: "#64748b", marginLeft: "6px" }}>
                              ({locations.find((l) => l.id === assignPrimaryId)?.location_type || "Office"}, Radius: {locations.find((l) => l.id === assignPrimaryId)?.radius_meters}m)
                            </span>
                          )}
                        </li>
                        {assignAdditionalIds.map((id) => {
                          const loc = locations.find((l) => l.id === id);
                          return loc ? (
                            <li key={id}>
                              <strong>Additional:</strong> {loc.name}
                              <span style={{ fontSize: "11.5px", color: "#64748b", marginLeft: "6px" }}>
                                ({loc.location_type || "Office"}, Radius: {loc.radius_meters}m)
                              </span>
                            </li>
                          ) : null;
                        })}
                      </ul>
                      <div style={{ fontSize: "12.5px", fontWeight: 700, color: "#0369a1", borderTop: "1px solid #e2e8f0", paddingTop: "8px" }}>
                        Total permitted locations: {1 + assignAdditionalIds.length} • Assigned biometric machines: {assignDeviceIds.length}
                      </div>
                    </div>
                  )}

                  {/* Section 4: Audit Notes */}
                  {canManageLocationAssignments && (
                    <div>
                      <label style={{ display: "block", fontWeight: 700, fontSize: "13px", color: "#1e293b", marginBottom: "4px" }}>
                        Assignment Note (Optional)
                      </label>
                      <input
                        type="text"
                        className="form-control"
                        placeholder="e.g. Authorized for multi-site field visit / transfer / client site deployment"
                        value={assignNotes}
                        onChange={(e) => setAssignNotes(e.target.value)}
                        disabled={isSavingAssignments}
                      />
                    </div>
                  )}
                </div>

                <div className="hrms-modal-footer">
                  <button
                    type="button"
                    className="btn btn-secondary"
                    onClick={() => setAssignModalOpen(false)}
                    disabled={isSavingAssignments}
                  >
                    {canManageLocationAssignments ? "Cancel" : "Close"}
                  </button>
                  {canManageLocationAssignments && (
                    <button
                      type="submit"
                      className="btn btn-primary"
                      disabled={isSavingAssignments || !assignPrimaryId}
                    >
                      {isSavingAssignments ? "Saving..." : "Save Locations & Machines"}
                    </button>
                  )}
                </div>
              </form>
            </div>
          </div>
        )}

        {/* ================================================================= */}
        {/* MODAL: LOCATION ASSIGNMENT AUDIT TRAIL                            */}
        {/* ================================================================= */}
        {historyModalOpen && historyEmp && (
          <div className="hrms-modal-backdrop" onClick={() => setHistoryModalOpen(false)}>
            <div className="hrms-modal-card" style={{ maxWidth: "680px" }} onClick={(e) => e.stopPropagation()}>
              <div className="hrms-modal-header">
                <div>
                  <h3 style={{ margin: 0, fontSize: "16px" }}>Location Assignment History</h3>
                  <div style={{ fontSize: "12px", color: "var(--color-muted, #64748b)", marginTop: "2px" }}>
                    Audit log for {historyEmp.employee_name} ({historyEmp.employee_code || historyEmp.employee_id})
                  </div>
                </div>
                <button
                  type="button"
                  className="hrms-modal-close-btn"
                  onClick={() => setHistoryModalOpen(false)}
                >
                  ✕
                </button>
              </div>

              <div className="hrms-modal-body" style={{ maxHeight: "68vh", overflowY: "auto", padding: "20px" }}>
                {loadingHistory ? (
                  <div style={{ textAlign: "center", padding: "30px", color: "#64748b" }}>
                    Loading audit history...
                  </div>
                ) : historyItems.length === 0 ? (
                  <div style={{ textAlign: "center", padding: "30px", color: "#64748b" }}>
                    No location assignment events recorded for this employee yet.
                  </div>
                ) : (
                  <div className="hrms-table-container">
                    <table className="hrms-table">
                      <thead>
                        <tr>
                          <th>Timestamp</th>
                          <th>Action</th>
                          <th>Office Location</th>
                          <th>Performed By</th>
                          <th>Notes</th>
                        </tr>
                      </thead>
                      <tbody>
                        {historyItems.map((item) => {
                          let badgeBg = "#eff6ff";
                          let badgeColor = "#1d4ed8";
                          let actionLabel = item.action;
                          if (item.action === "ASSIGN_PRIMARY") {
                            badgeBg = "#f0fdf4";
                            badgeColor = "#15803d";
                            actionLabel = "★ Assigned Primary";
                          } else if (item.action === "ASSIGN_ADDITIONAL") {
                            badgeBg = "#e0f2fe";
                            badgeColor = "#0369a1";
                            actionLabel = "+ Assigned Additional";
                          } else if (item.action === "CHANGE_PRIMARY") {
                            badgeBg = "#fef3c7";
                            badgeColor = "#b45309";
                            actionLabel = "↻ Changed Primary";
                          } else if (item.action === "REMOVE") {
                            badgeBg = "#fff1f2";
                            badgeColor = "#be123c";
                            actionLabel = "✕ Removed";
                          }

                          return (
                            <tr key={item.id}>
                              <td style={{ fontSize: "12px", whiteSpace: "nowrap" }}>
                                {new Date(item.created_at).toLocaleString()}
                              </td>
                              <td>
                                <span
                                  style={{
                                    display: "inline-block",
                                    background: badgeBg,
                                    color: badgeColor,
                                    padding: "2px 8px",
                                    borderRadius: "4px",
                                    fontWeight: 600,
                                    fontSize: "11.5px",
                                  }}
                                >
                                  {actionLabel}
                                </span>
                              </td>
                              <td style={{ fontWeight: 600, fontSize: "12.5px" }}>
                                {item.location_name}
                              </td>
                              <td style={{ fontSize: "12px", color: "#475569" }}>
                                {item.performed_by_name || item.performed_by || "System"}
                              </td>
                              <td style={{ fontSize: "11.5px", color: "#64748b", maxWidth: "160px" }}>
                                {item.notes || "—"}
                              </td>
                            </tr>
                          );
                        })}
                      </tbody>
                    </table>
                  </div>
                )}
              </div>

              <div className="hrms-modal-footer">
                <button
                  type="button"
                  className="btn btn-secondary"
                  onClick={() => setHistoryModalOpen(false)}
                >
                  Close
                </button>
              </div>
            </div>
          </div>
        )}
      </main>
    </AppShell>
  );
}
