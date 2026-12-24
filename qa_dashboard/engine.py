"""
Inhyma ERP — Continuous Four-Module QA, Audit & Stress Testing Engine.

Strictly isolated against in-memory SQLite (NEVER touches Supabase or production).
All telemetry and millisecond-timestamped logs come from real executed checks:
  1. Static Code Quality & Architecture Audit (Python AST + TypeScript/React scan)
  2. Database Schema & Query Integrity Audit (SQLAlchemy metadata + DDL + EXPLAIN QUERY PLAN)
  3. Live API Security, RBAC & Negative Probe Matrix (ASGI httpx against FastAPI app)
  4. Real Backend Subprocess Pytest Suites (module-mapped, live per-test streaming)
  5. Real Frontend Subprocess Vitest + TypeScript (tsc --noEmit) Verification
  6. Real Isolated Concurrency Ramp (C=1/5/10/25/50) & Continuous Soak Endurance until deadline

All logs are stamped with real wall-clock millisecond timestamps (HH:MM:SS.mmm IST),
persisted to a bounded rotating JSONL log file, and pushed live over SSE to the dashboard.
"""

from __future__ import annotations

import ast
import asyncio
import collections
import gc
import json
import os
import re
import statistics
import subprocess
import sys
import time
import tracemalloc
import uuid
from dataclasses import dataclass, field
from datetime import datetime, timedelta, timezone
from pathlib import Path
from typing import Any, Callable

# ---------------------------------------------------------------------------
# Strict Isolation Guard (must execute BEFORE importing Inhyma_ERP backend)
# ---------------------------------------------------------------------------
ROOT_DIR = Path(__file__).resolve().parent.parent
ERP_DIR = ROOT_DIR / "Inhyma_ERP"
BACKEND_DIR = ERP_DIR / "backend"
FRONTEND_DIR = ERP_DIR / "frontend"
DASHBOARD_DIR = Path(__file__).resolve().parent
LOG_DIR = DASHBOARD_DIR / "logs"
LOG_DIR.mkdir(parents=True, exist_ok=True)
JSONL_LOG_PATH = LOG_DIR / "qa_live.jsonl"
REPORT_PATH = ROOT_DIR / "INHYMA_FOUR_MODULE_MASTER_QA_REPORT.md"
STATE_SNAPSHOT_PATH = LOG_DIR / "state_snapshot.json"
MAX_JSONL_BYTES = 100 * 1024 * 1024  # 100 MB cap

PYTHON_EXE = str(BACKEND_DIR / ".venv" / "Scripts" / "python.exe")
if not Path(PYTHON_EXE).exists():
    PYTHON_EXE = sys.executable

IST = timezone(timedelta(hours=5, minutes=30))
MODULES = ("hrms", "crm", "feed", "tasks")
MODULE_LABELS = {
    "hrms": "HRMS",
    "crm": "CRM & Leads",
    "feed": "Feed & Notifications",
    "tasks": "Enterprise Tasks",
}
PHASES = (
    "CODE_QUALITY",
    "DATABASE",
    "API_SECURITY",
    "BACKEND_TESTS",
    "FRONTEND_TESTS",
    "STRESS_ENDURANCE",
)

def _force_isolated_env() -> dict[str, str]:
    env = os.environ.copy()
    env.pop("ALLOW_LIVE_DB_TESTS", None)
    env["DATABASE_URL"] = "sqlite+aiosqlite:///:memory:"
    env["DIRECT_URL"] = ""
    env["ENVIRONMENT"] = "test"
    env["DEBUG"] = "false"
    env["SMTP_USER"] = ""
    env["SMTP_PASSWORD"] = ""
    env["ERP_MAIN_API_BASE_URL"] = ""
    env["ERP_MAIN_SERVICE_CREDENTIAL"] = ""
    env["FEDERATION_SERVICE_CREDENTIAL"] = ""
    env["PYTHONUNBUFFERED"] = "1"
    env["PYTHONIOENCODING"] = "utf-8"
    return env


def now_ist() -> datetime:
    return datetime.now(IST)


def ts_ms_ist() -> str:
    dt = now_ist()
    return dt.strftime("%H:%M:%S.") + f"{dt.microsecond // 1000:03d}"


def default_deadline_ist() -> datetime:
    """Today at 18:45:00 IST (6:45 PM)."""
    dt = now_ist()
    target = dt.replace(hour=18, minute=45, second=0, microsecond=0)
    if target <= dt:
        target = target + timedelta(minutes=5)
    return target


def classify_module_path(path_str: str) -> str | None:
    p = path_str.replace("\\", "/").lower()
    if "/hrms/" in p or "/hrms" in p:
        return "hrms"
    if "/crm/" in p or "/leads/" in p or "/follow_ups/" in p or "/lead" in p or "followups" in p or "pipeline" in p:
        return "crm"
    if "/feed/" in p or "/notifications/" in p or "feed" in p or "notification" in p:
        return "feed"
    if "/technical_tasks/" in p or "/technicaltasks/" in p or "technicaltask" in p or "technical_task" in p:
        return None
    if "/tasks/" in p or "/task" in p:
        return "tasks"
    return None


def classify_route_module(route_path: str) -> str | None:
    p = route_path.lower()
    if p.startswith("/api/v1/hrms"):
        return "hrms"
    if (
        p.startswith("/api/v1/crm")
        or p.startswith("/api/v1/leads")
        or p.startswith("/api/v1/lead/")
        or p == "/api/v1/lead"
        or p.startswith("/api/v1/follow-ups")
        or p.startswith("/api/v1/follow-up")
    ):
        return "crm"
    if p.startswith("/api/v1/feed") or p.startswith("/api/v1/notification"):
        return "feed"
    if p.startswith("/api/v1/technical-tasks") or p.startswith("/api/v1/technical_tasks"):
        return None
    if p.startswith("/api/v1/tasks"):
        return "tasks"
    return None


def classify_table_module(table_name: str) -> str | None:
    t = table_name.lower()
    if t.startswith("hrms_"):
        return "hrms"
    if t.startswith("crm_") or t.startswith("lead") or t.startswith("follow_up"):
        return "crm"
    if t.startswith("feed_") or t.startswith("notification"):
        return "feed"
    if t.startswith("technical_task"):
        return None
    if t.startswith("task") or t.startswith("recurring_task") or t.startswith("enterprise_task"):
        return "tasks"
    return None


def grade_from_score(score: float) -> str:
    if score >= 93:
        return "A"
    if score >= 85:
        return "A-"
    if score >= 78:
        return "B+"
    if score >= 70:
        return "B"
    if score >= 60:
        return "C"
    if score >= 45:
        return "D"
    return "F"


def status_from_score(score: float, p0_count: int = 0) -> str:
    if p0_count > 0:
        return "CRITICAL"
    if score >= 85:
        return "PASS"
    if score >= 72:
        return "PASS WITH OBSERVATIONS"
    if score >= 55:
        return "NEEDS FIXES"
    return "CRITICAL"


def percentile(values: list[float], pct: float) -> float:
    if not values:
        return 0.0
    s = sorted(values)
    idx = (len(s) - 1) * (pct / 100.0)
    lo = int(idx)
    hi = min(lo + 1, len(s) - 1)
    frac = idx - lo
    return round(s[lo] * (1 - frac) + s[hi] * frac, 2)


# ---------------------------------------------------------------------------
# AST Complexity Helper
# ---------------------------------------------------------------------------
_BRANCH_NODES = (
    ast.If,
    ast.For,
    ast.AsyncFor,
    ast.While,
    ast.ExceptHandler,
    ast.With,
    ast.AsyncWith,
    ast.IfExp,
    ast.comprehension,
)


def _cyclomatic_complexity(node: ast.AST) -> int:
    c = 1
    for child in ast.walk(node):
        if isinstance(child, _BRANCH_NODES):
            c += 1
        elif isinstance(child, ast.BoolOp):
            c += max(0, len(child.values) - 1)
    return c


# ---------------------------------------------------------------------------
# Finding & Telemetry Records
# ---------------------------------------------------------------------------
@dataclass
class ModuleStats:
    key: str
    label: str
    scores: dict[str, float] = field(
        default_factory=lambda: {
            "functionality": 0.0,
            "api_security": 0.0,
            "code_quality": 0.0,
            "database": 0.0,
            "stress": 0.0,
        }
    )
    py_files: int = 0
    ts_files: int = 0
    loc: int = 0
    routes_total: int = 0
    routes_protected: int = 0
    routes_probed: int = 0
    routes_passed: int = 0
    routes_failed: int = 0
    tables_total: int = 0
    tables_missing_fk_idx: int = 0
    float_money_cols: int = 0
    tests_passed: int = 0
    tests_failed: int = 0
    tests_skipped: int = 0
    tests_error: int = 0
    be_passed: int = 0
    be_failed: int = 0
    be_skipped: int = 0
    fe_passed: int = 0
    fe_failed: int = 0
    fe_skipped: int = 0
    last_latency_ms: float = 0.0
    p50_ms: float = 0.0
    p95_ms: float = 0.0
    p99_ms: float = 0.0
    rps: float = 0.0
    stress_error_rate: float = 0.0
    stress_verdict: str = "PENDING"
    recent_latencies: list[float] = field(default_factory=list)
    test_suites: list[dict[str, Any]] = field(default_factory=list)

    @property
    def overall(self) -> float:
        weights = {
            "functionality": 0.25,
            "api_security": 0.25,
            "code_quality": 0.15,
            "database": 0.15,
            "stress": 0.20,
        }
        active_w = 0.0
        total = 0.0
        for k, w in weights.items():
            v = self.scores[k]
            if v > 0:
                total += v * w
                active_w += w
        if active_w == 0:
            return 0.0
        return round(total / active_w, 1)


class QADashboardEngine:
    """Real multi-phase QA & stress-testing engine driving SSE dashboard updates."""

    def __init__(self) -> None:
        self.started_at = now_ist()
        self.deadline_at = default_deadline_ist()
        self.paused = False
        self.stop_requested = False
        self.completed = False
        self.current_phase = "INITIALIZING"
        self.phase_status: dict[str, str] = {p: "PENDING" for p in PHASES}
        self.soak_epoch = 0
        self.events_emitted = 0
        self.events_window: collections.deque[float] = collections.deque(maxlen=400)
        self.logs: collections.deque[dict[str, Any]] = collections.deque(maxlen=2500)
        self.subscribers: set[asyncio.Queue[dict[str, Any]]] = set()
        self.modules: dict[str, ModuleStats] = {m: ModuleStats(m, MODULE_LABELS[m]) for m in MODULES}
        self.findings: list[dict[str, Any]] = []
        self._finding_keys: set[str] = set()
        self.route_matrix: list[dict[str, Any]] = []
        self.db_tables: list[dict[str, Any]] = []
        self.code_hotspots: list[dict[str, Any]] = []
        self.stress_ramp: list[dict[str, Any]] = []
        self.soak_history: list[dict[str, Any]] = []
        self.query_plans: list[dict[str, Any]] = []
        self.telemetry_history: collections.deque[dict[str, Any]] = collections.deque(maxlen=180)
        self.tsc_summary: dict[str, Any] = {"status": "PENDING", "errors": 0, "duration_ms": 0}
        self.heap_mb: float = 0.0
        self.heap_baseline_mb: float = 0.0
        self.heap_peak_mb: float = 0.0
        self.current_rps: float = 0.0
        self.current_p95_ms: float = 0.0
        self.total_http_requests: int = 0
        self.total_http_errors: int = 0
        self._app = None
        self._asgi_transport = None
        self._loop_task: asyncio.Task[None] | None = None
        self._trigger_queue: asyncio.Queue[str] = asyncio.Queue()
        self._log_file_lock = asyncio.Lock()
        self._log_bytes = JSONL_LOG_PATH.stat().st_size if JSONL_LOG_PATH.exists() else 0

        # Delay tracemalloc until after heavy app.main import so startup stays fast & non-blocking
        self._tracemalloc_started = False

    # ------------------------------------------------------------------
    # Event / Log Publishing (real millisecond timestamps, zero fakes)
    # ------------------------------------------------------------------
    def _next_log_id(self) -> int:
        self.events_emitted += 1
        return self.events_emitted

    def emit_log(
        self,
        level: str,
        phase: str,
        module: str,
        message: str,
        latency_ms: float | None = None,
        meta: dict[str, Any] | None = None,
    ) -> dict[str, Any]:
        now_t = time.monotonic()
        self.events_window.append(now_t)
        entry = {
            "id": self._next_log_id(),
            "ts": ts_ms_ist(),
            "iso": now_ist().isoformat(timespec="milliseconds"),
            "level": level.upper(),
            "phase": phase,
            "module": module,
            "message": message[:600],
            "latency_ms": round(latency_ms, 2) if latency_ms is not None else None,
            "meta": meta or {},
        }
        self.logs.append(entry)
        self._append_jsonl_sync(entry)
        for q in list(self.subscribers):
            try:
                q.put_nowait({"type": "log", "data": entry})
            except asyncio.QueueFull:
                try:
                    q.get_nowait()
                    q.put_nowait({"type": "log", "data": entry})
                except Exception:
                    pass
        return entry

    def _append_jsonl_sync(self, entry: dict[str, Any]) -> None:
        try:
            line = json.dumps(entry, ensure_ascii=False) + "\n"
            b = line.encode("utf-8", errors="replace")
            if self._log_bytes + len(b) > MAX_JSONL_BYTES:
                backup = LOG_DIR / "qa_live.prev.jsonl"
                try:
                    if backup.exists():
                        backup.unlink()
                    JSONL_LOG_PATH.rename(backup)
                except Exception:
                    pass
                self._log_bytes = 0
            with JSONL_LOG_PATH.open("ab") as fh:
                fh.write(b)
            self._log_bytes += len(b)
        except Exception:
            pass

    def broadcast_state(self) -> None:
        snap = self.get_snapshot(include_logs=False)
        for q in list(self.subscribers):
            try:
                q.put_nowait({"type": "state", "data": snap})
            except asyncio.QueueFull:
                try:
                    q.get_nowait()
                    q.put_nowait({"type": "state", "data": snap})
                except Exception:
                    pass

    def add_finding(
        self,
        module: str,
        category: str,
        severity: str,
        title: str,
        location: str,
        detail: str,
        remediation: str,
    ) -> None:
        dedup = f"{module}|{category}|{severity}|{title}|{location}"
        if dedup in self._finding_keys:
            return
        self._finding_keys.add(dedup)
        fid = f"{module.upper()}-{len(self.findings) + 1:04d}"
        finding = {
            "id": fid,
            "module": module,
            "category": category,
            "severity": severity,
            "title": title,
            "location": location,
            "detail": detail[:500],
            "remediation": remediation[:500],
            "ts": ts_ms_ist(),
        }
        self.findings.append(finding)

    def _sample_memory(self) -> None:
        if not self._tracemalloc_started:
            return
        cur, peak = tracemalloc.get_traced_memory()
        self.heap_mb = round(cur / (1024 * 1024), 2)
        self.heap_peak_mb = round(peak / (1024 * 1024), 2)
        if self.heap_baseline_mb == 0.0 and self.heap_mb > 0:
            self.heap_baseline_mb = self.heap_mb

    def _start_tracemalloc_if_needed(self) -> None:
        if not self._tracemalloc_started:
            if not tracemalloc.is_tracing():
                tracemalloc.start(1)
            self._tracemalloc_started = True
            self._sample_memory()

    def _push_telemetry(self, rps: float = 0.0, p50: float = 0.0, p95: float = 0.0, p99: float = 0.0, err_pct: float = 0.0) -> None:
        self._sample_memory()
        now_t = time.monotonic()
        cutoff = now_t - 5.0
        while self.events_window and self.events_window[0] < cutoff:
            self.events_window.popleft()
        eps = round(len(self.events_window) / 5.0, 1)
        self.telemetry_history.append(
            {
                "ts": ts_ms_ist(),
                "rps": round(rps, 2),
                "p50": round(p50, 2),
                "p95": round(p95, 2),
                "p99": round(p99, 2),
                "err_pct": round(err_pct, 2),
                "heap_mb": self.heap_mb,
                "eps": eps,
                "phase": self.current_phase,
            }
        )

    def get_module_p0_count(self, mod_key: str) -> int:
        return sum(1 for f in self.findings if f["module"] == mod_key and f["severity"] == "P0")

    def get_snapshot(self, include_logs: bool = True) -> dict[str, Any]:
        now = now_ist()
        total_window_s = max(1.0, (self.deadline_at - self.started_at).total_seconds())
        elapsed_s = max(0.0, (now - self.started_at).total_seconds())
        remaining_s = max(0.0, (self.deadline_at - now).total_seconds())
        progress_pct = round(min(100.0, (elapsed_s / total_window_s) * 100.0), 2)

        now_t = time.monotonic()
        cutoff = now_t - 5.0
        while self.events_window and self.events_window[0] < cutoff:
            self.events_window.popleft()
        eps = round(len(self.events_window) / 5.0, 1)

        mod_payload = {}
        overall_scores = []
        for k, ms in self.modules.items():
            ov = ms.overall
            if ov > 0:
                overall_scores.append(ov)
            p0 = self.get_module_p0_count(k)
            mod_payload[k] = {
                "key": k,
                "label": ms.label,
                "overall": ov,
                "grade": grade_from_score(ov) if ov > 0 else "—",
                "status": status_from_score(ov, p0) if ov > 0 else "SCANNING",
                "scores": ms.scores,
                "py_files": ms.py_files,
                "ts_files": ms.ts_files,
                "loc": ms.loc,
                "routes_total": ms.routes_total,
                "routes_protected": ms.routes_protected,
                "routes_probed": ms.routes_probed,
                "routes_passed": ms.routes_passed,
                "routes_failed": ms.routes_failed,
                "tables_total": ms.tables_total,
                "tables_missing_fk_idx": ms.tables_missing_fk_idx,
                "float_money_cols": ms.float_money_cols,
                "tests_passed": ms.be_passed + ms.fe_passed,
                "tests_failed": ms.be_failed + ms.fe_failed,
                "tests_skipped": ms.be_skipped + ms.fe_skipped,
                "be_passed": ms.be_passed,
                "be_failed": ms.be_failed,
                "be_skipped": ms.be_skipped,
                "fe_passed": ms.fe_passed,
                "fe_failed": ms.fe_failed,
                "fe_skipped": ms.fe_skipped,
                "last_latency_ms": round(ms.last_latency_ms, 2),
                "p50_ms": ms.p50_ms,
                "p95_ms": ms.p95_ms,
                "p99_ms": ms.p99_ms,
                "rps": ms.rps,
                "stress_error_rate": ms.stress_error_rate,
                "stress_verdict": ms.stress_verdict,
                "findings_by_sev": {
                    s: sum(1 for f in self.findings if f["module"] == k and f["severity"] == s)
                    for s in ("P0", "P1", "P2", "P3", "P4")
                },
                "test_suites": ms.test_suites[-40:],
            }

        system_score = round(sum(overall_scores) / len(overall_scores), 1) if overall_scores else 0.0
        sev_counts = {s: sum(1 for f in self.findings if f["severity"] == s) for s in ("P0", "P1", "P2", "P3", "P4")}

        snap: dict[str, Any] = {
            "meta": {
                "started_at": self.started_at.isoformat(timespec="seconds"),
                "deadline_at": self.deadline_at.isoformat(timespec="seconds"),
                "deadline_label": self.deadline_at.strftime("%H:%M IST"),
                "now": now.isoformat(timespec="milliseconds"),
                "now_ms": ts_ms_ist(),
                "elapsed_s": int(elapsed_s),
                "remaining_s": int(remaining_s),
                "progress_pct": progress_pct,
                "paused": self.paused,
                "completed": self.completed,
                "current_phase": self.current_phase,
                "phase_status": self.phase_status,
                "soak_epoch": self.soak_epoch,
                "events_emitted": self.events_emitted,
                "events_per_sec": eps,
                "heap_mb": self.heap_mb,
                "heap_baseline_mb": self.heap_baseline_mb,
                "heap_peak_mb": self.heap_peak_mb,
                "current_rps": round(self.current_rps, 2),
                "current_p95_ms": round(self.current_p95_ms, 2),
                "total_http_requests": self.total_http_requests,
                "total_http_errors": self.total_http_errors,
                "report_path": str(REPORT_PATH),
                "isolation_mode": "SQLite in-memory (live DB strictly blocked)",
            },
            "summary": {
                "system_score": system_score,
                "system_grade": grade_from_score(system_score) if system_score > 0 else "—",
                "tests_passed": sum(m["tests_passed"] for m in mod_payload.values()),
                "tests_failed": sum(m["tests_failed"] for m in mod_payload.values()),
                "tests_skipped": sum(m["tests_skipped"] for m in mod_payload.values()),
                "routes_total": sum(m["routes_total"] for m in mod_payload.values()),
                "routes_probed": sum(m["routes_probed"] for m in mod_payload.values()),
                "tables_total": sum(m["tables_total"] for m in mod_payload.values()),
                "findings_total": len(self.findings),
                "findings_by_sev": sev_counts,
                "tsc": self.tsc_summary,
            },
            "modules": mod_payload,
            "telemetry": list(self.telemetry_history),
            "stress_ramp": self.stress_ramp[-60:],
            "soak_history": self.soak_history[-60:],
            "query_plans": self.query_plans[:80],
        }
        if include_logs:
            snap["logs"] = list(self.logs)[-400:]
        return snap

    # ------------------------------------------------------------------
    # Control Helpers
    # ------------------------------------------------------------------
    def start(self) -> None:
        if self._loop_task is None or self._loop_task.done():
            self._loop_task = asyncio.create_task(self.run_forever())

    def pause(self) -> None:
        self.paused = True
        self.emit_log("WARN", self.current_phase, "system", "Engine paused by operator.")
        self.broadcast_state()

    def resume(self) -> None:
        self.paused = False
        self.emit_log("INFO", self.current_phase, "system", "Engine resumed by operator.")
        self.broadcast_state()

    def trigger(self, action: str) -> None:
        self._trigger_queue.put_nowait(action)
        self.emit_log("INFO", self.current_phase, "system", f"Operator queued action: {action}")

    async def _wait_if_paused(self) -> None:
        while self.paused and not self.stop_requested:
            await asyncio.sleep(0.5)

    # ------------------------------------------------------------------
    # Main Autonomous Pipeline
    # ------------------------------------------------------------------
    async def run_forever(self) -> None:
        self.emit_log(
            "INFO",
            "BOOT",
            "system",
            f"Inhyma Four-Module QA Command Engine started | isolated SQLite mode | target deadline {self.deadline_at.strftime('%Y-%m-%d %H:%M:%S IST')}",
        )
        self.broadcast_state()

        try:
            await self.phase_code_quality()
            await self._wait_if_paused()

            await self.phase_database_audit()
            await self._wait_if_paused()

            await self.phase_api_security_matrix()
            await self._wait_if_paused()

            await self.phase_backend_tests()
            await self._wait_if_paused()

            await self.phase_frontend_tests()
            await self._wait_if_paused()

            self.write_consolidated_report(final=False)
            self.broadcast_state()

            # Continuous genuine stress & endurance soak until 18:45 IST
            self.current_phase = "STRESS_ENDURANCE"
            self.phase_status["STRESS_ENDURANCE"] = "RUNNING"
            await self.phase_stress_ramp_initial()
            self.write_consolidated_report(final=False)
            self.broadcast_state()

            while now_ist() < self.deadline_at and not self.stop_requested:
                # Handle manual operator triggers
                while not self._trigger_queue.empty():
                    act = self._trigger_queue.get_nowait()
                    if act == "full_sweep":
                        await self.phase_code_quality()
                        await self.phase_database_audit()
                        await self.phase_api_security_matrix()
                        await self.phase_backend_tests()
                        await self.phase_frontend_tests()
                        self.write_consolidated_report(final=False)
                    elif act == "stress_ramp":
                        await self.phase_stress_ramp_initial()
                        self.write_consolidated_report(final=False)
                    elif act == "export_report":
                        self.write_consolidated_report(final=False)

                await self._wait_if_paused()
                if now_ist() >= self.deadline_at or self.stop_requested:
                    break
                await self.run_soak_epoch()
                if self.soak_epoch % 3 == 0:
                    self.write_consolidated_report(final=False)
                self.broadcast_state()

            self.phase_status["STRESS_ENDURANCE"] = "DONE"
            self.current_phase = "COMPLETED"
            self.completed = True
            self.write_consolidated_report(final=True)
            self.emit_log(
                "PASS",
                "COMPLETED",
                "system",
                f"Mission window concluded at {ts_ms_ist()} IST. Final master report written to {REPORT_PATH.name}",
            )
            self.broadcast_state()
        except asyncio.CancelledError:
            self.emit_log("WARN", self.current_phase, "system", "QA engine task cancelled.")
        except Exception as exc:
            self.emit_log("FAIL", self.current_phase, "system", f"Engine exception: {type(exc).__name__}: {exc}")
            self.write_consolidated_report(final=False)
            self.broadcast_state()

    # ------------------------------------------------------------------
    # PHASE 1: Static Code Quality & Architecture Audit
    # ------------------------------------------------------------------
    async def phase_code_quality(self) -> None:
        self.current_phase = "CODE_QUALITY"
        self.phase_status["CODE_QUALITY"] = "RUNNING"
        self.code_hotspots.clear()
        self.emit_log("INFO", "CODE_QUALITY", "system", "Starting Python AST & TypeScript/React static code quality audit across 4 modules...")
        self.broadcast_state()

        # Reset file counts
        for ms in self.modules.values():
            ms.py_files = 0
            ms.ts_files = 0
            ms.loc = 0

        penalties: dict[str, float] = {m: 0.0 for m in MODULES}

        backend_dirs = {
            "hrms": [BACKEND_DIR / "app" / "hrms"],
            "crm": [BACKEND_DIR / "app" / "crm", BACKEND_DIR / "app" / "leads", BACKEND_DIR / "app" / "follow_ups"],
            "feed": [BACKEND_DIR / "app" / "feed", BACKEND_DIR / "app" / "notifications"],
            "tasks": [BACKEND_DIR / "app" / "tasks"],
        }

        re_secret = re.compile(r"""(?:password|secret|api[_-]?key|token)\s*=\s*["'][A-Za-z0-9_\-]{12,}["']""", re.I)
        re_localhost = re.compile(r"""https?://(?:localhost|127\.0\.0\.1):\d+""", re.I)
        re_sql_fstring = re.compile(r"""\b(?:SELECT|INSERT|UPDATE|DELETE)\b.*\{""", re.I)
        re_todo = re.compile(r"""\b(TODO|FIXME|HACK|XXX)\b""")

        for mod, dirs in backend_dirs.items():
            for d in dirs:
                if not d.exists():
                    continue
                for py_file in sorted(d.rglob("*.py")):
                    if "__pycache__" in py_file.parts:
                        continue
                    t0 = time.perf_counter()
                    rel = str(py_file.relative_to(ERP_DIR)).replace("\\", "/")
                    try:
                        src = py_file.read_text(encoding="utf-8", errors="replace")
                    except Exception as e:
                        self.emit_log("FAIL", "CODE_QUALITY", mod, f"Unreadable file {rel}: {e}")
                        continue
                    lines = src.splitlines()
                    loc = len(lines)
                    self.modules[mod].py_files += 1
                    self.modules[mod].loc += loc

                    file_issues = 0
                    if loc > 1500:
                        penalties[mod] += 3.5
                        file_issues += 1
                        self.add_finding(mod, "code_quality", "P2", f"Oversized backend module ({loc} LOC)", rel, f"File exceeds 1500 lines ({loc} LOC), hurting maintainability and reviewability.", "Split domain responsibilities into cohesive sub-services/helpers.")
                        self.code_hotspots.append({"module": mod, "file": rel, "loc": loc, "metric": "LOC", "value": loc, "severity": "P2"})
                    elif loc > 900:
                        penalties[mod] += 1.5
                        self.code_hotspots.append({"module": mod, "file": rel, "loc": loc, "metric": "LOC", "value": loc, "severity": "P3"})

                    # Line-based checks
                    for idx, ln in enumerate(lines, 1):
                        stripped = ln.strip()
                        if re_todo.search(ln) and not stripped.startswith('"""'):
                            penalties[mod] += 0.25
                            file_issues += 1
                        if re_secret.search(ln) and "test" not in rel.lower() and "example" not in ln.lower() and "placeholder" not in ln.lower():
                            penalties[mod] += 5.0
                            file_issues += 1
                            self.add_finding(mod, "security", "P1", "Possible hardcoded credential/secret", f"{rel}:{idx}", stripped[:140], "Move secret values to environment variables via app.core.config.Settings.")
                        if re_localhost.search(ln) and not stripped.startswith("#"):
                            if "cors" not in ln.lower() and "example" not in ln.lower() and "docstring" not in ln.lower():
                                penalties[mod] += 1.0
                                self.add_finding(mod, "code_quality", "P3", "Hardcoded localhost URL in backend code", f"{rel}:{idx}", stripped[:140], "Read URL from Settings/environment instead of hardcoding localhost.")

                    # AST checks
                    try:
                        tree = ast.parse(src, filename=rel)
                        for node in ast.walk(tree):
                            if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)):
                                fn_len = (node.end_lineno or node.lineno) - node.lineno + 1
                                cc = _cyclomatic_complexity(node)
                                if cc >= 28:
                                    penalties[mod] += 2.5
                                    file_issues += 1
                                    self.add_finding(mod, "code_quality", "P2", f"High cyclomatic complexity (CC={cc}) in `{node.name}`", f"{rel}:{node.lineno}", f"Function `{node.name}` spans {fn_len} lines with complexity {cc}.", "Decompose complex conditional branches into pure helper functions with unit tests.")
                                    self.code_hotspots.append({"module": mod, "file": f"{rel}:{node.lineno}", "loc": fn_len, "metric": f"CC:{node.name}", "value": cc, "severity": "P2"})
                                elif cc >= 18:
                                    penalties[mod] += 0.9
                                    self.code_hotspots.append({"module": mod, "file": f"{rel}:{node.lineno}", "loc": fn_len, "metric": f"CC:{node.name}", "value": cc, "severity": "P3"})
                                if fn_len > 180:
                                    penalties[mod] += 1.8
                                    file_issues += 1
                                    self.add_finding(mod, "code_quality", "P3", f"Very long function `{node.name}` ({fn_len} lines)", f"{rel}:{node.lineno}", f"Exceeds 180-line guideline ({fn_len} lines).", "Extract logical phases into smaller testable functions.")
                                for dflt in node.args.defaults + node.args.kw_defaults:
                                    if isinstance(dflt, (ast.List, ast.Dict, ast.Set)):
                                        penalties[mod] += 1.5
                                        self.add_finding(mod, "code_quality", "P2", f"Mutable default argument in `{node.name}`", f"{rel}:{node.lineno}", "Using list/dict/set literal as default parameter risks state leakage across calls.", "Use `None` default and instantiate inside the function body.")
                            elif isinstance(node, ast.ExceptHandler):
                                is_bare = node.type is None
                                is_pass = len(node.body) == 1 and isinstance(node.body[0], ast.Pass)
                                if is_bare:
                                    penalties[mod] += 2.0
                                    file_issues += 1
                                    self.add_finding(mod, "code_quality", "P2", "Bare `except:` clause", f"{rel}:{node.lineno}", "Catches BaseException including KeyboardInterrupt/CancelledError.", "Catch specific exceptions and log with context.")
                                elif is_pass:
                                    penalties[mod] += 1.0
                                    file_issues += 1
                                    self.add_finding(mod, "code_quality", "P3", "Silent exception swallow (`except ...: pass`)", f"{rel}:{node.lineno}", "Swallowing errors hides production bugs and breaks observability.", "Log exception context or handle explicit expected error types.")
                            elif isinstance(node, ast.Call):
                                # Check print()
                                if isinstance(node.func, ast.Name) and node.func.id == "print":
                                    penalties[mod] += 0.4
                                    file_issues += 1
                                # Check SQL text(f"...")
                                if (isinstance(node.func, ast.Name) and node.func.id == "text") or (
                                    isinstance(node.func, ast.Attribute) and node.func.attr == "execute"
                                ):
                                    if node.args and isinstance(node.args[0], ast.JoinedStr):
                                        raw_seg = ast.unparse(node.args[0])
                                        if re_sql_fstring.search(raw_seg):
                                            penalties[mod] += 5.0
                                            file_issues += 1
                                            self.add_finding(mod, "security", "P1", "Dynamic f-string SQL query construction", f"{rel}:{node.lineno}", raw_seg[:160], "Use SQLAlchemy bound parameters (`:param`) instead of string interpolation.")
                    except SyntaxError as se:
                        penalties[mod] += 15.0
                        file_issues += 1
                        self.add_finding(mod, "code_quality", "P0", "Python SyntaxError", f"{rel}:{se.lineno}", str(se), "Fix syntax error immediately.")

                    dt_ms = (time.perf_counter() - t0) * 1000
                    lvl = "WARN" if file_issues >= 3 else "PASS"
                    self.emit_log(lvl, "CODE_QUALITY", mod, f"AST scanned {rel} ({loc} LOC, {file_issues} signals)", latency_ms=dt_ms)
                    await asyncio.sleep(0.015)

        # Frontend TS/TSX scan
        fe_pages = FRONTEND_DIR / "src" / "pages"
        if fe_pages.exists():
            for ts_file in sorted(fe_pages.rglob("*.ts*")):
                if "__tests__" in ts_file.parts or ".test." in ts_file.name:
                    continue
                mod = classify_module_path(str(ts_file))
                if not mod:
                    continue
                t0 = time.perf_counter()
                rel = str(ts_file.relative_to(ERP_DIR)).replace("\\", "/")
                src = ts_file.read_text(encoding="utf-8", errors="replace")
                lines = src.splitlines()
                loc = len(lines)
                self.modules[mod].ts_files += 1
                self.modules[mod].loc += loc

                any_cnt = len(re.findall(r"""(?::\s*any\b|\bas\s+any\b)""", src))
                clog_cnt = len(re.findall(r"""\bconsole\.log\(""", src))
                danger_cnt = src.count("dangerouslySetInnerHTML")
                ts_ignore_cnt = src.count("@ts-ignore") + src.count("@ts-nocheck")
                empty_catch_cnt = len(re.findall(r"""catch\s*(?:\([^)]*\))?\s*\{\s*\}""", src))

                issues = 0
                if loc > 1200:
                    penalties[mod] += 2.0
                    issues += 1
                    self.add_finding(mod, "code_quality", "P3", f"Large React component ({loc} LOC)", rel, f"Component file has {loc} lines; increases re-render and maintenance risk.", "Decompose into smaller memoized subcomponents and custom hooks.")
                    self.code_hotspots.append({"module": mod, "file": rel, "loc": loc, "metric": "TSX-LOC", "value": loc, "severity": "P3"})
                if any_cnt >= 15:
                    penalties[mod] += 1.5
                    issues += 1
                    self.add_finding(mod, "code_quality", "P3", f"Heavy `any` typing usage ({any_cnt} occurrences)", rel, "Weakens TypeScript compile-time contract checks.", "Replace `any` with typed API response interfaces.")
                if danger_cnt > 0:
                    penalties[mod] += 4.0
                    issues += 1
                    self.add_finding(mod, "security", "P1", f"dangerouslySetInnerHTML detected ({danger_cnt}x)", rel, "Potential XSS surface if unsanitized user content is rendered.", "Sanitize with DOMPurify or render safe React JSX nodes.")
                if ts_ignore_cnt > 0:
                    penalties[mod] += 0.8 * ts_ignore_cnt
                    issues += 1
                if empty_catch_cnt > 0:
                    penalties[mod] += 0.8 * empty_catch_cnt
                    issues += 1
                    self.add_finding(mod, "code_quality", "P3", f"Empty catch block ({empty_catch_cnt}x)", rel, "Silently swallows API/UI failures without user feedback or logging.", "Surface error banner/toast or log diagnostic details.")
                if clog_cnt > 0:
                    penalties[mod] += 0.25 * clog_cnt

                dt_ms = (time.perf_counter() - t0) * 1000
                self.emit_log("WARN" if issues >= 2 else "PASS", "CODE_QUALITY", mod, f"TSX scanned {rel} ({loc} LOC, any={any_cnt}, catch={{}}={empty_catch_cnt})", latency_ms=dt_ms)
                await asyncio.sleep(0.015)

        for mod in MODULES:
            # Normalize penalty density per 1,000 LOC so large mature modules aren't unfairly floored vs tiny modules
            kloc = max(2.0, self.modules[mod].loc / 1000.0)
            density = penalties[mod] / kloc
            score = max(35.0, min(99.0, round(100.0 - (density * 8.5), 1)))
            self.modules[mod].scores["code_quality"] = score
            self.emit_log("INFO", "CODE_QUALITY", mod, f"Code Quality score for {MODULE_LABELS[mod]}: {score}/100 ({grade_from_score(score)}) [density={density:.2f}/kLOC across {self.modules[mod].loc} LOC]")

        self.code_hotspots.sort(key=lambda h: (0 if h["severity"] == "P2" else 1, -h["value"]))
        self.phase_status["CODE_QUALITY"] = "DONE"
        self._push_telemetry()
        self.broadcast_state()

    # ------------------------------------------------------------------
    # PHASE 2: Database Schema & Query Integrity Audit
    # ------------------------------------------------------------------
    async def _ensure_isolated_app(self):
        if self._app is not None:
            return self._app
        self.emit_log("INFO", "DATABASE", "system", "Importing isolated Inhyma FastAPI app (no live DB, background workers disabled)...")
        t_imp = time.perf_counter()

        def _sync_import_and_build():
            env = _force_isolated_env()
            os.environ.update(env)
            if str(BACKEND_DIR) not in sys.path:
                sys.path.insert(0, str(BACKEND_DIR))

            from app.core.config import settings
            object.__setattr__(settings, "DATABASE_URL", "sqlite+aiosqlite:///:memory:")
            object.__setattr__(settings, "DIRECT_URL", "")
            object.__setattr__(settings, "ENVIRONMENT", "test")
            object.__setattr__(settings, "SMTP_USER", "")
            object.__setattr__(settings, "SMTP_PASSWORD", "")
            object.__setattr__(settings, "ERP_MAIN_API_BASE_URL", "")

            import app.database.engine as engine_module
            from app.database.base import Base
            from app.main import create_application
            import app.api.v1.router  # noqa: F401
            import app.integration.consumer_models  # noqa: F401
            import app.integration.sync_models  # noqa: F401

            return create_application(), engine_module, Base

        app_obj, engine_module, Base = await asyncio.to_thread(_sync_import_and_build)
        imp_ms = (time.perf_counter() - t_imp) * 1000
        self.emit_log("PASS", "DATABASE", "system", "FastAPI app & ORM models imported cleanly in background thread", latency_ms=imp_ms)
        self._app = app_obj
        eng = engine_module.get_engine()
        t0 = time.perf_counter()
        async with eng.begin() as conn:
            await conn.run_sync(Base.metadata.create_all)
        ddl_ms = (time.perf_counter() - t0) * 1000
        self._start_tracemalloc_if_needed()
        self.emit_log("PASS", "DATABASE", "system", f"Isolated SQLite schema initialized ({len(Base.metadata.tables)} total ERP tables)", latency_ms=ddl_ms)
        return self._app

    async def phase_database_audit(self) -> None:
        self.current_phase = "DATABASE"
        self.phase_status["DATABASE"] = "RUNNING"
        self.db_tables.clear()
        self.query_plans.clear()
        self.emit_log("INFO", "DATABASE", "system", "Auditing SQLAlchemy metadata, FKs, indexes, monetary types & soft-delete columns...")
        self.broadcast_state()

        await self._ensure_isolated_app()
        from app.database.base import Base
        import app.database.engine as engine_module
        from sqlalchemy import Float, REAL, Double, text

        money_tokens = ("amount", "salary", "basic", "allowance", "deduction", "gross", "net", "rate", "price", "discount", "total_pay", "reimburse", "balance", "gst", "tax_amount")
        ownership_tokens = ("employee_id", "user_id", "owner_id", "created_by", "lead_id", "task_id", "post_id", "organization_id")

        penalties: dict[str, float] = {m: 0.0 for m in MODULES}
        for ms in self.modules.values():
            ms.tables_total = 0
            ms.tables_missing_fk_idx = 0
            ms.float_money_cols = 0

        for tname, tbl in sorted(Base.metadata.tables.items()):
            mod = classify_table_module(tname)
            if not mod:
                continue
            t0 = time.perf_counter()
            self.modules[mod].tables_total += 1
            issues: list[str] = []

            pk_cols = {c.name for c in tbl.primary_key.columns}
            indexed_first_cols = set(pk_cols)
            for idx in tbl.indexes:
                cols = list(idx.columns)
                if cols:
                    indexed_first_cols.add(cols[0].name)
            for con in tbl.constraints:
                if con.__class__.__name__ == "UniqueConstraint":
                    cols = list(con.columns)
                    if cols:
                        indexed_first_cols.add(cols[0].name)

            missing_fk_idx: list[str] = []
            float_cols: list[str] = []
            nullable_owners: list[str] = []
            has_deleted_at = "deleted_at" in tbl.columns
            has_created_at = "created_at" in tbl.columns
            has_updated_at = "updated_at" in tbl.columns
            has_version = "version" in tbl.columns
            fk_count = 0

            for col in tbl.columns:
                if col.foreign_keys:
                    fk_count += len(col.foreign_keys)
                    if col.name not in indexed_first_cols and not col.index:
                        missing_fk_idx.append(col.name)
                col_type = col.type
                if isinstance(col_type, (Float, REAL, Double)):
                    if any(tok in col.name.lower() for tok in money_tokens):
                        float_cols.append(col.name)
                if col.name.lower() in ownership_tokens and col.nullable and col.name not in ("created_by", "organization_id"):
                    nullable_owners.append(col.name)

            if not pk_cols:
                penalties[mod] += 10.0
                issues.append("NO_PK")
                self.add_finding(mod, "database", "P0", f"Table `{tname}` has no Primary Key", tname, "Tables without primary keys break ORM identity and replication.", "Define an explicit primary key column.")

            if missing_fk_idx:
                self.modules[mod].tables_missing_fk_idx += len(missing_fk_idx)
                penalties[mod] += min(4.0, 0.8 * len(missing_fk_idx))
                issues.append(f"MISSING_FK_IDX:{','.join(missing_fk_idx[:4])}")
                self.add_finding(mod, "database", "P2", f"Unindexed FK column(s) in `{tname}`", f"{tname} ({', '.join(missing_fk_idx)})", f"Foreign key columns lack leading indexes: {', '.join(missing_fk_idx)}. Causes full-table scans on joins/deletes at scale.", "Add B-tree index (`index=True`) or Alembic migration for each FK column.")

            if float_cols:
                self.modules[mod].float_money_cols += len(float_cols)
                penalties[mod] += min(6.0, 1.8 * len(float_cols))
                issues.append(f"FLOAT_MONEY:{','.join(float_cols[:4])}")
                self.add_finding(mod, "database", "P2", f"Floating-point monetary column(s) in `{tname}`", f"{tname} ({', '.join(float_cols)})", "Float/REAL columns introduce binary rounding drift in payroll/expense/quotation sums.", "Migrate monetary columns to `Numeric(14, 2)` / `DECIMAL` and compute with `Decimal`.")

            if not has_created_at:
                penalties[mod] += 0.4
                issues.append("NO_CREATED_AT")
            if not has_deleted_at and tname not in ("feed_post_likes", "feed_post_reads", "feed_reactions", "notification_preferences"):
                issues.append("HARD_DELETE")

            row = {
                "module": mod,
                "table": tname,
                "columns": len(tbl.columns),
                "fks": fk_count,
                "indexes": len(tbl.indexes),
                "missing_fk_idx": missing_fk_idx,
                "float_money_cols": float_cols,
                "has_deleted_at": has_deleted_at,
                "has_version": has_version,
                "has_created_at": has_created_at,
                "has_updated_at": has_updated_at,
                "issues": issues,
            }
            self.db_tables.append(row)
            dt_ms = (time.perf_counter() - t0) * 1000
            lvl = "WARN" if (missing_fk_idx or float_cols) else "PASS"
            self.emit_log(lvl, "DATABASE", mod, f"Table {tname}: cols={len(tbl.columns)} fk={fk_count} idx={len(tbl.indexes)} soft_del={has_deleted_at} issues={len(issues)}", latency_ms=dt_ms)
            await asyncio.sleep(0.015)

        # Run EXPLAIN QUERY PLAN on representative hot queries per module
        eng = engine_module.get_engine()
        sample_queries = [
            ("hrms", "SELECT id, status FROM hrms_attendance ORDER BY created_at DESC LIMIT 50"),
            ("hrms", "SELECT id, status FROM hrms_leave_requests WHERE status = 'pending' LIMIT 50"),
            ("hrms", "SELECT id, amount FROM hrms_expenses WHERE deleted_at IS NULL LIMIT 50"),
            ("crm", "SELECT id, status FROM crm_leads WHERE deleted_at IS NULL ORDER BY created_at DESC LIMIT 50"),
            ("crm", "SELECT id FROM crm_quotations WHERE deleted_at IS NULL LIMIT 50"),
            ("feed", "SELECT id FROM feed_posts WHERE deleted_at IS NULL ORDER BY created_at DESC LIMIT 30"),
            ("feed", "SELECT id, is_read FROM notifications WHERE is_read = 0 LIMIT 50"),
            ("tasks", "SELECT id, status FROM tasks WHERE deleted_at IS NULL ORDER BY created_at DESC LIMIT 50"),
        ]
        async with eng.connect() as conn:
            for mod, sql in sample_queries:
                try:
                    res = await conn.execute(text(f"EXPLAIN QUERY PLAN {sql}"))
                    plan_lines = [" | ".join(str(x) for x in r) for r in res.fetchall()]
                    plan_txt = " ; ".join(plan_lines)
                    is_full_scan = "SCAN " in plan_txt.upper() and "USING INDEX" not in plan_txt.upper()
                    self.query_plans.append({"module": mod, "sql": sql, "plan": plan_txt, "full_scan": is_full_scan})
                    self.emit_log("WARN" if is_full_scan else "PASS", "DATABASE", mod, f"EQP {'FULL SCAN' if is_full_scan else 'INDEXED'}: {sql[:65]} -> {plan_txt[:90]}")
                except Exception as e:
                    self.query_plans.append({"module": mod, "sql": sql, "plan": f"N/A ({e})", "full_scan": False})
                    self.emit_log("INFO", "DATABASE", mod, f"EQP skipped ({str(e)[:80]}) for {sql[:55]}")
                await asyncio.sleep(0.01)

        for mod in MODULES:
            score = max(30.0, round(100.0 - min(65.0, penalties[mod]), 1))
            self.modules[mod].scores["database"] = score
            self.emit_log("INFO", "DATABASE", mod, f"Database score for {MODULE_LABELS[mod]}: {score}/100 ({self.modules[mod].tables_total} tables, {self.modules[mod].tables_missing_fk_idx} unindexed FKs, {self.modules[mod].float_money_cols} float money cols)")

        self.phase_status["DATABASE"] = "DONE"
        self._push_telemetry()
        self.broadcast_state()

    # ------------------------------------------------------------------
    # PHASE 3: Live API Security, RBAC & Negative Probe Matrix
    # ------------------------------------------------------------------
    def _materialize_route_path(self, raw_path: str, bad_id: bool = False) -> str:
        fake_id = "not-a-valid-uuid!!!" if bad_id else str(uuid.uuid4())
        def repl(match: re.Match[str]) -> str:
            pname = match.group(1).lower()
            if "year" in pname:
                return "2026"
            if "month" in pname:
                return "12"
            if "filename" in pname or "file" in pname:
                return "probe.pdf"
            if "date" in pname:
                return "2026-12-23"
            return fake_id
        return re.sub(r"\{([^}]+)\}", repl, raw_path)

    async def phase_api_security_matrix(self) -> None:
        self.current_phase = "API_SECURITY"
        self.phase_status["API_SECURITY"] = "RUNNING"
        self.route_matrix.clear()
        self.emit_log("INFO", "API_SECURITY", "system", "Enumerating FastAPI routes and running live 401/403/422 security probes...")
        self.broadcast_state()

        app = await self._ensure_isolated_app()
        import httpx
        from fastapi.routing import APIRoute
        from app.auth.dependencies import CurrentUser, get_current_user

        routes: list[tuple[str, str, str, APIRoute]] = []
        for r in app.routes:
            if not isinstance(r, APIRoute):
                continue
            mod = classify_route_module(r.path)
            if not mod:
                continue
            methods = sorted(m for m in (r.methods or set()) if m not in ("HEAD", "OPTIONS"))
            for m in methods:
                routes.append((mod, m, r.path, r))

        for ms in self.modules.values():
            ms.routes_total = 0
            ms.routes_protected = 0
            ms.routes_probed = 0
            ms.routes_passed = 0
            ms.routes_failed = 0

        transport = httpx.ASGITransport(app=app)
        unpriv_user = CurrentUser(
            id=uuid.uuid4(),
            username="qa_unprivileged",
            permissions=set(),
            is_super_admin=False,
            display_name="QA Unpriv",
            full_name="QA Unpriv",
        )
        super_user = CurrentUser(
            id=uuid.uuid4(),
            username="qa_superuser",
            permissions={"*"},
            is_super_admin=True,
            display_name="QA Super",
            full_name="QA Super",
        )

        # Public allowlist (intentionally public routes if any)
        public_allow = ("/health", "/public/", "/branding")

        # 1) Anonymous probes across EVERY route in the 4 modules
        async with httpx.AsyncClient(transport=transport, base_url="http://qa-probe") as ac:
            for mod, method, raw_path, _route in routes:
                self.modules[mod].routes_total += 1
                self.modules[mod].routes_probed += 1
                target = self._materialize_route_path(raw_path)
                is_public = any(tok in raw_path.lower() for tok in public_allow)
                t0 = time.perf_counter()
                anon_status = 0
                try:
                    kwargs: dict[str, Any] = {}
                    if method in ("POST", "PUT", "PATCH"):
                        kwargs["json"] = {}
                    resp = await ac.request(method, target, **kwargs)
                    anon_status = resp.status_code
                except Exception as e:
                    anon_status = 599
                    self.emit_log("FAIL", "API_SECURITY", mod, f"EXC {method} {raw_path}: {type(e).__name__}: {e}")
                dt_ms = (time.perf_counter() - t0) * 1000
                self.modules[mod].last_latency_ms = dt_ms
                self.total_http_requests += 1

                protected_ok = is_public or anon_status in (401, 403)
                if protected_ok:
                    self.modules[mod].routes_protected += 1
                    self.modules[mod].routes_passed += 1
                else:
                    self.modules[mod].routes_failed += 1
                    self.total_http_errors += 1
                    sev = "P0" if anon_status in (200, 201, 204) else "P1"
                    self.add_finding(
                        mod,
                        "security",
                        sev,
                        f"Unauthenticated access returned HTTP {anon_status}",
                        f"{method} {raw_path}",
                        f"Anonymous probe to {method} {target} returned HTTP {anon_status} instead of 401/403.",
                        "Add `Depends(get_current_user)` or `Depends(require_any_permission(...))` on the endpoint/router.",
                    )

                self.route_matrix.append({
                    "module": mod,
                    "method": method,
                    "path": raw_path,
                    "anon_status": anon_status,
                    "unpriv_status": None,
                    "malformed_status": None,
                    "latency_ms": round(dt_ms, 2),
                    "ok": protected_ok,
                })
                lvl = "PASS" if protected_ok else "FAIL"
                self.emit_log(lvl, "API_SECURITY", mod, f"ANON {anon_status} {method} {raw_path}", latency_ms=dt_ms)
                if self.modules[mod].routes_probed % 8 == 0:
                    self._push_telemetry(p50=dt_ms, p95=dt_ms, p99=dt_ms)
                    await asyncio.sleep(0.01)

            # 2) Unprivileged user RBAC check (sample up to 60 write/admin routes + GET list endpoints)
            app.dependency_overrides[get_current_user] = lambda: unpriv_user
            try:
                sample_rbac = [r for r in self.route_matrix if r["method"] in ("POST", "PUT", "PATCH", "DELETE") or "approve" in r["path"] or "payroll" in r["path"] or "import" in r["path"] or "distribute" in r["path"] or "settings" in r["path"]]
                for entry in sample_rbac[:120]:
                    target = self._materialize_route_path(entry["path"])
                    t0 = time.perf_counter()
                    try:
                        kwargs = {"json": {}} if entry["method"] in ("POST", "PUT", "PATCH") else {}
                        resp = await ac.request(entry["method"], target, **kwargs)
                        entry["unpriv_status"] = resp.status_code
                        dt_ms = (time.perf_counter() - t0) * 1000
                        self.total_http_requests += 1
                        if resp.status_code in (200, 201, 204):
                            self.emit_log("WARN", "API_SECURITY", entry["module"], f"RBAC REVIEW {resp.status_code} {entry['method']} {entry['path']} (empty-perms user)", latency_ms=dt_ms)
                        elif resp.status_code >= 500:
                            self.total_http_errors += 1
                            entry["ok"] = False
                            self.add_finding(entry["module"], "api", "P1", f"HTTP {resp.status_code} on unprivileged probe", f"{entry['method']} {entry['path']}", "Server crashed with 5xx for authenticated user without permissions.", "Validate permissions & input safely before DB operations.")
                            self.emit_log("FAIL", "API_SECURITY", entry["module"], f"RBAC 5XX {resp.status_code} {entry['method']} {entry['path']}", latency_ms=dt_ms)
                        else:
                            self.emit_log("PASS", "API_SECURITY", entry["module"], f"RBAC {resp.status_code} {entry['method']} {entry['path']}", latency_ms=dt_ms)
                    except Exception as e:
                        entry["unpriv_status"] = 599
                        self.total_http_errors += 1
                        self.emit_log("FAIL", "API_SECURITY", entry["module"], f"RBAC EXC {entry['method']} {entry['path']}: {type(e).__name__}")
                    await asyncio.sleep(0.008)
            finally:
                app.dependency_overrides.pop(get_current_user, None)

            # 3) Malformed UUID / negative boundary probe (superuser)
            app.dependency_overrides[get_current_user] = lambda: super_user
            try:
                id_routes = [r for r in self.route_matrix if "{" in r["path"] and r["method"] == "GET"]
                for entry in id_routes[:80]:
                    target = self._materialize_route_path(entry["path"], bad_id=True)
                    t0 = time.perf_counter()
                    try:
                        resp = await ac.get(target)
                        entry["malformed_status"] = resp.status_code
                        dt_ms = (time.perf_counter() - t0) * 1000
                        self.total_http_requests += 1
                        if resp.status_code >= 500:
                            entry["ok"] = False
                            self.total_http_errors += 1
                            self.add_finding(entry["module"], "api", "P1", f"Unhandled HTTP {resp.status_code} on malformed path param", f"GET {entry['path']}", f"Malformed ID returned {resp.status_code} instead of 400/404/422.", "Validate UUID/path params with typed FastAPI path parameters.")
                            self.emit_log("FAIL", "API_SECURITY", entry["module"], f"BAD_ID {resp.status_code} GET {entry['path']}", latency_ms=dt_ms)
                        else:
                            self.emit_log("PASS", "API_SECURITY", entry["module"], f"BAD_ID {resp.status_code} GET {entry['path']}", latency_ms=dt_ms)
                    except Exception as e:
                        entry["malformed_status"] = 599
                        self.total_http_errors += 1
                        self.emit_log("FAIL", "API_SECURITY", entry["module"], f"BAD_ID EXC GET {entry['path']}: {type(e).__name__}")
                    await asyncio.sleep(0.008)
            finally:
                app.dependency_overrides.pop(get_current_user, None)

        for mod in MODULES:
            ms = self.modules[mod]
            if ms.routes_total > 0:
                auth_ratio = (ms.routes_protected / ms.routes_total) * 100.0
                malformed_5xx = sum(1 for r in self.route_matrix if r["module"] == mod and (r["malformed_status"] or 0) >= 500)
                unpriv_5xx = sum(1 for r in self.route_matrix if r["module"] == mod and (r["unpriv_status"] or 0) >= 500)
                score = max(15.0, round(auth_ratio - (malformed_5xx * 6.0) - (unpriv_5xx * 8.0), 1))
                ms.scores["api_security"] = score
                self.emit_log("INFO", "API_SECURITY", mod, f"API/Security score for {ms.label}: {score}/100 ({ms.routes_protected}/{ms.routes_total} routes auth-guarded, 5xx={malformed_5xx + unpriv_5xx})")

        self.phase_status["API_SECURITY"] = "DONE"
        self._push_telemetry()
        self.broadcast_state()

    # ------------------------------------------------------------------
    # PHASE 4: Backend Subprocess Pytest Suites
    # ------------------------------------------------------------------
    def _discover_backend_tests(self) -> list[tuple[str, Path]]:
        tests_dir = BACKEND_DIR / "tests"
        mapped: list[tuple[str, Path]] = []
        for p in sorted(tests_dir.glob("test_*.py")):
            n = p.name.lower()
            if n.startswith("test_hrms_") or n.startswith("test_attendance_") or n == "test_tracking_and_export_acceptance.py":
                mapped.append(("hrms", p))
            elif n.startswith("test_crm_") or n.startswith("test_leads") or n == "test_follow_ups.py":
                mapped.append(("crm", p))
            elif n.startswith("test_feed"):
                mapped.append(("feed", p))
            elif n.startswith("test_tasks_") or n.startswith("test_task_") or n == "test_perf_tasks_list.py":
                mapped.append(("tasks", p))
        return mapped

    async def phase_backend_tests(self) -> None:
        self.current_phase = "BACKEND_TESTS"
        self.phase_status["BACKEND_TESTS"] = "RUNNING"
        self.emit_log("INFO", "BACKEND_TESTS", "system", "Running real backend pytest suites mapped to HRMS, CRM, Feed, and Enterprise Tasks...")
        self.broadcast_state()

        for ms in self.modules.values():
            ms.be_passed = ms.be_failed = ms.be_skipped = 0
            ms.test_suites = [s for s in ms.test_suites if s.get("kind") != "backend"]

        suites = self._discover_backend_tests()
        env = _force_isolated_env()

        for mod, test_file in suites:
            await self._wait_if_paused()
            if self.stop_requested:
                break
            t0 = time.perf_counter()
            self.emit_log("INFO", "BACKEND_TESTS", mod, f"Executing pytest {test_file.name}...")
            proc = await asyncio.create_subprocess_exec(
                PYTHON_EXE,
                "-m",
                "pytest",
                str(test_file),
                "-v",
                "--tb=no",
                "--no-header",
                "-p",
                "no:cacheprovider",
                cwd=str(BACKEND_DIR),
                env=env,
                stdout=asyncio.subprocess.PIPE,
                stderr=asyncio.subprocess.STDOUT,
            )

            passed = failed = skipped = errored = 0
            assert proc.stdout is not None
            while True:
                raw = await proc.stdout.readline()
                if not raw:
                    break
                line = raw.decode("utf-8", errors="replace").strip()
                if not line:
                    continue
                if " PASSED" in line:
                    passed += 1
                    self.emit_log("PASS", "BACKEND_TESTS", mod, line)
                elif " FAILED" in line:
                    failed += 1
                    self.emit_log("FAIL", "BACKEND_TESTS", mod, line)
                    self.add_finding(mod, "functional", "P1", f"Backend test failed: {test_file.name}", test_file.name, line[:220], "Inspect failing test traceback and fix root cause.")
                elif " ERROR" in line:
                    errored += 1
                    self.emit_log("FAIL", "BACKEND_TESTS", mod, line)
                    self.add_finding(mod, "functional", "P2", f"Backend test error: {test_file.name}", test_file.name, line[:220], "Check fixture/environment requirement (e.g. PG18-only test) or code error.")
                elif " SKIPPED" in line:
                    skipped += 1
                    self.emit_log("WARN", "BACKEND_TESTS", mod, line)

            await proc.wait()
            dt_ms = (time.perf_counter() - t0) * 1000
            ms = self.modules[mod]
            ms.be_passed += passed
            ms.be_failed += (failed + errored)
            ms.be_skipped += skipped
            ms.test_suites.append({
                "kind": "backend",
                "file": test_file.name,
                "passed": passed,
                "failed": failed + errored,
                "skipped": skipped,
                "duration_ms": round(dt_ms, 1),
            })
            self._recompute_functionality_score(mod)
            self._push_telemetry(p50=dt_ms, p95=dt_ms, p99=dt_ms)
            self.broadcast_state()

        self.phase_status["BACKEND_TESTS"] = "DONE"
        self.broadcast_state()

    # ------------------------------------------------------------------
    # PHASE 5: Frontend Vitest + TypeScript Verification
    # ------------------------------------------------------------------
    def _discover_frontend_tests(self) -> list[tuple[str, Path]]:
        mapped: list[tuple[str, Path]] = []
        src = FRONTEND_DIR / "src"
        for p in sorted(src.rglob("*.test.*")):
            if "technicaltasks" in str(p).lower() or "technicaltask" in str(p).lower():
                continue
            mod = classify_module_path(str(p))
            if mod:
                mapped.append((mod, p))
        return mapped

    async def phase_frontend_tests(self) -> None:
        self.current_phase = "FRONTEND_TESTS"
        self.phase_status["FRONTEND_TESTS"] = "RUNNING"
        self.emit_log("INFO", "FRONTEND_TESTS", "system", "Running TypeScript compile check (tsc --noEmit)...")
        self.broadcast_state()

        # 1) tsc --noEmit
        t0 = time.perf_counter()
        npx_cmd = "npx.cmd" if os.name == "nt" else "npx"
        try:
            proc = await asyncio.create_subprocess_exec(
                npx_cmd,
                "tsc",
                "--noEmit",
                cwd=str(FRONTEND_DIR),
                stdout=asyncio.subprocess.PIPE,
                stderr=asyncio.subprocess.STDOUT,
            )
            tsc_errs = 0
            assert proc.stdout is not None
            while True:
                raw = await proc.stdout.readline()
                if not raw:
                    break
                line = raw.decode("utf-8", errors="replace").strip()
                if "error TS" in line:
                    tsc_errs += 1
                    m = classify_module_path(line) or "system"
                    self.emit_log("FAIL", "FRONTEND_TESTS", m, f"TSC: {line}")
                    if m in self.modules:
                        self.add_finding(m, "code_quality", "P1", "TypeScript compilation error", line.split("(")[0], line[:240], "Fix TypeScript type mismatch before production build.")
            await proc.wait()
            tsc_ms = (time.perf_counter() - t0) * 1000
            self.tsc_summary = {"status": "PASS" if proc.returncode == 0 else "FAIL", "errors": tsc_errs, "duration_ms": round(tsc_ms, 1)}
            self.emit_log("PASS" if proc.returncode == 0 else "FAIL", "FRONTEND_TESTS", "system", f"tsc --noEmit completed: {self.tsc_summary['status']} ({tsc_errs} errors)", latency_ms=tsc_ms)
        except Exception as e:
            self.tsc_summary = {"status": "ERROR", "errors": 1, "duration_ms": 0}
            self.emit_log("FAIL", "FRONTEND_TESTS", "system", f"tsc execution failed: {e}")

        # 2) Vitest per module (batch per module for speed & crisp logging)
        for ms in self.modules.values():
            ms.fe_passed = ms.fe_failed = ms.fe_skipped = 0
            ms.test_suites = [s for s in ms.test_suites if s.get("kind") != "frontend"]

        fe_tests = self._discover_frontend_tests()
        by_mod: dict[str, list[str]] = {m: [] for m in MODULES}
        for mod, p in fe_tests:
            by_mod[mod].append(str(p.relative_to(FRONTEND_DIR)).replace("\\", "/"))

        for mod in MODULES:
            await self._wait_if_paused()
            files = by_mod[mod]
            if not files:
                continue
            t0 = time.perf_counter()
            self.emit_log("INFO", "FRONTEND_TESTS", mod, f"Running Vitest ({len(files)} test files) for {MODULE_LABELS[mod]}...")
            try:
                proc = await asyncio.create_subprocess_exec(
                    npx_cmd,
                    "vitest",
                    "run",
                    "--reporter=json",
                    *files,
                    cwd=str(FRONTEND_DIR),
                    stdout=asyncio.subprocess.PIPE,
                    stderr=asyncio.subprocess.PIPE,
                )
                out_bytes, err_bytes = await proc.communicate()
                dt_ms = (time.perf_counter() - t0) * 1000
                text_out = out_bytes.decode("utf-8", errors="replace")
                # Locate JSON payload
                jstart = text_out.find("{")
                if jstart >= 0:
                    data = json.loads(text_out[jstart:])
                    p_cnt = int(data.get("numPassedTests", 0))
                    f_cnt = int(data.get("numFailedTests", 0))
                    s_cnt = int(data.get("numPendingTests", 0))
                    ms = self.modules[mod]
                    ms.fe_passed += p_cnt
                    ms.fe_failed += f_cnt
                    ms.fe_skipped += s_cnt
                    for tr in data.get("testResults", []):
                        fname = Path(tr.get("name", "unknown")).name
                        tp = sum(1 for a in tr.get("assertionResults", []) if a.get("status") == "passed")
                        tf = sum(1 for a in tr.get("assertionResults", []) if a.get("status") == "failed")
                        ts_skip = sum(1 for a in tr.get("assertionResults", []) if a.get("status") in ("pending", "skipped"))
                        ms.test_suites.append({"kind": "frontend", "file": fname, "passed": tp, "failed": tf, "skipped": ts_skip, "duration_ms": round(tr.get("endTime", 0) - tr.get("startTime", 0), 1)})
                        lvl = "FAIL" if tf > 0 else "PASS"
                        self.emit_log(lvl, "FRONTEND_TESTS", mod, f"Vitest {fname}: {tp} passed, {tf} failed, {ts_skip} skipped")
                        if tf > 0:
                            self.add_finding(mod, "functional", "P1", f"Frontend test failed: {fname}", fname, f"{tf} assertion(s) failed in Vitest run.", "Run `npx vitest run` on this file to inspect and fix failing component/contract.")
                else:
                    self.emit_log("WARN", "FRONTEND_TESTS", mod, f"Vitest JSON missing (rc={proc.returncode}): {err_bytes.decode('utf-8', errors='replace')[:180]}")
                self._recompute_functionality_score(mod)
                self._push_telemetry(p50=dt_ms, p95=dt_ms, p99=dt_ms)
                self.broadcast_state()
            except Exception as e:
                self.emit_log("FAIL", "FRONTEND_TESTS", mod, f"Vitest error: {type(e).__name__}: {e}")

        self.phase_status["FRONTEND_TESTS"] = "DONE"
        self.broadcast_state()

    def _recompute_functionality_score(self, mod: str) -> None:
        ms = self.modules[mod]
        total_exec = ms.be_passed + ms.be_failed + ms.fe_passed + ms.fe_failed
        if total_exec > 0:
            passed = ms.be_passed + ms.fe_passed
            ms.scores["functionality"] = round((passed / total_exec) * 100.0, 1)

    # ------------------------------------------------------------------
    # PHASE 6: Real Isolated Concurrency Ramp & Continuous Soak
    # ------------------------------------------------------------------
    def _stress_targets(self) -> list[tuple[str, str, str]]:
        preferred = [
            ("hrms", "GET", "/api/v1/hrms/attendance/today"),
            ("hrms", "GET", "/api/v1/hrms/leave/requests"),
            ("hrms", "GET", "/api/v1/hrms/expenses"),
            ("crm", "GET", "/api/v1/crm/leads"),
            ("crm", "GET", "/api/v1/leads"),
            ("crm", "GET", "/api/v1/follow-ups"),
            ("feed", "GET", "/api/v1/feed/posts"),
            ("feed", "GET", "/api/v1/notifications"),
            ("tasks", "GET", "/api/v1/tasks"),
        ]
        if not self.route_matrix:
            return preferred
        live_gets = {(r["module"], r["path"]) for r in self.route_matrix if r["method"] == "GET" and "{" not in r["path"]}
        targets = [t for t in preferred if (t[0], t[2]) in live_gets]
        for mod in MODULES:
            if not any(t[0] == mod for t in targets):
                cands = [r["path"] for r in self.route_matrix if r["module"] == mod and r["method"] == "GET" and "{" not in r["path"]]
                for c in cands[:2]:
                    targets.append((mod, "GET", c))
        return targets or preferred

    async def _run_burst(self, concurrency: int, requests_per_target: int, mode_label: str) -> dict[str, Any]:
        app = await self._ensure_isolated_app()
        import httpx
        from app.auth.dependencies import CurrentUser, get_current_user

        super_user = CurrentUser(
            id=uuid.uuid4(),
            username="qa_load_runner",
            permissions={"*"},
            is_super_admin=True,
            display_name="QA Load Runner",
            full_name="QA Load Runner",
        )
        targets = self._stress_targets()
        sem = asyncio.Semaphore(concurrency)
        lat_by_mod: dict[str, list[float]] = {m: [] for m in MODULES}
        err_by_mod: dict[str, int] = {m: 0 for m in MODULES}
        all_lats: list[float] = []
        total_err = 0

        transport = httpx.ASGITransport(app=app)
        app.dependency_overrides[get_current_user] = lambda: super_user
        t_start = time.perf_counter()
        try:
            async with httpx.AsyncClient(transport=transport, base_url="http://qa-stress") as ac:
                async def hit(mod: str, method: str, path: str) -> None:
                    nonlocal total_err
                    async with sem:
                        t0 = time.perf_counter()
                        try:
                            resp = await ac.request(method, path)
                            dt = (time.perf_counter() - t0) * 1000
                            lat_by_mod[mod].append(dt)
                            all_lats.append(dt)
                            if resp.status_code >= 500:
                                err_by_mod[mod] += 1
                                total_err += 1
                        except Exception:
                            dt = (time.perf_counter() - t0) * 1000
                            lat_by_mod[mod].append(dt)
                            all_lats.append(dt)
                            err_by_mod[mod] += 1
                            total_err += 1

                coros = [
                    hit(mod, method, path)
                    for _ in range(requests_per_target)
                    for (mod, method, path) in targets
                ]
                await asyncio.gather(*coros)
        finally:
            app.dependency_overrides.pop(get_current_user, None)

        wall_s = max(0.001, time.perf_counter() - t_start)
        total_req = len(all_lats)
        rps = total_req / wall_s
        p50 = percentile(all_lats, 50)
        p95 = percentile(all_lats, 95)
        p99 = percentile(all_lats, 99)
        err_pct = (total_err / total_req * 100.0) if total_req else 0.0

        self.total_http_requests += total_req
        self.total_http_errors += total_err
        self.current_rps = round(rps, 2)
        self.current_p95_ms = p95

        per_mod: dict[str, Any] = {}
        for mod in MODULES:
            ls = lat_by_mod[mod]
            if not ls:
                continue
            ms = self.modules[mod]
            mp50 = percentile(ls, 50)
            mp95 = percentile(ls, 95)
            mp99 = percentile(ls, 99)
            merr = round((err_by_mod[mod] / len(ls)) * 100.0, 2)
            mrps = round(len(ls) / wall_s, 2)
            ms.p50_ms = mp50
            ms.p95_ms = mp95
            ms.p99_ms = mp99
            ms.last_latency_ms = mp95
            ms.rps = mrps
            ms.stress_error_rate = merr

            # Compute honest stress score & verdict
            lat_penalty = 0.0
            if mp95 > 100:
                lat_penalty = min(40.0, (mp95 - 100.0) / 10.0)
            err_penalty = merr * 15.0
            mem_drift = max(0.0, self.heap_mb - self.heap_baseline_mb)
            mem_penalty = 10.0 if mem_drift > 80.0 else (4.0 if mem_drift > 40.0 else 0.0)
            stress_score = max(10.0, round(100.0 - lat_penalty - err_penalty - mem_penalty, 1))
            ms.scores["stress"] = stress_score
            if merr >= 5.0 or mp95 >= 1000:
                ms.stress_verdict = "NOT READY"
            elif merr >= 1.0 or mp95 >= 400:
                ms.stress_verdict = "AT RISK"
            elif mp95 >= 150 or ms.tables_missing_fk_idx > 2:
                ms.stress_verdict = "READY WITH CAVEATS"
            else:
                ms.stress_verdict = "READY"
            per_mod[mod] = {"p50": mp50, "p95": mp95, "p99": mp99, "err_pct": merr, "rps": mrps}

        self._push_telemetry(rps=rps, p50=p50, p95=p95, p99=p99, err_pct=err_pct)
        row = {
            "ts": ts_ms_ist(),
            "mode": mode_label,
            "concurrency": concurrency,
            "requests": total_req,
            "rps": round(rps, 2),
            "p50_ms": p50,
            "p95_ms": p95,
            "p99_ms": p99,
            "max_ms": round(max(all_lats), 2) if all_lats else 0.0,
            "err_pct": round(err_pct, 2),
            "heap_mb": self.heap_mb,
            "per_module": per_mod,
        }
        return row

    async def phase_stress_ramp_initial(self) -> None:
        self.stress_ramp.clear()
        self.emit_log("INFO", "STRESS_ENDURANCE", "system", "Launching concurrency ramp sweep: C=1 -> C=5 -> C=10 -> C=25 -> C=50 (isolated ASGI+SQLite)...")
        for c, rpt in [(1, 2), (5, 3), (10, 4), (25, 5), (50, 6)]:
            await self._wait_if_paused()
            if self.stop_requested:
                return
            row = await self._run_burst(c, rpt, f"RAMP-C{c}")
            self.stress_ramp.append(row)
            lvl = "FAIL" if row["err_pct"] >= 5 else ("WARN" if row["err_pct"] > 0 or row["p95_ms"] > 250 else "PERF")
            self.emit_log(
                lvl,
                "STRESS_ENDURANCE",
                "system",
                f"RAMP C={c:2d} | {row['requests']} reqs | {row['rps']:.1f} RPS | p50={row['p50_ms']}ms p95={row['p95_ms']}ms p99={row['p99_ms']}ms | err={row['err_pct']}% | heap={row['heap_mb']}MB",
                latency_ms=row["p95_ms"],
            )
            self.broadcast_state()
            await asyncio.sleep(0.4)

    async def run_soak_epoch(self) -> None:
        self.soak_epoch += 1
        c_cycle = (5, 10, 20, 30, 15, 25)[(self.soak_epoch - 1) % 6]
        row = await self._run_burst(c_cycle, 2, f"SOAK-{self.soak_epoch}")
        self.soak_history.append(row)
        if self.soak_epoch % 10 == 0:
            gc.collect()
        self._sample_memory()
        lvl = "FAIL" if row["err_pct"] >= 5 else ("WARN" if row["err_pct"] > 0 or row["p95_ms"] > 300 else "PERF")
        self.emit_log(
            lvl,
            "STRESS_ENDURANCE",
            "system",
            f"SOAK #{self.soak_epoch} (C={c_cycle}) | {row['rps']:.1f} RPS | p50={row['p50_ms']}ms p95={row['p95_ms']}ms p99={row['p99_ms']}ms | err={row['err_pct']}% | heap={self.heap_mb}MB (peak {self.heap_peak_mb}MB)",
            latency_ms=row["p95_ms"],
        )
        # Emit per-module granular line for real observability
        for mod, pm in row["per_module"].items():
            self.emit_log(
                "PASS" if pm["err_pct"] == 0 else "WARN",
                "STRESS_ENDURANCE",
                mod,
                f"Soak #{self.soak_epoch} {MODULE_LABELS[mod]}: p50={pm['p50']}ms p95={pm['p95']}ms p99={pm['p99']}ms rps={pm['rps']} err={pm['err_pct']}%",
                latency_ms=pm["p95"],
            )
        # Gentle real pacing (~1.5s) to stay sustainable for 7+ hours without CPU/disk saturation
        await asyncio.sleep(1.5)

    # ------------------------------------------------------------------
    # Single Consolidated Master Markdown Report Generator
    # ------------------------------------------------------------------
    def render_markdown_report(self, final: bool = False) -> str:
        snap = self.get_snapshot(include_logs=False)
        meta = snap["meta"]
        summ = snap["summary"]
        sev = summ["findings_by_sev"]
        status_label = "FINAL LOCKED REPORT" if final else f"LIVE SNAPSHOT (Soak Epoch #{self.soak_epoch})"

        lines: list[str] = [
            "# Inhyma ERP — Four-Module Master QA, Security, Code Quality, DB & Stress Report",
            "",
            f"> **Status:** {status_label}  ",
            f"> **Generated:** {now_ist().strftime('%Y-%m-%d %H:%M:%S IST')}  ",
            f"> **Mission Window:** {self.started_at.strftime('%Y-%m-%d %H:%M IST')} → {self.deadline_at.strftime('%Y-%m-%d %H:%M IST')}  ",
            f"> **Isolation Mode:** `{meta['isolation_mode']}` (no production/Supabase DB touched)  ",
            f"> **Composite Production Score:** **{summ['system_score']}/100 ({summ['system_grade']})**",
            "",
            "---",
            "",
            "## 1. Executive Production-Readiness Scorecard",
            "",
            "| Module | Functionality | API & Security | Code Quality | Database | Stress Load | Overall | Grade | Stress Verdict | Status |",
            "|--------|--------------|----------------|--------------|----------|-------------|---------|-------|----------------|--------|",
        ]
        for mod in MODULES:
            m = snap["modules"][mod]
            sc = m["scores"]
            lines.append(
                f"| **{m['label']}** | {sc['functionality']:.1f} | {sc['api_security']:.1f} | {sc['code_quality']:.1f} | {sc['database']:.1f} | {sc['stress']:.1f} | **{m['overall']:.1f}** | {m['grade']} | {m['stress_verdict']} | **{m['status']}** |"
            )

        lines += [
            "",
            "### Telemetry Totals",
            f"- **Automated Tests Executed:** `{summ['tests_passed'] + summ['tests_failed'] + summ['tests_skipped']}` (`{summ['tests_passed']}` passed, `{summ['tests_failed']}` failed, `{summ['tests_skipped']}` skipped)",
            f"- **TypeScript (`tsc --noEmit`):** `{summ['tsc']['status']}` (`{summ['tsc']['errors']}` errors, `{summ['tsc']['duration_ms']} ms`)",
            f"- **Routes Discovered & Probed:** `{summ['routes_probed']}` / `{summ['routes_total']}`",
            f"- **Database Tables Inspected:** `{summ['tables_total']}`",
            f"- **Total HTTP Probes + Stress Requests:** `{meta['total_http_requests']}` (`{meta['total_http_errors']}` errors)",
            f"- **Findings Register:** `{summ['findings_total']}` total (`P0`: {sev['P0']}, `P1`: {sev['P1']}, `P2`: {sev['P2']}, `P3`: {sev['P3']}, `P4`: {sev['P4']})",
            f"- **Python Heap Memory (`tracemalloc`):** baseline `{meta['heap_baseline_mb']} MB` → current `{meta['heap_mb']} MB` (peak `{meta['heap_peak_mb']} MB`)",
            "",
            "> **Methodology Honesty Note:** In-process ASGI + SQLite load testing accurately measures FastAPI routing, Auth/RBAC middleware, Pydantic validation, SQLAlchemy ORM overhead, and memory drift. **It does NOT replace staging PostgreSQL 18 multi-worker concurrency tests** (connection pooler contention, row-lock races, TLS/network latency, real GPS hardware accuracy).",
            "",
            "---",
            "",
            "## 2. Will It Handle Production Load? — Stress Ramp Benchmark",
            "",
            "| Stage | Concurrency | Requests | RPS | p50 (ms) | p95 (ms) | p99 (ms) | Max (ms) | Error % | Heap (MB) |",
            "|-------|-------------|----------|-----|----------|----------|----------|----------|---------|-----------|",
        ]
        for r in self.stress_ramp:
            lines.append(
                f"| {r['mode']} | C={r['concurrency']} | {r['requests']} | {r['rps']} | {r['p50_ms']} | {r['p95_ms']} | {r['p99_ms']} | {r['max_ms']} | {r['err_pct']}% | {r['heap_mb']} |"
            )

        if self.soak_history:
            s_rps = [x["rps"] for x in self.soak_history]
            s_p95 = [x["p95_ms"] for x in self.soak_history]
            s_err = [x["err_pct"] for x in self.soak_history]
            lines += [
                "",
                "### Endurance Soak Summary",
                f"- **Epochs Completed:** `{len(self.soak_history)}`",
                f"- **Sustained RPS:** avg `{round(statistics.mean(s_rps), 2)}`, min `{round(min(s_rps), 2)}`, max `{round(max(s_rps), 2)}`",
                f"- **p95 Latency (ms):** avg `{round(statistics.mean(s_p95), 2)}`, max `{round(max(s_p95), 2)}`",
                f"- **Max Error Rate:** `{round(max(s_err), 2)}%`",
            ]

        lines += [
            "",
            "---",
            "",
            "## 3. Database Schema & Query Plan Audit",
            "",
            "| Module | Table | Cols | FKs | Indexes | Missing FK Indexes | Float Money Cols | Soft Delete | Version |",
            "|--------|-------|------|-----|---------|--------------------|------------------|-------------|---------|",
        ]
        for t in self.db_tables:
            lines.append(
                f"| {MODULE_LABELS[t['module']]} | `{t['table']}` | {t['columns']} | {t['fks']} | {t['indexes']} | {', '.join(t['missing_fk_idx']) or '—'} | {', '.join(t['float_money_cols']) or '—'} | {'Yes' if t['has_deleted_at'] else 'No'} | {'Yes' if t['has_version'] else 'No'} |"
            )

        if self.query_plans:
            lines += ["", "### SQLite `EXPLAIN QUERY PLAN` Sample", "| Module | Scan Type | Query | Plan |", "|--------|-----------|-------|------|"]
            for q in self.query_plans:
                st = "FULL SCAN" if q["full_scan"] else "INDEXED"
                lines.append(f"| {MODULE_LABELS[q['module']]} | **{st}** | `{q['sql']}` | `{q['plan'][:120]}` |")

        lines += [
            "",
            "---",
            "",
            "## 4. Module-Wise Detailed Test & Route Summary",
            "",
        ]
        for mod in MODULES:
            m = snap["modules"][mod]
            lines += [
                f"### 4.{MODULES.index(mod) + 1} {m['label']}",
                f"- **Files Scanned:** `{m['py_files']}` Python, `{m['ts_files']}` TS/TSX (`{m['loc']}` total LOC)",
                f"- **Routes:** `{m['routes_protected']}/{m['routes_total']}` auth-guarded (`{m['routes_failed']}` probe failures)",
                f"- **Backend Pytest:** `{m['be_passed']}` passed, `{m['be_failed']}` failed, `{m['be_skipped']}` skipped",
                f"- **Frontend Vitest:** `{m['fe_passed']}` passed, `{m['fe_failed']}` failed, `{m['fe_skipped']}` skipped",
                f"- **Stress Stats:** RPS `{m['rps']}`, p50 `{m['p50_ms']}ms`, p95 `{m['p95_ms']}ms`, p99 `{m['p99_ms']}ms`, error `{m['stress_error_rate']}%` → **{m['stress_verdict']}**",
                "",
            ]
            if m["test_suites"]:
                lines += ["| Kind | Suite | Passed | Failed | Skipped | Duration (ms) |", "|------|-------|--------|--------|---------|---------------|"]
                for s in m["test_suites"]:
                    lines.append(f"| {s['kind']} | `{s['file']}` | {s['passed']} | {s['failed']} | {s['skipped']} | {s['duration_ms']} |")
                lines.append("")

        lines += [
            "---",
            "",
            "## 5. Discovered Bugs, Security Risks & Remediation Register",
            "",
            "| ID | Severity | Module | Category | Title | Location | Remediation |",
            "|----|----------|--------|----------|-------|----------|-------------|",
        ]
        sev_order = {"P0": 0, "P1": 1, "P2": 2, "P3": 3, "P4": 4}
        ordered = sorted(self.findings, key=lambda f: (sev_order.get(f["severity"], 9), f["module"], f["id"]))
        for f in ordered[:250]:
            title = f["title"].replace("|", "\\|")
            loc = f["location"].replace("|", "\\|")
            rem = f["remediation"].replace("|", "\\|")
            lines.append(f"| `{f['id']}` | **{f['severity']}** | {MODULE_LABELS.get(f['module'], f['module'])} | {f['category']} | {title} | `{loc}` | {rem} |")
        if len(ordered) > 250:
            lines.append(f"\n*Showing top 250 of {len(ordered)} total findings. Full JSON export available via dashboard API `/api/details/findings`.*")

        lines += [
            "",
            "---",
            "",
            "## 6. Code Quality Hotspots",
            "",
            "| Module | Severity | Metric | Value | File |",
            "|--------|----------|--------|-------|------|",
        ]
        for h in self.code_hotspots[:40]:
            lines.append(f"| {MODULE_LABELS[h['module']]} | {h['severity']} | `{h['metric']}` | {h['value']} | `{h['file']}` |")

        lines += ["", "---", f"*Report generated automatically by Inhyma QA Command Engine (`qa_dashboard/engine.py`).*"]
        return "\n".join(lines) + "\n"

    def write_consolidated_report(self, final: bool = False) -> Path:
        md = self.render_markdown_report(final=final)
        REPORT_PATH.write_text(md, encoding="utf-8")
        try:
            STATE_SNAPSHOT_PATH.write_text(json.dumps(self.get_snapshot(include_logs=False), ensure_ascii=False, indent=2), encoding="utf-8")
        except Exception:
            pass
        self.emit_log("INFO", self.current_phase, "system", f"Consolidated report updated: {REPORT_PATH.name} ({len(md)} bytes)")
        return REPORT_PATH
