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
  let mut depth = 0
  let mut in_str = false
  let mut escaped = false
  for i = 0; i < s.length(); i = i + 1 {
    let ch = s.code_unit_at(i).to_int()
    if in_str {
      if escaped {
        escaped = false
      } else if ch == 92 { // '\'
        escaped = true
      } else if ch == 34 { // '"'
        in_str = false
      }
    } else if ch == 34 { // '"'
      in_str = true
    } else if ch == 123 || ch == 91 { // '{' or '['
      depth = depth + 1
      if depth > max_depth {
        return true
      }
    } else if ch == 125 || ch == 93 { // '}' or ']'
      if depth > 0 {
        depth = depth - 1
      }
    }
  }
  false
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
    if i == 0 {
      out.push(la)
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
  let mut sum = 0.0
  for i = 0; i < n; i = i + 1 {
    let (x1, y1) = ring[i]
    let (x2, y2) = ring[(i + 1) % n]
    sum = sum + (x1 * y2 - x2 * y1)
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
/// incorporating cut holes seamlessly into the clipped boundary, and preserving
/// uncut holes intact.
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
    let mut any_in = false
    let mut any_out = false
    let mut first_enter_edge = -1
    for i = 0; i < n; i = i + 1 {
      let x1 = ring[i].0
      let x2 = ring[(i + 1) % n].0
      let in1 = if keep_le { x1 <= cut } else { x1 >= cut }
      let in2 = if keep_le { x2 <= cut } else { x2 >= cut }
      if in1 {
        any_in = true
      } else {
        any_out = true
      }
      if !in1 && in2 && first_enter_edge < 0 {
        first_enter_edge = i
      }
    }
    if !any_in {
      continue
    }
    if !any_out {
      untouched.push(ring)
      continue
    }
    if first_enter_edge < 0 {
      continue
    }
    // Walk ring starting from an ENTER edge to extract every inside chain.
    let mut in_chain = false
    let mut cur_pts : Array[(Double, Double)] = []
    let mut cur_start_y = 0.0
    for step = 0; step < n; step = step + 1 {
      let i = (first_enter_edge + step) % n
      let (x1, y1) = ring[i]
      let (x2, y2) = ring[(i + 1) % n]
      let in1 = if keep_le { x1 <= cut } else { x1 >= cut }
      let in2 = if keep_le { x2 <= cut } else { x2 >= cut }
      if !in1 && in2 {
        let dx = x2 - x1
        let t = if dx.abs() > 1.0e-15 { (cut - x1) / dx } else { 0.0 }
        let yc = y1 + t * (y2 - y1)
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
          let t = if dx.abs() > 1.0e-15 { (cut - x1) / dx } else { 0.0 }
          let yc = y1 + t * (y2 - y1)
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
    } else if !a.is_enter {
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
/// Converts a polar-encircling `S2Loop` (containing exactly ONE pole: either
/// North Pole with `pole_lat = +90`, or South Pole with `pole_lat = -90`) into
/// a valid CCW planar ring on `[-180, 180] x [-90, 90]` closed along the polar
/// boundary (`+90` or `-90`) and the `+/-180` antimeridian seam (B20).
fn polar_loop_to_chart_ring(
  ring : S2Loop,
  north_pole : Bool,
) -> Array[(Double, Double)] {
  let raw = tessellate_loop_to_degrees(ring)
  let n = raw.length()
  if n < 3 {
    return world_ring_ccw()
  }
  // Find the edge crossing the +/-180 antimeridian seam.
  let mut cut_edge = -1
  let mut cut_lat = 0.0
  for i = 0; i < n; i = i + 1 {
    let (x1, y1) = raw[i]
    let (x2, y2) = raw[(i + 1) % n]
    let dx = x2 - x1
    if dx.abs() > 180.0 {
      let ux2 = if dx > 180.0 { x2 - 360.0 } else { x2 + 360.0 }
      let seam_x = if dx > 180.0 { -180.0 } else { 180.0 }
      let denom = ux2 - x1
      let t = if denom.abs() > 1.0e-15 { (seam_x - x1) / denom } else { 0.5 }
      cut_edge = i
      cut_lat = y1 + t * (y2 - y1)
      break
    }
  }
  if cut_edge < 0 {
    // Fallback: pick vertex closest to +/-180.
    let mut best_i = 0
    let mut best_abs = -1.0
    for i = 0; i < n; i = i + 1 {
      if raw[i].0.abs() > best_abs {
        best_abs = raw[i].0.abs()
        best_i = i
      }
    }
    cut_edge = best_i
    cut_lat = raw[best_i].1
  }
  let seam_pts : Array[(Double, Double)] = []
  let start_x = if north_pole { -180.0 } else { 180.0 }
  let end_x = if north_pole { 180.0 } else { -180.0 }
  let pole_y = if north_pole { 90.0 } else { -90.0 }
  // Walk vertices starting right after cut_edge, collecting the open boundary curve.
  let open_curve : Array[(Double, Double)] = []
  for step = 1; step <= n; step = step + 1 {
    let idx = (cut_edge + step) % n
    open_curve.push((normalize_lng_deg(raw[idx].0), raw[idx].1))
  }
  // Orient open_curve so it runs from start_x toward end_x:
  // For North Pole (CCW): curve runs -180 -> +180, then closes (+180,90) -> (-180,90).
  // For South Pole (CCW): curve runs +180 -> -180, then closes (-180,-90) -> (+180,-90).
  let first_x = open_curve[0].0
  let last_x = open_curve[open_curve.length() - 1].0
  let need_reverse = if north_pole {
    first_x > last_x
  } else {
    first_x < last_x
  }
  seam_pts.push((start_x, cut_lat))
  if need_reverse {
    for i = open_curve.length() - 1; i >= 0; i = i - 1 {
      seam_pts.push(open_curve[i])
    }
  } else {
    for i = 0; i < open_curve.length(); i = i + 1 {
      seam_pts.push(open_curve[i])
    }
  }
  seam_pts.push((end_x, cut_lat))
  seam_pts.push((end_x, pole_y))
  seam_pts.push((start_x, pole_y))
  ensure_ring_orientation(clean_ring_2d(seam_pts), true)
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
      let has_np = ring.contains_point(np)
      let has_sp = ring.contains_point(sp)
      if has_np && has_sp {
        // Complement region containing both poles: World minus inverted loop (CW hole).
        let inv = ring.invert()
        let inv_raw = tessellate_loop_to_degrees(inv)
        if inv_raw.length() < 3 {
          return [world_ring_ccw()]
        }
        let inv_unwrapped = ensure_ring_orientation(
          unwrap_ring_continuous(inv_raw, inv_raw[0].0),
          false,
        )
        let clipped_holes = wrap_and_clip_rings_to_chart([
          world_ring_ccw(),
          inv_unwrapped,
        ])
        clipped_holes
      } else if has_np {
        [polar_loop_to_chart_ring(ring, true)]
      } else if has_sp {
        [polar_loop_to_chart_ring(ring, false)]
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
  let r = cap.radius.radians()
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
  let rad = cap.radius.radians()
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
  let n = polygon.loops.length()
  for i = 0; i < n; i = i + 1 {
    let nl = polygon.loops[i]
    if (nl.depth & 1) != 0 {
      continue
    }
    // Collect shell chart ring(s) (CCW) plus all direct child holes (CW) into ONE
    // unified planar region so antimeridian cutting preserves EVERY hole (B19).
    let region_rings : Array[Array[(Double, Double)]] = []
    let anchor_lng : Double = if nl.ring.is_full() {
      0.0
    } else if nl.ring.num_vertices() > 0 {
      S2LatLng::from_point(nl.ring.vertices[0]).lng_degrees()
    } else {
      0.0
    }
    let shell_is_chart_ready = match nl.ring.kind {
      FullLoop => {
        region_rings.push(world_ring_ccw())
        true
      }
      EmptyLoop => true
      VertexLoop => {
        let np : S2Point = { x: 0.0, y: 0.0, z: 1.0, }
        let sp : S2Point = { x: 0.0, y: 0.0, z: -1.0, }
        let has_np = nl.ring.contains_point(np)
        let has_sp = nl.ring.contains_point(sp)
        if has_np || has_sp {
          let sr = s2_loop_to_chart_rings(nl.ring)
          for k = 0; k < sr.length(); k = k + 1 {
            region_rings.push(sr[k])
          }
          true
        } else {
          let raw = tessellate_loop_to_degrees(nl.ring)
          if raw.length() >= 3 {
            region_rings.push(
              ensure_ring_orientation(
                unwrap_ring_continuous(raw, anchor_lng),
                true,
              ),
            )
          }
          false
        }
      }
    }
    // Attach direct child holes (oriented CW).
    for j = i + 1; j < n; j = j + 1 {
      let child = polygon.loops[j]
      match child.parent_index {
        Some(p) if p == i => {
          let np : S2Point = { x: 0.0, y: 0.0, z: 1.0, }
          let sp : S2Point = { x: 0.0, y: 0.0, z: -1.0, }
          let h_np = child.ring.contains_point(np)
          let h_sp = child.ring.contains_point(sp)
          if h_np || h_sp {
            let hr = s2_loop_to_chart_rings(child.ring)
            for k = 0; k < hr.length(); k = k + 1 {
              region_rings.push(ensure_ring_orientation(hr[k], false))
            }
          } else {
            let h_raw = tessellate_loop_to_degrees(child.ring)
            if h_raw.length() >= 3 {
              let hole_anchor = if shell_is_chart_ready {
                h_raw[0].0
              } else {
                anchor_lng
              }
              let h_unwrapped = ensure_ring_orientation(
                unwrap_ring_continuous(h_raw, hole_anchor),
                false,
              )
              if shell_is_chart_ready {
                // Clip hole independently onto [-180, 180] if shell is already world/polar.
                let clipped_h = wrap_and_clip_rings_to_chart([h_unwrapped])
                for k = 0; k < clipped_h.length(); k = k + 1 {
                  region_rings.push(clipped_h[k])
                }
              } else {
                region_rings.push(h_unwrapped)
              }
            }
          }
        }
        _ => ()
      }
    }
    // Clip shell + holes together across +/-180 deg strips so cut holes carve cleanly
    // into clipped boundaries and uncut holes attach to their enclosing clipped shell!
    let clipped = wrap_and_clip_rings_to_chart(region_rings)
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
/// Detects canonical RFC 7946 full-world rectangle `[-180, 180] x [-90, 90]`.
fn is_canonical_world_ring(coords : Array[(Double, Double)]) -> Bool {
  if coords.length() < 4 {
    return false
  }
  let mut has_sw = false
  let mut has_se = false
  let mut has_ne = false
  let mut has_nw = false
  for i = 0; i < coords.length(); i = i + 1 {
    let (lng, lat) = coords[i]
    let on_west = (lng + 180.0).abs() <= 1.0e-12
    let on_east = (lng - 180.0).abs() <= 1.0e-12
    let on_south = (lat + 90.0).abs() <= 1.0e-12
    let on_north = (lat - 90.0).abs() <= 1.0e-12
    if !(on_west || on_east || on_south || on_north) {
      return false
    }
    if on_west && on_south {
      has_sw = true
    }
    if on_east && on_south {
      has_se = true
    }
    if on_east && on_north {
      has_ne = true
    }
    if on_west && on_north {
      has_nw = true
    }
  }
  has_sw && has_se && has_ne && has_nw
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
      if items.length() > max_vertices + 1 {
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
/// Strips artificial `(+/-180, +/-90)` polar-closure boundary from a single-pole
/// chart ring (like an exported Face 2 or Face 5) back into its closed spherical
/// boundary points on `S^2`.
fn strip_polar_chart_closure(
  coords : Array[(Double, Double)],
) -> Array[(Double, Double)]? {
  let n = coords.length()
  let mut has_np_seam = false
  let mut has_sp_seam = false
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
  }
  if !(has_np_seam || has_sp_seam) || (has_np_seam && has_sp_seam) {
    return None
  }
  let pole_y = if has_np_seam { 90.0 } else { -90.0 }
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
    Some(kept)
  } else {
    None
  }
}

///|
/// Converts parsed Cartesian `(lng, lat)` ring coordinates into an `S2Loop`,
/// handling canonical world rings (`S2Loop::full()`), polar-chart rings, and
/// Cartesian-to-geodesic edge tessellation (`B23`).
fn cartesian_coords_to_s2_loop(
  coords : Array[(Double, Double)],
  max_vertices : Int32,
) -> Result[S2Loop, S2Error] {
  if is_canonical_world_ring(coords) {
    return Ok(S2Loop::full())
  }
  // Handle single-pole chart rings (e.g. exported Face 2 / Face 5).
  match strip_polar_chart_closure(coords) {
    Some(polar_open) => {
      let pts : Array[S2Point] = []
      let m = polar_open.length()
      for i = 0; i < m; i = i + 1 {
        let (x1, y1) = polar_open[i]
        let (x2, y2) = polar_open[(i + 1) % m]
        let p1 = S2LatLng::from_degrees(y1, x1).to_point()
        let p2 = S2LatLng::from_degrees(y2, x2).to_point()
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
      return S2Loop::from_points_with_limit(pts, max_vertices~)
    }
    None => ()
  }
  // General RFC 7946 ring: tessellate each Cartesian edge onto S^2.
  let n = coords.length()
  let pts : Array[S2Point] = []
  for i = 0; i < n; i = i + 1 {
    let (x1, y1) = coords[i]
    let (x2, y2) = coords[(i + 1) % n]
    // Canonicalize -180 to +180 on the antimeridian seam so seam points match exactly.
    let cx1 = if (x1 + 180.0).abs() <= 1.0e-12 { 180.0 } else { x1 }
    let cx2 = if (x2 + 180.0).abs() <= 1.0e-12 { 180.0 } else { x2 }
    let p1 = S2LatLng::from_degrees(y1, cx1).to_point()
    let p2 = S2LatLng::from_degrees(y2, cx2).to_point()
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
  S2Loop::from_points_with_limit(pts, max_vertices~)
}

///|
/// Dissolves matching reversed antimeridian seam edges across adjacent shells
/// in a `MultiPolygon` (e.g. an antimeridian-split Fiji rectangle) into seamless
/// `S2Loop`s so B13's no-shared-edge rule is respected without seam gaps (T5).
fn dissolve_antimeridian_seam_loops(
  shells : Array[S2Loop],
  max_vertices : Int32,
) -> Result[Array[S2Loop], S2Error] {
  if shells.length() <= 1 {
    return Ok(shells)
  }
  // Check whether any undirected edge appears reversed on the +/-180 seam (y == 0, x <= 0).
  let edge_count : Map[
    ((UInt64, UInt64, UInt64), (UInt64, UInt64, UInt64)),
    Int32,
  ] = Map([])
  let mut has_seam_pair = false
  for s = 0; s < shells.length(); s = s + 1 {
    let l = shells[s]
    if l.is_empty_or_full() {
      continue
    }
    let nv = l.vertices.length()
    for i = 0; i < nv; i = i + 1 {
      let a = l.vertices[i]
      let b = l.vertices[(i + 1) % nv]
      // Antimeridian points have y ~= 0 and x <= 0 (lng = +/-180 deg).
      if a.y.abs() <= 1.0e-12 &&
        a.x <= 1.0e-12 &&
        b.y.abs() <= 1.0e-12 &&
        b.x <= 1.0e-12 {
        let key = undirected_edge_key(a, b)
        let prev = match edge_count.get(key) {
          Some(c) => c
          None => 0
        }
        edge_count[key] = prev + 1
        if prev + 1 == 2 {
          has_seam_pair = true
        }
      }
    }
  }
  if !has_seam_pair {
    return Ok(shells)
  }
  // Collect directed edges cancelling any doubled seam edges, and stitch cycles.
  let next_map : Map[(UInt64, UInt64, UInt64), Array[S2Point]] = Map([])
  let pt_lookup : Map[(UInt64, UInt64, UInt64), S2Point] = Map([])
  let start_keys : Array[(UInt64, UInt64, UInt64)] = []
  let out : Array[S2Loop] = []
  for s = 0; s < shells.length(); s = s + 1 {
    let l = shells[s]
    if l.is_empty_or_full() {
      out.push(l)
      continue
    }
    let nv = l.vertices.length()
    for i = 0; i < nv; i = i + 1 {
      let a = l.vertices[i]
      let b = l.vertices[(i + 1) % nv]
      let ukey = undirected_edge_key(a, b)
      let is_cancelled = match edge_count.get(ukey) {
        Some(c) => c >= 2
        None => false
      }
      if is_cancelled {
        continue
      }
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
  // Trace stitched closed cycles.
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
          let cycle : Array[S2Point] = [pt_lookup.get(sk).unwrap()]
          let mut cur_pt = first_b
          let mut guard_steps = 0
          while point_bit_key(cur_pt) != sk && guard_steps <= max_vertices {
            cycle.push(cur_pt)
            guard_steps = guard_steps + 1
            let ck = point_bit_key(cur_pt)
            match next_map.get(ck) {
              Some(arr) =>
                match arr.pop() {
                  Some(nxt) => cur_pt = nxt
                  None => return Err(InvalidLoopNesting)
                }
              None => return Err(InvalidLoopNesting)
            }
          }
          if point_bit_key(cur_pt) != sk {
            return Err(ResourceLimit)
          }
          match S2Loop::from_points_with_limit(cycle, max_vertices~) {
            Ok(l) => out.push(l.normalize())
            Err(e) => return Err(e)
          }
        }
      }
    }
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
/// (`[exterior_ring, hole1, ...]`), validating local exterior-contains-hole
/// relationships and rejecting disjoint rings inside a single `Polygon` (B22).
fn parse_single_geojson_polygon_coords(
  rings_json : Array[Json],
  max_loops : Int32,
  max_vertices : Int32,
) -> Result[(S2Loop, Array[S2Loop]), S2Error] {
  if rings_json.length() == 0 {
    return Err(InvalidCoordinates)
  }
  if rings_json.length() > max_loops {
    return Err(ResourceLimit)
  }
  let ext_coords = match
    parse_rfc_linear_ring_coords(rings_json[0], max_vertices) {
    Ok(c) => c
    Err(e) => return Err(e)
  }
  let ext_raw = match cartesian_coords_to_s2_loop(ext_coords, max_vertices) {
    Ok(l) => l
    Err(e) => return Err(e)
  }
  let ext_loop = if ext_raw.is_full() { ext_raw } else { ext_raw.normalize() }
  let holes : Array[S2Loop] = []
  for r = 1; r < rings_json.length(); r = r + 1 {
    let h_coords = match
      parse_rfc_linear_ring_coords(rings_json[r], max_vertices) {
      Ok(c) => c
      Err(e) => return Err(e)
    }
    let h_raw = match cartesian_coords_to_s2_loop(h_coords, max_vertices) {
      Ok(l) => l
      Err(e) => return Err(e)
    }
    if h_raw.is_full() {
      return Err(InvalidLoopNesting)
    }
    let h_loop = h_raw.normalize()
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
  Ok((ext_loop, holes))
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
/// outer loop (M7), applies Cartesian-to-geodesic tessellation (B23), and
/// reconstructs full-world rings as `S2Loop::full()`.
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
          match
            parse_single_geojson_polygon_coords(
              rings,
              MAX_POLYGON_LOOPS,
              MAX_LOOP_VERTICES,
            ) {
            Ok((ext_loop, _)) => Ok(ext_loop)
            Err(e) => Err(e)
          }
        }
        _ => Err(InvalidCoordinates)
      }
    _ => Err(InvalidCoordinates)
  }
}

///|
/// Collects locally validated `(exterior, holes)` polygon components from a
/// GeoJSON Geometry (`Polygon`, `MultiPolygon`), `Feature`, or `FeatureCollection`.
fn collect_geojson_polygon_components(
  node : Json,
  allow_top_wrapper : Bool,
  max_loops : Int32,
  max_vertices : Int32,
  components : Array[(S2Loop, Array[S2Loop])],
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
              match
                parse_single_geojson_polygon_coords(
                  rings, max_loops, max_vertices,
                ) {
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
              for p = 0; p < polys.length(); p = p + 1 {
                if components.length() >= max_loops {
                  return Err(ResourceLimit)
                }
                match polys[p] {
                  Array(rings) =>
                    if rings.length() > 0 {
                      match
                        parse_single_geojson_polygon_coords(
                          rings, max_loops, max_vertices,
                        ) {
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
                geom, false, max_loops, max_vertices, components,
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
                                geom, false, max_loops, max_vertices, components,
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
/// Builds an `S2Polygon` from locally validated GeoJSON `(exterior, holes)`
/// components, dissolving antimeridian seam splits and rejecting overlapping or
/// improperly nested distinct Polygon members (B22).
fn build_s2_polygon_from_geojson_components(
  components : Array[(S2Loop, Array[S2Loop])],
  max_loops : Int32,
  max_total_vertices : Int32,
) -> Result[S2Polygon, S2Error] {
  if components.length() == 0 {
    return Ok(S2Polygon::empty())
  }
  // Special case: single canonical world exterior with holes -> complement polygon!
  if components.length() == 1 && components[0].0.is_full() {
    let holes = components[0].1
    if holes.length() == 0 {
      return Ok(S2Polygon::from_loop(S2Loop::full()))
    }
    let oriented_rings : Array[Array[S2Point]] = []
    for h = 0; h < holes.length(); h = h + 1 {
      let cw = holes[h].invert()
      oriented_rings.push(cw.vertices)
    }
    return S2Polygon::from_oriented_rings(oriented_rings)
  }
  // Reject full-world component mixed with additional disjoint components.
  for i = 0; i < components.length(); i = i + 1 {
    if components[i].0.is_full() {
      return Err(InvalidLoopNesting)
    }
  }
  // Validate distinct Polygon components do NOT nest one exterior inside another
  // (a FeatureCollection of two overlapping/nested filled features must NEVER
  // silently turn the inner feature into a hole — B22!).
  for i = 0; i < components.length(); i = i + 1 {
    let ext_i = components[i].0
    for j = i + 1; j < components.length(); j = j + 1 {
      let ext_j = components[j].0
      if ext_i.contains_loop(ext_j) || ext_j.contains_loop(ext_i) {
        // Only valid if nested strictly inside a hole of the other component (an island!).
        let mut inside_hole = false
        if ext_i.contains_loop(ext_j) {
          for h = 0; h < components[i].1.length(); h = h + 1 {
            if components[i].1[h].contains_loop(ext_j) {
              inside_hole = true
              break
            }
          }
        } else {
          for h = 0; h < components[j].1.length(); h = h + 1 {
            if components[j].1[h].contains_loop(ext_i) {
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
  // Dissolve any artificial +/-180 seam edges shared between adjacent split shells.
  let raw_shells : Array[S2Loop] = []
  let all_holes : Array[S2Loop] = []
  for i = 0; i < components.length(); i = i + 1 {
    raw_shells.push(components[i].0)
    for h = 0; h < components[i].1.length(); h = h + 1 {
      all_holes.push(components[i].1[h])
    }
  }
  let dissolved_shells = match
    dissolve_antimeridian_seam_loops(raw_shells, max_total_vertices) {
    Ok(s) => s
    Err(e) => return Err(e)
  }
  let all_loops : Array[S2Loop] = []
  for i = 0; i < dissolved_shells.length(); i = i + 1 {
    all_loops.push(dissolved_shells[i])
  }
  for i = 0; i < all_holes.length(); i = i + 1 {
    all_loops.push(all_holes[i])
  }
  S2Polygon::from_loops_with_limit(all_loops, max_loops~, max_total_vertices~)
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
  let components : Array[(S2Loop, Array[S2Loop])] = []
  match
    collect_geojson_polygon_components(
      root, true, max_loops, max_total_vertices, components,
    ) {
    Ok(_) =>
      build_s2_polygon_from_geojson_components(
        components, max_loops, max_total_vertices,
      )
    Err(e) => Err(e)
  }
}

///|
/// Parses a strict RFC 7946 GeoJSON `Polygon`, `MultiPolygon`, `Feature`, or
/// `FeatureCollection` into a validated nested `S2Polygon`.
pub fn parse_geojson_polygon(geojson : String) -> Result[S2Polygon, S2Error] {
  parse_geojson_polygon_with_limit(geojson)
}
