// High-DPI HTML5 Canvas renderer for MoonS2 Cartographic Observatory.
// Supports 3D Orthographic Globe and 2D Equirectangular Map with horizon arc
// classification, ordered antimeridian/polar cutting, all 12 S2 cube-face edges,
// oriented unit-normal cell picking, and on-demand cached rendering.

import { WORLD_COASTLINE_FEATURES } from "./world_coastlines.js";

const DEG = Math.PI / 180;
const RAD = 180 / Math.PI;
const EARTH_RADIUS_KM = 6371.01;
const MASK_64 = 0xffffffffffffffffn;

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

function faceUvToCorner(face, u, v) {
  switch (face) {
    case 0: return [1, u, v];
    case 1: return [-u, 1, v];
    case 2: return [-u, -v, 1];
    case 3: return [-1, -v, -u];
    case 4: return [v, -1, -u];
    default: return [v, u, -1];
  }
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

export function wrapLng(lng) {
  let x = (((lng + 180) % 360) + 360) % 360 - 180;
  if (x === -180 && lng > 0) x = 180;
  return x;
}

function isAntipodal(a, b) {
  return dot(a, b) <= -1 + 1e-9;
}

function slerpSafe(a, b, t) {
  const d = Math.max(-1, Math.min(1, dot(a, b)));
  if (d <= -1 + 1e-9) return null;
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
    if (isAntipodal(a, b)) continue;
    const angleDeg = Math.acos(Math.max(-1, Math.min(1, dot(a, b)))) * RAD;
    const steps = Math.max(1, Math.ceil(angleDeg / maxStepDeg));
    for (let s = 0; s < steps; s++) {
      const pt = s === 0 ? a : slerpSafe(a, b, s / steps);
      if (pt) out.push(pt);
    }
  }
  if (!closed && pointsXyz.length > 0) {
    out.push(pointsXyz[pointsXyz.length - 1]);
  }
  return out;
}

// Compute 64-bit S2CellId range_min / range_max to detect true S2 curve contiguity (B14).
function parseCellIdBigInt(idHex) {
  const clean = String(idHex || "").replace(/^0x/i, "").trim();
  if (!/^[0-9a-fA-F]{16}$/.test(clean)) return null;
  return BigInt(`0x${clean}`);
}

function areCellsContiguous(idA, idB) {
  if (idA === null || idB === null || idA >= idB) return false;
  const lsbA = idA & ((~idA + 1n) & MASK_64);
  const lsbB = idB & ((~idB + 1n) & MASK_64);
  const maxA = (idA | (lsbA - 1n)) & MASK_64;
  const minB = (idB - (lsbB - 1n)) & MASK_64;
  return maxA + 2n === minB;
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
  return { ringXyz, ringLatLng, center, cosA, alpha };
}

// Build great-circle route centerline and spherical capsule boundary at halfWidthKm from route (B15, M08).
export function sampleRouteGeometry(aLat, aLng, bLat, bLng, halfWidthKm, steps = 72) {
  const pA = latLngToXyz(aLat, aLng);
  const pB = latLngToXyz(bLat, bLng);
  const d = dot(pA, pB);

  // Guard antipodal route (M08)
  if (d <= -1 + 1e-9) {
    return {
      invalid: true,
      arcXyz: [],
      arcLatLng: [],
      corridorXyz: [],
      corridorLatLng: [],
      containsPoint: () => false,
    };
  }

  // Coincident endpoints collapse cleanly to a spherical cap around pA (M08)
  if (d >= 1 - 1e-11) {
    const cap = sampleCapBoundary(aLat, aLng, Math.max(1, halfWidthKm), 96);
    return {
      invalid: false,
      arcXyz: [pA],
      arcLatLng: [[aLat, aLng]],
      corridorXyz: cap.ringXyz,
      corridorLatLng: cap.ringLatLng,
      containsPoint: (p) => dot(p, pA) >= cap.cosA,
    };
  }

  const arcXyz = [];
  const arcLatLng = [];
  for (let i = 0; i <= steps; i++) {
    const p = slerpSafe(pA, pB, i / steps);
    if (p) {
      arcXyz.push(p);
      arcLatLng.push(xyzToLatLng(p));
    }
  }
  const offsetRad = Math.min(Math.PI * 0.49, Math.max(1e-4, halfWidthKm / EARTH_RADIUS_KM));
  const cosO = Math.cos(offsetRad);
  const sinO = Math.sin(offsetRad);
  const normal = normalize(cross(pA, pB));

  const leftSide = [];
  const rightSide = [];
  for (let i = 0; i < arcXyz.length; i++) {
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
    const dAUnit = normalize([
      -normal[0] * c - tanA[0] * s,
      -normal[1] * c - tanA[1] * s,
      -normal[2] * c - tanA[2] * s,
    ]);
    startCap.push([
      pA[0] * cosO + dAUnit[0] * sinO,
      pA[1] * cosO + dAUnit[1] * sinO,
      pA[2] * cosO + dAUnit[2] * sinO,
    ]);
  }
  const corridorXyz = [...leftSide, ...endCap, ...rightSide.reverse(), ...startCap];
  const corridorLatLng = corridorXyz.map(xyzToLatLng);

  const containsPoint = (p) => {
    // Distance from p to geodesic segment (pA, pB)
    const sinDist = Math.abs(dot(p, normal));
    const proj = [
      p[0] - dot(p, normal) * normal[0],
      p[1] - dot(p, normal) * normal[1],
      p[2] - dot(p, normal) * normal[2],
    ];
    const onArc = dot(cross(normal, pA), proj) >= 0 && dot(cross(pB, normal), proj) >= 0;
    if (onArc) {
      return sinDist <= sinO && dot(p, arcXyz[Math.floor(arcXyz.length / 2)]) > -0.5;
    }
    return dot(p, pA) >= cosO || dot(p, pB) >= cosO;
  };

  return { invalid: false, arcXyz, arcLatLng, corridorXyz, corridorLatLng, containsPoint };
}

// Compute spherical point-in-ring parity using a deterministic reference point.
// Computes signed solid angle around a non-coplanar ray (exact for small/medium/polar rings).
function pointInSphericalRing(p, ringXyz, poleInsideRef) {
  if (ringXyz.length < 3) return false;
  // Use north pole [0,0,1] or south pole [0,0,-1] as reference with known inclusion.
  // Ray from ref to p: count spherical crossings with each edge (a, b).
  const ref = [0, 0, 1];
  if (Math.abs(p[2] - 1) < 1e-10) return Boolean(poleInsideRef);
  let inside = Boolean(poleInsideRef);
  for (let i = 0; i < ringXyz.length; i++) {
    const a = ringXyz[i];
    const b = ringXyz[(i + 1) % ringXyz.length];
    if (sphericalSegmentsCross(ref, p, a, b)) {
      inside = !inside;
    }
  }
  return inside;
}

function sphericalSegmentsCross(a, b, c, d) {
  const ab = cross(a, b);
  const cd = cross(c, d);
  if (Math.hypot(ab[0], ab[1], ab[2]) < 1e-12 || Math.hypot(cd[0], cd[1], cd[2]) < 1e-12) {
    return false;
  }
  const s1 = dot(ab, c);
  const s2 = dot(ab, d);
  if ((s1 > 0 && s2 > 0) || (s1 < 0 && s2 < 0)) return false;
  if (s1 === 0 && s2 === 0) return false;
  const s3 = dot(cd, a);
  const s4 = dot(cd, b);
  if ((s3 > 0 && s4 > 0) || (s3 < 0 && s4 < 0)) return false;
  if (s3 === 0 && s4 === 0) return false;
  // Require proper intersection hemisphere agreement
  const x = cross(ab, cd);
  const refMid = [a[0] + b[0] + c[0] + d[0], a[1] + b[1] + c[1] + d[1], a[2] + b[2] + c[2] + d[2]];
  const sign = dot(x, refMid) >= 0 ? 1 : -1;
  const ix = [x[0] * sign, x[1] * sign, x[2] * sign];
  const nAb = cross(a, ix);
  const nIb = cross(ix, b);
  const nCd = cross(c, ix);
  const nId = cross(ix, d);
  return dot(nAb, ab) >= -1e-12 && dot(nIb, ab) >= -1e-12 && dot(nCd, cd) >= -1e-12 && dot(nId, cd) >= -1e-12;
}

// Determine whether North Pole [0, 0, 1] is enclosed by a closed spherical ring using
// exact azimuth winding around the Z axis (signed longitude turn / 2*pi).
function ringEnclosesPole(latLngRing, north = true) {
  if (latLngRing.length < 3) return false;
  let totalTurn = 0;
  for (let i = 0; i < latLngRing.length; i++) {
    const [, lng0] = latLngRing[i];
    const [, lng1] = latLngRing[(i + 1) % latLngRing.length];
    let d = lng1 - lng0;
    while (d > 180) d -= 360;
    while (d < -180) d += 360;
    totalTurn += d;
  }
  if (Math.abs(totalTurn) < 180) return false;
  // Verify hemisphere by checking average signed z of unit-sphere vertices
  let sumZ = 0;
  for (const [lat] of latLngRing) sumZ += Math.sin(lat * DEG);
  return north ? sumZ > 0 : sumZ < 0;
}

// Build ALL 12 unique edges of the 6 S2 cube faces by enumerating all 4 edges on all 6 faces
// and deduplicating by canonical integer cube corners in {-1, +1}^3 (B09).
export const S2_CUBE_GRAPH = (() => {
  const edges = [];
  const seen = new Set();
  const vertexDegrees = new Map();
  const faceCorners = [
    [-1, -1],
    [1, -1],
    [1, 1],
    [-1, 1],
  ];
  for (let f = 0; f < 6; f++) {
    for (let e = 0; e < 4; e++) {
      const [u0, v0] = faceCorners[e];
      const [u1, v1] = faceCorners[(e + 1) % 4];
      const c0 = faceUvToCorner(f, u0, v0);
      const c1 = faceUvToCorner(f, u1, v1);
      const k0 = c0.join(",");
      const k1 = c1.join(",");
      const key = k0 < k1 ? `${k0}|${k1}` : `${k1}|${k0}`;
      if (seen.has(key)) continue;
      seen.add(key);
      vertexDegrees.set(k0, (vertexDegrees.get(k0) || 0) + 1);
      vertexDegrees.set(k1, (vertexDegrees.get(k1) || 0) + 1);
      const pts = [];
      const steps = 28;
      for (let i = 0; i <= steps; i++) {
        const t = i / steps;
        const p = faceUvToXyz(f, u0 + (u1 - u0) * t, v0 + (v1 - v0) * t);
        pts.push({ xyz: p, ll: xyzToLatLng(p) });
      }
      edges.push(pts);
    }
  }
  return {
    edges,
    vertexCount: vertexDegrees.size,
    vertexDegrees: Array.from(vertexDegrees.values()),
  };
})();

const S2_CUBE_EDGES = S2_CUBE_GRAPH.edges;

const S2_FACE_CENTERS = [0, 1, 2, 3, 4, 5].map((face) => {
  const xyz = faceUvToXyz(face, 0, 0);
  return { face, label: `F${face}`, xyz, ll: xyzToLatLng(xyz) };
});

// 1D Sutherland-Hodgman clip of unwrapped [lng, lat] polygon to [minX, maxX].
function clipPolyX(poly, minX, maxX) {
  let pts = poly;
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

// Split an open or closed [lat, lng] path cleanly at +/-180 deg antimeridian crossings (B11, M12).
// Returns array of [lng, lat] polylines that NEVER jump across the 2D map.
export function splitEdgesFor2D(latLngPts, closed = false) {
  if (latLngPts.length < 2) return [];
  const count = closed ? latLngPts.length : latLngPts.length - 1;
  const segments = [];
  let cur = [[wrapLng(latLngPts[0][1]), latLngPts[0][0]]];
  for (let i = 0; i < count; i++) {
    const [lat0, rawLng0] = latLngPts[i];
    const [lat1, rawLng1] = latLngPts[(i + 1) % latLngPts.length];
    const lng0 = wrapLng(rawLng0);
    const lng1 = wrapLng(rawLng1);
    const dLng = lng1 - lng0;
    if (Math.abs(dLng) > 180) {
      const sign = dLng > 0 ? -1 : 1;
      const edge0 = sign * 180;
      const edge1 = -edge0;
      const span = lng1 + sign * 360 - lng0;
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

// Build ordered 2D fill polygons for an arbitrary closed [lat, lng] ring (B11).
// Preserves exact traversal order (no longitude sorting), cuts cleanly at +/-180 deg,
// and closes polar-enclosing rings through the enclosed pole ONLY for fill.
function buildFillPolygonsFor2D(latLngRing, poleFlag = 0) {
  if (latLngRing.length < 3) return [];
  let pole = poleFlag; // +1 = North Pole enclosed, -1 = South Pole enclosed, 0 = detect
  if (pole === 0) {
    if (ringEnclosesPole(latLngRing, true)) pole = 1;
    else if (ringEnclosesPole(latLngRing, false)) pole = -1;
  }

  if (pole !== 0) {
    // Preserve exact ring traversal order across the +/-180 seam (B11)!
    const poleLat = pole > 0 ? 90 : -90;
    const segs = splitEdgesFor2D(latLngRing, true);
    if (!segs.length) return [];
    // Merge segments whose end touches the start of the first segment (seam wrap)
    if (segs.length > 1) {
      const first = segs[0];
      const last = segs[segs.length - 1];
      const endPt = last[last.length - 1];
      const startPt = first[0];
      if (Math.abs(endPt[0] - startPt[0]) < 1e-6 && Math.abs(endPt[1] - startPt[1]) < 1e-6) {
        segs[0] = [...last.slice(0, -1), ...first];
        segs.pop();
      }
    }
    // Close each seam-to-seam chain cleanly through the enclosed pole along [-180, +180].
    const polys = [];
    for (const seg of segs) {
      if (seg.length < 2) continue;
      const startX = seg[0][0];
      const endX = seg[seg.length - 1][0];
      polys.push([...seg, [endX, poleLat], [startX, poleLat]]);
    }
    return polys;
  }

  // Ordinary (non-polar) ring: unwrap continuously and clip to [-180, 180] across wrap shifts.
  const unwrapped = [];
  let prevLng = wrapLng(latLngRing[0][1]);
  unwrapped.push([prevLng, latLngRing[0][0]]);
  for (let i = 1; i < latLngRing.length; i++) {
    let lng = wrapLng(latLngRing[i][1]);
    while (lng - prevLng > 180) lng -= 360;
    while (lng - prevLng < -180) lng += 360;
    unwrapped.push([lng, latLngRing[i][0]]);
    prevLng = lng;
  }
  const pieces = [];
  for (const shift of [-360, 0, 360]) {
    const shifted = unwrapped.map(([lng, lat]) => [lng + shift, lat]);
    const clipped = clipPolyX(shifted, -180, 180);
    if (clipped.length >= 3) pieces.push(clipped);
  }
  return pieces;
}

// Precompute world coastline rings with explicit metadata and ordered 2D seam cuts (M12).
const PREPARED_COASTLINES = WORLD_COASTLINE_FEATURES.map((feat) => {
  const latLng = feat.points.map(([lng, lat]) => [lat, lng]);
  const xyz = feat.points.map(([lng, lat]) => latLngToXyz(lat, lng));
  if (feat.kind === "polar_south") {
    const fill2D = [
      [[-180, -90], ...feat.points, [180, -90]],
    ];
    const stroke2D = [feat.points];
    return {
      id: feat.id,
      kind: feat.kind,
      xyz,
      latLng,
      fill2D,
      stroke2D,
      containsPoint: (p) => pointInSphericalRing(p, xyz, false),
    };
  }
  const northPole = ringEnclosesPole(latLng, true);
  const fill2D = buildFillPolygonsFor2D(latLng, northPole ? 1 : 0);
  const stroke2D = splitEdgesFor2D(latLng, true);
  return {
    id: feat.id,
    kind: feat.kind,
    xyz,
    latLng,
    fill2D,
    stroke2D,
    containsPoint: (p) => pointInSphericalRing(p, xyz, northPole),
  };
});

// Precompute unit-normal inward half-space edges for exact, antipode-safe S2 cell picking (B07).
function buildOrientedCellNormals(vertsXyz, centerXyz) {
  const n = vertsXyz.length;
  const normals = [];
  for (let i = 0; i < n; i++) {
    const a = vertsXyz[i];
    const b = vertsXyz[(i + 1) % n];
    let edgeN = cross(a, b);
    const len = Math.hypot(edgeN[0], edgeN[1], edgeN[2]);
    if (len < 1e-15) continue;
    edgeN = [edgeN[0] / len, edgeN[1] / len, edgeN[2] / len];
    if (dot(edgeN, centerXyz) < 0) {
      edgeN = [-edgeN[0], -edgeN[1], -edgeN[2]];
    }
    normals.push(edgeN);
  }
  return normals;
}

// Antipode-safe, scale-aware spherical quad containment test using unit inward normals (B07).
export function pointInOrientedCell(p, cell) {
  if (!cell || !cell._edgeNormals || cell._edgeNormals.length < 3) return false;
  // Same-hemisphere guard immediately rejects the antipode.
  if (dot(p, cell._centerXyz) <= 0) return false;
  for (let i = 0; i < cell._edgeNormals.length; i++) {
    if (dot(cell._edgeNormals[i], p) < -1e-11) return false;
  }
  return true;
}

export class GlobeRenderer {
  constructor(canvas, callbacks = {}) {
    this.canvas = canvas;
    this.ctx = canvas.getContext("2d");
    this.callbacks = callbacks;

    this.projection = "3d"; // "3d" | "2d"
    this.camera = { lng: 20.0, lat: 86.0, zoom: 1.04 };
    this.pan2d = { x: 0, y: 0, zoom: 1.0 };
    // Frame-rate-independent velocity in degrees/sec (M09)
    this.velocity = { lngPerSec: 0, latPerSec: 0 };
    this.flyAnim = null;

    this.layers = {
      hilbert: true,
      cubeFaces: false,
      coastlines: true,
    };

    this.region = null;
    this._regionCache = null;
    this.cells = [];
    this._orderPathCache = null;
    this.hoveredCellIdx = -1;
    this.selectedCellIdx = -1;
    this.probePoint = null;
    this.indexDemo = null;
    this.probedCell = null;

    this.hilbertPaused = false;
    this.hilbertPhase = 0;
    this.pointerInside = false;
    this.reducedMotion = window.matchMedia("(prefers-reduced-motion: reduce)").matches;
    this.palette = {};

    // Active pointer tracking for safe multi-touch & pointercancel cleanup (N04)
    this.activePointerId = null;
    this.dragMoved = false;
    this.pointerDownPos = { x: 0, y: 0 };
    this.lastPointerPos = { x: 0, y: 0 };
    this.lastPointerTime = 0;

    this.lastFrameTime = performance.now();
    this.rafId = 0;
    this._pulseTimerId = 0;
    this._dirty = true;
    this._disposed = false;
    this._isVisible = true;
    this._renderCount = 0;

    this.width = 800;
    this.height = 600;
    this.dpr = Math.min(window.devicePixelRatio || 1, 2);

    this._boundHandlers = {};
    this.refreshPalette();
    this._bindEvents();
    this.resize();
    this._requestRender();
  }

  refreshPalette() {
    const styles = getComputedStyle(document.documentElement);
    const get = (name) => styles.getPropertyValue(name).trim();
    this.palette = {
      space: get("--globe-space"),
      ocean: get("--globe-ocean"),
      oceanLit: get("--globe-ocean-lit") || get("--globe-ocean"),
      atmosphere: get("--globe-atmosphere") || get("--globe-rim"),
      land: get("--globe-land"),
      landShadow: get("--globe-land-shadow") || get("--globe-space"),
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
      demoPoly: get("--globe-demo-poly") || get("--globe-cube-face"),
      demoWindow: get("--globe-demo-window") || get("--color-ink"),
      paper: get("--color-paper"),
      paper2: get("--color-paper-2"),
      accent: get("--color-accent"),
      ink: get("--color-ink"),
      muted: get("--color-muted"),
      fontMono: get("--font-outlier"),
      fontBody: get("--font-body"),
    };
    this._requestRender();
  }

  getActiveZoom() {
    return this.projection === "2d" ? this.pan2d.zoom : this.camera.zoom;
  }

  setProjection(proj) {
    this.projection = proj === "2d" ? "2d" : "3d";
    // B17: cancel outgoing flight & inertia and publish active projection zoom immediately.
    this.flyAnim = null;
    this.velocity.lngPerSec = 0;
    this.velocity.latPerSec = 0;
    this._clamp2DPan();
    if (this.callbacks.onZoomChange) {
      this.callbacks.onZoomChange(this.getActiveZoom());
    }
    this._requestRender();
  }

  setLayers(nextLayers) {
    Object.assign(this.layers, nextLayers);
    this._requestRender();
  }

  setHilbertPaused(paused) {
    this.hilbertPaused = Boolean(paused);
    this._requestRender();
  }

  setRegion(region) {
    this.region = region;
    this._regionCache = this._buildRegionCache(region);
    this._requestRender();
  }

  _buildRegionCache(r) {
    if (!r) return null;
    if (r.type === "cap") {
      const cap = sampleCapBoundary(r.lat, r.lng, r.radiusKm, 144);
      const containsPoint = (p) => dot(p, cap.center) >= cap.cosA;
      const northPole = containsPoint([0, 0, 1]);
      const southPole = containsPoint([0, 0, -1]);
      const poleFlag = northPole ? 1 : southPole ? -1 : 0;
      return {
        type: "cap",
        centerXyz: cap.center,
        ringXyz: cap.ringXyz,
        fill2D: buildFillPolygonsFor2D(cap.ringLatLng, poleFlag),
        stroke2D: splitEdgesFor2D(cap.ringLatLng, true),
        containsPoint,
      };
    }
    if (r.type === "rect") {
      const ringXyz = this._sampleRectXyz(r.swLat, r.swLng, r.neLat, r.neLng);
      const containsPoint = (p) => {
        const [lat, lng] = xyzToLatLng(p);
        if (lat < r.swLat || lat > r.neLat) return false;
        const w = wrapLng(lng);
        return r.swLng <= r.neLng ? w >= r.swLng && w <= r.neLng : w >= r.swLng || w <= r.neLng;
      };
      const ranges =
        r.swLng <= r.neLng
          ? [[r.swLng, r.neLng]]
          : [
              [r.swLng, 180],
              [-180, r.neLng],
            ];
      return {
        type: "rect",
        ringXyz,
        ranges,
        swLat: r.swLat,
        neLat: r.neLat,
        containsPoint,
      };
    }
    if (r.type === "polygon") {
      const rings = [];
      for (const ring of r.rings || []) {
        if (!Array.isArray(ring) || ring.length < 2) continue;
        const ptsXyz = ring.map(([lat, lng]) => latLngToXyz(lat, lng));
        const closed = ring.length >= 3;
        const subXyz = subdivideGeodesic(ptsXyz, 2.5, closed);
        const subLl = subXyz.map(xyzToLatLng);
        const northPole = closed ? ringEnclosesPole(subLl, true) : false;
        const southPole = closed ? ringEnclosesPole(subLl, false) : false;
        const poleFlag = northPole ? 1 : southPole ? -1 : 0;
        rings.push({
          raw: ring,
          closed,
          subXyz,
          fill2D: closed ? buildFillPolygonsFor2D(subLl, poleFlag) : [],
          stroke2D: splitEdgesFor2D(subLl, closed),
          containsPoint: closed ? (p) => pointInSphericalRing(p, subXyz, northPole) : () => false,
        });
      }
      return { type: "polygon", rings };
    }
    if (r.type === "route") {
      const geom = sampleRouteGeometry(r.aLat, r.aLng, r.bLat, r.bLng, r.corridorKm, 72);
      if (geom.invalid) {
        return { type: "route", invalid: true };
      }
      const northPole = geom.containsPoint([0, 0, 1]);
      const southPole = geom.containsPoint([0, 0, -1]);
      const poleFlag = northPole ? 1 : southPole ? -1 : 0;
      return {
        type: "route",
        invalid: false,
        arcXyz: geom.arcXyz,
        arcSegs2D: splitEdgesFor2D(geom.arcLatLng, false),
        corridorXyz: geom.corridorXyz,
        corridorFill2D: buildFillPolygonsFor2D(geom.corridorLatLng, poleFlag),
        corridorStroke2D: splitEdgesFor2D(geom.corridorLatLng, true),
        containsPoint: geom.containsPoint,
        endpoints: [
          [r.aLat, r.aLng],
          [r.bLat, r.bLng],
        ],
      };
    }
    return null;
  }

  setCells(cells) {
    // Prepare cells with unit inward edge normals (B07), cached 2D fills/strokes (M11),
    // and sort by unsigned 64-bit S2CellId so cell-center order is mathematically exact (B14).
    const prepared = (cells || []).map((cell, origIdx) => {
      const vertsLatLng = cell.vertices || [];
      const vertsXyz = vertsLatLng.map(([lat, lng]) => latLngToXyz(lat, lng));
      const subdividedXyz = subdivideGeodesic(vertsXyz, 3.5, true);
      const subdividedLatLng = subdividedXyz.map(xyzToLatLng);
      const center = cell.center || [0, 0];
      const centerXyz = latLngToXyz(center[0], center[1]);
      const edgeNormals = buildOrientedCellNormals(vertsXyz, centerXyz);
      const containsPoint = (p) => {
        if (dot(p, centerXyz) <= 0) return false;
        for (let i = 0; i < edgeNormals.length; i++) {
          if (dot(edgeNormals[i], p) < -1e-11) return false;
        }
        return true;
      };
      const northPole = containsPoint([0, 0, 1]);
      const southPole = containsPoint([0, 0, -1]);
      const poleFlag = northPole ? 1 : southPole ? -1 : 0;
      return {
        ...cell,
        _origIdx: origIdx,
        _idBigInt: parseCellIdBigInt(cell.id_hex),
        _vertsXyz: vertsXyz,
        _subdividedXyz: subdividedXyz,
        _subdividedLatLng: subdividedLatLng,
        _centerXyz: centerXyz,
        _edgeNormals: edgeNormals,
        _containsPoint: containsPoint,
        _fill2D: buildFillPolygonsFor2D(subdividedLatLng, poleFlag),
        _stroke2D: splitEdgesFor2D(subdividedLatLng, true),
      };
    });

    // Ensure unsigned 64-bit S2CellId order for path connectors (B14)
    const orderIndices = prepared
      .map((_, i) => i)
      .sort((ia, ib) => {
        const a = prepared[ia]._idBigInt;
        const b = prepared[ib]._idBigInt;
        if (a === null || b === null) return ia - ib;
        return a < b ? -1 : a > b ? 1 : ia - ib;
      });

    const segments = [];
    const pulseXyz = [];
    const pulseLl = [];
    for (let k = 0; k + 1 < orderIndices.length; k++) {
      const cellA = prepared[orderIndices[k]];
      const cellB = prepared[orderIndices[k + 1]];
      if (isAntipodal(cellA._centerXyz, cellB._centerXyz)) continue;
      const contiguous = areCellsContiguous(cellA._idBigInt, cellB._idBigInt);
      const subXyz = subdivideGeodesic([cellA._centerXyz, cellB._centerXyz], 3.0, false);
      const subLl = subXyz.map(xyzToLatLng);
      segments.push({
        contiguous,
        xyz: subXyz,
        segs2D: splitEdgesFor2D(subLl, false),
      });
      for (let m = 0; m < subXyz.length; m++) {
        pulseXyz.push(subXyz[m]);
        pulseLl.push(subLl[m]);
      }
    }

    this.cells = prepared;
    this._orderPathCache = { segments, pulseXyz, pulseLl };
    this.hoveredCellIdx = -1;
    this.selectedCellIdx = -1;
    this._requestRender();
  }

  setSelectedCellIndex(idx) {
    this.selectedCellIdx = idx >= 0 && idx < this.cells.length ? idx : -1;
    this._requestRender();
  }

  // Keep demo paths separate from the coverer, picking and GeoJSON layers.
  setIndexDemo(request, nearestId, meta = {}) {
    this.indexDemo = null;
    if (request) {
      const paths = [];
      const point = request.shapes[0].coordinates;
      const target = request.queries[0].coordinates;
      const windowCoordinates = request.queries[1].coordinates;
      const targetXyz = latLngToXyz(target[1], target[0]);
      let closestPtLngLat = null;
      for (const [id, shape] of request.shapes.entries()) {
        if (shape.type === "point") continue;
        const closed = shape.type === "polygon";
        let xyz;
        let labelLngLat = null;
        let containsPoint = null;
        let fill2D = [];
        if (closed) {
          // Demo boxes have constant-latitude sides, including at the poles.
          const [[west, south], , [east, north]] = shape.coordinates[0];
          xyz = this._sampleRectXyz(south, west, north, east);
          labelLngLat = shape.coordinates === windowCoordinates ? [east, south] : [west, north];
          const llPts = xyz.map(xyzToLatLng);
          const northPole = ringEnclosesPole(llPts, true);
          const southPole = ringEnclosesPole(llPts, false);
          const poleFlag = northPole ? 1 : southPole ? -1 : 0;
          containsPoint = (p) => pointInSphericalRing(p, xyz, northPole);
          fill2D = buildFillPolygonsFor2D(llPts, poleFlag);
        } else {
          xyz = subdivideGeodesic(shape.coordinates.map(([lng, lat]) => latLngToXyz(lat, lng)), 0.5);
          labelLngLat = shape.coordinates[shape.coordinates.length - 1];
          if (id === nearestId && xyz.length > 0) {
            let bestDot = -2;
            let bestP = xyz[0];
            for (const p of xyz) {
              const d = dot(p, targetXyz);
              if (d > bestDot) {
                bestDot = d;
                bestP = p;
              }
            }
            const [lat, lng] = xyzToLatLng(bestP);
            closestPtLngLat = [lng, lat];
          }
        }
        paths.push({
          id,
          xyz,
          closed,
          nearest: id === nearestId,
          dashed: shape.coordinates === windowCoordinates,
          labelLngLat,
          containsPoint,
          fill2D,
          stroke2D: splitEdgesFor2D(xyz.map(xyzToLatLng), closed),
        });
      }
      this.indexDemo = {
        paths,
        point,
        target,
        nearestId,
        closestPtLngLat,
        distanceKm: meta.distanceKm ?? null,
      };
    }
    this._requestRender();
  }

  setProbePoint(lat, lng) {
    this.probePoint = Number.isFinite(lat) && Number.isFinite(lng) ? { lat, lng } : null;
    this._requestRender();
  }

  setProbedCell(cell) {
    if (!cell || !cell.vertices || cell.vertices.length < 3) {
      this.probedCell = null;
      this._requestRender();
      return;
    }
    const vertsXyz = cell.vertices.map(([lat, lng]) => latLngToXyz(lat, lng));
    const subdividedXyz = subdivideGeodesic(vertsXyz, 3.5, true);
    const subdividedLatLng = subdividedXyz.map(xyzToLatLng);
    const center = cell.center || [0, 0];
    const centerXyz = latLngToXyz(center[0], center[1]);
    const edgeNormals = buildOrientedCellNormals(vertsXyz, centerXyz);
    const containsPoint = (p) => {
      if (dot(p, centerXyz) <= 0) return false;
      for (let i = 0; i < edgeNormals.length; i++) {
        if (dot(edgeNormals[i], p) < -1e-11) return false;
      }
      return true;
    };
    const poleFlag = containsPoint([0, 0, 1]) ? 1 : containsPoint([0, 0, -1]) ? -1 : 0;
    this.probedCell = {
      ...cell,
      _vertsXyz: vertsXyz,
      _subdividedXyz: subdividedXyz,
      _containsPoint: containsPoint,
      _fill2D: buildFillPolygonsFor2D(subdividedLatLng, poleFlag),
      _stroke2D: splitEdgesFor2D(subdividedLatLng, true),
    };
    this._requestRender();
  }

  flyTo(lat, lng, zoom = 1.6, zoom2d = null) {
    const targetLat = Math.max(-89.8, Math.min(89.8, lat));
    const targetLng = wrapLng(lng);
    const targetZoom = Math.max(0.85, Math.min(500, zoom));

    // P1 #3 & N09: In 2D mode, use explicit fitted target zoom (never trap at previous higher zoom),
    // wrap horizontal pan seamlessly across +/-180 deg, and clamp vertically with zero blank voids.
    if (this.projection === "2d") {
      this.flyAnim = null;
      const desired2d = Number.isFinite(zoom2d) ? zoom2d : Math.min(80, Math.max(1.0, targetZoom * 0.75));
      const nextZoom = Math.max(1.0, Math.min(80.0, desired2d));
      this.pan2d.zoom = nextZoom;
      if (nextZoom <= 1.001) {
        this.pan2d.zoom = 1.0;
        this.pan2d.x = 0;
        this.pan2d.y = 0;
      } else {
        const box = this._get2DBaseBox();
        const mapW = box.baseW * nextZoom;
        const mapH = box.baseH * nextZoom;
        const fracX = (targetLng + 180) / 360 - 0.5;
        const fracY = (90 - targetLat) / 180 - 0.5;
        this.pan2d.x = -fracX * mapW;
        this.pan2d.y = -fracY * mapH;
        this._clamp2DPan();
      }
      if (this.callbacks.onZoomChange) this.callbacks.onZoomChange(this.pan2d.zoom);
      this._requestRender();
      return;
    }

    this.velocity.lngPerSec = 0;
    this.velocity.latPerSec = 0;
    if (this.reducedMotion) {
      this.camera = { lat: targetLat, lng: targetLng, zoom: targetZoom };
      if (this.callbacks.onZoomChange) this.callbacks.onZoomChange(targetZoom);
      this._requestRender();
      return;
    }
    let deltaLng = targetLng - this.camera.lng;
    while (deltaLng > 180) deltaLng -= 360;
    while (deltaLng < -180) deltaLng += 360;
    this.flyAnim = {
      start: performance.now(),
      duration: 460,
      fromLat: this.camera.lat,
      fromLng: this.camera.lng,
      fromZoom: this.camera.zoom,
      toLat: targetLat,
      toLng: this.camera.lng + deltaLng,
      toZoom: targetZoom,
    };
    this._requestRender();
  }

  zoomBy(factor) {
    this.flyAnim = null;
    if (this.projection === "3d") {
      this.camera.zoom = Math.max(0.8, Math.min(500.0, this.camera.zoom * factor));
    } else {
      this.pan2d.zoom = Math.max(1.0, Math.min(80.0, this.pan2d.zoom * factor));
      if (this.pan2d.zoom <= 1.001) {
        this.pan2d.zoom = 1.0;
        this.pan2d.x = 0;
        this.pan2d.y = 0;
      } else {
        this._clamp2DPan();
      }
    }
    if (this.callbacks.onZoomChange) this.callbacks.onZoomChange(this.getActiveZoom());
    this._requestRender();
  }

  panBy(dLatDeg, dLngDeg) {
    this.flyAnim = null;
    if (this.projection === "3d") {
      const scale = 1 / Math.max(0.8, this.camera.zoom);
      this.camera.lat = Math.max(-89.8, Math.min(89.8, this.camera.lat + dLatDeg * scale));
      this.camera.lng = wrapLng(this.camera.lng + dLngDeg * scale);
    } else {
      this.pan2d.x -= (dLngDeg / 360) * this.width * this.pan2d.zoom;
      this.pan2d.y += (dLatDeg / 180) * this.height * this.pan2d.zoom;
      this._clamp2DPan();
    }
    this._requestRender();
  }

  resetView(lat = 86, lng = 20, zoom = 1.04) {
    this.pan2d = { x: 0, y: 0, zoom: 1.0 };
    if (this.projection === "2d") {
      this.flyAnim = null;
      if (this.callbacks.onZoomChange) this.callbacks.onZoomChange(this.pan2d.zoom);
      this._requestRender();
      return;
    }
    this.flyTo(lat, lng, zoom);
  }

  resize() {
    const rect = this.canvas.getBoundingClientRect();
    // M10: Use actual displayed CSS pixel dimensions (min 1 px) so picking and bitmap stay aligned.
    this.width = Math.max(1, Math.round(rect.width));
    this.height = Math.max(1, Math.round(rect.height));
    this.dpr = Math.min(window.devicePixelRatio || 1, 2);
    this.canvas.width = Math.max(1, Math.round(this.width * this.dpr));
    this.canvas.height = Math.max(1, Math.round(this.height * this.dpr));
    this._clamp2DPan();
    this._requestRender();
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
    const safeZoom = Math.max(0.5, Number.isFinite(this.camera.zoom) ? this.camera.zoom : 1.0);
    const radius = Math.max(1, Math.min(this.width, this.height) * 0.42 * safeZoom);
    return {
      forward,
      right,
      up,
      cx: this.width * 0.5,
      cy: this.height * 0.5,
      radius,
    };
  }

  _get2DBaseBox() {
    const padX = Math.min(20, this.width * 0.04);
    // Reserve top/bottom clearance on desktop so 1.0x 2D polar presets never sit behind the floating preset bar.
    const padY =
      this.width >= 760
        ? Math.max(56, Math.min(64, this.height * 0.09))
        : Math.min(44, this.height * 0.08);
    const availW = Math.max(1, this.width - padX * 2);
    const availH = Math.max(1, this.height - padY * 2);
    const baseW = Math.min(availW, availH * 2);
    const baseH = baseW * 0.5;
    return { baseW, baseH };
  }

  _get2DBox() {
    const { baseW, baseH } = this._get2DBaseBox();
    const mapW = baseW * this.pan2d.zoom;
    const mapH = baseH * this.pan2d.zoom;
    const x0 = (this.width - mapW) * 0.5 + this.pan2d.x;
    const y0 = (this.height - mapH) * 0.5 + this.pan2d.y;
    return { x0, y0, mapW, mapH };
  }

  // P1 #3 & M09: Wrap horizontal 2D pan modulo mapW seamlessly and clamp vertical pan strictly
  // against the canvas viewport so neither poles nor +/-180 deg ever expose empty voids.
  _clamp2DPan() {
    const { baseW, baseH } = this._get2DBaseBox();
    const mapW = baseW * this.pan2d.zoom;
    const mapH = baseH * this.pan2d.zoom;
    if (this.pan2d.zoom <= 1.001) {
      this.pan2d.x = 0;
      this.pan2d.y = 0;
      return;
    }
    // Wrap pan2d.x modulo mapW into [-mapW/2, +mapW/2]
    if (mapW > 0) {
      let px = ((this.pan2d.x + mapW * 0.5) % mapW + mapW) % mapW - mapW * 0.5;
      this.pan2d.x = px;
    }
    // Strictly prevent top (+90) or bottom (-90) edges from drifting into empty stage voids
    if (mapH <= this.height) {
      this.pan2d.y = 0;
    } else {
      const maxPanY = (mapH - this.height) * 0.5;
      this.pan2d.y = Math.max(-maxPanY, Math.min(maxPanY, this.pan2d.y));
    }
  }

  project2D(lat, lng, box) {
    return [
      box.x0 + ((lng + 180) / 360) * box.mapW,
      box.y0 + ((90 - lat) / 180) * box.mapH,
    ];
  }

  // Project a geographic (lat, lng) into current canvas CSS pixel coordinates (or null if hidden).
  latLngToScreen(lat, lng) {
    if (this.projection === "2d") {
      const box = this._get2DBox();
      let [sx, sy] = this.project2D(lat, wrapLng(lng), box);
      if (this.pan2d.zoom > 1.001 && box.mapW > 0) {
        const cx = this.width * 0.5;
        while (sx - cx > box.mapW * 0.5) sx -= box.mapW;
        while (sx - cx < -box.mapW * 0.5) sx += box.mapW;
      }
      return [sx, sy];
    }
    const cam = this._getCameraBasis();
    const p = latLngToXyz(lat, lng);
    const c = this._projectCam(p, cam);
    if (c[2] < 0) return null;
    return [cam.cx + c[0] * cam.radius, cam.cy - c[1] * cam.radius];
  }

  screenToLatLng(sx, sy) {
    if (this.projection === "2d") {
      const box = this._get2DBox();
      if (sy < box.y0 || sy > box.y0 + box.mapH) {
        return null;
      }
      if (this.pan2d.zoom <= 1.001 && (sx < box.x0 || sx > box.x0 + box.mapW)) {
        return null;
      }
      if (sx < 0 || sx > this.width) return null;
      const lng = wrapLng(((sx - box.x0) / box.mapW) * 360 - 180);
      const lat = 90 - ((sy - box.y0) / box.mapH) * 180;
      return [Math.max(-90, Math.min(90, lat)), lng];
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

  // B07: Antipode-safe, scale-aware cell picker with deterministic smallest-area tie-breaking.
  pickCellAt(lat, lng) {
    if (!this.cells.length) return -1;
    const p = latLngToXyz(lat, lng);
    let bestIdx = -1;
    let bestArea = Infinity;
    for (let i = 0; i < this.cells.length; i++) {
      if (pointInOrientedCell(p, this.cells[i])) {
        const area = Number.isFinite(this.cells[i].area_km2) ? this.cells[i].area_km2 : Infinity;
        if (bestIdx === -1 || area < bestArea) {
          bestIdx = i;
          bestArea = area;
        }
      }
    }
    return bestIdx;
  }

  getDebugMetrics() {
    return {
      cubeEdgeCount: S2_CUBE_GRAPH.edges.length,
      cubeVertexCount: S2_CUBE_GRAPH.vertexCount,
      cubeVertexDegrees: S2_CUBE_GRAPH.vertexDegrees.slice(),
      width: this.width,
      height: this.height,
      dpr: this.dpr,
      zoom: this.getActiveZoom(),
      projection: this.projection,
      cameraLat: this.camera.lat,
      cameraLng: this.camera.lng,
      renderCount: this._renderCount,
      indexDemoPathCount: this.indexDemo?.paths.length ?? 0,
      orderSegmentCount: this._orderPathCache ? this._orderPathCache.segments.length : 0,
      contiguousSegments: this._orderPathCache
        ? this._orderPathCache.segments.filter((s) => s.contiguous).length
        : 0,
    };
  }

  _cleanupDrag(ev) {
    if (this.activePointerId === null) return false;
    if (ev && ev.pointerId !== undefined && ev.pointerId !== this.activePointerId) return false;
    const ptrId = this.activePointerId;
    this.activePointerId = null;
    this.canvas.classList.remove("is-dragging");
    try {
      this.canvas.releasePointerCapture(ptrId);
    } catch {
      // Ignore if pointer capture was already released.
    }
    return true;
  }

  _bindEvents() {
    this._ro = new ResizeObserver(() => this.resize());
    this._ro.observe(this.canvas);

    if (typeof IntersectionObserver === "function") {
      this._io = new IntersectionObserver(
        (entries) => {
          this._isVisible = entries.some((e) => e.isIntersecting);
          if (this._isVisible) this._requestRender();
        },
        { threshold: 0.01 }
      );
      this._io.observe(this.canvas);
    }

    this._boundHandlers.visibility = () => {
      if (!document.hidden && this._isVisible) {
        this._requestRender();
      } else if (this._pulseTimerId) {
        clearTimeout(this._pulseTimerId);
        this._pulseTimerId = 0;
      }
    };
    document.addEventListener("visibilitychange", this._boundHandlers.visibility);

    this._motionMq = window.matchMedia("(prefers-reduced-motion: reduce)");
    this._boundHandlers.motion = (ev) => {
      this.reducedMotion = ev.matches;
      this._requestRender();
    };
    this._motionMq.addEventListener("change", this._boundHandlers.motion);

    this._boundHandlers.enter = () => {
      this.pointerInside = true;
    };
    this._boundHandlers.leave = () => {
      this.pointerInside = false;
      if (this.hoveredCellIdx !== -1) {
        this.hoveredCellIdx = -1;
        if (this.callbacks.onHoverCell) this.callbacks.onHoverCell(-1);
        this._requestRender();
      }
    };
    this._boundHandlers.down = (ev) => {
      if (ev.button !== 0 || this.activePointerId !== null) return;
      this.activePointerId = ev.pointerId;
      this.dragMoved = false;
      this.flyAnim = null;
      this.velocity.lngPerSec = 0;
      this.velocity.latPerSec = 0;
      const rect = this.canvas.getBoundingClientRect();
      const x = ev.clientX - rect.left;
      const y = ev.clientY - rect.top;
      this.pointerDownPos = { x, y };
      this.lastPointerPos = { x, y };
      this.lastPointerTime = performance.now();
      try {
        this.canvas.setPointerCapture(ev.pointerId);
      } catch {
        // Synthetic pointer events in tests may not support capture.
      }
      this.canvas.classList.add("is-dragging");
    };
    this._boundHandlers.move = (ev) => {
      const rect = this.canvas.getBoundingClientRect();
      const x = ev.clientX - rect.left;
      const y = ev.clientY - rect.top;

      if (this.activePointerId !== null) {
        if (ev.pointerId !== this.activePointerId) return;
        const now = performance.now();
        const dtEv = Math.max(0.004, Math.min(0.1, (now - this.lastPointerTime) / 1000));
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
          // M09: Velocity measured in degrees/sec
          this.velocity.lngPerSec = Math.max(-240, Math.min(240, dLng / dtEv));
          this.velocity.latPerSec = Math.max(-240, Math.min(240, dLat / dtEv));
        } else {
          this.pan2d.x += dx;
          this.pan2d.y += dy;
          this._clamp2DPan();
        }
        this.lastPointerPos = { x, y };
        this.lastPointerTime = now;
        this._requestRender();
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
          this._requestRender();
        }
      } else if (this.hoveredCellIdx !== -1) {
        this.hoveredCellIdx = -1;
        if (this.callbacks.onHoverCell) this.callbacks.onHoverCell(-1);
        this._requestRender();
      }
    };
    this._boundHandlers.up = (ev) => {
      if (!this._cleanupDrag(ev)) return;
      if (!this.dragMoved) {
        this.velocity.lngPerSec = 0;
        this.velocity.latPerSec = 0;
        const rect = this.canvas.getBoundingClientRect();
        const x = ev.clientX - rect.left;
        const y = ev.clientY - rect.top;
        const ll = this.screenToLatLng(x, y);
        if (ll && this.callbacks.onClickGlobe) {
          const hit = this.pickCellAt(ll[0], ll[1]);
          this.callbacks.onClickGlobe(ll[0], ll[1], hit, { shiftKey: Boolean(ev.shiftKey) });
        }
      } else {
        // P1 #1: Preserve coasting inertia unless pointer rested > 120ms before release.
        if (performance.now() - this.lastPointerTime > 120) {
          this.velocity.lngPerSec = 0;
          this.velocity.latPerSec = 0;
        }
        this._requestRender();
      }
    };
    this._boundHandlers.cancel = (ev) => {
      // P1 #1: Only zero velocity if a drag was ACTUALLY still active (ignore synthetic
      // lostpointercapture fired by our own releasePointerCapture inside pointerup!).
      if (!this._cleanupDrag(ev)) return;
      this.velocity.lngPerSec = 0;
      this.velocity.latPerSec = 0;
      this._requestRender();
    };
    this._boundHandlers.wheel = (ev) => {
      ev.preventDefault();
      this.zoomBy(ev.deltaY < 0 ? 1.14 : 1 / 1.14);
    };

    this.canvas.addEventListener("pointerenter", this._boundHandlers.enter);
    this.canvas.addEventListener("pointerleave", this._boundHandlers.leave);
    this.canvas.addEventListener("pointerdown", this._boundHandlers.down);
    this.canvas.addEventListener("pointermove", this._boundHandlers.move);
    this.canvas.addEventListener("pointerup", this._boundHandlers.up);
    this.canvas.addEventListener("pointercancel", this._boundHandlers.cancel);
    this.canvas.addEventListener("lostpointercapture", this._boundHandlers.cancel);
    this.canvas.addEventListener("wheel", this._boundHandlers.wheel, { passive: false });
  }

  // M11 & #12: Clean teardown releasing RAF, pulse timer, observers, and DOM listeners.
  dispose() {
    this._disposed = true;
    if (this.rafId) {
      cancelAnimationFrame(this.rafId);
      this.rafId = 0;
    }
    if (this._pulseTimerId) {
      clearTimeout(this._pulseTimerId);
      this._pulseTimerId = 0;
    }
    if (this._ro) this._ro.disconnect();
    if (this._io) this._io.disconnect();
    if (this._boundHandlers.visibility) {
      document.removeEventListener("visibilitychange", this._boundHandlers.visibility);
    }
    if (this._motionMq && this._boundHandlers.motion) {
      this._motionMq.removeEventListener("change", this._boundHandlers.motion);
    }
    this.canvas.removeEventListener("pointerenter", this._boundHandlers.enter);
    this.canvas.removeEventListener("pointerleave", this._boundHandlers.leave);
    this.canvas.removeEventListener("pointerdown", this._boundHandlers.down);
    this.canvas.removeEventListener("pointermove", this._boundHandlers.move);
    this.canvas.removeEventListener("pointerup", this._boundHandlers.up);
    this.canvas.removeEventListener("pointercancel", this._boundHandlers.cancel);
    this.canvas.removeEventListener("lostpointercapture", this._boundHandlers.cancel);
    this.canvas.removeEventListener("wheel", this._boundHandlers.wheel);
  }

  _needsContinuousFrame() {
    if (this.flyAnim) return true;
    if (
      this.activePointerId === null &&
      !this.reducedMotion &&
      this.projection === "3d" &&
      (Math.abs(this.velocity.lngPerSec) > 0.25 || Math.abs(this.velocity.latPerSec) > 0.25)
    ) {
      return true;
    }
    return false;
  }

  _needsPulseTick() {
    return (
      this._isVisible &&
      !document.hidden &&
      !this.hilbertPaused &&
      !this.reducedMotion &&
      !this.pointerInside &&
      this.layers.hilbert &&
      this._orderPathCache &&
      this._orderPathCache.pulseXyz.length > 1
    );
  }

  // M11 & #12: On-demand RAF for interaction/inertia/flight; throttled 20fps timer for subtle path pulse,
  // 0 draws/sec when paused, hovered, reduced-motion, offscreen, or background tab.
  _requestRender() {
    if (this._disposed) return;
    this._dirty = true;
    if (this._pulseTimerId) {
      clearTimeout(this._pulseTimerId);
      this._pulseTimerId = 0;
    }
    if (!this.rafId) {
      this.lastFrameTime = performance.now();
      this.rafId = requestAnimationFrame((now) => this._tick(now));
    }
  }

  _tick(now) {
    this.rafId = 0;
    if (this._disposed) return;

    const liveDpr = Math.min(window.devicePixelRatio || 1, 2);
    if (liveDpr !== this.dpr) {
      this.resize();
    }

    const dt = Math.min(0.08, Math.max(0.001, (now - this.lastFrameTime) / 1000));
    this.lastFrameTime = now;
    this._stepPhysics(now, dt);
    this.render();
    this._dirty = false;

    if (this._dirty || this._needsContinuousFrame()) {
      this.rafId = requestAnimationFrame((t) => this._tick(t));
    } else if (this._needsPulseTick()) {
      this._pulseTimerId = setTimeout(() => {
        this._pulseTimerId = 0;
        if (!this._disposed && this._needsPulseTick()) {
          this._requestRender();
        }
      }, 50);
    }
  }

  _stepPhysics(now, dt) {
    if (this.flyAnim) {
      // Clamp t >= 0 (rAF timestamp can precede performance.now()) and interpolate zoom geometrically.
      const t = Math.max(0, Math.min(1, (now - this.flyAnim.start) / this.flyAnim.duration));
      const ease = 1 - Math.pow(1 - t, 3);
      this.camera.lat = this.flyAnim.fromLat + (this.flyAnim.toLat - this.flyAnim.fromLat) * ease;
      this.camera.lng = wrapLng(
        this.flyAnim.fromLng + (this.flyAnim.toLng - this.flyAnim.fromLng) * ease
      );
      const fromZ = Math.max(0.5, this.flyAnim.fromZoom);
      const toZ = Math.max(0.5, this.flyAnim.toZoom);
      this.camera.zoom = fromZ * Math.pow(toZ / fromZ, ease);
      if (this.callbacks.onZoomChange) this.callbacks.onZoomChange(this.camera.zoom);
      if (t >= 1) this.flyAnim = null;
    } else if (this.activePointerId === null && !this.reducedMotion && this.projection === "3d") {
      if (Math.abs(this.velocity.lngPerSec) > 0.25 || Math.abs(this.velocity.latPerSec) > 0.25) {
        this.camera.lng = wrapLng(this.camera.lng + this.velocity.lngPerSec * dt);
        this.camera.lat = Math.max(-89.8, Math.min(89.8, this.camera.lat + this.velocity.latPerSec * dt));
        const damp = Math.exp(-5.5 * dt);
        this.velocity.lngPerSec *= damp;
        this.velocity.latPerSec *= damp;
      } else {
        this.velocity.lngPerSec = 0;
        this.velocity.latPerSec = 0;
      }
    }

    if (
      !this.hilbertPaused &&
      !this.reducedMotion &&
      !this.pointerInside &&
      this.layers.hilbert &&
      this._orderPathCache &&
      this._orderPathCache.pulseXyz.length > 1
    ) {
      this.hilbertPhase = (this.hilbertPhase + dt * 0.16) % 1;
    }
  }

  render() {
    this._renderCount++;
    const ctx = this.ctx;
    ctx.save();
    try {
      ctx.scale(this.dpr, this.dpr);
      ctx.fillStyle = this.palette.space;
      ctx.fillRect(0, 0, this.width, this.height);

      if (this.projection === "3d") {
        this._render3D(ctx);
      } else {
        this._render2D(ctx);
      }
    } finally {
      ctx.restore();
    }
  }

  // ---- 3D ORTHOGRAPHIC RENDERING ----

  _projectCam(p, cam) {
    return [dot(p, cam.right), dot(p, cam.up), dot(p, cam.forward)];
  }

  _strokeOpen3D(ctx, ptsXyz, cam, closed = false) {
    if (ptsXyz.length < 2) return;
    const count = closed ? ptsXyz.length : ptsXyz.length - 1;
    let penDown = false;
    ctx.beginPath();
    for (let i = 0; i < count; i++) {
      const prev = this._projectCam(ptsXyz[i], cam);
      const c = this._projectCam(ptsXyz[(i + 1) % ptsXyz.length], cam);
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
      } else {
        penDown = false;
      }
    }
    ctx.stroke();
  }

  // B10: Trace horizon-clipped fill path using limb-arc membership classification.
  // Never used for stroking source edges — source edges are always stroked separately!
  _traceFillPolygon3D(ctx, ringXyz, cam, containsPointFn) {
    if (ringXyz.length < 3) return false;
    const camPts = ringXyz.map((p) => this._projectCam(p, cam));
    let anyFront = false;
    let allFront = true;
    for (let i = 0; i < camPts.length; i++) {
      if (camPts[i][2] >= 0) anyFront = true;
      else allFront = false;
    }

    if (allFront) {
      ctx.moveTo(cam.cx + camPts[0][0] * cam.radius, cam.cy - camPts[0][1] * cam.radius);
      for (let i = 1; i < camPts.length; i++) {
        ctx.lineTo(cam.cx + camPts[i][0] * cam.radius, cam.cy - camPts[i][1] * cam.radius);
      }
      ctx.closePath();
      return true;
    }

    if (!anyFront) {
      // B10: Handle a polygon covering the entire visible hemisphere with no visible boundary vertices.
      if (containsPointFn && containsPointFn(cam.forward)) {
        ctx.moveTo(cam.cx + cam.radius, cam.cy);
        ctx.arc(cam.cx, cam.cy, cam.radius, 0, Math.PI * 2);
        return true;
      }
      return false;
    }

    // Extract all visible boundary chains (enter -> interior points -> exit)
    const chains = [];
    let currentChain = null;
    for (let i = 0; i < camPts.length; i++) {
      const a = camPts[i];
      const b = camPts[(i + 1) % camPts.length];
      const aIn = a[2] >= 0;
      const bIn = b[2] >= 0;
      if (aIn && bIn) {
        if (!currentChain) currentChain = { pts: [[a[0], a[1]]], enterAng: null, exitAng: null };
        currentChain.pts.push([b[0], b[1]]);
      } else if (aIn && !bIn) {
        const t = a[2] / (a[2] - b[2]);
        const hx = a[0] + (b[0] - a[0]) * t;
        const hy = a[1] + (b[1] - a[1]) * t;
        const hl = Math.hypot(hx, hy) || 1;
        const ex = hx / hl;
        const ey = hy / hl;
        if (!currentChain) currentChain = { pts: [[a[0], a[1]]], enterAng: null, exitAng: null };
        currentChain.pts.push([ex, ey]);
        currentChain.exitAng = Math.atan2(-ey, ex);
        chains.push(currentChain);
        currentChain = null;
      } else if (!aIn && bIn) {
        const t = a[2] / (a[2] - b[2]);
        const hx = a[0] + (b[0] - a[0]) * t;
        const hy = a[1] + (b[1] - a[1]) * t;
        const hl = Math.hypot(hx, hy) || 1;
        const nx = hx / hl;
        const ny = hy / hl;
        currentChain = {
          pts: [
            [nx, ny],
            [b[0], b[1]],
          ],
          enterAng: Math.atan2(-ny, nx),
          exitAng: null,
        };
      }
    }
    if (currentChain) {
      if (chains.length > 0 && chains[0].enterAng === null) {
        chains[0].pts = [...currentChain.pts, ...chains[0].pts.slice(1)];
        chains[0].enterAng = currentChain.enterAng;
      } else {
        chains.push(currentChain);
      }
    }
    if (!chains.length) return false;

    // Collect horizon intersections in angular order and classify intervening limb arcs by spherical membership (B10).
    const events = [];
    for (let idx = 0; idx < chains.length; idx++) {
      const ch = chains[idx];
      if (ch.enterAng !== null) events.push({ ang: ch.enterAng, kind: "enter", idx });
      if (ch.exitAng !== null) events.push({ ang: ch.exitAng, kind: "exit", idx });
    }
    events.sort((a, b) => a.ang - b.ang);

    // Map each exit to the next enter along an interior limb arc (CCW or CW).
    const exitToNext = new Map();
    if (events.length >= 2 && containsPointFn) {
      for (let i = 0; i < events.length; i++) {
        const e0 = events[i];
        const e1 = events[(i + 1) % events.length];
        let span = e1.ang - e0.ang;
        if (span <= 0) span += Math.PI * 2;
        const midAng = e0.ang + span * 0.5;
        const lx = Math.cos(midAng);
        const ly = -Math.sin(midAng);
        const pMid = [
          lx * cam.right[0] + ly * cam.up[0],
          lx * cam.right[1] + ly * cam.up[1],
          lx * cam.right[2] + ly * cam.up[2],
        ];
        if (containsPointFn(pMid)) {
          if (e0.kind === "exit" && e1.kind === "enter") {
            exitToNext.set(e0.idx, { nextIdx: e1.idx, fromAng: e0.ang, delta: span });
          } else if (e1.kind === "exit" && e0.kind === "enter") {
            exitToNext.set(e1.idx, { nextIdx: e0.idx, fromAng: e1.ang, delta: -span });
          }
        }
      }
    }

    // Assemble closed visible fill loops
    const visited = new Set();
    for (let start = 0; start < chains.length; start++) {
      if (visited.has(start)) continue;
      let cur = start;
      let firstPt = true;
      let guard = 0;
      while (!visited.has(cur) && guard++ <= chains.length) {
        visited.add(cur);
        const ch = chains[cur];
        for (let k = 0; k < ch.pts.length; k++) {
          const sx = cam.cx + ch.pts[k][0] * cam.radius;
          const sy = cam.cy - ch.pts[k][1] * cam.radius;
          if (firstPt) {
            ctx.moveTo(sx, sy);
            firstPt = false;
          } else {
            ctx.lineTo(sx, sy);
          }
        }
        const hop = exitToNext.get(cur);
        if (hop) {
          const steps = Math.max(2, Math.ceil(Math.abs(hop.delta) / 0.1));
          for (let s = 1; s <= steps; s++) {
            const ang = hop.fromAng + (hop.delta * s) / steps;
            ctx.lineTo(cam.cx + Math.cos(ang) * cam.radius, cam.cy + Math.sin(ang) * cam.radius);
          }
          cur = hop.nextIdx;
        } else {
          // Fallback short-arc closure to next chain if limb test did not pair
          const nextIdx = (cur + 1) % chains.length;
          if (ch.exitAng !== null && chains[nextIdx].enterAng !== null) {
            let diff = chains[nextIdx].enterAng - ch.exitAng;
            while (diff > Math.PI) diff -= Math.PI * 2;
            while (diff < -Math.PI) diff += Math.PI * 2;
            const steps = Math.max(2, Math.ceil(Math.abs(diff) / 0.1));
            for (let s = 1; s <= steps; s++) {
              const ang = ch.exitAng + (diff * s) / steps;
              ctx.lineTo(cam.cx + Math.cos(ang) * cam.radius, cam.cy + Math.sin(ang) * cam.radius);
            }
          }
          cur = nextIdx;
        }
      }
      ctx.closePath();
    }
    return true;
  }

  _render3D(ctx) {
    const cam = this._getCameraBasis();

    // Subtle outer atmospheric rim scatter (skipped at deep zoom where limb is offscreen)
    if (cam.radius < Math.max(this.width, this.height) * 1.45) {
      ctx.save();
      const atmoR = cam.radius + Math.max(10, Math.min(20, cam.radius * 0.055));
      const atmoGrad = ctx.createRadialGradient(cam.cx, cam.cy, cam.radius * 0.96, cam.cx, cam.cy, atmoR);
      atmoGrad.addColorStop(0, this.palette.atmosphere);
      atmoGrad.addColorStop(1, "transparent");
      ctx.globalAlpha = 0.22;
      ctx.fillStyle = atmoGrad;
      ctx.beginPath();
      ctx.arc(cam.cx, cam.cy, atmoR, 0, Math.PI * 2);
      ctx.fill();
      ctx.restore();
    }

    ctx.save();
    ctx.beginPath();
    ctx.arc(cam.cx, cam.cy, cam.radius, 0, Math.PI * 2);
    if (cam.radius <= Math.max(this.width, this.height) * 2.6) {
      const oceanGrad = ctx.createRadialGradient(
        cam.cx - cam.radius * 0.34,
        cam.cy - cam.radius * 0.34,
        cam.radius * 0.08,
        cam.cx,
        cam.cy,
        cam.radius * 1.06
      );
      oceanGrad.addColorStop(0, this.palette.oceanLit);
      oceanGrad.addColorStop(0.62, this.palette.ocean);
      oceanGrad.addColorStop(1, this.palette.ocean);
      ctx.fillStyle = oceanGrad;
    } else {
      ctx.fillStyle = this.palette.ocean;
    }
    ctx.fill();
    ctx.clip();

    // Graticule (every 30 deg, equator & antimeridian accented)
    ctx.lineWidth = 0.9;
    for (let lat = -60; lat <= 60; lat += 30) {
      const pts = [];
      for (let lng = -180; lng <= 180; lng += 6) pts.push(latLngToXyz(lat, lng));
      ctx.strokeStyle = lat === 0 ? this.palette.meridianSpecial : this.palette.graticule;
      ctx.globalAlpha = lat === 0 ? 0.52 : 0.62;
      this._strokeOpen3D(ctx, pts, cam, false);
    }
    for (let lng = -180; lng < 180; lng += 30) {
      const pts = [];
      for (let lat = -88; lat <= 88; lat += 6) pts.push(latLngToXyz(lat, lng));
      const isAntimeridian = lng === -180 || lng === 180;
      ctx.strokeStyle = isAntimeridian ? this.palette.meridianSpecial : this.palette.graticule;
      ctx.globalAlpha = isAntimeridian ? 0.82 : 0.62;
      ctx.setLineDash(isAntimeridian ? [5, 4] : []);
      this._strokeOpen3D(ctx, pts, cam, false);
    }
    ctx.setLineDash([]);
    ctx.globalAlpha = 1;

    // Coastlines: subtle drop shadow + horizon-clipped land interior + crisp shoreline edges (B10, M12).
    // Hide ultra-coarse world coastlines above 40x zoom so local caps aren't cut by straight segments.
    if (this.layers.coastlines && this.camera.zoom <= 40) {
      ctx.save();
      ctx.translate(0.9, 1.1);
      ctx.fillStyle = this.palette.landShadow;
      ctx.globalAlpha = 0.36;
      for (let i = 0; i < PREPARED_COASTLINES.length; i++) {
        const item = PREPARED_COASTLINES[i];
        ctx.beginPath();
        if (this._traceFillPolygon3D(ctx, item.xyz, cam, item.containsPoint)) {
          ctx.fill("evenodd");
        }
      }
      ctx.restore();

      ctx.fillStyle = this.palette.land;
      ctx.strokeStyle = this.palette.coast;
      ctx.lineWidth = 1.05;
      ctx.lineJoin = "round";
      for (let i = 0; i < PREPARED_COASTLINES.length; i++) {
        const item = PREPARED_COASTLINES[i];
        ctx.beginPath();
        if (this._traceFillPolygon3D(ctx, item.xyz, cam, item.containsPoint)) {
          ctx.fill("evenodd");
        }
        this._strokeOpen3D(ctx, item.xyz, cam, item.kind === "closed");
      }
    }

    // Subtle geodetic seam marker on antimeridian when visible at low/medium zoom
    if (this.camera.zoom <= 8) {
      const seamPt = this._projectCam(latLngToXyz(0, 180), cam);
      if (seamPt[2] > 0.25) {
        ctx.save();
        ctx.font = `600 10px ${this.palette.fontMono}`;
        ctx.fillStyle = this.palette.meridianSpecial;
        ctx.globalAlpha = 0.85;
        ctx.fillText("±180°", cam.cx + seamPt[0] * cam.radius + 6, cam.cy - seamPt[1] * cam.radius - 6);
        ctx.restore();
      }
    }

    // All 12 unique S2 Cube Face boundaries (B09)
    if (this.layers.cubeFaces) {
      ctx.strokeStyle = this.palette.cubeFace;
      ctx.lineWidth = 1.25;
      ctx.globalAlpha = 0.78;
      ctx.setLineDash([6, 4]);
      for (let i = 0; i < S2_CUBE_EDGES.length; i++) {
        this._strokeOpen3D(
          ctx,
          S2_CUBE_EDGES[i].map((p) => p.xyz),
          cam,
          false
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

    // Cover-cell centers in S2 ID order (solid on contiguous S2 ranges, dashed on gaps) (B14)
    if (this.layers.hilbert && this._orderPathCache && this._orderPathCache.segments.length > 0) {
      this._renderOrderPath3D(ctx, cam);
    }

    // Query Region overlay
    if (this._regionCache) {
      this._renderRegion3D(ctx, cam);
    }

    if (this.indexDemo) this._renderIndexDemo(ctx, cam, null);

    // Inspected probe cell and crosshair
    if (this.probedCell) {
      ctx.beginPath();
      if (this._traceFillPolygon3D(ctx, this.probedCell._subdividedXyz, cam, this.probedCell._containsPoint)) {
        ctx.fillStyle = this.palette.cellActive;
        ctx.globalAlpha = 0.32;
        ctx.fill("evenodd");
      }
      ctx.strokeStyle = this.palette.cellActive;
      ctx.globalAlpha = 0.96;
      ctx.lineWidth = 2.0;
      this._strokeOpen3D(ctx, this.probedCell._subdividedXyz, cam, true);
      ctx.globalAlpha = 1;
    }
    if (this.probePoint) {
      const c = this._projectCam(latLngToXyz(this.probePoint.lat, this.probePoint.lng), cam);
      if (c[2] > 0) {
        this._drawCrosshair(ctx, cam.cx + c[0] * cam.radius, cam.cy - c[1] * cam.radius);
      }
    }

    // Subtle spherical limb depth shading inside the ocean disc (skipped at extreme zoom where limb is offscreen)
    if (cam.radius <= Math.max(this.width, this.height) * 2.5) {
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
    }

    ctx.restore();

    // Horizon limb ring + restrained instrument degree bezel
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
      if (this._traceFillPolygon3D(ctx, cell._subdividedXyz, cam, cell._containsPoint)) {
        ctx.fillStyle = isSelected || isHovered ? this.palette.cellActive : this.palette.cellFill;
        ctx.globalAlpha = isSelected ? 0.44 : isHovered ? 0.34 : 0.16 + ratio * 0.16;
        ctx.fill("evenodd");
      }
      ctx.strokeStyle = isSelected || isHovered ? this.palette.cellActive : this.palette.cellStroke;
      ctx.globalAlpha = isSelected || isHovered ? 0.98 : 0.78;
      ctx.lineWidth = isSelected ? 2.2 : isHovered ? 1.8 : 1.05;
      this._strokeOpen3D(ctx, cell._subdividedXyz, cam, true);

      if (isSelected && cell._vertsXyz) {
        ctx.fillStyle = this.palette.cellActive;
        ctx.globalAlpha = 0.98;
        for (const v of cell._vertsXyz) {
          const vc = this._projectCam(v, cam);
          if (vc[2] > 0) {
            ctx.beginPath();
            ctx.arc(cam.cx + vc[0] * cam.radius, cam.cy - vc[1] * cam.radius, 2.4, 0, Math.PI * 2);
            ctx.fill();
          }
        }
      }
    }
    ctx.globalAlpha = 1;
  }

  _renderOrderPath3D(ctx, cam) {
    const { segments, pulseXyz } = this._orderPathCache;
    ctx.strokeStyle = this.palette.hilbert;
    for (const seg of segments) {
      ctx.lineWidth = seg.contiguous ? 1.9 : 1.3;
      ctx.globalAlpha = seg.contiguous ? 0.92 : 0.56;
      ctx.setLineDash(seg.contiguous ? [] : [4, 4]);
      this._strokeOpen3D(ctx, seg.xyz, cam, false);
    }
    ctx.setLineDash([]);

    if (pulseXyz.length > 1) {
      const idx = Math.min(pulseXyz.length - 1, Math.floor(this.hilbertPhase * (pulseXyz.length - 1)));
      const c = this._projectCam(pulseXyz[idx], cam);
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
    const rc = this._regionCache;
    ctx.strokeStyle = this.palette.region;
    ctx.fillStyle = this.palette.region;
    ctx.lineWidth = 2.0;

    if (rc.type === "cap") {
      ctx.beginPath();
      if (this._traceFillPolygon3D(ctx, rc.ringXyz, cam, rc.containsPoint)) {
        ctx.globalAlpha = 0.12;
        ctx.fill("evenodd");
      }
      ctx.globalAlpha = 0.95;
      this._strokeOpen3D(ctx, rc.ringXyz, cam, true);
      const centerCam = this._projectCam(rc.centerXyz, cam);
      if (centerCam[2] > 0) {
        ctx.globalAlpha = 1;
        ctx.beginPath();
        ctx.arc(cam.cx + centerCam[0] * cam.radius, cam.cy - centerCam[1] * cam.radius, 3.5, 0, Math.PI * 2);
        ctx.fill();
      }
    } else if (rc.type === "rect") {
      ctx.beginPath();
      if (this._traceFillPolygon3D(ctx, rc.ringXyz, cam, rc.containsPoint)) {
        ctx.globalAlpha = 0.12;
        ctx.fill("evenodd");
      }
      ctx.globalAlpha = 0.95;
      this._strokeOpen3D(ctx, rc.ringXyz, cam, true);
    } else if (rc.type === "polygon") {
      if (rc.rings.length) {
        ctx.beginPath();
        let anyFill = false;
        for (const ring of rc.rings) {
          if (ring.closed && this._traceFillPolygon3D(ctx, ring.subXyz, cam, ring.containsPoint)) {
            anyFill = true;
          }
        }
        if (anyFill) {
          ctx.globalAlpha = 0.14;
          ctx.fill("evenodd");
        }
        ctx.globalAlpha = 0.95;
        for (const ring of rc.rings) {
          this._strokeOpen3D(ctx, ring.subXyz, cam, ring.closed);
        }
        ctx.globalAlpha = 1;
        for (const [lat, lng] of rc.rings[0].raw) {
          const c = this._projectCam(latLngToXyz(lat, lng), cam);
          if (c[2] > 0) {
            ctx.beginPath();
            ctx.arc(cam.cx + c[0] * cam.radius, cam.cy - c[1] * cam.radius, 3.0, 0, Math.PI * 2);
            ctx.fill();
          }
        }
      }
    } else if (rc.type === "route" && !rc.invalid) {
      ctx.beginPath();
      if (this._traceFillPolygon3D(ctx, rc.corridorXyz, cam, rc.containsPoint)) {
        ctx.globalAlpha = 0.12;
        ctx.fill("evenodd");
      }
      ctx.globalAlpha = 0.76;
      ctx.lineWidth = 1.4;
      ctx.setLineDash([5, 4]);
      this._strokeOpen3D(ctx, rc.corridorXyz, cam, true);
      ctx.setLineDash([]);

      // Halo under great-circle route for high contrast over dense cells
      ctx.save();
      ctx.strokeStyle = this.palette.space;
      ctx.globalAlpha = 0.55;
      ctx.lineWidth = 4.4;
      ctx.lineCap = "round";
      this._strokeOpen3D(ctx, rc.arcXyz, cam, false);
      ctx.restore();

      ctx.strokeStyle = this.palette.region;
      ctx.globalAlpha = 0.98;
      ctx.lineWidth = 2.5;
      ctx.lineCap = "round";
      this._strokeOpen3D(ctx, rc.arcXyz, cam, false);
      for (const [lat, lng] of rc.endpoints) {
        const c = this._projectCam(latLngToXyz(lat, lng), cam);
        if (c[2] > 0) {
          const sx = cam.cx + c[0] * cam.radius;
          const sy = cam.cy - c[1] * cam.radius;
          ctx.beginPath();
          ctx.arc(sx, sy, 6.2, 0, Math.PI * 2);
          ctx.strokeStyle = this.palette.region;
          ctx.lineWidth = 1.4;
          ctx.globalAlpha = 0.7;
          ctx.stroke();
          ctx.globalAlpha = 1;
          ctx.beginPath();
          ctx.arc(sx, sy, 3.6, 0, Math.PI * 2);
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

  _fillPolys2D(ctx, polys, box, fillRule = "nonzero") {
    if (!polys || !polys.length) return;
    ctx.beginPath();
    for (const poly of polys) {
      if (poly.length < 3) continue;
      for (let i = 0; i < poly.length; i++) {
        const [sx, sy] = this.project2D(poly[i][1], poly[i][0], box);
        if (i === 0) ctx.moveTo(sx, sy);
        else ctx.lineTo(sx, sy);
      }
      ctx.closePath();
    }
    ctx.fill(fillRule);
  }

  _strokeSegs2D(ctx, segs, box) {
    if (!segs || !segs.length) return;
    ctx.beginPath();
    for (const seg of segs) {
      if (seg.length < 2) continue;
      for (let i = 0; i < seg.length; i++) {
        const [sx, sy] = this.project2D(seg[i][1], seg[i][0], box);
        if (i === 0) ctx.moveTo(sx, sy);
        else ctx.lineTo(sx, sy);
      }
    }
    ctx.stroke();
  }

  _render2D(ctx) {
    const baseBox = this._get2DBox();
    const isWrapped = this.pan2d.zoom > 1.001;
    const clipX = isWrapped ? 0 : baseBox.x0;
    const clipW = isWrapped ? this.width : baseBox.mapW;
    const clipY = Math.max(0, baseBox.y0);
    const clipBottom = Math.min(this.height, baseBox.y0 + baseBox.mapH);
    const clipH = Math.max(1, clipBottom - clipY);

    // P1 #3: Compute visible horizontal world wrap shifts k so +/-180 deg scenes fill the stage seamlessly.
    const tileShifts = [];
    if (!isWrapped) {
      tileShifts.push(0);
    } else {
      const kMin = Math.floor((0 - baseBox.x0) / baseBox.mapW) - 1;
      const kMax = Math.ceil((this.width - baseBox.x0) / baseBox.mapW);
      for (let k = kMin; k <= kMax; k++) {
        const tx = baseBox.x0 + k * baseBox.mapW;
        if (tx + baseBox.mapW >= -2 && tx <= this.width + 2) {
          tileShifts.push(k);
        }
      }
      if (!tileShifts.length) tileShifts.push(0);
    }

    ctx.save();
    ctx.beginPath();
    ctx.rect(clipX, clipY, clipW, clipH);
    ctx.fillStyle = this.palette.ocean;
    ctx.fill();
    ctx.clip();

    for (const k of tileShifts) {
      const box = {
        x0: baseBox.x0 + k * baseBox.mapW,
        y0: baseBox.y0,
        mapW: baseBox.mapW,
        mapH: baseBox.mapH,
      };
      this._render2DTile(ctx, box);
    }

    ctx.restore();

    // Crisp map frame border
    ctx.strokeStyle = this.palette.rim;
    ctx.lineWidth = 1.25;
    ctx.strokeRect(clipX, clipY, clipW, clipH);
  }

  _render2DTile(ctx, box) {
    // Graticule (including highlighted Equator and +/-180 deg antimeridian seam)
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
    // Highlight +/-180 deg antimeridian seam on wrapped 2D tiles
    if (this.pan2d.zoom > 1.001) {
      ctx.strokeStyle = this.palette.meridianSpecial;
      ctx.globalAlpha = 0.72;
      ctx.setLineDash([5, 4]);
      ctx.beginPath();
      ctx.moveTo(box.x0, box.y0);
      ctx.lineTo(box.x0, box.y0 + box.mapH);
      ctx.stroke();
      ctx.setLineDash([]);
    }
    ctx.globalAlpha = 1;

    // Coastlines: fill closures separately from physical shoreline strokes (M12).
    // Hide simplified world coastlines above 25x 2D zoom to avoid coarse straight segments.
    if (this.layers.coastlines && this.pan2d.zoom <= 25) {
      ctx.fillStyle = this.palette.land;
      ctx.strokeStyle = this.palette.coast;
      ctx.lineWidth = 1.0;
      for (const item of PREPARED_COASTLINES) {
        this._fillPolys2D(ctx, item.fill2D, box);
        this._strokeSegs2D(ctx, item.stroke2D, box);
      }
    }

    // All 12 unique S2 Cube Face edges in 2D (B09)
    if (this.layers.cubeFaces) {
      ctx.strokeStyle = this.palette.cubeFace;
      ctx.lineWidth = 1.2;
      ctx.globalAlpha = 0.78;
      ctx.setLineDash([6, 4]);
      for (const edge of S2_CUBE_EDGES) {
        this._strokeSegs2D(ctx, splitEdgesFor2D(edge.map((p) => p.ll), false), box);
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

    // Covered S2 Cells (fill + separate source-edge stroke — B11)
    this._renderCells2D(ctx, box);

    // Cover-cell centers in S2 ID order in 2D (B14)
    if (this.layers.hilbert && this._orderPathCache && this._orderPathCache.segments.length > 0) {
      const { segments, pulseLl } = this._orderPathCache;
      ctx.strokeStyle = this.palette.hilbert;
      for (const seg of segments) {
        ctx.lineWidth = seg.contiguous ? 1.85 : 1.25;
        ctx.globalAlpha = seg.contiguous ? 0.92 : 0.56;
        ctx.setLineDash(seg.contiguous ? [] : [4, 4]);
        this._strokeSegs2D(ctx, seg.segs2D, box);
      }
      ctx.setLineDash([]);
      if (pulseLl.length > 1) {
        const idx = Math.min(pulseLl.length - 1, Math.floor(this.hilbertPhase * (pulseLl.length - 1)));
        const [px, py] = this.project2D(pulseLl[idx][0], pulseLl[idx][1], box);
        ctx.globalAlpha = 1;
        ctx.fillStyle = this.palette.hilbert;
        ctx.beginPath();
        ctx.arc(px, py, 4.0, 0, Math.PI * 2);
        ctx.fill();
      }
      ctx.globalAlpha = 1;
    }

    // Query Region in 2D (B11: fill polar/seam closures separately from source boundary strokes)
    if (this._regionCache) {
      this._renderRegion2D(ctx, box);
    }

    if (this.indexDemo) this._renderIndexDemo(ctx, null, box);

    // Probe cell and crosshair
    if (this.probedCell) {
      ctx.fillStyle = this.palette.cellActive;
      ctx.globalAlpha = 0.32;
      this._fillPolys2D(ctx, this.probedCell._fill2D, box);
      ctx.strokeStyle = this.palette.cellActive;
      ctx.globalAlpha = 0.96;
      ctx.lineWidth = 2.0;
      this._strokeSegs2D(ctx, this.probedCell._stroke2D, box);
      ctx.globalAlpha = 1;
    }
    if (this.probePoint) {
      const [px, py] = this.project2D(this.probePoint.lat, this.probePoint.lng, box);
      this._drawCrosshair(ctx, px, py);
    }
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

      ctx.fillStyle = isSelected || isHovered ? this.palette.cellActive : this.palette.cellFill;
      ctx.globalAlpha = isSelected ? 0.44 : isHovered ? 0.34 : 0.16 + ratio * 0.16;
      this._fillPolys2D(ctx, cell._fill2D, box);

      ctx.strokeStyle = isSelected || isHovered ? this.palette.cellActive : this.palette.cellStroke;
      ctx.globalAlpha = isSelected || isHovered ? 0.96 : 0.72;
      ctx.lineWidth = isSelected ? 2.0 : isHovered ? 1.6 : 1.0;
      this._strokeSegs2D(ctx, cell._stroke2D, box);
    }
    ctx.globalAlpha = 1;
  }

  _renderRegion2D(ctx, box) {
    const rc = this._regionCache;
    ctx.strokeStyle = this.palette.region;
    ctx.fillStyle = this.palette.region;
    ctx.lineWidth = 2.0;

    if (rc.type === "cap") {
      ctx.globalAlpha = 0.14;
      this._fillPolys2D(ctx, rc.fill2D, box);
      ctx.globalAlpha = 0.95;
      this._strokeSegs2D(ctx, rc.stroke2D, box);
    } else if (rc.type === "rect") {
      for (const [lo, hi] of rc.ranges) {
        const [x0, y0] = this.project2D(rc.neLat, lo, box);
        const [x1, y1] = this.project2D(rc.swLat, hi, box);
        ctx.globalAlpha = 0.14;
        ctx.fillRect(x0, y0, x1 - x0, y1 - y0);
        // Stroke only true boundary edges (omit artificial +/-180 seam edges on wrapped rect)
        ctx.globalAlpha = 0.95;
        ctx.beginPath();
        ctx.moveTo(x0, y0);
        ctx.lineTo(x1, y0);
        ctx.moveTo(x0, y1);
        ctx.lineTo(x1, y1);
        if (rc.ranges.length === 1 || lo !== -180) {
          ctx.moveTo(x0, y0);
          ctx.lineTo(x0, y1);
        }
        if (rc.ranges.length === 1 || hi !== 180) {
          ctx.moveTo(x1, y0);
          ctx.lineTo(x1, y1);
        }
        ctx.stroke();
      }
    } else if (rc.type === "polygon") {
      const allFill = [];
      for (const ring of rc.rings) {
        if (ring.closed) allFill.push(...ring.fill2D);
      }
      ctx.globalAlpha = 0.14;
      this._fillPolys2D(ctx, allFill, box, "evenodd");
      ctx.globalAlpha = 0.95;
      for (const ring of rc.rings) {
        this._strokeSegs2D(ctx, ring.stroke2D, box);
      }
    } else if (rc.type === "route" && !rc.invalid) {
      ctx.globalAlpha = 0.12;
      this._fillPolys2D(ctx, rc.corridorFill2D, box);
      ctx.globalAlpha = 0.7;
      ctx.lineWidth = 1.4;
      ctx.setLineDash([5, 4]);
      this._strokeSegs2D(ctx, rc.corridorStroke2D, box);
      ctx.setLineDash([]);

      ctx.globalAlpha = 0.98;
      ctx.lineWidth = 2.4;
      this._strokeSegs2D(ctx, rc.arcSegs2D, box);
      for (const [lat, lng] of rc.endpoints) {
        const [sx, sy] = this.project2D(lat, lng, box);
        ctx.beginPath();
        ctx.arc(sx, sy, 4.0, 0, Math.PI * 2);
        ctx.fill();
      }
    }
    ctx.globalAlpha = 1;
  }

  _drawTagBadge(ctx, x, y, text, accentColor) {
    ctx.save();
    ctx.font = `600 11px ${this.palette.fontMono}`;
    const padX = 5;
    const h = 18;
    const w = Math.ceil(ctx.measureText(text).width) + padX * 2;
    const bx = Math.max(4, Math.min(this.width - w - 4, Math.round(x)));
    const by = Math.max(4, Math.min(this.height - h - 4, Math.round(y - h * 0.5)));
    ctx.fillStyle = this.palette.paper2;
    ctx.globalAlpha = 0.92;
    ctx.beginPath();
    ctx.roundRect(bx, by, w, h, 3);
    ctx.fill();
    ctx.globalAlpha = 1;
    ctx.strokeStyle = accentColor;
    ctx.lineWidth = 1.1;
    ctx.stroke();
    ctx.fillStyle = this.palette.ink;
    ctx.textAlign = "left";
    ctx.textBaseline = "middle";
    ctx.fillText(text, bx + padX, by + h * 0.5 + 0.5);
    ctx.restore();
  }

  _renderIndexDemo(ctx, cam, box) {
    const project = ([lng, lat]) => {
      if (box) return this.project2D(lat, lng, box);
      const [x, y, z] = this._projectCam(latLngToXyz(lat, lng), cam);
      return z < 0 ? null : [cam.cx + x * cam.radius, cam.cy - y * cam.radius];
    };
    ctx.save();
    ctx.lineJoin = "round";
    ctx.lineCap = "round";

    // 1. Subtle tinted fills for the 2 demo polygons (#2 outer polygon, #3 dashed query window)
    for (const path of this.indexDemo.paths) {
      if (!path.closed) continue;
      ctx.fillStyle = path.dashed ? this.palette.demoWindow : this.palette.demoPoly;
      ctx.globalAlpha = path.dashed ? 0.08 : 0.12;
      if (box) {
        this._fillPolys2D(ctx, path.fill2D, box, "evenodd");
      } else {
        ctx.beginPath();
        if (this._traceFillPolygon3D(ctx, path.xyz, cam, path.containsPoint)) {
          ctx.fill("evenodd");
        }
      }
    }

    // 2. Stroke all 3 demo paths with clear visual hierarchy
    ctx.globalAlpha = 1;
    for (const path of this.indexDemo.paths) {
      if (path.nearest) {
        // High-contrast dark halo under nearest edge
        ctx.strokeStyle = this.palette.space;
        ctx.lineWidth = 6.2;
        ctx.globalAlpha = 0.65;
        ctx.setLineDash([]);
        if (box) this._strokeSegs2D(ctx, path.stroke2D, box);
        else this._strokeOpen3D(ctx, path.xyz, cam, path.closed);
      }
      ctx.globalAlpha = 1;
      ctx.strokeStyle = path.nearest
        ? this.palette.probe
        : path.dashed
          ? this.palette.demoWindow
          : this.palette.demoPoly;
      ctx.lineWidth = path.nearest ? 3.4 : 1.9;
      ctx.setLineDash(path.dashed ? [6, 4] : []);
      if (box) this._strokeSegs2D(ctx, path.stroke2D, box);
      else this._strokeOpen3D(ctx, path.xyz, cam, path.closed);
    }
    ctx.setLineDash([]);

    // 3. Nearest-edge visual connector from query crosshair to closest edge point
    const target = project(this.indexDemo.target);
    const closestPt = this.indexDemo.closestPtLngLat ? project(this.indexDemo.closestPtLngLat) : null;
    if (target && closestPt) {
      ctx.save();
      ctx.strokeStyle = this.palette.probe;
      ctx.lineWidth = 1.5;
      ctx.setLineDash([3, 3]);
      ctx.beginPath();
      ctx.moveTo(target[0], target[1]);
      ctx.lineTo(closestPt[0], closestPt[1]);
      ctx.stroke();
      ctx.setLineDash([]);
      ctx.fillStyle = this.palette.probe;
      ctx.beginPath();
      ctx.arc(closestPt[0], closestPt[1], 3.5, 0, Math.PI * 2);
      ctx.fill();
      ctx.restore();
    }

    // 4. Shape #0 point marker + compact index labels
    const dotPt = project(this.indexDemo.point);
    if (dotPt) {
      ctx.beginPath();
      ctx.arc(dotPt[0], dotPt[1], 4.8, 0, Math.PI * 2);
      ctx.fillStyle = this.palette.probe;
      ctx.fill();
      ctx.lineWidth = 1.6;
      ctx.strokeStyle = this.palette.paper;
      ctx.stroke();
      this._drawTagBadge(ctx, dotPt[0] + 8, dotPt[1], "#0", this.palette.probe);
    }

    for (const path of this.indexDemo.paths) {
      if (!path.labelLngLat) continue;
      const lp = project(path.labelLngLat);
      if (!lp) continue;
      if (path.nearest) {
        const tag = this.indexDemo.distanceKm ? `#${path.id} · ${this.indexDemo.distanceKm} km` : `#${path.id}`;
        this._drawTagBadge(ctx, lp[0] + 8, lp[1] - 4, tag, this.palette.probe);
      } else {
        this._drawTagBadge(
          ctx,
          lp[0] + 6,
          lp[1] - 4,
          `#${path.id}`,
          path.dashed ? this.palette.demoWindow : this.palette.demoPoly
        );
      }
    }

    if (target) {
      this._drawCrosshair(ctx, ...target);
    }
    ctx.restore();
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
