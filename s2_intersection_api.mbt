///|
/// The native output retains short great-circle edges. Each component
/// starts with its shell, followed by its direct children in reverse
/// orientation. Keep the first point when reversing a hole.
fn intersection_polygons_json(polygon : S2Polygon) -> Json {
  let components : Array[Json] = []
  for i, entry in polygon.loops {
    if (entry.depth & 1) != 0 {
      continue
    }
    let rings : Array[Json] = []
    for j = i; j < polygon.num_loops(); j = j + 1 {
      let child = polygon.loops[j]
      if j != i && child.depth <= entry.depth {
        break
      }
      if j == i || child.parent_index == Some(i) {
        let points = overlay_ring_points(child.ring, reverse=j != i)
        let coordinates = points.map(path_point_json)
        coordinates.push(coordinates[0])
        rings.push(Json::array(coordinates))
      }
    }
    components.push(Json::array(rings))
  }
  Json::array(components)
}

///|
fn boolean_error(e : S2Error) -> String {
  match e {
    ResourceLimit =>
      api_error_json(
        "polygon operation exceeds resource budget",
        error_code="ResourceLimit",
      )
    AntipodalEdge(_) =>
      api_error_json("antipodal edge", error_code="InvalidInput")
    _ =>
      api_error_json(
        "invalid polygon rings or nesting",
        error_code="InvalidInput",
      )
  }
}

///|
/// A chart can split a shell or join a seam-crossing hole to its shell.
/// Counting rings therefore cannot detect a lost component. Require a
/// chart witness for every original vertex, including those of tiny holes.
/// The grid is used only for checking output, never for snapping geometry.
fn chart_key(lng : Double, lat : Double) -> (Int64, Int64) {
  let lon = if lat.abs() == 90.0 {
    0.0
  } else if (lng.abs() - 180.0).abs() < 1.0e-12 {
    180.0
  } else {
    lng
  }
  ((lon * 1.0e11).round().to_int64(), (lat * 1.0e11).round().to_int64())
}

///|
fn intersection_chart_check(
  polygon : S2Polygon,
  geojson : Json,
) -> Result[Unit, S2Error] {
  if polygon.is_empty() {
    return Ok(())
  }
  guard geojson is Object(feature) &&
    feature.get("geometry") is Some(Object(geometry)) &&
    geometry.get("coordinates") is Some(Array(raw)) else {
    return Err(InvalidCoordinates)
  }
  let charts = if geometry.get("type") is Some(String("Polygon")) {
    [Json::array(raw)]
  } else {
    raw
  }
  let seen : Map[(Int64, Int64), Unit] = Map([])
  let mut budget = 32768
  for chart in charts {
    guard chart is Array(rings) else { return Err(InvalidCoordinates) }
    for ring in rings {
      guard ring is Array(points) else { return Err(InvalidCoordinates) }
      budget -= points.length()
      if budget < 0 {
        return Err(ResourceLimit)
      }
      for point in points {
        guard point is Array(pair) &&
          pair.length() == 2 &&
          pair[0] is Number(lng, ..) &&
          pair[1] is Number(lat, ..) else {
          return Err(InvalidCoordinates)
        }
        seen[chart_key(lng, lat)] = ()
      }
    }
  }
  for entry in polygon.loops {
    for p in entry.ring.vertices {
      let ll = S2LatLng::from_point(p)
      let (x, y) = chart_key(ll.lng_degrees(), ll.lat_degrees())
      // Latitude is unchanged by chart unwrapping. Longitude can move
      // by a few ulps when adding or subtracting a full turn.
      if !seen.contains((x, y)) &&
        !seen.contains((x - 1L, y)) &&
        !seen.contains((x + 1L, y)) {
        return Err(InvalidCoordinates)
      }
    }
  }
  Ok(())
}

///|
/// Return the two-dimensional intersection of short-arc polygon rings.
/// Other operations are rejected explicitly to allow capability detection.
pub fn api_polygon_boolean(json_request : String) -> String {
  if json_request.length() > MAX_GEOJSON_BYTES ||
    json_exceeds_depth(json_request, MAX_GEOJSON_NESTING_DEPTH) {
    return boolean_error(ResourceLimit)
  }
  let root = @json.parse(json_request) catch {
    _ =>
      return api_error_json("invalid JSON request", error_code="InvalidInput")
  }
  guard root is Object(obj) && obj.get("operation") is Some(String(operation)) else {
    return api_error_json(
      "operation must be a string",
      error_code="InvalidInput",
    )
  }
  if operation != "intersection" {
    return api_error_json(
      "only intersection is supported",
      error_code="UnsupportedOperation",
    )
  }
  guard obj.get("a") is Some(a_input) && obj.get("b") is Some(b_input) else {
    return api_error_json("a and b are required", error_code="InvalidInput")
  }
  let a = match parse_clip_polygon(a_input) {
    Ok(v) => v
    Err(e) => return boolean_error(e)
  }
  let b = match parse_clip_polygon(b_input) {
    Ok(v) => v
    Err(e) => return boolean_error(e)
  }
  let polygon = match intersect_regions(a, b) {
    Ok(v) => v
    Err(ResourceLimit) => return boolean_error(ResourceLimit)
    Err(_) =>
      return api_error_json(
        "intersection boundary cannot be resolved",
        error_code="TopologyError",
      )
  }
  let geojson = polygon_to_geojson_json(polygon)
  match intersection_chart_check(polygon, geojson) {
    Ok(_) => ()
    Err(ResourceLimit) => return boolean_error(ResourceLimit)
    Err(_) =>
      return api_error_json(
        "intersection is below GeoJSON resolution",
        error_code="TopologyError",
      )
  }
  let area_a = a.area()
  let area = polygon.area()
  let response : Map[String, Json] = Map([])
  response["ok"] = Json::boolean(true)
  response["polygons"] = intersection_polygons_json(polygon)
  response["area_a_sr"] = Json::number(area_a)
  response["area_b_sr"] = Json::number(b.area())
  response["area_sr"] = Json::number(area)
  response["delta_a_sr"] = Json::number(area - area_a)
  response["geojson"] = geojson
  let json = Json::object(response).stringify()
  if json.length() > MAX_GEOJSON_BYTES {
    return boolean_error(ResourceLimit)
  }
  json
}
