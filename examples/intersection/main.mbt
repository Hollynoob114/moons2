///|
/// Intersect an observation swath with a reporting zone that excludes
/// a smaller region. All three boundaries straddle the antimeridian.
fn main {
  let swath = @moons2.S2Polygon::from_loop(
    @moons2.S2Loop::from_lat_lng_degrees([
      (-12, 177),
      (-12, -177),
      (12, -177),
      (12, 177),
    ]).unwrap(),
  )
  let zone = @moons2.S2Polygon::from_loops([
    @moons2.S2Loop::from_lat_lng_degrees([
      (-9, 172),
      (-9, -172),
      (9, -172),
      (9, 172),
    ]).unwrap(),
    @moons2.S2Loop::from_lat_lng_degrees([
      (-3, 179),
      (-3, -179),
      (3, -179),
      (3, 179),
    ]).unwrap(),
  ]).unwrap()
  let report = swath.intersection(zone).unwrap()
  guard report.num_loops() == 2 &&
    report.loops[1].parent_index == Some(0) &&
    !report.contains_point(@moons2.S2LatLng::from_degrees(0, 180).to_point()) &&
    report.contains_point(@moons2.S2LatLng::from_degrees(0, 178).to_point()) &&
    report.contains_point(@moons2.S2LatLng::from_degrees(0, -178).to_point()) &&
    (report.area() - 0.0294087062976134).abs() < 2.0e-14 else {
    abort("unexpected reporting zone")
  }
  let geojson = @moons2.polygon_to_geojson(report)
  guard geojson.contains("MultiPolygon") else {
    abort("the chart must split at the antimeridian")
  }
  println("Intersection area (sr): " + report.area().to_string())
  println(
    "Reported share of swath (%): " +
    (100.0 * report.area() / swath.area()).to_string(),
  )
  println(geojson)
}
