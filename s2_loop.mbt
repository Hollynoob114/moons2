///|
/// Simple pole-aware spherical loop (`S2Loop`) matching Google S2 Geometry
/// (`s2loop.h` / `s2loop.cc`, `s2loop_measures.cc`, `s2latlng_rect_bounder.cc`).
///
/// Uses Google S2's canonical `S2Point::origin()` parity test initialized via
/// `angle_contains_vertex(v0, v1, v2)` so loops enclosing either pole or
/// spanning more than a hemisphere are handled exactly without special cases.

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
/// Tests whether `p` lies strictly in the open interior of `cell`.
fn cell_interior_contains_point(cell : S2Cell, p : S2Point) -> Bool {
  match face_xyz_to_uv(cell.face, p) {
    None => false
    Some((u, v)) =>
      u > cell.uv.u.lo &&
      u < cell.uv.u.hi &&
      v > cell.uv.v.lo &&
      v < cell.uv.v.hi
  }
}

///|
/// Computes the tight `S2LatLngRect` bounding a single geodesic edge `(a, b)`,
/// accounting for polar latitude extrema along great circles and antimeridian wrap.
fn geodesic_edge_rect_bound(a : S2Point, b : S2Point) -> S2LatLngRect {
  let lla = S2LatLng::from_point(a)
  let llb = S2LatLng::from_point(b)
  let mut lat = R1Interval::from_point_pair(lla.lat.radians, llb.lat.radians)
  let lng_diff = (lla.lng.radians - llb.lng.radians).abs()
  // Edge passing through a pole (opposite meridians).
  if (lng_diff - @math.PI).abs() <= 1.0e-15 {
    let mid_z = a.z + b.z
    if mid_z > 0.0 {
      lat = lat.add_point(m_pi_2)
    } else if mid_z < 0.0 {
      lat = lat.add_point(-m_pi_2)
    }
    return { lat, lng: S1Interval::full(), }
  }
  let lng = S1Interval::from_point_pair(lla.lng.radians, llb.lng.radians)
  // Check interior latitude extrema of the great circle containing (a, b).
  let n = robust_cross_prod(a, b)
  let n_xy2 = n.x * n.x + n.y * n.y
  if n_xy2 > 0.0 {
    // m = n x Z = (n.y, -n.x, 0) is perpendicular to n and Z.
    let m : S2Point = { x: n.y, y: -n.x, z: 0.0, }
    // e_north = m x n has z >= 0 (northernmost point on great circle);
    // e_south = -e_north has z <= 0 (southernmost point).
    let e_north = m.cross(n)
    let e_south = e_north.neg()
    let na = n.cross(a)
    let bn = b.cross(n)
    let max_lat = @math.atan2(n_xy2.sqrt(), n.z.abs())
    if e_north.dot(na) >= 0.0 && e_north.dot(bn) >= 0.0 {
      lat = lat.add_point(max_lat)
    }
    if e_south.dot(na) >= 0.0 && e_south.dot(bn) >= 0.0 {
      lat = lat.add_point(-max_lat)
    }
  }
  { lat, lng, }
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
/// Checked constructor for a simple spherical loop from unit-sphere vertices.
/// Copies the input array and rejects `< 3` vertices, non-finite/zero/non-unit
/// vectors, duplicate vertices, antipodal edges, and self-intersecting edges.
/// Initializes `origin_inside` via `angle_contains_vertex(v0, v1, v2)`.
pub fn S2Loop::from_points(
  vertices : Array[S2Point],
) -> Result[S2Loop, S2Error] {
  let n = vertices.length()
  if n < 3 {
    return Err(InvalidCoordinates)
  }
  let pts : Array[S2Point] = []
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
    pts.push(p)
  }
  // Check adjacent duplicate/antipodal edges.
  for i = 0; i < n; i = i + 1 {
    let a = pts[i]
    let b = pts[(i + 1) % n]
    if a == b {
      return Err(DuplicateVertex(i))
    }
    if a == b.neg() || a.add(b).norm2() <= 1.0e-28 {
      return Err(AntipodalEdge(i))
    }
  }
  // Check all non-adjacent duplicate vertices.
  for i = 0; i < n; i = i + 1 {
    for j = i + 1; j < n; j = j + 1 {
      if pts[i] == pts[j] {
        return Err(DuplicateVertex(j))
      }
    }
  }
  // Check degenerate 180-degree foldbacks where adjacent edges overlap in reverse.
  for i = 0; i < n; i = i + 1 {
    let prev = pts[(i + n - 1) % n]
    let curr = pts[i]
    let next = pts[(i + 1) % n]
    let ang = robust_cross_prod(curr, prev).angle(robust_cross_prod(next, curr))
    if ang >= @math.PI - 1.0e-15 {
      return Err(SelfIntersection((i + n - 1) % n, i))
    }
  }
  // Check non-adjacent edge self-intersections.
  for i = 0; i < n; i = i + 1 {
    let a0 = pts[i]
    let a1 = pts[(i + 1) % n]
    for j = i + 2; j < n; j = j + 1 {
      if i == 0 && j == n - 1 {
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
/// Checked constructor building a loop from `(lat_deg, lng_deg)` degree pairs.
pub fn S2Loop::from_lat_lng_degrees(
  coords : Array[(Double, Double)],
) -> Result[S2Loop, S2Error] {
  let n = coords.length()
  if n < 3 {
    return Err(InvalidCoordinates)
  }
  let pts : Array[S2Point] = []
  for i = 0; i < n; i = i + 1 {
    let (lat, lng) = coords[i]
    if !lat.is_finite() || !lng.is_finite() {
      return Err(NonFiniteValue)
    }
    if lat < -90.0 || lat > 90.0 {
      return Err(InvalidCoordinates)
    }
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
/// Checks whether the antipode of `apex` stays safely separated from every loop edge.
fn S2Loop::antipode_safe_from_boundary(self : S2Loop, apex : S2Point) -> Bool {
  let anti = apex.neg()
  let n = self.vertices.length()
  for i = 0; i < n; i = i + 1 {
    if point_to_edge_distance(
        anti,
        self.vertices[i],
        self.vertices[(i + 1) % n],
      ).length2 <=
      0.25 {
      return false
    }
  }
  true
}

///|
/// Returns the exact spherical area in steradians in `[0, 4*pi]`.
/// Uses cancellation-free signed L'Huilier/Girard triangle fan when `v[0]`'s
/// antipode is bounded away from the loop boundary, falling back to exact
/// Gauss-Bonnet `2*pi - sum(turn_angle)` for global/equatorial loops.
pub fn S2Loop::area(self : S2Loop) -> Double {
  match self.kind {
    EmptyLoop => 0.0
    FullLoop => 4.0 * @math.PI
    VertexLoop => {
      let n = self.vertices.length()
      let v0 = self.vertices[0]
      if self.antipode_safe_from_boundary(v0) {
        let mut fan_sum = 0.0
        for i = 1; i < n - 1; i = i + 1 {
          fan_sum = fan_sum +
            signed_area(v0, self.vertices[i], self.vertices[i + 1])
        }
        let raw = if self.contains_point(v0.neg()) {
          4.0 * @math.PI + fan_sum
        } else {
          fan_sum
        }
        return Double::max(0.0, Double::min(4.0 * @math.PI, raw))
      }
      // Gauss-Bonnet fallback: exact for equatorial and global loops.
      let mut turn_sum = 0.0
      for i = 0; i < n; i = i + 1 {
        let prev = self.vertices[(i + n - 1) % n]
        let curr = self.vertices[i]
        let next = self.vertices[(i + 1) % n]
        turn_sum = turn_sum + turn_angle(prev, curr, next)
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
/// Returns the true area-weighted 3D centroid of this loop on `S^2`
/// (`(0, 0, 0)` for empty or full loops).
pub fn S2Loop::centroid(self : S2Loop) -> S2Point {
  match self.kind {
    EmptyLoop | FullLoop => { x: 0.0, y: 0.0, z: 0.0, }
    VertexLoop => {
      let n = self.vertices.length()
      let a = self.area()
      // For very small loops, avoid cancellation in edge-sum by summing triangle centroids.
      if a < 1.0e-4 && self.antipode_safe_from_boundary(self.vertices[0]) {
        let v0 = self.vertices[0]
        let mut cx = 0.0
        let mut cy = 0.0
        let mut cz = 0.0
        for i = 1; i < n - 1; i = i + 1 {
          let v1 = self.vertices[i]
          let v2 = self.vertices[i + 1]
          let sa = signed_area(v0, v1, v2)
          let c = v0.add(v1).add(v2).normalize()
          cx = cx + sa * c.x
          cy = cy + sa * c.y
          cz = cz + sa * c.z
        }
        return { x: cx, y: cy, z: cz, }
      }
      // Exact Stokes identity: C = 0.5 * sum_i angle(v_i, v_{i+1}) * unit(v_i x v_{i+1}).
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
  // Reject if any pair of edges crosses properly.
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
  // Check shared vertices via exact wedge containment.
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
  // Disjoint Jordan curves on S^2: A contains B iff B's boundary is in A AND
  // A's boundary is NOT in B (handles large loops > 2*pi cleanly).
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
/// Returns `true` if `self` completely contains `cell`.
pub fn S2Loop::contains_cell(self : S2Loop, cell : S2Cell) -> Bool {
  match self.kind {
    EmptyLoop => false
    FullLoop => true
    VertexLoop => {
      // Fast reject on cell center.
      if !self.contains_point(cell.get_center()) {
        return false
      }
      // If any loop vertex lies strictly inside the cell, loop boundary enters cell.
      for i = 0; i < self.vertices.length(); i = i + 1 {
        if cell_interior_contains_point(cell, self.vertices[i]) {
          return false
        }
      }
      self.contains_loop(S2Loop::from_cell(cell))
    }
  }
}

///|
/// Returns `true` if `self` may intersect `cell` (guaranteed zero false negatives).
pub fn S2Loop::may_intersect(self : S2Loop, cell : S2Cell) -> Bool {
  match self.kind {
    EmptyLoop => false
    FullLoop => true
    VertexLoop => {
      let n = self.vertices.length()
      for i = 0; i < n; i = i + 1 {
        if cell.contains_point(self.vertices[i]) {
          return true
        }
      }
      let c_verts : FixedArray[S2Point] = [
        cell.get_vertex(0),
        cell.get_vertex(1),
        cell.get_vertex(2),
        cell.get_vertex(3),
      ]
      for k = 0; k < 4; k = k + 1 {
        if self.contains_point(c_verts[k]) {
          return true
        }
      }
      if self.contains_point(cell.get_center()) {
        return true
      }
      for i = 0; i < n; i = i + 1 {
        let a0 = self.vertices[i]
        let a1 = self.vertices[(i + 1) % n]
        for k = 0; k < 4; k = k + 1 {
          let b0 = c_verts[k]
          let b1 = c_verts[(k + 1) & 3]
          if crossing_sign(a0, a1, b0, b1) >= 0 {
            return true
          }
        }
      }
      false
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
