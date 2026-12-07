///|
/// Spherical latitude-longitude rectangle (`S2LatLngRect`) matching Google S2
/// Geometry (`s2latlng_rect.h` / `s2latlng_rect.cc`), with full support for
/// antimeridian wrap-around (`lng.lo > lng.hi`) and polar regions.

// ============================================================================
// Constructors
// ============================================================================

///|
/// Constructs an `S2LatLngRect` from latitude `R1Interval` and longitude `S1Interval`.
pub fn S2LatLngRect::new(lat : R1Interval, lng : S1Interval) -> S2LatLngRect {
  { lat, lng, }
}

///|
/// Returns the canonical empty `S2LatLngRect`.
pub fn S2LatLngRect::empty() -> S2LatLngRect {
  { lat: R1Interval::empty(), lng: S1Interval::empty(), }
}

///|
/// Returns the canonical full `S2LatLngRect` covering the entire sphere.
pub fn S2LatLngRect::full() -> S2LatLngRect {
  { lat: { lo: -m_pi_2, hi: m_pi_2, }, lng: S1Interval::full(), }
}

///|
/// Returns the degenerate rectangle containing a single valid `S2LatLng` point.
pub fn S2LatLngRect::from_point(p : S2LatLng) -> S2LatLngRect {
  {
    lat: R1Interval::from_point(p.lat.radians),
    lng: S1Interval::from_point(p.lng.radians),
  }
}

///|
/// Returns the minimal `S2LatLngRect` containing both `p1` and `p2`,
/// automatically wrapping across the antimeridian when that arc is shorter.
pub fn S2LatLngRect::from_point_pair(
  p1 : S2LatLng,
  p2 : S2LatLng,
) -> S2LatLngRect {
  {
    lat: R1Interval::from_point_pair(p1.lat.radians, p2.lat.radians),
    lng: S1Interval::from_point_pair(p1.lng.radians, p2.lng.radians),
  }
}

///|
/// Constructs an `S2LatLngRect` from degree bounds `(lat_lo, lng_lo, lat_hi, lng_hi)`.
/// When `lng_lo > lng_hi`, the rectangle wraps eastward across the antimeridian `+/-180 deg`.
/// When `lat_lo > lat_hi`, returns `S2LatLngRect::empty()`.
pub fn S2LatLngRect::from_degrees(
  lat_lo : Double,
  lng_lo : Double,
  lat_hi : Double,
  lng_hi : Double,
) -> S2LatLngRect {
  let lat = R1Interval::new(
    S1Angle::from_degrees(lat_lo).radians,
    S1Angle::from_degrees(lat_hi).radians,
  )
  let lng = S1Interval::new(
    S1Angle::from_degrees(lng_lo).radians,
    S1Angle::from_degrees(lng_hi).radians,
  )
  if lat.is_empty() || lng.is_empty() {
    S2LatLngRect::empty()
  } else {
    { lat, lng, }
  }
}

///|
/// Constructs a rectangle centered at `center` with angular `size` (`(lat_span, lng_span)`).
pub fn S2LatLngRect::from_center_size(
  center : S2LatLng,
  size : S2LatLng,
) -> S2LatLngRect {
  S2LatLngRect::from_point(center).expanded(
    S2LatLng::from_radians(0.5 * size.lat.radians, 0.5 * size.lng.radians),
  )
}

// ============================================================================
// Predicates & Accessors
// ============================================================================

///|
/// Returns `true` if the rectangle satisfies canonical Google S2 invariants.
pub fn S2LatLngRect::is_valid(self : S2LatLngRect) -> Bool {
  self.lat.lo.abs() <= m_pi_2 &&
  self.lat.hi.abs() <= m_pi_2 &&
  self.lng.is_valid() &&
  self.lat.is_empty() == self.lng.is_empty()
}

///|
/// Returns `true` if this rectangle contains no points.
pub fn S2LatLngRect::is_empty(self : S2LatLngRect) -> Bool {
  self.lat.is_empty() || self.lng.is_empty()
}

///|
/// Returns `true` if this rectangle covers the entire unit sphere.
pub fn S2LatLngRect::is_full(self : S2LatLngRect) -> Bool {
  self.lat.lo == -m_pi_2 && self.lat.hi == m_pi_2 && self.lng.is_full()
}

///|
/// Returns `true` if this rectangle is a single point.
pub fn S2LatLngRect::is_point(self : S2LatLngRect) -> Bool {
  self.lat.lo == self.lat.hi && self.lng.lo == self.lng.hi
}

///|
/// Returns the southern latitude bound as `S1Angle`.
pub fn S2LatLngRect::lat_lo(self : S2LatLngRect) -> S1Angle {
  S1Angle::from_radians(self.lat.lo)
}

///|
/// Returns the northern latitude bound as `S1Angle`.
pub fn S2LatLngRect::lat_hi(self : S2LatLngRect) -> S1Angle {
  S1Angle::from_radians(self.lat.hi)
}

///|
/// Returns the western longitude bound as `S1Angle`.
pub fn S2LatLngRect::lng_lo(self : S2LatLngRect) -> S1Angle {
  S1Angle::from_radians(self.lng.lo)
}

///|
/// Returns the eastern longitude bound as `S1Angle`.
pub fn S2LatLngRect::lng_hi(self : S2LatLngRect) -> S1Angle {
  S1Angle::from_radians(self.lng.hi)
}

///|
/// Returns the southwest corner `(lat_lo, lng_lo)`.
pub fn S2LatLngRect::lo(self : S2LatLngRect) -> S2LatLng {
  S2LatLng::from_radians(self.lat.lo, self.lng.lo)
}

///|
/// Returns the northeast corner `(lat_hi, lng_hi)`.
pub fn S2LatLngRect::hi(self : S2LatLngRect) -> S2LatLng {
  S2LatLng::from_radians(self.lat.hi, self.lng.hi)
}

///|
/// Returns the center of this rectangle, properly handling antimeridian wrapping.
pub fn S2LatLngRect::center(self : S2LatLngRect) -> S2LatLng {
  S2LatLng::from_radians(self.lat.center(), self.lng.center())
}

///|
/// Returns the width and height of this rectangle as `(lat_span, lng_span)`.
pub fn S2LatLngRect::size(self : S2LatLngRect) -> S2LatLng {
  S2LatLng::from_radians(self.lat.length(), self.lng.length())
}

///|
/// Returns the exact spherical surface area in steradians:
/// `lng.length() * |sin(lat.hi) - sin(lat.lo)|` (or `0.0` if empty).
pub fn S2LatLngRect::area(self : S2LatLngRect) -> Double {
  if self.is_empty() {
    0.0
  } else {
    self.lng.length() * (@math.sin(self.lat.hi) - @math.sin(self.lat.lo)).abs()
  }
}

///|
/// Returns the true area-weighted 3D centroid of this spherical rectangle
/// matching Google S2 `S2LatLngRect::GetCentroid` (zero vector if empty).
pub fn S2LatLngRect::centroid(self : S2LatLngRect) -> S2Point {
  if self.is_empty() {
    return { x: 0.0, y: 0.0, z: 0.0, }
  }
  let lat_a = self.lat.lo
  let lat_b = self.lat.hi
  let sin_a = @math.sin(lat_a)
  let sin_b = @math.sin(lat_b)
  let lng_len = self.lng.length()
  let z = 0.5 * (sin_b - sin_a) * (sin_b + sin_a) * lng_len
  if self.lng.is_full() {
    return { x: 0.0, y: 0.0, z, }
  }
  let xy_lat = 0.5 *
    (lat_b - lat_a + 0.5 * (@math.sin(2.0 * lat_b) - @math.sin(2.0 * lat_a)))
  let r = 2.0 * @math.sin(0.5 * lng_len) * xy_lat
  let lng_c = self.lng.center()
  { x: r * @math.cos(lng_c), y: r * @math.sin(lng_c), z, }
}

///|
/// Returns `true` if `self` and `other` agree within `max_error` radians.
pub fn S2LatLngRect::approx_equals(
  self : S2LatLngRect,
  other : S2LatLngRect,
  max_error~ : Double = 1.0e-15,
) -> Bool {
  self.lat.approx_equals(other.lat, max_error~) &&
  self.lng.approx_equals(other.lng, max_error~)
}

// ============================================================================
// Containment, Set Operations & Expansion
// ============================================================================

///|
/// Returns `true` if `ll` lies inside or on the boundary of this rectangle.
pub fn S2LatLngRect::contains_lat_lng(
  self : S2LatLngRect,
  ll : S2LatLng,
) -> Bool {
  self.lat.contains_point(ll.lat.radians) &&
  self.lng.contains_point(ll.lng.radians)
}

///|
/// Returns `true` if unit point `p` lies inside or on the boundary of this rectangle.
pub fn S2LatLngRect::contains_point(self : S2LatLngRect, p : S2Point) -> Bool {
  self.contains_lat_lng(S2LatLng::from_point(p))
}

///|
/// Returns `true` if `self` completely contains `other`.
pub fn S2LatLngRect::contains_rect(
  self : S2LatLngRect,
  other : S2LatLngRect,
) -> Bool {
  self.lat.contains(other.lat) && self.lng.contains(other.lng)
}

///|
/// Returns `true` if the interior of `self` contains `other`.
pub fn S2LatLngRect::interior_contains_rect(
  self : S2LatLngRect,
  other : S2LatLngRect,
) -> Bool {
  self.lat.interior_contains(other.lat) && self.lng.interior_contains(other.lng)
}

///|
/// Returns `true` if `self` and `other` share at least one point.
pub fn S2LatLngRect::intersects_rect(
  self : S2LatLngRect,
  other : S2LatLngRect,
) -> Bool {
  self.lat.intersects(other.lat) && self.lng.intersects(other.lng)
}

///|
/// Returns `true` if the interior of `self` intersects `other`.
pub fn S2LatLngRect::interior_intersects_rect(
  self : S2LatLngRect,
  other : S2LatLngRect,
) -> Bool {
  self.lat.interior_intersects(other.lat) &&
  self.lng.interior_intersects(other.lng)
}

///|
/// Returns the smallest `S2LatLngRect` containing both `self` and `other`.
pub fn S2LatLngRect::union(
  self : S2LatLngRect,
  other : S2LatLngRect,
) -> S2LatLngRect {
  { lat: self.lat.union(other.lat), lng: self.lng.union(other.lng), }
}

///|
/// Returns the intersection of `self` and `other` (canonical empty if disjoint).
pub fn S2LatLngRect::intersection(
  self : S2LatLngRect,
  other : S2LatLngRect,
) -> S2LatLngRect {
  let lat = self.lat.intersection(other.lat)
  let lng = self.lng.intersection(other.lng)
  if lat.is_empty() || lng.is_empty() {
    S2LatLngRect::empty()
  } else {
    { lat, lng, }
  }
}

///|
/// Returns the smallest `S2LatLngRect` containing both `self` and `ll`.
pub fn S2LatLngRect::add_lat_lng(
  self : S2LatLngRect,
  ll : S2LatLng,
) -> S2LatLngRect {
  {
    lat: self.lat.add_point(ll.lat.radians),
    lng: self.lng.add_point(ll.lng.radians),
  }
}

///|
/// Returns the smallest `S2LatLngRect` containing both `self` and unit point `p`.
pub fn S2LatLngRect::add_point(
  self : S2LatLngRect,
  p : S2Point,
) -> S2LatLngRect {
  self.add_lat_lng(S2LatLng::from_point(p))
}

///|
/// Expands (or shrinks if negative) latitude by `margin.lat` and longitude by
/// `margin.lng`, clamping latitude to `[-pi/2, +pi/2]` and wrapping longitude.
pub fn S2LatLngRect::expanded(
  self : S2LatLngRect,
  margin : S2LatLng,
) -> S2LatLngRect {
  let lat = self.lat.expanded(margin.lat.radians)
  let lng = self.lng.expanded(margin.lng.radians)
  if lat.is_empty() || lng.is_empty() {
    S2LatLngRect::empty()
  } else {
    let clamped_lat = lat.intersection({ lo: -m_pi_2, hi: m_pi_2, })
    if clamped_lat.is_empty() {
      S2LatLngRect::empty()
    } else {
      { lat: clamped_lat, lng, }
    }
  }
}

///|
/// Expands (or shrinks if negative) this rectangle to include all points within
/// spherical angular `distance` of it, accounting for meridian convergence near poles.
pub fn S2LatLngRect::expanded_by_distance(
  self : S2LatLngRect,
  distance : S1Angle,
) -> S2LatLngRect {
  if self.is_empty() {
    return S2LatLngRect::empty()
  }
  if distance.radians >= 0.0 {
    let d = distance.radians
    if d >= @math.PI {
      return S2LatLngRect::full()
    }
    let lat_lo = Double::max(-m_pi_2, self.lat.lo - d)
    let lat_hi = Double::min(m_pi_2, self.lat.hi + d)
    if lat_lo <= -m_pi_2 || lat_hi >= m_pi_2 || self.lng.is_full() {
      return { lat: { lo: lat_lo, hi: lat_hi, }, lng: S1Interval::full(), }
    }
    let max_abs_lat = Double::max(self.lat.lo.abs(), self.lat.hi.abs())
    let sin_d = @math.sin(d)
    let cos_lat = @math.cos(max_abs_lat)
    let lng = if sin_d >= cos_lat || cos_lat <= 0.0 {
      S1Interval::full()
    } else {
      let d_lng = @math.asin(Double::min(1.0, sin_d / cos_lat))
      self.lng.expanded(d_lng + 2.0 * DBL_EPSILON)
    }
    { lat: { lo: lat_lo, hi: lat_hi, }, lng, }
  } else {
    let d = -distance.radians
    let lat = self.lat.expanded(-d)
    if lat.is_empty() {
      return S2LatLngRect::empty()
    }
    if self.lng.is_full() {
      return { lat, lng: S1Interval::full(), }
    }
    let max_abs_lat = Double::max(lat.lo.abs(), lat.hi.abs())
    let sin_d = @math.sin(d)
    let cos_lat = @math.cos(max_abs_lat)
    if sin_d >= cos_lat || cos_lat <= 0.0 {
      return S2LatLngRect::empty()
    }
    let d_lng = @math.asin(Double::min(1.0, sin_d / cos_lat))
    let lng = self.lng.expanded(-d_lng)
    if lng.is_empty() {
      S2LatLngRect::empty()
    } else {
      { lat, lng, }
    }
  }
}

// ============================================================================
// Bounds & S2Cell Predicates
// ============================================================================

///|
/// Returns a tight bounding `S2Cap` for this rectangle matching Google S2
/// `S2LatLngRect::GetCapBound`.
pub fn S2LatLngRect::get_cap_bound(self : S2LatLngRect) -> S2Cap {
  if self.is_empty() {
    return S2Cap::empty()
  }
  let (pole_z, pole_angle) = if self.lat.lo + self.lat.hi > 0.0 {
    (1.0, m_pi_2 - self.lat.lo)
  } else {
    (-1.0, m_pi_2 + self.lat.hi)
  }
  let pole_cap = S2Cap::from_center_angle(
    { x: 0.0, y: 0.0, z: pole_z, },
    S1Angle::from_radians(pole_angle),
  )
  // When longitude span is at most pi, the farthest point from the center is one
  // of the 4 rectangle corners.
  let lng_len = self.lng.length()
  if lng_len <= @math.PI {
    let mut mid_cap = S2Cap::from_point(self.center().to_point())
    mid_cap = mid_cap.add_point(
      S2LatLng::from_radians(self.lat.lo, self.lng.lo).to_point(),
    )
    mid_cap = mid_cap.add_point(
      S2LatLng::from_radians(self.lat.lo, self.lng.hi).to_point(),
    )
    mid_cap = mid_cap.add_point(
      S2LatLng::from_radians(self.lat.hi, self.lng.lo).to_point(),
    )
    mid_cap = mid_cap.add_point(
      S2LatLng::from_radians(self.lat.hi, self.lng.hi).to_point(),
    )
    mid_cap = {
      center: mid_cap.center,
      radius: mid_cap.radius.plus_error(
        mid_cap.radius.get_s2_point_constructor_max_error(),
      ),
    }
    if mid_cap.height() < pole_cap.height() {
      return mid_cap
    }
  }
  pole_cap
}

///|
/// Returns `self` as its own bounding rectangle.
pub fn S2LatLngRect::get_rect_bound(self : S2LatLngRect) -> S2LatLngRect {
  self
}

///|
/// Returns `true` if `self` completely contains `cell` using exact `cell.get_rect_bound()`.
pub fn S2LatLngRect::contains_cell(self : S2LatLngRect, cell : S2Cell) -> Bool {
  self.contains_rect(cell.get_rect_bound())
}

///|
/// Returns `true` if `self` may intersect `cell` using exact `cell.get_rect_bound()`.
pub fn S2LatLngRect::may_intersect(self : S2LatLngRect, cell : S2Cell) -> Bool {
  self.intersects_rect(cell.get_rect_bound())
}

///|
/// Returns a small covering of `S2CellId`s via `get_cap_bound().get_cell_union_bound()`.
pub fn S2LatLngRect::get_cell_union_bound(
  self : S2LatLngRect,
) -> Array[S2CellId] {
  self.get_cap_bound().get_cell_union_bound()
}

// ============================================================================
// S2Region Implementation
// ============================================================================

///|
pub impl S2Region for S2LatLngRect with fn contains_point(self, p) {
  self.contains_point(p)
}

///|
pub impl S2Region for S2LatLngRect with fn contains_cell(self, cell) {
  self.contains_cell(cell)
}

///|
pub impl S2Region for S2LatLngRect with fn may_intersect(self, cell) {
  self.may_intersect(cell)
}

///|
pub impl S2Region for S2LatLngRect with fn get_cap_bound(self) {
  self.get_cap_bound()
}

///|
pub impl S2Region for S2LatLngRect with fn get_rect_bound(self) {
  self.get_rect_bound()
}

///|
pub impl S2Region for S2LatLngRect with fn get_cell_union_bound(self) {
  self.get_cell_union_bound()
}
