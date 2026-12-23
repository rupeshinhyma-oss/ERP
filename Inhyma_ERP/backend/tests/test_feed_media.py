"""
Comprehensive Backend Tests for Feed Voice Notes & File Attachments
(Announcements + Direct Chat).

Covers:
- Announcement file attachment & voice note upload, creation (including media-only),
  listing, editing (add/remove media), and soft-delete invalidation.
- Direct Chat file attachment & voice note upload by regular employees (`feed.interact`),
  voice-only & attachment-only DMs, conversation preview generation, and privacy-safe notifications.
- Strict entity-level authorization & IDOR prevention on `GET /api/v1/feed/media/{id}`:
  * ALL vs department-targeted SELECTED announcements
  * Draft author-only isolation
  * DM participant-only isolation (even admins outside the DM are blocked with 403)
  * Staged unattached upload uploader-only isolation
  * Direct `/uploads/private/feed/{file}` route unconditionally returns 403
- Cross-user & cross-scope attachment hijacking rejection.
- Upload security validation (blocks .svg, .html, .exe, <script>, mismatched voice MIME, empty/oversized).
- HTTP 206 Range streaming and security response headers (`nosniff`, `CSP: sandbox`, `no-store`).
"""

from __future__ import annotations

import uuid
from datetime import datetime, timezone
from pathlib import Path
from unittest.mock import AsyncMock

import pytest
import pytest_asyncio
from httpx import ASGITransport, AsyncClient
from sqlalchemy.ext.asyncio import AsyncSession, async_sessionmaker, create_async_engine
from sqlalchemy.pool import StaticPool

from app.auth.dependencies import get_auth_service, get_current_user
from app.auth.service import CurrentUser
from app.database.base import Base
from app.database.session import get_db_session
from app.main import create_application
from app.rbac.models import Role, RoleAssignmentStatus, UserRole
from app.users.models import EmploymentStatus, EmploymentType, User, UserStatus


def _make_current_user(user: User, perms: set[str], *, is_super_admin: bool = False) -> CurrentUser:
    return CurrentUser(
        id=user.id,
        username=user.username or user.email or "user",
        display_name=user.display_name or user.full_name,
        is_super_admin=is_super_admin,
        permissions=set(perms),
    )


@pytest_asyncio.fixture
async def feed_media_env(tmp_path: Path, monkeypatch):
    """Isolated in-memory SQLite DB + isolated tmp_path working directory for uploads."""
    monkeypatch.chdir(tmp_path)

    engine = create_async_engine(
        "sqlite+aiosqlite:///:memory:",
        connect_args={"check_same_thread": False},
        poolclass=StaticPool,
    )
    async with engine.begin() as conn:
        await conn.run_sync(Base.metadata.create_all)

    session_factory = async_sessionmaker(engine, class_=AsyncSession, expire_on_commit=False)

    # Seed users & departments
    async with session_factory() as db:
        dept_eng = Role(
            id=uuid.uuid4(),
            name="Engineering",
            code="ENG",
            description="Engineering Department",
            is_system=False,
        )
        dept_sales = Role(
            id=uuid.uuid4(),
            name="Sales",
            code="SALES",
            description="Sales Department",
            is_system=False,
        )
        db.add_all([dept_eng, dept_sales])

        def _mk_user(uname: str, name: str, code: str) -> User:
            return User(
                id=uuid.uuid4(),
                first_name=name.split()[0],
                last_name=name.split()[-1],
                display_name=name,
                employee_code=code,
                has_login=True,
                username=uname,
                email=f"{uname}@inhyma.test",
                password_hash="hashed-pw",
                employment_type=EmploymentType.FULL_TIME,
                employment_status=EmploymentStatus.ACTIVE,
                status=UserStatus.ACTIVE,
                is_active=True,
            )

        u_manager = _mk_user("mgr_alice", "Alice Manager", "EMP-001")
        u_eng = _mk_user("eng_bob", "Bob Engineer", "EMP-002")
        u_sales = _mk_user("sales_carol", "Carol Sales", "EMP-003")
        u_admin = _mk_user("admin_dave", "Dave Admin", "EMP-004")
        u_denied = _mk_user("denied_eve", "Eve Denied", "EMP-005")

        db.add_all([u_manager, u_eng, u_sales, u_admin, u_denied])
        await db.flush()

        db.add_all(
            [
                UserRole(
                    user_id=u_eng.id,
                    role_id=dept_eng.id,
                    status=RoleAssignmentStatus.ACTIVE,
                    is_primary=True,
                ),
                UserRole(
                    user_id=u_sales.id,
                    role_id=dept_sales.id,
                    status=RoleAssignmentStatus.ACTIVE,
                    is_primary=True,
                ),
            ]
        )
        await db.commit()

    actors = {
        "manager": _make_current_user(u_manager, {"feed.view", "feed.interact", "feed.create"}),
        "eng": _make_current_user(u_eng, {"feed.view", "feed.interact"}),
        "sales": _make_current_user(u_sales, {"feed.view", "feed.interact"}),
        "admin": _make_current_user(u_admin, {"*"}, is_super_admin=True),
        "denied_view": _make_current_user(u_denied, {"deny:feed.view"}),
        "denied_interact": _make_current_user(u_denied, {"feed.view", "deny:feed.interact"}),
    }

    active_actor: dict[str, CurrentUser] = {"current": actors["manager"]}

    app = create_application()

    async def _override_db():
        async with session_factory() as s:
            yield s

    async def _override_user():
        return active_actor["current"]

    mock_auth_service = AsyncMock()
    mock_auth_service.verify_access_token = AsyncMock(side_effect=lambda _tok: active_actor["current"])

    app.dependency_overrides[get_db_session] = _override_db
    app.dependency_overrides[get_current_user] = _override_user
    app.dependency_overrides[get_auth_service] = lambda: mock_auth_service

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://testserver") as client:
        yield {
            "client": client,
            "actors": actors,
            "set_actor": lambda key: active_actor.__setitem__("current", actors[key]),
            "dept_eng": dept_eng,
            "dept_sales": dept_sales,
            "users": {
                "manager": u_manager,
                "eng": u_eng,
                "sales": u_sales,
                "admin": u_admin,
            },
            "tmp_path": tmp_path,
        }

    await engine.dispose()


@pytest.mark.asyncio
async def test_announcement_attachment_and_voice_note_lifecycle_and_rbac(feed_media_env):
    client: AsyncClient = feed_media_env["client"]
    set_actor = feed_media_env["set_actor"]
    dept_eng: Role = feed_media_env["dept_eng"]

    # 1. Regular employee without feed.create cannot upload POST-scoped media
    set_actor("eng")
    r_denied = await client.post(
        "/api/v1/feed/media/upload",
        data={"scope": "POST", "media_kind": "ATTACHMENT"},
        files={"file": ("memo.pdf", b"%PDF-1.4\nhello\n%%EOF", "application/pdf")},
    )
    assert r_denied.status_code == 403

    # 2. Manager uploads a PDF attachment and a WebM voice note for an announcement
    set_actor("manager")
    pdf_bytes = b"%PDF-1.4\nQuarterly report body\n%%EOF"
    r_att = await client.post(
        "/api/v1/feed/media/upload",
        data={"scope": "POST", "media_kind": "ATTACHMENT"},
        files={"file": ("Q4 Report.pdf", pdf_bytes, "application/pdf")},
    )
    assert r_att.status_code == 201, r_att.text
    att_data = r_att.json()["data"]
    assert att_data["media_kind"] == "ATTACHMENT"
    assert att_data["file_type"] == "application/pdf"
    assert att_data["file_size"] == len(pdf_bytes)
    assert att_data["download_url"] == f"/api/v1/feed/media/{att_data['id']}"

    voice_bytes = b"\x1a\x45\xdf\xa3fake-webm-opus-audio-stream-data"
    r_voice = await client.post(
        "/api/v1/feed/media/upload",
        data={"scope": "POST", "media_kind": "VOICE_NOTE", "duration_seconds": "14"},
        files={"file": ("announcement_voice.webm", voice_bytes, "audio/webm;codecs=opus")},
    )
    assert r_voice.status_code == 201, r_voice.text
    voice_data = r_voice.json()["data"]
    assert voice_data["media_kind"] == "VOICE_NOTE"
    assert voice_data["file_type"] == "audio/webm"
    assert voice_data["duration_seconds"] == 14

    # 3. Staged unattached media is uploader-only (other user gets 403)
    set_actor("eng")
    assert (await client.get(att_data["download_url"])).status_code == 403
    set_actor("manager")
    r_preview = await client.get(att_data["download_url"])
    assert r_preview.status_code == 200
    assert r_preview.content == pdf_bytes

    # 4. Direct access via generic /uploads/private/feed/{stored_name} is ALWAYS 403
    feed_dir = feed_media_env["tmp_path"] / "uploads" / "private" / "feed"
    stored_files = list(feed_dir.iterdir())
    assert len(stored_files) == 2
    r_direct = await client.get(
        f"/uploads/private/feed/{stored_files[0].name}",
        headers={"Authorization": "Bearer fake-token"},
    )
    assert r_direct.status_code == 403

    # 5. Create department-targeted (Engineering) announcement with voice + attachment and EMPTY text!
    r_post = await client.post(
        "/api/v1/feed/posts",
        json={
            "title": "Engineering Audio Briefing",
            "content": "",
            "audience_type": "SELECTED",
            "department_ids": [str(dept_eng.id)],
            "status": "PUBLISHED",
            "media_ids": [att_data["id"], voice_data["id"]],
        },
    )
    assert r_post.status_code == 201, r_post.text
    post = r_post.json()["data"]
    assert len(post["attachments"]) == 1
    assert len(post["voice_notes"]) == 1
    assert post["attachments"][0]["id"] == att_data["id"]
    assert post["voice_notes"][0]["id"] == voice_data["id"]
    assert post["voice_notes"][0]["duration_seconds"] == 14

    # 6. Engineering member can see post & download attachment + Range-stream voice note
    set_actor("eng")
    r_list = await client.get("/api/v1/feed/posts")
    assert r_list.status_code == 200
    assert r_list.json()["data"]["items"][0]["voice_notes"][0]["id"] == voice_data["id"]

    r_dl = await client.get(f"{att_data['download_url']}?download=1")
    assert r_dl.status_code == 200
    assert r_dl.content == pdf_bytes
    assert r_dl.headers["x-content-type-options"] == "nosniff"
    assert "sandbox" in r_dl.headers["content-security-policy"]
    assert "attachment" in r_dl.headers["content-disposition"]

    r_range = await client.get(voice_data["download_url"], headers={"Range": "bytes=0-7"})
    assert r_range.status_code == 206
    assert r_range.content == voice_bytes[:8]
    assert r_range.headers["content-range"] == f"bytes 0-7/{len(voice_bytes)}"

    # 7. Non-targeted Sales user & non-member Admin are BLOCKED from downloading targeted post media (403)
    set_actor("sales")
    assert (await client.get(att_data["download_url"])).status_code == 403
    assert (await client.get(voice_data["download_url"])).status_code == 403

    set_actor("admin")
    assert (await client.get(att_data["download_url"])).status_code == 403

    set_actor("denied_view")
    assert (await client.get(att_data["download_url"])).status_code == 403

    # 8. Author edits announcement: removes attachment, adds text, keeps voice note
    set_actor("manager")
    r_upd = await client.patch(
        f"/api/v1/feed/posts/{post['id']}",
        json={
            "content": "Listen to the briefing below.",
            "remove_media_ids": [att_data["id"]],
        },
    )
    assert r_upd.status_code == 200, r_upd.text
    upd = r_upd.json()["data"]
    assert upd["attachments"] == []
    assert len(upd["voice_notes"]) == 1
    assert (await client.get(att_data["download_url"])).status_code == 404

    # 9. Deleting post immediately revokes access to remaining voice note (404)
    r_del = await client.delete(f"/api/v1/feed/posts/{post['id']}")
    assert r_del.status_code == 200
    set_actor("eng")
    assert (await client.get(voice_data["download_url"])).status_code == 404


@pytest.mark.asyncio
async def test_direct_chat_voice_and_attachment_participant_isolation(feed_media_env):
    client: AsyncClient = feed_media_env["client"]
    set_actor = feed_media_env["set_actor"]
    u_eng: User = feed_media_env["users"]["eng"]

    # 1. Manager starts 1:1 DM conversation with Bob (Engineering)
    set_actor("manager")
    r_conv = await client.post("/api/v1/feed/conversations", json={"recipient_id": str(u_eng.id)})
    assert r_conv.status_code == 201
    conv_id = r_conv.json()["data"]["id"]

    # 2. Bob (regular employee with feed.interact, NO feed.create) uploads a voice note & PNG attachment
    set_actor("eng")
    voice_payload = b"OggSfake-opus-voice-note-bytes"
    r_v = await client.post(
        "/api/v1/feed/media/upload",
        data={"scope": "DIRECT_MESSAGE", "media_kind": "VOICE_NOTE", "duration_seconds": "9"},
        files={"file": ("reply.ogg", voice_payload, "audio/ogg;codecs=opus")},
    )
    assert r_v.status_code == 201, r_v.text
    dm_voice = r_v.json()["data"]

    png_payload = b"\x89PNG\r\n\x1a\nfake-png-content"
    r_img = await client.post(
        "/api/v1/feed/media/upload",
        data={"scope": "DIRECT_MESSAGE", "media_kind": "ATTACHMENT"},
        files={"file": ("diagram.png", png_payload, "image/png")},
    )
    assert r_img.status_code == 201, r_img.text
    dm_img = r_img.json()["data"]

    # 3. Bob sends a voice-only DM (empty text!)
    r_msg1 = await client.post(
        f"/api/v1/feed/conversations/{conv_id}/messages",
        json={"content": "", "media_ids": [dm_voice["id"]]},
    )
    assert r_msg1.status_code == 201, r_msg1.text
    msg1 = r_msg1.json()["data"]
    assert msg1["content"] == ""
    assert len(msg1["voice_notes"]) == 1
    assert msg1["voice_notes"][0]["duration_seconds"] == 9

    # Conversation preview reflects voice message
    r_convs = await client.get("/api/v1/feed/conversations")
    assert "Voice message" in (r_convs.json()["data"]["items"][0]["last_message_preview"] or "")

    # 4. Bob sends an attachment-only DM
    r_msg2 = await client.post(
        f"/api/v1/feed/conversations/{conv_id}/messages",
        json={"content": "", "media_ids": [dm_img["id"]]},
    )
    assert r_msg2.status_code == 201
    msg2 = r_msg2.json()["data"]
    assert len(msg2["attachments"]) == 1
    assert msg2["attachments"][0]["file_name"] == "diagram.png"

    # 5. Manager (other participant) can list messages and download BOTH voice & image
    set_actor("manager")
    r_msgs = await client.get(f"/api/v1/feed/conversations/{conv_id}/messages")
    assert r_msgs.status_code == 200
    items = r_msgs.json()["data"]["items"]
    assert len(items) == 2
    assert items[0]["voice_notes"][0]["id"] == dm_voice["id"]
    assert items[1]["attachments"][0]["id"] == dm_img["id"]

    assert (await client.get(dm_voice["download_url"])).content == voice_payload
    assert (await client.get(dm_img["download_url"])).content == png_payload

    # 6. Outsiders (Carol in Sales, AND even Super Admin Dave!) are STRICTLY BLOCKED (403)
    set_actor("sales")
    assert (await client.get(dm_voice["download_url"])).status_code == 403
    assert (await client.get(dm_img["download_url"])).status_code == 403

    set_actor("admin")
    assert (await client.get(dm_voice["download_url"])).status_code == 403
    assert (await client.get(dm_img["download_url"])).status_code == 403

    # 7. User with deny:feed.interact cannot upload DM media
    set_actor("denied_interact")
    r_di = await client.post(
        "/api/v1/feed/media/upload",
        data={"scope": "DIRECT_MESSAGE", "media_kind": "VOICE_NOTE"},
        files={"file": ("blocked.webm", b"\x1a\x45\xdf\xa3test", "audio/webm")},
    )
    assert r_di.status_code == 403

    # 8. Sender deleting DM invalidates its attachment immediately
    set_actor("eng")
    assert (await client.delete(f"/api/v1/feed/messages/{msg2['id']}")).status_code == 200
    assert (await client.get(dm_img["download_url"])).status_code == 404


@pytest.mark.asyncio
async def test_feed_media_security_validation_and_hijacking_guards(feed_media_env):
    client: AsyncClient = feed_media_env["client"]
    set_actor = feed_media_env["set_actor"]
    u_eng: User = feed_media_env["users"]["eng"]

    set_actor("manager")
    # 1. Block SVG (Stored XSS)
    r_svg = await client.post(
        "/api/v1/feed/media/upload",
        data={"scope": "POST", "media_kind": "ATTACHMENT"},
        files={"file": ("evil.svg", b"<svg onload=alert(1)></svg>", "image/svg+xml")},
    )
    assert r_svg.status_code == 400

    # 2. Block HTML disguised as .txt
    r_html_txt = await client.post(
        "/api/v1/feed/media/upload",
        data={"scope": "POST", "media_kind": "ATTACHMENT"},
        files={"file": ("notes.txt", b"<html><script>alert(1)</script></html>", "text/plain")},
    )
    assert r_html_txt.status_code == 400

    # 3. Block Windows PE executable disguised as .pdf
    r_exe = await client.post(
        "/api/v1/feed/media/upload",
        data={"scope": "POST", "media_kind": "ATTACHMENT"},
        files={"file": ("fake.pdf", b"MZ\x90\x00\x03\x00\x00\x00", "application/pdf")},
    )
    assert r_exe.status_code == 400

    # 4. Block non-audio MIME or extension on VOICE_NOTE
    r_bad_voice = await client.post(
        "/api/v1/feed/media/upload",
        data={"scope": "POST", "media_kind": "VOICE_NOTE"},
        files={"file": ("pic.png", b"\x89PNG\r\n\x1a\n1234", "image/png")},
    )
    assert r_bad_voice.status_code == 400

    # 5. Block empty file
    r_empty = await client.post(
        "/api/v1/feed/media/upload",
        data={"scope": "POST", "media_kind": "ATTACHMENT"},
        files={"file": ("empty.txt", b"", "text/plain")},
    )
    assert r_empty.status_code == 400

    # 6. Cross-scope reuse blocked: DIRECT_MESSAGE upload cannot be attached to POST
    r_dm_stage = await client.post(
        "/api/v1/feed/media/upload",
        data={"scope": "DIRECT_MESSAGE", "media_kind": "ATTACHMENT"},
        files={"file": ("chat_only.txt", b"hello chat", "text/plain")},
    )
    assert r_dm_stage.status_code == 201
    dm_stage_id = r_dm_stage.json()["data"]["id"]

    r_cross_scope = await client.post(
        "/api/v1/feed/posts",
        json={"content": "Trying cross scope", "audience_type": "ALL", "media_ids": [dm_stage_id]},
    )
    assert r_cross_scope.status_code == 422

    # 7. Cross-user hijacking blocked: Eng cannot attach Manager's staged DM upload
    r_conv = await client.post("/api/v1/feed/conversations", json={"recipient_id": str(u_eng.id)})
    conv_id = r_conv.json()["data"]["id"]

    set_actor("eng")
    r_hijack = await client.post(
        f"/api/v1/feed/conversations/{conv_id}/messages",
        json={"content": "Stealing file", "media_ids": [dm_stage_id]},
    )
    assert r_hijack.status_code == 403

    # Non-owner cannot delete staged upload
    assert (await client.delete(f"/api/v1/feed/media/{dm_stage_id}")).status_code == 403

    # Owner CAN delete staged upload (and removes physical file)
    set_actor("manager")
    assert (await client.delete(f"/api/v1/feed/media/{dm_stage_id}")).status_code == 200
    assert (await client.get(f"/api/v1/feed/media/{dm_stage_id}")).status_code == 404


@pytest.mark.asyncio
async def test_voice_container_validation_identity_streaming_and_long_filenames(feed_media_env):
    """
    Regression tests for confirmed Phase 1 root causes:
    1. Corrupted/truncated/plain-text voice uploads disguised under audio extensions are rejected (400).
    2. Valid WebM/WAV/M4A/MP3 audio containers pass validation and store canonical MIME types.
    3. GET /api/v1/feed/media/{id} bypasses GZipMiddleware (`Content-Encoding: identity`) so
       `Content-Length` matches exact raw byte size even when client sends `Accept-Encoding: gzip`,
       and out-of-bounds `Range` returns `416 Range Not Satisfiable`.
    4. Long filenames (>100 chars) do not trigger `stored_name` truncation 404 on download.
    """
    client: AsyncClient = feed_media_env["client"]
    set_actor = feed_media_env["set_actor"]
    set_actor("manager")

    # 1. Corrupted / non-audio bytes under .webm, .wav, .m4a, .mp3 rejected with 400
    for fname, bad_bytes, mime in [
        ("corrupt.webm", b"plain-text-not-a-valid-webm-container", "audio/webm"),
        ("corrupt.wav", b"NOT_RIFF_HEADER_AT_ALL_123456", "audio/wav"),
        ("corrupt.m4a", b"0000XXXXnot_an_mp4_ftyp_atom", "audio/mp4"),
        ("tiny.webm", b"\x1a\x45\xdf\xa3short", "audio/webm"),
    ]:
        r_bad = await client.post(
            "/api/v1/feed/media/upload",
            data={"scope": "POST", "media_kind": "VOICE_NOTE"},
            files={"file": (fname, bad_bytes, mime)},
        )
        assert r_bad.status_code == 400, f"Expected 400 for {fname}, got {r_bad.status_code}"

    # 2. Valid WAV, M4A, MP3, and >2KB WebM with >100-char filename all succeed and stream raw bytes
    long_webm_name = ("long_voice_recording_name_" * 5) + ".webm"
    assert len(long_webm_name) > 120
    large_webm = b"\x1a\x45\xdf\xa3" + (b"\x01\x02\x03\x04" * 700)  # 2804 bytes (> GZip 1000B threshold)

    r_webm = await client.post(
        "/api/v1/feed/media/upload",
        data={"scope": "POST", "media_kind": "VOICE_NOTE", "duration_seconds": "5"},
        files={"file": (long_webm_name, large_webm, "audio/webm;codecs=opus")},
    )
    assert r_webm.status_code == 201, r_webm.text
    webm_data = r_webm.json()["data"]
    assert webm_data["file_type"] == "audio/webm"

    # Request with Accept-Encoding: gzip -> must still return uncompressed identity bytes & exact Content-Length
    r_dl = await client.get(
        webm_data["download_url"],
        headers={"Accept-Encoding": "gzip, deflate"},
    )
    assert r_dl.status_code == 200
    assert r_dl.content == large_webm
    assert r_dl.headers.get("content-encoding") == "identity"
    assert r_dl.headers.get("content-length") == str(len(large_webm))
    assert r_dl.headers.get("accept-ranges") == "bytes"

    # 206 Partial Content >1000B chunk must also remain uncompressed with exact Content-Length
    r_206 = await client.get(
        webm_data["download_url"],
        headers={"Range": "bytes=0-1500", "Accept-Encoding": "gzip"},
    )
    assert r_206.status_code == 206
    assert len(r_206.content) == 1501
    assert r_206.headers.get("content-encoding") == "identity"
    assert r_206.headers.get("content-length") == "1501"
    assert r_206.headers.get("content-range") == f"bytes 0-1500/{len(large_webm)}"

    # Out-of-bounds Range returns 416 Range Not Satisfiable
    r_416 = await client.get(
        webm_data["download_url"],
        headers={"Range": "bytes=999999-1000000"},
    )
    assert r_416.status_code == 416
    assert r_416.headers.get("content-range") == f"bytes */{len(large_webm)}"

    # Valid WAV, M4A, MP3 containers accepted with canonical MIME types
    for fname, payload, decl_mime, expected_mime in [
        ("note.wav", b"RIFF\x24\x00\x00\x00WAVEfmt " + b"\x00" * 32, "audio/wav", "audio/wav"),
        ("note.m4a", b"\x00\x00\x00\x18ftypM4A " + b"\x00" * 32, "audio/mp4", "audio/mp4"),
        ("note.mp3", b"ID3\x03\x00\x00\x00\x00\x00\x00" + b"\x00" * 32, "audio/mpeg", "audio/mpeg"),
    ]:
        r_ok = await client.post(
            "/api/v1/feed/media/upload",
            data={"scope": "POST", "media_kind": "VOICE_NOTE"},
            files={"file": (fname, payload, decl_mime)},
        )
        assert r_ok.status_code == 201, f"Expected 201 for {fname}: {r_ok.text}"
        assert r_ok.json()["data"]["file_type"] == expected_mime


@pytest.mark.asyncio
async def test_voice_binary_integrity_sha256_corruption_and_db_failure_cleanup(feed_media_env, monkeypatch):
    """
    Deep integrity & failure-mode regression tests:
    1. Exact SHA-256 and byte-length preservation from upload -> private disk -> 200 & 206 downloads.
    2. Valid binary MP4/WebM payload containing coincidental ASCII bytes (e.g. `<svg`) is not
       false-positived, while spoofed HTML/SVG without audio magic bytes is still blocked (400).
    3. Missing or truncated/corrupted storage files on disk return 404 instead of streaming corrupt bytes.
    4. If database persistence fails after writing to private storage, the orphaned file is cleaned up.
    """
    import hashlib
    from sqlalchemy.ext.asyncio import AsyncSession

    client: AsyncClient = feed_media_env["client"]
    set_actor = feed_media_env["set_actor"]
    tmp_path: Path = feed_media_env["tmp_path"]
    set_actor("manager")

    # 1. Valid MP4/AAC binary (including coincidental `<svg` bytes inside mdat payload)
    mp4_bytes = (
        b"\x00\x00\x00\x18ftypisom\x00\x00\x02\x00isommp41"
        b"\x00\x00\x00\x10moov\x00\x00\x00\x08mvhd"
        b"\x00\x00\x04\x00mdat" + b"<svg_coincidental_aac_bits>" + bytes(range(256)) * 16
    )
    orig_sha = hashlib.sha256(mp4_bytes).hexdigest()

    r_up = await client.post(
        "/api/v1/feed/media/upload",
        data={"scope": "POST", "media_kind": "VOICE_NOTE", "duration_seconds": "15"},
        files={"file": ("voice_note_15s.m4a", mp4_bytes, "audio/mp4;codecs=mp4a.40.2")},
    )
    assert r_up.status_code == 201, r_up.text
    meta = r_up.json()["data"]
    assert meta["file_type"] == "audio/mp4"
    assert meta["file_size"] == len(mp4_bytes)
    assert meta["duration_seconds"] == 15

    # Verify stored disk binary SHA-256 matches original upload byte-for-byte
    feed_dir = tmp_path / "uploads" / "private" / "feed"
    stored_files = [f for f in feed_dir.iterdir() if f.name.endswith("voice_note_15s.m4a")]
    assert len(stored_files) == 1
    disk_bytes = stored_files[0].read_bytes()
    assert len(disk_bytes) == len(mp4_bytes)
    assert hashlib.sha256(disk_bytes).hexdigest() == orig_sha

    # Verify full 200 download SHA-256 matches original upload byte-for-byte
    r_full = await client.get(meta["download_url"], headers={"Accept-Encoding": "gzip"})
    assert r_full.status_code == 200
    assert r_full.headers["content-type"].startswith("audio/mp4")
    assert r_full.headers["content-encoding"] == "identity"
    assert int(r_full.headers["content-length"]) == len(mp4_bytes)
    assert hashlib.sha256(r_full.content).hexdigest() == orig_sha

    # Verify 206 ranged reassembly matches SHA-256 byte-for-byte
    mid = len(mp4_bytes) // 2
    r_part1 = await client.get(meta["download_url"], headers={"Range": f"bytes=0-{mid - 1}"})
    r_part2 = await client.get(meta["download_url"], headers={"Range": f"bytes={mid}-"})
    assert r_part1.status_code == 206 and r_part2.status_code == 206
    assert hashlib.sha256(r_part1.content + r_part2.content).hexdigest() == orig_sha

    # 2. Spoofed HTML/SVG under .m4a without valid ftyp magic is still strictly rejected (400)
    r_spoof = await client.post(
        "/api/v1/feed/media/upload",
        data={"scope": "POST", "media_kind": "VOICE_NOTE"},
        files={"file": ("spoof.m4a", b"<svg onload=alert(1)>not audio data</svg>", "audio/mp4")},
    )
    assert r_spoof.status_code == 400

    # 3. Truncated / corrupted storage file returns 404 instead of streaming corrupted bytes
    stored_files[0].write_bytes(mp4_bytes[:64])
    r_trunc = await client.get(meta["download_url"])
    assert r_trunc.status_code == 404

    # Missing storage file also returns 404 cleanly
    stored_files[0].unlink()
    r_missing = await client.get(meta["download_url"])
    assert r_missing.status_code == 404

    # 4. DB failure after storage write must clean up orphaned binary on disk
    before_files = set(p.name for p in feed_dir.iterdir())
    orig_commit = AsyncSession.commit

    async def _boom_commit(self):
        raise RuntimeError("Simulated DB commit failure")

    monkeypatch.setattr(AsyncSession, "commit", _boom_commit)
    with pytest.raises(RuntimeError, match="Simulated DB commit failure"):
        await client.post(
            "/api/v1/feed/media/upload",
            data={"scope": "POST", "media_kind": "VOICE_NOTE", "duration_seconds": "5"},
            files={"file": ("orphan_check.m4a", mp4_bytes, "audio/mp4")},
        )
    monkeypatch.setattr(AsyncSession, "commit", orig_commit)
    after_files = set(p.name for p in feed_dir.iterdir())
    assert after_files == before_files


