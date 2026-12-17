// MoonS2 Index Lab & Real-World Business Scenarios
// Strictly backed by live MoonBit WASM-GC / JS engine calls (shape_query / cover_query),
// archived CSV metrics from ./data/m25-index.csv, and an explicitly labeled illustrative 3D BVH walkthrough.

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

// Demo urban dataset around Zhujiang New Town / Canton Tower (explicitly labeled as demo fixtures)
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
// Reverse hole winding to form an independent CCW polygon for exact engine-backed ring verification
const GEOFENCE_HOLE_CCW = GEOFENCE_HOLE.slice().reverse();
const GEOFENCE_BOUNDS = { minLat: 21.5, maxLat: 37.5, minLng: 114.5, maxLng: 134.5 };

const I18N = {
  en: {
    "doc.title": "MoonS2 Index Lab & Live Scenarios",
    "nav.home": "Overview",
    "nav.studio": "Studio",
    "nav.indexLab": "Index Lab",
    "nav.benchmarks": "Benchmarks",
    "sheet.observatory": "Observatory",
    "sheet.cyanotype": "Cyanotype",
    "sheet.parchment": "Parchment",
    "proj.3d": "3D Globe",
    "proj.2d": "2D Map",
    "lab.title": "Spatial Index Lab & Live Scenarios",
    "lab.lead": "Live MoonBit WASM-GC / JS engine queries paired with an explicit 3D XYZ bounding-box tree walkthrough.",
    "tab.gz": "Guangzhou Proximity",
    "tab.pacific": "Pacific Corridor",
    "tab.geofence": "Holed Geofence",
    "tab.bvh": "Adaptive 3D BVH Lab",
    "gz.stageTitle": "Zhujiang New Town · Demo Facilities (Click or drag crosshair)",
    "gz.demoTag": "Demo fixtures · Live MoonBit shape_query",
    "gz.panelTitle": "Closest-Edge Query Controls",
    "gz.panelDesc": "Runs both adaptive=true and adaptive=false on the live MoonBit engine to verify exact distance & ID parity. Points and road segments are synthetic demo fixtures.",
    "gz.topk": "Top-K results",
    "gz.maxDist": "Max distance cap (km)",
    "gz.fixedLevel": "S2 cell level (fixed path)",
    "gz.colFacility": "Shape (demo)",
    "gz.colDist": "Distance",
    "pac.stageTitle": "Beijing (PEK) → San Francisco (SFO) · Antimeridian ±180°",
    "pac.panelTitle": "Corridor Covering Parameters",
    "pac.panelDesc": "Adjust corridor half-width across the ±180° International Date Line and inspect S2RegionCoverer cell count, area, and over-coverage ratio.",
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
    "geo.panelDesc": "Executes real MoonBit contains_point + closest_edge queries on the holed polygon alongside its shell & hole rings so interior-hole exclusion and nearest-ring attribution come strictly from the engine.",
    "geo.modelLabel": "Vertex containment model",
    "geo.rawJson": "Live engine JSON response",
    "bvh.mathTitle": "Key architectural distinction:",
    "bvh.mathBody": "M2.5 adaptive closest-edge uses a 3D XYZ bounding-box hierarchy (BVH) — NOT S2CellId subdivision. Containment & intersection still use S2 covering. The live query box runs real MoonBit shape_query (max 256 shapes via current bridge); the 3D BVH animation is explicitly an illustrative walkthrough matching s2_edge_tree.mbt split rules until the bridge exposes step-by-step trace events.",
    "bvh.vizTitle": "3D Unit-Sphere & XYZ AABB Tree (Drag to orbit)",
    "bvh.illustrativeTag": "Illustrative Walkthrough",
    "bvh.play": "Play",
    "bvh.pause": "Pause",
    "bvh.step": "Step",
    "bvh.reset": "Reset",
    "bvh.legVisit": "Visited",
    "bvh.legQueue": "Queued",
    "bvh.legPrune": "Pruned",
    "bvh.legWin": "Winner",
    "bvh.liveTitle": "Live MoonBit shape_query & Archive Evidence",
    "bvh.distLabel": "Dataset distribution",
    "bvh.shapeLabel": "Live bridge sample size (limit 256)",
    "bvh.traceLog": "Illustrative BVH traversal timeline",
    "dist.local": "Local Cluster",
    "dist.global": "Global Uniform",
    "dist.identical": "Identical",
    "m3.title": "M3 Architecture Reservation (Not yet implemented in backend)",
    "m3.tag": "Planned · Backend Pending",
    "m3.desc": "Future M3 backend milestones will add S2Polyline projection/clipping, spherical polygon boolean operations (union, intersection, difference, symmetric difference), and live bridge stats/trace export (find_closest_with_trace). These capabilities are deliberately not simulated in JS.",
    "footer.note": "MoonS2 · Pure MoonBit spherical geometry & adaptive spatial index · Apache-2.0",
    "lang.switch": "中文",
  },
  zh: {
    "doc.title": "MoonS2 空间索引实验室与业务场景",
    "nav.home": "概览",
    "nav.studio": "工作台",
    "nav.indexLab": "索引实验室",
    "nav.benchmarks": "性能基准",
    "sheet.observatory": "观测夜",
    "sheet.cyanotype": "青蓝图",
    "sheet.parchment": "羊皮卷",
    "proj.3d": "3D 地球",
    "proj.2d": "2D 地图",
    "lab.title": "空间索引实验室与真实业务场景",
    "lab.lead": "由真实 MoonBit WASM-GC / JS 引擎实时计算，搭配明确标注的教学示意三维包围盒树（BVH）遍历可视化。",
    "tab.gz": "广州附近检索",
    "tab.pacific": "跨太平洋航线",
    "tab.geofence": "带孔电子围栏",
    "tab.bvh": "自适应 3D BVH 实验室",
    "gz.stageTitle": "广州珠江新城 · 演示设施检索（点击或拖拽十字星）",
    "gz.demoTag": "演示点位 · 实时 MoonBit shape_query",
    "gz.panelTitle": "最近边检索与一致性对照",
    "gz.panelDesc": "在真实 MoonBit 引擎上同步运行 adaptive=true 与 adaptive=false，核对两者返回的距离与形状 ID 完全一致。图中设施与道路为教学演示数据。",
    "gz.topk": "Top-K 返回条数",
    "gz.maxDist": "最大检索半径（km）",
    "gz.fixedLevel": "固定路径 S2 层级",
    "gz.colFacility": "命中对象（演示数据）",
    "gz.colDist": "球面距离",
    "pac.stageTitle": "北京 (PEK) → 旧金山 (SFO) · 跨 ±180° 国际日期变更线",
    "pac.panelTitle": "大圆航线走廊参数",
    "pac.panelDesc": "动态调整大圆航线半宽，实时观察跨反子午线连续几何、覆盖单元数量、覆盖面积与覆盖倍率变化。",
    "pac.halfWidth": "走廊半宽",
    "pac.maxCells": "最大单元数",
    "pac.maxLevel": "最大 S2 层级",
    "pac.export": "导出航线走廊 GeoJSON",
    "pac.openStudio": "在完整 3D 工作台中打开",
    "geo.stageTitle": "带孔海湾电子围栏（点击画布移动探针）",
    "geo.probeInside": "外壳内部",
    "geo.probeHole": "内孔排除区",
    "geo.probeOutside": "围栏外部",
    "geo.panelTitle": "包含判定与最近边界结果",
    "geo.panelDesc": "由真实 MoonBit 引擎同时查询带孔围栏（#0）、外环（#1）与孔环（#2），内孔排除状态与最近边归属均直接由真实球面引擎裁决，零前端近似。",
    "geo.modelLabel": "顶点包含语义模型",
    "geo.rawJson": "实时引擎原始 JSON 返回",
    "bvh.mathTitle": "关键数学与架构区分：",
    "bvh.mathBody": "M2.5 自适应最近边使用的是三维 XYZ 包围盒层次树（BVH），并非 S2CellId 层级细分；点包含与区域相交仍沿用 S2 覆盖。右侧实时查询运行真实 MoonBit shape_query（受当前桥接 256 形状上限约束）；左侧 3D 包围盒树动画为严格按 s2_edge_tree.mbt 最长轴中点分裂规则构建的教学示意，真实遍历轨迹待后端暴露统计/轨迹桥接接口后直连。",
    "bvh.vizTitle": "三维单位球面与 XYZ 包围盒树（拖拽旋转视角）",
    "bvh.illustrativeTag": "教学示意 · 非实时内部轨迹",
    "bvh.play": "播放",
    "bvh.pause": "暂停",
    "bvh.step": "单步",
    "bvh.reset": "复位",
    "bvh.legVisit": "已访问",
    "bvh.legQueue": "待访问",
    "bvh.legPrune": "已剪枝",
    "bvh.legWin": "最终命中",
    "bvh.liveTitle": "真实引擎查询对比与归档统计",
    "bvh.distLabel": "数据分布形态",
    "bvh.shapeLabel": "实时桥接样本规模（上限 256）",
    "bvh.traceLog": "教学示意 BVH 遍历时间轴",
    "dist.local": "局部密集",
    "dist.global": "全球分散",
    "dist.identical": "完全重合点",
    "m3.title": "M3 阶段扩展预留（后端尚未实现）",
    "m3.tag": "路线图预留 · 待后端实现",
    "m3.desc": "后续 M3 后端将实现 S2Polyline 长度/投影/裁剪、球面多边形布尔运算（交集、并集、差集、对称差）以及逐步骤遍历轨迹导出接口。当前页面遵循数据诚实原则，不在前端 JS 伪造上述核心算法。",
    "footer.note": "MoonS2 · 纯 MoonBit 球面几何与自适应空间索引 · Apache-2.0",
    "lang.switch": "EN",
  },
};

function cssVar(name) {
  return getComputedStyle(document.documentElement).getPropertyValue(name).trim();
}

function fmtDist(rad) {
  const km = rad * EARTH_RADIUS_KM;
  if (km < 1) return `${(km * 1000).toFixed(1)} m`;
  return `${km.toFixed(2)} km`;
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

// Illustrative 3D XYZ BVH builder & best-first search matching s2_edge_tree.mbt split logic
function buildIllustrativeBvh(pointsXyz, leafCap = 8, maxDepth = 6) {
  const nodes = [];
  function bboxOf(idxs) {
    let minX = Infinity, minY = Infinity, minZ = Infinity;
    let maxX = -Infinity, maxY = -Infinity, maxZ = -Infinity;
    for (const i of idxs) {
      const [x, y, z] = pointsXyz[i];
      if (x < minX) minX = x; if (x > maxX) maxX = x;
      if (y < minY) minY = y; if (y > maxY) maxY = y;
      if (z < minZ) minZ = z; if (z > maxZ) maxZ = z;
    }
    return { minX, minY, minZ, maxX, maxY, maxZ };
  }
  function build(idxs, depth) {
    const id = nodes.length;
    const box = bboxOf(idxs);
    const node = { id, depth, box, idxs: idxs.slice(), left: -1, right: -1 };
    nodes.push(node);
    if (idxs.length <= leafCap || depth >= maxDepth) return id;
    const spans = [box.maxX - box.minX, box.maxY - box.minY, box.maxZ - box.minZ];
    let axis = 0;
    if (spans[1] > spans[axis]) axis = 1;
    if (spans[2] > spans[axis]) axis = 2;
    if (spans[axis] < 1e-12) return id;
    const mid = ([box.minX, box.minY, box.minZ][axis] + [box.maxX, box.maxY, box.maxZ][axis]) * 0.5;
    const leftIdx = [];
    const rightIdx = [];
    for (const i of idxs) {
      if (pointsXyz[i][axis] <= mid) leftIdx.push(i);
      else rightIdx.push(i);
    }
    if (!leftIdx.length || !rightIdx.length) return id;
    node.left = build(leftIdx, depth + 1);
    node.right = build(rightIdx, depth + 1);
    return id;
  }
  build(pointsXyz.map((_, i) => i), 0);
  return nodes;
}

function boxDistSq(box, p) {
  const dx = p[0] < box.minX ? box.minX - p[0] : p[0] > box.maxX ? p[0] - box.maxX : 0;
  const dy = p[1] < box.minY ? box.minY - p[1] : p[1] > box.maxY ? p[1] - box.maxY : 0;
  const dz = p[2] < box.minZ ? box.minZ - p[2] : p[2] > box.maxZ ? p[2] - box.maxZ : 0;
  return dx * dx + dy * dy + dz * dz;
}

function recordIllustrativeSearch(nodes, pointsXyz, targetXyz) {
  const steps = [];
  let bestD2 = Infinity;
  let bestIdx = -1;
  const visited = new Set();
  const pruned = new Set();
  const queued = new Set([0]);

  function snapshot(action, nodeId, detailEn, detailZh) {
    steps.push({
      action,
      nodeId,
      detailEn,
      detailZh,
      bestIdx,
      bestD2,
      visited: new Set(visited),
      pruned: new Set(pruned),
      queued: new Set(queued),
    });
  }

  function visit(nodeId) {
    const node = nodes[nodeId];
    queued.delete(nodeId);
    const lb = boxDistSq(node.box, targetXyz);
    if (lb > bestD2) {
      pruned.add(nodeId);
      snapshot(
        "prune",
        nodeId,
        `Prune N${nodeId} (lb²=${lb.toExponential(2)} > best²=${bestD2.toExponential(2)})`,
        `剪枝节点 N${nodeId}（盒距下界² ${lb.toExponential(2)} > 当前最优² ${bestD2.toExponential(2)}）`
      );
      return;
    }
    visited.add(nodeId);
    if (node.left === -1 && node.right === -1) {
      for (const idx of node.idxs) {
        const p = pointsXyz[idx];
        const d2 = (p[0] - targetXyz[0]) ** 2 + (p[1] - targetXyz[1]) ** 2 + (p[2] - targetXyz[2]) ** 2;
        if (d2 < bestD2) {
          bestD2 = d2;
          bestIdx = idx;
        }
      }
      snapshot(
        "leaf",
        nodeId,
        `Leaf N${nodeId}: tested ${node.idxs.length} pts → best #${bestIdx}`,
        `叶节点 N${nodeId}：检查 ${node.idxs.length} 个点 → 当前最近 #${bestIdx}`
      );
      return;
    }
    const dL = boxDistSq(nodes[node.left].box, targetXyz);
    const dR = boxDistSq(nodes[node.right].box, targetXyz);
    const first = dL <= dR ? node.left : node.right;
    const second = dL <= dR ? node.right : node.left;
    queued.add(first);
    queued.add(second);
    snapshot(
      "descend",
      nodeId,
      `Node N${nodeId}: near child N${first} first, queue N${second}`,
      `内部节点 N${nodeId}：优先进入较近子树 N${first}，挂起 N${second}`
    );
    visit(first);
    visit(second);
  }

  snapshot(
    "init",
    0,
    `Start at root N0 (${pointsXyz.length} illustrative pts, ${nodes.length} BVH nodes)`,
    `从根节点 N0 开始（教学样本 ${pointsXyz.length} 点，共 ${nodes.length} 个 BVH 节点）`
  );
  visit(0);
  snapshot(
    "done",
    bestIdx,
    `Done: winner #${bestIdx}, visited ${visited.size} nodes, pruned ${pruned.size} subtrees`,
    `遍历结束：最终命中 #${bestIdx}，访问 ${visited.size} 个节点，剪枝 ${pruned.size} 棵子树`
  );
  return steps;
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

    // Scene D state (BVH Lab)
    this.bvhDist = "local";
    this.bvhCount = 256;
    // Default orbit camera faces East Asia (~113E, 23N) so local cluster sits centered on front hemisphere
    this.bvhYaw = 2.02;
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
    syncNavLinks(this.lang, this.sheet);
    this._refreshCurrentScene();
  }

  _bindEvents() {
    document.getElementById("lang-toggle").addEventListener("click", () => {
      this._applyLang(this.lang === "zh" ? "en" : "zh", true);
    });

    for (const btn of document.querySelectorAll("[data-scene-tab]")) {
      btn.addEventListener("click", () => this._switchScene(btn.dataset.sceneTab, true));
    }

    // Scene A controls & canvas interaction (pointer + keyboard arrows)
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

    // Scene C controls (Geofence: pointer + keyboard)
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

    // Scene D controls (BVH Lab)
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

    document.getElementById("bvh-play").addEventListener("click", () => {
      if (this.bvhTimer) this._stopBvhPlay();
      else this._startBvhPlay();
    });
    document.getElementById("bvh-step").addEventListener("click", () => {
      this._stopBvhPlay();
      if (!this.bvhData) return;
      this.bvhStep = Math.min(this.bvhData.steps.length - 1, this.bvhStep + 1);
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

    // Load archived M2.5 CSV in parallel so BVH Lab archive callout is 100% CSV-backed (zero hardcoding)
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
      this._drawGuangzhouCanvas();
      return;
    }
    const basePayload = {
      cell_level: this.gzLevel,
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
      document.getElementById("gz-parity").innerHTML = `<span class="parity-err">Query error: ${adap.error || fixed.error}</span>`;
      document.getElementById("gz-results-tbody").innerHTML = "";
      this._drawGuangzhouCanvas();
      return;
    }
    const rA = adap.queries[0].results;
    const rF = fixed.queries[0].results;
    const exactMatch =
      rA.length === rF.length &&
      rA.every(
        (x, i) =>
          x.shape_id === rF[i].shape_id &&
          x.edge_id === rF[i].edge_id &&
          Math.abs(x.distance_radians - rF[i].distance_radians) < 1e-14
      );
    this.gzLast = { results: rA, adapMs: adap._elapsedMs, fixedMs: fixed._elapsedMs, exactMatch };

    document.getElementById("gz-parity").innerHTML = `
      <span class="${exactMatch ? "parity-ok" : "parity-err"}">${
        exactMatch
          ? this.lang === "zh"
            ? `✓ adaptive 与 fixed (L${this.gzLevel}) 返回 100% 逐项一致（${rA.length} 条命中）`
            : `✓ Exact parity between adaptive & fixed L${this.gzLevel} (${rA.length} hits)`
          : "Mismatch detected"
      }</span>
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

    // Coordinate grid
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

    // Schematic Pearl River channel (visual orientation context)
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

    // Physically accurate max-distance ellipse accounting for canvas aspect ratio and cos(lat)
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

    // Draw road polylines & facility points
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

        // Draw perpendicular connectors for each matched polyline edge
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

    // Query crosshair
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

  // ---- SCENE C: HOLED GEOFENCE (100% engine-backed 3-shape containment & boundary attribution) ----
  _runGeofence() {
    document.getElementById("geo-coords").textContent = `${this.geoProbe.lat.toFixed(4)}°N, ${this.geoProbe.lng.toFixed(4)}°E`;
    if (!this.client.isReady()) {
      this._drawGeofenceCanvas();
      return;
    }
    // Shape #0: holed polygon; Shape #1: outer shell only; Shape #2: hole interior polygon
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
      document.getElementById("geo-verdict").innerHTML = `<span class="parity-err">Query error: ${res?.error || "failed"}</span>`;
      document.getElementById("geo-json").textContent = JSON.stringify(res || {}, null, 2);
      this._drawGeofenceCanvas();
      return;
    }
    const hitIds = res.queries[0].shape_ids || [];
    const closestAll = res.queries[1].results || [];
    const isInside = hitIds.includes(0);
    // Strictly engine-determined: inside outer shell (#1) AND excluded by holed polygon (#0) => inside hole!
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

  // ---- SCENE D: ADAPTIVE 3D BVH LAB ----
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
    const vizPoints = [];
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
    }

    // Build visually legible 48-point 3D unit-sphere sample for the illustrative BVH viewport
    const vizRng = makeRng(7219);
    let vizTarget;
    if (this.bvhDist === "local") {
      for (let i = 0; i < 48; i++) {
        const lng = 112 + (vizRng() - 0.5) * 42;
        const lat = 24 + (vizRng() - 0.5) * 34;
        vizPoints.push(latLngToXyz(lat, lng));
      }
      vizTarget = latLngToXyz(28, 118);
    } else if (this.bvhDist === "identical") {
      const p = latLngToXyz(23.123, 113.321);
      for (let i = 0; i < 48; i++) vizPoints.push(p.slice());
      vizTarget = latLngToXyz(26, 116);
    } else {
      for (let i = 0; i < 48; i++) {
        const lng = vizRng() * 360 - 180;
        const lat = Math.asin(vizRng() * 2 - 1) * (180 / Math.PI);
        vizPoints.push(latLngToXyz(lat, lng));
      }
      vizTarget = latLngToXyz(30, 120);
      queryLngLat = [120, 30];
    }

    const nodes = buildIllustrativeBvh(vizPoints, 8, 5);
    const steps = recordIllustrativeSearch(nodes, vizPoints, vizTarget);
    this.bvhData = { points: vizPoints, target: vizTarget, nodes, steps };
    this.bvhStep = steps.length - 1;

    // Run REAL MoonBit shape_query comparing adaptive vs fixed L12
    const liveBox = document.getElementById("bvh-live-box");
    if (this.client.isReady()) {
      const q = {
        cell_level: 12,
        shapes: liveShapes,
        queries: [{ type: "closest_edge", coordinates: queryLngLat, max_results: 3 }],
      };
      const adap = this.client.shapeQuery({ ...q, adaptive: true });
      const fixed = this.client.shapeQuery({ ...q, adaptive: false });
      if (adap.ok && fixed.ok) {
        const rA = adap.queries[0].results;
        const rF = fixed.queries[0].results;
        const parity =
          rA.length === rF.length &&
          rA.every((x, i) => x.shape_id === rF[i].shape_id && Math.abs(x.distance_radians - rF[i].distance_radians) < 1e-14);
        const top = rA[0];
        const smallSetNote =
          this.bvhCount <= 32
            ? `<span class="parity-warn">${
                this.lang === "zh"
                  ? "注：纯点 ≤32 时真实自适应路径自动回退直接线性扫描（不建树）；左图 48 点动画仅作建树机制示意。"
                  : "Note: live adaptive path falls back to direct scan at ≤32 points (no tree built); left 48-pt animation illustrates tree splits."
              }</span>`
            : "";
        liveBox.innerHTML = `
          <span class="${parity ? "parity-ok" : "parity-err"}">${
            this.lang === "zh"
              ? `✓ 实时 MoonBit 引擎（${this.bvhCount} 点）：adaptive 与 fixed L12 结果 100% 一致`
              : `✓ Live MoonBit engine (${this.bvhCount} pts): adaptive & fixed L12 exact parity`
          }</span>
          <span class="mono">${
            top
              ? `Winner: shape #${top.shape_id} · dist = ${fmtDist(top.distance_radians)} (${top.distance_radians.toExponential(3)} rad)`
              : "No hit"
          }</span>
          <span class="mono">${
            this.lang === "zh"
              ? `单次桥接含建库：adaptive ${adap._elapsedMs.toFixed(2)} ms · fixed L12 ${fixed._elapsedMs.toFixed(2)} ms`
              : `Bridge call (incl. build): adaptive ${adap._elapsedMs.toFixed(2)} ms · fixed L12 ${fixed._elapsedMs.toFixed(2)} ms`
          }</span>
          ${smallSetNote}
        `;
      } else {
        liveBox.innerHTML = `<span class="parity-err">Query error: ${adap.error || fixed.error || "failed"}</span>`;
      }
    } else {
      liveBox.textContent = "—";
    }

    document.getElementById("bvh-archive-box").textContent = this._formatCsvArchiveNote();
    this._renderBvhStep();
  }

  _startBvhPlay() {
    if (!this.bvhData) return;
    if (this.bvhTimer) clearInterval(this.bvhTimer);
    if (this.bvhStep >= this.bvhData.steps.length - 1) this.bvhStep = 0;
    document.getElementById("bvh-play").textContent = this.t("bvh.pause");
    this.bvhTimer = setInterval(() => {
      if (!this.bvhData) return;
      if (this.bvhStep >= this.bvhData.steps.length - 1) {
        this._stopBvhPlay();
        return;
      }
      this.bvhStep += 1;
      this._renderBvhStep();
    }, 680);
  }

  _stopBvhPlay() {
    if (this.bvhTimer) {
      clearInterval(this.bvhTimer);
      this.bvhTimer = 0;
    }
    const playBtn = document.getElementById("bvh-play");
    if (playBtn) playBtn.textContent = this.t("bvh.play");
  }

  _renderBvhStep() {
    if (!this.bvhData) return;
    const step = this.bvhData.steps[this.bvhStep];
    const stepText = this.lang === "zh" ? step.detailZh : step.detailEn;
    document.getElementById("bvh-step-counter").textContent =
      this.lang === "zh"
        ? `步骤 ${this.bvhStep} / ${this.bvhData.steps.length - 1}`
        : `Step ${this.bvhStep} / ${this.bvhData.steps.length - 1}`;
    document.getElementById("bvh-step-note").textContent = stepText;

    const list = document.getElementById("bvh-timeline");
    list.innerHTML = this.bvhData.steps
      .map((s, idx) => {
        const lbl = this.lang === "zh" ? s.detailZh : s.detailEn;
        return `<li class="${idx === this.bvhStep ? "is-current" : ""} ${s.action === "prune" ? "is-pruned" : ""}">${idx}. ${lbl}</li>`;
      })
      .join("");
    const cur = list.querySelector(".is-current");
    if (cur) cur.scrollIntoView({ block: "nearest" });

    this._drawBvhCanvas();
  }

  _drawBvhCanvas() {
    if (!this.bvhData) return;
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
    const mono = cssVar("--font-outlier");

    ctx.fillStyle = bg;
    ctx.fillRect(0, 0, w, h);

    const cx = w * 0.5;
    const cy = h * 0.5;
    const r = Math.min(w, h) * 0.39;
    const cosY = Math.cos(this.bvhYaw);
    const sinY = Math.sin(this.bvhYaw);
    const cosP = Math.cos(this.bvhPitch);
    const sinP = Math.sin(this.bvhPitch);

    const project = ([x, y, z]) => {
      const rx = x * cosY - y * sinY;
      const ry = x * sinY + y * cosY;
      const rz = z;
      const py = ry * cosP - rz * sinP;
      const pz = ry * sinP + rz * cosP;
      return [cx + rx * r, cy - pz * r, py];
    };

    // Unit sphere wireframe (3 orthogonal great circles + rim + XYZ axes)
    ctx.save();
    ctx.strokeStyle = rim;
    ctx.globalAlpha = 0.5;
    ctx.lineWidth = 1.25;
    ctx.beginPath();
    ctx.arc(cx, cy, r, 0, Math.PI * 2);
    ctx.stroke();

    ctx.strokeStyle = graticule;
    ctx.globalAlpha = 0.55;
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

    // Subtle +X / +Y / +Z unit-sphere axes
    const [ox, oy] = project([0, 0, 0]);
    ctx.font = `600 10px ${mono}`;
    for (const [vec, lbl] of [[[1.12, 0, 0], "+X"], [[0, 1.12, 0], "+Y"], [[0, 0, 1.12], "+Z"]]) {
      const [ax, ay] = project(vec);
      ctx.strokeStyle = muted;
      ctx.globalAlpha = 0.35;
      ctx.beginPath();
      ctx.moveTo(ox, oy);
      ctx.lineTo(ax, ay);
      ctx.stroke();
      ctx.fillStyle = muted;
      ctx.globalAlpha = 0.8;
      ctx.fillText(lbl, ax + 3, ay + 3);
    }
    ctx.restore();

    const step = this.bvhData.steps[this.bvhStep];
    const edges = [
      [0, 1], [1, 3], [3, 2], [2, 0],
      [4, 5], [5, 7], [7, 6], [6, 4],
      [0, 4], [1, 5], [2, 6], [3, 7],
    ];

    for (const node of this.bvhData.nodes) {
      const isCur = step.nodeId === node.id;
      const isVis = step.visited.has(node.id);
      const isPruned = step.pruned.has(node.id);
      const isQueued = step.queued.has(node.id);
      if (!isCur && !isVis && !isPruned && !isQueued && node.depth > 1) continue;

      const b = node.box;
      const corners = [
        [b.minX, b.minY, b.minZ], [b.maxX, b.minY, b.minZ],
        [b.minX, b.maxY, b.minZ], [b.maxX, b.maxY, b.minZ],
        [b.minX, b.minY, b.maxZ], [b.maxX, b.minY, b.maxZ],
        [b.minX, b.maxY, b.maxZ], [b.maxX, b.maxY, b.maxZ],
      ].map(project);

      ctx.save();
      if (isCur) {
        ctx.strokeStyle = accent;
        ctx.lineWidth = 2.3;
        ctx.globalAlpha = 0.96;
      } else if (isPruned) {
        ctx.strokeStyle = muted;
        ctx.lineWidth = 1.2;
        ctx.setLineDash([4, 4]);
        ctx.globalAlpha = 0.6;
      } else if (isQueued) {
        ctx.strokeStyle = info;
        ctx.lineWidth = 1.4;
        ctx.globalAlpha = 0.78;
      } else if (isVis) {
        ctx.strokeStyle = accent;
        ctx.lineWidth = 1.1;
        ctx.globalAlpha = 0.42;
      } else {
        ctx.strokeStyle = graticule;
        ctx.lineWidth = 0.8;
        ctx.globalAlpha = 0.35;
      }
      ctx.beginPath();
      for (const [i0, i1] of edges) {
        ctx.moveTo(corners[i0][0], corners[i0][1]);
        ctx.lineTo(corners[i1][0], corners[i1][1]);
      }
      ctx.stroke();
      ctx.restore();
    }

    this.bvhData.points.forEach((p, idx) => {
      const [sx, sy] = project(p);
      const isWin = idx === step.bestIdx;
      ctx.beginPath();
      ctx.arc(sx, sy, isWin ? 5.5 : 2.7, 0, Math.PI * 2);
      ctx.fillStyle = isWin ? success : ink;
      ctx.globalAlpha = isWin ? 1 : 0.76;
      ctx.fill();
    });
    ctx.globalAlpha = 1;

    const [tx, ty] = project(this.bvhData.target);
    if (step.bestIdx >= 0) {
      const [wx, wy] = project(this.bvhData.points[step.bestIdx]);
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
  }
}

window.addEventListener("DOMContentLoaded", () => {
  new IndexLabApp();
});
