///|
/// A synthetic equatorial flight crosses a monitored zone and a gap in
/// the zone. Longitude decreases numerically at the antimeridian.
fn main {
  let route = @moons2.S2Polyline::from_lat_lng_degrees([
    (0, 174),
    (0, 179),
    (0, -179),
    (0, -174),
  ]).unwrap()
  let zone = @moons2.S2Polygon::from_loops([
    @moons2.S2Loop::from_lat_lng_degrees([
      (-4, 176),
      (-4, -176),
      (4, -176),
      (4, 176),
    ]).unwrap(),
    @moons2.S2Loop::from_lat_lng_degrees([
      (-1, 179),
      (-1, -179),
      (1, -179),
      (1, 179),
    ]).unwrap(),
  ]).unwrap()
  let aircraft = @moons2.S2LatLng::from_degrees(1, 180).to_point()
  let nearest = route.project(aircraft).unwrap().unwrap()
  let parts = route.clip(zone).unwrap()
  // The midpoint lies in the gap. The two monitored spans each cover 3°.
  guard parts.length() == 2 &&
    nearest.edge_id == 1 &&
    (nearest.t_line - 0.5).abs() < 1.0e-12 &&
    !zone.contains_point(route.interpolate(0.5).unwrap()) else {
    abort("inconsistent antimeridian route")
  }
  println("Route length (km): " + route.length_km().to_string())
  println("Nearest route fraction: " + nearest.t_line.to_string())
  let mut monitored = 0.0
  for part in parts {
    let entry = part.t_start * route.length_km()
    let exit = part.t_end * route.length_km()
    monitored += exit - entry
    println(
      "Monitored interval (km): " +
      entry.to_string() +
      " to " +
      exit.to_string(),
    )
  }
  guard (monitored / route.length_km() - 0.5).abs() < 1.0e-12 else {
    abort("unexpected distance inside the zone")
  }
  println("Total monitored distance (km): " + monitored.to_string())
}
