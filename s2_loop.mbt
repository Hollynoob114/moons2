///|
/// Simple pole-aware spherical loop (`S2Loop`) matching Google S2 Geometry
/// (`s2loop.h` / `s2loop.cc`, `s2loop_measures.cc`, `s2latlng_rect_bounder.cc`,
/// `s2centroids.cc`).
///
/// Uses Google S2's canonical `S2Point::origin()` parity test initialized via
/// `angle_contains_vertex(v0, v1, v2)`, exact dyadic antipode/foldback
/// validation, error-padded closed face-UV edge clipping for `contains_cell`
/// and `may_intersect`, movable-origin signed surface area integration, and
/// exact integrated spherical triangle centroids.

///|
/// Default vertex budget for checked `S2Loop` construction.
pub const MAX_LOOP_VERTICES : Int32 = 8192

///|
/// Canonical IEEE-754 bit key for an `S2Point`, folding `-0.0` to `+0.0` so
/// equal `S2Point` values always hash to the exact same key.
fn point_bit_key(p : S2Point) -> (UInt64, UInt64, UInt64) {
  (
    (p.x + 0.0).reinterpret_as_uint64(),
    (p.y + 0.0).reinterpret_as_uint64(),
    (p.z + 0.0).reinterpret_as_uint64(),
  )
}

///|
/// Exact antipodality test: returns `true` iff `a` and `b` are negatively
/// proportional (`dot < 0` and exact dyadic `a x b == 0`).
fn are_exact_antipodes(a : S2Point, b : S2Point) -> Bool {
  if a.dot(b) >= 0.0 {
    return false
  }
  let c = dyadic_cross(a, b)
  c.0.mant.is_zero() && c.1.mant.is_zero() && c.2.mant.is_zero()
}

///|
/// Tests exact geographic antipodality in degree coordinates before trig rounding.
fn are_geographic_antipodes(
  lat1 : Double,
  lng1 : Double,
  lat2 : Double,
  lng2 : Double,
) -> Bool {
  if (lat1 == 90.0 && lat2 == -90.0) || (lat1 == -90.0 && lat2 == 90.0) {
    return true
  }
  lat1 == -lat2 && (lng1 - lng2).abs() == 180.0
}

///|
/// Exact unperturbed 180-degree foldback test: returns `true` iff `prev, curr, next`
/// are exactly coplanar (`dyadic_3x3_det == 0`) AND the outgoing edge `curr -> next`
/// reverses direction back along `prev -> curr`.
fn is_exact_foldback(prev : S2Point, curr : S2Point, next : S2Point) -> Bool {
  if !dyadic_3x3_det(prev, curr, next).mant.is_zero() {
    return false
  }
  // prev, curr, next lie on the exact same great circle; check whether
  // (curr x prev) and (next x curr) point in opposite directions (180-deg turn).
  let n1 = robust_cross_prod(curr, prev)
  let n2 = robust_cross_prod(next, curr)
  n1.dot(n2) < 0.0
}

///|
/// Returns a fresh snapshot copy of `ring` so external mutation of vertex arrays
/// cannot affect validated owners (e.g. `S2Polygon`).
fn clone_loop(ring : S2Loop) -> S2Loop {
  let pts : Array[S2Point] = []
  for i = 0; i < ring.vertices.length(); i = i + 1 {
    pts.push(ring.vertices[i])
  }
  { kind: ring.kind, vertices: pts, origin_inside: ring.origin_inside, }
}

///|
/// Tests whether wedge `A = (a0, ab1, a2)` contains wedge `B = (b0, ab1, b2)`
/// around shared vertex `ab1` (interiors to the left of `a0->ab1->a2` and `b0->ab1->b2`).
fn wedge_contains(
  a0 : S2Point,
  ab1 : S2Point,
  a2 : S2Point,
  b0 : S2Point,
  b2 : S2Point,
) -> Bool {
  ordered_ccw(a2, b2, a0, ab1) && ordered_ccw(b2, b0, a0, ab1)
}

///|
/// Tests whether the interiors of wedges `A = (a0, ab1, a2)` and `B = (b0, ab1, b2)`
/// around shared vertex `ab1` intersect (Google S2 `S2::WedgeIntersects`).
fn wedge_intersects(
  a0 : S2Point,
  ab1 : S2Point,
  a2 : S2Point,
  b0 : S2Point,
  b2 : S2Point,
) -> Bool {
  !(ordered_ccw(a0, b2, b0, ab1) && ordered_ccw(b0, a2, a0, ab1))
}

///|
/// Clips 1D interval `[t_min, t_max]` against linear inequality `f0 + t*(f1 - f0) >= 0`.
fn clip_linear_ge_zero(
  f0 : Double,
  f1 : Double,
  t_min : Double,
  t_max : Double,
) -> (Double, Double, Bool) {
  if f0 < 0.0 && f1 < 0.0 {
    return (t_min, t_max, false)
  }
  if f0 >= 0.0 && f1 >= 0.0 {
    return (t_min, t_max, true)
  }
  let denom = f1 - f0
  if denom == 0.0 {
    return (t_min, t_max, f0 >= 0.0)
  }
  let t_cross = -f0 / denom
  if f0 < 0.0 {
    let lo = if t_cross > t_min { t_cross } else { t_min }
    (lo, t_max, lo <= t_max + 16.0 * DBL_EPSILON)
  } else {
    let hi = if t_cross < t_max { t_cross } else { t_max }
    (t_min, hi, t_min <= hi + 16.0 * DBL_EPSILON)
  }
}

///|
/// Conservative closed face-UV edge-vs-cell intersection test matching Google S2
/// `s2loop.cc` / `s2edge_clipping.cc`: tests whether the minor geodesic arc
/// `(a, b)` intersects or touches the closed error-expanded `(u, v)` rectangle
/// of `cell` on `cell.face`.
fn edge_intersects_padded_cell(a : S2Point, b : S2Point, cell : S2Cell) -> Bool {
  let pa = face_xyz_to_uvw(cell.face, a)
  let pb = face_xyz_to_uvw(cell.face, b)
  // Minor arc cannot enter positive face half-space w > 0 if both endpoints have w <= 0.
  if pa.z <= 0.0 && pb.z <= 0.0 {
    return false
  }
  let uv_pad = 32.0 * DBL_EPSILON
  let u_lo = cell.uv.u.lo - uv_pad
  let u_hi = cell.uv.u.hi + uv_pad
  let v_lo = cell.uv.v.lo - uv_pad
  let v_hi = cell.uv.v.hi + uv_pad
  let (t0, t1, ok0) = clip_linear_ge_zero(pa.z, pb.z, 0.0, 1.0)
  if !ok0 {
    return false
  }
  let (t0, t1, ok1) = clip_linear_ge_zero(
    pa.x - u_lo * pa.z,
    pb.x - u_lo * pb.z,
    t0,
    t1,
  )
  if !ok1 {
    return false
  }
  let (t0, t1, ok2) = clip_linear_ge_zero(
    u_hi * pa.z - pa.x,
    u_hi * pb.z - pb.x,
    t0,
    t1,
  )
  if !ok2 {
    return false
  }
  let (t0, t1, ok3) = clip_linear_ge_zero(
    pa.y - v_lo * pa.z,
    pb.y - v_lo * pb.z,
    t0,
    t1,
  )
  if !ok3 {
    return false
  }
  let (t0, t1, ok4) = clip_linear_ge_zero(
    v_hi * pa.z - pa.y,
    v_hi * pb.z - pb.y,
    t0,
    t1,
  )
  if !ok4 {
    return false
  }
  // Confirm the clipped interval actually lies in the positive face half-space w > 0.
  let t_mid = Double::max(0.0, Double::min(1.0, 0.5 * (t0 + t1)))
  let z_mid = (1.0 - t_mid) * pa.z + t_mid * pb.z
  z_mid > 0.0
}

///|
/// Computes the tight conservative `S2LatLngRect` bounding a single geodesic
/// edge `(a, b)`, accounting for great-circle latitude extrema, antimeridian
/// wrap, and exact vector-colatitude opposite-meridian pole selection.
fn geodesic_edge_rect_bound(a : S2Point, b : S2Point) -> S2LatLngRect {
  let lla = S2LatLng::from_point(a)
  let llb = S2LatLng::from_point(b)
  let mut lat = R1Interval::from_point_pair(lla.lat.radians, llb.lat.radians)
  let r_xy_a = hypot2(a.x, a.y)
  let r_xy_b = hypot2(b.x, b.y)
  let lng_diff = (lla.lng.radians - llb.lng.radians).abs()
  // Opposite meridians (or edge traversing a pole): select traversed pole via
  // exact vector colatitudes atan2(hypot(x, y), +/-z) without z-cancellation.
  if (lng_diff - @math.PI).abs() <= 1.0e-12 && r_xy_a > 0.0 && r_xy_b > 0.0 {
    let d_np_a = @math.atan2(r_xy_a, a.z)
    let d_np_b = @math.atan2(r_xy_b, b.z)
    let d_sp_a = @math.atan2(r_xy_a, -a.z)
    let d_sp_b = @math.atan2(r_xy_b, -b.z)
    if a.z > 0.0 && b.z > 0.0 {
      lat = lat.add_point(m_pi_2)
    } else if a.z < 0.0 && b.z < 0.0 {
      lat = lat.add_point(-m_pi_2)
    } else if a.z >= 0.0 && b.z <= 0.0 {
      let tol = 8.0 * DBL_EPSILON * Double::max(d_np_a, d_sp_b)
      if d_np_a + tol < d_sp_b {
        lat = lat.add_point(m_pi_2)
      } else if d_sp_b + tol < d_np_a {
        lat = lat.add_point(-m_pi_2)
      } else {
        // Numerically unresolved opposite-meridian antipodal edge: conservative full lat.
        lat = { lo: -m_pi_2, hi: m_pi_2, }
      }
    } else {
      let tol = 8.0 * DBL_EPSILON * Double::max(d_np_b, d_sp_a)
      if d_np_b + tol < d_sp_a {
        lat = lat.add_point(m_pi_2)
      } else if d_sp_a + tol < d_np_b {
        lat = lat.add_point(-m_pi_2)
      } else {
        lat = { lo: -m_pi_2, hi: m_pi_2, }
      }
    }
    return { lat, lng: S1Interval::full(), }
  }
  let lng = if r_xy_a == 0.0 && r_xy_b == 0.0 {
    S1Interval::full()
  } else if r_xy_a == 0.0 {
    S1Interval::from_point(llb.lng.radians)
  } else if r_xy_b == 0.0 {
    S1Interval::from_point(lla.lng.radians)
  } else {
    S1Interval::from_point_pair(lla.lng.radians, llb.lng.radians)
  }
  // Check interior latitude extrema of the great circle containing (a, b).
  let n = robust_cross_prod(a, b)
  let n_xy = hypot2(n.x, n.y)
  if n_xy > 0.0 {
    let m : S2Point = { x: n.y, y: -n.x, z: 0.0, }
    let e_north = m.cross(n)
    let e_south = e_north.neg()
    let na = n.cross(a)
    let bn = b.cross(n)
    let max_lat = @math.atan2(n_xy, n.z.abs())
    if e_north.dot(na) >= 0.0 && e_north.dot(bn) >= 0.0 {
      lat = lat.add_point(max_lat)
    }
    if e_south.dot(na) >= 0.0 && e_south.dot(bn) >= 0.0 {
      lat = lat.add_point(-max_lat)
    }
  }
  { lat, lng, }
}

///|
/// Exact integrated spherical triangle centroid `int_T p dA` matching Google S2
/// `S2::TrueCentroid(a, b, c)` (`s2centroids.cc`), evaluated without catastrophic
/// cancellation on tiny triangles by separating `(b - a) x (c - a)` from the
/// `theta / sin(theta) - 1` curvature correction.
fn true_centroid_triangle(a : S2Point, b : S2Point, c : S2Point) -> S2Point {
  fn edge_excess_term(u : S2Point, v : S2Point) -> S2Point {
    let cr = u.cross(v)
    let n = cr.norm()
    let th = stable_angle(u, v)
    if th == 0.0 {
      return { x: 0.0, y: 0.0, z: 0.0, }
    }
    if th < 1.0e-3 {
      let t2 = th * th
      cr.mul(t2 * (1.0 / 6.0 + t2 * (7.0 / 360.0)))
    } else if n > 1.0e-6 {
      cr.mul(th / n - 1.0)
    } else {
      let dir = robust_cross_prod(u, v).normalize()
      dir.mul(th).sub(cr)
    }
  }
  let base = b.sub(a).cross(c.sub(a))
  let t1 = edge_excess_term(b, c)
  let t2 = edge_excess_term(c, a)
  let t3 = edge_excess_term(a, b)
  {
    x: 0.5 * (base.x + t1.x + t2.x + t3.x),
    y: 0.5 * (base.y + t1.y + t2.y + t3.y),
    z: 0.5 * (base.z + t1.z + t2.z + t3.z),
  }
}

// ============================================================================
// Constructors
// ============================================================================

///|
/// Returns the canonical empty spherical loop containing no points.
pub fn S2Loop::empty() -> S2Loop {
  { kind: EmptyLoop, vertices: [], origin_inside: false, }
}

///|
/// Returns the canonical full spherical loop containing the entire sphere.
pub fn S2Loop::full() -> S2Loop {
  { kind: FullLoop, vertices: [], origin_inside: true, }
}

///|
/// Checked constructor with configurable vertex limit (`Err(ResourceLimit)` if
/// exceeded). Validates unit vectors, `O(n)` duplicate vertices, exact dyadic
/// antipodal edges, exact unperturbed 180-degree foldbacks, and cap-culled
/// non-adjacent edge self-intersections, and initializes `origin_inside` via
/// `angle_contains_vertex(v0, v1, v2)`.
pub fn S2Loop::from_points_with_limit(
  vertices : Array[S2Point],
  max_vertices~ : Int32 = MAX_LOOP_VERTICES,
) -> Result[S2Loop, S2Error] {
  let n = vertices.length()
  if max_vertices < 3 {
    return Err(ResourceLimit)
  }
  if n > max_vertices {
    return Err(ResourceLimit)
  }
  if n < 3 {
    return Err(InvalidCoordinates)
  }
  let pts : Array[S2Point] = []
  let seen : Map[(UInt64, UInt64, UInt64), Int32] = Map([])
  for i = 0; i < n; i = i + 1 {
    let p = vertices[i]
    if !p.is_finite() {
      return Err(NonFiniteValue)
    }
    if p.x == 0.0 && p.y == 0.0 && p.z == 0.0 {
      return Err(ZeroVector)
    }
    if !p.is_unit() {
      return Err(NonUnitVector)
    }
    let key = point_bit_key(p)
    match seen.get(key) {
      Some(prev_idx) =>
        if prev_idx + 1 == i {
          return Err(DuplicateVertex(prev_idx))
        } else {
          return Err(DuplicateVertex(i))
        }
      None => seen[key] = i
    }
    pts.push(p)
  }
  // Check exact dyadic antipodality on every edge.
  for i = 0; i < n; i = i + 1 {
    let a = pts[i]
    let b = pts[(i + 1) % n]
    if are_exact_antipodes(a, b) {
      return Err(AntipodalEdge(i))
    }
  }
  // Check exact unperturbed 180-degree foldbacks at every vertex.
  for i = 0; i < n; i = i + 1 {
    let prev = pts[(i + n - 1) % n]
    let curr = pts[i]
    let next = pts[(i + 1) % n]
    if is_exact_foldback(prev, curr, next) {
      return Err(SelfIntersection((i + n - 1) % n, i))
    }
  }
  // Precompute per-edge bounding caps to cull disjoint non-adjacent edge checks.
  let edge_centers : Array[S2Point] = []
  let edge_radii : Array[S1ChordAngle] = []
  for i = 0; i < n; i = i + 1 {
    let a = pts[i]
    let b = pts[(i + 1) % n]
    let mid = a.add(b)
    if mid.norm2() > 0.0 {
      let c = mid.normalize()
      let r = S1ChordAngle::between_points(c, a).plus_error(16.0 * DBL_EPSILON)
      edge_centers.push(c)
      edge_radii.push(r)
    } else {
      edge_centers.push(a)
      edge_radii.push(S1ChordAngle::straight())
    }
  }
  // Check non-adjacent edge self-intersections.
  for i = 0; i < n; i = i + 1 {
    let a0 = pts[i]
    let a1 = pts[(i + 1) % n]
    let ci = edge_centers[i]
    let ri = edge_radii[i]
    for j = i + 2; j < n; j = j + 1 {
      if i == 0 && j == n - 1 {
        continue
      }
      // Conservative spherical cap culling before exact crossing predicate.
      let r_sum = ri.add(edge_radii[j]).plus_error(16.0 * DBL_EPSILON)
      if r_sum.length2 < MAX_CHORD_LENGTH2 &&
        S1ChordAngle::between_points(ci, edge_centers[j]).length2 >
        r_sum.length2 {
        continue
      }
      let b0 = pts[j]
      let b1 = pts[(j + 1) % n]
      if crossing_sign(a0, a1, b0, b1) >= 0 {
        return Err(SelfIntersection(i, j))
      }
    }
  }
  // Initialize origin_inside per Google S2 S2Loop::InitOriginAndBound:
  // start with origin_inside = false, test contains_point(v1), compare with
  // angle_contains_vertex(v0, v1, v2); flip if they disagree.
  let provisional : S2Loop = {
    kind: VertexLoop,
    vertices: pts,
    origin_inside: false,
  }
  let v0 = pts[0]
  let v1 = pts[1]
  let v2 = pts[2]
  let expected = angle_contains_vertex(v0, v1, v2)
  let actual = provisional.contains_point(v1)
  let origin_inside = expected != actual
  Ok({ kind: VertexLoop, vertices: pts, origin_inside, })
}

///|
/// Checked constructor for a simple spherical loop from unit-sphere vertices.
/// Copies the input array and enforces `MAX_LOOP_VERTICES`.
pub fn S2Loop::from_points(
  vertices : Array[S2Point],
) -> Result[S2Loop, S2Error] {
  S2Loop::from_points_with_limit(vertices)
}

///|
/// Checked constructor building a loop from `(lat_deg, lng_deg)` degree pairs
/// within canonical geographic domains `lat in [-90, 90]`, `lng in [-180, 180]`,
/// rejecting geographic antipodal neighbors prior to trigonometric conversion.
pub fn S2Loop::from_lat_lng_degrees(
  coords : Array[(Double, Double)],
) -> Result[S2Loop, S2Error] {
  let n = coords.length()
  if n > MAX_LOOP_VERTICES {
    return Err(ResourceLimit)
  }
  if n < 3 {
    return Err(InvalidCoordinates)
  }
  for i = 0; i < n; i = i + 1 {
    let (lat, lng) = coords[i]
    if !lat.is_finite() || !lng.is_finite() {
      return Err(NonFiniteValue)
    }
    if lat < -90.0 || lat > 90.0 || lng < -180.0 || lng > 180.0 {
      return Err(InvalidCoordinates)
    }
  }
  for i = 0; i < n; i = i + 1 {
    let (lat1, lng1) = coords[i]
    let (lat2, lng2) = coords[(i + 1) % n]
    if are_geographic_antipodes(lat1, lng1, lat2, lng2) {
      return Err(AntipodalEdge(i))
    }
  }
  let pts : Array[S2Point] = []
  for i = 0; i < n; i = i + 1 {
    let (lat, lng) = coords[i]
    pts.push(S2LatLng::from_degrees(lat, lng).to_point())
  }
  S2Loop::from_points(pts)
}

///|
/// Constructs the 4-vertex CCW spherical loop matching `cell`'s boundary.
pub fn S2Loop::from_cell(cell : S2Cell) -> S2Loop {
  let pts = [
    cell.get_vertex(0),
    cell.get_vertex(1),
    cell.get_vertex(2),
    cell.get_vertex(3),
  ]
  let provisional : S2Loop = {
    kind: VertexLoop,
    vertices: pts,
    origin_inside: false,
  }
  let expected = angle_contains_vertex(pts[0], pts[1], pts[2])
  let actual = provisional.contains_point(pts[1])
  { kind: VertexLoop, vertices: pts, origin_inside: expected != actual, }
}

// ============================================================================
// Accessors, Orientation, Area & Centroid
// ============================================================================

///|
/// Returns `true` if this is the canonical empty loop.
pub fn S2Loop::is_empty(self : S2Loop) -> Bool {
  self.kind == EmptyLoop
}

///|
/// Returns `true` if this is the canonical full loop.
pub fn S2Loop::is_full(self : S2Loop) -> Bool {
  self.kind == FullLoop
}

///|
/// Returns `true` if this loop is either empty or full.
pub fn S2Loop::is_empty_or_full(self : S2Loop) -> Bool {
  self.kind != VertexLoop
}

///|
/// Returns the number of vertices (`0` for empty or full loops).
pub fn S2Loop::num_vertices(self : S2Loop) -> Int32 {
  self.vertices.length()
}

///|
/// Returns the `i`-th vertex wrapped cyclically modulo `num_vertices()`.
pub fn S2Loop::vertex(self : S2Loop, i : Int32) -> S2Point {
  let n = self.vertices.length()
  if n == 0 {
    { x: 0.0, y: 0.0, z: 0.0, }
  } else {
    let mut idx = i % n
    if idx < 0 {
      idx = idx + n
    }
    self.vertices[idx]
  }
}

///|
/// Returns the complement loop (reversing vertex order and flipping `origin_inside`).
pub fn S2Loop::invert(self : S2Loop) -> S2Loop {
  match self.kind {
    EmptyLoop => S2Loop::full()
    FullLoop => S2Loop::empty()
    VertexLoop => {
      let n = self.vertices.length()
      let rev : Array[S2Point] = []
      for i = n - 1; i >= 0; i = i - 1 {
        rev.push(self.vertices[i])
      }
      { kind: VertexLoop, vertices: rev, origin_inside: !self.origin_inside, }
    }
  }
}

///|
/// Checks whether the antipode of `apex` stays separated from every loop edge
/// by at least `min_dist2`.
fn S2Loop::antipode_safe_from_boundary(
  self : S2Loop,
  apex : S2Point,
  min_dist2 : Double,
) -> Bool {
  let anti = apex.neg()
  let n = self.vertices.length()
  for i = 0; i < n; i = i + 1 {
    if point_to_edge_distance(
        anti,
        self.vertices[i],
        self.vertices[(i + 1) % n],
      ).length2 <=
      min_dist2 {
      return false
    }
  }
  true
}

///|
/// Cancellation-free signed spherical triangle area using Van Oosterom & Strackee's
/// solid-angle identity `tan(Omega / 2) = det(a, b, c) / (1 + a.b + b.c + c.a)`,
/// escalating to the exact dyadic 3x3 determinant whenever `det` approaches
/// floating-point cancellation so skinny triangles down to `1e-300` steradians
/// retain full precision. Falls back to `signed_area` near antipodal denominators.
fn stable_signed_triangle_area(a : S2Point, b : S2Point, c : S2Point) -> Double {
  if a == b || b == c || c == a {
    return 0.0
  }
  let denom = 1.0 + a.dot(b) + b.dot(c) + c.dot(a)
  if denom > 1.0e-8 {
    let bc = b.cross(c)
    let mut det = a.dot(bc)
    let max_a = Double::max(
      (a.x * bc.x).abs(),
      Double::max((a.y * bc.y).abs(), (a.z * bc.z).abs()),
    )
    let max_bc = Double::max(
      Double::max((b.y * c.z).abs(), (b.z * c.y).abs()),
      Double::max(
        Double::max((b.z * c.x).abs(), (b.x * c.z).abs()),
        Double::max((b.x * c.y).abs(), (b.y * c.x).abs()),
      ),
    )
    if det.abs() <= 1.0e-4 * Double::max(max_a, max_bc) {
      det = dyadic_to_scaled_double(dyadic_3x3_det(a, b, c), 0)
    }
    return 2.0 * @math.atan2(det, denom)
  }
  signed_area(a, b, c)
}

///|
/// Selects candidate fan origins avoiding unstable antipodal diagonals and
/// minimizing surface-area cancellation (including thin long loops).
fn S2Loop::select_fan_origin(self : S2Loop) -> (S2Point, Double)? {
  let n = self.vertices.length()
  let candidates : Array[S2Point] = []
  candidates.push(self.vertices[0])
  // Vertex centroid (optimal for long thin loops like B11!).
  let mut sx = 0.0
  let mut sy = 0.0
  let mut sz = 0.0
  for i = 0; i < n; i = i + 1 {
    sx = sx + self.vertices[i].x
    sy = sy + self.vertices[i].y
    sz = sz + self.vertices[i].z
  }
  let avg : S2Point = { x: sx, y: sy, z: sz, }
  if avg.norm2() > 1.0e-24 {
    candidates.push(avg.normalize())
  }
  // Up to 4 evenly spaced additional vertices.
  if n >= 4 {
    let step = Int32::max(1, n / 4)
    for k = step; k < n; k = k + step {
      candidates.push(self.vertices[k])
    }
  }
  // 6 cube face normals (ideal for equatorial/global hemispheres).
  candidates.push({ x: 0.0, y: 0.0, z: 1.0, })
  candidates.push({ x: 0.0, y: 0.0, z: -1.0, })
  candidates.push({ x: 1.0, y: 0.0, z: 0.0, })
  candidates.push({ x: -1.0, y: 0.0, z: 0.0, })
  candidates.push({ x: 0.0, y: 1.0, z: 0.0, })
  candidates.push({ x: 0.0, y: -1.0, z: 0.0, })

  let mut best : (S2Point, Double)? = None
  let mut best_abs_sum = @double.infinity
  for c = 0; c < candidates.length(); c = c + 1 {
    let p = candidates[c]
    if !self.antipode_safe_from_boundary(p, 1.0e-8) {
      continue
    }
    // Kahan compensated sum of stable_signed_triangle_area(p, v[i], v[i+1]).
    let mut sum = 0.0
    let mut comp = 0.0
    let mut abs_sum = 0.0
    for i = 0; i < n; i = i + 1 {
      let a = self.vertices[i]
      let b = self.vertices[(i + 1) % n]
      if p == a || p == b {
        continue
      }
      let sa = stable_signed_triangle_area(p, a, b)
      let y = sa - comp
      let t = sum + y
      comp = t - sum - y
      sum = t
      abs_sum = abs_sum + sa.abs()
    }
    if abs_sum < best_abs_sum {
      best_abs_sum = abs_sum
      best = Some((p, sum))
      // Fast exit when cancellation ratio is already near 1 (tight local origin).
      if sum.abs() > 0.0 && abs_sum <= 2.0 * sum.abs() && c <= 1 {
        break
      }
    }
  }
  best
}

///|
/// Returns the exact spherical area in steradians in `[0, 4*pi]`.
/// Uses movable-origin compensated signed triangle surface integration avoiding
/// unstable antipodal diagonals and `2*pi` cancellation on thin long loops,
/// falling back to compensated Gauss-Bonnet only if no safe origin exists.
pub fn S2Loop::area(self : S2Loop) -> Double {
  match self.kind {
    EmptyLoop => 0.0
    FullLoop => 4.0 * @math.PI
    VertexLoop => {
      match self.select_fan_origin() {
        Some((p, fan_sum)) => {
          let raw = if self.contains_point(p.neg()) {
            4.0 * @math.PI + fan_sum
          } else {
            fan_sum
          }
          return Double::max(0.0, Double::min(4.0 * @math.PI, raw))
        }
        None => ()
      }
      // Compensated Gauss-Bonnet fallback.
      let n = self.vertices.length()
      let mut turn_sum = 0.0
      let mut comp = 0.0
      for i = 0; i < n; i = i + 1 {
        let prev = self.vertices[(i + n - 1) % n]
        let curr = self.vertices[i]
        let next = self.vertices[(i + 1) % n]
        let y = turn_angle(prev, curr, next) - comp
        let t = turn_sum + y
        comp = t - turn_sum - y
        turn_sum = t
      }
      let raw = 2.0 * @math.PI - turn_sum
      Double::max(0.0, Double::min(4.0 * @math.PI, raw))
    }
  }
}

///|
/// Returns `true` if this loop represents a region of area at most `2*pi`
/// (a single hemisphere or smaller).
pub fn S2Loop::is_normalized(self : S2Loop) -> Bool {
  match self.kind {
    EmptyLoop => true
    FullLoop => false
    VertexLoop => self.area() <= 2.0 * @math.PI
  }
}

///|
/// Inverts the loop if `area() > 2*pi` (flipping `origin_inside` as well),
/// ensuring the returned loop encloses at most a hemisphere.
pub fn S2Loop::normalize(self : S2Loop) -> S2Loop {
  if !self.is_normalized() {
    self.invert()
  } else {
    self
  }
}

///|
/// Returns the exact integrated area-weighted 3D centroid `int_L p dA` on `S^2`
/// matching Google S2 `S2::TrueCentroid` (`(0, 0, 0)` for empty or full loops).
pub fn S2Loop::centroid(self : S2Loop) -> S2Point {
  match self.kind {
    EmptyLoop | FullLoop => { x: 0.0, y: 0.0, z: 0.0, }
    VertexLoop => {
      let n = self.vertices.length()
      match self.select_fan_origin() {
        Some((p, _)) => {
          let mut cx = 0.0
          let mut cy = 0.0
          let mut cz = 0.0
          for i = 0; i < n; i = i + 1 {
            let a = self.vertices[i]
            let b = self.vertices[(i + 1) % n]
            if p == a || p == b {
              continue
            }
            let c = true_centroid_triangle(p, a, b)
            cx = cx + c.x
            cy = cy + c.y
            cz = cz + c.z
          }
          return { x: cx, y: cy, z: cz, }
        }
        None => ()
      }
      // Stokes identity fallback when no safe fan origin exists.
      let mut cx = 0.0
      let mut cy = 0.0
      let mut cz = 0.0
      for i = 0; i < n; i = i + 1 {
        let v0 = self.vertices[i]
        let v1 = self.vertices[(i + 1) % n]
        let theta = stable_angle(v0, v1)
        let normal = robust_cross_prod(v0, v1).normalize()
        cx = cx + 0.5 * theta * normal.x
        cy = cy + 0.5 * theta * normal.y
        cz = cz + 0.5 * theta * normal.z
      }
      { x: cx, y: cy, z: cz, }
    }
  }
}

// ============================================================================
// Containment, Loop Relations & Bounds
// ============================================================================

///|
/// Exact pole-aware point-in-loop containment using `S2Point::origin()` parity
/// and `edge_or_vertex_crossing`.
pub fn S2Loop::contains_point(self : S2Loop, p : S2Point) -> Bool {
  match self.kind {
    EmptyLoop => false
    FullLoop => true
    VertexLoop => {
      let mut inside = self.origin_inside
      let origin = S2Point::origin()
      let n = self.vertices.length()
      for i = 0; i < n; i = i + 1 {
        let v0 = self.vertices[i]
        let v1 = self.vertices[(i + 1) % n]
        if edge_or_vertex_crossing(origin, p, v0, v1) {
          inside = !inside
        }
      }
      inside
    }
  }
}

///|
/// Returns `true` if `self` completely contains `other` (including equal loops).
pub fn S2Loop::contains_loop(self : S2Loop, other : S2Loop) -> Bool {
  if self.is_full() || other.is_empty() {
    return true
  }
  if self.is_empty() || other.is_full() {
    return false
  }
  let na = self.vertices.length()
  let nb = other.vertices.length()
  for i = 0; i < na; i = i + 1 {
    let a0 = self.vertices[i]
    let a1 = self.vertices[(i + 1) % na]
    for j = 0; j < nb; j = j + 1 {
      let b0 = other.vertices[j]
      let b1 = other.vertices[(j + 1) % nb]
      if crossing_sign(a0, a1, b0, b1) > 0 {
        return false
      }
    }
  }
  let mut has_shared = false
  for i = 0; i < na; i = i + 1 {
    let va = self.vertices[i]
    for j = 0; j < nb; j = j + 1 {
      if va == other.vertices[j] {
        has_shared = true
        let a_prev = self.vertices[(i + na - 1) % na]
        let a_next = self.vertices[(i + 1) % na]
        let b_prev = other.vertices[(j + nb - 1) % nb]
        let b_next = other.vertices[(j + 1) % nb]
        if !wedge_contains(a_prev, va, a_next, b_prev, b_next) {
          return false
        }
      }
    }
  }
  if has_shared {
    return true
  }
  self.contains_point(other.vertices[0]) &&
  !other.contains_point(self.vertices[0])
}

///|
/// Returns `true` if `self` and `other` intersect (have a common interior point
/// or crossing boundaries, per Google S2 `S2Loop::Intersects`).
pub fn S2Loop::intersects_loop(self : S2Loop, other : S2Loop) -> Bool {
  if self.is_empty() || other.is_empty() {
    return false
  }
  if self.is_full() || other.is_full() {
    return true
  }
  let na = self.vertices.length()
  let nb = other.vertices.length()
  for i = 0; i < na; i = i + 1 {
    let a0 = self.vertices[i]
    let a1 = self.vertices[(i + 1) % na]
    for j = 0; j < nb; j = j + 1 {
      let b0 = other.vertices[j]
      let b1 = other.vertices[(j + 1) % nb]
      if crossing_sign(a0, a1, b0, b1) > 0 {
        return true
      }
    }
  }
  let mut has_shared = false
  for i = 0; i < na; i = i + 1 {
    let va = self.vertices[i]
    for j = 0; j < nb; j = j + 1 {
      if va == other.vertices[j] {
        has_shared = true
        let a_prev = self.vertices[(i + na - 1) % na]
        let a_next = self.vertices[(i + 1) % na]
        let b_prev = other.vertices[(j + nb - 1) % nb]
        let b_next = other.vertices[(j + 1) % nb]
        if wedge_intersects(a_prev, va, a_next, b_prev, b_next) {
          return true
        }
      }
    }
  }
  if has_shared {
    return false
  }
  self.contains_point(other.vertices[0]) ||
  other.contains_point(self.vertices[0])
}

///|
/// Returns a tight conservative `S2LatLngRect` bounding this loop, accounting
/// for great-circle latitude extrema, antimeridian crossing, and pole containment.
pub fn S2Loop::get_rect_bound(self : S2Loop) -> S2LatLngRect {
  match self.kind {
    EmptyLoop => S2LatLngRect::empty()
    FullLoop => S2LatLngRect::full()
    VertexLoop => {
      let n = self.vertices.length()
      let mut bound = S2LatLngRect::empty()
      for i = 0; i < n; i = i + 1 {
        let edge_rect = geodesic_edge_rect_bound(
          self.vertices[i],
          self.vertices[(i + 1) % n],
        )
        bound = bound.union(edge_rect)
      }
      bound = bound.expanded(
        S2LatLng::from_radians(4.0 * DBL_EPSILON, 4.0 * DBL_EPSILON),
      )
      let north_pole : S2Point = { x: 0.0, y: 0.0, z: 1.0, }
      let south_pole : S2Point = { x: 0.0, y: 0.0, z: -1.0, }
      let mut lat = bound.lat
      let mut lng = bound.lng
      if self.contains_point(north_pole) {
        lat = { lo: lat.lo, hi: m_pi_2, }
        lng = S1Interval::full()
      }
      if self.contains_point(south_pole) {
        lat = { lo: -m_pi_2, hi: lat.hi, }
        lng = S1Interval::full()
      }
      if !lng.is_full() {
        let test_pt = S2LatLng::from_radians(
          lat.center(),
          lng.complement_center(),
        ).to_point()
        if self.contains_point(test_pt) {
          lng = S1Interval::full()
        }
      }
      { lat, lng, }
    }
  }
}

///|
/// Returns a tight conservative `S2Cap` bounding this loop.
pub fn S2Loop::get_cap_bound(self : S2Loop) -> S2Cap {
  match self.kind {
    EmptyLoop => S2Cap::empty()
    FullLoop => S2Cap::full()
    VertexLoop => self.get_rect_bound().get_cap_bound()
  }
}

///|
/// Returns `true` if `self` is certified to completely contain closed `cell`.
/// Matching Google S2 `s2loop.cc`, tests all loop edges against the closed,
/// error-expanded face-UV rectangle of `cell` and conservatively returns
/// `false` on any boundary contact (including coincident cell/loop boundaries).
pub fn S2Loop::contains_cell(self : S2Loop, cell : S2Cell) -> Bool {
  match self.kind {
    EmptyLoop => false
    FullLoop => true
    VertexLoop => {
      let n = self.vertices.length()
      for i = 0; i < n; i = i + 1 {
        if edge_intersects_padded_cell(
            self.vertices[i],
            self.vertices[(i + 1) % n],
            cell,
          ) {
          return false
        }
      }
      self.contains_point(cell.get_center())
    }
  }
}

///|
/// Returns `true` if `self` may intersect closed `cell` (zero false negatives;
/// returns `true` on any boundary contact against the closed error-expanded
/// face-UV rectangle of `cell`).
pub fn S2Loop::may_intersect(self : S2Loop, cell : S2Cell) -> Bool {
  match self.kind {
    EmptyLoop => false
    FullLoop => true
    VertexLoop => {
      let n = self.vertices.length()
      for i = 0; i < n; i = i + 1 {
        if edge_intersects_padded_cell(
            self.vertices[i],
            self.vertices[(i + 1) % n],
            cell,
          ) {
          return true
        }
      }
      self.contains_point(cell.get_center())
    }
  }
}

///|
/// Returns a small covering of `S2CellId`s via `get_cap_bound().get_cell_union_bound()`.
pub fn S2Loop::get_cell_union_bound(self : S2Loop) -> Array[S2CellId] {
  self.get_cap_bound().get_cell_union_bound()
}

// ============================================================================
// S2Region Implementation
// ============================================================================

///|
pub impl S2Region for S2Loop with fn contains_point(self, p) {
  self.contains_point(p)
}

///|
pub impl S2Region for S2Loop with fn contains_cell(self, cell) {
  self.contains_cell(cell)
}

///|
pub impl S2Region for S2Loop with fn may_intersect(self, cell) {
  self.may_intersect(cell)
}

///|
pub impl S2Region for S2Loop with fn get_cap_bound(self) {
  self.get_cap_bound()
}

///|
pub impl S2Region for S2Loop with fn get_rect_bound(self) {
  self.get_rect_bound()
}

///|
pub impl S2Region for S2Loop with fn get_cell_union_bound(self) {
  self.get_cell_union_bound()
}
