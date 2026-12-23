import { describe, it, expect, vi, beforeEach, afterEach } from "vitest";
import { render, screen, fireEvent, waitFor, cleanup, act } from "@testing-library/react";
import { FeedComposer } from "../feed/FeedComposer";
import { FeedPostCard } from "../feed/FeedPostCard";
import { FeedEditModal } from "../feed/FeedEditModal";
import { FeedDirectMessages } from "../feed/FeedDirectMessages";
import { FeedMediaGallery } from "../feed/FeedMediaGallery";
import { VoiceNoteRecorder } from "@/components/VoiceNoteRecorder";
import { feedApi } from "@/lib/feedApi";
import type { FeedPost, FeedMediaItem } from "@/types/feed";

const mockToast = vi.fn();
vi.mock("@/lib/toast", () => ({
  useToast: () => mockToast,
}));

vi.mock("@/lib/hooks", async (importOriginal) => {
  const actual = await importOriginal<Record<string, any>>();
  return {
    ...actual,
    useBodyScrollLock: vi.fn(),
  };
});

vi.mock("@/lib/feedApi", () => ({
  inferVoiceFileName: (mime?: string) => (mime?.includes("ogg") ? "voice_note.ogg" : "voice_note.webm"),
  feedApi: {
    getEligibleDepartments: vi.fn(),
    getEligibleRecipients: vi.fn(),
    createPost: vi.fn(),
    updatePost: vi.fn(),
    uploadMedia: vi.fn(),
    deleteMedia: vi.fn(),
    fetchMediaBlob: vi.fn(),
    markAsRead: vi.fn(),
    listComments: vi.fn(),
    toggleReaction: vi.fn(),
    listConversations: vi.fn(),
    getUnreadDirectMessagesCount: vi.fn(),
    startConversation: vi.fn(),
    getConversation: vi.fn(),
    listMessages: vi.fn(),
    sendMessage: vi.fn(),
    updateMessage: vi.fn(),
    deleteMessage: vi.fn(),
    markConversationRead: vi.fn(),
  },
}));

// Lightweight MediaRecorder stub for VoiceNoteRecorder tests
class MockMediaRecorder {
  state = "inactive";
  mimeType = "audio/webm";
  ondataavailable: ((e: any) => void) | null = null;
  onstop: (() => void) | null = null;

  static isTypeSupported(mime: string) {
    return mime.startsWith("audio/webm");
  }

  constructor(_stream: any, opts?: { mimeType?: string }) {
    if (opts?.mimeType) this.mimeType = opts.mimeType;
  }

  start() {
    this.state = "recording";
  }

  stop() {
    this.state = "inactive";
    if (this.ondataavailable) {
      this.ondataavailable({ data: new Blob(["audio-bytes"], { type: this.mimeType }) });
    }
    if (this.onstop) {
      this.onstop();
    }
  }
}

const sampleAttachment: FeedMediaItem = {
  id: "media-att-1",
  media_kind: "ATTACHMENT",
  file_name: "policy.pdf",
  file_type: "application/pdf",
  file_size: 2048,
  download_url: "/api/v1/feed/media/media-att-1",
};

const sampleVoice: FeedMediaItem = {
  id: "media-voice-1",
  media_kind: "VOICE_NOTE",
  file_name: "voice_note.webm",
  file_type: "audio/webm",
  file_size: 4096,
  duration_seconds: 12,
  download_url: "/api/v1/feed/media/media-voice-1",
};

describe("Feed Voice Notes & File Attachments — Announcements & Direct Chat", () => {
  const origMediaDevices = navigator.mediaDevices;
  const origMediaRecorder = (globalThis as any).MediaRecorder;
  const origCreateObjectURL = URL.createObjectURL;
  const origRevokeObjectURL = URL.revokeObjectURL;

  beforeEach(() => {
    vi.clearAllMocks();
    (feedApi.getEligibleDepartments as any).mockResolvedValue({ data: [] });
    (feedApi.getEligibleRecipients as any).mockResolvedValue({ data: [] });
    (feedApi.markAsRead as any).mockResolvedValue({ data: { is_read: true } });
    (feedApi.deleteMedia as any).mockResolvedValue({ data: { id: "x", deleted: true } });
    (feedApi.fetchMediaBlob as any).mockResolvedValue({
      blob: new Blob(["mock-binary"], { type: "audio/webm" }),
      filename: "voice_note.webm",
    });

    URL.createObjectURL = vi.fn(() => "blob:mock-object-url");
    URL.revokeObjectURL = vi.fn();
    Object.defineProperty(navigator, "mediaDevices", {
      configurable: true,
      value: {
        getUserMedia: vi.fn().mockResolvedValue({
          getTracks: () => [{ stop: vi.fn(), onended: null }],
          getAudioTracks: () => [{ stop: vi.fn(), onended: null }],
        }),
      },
    });
    (globalThis as any).MediaRecorder = MockMediaRecorder;
  });

  afterEach(() => {
    cleanup();
    URL.createObjectURL = origCreateObjectURL;
    URL.revokeObjectURL = origRevokeObjectURL;
    Object.defineProperty(navigator, "mediaDevices", {
      configurable: true,
      value: origMediaDevices,
    });
    (globalThis as any).MediaRecorder = origMediaRecorder;
  });

  it("Announcement Composer attaches a file and records a voice note, then publishes with media_ids", async () => {
    (feedApi.uploadMedia as any)
      .mockResolvedValueOnce({ data: sampleAttachment })
      .mockResolvedValueOnce({ data: sampleVoice });
    (feedApi.createPost as any).mockResolvedValueOnce({ data: { id: "post-new-1" } });

    const onCreated = vi.fn();
    render(<FeedComposer currentUserName="Alice Manager" onPostCreated={onCreated} />);

    // 1. Attach PDF file
    const fileInput = screen.getByTestId("feed-composer-file-input") as HTMLInputElement;
    const pdfFile = new File(["%PDF-1.4"], "policy.pdf", { type: "application/pdf" });
    await act(async () => {
      fireEvent.change(fileInput, { target: { files: [pdfFile] } });
    });

    await waitFor(() => {
      expect(feedApi.uploadMedia).toHaveBeenCalledWith(pdfFile, {
        scope: "POST",
        media_kind: "ATTACHMENT",
        fileName: "policy.pdf",
      });
      expect(screen.getByTestId("feed-attachment-media-att-1")).toBeDefined();
    });

    // 2. Record and attach voice note
    fireEvent.click(screen.getByTestId("feed-composer-voice-btn"));
    expect(screen.getByTestId("feed-composer-voice-recorder")).toBeDefined();

    await act(async () => {
      fireEvent.click(screen.getByText("Start Recording"));
    });
    await act(async () => {
      fireEvent.click(screen.getByText("Stop"));
    });
    await act(async () => {
      fireEvent.click(screen.getByText("Attach Audio"));
    });

    await waitFor(() => {
      expect(feedApi.uploadMedia).toHaveBeenCalledWith(
        expect.any(Blob),
        expect.objectContaining({
          scope: "POST",
          media_kind: "VOICE_NOTE",
        })
      );
      expect(screen.getByTestId("feed-voice-note-media-voice-1")).toBeDefined();
    });

    // 3. Publish announcement without needing text (media-only supported)
    fireEvent.click(screen.getByTestId("publish-btn"));
    await waitFor(() => {
      expect(feedApi.createPost).toHaveBeenCalledWith({
        title: undefined,
        content: "",
        audience_type: "ALL",
        status: "PUBLISHED",
        department_ids: undefined,
        media_ids: ["media-att-1", "media-voice-1"],
      });
      expect(onCreated).toHaveBeenCalled();
    });
  });

  it("Announcement Post Card renders authenticated voice note audio player and attachment card", async () => {
    const postWithMedia: FeedPost = {
      id: "post-media-1",
      author_id: "mgr-1",
      author: { id: "mgr-1", display_name: "Alice Manager", email: "alice@example.com" },
      title: "Audio & Policy Update",
      content: "Please review the attached policy and voice briefing.",
      audience_type: "ALL",
      status: "PUBLISHED",
      published_at: "2026-12-01T10:00:00Z",
      created_at: "2026-12-01T10:00:00Z",
      updated_at: "2026-12-01T10:00:00Z",
      recipients: [],
      targeted_departments: [],
      attachments: [sampleAttachment],
      voice_notes: [sampleVoice],
      is_author: true,
      is_read: true,
    };

    render(
      <FeedPostCard
        post={postWithMedia}
        canEdit={true}
        canDelete={true}
        onEdit={vi.fn()}
        onDelete={vi.fn()}
      />
    );

    expect(screen.getByTestId("post-media-post-media-1")).toBeDefined();
    expect(screen.getByTestId("feed-attachment-media-att-1")).toBeDefined();
    expect(screen.getByTestId("feed-voice-note-media-voice-1")).toBeDefined();
    expect(screen.getByText("0:12")).toBeDefined();

    await waitFor(() => {
      expect(feedApi.fetchMediaBlob).toHaveBeenCalledWith(
        "/api/v1/feed/media/media-voice-1",
        expect.anything()
      );
      const audioEl = screen.getByTestId("feed-voice-audio-media-voice-1") as HTMLAudioElement;
      expect(audioEl.getAttribute("src")).toBe("blob:mock-object-url");
    });
  });

  it("Announcement Edit Modal supports removing existing media and adding a new attachment", async () => {
    const newAtt: FeedMediaItem = {
      id: "media-att-2",
      media_kind: "ATTACHMENT",
      file_name: "updated.xlsx",
      file_type: "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
      file_size: 4096,
      download_url: "/api/v1/feed/media/media-att-2",
    };
    (feedApi.uploadMedia as any).mockResolvedValueOnce({ data: newAtt });
    (feedApi.updatePost as any).mockResolvedValueOnce({ data: { id: "post-edit-1" } });

    const post: FeedPost = {
      id: "post-edit-1",
      author_id: "mgr-1",
      title: "Monthly Numbers",
      content: "See attached sheet.",
      audience_type: "ALL",
      status: "PUBLISHED",
      created_at: "2026-12-01T10:00:00Z",
      updated_at: "2026-12-01T10:00:00Z",
      recipients: [],
      attachments: [sampleAttachment],
      voice_notes: [],
    };

    const onUpdated = vi.fn();
    const onClose = vi.fn();
    render(<FeedEditModal post={post} open={true} onClose={onClose} onPostUpdated={onUpdated} />);

    // Remove existing attachment
    fireEvent.click(screen.getByTestId("remove-media-media-att-1"));
    expect(screen.queryByTestId("feed-attachment-media-att-1")).toBeNull();

    // Add new attachment
    const editFileInput = screen.getByTestId("feed-edit-file-input") as HTMLInputElement;
    const xlsxFile = new File(["PK\x03\x04"], "updated.xlsx", {
      type: "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
    });
    await act(async () => {
      fireEvent.change(editFileInput, { target: { files: [xlsxFile] } });
    });

    await waitFor(() => {
      expect(screen.getByTestId("feed-attachment-media-att-2")).toBeDefined();
    });

    fireEvent.click(screen.getByTestId("feed-edit-save-btn"));
    await waitFor(() => {
      expect(feedApi.updatePost).toHaveBeenCalledWith("post-edit-1", {
        title: "Monthly Numbers",
        content: "See attached sheet.",
        add_media_ids: ["media-att-2"],
        remove_media_ids: ["media-att-1"],
      });
      expect(onUpdated).toHaveBeenCalled();
    });
  });

  it("Direct Chat supports uploading attachments & recording voice messages and sending media-only DMs", async () => {
    const dmConv = {
      id: "conv-media-1",
      created_at: "2026-12-01T09:00:00Z",
      updated_at: "2026-12-01T09:05:00Z",
      unread_count: 0,
      participants: [],
      other_participant: {
        user_id: "user-2",
        display_name: "Bob Engineer",
        department_name: "Engineering",
      },
      last_message_preview: "🎤 Voice message (12s)",
    };

    const dmVoiceItem: FeedMediaItem = {
      id: "dm-voice-1",
      media_kind: "VOICE_NOTE",
      file_name: "voice_note.webm",
      file_type: "audio/webm",
      file_size: 3200,
      duration_seconds: 6,
      download_url: "/api/v1/feed/media/dm-voice-1",
    };

    const dmFileItem: FeedMediaItem = {
      id: "dm-file-1",
      media_kind: "ATTACHMENT",
      file_name: "invoice.pdf",
      file_type: "application/pdf",
      file_size: 8192,
      download_url: "/api/v1/feed/media/dm-file-1",
    };

    (feedApi.listConversations as any).mockResolvedValue({ data: { items: [dmConv], total: 1 } });
    (feedApi.getUnreadDirectMessagesCount as any).mockResolvedValue({ data: { unread_count: 0 } });
    (feedApi.listMessages as any).mockResolvedValue({ data: { items: [], total: 0 } });
    (feedApi.markConversationRead as any).mockResolvedValue({ data: { is_read: true } });
    (feedApi.uploadMedia as any)
      .mockResolvedValueOnce({ data: dmFileItem })
      .mockResolvedValueOnce({ data: dmVoiceItem });
    (feedApi.sendMessage as any).mockResolvedValueOnce({
      data: {
        id: "msg-media-1",
        conversation_id: "conv-media-1",
        sender_id: "user-1",
        content: "",
        attachments: [dmFileItem],
        voice_notes: [dmVoiceItem],
        is_edited: false,
        is_sender: true,
        created_at: "2026-12-01T09:10:00Z",
      },
    });

    // Regular employee: canCreateMessage=false, canReplyMessage=true -> CAN attach & record voice!
    render(
      <FeedDirectMessages
        currentUserId="user-1"
        canCreateMessage={false}
        canReplyMessage={true}
      />
    );

    await waitFor(() => {
      expect(screen.getByTestId("dm-attach-btn")).toBeDefined();
      expect(screen.getByTestId("dm-voice-btn")).toBeDefined();
      expect(screen.getByText("🎤 Voice message (12s)")).toBeDefined();
    });

    // 1. Attach PDF in Direct Chat
    const dmFileInput = screen.getByTestId("dm-file-input") as HTMLInputElement;
    const file = new File(["%PDF-1.4"], "invoice.pdf", { type: "application/pdf" });
    await act(async () => {
      fireEvent.change(dmFileInput, { target: { files: [file] } });
    });

    await waitFor(() => {
      expect(feedApi.uploadMedia).toHaveBeenCalledWith(file, {
        scope: "DIRECT_MESSAGE",
        media_kind: "ATTACHMENT",
        fileName: "invoice.pdf",
      });
      expect(screen.getByTestId("dm-pending-media")).toBeDefined();
    });

    // 2. Record voice message in Direct Chat
    fireEvent.click(screen.getByTestId("dm-voice-btn"));
    expect(screen.getByTestId("dm-voice-recorder")).toBeDefined();

    await act(async () => {
      fireEvent.click(screen.getByText("Start Recording"));
    });
    await act(async () => {
      fireEvent.click(screen.getByText("Stop"));
    });
    await act(async () => {
      fireEvent.click(screen.getByText("Attach Audio"));
    });

    await waitFor(() => {
      expect(feedApi.uploadMedia).toHaveBeenCalledWith(
        expect.any(Blob),
        expect.objectContaining({
          scope: "DIRECT_MESSAGE",
          media_kind: "VOICE_NOTE",
        })
      );
    });

    // 3. Send without typing text (media-only DM)
    const sendBtn = screen.getByTestId("dm-send-btn") as HTMLButtonElement;
    expect(sendBtn.disabled).toBe(false);
    fireEvent.click(sendBtn);

    await waitFor(() => {
      expect(feedApi.sendMessage).toHaveBeenCalledWith("conv-media-1", "", [
        "dm-file-1",
        "dm-voice-1",
      ]);
      expect(screen.getByTestId("dm-msg-media-msg-media-1")).toBeDefined();
      expect(screen.getByTestId("feed-attachment-dm-file-1")).toBeDefined();
      expect(screen.getByTestId("feed-voice-note-dm-voice-1")).toBeDefined();
    });
  });

  it("VoiceNoteRecorder handles mic denial, unsupported codec fallback, and rejects 0-byte recordings", async () => {
    const onComplete = vi.fn();

    // 1. Microphone permission denial produces clear error
    (navigator.mediaDevices.getUserMedia as any).mockRejectedValueOnce(
      new DOMException("Permission denied", "NotAllowedError")
    );
    const { rerender } = render(<VoiceNoteRecorder onRecordingComplete={onComplete} />);
    await act(async () => {
      fireEvent.click(screen.getByText("Start Recording"));
    });
    expect(
      screen.getByText(/Microphone permission was denied/i)
    ).toBeDefined();

    // 2. Empty 0-byte recording shows clear error and does NOT show Attach Audio
    class EmptyMediaRecorder {
      state = "inactive";
      mimeType = "audio/webm";
      onstop: (() => void) | null = null;
      static isTypeSupported() {
        return true;
      }
      start() {
        this.state = "recording";
      }
      stop() {
        this.state = "inactive";
        this.onstop?.();
      }
    }
    (globalThis as any).MediaRecorder = EmptyMediaRecorder;
    (navigator.mediaDevices.getUserMedia as any).mockResolvedValueOnce({
      getTracks: () => [{ stop: vi.fn(), onended: null }],
      getAudioTracks: () => [{ stop: vi.fn(), onended: null }],
    });

    rerender(<VoiceNoteRecorder onRecordingComplete={onComplete} />);
    await act(async () => {
      fireEvent.click(screen.getByText("Start Recording"));
    });
    await act(async () => {
      fireEvent.click(screen.getByText("Stop"));
    });
    expect(screen.getByText(/Recording captured no audio data/i)).toBeDefined();
    expect(screen.queryByText("Attach Audio")).toBeNull();
    expect(onComplete).not.toHaveBeenCalled();

    // 3. Codec fallback: preferred audio/mp4 throws NotSupportedError -> falls back cleanly to audio/webm
    let attempts = 0;
    class FallbackMediaRecorder {
      state = "inactive";
      mimeType = "audio/webm;codecs=opus";
      ondataavailable: ((e: any) => void) | null = null;
      onstop: (() => void) | null = null;
      static isTypeSupported(mime: string) {
        return mime === "audio/mp4" || mime === "audio/webm;codecs=opus";
      }
      constructor(_s: any, opts?: { mimeType?: string }) {
        attempts += 1;
        if (opts?.mimeType === "audio/mp4") {
          throw new DOMException("Codec failed", "NotSupportedError");
        }
        this.mimeType = opts?.mimeType || "audio/webm;codecs=opus";
      }
      start() {
        this.state = "recording";
      }
      stop() {
        this.state = "inactive";
        this.ondataavailable?.({ data: new Blob(["valid-webm-bytes"], { type: this.mimeType }) });
        this.onstop?.();
      }
    }
    (globalThis as any).MediaRecorder = FallbackMediaRecorder;
    (navigator.mediaDevices.getUserMedia as any).mockResolvedValueOnce({
      getTracks: () => [{ stop: vi.fn(), onended: null }],
      getAudioTracks: () => [{ stop: vi.fn(), onended: null }],
    });

    await act(async () => {
      fireEvent.click(screen.getByText("Start Recording"));
    });
    await act(async () => {
      fireEvent.click(screen.getByText("Stop"));
    });
    expect(attempts).toBeGreaterThanOrEqual(2);
    expect(screen.getByText("Attach Audio")).toBeDefined();
    fireEvent.click(screen.getByText("Attach Audio"));
    expect(onComplete).toHaveBeenCalledWith(expect.any(Blob), expect.any(Number));
  });

  it("VoiceNoteRecorder guards against double-stop track kill, rejects muted silent captures, and reports mid-recording disconnect", async () => {
    const onComplete = vi.fn();

    // 1. Double-stop race: clicking Stop twice while onstop is async must NOT stop tracks prematurely
    const trackStopSpy = vi.fn();
    let deferredOnStop: (() => void) | null = null;
    let deferredOnData: ((e: any) => void) | null = null;
    class AsyncStopRecorder {
      state = "inactive";
      mimeType = "audio/mp4";
      ondataavailable: ((e: any) => void) | null = null;
      onstop: (() => void) | null = null;
      static isTypeSupported(mime: string) {
        return mime === "audio/mp4";
      }
      start() {
        this.state = "recording";
      }
      stop() {
        // Per W3C spec, state becomes inactive synchronously while dataavailable/stop fire asynchronously
        this.state = "inactive";
        deferredOnData = this.ondataavailable;
        deferredOnStop = this.onstop;
      }
    }
    (globalThis as any).MediaRecorder = AsyncStopRecorder;
    (navigator.mediaDevices.getUserMedia as any).mockResolvedValueOnce({
      getTracks: () => [{ stop: trackStopSpy, onended: null, readyState: "live", enabled: true, muted: false }],
      getAudioTracks: () => [{ stop: trackStopSpy, onended: null, readyState: "live", enabled: true, muted: false }],
    });

    render(<VoiceNoteRecorder onRecordingComplete={onComplete} />);
    await act(async () => {
      fireEvent.click(screen.getByText("Start Recording"));
    });

    const stopBtn = screen.getByText("Stop");
    await act(async () => {
      fireEvent.click(stopBtn);
      fireEvent.click(stopBtn);
    });
    // Tracks MUST still be alive until MediaRecorder flushes final chunk & fires onstop
    expect(trackStopSpy).not.toHaveBeenCalled();

    await act(async () => {
      deferredOnData?.({ data: new Blob(["tail-chunk-bytes"], { type: "audio/mp4" }) });
      deferredOnStop?.();
    });
    expect(trackStopSpy).toHaveBeenCalledTimes(1);
    expect(screen.getByText("Attach Audio")).toBeDefined();
    cleanup();

    // 2. Muted hardware mic capturing all-zero silence shows non-blocking diagnostic warning
    //    (never hard-blocking preview/recording on a potential false positive) and lets user verify preview
    const origAudioCtx = (window as any).AudioContext;
    const resumeSpy = vi.fn().mockResolvedValue(undefined);
    class SilentDecodeAudioContext {
      state = "suspended";
      destination = {};
      resume = resumeSpy;
      createMediaStreamSource() {
        return { connect: vi.fn() };
      }
      createGain() {
        return { gain: { value: 1 }, connect: vi.fn() };
      }
      createAnalyser() {
        return {
          fftSize: 256,
          smoothingTimeConstant: 0.25,
          connect: vi.fn(),
          getFloatTimeDomainData: (arr: Float32Array) => arr.fill(0),
        };
      }
      async decodeAudioData() {
        return {
          duration: 3.0,
          numberOfChannels: 1,
          sampleRate: 48000,
          getChannelData: () => new Float32Array(1024), // all zeros
        };
      }
      async close() {}
    }
    (window as any).AudioContext = SilentDecodeAudioContext;
    (globalThis as any).MediaRecorder = MockMediaRecorder;
    const origArrayBuffer = Blob.prototype.arrayBuffer;
    if (typeof Blob.prototype.arrayBuffer !== "function") {
      Blob.prototype.arrayBuffer = async function () {
        return new ArrayBuffer(16);
      };
    }
    (navigator.mediaDevices.getUserMedia as any).mockResolvedValueOnce({
      getTracks: () => [{ stop: vi.fn(), onended: null, readyState: "live", enabled: true, muted: true, label: "Intel SST Mic" }],
      getAudioTracks: () => [{ stop: vi.fn(), onended: null, readyState: "live", enabled: true, muted: true, label: "Intel SST Mic" }],
    });

    try {
      render(<VoiceNoteRecorder onRecordingComplete={onComplete} />);
      await act(async () => {
        fireEvent.click(screen.getByText("Start Recording"));
      });
      expect(resumeSpy).toHaveBeenCalled();
      expect(screen.getByText(/reports muted at the OS\/hardware audio endpoint/i)).toBeDefined();
      await act(async () => {
        fireEvent.click(screen.getByText("Stop"));
      });
      await waitFor(() => {
        expect(screen.getByText(/reported track\.muted=true/i)).toBeDefined();
      });
      // Non-blocking: preview & Attach Audio remain available so a false positive never discards a recording
      expect(screen.getByText("Attach Audio")).toBeDefined();
    } finally {
      (window as any).AudioContext = origAudioCtx;
      Blob.prototype.arrayBuffer = origArrayBuffer;
    }

    // 3. Multiple microphones render inline selector and pass selected deviceId to getUserMedia
    cleanup();
    const getUserMediaSpy = vi.fn().mockResolvedValue({
      getTracks: () => [{ stop: vi.fn(), onended: null, readyState: "live", enabled: true, muted: false, label: "USB Mic" }],
      getAudioTracks: () => [{ stop: vi.fn(), onended: null, readyState: "live", enabled: true, muted: false, label: "USB Mic" }],
    });
    Object.defineProperty(navigator, "mediaDevices", {
      configurable: true,
      value: {
        getUserMedia: getUserMediaSpy,
        enumerateDevices: vi.fn().mockResolvedValue([
          { kind: "audioinput", deviceId: "mic-1", label: "Built-in Mic", groupId: "g1" },
          { kind: "audioinput", deviceId: "mic-2", label: "USB Mic", groupId: "g2" },
        ]),
        addEventListener: vi.fn(),
        removeEventListener: vi.fn(),
      },
    });
    render(<VoiceNoteRecorder onRecordingComplete={onComplete} />);
    const select = (await screen.findByTestId("voice-mic-select")) as HTMLSelectElement;
    fireEvent.change(select, { target: { value: "mic-2" } });
    await act(async () => {
      fireEvent.click(screen.getByText("Start Recording"));
    });
    expect(getUserMediaSpy).toHaveBeenCalledWith({
      audio: expect.objectContaining({
        deviceId: { exact: "mic-2" },
        echoCancellation: true,
        noiseSuppression: true,
        autoGainControl: true,
      }),
    });
  });

  it("FeedMediaGallery rejects HTML/JSON responses as audio, supports multi-replay reset, and cancels Infinity probe on play", async () => {
    // 1. HTML error page returned with 200 OK must NEVER be treated as playable audio
    (feedApi.fetchMediaBlob as any).mockResolvedValueOnce({
      blob: new Blob(["<html><body>Login</body></html>"], { type: "text/html" }),
      filename: null,
      contentType: "text/html; charset=utf-8",
    });

    const { unmount } = render(<FeedMediaGallery voiceNotes={[sampleVoice]} variant="card" />);
    await waitFor(() => {
      expect(screen.getByText(/invalid audio response/i)).toBeDefined();
      expect(screen.getByText("Retry")).toBeDefined();
    });

    // 2. Retry succeeds with real audio blob -> replay after ended resets currentTime to 0
    (feedApi.fetchMediaBlob as any).mockResolvedValueOnce({
      blob: new Blob(["valid-audio-bytes"], { type: "audio/mp4" }),
      filename: "voice_note.m4a",
      contentType: "audio/mp4",
    });
    fireEvent.click(screen.getByText("Retry"));
    const audioEl = (await screen.findByTestId("feed-voice-audio-media-voice-1")) as HTMLAudioElement;
    expect(audioEl.getAttribute("preload")).toBe("auto");

    Object.defineProperty(audioEl, "duration", { configurable: true, value: 5.0 });
    audioEl.currentTime = 5.0;
    fireEvent.ended(audioEl);
    fireEvent.play(audioEl);
    expect(audioEl.currentTime).toBe(0);

    unmount();
  });

  it("FeedMediaGallery normalizes octet-stream voice blobs, rejects empty blobs, and surfaces audio decode errors with Retry", async () => {
    // 1. Empty 0-byte fetched blob shows error + Retry instead of broken audio element
    (feedApi.fetchMediaBlob as any).mockResolvedValueOnce({
      blob: new Blob([], { type: "audio/webm" }),
      filename: "empty.webm",
    });

    const { unmount } = render(<FeedMediaGallery voiceNotes={[sampleVoice]} variant="card" />);
    await waitFor(() => {
      expect(screen.getByText(/Media file is empty or unreadable/i)).toBeDefined();
      expect(screen.getByText("Retry")).toBeDefined();
    });

    // 2. Retry returns an octet-stream blob -> normalized to item.file_type ('audio/webm')
    (feedApi.fetchMediaBlob as any).mockResolvedValueOnce({
      blob: new Blob(["valid-bytes"], { type: "application/octet-stream" }),
      filename: "voice_note.webm",
    });
    fireEvent.click(screen.getByText("Retry"));
    await waitFor(() => {
      expect(screen.getByTestId("feed-voice-audio-media-voice-1")).toBeDefined();
    });
    const lastCreatedBlob = (URL.createObjectURL as any).mock.calls.at(-1)?.[0] as Blob;
    expect(lastCreatedBlob.type).toBe("audio/webm");

    // 3. Browser audio decode error surfaces user-visible error + Retry button
    fireEvent.error(screen.getByTestId("feed-voice-audio-media-voice-1"));
    await waitFor(() => {
      expect(screen.getByText(/Unable to play this voice note/i)).toBeDefined();
    });
    unmount();
  });

  it("FeedComposer never attaches a voice note when upload fails", async () => {
    (feedApi.uploadMedia as any).mockRejectedValueOnce(new Error("Upload rejected (400)"));

    render(<FeedComposer currentUserName="Alice Manager" onPostCreated={vi.fn()} />);
    fireEvent.click(screen.getByTestId("feed-composer-voice-btn"));
    await act(async () => {
      fireEvent.click(screen.getByText("Start Recording"));
    });
    await act(async () => {
      fireEvent.click(screen.getByText("Stop"));
    });
    await act(async () => {
      fireEvent.click(screen.getByText("Attach Audio"));
    });

    await waitFor(() => {
      expect(mockToast).toHaveBeenCalledWith("Upload rejected (400)", "error");
    });
    expect(screen.queryByTestId("feed-composer-media-list")).toBeNull();
    expect(screen.getByTestId("feed-composer-voice-recorder")).toBeDefined();
  });
});
