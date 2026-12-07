///|
/// Comprehensive blackbox verification test suite for MoonS2 regions:
/// `S2Cap`, antimeridian-safe `S2LatLngRect`, pole-aware `S2Loop`, nested
/// `S2Polygon`, canonical `S2CellUnion`, best-first `S2RegionCoverer`,
/// RFC 7946 GeoJSON I/O, and the JSON bridge API (`s2_api.mbt`).

///|
fn r_assert_close(
  actual : Double,
  expected : Double,
  tol : Double,
) -> Unit raise {
  let diff = (actual - expected).abs()
  if !(diff <= tol) {
    fail(
      "r_assert_close failed: actual=\{actual}, expected=\{expected}, diff=\{diff}, tol=\{tol}",
    )
  }
}

///|
fn r_assert_rel_close(
  actual : Double,
  expected : Double,
  rel_tol : Double,
) -> Unit raise {
  let diff = (actual - expected).abs()
  let denom = Double::max(1.0e-300, expected.abs())
  if !(diff <= rel_tol * denom) {
    fail(
      "r_assert_rel_close failed: actual=\{actual}, expected=\{expected}, rel=\{diff / denom}, tol=\{rel_tol}",
    )
  }
}

///|
fn r_ll_pt(lat_deg : Double, lng_deg : Double) -> @moons2.S2Point {
  @moons2.S2LatLng::from_degrees(lat_deg, lng_deg).to_point()
}

///|
/// Checks that `ids` is strictly sorted, non-overlapping, and satisfies
/// `min_level <= level <= max_level` and `(level - min_level) % level_mod == 0`.
fn verify_covering_constraints(
  ids : Array[@moons2.S2CellId],
  opts : @moons2.CovererOptions,
) -> Unit raise {
  for i = 0; i < ids.length(); i = i + 1 {
    let id = ids[i]
    assert_true(id.is_valid())
    let lvl = id.level()
    assert_true(lvl >= opts.min_level)
    assert_true(lvl <= opts.max_level)
    assert_eq((lvl - opts.min_level) % opts.level_mod, 0)
    if i > 0 {
      assert_true(ids[i - 1] < id)
      assert_true(!ids[i - 1].intersects(id))
    }
  }
}

///|
/// Generates a CCW regular spherical polygon of `n` vertices around `center` at
/// angular radius `radius_rad`.
fn make_cap_polygon_points(
  center : @moons2.S2Point,
  radius_rad : Double,
  n : Int32,
) -> Array[@moons2.S2Point] {
  let u = center.ortho()
  let v = center.cross(u).normalize()
  let cos_r = @math.cos(radius_rad)
  let sin_r = @math.sin(radius_rad)
  let pts : Array[@moons2.S2Point] = []
  let step = 2.0 * @math.PI / n.to_double()
  for i = 0; i < n; i = i + 1 {
    let th = i.to_double() * step
    let dir = u.mul(@math.cos(th)).add(v.mul(@math.sin(th)))
    pts.push(center.mul(cos_r).add(dir.mul(sin_r)).normalize())
  }
  pts
}

// ============================================================================
// 1. S2Cap Tests (Googleplex 10km, Poles, r2 >= 2 Antipodal Exclusion)
// ============================================================================

///|
test "S2Cap: Googleplex 10km golden vector and core algebra" {
  let gplex = r_ll_pt(37.4219999, -122.0840575)
  let cap = @moons2.S2Cap::from_center_meters(gplex, 10000.0)
  assert_true(cap.is_valid())
  assert_true(!cap.is_empty())
  assert_true(!cap.is_full())
  r_assert_rel_close(cap.get_radius().radians, 0.0015696098420815538, 1.0e-12)
  r_assert_rel_close(cap.radius().length2, 2.4636745505514236e-06, 1.0e-12)
  r_assert_rel_close(cap.area(), 7.739861868848488e-06, 1.0e-13)
  r_assert_rel_close(cap.area(), 7.739861868970169e-06, 1.0e-10)
  // MV Caltrain inside; SF Ferry outside.
  let mv_caltrain = r_ll_pt(37.3943, -122.0760)
  let sf_ferry = r_ll_pt(37.7955, -122.3937)
  assert_true(cap.contains_point(gplex))
  assert_true(cap.interior_contains_point(gplex))
  assert_true(cap.contains_point(mv_caltrain))
  assert_true(!cap.contains_point(sf_ferry))
  // Empty / full / point / height / area constructors & complement involution.
  let empty = @moons2.S2Cap::empty()
  let full = @moons2.S2Cap::full()
  assert_true(empty.is_valid() && empty.is_empty() && !empty.is_full())
  assert_true(full.is_valid() && full.is_full() && !full.is_empty())
  assert_eq(empty.area(), 0.0)
  r_assert_close(full.area(), 4.0 * @math.PI, 1.0e-14)
  assert_true(empty.complement().is_full())
  assert_true(full.complement().is_empty())
  assert_true(!empty.contains_point(gplex))
  assert_true(full.contains_point(gplex))
  assert_true(full.interior_contains_point(full.center().neg()))
  let pt_cap = @moons2.S2Cap::from_point(gplex)
  assert_true(pt_cap.contains_point(gplex))
  assert_true(!pt_cap.interior_contains_point(gplex))
  assert_eq(pt_cap.height(), 0.0)
  let hemi = @moons2.S2Cap::from_center_height(
    @moons2.S2Point::from_raw(0.0, 0.0, 1.0),
    1.0,
  )
  r_assert_close(hemi.area(), 2.0 * @math.PI, 1.0e-14)
  let by_area = @moons2.S2Cap::from_center_area(gplex, cap.area())
  r_assert_rel_close(by_area.radius().length2, cap.radius().length2, 1.0e-12)
  // Complement involution and add/union/expanded.
  let comp = cap.complement()
  r_assert_close(cap.area() + comp.area(), 4.0 * @math.PI, 1.0e-12)
  assert_true(comp.complement().approx_equals(cap))
  assert_true(!comp.contains_point(gplex))
  assert_true(comp.contains_point(sf_ferry))
  assert_true(cap.contains_cap(pt_cap))
  assert_true(cap.intersects_cap(pt_cap))
  let expanded = cap.add_point(sf_ferry)
  assert_true(expanded.contains_point(sf_ferry))
  assert_true(expanded.contains_cap(cap))
  let bigger = cap.expanded(@moons2.S1Angle::from_degrees(1.0))
  assert_true(bigger.contains_cap(cap))
  assert_true(bigger.contains_point(sf_ferry))
  let shrunk = cap.expanded(@moons2.S1Angle::from_degrees(-5.0))
  assert_true(shrunk.is_empty())
  // Rect bound & cell union bound contain cap points.
  let rect = cap.get_rect_bound()
  assert_true(rect.contains_point(gplex))
  assert_true(rect.contains_point(mv_caltrain))
  let bound_union = @moons2.S2CellUnion::from_ids(cap.get_cell_union_bound())
  assert_true(bound_union.num_cells() <= 6)
  assert_true(bound_union.contains_point(gplex))
  assert_true(bound_union.contains_point(mv_caltrain))
}

///|
test "S2Cap: North/South poles and r2 >= 2 huge cap antipodal exclusion" {
  let north = @moons2.S2Point::from_raw(0.0, 0.0, 1.0)
  let south = @moons2.S2Point::from_raw(0.0, 0.0, -1.0)
  // Polar caps produce full longitude rect bounds.
  let np_cap = @moons2.S2Cap::from_center_angle(
    north,
    @moons2.S1Angle::from_degrees(12.0),
  )
  let np_rect = np_cap.get_rect_bound()
  assert_true(np_rect.lng.is_full())
  r_assert_close(np_rect.lat_hi().degrees(), 90.0, 1.0e-11)
  r_assert_close(np_rect.lat_lo().degrees(), 78.0, 1.0e-11)
  let sp_cap = @moons2.S2Cap::from_center_angle(
    south,
    @moons2.S1Angle::from_degrees(15.0),
  )
  let sp_rect = sp_cap.get_rect_bound()
  assert_true(sp_rect.lng.is_full())
  r_assert_close(sp_rect.lat_lo().degrees(), -90.0, 1.0e-11)
  r_assert_close(sp_rect.lat_hi().degrees(), -75.0, 1.0e-11)
  // CRITICAL r2 >= 2 antipodal exclusion test:
  // Huge cap around North Pole with r2 = 3.9 excludes a small cap of r2 = 0.1
  // around South Pole (center of face 5), even though ALL 4 vertices of face 5
  // have d2 = 2 + 2/sqrt(3) ~= 3.1547 <= 3.9 and are contained in the cap!
  let huge_cap = @moons2.S2Cap::from_center_chord_angle(
    north,
    @moons2.S1ChordAngle::from_length2(3.9),
  )
  let face5 = @moons2.S2Cell::from_face(5)
  for k = 0; k < 4; k = k + 1 {
    assert_true(huge_cap.contains_point(face5.get_vertex(k)))
  }
  assert_true(!huge_cap.contains_point(south))
  assert_true(!huge_cap.contains_cell(face5))
  assert_true(huge_cap.may_intersect(face5))
  assert_true(huge_cap.contains_cell(@moons2.S2Cell::from_face(2)))
  // Edge-intruding antipodal exclusion: complement centered just outside a cell edge
  // so no vertex is excluded and complement center is outside cell, yet complement
  // bites across the middle of an edge of face 0.
  let face0 = @moons2.S2Cell::from_face(0)
  // Face 0 right edge is at u = 1 (x = y, z = 0) -> midpoint (1/sqrt(2), 1/sqrt(2), 0).
  // Put complement center slightly outside face 0 at (0.65, 0.76, 0).normalize(),
  // with radius just large enough to cross x = y without reaching any corner of face 0.
  let comp_center = @moons2.S2Point::from_raw(0.65, 0.76, 0.0).normalize()
  let comp_cap = @moons2.S2Cap::from_center_angle(
    comp_center,
    @moons2.S1Angle::from_degrees(10.0),
  )
  assert_true(!face0.contains_point(comp_center))
  assert_true(comp_cap.may_intersect(face0))
  let huge_biting = comp_cap.complement()
  assert_true(huge_biting.radius().length2 > 2.0)
  for k = 0; k < 4; k = k + 1 {
    assert_true(huge_biting.contains_point(face0.get_vertex(k)))
  }
  assert_true(!huge_biting.contains_cell(face0))
  // Exact hemisphere (r2 == 2.0) centered at +x contains face 0 and is disjoint from face 3.
  let east_hemi = @moons2.S2Cap::from_center_chord_angle(
    @moons2.S2Point::from_raw(1.0, 0.0, 0.0),
    @moons2.S1ChordAngle::right(),
  )
  assert_true(east_hemi.contains_cell(face0))
  assert_true(!east_hemi.contains_cell(@moons2.S2Cell::from_face(3)))
  assert_true(!east_hemi.may_intersect(@moons2.S2Cell::from_face(3)))
  // S2Region dynamic dispatch on S2Cap.
  let reg : &@moons2.S2Region = huge_cap
  assert_true(!reg.contains_cell(face5))
  assert_true(reg.contains_cell(@moons2.S2Cell::from_face(2)))
}

// ============================================================================
// 2. S2LatLngRect Tests (Fiji Antimeridian, Poles, Set Ops, Cell Predicates)
// ============================================================================

///|
test "S2LatLngRect: antimeridian Fiji golden vector and full API" {
  let fiji = @moons2.S2LatLngRect::from_degrees(-10.0, 170.0, 10.0, -170.0)
  assert_true(fiji.is_valid())
  assert_true(!fiji.is_empty())
  assert_true(!fiji.is_full())
  assert_true(!fiji.is_point())
  assert_true(fiji.lng.is_inverted())
  r_assert_rel_close(fiji.area(), 0.12122929761504078, 1.0e-13)
  assert_true(fiji.contains_lat_lng(@moons2.S2LatLng::from_degrees(0.0, 179.0)))
  assert_true(
    fiji.contains_lat_lng(@moons2.S2LatLng::from_degrees(0.0, -179.0)),
  )
  assert_true(fiji.contains_lat_lng(@moons2.S2LatLng::from_degrees(0.0, 180.0)))
  assert_true(
    fiji.contains_lat_lng(@moons2.S2LatLng::from_degrees(0.0, -180.0)),
  )
  assert_true(fiji.contains_point(r_ll_pt(5.0, 175.0)))
  assert_true(fiji.contains_point(r_ll_pt(-5.0, -175.0)))
  assert_true(!fiji.contains_lat_lng(@moons2.S2LatLng::from_degrees(0.0, 0.0)))
  assert_true(
    !fiji.contains_lat_lng(@moons2.S2LatLng::from_degrees(0.0, 169.0)),
  )
  assert_true(
    !fiji.contains_lat_lng(@moons2.S2LatLng::from_degrees(0.0, -169.0)),
  )
  // Center is at (0 deg, 180 deg); centroid points along -x.
  r_assert_close(fiji.center().lat_degrees(), 0.0, 1.0e-12)
  r_assert_close(fiji.center().lng_degrees().abs(), 180.0, 1.0e-12)
  r_assert_close(fiji.size().lat_degrees(), 20.0, 1.0e-12)
  r_assert_close(fiji.size().lng_degrees(), 20.0, 1.0e-12)
  let c = fiji.centroid()
  assert_true(c.x < 0.0)
  r_assert_close(c.y, 0.0, 1.0e-12)
  r_assert_close(c.z, 0.0, 1.0e-12)
  // Constructors & set operations.
  let empty = @moons2.S2LatLngRect::empty()
  let full = @moons2.S2LatLngRect::full()
  assert_true(empty.is_valid() && empty.is_empty())
  assert_true(full.is_valid() && full.is_full())
  r_assert_close(full.area(), 4.0 * @math.PI, 1.0e-14)
  assert_eq(empty.area(), 0.0)
  let pt_rect = @moons2.S2LatLngRect::from_point(
    @moons2.S2LatLng::from_degrees(0.0, 179.0),
  )
  assert_true(pt_rect.is_point() && fiji.contains_rect(pt_rect))
  let pair = @moons2.S2LatLngRect::from_point_pair(
    @moons2.S2LatLng::from_degrees(-5.0, 175.0),
    @moons2.S2LatLng::from_degrees(5.0, -175.0),
  )
  assert_true(pair.lng.is_inverted())
  assert_true(fiji.contains_rect(pair))
  assert_true(fiji.intersects_rect(pair))
  assert_eq(fiji.intersection(pair), pair)
  let atlantic = @moons2.S2LatLngRect::from_degrees(-10.0, -40.0, 10.0, -20.0)
  assert_true(!fiji.intersects_rect(atlantic))
  assert_true(fiji.intersection(atlantic).is_empty())
  assert_true(fiji.intersection(atlantic).is_valid())
  let merged = fiji.union(atlantic)
  assert_true(merged.contains_rect(fiji) && merged.contains_rect(atlantic))
  let added = pair.add_point(r_ll_pt(0.0, 170.0))
  assert_true(added.contains_point(r_ll_pt(0.0, 170.0)))
  // Expanded by distance across antimeridian and across North Pole.
  let exp_fiji = fiji.expanded_by_distance(@moons2.S1Angle::from_degrees(2.0))
  assert_true(exp_fiji.contains_rect(fiji))
  assert_true(exp_fiji.lng.is_inverted())
  let near_pole = @moons2.S2LatLngRect::from_degrees(85.0, 10.0, 88.0, 20.0)
  let over_pole = near_pole.expanded_by_distance(
    @moons2.S1Angle::from_degrees(5.0),
  )
  assert_true(over_pole.lng.is_full())
  r_assert_close(over_pole.lat_hi().degrees(), 90.0, 1.0e-12)
  // Cap bound covers all 4 corners & center.
  let cap_b = fiji.get_cap_bound()
  assert_true(cap_b.contains_point(fiji.center().to_point()))
  assert_true(cap_b.contains_point(r_ll_pt(-10.0, 170.0)))
  assert_true(cap_b.contains_point(r_ll_pt(-10.0, -170.0)))
  assert_true(cap_b.contains_point(r_ll_pt(10.0, 170.0)))
  assert_true(cap_b.contains_point(r_ll_pt(10.0, -170.0)))
  // Cell predicates across antimeridian face 3.
  let anti_cell = @moons2.S2Cell::from_id(
    @moons2.S2CellId::from_lat_lng(@moons2.S2LatLng::from_degrees(0.0, 179.5)).parent(
      8,
    ),
  )
  assert_true(fiji.contains_cell(anti_cell))
  assert_true(fiji.may_intersect(anti_cell))
  assert_true(fiji.may_intersect(@moons2.S2Cell::from_face(3)))
  assert_true(!fiji.contains_cell(@moons2.S2Cell::from_face(3)))
  assert_true(!fiji.may_intersect(@moons2.S2Cell::from_face(0)))
  let reg : &@moons2.S2Region = fiji
  assert_true(reg.contains_cell(anti_cell))
}

// ============================================================================
// 3. S2Loop Tests (Validation, Poles, Hemisphere, Geodesic Bound, Cell Loop)
// ============================================================================

///|
test "S2Loop: checked constructor validation and array copy isolation" {
  let x = @moons2.S2Point::from_raw(1.0, 0.0, 0.0)
  let y = @moons2.S2Point::from_raw(0.0, 1.0, 0.0)
  let z = @moons2.S2Point::from_raw(0.0, 0.0, 1.0)
  // Too few vertices
  assert_eq(
    @moons2.S2Loop::from_points([x, y]),
    Err(@moons2.InvalidCoordinates),
  )
  // Non-finite
  assert_eq(
    @moons2.S2Loop::from_points([
      @moons2.S2Point::from_raw(@double.not_a_number, 0.0, 1.0),
      y,
      z,
    ]),
    Err(@moons2.NonFiniteValue),
  )
  // Zero vector
  assert_eq(
    @moons2.S2Loop::from_points([@moons2.S2Point::from_raw(0.0, 0.0, 0.0), y, z]),
    Err(@moons2.ZeroVector),
  )
  // Non-unit vector
  assert_eq(
    @moons2.S2Loop::from_points([@moons2.S2Point::from_raw(2.0, 0.0, 0.0), y, z]),
    Err(@moons2.NonUnitVector),
  )
  // Duplicate adjacent vertex
  assert_eq(
    @moons2.S2Loop::from_points([x, x, y, z]),
    Err(@moons2.DuplicateVertex(0)),
  )
  // Antipodal edge
  assert_eq(
    @moons2.S2Loop::from_points([x, x.neg(), y]),
    Err(@moons2.AntipodalEdge(0)),
  )
  // Bowtie self-intersection
  let bowtie = [
    r_ll_pt(0.0, 0.0),
    r_ll_pt(10.0, 10.0),
    r_ll_pt(0.0, 10.0),
    r_ll_pt(10.0, 0.0),
  ]
  match @moons2.S2Loop::from_points(bowtie) {
    Err(@moons2.SelfIntersection(_, _)) => ()
    _ => fail("expected SelfIntersection")
  }
  // Degenerate 180-degree foldback slit (collinear reversal)
  let mid_xy = x.add(y).normalize()
  match @moons2.S2Loop::from_points([x, y, mid_xy]) {
    Err(@moons2.SelfIntersection(_, _)) => ()
    _ => fail("expected SelfIntersection for 180-degree foldback slit")
  }
  // Input array mutation must NOT affect constructed loop.
  let src = [x, y, z]
  let ring = @moons2.S2Loop::from_points(src).unwrap()
  src[0] = z
  assert_eq(ring.vertex(0), x)
  assert_eq(ring.vertex(-1), z)
  assert_eq(ring.vertex(3), x)
}

///|
test "S2Loop: pole-aware containment, area, centroid, normalization, and bounds" {
  // Positive octant (1,0,0), (0,1,0), (0,0,1)
  let x = @moons2.S2Point::from_raw(1.0, 0.0, 0.0)
  let y = @moons2.S2Point::from_raw(0.0, 1.0, 0.0)
  let z = @moons2.S2Point::from_raw(0.0, 0.0, 1.0)
  let octant = @moons2.S2Loop::from_points([x, y, z]).unwrap()
  assert_true(!octant.is_empty_or_full())
  assert_true(!octant.origin_inside)
  assert_true(octant.is_normalized())
  r_assert_close(octant.area(), @math.PI / 2.0, 1.0e-13)
  let c = octant.centroid()
  r_assert_close(c.x, @math.PI / 4.0, 1.0e-13)
  r_assert_close(c.y, @math.PI / 4.0, 1.0e-13)
  r_assert_close(c.z, @math.PI / 4.0, 1.0e-13)
  let inside_oct = @moons2.S2Point::from_raw(1.0, 1.0, 1.0).normalize()
  let outside_oct = @moons2.S2Point::from_raw(-1.0, -1.0, -1.0).normalize()
  assert_true(octant.contains_point(inside_oct))
  assert_true(!octant.contains_point(outside_oct))
  // Invert & normalize
  let inv = octant.invert()
  assert_true(inv.origin_inside)
  assert_true(!inv.is_normalized())
  r_assert_close(inv.area(), 3.5 * @math.PI, 1.0e-13)
  assert_true(!inv.contains_point(inside_oct))
  assert_true(inv.contains_point(outside_oct))
  let renorm = inv.normalize()
  assert_true(renorm.is_normalized())
  assert_true(!renorm.origin_inside)
  r_assert_close(renorm.area(), @math.PI / 2.0, 1.0e-13)
  assert_true(renorm.contains_point(inside_oct))
  // Northern hemisphere equatorial 4-gon: area == 2*pi, contains North Pole & S2Point::origin()!
  let north_hemi = @moons2.S2Loop::from_points([x, y, x.neg(), y.neg()]).unwrap()
  assert_true(north_hemi.origin_inside)
  assert_true(north_hemi.is_normalized())
  r_assert_close(north_hemi.area(), 2.0 * @math.PI, 1.0e-13)
  assert_true(north_hemi.contains_point(z))
  assert_true(!north_hemi.contains_point(z.neg()))
  // North Pole 8-gon at lat = 80 deg (contains both North Pole and S2Point::origin()!)
  let np_pts = make_cap_polygon_points(z, 10.0 * @math.PI / 180.0, 8)
  let np_loop = @moons2.S2Loop::from_points(np_pts).unwrap()
  assert_true(np_loop.origin_inside)
  assert_true(np_loop.contains_point(z))
  assert_true(np_loop.contains_point(r_ll_pt(85.0, 123.0)))
  assert_true(!np_loop.contains_point(r_ll_pt(0.0, 0.0)))
  assert_true(!np_loop.contains_point(z.neg()))
  let np_bound = np_loop.get_rect_bound()
  assert_true(np_bound.lng.is_full())
  r_assert_close(np_bound.lat_hi().degrees(), 90.0, 1.0e-12)
  // South Pole 8-gon at lat = -80 deg (CCW looking from outside south pole!)
  let sp_pts = make_cap_polygon_points(z.neg(), 10.0 * @math.PI / 180.0, 8)
  let sp_loop = @moons2.S2Loop::from_points(sp_pts).unwrap()
  assert_true(!sp_loop.origin_inside)
  assert_true(sp_loop.contains_point(z.neg()))
  assert_true(sp_loop.contains_point(r_ll_pt(-85.0, -45.0)))
  assert_true(!sp_loop.contains_point(z))
  assert_true(!sp_loop.contains_point(r_ll_pt(0.0, 0.0)))
  let sp_bound = sp_loop.get_rect_bound()
  assert_true(sp_bound.lng.is_full())
  r_assert_close(sp_bound.lat_lo().degrees(), -90.0, 1.0e-12)
  // Great-circle geodesic latitude bulge: edge (45,-45) -> (45,+45) peaks at ~54.7356 deg!
  let bulge = @moons2.S2Loop::from_lat_lng_degrees([
    (10.0, -45.0),
    (10.0, 45.0),
    (45.0, 45.0),
    (45.0, -45.0),
  ]).unwrap()
  let bulge_rect = bulge.get_rect_bound()
  assert_true(bulge_rect.lat_hi().degrees() > 54.73)
  assert_true(bulge_rect.lat_hi().degrees() < 54.74)
  // S2Loop::from_cell exact area & containment on L10 Googleplex cell
  let gplex_cell = @moons2.S2Cell::from_id(
    @moons2.S2CellId::from_token("808fbb").unwrap(),
  )
  let cell_loop = @moons2.S2Loop::from_cell(gplex_cell)
  r_assert_rel_close(cell_loop.area(), gplex_cell.exact_area(), 1.0e-12)
  assert_true(cell_loop.contains_cell(gplex_cell))
  assert_true(cell_loop.may_intersect(gplex_cell))
  assert_true(cell_loop.contains_point(gplex_cell.get_center()))
  // Adjacent cell loop shares edge -> disjoint interiors
  let nbr_cell = @moons2.S2Cell::from_id(gplex_cell.id.edge_neighbors()[0])
  let nbr_loop = @moons2.S2Loop::from_cell(nbr_cell)
  assert_true(!cell_loop.contains_loop(nbr_loop))
  assert_true(!cell_loop.intersects_loop(nbr_loop))
}

// ============================================================================
// 4. S2Polygon Tests (Nested Shell + Hole + Island, Oriented Rings, Ring Harbor)
// ============================================================================

///|
test "S2Polygon: nested shell, hole, and island hierarchy + XOR parity" {
  let center = r_ll_pt(30.0, 120.0)
  let outer_pts = make_cap_polygon_points(center, 10.0 * @math.PI / 180.0, 12)
  let hole_ccw_pts = make_cap_polygon_points(center, 5.0 * @math.PI / 180.0, 12)
  let island_pts = make_cap_polygon_points(center, 1.5 * @math.PI / 180.0, 12)
  let outer = @moons2.S2Loop::from_points(outer_pts).unwrap()
  let hole_ccw = @moons2.S2Loop::from_points(hole_ccw_pts).unwrap()
  let island = @moons2.S2Loop::from_points(island_pts).unwrap()
  // Build from_loops in shuffled order to test depth/parent reconstruction!
  let poly = @moons2.S2Polygon::from_loops([island, outer, hole_ccw]).unwrap()
  assert_eq(poly.num_loops(), 3)
  assert_true(!poly.is_empty())
  assert_eq(poly.loops[0].depth, 0)
  assert_eq(poly.loops[0].parent_index, None)
  assert_eq(poly.loops[1].depth, 1)
  assert_eq(poly.loops[1].parent_index, Some(0))
  assert_eq(poly.loops[2].depth, 2)
  assert_eq(poly.loops[2].parent_index, Some(1))
  let expected_area = outer.area() - hole_ccw.area() + island.area()
  r_assert_rel_close(poly.area(), expected_area, 1.0e-12)
  // XOR parity checks:
  let p_island = r_ll_pt(30.0, 120.0) // 0 deg from center (inside island)
  let p_hole = r_ll_pt(33.0, 120.0) // 3 deg from center (inside hole, outside island)
  let p_shell = r_ll_pt(37.5, 120.0) // 7.5 deg from center (inside shell, outside hole)
  let p_out = r_ll_pt(45.0, 120.0) // 15 deg from center (outside)
  assert_true(poly.contains_point(p_island))
  assert_true(!poly.contains_point(p_hole))
  assert_true(poly.contains_point(p_shell))
  assert_true(!poly.contains_point(p_out))
  // Cell containment / hole pruning:
  let cell_in_hole = @moons2.S2Cell::from_id(
    @moons2.S2CellId::from_point(p_hole).parent(10),
  )
  assert_true(!poly.may_intersect(cell_in_hole))
  assert_true(!poly.contains_cell(cell_in_hole))
  let cell_in_island = @moons2.S2Cell::from_id(
    @moons2.S2CellId::from_point(p_island).parent(10),
  )
  assert_true(poly.contains_cell(cell_in_island))
  assert_true(poly.may_intersect(cell_in_island))
  let cell_in_shell = @moons2.S2Cell::from_id(
    @moons2.S2CellId::from_point(p_shell).parent(10),
  )
  assert_true(poly.contains_cell(cell_in_shell))
  // Oriented rings constructor: CCW outer, CW hole, CCW island
  let hole_cw_pts : Array[@moons2.S2Point] = []
  for i = hole_ccw_pts.length() - 1; i >= 0; i = i - 1 {
    hole_cw_pts.push(hole_ccw_pts[i])
  }
  let oriented = @moons2.S2Polygon::from_oriented_rings([
    outer_pts, hole_cw_pts, island_pts,
  ]).unwrap()
  r_assert_rel_close(oriented.area(), expected_area, 1.0e-12)
  assert_true(oriented.contains_point(p_island))
  assert_true(!oriented.contains_point(p_hole))
  assert_true(oriented.contains_point(p_shell))
  // Reject wrongly oriented (CCW) hole inside CCW outer shell
  assert_eq(
    @moons2.S2Polygon::from_oriented_rings([outer_pts, hole_ccw_pts]),
    Err(@moons2.InvalidLoopNesting),
  )
  // Reject lone CW ring in oriented constructor
  assert_eq(
    @moons2.S2Polygon::from_oriented_rings([hole_cw_pts]),
    Err(@moons2.InvalidLoopNesting),
  )
  // Reject crossing loops in from_loops
  let cross_a = @moons2.S2Loop::from_lat_lng_degrees([
    (0.0, 0.0),
    (0.0, 10.0),
    (10.0, 10.0),
    (10.0, 0.0),
  ]).unwrap()
  let cross_b = @moons2.S2Loop::from_lat_lng_degrees([
    (5.0, 5.0),
    (5.0, 15.0),
    (15.0, 15.0),
    (15.0, 5.0),
  ]).unwrap()
  assert_eq(
    @moons2.S2Polygon::from_loops([cross_a, cross_b]),
    Err(@moons2.InvalidLoopNesting),
  )
  // Studio preset: Ring Harbor (CCW outer + CW inner hole)
  let ring_harbor = @moons2.S2Polygon::from_oriented_lat_lng_degrees([
    [(24.5, 118.0), (23.8, 129.5), (33.2, 132.0), (35.4, 121.0), (29.8, 117.2)],
    [(27.4, 122.2), (31.2, 122.8), (30.6, 127.6), (26.8, 126.8)],
  ]).unwrap()
  assert_eq(ring_harbor.num_loops(), 2)
  assert_true(!ring_harbor.contains_point(r_ll_pt(29.0, 125.0))) // inside hole
  assert_true(ring_harbor.contains_point(r_ll_pt(25.5, 124.0))) // in outer shell
}

// ============================================================================
// 5. S2CellUnion Tests (Golden Vector, Face Non-Merge, Denormalize, Set Laws)
// ============================================================================

///|
test "S2CellUnion: golden normalization vector, denormalize, and set algebra" {
  // Golden vector from PHASE0_VERIFIED_SPEC.md
  let u = @moons2.S2CellUnion::from_tokens([
    "808fbbc", "808fba5", "808fbac", "35f053", "808fba4", "808fbb4",
  ]).unwrap()
  assert_eq(u.to_tokens(), ["35f053", "808fbb"])
  assert_eq(u.num_cells(), 2)
  assert_true(u.contains_id(@moons2.S2CellId::from_token("808fba5").unwrap()))
  assert_true(u.contains_id(@moons2.S2CellId::from_token("808fbb").unwrap()))
  assert_true(u.contains_point(r_ll_pt(37.4219999, -122.0840575)))
  assert_true(u.contains_point(r_ll_pt(39.9042, 116.4074)))
  assert_true(!u.contains_point(r_ll_pt(0.0, 0.0)))
  // All 6 face cells must NEVER merge!
  let faces = @moons2.S2CellUnion::from_tokens(["b", "9", "7", "5", "3", "1"]).unwrap()
  assert_eq(faces.to_tokens(), ["1", "3", "5", "7", "9", "b"])
  r_assert_close(faces.exact_area(), 4.0 * @math.PI, 1.0e-13)
  r_assert_close(faces.average_area(), 4.0 * @math.PI, 1.0e-13)
  // Recursive 2-level merge: all 16 L12 children of "808fbb" collapse to ["808fbb"]!
  let parent_id = @moons2.S2CellId::from_token("808fbb").unwrap()
  let l12 : Array[@moons2.S2CellId] = []
  let mut cur = parent_id.child_begin_at_level(12)
  let end = parent_id.child_end_at_level(12)
  while cur != end {
    l12.push(cur)
    cur = cur.next()
  }
  assert_eq(l12.length(), 16)
  let collapsed = @moons2.S2CellUnion::from_ids(l12)
  assert_eq(collapsed.to_tokens(), ["808fbb"])
  // Strict from_tokens rejects invalid and "X"
  assert_eq(
    @moons2.S2CellUnion::from_tokens(["X"]),
    Err(@moons2.InvalidToken("X")),
  )
  assert_eq(
    @moons2.S2CellUnion::from_tokens(["808fbb", "g"]),
    Err(@moons2.InvalidToken("g")),
  )
  assert_eq(
    @moons2.S2CellUnion::from_tokens(["ffffffffffffffff"]),
    Err(@moons2.InvalidToken("ffffffffffffffff")),
  )
  // Denormalize preserves area and enforces min_level & level_mod
  let denorm = u.denormalize(11, 2)
  assert_eq(denorm.length(), 8)
  let mut denorm_area = 0.0
  for i = 0; i < denorm.length(); i = i + 1 {
    assert_eq(denorm[i].level(), 11)
    denorm_area = denorm_area + @moons2.S2Cell::from_id(denorm[i]).exact_area()
  }
  r_assert_rel_close(denorm_area, u.exact_area(), 1.0e-12)
  // Set algebra laws on overlapping multi-level unions A and B
  let c0 = parent_id.child(0)
  let c1 = parent_id.child(1)
  let c2 = parent_id.child(2)
  let c3 = parent_id.child(3)
  let a = @moons2.S2CellUnion::from_ids([c0, c1, c2.child(0), c2.child(1)])
  let b = @moons2.S2CellUnion::from_ids([c1.child(2), c1.child(3), c2, c3])
  let ab_union = a.union(b)
  let ba_union = b.union(a)
  assert_eq(ab_union, ba_union)
  // Wait: a ∪ b covers all of c0, c1, c2, c3 -> merges to [parent_id]!
  assert_eq(ab_union.to_tokens(), ["808fbb"])
  let ab_inter = a.intersection(b)
  let ba_inter = b.intersection(a)
  assert_eq(ab_inter, ba_inter)
  let a_minus_b = a.difference(b)
  // (A \ B) ∪ (A ∩ B) == A
  assert_eq(a_minus_b.union(ab_inter), a)
  // (A \ B) ∩ B == ∅
  assert_true(a_minus_b.intersection(b).is_empty())
  // A \ A == ∅ and A \ ∅ == A
  assert_true(a.difference(a).is_empty())
  assert_eq(a.difference(@moons2.S2CellUnion::empty()), a)
  // Inclusion-exclusion area law
  r_assert_rel_close(
    ab_union.exact_area(),
    a.exact_area() + b.exact_area() - ab_inter.exact_area(),
    1.0e-12,
  )
  // intersection_with_id
  assert_eq(
    a.intersection_with_id(c2),
    @moons2.S2CellUnion::from_ids([c2.child(0), c2.child(1)]),
  )
  assert_eq(a.intersection_with_id(c0), @moons2.S2CellUnion::from_ids([c0]))
  assert_true(a.intersection_with_id(c3).is_empty())
  assert_true(ab_union.contains_union(a))
  assert_true(a.intersects_union(b))
  assert_true(!a_minus_b.intersects_union(b))
  // Bounds & S2Region trait
  let cu_cap = u.get_cap_bound()
  assert_true(cu_cap.contains_point(r_ll_pt(37.4219999, -122.0840575)))
  assert_true(cu_cap.contains_point(r_ll_pt(39.9042, 116.4074)))
  let reg : &@moons2.S2Region = u
  assert_true(reg.contains_cell(@moons2.S2Cell::from_id(c0)))
}

// ============================================================================
// 6. S2RegionCoverer Tests (Priority Queue, Constraints, Containment, Route)
// ============================================================================

///|
test "S2RegionCoverer: options validation, constraints, and full containment" {
  // Invalid option rejections
  assert_eq(
    @moons2.S2RegionCoverer::new({
      min_level: 10,
      max_level: 5,
      level_mod: 1,
      max_cells: 8,
    }),
    Err(@moons2.InvalidCovererOptions),
  )
  assert_eq(
    @moons2.S2RegionCoverer::new({
      min_level: -1,
      max_level: 10,
      level_mod: 1,
      max_cells: 8,
    }),
    Err(@moons2.InvalidCovererOptions),
  )
  assert_eq(
    @moons2.S2RegionCoverer::new({
      min_level: 0,
      max_level: 31,
      level_mod: 1,
      max_cells: 8,
    }),
    Err(@moons2.InvalidCovererOptions),
  )
  assert_eq(
    @moons2.S2RegionCoverer::new({
      min_level: 0,
      max_level: 10,
      level_mod: 4,
      max_cells: 8,
    }),
    Err(@moons2.InvalidCovererOptions),
  )
  assert_eq(
    @moons2.S2RegionCoverer::new({
      min_level: 0,
      max_level: 10,
      level_mod: 1,
      max_cells: 0,
    }),
    Err(@moons2.InvalidCovererOptions),
  )

  // Googleplex 10km cap: exterior + interior + level_mod = 2 + level_mod = 3 + fast
  let gplex = r_ll_pt(37.4219999, -122.0840575)
  let cap = @moons2.S2Cap::from_center_meters(gplex, 10000.0)
  let opts1 : @moons2.CovererOptions = {
    min_level: 8,
    max_level: 16,
    level_mod: 1,
    max_cells: 16,
  }
  let cov1 = @moons2.S2RegionCoverer::new(opts1).unwrap()
  let ext1 = cov1.get_covering(cap)
  verify_covering_constraints(ext1, opts1)
  assert_true(ext1.length() > 0 && ext1.length() <= opts1.max_cells)
  // Determinism check
  assert_eq(cov1.get_covering(cap), ext1)
  // Full containment on 100 sampled points inside the cap!
  let ext_union = @moons2.S2CellUnion::from_ids(ext1)
  assert_true(ext_union.exact_area() >= cap.area())
  let cap_r = cap.get_radius().radians
  let u = gplex.ortho()
  let v = gplex.cross(u).normalize()
  for ring_idx = 0; ring_idx < 5; ring_idx = ring_idx + 1 {
    let frac = (ring_idx + 1).to_double() * 0.198
    let r = cap_r * frac
    for k = 0; k < 20; k = k + 1 {
      let th = k.to_double() * (2.0 * @math.PI / 20.0)
      let dir = u.mul(@math.cos(th)).add(v.mul(@math.sin(th)))
      let pt = gplex.mul(@math.cos(r)).add(dir.mul(@math.sin(r))).normalize()
      assert_true(cap.contains_point(pt))
      assert_true(ext_union.contains_point(pt))
    }
  }
  // Interior covering: every cell strictly inside cap, area <= cap.area()
  let int1 = cov1.get_interior_covering(cap)
  verify_covering_constraints(int1, opts1)
  assert_true(int1.length() > 0 && int1.length() <= opts1.max_cells)
  for i = 0; i < int1.length(); i = i + 1 {
    assert_true(cap.contains_cell(@moons2.S2Cell::from_id(int1[i])))
  }
  let int_union = cov1.get_interior_cell_union(cap)
  assert_true(int_union.exact_area() <= cap.area())
  assert_true(ext_union.contains_union(int_union))

  // Constrained level_mod = 2 and level_mod = 3 coverings must preserve mod constraints!
  let opts_mod2 : @moons2.CovererOptions = {
    min_level: 7,
    max_level: 16,
    level_mod: 2,
    max_cells: 12,
  }
  let cov_mod2 = @moons2.S2RegionCoverer::new(opts_mod2).unwrap()
  let ext_mod2 = cov_mod2.get_covering(cap)
  verify_covering_constraints(ext_mod2, opts_mod2)
  assert_true(@moons2.S2CellUnion::from_ids(ext_mod2).contains_point(gplex))

  let opts_mod3 : @moons2.CovererOptions = {
    min_level: 6,
    max_level: 15,
    level_mod: 3,
    max_cells: 16,
  }
  let cov_mod3 = @moons2.S2RegionCoverer::new(opts_mod3).unwrap()
  let ext_mod3 = cov_mod3.get_covering(cap)
  verify_covering_constraints(ext_mod3, opts_mod3)
  assert_true(@moons2.S2CellUnion::from_ids(ext_mod3).contains_point(gplex))

  // Fast covering covers the cap
  let fast = cov1.get_fast_covering(cap)
  verify_covering_constraints(fast, opts1)
  assert_true(@moons2.S2CellUnion::from_ids(fast).contains_point(gplex))
  // Single-cell covering (max_cells = 1)
  let cov_one = @moons2.S2RegionCoverer::new({
    min_level: 0,
    max_level: 30,
    level_mod: 1,
    max_cells: 1,
  }).unwrap()
  let single = cov_one.cover_cap(cap)
  assert_eq(single.length(), 1)
  assert_true(@moons2.S2Cell::from_id(single[0]).contains_point(gplex))
}

///|
test "S2RegionCoverer: antimeridian rect, polar cap, polygon with hole, and trans-Pacific route" {
  let opts : @moons2.CovererOptions = {
    min_level: 2,
    max_level: 12,
    level_mod: 1,
    max_cells: 24,
  }
  let coverer = @moons2.S2RegionCoverer::new(opts).unwrap()

  // 1. Fiji antimeridian rect
  let fiji = @moons2.S2LatLngRect::from_degrees(-10.0, 170.0, 10.0, -170.0)
  let fiji_ext = coverer.cover_rect(fiji)
  verify_covering_constraints(fiji_ext, opts)
  let fiji_u = @moons2.S2CellUnion::from_ids(fiji_ext)
  assert_true(fiji_u.exact_area() >= fiji.area())
  assert_true(fiji_u.contains_point(r_ll_pt(0.0, 179.9)))
  assert_true(fiji_u.contains_point(r_ll_pt(0.0, -179.9)))
  assert_true(fiji_u.contains_point(r_ll_pt(9.0, 171.0)))
  assert_true(fiji_u.contains_point(r_ll_pt(-9.0, -171.0)))
  let fiji_int = coverer.cover_rect(fiji, interior=true)
  verify_covering_constraints(fiji_int, opts)
  assert_true(fiji_int.length() > 0)
  for i = 0; i < fiji_int.length(); i = i + 1 {
    assert_true(fiji.contains_cell(@moons2.S2Cell::from_id(fiji_int[i])))
  }

  // 2. North Pole cap
  let np = @moons2.S2Cap::from_center_meters(
    @moons2.S2Point::from_raw(0.0, 0.0, 1.0),
    1350000.0,
  )
  let np_ext = coverer.cover_cap(np)
  verify_covering_constraints(np_ext, opts)
  let np_u = @moons2.S2CellUnion::from_ids(np_ext)
  assert_true(np_u.contains_point(@moons2.S2Point::from_raw(0.0, 0.0, 1.0)))
  assert_true(np_u.contains_point(r_ll_pt(85.0, 0.0)))
  assert_true(np_u.contains_point(r_ll_pt(85.0, 120.0)))
  assert_true(np_u.contains_point(r_ll_pt(85.0, -120.0)))

  // 3. Ring Harbor polygon with hole
  let harbor = @moons2.S2Polygon::from_oriented_lat_lng_degrees([
    [(24.5, 118.0), (23.8, 129.5), (33.2, 132.0), (35.4, 121.0), (29.8, 117.2)],
    [(27.4, 122.2), (31.2, 122.8), (30.6, 127.6), (26.8, 126.8)],
  ]).unwrap()
  let harbor_ext = coverer.cover_polygon(harbor)
  verify_covering_constraints(harbor_ext, opts)
  let harbor_u = @moons2.S2CellUnion::from_ids(harbor_ext)
  assert_true(harbor_u.contains_point(r_ll_pt(25.5, 124.0)))
  assert_true(harbor_u.contains_point(r_ll_pt(33.5, 125.0)))
  // L6 cell centered inside the hole is strictly pruned by S2Polygon::may_intersect
  let hole_cell_l6 = @moons2.S2Cell::from_id(
    @moons2.S2CellId::from_point(r_ll_pt(29.0, 125.0)).parent(6),
  )
  assert_true(!harbor.may_intersect(hole_cell_l6))
  // With sufficient cell budget (max_cells = 64), coverer carves out the hole cleanly!
  let cov_fine = @moons2.S2RegionCoverer::new({
    min_level: 2,
    max_level: 12,
    level_mod: 1,
    max_cells: 64,
  }).unwrap()
  let harbor_fine_u = cov_fine.get_cell_union(harbor)
  assert_true(!harbor_fine_u.contains_point(r_ll_pt(29.0, 125.0)))
  assert_true(harbor_fine_u.contains_point(r_ll_pt(25.5, 124.0)))
  assert_true(harbor_fine_u.contains_point(r_ll_pt(33.5, 125.0)))
  let harbor_int = coverer.cover_polygon(harbor, interior=true)
  verify_covering_constraints(harbor_int, opts)
  assert_true(harbor_int.length() > 0)
  for i = 0; i < harbor_int.length(); i = i + 1 {
    assert_true(harbor.contains_cell(@moons2.S2Cell::from_id(harbor_int[i])))
  }

  // 4. Trans-Pacific great circle route corridor: Beijing -> San Francisco (240 km)
  let beijing = r_ll_pt(39.9042, 116.4074)
  let sf = r_ll_pt(37.7749, -122.4194)
  let route_cells = coverer.cover_polyline(
    [beijing, sf],
    @moons2.S1Angle::from_radians(240000.0 / @moons2.EARTH_RADIUS_METERS),
  )
  verify_covering_constraints(route_cells, opts)
  let route_u = @moons2.S2CellUnion::from_ids(route_cells)
  assert_true(route_u.contains_point(beijing))
  assert_true(route_u.contains_point(sf))
  // Midpoint along great circle (high-latitude North Pacific crossing ~180 deg)
  let mid = beijing.add(sf).normalize()
  assert_true(route_u.contains_point(mid))
  let q1 = beijing.add(mid).normalize()
  let q3 = mid.add(sf).normalize()
  assert_true(route_u.contains_point(q1))
  assert_true(route_u.contains_point(q3))

  // 5. Huge cap (r2 = 3.8, missing only a small patch around South Pole) covering
  let huge = @moons2.S2Cap::from_center_chord_angle(
    @moons2.S2Point::from_raw(0.0, 0.0, 1.0),
    @moons2.S1ChordAngle::from_length2(3.8),
  )
  let huge_int = coverer.cover_cap(huge, interior=true)
  verify_covering_constraints(huge_int, opts)
  assert_true(huge_int.length() > 0)
  for i = 0; i < huge_int.length(); i = i + 1 {
    let c = @moons2.S2Cell::from_id(huge_int[i])
    assert_true(huge.contains_cell(c))
    assert_true(!c.contains_point(@moons2.S2Point::from_raw(0.0, 0.0, -1.0)))
  }
  let huge_ext = coverer.cover_cap(huge)
  verify_covering_constraints(huge_ext, opts)
  let huge_ext_u = @moons2.S2CellUnion::from_ids(huge_ext)
  assert_true(
    huge_ext_u.contains_point(@moons2.S2Point::from_raw(0.0, 0.0, 1.0)),
  )
  assert_true(huge_ext_u.contains_point(r_ll_pt(0.0, 0.0)))
  assert_true(huge_ext_u.contains_point(r_ll_pt(-60.0, 45.0)))

  // 6. Polar lat-lng rect covering (Arctic [75, 90] x [-180, 180])
  let arctic = @moons2.S2LatLngRect::from_degrees(75.0, -180.0, 90.0, 180.0)
  let arctic_ext = coverer.cover_rect(arctic)
  verify_covering_constraints(arctic_ext, opts)
  let arctic_u = @moons2.S2CellUnion::from_ids(arctic_ext)
  assert_true(arctic_u.exact_area() >= arctic.area())
  assert_true(arctic_u.contains_point(@moons2.S2Point::from_raw(0.0, 0.0, 1.0)))
  assert_true(arctic_u.contains_point(r_ll_pt(80.0, 179.0)))
  assert_true(arctic_u.contains_point(r_ll_pt(80.0, -179.0)))
  let arctic_int = coverer.cover_rect(arctic, interior=true)
  verify_covering_constraints(arctic_int, opts)
  assert_true(arctic_int.length() > 0)
  for i = 0; i < arctic_int.length(); i = i + 1 {
    assert_true(arctic.contains_cell(@moons2.S2Cell::from_id(arctic_int[i])))
  }
}

// ============================================================================
// 7. GeoJSON & s2_api JSON Round-Trip Tests
// ============================================================================

///|
test "GeoJSON export and parser round-trips (Point, Loop, Polygon, Antimeridian Rect)" {
  // Cell & CellUnion GeoJSON
  let gplex_id = @moons2.S2CellId::from_token("808fbb").unwrap()
  let gplex_cell = @moons2.S2Cell::from_id(gplex_id)
  let cell_gj = @moons2.cell_to_geojson_feature(gplex_cell)
  let cell_parsed = @json.parse(cell_gj)
  match cell_parsed {
    Object(m) => {
      assert_eq(m.get("type"), Some(Json::string("Feature")))
      match m.get("properties") {
        Some(Object(p)) =>
          assert_eq(p.get("token"), Some(Json::string("808fbb")))
        _ => fail("expected properties object")
      }
    }
    _ => fail("expected Feature object")
  }
  let union = @moons2.S2CellUnion::from_tokens(["35f053", "808fbb"]).unwrap()
  let union_gj = @moons2.cell_union_to_geojson(union)
  match @json.parse(union_gj) {
    Object(m) => {
      assert_eq(m.get("type"), Some(Json::string("FeatureCollection")))
      match m.get("features") {
        Some(Array(fs)) => assert_eq(fs.length(), 2)
        _ => fail("expected features array")
      }
    }
    _ => fail("expected FeatureCollection")
  }

  // Antimeridian Fiji rect -> MultiPolygon -> parse_geojson_polygon round-trip!
  let fiji = @moons2.S2LatLngRect::from_degrees(-10.0, 170.0, 10.0, -170.0)
  let fiji_gj = @moons2.rect_to_geojson(fiji)
  match @json.parse(fiji_gj) {
    Object(m) =>
      match m.get("geometry") {
        Some(Object(g)) =>
          assert_eq(g.get("type"), Some(Json::string("MultiPolygon")))
        _ => fail("expected MultiPolygon geometry for antimeridian rect")
      }
    _ => fail("expected Feature")
  }
  let fiji_poly = @moons2.parse_geojson_polygon(fiji_gj).unwrap()
  assert_eq(fiji_poly.num_loops(), 2)
  assert_true(fiji_poly.contains_point(r_ll_pt(0.0, 175.0)))
  assert_true(fiji_poly.contains_point(r_ll_pt(0.0, -175.0)))
  assert_true(!fiji_poly.contains_point(r_ll_pt(0.0, 0.0)))

  // Cap & Loop GeoJSON round-trip
  let cap = @moons2.S2Cap::from_center_meters(
    r_ll_pt(39.9042, 116.4074),
    80000.0,
  )
  let cap_gj = @moons2.cap_to_geojson(cap, segments=32)
  let cap_loop = @moons2.parse_geojson_loop(cap_gj).unwrap()
  assert_true(cap_loop.contains_point(r_ll_pt(39.9042, 116.4074)))
  r_assert_rel_close(cap_loop.area(), cap.area(), 0.02)

  let sq_loop = @moons2.S2Loop::from_lat_lng_degrees([
    (10.0, 20.0),
    (10.0, 30.0),
    (20.0, 30.0),
    (20.0, 20.0),
  ]).unwrap()
  let sq_gj = @moons2.loop_to_geojson(sq_loop)
  let sq_rt = @moons2.parse_geojson_loop(sq_gj).unwrap()
  r_assert_rel_close(sq_rt.area(), sq_loop.area(), 1.0e-12)

  // Polygon with hole GeoJSON export -> parse round-trip!
  let harbor = @moons2.S2Polygon::from_oriented_lat_lng_degrees([
    [(24.5, 118.0), (23.8, 129.5), (33.2, 132.0), (35.4, 121.0), (29.8, 117.2)],
    [(27.4, 122.2), (31.2, 122.8), (30.6, 127.6), (26.8, 126.8)],
  ]).unwrap()
  let harbor_gj = @moons2.polygon_to_geojson(harbor)
  let harbor_rt = @moons2.parse_geojson_polygon(harbor_gj).unwrap()
  assert_eq(harbor_rt.num_loops(), 2)
  r_assert_rel_close(harbor_rt.area(), harbor.area(), 1.0e-12)
  assert_true(!harbor_rt.contains_point(r_ll_pt(29.0, 125.0)))
  assert_true(harbor_rt.contains_point(r_ll_pt(25.5, 124.0)))

  // GeoJSON Point parsing
  let pt_gj = "{\"type\":\"Point\",\"coordinates\":[-122.0840575,37.4219999]}"
  let parsed_pt = @moons2.parse_geojson_point(pt_gj).unwrap()
  assert_true(parsed_pt.approx_equals(r_ll_pt(37.4219999, -122.0840575)))
}

///|
test "s2_api: api_inspect_point and api_cover_query across all 4 modes" {
  // 1. Inspect Googleplex at L10
  let inspect_raw = @moons2.api_inspect_point(37.4219999, -122.0840575, 10)
  match @json.parse(inspect_raw) {
    Object(m) => {
      assert_eq(m.get("ok"), Some(Json::boolean(true)))
      assert_eq(m.get("token"), Some(Json::string("808fbb")))
      assert_eq(m.get("id_hex"), Some(Json::string("808fbb0000000000")))
      assert_eq(m.get("face"), Some(Json::number(4.0)))
      assert_eq(m.get("level"), Some(Json::number(10.0)))
      match m.get("binary") {
        Some(String(b)) => assert_eq(b.length(), 64)
        _ => fail("expected 64-bit binary string")
      }
      match m.get("bits") {
        Some(Object(bits)) => {
          assert_eq(bits.get("face"), Some(Json::string("100")))
          assert_eq(bits.get("sentinel"), Some(Json::string("1")))
          match bits.get("hilbert") {
            Some(String(h)) => assert_eq(h.length(), 20)
            _ => fail("expected 20-bit hilbert string")
          }
          match bits.get("trailing_zeros") {
            Some(String(tz)) => assert_eq(tz.length(), 40)
            _ => fail("expected 40 trailing zeros")
          }
        }
        _ => fail("expected bits breakdown")
      }
      match m.get("edge_neighbors") {
        Some(Array(en)) => assert_eq(en.length(), 4)
        _ => fail("expected 4 edge neighbors")
      }
      match m.get("all_neighbors") {
        Some(Array(an)) => assert_eq(an.length(), 8)
        _ => fail("expected 8 all_neighbors")
      }
      match m.get("vertices") {
        Some(Array(vs)) => assert_eq(vs.length(), 4)
        _ => fail("expected 4 vertices")
      }
    }
    _ => fail("expected inspect object")
  }
  // Cube corner cell "000001" has 7 unique all_neighbors!
  let corner_ll = @moons2.S2CellId::from_token("000001").unwrap().to_lat_lng()
  let corner_inspect = @moons2.api_inspect_point(
    corner_ll.lat_degrees(),
    corner_ll.lng_degrees(),
    10,
  )
  match @json.parse(corner_inspect) {
    Object(m) => {
      assert_eq(m.get("token"), Some(Json::string("000001")))
      match m.get("all_neighbors") {
        Some(Array(an)) => assert_eq(an.length(), 7)
        _ => fail("expected 7 cube-corner all_neighbors")
      }
    }
    _ => fail("expected corner inspect object")
  }

  // 2. api_cover_query: cap mode (Googleplex 10km)
  let cap_req = "{\"mode\":\"cap\",\"lat\":37.4219999,\"lng\":-122.0840575,\"radius_km\":10,\"min_level\":8,\"max_level\":16,\"max_cells\":16,\"interior\":false}"
  match @json.parse(@moons2.api_cover_query(cap_req)) {
    Object(m) => {
      assert_eq(m.get("ok"), Some(Json::boolean(true)))
      assert_eq(m.get("containment_verified"), Some(Json::boolean(true)))
      match m.get("cells") {
        Some(Array(cs)) => assert_true(cs.length() > 0 && cs.length() <= 16)
        _ => fail("expected cells array")
      }
      match m.get("hilbert_path") {
        Some(Array(hp)) => assert_true(hp.length() > 0)
        _ => fail("expected hilbert_path")
      }
      match m.get("cover_ratio") {
        Some(Number(r, ..)) => assert_true(r >= 1.0)
        _ => fail("expected cover_ratio >= 1.0 for exterior cap covering")
      }
      match m.get("geojson") {
        Some(Object(gj)) =>
          assert_eq(gj.get("type"), Some(Json::string("FeatureCollection")))
        _ => fail("expected embedded geojson FeatureCollection")
      }
    }
    _ => fail("expected cap response")
  }

  // 3. api_cover_query: rect mode (Fiji antimeridian)
  let rect_req = "{\"mode\":\"rect\",\"sw_lat\":-10,\"sw_lng\":170,\"ne_lat\":10,\"ne_lng\":-170,\"min_level\":3,\"max_level\":10,\"max_cells\":16}"
  match @json.parse(@moons2.api_cover_query(rect_req)) {
    Object(m) => {
      assert_eq(m.get("ok"), Some(Json::boolean(true)))
      assert_eq(m.get("containment_verified"), Some(Json::boolean(true)))
      match m.get("cells") {
        Some(Array(cs)) => assert_true(cs.length() > 0 && cs.length() <= 16)
        _ => fail("expected rect cells")
      }
    }
    _ => fail("expected rect response")
  }

  // 4. api_cover_query: polygon mode (Ring Harbor with hole, both exterior and interior)
  let poly_req = "{\"mode\":\"polygon\",\"rings\":[[[24.5,118.0],[23.8,129.5],[33.2,132.0],[35.4,121.0],[29.8,117.2]],[[27.4,122.2],[31.2,122.8],[30.6,127.6],[26.8,126.8]]],\"min_level\":4,\"max_level\":12,\"max_cells\":24,\"interior\":false}"
  match @json.parse(@moons2.api_cover_query(poly_req)) {
    Object(m) => {
      assert_eq(m.get("ok"), Some(Json::boolean(true)))
      assert_eq(m.get("containment_verified"), Some(Json::boolean(true)))
    }
    _ => fail("expected polygon response")
  }
  let poly_int_req = "{\"mode\":\"polygon\",\"rings\":[[[24.5,118.0],[23.8,129.5],[33.2,132.0],[35.4,121.0],[29.8,117.2]],[[27.4,122.2],[31.2,122.8],[30.6,127.6],[26.8,126.8]]],\"min_level\":4,\"max_level\":12,\"max_cells\":16,\"interior\":true}"
  match @json.parse(@moons2.api_cover_query(poly_int_req)) {
    Object(m) => {
      assert_eq(m.get("ok"), Some(Json::boolean(true)))
      assert_eq(m.get("containment_verified"), Some(Json::boolean(true)))
    }
    _ => fail("expected interior polygon response")
  }

  // 5. api_cover_query: route mode (Beijing -> SF trans-Pacific corridor)
  let route_req = "{\"mode\":\"route\",\"a_lat\":39.9042,\"a_lng\":116.4074,\"b_lat\":37.7749,\"b_lng\":-122.4194,\"corridor_km\":240,\"min_level\":3,\"max_level\":10,\"max_cells\":24}"
  match @json.parse(@moons2.api_cover_query(route_req)) {
    Object(m) => {
      assert_eq(m.get("ok"), Some(Json::boolean(true)))
      assert_eq(m.get("containment_verified"), Some(Json::boolean(true)))
      match m.get("cells") {
        Some(Array(cs)) => assert_true(cs.length() > 0 && cs.length() <= 24)
        _ => fail("expected route cells")
      }
    }
    _ => fail("expected route response")
  }

  // 6. Error handling
  match @json.parse(@moons2.api_cover_query("not json")) {
    Object(m) => assert_eq(m.get("ok"), Some(Json::boolean(false)))
    _ => fail("expected error response")
  }
  match @json.parse(@moons2.api_inspect_point(95.0, 0.0, 10)) {
    Object(m) => assert_eq(m.get("ok"), Some(Json::boolean(false)))
    _ => fail("expected error response for invalid lat")
  }
}
