import React, { useEffect, useRef, useState } from "react";

interface VoiceNoteRecorderProps {
  onRecordingComplete: (blob: Blob, durationSeconds: number) => void;
  onCancel?: () => void;
  isUploading?: boolean;
}

const CANDIDATE_AUDIO_MIME_TYPES: readonly string[] = [
  "audio/webm;codecs=opus",
  "audio/webm",
  "audio/ogg;codecs=opus",
  "audio/ogg",
  "audio/mp4;codecs=mp4a.40.2",
  "audio/mp4",
];

function selectSupportedMimeTypes(): string[] {
  if (typeof MediaRecorder === "undefined" || typeof MediaRecorder.isTypeSupported !== "function") {
    return [];
  }
  const probe = typeof document !== "undefined" ? document.createElement("audio") : null;
  const playableAndRecordable: string[] = [];
  const recordableOnly: string[] = [];

  for (const candidate of CANDIDATE_AUDIO_MIME_TYPES) {
    if (!MediaRecorder.isTypeSupported(candidate)) continue;
    const canPlay =
      probe && typeof probe.canPlayType === "function" ? probe.canPlayType(candidate) : "maybe";
    if (canPlay === "probably" || canPlay === "maybe") {
      playableAndRecordable.push(candidate);
    } else {
      recordableOnly.push(candidate);
    }
  }
  return [...playableAndRecordable, ...recordableOnly];
}

function normalizeAudioMimeType(rawType?: string): string {
  const clean = (rawType || "").trim();
  if (!clean) return "audio/webm";
  const base = clean.split(";")[0].trim().toLowerCase();
  if (base === "video/webm") return "audio/webm";
  if (base === "video/mp4") return "audio/mp4";
  if (base === "audio/x-matroska") return "audio/webm";
  return clean;
}

function describeRecorderError(err: any): string {
  const name = err?.name || "";
  if (name === "NotAllowedError" || name === "PermissionDeniedError") {
    return "Microphone permission was denied. Please allow microphone access in your browser settings.";
  }
  if (name === "NotFoundError" || name === "DevicesNotFoundError") {
    return "No microphone was found on this device. Please connect a microphone and try again.";
  }
  if (name === "NotReadableError" || name === "TrackStartError") {
    return "Unable to access the microphone. It may be in use by another application.";
  }
  if (name === "NotSupportedError") {
    return "Audio recording format is not supported by this browser or audio device.";
  }
  if (name === "SecurityError") {
    return "Microphone recording requires a secure (HTTPS or localhost) connection.";
  }
  return err?.message || "Failed to access microphone.";
}

export const VoiceNoteRecorder: React.FC<VoiceNoteRecorderProps> = ({
  onRecordingComplete,
  onCancel,
  isUploading = false,
}) => {
  const [isRecording, setIsRecording] = useState<boolean>(false);
  const [isStarting, setIsStarting] = useState<boolean>(false);
  const [isStopping, setIsStopping] = useState<boolean>(false);
  const [recordingTime, setRecordingTime] = useState<number>(0);
  const [audioBlob, setAudioBlob] = useState<Blob | null>(null);
  const [audioUrl, setAudioUrl] = useState<string | null>(null);
  const [errorMsg, setErrorMsg] = useState<string | null>(null);
  const [previewPlaybackError, setPreviewPlaybackError] = useState<string | null>(null);

  const mediaRecorderRef = useRef<MediaRecorder | null>(null);
  const streamRef = useRef<MediaStream | null>(null);
  const chunksRef = useRef<Blob[]>([]);
  const timerRef = useRef<ReturnType<typeof setInterval> | null>(null);
  const audioUrlRef = useRef<string | null>(null);
  const startingRef = useRef<boolean>(false);
  const mountedRef = useRef<boolean>(true);
  const ignoreStopRef = useRef<boolean>(false);
  const startTimestampRef = useRef<number>(0);
  const finalDurationRef = useRef<number>(1);
  const probedInfinityRef = useRef<boolean>(false);

  const revokePreviewUrl = () => {
    if (audioUrlRef.current) {
      URL.revokeObjectURL(audioUrlRef.current);
      audioUrlRef.current = null;
    }
  };

  const stopStreamsAndTimers = () => {
    if (timerRef.current) {
      clearInterval(timerRef.current);
      timerRef.current = null;
    }
    if (streamRef.current) {
      streamRef.current.getTracks().forEach((track) => {
        track.onended = null;
        track.stop();
      });
      streamRef.current = null;
    }
  };

  // Unmount-only cleanup: never couple microphone teardown to audioUrl changes.
  useEffect(() => {
    mountedRef.current = true;
    return () => {
      mountedRef.current = false;
      ignoreStopRef.current = true;
      const rec = mediaRecorderRef.current;
      if (rec && rec.state !== "inactive") {
        try {
          rec.stop();
        } catch {
          // Ignore recorder stop errors on unmount
        }
      }
      mediaRecorderRef.current = null;
      stopStreamsAndTimers();
      revokePreviewUrl();
    };
  }, []);

  const startRecording = async () => {
    if (startingRef.current || isRecording || isStopping) {
      return;
    }
    startingRef.current = true;
    setIsStarting(true);
    setErrorMsg(null);
    setPreviewPlaybackError(null);
    setAudioBlob(null);
    revokePreviewUrl();
    setAudioUrl(null);
    setRecordingTime(0);
    chunksRef.current = [];
    ignoreStopRef.current = false;
    probedInfinityRef.current = false;

    try {
      if (typeof window !== "undefined" && window.isSecureContext === false) {
        setErrorMsg("Microphone recording requires a secure (HTTPS or localhost) connection.");
        return;
      }
      if (
        !navigator.mediaDevices ||
        typeof navigator.mediaDevices.getUserMedia !== "function" ||
        typeof MediaRecorder === "undefined"
      ) {
        setErrorMsg("Audio recording is not supported in this browser.");
        return;
      }

      const stream = await navigator.mediaDevices.getUserMedia({ audio: true });
      if (!mountedRef.current) {
        stream.getTracks().forEach((track) => track.stop());
        return;
      }
      streamRef.current = stream;

      const candidateTypes = selectSupportedMimeTypes();
      let mediaRecorder: MediaRecorder | null = null;
      let chosenMimeType = "";
      let lastInitError: unknown = null;

      // Try each supported/playable codec in preference order, then browser default
      for (const candidate of [...candidateTypes, ""]) {
        try {
          const rec = candidate
            ? new MediaRecorder(stream, { mimeType: candidate })
            : new MediaRecorder(stream);
          mediaRecorder = rec;
          chosenMimeType = rec.mimeType || candidate;
          break;
        } catch (initErr) {
          lastInitError = initErr;
        }
      }

      if (!mediaRecorder) {
        throw lastInitError || new DOMException("No supported audio codec available.", "NotSupportedError");
      }

      mediaRecorderRef.current = mediaRecorder;

      mediaRecorder.ondataavailable = (event: BlobEvent) => {
        if (event.data && event.data.size > 0) {
          chunksRef.current.push(event.data);
        }
      };

      mediaRecorder.onerror = (event: Event) => {
        const recErr = (event as any)?.error;
        stopStreamsAndTimers();
        mediaRecorderRef.current = null;
        if (!mountedRef.current) return;
        setIsRecording(false);
        setIsStopping(false);
        setErrorMsg(describeRecorderError(recErr) || "Recording failed unexpectedly. Please try again.");
      };

      mediaRecorder.onstop = () => {
        stopStreamsAndTimers();
        const activeRec = mediaRecorderRef.current;
        mediaRecorderRef.current = null;

        if (!mountedRef.current || ignoreStopRef.current) {
          return;
        }

        const resolvedType = normalizeAudioMimeType(
          activeRec?.mimeType || chosenMimeType || chunksRef.current[0]?.type || "audio/webm"
        );
        const finalBlob = new Blob(chunksRef.current, { type: resolvedType });
        const elapsedMs = startTimestampRef.current > 0 ? Date.now() - startTimestampRef.current : 0;
        finalDurationRef.current = Math.max(1, Math.round(elapsedMs / 1000) || recordingTime || 1);

        setIsRecording(false);
        setIsStopping(false);

        if (!finalBlob || finalBlob.size === 0) {
          setErrorMsg("Recording captured no audio data. Please check your microphone and try again.");
          return;
        }

        const url = URL.createObjectURL(finalBlob);
        revokePreviewUrl();
        audioUrlRef.current = url;
        setAudioBlob(finalBlob);
        setAudioUrl(url);
      };

      // Handle unexpected microphone disconnect mid-recording
      stream.getAudioTracks().forEach((track) => {
        track.onended = () => {
          if (mediaRecorderRef.current && mediaRecorderRef.current.state !== "inactive") {
            try {
              mediaRecorderRef.current.stop();
            } catch {
              // Ignore
            }
          }
        };
      });

      mediaRecorder.start(250);
      startTimestampRef.current = Date.now();
      setIsRecording(true);

      timerRef.current = setInterval(() => {
        const secs = Math.floor((Date.now() - startTimestampRef.current) / 1000);
        setRecordingTime(Math.max(0, secs));
      }, 250);
    } catch (err: any) {
      console.error("Microphone access error:", err);
      if (mountedRef.current) {
        setErrorMsg(describeRecorderError(err));
        setIsRecording(false);
        setIsStopping(false);
      }
      mediaRecorderRef.current = null;
      stopStreamsAndTimers();
    } finally {
      startingRef.current = false;
      if (mountedRef.current) {
        setIsStarting(false);
      }
    }
  };

  const stopRecording = () => {
    const rec = mediaRecorderRef.current;
    if (timerRef.current) {
      clearInterval(timerRef.current);
      timerRef.current = null;
    }
    if (rec && rec.state !== "inactive") {
      setIsStopping(true);
      try {
        rec.stop();
      } catch (err) {
        setIsRecording(false);
        setIsStopping(false);
        stopStreamsAndTimers();
        setErrorMsg(describeRecorderError(err));
      }
    } else {
      setIsRecording(false);
      setIsStopping(false);
      stopStreamsAndTimers();
    }
  };

  const resetRecording = () => {
    ignoreStopRef.current = true;
    const rec = mediaRecorderRef.current;
    if (rec && rec.state !== "inactive") {
      try {
        rec.stop();
      } catch {
        // Ignore
      }
    }
    mediaRecorderRef.current = null;
    stopStreamsAndTimers();
    setIsRecording(false);
    setIsStopping(false);
    setAudioBlob(null);
    revokePreviewUrl();
    setAudioUrl(null);
    setRecordingTime(0);
    setErrorMsg(null);
    setPreviewPlaybackError(null);
    chunksRef.current = [];
    probedInfinityRef.current = false;
  };

  const handleConfirm = () => {
    if (audioBlob && audioBlob.size > 0 && !previewPlaybackError) {
      onRecordingComplete(audioBlob, finalDurationRef.current || recordingTime || 1);
    }
  };

  const handlePreviewLoadedMetadata = (e: React.SyntheticEvent<HTMLAudioElement>) => {
    const el = e.currentTarget;
    if (el.duration === Infinity && !probedInfinityRef.current && el.paused) {
      probedInfinityRef.current = true;
      const resetPosition = () => {
        el.removeEventListener("timeupdate", resetPosition);
        el.removeEventListener("seeked", resetPosition);
        try {
          el.currentTime = 0;
        } catch {
          // Ignore seek reset errors
        }
      };
      el.addEventListener("timeupdate", resetPosition);
      el.addEventListener("seeked", resetPosition);
      try {
        el.currentTime = 1e101;
      } catch {
        // Ignore seek probe errors
      }
    }
  };

  const formatTime = (seconds: number): string => {
    const mins = Math.floor(seconds / 60);
    const secs = seconds % 60;
    return `${mins.toString().padStart(2, "0")}:${secs.toString().padStart(2, "0")}`;
  };

  return (
    <div
      style={{
        padding: "12px 14px",
        borderRadius: "10px",
        border: isRecording ? "1px solid rgba(239, 68, 68, 0.4)" : "1px solid var(--border-color, #e2e8f0)",
        background: isRecording ? "rgba(239, 68, 68, 0.04)" : "var(--bg-card, #f8fafc)",
        display: "flex",
        flexDirection: "column",
        gap: "10px",
      }}
    >
      {errorMsg && (
        <div
          style={{
            fontSize: "12px",
            color: "#ef4444",
            display: "flex",
            alignItems: "center",
            gap: "6px",
          }}
        >
          <svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2">
            <circle cx="12" cy="12" r="10" />
            <line x1="12" y1="8" x2="12" y2="12" />
            <line x1="12" y1="16" x2="12.01" y2="16" />
          </svg>
          {errorMsg}
        </div>
      )}

      {/* Initial state: Not recording & no recorded blob */}
      {!isRecording && !audioBlob && (
        <div style={{ display: "flex", alignItems: "center", justifyContent: "space-between" }}>
          <div style={{ display: "flex", alignItems: "center", gap: "8px", fontSize: "13px", color: "var(--text-muted, #64748b)" }}>
            <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2">
              <path d="M12 2a3 3 0 0 0-3 3v7a3 3 0 0 0 6 0V5a3 3 0 0 0-3-3Z" />
              <path d="M19 10v2a7 7 0 0 1-14 0v-2" />
              <line x1="12" y1="19" x2="12" y2="22" />
            </svg>
            <span>Record a voice note</span>
          </div>

          <div style={{ display: "flex", gap: "8px" }}>
            {onCancel && (
              <button
                type="button"
                onClick={onCancel}
                style={{
                  padding: "4px 10px",
                  fontSize: "12px",
                  background: "transparent",
                  border: "1px solid var(--border-color, #cbd5e1)",
                  borderRadius: "6px",
                  cursor: "pointer",
                  color: "var(--text-muted, #64748b)",
                }}
              >
                Cancel
              </button>
            )}
            <button
              type="button"
              onClick={startRecording}
              disabled={isStarting || isStopping}
              style={{
                display: "inline-flex",
                alignItems: "center",
                gap: "6px",
                padding: "5px 12px",
                fontSize: "12px",
                fontWeight: 600,
                background: "#ef4444",
                color: "#ffffff",
                border: "none",
                borderRadius: "6px",
                cursor: isStarting || isStopping ? "not-allowed" : "pointer",
                opacity: isStarting || isStopping ? 0.7 : 1,
                boxShadow: "0 2px 4px rgba(239, 68, 68, 0.2)",
              }}
            >
              <svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2.5">
                <circle cx="12" cy="12" r="4" fill="currentColor" />
              </svg>
              {isStarting ? "Starting..." : "Start Recording"}
            </button>
          </div>
        </div>
      )}

      {/* Recording in progress */}
      {isRecording && (
        <div style={{ display: "flex", alignItems: "center", justifyContent: "space-between" }}>
          <div style={{ display: "flex", alignItems: "center", gap: "10px" }}>
            <span
              style={{
                display: "inline-block",
                width: "10px",
                height: "10px",
                borderRadius: "50%",
                background: "#ef4444",
                boxShadow: "0 0 0 0 rgba(239, 68, 68, 0.7)",
                animation: "pulse 1.5s infinite",
              }}
            />
            <span style={{ fontSize: "13px", fontWeight: 700, color: "#ef4444", fontVariantNumeric: "tabular-nums" }}>
              {formatTime(recordingTime)}
            </span>

            {/* Sound wave bars */}
            <div style={{ display: "flex", alignItems: "center", gap: "2px", height: "18px", marginLeft: "6px" }}>
              {[0.4, 0.9, 0.6, 1, 0.5, 0.8, 0.3].map((h, i) => (
                <div
                  key={i}
                  style={{
                    width: "3px",
                    height: `${h * 16}px`,
                    background: "#ef4444",
                    borderRadius: "1.5px",
                    opacity: 0.8,
                  }}
                />
              ))}
            </div>
          </div>

          <button
            type="button"
            onClick={stopRecording}
            disabled={isStopping}
            style={{
              display: "inline-flex",
              alignItems: "center",
              gap: "6px",
              padding: "5px 12px",
              fontSize: "12px",
              fontWeight: 600,
              background: "#1e293b",
              color: "#ffffff",
              border: "none",
              borderRadius: "6px",
              cursor: isStopping ? "not-allowed" : "pointer",
              opacity: isStopping ? 0.7 : 1,
            }}
          >
            <svg width="12" height="12" viewBox="0 0 24 24" fill="currentColor">
              <rect x="4" y="4" width="16" height="16" rx="2" />
            </svg>
            {isStopping ? "Stopping..." : "Stop"}
          </button>
        </div>
      )}

      {/* Completed Recording Preview */}
      {!isRecording && !isStopping && audioBlob && audioUrl && (
        <div style={{ display: "flex", flexDirection: "column", gap: "8px" }}>
          <div style={{ display: "flex", alignItems: "center", gap: "10px", width: "100%" }}>
            <audio
              src={audioUrl}
              controls
              preload="metadata"
              onLoadedMetadata={handlePreviewLoadedMetadata}
              onError={() =>
                setPreviewPlaybackError(
                  "Recorded audio could not be decoded in this browser. Please re-record."
                )
              }
              style={{
                height: "36px",
                flex: 1,
                outline: "none",
                borderRadius: "6px",
              }}
            />
            <span
              style={{
                fontSize: "12px",
                fontWeight: 600,
                color: "var(--text-muted, #64748b)",
                whiteSpace: "nowrap",
              }}
            >
              {formatTime(finalDurationRef.current || recordingTime)}
            </span>
          </div>
          {previewPlaybackError && (
            <div style={{ fontSize: "12px", color: "#ef4444" }}>{previewPlaybackError}</div>
          )}

          <div style={{ display: "flex", justifyContent: "flex-end", gap: "8px" }}>
            <button
              type="button"
              onClick={resetRecording}
              disabled={isUploading}
              style={{
                display: "inline-flex",
                alignItems: "center",
                gap: "4px",
                padding: "4px 10px",
                fontSize: "12px",
                color: "#ef4444",
                background: "transparent",
                border: "1px solid rgba(239, 68, 68, 0.3)",
                borderRadius: "6px",
                cursor: isUploading ? "not-allowed" : "pointer",
              }}
            >
              <svg width="13" height="13" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2">
                <polyline points="1 4 1 10 7 10" />
                <path d="M3.51 15a9 9 0 1 0 2.13-9.36L1 10" />
              </svg>
              Re-record
            </button>

            {onCancel && (
              <button
                type="button"
                onClick={() => {
                  resetRecording();
                  onCancel();
                }}
                disabled={isUploading}
                style={{
                  padding: "4px 10px",
                  fontSize: "12px",
                  background: "transparent",
                  border: "1px solid var(--border-color, #cbd5e1)",
                  borderRadius: "6px",
                  cursor: isUploading ? "not-allowed" : "pointer",
                  color: "var(--text-muted, #64748b)",
                }}
              >
                Cancel
              </button>
            )}

            <button
              type="button"
              onClick={handleConfirm}
              disabled={isUploading || Boolean(previewPlaybackError)}
              style={{
                display: "inline-flex",
                alignItems: "center",
                gap: "6px",
                padding: "5px 14px",
                fontSize: "12px",
                fontWeight: 600,
                background: "var(--color-primary, #4f46e5)",
                color: "#ffffff",
                border: "none",
                borderRadius: "6px",
                cursor: isUploading || previewPlaybackError ? "not-allowed" : "pointer",
                opacity: isUploading || previewPlaybackError ? 0.7 : 1,
              }}
            >
              {isUploading ? (
                <span>Uploading...</span>
              ) : (
                <>
                  <svg width="13" height="13" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2.5">
                    <polyline points="20 6 9 17 4 12" />
                  </svg>
                  Attach Audio
                </>
              )}
            </button>
          </div>
        </div>
      )}
    </div>
  );
};
