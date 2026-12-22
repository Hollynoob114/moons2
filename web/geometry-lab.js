// MoonS2 M3 Spherical Geometry Lab
// Live spherical polygon intersection (M3b: polygon_boolean) and geodesic polyline
// measurement, interpolation, projection, and clipping (M3a: polyline_query).
// All geometric computations run directly in the MoonBit WASM-GC / JS engine.

import { MoonS2Client } from "./shared/engine-client.js";
import { WORLD_COASTLINE_FEATURES } from "./world_coastlines.js";
import {
  readInitialLang,
  readInitialSheet,
  persistLang,
  syncNavLinks,
  bindSheetButtons,
} from "./shared/site-shell.js";

const DEG = Math.PI / 180;
const RAD = 180 / Math.PI;
const EARTH_RADIUS_KM = 6371.01;
const EARTH_AREA_KM2_PER_SR = EARTH_RADIUS_KM * EARTH_RADIUS_KM;
const SHAPE_QUERY_MAX_SHAPES = 256;
const SHAPE_QUERY_MAX_COORDS = 8192;

function escapeHtml(value) {
  return String(value ?? "")
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;")
    .replace(/'/g, "&#39;");
}

// --- Spherical projection & camera helpers (no boolean/clipping logic) ---
function lngLatToXyz(lngDeg, latDeg) {
  const lat = latDeg * DEG;
  const lng = lngDeg * DEG;
  const cosLat = Math.cos(lat);
  return [cosLat * Math.cos(lng), cosLat * Math.sin(lng), Math.sin(lat)];
}

function xyzToLngLat(v) {
  const lat = Math.atan2(v[2], Math.hypot(v[0], v[1])) * RAD;
  const lng = Math.atan2(v[1], v[0]) * RAD;
  return [lng, lat];
}

function normalize3(v) {
  const len = Math.hypot(v[0], v[1], v[2]) || 1;
  return [v[0] / len, v[1] / len, v[2] / len];
}

function dot3(a, b) {
  return a[0] * b[0] + a[1] * b[1] + a[2] * b[2];
}

function cross3(a, b) {
  return [
    a[1] * b[2] - a[2] * b[1],
    a[2] * b[0] - a[0] * b[2],
    a[0] * b[1] - a[1] * b[0],
  ];
}

function wrapLng(lng) {
  let x = (((lng + 180) % 360) + 360) % 360 - 180;
  if (x === -180 && lng > 0) x = 180;
  return x;
}

function unwrapNear(lng, centerLng) {
  let d = lng - centerLng;
  while (d > 180) d -= 360;
  while (d < -180) d += 360;
  return centerLng + d;
}

// Rigid SO(3) rotation around unit axis u by angle rad (Rodrigues formula).
function rotateAxis(v, u, rad) {
  const c = Math.cos(rad);
  const s = Math.sin(rad);
  const k = dot3(u, v) * (1 - c);
  const cr = cross3(u, v);
  return normalize3([
    v[0] * c + cr[0] * s + u[0] * k,
    v[1] * c + cr[1] * s + u[1] * k,
    v[2] * c + cr[2] * s + u[2] * k,
  ]);
}

// Continuous orthonormal camera frame (no gimbal jump across lat = ±88° / poles).
function makeCameraBasis(lngDeg, latDeg) {
  const f = lngLatToXyz(lngDeg, latDeg);
  const worldUp = Math.abs(latDeg) >= 89.99 ? [0, 1, 0] : [0, 0, 1];
  let r = cross3(worldUp, f);
  const rLen = Math.hypot(r[0], r[1], r[2]);
  r = rLen < 1e-8 ? [1, 0, 0] : [r[0] / rLen, r[1] / rLen, r[2] / rLen];
  const u = normalize3(cross3(f, r));
  return { r, u, f };
}

function orbitCameraBasis(basis, yawRad, pitchRad) {
  let { r, u, f } = basis;
  if (Math.abs(yawRad) > 1e-12) {
    f = rotateAxis(f, u, yawRad);
    r = rotateAxis(r, u, yawRad);
  }
  if (Math.abs(pitchRad) > 1e-12) {
    f = rotateAxis(f, r, pitchRad);
    u = rotateAxis(u, r, pitchRad);
  }
  // Gram-Schmidt re-orthonormalization preserves exact rigidity over arbitrary drags
  f = normalize3(f);
  r = normalize3(cross3(u, f));
  u = normalize3(cross3(f, r));
  return { r, u, f };
}

// Rigidly shifts a polygon (array of closed [lng, lat] rings) on the unit sphere,
// preserving exact spherical area, arc lengths, and hole nesting across poles & ±180°.
function rigidShiftPolygon(rings, dLngDeg, dLatDeg, anchorLngDeg) {
  if (Math.abs(dLngDeg) < 1e-9 && Math.abs(dLatDeg) < 1e-9) {
    return rings.map(r => r.map(pt => [pt[0], pt[1]]));
  }
  const anchorRad = anchorLngDeg * DEG;
  const tiltAxis = [-Math.sin(anchorRad), Math.cos(anchorRad), 0];
  const tiltRad = -dLatDeg * DEG; // positive dLat tilts northward along anchorLng
  const yawRad = dLngDeg * DEG;
  const zAxis = [0, 0, 1];

  return rings.map(ring => {
    const out = [];
    const n = ring.length;
    const isClosed = n >= 2 && ring[0][0] === ring[n - 1][0] && ring[0][1] === ring[n - 1][1];
    const limit = isClosed ? n - 1 : n;
    for (let i = 0; i < limit; i++) {
      let v = lngLatToXyz(ring[i][0], ring[i][1]);
      if (Math.abs(tiltRad) > 1e-12) v = rotateAxis(v, tiltAxis, tiltRad);
      if (Math.abs(yawRad) > 1e-12) v = rotateAxis(v, zAxis, yawRad);
      const [lng, lat] = xyzToLngLat(v);
      out.push([Number(lng.toFixed(9)), Number(lat.toFixed(9))]);
    }
    if (isClosed && out.length > 0) {
      out.push([out[0][0], out[0][1]]);
    }
    return out;
  });
}

function slerpSafe(a, b, t) {
  const d = Math.max(-1, Math.min(1, dot3(a, b)));
  if (d <= -1 + 1e-9) return null;
  const omega = Math.acos(d);
  if (omega < 1e-5) {
    return normalize3([
      a[0] + (b[0] - a[0]) * t,
      a[1] + (b[1] - a[1]) * t,
      a[2] + (b[2] - a[2]) * t,
    ]);
  }
  const sinO = Math.sin(omega);
  const w0 = Math.sin((1 - t) * omega) / sinO;
  const w1 = Math.sin(t * omega) / sinO;
  return [
    a[0] * w0 + b[0] * w1,
    a[1] * w0 + b[1] * w1,
    a[2] * w0 + b[2] * w1,
  ];
}

function subdivideRingXyz(ringLngLat, maxStepDeg = 2.0) {
  if (!ringLngLat || ringLngLat.length < 2) return [];
  const pts = ringLngLat.map(([lng, lat]) => lngLatToXyz(lng, lat));
  const out = [];
  for (let i = 0; i < pts.length - 1; i++) {
    const a = pts[i];
    const b = pts[i + 1];
    const angleDeg = Math.acos(Math.max(-1, Math.min(1, dot3(a, b)))) * RAD;
    const steps = Math.max(1, Math.ceil(angleDeg / maxStepDeg));
    for (let s = 0; s < steps; s++) {
      const p = s === 0 ? a : slerpSafe(a, b, s / steps);
      if (p) out.push(p);
    }
  }
  return out;
}

function subdivideLineXyz(coordsLngLat, maxStepDeg = 1.5) {
  if (!coordsLngLat || coordsLngLat.length < 2) return [];
  const pts = coordsLngLat.map(([lng, lat]) => lngLatToXyz(lng, lat));
  const out = [];
  for (let i = 0; i < pts.length - 1; i++) {
    const a = pts[i];
    const b = pts[i + 1];
    const angleDeg = Math.acos(Math.max(-1, Math.min(1, dot3(a, b)))) * RAD;
    const steps = Math.max(1, Math.ceil(angleDeg / maxStepDeg));
    for (let s = 0; s < steps; s++) {
      const p = s === 0 ? a : slerpSafe(a, b, s / steps);
      if (p) out.push(p);
    }
  }
  out.push(pts[pts.length - 1]);
  return out;
}

// --- Presets (verified against official MoonS2 bridge tests & M3_API_DRAFT.md) ---
const box = (w, e, s, n) => [[w, s], [e, s], [e, n], [w, n], [w, s]];
const polarCap = lat => [[-135, lat], [-45, lat], [45, lat], [135, lat], [-135, lat]];

const BOOL_PRESETS = {
  swath_seam: {
    id: "swath_seam",
    a: [box(177, -177, -12, 12)],
    b: [box(172, -172, -9, 9), box(179, -179, -3, 3)],
    camera: { lng: 180, lat: 2, zoom: 2.65 },
    centerLng: 180,
    bounds2d: { halfLng: 22, halfLat: 18, centerLat: 0 },
    probes: [
      { labelEn: "[178°, 0°] (East)", labelZh: "[178°, 0°] 东侧", coord: [178, 0] },
      { labelEn: "[-178°, 0°] (West)", labelZh: "[-178°, 0°] 西侧", coord: [-178, 0] },
      { labelEn: "[180°, 0°] (Hole)", labelZh: "[180°, 0°] 孔内", coord: [180, 0] },
    ],
  },
  polar_annulus: {
    id: "polar_annulus",
    a: [polarCap(70), polarCap(84)],
    b: [polarCap(75)],
    camera: { lng: 15, lat: 86, zoom: 2.35 },
    centerLng: 0,
    polar2d: true,
    bounds2d: { halfLng: 180, halfLat: 30, centerLat: 76 },
    probes: [
      { labelEn: "[45°, 80°] (Ring)", labelZh: "[45°, 80°] 环带内", coord: [45, 80] },
      { labelEn: "[0°, 89°] (Pole hole)", labelZh: "[0°, 89°] 极点孔", coord: [0, 89] },
      { labelEn: "[0°, 66°] (Outside)", labelZh: "[0°, 66°] 环外", coord: [0, 66] },
    ],
  },
  hole_split: {
    id: "hole_split",
    a: [box(-10, 10, -10, 10), box(-2, 2, -2, 2)],
    b: [box(-8, 8, -1.5, 1.5)],
    camera: { lng: 0, lat: 1, zoom: 3.1 },
    centerLng: 0,
    bounds2d: { halfLng: 16, halfLat: 14, centerLat: 0 },
    probes: [
      { labelEn: "[-5°, 0°] (West part)", labelZh: "[-5°, 0°] 西片", coord: [-5, 0] },
      { labelEn: "[5°, 0°] (East part)", labelZh: "[5°, 0°] 东片", coord: [5, 0] },
      { labelEn: "[0°, 0°] (Hole)", labelZh: "[0°, 0°] 孔洞", coord: [0, 0] },
    ],
  },
  edge_contact: {
    id: "edge_contact",
    a: [box(-10, 10, -10, 10), box(-2, 2, -2, 2)],
    b: [box(10, 18, -4, 4)],
    camera: { lng: 4, lat: 1, zoom: 2.7 },
    centerLng: 4,
    bounds2d: { halfLng: 20, halfLat: 14, centerLat: 0 },
    probes: [
      { labelEn: "[10°, 0°] (Shared edge)", labelZh: "[10°, 0°] 共边", coord: [10, 0] },
      { labelEn: "[5°, 0°] (Only A)", labelZh: "[5°, 0°] 仅在 A", coord: [5, 0] },
      { labelEn: "[14°, 0°] (Only B)", labelZh: "[14°, 0°] 仅在 B", coord: [14, 0] },
    ],
  },
};

const POLY_PRESETS = {
  antimeridian_hole: {
    id: "antimeridian_hole",
    coordinates: [[174, 0], [179, 0], [-179, 0], [-174, 0]],
    basePoint: [180, 1],
    clipPolygon: [box(176, -176, -4, 4), box(179, -179, -1, 1)],
    camera: { lng: 180, lat: 1, zoom: 4.1 },
    centerLng: 180,
    bounds2d: { halfLng: 10, halfLat: 7, centerLat: 0 },
  },
  boundary_edge: {
    id: "boundary_edge",
    // Equatorial great-circle track strictly collinear with the southern edge (lat = 0°) of the clip box.
    coordinates: [[-6, 0], [0, 0], [6, 0]],
    basePoint: [0, -2.2],
    clipPolygon: [box(-4, 4, 0, 6)],
    camera: { lng: 0, lat: 2.5, zoom: 3.9 },
    centerLng: 0,
    bounds2d: { halfLng: 10, halfLat: 8, centerLat: 2 },
  },
  east_china: {
    id: "east_china",
    coordinates: [[121.47, 31.23], [127.68, 26.21], [135.50, 34.69], [139.69, 35.68]],
    basePoint: [130.5, 33.0],
    clipPolygon: [
      [[123.5, 24.5], [137.5, 24.5], [137.5, 36.0], [123.5, 36.0], [123.5, 24.5]],
      [[128.8, 28.0], [133.2, 28.0], [133.2, 32.0], [128.8, 32.0], [128.8, 28.0]],
    ],
    camera: { lng: 130.5, lat: 30.5, zoom: 3.4 },
    centerLng: 130.5,
    bounds2d: { halfLng: 14, halfLat: 10, centerLat: 30.5 },
  },
};

// --- Bilingual strings ---
const STRINGS = {
  en: {
    "nav.home": "Overview",
    "nav.studio": "Studio",
    "nav.indexLab": "Index Lab",
    "nav.geometry": "Geometry",
    "nav.benchmarks": "Benchmarks",
    "sheet.observatory": "Observatory",
    "sheet.cyanotype": "Cyanotype",
    "sheet.parchment": "Parchment",
    "geom.title": "M3 Spherical Geometry Lab",
    "geom.lead": "Live spherical polygon intersection (M3b) and geodesic polyline measurement, projection, and clipping (M3a) executed directly by the MoonBit engine.",
    "tab.intersection": "Polygon Intersection (M3b)",
    "tab.polyline": "Polyline Query & Clip (M3a)",
    "view.3d": "3D Globe",
    "view.2dCentered": "2D Seam-Centered",
    "view.2dGeojson": "2D GeoJSON (±180°)",
    "view.reset": "Reset view",
    "bool.stageTitle": "Spherical Boolean Stage",
    "bool.preset.swath": "±180° Holed Swath",
    "bool.preset.polar": "North Pole Annulus",
    "bool.preset.split": "Hole Split (2 Parts)",
    "bool.preset.contact": "Edge Contact (Empty)",
    "bool.layerA": "Polygon A",
    "bool.layerB": "Polygon B",
    "bool.layerRes": "Intersection (A ∩ B)",
    "bool.sideTitle": "Operation & Rigid Sphere Shift",
    "bool.opLabel": "Boolean operation",
    "bool.op.intersection": "A ∩ B",
    "bool.op.union": "A ∪ B (M3c)",
    "bool.op.difference": "A \\ B (M3c)",
    "bool.op.symdiff": "A △ B (M3c)",
    "bool.shiftLng": "Rotate B Δlng",
    "bool.shiftLat": "Tilt B Δlat",
    "bool.swap": "Swap A ↔ B",
    "bool.reset": "Reset Shift",
    "bool.export": "Export GeoJSON",
    "bool.areaA": "Area A",
    "bool.areaB": "Area B",
    "bool.areaRes": "A ∩ B Area",
    "bool.deltaA": "Delta A (sr)",
    "bool.ratioA": "Retained of A",
    "bool.elapsed": "Engine Time",
    "bool.probeTitle": "Verify point via exported GeoJSON (live shape_query)",
    "bool.jsonTitle": "Raw polygon_boolean JSON response",
    "bool.desc.swath_seam": "Official M3b antimeridian fixture: a ±180° swath A intersected with a wider holed corridor B. On S² it yields 1 holed component; in planar GeoJSON it splits across ±180° into a 2-part MultiPolygon.",
    "bool.desc.polar_annulus": "North-pole holed annulus A (4-vertex great-circle rings near 70°N outer / 84°N polar hole) intersected with a 75°N great-circle cap B. Tilt B Δlat rigidly rotates B across the pole while conserving exact spherical area.",
    "bool.desc.hole_split": "A holed square A sliced across its interior cavity by band B, splitting a single shell into 2 disjoint spherical polygon components.",
    "bool.desc.edge_contact": "A and B touch strictly along the shared meridian at 10°E with zero interior overlap. MoonS2 returns an exact empty intersection (area_sr = 0, geometry = null). Slide Rotate B Δlng negative to overlap.",
    "poly.stageTitle": "Geodesic Polyline & Clip Stage",
    "poly.preset.seam": "±180° Holed Corridor",
    "poly.preset.boundary": "Boundary Edge (Closed vs Open)",
    "poly.preset.eastChina": "East China Holed Airspace",
    "poly.legendBase": "Source polyline",
    "poly.legendClips": "Clipped inside",
    "poly.legendFence": "Clip polygon",
    "poly.legendProbe": "Probe & Foot",
    "poly.sideTitle": "Measurement, Projection & Clipping",
    "poly.interpLabel": "Fraction along geodesic (t)",
    "poly.probeLng": "Probe Δlng",
    "poly.probeLat": "Probe Δlat",
    "poly.boundaryLabel": "Clip boundary semantics",
    "poly.boundaryClosed": "Closed (include edge)",
    "poly.boundaryOpen": "Open (strict interior)",
    "poly.lengthKm": "Total Length",
    "poly.interpCoord": "Interpolated",
    "poly.nearestDist": "Nearest Dist",
    "poly.nearestCoord": "Foot Point",
    "poly.nearestParam": "edge / t_line",
    "poly.clipCount": "Clip Segments",
    "poly.colRange": "Endpoints ([lng, lat])",
    "poly.jsonTitle": "Raw polyline_query JSON response",
    "poly.desc.antimeridian_hole": "Official M3a fixture from M3_API_DRAFT.md: a 12° equatorial track crossing ±180° clipped against a holed antimeridian corridor, leaving two 3° segments (333.59 km each) and projecting [180°, 1°] to [180°, 0°].",
    "poly.desc.boundary_edge": "An equatorial great-circle track running strictly collinearly along the south edge (0° lat) of a spherical box. Toggle Closed vs Open boundary semantics to see whether the shared boundary segment is retained or excluded.",
    "poly.desc.east_china": "Multi-leg geodesic route from Shanghai through Okinawa and Osaka to Tokyo, clipped against a holed East China airspace zone. Drag sliders or click the 2D chart to inspect live nearest-point projection.",
    "footer.copy": "MoonS2 · Pure MoonBit spherical geometry & spatial indexing (Apache-2.0)",
    "engine.loading": "Loading…",
    "engine.wasm": "WASM-GC · Live",
    "engine.js": "JS Fallback · Live",
    "engine.legacy": "Legacy Engine (No M3)",
    "engine.error": "Engine unavailable",
    "stage.hint3d": "Drag or Arrow keys to rotate · Scroll/+/- to zoom · R to reset",
    "stage.hint2d": "2D seam-centered chart · Scroll to zoom",
    "stage.hintPolar2d": "North Pole azimuthal equidistant chart (90°N center) · Scroll to zoom",
    "stage.hintGeojson": "Standard [-180°, +180°] full-width GeoJSON chart (A/B hidden; use 2D Seam-Centered to zoom)",
    "stage.hintPoly2d": "Click chart or Arrow keys to place probe · Scroll to zoom",
    "topo.spherical": "Spherical topology (polygons)",
    "topo.geojson": "Chart export (geojson)",
    "topo.empty": "Empty intersection (0 components, geometry: null)",
    "topo.swapped": "Inputs swapped (B ∩ A) — area invariant verified.",
    "op.unsupportedTitle": "Engine returned error_code: UnsupportedOperation",
    "op.unsupportedBody": "M3b currently ships exact spherical intersection only. Union, difference, and symmetric difference are planned for M3c; no stale geometry is displayed.",
    "op.backToIntersection": "Switch back to Intersection (A ∩ B)",
    "probe.inside": "INSIDE A ∩ B",
    "probe.outside": "OUTSIDE A ∩ B",
    "probe.empty": "OUTSIDE (A ∩ B is empty)",
    "probe.unavailable": "Unavailable under current operation",
    "probe.limit": "ResourceLimit: exported GeoJSON exceeds shape_query cap (256 shapes / 8,192 coords)",
    "badge.layerHidden": "Layer hidden",
    "poly.noClips": "No segments inside clip polygon under current boundary rule.",
    "err.noBoolExport": "Loaded engine does not export polygon_boolean (M3b requires updated MoonS2 engine artifacts).",
    "err.noPolyExport": "Loaded engine does not export polyline_query (M3a requires updated MoonS2 engine artifacts).",
  },
  zh: {
    "nav.home": "概览",
    "nav.studio": "工作台",
    "nav.indexLab": "索引实验室",
    "nav.geometry": "几何运算",
    "nav.benchmarks": "性能基准",
    "sheet.observatory": "观测夜",
    "sheet.cyanotype": "青蓝图",
    "sheet.parchment": "羊皮卷",
    "geom.title": "M3 球面几何运算实验室",
    "geom.lead": "直接调用纯 MoonBit 引擎运行 M3b 球面多边形交集与 M3a 球面折线测距、插值、投影及带孔裁剪。",
    "tab.intersection": "球面多边形交集 (M3b)",
    "tab.polyline": "折线投影与裁剪 (M3a)",
    "view.3d": "3D 球面",
    "view.2dCentered": "2D 跨日界线展开",
    "view.2dGeojson": "2D GeoJSON (±180° 切缝)",
    "view.reset": "复位视角",
    "bool.stageTitle": "球面布尔运算画布",
    "bool.preset.swath": "±180° 带孔观测带",
    "bool.preset.polar": "北极同心环带",
    "bool.preset.split": "带孔分裂（双片）",
    "bool.preset.contact": "共边接触（空交集）",
    "bool.layerA": "多边形 A",
    "bool.layerB": "多边形 B",
    "bool.layerRes": "交集结果 (A ∩ B)",
    "bool.sideTitle": "运算控制与球面刚体平移",
    "bool.opLabel": "布尔运算类型",
    "bool.op.intersection": "交集 A ∩ B",
    "bool.op.union": "并集 A ∪ B (M3c)",
    "bool.op.difference": "差集 A \\ B (M3c)",
    "bool.op.symdiff": "对称差 A △ B (M3c)",
    "bool.shiftLng": "刚体旋转 B Δlng",
    "bool.shiftLat": "刚体倾转 B Δlat",
    "bool.swap": "互换 A ↔ B",
    "bool.reset": "重置偏移",
    "bool.export": "导出 GeoJSON",
    "bool.areaA": "A 面积",
    "bool.areaB": "B 面积",
    "bool.areaRes": "A ∩ B 面积",
    "bool.deltaA": "相对 A 变化 (sr)",
    "bool.ratioA": "A 保留占比",
    "bool.elapsed": "引擎耗时",
    "bool.probeTitle": "验证点位命中（基于导出 GeoJSON 实时 shape_query）",
    "bool.jsonTitle": "原始 polygon_boolean JSON 返回",
    "bool.desc.swath_seam": "M3b 官方跨日界线样例：±180° 观测带 A 与更宽的带孔走廊 B 求交。球面拓扑为 1 个带孔连通区域，展开为平面 GeoJSON 时自动沿 ±180° 切为 2 片 MultiPolygon。",
    "bool.desc.polar_annulus": "由 4 顶点大圆边围成的北极带孔环带 A（外环近 70°N / 极孔近 84°N）与 75°N 大圆球冠 B 求交。拖动 Δlat 可在球面上刚体倾转 B 越过北极点，同时严格保持 B 球面面积恒定。",
    "bool.desc.hole_split": "带孔矩形 A 被条带 B 横穿孔洞劈开，单个外环精确分裂为 2 个互不相连的球面多边形组件。",
    "bool.desc.edge_contact": "A 与 B 仅在 10°E 共享一段大圆边界、内部无重叠。引擎严格返回空交集（area_sr = 0，geometry = null）；将 Δlng 往负方向拖动即可实时重叠。",
    "poly.stageTitle": "球面大圆折线与裁剪画布",
    "poly.preset.seam": "±180° 带孔豁口航线",
    "poly.preset.boundary": "沿边界共线（闭/开对比）",
    "poly.preset.eastChina": "东海带孔空域航线",
    "poly.legendBase": "原始折线",
    "poly.legendClips": "裁剪保留段",
    "poly.legendFence": "裁剪多边形",
    "poly.legendProbe": "探针与垂足",
    "poly.sideTitle": "测距、里程插值、投影与裁剪",
    "poly.interpLabel": "沿大圆折线里程比例 (t)",
    "poly.probeLng": "探针偏移 Δlng",
    "poly.probeLat": "探针偏移 Δlat",
    "poly.boundaryLabel": "裁剪边界语义",
    "poly.boundaryClosed": "闭边界（保留共边段）",
    "poly.boundaryOpen": "开边界（仅严格内部）",
    "poly.lengthKm": "折线总长",
    "poly.interpCoord": "插值坐标",
    "poly.nearestDist": "最近距离",
    "poly.nearestCoord": "投影垂足",
    "poly.nearestParam": "边号 / t_line",
    "poly.clipCount": "裁剪段数",
    "poly.colRange": "起止坐标 ([lng, lat])",
    "poly.jsonTitle": "原始 polyline_query JSON 返回",
    "poly.desc.antimeridian_hole": "M3_API_DRAFT.md 官方样例：横跨 ±180° 的 12° 赤道折线经带孔日界线走廊裁剪，保留东西各 3°（333.59 km）两段，并将 [180°, 1°] 精准投影到 [180°, 0°]。",
    "poly.desc.boundary_edge": "沿赤道大圆（0° 纬线）与球面矩形南边界严格共线延伸的折线。切换「闭边界 / 开边界」可直观对比共享边界段是否被裁剪保留。",
    "poly.desc.east_china": "上海 → 冲绳 → 大阪 → 东京大圆折线穿越东海带禁飞孔空域。可拖动滑块或在 2D 视图点击地图实时移动投影探针。",
    "footer.copy": "MoonS2 · 纯 MoonBit 球面几何与空间索引库 (Apache-2.0)",
    "engine.loading": "加载中…",
    "engine.wasm": "WASM-GC · 实时运行",
    "engine.js": "JS 回退 · 实时运行",
    "engine.legacy": "旧版引擎（无 M3 接口）",
    "engine.error": "引擎不可用",
    "stage.hint3d": "拖拽或方向键旋转 · 滚轮/+/- 缩放 · R 复位",
    "stage.hint2d": "2D 跨日界线展开 · 滚轮缩放",
    "stage.hintPolar2d": "北极方位角等距展开（90°N 为圆心）· 滚轮缩放",
    "stage.hintGeojson": "标准 [-180°, +180°] 全幅 GeoJSON 视图（仅显示导出切缝；放大请切至 2D 跨日界线展开）",
    "stage.hintPoly2d": "点击地图或方向键移动探针 · 滚轮缩放",
    "topo.spherical": "球面拓扑 (polygons)",
    "topo.geojson": "地图导出 (geojson)",
    "topo.empty": "空交集（0 个连通区域，geometry: null）",
    "topo.swapped": "当前已互换输入（B ∩ A），交集面积严格守恒。",
    "op.unsupportedTitle": "引擎返回错误码：UnsupportedOperation",
    "op.unsupportedBody": "M3b 当前仅上线球面多边形交集（intersection）。并集、差集与对称差规划于 M3c，当前不残留历史图形。",
    "op.backToIntersection": "切回交集 (A ∩ B)",
    "probe.inside": "命中交集内部 (INSIDE)",
    "probe.outside": "位于交集外部 (OUTSIDE)",
    "probe.empty": "未命中（A ∩ B 为空集）",
    "probe.unavailable": "当前运算不可用",
    "probe.limit": "超出 shape_query 规模上限（最多 256 形状 / 8,192 坐标）",
    "badge.layerHidden": "图层已隐藏",
    "poly.noClips": "当前边界规则下，裁剪多边形内无保留折线段。",
    "err.noBoolExport": "当前引擎未导出 polygon_boolean（请更新 M3b 引擎产物）。",
    "err.noPolyExport": "当前引擎未导出 polyline_query（请更新 M3a 引擎产物）。",
  },
};

function t(lang, key) {
  return (STRINGS[lang] && STRINGS[lang][key]) || STRINGS.en[key] || key;
}

function withAlpha(color, alpha) {
  if (!color) return `rgba(128, 128, 128, ${alpha})`;
  const c = color.trim();
  if (c.startsWith("oklch(") || c.startsWith("rgb(") || c.startsWith("hsl(")) {
    const inner = c.slice(c.indexOf("(") + 1, -1).trim();
    const fn = c.slice(0, c.indexOf("("));
    const slashIdx = inner.indexOf("/");
    const base = slashIdx >= 0 ? inner.slice(0, slashIdx).trim() : inner;
    return `${fn}(${base} / ${alpha})`;
  }
  if (c.startsWith("#") && c.length === 7) {
    const r = parseInt(c.slice(1, 3), 16);
    const g = parseInt(c.slice(3, 5), 16);
    const b = parseInt(c.slice(5, 7), 16);
    return `rgba(${r}, ${g}, ${b}, ${alpha})`;
  }
  return c;
}

function getThemeColors() {
  const s = getComputedStyle(document.documentElement);
  const g = name => s.getPropertyValue(name).trim();
  return {
    space: g("--globe-space") || "#0f141c",
    ocean: g("--globe-ocean") || "#192434",
    oceanLit: g("--globe-ocean-lit") || "#22344b",
    atmosphere: g("--globe-atmosphere") || "#5b8fa8",
    land: g("--globe-land") || "#293340",
    coast: g("--globe-coast") || "#6e879c",
    graticule: g("--globe-graticule") || "#293444",
    meridianSpecial: g("--globe-meridian-special") || "#b58b46",
    rim: g("--globe-rim") || "#516b80",
    accent: g("--color-accent") || "#d99b43",
    polyA: g("--geom-poly-a") || g("--globe-cube-face") || "#5cb8c7",
    polyB: g("--geom-poly-b") || g("--color-accent") || "#d99b43",
    polyRes: g("--geom-poly-res") || g("--color-success") || "#4cb888",
    success: g("--color-success") || "#4cb888",
    error: g("--color-error") || "#d95b5b",
    info: g("--color-info") || g("--globe-cube-face") || "#5cb8c7",
    region: g("--globe-region") || "#e06c4d",
    ink: g("--color-ink") || "#eef1f4",
    ink2: g("--color-ink-2") || "#b8c4d0",
    muted: g("--color-muted") || "#7b8a99",
    paper: g("--color-paper") || "#141921",
    rule: g("--color-rule") || "#2d3744",
  };
}

// --- 3D Orthographic Projection Renderer (continuous orthonormal frame) ---
function project3d(xyz, basis, cx, cy, R) {
  const vx = dot3(xyz, basis.r);
  const vy = dot3(xyz, basis.u);
  const vz = dot3(xyz, basis.f);
  return { x: cx + vx * R, y: cy - vy * R, z: vz };
}

// Fill-only closed ring clipped to front hemisphere (vz >= 0) with rim arc closure.
function traceRingFill3d(ctx, ringXyz, basis, cx, cy, R) {
  if (!ringXyz || ringXyz.length < 3) return false;
  const pts = ringXyz.map(p => ({
    vx: dot3(p, basis.r),
    vy: dot3(p, basis.u),
    vz: dot3(p, basis.f),
  }));
  const allFront = pts.every(p => p.vz >= 0);
  if (allFront) {
    ctx.moveTo(cx + pts[0].vx * R, cy - pts[0].vy * R);
    for (let i = 1; i < pts.length; i++) {
      ctx.lineTo(cx + pts[i].vx * R, cy - pts[i].vy * R);
    }
    ctx.closePath();
    return true;
  }
  const anyFront = pts.some(p => p.vz >= 0);
  if (!anyFront) return false;

  const clipped = [];
  const n = pts.length;
  for (let i = 0; i < n; i++) {
    const a = pts[i];
    const b = pts[(i + 1) % n];
    const aIn = a.vz >= 0;
    const bIn = b.vz >= 0;
    if (aIn) {
      clipped.push({ x: cx + a.vx * R, y: cy - a.vy * R, onRim: false });
    }
    if (aIn !== bIn) {
      const denom = a.vz - b.vz;
      const tVal = Math.abs(denom) < 1e-12 ? 0.5 : a.vz / denom;
      const hx = a.vx + (b.vx - a.vx) * tVal;
      const hy = a.vy + (b.vy - a.vy) * tVal;
      const hl = Math.hypot(hx, hy) || 1;
      const nx = hx / hl;
      const ny = hy / hl;
      clipped.push({
        x: cx + nx * R,
        y: cy - ny * R,
        onRim: true,
        exitRim: aIn,
        angle: Math.atan2(-ny, nx),
      });
    }
  }
  if (clipped.length < 2) return false;

  ctx.moveTo(clipped[0].x, clipped[0].y);
  for (let i = 0; i < clipped.length; i++) {
    const cur = clipped[i];
    const nxt = clipped[(i + 1) % clipped.length];
    if (cur.onRim && cur.exitRim && nxt.onRim && !nxt.exitRim) {
      let diff = nxt.angle - cur.angle;
      while (diff > Math.PI) diff -= Math.PI * 2;
      while (diff < -Math.PI) diff += Math.PI * 2;
      ctx.arc(cx, cy, R, cur.angle, cur.angle + diff, diff < 0);
    } else {
      ctx.lineTo(nxt.x, nxt.y);
    }
  }
  ctx.closePath();
  return true;
}

// Stroke-only exact horizon-clipped polyline/ring (never draws synthetic rim arcs).
function strokeSegments3d(ctx, ptsXyz, closed, basis, cx, cy, R) {
  if (!ptsXyz || ptsXyz.length < 2) return;
  const pts = ptsXyz.map(p => ({
    vx: dot3(p, basis.r),
    vy: dot3(p, basis.u),
    vz: dot3(p, basis.f),
  }));
  const segCount = closed ? pts.length : pts.length - 1;
  ctx.beginPath();
  let penDown = false;
  for (let i = 0; i < segCount; i++) {
    const a = pts[i];
    const b = pts[(i + 1) % pts.length];
    const aIn = a.vz >= 0;
    const bIn = b.vz >= 0;
    if (aIn && bIn) {
      if (!penDown) {
        ctx.moveTo(cx + a.vx * R, cy - a.vy * R);
        penDown = true;
      }
      ctx.lineTo(cx + b.vx * R, cy - b.vy * R);
    } else if (aIn && !bIn) {
      const denom = a.vz - b.vz;
      const tv = Math.abs(denom) < 1e-12 ? 0.5 : a.vz / denom;
      const hx = a.vx + (b.vx - a.vx) * tv;
      const hy = a.vy + (b.vy - a.vy) * tv;
      if (!penDown) ctx.moveTo(cx + a.vx * R, cy - a.vy * R);
      ctx.lineTo(cx + hx * R, cy - hy * R);
      penDown = false;
    } else if (!aIn && bIn) {
      const denom = a.vz - b.vz;
      const tv = Math.abs(denom) < 1e-12 ? 0.5 : a.vz / denom;
      const hx = a.vx + (b.vx - a.vx) * tv;
      const hy = a.vy + (b.vy - a.vy) * tv;
      ctx.moveTo(cx + hx * R, cy - hy * R);
      ctx.lineTo(cx + b.vx * R, cy - b.vy * R);
      penDown = true;
    } else {
      penDown = false;
    }
  }
  ctx.stroke();
}

function drawGlobeBase3d(ctx, w, h, cam, colors) {
  const cx = w * 0.5;
  const cy = h * 0.5;
  const baseR = Math.min(w, h) * 0.43;
  const R = baseR * cam.zoom;
  const basis = cam.basis;

  ctx.fillStyle = colors.space;
  ctx.fillRect(0, 0, w, h);

  // Subtle atmosphere halo
  const halo = ctx.createRadialGradient(cx, cy, R * 0.94, cx, cy, R * 1.07);
  halo.addColorStop(0, "transparent");
  halo.addColorStop(0.55, withAlpha(colors.atmosphere, 0.16));
  halo.addColorStop(1, "transparent");
  ctx.fillStyle = halo;
  ctx.beginPath();
  ctx.arc(cx, cy, R * 1.07, 0, Math.PI * 2);
  ctx.fill();

  // Clip to globe sphere disk
  ctx.save();
  ctx.beginPath();
  ctx.arc(cx, cy, R, 0, Math.PI * 2);
  ctx.clip();

  // Ocean sphere shading
  const oceanGrad = ctx.createRadialGradient(
    cx - R * 0.25,
    cy - R * 0.28,
    R * 0.1,
    cx,
    cy,
    R * 1.08
  );
  oceanGrad.addColorStop(0, colors.oceanLit);
  oceanGrad.addColorStop(1, colors.ocean);
  ctx.fillStyle = oceanGrad;
  ctx.fillRect(cx - R - 2, cy - R - 2, R * 2 + 4, R * 2 + 4);

  // Graticule
  const step = cam.zoom >= 2.2 ? 15 : 30;
  ctx.lineWidth = 0.8;
  for (let lat = -75; lat <= 75; lat += step) {
    const pts = [];
    for (let lng = -180; lng <= 180; lng += 4) pts.push(lngLatToXyz(lng, lat));
    ctx.strokeStyle = lat === 0 ? colors.meridianSpecial : colors.graticule;
    ctx.globalAlpha = lat === 0 ? 0.55 : 0.42;
    strokeSegments3d(ctx, pts, false, basis, cx, cy, R);
  }
  for (let lng = -180; lng < 180; lng += step) {
    const pts = [];
    for (let lat = -90; lat <= 90; lat += 4) pts.push(lngLatToXyz(lng, lat));
    const isSeam = Math.abs(lng) === 180;
    const isPrime = lng === 0;
    ctx.strokeStyle = isSeam ? colors.error : (isPrime ? colors.meridianSpecial : colors.graticule);
    ctx.globalAlpha = isSeam ? 0.72 : (isPrime ? 0.48 : 0.4);
    ctx.setLineDash(isSeam ? [5, 4] : []);
    strokeSegments3d(ctx, pts, false, basis, cx, cy, R);
  }
  ctx.setLineDash([]);
  ctx.globalAlpha = 1;

  // Coastlines
  ctx.fillStyle = colors.land;
  ctx.strokeStyle = colors.coast;
  ctx.lineWidth = 0.9;
  for (const feat of WORLD_COASTLINE_FEATURES) {
    const ptsXyz = feat.points.map(([lng, lat]) => lngLatToXyz(lng, lat));
    if (feat.kind === "closed") {
      ctx.beginPath();
      if (traceRingFill3d(ctx, ptsXyz, basis, cx, cy, R)) {
        ctx.globalAlpha = 0.65;
        ctx.fill();
      }
      ctx.globalAlpha = 0.55;
      strokeSegments3d(ctx, ptsXyz, true, basis, cx, cy, R);
    } else {
      ctx.globalAlpha = 0.5;
      strokeSegments3d(ctx, ptsXyz, false, basis, cx, cy, R);
    }
  }
  ctx.globalAlpha = 1;

  // North pole crosshair marker when visible
  const np = project3d([0, 0, 1], basis, cx, cy, R);
  if (np.z > 0.05) {
    ctx.strokeStyle = colors.meridianSpecial;
    ctx.lineWidth = 1.2;
    ctx.beginPath();
    ctx.moveTo(np.x - 6, np.y);
    ctx.lineTo(np.x + 6, np.y);
    ctx.moveTo(np.x, np.y - 6);
    ctx.lineTo(np.x, np.y + 6);
    ctx.stroke();
    ctx.fillStyle = colors.meridianSpecial;
    ctx.font = "600 10px 'Cascadia Mono', Consolas, monospace";
    ctx.fillText("90°N", np.x + 8, np.y + 3);
  }

  return { cx, cy, R, basis };
}

function finishGlobe3d(ctx, cx, cy, R, colors) {
  ctx.restore();
  ctx.strokeStyle = colors.rim;
  ctx.lineWidth = 1.4;
  ctx.beginPath();
  ctx.arc(cx, cy, R, 0, Math.PI * 2);
  ctx.stroke();
}

function drawPolygon3d(ctx, rings, basis, cx, cy, R, fillStyle, strokeStyle, lineWidth = 1.8) {
  if (!rings || !rings.length) return;
  const subdivided = rings.map(r => subdivideRingXyz(r, 1.8));
  ctx.save();
  ctx.beginPath();
  let any = false;
  for (const rXyz of subdivided) {
    if (traceRingFill3d(ctx, rXyz, basis, cx, cy, R)) any = true;
  }
  if (any && fillStyle) {
    ctx.fillStyle = fillStyle;
    ctx.fill("evenodd");
  }
  // Exact horizon-clipped strokes (zero synthetic rim lines)
  ctx.strokeStyle = strokeStyle;
  ctx.lineWidth = lineWidth;
  for (let i = 0; i < subdivided.length; i++) {
    ctx.setLineDash(i === 0 ? [] : [5, 4]);
    strokeSegments3d(ctx, subdivided[i], true, basis, cx, cy, R);
  }
  ctx.setLineDash([]);
  ctx.restore();
}

// --- North Pole Azimuthal Equidistant Projection (for polar_annulus 2D view) ---
function createPolarProj2d(w, h, zoom2d) {
  const cx = w * 0.5;
  const cy = h * 0.5;
  const maxR = Math.min(w, h) * 0.42;
  const maxColat = Math.min(60, 32 / Math.max(0.5, zoom2d)); // degrees from 90°N
  return {
    cx,
    cy,
    maxR,
    maxColat,
    toScreen(lng, lat) {
      const colat = Math.max(0, 90 - lat);
      const rho = (colat / maxColat) * maxR;
      const rad = lng * DEG;
      return {
        x: cx + rho * Math.sin(rad),
        y: cy + rho * Math.cos(rad),
        u: lng,
      };
    },
  };
}

function drawPolarBase2d(ctx, w, h, pProj, colors) {
  ctx.fillStyle = colors.space;
  ctx.fillRect(0, 0, w, h);

  ctx.save();
  ctx.beginPath();
  ctx.arc(pProj.cx, pProj.cy, pProj.maxR, 0, Math.PI * 2);
  ctx.fillStyle = colors.ocean;
  ctx.fill();
  ctx.clip();

  // Concentric latitude circles (85°, 80°, 75°, 70°, 65°, 60°)
  ctx.lineWidth = 0.8;
  ctx.font = "500 10px 'Cascadia Mono', Consolas, monospace";
  for (let lat = 85; lat >= 90 - pProj.maxColat; lat -= 5) {
    const r = ((90 - lat) / pProj.maxColat) * pProj.maxR;
    ctx.strokeStyle = colors.graticule;
    ctx.globalAlpha = lat % 10 === 0 ? 0.6 : 0.35;
    ctx.beginPath();
    ctx.arc(pProj.cx, pProj.cy, r, 0, Math.PI * 2);
    ctx.stroke();
    if (lat % 10 === 0) {
      ctx.fillStyle = colors.muted;
      ctx.fillText(`${lat}°N`, pProj.cx + 4, pProj.cy - r + 11);
    }
  }

  // Radial meridians every 30°
  for (let lng = -180; lng < 180; lng += 30) {
    const rad = lng * DEG;
    const isSeam = Math.abs(lng) === 180;
    const isPrime = lng === 0;
    ctx.strokeStyle = isSeam ? colors.error : (isPrime ? colors.meridianSpecial : colors.graticule);
    ctx.globalAlpha = isSeam ? 0.8 : (isPrime ? 0.55 : 0.4);
    ctx.setLineDash(isSeam ? [5, 4] : []);
    ctx.beginPath();
    ctx.moveTo(pProj.cx, pProj.cy);
    ctx.lineTo(pProj.cx + pProj.maxR * Math.sin(rad), pProj.cy + pProj.maxR * Math.cos(rad));
    ctx.stroke();
  }
  ctx.setLineDash([]);
  ctx.globalAlpha = 1;

  // Northern coastlines
  ctx.strokeStyle = colors.coast;
  ctx.fillStyle = colors.land;
  ctx.lineWidth = 0.9;
  for (const feat of WORLD_COASTLINE_FEATURES) {
    if (!feat.points.some(([, lat]) => lat >= 90 - pProj.maxColat - 5)) continue;
    ctx.beginPath();
    for (let i = 0; i < feat.points.length; i++) {
      const p = pProj.toScreen(feat.points[i][0], feat.points[i][1]);
      if (i === 0) ctx.moveTo(p.x, p.y);
      else ctx.lineTo(p.x, p.y);
    }
    ctx.globalAlpha = 0.55;
    ctx.stroke();
  }
  ctx.globalAlpha = 1;
}

function finishPolarBase2d(ctx, pProj, colors) {
  // 90°N crosshair
  ctx.strokeStyle = colors.meridianSpecial;
  ctx.lineWidth = 1.2;
  ctx.beginPath();
  ctx.moveTo(pProj.cx - 6, pProj.cy);
  ctx.lineTo(pProj.cx + 6, pProj.cy);
  ctx.moveTo(pProj.cx, pProj.cy - 6);
  ctx.lineTo(pProj.cx, pProj.cy + 6);
  ctx.stroke();
  ctx.restore();

  // Outer azimuthal frame & cardinal meridian labels
  ctx.strokeStyle = colors.rim;
  ctx.lineWidth = 1.3;
  ctx.beginPath();
  ctx.arc(pProj.cx, pProj.cy, pProj.maxR, 0, Math.PI * 2);
  ctx.stroke();

  ctx.fillStyle = colors.muted;
  ctx.font = "500 10px 'Cascadia Mono', Consolas, monospace";
  ctx.textAlign = "center";
  ctx.fillText("±180°", pProj.cx, pProj.cy - pProj.maxR - 7);
  ctx.fillText("0°", pProj.cx, pProj.cy + pProj.maxR + 14);
  ctx.textAlign = "left";
  ctx.fillText("90°E", pProj.cx + pProj.maxR + 6, pProj.cy + 3);
  ctx.textAlign = "right";
  ctx.fillText("90°W", pProj.cx - pProj.maxR - 6, pProj.cy + 3);
  ctx.textAlign = "left";
}

function drawPolygonPolar2d(ctx, rings, pProj, fillStyle, strokeStyle, lineWidth = 1.8) {
  if (!rings || !rings.length) return;
  const mappedRings = rings.map(ring =>
    subdivideRingXyz(ring, 1.5).map(v => {
      const [lng, lat] = xyzToLngLat(v);
      return pProj.toScreen(lng, lat);
    })
  );
  ctx.save();
  ctx.beginPath();
  for (const pts of mappedRings) {
    if (pts.length < 3) continue;
    ctx.moveTo(pts[0].x, pts[0].y);
    for (let i = 1; i < pts.length; i++) ctx.lineTo(pts[i].x, pts[i].y);
    ctx.closePath();
  }
  if (fillStyle) {
    ctx.fillStyle = fillStyle;
    ctx.fill("evenodd");
  }
  ctx.strokeStyle = strokeStyle;
  ctx.lineWidth = lineWidth;
  for (let idx = 0; idx < mappedRings.length; idx++) {
    const pts = mappedRings[idx];
    if (pts.length < 3) continue;
    ctx.setLineDash(idx === 0 ? [] : [5, 4]);
    ctx.beginPath();
    ctx.moveTo(pts[0].x, pts[0].y);
    for (let i = 1; i < pts.length; i++) ctx.lineTo(pts[i].x, pts[i].y);
    ctx.closePath();
    ctx.stroke();
  }
  ctx.setLineDash([]);
  ctx.restore();
}

// --- 2D Equirectangular Renderer (Seam-Centered or Standard ±180° GeoJSON) ---
function createProj2d(w, h, view) {
  const pad = 34;
  const plotW = Math.max(40, w - pad * 2);
  const plotH = Math.max(40, h - pad * 2);
  let minLng;
  let maxLng;
  let minLat;
  let maxLat;

  if (view.explicitBounds) {
    minLng = view.explicitBounds.minLng;
    maxLng = view.explicitBounds.maxLng;
    minLat = view.explicitBounds.minLat;
    maxLat = view.explicitBounds.maxLat;
  } else {
    const halfLng = Math.min(180, view.halfLng / view.zoom2d);
    const halfLat = Math.min(90, view.halfLat / view.zoom2d);
    const scale = Math.min(plotW / (halfLng * 2), plotH / (halfLat * 2));
    const spanLng = plotW / scale;
    const spanLat = plotH / scale;
    minLng = view.centerLng - spanLng / 2;
    maxLng = view.centerLng + spanLng / 2;
    minLat = Math.max(-90, view.centerLat - spanLat / 2);
    maxLat = Math.min(90, view.centerLat + spanLat / 2);
  }

  return {
    pad,
    plotW,
    plotH,
    minLng,
    maxLng,
    minLat,
    maxLat,
    centerLng: view.centerLng,
    standardSplit: !!view.standardSplit,
    toScreen(lng, lat) {
      const u = view.standardSplit ? lng : unwrapNear(lng, view.centerLng);
      const x = pad + ((u - minLng) / (maxLng - minLng)) * plotW;
      const y = pad + ((maxLat - lat) / (maxLat - minLat)) * plotH;
      return { x, y, u };
    },
    fromScreen(px, py) {
      if (px < pad || px > pad + plotW || py < pad || py > pad + plotH) return null;
      const u = minLng + ((px - pad) / plotW) * (maxLng - minLng);
      const lat = maxLat - ((py - pad) / plotH) * (maxLat - minLat);
      return [wrapLng(u), Math.max(-89.9, Math.min(89.9, lat))];
    },
  };
}

function drawBase2d(ctx, w, h, proj, colors) {
  ctx.fillStyle = colors.space;
  ctx.fillRect(0, 0, w, h);

  ctx.fillStyle = colors.ocean;
  ctx.fillRect(proj.pad, proj.pad, proj.plotW, proj.plotH);

  ctx.save();
  ctx.beginPath();
  ctx.rect(proj.pad, proj.pad, proj.plotW, proj.plotH);
  ctx.clip();

  const lngSpan = proj.maxLng - proj.minLng;
  const latSpan = proj.maxLat - proj.minLat;
  const stepLng = lngSpan > 120 ? 30 : (lngSpan > 40 ? 10 : (lngSpan > 18 ? 5 : 2));
  const stepLat = latSpan > 90 ? 30 : (latSpan > 35 ? 10 : (latSpan > 15 ? 5 : 2));
  const startLng = Math.floor(proj.minLng / stepLng) * stepLng;
  const startLat = Math.floor(proj.minLat / stepLat) * stepLat;
  ctx.lineWidth = 0.8;

  for (let u = startLng; u <= proj.maxLng + stepLng; u += stepLng) {
    const x = proj.pad + ((u - proj.minLng) / (proj.maxLng - proj.minLng)) * proj.plotW;
    const norm = wrapLng(u);
    const isSeam = Math.abs(Math.abs(norm) - 180) < 1e-6;
    ctx.strokeStyle = isSeam ? colors.error : colors.graticule;
    ctx.globalAlpha = isSeam ? 0.85 : 0.45;
    ctx.setLineDash(isSeam ? [6, 4] : []);
    ctx.beginPath();
    ctx.moveTo(x, proj.pad);
    ctx.lineTo(x, proj.pad + proj.plotH);
    ctx.stroke();
  }
  ctx.setLineDash([]);
  for (let lat = startLat; lat <= proj.maxLat + stepLat; lat += stepLat) {
    if (lat < -90 || lat > 90) continue;
    const y = proj.pad + ((proj.maxLat - lat) / (proj.maxLat - proj.minLat)) * proj.plotH;
    ctx.strokeStyle = lat === 0 ? colors.meridianSpecial : colors.graticule;
    ctx.globalAlpha = lat === 0 ? 0.55 : 0.45;
    ctx.beginPath();
    ctx.moveTo(proj.pad, y);
    ctx.lineTo(proj.pad + proj.plotW, y);
    ctx.stroke();
  }
  ctx.globalAlpha = 1;

  // Coastlines
  ctx.strokeStyle = colors.coast;
  ctx.lineWidth = 0.9;
  for (const feat of WORLD_COASTLINE_FEATURES) {
    ctx.beginPath();
    let prevU = null;
    for (let i = 0; i < feat.points.length; i++) {
      const [lng, lat] = feat.points[i];
      const p = proj.toScreen(lng, lat);
      if (i === 0 || (prevU !== null && Math.abs(p.u - prevU) > 150)) {
        ctx.moveTo(p.x, p.y);
      } else {
        ctx.lineTo(p.x, p.y);
      }
      prevU = p.u;
    }
    ctx.globalAlpha = 0.48;
    ctx.stroke();
  }
  ctx.globalAlpha = 1;
}

function finishBase2d(ctx, proj, colors) {
  ctx.restore();
  ctx.strokeStyle = colors.rule;
  ctx.lineWidth = 1;
  ctx.strokeRect(proj.pad, proj.pad, proj.plotW, proj.plotH);

  const lngSpan = proj.maxLng - proj.minLng;
  const latSpan = proj.maxLat - proj.minLat;
  const stepLng = lngSpan > 120 ? 60 : (lngSpan > 40 ? 20 : (lngSpan > 18 ? 10 : 4));
  const stepLat = latSpan > 90 ? 30 : (latSpan > 35 ? 10 : (latSpan > 15 ? 5 : 4));
  const startLng = Math.ceil(proj.minLng / stepLng) * stepLng;
  const startLat = Math.ceil(proj.minLat / stepLat) * stepLat;
  ctx.fillStyle = colors.muted;
  ctx.font = "500 10px 'Cascadia Mono', Consolas, monospace";
  ctx.textAlign = "center";
  for (let u = startLng; u <= proj.maxLng + 1e-6; u += stepLng) {
    const x = proj.pad + ((u - proj.minLng) / (proj.maxLng - proj.minLng)) * proj.plotW;
    const norm = wrapLng(u);
    const label = Math.abs(Math.abs(norm) - 180) < 1e-6 ? "±180°" : `${norm.toFixed(0)}°`;
    ctx.fillText(label, x, proj.pad + proj.plotH + 15);
  }
  ctx.textAlign = "right";
  for (let lat = startLat; lat <= proj.maxLat + 1e-6; lat += stepLat) {
    if (lat < -90 || lat > 90) continue;
    const y = proj.pad + ((proj.maxLat - lat) / (proj.maxLat - proj.minLat)) * proj.plotH;
    ctx.fillText(`${lat.toFixed(0)}°`, proj.pad - 5, y + 3);
  }
  ctx.textAlign = "left";
}

function drawPolygon2d(ctx, rings, proj, fillStyle, strokeStyle, lineWidth = 1.8, isGeoJson = false) {
  if (!rings || !rings.length) return;
  const mappedRings = rings.map(ring => {
    if (isGeoJson) {
      return { pts: ring.map(([lng, lat]) => proj.toScreen(lng, lat)), jumped: false };
    }
    const pts = subdivideRingXyz(ring, 2.0).map(v => {
      const [lng, lat] = xyzToLngLat(v);
      return proj.toScreen(lng, lat);
    });
    let jumped = false;
    for (let i = 1; i < pts.length; i++) {
      if (Math.abs(pts[i].u - pts[i - 1].u) > 150) {
        jumped = true;
        break;
      }
    }
    return { pts, jumped };
  });

  ctx.save();
  // Only fill non-jumped closed loops (jumped rings are never falsely closed across the map)
  const fillable = mappedRings.filter(r => r.pts.length >= 3 && !r.jumped);
  if (fillStyle && fillable.length) {
    ctx.beginPath();
    for (const { pts } of fillable) {
      ctx.moveTo(pts[0].x, pts[0].y);
      for (let i = 1; i < pts.length; i++) ctx.lineTo(pts[i].x, pts[i].y);
      ctx.closePath();
    }
    ctx.fillStyle = fillStyle;
    ctx.fill("evenodd");
  }

  ctx.strokeStyle = strokeStyle;
  ctx.lineWidth = lineWidth;
  for (let idx = 0; idx < mappedRings.length; idx++) {
    const { pts, jumped } = mappedRings[idx];
    if (pts.length < 3) continue;
    ctx.setLineDash(idx === 0 ? [] : [5, 4]);
    ctx.beginPath();
    ctx.moveTo(pts[0].x, pts[0].y);
    for (let i = 1; i < pts.length; i++) {
      if (!isGeoJson && Math.abs(pts[i].u - pts[i - 1].u) > 150) {
        ctx.moveTo(pts[i].x, pts[i].y);
      } else {
        ctx.lineTo(pts[i].x, pts[i].y);
      }
    }
    if (!jumped) ctx.closePath();
    ctx.stroke();
  }
  ctx.setLineDash([]);
  ctx.restore();
}

function strokePolyline2d(ctx, coordsLngLat, proj) {
  if (!coordsLngLat || coordsLngLat.length < 2) return;
  const ptsXyz = subdivideLineXyz(coordsLngLat, 1.5);
  ctx.beginPath();
  let prevU = null;
  for (let i = 0; i < ptsXyz.length; i++) {
    const [lng, lat] = xyzToLngLat(ptsXyz[i]);
    const p = proj.toScreen(lng, lat);
    if (i === 0 || (prevU !== null && Math.abs(p.u - prevU) > 150)) {
      ctx.moveTo(p.x, p.y);
    } else {
      ctx.lineTo(p.x, p.y);
    }
    prevU = p.u;
  }
  ctx.stroke();
}

function drawMarker(ctx, x, y, color, label, ink, paper, placement = "top") {
  ctx.save();
  ctx.beginPath();
  ctx.arc(x, y, 5.5, 0, Math.PI * 2);
  ctx.fillStyle = color;
  ctx.fill();
  ctx.lineWidth = 1.6;
  ctx.strokeStyle = paper;
  ctx.stroke();
  if (label) {
    ctx.font = "600 11px 'Cascadia Mono', Consolas, monospace";
    const tw = ctx.measureText(label).width;
    const lx = x + 9;
    const ly = placement === "bottom" ? y + 17 : y - 10;
    ctx.fillStyle = withAlpha(paper, 0.9);
    ctx.fillRect(lx - 3, ly - 10, tw + 6, 15);
    ctx.fillStyle = ink;
    ctx.fillText(label, lx, ly + 1);
  }
  ctx.restore();
}

function drawCanvasBadge(ctx, text, x, y, ink, paper, rule) {
  ctx.save();
  ctx.font = "500 11px 'Cascadia Mono', Consolas, monospace";
  const tw = ctx.measureText(text).width;
  ctx.fillStyle = withAlpha(paper, 0.9);
  ctx.strokeStyle = rule;
  ctx.lineWidth = 1;
  ctx.beginPath();
  ctx.roundRect(x, y, tw + 16, 22, 4);
  ctx.fill();
  ctx.stroke();
  ctx.fillStyle = ink;
  ctx.fillText(text, x + 8, y + 14.5);
  ctx.restore();
}

function resizeCanvasHiDpi(canvas) {
  const rect = canvas.getBoundingClientRect();
  const dpr = Math.min(window.devicePixelRatio || 1, 2);
  const w = Math.max(240, Math.round(rect.width));
  const h = Math.max(220, Math.round(rect.height));
  if (canvas.width !== Math.round(w * dpr) || canvas.height !== Math.round(h * dpr)) {
    canvas.width = Math.round(w * dpr);
    canvas.height = Math.round(h * dpr);
  }
  const ctx = canvas.getContext("2d");
  ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
  return { ctx, w, h };
}

function formatAreaSr(sr) {
  if (!Number.isFinite(sr)) return "—";
  const km2 = sr * EARTH_AREA_KM2_PER_SR;
  const kmText = km2 >= 1e6
    ? `${(km2 / 1e6).toFixed(2)}M km²`
    : (km2 >= 1000 ? `${Math.round(km2).toLocaleString("en-US")} km²` : `${km2.toFixed(1)} km²`);
  return `${sr.toFixed(6)} sr (${kmText})`;
}

function makeCameraState(camPreset) {
  return {
    basis: makeCameraBasis(camPreset.lng, camPreset.lat),
    zoom: camPreset.zoom,
  };
}

// --- Application State ---
const client = new MoonS2Client();
let currentLang = readInitialLang();
let currentSheet = readInitialSheet();
let activeTool = "intersection";
let initFatalError = "";

// Tool 1: Polygon Boolean state
const boolState = {
  presetId: "swath_seam",
  view: "3d",
  operation: "intersection",
  shiftLng: 0,
  shiftLat: 0,
  swapped: false,
  showA: true,
  showB: true,
  showRes: true,
  cam: makeCameraState(BOOL_PRESETS.swath_seam.camera),
  zoom2d: 1,
  lastResult: null,
  lastGeoJsonBadge: "",
  probeState: null, // { coord, inside: true | false | null, empty?: boolean, error?: string }
  seq: 0,
};

// Tool 2: Polyline state
const polyState = {
  presetId: "antimeridian_hole",
  view: "3d",
  interpolate: 0.5,
  probeOffsetLng: 0,
  probeOffsetLat: 0,
  boundary: "closed",
  cam: makeCameraState(POLY_PRESETS.antimeridian_hole.camera),
  zoom2d: 1,
  lastResult: null,
  lastProj2d: null,
  seq: 0,
};

function setError(msg) {
  const box = document.getElementById("geom-error");
  if (!msg) {
    box.hidden = true;
    box.textContent = "";
  } else {
    box.hidden = false;
    box.textContent = msg;
  }
}

function setToolControlsEnabled(panelId, enabled) {
  const panel = document.getElementById(panelId);
  if (!panel) return;
  for (const el of panel.querySelectorAll("input, button:not([data-bool-view]):not([data-poly-view])")) {
    if (el.id === "bool-export") continue; // export has its own validity guard
    el.disabled = !enabled;
  }
}

function updateEngineBadge() {
  const badge = document.getElementById("geom-engine-badge");
  if (!badge) return;
  if (client.isReady()) {
    const missingM3 = !client.hasPolygonBoolean() || !client.hasPolylineQuery();
    if (missingM3) {
      badge.dataset.state = "error";
      badge.textContent = t(currentLang, "engine.legacy");
    } else {
      badge.dataset.state = "ready";
      badge.textContent = client.status === "wasm"
        ? t(currentLang, "engine.wasm")
        : t(currentLang, "engine.js");
    }
  } else if (client.status === "error" || client.status === "pending") {
    badge.dataset.state = "error";
    badge.textContent = t(currentLang, "engine.error");
  } else {
    badge.dataset.state = "loading";
    badge.textContent = t(currentLang, "engine.loading");
  }
}

function getEffectiveBooleanInputs() {
  const preset = BOOL_PRESETS[boolState.presetId];
  const baseA = preset.a;
  const shiftedB = rigidShiftPolygon(preset.b, boolState.shiftLng, boolState.shiftLat, preset.centerLng);
  return boolState.swapped
    ? { a: shiftedB, b: baseA, preset }
    : { a: baseA, b: shiftedB, preset };
}

function getEffectivePolylineProbe() {
  const preset = POLY_PRESETS[polyState.presetId];
  return [
    Number(wrapLng(preset.basePoint[0] + polyState.probeOffsetLng).toFixed(4)),
    Number(Math.max(-89, Math.min(89, preset.basePoint[1] + polyState.probeOffsetLat)).toFixed(4)),
  ];
}

function configurePolylineSliderBounds(preset, reqLng = 0, reqLat = 0) {
  const lngInput = document.getElementById("poly-probe-lng");
  const latInput = document.getElementById("poly-probe-lat");
  const baseHalfLng = Math.max(8, Math.ceil(preset.bounds2d.halfLng / 2) * 2);
  const baseHalfLat = Math.max(6, Math.ceil(preset.bounds2d.halfLat / 2) * 2);
  const maxLng = Math.min(180, Math.max(baseHalfLng, Math.ceil(Math.abs(reqLng) / 2) * 2));
  const maxLat = Math.min(89, Math.max(baseHalfLat, Math.ceil(Math.abs(reqLat) / 2) * 2));
  lngInput.min = String(-maxLng);
  lngInput.max = String(maxLng);
  latInput.min = String(-maxLat);
  latInput.max = String(maxLat);
}

function formatSeamNote(lang, compCount, holeCount, geomType, geomParts) {
  if (lang === "zh") {
    const holeClause = holeCount > 0 ? `含 ${holeCount} 孔` : "0 孔";
    return `提示：球面上 ${compCount} 个连通区域（${holeClause}），在 [-180°, 180°] 平面展开时切分为 ${geomParts} 片 GeoJSON ${geomType}。`;
  }
  const compLabel = compCount === 1 ? "1 connected spherical region" : `${compCount} connected spherical regions`;
  const holeLabel = holeCount === 1 ? "1 hole" : `${holeCount} holes`;
  const verb = compCount === 1 ? "splits" : "split";
  return `Notice: ${compLabel} (${holeLabel}) ${verb} across ±180° into a ${geomParts}-part GeoJSON ${geomType}.`;
}

// --- Tool 1 Execution & Rendering ---
function runBooleanQuery() {
  const seq = ++boolState.seq;
  const { a, b } = getEffectiveBooleanInputs();
  const payload = {
    operation: boolState.operation,
    a,
    b,
  };
  boolState.probeState = null;

  if (!client.isReady()) {
    boolState.lastResult = null;
    setToolControlsEnabled("panel-intersection", false);
    if (initFatalError) setError(initFatalError);
    renderBooleanUI();
    drawBooleanStage();
    return;
  }

  if (!client.hasPolygonBoolean()) {
    boolState.lastResult = {
      ok: false,
      error_code: "UnsupportedEngine",
      error: t(currentLang, "err.noBoolExport"),
    };
    setToolControlsEnabled("panel-intersection", false);
    setError(`[UnsupportedEngine] ${t(currentLang, "err.noBoolExport")}`);
    renderBooleanUI();
    drawBooleanStage();
    return;
  }

  setToolControlsEnabled("panel-intersection", true);
  const res = client.polygonBoolean(payload);
  if (seq !== boolState.seq) return;
  boolState.lastResult = res;

  if (!res.ok) {
    if (res.error_code === "UnsupportedOperation") {
      setError("");
    } else {
      setError(`[${res.error_code || "Error"}] ${res.error || "polygon_boolean failed"}`);
    }
  } else {
    setError("");
  }

  renderBooleanUI();
  drawBooleanStage();
}

function formatProbeText(ps) {
  if (!ps) return "";
  const coordStr = `[${ps.coord[0]}°, ${ps.coord[1]}°]`;
  if (ps.error) return `${coordStr} → ${ps.error}`;
  if (ps.empty) return `${coordStr} → ${t(currentLang, "probe.empty")}`;
  if (ps.inside === true) return `${coordStr} → ${t(currentLang, "probe.inside")}`;
  if (ps.inside === false) return `${coordStr} → ${t(currentLang, "probe.outside")}`;
  return `${coordStr} → —`;
}

function renderBooleanUI() {
  const preset = BOOL_PRESETS[boolState.presetId];
  document.getElementById("bool-preset-desc").textContent = t(currentLang, `bool.desc.${preset.id}`);
  document.getElementById("bool-shift-lng-out").textContent = `${boolState.shiftLng >= 0 ? "+" : ""}${boolState.shiftLng.toFixed(1)}°`;
  document.getElementById("bool-shift-lat-out").textContent = `${boolState.shiftLat >= 0 ? "+" : ""}${boolState.shiftLat.toFixed(1)}°`;

  // Disable A/B layer toggles in 2D GeoJSON mode (only exported result geometry is shown there)
  const isGeoJsonView = boolState.view === "2d_geojson";
  for (const id of ["bool-layer-a", "bool-layer-b"]) {
    const input = document.getElementById(id);
    if (input) {
      input.disabled = isGeoJsonView || !client.hasPolygonBoolean();
      input.closest(".layer-toggle")?.classList.toggle("is-disabled", isGeoJsonView);
    }
  }

  const noteEl = document.getElementById("bool-stage-note");
  if (boolState.view === "3d") noteEl.textContent = t(currentLang, "stage.hint3d");
  else if (boolState.view === "2d_geojson") noteEl.textContent = t(currentLang, "stage.hintGeojson");
  else if (preset.polar2d) noteEl.textContent = t(currentLang, "stage.hintPolar2d");
  else noteEl.textContent = t(currentLang, "stage.hint2d");

  const opNotice = document.getElementById("bool-op-notice");
  const res = boolState.lastResult;

  if (res && !res.ok && res.error_code === "UnsupportedOperation") {
    opNotice.hidden = false;
    opNotice.innerHTML = `
      <div><strong>${escapeHtml(t(currentLang, "op.unsupportedTitle"))}</strong></div>
      <div>${escapeHtml(t(currentLang, "op.unsupportedBody"))}</div>
      <div><button type="button" id="bool-back-intersection" class="btn-secondary btn-xs">${escapeHtml(t(currentLang, "op.backToIntersection"))}</button></div>
    `;
    document.getElementById("bool-back-intersection").addEventListener("click", () => {
      setBooleanOperation("intersection");
    });
  } else {
    opNotice.hidden = true;
    opNotice.textContent = "";
  }

  const areaAEl = document.getElementById("bool-area-a");
  const areaBEl = document.getElementById("bool-area-b");
  const areaResEl = document.getElementById("bool-area-res");
  const deltaAEl = document.getElementById("bool-delta-a");
  const ratioAEl = document.getElementById("bool-ratio-a");
  const elapsedEl = document.getElementById("bool-elapsed");
  const topoBox = document.getElementById("bool-topology-box");
  const exportBtn = document.getElementById("bool-export");

  if (!res || !res.ok) {
    areaAEl.textContent = "—";
    areaBEl.textContent = "—";
    areaResEl.textContent = "—";
    deltaAEl.textContent = "—";
    ratioAEl.textContent = "—";
    elapsedEl.textContent = res && Number.isFinite(res._elapsedMs) ? `${res._elapsedMs.toFixed(2)} ms` : "—";
    exportBtn.disabled = true;
    topoBox.innerHTML = res
      ? `<div class="topo-empty mono">${escapeHtml(res.error_code || "Error")}: ${escapeHtml(res.error || "")}</div>`
      : `<div class="topo-empty">—</div>`;
  } else {
    areaAEl.textContent = formatAreaSr(res.area_a_sr);
    areaBEl.textContent = formatAreaSr(res.area_b_sr);
    areaResEl.textContent = formatAreaSr(res.area_sr);
    deltaAEl.textContent = `${res.delta_a_sr >= 0 ? "+" : ""}${res.delta_a_sr.toFixed(6)}`;
    const ratio = res.area_a_sr > 0 ? (res.area_sr / res.area_a_sr) * 100 : 0;
    ratioAEl.textContent = `${ratio.toFixed(2)}%`;
    elapsedEl.textContent = Number.isFinite(res._elapsedMs) ? `${res._elapsedMs.toFixed(2)} ms` : "—";
    exportBtn.disabled = false;

    const polys = res.polygons || [];
    const holeCount = polys.reduce((acc, p) => acc + Math.max(0, p.length - 1), 0);
    const geom = res.geojson && res.geojson.geometry;
    const geomType = geom ? geom.type : "null";
    const geomParts = !geom ? 0 : (geom.type === "Polygon" ? 1 : geom.coordinates.length);

    if (polys.length === 0) {
      topoBox.innerHTML = `<div class="topo-empty">${escapeHtml(t(currentLang, "topo.empty"))}</div>`;
    } else {
      const sphSummary = currentLang === "zh"
        ? `${polys.length} 个连通区域（${polys.length} 外环 · ${holeCount} 孔）`
        : `${polys.length} component${polys.length > 1 ? "s" : ""} (${polys.length} outer · ${holeCount} hole${holeCount === 1 ? "" : "s"})`;
      const gjSummary = `${geomType} (${geomParts} ${currentLang === "zh" ? "片" : (geomParts === 1 ? "part" : "parts")})`;
      const seamDiff = geom && geomParts > polys.length
        ? `<div class="topo-warn">${escapeHtml(formatSeamNote(currentLang, polys.length, holeCount, geomType, geomParts))}</div>`
        : "";
      const swapNote = boolState.swapped
        ? `<div class="topo-ok">${escapeHtml(t(currentLang, "topo.swapped"))}</div>`
        : "";
      topoBox.innerHTML = `
        <div class="topo-row"><span>${escapeHtml(t(currentLang, "topo.spherical"))}</span><span class="mono topo-ok">${escapeHtml(sphSummary)}</span></div>
        <div class="topo-row"><span>${escapeHtml(t(currentLang, "topo.geojson"))}</span><span class="mono">${escapeHtml(gjSummary)}</span></div>
        ${seamDiff}
        ${swapNote}
      `;
    }
  }

  // Probe buttons: disable on failed/unsupported ops; switch to coordinate-only labels after shift/swap
  const probeContainer = document.getElementById("bool-probe-btns");
  probeContainer.innerHTML = "";
  const canProbe = Boolean(client.isReady() && client.hasPolygonBoolean() && res && res.ok);
  const isUntransformed = Math.abs(boolState.shiftLng) < 1e-9 && Math.abs(boolState.shiftLat) < 1e-9 && !boolState.swapped;
  for (const pr of preset.probes) {
    const btn = document.createElement("button");
    btn.type = "button";
    btn.className = "chip-btn";
    btn.disabled = !canProbe;
    const isSelected = Boolean(
      boolState.probeState &&
      boolState.probeState.coord[0] === pr.coord[0] &&
      boolState.probeState.coord[1] === pr.coord[1]
    );
    btn.setAttribute("aria-pressed", String(isSelected));
    btn.textContent = isUntransformed
      ? (currentLang === "zh" ? pr.labelZh : pr.labelEn)
      : `[${pr.coord[0]}°, ${pr.coord[1]}°]`;
    btn.addEventListener("click", () => runBooleanProbe(pr.coord));
    probeContainer.appendChild(btn);
  }
  document.getElementById("bool-probe-result").textContent = formatProbeText(boolState.probeState);

  document.getElementById("bool-json").textContent = res ? JSON.stringify(res, null, 2) : "";
}

function runBooleanProbe(coord) {
  const res = boolState.lastResult;
  if (!res || !res.ok || !client.isReady()) {
    boolState.probeState = { coord, inside: null, error: t(currentLang, "probe.unavailable") };
    renderBooleanUI();
    drawBooleanStage();
    return;
  }

  const geom = res.geojson && res.geojson.geometry;
  if (!res.polygons || res.polygons.length === 0 || !geom) {
    boolState.probeState = { coord, inside: false, empty: true };
    renderBooleanUI();
    drawBooleanStage();
    return;
  }

  const gjPolys = geom.type === "Polygon" ? [geom.coordinates] : geom.coordinates;
  const totalCoords = gjPolys.reduce(
    (sum, poly) => sum + poly.reduce((s2, ring) => s2 + ring.length, 0),
    0
  );
  if (gjPolys.length > SHAPE_QUERY_MAX_SHAPES || totalCoords > SHAPE_QUERY_MAX_COORDS) {
    boolState.probeState = { coord, inside: null, error: t(currentLang, "probe.limit") };
    renderBooleanUI();
    drawBooleanStage();
    return;
  }

  // shape_query parses RFC 7946 GeoJSON polygon rings (antimeridian-split);
  // use the authoritative res.geojson pieces returned by polygon_boolean.
  const shapes = gjPolys.map(polyRings => ({
    type: "polygon",
    coordinates: polyRings,
  }));
  const qRes = client.shapeQuery({
    cell_level: 10,
    adaptive: true,
    shapes,
    queries: [{ type: "contains_point", coordinates: coord, model: "semi_open" }],
  });
  if (!qRes || !qRes.ok) {
    boolState.probeState = { coord, inside: null, error: `Error: ${qRes?.error || "shape_query failed"}` };
    renderBooleanUI();
    drawBooleanStage();
    return;
  }

  const matched = Boolean(qRes.queries && qRes.queries[0] && (qRes.queries[0].shape_ids || []).length > 0);
  boolState.probeState = { coord, inside: matched };
  renderBooleanUI();
  drawBooleanStage();
}

function drawProbeMarker(ctx, x, y, ps, colors) {
  if (!ps) return;
  const markerColor = ps.inside === true
    ? colors.success
    : (ps.inside === false ? colors.error : colors.accent);
  const tag = ps.inside === true ? "IN" : (ps.inside === false ? "OUT" : "?");
  const lbl = `${ps.coord[0]}°,${ps.coord[1]}° ${tag}`;
  drawMarker(ctx, x, y, markerColor, lbl, colors.ink, colors.paper, "top");
}

function drawBooleanStage() {
  const canvas = document.getElementById("bool-canvas");
  if (!canvas || document.getElementById("panel-intersection").hidden) return;
  const { ctx, w, h } = resizeCanvasHiDpi(canvas);
  const colors = getThemeColors();
  const { a, b, preset } = getEffectiveBooleanInputs();
  const res = boolState.lastResult;

  const fillA = withAlpha(colors.polyA, 0.22);
  const strokeA = colors.polyA;
  const fillB = withAlpha(colors.polyB, 0.2);
  const strokeB = colors.polyB;
  const fillRes = withAlpha(colors.polyRes, 0.44);
  const strokeRes = colors.polyRes;

  if (boolState.view === "3d") {
    const { cx, cy, R, basis } = drawGlobeBase3d(ctx, w, h, boolState.cam, colors);

    if (boolState.showA) drawPolygon3d(ctx, a, basis, cx, cy, R, fillA, strokeA, 1.8);
    if (boolState.showB) drawPolygon3d(ctx, b, basis, cx, cy, R, fillB, strokeB, 1.8);
    if (boolState.showRes && res && res.ok && res.polygons) {
      for (const poly of res.polygons) {
        drawPolygon3d(ctx, poly, basis, cx, cy, R, fillRes, strokeRes, 2.4);
      }
    }

    if (boolState.probeState) {
      const p = project3d(
        lngLatToXyz(boolState.probeState.coord[0], boolState.probeState.coord[1]),
        basis,
        cx,
        cy,
        R
      );
      if (p.z >= 0) drawProbeMarker(ctx, p.x, p.y, boolState.probeState, colors);
    }
    finishGlobe3d(ctx, cx, cy, R, colors);
  } else if (boolState.view === "2d_geojson") {
    // Standard [-180°, +180°] full-width GeoJSON plate (locked to full longitude span so ±180° pieces never vanish off-screen)
    const isPolar = preset.id === "polar_annulus";
    const proj = createProj2d(w, h, {
      centerLng: 0,
      centerLat: isPolar ? 74 : 0,
      halfLng: 180,
      halfLat: isPolar ? 18 : 45,
      zoom2d: 1,
      standardSplit: true,
      explicitBounds: isPolar
        ? { minLng: -180, maxLng: 180, minLat: 56, maxLat: 90 }
        : { minLng: -180, maxLng: 180, minLat: -90, maxLat: 90 },
    });
    drawBase2d(ctx, w, h, proj, colors);

    // Highlight ±180° seam rails
    ctx.strokeStyle = colors.error;
    ctx.lineWidth = 2;
    ctx.setLineDash([6, 4]);
    const leftSeam = proj.toScreen(-180, 0).x;
    const rightSeam = proj.toScreen(180, 0).x;
    ctx.beginPath();
    ctx.moveTo(leftSeam, proj.pad);
    ctx.lineTo(leftSeam, proj.pad + proj.plotH);
    ctx.moveTo(rightSeam, proj.pad);
    ctx.lineTo(rightSeam, proj.pad + proj.plotH);
    ctx.stroke();
    ctx.setLineDash([]);

    // Always read authoritative geometry stats from res.geojson; showRes controls visibility only.
    const g = res && res.ok && res.geojson ? res.geojson.geometry : null;
    const gjType = g ? g.type : "null";
    const gjPolys = !g ? [] : (g.type === "Polygon" ? [g.coordinates] : g.coordinates);
    const gjParts = gjPolys.length;
    if (boolState.showRes && gjParts > 0) {
      for (const poly of gjPolys) {
        drawPolygon2d(ctx, poly, proj, fillRes, strokeRes, 2.3, true);
      }
    }

    if (boolState.probeState) {
      const p = proj.toScreen(boolState.probeState.coord[0], boolState.probeState.coord[1]);
      drawProbeMarker(ctx, p.x, p.y, boolState.probeState, colors);
    }

    finishBase2d(ctx, proj, colors);
    if (res && res.ok) {
      const sphCount = (res.polygons || []).length;
      const hiddenSuffix = !boolState.showRes && gjParts > 0 ? ` · ${t(currentLang, "badge.layerHidden")}` : "";
      const badgeText = `S²: ${sphCount} comp → GeoJSON: ${gjType} (${gjParts} part${gjParts === 1 ? "" : "s"})${hiddenSuffix}`;
      boolState.lastGeoJsonBadge = badgeText;
      drawCanvasBadge(ctx, badgeText, proj.pad + 10, proj.pad + 10, colors.ink, colors.paper, colors.rule);
    } else {
      boolState.lastGeoJsonBadge = "";
    }
  } else if (preset.polar2d) {
    // North Pole Azimuthal Equidistant view — zero ±180° seam distortion
    const pProj = createPolarProj2d(w, h, boolState.zoom2d);
    drawPolarBase2d(ctx, w, h, pProj, colors);
    if (boolState.showA) drawPolygonPolar2d(ctx, a, pProj, fillA, strokeA, 1.8);
    if (boolState.showB) drawPolygonPolar2d(ctx, b, pProj, fillB, strokeB, 1.8);
    if (boolState.showRes && res && res.ok && res.polygons) {
      for (const poly of res.polygons) {
        drawPolygonPolar2d(ctx, poly, pProj, fillRes, strokeRes, 2.4);
      }
    }
    if (boolState.probeState) {
      const p = pProj.toScreen(boolState.probeState.coord[0], boolState.probeState.coord[1]);
      drawProbeMarker(ctx, p.x, p.y, boolState.probeState, colors);
    }
    finishPolarBase2d(ctx, pProj, colors);
  } else {
    // 2D Seam-Centered view
    const proj = createProj2d(w, h, {
      centerLng: preset.centerLng,
      centerLat: preset.bounds2d.centerLat,
      halfLng: preset.bounds2d.halfLng,
      halfLat: preset.bounds2d.halfLat,
      zoom2d: boolState.zoom2d,
      standardSplit: false,
    });
    drawBase2d(ctx, w, h, proj, colors);

    if (boolState.showA) drawPolygon2d(ctx, a, proj, fillA, strokeA, 1.8, false);
    if (boolState.showB) drawPolygon2d(ctx, b, proj, fillB, strokeB, 1.8, false);
    if (boolState.showRes && res && res.ok && res.polygons) {
      for (const poly of res.polygons) {
        drawPolygon2d(ctx, poly, proj, fillRes, strokeRes, 2.4, false);
      }
    }

    if (boolState.probeState) {
      const p = proj.toScreen(boolState.probeState.coord[0], boolState.probeState.coord[1]);
      drawProbeMarker(ctx, p.x, p.y, boolState.probeState, colors);
    }

    finishBase2d(ctx, proj, colors);
  }
}

// --- Tool 2 Execution & Rendering ---
function runPolylineQuery() {
  const seq = ++polyState.seq;
  const preset = POLY_PRESETS[polyState.presetId];
  const probe = getEffectivePolylineProbe();
  const payload = {
    coordinates: preset.coordinates,
    point: probe,
    interpolate: polyState.interpolate,
    clip_polygon: preset.clipPolygon,
    boundary: polyState.boundary,
  };

  if (!client.isReady()) {
    polyState.lastResult = null;
    setToolControlsEnabled("panel-polyline", false);
    if (initFatalError) setError(initFatalError);
    renderPolylineUI();
    drawPolylineStage();
    return;
  }

  if (!client.hasPolylineQuery()) {
    polyState.lastResult = {
      ok: false,
      error_code: "UnsupportedEngine",
      error: t(currentLang, "err.noPolyExport"),
    };
    setToolControlsEnabled("panel-polyline", false);
    setError(`[UnsupportedEngine] ${t(currentLang, "err.noPolyExport")}`);
    renderPolylineUI();
    drawPolylineStage();
    return;
  }

  setToolControlsEnabled("panel-polyline", true);
  const res = client.polylineQuery(payload);
  if (seq !== polyState.seq) return;
  polyState.lastResult = res;

  if (!res.ok) {
    setError(`[${res.error_code || "Error"}] ${res.error || "polyline_query failed"}`);
  } else {
    setError("");
  }

  renderPolylineUI();
  drawPolylineStage();
}

function renderPolylineUI() {
  const preset = POLY_PRESETS[polyState.presetId];
  const probe = getEffectivePolylineProbe();
  document.getElementById("poly-preset-desc").textContent = t(currentLang, `poly.desc.${preset.id}`);
  document.getElementById("poly-interp-out").textContent = polyState.interpolate.toFixed(2);
  document.getElementById("poly-probe-lng-out").textContent =
    `${polyState.probeOffsetLng >= 0 ? "+" : ""}${polyState.probeOffsetLng.toFixed(2)}° (${probe[0].toFixed(2)}°)`;
  document.getElementById("poly-probe-lat-out").textContent =
    `${polyState.probeOffsetLat >= 0 ? "+" : ""}${polyState.probeOffsetLat.toFixed(2)}° (${probe[1].toFixed(2)}°)`;
  document.getElementById("poly-stage-note").textContent = polyState.view === "3d"
    ? t(currentLang, "stage.hint3d")
    : t(currentLang, "stage.hintPoly2d");

  const res = polyState.lastResult;
  const tbody = document.getElementById("poly-clips-tbody");
  tbody.innerHTML = "";

  if (!res || !res.ok) {
    document.getElementById("poly-length-km").textContent = "—";
    document.getElementById("poly-interp-coord").textContent = "—";
    document.getElementById("poly-nearest-dist").textContent = "—";
    document.getElementById("poly-nearest-coord").textContent = "—";
    document.getElementById("poly-nearest-param").textContent = "—";
    document.getElementById("poly-clip-count").textContent = "—";
  } else {
    document.getElementById("poly-length-km").textContent = `${res.length_km.toFixed(2)} km`;
    const ip = res.interpolated;
    document.getElementById("poly-interp-coord").textContent = ip
      ? `${ip[0].toFixed(2)}°, ${ip[1].toFixed(2)}°`
      : "—";
    const nr = res.nearest;
    if (nr) {
      const distKm = nr.distance_radians * EARTH_RADIUS_KM;
      document.getElementById("poly-nearest-dist").textContent = `${distKm.toFixed(2)} km`;
      document.getElementById("poly-nearest-coord").textContent = `${nr.coordinates[0].toFixed(2)}°, ${nr.coordinates[1].toFixed(2)}°`;
      document.getElementById("poly-nearest-param").textContent = `#${nr.edge_id} / ${nr.t_line.toFixed(3)}`;
    } else {
      document.getElementById("poly-nearest-dist").textContent = "—";
      document.getElementById("poly-nearest-coord").textContent = "—";
      document.getElementById("poly-nearest-param").textContent = "—";
    }
    const clips = res.clips || [];
    document.getElementById("poly-clip-count").textContent = String(clips.length);

    if (clips.length === 0) {
      const tr = document.createElement("tr");
      const td = document.createElement("td");
      td.colSpan = 4;
      td.textContent = t(currentLang, "poly.noClips");
      tr.appendChild(td);
      tbody.appendChild(tr);
    } else {
      clips.forEach((seg, idx) => {
        const tr = document.createElement("tr");
        const c0 = seg.coordinates[0];
        const c1 = seg.coordinates[seg.coordinates.length - 1];
        tr.innerHTML = `
          <td class="mono">${idx + 1}</td>
          <td class="num">${seg.t_start.toFixed(3)}</td>
          <td class="num">${seg.t_end.toFixed(3)}</td>
          <td class="mono">[${c0[0].toFixed(2)}, ${c0[1].toFixed(2)}] → [${c1[0].toFixed(2)}, ${c1[1].toFixed(2)}]</td>
        `;
        tbody.appendChild(tr);
      });
    }
  }

  document.getElementById("poly-json").textContent = res ? JSON.stringify(res, null, 2) : "";
}

function drawPolylineStage() {
  const canvas = document.getElementById("poly-canvas");
  if (!canvas || document.getElementById("panel-polyline").hidden) return;
  const { ctx, w, h } = resizeCanvasHiDpi(canvas);
  const colors = getThemeColors();
  const preset = POLY_PRESETS[polyState.presetId];
  const probe = getEffectivePolylineProbe();
  const res = polyState.lastResult;

  const fillFence = withAlpha(colors.polyB, 0.16);
  const strokeFence = colors.polyB;

  if (polyState.view === "3d") {
    polyState.lastProj2d = null;
    canvas.classList.remove("is-crosshair");
    const { cx, cy, R, basis } = drawGlobeBase3d(ctx, w, h, polyState.cam, colors);

    drawPolygon3d(ctx, preset.clipPolygon, basis, cx, cy, R, fillFence, strokeFence, 1.7);

    ctx.save();
    ctx.strokeStyle = colors.ink2;
    ctx.lineWidth = 2.0;
    ctx.setLineDash([6, 5]);
    strokeSegments3d(ctx, subdivideLineXyz(preset.coordinates, 1.2), false, basis, cx, cy, R);
    ctx.setLineDash([]);

    if (res && res.ok && res.clips) {
      ctx.strokeStyle = colors.polyRes;
      ctx.lineWidth = 4.2;
      ctx.lineCap = "round";
      for (const seg of res.clips) {
        strokeSegments3d(ctx, subdivideLineXyz(seg.coordinates, 1.0), false, basis, cx, cy, R);
      }
    }

    if (res && res.ok && res.nearest) {
      const footCoord = res.nearest.coordinates;
      ctx.strokeStyle = colors.region;
      ctx.lineWidth = 1.6;
      ctx.setLineDash([3, 3]);
      strokeSegments3d(ctx, subdivideLineXyz([probe, footCoord], 0.8), false, basis, cx, cy, R);
      ctx.setLineDash([]);
      const pf = project3d(lngLatToXyz(footCoord[0], footCoord[1]), basis, cx, cy, R);
      if (pf.z >= 0) drawMarker(ctx, pf.x, pf.y, colors.info, "Foot", colors.ink, colors.paper, "bottom");
    }

    if (res && res.ok && res.interpolated) {
      const pi = project3d(lngLatToXyz(res.interpolated[0], res.interpolated[1]), basis, cx, cy, R);
      if (pi.z >= 0) drawMarker(ctx, pi.x, pi.y, colors.polyB, `t=${polyState.interpolate.toFixed(2)}`, colors.ink, colors.paper, "top");
    }

    const pp = project3d(lngLatToXyz(probe[0], probe[1]), basis, cx, cy, R);
    if (pp.z >= 0) drawMarker(ctx, pp.x, pp.y, colors.region, "Probe", colors.ink, colors.paper, "top");

    ctx.restore();
    finishGlobe3d(ctx, cx, cy, R, colors);
  } else {
    canvas.classList.add("is-crosshair");
    const proj = createProj2d(w, h, {
      centerLng: preset.centerLng,
      centerLat: preset.bounds2d.centerLat,
      halfLng: preset.bounds2d.halfLng,
      halfLat: preset.bounds2d.halfLat,
      zoom2d: polyState.zoom2d,
      standardSplit: false,
    });
    polyState.lastProj2d = proj;
    drawBase2d(ctx, w, h, proj, colors);

    drawPolygon2d(ctx, preset.clipPolygon, proj, fillFence, strokeFence, 1.7, false);

    ctx.save();
    ctx.strokeStyle = colors.ink2;
    ctx.lineWidth = 2.0;
    ctx.setLineDash([6, 5]);
    strokePolyline2d(ctx, preset.coordinates, proj);
    ctx.setLineDash([]);

    if (res && res.ok && res.clips) {
      ctx.strokeStyle = colors.polyRes;
      ctx.lineWidth = 4.2;
      ctx.lineCap = "round";
      for (const seg of res.clips) {
        strokePolyline2d(ctx, seg.coordinates, proj);
      }
    }

    if (res && res.ok && res.nearest) {
      const footCoord = res.nearest.coordinates;
      ctx.strokeStyle = colors.region;
      ctx.lineWidth = 1.6;
      ctx.setLineDash([3, 3]);
      strokePolyline2d(ctx, [probe, footCoord], proj);
      ctx.setLineDash([]);
      const pf = proj.toScreen(footCoord[0], footCoord[1]);
      drawMarker(ctx, pf.x, pf.y, colors.info, "Foot", colors.ink, colors.paper, "bottom");
    }

    if (res && res.ok && res.interpolated) {
      const pi = proj.toScreen(res.interpolated[0], res.interpolated[1]);
      drawMarker(ctx, pi.x, pi.y, colors.polyB, `t=${polyState.interpolate.toFixed(2)}`, colors.ink, colors.paper, "top");
    }

    const pp = proj.toScreen(probe[0], probe[1]);
    drawMarker(ctx, pp.x, pp.y, colors.region, "Probe", colors.ink, colors.paper, "top");
    ctx.restore();

    finishBase2d(ctx, proj, colors);
  }
}

// --- Controls & Navigation ---
function switchTool(toolId, updateUrl = true) {
  const valid = toolId === "polyline" ? "polyline" : "intersection";
  activeTool = valid;
  for (const btn of document.querySelectorAll("[data-tool]")) {
    const active = btn.dataset.tool === valid;
    btn.setAttribute("aria-selected", active ? "true" : "false");
  }
  document.getElementById("panel-intersection").hidden = valid !== "intersection";
  document.getElementById("panel-polyline").hidden = valid !== "polyline";
  if (client.isReady()) setError("");

  if (updateUrl) {
    try {
      const url = new URL(location.href);
      url.searchParams.set("tool", valid);
      history.replaceState(null, "", `${url.pathname}${url.search}${url.hash}`);
    } catch {
      // ignore
    }
  }

  if (valid === "intersection") {
    runBooleanQuery();
  } else {
    runPolylineQuery();
  }
}

function setBooleanPreset(presetId) {
  if (!BOOL_PRESETS[presetId]) return;
  boolState.presetId = presetId;
  boolState.shiftLng = 0;
  boolState.shiftLat = 0;
  boolState.swapped = false;
  boolState.operation = "intersection";
  boolState.cam = makeCameraState(BOOL_PRESETS[presetId].camera);
  boolState.zoom2d = 1;
  document.getElementById("bool-shift-lng").value = "0";
  document.getElementById("bool-shift-lat").value = "0";

  for (const btn of document.querySelectorAll("[data-bool-preset]")) {
    btn.setAttribute("aria-pressed", btn.dataset.boolPreset === presetId ? "true" : "false");
  }
  for (const btn of document.querySelectorAll("[data-bool-op]")) {
    btn.setAttribute("aria-pressed", btn.dataset.boolOp === "intersection" ? "true" : "false");
  }
  runBooleanQuery();
}

function setBooleanOperation(op) {
  boolState.operation = op;
  for (const btn of document.querySelectorAll("[data-bool-op]")) {
    btn.setAttribute("aria-pressed", btn.dataset.boolOp === op ? "true" : "false");
  }
  runBooleanQuery();
}

function setPolylinePreset(presetId) {
  if (!POLY_PRESETS[presetId]) return;
  const preset = POLY_PRESETS[presetId];
  polyState.presetId = presetId;
  polyState.interpolate = 0.5;
  polyState.probeOffsetLng = 0;
  polyState.probeOffsetLat = 0;
  polyState.cam = makeCameraState(preset.camera);
  polyState.zoom2d = 1;
  configurePolylineSliderBounds(preset, 0, 0);
  document.getElementById("poly-interp").value = "0.5";
  document.getElementById("poly-probe-lng").value = "0";
  document.getElementById("poly-probe-lat").value = "0";

  for (const btn of document.querySelectorAll("[data-poly-preset]")) {
    btn.setAttribute("aria-pressed", btn.dataset.polyPreset === presetId ? "true" : "false");
  }
  runPolylineQuery();
}

function syncPolylineProbeFromCoord(lng, lat) {
  const preset = POLY_PRESETS[polyState.presetId];
  const rawDLng = wrapLng(lng - preset.basePoint[0]);
  const rawDLat = Math.max(-89, Math.min(89, lat)) - preset.basePoint[1];
  // Snap to slider step (0.25°) and dynamically expand bounds so slider, label, and request stay 100% single-source
  const snappedDLng = Math.round(rawDLng * 4) / 4;
  const snappedDLat = Math.round(rawDLat * 4) / 4;
  configurePolylineSliderBounds(preset, snappedDLng, snappedDLat);
  const lngInput = document.getElementById("poly-probe-lng");
  const latInput = document.getElementById("poly-probe-lat");
  const clampedLng = Math.max(Number(lngInput.min), Math.min(Number(lngInput.max), snappedDLng));
  const clampedLat = Math.max(Number(latInput.min), Math.min(Number(latInput.max), snappedDLat));
  polyState.probeOffsetLng = clampedLng;
  polyState.probeOffsetLat = clampedLat;
  lngInput.value = String(clampedLng);
  latInput.value = String(clampedLat);
  runPolylineQuery();
}

function applyI18n(lang) {
  currentLang = persistLang(lang);
  for (const el of document.querySelectorAll("[data-i18n]")) {
    el.textContent = t(currentLang, el.dataset.i18n);
  }
  document.getElementById("lang-toggle").textContent = currentLang === "zh" ? "EN" : "中文";
  syncNavLinks(currentLang, currentSheet);
  updateEngineBadge();
  renderBooleanUI();
  renderPolylineUI();
  drawBooleanStage();
  drawPolylineStage();
}

function attachCanvasInteraction(canvas, stateObj, onRedraw, onReset, onClick2d = null, onArrow2d = null) {
  let dragging = false;
  let moved = false;
  let lastX = 0;
  let lastY = 0;

  canvas.addEventListener("pointerdown", e => {
    dragging = true;
    moved = false;
    lastX = e.clientX;
    lastY = e.clientY;
    try {
      canvas.setPointerCapture?.(e.pointerId);
    } catch {
      // ignore synthetic events without active pointer
    }
    if (stateObj.view === "3d") canvas.classList.add("is-dragging");
  });

  canvas.addEventListener("pointermove", e => {
    if (!dragging) return;
    const dx = e.clientX - lastX;
    const dy = e.clientY - lastY;
    if (Math.hypot(dx, dy) > 3) moved = true;
    lastX = e.clientX;
    lastY = e.clientY;
    if (stateObj.view === "3d") {
      const sensitivity = (0.28 * DEG) / Math.max(0.8, stateObj.cam.zoom * 0.55);
      stateObj.cam.basis = orbitCameraBasis(stateObj.cam.basis, -dx * sensitivity, -dy * sensitivity);
      onRedraw();
    }
  });

  const endDrag = e => {
    if (!dragging) return;
    dragging = false;
    canvas.classList.remove("is-dragging");
    if (!moved && onClick2d && stateObj.view !== "3d") {
      const rect = canvas.getBoundingClientRect();
      onClick2d(e.clientX - rect.left, e.clientY - rect.top);
    }
  };
  canvas.addEventListener("pointerup", endDrag);
  canvas.addEventListener("pointercancel", endDrag);

  canvas.addEventListener("wheel", e => {
    if (stateObj.view === "2d_geojson") return; // locked full-width plate; never push ±180° seams off-screen
    e.preventDefault();
    const factor = e.deltaY < 0 ? 1.12 : 0.89;
    if (stateObj.view === "3d") {
      stateObj.cam.zoom = Math.max(0.85, Math.min(7.5, stateObj.cam.zoom * factor));
    } else {
      stateObj.zoom2d = Math.max(0.85, Math.min(6.0, stateObj.zoom2d * factor));
    }
    onRedraw();
  }, { passive: false });

  // Keyboard accessibility for canvas stage
  canvas.addEventListener("keydown", e => {
    const stepRad = (8 * DEG) / Math.max(0.9, stateObj.cam.zoom * 0.65);
    if (e.key === "ArrowLeft" || e.key === "ArrowRight" || e.key === "ArrowUp" || e.key === "ArrowDown") {
      e.preventDefault();
      if (stateObj.view === "3d") {
        const yaw = e.key === "ArrowLeft" ? -stepRad : (e.key === "ArrowRight" ? stepRad : 0);
        const pitch = e.key === "ArrowUp" ? -stepRad : (e.key === "ArrowDown" ? stepRad : 0);
        stateObj.cam.basis = orbitCameraBasis(stateObj.cam.basis, yaw, pitch);
        onRedraw();
      } else if (onArrow2d) {
        const dl = e.key === "ArrowLeft" ? -0.25 : (e.key === "ArrowRight" ? 0.25 : 0);
        const da = e.key === "ArrowUp" ? 0.25 : (e.key === "ArrowDown" ? -0.25 : 0);
        onArrow2d(dl, da);
      }
    } else if (e.key === "+" || e.key === "=") {
      e.preventDefault();
      if (stateObj.view === "2d_geojson") return;
      if (stateObj.view === "3d") stateObj.cam.zoom = Math.min(7.5, stateObj.cam.zoom * 1.15);
      else stateObj.zoom2d = Math.min(6.0, stateObj.zoom2d * 1.15);
      onRedraw();
    } else if (e.key === "-" || e.key === "_") {
      e.preventDefault();
      if (stateObj.view === "2d_geojson") return;
      if (stateObj.view === "3d") stateObj.cam.zoom = Math.max(0.85, stateObj.cam.zoom / 1.15);
      else stateObj.zoom2d = Math.max(0.85, stateObj.zoom2d / 1.15);
      onRedraw();
    } else if (e.key === "r" || e.key === "R") {
      e.preventDefault();
      onReset();
    }
  });
}

function bindEvents() {
  const tabBtns = Array.from(document.querySelectorAll("[data-tool]"));
  for (const btn of tabBtns) {
    btn.addEventListener("click", () => switchTool(btn.dataset.tool));
    btn.addEventListener("keydown", e => {
      if (e.key === "ArrowLeft" || e.key === "ArrowRight") {
        e.preventDefault();
        const idx = tabBtns.indexOf(btn);
        const next = tabBtns[(idx + (e.key === "ArrowRight" ? 1 : -1) + tabBtns.length) % tabBtns.length];
        next.focus();
        switchTool(next.dataset.tool);
      }
    });
  }

  // Tool 1 events
  for (const btn of document.querySelectorAll("[data-bool-preset]")) {
    btn.addEventListener("click", () => setBooleanPreset(btn.dataset.boolPreset));
  }
  for (const btn of document.querySelectorAll("[data-bool-view]")) {
    btn.addEventListener("click", () => {
      boolState.view = btn.dataset.boolView;
      for (const b of document.querySelectorAll("[data-bool-view]")) {
        b.setAttribute("aria-pressed", b === btn ? "true" : "false");
      }
      renderBooleanUI();
      drawBooleanStage();
    });
  }
  for (const btn of document.querySelectorAll("[data-bool-op]")) {
    btn.addEventListener("click", () => setBooleanOperation(btn.dataset.boolOp));
  }
  document.getElementById("bool-shift-lng").addEventListener("input", e => {
    boolState.shiftLng = Number(e.target.value);
    runBooleanQuery();
  });
  document.getElementById("bool-shift-lat").addEventListener("input", e => {
    boolState.shiftLat = Number(e.target.value);
    runBooleanQuery();
  });
  document.getElementById("bool-swap").addEventListener("click", () => {
    boolState.swapped = !boolState.swapped;
    runBooleanQuery();
  });
  document.getElementById("bool-reset").addEventListener("click", () => {
    boolState.shiftLng = 0;
    boolState.shiftLat = 0;
    boolState.swapped = false;
    boolState.operation = "intersection";
    document.getElementById("bool-shift-lng").value = "0";
    document.getElementById("bool-shift-lat").value = "0";
    for (const btn of document.querySelectorAll("[data-bool-op]")) {
      btn.setAttribute("aria-pressed", btn.dataset.boolOp === "intersection" ? "true" : "false");
    }
    runBooleanQuery();
  });
  const resetBoolView = () => {
    boolState.cam = makeCameraState(BOOL_PRESETS[boolState.presetId].camera);
    boolState.zoom2d = 1;
    drawBooleanStage();
  };
  document.getElementById("bool-view-reset").addEventListener("click", resetBoolView);
  document.getElementById("bool-layer-a").addEventListener("change", e => {
    boolState.showA = e.target.checked;
    drawBooleanStage();
  });
  document.getElementById("bool-layer-b").addEventListener("change", e => {
    boolState.showB = e.target.checked;
    drawBooleanStage();
  });
  document.getElementById("bool-layer-res").addEventListener("change", e => {
    boolState.showRes = e.target.checked;
    drawBooleanStage();
  });
  document.getElementById("bool-export").addEventListener("click", () => {
    const res = boolState.lastResult;
    if (!res || !res.ok || !res.geojson) return;
    const blob = new Blob([JSON.stringify(res.geojson, null, 2)], { type: "application/geo+json" });
    const url = URL.createObjectURL(blob);
    const a = document.createElement("a");
    a.href = url;
    a.download = `moons2-intersection-${boolState.presetId}.geojson`;
    document.body.appendChild(a);
    a.click();
    a.remove();
    setTimeout(() => URL.revokeObjectURL(url), 1000);
  });

  // Tool 2 events
  for (const btn of document.querySelectorAll("[data-poly-preset]")) {
    btn.addEventListener("click", () => setPolylinePreset(btn.dataset.polyPreset));
  }
  for (const btn of document.querySelectorAll("[data-poly-view]")) {
    btn.addEventListener("click", () => {
      polyState.view = btn.dataset.polyView;
      for (const b of document.querySelectorAll("[data-poly-view]")) {
        b.setAttribute("aria-pressed", b === btn ? "true" : "false");
      }
      renderPolylineUI();
      drawPolylineStage();
    });
  }
  for (const btn of document.querySelectorAll("[data-poly-boundary]")) {
    btn.addEventListener("click", () => {
      polyState.boundary = btn.dataset.polyBoundary;
      for (const b of document.querySelectorAll("[data-poly-boundary]")) {
        b.setAttribute("aria-pressed", b === btn ? "true" : "false");
      }
      runPolylineQuery();
    });
  }
  document.getElementById("poly-interp").addEventListener("input", e => {
    polyState.interpolate = Number(e.target.value);
    runPolylineQuery();
  });
  document.getElementById("poly-probe-lng").addEventListener("input", e => {
    polyState.probeOffsetLng = Number(e.target.value);
    runPolylineQuery();
  });
  document.getElementById("poly-probe-lat").addEventListener("input", e => {
    polyState.probeOffsetLat = Number(e.target.value);
    runPolylineQuery();
  });
  const resetPolyView = () => {
    polyState.cam = makeCameraState(POLY_PRESETS[polyState.presetId].camera);
    polyState.zoom2d = 1;
    drawPolylineStage();
  };
  document.getElementById("poly-view-reset").addEventListener("click", resetPolyView);

  attachCanvasInteraction(
    document.getElementById("bool-canvas"),
    boolState,
    drawBooleanStage,
    resetBoolView
  );

  attachCanvasInteraction(
    document.getElementById("poly-canvas"),
    polyState,
    drawPolylineStage,
    resetPolyView,
    (px, py) => {
      if (!polyState.lastProj2d) return;
      const pt = polyState.lastProj2d.fromScreen(px, py);
      if (!pt) return;
      syncPolylineProbeFromCoord(pt[0], pt[1]);
    },
    (dLng, dLat) => {
      const cur = getEffectivePolylineProbe();
      syncPolylineProbeFromCoord(wrapLng(cur[0] + dLng), Math.max(-89, Math.min(89, cur[1] + dLat)));
    }
  );

  // Global theme, language, resize
  const applySheet = bindSheetButtons(s => {
    currentSheet = s;
    syncNavLinks(currentLang, currentSheet);
    drawBooleanStage();
    drawPolylineStage();
  });
  applySheet(currentSheet, false);

  document.getElementById("lang-toggle").addEventListener("click", () => {
    applyI18n(currentLang === "zh" ? "en" : "zh");
  });

  window.addEventListener("resize", () => {
    drawBooleanStage();
    drawPolylineStage();
  });
}

// Expose deterministic inspection API for automated verification
window.__MOONS2_GEOM__ = {
  getEngineInfo: () => ({
    ready: client.isReady(),
    status: client.status,
    hasPolygonBoolean: client.hasPolygonBoolean(),
    hasPolylineQuery: client.hasPolylineQuery(),
  }),
  getActiveTool: () => activeTool,
  getBooleanResult: () => boolState.lastResult,
  getLastGeoJsonBadge: () => boolState.lastGeoJsonBadge,
  getPolylineResult: () => polyState.lastResult,
  getPolylineProbe: () => getEffectivePolylineProbe(),
  getBooleanCameraBasis: () => boolState.cam.basis,
  orbitBooleanCamera: (yawRad, pitchRad) => {
    boolState.cam.basis = orbitCameraBasis(boolState.cam.basis, yawRad, pitchRad);
    drawBooleanStage();
    return boolState.cam.basis;
  },
  setBooleanPreset,
  setBooleanOperation,
  setPolylinePreset,
  switchTool,
};

async function init() {
  configurePolylineSliderBounds(POLY_PRESETS[polyState.presetId], 0, 0);
  bindEvents();
  applyI18n(currentLang);

  const params = new URLSearchParams(location.search);
  const initialTool = params.get("tool") === "polyline" ? "polyline" : "intersection";

  await client.init();
  updateEngineBadge();
  if (!client.isReady()) {
    initFatalError = `Engine failed to load: ${client.error || client.status}`;
    setError(initFatalError);
  }

  switchTool(initialTool, false);
}

init();
