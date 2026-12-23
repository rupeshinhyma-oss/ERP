"""
Validation & Security Helpers for Feed Attachments and Voice Notes.

Enforces strict allowlists, file size bounds, executable/script/XSS payload
rejection, and canonical MIME normalization for both Announcement and Direct
Chat media uploads.
"""

from __future__ import annotations

import re

from app.common.storage import guess_content_type
from app.core.exceptions import BadRequestException
from app.feed.models import FeedMediaKind

FEED_MAX_ATTACHMENT_BYTES: int = 15 * 1024 * 1024  # 15 MB per file attachment
FEED_MAX_VOICE_BYTES: int = 10 * 1024 * 1024       # 10 MB per voice note
FEED_MAX_MEDIA_PER_ITEM: int = 10                  # Max media items per announcement or DM
FEED_MAX_VOICE_DURATION_SECONDS: int = 3600        # 1 hour hard ceiling

FEED_ALLOWED_VOICE_EXTENSIONS: set[str] = {
    "webm",
    "ogg",
    "mp3",
    "wav",
    "m4a",
    "mp4",
    "aac",
    "opus",
}

FEED_ALLOWED_ATTACHMENT_EXTENSIONS: set[str] = {
    # Safe raster images (SVG explicitly excluded to prevent Stored XSS)
    "png",
    "jpg",
    "jpeg",
    "webp",
    "gif",
    # Office & plain documents
    "pdf",
    "doc",
    "docx",
    "xls",
    "xlsx",
    "ppt",
    "pptx",
    "csv",
    "txt",
    # Archives
    "zip",
    # Audio & Video
    "mp3",
    "wav",
    "ogg",
    "m4a",
    "aac",
    "mp4",
    "webm",
    "mov",
}

VOICE_CANONICAL_MIME: dict[str, str] = {
    "webm": "audio/webm",
    "ogg": "audio/ogg",
    "opus": "audio/ogg",
    "mp3": "audio/mpeg",
    "wav": "audio/wav",
    "m4a": "audio/mp4",
    "mp4": "audio/mp4",
    "aac": "audio/aac",
}

_BLOCKED_EXECUTABLE_PREFIXES: tuple[bytes, ...] = (
    b"MZ",                  # Windows PE / EXE / DLL
    b"\x7fELF",             # Linux ELF binary
    b"\xfe\xed\xfa\xce",    # Mach-O 32-bit
    b"\xce\xfa\xed\xfe",    # Mach-O 32-bit LE
    b"\xfe\xed\xfa\xcf",    # Mach-O 64-bit
    b"\xcf\xfa\xed\xfe",    # Mach-O 64-bit LE
    b"\xca\xfe\xba\xbe",    # Java class / Universal Mach-O
    b"#!",                  # Shell / script shebang
)

_BLOCKED_XSS_MARKERS: tuple[bytes, ...] = (
    b"<!doctype",
    b"<html",
    b"<script",
    b"<svg",
    b"<?php",
    b"<iframe",
    b"<object",
    b"<embed",
    b"javascript:",
    b"onerror=",
    b"onload=",
)

_BLOCKED_MIME_TYPES: set[str] = {
    "text/html",
    "application/xhtml+xml",
    "image/svg+xml",
    "text/javascript",
    "application/javascript",
    "application/ecmascript",
    "application/x-httpd-php",
    "application/x-msdownload",
    "application/x-sh",
    "application/x-shellscript",
    "application/x-executable",
}

_ZIP_CONTAINER_EXTENSIONS: set[str] = {"docx", "xlsx", "pptx", "zip"}
_MIN_VOICE_NOTE_BYTES: int = 16


def _is_valid_audio_container(ext: str, content: bytes) -> bool:
    """
    Verify actual audio container magic bytes agree with the declared extension
    so corrupted, truncated, or plain-text spoofed voice uploads are rejected
    before storage rather than failing browser decoding later.
    """
    if len(content) < _MIN_VOICE_NOTE_BYTES:
        return False
    if ext == "webm":
        # Matroska / WebM EBML header
        return content.startswith(b"\x1a\x45\xdf\xa3")
    if ext in {"ogg", "opus"}:
        return content.startswith(b"OggS")
    if ext == "wav":
        return content[:4] == b"RIFF" and content[8:12] == b"WAVE"
    if ext in {"m4a", "mp4"}:
        return content[4:8] == b"ftyp"
    if ext == "mp3":
        return content.startswith(b"ID3") or (
            content[0] == 0xFF and (content[1] & 0xE0) == 0xE0
        )
    if ext == "aac":
        return (
            content.startswith(b"ADIF")
            or content[4:8] == b"ftyp"
            or (content[0] == 0xFF and (content[1] & 0xF6) == 0xF0)
        )
    return False


def validate_feed_media_upload(
    *,
    filename: str,
    content: bytes,
    media_kind: FeedMediaKind,
    declared_content_type: str | None = None,
) -> tuple[str, set[str], int]:
    """
    Validate an uploaded Feed attachment or voice note.

    Returns ``(canonical_mime_type, allowed_extensions, max_bytes)``.
    Raises ``BadRequestException`` (HTTP 400) on any violation.
    """
    is_voice = media_kind == FeedMediaKind.VOICE_NOTE
    max_bytes = FEED_MAX_VOICE_BYTES if is_voice else FEED_MAX_ATTACHMENT_BYTES
    allowed_exts = FEED_ALLOWED_VOICE_EXTENSIONS if is_voice else FEED_ALLOWED_ATTACHMENT_EXTENSIONS
    label = "Voice note" if is_voice else "Attachment"

    if not content:
        raise BadRequestException(f"{label} file cannot be empty.")

    if len(content) > max_bytes:
        limit_mb = max_bytes // (1024 * 1024)
        raise BadRequestException(f"{label} exceeds maximum allowed size ({limit_mb} MB).")

    clean_orig = (filename or "").strip()
    ext = clean_orig.rsplit(".", 1)[-1].lower() if "." in clean_orig else ""
    if not ext or ext not in allowed_exts:
        raise BadRequestException(
            f"Unsupported {label.lower()} format '.{ext}'. "
            f"Allowed formats: {', '.join(sorted(allowed_exts))}."
        )

    norm_declared = ""
    if declared_content_type:
        norm_declared = declared_content_type.split(";", 1)[0].strip().lower()
        if norm_declared in _BLOCKED_MIME_TYPES:
            raise BadRequestException(
                f"Content type '{norm_declared}' is not permitted for Feed uploads."
            )

    # Block executable binaries across all upload kinds
    head = content[:4096]
    head_stripped = head.lstrip()
    for prefix in _BLOCKED_EXECUTABLE_PREFIXES:
        if content.startswith(prefix) or head_stripped.startswith(prefix):
            raise BadRequestException(
                "Executable or script binary content is not permitted for Feed uploads."
            )

    if is_voice:
        # MediaRecorder in browsers may label WebM/MP4 voice blobs as audio/* or video/webm or video/mp4
        if norm_declared and not (
            norm_declared.startswith("audio/")
            or norm_declared in {"video/webm", "video/mp4", "application/ogg", "application/octet-stream"}
        ):
            raise BadRequestException(
                f"Invalid voice note MIME type '{norm_declared}'. Only audio recordings are permitted."
            )
        # Validate binary container signature before XSS text-marker heuristics so genuine compressed
        # AAC/Opus audio payloads cannot false-positive on random binary byte sequences, while spoofed
        # HTML/SVG/script files (which never carry valid audio magic bytes) are unconditionally rejected.
        if not _is_valid_audio_container(ext, content):
            raise BadRequestException(
                f"Invalid or corrupted '.{ext}' voice recording. Please record or upload a valid audio file."
            )
        canonical_mime = VOICE_CANONICAL_MIME.get(ext, "audio/webm")
        return canonical_mime, allowed_exts, max_bytes

    # Block HTML / SVG / active-script payloads disguised under allowed attachment extensions
    if ext not in _ZIP_CONTAINER_EXTENSIONS:
        head_lower = head_stripped.lower()
        for marker in _BLOCKED_XSS_MARKERS:
            if marker in head_lower:
                raise BadRequestException(
                    "HTML, SVG, or script content is not permitted for Feed uploads."
                )

    canonical_mime = guess_content_type(f"file.{ext}", default="application/octet-stream")
    if canonical_mime in _BLOCKED_MIME_TYPES:
        canonical_mime = "application/octet-stream"
    return canonical_mime, allowed_exts, max_bytes


def parse_byte_range_header(range_header: str, total_size: int) -> tuple[int, int] | None:
    """
    Parse a single HTTP ``Range: bytes=start-end`` header.
    Returns ``(start, end)`` inclusive bounds, or ``None`` if invalid/unsupported.
    """
    if not range_header or total_size <= 0:
        return None
    m = re.match(r"^\s*bytes=(\d*)-(\d*)\s*$", range_header)
    if not m:
        return None
    start_s, end_s = m.group(1), m.group(2)
    if not start_s and not end_s:
        return None
    if start_s:
        start = int(start_s)
        end = int(end_s) if end_s else total_size - 1
    else:
        suffix = int(end_s)
        if suffix <= 0:
            return None
        start = max(0, total_size - suffix)
        end = total_size - 1
    if start < 0 or start >= total_size or end < start:
        return None
    end = min(end, total_size - 1)
    return start, end
