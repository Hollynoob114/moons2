///|
/// High-level single-round-trip JSON API (`api_inspect_point`, `api_cover_query`)
/// tailored for `bridge/bridge.mbt`, `web/studio.js`, and CLI integrations.

///|
/// Formats a `UInt64` as a 64-character binary string (`MSB..LSB`).
fn u64_to_bin64(v : UInt64) -> String {
  let buf = StringBuilder()
  for bit = 63; bit >= 0; bit = bit - 1 {
    if ((v >> bit) & 1UL) != 0UL {
      buf.write_char('1')
    } else {
      buf.write_char('0')
    }
  }
  buf.to_string()
}

///|
fn bit_slice(bin64 : String, start : Int32, len : Int32) -> String {
  let buf = StringBuilder()
  for i = 0; i < len; i = i + 1 {
    buf.write_char(bin64.code_unit_at(start + i).to_int().unsafe_to_char())
  }
  buf.to_string()
}

///|
fn api_error_json(message : String) -> String {
  let obj : Map[String, Json] = Map([])
  obj["ok"] = Json::boolean(false)
  obj["error"] = Json::string(message)
  Json::object(obj).stringify()
}

///|
fn cell_summary_json(id : S2CellId) -> (Json, (Double, Double), Double) {
  let cell = S2Cell::from_id(id)
  let center_ll = id.to_lat_lng()
  let c_lng = center_ll.lng_degrees()
  let c_lat = center_ll.lat_degrees()
  let verts : Array[Json] = []
  for k = 0; k < 4; k = k + 1 {
    let ll = S2LatLng::from_point(cell.get_vertex(k))
    verts.push(json_coord(ll.lng_degrees(), ll.lat_degrees()))
  }
  let area_km2 = cell.exact_area() * STERADIANS_TO_KM2
  let obj : Map[String, Json] = Map([])
  obj["token"] = Json::string(id.to_token())
  obj["id_hex"] = Json::string(u64_to_hex16(id.value))
  obj["face"] = Json::number(cell.face.to_double())
  obj["level"] = Json::number(cell.level.to_double())
  obj["area_km2"] = Json::number(area_km2)
  obj["center"] = json_coord(c_lng, c_lat)
  obj["vertices"] = Json::array(verts)
  (Json::object(obj), (c_lng, c_lat), area_km2)
}

///|
/// Inspects the S2 cell containing `(lat, lng)` (degrees) at `level` (`0..30`).
///
/// Returns a JSON string with:
/// - `ok`, `token`, `id_hex`, `binary`, `bits: { face, hilbert, sentinel, trailing_zeros }`
/// - `face`, `level`, `area_sr`, `area_km2`
/// - `center: [lng, lat]`, `vertices: [[lng, lat], ...]`
/// - `edge_neighbors` (4 tokens), `all_neighbors` (7 at cube corners or 8 elsewhere).
pub fn api_inspect_point(lat : Double, lng : Double, level : Int32) -> String {
  if !lat.is_finite() || !lng.is_finite() {
    return api_error_json("non-finite coordinates")
  }
  if lat < -90.0 || lat > 90.0 {
    return api_error_json("latitude out of range [-90, 90]")
  }
  if level < 0 || level > MAX_CELL_LEVEL {
    return api_error_json("level out of range [0, 30]")
  }
  let leaf = S2CellId::from_lat_lng(S2LatLng::from_degrees(lat, lng))
  let id = leaf.parent(level)
  let cell = S2Cell::from_id(id)
  let area_sr = cell.exact_area()
  let area_km2 = area_sr * STERADIANS_TO_KM2
  let center_ll = id.to_lat_lng()
  let verts : Array[Json] = []
  for k = 0; k < 4; k = k + 1 {
    let ll = S2LatLng::from_point(cell.get_vertex(k))
    verts.push(json_coord(ll.lng_degrees(), ll.lat_degrees()))
  }
  let edge_nbrs = id.edge_neighbors()
  let edge_arr : Array[Json] = []
  for i = 0; i < edge_nbrs.length(); i = i + 1 {
    edge_arr.push(Json::string(edge_nbrs[i].to_token()))
  }
  let all_nbrs = id.all_neighbors(level)
  let all_arr : Array[Json] = []
  for i = 0; i < all_nbrs.length(); i = i + 1 {
    all_arr.push(Json::string(all_nbrs[i].to_token()))
  }
  let bin64 = u64_to_bin64(id.value)
  let hilbert_len = 2 * level
  let bits : Map[String, Json] = Map([])
  bits["face"] = Json::string(bit_slice(bin64, 0, 3))
  bits["hilbert"] = Json::string(bit_slice(bin64, 3, hilbert_len))
  bits["sentinel"] = Json::string(bit_slice(bin64, 3 + hilbert_len, 1))
  bits["trailing_zeros"] = Json::string(
    bit_slice(bin64, 4 + hilbert_len, 60 - hilbert_len),
  )
  let obj : Map[String, Json] = Map([])
  obj["ok"] = Json::boolean(true)
  obj["token"] = Json::string(id.to_token())
  obj["id_hex"] = Json::string(u64_to_hex16(id.value))
  obj["binary"] = Json::string(bin64)
  obj["bits"] = Json::object(bits)
  obj["face"] = Json::number(cell.face.to_double())
  obj["level"] = Json::number(level.to_double())
  obj["area_sr"] = Json::number(area_sr)
  obj["area_km2"] = Json::number(area_km2)
  obj["center"] = json_coord(center_ll.lng_degrees(), center_ll.lat_degrees())
  obj["vertices"] = Json::array(verts)
  obj["edge_neighbors"] = Json::array(edge_arr)
  obj["all_neighbors"] = Json::array(all_arr)
  Json::object(obj).stringify()
}

// ============================================================================
// api_cover_query Helpers
// ============================================================================

///|
fn req_num(obj : Map[String, Json], key : String) -> Double? {
  match obj.get(key) {
    Some(Number(v, ..)) => if v.is_finite() { Some(v) } else { None }
    _ => None
  }
}

///|
fn req_int(obj : Map[String, Json], key : String, default_val : Int32) -> Int32 {
  match obj.get(key) {
    Some(Number(v, ..)) => if v.is_finite() { v.to_int() } else { default_val }
    _ => default_val
  }
}

///|
fn req_bool(obj : Map[String, Json], key : String, default_val : Bool) -> Bool {
  match obj.get(key) {
    Some(True) => true
    Some(False) => false
    Some(Number(v, ..)) => v != 0.0
    _ => default_val
  }
}

///|
fn req_string(obj : Map[String, Json], key : String) -> String? {
  match obj.get(key) {
    Some(String(s)) => Some(s)
    _ => None
  }
}

///|
fn parse_lat_lng_pair_json(j : Json, lng_first : Bool) -> S2Point? {
  match j {
    Array(pair) => {
      if pair.length() < 2 {
        return None
      }
      let a = match pair[0] {
        Number(v, ..) => v
        _ => return None
      }
      let b = match pair[1] {
        Number(v, ..) => v
        _ => return None
      }
      let (lat, lng) = if lng_first { (b, a) } else { (a, b) }
      if !lat.is_finite() || !lng.is_finite() || lat < -90.0 || lat > 90.0 {
        return None
      }
      Some(S2LatLng::from_degrees(lat, lng).to_point())
    }
    _ => None
  }
}

///|
fn build_cover_response_json(
  mode : String,
  interior : Bool,
  ids : Array[S2CellId],
  region_area_sr : Double,
  containment_verified : Bool,
  region_feature : Json?,
) -> String {
  let cell_items : Array[Json] = []
  let hilbert_path : Array[Json] = []
  let mut total_area_km2 = 0.0
  for i = 0; i < ids.length(); i = i + 1 {
    let (item, (c_lng, c_lat), area_km2) = cell_summary_json(ids[i])
    cell_items.push(item)
    hilbert_path.push(json_coord(c_lng, c_lat))
    total_area_km2 = total_area_km2 + area_km2
  }
  let region_area_km2 = region_area_sr * STERADIANS_TO_KM2
  let cover_ratio = if region_area_km2 > 0.0 {
    total_area_km2 / region_area_km2
  } else {
    0.0
  }
  let features : Array[Json] = []
  match region_feature {
    Some(rf) => features.push(rf)
    None => ()
  }
  for i = 0; i < ids.length(); i = i + 1 {
    features.push(cell_to_geojson_feature_json(S2Cell::from_id(ids[i])))
  }
  if hilbert_path.length() >= 2 {
    let line_geom : Map[String, Json] = Map([])
    line_geom["type"] = Json::string("LineString")
    line_geom["coordinates"] = Json::array(hilbert_path)
    let line_props : Map[String, Json] = Map([])
    line_props["kind"] = Json::string("hilbert_path")
    line_props["cell_count"] = Json::number(ids.length().to_double())
    features.push(make_feature_json(Json::object(line_geom), line_props))
  }
  let res : Map[String, Json] = Map([])
  res["ok"] = Json::boolean(true)
  res["mode"] = Json::string(mode)
  res["interior"] = Json::boolean(interior)
  res["cell_count"] = Json::number(ids.length().to_double())
  res["cells"] = Json::array(cell_items)
  res["hilbert_path"] = Json::array(hilbert_path)
  res["total_area_km2"] = Json::number(total_area_km2)
  res["region_area_km2"] = Json::number(region_area_km2)
  res["cover_ratio"] = Json::number(cover_ratio)
  res["containment_verified"] = Json::boolean(containment_verified)
  res["geojson"] = make_feature_collection_json(features)
  Json::object(res).stringify()
}

///|
fn[R : S2Region] verify_covering_samples(
  region : R,
  ids : Array[S2CellId],
  interior : Bool,
  samples : Array[S2Point],
) -> Bool {
  if interior {
    for i = 0; i < ids.length(); i = i + 1 {
      if !region.contains_cell(S2Cell::from_id(ids[i])) {
        return false
      }
    }
    true
  } else {
    let union = S2CellUnion::from_ids(ids)
    for i = 0; i < samples.length(); i = i + 1 {
      if region.contains_point(samples[i]) && !union.contains_point(samples[i]) {
        return false
      }
    }
    true
  }
}

///|
/// Unified single-round-trip covering query API accepting JSON requests for
/// `"cap"`, `"rect"`, `"polygon"`, and `"route"` modes.
///
/// Request schema:
/// `{ mode: "cap"|"rect"|"polygon"|"route", ...params, min_level?, max_level?, level_mod?, max_cells?, interior? }`
///
/// Response schema:
/// `{ ok, mode, interior, cell_count, cells: [{ token, id_hex, face, level, area_km2, center: [lng,lat], vertices: [[lng,lat]...] }], hilbert_path: [[lng,lat]...], total_area_km2, region_area_km2, cover_ratio, containment_verified, geojson }`.
pub fn api_cover_query(json_request : String) -> String {
  let root = @json.parse(json_request) catch {
    _ => return api_error_json("invalid JSON request")
  }
  let obj = match root {
    Object(m) => m
    _ => return api_error_json("request must be a JSON object")
  }
  let mode = match req_string(obj, "mode") {
    Some(m) => m
    None => return api_error_json("missing required field: mode")
  }
  let min_level = req_int(obj, "min_level", 0)
  let max_level = req_int(obj, "max_level", MAX_CELL_LEVEL)
  let level_mod = req_int(obj, "level_mod", 1)
  let max_cells = req_int(obj, "max_cells", 8)
  let interior = req_bool(obj, "interior", false)
  let coverer = match
    S2RegionCoverer::new({ min_level, max_level, level_mod, max_cells, }) {
    Ok(c) => c
    Err(_) => return api_error_json("invalid coverer options")
  }
  match mode {
    "cap" => {
      let lat = match req_num(obj, "lat") {
        Some(v) => v
        None => return api_error_json("cap mode requires numeric lat")
      }
      let lng = match req_num(obj, "lng") {
        Some(v) => v
        None => return api_error_json("cap mode requires numeric lng")
      }
      if lat < -90.0 || lat > 90.0 {
        return api_error_json("lat out of range [-90, 90]")
      }
      let radius_m = match req_num(obj, "radius_meters") {
        Some(m) => m
        None =>
          match req_num(obj, "radius_km") {
            Some(km) => km * 1000.0
            None =>
              match req_num(obj, "radius_m") {
                Some(m) => m
                None =>
                  return api_error_json(
                    "cap mode requires radius_km or radius_meters",
                  )
              }
          }
      }
      if radius_m < 0.0 {
        return api_error_json("radius must be non-negative")
      }
      let center = S2LatLng::from_degrees(lat, lng).to_point()
      let cap = S2Cap::from_center_meters(center, radius_m)
      let ids = coverer.cover_cap(cap, interior~)
      // Sample center + 8 points at 50% radius for containment check.
      let samples : Array[S2Point] = [center]
      let half_r = 0.5 * cap.radius.radians()
      if half_r > 0.0 && half_r < @math.PI {
        let u = center.ortho()
        let v = center.cross(u).normalize()
        for k = 0; k < 8; k = k + 1 {
          let th = k.to_double() * (@math.PI / 4.0)
          let dir = u.mul(@math.cos(th)).add(v.mul(@math.sin(th)))
          samples.push(
            center
            .mul(@math.cos(half_r))
            .add(dir.mul(@math.sin(half_r)))
            .normalize(),
          )
        }
      }
      let verified = verify_covering_samples(cap, ids, interior, samples)
      build_cover_response_json(
        "cap",
        interior,
        ids,
        cap.area(),
        verified,
        Some(cap_to_geojson_json(cap)),
      )
    }
    "rect" => {
      let lat_lo = match req_num(obj, "lat_lo") {
        Some(v) => v
        None =>
          match req_num(obj, "sw_lat") {
            Some(v) => v
            None => return api_error_json("rect mode requires lat_lo or sw_lat")
          }
      }
      let lng_lo = match req_num(obj, "lng_lo") {
        Some(v) => v
        None =>
          match req_num(obj, "sw_lng") {
            Some(v) => v
            None => return api_error_json("rect mode requires lng_lo or sw_lng")
          }
      }
      let lat_hi = match req_num(obj, "lat_hi") {
        Some(v) => v
        None =>
          match req_num(obj, "ne_lat") {
            Some(v) => v
            None => return api_error_json("rect mode requires lat_hi or ne_lat")
          }
      }
      let lng_hi = match req_num(obj, "lng_hi") {
        Some(v) => v
        None =>
          match req_num(obj, "ne_lng") {
            Some(v) => v
            None => return api_error_json("rect mode requires lng_hi or ne_lng")
          }
      }
      if lat_lo < -90.0 || lat_hi > 90.0 || lat_lo > lat_hi {
        return api_error_json("invalid rect latitude bounds")
      }
      let rect = S2LatLngRect::from_degrees(lat_lo, lng_lo, lat_hi, lng_hi)
      let ids = coverer.cover_rect(rect, interior~)
      let samples : Array[S2Point] = []
      if !rect.is_empty() {
        samples.push(rect.center().to_point())
        let lat_span = rect.lat.length()
        let lng_span = rect.lng.length()
        for iy = 1; iy <= 3; iy = iy + 1 {
          let phi = rect.lat.lo + lat_span * (iy.to_double() / 4.0)
          for ix = 1; ix <= 3; ix = ix + 1 {
            let theta = remainder_two_pi(
              rect.lng.lo + lng_span * (ix.to_double() / 4.0),
            )
            samples.push(S2LatLng::from_radians(phi, theta).to_point())
          }
        }
      }
      let verified = verify_covering_samples(rect, ids, interior, samples)
      build_cover_response_json(
        "rect",
        interior,
        ids,
        rect.area(),
        verified,
        Some(rect_to_geojson_json(rect)),
      )
    }
    "polygon" => {
      let poly : S2Polygon = match obj.get("geojson") {
        Some(String(gj)) =>
          match parse_geojson_polygon(gj) {
            Ok(p) => p
            Err(_) => return api_error_json("invalid GeoJSON polygon")
          }
        Some(geom_json) => {
          let loops : Array[S2Loop] = []
          match collect_polygon_loops_from_geom(geom_json, loops) {
            Ok(_) =>
              match S2Polygon::from_loops(loops) {
                Ok(p) => p
                Err(_) => return api_error_json("invalid polygon loop nesting")
              }
            Err(_) => return api_error_json("invalid GeoJSON geometry object")
          }
        }
        None => {
          // Support rings: [[[lat, lng], ...], ...] (default) or coordinates: [[[lng, lat], ...]] (RFC 7946).
          let (raw_rings, lng_first) = match obj.get("coordinates") {
            Some(Array(r)) => (r, true)
            _ =>
              match obj.get("rings") {
                Some(Array(r)) => (r, req_bool(obj, "lng_first", false))
                _ =>
                  return api_error_json(
                    "polygon mode requires rings, coordinates, or geojson",
                  )
              }
          }
          let loops : Array[S2Loop] = []
          for r = 0; r < raw_rings.length(); r = r + 1 {
            match raw_rings[r] {
              Array(items) => {
                let pts : Array[S2Point] = []
                for i = 0; i < items.length(); i = i + 1 {
                  match parse_lat_lng_pair_json(items[i], lng_first) {
                    Some(pt) =>
                      if pts.length() == 0 || pts[pts.length() - 1] != pt {
                        pts.push(pt)
                      }
                    None => return api_error_json("invalid polygon vertex")
                  }
                }
                if pts.length() > 1 && pts[pts.length() - 1] == pts[0] {
                  let _ = pts.pop()
                }
                match S2Loop::from_points(pts) {
                  Ok(l) => loops.push(l.normalize())
                  Err(_) => return api_error_json("invalid polygon ring")
                }
              }
              _ => return api_error_json("invalid ring array")
            }
          }
          match S2Polygon::from_loops(loops) {
            Ok(p) => p
            Err(_) => return api_error_json("invalid polygon nesting")
          }
        }
      }
      let ids = coverer.cover_polygon(poly, interior~)
      let samples : Array[S2Point] = []
      let c = poly.centroid()
      if c.norm2() > 0.0 {
        samples.push(c.normalize())
      }
      // Sample midpoints slightly shifted inside each shell.
      for i = 0; i < poly.loops.length(); i = i + 1 {
        let nl = poly.loops[i]
        if (nl.depth & 1) == 0 && nl.ring.num_vertices() >= 3 {
          let lc = nl.ring.centroid()
          if lc.norm2() > 0.0 {
            samples.push(lc.normalize())
          }
        }
      }
      let verified = verify_covering_samples(poly, ids, interior, samples)
      build_cover_response_json(
        "polygon",
        interior,
        ids,
        poly.area(),
        verified,
        Some(polygon_to_geojson_json(poly)),
      )
    }
    "route" => {
      let corridor_km = match req_num(obj, "corridor_km") {
        Some(v) => v
        None =>
          match req_num(obj, "radius_km") {
            Some(v) => v
            None =>
              match req_num(obj, "radius_meters") {
                Some(m) => m / 1000.0
                None => 50.0
              }
          }
      }
      if corridor_km < 0.0 {
        return api_error_json("corridor_km must be non-negative")
      }
      let pts : Array[S2Point] = []
      match obj.get("points") {
        Some(Array(arr)) => {
          let lng_first = req_bool(obj, "lng_first", false)
          for i = 0; i < arr.length(); i = i + 1 {
            match parse_lat_lng_pair_json(arr[i], lng_first) {
              Some(pt) => pts.push(pt)
              None => return api_error_json("invalid route waypoint")
            }
          }
        }
        _ =>
          // Support two-endpoint form: a_lat, a_lng, b_lat, b_lng.
          match
            (
              req_num(obj, "a_lat"),
              req_num(obj, "a_lng"),
              req_num(obj, "b_lat"),
              req_num(obj, "b_lng"),
            ) {
            (Some(alat), Some(alng), Some(blat), Some(blng)) => {
              if alat < -90.0 || alat > 90.0 || blat < -90.0 || blat > 90.0 {
                return api_error_json("route latitude out of range")
              }
              pts.push(S2LatLng::from_degrees(alat, alng).to_point())
              pts.push(S2LatLng::from_degrees(blat, blng).to_point())
            }
            _ =>
              return api_error_json(
                "route mode requires points array or (a_lat, a_lng, b_lat, b_lng)",
              )
          }
      }
      if pts.length() == 0 {
        return api_error_json("route requires at least 1 point")
      }
      let radius_rad = corridor_km * 1000.0 / EARTH_RADIUS_METERS
      let radius_angle = S1Angle::from_radians(radius_rad)
      let corridor = S2PolylineCorridor::new(pts, radius_angle)
      let ids = coverer.get_covering_internal(corridor, interior)
      // Sample waypoints + midpoints along each great-circle segment.
      let samples : Array[S2Point] = []
      let line_coords : Array[Json] = []
      let mut total_arc = 0.0
      for i = 0; i < pts.length(); i = i + 1 {
        samples.push(pts[i])
        let ll = S2LatLng::from_point(pts[i])
        line_coords.push(json_coord(ll.lng_degrees(), ll.lat_degrees()))
        if i + 1 < pts.length() {
          let a = pts[i]
          let b = pts[i + 1]
          let seg_len = a.angle(b)
          total_arc = total_arc + seg_len
          let mid = a.add(b)
          if mid.norm2() > 0.0 {
            samples.push(mid.normalize())
          }
        }
      }
      // Exact spherical capsule area estimate: 2 * L * sin(r) + 2*pi*(1 - cos(r)).
      let r_clamped = Double::min(m_pi_2, radius_rad)
      let region_area_sr = Double::min(
        4.0 * @math.PI,
        2.0 * total_arc * @math.sin(r_clamped) +
        2.0 * @math.PI * (1.0 - @math.cos(r_clamped)),
      )
      let verified = verify_covering_samples(corridor, ids, interior, samples)
      let route_geom : Map[String, Json] = Map([])
      route_geom["type"] = Json::string("LineString")
      route_geom["coordinates"] = Json::array(line_coords)
      let route_props : Map[String, Json] = Map([])
      route_props["kind"] = Json::string("s2_route")
      route_props["corridor_km"] = Json::number(corridor_km)
      build_cover_response_json(
        "route",
        interior,
        ids,
        region_area_sr,
        verified,
        Some(make_feature_json(Json::object(route_geom), route_props)),
      )
    }
    _ => api_error_json("unsupported mode: " + mode)
  }
}
