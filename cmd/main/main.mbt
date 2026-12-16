///|
/// MoonS2 CLI showcase: demonstrates 64-bit Hilbert S2CellId token encode/decode
/// round-trips, cube-corner 7-neighbor topology, antimeridian Fiji rectangle
/// covering, Beijing 80 km spherical cap covering, and RFC 7946 GeoJSON export.
fn main {
  println(
    "MoonS2 v" +
    @moons2.version() +
    " — Pure MoonBit Google S2 Spherical Geometry",
  )
  println("===================================================================")

  // 1. Canonical S2CellId Token Encode & Checked Decode Round-Trip (B18)
  let gplex = @moons2.S2LatLng::from_degrees(37.4220, -122.0841)
  let beijing = @moons2.S2LatLng::from_degrees(39.9042, 116.4074)
  let gplex_leaf = @moons2.S2CellId::from_lat_lng(gplex)
  let gplex_l15 = gplex_leaf.parent(15)
  let bj_leaf = @moons2.S2CellId::from_lat_lng(beijing)
  let bj_l15 = bj_leaf.parent(15)

  let gplex_tok = gplex_l15.to_token()
  let bj_tok = bj_l15.to_token()
  match @moons2.S2CellId::from_token(gplex_tok) {
    Ok(decoded) =>
      if decoded != gplex_l15 {
        abort("Googleplex L15 token decode mismatch")
      }
    Err(_) => abort("Googleplex L15 token decode failed")
  }
  match @moons2.S2CellId::from_token(bj_tok) {
    Ok(decoded) =>
      if decoded != bj_l15 {
        abort("Beijing L15 token decode mismatch")
      }
    Err(_) => abort("Beijing L15 token decode failed")
  }

  println("1. 64-bit Hilbert S2CellId Token Encode / Checked Decode:")
  println(
    "   Googleplex (37.4220, -122.0841): L10=" +
    gplex_leaf.parent(10).to_token() +
    " | L15=" +
    gplex_tok +
    " (decoded OK) | L30=" +
    gplex_leaf.to_token(),
  )
  println(
    "   Beijing    (39.9042,  116.4074): L10=" +
    bj_leaf.parent(10).to_token() +
    " | L15=" +
    bj_tok +
    " (decoded OK) | L30=" +
    bj_leaf.to_token(),
  )

  // 2. Cross-Face Spherical Neighbor Topology (Level 10, M28 verified assertion)
  let corner_l10 = @moons2.S2CellId::from_face_ij(0, 0, 0).parent(10)
  let corner_nbrs = corner_l10.all_neighbors(10)
  let bj_nbrs = bj_leaf.parent(10).all_neighbors(10)
  if corner_nbrs.length() != 7 {
    abort(
      "Expected 7 distinct L10 neighbors at cube corner, observed " +
      corner_nbrs.length().to_string(),
    )
  }
  if bj_nbrs.length() != 8 {
    abort(
      "Expected 8 distinct L10 neighbors for interior cell, observed " +
      bj_nbrs.length().to_string(),
    )
  }
  println("")
  println("2. Cross-Face Distinct Same-Level All-Neighbors (Level 10):")
  println(
    "   Cube corner " +
    corner_l10.to_token() +
    " -> observed=" +
    corner_nbrs.length().to_string() +
    ", expected=7 (PASS)",
  )
  println(
    "   Interior    " +
    bj_leaf.parent(10).to_token() +
    " -> observed=" +
    bj_nbrs.length().to_string() +
    ", expected=8 (PASS)",
  )

  // 3. Antimeridian-Crossing Fiji Rectangle (+/-180 deg, M28 fail on bad coverer opts)
  let fiji = @moons2.S2LatLngRect::from_degrees(-20.5, 176.2, -15.2, -177.8)
  let fiji_coverer = match
    @moons2.S2RegionCoverer::new(
      @moons2.CovererOptions::default(min_level=4, max_level=12, max_cells=12),
    ) {
    Ok(c) => c
    Err(_) => abort("Invalid Fiji coverer options")
  }
  let fiji_cells = fiji_coverer.cover_rect(fiji)
  println("")
  println("3. Antimeridian-Crossing Fiji S2LatLngRect (176.2E to 177.8W):")
  println(
    "   Inverted lng=" +
    fiji.lng.is_inverted().to_string() +
    " | Area=" +
    fiji.area().to_string() +
    " sr | Covered cells=" +
    fiji_cells.length().to_string(),
  )

  // 4. Beijing 80 km Spherical Cap Covering
  let bj_cap = @moons2.S2Cap::from_center_meters(beijing.to_point(), 80000.0)
  let bj_coverer = match
    @moons2.S2RegionCoverer::new(
      @moons2.CovererOptions::default(min_level=6, max_level=14, max_cells=16),
    ) {
    Ok(c) => c
    Err(_) => abort("Invalid Beijing coverer options")
  }
  let bj_cells = bj_coverer.cover_cap(bj_cap)
  let bj_union = @moons2.S2CellUnion::from_ids(bj_cells)
  let bj_tokens = bj_union.to_tokens()
  let tok_buf = StringBuilder()
  for i = 0; i < bj_tokens.length(); i = i + 1 {
    if i > 0 {
      tok_buf.write_string(", ")
    }
    tok_buf.write_string(bj_tokens[i])
  }
  println("")
  println("4. Beijing 80 km S2Cap Covering (max_cells=16):")
  println(
    "   Cells=" +
    bj_cells.length().to_string() +
    " | Center contained=" +
    bj_union.contains_point(beijing.to_point()).to_string() +
    " | Tokens=[" +
    tok_buf.to_string() +
    "]",
  )

  // 5. RFC 7946 GeoJSON Preview (N08: accurate count and conditional ellipsis)
  let preview_cells = if bj_cells.length() >= 2 {
    [bj_cells[0], bj_cells[1]]
  } else {
    bj_cells
  }
  let geojson = @moons2.cells_to_geojson(preview_cells)
  let max_chars = 140
  let truncated = geojson.length() > max_chars
  let preview_len = if truncated { max_chars } else { geojson.length() }
  let suffix = if truncated { "..." } else { "" }
  println("")
  println(
    "5. RFC 7946 GeoJSON Preview (" +
    preview_cells.length().to_string() +
    " covered cell(s)):",
  )
  println("   " + geojson[:preview_len].to_owned() + suffix)

  // 6. Batch shape-index query smoke sample. The CLI uses the same JSON
  // contract exported by bridge/bridge.mbt, keeping IDs stable across targets.
  let shape_query = "{\"cell_level\":8,\"shapes\":[" +
    "{\"type\":\"point\",\"coordinates\":[116.4074,39.9042]}," +
    "{\"type\":\"polyline\",\"coordinates\":[[116.0,39.0],[117.0,40.0]]}" +
    "],\"queries\":[" +
    "{\"type\":\"contains_point\",\"coordinates\":[116.4074,39.9042],\"model\":\"closed\"}," +
    "{\"type\":\"closest_edge\",\"coordinates\":[116.4074,39.9042]}]}"
  let shape_response = @moons2.api_shape_query(shape_query)
  println("")
  println("6. Batch S2ShapeIndex JSON Query:")
  println("   " + shape_response)
}
