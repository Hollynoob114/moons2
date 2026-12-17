///|
/// 1D angular types (`S1Angle`, `S1ChordAngle`) and 1D intervals
/// (`R1Interval`, `S1Interval`) following Google S2 Geometry conventions.

///|
/// IEEE-754 binary64 machine epsilon (`2^-52`).
pub const DBL_EPSILON : Double = 2.220446049250313e-16

///|
/// Mean Earth radius in meters matching Google S2 (`S2Earth::RadiusMeters`).
pub const EARTH_RADIUS_METERS : Double = 6371010.0

///|
let m_pi_2 : Double = @math.PI / 2.0

///|
let m_sqrt2 : Double = 2.0.sqrt()

///|
const MAX_CHORD_LENGTH2 : Double = 4.0

///|
/// Exact IEEE-754 remainder `remainder(x, 2*pi)` using round-to-nearest-even
/// quotient, returning a value in `[-pi, +pi]` (preserving `-pi`).
fn ieee_remainder_two_pi(x : Double) -> Double {
  let pi = @math.PI
  let two_pi = 2.0 * pi
  let three_pi = 3.0 * pi
  let four_pi = 4.0 * pi
  let r = x % four_pi
  if r >= 0.0 {
    if r <= pi {
      r
    } else if r < three_pi {
      r - two_pi
    } else {
      r - four_pi
    }
  } else if r >= -pi {
    r
  } else if r > -three_pi {
    r + two_pi
  } else {
    r + four_pi
  }
}

///|
/// Reduces `x` modulo `2*pi` into `(-pi, +pi]` (canonicalizing `-pi` to `+pi`).
fn remainder_two_pi(x : Double) -> Double {
  let r = ieee_remainder_two_pi(x)
  if r <= -@math.PI {
    @math.PI
  } else {
    r
  }
}

///|
/// Signed distance going forward around the circle from `a` to `b` in `[0, 2*pi)`.
fn positive_distance(a : Double, b : Double) -> Double {
  let d = b - a
  if d >= 0.0 {
    d
  } else {
    b + @math.PI - (a - @math.PI)
  }
}

// ============================================================================
// S1Angle
// ============================================================================

///|
/// Returns the zero angle (`0.0` radians).
pub fn S1Angle::zero() -> S1Angle {
  { radians: 0.0, }
}

///|
/// Returns a positive infinite angle.
pub fn S1Angle::infinity() -> S1Angle {
  { radians: @double.infinity, }
}

///|
/// Constructs an `S1Angle` from radians.
pub fn S1Angle::from_radians(radians : Double) -> S1Angle {
  { radians, }
}

///|
/// Constructs an `S1Angle` from degrees (`degrees * (pi / 180)`).
pub fn S1Angle::from_degrees(degrees : Double) -> S1Angle {
  { radians: degrees * (@math.PI / 180.0), }
}

///|
/// Constructs an `S1Angle` from degrees scaled by `1e5`.
pub fn S1Angle::from_e5(e5 : Int32) -> S1Angle {
  S1Angle::from_degrees(e5.to_double() * 1.0e-5)
}

///|
/// Constructs an `S1Angle` from degrees scaled by `1e6`.
pub fn S1Angle::from_e6(e6 : Int32) -> S1Angle {
  S1Angle::from_degrees(e6.to_double() * 1.0e-6)
}

///|
/// Constructs an `S1Angle` from degrees scaled by `1e7`.
pub fn S1Angle::from_e7(e7 : Int32) -> S1Angle {
  S1Angle::from_degrees(e7.to_double() * 1.0e-7)
}

///|
/// Returns the angle value in radians.
pub fn S1Angle::radians(self : S1Angle) -> Double {
  self.radians
}

///|
/// Returns the angle value in degrees.
pub fn S1Angle::degrees(self : S1Angle) -> Double {
  self.radians * (180.0 / @math.PI)
}

///|
/// Returns the absolute value of this angle.
pub fn S1Angle::abs(self : S1Angle) -> S1Angle {
  { radians: self.radians.abs(), }
}

///|
/// Returns this angle normalized to the range `(-pi, +pi]`.
pub fn S1Angle::normalize(self : S1Angle) -> S1Angle {
  { radians: remainder_two_pi(self.radians), }
}

///|
/// Returns `-self`.
pub fn S1Angle::neg(self : S1Angle) -> S1Angle {
  { radians: -self.radians, }
}

///|
/// Returns `self + other`.
pub fn S1Angle::add(self : S1Angle, other : S1Angle) -> S1Angle {
  { radians: self.radians + other.radians, }
}

///|
/// Returns `self - other`.
pub fn S1Angle::sub(self : S1Angle, other : S1Angle) -> S1Angle {
  { radians: self.radians - other.radians, }
}

///|
/// Returns `self * m`.
pub fn S1Angle::mul(self : S1Angle, m : Double) -> S1Angle {
  { radians: self.radians * m, }
}

///|
/// Returns `self / m`.
pub fn S1Angle::div(self : S1Angle, m : Double) -> S1Angle {
  { radians: self.radians / m, }
}

///|
/// Returns whether `self` and `other` differ by at most `max_error` radians.
pub fn S1Angle::approx_equals(
  self : S1Angle,
  other : S1Angle,
  max_error~ : Double = 1.0e-15,
) -> Bool {
  (self.radians - other.radians).abs() <= max_error
}

///|
pub impl Add for S1Angle with fn add(self, other) {
  { radians: self.radians + other.radians, }
}

///|
pub impl Sub for S1Angle with fn sub(self, other) {
  { radians: self.radians - other.radians, }
}

///|
pub impl Neg for S1Angle with fn neg(self) {
  { radians: -self.radians, }
}

// ============================================================================
// S1ChordAngle
// ============================================================================

///|
/// Returns the zero chord angle (`length2 == 0.0`).
pub fn S1ChordAngle::zero() -> S1ChordAngle {
  { length2: 0.0, }
}

///|
/// Returns the right chord angle (`pi/2`, `length2 == 2.0`).
pub fn S1ChordAngle::right() -> S1ChordAngle {
  { length2: 2.0, }
}

///|
/// Returns the straight chord angle (`pi`, `length2 == 4.0`).
pub fn S1ChordAngle::straight() -> S1ChordAngle {
  { length2: MAX_CHORD_LENGTH2, }
}

///|
/// Returns the canonical negative chord angle (`length2 == -1.0`), used for
/// empty caps and sentinel comparisons.
pub fn S1ChordAngle::negative() -> S1ChordAngle {
  { length2: -1.0, }
}

///|
/// Returns the infinite chord angle (`length2 == +infinity`).
pub fn S1ChordAngle::infinity() -> S1ChordAngle {
  { length2: @double.infinity, }
}

///|
/// Constructs an ordinary `S1ChordAngle` from a squared Euclidean chord length,
/// clamping values above `4.0` to `4.0`.
pub fn S1ChordAngle::from_length2(length2 : Double) -> S1ChordAngle {
  { length2: Double::min(MAX_CHORD_LENGTH2, length2), }
}

///|
/// Converts an `S1Angle` to an `S1ChordAngle`.
/// Negative angles map to `negative()`, `+inf` to `infinity()`, and angles
/// `>= pi` clamp to `straight()`.
pub fn S1ChordAngle::from_s1_angle(angle : S1Angle) -> S1ChordAngle {
  if angle.radians < 0.0 {
    S1ChordAngle::negative()
  } else if angle.radians == @double.infinity {
    S1ChordAngle::infinity()
  } else if angle.radians > 0.0 && angle.radians < 1.0e-150 {
    {
      length2: Double::max(
        1UL.reinterpret_as_double(),
        angle.radians * angle.radians,
      ),
    }
  } else if angle.radians == @math.PI / 2.0 {
    S1ChordAngle::right()
  } else {
    let clamped = Double::min(@math.PI, angle.radians)
    let len = 2.0 * @math.sin(0.5 * clamped)
    { length2: Double::min(MAX_CHORD_LENGTH2, len * len), }
  }
}

///|
/// Constructs the chord angle between two unit-sphere points `x` and `y`.
pub fn S1ChordAngle::between_points(x : S2Point, y : S2Point) -> S1ChordAngle {
  let dx = x.x - y.x
  let dy = x.y - y.y
  let dz = x.z - y.z
  let d = dx * dx + dy * dy + dz * dz
  // Exact orthogonality is independent of rounding in the two unit norms.
  if d > 1.99 && d < 2.01 && x.dot(y) == 0.0 {
    return S1ChordAngle::right()
  }
  if d == 0.0 && x != y {
    // Preserve positivity for zero-radius predicates. Recover the actual
    // angle from the original vectors in point_to_edge_distance_radians.
    return { length2: 1UL.reinterpret_as_double(), }
  }
  { length2: Double::min(MAX_CHORD_LENGTH2, d), }
}

///|
/// Converts this `S1ChordAngle` back to an `S1Angle`.
pub fn S1ChordAngle::to_angle(self : S1ChordAngle) -> S1Angle {
  if self.is_negative() {
    S1Angle::from_radians(-1.0)
  } else if self.is_infinity() {
    S1Angle::infinity()
  } else if self.length2 == 2.0 {
    S1Angle::from_radians(@math.PI / 2.0)
  } else {
    S1Angle::from_radians(2.0 * @math.asin(0.5 * self.length2.sqrt()))
  }
}

///|
/// Returns the angle in radians.
pub fn S1ChordAngle::radians(self : S1ChordAngle) -> Double {
  self.to_angle().radians
}

///|
/// Returns the angle in degrees.
pub fn S1ChordAngle::degrees(self : S1ChordAngle) -> Double {
  self.to_angle().degrees()
}

///|
/// Returns `sin^2(theta)` without trigonometric calls.
pub fn S1ChordAngle::sin2(self : S1ChordAngle) -> Double {
  self.length2 * (1.0 - 0.25 * self.length2)
}

///|
/// Returns `cos(theta) = 1 - length2 / 2`.
pub fn S1ChordAngle::cos(self : S1ChordAngle) -> Double {
  1.0 - 0.5 * self.length2
}

///|
/// Returns `sin(theta) = sqrt(max(0, sin2(theta)))`.
pub fn S1ChordAngle::sin(self : S1ChordAngle) -> Double {
  Double::max(0.0, self.sin2()).sqrt()
}

///|
/// Returns `tan(theta)`.
pub fn S1ChordAngle::tan(self : S1ChordAngle) -> Double {
  self.sin() / self.cos()
}

///|
/// Returns `true` if `length2 == 0.0`.
pub fn S1ChordAngle::is_zero(self : S1ChordAngle) -> Bool {
  self.length2 == 0.0
}

///|
/// Returns `true` if `length2 < 0.0`.
pub fn S1ChordAngle::is_negative(self : S1ChordAngle) -> Bool {
  self.length2 < 0.0
}

///|
/// Returns `true` if `length2 == +infinity`.
pub fn S1ChordAngle::is_infinity(self : S1ChordAngle) -> Bool {
  self.length2 == @double.infinity
}

///|
/// Returns `true` if this chord angle is negative or infinite.
pub fn S1ChordAngle::is_special(self : S1ChordAngle) -> Bool {
  self.is_negative() || self.is_infinity()
}

///|
/// Returns `true` if `length2` is in `[0, 4]` or is a valid special value.
pub fn S1ChordAngle::is_valid(self : S1ChordAngle) -> Bool {
  (self.length2 >= 0.0 && self.length2 <= MAX_CHORD_LENGTH2) ||
  self.is_special()
}

///|
/// Adds `error` directly to `length2`, clamping non-special values to `[0, 4]`.
pub fn S1ChordAngle::plus_error(
  self : S1ChordAngle,
  error : Double,
) -> S1ChordAngle {
  if self.is_special() {
    self
  } else {
    {
      length2: Double::max(
        0.0,
        Double::min(MAX_CHORD_LENGTH2, self.length2 + error),
      ),
    }
  }
}

///|
/// Returns the maximum additive error in `length2` for `between_points`,
/// matching Google S2 `S1ChordAngle::GetS2PointConstructorMaxError`.
pub fn S1ChordAngle::get_s2_point_constructor_max_error(
  self : S1ChordAngle,
) -> Double {
  4.5 * DBL_EPSILON * self.length2 + 16.0 * DBL_EPSILON * DBL_EPSILON
}

///|
/// Adds two non-special chord angles without trigonometric calls, clamping at `straight()`.
pub fn S1ChordAngle::add(
  self : S1ChordAngle,
  other : S1ChordAngle,
) -> S1ChordAngle {
  let a2 = self.length2
  let b2 = other.length2
  if b2 == 0.0 {
    return self
  }
  if a2 + b2 >= MAX_CHORD_LENGTH2 {
    return S1ChordAngle::straight()
  }
  let x = a2 * (1.0 - 0.25 * b2)
  let y = b2 * (1.0 - 0.25 * a2)
  { length2: Double::min(MAX_CHORD_LENGTH2, x + y + 2.0 * (x * y).sqrt()), }
}

///|
/// Subtracts `other` from `self` without trigonometric calls, clamping at `zero()`.
pub fn S1ChordAngle::sub(
  self : S1ChordAngle,
  other : S1ChordAngle,
) -> S1ChordAngle {
  let a2 = self.length2
  let b2 = other.length2
  if b2 == 0.0 {
    return self
  }
  if a2 <= b2 {
    return S1ChordAngle::zero()
  }
  let x = a2 * (1.0 - 0.25 * b2)
  let y = b2 * (1.0 - 0.25 * a2)
  { length2: Double::max(0.0, x + y - 2.0 * (x * y).sqrt()), }
}

///|
/// Expands (or shrinks if `margin < 0`) a non-special chord angle by `margin` radians.
pub fn S1ChordAngle::expanded(
  self : S1ChordAngle,
  margin : Double,
) -> S1ChordAngle {
  if self.is_special() {
    self
  } else if margin >= 0.0 {
    self.add(S1ChordAngle::from_s1_angle(S1Angle::from_radians(margin)))
  } else {
    self.sub(S1ChordAngle::from_s1_angle(S1Angle::from_radians(-margin)))
  }
}

///|
pub impl Add for S1ChordAngle with fn add(self, other) {
  self.add(other)
}

///|
pub impl Sub for S1ChordAngle with fn sub(self, other) {
  self.sub(other)
}

// ============================================================================
// R1Interval
// ============================================================================

///|
/// Constructs an `R1Interval` `[lo, hi]` (empty if `lo > hi`).
pub fn R1Interval::new(lo : Double, hi : Double) -> R1Interval {
  { lo, hi, }
}

///|
/// Returns the canonical empty `R1Interval` `[1.0, 0.0]`.
pub fn R1Interval::empty() -> R1Interval {
  { lo: 1.0, hi: 0.0, }
}

///|
/// Returns the degenerate interval `[p, p]`.
pub fn R1Interval::from_point(p : Double) -> R1Interval {
  { lo: p, hi: p, }
}

///|
/// Returns the minimal closed interval containing `p1` and `p2`.
pub fn R1Interval::from_point_pair(p1 : Double, p2 : Double) -> R1Interval {
  if p1 <= p2 {
    { lo: p1, hi: p2, }
  } else {
    { lo: p2, hi: p1, }
  }
}

///|
/// Returns `true` if `lo > hi`.
pub fn R1Interval::is_empty(self : R1Interval) -> Bool {
  self.lo > self.hi
}

///|
/// Returns the midpoint `0.5 * (lo + hi)`.
pub fn R1Interval::center(self : R1Interval) -> Double {
  0.5 * (self.lo + self.hi)
}

///|
/// Returns `hi - lo` (negative for empty intervals).
pub fn R1Interval::length(self : R1Interval) -> Double {
  self.hi - self.lo
}

///|
/// Returns `true` if `p` is in `[lo, hi]`.
pub fn R1Interval::contains_point(self : R1Interval, p : Double) -> Bool {
  p >= self.lo && p <= self.hi
}

///|
/// Returns `true` if `self` contains `other` (every interval contains empty).
pub fn R1Interval::contains(self : R1Interval, other : R1Interval) -> Bool {
  if other.is_empty() {
    true
  } else {
    other.lo >= self.lo && other.hi <= self.hi
  }
}

///|
/// Returns `true` if `p` is strictly inside `(lo, hi)`.
pub fn R1Interval::interior_contains_point(
  self : R1Interval,
  p : Double,
) -> Bool {
  p > self.lo && p < self.hi
}

///|
/// Returns `true` if the interior of `self` contains `other`.
pub fn R1Interval::interior_contains(
  self : R1Interval,
  other : R1Interval,
) -> Bool {
  if other.is_empty() {
    true
  } else {
    other.lo > self.lo && other.hi < self.hi
  }
}

///|
/// Returns `true` if `self` and `other` share at least one point.
pub fn R1Interval::intersects(self : R1Interval, other : R1Interval) -> Bool {
  if self.lo <= other.lo {
    other.lo <= self.hi && other.lo <= other.hi
  } else {
    self.lo <= other.hi && self.lo <= self.hi
  }
}

///|
/// Returns `true` if the interior of `self` intersects `other`.
pub fn R1Interval::interior_intersects(
  self : R1Interval,
  other : R1Interval,
) -> Bool {
  other.lo < self.hi &&
  self.lo < other.hi &&
  self.lo < self.hi &&
  other.lo <= other.hi
}

///|
/// Returns the smallest interval containing both `self` and `p`.
pub fn R1Interval::add_point(self : R1Interval, p : Double) -> R1Interval {
  if self.is_empty() {
    { lo: p, hi: p, }
  } else if p < self.lo {
    { lo: p, hi: self.hi, }
  } else if p > self.hi {
    { lo: self.lo, hi: p, }
  } else {
    self
  }
}

///|
/// Returns the smallest interval containing both `self` and `other`.
pub fn R1Interval::union(self : R1Interval, other : R1Interval) -> R1Interval {
  if self.is_empty() {
    other
  } else if other.is_empty() {
    self
  } else {
    { lo: Double::min(self.lo, other.lo), hi: Double::max(self.hi, other.hi), }
  }
}

///|
/// Returns the intersection of `self` and `other`.
pub fn R1Interval::intersection(
  self : R1Interval,
  other : R1Interval,
) -> R1Interval {
  { lo: Double::max(self.lo, other.lo), hi: Double::min(self.hi, other.hi), }
}

///|
/// Expands both ends of a non-empty interval by `margin`.
pub fn R1Interval::expanded(self : R1Interval, margin : Double) -> R1Interval {
  if self.is_empty() {
    self
  } else {
    { lo: self.lo - margin, hi: self.hi + margin, }
  }
}

///|
/// Clamps `p` to `[lo, hi]` (requires non-empty interval).
pub fn R1Interval::clamp_point(self : R1Interval, p : Double) -> Double {
  Double::max(self.lo, Double::min(self.hi, p))
}

///|
/// Returns the directed Hausdorff distance from `self` to `other`.
pub fn R1Interval::get_directed_hausdorff_distance(
  self : R1Interval,
  other : R1Interval,
) -> Double {
  if self.is_empty() {
    0.0
  } else if other.is_empty() {
    @double.infinity
  } else {
    Double::max(0.0, Double::max(self.hi - other.hi, other.lo - self.lo))
  }
}

///|
/// Returns `true` if `self` and `other` agree within `max_error`.
pub fn R1Interval::approx_equals(
  self : R1Interval,
  other : R1Interval,
  max_error~ : Double = 1.0e-15,
) -> Bool {
  if self.is_empty() {
    other.length() <= 2.0 * max_error
  } else if other.is_empty() {
    self.length() <= 2.0 * max_error
  } else {
    (other.lo - self.lo).abs() <= max_error &&
    (other.hi - self.hi).abs() <= max_error
  }
}

///|
/// Equality on `R1Interval` treating all empty intervals (`lo > hi`) as equal,
/// matching Google S2 `R1Interval::operator==`.
pub impl Eq for R1Interval with fn equal(self, other) {
  (self.lo == other.lo && self.hi == other.hi) ||
  (self.is_empty() && other.is_empty())
}

// ============================================================================
// S1Interval
// ============================================================================

///|
/// Constructs an `S1Interval` `[lo, hi]` on `S^1` (`[-pi, +pi]`), canonicalizing
/// `-pi` endpoints to `+pi` except for canonical full `[-pi, +pi]` and empty
/// `[+pi, -pi]`.
pub fn S1Interval::new(lo : Double, hi : Double) -> S1Interval {
  let new_lo = if lo == -@math.PI && hi != @math.PI { @math.PI } else { lo }
  let new_hi = if hi == -@math.PI && lo != @math.PI { @math.PI } else { hi }
  { lo: new_lo, hi: new_hi, }
}

///|
/// Returns the canonical empty `S1Interval` `[+pi, -pi]`.
pub fn S1Interval::empty() -> S1Interval {
  { lo: @math.PI, hi: -@math.PI, }
}

///|
/// Returns the canonical full `S1Interval` `[-pi, +pi]`.
pub fn S1Interval::full() -> S1Interval {
  { lo: -@math.PI, hi: @math.PI, }
}

///|
/// Returns the degenerate `S1Interval` containing a single point `p` in `[-pi, pi]`.
pub fn S1Interval::from_point(p : Double) -> S1Interval {
  let q = if p == -@math.PI { @math.PI } else { p }
  { lo: q, hi: q, }
}

///|
/// Returns the minimal `S1Interval` containing `p1` and `p2` in `[-pi, pi]`.
pub fn S1Interval::from_point_pair(p1 : Double, p2 : Double) -> S1Interval {
  let q1 = if p1 == -@math.PI { @math.PI } else { p1 }
  let q2 = if p2 == -@math.PI { @math.PI } else { p2 }
  if positive_distance(q1, q2) <= @math.PI {
    { lo: q1, hi: q2, }
  } else {
    { lo: q2, hi: q1, }
  }
}

///|
/// Returns `true` if endpoints satisfy `S1Interval` canonical invariants.
pub fn S1Interval::is_valid(self : S1Interval) -> Bool {
  self.lo.abs() <= @math.PI &&
  self.hi.abs() <= @math.PI &&
  !(self.lo == -@math.PI && self.hi != @math.PI) &&
  !(self.hi == -@math.PI && self.lo != @math.PI)
}

///|
/// Returns `true` if this interval covers the full circle `[-pi, +pi]`.
pub fn S1Interval::is_full(self : S1Interval) -> Bool {
  self.lo == -@math.PI && self.hi == @math.PI
}

///|
/// Returns `true` if this interval is empty `[+pi, -pi]`.
pub fn S1Interval::is_empty(self : S1Interval) -> Bool {
  self.lo == @math.PI && self.hi == -@math.PI
}

///|
/// Returns `true` if `lo > hi` (wraps across `+/-pi`, or is empty).
pub fn S1Interval::is_inverted(self : S1Interval) -> Bool {
  self.lo > self.hi
}

///|
/// Returns the midpoint of the interval in `[-pi, +pi]`.
pub fn S1Interval::center(self : S1Interval) -> Double {
  let c = 0.5 * (self.lo + self.hi)
  if !self.is_inverted() {
    c
  } else if c <= 0.0 {
    c + @math.PI
  } else {
    c - @math.PI
  }
}

///|
/// Returns the length of the interval in `[0, 2*pi]`, or `-1.0` if empty.
pub fn S1Interval::length(self : S1Interval) -> Double {
  if self.is_empty() {
    -1.0
  } else if self.is_full() {
    2.0 * @math.PI
  } else {
    positive_distance(self.lo, self.hi)
  }
}

///|
/// Returns the complement of this interval on `S^1`.
pub fn S1Interval::complement(self : S1Interval) -> S1Interval {
  if self.lo == self.hi {
    S1Interval::full()
  } else {
    { lo: self.hi, hi: self.lo, }
  }
}

///|
/// Returns the midpoint of the complement of this interval.
pub fn S1Interval::complement_center(self : S1Interval) -> Double {
  if self.lo != self.hi {
    self.complement().center()
  } else if self.hi <= 0.0 {
    self.hi + @math.PI
  } else {
    self.hi - @math.PI
  }
}

///|
/// Fast containment check assuming `p` is in `(-pi, +pi]`.
pub fn S1Interval::fast_contains(self : S1Interval, p : Double) -> Bool {
  if self.is_inverted() {
    (p >= self.lo || p <= self.hi) && !self.is_empty()
  } else {
    p >= self.lo && p <= self.hi
  }
}

///|
/// Returns `true` if point `p` in `[-pi, +pi]` belongs to this interval.
pub fn S1Interval::contains_point(self : S1Interval, p : Double) -> Bool {
  let q = if p == -@math.PI { @math.PI } else { p }
  self.fast_contains(q)
}

///|
/// Returns `true` if `p` is in the interior of this interval.
pub fn S1Interval::interior_contains_point(
  self : S1Interval,
  p : Double,
) -> Bool {
  let q = if p == -@math.PI { @math.PI } else { p }
  if self.is_inverted() {
    q > self.lo || q < self.hi
  } else {
    (q > self.lo && q < self.hi) || self.is_full()
  }
}

///|
/// Returns `true` if `self` contains `other`.
pub fn S1Interval::contains(self : S1Interval, other : S1Interval) -> Bool {
  if self.is_inverted() {
    if other.is_inverted() {
      other.lo >= self.lo && other.hi <= self.hi
    } else {
      (other.lo >= self.lo || other.hi <= self.hi) && !self.is_empty()
    }
  } else if other.is_inverted() {
    self.is_full() || other.is_empty()
  } else {
    other.lo >= self.lo && other.hi <= self.hi
  }
}

///|
/// Returns `true` if the interior of `self` contains `other`.
pub fn S1Interval::interior_contains(
  self : S1Interval,
  other : S1Interval,
) -> Bool {
  if self.is_inverted() {
    if other.is_inverted() {
      (other.lo > self.lo && other.hi < self.hi) || other.is_empty()
    } else {
      other.lo > self.lo || other.hi < self.hi
    }
  } else if other.is_inverted() {
    self.is_full() || other.is_empty()
  } else {
    (other.lo > self.lo && other.hi < self.hi) || self.is_full()
  }
}

///|
/// Returns `true` if `self` and `other` share at least one point.
pub fn S1Interval::intersects(self : S1Interval, other : S1Interval) -> Bool {
  if self.is_empty() || other.is_empty() {
    return false
  }
  if self.is_inverted() {
    other.is_inverted() || other.lo <= self.hi || other.hi >= self.lo
  } else if other.is_inverted() {
    other.lo <= self.hi || other.hi >= self.lo
  } else {
    other.lo <= self.hi && other.hi >= self.lo
  }
}

///|
/// Returns `true` if the interior of `self` intersects `other`.
pub fn S1Interval::interior_intersects(
  self : S1Interval,
  other : S1Interval,
) -> Bool {
  if self.is_empty() || other.is_empty() || self.lo == self.hi {
    return false
  }
  if self.is_inverted() {
    other.is_inverted() || other.lo < self.hi || other.hi > self.lo
  } else if other.is_inverted() {
    other.lo < self.hi || other.hi > self.lo
  } else {
    (other.lo < self.hi && other.hi > self.lo) || self.is_full()
  }
}

///|
/// Returns the smallest `S1Interval` containing both `self` and point `p`.
pub fn S1Interval::add_point(self : S1Interval, p : Double) -> S1Interval {
  let q = if p == -@math.PI { @math.PI } else { p }
  if self.fast_contains(q) {
    return self
  }
  if self.is_empty() {
    return { lo: q, hi: q, }
  }
  let dlo = positive_distance(q, self.lo)
  let dhi = positive_distance(self.hi, q)
  if dlo < dhi {
    { lo: q, hi: self.hi, }
  } else {
    { lo: self.lo, hi: q, }
  }
}

///|
/// Clamps `p` in `[-pi, +pi]` to the nearest endpoint of `self` (non-empty).
pub fn S1Interval::clamp_point(self : S1Interval, p : Double) -> Double {
  let q = if p == -@math.PI { @math.PI } else { p }
  if self.fast_contains(q) {
    return q
  }
  let dlo = positive_distance(q, self.lo)
  let dhi = positive_distance(self.hi, q)
  if dlo < dhi {
    self.lo
  } else {
    self.hi
  }
}

///|
/// Returns the smallest `S1Interval` containing both `self` and `other`.
pub fn S1Interval::union(self : S1Interval, other : S1Interval) -> S1Interval {
  if other.is_empty() {
    return self
  }
  if self.fast_contains(other.lo) {
    if self.fast_contains(other.hi) {
      if self.contains(other) {
        return self
      }
      return S1Interval::full()
    }
    return { lo: self.lo, hi: other.hi, }
  }
  if self.fast_contains(other.hi) {
    return { lo: other.lo, hi: self.hi, }
  }
  if self.is_empty() || other.fast_contains(self.lo) {
    return other
  }
  let dlo = positive_distance(other.hi, self.lo)
  let dhi = positive_distance(self.hi, other.lo)
  if dlo < dhi {
    { lo: other.lo, hi: self.hi, }
  } else {
    { lo: self.lo, hi: other.hi, }
  }
}

///|
/// Returns the smallest `S1Interval` containing the intersection of `self` and `other`.
pub fn S1Interval::intersection(
  self : S1Interval,
  other : S1Interval,
) -> S1Interval {
  if other.is_empty() {
    return S1Interval::empty()
  }
  if self.fast_contains(other.lo) {
    if self.fast_contains(other.hi) {
      if other.length() < self.length() {
        return other
      }
      return self
    }
    return { lo: other.lo, hi: self.hi, }
  }
  if self.fast_contains(other.hi) {
    return { lo: self.lo, hi: other.hi, }
  }
  if other.fast_contains(self.lo) {
    return self
  }
  S1Interval::empty()
}

///|
/// Expands (or shrinks if `margin < 0`) both ends by `margin` radians.
pub fn S1Interval::expanded(self : S1Interval, margin : Double) -> S1Interval {
  if margin >= 0.0 {
    if self.is_empty() {
      return self
    }
    if self.length() + 2.0 * margin + 2.0 * DBL_EPSILON >= 2.0 * @math.PI {
      return S1Interval::full()
    }
  } else {
    if self.is_full() {
      return self
    }
    if self.length() + 2.0 * margin - 2.0 * DBL_EPSILON <= 0.0 {
      return S1Interval::empty()
    }
  }
  let mut lo = remainder_two_pi(self.lo - margin)
  let mut hi = remainder_two_pi(self.hi + margin)
  if lo == -@math.PI {
    lo = @math.PI
  }
  if hi == -@math.PI {
    hi = @math.PI
  }
  { lo, hi, }
}

///|
/// Returns the directed Hausdorff distance from `self` to `other` on `S^1`.
pub fn S1Interval::get_directed_hausdorff_distance(
  self : S1Interval,
  other : S1Interval,
) -> Double {
  if other.contains(self) {
    return 0.0
  }
  if other.is_empty() {
    return @math.PI
  }
  let y_comp_center = other.complement_center()
  if self.contains_point(y_comp_center) {
    return positive_distance(other.hi, y_comp_center)
  }
  let hi_hi = if S1Interval::new(other.hi, y_comp_center).contains_point(
      self.hi,
    ) {
    positive_distance(other.hi, self.hi)
  } else {
    0.0
  }
  let lo_lo = if S1Interval::new(y_comp_center, other.lo).contains_point(
      self.lo,
    ) {
    positive_distance(self.lo, other.lo)
  } else {
    0.0
  }
  Double::max(hi_hi, lo_lo)
}

///|
/// Returns `true` if `self` and `other` agree within `max_error` radians.
pub fn S1Interval::approx_equals(
  self : S1Interval,
  other : S1Interval,
  max_error~ : Double = 1.0e-15,
) -> Bool {
  if self.is_empty() {
    return other.length() <= 2.0 * max_error
  }
  if other.is_empty() {
    return self.length() <= 2.0 * max_error
  }
  if self.is_full() {
    return other.length() >= 2.0 * (@math.PI - max_error)
  }
  if other.is_full() {
    return self.length() >= 2.0 * (@math.PI - max_error)
  }
  remainder_two_pi(other.lo - self.lo).abs() <= max_error &&
  remainder_two_pi(other.hi - self.hi).abs() <= max_error &&
  (self.length() - other.length()).abs() <= 2.0 * max_error
}
