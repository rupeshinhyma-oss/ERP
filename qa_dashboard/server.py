"""
Inhyma ERP — Dapper Four-Module QA Command Center Server.

Runs on http://127.0.0.1:8799 with zero external dependencies beyond FastAPI + Uvicorn
(already installed in Inhyma_ERP/backend/.venv).

Endpoints:
  GET  /                         -> Mission-Control Obsidian Dashboard UI
  GET  /api/snapshot             -> Full live metrics & module state
  GET  /api/stream               -> Server-Sent Events (SSE) real-time ms-log + state stream
  GET  /api/details/routes       -> Complete API & Security Probe Matrix
  GET  /api/details/db           -> Database Schema & Query Plan Audit
  GET  /api/details/findings     -> Full Bug, Security & Code-Quality Register
  GET  /api/details/hotspots     -> Code Complexity & Size Hotspots
  GET  /api/details/stress       -> Concurrency Ramp & Soak History
  GET  /api/report               -> Live single consolidated Markdown report text
  GET  /api/report/download      -> Download INHYMA_FOUR_MODULE_MASTER_QA_REPORT.md
  POST /api/control/{action}     -> pause | resume | full_sweep | stress_ramp | export_report
"""

from __future__ import annotations

import asyncio
import json
import sys
from contextlib import asynccontextmanager
from pathlib import Path
from typing import AsyncGenerator

sys.path.insert(0, str(Path(__file__).resolve().parent))
from fastapi import FastAPI, HTTPException
from fastapi.responses import FileResponse, HTMLResponse, JSONResponse, PlainTextResponse, StreamingResponse
from fastapi.staticfiles import StaticFiles

from engine import QADashboardEngine, REPORT_PATH

STATIC_DIR = Path(__file__).resolve().parent / "static"
engine = QADashboardEngine()


@asynccontextmanager
async def lifespan(_app: FastAPI) -> AsyncGenerator[None, None]:
    engine.start()
    yield
    engine.stop_requested = True


app = FastAPI(title="Inhyma ERP — Four-Module QA Command Center", lifespan=lifespan)
app.mount("/static", StaticFiles(directory=str(STATIC_DIR)), name="static")


@app.get("/", response_class=HTMLResponse)
async def index() -> FileResponse:
    return FileResponse(STATIC_DIR / "index.html")


@app.get("/api/health")
async def health() -> dict:
    return {"ok": True, "phase": engine.current_phase, "events": engine.events_emitted}


@app.get("/api/snapshot")
async def snapshot() -> JSONResponse:
    return JSONResponse(engine.get_snapshot(include_logs=True))


@app.get("/api/details/routes")
async def details_routes() -> JSONResponse:
    return JSONResponse({"items": engine.route_matrix})


@app.get("/api/details/db")
async def details_db() -> JSONResponse:
    return JSONResponse({"tables": engine.db_tables, "query_plans": engine.query_plans})


@app.get("/api/details/findings")
async def details_findings() -> JSONResponse:
    return JSONResponse({"items": engine.findings})


@app.get("/api/details/hotspots")
async def details_hotspots() -> JSONResponse:
    return JSONResponse({"items": engine.code_hotspots})


@app.get("/api/details/stress")
async def details_stress() -> JSONResponse:
    return JSONResponse({"ramp": engine.stress_ramp, "soak": engine.soak_history})


@app.get("/api/report", response_class=PlainTextResponse)
async def get_report() -> PlainTextResponse:
    md = engine.render_markdown_report(final=engine.completed)
    return PlainTextResponse(md, media_type="text/markdown; charset=utf-8")


@app.get("/api/report/download")
async def download_report() -> FileResponse:
    path = engine.write_consolidated_report(final=engine.completed)
    return FileResponse(path, filename=REPORT_PATH.name, media_type="text/markdown; charset=utf-8")


@app.post("/api/control/{action}")
async def control(action: str) -> dict:
    if action == "pause":
        engine.pause()
    elif action == "resume":
        engine.resume()
    elif action in ("full_sweep", "stress_ramp", "export_report"):
        engine.trigger(action)
    else:
        raise HTTPException(status_code=400, detail=f"Unknown control action: {action}")
    return {"ok": True, "action": action, "paused": engine.paused}


@app.get("/api/stream")
async def stream() -> StreamingResponse:
    queue: asyncio.Queue[dict] = asyncio.Queue(maxsize=400)
    engine.subscribers.add(queue)

    async def event_gen() -> AsyncGenerator[str, None]:
        try:
            # Send initial state snapshot
            init = {"type": "state", "data": engine.get_snapshot(include_logs=False)}
            yield f"data: {json.dumps(init, ensure_ascii=False)}\n\n"
            while True:
                try:
                    item = await asyncio.wait_for(queue.get(), timeout=1.0)
                    yield f"data: {json.dumps(item, ensure_ascii=False)}\n\n"
                except asyncio.TimeoutError:
                    # Lightweight heartbeat with real ms timestamp & memory/EPS
                    hb = {
                        "type": "heartbeat",
                        "data": {
                            "now_ms": engine.get_snapshot(include_logs=False)["meta"]["now_ms"],
                            "eps": engine.get_snapshot(include_logs=False)["meta"]["events_per_sec"],
                            "events_emitted": engine.events_emitted,
                            "heap_mb": engine.heap_mb,
                            "phase": engine.current_phase,
                            "progress_pct": engine.get_snapshot(include_logs=False)["meta"]["progress_pct"],
                            "remaining_s": engine.get_snapshot(include_logs=False)["meta"]["remaining_s"],
                        },
                    }
                    yield f"data: {json.dumps(hb, ensure_ascii=False)}\n\n"
        except asyncio.CancelledError:
            pass
        finally:
            engine.subscribers.discard(queue)

    return StreamingResponse(
        event_gen(),
        media_type="text/event-stream",
        headers={
            "Cache-Control": "no-cache",
            "Connection": "keep-alive",
            "X-Accel-Buffering": "no",
        },
    )


if __name__ == "__main__":
    import uvicorn
    uvicorn.run(app, host="127.0.0.1", port=8799, log_level="warning")
