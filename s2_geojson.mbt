///|
/// Standard RFC 7946 GeoJSON exporter and parser for MoonS2 regions (`S2Cell`,
/// `S2CellUnion`, `S2Cap`, `S2LatLngRect`, `S2Loop`, `S2Polygon`), featuring:
/// - Geodesic <-> Cartesian edge tessellation (`GEOJSON_TESSELLATION_TOLERANCE_DEG`)
/// - Unified vertical-line half-plane polygon clipping at `+/-180 deg` preserving
///   concave multi-components, uncut holes, and antimeridian-crossing holes
/// - Proper polar-seam and complement/full-world chart representations
/// - Dimension-aware `Point` / `LineString` / `Polygon` / `MultiPolygon` emission
/// - Strict RFC 7946 structural, LinearRing, geographic domain, and resource-limit validation.

///|
const EARTH_RADIUS_KM : Double = 6371.01

///|
const STERADIANS_TO_KM2 : Double = EARTH_RADIUS_KM * EARTH_RADIUS_KM

///|
/// Default maximum byte length accepted by GeoJSON parsers (`2 MiB`).
pub const MAX_GEOJSON_BYTES : Int32 = 2097152

///|
/// Default maximum sampling segments for `cap_to_geojson` (`4096`).
pub const MAX_GEOJSON_SEGMENTS : Int32 = 4096

///|
/// Maximum JSON nesting depth accepted by GeoJSON parsers.
const MAX_GEOJSON_NESTING_DEPTH : Int32 = 32

///|
/// Default angular deviation tolerance (degrees) for geodesic <-> Cartesian edge tessellation.
pub const GEOJSON_TESSELLATION_TOLERANCE_DEG : Double = 0.01

///|
let geojson_tess_tol_rad : Double = GEOJSON_TESSELLATION_TOLERANCE_DEG *
  (@math.PI / 180.0)

///|
/// Pre-parse nesting-depth guard skipping JSON string literals to bound parser
/// depth strictly at `max_depth` before `@json.parse` allocates.
fn json_exceeds_depth(s : String, max_depth : Int32) -> Bool {
  json_depth_check(s, max_depth, None).0
}

///|
/// Optionally flag a top-level key during the existing depth pass. A top-level
/// escape may encode the same key. Let the JSON parser resolve it exactly.
fn json_depth_check(
  s : String,
  max_depth : Int32,
  quoted_key : String?,
) -> (Bool, Bool) {
  let mut depth = 0
  let mut in_str = false
  let mut escaped = false
  let mut possible_key = false
  for i = 0; i < s.length(); i = i + 1 {
    let ch = s.code_unit_at(i).to_int()
    if in_str {
      if escaped {
        escaped = false
      } else if ch == 92 { // '\'
        escaped = true
        if depth == 1 {
          possible_key = true
        }
      } else if ch == 34 { // '"'
        in_str = false
      }
    } else if ch == 34 { // '"'
      in_str = true
      if depth == 1 &&
        !possible_key &&
        quoted_key is Some(key) &&
        s[i:].has_prefix(key) {
        possible_key = true
      }
    } else if ch == 123 || ch == 91 { // '{' or '['
      depth = depth + 1
      if depth > max_depth {
        return (true, possible_key)
      }
    } else if ch == 125 || ch == 93 { // '}' or ']'
      if depth > 0 {
        depth = depth - 1
      }
    }
  }
  (false, possible_key)
}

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
fn safe_json_number(v : Double) -> Json {
  if v.is_finite() {
    Json::number(v)
  } else {
    Json::null()
  }
}

///|
fn json_coord(lng_deg : Double, lat_deg : Double) -> Json {
  Json::array([safe_json_number(lng_deg), safe_json_number(lat_deg)])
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
fn world_ring_ccw() -> Array[(Double, Double)] {
  [(-180.0, -90.0), (180.0, -90.0), (180.0, 90.0), (-180.0, 90.0)]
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

///|
fn make_point_geom(lng_deg : Double, lat_deg : Double) -> Json {
  let g : Map[String, Json] = Map([])
  g["type"] = Json::string("Point")
  g["coordinates"] = json_coord(lng_deg, lat_deg)
  Json::object(g)
}

// ============================================================================
// Geodesic <-> Cartesian Edge Tessellation (B23) & Antimeridian Line Splitting (M12)
// ============================================================================

///|
/// Unwraps `lng2` so `lng2 - lng1` lies in `[-180, +180]`.
fn unwrap_lng_near(ref_lng : Double, lng : Double) -> Double {
  let mut d = lng - ref_lng
  while d > 180.0 {
    d = d - 360.0
  }
  while d < -180.0 {
    d = d + 360.0
  }
  ref_lng + d
}

///|
fn normalize_lng_deg(lng : Double) -> Double {
  let mut x = lng
  while x > 180.0 {
    x = x - 360.0
  }
  while x < -180.0 {
    x = x + 360.0
  }
  x
}

///|
/// Recursively tessellates spherical geodesic `(a, b)` into `(lng_deg, lat_deg)`
/// vertices (appending all intermediate vertices and `b`, excluding `a`) until
/// spherical-vs-Cartesian midpoint angular error is `<= geojson_tess_tol_rad`.
fn tessellate_geodesic_edge_rec(
  a : S2Point,
  b : S2Point,
  la : (Double, Double),
  lb : (Double, Double),
  depth : Int32,
  out : Array[(Double, Double)],
) -> Unit {
  if depth >= 7 || out.length() >= MAX_LOOP_VERTICES {
    out.push(lb)
    return
  }
  let mid_sum = a.add(b)
  if mid_sum.norm2() <= 1.0e-24 {
    out.push(lb)
    return
  }
  let p_geo = mid_sum.normalize()
  let lb_unwrapped_lng = unwrap_lng_near(la.0, lb.0)
  let cart_lng = normalize_lng_deg(0.5 * (la.0 + lb_unwrapped_lng))
  let cart_lat = 0.5 * (la.1 + lb.1)
  let p_cart = S2LatLng::from_degrees(cart_lat, cart_lng).to_point()
  let span_lng = (lb_unwrapped_lng - la.0).abs()
  if p_geo.angle(p_cart) > geojson_tess_tol_rad ||
    (span_lng > 45.0 && (la.1.abs() > 1.0e-6 || lb.1.abs() > 1.0e-6)) {
    let ll_mid = S2LatLng::from_point(p_geo)
    let lm = (ll_mid.lng_degrees(), ll_mid.lat_degrees())
    tessellate_geodesic_edge_rec(a, p_geo, la, lm, depth + 1, out)
    tessellate_geodesic_edge_rec(p_geo, b, lm, lb, depth + 1, out)
  } else {
    out.push(lb)
  }
}

///|
/// Tessellates a closed `S2Loop` into `(lng_deg, lat_deg)` vertices following
/// its spherical geodesics within `GEOJSON_TESSELLATION_TOLERANCE_DEG`.
fn tessellate_loop_to_degrees(ring : S2Loop) -> Array[(Double, Double)] {
  let n = ring.vertices.length()
  let out : Array[(Double, Double)] = []
  if n == 0 {
    return out
  }
  let raw_ll : Array[(Double, Double)] = []
  for i = 0; i < n; i = i + 1 {
    let ll = S2LatLng::from_point(ring.vertices[i])
    raw_ll.push((ll.lng_degrees(), ll.lat_degrees()))
  }
  for i = 0; i < n; i = i + 1 {
    let a = ring.vertices[i]
    let b = ring.vertices[(i + 1) % n]
    let la = raw_ll[i]
    let lb = raw_ll[(i + 1) % n]
    // A pole has one chart longitude per incident meridian. Connecting
    // both arcs to atan2(0, 0) would invent a wedge at longitude zero.
    if is_polar_vertex(a) {
      append_pole_edge(out, raw_ll[(i + n - 1) % n].0, lb.0, a.z)
      if i + 1 < n {
        out.push(lb)
      }
      continue
    }
    if i == 0 {
      out.push(la)
    }
    if is_polar_vertex(b) {
      continue
    }
    let pole = interior_meridian_pole(a, b)
    if pole != 0.0 {
      append_pole_edge(out, la.0, lb.0, pole)
      if i + 1 < n {
        out.push(lb)
      }
      continue
    }
    if i + 1 < n {
      tessellate_geodesic_edge_rec(a, b, la, lb, 0, out)
    } else {
      // Closing edge: collect intermediate points without duplicating out[0].
      let tmp : Array[(Double, Double)] = []
      tessellate_geodesic_edge_rec(a, b, la, lb, 0, tmp)
      for k = 0; k + 1 < tmp.length(); k = k + 1 {
        out.push(tmp[k])
      }
    }
  }
  out
}

///|
/// Recursively tessellates a Cartesian RFC 7946 edge `(lng1, lat1) -> (lng2, lat2)`
/// into unit `S2Point`s (appending intermediate points and `p2`, excluding `p1`)
/// until spherical-vs-Cartesian midpoint deviation is `<= geojson_tess_tol_rad`.
fn tessellate_cartesian_edge_to_s2(
  lng1 : Double,
  lat1 : Double,
  lng2 : Double,
  lat2 : Double,
  p1 : S2Point,
  p2 : S2Point,
  depth : Int32,
  max_vertices : Int32,
  out : Array[S2Point],
) -> Result[Unit, S2Error] {
  if out.length() >= max_vertices {
    return Err(ResourceLimit)
  }
  if depth >= 7 {
    if out.length() == 0 || out[out.length() - 1] != p2 {
      out.push(p2)
    }
    return Ok(())
  }
  let mid_lng = 0.5 * (lng1 + lng2)
  let mid_lat = 0.5 * (lat1 + lat2)
  let p_cart = S2LatLng::from_degrees(mid_lat, mid_lng).to_point()
  let mid_sum = p1.add(p2)
  let need_split = if mid_sum.norm2() <= 1.0e-24 {
    true
  } else {
    let p_geo = mid_sum.normalize()
    p_cart.angle(p_geo) > geojson_tess_tol_rad
  }
  if need_split {
    match
      tessellate_cartesian_edge_to_s2(
        lng1,
        lat1,
        mid_lng,
        mid_lat,
        p1,
        p_cart,
        depth + 1,
        max_vertices,
        out,
      ) {
      Ok(_) => ()
      Err(e) => return Err(e)
    }
    tessellate_cartesian_edge_to_s2(
      mid_lng,
      mid_lat,
      lng2,
      lat2,
      p_cart,
      p2,
      depth + 1,
      max_vertices,
      out,
    )
  } else {
    if out.length() == 0 || out[out.length() - 1] != p2 {
      out.push(p2)
    }
    Ok(())
  }
}

///|
/// Splits a `(lng_deg, lat_deg)` polyline cleanly at paired `+180/-180` seam
/// positions, returning `Point` (1 pt), `LineString` (no crossings), or
/// `MultiLineString` (antimeridian crossings).
fn split_antimeridian_linestring_json(raw : Array[(Double, Double)]) -> Json {
  let n = raw.length()
  if n == 0 {
    return Json::null()
  }
  if n == 1 {
    return make_point_geom(raw[0].0, raw[0].1)
  }
  let pieces : Array[Array[(Double, Double)]] = []
  let mut cur : Array[(Double, Double)] = [raw[0]]
  for i = 0; i + 1 < n; i = i + 1 {
    let (x1, y1) = raw[i]
    let (x2, y2) = raw[i + 1]
    let dx = x2 - x1
    if dx > 180.0 {
      // Short step crosses west across -180 -> +180.
      let ux2 = x2 - 360.0
      let denom = ux2 - x1
      let t = if denom.abs() > 1.0e-15 { (-180.0 - x1) / denom } else { 0.5 }
      let yc = y1 + t * (y2 - y1)
      cur.push((-180.0, yc))
      pieces.push(cur)
      cur = [(180.0, yc), (x2, y2)]
    } else if dx < -180.0 {
      // Short step crosses east across +180 -> -180.
      let ux2 = x2 + 360.0
      let denom = ux2 - x1
      let t = if denom.abs() > 1.0e-15 { (180.0 - x1) / denom } else { 0.5 }
      let yc = y1 + t * (y2 - y1)
      cur.push((180.0, yc))
      pieces.push(cur)
      cur = [(-180.0, yc), (x2, y2)]
    } else {
      cur.push((x2, y2))
    }
  }
  pieces.push(cur)
  if pieces.length() == 1 {
    let coords : Array[Json] = []
    let p = pieces[0]
    for i = 0; i < p.length(); i = i + 1 {
      coords.push(json_coord(p[i].0, p[i].1))
    }
    let g : Map[String, Json] = Map([])
    g["type"] = Json::string("LineString")
    g["coordinates"] = Json::array(coords)
    Json::object(g)
  } else {
    let lines : Array[Json] = []
    for k = 0; k < pieces.length(); k = k + 1 {
      let p = pieces[k]
      if p.length() >= 2 {
        let coords : Array[Json] = []
        for i = 0; i < p.length(); i = i + 1 {
          coords.push(json_coord(p[i].0, p[i].1))
        }
        lines.push(Json::array(coords))
      }
    }
    let g : Map[String, Json] = Map([])
    g["type"] = Json::string("MultiLineString")
    g["coordinates"] = Json::array(lines)
    Json::object(g)
  }
}

///|
/// Tessellates a spherical polyline into RFC 7946 `Point` / `LineString` /
/// `MultiLineString` with antimeridian cutting.
fn geodesic_polyline_to_geojson_geom(pts : Array[S2Point]) -> Json {
  let n = pts.length()
  if n == 0 {
    return Json::null()
  }
  if n == 1 {
    let ll = S2LatLng::from_point(pts[0])
    return make_point_geom(ll.lng_degrees(), ll.lat_degrees())
  }
  let deg_pts : Array[(Double, Double)] = []
  let ll0 = S2LatLng::from_point(pts[0])
  let mut prev_ll = (ll0.lng_degrees(), ll0.lat_degrees())
  deg_pts.push(prev_ll)
  for i = 0; i + 1 < n; i = i + 1 {
    let lln = S2LatLng::from_point(pts[i + 1])
    let next_ll = (lln.lng_degrees(), lln.lat_degrees())
    tessellate_geodesic_edge_rec(
      pts[i],
      pts[i + 1],
      prev_ll,
      next_ll,
      0,
      deg_pts,
    )
    prev_ll = next_ll
  }
  split_antimeridian_linestring_json(deg_pts)
}

// ============================================================================
// Unified Vertical-Line Polygon Clipper & Planar Ring Topology (B19, B20, B21)
// ============================================================================

///|
/// Signed 2D planar area of a closed ring (`> 0` = CCW exterior, `< 0` = CW hole).
fn signed_area_2d(ring : Array[(Double, Double)]) -> Double {
  let n = ring.length()
  if n < 3 {
    return 0.0
  }
  // Translate before taking products. Otherwise a centimetre-scale
  // ring far from (0,0) can lose its entire area to cancellation.
  let (x0, y0) = ring[0]
  let mut sum = 0.0
  let mut correction = 0.0
  for i = 1; i + 1 < n; i = i + 1 {
    let (x1, y1) = ring[i]
    let (x2, y2) = ring[i + 1]
    let term = (x1 - x0) * (y2 - y0) - (x2 - x0) * (y1 - y0) - correction
    let next = sum + term
    correction = next - sum - term
    sum = next
  }
  0.5 * sum
}

///|
fn reverse_ring_2d(ring : Array[(Double, Double)]) -> Array[(Double, Double)] {
  let out : Array[(Double, Double)] = []
  for i = ring.length() - 1; i >= 0; i = i - 1 {
    out.push(ring[i])
  }
  out
}

///|
fn ensure_ring_orientation(
  ring : Array[(Double, Double)],
  want_ccw : Bool,
) -> Array[(Double, Double)] {
  let a = signed_area_2d(ring)
  if (want_ccw && a < 0.0) || (!want_ccw && a > 0.0) {
    reverse_ring_2d(ring)
  } else {
    ring
  }
}

///|
fn shift_ring_x(
  ring : Array[(Double, Double)],
  delta_x : Double,
) -> Array[(Double, Double)] {
  let out : Array[(Double, Double)] = []
  for i = 0; i < ring.length(); i = i + 1 {
    out.push((ring[i].0 + delta_x, ring[i].1))
  }
  out
}

///|
/// 2D ray-casting point-in-ring test for assigning uncut holes to enclosing shells.
fn planar_ring_contains_point(
  ring : Array[(Double, Double)],
  px : Double,
  py : Double,
) -> Bool {
  let n = ring.length()
  if n < 3 {
    return false
  }
  let mut inside = false
  for i = 0; i < n; i = i + 1 {
    let (x1, y1) = ring[i]
    let (x2, y2) = ring[(i + 1) % n]
    if (y1 > py) != (y2 > py) {
      let x_int = x1 + (py - y1) * (x2 - x1) / (y2 - y1)
      if px < x_int {
        inside = !inside
      }
    }
  }
  inside
}

///|
/// Returns a representative interior-or-boundary sample point of a 2D ring.
fn planar_ring_sample_point(ring : Array[(Double, Double)]) -> (Double, Double) {
  let n = ring.length()
  if n == 0 {
    return (0.0, 0.0)
  }
  let mut sx = 0.0
  let mut sy = 0.0
  for i = 0; i < n; i = i + 1 {
    sx = sx + ring[i].0
    sy = sy + ring[i].1
  }
  let cx = sx / n.to_double()
  let cy = sy / n.to_double()
  if planar_ring_contains_point(ring, cx, cy) {
    return (cx, cy)
  }
  // Fallback: midpoint of first edge nudged slightly inward.
  let (x0, y0) = ring[0]
  let (x1, y1) = ring[1 % n]
  (0.5 * (x0 + x1), 0.5 * (y0 + y1))
}

///|
priv struct CutChain {
  start_y : Double
  end_y : Double
  pts : Array[(Double, Double)]
}

///|
priv struct CutEvent {
  y : Double
  is_enter : Bool
  chain_idx : Int32
}

///|
/// Cleans consecutive duplicate vertices and closing duplicate from a 2D ring.
fn clean_ring_2d(ring : Array[(Double, Double)]) -> Array[(Double, Double)] {
  let out : Array[(Double, Double)] = []
  for i = 0; i < ring.length(); i = i + 1 {
    let p = ring[i]
    if out.length() == 0 {
      out.push(p)
    } else {
      let prev = out[out.length() - 1]
      if (p.0 - prev.0).abs() > 1.0e-12 || (p.1 - prev.1).abs() > 1.0e-12 {
        out.push(p)
      }
    }
  }
  while out.length() > 1 {
    let first = out[0]
    let last = out[out.length() - 1]
    if (first.0 - last.0).abs() <= 1.0e-12 &&
      (first.1 - last.1).abs() <= 1.0e-12 {
      let _ = out.pop()
    } else {
      break
    }
  }
  out
}

///|
/// Unified vertical-line half-plane polygon clipper (`x <= cut` if `keep_le`,
/// else `x >= cut`). Accepts ALL boundary rings of a filled region simultaneously
/// (CCW outer shells and CW holes), extracting EVERY connected component,
/// incorporating cut holes seamlessly into the clipped boundary, preserving
/// uncut holes intact, discarding outside grazing vertices/whiskers, and splitting
/// inside-touching pinch vertices on `x = cut` cleanly (R-B3).
fn clip_region_halfplane_x(
  rings : Array[Array[(Double, Double)]],
  cut : Double,
  keep_le : Bool,
) -> Array[Array[(Double, Double)]] {
  let untouched : Array[Array[(Double, Double)]] = []
  let chains : Array[CutChain] = []
  for r = 0; r < rings.length(); r = r + 1 {
    let ring = rings[r]
    let n = ring.length()
    if n < 3 {
      continue
    }
    let mut any_strict_in = false
    let mut any_strict_out = false
    let mut first_enter_edge = -1
    for i = 0; i < n; i = i + 1 {
      let x1 = ring[i].0
      let x2 = ring[(i + 1) % n].0
      let in1 = if keep_le { x1 < cut } else { x1 > cut }
      let in2 = if keep_le { x2 < cut } else { x2 > cut }
      let out1 = if keep_le { x1 > cut } else { x1 < cut }
      if in1 {
        any_strict_in = true
      }
      if out1 {
        any_strict_out = true
      }
      if !in1 && in2 && first_enter_edge < 0 {
        first_enter_edge = i
      }
    }
    if !any_strict_in {
      continue
    }
    if !any_strict_out {
      untouched.push(ring)
      continue
    }
    if first_enter_edge < 0 {
      continue
    }
    // Walk ring starting from a strict ENTER edge (!in1 && in2). Using strict
    // inequality guarantees every chain has >= 1 strictly interior vertex,
    // eliminates all outside grazing spikes/whiskers, and cleanly splits
    // inside-touching pinch vertices on x == cut into simple components.
    let mut in_chain = false
    let mut cur_pts : Array[(Double, Double)] = []
    let mut cur_start_y = 0.0
    for step = 0; step < n; step = step + 1 {
      let i = (first_enter_edge + step) % n
      let (x1, y1) = ring[i]
      let (x2, y2) = ring[(i + 1) % n]
      let in1 = if keep_le { x1 < cut } else { x1 > cut }
      let in2 = if keep_le { x2 < cut } else { x2 > cut }
      if !in1 && in2 {
        let dx = x2 - x1
        let yc = if (x1 - cut).abs() <= 1.0e-15 {
          y1
        } else if dx.abs() > 1.0e-15 {
          y1 + (cut - x1) / dx * (y2 - y1)
        } else {
          y1
        }
        cur_start_y = yc
        cur_pts = [(cut, yc), (x2, y2)]
        in_chain = true
      } else if in1 && in2 {
        if in_chain {
          cur_pts.push((x2, y2))
        }
      } else if in1 && !in2 {
        if in_chain {
          let dx = x2 - x1
          let yc = if (x2 - cut).abs() <= 1.0e-15 {
            y2
          } else if dx.abs() > 1.0e-15 {
            y1 + (cut - x1) / dx * (y2 - y1)
          } else {
            y2
          }
          cur_pts.push((cut, yc))
          chains.push({ start_y: cur_start_y, end_y: yc, pts: cur_pts, })
          in_chain = false
          cur_pts = []
        }
      }
    }
  }
  let m = chains.length()
  if m == 0 {
    return untouched
  }
  // Collect all ENTER and EXIT crossings along x = cut and sort in cut-traversal
  // direction (ascending y for x <= cut; descending y for x >= cut).
  // On equal y (pinch vertex on x == cut), order ENTER before EXIT so the two
  // lobes close into disjoint simple polygons rather than self-touching.
  let events : Array[CutEvent] = []
  for c = 0; c < m; c = c + 1 {
    events.push({ y: chains[c].start_y, is_enter: true, chain_idx: c, })
    events.push({ y: chains[c].end_y, is_enter: false, chain_idx: c, })
  }
  events.sort_by(fn(a, b) {
    if a.y != b.y {
      if keep_le {
        if a.y < b.y {
          -1
        } else {
          1
        }
      } else if a.y > b.y {
        -1
      } else {
        1
      }
    } else if a.is_enter == b.is_enter {
      0
    } else if a.is_enter {
      -1
    } else {
      1
    }
  })
  // Pair consecutive (EXIT -> ENTER) events along the cut line.
  let next_chain : Array[Int32] = Array::make(m, -1)
  let mut idx = 0
  while idx + 1 < events.length() {
    let e0 = events[idx]
    let e1 = events[idx + 1]
    if !e0.is_enter && e1.is_enter {
      next_chain[e0.chain_idx] = e1.chain_idx
    } else if e0.is_enter && !e1.is_enter {
      next_chain[e1.chain_idx] = e0.chain_idx
    }
    idx = idx + 2
  }
  // Trace closed cycles across chains.
  let visited : Array[Bool] = Array::make(m, false)
  for start = 0; start < m; start = start + 1 {
    if visited[start] {
      continue
    }
    let cycle : Array[(Double, Double)] = []
    let mut cur = start
    let mut guard_steps = 0
    while cur >= 0 && !visited[cur] && guard_steps <= m {
      visited[cur] = true
      guard_steps = guard_steps + 1
      let pts = chains[cur].pts
      for k = 0; k < pts.length(); k = k + 1 {
        cycle.push(pts[k])
      }
      cur = next_chain[cur]
    }
    let cleaned = clean_ring_2d(cycle)
    if cleaned.length() >= 3 && signed_area_2d(cleaned).abs() > 1.0e-18 {
      untouched.push(cleaned)
    }
  }
  untouched
}

///|
/// Unwraps a non-polar `(lng, lat)` ring continuously near `anchor_lng`.
fn unwrap_ring_continuous(
  raw : Array[(Double, Double)],
  anchor_lng : Double,
) -> Array[(Double, Double)] {
  let n = raw.length()
  if n == 0 {
    return []
  }
  let out : Array[(Double, Double)] = []
  let mut cur = unwrap_lng_near(anchor_lng, raw[0].0)
  out.push((cur, raw[0].1))
  for i = 1; i < n; i = i + 1 {
    cur = unwrap_lng_near(cur, raw[i].0)
    out.push((cur, raw[i].1))
  }
  out
}

///|
/// Unwraps a single-pole-encircling `S2Loop` continuously across its full 360-deg
/// longitude period (west-to-east, `end.0 == start.0 + 360.0`), preserving
/// non-monotone excursions across `+/-180` without horizontal tears (P0-3).
fn polar_loop_to_continuous_period_we(ring : S2Loop) -> Array[(Double, Double)] {
  let raw = tessellate_loop_to_degrees(ring)
  let n = raw.length()
  if n < 3 {
    return [(-180.0, 0.0), (180.0, 0.0)]
  }
  let pts : Array[(Double, Double)] = []
  let mut cur = raw[0].0
  pts.push((cur, raw[0].1))
  for i = 1; i < n; i = i + 1 {
    cur = unwrap_lng_near(cur, raw[i].0)
    pts.push((cur, raw[i].1))
  }
  let end_x = unwrap_lng_near(cur, raw[0].0)
  pts.push((end_x, raw[0].1))
  let span = end_x - pts[0].0
  if span.abs() < 180.0 {
    return [(-180.0, 0.0), (180.0, 0.0)]
  }
  if span < 0.0 {
    let rev : Array[(Double, Double)] = []
    for i = pts.length() - 1; i >= 0; i = i - 1 {
      rev.push(pts[i])
    }
    rev
  } else {
    pts
  }
}

///|
/// Tiles a continuous west-to-east 360-deg periodic curve across enough integer
/// longitude periods so that:
/// - the tiled start lies strictly `<= -pad_x` and no earlier period reaches `> -pad_x`
/// - the tiled end lies strictly `>= +pad_x` and no later period reaches `< +pad_x`
/// guaranteeing all `+/-180` crossings of even non-monotone loops are captured
/// cleanly with zero 357-deg chart tears (P0-3).
fn tile_polar_period_for_chart(
  we : Array[(Double, Double)],
  pad_x : Double,
) -> Array[(Double, Double)] {
  let m = we.length()
  if m < 2 {
    return [(-pad_x, 0.0), (pad_x, 0.0)]
  }
  let x0 = we[0].0
  let x_end = we[m - 1].0
  let mut u_min = @double.infinity
  let mut u_max = -@double.infinity
  for i = 0; i < m; i = i + 1 {
    let x = we[i].0
    if x < u_min {
      u_min = x
    }
    if x > u_max {
      u_max = x
    }
  }
  let k_lo_a = ((-pad_x - u_max) / 360.0).floor().to_int()
  let k_lo_b = ((-pad_x - x0) / 360.0).floor().to_int()
  let mut k_lo = if k_lo_a < k_lo_b { k_lo_a } else { k_lo_b }
  let k_hi_a = ((pad_x - u_min) / 360.0).ceil().to_int()
  let k_hi_b = ((pad_x - x_end) / 360.0).ceil().to_int()
  let mut k_hi = if k_hi_a > k_hi_b { k_hi_a } else { k_hi_b }
  // Safety bound on total tiled periods.
  if k_hi - k_lo > 24 {
    k_lo = -4
    k_hi = 4
  }
  let out : Array[(Double, Double)] = []
  for k = k_lo; k <= k_hi; k = k + 1 {
    let shift = 360.0 * k.to_double()
    let start_i = if k == k_lo { 0 } else { 1 }
    for i = start_i; i < m; i = i + 1 {
      out.push((we[i].0 + shift, we[i].1))
    }
  }
  out
}

///|
/// Closes a west-to-east open curve `[x_lo, x_hi]` against the North (`+90`) or
/// South (`-90`) pole boundary into a CCW planar chart ring.
fn polar_open_curve_to_chart_ring(
  we : Array[(Double, Double)],
  north_pole : Bool,
) -> Array[(Double, Double)] {
  let pts : Array[(Double, Double)] = []
  let x_lo = we[0].0
  let x_hi = we[we.length() - 1].0
  if north_pole {
    for i = 0; i < we.length(); i = i + 1 {
      pts.push(we[i])
    }
    pts.push((x_hi, 90.0))
    pts.push((x_lo, 90.0))
  } else {
    for i = we.length() - 1; i >= 0; i = i - 1 {
      pts.push(we[i])
    }
    pts.push((x_lo, -90.0))
    pts.push((x_hi, -90.0))
  }
  ensure_ring_orientation(clean_ring_2d(pts), true)
}

///|
/// Splices a lower-latitude west-to-east curve and an upper-latitude west-to-east
/// curve directly along `x = +/-180` into ONE simple CCW latitude-band ring
/// without any shared `+/-90` polar seam edges (R-M2).
fn splice_latitude_band_ring(
  lower_we : Array[(Double, Double)],
  upper_we : Array[(Double, Double)],
) -> Array[(Double, Double)] {
  let pts : Array[(Double, Double)] = []
  for i = 0; i < lower_we.length(); i = i + 1 {
    pts.push(lower_we[i])
  }
  for i = upper_we.length() - 1; i >= 0; i = i - 1 {
    pts.push(upper_we[i])
  }
  ensure_ring_orientation(clean_ring_2d(pts), true)
}

///|
/// Converts a polar-encircling `S2Loop` (containing exactly ONE pole: either
/// North Pole with `pole_lat = +90`, or South Pole with `pole_lat = -90`) into
/// valid CCW planar ring(s) on `[-180, 180] x [-90, 90]`, supporting non-monotone
/// multi-crossing curves via continuous period tiling + half-plane clipping (P0-3).
fn polar_loop_to_chart_rings(
  ring : S2Loop,
  north_pole : Bool,
  holes_cw : Array[Array[(Double, Double)]],
) -> Array[Array[(Double, Double)]] {
  if ring.num_vertices() < 3 {
    return [world_ring_ccw()]
  }
  let we = polar_loop_to_continuous_period_we(ring)
  let tiled = tile_polar_period_for_chart(we, 540.0)
  let shell_ccw = polar_open_curve_to_chart_ring(tiled, north_pole)
  clip_periodic_shell_with_holes_to_chart(shell_ccw, holes_cw)
}

///|
/// Clips a non-polar CCW shell `ext_raw` together with CW `ordinary_holes_cw`
/// anchored into the shell's exact unwrapped longitude period across `+/-180`
/// (shared by non-polar shells R-B3a and both-pole-hole difference P0-4).
fn clip_nonpolar_shell_with_holes_to_chart(
  ext_raw : Array[(Double, Double)],
  ordinary_holes_cw : Array[Array[(Double, Double)]],
) -> Array[Array[(Double, Double)]] {
  if ext_raw.length() < 3 {
    return []
  }
  let s_unwrapped = ensure_ring_orientation(
    unwrap_ring_continuous(ext_raw, ext_raw[0].0),
    true,
  )
  let mut s_min_x = @double.infinity
  let mut s_max_x = -@double.infinity
  for k = 0; k < s_unwrapped.length(); k = k + 1 {
    let x = s_unwrapped[k].0
    if x < s_min_x {
      s_min_x = x
    }
    if x > s_max_x {
      s_max_x = x
    }
  }
  let shell_mid_x = 0.5 * (s_min_x + s_max_x)
  let region_rings : Array[Array[(Double, Double)]] = [s_unwrapped]
  for h = 0; h < ordinary_holes_cw.length(); h = h + 1 {
    let h_rel = ordinary_holes_cw[h]
    let mut h_min_x = @double.infinity
    let mut h_max_x = -@double.infinity
    for k = 0; k < h_rel.length(); k = k + 1 {
      let x = h_rel[k].0
      if x < h_min_x {
        h_min_x = x
      }
      if x > h_max_x {
        h_max_x = x
      }
    }
    let h_mid_x = 0.5 * (h_min_x + h_max_x)
    let k0 = ((h_mid_x - shell_mid_x) / 360.0).round().to_int()
    let (sx, sy) = planar_ring_sample_point(h_rel)
    let cand_ks = [k0, k0 - 1, k0 + 1]
    let mut chosen_k = k0
    for ci = 0; ci < cand_ks.length(); ci = ci + 1 {
      let ck = cand_ks[ci]
      if planar_ring_contains_point(
          s_unwrapped,
          sx - 360.0 * ck.to_double(),
          sy,
        ) {
        chosen_k = ck
        break
      }
    }
    region_rings.push(shift_ring_x(h_rel, -360.0 * chosen_k.to_double()))
  }
  wrap_and_clip_rings_to_chart(region_rings)
}

///|
/// Clips a periodic CCW shell spanning at least `[-540, +540]` (such as wide
/// world `[-540, 540] x [-90, 90]`, a 3-period polar cap, or a 3-period latitude
/// band) together with all overlapping periodic copies of CW `holes_cw` onto the
/// single fundamental chart strip `[-180, 180]` (R-B1, R-M2).
fn clip_periodic_shell_with_holes_to_chart(
  shell_3period_ccw : Array[(Double, Double)],
  holes_cw : Array[Array[(Double, Double)]],
) -> Array[Array[(Double, Double)]] {
  let region : Array[Array[(Double, Double)]] = [shell_3period_ccw]
  for h = 0; h < holes_cw.length(); h = h + 1 {
    let hole = holes_cw[h]
    if hole.length() < 3 {
      continue
    }
    let mut h_min_x = @double.infinity
    let mut h_max_x = -@double.infinity
    for i = 0; i < hole.length(); i = i + 1 {
      let x = hole[i].0
      if x < h_min_x {
        h_min_x = x
      }
      if x > h_max_x {
        h_max_x = x
      }
    }
    let k_lo = ((h_min_x - 180.0 + 1.0e-12) / 360.0).ceil().to_int()
    let k_hi = ((h_max_x + 180.0 - 1.0e-12) / 360.0).floor().to_int()
    for k = k_lo; k <= k_hi; k = k + 1 {
      region.push(shift_ring_x(hole, -360.0 * k.to_double()))
    }
  }
  let left = clip_region_halfplane_x(region, -180.0, false)
  clip_region_halfplane_x(left, 180.0, true)
}

///|
/// Clips unshifted `World = [-180, 180] x [-90, 90]` minus CW `holes_cw` cleanly
/// onto `[-180, 180]`, carving any antimeridian-crossing holes into `x = +/-180`
/// without ever shifting `world_ring_ccw()` out of `[-180, 180]` (R-B1).
fn clip_world_with_holes_to_chart(
  holes_cw : Array[Array[(Double, Double)]],
) -> Array[Array[(Double, Double)]] {
  if holes_cw.length() == 0 {
    return [world_ring_ccw()]
  }
  let wide_world : Array[(Double, Double)] = [
    (-540.0, -90.0),
    (540.0, -90.0),
    (540.0, 90.0),
    (-540.0, 90.0),
  ]
  clip_periodic_shell_with_holes_to_chart(wide_world, holes_cw)
}

///|
/// Clips a set of planar rings (CCW shells + CW holes) to `[-180, 180]` across
/// all shifted 360-degree longitude strips that intersect the rings' x-extent,
/// returning all resulting rings strictly inside `[-180, 180]`.
fn wrap_and_clip_rings_to_chart(
  rings : Array[Array[(Double, Double)]],
) -> Array[Array[(Double, Double)]] {
  if rings.length() == 0 {
    return []
  }
  let mut min_x = @double.infinity
  let mut max_x = -@double.infinity
  for r = 0; r < rings.length(); r = r + 1 {
    for i = 0; i < rings[r].length(); i = i + 1 {
      let x = rings[r][i].0
      if x < min_x {
        min_x = x
      }
      if x > max_x {
        max_x = x
      }
    }
  }
  if min_x >= -180.0 && max_x <= 180.0 {
    return rings
  }
  let k_lo = ((min_x + 180.0) / 360.0).floor().to_int()
  let k_hi = ((max_x + 180.0) / 360.0).floor().to_int()
  let out : Array[Array[(Double, Double)]] = []
  for k = k_lo; k <= k_hi; k = k + 1 {
    let shift = -360.0 * k.to_double()
    let shifted : Array[Array[(Double, Double)]] = []
    for r = 0; r < rings.length(); r = r + 1 {
      shifted.push(shift_ring_x(rings[r], shift))
    }
    let left_clipped = clip_region_halfplane_x(shifted, -180.0, false)
    let both_clipped = clip_region_halfplane_x(left_clipped, 180.0, true)
    for j = 0; j < both_clipped.length(); j = j + 1 {
      out.push(both_clipped[j])
    }
  }
  out
}

///|
/// Groups planar rings (CCW shells `area > 0` and CW holes `area < 0`) into
/// RFC 7946 `[shell, hole1, hole2, ...]` polygon entries, discarding zero-area
/// artifacts.
fn assemble_geojson_polygons(
  rings : Array[Array[(Double, Double)]],
) -> Array[Json] {
  let shells : Array[Array[(Double, Double)]] = []
  let shell_areas : Array[Double] = []
  let holes : Array[Array[(Double, Double)]] = []
  for i = 0; i < rings.length(); i = i + 1 {
    let cleaned = clean_ring_2d(rings[i])
    if cleaned.length() < 3 {
      continue
    }
    let a = signed_area_2d(cleaned)
    if a > 1.0e-18 {
      shells.push(cleaned)
      shell_areas.push(a)
    } else if a < -1.0e-18 {
      holes.push(cleaned)
    }
  }
  let attached : Array[Array[Array[(Double, Double)]]] = []
  for s = 0; s < shells.length(); s = s + 1 {
    attached.push([])
  }
  for h = 0; h < holes.length(); h = h + 1 {
    let hole = holes[h]
    let (sx, sy) = planar_ring_sample_point(hole)
    let mut best_shell = -1
    let mut best_area = @double.infinity
    for s = 0; s < shells.length(); s = s + 1 {
      if shell_areas[s] < best_area &&
        planar_ring_contains_point(shells[s], sx, sy) {
        best_area = shell_areas[s]
        best_shell = s
      }
    }
    if best_shell >= 0 {
      attached[best_shell].push(hole)
    }
  }
  let poly_coords : Array[Json] = []
  for s = 0; s < shells.length(); s = s + 1 {
    let entry : Array[Json] = [json_ring(shells[s])]
    let sh = attached[s]
    for h = 0; h < sh.length(); h = h + 1 {
      entry.push(json_ring(sh[h]))
    }
    poly_coords.push(Json::array(entry))
  }
  poly_coords
}

///|
fn poly_coords_to_geojson_geom(poly_coords : Array[Json]) -> Json {
  if poly_coords.length() == 0 {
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
}

///|
/// Converts a single `S2Loop` (handling ordinary, antimeridian, polar, full,
/// and `> 2*pi` complement loops) into planar chart rings on `[-180, 180] x [-90, 90]`.
fn s2_loop_to_chart_rings(ring : S2Loop) -> Array[Array[(Double, Double)]] {
  match ring.kind {
    EmptyLoop => []
    FullLoop => [world_ring_ccw()]
    VertexLoop => {
      let np : S2Point = { x: 0.0, y: 0.0, z: 1.0, }
      let sp : S2Point = { x: 0.0, y: 0.0, z: -1.0, }
      let has_np = chart_contains_pole(ring, np)
      let has_sp = chart_contains_pole(ring, sp)
      if has_np && has_sp {
        // Complement region containing both poles: World minus inverted loop (CW hole),
        // carved cleanly against unshifted [-180, 180] world boundary (R-B1).
        let inv = ring.invert()
        let inv_raw = tessellate_loop_to_degrees(inv)
        if inv_raw.length() < 3 {
          return [world_ring_ccw()]
        }
        let inv_unwrapped = ensure_ring_orientation(
          unwrap_ring_continuous(inv_raw, inv_raw[0].0),
          false,
        )
        clip_world_with_holes_to_chart([inv_unwrapped])
      } else if has_np {
        polar_loop_to_chart_rings(ring, true, [])
      } else if has_sp {
        polar_loop_to_chart_rings(ring, false, [])
      } else {
        let raw = tessellate_loop_to_degrees(ring)
        if raw.length() < 3 {
          return []
        }
        let unwrapped = ensure_ring_orientation(
          unwrap_ring_continuous(raw, raw[0].0),
          true,
        )
        wrap_and_clip_rings_to_chart([unwrapped])
      }
    }
  }
}

// ============================================================================
// Exporters (Json + String)
// ============================================================================

///|
/// Builds an RFC 7946 GeoJSON `Feature` (`Json`) for a single `S2Cell` with
/// geodesic tessellation, polar-seam closure (e.g. Face 2 / Face 5), and
/// antimeridian-safe cutting.
pub fn cell_to_geojson_feature_json(cell : S2Cell) -> Json {
  let cell_loop = S2Loop::from_cell(cell)
  let chart_rings = s2_loop_to_chart_rings(cell_loop)
  let poly_coords = assemble_geojson_polygons(chart_rings)
  let area_sr = cell.exact_area()
  let props : Map[String, Json] = Map([])
  props["token"] = Json::string(cell.id.to_token())
  props["id_hex"] = Json::string(u64_to_hex16(cell.id.value))
  props["face"] = Json::number(cell.face.to_double())
  props["level"] = Json::number(cell.level.to_double())
  props["area_sr"] = safe_json_number(area_sr)
  props["area_km2"] = safe_json_number(area_sr * STERADIANS_TO_KM2)
  make_feature_json(poly_coords_to_geojson_geom(poly_coords), props)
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
/// Samples `segments` evenly spaced CCW boundary points on `cap` (clamped to
/// `[8, MAX_GEOJSON_SEGMENTS]`).
fn sample_cap_points(cap : S2Cap, segments : Int32) -> Array[S2Point] {
  let n = if segments < 8 {
    8
  } else if segments > MAX_GEOJSON_SEGMENTS {
    MAX_GEOJSON_SEGMENTS
  } else {
    segments
  }
  let c = cap.center
  let r = cap.get_radius().radians
  let cos_r = @math.cos(r)
  let sin_r = @math.sin(r)
  let u = c.ortho()
  let v = c.cross(u).normalize()
  let pts : Array[S2Point] = []
  let step = 2.0 * @math.PI / n.to_double()
  for i = 0; i < n; i = i + 1 {
    let theta = i.to_double() * step
    let dir = u.mul(@math.cos(theta)).add(v.mul(@math.sin(theta)))
    pts.push(c.mul(cos_r).add(dir.mul(sin_r)).normalize())
  }
  pts
}

///|
/// Builds an RFC 7946 GeoJSON `Feature` (`Json`) for `cap`:
/// - empty or invalid -> `geometry: null`
/// - zero-radius point cap -> `Point`
/// - full cap -> canonical world `Polygon`
/// - ordinary/polar/complement cap -> antimeridian-safe `Polygon` / `MultiPolygon`
///   with `segments` clamped to `[8, MAX_GEOJSON_SEGMENTS]`.
pub fn cap_to_geojson_json(cap : S2Cap, segments~ : Int32 = 64) -> Json {
  let props : Map[String, Json] = Map([])
  props["kind"] = Json::string("s2_cap")
  if !cap.is_valid() || cap.is_empty() {
    props["area_sr"] = Json::number(0.0)
    props["area_km2"] = Json::number(0.0)
    return make_feature_json(Json::null(), props)
  }
  let area_sr = cap.area()
  let center_ll = S2LatLng::from_point(cap.center)
  let rad = cap.get_radius().radians
  props["area_sr"] = safe_json_number(area_sr)
  props["area_km2"] = safe_json_number(area_sr * STERADIANS_TO_KM2)
  props["center_lat"] = safe_json_number(center_ll.lat_degrees())
  props["center_lng"] = safe_json_number(center_ll.lng_degrees())
  props["radius_radians"] = safe_json_number(rad)
  props["radius_km"] = safe_json_number(rad * EARTH_RADIUS_KM)
  // Zero-radius cap is 0D -> emit RFC 7946 Point (M8).
  if cap.radius.is_zero() {
    return make_feature_json(
      make_point_geom(center_ll.lng_degrees(), center_ll.lat_degrees()),
      props,
    )
  }
  if cap.is_full() {
    return make_feature_json(
      poly_coords_to_geojson_geom([Json::array([json_ring(world_ring_ccw())])]),
      props,
    )
  }
  let pts = sample_cap_points(cap, segments)
  match S2Loop::from_points(pts) {
    Ok(cap_loop) => {
      // Ensure loop orientation matches the cap (especially for r2 > 2 large caps!).
      let oriented = if cap_loop.contains_point(cap.center) {
        cap_loop
      } else {
        cap_loop.invert()
      }
      let chart_rings = s2_loop_to_chart_rings(oriented)
      make_feature_json(
        poly_coords_to_geojson_geom(assemble_geojson_polygons(chart_rings)),
        props,
      )
    }
    Err(_) =>
      make_feature_json(
        make_point_geom(center_ll.lng_degrees(), center_ll.lat_degrees()),
        props,
      )
  }
}

///|
/// Exports an `S2Cap` as an RFC 7946 GeoJSON `Feature` string.
pub fn cap_to_geojson(cap : S2Cap, segments~ : Int32 = 64) -> String {
  cap_to_geojson_json(cap, segments~).stringify()
}

///|
/// Builds an antimeridian-safe RFC 7946 GeoJSON `Feature` (`Json`) for an `S2LatLngRect`:
/// - empty or invalid -> `geometry: null`
/// - single point -> `Point`
/// - 1D meridian or parallel segment -> `LineString` / `MultiLineString`
/// - 2D rectangle -> `Polygon` or antimeridian-split `MultiPolygon`.
pub fn rect_to_geojson_json(rect : S2LatLngRect) -> Json {
  let props : Map[String, Json] = Map([])
  props["kind"] = Json::string("s2_rect")
  if !rect.is_valid() || rect.is_empty() {
    props["area_sr"] = Json::number(0.0)
    props["area_km2"] = Json::number(0.0)
    return make_feature_json(Json::null(), props)
  }
  let area_sr = rect.area()
  let lat_lo = rect.lat_lo().degrees()
  let lat_hi = rect.lat_hi().degrees()
  let lng_lo = rect.lng_lo().degrees()
  let lng_hi = rect.lng_hi().degrees()
  props["area_sr"] = safe_json_number(area_sr)
  props["area_km2"] = safe_json_number(area_sr * STERADIANS_TO_KM2)
  props["lat_lo"] = safe_json_number(lat_lo)
  props["lng_lo"] = safe_json_number(lng_lo)
  props["lat_hi"] = safe_json_number(lat_hi)
  props["lng_hi"] = safe_json_number(lng_hi)
  props["antimeridian_wrap"] = Json::boolean(rect.lng.is_inverted())
  // 0D point rect -> RFC 7946 Point (M8).
  if rect.is_point() {
    return make_feature_json(make_point_geom(lng_lo, lat_lo), props)
  }
  // 1D horizontal parallel or vertical meridian -> LineString / MultiLineString (M8).
  if lat_lo == lat_hi {
    let geom = if rect.lng.is_inverted() {
      let l1 = Json::array([
        json_coord(lng_lo, lat_lo),
        json_coord(180.0, lat_lo),
      ])
      let l2 = Json::array([
        json_coord(-180.0, lat_lo),
        json_coord(lng_hi, lat_lo),
      ])
      let g : Map[String, Json] = Map([])
      g["type"] = Json::string("MultiLineString")
      g["coordinates"] = Json::array([l1, l2])
      Json::object(g)
    } else {
      let g : Map[String, Json] = Map([])
      g["type"] = Json::string("LineString")
      g["coordinates"] = Json::array([
        json_coord(lng_lo, lat_lo),
        json_coord(lng_hi, lat_lo),
      ])
      Json::object(g)
    }
    return make_feature_json(geom, props)
  }
  if lng_lo == lng_hi && !rect.lng.is_full() {
    let g : Map[String, Json] = Map([])
    g["type"] = Json::string("LineString")
    g["coordinates"] = Json::array([
      json_coord(lng_lo, lat_lo),
      json_coord(lng_lo, lat_hi),
    ])
    return make_feature_json(Json::object(g), props)
  }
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
    make_feature_json(
      poly_coords_to_geojson_geom(assemble_geojson_polygons([p1, p2])),
      props,
    )
  } else {
    let p : Array[(Double, Double)] = [
      (lng_lo, lat_lo),
      (lng_hi, lat_lo),
      (lng_hi, lat_hi),
      (lng_lo, lat_hi),
    ]
    make_feature_json(
      poly_coords_to_geojson_geom(assemble_geojson_polygons([p])),
      props,
    )
  }
}

///|
/// Exports an `S2LatLngRect` as an antimeridian-safe RFC 7946 GeoJSON `Feature` string.
pub fn rect_to_geojson(rect : S2LatLngRect) -> String {
  rect_to_geojson_json(rect).stringify()
}

///|
/// Builds an antimeridian- and pole-safe RFC 7946 GeoJSON `Feature` (`Json`)
/// for an `S2Loop` (preserving full, polar, and `> 2*pi` complement interiors).
pub fn loop_to_geojson_json(ring : S2Loop) -> Json {
  let area_sr = ring.area()
  let props : Map[String, Json] = Map([])
  props["kind"] = Json::string("s2_loop")
  props["num_vertices"] = Json::number(ring.num_vertices().to_double())
  props["area_sr"] = safe_json_number(area_sr)
  props["area_km2"] = safe_json_number(area_sr * STERADIANS_TO_KM2)
  match ring.kind {
    EmptyLoop => make_feature_json(Json::null(), props)
    FullLoop =>
      make_feature_json(
        poly_coords_to_geojson_geom([Json::array([json_ring(world_ring_ccw())])]),
        props,
      )
    VertexLoop => {
      let chart_rings = s2_loop_to_chart_rings(ring)
      make_feature_json(
        poly_coords_to_geojson_geom(assemble_geojson_polygons(chart_rings)),
        props,
      )
    }
  }
}

///|
/// Exports an `S2Loop` as an RFC 7946 GeoJSON `Feature` string.
pub fn loop_to_geojson(ring : S2Loop) -> String {
  loop_to_geojson_json(ring).stringify()
}

///|
/// Builds an RFC 7946 GeoJSON `Feature` (`Json`) for an `S2Polygon` preserving:
/// - canonical full-world polygon (`S2Loop::full()`)
/// - polar shells and `> 2*pi` complement shells
/// - antimeridian-split shells together with BOTH uncut holes and cut holes (B19)
/// - CCW exteriors and CW holes per RFC 7946 Section 3.1.6.
pub fn polygon_to_geojson_json(polygon : S2Polygon) -> Json {
  let area_sr = polygon.area()
  let props : Map[String, Json] = Map([])
  props["kind"] = Json::string("s2_polygon")
  props["num_loops"] = Json::number(polygon.num_loops().to_double())
  props["area_sr"] = safe_json_number(area_sr)
  props["area_km2"] = safe_json_number(area_sr * STERADIANS_TO_KM2)
  if polygon.is_empty() {
    return make_feature_json(Json::null(), props)
  }
  if polygon.is_full() {
    return make_feature_json(
      poly_coords_to_geojson_geom([Json::array([json_ring(world_ring_ccw())])]),
      props,
    )
  }
  let all_poly_coords : Array[Json] = []
  let np : S2Point = { x: 0.0, y: 0.0, z: 1.0, }
  let sp : S2Point = { x: 0.0, y: 0.0, z: -1.0, }
  let n = polygon.loops.length()
  for i = 0; i < n; i = i + 1 {
    let nl = polygon.loops[i]
    if (nl.depth & 1) != 0 {
      continue
    }
    if nl.ring.is_empty() {
      continue
    }
    // Classify direct child holes into both-pole, North-polar, South-polar, and non-polar.
    let both_pole_holes : Array[S2Loop] = []
    let np_holes : Array[S2Loop] = []
    let sp_holes : Array[S2Loop] = []
    let ordinary_holes_cw : Array[Array[(Double, Double)]] = []
    for j = i + 1; j < n; j = j + 1 {
      let child = polygon.loops[j]
      match child.parent_index {
        Some(p) if p == i => {
          let h_np = chart_contains_pole(child.ring, np)
          let h_sp = chart_contains_pole(child.ring, sp)
          if h_np && h_sp {
            both_pole_holes.push(child.ring)
          } else if h_np {
            np_holes.push(child.ring)
          } else if h_sp {
            sp_holes.push(child.ring)
          } else {
            let h_raw = tessellate_loop_to_degrees(child.ring)
            if h_raw.length() >= 3 {
              ordinary_holes_cw.push(
                ensure_ring_orientation(
                  unwrap_ring_continuous(h_raw, h_raw[0].0),
                  false,
                ),
              )
            }
          }
        }
        _ => ()
      }
    }
    let shell_has_np = chart_contains_pole(nl.ring, np)
    let shell_has_sp = chart_contains_pole(nl.ring, sp)
    let clipped : Array[Array[(Double, Double)]] = if shell_has_np &&
      shell_has_sp {
      // If a direct child hole H also contains both poles (P0-4):
      // (World \ S^c) \ ((World \ H^c) U O) == H^c \ (S^c U O), where H^c is non-polar CCW!
      if !nl.ring.is_full() {
        let inv_raw = tessellate_loop_to_degrees(nl.ring.invert())
        if inv_raw.length() >= 3 {
          ordinary_holes_cw.push(
            ensure_ring_orientation(
              unwrap_ring_continuous(inv_raw, inv_raw[0].0),
              false,
            ),
          )
        }
      }
      if both_pole_holes.length() == 1 {
        let h_comp_raw = tessellate_loop_to_degrees(both_pole_holes[0].invert())
        clip_nonpolar_shell_with_holes_to_chart(h_comp_raw, ordinary_holes_cw)
      } else if np_holes.length() == 1 && sp_holes.length() == 1 {
        let lower_tiled = tile_polar_period_for_chart(
          polar_loop_to_continuous_period_we(sp_holes[0]),
          540.0,
        )
        let upper_tiled = tile_polar_period_for_chart(
          polar_loop_to_continuous_period_we(np_holes[0]),
          540.0,
        )
        let band_ccw = splice_latitude_band_ring(lower_tiled, upper_tiled)
        clip_periodic_shell_with_holes_to_chart(band_ccw, ordinary_holes_cw)
      } else if np_holes.length() == 1 && sp_holes.length() == 0 {
        polar_loop_to_chart_rings(np_holes[0], false, ordinary_holes_cw)
      } else if sp_holes.length() == 1 && np_holes.length() == 0 {
        polar_loop_to_chart_rings(sp_holes[0], true, ordinary_holes_cw)
      } else {
        clip_world_with_holes_to_chart(ordinary_holes_cw)
      }
    } else if shell_has_np {
      // North-polar shell; splice coaxial North-polar hole into ONE simple CCW latitude band (R-M2),
      // continuously tiling non-monotone curves across +/-180 (P0-3)!
      if np_holes.length() == 1 {
        let outer_tiled = tile_polar_period_for_chart(
          polar_loop_to_continuous_period_we(nl.ring),
          540.0,
        )
        let inner_tiled = tile_polar_period_for_chart(
          polar_loop_to_continuous_period_we(np_holes[0]),
          540.0,
        )
        let band_ccw = splice_latitude_band_ring(outer_tiled, inner_tiled)
        clip_periodic_shell_with_holes_to_chart(band_ccw, ordinary_holes_cw)
      } else {
        polar_loop_to_chart_rings(nl.ring, true, ordinary_holes_cw)
      }
    } else if shell_has_sp {
      // South-polar shell; splice coaxial South-polar hole into ONE simple CCW latitude band (R-M2),
      // continuously tiling non-monotone curves across +/-180 (P0-3)!
      if sp_holes.length() == 1 {
        let outer_tiled = tile_polar_period_for_chart(
          polar_loop_to_continuous_period_we(nl.ring),
          540.0,
        )
        let inner_tiled = tile_polar_period_for_chart(
          polar_loop_to_continuous_period_we(sp_holes[0]),
          540.0,
        )
        let band_ccw = splice_latitude_band_ring(inner_tiled, outer_tiled)
        clip_periodic_shell_with_holes_to_chart(band_ccw, ordinary_holes_cw)
      } else {
        polar_loop_to_chart_rings(nl.ring, false, ordinary_holes_cw)
      }
    } else {
      // Non-polar shell: anchor each child hole into the shell's exact unwrapped longitude period (R-B3)!
      let raw = tessellate_loop_to_degrees(nl.ring)
      clip_nonpolar_shell_with_holes_to_chart(raw, ordinary_holes_cw)
    }
    let polys = assemble_geojson_polygons(clipped)
    for k = 0; k < polys.length(); k = k + 1 {
      all_poly_coords.push(polys[k])
    }
  }
  make_feature_json(poly_coords_to_geojson_geom(all_poly_coords), props)
}

///|
/// Exports an `S2Polygon` as an RFC 7946 GeoJSON `Feature` string.
pub fn polygon_to_geojson(polygon : S2Polygon) -> String {
  polygon_to_geojson_json(polygon).stringify()
}

// ============================================================================
// Strict RFC 7946 GeoJSON Parsers (M6, M7, M10, B18, B21, B22, B23)
// ============================================================================

///|
fn parse_geojson_position_raw(j : Json) -> Result[Array[Double], S2Error] {
  match j {
    Array(coords) => {
      if coords.length() < 2 || coords.length() > 4 {
        return Err(InvalidCoordinates)
      }
      let nums : Array[Double] = []
      for i = 0; i < coords.length(); i = i + 1 {
        match coords[i] {
          Number(v, ..) =>
            if !v.is_finite() {
              return Err(NonFiniteValue)
            } else {
              nums.push(v)
            }
          _ => return Err(InvalidCoordinates)
        }
      }
      let lng = nums[0]
      let lat = nums[1]
      if lat < -90.0 || lat > 90.0 || lng < -180.0 || lng > 180.0 {
        return Err(InvalidCoordinates)
      }
      Ok(nums)
    }
    _ => Err(InvalidCoordinates)
  }
}

///|
fn positions_equal_exact(a : Array[Double], b : Array[Double]) -> Bool {
  if a.length() != b.length() {
    return false
  }
  for i = 0; i < a.length(); i = i + 1 {
    if a[i] != b[i] {
      return false
    }
  }
  true
}

///|
/// Detects canonical RFC 7946 full-world rectangle `[-180, 180] x [-90, 90]`,
/// requiring every consecutive edge to lie on a single outer box boundary
/// (forbidding diagonals like the world bowtie) and full planar area `64800` (R-M1).
fn is_canonical_world_ring(coords : Array[(Double, Double)]) -> Bool {
  let n = coords.length()
  if n < 4 {
    return false
  }
  let mut has_sw = false
  let mut has_se = false
  let mut has_ne = false
  let mut has_nw = false
  for i = 0; i < n; i = i + 1 {
    let (lng1, lat1) = coords[i]
    let (lng2, lat2) = coords[(i + 1) % n]
    let w1 = (lng1 + 180.0).abs() <= 1.0e-12
    let e1 = (lng1 - 180.0).abs() <= 1.0e-12
    let s1 = (lat1 + 90.0).abs() <= 1.0e-12
    let n1 = (lat1 - 90.0).abs() <= 1.0e-12
    if !(w1 || e1 || s1 || n1) {
      return false
    }
    let w2 = (lng2 + 180.0).abs() <= 1.0e-12
    let e2 = (lng2 - 180.0).abs() <= 1.0e-12
    let s2 = (lat2 + 90.0).abs() <= 1.0e-12
    let n2 = (lat2 - 90.0).abs() <= 1.0e-12
    if !((w1 && w2) || (e1 && e2) || (s1 && s2) || (n1 && n2)) {
      return false
    }
    if w1 && s1 {
      has_sw = true
    }
    if e1 && s1 {
      has_se = true
    }
    if e1 && n1 {
      has_ne = true
    }
    if w1 && n1 {
      has_nw = true
    }
  }
  has_sw &&
  has_se &&
  has_ne &&
  has_nw &&
  signed_area_2d(coords).abs() >= 64799.9
}

///|
/// Shared mutable cumulative resource budget threaded through GeoJSON parsing
/// so oversized MultiPolygons / FeatureCollections fail fast in < 5 ms (R-B4).
priv struct GeoJsonBudget {
  mut remaining_loops : Int32
  mut remaining_vertices : Int32
}

///|
/// Parsed single GeoJSON Polygon component:
/// - `StandardComponent(ext, holes)`: ordinary/full-world/single-pole exterior + holes
/// - `OrientedComponent(oriented_loops)`: already-oriented loops from a self-seaming
///   chart ring (indented world ring R-B1, polar annulus / latitude band R-M2).
priv enum GeoJsonComponent {
  StandardComponent(S2Loop, Array[S2Loop])
  OrientedComponent(Array[S2Loop])
}

///|
/// Parses a strict RFC 7946 LinearRing (4+ raw positions, every ordinate finite
/// numeric, exact numeric & dimensionality match between first and last positions,
/// canonical `lat in [-90, 90]`, `lng in [-180, 180]`).
/// Strips the single closing position after validation and returns `(lng, lat)` pairs.
fn parse_rfc_linear_ring_coords(
  j : Json,
  max_vertices : Int32,
) -> Result[Array[(Double, Double)], S2Error] {
  match j {
    Array(items) => {
      if max_vertices < 3 || items.length() > max_vertices + 1 {
        return Err(ResourceLimit)
      }
      if items.length() < 4 {
        return Err(InvalidCoordinates)
      }
      let raw : Array[Array[Double]] = []
      for i = 0; i < items.length(); i = i + 1 {
        match parse_geojson_position_raw(items[i]) {
          Ok(pos) => raw.push(pos)
          Err(e) => return Err(e)
        }
      }
      // RFC 7946 Section 3.1.6: first and last positions must be identical.
      if !positions_equal_exact(raw[0], raw[raw.length() - 1]) {
        return Err(InvalidCoordinates)
      }
      // Remove exactly the closing position after validation.
      let open : Array[(Double, Double)] = []
      for i = 0; i < raw.length() - 1; i = i + 1 {
        let p = (raw[i][0], raw[i][1])
        if open.length() == 0 || open[open.length() - 1] != p {
          open.push(p)
        }
      }
      if open.length() < 3 {
        Err(InvalidCoordinates)
      } else {
        Ok(open)
      }
    }
    _ => Err(InvalidCoordinates)
  }
}

///|
/// Strips artificial `(+/-180, +/-90)` polar-closure boundary from a simple
/// single-pole chart ring (like an exported Face 2/5 or a large `> 2*pi` polar cap)
/// back into `(is_north, boundary_coords)` (R-B2). Returns `None` if both poles
/// appear or if extra interior notches occur along `x = +/-180` (handled by
/// `decompose_self_seaming_chart_ring`).
fn strip_polar_chart_closure(
  coords : Array[(Double, Double)],
) -> (Bool, Array[(Double, Double)])? {
  let n = coords.length()
  let mut has_np_seam = false
  let mut has_sp_seam = false
  let mut east_seam_edges = 0
  let mut west_seam_edges = 0
  for i = 0; i < n; i = i + 1 {
    let (x1, y1) = coords[i]
    let (x2, y2) = coords[(i + 1) % n]
    if (y1 - 90.0).abs() <= 1.0e-12 &&
      (y2 - 90.0).abs() <= 1.0e-12 &&
      (x1 - x2).abs() >= 359.9 {
      has_np_seam = true
    }
    if (y1 + 90.0).abs() <= 1.0e-12 &&
      (y2 + 90.0).abs() <= 1.0e-12 &&
      (x1 - x2).abs() >= 359.9 {
      has_sp_seam = true
    }
    if (x1 - 180.0).abs() <= 1.0e-12 &&
      (x2 - 180.0).abs() <= 1.0e-12 &&
      (y1 - y2).abs() > 1.0e-12 {
      east_seam_edges = east_seam_edges + 1
    }
    if (x1 + 180.0).abs() <= 1.0e-12 &&
      (x2 + 180.0).abs() <= 1.0e-12 &&
      (y1 - y2).abs() > 1.0e-12 {
      west_seam_edges = west_seam_edges + 1
    }
  }
  if !(has_np_seam || has_sp_seam) || (has_np_seam && has_sp_seam) {
    return None
  }
  // If extra notches occur along x = +/-180, defer to general seam decomposition.
  if east_seam_edges > 1 || west_seam_edges > 1 {
    return None
  }
  let is_north = has_np_seam
  let pole_y = if is_north { 90.0 } else { -90.0 }
  let kept : Array[(Double, Double)] = []
  for i = 0; i < n; i = i + 1 {
    let (x, y) = coords[i]
    if (y - pole_y).abs() <= 1.0e-12 && x.abs() >= 179.999999 {
      continue
    }
    // Canonicalize -180 to +180 on the seam so start & end match seamlessly.
    let cx = if (x + 180.0).abs() <= 1.0e-12 { 180.0 } else { x }
    if kept.length() == 0 ||
      (kept[kept.length() - 1].0 - cx).abs() > 1.0e-12 ||
      (kept[kept.length() - 1].1 - y).abs() > 1.0e-12 {
      kept.push((cx, y))
    }
  }
  if kept.length() > 1 &&
    (kept[0].0 - kept[kept.length() - 1].0).abs() <= 1.0e-12 &&
    (kept[0].1 - kept[kept.length() - 1].1).abs() <= 1.0e-12 {
    let _ = kept.pop()
  }
  if kept.length() >= 3 {
    Some((is_north, kept))
  } else {
    None
  }
}

///|
/// Canonical `S2Point` conversion for chart coordinates snapping exact poles and
/// mapping `-180` to `+180` so opposite antimeridian edges share bit-identical points.
fn chart_deg_to_s2_point(lng_deg : Double, lat_deg : Double) -> S2Point {
  if (lat_deg - 90.0).abs() <= 1.0e-12 {
    { x: 0.0, y: 0.0, z: 1.0, }
  } else if (lat_deg + 90.0).abs() <= 1.0e-12 {
    { x: 0.0, y: 0.0, z: -1.0, }
  } else {
    let cx = if (lng_deg.abs() - 180.0).abs() <= 1.0e-12 {
      180.0
    } else {
      lng_deg
    }
    S2LatLng::from_degrees(lat_deg, cx).to_point()
  }
}

///|
/// Decomposes a single self-seaming chart ring (such as an indented world ring
/// with antimeridian-crossing notches R-B1, a polar annulus / latitude band R-M2,
/// or a notched polar cap) into its exact oriented spherical `S2Loop`s by dropping
/// pole-collapsed `y = +/-90` edges and cancelling opposite vertical `x = +/-180`
/// seam edges on `S^2`. Returns `Ok(None)` for ordinary non-self-seaming rings.
fn decompose_self_seaming_chart_ring(
  coords : Array[(Double, Double)],
  max_vertices : Int32,
) -> Result[Array[S2Loop]?, S2Error] {
  let n = coords.length()
  if n < 3 {
    return Ok(None)
  }
  // Ensure CCW planar orientation so filled interior lies to the LEFT on S^2.
  let ccw : Array[(Double, Double)] = if signed_area_2d(coords) < 0.0 {
    let rev : Array[(Double, Double)] = []
    for i = n - 1; i >= 0; i = i - 1 {
      rev.push(coords[i])
    }
    rev
  } else {
    coords
  }
  // Collect vertical seam segments on East (+180) and West (-180) and check overlap.
  let east_segs : Array[(Double, Double)] = []
  let west_segs : Array[(Double, Double)] = []
  for i = 0; i < n; i = i + 1 {
    let (x1, y1) = ccw[i]
    let (x2, y2) = ccw[(i + 1) % n]
    if (y1 - y2).abs() <= 1.0e-12 {
      continue
    }
    if (x1 - 180.0).abs() <= 1.0e-12 && (x2 - 180.0).abs() <= 1.0e-12 {
      east_segs.push((Double::min(y1, y2), Double::max(y1, y2)))
    } else if (x1 + 180.0).abs() <= 1.0e-12 && (x2 + 180.0).abs() <= 1.0e-12 {
      west_segs.push((Double::min(y1, y2), Double::max(y1, y2)))
    }
  }
  if east_segs.length() == 0 || west_segs.length() == 0 {
    return Ok(None)
  }
  let mut has_overlap = false
  for e = 0; e < east_segs.length() && !has_overlap; e = e + 1 {
    let (e_lo, e_hi) = east_segs[e]
    for w = 0; w < west_segs.length(); w = w + 1 {
      let (w_lo, w_hi) = west_segs[w]
      if Double::min(e_hi, w_hi) - Double::max(e_lo, w_lo) > 1.0e-9 {
        has_overlap = true
        break
      }
    }
  }
  if !has_overlap {
    return Ok(None)
  }
  // Cluster seam y-coordinates within 1e-9 degrees so East/West seam intersections
  // map to bit-identical S2Points even under 1-ULP clip drift.
  let raw_ys : Array[Double] = []
  for i = 0; i < n; i = i + 1 {
    let (x, y) = ccw[i]
    if (x.abs() - 180.0).abs() <= 1.0e-12 {
      let cy = if (y - 90.0).abs() <= 1.0e-12 {
        90.0
      } else if (y + 90.0).abs() <= 1.0e-12 {
        -90.0
      } else {
        y
      }
      raw_ys.push(cy)
    }
  }
  raw_ys.sort()
  let canonical_ys : Array[Double] = []
  for i = 0; i < raw_ys.length(); i = i + 1 {
    let y = raw_ys[i]
    if canonical_ys.length() == 0 {
      canonical_ys.push(y)
    } else if (y - canonical_ys[canonical_ys.length() - 1]).abs() > 1.0e-9 {
      canonical_ys.push(y)
    } else if (y - 90.0).abs() <= 1.0e-12 {
      canonical_ys[canonical_ys.length() - 1] = 90.0
    } else if (y + 90.0).abs() <= 1.0e-12 {
      canonical_ys[canonical_ys.length() - 1] = -90.0
    }
  }
  fn snap_seam_y(y : Double) -> Double {
    if (y - 90.0).abs() <= 1.0e-12 {
      return 90.0
    }
    if (y + 90.0).abs() <= 1.0e-12 {
      return -90.0
    }
    for k = 0; k < canonical_ys.length(); k = k + 1 {
      if (canonical_ys[k] - y).abs() <= 1.0e-9 {
        return canonical_ys[k]
      }
    }
    y
  }
  let snapped : Array[(Double, Double)] = []
  for i = 0; i < n; i = i + 1 {
    let (x, y) = ccw[i]
    if (x.abs() - 180.0).abs() <= 1.0e-12 {
      snapped.push((x, snap_seam_y(y)))
    } else {
      snapped.push((x, y))
    }
  }
  // Precompute canonical seam S2Points once (avoiding trig inside inner subdivision, P0-2).
  let canonical_pts : Array[S2Point] = []
  for k = 0; k < canonical_ys.length(); k = k + 1 {
    canonical_pts.push(chart_deg_to_s2_point(180.0, canonical_ys[k]))
  }
  let max_edges = Int32::min(
    Int32::max(max_vertices * 4, 16384),
    MAX_POLYGON_TOTAL_VERTICES * 2,
  )
  // Collect directed spherical edges (dropping pole-collapse edges and subdividing
  // vertical seam edges at all canonical seam y breakpoints with strict budget, P0-2).
  let dir_edges : Array[(S2Point, S2Point, Bool)] = []
  for i = 0; i < n; i = i + 1 {
    let (x1, y1) = snapped[i]
    let (x2, y2) = snapped[(i + 1) % n]
    // Pole-collapsed horizontal edge along y = +/-90 maps to a single point on S^2.
    if ((y1 - 90.0).abs() <= 1.0e-12 && (y2 - 90.0).abs() <= 1.0e-12) ||
      ((y1 + 90.0).abs() <= 1.0e-12 && (y2 + 90.0).abs() <= 1.0e-12) {
      continue
    }
    if (x1.abs() - 180.0).abs() <= 1.0e-12 &&
      (x2.abs() - 180.0).abs() <= 1.0e-12 {
      if (y1 - y2).abs() <= 1.0e-12 {
        continue
      }
      let mut prev_pt = chart_deg_to_s2_point(180.0, y1)
      if y2 > y1 {
        for k = 0; k < canonical_ys.length(); k = k + 1 {
          let cy = canonical_ys[k]
          if cy > y1 + 1.0e-9 && cy < y2 - 1.0e-9 {
            let cur_pt = canonical_pts[k]
            if cur_pt != prev_pt {
              if dir_edges.length() >= max_edges {
                return Err(ResourceLimit)
              }
              dir_edges.push((prev_pt, cur_pt, true))
              prev_pt = cur_pt
            }
          }
        }
      } else {
        for k = canonical_ys.length() - 1; k >= 0; k = k - 1 {
          let cy = canonical_ys[k]
          if cy < y1 - 1.0e-9 && cy > y2 + 1.0e-9 {
            let cur_pt = canonical_pts[k]
            if cur_pt != prev_pt {
              if dir_edges.length() >= max_edges {
                return Err(ResourceLimit)
              }
              dir_edges.push((prev_pt, cur_pt, true))
              prev_pt = cur_pt
            }
          }
        }
      }
      let end_pt = chart_deg_to_s2_point(180.0, y2)
      if end_pt != prev_pt {
        if dir_edges.length() >= max_edges {
          return Err(ResourceLimit)
        }
        dir_edges.push((prev_pt, end_pt, true))
      }
      continue
    }
    let p1 = chart_deg_to_s2_point(x1, y1)
    let p2 = chart_deg_to_s2_point(x2, y2)
    if p1 == p2 {
      continue
    }
    let sub : Array[S2Point] = []
    match
      tessellate_cartesian_edge_to_s2(
        x1, y1, x2, y2, p1, p2, 0, max_vertices, sub,
      ) {
      Ok(_) => ()
      Err(e) => return Err(e)
    }
    let mut prev = p1
    for k = 0; k < sub.length(); k = k + 1 {
      let cur = sub[k]
      if cur != prev {
        if dir_edges.length() >= max_edges {
          return Err(ResourceLimit)
        }
        dir_edges.push((prev, cur, false))
        prev = cur
      }
    }
  }
  // Cancel opposite directed seam edge pairs (a -> b) against (b -> a).
  let seam_dir_count : Map[
    ((UInt64, UInt64, UInt64), (UInt64, UInt64, UInt64)),
    Int32,
  ] = Map([])
  for i = 0; i < dir_edges.length(); i = i + 1 {
    let (a, b, is_seam) = dir_edges[i]
    if is_seam {
      let k = (point_bit_key(a), point_bit_key(b))
      let prev = match seam_dir_count.get(k) {
        Some(c) => c
        None => 0
      }
      seam_dir_count[k] = prev + 1
    }
  }
  let to_skip : Map[((UInt64, UInt64, UInt64), (UInt64, UInt64, UInt64)), Int32] = Map([],
  )
  for i = 0; i < dir_edges.length(); i = i + 1 {
    let (a, b, is_seam) = dir_edges[i]
    if is_seam {
      let ka = point_bit_key(a)
      let kb = point_bit_key(b)
      let fwd = match seam_dir_count.get((ka, kb)) {
        Some(c) => c
        None => 0
      }
      let rev = match seam_dir_count.get((kb, ka)) {
        Some(c) => c
        None => 0
      }
      let m = if fwd < rev { fwd } else { rev }
      if m > 0 {
        to_skip[(ka, kb)] = m
      }
    }
  }
  let next_map : Map[(UInt64, UInt64, UInt64), Array[S2Point]] = Map([])
  let pt_lookup : Map[(UInt64, UInt64, UInt64), S2Point] = Map([])
  let start_keys : Array[(UInt64, UInt64, UInt64)] = []
  let mut kept_edges = 0
  for i = 0; i < dir_edges.length(); i = i + 1 {
    let (a, b, is_seam) = dir_edges[i]
    let ka = point_bit_key(a)
    let kb = point_bit_key(b)
    if is_seam {
      let skip_rem = match to_skip.get((ka, kb)) {
        Some(c) => c
        None => 0
      }
      if skip_rem > 0 {
        to_skip[(ka, kb)] = skip_rem - 1
        continue
      }
    }
    kept_edges = kept_edges + 1
    pt_lookup[ka] = a
    match next_map.get(ka) {
      Some(arr) => arr.push(b)
      None => {
        next_map[ka] = [b]
        start_keys.push(ka)
      }
    }
  }
  if kept_edges < 3 {
    return Err(InvalidCoordinates)
  }
  // Trace simple oriented closed cycles on S^2 without normalizing (P0-5a)!
  let loops = match
    trace_simple_cycles(next_map, pt_lookup, start_keys, max_vertices) {
    Ok(ls) => ls
    Err(e) => return Err(e)
  }
  if loops.length() == 0 {
    Err(InvalidCoordinates)
  } else {
    Ok(Some(loops))
  }
}

///|
/// Traces surviving directed edges in `next_map` into guaranteed-simple spherical
/// `S2Loop`s, peeling simple sub-cycles immediately via `path_pos` whenever an
/// active vertex is revisited (preventing figure-8 `DuplicateVertex` failures at
/// degree-4+ antimeridian pinch vertices, P0-5a).
fn trace_simple_cycles(
  next_map : Map[(UInt64, UInt64, UInt64), Array[S2Point]],
  pt_lookup : Map[(UInt64, UInt64, UInt64), S2Point],
  start_keys : Array[(UInt64, UInt64, UInt64)],
  max_vertices : Int32,
) -> Result[Array[S2Loop], S2Error] {
  let loops : Array[S2Loop] = []
  let max_steps = Int32::min(
    Int32::max(max_vertices * 4, 16384),
    MAX_POLYGON_TOTAL_VERTICES * 2,
  )
  let mut total_steps = 0
  for idx = 0; idx < start_keys.length(); idx = idx + 1 {
    let sk = start_keys[idx]
    while true {
      let first_next = match next_map.get(sk) {
        Some(arr) => if arr.length() > 0 { arr.pop() } else { None }
        None => None
      }
      match first_next {
        None => break
        Some(first_b) => {
          let path : Array[S2Point] = [pt_lookup.get(sk).unwrap()]
          let path_keys : Array[(UInt64, UInt64, UInt64)] = [sk]
          let path_pos : Map[(UInt64, UInt64, UInt64), Int32] = Map([])
          path_pos[sk] = 0
          let mut cur_pt = first_b
          while true {
            total_steps = total_steps + 1
            if total_steps > max_steps {
              return Err(ResourceLimit)
            }
            let ck = point_bit_key(cur_pt)
            match path_pos.get(ck) {
              Some(hit_idx) => {
                let sub_cycle : Array[S2Point] = []
                for k = hit_idx; k < path.length(); k = k + 1 {
                  sub_cycle.push(path[k])
                }
                match S2Loop::from_points_with_limit(sub_cycle, max_vertices~) {
                  Ok(l) => loops.push(l)
                  Err(e) => return Err(e)
                }
                while path.length() > hit_idx + 1 {
                  let _ = path.pop()
                  let popped_k = path_keys.pop().unwrap()
                  path_pos.remove(popped_k)
                }
                let next_edge = match next_map.get(ck) {
                  Some(arr) => if arr.length() > 0 { arr.pop() } else { None }
                  None => None
                }
                match next_edge {
                  Some(nxt) => cur_pt = nxt
                  None =>
                    if path.length() == 1 {
                      break
                    } else {
                      return Err(InvalidLoopNesting)
                    }
                }
              }
              None => {
                if path.length() >= max_vertices {
                  return Err(ResourceLimit)
                }
                path_pos[ck] = path.length()
                path.push(cur_pt)
                path_keys.push(ck)
                match next_map.get(ck) {
                  Some(arr) =>
                    match arr.pop() {
                      Some(nxt) => cur_pt = nxt
                      None => return Err(InvalidLoopNesting)
                    }
                  None => return Err(InvalidLoopNesting)
                }
              }
            }
          }
        }
      }
    }
  }
  Ok(loops)
}

///|
/// Converts parsed Cartesian `(lng, lat)` ring coordinates into `(S2Loop, preserve_orientation)`,
/// handling canonical world rings (`S2Loop::full()`), single-pole chart rings
/// (preserving explicit pole ownership even when `area > 2*pi`, R-B2), and
/// Cartesian-to-geodesic edge tessellation (`B23`).
fn cartesian_coords_to_s2_loop(
  coords : Array[(Double, Double)],
  max_vertices : Int32,
) -> Result[(S2Loop, Bool), S2Error] {
  if is_canonical_world_ring(coords) {
    return Ok((S2Loop::full(), true))
  }
  // Handle simple single-pole chart rings (e.g. Face 2/5 or 110-deg polar cap, R-B2).
  match strip_polar_chart_closure(coords) {
    Some((is_north, polar_open)) => {
      let pts : Array[S2Point] = []
      let m = polar_open.length()
      for i = 0; i < m; i = i + 1 {
        let (x1, y1) = polar_open[i]
        let (x2, y2) = polar_open[(i + 1) % m]
        let p1 = chart_deg_to_s2_point(x1, y1)
        let p2 = chart_deg_to_s2_point(x2, y2)
        if i == 0 {
          pts.push(p1)
        }
        let ux2 = unwrap_lng_near(x1, x2)
        if i + 1 < m {
          match
            tessellate_cartesian_edge_to_s2(
              x1, y1, ux2, y2, p1, p2, 0, max_vertices, pts,
            ) {
            Ok(_) => ()
            Err(e) => return Err(e)
          }
        } else {
          let tmp : Array[S2Point] = []
          match
            tessellate_cartesian_edge_to_s2(
              x1, y1, ux2, y2, p1, p2, 0, max_vertices, tmp,
            ) {
            Ok(_) => ()
            Err(e) => return Err(e)
          }
          for k = 0; k + 1 < tmp.length(); k = k + 1 {
            if pts.length() == 0 || pts[pts.length() - 1] != tmp[k] {
              pts.push(tmp[k])
            }
          }
        }
      }
      if pts.length() > 1 && pts[pts.length() - 1] == pts[0] {
        let _ = pts.pop()
      }
      let raw_loop = match S2Loop::from_points_with_limit(pts, max_vertices~) {
        Ok(l) => l
        Err(e) => return Err(e)
      }
      let pole : S2Point = if is_north {
        { x: 0.0, y: 0.0, z: 1.0, }
      } else {
        { x: 0.0, y: 0.0, z: -1.0, }
      }
      let oriented = if raw_loop.contains_point(pole) {
        raw_loop
      } else {
        raw_loop.invert()
      }
      return Ok((oriented, true))
    }
    None => ()
  }
  // General RFC 7946 ring: tessellate each Cartesian edge onto S^2.
  let n = coords.length()
  let pts : Array[S2Point] = []
  for i = 0; i < n; i = i + 1 {
    let (x1, y1) = coords[i]
    let (x2, y2) = coords[(i + 1) % n]
    let p1 = chart_deg_to_s2_point(x1, y1)
    let p2 = chart_deg_to_s2_point(x2, y2)
    if i == 0 {
      pts.push(p1)
    }
    if i + 1 < n {
      match
        tessellate_cartesian_edge_to_s2(
          x1, y1, x2, y2, p1, p2, 0, max_vertices, pts,
        ) {
        Ok(_) => ()
        Err(e) => return Err(e)
      }
    } else {
      let tmp : Array[S2Point] = []
      match
        tessellate_cartesian_edge_to_s2(
          x1, y1, x2, y2, p1, p2, 0, max_vertices, tmp,
        ) {
        Ok(_) => ()
        Err(e) => return Err(e)
      }
      for k = 0; k + 1 < tmp.length(); k = k + 1 {
        if pts.length() == 0 || pts[pts.length() - 1] != tmp[k] {
          pts.push(tmp[k])
        }
      }
    }
  }
  if pts.length() > 1 && pts[pts.length() - 1] == pts[0] {
    let _ = pts.pop()
  }
  match S2Loop::from_points_with_limit(pts, max_vertices~) {
    Ok(l) => Ok((l, false))
    Err(e) => Err(e)
  }
}

///|
/// Dissolves matching reversed antimeridian seam edges across adjacent loops
/// (e.g. an antimeridian-split Fiji rectangle or pre-split holes touching `+/-180`,
/// R-B1 / T5) into seamless `S2Loop`s, clustering seam `z`-coordinates within `1e-9`
/// to absorb 1-ULP clip drift across `+180` vs `-180`.
fn dissolve_antimeridian_seam_loops(
  shells : Array[S2Loop],
  max_vertices : Int32,
) -> Result[Array[S2Loop], S2Error] {
  if shells.length() <= 1 {
    return Ok(shells)
  }
  fn is_seam_pt(p : S2Point) -> Bool {
    p.y.abs() <= 1.0e-12 && p.x <= 1.0e-12
  }
  // Collect and cluster seam points within 1e-9 in z so +/-180 cut vertices
  // share bit-identical S2Points even under 1-ULP arithmetic drift.
  let seam_pts : Array[S2Point] = []
  for s = 0; s < shells.length(); s = s + 1 {
    let l = shells[s]
    if l.is_empty_or_full() {
      continue
    }
    for i = 0; i < l.vertices.length(); i = i + 1 {
      let p = l.vertices[i]
      if is_seam_pt(p) {
        seam_pts.push(p)
      }
    }
  }
  if seam_pts.length() < 4 {
    return Ok(shells)
  }
  seam_pts.sort_by(fn(a, b) {
    if a.z < b.z {
      -1
    } else if a.z > b.z {
      1
    } else {
      0
    }
  })
  let canon_seam : Array[S2Point] = []
  for i = 0; i < seam_pts.length(); i = i + 1 {
    let p = seam_pts[i]
    if canon_seam.length() == 0 ||
      (p.z - canon_seam[canon_seam.length() - 1].z).abs() > 1.0e-9 {
      canon_seam.push(p)
    }
  }
  fn snap_pt(p : S2Point) -> S2Point {
    if !is_seam_pt(p) {
      return p
    }
    for k = 0; k < canon_seam.length(); k = k + 1 {
      if (canon_seam[k].z - p.z).abs() <= 1.0e-9 {
        return canon_seam[k]
      }
    }
    p
  }
  // Collect directed edges PER input loop with strict edge budget (P0-2),
  // subdividing vertical antimeridian seam edges at every intermediate canonical
  // seam vertex so partial-overlap / grazing-split seam edges cancel cleanly.
  let max_edges = Int32::min(
    Int32::max(max_vertices * 4, 16384),
    MAX_POLYGON_TOTAL_VERTICES * 2,
  )
  let loop_edges : Array[Array[(S2Point, S2Point, Bool)]] = []
  let seam_dir_count : Map[
    ((UInt64, UInt64, UInt64), (UInt64, UInt64, UInt64)),
    Int32,
  ] = Map([])
  let mut total_edges = 0
  let mut has_seam_pair = false
  for s = 0; s < shells.length(); s = s + 1 {
    let edges_s : Array[(S2Point, S2Point, Bool)] = []
    let l = shells[s]
    if !l.is_empty_or_full() {
      let nv = l.vertices.length()
      for i = 0; i < nv; i = i + 1 {
        let a = snap_pt(l.vertices[i])
        let b = snap_pt(l.vertices[(i + 1) % nv])
        if a == b {
          continue
        }
        if is_seam_pt(a) && is_seam_pt(b) {
          let mut prev_pt = a
          if b.z > a.z {
            for k = 0; k < canon_seam.length(); k = k + 1 {
              let cp = canon_seam[k]
              if cp.z > a.z + 1.0e-9 && cp.z < b.z - 1.0e-9 && cp != prev_pt {
                total_edges = total_edges + 1
                if total_edges > max_edges {
                  return Err(ResourceLimit)
                }
                edges_s.push((prev_pt, cp, true))
                let ka = point_bit_key(prev_pt)
                let kb = point_bit_key(cp)
                let prev = match seam_dir_count.get((ka, kb)) {
                  Some(c) => c
                  None => 0
                }
                seam_dir_count[(ka, kb)] = prev + 1
                match seam_dir_count.get((kb, ka)) {
                  Some(rc) if rc > 0 => has_seam_pair = true
                  _ => ()
                }
                prev_pt = cp
              }
            }
          } else {
            for k = canon_seam.length() - 1; k >= 0; k = k - 1 {
              let cp = canon_seam[k]
              if cp.z < a.z - 1.0e-9 && cp.z > b.z + 1.0e-9 && cp != prev_pt {
                total_edges = total_edges + 1
                if total_edges > max_edges {
                  return Err(ResourceLimit)
                }
                edges_s.push((prev_pt, cp, true))
                let ka = point_bit_key(prev_pt)
                let kb = point_bit_key(cp)
                let prev = match seam_dir_count.get((ka, kb)) {
                  Some(c) => c
                  None => 0
                }
                seam_dir_count[(ka, kb)] = prev + 1
                match seam_dir_count.get((kb, ka)) {
                  Some(rc) if rc > 0 => has_seam_pair = true
                  _ => ()
                }
                prev_pt = cp
              }
            }
          }
          if b != prev_pt {
            total_edges = total_edges + 1
            if total_edges > max_edges {
              return Err(ResourceLimit)
            }
            edges_s.push((prev_pt, b, true))
            let ka = point_bit_key(prev_pt)
            let kb = point_bit_key(b)
            let prev = match seam_dir_count.get((ka, kb)) {
              Some(c) => c
              None => 0
            }
            seam_dir_count[(ka, kb)] = prev + 1
            match seam_dir_count.get((kb, ka)) {
              Some(rc) if rc > 0 => has_seam_pair = true
              _ => ()
            }
          }
        } else {
          total_edges = total_edges + 1
          if total_edges > max_edges {
            return Err(ResourceLimit)
          }
          edges_s.push((a, b, false))
        }
      }
    }
    loop_edges.push(edges_s)
  }
  if !has_seam_pair {
    return Ok(shells)
  }
  let to_skip : Map[((UInt64, UInt64, UInt64), (UInt64, UInt64, UInt64)), Int32] = Map([],
  )
  for s = 0; s < loop_edges.length(); s = s + 1 {
    let edges_s = loop_edges[s]
    for i = 0; i < edges_s.length(); i = i + 1 {
      let (a, b, is_seam) = edges_s[i]
      if is_seam {
        let ka = point_bit_key(a)
        let kb = point_bit_key(b)
        let fwd = match seam_dir_count.get((ka, kb)) {
          Some(c) => c
          None => 0
        }
        let rev = match seam_dir_count.get((kb, ka)) {
          Some(c) => c
          None => 0
        }
        let m = if fwd < rev { fwd } else { rev }
        if m > 0 {
          to_skip[(ka, kb)] = m
        }
      }
    }
  }
  // Keep loops with ZERO cancelled seam edges untouched (preserving >2*pi polar
  // orientation verbatim without calling .normalize(), P0-1!).
  let out : Array[S2Loop] = []
  let next_map : Map[(UInt64, UInt64, UInt64), Array[S2Point]] = Map([])
  let pt_lookup : Map[(UInt64, UInt64, UInt64), S2Point] = Map([])
  let start_keys : Array[(UInt64, UInt64, UInt64)] = []
  for s = 0; s < shells.length(); s = s + 1 {
    let l = shells[s]
    if l.is_empty_or_full() {
      out.push(l)
      continue
    }
    let edges_s = loop_edges[s]
    let surviving : Array[(S2Point, S2Point)] = []
    let mut had_cancel = false
    for i = 0; i < edges_s.length(); i = i + 1 {
      let (a, b, is_seam) = edges_s[i]
      if is_seam {
        let ka = point_bit_key(a)
        let kb = point_bit_key(b)
        let skip_rem = match to_skip.get((ka, kb)) {
          Some(c) => c
          None => 0
        }
        if skip_rem > 0 {
          to_skip[(ka, kb)] = skip_rem - 1
          had_cancel = true
          continue
        }
      }
      surviving.push((a, b))
    }
    if !had_cancel {
      out.push(l)
    } else {
      for i = 0; i < surviving.length(); i = i + 1 {
        let (a, b) = surviving[i]
        let ka = point_bit_key(a)
        pt_lookup[ka] = a
        match next_map.get(ka) {
          Some(arr) => arr.push(b)
          None => {
            next_map[ka] = [b]
            start_keys.push(ka)
          }
        }
      }
    }
  }
  // Trace simple cycles across participating loops (peeling sub-cycles on pinches, P0-5a).
  let stitched = match
    trace_simple_cycles(next_map, pt_lookup, start_keys, max_vertices) {
    Ok(ls) => ls
    Err(e) => return Err(e)
  }
  // Every participating piece already has its filled interior on the LEFT of its
  // directed edges. Invert a stitched >2*pi cycle ONLY when its complement lies
  // inside another stitched loop (an inner CW cut-hole cycle), preserving >2*pi
  // stitched outer shells such as a split 356x160 equatorial C-belt (P1-1)!
  let kept_stitched : Array[S2Loop] = []
  for i = 0; i < stitched.length(); i = i + 1 {
    let cur = stitched[i]
    if cur.is_normalized() {
      kept_stitched.push(cur)
    } else {
      let cur_inv = cur.invert()
      let mut enclosed = false
      for j = 0; j < kept_stitched.length(); j = j + 1 {
        if kept_stitched[j].contains_loop(cur_inv) {
          enclosed = true
          break
        }
      }
      if !enclosed {
        for j = i + 1; j < stitched.length(); j = j + 1 {
          if stitched[j].is_normalized() && stitched[j].contains_loop(cur_inv) {
            enclosed = true
            break
          }
        }
      }
      kept_stitched.push(if enclosed { cur_inv } else { cur })
    }
  }
  for i = 0; i < kept_stitched.length(); i = i + 1 {
    out.push(kept_stitched[i])
  }
  Ok(out)
}

///|
/// Validates a GeoJSON Feature object per RFC 7946 §3.2 (`properties` must be
/// present as Object or Null; `geometry` must be present as Geometry object or Null).
fn unwrap_strict_feature_geometry(
  obj : Map[String, Json],
) -> Result[Json, S2Error] {
  match obj.get("properties") {
    Some(Object(_)) | Some(Null) => ()
    _ => return Err(InvalidCoordinates)
  }
  match obj.get("geometry") {
    Some(Null) => Ok(Json::null())
    Some(Object(gobj)) =>
      match gobj.get("type") {
        Some(String("Feature")) | Some(String("FeatureCollection")) =>
          Err(InvalidCoordinates)
        Some(String(_)) => Ok(Json::object(gobj))
        _ => Err(InvalidCoordinates)
      }
    _ => Err(InvalidCoordinates)
  }
}

///|
/// Parses a strict RFC 7946 GeoJSON `Polygon` geometry coordinates array
/// (`[exterior_ring, hole1, ...]`), enforcing shared cumulative `GeoJsonBudget`
/// (R-B4), preserving pole orientation on large polar chart rings (R-B2),
/// decomposing self-seaming chart rings (indented world R-B1, polar annulus R-M2),
/// and validating local exterior-contains-hole relationships (B22).
fn parse_single_geojson_polygon_coords(
  rings_json : Array[Json],
  budget : GeoJsonBudget,
) -> Result[GeoJsonComponent, S2Error] {
  if rings_json.length() == 0 {
    return Err(InvalidCoordinates)
  }
  if rings_json.length() > budget.remaining_loops {
    return Err(ResourceLimit)
  }
  budget.remaining_loops = budget.remaining_loops - 1
  let ext_max_v = Int32::min(MAX_LOOP_VERTICES, budget.remaining_vertices)
  let ext_coords = match
    parse_rfc_linear_ring_coords(rings_json[0], ext_max_v) {
    Ok(c) => c
    Err(e) => return Err(e)
  }
  // Check canonical full-world and simple single-pole rings before self-seaming decomposition.
  let is_world = is_canonical_world_ring(ext_coords)
  let is_simple_polar = !is_world &&
    strip_polar_chart_closure(ext_coords) is Some(_)
  if !is_world && !is_simple_polar {
    match decompose_self_seaming_chart_ring(ext_coords, ext_max_v) {
      Err(e) => return Err(e)
      Ok(Some(ext_oriented)) => {
        if ext_oriented.length() > 1 {
          let extra = ext_oriented.length() - 1
          if extra > budget.remaining_loops {
            return Err(ResourceLimit)
          }
          budget.remaining_loops = budget.remaining_loops - extra
        }
        let mut ext_verts = 0
        for k = 0; k < ext_oriented.length(); k = k + 1 {
          ext_verts = ext_verts + ext_oriented[k].num_vertices()
        }
        if ext_verts > budget.remaining_vertices {
          return Err(ResourceLimit)
        }
        budget.remaining_vertices = budget.remaining_vertices - ext_verts
        // Validate base exterior polygon via S2Polygon::from_oriented_rings.
        let ext_rings : Array[Array[S2Point]] = []
        for k = 0; k < ext_oriented.length(); k = k + 1 {
          ext_rings.push(ext_oriented[k].vertices)
        }
        let ext_poly = match S2Polygon::from_oriented_rings(ext_rings) {
          Ok(p) => p
          Err(e) => return Err(e)
        }
        let all_oriented : Array[S2Loop] = []
        for k = 0; k < ext_oriented.length(); k = k + 1 {
          all_oriented.push(ext_oriented[k])
        }
        let holes : Array[S2Loop] = []
        for r = 1; r < rings_json.length(); r = r + 1 {
          if budget.remaining_loops <= 0 {
            return Err(ResourceLimit)
          }
          budget.remaining_loops = budget.remaining_loops - 1
          let h_max_v = Int32::min(MAX_LOOP_VERTICES, budget.remaining_vertices)
          let h_coords = match
            parse_rfc_linear_ring_coords(rings_json[r], h_max_v) {
            Ok(c) => c
            Err(e) => return Err(e)
          }
          let (h_raw, h_preserve) = match
            cartesian_coords_to_s2_loop(h_coords, h_max_v) {
            Ok(res) => res
            Err(e) => return Err(e)
          }
          if h_raw.is_full() {
            return Err(InvalidLoopNesting)
          }
          if h_raw.num_vertices() > budget.remaining_vertices {
            return Err(ResourceLimit)
          }
          budget.remaining_vertices = budget.remaining_vertices -
            h_raw.num_vertices()
          let h_loop = if h_preserve { h_raw } else { h_raw.normalize() }
          // Verify hole lies inside ext_poly without crossing or enclosing an excluded region.
          if !ext_poly.contains_point(h_loop.vertex(0)) {
            return Err(InvalidLoopNesting)
          }
          for k = 0; k < ext_poly.loops.length(); k = k + 1 {
            let nl = ext_poly.loops[k]
            if nl.ring.is_empty_or_full() {
              continue
            }
            if (nl.depth & 1) == 0 {
              if !nl.ring.contains_loop(h_loop) {
                return Err(InvalidLoopNesting)
              }
            } else if h_loop.intersects_loop(nl.ring) ||
              h_loop.contains_loop(nl.ring) ||
              nl.ring.contains_loop(h_loop) {
              return Err(InvalidLoopNesting)
            }
          }
          for prev = 0; prev < holes.length(); prev = prev + 1 {
            if holes[prev].intersects_loop(h_loop) ||
              holes[prev].contains_loop(h_loop) ||
              h_loop.contains_loop(holes[prev]) {
              return Err(InvalidLoopNesting)
            }
          }
          holes.push(h_loop)
          all_oriented.push(h_loop.invert())
        }
        return Ok(OrientedComponent(all_oriented))
      }
      Ok(None) => ()
    }
  }
  let (ext_raw, ext_preserve) = match
    cartesian_coords_to_s2_loop(ext_coords, ext_max_v) {
    Ok(res) => res
    Err(e) => return Err(e)
  }
  if ext_raw.num_vertices() > budget.remaining_vertices {
    return Err(ResourceLimit)
  }
  budget.remaining_vertices = budget.remaining_vertices - ext_raw.num_vertices()
  let ext_loop = if ext_raw.is_full() || ext_preserve {
    ext_raw
  } else {
    ext_raw.normalize()
  }
  let holes : Array[S2Loop] = []
  for r = 1; r < rings_json.length(); r = r + 1 {
    if budget.remaining_loops <= 0 {
      return Err(ResourceLimit)
    }
    budget.remaining_loops = budget.remaining_loops - 1
    let h_max_v = Int32::min(MAX_LOOP_VERTICES, budget.remaining_vertices)
    let h_coords = match parse_rfc_linear_ring_coords(rings_json[r], h_max_v) {
      Ok(c) => c
      Err(e) => return Err(e)
    }
    let (h_raw, h_preserve) = match
      cartesian_coords_to_s2_loop(h_coords, h_max_v) {
      Ok(res) => res
      Err(e) => return Err(e)
    }
    if h_raw.is_full() {
      return Err(InvalidLoopNesting)
    }
    if h_raw.num_vertices() > budget.remaining_vertices {
      return Err(ResourceLimit)
    }
    budget.remaining_vertices = budget.remaining_vertices - h_raw.num_vertices()
    let h_loop = if h_preserve { h_raw } else { h_raw.normalize() }
    // Local Polygon contract (B22): every interior ring MUST lie inside exterior ring.
    if !ext_loop.contains_loop(h_loop) {
      return Err(InvalidLoopNesting)
    }
    // Holes inside the same Polygon must be pairwise disjoint (non-nested, non-crossing).
    for prev = 0; prev < holes.length(); prev = prev + 1 {
      if holes[prev].intersects_loop(h_loop) ||
        holes[prev].contains_loop(h_loop) ||
        h_loop.contains_loop(holes[prev]) {
        return Err(InvalidLoopNesting)
      }
    }
    holes.push(h_loop)
  }
  Ok(StandardComponent(ext_loop, holes))
}

///|
/// Parses a strict RFC 7946 GeoJSON `Point` (or `Feature` wrapping a `Point`)
/// into a unit `S2Point`. Enforces `MAX_GEOJSON_BYTES`, canonical `[-180, 180] x [-90, 90]`,
/// finite numeric ordinates, and strict `Feature` structure.
pub fn parse_geojson_point(geojson : String) -> Result[S2Point, S2Error] {
  if geojson.length() > MAX_GEOJSON_BYTES ||
    json_exceeds_depth(geojson, MAX_GEOJSON_NESTING_DEPTH) {
    return Err(ResourceLimit)
  }
  let root = @json.parse(geojson) catch { _ => return Err(InvalidCoordinates) }
  let geom = match root {
    Object(obj) =>
      match obj.get("type") {
        Some(String("Feature")) =>
          match unwrap_strict_feature_geometry(obj) {
            Ok(g) => g
            Err(e) => return Err(e)
          }
        Some(String("Point")) => root
        _ => return Err(InvalidCoordinates)
      }
    _ => return Err(InvalidCoordinates)
  }
  match geom {
    Object(obj) =>
      match (obj.get("type"), obj.get("coordinates")) {
        (Some(String("Point")), Some(coords)) =>
          match parse_geojson_position_raw(coords) {
            Ok(nums) => Ok(S2LatLng::from_degrees(nums[1], nums[0]).to_point())
            Err(e) => Err(e)
          }
        _ => Err(InvalidCoordinates)
      }
    _ => Err(InvalidCoordinates)
  }
}

///|
/// Parses a strict RFC 7946 GeoJSON `Polygon` (or `Feature` wrapping a `Polygon`)
/// into its exterior `S2Loop`. Validates ALL supplied rings before projecting the
/// outer loop (M7), applies Cartesian-to-geodesic tessellation (B23), preserves
/// pole orientation on large polar chart rings (R-B2), handles single-loop
/// indented world rings (R-B1), and reconstructs full-world rings as `S2Loop::full()`.
pub fn parse_geojson_loop(geojson : String) -> Result[S2Loop, S2Error] {
  if geojson.length() > MAX_GEOJSON_BYTES ||
    json_exceeds_depth(geojson, MAX_GEOJSON_NESTING_DEPTH) {
    return Err(ResourceLimit)
  }
  let root = @json.parse(geojson) catch { _ => return Err(InvalidCoordinates) }
  let geom = match root {
    Object(obj) =>
      match obj.get("type") {
        Some(String("Feature")) =>
          match unwrap_strict_feature_geometry(obj) {
            Ok(g) => g
            Err(e) => return Err(e)
          }
        Some(String("Polygon")) => root
        _ => return Err(InvalidCoordinates)
      }
    _ => return Err(InvalidCoordinates)
  }
  match geom {
    Null => Ok(S2Loop::empty())
    Object(obj) =>
      match (obj.get("type"), obj.get("coordinates")) {
        (Some(String("Polygon")), Some(Array(rings))) => {
          if rings.length() == 0 {
            return Ok(S2Loop::empty())
          }
          let budget : GeoJsonBudget = {
            remaining_loops: MAX_POLYGON_LOOPS,
            remaining_vertices: MAX_POLYGON_TOTAL_VERTICES,
          }
          match parse_single_geojson_polygon_coords(rings, budget) {
            Ok(StandardComponent(ext_loop, _)) => Ok(ext_loop)
            Ok(OrientedComponent(loops)) =>
              if loops.length() == 1 {
                Ok(loops[0])
              } else {
                Err(InvalidLoopNesting)
              }
            Err(e) => Err(e)
          }
        }
        _ => Err(InvalidCoordinates)
      }
    _ => Err(InvalidCoordinates)
  }
}

///|
/// Collects locally validated `GeoJsonComponent`s from a GeoJSON Geometry
/// (`Polygon`, `MultiPolygon`), `Feature`, or `FeatureCollection`, enforcing
/// shared cumulative `GeoJsonBudget` fail-fast on every ring (R-B4).
fn collect_geojson_polygon_components(
  node : Json,
  allow_top_wrapper : Bool,
  budget : GeoJsonBudget,
  components : Array[GeoJsonComponent],
) -> Result[Unit, S2Error] {
  match node {
    Object(obj) =>
      match obj.get("type") {
        Some(String("Polygon")) =>
          match obj.get("coordinates") {
            Some(Array(rings)) => {
              if rings.length() == 0 {
                return Ok(())
              }
              match parse_single_geojson_polygon_coords(rings, budget) {
                Ok(comp) => {
                  components.push(comp)
                  Ok(())
                }
                Err(e) => Err(e)
              }
            }
            _ => Err(InvalidCoordinates)
          }
        Some(String("MultiPolygon")) =>
          match obj.get("coordinates") {
            Some(Array(polys)) => {
              if polys.length() > budget.remaining_loops * 4 + 1024 {
                return Err(ResourceLimit)
              }
              for p = 0; p < polys.length(); p = p + 1 {
                match polys[p] {
                  Array(rings) =>
                    if rings.length() > 0 {
                      match parse_single_geojson_polygon_coords(rings, budget) {
                        Ok(comp) => components.push(comp)
                        Err(e) => return Err(e)
                      }
                    }
                  _ => return Err(InvalidCoordinates)
                }
              }
              Ok(())
            }
            _ => Err(InvalidCoordinates)
          }
        Some(String("Feature")) => {
          if !allow_top_wrapper {
            return Err(InvalidCoordinates)
          }
          match unwrap_strict_feature_geometry(obj) {
            Ok(Null) => Ok(())
            Ok(geom) =>
              collect_geojson_polygon_components(
                geom, false, budget, components,
              )
            Err(e) => Err(e)
          }
        }
        Some(String("FeatureCollection")) => {
          if !allow_top_wrapper {
            return Err(InvalidCoordinates)
          }
          match obj.get("features") {
            Some(Array(feats)) => {
              if feats.length() > budget.remaining_loops * 4 + 1024 {
                return Err(ResourceLimit)
              }
              for i = 0; i < feats.length(); i = i + 1 {
                match feats[i] {
                  Object(fobj) =>
                    match fobj.get("type") {
                      Some(String("Feature")) =>
                        match unwrap_strict_feature_geometry(fobj) {
                          Ok(Null) => ()
                          Ok(geom) =>
                            match
                              collect_geojson_polygon_components(
                                geom, false, budget, components,
                              ) {
                              Ok(_) => ()
                              Err(e) => return Err(e)
                            }
                          Err(e) => return Err(e)
                        }
                      _ => return Err(InvalidCoordinates)
                    }
                  _ => return Err(InvalidCoordinates)
                }
              }
              Ok(())
            }
            _ => Err(InvalidCoordinates)
          }
        }
        _ => Err(InvalidCoordinates)
      }
    _ => Err(InvalidCoordinates)
  }
}

///|
/// Builds an `S2Polygon` from locally validated `GeoJsonComponent`s, dissolving
/// antimeridian seam splits on both shells and holes (R-B1), culling disjoint
/// component checks with `S2Cap` bounds (R-B4), and rejecting overlapping or
/// improperly nested distinct Polygon members (B22).
fn build_s2_polygon_from_geojson_components(
  components : Array[GeoJsonComponent],
  max_loops : Int32,
  max_total_vertices : Int32,
) -> Result[S2Polygon, S2Error] {
  if components.length() == 0 {
    return Ok(S2Polygon::empty())
  }
  // Single self-seaming oriented component (indented world R-B1, polar annulus R-M2).
  if components.length() == 1 {
    match components[0] {
      OrientedComponent(loops) => {
        let rings : Array[Array[S2Point]] = []
        for i = 0; i < loops.length(); i = i + 1 {
          rings.push(loops[i].vertices)
        }
        return S2Polygon::from_oriented_rings(rings)
      }
      StandardComponent(ext, holes) =>
        if ext.is_full() {
          if holes.length() == 0 {
            return Ok(S2Polygon::from_loop(S2Loop::full()))
          }
          // Dissolve antimeridian seam edges on pre-split holes touching +/-180 (R-B1).
          let dissolved_holes = match
            dissolve_antimeridian_seam_loops(holes, max_total_vertices) {
            Ok(h) => h
            Err(e) => return Err(e)
          }
          let oriented_rings : Array[Array[S2Point]] = []
          for h = 0; h < dissolved_holes.length(); h = h + 1 {
            let cw = dissolved_holes[h].invert()
            oriented_rings.push(cw.vertices)
          }
          return S2Polygon::from_oriented_rings(oriented_rings)
        }
    }
  }
  // Separate at most ONE full-world root component (allowing sphere-complement +
  // hole + island MultiPolygons, P0-5b) from ordinary shell components.
  let mut world_root_holes : Array[S2Loop]? = None
  let std_comps : Array[(S2Loop, Array[S2Loop])] = []
  for i = 0; i < components.length(); i = i + 1 {
    match components[i] {
      StandardComponent(ext, holes) =>
        if ext.is_full() {
          match world_root_holes {
            Some(_) => return Err(InvalidLoopNesting)
            None => world_root_holes = Some(holes)
          }
        } else {
          std_comps.push((ext, holes))
        }
      OrientedComponent(loops) => {
        let rings : Array[Array[S2Point]] = []
        for k = 0; k < loops.length(); k = k + 1 {
          rings.push(loops[k].vertices)
        }
        let sub_poly = match S2Polygon::from_oriented_rings(rings) {
          Ok(p) => p
          Err(e) => return Err(e)
        }
        for k = 0; k < sub_poly.loops.length(); k = k + 1 {
          let nl = sub_poly.loops[k]
          if (nl.depth & 1) == 0 {
            let sub_holes : Array[S2Loop] = []
            for j = k + 1; j < sub_poly.loops.length(); j = j + 1 {
              match sub_poly.loops[j].parent_index {
                Some(p) if p == k => sub_holes.push(sub_poly.loops[j].ring)
                _ => ()
              }
            }
            if nl.ring.is_full() {
              match world_root_holes {
                Some(_) => return Err(InvalidLoopNesting)
                None => world_root_holes = Some(sub_holes)
              }
            } else {
              std_comps.push((nl.ring, sub_holes))
            }
          }
        }
      }
    }
  }
  // Precompute S2Cap bounds for O(1) culling before pairwise contains_loop checks (R-B4).
  let ext_caps : Array[S2Cap] = []
  for i = 0; i < std_comps.length(); i = i + 1 {
    ext_caps.push(std_comps[i].0.get_cap_bound())
  }
  // Validate distinct Polygon components do NOT nest one exterior inside another
  // unless nested strictly inside a hole (an island — B22!).
  for i = 0; i < std_comps.length(); i = i + 1 {
    let ext_i = std_comps[i].0
    for j = i + 1; j < std_comps.length(); j = j + 1 {
      if !ext_caps[i].intersects_cap(ext_caps[j]) {
        continue
      }
      let ext_j = std_comps[j].0
      if ext_i.contains_loop(ext_j) || ext_j.contains_loop(ext_i) {
        let mut inside_hole = false
        if ext_i.contains_loop(ext_j) {
          for h = 0; h < std_comps[i].1.length(); h = h + 1 {
            if std_comps[i].1[h].contains_loop(ext_j) {
              inside_hole = true
              break
            }
          }
        } else {
          for h = 0; h < std_comps[j].1.length(); h = h + 1 {
            if std_comps[j].1[h].contains_loop(ext_i) {
              inside_hole = true
              break
            }
          }
        }
        if !inside_hole {
          return Err(InvalidLoopNesting)
        }
      }
    }
  }
  // Dissolve any artificial +/-180 seam edges shared between adjacent split shells
  // or adjacent split holes (R-B1 / P0-1 / P0-5a / T5).
  let raw_shells : Array[S2Loop] = []
  let raw_holes : Array[S2Loop] = []
  for i = 0; i < std_comps.length(); i = i + 1 {
    raw_shells.push(std_comps[i].0)
    for h = 0; h < std_comps[i].1.length(); h = h + 1 {
      raw_holes.push(std_comps[i].1[h])
    }
  }
  let dissolved_shells = match
    dissolve_antimeridian_seam_loops(raw_shells, max_total_vertices) {
    Ok(s) => s
    Err(e) => return Err(e)
  }
  let dissolved_holes = match
    dissolve_antimeridian_seam_loops(raw_holes, max_total_vertices) {
    Ok(h) => h
    Err(e) => return Err(e)
  }
  // If a full-world root component is present (P0-5b), verify every extra shell
  // lies strictly inside one of the world root's dissolved holes, then reconstruct
  // via S2Polygon::from_oriented_rings.
  match world_root_holes {
    Some(w_holes) => {
      let dissolved_w_holes = match
        dissolve_antimeridian_seam_loops(w_holes, max_total_vertices) {
        Ok(h) => h
        Err(e) => return Err(e)
      }
      if dissolved_shells.length() == 0 && dissolved_holes.length() == 0 {
        if dissolved_w_holes.length() == 0 {
          return Ok(S2Polygon::from_loop(S2Loop::full()))
        }
        let oriented_only : Array[Array[S2Point]] = []
        for h = 0; h < dissolved_w_holes.length(); h = h + 1 {
          oriented_only.push(dissolved_w_holes[h].invert().vertices)
        }
        return S2Polygon::from_oriented_rings(oriented_only)
      }
      for s = 0; s < dissolved_shells.length(); s = s + 1 {
        let mut inside_world_hole = false
        for h = 0; h < dissolved_w_holes.length(); h = h + 1 {
          if dissolved_w_holes[h].contains_loop(dissolved_shells[s]) {
            inside_world_hole = true
            break
          }
        }
        if !inside_world_hole {
          return Err(InvalidLoopNesting)
        }
      }
      let oriented_rings : Array[Array[S2Point]] = []
      for h = 0; h < dissolved_w_holes.length(); h = h + 1 {
        oriented_rings.push(dissolved_w_holes[h].invert().vertices)
      }
      for s = 0; s < dissolved_shells.length(); s = s + 1 {
        oriented_rings.push(dissolved_shells[s].vertices)
      }
      for oh = 0; oh < dissolved_holes.length(); oh = oh + 1 {
        oriented_rings.push(dissolved_holes[oh].invert().vertices)
      }
      return S2Polygon::from_oriented_rings(oriented_rings)
    }
    None => ()
  }
  let all_loops : Array[S2Loop] = []
  for i = 0; i < dissolved_shells.length(); i = i + 1 {
    all_loops.push(dissolved_shells[i])
  }
  for i = 0; i < dissolved_holes.length(); i = i + 1 {
    all_loops.push(dissolved_holes[i])
  }
  S2Polygon::from_loops_with_limit(all_loops, max_loops~, max_total_vertices~)
}

///|
/// Parses an already-decoded GeoJSON `Json` value into a validated `S2Polygon`
/// using fail-fast cumulative loop & vertex budgets (shared by `parse_geojson_polygon_with_limit`
/// and `s2_api.mbt`, R-B4).
fn parse_geojson_polygon_json_with_limit(
  root : Json,
  max_loops : Int32,
  max_total_vertices : Int32,
) -> Result[S2Polygon, S2Error] {
  if max_loops < 1 || max_total_vertices < 3 {
    return Err(ResourceLimit)
  }
  let budget : GeoJsonBudget = {
    remaining_loops: max_loops,
    remaining_vertices: max_total_vertices,
  }
  let components : Array[GeoJsonComponent] = []
  match collect_geojson_polygon_components(root, true, budget, components) {
    Ok(_) =>
      build_s2_polygon_from_geojson_components(
        components, max_loops, max_total_vertices,
      )
    Err(e) => Err(e)
  }
}

///|
/// Parses a strict RFC 7946 GeoJSON `Polygon`, `MultiPolygon`, `Feature`, or
/// `FeatureCollection` into a validated `S2Polygon` with configurable resource
/// budgets (`max_bytes`, `max_loops`, `max_total_vertices`).
pub fn parse_geojson_polygon_with_limit(
  geojson : String,
  max_bytes~ : Int32 = MAX_GEOJSON_BYTES,
  max_loops~ : Int32 = MAX_POLYGON_LOOPS,
  max_total_vertices~ : Int32 = MAX_POLYGON_TOTAL_VERTICES,
) -> Result[S2Polygon, S2Error] {
  if max_bytes < 2 || max_loops < 1 || max_total_vertices < 3 {
    return Err(ResourceLimit)
  }
  if geojson.length() > max_bytes ||
    json_exceeds_depth(geojson, MAX_GEOJSON_NESTING_DEPTH) {
    return Err(ResourceLimit)
  }
  let root = @json.parse(geojson) catch { _ => return Err(InvalidCoordinates) }
  parse_geojson_polygon_json_with_limit(root, max_loops, max_total_vertices)
}

///|
/// Parses a strict RFC 7946 GeoJSON `Polygon`, `MultiPolygon`, `Feature`, or
/// `FeatureCollection` into a validated nested `S2Polygon`.
pub fn parse_geojson_polygon(geojson : String) -> Result[S2Polygon, S2Error] {
  parse_geojson_polygon_with_limit(geojson)
}
