import React, { useEffect, useState, useCallback, useRef } from "react";
import { useSearchParams } from "react-router-dom";
import type {
  TaskSummary,
  TaskStatus,
  TaskPriority,
  TaskDetail,
  AvailableUser,
  TaskAssignee,
} from "@/types/tasks";
import { isTaskOverdue } from "@/types/tasks";
import { tasksApi } from "@/lib/tasksApi";
import { useAuth } from "@/lib/hooks";
import { liveClient } from "@/lib/live/liveClient";
import { CreateTaskModal } from "./CreateTaskModal";
import { EscalateTaskModal } from "./EscalateTaskModal";
import { PutTaskOnHoldModal, type PutTaskOnHoldConfirmPayload } from "./PutTaskOnHoldModal";
import { TaskDrawer } from "./TaskDrawer";
import { getTaskIdFromSearchParams } from "@/lib/tasksDeepLink";
import {
  IconCheckSquare,
  IconClock,
  IconPlus,
  IconSearch,
  IconRefresh,
} from "@/components/icons";

interface ColumnDef {
  key: TaskStatus;
  label: string;
  color: string;
}

const COLUMNS: ColumnDef[] = [
  { key: "TODO", label: "To Do", color: "#64748b" },
  { key: "IN_PROGRESS", label: "In Progress", color: "#3b82f6" },
  { key: "REVIEW", label: "In Review", color: "#f59e0b" },
  { key: "ON_HOLD", label: "On Hold", color: "#6b7280" },
  { key: "DONE", label: "Completed", color: "#10b981" },
];

export const KanbanPage: React.FC = () => {
  const { profile } = useAuth();
  const [tasks, setTasks] = useState<TaskSummary[]>([]);
  const [loading, setLoading] = useState(true);

  // Filters
  const [searchQuery, setSearchQuery] = useState("");
  const [priorityFilter, setPriorityFilter] = useState<TaskPriority | "">("");
  const [assigneeFilter, setAssigneeFilter] = useState<string>("");
  const [availableUsers, setAvailableUsers] = useState<AvailableUser[]>([]);

  // Modals & Drawer
  const [isCreateOpen, setIsCreateOpen] = useState(false);
  const [selectedTaskId, setSelectedTaskId] = useState<string | null>(null);
  const [escalatingTask, setEscalatingTask] = useState<TaskDetail | null>(null);

  // Hold Modal state
  const [holdTargetTask, setHoldTargetTask] = useState<TaskSummary | null>(null);

  // Drag-and-drop state
  const [draggedTaskId, setDraggedTaskId] = useState<string | null>(null);

  const [searchParams] = useSearchParams();

  // Deep linking: open TaskDrawer from URL ?taskId=... or ?id=... or ?task_id=...
  useEffect(() => {
    const urlTaskId = getTaskIdFromSearchParams(searchParams);
    if (urlTaskId) {
      setSelectedTaskId((prev) => (prev === urlTaskId ? prev : urlTaskId));
    }
  }, [searchParams]);

  const loadUsers = async () => {
    try {
      const u = await tasksApi.getAvailableAssignees();
      setAvailableUsers(u);
    } catch (err) {
      console.error("Failed to fetch assignees", err);
    }
  };

  const fetchTasks = useCallback(async () => {
    try {
      setLoading(true);
      const res = await tasksApi.getTasks({
        search: searchQuery.trim() || undefined,
        priority: priorityFilter || undefined,
        assignee_id: assigneeFilter || undefined,
        limit: 200, // Load enough tasks for the board
      });
      setTasks(res.items);
    } catch (err) {
      console.error("Failed to load tasks for Kanban", err);
    } finally {
      setLoading(false);
    }
  }, [searchQuery, priorityFilter, assigneeFilter]);

  useEffect(() => {
    loadUsers();
  }, []);

  useEffect(() => {
    fetchTasks();
  }, [fetchTasks]);

  // Live WebSocket updates
  const fetchTasksRef = useRef(fetchTasks);
  useEffect(() => {
    fetchTasksRef.current = fetchTasks;
  }, [fetchTasks]);

  useEffect(() => {
    liveClient.subscribe("module:tasks");
    liveClient.subscribe("tasks");
    if (profile?.id) {
      liveClient.subscribe(`user:${profile.id}`);
    }
    const unsub = liveClient.onEvent((event) => {
      if (
        event.entity === "task" ||
        event.event_type?.startsWith("TASK_")
      ) {
        fetchTasksRef.current();
      }
    });
    return () => {
      unsub();
      liveClient.unsubscribe("module:tasks");
      liveClient.unsubscribe("tasks");
      if (profile?.id) {
        liveClient.unsubscribe(`user:${profile.id}`);
      }
    };
  }, [profile?.id]);

  // Drag and Drop handlers
  const handleDragStart = (e: React.DragEvent, id: string) => {
    e.dataTransfer.setData("text/plain", id);
    setDraggedTaskId(id);
  };

  const handleDragOver = (e: React.DragEvent) => {
    e.preventDefault();
  };

  const handleDrop = async (e: React.DragEvent, targetStatus: TaskStatus) => {
    e.preventDefault();
    const taskId = e.dataTransfer.getData("text/plain") || draggedTaskId;
    setDraggedTaskId(null);
    if (!taskId) return;

    const task = tasks.find((t) => t.id === taskId);
    if (!task || task.status === targetStatus) return;

    if (targetStatus === "PENDING_APPROVAL") return;

    if (targetStatus === "ON_HOLD") {
      setHoldTargetTask(task);
      return;
    }

    // Optimistic UI update
    setTasks((prev) =>
      prev.map((t) => (t.id === taskId ? { ...t, status: targetStatus } : t))
    );

    try {
      await tasksApi.updateTask(taskId, { status: targetStatus });
    } catch (err: any) {
      const msg = err?.response?.data?.detail || err?.message || "Failed to update status on drop";
      alert(msg);
      // Revert
      fetchTasks();
    }
  };

  const getPriorityBadgeClass = (priority: TaskPriority) => {
    switch (priority) {
      case "CRITICAL":
        return "badge-priority-critical";
      case "HIGH":
        return "badge-priority-high";
      case "MEDIUM":
        return "badge-priority-medium";
      default:
        return "badge-priority-low";
    }
  };

  return (
    <div className="ihm-page task-management-page">
      {/* Header */}
      <div className="ihm-page-header">
        <div>
          <h1 className="ihm-page-title">Task Kanban Board</h1>
          <p className="ihm-page-subtitle">
            Visual workflow pipeline — drag and drop cards across lifecycle states
          </p>
        </div>
        <div style={{ display: "flex", gap: "10px" }}>
          <button
            type="button"
            className="btn btn-secondary"
            onClick={fetchTasks}
            title="Refresh board"
          >
            <IconRefresh />
          </button>
          <button
            type="button"
            className="btn btn-primary"
            onClick={() => setIsCreateOpen(true)}
          >
            <IconPlus /> New Task
          </button>
        </div>
      </div>

      {/* Filter Bar */}
      <div className="task-filter-bar">
        <div className="task-search-wrapper" style={{ flex: "1 1 240px" }}>
          <IconSearch />
          <input
            type="text"
            className="form-control form-control-sm"
            placeholder="Search board cards..."
            value={searchQuery}
            onChange={(e) => setSearchQuery(e.target.value)}
          />
        </div>

        <select
          className="form-control form-control-sm"
          style={{ width: "140px" }}
          value={priorityFilter}
          onChange={(e) => setPriorityFilter(e.target.value as TaskPriority | "")}
        >
          <option value="">All Priorities</option>
          <option value="LOW">Low</option>
          <option value="MEDIUM">Medium</option>
          <option value="HIGH">High</option>
          <option value="CRITICAL">Critical</option>
        </select>

        <select
          className="form-control form-control-sm"
          style={{ width: "180px" }}
          value={assigneeFilter}
          onChange={(e) => setAssigneeFilter(e.target.value)}
        >
          <option value="">All Assignees</option>
          {availableUsers.map((u) => (
            <option key={u.id} value={u.id}>
              {u.full_name}
            </option>
          ))}
        </select>
      </div>

      {/* Kanban Board Container */}
      {loading && tasks.length === 0 ? (
        <div className="task-kanban-board" aria-hidden="true">
          {COLUMNS.map((col) => (
            <div key={col.key} className="task-kanban-column">
              <div className="task-kanban-column-header">
                <div style={{ display: "flex", alignItems: "center", gap: "8px" }}>
                  <span style={{ width: "8px", height: "8px", borderRadius: "50%", backgroundColor: col.color }} />
                  <span style={{ fontWeight: 600 }}>{col.label}</span>
                </div>
                <span className="skeleton-badge" style={{ width: 24, height: 18 }} />
              </div>
              <div className="task-kanban-cards">
                {[1, 2, 3].map((n) => (
                  <div key={n} className="task-kanban-card skeleton-box" style={{ padding: "12px", background: "var(--card-bg, #ffffff)", border: "1px solid var(--border-color, #e2e8f0)", borderRadius: "8px", display: "flex", flexDirection: "column", gap: "8px" }}>
                    <div style={{ display: "flex", justifyContent: "space-between", alignItems: "center" }}>
                      <span className="skeleton-badge" style={{ width: 50, height: 16 }} />
                      <span className="skeleton-badge" style={{ width: 45, height: 16 }} />
                    </div>
                    <span className="skeleton-line" style={{ width: "85%", height: 14 }} />
                    <span className="skeleton-line" style={{ width: "60%", height: 12 }} />
                    <div style={{ display: "flex", justifyContent: "space-between", alignItems: "center", marginTop: 4 }}>
                      <span className="skeleton-circle" style={{ width: 22, height: 22 }} />
                      <span className="skeleton-line" style={{ width: 40, height: 12 }} />
                    </div>
                  </div>
                ))}
              </div>
            </div>
          ))}
        </div>
      ) : (
        <div className="task-kanban-board">
          {COLUMNS.map((col) => {
            const colTasks = tasks.filter((t) => t.status === col.key);
            return (
              <div
                key={col.key}
                className="task-kanban-column"
                onDragOver={handleDragOver}
                onDrop={(e) => handleDrop(e, col.key)}
              >
                {/* Column Header */}
                <div className="task-kanban-column-header">
                  <div style={{ display: "flex", alignItems: "center", gap: "8px" }}>
                    <span
                      style={{
                        width: "8px",
                        height: "8px",
                        borderRadius: "50%",
                        backgroundColor: col.color,
                      }}
                    />
                    <span className="task-kanban-column-title">{col.label}</span>
                    <span className="task-kanban-count">{colTasks.length}</span>
                  </div>

                  {col.key === "TODO" && (
                    <button
                      type="button"
                      className="btn btn-ghost btn-sm btn-icon"
                      onClick={() => setIsCreateOpen(true)}
                      title="Add task to To Do"
                    >
                      <IconPlus />
                    </button>
                  )}
                </div>

                {/* Column Cards Drop Area */}
                <div className="task-kanban-card-list">
                  {colTasks.length === 0 ? (
                    <div className="task-kanban-empty-drop">
                      Drop tasks here
                    </div>
                  ) : (
                    colTasks.map((t) => {
                      const overdue = isTaskOverdue(t.due_date, t.status);
                      return (
                        <div
                          key={t.id}
                          className={`task-kanban-card ${
                            draggedTaskId === t.id ? "dragging" : ""
                          }`}
                          draggable
                          onDragStart={(e) => handleDragStart(e, t.id)}
                          onClick={() => setSelectedTaskId(t.id)}
                        >
                          {/* Card Top Row */}
                          <div style={{ display: "flex", justifyContent: "space-between", gap: "8px", marginBottom: "6px" }}>
                            <span className={`task-badge ${getPriorityBadgeClass(t.priority)}`}>
                              {t.priority}
                            </span>
                            {overdue && (
                              <span className="task-badge badge-overdue">OVERDUE</span>
                            )}
                          </div>

                          {/* Card Title */}
                          <h4
                            className={`task-kanban-card-title ${
                              t.status === "DONE" ? "task-row-title-done" : ""
                            }`}
                          >
                            {t.title}
                          </h4>

                          {/* Card Meta Footer */}
                          <div className="task-kanban-card-footer">
                            <div style={{ display: "flex", alignItems: "center", gap: "10px", fontSize: "0.78rem" }}>
                              {t.due_date && (
                                <span
                                  style={{
                                    display: "flex",
                                    alignItems: "center",
                                    gap: "4px",
                                    color: overdue ? "var(--danger)" : "var(--text-muted)",
                                  }}
                                >
                                  <IconClock />
                                  {new Date(t.due_date).toLocaleDateString(undefined, {
                                    month: "short",
                                    day: "numeric",
                                  })}
                                </span>
                              )}

                              {t.subtask_total > 0 && (
                                <span
                                  style={{
                                    color: "var(--text-muted)",
                                    display: "flex",
                                    alignItems: "center",
                                    gap: "3px",
                                  }}
                                >
                                  <IconCheckSquare />
                                  {t.subtask_completed}/{t.subtask_total}
                                </span>
                              )}
                            </div>

                            <div className="task-avatar-group">
                              {t.assignees &&
                                t.assignees.slice(0, 3).map((a: TaskAssignee) => {
                                  const name = a.user?.display_name || a.user?.full_name || a.user?.email || "U";
                                  return (
                                    <span
                                      key={a.id}
                                      className="task-avatar"
                                      title={name}
                                    >
                                      {name.slice(0, 2).toUpperCase()}
                                    </span>
                                  );
                                })}
                              {t.assignees && t.assignees.length > 3 && (
                                <span className="task-avatar" style={{ fontSize: "0.65rem" }}>
                                  +{t.assignees.length - 3}
                                </span>
                              )}
                            </div>
                          </div>
                        </div>
                      );
                    })
                  )}
                </div>
              </div>
            );
          })}
        </div>
      )}

      {/* Create Task Modal */}
      <CreateTaskModal
        isOpen={isCreateOpen}
        onClose={() => setIsCreateOpen(false)}
        onSuccess={() => {
          setIsCreateOpen(false);
          fetchTasks();
        }}
      />

      {/* Escalate Task Modal */}
      {escalatingTask && (
        <EscalateTaskModal
          isOpen={!!escalatingTask}
          taskId={escalatingTask.id}
          taskTitle={escalatingTask.title}
          onClose={() => setEscalatingTask(null)}
          onSuccess={() => {
            setEscalatingTask(null);
            fetchTasks();
          }}
        />
      )}

      {/* Task Drawer */}
      <TaskDrawer
        taskId={selectedTaskId}
        isOpen={!!selectedTaskId}
        onClose={() => setSelectedTaskId(null)}
        onTaskUpdated={fetchTasks}
        onEscalateRequest={(taskDetail) => {
          setEscalatingTask(taskDetail);
        }}
      />

      {/* Hold Reason Modal for Kanban (Shared) */}
      <PutTaskOnHoldModal
        isOpen={Boolean(holdTargetTask)}
        taskId={holdTargetTask?.id ?? null}
        taskTitle={holdTargetTask?.title ?? null}
        initialReason={holdTargetTask?.hold_reason ?? ""}
        initialHoldUntil={holdTargetTask?.hold_until ?? ""}
        onClose={() => setHoldTargetTask(null)}
        onConfirm={async ({ taskId, hold_reason, hold_until }: PutTaskOnHoldConfirmPayload) => {
          const updated = await tasksApi.updateTask(taskId, {
            status: "ON_HOLD",
            hold_reason,
            hold_until,
          });
          setTasks((prev) =>
            prev.map((t) =>
              t.id === taskId
                ? {
                    ...t,
                    status: updated.status,
                    hold_reason: updated.hold_reason ?? hold_reason,
                    hold_until: updated.hold_until ?? hold_until,
                  }
                : t
            )
          );
          setHoldTargetTask(null);
          fetchTasks();
        }}
      />
    </div>
  );
};
