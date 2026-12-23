import { describe, it, expect, vi, beforeEach, afterEach } from "vitest";
import { render, screen, fireEvent, waitFor, within, cleanup } from "@testing-library/react";
import { MemoryRouter } from "react-router-dom";
import { TasksPage } from "../TasksPage";
import { TaskDrawer } from "../TaskDrawer";
import { BulkActionBar } from "@/components/BulkActionBar";
import { tasksApi } from "@/lib/tasksApi";

const mockAuthState = {
  isSuperAdmin: false,
  permissions: [] as string[],
  profile: { id: "u-owner", full_name: "Owner User" },
};

const mockToast = vi.fn();

vi.mock("@/lib/hooks", () => ({
  useAuth: () => ({
    hasPermission: (p: string) => mockAuthState.isSuperAdmin || mockAuthState.permissions.includes(p),
    isSuperAdmin: mockAuthState.isSuperAdmin,
    profile: mockAuthState.profile,
  }),
}));

vi.mock("@/lib/toast", () => ({
  useToast: () => mockToast,
}));

vi.mock("@/components/AppShell", () => ({
  AppShell: ({ children }: { children: React.ReactNode }) => <div data-testid="app-shell">{children}</div>,
}));

vi.mock("@/lib/live/liveClient", () => ({
  liveClient: {
    subscribe: vi.fn(),
    unsubscribe: vi.fn(),
    onEvent: () => () => {},
  },
}));

vi.mock("@/lib/useRealtimeEvents", () => ({
  useRealtimeEvents: () => {},
}));

vi.mock("@/lib/tasksApi", () => ({
  tasksApi: {
    getTasks: vi.fn(),
    getTask: vi.fn(),
    updateTask: vi.fn(),
    deleteTask: vi.fn(),
    assignTask: vi.fn(),
    getAvailableAssignees: vi.fn().mockResolvedValue([
      { id: "u-owner", full_name: "Owner User", display_name: "Owner User", department: "Operations" },
      { id: "u-mgr", full_name: "Ops Manager", display_name: "Ops Manager", department: "Operations" },
    ]),
    fetchTaskDepartments: vi.fn().mockResolvedValue([]),
    fetchLabels: vi.fn().mockResolvedValue([]),
    fetchSprints: vi.fn().mockResolvedValue([]),
    fetchSavedFilters: vi.fn().mockResolvedValue([]),
    fetchTaskTimeline: vi.fn().mockResolvedValue([]),
    checkTaskDeadlines: vi.fn().mockResolvedValue({ notifications_sent: 0 }),
    submitTaskForApproval: vi.fn(),
    actionTaskApproval: vi.fn(),
    toggleTaskReaction: vi.fn(),
    toggleCommentReaction: vi.fn(),
    fetchRecurringSchedules: vi.fn().mockResolvedValue([]),
    fetchRecurringInstances: vi.fn().mockResolvedValue([]),
    executeBulkAction: vi.fn(),
  },
}));

function makeTask(overrides: Record<string, any> = {}) {
  return {
    id: "task-alpha",
    title: "Task Alpha - Backlog Preparation",
    description: "Details",
    priority: "HIGH",
    status: "TODO",
    issue_type: "TASK",
    approval_status: "NOT_REQUIRED",
    created_by: "u-owner",
    created_at: "2026-12-01T09:00:00Z",
    updated_at: "2026-12-01T09:00:00Z",
    version: 1,
    hold_reason: null as string | null,
    hold_until: null as string | null,
    assignees: [{ id: "a1", task_id: overrides.id || "task-alpha", user_id: "u-owner", assignment_role: "ASSIGNEE", user: { id: "u-owner", full_name: "Owner User" } }],
    labels: [],
    reactions: [],
    subtask_total: 0,
    subtask_completed: 0,
    child_task_count: 0,
    child_task_completed: 0,
    progress_percent: 0,
    comment_count: 0,
    escalation_count: 0,
    attachment_count: 0,
    voice_note_count: 0,
    ...overrides,
  };
}

function dragCardToColumn(cardEl: HTMLElement, colEl: HTMLElement, taskId: string) {
  const dataStore: Record<string, string> = {};
  const dataTransfer = {
    setData: (k: string, v: string) => {
      dataStore[k] = v;
    },
    getData: (k: string) => dataStore[k] || "",
    effectAllowed: "move",
    dropEffect: "move",
  };
  fireEvent.dragStart(cardEl, { dataTransfer });
  fireEvent.dragOver(colEl, { dataTransfer });
  fireEvent.drop(colEl, { dataTransfer: { ...dataTransfer, getData: () => dataStore["text/plain"] || taskId } });
  fireEvent.dragEnd(cardEl);
}

describe("Enterprise Tasks — Kanban On Hold Modal & Pending Approval Retirement", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    mockAuthState.isSuperAdmin = false;
    mockAuthState.permissions = ["task.view", "task.create", "task.update", "task.manage"];
    mockAuthState.profile = { id: "u-owner", full_name: "Owner User" };
  });

  afterEach(() => {
    cleanup();
  });

  it("Tests 1–5 (Two Tasks): Dragging to On Hold opens modal with correct task context, validates empty reason, persists reason & optional date, and restores on Cancel", async () => {
    const taskAlpha = makeTask({ id: "task-alpha", title: "Task Alpha - Backlog Item", status: "TODO" });
    const taskBeta = makeTask({ id: "task-beta", title: "Task Beta - Active Work", status: "IN_PROGRESS" });

    let serverTasks = [taskAlpha, taskBeta];
    vi.mocked(tasksApi.getTasks).mockImplementation(async () => ({
      items: serverTasks.map((t) => ({ ...t })) as any,
      total: serverTasks.length,
      page: 1,
      page_size: 250,
    }));

    vi.mocked(tasksApi.updateTask).mockImplementation(async (id, patch) => {
      serverTasks = serverTasks.map((t) =>
        t.id === id
          ? {
              ...t,
              status: (patch.status as any) ?? t.status,
              hold_reason: patch.hold_reason !== undefined ? patch.hold_reason : t.hold_reason,
              hold_until: patch.hold_until !== undefined ? patch.hold_until : t.hold_until,
            }
          : t
      );
      return serverTasks.find((t) => t.id === id) as any;
    });

    render(
      <MemoryRouter initialEntries={["/tasks?tab=kanban"]}>
        <TasksPage />
      </MemoryRouter>
    );

    const todoCol = await screen.findByTestId("kanban-column-TODO");
    const holdCol = screen.getByTestId("kanban-column-ON_HOLD");
    const alphaCard = await screen.findByTestId("kanban-card-task-alpha");
    const betaCard = screen.getByTestId("kanban-card-task-beta");

    // TEST 1: Drag Task Alpha from TODO to ON_HOLD -> modal opens, ZERO API calls before confirmation
    dragCardToColumn(alphaCard, holdCol, "task-alpha");

    const modal = await screen.findByTestId("put-task-on-hold-modal");
    expect(modal.getAttribute("data-task-id")).toBe("task-alpha");
    expect(screen.getByTestId("hold-modal-task-context").textContent).toContain("Task Alpha - Backlog Item");
    expect(tasksApi.updateTask).not.toHaveBeenCalled();
    // Card remains in TODO column prior to confirmation
    expect(within(todoCol).getByTestId("kanban-card-task-alpha")).toBeTruthy();

    // TEST 2: Confirm with empty / whitespace reason -> inline validation inside modal, ZERO API calls
    fireEvent.change(screen.getByTestId("hold-reason-input"), { target: { value: "   " } });
    fireEvent.click(screen.getByTestId("hold-confirm-btn"));
    expect(await screen.findByTestId("hold-validation-error")).toBeTruthy();
    expect(tasksApi.updateTask).not.toHaveBeenCalled();
    expect(within(todoCol).getByTestId("kanban-card-task-alpha")).toBeTruthy();

    // TEST 5: Cancel modal -> modal closes, ZERO API calls, Task Alpha remains in TODO
    fireEvent.click(screen.getByTestId("hold-cancel-btn"));
    await waitFor(() => expect(screen.queryByTestId("put-task-on-hold-modal")).toBeNull());
    expect(tasksApi.updateTask).not.toHaveBeenCalled();
    expect(within(todoCol).getByTestId("kanban-card-task-alpha")).toBeTruthy();

    // TEST 3: Drag Task Alpha again, enter valid reason, confirm -> moves to ON_HOLD with persisted reason
    dragCardToColumn(screen.getByTestId("kanban-card-task-alpha"), holdCol, "task-alpha");
    await screen.findByTestId("put-task-on-hold-modal");
    fireEvent.change(screen.getByTestId("hold-reason-input"), { target: { value: "Waiting on vendor quotation" } });
    fireEvent.click(screen.getByTestId("hold-confirm-btn"));

    await waitFor(() => {
      expect(tasksApi.updateTask).toHaveBeenCalledWith("task-alpha", {
        status: "ON_HOLD",
        hold_reason: "Waiting on vendor quotation",
        hold_until: null,
      });
    });
    await waitFor(() => expect(screen.queryByTestId("put-task-on-hold-modal")).toBeNull());
    await waitFor(() => expect(within(holdCol).getByTestId("kanban-card-task-alpha")).toBeTruthy());
    expect(within(holdCol).getByText(/Waiting on vendor quotation/)).toBeTruthy();

    // TEST 4: Drag SECOND distinct task (Task Beta) to ON_HOLD -> receives Task Beta ID (never stale Task Alpha),
    // enter reason + optional resume date -> persists both cleanly
    dragCardToColumn(betaCard, holdCol, "task-beta");
    const modalBeta = await screen.findByTestId("put-task-on-hold-modal");
    expect(modalBeta.getAttribute("data-task-id")).toBe("task-beta");
    expect(screen.getByTestId("hold-modal-task-context").textContent).toContain("Task Beta - Active Work");
    // Input must start clean (no stale Task Alpha draft)
    expect((screen.getByTestId("hold-reason-input") as HTMLTextAreaElement).value).toBe("");

    fireEvent.change(screen.getByTestId("hold-reason-input"), { target: { value: "Awaiting customer artwork" } });
    fireEvent.change(screen.getByTestId("hold-until-input"), { target: { value: "2026-12-25" } });
    fireEvent.click(screen.getByTestId("hold-confirm-btn"));

    await waitFor(() => {
      expect(tasksApi.updateTask).toHaveBeenCalledWith("task-beta", {
        status: "ON_HOLD",
        hold_reason: "Awaiting customer artwork",
        hold_until: "2026-12-25",
      });
    });
    await waitFor(() => expect(within(holdCol).getByTestId("kanban-card-task-beta")).toBeTruthy());
    expect(within(holdCol).getByText(/Until 2026-12-25/)).toBeTruthy();
  });

  it("Test 6: API failure keeps task in original column, displays actual error in modal, prevents duplicate submits, and allows retry", async () => {
    const taskAlpha = makeTask({ id: "task-retry", title: "Task Retry Test", status: "TODO" });
    let serverTasks = [taskAlpha];

    vi.mocked(tasksApi.getTasks).mockImplementation(async () => ({
      items: serverTasks.map((t) => ({ ...t })) as any,
      total: serverTasks.length,
      page: 1,
      page_size: 250,
    }));

    let attempt = 0;
    vi.mocked(tasksApi.updateTask).mockImplementation(async (id, patch) => {
      attempt += 1;
      if (attempt === 1) {
        const err: any = new Error("Server temporary failure");
        err.response = { data: { detail: "Simulated 500 backend error on hold" } };
        throw err;
      }
      serverTasks = serverTasks.map((t) =>
        t.id === id ? { ...t, status: "ON_HOLD", hold_reason: patch.hold_reason || null } : t
      );
      return serverTasks[0] as any;
    });

    render(
      <MemoryRouter initialEntries={["/tasks?tab=kanban"]}>
        <TasksPage />
      </MemoryRouter>
    );

    const todoCol = await screen.findByTestId("kanban-column-TODO");
    const holdCol = screen.getByTestId("kanban-column-ON_HOLD");
    dragCardToColumn(await screen.findByTestId("kanban-card-task-retry"), holdCol, "task-retry");

    await screen.findByTestId("put-task-on-hold-modal");
    fireEvent.change(screen.getByTestId("hold-reason-input"), { target: { value: "Blocked by customs" } });
    fireEvent.click(screen.getByTestId("hold-confirm-btn"));

    // Actual API error rendered inside modal; task STILL in TODO (no false ON_HOLD status)
    const errEl = await screen.findByTestId("hold-api-error");
    expect(errEl.textContent).toContain("Simulated 500 backend error on hold");
    expect(within(todoCol).getByTestId("kanban-card-task-retry")).toBeTruthy();
    expect(within(holdCol).queryByTestId("kanban-card-task-retry")).toBeNull();

    // Retry succeeds cleanly with preserved draft
    fireEvent.click(screen.getByTestId("hold-confirm-btn"));
    await waitFor(() => expect(screen.queryByTestId("put-task-on-hold-modal")).toBeNull());
    await waitFor(() => expect(within(holdCol).getByTestId("kanban-card-task-retry")).toBeTruthy());
    expect(attempt).toBe(2);
  });

  it("Edge Case: Rapid double-click on Confirm On Hold prevents duplicate submissions and Escape closes cleanly", async () => {
    const taskAlpha = makeTask({ id: "task-dbl", title: "Double Submit Guard Task", status: "TODO" });
    let resolveUpdate!: (val: any) => void;
    const pendingPromise = new Promise((resolve) => {
      resolveUpdate = resolve;
    });

    vi.mocked(tasksApi.getTasks).mockResolvedValue({
      items: [taskAlpha] as any,
      total: 1,
      page: 1,
      page_size: 250,
    });
    vi.mocked(tasksApi.updateTask).mockReturnValue(pendingPromise as any);

    render(
      <MemoryRouter initialEntries={["/tasks?tab=kanban"]}>
        <TasksPage />
      </MemoryRouter>
    );

    const holdCol = await screen.findByTestId("kanban-column-ON_HOLD");
    dragCardToColumn(await screen.findByTestId("kanban-card-task-dbl"), holdCol, "task-dbl");
    await screen.findByTestId("put-task-on-hold-modal");

    // Escape closes modal cleanly before submission with zero API calls
    fireEvent.keyDown(window, { key: "Escape" });
    await waitFor(() => expect(screen.queryByTestId("put-task-on-hold-modal")).toBeNull());
    expect(tasksApi.updateTask).not.toHaveBeenCalled();

    // Drag again and double-click Confirm rapidly -> strictly ONE updateTask call
    dragCardToColumn(screen.getByTestId("kanban-card-task-dbl"), holdCol, "task-dbl");
    await screen.findByTestId("put-task-on-hold-modal");
    fireEvent.change(screen.getByTestId("hold-reason-input"), { target: { value: "Single hold reason" } });
    const confirmBtn = screen.getByTestId("hold-confirm-btn");
    fireEvent.click(confirmBtn);
    fireEvent.click(confirmBtn);
    fireEvent.click(confirmBtn);

    expect(tasksApi.updateTask).toHaveBeenCalledTimes(1);
    expect((confirmBtn as HTMLButtonElement).disabled).toBe(true);

    resolveUpdate({ ...taskAlpha, status: "ON_HOLD", hold_reason: "Single hold reason" });
    await waitFor(() => expect(screen.queryByTestId("put-task-on-hold-modal")).toBeNull());
  });

  it("Test 7: Existing On Hold action outside Kanban (TaskDrawer Status dropdown) opens the same shared modal and persists", async () => {
    const detailTask: any = {
      ...makeTask({ id: "task-drawer-1", title: "Drawer Hold Task", status: "IN_PROGRESS" }),
      subtasks: [],
      comments: [],
      escalations: [],
      attachments: [],
      voice_notes: [],
      dependencies: [],
      child_tasks: [],
      creator: { id: "u-owner", full_name: "Owner User" },
    };

    vi.mocked(tasksApi.getTask).mockResolvedValue(detailTask);
    vi.mocked(tasksApi.updateTask).mockResolvedValue({
      ...detailTask,
      status: "ON_HOLD",
      hold_reason: "Paused in drawer",
      hold_until: "2026-12-30",
      version: 2,
    });

    const onUpdated = vi.fn();
    render(
      <TaskDrawer taskId="task-drawer-1" isOpen={true} onClose={vi.fn()} onTaskUpdated={onUpdated} />
    );

    const statusSelect = (await screen.findByTestId("drawer-status-select")) as HTMLSelectElement;
    // Active task status dropdown must NOT contain PENDING_APPROVAL
    const optionValues = Array.from(statusSelect.options).map((o) => o.value);
    expect(optionValues).toEqual(["TODO", "IN_PROGRESS", "REVIEW", "ON_HOLD", "DONE"]);
    expect(optionValues).not.toContain("PENDING_APPROVAL");
    // Submit for Approval button must NOT appear for active tasks
    expect(screen.queryByText(/Submit for Approval/i)).toBeNull();

    // Selecting ON_HOLD opens the shared PutTaskOnHoldModal
    fireEvent.change(statusSelect, { target: { value: "ON_HOLD" } });
    const modal = await screen.findByTestId("put-task-on-hold-modal");
    expect(modal.getAttribute("data-task-id")).toBe("task-drawer-1");
    expect(tasksApi.updateTask).not.toHaveBeenCalled();

    fireEvent.change(screen.getByTestId("hold-reason-input"), { target: { value: "Paused in drawer" } });
    fireEvent.change(screen.getByTestId("hold-until-input"), { target: { value: "2026-12-30" } });
    fireEvent.click(screen.getByTestId("hold-confirm-btn"));

    await waitFor(() => {
      expect(tasksApi.updateTask).toHaveBeenCalledWith("task-drawer-1", {
        status: "ON_HOLD",
        hold_reason: "Paused in drawer",
        hold_until: "2026-12-30",
        version: 1,
      });
    });
    expect(onUpdated).toHaveBeenCalled();
  });

  it("Tests 8–11: Kanban has 5 active columns (no Pending Approval, In Review intact), All Tasks & BulkActionBar omit Pending Approval, historical tasks stay visible, and read-only role cannot drag to On Hold", async () => {
    const activeReview = makeTask({ id: "t-rev", title: "Active In Review Task", status: "REVIEW" });
    const legacyPending = makeTask({
      id: "t-legacy",
      title: "Historical Legacy Pending Task",
      status: "PENDING_APPROVAL",
      approval_status: "PENDING_APPROVAL",
      created_by: "u-someone-else",
      assignees: [{ id: "a2", task_id: "t-legacy", user_id: "u-someone-else", assignment_role: "ASSIGNEE" }],
    });

    vi.mocked(tasksApi.getTasks).mockResolvedValue({
      items: [activeReview, legacyPending] as any,
      total: 2,
      page: 1,
      page_size: 20,
    });

    // Test as read-only task.all_view user (Test 11)
    mockAuthState.permissions = ["task.view", "task.all_view"];
    mockAuthState.profile = { id: "u-readonly", full_name: "Read Only Viewer" };

    render(
      <MemoryRouter initialEntries={["/tasks?tab=all"]}>
        <TasksPage />
      </MemoryRouter>
    );

    // TEST 9 & 10: All Tasks view shows historical task safely, status filter has In Review & omits Pending Approval
    expect(await screen.findByText("Historical Legacy Pending Task")).toBeTruthy();
    expect(screen.getByText(/Pending Approval \(Legacy\)/i)).toBeTruthy();

    const statusFilter = screen.getByTestId("tasks-status-filter") as HTMLSelectElement;
    const filterValues = Array.from(statusFilter.options).map((o) => o.value);
    expect(filterValues).toEqual(["", "TODO", "IN_PROGRESS", "REVIEW", "ON_HOLD", "DONE"]);
    expect(filterValues).not.toContain("PENDING_APPROVAL");

    // TEST 8: Switch to Kanban -> 5 active columns only (no PENDING_APPROVAL column), In Review works, legacy notice shown
    fireEvent.click(screen.getByTestId("tasks-tab-kanban"));
    await screen.findByTestId("kanban-column-TODO");
    expect(screen.getByTestId("kanban-column-IN_PROGRESS")).toBeTruthy();
    expect(screen.getByTestId("kanban-column-REVIEW")).toBeTruthy();
    expect(screen.getByTestId("kanban-column-ON_HOLD")).toBeTruthy();
    expect(screen.getByTestId("kanban-column-DONE")).toBeTruthy();
    expect(screen.queryByTestId("kanban-column-PENDING_APPROVAL")).toBeNull();
    expect(within(screen.getByTestId("kanban-column-REVIEW")).getByText("Active In Review Task")).toBeTruthy();
    expect(screen.getByTestId("legacy-pending-approval-banner")).toBeTruthy();

    // TEST 11: Read-only viewer cannot drag another user's task into On Hold (modal does not open, API not called)
    const revCard = screen.getByTestId("kanban-card-t-rev");
    expect(revCard.getAttribute("draggable")).toBe("false");
    dragCardToColumn(revCard, screen.getByTestId("kanban-column-ON_HOLD"), "t-rev");
    expect(screen.queryByTestId("put-task-on-hold-modal")).toBeNull();
    expect(tasksApi.updateTask).not.toHaveBeenCalled();

    // BulkActionBar also omits PENDING_APPROVAL
    cleanup();
    render(
      <BulkActionBar
        selectedTaskIds={["t-rev"]}
        onClearSelection={vi.fn()}
        onExecuteBulkAction={vi.fn()}
        availableUsers={[]}
        availableLabels={[]}
        availableSprints={[]}
      />
    );
    const selects = screen.getAllByRole("combobox");
    const statusBulkSelect = selects[0] as HTMLSelectElement;
    const bulkOptionValues = Array.from(statusBulkSelect.options).map((o) => o.value);
    expect(bulkOptionValues).not.toContain("PENDING_APPROVAL");
  });
});
