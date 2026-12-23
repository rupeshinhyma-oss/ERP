/**
 * Shared UI Primitives for ERP_Main Control Plane.
 *
 * Implements StatusBadge, Banners, Modals, Loading Spinners, Skeletons,
 * and Empty States matching Yinglima/Inhyma ERP styles.
 */

import { useEffect, useRef, type CSSProperties, type ReactNode } from "react";
import { isAbortError, errorMessage } from "@/lib/api";
import { useBodyScrollLock } from "@/lib/hooks";
import { useToast } from "@/lib/toast";
import { IconAlertTriangle, IconX } from "./icons";

/* ------------------------------------------------------------------ */
/* Banners -> Floating Toast Notifications Standard                   */
/* ------------------------------------------------------------------ */

export function ErrorBanner({ error }: { error: unknown }) {
  const showToast = useToast();
  const lastErrorRef = useRef<unknown>(null);

  useEffect(() => {
    if (!error || isAbortError(error)) return;
    if (error !== lastErrorRef.current) {
      lastErrorRef.current = error;
      showToast(errorMessage(error), "error");
    }
  }, [error, showToast]);

  if (!error || isAbortError(error)) return null;
  return (
    <div
      className="error-banner"
      role="alert"
      style={{
        position: "absolute",
        width: "1px",
        height: "1px",
        padding: 0,
        margin: "-1px",
        overflow: "hidden",
        clip: "rect(0, 0, 0, 0)",
        whiteSpace: "nowrap",
        border: 0,
      }}
    >
      {errorMessage(error)}
    </div>
  );
}

export function SuccessBanner({ message }: { message?: string | null }) {
  const showToast = useToast();
  const lastMsgRef = useRef<string | null>(null);

  useEffect(() => {
    if (!message) return;
    if (message !== lastMsgRef.current) {
      lastMsgRef.current = message;
      showToast(message, "success");
    }
  }, [message, showToast]);

  if (!message) return null;
  return (
    <div
      className="success-banner"
      role="status"
      style={{
        position: "absolute",
        width: "1px",
        height: "1px",
        padding: 0,
        margin: "-1px",
        overflow: "hidden",
        clip: "rect(0, 0, 0, 0)",
        whiteSpace: "nowrap",
        border: 0,
      }}
    >
      {message}
    </div>
  );
}

export function Banner({
  error,
  success,
}: {
  error?: unknown;
  success?: string | null;
}) {
  return (
    <>
      <ErrorBanner error={error} />
      {!error && <SuccessBanner message={success} />}
    </>
  );
}

/* ------------------------------------------------------------------ */
/* Badges                                                             */
/* ------------------------------------------------------------------ */

export function StatusBadge({ status, isActive }: { status?: string | null; isActive?: boolean }) {
  const s = (status || "").toUpperCase();
  let cls = "badge-inactive";
  let display = status || "Inactive";

  if (s === "ACTIVE" || s === "ROUTED" || s === "MATCHED" || s === "AVAILABLE" || (isActive === true && !s)) {
    cls = "badge-active";
    display = s === "ROUTED" ? "Routed" : s === "MATCHED" ? "Matched" : s === "AVAILABLE" ? "Available" : "Active";
  } else if (s === "SUSPENDED" || s === "DEAD_LETTERED" || s === "DEAD_LETTER" || s === "FAILED") {
    cls = "badge-danger";
    display = s === "DEAD_LETTERED" || s === "DEAD_LETTER" ? "Dead Letter" : s === "FAILED" ? "Failed" : "Suspended";
  } else if (s === "DECOMMISSIONED" || s === "REVOKED" || s === "IGNORED" || s === "UNKNOWN" || s === "NOT_YET_SUPPORTED") {
    cls = "badge-neutral";
    display = s === "DECOMMISSIONED" ? "Decommissioned" : s === "REVOKED" ? "Revoked" : s === "IGNORED" ? "Ignored" : s === "NOT_YET_SUPPORTED" ? "Not Yet Supported" : "Unknown";
  } else if (s === "PENDING" || s === "PROCESSING" || s === "RUNNING" || s === "RECEIVED" || s === "STALE" || s === "RECONCILIATION_REQUIRED") {
    cls = "badge-warning";
    display = s === "PROCESSING" || s === "RUNNING" ? "Processing" : s === "RECEIVED" ? "Received" : s === "STALE" ? "Stale" : s === "RECONCILIATION_REQUIRED" ? "Reconcile Req" : "Pending";
  } else if (s === "RESOLVED" || s === "PUBLISHED" || s === "PROCESSED" || s === "COMPLETED" || s === "HEALTHY") {
    cls = "badge-active";
    display = s === "PUBLISHED" ? "Published" : s === "PROCESSED" ? "Processed" : s === "COMPLETED" ? "Completed" : s === "HEALTHY" ? "Healthy" : "Resolved";
  } else if (s === "CONFLICT" || s === "AMBIGUOUS_MATCH") {
    cls = "badge-danger";
    display = s === "AMBIGUOUS_MATCH" ? "Ambiguous Match" : "Conflict";
  } else if (s === "INACTIVE" || isActive === false) {
    cls = "badge-inactive";
    display = "Inactive";
  }

  return <span className={`badge ${cls}`}>{display}</span>;
}

/* ------------------------------------------------------------------ */
/* Modal / Drawer                                                     */
/* ------------------------------------------------------------------ */

export interface ModalProps {
  open?: boolean;
  isOpen?: boolean;
  title?: ReactNode;
  subtitle?: ReactNode;
  headerAction?: ReactNode;
  onClose: () => void;
  children: ReactNode;
  variant?: "drawer" | "center";
  cardClassName?: string;
  cardStyle?: CSSProperties;
  bodyClassName?: string;
  bodyStyle?: CSSProperties;
  footer?: ReactNode;
  backdropStyle?: CSSProperties;
  zIndex?: number;
  showHeader?: boolean;
  locked?: boolean;
}

export function Modal({
  open,
  isOpen,
  title,
  subtitle,
  headerAction,
  onClose,
  children,
  variant = "drawer",
  cardClassName = "",
  cardStyle,
  bodyClassName = "",
  bodyStyle,
  footer,
  backdropStyle,
  zIndex,
  showHeader = true,
  locked = false,
}: ModalProps) {
  const isModalOpen = Boolean(open ?? isOpen);
  useBodyScrollLock(isModalOpen);

  useEffect(() => {
    if (!isModalOpen || locked) return;
    const handleKeyDown = (e: KeyboardEvent) => {
      if (e.key === "Escape") {
        e.preventDefault();
        onClose();
      }
    };
    window.addEventListener("keydown", handleKeyDown);
    return () => window.removeEventListener("keydown", handleKeyDown);
  }, [isModalOpen, locked, onClose]);

  if (!isModalOpen) return null;

  const isCenter = variant === "center";
  const backdropClasses = `modal-backdrop ${isCenter ? "modal-centered-backdrop modal-backdrop-center" : ""}`.trim();
  const cardClasses = `modal-card ${isCenter ? "modal-dialog-card modal-card-center" : "modal-card-drawer"} ${cardClassName}`.trim();

  return (
    <div
      className={backdropClasses}
      style={{
        ...(isCenter ? { display: "flex", justifyContent: "center", alignItems: "center", padding: "20px" } : {}),
        ...(zIndex ? { zIndex } : {}),
        ...backdropStyle,
      }}
      onClick={(e) => {
        if (!locked && e.target === e.currentTarget) {
          onClose();
        }
      }}
    >
      <div
        className={cardClasses}
        style={cardStyle}
      >
        {showHeader && (
          <div className="modal-header">
            <div style={{ minWidth: 0, flex: 1, marginRight: "16px" }}>
              <h3 className="modal-title" style={{ margin: 0 }}>{title}</h3>
              {subtitle && (
                <div style={{ fontSize: "12px", color: "var(--color-muted)", marginTop: "2px" }}>
                  {subtitle}
                </div>
              )}
            </div>
            <div style={{ display: "flex", alignItems: "center", gap: "8px", flexShrink: 0 }}>
              {headerAction}
              {!locked && (
                <button
                  type="button"
                  className="modal-close"
                  onClick={onClose}
                  aria-label="Close dialog"
                  title="Close"
                >
                  <IconX width={18} height={18} />
                </button>
              )}
            </div>
          </div>
        )}
        <div className={`modal-body ${bodyClassName}`.trim()} style={bodyStyle}>{children}</div>
        {footer && <div className="modal-footer">{footer}</div>}
      </div>
    </div>
  );
}

/* ------------------------------------------------------------------ */
/* Confirm Dialog                                                     */
/* ------------------------------------------------------------------ */

export function ConfirmDialog({
  open,
  title = "Are you sure?",
  message,
  confirmLabel = "Confirm",
  cancelLabel = "Cancel",
  onConfirm,
  onCancel,
  danger = false,
  loading = false,
}: {
  open: boolean;
  title?: string;
  message: ReactNode;
  confirmLabel?: string;
  cancelLabel?: string;
  onConfirm: () => void;
  onCancel: () => void;
  danger?: boolean;
  loading?: boolean;
}) {
  return (
    <Modal open={open} onClose={onCancel} variant="center" title={title} locked={loading} cardStyle={{ maxWidth: "440px" }} zIndex={3000}>
      <div style={{ marginBottom: "20px", color: "var(--color-text-secondary)", fontSize: "14px", lineHeight: 1.5 }}>
        {message}
      </div>
      <div style={{ display: "flex", justifyContent: "flex-end", gap: "10px" }}>
        <button type="button" className="btn btn-secondary" onClick={onCancel} disabled={loading}>
          {cancelLabel}
        </button>
        <button
          type="button"
          className={`btn ${danger ? "btn-danger" : "btn-primary"}`}
          onClick={onConfirm}
          disabled={loading}
        >
          {loading ? "Processing..." : confirmLabel}
        </button>
      </div>
    </Modal>
  );
}

/* ------------------------------------------------------------------ */
/* Loading States & Skeletons                                         */
/* ------------------------------------------------------------------ */

export function LoadingSpinner({ text = "Loading..." }: { text?: string }) {
  return (
    <div style={{ display: "flex", flexDirection: "column", alignItems: "center", justifyContent: "center", padding: "48px 0" }}>
      <div className="spinner" style={{ width: "32px", height: "32px", marginBottom: "12px" }} />
      <span style={{ color: "var(--color-muted)", fontSize: "14px" }}>{text}</span>
    </div>
  );
}

export {
  SkeletonLine,
  SkeletonCircle,
  SkeletonBox,
  SkeletonStatCard,
  SkeletonStatGrid,
  SkeletonFleetCard,
  SkeletonFleetGrid,
  SkeletonTable,
  SkeletonTabs,
  SkeletonDashboard,
  SkeletonPage,
} from "./Skeleton";


/* ------------------------------------------------------------------ */
/* Empty State                                                        */
/* ------------------------------------------------------------------ */

export function EmptyState({
  title = "No records found",
  description,
  icon,
  action,
}: {
  title?: string;
  description?: string;
  icon?: ReactNode;
  action?: ReactNode;
}) {
  return (
    <div className="empty-state" style={{ textAlign: "center", padding: "48px 24px" }}>
      <div style={{ fontSize: "36px", color: "var(--color-muted)", marginBottom: "12px" }}>
        {icon || <IconAlertTriangle width={40} height={40} style={{ margin: "0 auto", opacity: 0.6 }} />}
      </div>
      <h3 style={{ margin: "0 0 6px", fontSize: "16px", fontWeight: 700, color: "var(--color-text)" }}>
        {title}
      </h3>
      {description && (
        <p style={{ margin: "0 0 16px", color: "var(--color-muted)", fontSize: "13px", maxWidth: "420px", marginLeft: "auto", marginRight: "auto" }}>
          {description}
        </p>
      )}
      {action && <div>{action}</div>}
    </div>
  );
}
