///|
/// MoonS2 CLI showcase: demonstrates 64-bit Hilbert S2CellId tokens,
/// cube-corner 7-neighbor topology, antimeridian Fiji rectangle covering,
/// Beijing 80 km spherical cap covering, and RFC 7946 GeoJSON export.
fn main {
  println(
    "MoonS2 v" +
    @moons2.version() +
    " — Pure MoonBit Google S2 Spherical Geometry",
  )
  println("===================================================================")

  // 1. Canonical S2CellId Tokens (Googleplex & Beijing)
  let gplex = @moons2.S2LatLng::from_degrees(37.4220, -122.0841)
  let beijing = @moons2.S2LatLng::from_degrees(39.9042, 116.4074)
  let gplex_leaf = @moons2.S2CellId::from_lat_lng(gplex)
  let bj_leaf = @moons2.S2CellId::from_lat_lng(beijing)
  println("1. 64-bit Hilbert S2CellId Tokens:")
  println(
    "   Googleplex (37.4220, -122.0841): L10=" +
    gplex_leaf.parent(10).to_token() +
    " | L15=" +
    gplex_leaf.parent(15).to_token() +
    " | L30=" +
    gplex_leaf.to_token(),
  )
  println(
    "   Beijing    (39.9042,  116.4074): L10=" +
    bj_leaf.parent(10).to_token() +
    " | L15=" +
    bj_leaf.parent(15).to_token() +
    " | L30=" +
    bj_leaf.to_token(),
  )

  // 2. Cube-Corner 7-Neighbor vs Interior 8-Neighbor Topology
  let corner_l10 = @moons2.S2CellId::from_face_ij(0, 0, 0).parent(10)
  let corner_nbrs = corner_l10.all_neighbors(10)
  let bj_nbrs = bj_leaf.parent(10).all_neighbors(10)
  println("")
  println("2. Cross-Face Spherical Neighbor Topology (Level 10):")
  println(
    "   Cube corner " +
    corner_l10.to_token() +
    " -> " +
    corner_nbrs.length().to_string() +
    " neighbors (exact 7-neighbor corner)",
  )
  println(
    "   Interior    " +
    bj_leaf.parent(10).to_token() +
    " -> " +
    bj_nbrs.length().to_string() +
    " neighbors",
  )

  // 3. Antimeridian-Wrapping Fiji Rectangle (+/-180 deg)
  let fiji = @moons2.S2LatLngRect::from_degrees(-20.5, 176.2, -15.2, -177.8)
  let fiji_coverer = match
    @moons2.S2RegionCoverer::new(
      @moons2.CovererOptions::default(min_level=4, max_level=12, max_cells=12),
    ) {
    Ok(c) => c
    Err(_) => @moons2.S2RegionCoverer::default()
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
    Err(_) => @moons2.S2RegionCoverer::default()
  }
  let bj_cells = bj_coverer.cover_cap(bj_cap)
  let bj_union = @moons2.S2CellUnion::from_ids(bj_cells)
  println("")
  println("4. Beijing 80 km S2Cap Covering (max_cells=16):")
  let bj_tokens = bj_union.to_tokens()
  let tok_buf = StringBuilder()
  for i = 0; i < bj_tokens.length(); i = i + 1 {
    if i > 0 {
      tok_buf.write_string(", ")
    }
    tok_buf.write_string(bj_tokens[i])
  }
  println(
    "   Cells=" +
    bj_cells.length().to_string() +
    " | Center contained=" +
    bj_union.contains_point(beijing.to_point()).to_string() +
    " | Tokens=[" +
    tok_buf.to_string() +
    "]",
  )

  // 5. RFC 7946 GeoJSON Snippet
  let geojson = @moons2.cells_to_geojson(
    if bj_cells.length() > 2 {
      [bj_cells[0], bj_cells[1]]
    } else {
      bj_cells
    },
  )
  let preview_len = if geojson.length() > 140 { 140 } else { geojson.length() }
  println("")
  println("5. RFC 7946 GeoJSON Preview (first 2 covered cells):")
  println("   " + geojson[:preview_len].to_owned() + "...")
}
