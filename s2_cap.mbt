///|
/// Spherical cap region (`S2Cap`) matching Google S2 Geometry (`s2cap.h` / `s2cap.cc`).
///
/// Represents the set of unit-sphere points within chord distance `radius` of
/// unit vector `center`:
/// - `radius.length2 < 0` (`S1ChordAngle::negative()`): empty cap
/// - `radius.length2 in [0, 4)`: ordinary cap (hemisphere at `length2 == 2`)
/// - `radius.length2 == 4` (`S1ChordAngle::straight()`): full sphere

///|
fn cap_ensure_unit(p : S2Point) -> S2Point {
  if !p.is_finite() {
    { x: 1.0, y: 0.0, z: 0.0, }
  } else if p.is_unit() {
    p
  } else if p.norm2() > 0.0 {
    p.normalize()
  } else {
    { x: 1.0, y: 0.0, z: 0.0, }
  }
}

// ============================================================================
// Constructors
// ============================================================================

///|
/// Returns the canonical empty spherical cap.
pub fn S2Cap::empty() -> S2Cap {
  { center: { x: 1.0, y: 0.0, z: 0.0, }, radius: S1ChordAngle::negative(), }
}

///|
/// Returns the canonical full spherical cap covering the entire unit sphere.
pub fn S2Cap::full() -> S2Cap {
  { center: { x: 1.0, y: 0.0, z: 0.0, }, radius: S1ChordAngle::straight(), }
}

///|
/// Constructs a degenerate cap containing only the single unit point `center`.
pub fn S2Cap::from_point(center : S2Point) -> S2Cap {
  { center: cap_ensure_unit(center), radius: S1ChordAngle::zero(), }
}

///|
/// Constructs a cap with given unit `center` and angular `radius`.
/// Negative angles produce an empty cap; angles `>= pi` produce a full cap.
pub fn S2Cap::from_center_angle(center : S2Point, angle : S1Angle) -> S2Cap {
  let c = cap_ensure_unit(center)
  if angle.radians < 0.0 {
    { center: c, radius: S1ChordAngle::negative(), }
  } else if angle.radians >= @math.PI {
    { center: c, radius: S1ChordAngle::straight(), }
  } else {
    { center: c, radius: S1ChordAngle::from_s1_angle(angle), }
  }
}

///|
/// Constructs a cap with given unit `center` and chord-angle `radius`.
/// Negative chord angles produce an empty cap; values `>= 4` produce a full cap.
pub fn S2Cap::from_center_chord_angle(
  center : S2Point,
  radius : S1ChordAngle,
) -> S2Cap {
  let c = cap_ensure_unit(center)
  if radius.is_negative() {
    { center: c, radius: S1ChordAngle::negative(), }
  } else if radius.length2 >= MAX_CHORD_LENGTH2 {
    { center: c, radius: S1ChordAngle::straight(), }
  } else {
    { center: c, radius, }
  }
}

///|
/// Constructs a cap with given unit `center` and cap `height` (`r2 = 2 * height`).
/// Negative heights produce an empty cap; heights `>= 2.0` produce a full cap.
pub fn S2Cap::from_center_height(center : S2Point, height : Double) -> S2Cap {
  let c = cap_ensure_unit(center)
  if height < 0.0 {
    { center: c, radius: S1ChordAngle::negative(), }
  } else {
    { center: c, radius: S1ChordAngle::from_length2(2.0 * height), }
  }
}

///|
/// Constructs a cap with given unit `center` and spherical `area` in steradians.
/// Negative areas produce an empty cap; areas `>= 4*pi` produce a full cap.
pub fn S2Cap::from_center_area(center : S2Point, area : Double) -> S2Cap {
  S2Cap::from_center_height(center, area / (2.0 * @math.PI))
}

///|
/// Constructs a cap with given unit `center` and ground radius in meters using
/// Google S2's mean Earth radius (`EARTH_RADIUS_METERS = 6371010.0`).
pub fn S2Cap::from_center_meters(center : S2Point, meters : Double) -> S2Cap {
  S2Cap::from_center_angle(
    center,
    S1Angle::from_radians(meters / EARTH_RADIUS_METERS),
  )
}

// ============================================================================
// Predicates & Accessors
// ============================================================================

///|
/// Returns `true` if `center` is a finite unit vector and `radius.length2 <= 4.0`.
pub fn S2Cap::is_valid(self : S2Cap) -> Bool {
  self.center.is_finite() &&
  self.center.is_unit() &&
  self.radius.length2.is_finite() &&
  self.radius.length2 <= MAX_CHORD_LENGTH2
}

///|
/// Returns `true` if this cap contains no points (`radius.length2 < 0`).
pub fn S2Cap::is_empty(self : S2Cap) -> Bool {
  self.radius.is_negative()
}

///|
/// Returns `true` if this cap contains the entire unit sphere (`radius.length2 == 4`).
pub fn S2Cap::is_full(self : S2Cap) -> Bool {
  self.radius.length2 == MAX_CHORD_LENGTH2
}

///|
/// Returns the center unit vector of this cap.
pub fn S2Cap::center(self : S2Cap) -> S2Point {
  self.center
}

///|
/// Returns the chord-angle radius of this cap.
pub fn S2Cap::radius(self : S2Cap) -> S1ChordAngle {
  self.radius
}

///|
/// Returns the angular radius of this cap as an `S1Angle` (`-1.0` rad if empty).
pub fn S2Cap::get_radius(self : S2Cap) -> S1Angle {
  self.radius.to_angle()
}

///|
/// Returns the cap height `1 - cos(theta) = radius.length2 / 2`, or `-1.0` if empty.
pub fn S2Cap::height(self : S2Cap) -> Double {
  if self.is_empty() {
    -1.0
  } else {
    0.5 * self.radius.length2
  }
}

///|
/// Returns the exact spherical surface area in steradians (`2 * pi * max(0, height)`).
pub fn S2Cap::area(self : S2Cap) -> Double {
  2.0 * @math.PI * Double::max(0.0, self.height())
}

///|
/// Returns the spherical complement of this cap (empty <-> full, else `(-center, 4 - r2)`).
pub fn S2Cap::complement(self : S2Cap) -> S2Cap {
  if self.is_full() {
    S2Cap::empty()
  } else if self.is_empty() {
    S2Cap::full()
  } else {
    {
      center: self.center.neg(),
      radius: S1ChordAngle::from_length2(
        Double::max(0.0, MAX_CHORD_LENGTH2 - self.radius.length2),
      ),
    }
  }
}

///|
/// Returns `true` if `self` and `other` agree within `max_error` radians.
pub fn S2Cap::approx_equals(
  self : S2Cap,
  other : S2Cap,
  max_error~ : Double = 1.0e-14,
) -> Bool {
  let r2_err = max_error
  if self.is_empty() {
    other.radius.length2 <= r2_err
  } else if other.is_empty() {
    self.radius.length2 <= r2_err
  } else if self.is_full() {
    other.radius.length2 >= MAX_CHORD_LENGTH2 - r2_err
  } else if other.is_full() {
    self.radius.length2 >= MAX_CHORD_LENGTH2 - r2_err
  } else {
    self.center.angle(other.center) <= max_error &&
    (self.radius.radians() - other.radius.radians()).abs() <= max_error
  }
}

// ============================================================================
// Containment, Intersection & Expansion
// ============================================================================

///|
/// Returns `true` if unit point `p` lies inside or on the boundary of this cap.
pub fn S2Cap::contains_point(self : S2Cap, p : S2Point) -> Bool {
  S1ChordAngle::between_points(self.center, p).length2 <= self.radius.length2
}

///|
/// Returns `true` if unit point `p` lies strictly inside the interior of this cap.
pub fn S2Cap::interior_contains_point(self : S2Cap, p : S2Point) -> Bool {
  self.is_full() ||
  S1ChordAngle::between_points(self.center, p).length2 < self.radius.length2
}

///|
/// Returns `true` if `self` completely contains `other`.
pub fn S2Cap::contains_cap(self : S2Cap, other : S2Cap) -> Bool {
  if self.is_full() || other.is_empty() {
    return true
  }
  if self.is_empty() {
    return false
  }
  self.radius.length2 >=
  S1ChordAngle::between_points(self.center, other.center).add(other.radius).length2
}

///|
/// Returns `true` if `self` and `other` share at least one point.
pub fn S2Cap::intersects_cap(self : S2Cap, other : S2Cap) -> Bool {
  if self.is_empty() || other.is_empty() {
    return false
  }
  self.radius.add(other.radius).length2 >=
  S1ChordAngle::between_points(self.center, other.center).length2
}

///|
/// Returns `true` if the interior of `self` intersects `other`.
pub fn S2Cap::interior_intersects_cap(self : S2Cap, other : S2Cap) -> Bool {
  if self.radius.length2 <= 0.0 || other.is_empty() {
    return false
  }
  self.is_full() ||
  self.radius.add(other.radius).length2 >
  S1ChordAngle::between_points(self.center, other.center).length2
}

///|
/// Returns a cap keeping `self.center` (if non-empty) and minimally enlarged to
/// contain unit point `p`.
pub fn S2Cap::add_point(self : S2Cap, p : S2Point) -> S2Cap {
  if self.is_empty() {
    S2Cap::from_point(p)
  } else {
    let d2 = S1ChordAngle::between_points(self.center, p).length2
    if d2 > self.radius.length2 {
      { center: self.center, radius: S1ChordAngle::from_length2(d2), }
    } else {
      self
    }
  }
}

///|
/// Returns a cap keeping `self.center` (if non-empty) and minimally enlarged to
/// contain `other`.
pub fn S2Cap::add_cap(self : S2Cap, other : S2Cap) -> S2Cap {
  if self.is_empty() {
    other
  } else if other.is_empty() {
    self
  } else {
    let needed = S1ChordAngle::between_points(self.center, other.center).add(
      other.radius,
    )
    if needed.length2 > self.radius.length2 {
      { center: self.center, radius: needed, }
    } else {
      self
    }
  }
}

///|
/// Returns a tight bounding cap containing both `self` and `other` (re-centering
/// when doing so yields a smaller cap).
pub fn S2Cap::union(self : S2Cap, other : S2Cap) -> S2Cap {
  if self.is_empty() {
    return other
  }
  if other.is_empty() {
    return self
  }
  if self.is_full() || other.is_full() {
    return S2Cap::full()
  }
  let (a, b) = if self.radius.length2 >= other.radius.length2 {
    (self, other)
  } else {
    (other, self)
  }
  let dist = a.center.angle(b.center)
  let ra = a.radius.radians()
  let rb = b.radius.radians()
  if ra >= dist + rb {
    return a
  }
  let new_radius = 0.5 * (dist + ra + rb)
  if new_radius >= @math.PI {
    return S2Cap::full()
  }
  let shift = 0.5 * (dist + rb - ra)
  // Interpolate center along geodesic from a.center toward b.center by `shift`.
  let new_center = if dist == 0.0 {
    a.center
  } else {
    let sin_d = @math.sin(dist)
    if sin_d <= 1.0e-15 {
      // Nearly antipodal; any orthogonal direction shifts toward b.
      let t = a.center.ortho()
      a.center.mul(@math.cos(shift)).add(t.mul(@math.sin(shift))).normalize()
    } else {
      let w0 = @math.sin(dist - shift) / sin_d
      let w1 = @math.sin(shift) / sin_d
      a.center.mul(w0).add(b.center.mul(w1)).normalize()
    }
  }
  S2Cap::from_center_angle(
    new_center,
    S1Angle::from_radians(new_radius + 4.0 * DBL_EPSILON),
  )
}

///|
/// Returns a cap with the same center whose angular radius is increased by
/// `distance` (or decreased if `distance < 0`, becoming empty if `< 0`).
pub fn S2Cap::expanded(self : S2Cap, distance : S1Angle) -> S2Cap {
  if self.is_empty() {
    S2Cap::empty()
  } else if distance.radians >= 0.0 {
    if distance.radians >= @math.PI {
      { center: self.center, radius: S1ChordAngle::straight(), }
    } else {
      {
        center: self.center,
        radius: self.radius.add(S1ChordAngle::from_s1_angle(distance)),
      }
    }
  } else {
    let shrink = -distance.radians
    if self.radius.radians() < shrink {
      S2Cap::empty()
    } else {
      {
        center: self.center,
        radius: self.radius.sub(
          S1ChordAngle::from_s1_angle(S1Angle::from_radians(shrink)),
        ),
      }
    }
  }
}

// ============================================================================
// Bounds & S2Cell Predicates
// ============================================================================

///|
/// Returns `self` as its own bounding cap.
pub fn S2Cap::get_cap_bound(self : S2Cap) -> S2Cap {
  self
}

///|
/// Returns a tight conservative `S2LatLngRect` bounding this cap, handling
/// polar caps and antimeridian wrap-around cleanly per Google S2 `s2cap.cc`.
pub fn S2Cap::get_rect_bound(self : S2Cap) -> S2LatLngRect {
  if self.is_empty() {
    return S2LatLngRect::empty()
  }
  if self.is_full() {
    return S2LatLngRect::full()
  }
  let center_ll = S2LatLng::from_point(self.center)
  let cap_angle = self.radius.radians()
  let mut all_longitudes = false
  let mut lat_lo = center_ll.lat.radians - cap_angle
  let mut lat_hi = center_ll.lat.radians + cap_angle
  if lat_lo <= -m_pi_2 {
    lat_lo = -m_pi_2
    all_longitudes = true
  }
  if lat_hi >= m_pi_2 {
    lat_hi = m_pi_2
    all_longitudes = true
  }
  let lng = if all_longitudes {
    S1Interval::full()
  } else {
    let sin_a = self.radius.sin()
    let sin_c = @math.cos(center_ll.lat.radians)
    if sin_a <= sin_c && sin_c > 0.0 {
      let angle_a = @math.asin(Double::min(1.0, sin_a / sin_c))
      let lng_lo = remainder_two_pi(center_ll.lng.radians - angle_a)
      let lng_hi = remainder_two_pi(center_ll.lng.radians + angle_a)
      if lng_lo == lng_hi && angle_a > 0.0 {
        S1Interval::full()
      } else {
        S1Interval::new(lng_lo, lng_hi).expanded(2.0 * DBL_EPSILON)
      }
    } else {
      S1Interval::full()
    }
  }
  let err = 2.0 * DBL_EPSILON
  let lat : R1Interval = {
    lo: Double::max(-m_pi_2, lat_lo - err),
    hi: Double::min(m_pi_2, lat_hi + err),
  }
  { lat, lng, }
}

///|
/// Auxiliary intersection test assuming NO vertex of `cell` is contained in `self`.
/// Exact Google S2 `S2Cap::Intersects(cell, vertices)` algorithm.
fn S2Cap::intersects_aux(
  self : S2Cap,
  cell : S2Cell,
  vertices : FixedArray[S2Point],
) -> Bool {
  // If the cap is empty or >= a hemisphere and contains no vertex, it is disjoint
  // from the convex cell (all 4 vertices lie in the open complement < hemisphere).
  if self.is_empty() || self.radius.length2 >= 2.0 {
    return false
  }
  if cell.contains_point(self.center) {
    return true
  }
  let sin2_angle = self.radius.sin2()
  for k = 0; k < 4; k = k + 1 {
    let edge = cell.get_edge_raw(k)
    let dot = self.center.dot(edge)
    if dot > 0.0 {
      continue
    }
    if dot * dot > sin2_angle * edge.norm2() {
      return false
    }
    let dir = edge.cross(self.center)
    if dir.dot(vertices[k]) < 0.0 && dir.dot(vertices[(k + 1) & 3]) > 0.0 {
      return true
    }
  }
  false
}

///|
/// Returns `true` if `self` completely contains `cell`.
/// Checks that all 4 vertices are contained AND `!self.complement().intersects_aux(cell)`
/// to correctly reject large caps (`r2 >= 2`) that exclude an antipodal patch inside `cell`.
pub fn S2Cap::contains_cell(self : S2Cap, cell : S2Cell) -> Bool {
  if self.is_empty() {
    return false
  }
  let vertices : FixedArray[S2Point] = [
    cell.get_vertex(0),
    cell.get_vertex(1),
    cell.get_vertex(2),
    cell.get_vertex(3),
  ]
  for k = 0; k < 4; k = k + 1 {
    if !self.contains_point(vertices[k]) {
      return false
    }
  }
  !self.complement().intersects_aux(cell, vertices)
}

///|
/// Returns `true` if `self` may intersect `cell` (exact for `S2Cap`).
pub fn S2Cap::may_intersect(self : S2Cap, cell : S2Cell) -> Bool {
  if self.is_empty() {
    return false
  }
  let vertices : FixedArray[S2Point] = [
    cell.get_vertex(0),
    cell.get_vertex(1),
    cell.get_vertex(2),
    cell.get_vertex(3),
  ]
  for k = 0; k < 4; k = k + 1 {
    if self.contains_point(vertices[k]) {
      return true
    }
  }
  self.intersects_aux(cell, vertices)
}

///|
/// Returns a small list (at most 6) of `S2CellId`s covering this cap, matching
/// Google S2 `S2Cap::GetCellUnionBound`.
pub fn S2Cap::get_cell_union_bound(self : S2Cap) -> Array[S2CellId] {
  if self.is_empty() {
    return []
  }
  let level = max_level_for_min_width(self.radius.radians()) - 1
  if level < 0 {
    let out : Array[S2CellId] = []
    for face = 0; face < NUM_FACES; face = face + 1 {
      out.push(S2CellId::from_face(face))
    }
    out
  } else {
    let out = S2CellId::from_point(self.center).vertex_neighbors(level)
    out.sort()
    out
  }
}

// ============================================================================
// S2Region Implementation
// ============================================================================

///|
pub impl S2Region for S2Cap with fn contains_point(self, p) {
  self.contains_point(p)
}

///|
pub impl S2Region for S2Cap with fn contains_cell(self, cell) {
  self.contains_cell(cell)
}

///|
pub impl S2Region for S2Cap with fn may_intersect(self, cell) {
  self.may_intersect(cell)
}

///|
pub impl S2Region for S2Cap with fn get_cap_bound(self) {
  self.get_cap_bound()
}

///|
pub impl S2Region for S2Cap with fn get_rect_bound(self) {
  self.get_rect_bound()
}

///|
pub impl S2Region for S2Cap with fn get_cell_union_bound(self) {
  self.get_cell_union_bound()
}
