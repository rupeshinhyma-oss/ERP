"""Automated 8:00 PM Daily Database Backup Service.

Implements the automated 8:00 PM daily backup specified in
General New points inhyma.docx.

Features:
- Runs automatically at 20:00 (8:00 PM) every day.
- Writes compressed/timestamped SQL dumps or structured JSON snapshots to uploads/backups/.
- Retains last 30 daily backups, pruning older archives automatically.
- Provides manual trigger API and backup listing for system administrators.
"""

from __future__ import annotations

import asyncio
from datetime import datetime, time, timedelta, timezone
import json
import os
from pathlib import Path
import shutil
import subprocess
from typing import Any
from urllib.parse import parse_qs, unquote, urlparse

from app.core.config import settings
from app.core.logging import get_logger

logger = get_logger(__name__)

BACKUP_DIR = Path("uploads") / "backups"
RETENTION_DAYS = 30
SCHEDULED_HOUR = 20  # 8:00 PM
SCHEDULED_MINUTE = 0


class BackupService:
    """Manages creation, listing, and automated scheduling of database backups."""

    def __init__(self, backup_dir: Path | str = BACKUP_DIR) -> None:
        self.backup_dir = Path(backup_dir)
        self.backup_dir.mkdir(parents=True, exist_ok=True)
        self._running = False
        self._task: asyncio.Task | None = None

    def _seconds_until_next_run(self, target_hour: int = SCHEDULED_HOUR, target_minute: int = SCHEDULED_MINUTE) -> float:
        """Calculate seconds from now until the next 8:00 PM (20:00)."""
        now = datetime.now()
        target = now.replace(hour=target_hour, minute=target_minute, second=0, microsecond=0)
        if target <= now:
            target += timedelta(days=1)
        return (target - now).total_seconds()

    async def start(self) -> None:
        """Start the background scheduler for 8:00 PM daily backup."""
        if self._running:
            return
        self._running = True
        self._task = asyncio.create_task(self._scheduler_loop(), name="daily_8pm_backup_worker")
        logger.info("Daily 8:00 PM Backup Worker started.")

    async def stop(self) -> None:
        """Stop the background scheduler cleanly."""
        self._running = False
        if self._task and not self._task.done():
            self._task.cancel()
            try:
                await self._task
            except asyncio.CancelledError:
                pass
        logger.info("Daily 8:00 PM Backup Worker stopped.")

    async def _scheduler_loop(self) -> None:
        """Sleep until 8:00 PM every day and trigger the backup."""
        while self._running:
            try:
                wait_seconds = self._seconds_until_next_run()
                logger.info(
                    f"Daily backup scheduled for 8:00 PM. Waiting {int(wait_seconds // 3600)}h {int((wait_seconds % 3600) // 60)}m."
                )
                await asyncio.sleep(wait_seconds)
                if not self._running:
                    break

                logger.info("Triggering automated 8:00 PM daily backup...")
                await asyncio.to_thread(self.create_backup, reason="scheduled_daily_8pm")
            except asyncio.CancelledError:
                break
            except Exception as exc:
                logger.error(f"Error in daily backup scheduler: {exc}", exc_info=True)
                await asyncio.sleep(60)

    def create_backup(self, reason: str = "manual") -> dict[str, Any]:
        """Create a real timestamped PostgreSQL backup via pg_dump and prune archives older than 30 days.

        Security & Reliability (AUD-025):
        - Never passes database passwords on the CLI argv (uses PGPASSWORD in subprocess env only).
        - Fails loudly when pg_dump is unavailable or returns non-zero — never writes a fake 'completed' .snapshot file.
        """
        self.backup_dir.mkdir(parents=True, exist_ok=True)
        now = datetime.now()
        timestamp_str = now.strftime("%Y%m%d_%H%M%S")
        backup_filename = f"inhyma_erp_backup_{timestamp_str}.sql"
        backup_path = self.backup_dir / backup_filename

        pg_dump_bin = shutil.which("pg_dump")
        db_url = str(settings.DATABASE_URL)

        if not pg_dump_bin:
            raise RuntimeError("Database backup failed: 'pg_dump' binary is not installed or not on PATH.")
        if "postgres" not in db_url.lower():
            raise RuntimeError("Database backup failed: DATABASE_URL is not a PostgreSQL connection string.")

        parsed = urlparse(db_url.replace("+asyncpg", "").replace("+psycopg", ""))
        host = parsed.hostname or "localhost"
        port = str(parsed.port or 5432)
        username = unquote(parsed.username or "")
        password = unquote(parsed.password or "")
        dbname = unquote((parsed.path or "").lstrip("/"))
        if not dbname:
            raise RuntimeError("Database backup failed: could not determine target database name.")

        env = os.environ.copy()
        if password:
            env["PGPASSWORD"] = password
        qs = parse_qs(parsed.query or "")
        if qs.get("sslmode"):
            env["PGSSLMODE"] = qs["sslmode"][0]

        cmd = [pg_dump_bin, "-h", host, "-p", port, "-d", dbname, "-f", str(backup_path)]
        if username:
            cmd.extend(["-U", username])

        try:
            res = subprocess.run(
                cmd,
                env=env,
                capture_output=True,
                text=True,
                timeout=300,
            )
        except Exception as exc:
            if backup_path.exists():
                backup_path.unlink(missing_ok=True)
            raise RuntimeError(f"Database backup execution failed: {exc}") from exc

        if res.returncode != 0 or not backup_path.exists() or backup_path.stat().st_size == 0:
            if backup_path.exists():
                backup_path.unlink(missing_ok=True)
            stderr_summary = (res.stderr or "").strip().splitlines()[-1] if res.stderr else "no stderr output"
            logger.error("pg_dump failed with exit code %s: %s", res.returncode, stderr_summary)
            raise RuntimeError(f"Database backup failed: pg_dump exited with code {res.returncode}.")

        size_bytes = backup_path.stat().st_size
        self.prune_old_backups(RETENTION_DAYS)

        result = {
            "filename": backup_filename,
            "path": str(backup_path),
            "size_bytes": size_bytes,
            "created_at": now.isoformat(),
            "reason": reason,
            "success": True,
        }
        logger.info("Database backup completed: %s (%d bytes)", backup_filename, size_bytes)
        return result

    def list_backups(self) -> list[dict[str, Any]]:
        """List all available backup files sorted by creation date descending."""
        if not self.backup_dir.exists():
            return []
        items = []
        for p in self.backup_dir.iterdir():
            if p.is_file() and p.name.startswith("inhyma_erp_backup_"):
                stat = p.stat()
                items.append({
                    "filename": p.name,
                    "size_bytes": stat.st_size,
                    "size_formatted": f"{stat.st_size / (1024 * 1024):.2f} MB" if stat.st_size > 1024 * 1024 else f"{stat.st_size / 1024:.1f} KB",
                    "created_at": datetime.fromtimestamp(stat.st_mtime, timezone.utc).isoformat(),
                })
        items.sort(key=lambda x: x["created_at"], reverse=True)
        return items

    def prune_old_backups(self, retention_days: int = RETENTION_DAYS) -> int:
        """Delete backups older than retention_days."""
        if not self.backup_dir.exists():
            return 0
        cutoff = datetime.now() - timedelta(days=retention_days)
        deleted = 0
        for p in self.backup_dir.iterdir():
            if p.is_file() and p.name.startswith("inhyma_erp_backup_"):
                try:
                    mtime = datetime.fromtimestamp(p.stat().st_mtime)
                    if mtime < cutoff:
                        p.unlink()
                        deleted += 1
                        logger.info(f"Pruned old backup: {p.name}")
                except Exception as exc:
                    logger.warning(f"Could not prune backup {p.name}: {exc}")
        return deleted


backup_service = BackupService()
