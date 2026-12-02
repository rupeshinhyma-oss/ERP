import React, { useEffect, useRef, useState, useCallback } from "react";
import { feedApi } from "@/lib/feedApi";
import { errorMessage, isAbortError } from "@/lib/api";
import { useToast } from "@/lib/toast";
import type { FeedMediaItem } from "@/types/feed";

export const FEED_ATTACHMENT_ACCEPT =
  ".png,.jpg,.jpeg,.webp,.gif,.pdf,.doc,.docx,.xls,.xlsx,.ppt,.pptx,.csv,.txt,.zip,.mp3,.wav,.ogg,.m4a,.aac,.mp4,.webm,.mov";

export function formatMediaBytes(bytes: number): string {
  if (!bytes || bytes <= 0) return "0 B";
  const k = 1024;
  const sizes = ["B", "KB", "MB", "GB"];
  const i = Math.min(sizes.length - 1, Math.floor(Math.log(bytes) / Math.log(k)));
  return `${parseFloat((bytes / Math.pow(k, i)).toFixed(1))} ${sizes[i]}`;
}

export function formatVoiceDuration(seconds?: number | null): string | null {
  if (typeof seconds !== "number" || !Number.isFinite(seconds) || seconds <= 0) {
    return null;
  }
  const mins = Math.floor(seconds / 60);
  const secs = Math.floor(seconds % 60);
  return `${mins}:${secs.toString().padStart(2, "0")}`;
}

function getFileExtension(fileName: string): string {
  const parts = (fileName || "").split(".");
  return parts.length > 1 ? (parts.pop() || "").toLowerCase() : "";
}

function isRasterImage(item: FeedMediaItem): boolean {
  const ext = getFileExtension(item.file_name);
  const mime = (item.file_type || "").toLowerCase();
  if (ext === "svg" || mime.includes("svg")) return false;
  return (
    ["png", "jpg", "jpeg", "webp", "gif"].includes(ext) ||
    (mime.startsWith("image/") && !mime.includes("svg"))
  );
}

function isPdfItem(item: FeedMediaItem): boolean {
  return getFileExtension(item.file_name) === "pdf" || item.file_type === "application/pdf";
}

function isVideoItem(item: FeedMediaItem): boolean {
  const ext = getFileExtension(item.file_name);
  return ["mp4", "mov"].includes(ext) || (item.file_type || "").startsWith("video/");
}

function isAudioItem(item: FeedMediaItem): boolean {
  const ext = getFileExtension(item.file_name);
  return (
    item.media_kind === "VOICE_NOTE" ||
    ["mp3", "wav", "ogg", "m4a", "aac", "opus"].includes(ext) ||
    (item.file_type || "").startsWith("audio/")
  );
}

function getBadgeStyle(item: FeedMediaItem): { label: string; bg: string; color: string } {
  const ext = getFileExtension(item.file_name);
  const mime = (item.file_type || "").toLowerCase();
  if (ext === "pdf" || mime.includes("pdf")) {
    return { label: "PDF", bg: "rgba(239, 68, 68, 0.12)", color: "#dc2626" };
  }
  if (isRasterImage(item)) {
    return { label: "IMG", bg: "rgba(59, 130, 246, 0.12)", color: "#2563eb" };
  }
  if (["xls", "xlsx", "csv"].includes(ext) || mime.includes("sheet") || mime.includes("excel")) {
    return { label: "XLS", bg: "rgba(16, 185, 129, 0.12)", color: "#059669" };
  }
  if (["doc", "docx", "txt"].includes(ext) || mime.includes("word")) {
    return { label: "DOC", bg: "rgba(99, 102, 241, 0.12)", color: "#4f46e5" };
  }
  if (["ppt", "pptx"].includes(ext) || mime.includes("presentation")) {
    return { label: "PPT", bg: "rgba(249, 115, 22, 0.12)", color: "#ea580c" };
  }
  if (ext === "zip" || mime.includes("zip")) {
    return { label: "ZIP", bg: "rgba(245, 158, 11, 0.12)", color: "#d97706" };
  }
  if (isAudioItem(item)) {
    return { label: "AUDIO", bg: "rgba(139, 92, 246, 0.12)", color: "#7c3aed" };
  }
  if (isVideoItem(item)) {
    return { label: "VID", bg: "rgba(14, 165, 233, 0.12)", color: "#0284c7" };
  }
  return { label: "FILE", bg: "rgba(100, 116, 139, 0.12)", color: "#475569" };
}

const INVALID_AUDIO_RESPONSE_MIMES = new Set([
  "text/html",
  "application/json",
  "text/plain",
  "application/xml",
  "text/xml",
  "application/xhtml+xml",
]);

function isInvalidAudioResponseMime(rawMime?: string | null): boolean {
  const clean = (rawMime || "").split(";")[0].trim().toLowerCase();
  return Boolean(clean && INVALID_AUDIO_RESPONSE_MIMES.has(clean));
}

function describePlaybackMediaError(code?: number | null): string {
  switch (code) {
    case 1:
      return "Playback was interrupted. Click play or Retry to load again.";
    case 2:
      return "Audio loading failed unexpectedly. Click Retry to reload.";
    case 3:
      return "Unable to decode this voice note. Click Retry or download it.";
    case 4:
      return "This voice note format is not supported by your browser.";
    default:
      return "Unable to play this voice note in your browser.";
  }
}

function resolveExpectedBlobMime(item: FeedMediaItem, fetchedType: string): string {
  const cleanFetched = (fetchedType || "").split(";")[0].trim().toLowerCase();
  if (cleanFetched && cleanFetched !== "application/octet-stream") {
    if (item.media_kind === "VOICE_NOTE" && cleanFetched === "video/webm") {
      return "audio/webm";
    }
    if (item.media_kind === "VOICE_NOTE" && cleanFetched === "video/mp4") {
      return "audio/mp4";
    }
    return cleanFetched;
  }
  const declared = (item.file_type || "").split(";")[0].trim().toLowerCase();
  if (declared && declared !== "application/octet-stream") {
    return declared;
  }
  const ext = getFileExtension(item.file_name);
  if (ext === "webm") return item.media_kind === "VOICE_NOTE" ? "audio/webm" : "video/webm";
  if (ext === "ogg" || ext === "opus") return "audio/ogg";
  if (ext === "m4a" || ext === "mp4") return item.media_kind === "VOICE_NOTE" ? "audio/mp4" : "video/mp4";
  if (ext === "mp3") return "audio/mpeg";
  if (ext === "wav") return "audio/wav";
  if (ext === "aac") return "audio/aac";
  return fetchedType || "application/octet-stream";
}

/**
 * Custom hook that resolves an authenticated Feed media URL to a local browser
 * object URL (`blob:...`) with automatic revocation on unmount and validation
 * that error responses (HTML/JSON/empty) are never silently passed to `<audio>`.
 */
function useAuthenticatedBlobUrl(item: FeedMediaItem | null, enabled = true) {
  const [blobUrl, setBlobUrl] = useState<string | null>(item?.local_preview_url || null);
  const [loading, setLoading] = useState<boolean>(false);
  const [error, setError] = useState<string | null>(null);
  const [retryTick, setRetryTick] = useState(0);
  const latestItemRef = useRef<FeedMediaItem | null>(item);
  latestItemRef.current = item;

  useEffect(() => {
    const activeItem = latestItemRef.current;
    if (!activeItem || !enabled) {
      setBlobUrl(activeItem?.local_preview_url || null);
      setLoading(false);
      setError(null);
      return;
    }

    if (activeItem.local_preview_url) {
      setBlobUrl(activeItem.local_preview_url);
      setLoading(false);
      setError(null);
      return;
    }

    if (typeof feedApi.fetchMediaBlob !== "function" || typeof URL.createObjectURL !== "function") {
      return;
    }

    const controller = new AbortController();
    let createdUrl: string | null = null;
    setBlobUrl(null);
    setLoading(true);
    setError(null);

    feedApi
      .fetchMediaBlob(activeItem.download_url, controller.signal)
      .then((res) => {
        if (controller.signal.aborted) return;
        const blob = res?.blob;
        const headerMime = (res as { contentType?: string | null })?.contentType || blob?.type || "";
        if (!blob || blob.size === 0) {
          setError("Media file is empty or unreadable.");
          return;
        }
        if (
          activeItem.media_kind === "VOICE_NOTE" &&
          (isInvalidAudioResponseMime(headerMime) || isInvalidAudioResponseMime(blob.type))
        ) {
          setError("Server returned an invalid audio response. Please try again.");
          return;
        }
        const targetMime = resolveExpectedBlobMime(activeItem, blob.type || headerMime);
        const normalizedBlob =
          targetMime && blob.type !== targetMime
            ? new Blob([blob], { type: targetMime })
            : blob;
        createdUrl = URL.createObjectURL(normalizedBlob);
        setBlobUrl(createdUrl);
      })
      .catch((err) => {
        if (controller.signal.aborted || isAbortError(err)) return;
        setError(errorMessage(err) || "Unable to load media.");
      })
      .finally(() => {
        if (!controller.signal.aborted) {
          setLoading(false);
        }
      });

    return () => {
      controller.abort();
      if (createdUrl) {
        URL.revokeObjectURL(createdUrl);
      }
    };
  }, [item?.id, item?.download_url, item?.local_preview_url, enabled, retryTick]);

  const retry = useCallback(() => setRetryTick((t) => t + 1), []);

  return { blobUrl, loading, error, retry };
}

export type FeedMediaVariant = "card" | "own-bubble" | "incoming-bubble" | "composer";

interface VoicePlayerProps {
  item: FeedMediaItem;
  variant: FeedMediaVariant;
  onRemove?: (item: FeedMediaItem) => void;
  disabled?: boolean;
  onDownload: (item: FeedMediaItem) => void;
}

const FeedVoiceNotePlayer: React.FC<VoicePlayerProps> = ({
  item,
  variant,
  onRemove,
  disabled = false,
  onDownload,
}) => {
  const { blobUrl, loading, error, retry } = useAuthenticatedBlobUrl(item, true);
  const [playbackError, setPlaybackError] = useState<string | null>(null);
  const hasEndedRef = useRef<boolean>(false);
  const probeCleanupRef = useRef<(() => void) | null>(null);
  const durationLabel = formatVoiceDuration(item.duration_seconds);

  const cancelDurationProbe = useCallback(() => {
    if (probeCleanupRef.current) {
      probeCleanupRef.current();
      probeCleanupRef.current = null;
    }
  }, []);

  useEffect(() => {
    setPlaybackError(null);
    hasEndedRef.current = false;
    cancelDurationProbe();
    return () => {
      cancelDurationProbe();
    };
  }, [blobUrl, cancelDurationProbe]);

  const handleLoadedMetadata = (e: React.SyntheticEvent<HTMLAudioElement>) => {
    const el = e.currentTarget;
    if (el.duration !== Infinity || !el.paused || probeCleanupRef.current) {
      return;
    }
    // Paused-only seek probe for legacy durationless WebM clips; cancelled immediately
    // on play so it can never yank currentTime back to 0 during playback.
    let active = true;
    const cleanup = () => {
      active = false;
      el.removeEventListener("seeked", onSeeked);
      el.removeEventListener("play", cleanup);
      if (probeCleanupRef.current === cleanup) {
        probeCleanupRef.current = null;
      }
    };
    const onSeeked = () => {
      if (!active) return;
      const stillPaused = el.paused;
      cleanup();
      if (stillPaused) {
        try {
          el.currentTime = 0;
        } catch {
          // Ignore seek reset errors
        }
      }
    };
    probeCleanupRef.current = cleanup;
    el.addEventListener("seeked", onSeeked, { once: true });
    el.addEventListener("play", cleanup, { once: true });
    try {
      el.currentTime = 1e101;
    } catch {
      cleanup();
    }
  };

  const handlePlay = (e: React.SyntheticEvent<HTMLAudioElement>) => {
    const el = e.currentTarget;
    cancelDurationProbe();
    setPlaybackError(null);
    if (
      hasEndedRef.current ||
      el.ended ||
      (Number.isFinite(el.duration) && el.duration > 0 && el.currentTime >= el.duration - 0.05)
    ) {
      hasEndedRef.current = false;
      try {
        el.currentTime = 0;
      } catch {
        // Ignore seek reset error on replay
      }
    }
  };

  const handleEnded = () => {
    hasEndedRef.current = true;
  };

  const handleRetry = () => {
    setPlaybackError(null);
    hasEndedRef.current = false;
    cancelDurationProbe();
    retry();
  };

  const displayError = error || playbackError;

  return (
    <div
      className={`feed-voice-card feed-media-variant-${variant}`}
      data-testid={`feed-voice-note-${item.id}`}
    >
      <div className="feed-voice-card-header">
        <div className="feed-voice-label-group">
          <span className="feed-voice-mic-badge" aria-hidden="true">
            <svg width="13" height="13" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2.2">
              <path d="M12 2a3 3 0 0 0-3 3v7a3 3 0 0 0 6 0V5a3 3 0 0 0-3-3Z" />
              <path d="M19 10v2a7 7 0 0 1-14 0v-2" />
              <line x1="12" y1="19" x2="12" y2="22" />
            </svg>
          </span>
          <span className="feed-voice-title">Voice Note</span>
          {durationLabel && <span className="feed-voice-duration">{durationLabel}</span>}
          <span className="feed-voice-size">{formatMediaBytes(item.file_size)}</span>
        </div>

        <div className="feed-media-item-actions">
          {!onRemove && (
            <button
              type="button"
              className="feed-media-icon-btn"
              onClick={() => onDownload(item)}
              title={`Download ${item.file_name}`}
              aria-label={`Download ${item.file_name}`}
              data-testid={`download-media-${item.id}`}
            >
              <svg width="13" height="13" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2">
                <path d="M21 15v4a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-4" />
                <polyline points="7 10 12 15 17 10" />
                <line x1="12" y1="15" x2="12" y2="3" />
              </svg>
            </button>
          )}
          {onRemove && (
            <button
              type="button"
              className="feed-media-icon-btn remove"
              onClick={() => onRemove(item)}
              disabled={disabled}
              title="Remove voice note"
              aria-label={`Remove ${item.file_name}`}
              data-testid={`remove-media-${item.id}`}
            >
              ×
            </button>
          )}
        </div>
      </div>

      <div className="feed-voice-player-body">
        {loading ? (
          <div className="feed-voice-status">Loading audio...</div>
        ) : displayError ? (
          <div className="feed-voice-status error">
            <span>{displayError}</span>
            <button type="button" className="feed-voice-retry-btn" onClick={handleRetry}>
              Retry
            </button>
          </div>
        ) : blobUrl ? (
          <audio
            src={blobUrl}
            controls
            preload="auto"
            onLoadedMetadata={handleLoadedMetadata}
            onPlay={handlePlay}
            onEnded={handleEnded}
            onError={(e) =>
              setPlaybackError(describePlaybackMediaError(e.currentTarget.error?.code))
            }
            className="feed-voice-audio-el"
            data-testid={`feed-voice-audio-${item.id}`}
          />
        ) : (
          <div className="feed-voice-status">Audio ready</div>
        )}
      </div>
    </div>
  );
};

interface AttachmentCardProps {
  item: FeedMediaItem;
  variant: FeedMediaVariant;
  onPreview: (item: FeedMediaItem) => void;
  onDownload: (item: FeedMediaItem) => void;
  onRemove?: (item: FeedMediaItem) => void;
  disabled?: boolean;
}

const FeedAttachmentCard: React.FC<AttachmentCardProps> = ({
  item,
  variant,
  onPreview,
  onDownload,
  onRemove,
  disabled = false,
}) => {
  const isImage = isRasterImage(item);
  const { blobUrl } = useAuthenticatedBlobUrl(item, isImage);
  const badge = getBadgeStyle(item);

  return (
    <div
      className={`feed-attachment-card feed-media-variant-${variant}`}
      data-testid={`feed-attachment-${item.id}`}
    >
      {isImage && blobUrl && (
        <button
          type="button"
          className="feed-attachment-thumb-btn"
          onClick={() => onPreview(item)}
          title={`Preview ${item.file_name}`}
        >
          <img src={blobUrl} alt={item.file_name} className="feed-attachment-thumb" />
        </button>
      )}

      <div className="feed-attachment-row">
        <button
          type="button"
          className="feed-attachment-main"
          onClick={() => onPreview(item)}
          title={`Preview ${item.file_name}`}
        >
          <span
            className="feed-attachment-type-badge"
            style={{ background: badge.bg, color: badge.color }}
          >
            {badge.label}
          </span>
          <span className="feed-attachment-meta">
            <span className="feed-attachment-name">{item.file_name}</span>
            <span className="feed-attachment-size">{formatMediaBytes(item.file_size)}</span>
          </span>
        </button>

        <div className="feed-media-item-actions">
          {!onRemove && (
            <button
              type="button"
              className="feed-media-icon-btn"
              onClick={() => onDownload(item)}
              title={`Download ${item.file_name}`}
              aria-label={`Download ${item.file_name}`}
              data-testid={`download-media-${item.id}`}
            >
              <svg width="13" height="13" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2">
                <path d="M21 15v4a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-4" />
                <polyline points="7 10 12 15 17 10" />
                <line x1="12" y1="15" x2="12" y2="3" />
              </svg>
            </button>
          )}
          {onRemove && (
            <button
              type="button"
              className="feed-media-icon-btn remove"
              onClick={() => onRemove(item)}
              disabled={disabled}
              title="Remove attachment"
              aria-label={`Remove ${item.file_name}`}
              data-testid={`remove-media-${item.id}`}
            >
              ×
            </button>
          )}
        </div>
      </div>
    </div>
  );
};

interface FeedMediaGalleryProps {
  attachments?: FeedMediaItem[];
  voiceNotes?: FeedMediaItem[];
  variant?: FeedMediaVariant;
  onRemove?: (item: FeedMediaItem) => void;
  disabled?: boolean;
}

export const FeedMediaGallery: React.FC<FeedMediaGalleryProps> = ({
  attachments = [],
  voiceNotes = [],
  variant = "card",
  onRemove,
  disabled = false,
}) => {
  const showToast = useToast();
  const [previewItem, setPreviewItem] = useState<FeedMediaItem | null>(null);
  const { blobUrl: previewBlobUrl, loading: previewLoading, error: previewError } =
    useAuthenticatedBlobUrl(previewItem, Boolean(previewItem));

  useEffect(() => {
    if (!previewItem) return;
    const onKeyDown = (e: KeyboardEvent) => {
      if (e.key === "Escape") setPreviewItem(null);
    };
    window.addEventListener("keydown", onKeyDown);
    return () => window.removeEventListener("keydown", onKeyDown);
  }, [previewItem]);

  const handleDownload = useCallback(
    async (item: FeedMediaItem) => {
      try {
        let objectUrl = item.local_preview_url || null;
        let shouldRevoke = false;
        if (!objectUrl) {
          const { blob } = await feedApi.fetchMediaBlob(`${item.download_url}?download=1`);
          objectUrl = URL.createObjectURL(blob);
          shouldRevoke = true;
        }
        const link = document.createElement("a");
        link.href = objectUrl;
        link.download = item.file_name || "download";
        document.body.appendChild(link);
        link.click();
        link.remove();
        if (shouldRevoke) {
          setTimeout(() => URL.revokeObjectURL(objectUrl!), 1500);
        }
      } catch (err) {
        showToast(errorMessage(err) || "Failed to download attachment.", "error");
      }
    },
    [showToast]
  );

  if ((!attachments || attachments.length === 0) && (!voiceNotes || voiceNotes.length === 0)) {
    return null;
  }

  return (
    <>
      <div className={`feed-media-gallery feed-media-gallery-${variant}`}>
        {voiceNotes.length > 0 && (
          <div className="feed-voice-list">
            {voiceNotes.map((vn) => (
              <FeedVoiceNotePlayer
                key={vn.id}
                item={vn}
                variant={variant}
                onRemove={onRemove}
                disabled={disabled}
                onDownload={(it) => void handleDownload(it)}
              />
            ))}
          </div>
        )}

        {attachments.length > 0 && (
          <div className="feed-attachments-grid">
            {attachments.map((att) => (
              <FeedAttachmentCard
                key={att.id}
                item={att}
                variant={variant}
                onPreview={setPreviewItem}
                onDownload={(it) => void handleDownload(it)}
                onRemove={onRemove}
                disabled={disabled}
              />
            ))}
          </div>
        )}
      </div>

      {/* Authenticated Attachment Preview Modal */}
      {previewItem && (
        <div
          className="feed-modal-backdrop"
          onClick={() => setPreviewItem(null)}
          data-testid="feed-media-preview-modal"
        >
          <div
            className="feed-modal-dialog feed-media-preview-dialog"
            onClick={(e) => e.stopPropagation()}
          >
            <div className="feed-modal-header">
              <div style={{ minWidth: 0 }}>
                <h3
                  style={{
                    margin: 0,
                    fontSize: "14px",
                    overflow: "hidden",
                    textOverflow: "ellipsis",
                    whiteSpace: "nowrap",
                  }}
                >
                  {previewItem.file_name}
                </h3>
                <div style={{ fontSize: "11.5px", color: "#64748b" }}>
                  {formatMediaBytes(previewItem.file_size)}
                </div>
              </div>
              <div style={{ display: "flex", alignItems: "center", gap: "8px" }}>
                <button
                  type="button"
                  className="btn btn-secondary btn-sm"
                  onClick={() => void handleDownload(previewItem)}
                >
                  Download
                </button>
                <button
                  type="button"
                  className="feed-modal-close-btn"
                  onClick={() => setPreviewItem(null)}
                  aria-label="Close preview"
                >
                  &times;
                </button>
              </div>
            </div>

            <div className="feed-media-preview-body">
              {previewLoading ? (
                <div style={{ padding: "32px", color: "#64748b", fontSize: "13px" }}>
                  Loading preview...
                </div>
              ) : previewError ? (
                <div style={{ padding: "32px", color: "#dc2626", fontSize: "13px" }}>
                  {previewError}
                </div>
              ) : previewBlobUrl && isRasterImage(previewItem) ? (
                <img
                  src={previewBlobUrl}
                  alt={previewItem.file_name}
                  className="feed-media-preview-img"
                />
              ) : previewBlobUrl && isVideoItem(previewItem) ? (
                <video
                  src={previewBlobUrl}
                  controls
                  className="feed-media-preview-video"
                />
              ) : previewBlobUrl && isAudioItem(previewItem) ? (
                <audio src={previewBlobUrl} controls style={{ width: "100%", maxWidth: "460px" }} />
              ) : previewBlobUrl && isPdfItem(previewItem) ? (
                <iframe
                  src={previewBlobUrl}
                  title={previewItem.file_name}
                  className="feed-media-preview-pdf"
                />
              ) : (
                <div style={{ textAlign: "center", padding: "32px 16px" }}>
                  <div style={{ fontSize: "36px", marginBottom: "8px" }}>📎</div>
                  <div style={{ fontWeight: 600, color: "#0f172a", marginBottom: "6px" }}>
                    {previewItem.file_name}
                  </div>
                  <div style={{ fontSize: "12.5px", color: "#64748b", marginBottom: "14px" }}>
                    Inline preview is not available for this file format.
                  </div>
                  <button
                    type="button"
                    className="btn btn-primary btn-sm"
                    onClick={() => void handleDownload(previewItem)}
                    style={{ background: "#0061f2", color: "#ffffff" }}
                  >
                    Download ({formatMediaBytes(previewItem.file_size)})
                  </button>
                </div>
              )}
            </div>
          </div>
        </div>
      )}
    </>
  );
};
