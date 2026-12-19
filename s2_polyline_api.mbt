///|
/// This contract uses short great-circle edges, not the straight
/// longitude/latitude chart segments of GeoJSON.
const CLIP_RING_POSITIONS : Int32 = 512

///|
fn path_coordinate(value : Json) -> Result[(Double, Double), S2Error] {
  guard value is Array(pair) && pair.length() == 2 else {
    return Err(InvalidCoordinates)
  }
  match parse_lat_lng_pair_strict(value, true) {
    Ok(position) => Ok(position)
    Err(_) => Err(InvalidCoordinates)
  }
}

///|
fn path_coordinates(
  values : Array[Json],
) -> Result[Array[(Double, Double)], S2Error] {
  let pairs : Array[(Double, Double)] = []
  for value in values {
    match path_coordinate(value) {
      Ok(position) => pairs.push(position)
      Err(e) => return Err(e)
    }
  }
  Ok(pairs)
}

///|
/// The bridge accepts one simple shell followed by disjoint, strictly
/// interior holes. In particular, a vertex on another edge is invalid
/// even when the symbolic crossing test puts it just outside.
fn has_ring_contact(rings : Array[S2Loop]) -> Bool {
  for r, ring in rings {
    for i = 0; i < ring.num_vertices(); i = i + 1 {
      let a = ring.vertex(i)
      let b = ring.vertex(i + 1)
      let normal = robust_cross_prod(a, b).normalize()
      for k, other in rings {
        for j, p in other.vertices {
          if r == k && (j == i || j == (i + 1) % ring.num_vertices()) {
            continue
          }
          if arc_contact(p, a, b, normal) {
            return true
          }
        }
      }
    }
  }
  false
}

///|
fn parse_clip_polygon(value : Json) -> Result[S2Polygon, S2Error] {
  guard value is Array(rings) else { return Err(InvalidCoordinates) }
  if rings.is_empty() {
    return Ok(S2Polygon::empty())
  }
  if rings.length() > CLIP_RING_POSITIONS / 4 {
    return Err(ResourceLimit)
  }
  let mut count = 0
  let loops : Array[S2Loop] = []
  for ring in rings {
    guard ring is Array(values) && values.length() >= 4 else {
      return Err(InvalidCoordinates)
    }
    count += values.length()
    if count > CLIP_RING_POSITIONS {
      return Err(ResourceLimit)
    }
    let pairs = match path_coordinates(values) {
      Ok(v) => v
      Err(e) => return Err(e)
    }
    let points = match path_positions(pairs) {
      Ok(v) => v
      Err(e) => return Err(e)
    }
    if points.pop() != Some(points[0]) {
      return Err(InvalidCoordinates)
    }
    for i, p in points {
      if p.add(points[(i + 1) % points.length()]).norm() <= 3.0 * DBL_EPSILON {
        return Err(AntipodalEdge(i))
      }
    }
    let raw = match S2Loop::from_points(points) {
      Ok(v) => v
      Err(e) => return Err(e)
    }
    let area = raw.area()
    if (area - 2.0 * @math.PI).abs() <= 16.0 * DBL_EPSILON {
      return Err(InvalidLoopNesting)
    }
    let normalized = if area > 2.0 * @math.PI { raw.invert() } else { raw }
    if normalized.area() <= 0.0 {
      return Err(InvalidLoopNesting)
    }
    loops.push(normalized)
  }
  if has_ring_contact(loops) {
    return Err(InvalidLoopNesting)
  }
  let (nested, order) = match
    build_nested_hierarchy(loops, MAX_POLYGON_LOOPS, CLIP_RING_POSITIONS) {
    Ok(result) => result
    Err(e) => return Err(e)
  }
  if order[0] != 0 {
    return Err(InvalidLoopNesting)
  }
  for i = 1; i < nested.length(); i = i + 1 {
    if nested[i].depth != 1 {
      return Err(InvalidLoopNesting)
    }
  }
  Ok({ loops: nested, })
}

///|
fn path_point_json(p : S2Point) -> Json {
  let ll = S2LatLng::from_point(p)
  json_coord(ll.lng_degrees(), ll.lat_degrees())
}

///|
fn path_projection_json(projection : S2PolylineProjection) -> Json {
  let result : Map[String, Json] = Map([])
  result["coordinates"] = path_point_json(projection.point)
  result["distance_radians"] = Json::number(projection.distance_radians)
  result["edge_id"] = Json::number(projection.edge_id.to_double())
  result["t_edge"] = Json::number(projection.t_edge)
  result["t_line"] = Json::number(projection.t_line)
  Json::object(result)
}

///|
fn path_clip_json(clip : S2PolylineClip) -> Json {
  let result : Map[String, Json] = Map([])
  result["coordinates"] = Json::array(clip.points.map(path_point_json))
  result["t_start"] = Json::number(clip.t_start)
  result["t_end"] = Json::number(clip.t_end)
  Json::object(result)
}

///|
fn path_error(e : S2Error) -> String {
  match e {
    ResourceLimit =>
      api_error_json(
        "polyline query exceeds resource budget",
        error_code="ResourceLimit",
      )
    AntipodalEdge(_) =>
      api_error_json("antipodal edge", error_code="InvalidInput")
    InvalidLoopNesting | SelfIntersection(_, _) | DuplicateVertex(_) =>
      api_error_json(
        "invalid polygon rings or nesting",
        error_code="InvalidInput",
      )
    _ => api_error_json("invalid coordinates", error_code="InvalidInput")
  }
}

///|
/// Return length and optional interpolation, projection and clipped fragments.
/// All input pairs are [longitude, latitude] in degrees.
pub fn api_polyline_query(json_request : String) -> String {
  if json_request.length() > MAX_GEOJSON_BYTES ||
    json_exceeds_depth(json_request, MAX_GEOJSON_NESTING_DEPTH) {
    return path_error(ResourceLimit)
  }
  let root = @json.parse(json_request) catch {
    _ =>
      return api_error_json("invalid JSON request", error_code="InvalidInput")
  }
  guard root is Object(obj) && obj.get("coordinates") is Some(Array(values)) else {
    return api_error_json(
      "coordinates must be an array",
      error_code="InvalidInput",
    )
  }
  if values.length() > MAX_POLYLINE_POINTS {
    return path_error(ResourceLimit)
  }
  let closed = match obj.get("boundary") {
    None | Some(String("closed")) => true
    Some(String("open")) => false
    _ =>
      return api_error_json(
        "boundary must be open or closed",
        error_code="InvalidInput",
      )
  }
  let fraction = match req_opt_num_strict(obj, "interpolate") {
    Ok(v) => v
    Err(msg) => return api_error_json(msg, error_code="InvalidInput")
  }
  let coordinates = match path_coordinates(values) {
    Ok(v) => v
    Err(e) => return path_error(e)
  }
  let line = match S2Polyline::from_lat_lng_degrees(coordinates) {
    Ok(v) => v
    Err(e) => return path_error(e)
  }
  let result : Map[String, Json] = Map([])
  result["ok"] = Json::boolean(true)
  result["length_radians"] = Json::number(line.length_radians())
  result["length_km"] = Json::number(line.length_km())
  if fraction is Some(t) {
    result["interpolated"] = match line.interpolate(t) {
      None => Json::null()
      Some(p) => path_point_json(p)
    }
  }
  if obj.get("point") is Some(value) {
    let (lat, lng) = match path_coordinate(value) {
      Ok(v) => v
      Err(e) => return path_error(e)
    }
    result["nearest"] = match line.project(path_position(lat, lng)) {
      Ok(None) => Json::null()
      Ok(Some(projection)) => path_projection_json(projection)
      Err(e) => return path_error(e)
    }
  }
  if obj.get("clip_polygon") is Some(value) {
    let polygon = match parse_clip_polygon(value) {
      Ok(v) => v
      Err(e) => return path_error(e)
    }
    result["clips"] = match line.clip(polygon, closed~) {
      Ok(clips) => Json::array(clips.map(path_clip_json))
      Err(e) => return path_error(e)
    }
  }
  Json::object(result).stringify()
}
