// High-DPI HTML5 Canvas renderer for MoonS2 Cartographic Observatory.
// Supports 3D Orthographic Globe and 2D Equirectangular Map with exact spherical
// horizon clipping, antimeridian splitting, 6 S2 cube faces, covered cells, and Hilbert curve.

import { WORLD_COASTLINES } from "./world_coastlines.js";

const DEG = Math.PI / 180;
const RAD = 180 / Math.PI;
const EARTH_RADIUS_KM = 6371.01;

// Official Google S2 cube face to unit-sphere mapping (faces 0..5).
function faceUvToXyz(face, u, v) {
  let x = 0;
  let y = 0;
  let z = 0;
  switch (face) {
    case 0: x = 1; y = u; z = v; break;
    case 1: x = -u; y = 1; z = v; break;
    case 2: x = -u; y = -v; z = 1; break;
    case 3: x = -1; y = -v; z = -u; break;
    case 4: x = v; y = -1; z = -u; break;
    default: x = v; y = u; z = -1; break;
  }
  const len = Math.hypot(x, y, z) || 1;
  return [x / len, y / len, z / len];
}

export function latLngToXyz(latDeg, lngDeg) {
  const lat = latDeg * DEG;
  const lng = lngDeg * DEG;
  const cosLat = Math.cos(lat);
  return [cosLat * Math.cos(lng), cosLat * Math.sin(lng), Math.sin(lat)];
}

export function xyzToLatLng(p) {
  const lat = Math.atan2(p[2], Math.hypot(p[0], p[1])) * RAD;
  const lng = Math.atan2(p[1], p[0]) * RAD;
  return [lat, lng];
}

function dot(a, b) {
  return a[0] * b[0] + a[1] * b[1] + a[2] * b[2];
}

function cross(a, b) {
  return [
    a[1] * b[2] - a[2] * b[1],
    a[2] * b[0] - a[0] * b[2],
    a[0] * b[1] - a[1] * b[0],
  ];
}

function normalize(v) {
  const len = Math.hypot(v[0], v[1], v[2]) || 1;
  return [v[0] / len, v[1] / len, v[2] / len];
}

function wrapLng(lng) {
  let x = ((lng + 180) % 360 + 360) % 360 - 180;
  if (x === -180 && lng > 0) x = 180;
  return x;
}

function slerp(a, b, t) {
  const d = Math.max(-1, Math.min(1, dot(a, b)));
  const omega = Math.acos(d);
  if (omega < 1e-5) {
    return normalize([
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

function subdivideGeodesic(pointsXyz, maxStepDeg = 3.0, closed = false) {
  if (pointsXyz.length < 2) return pointsXyz.slice();
  const out = [];
  const count = closed ? pointsXyz.length : pointsXyz.length - 1;
  for (let i = 0; i < count; i++) {
    const a = pointsXyz[i];
    const b = pointsXyz[(i + 1) % pointsXyz.length];
    const angleDeg = Math.acos(Math.max(-1, Math.min(1, dot(a, b)))) * RAD;
    const steps = Math.max(1, Math.ceil(angleDeg / maxStepDeg));
    for (let s = 0; s < steps; s++) {
      out.push(s === 0 ? a : slerp(a, b, s / steps));
    }
  }
  if (!closed) {
    out.push(pointsXyz[pointsXyz.length - 1]);
  }
  return out;
}

// Build a spherical circle of unit-sphere points around (latDeg, lngDeg) with radiusKm.
export function sampleCapBoundary(latDeg, lngDeg, radiusKm, samples = 144) {
  const alpha = Math.min(Math.PI - 1e-4, Math.max(1e-5, radiusKm / EARTH_RADIUS_KM));
  const center = latLngToXyz(latDeg, lngDeg);
  const ref = Math.abs(center[2]) < 0.9 ? [0, 0, 1] : [1, 0, 0];
  const east = normalize(cross(ref, center));
  const north = cross(center, east);
  const cosA = Math.cos(alpha);
  const sinA = Math.sin(alpha);
  const ringXyz = [];
  const ringLatLng = [];
  for (let i = 0; i < samples; i++) {
    const theta = (i / samples) * Math.PI * 2;
    const cT = Math.cos(theta);
    const sT = Math.sin(theta);
    const p = [
      center[0] * cosA + (east[0] * cT + north[0] * sT) * sinA,
      center[1] * cosA + (east[1] * cT + north[1] * sT) * sinA,
      center[2] * cosA + (east[2] * cT + north[2] * sT) * sinA,
    ];
    ringXyz.push(p);
    ringLatLng.push(xyzToLatLng(p));
  }
  return { ringXyz, ringLatLng, alpha };
}

// Build great-circle route center points and an approximate spherical corridor boundary.
export function sampleRouteGeometry(aLat, aLng, bLat, bLng, corridorKm, steps = 72) {
  const pA = latLngToXyz(aLat, aLng);
  const pB = latLngToXyz(bLat, bLng);
  const arcXyz = [];
  const arcLatLng = [];
  for (let i = 0; i <= steps; i++) {
    const p = slerp(pA, pB, i / steps);
    arcXyz.push(p);
    arcLatLng.push(xyzToLatLng(p));
  }
  const offsetRad = Math.max(1e-4, corridorKm / EARTH_RADIUS_KM);
  const cosO = Math.cos(offsetRad);
  const sinO = Math.sin(offsetRad);
  let normal = cross(pA, pB);
  if (Math.hypot(normal[0], normal[1], normal[2]) < 1e-6) {
    normal = [0, 0, 1];
  } else {
    normal = normalize(normal);
  }
  const leftSide = [];
  const rightSide = [];
  for (let i = 0; i <= steps; i++) {
    const p = arcXyz[i];
    leftSide.push([
      p[0] * cosO + normal[0] * sinO,
      p[1] * cosO + normal[1] * sinO,
      p[2] * cosO + normal[2] * sinO,
    ]);
    rightSide.push([
      p[0] * cosO - normal[0] * sinO,
      p[1] * cosO - normal[1] * sinO,
      p[2] * cosO - normal[2] * sinO,
    ]);
  }
  // Semicircular endcaps around endpoints A and B
  const startCap = [];
  const endCap = [];
  const tanA = normalize(cross(normal, pA));
  const tanB = normalize(cross(normal, pB));
  for (let k = 1; k < 12; k++) {
    const ang = (k / 12) * Math.PI;
    const c = Math.cos(ang);
    const s = Math.sin(ang);
    const dB = [
      normal[0] * c + tanB[0] * s,
      normal[1] * c + tanB[1] * s,
      normal[2] * c + tanB[2] * s,
    ];
    endCap.push([
      pB[0] * cosO + dB[0] * sinO,
      pB[1] * cosO + dB[1] * sinO,
      pB[2] * cosO + dB[2] * sinO,
    ]);
    const dA = [
      -normal[0] * c - tanA[0] * s,
      -normal[1] * c - tanA[1] * s,
      -normal[2] * c - tanA[2] * s,
    ];
    startCap.push([
      pA[0] * cosO + dA[0] * sinO,
      pA[1] * cosO + dA[1] * sinO,
      pA[2] * cosO + dA[2] * sinO,
    ]);
  }
  const corridorXyz = [...leftSide, ...endCap, ...rightSide.reverse(), ...startCap];
  const corridorLatLng = corridorXyz.map(xyzToLatLng);
  return { arcXyz, arcLatLng, corridorXyz, corridorLatLng };
}

// Precompute world coastline rings in both [lng, lat] and unit XYZ.
const PREPARED_COASTLINES = WORLD_COASTLINES.map((ring) => {
  const isAntarctica = ring.length > 8 && Math.abs(ring[0][0] - ring[ring.length - 1][0]) > 350;
  const xyz = ring.map(([lng, lat]) => latLngToXyz(lat, lng));
  return { ring, xyz, isAntarctica };
});

// Precompute the 12 unique edges of the 6 S2 cube faces and their 6 face centers.
const S2_CUBE_EDGES = (() => {
  const specs = [
    [0, -1, -1, 1, -1],
    [0, 1, -1, 1, 1],
    [0, 1, 1, -1, 1],
    [0, -1, 1, -1, -1],
    [3, -1, -1, 1, -1],
    [3, 1, -1, 1, 1],
    [3, 1, 1, -1, 1],
    [3, -1, 1, -1, -1],
    [1, 1, -1, 1, 1],
    [1, -1, -1, -1, 1],
    [4, 1, -1, 1, 1],
    [4, -1, -1, -1, 1],
  ];
  const edges = [];
  const seen = new Set();
  for (const [f, u0, v0, u1, v1] of specs) {
    const a = faceUvToXyz(f, u0, v0);
    const b = faceUvToXyz(f, u1, v1);
    const ka = a.map((n) => n.toFixed(3)).join(",");
    const kb = b.map((n) => n.toFixed(3)).join(",");
    const key = ka < kb ? `${ka}|${kb}` : `${kb}|${ka}`;
    if (seen.has(key)) continue;
    seen.add(key);
    const pts = [];
    const steps = 28;
    for (let i = 0; i <= steps; i++) {
      const t = i / steps;
      const p = faceUvToXyz(f, u0 + (u1 - u0) * t, v0 + (v1 - v0) * t);
      pts.push({ xyz: p, ll: xyzToLatLng(p) });
    }
    edges.push(pts);
  }
  return edges;
})();

const S2_FACE_CENTERS = [0, 1, 2, 3, 4, 5].map((face) => {
  const xyz = faceUvToXyz(face, 0, 0);
  return { face, label: `F${face}`, xyz, ll: xyzToLatLng(xyz) };
});

// 1D Sutherland-Hodgman clip of unwrapped [lng, lat] polygon to [-180, +180].
function clipPolyX(poly, minX, maxX) {
  let pts = poly;
  // Clip against x >= minX
  let out = [];
  for (let i = 0; i < pts.length; i++) {
    const a = pts[i];
    const b = pts[(i + 1) % pts.length];
    const aIn = a[0] >= minX;
    const bIn = b[0] >= minX;
    if (aIn && bIn) {
      out.push(b);
    } else if (aIn && !bIn) {
      const t = (minX - a[0]) / (b[0] - a[0]);
      out.push([minX, a[1] + (b[1] - a[1]) * t]);
    } else if (!aIn && bIn) {
      const t = (minX - a[0]) / (b[0] - a[0]);
      out.push([minX, a[1] + (b[1] - a[1]) * t], b);
    }
  }
  pts = out;
  if (pts.length < 3) return [];
  // Clip against x <= maxX
  out = [];
  for (let i = 0; i < pts.length; i++) {
    const a = pts[i];
    const b = pts[(i + 1) % pts.length];
    const aIn = a[0] <= maxX;
    const bIn = b[0] <= maxX;
    if (aIn && bIn) {
      out.push(b);
    } else if (aIn && !bIn) {
      const t = (maxX - a[0]) / (b[0] - a[0]);
      out.push([maxX, a[1] + (b[1] - a[1]) * t]);
    } else if (!aIn && bIn) {
      const t = (maxX - a[0]) / (b[0] - a[0]);
      out.push([maxX, a[1] + (b[1] - a[1]) * t], b);
    }
  }
  return out.length >= 3 ? out : [];
}

// Unwrap a [lat, lng] ring into continuous [lng, lat] coordinates and slice across [-180, 180].
function splitRingFor2D(latLngRing) {
  if (latLngRing.length < 3) return [];
  const unwrapped = [];
  let prevLng = latLngRing[0][1];
  unwrapped.push([prevLng, latLngRing[0][0]]);
  for (let i = 1; i < latLngRing.length; i++) {
    let lng = latLngRing[i][1];
    while (lng - prevLng > 180) lng -= 360;
    while (lng - prevLng < -180) lng += 360;
    unwrapped.push([lng, latLngRing[i][0]]);
    prevLng = lng;
  }
  // Check if the ring encircles a pole (total longitude winding near +-360)
  const netDelta = unwrapped[unwrapped.length - 1][0] - unwrapped[0][0];
  let closeDiff = unwrapped[0][0] - unwrapped[unwrapped.length - 1][0];
  while (closeDiff > 180) closeDiff -= 360;
  while (closeDiff < -180) closeDiff += 360;
  const totalTurn = netDelta + closeDiff;
  if (Math.abs(totalTurn) > 200) {
    // Polar-enclosing ring: map sorted longitude band to +-90 deg pole edge.
    const avgLat = unwrapped.reduce((s, p) => s + p[1], 0) / unwrapped.length;
    const poleLat = avgLat >= 0 ? 90 : -90;
    const normalized = latLngRing.map(([lat, lng]) => [wrapLng(lng), lat]);
    normalized.sort((a, b) => a[0] - b[0]);
    const band = [
      [-180, poleLat],
      [-180, normalized[0][1]],
      ...normalized,
      [180, normalized[normalized.length - 1][1]],
      [180, poleLat],
    ];
    return [band];
  }
  const pieces = [];
  for (const shift of [-360, 0, 360]) {
    const shifted = unwrapped.map(([lng, lat]) => [lng + shift, lat]);
    const clipped = clipPolyX(shifted, -180, 180);
    if (clipped.length >= 3) pieces.push(clipped);
  }
  return pieces;
}

// Split an open [lat, lng] polyline wherever it crosses +/-180 deg.
function splitOpenFor2D(latLngPts) {
  if (latLngPts.length < 2) return [];
  const segments = [];
  let cur = [[latLngPts[0][1], latLngPts[0][0]]];
  for (let i = 1; i < latLngPts.length; i++) {
    const [lat0, lng0] = latLngPts[i - 1];
    const [lat1, lng1] = latLngPts[i];
    const dLng = lng1 - lng0;
    if (Math.abs(dLng) > 180) {
      const sign = dLng > 0 ? -1 : 1;
      const edge0 = sign * 180;
      const edge1 = -edge0;
      const span = (lng1 + sign * 360) - lng0;
      const t = span !== 0 ? (edge0 - lng0) / span : 0.5;
      const latCross = lat0 + (lat1 - lat0) * t;
      cur.push([edge0, latCross]);
      if (cur.length >= 2) segments.push(cur);
      cur = [[edge1, latCross], [lng1, lat1]];
    } else {
      cur.push([lng1, lat1]);
    }
  }
  if (cur.length >= 2) segments.push(cur);
  return segments;
}

// Exact spherical point-in-convex-quad test for S2 cell hit detection.
function pointInSphericalPolygon(p, verticesXyz) {
  const n = verticesXyz.length;
  if (n < 3) return false;
  let pos = 0;
  let neg = 0;
  for (let i = 0; i < n; i++) {
    const a = verticesXyz[i];
    const b = verticesXyz[(i + 1) % n];
    const side = dot(cross(a, b), p);
    if (side > 1e-10) pos++;
    else if (side < -1e-10) neg++;
    if (pos > 0 && neg > 0) return false;
  }
  return pos > 0 || neg > 0;
}

export class GlobeRenderer {
  constructor(canvas, callbacks = {}) {
    this.canvas = canvas;
    this.ctx = canvas.getContext("2d");
    this.callbacks = callbacks;

    this.projection = "3d"; // "3d" | "2d"
    this.camera = { lng: 114.5, lat: 34.5, zoom: 1.04 };
    this.pan2d = { x: 0, y: 0, zoom: 1.0 };
    this.velocity = { lng: 0, lat: 0 };
    this.flyAnim = null;

    this.layers = {
      hilbert: true,
      cubeFaces: false,
      coastlines: true,
    };

    this.region = null;
    this.cells = [];
    this.hoveredCellIdx = -1;
    this.selectedCellIdx = -1;
    this.probePoint = null;
    this.probedCell = null;

    this.hilbertPaused = false;
    this.hilbertPhase = 0;
    this.pointerInside = false;
    this.reducedMotion = window.matchMedia("(prefers-reduced-motion: reduce)").matches;
    this.palette = {};

    this.dragging = false;
    this.dragMoved = false;
    this.pointerDownPos = { x: 0, y: 0 };
    this.lastPointerPos = { x: 0, y: 0 };
    this.lastFrameTime = performance.now();
    this.rafId = 0;

    this.width = 800;
    this.height = 600;
    this.dpr = Math.min(window.devicePixelRatio || 1, 2);

    this.refreshPalette();
    this._bindEvents();
    this.resize();
    this._startLoop();
  }

  refreshPalette() {
    const styles = getComputedStyle(document.documentElement);
    const get = (name) => styles.getPropertyValue(name).trim();
    this.palette = {
      space: get("--globe-space"),
      ocean: get("--globe-ocean"),
      land: get("--globe-land"),
      coast: get("--globe-coast"),
      graticule: get("--globe-graticule"),
      meridianSpecial: get("--globe-meridian-special"),
      cubeFace: get("--globe-cube-face"),
      rim: get("--globe-rim"),
      cellFill: get("--globe-cell-fill"),
      cellStroke: get("--globe-cell-stroke"),
      cellActive: get("--globe-cell-active"),
      hilbert: get("--globe-hilbert"),
      region: get("--globe-region"),
      probe: get("--globe-probe"),
      ink: get("--color-ink"),
      muted: get("--color-muted"),
      fontMono: get("--font-outlier"),
    };
  }

  setProjection(proj) {
    this.projection = proj === "2d" ? "2d" : "3d";
    this.velocity.lng = 0;
    this.velocity.lat = 0;
  }

  setLayers(nextLayers) {
    Object.assign(this.layers, nextLayers);
  }

  setHilbertPaused(paused) {
    this.hilbertPaused = Boolean(paused);
  }

  setRegion(region) {
    this.region = region;
  }

  setCells(cells) {
    this.cells = (cells || []).map((cell) => {
      const vertsLatLng = cell.vertices || [];
      const vertsXyz = vertsLatLng.map(([lat, lng]) => latLngToXyz(lat, lng));
      const subdividedXyz = subdivideGeodesic(vertsXyz, 3.5, true);
      const center = cell.center || [0, 0];
      const centerXyz = latLngToXyz(center[0], center[1]);
      return {
        ...cell,
        _vertsXyz: vertsXyz,
        _subdividedXyz: subdividedXyz,
        _subdividedLatLng: subdividedXyz.map(xyzToLatLng),
        _centerXyz: centerXyz,
      };
    });
    this.hoveredCellIdx = -1;
    this.selectedCellIdx = -1;
  }

  setSelectedCellIndex(idx) {
    this.selectedCellIdx = idx >= 0 && idx < this.cells.length ? idx : -1;
  }

  setProbePoint(lat, lng) {
    this.probePoint = Number.isFinite(lat) && Number.isFinite(lng) ? { lat, lng } : null;
  }

  setProbedCell(cell) {
    if (!cell || !cell.vertices || cell.vertices.length < 3) {
      this.probedCell = null;
      return;
    }
    const vertsXyz = cell.vertices.map(([lat, lng]) => latLngToXyz(lat, lng));
    const subdividedXyz = subdivideGeodesic(vertsXyz, 3.5, true);
    this.probedCell = {
      ...cell,
      _vertsXyz: vertsXyz,
      _subdividedXyz: subdividedXyz,
      _subdividedLatLng: subdividedXyz.map(xyzToLatLng),
    };
  }

  flyTo(lat, lng, zoom = 1.6) {
    const targetLat = Math.max(-89.8, Math.min(89.8, lat));
    const targetLng = wrapLng(lng);
    const targetZoom = Math.max(0.85, Math.min(12, zoom));
    if (this.projection === "2d") {
      this.pan2d = { x: 0, y: 0, zoom: 1.0 };
      if (this.callbacks.onZoomChange) this.callbacks.onZoomChange(this.pan2d.zoom);
      return;
    }
    this.velocity.lng = 0;
    this.velocity.lat = 0;
    if (this.reducedMotion) {
      this.camera = { lat: targetLat, lng: targetLng, zoom: targetZoom };
      if (this.callbacks.onZoomChange) this.callbacks.onZoomChange(targetZoom);
      return;
    }
    let deltaLng = targetLng - this.camera.lng;
    while (deltaLng > 180) deltaLng -= 360;
    while (deltaLng < -180) deltaLng += 360;
    this.flyAnim = {
      start: performance.now(),
      duration: 520,
      fromLat: this.camera.lat,
      fromLng: this.camera.lng,
      fromZoom: this.camera.zoom,
      toLat: targetLat,
      toLng: this.camera.lng + deltaLng,
      toZoom: targetZoom,
    };
  }

  resetView(lat = 35, lng = 110, zoom = 1.15) {
    this.pan2d = { x: 0, y: 0, zoom: 1.0 };
    this.flyTo(lat, lng, zoom);
  }

  resize() {
    const rect = this.canvas.getBoundingClientRect();
    this.width = Math.max(240, Math.round(rect.width));
    this.height = Math.max(240, Math.round(rect.height));
    this.dpr = Math.min(window.devicePixelRatio || 1, 2);
    this.canvas.width = Math.round(this.width * this.dpr);
    this.canvas.height = Math.round(this.height * this.dpr);
  }

  _getCameraBasis() {
    const latR = this.camera.lat * DEG;
    const lngR = this.camera.lng * DEG;
    const cosLat = Math.cos(latR);
    const sinLat = Math.sin(latR);
    const cosLng = Math.cos(lngR);
    const sinLng = Math.sin(lngR);
    const forward = [cosLat * cosLng, cosLat * sinLng, sinLat];
    const right = [-sinLng, cosLng, 0];
    const up = cross(forward, right);
    const radius = Math.min(this.width, this.height) * 0.42 * this.camera.zoom;
    return {
      forward,
      right,
      up,
      cx: this.width * 0.5,
      cy: this.height * 0.5,
      radius,
    };
  }

  _get2DBox() {
    const padX = 20;
    const padY = 44;
    const availW = Math.max(180, this.width - padX * 2);
    const availH = Math.max(90, this.height - padY * 2);
    const baseW = Math.min(availW, availH * 2);
    const baseH = baseW * 0.5;
    const mapW = baseW * this.pan2d.zoom;
    const mapH = baseH * this.pan2d.zoom;
    const x0 = (this.width - mapW) * 0.5 + this.pan2d.x;
    const y0 = (this.height - mapH) * 0.5 + this.pan2d.y;
    return { x0, y0, mapW, mapH };
  }

  project2D(lat, lng, box) {
    return [
      box.x0 + ((lng + 180) / 360) * box.mapW,
      box.y0 + ((90 - lat) / 180) * box.mapH,
    ];
  }

  screenToLatLng(sx, sy) {
    if (this.projection === "2d") {
      const box = this._get2DBox();
      if (sx < box.x0 || sx > box.x0 + box.mapW || sy < box.y0 || sy > box.y0 + box.mapH) {
        return null;
      }
      const lng = ((sx - box.x0) / box.mapW) * 360 - 180;
      const lat = 90 - ((sy - box.y0) / box.mapH) * 180;
      return [Math.max(-90, Math.min(90, lat)), wrapLng(lng)];
    }
    const cam = this._getCameraBasis();
    const nx = (sx - cam.cx) / cam.radius;
    const ny = -(sy - cam.cy) / cam.radius;
    const r2 = nx * nx + ny * ny;
    if (r2 > 1) return null;
    const nz = Math.sqrt(Math.max(0, 1 - r2));
    const p = [
      nx * cam.right[0] + ny * cam.up[0] + nz * cam.forward[0],
      nx * cam.right[1] + ny * cam.up[1] + nz * cam.forward[1],
      nx * cam.right[2] + ny * cam.up[2] + nz * cam.forward[2],
    ];
    return xyzToLatLng(p);
  }

  pickCellAt(lat, lng) {
    if (!this.cells.length) return -1;
    const p = latLngToXyz(lat, lng);
    for (let i = 0; i < this.cells.length; i++) {
      if (pointInSphericalPolygon(p, this.cells[i]._vertsXyz)) {
        return i;
      }
    }
    return -1;
  }

  _bindEvents() {
    const ro = new ResizeObserver(() => this.resize());
    ro.observe(this.canvas);
    this._ro = ro;

    const motionMq = window.matchMedia("(prefers-reduced-motion: reduce)");
    motionMq.addEventListener("change", (ev) => {
      this.reducedMotion = ev.matches;
    });

    this.canvas.addEventListener("pointerenter", () => {
      this.pointerInside = true;
    });

    this.canvas.addEventListener("pointerleave", () => {
      this.pointerInside = false;
      this.dragging = false;
      this.canvas.classList.remove("is-dragging");
      if (this.hoveredCellIdx !== -1) {
        this.hoveredCellIdx = -1;
        if (this.callbacks.onHoverCell) this.callbacks.onHoverCell(-1);
      }
    });

    this.canvas.addEventListener("pointerdown", (ev) => {
      if (ev.button !== 0) return;
      this.dragging = true;
      this.dragMoved = false;
      this.flyAnim = null;
      this.velocity.lng = 0;
      this.velocity.lat = 0;
      const rect = this.canvas.getBoundingClientRect();
      const x = ev.clientX - rect.left;
      const y = ev.clientY - rect.top;
      this.pointerDownPos = { x, y };
      this.lastPointerPos = { x, y };
      this.canvas.setPointerCapture(ev.pointerId);
      this.canvas.classList.add("is-dragging");
    });

    this.canvas.addEventListener("pointermove", (ev) => {
      const rect = this.canvas.getBoundingClientRect();
      const x = ev.clientX - rect.left;
      const y = ev.clientY - rect.top;

      if (this.dragging) {
        const dx = x - this.lastPointerPos.x;
        const dy = y - this.lastPointerPos.y;
        if (Math.hypot(x - this.pointerDownPos.x, y - this.pointerDownPos.y) > 4) {
          this.dragMoved = true;
        }
        if (this.projection === "3d") {
          const degPerPx = 0.34 / Math.max(0.75, this.camera.zoom);
          const dLng = -dx * degPerPx;
          const dLat = dy * degPerPx;
          this.camera.lng = wrapLng(this.camera.lng + dLng);
          this.camera.lat = Math.max(-89.8, Math.min(89.8, this.camera.lat + dLat));
          this.velocity.lng = dLng * 0.55;
          this.velocity.lat = dLat * 0.55;
        } else {
          this.pan2d.x += dx;
          this.pan2d.y += dy;
          const maxPanX = this.width * 0.45 * this.pan2d.zoom;
          const maxPanY = this.height * 0.45 * this.pan2d.zoom;
          this.pan2d.x = Math.max(-maxPanX, Math.min(maxPanX, this.pan2d.x));
          this.pan2d.y = Math.max(-maxPanY, Math.min(maxPanY, this.pan2d.y));
        }
        this.lastPointerPos = { x, y };
        return;
      }

      const ll = this.screenToLatLng(x, y);
      if (this.callbacks.onPointerLatLng) {
        this.callbacks.onPointerLatLng(ll);
      }
      if (ll) {
        const hit = this.pickCellAt(ll[0], ll[1]);
        if (hit !== this.hoveredCellIdx) {
          this.hoveredCellIdx = hit;
          if (this.callbacks.onHoverCell) this.callbacks.onHoverCell(hit);
        }
      } else if (this.hoveredCellIdx !== -1) {
        this.hoveredCellIdx = -1;
        if (this.callbacks.onHoverCell) this.callbacks.onHoverCell(-1);
      }
    });

    this.canvas.addEventListener("pointerup", (ev) => {
      if (!this.dragging) return;
      this.dragging = false;
      this.canvas.classList.remove("is-dragging");
      try {
        this.canvas.releasePointerCapture(ev.pointerId);
      } catch {
        // Ignore if capture was already released.
      }
      if (!this.dragMoved) {
        const rect = this.canvas.getBoundingClientRect();
        const x = ev.clientX - rect.left;
        const y = ev.clientY - rect.top;
        const ll = this.screenToLatLng(x, y);
        if (ll && this.callbacks.onClickGlobe) {
          const hit = this.pickCellAt(ll[0], ll[1]);
          this.callbacks.onClickGlobe(ll[0], ll[1], hit);
        }
      }
    });

    this.canvas.addEventListener(
      "wheel",
      (ev) => {
        ev.preventDefault();
        this.flyAnim = null;
        const factor = ev.deltaY < 0 ? 1.14 : 1 / 1.14;
        if (this.projection === "3d") {
          this.camera.zoom = Math.max(0.8, Math.min(12.0, this.camera.zoom * factor));
          if (this.callbacks.onZoomChange) this.callbacks.onZoomChange(this.camera.zoom);
        } else {
          this.pan2d.zoom = Math.max(1.0, Math.min(10.0, this.pan2d.zoom * factor));
          if (this.pan2d.zoom === 1.0) {
            this.pan2d.x = 0;
            this.pan2d.y = 0;
          }
          if (this.callbacks.onZoomChange) this.callbacks.onZoomChange(this.pan2d.zoom);
        }
      },
      { passive: false }
    );
  }

  _startLoop() {
    const tick = (now) => {
      const dt = Math.min(0.05, Math.max(0.001, (now - this.lastFrameTime) / 1000));
      this.lastFrameTime = now;
      this._stepPhysics(now, dt);
      this.render();
      this.rafId = requestAnimationFrame(tick);
    };
    this.rafId = requestAnimationFrame(tick);
  }

  _stepPhysics(now, dt) {
    if (this.flyAnim) {
      const t = Math.min(1, (now - this.flyAnim.start) / this.flyAnim.duration);
      const ease = 1 - Math.pow(1 - t, 3);
      this.camera.lat = this.flyAnim.fromLat + (this.flyAnim.toLat - this.flyAnim.fromLat) * ease;
      this.camera.lng = wrapLng(
        this.flyAnim.fromLng + (this.flyAnim.toLng - this.flyAnim.fromLng) * ease
      );
      this.camera.zoom = this.flyAnim.fromZoom + (this.flyAnim.toZoom - this.flyAnim.fromZoom) * ease;
      if (this.callbacks.onZoomChange) this.callbacks.onZoomChange(this.camera.zoom);
      if (t >= 1) this.flyAnim = null;
    } else if (!this.dragging && !this.reducedMotion && this.projection === "3d") {
      if (Math.abs(this.velocity.lng) > 0.004 || Math.abs(this.velocity.lat) > 0.004) {
        this.camera.lng = wrapLng(this.camera.lng + this.velocity.lng);
        this.camera.lat = Math.max(-89.8, Math.min(89.8, this.camera.lat + this.velocity.lat));
        const damp = Math.pow(0.08, dt);
        this.velocity.lng *= damp;
        this.velocity.lat *= damp;
      } else {
        this.velocity.lng = 0;
        this.velocity.lat = 0;
      }
    }

    if (
      !this.hilbertPaused &&
      !this.reducedMotion &&
      !this.pointerInside &&
      this.layers.hilbert &&
      this.cells.length > 1
    ) {
      this.hilbertPhase = (this.hilbertPhase + dt * 0.16) % 1;
    }
  }

  render() {
    const ctx = this.ctx;
    ctx.save();
    ctx.scale(this.dpr, this.dpr);
    ctx.fillStyle = this.palette.space;
    ctx.fillRect(0, 0, this.width, this.height);

    if (this.projection === "3d") {
      this._render3D(ctx);
    } else {
      this._render2D(ctx);
    }
    ctx.restore();
  }

  // ---- 3D ORTHOGRAPHIC RENDERING ----

  _projectCam(p, cam) {
    return [dot(p, cam.right), dot(p, cam.up), dot(p, cam.forward)];
  }

  _strokeOpen3D(ctx, ptsXyz, cam) {
    let penDown = false;
    let prev = null;
    ctx.beginPath();
    for (let i = 0; i < ptsXyz.length; i++) {
      const c = this._projectCam(ptsXyz[i], cam);
      if (prev) {
        if (prev[2] >= 0 && c[2] >= 0) {
          if (!penDown) {
            ctx.moveTo(cam.cx + prev[0] * cam.radius, cam.cy - prev[1] * cam.radius);
            penDown = true;
          }
          ctx.lineTo(cam.cx + c[0] * cam.radius, cam.cy - c[1] * cam.radius);
        } else if (prev[2] >= 0 && c[2] < 0) {
          const t = prev[2] / (prev[2] - c[2]);
          const hx = prev[0] + (c[0] - prev[0]) * t;
          const hy = prev[1] + (c[1] - prev[1]) * t;
          const hl = Math.hypot(hx, hy) || 1;
          if (!penDown) {
            ctx.moveTo(cam.cx + prev[0] * cam.radius, cam.cy - prev[1] * cam.radius);
          }
          ctx.lineTo(cam.cx + (hx / hl) * cam.radius, cam.cy - (hy / hl) * cam.radius);
          penDown = false;
        } else if (prev[2] < 0 && c[2] >= 0) {
          const t = prev[2] / (prev[2] - c[2]);
          const hx = prev[0] + (c[0] - prev[0]) * t;
          const hy = prev[1] + (c[1] - prev[1]) * t;
          const hl = Math.hypot(hx, hy) || 1;
          ctx.moveTo(cam.cx + (hx / hl) * cam.radius, cam.cy - (hy / hl) * cam.radius);
          ctx.lineTo(cam.cx + c[0] * cam.radius, cam.cy - c[1] * cam.radius);
          penDown = true;
        }
      }
      prev = c;
    }
    ctx.stroke();
  }

  _traceClippedPolygon3D(ctx, ringXyz, cam) {
    if (ringXyz.length < 3) return false;
    const camPts = ringXyz.map((p) => this._projectCam(p, cam));
    let anyFront = false;
    let allFront = true;
    for (let i = 0; i < camPts.length; i++) {
      if (camPts[i][2] >= 0) anyFront = true;
      else allFront = false;
    }
    if (!anyFront) return false;

    if (allFront) {
      ctx.moveTo(cam.cx + camPts[0][0] * cam.radius, cam.cy - camPts[0][1] * cam.radius);
      for (let i = 1; i < camPts.length; i++) {
        ctx.lineTo(cam.cx + camPts[i][0] * cam.radius, cam.cy - camPts[i][1] * cam.radius);
      }
      ctx.closePath();
      return true;
    }

    // Sutherland-Hodgman clip against z >= 0 with limb arc closing.
    const clipped = [];
    for (let i = 0; i < camPts.length; i++) {
      const a = camPts[i];
      const b = camPts[(i + 1) % camPts.length];
      const aIn = a[2] >= 0;
      const bIn = b[2] >= 0;
      if (aIn && bIn) {
        clipped.push({ pt: b, horizon: false });
      } else if (aIn && !bIn) {
        const t = a[2] / (a[2] - b[2]);
        const hx = a[0] + (b[0] - a[0]) * t;
        const hy = a[1] + (b[1] - a[1]) * t;
        const hl = Math.hypot(hx, hy) || 1;
        clipped.push({ pt: [hx / hl, hy / hl, 0], horizon: true, exit: true });
      } else if (!aIn && bIn) {
        const t = a[2] / (a[2] - b[2]);
        const hx = a[0] + (b[0] - a[0]) * t;
        const hy = a[1] + (b[1] - a[1]) * t;
        const hl = Math.hypot(hx, hy) || 1;
        clipped.push({ pt: [hx / hl, hy / hl, 0], horizon: true, enter: true });
        clipped.push({ pt: b, horizon: false });
      }
    }
    if (clipped.length < 2) return false;

    const first = clipped[0].pt;
    ctx.moveTo(cam.cx + first[0] * cam.radius, cam.cy - first[1] * cam.radius);
    for (let i = 1; i <= clipped.length; i++) {
      const prev = clipped[i - 1];
      const cur = clipped[i % clipped.length];
      if (prev.exit && cur.enter) {
        // Trace short arc along horizon limb circle.
        const a0 = Math.atan2(-prev.pt[1], prev.pt[0]);
        let a1 = Math.atan2(-cur.pt[1], cur.pt[0]);
        let diff = a1 - a0;
        while (diff > Math.PI) diff -= Math.PI * 2;
        while (diff < -Math.PI) diff += Math.PI * 2;
        const steps = Math.max(2, Math.ceil(Math.abs(diff) / 0.12));
        for (let s = 1; s <= steps; s++) {
          const ang = a0 + (diff * s) / steps;
          ctx.lineTo(cam.cx + Math.cos(ang) * cam.radius, cam.cy + Math.sin(ang) * cam.radius);
        }
      } else {
        ctx.lineTo(cam.cx + cur.pt[0] * cam.radius, cam.cy - cur.pt[1] * cam.radius);
      }
    }
    ctx.closePath();
    return true;
  }

  _render3D(ctx) {
    const cam = this._getCameraBasis();

    // Globe sphere disc
    ctx.save();
    ctx.beginPath();
    ctx.arc(cam.cx, cam.cy, cam.radius, 0, Math.PI * 2);
    ctx.fillStyle = this.palette.ocean;
    ctx.fill();
    ctx.clip();

    // Graticule (every 30 deg, equator and antimeridian accented)
    ctx.lineWidth = 1;
    for (let lat = -60; lat <= 60; lat += 30) {
      const pts = [];
      for (let lng = -180; lng <= 180; lng += 6) {
        pts.push(latLngToXyz(lat, lng));
      }
      ctx.strokeStyle = lat === 0 ? this.palette.meridianSpecial : this.palette.graticule;
      ctx.globalAlpha = lat === 0 ? 0.55 : 0.7;
      this._strokeOpen3D(ctx, pts, cam);
    }
    for (let lng = -180; lng < 180; lng += 30) {
      const pts = [];
      for (let lat = -88; lat <= 88; lat += 6) {
        pts.push(latLngToXyz(lat, lng));
      }
      const isDateLine = lng === -180 || lng === 180;
      ctx.strokeStyle = isDateLine ? this.palette.meridianSpecial : this.palette.graticule;
      ctx.globalAlpha = isDateLine ? 0.8 : 0.7;
      ctx.setLineDash(isDateLine ? [5, 4] : []);
      this._strokeOpen3D(ctx, pts, cam);
    }
    ctx.setLineDash([]);
    ctx.globalAlpha = 1;

    // Coastlines & landmasses
    if (this.layers.coastlines) {
      ctx.fillStyle = this.palette.land;
      ctx.strokeStyle = this.palette.coast;
      ctx.lineWidth = 1.05;
      for (let i = 0; i < PREPARED_COASTLINES.length; i++) {
        ctx.beginPath();
        if (this._traceClippedPolygon3D(ctx, PREPARED_COASTLINES[i].xyz, cam)) {
          ctx.fill();
          ctx.stroke();
        }
      }
    }

    // Optional S2 6 Cube Faces boundaries
    if (this.layers.cubeFaces) {
      ctx.strokeStyle = this.palette.cubeFace;
      ctx.lineWidth = 1.25;
      ctx.globalAlpha = 0.75;
      ctx.setLineDash([6, 4]);
      for (let i = 0; i < S2_CUBE_EDGES.length; i++) {
        this._strokeOpen3D(
          ctx,
          S2_CUBE_EDGES[i].map((p) => p.xyz),
          cam
        );
      }
      ctx.setLineDash([]);
      ctx.font = `600 12px ${this.palette.fontMono}`;
      ctx.textAlign = "center";
      ctx.textBaseline = "middle";
      ctx.fillStyle = this.palette.cubeFace;
      for (const fc of S2_FACE_CENTERS) {
        const c = this._projectCam(fc.xyz, cam);
        if (c[2] > 0.12) {
          ctx.fillText(fc.label, cam.cx + c[0] * cam.radius, cam.cy - c[1] * cam.radius);
        }
      }
      ctx.globalAlpha = 1;
    }

    // Covered S2 Cells
    this._renderCells3D(ctx, cam);

    // Animated Hilbert Space-Filling Curve
    if (this.layers.hilbert && this.cells.length > 1) {
      this._renderHilbert3D(ctx, cam);
    }

    // Query Region overlay
    if (this.region) {
      this._renderRegion3D(ctx, cam);
    }

    // Inspected probe cell and crosshair
    if (this.probedCell) {
      ctx.beginPath();
      if (this._traceClippedPolygon3D(ctx, this.probedCell._subdividedXyz, cam)) {
        ctx.fillStyle = this.palette.cellActive;
        ctx.globalAlpha = 0.32;
        ctx.fill();
        ctx.strokeStyle = this.palette.cellActive;
        ctx.globalAlpha = 0.96;
        ctx.lineWidth = 2.0;
        ctx.stroke();
        ctx.globalAlpha = 1;
      }
    }
    if (this.probePoint) {
      const c = this._projectCam(latLngToXyz(this.probePoint.lat, this.probePoint.lng), cam);
      if (c[2] > 0) {
        this._drawCrosshair(ctx, cam.cx + c[0] * cam.radius, cam.cy - c[1] * cam.radius);
      }
    }

    // Subtle spherical limb depth shading inside the ocean disc
    const limbGrad = ctx.createRadialGradient(
      cam.cx - cam.radius * 0.28,
      cam.cy - cam.radius * 0.28,
      cam.radius * 0.15,
      cam.cx,
      cam.cy,
      cam.radius
    );
    limbGrad.addColorStop(0, "transparent");
    limbGrad.addColorStop(0.76, "transparent");
    limbGrad.addColorStop(1, this.palette.space);
    ctx.globalAlpha = 0.34;
    ctx.fillStyle = limbGrad;
    ctx.fillRect(cam.cx - cam.radius, cam.cy - cam.radius, cam.radius * 2, cam.radius * 2);
    ctx.globalAlpha = 1;

    ctx.restore();

    // Crisp observatory horizon limb ring + restrained instrument degree bezel
    ctx.beginPath();
    ctx.arc(cam.cx, cam.cy, cam.radius, 0, Math.PI * 2);
    ctx.strokeStyle = this.palette.rim;
    ctx.lineWidth = 1.5;
    ctx.stroke();

    if (cam.radius < Math.min(this.width, this.height) * 0.47) {
      ctx.save();
      ctx.strokeStyle = this.palette.rim;
      ctx.globalAlpha = 0.34;
      ctx.lineWidth = 1;
      const outerR = cam.radius + 9;
      ctx.beginPath();
      ctx.arc(cam.cx, cam.cy, outerR, 0, Math.PI * 2);
      ctx.stroke();
      ctx.beginPath();
      for (let deg = 0; deg < 360; deg += 10) {
        const rad = deg * DEG;
        const tickLen = deg % 30 === 0 ? 6 : 3;
        ctx.moveTo(cam.cx + Math.cos(rad) * outerR, cam.cy + Math.sin(rad) * outerR);
        ctx.lineTo(cam.cx + Math.cos(rad) * (outerR + tickLen), cam.cy + Math.sin(rad) * (outerR + tickLen));
      }
      ctx.stroke();
      ctx.restore();
    }
  }

  _renderCells3D(ctx, cam) {
    if (!this.cells.length) return;
    let minL = 30;
    let maxL = 0;
    for (const c of this.cells) {
      if (c.level < minL) minL = c.level;
      if (c.level > maxL) maxL = c.level;
    }
    const span = Math.max(1, maxL - minL);

    for (let i = 0; i < this.cells.length; i++) {
      const cell = this.cells[i];
      const isSelected = i === this.selectedCellIdx;
      const isHovered = i === this.hoveredCellIdx;
      const ratio = (cell.level - minL) / span;

      ctx.beginPath();
      if (!this._traceClippedPolygon3D(ctx, cell._subdividedXyz, cam)) continue;

      ctx.fillStyle = isSelected || isHovered ? this.palette.cellActive : this.palette.cellFill;
      ctx.globalAlpha = isSelected ? 0.44 : isHovered ? 0.34 : 0.16 + ratio * 0.16;
      ctx.fill();

      ctx.strokeStyle = isSelected || isHovered ? this.palette.cellActive : this.palette.cellStroke;
      ctx.globalAlpha = isSelected || isHovered ? 0.96 : 0.72;
      ctx.lineWidth = isSelected ? 2.1 : isHovered ? 1.7 : 1.05;
      ctx.stroke();
    }
    ctx.globalAlpha = 1;
  }

  _renderHilbert3D(ctx, cam) {
    const centers = this.cells.map((c) => c._centerXyz);
    const curve = subdivideGeodesic(centers, 3.0, false);
    ctx.strokeStyle = this.palette.hilbert;
    ctx.lineWidth = 1.75;
    ctx.globalAlpha = 0.85;
    this._strokeOpen3D(ctx, curve, cam);

    // Moving pulse along Hilbert order
    if (curve.length > 1) {
      const idx = Math.min(curve.length - 1, Math.floor(this.hilbertPhase * (curve.length - 1)));
      const c = this._projectCam(curve[idx], cam);
      if (c[2] > 0) {
        ctx.globalAlpha = 1;
        ctx.fillStyle = this.palette.hilbert;
        ctx.beginPath();
        ctx.arc(cam.cx + c[0] * cam.radius, cam.cy - c[1] * cam.radius, 4.2, 0, Math.PI * 2);
        ctx.fill();
      }
    }
    ctx.globalAlpha = 1;
  }

  _renderRegion3D(ctx, cam) {
    const r = this.region;
    ctx.strokeStyle = this.palette.region;
    ctx.fillStyle = this.palette.region;
    ctx.lineWidth = 2.0;

    if (r.type === "cap") {
      const { ringXyz } = sampleCapBoundary(r.lat, r.lng, r.radiusKm, 144);
      ctx.beginPath();
      if (this._traceClippedPolygon3D(ctx, ringXyz, cam)) {
        ctx.globalAlpha = 0.12;
        ctx.fill();
        ctx.globalAlpha = 0.95;
        ctx.stroke();
      }
      const centerCam = this._projectCam(latLngToXyz(r.lat, r.lng), cam);
      if (centerCam[2] > 0) {
        ctx.globalAlpha = 1;
        ctx.beginPath();
        ctx.arc(
          cam.cx + centerCam[0] * cam.radius,
          cam.cy - centerCam[1] * cam.radius,
          3.5,
          0,
          Math.PI * 2
        );
        ctx.fill();
      }
    } else if (r.type === "rect") {
      const ringXyz = this._sampleRectXyz(r.swLat, r.swLng, r.neLat, r.neLng);
      ctx.beginPath();
      if (this._traceClippedPolygon3D(ctx, ringXyz, cam)) {
        ctx.globalAlpha = 0.12;
        ctx.fill();
        ctx.globalAlpha = 0.95;
        ctx.stroke();
      }
    } else if (r.type === "polygon") {
      const rings = r.rings || [];
      if (rings.length) {
        ctx.beginPath();
        let anyDrawn = false;
        for (const ring of rings) {
          if (ring.length < 3) continue;
          const sub = subdivideGeodesic(
            ring.map(([lat, lng]) => latLngToXyz(lat, lng)),
            2.5,
            true
          );
          if (this._traceClippedPolygon3D(ctx, sub, cam)) anyDrawn = true;
        }
        if (anyDrawn) {
          ctx.globalAlpha = 0.14;
          ctx.fill("evenodd");
          ctx.globalAlpha = 0.95;
          ctx.stroke();
        }
        // Vertex markers on outer shell
        ctx.globalAlpha = 1;
        for (const [lat, lng] of rings[0]) {
          const c = this._projectCam(latLngToXyz(lat, lng), cam);
          if (c[2] > 0) {
            ctx.beginPath();
            ctx.arc(cam.cx + c[0] * cam.radius, cam.cy - c[1] * cam.radius, 3.0, 0, Math.PI * 2);
            ctx.fill();
          }
        }
      }
    } else if (r.type === "route") {
      const geom = sampleRouteGeometry(r.aLat, r.aLng, r.bLat, r.bLng, r.corridorKm, 72);
      ctx.beginPath();
      if (this._traceClippedPolygon3D(ctx, geom.corridorXyz, cam)) {
        ctx.globalAlpha = 0.12;
        ctx.fill();
        ctx.globalAlpha = 0.7;
        ctx.lineWidth = 1.4;
        ctx.setLineDash([5, 4]);
        ctx.stroke();
        ctx.setLineDash([]);
      }
      ctx.globalAlpha = 0.98;
      ctx.lineWidth = 2.4;
      this._strokeOpen3D(ctx, geom.arcXyz, cam);
      for (const pt of [
        [r.aLat, r.aLng],
        [r.bLat, r.bLng],
      ]) {
        const c = this._projectCam(latLngToXyz(pt[0], pt[1]), cam);
        if (c[2] > 0) {
          ctx.beginPath();
          ctx.arc(cam.cx + c[0] * cam.radius, cam.cy - c[1] * cam.radius, 4.2, 0, Math.PI * 2);
          ctx.fill();
        }
      }
    }
    ctx.globalAlpha = 1;
  }

  _sampleRectXyz(swLat, swLng, neLat, neLng) {
    const pts = [];
    const spanLng = swLng <= neLng ? neLng - swLng : 360 - (swLng - neLng);
    const stepsLng = Math.max(8, Math.ceil(spanLng / 2.5));
    const stepsLat = Math.max(6, Math.ceil(Math.abs(neLat - swLat) / 2.5));
    for (let i = 0; i < stepsLng; i++) {
      pts.push(latLngToXyz(swLat, wrapLng(swLng + (spanLng * i) / stepsLng)));
    }
    for (let i = 0; i < stepsLat; i++) {
      pts.push(latLngToXyz(swLat + ((neLat - swLat) * i) / stepsLat, neLng));
    }
    for (let i = 0; i < stepsLng; i++) {
      pts.push(latLngToXyz(neLat, wrapLng(neLng - (spanLng * i) / stepsLng)));
    }
    for (let i = 0; i < stepsLat; i++) {
      pts.push(latLngToXyz(neLat - ((neLat - swLat) * i) / stepsLat, swLng));
    }
    return pts;
  }

  // ---- 2D EQUIRECTANGULAR RENDERING ----

  _render2D(ctx) {
    const box = this._get2DBox();
    ctx.save();
    ctx.beginPath();
    ctx.rect(box.x0, box.y0, box.mapW, box.mapH);
    ctx.fillStyle = this.palette.ocean;
    ctx.fill();
    ctx.clip();

    // Graticule
    ctx.lineWidth = 1;
    for (let lat = -60; lat <= 60; lat += 30) {
      const [, y] = this.project2D(lat, 0, box);
      ctx.strokeStyle = lat === 0 ? this.palette.meridianSpecial : this.palette.graticule;
      ctx.globalAlpha = lat === 0 ? 0.6 : 0.75;
      ctx.beginPath();
      ctx.moveTo(box.x0, y);
      ctx.lineTo(box.x0 + box.mapW, y);
      ctx.stroke();
    }
    for (let lng = -150; lng <= 150; lng += 30) {
      const [x] = this.project2D(0, lng, box);
      ctx.strokeStyle = this.palette.graticule;
      ctx.globalAlpha = 0.75;
      ctx.beginPath();
      ctx.moveTo(x, box.y0);
      ctx.lineTo(x, box.y0 + box.mapH);
      ctx.stroke();
    }
    ctx.globalAlpha = 1;

    // Coastlines (antimeridian-safe, Antarctica closed cleanly along -90 deg)
    if (this.layers.coastlines) {
      ctx.fillStyle = this.palette.land;
      ctx.strokeStyle = this.palette.coast;
      ctx.lineWidth = 1.0;
      for (const item of PREPARED_COASTLINES) {
        if (item.isAntarctica) {
          ctx.beginPath();
          const first = this.project2D(-90, -180, box);
          ctx.moveTo(first[0], first[1]);
          for (const [lng, lat] of item.ring) {
            const [sx, sy] = this.project2D(lat, lng, box);
            ctx.lineTo(sx, sy);
          }
          const last = this.project2D(-90, 180, box);
          ctx.lineTo(last[0], last[1]);
          ctx.closePath();
          ctx.fill();
          ctx.stroke();
        } else {
          ctx.beginPath();
          for (let i = 0; i < item.ring.length; i++) {
            const [lng, lat] = item.ring[i];
            const [sx, sy] = this.project2D(lat, lng, box);
            if (i === 0) ctx.moveTo(sx, sy);
            else ctx.lineTo(sx, sy);
          }
          ctx.closePath();
          ctx.fill();
          ctx.stroke();
        }
      }
    }

    // S2 Cube Faces in 2D
    if (this.layers.cubeFaces) {
      ctx.strokeStyle = this.palette.cubeFace;
      ctx.lineWidth = 1.2;
      ctx.globalAlpha = 0.75;
      ctx.setLineDash([6, 4]);
      for (const edge of S2_CUBE_EDGES) {
        const segs = splitOpenFor2D(edge.map((p) => p.ll));
        for (const seg of segs) {
          ctx.beginPath();
          for (let i = 0; i < seg.length; i++) {
            const [sx, sy] = this.project2D(seg[i][1], seg[i][0], box);
            if (i === 0) ctx.moveTo(sx, sy);
            else ctx.lineTo(sx, sy);
          }
          ctx.stroke();
        }
      }
      ctx.setLineDash([]);
      ctx.font = `600 12px ${this.palette.fontMono}`;
      ctx.textAlign = "center";
      ctx.textBaseline = "middle";
      ctx.fillStyle = this.palette.cubeFace;
      for (const fc of S2_FACE_CENTERS) {
        const [sx, sy] = this.project2D(fc.ll[0], fc.ll[1], box);
        ctx.fillText(fc.label, sx, sy);
      }
      ctx.globalAlpha = 1;
    }

    // Covered S2 Cells (split cleanly across antimeridian)
    this._renderCells2D(ctx, box);

    // Hilbert Curve in 2D (split cleanly across antimeridian)
    if (this.layers.hilbert && this.cells.length > 1) {
      const centers = this.cells.map((c) => c._centerXyz);
      const curveLl = subdivideGeodesic(centers, 3.0, false).map(xyzToLatLng);
      const segs = splitOpenFor2D(curveLl);
      ctx.strokeStyle = this.palette.hilbert;
      ctx.lineWidth = 1.7;
      ctx.globalAlpha = 0.85;
      for (const seg of segs) {
        ctx.beginPath();
        for (let i = 0; i < seg.length; i++) {
          const [sx, sy] = this.project2D(seg[i][1], seg[i][0], box);
          if (i === 0) ctx.moveTo(sx, sy);
          else ctx.lineTo(sx, sy);
        }
        ctx.stroke();
      }
      const idx = Math.min(curveLl.length - 1, Math.floor(this.hilbertPhase * (curveLl.length - 1)));
      const [px, py] = this.project2D(curveLl[idx][0], curveLl[idx][1], box);
      ctx.globalAlpha = 1;
      ctx.fillStyle = this.palette.hilbert;
      ctx.beginPath();
      ctx.arc(px, py, 4.0, 0, Math.PI * 2);
      ctx.fill();
    }

    // Query Region in 2D
    if (this.region) {
      this._renderRegion2D(ctx, box);
    }

    // Probe cell and crosshair
    if (this.probedCell) {
      const pieces = splitRingFor2D(this.probedCell._subdividedLatLng);
      for (const poly of pieces) {
        ctx.beginPath();
        for (let k = 0; k < poly.length; k++) {
          const [sx, sy] = this.project2D(poly[k][1], poly[k][0], box);
          if (k === 0) ctx.moveTo(sx, sy);
          else ctx.lineTo(sx, sy);
        }
        ctx.closePath();
        ctx.fillStyle = this.palette.cellActive;
        ctx.globalAlpha = 0.32;
        ctx.fill();
        ctx.strokeStyle = this.palette.cellActive;
        ctx.globalAlpha = 0.96;
        ctx.lineWidth = 2.0;
        ctx.stroke();
      }
      ctx.globalAlpha = 1;
    }
    if (this.probePoint) {
      const [px, py] = this.project2D(this.probePoint.lat, this.probePoint.lng, box);
      this._drawCrosshair(ctx, px, py);
    }

    ctx.restore();

    // Map frame border (highlights +/-180 deg antimeridian edges)
    ctx.strokeStyle = this.palette.rim;
    ctx.lineWidth = 1.25;
    ctx.strokeRect(box.x0, box.y0, box.mapW, box.mapH);
  }

  _renderCells2D(ctx, box) {
    if (!this.cells.length) return;
    let minL = 30;
    let maxL = 0;
    for (const c of this.cells) {
      if (c.level < minL) minL = c.level;
      if (c.level > maxL) maxL = c.level;
    }
    const span = Math.max(1, maxL - minL);

    for (let i = 0; i < this.cells.length; i++) {
      const cell = this.cells[i];
      const isSelected = i === this.selectedCellIdx;
      const isHovered = i === this.hoveredCellIdx;
      const ratio = (cell.level - minL) / span;
      const pieces = splitRingFor2D(cell._subdividedLatLng);

      for (const poly of pieces) {
        ctx.beginPath();
        for (let k = 0; k < poly.length; k++) {
          const [sx, sy] = this.project2D(poly[k][1], poly[k][0], box);
          if (k === 0) ctx.moveTo(sx, sy);
          else ctx.lineTo(sx, sy);
        }
        ctx.closePath();

        ctx.fillStyle = isSelected || isHovered ? this.palette.cellActive : this.palette.cellFill;
        ctx.globalAlpha = isSelected ? 0.44 : isHovered ? 0.34 : 0.16 + ratio * 0.16;
        ctx.fill();

        ctx.strokeStyle = isSelected || isHovered ? this.palette.cellActive : this.palette.cellStroke;
        ctx.globalAlpha = isSelected || isHovered ? 0.96 : 0.72;
        ctx.lineWidth = isSelected ? 2.0 : isHovered ? 1.6 : 1.0;
        ctx.stroke();
      }
    }
    ctx.globalAlpha = 1;
  }

  _renderRegion2D(ctx, box) {
    const r = this.region;
    ctx.strokeStyle = this.palette.region;
    ctx.fillStyle = this.palette.region;
    ctx.lineWidth = 2.0;

    if (r.type === "cap") {
      const { ringLatLng } = sampleCapBoundary(r.lat, r.lng, r.radiusKm, 160);
      const pieces = splitRingFor2D(ringLatLng);
      for (const poly of pieces) {
        ctx.beginPath();
        for (let i = 0; i < poly.length; i++) {
          const [sx, sy] = this.project2D(poly[i][1], poly[i][0], box);
          if (i === 0) ctx.moveTo(sx, sy);
          else ctx.lineTo(sx, sy);
        }
        ctx.closePath();
        ctx.globalAlpha = 0.14;
        ctx.fill();
        ctx.globalAlpha = 0.95;
        ctx.stroke();
      }
    } else if (r.type === "rect") {
      // Split antimeridian-wrapping rect cleanly into two pieces without horizontal streaks.
      const ranges =
        r.swLng <= r.neLng
          ? [[r.swLng, r.neLng]]
          : [
              [r.swLng, 180],
              [-180, r.neLng],
            ];
      for (const [lo, hi] of ranges) {
        const [x0, y0] = this.project2D(r.neLat, lo, box);
        const [x1, y1] = this.project2D(r.swLat, hi, box);
        ctx.globalAlpha = 0.14;
        ctx.fillRect(x0, y0, x1 - x0, y1 - y0);
        ctx.globalAlpha = 0.95;
        ctx.strokeRect(x0, y0, x1 - x0, y1 - y0);
      }
    } else if (r.type === "polygon") {
      const rings = r.rings || [];
      if (rings.length) {
        ctx.beginPath();
        for (const ring of rings) {
          if (ring.length < 3) continue;
          const sub = subdivideGeodesic(
            ring.map(([lat, lng]) => latLngToXyz(lat, lng)),
            2.5,
            true
          ).map(xyzToLatLng);
          const pieces = splitRingFor2D(sub);
          for (const poly of pieces) {
            for (let i = 0; i < poly.length; i++) {
              const [sx, sy] = this.project2D(poly[i][1], poly[i][0], box);
              if (i === 0) ctx.moveTo(sx, sy);
              else ctx.lineTo(sx, sy);
            }
            ctx.closePath();
          }
        }
        ctx.globalAlpha = 0.14;
        ctx.fill("evenodd");
        ctx.globalAlpha = 0.95;
        ctx.stroke();
      }
    } else if (r.type === "route") {
      const geom = sampleRouteGeometry(r.aLat, r.aLng, r.bLat, r.bLng, r.corridorKm, 72);
      const pieces = splitRingFor2D(geom.corridorLatLng);
      for (const poly of pieces) {
        ctx.beginPath();
        for (let i = 0; i < poly.length; i++) {
          const [sx, sy] = this.project2D(poly[i][1], poly[i][0], box);
          if (i === 0) ctx.moveTo(sx, sy);
          else ctx.lineTo(sx, sy);
        }
        ctx.closePath();
        ctx.globalAlpha = 0.12;
        ctx.fill();
        ctx.globalAlpha = 0.7;
        ctx.lineWidth = 1.4;
        ctx.setLineDash([5, 4]);
        ctx.stroke();
        ctx.setLineDash([]);
      }
      const segs = splitOpenFor2D(geom.arcLatLng);
      ctx.globalAlpha = 0.98;
      ctx.lineWidth = 2.4;
      for (const seg of segs) {
        ctx.beginPath();
        for (let i = 0; i < seg.length; i++) {
          const [sx, sy] = this.project2D(seg[i][1], seg[i][0], box);
          if (i === 0) ctx.moveTo(sx, sy);
          else ctx.lineTo(sx, sy);
        }
        ctx.stroke();
      }
      for (const [lat, lng] of [
        [r.aLat, r.aLng],
        [r.bLat, r.bLng],
      ]) {
        const [sx, sy] = this.project2D(lat, lng, box);
        ctx.beginPath();
        ctx.arc(sx, sy, 4.0, 0, Math.PI * 2);
        ctx.fill();
      }
    }
    ctx.globalAlpha = 1;
  }

  _drawCrosshair(ctx, x, y) {
    ctx.save();
    ctx.strokeStyle = this.palette.probe;
    ctx.lineWidth = 1.5;
    ctx.beginPath();
    ctx.arc(x, y, 7, 0, Math.PI * 2);
    ctx.moveTo(x - 11, y);
    ctx.lineTo(x - 4, y);
    ctx.moveTo(x + 4, y);
    ctx.lineTo(x + 11, y);
    ctx.moveTo(x, y - 11);
    ctx.lineTo(x, y - 4);
    ctx.moveTo(x, y + 4);
    ctx.lineTo(x, y + 11);
    ctx.stroke();
    ctx.restore();
  }
}
