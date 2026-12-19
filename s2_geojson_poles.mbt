///|
fn is_polar_vertex(p : S2Point) -> Bool {
  p.x == 0.0 && p.y == 0.0
}

///|
/// Return the sign of a pole strictly inside a meridian arc. Opposite
/// meridians alone do not determine whether the short arc goes north or south.
fn interior_meridian_pole(a : S2Point, b : S2Point) -> Double {
  if a.x * b.x + a.y * b.y >= 0.0 {
    return 0.0
  }
  let n = robust_cross_prod(a, b)
  if n.z.abs() > 8.0 * DBL_EPSILON * n.norm() {
    return 0.0
  }
  if a.z + b.z > 0.0 {
    1.0
  } else {
    -1.0
  }
}

///|
/// Only a strictly interior pole requires a full-width chart cap. Semi-open
/// containment arbitrarily assigns an exact boundary pole to one side.
fn chart_contains_pole(ring : S2Loop, pole : S2Point) -> Bool {
  if !ring.contains_point(pole) {
    return false
  }
  for i, a in ring.vertices {
    if a == pole || interior_meridian_pole(a, ring.vertex(i + 1)) == pole.z {
      return false
    }
  }
  true
}

///|
/// In a left-interior ring longitude decreases across the north edge of
/// the chart and increases across the south edge. Keep individual steps
/// short enough for unwrapping, including a reflex angle at the pole.
fn append_pole_edge(
  points : Array[(Double, Double)],
  from_lng : Double,
  to_lng : Double,
  sign : Double,
) -> Unit {
  let mut delta = to_lng - from_lng
  if sign > 0.0 && delta > 0.0 {
    delta -= 360.0
  } else if sign < 0.0 && delta < 0.0 {
    delta += 360.0
  }
  let lat = if sign > 0.0 { 90.0 } else { -90.0 }
  points.push((from_lng, lat))
  let steps = if delta.abs() < 180.0 { 1 } else { 3 }
  for i = 1; i < steps; i = i + 1 {
    points.push((from_lng + delta * i.to_double() / steps.to_double(), lat))
  }
  points.push((to_lng, lat))
}
