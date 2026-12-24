/* INHYMA Four-Module Mission Control — Real-time SSE UI */
(() => {
  const PHASES = [
    { key: "CODE_QUALITY", label: "Code Quality" },
    { key: "DATABASE", label: "DB Integrity" },
    { key: "API_SECURITY", label: "API & RBAC" },
    { key: "BACKEND_TESTS", label: "Backend Pytest" },
    { key: "FRONTEND_TESTS", label: "Frontend Vitest" },
    { key: "STRESS_ENDURANCE", label: "Stress & Soak" },
  ];
  const MOD_COLORS = {
    hrms: "#10b981",
    crm: "#22d3ee",
    feed: "#8b5cf6",
    tasks: "#f59e0b",
  };
  const MAX_DOM_LOGS = 600;

  let latestState = null;
  let allLogs = [];
  let autoScroll = true;
  let uiPaused = false;

  const $ = (id) => document.getElementById(id);

  // Build radial hour ticks on orbital arc
  (function buildTicks() {
    const g = $("arcTicks");
    if (!g) return;
    const cx = 130, cy = 110, r1 = 110, r2 = 117;
    for (let i = 0; i <= 24; i++) {
      const ang = Math.PI - (i / 24) * Math.PI;
      const major = i % 6 === 0;
      const x1 = cx + Math.cos(ang) * r1;
      const y1 = cy - Math.sin(ang) * r1;
      const x2 = cx + Math.cos(ang) * (major ? r2 + 3 : r2);
      const y2 = cy - Math.sin(ang) * (major ? r2 + 3 : r2);
      const line = document.createElementNS("http://www.w3.org/2000/svg", "line");
      line.setAttribute("x1", x1.toFixed(1));
      line.setAttribute("y1", y1.toFixed(1));
      line.setAttribute("x2", x2.toFixed(1));
      line.setAttribute("y2", y2.toFixed(1));
      line.setAttribute("stroke", major ? "rgba(34,211,238,0.55)" : "rgba(148,163,184,0.25)");
      line.setAttribute("stroke-width", major ? "1.6" : "1");
      g.appendChild(line);
    }
  })();

  // Millisecond IST live clock (wall-clock synchronized)
  function tickClock() {
    const d = new Date();
    // Format IST (+05:30)
    const utcMs = d.getTime() + d.getTimezoneOffset() * 60000;
    const ist = new Date(utcMs + 330 * 60000);
    const pad = (n, l = 2) => String(n).padStart(l, "0");
    $("msClock").textContent =
      `${pad(ist.getHours())}:${pad(ist.getMinutes())}:${pad(ist.getSeconds())}.${pad(ist.getMilliseconds(), 3)} IST`;
  }
  setInterval(tickClock, 47);

  function fmtEta(sec) {
    if (sec <= 0) return "complete";
    const h = Math.floor(sec / 3600);
    const m = Math.floor((sec % 3600) / 60);
    const s = Math.floor(sec % 60);
    return `${h}h ${m}m ${s}s left`;
  }

  function statusCls(str) {
    return "st-" + String(str || "PENDING").replace(/[^A-Za-z0-9]+/g, "_");
  }

  function esc(s) {
    return String(s ?? "").replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
  }

  function updateArc(meta) {
    const pct = Math.max(0, Math.min(100, meta.progress_pct || 0));
    const len = 320.44;
    $("arcProgress").setAttribute("stroke-dashoffset", (len * (1 - pct / 100)).toFixed(2));
    const ang = Math.PI - (pct / 100) * Math.PI;
    const cx = 130 + Math.cos(ang) * 102;
    const cy = 110 - Math.sin(ang) * 102;
    $("arcHead").setAttribute("cx", cx.toFixed(1));
    $("arcHead").setAttribute("cy", cy.toFixed(1));
    $("arcPct").textContent = `${pct.toFixed(1)}%`;
    $("deadlineLbl").textContent = meta.deadline_label || "18:45 IST";
    $("soakEpoch").textContent = `#${meta.soak_epoch || 0}`;
    $("horizonEta").textContent = fmtEta(meta.remaining_s || 0);
  }

  function renderPipeline(statusMap, cur) {
    const html = PHASES.map((p) => {
      const st = statusMap[p.key] || "PENDING";
      return `<div class="pipe-node ${st}"><span class="pipe-dot"></span><div><div class="pipe-name">${p.label}</div><div class="pipe-state">${st === "RUNNING" || cur === p.key ? "ACTIVE" : st}</div></div></div>`;
    }).join("");
    $("phasePipeline").innerHTML = html;
  }

  function scoreColor(v) {
    if (v >= 85) return "#10b981";
    if (v >= 72) return "#22d3ee";
    if (v >= 55) return "#f59e0b";
    return "#f43f5e";
  }

  function renderModules(modules) {
    const keys = ["hrms", "crm", "feed", "tasks"];
    $("moduleGrid").innerHTML = keys
      .map((k) => {
        const m = modules[k];
        if (!m) return "";
        const ov = m.overall || 0;
        const col = scoreColor(ov);
        const circ = 2 * Math.PI * 25;
        const dashOff = circ * (1 - ov / 100);
        const dims = [
          ["Func", m.scores.functionality],
          ["API/Sec", m.scores.api_security],
          ["Quality", m.scores.code_quality],
          ["Database", m.scores.database],
          ["Stress", m.scores.stress],
        ];
        const sev = m.findings_by_sev || {};
        return `
          <div class="mod-card" data-mod="${k}">
            <div class="mod-top">
              <div>
                <div class="mod-title">${esc(m.label)}</div>
                <span class="mod-status ${statusCls(m.status)}">${esc(m.status)}</span>
              </div>
              <div class="ring-wrap">
                <svg width="62" height="62" viewBox="0 0 62 62">
                  <circle cx="31" cy="31" r="25" fill="none" stroke="rgba(148,163,184,0.14)" stroke-width="5" />
                  <circle cx="31" cy="31" r="25" fill="none" stroke="${col}" stroke-width="5" stroke-linecap="round"
                    stroke-dasharray="${circ.toFixed(1)}" stroke-dashoffset="${dashOff.toFixed(1)}" />
                </svg>
                <div class="ring-txt" style="color:${col}">${ov > 0 ? ov.toFixed(0) : "—"}</div>
              </div>
            </div>
            <div class="dim-bars">
              ${dims.map(([lbl, val]) => `
                <div class="dim-row">
                  <span>${lbl}</span>
                  <div class="bar-bg"><div class="bar-fg" style="width:${Math.max(0, Math.min(100, val || 0))}%;background:${scoreColor(val || 0)}"></div></div>
                  <span style="text-align:right;color:#cbd5e1">${val > 0 ? val.toFixed(0) : "·"}</span>
                </div>`).join("")}
            </div>
            <div class="mod-foot">
              <span><strong>${m.tests_passed}</strong>P / <strong style="color:${m.tests_failed ? "#fb7185" : "#cbd5e1"}">${m.tests_failed}</strong>F</span>
              <span>${m.routes_protected}/${m.routes_total} routes</span>
              <span>P0:${sev.P0 || 0} P1:${sev.P1 || 0}</span>
            </div>
          </div>`;
      })
      .join("");

    document.querySelectorAll(".mod-card").forEach((el) => {
      el.addEventListener("click", () => openModuleDrawer(el.dataset.mod));
    });
  }

  function renderVerdicts(modules) {
    $("verdictStack").innerHTML = ["hrms", "crm", "feed", "tasks"]
      .map((k) => {
        const m = modules[k];
        if (!m) return "";
        return `
          <div class="verdict-item">
            <div>
              <div class="vn" style="color:${MOD_COLORS[k]}">${esc(m.label)}</div>
              <div class="vm">p50 ${m.p50_ms}ms &middot; p95 ${m.p95_ms}ms &middot; ${m.rps} RPS &middot; err ${m.stress_error_rate}%</div>
            </div>
            <span class="mod-status ${statusCls(m.stress_verdict)}">${esc(m.stress_verdict)}</span>
          </div>`;
      })
      .join("");
  }

  function drawRadar(modules) {
    const svg = $("radarSvg");
    if (!svg) return;
    const cx = 160, cy = 132, R = 86;
    const axes = ["functionality", "api_security", "code_quality", "database", "stress"];
    const labels = ["Func", "API/Sec", "Quality", "DB", "Stress"];
    let out = "";
    // Rings
    for (const lvl of [0.25, 0.5, 0.75, 1]) {
      const pts = axes.map((_, i) => {
        const a = -Math.PI / 2 + (i * 2 * Math.PI) / axes.length;
        return `${(cx + Math.cos(a) * R * lvl).toFixed(1)},${(cy + Math.sin(a) * R * lvl).toFixed(1)}`;
      }).join(" ");
      out += `<polygon points="${pts}" fill="none" stroke="rgba(148,163,184,0.16)" stroke-width="1"/>`;
    }
    // Axis lines + labels
    axes.forEach((_, i) => {
      const a = -Math.PI / 2 + (i * 2 * Math.PI) / axes.length;
      const x = cx + Math.cos(a) * R, y = cy + Math.sin(a) * R;
      const lx = cx + Math.cos(a) * (R + 22), ly = cy + Math.sin(a) * (R + 18);
      out += `<line x1="${cx}" y1="${cy}" x2="${x.toFixed(1)}" y2="${y.toFixed(1)}" stroke="rgba(148,163,184,0.18)"/>`;
      out += `<text x="${lx.toFixed(1)}" y="${ly.toFixed(1)}" text-anchor="middle" dominant-baseline="middle" fill="#94a3b8" font-family="monospace" font-size="10">${labels[i]}</text>`;
    });
    // Module polygons
    ["hrms", "crm", "feed", "tasks"].forEach((k) => {
      const m = modules[k];
      if (!m) return;
      const pts = axes.map((ax, i) => {
        const v = Math.max(0.05, Math.min(1, (m.scores[ax] || 0) / 100));
        const a = -Math.PI / 2 + (i * 2 * Math.PI) / axes.length;
        return `${(cx + Math.cos(a) * R * v).toFixed(1)},${(cy + Math.sin(a) * R * v).toFixed(1)}`;
      }).join(" ");
      const c = MOD_COLORS[k];
      out += `<polygon points="${pts}" fill="${c}" fill-opacity="0.11" stroke="${c}" stroke-width="1.6"/>`;
    });
    svg.innerHTML = out;
  }

  function drawOscilloscope(history) {
    const canvas = $("oscCanvas");
    if (!canvas) return;
    const ctx = canvas.getContext("2d");
    const w = canvas.width, h = canvas.height;
    ctx.clearRect(0, 0, w, h);

    // Subtle grid
    ctx.strokeStyle = "rgba(148,163,184,0.08)";
    ctx.lineWidth = 1;
    for (let x = 0; x <= w; x += 64) { ctx.beginPath(); ctx.moveTo(x, 0); ctx.lineTo(x, h); ctx.stroke(); }
    for (let y = 0; y <= h; y += 44) { ctx.beginPath(); ctx.moveTo(0, y); ctx.lineTo(w, y); ctx.stroke(); }

    if (!history || history.length < 2) {
      ctx.fillStyle = "#64748b";
      ctx.font = "12px monospace";
      ctx.fillText("Collecting live telemetry samples...", 20, h / 2);
      return;
    }

    const plot = (arr, color, maxVal) => {
      const safeMax = Math.max(maxVal, ...arr, 1);
      ctx.beginPath();
      ctx.strokeStyle = color;
      ctx.lineWidth = 2;
      arr.forEach((v, i) => {
        const x = (i / (arr.length - 1)) * (w - 18) + 9;
        const y = h - 18 - (v / safeMax) * (h - 36);
        if (i === 0) ctx.moveTo(x, y); else ctx.lineTo(x, y);
      });
      ctx.stroke();
    };

    plot(history.map((p) => p.rps || 0), "#22d3ee", 50);
    plot(history.map((p) => p.p95 || 0), "#f59e0b", 120);
    plot(history.map((p) => p.heap_mb || 0), "#8b5cf6", 120);
  }

  function drawRampChart(ramp) {
    const canvas = $("rampCanvas");
    if (!canvas) return;
    const ctx = canvas.getContext("2d");
    const w = canvas.width, h = canvas.height;
    ctx.clearRect(0, 0, w, h);
    if (!ramp || ramp.length === 0) {
      ctx.fillStyle = "#64748b";
      ctx.font = "12px monospace";
      ctx.fillText("Concurrency ramp benchmark pending Phase 6...", 20, h / 2);
      return;
    }
    const maxRps = Math.max(...ramp.map((r) => r.rps), 10);
    const maxP95 = Math.max(...ramp.map((r) => r.p95_ms), 50);
    const bw = Math.min(90, (w - 120) / ramp.length - 20);
    ramp.forEach((r, i) => {
      const x = 60 + i * ((w - 120) / ramp.length);
      const bh = (r.rps / maxRps) * (h - 70);
      ctx.fillStyle = "rgba(34,211,238,0.4)";
      ctx.fillRect(x, h - 38 - bh, bw, bh);
      ctx.strokeStyle = "#22d3ee";
      ctx.strokeRect(x, h - 38 - bh, bw, bh);
      ctx.fillStyle = "#e2e8f0";
      ctx.font = "11px monospace";
      ctx.fillText(`C=${r.concurrency}`, x + 6, h - 18);
      ctx.fillStyle = "#67e8f9";
      ctx.fillText(`${r.rps.toFixed(0)} RPS`, x + 2, h - 44 - bh);
    });
    // p95 overlay line
    ctx.beginPath();
    ctx.strokeStyle = "#f59e0b";
    ctx.lineWidth = 2.5;
    ramp.forEach((r, i) => {
      const x = 60 + i * ((w - 120) / ramp.length) + bw / 2;
      const y = h - 38 - (r.p95_ms / maxP95) * (h - 70);
      if (i === 0) ctx.moveTo(x, y); else ctx.lineTo(x, y);
    });
    ctx.stroke();
  }

  function applyState(snap) {
    latestState = snap;
    const { meta, summary, modules } = snap;
    $("phaseBadge").textContent = meta.current_phase;
    $("epsVal").textContent = (meta.events_per_sec || 0).toFixed(1);
    $("liveBeacon").classList.toggle("paused", !!meta.paused);
    $("btnPause").textContent = meta.paused ? "Resume" : "Pause";
    $("btnPause").dataset.action = meta.paused ? "resume" : "pause";
    updateArc(meta);
    renderPipeline(meta.phase_status || {}, meta.current_phase);

    $("kpiScore").textContent = summary.system_score > 0 ? summary.system_score.toFixed(1) : "—";
    $("kpiGrade").textContent = summary.system_grade || "—";
    $("kpiTests").textContent = summary.tests_passed + summary.tests_failed + summary.tests_skipped;
    $("kpiTestsPass").textContent = `${summary.tests_passed} pass`;
    $("kpiTestsFail").textContent = summary.tests_failed;
    $("kpiTestsSkip").textContent = summary.tests_skipped;
    $("kpiTsc").textContent = summary.tsc ? `${summary.tsc.status} (${summary.tsc.errors})` : "…";

    const sev = summary.findings_by_sev || {};
    $("kpiFindings").textContent = summary.findings_total;
    $("kpiP0").textContent = `${sev.P0 || 0} P0`;
    $("kpiSevBreak").textContent = `P1:${sev.P1 || 0} · P2:${sev.P2 || 0} · P3:${sev.P3 || 0} · P4:${sev.P4 || 0}`;
    $("kpiRps").textContent = (meta.current_rps || 0).toFixed(1);
    $("kpiP95").textContent = (meta.current_p95_ms || 0).toFixed(1);
    $("kpiReqs").textContent = meta.total_http_requests;
    $("kpiHeap").textContent = (meta.heap_mb || 0).toFixed(1);
    $("kpiPeak").textContent = (meta.heap_peak_mb || 0).toFixed(1);
    $("kpiEvents").textContent = meta.events_emitted;

    $("cntRoutes").textContent = summary.routes_total;
    $("cntTables").textContent = summary.tables_total;
    $("cntFindings").textContent = summary.findings_total;

    renderModules(modules);
    renderVerdicts(modules);
    drawRadar(modules);
    drawOscilloscope(snap.telemetry || []);
    drawRampChart(snap.stress_ramp || []);
  }

  function matchesLogFilter(l) {
    const fm = $("logFilterMod").value;
    const fl = $("logFilterLvl").value;
    const fs = $("logSearch").value.trim().toLowerCase();
    if (fm !== "all" && l.module !== fm) return false;
    if (fl !== "all" && l.level !== fl) return false;
    if (fs && !l.message.toLowerCase().includes(fs) && !l.phase.toLowerCase().includes(fs)) return false;
    return true;
  }

  function createLogEl(l) {
    const div = document.createElement("div");
    div.className = "log-line";
    const lat = l.latency_ms != null ? `${l.latency_ms.toFixed(1)}ms` : "";
    div.innerHTML =
      `<span class="l-ts">${esc(l.ts)}</span>` +
      `<span class="l-lvl lv-${esc(l.level)}">${esc(l.level)}</span>` +
      `<span class="l-mod">${esc(l.module)}</span>` +
      `<span class="l-msg">${esc(l.message)}</span>` +
      `<span class="l-lat">${lat}</span>`;
    return div;
  }

  function renderAllLogs() {
    const body = $("consoleBody");
    body.innerHTML = "";
    const filtered = allLogs.filter(matchesLogFilter).slice(-MAX_DOM_LOGS);
    const frag = document.createDocumentFragment();
    filtered.forEach((l) => frag.appendChild(createLogEl(l)));
    body.appendChild(frag);
    $("consoleCount").textContent = `${filtered.length} visible / ${allLogs.length} buffered`;
    if (autoScroll) body.scrollTop = body.scrollHeight;
  }

  function appendLog(l) {
    allLogs.push(l);
    if (allLogs.length > 2500) allLogs.shift();
    if (uiPaused) return;
    if (!matchesLogFilter(l)) return;
    const body = $("consoleBody");
    body.appendChild(createLogEl(l));
    while (body.children.length > MAX_DOM_LOGS) body.removeChild(body.firstChild);
    $("consoleCount").textContent = `${body.children.length} visible / ${allLogs.length} buffered`;
    if (autoScroll) body.scrollTop = body.scrollHeight;
  }

  // Lazy loaders for heavy detail tabs
  async function loadRoutesTab() {
    const r = await fetch("/api/details/routes").then((x) => x.json());
    const fm = $("apiFilterMod").value;
    const q = $("apiSearch").value.trim().toLowerCase();
    const rows = (r.items || []).filter((x) => (fm === "all" || x.module === fm) && (!q || x.path.toLowerCase().includes(q)));
    $("apiTableBody").innerHTML = rows.slice(0, 400).map((x) => `
      <tr>
        <td style="color:${MOD_COLORS[x.module] || "#cbd5e1"}">${esc(x.module.toUpperCase())}</td>
        <td><strong>${esc(x.method)}</strong></td>
        <td>${esc(x.path)}</td>
        <td class="${x.anon_status === 401 || x.anon_status === 403 ? "ok-txt" : "bad-txt"}">${x.anon_status}</td>
        <td>${x.unpriv_status ?? "—"}</td>
        <td class="${(x.malformed_status || 0) >= 500 ? "bad-txt" : ""}">${x.malformed_status ?? "—"}</td>
        <td>${x.latency_ms} ms</td>
        <td class="${x.ok ? "ok-txt" : "bad-txt"}">${x.ok ? "PASS" : "FAIL"}</td>
      </tr>`).join("") || `<tr><td colspan="8" style="color:#64748b">Pending API probe phase...</td></tr>`;
  }

  async function loadQualityTab() {
    const [db, hs] = await Promise.all([
      fetch("/api/details/db").then((x) => x.json()),
      fetch("/api/details/hotspots").then((x) => x.json()),
    ]);
    $("hotspotsBody").innerHTML = (hs.items || []).slice(0, 60).map((h) => `
      <tr>
        <td style="color:${MOD_COLORS[h.module] || "#cbd5e1"}">${esc(h.module.toUpperCase())}</td>
        <td><span class="badge-sev sev-${h.severity}">${h.severity}</span></td>
        <td>${esc(h.metric)}</td>
        <td>${h.value}</td>
        <td>${esc(h.file)}</td>
      </tr>`).join("") || `<tr><td colspan="5" style="color:#64748b">Scanning...</td></tr>`;
    $("eqpBody").innerHTML = (db.query_plans || []).map((q) => `
      <tr>
        <td style="color:${MOD_COLORS[q.module] || "#cbd5e1"}">${esc(q.module.toUpperCase())}</td>
        <td class="${q.full_scan ? "warn-txt" : "ok-txt"}">${q.full_scan ? "FULL SCAN" : "INDEXED"}</td>
        <td>${esc(q.sql)}</td>
        <td>${esc(q.plan)}</td>
      </tr>`).join("") || `<tr><td colspan="4" style="color:#64748b">Pending DB phase...</td></tr>`;
    $("dbTableBody").innerHTML = (db.tables || []).map((t) => `
      <tr>
        <td style="color:${MOD_COLORS[t.module] || "#cbd5e1"}">${esc(t.module.toUpperCase())}</td>
        <td><strong>${esc(t.table)}</strong></td>
        <td>${t.columns}</td>
        <td>${t.fks}</td>
        <td>${t.indexes}</td>
        <td class="${t.missing_fk_idx.length ? "warn-txt" : "ok-txt"}">${esc(t.missing_fk_idx.join(", ") || "—")}</td>
        <td class="${t.float_money_cols.length ? "bad-txt" : "ok-txt"}">${esc(t.float_money_cols.join(", ") || "—")}</td>
        <td>${t.has_deleted_at ? "Yes" : "No"}</td>
        <td>${t.has_version ? "Yes" : "No"}</td>
      </tr>`).join("") || `<tr><td colspan="9" style="color:#64748b">Pending DB phase...</td></tr>`;
  }

  async function loadStressTab() {
    const d = await fetch("/api/details/stress").then((x) => x.json());
    drawRampChart(d.ramp || []);
    $("rampBody").innerHTML = (d.ramp || []).map((r) => `
      <tr>
        <td>${esc(r.mode)}</td><td>C=${r.concurrency}</td><td>${r.requests}</td>
        <td>${r.rps}</td><td>${r.p50_ms}</td><td>${r.p95_ms}</td><td>${r.p99_ms}</td>
        <td>${r.max_ms}</td><td class="${r.err_pct > 0 ? "bad-txt" : "ok-txt"}">${r.err_pct}%</td><td>${r.heap_mb}</td>
      </tr>`).join("") || `<tr><td colspan="10" style="color:#64748b">Pending Stress Ramp phase...</td></tr>`;
    $("soakBody").innerHTML = (d.soak || []).slice().reverse().slice(0, 60).map((r) => `
      <tr>
        <td>${esc(r.ts)}</td><td>${esc(r.mode)}</td><td>C=${r.concurrency}</td><td>${r.rps}</td>
        <td>${r.p50_ms}</td><td>${r.p95_ms}</td><td>${r.p99_ms}</td>
        <td class="${r.err_pct > 0 ? "bad-txt" : "ok-txt"}">${r.err_pct}%</td><td>${r.heap_mb}</td>
      </tr>`).join("") || `<tr><td colspan="9" style="color:#64748b">Waiting for first soak epoch...</td></tr>`;
  }

  async function loadFindingsTab() {
    const d = await fetch("/api/details/findings").then((x) => x.json());
    const fm = $("findFilterMod").value;
    const fs = $("findFilterSev").value;
    const q = $("findSearch").value.trim().toLowerCase();
    const order = { P0: 0, P1: 1, P2: 2, P3: 3, P4: 4 };
    const items = (d.items || [])
      .filter((x) => (fm === "all" || x.module === fm) && (fs === "all" || x.severity === fs) && (!q || x.title.toLowerCase().includes(q) || x.location.toLowerCase().includes(q)))
      .sort((a, b) => (order[a.severity] ?? 9) - (order[b.severity] ?? 9));
    $("findingsBody").innerHTML = items.slice(0, 300).map((f) => `
      <tr>
        <td>${esc(f.id)}</td>
        <td><span class="badge-sev sev-${f.severity}">${f.severity}</span></td>
        <td style="color:${MOD_COLORS[f.module] || "#cbd5e1"}">${esc(f.module.toUpperCase())}</td>
        <td>${esc(f.category)}</td>
        <td><strong>${esc(f.title)}</strong></td>
        <td>${esc(f.location)}</td>
        <td>${esc(f.remediation)}</td>
      </tr>`).join("") || `<tr><td colspan="7" style="color:#64748b">No findings matching filter.</td></tr>`;
  }

  async function loadReportTab() {
    const txt = await fetch("/api/report").then((x) => x.text());
    $("reportPre").textContent = txt;
  }

  // Slide-over Module Inspector
  async function openModuleDrawer(modKey) {
    if (!latestState || !latestState.modules[modKey]) return;
    const m = latestState.modules[modKey];
    $("drawerEyebrow").textContent = `${modKey.toUpperCase()} MODULE INSPECTOR`;
    $("drawerTitle").textContent = `${m.label} — ${m.overall.toFixed(1)}/100 (${m.grade})`;
    const fdata = await fetch("/api/details/findings").then((x) => x.json());
    const mf = (fdata.items || []).filter((x) => x.module === modKey).slice(0, 25);
    const suites = m.test_suites || [];
    $("drawerBody").innerHTML = `
      <div class="verdict-item"><div><div class="vn">Production Status</div><div class="vm">${m.py_files} py / ${m.ts_files} tsx &middot; ${m.loc} LOC &middot; ${m.tables_total} tables</div></div><span class="mod-status ${statusCls(m.status)}">${esc(m.status)}</span></div>
      <div class="verdict-item"><div><div class="vn">Stress Load Verdict</div><div class="vm">RPS ${m.rps} &middot; p50 ${m.p50_ms}ms &middot; p95 ${m.p95_ms}ms &middot; p99 ${m.p99_ms}ms</div></div><span class="mod-status ${statusCls(m.stress_verdict)}">${esc(m.stress_verdict)}</span></div>
      <div class="eyebrow" style="margin-top:6px">EXECUTED TEST SUITES (${suites.length})</div>
      <div class="table-wrap" style="max-height:220px"><table class="data-table"><thead><tr><th>Kind</th><th>File</th><th>P</th><th>F</th><th>S</th></tr></thead><tbody>
      ${suites.map((s) => `<tr><td>${s.kind}</td><td>${esc(s.file)}</td><td class="ok-txt">${s.passed}</td><td class="${s.failed ? "bad-txt" : ""}">${s.failed}</td><td>${s.skipped}</td></tr>`).join("") || `<tr><td colspan="5">No suites finished yet</td></tr>`}
      </tbody></table></div>
      <div class="eyebrow" style="margin-top:6px">TOP MODULE FINDINGS (${mf.length})</div>
      ${mf.map((f) => `<div class="verdict-item" style="display:block"><div style="display:flex;justify-content:space-between;gap:8px"><strong>${esc(f.title)}</strong><span class="badge-sev sev-${f.severity}">${f.severity}</span></div><div class="vm">${esc(f.location)}</div><div class="vm" style="color:#94a3b8;margin-top:4px">${esc(f.remediation)}</div></div>`).join("") || `<div class="vm">Zero findings recorded yet.</div>`}
    `;
    $("drawerBackdrop").classList.add("open");
    $("moduleDrawer").classList.add("open");
  }

  function closeDrawer() {
    $("drawerBackdrop").classList.remove("open");
    $("moduleDrawer").classList.remove("open");
  }

  // Event bindings
  document.querySelectorAll(".tab").forEach((btn) => {
    btn.addEventListener("click", () => {
      document.querySelectorAll(".tab").forEach((b) => b.classList.remove("active"));
      document.querySelectorAll(".tab-panel").forEach((p) => p.classList.remove("active"));
      btn.classList.add("active");
      const target = btn.dataset.tab;
      $("tab-" + target).classList.add("active");
      if (target === "api") loadRoutesTab();
      if (target === "quality") loadQualityTab();
      if (target === "stress") loadStressTab();
      if (target === "findings") loadFindingsTab();
      if (target === "report") loadReportTab();
    });
  });

  ["btnPause", "btnStress", "btnSweep"].forEach((id) => {
    $(id).addEventListener("click", async () => {
      const act = $(id).dataset.action;
      await fetch(`/api/control/${act}`, { method: "POST" });
    });
  });

  $("logFilterMod").addEventListener("change", renderAllLogs);
  $("logFilterLvl").addEventListener("change", renderAllLogs);
  $("logSearch").addEventListener("input", renderAllLogs);
  $("apiFilterMod").addEventListener("change", loadRoutesTab);
  $("apiSearch").addEventListener("input", loadRoutesTab);
  $("findFilterMod").addEventListener("change", loadFindingsTab);
  $("findFilterSev").addEventListener("change", loadFindingsTab);
  $("findSearch").addEventListener("input", loadFindingsTab);
  $("btnRefreshReport").addEventListener("click", loadReportTab);
  $("btnAutoScroll").addEventListener("click", () => {
    autoScroll = !autoScroll;
    $("btnAutoScroll").classList.toggle("active", autoScroll);
    $("btnAutoScroll").textContent = autoScroll ? "Lock" : "Free";
  });
  $("btnAutoScroll").classList.add("active");
  $("btnClearLog").addEventListener("click", () => { $("consoleBody").innerHTML = ""; });
  $("drawerBackdrop").addEventListener("click", closeDrawer);
  $("btnCloseDrawer").addEventListener("click", closeDrawer);

  // Initial hydration + SSE live stream
  async function boot() {
    const snap = await fetch("/api/snapshot").then((x) => x.json());
    allLogs = snap.logs || [];
    applyState(snap);
    renderAllLogs();

    const es = new EventSource("/api/stream");
    es.onmessage = (ev) => {
      try {
        const msg = JSON.parse(ev.data);
        if (msg.type === "log") {
          appendLog(msg.data);
        } else if (msg.type === "state") {
          applyState(msg.data);
        } else if (msg.type === "heartbeat") {
          $("epsVal").textContent = (msg.data.eps || 0).toFixed(1);
          $("kpiEvents").textContent = msg.data.events_emitted;
          $("kpiHeap").textContent = (msg.data.heap_mb || 0).toFixed(1);
          $("phaseBadge").textContent = msg.data.phase;
          $("horizonEta").textContent = fmtEta(msg.data.remaining_s || 0);
        }
      } catch (_e) {}
    };
    es.onerror = () => {
      $("phaseBadge").textContent = "RECONNECTING";
    };
  }
  boot();
})();
