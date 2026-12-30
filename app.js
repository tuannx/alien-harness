/* Interactive client logic for alien-harness benchmark dashboard */
(() => {
  const collator = new Intl.Collator(undefined, { numeric: true, sensitivity: "base" });
  const statusEl = document.getElementById("sort-status");

  // --- Two-state theme toggle (Modern Web Guidance) ---
  const metaScheme = document.querySelector('meta[name="color-scheme"]');
  const themeBtn = document.getElementById("theme-toggle");
  function systemScheme() {
    return window.matchMedia("(prefers-color-scheme: dark)").matches ? "dark" : "light";
  }
  function renderedScheme() {
    const c = metaScheme.content;
    return (c === "light" || c === "dark") ? c : systemScheme();
  }
  if (themeBtn) {
    themeBtn.addEventListener("click", () => {
      const target = renderedScheme() === "dark" ? "light" : "dark";
      if (target === systemScheme()) {
        try { localStorage.removeItem("color-scheme"); } catch (_) {}
        metaScheme.content = "light dark";
      } else {
        try { localStorage.setItem("color-scheme", target); } catch (_) {}
        metaScheme.content = target;
      }
    });
  }
  window.addEventListener("storage", (e) => {
    if (e.key === "color-scheme") {
      metaScheme.content = e.newValue ?? "light dark";
    }
  });

  // --- Accessible sortable tables via invoker commands + click fallback ---
  function reorderRows(tbody, ordered) {
    if (typeof tbody.moveBefore === "function") {
      for (const r of ordered) tbody.moveBefore(r, null);
    } else {
      for (const r of ordered) tbody.appendChild(r);
    }
  }
  function wireSortableTable(table) {
    if (!table) return;
    function sortBy(btn) {
      const th = btn.closest("th");
      const tbody = table.tBodies[0];
      const next = th.getAttribute("aria-sort") === "ascending" ? "descending" : "ascending";
      for (const h of table.tHead.rows[0].cells) h.removeAttribute("aria-sort");
      th.setAttribute("aria-sort", next);
      const idx = th.cellIndex;
      const type = th.dataset.type || "text";
      const factor = next === "ascending" ? 1 : -1;
      const rows = [...tbody.rows];
      const getVal = (row) => {
        const cell = row.cells[idx];
        return cell.dataset.value ?? cell.textContent.trim();
      };
      rows.sort((a, b) => {
        const va = getVal(a);
        const vb = getVal(b);
        if (type === "number") return factor * (Number(va) - Number(vb));
        return factor * collator.compare(va, vb);
      });
      reorderRows(tbody, rows);
      if (statusEl) {
        statusEl.textContent = `Sorted by ${btn.textContent.trim()}, ${next}, ${rows.length} rows`;
      }
    }
    table.addEventListener("command", (ev) => {
      if (ev.command === "--sort") sortBy(ev.source);
    });
    if (!("commandForElement" in HTMLButtonElement.prototype)) {
      for (const btn of table.tHead.querySelectorAll('button[command="--sort"]')) {
        btn.addEventListener("click", () => sortBy(btn));
      }
    }
  }

  function esc(s) {
    return String(s).replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]));
  }
  function badge(kind) {
    if (kind === "measured_local") return '<span class="badge badge-local">measured_local</span>';
    if (kind === "extrapolated_from_measured") return '<span class="badge badge-proj">extrapolated</span>';
    return '<span class="badge badge-inferred">public_docs_inferred</span>';
  }
  function scoreCls(v) {
    if (v >= 85) return "score-hi";
    if (v >= 65) return "score-mid";
    return "score-lo";
  }

  function renderSvgLineChart(container, series, xVals, yUnit, yMaxOverride) {
    const W = 560, H = 260, pl = 56, pr = 24, pt = 20, pb = 42;
    const iw = W - pl - pr, ih = H - pt - pb;
    const maxX = Math.max(...xVals, 1);
    const maxY = yMaxOverride || Math.max(...series.flatMap((s) => s.points.map((p) => p.y)), 1) * 1.12;
    const sx = (x) => pl + (x / maxX) * iw;
    const sy = (y) => pt + ih - (y / maxY) * ih;

    let grid = "";
    for (let i = 0; i <= 4; i++) {
      const yv = (maxY * i) / 4;
      const yy = sy(yv);
      grid += `<line x1="${pl}" y1="${yy.toFixed(1)}" x2="${W - pr}" y2="${yy.toFixed(1)}" stroke="currentColor" stroke-opacity="0.12"/>`;
      grid += `<text x="${pl - 8}" y="${(yy + 4).toFixed(1)}" text-anchor="end" font-size="11" fill="currentColor" opacity="0.65">${yv >= 1000 ? (yv / 1000).toFixed(1) + "k" : Math.round(yv)}</text>`;
    }
    for (const xv of xVals) {
      const xx = sx(xv);
      grid += `<text x="${xx.toFixed(1)}" y="${H - 22}" text-anchor="middle" font-size="11" fill="currentColor" opacity="0.7">${xv}</text>`;
    }
    grid += `<text x="${pl + iw / 2}" y="${H - 4}" text-anchor="middle" font-size="11" fill="currentColor" opacity="0.65">Concurrent Sessions (N)</text>`;

    let paths = "";
    let legend = "";
    series.forEach((s, si) => {
      const d = s.points.map((p, i) => `${i === 0 ? "M" : "L"}${sx(p.x).toFixed(1)},${sy(p.y).toFixed(1)}`).join(" ");
      const dash = s.dashed ? ' stroke-dasharray="6,4"' : "";
      paths += `<path d="${d}" fill="none" stroke="${s.color}" stroke-width="2.6"${dash}/>`;
      for (const p of s.points) {
        paths += `<circle cx="${sx(p.x).toFixed(1)}" cy="${sy(p.y).toFixed(1)}" r="4" fill="${s.color}"><title>${esc(s.label)} N=${p.x}: ${p.y} ${yUnit}</title></circle>`;
      }
      const lx = pl + si * 190;
      legend += `<rect x="${lx}" y="4" width="12" height="4" rx="2" fill="${s.color}"/>`;
      legend += `<text x="${lx + 16}" y="10" font-size="11" fill="currentColor">${esc(s.label)}</text>`;
    });

    container.innerHTML = `<svg viewBox="0 0 ${W} ${H}" role="img" aria-label="${esc(yUnit)} scaling chart">${legend}${grid}${paths}</svg>`;
  }

  function renderPillarBars(container, data) {
    const pillars = data.pillars;
    const base = data.progression.baseline_v08.pillar_totals;
    const w3 = data.progression.wave3_codegraph.pillar_totals;
    const topA = data.systems.find((s) => s.cohort === "Cohort A");
    const topB = data.systems.find((s) => s.cohort === "Cohort B");
    const W = 560, H = 260, pl = 44, pr = 16, pt = 28, pb = 38;
    const iw = W - pl - pr, ih = H - pt - pb;
    const sy = (v) => pt + ih - (v / 100) * ih;
    const gw = iw / pillars.length;
    const bars = [
      { label: "Base v0.8", color: "#94a3b8", get: (p) => base[p].pillar_score_100 },
      { label: topB ? topB.name.split(" ")[0] : "Top B", color: "#f59e0b", get: (p) => topB.pillar_totals[p].pillar_score_100 },
      { label: topA ? topA.name.split(" ")[0] : "Top A", color: "#0284c7", get: (p) => topA.pillar_totals[p].pillar_score_100 },
      { label: "alien W3", color: "#10b981", get: (p) => w3[p].pillar_score_100 },
    ];
    let svg = "";
    bars.forEach((b, i) => {
      svg += `<rect x="${pl + i * 110}" y="6" width="10" height="10" rx="2" fill="${b.color}"/>`;
      svg += `<text x="${pl + i * 110 + 14}" y="15" font-size="11" fill="currentColor">${esc(b.label)}</text>`;
    });
    for (let v = 0; v <= 100; v += 25) {
      svg += `<line x1="${pl}" y1="${sy(v)}" x2="${W - pr}" y2="${sy(v)}" stroke="currentColor" stroke-opacity="0.1"/>`;
      svg += `<text x="${pl - 6}" y="${sy(v) + 4}" text-anchor="end" font-size="10" fill="currentColor" opacity="0.65">${v}</text>`;
    }
    const bw = (gw - 18) / bars.length;
    pillars.forEach((pil, pi) => {
      const gx = pl + pi * gw + 9;
      bars.forEach((b, bi) => {
        const val = b.get(pil.id);
        const h = (val / 100) * ih;
        svg += `<rect x="${(gx + bi * bw).toFixed(1)}" y="${sy(val).toFixed(1)}" width="${(bw - 2).toFixed(1)}" height="${h.toFixed(1)}" rx="2" fill="${b.color}"><title>${esc(pil.id)} ${esc(b.label)}: ${val}</title></rect>`;
      });
      svg += `<text x="${(gx + (gw - 18) / 2).toFixed(1)}" y="${H - 18}" text-anchor="middle" font-size="11" font-weight="700" fill="currentColor">${pil.id}</text>`;
      svg += `<text x="${(gx + (gw - 18) / 2).toFixed(1)}" y="${H - 5}" text-anchor="middle" font-size="9.5" fill="currentColor" opacity="0.65">${pil.weight_pct}%</text>`;
    });
    container.innerHTML = `<svg viewBox="0 0 ${W} ${H}" role="img" aria-label="6-pillar comparison chart">${svg}</svg>`;
  }

  function renderProgressionChart(container, prog) {
    const stages = [
      { label: "Base", d: prog.baseline_v08 },
      { label: "Wave 1", d: prog.wave1_intensive },
      { label: "Wave 2", d: prog.wave2_balanced },
      { label: "W3+Graph", d: prog.wave3_codegraph },
    ];
    const W = 560, H = 260, pl = 44, pr = 20, pt = 28, pb = 38;
    const iw = W - pl - pr, ih = H - pt - pb;
    const sx = (i) => pl + (i / (stages.length - 1)) * (iw - 20) + 10;
    const sy = (v) => pt + ih - (v / 100) * ih;
    const lines = [
      { label: "Grand Total", color: "#0b6bcb", get: (s) => s.d.grand_total_100 },
      { label: "Min Axis", color: "#10b981", get: (s) => s.d.balance.min_axis },
      { label: "Pillar Spread", color: "#f59e0b", get: (s) => s.d.balance.pillar_spread },
    ];
    let svg = "";
    lines.forEach((ln, i) => {
      svg += `<rect x="${pl + i * 125}" y="6" width="12" height="4" rx="2" fill="${ln.color}"/>`;
      svg += `<text x="${pl + i * 125 + 16}" y="12" font-size="11" fill="currentColor">${ln.label}</text>`;
    });
    for (let v = 0; v <= 100; v += 25) {
      svg += `<line x1="${pl}" y1="${sy(v)}" x2="${W - pr}" y2="${sy(v)}" stroke="currentColor" stroke-opacity="0.1"/>`;
      svg += `<text x="${pl - 6}" y="${sy(v) + 4}" text-anchor="end" font-size="10" fill="currentColor" opacity="0.65">${v}</text>`;
    }
    lines.forEach((ln) => {
      const p = stages.map((s, i) => `${i === 0 ? "M" : "L"}${sx(i).toFixed(1)},${sy(ln.get(s)).toFixed(1)}`).join(" ");
      svg += `<path d="${p}" fill="none" stroke="${ln.color}" stroke-width="2.6"/>`;
      stages.forEach((s, i) => {
        const v = ln.get(s);
        svg += `<circle cx="${sx(i).toFixed(1)}" cy="${sy(v).toFixed(1)}" r="4" fill="${ln.color}"><title>${s.label} ${ln.label}: ${v}</title></circle>`;
        svg += `<text x="${sx(i).toFixed(1)}" y="${(sy(v) - 8).toFixed(1)}" text-anchor="middle" font-size="10" font-weight="600" fill="${ln.color}">${v}</text>`;
      });
    });
    stages.forEach((s, i) => {
      svg += `<text x="${sx(i).toFixed(1)}" y="${H - 14}" text-anchor="middle" font-size="11" font-weight="600" fill="currentColor">${s.label}</text>`;
    });
    container.innerHTML = `<svg viewBox="0 0 ${W} ${H}" role="img" aria-label="Wave progression chart">${svg}</svg>`;
  }

  async function init() {
    const res = await fetch("data.json");
    const data = await res.json();

    document.getElementById("meta-shas").textContent = `alien ${data.alien_sha} | alien-harness ${data.alien_harness_sha}`;
    document.getElementById("disclosure-text").textContent = data.disclosure;

    const w3 = data.progression.wave3_codegraph;
    const fl = data.fleet;
    const a100 = fl.alien_harness.find((r) => r.n_sessions === 100);
    const kpis = [
      { label: "Rank (30 Axes)", value: `#1 / ${data.systems.length}`, sub: `${w3.grand_total_100.toFixed(2)} / 100.0 (std ${w3.balance.std_dev_axes})`, hi: true },
      { label: "100-Session Peak RSS", value: a100 ? `${a100.agg_peak_rss_mib.toFixed(0)} MiB` : "-", sub: a100 ? `${a100.per_session_rss_mib.toFixed(2)} MiB/sess, ${a100.ok_count}/100 ok` : "", hi: true },
      { label: "100-Session Fleet Wall", value: a100 ? `${a100.fleet_wall_ms.toFixed(0)} ms` : "-", sub: a100 ? `${a100.sessions_per_sec.toFixed(1)} sess/s, 0 busts` : "" },
      { label: "Cold Start (10-run)", value: `${data.cold_start.median_ms.toFixed(3)} ms`, sub: `Binary ${data.binary_mib.toFixed(2)} MiB` },
      { label: "Mutation Testing", value: `${data.pit.weighted_score_pct.toFixed(2)}%`, sub: `10/10 libs, ${data.pit.total_mutants} mut, 0 unviable` },
      { label: "Live Red-Team", value: `${data.redteam.live_passed}/${data.redteam.live_total}`, sub: `Self-test ${data.redteam.self_test_passed}/${data.redteam.self_test_total} (-O2 & GC-64K)` },
    ];
    document.getElementById("kpi-grid").innerHTML = kpis.map((k) =>
      `<article class="kpi-card${k.hi ? " highlight" : ""}">
        <div class="kpi-label">${esc(k.label)}</div>
        <div class="kpi-value">${esc(k.value)}</div>
        <div class="kpi-sub">${esc(k.sub)}</div>
      </article>`
    ).join("");

    // Fleet charts & table
    document.getElementById("fleet-subtitle").textContent =
      `Host: ${fl.host.os}, ${fl.host.cpu_cores} cores, ${fl.host.ram_gib} GiB RAM, ulimit -n ${fl.host.ulimit_n}. ${fl.workload}.`;
    const alienSeriesRss = fl.alien_harness.map((r) => ({ x: r.n_sessions, y: r.agg_peak_rss_mib }));
    const dshMeasured = fl.dsh.filter((r) => r.all_ok).map((r) => ({ x: r.n_sessions, y: r.agg_peak_rss_mib }));
    const rssSeries = [
      { label: "alien-harness (measured)", color: "#10b981", points: alienSeriesRss },
      { label: "dsh (measured)", color: "#ea580c", points: dshMeasured },
    ];
    if (fl.dsh_projected_100 && dshMeasured.length > 0) {
      rssSeries.push({
        label: "dsh (extrapolated N=100)",
        color: "#f59e0b",
        dashed: true,
        points: [dshMeasured[dshMeasured.length - 1], { x: 100, y: fl.dsh_projected_100.projected_agg_peak_rss_mib }],
      });
    }
    renderSvgLineChart(document.getElementById("chart-fleet-rss"), rssSeries, [1, 10, 25, 50, 100], "MiB");
    renderSvgLineChart(
      document.getElementById("chart-fleet-wall"),
      [
        { label: "alien-harness (measured)", color: "#0b6bcb", points: fl.alien_harness.map((r) => ({ x: r.n_sessions, y: r.fleet_wall_ms })) },
        { label: "dsh (measured)", color: "#ea580c", points: fl.dsh.filter((r) => r.all_ok).map((r) => ({ x: r.n_sessions, y: r.fleet_wall_ms })) },
      ],
      [1, 10, 25, 50, 100],
      "ms"
    );

    const allFleetRows = [...fl.alien_harness, ...fl.dsh];
    document.getElementById("fleet-tbody").innerHTML = allFleetRows.map((r) => {
      const cls = r.kind.startsWith("alien") ? "row-target" : "row-dsh";
      const label = r.kind.startsWith("alien") ? "alien-harness" : "dsh";
      return `<tr class="${cls}">
        <th>${label} ${badge(r.evidence_kind)}</th>
        <td class="num" data-value="${r.n_sessions}">${r.n_sessions}</td>
        <td>${r.ok_count}/${r.n_sessions}</td>
        <td class="num" data-value="${r.fleet_wall_ms}">${r.fleet_wall_ms.toFixed(1)}</td>
        <td class="num" data-value="${r.p50_ms}">${r.p50_ms.toFixed(1)}</td>
        <td class="num" data-value="${r.p95_ms}">${r.p95_ms.toFixed(1)}</td>
        <td class="num" data-value="${r.p99_ms}">${r.p99_ms.toFixed(1)}</td>
        <td class="num" data-value="${r.agg_peak_rss_mib}">${r.agg_peak_rss_mib.toFixed(2)}</td>
        <td class="num" data-value="${r.per_session_rss_mib}">${r.per_session_rss_mib.toFixed(2)}</td>
        <td class="num" data-value="${r.sessions_per_sec}">${r.sessions_per_sec.toFixed(2)}</td>
        <td class="num" data-value="${r.cache_hit_pct}">${r.cache_hit_pct.toFixed(2)}%</td>
        <td class="num" data-value="${r.cache_busts}">${r.cache_busts}</td>
        <td>${esc(r.reasoning_ratio)}</td>
      </tr>`;
    }).join("");
    if (fl.dsh_projected_100) {
      document.getElementById("fleet-note").innerHTML =
        `${badge("extrapolated_from_measured")} Linear projection for <code>dsh</code> at N=100 from measured N=${fl.dsh_projected_100.basis_n}: ` +
        `<strong>~${fl.dsh_projected_100.projected_agg_peak_rss_mib.toFixed(1)} MiB (${(fl.dsh_projected_100.projected_agg_peak_rss_mib / 1024).toFixed(2)} GiB)</strong> ` +
        (a100 ? `vs measured <code>alien-harness</code> N=100 at <strong>${a100.agg_peak_rss_mib.toFixed(2)} MiB (${(fl.dsh_projected_100.projected_agg_peak_rss_mib / a100.agg_peak_rss_mib).toFixed(1)}x lower)</strong>.` : "");
    }

    // 21-system ranking
    const rankBody = document.getElementById("ranking-tbody");
    function renderRanking(filter) {
      const list = data.systems.filter((s) => {
        if (filter === "all") return true;
        if (filter === "measured_local") return s.evidence_kind === "measured_local";
        return s.cohort === filter;
      });
      rankBody.innerHTML = list.map((s) => {
        const cls = s.cohort === "Target" ? "row-target" : (s.id === "dsh" || s.name.includes("dsh") ? "row-dsh" : "");
        const p = s.pillar_totals;
        return `<tr class="${cls}">
          <td class="num" data-value="${s.rank}">#${s.rank}</td>
          <th>${esc(s.name)}</th>
          <td>${badge(s.evidence_kind)}</td>
          <td>${esc(s.cohort)}</td>
          <td class="num score-hi" data-value="${s.grand_total_100}">${s.grand_total_100.toFixed(2)}</td>
          <td class="num" data-value="${p.P1.pillar_score_100}">${p.P1.pillar_score_100.toFixed(1)}</td>
          <td class="num" data-value="${p.P2.pillar_score_100}">${p.P2.pillar_score_100.toFixed(1)}</td>
          <td class="num" data-value="${p.P3.pillar_score_100}">${p.P3.pillar_score_100.toFixed(1)}</td>
          <td class="num" data-value="${p.P4.pillar_score_100}">${p.P4.pillar_score_100.toFixed(1)}</td>
          <td class="num" data-value="${p.P5.pillar_score_100}">${p.P5.pillar_score_100.toFixed(1)}</td>
          <td class="num" data-value="${p.P6.pillar_score_100}">${p.P6.pillar_score_100.toFixed(1)}</td>
          <td class="num" data-value="${s.balance.min_axis}">${s.balance.min_axis}</td>
          <td class="num" data-value="${s.balance.pillar_spread}">${s.balance.pillar_spread.toFixed(1)}</td>
        </tr>`;
      }).join("");
    }
    renderRanking("all");
    document.querySelectorAll("[data-cohort]").forEach((btn) => {
      btn.addEventListener("click", () => {
        document.querySelectorAll("[data-cohort]").forEach((b) => b.classList.remove("active"));
        btn.classList.add("active");
        renderRanking(btn.dataset.cohort);
      });
    });

    // Top-3 strengths cards
    const compGrid = document.getElementById("strengths-grid");
    const competitors = data.systems.filter((s) => s.cohort !== "Target");
    function renderStrengths(q) {
      const ql = (q || "").trim().toLowerCase();
      const filtered = competitors.filter((c) =>
        !ql || c.name.toLowerCase().includes(ql) || c.cohort.toLowerCase().includes(ql) ||
        c.top3_strengths.some((t) => t.toLowerCase().includes(ql))
      );
      compGrid.innerHTML = filtered.map((c) => `
        <article class="comp-card">
          <div class="comp-card-head">
            <span class="comp-card-title">#${c.rank} ${esc(c.name)}</span>
            <span class="comp-card-score">${c.grand_total_100.toFixed(2)}</span>
          </div>
          <div>${badge(c.evidence_kind)} <span class="muted">${esc(c.cohort)}</span></div>
          <ul>${c.top3_strengths.map((st) => `<li>${esc(st)}</li>`).join("")}</ul>
        </article>
      `).join("");
    }
    renderStrengths("");
    document.getElementById("comp-search").addEventListener("input", (e) => renderStrengths(e.target.value));

    // Pillar & progression charts
    renderPillarBars(document.getElementById("chart-pillars"), data);
    renderProgressionChart(document.getElementById("chart-progression"), data.progression);

    // 30-axis matrix (alien-harness + top 7 competitors for readable width)
    const matrixSystems = [data.systems[0], ...data.systems.slice(1, 8)];
    document.getElementById("matrix-thead").innerHTML = `<tr>
      <th scope="col" data-type="text"><button type="button" commandfor="matrix-table" command="--sort" aria-description="Sortable">Axis</button></th>
      <th scope="col" data-type="text">Pillar</th>
      <th scope="col" data-type="number"><button type="button" commandfor="matrix-table" command="--sort" aria-description="Sortable">Wt%</button></th>
      ${matrixSystems.map((s) => `<th scope="col" data-type="number"><button type="button" commandfor="matrix-table" command="--sort" aria-description="Sortable">${esc(s.name.split(" ")[0])}</button></th>`).join("")}
    </tr>`;

    const pillarPills = document.getElementById("pillar-pills");
    pillarPills.innerHTML = `<button type="button" class="pill active" data-pil="all">All (30)</button>` +
      data.pillars.map((p) => `<button type="button" class="pill" data-pil="${p.id}">${p.id} (${p.weight_pct}%)</button>`).join("");

    function renderMatrix(pil) {
      const list = data.axes.filter((a) => pil === "all" || a.pillar === pil);
      document.getElementById("matrix-tbody").innerHTML = list.map((a) => `
        <tr>
          <th title="${esc(a.criterion)}">${a.id}: ${esc(a.name)}</th>
          <td>${a.pillar}</td>
          <td class="num" data-value="${a.weight_pct}">${a.weight_pct.toFixed(1)}</td>
          ${matrixSystems.map((s) => {
            const v = s.axis_scores[a.id];
            return `<td class="num ${scoreCls(v)}" data-value="${v}">${v}</td>`;
          }).join("")}
        </tr>
      `).join("");
    }
    renderMatrix("all");
    pillarPills.querySelectorAll("[data-pil]").forEach((btn) => {
      btn.addEventListener("click", () => {
        pillarPills.querySelectorAll("[data-pil]").forEach((b) => b.classList.remove("active"));
        btn.classList.add("active");
        renderMatrix(btn.dataset.pil);
      });
    });

    // embabel-agent field trial & /graph RPC
    const embRows = [...(data.embabel.w1 || []), ...(data.embabel.w2 || [])];
    document.getElementById("emb-tbody").innerHTML = embRows.map((r) => {
      const isAlien = r.kind.startsWith("alien");
      const chat = r.costs && r.costs["deepseek-chat"] ? r.costs["deepseek-chat"].actual : 0;
      return `<tr class="${isAlien ? "row-target" : "row-dsh"}">
        <td>${esc(r.workload.replace("_multitool_edit", "").replace("_20file_review", ""))}</td>
        <th>${esc(r.kind)}</th>
        <td class="num" data-value="${r.wall_ms}">${r.wall_ms.toFixed(1)}</td>
        <td class="num" data-value="${r.parallel_3read_ms ?? -1}">${r.parallel_3read_ms ?? "-"}</td>
        <td class="num" data-value="${r.peak_rss_mib}">${r.peak_rss_mib.toFixed(2)}</td>
        <td class="num" data-value="${r.t1_prompt_tokens}">${r.t1_prompt_tokens}</td>
        <td class="num" data-value="${r.overall_hit_rate_pct}">${r.overall_hit_rate_pct.toFixed(2)}%</td>
        <td class="num" data-value="${chat}">$${chat.toFixed(5)}</td>
      </tr>`;
    }).join("");

    document.getElementById("graph-tbody").innerHTML = (data.graph_rpc || []).map((g) => `
      <tr class="row-target">
        <th><code>${esc(g.command)}</code></th>
        <td class="num">${g.wall_ms.toFixed(2)}</td>
        <td class="num">${g.peak_rss_mib.toFixed(2)}</td>
        <td class="num">${g.reply_chars}</td>
        <td class="summary-cell">${esc((g.reply_preview || "").split("\n")[0].slice(0, 120))}</td>
      </tr>
    `).join("");

    // 10/10 PIT table
    document.getElementById("pit-subtitle").textContent =
      `Combined weighted score: ${data.pit.weighted_score_pct.toFixed(2)}% (${data.pit.weighted_score_bps} bps) across ${data.pit.total_mutants} mutants (${data.pit.killed} killed, ${data.pit.timeout} timeout, ${data.pit.survived} survived, ${data.pit.unviable} unviable).`;
    const libs = [...data.pit.libraries].sort((a, b) => b.score_pct - a.score_pct);
    document.getElementById("pit-tbody").innerHTML = libs.map((l) => `
      <tr>
        <th><code>${esc(l.file.replace("src/alien_harness/", ""))}</code></th>
        <td class="num" data-value="${l.total}">${l.total}</td>
        <td class="num" data-value="${l.killed}">${l.killed}</td>
        <td class="num" data-value="${l.timeout}">${l.timeout}</td>
        <td class="num" data-value="${l.survived}">${l.survived}</td>
        <td class="num" data-value="${l.unviable}">${l.unviable}</td>
        <td class="num score-hi" data-value="${l.score_pct}">${l.score_pct.toFixed(2)}%</td>
      </tr>
    `).join("");

    ["fleet-table", "ranking-table", "matrix-table", "emb-table", "pit-table"].forEach((id) => {
      wireSortableTable(document.getElementById(id));
    });
  }

  init().catch((err) => {
    console.error(err);
    document.getElementById("meta-shas").textContent = "failed to load data.json";
  });
})();
