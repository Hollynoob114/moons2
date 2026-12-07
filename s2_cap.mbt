///|
/// Spherical cap region (`S2Cap`) matching Google S2 Geometry (`s2cap.h` / `s2cap.cc`).
///
/// Represents the set of unit-sphere points within chord distance `radius` of
/// unit vector `center`:
/// - `radius.length2 < 0` (`S1ChordAngle::negative()`): empty cap
/// - `radius.length2 in [0, 4)`: ordinary cap (hemisphere at `length2 == 2`)
/// - `radius.length2 == 4` (`S1ChordAngle::straight()`): full sphere

///|
/// Overflow- and underflow-safe Euclidean norm `sqrt(a^2 + b^2)`.
fn hypot2(a : Double, b : Double) -> Double {
  let ax = a.abs()
  let ay = b.abs()
  let hi = Double::max(ax, ay)
  let lo = Double::min(ax, ay)
  if hi == 0.0 {
    0.0
  } else {
    let r = lo / hi
    hi * (1.0 + r * r).sqrt()
  }
}

///|
/// Validates and normalizes a cap center using overflow/subnormal-safe scaling.
fn cap_validate_center(p : S2Point) -> Result[S2Point, S2Error] {
  if !p.is_finite() {
    return Err(NonFiniteValue)
  }
  if p.x == 0.0 && p.y == 0.0 && p.z == 0.0 {
    return Err(ZeroVector)
  }
  if p.is_unit() {
    Ok(p)
  } else {
    S2Point::new(p.x, p.y, p.z)
  }
}

///|
fn cap_ensure_unit(p : S2Point) -> S2Point {
  match cap_validate_center(p) {
    Ok(u) => u
    Err(_) => { x: 1.0, y: 0.0, z: 0.0, }
  }
}

// ============================================================================
// Constructors (Unchecked Convenience + Checked Result Variants)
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
/// Checked constructor for a single-point cap; rejects non-finite or zero centers.
pub fn S2Cap::from_point_checked(center : S2Point) -> Result[S2Cap, S2Error] {
  match cap_validate_center(center) {
    Ok(c) => Ok({ center: c, radius: S1ChordAngle::zero(), })
    Err(e) => Err(e)
  }
}

///|
/// Constructs a degenerate cap containing only the single unit point `center`.
/// For untrusted inputs, prefer `S2Cap::from_point_checked`.
pub fn S2Cap::from_point(center : S2Point) -> S2Cap {
  { center: cap_ensure_unit(center), radius: S1ChordAngle::zero(), }
}

///|
/// Checked constructor from center and angular radius; rejects non-finite/zero
/// centers and `NaN` angles. Negative angles yield empty; `>= pi` yields full.
pub fn S2Cap::from_center_angle_checked(
  center : S2Point,
  angle : S1Angle,
) -> Result[S2Cap, S2Error] {
  if angle.radians.is_nan() {
    return Err(NonFiniteValue)
  }
  let c = match cap_validate_center(center) {
    Ok(u) => u
    Err(e) => return Err(e)
  }
  if angle.radians < 0.0 {
    Ok({ center: c, radius: S1ChordAngle::negative(), })
  } else if angle.radians >= @math.PI {
    Ok({ center: c, radius: S1ChordAngle::straight(), })
  } else {
    Ok({ center: c, radius: S1ChordAngle::from_s1_angle(angle), })
  }
}

///|
/// Constructs a cap with given unit `center` and angular `radius`.
/// Negative angles produce an empty cap; angles `>= pi` produce a full cap.
pub fn S2Cap::from_center_angle(center : S2Point, angle : S1Angle) -> S2Cap {
  let c = cap_ensure_unit(center)
  if angle.radians.is_nan() || angle.radians < 0.0 {
    { center: c, radius: S1ChordAngle::negative(), }
  } else if angle.radians >= @math.PI {
    { center: c, radius: S1ChordAngle::straight(), }
  } else {
    { center: c, radius: S1ChordAngle::from_s1_angle(angle), }
  }
}

///|
/// Checked constructor from center and chord-angle radius; rejects non-finite/zero
/// centers and `NaN` chord lengths. Negative values yield empty; `>= 4` yields full.
pub fn S2Cap::from_center_chord_angle_checked(
  center : S2Point,
  radius : S1ChordAngle,
) -> Result[S2Cap, S2Error] {
  if radius.length2.is_nan() {
    return Err(NonFiniteValue)
  }
  let c = match cap_validate_center(center) {
    Ok(u) => u
    Err(e) => return Err(e)
  }
  if radius.is_negative() {
    Ok({ center: c, radius: S1ChordAngle::negative(), })
  } else if radius.length2 >= MAX_CHORD_LENGTH2 {
    Ok({ center: c, radius: S1ChordAngle::straight(), })
  } else {
    Ok({ center: c, radius, })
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
  if radius.length2.is_nan() || radius.is_negative() {
    { center: c, radius: S1ChordAngle::negative(), }
  } else if radius.length2 >= MAX_CHORD_LENGTH2 {
    { center: c, radius: S1ChordAngle::straight(), }
  } else {
    { center: c, radius, }
  }
}

///|
/// Checked constructor from center and cap height (`r2 = 2 * height`).
pub fn S2Cap::from_center_height_checked(
  center : S2Point,
  height : Double,
) -> Result[S2Cap, S2Error] {
  if height.is_nan() {
    return Err(NonFiniteValue)
  }
  let c = match cap_validate_center(center) {
    Ok(u) => u
    Err(e) => return Err(e)
  }
  if height < 0.0 {
    Ok({ center: c, radius: S1ChordAngle::negative(), })
  } else if height >= 2.0 {
    Ok({ center: c, radius: S1ChordAngle::straight(), })
  } else {
    Ok({ center: c, radius: S1ChordAngle::from_length2(2.0 * height), })
  }
}

///|
/// Constructs a cap with given unit `center` and cap `height` (`r2 = 2 * height`).
/// Negative heights produce an empty cap; heights `>= 2.0` produce a full cap.
pub fn S2Cap::from_center_height(center : S2Point, height : Double) -> S2Cap {
  let c = cap_ensure_unit(center)
  if height.is_nan() || height < 0.0 {
    { center: c, radius: S1ChordAngle::negative(), }
  } else if height >= 2.0 {
    { center: c, radius: S1ChordAngle::straight(), }
  } else {
    { center: c, radius: S1ChordAngle::from_length2(2.0 * height), }
  }
}

///|
/// Checked constructor from center and spherical area in steradians.
pub fn S2Cap::from_center_area_checked(
  center : S2Point,
  area : Double,
) -> Result[S2Cap, S2Error] {
  if area.is_nan() {
    return Err(NonFiniteValue)
  }
  S2Cap::from_center_height_checked(center, area / (2.0 * @math.PI))
}

///|
/// Constructs a cap with given unit `center` and spherical `area` in steradians.
/// Negative areas produce an empty cap; areas `>= 4*pi` produce a full cap.
pub fn S2Cap::from_center_area(center : S2Point, area : Double) -> S2Cap {
  S2Cap::from_center_height(center, area / (2.0 * @math.PI))
}

///|
/// Checked constructor from center and ground radius in meters (`EARTH_RADIUS_METERS`).
/// Rejects non-finite meters or invalid center; saturates `meters >= pi * R` to full.
pub fn S2Cap::from_center_meters_checked(
  center : S2Point,
  meters : Double,
) -> Result[S2Cap, S2Error] {
  if !meters.is_finite() {
    return Err(NonFiniteValue)
  }
  let c = match cap_validate_center(center) {
    Ok(u) => u
    Err(e) => return Err(e)
  }
  if meters < 0.0 {
    Ok({ center: c, radius: S1ChordAngle::negative(), })
  } else if meters >= @math.PI * EARTH_RADIUS_METERS {
    Ok({ center: c, radius: S1ChordAngle::straight(), })
  } else {
    Ok({
      center: c,
      radius: S1ChordAngle::from_s1_angle(
        S1Angle::from_radians(meters / EARTH_RADIUS_METERS),
      ),
    })
  }
}

///|
/// Constructs a cap with given unit `center` and ground radius in meters using
/// Google S2's mean Earth radius (`EARTH_RADIUS_METERS = 6371010.0`).
pub fn S2Cap::from_center_meters(center : S2Point, meters : Double) -> S2Cap {
  if meters.is_nan() || meters < 0.0 {
    { center: cap_ensure_unit(center), radius: S1ChordAngle::negative(), }
  } else if meters >= @math.PI * EARTH_RADIUS_METERS {
    { center: cap_ensure_unit(center), radius: S1ChordAngle::straight(), }
  } else {
    S2Cap::from_center_angle(
      center,
      S1Angle::from_radians(meters / EARTH_RADIUS_METERS),
    )
  }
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
/// Returns `true` if `self` and `other` agree within `max_error` radians in
/// both center direction and angular radius (using angular distance to `0` or
/// `pi` for empty/full endpoint comparisons).
pub fn S2Cap::approx_equals(
  self : S2Cap,
  other : S2Cap,
  max_error~ : Double = 1.0e-14,
) -> Bool {
  if max_error < 0.0 || max_error.is_nan() {
    return false
  }
  if self.is_empty() {
    other.is_empty() || other.radius.radians() <= max_error
  } else if other.is_empty() {
    self.radius.radians() <= max_error
  } else if self.is_full() {
    other.is_full() || other.complement().radius.radians() <= max_error
  } else if other.is_full() {
    self.complement().radius.radians() <= max_error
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
/// Returns `true` if the open interior of `self` intersects closed `other`.
/// Handles angular radius sums strictly exceeding `pi` before chord addition
/// so antipodal large caps (e.g. two 120-deg caps at `+X` and `-X`) are exact.
pub fn S2Cap::interior_intersects_cap(self : S2Cap, other : S2Cap) -> Bool {
  if self.radius.length2 <= 0.0 || other.is_empty() {
    return false
  }
  if self.is_full() || other.is_full() {
    return true
  }
  // angle(self) + angle(other) > pi  <==>  other.r2 > 4 - self.r2 (trig-free, exact).
  if other.radius.length2 > MAX_CHORD_LENGTH2 - self.radius.length2 {
    return true
  }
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
/// Returns a cap keeping `self.center` (if non-empty) and conservatively enlarged
/// to contain `other`, applying Google S2's upward chord-sum error allowance.
pub fn S2Cap::add_cap(self : S2Cap, other : S2Cap) -> S2Cap {
  if self.is_empty() {
    other
  } else if other.is_empty() {
    self
  } else if self.is_full() || other.is_full() {
    { center: self.center, radius: S1ChordAngle::straight(), }
  } else {
    let d = S1ChordAngle::between_points(self.center, other.center)
    let d_upper = d.plus_error(d.get_s2_point_constructor_max_error())
    let raw_needed = d_upper.add(other.radius)
    // Upward chord-addition rounding error bound: (2*eps + 2.02*eps) * length2.
    let needed = raw_needed.plus_error(
      (2.0 + 2.02) * DBL_EPSILON * raw_needed.length2,
    )
    if needed.length2 > self.radius.length2 {
      { center: self.center, radius: needed, }
    } else {
      self
    }
  }
}

///|
/// Returns a tight conservative bounding cap containing both `self` and `other`,
/// shifting the center along the robust geodesic tangent when doing so reduces
/// the cap radius (safe even for near-antipodal centers).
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
  if a.contains_cap(b) {
    return a
  }
  let dist = 2.0 *
    @math.atan2(a.center.sub(b.center).norm(), a.center.add(b.center).norm())
  let ra = a.radius.radians()
  let rb = b.radius.radians()
  let new_radius = 0.5 * (dist + ra + rb)
  if new_radius >= @math.PI {
    return S2Cap::full()
  }
  let shift = 0.5 * (dist + rb - ra)
  let new_center = if a.center == b.center || shift <= 0.0 {
    a.center
  } else {
    let n = robust_cross_prod(a.center, b.center)
    let tangent = n.cross(a.center).normalize()
    if tangent.norm2() == 0.0 {
      let fallback = a.center.ortho()
      a.center
      .mul(@math.cos(shift))
      .add(fallback.mul(@math.sin(shift)))
      .normalize()
    } else {
      a.center
      .mul(@math.cos(shift))
      .add(tangent.mul(@math.sin(shift)))
      .normalize()
    }
  }
  // Conservatively enlarge at the computed center to guarantee containment of both caps.
  S2Cap::from_point(new_center).add_cap(a).add_cap(b)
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
/// Returns a tight conservative `S2LatLngRect` bounding this cap, computing
/// horizontal radius and pole distances directly from the 3D center vector to
/// avoid precision loss near poles and tiny-radius over-promotion.
pub fn S2Cap::get_rect_bound(self : S2Cap) -> S2LatLngRect {
  if self.is_empty() {
    return S2LatLngRect::empty()
  }
  if self.is_full() {
    return S2LatLngRect::full()
  }
  let center_ll = S2LatLng::from_point(self.center)
  let r_xy = hypot2(self.center.x, self.center.y)
  let c_norm = hypot2(r_xy, self.center.z)
  let sin_c = if c_norm > 0.0 { r_xy / c_norm } else { 0.0 }
  let dist_to_np = @math.atan2(r_xy, self.center.z)
  let dist_to_sp = @math.atan2(r_xy, -self.center.z)
  let cap_angle = self.radius.radians()
  let angle_err = 4.0 * DBL_EPSILON * (1.0 + cap_angle)
  let hits_np = cap_angle + angle_err >= dist_to_np
  let hits_sp = cap_angle + angle_err >= dist_to_sp
  let all_longitudes = hits_np || hits_sp
  let lat_lo = if hits_sp {
    -m_pi_2
  } else {
    Double::max(-m_pi_2, center_ll.lat.radians - cap_angle - angle_err)
  }
  let lat_hi = if hits_np {
    m_pi_2
  } else {
    Double::min(m_pi_2, center_ll.lat.radians + cap_angle + angle_err)
  }
  let lng = if all_longitudes {
    S1Interval::full()
  } else {
    let sin_a = self.radius.sin()
    let sin_a_hi = sin_a * (1.0 + 8.0 * DBL_EPSILON) +
      4.0 * DBL_EPSILON * self.radius.length2.sqrt()
    let sin_c_lo = sin_c * (1.0 - 8.0 * DBL_EPSILON)
    if sin_c_lo > 0.0 && sin_a_hi < sin_c_lo {
      let ratio = sin_a_hi / sin_c_lo
      let angle_a = @math.asin(Double::min(1.0, ratio))
      let c_lng = center_ll.lng.radians
      let err_lng = 4.0 * DBL_EPSILON * (1.0 + angle_a + c_lng.abs())
      let half_span = angle_a + err_lng
      if half_span >= @math.PI {
        S1Interval::full()
      } else {
        let lng_lo = remainder_two_pi(c_lng - half_span)
        let lng_hi = remainder_two_pi(c_lng + half_span)
        S1Interval::new(lng_lo, lng_hi)
      }
    } else {
      S1Interval::full()
    }
  }
  { lat: { lo: lat_lo, hi: lat_hi, }, lng, }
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
