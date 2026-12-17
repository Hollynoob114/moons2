///|
/// High-level single-round-trip JSON API (`api_inspect_point`, `api_cover_query`)
/// and sound exterior covering verifier (`verify_exterior_covering_sound`)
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
fn api_error_json(message : String, error_code~ : String = "") -> String {
  let obj : Map[String, Json] = Map([])
  obj["ok"] = Json::boolean(false)
  obj["error"] = Json::string(message)
  if error_code.length() > 0 {
    obj["error_code"] = Json::string(error_code)
  }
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
  obj["area_km2"] = safe_json_number(area_km2)
  obj["center"] = json_coord(c_lng, c_lat)
  obj["vertices"] = Json::array(verts)
  (Json::object(obj), (c_lng, c_lat), area_km2)
}

///|
/// Inspects the S2 cell containing `(lat, lng)` (degrees in `[-90, 90] x [-180, 180]`)
/// at `level` (`0..30`).
///
/// Returns a JSON string with:
/// - `ok`, `token`, `id_hex`, `binary`, `bits: { face, hilbert, sentinel, trailing_zeros }`
/// - `face`, `level`, `area_sr`, `area_km2`
/// - `center: [lng, lat]`, `vertices: [[lng, lat], ...]`
/// - `edge_neighbors` (4 tokens), `all_neighbors` (7 at cube corners or 8 elsewhere).
pub fn api_inspect_point(lat : Double, lng : Double, level : Int32) -> String {
  if !lat.is_finite() || !lng.is_finite() {
    return api_error_json("non-finite coordinates", error_code="NonFiniteValue")
  }
  if lat < -90.0 || lat > 90.0 {
    return api_error_json(
      "latitude out of range [-90, 90]",
      error_code="InvalidCoordinates",
    )
  }
  if lng < -180.0 || lng > 180.0 {
    return api_error_json(
      "longitude out of range [-180, 180]",
      error_code="InvalidCoordinates",
    )
  }
  if level < 0 || level > MAX_CELL_LEVEL {
    return api_error_json(
      "level out of range [0, 30]",
      error_code="InvalidLevel",
    )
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
  obj["area_sr"] = safe_json_number(area_sr)
  obj["area_km2"] = safe_json_number(area_km2)
  obj["center"] = json_coord(center_ll.lng_degrees(), center_ll.lat_degrees())
  obj["vertices"] = Json::array(verts)
  obj["edge_neighbors"] = Json::array(edge_arr)
  obj["all_neighbors"] = Json::array(all_arr)
  Json::object(obj).stringify()
}

// ============================================================================
// Sound Covering Verification (B25)
// ============================================================================

///|
/// Mathematically sound exterior covering verifier: proves `region ⊆ union`
/// by recursively partitioning the 6 cube faces and pruning cells that are
/// either contained in `union` (`union.contains_id`) or disjoint from `region`
/// (`!region.may_intersect`).
///
/// Returns:
/// - `Some(true)`: formally proven `region ⊆ union` (zero false positives)
/// - `Some(false)`: definite uncovered witness found (`region ⊈ union`)
/// - `None`: `max_steps` exhausted without completing proof (undetermined)
pub fn[R : S2Region] verify_exterior_covering_sound(
  region : R,
  union : S2CellUnion,
  max_steps~ : Int32 = 4096,
) -> Bool? {
  if max_steps < 6 {
    return None
  }
  let stack : Array[S2Cell] = []
  for face = 0; face < NUM_FACES; face = face + 1 {
    stack.push(S2Cell::from_face(face))
  }
  let mut steps = 0
  while stack.length() > 0 {
    steps = steps + 1
    if steps > max_steps {
      return None
    }
    let cell = stack.pop().unwrap()
    if union.contains_id(cell.id) {
      continue
    }
    if !region.may_intersect(cell) {
      continue
    }
    if !union.intersects_id(cell.id) {
      if region.contains_cell(cell) || region.contains_point(cell.get_center()) {
        return Some(false)
      }
    }
    if cell.level >= MAX_CELL_LEVEL {
      if region.contains_point(cell.get_center()) {
        return Some(false)
      }
      return None
    }
    let kids = cell.children()
    for i = 0; i < kids.length(); i = i + 1 {
      stack.push(kids[i])
    }
  }
  Some(true)
}

///|
priv struct CoverVerification {
  containment_verified : Bool
  verification_mode : String
  samples_checked : Int32
  samples_passed : Bool
}

///|
fn[R : S2Region] verify_covering_honest(
  region : R,
  ids : Array[S2CellId],
  interior : Bool,
  samples : Array[S2Point],
) -> CoverVerification {
  if interior {
    let mut all_ok = true
    for i = 0; i < ids.length(); i = i + 1 {
      if !region.contains_cell(S2Cell::from_id(ids[i])) {
        all_ok = false
        break
      }
    }
    return {
      containment_verified: all_ok,
      verification_mode: "sound_interior",
      samples_checked: ids.length(),
      samples_passed: all_ok,
    }
  }
  let union = S2CellUnion::from_ids(ids)
  let mut sample_ok = true
  let mut checked = 0
  for i = 0; i < samples.length(); i = i + 1 {
    if region.contains_point(samples[i]) {
      checked = checked + 1
      if !union.contains_point(samples[i]) {
        sample_ok = false
      }
    }
  }
  if !sample_ok {
    return {
      containment_verified: false,
      verification_mode: "sound_exterior",
      samples_checked: checked,
      samples_passed: false,
    }
  }
  match verify_exterior_covering_sound(region, union) {
    Some(true) =>
      {
        containment_verified: true,
        verification_mode: "sound_exterior",
        samples_checked: checked,
        samples_passed: true,
      }
    Some(false) =>
      {
        containment_verified: false,
        verification_mode: "sound_exterior",
        samples_checked: checked,
        samples_passed: sample_ok,
      }
    None =>
      {
        containment_verified: false,
        verification_mode: "undetermined",
        samples_checked: checked,
        samples_passed: sample_ok,
      }
  }
}

// ============================================================================
// Strict Request Field Parsers (M9, M10)
// ============================================================================

///|
fn req_opt_num_strict(
  obj : Map[String, Json],
  key : String,
) -> Result[Double?, String] {
  match obj.get(key) {
    None => Ok(None)
    Some(Number(v, ..)) =>
      if v.is_finite() {
        Ok(Some(v))
      } else {
        Err("field '" + key + "' must be finite")
      }
    Some(_) => Err("field '" + key + "' must be a finite number")
  }
}

///|
fn req_int_strict(
  obj : Map[String, Json],
  key : String,
  default_val : Int32,
  min_val : Int32,
  max_val : Int32,
) -> Result[Int32, String] {
  match obj.get(key) {
    None => Ok(default_val)
    Some(Number(v, ..)) =>
      if !v.is_finite() ||
        v.floor() != v ||
        v < min_val.to_double() ||
        v > max_val.to_double() {
        Err(
          "field '" +
          key +
          "' must be an integer in [" +
          min_val.to_string() +
          ", " +
          max_val.to_string() +
          "]",
        )
      } else {
        Ok(v.to_int())
      }
    Some(_) => Err("field '" + key + "' must be an integer")
  }
}

///|
fn req_bool_strict(
  obj : Map[String, Json],
  key : String,
  default_val : Bool,
) -> Result[Bool, String] {
  match obj.get(key) {
    None => Ok(default_val)
    Some(True) => Ok(true)
    Some(False) => Ok(false)
    Some(_) => Err("field '" + key + "' must be a boolean")
  }
}

///|
fn req_string_strict(
  obj : Map[String, Json],
  key : String,
) -> Result[String?, String] {
  match obj.get(key) {
    None => Ok(None)
    Some(String(s)) => Ok(Some(s))
    Some(_) => Err("field '" + key + "' must be a string")
  }
}

///|
/// Resolves one numeric value from a list of mutually exclusive alias keys,
/// rejecting malformed values and conflicting simultaneous aliases (M9).
fn req_num_aliases_strict(
  obj : Map[String, Json],
  keys : Array[String],
) -> Result[(String, Double)?, String] {
  let mut found : (String, Double)? = None
  for i = 0; i < keys.length(); i = i + 1 {
    let k = keys[i]
    match req_opt_num_strict(obj, k) {
      Err(e) => return Err(e)
      Ok(Some(v)) =>
        match found {
          None => found = Some((k, v))
          Some((prev_k, _)) =>
            return Err("conflicting fields '" + prev_k + "' and '" + k + "'")
        }
      Ok(None) => ()
    }
  }
  Ok(found)
}

///|
fn parse_lat_lng_pair_strict(
  j : Json,
  lng_first : Bool,
) -> Result[(Double, Double), String] {
  match j {
    Array(pair) => {
      if pair.length() < 2 || pair.length() > 4 {
        return Err("coordinate pair must have 2..4 numeric ordinates")
      }
      let vals : Array[Double] = []
      for i = 0; i < pair.length(); i = i + 1 {
        match pair[i] {
          Number(v, ..) =>
            if !v.is_finite() {
              return Err("non-finite coordinate value")
            } else {
              vals.push(v)
            }
          _ => return Err("coordinate ordinates must be numbers")
        }
      }
      let (lat, lng) = if lng_first {
        (vals[1], vals[0])
      } else {
        (vals[0], vals[1])
      }
      if lat < -90.0 || lat > 90.0 || lng < -180.0 || lng > 180.0 {
        return Err("coordinates out of range [-90, 90] x [-180, 180]")
      }
      Ok((lat, lng))
    }
    _ => Err("coordinate must be an array")
  }
}

///|
fn build_cover_response_json(
  mode : String,
  interior : Bool,
  ids : Array[S2CellId],
  region_area_sr : Double?,
  verification : CoverVerification,
  region_feature : Json?,
) -> String {
  let cell_items : Array[Json] = []
  let hilbert_path : Array[Json] = []
  let hilbert_deg : Array[(Double, Double)] = []
  let mut total_area_km2 = 0.0
  for i = 0; i < ids.length(); i = i + 1 {
    let (item, (c_lng, c_lat), area_km2) = cell_summary_json(ids[i])
    cell_items.push(item)
    hilbert_path.push(json_coord(c_lng, c_lat))
    hilbert_deg.push((c_lng, c_lat))
    total_area_km2 = total_area_km2 + area_km2
  }
  let (region_area_json, cover_ratio_json) : (Json, Json) = match
    region_area_sr {
    None => (Json::null(), Json::null())
    Some(sr) => {
      let r_km2 = sr * STERADIANS_TO_KM2
      let area_j = safe_json_number(r_km2)
      let ratio_j = if r_km2 > 0.0 {
        let ratio = total_area_km2 / r_km2
        if ratio.is_finite() {
          Json::number(ratio)
        } else {
          Json::null()
        }
      } else {
        Json::null()
      }
      (area_j, ratio_j)
    }
  }
  let features : Array[Json] = []
  match region_feature {
    Some(rf) => features.push(rf)
    None => ()
  }
  for i = 0; i < ids.length(); i = i + 1 {
    features.push(cell_to_geojson_feature_json(S2Cell::from_id(ids[i])))
  }
  if hilbert_deg.length() >= 2 {
    // Split GeoJSON Hilbert path cleanly across +/-180 deg (M12) while keeping
    // the top-level `hilbert_path` ordered center array intact for clients.
    let line_props : Map[String, Json] = Map([])
    line_props["kind"] = Json::string("hilbert_path")
    line_props["cell_count"] = Json::number(ids.length().to_double())
    features.push(
      make_feature_json(
        split_antimeridian_linestring_json(hilbert_deg),
        line_props,
      ),
    )
  }
  let res : Map[String, Json] = Map([])
  res["ok"] = Json::boolean(true)
  res["mode"] = Json::string(mode)
  res["interior"] = Json::boolean(interior)
  res["cell_count"] = Json::number(ids.length().to_double())
  res["cells"] = Json::array(cell_items)
  res["hilbert_path"] = Json::array(hilbert_path)
  res["total_area_km2"] = safe_json_number(total_area_km2)
  res["region_area_km2"] = region_area_json
  res["cover_ratio"] = cover_ratio_json
  res["containment_verified"] = Json::boolean(verification.containment_verified)
  res["verification_mode"] = Json::string(verification.verification_mode)
  res["samples_checked"] = Json::number(
    verification.samples_checked.to_double(),
  )
  res["samples_passed"] = Json::boolean(verification.samples_passed)
  res["geojson"] = make_feature_collection_json(features)
  Json::object(res).stringify()
}

///|
/// Unified single-round-trip covering query API accepting strict JSON requests
/// for `"cap"`, `"rect"`, `"polygon"`, and `"route"` modes.
///
/// Enforces request byte/nesting/work/output resource budgets (`ResourceLimit`),
/// strict JSON field typing (rejecting fractional ints, string numbers, numeric
/// booleans, and conflicting aliases), canonical `[-90, 90] x [-180, 180]` bounds,
/// exact sound containment verification (`verification_mode`, `containment_verified`,
/// `samples_checked`, `samples_passed`), `null` for undefined `cover_ratio` or
/// multi-segment route area, and antimeridian-cut GeoJSON lines/polygons.
pub fn api_cover_query(json_request : String) -> String {
  if json_request.length() > MAX_GEOJSON_BYTES ||
    json_exceeds_depth(json_request, MAX_GEOJSON_NESTING_DEPTH) {
    return api_error_json(
      "request exceeds maximum byte or nesting budget",
      error_code="ResourceLimit",
    )
  }
  let root = @json.parse(json_request) catch {
    _ => return api_error_json("invalid JSON request")
  }
  let obj = match root {
    Object(m) => m
    _ => return api_error_json("request must be a JSON object")
  }
  let mode = match req_string_strict(obj, "mode") {
    Ok(Some(m)) => m
    Ok(None) => return api_error_json("missing required field: mode")
    Err(e) => return api_error_json(e)
  }
  let min_level = match req_int_strict(obj, "min_level", 0, 0, MAX_CELL_LEVEL) {
    Ok(v) => v
    Err(e) => return api_error_json(e)
  }
  let max_level = match
    req_int_strict(obj, "max_level", MAX_CELL_LEVEL, 0, MAX_CELL_LEVEL) {
    Ok(v) => v
    Err(e) => return api_error_json(e)
  }
  let level_mod = match req_int_strict(obj, "level_mod", 1, 1, 3) {
    Ok(v) => v
    Err(e) => return api_error_json(e)
  }
  let max_cells = match
    req_int_strict(obj, "max_cells", 8, 1, DEFAULT_COVERER_MAX_OUTPUT_CELLS) {
    Ok(v) => v
    Err(e) => return api_error_json(e)
  }
  let interior = match req_bool_strict(obj, "interior", false) {
    Ok(v) => v
    Err(e) => return api_error_json(e)
  }
  let max_work = match
    req_int_strict(
      obj,
      "max_work",
      DEFAULT_COVERER_MAX_WORK,
      1,
      DEFAULT_COVERER_MAX_WORK,
    ) {
    Ok(v) => v
    Err(e) => return api_error_json(e)
  }
  let max_output_cells = match
    req_int_strict(
      obj,
      "max_output_cells",
      DEFAULT_COVERER_MAX_OUTPUT_CELLS,
      1,
      DEFAULT_COVERER_MAX_OUTPUT_CELLS,
    ) {
    Ok(v) => v
    Err(e) => return api_error_json(e)
  }
  let coverer = match
    S2RegionCoverer::new({ min_level, max_level, level_mod, max_cells, }) {
    Ok(c) => c
    Err(_) =>
      return api_error_json(
        "invalid coverer options",
        error_code="InvalidCovererOptions",
      )
  }
  match mode {
    "cap" => {
      let lat = match req_opt_num_strict(obj, "lat") {
        Ok(Some(v)) => v
        Ok(None) => return api_error_json("cap mode requires numeric lat")
        Err(e) => return api_error_json(e)
      }
      let lng = match req_opt_num_strict(obj, "lng") {
        Ok(Some(v)) => v
        Ok(None) => return api_error_json("cap mode requires numeric lng")
        Err(e) => return api_error_json(e)
      }
      if lat < -90.0 || lat > 90.0 || lng < -180.0 || lng > 180.0 {
        return api_error_json(
          "cap center out of range [-90, 90] x [-180, 180]",
          error_code="InvalidCoordinates",
        )
      }
      let rad_angle = match
        req_num_aliases_strict(obj, ["radius_meters", "radius_km", "radius_m"]) {
        Err(e) => return api_error_json(e)
        Ok(None) =>
          return api_error_json("cap mode requires radius_km or radius_meters")
        Ok(Some((key, raw_val))) => {
          if raw_val < 0.0 {
            return api_error_json("radius must be non-negative")
          }
          if key == "radius_km" {
            // Saturate before multiplication to avoid finite-km * 1000 overflow (M10).
            if raw_val >= @math.PI * EARTH_RADIUS_KM {
              S1Angle::from_radians(@math.PI)
            } else {
              S1Angle::from_radians(raw_val / EARTH_RADIUS_KM)
            }
          } else if raw_val >= @math.PI * EARTH_RADIUS_METERS {
            S1Angle::from_radians(@math.PI)
          } else {
            S1Angle::from_radians(raw_val / EARTH_RADIUS_METERS)
          }
        }
      }
      let center = S2LatLng::from_degrees(lat, lng).to_point()
      let cap = match S2Cap::from_center_angle_checked(center, rad_angle) {
        Ok(c) => c
        Err(_) => return api_error_json("invalid cap parameters")
      }
      let ids = match
        (if interior {
          coverer.get_interior_covering_checked(
            cap,
            max_work~,
            max_output_cells~,
          )
        } else {
          coverer.get_covering_checked(cap, max_work~, max_output_cells~)
        }) {
        Ok(arr) => arr
        Err(ResourceLimit) =>
          return api_error_json(
            "covering exceeded resource budget",
            error_code="ResourceLimit",
          )
        Err(_) => return api_error_json("covering failed")
      }
      let samples : Array[S2Point] = [center]
      let half_r = 0.5 * cap.get_radius().radians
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
      let verification = verify_covering_honest(cap, ids, interior, samples)
      build_cover_response_json(
        "cap",
        interior,
        ids,
        Some(cap.area()),
        verification,
        Some(cap_to_geojson_json(cap)),
      )
    }
    "rect" => {
      let lat_lo = match req_num_aliases_strict(obj, ["lat_lo", "sw_lat"]) {
        Ok(Some((_, v))) => v
        Ok(None) => return api_error_json("rect mode requires lat_lo or sw_lat")
        Err(e) => return api_error_json(e)
      }
      let lng_lo = match req_num_aliases_strict(obj, ["lng_lo", "sw_lng"]) {
        Ok(Some((_, v))) => v
        Ok(None) => return api_error_json("rect mode requires lng_lo or sw_lng")
        Err(e) => return api_error_json(e)
      }
      let lat_hi = match req_num_aliases_strict(obj, ["lat_hi", "ne_lat"]) {
        Ok(Some((_, v))) => v
        Ok(None) => return api_error_json("rect mode requires lat_hi or ne_lat")
        Err(e) => return api_error_json(e)
      }
      let lng_hi = match req_num_aliases_strict(obj, ["lng_hi", "ne_lng"]) {
        Ok(Some((_, v))) => v
        Ok(None) => return api_error_json("rect mode requires lng_hi or ne_lng")
        Err(e) => return api_error_json(e)
      }
      if lat_lo > lat_hi {
        return api_error_json(
          "rect lat_lo must be <= lat_hi",
          error_code="InvalidCoordinates",
        )
      }
      let rect = match
        S2LatLngRect::from_degrees_checked(lat_lo, lng_lo, lat_hi, lng_hi) {
        Ok(r) => r
        Err(_) =>
          return api_error_json(
            "rect bounds out of range [-90, 90] x [-180, 180]",
            error_code="InvalidCoordinates",
          )
      }
      let ids = match
        (if interior {
          coverer.get_interior_covering_checked(
            rect,
            max_work~,
            max_output_cells~,
          )
        } else {
          coverer.get_covering_checked(rect, max_work~, max_output_cells~)
        }) {
        Ok(arr) => arr
        Err(ResourceLimit) =>
          return api_error_json(
            "covering exceeded resource budget",
            error_code="ResourceLimit",
          )
        Err(_) => return api_error_json("covering failed")
      }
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
      let verification = verify_covering_honest(rect, ids, interior, samples)
      build_cover_response_json(
        "rect",
        interior,
        ids,
        Some(rect.area()),
        verification,
        Some(rect_to_geojson_json(rect)),
      )
    }
    "polygon" => {
      // Reject conflicting polygon source fields (M9).
      let has_gj = obj.get("geojson") is Some(_)
      let has_coords = obj.get("coordinates") is Some(_)
      let has_rings = obj.get("rings") is Some(_)
      let source_count = (if has_gj { 1 } else { 0 }) +
        (if has_coords { 1 } else { 0 }) +
        (if has_rings { 1 } else { 0 })
      if source_count == 0 {
        return api_error_json(
          "polygon mode requires rings, coordinates, or geojson",
        )
      }
      if source_count > 1 {
        return api_error_json(
          "polygon mode accepts only one of rings, coordinates, or geojson",
        )
      }
      let poly : S2Polygon = if has_gj {
        match obj.get("geojson").unwrap() {
          String(gj) =>
            match parse_geojson_polygon(gj) {
              Ok(p) => p
              Err(ResourceLimit) =>
                return api_error_json(
                  "GeoJSON polygon exceeds resource budget",
                  error_code="ResourceLimit",
                )
              Err(_) => return api_error_json("invalid GeoJSON polygon")
            }
          geom_json =>
            match
              parse_geojson_polygon_json_with_limit(
                geom_json,
                MAX_POLYGON_LOOPS,
                MAX_POLYGON_TOTAL_VERTICES,
              ) {
              Ok(p) => p
              Err(ResourceLimit) =>
                return api_error_json(
                  "GeoJSON polygon exceeds resource budget",
                  error_code="ResourceLimit",
                )
              Err(_) => return api_error_json("invalid GeoJSON geometry object")
            }
        }
      } else if has_coords {
        // Strict RFC 7946 Polygon `coordinates` array (`[ext, hole1, ...]`) (B22, M6, R-B4).
        match obj.get("coordinates").unwrap() {
          Array(rings_json) => {
            let budget : GeoJsonBudget = {
              remaining_loops: MAX_POLYGON_LOOPS,
              remaining_vertices: MAX_POLYGON_TOTAL_VERTICES,
            }
            match parse_single_geojson_polygon_coords(rings_json, budget) {
              Ok(comp) =>
                match
                  build_s2_polygon_from_geojson_components(
                    [comp],
                    MAX_POLYGON_LOOPS,
                    MAX_POLYGON_TOTAL_VERTICES,
                  ) {
                  Ok(p) => p
                  Err(ResourceLimit) =>
                    return api_error_json(
                      "polygon exceeds resource budget",
                      error_code="ResourceLimit",
                    )
                  Err(_) => return api_error_json("invalid polygon nesting")
                }
              Err(ResourceLimit) =>
                return api_error_json(
                  "polygon exceeds resource budget",
                  error_code="ResourceLimit",
                )
              Err(_) =>
                return api_error_json(
                  "invalid RFC 7946 Polygon coordinates array",
                )
            }
          }
          _ => return api_error_json("coordinates must be an array of rings")
        }
      } else {
        // Custom open-ring shorthand `rings: [[[lat, lng], ...], ...]` (or `lng_first: true`).
        let lng_first = match req_bool_strict(obj, "lng_first", false) {
          Ok(v) => v
          Err(e) => return api_error_json(e)
        }
        match obj.get("rings").unwrap() {
          Array(raw_rings) => {
            if raw_rings.length() > MAX_POLYGON_LOOPS {
              return api_error_json(
                "polygon ring count exceeds budget",
                error_code="ResourceLimit",
              )
            }
            let loops : Array[S2Loop] = []
            let mut total_verts = 0
            for r = 0; r < raw_rings.length(); r = r + 1 {
              match raw_rings[r] {
                Array(items) => {
                  total_verts = total_verts + items.length()
                  if total_verts > MAX_POLYGON_TOTAL_VERTICES {
                    return api_error_json(
                      "polygon vertex count exceeds budget",
                      error_code="ResourceLimit",
                    )
                  }
                  let deg_pts : Array[(Double, Double)] = []
                  for i = 0; i < items.length(); i = i + 1 {
                    match parse_lat_lng_pair_strict(items[i], lng_first) {
                      Ok(ll) =>
                        if deg_pts.length() == 0 ||
                          deg_pts[deg_pts.length() - 1] != ll {
                          deg_pts.push(ll)
                        }
                      Err(e) => return api_error_json(e)
                    }
                  }
                  if deg_pts.length() > 1 &&
                    deg_pts[deg_pts.length() - 1] == deg_pts[0] {
                    let _ = deg_pts.pop()
                  }
                  match S2Loop::from_lat_lng_degrees(deg_pts) {
                    Ok(l) => loops.push(l.normalize())
                    Err(ResourceLimit) =>
                      return api_error_json(
                        "ring exceeds vertex budget",
                        error_code="ResourceLimit",
                      )
                    Err(_) => return api_error_json("invalid polygon ring")
                  }
                }
                _ => return api_error_json("each ring must be an array")
              }
            }
            match S2Polygon::from_loops(loops) {
              Ok(p) => p
              Err(ResourceLimit) =>
                return api_error_json(
                  "polygon exceeds resource budget",
                  error_code="ResourceLimit",
                )
              Err(_) => return api_error_json("invalid polygon nesting")
            }
          }
          _ => return api_error_json("rings must be an array")
        }
      }
      let ids = match
        (if interior {
          coverer.get_interior_covering_checked(
            poly,
            max_work~,
            max_output_cells~,
          )
        } else {
          coverer.get_covering_checked(poly, max_work~, max_output_cells~)
        }) {
        Ok(arr) => arr
        Err(ResourceLimit) =>
          return api_error_json(
            "covering exceeded resource budget",
            error_code="ResourceLimit",
          )
        Err(_) => return api_error_json("covering failed")
      }
      let samples : Array[S2Point] = []
      let c = poly.centroid()
      if c.norm2() > 0.0 {
        samples.push(c.normalize())
      }
      for i = 0; i < poly.loops.length(); i = i + 1 {
        let nl = poly.loops[i]
        if (nl.depth & 1) == 0 && nl.ring.num_vertices() >= 3 {
          let lc = nl.ring.centroid()
          if lc.norm2() > 0.0 {
            samples.push(lc.normalize())
          }
        }
      }
      let verification = verify_covering_honest(poly, ids, interior, samples)
      build_cover_response_json(
        "polygon",
        interior,
        ids,
        Some(poly.area()),
        verification,
        Some(polygon_to_geojson_json(poly)),
      )
    }
    "route" => {
      let radius_rad = match
        req_num_aliases_strict(obj, [
          "corridor_km", "radius_km", "radius_meters",
        ]) {
        Err(e) => return api_error_json(e)
        Ok(None) => 50.0 / EARTH_RADIUS_KM
        Ok(Some((key, raw_val))) => {
          if raw_val < 0.0 {
            return api_error_json("corridor width must be non-negative")
          }
          if key == "radius_meters" {
            if raw_val >= @math.PI * EARTH_RADIUS_METERS {
              @math.PI
            } else {
              raw_val / EARTH_RADIUS_METERS
            }
          } else if raw_val >= @math.PI * EARTH_RADIUS_KM {
            @math.PI
          } else {
            raw_val / EARTH_RADIUS_KM
          }
        }
      }
      let has_points = obj.get("points") is Some(_)
      let has_ab = obj.get("a_lat") is Some(_) ||
        obj.get("a_lng") is Some(_) ||
        obj.get("b_lat") is Some(_) ||
        obj.get("b_lng") is Some(_)
      if has_points && has_ab {
        return api_error_json(
          "route mode accepts either points or (a_lat, a_lng, b_lat, b_lng), not both",
        )
      }
      let deg_waypoints : Array[(Double, Double)] = []
      if has_points {
        let lng_first = match req_bool_strict(obj, "lng_first", false) {
          Ok(v) => v
          Err(e) => return api_error_json(e)
        }
        match obj.get("points").unwrap() {
          Array(arr) => {
            if arr.length() > MAX_POLYLINE_POINTS {
              return api_error_json(
                "route waypoint count exceeds budget",
                error_code="ResourceLimit",
              )
            }
            for i = 0; i < arr.length(); i = i + 1 {
              match parse_lat_lng_pair_strict(arr[i], lng_first) {
                Ok(ll) => deg_waypoints.push(ll)
                Err(e) => return api_error_json(e)
              }
            }
          }
          _ => return api_error_json("points must be an array")
        }
      } else {
        let alat = match req_opt_num_strict(obj, "a_lat") {
          Ok(Some(v)) => v
          Ok(None) => return api_error_json("route requires points or a_lat")
          Err(e) => return api_error_json(e)
        }
        let alng = match req_opt_num_strict(obj, "a_lng") {
          Ok(Some(v)) => v
          Ok(None) => return api_error_json("route requires points or a_lng")
          Err(e) => return api_error_json(e)
        }
        let blat = match req_opt_num_strict(obj, "b_lat") {
          Ok(Some(v)) => v
          Ok(None) => return api_error_json("route requires points or b_lat")
          Err(e) => return api_error_json(e)
        }
        let blng = match req_opt_num_strict(obj, "b_lng") {
          Ok(Some(v)) => v
          Ok(None) => return api_error_json("route requires points or b_lng")
          Err(e) => return api_error_json(e)
        }
        if alat < -90.0 ||
          alat > 90.0 ||
          blat < -90.0 ||
          blat > 90.0 ||
          alng < -180.0 ||
          alng > 180.0 ||
          blng < -180.0 ||
          blng > 180.0 {
          return api_error_json(
            "route coordinates out of range [-90, 90] x [-180, 180]",
            error_code="InvalidCoordinates",
          )
        }
        deg_waypoints.push((alat, alng))
        deg_waypoints.push((blat, blng))
      }
      if deg_waypoints.length() == 0 {
        return api_error_json("route requires at least 1 waypoint")
      }
      // Check geographic antipodes prior to trig conversion (M4).
      let pts : Array[S2Point] = []
      let mut prev_deg : (Double, Double)? = None
      for i = 0; i < deg_waypoints.length(); i = i + 1 {
        let cur = deg_waypoints[i]
        match prev_deg {
          Some(prev) => {
            if prev == cur {
              continue
            }
            if are_geographic_antipodes(prev.0, prev.1, cur.0, cur.1) {
              return api_error_json(
                "route contains antipodal consecutive waypoints",
                error_code="AntipodalEdge",
              )
            }
          }
          None => ()
        }
        prev_deg = Some(cur)
        pts.push(S2LatLng::from_degrees(cur.0, cur.1).to_point())
      }
      let radius_angle = S1Angle::from_radians(radius_rad)
      let corridor = match S2PolylineCorridor::new_checked(pts, radius_angle) {
        Ok(c) => c
        Err(AntipodalEdge(_)) =>
          return api_error_json(
            "route contains antipodal consecutive waypoints",
            error_code="AntipodalEdge",
          )
        Err(ResourceLimit) =>
          return api_error_json(
            "route exceeds waypoint budget",
            error_code="ResourceLimit",
          )
        Err(_) => return api_error_json("invalid route parameters")
      }
      let ids = if interior && corridor.radius.length2 <= 0.0 {
        []
      } else {
        match
          coverer.get_covering_internal_checked(
            corridor, interior, max_work, max_output_cells,
          ) {
          Ok(arr) => arr
          Err(ResourceLimit) =>
            return api_error_json(
              "covering exceeded resource budget",
              error_code="ResourceLimit",
            )
          Err(_) => return api_error_json("covering failed")
        }
      }
      let samples : Array[S2Point] = []
      for i = 0; i < corridor.points.length(); i = i + 1 {
        samples.push(corridor.points[i])
        if i + 1 < corridor.points.length() {
          let mid = corridor.points[i].add(corridor.points[i + 1])
          if mid.norm2() > 0.0 {
            samples.push(mid.normalize())
          }
        }
      }
      // Honest exact spherical area for route corridor (B24):
      // - full radius >= pi -> 4*pi
      // - 1 distinct waypoint -> exact S2Cap area (e.g. 120 deg -> 3*pi)
      // - 2 distinct waypoints with r <= pi/2 -> exact single-segment capsule
      //   2 * L * sin(r) + 4 * pi * sin^2(r/2) (cancellation-free!)
      // - multi-segment routes (e.g. [A, B, A]) or r > pi/2 on segments -> None (JSON null).
      let region_area_sr : Double? = if radius_rad >= @math.PI {
        Some(4.0 * @math.PI)
      } else if corridor.points.length() == 1 {
        Some(S2Cap::from_center_angle(corridor.points[0], radius_angle).area())
      } else if corridor.points.length() == 2 && radius_rad <= m_pi_2 {
        let seg_len = corridor.points[0].angle(corridor.points[1])
        let sin_half = @math.sin(0.5 * radius_rad)
        let cap_area = 4.0 * @math.PI * sin_half * sin_half
        Some(
          Double::min(
            4.0 * @math.PI,
            2.0 * seg_len * @math.sin(radius_rad) + cap_area,
          ),
        )
      } else {
        None
      }
      let verification = verify_covering_honest(
        corridor, ids, interior, samples,
      )
      // Dimension-aware + geodesic-tessellated + antimeridian-cut route geometry (M8, M12).
      let route_geom = geodesic_polyline_to_geojson_geom(corridor.points)
      let route_props : Map[String, Json] = Map([])
      route_props["kind"] = Json::string("s2_route")
      route_props["corridor_km"] = safe_json_number(
        radius_rad * EARTH_RADIUS_KM,
      )
      build_cover_response_json(
        "route",
        interior,
        ids,
        region_area_sr,
        verification,
        Some(make_feature_json(route_geom, route_props)),
      )
    }
    _ => api_error_json("unsupported mode: " + mode)
  }
}

// ============================================================================
// Batch shape-index JSON API (M1)
// ============================================================================

///|
/// Limit the raw request before any loop validation, spatial covering or
/// pairwise intersections. Count closing coordinates and repeated vertices
/// even if the geometry parser later normalizes them away.
const SHAPE_QUERY_MAX_VERTICES : Int32 = 8192

///|
const SHAPE_QUERY_MAX_EDGES : Int32 = 8000

///|
priv struct ShapePolygonBudget {
  mut remaining : Int32
  mut exceeded : Bool
}

///|
/// Reserve points, line segments and query targets first. Each polygon
/// vertex produced by RFC 7946 tessellation then consumes one edge too.
fn shape_polygon_budget(
  shapes : Array[Json],
  queries : Array[Json],
) -> ShapePolygonBudget? {
  let mut polygon_vertices = 0
  let mut polygon_edges = 0
  let mut vertices = 0
  let mut edges = 0
  for batch in [shapes, queries] {
    for item in batch {
      guard item is Object(obj) else { continue }
      guard obj.get("coordinates") is Some(Array(coords)) else { continue }
      match obj.get("type") {
        Some(String("point")) => {
          vertices = vertices + 1
          edges = edges + 1
        }
        Some(String("contains_point")) | Some(String("closest_edge")) =>
          vertices = vertices + 1
        Some(String("polyline")) => {
          if coords.length() > MAX_POLYLINE_POINTS {
            return None
          }
          vertices = vertices + coords.length()
          edges = edges + Int32::max(0, coords.length() - 1)
        }
        Some(String("polygon")) | Some(String("intersects_polygon")) => {
          if coords.length() > MAX_POLYGON_LOOPS {
            return None
          }
          for ring in coords {
            if ring is Array(positions) {
              polygon_vertices += positions.length()
              polygon_edges += Int32::max(0, positions.length() - 1)
            }
          }
        }
        _ => ()
      }
      if vertices + polygon_vertices > SHAPE_QUERY_MAX_VERTICES ||
        edges + polygon_edges > SHAPE_QUERY_MAX_EDGES {
        return None
      }
    }
  }
  Some({
    remaining: Int32::min(
      SHAPE_QUERY_MAX_VERTICES - vertices,
      SHAPE_QUERY_MAX_EDGES - edges,
    ),
    exceeded: false,
  })
}

///|
fn parse_shape_polygon(
  coordinates : Json,
  budget : ShapePolygonBudget,
) -> Result[S2Polygon, String] {
  if coordinates is Array(rings) && rings.is_empty() {
    return Ok(S2Polygon::empty())
  }
  let geometry : Map[String, Json] = Map([])
  geometry["type"] = Json::string("Polygon")
  geometry["coordinates"] = coordinates
  match
    parse_geojson_polygon_json_with_limit(
      Json::object(geometry),
      MAX_POLYGON_LOOPS,
      budget.remaining,
    ) {
    Ok(polygon) => {
      budget.remaining -= S2Shape::polygon(polygon).num_edges()
      Ok(polygon)
    }
    Err(ResourceLimit) => {
      budget.exceeded = true
      Err("polygon exceeds vertex or edge budget")
    }
    Err(_) => Err("invalid polygon coordinates")
  }
}

///|
fn shape_request_error(budget : ShapePolygonBudget, message : String) -> String {
  if budget.exceeded {
    api_error_json(message, error_code="ResourceLimit")
  } else {
    api_error_json(message)
  }
}

///|
/// Both date-line longitudes and every longitude at a pole identify the
/// same vertex. Canonicalize those exact aliases before trig conversion.
fn shape_position(lat : Double, lng : Double) -> S2Point {
  if lat.abs() == 90.0 {
    S2Point::from_raw(0.0, 0.0, lat / 90.0)
  } else {
    S2LatLng::from_degrees(lat, if lng == -180.0 { 180.0 } else { lng }).to_point()
  }
}

///|
/// Parses a GeoJSON-style shape from a request object. Coordinates are always
/// `[lng, lat]`, matching RFC 7946 and the existing cover API.
fn api_shape_from_json(
  j : Json,
  budget : ShapePolygonBudget,
) -> Result[S2Shape, String] {
  let obj = match j {
    Object(v) => v
    _ => return Err("shape must be a JSON object")
  }
  let kind = match obj.get("type") {
    Some(String(v)) => v
    _ => return Err("shape.type must be a string")
  }
  let coordinates = match obj.get("coordinates") {
    Some(v) => v
    None => return Err("shape.coordinates is required")
  }
  match kind {
    "point" => {
      let (lat, lng) = match parse_lat_lng_pair_strict(coordinates, true) {
        Ok(v) => v
        Err(e) => return Err(e)
      }
      Ok(S2Shape::point(shape_position(lat, lng)))
    }
    "polyline" => {
      let values = match coordinates {
        Array(v) => v
        _ => return Err("polyline.coordinates must be an array")
      }
      let points : Array[S2Point] = []
      let mut previous : (Double, Double)? = None
      for i = 0; i < values.length(); i = i + 1 {
        let (lat, lng) = match parse_lat_lng_pair_strict(values[i], true) {
          Ok(v) => v
          Err(e) => return Err(e)
        }
        if previous is Some((prev_lat, prev_lng)) &&
          are_geographic_antipodes(prev_lat, prev_lng, lat, lng) {
          return Err("polyline contains antipodal consecutive vertices")
        }
        previous = Some((lat, lng))
        points.push(shape_position(lat, lng))
      }
      match S2Shape::polyline(points) {
        Ok(v) => Ok(v)
        Err(_) => Err("invalid polyline coordinates")
      }
    }
    "polygon" => parse_shape_polygon(coordinates, budget).map(S2Shape::polygon)
    _ => Err("unsupported shape.type, expected point, polyline, or polygon")
  }
}

///|
fn api_shape_vertex_model(
  obj : Map[String, Json],
) -> Result[S2VertexModel, String] {
  match obj.get("model") {
    None => Ok(S2VertexModel::SemiOpen)
    Some(String("open")) => Ok(S2VertexModel::Open)
    Some(String("semi_open")) => Ok(S2VertexModel::SemiOpen)
    Some(String("closed")) => Ok(S2VertexModel::Closed)
    Some(_) => Err("model must be open, semi_open, or closed")
  }
}

///|
fn api_shape_query_point(obj : Map[String, Json]) -> Result[S2Point, String] {
  let coordinates = match obj.get("coordinates") {
    Some(v) => v
    None => return Err("query.coordinates is required")
  }
  let (lat, lng) = match parse_lat_lng_pair_strict(coordinates, true) {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  Ok(shape_position(lat, lng))
}

///|
fn api_shape_ids_json(ids : Array[Int32]) -> Json {
  let values : Array[Json] = []
  for i = 0; i < ids.length(); i = i + 1 {
    values.push(Json::number(ids[i].to_double()))
  }
  Json::array(values)
}

///|
priv enum ShapeAnswer {
  Region(Json)
  Closest(Array[S2ClosestEdgeResult], S2ClosestEdgeStats)
}

///|
fn api_shape_query_one(
  index : S2ShapeIndex,
  query : Json,
  budget : ShapePolygonBudget,
  trace : EdgeTrace?,
) -> Result[ShapeAnswer, String] {
  let obj = match query {
    Object(v) => v
    _ => return Err("query must be a JSON object")
  }
  let kind = match obj.get("type") {
    Some(String(v)) => v
    _ => return Err("query.type must be a string")
  }
  match kind {
    "contains_point" => {
      let point = match api_shape_query_point(obj) {
        Ok(v) => v
        Err(e) => return Err(e)
      }
      let model = match api_shape_vertex_model(obj) {
        Ok(v) => v
        Err(e) => return Err(e)
      }
      let ids = S2ContainsPointQuery::new(index, model~).shape_ids(point)
      let result : Map[String, Json] = Map([])
      result["type"] = Json::string("contains_point")
      result["shape_ids"] = api_shape_ids_json(ids)
      result["contains"] = Json::boolean(ids.length() > 0)
      Ok(Region(Json::object(result)))
    }
    "intersects_polygon" => {
      guard obj.get("coordinates") is Some(coordinates) else {
        return Err("query.coordinates is required")
      }
      let polygon = match parse_shape_polygon(coordinates, budget) {
        Ok(p) => p
        Err(e) => return Err(e)
      }
      let ids = S2IntersectsQuery::new(index).polygon_shape_ids(polygon)
      let result : Map[String, Json] = Map([])
      result["type"] = Json::string("intersects_polygon")
      result["shape_ids"] = api_shape_ids_json(ids)
      result["intersects"] = Json::boolean(ids.length() > 0)
      Ok(Region(Json::object(result)))
    }
    "closest_edge" => {
      let point = match api_shape_query_point(obj) {
        Ok(v) => v
        Err(e) => return Err(e)
      }
      let max_results = match req_int_strict(obj, "max_results", 1, 1, 128) {
        Ok(v) => v
        Err(e) => return Err(e)
      }
      let max_distance = match req_opt_num_strict(obj, "max_distance_radians") {
        Ok(Some(v)) => v
        Ok(None) => @math.PI
        Err(e) => return Err(e)
      }
      if max_distance < 0.0 || max_distance > @math.PI {
        return Err("max_distance_radians must be in [0, pi]")
      }
      match
        S2ClosestEdgeQuery::new(index).run_closest(
          point, max_results, max_distance, trace,
        ) {
        Ok((hits, stats)) => Ok(Closest(hits, stats))
        Err(_) => Err("closest_edge query failed")
      }
    }
    _ => Err("unsupported query.type")
  }
}

///|
/// A decimal just above 2048 or below 1 can round to a valid Double.
/// After the ordinary range check, ensure the last nonzero digit lies
/// before the decimal point after shifting by the (possibly huge) exponent.
fn integral_trace_budget(raw : String) -> Bool {
  let mut digits = 0
  let mut decimal = -1
  let mut last = 0
  let mut exponent = 0
  let mut sign = 1
  let mut in_exp = false
  for c in raw {
    match c {
      '.' => decimal = digits
      'e' | 'E' => in_exp = true
      '-' => sign = -1
      '+' => ()
      _ =>
        if in_exp {
          if exponent <= MAX_GEOJSON_BYTES {
            exponent = 10 * exponent + c.to_int() - '0'.to_int()
          }
        } else {
          digits += 1
          if c != '0' {
            last = digits
          }
        }
    }
  }
  last <= (if decimal < 0 { digits } else { decimal }) + sign * exponent
}

///|
/// Batch shape-index API. Coordinates use RFC 7946 order `[lng, lat]`.
pub fn api_shape_query(json_request : String) -> String {
  let (too_deep, preserve) = if json_request.length() > MAX_GEOJSON_BYTES {
    (true, false)
  } else {
    json_depth_check(
      json_request,
      MAX_GEOJSON_NESTING_DEPTH,
      Some("\"max_trace_events\""),
    )
  }
  if too_deep {
    return api_error_json(
      "shape query exceeds resource budget",
      error_code="ResourceLimit",
    )
  }
  let root = @json.parse(json_request, preserve_number_repr=preserve) catch {
    _ => return api_error_json("invalid JSON request")
  }
  let obj = match root {
    Object(v) => v
    _ => return api_error_json("request must be a JSON object")
  }
  let include_stats = match req_bool_strict(obj, "include_stats", false) {
    Ok(v) => v
    Err(e) => return api_error_json(e, error_code="InvalidInput")
  }
  let include_trace = match req_bool_strict(obj, "include_trace", false) {
    Ok(v) => v
    Err(e) => return api_error_json(e, error_code="InvalidInput")
  }
  let cap = match req_int_strict(obj, "max_trace_events", 512, 1, 2048) {
    Ok(v) => v
    Err(e) => return api_error_json(e, error_code="InvalidInput")
  }
  if obj.get("max_trace_events") is Some(Number(_, repr=Some(raw))) &&
    !integral_trace_budget(raw) {
    return api_error_json(
      "field 'max_trace_events' must be an integer",
      error_code="InvalidInput",
    )
  }
  // Validate the trace contract before general query-count and geometry
  // budgets, including a missing/non-array batch and more than 256 queries.
  if include_trace {
    guard obj.get("queries") is Some(Array([Object(q)])) &&
      q.get("type") is Some(String("closest_edge")) else {
      return api_error_json(
        "include_trace requires exactly one closest_edge query",
        error_code="InvalidInput",
      )
    }
  }
  let cell_level = match
    req_int_strict(obj, "cell_level", 12, 0, MAX_CELL_LEVEL) {
    Ok(v) => v
    Err(e) => return api_error_json(e)
  }
  let max_cells_per_shape = match
    req_int_strict(obj, "max_cells_per_shape", 32, 1, 256) {
    Ok(v) => v
    Err(e) => return api_error_json(e)
  }
  let adaptive = match req_bool_strict(obj, "adaptive", true) {
    Ok(v) => v
    Err(e) => return api_error_json(e)
  }
  let shapes_json = match obj.get("shapes") {
    Some(Array(v)) => v
    Some(_) => return api_error_json("shapes must be an array")
    None => return api_error_json("missing required field: shapes")
  }
  let queries_json = match obj.get("queries") {
    Some(Array(v)) => v
    Some(_) => return api_error_json("queries must be an array")
    None => return api_error_json("missing required field: queries")
  }
  if shapes_json.length() > 256 || queries_json.length() > 256 {
    return api_error_json(
      "shape or query count exceeds resource budget",
      error_code="ResourceLimit",
    )
  }
  guard shape_polygon_budget(shapes_json, queries_json) is Some(budget) else {
    return api_error_json(
      "shape query exceeds vertex or edge budget",
      error_code="ResourceLimit",
    )
  }
  let shapes : Array[S2Shape] = []
  for i = 0; i < shapes_json.length(); i = i + 1 {
    match api_shape_from_json(shapes_json[i], budget) {
      Ok(v) => shapes.push(v)
      Err(e) =>
        return shape_request_error(budget, "shape[" + i.to_string() + "]: " + e)
    }
  }
  let index = match
    S2ShapeIndex::from_shapes(
      shapes,
      cell_level~,
      max_cells_per_shape~,
      adaptive~,
    ) {
    Ok(v) => v
    Err(ResourceLimit) =>
      return api_error_json(
        "shape index exceeds resource budget",
        error_code="ResourceLimit",
      )
    Err(_) => return api_error_json("failed to build shape index")
  }
  let trace = if include_trace { Some(EdgeTrace::new(cap)) } else { None }
  let answers : Array[ShapeAnswer] = []
  for i = 0; i < queries_json.length(); i = i + 1 {
    match api_shape_query_one(index, queries_json[i], budget, trace) {
      Ok(v) => answers.push(v)
      Err(e) =>
        return shape_request_error(budget, "query[" + i.to_string() + "]: " + e)
    }
  }
  render_shape_response(index, answers, include_stats, trace)
}
