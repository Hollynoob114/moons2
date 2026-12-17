// MoonS2 Cartographic Observatory Studio controller.
// Live-wired to the compiled MoonBit WASM-GC engine (./engine/moons2.wasm) with
// honest JS ESM fallback (./engine/moons2.js), strict ABI & schema validation,
// exact 64-bit S2CellId bit verification, and validated RFC 7946 GeoJSON export.

import { GlobeRenderer, latLngToXyz, xyzToLatLng, wrapLng } from "./globe.js";
import { syncNavLinks } from "./shared/site-shell.js";

const MASK_64 = 0xffffffffffffffffn;
const COVER_MAX_WORK = 20000;
const COVER_MAX_OUTPUT_CELLS = 512;

const I18N = {
  en: {
    "doc.title": "MoonS2 Globe Studio",
    "aria.brand": "MoonS2 Globe Studio",
    "aria.projection": "Map projection",
    "aria.sheet": "Cartographic sheet",
    "aria.switchLang": "Switch language to Chinese",
    "aria.stage": "Interactive spherical geometry stage",
    "aria.canvas3d": "Interactive 3D orthographic globe rendering S2 geometry regions and covered cells",
    "aria.canvas2d": "Interactive 2D equirectangular map rendering S2 geometry regions and covered cells",
    "aria.presets": "Curated S2 geometry presets",
    "aria.telemetry": "Globe telemetry and camera controls",
    "aria.zoomIn": "Zoom in",
    "aria.zoomOut": "Zoom out",
    "aria.inspector": "64-bit S2CellId inspector",
    "aria.dock": "Coverer and layer controls",
    "aria.mode": "Query mode",
    "aria.nav": "Primary navigation",
    "nav.home": "Overview",
    "nav.studio": "Studio",
    "nav.indexLab": "Index Lab",
    "nav.benchmarks": "Benchmarks",
    "demo.shape0": "#0 Point",
    "demo.shape1": "#1 Nearest edge",
    "demo.shape2": "#2 Polygon",
    "demo.shape3": "#3 Query window",
    "demo.openLab": "Open full Index Lab →",
    "title.bitsFace": "3-bit cube face",
    "title.bitsHilbert": "2L Hilbert curve position bits",
    "title.bitsSentinel": "Sentinel lowest set bit",
    "title.bitsZero": "Trailing zero padding bits",
    "proj.3d": "3D Globe",
    "proj.2d": "2D Map",
    "sheet.observatory": "Observatory",
    "sheet.cyanotype": "Cyanotype",
    "sheet.parchment": "Parchment",
    "controls.toggle": "Controls",
    "controls.close": "Hide",
    "preset.beijing": "Beijing 80 km",
    "preset.googleplex": "Googleplex 10 km",
    "preset.fiji": "Fiji ±180°",
    "preset.north_pole": "North Pole",
    "preset.trans_pacific": "Beijing to SF",
    "preset.ring_harbor": "Ring Harbor",
    "hud.reset": "Reset view",
    "hud.pause": "Pause path",
    "hud.play": "Play path",
    "inspector.title": "S2CellId inspector",
    "inspector.none": "None",
    "inspector.loading": "Loading MoonBit geometry engine.",
    "inspector.pending": "Waiting for MoonBit WASM-GC engine to compute cell tokens.",
    "inspector.error": "Engine unavailable or returned an invalid cell.",
    "inspector.noCells": "No covered cells to inspect.",
    "inspector.hoverHint": "Hover or click a covered S2 cell to inspect its 64-bit layout.",
    "inspector.probeHint": "Click the globe or use the coordinate editor to probe an S2CellId.",
    "inspector.face": "Face",
    "inspector.level": "Level",
    "inspector.area": "Area",
    "inspector.legendFace": "Face",
    "inspector.legendHilbert": "Hilbert",
    "inspector.legendSentinel": "Sentinel",
    "inspector.legendZero": "Zero pad",
    "dock.sheet": "Sheet",
    "dock.mode": "Query mode",
    "dock.coverer": "Region coverer",
    "dock.layers": "Layers",
    "dock.summary": "Covering summary",
    "mode.cap": "Cap",
    "mode.rect": "Rect",
    "mode.polygon": "Poly",
    "mode.route": "Route",
    "mode.inspect": "Probe",
    "param.radius": "Cap radius",
    "param.corridorHalfWidth": "Corridor half-width",
    "param.inspectLevel": "Inspect level",
    "param.maxCells": "Max cells",
    "param.minLevel": "Min level",
    "param.maxLevel": "Max level",
    "param.interior": "Interior covering only",
    "poly.undo": "Undo vertex",
    "poly.clear": "Clear",
    "poly.addVertex": "Add vertex",
    "probe.run": "Probe point",
    "layer.orderPath": "Cover-cell centers in S2 ID order",
    "layer.cube": "Cube faces",
    "layer.coast": "Coastlines",
    "summary.cells": "Cells",
    "summary.ratio": "Cover ratio",
    "summary.area": "Total area",
    "summary.verified": "Verification",
    "summary.queryTime": "Total query time",
    "summary.loading": "Loading",
    "summary.pending": "Pending",
    "summary.unavailable": "—",
    "summary.editing": "Editing",
    "summary.error": "—",
    "verify.provenExterior": "Proven exterior",
    "verify.provenInterior": "Proven interior",
    "verify.sampledPass": "Sampled ({n})",
    "verify.failed": "Failed",
    "verify.unchecked": "Unchecked",
    "action.export": "Export GeoJSON",
    "action.copy": "Copy tokens",
    "action.indexDemo": "Run index demo",
    "action.reloadEngine": "Reconnect engine",
    "details.heading": "Coordinates, tokens, and engine",
    "badge.loading": "Loading",
    "badge.pending": "Engine pending",
    "badge.wasm": "WASM-GC",
    "badge.js": "MoonBit JS",
    "badge.error": "Engine error",
    "field.lat": "Center lat",
    "field.lng": "Center lng",
    "field.minLat": "Min lat",
    "field.maxLat": "Max lat",
    "field.startLng": "Start lng",
    "field.endLng": "End lng",
    "field.aLat": "Start lat",
    "field.aLng": "Start lng",
    "field.bLat": "End lat",
    "field.bLng": "End lng",
    "field.vertexLat": "Vertex lat",
    "field.vertexLng": "Vertex lng",
    "field.probeLat": "Probe lat",
    "field.probeLng": "Probe lng",
    "list.empty": "No computed S2 cells yet.",
    "note.exported": "Covering GeoJSON exported.",
    "note.copied": "Cell tokens copied.",
    "note.tokenCopied": "Token copied.",
    "note.copyFailed": "Clipboard access unavailable.",
    "note.indexDemo": "Index demo · {contains} polygons contain the crosshair. {hits} shapes intersect the dashed polygon. Nearest edge on shape #{id} is {distance} km away.",
    "note.pending": "Build ./engine/moons2.wasm to enable live S2 cell computation.",
    "note.engineError": "Engine error: {msg}",
    "note.queryError": "Query error: {msg}",
    "note.resourceLimit": "Covering exceeded interactive budget. Lower min level or narrow the region.",
    "note.polyIncomplete": "Add at least 3 vertices to compute a spherical polygon covering.",
    "note.invalidBounds": "Min lat must be less than or equal to max lat.",
    "note.clickCap": "Click the globe to move the spherical cap center.",
    "note.clickPolygon": "Click the globe or use the coordinate editor to add polygon vertices.",
    "note.clickInspect": "Click any point on Earth or enter coordinates to probe its S2CellId.",
    "note.probed": "Probed {token} (F{face} L{level}).",
    "note.selected": "Selected {token} (F{face} L{level}).",
    "lang.switch": "中文",
  },
  zh: {
    "doc.title": "MoonS2 球面几何观测台",
    "aria.brand": "MoonS2 球面几何观测台",
    "aria.projection": "地图投影",
    "aria.sheet": "制图主题",
    "aria.switchLang": "切换语言为英文",
    "aria.stage": "交互式球面几何画布",
    "aria.canvas3d": "交互式 3D 正射地球仪，渲染 S2 球面区域与覆盖单元",
    "aria.canvas2d": "交互式 2D 等距圆柱地图，渲染 S2 球面区域与覆盖单元",
    "aria.presets": "精选 S2 场景预设",
    "aria.telemetry": "地球仪遥测与视角控制",
    "aria.zoomIn": "放大",
    "aria.zoomOut": "缩小",
    "aria.inspector": "64 位 S2CellId 位布局检视器",
    "aria.dock": "覆盖器与图层控制面板",
    "aria.mode": "查询模式",
    "aria.nav": "主导航",
    "nav.home": "概览",
    "nav.studio": "工作台",
    "nav.indexLab": "索引实验室",
    "nav.benchmarks": "性能基准",
    "demo.shape0": "#0 点形状",
    "demo.shape1": "#1 最近边",
    "demo.shape2": "#2 外多边形",
    "demo.shape3": "#3 查询窗口",
    "demo.openLab": "进入完整空间索引实验室 →",
    "title.bitsFace": "3 位立方体面号",
    "title.bitsHilbert": "2L 希尔伯特曲线位置位",
    "title.bitsSentinel": "哨兵最低有效位 1",
    "title.bitsZero": "尾部补零位",
    "proj.3d": "3D 地球",
    "proj.2d": "2D 地图",
    "sheet.observatory": "观测夜",
    "sheet.cyanotype": "青蓝图",
    "sheet.parchment": "羊皮卷",
    "controls.toggle": "控制面板",
    "controls.close": "收起",
    "preset.beijing": "北京 80 km",
    "preset.googleplex": "谷歌总部 10 km",
    "preset.fiji": "斐济 ±180°",
    "preset.north_pole": "北极点",
    "preset.trans_pacific": "北京 / 旧金山",
    "preset.ring_harbor": "带孔海湾",
    "hud.reset": "复位视角",
    "hud.pause": "暂停路径",
    "hud.play": "播放路径",
    "inspector.title": "S2CellId 位检视器",
    "inspector.none": "无",
    "inspector.loading": "正在加载 MoonBit 几何引擎。",
    "inspector.pending": "等待构建 MoonBit WASM-GC 引擎以实时计算 S2 单元。",
    "inspector.error": "引擎不可用或返回了无效单元。",
    "inspector.noCells": "当前无覆盖单元可检视。",
    "inspector.hoverHint": "悬停或点击任意覆盖单元，查看 64 位位布局。",
    "inspector.probeHint": "点击地球或输入坐标以查询对应 S2CellId。",
    "inspector.face": "立方体面",
    "inspector.level": "层级",
    "inspector.area": "面积",
    "inspector.legendFace": "面号",
    "inspector.legendHilbert": "希尔伯特",
    "inspector.legendSentinel": "哨兵",
    "inspector.legendZero": "补零",
    "dock.sheet": "制图底图",
    "dock.mode": "查询模式",
    "dock.coverer": "区域覆盖器",
    "dock.layers": "地图图层",
    "dock.summary": "覆盖统计",
    "mode.cap": "球冠",
    "mode.rect": "矩形",
    "mode.polygon": "多边形",
    "mode.route": "航线",
    "mode.inspect": "探针",
    "param.radius": "球冠半径",
    "param.corridorHalfWidth": "距航线半宽",
    "param.inspectLevel": "探针层级",
    "param.maxCells": "最大单元数",
    "param.minLevel": "最小层级",
    "param.maxLevel": "最大层级",
    "param.interior": "仅内部覆盖",
    "poly.undo": "撤销顶点",
    "poly.clear": "清空",
    "poly.addVertex": "添加顶点",
    "probe.run": "查询坐标",
    "layer.orderPath": "按 S2 编码顺序连线",
    "layer.cube": "立方体六面",
    "layer.coast": "海岸线",
    "summary.cells": "单元数量",
    "summary.ratio": "覆盖倍率",
    "summary.area": "总覆盖面积",
    "summary.verified": "包含校验",
    "summary.queryTime": "总查询耗时",
    "summary.loading": "加载中",
    "summary.pending": "待连接",
    "summary.unavailable": "—",
    "summary.editing": "编辑中",
    "summary.error": "—",
    "verify.provenExterior": "外部严格校验",
    "verify.provenInterior": "内部严格校验",
    "verify.sampledPass": "抽样通过（{n}）",
    "verify.failed": "校验未通过",
    "verify.unchecked": "未校验",
    "action.export": "导出 GeoJSON",
    "action.copy": "复制 Token",
    "action.indexDemo": "运行索引演示",
    "action.reloadEngine": "重新连接引擎",
    "details.heading": "坐标编辑、单元列表与引擎",
    "badge.loading": "加载中",
    "badge.pending": "引擎待构建",
    "badge.wasm": "WASM-GC",
    "badge.js": "MoonBit JS",
    "badge.error": "引擎异常",
    "field.lat": "中心纬度",
    "field.lng": "中心经度",
    "field.minLat": "最小纬度",
    "field.maxLat": "最大纬度",
    "field.startLng": "起始经度",
    "field.endLng": "终止经度",
    "field.aLat": "起点纬度",
    "field.aLng": "起点经度",
    "field.bLat": "终点纬度",
    "field.bLng": "终点经度",
    "field.vertexLat": "顶点纬度",
    "field.vertexLng": "顶点经度",
    "field.probeLat": "探针纬度",
    "field.probeLng": "探针经度",
    "list.empty": "尚未生成 S2 覆盖单元。",
    "note.exported": "已导出覆盖 GeoJSON 文件。",
    "note.copied": "已复制全部单元 Token。",
    "note.tokenCopied": "已复制单元 Token。",
    "note.copyFailed": "无法访问剪贴板。",
    "note.indexDemo": "索引演示 · 十字落在 {contains} 个多边形内，虚线区域与 {hits} 个形状相交。最近边来自 #{id}，相距 {distance} 公里。",
    "note.pending": "请先构建 ./engine/moons2.wasm 以启用实时 S2 覆盖计算。",
    "note.engineError": "引擎异常：{msg}",
    "note.queryError": "查询异常：{msg}",
    "note.resourceLimit": "覆盖超出交互计算预算，请调低最小层级或缩小区域。",
    "note.polyIncomplete": "请至少添加 3 个顶点以计算球面多边形覆盖。",
    "note.invalidBounds": "最小纬度必须小于或等于最大纬度。",
    "note.clickCap": "点击地球任意位置移动球冠中心。",
    "note.clickPolygon": "点击地球或使用坐标编辑添加多边形顶点。",
    "note.clickInspect": "点击地球任意位置或输入坐标查询 S2CellId。",
    "note.probed": "已查询 {token}（F{face} L{level}）。",
    "note.selected": "已选中 {token}（F{face} L{level}）。",
    "lang.switch": "EN",
  },
};

const PRESETS = Object.freeze({
  beijing: {
    id: "beijing",
    mode: "cap",
    region: { type: "cap", lat: 39.9042, lng: 116.4074, radiusKm: 80 },
    coverer: { maxCells: 16, minLevel: 6, maxLevel: 14, interior: false },
    camera: { lat: 39.9042, lng: 116.4074, zoom: 24.0, zoom2d: 10.0 },
  },
  googleplex: {
    id: "googleplex",
    mode: "cap",
    region: { type: "cap", lat: 37.422, lng: -122.0841, radiusKm: 10 },
    coverer: { maxCells: 16, minLevel: 8, maxLevel: 16, interior: false },
    camera: { lat: 37.422, lng: -122.0841, zoom: 160.0, zoom2d: 45.0 },
  },
  fiji: {
    id: "fiji",
    mode: "rect",
    region: { type: "rect", swLat: -20.5, swLng: 176.2, neLat: -15.2, neLng: -177.8 },
    coverer: { maxCells: 16, minLevel: 4, maxLevel: 12, interior: false },
    camera: { lat: -17.85, lng: 179.2, zoom: 4.5, zoom2d: 4.5 },
  },
  north_pole: {
    id: "north_pole",
    mode: "cap",
    region: { type: "cap", lat: 90.0, lng: 0.0, radiusKm: 1350 },
    coverer: { maxCells: 24, minLevel: 2, maxLevel: 10, interior: false },
    camera: { lat: 86.0, lng: 20.0, zoom: 1.04, zoom2d: 1.0 },
  },
  trans_pacific: {
    id: "trans_pacific",
    mode: "route",
    region: {
      type: "route",
      aLat: 39.9042,
      aLng: 116.4074,
      bLat: 37.7749,
      bLng: -122.4194,
      corridorKm: 240,
    },
    coverer: { maxCells: 24, minLevel: 3, maxLevel: 10, interior: false },
    camera: { lat: 48.0, lng: 178.5, zoom: 1.04, zoom2d: 1.75 },
  },
  ring_harbor: {
    id: "ring_harbor",
    mode: "polygon",
    region: {
      type: "polygon",
      rings: [
        [
          [24.5, 118.0],
          [23.8, 129.5],
          [33.2, 132.0],
          [35.4, 121.0],
          [29.8, 117.2],
        ],
        [
          [27.4, 122.2],
          [31.2, 122.8],
          [30.6, 127.6],
          [26.8, 126.8],
        ],
      ],
    },
    coverer: { maxCells: 24, minLevel: 4, maxLevel: 12, interior: false },
    camera: { lat: 29.5, lng: 124.5, zoom: 2.6, zoom2d: 3.5 },
  },
});

// Shape polygons use RFC 7946 chart segments. Keep each ring on one
// side of the date line and leave enough room for both ends of the line.
function indexDemoRequest([lat, lng], zoom) {
  const dy = Math.min(10, 12 / zoom);
  const clamp = (v, limit) => Math.max(-limit, Math.min(limit, v));
  const centerLat = clamp(lat, 89 - 1.2 * dy);
  const dx = dy / Math.cos(centerLat * Math.PI / 180);
  const centerLng = clamp(wrapLng(lng), 180 - 1.2 * dx);
  const position = (x, y) => [
    wrapLng(centerLng + x * dx),
    clamp(centerLat + y * dy, 89),
  ];
  const box = (w, s, e, n) => {
    const ring = [position(w, s), position(e, s), position(e, n), position(w, n)];
    return { type: "polygon", coordinates: [[...ring, ring[0]]] };
  };
  const windowShape = box(-0.55, -0.9, 1.15, 0.5);
  const target = position(0, 0);
  return {
    shapes: [
      { type: "point", coordinates: position(0.62, -0.22) },
      { type: "polyline", coordinates: [position(-0.28, -1.12), position(-0.28, 1.13)] },
      box(-1, -0.75, 0.85, 0.88),
      windowShape,
    ],
    queries: [
      { type: "contains_point", coordinates: target },
      { type: "intersects_polygon", coordinates: windowShape.coordinates },
      { type: "closest_edge", coordinates: target },
    ],
  };
}

function isFiniteCoordPair(pt) {
  return (
    Array.isArray(pt) &&
    pt.length >= 2 &&
    Number.isFinite(pt[0]) &&
    Number.isFinite(pt[1]) &&
    pt[0] >= -180 &&
    pt[0] <= 180 &&
    pt[1] >= -90 &&
    pt[1] <= 90
  );
}

// M03: Strict 64-bit S2CellId reconstruction & cross-check from validated 16-hex full ID.
export function decodeValidatedCellBits(idHex, level, suppliedBits = null) {
  if (typeof idHex !== "string" || !/^[0-9a-fA-F]{16}$/.test(idHex)) {
    throw new Error("invalid 16-hex S2CellId");
  }
  if (!Number.isInteger(level) || level < 0 || level > 30) {
    throw new Error("invalid S2CellId level");
  }
  const id = BigInt(`0x${idHex}`) & MASK_64;
  const faceVal = Number(id >> 61n);
  if (faceVal < 0 || faceVal > 5) {
    throw new Error("S2CellId face out of range");
  }
  const bin = id.toString(2).padStart(64, "0");
  const hilbertEnd = 3 + level * 2;
  const face = bin.slice(0, 3);
  const hilbert = bin.slice(3, hilbertEnd);
  const sentinel = bin.slice(hilbertEnd, hilbertEnd + 1);
  const zeros = bin.slice(hilbertEnd + 1);

  if (sentinel !== "1") {
    throw new Error("S2CellId sentinel bit mismatch");
  }
  if (zeros.length !== 60 - level * 2 || /[^0]/.test(zeros)) {
    throw new Error("S2CellId trailing zeros invalid");
  }
  if (suppliedBits && typeof suppliedBits === "object") {
    if (
      suppliedBits.face !== face ||
      suppliedBits.hilbert !== hilbert ||
      suppliedBits.sentinel !== sentinel ||
      suppliedBits.trailing_zeros !== zeros
    ) {
      throw new Error("S2CellId supplied bits mismatch");
    }
  }
  return { faceVal, face, hilbert, sentinel, zeros, bin };
}

// M02: Strict cell validation (no [0,0] or [] substitution).
function validateAndNormalizeCell(raw) {
  if (!raw || typeof raw !== "object") {
    throw new Error("cell payload must be an object");
  }
  if (typeof raw.token !== "string" || raw.token.length === 0) {
    throw new Error("missing cell token");
  }
  if (!Number.isInteger(raw.face) || raw.face < 0 || raw.face > 5) {
    throw new Error("invalid cell face");
  }
  if (!Number.isInteger(raw.level) || raw.level < 0 || raw.level > 30) {
    throw new Error("invalid cell level");
  }
  if (!Number.isFinite(raw.area_km2) || raw.area_km2 < 0) {
    throw new Error("invalid cell area_km2");
  }
  if (!isFiniteCoordPair(raw.center)) {
    throw new Error("invalid cell center coordinates");
  }
  if (!Array.isArray(raw.vertices) || raw.vertices.length !== 4 || !raw.vertices.every(isFiniteCoordPair)) {
    throw new Error("cell must have 4 finite vertices");
  }
  const bits = decodeValidatedCellBits(raw.id_hex, raw.level, raw.bits || null);
  if (bits.faceVal !== raw.face) {
    throw new Error("cell face disagrees with 64-bit ID");
  }
  return {
    token: raw.token,
    id_hex: raw.id_hex,
    face: raw.face,
    level: raw.level,
    area_km2: raw.area_km2,
    bits,
    edge_neighbors: Array.isArray(raw.edge_neighbors) ? raw.edge_neighbors.slice() : null,
    all_neighbors: Array.isArray(raw.all_neighbors) ? raw.all_neighbors.slice() : null,
    // Convert RFC 7946 [lng, lat] -> [lat, lng] for GlobeRenderer
    center: [raw.center[1], raw.center[0]],
    vertices: raw.vertices.map((pt) => [pt[1], pt[0]]),
  };
}

// B06: Parse verification evidence strictly without Boolean() coercion.
function parseVerificationEvidence(raw) {
  const mode = typeof raw.verification_mode === "string" ? raw.verification_mode : null;
  const verified = raw.containment_verified === true ? true : raw.containment_verified === false ? false : null;
  const samplesChecked = Number.isInteger(raw.samples_checked) && raw.samples_checked >= 0 ? raw.samples_checked : 0;
  const samplesPassed = raw.samples_passed === true ? true : raw.samples_passed === false ? false : null;

  if (mode === "sound_exterior" && verified === true) {
    return { status: "proven_exterior", mode, verified: true, samplesChecked, samplesPassed };
  }
  if (mode === "sound_interior" && verified === true) {
    return { status: "proven_interior", mode, verified: true, samplesChecked, samplesPassed };
  }
  if (verified === false || samplesPassed === false) {
    return { status: "failed", mode, verified: false, samplesChecked, samplesPassed };
  }
  if (mode === "undetermined" && samplesChecked > 0 && samplesPassed === true) {
    return { status: "sampled_pass", mode, verified: null, samplesChecked, samplesPassed: true };
  }
  return { status: "unchecked", mode, verified: null, samplesChecked, samplesPassed };
}

// B04 & M01: Honest, generation-guarded async engine loader (WASM-GC primary, JS ESM fallback).
class MoonS2EngineAdapter {
  constructor() {
    this.status = "loading"; // "loading" | "pending" | "wasm" | "js" | "error"
    this.api = null;
    this.version = "";
    this.errorMessage = "";
    this._gen = 0;
    this._jsRetry = 0;
  }

  _validateExportsAndSelfTest(exp) {
    if (
      !exp ||
      typeof exp.version !== "function" ||
      typeof exp.inspect_point !== "function" ||
      typeof exp.cover_query !== "function" ||
      typeof exp.shape_query !== "function"
    ) {
      throw new Error("bridge missing required exports (version, inspect_point, cover_query, shape_query)");
    }
    const ver = exp.version();
    if (typeof ver !== "string" || ver.trim().length === 0) {
      throw new Error("version() must return a non-empty string");
    }
    const inspRaw = exp.inspect_point(0, 0, 0);
    if (typeof inspRaw !== "string") {
      throw new Error("inspect_point() must return a JSON string");
    }
    const insp = JSON.parse(inspRaw);
    if (!insp || insp.ok !== true) {
      throw new Error("inspect_point() self-test failed");
    }
    validateAndNormalizeCell(insp);

    const covRaw = exp.cover_query(
      JSON.stringify({
        mode: "cap",
        lat: 0,
        lng: 0,
        radius_km: 10,
        min_level: 0,
        max_level: 10,
        max_cells: 4,
        interior: false,
      })
    );
    if (typeof covRaw !== "string") {
      throw new Error("cover_query() must return a JSON string");
    }
    const cov = JSON.parse(covRaw);
    if (!cov || cov.ok !== true || !Array.isArray(cov.cells)) {
      throw new Error("cover_query() self-test failed");
    }
    const shapeRaw = exp.shape_query(
      JSON.stringify({
        cell_level: 4,
        shapes: [{ type: "point", coordinates: [0, 0] }],
        queries: [{ type: "contains_point", coordinates: [0, 0], model: "closed" }],
      })
    );
    if (typeof shapeRaw !== "string") {
      throw new Error("shape_query() must return a JSON string");
    }
    const shape = JSON.parse(shapeRaw);
    if (!shape || shape.ok !== true || shape.shape_count !== 1 || shape.queries?.[0]?.shape_ids?.[0] !== 0) {
      throw new Error("shape_query() self-test failed");
    }
    return ver.trim();
  }

  async init() {
    const gen = ++this._gen;
    this.status = "loading";
    this.api = null;
    this.version = "";
    this.errorMessage = "";

    let wasmAbsent = false;
    let wasmError = "";

    // 1. Primary path: compiled MoonBit WASM-GC with js-string builtins.
    try {
      const resp = await fetch("./engine/moons2.wasm", { cache: "no-store" });
      if (gen !== this._gen) return { stale: true };
      if (resp.status === 404) {
        wasmAbsent = true;
      } else if (!resp.ok) {
        wasmError = `WASM HTTP ${resp.status}`;
      } else {
        const wasmOpts = { builtins: ["js-string"], importedStringConstants: "_" };
        let instance;
        try {
          const streamed = await WebAssembly.instantiateStreaming(resp.clone(), {}, wasmOpts);
          instance = streamed.instance;
        } catch {
          const bytes = await resp.arrayBuffer();
          const loaded = await WebAssembly.instantiate(bytes, {}, wasmOpts);
          instance = loaded.instance;
        }
        if (gen !== this._gen) return { stale: true };
        const ver = this._validateExportsAndSelfTest(instance && instance.exports);
        this.api = instance.exports;
        this.version = ver;
        this.status = "wasm";
        return { stale: false, status: "wasm" };
      }
    } catch (err) {
      if (gen !== this._gen) return { stale: true };
      wasmError = String(err && err.message ? err.message : err);
    }

    // 2. Fallback path: compiled MoonBit JS ESM bridge (#16: cache-bust ONLY after prior failure).
    let jsAbsent = false;
    let jsError = "";
    const jsSpec = this._jsRetry > 0 ? `./engine/moons2.js?retry=${this._jsRetry}` : "./engine/moons2.js";
    try {
      const mod = await import(jsSpec);
      if (gen !== this._gen) return { stale: true };
      const ver = this._validateExportsAndSelfTest(mod);
      this.api = mod;
      this.version = ver;
      this.status = "js";
      return { stale: false, status: "js" };
    } catch (err) {
      if (gen !== this._gen) return { stale: true };
      this._jsRetry += 1;
      try {
        const probe = await fetch("./engine/moons2.js", { cache: "no-store" });
        if (probe.status === 404) {
          jsAbsent = true;
        } else {
          jsError = String(err && err.message ? err.message : err);
        }
      } catch {
        jsError = String(err && err.message ? err.message : err);
      }
    }

    if (gen !== this._gen) return { stale: true };
    if (wasmAbsent && jsAbsent) {
      this.status = "pending";
      return { stale: false, status: "pending" };
    }
    this.status = "error";
    this.errorMessage = [wasmError, jsError].filter(Boolean).join("; ") || "engine initialization failed";
    return { stale: false, status: "error", error: this.errorMessage };
  }

  isReady() {
    return (this.status === "wasm" || this.status === "js") && this.api !== null;
  }

  inspectPoint(lat, lng, level) {
    if (!this.isReady()) return { ok: false, error: "engine not ready" };
    const raw = this.api.inspect_point(lat, lng, level);
    if (typeof raw !== "string") {
      throw new Error("inspect_point returned non-string");
    }
    const parsed = JSON.parse(raw);
    if (!parsed || typeof parsed !== "object") {
      throw new Error("inspect_point returned invalid JSON");
    }
    if (parsed.ok !== true) {
      return {
        ok: false,
        error: typeof parsed.error === "string" ? parsed.error : "inspect_point failed",
        errorCode: typeof parsed.error_code === "string" ? parsed.error_code : null,
      };
    }
    const cell = validateAndNormalizeCell(parsed);
    return { ok: true, cell };
  }

  coverRegion(region, opts) {
    if (!this.isReady()) return { ok: false, error: "engine not ready" };
    const payload = {
      min_level: opts.minLevel,
      max_level: opts.maxLevel,
      level_mod: 1,
      max_cells: opts.maxCells,
      interior: Boolean(opts.interior),
      max_work: COVER_MAX_WORK,
      max_output_cells: COVER_MAX_OUTPUT_CELLS,
    };
    if (region.type === "cap") {
      payload.mode = "cap";
      payload.lat = region.lat;
      payload.lng = region.lng;
      payload.radius_km = region.radiusKm;
    } else if (region.type === "rect") {
      payload.mode = "rect";
      payload.sw_lat = region.swLat;
      payload.sw_lng = region.swLng;
      payload.ne_lat = region.neLat;
      payload.ne_lng = region.neLng;
    } else if (region.type === "polygon") {
      payload.mode = "polygon";
      payload.rings = region.rings;
      payload.lng_first = false;
    } else if (region.type === "route") {
      payload.mode = "route";
      payload.a_lat = region.aLat;
      payload.a_lng = region.aLng;
      payload.b_lat = region.bLat;
      payload.b_lng = region.bLng;
      payload.corridor_km = region.corridorKm;
    } else {
      return { ok: false, error: "unsupported region type" };
    }

    const raw = this.api.cover_query(JSON.stringify(payload));
    if (typeof raw !== "string") {
      throw new Error("cover_query returned non-string");
    }
    const parsed = JSON.parse(raw);
    if (!parsed || typeof parsed !== "object") {
      throw new Error("cover_query returned invalid JSON");
    }
    if (parsed.ok !== true) {
      return {
        ok: false,
        error: typeof parsed.error === "string" ? parsed.error : "cover_query failed",
        errorCode: typeof parsed.error_code === "string" ? parsed.error_code : null,
      };
    }
    if (!Array.isArray(parsed.cells)) {
      throw new Error("cover_query response missing cells array");
    }
    if (Number.isInteger(parsed.cell_count) && parsed.cell_count !== parsed.cells.length) {
      throw new Error("cover_query cell_count disagrees with cells array");
    }
    if (!Number.isFinite(parsed.total_area_km2) || parsed.total_area_km2 < 0) {
      throw new Error("cover_query missing valid total_area_km2");
    }
    const cells = parsed.cells.map(validateAndNormalizeCell);
    const coverRatio =
      parsed.cover_ratio === null || parsed.cover_ratio === undefined
        ? null
        : Number.isFinite(parsed.cover_ratio)
          ? parsed.cover_ratio
          : (() => {
              throw new Error("non-finite cover_ratio");
            })();
    const regionAreaKm2 =
      parsed.region_area_km2 === null || parsed.region_area_km2 === undefined
        ? null
        : Number.isFinite(parsed.region_area_km2)
          ? parsed.region_area_km2
          : null;
    const verification = parseVerificationEvidence(parsed);
    const geojson =
      parsed.geojson &&
      typeof parsed.geojson === "object" &&
      parsed.geojson.type === "FeatureCollection" &&
      Array.isArray(parsed.geojson.features)
        ? parsed.geojson
        : null;

    return {
      ok: true,
      mode: parsed.mode,
      interior: parsed.interior === true,
      cells,
      totalAreaKm2: parsed.total_area_km2,
      regionAreaKm2,
      coverRatio,
      verification,
      geojson,
    };
  }

  shapeQuery(payload) {
    if (!this.isReady()) return { ok: false, error: "engine not ready" };
    const raw = this.api.shape_query(typeof payload === "string" ? payload : JSON.stringify(payload));
    if (typeof raw !== "string") throw new Error("shape_query returned non-string");
    const parsed = JSON.parse(raw);
    if (!parsed || typeof parsed !== "object") throw new Error("shape_query returned invalid JSON");
    if (parsed.ok !== true) {
      return {
        ok: false,
        error: typeof parsed.error === "string" ? parsed.error : "shape_query failed",
        errorCode: typeof parsed.error_code === "string" ? parsed.error_code : null,
      };
    }
    if (!Number.isInteger(parsed.shape_count) || parsed.shape_count < 0 || !Array.isArray(parsed.queries)) {
      throw new Error("shape_query response schema invalid");
    }
    return parsed;
  }
}

function cloneRegion(region) {
  return JSON.parse(JSON.stringify(region));
}

// N05: Locale-aware multi-scale area formatting down to cm² for L30 leaf cells.
function formatArea(areaKm2, lang) {
  if (!Number.isFinite(areaKm2) || areaKm2 < 0) return null;
  const locale = lang === "zh" ? "zh-CN" : "en-US";
  if (areaKm2 === 0) return "0 km²";
  if (areaKm2 >= 1e6) return `${(areaKm2 / 1e6).toFixed(2)}M km²`;
  if (areaKm2 >= 1e3) return `${Math.round(areaKm2).toLocaleString(locale)} km²`;
  if (areaKm2 >= 10) return `${areaKm2.toFixed(1)} km²`;
  if (areaKm2 >= 0.01) return `${areaKm2.toFixed(3)} km²`;
  const m2 = areaKm2 * 1e6;
  if (m2 >= 1) return `${m2.toLocaleString(locale, { maximumFractionDigits: 1 })} m²`;
  const cm2 = areaKm2 * 1e10;
  return `${cm2.toLocaleString(locale, { maximumFractionDigits: 2 })} cm²`;
}

class MoonS2Studio {
  constructor() {
    this.engine = new MoonS2EngineAdapter();

    const params = new URLSearchParams(location.search);
    this.lang = this._initLang(params);
    this.sheet = this._initSheet(params);
    this.projection = params.get("proj") === "2d" ? "2d" : "3d";

    // M06: Strict Object.hasOwn lookup prevents prototype-property injection.
    const rawPreset = params.get("preset");
    this.presetId = rawPreset && Object.hasOwn(PRESETS, rawPreset) ? rawPreset : "north_pole";
    this.isCustomGeometry = false;

    const initial = PRESETS[this.presetId];
    this.mode = initial.mode;
    this.region = cloneRegion(initial.region);
    let initialCamera = initial.camera;

    // #4: Restore custom URL geometry & mode cleanly on page reload with fitted zoom.
    const restored = this._restoreCustomFromUrl(params);
    if (restored) {
      this.isCustomGeometry = true;
      this.mode = restored.mode;
      this.region = restored.region;
      initialCamera = this._computeCameraForRegion(this.region);
    }

    this.coverer = {
      maxCells: this._clampInt(params.get("maxCells"), 1, 64, initial.coverer.maxCells),
      minLevel: this._clampInt(params.get("minLevel"), 0, 20, initial.coverer.minLevel),
      maxLevel: this._clampInt(params.get("maxLevel"), 0, 24, initial.coverer.maxLevel),
      interior: params.get("interior") === "1" ? true : initial.coverer.interior,
    };
    if (this.coverer.minLevel > this.coverer.maxLevel) {
      this.coverer.maxLevel = this.coverer.minLevel;
    }

    this.inspectLevel = this._clampInt(params.get("inspectLevel"), 0, 30, 12);
    this.layers = { hilbert: true, cubeFaces: false, coastlines: true };
    this.hilbertPaused = false;
    this.mobileDockCollapsed = false;

    this.queryState = "loading"; // "loading" | "pending" | "editing" | "error" | "ok"
    this.cells = [];
    this.lastResult = null;
    this.hoveredCellIdx = -1;
    this.selectedCellIdx = -1;
    this.probedCell = null;
    this.statusNoteState = null; // { key, args }
    this._recomputeRaf = 0;

    this.dom = this._cacheDom();
    this.globe = new GlobeRenderer(this.dom.canvas, {
      onPointerLatLng: (ll) => this._onPointerLatLng(ll),
      onHoverCell: (idx) => this._onHoverCell(idx),
      onClickGlobe: (lat, lng, hitIdx, mods) => this._onClickGlobe(lat, lng, hitIdx, mods),
      onZoomChange: (z) => {
        this.dom.hudZoom.textContent = z >= 100 ? `${z.toFixed(0)}×` : z >= 10 ? `${z.toFixed(1)}×` : `${z.toFixed(2)}×`;
      },
    });

    this._applySheet(this.sheet, false);
    this._applyLanguage(this.lang, false);
    this._bindControls();
    this._syncMobileDock();
    this._syncControlsFromState();
    this.globe.setProjection(this.projection);
    this.globe.setLayers(this.layers);
    this.globe.setRegion(this.region);
    this.globe.flyTo(initialCamera.lat, initialCamera.lng, initialCamera.zoom, initialCamera.zoom2d);
    const activeZ = this.globe.getActiveZoom();
    this.dom.hudZoom.textContent =
      activeZ >= 100 ? `${activeZ.toFixed(0)}×` : activeZ >= 10 ? `${activeZ.toFixed(1)}×` : `${activeZ.toFixed(2)}×`;

    this._exposeHandle();
    this._initEngine();
  }

  _clampNum(raw, min, max, fallback) {
    if (raw === null || raw === undefined || raw === "") return fallback;
    const n = Number.parseFloat(raw);
    if (!Number.isFinite(n)) return fallback;
    return Math.max(min, Math.min(max, n));
  }

  // #4: Parse and validate serialized custom=1 URL query state safely.
  _restoreCustomFromUrl(params) {
    if (params.get("custom") !== "1") return null;
    const mode = params.get("mode");
    if (!["cap", "rect", "polygon", "route", "inspect"].includes(mode)) return null;
    if (mode === "cap") {
      return {
        mode,
        region: {
          type: "cap",
          lat: this._clampNum(params.get("lat"), -90, 90, 39.9042),
          lng: this._clampNum(params.get("lng"), -180, 180, 116.4074),
          radiusKm: this._clampNum(params.get("radiusKm"), 1, 20000, 120),
        },
      };
    }
    if (mode === "rect") {
      const swLat = this._clampNum(params.get("swLat"), -90, 90, 20);
      const neLat = this._clampNum(params.get("neLat"), -90, 90, 28);
      if (swLat > neLat) return null;
      return {
        mode,
        region: {
          type: "rect",
          swLat,
          swLng: this._clampNum(params.get("swLng"), -180, 180, 110),
          neLat,
          neLng: this._clampNum(params.get("neLng"), -180, 180, 122),
        },
      };
    }
    if (mode === "route") {
      return {
        mode,
        region: {
          type: "route",
          aLat: this._clampNum(params.get("aLat"), -90, 90, 39.9042),
          aLng: this._clampNum(params.get("aLng"), -180, 180, 116.4074),
          bLat: this._clampNum(params.get("bLat"), -90, 90, 37.7749),
          bLng: this._clampNum(params.get("bLng"), -180, 180, -122.4194),
          corridorKm: this._clampNum(params.get("corridorKm"), 1, 5000, 180),
        },
      };
    }
    if (mode === "polygon") {
      const rawRings = params.get("rings");
      if (rawRings) {
        try {
          const parsed = JSON.parse(rawRings);
          if (
            Array.isArray(parsed) &&
            parsed.length > 0 &&
            parsed.every(
              (ring) =>
                Array.isArray(ring) &&
                ring.every(
                  (pt) =>
                    Array.isArray(pt) &&
                    pt.length === 2 &&
                    Number.isFinite(pt[0]) &&
                    Number.isFinite(pt[1]) &&
                    pt[0] >= -90 &&
                    pt[0] <= 90 &&
                    pt[1] >= -180 &&
                    pt[1] <= 180
                )
            )
          ) {
            return { mode, region: { type: "polygon", rings: parsed } };
          }
        } catch {
          return null;
        }
      }
      // Never silently substitute Ring Harbor while keeping isCustomGeometry=true.
      return null;
    }
    return { mode: "inspect", region: cloneRegion(PRESETS[this.presetId].region) };
  }

  _computeCameraForRegion(region) {
    const clamp = (v, lo, hi) => Math.max(lo, Math.min(hi, v));
    const DEG = Math.PI / 180;
    const fitFromAngularRadius = (lat, lng, angularRad) => {
      const safeRad = Math.max(0.0005, angularRad);
      const zoom = clamp(0.24 / safeRad, 1.04, 240);
      const isPolar = Math.abs(lat) + angularRad / DEG >= 75;
      const zoom2d = isPolar ? 1.0 : clamp((0.08 * Math.PI) / safeRad, 1.0, 60);
      return { lat: clamp(lat, -89.5, 89.5), lng: wrapLng(lng), zoom, zoom2d };
    };
    if (!region) return { lat: 86, lng: 20, zoom: 1.04, zoom2d: 1.0 };
    if (region.type === "cap") {
      return fitFromAngularRadius(region.lat, region.lng, Math.max(1, region.radiusKm) / 6371.01);
    }
    if (region.type === "rect") {
      const midLat = (region.swLat + region.neLat) * 0.5;
      let spanLng = region.neLng - region.swLng;
      if (spanLng < 0) spanLng += 360;
      const midLng = wrapLng(region.swLng + spanLng * 0.5);
      const latHalf = Math.max(0.1, (region.neLat - region.swLat) * 0.5) * DEG;
      const lngHalf = Math.max(0.1, spanLng * 0.5 * Math.cos(midLat * DEG)) * DEG;
      return fitFromAngularRadius(midLat, midLng, Math.hypot(latHalf, lngHalf));
    }
    if (region.type === "route") {
      const a = latLngToXyz(region.aLat, region.aLng);
      const b = latLngToXyz(region.bLat, region.bLng);
      const sx = a[0] + b[0];
      const sy = a[1] + b[1];
      const sz = a[2] + b[2];
      const sl = Math.hypot(sx, sy, sz);
      const mid = sl > 1e-6 ? xyzToLatLng([sx / sl, sy / sl, sz / sl]) : [region.aLat, region.aLng];
      const dotAB = clamp(a[0] * b[0] + a[1] * b[1] + a[2] * b[2], -1, 1);
      const halfArc = Math.acos(dotAB) * 0.5 + Math.max(1, region.corridorKm) / 6371.01;
      return fitFromAngularRadius(mid[0], mid[1], halfArc);
    }
    if (region.type === "polygon" && region.rings && region.rings[0] && region.rings[0].length) {
      const outer = region.rings[0];
      let sx = 0;
      let sy = 0;
      let sz = 0;
      const pts = outer.map(([la, ln]) => latLngToXyz(la, ln));
      for (const p of pts) {
        sx += p[0];
        sy += p[1];
        sz += p[2];
      }
      const sl = Math.hypot(sx, sy, sz) || 1;
      const cXyz = [sx / sl, sy / sl, sz / sl];
      const [cLat, cLng] = xyzToLatLng(cXyz);
      let maxAng = 0.01;
      for (const p of pts) {
        const d = clamp(p[0] * cXyz[0] + p[1] * cXyz[1] + p[2] * cXyz[2], -1, 1);
        const ang = Math.acos(d);
        if (ang > maxAng) maxAng = ang;
      }
      return fitFromAngularRadius(cLat, cLng, maxAng);
    }
    return { lat: 86, lng: 20, zoom: 1.04, zoom2d: 1.0 };
  }

  _initLang(params) {
    const q = params.get("lang");
    if (q === "zh" || q === "en") return q;
    try {
      const saved = localStorage.getItem("moons2.lang");
      if (saved === "zh" || saved === "en") return saved;
    } catch {
      // Ignore storage failures.
    }
    return navigator.language && navigator.language.toLowerCase().startsWith("zh") ? "zh" : "en";
  }

  _initSheet(params) {
    const q = params.get("sheet");
    if (q === "observatory" || q === "cyanotype" || q === "parchment") return q;
    try {
      const saved = localStorage.getItem("moons2.sheet");
      if (saved === "observatory" || saved === "cyanotype" || saved === "parchment") return saved;
    } catch {
      // Ignore storage failures.
    }
    return "observatory";
  }

  _clampInt(raw, min, max, fallback) {
    if (raw === null || raw === undefined || raw === "") return fallback;
    const n = Number.parseInt(raw, 10);
    if (!Number.isFinite(n)) return fallback;
    return Math.max(min, Math.min(max, n));
  }

  t(key, args = null) {
    let text = (I18N[this.lang] && I18N[this.lang][key]) || I18N.en[key] || key;
    if (args) {
      for (const [k, v] of Object.entries(args)) {
        text = text.replace(`{${k}}`, String(v));
      }
    }
    return text;
  }

  _setStatusNote(key, args = null) {
    this.statusNoteState = key ? { key, args } : null;
    this.dom.statusNote.textContent = key ? this.t(key, args) : "";
  }

  _cacheDom() {
    return {
      canvas: document.getElementById("globe-canvas"),
      engineBadge: document.getElementById("engine-badge"),
      langToggle: document.getElementById("lang-toggle"),
      dockToggle: document.getElementById("dock-toggle"),
      dock: document.getElementById("control-dock"),
      projBtns: Array.from(document.querySelectorAll("[data-proj]")),
      sheetBtns: Array.from(document.querySelectorAll("[data-sheet-btn]")),
      presetBtns: Array.from(document.querySelectorAll("[data-preset]")),
      modeBtns: Array.from(document.querySelectorAll("[data-mode]")),
      hudCoords: document.getElementById("hud-coords"),
      hudZoom: document.getElementById("hud-zoom"),
      btnZoomIn: document.getElementById("btn-zoom-in"),
      btnZoomOut: document.getElementById("btn-zoom-out"),
      btnResetView: document.getElementById("btn-reset-view"),
      btnPauseCurve: document.getElementById("btn-pause-curve"),
      inspectorToken: document.getElementById("inspector-token"),
      inspectorEmpty: document.getElementById("inspector-empty"),
      inspectorMeta: document.getElementById("inspector-meta"),
      inspectorBits: document.getElementById("inspector-bits"),
      metaFace: document.getElementById("meta-face"),
      metaLevel: document.getElementById("meta-level"),
      metaArea: document.getElementById("meta-area"),
      bitsFace: document.getElementById("bits-face"),
      bitsHilbert: document.getElementById("bits-hilbert"),
      bitsSentinel: document.getElementById("bits-sentinel"),
      bitsZero: document.getElementById("bits-zero"),
      bitFieldHilbert: document.getElementById("bit-field-hilbert"),
      bitFieldZero: document.getElementById("bit-field-zero"),
      capRadiusRow: document.getElementById("cap-radius-row"),
      inputRadius: document.getElementById("input-radius"),
      valRadius: document.getElementById("val-radius"),
      inspectLevelRow: document.getElementById("inspect-level-row"),
      inputInspectLevel: document.getElementById("input-inspect-level"),
      valInspectLevel: document.getElementById("val-inspect-level"),
      polygonActions: document.getElementById("polygon-actions"),
      btnPolyUndo: document.getElementById("btn-poly-undo"),
      btnPolyClear: document.getElementById("btn-poly-clear"),
      inputMaxCells: document.getElementById("input-max-cells"),
      valMaxCells: document.getElementById("val-max-cells"),
      inputMinLevel: document.getElementById("input-min-level"),
      valMinLevel: document.getElementById("val-min-level"),
      inputMaxLevel: document.getElementById("input-max-level"),
      valMaxLevel: document.getElementById("val-max-level"),
      toggleInterior: document.getElementById("toggle-interior"),
      layerHilbert: document.getElementById("layer-hilbert"),
      layerCube: document.getElementById("layer-cube"),
      layerCoast: document.getElementById("layer-coast"),
      statCells: document.getElementById("stat-cells"),
      statRatio: document.getElementById("stat-ratio"),
      statArea: document.getElementById("stat-area"),
      statVerified: document.getElementById("stat-verified"),
      statQueryTime: document.getElementById("stat-query-time"),
      btnExportGeojson: document.getElementById("btn-export-geojson"),
      btnCopyTokens: document.getElementById("btn-copy-tokens"),
      btnIndexDemo: document.getElementById("btn-index-demo"),
      indexDemoLegend: document.getElementById("index-demo-legend"),
      btnReloadEngine: document.getElementById("btn-reload-engine"),
      statusNote: document.getElementById("status-note"),
      coordEditor: document.getElementById("coord-editor"),
      keyboardTool: document.getElementById("keyboard-tool"),
      cellList: document.getElementById("cell-list"),
    };
  }

  // N01: Unified mobile dock visibility, aria-expanded, and label state.
  _syncMobileDock() {
    const mobile = window.matchMedia("(max-width: 60rem)").matches;
    const collapsed = mobile ? this.mobileDockCollapsed : false;
    this.dom.dock.dataset.mobileCollapsed = collapsed ? "true" : "false";
    this.dom.dockToggle.setAttribute("aria-expanded", collapsed ? "false" : "true");
    this.dom.dockToggle.textContent = collapsed ? this.t("controls.toggle") : this.t("controls.close");
  }

  _scheduleRecompute() {
    // M15: Coalesce rapid slider drags onto one animation frame.
    if (this._recomputeRaf) cancelAnimationFrame(this._recomputeRaf);
    this._recomputeRaf = requestAnimationFrame(() => {
      this._recomputeRaf = 0;
      this._recomputeCovering();
    });
  }

  _bindControls() {
    for (const btn of this.dom.projBtns) {
      btn.addEventListener("click", () => {
        this.projection = btn.dataset.proj;
        this.globe.setProjection(this.projection);
        this._updateCanvasAria();
        this._syncControlsFromState();
        this._syncUrl();
      });
    }

    for (const btn of this.dom.sheetBtns) {
      btn.addEventListener("click", () => {
        this._applySheet(btn.dataset.sheetBtn, true);
      });
    }

    this.dom.langToggle.addEventListener("click", () => {
      this._applyLanguage(this.lang === "en" ? "zh" : "en", true);
    });

    window.addEventListener("resize", () => this._syncMobileDock());
    this.dom.dockToggle.addEventListener("click", () => {
      this.mobileDockCollapsed = !this.mobileDockCollapsed;
      this._syncMobileDock();
    });

    for (const btn of this.dom.presetBtns) {
      btn.addEventListener("click", () => {
        this.selectPreset(btn.dataset.preset);
      });
    }

    for (const btn of this.dom.modeBtns) {
      btn.addEventListener("click", () => {
        this._setMode(btn.dataset.mode);
      });
    }

    // M14: Keyboard controls on canvas (Arrow pan/rotate, +/- zoom, 0 reset)
    this.dom.canvas.addEventListener("keydown", (ev) => {
      if (ev.key === "ArrowLeft") { ev.preventDefault(); this.globe.panBy(0, -10); }
      else if (ev.key === "ArrowRight") { ev.preventDefault(); this.globe.panBy(0, 10); }
      else if (ev.key === "ArrowUp") { ev.preventDefault(); this.globe.panBy(10, 0); }
      else if (ev.key === "ArrowDown") { ev.preventDefault(); this.globe.panBy(-10, 0); }
      else if (ev.key === "+" || ev.key === "=") { ev.preventDefault(); this.globe.zoomBy(1.2); }
      else if (ev.key === "-") { ev.preventDefault(); this.globe.zoomBy(1 / 1.2); }
      else if (ev.key === "0") {
        ev.preventDefault();
        const preset = PRESETS[this.presetId] || PRESETS.north_pole;
        this.globe.resetView(preset.camera.lat, preset.camera.lng, preset.camera.zoom);
      }
    });

    this.dom.btnZoomIn.addEventListener("click", () => this.globe.zoomBy(1.25));
    this.dom.btnZoomOut.addEventListener("click", () => this.globe.zoomBy(1 / 1.25));

    this.dom.inputRadius.addEventListener("input", () => {
      const val = Number(this.dom.inputRadius.value);
      if (this.region.type === "cap") {
        this.region.radiusKm = val;
      } else if (this.region.type === "route") {
        this.region.corridorKm = val;
      }
      this._markCustomGeometry();
      this.dom.valRadius.textContent = `${val} km`;
      this.globe.setRegion(this.region);
      this._scheduleRecompute();
    });

    this.dom.inputInspectLevel.addEventListener("input", () => {
      this.inspectLevel = Number(this.dom.inputInspectLevel.value);
      this.dom.valInspectLevel.textContent = String(this.inspectLevel);
      this._syncUrl();
      if (this.globe.probePoint) {
        this._probePoint(this.globe.probePoint.lat, this.globe.probePoint.lng);
      }
    });

    // M05: Safe polygon undo/clear handling incomplete shells & dependent holes
    this.dom.btnPolyUndo.addEventListener("click", () => {
      if (this.region.type !== "polygon" || !this.region.rings[0] || this.region.rings[0].length === 0) return;
      this.region.rings[0].pop();
      // Drop dependent holes once outer shell is modified so hole nesting never goes stale
      if (this.region.rings.length > 1) {
        this.region.rings = [this.region.rings[0]];
      }
      this._markCustomGeometry();
      this.globe.setRegion(this.region);
      if (this.region.rings[0].length < 3) {
        this._enterEditingState("note.polyIncomplete");
      } else {
        this._recomputeCovering();
      }
    });

    this.dom.btnPolyClear.addEventListener("click", () => {
      if (this.region.type !== "polygon") return;
      this.region.rings = [[]];
      this._markCustomGeometry();
      this.globe.setRegion(this.region);
      this._enterEditingState("note.polyIncomplete");
    });

    this.dom.inputMaxCells.addEventListener("input", () => {
      this.coverer.maxCells = Number(this.dom.inputMaxCells.value);
      this.dom.valMaxCells.textContent = String(this.coverer.maxCells);
      this._syncUrl();
      this._scheduleRecompute();
    });

    this.dom.inputMinLevel.addEventListener("input", () => {
      this.coverer.minLevel = Number(this.dom.inputMinLevel.value);
      if (this.coverer.minLevel > this.coverer.maxLevel) {
        this.coverer.maxLevel = this.coverer.minLevel;
        this.dom.inputMaxLevel.value = String(this.coverer.maxLevel);
        this.dom.valMaxLevel.textContent = String(this.coverer.maxLevel);
      }
      this.dom.valMinLevel.textContent = String(this.coverer.minLevel);
      this._syncUrl();
      this._scheduleRecompute();
    });

    this.dom.inputMaxLevel.addEventListener("input", () => {
      this.coverer.maxLevel = Number(this.dom.inputMaxLevel.value);
      if (this.coverer.maxLevel < this.coverer.minLevel) {
        this.coverer.minLevel = this.coverer.maxLevel;
        this.dom.inputMinLevel.value = String(this.coverer.minLevel);
        this.dom.valMinLevel.textContent = String(this.coverer.minLevel);
      }
      this.dom.valMaxLevel.textContent = String(this.coverer.maxLevel);
      this._syncUrl();
      this._scheduleRecompute();
    });

    this.dom.toggleInterior.addEventListener("change", () => {
      this.coverer.interior = this.dom.toggleInterior.checked;
      this._syncUrl();
      this._recomputeCovering();
    });

    this.dom.layerHilbert.addEventListener("change", () => {
      this.layers.hilbert = this.dom.layerHilbert.checked;
      this.globe.setLayers(this.layers);
    });
    this.dom.layerCube.addEventListener("change", () => {
      this.layers.cubeFaces = this.dom.layerCube.checked;
      this.globe.setLayers(this.layers);
    });
    this.dom.layerCoast.addEventListener("change", () => {
      this.layers.coastlines = this.dom.layerCoast.checked;
      this.globe.setLayers(this.layers);
    });

    this.dom.btnResetView.addEventListener("click", () => {
      const cam = this.isCustomGeometry
        ? this._computeCameraForRegion(this.region)
        : (PRESETS[this.presetId] || PRESETS.north_pole).camera;
      this.globe.resetView(cam.lat, cam.lng, cam.zoom);
    });

    this.dom.btnPauseCurve.addEventListener("click", () => {
      this.hilbertPaused = !this.hilbertPaused;
      this.globe.setHilbertPaused(this.hilbertPaused);
      this.dom.btnPauseCurve.setAttribute("aria-pressed", this.hilbertPaused ? "true" : "false");
      this.dom.btnPauseCurve.textContent = this.hilbertPaused ? this.t("hud.play") : this.t("hud.pause");
    });

    this.dom.inspectorToken.addEventListener("click", () => {
      const cell = this._getActiveInspectedCell();
      if (!cell || !cell.token) return;
      this._copyText(cell.token, "note.tokenCopied");
    });

    this.dom.btnExportGeojson.addEventListener("click", () => this._exportGeoJson());
    this.dom.btnCopyTokens.addEventListener("click", () => {
      if (!this.cells.length) return;
      this._copyText(this.cells.map((c) => c.token).join("\n"), "note.copied");
    });
    this.dom.btnIndexDemo.addEventListener("click", () => this._runIndexDemo());
    this.dom.btnReloadEngine.addEventListener("click", () => this._initEngine());
  }

  _clearIndexDemo() {
    this.indexDemo = null;
    this.globe.setIndexDemo(null);
    this.dom.btnIndexDemo.setAttribute("aria-pressed", "false");
    if (this.dom.indexDemoLegend) this.dom.indexDemoLegend.hidden = true;
    if (this.statusNoteState?.key === "note.indexDemo") this._setStatusNote(null);
  }

  _runIndexDemo() {
    if (this.indexDemo) {
      this._clearIndexDemo();
      return;
    }
    if (!this.engine.isReady()) return;
    const camera = this.isCustomGeometry ? this._computeCameraForRegion(this.region) : PRESETS[this.presetId].camera;
    const request = indexDemoRequest(this._currentRegionCenter(), camera.zoom);
    try {
      const result = this.engine.shapeQuery(request);
      if (!result.ok) throw new Error(result.error);
      const [contains, intersection, closest] = result.queries;
      const nearest = closest?.results?.[0];
      const validId = (id) => Number.isInteger(id) && id >= 0 && id < request.shapes.length;
      const validIds = (ids) => Array.isArray(ids) && ids.every(validId) && new Set(ids).size === ids.length;
      if (result.shape_count !== request.shapes.length || result.queries.length !== request.queries.length ||
          result.queries.some((q, i) => q.type !== request.queries[i].type) ||
          !validIds(contains.shape_ids) || !validIds(intersection.shape_ids) ||
          !validId(nearest?.shape_id) || !Number.isInteger(nearest.edge_id) ||
          !Number.isFinite(nearest.distance_radians) || nearest.distance_radians <= 0) {
        throw new Error("Invalid shape_query result");
      }
      const distance = (nearest.distance_radians * 6371.01).toFixed(2);
      this.globe.setIndexDemo(request, nearest.shape_id, { distanceKm: distance });
      this.indexDemo = result;
      this.dom.btnIndexDemo.setAttribute("aria-pressed", "true");
      if (this.dom.indexDemoLegend) this.dom.indexDemoLegend.hidden = false;
      this._setStatusNote("note.indexDemo", {
        contains: contains.shape_ids.length, hits: intersection.shape_ids.length, id: nearest.shape_id, distance,
      });
    } catch (err) {
      this._clearIndexDemo();
      this._setStatusNote("note.queryError", { msg: err.message });
    }
  }

  // M01: Enter visible loading state synchronously and clear stale results before awaiting.
  async _initEngine() {
    this._clearIndexDemo();
    this.queryState = "loading";
    this.cells = [];
    this.lastResult = null;
    this.probedCell = null;
    this.hoveredCellIdx = -1;
    this.selectedCellIdx = -1;
    this.globe.setCells([]);
    this.globe.setProbePoint(NaN, NaN);
    this.globe.setProbedCell(null);
    this._renderEngineBadge("loading");
    this._renderSummary();
    this._renderInspector();
    this._renderCellList();

    const outcome = await this.engine.init();
    if (outcome && outcome.stale) return;

    this._renderEngineBadge();
    if (this.engine.isReady()) {
      this._setStatusNote(null);
      this._recomputeCovering();
    } else if (this.engine.status === "error") {
      this.queryState = "error";
      this._setStatusNote("note.engineError", { msg: this.engine.errorMessage });
      this._renderSummary();
      this._renderInspector();
    } else {
      this.queryState = "pending";
      this._setStatusNote("note.pending");
      this._renderSummary();
      this._renderInspector();
    }
  }

  _renderEngineBadge(overrideStatus = null) {
    const status = overrideStatus || this.engine.status;
    this.dom.btnIndexDemo.disabled = status !== "wasm" && status !== "js";
    if (status === "wasm") {
      this.dom.engineBadge.dataset.state = "ready";
      this.dom.engineBadge.textContent = this.t("badge.wasm");
    } else if (status === "js") {
      this.dom.engineBadge.dataset.state = "ready";
      this.dom.engineBadge.textContent = this.t("badge.js");
    } else if (status === "error") {
      this.dom.engineBadge.dataset.state = "error";
      this.dom.engineBadge.textContent = this.t("badge.error");
    } else if (status === "loading") {
      this.dom.engineBadge.dataset.state = "loading";
      this.dom.engineBadge.textContent = this.t("badge.loading");
    } else {
      this.dom.engineBadge.dataset.state = "pending";
      this.dom.engineBadge.textContent = this.t("badge.pending");
    }
  }

  _markCustomGeometry() {
    this._clearIndexDemo();
    this.isCustomGeometry = true;
    for (const btn of this.dom.presetBtns) {
      btn.setAttribute("aria-pressed", "false");
    }
    this._syncUrl();
  }

  selectPreset(presetId) {
    if (!Object.hasOwn(PRESETS, presetId)) return;
    this._clearIndexDemo();
    const preset = PRESETS[presetId];
    this.presetId = presetId;
    this.isCustomGeometry = false;
    this.mode = preset.mode;
    this.region = cloneRegion(preset.region);
    this.coverer = { ...preset.coverer };
    this.probedCell = null;
    this.globe.setProbePoint(NaN, NaN);
    this.globe.setProbedCell(null);
    this.globe.setRegion(this.region);
    this.globe.flyTo(preset.camera.lat, preset.camera.lng, preset.camera.zoom, preset.camera.zoom2d);
    this.dom.canvas.classList.toggle("is-picking", false);
    this._setStatusNote(null);
    this._syncControlsFromState();
    this._syncUrl();
    this._recomputeCovering();
  }

  // B12 & M04: Safe mode conversion with pole margin, wrapped longitudes, and isolated Inspect state.
  _setMode(mode) {
    if (!["cap", "rect", "polygon", "route", "inspect"].includes(mode)) return;
    this._clearIndexDemo();
    this.mode = mode;

    // Clear stale probe state whenever leaving Inspect mode (B08)
    if (mode !== "inspect") {
      this.probedCell = null;
      this.globe.setProbePoint(NaN, NaN);
      this.globe.setProbedCell(null);
    }

    const [rawLat, rawLng] = this._currentRegionCenter();
    const safeLat = Math.max(-78, Math.min(78, rawLat));
    const safeLng = wrapLng(rawLng);

    if (mode === "cap" && this.region.type !== "cap") {
      this.region = { type: "cap", lat: Number(rawLat.toFixed(4)), lng: Number(safeLng.toFixed(4)), radiusKm: 120 };
      this._markCustomGeometry();
    } else if (mode === "rect" && this.region.type !== "rect") {
      // B12: Clamp center latitude so swLat < neLat strictly holds even when converting from North Pole!
      const swLat = Number((safeLat - 4).toFixed(4));
      const neLat = Number((safeLat + 4).toFixed(4));
      const swLng = Number(wrapLng(safeLng - 6).toFixed(4));
      const neLng = Number(wrapLng(safeLng + 6).toFixed(4));
      this.region = { type: "rect", swLat, swLng, neLat, neLng };
      this._markCustomGeometry();
    } else if (mode === "polygon" && this.region.type !== "polygon") {
      const sLat = safeLat;
      this.region = {
        type: "polygon",
        rings: [
          [
            [Number((sLat - 3).toFixed(4)), Number(wrapLng(safeLng - 4).toFixed(4))],
            [Number((sLat - 3).toFixed(4)), Number(wrapLng(safeLng + 4).toFixed(4))],
            [Number((sLat + 4).toFixed(4)), Number(wrapLng(safeLng + 3).toFixed(4))],
            [Number((sLat + 3).toFixed(4)), Number(wrapLng(safeLng - 4).toFixed(4))],
          ],
        ],
      };
      this._markCustomGeometry();
    } else if (mode === "route" && this.region.type !== "route") {
      this.region = {
        type: "route",
        aLat: Number(safeLat.toFixed(4)),
        aLng: Number(wrapLng(safeLng - 12).toFixed(4)),
        bLat: Number(Math.max(-78, Math.min(78, safeLat + 6)).toFixed(4)),
        bLng: Number(wrapLng(safeLng + 12).toFixed(4)),
        corridorKm: 180,
      };
      this._markCustomGeometry();
    }

    this.globe.setRegion(this.region);
    this.dom.canvas.classList.toggle("is-picking", mode === "inspect" || mode === "polygon");
    this._syncControlsFromState();

    if (mode === "inspect") {
      this._setStatusNote("note.clickInspect");
      this._renderInspector();
      return;
    }
    if (mode === "polygon") {
      this._setStatusNote("note.clickPolygon");
    } else if (mode === "cap") {
      this._setStatusNote("note.clickCap");
    } else if (this.engine.isReady()) {
      this._setStatusNote(null);
    }
    this._recomputeCovering();
  }

  // M07: Exact directed region center (wrapped rect midpoint, geodesic route midpoint, polygon centroid).
  _currentRegionCenter() {
    if (this.region.type === "cap") return [this.region.lat, wrapLng(this.region.lng)];
    if (this.region.type === "rect") {
      const midLat = (this.region.swLat + this.region.neLat) * 0.5;
      const spanLng =
        this.region.swLng <= this.region.neLng
          ? this.region.neLng - this.region.swLng
          : 360 - (this.region.swLng - this.region.neLng);
      const midLng = wrapLng(this.region.swLng + spanLng * 0.5);
      return [midLat, midLng];
    }
    if (this.region.type === "route") {
      const pA = latLngToXyz(this.region.aLat, this.region.aLng);
      const pB = latLngToXyz(this.region.bLat, this.region.bLng);
      const sum = [pA[0] + pB[0], pA[1] + pB[1], pA[2] + pB[2]];
      const len = Math.hypot(sum[0], sum[1], sum[2]);
      if (len > 1e-6) {
        return xyzToLatLng([sum[0] / len, sum[1] / len, sum[2] / len]);
      }
      return [this.region.aLat, wrapLng(this.region.aLng)];
    }
    if (this.region.type === "polygon" && this.region.rings[0] && this.region.rings[0].length) {
      let sx = 0;
      let sy = 0;
      let sz = 0;
      for (const [lat, lng] of this.region.rings[0]) {
        const p = latLngToXyz(lat, lng);
        sx += p[0];
        sy += p[1];
        sz += p[2];
      }
      const len = Math.hypot(sx, sy, sz);
      if (len > 1e-6) return xyzToLatLng([sx / len, sy / len, sz / len]);
      return this.region.rings[0][0];
    }
    return [39.9042, 116.4074];
  }

  _updateCanvasAria() {
    this.dom.canvas.setAttribute(
      "aria-label",
      this.projection === "2d" ? this.t("aria.canvas2d") : this.t("aria.canvas3d")
    );
  }

  _applySheet(sheet, persist) {
    if (sheet !== "observatory" && sheet !== "cyanotype" && sheet !== "parchment") return;
    this.sheet = sheet;
    document.documentElement.dataset.sheet = sheet;
    for (const btn of this.dom.sheetBtns) {
      btn.setAttribute("aria-pressed", btn.dataset.sheetBtn === sheet ? "true" : "false");
    }
    if (this.globe) this.globe.refreshPalette();
    syncNavLinks(this.lang, this.sheet);
    if (persist) {
      try {
        localStorage.setItem("moons2.sheet", sheet);
      } catch {
        // Ignore storage failures.
      }
      this._syncUrl();
    }
  }

  // M13: Localize all text, aria-labels, titles, projection descriptions, and active status notes.
  _applyLanguage(lang, persist) {
    this.lang = lang === "zh" ? "zh" : "en";
    document.documentElement.lang = this.lang === "zh" ? "zh-CN" : "en";
    document.title = this.t("doc.title");

    for (const el of document.querySelectorAll("[data-i18n]")) {
      el.textContent = this.t(el.dataset.i18n);
    }
    for (const el of document.querySelectorAll("[data-i18n-aria]")) {
      el.setAttribute("aria-label", this.t(el.dataset.i18nAria));
    }
    for (const el of document.querySelectorAll("[data-i18n-title]")) {
      el.setAttribute("title", this.t(el.dataset.i18nTitle));
    }
    this._updateCanvasAria();

    this.dom.langToggle.textContent = this.t("lang.switch");
    this.dom.btnPauseCurve.textContent = this.hilbertPaused ? this.t("hud.play") : this.t("hud.pause");
    const radiusLabel = document.querySelector('label[for="input-radius"]');
    if (radiusLabel) {
      radiusLabel.textContent =
        this.region.type === "route" ? this.t("param.corridorHalfWidth") : this.t("param.radius");
    }
    if (this.statusNoteState) {
      this.dom.statusNote.textContent = this.t(this.statusNoteState.key, this.statusNoteState.args);
    }
    this._syncMobileDock();
    this._renderEngineBadge();
    this._renderSummary();
    this._renderInspector();
    this._renderCoordEditor();
    this._renderCellList();
    syncNavLinks(this.lang, this.sheet);

    if (persist) {
      try {
        localStorage.setItem("moons2.lang", this.lang);
      } catch {
        // Ignore storage failures.
      }
      this._syncUrl();
    }
  }

  _syncControlsFromState() {
    for (const btn of this.dom.projBtns) {
      btn.setAttribute("aria-pressed", btn.dataset.proj === this.projection ? "true" : "false");
    }
    for (const btn of this.dom.presetBtns) {
      btn.setAttribute(
        "aria-pressed",
        !this.isCustomGeometry && btn.dataset.preset === this.presetId ? "true" : "false"
      );
    }
    for (const btn of this.dom.modeBtns) {
      btn.setAttribute("aria-pressed", btn.dataset.mode === this.mode ? "true" : "false");
    }

    const showRadius =
      (this.mode === "cap" && this.region.type === "cap") ||
      (this.mode === "route" && this.region.type === "route");
    this.dom.capRadiusRow.hidden = !showRadius;
    if (showRadius) {
      const val = this.region.type === "route" ? this.region.corridorKm : this.region.radiusKm;
      const radiusLabel = document.querySelector('label[for="input-radius"]');
      if (radiusLabel) {
        radiusLabel.textContent =
          this.region.type === "route" ? this.t("param.corridorHalfWidth") : this.t("param.radius");
      }
      this.dom.inputRadius.value = String(val);
      this.dom.valRadius.textContent = `${val} km`;
    }

    this.dom.inspectLevelRow.hidden = this.mode !== "inspect";
    this.dom.inputInspectLevel.value = String(this.inspectLevel);
    this.dom.valInspectLevel.textContent = String(this.inspectLevel);
    this.dom.polygonActions.hidden = this.mode !== "polygon";

    this.dom.inputMaxCells.value = String(this.coverer.maxCells);
    this.dom.valMaxCells.textContent = String(this.coverer.maxCells);
    this.dom.inputMinLevel.value = String(this.coverer.minLevel);
    this.dom.valMinLevel.textContent = String(this.coverer.minLevel);
    this.dom.inputMaxLevel.value = String(this.coverer.maxLevel);
    this.dom.valMaxLevel.textContent = String(this.coverer.maxLevel);
    this.dom.toggleInterior.checked = this.coverer.interior;

    this.dom.layerHilbert.checked = this.layers.hilbert;
    this.dom.layerCube.checked = this.layers.cubeFaces;
    this.dom.layerCoast.checked = this.layers.coastlines;

    const [cLat, cLng] = this._currentRegionCenter();
    this.dom.hudCoords.textContent = `${cLat.toFixed(4)}°, ${cLng.toFixed(4)}°`;

    this._renderCoordEditor();
  }

  // M07 & M14: Validated numeric inputs for ALL 5 modes (including keyboard Probe and Polygon vertex entry).
  _renderCoordEditor() {
    const container = this.dom.coordEditor;
    const toolRow = this.dom.keyboardTool;
    container.innerHTML = "";
    toolRow.innerHTML = "";
    toolRow.hidden = true;

    const addField = (id, labelKey, value, min, max, onCommit = null) => {
      const wrap = document.createElement("div");
      wrap.className = "field-group";
      const label = document.createElement("label");
      label.setAttribute("for", id);
      label.textContent = this.t(labelKey);
      const input = document.createElement("input");
      input.id = id;
      input.type = "number";
      input.step = "0.01";
      input.min = String(min);
      input.max = String(max);
      input.value = Number(value).toFixed(4);
      input.className = "num-input";
      if (onCommit) {
        input.addEventListener("change", () => {
          const parsed = Number.parseFloat(input.value);
          if (!Number.isFinite(parsed)) {
            input.value = Number(value).toFixed(4);
            return;
          }
          const clamped = Math.max(min, Math.min(max, parsed));
          input.value = clamped.toFixed(4);
          onCommit(clamped, input);
        });
      }
      wrap.append(label, input);
      container.append(wrap);
      return input;
    };

    if (this.mode === "inspect") {
      const [cLat, cLng] = this.globe.probePoint
        ? [this.globe.probePoint.lat, this.globe.probePoint.lng]
        : this._currentRegionCenter();
      const latIn = addField("probe-lat", "field.probeLat", cLat, -90, 90);
      const lngIn = addField("probe-lng", "field.probeLng", cLng, -180, 180);
      const btn = document.createElement("button");
      btn.type = "button";
      btn.id = "btn-probe-coords";
      btn.className = "btn-secondary";
      btn.textContent = this.t("probe.run");
      btn.addEventListener("click", () => {
        const lat = Math.max(-90, Math.min(90, Number.parseFloat(latIn.value)));
        const lng = Math.max(-180, Math.min(180, Number.parseFloat(lngIn.value)));
        if (Number.isFinite(lat) && Number.isFinite(lng)) {
          latIn.value = lat.toFixed(4);
          lngIn.value = lng.toFixed(4);
          this._probePoint(lat, lng);
        }
      });
      toolRow.append(btn);
      toolRow.hidden = false;
      return;
    }

    if (this.region.type === "cap") {
      addField("coord-lat", "field.lat", this.region.lat, -90, 90, (v) => {
        this.region.lat = v;
        this._markCustomGeometry();
        this.globe.setRegion(this.region);
        this._recomputeCovering();
      });
      addField("coord-lng", "field.lng", this.region.lng, -180, 180, (v) => {
        this.region.lng = v;
        this._markCustomGeometry();
        this.globe.setRegion(this.region);
        this._recomputeCovering();
      });
    } else if (this.region.type === "rect") {
      addField("coord-sw-lat", "field.minLat", this.region.swLat, -90, 90, (v, el) => {
        if (v > this.region.neLat) {
          el.value = this.region.swLat.toFixed(4);
          this._setStatusNote("note.invalidBounds");
          return;
        }
        this.region.swLat = v;
        this._markCustomGeometry();
        this.globe.setRegion(this.region);
        this._recomputeCovering();
      });
      addField("coord-ne-lat", "field.maxLat", this.region.neLat, -90, 90, (v, el) => {
        if (v < this.region.swLat) {
          el.value = this.region.neLat.toFixed(4);
          this._setStatusNote("note.invalidBounds");
          return;
        }
        this.region.neLat = v;
        this._markCustomGeometry();
        this.globe.setRegion(this.region);
        this._recomputeCovering();
      });
      addField("coord-sw-lng", "field.startLng", this.region.swLng, -180, 180, (v) => {
        this.region.swLng = v;
        this._markCustomGeometry();
        this.globe.setRegion(this.region);
        this._recomputeCovering();
      });
      addField("coord-ne-lng", "field.endLng", this.region.neLng, -180, 180, (v) => {
        this.region.neLng = v;
        this._markCustomGeometry();
        this.globe.setRegion(this.region);
        this._recomputeCovering();
      });
    } else if (this.region.type === "route") {
      addField("coord-a-lat", "field.aLat", this.region.aLat, -90, 90, (v) => {
        this.region.aLat = v;
        this._markCustomGeometry();
        this.globe.setRegion(this.region);
        this._recomputeCovering();
      });
      addField("coord-a-lng", "field.aLng", this.region.aLng, -180, 180, (v) => {
        this.region.aLng = v;
        this._markCustomGeometry();
        this.globe.setRegion(this.region);
        this._recomputeCovering();
      });
      addField("coord-b-lat", "field.bLat", this.region.bLat, -90, 90, (v) => {
        this.region.bLat = v;
        this._markCustomGeometry();
        this.globe.setRegion(this.region);
        this._recomputeCovering();
      });
      addField("coord-b-lng", "field.bLng", this.region.bLng, -180, 180, (v) => {
        this.region.bLng = v;
        this._markCustomGeometry();
        this.globe.setRegion(this.region);
        this._recomputeCovering();
      });
    } else if (this.region.type === "polygon") {
      const [cLat, cLng] = this._currentRegionCenter();
      const vLat = addField("poly-v-lat", "field.vertexLat", cLat, -90, 90);
      const vLng = addField("poly-v-lng", "field.vertexLng", cLng, -180, 180);
      const btn = document.createElement("button");
      btn.type = "button";
      btn.id = "btn-poly-add-vertex";
      btn.className = "btn-secondary";
      btn.textContent = this.t("poly.addVertex");
      btn.addEventListener("click", () => {
        const lat = Math.max(-90, Math.min(90, Number.parseFloat(vLat.value)));
        const lng = Math.max(-180, Math.min(180, Number.parseFloat(vLng.value)));
        if (!Number.isFinite(lat) || !Number.isFinite(lng)) return;
        this._appendPolygonVertex(lat, lng);
      });
      toolRow.append(btn);
      toolRow.hidden = false;
    }
  }

  _appendPolygonVertex(lat, lng) {
    if (this.region.type !== "polygon") return;
    if (!this.region.rings.length) this.region.rings = [[]];
    if (this.region.rings.length > 1) {
      // Editing outer shell clears stale holes so nesting remains valid (M05)
      this.region.rings = [this.region.rings[0]];
    }
    this.region.rings[0].push([Number(lat.toFixed(4)), Number(wrapLng(lng).toFixed(4))]);
    this._markCustomGeometry();
    this.globe.setRegion(this.region);
    if (this.region.rings[0].length >= 3) {
      this._recomputeCovering();
    } else {
      this._enterEditingState("note.polyIncomplete");
    }
  }

  _enterEditingState(noteKey) {
    this.queryState = "editing";
    this.cells = [];
    this.lastResult = null;
    this.hoveredCellIdx = -1;
    this.selectedCellIdx = -1;
    this.globe.setCells([]);
    this._setStatusNote(noteKey);
    this._renderSummary();
    this._renderInspector();
    this._renderCellList();
  }

  _recomputeCovering() {
    if (!this.engine.isReady()) {
      this.queryState = this.engine.status === "error" ? "error" : this.engine.status === "loading" ? "loading" : "pending";
      this._clearCoveringStateOnly();
      return;
    }
    if (this.region.type === "polygon" && (!this.region.rings[0] || this.region.rings[0].length < 3)) {
      this._enterEditingState("note.polyIncomplete");
      return;
    }

    const t0 = performance.now();
    try {
      const res = this.engine.coverRegion(this.region, this.coverer);
      const elapsedMs = performance.now() - t0;
      if (res && res.ok) {
        this.queryState = "ok";
        this.cells = res.cells;
        this.lastResult = { ...res, elapsedMs };
        this.hoveredCellIdx = -1;
        this.selectedCellIdx = this.cells.length ? 0 : -1;
        this.globe.setCells(this.cells);
        this.globe.setSelectedCellIndex(this.selectedCellIdx);
        // M05: Clear previous query errors immediately upon valid success.
        if (
          this.statusNoteState &&
          (this.statusNoteState.key === "note.queryError" ||
            this.statusNoteState.key === "note.resourceLimit" ||
            this.statusNoteState.key === "note.polyIncomplete" ||
            this.statusNoteState.key === "note.invalidBounds")
        ) {
          this._setStatusNote(null);
        }
      } else {
        this.queryState = "error";
        this._clearCoveringStateOnly();
        if (res && res.errorCode === "ResourceLimit") {
          this._setStatusNote("note.resourceLimit");
        } else {
          this._setStatusNote("note.queryError", { msg: (res && res.error) || "failed" });
        }
        return;
      }
    } catch (err) {
      this.queryState = "error";
      this._clearCoveringStateOnly();
      this._setStatusNote("note.queryError", { msg: String(err && err.message ? err.message : err) });
      return;
    }
    this._renderSummary();
    this._renderInspector();
    this._renderCellList();
  }

  _clearCoveringStateOnly() {
    this.cells = [];
    this.lastResult = null;
    this.hoveredCellIdx = -1;
    this.selectedCellIdx = -1;
    this.globe.setCells([]);
    this._renderSummary();
    this._renderInspector();
    this._renderCellList();
  }

  // B08: Clear stale probe before calling engine; commit point + cell atomically on success.
  _probePoint(lat, lng) {
    this.probedCell = null;
    this.globe.setProbedCell(null);
    this.globe.setProbePoint(NaN, NaN);
    this._renderInspector();

    if (!this.engine.isReady()) {
      this._setStatusNote(this.engine.status === "error" ? "note.engineError" : "note.pending", {
        msg: this.engine.errorMessage,
      });
      return null;
    }
    try {
      const res = this.engine.inspectPoint(lat, lng, this.inspectLevel);
      if (res && res.ok && res.cell) {
        this.probedCell = res.cell;
        this.globe.setProbePoint(lat, lng);
        this.globe.setProbedCell(res.cell);
        this._setStatusNote("note.probed", {
          token: res.cell.token,
          face: res.cell.face,
          level: res.cell.level,
        });
        this._renderInspector();
        return res.cell;
      }
      this._setStatusNote("note.queryError", { msg: (res && res.error) || "inspect failed" });
      this._renderInspector();
      return null;
    } catch (err) {
      this._setStatusNote("note.queryError", { msg: String(err && err.message ? err.message : err) });
      this._renderInspector();
      return null;
    }
  }

  _onPointerLatLng(ll) {
    if (!ll) return;
    this.dom.hudCoords.textContent = `${ll[0].toFixed(4)}°, ${ll[1].toFixed(4)}°`;
  }

  _onHoverCell(idx) {
    this.hoveredCellIdx = idx;
    // B08: In Inspect mode, hovering cover cells must NOT overwrite the active probe inspector!
    if (this.mode !== "inspect") {
      this._renderInspector();
    }
  }

  // M04: Primary click action follows active mode; Shift+click selects a covered cell anytime.
  _onClickGlobe(lat, lng, hitIdx, mods = {}) {
    this.dom.hudCoords.textContent = `${lat.toFixed(4)}°, ${lng.toFixed(4)}°`;
    if (this.mode === "inspect") {
      this._probePoint(lat, lng);
      return;
    }
    if (mods.shiftKey && hitIdx >= 0) {
      this._selectCellByIndex(hitIdx, false);
      return;
    }
    if (this.mode === "cap" && this.region.type === "cap") {
      this.region.lat = Number(lat.toFixed(4));
      this.region.lng = Number(wrapLng(lng).toFixed(4));
      this._markCustomGeometry();
      this.globe.setRegion(this.region);
      this._renderCoordEditor();
      this._recomputeCovering();
      return;
    }
    if (this.mode === "polygon" && this.region.type === "polygon") {
      this._appendPolygonVertex(lat, lng);
      return;
    }
    if (hitIdx >= 0) {
      this._selectCellByIndex(hitIdx, false);
    }
  }

  _selectCellByIndex(idx, fly = false) {
    if (idx < 0 || idx >= this.cells.length) return;
    this.selectedCellIdx = idx;
    this.globe.setSelectedCellIndex(idx);
    const cell = this.cells[idx];
    if (fly && cell.center) {
      this.globe.flyTo(cell.center[0], cell.center[1], Math.max(this.globe.getActiveZoom(), 2.0));
    }
    this._setStatusNote("note.selected", { token: cell.token, face: cell.face, level: cell.level });
    this._renderInspector();
    // N03: Update aria-current in place instead of destroying focused list buttons!
    const btns = this.dom.cellList.querySelectorAll(".cell-list-btn");
    btns.forEach((b, i) => {
      if (i === idx) b.setAttribute("aria-current", "true");
      else b.removeAttribute("aria-current");
    });
  }

  // B08: In Inspect mode, strictly bind inspector & copy action to probedCell.
  _getActiveInspectedCell() {
    if (this.mode === "inspect") {
      return this.probedCell;
    }
    if (this.hoveredCellIdx >= 0 && this.cells[this.hoveredCellIdx]) {
      return this.cells[this.hoveredCellIdx];
    }
    if (this.selectedCellIdx >= 0 && this.cells[this.selectedCellIdx]) {
      return this.cells[this.selectedCellIdx];
    }
    return null;
  }

  // B05 & B06: Honest non-coerced summary metrics and explicit verification states.
  // Show a single em-dash placeholder in non-ok states instead of repeating state text across all 4 cells.
  _renderSummary() {
    const setUnavailable = () => {
      const dash = this.t("summary.unavailable");
      this.dom.statCells.textContent = dash;
      this.dom.statRatio.textContent = dash;
      this.dom.statArea.textContent = dash;
      this.dom.statVerified.textContent = dash;
      this.dom.statVerified.removeAttribute("data-verification-status");
      this.dom.statQueryTime.textContent = dash;
      this.dom.btnCopyTokens.disabled = true;
      this.dom.btnExportGeojson.disabled = true;
    };

    if (
      this.queryState === "loading" ||
      this.queryState === "pending" ||
      this.queryState === "editing" ||
      this.queryState === "error" ||
      !this.lastResult
    ) {
      setUnavailable();
      return;
    }

    const res = this.lastResult;
    const areaText = formatArea(res.totalAreaKm2, this.lang) || this.t("summary.unavailable");
    const ratioText =
      res.coverRatio !== null && Number.isFinite(res.coverRatio)
        ? `${res.coverRatio.toFixed(2)}×`
        : this.t("summary.unavailable");

    if (this.cells.length === 0) {
      this.dom.statCells.textContent = "0";
    } else {
      let minL = 30;
      let maxL = 0;
      for (const c of this.cells) {
        if (c.level < minL) minL = c.level;
        if (c.level > maxL) maxL = c.level;
      }
      const levelSpan = minL === maxL ? `L${minL}` : `L${minL}..L${maxL}`;
      this.dom.statCells.textContent = `${this.cells.length} (${levelSpan})`;
    }

    this.dom.statRatio.textContent = ratioText;
    this.dom.statArea.textContent = areaText;

    const v = res.verification;
    let verifyLabel = this.t("verify.unchecked");
    if (v.status === "proven_exterior") verifyLabel = this.t("verify.provenExterior");
    else if (v.status === "proven_interior") verifyLabel = this.t("verify.provenInterior");
    else if (v.status === "sampled_pass") verifyLabel = this.t("verify.sampledPass", { n: v.samplesChecked });
    else if (v.status === "failed") verifyLabel = this.t("verify.failed");

    this.dom.statVerified.textContent = verifyLabel;
    this.dom.statVerified.dataset.verificationStatus = v.status;
    this.dom.statQueryTime.textContent = `${res.elapsedMs.toFixed(2)} ms`;

    this.dom.btnCopyTokens.disabled = this.cells.length === 0;
    // B13: Gate covering GeoJSON export strictly on a validated engine GeoJSON FeatureCollection.
    this.dom.btnExportGeojson.disabled = !res.geojson;
  }

  _renderInspector() {
    const cell = this._getActiveInspectedCell();
    if (!cell) {
      this.dom.inspectorToken.textContent = this.t("inspector.none");
      this.dom.inspectorToken.disabled = true;
      this.dom.inspectorEmpty.hidden = false;
      if (this.engine.status === "loading") {
        this.dom.inspectorEmpty.textContent = this.t("inspector.loading");
      } else if (this.engine.status === "error") {
        this.dom.inspectorEmpty.textContent = this.t("inspector.error");
      } else if (!this.engine.isReady()) {
        this.dom.inspectorEmpty.textContent = this.t("inspector.pending");
      } else if (this.mode === "inspect") {
        this.dom.inspectorEmpty.textContent = this.t("inspector.probeHint");
      } else if (this.cells.length === 0) {
        this.dom.inspectorEmpty.textContent = this.t("inspector.noCells");
      } else {
        this.dom.inspectorEmpty.textContent = this.t("inspector.hoverHint");
      }
      this.dom.inspectorMeta.hidden = true;
      this.dom.inspectorBits.hidden = true;
      return;
    }

    this.dom.inspectorToken.textContent = cell.token;
    this.dom.inspectorToken.disabled = false;
    this.dom.inspectorEmpty.hidden = true;
    this.dom.inspectorMeta.hidden = false;
    this.dom.inspectorBits.hidden = false;

    this.dom.metaFace.textContent = `F${cell.face}`;
    this.dom.metaLevel.textContent = `L${cell.level}`;
    this.dom.metaArea.textContent = formatArea(cell.area_km2, this.lang) || this.t("summary.unavailable");

    const bits = cell.bits;
    this.dom.bitsFace.textContent = bits.face;
    this.dom.bitsHilbert.textContent = bits.hilbert;
    this.dom.bitFieldHilbert.hidden = bits.hilbert.length === 0;
    this.dom.bitsSentinel.textContent = bits.sentinel;
    this.dom.bitsZero.textContent =
      bits.zeros.length > 12 ? `${bits.zeros.slice(0, 8)}…(${bits.zeros.length})` : bits.zeros;
    this.dom.bitFieldZero.hidden = bits.zeros.length === 0;
  }

  _renderCellList() {
    const ul = this.dom.cellList;
    ul.innerHTML = "";
    if (!this.cells.length) {
      const li = document.createElement("li");
      li.className = "cell-list-empty";
      li.textContent = this.t("list.empty");
      ul.append(li);
      return;
    }
    this.cells.forEach((cell, idx) => {
      const li = document.createElement("li");
      const btn = document.createElement("button");
      btn.type = "button";
      btn.className = "cell-list-btn";
      if (idx === this.selectedCellIdx) btn.setAttribute("aria-current", "true");
      const left = document.createElement("span");
      left.textContent = cell.token;
      const right = document.createElement("span");
      right.textContent = `F${cell.face} L${cell.level}`;
      btn.append(left, right);
      btn.addEventListener("click", () => {
        this._selectCellByIndex(idx, true);
      });
      li.append(btn);
      ul.append(li);
    });
  }

  // #14: Normalize exported GeoJSON path kind to align with B14 UI copy without touching s2_api.mbt.
  _getNormalizedGeoJson() {
    if (!this.lastResult || !this.lastResult.geojson) return null;
    const fc = JSON.parse(JSON.stringify(this.lastResult.geojson));
    if (Array.isArray(fc.features)) {
      for (const feat of fc.features) {
        if (feat && feat.properties && feat.properties.kind === "hilbert_path") {
          feat.properties.kind = "s2_id_order_path";
        }
      }
    }
    return fc;
  }

  // B13 & M16: Export only validated engine FeatureCollection, named accurately for preset vs custom.
  _exportGeoJson() {
    const fc = this._getNormalizedGeoJson();
    if (!fc) return;
    const filename = this.isCustomGeometry
      ? `moons2-custom-${this.region.type}.geojson`
      : `moons2-${this.presetId}.geojson`;
    const blob = new Blob([JSON.stringify(fc, null, 2)], {
      type: "application/geo+json",
    });
    const url = URL.createObjectURL(blob);
    const a = document.createElement("a");
    a.href = url;
    a.download = filename;
    document.body.append(a);
    a.click();
    a.remove();
    URL.revokeObjectURL(url);
    this._setStatusNote("note.exported");
  }

  // #6: Never dump 64+ raw tokens into the status line on clipboard failure.
  async _copyText(text, successKey) {
    try {
      await navigator.clipboard.writeText(text);
      this._setStatusNote(successKey);
    } catch {
      this._setStatusNote("note.copyFailed");
    }
  }

  // #4 & M16: Serialize both preset and custom region geometry into URL so reload restores exact state.
  _syncUrl() {
    try {
      const params = new URLSearchParams();
      if (!this.isCustomGeometry) {
        params.set("preset", this.presetId);
      } else {
        params.set("custom", "1");
        params.set("mode", this.mode);
        if (this.region.type === "cap") {
          params.set("lat", String(Number(this.region.lat.toFixed(4))));
          params.set("lng", String(Number(this.region.lng.toFixed(4))));
          params.set("radiusKm", String(this.region.radiusKm));
        } else if (this.region.type === "rect") {
          params.set("swLat", String(Number(this.region.swLat.toFixed(4))));
          params.set("swLng", String(Number(this.region.swLng.toFixed(4))));
          params.set("neLat", String(Number(this.region.neLat.toFixed(4))));
          params.set("neLng", String(Number(this.region.neLng.toFixed(4))));
        } else if (this.region.type === "route") {
          params.set("aLat", String(Number(this.region.aLat.toFixed(4))));
          params.set("aLng", String(Number(this.region.aLng.toFixed(4))));
          params.set("bLat", String(Number(this.region.bLat.toFixed(4))));
          params.set("bLng", String(Number(this.region.bLng.toFixed(4))));
          params.set("corridorKm", String(this.region.corridorKm));
        } else if (this.region.type === "polygon") {
          const roundRings = (digits) =>
            JSON.stringify(
              this.region.rings.map((ring) =>
                ring.map(([la, ln]) => [Number(la.toFixed(digits)), Number(ln.toFixed(digits))])
              )
            );
          let serialized = roundRings(4);
          if (serialized.length > 3500) serialized = roundRings(3);
          if (serialized.length <= 3500) {
            params.set("rings", serialized);
          } else {
            // Do not emit an incomplete custom=1&mode=polygon URL that cannot round-trip.
            params.delete("custom");
            params.delete("mode");
            params.set("preset", this.presetId);
          }
        }
      }
      params.set("proj", this.projection);
      params.set("sheet", this.sheet);
      params.set("lang", this.lang);
      params.set("maxCells", String(this.coverer.maxCells));
      params.set("minLevel", String(this.coverer.minLevel));
      params.set("maxLevel", String(this.coverer.maxLevel));
      if (this.coverer.interior) params.set("interior", "1");
      if (this.mode === "inspect") params.set("inspectLevel", String(this.inspectLevel));
      history.replaceState(null, "", `?${params.toString()}`);
    } catch {
      // Ignore history restrictions under file://
    }
  }

  _exposeHandle() {
    window.__MOONS2_STUDIO__ = {
      getState: () => ({
        engineStatus: this.engine.status,
        engineVersion: this.engine.version,
        queryState: this.queryState,
        presetId: this.isCustomGeometry ? null : this.presetId,
        isCustomGeometry: this.isCustomGeometry,
        projection: this.projection,
        sheet: this.sheet,
        lang: this.lang,
        mode: this.mode,
        cellCount: this.cells.length,
        verification: this.lastResult ? this.lastResult.verification : null,
        coverRatio: this.lastResult ? this.lastResult.coverRatio : null,
        totalAreaKm2: this.lastResult ? this.lastResult.totalAreaKm2 : null,
        coverer: { ...this.coverer },
        region: cloneRegion(this.region),
      }),
      getGlobeMetrics: () => this.globe.getDebugMetrics(),
      getIndexDemo: () => this.indexDemo ? structuredClone(this.indexDemo) : null,
      latLngToScreen: (lat, lng) => this.globe.latLngToScreen(lat, lng),
      pickCellAt: (lat, lng) => this.globe.pickCellAt(lat, lng),
      getInspectedCell: () => this._getActiveInspectedCell(),
      getGeoJson: () => this._getNormalizedGeoJson(),
      probePoint: (lat, lng, level) => {
        if (Number.isFinite(level)) {
          this.inspectLevel = Math.max(0, Math.min(30, level));
          this.dom.inputInspectLevel.value = String(this.inspectLevel);
          this.dom.valInspectLevel.textContent = String(this.inspectLevel);
        }
        return this._probePoint(lat, lng);
      },
      selectPreset: (id) => this.selectPreset(id),
      setMode: (m) => this._setMode(m),
      setProjection: (proj) => {
        this.projection = proj === "2d" ? "2d" : "3d";
        this.globe.setProjection(this.projection);
        this._updateCanvasAria();
        this._syncControlsFromState();
      },
      setSheet: (s) => this._applySheet(s, false),
      setLang: (l) => this._applyLanguage(l, false),
      setLayers: (layers) => {
        Object.assign(this.layers, layers);
        this.globe.setLayers(this.layers);
        this._syncControlsFromState();
      },
      reconnectEngine: () => this._initEngine(),
      dispose: () => this.globe.dispose(),
    };
  }
}

window.addEventListener("DOMContentLoaded", () => {
  new MoonS2Studio();
});
