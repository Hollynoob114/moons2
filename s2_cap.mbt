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
/// Construct with a validated unit center and an already rounded chord.
fn chord_cap(center : S2Point, radius : S1ChordAngle) -> S2Cap {
  { center, radius, tiny_radians: 0.0, }
}

///|
/// Returns the canonical empty spherical cap.
pub fn S2Cap::empty() -> S2Cap {
  chord_cap({ x: 1.0, y: 0.0, z: 0.0, }, S1ChordAngle::negative())
}

///|
/// Returns the canonical full spherical cap covering the entire unit sphere.
pub fn S2Cap::full() -> S2Cap {
  chord_cap({ x: 1.0, y: 0.0, z: 0.0, }, S1ChordAngle::straight())
}

///|
/// Checked constructor for a single-point cap; rejects non-finite or zero centers.
pub fn S2Cap::from_point_checked(center : S2Point) -> Result[S2Cap, S2Error] {
  match cap_validate_center(center) {
    Ok(c) => Ok(chord_cap(c, S1ChordAngle::zero()))
    Err(e) => Err(e)
  }
}

///|
/// Constructs a degenerate cap containing only the single unit point `center`.
/// For untrusted inputs, prefer `S2Cap::from_point_checked`.
pub fn S2Cap::from_point(center : S2Point) -> S2Cap {
  chord_cap(cap_ensure_unit(center), S1ChordAngle::zero())
}

///|
/// Keep angular precision only when the squared chord is subnormal.
/// The public chord remains a chord, never a bit-encoded angle.
fn angular_cap(center : S2Point, angle : S1Angle) -> S2Cap {
  let radius = S1ChordAngle::from_s1_angle(angle)
  let tiny_radians = if radius.length2 < min_normal_double {
    angle.radians
  } else {
    0.0
  }
  { center, radius, tiny_radians, }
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
    Ok(chord_cap(c, S1ChordAngle::negative()))
  } else if angle.radians >= @math.PI {
    Ok(chord_cap(c, S1ChordAngle::straight()))
  } else {
    Ok(angular_cap(c, angle))
  }
}

///|
/// Constructs a cap with given unit `center` and angular `radius`.
/// Negative angles produce an empty cap; angles `>= pi` produce a full cap.
pub fn S2Cap::from_center_angle(center : S2Point, angle : S1Angle) -> S2Cap {
  let c = cap_ensure_unit(center)
  if angle.radians.is_nan() || angle.radians < 0.0 {
    chord_cap(c, S1ChordAngle::negative())
  } else if angle.radians >= @math.PI {
    chord_cap(c, S1ChordAngle::straight())
  } else {
    angular_cap(c, angle)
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
    Ok(chord_cap(c, S1ChordAngle::negative()))
  } else if radius.length2 >= MAX_CHORD_LENGTH2 {
    Ok(chord_cap(c, S1ChordAngle::straight()))
  } else {
    Ok(chord_cap(c, radius))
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
    chord_cap(c, S1ChordAngle::negative())
  } else if radius.length2 >= MAX_CHORD_LENGTH2 {
    chord_cap(c, S1ChordAngle::straight())
  } else {
    chord_cap(c, radius)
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
    Ok(chord_cap(c, S1ChordAngle::negative()))
  } else if height >= 2.0 {
    Ok(chord_cap(c, S1ChordAngle::straight()))
  } else {
    Ok(chord_cap(c, S1ChordAngle::from_length2(2.0 * height)))
  }
}

///|
/// Constructs a cap with given unit `center` and cap `height` (`r2 = 2 * height`).
/// Negative heights produce an empty cap; heights `>= 2.0` produce a full cap.
pub fn S2Cap::from_center_height(center : S2Point, height : Double) -> S2Cap {
  let c = cap_ensure_unit(center)
  if height.is_nan() || height < 0.0 {
    chord_cap(c, S1ChordAngle::negative())
  } else if height >= 2.0 {
    chord_cap(c, S1ChordAngle::straight())
  } else {
    chord_cap(c, S1ChordAngle::from_length2(2.0 * height))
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
    Ok(chord_cap(c, S1ChordAngle::negative()))
  } else if meters >= @math.PI * EARTH_RADIUS_METERS {
    Ok(chord_cap(c, S1ChordAngle::straight()))
  } else {
    Ok(angular_cap(c, S1Angle::from_radians(meters / EARTH_RADIUS_METERS)))
  }
}

///|
/// Constructs a cap with given unit `center` and ground radius in meters using
/// Google S2's mean Earth radius (`EARTH_RADIUS_METERS = 6371010.0`).
pub fn S2Cap::from_center_meters(center : S2Point, meters : Double) -> S2Cap {
  if meters.is_nan() || meters < 0.0 {
    chord_cap(cap_ensure_unit(center), S1ChordAngle::negative())
  } else if meters >= @math.PI * EARTH_RADIUS_METERS {
    chord_cap(cap_ensure_unit(center), S1ChordAngle::straight())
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
  if self.tiny_radians > 0.0 {
    S1Angle::from_radians(self.tiny_radians)
  } else {
    self.radius.to_angle()
  }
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
    chord_cap(
      self.center.neg(),
      S1ChordAngle::from_length2(
        Double::max(0.0, MAX_CHORD_LENGTH2 - self.radius.length2),
      ),
    )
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
    other.is_empty() || other.get_radius().radians <= max_error
  } else if other.is_empty() {
    self.get_radius().radians <= max_error
  } else if self.is_full() {
    other.is_full() || other.complement().radius.radians() <= max_error
  } else if other.is_full() {
    self.complement().radius.radians() <= max_error
  } else {
    self.center.angle(other.center) <= max_error &&
    (self.get_radius().radians - other.get_radius().radians).abs() <= max_error
  }
}

// ============================================================================
// Containment, Intersection & Expansion
// ============================================================================

///|
/// The sign of the dot product is the hemisphere test even if the
/// rounded chord of an exterior point also equals 2. Resolve cancellation
/// without perturbing an exactly orthogonal vector.
/// For contact with a cap whose squared radius is subnormal, the
/// offset is ±sin(radius), which rounds to ±radius for these inputs.
fn hemisphere_side(c : S2Point, p : S2Point, offset~ : Double = 0.0) -> Int32 {
  let d = c.dot(p)
  if (d - offset).abs() > 4.0 * DBL_EPSILON {
    return double_sign(d - offset)
  }
  if c.x == 0.0 && c.y == 0.0 {
    return double_sign(c.z * p.z - offset)
  }
  if c.y == 0.0 && c.z == 0.0 {
    return double_sign(c.x * p.x - offset)
  }
  if c.x == 0.0 && c.z == 0.0 {
    return double_sign(c.y * p.y - offset)
  }
  let dot = dyadic_dot_point(
    (dyadic_from_double(c.x), dyadic_from_double(c.y), dyadic_from_double(c.z)),
    p,
  )
  dyadic_sign(dyadic_sub(dot, dyadic_from_double(offset)))
}

///|
/// Compare tiny angular distances without squaring. Distant directions
/// can be excluded directly, before evaluating the exact cross product.
fn tiny_cap_separation(a : S2Point, b : S2Point) -> Double {
  if a.sub(b).norm2() < 1024.0 * DBL_EPSILON * DBL_EPSILON {
    close_direction_angle(a, b)
  } else {
    a.angle(b)
  }
}

///|
/// Round a sum of nonnegative angles upward only when FastTwoSum
/// detects a lost positive residual. This also works for subnormals.
fn cap_sum_up(a : Double, b : Double) -> Double {
  let sum = a + b
  if Double::min(a, b) > sum - Double::max(a, b) {
    (sum.reinterpret_as_uint64() + 1UL).reinterpret_as_double()
  } else {
    sum
  }
}

///|
fn S2Cap::point_test(self : S2Cap, p : S2Point, strict : Bool) -> Bool {
  let r2 = self.radius.length2
  if r2 == 2.0 {
    let side = hemisphere_side(self.center, p)
    return if strict { side > 0 } else { side >= 0 }
  }
  if r2 > 0.0 && r2 < min_normal_double {
    let d = tiny_cap_separation(self.center, p)
    let r = self.get_radius().radians
    return if strict { d < r } else { d <= r }
  }
  let d = S1ChordAngle::between_points(self.center, p).length2
  if strict {
    d < r2
  } else {
    d <= r2
  }
}

///|
/// Returns `true` if unit point `p` lies inside or on the boundary of this cap.
pub fn S2Cap::contains_point(self : S2Cap, p : S2Point) -> Bool {
  self.point_test(p, false)
}

///|
/// Returns `true` if unit point `p` lies strictly inside the interior of this cap.
pub fn S2Cap::interior_contains_point(self : S2Cap, p : S2Point) -> Bool {
  self.is_full() || self.point_test(p, true)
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
  if other.radius.is_zero() {
    return self.contains_point(other.center)
  }
  if self.radius.length2 < min_normal_double ||
    other.radius.length2 < min_normal_double {
    let outer = self.get_radius().radians
    let inner = other.get_radius().radians
    if inner > outer {
      return false
    }
    if self.radius.length2 == 2.0 {
      return hemisphere_side(self.center, other.center, offset=inner) >= 0
    }
    if self.radius.length2 >= min_normal_double && outer - inner == outer {
      return self.interior_contains_point(other.center)
    }
    return cap_sum_up(tiny_cap_separation(self.center, other.center), inner) <=
      outer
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
  if other.radius.is_zero() {
    return self.contains_point(other.center)
  }
  if self.radius.is_zero() {
    return other.contains_point(self.center)
  }
  if self.radius.length2 < min_normal_double &&
    other.radius.length2 < min_normal_double {
    return self.get_radius().radians + other.get_radius().radians >=
      tiny_cap_separation(self.center, other.center)
  }
  if self.radius.length2 == 2.0 && other.radius.length2 < min_normal_double {
    return hemisphere_side(
        self.center,
        other.center,
        offset=-other.get_radius().radians,
      ) >=
      0
  }
  if other.radius.length2 == 2.0 && self.radius.length2 < min_normal_double {
    return hemisphere_side(
        other.center,
        self.center,
        offset=-self.get_radius().radians,
      ) >=
      0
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
  if other.radius.is_zero() {
    return self.interior_contains_point(other.center)
  }
  if self.radius.length2 < min_normal_double &&
    other.radius.length2 < min_normal_double {
    return self.get_radius().radians + other.get_radius().radians >
      tiny_cap_separation(self.center, other.center)
  }
  if self.radius.length2 == 2.0 && other.radius.length2 < min_normal_double {
    return hemisphere_side(
        self.center,
        other.center,
        offset=-other.get_radius().radians,
      ) >
      0
  }
  if other.radius.length2 == 2.0 && self.radius.length2 < min_normal_double {
    return hemisphere_side(
        other.center,
        self.center,
        offset=-self.get_radius().radians,
      ) >
      0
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
    if d2 < min_normal_double && self.radius.length2 < min_normal_double {
      let distance = tiny_cap_separation(self.center, p)
      if distance > self.get_radius().radians {
        return angular_cap(self.center, S1Angle::from_radians(distance))
      }
      return self
    }
    if self.radius.length2 == 2.0 || d2 == 2.0 {
      if self.contains_point(p) {
        return self
      }
      if d2 <= 2.0 && hemisphere_side(self.center, p) < 0 {
        return S2Cap::from_center_chord_angle(
          self.center,
          S1ChordAngle::from_length2(
            (2.0.reinterpret_as_uint64() + 1UL).reinterpret_as_double(),
          ),
        )
      }
    }
    if d2 > self.radius.length2 {
      chord_cap(self.center, S1ChordAngle::from_length2(d2))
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
    chord_cap(self.center, S1ChordAngle::straight())
  } else {
    let d = S1ChordAngle::between_points(self.center, other.center)
    if d.length2 < min_normal_double && other.radius.length2 < min_normal_double {
      let needed = cap_sum_up(
        tiny_cap_separation(self.center, other.center),
        other.get_radius().radians,
      )
      if needed <= self.get_radius().radians {
        return self
      }
      return angular_cap(self.center, S1Angle::from_radians(needed))
    }
    let d_upper = d.plus_error(d.get_s2_point_constructor_max_error())
    let raw_needed = d_upper.add(other.radius)
    // Upward chord-addition rounding error bound: (2*eps + 2.02*eps) * length2.
    let needed = raw_needed.plus_error(
      (2.0 + 2.02) * DBL_EPSILON * raw_needed.length2,
    )
    if needed.length2 > self.radius.length2 {
      chord_cap(self.center, needed)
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
  let ra = a.get_radius().radians
  let rb = b.get_radius().radians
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
  } else if distance.radians == 0.0 {
    self
  } else if self.radius.length2 < min_normal_double {
    S2Cap::from_center_angle(
      self.center,
      S1Angle::from_radians(self.get_radius().radians + distance.radians),
    )
  } else if distance.radians >= 0.0 {
    if distance.radians >= @math.PI {
      chord_cap(self.center, S1ChordAngle::straight())
    } else {
      chord_cap(
        self.center,
        self.radius.add(S1ChordAngle::from_s1_angle(distance)),
      )
    }
  } else {
    let shrink = -distance.radians
    if self.get_radius().radians < shrink {
      S2Cap::empty()
    } else {
      chord_cap(
        self.center,
        self.radius.sub(
          S1ChordAngle::from_s1_angle(S1Angle::from_radians(shrink)),
        ),
      )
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
  let cap_angle = self.get_radius().radians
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
// Unit centers allow 5 eps in squared norm. A raw face normal has components
// (±1, t, 0) up to permutation, |t| <= 1. Allow 16 eps for normalization,
// dot/cross products and the rounded chord or sine. Apply it to lengths:
// adding eps to a squared distance would pad tiny caps by many leaf widths.
let cap_cell_roundoff : Double = 16.0 * DBL_EPSILON

///|
/// Test a nonempty cap with the cell's unit vertices. Also used for the
/// small complementary cap when testing containment by a large cap.
fn S2Cap::intersects_aux(
  self : S2Cap,
  cell : S2Cell,
  vertices : FixedArray[S2Point],
) -> Bool {
  let chord = self.radius.length2.sqrt() + cap_cell_roundoff
  let limit = chord * chord
  for vertex in vertices {
    if S1ChordAngle::between_points(self.center, vertex).length2 <= limit {
      return true
    }
  }
  // With no possible vertex contact, a cap at least a hemisphere wide is
  // disjoint. Its convex open complement contains the entire cell.
  if self.radius.length2 >= 2.0 {
    return false
  }
  if cell.contains_point(self.center) {
    return true
  }
  let sin2_angle = self.radius.sin2()
  for k = 0; k < 4; k = k + 1 {
    let edge = cell.get_edge_raw(k)
    let dot = self.center.dot(edge)
    if dot > cap_cell_roundoff {
      continue
    }
    // Only reject when a lower bound on the distance to this edge plane
    // is strictly beyond the cap. Squaring a negative bound is unsafe.
    let separation = -dot - cap_cell_roundoff
    if separation > 0.0 && separation * separation > sin2_angle * edge.norm2() {
      return false
    }
    let dir = edge.cross(self.center)
    if dir.dot(vertices[k]) <= cap_cell_roundoff &&
      dir.dot(vertices[(k + 1) & 3]) >= -cap_cell_roundoff {
      return true
    }
  }
  false
}

///|
fn cap_cell_vertices(cell : S2Cell) -> FixedArray[S2Point] {
  [
    cell.get_vertex(0),
    cell.get_vertex(1),
    cell.get_vertex(2),
    cell.get_vertex(3),
  ]
}

///|
/// Checks all vertices. For caps larger than a hemisphere, a possible
/// incursion by the complement also rules out an interior covering cell.
pub fn S2Cap::contains_cell(self : S2Cap, cell : S2Cell) -> Bool {
  if self.is_empty() {
    return false
  }
  if self.is_full() {
    return true
  }
  let vertices = cap_cell_vertices(cell)
  for vertex in vertices {
    if !self.contains_point(vertex) {
      return false
    }
  }
  // A rounded long chord can hide a cut at a vertex. Recheck the short
  // chord from the antipode as well as the edges and the cell interior.
  self.radius.length2 <= 2.0 ||
  !self.complement().intersects_aux(cell, vertices)
}

///|
/// Conservatively retains possible intersections, including edge and vertex
/// contacts within floating-point roundoff.
pub fn S2Cap::may_intersect(self : S2Cap, cell : S2Cell) -> Bool {
  if self.is_empty() {
    return false
  }
  if self.radius.is_zero() {
    return cell.contains_point(self.center)
  }
  self.intersects_aux(cell, cap_cell_vertices(cell))
}

///|
/// Returns a small list (at most 6) of `S2CellId`s covering this cap, matching
/// Google S2 `S2Cap::GetCellUnionBound`.
pub fn S2Cap::get_cell_union_bound(self : S2Cap) -> Array[S2CellId] {
  if self.is_empty() {
    return []
  }
  let level = max_level_for_min_width(self.get_radius().radians) - 1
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
