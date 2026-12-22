// MoonS2 M2.5 Benchmark Explorer
// Charts use copies of docs/m25-index.csv (357 rows) and docs/m25-small.csv (72 rows).
// Plot only the sample sizes recorded for each distribution.

import {
  readInitialLang,
  readInitialSheet,
  persistLang,
  persistSheet,
  syncNavLinks,
  bindSheetButtons,
} from "./shared/site-shell.js";

const QUERIES_PER_ROW = 32;
const METHOD_ORDER = ["adaptive", "fixed20", "fixed12", "optimized", "chord", "scan"];

const I18N = {
  en: {
    "doc.title": "MoonS2 Benchmark Explorer",
    "nav.home": "Overview",
    "nav.studio": "Studio",
    "nav.indexLab": "Index Lab",
    "nav.geometry": "Geometry",
    "nav.benchmarks": "Benchmarks",
    "sheet.observatory": "Observatory",
    "sheet.cyanotype": "Cyanotype",
    "sheet.parchment": "Parchment",
    "bench.archiveBadge": "M2.5 Archive",
    "bench.title": "M2.5 Benchmark Explorer",
    "bench.lead": "Compare archived closest-edge timings for JS, WASM-GC and Native across 357 benchmark rows and 72 small-set trials. The charts use recorded data from CSV files.",
    "bench.dlMain": "Download m25-index.csv",
    "bench.dlSmall": "Download m25-small.csv",
    "filter.target": "Target runtime",
    "filter.kind": "Shape kind",
    "filter.dist": "Spatial distribution",
    "filter.shapes": "Shape count",
    "filter.scale": "Chart axis",
    "scale.linear": "Linear",
    "scale.log": "Log",
    "reuse.label": "Index reuse count (N queries per build)",
    "chart.queryTitle": "Per-query latency (µs/query)",
    "chart.amortTitle": "Amortized cost vs. reuse count N (µs/query)",
    "chart.workTitle": "Mean edges tested & nodes visited per query",
    "chart.scaleTitle": "Scaling across shape counts & build cost",
    "chart.crossTargetTitle": "Cross-target latency comparison (JS / WASM-GC / Native)",
    "scope.title": "Method semantics & applicability",
    "small.title": "Small-set fallback ablation (m25-small.csv)",
    "small.desc": "Median of 3 rounds (µs/query) forcing scan vs. tree through the public query wrapper. Explains why adaptive falls back to direct scan at ≤32 points.",
    "small.colSet": "Dataset",
    "table.title": "Archived rows for current scenario",
    "table.showAll": "Show all 357 matrix rows",
    "col.target": "Target",
    "col.scenario": "Scenario",
    "col.method": "Method",
    "col.mode": "Mode",
    "col.build": "Build (ms)",
    "col.query": "Query (µs)",
    "col.splits": "Splits",
    "col.leaf": "Max leaf",
    "col.nodes": "Nodes/q",
    "col.edges": "Edges/q",
    "footer.note": "MoonS2 · Pure MoonBit spherical geometry & adaptive spatial index · Apache-2.0",
    "lang.switch": "中文",
    "target.js": "JS",
    "target.wasm-gc": "WASM-GC",
    "target.native": "Native (offline)",
    "kind.point": "Points",
    "kind.line": "Polylines (8 edges)",
    "kind.hole": "Holed Polygons",
    "kind.mixed": "Mixed Shapes",
    "dist.local": "Local Cluster",
    "dist.global": "Global Uniform",
    "dist.hotspot": "Mixed Hotspot",
    "dist.identical": "Identical Points",
    "method.adaptive": "Adaptive BVH",
    "method.fixed20": "Fixed L20",
    "method.fixed12": "Fixed L12",
    "method.optimized": "Optimized Scan",
    "method.chord": "Chord² Scan (pts)",
    "method.scan": "Exact Angle Scan",
    "desc.adaptive": "3D XYZ bounding-box tree built for closest-edge queries; falls back to direct scan at ≤32 points or ≤16 edges.",
    "desc.fixed20": "M2 fixed-level S2 cell priority queue at L20. Splits local clusters better than L12, but adds deeper tree overhead on sparse global data.",
    "desc.fixed12": "M2 fixed-level S2 cell priority queue at L12. Can place all 5,000 local points inside a single bucket.",
    "desc.optimized": "Zero-build linear scan using squared chord pre-filtering and exact near-tie recheck.",
    "desc.chord": "Point-only baseline comparing Δx²+Δy²+Δz² directly. Not valid for arbitrary near-antipodal sorting or polylines/polygons.",
    "desc.scan": "Zero-build baseline calling public exact angular distance on every edge.",
    "kpi.adaptiveQuery": "Adaptive query",
    "kpi.buildCost": "Adaptive build",
    "kpi.amortized": "Amortized @ N={n}",
    "kpi.breakeven": "Break-even vs fastest scan",
    "kpi.noBreakeven": "No finite break-even",
    "kpi.noBreakevenSub": "Fastest scan ({base} µs) ≤ adaptive query ({q} µs)",
    "kpi.breakevenSub": "vs {method} ({base} µs/q); {n} queries to offset {b} ms build",
    "kpi.workSub": "Splits: {s} · Max leaf: {l} · Mode: {m}",
    "kpi.edgesSub": "Avg {e} edges & {nd} nodes per query (32-query total ÷ 32)",
    "note.formula": "Amortized = query_us + (build_ms × 1000) / N   |   Break-even = ceil((build_ms × 1000) / (scan_us − index_us))",
    "note.querySub": "{target} · {kind} · {dist} · {shapes} shapes · Lower is faster ({scale} axis)",
    "note.amortSub": "Vertical marker at N = {n} queries. Build cost is amortized over N queries; scan baselines have 0 ms build.",
    "note.workSub": "Mean per query = nodes_32 / 32 and edges_32 / 32. Independent of CPU clock jitter.",
    "note.scaleSub": "Measured query latency (µs/q) across available shape counts for {target} · {kind} · {dist}.",
    "note.crossSub": "The archive includes one sample size for this distribution ({shapes} shapes). Compare the three runtimes at that size.",
    "note.queryFoot": "Archived median of 5 batches × 32 queries. Closest-edge only; containment & intersection still use S2 covering.",
    "note.amortFoot": "Model estimate: query_us + build_ms × 1000 / N. Excludes memory pressure, GC, and startup cost.",
    "note.workFoot": "An independent JavaScript reference checked 11,424 query results. The largest angular difference was 8.47e-16 rad.",
    "note.scaleFoot": "Build time (ms) shown in labels/table. Only combinations present in m25-index.csv are plotted.",
    "verdict.win": "{target} · {kind} · {dist} ({shapes} shapes) — A query takes {q} µs with the adaptive index. {bestScanName} takes {x}× as long ({b} µs) and Fixed L12 takes {l12x}× as long ({l12} µs). Across {n} queries, the adaptive index costs {a} µs per query including the build.",
    "verdict.lose": "{target} · {kind} · {dist} ({shapes} shapes) — A query takes {q} µs with the adaptive index and {b} µs with {bestScanName}. The scan is at least as fast and avoids the {build} ms index build.",
    "verdict.scope": "These timings apply to closest-edge queries on this dataset. Containment and intersection use S2 cell coverings (L12 by default).",
    "err.load": "Failed to load archived CSV benchmark data: {msg}",
    "small.32.global": "32 Global pts",
    "small.32.local": "32 Local pts",
    "small.100.global": "100 Global pts",
    "small.100.local": "100 Local pts",
  },
  zh: {
    "doc.title": "MoonS2 性能基准实验室",
    "nav.home": "概览",
    "nav.studio": "工作台",
    "nav.indexLab": "索引实验室",
    "nav.geometry": "几何运算",
    "nav.benchmarks": "性能基准",
    "sheet.observatory": "观测夜",
    "sheet.cyanotype": "青蓝图",
    "sheet.parchment": "羊皮卷",
    "bench.archiveBadge": "M2.5 归档实测",
    "bench.title": "M2.5 空间索引性能实验室",
    "bench.lead": "比较 JS、WASM-GC 和 Native 的最近边查询耗时。图表采用归档 CSV 中的 357 行基准数据和 72 行小集合对照数据，不在浏览器中重新计时。",
    "bench.dlMain": "下载 m25-index.csv",
    "bench.dlSmall": "下载 m25-small.csv",
    "filter.target": "执行目标",
    "filter.kind": "数据形状",
    "filter.dist": "空间分布",
    "filter.shapes": "数据规模",
    "filter.scale": "坐标轴刻度",
    "scale.linear": "线性轴",
    "scale.log": "对数轴",
    "reuse.label": "索引复用次数 N（每次建库后重复查询次数）",
    "chart.queryTitle": "单次查询耗时对比（µs/次）",
    "chart.amortTitle": "建库摊销成本与复用收益曲线（µs/次 vs N）",
    "chart.workTitle": "单次平均检查边数与访问节点数",
    "chart.scaleTitle": "不同数据规模下的性能变化与建库成本",
    "chart.crossTargetTitle": "三端执行目标实测对比（JS / WASM-GC / Native）",
    "scope.title": "性能方法含义与适用边界",
    "small.title": "小集合回退对照（m25-small.csv）",
    "small.desc": "通过公开查询包装强制对比扫描与建树，取三轮中位数的中位数（µs/次），说明为何在 ≤32 点时回退全扫。",
    "small.colSet": "数据集",
    "table.title": "当前场景归档原始数据",
    "table.showAll": "显示全部 357 行主矩阵",
    "col.target": "目标",
    "col.scenario": "场景",
    "col.method": "方法",
    "col.mode": "路径",
    "col.build": "建库 (ms)",
    "col.query": "查询 (µs)",
    "col.splits": "分裂数",
    "col.leaf": "叶峰值",
    "col.nodes": "节点/次",
    "col.edges": "检查边/次",
    "footer.note": "MoonS2 · 纯 MoonBit 球面几何与自适应空间索引 · Apache-2.0",
    "lang.switch": "EN",
    "target.js": "JS",
    "target.wasm-gc": "WASM-GC",
    "target.native": "Native（离线本机）",
    "kind.point": "点云",
    "kind.line": "折线（8 边）",
    "kind.hole": "带孔多边形",
    "kind.mixed": "混合形状",
    "dist.local": "局部密集",
    "dist.global": "全球分散",
    "dist.hotspot": "混合热点",
    "dist.identical": "完全重合点",
    "method.adaptive": "自适应 BVH",
    "method.fixed20": "固定 L20",
    "method.fixed12": "固定 L12",
    "method.optimized": "优化全扫",
    "method.chord": "弦长²全扫（仅点）",
    "method.scan": "普通精确全扫",
    "desc.adaptive": "面向最近边查询的三维 XYZ 包围盒树；纯点 ≤32 或混合 ≤16 条边时自动回退线性扫描。",
    "desc.fixed20": "M2 固定 L20 S2 单元优先队列。可拆开局部点群，但在稀疏全球分布下加深单元路径。",
    "desc.fixed12": "M2 固定 L12 S2 单元优先队列。局部 5,000 点可能全部落入同一个 L12 桶内。",
    "desc.optimized": "零建库全扫：点用近并列复核线性扫描，线面以平方弦长预过滤后再算精确角距。",
    "desc.chord": "点专用强基线（直接比 Δx²+Δy²+Δz²）。不适用于线面，且近对跖场景存在精度上限，非全几何通用算法。",
    "desc.scan": "零建库全扫：逐边调用公开精确角距函数 point_to_edge_distance_radians。",
    "kpi.adaptiveQuery": "自适应单次查询",
    "kpi.buildCost": "自适应建库耗时",
    "kpi.amortized": "复用 N={n} 次摊销",
    "kpi.breakeven": "相对最快全扫回本次数",
    "kpi.noBreakeven": "无有限回本次数",
    "kpi.noBreakevenSub": "当前最快全扫（{base} µs）≤ 自适应查询（{q} µs）",
    "kpi.breakevenSub": "对照 {method}（{base} µs/次）；需复用 {n} 次抵消 {b} ms 建库",
    "kpi.workSub": "分裂 {s} 次 · 叶峰值 {l} · 路径 {m}",
    "kpi.edgesSub": "单次平均检查 {e} 边、访问 {nd} 节点（32 次合计 ÷ 32）",
    "note.formula": "摊销成本 = 查询耗时(µs) + 建库耗时(ms) × 1000 ÷ N   |   回本次数 = ceil(建库耗时(ms) × 1000 ÷ (全扫耗时 − 索引查询耗时))",
    "note.querySub": "{target} · {kind} · {dist} · {shapes} 个形状 · 越短越快（{scale}）",
    "note.amortSub": "竖线标出当前复用次数 N = {n}。建库成本随 N 摊销，全扫方法建库为 0 ms。",
    "note.workSub": "单次均值 = nodes_32 ÷ 32 与 edges_32 ÷ 32（不受单次时钟抖动影响）。",
    "note.scaleSub": "{target} · {kind} · {dist} 在 CSV 实测各规模下的查询耗时变化（µs/次）。",
    "note.crossSub": "这组数据只有一种规模（{shapes} 个形状）。图中比较 JS、WASM-GC 和 Native 在此规模下的查询耗时。",
    "note.queryFoot": "归档 5 批 × 32 次查询中位数。仅代表最近边查询，不包含点包含与多边形相交。",
    "note.amortFoot": "摊销为模型估算（query_us + build_ms × 1000 / N），未计内存压力、GC 与启动开销。",
    "note.workFoot": "主表中的 11,424 条查询结果均与独立的 JavaScript 实现逐项核对，最大角距差为 8.47e-16 rad。",
    "note.scaleFoot": "仅绘制 m25-index.csv 实际存在的组合；建库耗时（ms）详见下方数据表。",
    "verdict.win": "在 {target} · {kind} · {dist}（{shapes} 个形状）中，自适应索引每次查询耗时 {q} µs。{bestScanName} 耗时 {b} µs（{x} 倍），固定 L12 耗时 {l12} µs（{l12x} 倍）。将建索引时间分摊到 {n} 次查询后，自适应索引平均每次耗时 {a} µs。",
    "verdict.lose": "在 {target} · {kind} · {dist}（{shapes} 个形状）中，自适应索引每次查询耗时 {q} µs，{bestScanName} 耗时 {b} µs。直接扫描的耗时相同或更短，还能省去 {build} ms 的建索引时间。",
    "verdict.scope": "以上耗时仅适用于这组数据的最近边查询。包含和相交查询使用 S2 单元覆盖（默认 L12）。",
    "err.load": "加载归档基准 CSV 失败：{msg}",
    "small.32.global": "32 全球点",
    "small.32.local": "32 局部点",
    "small.100.global": "100 全球点",
    "small.100.local": "100 局部点",
  },
};

function parseCsv(text) {
  const lines = text.trim().split(/\r?\n/);
  if (lines.length < 2) throw new Error("CSV has no data rows");
  const headers = lines[0].split(",");
  const rows = [];
  for (let i = 1; i < lines.length; i++) {
    const line = lines[i].trim();
    if (!line) continue;
    const cols = line.split(",");
    if (cols.length !== headers.length) {
      throw new Error(`Malformed CSV row ${i + 1}`);
    }
    const obj = {};
    for (let j = 0; j < headers.length; j++) {
      obj[headers[j]] = cols[j];
    }
    rows.push(obj);
  }
  return rows;
}

function median(arr) {
  const sorted = arr.slice().sort((a, b) => a - b);
  const mid = Math.floor(sorted.length / 2);
  return sorted.length % 2 === 1 ? sorted[mid] : (sorted[mid - 1] + sorted[mid]) * 0.5;
}

function fmtNum(v, digits = 3) {
  if (!Number.isFinite(v)) return "—";
  if (v === 0) return "0";
  if (Math.abs(v) >= 1000) return v.toLocaleString("en-US", { maximumFractionDigits: 1 });
  if (Math.abs(v) >= 100) return v.toFixed(1);
  if (Math.abs(v) >= 10) return v.toFixed(2);
  return v.toFixed(digits);
}

function amortizedCost(buildMs, queryUs, n) {
  return queryUs + (buildMs * 1000) / Math.max(1, n);
}

function computeBreakEven(buildMs, indexQueryUs, baselineQueryUs) {
  if (!Number.isFinite(buildMs) || !Number.isFinite(indexQueryUs) || !Number.isFinite(baselineQueryUs)) {
    return null;
  }
  const diff = baselineQueryUs - indexQueryUs;
  if (diff <= 0) return null;
  if (buildMs <= 0) return 1;
  return Math.ceil((buildMs * 1000) / diff);
}

function cssVar(name) {
  return getComputedStyle(document.documentElement).getPropertyValue(name).trim();
}

function methodColor(method) {
  return cssVar(`--chart-${method}`) || cssVar("--color-accent");
}

class BenchmarkExplorer {
  constructor() {
    this.lang = readInitialLang();
    this.sheet = readInitialSheet();
    this.rows = [];
    this.smallRows = [];
    this.manifest = null;

    this.state = {
      target: "wasm-gc",
      kind: "point",
      distribution: "local",
      shapes: 5000,
      scale: "log",
      reuseN: 1024,
      showAllRows: false,
    };

    this._applySheet = bindSheetButtons((s) => {
      this.sheet = s;
      syncNavLinks(this.lang, this.sheet);
      if (this.rows.length) this.render();
    });

    this._initUi();
    this._loadData();
  }

  t(key, args = {}) {
    const dict = I18N[this.lang] || I18N.en;
    let s = dict[key] ?? I18N.en[key] ?? key;
    for (const [k, v] of Object.entries(args)) {
      s = s.replaceAll(`{${k}}`, String(v));
    }
    return s;
  }

  _initUi() {
    this._applySheet(this.sheet, false);
    this._applyLang(this.lang, false);

    document.getElementById("lang-toggle").addEventListener("click", () => {
      this._applyLang(this.lang === "zh" ? "en" : "zh", true);
      if (this.rows.length) this.render();
    });

    for (const btn of document.querySelectorAll("[data-scale]")) {
      btn.addEventListener("click", () => {
        this.state.scale = btn.dataset.scale;
        document.getElementById("scale-linear").setAttribute("aria-pressed", String(this.state.scale === "linear"));
        document.getElementById("scale-log").setAttribute("aria-pressed", String(this.state.scale === "log"));
        this.render();
      });
    }

    const slider = document.getElementById("slider-reuse-n");
    const numIn = document.getElementById("input-reuse-n");
    const syncReuse = (n, fromSlider = false) => {
      const clamped = Math.max(1, Math.min(1000000, Math.round(n)));
      this.state.reuseN = clamped;
      numIn.value = String(clamped);
      if (!fromSlider) {
        slider.value = String(Math.min(4.69897, Math.max(0, Math.log10(clamped))));
      }
      for (const b of document.querySelectorAll("[data-reuse]")) {
        b.setAttribute("aria-pressed", String(Number(b.dataset.reuse) === clamped));
      }
      this.render();
    };

    slider.addEventListener("input", () => {
      const n = Math.round(Math.pow(10, Number(slider.value)));
      syncReuse(n, true);
    });
    numIn.addEventListener("input", () => {
      const v = Number.parseInt(numIn.value, 10);
      if (Number.isFinite(v) && v >= 1) syncReuse(v, false);
    });
    numIn.addEventListener("change", () => {
      const v = Number.parseInt(numIn.value, 10);
      syncReuse(Number.isFinite(v) && v >= 1 ? v : 1024, false);
    });
    for (const b of document.querySelectorAll("[data-reuse]")) {
      b.addEventListener("click", () => syncReuse(Number(b.dataset.reuse), false));
    }

    document.getElementById("toggle-all-rows").addEventListener("change", (ev) => {
      this.state.showAllRows = ev.target.checked;
      this._renderTable();
    });
  }

  _applyLang(lang, persist) {
    this.lang = persist ? persistLang(lang) : ((document.documentElement.lang = lang === "zh" ? "zh-CN" : "en"), lang);
    document.title = this.t("doc.title");
    for (const el of document.querySelectorAll("[data-i18n]")) {
      el.textContent = this.t(el.dataset.i18n);
    }
    document.getElementById("lang-toggle").textContent = this.t("lang.switch");
    syncNavLinks(this.lang, this.sheet);
  }

  async _loadData() {
    const errEl = document.getElementById("bench-error");
    try {
      const [mainResp, smallResp, manResp] = await Promise.all([
        fetch("./data/m25-index.csv", { cache: "no-store" }),
        fetch("./data/m25-small.csv", { cache: "no-store" }),
        fetch("./data/manifest.json", { cache: "no-store" }),
      ]);
      if (!mainResp.ok) throw new Error(`m25-index.csv HTTP ${mainResp.status}`);
      if (!smallResp.ok) throw new Error(`m25-small.csv HTTP ${smallResp.status}`);
      const [mainTxt, smallTxt] = await Promise.all([mainResp.text(), smallResp.text()]);
      this.manifest = manResp.ok ? await manResp.json() : null;

      this.rows = parseCsv(mainTxt).map((r) => ({
        target: r.target,
        kind: r.kind,
        distribution: r.distribution,
        shapes: Number(r.shapes),
        method: r.method,
        build_ms: Number(r.build_ms),
        query_us: Number(r.query_us),
        amortized_1024_us: Number(r.amortized_1024_us),
        mode: r.mode,
        splits: Number(r.splits),
        max_leaf_blocks: Number(r.max_leaf_blocks),
        nodes_32: Number(r.nodes_32),
        edges_32: Number(r.edges_32),
      }));

      this.smallRows = parseCsv(smallTxt).map((r) => ({
        target: r.target,
        area: r.area,
        shapes: Number(r.shapes),
        mode: r.mode,
        query_us: Number(r.query_us),
        round: Number(r.round),
      }));

      if (this.rows.length !== 357) {
        throw new Error(`Expected 357 matrix rows, loaded ${this.rows.length}`);
      }
      if (this.smallRows.length !== 72) {
        throw new Error(`Expected 72 small-set ablation rows, loaded ${this.smallRows.length}`);
      }
      errEl.hidden = true;
      this._coerceValidCombo();
      this.render();
      window.__MOONS2_BENCH__ = {
        getState: () => ({ ...this.state }),
        getRowCount: () => this.rows.length,
        getSmallRowCount: () => this.smallRows.length,
        setScenario: (partial) => {
          Object.assign(this.state, partial);
          this._coerceValidCombo();
          this.render();
        },
      };
    } catch (err) {
      errEl.textContent = this.t("err.load", { msg: String(err?.message || err) });
      errEl.hidden = false;
    }
  }

  _availableTargets() {
    return ["wasm-gc", "js", "native"].filter((t) => this.rows.some((r) => r.target === t));
  }

  _availableKinds() {
    return ["point", "line", "hole", "mixed"].filter((k) =>
      this.rows.some((r) => r.target === this.state.target && r.kind === k)
    );
  }

  _availableDists() {
    return ["local", "global", "hotspot", "identical"].filter((d) =>
      this.rows.some(
        (r) => r.target === this.state.target && r.kind === this.state.kind && r.distribution === d
      )
    );
  }

  _availableShapes() {
    const vals = new Set(
      this.rows
        .filter(
          (r) =>
            r.target === this.state.target &&
            r.kind === this.state.kind &&
            r.distribution === this.state.distribution
        )
        .map((r) => r.shapes)
    );
    return [...vals].sort((a, b) => a - b);
  }

  _coerceValidCombo() {
    const targets = this._availableTargets();
    if (!targets.includes(this.state.target)) this.state.target = targets[0];
    const kinds = this._availableKinds();
    if (!kinds.includes(this.state.kind)) this.state.kind = kinds[0];
    const dists = this._availableDists();
    if (!dists.includes(this.state.distribution)) this.state.distribution = dists[0];
    const shapes = this._availableShapes();
    if (!shapes.includes(this.state.shapes)) this.state.shapes = shapes[shapes.length - 1];
  }

  _currentScenarioRows() {
    const map = new Map();
    for (const r of this.rows) {
      if (
        r.target === this.state.target &&
        r.kind === this.state.kind &&
        r.distribution === this.state.distribution &&
        r.shapes === this.state.shapes
      ) {
        map.set(r.method, r);
      }
    }
    return METHOD_ORDER.filter((m) => map.has(m)).map((m) => map.get(m));
  }

  render() {
    if (!this.rows.length) return;
    this._renderFilters();
    const scenarioRows = this._currentScenarioRows();
    this._renderKpis(scenarioRows);
    this._renderQueryChart(scenarioRows);
    this._renderAmortChart(scenarioRows);
    this._renderWorkChart(scenarioRows);
    this._renderScaleOrCrossChart();
    this._renderInsights(scenarioRows);
    this._renderSmallTable();
    this._renderTable();
    this._renderProvenance();
  }

  _renderFilters() {
    const renderSeg = (id, items, active, labelFn, onPick) => {
      const el = document.getElementById(id);
      const sig = items.join("|");
      const existingBtns = Array.from(el.querySelectorAll("button.seg-btn"));
      if (el.dataset.sig === sig && existingBtns.length === items.length) {
        // Update in place to preserve keyboard focus across interactions
        existingBtns.forEach((btn, idx) => {
          btn.setAttribute("aria-pressed", String(items[idx] === active));
          btn.textContent = labelFn(items[idx]);
        });
        return;
      }
      el.dataset.sig = sig;
      el.innerHTML = "";
      for (const item of items) {
        const btn = document.createElement("button");
        btn.type = "button";
        btn.className = "seg-btn";
        btn.setAttribute("aria-pressed", String(item === active));
        btn.textContent = labelFn(item);
        btn.addEventListener("click", () => {
          onPick(item);
          this._coerceValidCombo();
          this.render();
        });
        el.append(btn);
      }
    };

    renderSeg("filter-target", this._availableTargets(), this.state.target, (v) => this.t(`target.${v}`), (v) => {
      this.state.target = v;
    });
    renderSeg("filter-kind", this._availableKinds(), this.state.kind, (v) => this.t(`kind.${v}`), (v) => {
      this.state.kind = v;
    });
    renderSeg("filter-dist", this._availableDists(), this.state.distribution, (v) => this.t(`dist.${v}`), (v) => {
      this.state.distribution = v;
    });
    renderSeg(
      "filter-shapes",
      this._availableShapes(),
      this.state.shapes,
      (v) => v.toLocaleString("en-US"),
      (v) => {
        this.state.shapes = v;
      }
    );

    // Keep scale buttons and reuse controls strictly synchronized with state
    document.getElementById("scale-linear").setAttribute("aria-pressed", String(this.state.scale === "linear"));
    document.getElementById("scale-log").setAttribute("aria-pressed", String(this.state.scale === "log"));
    const numIn = document.getElementById("input-reuse-n");
    if (document.activeElement !== numIn) {
      numIn.value = String(this.state.reuseN);
    }
    const slider = document.getElementById("slider-reuse-n");
    if (document.activeElement !== slider) {
      slider.value = String(Math.min(4.69897, Math.max(0, Math.log10(Math.max(1, this.state.reuseN)))));
    }
    for (const b of document.querySelectorAll("[data-reuse]")) {
      b.setAttribute("aria-pressed", String(Number(b.dataset.reuse) === this.state.reuseN));
    }

    document.getElementById("reuse-formula").textContent = this.t("note.formula");
  }

  _fastestScan(rows) {
    const scans = rows.filter((r) => r.method === "scan" || r.method === "optimized" || r.method === "chord");
    if (!scans.length) return null;
    return scans.reduce((best, r) => (r.query_us < best.query_us ? r : best), scans[0]);
  }

  _renderKpis(rows) {
    const el = document.getElementById("kpi-strip");
    const adap = rows.find((r) => r.method === "adaptive");
    const bestScan = this._fastestScan(rows);
    if (!adap) {
      el.innerHTML = "";
      return;
    }

    const n = this.state.reuseN;
    const amort = amortizedCost(adap.build_ms, adap.query_us, n);
    const be = bestScan ? computeBreakEven(adap.build_ms, adap.query_us, bestScan.query_us) : null;
    const avgEdges = adap.edges_32 / QUERIES_PER_ROW;
    const avgNodes = adap.nodes_32 / QUERIES_PER_ROW;

    const cards = [
      {
        label: this.t("kpi.adaptiveQuery"),
        value: `${fmtNum(adap.query_us)} µs`,
        tone: bestScan && adap.query_us < bestScan.query_us ? "good" : "warn",
        sub: this.t("kpi.edgesSub", { e: fmtNum(avgEdges, 2), nd: fmtNum(avgNodes, 2) }),
      },
      {
        label: this.t("kpi.buildCost"),
        value: `${fmtNum(adap.build_ms)} ms`,
        tone: "muted",
        sub: this.t("kpi.workSub", { s: adap.splits, l: adap.max_leaf_blocks, m: adap.mode }),
      },
      {
        label: this.t("kpi.amortized", { n: n.toLocaleString("en-US") }),
        value: `${fmtNum(amort)} µs/q`,
        tone: bestScan && amort < bestScan.query_us ? "good" : "warn",
        sub: bestScan
          ? `${this.t(`method.${bestScan.method}`)}: ${fmtNum(bestScan.query_us)} µs/q (0 ms build)`
          : "",
      },
      {
        label: this.t("kpi.breakeven"),
        value: be !== null ? `${be.toLocaleString("en-US")}×` : this.t("kpi.noBreakeven"),
        tone: be !== null ? "good" : "warn",
        sub:
          be !== null && bestScan
            ? this.t("kpi.breakevenSub", {
                method: this.t(`method.${bestScan.method}`),
                base: fmtNum(bestScan.query_us),
                n: be.toLocaleString("en-US"),
                b: fmtNum(adap.build_ms),
              })
            : bestScan
              ? this.t("kpi.noBreakevenSub", { base: fmtNum(bestScan.query_us), q: fmtNum(adap.query_us) })
              : "",
      },
    ];

    el.innerHTML = cards
      .map(
        (c) => `
      <div class="kpi-card">
        <span class="kpi-label">${c.label}</span>
        <span class="kpi-value" data-tone="${c.tone}">${c.value}</span>
        <span class="kpi-sub">${c.sub}</span>
      </div>`
      )
      .join("");
  }

  _renderQueryChart(rows) {
    const container = document.getElementById("chart-query");
    const isLog = this.state.scale === "log";
    document.getElementById("chart-query-sub").textContent = this.t("note.querySub", {
      target: this.t(`target.${this.state.target}`),
      kind: this.t(`kind.${this.state.kind}`),
      dist: this.t(`dist.${this.state.distribution}`),
      shapes: this.state.shapes.toLocaleString("en-US"),
      scale: this.t(`scale.${this.state.scale}`),
    });
    document.getElementById("chart-query-note").textContent = this.t("note.queryFoot");

    const W = 580;
    const rowH = 38;
    const padL = 132;
    const padR = 96;
    const padT = 14;
    const padB = 34;
    const H = padT + rows.length * rowH + padB;
    const plotW = W - padL - padR;

    const vals = rows.map((r) => r.query_us).filter((v) => v > 0);
    const minVal = Math.max(0.05, Math.min(...vals) * 0.6);
    const maxVal = Math.max(...vals) * 1.15;

    const xOf = (v) => {
      if (isLog) {
        const lo = Math.log10(minVal);
        const hi = Math.log10(maxVal);
        return padL + ((Math.log10(Math.max(minVal, v)) - lo) / Math.max(0.1, hi - lo)) * plotW;
      }
      return padL + (v / maxVal) * plotW;
    };

    const gridColor = cssVar("--chart-grid");
    const ink = cssVar("--color-ink");
    const muted = cssVar("--color-muted");
    const mono = cssVar("--font-outlier");

    // Grid ticks
    const ticks = [];
    if (isLog) {
      const pMin = Math.floor(Math.log10(minVal));
      const pMax = Math.ceil(Math.log10(maxVal));
      for (let p = pMin; p <= pMax; p++) {
        const v = Math.pow(10, p);
        if (v >= minVal * 0.99 && v <= maxVal * 1.01) ticks.push(v);
      }
    } else {
      for (let i = 0; i <= 4; i++) ticks.push((maxVal * i) / 4);
    }

    const tickSvg = ticks
      .map((tv) => {
        const x = xOf(tv);
        return `
          <line x1="${x.toFixed(1)}" y1="${padT}" x2="${x.toFixed(1)}" y2="${H - padB}" stroke="${gridColor}" stroke-width="1"/>
          <text x="${x.toFixed(1)}" y="${H - 12}" text-anchor="middle" fill="${muted}" font-family="${mono}" font-size="11">${fmtNum(tv, 2)}</text>`;
      })
      .join("");

    const barsSvg = rows
      .map((r, i) => {
        const y = padT + i * rowH + 6;
        const bh = 22;
        const x1 = xOf(r.query_us);
        const bw = Math.max(4, x1 - padL);
        const col = methodColor(r.method);
        const isAdap = r.method === "adaptive";
        return `
          <g>
            <text x="${padL - 10}" y="${y + bh / 2 + 4}" text-anchor="end" fill="${isAdap ? ink : muted}" font-weight="${isAdap ? "600" : "500"}" font-size="12">${this.t(`method.${r.method}`)}</text>
            <rect x="${padL}" y="${y}" width="${bw.toFixed(1)}" height="${bh}" rx="3" fill="${col}" fill-opacity="${isAdap ? "0.95" : "0.78"}"/>
            <text x="${(padL + bw + 7).toFixed(1)}" y="${y + bh / 2 + 4}" fill="${ink}" font-family="${mono}" font-size="11.5" font-weight="${isAdap ? "600" : "500"}">${fmtNum(r.query_us)} µs</text>
          </g>`;
      })
      .join("");

    container.innerHTML = `<svg viewBox="0 0 ${W} ${H}" role="img" aria-label="${this.t("chart.queryTitle")}">
      ${tickSvg}
      <line x1="${padL}" y1="${padT}" x2="${padL}" y2="${H - padB}" stroke="${muted}" stroke-width="1" opacity="0.6"/>
      ${barsSvg}
    </svg>`;
  }

  _renderAmortChart(rows) {
    const container = document.getElementById("chart-amort");
    const nNow = this.state.reuseN;
    document.getElementById("chart-amort-sub").textContent = this.t("note.amortSub", {
      n: nNow.toLocaleString("en-US"),
    });
    document.getElementById("chart-amort-note").textContent = this.t("note.amortFoot");

    const W = 580;
    const H = 264;
    const padL = 62;
    const padR = 24;
    const padT = 18;
    const padB = 36;
    const plotW = W - padL - padR;
    const plotH = H - padT - padB;

    const nSamples = [];
    const nMin = 1;
    // Dynamically extend horizontal upper bound when user enters N > 50,000 so marker stays strictly on curve
    const nMax = nNow > 50000 ? Math.pow(10, Math.ceil(Math.log10(nNow))) : 50000;
    for (let i = 0; i <= 54; i++) {
      nSamples.push(Math.pow(10, (Math.log10(nMax) * i) / 54));
    }

    // Plot key comparable curves: adaptive, fixed12, fixed20, and fastest scan (+ optimized if distinct)
    const showMethods = [];
    for (const m of ["adaptive", "fixed20", "fixed12"]) {
      const r = rows.find((x) => x.method === m);
      if (r) showMethods.push({ row: r, dashed: false });
    }
    const bestScan = this._fastestScan(rows);
    if (bestScan) showMethods.push({ row: bestScan, dashed: true });
    const scanRow = rows.find((x) => x.method === "scan");
    if (scanRow && (!bestScan || scanRow.method !== bestScan.method)) {
      showMethods.push({ row: scanRow, dashed: true });
    }

    const allY = [];
    for (const { row } of showMethods) {
      for (const n of nSamples) {
        allY.push(amortizedCost(row.build_ms, row.query_us, n));
      }
    }
    const yMin = Math.max(0.05, Math.min(...allY) * 0.7);
    const yMax = Math.max(...allY) * 1.15;
    const isLog = this.state.scale === "log";

    const xOfN = (n) => padL + (Math.log10(Math.max(nMin, Math.min(nMax, n))) / Math.log10(nMax)) * plotW;
    const yOfV = (v) => {
      if (isLog) {
        const lo = Math.log10(yMin);
        const hi = Math.log10(yMax);
        const frac = (Math.log10(Math.max(yMin, v)) - lo) / Math.max(0.1, hi - lo);
        return padT + (1 - frac) * plotH;
      }
      return padT + (1 - Math.min(1, v / yMax)) * plotH;
    };

    const gridColor = cssVar("--chart-grid");
    const muted = cssVar("--color-muted");
    const ink = cssVar("--color-ink");
    const accent = cssVar("--color-accent");
    const mono = cssVar("--font-outlier");

    const xTicks = nMax > 50000 ? [1, 10, 100, 1000, 10000, 100000, nMax].filter((v, i, a) => v <= nMax && a.indexOf(v) === i) : [1, 10, 100, 1000, 10000, 50000];
    const xGrid = xTicks
      .map((tv) => {
        const x = xOfN(tv);
        const lbl = tv >= 1000000 ? `${tv / 1000000}M` : tv >= 1000 ? `${tv / 1000}k` : String(tv);
        return `<line x1="${x.toFixed(1)}" y1="${padT}" x2="${x.toFixed(1)}" y2="${H - padB}" stroke="${gridColor}" stroke-width="1"/>
          <text x="${x.toFixed(1)}" y="${H - 12}" text-anchor="middle" fill="${muted}" font-family="${mono}" font-size="11">N=${lbl}</text>`;
      })
      .join("");

    const yTicks = [];
    if (isLog) {
      for (let p = Math.floor(Math.log10(yMin)); p <= Math.ceil(Math.log10(yMax)); p++) {
        const v = Math.pow(10, p);
        if (v >= yMin * 0.9 && v <= yMax * 1.05) yTicks.push(v);
      }
    } else {
      for (let i = 0; i <= 4; i++) yTicks.push((yMax * i) / 4);
    }

    const yGrid = yTicks
      .map((tv) => {
        const y = yOfV(tv);
        return `<line x1="${padL}" y1="${y.toFixed(1)}" x2="${W - padR}" y2="${y.toFixed(1)}" stroke="${gridColor}" stroke-width="1"/>
          <text x="${padL - 8}" y="${(y + 4).toFixed(1)}" text-anchor="end" fill="${muted}" font-family="${mono}" font-size="11">${fmtNum(tv, 1)}</text>`;
      })
      .join("");

    const curvesSvg = showMethods
      .map(({ row, dashed }) => {
        const pts = nSamples
          .map((n) => `${xOfN(n).toFixed(1)},${yOfV(amortizedCost(row.build_ms, row.query_us, n)).toFixed(1)}`)
          .join(" ");
        const col = methodColor(row.method);
        const w = row.method === "adaptive" ? 2.6 : 1.7;
        return `<polyline fill="none" stroke="${col}" stroke-width="${w}" ${dashed ? 'stroke-dasharray="5 4"' : ""} points="${pts}"/>`;
      })
      .join("");

    // Current N vertical marker + adaptive dot
    const xNow = xOfN(Math.min(nMax, nNow));
    const adap = rows.find((r) => r.method === "adaptive");
    let markerSvg = `<line x1="${xNow.toFixed(1)}" y1="${padT}" x2="${xNow.toFixed(1)}" y2="${H - padB}" stroke="${accent}" stroke-width="1.3" stroke-dasharray="3 3"/>`;
    if (adap) {
      const yNow = yOfV(amortizedCost(adap.build_ms, adap.query_us, nNow));
      markerSvg += `<circle cx="${xNow.toFixed(1)}" cy="${yNow.toFixed(1)}" r="4.5" fill="${accent}" stroke="${ink}" stroke-width="1.2"/>`;
    }

    // Break-even marker if within range
    if (adap && bestScan) {
      const be = computeBreakEven(adap.build_ms, adap.query_us, bestScan.query_us);
      if (be !== null && be >= nMin && be <= nMax) {
        const xBe = xOfN(be);
        const yBe = yOfV(bestScan.query_us);
        markerSvg += `<circle cx="${xBe.toFixed(1)}" cy="${yBe.toFixed(1)}" r="4.5" fill="none" stroke="${ink}" stroke-width="1.8"/>`;
      }
    }

    const legendHtml = `<div class="chart-legend">${showMethods
      .map(({ row, dashed }) => {
        const col = methodColor(row.method);
        return `<span class="chart-legend-item"><i class="chart-swatch ${dashed ? "dashed" : ""}" style="background:${col};color:${col}"></i>${this.t(`method.${row.method}`)}</span>`;
      })
      .join("")}</div>`;

    container.innerHTML = `<svg viewBox="0 0 ${W} ${H}" role="img" aria-label="${this.t("chart.amortTitle")}">
      ${xGrid}${yGrid}${curvesSvg}${markerSvg}
    </svg>${legendHtml}`;
  }

  _renderWorkChart(rows) {
    const container = document.getElementById("chart-work");
    document.getElementById("chart-work-sub").textContent = this.t("note.workSub");
    document.getElementById("chart-work-note").textContent = this.t("note.workFoot");

    const W = 580;
    const rowH = 38;
    const padL = 132;
    const padR = 128;
    const padT = 14;
    const padB = 34;
    const H = padT + rows.length * rowH + padB;
    const plotW = W - padL - padR;

    const edgesList = rows.map((r) => r.edges_32 / QUERIES_PER_ROW);
    const nodesList = rows.map((r) => r.nodes_32 / QUERIES_PER_ROW);
    const maxVal = Math.max(10, ...edgesList, ...nodesList) * 1.15;
    const isLog = this.state.scale === "log";
    const logMin = 0.3; // Keep v=1 clearly distinct from v=0 on log scale

    const xOf = (v) => {
      if (v <= 0) return padL;
      if (isLog) {
        const lo = Math.log10(logMin);
        const hi = Math.log10(Math.max(10, maxVal));
        return padL + ((Math.log10(Math.max(logMin, v)) - lo) / Math.max(0.5, hi - lo)) * plotW;
      }
      return padL + (v / maxVal) * plotW;
    };

    const gridColor = cssVar("--chart-grid");
    const ink = cssVar("--color-ink");
    const muted = cssVar("--color-muted");
    const infoCol = cssVar("--color-info");
    const mono = cssVar("--font-outlier");

    const xTicks = [];
    if (isLog) {
      for (let p = 0; p <= Math.ceil(Math.log10(maxVal)); p++) {
        const tv = Math.pow(10, p);
        if (tv <= maxVal * 1.02) xTicks.push(tv);
      }
    } else {
      for (let i = 0; i <= 4; i++) xTicks.push((maxVal * i) / 4);
    }
    const xGrid = xTicks
      .map((tv) => {
        const x = xOf(tv);
        const lbl = tv >= 1000 ? `${(tv / 1000).toFixed(tv % 1000 === 0 ? 0 : 1)}k` : fmtNum(tv, 0);
        return `<line x1="${x.toFixed(1)}" y1="${padT}" x2="${x.toFixed(1)}" y2="${H - padB}" stroke="${gridColor}" stroke-width="1"/>
          <text x="${x.toFixed(1)}" y="${H - 12}" text-anchor="middle" fill="${muted}" font-family="${mono}" font-size="11">${lbl}</text>`;
      })
      .join("");

    const bars = rows
      .map((r, i) => {
        const eAvg = r.edges_32 / QUERIES_PER_ROW;
        const nAvg = r.nodes_32 / QUERIES_PER_ROW;
        const y = padT + i * rowH + 4;
        const ew = Math.max(4, xOf(eAvg) - padL);
        const nw = nAvg > 0 ? Math.max(4, xOf(nAvg) - padL) : 0;
        const col = methodColor(r.method);
        const isAdap = r.method === "adaptive";
        return `
          <g>
            <text x="${padL - 10}" y="${y + 16}" text-anchor="end" fill="${isAdap ? ink : muted}" font-weight="${isAdap ? "600" : "500"}" font-size="12">${this.t(`method.${r.method}`)}</text>
            <rect x="${padL}" y="${y + 2}" width="${ew.toFixed(1)}" height="12" rx="2" fill="${col}" fill-opacity="${isAdap ? "0.95" : "0.75"}"/>
            ${nw > 0 ? `<rect x="${padL}" y="${y + 16}" width="${nw.toFixed(1)}" height="8" rx="2" fill="${infoCol}" fill-opacity="0.72"/>` : ""}
            <text x="${(padL + Math.max(ew, nw) + 7).toFixed(1)}" y="${y + 16}" fill="${ink}" font-family="${mono}" font-size="11">${fmtNum(eAvg, 2)}e${nAvg > 0 ? ` / ${fmtNum(nAvg, 1)}n` : ""}</text>
          </g>`;
      })
      .join("");

    container.innerHTML = `<svg viewBox="0 0 ${W} ${H}" role="img" aria-label="${this.t("chart.workTitle")}">
      ${xGrid}
      <line x1="${padL}" y1="${padT}" x2="${padL}" y2="${H - padB}" stroke="${muted}" stroke-width="1" opacity="0.6"/>
      ${bars}
    </svg>
    <div class="chart-legend">
      <span class="chart-legend-item"><i class="chart-swatch" style="background:${cssVar("--color-accent")}"></i>${this.lang === "zh" ? "单次检查边数 (e)" : "Edges tested / query (e)"}</span>
      <span class="chart-legend-item"><i class="chart-swatch" style="background:${infoCol}"></i>${this.lang === "zh" ? "单次访问节点数 (n)" : "Nodes visited / query (n)"}</span>
    </div>`;
  }

  _renderScaleOrCrossChart() {
    const container = document.getElementById("chart-scale");
    const shapesList = this._availableShapes();
    const titleEl = document.getElementById("chart-scale-title");
    const subEl = document.getElementById("chart-scale-sub");
    document.getElementById("chart-scale-note").textContent = this.t("note.scaleFoot");

    const W = 580;
    const H = 264;
    const padL = 62;
    const padR = 24;
    const padT = 18;
    const padB = 36;
    const plotW = W - padL - padR;
    const plotH = H - padT - padB;
    const gridColor = cssVar("--chart-grid");
    const muted = cssVar("--color-muted");
    const ink = cssVar("--color-ink");
    const mono = cssVar("--font-outlier");
    const isLog = this.state.scale === "log";

    if (shapesList.length > 1) {
      titleEl.textContent = this.t("chart.scaleTitle");
      subEl.textContent = this.t("note.scaleSub", {
        target: this.t(`target.${this.state.target}`),
        kind: this.t(`kind.${this.state.kind}`),
        dist: this.t(`dist.${this.state.distribution}`),
      });

      const plotMethods = ["adaptive", "fixed20", "fixed12", "optimized", "chord", "scan"].filter((m) =>
        this.rows.some(
          (r) =>
            r.target === this.state.target &&
            r.kind === this.state.kind &&
            r.distribution === this.state.distribution &&
            r.method === m
        )
      );

      const ptsByMethod = plotMethods.map((m) => ({
        method: m,
        pts: shapesList
          .map((sh) =>
            this.rows.find(
              (r) =>
                r.target === this.state.target &&
                r.kind === this.state.kind &&
                r.distribution === this.state.distribution &&
                r.shapes === sh &&
                r.method === m
            )
          )
          .filter(Boolean),
      }));

      const allY = ptsByMethod.flatMap((g) => g.pts.map((r) => r.query_us)).filter((v) => v > 0);
      const yMin = Math.max(0.05, Math.min(...allY) * 0.7);
      const yMax = Math.max(...allY) * 1.15;

      const xOfIdx = (idx) => padL + (idx / Math.max(1, shapesList.length - 1)) * plotW;
      const yOfV = (v) => {
        if (isLog) {
          const lo = Math.log10(yMin);
          const hi = Math.log10(yMax);
          return padT + (1 - (Math.log10(Math.max(yMin, v)) - lo) / Math.max(0.1, hi - lo)) * plotH;
        }
        return padT + (1 - v / yMax) * plotH;
      };

      const xGrid = shapesList
        .map((sh, i) => {
          const x = xOfIdx(i);
          return `<line x1="${x.toFixed(1)}" y1="${padT}" x2="${x.toFixed(1)}" y2="${H - padB}" stroke="${gridColor}" stroke-width="1"/>
            <text x="${x.toFixed(1)}" y="${H - 12}" text-anchor="middle" fill="${sh === this.state.shapes ? ink : muted}" font-family="${mono}" font-size="11" font-weight="${sh === this.state.shapes ? "600" : "400"}">${sh.toLocaleString("en-US")}</text>`;
        })
        .join("");

      const yTicks = [];
      if (isLog) {
        for (let p = Math.floor(Math.log10(yMin)); p <= Math.ceil(Math.log10(yMax)); p++) {
          const v = Math.pow(10, p);
          if (v >= yMin * 0.9 && v <= yMax * 1.05) yTicks.push(v);
        }
      } else {
        for (let i = 0; i <= 4; i++) yTicks.push((yMax * i) / 4);
      }

      const yGrid = yTicks
        .map((tv) => {
          const y = yOfV(tv);
          return `<line x1="${padL}" y1="${y.toFixed(1)}" x2="${W - padR}" y2="${y.toFixed(1)}" stroke="${gridColor}" stroke-width="1"/>
            <text x="${padL - 8}" y="${(y + 4).toFixed(1)}" text-anchor="end" fill="${muted}" font-family="${mono}" font-size="11">${fmtNum(tv, 1)}</text>`;
        })
        .join("");

      const linesSvg = ptsByMethod
        .map(({ method, pts }) => {
          const col = methodColor(method);
          const poly = pts
            .map((r) => `${xOfIdx(shapesList.indexOf(r.shapes)).toFixed(1)},${yOfV(r.query_us).toFixed(1)}`)
            .join(" ");
          const dots = pts
            .map((r) => {
              const x = xOfIdx(shapesList.indexOf(r.shapes));
              const y = yOfV(r.query_us);
              return `<circle cx="${x.toFixed(1)}" cy="${y.toFixed(1)}" r="${method === "adaptive" ? 4 : 3}" fill="${col}"/>`;
            })
            .join("");
          const dashed = method === "scan" || method === "optimized" || method === "chord";
          return `<polyline fill="none" stroke="${col}" stroke-width="${method === "adaptive" ? 2.5 : 1.6}" ${dashed ? 'stroke-dasharray="5 4"' : ""} points="${poly}"/>${dots}`;
        })
        .join("");

      const legendHtml = `<div class="chart-legend">${plotMethods
        .map((m) => {
          const col = methodColor(m);
          const dashed = m === "scan" || m === "optimized" || m === "chord";
          return `<span class="chart-legend-item"><i class="chart-swatch ${dashed ? "dashed" : ""}" style="background:${col};color:${col}"></i>${this.t(`method.${m}`)}</span>`;
        })
        .join("")}</div>`;

      container.innerHTML = `<svg viewBox="0 0 ${W} ${H}" role="img" aria-label="${this.t("chart.scaleTitle")}">
        ${xGrid}${yGrid}${linesSvg}
      </svg>${legendHtml}`;
    } else {
      // Single-scale distribution (hotspot 5000 or identical 5000): cross-target grouped comparison
      titleEl.textContent = this.t("chart.crossTargetTitle");
      subEl.textContent = this.t("note.crossSub", { shapes: this.state.shapes.toLocaleString("en-US") });
      const targets = ["wasm-gc", "js", "native"];
      const crossRowsAll = this.rows.filter(
        (r) =>
          r.kind === this.state.kind &&
          r.distribution === this.state.distribution &&
          r.shapes === this.state.shapes
      );
      const methods = METHOD_ORDER.filter((m) => crossRowsAll.some((r) => r.method === m));
      const crossRows = crossRowsAll.filter((r) => methods.includes(r.method));
      const maxVal = Math.max(1, ...crossRows.map((r) => r.query_us)) * 1.15;
      const minVal = Math.max(0.04, Math.min(...crossRows.map((r) => r.query_us)) * 0.6);

      const yOfV = (v) => {
        if (isLog) {
          const lo = Math.log10(minVal);
          const hi = Math.log10(maxVal);
          return padT + (1 - (Math.log10(Math.max(minVal, v)) - lo) / Math.max(0.1, hi - lo)) * plotH;
        }
        return padT + (1 - v / maxVal) * plotH;
      };

      const yTicks = [];
      if (isLog) {
        for (let p = Math.floor(Math.log10(minVal)); p <= Math.ceil(Math.log10(maxVal)); p++) {
          const v = Math.pow(10, p);
          if (v >= minVal * 0.9 && v <= maxVal * 1.05) yTicks.push(v);
        }
      } else {
        for (let i = 0; i <= 4; i++) yTicks.push((maxVal * i) / 4);
      }
      const yGrid = yTicks
        .map((tv) => {
          const y = yOfV(tv);
          return `<line x1="${padL}" y1="${y.toFixed(1)}" x2="${W - padR}" y2="${y.toFixed(1)}" stroke="${gridColor}" stroke-width="1"/>
            <text x="${padL - 8}" y="${(y + 4).toFixed(1)}" text-anchor="end" fill="${muted}" font-family="${mono}" font-size="11">${fmtNum(tv, 2)}</text>`;
        })
        .join("");

      const groupW = plotW / targets.length;
      const barGap = 3;
      const barW = Math.min(22, Math.max(10, (groupW - 22 - barGap * (methods.length - 1)) / methods.length));
      const totalGroupBarsW = methods.length * barW + (methods.length - 1) * barGap;

      const bars = targets
        .map((tgt, gi) => {
          const gx = padL + gi * groupW + (groupW - totalGroupBarsW) * 0.5;
          const labelX = padL + gi * groupW + groupW * 0.5;
          const items = methods
            .map((m, mi) => {
              const r = crossRows.find((x) => x.target === tgt && x.method === m);
              if (!r) return "";
              const x = gx + mi * (barW + barGap);
              const y = yOfV(r.query_us);
              const bh = Math.max(3, H - padB - y);
              return `<rect x="${x.toFixed(1)}" y="${y.toFixed(1)}" width="${barW.toFixed(1)}" height="${bh.toFixed(1)}" rx="2" fill="${methodColor(m)}"><title>${tgt} · ${this.t(`method.${m}`)}: ${fmtNum(r.query_us)} µs</title></rect>`;
            })
            .join("");
          return `${items}<text x="${labelX.toFixed(1)}" y="${H - 12}" text-anchor="middle" fill="${tgt === this.state.target ? ink : muted}" font-family="${mono}" font-size="11.5" font-weight="${tgt === this.state.target ? "600" : "400"}">${this.t(`target.${tgt}`)}</text>`;
        })
        .join("");

      const legendHtml = `<div class="chart-legend">${methods
        .map((m) => `<span class="chart-legend-item"><i class="chart-swatch" style="background:${methodColor(m)}"></i>${this.t(`method.${m}`)}</span>`)
        .join("")}</div>`;

      container.innerHTML = `<svg viewBox="0 0 ${W} ${H}" role="img" aria-label="${this.t("chart.crossTargetTitle")}">
        ${yGrid}
        <line x1="${padL}" y1="${H - padB}" x2="${W - padR}" y2="${H - padB}" stroke="${muted}" stroke-width="1" opacity="0.6"/>
        ${bars}
      </svg>${legendHtml}`;
    }
  }

  _renderInsights(rows) {
    const guide = document.getElementById("method-guide");
    guide.innerHTML = METHOD_ORDER.map((m) => {
      const col = methodColor(m);
      return `<div class="method-row">
        <span class="method-tag"><i class="method-dot" style="background:${col}"></i>${this.t(`method.${m}`)}</span>
        <span class="method-desc">${this.t(`desc.${m}`)}</span>
      </div>`;
    }).join("");

    const adap = rows.find((r) => r.method === "adaptive");
    const fixed12 = rows.find((r) => r.method === "fixed12");
    const bestScan = this._fastestScan(rows);
    const box = document.getElementById("honesty-verdict");
    if (adap && bestScan) {
      const amort = amortizedCost(adap.build_ms, adap.query_us, this.state.reuseN);
      const isWin = adap.query_us < bestScan.query_us;
      const summary = isWin
        ? this.t("verdict.win", {
            target: this.t(`target.${this.state.target}`),
            kind: this.t(`kind.${this.state.kind}`),
            dist: this.t(`dist.${this.state.distribution}`),
            shapes: this.state.shapes.toLocaleString("en-US"),
            q: fmtNum(adap.query_us),
            bestScanName: this.t(`method.${bestScan.method}`),
            b: fmtNum(bestScan.query_us),
            x: (bestScan.query_us / adap.query_us).toFixed(1),
            l12: fixed12 ? fmtNum(fixed12.query_us) : "—",
            l12x: fixed12 ? (fixed12.query_us / adap.query_us).toFixed(1) : "—",
            n: this.state.reuseN.toLocaleString("en-US"),
            a: fmtNum(amort),
          })
        : this.t("verdict.lose", {
            target: this.t(`target.${this.state.target}`),
            kind: this.t(`kind.${this.state.kind}`),
            dist: this.t(`dist.${this.state.distribution}`),
            shapes: this.state.shapes.toLocaleString("en-US"),
            q: fmtNum(adap.query_us),
            bestScanName: this.t(`method.${bestScan.method}`),
            b: fmtNum(bestScan.query_us),
            build: fmtNum(adap.build_ms),
          });
      box.innerHTML = `<p>${summary}</p><p style="margin-top:6px;color:var(--color-muted)">${this.t("verdict.scope")}</p>`;
    }
  }

  _renderSmallTable() {
    const tbody = document.getElementById("small-tbody");
    const combos = [
      { shapes: 32, area: "global" },
      { shapes: 32, area: "local" },
      { shapes: 100, area: "global" },
      { shapes: 100, area: "local" },
    ];
    const targets = ["js", "wasm-gc", "native"];
    const cellVal = (target, shapes, area) => {
      const scanVals = this.smallRows
        .filter((r) => r.target === target && r.shapes === shapes && r.area === area && r.mode === "scan")
        .map((r) => r.query_us);
      const treeVals = this.smallRows
        .filter((r) => r.target === target && r.shapes === shapes && r.area === area && r.mode === "tree")
        .map((r) => r.query_us);
      if (!scanVals.length || !treeVals.length) return "—";
      return `${median(scanVals).toFixed(3)} / ${median(treeVals).toFixed(3)}`;
    };

    tbody.innerHTML = combos
      .map(
        (c) => `<tr>
          <td>${this.t(`small.${c.shapes}.${c.area}`)}</td>
          ${targets.map((t) => `<td class="num">${cellVal(t, c.shapes, c.area)}</td>`).join("")}
        </tr>`
      )
      .join("");
  }

  _renderTable() {
    const tbody = document.getElementById("main-tbody");
    const n = this.state.reuseN;
    document.getElementById("col-amort-head").textContent =
      this.lang === "zh" ? `摊销 @ N=${n} (µs)` : `Amort @ N=${n} (µs)`;

    const data = this.state.showAllRows ? this.rows : this._currentScenarioRows();
    document.getElementById("table-meta").textContent =
      this.lang === "zh"
        ? `当前显示 ${data.length} 行（来源：web/data/m25-index.csv，与 docs/m25-index.csv 字节一致）`
        : `Showing ${data.length} rows (source: web/data/m25-index.csv, byte-identical to docs/m25-index.csv)`;

    tbody.innerHTML = data
      .map((r) => {
        const amort = amortizedCost(r.build_ms, r.query_us, n);
        const nodesPerQ = r.nodes_32 / QUERIES_PER_ROW;
        const edgesPerQ = r.edges_32 / QUERIES_PER_ROW;
        const scenario = `${r.kind} · ${r.distribution} · ${r.shapes}`;
        return `<tr class="${r.method === "adaptive" ? "row-adaptive" : ""}">
          <td class="mono">${r.target}</td>
          <td class="mono">${scenario}</td>
          <td>${this.t(`method.${r.method}`)}</td>
          <td><span class="mode-pill">${r.mode}</span></td>
          <td class="num">${fmtNum(r.build_ms)}</td>
          <td class="num">${fmtNum(r.query_us)}</td>
          <td class="num">${fmtNum(amort)}</td>
          <td class="num">${r.splits}</td>
          <td class="num">${r.max_leaf_blocks}</td>
          <td class="num">${fmtNum(nodesPerQ, 2)}</td>
          <td class="num">${fmtNum(edgesPerQ, 2)}</td>
        </tr>`;
      })
      .join("");
  }

  _renderProvenance() {
    const el = document.getElementById("provenance-strip");
    if (!this.manifest) {
      el.hidden = true;
      return;
    }
    const env = this.manifest.environment;
    const f1 = this.manifest.files["m25-index.csv"];
    const f2 = this.manifest.files["m25-small.csv"];
    el.innerHTML = `
      <div><strong>${this.lang === "zh" ? "归档实验环境与校验摘要" : "Archive Provenance & Integrity"}</strong> — ${this.manifest.archive_date} · ${env.os} · ${env.cpu} · Node ${env.node} · moonc ${env.moonc}</div>
      <div><code>m25-index.csv</code> (${f1.rows} rows) SHA-256: <code>${f1.sha256}</code></div>
      <div><code>m25-small.csv</code> (${f2.rows} rows) SHA-256: <code>${f2.sha256}</code></div>
    `;
  }
}

window.addEventListener("DOMContentLoaded", () => {
  new BenchmarkExplorer();
});
