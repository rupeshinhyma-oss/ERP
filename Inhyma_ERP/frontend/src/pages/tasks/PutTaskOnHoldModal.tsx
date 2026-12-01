import React, { useEffect, useRef, useState } from "react";

export interface PutTaskOnHoldConfirmPayload {
  taskId: string;
  hold_reason: string;
  hold_until: string | null;
}

interface PutTaskOnHoldModalProps {
  isOpen: boolean;
  taskId: string | null;
  taskTitle?: string | null;
  initialReason?: string | null;
  initialHoldUntil?: string | null;
  onClose: () => void;
  onConfirm: (payload: PutTaskOnHoldConfirmPayload) => Promise<void>;
}

export const PutTaskOnHoldModal: React.FC<PutTaskOnHoldModalProps> = ({
  isOpen,
  taskId,
  taskTitle,
  initialReason,
  initialHoldUntil,
  onClose,
  onConfirm,
}) => {
  const [holdReasonDraft, setHoldReasonDraft] = useState("");
  const [holdUntilDraft, setHoldUntilDraft] = useState("");
  const [validationError, setValidationError] = useState<string | null>(null);
  const [apiError, setApiError] = useState<string | null>(null);
  const [submitting, setSubmitting] = useState(false);

  const submittingRef = useRef(false);
  const reasonInputRef = useRef<HTMLTextAreaElement | null>(null);

  // Reset all state cleanly whenever opened for a task so stale task IDs/drafts never leak
  useEffect(() => {
    if (!isOpen || !taskId) return;
    setHoldReasonDraft(initialReason || "");
    setHoldUntilDraft(initialHoldUntil ? String(initialHoldUntil).slice(0, 10) : "");
    setValidationError(null);
    setApiError(null);
    setSubmitting(false);
    submittingRef.current = false;
  }, [isOpen, taskId, initialReason, initialHoldUntil]);

  // Escape key closes modal when not submitting (capture phase so parent drawer stays open)
  useEffect(() => {
    if (!isOpen || !taskId) return;
    const handleKeyDown = (e: KeyboardEvent) => {
      if (e.key === "Escape" && !submittingRef.current) {
        e.preventDefault();
        e.stopPropagation();
        onClose();
      }
    };
    window.addEventListener("keydown", handleKeyDown, true);
    return () => window.removeEventListener("keydown", handleKeyDown, true);
  }, [isOpen, taskId, onClose]);

  if (!isOpen || !taskId) return null;

  const trimmedReason = holdReasonDraft.trim();
  const hasValidReason = trimmedReason.length > 0;

  const handleClose = () => {
    if (submittingRef.current) return;
    onClose();
  };

  const handleSubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    if (submittingRef.current) return;

    const cleanReason = holdReasonDraft.trim();
    if (!cleanReason) {
      setValidationError("A valid, non-empty hold reason is required when placing a task ON_HOLD.");
      setApiError(null);
      reasonInputRef.current?.focus();
      return;
    }

    setValidationError(null);
    setApiError(null);
    submittingRef.current = true;
    setSubmitting(true);

    try {
      await onConfirm({
        taskId,
        hold_reason: cleanReason,
        hold_until: holdUntilDraft.trim() || null,
      });
    } catch (err: any) {
      const msg =
        err?.response?.data?.detail ||
        err?.message ||
        "Failed to put task on hold. Please try again.";
      setApiError(String(msg));
    } finally {
      submittingRef.current = false;
      setSubmitting(false);
    }
  };

  return (
    <div
      role="dialog"
      aria-modal="true"
      aria-labelledby="put-task-on-hold-title"
      data-testid="put-task-on-hold-modal"
      data-task-id={taskId}
      style={{
        position: "fixed",
        inset: 0,
        background: "rgba(15, 23, 42, 0.55)",
        backdropFilter: "blur(2px)",
        zIndex: 10050,
        display: "flex",
        alignItems: "center",
        justifyContent: "center",
        padding: "16px",
      }}
      onClick={handleClose}
    >
      <div
        style={{
          background: "#ffffff",
          borderRadius: "12px",
          width: "480px",
          maxWidth: "100%",
          padding: "20px",
          boxShadow: "0 20px 30px rgba(0,0,0,0.22)",
          border: "1px solid #fde68a",
        }}
        onClick={(e) => e.stopPropagation()}
      >
        <div
          style={{
            display: "flex",
            alignItems: "center",
            justifyContent: "space-between",
            marginBottom: "10px",
          }}
        >
          <div style={{ display: "flex", alignItems: "center", gap: "8px", minWidth: 0 }}>
            <span style={{ fontSize: "20px" }}>⏸️</span>
            <h3
              id="put-task-on-hold-title"
              style={{ margin: 0, fontSize: "16px", fontWeight: 700, color: "#92400e" }}
            >
              Put Task On Hold
            </h3>
          </div>
          <button
            type="button"
            onClick={handleClose}
            disabled={submitting}
            aria-label="Close"
            style={{
              background: "transparent",
              border: "none",
              fontSize: "18px",
              cursor: submitting ? "not-allowed" : "pointer",
              color: "#92400e",
              lineHeight: 1,
              padding: "4px",
              opacity: submitting ? 0.5 : 1,
            }}
            title="Close"
          >
            ✕
          </button>
        </div>

        {taskTitle && (
          <div
            data-testid="hold-modal-task-context"
            style={{
              fontSize: "12.5px",
              color: "#0f172a",
              background: "#fffbeb",
              border: "1px solid #fde68a",
              borderRadius: "6px",
              padding: "7px 10px",
              marginBottom: "10px",
              fontWeight: 600,
              wordBreak: "break-word",
            }}
          >
            Task: {taskTitle}
          </div>
        )}

        <p style={{ fontSize: "12.5px", color: "#78350f", margin: "0 0 14px" }}>
          Specify a reason for placing this task on hold and an optional expected resume date. All
          assignees and watchers will be notified.
        </p>

        <form onSubmit={handleSubmit} noValidate>
          <div style={{ display: "flex", flexDirection: "column", gap: "12px" }}>
            <div>
              <label
                htmlFor="hold-reason-input"
                style={{
                  display: "block",
                  fontSize: "12px",
                  fontWeight: 600,
                  color: "#334155",
                  marginBottom: "4px",
                }}
              >
                Reason for Hold <span style={{ color: "#ef4444" }}>*</span>
              </label>
              <textarea
                ref={reasonInputRef}
                id="hold-reason-input"
                data-testid="hold-reason-input"
                rows={3}
                required
                aria-required="true"
                aria-invalid={Boolean(validationError)}
                disabled={submitting}
                placeholder="e.g. Awaiting client review, pending vendor delivery, external blocker..."
                value={holdReasonDraft}
                onChange={(e) => {
                  const val = e.target.value;
                  setHoldReasonDraft(val);
                  if (validationError && val.trim()) {
                    setValidationError(null);
                  }
                }}
                style={{
                  width: "100%",
                  padding: "8px 10px",
                  borderRadius: "6px",
                  border: `1px solid ${validationError ? "#ef4444" : "#cbd5e1"}`,
                  fontSize: "13px",
                  boxSizing: "border-box",
                }}
              />
              {validationError && (
                <div
                  role="alert"
                  data-testid="hold-validation-error"
                  style={{
                    marginTop: "4px",
                    fontSize: "12px",
                    color: "#dc2626",
                    fontWeight: 500,
                  }}
                >
                  {validationError}
                </div>
              )}
            </div>

            <div>
              <label
                htmlFor="hold-until-input"
                style={{
                  display: "block",
                  fontSize: "12px",
                  fontWeight: 600,
                  color: "#334155",
                  marginBottom: "4px",
                }}
              >
                Hold Until Date (Optional)
              </label>
              <input
                id="hold-until-input"
                data-testid="hold-until-input"
                type="date"
                disabled={submitting}
                value={holdUntilDraft}
                onChange={(e) => setHoldUntilDraft(e.target.value)}
                style={{
                  width: "100%",
                  padding: "7px 10px",
                  borderRadius: "6px",
                  border: "1px solid #cbd5e1",
                  fontSize: "13px",
                  boxSizing: "border-box",
                }}
              />
            </div>

            {apiError && (
              <div
                role="alert"
                data-testid="hold-api-error"
                style={{
                  padding: "8px 10px",
                  borderRadius: "6px",
                  background: "#fef2f2",
                  border: "1px solid #fecaca",
                  color: "#b91c1c",
                  fontSize: "12.5px",
                  fontWeight: 500,
                }}
              >
                {apiError}
              </div>
            )}

            <div
              style={{
                display: "flex",
                justifyContent: "flex-end",
                gap: "8px",
                marginTop: "6px",
              }}
            >
              <button
                type="button"
                className="btn btn-secondary"
                data-testid="hold-cancel-btn"
                onClick={handleClose}
                disabled={submitting}
              >
                Cancel
              </button>
              <button
                type="submit"
                className="btn btn-primary"
                data-testid="hold-confirm-btn"
                aria-disabled={!hasValidReason || submitting}
                disabled={submitting}
                style={{
                  background: "#d97706",
                  borderColor: "#b45309",
                  opacity: !hasValidReason || submitting ? 0.65 : 1,
                }}
              >
                {submitting ? "Saving..." : "Confirm On Hold"}
              </button>
            </div>
          </div>
        </form>
      </div>
    </div>
  );
};
