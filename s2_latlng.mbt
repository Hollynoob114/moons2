///|
/// Latitude/longitude coordinates (`S2LatLng`) on the unit sphere `S^2`.

///|
/// Constructs an `S2LatLng` from latitude and longitude in radians.
pub fn S2LatLng::from_radians(lat : Double, lng : Double) -> S2LatLng {
  { lat: S1Angle::from_radians(lat), lng: S1Angle::from_radians(lng), }
}

///|
/// Constructs an `S2LatLng` from latitude and longitude in degrees.
pub fn S2LatLng::from_degrees(lat : Double, lng : Double) -> S2LatLng {
  { lat: S1Angle::from_degrees(lat), lng: S1Angle::from_degrees(lng), }
}

///|
/// Constructs an `S2LatLng` from `S1Angle` components.
pub fn S2LatLng::from_angles(lat : S1Angle, lng : S1Angle) -> S2LatLng {
  { lat, lng, }
}

///|
/// Returns the canonical invalid `S2LatLng` (`(pi, 2*pi)`).
pub fn S2LatLng::invalid() -> S2LatLng {
  S2LatLng::from_radians(@math.PI, 2.0 * @math.PI)
}

///|
/// Converts a 3D point on (or direction toward) `S^2` into `S2LatLng`,
/// canonicalizing `-0.0` to `+0.0` per Google S2 `S2LatLng::Latitude/Longitude`.
pub fn S2LatLng::from_point(p : S2Point) -> S2LatLng {
  let lat = @math.atan2(p.z + 0.0, (p.x * p.x + p.y * p.y).sqrt())
  let lng = @math.atan2(p.y + 0.0, p.x + 0.0)
  S2LatLng::from_radians(lat, lng)
}

///|
/// Converts this `S2LatLng` into a unit `S2Point` on `S^2`.
/// Does NOT canonicalize `+/-180 deg` prior to evaluation so `sin(+pi)` and
/// `sin(-pi)` preserve exact Google S2 antimeridian cell assignment.
pub fn S2LatLng::to_point(self : S2LatLng) -> S2Point {
  if self.lat.radians.abs() == m_pi_2 && self.lng.radians.is_finite() {
    return { x: 0.0, y: 0.0, z: if self.lat.radians > 0 { 1.0 } else { -1.0 }, }
  }
  self.cell_direction()
}

///|
/// A one-ulp change in sin or cos can select a different cube face or leaf.
/// Round each function of the original binary64 angles the same way on
/// every target. Keep the existing XYZ tie rule and full grid resolution.
fn S2LatLng::cell_direction(self : S2LatLng) -> S2Point {
  let phi = self.lat.radians
  let theta = self.lng.radians
  let cos_phi = @correctly_rounded.cos(phi)
  {
    x: @correctly_rounded.cos(theta) * cos_phi,
    y: @correctly_rounded.sin(theta) * cos_phi,
    z: @correctly_rounded.sin(phi),
  }
}

///|
/// Returns latitude in radians.
pub fn S2LatLng::lat_radians(self : S2LatLng) -> Double {
  self.lat.radians
}

///|
/// Returns longitude in radians.
pub fn S2LatLng::lng_radians(self : S2LatLng) -> Double {
  self.lng.radians
}

///|
/// Returns latitude in degrees.
pub fn S2LatLng::lat_degrees(self : S2LatLng) -> Double {
  self.lat.degrees()
}

///|
/// Returns longitude in degrees.
pub fn S2LatLng::lng_degrees(self : S2LatLng) -> Double {
  self.lng.degrees()
}

///|
/// Returns `true` if `|lat| <= pi/2` and `|lng| <= pi` (and both finite).
pub fn S2LatLng::is_valid(self : S2LatLng) -> Bool {
  self.lat.radians.abs() <= m_pi_2 && self.lng.radians.abs() <= @math.PI
}

///|
/// Clamps latitude to `[-pi/2, +pi/2]` and wraps longitude into `[-pi, +pi]`
/// via exact IEEE-754 `remainder(lng, 2*pi)`, returning `S2LatLng::invalid()`
/// if either coordinate is non-finite.
pub fn S2LatLng::normalized(self : S2LatLng) -> S2LatLng {
  if !self.lat.radians.is_finite() || !self.lng.radians.is_finite() {
    return S2LatLng::invalid()
  }
  let lat = Double::max(-m_pi_2, Double::min(m_pi_2, self.lat.radians))
  let lng = ieee_remainder_two_pi(self.lng.radians)
  S2LatLng::from_radians(lat, lng)
}

///|
/// Returns the great-circle angular distance between two valid `S2LatLng`s
/// using the exact Google S2 Haversine formula (`2 * asin(sqrt(min(1, x)))`).
pub fn S2LatLng::get_distance(self : S2LatLng, other : S2LatLng) -> S1Angle {
  let lat1 = self.lat.radians
  let lat2 = other.lat.radians
  let lng1 = self.lng.radians
  let lng2 = other.lng.radians
  if lat1.abs() == m_pi_2 || lat2.abs() == m_pi_2 {
    return S1Angle::from_radians((lat2 - lat1).abs())
  }
  let dlat = @math.sin(0.5 * (lat2 - lat1))
  let dlng = @math.sin(0.5 * (lng2 - lng1))
  let x = dlat * dlat + dlng * dlng * @math.cos(lat1) * @math.cos(lat2)
  S1Angle::from_radians(2.0 * @math.asin(Double::min(1.0, x).sqrt()))
}

///|
/// Returns `true` if both latitude and longitude differ by at most `max_error` radians.
pub fn S2LatLng::approx_equals(
  self : S2LatLng,
  other : S2LatLng,
  max_error~ : Double = 1.0e-15,
) -> Bool {
  (self.lat.radians - other.lat.radians).abs() <= max_error &&
  (self.lng.radians - other.lng.radians).abs() <= max_error
}
