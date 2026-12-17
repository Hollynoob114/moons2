///|
/// Cached geometric `S2Cell` operations matching Google S2 Geometry (`s2cell.cc`):
/// fast subdivision, vertices, inward edge normals, areas, cap/rect bounds,
/// exact face-basis `(u, v, w)` point/edge/cell distances, and `S2Region` impl.

///|
/// Minimum latitude of polar face cells (faces 2 and 5): `asin(sqrt(1/3)) - 0.5*DBL_EPSILON`.
let pole_min_lat : Double = @math.asin((1.0 / 3.0).sqrt()) - 0.5 * DBL_EPSILON

///|
/// `pi / 4`.
let m_pi_4 : Double = @math.PI / 4.0

// ============================================================================
// Constructors
// ============================================================================

///|
/// Constructs an `S2Cell` from a valid `S2CellId`, caching face, level,
/// orientation, and `(u, v)` bounds.
pub fn S2Cell::from_id(id : S2CellId) -> S2Cell {
  let fij = id.to_face_ij_orientation()
  let level = id.level()
  let size = S2CellId::size_ij_for_level(level)
  let i0 = fij.i & -size
  let j0 = fij.j & -size
  let u0 = st_to_uv(ij_to_st_min(i0))
  let u1 = st_to_uv(ij_to_st_min(i0 + size))
  let v0 = st_to_uv(ij_to_st_min(j0))
  let v1 = st_to_uv(ij_to_st_min(j0 + size))
  {
    id,
    face: fij.face,
    level,
    orientation: fij.orientation,
    uv: { u: { lo: u0, hi: u1, }, v: { lo: v0, hi: v1, }, },
  }
}

///|
/// Checked constructor returning `Err(InvalidCellId(_))` if `id` is invalid.
pub fn S2Cell::from_id_checked(id : S2CellId) -> Result[S2Cell, S2Error] {
  if !id.is_valid() {
    Err(InvalidCellId(id.value))
  } else {
    Ok(S2Cell::from_id(id))
  }
}

///|
/// Constructs a level-0 `S2Cell` for cube `face` (`0..5`).
pub fn S2Cell::from_face(face : Int32) -> S2Cell {
  S2Cell::from_id(S2CellId::from_face(face))
}

///|
/// Constructs the leaf (level-30) `S2Cell` containing `p`.
pub fn S2Cell::from_point(p : S2Point) -> S2Cell {
  S2Cell::from_id(S2CellId::from_point(p))
}

///|
/// Constructs the leaf (level-30) `S2Cell` containing `ll`.
pub fn S2Cell::from_lat_lng(ll : S2LatLng) -> S2Cell {
  S2Cell::from_id(S2CellId::from_lat_lng(ll))
}

// ============================================================================
// Subdivision, Vertices, Edges, Center & Areas
// ============================================================================

///|
/// Fast subdivision into the 4 immediate children in Hilbert order without
/// recomputing Hilbert lookup tables from scratch. Returns `[]` for leaf cells.
pub fn S2Cell::children(self : S2Cell) -> Array[S2Cell] {
  if self.level >= MAX_CELL_LEVEL {
    return []
  }
  let (u_mid, v_mid) = self.id.get_center_uv()
  let next_level = self.level + 1
  let mut child_id = self.id.child_begin()
  let r = k_pos_to_ij[self.orientation]
  let out : Array[S2Cell] = []
  for pos = 0; pos < 4; pos = pos + 1 {
    let ij = r[pos]
    let i_bit = ij >> 1
    let j_bit = ij & 1
    let cu : R1Interval = if i_bit == 0 {
      { lo: self.uv.u.lo, hi: u_mid, }
    } else {
      { lo: u_mid, hi: self.uv.u.hi, }
    }
    let cv : R1Interval = if j_bit == 0 {
      { lo: self.uv.v.lo, hi: v_mid, }
    } else {
      { lo: v_mid, hi: self.uv.v.hi, }
    }
    out.push({
      id: child_id,
      face: self.face,
      level: next_level,
      orientation: self.orientation ^ k_pos_to_orientation[pos],
      uv: { u: cu, v: cv, },
    })
    child_id = child_id.next()
  }
  out
}

///|
/// Returns the unnormalized `k`-th vertex (`k` in `0..3` CCW):
/// `0 = (u0, v0)`, `1 = (u1, v0)`, `2 = (u1, v1)`, `3 = (u0, v1)`.
pub fn S2Cell::get_vertex_raw(self : S2Cell, k : Int32) -> S2Point {
  match k & 3 {
    0 => face_uv_to_xyz(self.face, self.uv.u.lo, self.uv.v.lo)
    1 => face_uv_to_xyz(self.face, self.uv.u.hi, self.uv.v.lo)
    2 => face_uv_to_xyz(self.face, self.uv.u.hi, self.uv.v.hi)
    _ => face_uv_to_xyz(self.face, self.uv.u.lo, self.uv.v.hi)
  }
}

///|
/// Returns the unit-sphere `k`-th vertex (`k` in `0..3` CCW).
pub fn S2Cell::get_vertex(self : S2Cell, k : Int32) -> S2Point {
  self.get_vertex_raw(k).normalize()
}

///|
/// Returns the unnormalized inward-pointing normal to edge `k` (`k` in `0..3`):
/// `0` (bottom, `v0`), `1` (right, `u1`), `2` (top, `v1`), `3` (left, `u0`).
pub fn S2Cell::get_edge_raw(self : S2Cell, k : Int32) -> S2Point {
  match k & 3 {
    0 => get_v_norm(self.face, self.uv.v.lo)
    1 => get_u_norm(self.face, self.uv.u.hi)
    2 => get_v_norm(self.face, self.uv.v.hi).neg()
    _ => get_u_norm(self.face, self.uv.u.lo).neg()
  }
}

///|
/// Returns the unit inward-pointing normal to edge `k` (`k` in `0..3`).
pub fn S2Cell::get_edge(self : S2Cell, k : Int32) -> S2Point {
  self.get_edge_raw(k).normalize()
}

///|
/// Returns the unnormalized 3D vector toward the cell's ST midpoint.
pub fn S2Cell::get_center_raw(self : S2Cell) -> S2Point {
  self.id.to_point_raw()
}

///|
/// Returns the unit-sphere `S2Point` at the cell's ST midpoint.
pub fn S2Cell::get_center(self : S2Cell) -> S2Point {
  self.id.to_point()
}

///|
/// Returns the cached `(u, v)` bounding rectangle on this cell's cube face.
pub fn S2Cell::get_bound_uv(self : S2Cell) -> UVRect {
  self.uv
}

///|
/// Returns the exact spherical area in steradians via triangulation
/// `area(v0, v1, v2) + area(v0, v2, v3)`.
pub fn S2Cell::exact_area(self : S2Cell) -> Double {
  let v0 = self.get_vertex(0)
  let v1 = self.get_vertex(1)
  let v2 = self.get_vertex(2)
  let v3 = self.get_vertex(3)
  area(v0, v1, v2) + area(v0, v2, v3)
}

///|
/// Returns the average area of a cell at this cell's level in steradians.
pub fn S2Cell::average_area(self : S2Cell) -> Double {
  avg_area(self.level)
}

///|
/// Returns a fast approximate area in steradians accurate to within ~0.3% for `level >= 2`.
pub fn S2Cell::approx_area(self : S2Cell) -> Double {
  if self.level < 2 {
    return self.average_area()
  }
  let v0 = self.get_vertex(0)
  let v1 = self.get_vertex(1)
  let v2 = self.get_vertex(2)
  let v3 = self.get_vertex(3)
  let flat_area = 0.5 * v2.sub(v0).cross(v3.sub(v1)).norm()
  flat_area *
  2.0 /
  (1.0 + (1.0 - Double::min(flat_area / @math.PI, 1.0)).sqrt())
}

// ============================================================================
// Bounds & Containment
// ============================================================================

///|
/// Returns a tight bounding `S2Cap` centered at the UV midpoint and expanded
/// to contain all 4 vertices.
pub fn S2Cell::get_cap_bound(self : S2Cell) -> S2Cap {
  let u = self.uv.u.center()
  let v = self.uv.v.center()
  let center = face_uv_to_xyz(self.face, u, v).normalize()
  let mut max_r2 = 0.0
  for k = 0; k < 4; k = k + 1 {
    let d2 = S1ChordAngle::between_points(center, self.get_vertex(k)).length2
    if d2 > max_r2 {
      max_r2 = d2
    }
  }
  chord_cap(center, S1ChordAngle::from_length2(max_r2))
}

///|
/// Returns a conservative `S2LatLngRect` bounding this cell, handling level-0
/// face tables, polar closure, and antimeridian wrapping per Google S2 `s2cell.cc`.
pub fn S2Cell::get_rect_bound(self : S2Cell) -> S2LatLngRect {
  if self.level == 0 {
    let (raw_lat, lng) : (R1Interval, S1Interval) = match self.face {
      0 => ({ lo: -m_pi_4, hi: m_pi_4, }, S1Interval::new(-m_pi_4, m_pi_4))
      1 => ({ lo: -m_pi_4, hi: m_pi_4, }, S1Interval::new(m_pi_4, 3.0 * m_pi_4))
      2 => ({ lo: pole_min_lat, hi: m_pi_2, }, S1Interval::full())
      3 =>
        (
          { lo: -m_pi_4, hi: m_pi_4, },
          S1Interval::new(3.0 * m_pi_4, -3.0 * m_pi_4),
        )
      4 =>
        ({ lo: -m_pi_4, hi: m_pi_4, }, S1Interval::new(-3.0 * m_pi_4, -m_pi_4))
      _ => ({ lo: -m_pi_2, hi: -pole_min_lat, }, S1Interval::full())
    }
    let lat : R1Interval = {
      lo: Double::max(-m_pi_2, raw_lat.lo - DBL_EPSILON),
      hi: Double::min(m_pi_2, raw_lat.hi + DBL_EPSILON),
    }
    return { lat, lng, }
  }
  // For level > 0, each cell lies within a single quadrant of (u, v), so lat and
  // lng extrema occur at the 4 corners (with polar closure if a corner hits a pole).
  let mut lat = R1Interval::empty()
  let mut lng = S1Interval::empty()
  let mut hits_pole = false
  for k = 0; k < 4; k = k + 1 {
    let p = self.get_vertex_raw(k)
    let ll = S2LatLng::from_point(p)
    let phi = ll.lat.radians
    lat = lat.add_point(phi)
    if phi.abs() >= m_pi_2 {
      hits_pole = true
    } else {
      lng = lng.add_point(ll.lng.radians)
    }
  }
  let max_err = 2.0 * DBL_EPSILON
  let expanded_lat : R1Interval = {
    lo: Double::max(-m_pi_2, lat.lo - max_err),
    hi: Double::min(m_pi_2, lat.hi + max_err),
  }
  if hits_pole || expanded_lat.lo <= -m_pi_2 || expanded_lat.hi >= m_pi_2 {
    { lat: expanded_lat, lng: S1Interval::full(), }
  } else {
    { lat: expanded_lat, lng: lng.expanded(max_err), }
  }
}

///|
/// Returns `true` if `p` lies in the closed `(u, v)` bounds of this cell,
/// expanding UV bounds by `(5 / 3) * DBL_EPSILON` per Google S2 `s2cell.cc` so
/// `S2Cell::from_point(p).contains_point(p)` always holds.
pub fn S2Cell::contains_point(self : S2Cell, p : S2Point) -> Bool {
  match face_xyz_to_uv(self.face, p) {
    None => false
    Some((u, v)) => {
      let eps = 5.0 / 3.0 * DBL_EPSILON
      u >= self.uv.u.lo - eps &&
      u <= self.uv.u.hi + eps &&
      v >= self.uv.v.lo - eps &&
      v <= self.uv.v.hi + eps
    }
  }
}

///|
/// Returns `true` if `self` contains `other` (including `self == other`).
pub fn S2Cell::contains_cell(self : S2Cell, other : S2Cell) -> Bool {
  self.id.contains(other.id)
}

///|
/// Returns `true` if `self` and `other` intersect.
pub fn S2Cell::may_intersect(self : S2Cell, other : S2Cell) -> Bool {
  self.id.intersects(other.id)
}

// ============================================================================
// Exact Face-Basis (u, v, w) Spherical Distances
// ============================================================================

///|
fn sin2_to_chord_length2(sin2 : Double) -> Double {
  let q = Double::max(0.0, Double::min(1.0, sin2))
  let r = 1.0 - (1.0 - q).sqrt()
  q + r * r
}

///|
/// Sign at a directed endpoint. The exact inward tangent at a is
/// (a × b) × a, so its dot with x is (a × b) · (a × x).
/// No symbolic perturbation: zero denotes the endpoint itself.
fn inward_projection(a : S2Point, b : S2Point, x : S2Point) -> Bool {
  let n = dyadic_cross(a, b)
  let t = dyadic_cross(a, x)
  let side = dyadic_add(
    dyadic_add(dyadic_mul(n.0, t.0), dyadic_mul(n.1, t.1)),
    dyadic_mul(n.2, t.2),
  )
  dyadic_sign(side) > 0
}

///|
/// For unit inputs the rounded normal is proportional to a×b. Allow for
/// rounding it and the two three-component products. A sign inside the
/// uncertainty interval is always resolved on the original vectors.
fn projection_inside(
  x : S2Point,
  a : S2Point,
  b : S2Point,
  n : S2Point,
) -> Bool {
  let err = 32.0 *
    DBL_EPSILON *
    (n.x.abs() + n.y.abs() + n.z.abs() + DBL_EPSILON)
  let left = x.dot(n.cross(a))
  if left < -err {
    return false
  }
  let right = x.dot(b.cross(n))
  if right < -err {
    return false
  }
  (left > err || inward_projection(a, b, x)) &&
  (right > err || inward_projection(b, a, x))
}

///|
/// Keep numerator and denominator normalized separately until after division.
fn plane_height(x : S2Point, a : S2Point, b : S2Point) -> Double {
  if a.x == 0.0 && b.x == 0.0 {
    return x.x.abs()
  }
  if a.y == 0.0 && b.y == 0.0 {
    return x.y.abs()
  }
  if a.z == 0.0 && b.z == 0.0 {
    return x.z.abs()
  }
  let normal = dyadic_cross(a, b)
  let det = dyadic_dot_point(normal, x)
  if det.mant.is_zero() {
    return 0.0
  }
  let de = det.mant.abs().bit_length() + det.exp
  let ne = dyadic_vec_scale(normal)
  let ratio = dyadic_to_scaled_double(det, de).abs() /
    dyadic_vec_to_s2point(normal).norm()
  // A nonzero height smaller than the representable range is still
  // outside a zero-radius query. As for squared chords, reserve zero.
  Double::max(1UL.reinterpret_as_double(), @math.scalbn(ratio, de - ne))
}

///|
/// For directions separated by a few ULPs, radial normalization error
/// can dominate |x-p|. Evaluate tan(angle)=|x×p|/(x·p) on the original
/// binary inputs. Cubic terms are far below one ULP in this range.
fn close_direction_angle(x : S2Point, p : S2Point) -> Double {
  if x == p {
    return 0.0
  }
  let v = dyadic_cross(x, p)
  let scale = dyadic_vec_scale(v)
  let n = dyadic_vec_to_s2point(v).norm()
  if n == 0.0 {
    return 0.0
  }
  let dot = dyadic_dot_point(
    (dyadic_from_double(x.x), dyadic_from_double(x.y), dyadic_from_double(x.z)),
    p,
  )
  let ratio = n / dyadic_to_scaled_double(dot, 0)
  Double::max(1UL.reinterpret_as_double(), @math.scalbn(ratio, scale))
}

///|
fn endpoint_chord(x : S2Point, p : S2Point) -> S1ChordAngle {
  let chord = S1ChordAngle::between_points(x, p)
  if chord.length2 > 0.0 && chord.length2 < 1024.0 * DBL_EPSILON * DBL_EPSILON {
    let d = close_direction_angle(x, p)
    if d == 0.0 {
      return S1ChordAngle::zero()
    }
    return { length2: Double::max(d * d, 1UL.reinterpret_as_double()), }
  }
  chord
}

///|
/// Squared-chord distance from unit point `x` to geodesic edge `(a, b)`,
/// computing projected-plane cosine via `n × x` to stay full-precision near 90 deg
/// per Google S2 `s2edge_distances.cc`.
/// For angular comparisons near pi use `point_to_edge_distance_radians`.
pub fn point_to_edge_distance(
  x : S2Point,
  a : S2Point,
  b : S2Point,
) -> S1ChordAngle {
  let da = endpoint_chord(x, a)
  if a == b || x == a {
    return da
  }
  let db = endpoint_chord(x, b)
  if x == b {
    return db
  }
  let mut best = if da.length2 <= db.length2 { da.length2 } else { db.length2 }
  let n = robust_cross_prod(a, b)
  // x projects onto open interior of edge (a, b) iff dot(x, n x a) > 0 && dot(x, b x n) > 0.
  if projection_inside(x, a, b, n) {
    let n2 = n.norm2()
    if n2 > 0.0 {
      let d = x.dot(n)
      let sin2 = d * d / n2
      let len2 = if sin2 < 0.5 {
        // Rationalize 1-cos(theta) near zero. The norm of a projected
        // floating point unit vector alone can leave a false residual.
        let h2 = if sin2 <= 256.0 * DBL_EPSILON * DBL_EPSILON {
          let h = plane_height(x, a, b)
          if h == 0.0 {
            return S1ChordAngle::zero()
          }
          Double::max(h * h, 1UL.reinterpret_as_double())
        } else {
          sin2
        }
        2.0 * h2 / (1.0 + (1.0 - h2).sqrt())
      } else {
        let qr = 1.0 - (n.cross(x).norm2() / n2).sqrt()
        sin2 + qr * qr
      }
      if len2 < best {
        best = len2
      }
    }
  }
  S1ChordAngle::from_length2(best)
}

///|
/// Angular distance to a minor arc, including a point represented by a == b.
/// When both endpoints are in the opposite hemisphere, every interior point
/// is a normalized convex combination with an even more negative dot product
/// than the larger endpoint dot. The minimum is therefore at an endpoint.
/// Measure both angles before any squared chord can round to 4 near pi.
pub fn point_to_edge_distance_radians(
  x : S2Point,
  a : S2Point,
  b : S2Point,
) -> Double {
  if x.dot(a) < 0.0 && x.dot(b) < 0.0 {
    let da = x.angle(a)
    if a == b {
      da
    } else {
      Double::min(da, x.angle(b))
    }
  } else {
    let chord = point_to_edge_distance(x, a, b)
    // Around a right angle the dot product resolves differences that can
    // disappear in |x-a|². Re-evaluate the angle, never round a range to pi/2.
    if (chord.length2 - 2.0).abs() < 1.0e-12 {
      if a == b {
        return x.angle(a)
      }
      let n = robust_cross_prod(a, b)
      if projection_inside(x, a, b, n) {
        return @math.atan2(x.dot(n).abs(), n.cross(x).norm())
      }
      return Double::min(x.angle(a), x.angle(b))
    }
    if chord.length2 >= 1.0e-300 || chord.length2 == 0.0 {
      return chord.radians()
    }
    // Avoid a second rounding of subnormal squares. The projection
    // signs decide which angular formula is valid, even when both
    // endpoint and interior squared distances have the same marker.
    if a != b {
      let n = robust_cross_prod(a, b)
      if projection_inside(x, a, b, n) {
        return plane_height(x, a, b)
      }
      // Both squared endpoints can be zero in binary64. Compare angles
      // when both directions are close, including the reversed edge.
      let da = x.sub(a).norm2()
      let db = x.sub(b).norm2()
      if Double::max(da, db) < 1024.0 * DBL_EPSILON * DBL_EPSILON {
        return Double::min(
          close_direction_angle(x, a),
          close_direction_angle(x, b),
        )
      }
      if db < da {
        return close_direction_angle(x, b)
      }
    }
    close_direction_angle(x, a)
  }
}

///|
fn S2Cell::get_distance_internal(
  self : S2Cell,
  target_xyz : S2Point,
  to_interior : Bool,
) -> S1ChordAngle {
  let p = face_xyz_to_uvw(self.face, target_xyz)
  let u0 = self.uv.u.lo
  let u1 = self.uv.u.hi
  let v0 = self.uv.v.lo
  let v1 = self.uv.v.hi
  // Signed inward dot products with unnormalized edge normals in face (u, v, w) basis:
  let d_left = p.x - p.z * u0
  let d_right = p.z * u1 - p.x
  let d_bottom = p.y - p.z * v0
  let d_top = p.z * v1 - p.y
  let inside = d_left >= 0.0 &&
    d_right >= 0.0 &&
    d_bottom >= 0.0 &&
    d_top >= 0.0
  if inside {
    if to_interior {
      return S1ChordAngle::zero()
    }
    let q0 = d_left * d_left / (1.0 + u0 * u0)
    let q1 = d_right * d_right / (1.0 + u1 * u1)
    let q2 = d_bottom * d_bottom / (1.0 + v0 * v0)
    let q3 = d_top * d_top / (1.0 + v1 * v1)
    let q_min = Double::min(Double::min(q0, q1), Double::min(q2, q3))
    return S1ChordAngle::from_length2(sin2_to_chord_length2(q_min))
  }
  // Outside the cell: test projection onto any outside edge interior, plus all 4 vertices.
  // Use projected-plane cosine `sqrt(other^2 + w_proj^2 / (1 + coord^2))` for full precision near 90 deg.
  let mut best_len2 = MAX_CHORD_LENGTH2
  if d_left < 0.0 {
    let n2 = 1.0 + u0 * u0
    let w_proj = p.z + u0 * p.x
    let s = p.y * n2
    if w_proj > 0.0 && s > v0 * w_proj && s < v1 * w_proj {
      let qr = 1.0 - (p.y * p.y + w_proj * w_proj / n2).sqrt()
      let len2 = d_left * d_left / n2 + qr * qr
      if len2 < best_len2 {
        best_len2 = len2
      }
    }
  }
  if d_right < 0.0 {
    let n2 = 1.0 + u1 * u1
    let w_proj = p.z + u1 * p.x
    let s = p.y * n2
    if w_proj > 0.0 && s > v0 * w_proj && s < v1 * w_proj {
      let qr = 1.0 - (p.y * p.y + w_proj * w_proj / n2).sqrt()
      let len2 = d_right * d_right / n2 + qr * qr
      if len2 < best_len2 {
        best_len2 = len2
      }
    }
  }
  if d_bottom < 0.0 {
    let n2 = 1.0 + v0 * v0
    let w_proj = p.z + v0 * p.y
    let s = p.x * n2
    if w_proj > 0.0 && s > u0 * w_proj && s < u1 * w_proj {
      let qr = 1.0 - (p.x * p.x + w_proj * w_proj / n2).sqrt()
      let len2 = d_bottom * d_bottom / n2 + qr * qr
      if len2 < best_len2 {
        best_len2 = len2
      }
    }
  }
  if d_top < 0.0 {
    let n2 = 1.0 + v1 * v1
    let w_proj = p.z + v1 * p.y
    let s = p.x * n2
    if w_proj > 0.0 && s > u0 * w_proj && s < u1 * w_proj {
      let qr = 1.0 - (p.x * p.x + w_proj * w_proj / n2).sqrt()
      let len2 = d_top * d_top / n2 + qr * qr
      if len2 < best_len2 {
        best_len2 = len2
      }
    }
  }
  for k = 0; k < 4; k = k + 1 {
    let d2 = S1ChordAngle::between_points(target_xyz, self.get_vertex(k)).length2
    if d2 < best_len2 {
      best_len2 = d2
    }
  }
  S1ChordAngle::from_length2(best_len2)
}

///|
/// Returns the exact spherical distance from this cell to unit point `target`
/// (`zero()` if `target` is inside the cell).
pub fn S2Cell::get_distance_to_point(
  self : S2Cell,
  target : S2Point,
) -> S1ChordAngle {
  self.get_distance_internal(target, true)
}

///|
/// Returns the exact spherical distance from the boundary of this cell to
/// unit point `target` (positive for strictly interior points as well as exterior).
pub fn S2Cell::get_boundary_distance_to_point(
  self : S2Cell,
  target : S2Point,
) -> S1ChordAngle {
  self.get_distance_internal(target, false)
}

///|
/// Returns the exact spherical distance from this cell to geodesic edge `(a, b)`.
pub fn S2Cell::get_distance_to_edge(
  self : S2Cell,
  a : S2Point,
  b : S2Point,
) -> S1ChordAngle {
  if self.contains_point(a) || self.contains_point(b) {
    return S1ChordAngle::zero()
  }
  let verts = [
    self.get_vertex(0),
    self.get_vertex(1),
    self.get_vertex(2),
    self.get_vertex(3),
  ]
  for k = 0; k < 4; k = k + 1 {
    let v0 = verts[k]
    let v1 = verts[(k + 1) & 3]
    if edge_or_vertex_crossing(a, b, v0, v1) {
      return S1ChordAngle::zero()
    }
  }
  let mut best = self.get_distance_to_point(a).length2
  let db = self.get_distance_to_point(b).length2
  if db < best {
    best = db
  }
  for k = 0; k < 4; k = k + 1 {
    let dv = point_to_edge_distance(verts[k], a, b).length2
    if dv < best {
      best = dv
    }
  }
  S1ChordAngle::from_length2(best)
}

///|
/// Returns the exact spherical distance between `self` and `target` cell
/// (`zero()` if intersecting or touching).
pub fn S2Cell::get_distance_to_cell(
  self : S2Cell,
  target : S2Cell,
) -> S1ChordAngle {
  if self.id.intersects(target.id) {
    return S1ChordAngle::zero()
  }
  let mut best = MAX_CHORD_LENGTH2
  for k = 0; k < 4; k = k + 1 {
    let d1 = self.get_distance_to_point(target.get_vertex(k)).length2
    if d1 < best {
      best = d1
    }
    let d2 = target.get_distance_to_point(self.get_vertex(k)).length2
    if d2 < best {
      best = d2
    }
  }
  S1ChordAngle::from_length2(best)
}

// ============================================================================
// S2Region Implementation
// ============================================================================

///|
pub impl S2Region for S2Cell with fn contains_point(self, p) {
  self.contains_point(p)
}

///|
pub impl S2Region for S2Cell with fn contains_cell(self, cell) {
  self.contains_cell(cell)
}

///|
pub impl S2Region for S2Cell with fn may_intersect(self, cell) {
  self.may_intersect(cell)
}

///|
pub impl S2Region for S2Cell with fn get_cap_bound(self) {
  self.get_cap_bound()
}

///|
pub impl S2Region for S2Cell with fn get_rect_bound(self) {
  self.get_rect_bound()
}

///|
pub impl S2Region for S2Cell with fn get_cell_union_bound(self) {
  [self.id]
}
