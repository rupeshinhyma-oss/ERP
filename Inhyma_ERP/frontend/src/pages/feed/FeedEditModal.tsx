import { useState, useEffect, useRef, useMemo } from "react";
import { Modal } from "@/components/ui";
import { feedApi, inferVoiceFileName } from "@/lib/feedApi";
import { useToast } from "@/lib/toast";
import { errorMessage } from "@/lib/api";
import { VoiceNoteRecorder } from "@/components/VoiceNoteRecorder";
import { FEED_ATTACHMENT_ACCEPT, FeedMediaGallery } from "./FeedMediaGallery";
import {
  MAX_FEED_ATTACHMENT_BYTES,
  MAX_FEED_MEDIA_PER_ITEM,
  MAX_FEED_POST_CONTENT_LENGTH,
  MAX_FEED_VOICE_BYTES,
  type FeedMediaItem,
  type FeedPost,
  type FeedPostUpdatePayload,
} from "@/types/feed";

interface FeedEditModalProps {
  post: FeedPost | null;
  open: boolean;
  onClose: () => void;
  onPostUpdated: () => void;
}

export function FeedEditModal({
  post,
  open,
  onClose,
  onPostUpdated,
}: FeedEditModalProps) {
  const showToast = useToast();
  const [title, setTitle] = useState("");
  const [content, setContent] = useState("");
  const [publishNow, setPublishNow] = useState(false);
  const [submitting, setSubmitting] = useState(false);

  const [existingMedia, setExistingMedia] = useState<FeedMediaItem[]>([]);
  const [removedMediaIds, setRemovedMediaIds] = useState<string[]>([]);
  const [addedMedia, setAddedMedia] = useState<FeedMediaItem[]>([]);
  const [uploadingMedia, setUploadingMedia] = useState(false);
  const [showVoiceRecorder, setShowVoiceRecorder] = useState(false);
  const fileInputRef = useRef<HTMLInputElement | null>(null);
  const previewUrlsRef = useRef<Set<string>>(new Set());

  const revokePreviewUrls = () => {
    previewUrlsRef.current.forEach((url) => URL.revokeObjectURL(url));
    previewUrlsRef.current.clear();
  };

  useEffect(() => {
    return () => {
      revokePreviewUrls();
    };
  }, []);

  useEffect(() => {
    if (post) {
      setTitle(post.title || "");
      setContent(post.content || "");
      setPublishNow(false);
      setExistingMedia([...(post.voice_notes || []), ...(post.attachments || [])]);
      setRemovedMediaIds([]);
      setAddedMedia([]);
      setShowVoiceRecorder(false);
      revokePreviewUrls();
    }
  }, [post]);

  const combinedMedia = useMemo(
    () => [...existingMedia, ...addedMedia],
    [existingMedia, addedMedia]
  );
  const combinedAttachments = useMemo(
    () => combinedMedia.filter((m) => m.media_kind !== "VOICE_NOTE"),
    [combinedMedia]
  );
  const combinedVoiceNotes = useMemo(
    () => combinedMedia.filter((m) => m.media_kind === "VOICE_NOTE"),
    [combinedMedia]
  );

  if (!post) return null;

  const handleAttachFiles = async (files: FileList | File[]) => {
    const fileArray = Array.from(files || []);
    if (fileArray.length === 0) return;

    if (combinedMedia.length + fileArray.length > MAX_FEED_MEDIA_PER_ITEM) {
      showToast(
        `An announcement can have at most ${MAX_FEED_MEDIA_PER_ITEM} files or voice notes.`,
        "warning"
      );
      if (fileInputRef.current) fileInputRef.current.value = "";
      return;
    }

    setUploadingMedia(true);
    try {
      for (const file of fileArray) {
        if (file.size > MAX_FEED_ATTACHMENT_BYTES) {
          showToast(
            `"${file.name}" exceeds the ${MAX_FEED_ATTACHMENT_BYTES / (1024 * 1024)} MB limit.`,
            "warning"
          );
          continue;
        }
        const res = await feedApi.uploadMedia(file, {
          scope: "POST",
          media_kind: "ATTACHMENT",
          fileName: file.name,
        });
        let localUrl: string | undefined;
        if (file.type.startsWith("image/") && !file.type.includes("svg") && typeof URL.createObjectURL === "function") {
          localUrl = URL.createObjectURL(file);
          previewUrlsRef.current.add(localUrl);
        }
        setAddedMedia((prev) => [...prev, { ...res.data, local_preview_url: localUrl }]);
      }
    } catch (err) {
      showToast(errorMessage(err) || "Failed to upload attachment.", "error");
    } finally {
      setUploadingMedia(false);
      if (fileInputRef.current) fileInputRef.current.value = "";
    }
  };

  const handleVoiceRecordingComplete = async (blob: Blob, durationSeconds: number) => {
    if (!blob || blob.size === 0) {
      showToast("Voice recording is empty. Please record again.", "warning");
      return;
    }
    if (blob.size > MAX_FEED_VOICE_BYTES) {
      showToast(
        `Voice note exceeds the ${MAX_FEED_VOICE_BYTES / (1024 * 1024)} MB limit.`,
        "warning"
      );
      return;
    }
    if (combinedMedia.length >= MAX_FEED_MEDIA_PER_ITEM) {
      showToast(
        `An announcement can have at most ${MAX_FEED_MEDIA_PER_ITEM} files or voice notes.`,
        "warning"
      );
      return;
    }
    setUploadingMedia(true);
    try {
      const res = await feedApi.uploadMedia(blob, {
        scope: "POST",
        media_kind: "VOICE_NOTE",
        fileName: inferVoiceFileName(blob.type),
        durationSeconds,
      });
      if (!res?.data?.id) {
        throw new Error("Voice note upload returned an invalid response.");
      }
      let localUrl: string | undefined;
      if (typeof URL.createObjectURL === "function") {
        localUrl = URL.createObjectURL(blob);
        previewUrlsRef.current.add(localUrl);
      }
      setAddedMedia((prev) => [...prev, { ...res.data, local_preview_url: localUrl }]);
      setShowVoiceRecorder(false);
    } catch (err) {
      showToast(errorMessage(err) || "Failed to upload voice note.", "error");
    } finally {
      setUploadingMedia(false);
    }
  };

  const handleRemoveMedia = async (item: FeedMediaItem) => {
    const isAdded = addedMedia.some((m) => m.id === item.id);
    if (isAdded) {
      setAddedMedia((prev) => prev.filter((m) => m.id !== item.id));
      if (item.local_preview_url) {
        URL.revokeObjectURL(item.local_preview_url);
        previewUrlsRef.current.delete(item.local_preview_url);
      }
      if (typeof feedApi.deleteMedia === "function") {
        try {
          await feedApi.deleteMedia(item.id);
        } catch {
          // Non-fatal cleanup
        }
      }
    } else {
      setExistingMedia((prev) => prev.filter((m) => m.id !== item.id));
      setRemovedMediaIds((prev) => (prev.includes(item.id) ? prev : [...prev, item.id]));
    }
  };

  const handleSubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!content.trim() && combinedMedia.length === 0) {
      showToast("Message content is required.", "warning");
      return;
    }
    if (content.length > MAX_FEED_POST_CONTENT_LENGTH) {
      showToast(
        `Message content must not exceed ${MAX_FEED_POST_CONTENT_LENGTH.toLocaleString()} characters.`,
        "warning"
      );
      return;
    }

    setSubmitting(true);
    try {
      const payload: FeedPostUpdatePayload = {
        title: title.trim() || undefined,
        content: content.trim(),
      };

      if (post.status === "DRAFT" && publishNow) {
        payload.status = "PUBLISHED";
      }
      if (addedMedia.length > 0) {
        payload.add_media_ids = addedMedia.map((m) => m.id);
      }
      if (removedMediaIds.length > 0) {
        payload.remove_media_ids = removedMediaIds;
      }

      await feedApi.updatePost(post.id, payload);
      showToast("Announcement updated successfully.", "success");
      onPostUpdated();
      onClose();
    } catch (err) {
      showToast(errorMessage(err) || "Failed to update announcement.", "error");
    } finally {
      setSubmitting(false);
    }
  };

  return (
    <Modal
      open={open}
      title="Edit Announcement"
      onClose={onClose}
      variant="center"
      cardStyle={{ maxWidth: "600px", width: "100%" }}
      locked={submitting || uploadingMedia}
    >
      <form onSubmit={handleSubmit} data-testid="feed-edit-form">
        <div style={{ marginBottom: "16px" }}>
          <label style={{ display: "block", fontSize: "13px", fontWeight: 600, color: "#334155", marginBottom: "6px" }}>
            Title
          </label>
          <input
            type="text"
            className="feed-composer-title-input"
            value={title}
            onChange={(e) => setTitle(e.target.value)}
            disabled={submitting}
            maxLength={255}
            data-testid="feed-edit-title"
          />
        </div>

        <div style={{ marginBottom: "12px" }}>
          <label style={{ display: "block", fontSize: "13px", fontWeight: 600, color: "#334155", marginBottom: "6px" }}>
            Message Content {combinedMedia.length === 0 && <span style={{ color: "#ef4444" }}>*</span>}
          </label>
          <textarea
            className="feed-composer-textarea"
            rows={5}
            value={content}
            onChange={(e) => setContent(e.target.value)}
            disabled={submitting}
            required={combinedMedia.length === 0}
            data-testid="feed-edit-content"
          />
        </div>

        {/* Attachments & Voice Notes Editor */}
        <input
          ref={fileInputRef}
          type="file"
          multiple
          accept={FEED_ATTACHMENT_ACCEPT}
          onChange={(e) => {
            if (e.target.files) {
              void handleAttachFiles(e.target.files);
            }
          }}
          style={{ display: "none" }}
          data-testid="feed-edit-file-input"
        />
        <div className="feed-media-toolbar" style={{ marginBottom: "12px" }}>
          <div className="feed-media-toolbar-buttons">
            <button
              type="button"
              className="feed-media-trigger-btn"
              onClick={() => fileInputRef.current?.click()}
              disabled={submitting || uploadingMedia || combinedMedia.length >= MAX_FEED_MEDIA_PER_ITEM}
              data-testid="feed-edit-attach-btn"
            >
              <span>Attach File</span>
            </button>
            <button
              type="button"
              className={`feed-media-trigger-btn ${showVoiceRecorder ? "active" : ""}`}
              onClick={() => setShowVoiceRecorder((prev) => !prev)}
              disabled={submitting || uploadingMedia || combinedMedia.length >= MAX_FEED_MEDIA_PER_ITEM}
              data-testid="feed-edit-voice-btn"
            >
              <span>{showVoiceRecorder ? "Close Mic" : "Record Voice"}</span>
            </button>
          </div>
          {uploadingMedia && <span className="feed-media-uploading-note">Uploading media...</span>}
        </div>

        {showVoiceRecorder && (
          <div className="feed-media-recorder-slot">
            <VoiceNoteRecorder
              onRecordingComplete={(blob, dur) => void handleVoiceRecordingComplete(blob, dur)}
              onCancel={() => setShowVoiceRecorder(false)}
              isUploading={uploadingMedia}
            />
          </div>
        )}

        {combinedMedia.length > 0 && (
          <div style={{ marginBottom: "14px" }}>
            <FeedMediaGallery
              attachments={combinedAttachments}
              voiceNotes={combinedVoiceNotes}
              variant="composer"
              onRemove={(item) => void handleRemoveMedia(item)}
              disabled={submitting || uploadingMedia}
            />
          </div>
        )}

        {post.status === "DRAFT" && (
          <div style={{ marginBottom: "20px", display: "flex", alignItems: "center", gap: "8px" }}>
            <input
              type="checkbox"
              id="publishNowCheckbox"
              checked={publishNow}
              onChange={(e) => setPublishNow(e.target.checked)}
              disabled={submitting}
              data-testid="feed-edit-publish-now"
            />
            <label htmlFor="publishNowCheckbox" style={{ fontSize: "13.5px", color: "#1e293b", cursor: "pointer" }}>
              Publish immediately to audience
            </label>
          </div>
        )}

        <div style={{ display: "flex", justifyContent: "flex-end", gap: "10px", marginTop: "24px" }}>
          <button
            type="button"
            className="btn btn-secondary"
            onClick={onClose}
            disabled={submitting || uploadingMedia}
          >
            Cancel
          </button>
          <button
            type="submit"
            className="btn btn-primary"
            disabled={submitting || uploadingMedia}
            data-testid="feed-edit-save-btn"
            style={{ background: "#0061f2", color: "#ffffff" }}
          >
            {submitting ? "Saving..." : "Save Changes"}
          </button>
        </div>
      </form>
    </Modal>
  );
}
