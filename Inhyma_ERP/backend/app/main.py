"""
Application Entry Point.

Defines :func:`create_application`, the single FastAPI app factory used by
both the ASGI server (``uvicorn app.main:app``) and the test suite (which
can call ``create_application()`` directly to get a fresh app instance with
overridden settings/dependencies).

Startup/shutdown behavior, middleware order, CORS, exception handlers, and
router mounting are all wired together here and ONLY here, so the
composition root of the application is easy to find and reason about.
"""

from __future__ import annotations

import asyncio
import os
from collections.abc import AsyncGenerator
from contextlib import asynccontextmanager
from pathlib import Path

os.environ.setdefault("WEBSOCKETS_MAX_LINE_LENGTH", "65536")

from fastapi import Depends, FastAPI, HTTPException, Query, Request
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import FileResponse
from fastapi.staticfiles import StaticFiles

from app.api.v1.router import api_router
from app.auth.dependencies import get_auth_service, get_current_user
from app.auth.service import AuthService, CurrentUser
from app.cache.dependency import get_cleanup_worker
from app.common.storage import guess_content_type, sanitize_filename
from app.core.config import settings
from app.core.dns_resilience import install_dns_resilience
from app.core.exception_handlers import register_exception_handlers
from app.core.logging import configure_logging, get_logger
from app.database.engine import dispose_engine, get_engine


def _disable_windows_console_quick_edit() -> None:
    """Prevent accidental clicks inside a Windows terminal from freezing stdout and hanging Uvicorn."""
    import sys

    if sys.platform != "win32":
        return
    try:
        import ctypes

        kernel32 = ctypes.windll.kernel32
        stdin_handle = kernel32.GetStdHandle(-10)  # STD_INPUT_HANDLE
        if stdin_handle in (0, -1):
            return
        mode = ctypes.c_uint32()
        if not kernel32.GetConsoleMode(stdin_handle, ctypes.byref(mode)):
            return
        enable_quick_edit = 0x0040
        enable_extended_flags = 0x0080
        new_mode = (mode.value & ~enable_quick_edit) | enable_extended_flags
        kernel32.SetConsoleMode(stdin_handle, new_mode)
    except Exception:
        pass


_disable_windows_console_quick_edit()
install_dns_resilience()
from app.integration import jobs as _integration_jobs  # noqa: F401 - import registers the dispatch_integration_event handler
from app.integration import handlers as _integration_handlers  # noqa: F401 - import registers consumer handlers
from app.middleware.audit_middleware import AuditMiddleware
from app.middleware.logging_middleware import AccessLogMiddleware
from app.middleware.request_id import RequestIdMiddleware
from app.middleware.security_headers import SecurityHeadersMiddleware
from app.queue.worker import get_worker
from app.mobile.push import register_push_hooks

register_push_hooks()  # mobile push after notification commits; inert unless MOBILE_PUSH_ENABLED
from app.trash.purge_worker import TrashPurgeWorker

logger = get_logger(__name__)


@asynccontextmanager
async def lifespan(app: FastAPI) -> AsyncGenerator[None, None]:
    """
    Manage application startup and shutdown.

    Startup:
        - Configure structured logging before anything else logs.
        - Refuse to boot in production with a placeholder JWT secret.
        - Eagerly create the database engine (rather than lazily on first
          request) so connectivity problems surface immediately at boot,
          not on a random user's first request.
        - Start the background queue worker so jobs are processed immediately.
        - Start the background cache cleanup worker so expired cache
          entries are reclaimed even if nothing ever reads them again.
        - Start the background trash auto-purge worker so soft-deleted
          records past the 4-year retention window are permanently
          removed automatically, without anyone needing to trigger it.

    Shutdown:
        - Gracefully stop the background queue worker (waits for the
          currently-executing job to finish before stopping).
        - Stop the background cache cleanup worker.
        - Stop the background trash auto-purge worker.
        - Dispose of the database engine's connection pool cleanly.

    This is the correct, modern replacement for FastAPI's deprecated
    ``@app.on_event("startup")`` / ``@app.on_event("shutdown")`` decorators.
    """
    configure_logging()
    logger.info(
        "Application starting up.",
        extra={"environment": settings.ENVIRONMENT.value, "version": settings.APP_VERSION},
    )

    # Refuse to boot in production with a placeholder JWT secret. This was
    # previously defined but never invoked anywhere -- a real security gap,
    # since it meant a production deployment could silently run with the
    # well-known default signing key.
    settings.validate_production_secrets()

    if settings.ENVIRONMENT.value in {"local", "development", "test"}:
        from app.core.legacy_qa_guard import purge_retired_qa_files

        removed_qa_files = purge_retired_qa_files()
        if removed_qa_files:
            logger.info("Purged retired synthetic QA files.", extra={"count": len(removed_qa_files)})

    # Eagerly initialize the engine to fail fast on misconfiguration.
    engine = get_engine()
    async def _run_startup_schema() -> None:
        from sqlalchemy import text
        from app.database.base import Base
        from app.leads.models import Lead
        from app.follow_ups.models import FollowUp
        from app.hrms.models import (
            HrmsLeavePlan,
            HrmsLeavePlanType,
            HrmsHoliday,
            HrmsEmployeeLeaveBalance,
            HrmsLeaveAdjustment,
            HrmsLeaveRequest,
            HrmsAsset,
            HrmsAssetHistory,
            HrmsAssetAssignment,
            HrmsAssetMaintenance,
            HrmsExpense,
            HrmsSiteVisit,
            HrmsLiveTrackingSession,
            HrmsTrackingPoint,
            HrmsBiometricDevice,
            HrmsEmployeeBiometricEnrollment,
            HrmsAttendancePunchLog,
            HrmsAttendanceExemption,
        )
        from app.users.models import User
        from app.sales.models import DiscountPayment
        from app.suppliers.models import Supplier, SupplierContact
        from app.purchase.models import LocalPurchase, LocalPurchaseItem, ImportPurchase, ImportPurchaseItem
        from app.feed.models import FeedConversation, FeedConversationParticipant, FeedDirectMessage, FeedMedia
        from app.masters.products.models import ProductSpecificationDocument
        from app.technical_tasks.models import TechnicalTaskLog
        from app.financial_planning.models import FinancialPlanningEntry

        required_column_ddls = [
            ("organizations", "logo_data", "ALTER TABLE organizations ADD COLUMN IF NOT EXISTS logo_data TEXT;"),
            ("products", "organization_ids", "ALTER TABLE products ADD COLUMN IF NOT EXISTS organization_ids JSON;"),
            ("products", "specification_doc_id", "ALTER TABLE products ADD COLUMN IF NOT EXISTS specification_doc_id UUID;"),
            ("products", "specification_doc_name", "ALTER TABLE products ADD COLUMN IF NOT EXISTS specification_doc_name VARCHAR(255);"),
            ("products", "specification_doc_mime", "ALTER TABLE products ADD COLUMN IF NOT EXISTS specification_doc_mime VARCHAR(120);"),
            ("products", "specification_doc_url", "ALTER TABLE products ADD COLUMN IF NOT EXISTS specification_doc_url VARCHAR(1000);"),
            ("hrms_leave_types", "carry_forward_allowed", "ALTER TABLE hrms_leave_types ADD COLUMN IF NOT EXISTS carry_forward_allowed BOOLEAN DEFAULT false;"),
            ("hrms_leave_types", "description", "ALTER TABLE hrms_leave_types ADD COLUMN IF NOT EXISTS description TEXT;"),
            ("hrms_leave_types", "accrual_amount", "ALTER TABLE hrms_leave_types ADD COLUMN IF NOT EXISTS accrual_amount FLOAT DEFAULT 1.0;"),
            ("hrms_leave_types", "min_notice_days", "ALTER TABLE hrms_leave_types ADD COLUMN IF NOT EXISTS min_notice_days INTEGER DEFAULT 0;"),
            ("hrms_leave_types", "allow_half_day", "ALTER TABLE hrms_leave_types ADD COLUMN IF NOT EXISTS allow_half_day BOOLEAN DEFAULT true;"),
            ("hrms_leave_types", "allow_backdated", "ALTER TABLE hrms_leave_types ADD COLUMN IF NOT EXISTS allow_backdated BOOLEAN DEFAULT false;"),
            ("hrms_leave_types", "require_attachment", "ALTER TABLE hrms_leave_types ADD COLUMN IF NOT EXISTS require_attachment BOOLEAN DEFAULT false;"),
            ("hrms_leave_types", "attendance_based_accrual", "ALTER TABLE hrms_leave_types ADD COLUMN IF NOT EXISTS attendance_based_accrual BOOLEAN DEFAULT false;"),
            ("hrms_leave_types", "attendance_based_condition", "ALTER TABLE hrms_leave_types ADD COLUMN IF NOT EXISTS attendance_based_condition VARCHAR(100) DEFAULT 'FULL_MONTH_PRESENT';"),
            ("hrms_leave_types", "attendance_based_reward", "ALTER TABLE hrms_leave_types ADD COLUMN IF NOT EXISTS attendance_based_reward FLOAT DEFAULT 1.0;"),
            ("hrms_leave_types", "attendance_based_departments", "ALTER TABLE hrms_leave_types ADD COLUMN IF NOT EXISTS attendance_based_departments VARCHAR(500) DEFAULT 'ALL';"),
            ("hrms_leave_types", "min_attendance_percentage", "ALTER TABLE hrms_leave_types ADD COLUMN IF NOT EXISTS min_attendance_percentage FLOAT;"),
            ("hrms_leave_types", "min_working_days", "ALTER TABLE hrms_leave_types ADD COLUMN IF NOT EXISTS min_working_days INTEGER;"),
            ("hrms_holidays", "department_scope", "ALTER TABLE hrms_holidays ADD COLUMN IF NOT EXISTS department_scope VARCHAR(255) DEFAULT 'ALL';"),
            ("hrms_expenses", "currency", "ALTER TABLE hrms_expenses ADD COLUMN IF NOT EXISTS currency VARCHAR(10) DEFAULT 'INR';"),
            ("hrms_expenses", "reimbursed_at", "ALTER TABLE hrms_expenses ADD COLUMN IF NOT EXISTS reimbursed_at TIMESTAMP WITH TIME ZONE;"),
            ("hrms_expenses", "reimbursed_by", "ALTER TABLE hrms_expenses ADD COLUMN IF NOT EXISTS reimbursed_by UUID REFERENCES users(id) ON DELETE SET NULL;"),
            ("hrms_expenses", "reimbursement_notes", "ALTER TABLE hrms_expenses ADD COLUMN IF NOT EXISTS reimbursement_notes TEXT;"),
            ("hrms_expenses", "receipt_filename", "ALTER TABLE hrms_expenses ADD COLUMN IF NOT EXISTS receipt_filename VARCHAR(255);"),
            ("hrms_attendance_policies", "attendance_mode", "ALTER TABLE hrms_attendance_policies ADD COLUMN IF NOT EXISTS attendance_mode VARCHAR(50) DEFAULT 'BIOMETRIC_OR_GEOFENCE';"),
            ("hrms_attendance_policies", "allow_mobile_biometric_punch", "ALTER TABLE hrms_attendance_policies ADD COLUMN IF NOT EXISTS allow_mobile_biometric_punch BOOLEAN DEFAULT false;"),
            ("hrms_attendance_policies", "door_debounce_seconds", "ALTER TABLE hrms_attendance_policies ADD COLUMN IF NOT EXISTS door_debounce_seconds INTEGER DEFAULT 60;"),
            ("hrms_attendance_policies", "pairing_rule", "ALTER TABLE hrms_attendance_policies ADD COLUMN IF NOT EXISTS pairing_rule VARCHAR(50) DEFAULT 'FIRST_IN_LAST_OUT';"),
            ("hrms_attendance_policies", "enable_overtime", "ALTER TABLE hrms_attendance_policies ADD COLUMN IF NOT EXISTS enable_overtime BOOLEAN DEFAULT false;"),
            ("hrms_attendance_policies", "overtime_after_minutes", "ALTER TABLE hrms_attendance_policies ADD COLUMN IF NOT EXISTS overtime_after_minutes INTEGER DEFAULT 30;"),
            ("hrms_attendance_policies", "overtime_multiplier", "ALTER TABLE hrms_attendance_policies ADD COLUMN IF NOT EXISTS overtime_multiplier FLOAT DEFAULT 1.5;"),
            ("hrms_attendance", "overtime_minutes", "ALTER TABLE hrms_attendance ADD COLUMN IF NOT EXISTS overtime_minutes INTEGER DEFAULT 0;"),
            ("hrms_attendance", "punch_in_source", "ALTER TABLE hrms_attendance ADD COLUMN IF NOT EXISTS punch_in_source VARCHAR(50);"),
            ("hrms_attendance", "punch_out_source", "ALTER TABLE hrms_attendance ADD COLUMN IF NOT EXISTS punch_out_source VARCHAR(50);"),
            ("hrms_attendance", "punch_in_device_id", "ALTER TABLE hrms_attendance ADD COLUMN IF NOT EXISTS punch_in_device_id UUID REFERENCES hrms_biometric_devices(id) ON DELETE SET NULL;"),
            ("hrms_attendance", "punch_out_device_id", "ALTER TABLE hrms_attendance ADD COLUMN IF NOT EXISTS punch_out_device_id UUID REFERENCES hrms_biometric_devices(id) ON DELETE SET NULL;"),
            ("hrms_attendance", "total_inside_minutes", "ALTER TABLE hrms_attendance ADD COLUMN IF NOT EXISTS total_inside_minutes INTEGER DEFAULT 0;"),
            ("hrms_attendance", "total_outside_minutes", "ALTER TABLE hrms_attendance ADD COLUMN IF NOT EXISTS total_outside_minutes INTEGER DEFAULT 0;"),
            ("hrms_attendance", "punch_count", "ALTER TABLE hrms_attendance ADD COLUMN IF NOT EXISTS punch_count INTEGER DEFAULT 0;"),
            ("hrms_attendance", "has_unpaired_punch", "ALTER TABLE hrms_attendance ADD COLUMN IF NOT EXISTS has_unpaired_punch BOOLEAN DEFAULT false;"),
            ("users", "has_login", "ALTER TABLE users ADD COLUMN IF NOT EXISTS has_login BOOLEAN DEFAULT false;"),
            ("technical_tasks", "task_number", "ALTER TABLE technical_tasks ADD COLUMN IF NOT EXISTS task_number INTEGER;"),
        ]
        startup_tables = [
            User.__table__,
            Lead.__table__,
            FollowUp.__table__,
            HrmsLeavePlan.__table__,
            HrmsLeavePlanType.__table__,
            HrmsHoliday.__table__,
            HrmsEmployeeLeaveBalance.__table__,
            HrmsLeaveAdjustment.__table__,
            HrmsLeaveRequest.__table__,
            HrmsAsset.__table__,
            HrmsAssetHistory.__table__,
            HrmsAssetAssignment.__table__,
            HrmsAssetMaintenance.__table__,
            HrmsExpense.__table__,
            HrmsSiteVisit.__table__,
            HrmsLiveTrackingSession.__table__,
            HrmsTrackingPoint.__table__,
            HrmsBiometricDevice.__table__,
            HrmsEmployeeBiometricEnrollment.__table__,
            HrmsAttendancePunchLog.__table__,
            HrmsAttendanceExemption.__table__,
            DiscountPayment.__table__,
            Supplier.__table__,
            SupplierContact.__table__,
            LocalPurchase.__table__,
            LocalPurchaseItem.__table__,
            ImportPurchase.__table__,
            ImportPurchaseItem.__table__,
            FeedConversation.__table__,
            FeedConversationParticipant.__table__,
            FeedDirectMessage.__table__,
            FeedMedia.__table__,
            ProductSpecificationDocument.__table__,
            TechnicalTaskLog.__table__,
            FinancialPlanningEntry.__table__,
        ]

        # Read-only metadata check first so we NEVER acquire ACCESS EXCLUSIVE locks on `users` / `organizations`
        # during normal boots or --reload restarts when columns and tables already exist.
        if engine.dialect.name == "sqlite":
            async with engine.begin() as conn:
                await conn.run_sync(Base.metadata.create_all)
            return
        async with engine.connect() as conn:
            col_rows = (
                await conn.execute(
                    text(
                        "SELECT table_name, column_name, data_type "
                        "FROM information_schema.columns WHERE table_schema = 'public'"
                    )
                )
            ).fetchall()
            existing_cols = {(r[0], r[1]): (r[2] or "").lower() for r in col_rows}
            existing_tables = {r[0] for r in col_rows}

        pending_ddls = [
            ddl
            for tbl, col, ddl in required_column_ddls
            if tbl in existing_tables and (tbl, col) not in existing_cols
        ]
        if ("organizations", "logo_url") in existing_cols and existing_cols[("organizations", "logo_url")] != "text":
            pending_ddls.append("ALTER TABLE organizations ALTER COLUMN logo_url TYPE TEXT;")
        missing_tables = [t for t in startup_tables if t.name not in existing_tables]

        if pending_ddls or missing_tables:
            async with engine.begin() as conn:
                await conn.execute(text("SET LOCAL lock_timeout = '5s';"))
                if missing_tables:
                    await conn.run_sync(Base.metadata.create_all, tables=missing_tables)
                for ddl in pending_ddls:
                    await conn.execute(text(ddl))

    try:
        await asyncio.wait_for(_run_startup_schema(), timeout=8.0)
    except Exception as e:
        logger.warning(f"Startup schema initialization notice: {e}")

    # Start the background queue worker (Phase 4).
    worker = get_worker()
    await worker.start()

    # Phase 3: bootstrap the built-in durable-events consumer registry
    # and start the durable events worker (claim/dispatch/retry +
    # NOTIFY-driven wake-up). Runs alongside, not instead of, the
    # existing in-memory app.events WebSocket dispatch -- see
    # app/durable_events/worker.py's own module docstring for exactly
    # how the two connect.
    from app.database.engine import get_sessionmaker as _get_sessionmaker_p3
    from app.durable_events.service import bootstrap_default_consumers
    from app.durable_events.worker import get_durable_event_worker

    async def _bootstrap_consumers() -> None:
        async with _get_sessionmaker_p3()() as _p3_session:
            await bootstrap_default_consumers(_p3_session)

    try:
        await asyncio.wait_for(_bootstrap_consumers(), timeout=5.0)
    except Exception as e:
        logger.warning(f"Startup durable-events consumer bootstrap notice: {e}")

    durable_events_worker = get_durable_event_worker()
    await durable_events_worker.start()

    # Kick off the Phase 6 integration inbox polling loop. The job
    # re-enqueues itself on every run (see
    # app.integration.jobs.poll_integration_inbox), so this is a
    # one-time seed at startup, not a recurring scheduler call.
    from app.database.engine import get_sessionmaker as _get_sessionmaker
    from app.integration.jobs import enqueue_poll
    from app.queue.service import QueueService

    async def _seed_integration_poll() -> None:
        async with _get_sessionmaker()() as _startup_session:
            await enqueue_poll(QueueService(_startup_session))
            await _startup_session.commit()

    try:
        await asyncio.wait_for(_seed_integration_poll(), timeout=5.0)
    except Exception as e:
        logger.warning(f"Startup integration inbox poll seed notice: {e}")

    # Start the background cache cleanup worker (Phase 5).
    cleanup_worker = get_cleanup_worker()
    await cleanup_worker.start()

    # Start the background trash auto-purge worker: permanently deletes
    # soft-deleted records once they're older than
    # settings.TRASH_RETENTION_DAYS (4 years) and still sitting
    # un-restored in Trash. See app.trash.purge_worker for the full
    # policy this enforces.
    trash_purge_worker = TrashPurgeWorker()
    await trash_purge_worker.start()

    # Start the automated inbound email quotation worker: polls the
    # procurement inbox (SMTP_USER/SMTP_PASSWORD env vars) for supplier
    # reply emails, extracts pricing via AI, and auto-creates Quotation
    # records with zero manual clicks. No-ops silently if those env vars
    # aren't set (see EmailInboundWorker._check_inbox_and_process), so
    # this is safe to always start even on a backend instance that
    # hasn't configured a mailbox.
    from app.inquiries.email_inbound_worker import email_inbound_worker
    await email_inbound_worker.start()

    # Start the automated 8:00 PM daily database backup service (General New points inhyma.docx)
    from app.core.backup_service import backup_service
    await backup_service.start()

    # Start the automated periodic recurring task background worker (generation, reminders, escalations)
    from app.tasks.recurring_worker import recurring_task_worker
    await recurring_task_worker.start()

    logger.info("Application startup complete; ready to accept traffic.")
    yield

    logger.info("Application shutting down.")

    # Stop the recurring task background worker
    await recurring_task_worker.stop()

    # Stop the daily backup worker
    await backup_service.stop()

    # Gracefully drain the queue worker before closing the DB pool.
    await worker.stop()

    # Stop the durable events worker (Phase 3).
    await durable_events_worker.stop()

    # Stop the cache cleanup worker.
    await cleanup_worker.stop()

    # Stop the trash auto-purge worker.
    await trash_purge_worker.stop()

    # Stop the email inbound worker.
    await email_inbound_worker.stop()

    await dispose_engine()


def create_application() -> FastAPI:
    """
    Build and configure the FastAPI application instance.

    Kept as a factory function (rather than a bare module-level ``app =
    FastAPI()``) so tests and future entry points (e.g. a management CLI)
    can construct isolated app instances on demand.
    """
    app = FastAPI(
        title=settings.APP_NAME,
        version=settings.APP_VERSION,
        docs_url=settings.DOCS_URL,
        redoc_url=settings.REDOC_URL,
        openapi_url=settings.OPENAPI_URL,
        lifespan=lifespan,
    )

    # ---------------------------------------------------------------
    # Middleware registration.
    #
    # Starlette wraps middleware in the order added, so the LAST one
    # added runs FIRST on the way in (and last on the way out). We add
    # CORS last so it is the outermost layer, correctly handling
    # preflight requests before anything else executes. AuditMiddleware
    # is added before RequestIdMiddleware so the request ID is already
    # set on request.state by the time the audit entry is written.
    # ---------------------------------------------------------------
    from fastapi.middleware.gzip import GZipMiddleware
    app.add_middleware(GZipMiddleware, minimum_size=1000)
    app.add_middleware(AccessLogMiddleware)
    app.add_middleware(AuditMiddleware)
    app.add_middleware(RequestIdMiddleware)
    app.add_middleware(SecurityHeadersMiddleware)
    cors_origins = settings.cors_allowed_origins_list
    cors_allow_credentials = settings.CORS_ALLOW_CREDENTIALS and "*" not in cors_origins
    app.add_middleware(
        CORSMiddleware,
        allow_origins=cors_origins,
        allow_credentials=cors_allow_credentials,
        allow_methods=settings.cors_allowed_methods_list,
        allow_headers=settings.cors_allowed_headers_list,
    )

    register_exception_handlers(app)

    @app.api_route("/health", methods=["GET", "HEAD"], include_in_schema=False)
    async def root_health_probe() -> dict:
        return {"status": "ok", "service": settings.ERP_KEY}

    app.include_router(api_router, prefix=settings.API_V1_PREFIX)

    uploads_dir = Path("uploads")
    uploads_dir.mkdir(exist_ok=True)
    (uploads_dir / "products").mkdir(exist_ok=True)
    (uploads_dir / "suppliers").mkdir(exist_ok=True)
    (uploads_dir / "private").mkdir(exist_ok=True)
    (uploads_dir / "private" / "quotations").mkdir(parents=True, exist_ok=True)
    (uploads_dir / "private" / "sales_po").mkdir(parents=True, exist_ok=True)
    (uploads_dir / "private" / "sales_tally_bills").mkdir(parents=True, exist_ok=True)
    (uploads_dir / "private" / "financial_planning").mkdir(parents=True, exist_ok=True)
    (uploads_dir / "private" / "cargo_overview").mkdir(parents=True, exist_ok=True)

    _PRIVATE_SUBFOLDER_PERMS: dict[str, set[str]] = {
        "quotations": {
            "crm.view", "crm.leads.view", "crm.quotations.view",
            "saleorder.view", "proforma.view", "inquiry.view",
        },
        "sales_po": {
            "saleorder.view", "saleorder.accounts", "saleorder.approve",
            "saleorder.update", "proforma.view",
        },
        "sales_tally_bills": {
            "saleorder.view", "saleorder.accounts", "saleorder.approve",
            "saleorder.update", "proforma.view",
        },
        "financial_planning": {
            "financial_planning.view", "financial_planning.cleared.view", "financial_planning.manage",
            "purchase.view", "saleorder.view",
            "saleorder.accounts", "saleorder.approve",
        },
        "cargo_overview": {
            "cargo_overview.view", "cargo_overview.gallery.view",
            "cargo_overview.finance.view", "cargo_overview.manage",
        },
        "purchases": {
            "purchase.view", "importpurchase.view", "importpurchase.manage",
            "localpurchase.view", "localpurchase.download", "localpurchase.manage",
        },
    }

    @app.get("/uploads/quotations/{filename}", summary="Download quotation attachment (authenticated)")
    async def download_quotation_attachment(
        filename: str,
        current_user: CurrentUser = Depends(get_current_user),
    ):
        perms = set(current_user.permissions or ())
        if not (current_user.is_admin or "*" in perms or (perms & _PRIVATE_SUBFOLDER_PERMS["quotations"])):
            raise HTTPException(status_code=403, detail="Insufficient permissions to access quotation attachments.")
        clean = sanitize_filename(filename)
        target = uploads_dir / "private" / "quotations" / clean
        if not target.is_file():
            target = uploads_dir / "quotations" / clean
        if not target.is_file():
            raise HTTPException(status_code=404, detail="Quotation attachment not found.")
        base_path = uploads_dir.resolve()
        if not target.resolve().is_relative_to(base_path):
            raise HTTPException(status_code=400, detail="Invalid path traversal.")
        return FileResponse(
            target,
            headers={
                "Cache-Control": "private, no-store",
                "Referrer-Policy": "no-referrer",
                "X-Content-Type-Options": "nosniff",
            },
        )

    @app.get("/uploads/private/{subfolder}/{filename}", summary="Download private file (authenticated)")
    async def download_private_file(
        subfolder: str,
        filename: str,
        request: Request,
        token: str | None = Query(None),
        auth_service: AuthService = Depends(get_auth_service),
    ):
        raw_token = token
        auth_header = request.headers.get("Authorization")
        if auth_header and auth_header.startswith("Bearer "):
            raw_token = auth_header[7:].strip()
        if not raw_token:
            raise HTTPException(status_code=401, detail="Authentication credentials were not provided.")
        try:
            current_user = await auth_service.verify_access_token(raw_token)
        except Exception as exc:
            raise HTTPException(status_code=401, detail="Invalid or expired access token.") from exc

        clean_sub = sanitize_filename(subfolder)
        clean_file = sanitize_filename(filename)

        # Confidential HRMS expense receipts, leave attachments, and Feed attachments/voice notes
        # require entity-level authorization (announcement audience or DM participant isolation)
        # and must never be exposed via a generic subfolder-level download route.
        if clean_sub in ("expenses", "leave"):
            raise HTTPException(
                status_code=403,
                detail="Confidential HRMS attachments must be accessed via the authorized HRMS endpoint.",
            )
        if clean_sub == "feed":
            raise HTTPException(
                status_code=403,
                detail="Feed attachments and voice notes must be accessed via the authorized Feed media endpoint.",
            )

        required_perms = _PRIVATE_SUBFOLDER_PERMS.get(clean_sub)
        if required_perms is None:
            raise HTTPException(status_code=403, detail="Access to this private attachment folder is not permitted.")
        user_perms = set(getattr(current_user, "permissions", None) or ())
        is_admin = bool(getattr(current_user, "is_admin", False) or getattr(current_user, "is_super_admin", False))
        if not (is_admin or "*" in user_perms or (user_perms & required_perms)):
            raise HTTPException(status_code=403, detail="Insufficient permissions to access this private file.")

        target = (uploads_dir / "private" / clean_sub / clean_file).resolve()
        base_path = (uploads_dir / "private").resolve()
        if not target.is_relative_to(base_path):
            raise HTTPException(status_code=400, detail="Invalid path traversal.")
        if not target.is_file():
            raise HTTPException(status_code=404, detail="Private file not found.")

        ext = target.suffix.lower().lstrip(".")
        media_type = guess_content_type(target.name)
        if ext == "pdf":
            media_type = "application/pdf"

        return FileResponse(
            target,
            media_type=media_type,
            content_disposition_type="inline",
            headers={
                "Cache-Control": "private, no-store",
                "Referrer-Policy": "no-referrer",
                "X-Content-Type-Options": "nosniff",
            },
        )

    # Private expense receipts & Feed media directories (never mounted publicly)
    (uploads_dir / "private" / "expenses").mkdir(parents=True, exist_ok=True)
    (uploads_dir / "private" / "feed").mkdir(parents=True, exist_ok=True)

    # Public static uploads for product images, supplier media, and branding logos only
    (uploads_dir / "branding").mkdir(parents=True, exist_ok=True)
    app.mount("/uploads/products", StaticFiles(directory=uploads_dir / "products"), name="uploads_products")
    app.mount("/uploads/suppliers", StaticFiles(directory=uploads_dir / "suppliers"), name="uploads_suppliers")
    app.mount("/uploads/branding", StaticFiles(directory=uploads_dir / "branding"), name="uploads_branding")
    app.mount("/static/uploads", StaticFiles(directory=uploads_dir / "products"), name="static_uploads")

    # ---------------------------------------------------------------
    # Optional same-origin frontend serving.
    #
    # Off unless FRONTEND_DIST_DIR is set, so local development (API and
    # Vite dev server as two separate processes, see
    # frontend/vite.config.ts's proxy) is completely unaffected. Registered
    # last, after every API route, so a same-origin deploy still can't have
    # the SPA fallback shadow an API path -- FastAPI resolves routes in
    # registration order, and the mount below only ever answers requests
    # that fell through everything above it.
    # ---------------------------------------------------------------
    _mount_frontend(app)

    return app


def _register_api_root_probe(app: FastAPI) -> None:
    """Expose a lightweight GET/HEAD root probe when running as an API-only service (e.g. Render)."""

    @app.api_route("/", methods=["GET", "HEAD"], include_in_schema=False)
    async def api_root_probe() -> dict:
        return {"status": "ok", "service": settings.ERP_KEY}


def _mount_frontend(app: FastAPI) -> None:
    """
    Serve the built React app from the same origin as the API, if configured.

    Two pieces:
      - `/assets` (Vite's hashed JS/CSS output) mounted as plain static files,
        so the browser can cache them aggressively.
      - a catch-all GET route that returns `index.html` for any other
        unmatched path, which is what makes client-side routes like
        `/masters/products` survive a hard refresh -- without this, the
        browser asks the server for that exact path, the server has no such
        route, and the SPA never gets a chance to load and take over routing.

    When `FRONTEND_DIST_DIR` is unset or the built bundle is absent (e.g.
    split-service Render deployment), registers a lightweight `GET`/`HEAD` `/`
    probe so platform port/readiness scanners receive `200 OK`.
    """
    if not settings.FRONTEND_DIST_DIR:
        _register_api_root_probe(app)
        return

    dist_dir = Path(settings.FRONTEND_DIST_DIR)
    index_file = dist_dir / "index.html"
    assets_dir = dist_dir / "assets"

    if not dist_dir.is_dir() or not index_file.is_file():
        logger.warning(
            "FRONTEND_DIST_DIR is set but no built frontend was found there; "
            "the API will run without serving the SPA.",
            extra={"frontend_dist_dir": str(dist_dir)},
        )
        _register_api_root_probe(app)
        return

    if assets_dir.is_dir():
        app.mount("/assets", StaticFiles(directory=assets_dir), name="frontend-assets")

    @app.api_route("/{full_path:path}", methods=["GET", "HEAD"], include_in_schema=False)
    async def serve_spa(request: Request, full_path: str) -> FileResponse:
        """
        Serve a specific static file if one exists at this path (favicon,
        manifest, etc.), otherwise fall back to `index.html` so the SPA's own
        router can resolve the URL client-side. Never intercepts `/api/*`,
        `/docs`, `/redoc`, `/openapi.json`, or `/health/*` -- those are all
        registered above and matched first.
        """
        candidate = dist_dir / full_path
        if full_path and candidate.is_file():
            return FileResponse(candidate)

        if not index_file.is_file():
            raise HTTPException(status_code=404, detail="Not Found")

        return FileResponse(index_file)


app = create_application()