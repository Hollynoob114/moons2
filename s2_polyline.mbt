///|
/// An ordered path of shortest great-circle arcs on the unit sphere.
/// Prefix lengths are private so caller mutations cannot invalidate them.
#derive(Debug)
pub struct S2Polyline {
  priv points : Array[S2Point]
  priv prefix : Array[Double]
}

///|
/// A closest point on the original path, before any clipping.
#derive(Eq, Debug)
pub struct S2PolylineProjection {
  point : S2Point
  distance_radians : Double
  edge_id : Int32
  t_edge : Double
  t_line : Double
}

///|
fn arc_length(a : S2Point, b : S2Point) -> Double {
  if a == b {
    0.0
  } else if a.sub(b).norm2() < 1024.0 * DBL_EPSILON * DBL_EPSILON {
    close_direction_angle(a, b)
  } else {
    @math.atan2(a.sub(b).cross(a.add(b)).norm(), 2.0 * a.dot(b))
  }
}

///|
/// Copies the input. Repeated vertices keep their original edge indices.
pub fn S2Polyline::from_points(
  points : Array[S2Point],
) -> Result[S2Polyline, S2Error] {
  let vertices = match checked_polyline_vertices(points) {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let prefix = Array::make(vertices.length(), 0.0)
  let mut correction = 0.0
  for i = 1; i < vertices.length(); i = i + 1 {
    let length = arc_length(vertices[i - 1], vertices[i])
    if length == 0.0 {
      prefix[i] = prefix[i - 1]
      continue
    }
    let delta = length - correction
    let sum = prefix[i - 1] + delta
    correction = sum - prefix[i - 1] - delta
    prefix[i] = sum
  }
  Ok({ points: vertices, prefix, })
}

///|
/// Evaluate small offsets from the nearest axis. In particular cos(90°)
/// must be zero: its residual otherwise rotates an almost antipodal arc.
fn path_sin_cos(degrees : Double) -> (Double, Double) {
  let absolute = degrees.abs()
  let acute = if absolute > 90.0 { 180.0 - absolute } else { absolute }
  let reduced = if acute > 45.0 { 90.0 - acute } else { acute }
  let radians = reduced * (@math.PI / 180.0)
  let s = @math.sin(radians)
  let c = @math.cos(radians)
  let (sine, cosine) = if acute > 45.0 { (c, s) } else { (s, c) }
  (
    if degrees < 0.0 {
      -sine
    } else {
      sine
    },
    if absolute > 90.0 {
      -cosine
    } else {
      cosine
    },
  )
}

///|
fn path_position(lat : Double, lng : Double) -> S2Point {
  let (z, radius) = path_sin_cos(lat)
  let (s, c) = path_sin_cos(lng)
  { x: radius * c, y: radius * s, z, }
}

///|
fn path_positions(
  coordinates : Array[(Double, Double)],
) -> Result[Array[S2Point], S2Error] {
  let points : Array[S2Point] = []
  for i, pair in coordinates {
    let (lat, lng) = pair
    if !lat.is_finite() || !lng.is_finite() {
      return Err(NonFiniteValue)
    }
    if lat.abs() > 90.0 || lng.abs() > 180.0 {
      return Err(InvalidCoordinates)
    }
    if i > 0 {
      let (prev_lat, prev_lng) = coordinates[i - 1]
      if are_geographic_antipodes(prev_lat, prev_lng, lat, lng) {
        return Err(AntipodalEdge(i - 1))
      }
    }
    points.push(path_position(lat, lng))
  }
  Ok(points)
}

///|
/// Native pairs are (latitude, longitude) in degrees. Both seam labels
/// identify the same point. Longitude at either pole is immaterial.
pub fn S2Polyline::from_lat_lng_degrees(
  coordinates : Array[(Double, Double)],
) -> Result[S2Polyline, S2Error] {
  match path_positions(coordinates) {
    Err(e) => Err(e)
    Ok(points) => S2Polyline::from_points(points)
  }
}

///|
pub fn S2Polyline::num_vertices(self : S2Polyline) -> Int32 {
  self.points.length()
}

///|
pub fn S2Polyline::vertex(self : S2Polyline, i : Int32) -> S2Point {
  self.points[i]
}

///|
pub fn S2Polyline::to_shape(self : S2Polyline) -> S2Shape {
  PolylineShape(self.points.copy())
}

///|
pub fn S2Polyline::length_radians(self : S2Polyline) -> Double {
  self.prefix.last().unwrap_or(0.0)
}

///|
pub fn S2Polyline::length_km(self : S2Polyline) -> Double {
  self.length_radians() * EARTH_RADIUS_KM
}

///|
/// Rotate around the robust normal. This avoids division by sin(length)
/// when a pair is almost antipodal or very close together.
fn point_along_arc(
  a : S2Point,
  b : S2Point,
  distance : Double,
  length : Double,
) -> S2Point {
  if distance <= 0.0 {
    return a
  }
  if distance >= length {
    return b
  }
  let normal = robust_cross_prod(a, b).normalize()
  let (start, tangent, angle) = if distance <= length * 0.5 {
    (a, normal.cross(a), distance)
  } else {
    (b, b.cross(normal), length - distance)
  }
  start.mul(@math.cos(angle)).add(tangent.mul(@math.sin(angle))).normalize()
}

///|
/// Fraction of cumulative arc length. Clamp finite values to [0, 1].
/// Empty paths and non-finite fractions have no interpolated point.
pub fn S2Polyline::interpolate(
  self : S2Polyline,
  fraction : Double,
) -> S2Point? {
  let n = self.points.length()
  if n == 0 || !fraction.is_finite() {
    return None
  }
  if fraction <= 0.0 || self.length_radians() == 0.0 {
    return Some(self.points[0])
  }
  if fraction >= 1.0 {
    return Some(self.points[n - 1])
  }
  let target = fraction * self.length_radians()
  let mut lo = 0
  let mut hi = n - 1
  while hi - lo > 1 {
    let mid = lo + (hi - lo) / 2
    if self.prefix[mid] < target {
      lo = mid
    } else {
      hi = mid
    }
  }
  Some(
    point_along_arc(
      self.points[lo],
      self.points[hi],
      target - self.prefix[lo],
      self.prefix[hi] - self.prefix[lo],
    ),
  )
}

///|
fn S2Polyline::fraction_at(
  self : S2Polyline,
  edge : Int32,
  t : Double,
) -> Double {
  let length = self.length_radians()
  if length == 0.0 {
    return 0.0
  }
  let start = self.prefix[edge]
  let end = self.prefix[edge + 1]
  if t >= 1.0 {
    end / length
  } else {
    (start + (end - start) * t) / length
  }
}

///|
/// For a query almost normal to the great circle, recover the direction
/// of the foot before rounding the two cross products to a unit vector.
fn projection_foot(
  x : S2Point,
  a : S2Point,
  b : S2Point,
  n : S2Point,
) -> S2Point {
  let tangent = n.cross(x)
  if tangent.norm2() > 1.0e-12 * n.norm2() {
    return tangent.cross(n).normalize()
  }
  let normal = dyadic_cross(a, b)
  let query = (
    dyadic_from_double(x.x),
    dyadic_from_double(x.y),
    dyadic_from_double(x.z),
  )
  let foot = dyadic_cross_dyadic(dyadic_cross_dyadic(normal, query), normal)
  dyadic_vec_to_s2point(foot).normalize()
}

///|
/// An endpoint chord and an interior perpendicular can differ by a few
/// rounding units at a shared vertex. Scale the tie window by distance so
/// a positive distance never wins against an exact hit.
fn path_closer(a : Double, b : Double) -> Bool {
  b - a > 4.0 * DBL_EPSILON * b
}

///|
/// Closed-arc projection. A distance tie retains the first edge and
/// then its earliest point. A singleton has edge_id -1.
pub fn S2Polyline::project(
  self : S2Polyline,
  x : S2Point,
) -> Result[S2PolylineProjection?, S2Error] {
  if !x.is_finite() {
    return Err(NonFiniteValue)
  }
  if !x.is_unit() {
    return Err(NonUnitVector)
  }
  let count = self.points.length()
  if count == 0 {
    return Ok(None)
  }
  if count == 1 {
    let point = self.points[0]
    return Ok(
      Some({
        point,
        distance_radians: arc_length(x, point),
        edge_id: -1,
        t_edge: 0.0,
        t_line: 0.0,
      }),
    )
  }
  let mut best = 0
  let mut distance = 4.0
  for i = 0; i + 1 < count; i = i + 1 {
    let d = point_to_edge_distance_radians(
      x,
      self.points[i],
      self.points[i + 1],
    )
    if path_closer(d, distance) {
      distance = d
      best = i
      if d == 0.0 {
        break
      }
    }
  }
  let a = self.points[best]
  let b = self.points[best + 1]
  let length = arc_length(a, b)
  let (point, t_edge) = if length == 0.0 || x == a {
    (a, 0.0)
  } else if x == b {
    (b, 1.0)
  } else {
    let normal = robust_cross_prod(a, b)
    if projection_inside(x, a, b, normal) {
      let foot = if distance == 0.0 {
        x
      } else {
        projection_foot(x, a, b, normal)
      }
      let offset = arc_length(a, foot)
      let threshold = Double::min(4.0 * DBL_EPSILON, length * 1.0e-10)
      if offset <= threshold && !path_closer(distance, arc_length(x, a)) {
        (a, 0.0)
      } else if b.sub(foot).norm() <= threshold &&
        !path_closer(distance, arc_length(x, b)) {
        (b, 1.0)
      } else {
        (foot, Double::min(1.0, offset / length))
      }
    } else if !path_closer(arc_length(x, b), arc_length(x, a)) {
      (a, 0.0)
    } else {
      (b, 1.0)
    }
  }
  Ok(
    Some({
      point,
      distance_radians: distance,
      edge_id: best,
      t_edge,
      t_line: self.fraction_at(best, t_edge),
    }),
  )
}
