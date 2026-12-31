import { describe, expect, it, vi, beforeEach } from "vitest";
import { render, screen, waitFor, fireEvent } from "@testing-library/react";
import { MemoryRouter } from "react-router-dom";
import { BiometricSetupTab } from "@/components/BiometricSetupTab";
import { PunchLogDrawer } from "@/components/PunchLogDrawer";
import { BiometricSimulatorPage } from "@/pages/hrms/BiometricSimulatorPage";
import * as apiModule from "@/lib/api";

vi.mock("@/lib/api", () => ({
  API_BASE: "/api/v1",
  apiGet: vi.fn(),
  apiPost: vi.fn(),
  apiPut: vi.fn(),
  apiPatch: vi.fn(),
  apiDelete: vi.fn(),
}));

vi.mock("@/lib/toast", () => ({
  useToast: () => vi.fn(),
}));

vi.mock("@/components/AppShell", () => ({
  AppShell: ({ children }: { children: any }) => <div data-testid="mock-appshell">{children}</div>,
}));

vi.mock("@/components/Breadcrumb", () => ({
  Breadcrumb: ({ trail }: { trail: string[] }) => <div>{trail.join(" / ")}</div>,
}));

describe("BiometricSetupTab", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    vi.mocked(apiModule.apiGet).mockImplementation(async (url: string) => {
      if (url.includes("/hrms/attendance/policy")) {
        return {
          data: {
            attendance_mode: "BIOMETRIC_OR_GEOFENCE",
            door_debounce_seconds: 60,
            pairing_rule: "FIRST_IN_LAST_OUT",
          },
        } as any;
      }
      if (url.includes("/biometric-devices")) {
        return {
          data: [
            {
              id: "dev-1",
              name: "Thane Main Door",
              serial_number: "ZK-001",
              vendor: "ZKTECO",
              location_id: "loc-1",
              location_name: "Thane HQ",
              direction: "BOTH",
              is_door_access: true,
              is_active: true,
              timezone: "Asia/Kolkata",
              last_heartbeat_at: null,
              last_sync_at: null,
              is_online: true,
              enrollments_count: 1,
              notes: null,
            },
          ],
        } as any;
      }
      return { data: [] } as any;
    });
  });

  it("renders machines, saves policy, and links to standalone Door Simulator", async () => {
    render(
      <MemoryRouter>
        <BiometricSetupTab
          canConfigure={true}
          locations={[{ id: "loc-1", name: "Thane HQ", is_active: true }]}
        />
      </MemoryRouter>
    );

    await waitFor(() => {
      expect(screen.getByText("Thane Main Door")).toBeDefined();
    });

    vi.mocked(apiModule.apiPut).mockResolvedValueOnce({ data: {} } as any);
    fireEvent.click(screen.getByTestId("save-biometric-policy-btn"));
    await waitFor(() => {
      expect(apiModule.apiPut).toHaveBeenCalledWith(
        "/hrms/attendance/policy",
        expect.objectContaining({ attendance_mode: "BIOMETRIC_OR_GEOFENCE" })
      );
    });

    expect(screen.getByTestId("open-door-simulator-btn")).toBeDefined();
    expect(screen.getByTestId("open-door-simulator-dev-1")).toBeDefined();
  });
});

describe("BiometricSimulatorPage", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    vi.mocked(apiModule.apiGet).mockImplementation(async (url: string) => {
      if (url.includes("/biometric-devices")) {
        return {
          data: [
            {
              id: "dev-1",
              name: "Thane Main Door",
              serial_number: "ZK-001",
              vendor: "ZKTECO",
              direction: "BOTH",
              is_door_access: true,
              is_active: true,
              location_name: "Thane HQ",
            },
          ],
        } as any;
      }
      if (url.includes("/biometric-enrollments")) {
        return {
          data: [
            {
              id: "enr-1",
              user_id: "emp-1",
              employee_name: "Asha Patel",
              employee_code: "EMP-001",
              device_id: "dev-1",
              device_name: "Thane Main Door",
              device_user_id: "EMP-001",
              rfid_card_no: null,
              is_active: true,
            },
          ],
        } as any;
      }
      if (url.includes("/hrms/attendance/punch-logs")) {
        return {
          data: {
            employee_id: "emp-1",
            attendance_date: "2026-12-31",
            first_in: null,
            last_out: null,
            total_inside_minutes: 0,
            total_outside_minutes: 0,
            span_minutes: 0,
            punch_count: 0,
            has_unpaired_punch: false,
            sessions: [],
            logs: [],
          },
        } as any;
      }
      return { data: [] } as any;
    });
  });

  it("renders separate DOOR IN and DOOR OUT readers and tracks presence transitions", async () => {
    render(
      <MemoryRouter initialEntries={["/hrms/biometric-simulator?device_id=dev-1"]}>
        <BiometricSimulatorPage />
      </MemoryRouter>
    );

    await waitFor(() => {
      expect(screen.getByTestId("door-in-btn")).toBeDefined();
      expect(screen.getByTestId("door-out-btn")).toBeDefined();
    });

    vi.mocked(apiModule.apiPost).mockResolvedValueOnce({
      data: {
        employee_name: "Asha Patel",
        device_name: "Thane Main Door",
        attendance_date: "2026-12-31",
        timeline: {
          employee_id: "emp-1",
          attendance_date: "2026-12-31",
          first_in: "2026-12-31T10:25:00+05:30",
          last_out: null,
          total_inside_minutes: 0,
          total_outside_minutes: 0,
          span_minutes: 0,
          punch_count: 1,
          has_unpaired_punch: false,
          sessions: [{ in_time: "2026-12-31T10:25:00+05:30", out_time: null, duration_minutes: 0, in_source: "BIOMETRIC_TERMINAL", out_source: null, in_device_name: "Thane Main Door", out_device_name: null, is_open: true, is_unpaired_out: false }],
          logs: [],
        },
      },
    } as any);

    fireEvent.click(screen.getByTestId("door-in-btn"));
    await waitFor(() => {
      expect(apiModule.apiPost).toHaveBeenCalledWith(
        "/hrms/setup/biometric-devices/dev-1/simulate-event",
        expect.objectContaining({ user_id: "emp-1", direction: "IN", access_result: "GRANTED" })
      );
      expect(screen.getByTestId("sim-presence-badge").textContent).toContain("INSIDE OFFICE");
    });

    vi.mocked(apiModule.apiPost).mockResolvedValueOnce({
      data: {
        employee_name: "Asha Patel",
        device_name: "Thane Main Door",
        attendance_date: "2026-12-31",
        timeline: {
          employee_id: "emp-1",
          attendance_date: "2026-12-31",
          first_in: "2026-12-31T10:25:00+05:30",
          last_out: "2026-12-31T13:00:00+05:30",
          total_inside_minutes: 155,
          total_outside_minutes: 0,
          span_minutes: 155,
          punch_count: 2,
          has_unpaired_punch: false,
          sessions: [{ in_time: "2026-12-31T10:25:00+05:30", out_time: "2026-12-31T13:00:00+05:30", duration_minutes: 155, in_source: "BIOMETRIC_TERMINAL", out_source: "BIOMETRIC_TERMINAL", in_device_name: "Thane Main Door", out_device_name: "Thane Main Door", is_open: false, is_unpaired_out: false }],
          logs: [],
        },
      },
    } as any);

    fireEvent.click(screen.getByTestId("door-out-btn"));
    await waitFor(() => {
      expect(apiModule.apiPost).toHaveBeenCalledWith(
        "/hrms/setup/biometric-devices/dev-1/simulate-event",
        expect.objectContaining({ user_id: "emp-1", direction: "OUT", access_result: "GRANTED" })
      );
      expect(screen.getByTestId("sim-presence-badge").textContent).toContain("OUTSIDE OFFICE");
    });

    vi.spyOn(window, "confirm").mockReturnValueOnce(true);
    vi.mocked(apiModule.apiDelete).mockResolvedValueOnce({ message: "Cleared." } as any);
    fireEvent.click(screen.getByTestId("sim-clear-logs-btn"));
    await waitFor(() => {
      expect(apiModule.apiDelete).toHaveBeenCalledWith(
        expect.stringContaining("/hrms/setup/biometric-test-logs?")
      );
    });
  });
});

describe("PunchLogDrawer", () => {
  it("displays paired IN->OUT sessions and denied door events", async () => {
    vi.mocked(apiModule.apiGet).mockResolvedValueOnce({
      data: {
        employee_id: "emp-1",
        attendance_date: "2026-12-31",
        first_in: "2026-12-31T10:25:00+05:30",
        last_out: "2026-12-31T19:00:00+05:30",
        total_inside_minutes: 470,
        total_outside_minutes: 45,
        span_minutes: 515,
        punch_count: 4,
        has_unpaired_punch: false,
        sessions: [
          {
            in_time: "2026-12-31T10:25:00+05:30",
            out_time: "2026-12-31T12:55:00+05:30",
            duration_minutes: 150,
            in_source: "BIOMETRIC_TERMINAL",
            out_source: "BIOMETRIC_TERMINAL",
            in_device_name: "Thane Door",
            out_device_name: "Thane Door",
            is_open: false,
            is_unpaired_out: false,
          },
        ],
        logs: [
          {
            id: "l1",
            event_time: "2026-12-31T10:25:00+05:30",
            direction: "AUTO",
            resolved_direction: "IN",
            source: "BIOMETRIC_TERMINAL",
            verification_method: "FINGERPRINT",
            device_name: "Thane Door",
            access_result: "GRANTED",
            denial_reason: null,
            location_name: "Thane HQ",
            distance_meters: null,
            accuracy_meters: null,
            is_debounced: false,
          },
          {
            id: "l2",
            event_time: "2026-12-31T11:00:00+05:30",
            direction: "IN",
            resolved_direction: null,
            source: "BIOMETRIC_TERMINAL",
            verification_method: "RFID",
            device_name: "Thane Door",
            access_result: "DENIED",
            denial_reason: "USER_INACTIVE",
            location_name: "Thane HQ",
            distance_meters: null,
            accuracy_meters: null,
            is_debounced: false,
          },
        ],
      },
    } as any);

    render(<PunchLogDrawer isOpen={true} onClose={() => {}} targetDate="2026-12-31" />);

    await waitFor(() => {
      expect(screen.getByText("7h 50m")).toBeDefined();
      expect(screen.getByText("0h 45m")).toBeDefined();
      expect(screen.getByText("USER_INACTIVE")).toBeDefined();
    });
  });
});
