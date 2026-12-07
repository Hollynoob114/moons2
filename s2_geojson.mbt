///|
/// Standard RFC 7946 GeoJSON exporter and parser for MoonS2 regions (`S2Cell`,
/// `S2CellUnion`, `S2Cap`, `S2LatLngRect`, `S2Loop`, `S2Polygon`), with clean
/// antimeridian-safe `+/-180 deg` splitting and `[lng, lat]` coordinate order.

///|
const EARTH_RADIUS_KM : Double = 6371.01

///|
const STERADIANS_TO_KM2 : Double = EARTH_RADIUS_KM * EARTH_RADIUS_KM

///|
/// Formats a `UInt64` as a 16-character zero-padded lowercase hex string.
fn u64_to_hex16(v : UInt64) -> String {
  let digits = "0123456789abcdef"
  let buf = StringBuilder()
  for shift = 60; shift >= 0; shift = shift - 4 {
    let nib = ((v >> shift) & 0xfUL).to_int()
    buf.write_char(digits.code_unit_at(nib).to_int().unsafe_to_char())
  }
  buf.to_string()
}

///|
fn json_coord(lng_deg : Double, lat_deg : Double) -> Json {
  Json::array([Json::number(lng_deg), Json::number(lat_deg)])
}

///|
fn json_ring(pts : Array[(Double, Double)]) -> Json {
  let arr : Array[Json] = []
  for i = 0; i < pts.length(); i = i + 1 {
    let (lng, lat) = pts[i]
    arr.push(json_coord(lng, lat))
  }
  if pts.length() > 0 {
    let (lng0, lat0) = pts[0]
    let (lng_last, lat_last) = pts[pts.length() - 1]
    if lng0 != lng_last || lat0 != lat_last {
      arr.push(json_coord(lng0, lat0))
    }
  }
  Json::array(arr)
}

///|
/// Clips a 2D polygon `(x, y)` against half-plane `x <= bound` (if `keep_le`)
/// or `x >= bound` (if `!keep_le`) using Sutherland-Hodgman clipping.
fn clip_ring_x(
  ring : Array[(Double, Double)],
  bound : Double,
  keep_le : Bool,
) -> Array[(Double, Double)] {
  let n = ring.length()
  if n < 3 {
    return []
  }
  let out : Array[(Double, Double)] = []
  for i = 0; i < n; i = i + 1 {
    let (x1, y1) = ring[i]
    let (x2, y2) = ring[(i + 1) % n]
    let in1 = if keep_le { x1 <= bound } else { x1 >= bound }
    let in2 = if keep_le { x2 <= bound } else { x2 >= bound }
    if in1 && in2 {
      out.push((x2, y2))
    } else if in1 && !in2 {
      let dx = x2 - x1
      if dx.abs() > 1.0e-15 {
        let t = (bound - x1) / dx
        out.push((bound, y1 + t * (y2 - y1)))
      }
    } else if !in1 && in2 {
      let dx = x2 - x1
      if dx.abs() > 1.0e-15 {
        let t = (bound - x1) / dx
        out.push((bound, y1 + t * (y2 - y1)))
      }
      out.push((x2, y2))
    }
  }
  out
}

///|
fn shift_ring_x(
  ring : Array[(Double, Double)],
  delta_x : Double,
) -> Array[(Double, Double)] {
  let out : Array[(Double, Double)] = []
  for i = 0; i < ring.length(); i = i + 1 {
    let (x, y) = ring[i]
    out.push((x + delta_x, y))
  }
  out
}

///|
/// Unwraps a closed ring of `(lng_deg, lat_deg)` points continuously and splits
/// across `+/-180 deg` when a non-polar ring straddles the antimeridian so every
/// emitted RFC 7946 coordinate stays within `[-180, 180]` without jump artifacts.
fn split_antimeridian_ring(
  raw : Array[(Double, Double)],
) -> Array[Array[(Double, Double)]] {
  let n = raw.length()
  if n < 3 {
    return []
  }
  // Unwrap consecutive longitudes so each step is in [-180, +180].
  let unwrapped : Array[(Double, Double)] = []
  let mut cur_lng = raw[0].0
  unwrapped.push((cur_lng, raw[0].1))
  let mut min_x = cur_lng
  let mut max_x = cur_lng
  for i = 1; i < n; i = i + 1 {
    let (lng, lat) = raw[i]
    let mut d = lng - cur_lng
    while d > 180.0 {
      d = d - 360.0
    }
    while d < -180.0 {
      d = d + 360.0
    }
    cur_lng = cur_lng + d
    if cur_lng < min_x {
      min_x = cur_lng
    }
    if cur_lng > max_x {
      max_x = cur_lng
    }
    unwrapped.push((cur_lng, lat))
  }
  // Check closing step for polar wrap (total winding ~ +/-360 deg).
  let mut closing_d = raw[0].0 - cur_lng
  while closing_d > 180.0 {
    closing_d = closing_d - 360.0
  }
  while closing_d < -180.0 {
    closing_d = closing_d + 360.0
  }
  let end_lng = cur_lng + closing_d
  let total_delta = (end_lng - raw[0].0).abs()
  if total_delta > 180.0 {
    // Polar-encircling ring: normalize each longitude cleanly to [-180, 180].
    let norm : Array[(Double, Double)] = []
    for i = 0; i < n; i = i + 1 {
      let mut lng = raw[i].0
      let lat = raw[i].1
      while lng > 180.0 {
        lng = lng - 360.0
      }
      while lng < -180.0 {
        lng = lng + 360.0
      }
      norm.push((lng, lat))
    }
    return [norm]
  }
  // Non-polar ring staying inside [-180, 180].
  if min_x >= -180.0 && max_x <= 180.0 {
    return [unwrapped]
  }
  // Non-polar ring crossing +180 or -180: clip cleanly at the antimeridian.
  let parts : Array[Array[(Double, Double)]] = []
  if max_x > 180.0 {
    let west_part = clip_ring_x(unwrapped, 180.0, true)
    let east_part = shift_ring_x(clip_ring_x(unwrapped, 180.0, false), -360.0)
    if west_part.length() >= 3 {
      parts.push(west_part)
    }
    if east_part.length() >= 3 {
      parts.push(east_part)
    }
  } else if min_x < -180.0 {
    let east_part = clip_ring_x(unwrapped, -180.0, false)
    let west_part = shift_ring_x(clip_ring_x(unwrapped, -180.0, true), 360.0)
    if west_part.length() >= 3 {
      parts.push(west_part)
    }
    if east_part.length() >= 3 {
      parts.push(east_part)
    }
  }
  if parts.length() == 0 {
    [raw]
  } else {
    parts
  }
}

///|
fn rings_to_geojson_geometry(parts : Array[Array[(Double, Double)]]) -> Json {
  if parts.length() == 0 {
    Json::null()
  } else if parts.length() == 1 {
    let geom : Map[String, Json] = Map([])
    geom["type"] = Json::string("Polygon")
    geom["coordinates"] = Json::array([json_ring(parts[0])])
    Json::object(geom)
  } else {
    let polys : Array[Json] = []
    for i = 0; i < parts.length(); i = i + 1 {
      polys.push(Json::array([json_ring(parts[i])]))
    }
    let geom : Map[String, Json] = Map([])
    geom["type"] = Json::string("MultiPolygon")
    geom["coordinates"] = Json::array(polys)
    Json::object(geom)
  }
}

///|
fn make_feature_json(geometry : Json, properties : Map[String, Json]) -> Json {
  let feat : Map[String, Json] = Map([])
  feat["type"] = Json::string("Feature")
  feat["properties"] = Json::object(properties)
  feat["geometry"] = geometry
  Json::object(feat)
}

///|
fn make_feature_collection_json(features : Array[Json]) -> Json {
  let fc : Map[String, Json] = Map([])
  fc["type"] = Json::string("FeatureCollection")
  fc["features"] = Json::array(features)
  Json::object(fc)
}

// ============================================================================
// Exporters (Json + String)
// ============================================================================

///|
/// Builds a GeoJSON `Feature` (`Json`) for a single `S2Cell` with antimeridian-safe
/// polygon geometry and rich S2 metadata properties.
pub fn cell_to_geojson_feature_json(cell : S2Cell) -> Json {
  let raw : Array[(Double, Double)] = []
  for k = 0; k < 4; k = k + 1 {
    let ll = S2LatLng::from_point(cell.get_vertex(k))
    raw.push((ll.lng_degrees(), ll.lat_degrees()))
  }
  let parts = split_antimeridian_ring(raw)
  let area_sr = cell.exact_area()
  let props : Map[String, Json] = Map([])
  props["token"] = Json::string(cell.id.to_token())
  props["id_hex"] = Json::string(u64_to_hex16(cell.id.value))
  props["face"] = Json::number(cell.face.to_double())
  props["level"] = Json::number(cell.level.to_double())
  props["area_sr"] = Json::number(area_sr)
  props["area_km2"] = Json::number(area_sr * STERADIANS_TO_KM2)
  make_feature_json(rings_to_geojson_geometry(parts), props)
}

///|
/// Exports a single `S2Cell` as an RFC 7946 GeoJSON `Feature` string.
pub fn cell_to_geojson_feature(cell : S2Cell) -> String {
  cell_to_geojson_feature_json(cell).stringify()
}

///|
/// Builds a GeoJSON `FeatureCollection` (`Json`) for an array of `S2CellId`s.
pub fn cells_to_geojson_json(cells : Array[S2CellId]) -> Json {
  let features : Array[Json] = []
  for i = 0; i < cells.length(); i = i + 1 {
    let id = cells[i]
    if id.is_valid() {
      features.push(cell_to_geojson_feature_json(S2Cell::from_id(id)))
    }
  }
  make_feature_collection_json(features)
}

///|
/// Exports an array of `S2CellId`s as an RFC 7946 GeoJSON `FeatureCollection` string.
pub fn cells_to_geojson(cells : Array[S2CellId]) -> String {
  cells_to_geojson_json(cells).stringify()
}

///|
/// Builds a GeoJSON `FeatureCollection` (`Json`) for an `S2CellUnion`.
pub fn cell_union_to_geojson_json(union : S2CellUnion) -> Json {
  cells_to_geojson_json(union.cells)
}

///|
/// Exports an `S2CellUnion` as an RFC 7946 GeoJSON `FeatureCollection` string.
pub fn cell_union_to_geojson(union : S2CellUnion) -> String {
  cell_union_to_geojson_json(union).stringify()
}

///|
/// Samples `segments` evenly spaced boundary points on the circle of `cap` in CCW order.
fn sample_cap_ring_degrees(
  cap : S2Cap,
  segments : Int32,
) -> Array[(Double, Double)] {
  let n = if segments < 8 { 8 } else { segments }
  let c = cap.center
  let r = cap.radius.radians()
  let cos_r = @math.cos(r)
  let sin_r = @math.sin(r)
  let u = c.ortho()
  let v = c.cross(u).normalize()
  let pts : Array[(Double, Double)] = []
  let step = 2.0 * @math.PI / n.to_double()
  for i = 0; i < n; i = i + 1 {
    let theta = i.to_double() * step
    let dir = u.mul(@math.cos(theta)).add(v.mul(@math.sin(theta)))
    let pt = c.mul(cos_r).add(dir.mul(sin_r)).normalize()
    let ll = S2LatLng::from_point(pt)
    pts.push((ll.lng_degrees(), ll.lat_degrees()))
  }
  pts
}

///|
/// Builds an RFC 7946 GeoJSON `Feature` (`Json`) approximating `cap`.
pub fn cap_to_geojson_json(cap : S2Cap, segments~ : Int32 = 64) -> Json {
  let props : Map[String, Json] = Map([])
  props["kind"] = Json::string("s2_cap")
  props["area_sr"] = Json::number(cap.area())
  props["area_km2"] = Json::number(cap.area() * STERADIANS_TO_KM2)
  if cap.is_empty() {
    return make_feature_json(Json::null(), props)
  }
  let center_ll = S2LatLng::from_point(cap.center)
  props["center_lat"] = Json::number(center_ll.lat_degrees())
  props["center_lng"] = Json::number(center_ll.lng_degrees())
  props["radius_radians"] = Json::number(cap.radius.radians())
  props["radius_km"] = Json::number(cap.radius.radians() * EARTH_RADIUS_KM)
  if cap.is_full() {
    let full_ring : Array[(Double, Double)] = [
      (-180.0, -90.0),
      (180.0, -90.0),
      (180.0, 90.0),
      (-180.0, 90.0),
    ]
    return make_feature_json(rings_to_geojson_geometry([full_ring]), props)
  }
  let raw = sample_cap_ring_degrees(cap, segments)
  let parts = split_antimeridian_ring(raw)
  make_feature_json(rings_to_geojson_geometry(parts), props)
}

///|
/// Exports an `S2Cap` as an RFC 7946 GeoJSON `Feature` string.
pub fn cap_to_geojson(cap : S2Cap, segments~ : Int32 = 64) -> String {
  cap_to_geojson_json(cap, segments~).stringify()
}

///|
/// Builds an antimeridian-safe RFC 7946 GeoJSON `Feature` (`Json`) for an `S2LatLngRect`.
pub fn rect_to_geojson_json(rect : S2LatLngRect) -> Json {
  let props : Map[String, Json] = Map([])
  props["kind"] = Json::string("s2_rect")
  props["area_sr"] = Json::number(rect.area())
  props["area_km2"] = Json::number(rect.area() * STERADIANS_TO_KM2)
  if rect.is_empty() {
    return make_feature_json(Json::null(), props)
  }
  let lat_lo = rect.lat_lo().degrees()
  let lat_hi = rect.lat_hi().degrees()
  let lng_lo = rect.lng_lo().degrees()
  let lng_hi = rect.lng_hi().degrees()
  props["lat_lo"] = Json::number(lat_lo)
  props["lng_lo"] = Json::number(lng_lo)
  props["lat_hi"] = Json::number(lat_hi)
  props["lng_hi"] = Json::number(lng_hi)
  props["antimeridian_wrap"] = Json::boolean(rect.lng.is_inverted())
  if rect.lng.is_inverted() {
    let p1 : Array[(Double, Double)] = [
      (lng_lo, lat_lo),
      (180.0, lat_lo),
      (180.0, lat_hi),
      (lng_lo, lat_hi),
    ]
    let p2 : Array[(Double, Double)] = [
      (-180.0, lat_lo),
      (lng_hi, lat_lo),
      (lng_hi, lat_hi),
      (-180.0, lat_hi),
    ]
    make_feature_json(rings_to_geojson_geometry([p1, p2]), props)
  } else {
    let p : Array[(Double, Double)] = [
      (lng_lo, lat_lo),
      (lng_hi, lat_lo),
      (lng_hi, lat_hi),
      (lng_lo, lat_hi),
    ]
    make_feature_json(rings_to_geojson_geometry([p]), props)
  }
}

///|
/// Exports an `S2LatLngRect` as an antimeridian-safe RFC 7946 GeoJSON `Feature` string.
pub fn rect_to_geojson(rect : S2LatLngRect) -> String {
  rect_to_geojson_json(rect).stringify()
}

///|
fn loop_ring_degrees(ring : S2Loop) -> Array[(Double, Double)] {
  let pts : Array[(Double, Double)] = []
  for i = 0; i < ring.vertices.length(); i = i + 1 {
    let ll = S2LatLng::from_point(ring.vertices[i])
    pts.push((ll.lng_degrees(), ll.lat_degrees()))
  }
  pts
}

///|
/// Builds an antimeridian-safe RFC 7946 GeoJSON `Feature` (`Json`) for an `S2Loop`.
pub fn loop_to_geojson_json(ring : S2Loop) -> Json {
  let props : Map[String, Json] = Map([])
  props["kind"] = Json::string("s2_loop")
  props["num_vertices"] = Json::number(ring.num_vertices().to_double())
  props["area_sr"] = Json::number(ring.area())
  props["area_km2"] = Json::number(ring.area() * STERADIANS_TO_KM2)
  match ring.kind {
    EmptyLoop => make_feature_json(Json::null(), props)
    FullLoop => {
      let full_ring : Array[(Double, Double)] = [
        (-180.0, -90.0),
        (180.0, -90.0),
        (180.0, 90.0),
        (-180.0, 90.0),
      ]
      make_feature_json(rings_to_geojson_geometry([full_ring]), props)
    }
    VertexLoop => {
      let parts = split_antimeridian_ring(loop_ring_degrees(ring))
      make_feature_json(rings_to_geojson_geometry(parts), props)
    }
  }
}

///|
/// Exports an `S2Loop` as an RFC 7946 GeoJSON `Feature` string.
pub fn loop_to_geojson(ring : S2Loop) -> String {
  loop_to_geojson_json(ring).stringify()
}

///|
/// Builds an RFC 7946 GeoJSON `Feature` (`Json`) for an `S2Polygon` (preserving
/// outer shells as CCW rings and direct child holes as CW rings per RFC 7946).
pub fn polygon_to_geojson_json(polygon : S2Polygon) -> Json {
  let props : Map[String, Json] = Map([])
  props["kind"] = Json::string("s2_polygon")
  props["num_loops"] = Json::number(polygon.num_loops().to_double())
  props["area_sr"] = Json::number(polygon.area())
  props["area_km2"] = Json::number(polygon.area() * STERADIANS_TO_KM2)
  if polygon.is_empty() {
    return make_feature_json(Json::null(), props)
  }
  let poly_coords : Array[Json] = []
  let n = polygon.loops.length()
  for i = 0; i < n; i = i + 1 {
    let nl = polygon.loops[i]
    if (nl.depth & 1) == 0 {
      // Even-depth shell: collect shell ring + all direct odd-depth child holes (reversed to CW).
      let shell_parts = split_antimeridian_ring(loop_ring_degrees(nl.ring))
      let holes : Array[Json] = []
      for j = i + 1; j < n; j = j + 1 {
        let child = polygon.loops[j]
        match child.parent_index {
          Some(p) if p == i => {
            let cw_ring = child.ring.invert()
            let hole_parts = split_antimeridian_ring(loop_ring_degrees(cw_ring))
            for k = 0; k < hole_parts.length(); k = k + 1 {
              holes.push(json_ring(hole_parts[k]))
            }
          }
          _ => ()
        }
      }
      if shell_parts.length() == 1 {
        let rings : Array[Json] = [json_ring(shell_parts[0])]
        for h = 0; h < holes.length(); h = h + 1 {
          rings.push(holes[h])
        }
        poly_coords.push(Json::array(rings))
      } else {
        for s = 0; s < shell_parts.length(); s = s + 1 {
          poly_coords.push(Json::array([json_ring(shell_parts[s])]))
        }
      }
    }
  }
  let geometry : Json = if poly_coords.length() == 0 {
    Json::null()
  } else if poly_coords.length() == 1 {
    let g : Map[String, Json] = Map([])
    g["type"] = Json::string("Polygon")
    g["coordinates"] = poly_coords[0]
    Json::object(g)
  } else {
    let g : Map[String, Json] = Map([])
    g["type"] = Json::string("MultiPolygon")
    g["coordinates"] = Json::array(poly_coords)
    Json::object(g)
  }
  make_feature_json(geometry, props)
}

///|
/// Exports an `S2Polygon` as an RFC 7946 GeoJSON `Feature` string.
pub fn polygon_to_geojson(polygon : S2Polygon) -> String {
  polygon_to_geojson_json(polygon).stringify()
}

// ============================================================================
// RFC 7946 GeoJSON Parsers (Point, Polygon, MultiPolygon, Feature, FeatureCollection)
// ============================================================================

///|
fn json_get_field(obj : Map[String, Json], key : String) -> Json? {
  obj.get(key)
}

///|
fn parse_geojson_position(j : Json) -> Result[S2Point, S2Error] {
  match j {
    Array(coords) => {
      if coords.length() < 2 {
        return Err(InvalidCoordinates)
      }
      let lng = match coords[0] {
        Number(v, ..) => v
        _ => return Err(InvalidCoordinates)
      }
      let lat = match coords[1] {
        Number(v, ..) => v
        _ => return Err(InvalidCoordinates)
      }
      if !lat.is_finite() || !lng.is_finite() {
        return Err(NonFiniteValue)
      }
      if lat < -90.0 || lat > 90.0 || lng < -360.0 || lng > 360.0 {
        return Err(InvalidCoordinates)
      }
      Ok(S2LatLng::from_degrees(lat, lng).to_point())
    }
    _ => Err(InvalidCoordinates)
  }
}

///|
fn parse_geojson_linear_ring(j : Json) -> Result[Array[S2Point], S2Error] {
  match j {
    Array(items) => {
      let pts : Array[S2Point] = []
      for i = 0; i < items.length(); i = i + 1 {
        let p = match parse_geojson_position(items[i]) {
          Ok(pt) => pt
          Err(e) => return Err(e)
        }
        // Skip consecutive duplicate vertices.
        if pts.length() == 0 || pts[pts.length() - 1] != p {
          pts.push(p)
        }
      }
      // Drop RFC 7946 closing vertex matching the opening vertex.
      if pts.length() > 1 && pts[pts.length() - 1] == pts[0] {
        let _ = pts.pop()
      }
      if pts.length() < 3 {
        Err(InvalidCoordinates)
      } else {
        Ok(pts)
      }
    }
    _ => Err(InvalidCoordinates)
  }
}

///|
fn unwrap_geojson_geometry(root : Json) -> Result[Json, S2Error] {
  match root {
    Object(obj) =>
      match json_get_field(obj, "type") {
        Some(String("Feature")) =>
          match json_get_field(obj, "geometry") {
            Some(geom) => Ok(geom)
            None => Err(InvalidCoordinates)
          }
        Some(String(_)) => Ok(root)
        _ => Err(InvalidCoordinates)
      }
    _ => Err(InvalidCoordinates)
  }
}

///|
/// Parses a GeoJSON `Point` (or `Feature` wrapping a `Point`) into a unit `S2Point`.
pub fn parse_geojson_point(geojson : String) -> Result[S2Point, S2Error] {
  let root = @json.parse(geojson) catch { _ => return Err(InvalidCoordinates) }
  let geom = match unwrap_geojson_geometry(root) {
    Ok(g) => g
    Err(e) => return Err(e)
  }
  match geom {
    Object(obj) =>
      match (json_get_field(obj, "type"), json_get_field(obj, "coordinates")) {
        (Some(String("Point")), Some(coords)) => parse_geojson_position(coords)
        _ => Err(InvalidCoordinates)
      }
    _ => Err(InvalidCoordinates)
  }
}

///|
/// Parses a GeoJSON `Polygon` (outer ring) or `Feature` wrapping a `Polygon`
/// into an `S2Loop`.
pub fn parse_geojson_loop(geojson : String) -> Result[S2Loop, S2Error] {
  let root = @json.parse(geojson) catch { _ => return Err(InvalidCoordinates) }
  let geom = match unwrap_geojson_geometry(root) {
    Ok(g) => g
    Err(e) => return Err(e)
  }
  match geom {
    Object(obj) =>
      match (json_get_field(obj, "type"), json_get_field(obj, "coordinates")) {
        (Some(String("Polygon")), Some(Array(rings))) => {
          if rings.length() == 0 {
            return Ok(S2Loop::empty())
          }
          let pts = match parse_geojson_linear_ring(rings[0]) {
            Ok(p) => p
            Err(e) => return Err(e)
          }
          S2Loop::from_points(pts)
        }
        _ => Err(InvalidCoordinates)
      }
    _ => Err(InvalidCoordinates)
  }
}

///|
fn collect_polygon_loops_from_geom(
  geom : Json,
  out : Array[S2Loop],
) -> Result[Unit, S2Error] {
  match geom {
    Null => Ok(())
    Object(obj) =>
      match json_get_field(obj, "type") {
        Some(String("Polygon")) =>
          match json_get_field(obj, "coordinates") {
            Some(Array(rings)) => {
              for r = 0; r < rings.length(); r = r + 1 {
                let pts = match parse_geojson_linear_ring(rings[r]) {
                  Ok(p) => p
                  Err(e) => return Err(e)
                }
                let raw_loop = match S2Loop::from_points(pts) {
                  Ok(l) => l
                  Err(e) => return Err(e)
                }
                out.push(raw_loop.normalize())
              }
              Ok(())
            }
            _ => Err(InvalidCoordinates)
          }
        Some(String("MultiPolygon")) =>
          match json_get_field(obj, "coordinates") {
            Some(Array(polys)) => {
              for p = 0; p < polys.length(); p = p + 1 {
                match polys[p] {
                  Array(rings) =>
                    for r = 0; r < rings.length(); r = r + 1 {
                      let pts = match parse_geojson_linear_ring(rings[r]) {
                        Ok(pt_arr) => pt_arr
                        Err(e) => return Err(e)
                      }
                      let raw_loop = match S2Loop::from_points(pts) {
                        Ok(l) => l
                        Err(e) => return Err(e)
                      }
                      out.push(raw_loop.normalize())
                    }
                  _ => return Err(InvalidCoordinates)
                }
              }
              Ok(())
            }
            _ => Err(InvalidCoordinates)
          }
        Some(String("Feature")) =>
          match json_get_field(obj, "geometry") {
            Some(inner) => collect_polygon_loops_from_geom(inner, out)
            None => Err(InvalidCoordinates)
          }
        Some(String("FeatureCollection")) =>
          match json_get_field(obj, "features") {
            Some(Array(feats)) => {
              for i = 0; i < feats.length(); i = i + 1 {
                match collect_polygon_loops_from_geom(feats[i], out) {
                  Ok(_) => ()
                  Err(e) => return Err(e)
                }
              }
              Ok(())
            }
            _ => Err(InvalidCoordinates)
          }
        _ => Err(InvalidCoordinates)
      }
    _ => Err(InvalidCoordinates)
  }
}

///|
/// Parses a GeoJSON `Polygon`, `MultiPolygon`, `Feature`, or `FeatureCollection`
/// into a validated nested `S2Polygon`.
pub fn parse_geojson_polygon(geojson : String) -> Result[S2Polygon, S2Error] {
  let root = @json.parse(geojson) catch { _ => return Err(InvalidCoordinates) }
  let loops : Array[S2Loop] = []
  match collect_polygon_loops_from_geom(root, loops) {
    Ok(_) => S2Polygon::from_loops(loops)
    Err(e) => Err(e)
  }
}
