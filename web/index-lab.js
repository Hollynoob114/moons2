// MoonS2 Index Lab runs shape_query (with live M4-B include_stats & include_trace)
// and cover_query in WASM-GC or JS. Archived 5,000-shape timings come from ./data/m25-index.csv.

import { GlobeRenderer, latLngToXyz } from "./globe.js";
import { MoonS2Client } from "./shared/engine-client.js";
import {
  readInitialLang,
  readInitialSheet,
  persistLang,
  syncNavLinks,
  bindSheetButtons,
} from "./shared/site-shell.js";

const EARTH_RADIUS_KM = 6371.01;
const DEG = Math.PI / 180;
const MAX_TRACE_EVENTS = 512;

function escapeHtml(value) {
  return String(value ?? "")
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;")
    .replace(/'/g, "&#39;");
}

// Synthetic facilities and roads around Zhujiang New Town and Canton Tower.
const GZ_BOUNDS = { minLat: 23.104, maxLat: 23.144, minLng: 113.304, maxLng: 113.344 };
const GZ_SHAPES = [
  { nameEn: "Canton Tower Plaza (demo)", nameZh: "广州塔广场（演示点）", kind: "landmark", shape: { type: "point", coordinates: [113.3245, 23.1065] } },
  { nameEn: "Huacheng Square North (demo)", nameZh: "花城广场北（演示点）", kind: "hub", shape: { type: "point", coordinates: [113.3212, 23.1246] } },
  { nameEn: "Zhujiang New Town Hub (demo)", nameZh: "珠江新城站口（演示点）", kind: "transit", shape: { type: "point", coordinates: [113.3210, 23.1194] } },
  { nameEn: "Liede Crossing (demo)", nameZh: "猎德路口（演示点）", kind: "transit", shape: { type: "point", coordinates: [113.3324, 23.1187] } },
  { nameEn: "Haixinsha East Pier (demo)", nameZh: "海心沙东码头（演示点）", kind: "pier", shape: { type: "point", coordinates: [113.3266, 23.1117] } },
  { nameEn: "Guangzhou Library (demo)", nameZh: "广州图书馆（演示点）", kind: "civic", shape: { type: "point", coordinates: [113.3256, 23.1189] } },
  { nameEn: "Guangdong Museum (demo)", nameZh: "广东省博物馆（演示点）", kind: "civic", shape: { type: "point", coordinates: [113.3263, 23.1156] } },
  { nameEn: "Opera House Terrace (demo)", nameZh: "大剧院平台（演示点）", kind: "civic", shape: { type: "point", coordinates: [113.3204, 23.1152] } },
  { nameEn: "Tianhe Sports West (demo)", nameZh: "体育西节点（演示点）", kind: "transit", shape: { type: "point", coordinates: [113.3215, 23.1319] } },
  { nameEn: "Tianhe Sports Center (demo)", nameZh: "天河体育中心（演示点）", kind: "civic", shape: { type: "point", coordinates: [113.3248, 23.1369] } },
  { nameEn: "Shipaiqiao Node (demo)", nameZh: "石牌桥节点（演示点）", kind: "transit", shape: { type: "point", coordinates: [113.3326, 23.1335] } },
  { nameEn: "Linhexi Station (demo)", nameZh: "林和西站口（演示点）", kind: "transit", shape: { type: "point", coordinates: [113.3242, 23.1414] } },
  { nameEn: "Wuyangcun West (demo)", nameZh: "五羊邨西侧（演示点）", kind: "transit", shape: { type: "point", coordinates: [113.3132, 23.1202] } },
  { nameEn: "Yangji Junction (demo)", nameZh: "杨箕路口（演示点）", kind: "transit", shape: { type: "point", coordinates: [113.3084, 23.1282] } },
  { nameEn: "Tancun East (demo)", nameZh: "潭村东侧（演示点）", kind: "transit", shape: { type: "point", coordinates: [113.3412, 23.1190] } },
  { nameEn: "Pazhou West Footbridge (demo)", nameZh: "琶洲西步道（演示点）", kind: "hub", shape: { type: "point", coordinates: [113.3374, 23.1078] } },
  { nameEn: "Ersha Island Park (demo)", nameZh: "二沙岛公园（演示点）", kind: "park", shape: { type: "point", coordinates: [113.3095, 23.1112] } },
  { nameEn: "Huangpu Ave Corridor (demo)", nameZh: "黄埔大道示范折线（演示线）", kind: "road", shape: { type: "polyline", coordinates: [[113.306, 23.1272], [113.321, 23.1270], [113.341, 23.1262]] } },
  { nameEn: "Linjiang Ave Riverfront (demo)", nameZh: "临江大道沿江折线（演示线）", kind: "road", shape: { type: "polyline", coordinates: [[113.314, 23.1128], [113.326, 23.1132], [113.341, 23.1124]] } },
];

// Holed geofence rings ([lng, lat], closed) matching Studio Ring Harbor
const GEOFENCE_OUTER = [[118.0, 24.5], [129.5, 23.8], [132.0, 33.2], [121.0, 35.4], [117.2, 29.8], [118.0, 24.5]];
const GEOFENCE_HOLE = [[122.2, 27.4], [122.8, 31.2], [127.6, 30.6], [126.8, 26.8], [122.2, 27.4]];
const GEOFENCE_HOLE_CCW = GEOFENCE_HOLE.slice().reverse();
const GEOFENCE_BOUNDS = { minLat: 21.5, maxLat: 37.5, minLng: 114.5, maxLng: 134.5 };

const I18N = {
  en: {
    "doc.title": "MoonS2 Index Lab",
    "nav.home": "Overview",
    "nav.studio": "Studio",
    "nav.indexLab": "Index Lab",
    "nav.geometry": "Geometry",
    "nav.benchmarks": "Benchmarks",
    "sheet.observatory": "Observatory",
    "sheet.cyanotype": "Cyanotype",
    "sheet.parchment": "Parchment",
    "proj.3d": "3D Globe",
    "proj.2d": "2D Map",
    "lab.title": "Spatial Index Lab",
    "lab.lead": "Run MoonBit queries in your browser with WASM-GC or JavaScript and replay real engine traversal stats and 3D BVH trace events.",
    "tab.gz": "Guangzhou Proximity",
    "tab.pacific": "Pacific Corridor",
    "tab.geofence": "Holed Geofence",
    "tab.bvh": "Live 3D BVH Trace",
    "gz.stageTitle": "Zhujiang New Town · Demo Facilities (Click or drag crosshair)",
    "gz.demoTag": "Sample data · Live MoonBit shape_query",
    "gz.panelTitle": "Closest-Edge Query Controls",
    "gz.panelDesc": "Compare adaptive=true and adaptive=false on sample facilities and roads. Shape and edge IDs must match, and distances must differ by less than 1e-14 radians.",
    "gz.topk": "Top-K results",
    "gz.maxDist": "Max distance cap (km)",
    "gz.fixedLevel": "S2 cell level (fixed path)",
    "gz.colFacility": "Shape (demo)",
    "gz.colDist": "Distance",
    "pac.stageTitle": "Beijing (PEK) → San Francisco (SFO) · Antimeridian ±180°",
    "pac.panelTitle": "Corridor Covering Parameters",
    "pac.panelDesc": "Adjust the half-width of the route corridor across ±180°. Compare the S2RegionCoverer cell count, covered area and cover ratio.",
    "pac.halfWidth": "Corridor half-width",
    "pac.maxCells": "Max cells",
    "pac.maxLevel": "Max S2 level",
    "pac.export": "Export Corridor GeoJSON",
    "pac.openStudio": "Open in full 3D Studio",
    "geo.stageTitle": "Holed Polygon Geofence (Click to place probe)",
    "geo.probeInside": "Inside shell",
    "geo.probeHole": "Inside hole",
    "geo.probeOutside": "Outside",
    "geo.panelTitle": "Containment & Boundary Verdict",
    "geo.panelDesc": "Move the probe to compare contains_point and closest_edge results for the geofence (#0), outer ring (#1) and hole (#2). A probe inside the hole lies outside the geofence.",
    "geo.modelLabel": "Vertex containment model",
    "geo.rawJson": "Query response (JSON)",
    "bvh.mathTitle": "Live engine trace replay:",
    "bvh.mathBody": "Adaptive closest-edge queries traverse a 3D XYZ bounding-box hierarchy (BVH), while fixed-level mode pops S2CellId buckets from a priority queue and small sets (≤32 points) fall back to direct scan. Every bounding box, node ID, and step below is recorded directly by MoonBit via include_stats and include_trace.",
    "bvh.vizTitle": "Live 3D Engine Trace (Drag to orbit)",
    "bvh.viewFit": "Fit Bounds",
    "bvh.viewSphere": "Unit Sphere",
    "bvh.liveTraceTag": "Live Engine Trace",
    "bvh.play": "Play",
    "bvh.pause": "Pause",
    "bvh.step": "Step",
    "bvh.reset": "Reset",
    "bvh.legVisit": "Visited",
    "bvh.legQueue": "Queued",
    "bvh.legPrune": "Pruned",
    "bvh.legWin": "Winner",
    "bvh.liveTitle": "Live shape_query stats & archived timings",
    "bvh.distLabel": "Dataset distribution",
    "bvh.shapeLabel": "Points (≤256)",
    "bvh.pathLabel": "Trace path",
    "bvh.pathAdap": "Adaptive",
    "bvh.pathFixed": "Fixed L12",
    "bvh.traceLog": "Live engine event timeline (seq 0..N-1)",
    "dist.local": "Local Cluster",
    "dist.global": "Global Uniform",
    "dist.identical": "Identical",
    "m3.title": "Spherical polyline & polygon intersection (M3a / M3b)",
    "m3.tag": "Live in Engine · Intersection Supported",
    "m3.desc": "Both polyline_query (great-circle length, interpolation, projection, holed-polygon clipping) and polygon_boolean (operation: \"intersection\", returning spherical loops and display GeoJSON) are now live in WASM-GC and JS. Union, difference, and symmetric difference currently return UnsupportedOperation.",
    "m3.openIntersection": "Open Polygon Intersection Lab →",
    "m3.openPolyline": "Open Polyline Clipping Lab →",
    "footer.note": "MoonS2 · Pure MoonBit spherical geometry & adaptive spatial index · Apache-2.0",
    "lang.switch": "中文",
  },
  zh: {
    "doc.title": "MoonS2 空间索引实验室",
    "nav.home": "概览",
    "nav.studio": "工作台",
    "nav.indexLab": "索引实验室",
    "nav.geometry": "几何运算",
    "nav.benchmarks": "性能基准",
    "sheet.observatory": "观测夜",
    "sheet.cyanotype": "青蓝图",
    "sheet.parchment": "羊皮卷",
    "proj.3d": "3D 地球",
    "proj.2d": "2D 地图",
    "lab.title": "空间索引实验室",
    "lab.lead": "在浏览器中以 WASM-GC 或 JS 运行真实 MoonBit 查询，逐步回放引擎记录的工作量统计与三维 BVH 遍历轨迹。",
    "tab.gz": "广州附近检索",
    "tab.pacific": "跨太平洋航线",
    "tab.geofence": "带孔电子围栏",
    "tab.bvh": "真实 3D BVH 轨迹",
    "gz.stageTitle": "广州珠江新城 · 演示设施检索（点击或拖拽十字星）",
    "gz.demoTag": "示例数据 · 实时 MoonBit shape_query",
    "gz.panelTitle": "最近边检索与一致性对照",
    "gz.panelDesc": "图中的设施和道路均为模拟数据。比较 adaptive=true 和 adaptive=false 的结果时，形状和边的 ID 须逐项相同，角距差须小于 1e-14 弧度。",
    "gz.topk": "Top-K 返回条数",
    "gz.maxDist": "最大检索半径（km）",
    "gz.fixedLevel": "固定路径 S2 层级",
    "gz.colFacility": "命中对象（演示数据）",
    "gz.colDist": "球面距离",
    "pac.stageTitle": "北京 (PEK) → 旧金山 (SFO) · 跨 ±180° 经线",
    "pac.panelTitle": "大圆航线走廊参数",
    "pac.panelDesc": "调整跨越 ±180° 经线的航线走廊半宽，查看覆盖单元数、覆盖面积和覆盖倍率的变化。",
    "pac.halfWidth": "走廊半宽",
    "pac.maxCells": "最大单元数",
    "pac.maxLevel": "最大 S2 层级",
    "pac.export": "导出航线走廊 GeoJSON",
    "pac.openStudio": "在完整 3D 工作台中打开",
    "geo.stageTitle": "带孔海湾电子围栏（点击画布移动探针）",
    "geo.probeInside": "围栏内",
    "geo.probeHole": "孔内",
    "geo.probeOutside": "围栏外部",
    "geo.panelTitle": "包含判定与最近边界结果",
    "geo.panelDesc": "移动探针，比较带孔围栏（#0）、外环（#1）和内环（#2）的 contains_point 与 closest_edge 结果。落在孔内的点不属于围栏。",
    "geo.modelLabel": "顶点包含语义模型",
    "geo.rawJson": "查询结果（JSON）",
    "bvh.mathTitle": "真实引擎遍历回放：",
    "bvh.mathBody": "自适应最近边查询遍历三维 XYZ 包围盒层次树（BVH），固定层级模式则按 S2CellId 优先队列出队，纯点 ≤32 时直接回退线性扫描。下方所有三维包围盒、节点编号与事件序列均由 MoonBit 引擎通过 include_stats 与 include_trace 实时输出。",
    "bvh.vizTitle": "真实引擎三维遍历回放（拖拽旋转视角）",
    "bvh.viewFit": "聚焦盒域",
    "bvh.viewSphere": "全球球面",
    "bvh.liveTraceTag": "实时引擎轨迹",
    "bvh.play": "播放",
    "bvh.pause": "暂停",
    "bvh.step": "单步",
    "bvh.reset": "复位",
    "bvh.legVisit": "已访问",
    "bvh.legQueue": "待访问",
    "bvh.legPrune": "已剪枝",
    "bvh.legWin": "最终命中",
    "bvh.liveTitle": "实时 shape_query 统计与归档耗时",
    "bvh.distLabel": "数据分布形态",
    "bvh.shapeLabel": "点数（≤256）",
    "bvh.pathLabel": "回放路径",
    "bvh.pathAdap": "自适应",
    "bvh.pathFixed": "固定 L12",
    "bvh.traceLog": "真实引擎事件时间轴（seq 0..N-1）",
    "dist.local": "局部密集",
    "dist.global": "全球分散",
    "dist.identical": "完全重合点",
    "m3.title": "球面折线与多边形交集（M3a / M3b 已上线）",
    "m3.tag": "引擎已支持 · 交集可用",
    "m3.desc": "WASM-GC 与 JS 引擎均已支持 polyline_query（大圆测距、里程插值、最近投影、带孔多边形裁剪）与 polygon_boolean（operation=\"intersection\"，返回球面拓扑环与地图 GeoJSON）。并集、差集、对称差当前返回 UnsupportedOperation。",
    "m3.openIntersection": "打开球面多边形交集实验室 →",
    "m3.openPolyline": "打开球面折线裁剪实验室 →",
    "footer.note": "MoonS2 · 纯 MoonBit 球面几何与自适应空间索引 · Apache-2.0",
    "lang.switch": "EN",
  },
};

function cssVar(name) {
  return getComputedStyle(document.documentElement).getPropertyValue(name).trim();
}

function fmtDist(rad) {
  if (!Number.isFinite(rad)) return "—";
  const km = rad * EARTH_RADIUS_KM;
  if (km < 1) return `${(km * 1000).toFixed(1)} m`;
  return `${km.toFixed(2)} km`;
}

function fmtChord2(v) {
  if (!Number.isFinite(v)) return "—";
  if (v === 0) return "0";
  if (v >= 0.01 && v < 100) return v.toFixed(4);
  return v.toExponential(2);
}

function closestPointOnSegment2D(px, py, ax, ay, bx, by) {
  const abx = bx - ax;
  const aby = by - ay;
  const denom = abx * abx + aby * aby;
  if (denom < 1e-12) return [ax, ay];
  const t = Math.max(0, Math.min(1, ((px - ax) * abx + (py - ay) * aby) / denom));
  return [ax + abx * t, ay + aby * t];
}

function parseArchiveCsv(text) {
  const lines = text.trim().split(/\r?\n/);
  if (lines.length < 2) return [];
  const headers = lines[0].split(",");
  const rows = [];
  for (let i = 1; i < lines.length; i++) {
    const cols = lines[i].split(",");
    if (cols.length !== headers.length) continue;
    const o = {};
    for (let j = 0; j < headers.length; j++) o[headers[j]] = cols[j];
    rows.push({
      target: o.target,
      kind: o.kind,
      distribution: o.distribution,
      shapes: Number(o.shapes),
      method: o.method,
      build_ms: Number(o.build_ms),
      query_us: Number(o.query_us),
      splits: Number(o.splits),
      max_leaf_blocks: Number(o.max_leaf_blocks),
      nodes_32: Number(o.nodes_32),
      edges_32: Number(o.edges_32),
    });
  }
  return rows;
}

function makeRng(seed) {
  let s = seed % 2147483647;
  if (s <= 0) s += 2147483646;
  return () => {
    s = (s * 48271) % 2147483647;
    return (s - 1) / 2147483646;
  };
}

// Build deterministic step-by-step replay frames directly from real MoonBit trace events.
// Step 0 is the pre-playback initial frame; Step k (k >= 1) corresponds to trace.events[k - 1] (seq = k - 1).
function buildTraceFrames(trace, stats, results) {
  const frames = [];
  const mode = trace?.mode || stats?.mode || "scan";
  const nodes = Array.isArray(trace?.nodes) ? trace.nodes : [];
  const events = Array.isArray(trace?.events) ? trace.events : [];
  const nodeCountTotal = Number.isInteger(trace?.node_count) ? trace.node_count : nodes.length;

  const visited = new Set();
  const queued = new Set();
  const pruned = new Set();
  const visitedTokens = new Set();
  const queuedTokens = new Set();
  const prunedTokens = new Set();

  let bestShapeId = -1;
  let bestEdgeId = -1;
  let bestDistRad = null;
  let edgesSoFar = 0;
  let prunedSoFar = 0;

  const initDetailEn =
    mode === "tree"
      ? `Initial state · ${nodes.length}/${nodeCountTotal} BVH nodes loaded, ${events.length} recorded events`
      : mode === "fixed"
        ? `Initial state · Fixed S2 L12 priority queue (${events.length} recorded events)`
        : `Initial state · Direct linear scan path (${events.length} recorded events)`;
  const initDetailZh =
    mode === "tree"
      ? `播放前初始状态 · 已加载 ${nodes.length}/${nodeCountTotal} 个 BVH 节点，共 ${events.length} 条真实事件`
      : mode === "fixed"
        ? `播放前初始状态 · 固定 S2 L12 优先队列（共 ${events.length} 条真实事件）`
        : `播放前初始状态 · 直接线性扫描路径（共 ${events.length} 条真实事件）`;

  frames.push({
    seq: -1,
    kind: "init",
    nodeId: -1,
    cellToken: null,
    detailEn: initDetailEn,
    detailZh: initDetailZh,
    visited: new Set(visited),
    queued: new Set(queued),
    pruned: new Set(pruned),
    visitedTokens: new Set(visitedTokens),
    queuedTokens: new Set(queuedTokens),
    prunedTokens: new Set(prunedTokens),
    bestShapeId,
    bestEdgeId,
    bestDistRad,
    edgesSoFar,
    prunedSoFar,
  });

  for (const ev of events) {
    const nid = Number.isInteger(ev.node_id) ? ev.node_id : -1;
    const tok = typeof ev.cell_token === "string" ? ev.cell_token : null;
    const lb = fmtChord2(ev.lower_bound_chord2);
    const bc = fmtChord2(ev.best_chord2);

    if (typeof ev.best_shape_id === "number" && Number.isFinite(ev.best_distance_radians)) {
      bestShapeId = ev.best_shape_id;
      bestEdgeId = ev.best_edge_id ?? 0;
      bestDistRad = ev.best_distance_radians;
    }

    let detailEn = "";
    let detailZh = "";

    if (ev.kind === "queue_child") {
      if (nid >= 0) queued.add(nid);
      if (tok) queuedTokens.add(tok);
      const ref = tok ? `cell ${tok}` : `N${nid}`;
      detailEn = `seq ${ev.seq} · queue_child ${ref} (lb²=${lb}, bound²=${bc})`;
      detailZh = `seq ${ev.seq} · 入队 ${ref}（下界²=${lb}，上界²=${bc}）`;
    } else if (ev.kind === "enter_node") {
      if (nid >= 0) {
        queued.delete(nid);
        visited.add(nid);
      }
      if (tok) {
        queuedTokens.delete(tok);
        visitedTokens.add(tok);
      }
      const ref = tok ? `cell ${tok}` : `N${nid}`;
      detailEn = `seq ${ev.seq} · enter_node ${ref} (lb²=${lb} ≤ bound²=${bc})`;
      detailZh = `seq ${ev.seq} · 进入 ${ref}（下界²=${lb} ≤ 上界²=${bc}）`;
    } else if (ev.kind === "test_leaf") {
      const tested = Number(ev.edges_tested || 0);
      edgesSoFar += tested;
      const ref = tok ? `cell ${tok}` : `N${nid}`;
      const bestTxt = bestShapeId >= 0 ? ` → #${bestShapeId} (${fmtDist(bestDistRad)})` : "";
      detailEn = `seq ${ev.seq} · test_leaf ${ref}: +${tested} edges${bestTxt}`;
      detailZh = `seq ${ev.seq} · 检测叶/桶 ${ref}：+${tested} 条边${bestTxt}`;
    } else if (ev.kind === "update_best") {
      const ref = tok ? `cell ${tok}` : nid >= 0 ? `N${nid}` : "scan";
      const hitTxt =
        typeof ev.best_shape_id === "number" && Number.isFinite(ev.best_distance_radians)
          ? `#${ev.best_shape_id} (${fmtDist(ev.best_distance_radians)})`
          : `bound²=${bc}`;
      detailEn = `seq ${ev.seq} · update_best @ ${ref}: ${hitTxt}`;
      detailZh = `seq ${ev.seq} · 更新候选 @ ${ref}：${hitTxt}`;
    } else if (ev.kind === "prune_node") {
      const pCount = Number(ev.pruned_count ?? 1);
      prunedSoFar += pCount;
      if (nid >= 0) {
        queued.delete(nid);
        pruned.add(nid);
      }
      if (tok) {
        queuedTokens.delete(tok);
        prunedTokens.add(tok);
      }
      const ref = tok ? `cell ${tok}` : `N${nid}`;
      const cntTxtEn = pCount > 1 ? ` (${pCount} cells)` : "";
      const cntTxtZh = pCount > 1 ? `（剪除 ${pCount} 个单元）` : "";
      detailEn = `seq ${ev.seq} · prune_node ${ref}${cntTxtEn} (lb²=${lb} > bound²=${bc})`;
      detailZh = `seq ${ev.seq} · 剪枝 ${ref}${cntTxtZh}（下界²=${lb} > 上界²=${bc}）`;
    } else if (ev.kind === "fallback_scan") {
      const tested = Number(ev.edges_tested || 0);
      edgesSoFar += tested;
      detailEn = `seq ${ev.seq} · fallback_scan: linear scan over ${tested} edges`;
      detailZh = `seq ${ev.seq} · 直接顺扫 fallback_scan：检查全部 ${tested} 条边`;
    } else {
      detailEn = `seq ${ev.seq} · ${ev.kind}`;
      detailZh = `seq ${ev.seq} · ${ev.kind}`;
    }

    frames.push({
      seq: ev.seq,
      kind: ev.kind,
      nodeId: nid,
      cellToken: tok,
      detailEn,
      detailZh,
      visited: new Set(visited),
      queued: new Set(queued),
      pruned: new Set(pruned),
      visitedTokens: new Set(visitedTokens),
      queuedTokens: new Set(queuedTokens),
      prunedTokens: new Set(prunedTokens),
      bestShapeId,
      bestEdgeId,
      bestDistRad,
      edgesSoFar,
      prunedSoFar,
    });
  }

  // Authoritative final winner always comes from results[0] (even when trace is truncated).
  // Keep frame.bestShapeId faithful to prefix events; expose authoritative finalWinner separately on bvhData.
  const finalWinner = results && results[0] ? results[0] : null;
  if (frames.length > 0 && finalWinner && trace?.truncated !== true) {
    const last = frames[frames.length - 1];
    if (last.bestShapeId < 0) {
      last.bestShapeId = finalWinner.shape_id;
      last.bestEdgeId = finalWinner.edge_id;
      last.bestDistRad = finalWinner.distance_radians;
    }
  }
  return frames;
}

class IndexLabApp {
  constructor() {
    this.lang = readInitialLang();
    this.sheet = readInitialSheet();
    this.client = new MoonS2Client();
    this.archiveRows = [];

    const params = new URLSearchParams(location.search);
    const initScene = params.get("scene");
    this.activeScene = ["guangzhou", "pacific", "geofence", "bvh"].includes(initScene)
      ? initScene
      : "guangzhou";

    // Scene A state (Guangzhou)
    this.gzQuery = { lat: 23.1225, lng: 113.3228 };
    this.gzTopK = 5;
    this.gzMaxKm = 3.0;
    this.gzLevel = 12;
    this.gzLast = null;
    this.gzDragging = false;

    // Scene B state (Pacific Corridor)
    this.pacWidth = 240;
    this.pacMaxCells = 24;
    this.pacMaxLevel = 10;
    this.pacProj = "3d";
    this.pacGeoJson = null;
    this.pacGlobe = null;

    // Scene C state (Geofence)
    this.geoProbe = { lat: 29.0, lng: 124.8 };
    this.geoModel = "semi_open";
    this.geoLast = null;

    // Scene D state (Live Engine 3D BVH & Trace Replay)
    this.bvhDist = "local";
    this.bvhCount = 256;
    this.bvhPath = "adaptive"; // "adaptive" | "fixed"
    this.bvhView = "fit"; // "fit" | "sphere"
    this.bvhYaw = 0.62;
    this.bvhPitch = 0.36;
    this.bvhDragging = false;
    this.bvhLastMouse = null;
    this.bvhStep = 0;
    this.bvhTimer = 0;
    this.bvhData = null;

    this._applySheet = bindSheetButtons((s) => {
      this.sheet = s;
      if (this.pacGlobe) this.pacGlobe.refreshPalette();
      syncNavLinks(this.lang, this.sheet);
      this._redrawActiveCanvas();
    });

    this._applySheet(this.sheet, false);
    this._applyLang(this.lang, false);
    this._bindEvents();
    this._switchScene(this.activeScene, false);
    this._boot();
  }

  t(k) {
    return (I18N[this.lang] && I18N[this.lang][k]) || I18N.en[k] || k;
  }

  _applyLang(lang, persist) {
    this.lang = persist ? persistLang(lang) : ((document.documentElement.lang = lang === "zh" ? "zh-CN" : "en"), lang);
    document.title = this.t("doc.title");
    for (const el of document.querySelectorAll("[data-i18n]")) {
      el.textContent = this.t(el.dataset.i18n);
    }
    document.getElementById("lang-toggle").textContent = this.t("lang.switch");
    const playBtn = document.getElementById("bvh-play");
    if (playBtn) playBtn.textContent = this.bvhTimer ? this.t("bvh.pause") : this.t("bvh.play");
    syncNavLinks(this.lang, this.sheet);
    if (this.activeScene === "bvh" && this.bvhData) {
      // Preserve live playback step & avoid re-running engine when switching language
      this._renderBvhMeta();
      this._rebuildBvhTimeline();
      this._renderBvhStep(true);
    } else {
      this._refreshCurrentScene();
    }
  }

  _bindEvents() {
    document.getElementById("lang-toggle").addEventListener("click", () => {
      this._applyLang(this.lang === "zh" ? "en" : "zh", true);
    });

    // Event delegation on BVH timeline list (bound once, never duplicated per step)
    document.getElementById("bvh-timeline").addEventListener("click", (ev) => {
      const li = ev.target.closest("li[data-frame-idx]");
      if (!li) return;
      this._stopBvhPlay();
      this.bvhStep = Number(li.dataset.frameIdx);
      this._renderBvhStep(true);
    });

    for (const btn of document.querySelectorAll("[data-scene-tab]")) {
      btn.addEventListener("click", () => this._switchScene(btn.dataset.sceneTab, true));
    }

    // Scene A controls & canvas interaction
    const gzCanvas = document.getElementById("gz-canvas");
    const updateGzFromEvent = (ev) => {
      const rect = gzCanvas.getBoundingClientRect();
      const fx = Math.max(0, Math.min(1, (ev.clientX - rect.left) / rect.width));
      const fy = Math.max(0, Math.min(1, (ev.clientY - rect.top) / rect.height));
      this.gzQuery.lng = GZ_BOUNDS.minLng + fx * (GZ_BOUNDS.maxLng - GZ_BOUNDS.minLng);
      this.gzQuery.lat = GZ_BOUNDS.maxLat - fy * (GZ_BOUNDS.maxLat - GZ_BOUNDS.minLat);
      this._runGuangzhou();
    };
    gzCanvas.addEventListener("pointerdown", (ev) => {
      this.gzDragging = true;
      gzCanvas.setPointerCapture?.(ev.pointerId);
      updateGzFromEvent(ev);
    });
    gzCanvas.addEventListener("pointermove", (ev) => {
      if (this.gzDragging) updateGzFromEvent(ev);
    });
    gzCanvas.addEventListener("pointerup", () => { this.gzDragging = false; });
    gzCanvas.addEventListener("pointercancel", () => { this.gzDragging = false; });
    gzCanvas.addEventListener("keydown", (ev) => {
      const step = 0.002;
      if (ev.key === "ArrowLeft") { ev.preventDefault(); this.gzQuery.lng = Math.max(GZ_BOUNDS.minLng, this.gzQuery.lng - step); this._runGuangzhou(); }
      else if (ev.key === "ArrowRight") { ev.preventDefault(); this.gzQuery.lng = Math.min(GZ_BOUNDS.maxLng, this.gzQuery.lng + step); this._runGuangzhou(); }
      else if (ev.key === "ArrowUp") { ev.preventDefault(); this.gzQuery.lat = Math.min(GZ_BOUNDS.maxLat, this.gzQuery.lat + step); this._runGuangzhou(); }
      else if (ev.key === "ArrowDown") { ev.preventDefault(); this.gzQuery.lat = Math.max(GZ_BOUNDS.minLat, this.gzQuery.lat - step); this._runGuangzhou(); }
    });

    document.getElementById("gz-topk").addEventListener("input", (ev) => {
      this.gzTopK = Number(ev.target.value);
      document.getElementById("gz-topk-val").textContent = String(this.gzTopK);
      this._runGuangzhou();
    });
    document.getElementById("gz-maxdist").addEventListener("input", (ev) => {
      this.gzMaxKm = Number(ev.target.value);
      document.getElementById("gz-maxdist-val").textContent = `${this.gzMaxKm.toFixed(1)} km`;
      this._runGuangzhou();
    });
    document.getElementById("gz-level").addEventListener("input", (ev) => {
      this.gzLevel = Number(ev.target.value);
      document.getElementById("gz-level-val").textContent = `L${this.gzLevel}`;
      this._runGuangzhou();
    });

    // Scene B controls
    for (const btn of document.querySelectorAll("[data-pac-proj]")) {
      btn.addEventListener("click", () => {
        this.pacProj = btn.dataset.pacProj;
        for (const b of document.querySelectorAll("[data-pac-proj]")) {
          b.setAttribute("aria-pressed", String(b === btn));
        }
        if (this.pacGlobe) {
          this.pacGlobe.setProjection(this.pacProj);
          this.pacGlobe.flyTo(46, 178.5, 1.06, 1.8);
        }
      });
    }
    document.getElementById("pac-width").addEventListener("input", (ev) => {
      this.pacWidth = Number(ev.target.value);
      document.getElementById("pac-width-val").textContent = `${this.pacWidth} km`;
      this._runPacific();
    });
    document.getElementById("pac-maxcells").addEventListener("input", (ev) => {
      this.pacMaxCells = Number(ev.target.value);
      document.getElementById("pac-maxcells-val").textContent = String(this.pacMaxCells);
      this._runPacific();
    });
    document.getElementById("pac-maxlevel").addEventListener("input", (ev) => {
      this.pacMaxLevel = Number(ev.target.value);
      document.getElementById("pac-maxlevel-val").textContent = `L${this.pacMaxLevel}`;
      this._runPacific();
    });
    document.getElementById("btn-pac-export").addEventListener("click", () => {
      if (!this.pacGeoJson) return;
      const blob = new Blob([JSON.stringify(this.pacGeoJson, null, 2)], { type: "application/geo+json" });
      const url = URL.createObjectURL(blob);
      const a = document.createElement("a");
      a.href = url;
      a.download = `moons2-pacific-${this.pacWidth}km.geojson`;
      document.body.append(a);
      a.click();
      a.remove();
      URL.revokeObjectURL(url);
    });

    // Scene C controls (Geofence)
    const geoCanvas = document.getElementById("geo-canvas");
    geoCanvas.addEventListener("pointerdown", (ev) => {
      const rect = geoCanvas.getBoundingClientRect();
      const fx = Math.max(0, Math.min(1, (ev.clientX - rect.left) / rect.width));
      const fy = Math.max(0, Math.min(1, (ev.clientY - rect.top) / rect.height));
      this.geoProbe.lng = GEOFENCE_BOUNDS.minLng + fx * (GEOFENCE_BOUNDS.maxLng - GEOFENCE_BOUNDS.minLng);
      this.geoProbe.lat = GEOFENCE_BOUNDS.maxLat - fy * (GEOFENCE_BOUNDS.maxLat - GEOFENCE_BOUNDS.minLat);
      this._runGeofence();
    });
    geoCanvas.addEventListener("keydown", (ev) => {
      const step = 0.5;
      if (ev.key === "ArrowLeft") { ev.preventDefault(); this.geoProbe.lng = Math.max(GEOFENCE_BOUNDS.minLng, this.geoProbe.lng - step); this._runGeofence(); }
      else if (ev.key === "ArrowRight") { ev.preventDefault(); this.geoProbe.lng = Math.min(GEOFENCE_BOUNDS.maxLng, this.geoProbe.lng + step); this._runGeofence(); }
      else if (ev.key === "ArrowUp") { ev.preventDefault(); this.geoProbe.lat = Math.min(GEOFENCE_BOUNDS.maxLat, this.geoProbe.lat + step); this._runGeofence(); }
      else if (ev.key === "ArrowDown") { ev.preventDefault(); this.geoProbe.lat = Math.max(GEOFENCE_BOUNDS.minLat, this.geoProbe.lat - step); this._runGeofence(); }
    });
    for (const btn of document.querySelectorAll("[data-geo-probe]")) {
      btn.addEventListener("click", () => {
        const p = btn.dataset.geoProbe;
        if (p === "inside") this.geoProbe = { lat: 32.8, lng: 125.0 };
        else if (p === "hole") this.geoProbe = { lat: 29.0, lng: 124.8 };
        else this.geoProbe = { lat: 24.0, lng: 116.5 };
        this._runGeofence();
      });
    }
    for (const btn of document.querySelectorAll("[data-geo-model]")) {
      btn.addEventListener("click", () => {
        this.geoModel = btn.dataset.geoModel;
        for (const b of document.querySelectorAll("[data-geo-model]")) {
          b.setAttribute("aria-pressed", String(b === btn));
        }
        this._runGeofence();
      });
    }

    // Scene D controls (Live Engine Trace Replay)
    for (const btn of document.querySelectorAll("[data-bvh-dist]")) {
      btn.addEventListener("click", () => {
        this.bvhDist = btn.dataset.bvhDist;
        for (const b of document.querySelectorAll("[data-bvh-dist]")) {
          b.setAttribute("aria-pressed", String(b === btn));
        }
        this._stopBvhPlay();
        this._rebuildBvhLab();
      });
    }
    for (const btn of document.querySelectorAll("[data-bvh-count]")) {
      btn.addEventListener("click", () => {
        this.bvhCount = Number(btn.dataset.bvhCount);
        for (const b of document.querySelectorAll("[data-bvh-count]")) {
          b.setAttribute("aria-pressed", String(b === btn));
        }
        this._stopBvhPlay();
        this._rebuildBvhLab();
      });
    }
    for (const btn of document.querySelectorAll("[data-bvh-path]")) {
      btn.addEventListener("click", () => {
        this.bvhPath = btn.dataset.bvhPath;
        for (const b of document.querySelectorAll("[data-bvh-path]")) {
          b.setAttribute("aria-pressed", String(b === btn));
        }
        this._stopBvhPlay();
        this._rebuildBvhLab();
      });
    }
    for (const btn of document.querySelectorAll("[data-bvh-view]")) {
      btn.addEventListener("click", () => {
        this.bvhView = btn.dataset.bvhView;
        for (const b of document.querySelectorAll("[data-bvh-view]")) {
          b.setAttribute("aria-pressed", String(b === btn));
        }
        this._drawBvhCanvas();
      });
    }

    document.getElementById("bvh-play").addEventListener("click", () => {
      if (this.bvhTimer) this._stopBvhPlay();
      else this._startBvhPlay();
    });
    document.getElementById("bvh-step").addEventListener("click", () => {
      this._stopBvhPlay();
      if (!this.bvhData || !this.bvhData.frames.length) return;
      this.bvhStep = Math.min(this.bvhData.frames.length - 1, this.bvhStep + 1);
      this._renderBvhStep();
    });
    document.getElementById("bvh-reset").addEventListener("click", () => {
      this._stopBvhPlay();
      this.bvhStep = 0;
      this._renderBvhStep();
    });

    const bvhCanvas = document.getElementById("bvh-canvas");
    bvhCanvas.addEventListener("pointerdown", (ev) => {
      this.bvhDragging = true;
      this.bvhLastMouse = { x: ev.clientX, y: ev.clientY };
      bvhCanvas.classList.add("is-dragging");
      bvhCanvas.setPointerCapture?.(ev.pointerId);
    });
    bvhCanvas.addEventListener("pointermove", (ev) => {
      if (!this.bvhDragging || !this.bvhLastMouse) return;
      this.bvhYaw += (ev.clientX - this.bvhLastMouse.x) * 0.01;
      this.bvhPitch = Math.max(-1.25, Math.min(1.25, this.bvhPitch + (ev.clientY - this.bvhLastMouse.y) * 0.01));
      this.bvhLastMouse = { x: ev.clientX, y: ev.clientY };
      this._drawBvhCanvas();
    });
    bvhCanvas.addEventListener("pointerup", () => {
      this.bvhDragging = false;
      bvhCanvas.classList.remove("is-dragging");
    });
    bvhCanvas.addEventListener("pointercancel", () => {
      this.bvhDragging = false;
      bvhCanvas.classList.remove("is-dragging");
    });
    bvhCanvas.addEventListener("keydown", (ev) => {
      if (ev.key === "ArrowLeft") { ev.preventDefault(); this.bvhYaw -= 0.15; this._drawBvhCanvas(); }
      else if (ev.key === "ArrowRight") { ev.preventDefault(); this.bvhYaw += 0.15; this._drawBvhCanvas(); }
      else if (ev.key === "ArrowUp") { ev.preventDefault(); this.bvhPitch = Math.min(1.25, this.bvhPitch + 0.12); this._drawBvhCanvas(); }
      else if (ev.key === "ArrowDown") { ev.preventDefault(); this.bvhPitch = Math.max(-1.25, this.bvhPitch - 0.12); this._drawBvhCanvas(); }
    });

    window.addEventListener("resize", () => this._redrawActiveCanvas());
  }

  async _boot() {
    const badge = document.getElementById("lab-engine-badge");
    const errEl = document.getElementById("lab-error");

    const [res] = await Promise.all([
      this.client.init(),
      fetch("./data/m25-index.csv", { cache: "no-store" })
        .then((r) => (r.ok ? r.text() : ""))
        .then((txt) => {
          if (txt) this.archiveRows = parseArchiveCsv(txt);
        })
        .catch(() => {}),
    ]);

    if (res.status === "wasm") {
      badge.dataset.state = "ready";
      badge.textContent = "WASM-GC";
      errEl.hidden = true;
    } else if (res.status === "js") {
      badge.dataset.state = "ready";
      badge.textContent = "MoonBit JS";
      errEl.hidden = true;
    } else {
      badge.dataset.state = "error";
      badge.textContent = res.status === "pending" ? "Pending" : "Error";
      errEl.textContent =
        this.lang === "zh"
          ? `MoonBit 引擎未就绪：${res.error || "请先构建 ./engine/moons2.wasm"}`
          : `MoonBit engine unavailable: ${res.error || "build ./engine/moons2.wasm"}`;
      errEl.hidden = false;
    }
    this._refreshCurrentScene();
    window.__MOONS2_LAB__ = {
      getState: () => ({ engineStatus: this.client.status, activeScene: this.activeScene }),
      getTraceSummary: () =>
        this.bvhData
          ? {
              mode: this.bvhData.trace?.mode ?? null,
              nodeCount: this.bvhData.trace?.nodes?.length ?? 0,
              totalNodeCount: this.bvhData.trace?.node_count ?? 0,
              eventCount: this.bvhData.trace?.events?.length ?? 0,
              nodesComplete: this.bvhData.trace?.nodes_complete ?? null,
              truncated: this.bvhData.trace?.truncated ?? null,
              stats: this.bvhData.stats ?? null,
            }
          : null,
      getHudMetrics: () => this._lastBvhHudMetrics ?? null,
      switchScene: (s) => this._switchScene(s, false),
    };
  }

  _switchScene(scene, updateUrl) {
    this.activeScene = scene;
    this._stopBvhPlay();
    for (const tab of document.querySelectorAll("[data-scene-tab]")) {
      const on = tab.dataset.sceneTab === scene;
      tab.setAttribute("aria-selected", String(on));
      tab.setAttribute("aria-pressed", String(on));
    }
    for (const id of ["guangzhou", "pacific", "geofence", "bvh"]) {
      document.getElementById(`panel-${id}`).hidden = id !== scene;
    }
    if (scene === "pacific" && !this.pacGlobe) {
      this.pacGlobe = new GlobeRenderer(document.getElementById("pac-canvas"), {});
      this.pacGlobe.setLayers({ hilbert: true, cubeFaces: false, coastlines: true });
      this.pacGlobe.setProjection(this.pacProj);
      this.pacGlobe.flyTo(46, 178.5, 1.06, 1.8);
    } else if (scene === "pacific" && this.pacGlobe) {
      this.pacGlobe.resize();
    }
    if (updateUrl) {
      try {
        const p = new URLSearchParams(location.search);
        p.set("scene", scene);
        p.set("lang", this.lang);
        p.set("sheet", this.sheet);
        history.replaceState(null, "", `?${p.toString()}`);
      } catch {
        // ignore
      }
    }
    this._refreshCurrentScene();
  }

  _refreshCurrentScene() {
    if (this.activeScene === "guangzhou") this._runGuangzhou();
    else if (this.activeScene === "pacific") this._runPacific();
    else if (this.activeScene === "geofence") this._runGeofence();
    else if (this.activeScene === "bvh") this._rebuildBvhLab();
  }

  _redrawActiveCanvas() {
    if (this.activeScene === "guangzhou") this._drawGuangzhouCanvas();
    else if (this.activeScene === "geofence") this._drawGeofenceCanvas();
    else if (this.activeScene === "bvh") this._drawBvhCanvas();
  }

  // ---- SCENE A: GUANGZHOU ----
  _runGuangzhou() {
    document.getElementById("gz-coords").textContent = `${this.gzQuery.lat.toFixed(4)}°N, ${this.gzQuery.lng.toFixed(4)}°E`;
    if (!this.client.isReady()) {
      this.gzLast = null;
      document.getElementById("gz-parity").textContent = "—";
      document.getElementById("gz-results-tbody").innerHTML = "";
      this._drawGuangzhouCanvas();
      return;
    }
    const basePayload = {
      cell_level: this.gzLevel,
      include_stats: true,
      shapes: GZ_SHAPES.map((s) => s.shape),
      queries: [
        {
          type: "closest_edge",
          coordinates: [this.gzQuery.lng, this.gzQuery.lat],
          max_results: this.gzTopK,
          max_distance_radians: this.gzMaxKm / EARTH_RADIUS_KM,
        },
      ],
    };
    const adap = this.client.shapeQuery({ ...basePayload, adaptive: true });
    const fixed = this.client.shapeQuery({ ...basePayload, adaptive: false });

    if (!adap.ok || !fixed.ok) {
      this.gzLast = null;
      document.getElementById("gz-parity").innerHTML = `<span class="parity-err">Query error: ${escapeHtml(adap.error || fixed.error || "failed")}</span>`;
      document.getElementById("gz-results-tbody").innerHTML = "";
      this._drawGuangzhouCanvas();
      return;
    }
    const rA = adap.queries[0].results;
    const rF = fixed.queries[0].results;
    const stA = adap.queries[0].stats;
    const stF = fixed.queries[0].stats;
    const exactMatch =
      rA.length === rF.length &&
      rA.every(
        (x, i) =>
          x.shape_id === rF[i].shape_id &&
          x.edge_id === rF[i].edge_id &&
          Math.abs(x.distance_radians - rF[i].distance_radians) < 1e-14
      );
    this.gzLast = { results: rA, adapMs: adap._elapsedMs, fixedMs: fixed._elapsedMs, exactMatch };

    const statsLine =
      stA && stF
        ? `<span class="mono">${
            this.lang === "zh"
              ? `工作量实测：adaptive(${stA.mode}) 访 ${stA.nodes_visited} 节点 / 测 ${stA.edges_tested} 边 / 剪 ${stA.subtrees_pruned} · fixed L${this.gzLevel} 访 ${stF.nodes_visited} 单元 / 测 ${stF.edges_tested} 边`
              : `Live workload: adaptive(${stA.mode}) ${stA.nodes_visited} nodes / ${stA.edges_tested} edges / ${stA.subtrees_pruned} pruned · fixed L${this.gzLevel} ${stF.nodes_visited} cells / ${stF.edges_tested} edges`
          }</span>`
        : "";

    document.getElementById("gz-parity").innerHTML = `
      <span class="${exactMatch ? "parity-ok" : "parity-err"}">${
        exactMatch
          ? this.lang === "zh"
            ? `✓ 自适应索引与固定 L${this.gzLevel} 比对通过（${rA.length} 条命中）`
            : `✓ Exact parity between adaptive & fixed L${this.gzLevel} (${rA.length} hits)`
          : "Mismatch detected"
      }</span>
      ${statsLine}
      <span class="mono">${
        this.lang === "zh"
          ? `桥接单次含建库：adaptive ${adap._elapsedMs.toFixed(2)} ms · fixed L${this.gzLevel} ${fixed._elapsedMs.toFixed(2)} ms`
          : `Single-shot bridge (incl. build): adaptive ${adap._elapsedMs.toFixed(2)} ms · fixed L${this.gzLevel} ${fixed._elapsedMs.toFixed(2)} ms`
      }</span>
    `;

    const tbody = document.getElementById("gz-results-tbody");
    if (!rA.length) {
      tbody.innerHTML = `<tr><td colspan="3">${this.lang === "zh" ? "当前半径内无命中设施，请调大最大距离。" : "No shapes within max distance cap."}</td></tr>`;
    } else {
      tbody.innerHTML = rA
        .map((hit, rank) => {
          const item = GZ_SHAPES[hit.shape_id];
          const nm = this.lang === "zh" ? item.nameZh : item.nameEn;
          const segTag = item.shape.type === "polyline" ? ` [e${hit.edge_id}]` : "";
          return `<tr>
            <td class="mono">${rank + 1}</td>
            <td>#${hit.shape_id}${segTag} ${nm}</td>
            <td class="num">${fmtDist(hit.distance_radians)}</td>
          </tr>`;
        })
        .join("");
    }
    this._drawGuangzhouCanvas();
  }

  _drawGuangzhouCanvas() {
    const canvas = document.getElementById("gz-canvas");
    const rect = canvas.getBoundingClientRect();
    const w = Math.max(300, Math.round(rect.width || 760));
    const h = Math.max(260, Math.round(rect.height || 460));
    const dpr = Math.min(window.devicePixelRatio || 1, 2);
    canvas.width = w * dpr;
    canvas.height = h * dpr;
    const ctx = canvas.getContext("2d");
    ctx.scale(dpr, dpr);

    const bg = cssVar("--globe-space");
    const grid = cssVar("--globe-graticule");
    const ink = cssVar("--color-ink");
    const muted = cssVar("--color-muted");
    const accent = cssVar("--color-accent");
    const info = cssVar("--color-info");
    const success = cssVar("--color-success");
    const mono = cssVar("--font-outlier");

    ctx.fillStyle = bg;
    ctx.fillRect(0, 0, w, h);

    const toXY = (lng, lat) => [
      ((lng - GZ_BOUNDS.minLng) / (GZ_BOUNDS.maxLng - GZ_BOUNDS.minLng)) * w,
      ((GZ_BOUNDS.maxLat - lat) / (GZ_BOUNDS.maxLat - GZ_BOUNDS.minLat)) * h,
    ];

    ctx.strokeStyle = grid;
    ctx.lineWidth = 1;
    for (let i = 1; i < 6; i++) {
      const gx = (w * i) / 6;
      const gy = (h * i) / 6;
      ctx.beginPath();
      ctx.moveTo(gx, 0); ctx.lineTo(gx, h);
      ctx.moveTo(0, gy); ctx.lineTo(w, gy);
      ctx.stroke();
    }

    ctx.save();
    ctx.strokeStyle = cssVar("--globe-ocean-lit");
    ctx.lineWidth = 24;
    ctx.lineCap = "round";
    ctx.globalAlpha = 0.65;
    ctx.beginPath();
    const river = [[113.304, 23.111], [113.318, 23.110], [113.329, 23.111], [113.344, 23.109]];
    river.forEach(([ln, la], i) => {
      const [x, y] = toXY(ln, la);
      if (i === 0) ctx.moveTo(x, y);
      else ctx.lineTo(x, y);
    });
    ctx.stroke();
    ctx.restore();

    const hits = this.gzLast?.results || [];
    const hitIds = new Set(hits.map((r) => r.shape_id));
    const winnerId = hits[0]?.shape_id ?? -1;

    const [qx, qy] = toXY(this.gzQuery.lng, this.gzQuery.lat);
    const pxPerDegLat = h / (GZ_BOUNDS.maxLat - GZ_BOUNDS.minLat);
    const pxPerDegLng = w / (GZ_BOUNDS.maxLng - GZ_BOUNDS.minLng);
    const kmPerDegLat = 111.32;
    const kmPerDegLng = 111.32 * Math.cos(this.gzQuery.lat * DEG);
    const ry = (this.gzMaxKm / kmPerDegLat) * pxPerDegLat;
    const rx = (this.gzMaxKm / kmPerDegLng) * pxPerDegLng;

    ctx.save();
    ctx.strokeStyle = accent;
    ctx.globalAlpha = 0.4;
    ctx.setLineDash([5, 4]);
    ctx.lineWidth = 1.25;
    ctx.beginPath();
    ctx.ellipse(qx, qy, rx, ry, 0, 0, Math.PI * 2);
    ctx.stroke();
    ctx.restore();

    GZ_SHAPES.forEach((item, id) => {
      const isWin = id === winnerId;
      const isHit = hitIds.has(id);
      if (item.shape.type === "polyline") {
        ctx.save();
        ctx.strokeStyle = isWin ? success : isHit ? accent : info;
        ctx.lineWidth = isWin ? 3.5 : isHit ? 2.4 : 1.6;
        ctx.globalAlpha = isHit ? 0.95 : 0.6;
        ctx.beginPath();
        item.shape.coordinates.forEach(([ln, la], idx) => {
          const [x, y] = toXY(ln, la);
          if (idx === 0) ctx.moveTo(x, y);
          else ctx.lineTo(x, y);
        });
        ctx.stroke();

        const matchedEdges = hits.filter((r) => r.shape_id === id);
        for (const hEdge of matchedEdges) {
          const c0 = item.shape.coordinates[hEdge.edge_id];
          const c1 = item.shape.coordinates[hEdge.edge_id + 1];
          if (c0 && c1) {
            const [ax, ay] = toXY(...c0);
            const [bx, by] = toXY(...c1);
            const [cx, cy] = closestPointOnSegment2D(qx, qy, ax, ay, bx, by);
            ctx.strokeStyle = isWin ? success : accent;
            ctx.lineWidth = isWin ? 2 : 1.1;
            ctx.setLineDash([3, 3]);
            ctx.beginPath();
            ctx.moveTo(qx, qy);
            ctx.lineTo(cx, cy);
            ctx.stroke();
            ctx.setLineDash([]);
            ctx.fillStyle = isWin ? success : accent;
            ctx.beginPath();
            ctx.arc(cx, cy, 3.5, 0, Math.PI * 2);
            ctx.fill();
          }
        }

        const [lx, ly] = toXY(...item.shape.coordinates[1]);
        ctx.fillStyle = isWin ? success : isHit ? ink : muted;
        ctx.font = `600 11px ${mono}`;
        ctx.fillText(`#${id}`, lx + 6, ly - 6);
        ctx.restore();
      } else {
        const [x, y] = toXY(...item.shape.coordinates);
        if (isHit) {
          ctx.save();
          ctx.strokeStyle = isWin ? success : accent;
          ctx.lineWidth = isWin ? 2 : 1.1;
          ctx.setLineDash([3, 3]);
          ctx.beginPath();
          ctx.moveTo(qx, qy);
          ctx.lineTo(x, y);
          ctx.stroke();
          ctx.restore();
        }
        ctx.beginPath();
        ctx.arc(x, y, isWin ? 6.5 : isHit ? 5 : 3.8, 0, Math.PI * 2);
        ctx.fillStyle = isWin ? success : isHit ? accent : muted;
        ctx.fill();
        ctx.strokeStyle = bg;
        ctx.lineWidth = 1.5;
        ctx.stroke();
        if (isHit) {
          ctx.fillStyle = ink;
          ctx.font = `600 11px ${mono}`;
          ctx.fillText(`#${id}`, x + 8, y + 4);
        }
      }
    });

    ctx.save();
    ctx.strokeStyle = ink;
    ctx.lineWidth = 1.8;
    ctx.beginPath();
    ctx.arc(qx, qy, 8, 0, Math.PI * 2);
    ctx.moveTo(qx - 13, qy); ctx.lineTo(qx - 4, qy);
    ctx.moveTo(qx + 4, qy); ctx.lineTo(qx + 13, qy);
    ctx.moveTo(qx, qy - 13); ctx.lineTo(qx, qy - 4);
    ctx.moveTo(qx, qy + 4); ctx.lineTo(qx, qy + 13);
    ctx.stroke();
    ctx.restore();
  }

  // ---- SCENE B: TRANS-PACIFIC ----
  _runPacific() {
    if (!this.pacGlobe) return;
    const region = {
      type: "route",
      aLat: 39.9042,
      aLng: 116.4074,
      bLat: 37.7749,
      bLng: -122.4194,
      corridorKm: this.pacWidth,
    };
    this.pacGlobe.setRegion(region);
    if (!this.client.isReady()) return;

    const out = this.client.coverQuery({
      mode: "route",
      a_lat: 39.9042,
      a_lng: 116.4074,
      b_lat: 37.7749,
      b_lng: -122.4194,
      corridor_km: this.pacWidth,
      min_level: 3,
      max_level: this.pacMaxLevel,
      level_mod: 1,
      max_cells: this.pacMaxCells,
      interior: false,
      max_work: 20000,
      max_output_cells: 512,
    });
    if (!out || !out.ok) {
      this.pacGlobe.setCells([]);
      this.pacGeoJson = null;
      document.getElementById("btn-pac-export").disabled = true;
      document.getElementById("pac-foot").textContent =
        this.lang === "zh"
          ? `覆盖计算错误：${out?.error || "未知错误"}`
          : `Covering error: ${out?.error || "unknown error"}`;
      document.getElementById("pac-stats").innerHTML = "";
      return;
    }
    const cells = out.cells.map((c) => ({
      ...c,
      center: [c.center[1], c.center[0]],
      vertices: c.vertices.map((v) => [v[1], v[0]]),
    }));
    this.pacGlobe.setCells(cells);
    this.pacGeoJson = out.geojson || null;
    document.getElementById("btn-pac-export").disabled = !this.pacGeoJson;

    const ratio = Number.isFinite(out.cover_ratio) ? `${out.cover_ratio.toFixed(2)}×` : "—";
    const areaM = `${(out.total_area_km2 / 1e6).toFixed(2)}M km²`;
    document.getElementById("pac-foot").textContent =
      this.lang === "zh"
        ? `大圆跨日界线实测：${cells.length} 单元 · 覆盖倍率 ${ratio} · 耗时 ${out._elapsedMs.toFixed(2)} ms`
        : `Antimeridian great-circle covering: ${cells.length} cells · ratio ${ratio} · ${out._elapsedMs.toFixed(2)} ms`;

    const stats = [
      [this.lang === "zh" ? "覆盖单元数" : "Covered cells", String(cells.length)],
      [this.lang === "zh" ? "覆盖倍率" : "Cover ratio", ratio],
      [this.lang === "zh" ? "总覆盖面积" : "Covered area", areaM],
      [this.lang === "zh" ? "校验结论" : "Verification", out.containment_verified ? "sound_exterior ✓" : "unchecked"],
    ];
    document.getElementById("pac-stats").innerHTML = stats
      .map(([k, v]) => `<div><dt>${k}</dt><dd>${v}</dd></div>`)
      .join("");
  }

  // ---- SCENE C: HOLED GEOFENCE ----
  _runGeofence() {
    document.getElementById("geo-coords").textContent = `${this.geoProbe.lat.toFixed(4)}°N, ${this.geoProbe.lng.toFixed(4)}°E`;
    if (!this.client.isReady()) {
      this.geoLast = null;
      document.getElementById("geo-verdict").textContent = "—";
      document.getElementById("geo-json").textContent = "";
      this._drawGeofenceCanvas();
      return;
    }
    const payload = {
      cell_level: 10,
      adaptive: true,
      shapes: [
        { type: "polygon", coordinates: [GEOFENCE_OUTER, GEOFENCE_HOLE] },
        { type: "polygon", coordinates: [GEOFENCE_OUTER] },
        { type: "polygon", coordinates: [GEOFENCE_HOLE_CCW] },
      ],
      queries: [
        { type: "contains_point", coordinates: [this.geoProbe.lng, this.geoProbe.lat], model: this.geoModel },
        { type: "closest_edge", coordinates: [this.geoProbe.lng, this.geoProbe.lat], max_results: 6 },
      ],
    };
    const res = this.client.shapeQuery(payload);
    if (!res || !res.ok) {
      this.geoLast = null;
      document.getElementById("geo-verdict").innerHTML = `<span class="parity-err">Query error: ${escapeHtml(res?.error || "failed")}</span>`;
      document.getElementById("geo-json").textContent = JSON.stringify(res || {}, null, 2);
      this._drawGeofenceCanvas();
      return;
    }
    const hitIds = res.queries[0].shape_ids || [];
    const closestAll = res.queries[1].results || [];
    const isInside = hitIds.includes(0);
    const inHole = !isInside && hitIds.includes(1);

    const nearestHoled = closestAll.find((r) => r.shape_id === 0) || null;
    const nearestShell = closestAll.find((r) => r.shape_id === 1) || null;
    const nearestHoleRing = closestAll.find((r) => r.shape_id === 2) || null;

    let ringLabelEn = "";
    let ringLabelZh = "";
    if (nearestHoled && nearestShell && nearestHoleRing) {
      const dH = Math.abs(nearestHoled.distance_radians - nearestHoleRing.distance_radians);
      const dS = Math.abs(nearestHoled.distance_radians - nearestShell.distance_radians);
      if (dH < dS && dH < 1e-12) {
        ringLabelEn = "hole ring";
        ringLabelZh = "内孔环";
      } else if (dS <= dH && dS < 1e-12) {
        ringLabelEn = "outer shell";
        ringLabelZh = "外环边界";
      }
    } else if (nearestHoled && nearestHoleRing && Math.abs(nearestHoled.distance_radians - nearestHoleRing.distance_radians) < 1e-12) {
      ringLabelEn = "hole ring";
      ringLabelZh = "内孔环";
    } else if (nearestHoled && nearestShell && Math.abs(nearestHoled.distance_radians - nearestShell.distance_radians) < 1e-12) {
      ringLabelEn = "outer shell";
      ringLabelZh = "外环边界";
    }

    this.geoLast = { isInside, inHole, nearest: nearestHoled, raw: res };

    const verdictEl = document.getElementById("geo-verdict");
    const statusText = isInside
      ? this.lang === "zh" ? "✓ 命中电子围栏（位于外壳内部且在孔洞之外）" : "✓ INSIDE geofence (inside outer shell, outside hole)"
      : inHole
        ? this.lang === "zh" ? "○ 位于内孔排除区（形状 #0 未命中，形状 #1 外壳命中）" : "○ EXCLUDED inside interior hole (shape #0 excluded, shell #1 matched)"
        : this.lang === "zh" ? "× 位于电子围栏外部" : "× OUTSIDE geofence";

    const ringSuffix =
      this.lang === "zh"
        ? ringLabelZh ? `（${ringLabelZh}）` : ""
        : ringLabelEn ? ` (${ringLabelEn})` : "";

    const edgeNote = nearestHoled
      ? this.lang === "zh"
        ? `最近边界：形状 #0 细分边 #${nearestHoled.edge_id}${ringSuffix}，相距 ${fmtDist(nearestHoled.distance_radians)}`
        : `Nearest boundary: shape #0 tessellated edge #${nearestHoled.edge_id}${ringSuffix}, ${fmtDist(nearestHoled.distance_radians)}`
      : "—";

    verdictEl.innerHTML = `
      <span class="${isInside ? "parity-ok" : inHole ? "parity-warn" : "parity-err"}">${statusText}</span>
      <span class="mono">${edgeNote}</span>
    `;
    const cleanJson = { ...res };
    delete cleanJson._elapsedMs;
    document.getElementById("geo-json").textContent = JSON.stringify(cleanJson, null, 2);
    this._drawGeofenceCanvas();
  }

  _drawGeofenceCanvas() {
    const canvas = document.getElementById("geo-canvas");
    const rect = canvas.getBoundingClientRect();
    const w = Math.max(300, Math.round(rect.width || 760));
    const h = Math.max(260, Math.round(rect.height || 460));
    const dpr = Math.min(window.devicePixelRatio || 1, 2);
    canvas.width = w * dpr;
    canvas.height = h * dpr;
    const ctx = canvas.getContext("2d");
    ctx.scale(dpr, dpr);

    const bg = cssVar("--globe-space");
    const grid = cssVar("--globe-graticule");
    const cellFill = cssVar("--globe-cell-fill");
    const cellStroke = cssVar("--globe-cell-stroke");
    const regionCol = cssVar("--globe-region");
    const accent = cssVar("--color-accent");
    const success = cssVar("--color-success");
    const ink = cssVar("--color-ink");
    const mono = cssVar("--font-outlier");

    ctx.fillStyle = bg;
    ctx.fillRect(0, 0, w, h);

    const toXY = (lng, lat) => [
      ((lng - GEOFENCE_BOUNDS.minLng) / (GEOFENCE_BOUNDS.maxLng - GEOFENCE_BOUNDS.minLng)) * w,
      ((GEOFENCE_BOUNDS.maxLat - lat) / (GEOFENCE_BOUNDS.maxLat - GEOFENCE_BOUNDS.minLat)) * h,
    ];

    ctx.strokeStyle = grid;
    ctx.lineWidth = 1;
    for (let lat = 24; lat <= 36; lat += 3) {
      const [, y] = toXY(120, lat);
      ctx.beginPath(); ctx.moveTo(0, y); ctx.lineTo(w, y); ctx.stroke();
    }
    for (let lng = 117; lng <= 132; lng += 3) {
      const [x] = toXY(lng, 30);
      ctx.beginPath(); ctx.moveTo(x, 0); ctx.lineTo(x, h); ctx.stroke();
    }

    ctx.save();
    ctx.beginPath();
    for (const ring of [GEOFENCE_OUTER, GEOFENCE_HOLE]) {
      ring.forEach(([ln, la], idx) => {
        const [x, y] = toXY(ln, la);
        if (idx === 0) ctx.moveTo(x, y);
        else ctx.lineTo(x, y);
      });
      ctx.closePath();
    }
    ctx.fillStyle = cellFill;
    ctx.globalAlpha = 0.25;
    ctx.fill("evenodd");
    ctx.globalAlpha = 1;

    ctx.strokeStyle = cellStroke;
    ctx.lineWidth = 2.2;
    ctx.beginPath();
    GEOFENCE_OUTER.forEach(([ln, la], idx) => {
      const [x, y] = toXY(ln, la);
      if (idx === 0) ctx.moveTo(x, y);
      else ctx.lineTo(x, y);
    });
    ctx.stroke();

    ctx.strokeStyle = regionCol;
    ctx.lineWidth = 2.0;
    ctx.setLineDash([6, 4]);
    ctx.beginPath();
    GEOFENCE_HOLE.forEach(([ln, la], idx) => {
      const [x, y] = toXY(ln, la);
      if (idx === 0) ctx.moveTo(x, y);
      else ctx.lineTo(x, y);
    });
    ctx.stroke();
    ctx.setLineDash([]);

    const [hx, hy] = toXY(124.9, 29.0);
    ctx.fillStyle = regionCol;
    ctx.font = `600 12px ${mono}`;
    ctx.textAlign = "center";
    ctx.fillText(this.lang === "zh" ? "HOLE（孔洞排除区）" : "EXCLUDED HOLE", hx, hy - 14);
    ctx.restore();

    const [px, py] = toXY(this.geoProbe.lng, this.geoProbe.lat);
    const col = this.geoLast?.isInside ? success : this.geoLast?.inHole ? accent : regionCol;
    ctx.save();
    ctx.strokeStyle = col;
    ctx.fillStyle = col;
    ctx.lineWidth = 2;
    ctx.beginPath();
    ctx.arc(px, py, 8, 0, Math.PI * 2);
    ctx.stroke();
    ctx.beginPath();
    ctx.arc(px, py, 3.5, 0, Math.PI * 2);
    ctx.fill();
    ctx.fillStyle = ink;
    ctx.font = `600 11px ${mono}`;
    ctx.fillText("P", px + 11, py + 4);
    ctx.restore();
  }

  // ---- SCENE D: LIVE ENGINE 3D BVH & S2 TRACE REPLAY ----
  _formatCsvArchiveNote() {
    const find = (dist, method) =>
      this.archiveRows.find(
        (r) => r.target === "wasm-gc" && r.kind === "point" && r.distribution === dist && r.shapes === 5000 && r.method === method
      );
    const adap = find(this.bvhDist, "adaptive");
    const l12 = find(this.bvhDist, "fixed12");
    const chord = find(this.bvhDist, "chord");

    if (!adap) {
      return this.lang === "zh"
        ? "归档 CSV 数据加载中（来源：web/data/m25-index.csv）。"
        : "Loading archived metrics from web/data/m25-index.csv...";
    }
    const avgE = (adap.edges_32 / 32).toFixed(2);
    const avgN = (adap.nodes_32 / 32).toFixed(2);
    const distName = this.t(`dist.${this.bvhDist}`);
    if (this.lang === "zh") {
      return `归档实测（WASM-GC · 5,000 ${distName} · 来自 m25-index.csv）：自适应查询 ${adap.query_us.toFixed(3)} µs（建库 ${adap.build_ms.toFixed(3)} ms，分裂 ${adap.splits} 次，叶峰值 ${adap.max_leaf_blocks}，单次均值 ${avgE} 边 / ${avgN} 节点）；对照固定 L12 ${l12 ? l12.query_us.toFixed(3) : "—"} µs、弦长²全扫 ${chord ? chord.query_us.toFixed(3) : "—"} µs。`;
    }
    return `Archived M2.5 (WASM-GC · 5,000 ${distName} · from m25-index.csv): adaptive ${adap.query_us.toFixed(3)} µs (build ${adap.build_ms.toFixed(3)} ms, ${adap.splits} splits, max leaf ${adap.max_leaf_blocks}, mean ${avgE} edges / ${avgN} nodes); vs Fixed L12 ${l12 ? l12.query_us.toFixed(3) : "—"} µs & chord² scan ${chord ? chord.query_us.toFixed(3) : "—"} µs.`;
  }

  _rebuildBvhLab() {
    const rng = makeRng(1217);
    const liveShapes = [];
    const pointsXyz = [];
    let queryLngLat = [113.3214, 23.1234];

    for (let i = 0; i < this.bvhCount; i++) {
      let lng, lat;
      if (this.bvhDist === "local") {
        lng = 113.321 + (rng() - 0.5) * 0.001;
        lat = 23.123 + (rng() - 0.5) * 0.001;
      } else if (this.bvhDist === "identical") {
        lng = 113.321;
        lat = 23.123;
      } else {
        lng = rng() * 360 - 180;
        lat = Math.asin(rng() * 2 - 1) * (180 / Math.PI);
      }
      liveShapes.push({ type: "point", coordinates: [lng, lat] });
      pointsXyz.push(latLngToXyz(lat, lng));
    }
    if (this.bvhDist === "global") {
      queryLngLat = [120, 30];
    }
    const targetXyz = latLngToXyz(queryLngLat[1], queryLngLat[0]);

    const liveBox = document.getElementById("bvh-live-box");
    const statsGrid = document.getElementById("bvh-stats-grid");
    const warningsEl = document.getElementById("bvh-trace-warnings");
    const badgeEl = document.getElementById("bvh-trace-badge");
    document.getElementById("bvh-archive-box").textContent = this._formatCsvArchiveNote();

    if (!this.client.isReady()) {
      this._stopBvhPlay();
      this.bvhData = null;
      this.bvhStep = 0;
      liveBox.textContent = "—";
      statsGrid.innerHTML = "";
      warningsEl.hidden = true;
      warningsEl.innerHTML = "";
      badgeEl.textContent = this.lang === "zh" ? "引擎未就绪" : "Unavailable";
      this._rebuildBvhTimeline();
      this._renderBvhStep(false);
      return;
    }

    const baseQ = {
      cell_level: 12,
      shapes: liveShapes,
      queries: [{ type: "closest_edge", coordinates: queryLngLat, max_results: 3 }],
    };

    const wantAdaptiveTrace = this.bvhPath === "adaptive";
    const adap = this.client.shapeQuery({
      ...baseQ,
      adaptive: true,
      include_stats: true,
      include_trace: wantAdaptiveTrace,
      max_trace_events: MAX_TRACE_EVENTS,
    });
    const fixed = this.client.shapeQuery({
      ...baseQ,
      adaptive: false,
      include_stats: true,
      include_trace: !wantAdaptiveTrace,
      max_trace_events: MAX_TRACE_EVENTS,
    });

    if (!adap.ok || !fixed.ok) {
      this._stopBvhPlay();
      this.bvhData = null;
      this.bvhStep = 0;
      liveBox.innerHTML = `<span class="parity-err">Query error: ${escapeHtml(adap.error || fixed.error || "failed")}</span>`;
      statsGrid.innerHTML = "";
      warningsEl.hidden = true;
      warningsEl.innerHTML = "";
      badgeEl.textContent = this.lang === "zh" ? "查询失败" : "Error";
      this._rebuildBvhTimeline();
      this._renderBvhStep(false);
      return;
    }

    const qA = adap.queries[0];
    const qF = fixed.queries[0];
    const rA = qA.results || [];
    const rF = qF.results || [];
    const parity =
      rA.length === rF.length &&
      rA.every(
        (x, i) =>
          x.shape_id === rF[i].shape_id &&
          x.edge_id === rF[i].edge_id &&
          Math.abs(x.distance_radians - rF[i].distance_radians) < 1e-14
      );
    const top = rA[0];

    const activeResp = wantAdaptiveTrace ? adap : fixed;
    const activeQ = wantAdaptiveTrace ? qA : qF;
    const trace = activeQ.trace || null;
    const stats = activeQ.stats || null;
    const summary = activeResp.index_summary || null;

    const frames = trace ? buildTraceFrames(trace, stats, activeQ.results) : [];
    this.bvhData = {
      pointsXyz,
      targetXyz,
      trace,
      stats,
      summary,
      results: activeQ.results || [],
      frames,
      parity,
      top,
      adapMs: adap._elapsedMs,
      fixedMs: fixed._elapsedMs,
      wantAdaptiveTrace,
    };
    this.bvhStep = frames.length > 0 ? frames.length - 1 : 0;
    this._renderBvhMeta();
    this._rebuildBvhTimeline();
    this._renderBvhStep(true);
  }

  _renderBvhMeta() {
    if (!this.bvhData) return;
    const { trace, stats, summary, parity, top, adapMs, fixedMs, wantAdaptiveTrace } = this.bvhData;
    const liveBox = document.getElementById("bvh-live-box");
    const statsGrid = document.getElementById("bvh-stats-grid");
    const warningsEl = document.getElementById("bvh-trace-warnings");
    const badgeEl = document.getElementById("bvh-trace-badge");
    document.getElementById("bvh-archive-box").textContent = this._formatCsvArchiveNote();

    const smallSetNote =
      this.bvhCount <= 32 && wantAdaptiveTrace
        ? `<span class="parity-warn">${
            this.lang === "zh"
              ? "纯点集不超过 32 个点时，自适应路径直接走 fallback_scan 顺扫，不建树。"
              : "At ≤32 points, the live adaptive path executes fallback_scan directly without building a BVH tree."
          }</span>`
        : "";

    liveBox.innerHTML = `
      <span class="${parity ? "parity-ok" : "parity-err"}">${
        parity
          ? this.lang === "zh"
            ? `✓ 自适应索引与固定 L12 比对通过（${this.bvhCount} 点，角距差小于 1e-14 弧度）`
            : `✓ Adaptive vs. fixed L12 (${this.bvhCount} points) · exact parity on IDs, distances within 1e-14 rad`
          : this.lang === "zh"
            ? `自适应索引与固定 L12 的查询结果不一致（${this.bvhCount} 点）`
            : `Adaptive and fixed L12 results mismatch (${this.bvhCount} points)`
      }</span>
      <span class="mono">${
        top
          ? `Adaptive #${top.shape_id} · ${fmtDist(top.distance_radians)} (${top.distance_radians.toExponential(3)} rad)`
          : "No hit"
      }</span>
      <span class="mono">${
        this.lang === "zh"
          ? `单次桥接含建库：adaptive ${adapMs.toFixed(2)} ms · fixed L12 ${fixedMs.toFixed(2)} ms`
          : `Bridge call (incl. build): adaptive ${adapMs.toFixed(2)} ms · fixed L12 ${fixedMs.toFixed(2)} ms`
      }</span>
      ${smallSetNote}
    `;

    // Real stats grid directly from include_stats
    if (stats) {
      const cells = [
        [this.lang === "zh" ? "执行路径" : "Exec mode", stats.mode],
        [this.lang === "zh" ? "BVH 节点 / 分裂" : "Nodes / Splits", summary ? `${summary.node_count} / ${stats.splits}` : String(stats.splits)],
        [this.lang === "zh" ? "叶峰值" : "Max leaf", String(stats.max_leaf_blocks)],
        [this.lang === "zh" ? "访问节点" : "Nodes visited", String(stats.nodes_visited)],
        [this.lang === "zh" ? "实测边数" : "Edges tested", String(stats.edges_tested)],
        [this.lang === "zh" ? "剪枝子树" : "Subtrees pruned", String(stats.subtrees_pruned)],
      ];
      statsGrid.innerHTML = cells.map(([k, v]) => `<div><dt>${escapeHtml(k)}</dt><dd>${escapeHtml(v)}</dd></div>`).join("");
    } else {
      statsGrid.innerHTML = "";
    }

    // Separate budget warnings per docs/M4B_TRACE.md
    const warns = [];
    if (!trace) {
      warns.push(
        this.lang === "zh"
          ? "当前引擎响应未包含 trace 字段，无法回放遍历轨迹。"
          : "Current engine did not return trace payload; playback unavailable."
      );
      badgeEl.textContent = this.lang === "zh" ? "无轨迹字段" : "No Trace";
    } else {
      badgeEl.textContent =
        this.lang === "zh"
          ? `实时轨迹 · ${trace.mode}`
          : `Live Trace · ${trace.mode}`;
      if (trace.mode === "tree" && trace.nodes_complete === false) {
        const shown = Array.isArray(trace.nodes) ? trace.nodes.length : 0;
        const total = Number.isInteger(trace.node_count) ? trace.node_count : shown;
        warns.push(
          this.lang === "zh"
            ? `已展示 ${shown} / ${total} 个节点（部分内部节点按预算折叠）`
            : `Showing ${shown} / ${total} BVH nodes (unexpanded subtrees collapsed)`
        );
      }
      if (trace.truncated === true) {
        warns.push(
          this.lang === "zh"
            ? `事件只展示前缀（达到单次 ${MAX_TRACE_EVENTS} 条轨迹预算上限）`
            : `Events show prefix only (${MAX_TRACE_EVENTS}-event trace budget reached)`
        );
      }
    }

    if (warns.length) {
      warningsEl.hidden = false;
      warningsEl.innerHTML = warns.map((w) => `<span class="trace-warn-pill">${escapeHtml(w)}</span>`).join("");
    } else {
      warningsEl.hidden = true;
      warningsEl.innerHTML = "";
    }
  }

  _rebuildBvhTimeline() {
    const list = document.getElementById("bvh-timeline");
    if (!this.bvhData || !this.bvhData.frames.length) {
      list.innerHTML = "";
      return;
    }
    list.innerHTML = this.bvhData.frames
      .map((f, idx) => {
        const lbl = this.lang === "zh" ? f.detailZh : f.detailEn;
        return `<li data-frame-idx="${idx}" style="cursor:pointer" class="${f.kind === "prune_node" ? "is-pruned" : ""}">${idx}. ${escapeHtml(lbl)}</li>`;
      })
      .join("");
  }

  _startBvhPlay() {
    if (!this.bvhData || this.bvhData.frames.length <= 1) return;
    if (this.bvhTimer) clearInterval(this.bvhTimer);
    if (this.bvhStep >= this.bvhData.frames.length - 1) {
      this.bvhStep = 0;
      this._renderBvhStep(true);
    }
    document.getElementById("bvh-play").textContent = this.t("bvh.pause");
    this.bvhTimer = setInterval(() => {
      if (!this.bvhData) return;
      if (this.bvhStep >= this.bvhData.frames.length - 1) {
        this._stopBvhPlay();
        return;
      }
      this.bvhStep += 1;
      this._renderBvhStep(true);
    }, 520);
  }

  _stopBvhPlay() {
    if (this.bvhTimer) {
      clearInterval(this.bvhTimer);
      this.bvhTimer = 0;
    }
    const playBtn = document.getElementById("bvh-play");
    if (playBtn) playBtn.textContent = this.t("bvh.play");
  }

  _renderBvhStep(scrollList = true) {
    const counterEl = document.getElementById("bvh-step-counter");
    const noteEl = document.getElementById("bvh-step-note");
    const list = document.getElementById("bvh-timeline");

    if (!this.bvhData || !this.bvhData.frames.length) {
      counterEl.textContent = this.lang === "zh" ? "步骤 0 / 0" : "Step 0 / 0";
      noteEl.textContent = this.lang === "zh" ? "暂无可回放轨迹事件。" : "No trace events available.";
      list.innerHTML = "";
      this._drawBvhCanvas();
      return;
    }

    const maxIdx = this.bvhData.frames.length - 1;
    this.bvhStep = Math.max(0, Math.min(maxIdx, this.bvhStep));
    const frame = this.bvhData.frames[this.bvhStep];
    let stepText = this.lang === "zh" ? frame.detailZh : frame.detailEn;

    // If truncated and prefix incumbent differs from authoritative results[0], surface both honestly.
    const authWin = this.bvhData.results && this.bvhData.results[0];
    if (
      this.bvhData.trace?.truncated === true &&
      this.bvhStep === maxIdx &&
      authWin &&
      frame.bestShapeId !== authWin.shape_id
    ) {
      stepText +=
        this.lang === "zh"
          ? ` ｜ 引擎权威最终命中：#${authWin.shape_id} (${fmtDist(authWin.distance_radians)})`
          : ` | Authoritative final hit (results[0]): #${authWin.shape_id} (${fmtDist(authWin.distance_radians)})`;
    }

    counterEl.textContent =
      this.lang === "zh"
        ? `步骤 ${this.bvhStep} / ${maxIdx}`
        : `Step ${this.bvhStep} / ${maxIdx}`;
    noteEl.textContent = stepText;

    // Lightweight class toggle + exact rect-diff container-local scroll (never scrolls outer page)
    const items = list.children;
    for (let i = 0; i < items.length; i++) {
      items[i].classList.toggle("is-current", i === this.bvhStep);
    }
    const cur = items[this.bvhStep];
    if (scrollList && cur) {
      const listRect = list.getBoundingClientRect();
      const curRect = cur.getBoundingClientRect();
      if (listRect.height > 0 && curRect.height > 0) {
        if (curRect.top < listRect.top) {
          list.scrollTop += curRect.top - listRect.top;
        } else if (curRect.bottom > listRect.bottom) {
          list.scrollTop += curRect.bottom - listRect.bottom;
        }
      }
    }

    this._drawBvhCanvas();
  }

  _computeFitTransform() {
    const { pointsXyz, targetXyz, trace } = this.bvhData;
    let minX = targetXyz[0], maxX = targetXyz[0];
    let minY = targetXyz[1], maxY = targetXyz[1];
    let minZ = targetXyz[2], maxZ = targetXyz[2];
    const includePt = ([x, y, z]) => {
      if (x < minX) minX = x; if (x > maxX) maxX = x;
      if (y < minY) minY = y; if (y > maxY) maxY = y;
      if (z < minZ) minZ = z; if (z > maxZ) maxZ = z;
    };
    for (const p of pointsXyz) includePt(p);
    if (trace && Array.isArray(trace.nodes)) {
      for (const n of trace.nodes) {
        if (Array.isArray(n.bbox_xyz) && n.bbox_xyz.length === 6) {
          includePt([n.bbox_xyz[0], n.bbox_xyz[1], n.bbox_xyz[2]]);
          includePt([n.bbox_xyz[3], n.bbox_xyz[4], n.bbox_xyz[5]]);
        }
      }
    }
    const cx = (minX + maxX) * 0.5;
    const cy = (minY + maxY) * 0.5;
    const cz = (minZ + maxZ) * 0.5;
    const span = Math.max(maxX - minX, maxY - minY, maxZ - minZ);
    const useFit = this.bvhView === "fit" && span > 1e-12 && span < 1.25;
    return {
      useFit,
      center: useFit ? [cx, cy, cz] : [0, 0, 0],
      halfSpan: useFit ? span * 0.68 : 1.0,
      rawSpan: span,
    };
  }

  _drawBvhCanvas() {
    const canvas = document.getElementById("bvh-canvas");
    const rect = canvas.getBoundingClientRect();
    const w = Math.max(300, Math.round(rect.width || 760));
    const h = Math.max(260, Math.round(rect.height || 440));
    const dpr = Math.min(window.devicePixelRatio || 1, 2);
    canvas.width = w * dpr;
    canvas.height = h * dpr;
    const ctx = canvas.getContext("2d");
    ctx.scale(dpr, dpr);

    const bg = cssVar("--globe-space");
    const graticule = cssVar("--globe-graticule");
    const rim = cssVar("--globe-rim");
    const accent = cssVar("--color-accent");
    const info = cssVar("--color-info");
    const success = cssVar("--color-success");
    const muted = cssVar("--color-muted");
    const ink = cssVar("--color-ink");
    const regionCol = cssVar("--globe-region");
    const paper2 = cssVar("--color-paper-2");
    const mono = cssVar("--font-outlier");

    ctx.fillStyle = bg;
    ctx.fillRect(0, 0, w, h);

    if (!this.bvhData) return;

    const fit = this._computeFitTransform();
    const cx = w * 0.5;
    const cy = h * 0.5;
    const r = Math.min(w, h) * 0.39;
    const cosY = Math.cos(this.bvhYaw);
    const sinY = Math.sin(this.bvhYaw);
    const cosP = Math.cos(this.bvhPitch);
    const sinP = Math.sin(this.bvhPitch);

    const project = ([wx, wy, wz]) => {
      const nx = (wx - fit.center[0]) / fit.halfSpan;
      const ny = (wy - fit.center[1]) / fit.halfSpan;
      const nz = (wz - fit.center[2]) / fit.halfSpan;
      const rx = nx * cosY - ny * sinY;
      const ry = nx * sinY + ny * cosY;
      const rz = nz;
      const py = ry * cosP - rz * sinP;
      const pz = ry * sinP + rz * cosP;
      return [cx + rx * r, cy - pz * r, py];
    };

    // Background reference geometry: unit sphere (global) or local XYZ triad (fit bounds)
    ctx.save();
    if (!fit.useFit) {
      ctx.strokeStyle = rim;
      ctx.globalAlpha = 0.48;
      ctx.lineWidth = 1.25;
      ctx.beginPath();
      ctx.arc(cx, cy, r, 0, Math.PI * 2);
      ctx.stroke();

      ctx.strokeStyle = graticule;
      ctx.globalAlpha = 0.52;
      ctx.lineWidth = 1;
      const drawCircle = (fn) => {
        ctx.beginPath();
        for (let i = 0; i <= 72; i++) {
          const a = (i / 72) * Math.PI * 2;
          const [sx, sy] = project(fn(a));
          if (i === 0) ctx.moveTo(sx, sy);
          else ctx.lineTo(sx, sy);
        }
        ctx.stroke();
      };
      drawCircle((a) => [Math.cos(a), Math.sin(a), 0]);
      drawCircle((a) => [Math.cos(a), 0, Math.sin(a)]);
      drawCircle((a) => [0, Math.cos(a), Math.sin(a)]);
    } else {
      // Subtle isometric bounding grid around local XYZ origin
      ctx.strokeStyle = graticule;
      ctx.globalAlpha = 0.45;
      ctx.lineWidth = 1;
      const g = fit.halfSpan;
      const [ox, oy] = project(fit.center);
      for (const [dv, lbl] of [
        [[g * 1.05, 0, 0], "+X"],
        [[0, g * 1.05, 0], "+Y"],
        [[0, 0, g * 1.05], "+Z"],
      ]) {
        const [ax, ay] = project([fit.center[0] + dv[0], fit.center[1] + dv[1], fit.center[2] + dv[2]]);
        ctx.beginPath();
        ctx.moveTo(ox, oy);
        ctx.lineTo(ax, ay);
        ctx.stroke();
        ctx.fillStyle = muted;
        ctx.globalAlpha = 0.85;
        ctx.font = `600 10px ${mono}`;
        ctx.fillText(lbl, ax + 4, ay + 3);
        ctx.globalAlpha = 0.45;
      }
    }
    ctx.restore();

    const frame = this.bvhData.frames[this.bvhStep] || null;
    const trace = this.bvhData.trace;
    const edges = [
      [0, 1], [1, 3], [3, 2], [2, 0],
      [4, 5], [5, 7], [7, 6], [6, 4],
      [0, 4], [1, 5], [2, 6], [3, 7],
    ];

    // Draw real BVH 3D XYZ bounding boxes from trace.nodes (only when trace.mode === "tree")
    if (trace && trace.mode === "tree" && Array.isArray(trace.nodes)) {
      // Explicit parent-child hierarchy connectors (parent_id >= 0) per docs/M4B_TRACE.md
      const nodeById = new Map();
      for (const n of trace.nodes) nodeById.set(n.node_id, n);
      ctx.save();
      ctx.strokeStyle = graticule;
      ctx.lineWidth = 0.9;
      ctx.setLineDash([2, 3]);
      ctx.globalAlpha = 0.45;
      ctx.beginPath();
      for (const node of trace.nodes) {
        if (node.parent_id < 0) continue;
        const parent = nodeById.get(node.parent_id);
        if (!parent || !Array.isArray(node.bbox_xyz) || !Array.isArray(parent.bbox_xyz)) continue;
        const [cx1, cy1] = project([
          (node.bbox_xyz[0] + node.bbox_xyz[3]) * 0.5,
          (node.bbox_xyz[1] + node.bbox_xyz[4]) * 0.5,
          (node.bbox_xyz[2] + node.bbox_xyz[5]) * 0.5,
        ]);
        const [cx0, cy0] = project([
          (parent.bbox_xyz[0] + parent.bbox_xyz[3]) * 0.5,
          (parent.bbox_xyz[1] + parent.bbox_xyz[4]) * 0.5,
          (parent.bbox_xyz[2] + parent.bbox_xyz[5]) * 0.5,
        ]);
        ctx.moveTo(cx0, cy0);
        ctx.lineTo(cx1, cy1);
      }
      ctx.stroke();
      ctx.restore();

      for (const node of trace.nodes) {
        if (!Array.isArray(node.bbox_xyz) || node.bbox_xyz.length !== 6) continue;
        const nid = node.node_id;
        const isCur = frame && frame.nodeId === nid;
        const isVis = frame && frame.visited.has(nid);
        const isPruned = frame && frame.pruned.has(nid);
        const isQueued = frame && frame.queued.has(nid);
        const isCollapsed = node.collapsed === true;

        const [minX, minY, minZ, maxX, maxY, maxZ] = node.bbox_xyz;
        const corners = [
          [minX, minY, minZ], [maxX, minY, minZ],
          [minX, maxY, minZ], [maxX, maxY, minZ],
          [minX, minY, maxZ], [maxX, minY, maxZ],
          [minX, maxY, maxZ], [maxX, maxY, maxZ],
        ].map(project);

        ctx.save();
        if (isCur) {
          ctx.strokeStyle = accent;
          ctx.lineWidth = 2.4;
          ctx.globalAlpha = 0.98;
        } else if (isPruned) {
          ctx.strokeStyle = muted;
          ctx.lineWidth = 1.25;
          ctx.setLineDash([4, 4]);
          ctx.globalAlpha = 0.65;
        } else if (isQueued) {
          ctx.strokeStyle = info;
          ctx.lineWidth = 1.5;
          ctx.globalAlpha = 0.82;
        } else if (isVis) {
          ctx.strokeStyle = accent;
          ctx.lineWidth = 1.15;
          ctx.globalAlpha = 0.45;
        } else {
          ctx.strokeStyle = graticule;
          ctx.lineWidth = 0.85;
          ctx.globalAlpha = node.depth <= 1 ? 0.5 : 0.25;
        }
        ctx.beginPath();
        for (const [i0, i1] of edges) {
          ctx.moveTo(corners[i0][0], corners[i0][1]);
          ctx.lineTo(corners[i1][0], corners[i1][1]);
        }
        ctx.stroke();

        // Mark collapsed internal nodes explicitly per docs/M4B_TRACE.md (never draw synthetic children)
        if (isCollapsed || isCur) {
          const [mx, my] = project([(minX + maxX) * 0.5, (minY + maxY) * 0.5, (minZ + maxZ) * 0.5]);
          ctx.setLineDash([]);
          ctx.fillStyle = isCur ? accent : muted;
          ctx.globalAlpha = 0.95;
          ctx.font = `600 10px ${mono}`;
          const tag = isCollapsed
            ? `N${nid} [${this.lang === "zh" ? "折叠" : "collapsed"}]`
            : `N${nid}`;
          ctx.fillText(tag, mx + 4, my - 4);
        }
        ctx.restore();
      }
    }

    // Draw real query sample points
    const winId = frame ? frame.bestShapeId : -1;
    this.bvhData.pointsXyz.forEach((p, idx) => {
      const [sx, sy] = project(p);
      const isWin = idx === winId;
      ctx.beginPath();
      ctx.arc(sx, sy, isWin ? 5.5 : 2.3, 0, Math.PI * 2);
      ctx.fillStyle = isWin ? success : ink;
      ctx.globalAlpha = isWin ? 1 : 0.62;
      ctx.fill();
    });
    ctx.globalAlpha = 1;

    // Draw query target and winner connector
    const [tx, ty] = project(this.bvhData.targetXyz);
    if (winId >= 0 && this.bvhData.pointsXyz[winId]) {
      const [wx, wy] = project(this.bvhData.pointsXyz[winId]);
      ctx.save();
      ctx.strokeStyle = success;
      ctx.lineWidth = 1.8;
      ctx.setLineDash([4, 3]);
      ctx.beginPath();
      ctx.moveTo(tx, ty);
      ctx.lineTo(wx, wy);
      ctx.stroke();
      ctx.restore();
    }
    ctx.save();
    ctx.strokeStyle = regionCol;
    ctx.lineWidth = 1.8;
    ctx.beginPath();
    ctx.arc(tx, ty, 7, 0, Math.PI * 2);
    ctx.moveTo(tx - 11, ty); ctx.lineTo(tx + 11, ty);
    ctx.moveTo(tx, ty - 11); ctx.lineTo(tx, ty + 11);
    ctx.stroke();
    ctx.restore();

    // Top-left compact HUD badge inside canvas showing real mode & coordinate scale (auto-wraps on narrow canvases)
    ctx.save();
    let hudParts = [];
    if (trace) {
      if (trace.mode === "tree") {
        hudParts = [
          "XYZ BVH",
          fit.useFit ? `Fit Δ=${fit.rawSpan.toExponential(2)}` : "Unit Sphere",
          `${trace.nodes.length}/${trace.node_count} nodes`,
        ];
      } else if (trace.mode === "fixed") {
        hudParts = ["Fixed S2 L12 Queue"];
        if (frame?.cellToken) hudParts.push(`token=${frame.cellToken}`);
        hudParts.push(`visited=${frame ? frame.visitedTokens.size : 0}`);
        hudParts.push(`pruned=${frame ? frame.prunedSoFar : 0}`);
      } else {
        hudParts = [
          "Direct Scan (fallback_scan)",
          `edges=${frame ? frame.edgesSoFar : 0}`,
          "0 BVH nodes",
        ];
      }
    }
    if (hudParts.length) {
      ctx.font = `500 11px ${mono}`;
      const maxTextW = Math.max(120, w - 36);
      const wrapped = [];
      let currentLine = "";
      for (const part of hudParts) {
        const candidate = currentLine ? `${currentLine} · ${part}` : part;
        if (currentLine && ctx.measureText(candidate).width > maxTextW) {
          wrapped.push(currentLine);
          currentLine = part;
        } else {
          currentLine = candidate;
        }
      }
      if (currentLine) wrapped.push(currentLine);

      let maxW = 0;
      for (const ln of wrapped) maxW = Math.max(maxW, ctx.measureText(ln).width);
      const boxW = Math.min(w - 20, maxW + 16);
      const lineH = 15;
      const boxH = wrapped.length * lineH + 9;
      ctx.fillStyle = paper2;
      ctx.globalAlpha = 0.88;
      ctx.beginPath();
      ctx.roundRect(10, 10, boxW, boxH, 4);
      ctx.fill();
      ctx.globalAlpha = 1;
      ctx.fillStyle = ink;
      wrapped.forEach((ln, idx) => {
        ctx.fillText(ln, 18, 24 + idx * lineH);
      });
      this._lastBvhHudMetrics = {
        canvasW: w,
        boxRight: 10 + boxW,
        maxLineRight: 18 + maxW,
        lines: wrapped,
      };
    } else {
      this._lastBvhHudMetrics = null;
    }
    ctx.restore();
  }
}

window.addEventListener("DOMContentLoaded", () => {
  new IndexLabApp();
});
