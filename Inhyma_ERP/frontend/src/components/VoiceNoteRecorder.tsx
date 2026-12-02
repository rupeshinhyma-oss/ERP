import React, { useEffect, useRef, useState } from "react";

interface VoiceNoteRecorderProps {
  onRecordingComplete: (blob: Blob, durationSeconds: number) => void;
  onCancel?: () => void;
  isUploading?: boolean;
}

/**
 * Prefer seekable, finite-duration, cross-browser containers first:
 * - `audio/mp4;codecs=mp4a.40.2` (AAC in MP4): supported natively for both
 *   recording and playback in Chrome, Edge, and Safari, and playable in Firefox;
 *   embeds exact container duration so HTMLAudioElement never reports `Infinity`.
 * - `audio/ogg;codecs=opus`: Firefox native container with exact Ogg duration.
 * - `audio/webm;codecs=opus`: Chromium fallback when MP4/Ogg are unavailable.
 */
const CANDIDATE_AUDIO_MIME_TYPES: readonly string[] = [
  "audio/mp4;codecs=mp4a.40.2",
  "audio/mp4",
  "audio/ogg;codecs=opus",
  "audio/ogg",
  "audio/webm;codecs=opus",
  "audio/webm",
];

const TARGET_AUDIO_BITS_PER_SECOND = 128_000;
const SILENCE_PEAK_THRESHOLD = 0.0005;
const SILENCE_RMS_THRESHOLD = 0.0005; // ~ -66 dBFS overall signal floor
const ACTIVE_WINDOW_RMS_THRESHOLD = 0.001; // ~ -60 dBFS per 100ms window
const ACTIVE_FRAME_RMS_THRESHOLD = 0.0015;
const DEFAULT_BAR_WEIGHTS = [0.45, 0.85, 0.65, 1, 0.7, 0.9, 0.4];

interface AudioInputOption {
  deviceId: string;
  label: string;
  groupId: string;
}

interface LiveMicTelemetry {
  deviceLabel: string;
  audioContextState: string;
  trackReadyState: string;
  trackEnabled: boolean;
  trackMuted: boolean;
  rms: number;
  peak: number;
  maxPeak: number;
  allZeros: boolean;
  frames: number;
  activeFrames: number;
}

interface CaptureDiagnostics {
  mimeType: string;
  chunkCount: number;
  blobSize: number;
  wallDurationSec: number;
  decodedDurationSec: number | null;
  trackLabel: string;
  trackMutedAtStart: boolean;
  trackMutedDuringCapture: boolean;
  trackSettings: MediaTrackSettings | null;
  audioContextState: string;
  livePeak: number;
  liveActiveFrames: number;
  liveTotalFrames: number;
  decodedPeak: number | null;
  decodedRms: number | null;
  nonSilent: boolean;
  interrupted: boolean;
}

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
  if (name === "OverconstrainedError") {
    return "The selected microphone does not support the requested audio settings.";
  }
  return err?.message || "Failed to access microphone.";
}

function describeAudioMediaError(code?: number | null): string {
  switch (code) {
    case 1:
      return "Preview playback was interrupted. Please try playing again.";
    case 2:
      return "Preview playback encountered a media loading error. Please re-record.";
    case 3:
      return "Recorded audio could not be decoded cleanly in this browser. Please re-record.";
    case 4:
      return "Recorded audio format is not supported for playback in this browser. Please re-record.";
    default:
      return "Recorded audio could not be played in this browser. Please re-record.";
  }
}

async function requestVoiceStream(deviceId?: string): Promise<MediaStream> {
  const audioConstraints: MediaTrackConstraints = {
    echoCancellation: true,
    noiseSuppression: true,
    autoGainControl: true,
  };
  if (deviceId) {
    audioConstraints.deviceId = { exact: deviceId };
  }
  try {
    return await navigator.mediaDevices.getUserMedia({ audio: audioConstraints });
  } catch (err: any) {
    const name = err?.name || "";
    if (name === "OverconstrainedError" || name === "TypeError" || name === "NotFoundError") {
      if (deviceId) {
        try {
          return await navigator.mediaDevices.getUserMedia({
            audio: { deviceId: { ideal: deviceId } },
          });
        } catch {
          // Fall through to browser default audio device
        }
      }
      return navigator.mediaDevices.getUserMedia({ audio: true });
    }
    throw err;
  }
}

async function listAudioInputDevices(): Promise<AudioInputOption[]> {
  if (
    typeof navigator === "undefined" ||
    !navigator.mediaDevices ||
    typeof navigator.mediaDevices.enumerateDevices !== "function"
  ) {
    return [];
  }
  try {
    const devices = await navigator.mediaDevices.enumerateDevices();
    const rawInputs = devices.filter((d) => d.kind === "audioinput");
    const specific = rawInputs.filter(
      (d) => d.deviceId && d.deviceId !== "default" && d.deviceId !== "communications"
    );
    const source = specific.length > 0 ? specific : rawInputs;
    return source.map((d, idx) => ({
      deviceId: d.deviceId,
      label: d.label || `Microphone ${idx + 1}`,
      groupId: d.groupId || "",
    }));
  } catch {
    return [];
  }
}

async function analyzeRecordedBlob(
  blob: Blob
): Promise<{
  decoded: boolean;
  durationSec: number | null;
  peak: number | null;
  rms: number | null;
  activeWindows: number;
  decodeFailed: boolean;
}> {
  const AudioCtx =
    typeof window !== "undefined"
      ? (window.AudioContext || (window as any).webkitAudioContext)
      : undefined;
  if (!AudioCtx || typeof blob.arrayBuffer !== "function") {
    return { decoded: false, durationSec: null, peak: null, rms: null, activeWindows: 0, decodeFailed: false };
  }

  let ctx: AudioContext | null = null;
  try {
    const rawBuffer = await blob.arrayBuffer();
    if (!rawBuffer || rawBuffer.byteLength === 0) {
      return { decoded: false, durationSec: 0, peak: 0, rms: 0, activeWindows: 0, decodeFailed: true };
    }
    ctx = new AudioCtx();
    const audioBuffer = await ctx.decodeAudioData(rawBuffer.slice(0));
    const channelCount = Math.max(1, audioBuffer.numberOfChannels);
    let peak = 0;
    let sumSq = 0;
    let totalSamples = 0;

    for (let ch = 0; ch < channelCount; ch++) {
      const data = audioBuffer.getChannelData(ch);
      totalSamples += data.length;
      for (let i = 0; i < data.length; i++) {
        const abs = Math.abs(data[i]);
        if (abs > peak) peak = abs;
        sumSq += abs * abs;
      }
    }

    // Count 100ms windows on primary channel with energy above silence floor so a single
    // hardware switch-on click at t=0 on a muted mic cannot masquerade as captured voice.
    const ch0 = audioBuffer.getChannelData(0);
    const sampleRate = audioBuffer.sampleRate || 48000;
    const windowSamples = Math.max(1, Math.floor(sampleRate * 0.1));
    let activeWindows = 0;
    for (let start = 0; start < ch0.length; start += windowSamples) {
      const end = Math.min(ch0.length, start + windowSamples);
      let wSq = 0;
      for (let i = start; i < end; i++) {
        wSq += ch0[i] * ch0[i];
      }
      const wRms = Math.sqrt(wSq / Math.max(1, end - start));
      if (wRms >= ACTIVE_WINDOW_RMS_THRESHOLD) {
        activeWindows += 1;
      }
    }

    const rms = totalSamples > 0 ? Math.sqrt(sumSq / totalSamples) : 0;
    return {
      decoded: true,
      durationSec: Number.isFinite(audioBuffer.duration) ? audioBuffer.duration : null,
      peak,
      rms,
      activeWindows,
      decodeFailed: false,
    };
  } catch {
    return { decoded: false, durationSec: null, peak: null, rms: null, activeWindows: 0, decodeFailed: true };
  } finally {
    if (ctx && typeof ctx.close === "function") {
      try {
        await ctx.close();
      } catch {
        // Ignore AudioContext close errors
      }
    }
  }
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
  const [micWarning, setMicWarning] = useState<string | null>(null);
  const [previewPlaybackError, setPreviewPlaybackError] = useState<string | null>(null);
  const [inputLevel, setInputLevel] = useState<number>(0);
  const [audioInputs, setAudioInputs] = useState<AudioInputOption[]>([]);
  const [selectedDeviceId, setSelectedDeviceId] = useState<string>("");
  const [liveTelemetry, setLiveTelemetry] = useState<LiveMicTelemetry | null>(null);

  const mediaRecorderRef = useRef<MediaRecorder | null>(null);
  const streamRef = useRef<MediaStream | null>(null);
  const audioCtxRef = useRef<AudioContext | null>(null);
  const meterTimerRef = useRef<ReturnType<typeof setInterval> | null>(null);
  const chunksRef = useRef<Blob[]>([]);
  const timerRef = useRef<ReturnType<typeof setInterval> | null>(null);
  const audioUrlRef = useRef<string | null>(null);
  const startingRef = useRef<boolean>(false);
  const stoppingRef = useRef<boolean>(false);
  const mountedRef = useRef<boolean>(true);
  const ignoreStopRef = useRef<boolean>(false);
  const interruptedRef = useRef<boolean>(false);
  const startTimestampRef = useRef<number>(0);
  const finalDurationRef = useRef<number>(1);
  const previewEndedRef = useRef<boolean>(false);
  const probeCleanupRef = useRef<(() => void) | null>(null);

  // Live microphone signal telemetry (metadata only; never stores raw audio samples)
  const signalStatsRef = useRef({
    trackLabel: "",
    trackMutedAtStart: false,
    trackMutedDuringCapture: false,
    trackSettings: null as MediaTrackSettings | null,
    audioContextState: "unavailable",
    livePeak: 0,
    liveActiveFrames: 0,
    liveTotalFrames: 0,
    hasLiveAnalyser: false,
  });

  const refreshAudioDevices = async () => {
    const inputs = await listAudioInputDevices();
    if (!mountedRef.current) return;
    setAudioInputs(inputs);
    setSelectedDeviceId((prev) => {
      if (prev && inputs.some((d) => d.deviceId === prev)) return prev;
      return inputs.length > 0 ? inputs[0].deviceId : "";
    });
  };

  useEffect(() => {
    void refreshAudioDevices();
    const md = typeof navigator !== "undefined" ? navigator.mediaDevices : undefined;
    if (!md || typeof md.addEventListener !== "function") return;
    const onDeviceChange = () => {
      void refreshAudioDevices();
    };
    md.addEventListener("devicechange", onDeviceChange);
    return () => {
      md.removeEventListener("devicechange", onDeviceChange);
    };
  }, []);

  const revokePreviewUrl = () => {
    if (probeCleanupRef.current) {
      probeCleanupRef.current();
      probeCleanupRef.current = null;
    }
    if (audioUrlRef.current) {
      URL.revokeObjectURL(audioUrlRef.current);
      audioUrlRef.current = null;
    }
  };

  const stopMetering = () => {
    if (meterTimerRef.current) {
      clearInterval(meterTimerRef.current);
      meterTimerRef.current = null;
    }
    const ctx = audioCtxRef.current;
    audioCtxRef.current = null;
    if (ctx && typeof ctx.close === "function") {
      try {
        void ctx.close();
      } catch {
        // Ignore AudioContext close error
      }
    }
    if (mountedRef.current) {
      setInputLevel(0);
    }
  };

  const stopStreamsAndTimers = () => {
    if (timerRef.current) {
      clearInterval(timerRef.current);
      timerRef.current = null;
    }
    stopMetering();
    if (streamRef.current) {
      streamRef.current.getTracks().forEach((track) => {
        track.onended = null;
        track.onmute = null;
        track.onunmute = null;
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
      stoppingRef.current = false;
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

  const attachLiveSignalMeter = async (
    ctx: AudioContext | null,
    stream: MediaStream,
    primaryTrack: MediaStreamTrack
  ) => {
    if (!ctx) return;

    try {
      if (ctx.state === "suspended" && typeof ctx.resume === "function") {
        await ctx.resume();
      }
      if (!mountedRef.current) {
        await ctx.close().catch(() => {});
        return;
      }

      const source = ctx.createMediaStreamSource(stream);
      const analyser = ctx.createAnalyser();
      analyser.fftSize = 2048;
      analyser.smoothingTimeConstant = 0.25;
      source.connect(analyser);

      // Connect through a zero-gain sink to ctx.destination so Chromium/Edge always
      // actively pulls audio render quanta through AnalyserNode with zero speaker feedback.
      if (typeof ctx.createGain === "function" && ctx.destination) {
        const silentSink = ctx.createGain();
        silentSink.gain.value = 0;
        analyser.connect(silentSink);
        silentSink.connect(ctx.destination);
      }

      audioCtxRef.current = ctx;
      signalStatsRef.current.hasLiveAnalyser = true;
      signalStatsRef.current.audioContextState = ctx.state || "running";
      const floatSamples = new Float32Array(analyser.fftSize);
      const byteSamples = new Uint8Array(analyser.fftSize);

      setLiveTelemetry({
        deviceLabel: primaryTrack.label || "Default Microphone",
        audioContextState: ctx.state || "running",
        trackReadyState: primaryTrack.readyState || "live",
        trackEnabled: primaryTrack.enabled !== false,
        trackMuted: Boolean(primaryTrack.muted),
        rms: 0,
        peak: 0,
        maxPeak: 0,
        allZeros: true,
        frames: 0,
        activeFrames: 0,
      });

      meterTimerRef.current = setInterval(() => {
        if (!mountedRef.current || !audioCtxRef.current) return;
        let peak = 0;
        let sumSq = 0;
        if (typeof analyser.getFloatTimeDomainData === "function") {
          analyser.getFloatTimeDomainData(floatSamples);
          for (let i = 0; i < floatSamples.length; i++) {
            const v = Math.abs(floatSamples[i]);
            if (v > peak) peak = v;
            sumSq += v * v;
          }
        } else if (typeof analyser.getByteTimeDomainData === "function") {
          analyser.getByteTimeDomainData(byteSamples);
          for (let i = 0; i < byteSamples.length; i++) {
            const v = Math.abs((byteSamples[i] - 128) / 128);
            if (v > peak) peak = v;
            sumSq += v * v;
          }
        }
        const rms = Math.sqrt(sumSq / analyser.fftSize);
        const stats = signalStatsRef.current;
        stats.audioContextState = audioCtxRef.current.state || "running";
        if (peak > stats.livePeak) stats.livePeak = peak;
        stats.liveTotalFrames += 1;
        if (rms > ACTIVE_FRAME_RMS_THRESHOLD) {
          stats.liveActiveFrames += 1;
        }
        // Normalize voice RMS (typically 0.01..0.25) to 0..1 visual meter scale
        const normalized = Math.min(1, Math.max(0, rms * 6.5));
        setInputLevel(normalized);
        setLiveTelemetry({
          deviceLabel: primaryTrack.label || stats.trackLabel || "Default Microphone",
          audioContextState: stats.audioContextState,
          trackReadyState: primaryTrack.readyState || "live",
          trackEnabled: primaryTrack.enabled !== false,
          trackMuted: Boolean(primaryTrack.muted),
          rms,
          peak,
          maxPeak: stats.livePeak,
          allZeros: stats.livePeak === 0,
          frames: stats.liveTotalFrames,
          activeFrames: stats.liveActiveFrames,
        });
      }, 80);
    } catch {
      signalStatsRef.current.hasLiveAnalyser = false;
      signalStatsRef.current.audioContextState = "error";
    }
  };

  const startRecording = async () => {
    if (startingRef.current || stoppingRef.current || isRecording || isStopping) {
      return;
    }
    startingRef.current = true;
    stoppingRef.current = false;
    setIsStarting(true);
    setErrorMsg(null);
    setMicWarning(null);
    setPreviewPlaybackError(null);
    setAudioBlob(null);
    revokePreviewUrl();
    setAudioUrl(null);
    setRecordingTime(0);
    setInputLevel(0);
    setLiveTelemetry(null);
    chunksRef.current = [];
    ignoreStopRef.current = false;
    interruptedRef.current = false;
    previewEndedRef.current = false;
    signalStatsRef.current = {
      trackLabel: "",
      trackMutedAtStart: false,
      trackMutedDuringCapture: false,
      trackSettings: null,
      audioContextState: "unavailable",
      livePeak: 0,
      liveActiveFrames: 0,
      liveTotalFrames: 0,
      hasLiveAnalyser: false,
    };

    // Instantiate AudioContext synchronously inside the user-click gesture so
    // Chrome/Edge never keep it suspended after awaiting getUserMedia.
    let gestureAudioCtx: AudioContext | null = null;
    const AudioCtxCtor =
      typeof window !== "undefined"
        ? (window.AudioContext || (window as any).webkitAudioContext)
        : undefined;
    if (AudioCtxCtor) {
      try {
        gestureAudioCtx = new AudioCtxCtor();
        if (gestureAudioCtx.state === "suspended" && typeof gestureAudioCtx.resume === "function") {
          void gestureAudioCtx.resume().catch(() => {});
        }
      } catch {
        gestureAudioCtx = null;
      }
    }

    try {
      if (typeof window !== "undefined" && window.isSecureContext === false) {
        if (gestureAudioCtx && typeof gestureAudioCtx.close === "function") {
          void gestureAudioCtx.close().catch(() => {});
        }
        setErrorMsg("Microphone recording requires a secure (HTTPS or localhost) connection.");
        return;
      }
      if (
        !navigator.mediaDevices ||
        typeof navigator.mediaDevices.getUserMedia !== "function" ||
        typeof MediaRecorder === "undefined"
      ) {
        if (gestureAudioCtx && typeof gestureAudioCtx.close === "function") {
          void gestureAudioCtx.close().catch(() => {});
        }
        setErrorMsg("Audio recording is not supported in this browser.");
        return;
      }

      const stream = await requestVoiceStream(selectedDeviceId || undefined);
      if (!mountedRef.current) {
        stream.getTracks().forEach((track) => track.stop());
        if (gestureAudioCtx && typeof gestureAudioCtx.close === "function") {
          void gestureAudioCtx.close().catch(() => {});
        }
        return;
      }

      // Refresh labeled microphone list once permission is active
      void refreshAudioDevices();

      const audioTracks = typeof stream.getAudioTracks === "function" ? stream.getAudioTracks() : [];
      const primaryTrack = audioTracks[0];
      if (!primaryTrack || (primaryTrack.readyState && primaryTrack.readyState !== "live")) {
        stream.getTracks().forEach((track) => track.stop());
        if (gestureAudioCtx && typeof gestureAudioCtx.close === "function") {
          void gestureAudioCtx.close().catch(() => {});
        }
        setErrorMsg("Microphone stream is not active. Please check your microphone and try again.");
        return;
      }
      primaryTrack.enabled = true;

      const isMutedAtStart = Boolean(primaryTrack.muted);
      const trackSettings =
        typeof primaryTrack.getSettings === "function" ? primaryTrack.getSettings() : null;
      const trackLabel = primaryTrack.label || "Default Microphone";
      signalStatsRef.current.trackLabel = trackLabel;
      signalStatsRef.current.trackMutedAtStart = isMutedAtStart;
      signalStatsRef.current.trackMutedDuringCapture = isMutedAtStart;
      signalStatsRef.current.trackSettings = trackSettings;

      if (isMutedAtStart) {
        setMicWarning(
          `Input device "${trackLabel}" reports muted at the OS/hardware audio endpoint (separate from browser microphone permission).`
        );
      }

      streamRef.current = stream;
      await attachLiveSignalMeter(gestureAudioCtx, stream, primaryTrack);

      const candidateTypes = selectSupportedMimeTypes();
      let mediaRecorder: MediaRecorder | null = null;
      let chosenMimeType = "";
      let lastInitError: unknown = null;

      // Try each supported/playable codec with clear voice bitrate first, then default bitrate, then browser default
      for (const candidate of [...candidateTypes, ""]) {
        const optionVariants: MediaRecorderOptions[] = candidate
          ? [{ mimeType: candidate, audioBitsPerSecond: TARGET_AUDIO_BITS_PER_SECOND }, { mimeType: candidate }]
          : [{ audioBitsPerSecond: TARGET_AUDIO_BITS_PER_SECOND }, {}];
        for (const opts of optionVariants) {
          try {
            const rec =
              Object.keys(opts).length > 0
                ? new MediaRecorder(stream, opts)
                : new MediaRecorder(stream);
            mediaRecorder = rec;
            chosenMimeType = rec.mimeType || candidate;
            break;
          } catch (initErr) {
            lastInitError = initErr;
          }
        }
        if (mediaRecorder) break;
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
        stoppingRef.current = false;
        stopStreamsAndTimers();
        mediaRecorderRef.current = null;
        if (!mountedRef.current) return;
        setIsRecording(false);
        setIsStopping(false);
        setErrorMsg(describeRecorderError(recErr) || "Recording failed unexpectedly. Please try again.");
      };

      mediaRecorder.onstop = () => {
        const activeRec = mediaRecorderRef.current;
        const wasInterrupted = interruptedRef.current;
        const capturedStats = { ...signalStatsRef.current };
        const capturedChunks = [...chunksRef.current];
        const elapsedMs = startTimestampRef.current > 0 ? Date.now() - startTimestampRef.current : 0;

        mediaRecorderRef.current = null;
        stoppingRef.current = false;
        stopStreamsAndTimers();

        if (!mountedRef.current || ignoreStopRef.current) {
          return;
        }

        const resolvedType = normalizeAudioMimeType(
          activeRec?.mimeType || chosenMimeType || capturedChunks[0]?.type || "audio/webm"
        );
        const finalBlob = new Blob(capturedChunks, { type: resolvedType });

        void (async () => {
          if (!finalBlob || finalBlob.size === 0) {
            if (!mountedRef.current) return;
            setIsRecording(false);
            setIsStopping(false);
            setErrorMsg(
              wasInterrupted
                ? "Microphone was disconnected before any audio was captured. Please check your microphone and try again."
                : "Recording captured no audio data. Please check your microphone and try again."
            );
            return;
          }

          const analysis = await analyzeRecordedBlob(finalBlob);
          if (!mountedRef.current || ignoreStopRef.current) {
            return;
          }

          const wallDurationSec = elapsedMs / 1000;
          const resolvedDurationSec =
            analysis.decoded && analysis.durationSec && analysis.durationSec > 0
              ? analysis.durationSec
              : wallDurationSec;
          finalDurationRef.current = Math.max(1, Math.round(resolvedDurationSec) || 1);

          // Determine whether real non-zero signal was captured (diagnostic warning only;
          // never hard-block a valid decodable recording so false positives cannot prevent recording).
          const isDecodedSilent =
            analysis.decoded &&
            ((analysis.peak !== null && analysis.peak < SILENCE_PEAK_THRESHOLD) ||
              (analysis.rms !== null && analysis.rms < SILENCE_RMS_THRESHOLD) ||
              (analysis.activeWindows === 0 && (analysis.peak ?? 0) < 0.02) ||
              (capturedStats.trackMutedAtStart &&
                capturedStats.trackMutedDuringCapture &&
                capturedStats.liveActiveFrames === 0 &&
                analysis.activeWindows <= 1));
          const isLiveSilent =
            capturedStats.hasLiveAnalyser &&
            capturedStats.liveTotalFrames >= 4 &&
            capturedStats.livePeak < SILENCE_PEAK_THRESHOLD;
          const nonSilent = analysis.decoded ? !isDecodedSilent : !isLiveSilent;

          if (import.meta.env.DEV) {
            const diag: CaptureDiagnostics = {
              mimeType: resolvedType,
              chunkCount: capturedChunks.length,
              blobSize: finalBlob.size,
              wallDurationSec: Number(wallDurationSec.toFixed(2)),
              decodedDurationSec:
                analysis.durationSec !== null ? Number(analysis.durationSec.toFixed(3)) : null,
              trackLabel: capturedStats.trackLabel,
              trackMutedAtStart: capturedStats.trackMutedAtStart,
              trackMutedDuringCapture: capturedStats.trackMutedDuringCapture,
              trackSettings: capturedStats.trackSettings,
              audioContextState: capturedStats.audioContextState,
              livePeak: Number(capturedStats.livePeak.toFixed(5)),
              liveActiveFrames: capturedStats.liveActiveFrames,
              liveTotalFrames: capturedStats.liveTotalFrames,
              decodedPeak:
                analysis.peak !== null ? Number(analysis.peak.toFixed(5)) : null,
              decodedRms:
                analysis.rms !== null ? Number(analysis.rms.toFixed(5)) : null,
              nonSilent,
              interrupted: wasInterrupted,
            };
            console.debug("[FeedVoiceRecorder] capture diagnostics", diag);
          }

          setIsRecording(false);
          setIsStopping(false);

          if (analysis.decodeFailed) {
            setErrorMsg(
              "Recorded audio could not be decoded cleanly. Please check your microphone and record again."
            );
            return;
          }

          if (!nonSilent) {
            const devName = capturedStats.trackLabel || "selected microphone";
            setMicWarning(
              capturedStats.trackMutedAtStart || capturedStats.trackMutedDuringCapture
                ? `Low or silent audio captured: "${devName}" reported track.muted=true from the OS audio endpoint (hardware/sound-device mute is separate from browser permission). Preview below to verify.`
                : `Very low or silent audio detected from "${devName}" (peak ${(analysis.peak ?? capturedStats.livePeak).toFixed(4)}). Preview below or select another microphone.`
            );
          } else if (wasInterrupted) {
            setMicWarning(
              "Microphone disconnected during recording. Please preview the captured clip before attaching."
            );
          } else {
            setMicWarning(null);
          }

          const url = URL.createObjectURL(finalBlob);
          revokePreviewUrl();
          audioUrlRef.current = url;
          previewEndedRef.current = false;
          setAudioBlob(finalBlob);
          setAudioUrl(url);
        })();
      };

      // Handle unexpected microphone mute/disconnect mid-recording
      audioTracks.forEach((track) => {
        track.onmute = () => {
          signalStatsRef.current.trackMutedDuringCapture = true;
          if (mountedRef.current) {
            setMicWarning(
              `Input device "${track.label || "Microphone"}" became muted at the OS/hardware level during recording.`
            );
          }
        };
        track.onunmute = () => {
          if (mountedRef.current) {
            setMicWarning(null);
          }
        };
        track.onended = () => {
          interruptedRef.current = true;
          if (
            mediaRecorderRef.current &&
            mediaRecorderRef.current.state !== "inactive" &&
            !stoppingRef.current
          ) {
            stoppingRef.current = true;
            if (mountedRef.current) setIsStopping(true);
            try {
              mediaRecorderRef.current.stop();
            } catch {
              // Ignore
            }
          }
        };
      });

      // MP4/AAC writes a single self-contained container cleanly when started without micro-slicing;
      // WebM/Ogg use 1s chunks to avoid excessive 250ms cluster fragmentation.
      const normalizedChosen = normalizeAudioMimeType(chosenMimeType).toLowerCase();
      if (normalizedChosen.startsWith("audio/mp4")) {
        mediaRecorder.start();
      } else {
        mediaRecorder.start(1000);
      }
      startTimestampRef.current = Date.now();
      setIsRecording(true);

      timerRef.current = setInterval(() => {
        const secs = Math.floor((Date.now() - startTimestampRef.current) / 1000);
        setRecordingTime(Math.max(0, secs));
      }, 250);
    } catch (err: any) {
      console.error("Microphone access error:", err);
      if (gestureAudioCtx && audioCtxRef.current !== gestureAudioCtx && typeof gestureAudioCtx.close === "function") {
        void gestureAudioCtx.close().catch(() => {});
      }
      if (mountedRef.current) {
        setErrorMsg(describeRecorderError(err));
        setIsRecording(false);
        setIsStopping(false);
      }
      mediaRecorderRef.current = null;
      stoppingRef.current = false;
      stopStreamsAndTimers();
    } finally {
      startingRef.current = false;
      if (mountedRef.current) {
        setIsStarting(false);
      }
    }
  };

  const stopRecording = () => {
    // Synchronous guard prevents double-stop clicks from killing MediaStream tracks
    // before MediaRecorder flushes its final `dataavailable` and `stop` events.
    if (stoppingRef.current) {
      return;
    }
    const rec = mediaRecorderRef.current;
    if (timerRef.current) {
      clearInterval(timerRef.current);
      timerRef.current = null;
    }
    if (rec && rec.state !== "inactive") {
      stoppingRef.current = true;
      setIsStopping(true);
      try {
        rec.stop();
      } catch (err) {
        stoppingRef.current = false;
        setIsRecording(false);
        setIsStopping(false);
        stopStreamsAndTimers();
        setErrorMsg(describeRecorderError(err));
      }
    } else if (!rec) {
      setIsRecording(false);
      setIsStopping(false);
      stopStreamsAndTimers();
    }
  };

  const resetRecording = () => {
    ignoreStopRef.current = true;
    stoppingRef.current = false;
    interruptedRef.current = false;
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
    setMicWarning(null);
    setPreviewPlaybackError(null);
    setLiveTelemetry(null);
    chunksRef.current = [];
    previewEndedRef.current = false;
  };

  const handleConfirm = () => {
    if (audioBlob && audioBlob.size > 0 && !previewPlaybackError) {
      onRecordingComplete(audioBlob, finalDurationRef.current || recordingTime || 1);
    }
  };

  const cancelPreviewDurationProbe = () => {
    if (probeCleanupRef.current) {
      probeCleanupRef.current();
      probeCleanupRef.current = null;
    }
  };

  const handlePreviewLoadedMetadata = (e: React.SyntheticEvent<HTMLAudioElement>) => {
    const el = e.currentTarget;
    if (el.duration !== Infinity || !el.paused || probeCleanupRef.current) {
      return;
    }
    // Paused-only seek probe for legacy WebM fallback; cancelled immediately on play
    // so it can never yank currentTime back to 0 during playback.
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
          // Ignore seek reset error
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

  const handlePreviewPlay = (e: React.SyntheticEvent<HTMLAudioElement>) => {
    const el = e.currentTarget;
    cancelPreviewDurationProbe();
    setPreviewPlaybackError(null);
    if (
      previewEndedRef.current ||
      el.ended ||
      (Number.isFinite(el.duration) && el.duration > 0 && el.currentTime >= el.duration - 0.05)
    ) {
      previewEndedRef.current = false;
      try {
        el.currentTime = 0;
      } catch {
        // Ignore seek reset error
      }
    }
  };

  const handlePreviewEnded = () => {
    previewEndedRef.current = true;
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
          role="alert"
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

      {micWarning && !errorMsg && (
        <div
          role="status"
          style={{
            fontSize: "12px",
            color: "#b45309",
            display: "flex",
            alignItems: "center",
            gap: "6px",
          }}
        >
          <svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2">
            <path d="M10.29 3.86L1.82 18a2 2 0 0 0 1.71 3h16.94a2 2 0 0 0 1.71-3L13.71 3.86a2 2 0 0 0-3.42 0z" />
            <line x1="12" y1="9" x2="12" y2="13" />
            <line x1="12" y1="17" x2="12.01" y2="17" />
          </svg>
          {micWarning}
        </div>
      )}

      {/* Initial state: Not recording & no recorded blob */}
      {!isRecording && !audioBlob && (
        <div style={{ display: "flex", flexDirection: "column", gap: "8px" }}>
          <div style={{ display: "flex", alignItems: "center", justifyContent: "space-between", gap: "8px", flexWrap: "wrap" }}>
            <div style={{ display: "flex", alignItems: "center", gap: "8px", fontSize: "13px", color: "var(--text-muted, #64748b)", minWidth: 0 }}>
              <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" style={{ flexShrink: 0 }}>
                <path d="M12 2a3 3 0 0 0-3 3v7a3 3 0 0 0 6 0V5a3 3 0 0 0-3-3Z" />
                <path d="M19 10v2a7 7 0 0 1-14 0v-2" />
                <line x1="12" y1="19" x2="12" y2="22" />
              </svg>
              <span>Record a voice note</span>
            </div>

            <div style={{ display: "flex", gap: "8px", alignItems: "center" }}>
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

          {/* Inline microphone selector shown only when multiple input devices exist */}
          {audioInputs.length > 1 && (
            <div style={{ display: "flex", alignItems: "center", gap: "6px", fontSize: "11.5px", color: "var(--text-muted, #64748b)" }}>
              <label htmlFor="voice-note-mic-select" style={{ whiteSpace: "nowrap", fontWeight: 500 }}>
                Mic:
              </label>
              <select
                id="voice-note-mic-select"
                data-testid="voice-mic-select"
                value={selectedDeviceId}
                onChange={(e) => setSelectedDeviceId(e.target.value)}
                disabled={isStarting || isStopping}
                style={{
                  flex: 1,
                  maxWidth: "320px",
                  padding: "3px 6px",
                  fontSize: "11.5px",
                  borderRadius: "5px",
                  border: "1px solid var(--border-color, #cbd5e1)",
                  background: "#ffffff",
                  color: "#334155",
                }}
              >
                {audioInputs.map((dev) => (
                  <option key={dev.deviceId} value={dev.deviceId}>
                    {dev.label}
                  </option>
                ))}
              </select>
            </div>
          )}
        </div>
      )}

      {/* Recording in progress */}
      {isRecording && (
        <div style={{ display: "flex", flexDirection: "column", gap: "8px" }}>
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

              {/* Live microphone input level bars */}
              <div
                aria-label="Microphone input level"
                style={{ display: "flex", alignItems: "center", gap: "2px", height: "18px", marginLeft: "6px" }}
              >
                {DEFAULT_BAR_WEIGHTS.map((weight, i) => {
                  const heightPx = Math.max(3, Math.round((0.18 + inputLevel * 0.82 * weight) * 16));
                  return (
                    <div
                      key={i}
                      style={{
                        width: "3px",
                        height: `${heightPx}px`,
                        background: inputLevel > 0.04 ? "#ef4444" : "#cbd5e1",
                        borderRadius: "1.5px",
                        opacity: inputLevel > 0.04 ? 0.9 : 0.7,
                        transition: "height 75ms ease-out",
                      }}
                    />
                  );
                })}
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

          {/* Development-only real-time microphone input diagnostics (metadata only, no raw samples) */}
          {import.meta.env.DEV && liveTelemetry && (
            <div
              data-testid="voice-dev-mic-diagnostics"
              style={{
                padding: "6px 8px",
                borderRadius: "6px",
                background: "rgba(15, 23, 42, 0.04)",
                border: "1px dashed rgba(100, 116, 139, 0.35)",
                fontSize: "11px",
                color: "#334155",
                display: "flex",
                flexDirection: "column",
                gap: "4px",
                fontFamily: "ui-monospace, SFMono-Regular, Menlo, monospace",
              }}
            >
              <div style={{ display: "flex", alignItems: "center", gap: "8px" }}>
                <span style={{ fontWeight: 600, whiteSpace: "nowrap" }}>Mic Level:</span>
                <div
                  style={{
                    flex: 1,
                    height: "7px",
                    borderRadius: "4px",
                    background: "#e2e8f0",
                    overflow: "hidden",
                  }}
                >
                  <div
                    data-testid="voice-dev-mic-meter-fill"
                    style={{
                      width: `${Math.round(Math.min(100, Math.max(0, inputLevel * 100)))}%`,
                      height: "100%",
                      background: liveTelemetry.allZeros
                        ? "#94a3b8"
                        : inputLevel > 0.75
                          ? "#f59e0b"
                          : "#10b981",
                      transition: "width 75ms ease-out",
                    }}
                  />
                </div>
                <span
                  style={{
                    fontWeight: 600,
                    color:
                      liveTelemetry.trackMuted || liveTelemetry.allZeros
                        ? "#dc2626"
                        : liveTelemetry.audioContextState !== "running" ||
                            liveTelemetry.activeFrames === 0
                          ? "#b45309"
                          : "#059669",
                    whiteSpace: "nowrap",
                  }}
                >
                  {liveTelemetry.trackMuted
                    ? "TRACK MUTED"
                    : liveTelemetry.allZeros
                      ? "ALL ZEROS"
                      : liveTelemetry.audioContextState !== "running"
                        ? "CTX SUSPENDED"
                        : liveTelemetry.activeFrames === 0
                          ? "NO SIGNAL"
                          : "SIGNAL OK"}
                </span>
              </div>
              <div style={{ display: "flex", flexWrap: "wrap", gap: "8px", opacity: 0.9 }}>
                <span>Device: {liveTelemetry.deviceLabel}</span>
                <span>AudioCtx: {liveTelemetry.audioContextState}</span>
                <span>
                  Track: {liveTelemetry.trackReadyState} (enabled={String(liveTelemetry.trackEnabled)}, muted=
                  {String(liveTelemetry.trackMuted)})
                </span>
                <span>RMS: {liveTelemetry.rms.toFixed(4)}</span>
                <span>Peak: {liveTelemetry.peak.toFixed(4)} (max {liveTelemetry.maxPeak.toFixed(4)})</span>
                <span>
                  Active: {liveTelemetry.activeFrames}/{liveTelemetry.frames}
                </span>
              </div>
            </div>
          )}
        </div>
      )}

      {/* Completed Recording Preview */}
      {!isRecording && !isStopping && audioBlob && audioUrl && (
        <div style={{ display: "flex", flexDirection: "column", gap: "8px" }}>
          <div style={{ display: "flex", alignItems: "center", gap: "10px", width: "100%" }}>
            <audio
              src={audioUrl}
              controls
              preload="auto"
              onLoadedMetadata={handlePreviewLoadedMetadata}
              onPlay={handlePreviewPlay}
              onEnded={handlePreviewEnded}
              onError={(e) =>
                setPreviewPlaybackError(describeAudioMediaError(e.currentTarget.error?.code))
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
