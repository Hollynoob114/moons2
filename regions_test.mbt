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
  // Complement involution (angular tolerance accounts for 4 - r2 rounding on tiny caps)
  let comp = cap.complement()
  r_assert_close(cap.area() + comp.area(), 4.0 * @math.PI, 1.0e-12)
  assert_true(comp.complement().approx_equals(cap, max_error=1.0e-12))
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
  // S2Loop::from_cell exact area & conservative boundary-contact semantics (B2/T1)
  let gplex_cell = @moons2.S2Cell::from_id(
    @moons2.S2CellId::from_token("808fbb").unwrap(),
  )
  let cell_loop = @moons2.S2Loop::from_cell(gplex_cell)
  r_assert_rel_close(cell_loop.area(), gplex_cell.exact_area(), 1.0e-12)
  // Coincident cell boundary must conservatively return false for contains_cell and true for may_intersect (B2)
  assert_true(!cell_loop.contains_cell(gplex_cell))
  assert_true(cell_loop.may_intersect(gplex_cell))
  assert_true(cell_loop.contains_point(gplex_cell.get_center()))
  // Strictly interior descendant cell away from boundary IS certified contained!
  let inner_desc = @moons2.S2Cell::from_id(
    @moons2.S2CellId::from_point(gplex_cell.get_center()).parent(14),
  )
  assert_true(cell_loop.contains_cell(inner_desc))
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
  // Lone CW ring represents valid complement polygon > 2*pi per Google S2 InitOriented (B14/T1)
  let comp_poly = @moons2.S2Polygon::from_oriented_rings([hole_cw_pts]).unwrap()
  r_assert_rel_close(
    comp_poly.area(),
    4.0 * @math.PI - hole_ccw.area(),
    1.0e-12,
  )
  assert_true(!comp_poly.contains_point(p_island))
  assert_true(comp_poly.contains_point(p_out))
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
  // Seam dissolver stitches antimeridian split cleanly with zero gap at +/-180 (T5)
  assert_true(fiji_poly.contains_point(r_ll_pt(0.0, 175.0)))
  assert_true(fiji_poly.contains_point(r_ll_pt(0.0, 179.999)))
  assert_true(fiji_poly.contains_point(r_ll_pt(0.0, 180.0)))
  assert_true(fiji_poly.contains_point(r_ll_pt(0.0, -179.999)))
  assert_true(fiji_poly.contains_point(r_ll_pt(0.0, -175.0)))
  assert_true(!fiji_poly.contains_point(r_ll_pt(0.0, 0.0)))
  r_assert_rel_close(fiji_poly.area(), fiji.area(), 1.0e-3)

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
  r_assert_rel_close(sq_rt.area(), sq_loop.area(), 1.0e-3)

  // Polygon with hole GeoJSON export -> parse round-trip!
  let harbor = @moons2.S2Polygon::from_oriented_lat_lng_degrees([
    [(24.5, 118.0), (23.8, 129.5), (33.2, 132.0), (35.4, 121.0), (29.8, 117.2)],
    [(27.4, 122.2), (31.2, 122.8), (30.6, 127.6), (26.8, 126.8)],
  ]).unwrap()
  let harbor_gj = @moons2.polygon_to_geojson(harbor)
  let harbor_rt = @moons2.parse_geojson_polygon(harbor_gj).unwrap()
  assert_eq(harbor_rt.num_loops(), 2)
  r_assert_rel_close(harbor_rt.area(), harbor.area(), 1.0e-3)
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

// ============================================================================
// 8. Spherical region, covering, GeoJSON, and API regressions (B1..B25, M1..M14, T1..T8)
// ============================================================================

///|
/// Independent planar Cartesian GeoJSON reader helper (T5) verifying ring
/// closure, signed planar area, and point containment directly on exported GeoJSON.
fn geojson_ring_signed_area(ring : Array[Json]) -> Double raise {
  assert_true(ring.length() >= 4)
  // Verify exact RFC 7946 closure (first == last).
  assert_eq(ring[0], ring[ring.length() - 1])
  let n = ring.length() - 1
  let mut sum = 0.0
  for i = 0; i < n; i = i + 1 {
    let (x1, y1) = match ring[i] {
      Array([Number(x, ..), Number(y, ..)]) => (x, y)
      _ => fail("expected [lng, lat] coord")
    }
    let (x2, y2) = match ring[(i + 1) % n] {
      Array([Number(x, ..), Number(y, ..)]) => (x, y)
      _ => fail("expected [lng, lat] coord")
    }
    assert_true(x1 >= -180.0 - 1.0e-9 && x1 <= 180.0 + 1.0e-9)
    assert_true(y1 >= -90.0 - 1.0e-9 && y1 <= 90.0 + 1.0e-9)
    sum = sum + (x1 * y2 - x2 * y1)
  }
  0.5 * sum
}

///|
fn geojson_ring_contains_2d(
  ring : Array[Json],
  px : Double,
  py : Double,
) -> Bool raise {
  let n = ring.length() - 1
  let mut inside = false
  for i = 0; i < n; i = i + 1 {
    let (x1, y1) = match ring[i] {
      Array([Number(x, ..), Number(y, ..)]) => (x, y)
      _ => fail("expected coord")
    }
    let (x2, y2) = match ring[(i + 1) % n] {
      Array([Number(x, ..), Number(y, ..)]) => (x, y)
      _ => fail("expected coord")
    }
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
fn geojson_geom_contains_2d(
  geom : Json,
  px : Double,
  py : Double,
) -> Bool raise {
  match geom {
    Object(g) =>
      match (g.get("type"), g.get("coordinates")) {
        (Some(String("Polygon")), Some(Array(rings))) => {
          if rings.length() == 0 {
            return false
          }
          let ext = match rings[0] {
            Array(r) => r
            _ => fail("expected ring")
          }
          assert_true(geojson_ring_signed_area(ext) > 0.0)
          if !geojson_ring_contains_2d(ext, px, py) {
            return false
          }
          for h = 1; h < rings.length(); h = h + 1 {
            let hole = match rings[h] {
              Array(r) => r
              _ => fail("expected hole ring")
            }
            assert_true(geojson_ring_signed_area(hole) < 0.0)
            if geojson_ring_contains_2d(hole, px, py) {
              return false
            }
          }
          true
        }
        (Some(String("MultiPolygon")), Some(Array(polys))) => {
          for p = 0; p < polys.length(); p = p + 1 {
            let sub : Map[String, Json] = Map([])
            sub["type"] = Json::string("Polygon")
            sub["coordinates"] = polys[p]
            if geojson_geom_contains_2d(Json::object(sub), px, py) {
              return true
            }
          }
          false
        }
        _ => false
      }
    _ => false
  }
}

///|
test "Regression B3, B4, B5, B6, M1, M2, T8: S2Cap numerical and checked edge cases" {
  let x = @moons2.S2Point::from_raw(1.0, 0.0, 0.0)
  let neg_x = @moons2.S2Point::from_raw(-1.0, 0.0, 0.0)
  // B3: two 120-deg caps at +X and -X MUST have interior_intersects_cap == true!
  let c120_pos = @moons2.S2Cap::from_center_angle(
    x,
    @moons2.S1Angle::from_degrees(120.0),
  )
  let c120_neg = @moons2.S2Cap::from_center_angle(
    neg_x,
    @moons2.S1Angle::from_degrees(120.0),
  )
  assert_true(c120_pos.interior_intersects_cap(c120_neg))
  // Ordinary nonempty cap vs antipodal full cap
  let small_pos = @moons2.S2Cap::from_center_angle(
    x,
    @moons2.S1Angle::from_degrees(10.0),
  )
  let full_neg = @moons2.S2Cap::from_center_angle(
    neg_x,
    @moons2.S1Angle::from_degrees(180.0),
  )
  assert_true(small_pos.interior_intersects_cap(full_neg))
  // Strictness preserved when radius sum == pi (two antipodal 90-deg hemispheres)
  let h90_pos = @moons2.S2Cap::from_center_chord_angle(
    x,
    @moons2.S1ChordAngle::right(),
  )
  let h90_neg = @moons2.S2Cap::from_center_chord_angle(
    neg_x,
    @moons2.S1ChordAngle::right(),
  )
  assert_true(!h90_pos.interior_intersects_cap(h90_neg))

  // B4: near-antipodal union (1,0,0) and normalize((-1, 1e-9, 0)) MUST contain both!
  let near_anti = @moons2.S2Point::new(-1.0, 1.0e-9, 0.0).unwrap()
  let u_near = @moons2.S2Cap::from_point(x).union(
    @moons2.S2Cap::from_point(near_anti),
  )
  assert_true(u_near.contains_point(x))
  assert_true(u_near.contains_point(near_anti))

  // B5: add_cap upward error bound on equator A=0, B=1, C=3 deg
  let pt_a = r_ll_pt(0.0, 0.0)
  let pt_b = r_ll_pt(0.0, 1.0)
  let pt_c = r_ll_pt(0.0, 3.0)
  let cap_bc = @moons2.S2Cap::from_point(pt_b).add_point(pt_c)
  let cap_abc = @moons2.S2Cap::from_point(pt_a).add_cap(cap_bc)
  assert_true(cap_abc.contains_point(pt_a))
  assert_true(cap_abc.contains_point(pt_b))
  assert_true(cap_abc.contains_point(pt_c))

  // B6: near-pole cap get_rect_bound uses direct hypot(x,y) without cos(atan2) precision loss
  let near_pole = @moons2.S2Point::new(1.0e-10, 0.0, 1.0).unwrap()
  let tiny_pole_cap = @moons2.S2Cap::from_center_angle(
    near_pole,
    @moons2.S1Angle::from_radians(5.0e-11),
  )
  let b6_rect = tiny_pole_cap.get_rect_bound()
  assert_true(b6_rect.lng.contains_point(@math.PI / 6.0 - 1.0e-8))
  assert_true(!b6_rect.lng.is_full())

  // T8: tiny equatorial cap (r=1e-20 at lng=1 rad) must NOT promote to full longitude
  let eq_pt = @moons2.S2LatLng::from_radians(0.0, 1.0).to_point()
  let t8_cap = @moons2.S2Cap::from_center_angle(
    eq_pt,
    @moons2.S1Angle::from_radians(1.0e-20),
  )
  let t8_rect = t8_cap.get_rect_bound()
  assert_true(!t8_rect.lng.is_full())
  assert_true(t8_rect.lng.length() < 1.0e-12)
  assert_true(t8_rect.contains_point(eq_pt))

  // M1: checked cap constructors reject NaN / zero centers and NaN radii
  assert_eq(
    @moons2.S2Cap::from_point_checked(
      @moons2.S2Point::from_raw(@double.not_a_number, 0.0, 0.0),
    ),
    Err(@moons2.NonFiniteValue),
  )
  assert_eq(
    @moons2.S2Cap::from_point_checked(@moons2.S2Point::from_raw(0.0, 0.0, 0.0)),
    Err(@moons2.ZeroVector),
  )
  assert_eq(
    @moons2.S2Cap::from_center_chord_angle_checked(x, @moons2.S1ChordAngle::{
      length2: @double.not_a_number,
    }),
    Err(@moons2.NonFiniteValue),
  )
  assert_true(
    @moons2.S2Cap::from_center_chord_angle(x, @moons2.S1ChordAngle::{
      length2: @double.not_a_number,
    }).is_empty(),
  )
  assert_eq(
    @moons2.S2Cap::from_center_angle_checked(
      x,
      @moons2.S1Angle::from_radians(@double.not_a_number),
    ),
    Err(@moons2.NonFiniteValue),
  )

  // M2: approx_equals compares angular radii faithfully (0 vs 1e-8 rad fails at 1e-14 tol!)
  let c0 = @moons2.S2Cap::from_point(x)
  let c1e8 = @moons2.S2Cap::from_center_angle(
    x,
    @moons2.S1Angle::from_radians(1.0e-8),
  )
  assert_true(!c0.approx_equals(c1e8, max_error=1.0e-14))
  assert_true(c0.approx_equals(c1e8, max_error=1.0e-7))
}

///|
test "Regression B7, B8, B9: S2LatLngRect pole cap bound, negative shrink, polar area/centroid" {
  // B7: north-pole cap bound for [80, 90] x full MUST contain (80, 0) and (80, 137)
  let arctic80 = @moons2.S2LatLngRect::from_degrees(80.0, -180.0, 90.0, 180.0)
  let pole_cap = arctic80.get_cap_bound()
  assert_true(pole_cap.contains_point(r_ll_pt(80.0, 0.0)))
  assert_true(pole_cap.contains_point(r_ll_pt(80.0, 137.0)))
  assert_true(pole_cap.contains_point(r_ll_pt(90.0, 0.0)))

  // B8: negative expanded_by_distance preserves interior poles & wide (>180 deg) rects
  let full_shrunk = @moons2.S2LatLngRect::full().expanded_by_distance(
    @moons2.S1Angle::from_degrees(-1.0),
  )
  assert_true(full_shrunk.is_full())
  let arctic_shrunk = arctic80.expanded_by_distance(
    @moons2.S1Angle::from_degrees(-1.0),
  )
  assert_true(arctic_shrunk.lng.is_full())
  r_assert_close(arctic_shrunk.lat_lo().degrees(), 81.0, 1.0e-12)
  r_assert_close(arctic_shrunk.lat_hi().degrees(), 90.0, 1.0e-12)
  let wide = @moons2.S2LatLngRect::from_degrees(-90.0, -150.0, 90.0, 150.0)
  let wide_shrunk = wide.expanded_by_distance(
    @moons2.S1Angle::from_degrees(-60.0),
  )
  assert_true(!wide_shrunk.is_empty())
  r_assert_close(wide_shrunk.lat_lo().degrees(), -30.0, 1.0e-12)
  r_assert_close(wide_shrunk.lat_hi().degrees(), 30.0, 1.0e-12)
  r_assert_close(wide_shrunk.lng_lo().degrees(), -60.0, 1.0e-12)
  r_assert_close(wide_shrunk.lng_hi().degrees(), 60.0, 1.0e-12)

  // B9: narrow polar band [pi/2 - 1e-9, pi/2] x full has exact non-zero area & centroid z!
  let half_pi = @math.PI / 2.0
  let polar_sliver = @moons2.S2LatLngRect::new(
    @moons2.R1Interval::new(half_pi - 1.0e-9, half_pi),
    @moons2.S1Interval::full(),
  )
  r_assert_rel_close(polar_sliver.area(), @math.PI * 1.0e-18, 1.0e-6)
  let pc = polar_sliver.centroid()
  assert_true(pc.z > 0.0)
  r_assert_rel_close(pc.z, @math.PI * 1.0e-18, 1.0e-6)
}

///|
test "Regression B2, B10, B11, B12, M3, T3: S2Loop exactness, poles, thin area, true centroid" {
  let x = @moons2.S2Point::from_raw(1.0, 0.0, 0.0)
  let y = @moons2.S2Point::from_raw(0.0, 1.0, 0.0)
  let z = @moons2.S2Point::from_raw(0.0, 0.0, 1.0)

  // B2: face 0 & face 1 loops must NOT certify contains_cell on their own closed cells
  let face0 = @moons2.S2Cell::from_face(0)
  let face1 = @moons2.S2Cell::from_face(1)
  let loop_f0 = @moons2.S2Loop::from_cell(face0)
  let loop_f1 = @moons2.S2Loop::from_cell(face1)
  assert_true(!loop_f0.contains_cell(face0))
  assert_true(!loop_f1.contains_cell(face1))
  assert_true(loop_f0.may_intersect(face0))
  assert_true(loop_f0.may_intersect(face1))
  // Strictly interior cell inside face 0 IS certified contained!
  let inner_f0 = @moons2.S2Cell::from_id(
    @moons2.S2CellId::from_point(x).parent(4),
  )
  assert_true(loop_f0.contains_cell(inner_f0))

  // B10: opposite-meridian edge a=normalize((1e-9,0,1)), b=normalize((-2e-9,0,-1)) traverses North Pole!
  let a10 = @moons2.S2Point::new(1.0e-9, 0.0, 1.0).unwrap()
  let b10 = @moons2.S2Point::new(-2.0e-9, 0.0, -1.0).unwrap()
  let c10 = @moons2.S2Point::from_raw(0.0, 1.0, 0.0)
  let loop10 = @moons2.S2Loop::from_points([a10, b10, c10]).unwrap()
  let b10_rect = loop10.get_rect_bound()
  r_assert_close(b10_rect.lat_hi().radians, @math.PI / 2.0, 1.0e-12)

  // B11: thin 160-deg CCW geodesic quad (lat 0 to 1e-20 rad) has exact area 2*tan(80 deg)*1e-20 ~ 1.134256e-19!
  let lng160 = 160.0 * @math.PI / 180.0
  let thin_quad = @moons2.S2Loop::from_points([
    @moons2.S2LatLng::from_radians(0.0, 0.0).to_point(),
    @moons2.S2LatLng::from_radians(0.0, lng160).to_point(),
    @moons2.S2LatLng::from_radians(1.0e-20, lng160).to_point(),
    @moons2.S2LatLng::from_radians(1.0e-20, 0.0).to_point(),
  ]).unwrap()
  let thin_area = thin_quad.area()
  let expected_thin_area = 2.0 * @math.tan(80.0 * @math.PI / 180.0) * 1.0e-20
  assert_true(thin_area > 0.0)
  r_assert_rel_close(thin_area, expected_thin_area, 1.0e-12)

  // B12: integrated spherical TrueCentroid has norm strictly < area on small triangle
  let small_tri = @moons2.S2Loop::from_lat_lng_degrees([
    (0.0, 0.0),
    (0.0, 0.5),
    (0.5, 0.0),
  ]).unwrap()
  let tri_area = small_tri.area()
  let tri_cent = small_tri.centroid()
  assert_true(tri_cent.norm() < tri_area)
  r_assert_rel_close(tri_cent.norm(), 3.8077499665629606e-05, 1.0e-10)

  // M3: near-antipodal and thin non-coplanar triangles are VALID (not falsely rejected)
  let near_anti_pt = @moons2.S2Point::new(-1.0, 5.0e-15, 0.0).unwrap()
  match @moons2.S2Loop::from_points([x, near_anti_pt, z]) {
    Ok(_) => ()
    Err(_) => fail("expected near-antipodal triangle to be valid")
  }
  let thin_tri_pt = @moons2.S2Point::new(1.0, 0.0, 5.0e-16).unwrap()
  match @moons2.S2Loop::from_points([x, y, thin_tri_pt]) {
    Ok(_) => ()
    Err(_) => fail("expected thin non-coplanar triangle to be valid")
  }

  // T3: vertex 1 == S2Point::origin(), cyclic rotation invariance, and nonadjacent duplicate check
  let orig = @moons2.S2Point::origin()
  let rot0 = @moons2.S2Loop::from_points([x, orig, y]).unwrap()
  let rot1 = @moons2.S2Loop::from_points([orig, y, x]).unwrap()
  let rot2 = @moons2.S2Loop::from_points([y, x, orig]).unwrap()
  let probes = [
    orig,
    x,
    y,
    z,
    z.neg(),
    @moons2.S2Point::new(1.0, 1.0, 1.0).unwrap(),
    @moons2.S2Point::new(-1.0, -1.0, -1.0).unwrap(),
  ]
  for i = 0; i < probes.length(); i = i + 1 {
    let p = probes[i]
    assert_eq(rot0.contains_point(p), rot1.contains_point(p))
    assert_eq(rot0.contains_point(p), rot2.contains_point(p))
    assert_eq(rot0.invert().contains_point(p), !rot0.contains_point(p))
  }
  // Figure-eight nonadjacent duplicate vertex check
  let p1 = r_ll_pt(0.0, 0.0)
  let p2 = r_ll_pt(0.0, 10.0)
  let p3 = r_ll_pt(10.0, 5.0)
  let p4 = r_ll_pt(-10.0, 5.0)
  let p5 = r_ll_pt(0.0, -10.0)
  assert_eq(
    @moons2.S2Loop::from_points([p1, p2, p3, p1, p4, p5]),
    Err(@moons2.DuplicateVertex(3)),
  )
}

///|
test "Regression B2, B13, B14, M13, M14, T2: S2Polygon validity, DFS preorder, snapshot, depth-3" {
  let x = @moons2.S2Point::from_raw(1.0, 0.0, 0.0)
  let y = @moons2.S2Point::from_raw(0.0, 1.0, 0.0)
  let z = @moons2.S2Point::from_raw(0.0, 0.0, 1.0)

  // B13: reject adjacent face loops sharing an edge, [L, L.invert()], and [full(), L]
  let f0 = @moons2.S2Loop::from_cell(@moons2.S2Cell::from_face(0))
  let f1 = @moons2.S2Loop::from_cell(@moons2.S2Cell::from_face(1))
  assert_eq(
    @moons2.S2Polygon::from_loops([f0, f1]),
    Err(@moons2.InvalidLoopNesting),
  )
  let oct = @moons2.S2Loop::from_points([x, y, z]).unwrap()
  assert_eq(
    @moons2.S2Polygon::from_loops([oct, oct.invert()]),
    Err(@moons2.InvalidLoopNesting),
  )
  assert_eq(
    @moons2.S2Polygon::from_loops([@moons2.S2Loop::full(), oct]),
    Err(@moons2.InvalidLoopNesting),
  )
  // Full loop alone IS valid!
  let full_poly = @moons2.S2Polygon::from_loops([@moons2.S2Loop::full()]).unwrap()
  assert_true(full_poly.is_full())
  r_assert_close(full_poly.area(), 4.0 * @math.PI, 1.0e-13)

  // B14: reversed octant as sole oriented S2 ring -> valid complement polygon area 7*pi/2
  let rev_oct = @moons2.S2Polygon::from_oriented_rings([[x, z, y]]).unwrap()
  r_assert_close(rev_oct.area(), 3.5 * @math.PI, 1.0e-12)
  let in_oct = @moons2.S2Point::new(1.0, 1.0, 1.0).unwrap()
  let out_oct = @moons2.S2Point::new(-1.0, -1.0, -1.0).unwrap()
  assert_true(!rev_oct.contains_point(in_oct))
  assert_true(rev_oct.contains_point(out_oct))
  // B14b: two disjoint CW holes -> multi-hole sphere complement area 4*pi - h1 - h2
  let cw_h1 = [x, z, y]
  let cw_h2 = [x.neg(), y.neg(), z.neg()]
  let two_hole_comp = @moons2.S2Polygon::from_oriented_rings([cw_h1, cw_h2]).unwrap()
  r_assert_close(two_hole_comp.area(), 3.0 * @math.PI, 1.0e-12)
  assert_true(!two_hole_comp.contains_point(in_oct))
  assert_true(!two_hole_comp.contains_point(out_oct))
  assert_true(
    two_hole_comp.contains_point(@moons2.S2Point::new(1.0, -1.0, 1.0).unwrap()),
  )

  // B2: shell with cell-shaped hole MUST NOT prune coincident hole cell!
  let big_shell = @moons2.S2Loop::from_lat_lng_degrees([
    (36.0, -124.0),
    (36.0, -120.0),
    (39.0, -120.0),
    (39.0, -124.0),
  ]).unwrap()
  let hole_cell = @moons2.S2Cell::from_id(
    @moons2.S2CellId::from_token("808fbb").unwrap(),
  )
  let hole_loop = @moons2.S2Loop::from_cell(hole_cell)
  let poly_cell_hole = @moons2.S2Polygon::from_loops([big_shell, hole_loop]).unwrap()
  assert_true(poly_cell_hole.may_intersect(hole_cell))
  assert_true(!poly_cell_hole.contains_cell(hole_cell))

  // M13: DFS preorder keeps subtrees contiguous ([A, B, H] -> [A, H, B])
  let shell_a = @moons2.S2Loop::from_lat_lng_degrees([
    (0.0, 0.0),
    (0.0, 20.0),
    (20.0, 20.0),
    (20.0, 0.0),
  ]).unwrap()
  let shell_b = @moons2.S2Loop::from_lat_lng_degrees([
    (0.0, 40.0),
    (0.0, 60.0),
    (20.0, 60.0),
    (20.0, 40.0),
  ]).unwrap()
  let hole_a = @moons2.S2Loop::from_lat_lng_degrees([
    (5.0, 5.0),
    (5.0, 15.0),
    (15.0, 15.0),
    (15.0, 5.0),
  ]).unwrap()
  let dfs_poly = @moons2.S2Polygon::from_loops([shell_a, shell_b, hole_a]).unwrap()
  assert_eq(dfs_poly.num_loops(), 3)
  assert_eq(dfs_poly.loops[0].depth, 0)
  assert_eq(dfs_poly.loops[0].parent_index, None)
  assert_eq(dfs_poly.loops[1].depth, 1)
  assert_eq(dfs_poly.loops[1].parent_index, Some(0))
  assert_eq(dfs_poly.loops[2].depth, 0)
  assert_eq(dfs_poly.loops[2].parent_index, None)

  // M14: snapshot isolates polygon from post-construction mutation of source S2Loop.vertices
  let src_loop = @moons2.S2Loop::from_points([x, y, z]).unwrap()
  let snap_poly = @moons2.S2Polygon::from_loop(src_loop)
  src_loop.vertices[0] = z.neg()
  assert_eq(snap_poly.loops[0].ring.vertex(0), x)
  assert_true(snap_poly.contains_point(in_oct))

  // T2: 4-level concentric nesting (depth 0 shell -> depth 1 hole -> depth 2 island -> depth 3 lake)
  let c = r_ll_pt(20.0, 20.0)
  let d0 = @moons2.S2Loop::from_points(
    make_cap_polygon_points(c, 16.0 * @math.PI / 180.0, 16),
  ).unwrap()
  let d1 = @moons2.S2Loop::from_points(
    make_cap_polygon_points(c, 10.0 * @math.PI / 180.0, 16),
  ).unwrap()
  let d2 = @moons2.S2Loop::from_points(
    make_cap_polygon_points(c, 5.0 * @math.PI / 180.0, 16),
  ).unwrap()
  let d3 = @moons2.S2Loop::from_points(
    make_cap_polygon_points(c, 1.5 * @math.PI / 180.0, 16),
  ).unwrap()
  let deep = @moons2.S2Polygon::from_loops([d3, d1, d2, d0]).unwrap()
  assert_eq(deep.num_loops(), 4)
  assert_eq(deep.loops[0].depth, 0)
  assert_eq(deep.loops[1].depth, 1)
  assert_eq(deep.loops[2].depth, 2)
  assert_eq(deep.loops[3].depth, 3)
  assert_true(!deep.contains_point(r_ll_pt(20.0, 20.0))) // inside depth-3 lake
  assert_true(deep.contains_point(r_ll_pt(23.0, 20.0))) // inside depth-2 island
  assert_true(!deep.contains_point(r_ll_pt(27.5, 20.0))) // inside depth-1 hole
  assert_true(deep.contains_point(r_ll_pt(33.0, 20.0))) // inside depth-0 shell
  let cell_in_d3 = @moons2.S2Cell::from_id(
    @moons2.S2CellId::from_point(r_ll_pt(20.0, 20.0)).parent(10),
  )
  assert_true(!deep.may_intersect(cell_in_d3))
  assert_true(!deep.contains_cell(cell_in_d3))
  // Cell enclosing the entire depth-3 lake (larger than 1.5 deg) must FAIL contains_cell!
  let cell_enclosing_d3 = @moons2.S2Cell::from_id(
    @moons2.S2CellId::from_point(r_ll_pt(20.0, 20.0)).parent(4),
  )
  assert_true(!deep.contains_cell(cell_enclosing_d3))
  assert_true(deep.may_intersect(cell_enclosing_d3))
}

///|
test "Regression B1, B15, B16, B17, B18, M4, M5, T4, T6: CellUnion, Coverer, Budgets" {
  // B1: non-convex equatorial corridor [-60, +60] buffered by 40 deg MUST NOT contain face 0!
  let seg_a = r_ll_pt(0.0, -60.0)
  let seg_b = r_ll_pt(0.0, 60.0)
  let cov_l0 = @moons2.S2RegionCoverer::new({
    min_level: 0,
    max_level: 0,
    level_mod: 1,
    max_cells: 6,
  }).unwrap()
  let b1_int = cov_l0
    .cover_polyline_checked(
      [seg_a, seg_b],
      @moons2.S1Angle::from_degrees(40.0),
      interior=true,
    )
    .unwrap()
  // Face 0 northern midpoint (45N, 0) is outside 40 deg corridor -> face 0 MUST NOT be emitted!
  assert_eq(b1_int.length(), 0)
  // At finer level (L4..L6), interior covering succeeds and every emitted cell stays strictly inside!
  let cov_l5 = @moons2.S2RegionCoverer::new({
    min_level: 4,
    max_level: 6,
    level_mod: 1,
    max_cells: 16,
  }).unwrap()
  let b1_fine = cov_l5
    .cover_polyline_checked(
      [seg_a, seg_b],
      @moons2.S1Angle::from_degrees(40.0),
      interior=true,
    )
    .unwrap()
  assert_true(b1_fine.length() > 0)
  for i = 0; i < b1_fine.length(); i = i + 1 {
    let cell = @moons2.S2Cell::from_id(b1_fine[i])
    for k = 0; k < 4; k = k + 1 {
      let d = @moons2.point_to_edge_distance(cell.get_vertex(k), seg_a, seg_b).degrees()
      assert_true(d <= 40.0 + 1.0e-9)
    }
  }

  // M4: checked polyline rejects zero vector and antipodal waypoints
  let x = @moons2.S2Point::from_raw(1.0, 0.0, 0.0)
  let y = @moons2.S2Point::from_raw(0.0, 1.0, 0.0)
  assert_eq(
    cov_l0.cover_polyline_checked(
      [x, @moons2.S2Point::from_raw(0.0, 0.0, 0.0), y],
      @moons2.S1Angle::from_degrees(1.0),
    ),
    Err(@moons2.ZeroVector),
  )
  assert_eq(
    cov_l0.cover_polyline_checked(
      [x, x.neg()],
      @moons2.S1Angle::from_degrees(1.0),
    ),
    Err(@moons2.AntipodalEdge(0)),
  )

  // B17: zero-width finite-polyline interior short-circuits to Ok([]) even with max_work=10!
  let cov_deep = @moons2.S2RegionCoverer::new({
    min_level: 0,
    max_level: 20,
    level_mod: 1,
    max_cells: 8,
  }).unwrap()
  assert_eq(
    cov_deep.cover_polyline_checked(
      [seg_a, seg_b],
      @moons2.S1Angle::zero(),
      interior=true,
      max_work=10,
    ),
    Ok([]),
  )
  // B17: tiny work budget triggers ResourceLimit cleanly
  assert_eq(
    cov_deep.get_covering_checked(@moons2.S2Cap::full(), max_work=3),
    Err(@moons2.ResourceLimit),
  )

  // B15 & T6: from_ids_raw handles unsorted/duplicate inputs safely; from_ids_verbatim validates
  let f0_id = @moons2.S2CellId::from_face(0)
  let f1_id = @moons2.S2CellId::from_face(1)
  let raw_unsorted = @moons2.S2CellUnion::from_ids_raw([f1_id, f0_id])
  assert_true(raw_unsorted.contains_id(f1_id))
  assert_true(raw_unsorted.contains_id(f0_id))
  assert_true(raw_unsorted.contains_id(f0_id.range_min()))
  assert_true(raw_unsorted.contains_id(f1_id.range_max()))
  assert_true(!raw_unsorted.contains_id(@moons2.S2CellId::from_face(2)))
  let raw_dup = @moons2.S2CellUnion::from_ids_raw([f0_id, f0_id])
  r_assert_close(
    raw_dup.exact_area(),
    @moons2.S2Cell::from_id(f0_id).exact_area(),
    1.0e-13,
  )
  assert_eq(
    @moons2.S2CellUnion::from_ids_verbatim([f1_id, f0_id]),
    Err(@moons2.InvalidCoordinates),
  )
  assert_eq(
    @moons2.S2CellUnion::from_ids_verbatim([@moons2.S2CellId::none()]),
    Err(@moons2.InvalidCellId(0UL)),
  )

  // M5 & B17: denormalize_checked rejects out-of-range options and excessive expansion
  let u_face0 = @moons2.S2CellUnion::from_ids([f0_id])
  assert_eq(u_face0.denormalize_checked(-1, 1), Err(@moons2.InvalidLevel(-1)))
  assert_eq(
    u_face0.denormalize_checked(0, 4),
    Err(@moons2.InvalidCovererOptions),
  )
  assert_eq(
    u_face0.denormalize_checked(20, 1, max_cells=100),
    Err(@moons2.ResourceLimit),
  )
  // Valid level-30 cap when no finer congruent level exists (L29 with min=0, mod=3 -> 30)
  let l29 = @moons2.S2CellId::from_point(x).parent(29)
  let d30 = @moons2.S2CellUnion::from_ids([l29])
    .denormalize_checked(0, 3)
    .unwrap()
  assert_eq(d30.length(), 4)
  assert_eq(d30[0].level(), 30)

  // B16: get_fast_covering honors max_cells via common ancestor merge & rounds UP off-lattice bounds
  let c_a = f0_id.child(0).child(0)
  let c_b = f0_id.child(3).child(3)
  let two_l2 = @moons2.S2CellUnion::from_ids([c_a, c_b])
  let cov_one = @moons2.S2RegionCoverer::new({
    min_level: 0,
    max_level: 30,
    level_mod: 1,
    max_cells: 1,
  }).unwrap()
  let fast_one = cov_one.get_fast_covering(two_l2)
  assert_eq(fast_one.length(), 1)
  assert_eq(fast_one[0], f0_id)
  // Off-lattice level-1 cell with level_mod=3 rounds UP to level 0 (1 cell, NOT 16 L3 cells!)
  let one_l1 = @moons2.S2Cell::from_id(f0_id.child(0))
  let cov_m3 = @moons2.S2RegionCoverer::new({
    min_level: 0,
    max_level: 30,
    level_mod: 3,
    max_cells: 8,
  }).unwrap()
  let fast_m3 = cov_m3.get_fast_covering(one_l1)
  assert_eq(fast_m3, [f0_id])
  // Note: T4 CandidateHeap mixed-priority & tie-break whitebox test lives in coverer_wbtest.mbt (P2-2).

  // B18: injected tiny resource limits return ResourceLimit
  assert_eq(
    @moons2.S2Loop::from_points_with_limit(
      [x, y, @moons2.S2Point::from_raw(0.0, 0.0, 1.0), x.add(y).normalize()],
      max_vertices=3,
    ),
    Err(@moons2.ResourceLimit),
  )
  assert_eq(
    @moons2.S2Polygon::from_loops_with_limit(
      [
        @moons2.S2Loop::from_cell(@moons2.S2Cell::from_face(0)),
        @moons2.S2Loop::from_cell(@moons2.S2Cell::from_face(3)),
      ],
      max_loops=1,
    ),
    Err(@moons2.ResourceLimit),
  )
}

///|
test "Regression B19, B20, B21, B22, B23, M6, M7, M8, T5: GeoJSON holes, poles, world, strict parsing" {
  // B19: antimeridian-straddling shell [170E..170W] x [-10..10] WITH uncut hole [173..176] x [-2..2]
  let anti_shell = @moons2.S2Loop::from_lat_lng_degrees([
    (-10.0, 170.0),
    (-10.0, 180.0),
    (-10.0, -170.0),
    (10.0, -170.0),
    (10.0, 180.0),
    (10.0, 170.0),
  ]).unwrap()
  let uncut_hole = @moons2.S2Loop::from_lat_lng_degrees([
    (-2.0, 173.0),
    (-2.0, 176.0),
    (2.0, 176.0),
    (2.0, 173.0),
  ]).unwrap()
  let poly_b19 = @moons2.S2Polygon::from_loops([anti_shell, uncut_hole]).unwrap()
  let gj_b19 = @moons2.polygon_to_geojson(poly_b19)
  match @json.parse(gj_b19) {
    Object(f) => {
      let geom = f.get("geometry").unwrap()
      // Independent Cartesian reader: hole center [174, 0] MUST be EXCLUDED!
      assert_true(!geojson_geom_contains_2d(geom, 174.0, 0.0))
      assert_true(geojson_geom_contains_2d(geom, 171.0, 0.0))
      assert_true(geojson_geom_contains_2d(geom, -175.0, 0.0))
    }
    _ => fail("expected Feature")
  }
  // B19b: antimeridian-straddling shell WITH antimeridian-crossing hole [175E..175W] x [-4..4]
  let cut_hole = @moons2.S2Loop::from_lat_lng_degrees([
    (-4.0, 175.0),
    (-4.0, 180.0),
    (-4.0, -175.0),
    (4.0, -175.0),
    (4.0, 180.0),
    (4.0, 175.0),
  ]).unwrap()
  let poly_cut_hole = @moons2.S2Polygon::from_loops([anti_shell, cut_hole]).unwrap()
  let gj_cut_hole = @moons2.polygon_to_geojson(poly_cut_hole)
  match @json.parse(gj_cut_hole) {
    Object(f) => {
      let geom = f.get("geometry").unwrap()
      assert_true(!geojson_geom_contains_2d(geom, 178.0, 0.0))
      assert_true(!geojson_geom_contains_2d(geom, -178.0, 0.0))
      assert_true(geojson_geom_contains_2d(geom, 172.0, 0.0))
      assert_true(geojson_geom_contains_2d(geom, -172.0, 0.0))
      assert_true(geojson_geom_contains_2d(geom, 178.0, 7.0))
    }
    _ => fail("expected Feature")
  }
  // B19c: CCW concave C-shape straddling antimeridian (spine on [-178,-175], 2 disconnected arms on [175,180])
  let c_shape = @moons2.S2Loop::from_lat_lng_degrees([
    (-10.0, 175.0),
    (-10.0, 180.0),
    (-10.0, -175.0),
    (10.0, -175.0),
    (10.0, 180.0),
    (10.0, 175.0),
    (4.0, 175.0),
    (4.0, 180.0),
    (4.0, -178.0),
    (-4.0, -178.0),
    (-4.0, 180.0),
    (-4.0, 175.0),
  ]).unwrap()
  assert_true(c_shape.is_normalized())
  let c_gj = @moons2.loop_to_geojson(c_shape)
  match @json.parse(c_gj) {
    Object(f) => {
      let geom = f.get("geometry").unwrap()
      // Both [175,180] arms inside, concave bay [177, 0] outside, [-178,-175] spine inside!
      assert_true(geojson_geom_contains_2d(geom, 177.0, 7.0))
      assert_true(geojson_geom_contains_2d(geom, 177.0, -7.0))
      assert_true(!geojson_geom_contains_2d(geom, 177.0, 0.0))
      assert_true(geojson_geom_contains_2d(geom, -176.5, 0.0))
    }
    _ => fail("expected concave C-shape Feature")
  }

  // B20: Polar Face 2 export has large positive Cartesian area and covers [0, 89]!
  let face2_gj = @moons2.cell_to_geojson_feature(@moons2.S2Cell::from_face(2))
  match @json.parse(face2_gj) {
    Object(f) => {
      let geom = f.get("geometry").unwrap()
      assert_true(geojson_geom_contains_2d(geom, 0.0, 89.0))
      assert_true(geojson_geom_contains_2d(geom, 120.0, 60.0))
      assert_true(!geojson_geom_contains_2d(geom, 0.0, 0.0))
    }
    _ => fail("expected Face 2 Feature")
  }
  // B20b: > 2*pi reversed small equatorial loop exports as World minus CW hole
  let small_eq = @moons2.S2Loop::from_lat_lng_degrees([
    (-5.0, -5.0),
    (-5.0, 5.0),
    (5.0, 5.0),
    (5.0, -5.0),
  ]).unwrap()
  let comp_gj = @moons2.loop_to_geojson(small_eq.invert())
  match @json.parse(comp_gj) {
    Object(f) => {
      let geom = f.get("geometry").unwrap()
      assert_true(!geojson_geom_contains_2d(geom, 0.0, 0.0))
      assert_true(geojson_geom_contains_2d(geom, 50.0, 50.0))
    }
    _ => fail("expected complement Feature")
  }

  // B21: full S2Polygon exports as canonical full-world Polygon (NOT null!) and round-trips!
  let full_poly = @moons2.S2Polygon::from_loop(@moons2.S2Loop::full())
  let full_gj = @moons2.polygon_to_geojson(full_poly)
  match @json.parse(full_gj) {
    Object(f) =>
      match f.get("geometry") {
        Some(Object(g)) =>
          assert_eq(g.get("type"), Some(Json::string("Polygon")))
        _ => fail("expected full-world Polygon geometry, not null")
      }
    _ => fail("expected Feature")
  }
  let full_rt = @moons2.parse_geojson_polygon(full_gj).unwrap()
  assert_true(full_rt.is_full())

  // B22: reject 2 disjoint rings in a single GeoJSON Polygon AND nested FeatureCollection features!
  let disjoint_in_poly = "{\"type\":\"Polygon\",\"coordinates\":[[[0,0],[10,0],[10,10],[0,10],[0,0]],[[20,0],[30,0],[30,10],[20,10],[20,0]]]}"
  assert_eq(
    @moons2.parse_geojson_polygon(disjoint_in_poly),
    Err(@moons2.InvalidLoopNesting),
  )
  let nested_fc = "{\"type\":\"FeatureCollection\",\"features\":[{\"type\":\"Feature\",\"properties\":{},\"geometry\":{\"type\":\"Polygon\",\"coordinates\":[[[0,0],[20,0],[20,20],[0,20],[0,0]]]}},{\"type\":\"Feature\",\"properties\":{},\"geometry\":{\"type\":\"Polygon\",\"coordinates\":[[[5,5],[15,5],[15,15],[5,15],[5,5]]]}}]}"
  assert_eq(
    @moons2.parse_geojson_polygon(nested_fc),
    Err(@moons2.InvalidLoopNesting),
  )

  // B23: Cartesian-to-geodesic edge tessellation prevents 54.7 deg bulge on [-45,45] -> [45,45]!
  let rect_b23 = "{\"type\":\"Polygon\",\"coordinates\":[[[-45,10],[45,10],[45,45],[-45,45],[-45,10]]]}"
  let poly_b23 = @moons2.parse_geojson_polygon(rect_b23).unwrap()
  assert_true(!poly_b23.contains_point(r_ll_pt(50.0, 0.0)))
  assert_true(poly_b23.contains_point(r_ll_pt(44.5, 0.0)))

  // M6 & M7: strict RFC 7946 ring & structural rejections
  assert_eq(
    @moons2.parse_geojson_loop(
      "{\"type\":\"Polygon\",\"coordinates\":[[[0,0],[1,0],[0,1]]]}",
    ),
    Err(@moons2.InvalidCoordinates),
  )
  assert_eq(
    @moons2.parse_geojson_loop(
      "{\"type\":\"Polygon\",\"coordinates\":[[[0,0,5],[1,0,5],[0,1,5],[0,0,6]]]}",
    ),
    Err(@moons2.InvalidCoordinates),
  )
  assert_eq(
    @moons2.parse_geojson_point(
      "{\"type\":\"Point\",\"coordinates\":[1,2,\"bad\"]}",
    ),
    Err(@moons2.InvalidCoordinates),
  )
  assert_eq(
    @moons2.parse_geojson_point("{\"type\":\"Point\",\"coordinates\":[300,0]}"),
    Err(@moons2.InvalidCoordinates),
  )
  assert_eq(
    @moons2.parse_geojson_polygon("null"),
    Err(@moons2.InvalidCoordinates),
  )
  assert_eq(
    @moons2.parse_geojson_polygon(
      "{\"type\":\"Feature\",\"geometry\":{\"type\":\"Polygon\",\"coordinates\":[[[0,0],[1,0],[0,1],[0,0]]]}}",
    ),
    Err(@moons2.InvalidCoordinates),
  )
  assert_eq(
    @moons2.parse_geojson_polygon(
      "{\"type\":\"FeatureCollection\",\"features\":[{\"type\":\"Polygon\",\"coordinates\":[[[0,0],[1,0],[0,1],[0,0]]]}]}",
    ),
    Err(@moons2.InvalidCoordinates),
  )
  assert_eq(
    @moons2.parse_geojson_loop(
      "{\"type\":\"Polygon\",\"coordinates\":[[[0,0],[10,0],[10,10],[0,10],[0,0]],[[1,1],[2,1],[1,2]]]}",
    ),
    Err(@moons2.InvalidCoordinates),
  )

  // M8: 0D point cap / point rect emit Point; 1D rect emits LineString / MultiLineString
  let zero_cap_gj = @moons2.cap_to_geojson(
    @moons2.S2Cap::from_point(r_ll_pt(10.0, 20.0)),
  )
  match @json.parse(zero_cap_gj) {
    Object(f) =>
      match f.get("geometry") {
        Some(Object(g)) => assert_eq(g.get("type"), Some(Json::string("Point")))
        _ => fail("expected Point geometry for 0-radius cap")
      }
    _ => fail("expected Feature")
  }
  let pt_rect_gj = @moons2.rect_to_geojson(
    @moons2.S2LatLngRect::from_point(@moons2.S2LatLng::from_degrees(10.0, 20.0)),
  )
  match @json.parse(pt_rect_gj) {
    Object(f) =>
      match f.get("geometry") {
        Some(Object(g)) => assert_eq(g.get("type"), Some(Json::string("Point")))
        _ => fail("expected Point geometry for point rect")
      }
    _ => fail("expected Feature")
  }
  let line_rect_gj = @moons2.rect_to_geojson(
    @moons2.S2LatLngRect::from_degrees(0.0, 170.0, 0.0, -170.0),
  )
  match @json.parse(line_rect_gj) {
    Object(f) =>
      match f.get("geometry") {
        Some(Object(g)) =>
          assert_eq(g.get("type"), Some(Json::string("MultiLineString")))
        _ => fail("expected MultiLineString for wrapped 1D rect")
      }
    _ => fail("expected Feature")
  }

  // B18: injected byte limit and deep JSON nesting > 32 return ResourceLimit
  assert_eq(
    @moons2.parse_geojson_polygon_with_limit(rect_b23, max_bytes=16),
    Err(@moons2.ResourceLimit),
  )
  let sb_deep = StringBuilder()
  for _i = 0; _i < 40; _i = _i + 1 {
    sb_deep.write_string("[")
  }
  sb_deep.write_string("0")
  for _i = 0; _i < 40; _i = _i + 1 {
    sb_deep.write_string("]")
  }
  assert_eq(
    @moons2.parse_geojson_polygon(sb_deep.to_string()),
    Err(@moons2.ResourceLimit),
  )
}

///|
test "Regression B24, B25, M9, M10, M11, M12, T6: s2_api strict typing, sound verify, route area" {
  // B25: incomplete 9-leaf cover of 10-deg cap MUST be rejected by sound verifier!
  let center = r_ll_pt(0.0, 0.0)
  let cap10 = @moons2.S2Cap::from_center_angle(
    center,
    @moons2.S1Angle::from_degrees(10.0),
  )
  let leaf_ids : Array[@moons2.S2CellId] = [
    @moons2.S2CellId::from_point(center),
  ]
  let half_r = 5.0 * @math.PI / 180.0
  let u = center.ortho()
  let v = center.cross(u).normalize()
  for k = 0; k < 8; k = k + 1 {
    let th = k.to_double() * (@math.PI / 4.0)
    let dir = u.mul(@math.cos(th)).add(v.mul(@math.sin(th)))
    let pt = center
      .mul(@math.cos(half_r))
      .add(dir.mul(@math.sin(half_r)))
      .normalize()
    leaf_ids.push(@moons2.S2CellId::from_point(pt))
  }
  let incomplete_union = @moons2.S2CellUnion::from_ids(leaf_ids)
  assert_eq(
    @moons2.verify_exterior_covering_sound(cap10, incomplete_union),
    Some(false),
  )
  // Real covering IS formally proven Some(true)!
  let real_cov = @moons2.S2RegionCoverer::default().get_cell_union(cap10)
  assert_eq(@moons2.verify_exterior_covering_sound(cap10, real_cov), Some(true))

  // B24: 1-waypoint route with 120-deg radius has exact cap area 3*pi * R^2 km2 (NOT 2*pi!)
  let rad120_km = 120.0 * (@math.PI / 180.0) * 6371.01
  let one_wp_req = "{\"mode\":\"route\",\"points\":[[0,0]],\"corridor_km\":" +
    rad120_km.to_string() +
    ",\"max_cells\":8}"
  match @json.parse(@moons2.api_cover_query(one_wp_req)) {
    Object(m) => {
      assert_eq(m.get("ok"), Some(Json::boolean(true)))
      match m.get("region_area_km2") {
        Some(Number(a, ..)) =>
          r_assert_rel_close(a, 3.0 * @math.PI * 6371.01 * 6371.01, 1.0e-10)
        _ => fail("expected exact region_area_km2 for 1-waypoint route")
      }
      // M8: 1-waypoint route GeoJSON geometry is Point (NOT 1-position LineString!)
      match m.get("geojson") {
        Some(Object(fc)) =>
          match fc.get("features") {
            Some(Array(fs)) =>
              match fs[0] {
                Object(rf) =>
                  match rf.get("geometry") {
                    Some(Object(g)) =>
                      assert_eq(g.get("type"), Some(Json::string("Point")))
                    _ => fail("expected Point geom for 1-waypoint route")
                  }
                _ => fail("expected route feature")
              }
            _ => fail("expected features")
          }
        _ => fail("expected geojson")
      }
    }
    _ => fail("expected ok response")
  }

  // B24: retraced [A, B, A] route returns null region_area_km2 & cover_ratio (no double-count)
  let retrace_req = "{\"mode\":\"route\",\"points\":[[0,0],[0,10],[0,0]],\"corridor_km\":50,\"max_cells\":12}"
  match @json.parse(@moons2.api_cover_query(retrace_req)) {
    Object(m) => {
      assert_eq(m.get("ok"), Some(Json::boolean(true)))
      assert_eq(m.get("region_area_km2"), Some(Json::null()))
      assert_eq(m.get("cover_ratio"), Some(Json::null()))
    }
    _ => fail("expected ok response for retraced route")
  }

  // M11: 0-radius point cap returns cover_ratio: null (not 0.0!)
  let zero_cap_req = "{\"mode\":\"cap\",\"lat\":0,\"lng\":0,\"radius_km\":0,\"min_level\":4,\"max_level\":10,\"max_cells\":4}"
  match @json.parse(@moons2.api_cover_query(zero_cap_req)) {
    Object(m) => {
      assert_eq(m.get("ok"), Some(Json::boolean(true)))
      assert_eq(m.get("cover_ratio"), Some(Json::null()))
    }
    _ => fail("expected ok response for 0-radius cap")
  }

  // M12: antimeridian-crossing route emits MultiLineString in GeoJSON (no tear across Greenwich!)
  let anti_route_req = "{\"mode\":\"route\",\"a_lat\":0,\"a_lng\":179,\"b_lat\":0,\"b_lng\":-179,\"corridor_km\":50,\"max_cells\":8}"
  match @json.parse(@moons2.api_cover_query(anti_route_req)) {
    Object(m) => {
      assert_eq(m.get("ok"), Some(Json::boolean(true)))
      match m.get("geojson") {
        Some(Object(fc)) =>
          match fc.get("features") {
            Some(Array(fs)) => {
              match fs[0] {
                Object(rf) =>
                  match rf.get("geometry") {
                    Some(Object(g)) =>
                      assert_eq(
                        g.get("type"),
                        Some(Json::string("MultiLineString")),
                      )
                    _ => fail("expected MultiLineString for antimeridian route")
                  }
                _ => fail("expected route feature")
              }
              // Hilbert path feature (last feature) also splits cleanly across antimeridian!
              match fs[fs.length() - 1] {
                Object(hf) =>
                  match hf.get("geometry") {
                    Some(Object(g)) =>
                      match g.get("type") {
                        Some(String("MultiLineString"))
                        | Some(String("LineString")) => ()
                        _ =>
                          fail(
                            "expected LineString/MultiLineString for hilbert_path",
                          )
                      }
                    _ => fail("expected hilbert_path geometry")
                  }
                _ => fail("expected hilbert_path feature")
              }
            }
            _ => fail("expected features")
          }
        _ => fail("expected geojson")
      }
    }
    _ => fail("expected antimeridian route response")
  }

  // M10: huge finite radius_km (1e306) saturates cleanly to full cap without Inf overflow!
  let huge_cap_req = "{\"mode\":\"cap\",\"lat\":0,\"lng\":0,\"radius_km\":1e306,\"max_cells\":6}"
  match @json.parse(@moons2.api_cover_query(huge_cap_req)) {
    Object(m) => {
      assert_eq(m.get("ok"), Some(Json::boolean(true)))
      match m.get("region_area_km2") {
        Some(Number(a, ..)) =>
          r_assert_rel_close(a, 4.0 * @math.PI * 6371.01 * 6371.01, 1.0e-10)
        _ => fail("expected full sphere area for huge finite radius_km")
      }
    }
    _ => fail("expected ok:true for saturating huge radius_km")
  }
  // B18: deep JSON nesting > 32 in api_cover_query returns error_code ResourceLimit
  let deep_api = StringBuilder()
  deep_api.write_string("{\"mode\":\"cap\",\"x\":")
  for _i = 0; _i < 40; _i = _i + 1 {
    deep_api.write_string("[")
  }
  deep_api.write_string("1")
  for _i = 0; _i < 40; _i = _i + 1 {
    deep_api.write_string("]")
  }
  deep_api.write_string("}")
  match @json.parse(@moons2.api_cover_query(deep_api.to_string())) {
    Object(m) => {
      assert_eq(m.get("ok"), Some(Json::boolean(false)))
      assert_eq(m.get("error_code"), Some(Json::string("ResourceLimit")))
    }
    _ => fail("expected ResourceLimit error for deeply nested api_cover_query")
  }

  // M9, M10, T6: table-driven strict malformed field & domain rejections
  match @json.parse(@moons2.api_inspect_point(0.0, 721.0, 10)) {
    Object(m) => assert_eq(m.get("ok"), Some(Json::boolean(false)))
    _ => fail("expected error for lng=721")
  }
  let bad_requests : Array[String] = [
    "{\"mode\":\"cap\",\"lat\":0,\"lng\":0,\"radius_km\":10,\"max_level\":7.5}",
    "{\"mode\":\"cap\",\"lat\":0,\"lng\":0,\"radius_km\":10,\"max_cells\":\"8\"}",
    "{\"mode\":\"cap\",\"lat\":0,\"lng\":0,\"radius_km\":10,\"interior\":2}", "{\"mode\":\"route\",\"a_lat\":0,\"a_lng\":0,\"b_lat\":0,\"b_lng\":10,\"corridor_km\":\"bad\"}",
    "{\"mode\":\"cap\",\"lat\":0,\"lng\":0,\"radius_km\":10,\"radius_meters\":10000}",
    "{\"mode\":\"cap\",\"lat\":0,\"lng\":0,\"radius_km\":10,\"max_work\":2}", "{\"mode\":\"unknown\"}",
  ]
  for i = 0; i < bad_requests.length(); i = i + 1 {
    match @json.parse(@moons2.api_cover_query(bad_requests[i])) {
      Object(m) => assert_eq(m.get("ok"), Some(Json::boolean(false)))
      _ => fail("expected ok:false for malformed request index \{i}")
    }
  }
}

///|
fn count_geojson_polygon_holes(geom : Json) -> Int32 {
  match geom {
    Object(g) =>
      match (g.get("type"), g.get("coordinates")) {
        (Some(String("Polygon")), Some(Array(rings))) =>
          if rings.length() > 1 {
            rings.length() - 1
          } else {
            0
          }
        (Some(String("MultiPolygon")), Some(Array(polys))) => {
          let mut total = 0
          for i = 0; i < polys.length(); i = i + 1 {
            match polys[i] {
              Array(rings) =>
                if rings.length() > 1 {
                  total = total + rings.length() - 1
                }
              _ => ()
            }
          }
          total
        }
        _ => -1
      }
    _ => -1
  }
}

///|
fn geojson_has_full_meridian_spike(geom : Json) -> Bool {
  fn ring_has_spike(ring_json : Json) -> Bool {
    match ring_json {
      Array(pts) => {
        for i = 0; i + 1 < pts.length(); i = i + 1 {
          match (pts[i], pts[i + 1]) {
            (
              Array([Number(x1, ..), Number(y1, ..)]),
              Array([Number(x2, ..), Number(y2, ..)]),
            ) =>
              if (x1.abs() - 180.0).abs() <= 1.0e-9 &&
                (x2.abs() - 180.0).abs() <= 1.0e-9 &&
                (y1 - y2).abs() >= 179.9 {
                return true
              }
            _ => ()
          }
        }
        false
      }
      _ => false
    }
  }
  match geom {
    Object(g) =>
      match (g.get("type"), g.get("coordinates")) {
        (Some(String("Polygon")), Some(Array(rings))) => {
          for i = 0; i < rings.length(); i = i + 1 {
            if ring_has_spike(rings[i]) {
              return true
            }
          }
          false
        }
        (Some(String("MultiPolygon")), Some(Array(polys))) => {
          for p = 0; p < polys.length(); p = p + 1 {
            match polys[p] {
              Array(rings) =>
                for i = 0; i < rings.length(); i = i + 1 {
                  if ring_has_spike(rings[i]) {
                    return true
                  }
                }
              _ => ()
            }
          }
          false
        }
        _ => false
      }
    _ => false
  }
}

///|
test "Regression R-B1, R-B2, R-M1, R-M2: complement antimeridian hole, large polar cap, world bowtie, polar annulus" {
  let np = @moons2.S2Point::from_raw(0.0, 0.0, 1.0)
  let sp = @moons2.S2Point::from_raw(0.0, 0.0, -1.0)

  // R-B1a: 150-deg cap at (0, 0) whose excluded 30-deg hole crosses +/-180!
  let cap150 = @moons2.S2Cap::from_center_angle(
    r_ll_pt(0.0, 0.0),
    @moons2.S1Angle::from_degrees(150.0),
  )
  let cap150_gj = @moons2.cap_to_geojson(cap150, segments=64)
  match @json.parse(cap150_gj) {
    Object(f) => {
      let geom = f.get("geometry").unwrap()
      // Single indented CCW world exterior: ZERO holes, ZERO [180,90]->[180,-90] spike!
      assert_eq(count_geojson_polygon_holes(geom), 0)
      assert_true(!geojson_has_full_meridian_spike(geom))
      assert_true(geojson_geom_contains_2d(geom, 0.0, 0.0))
      assert_true(geojson_geom_contains_2d(geom, 0.0, 89.0))
      assert_true(geojson_geom_contains_2d(geom, 0.0, -89.0))
      assert_true(!geojson_geom_contains_2d(geom, 179.0, 0.0))
      assert_true(!geojson_geom_contains_2d(geom, -179.0, 0.0))
    }
    _ => fail("expected Feature for 150-deg cap")
  }
  // Round-trip through parse_geojson_polygon, parse_geojson_loop, AND api_cover_query!
  let rt150_poly = @moons2.parse_geojson_polygon(cap150_gj).unwrap()
  assert_true(rt150_poly.contains_point(r_ll_pt(0.0, 0.0)))
  assert_true(rt150_poly.contains_point(np))
  assert_true(rt150_poly.contains_point(sp))
  assert_true(!rt150_poly.contains_point(r_ll_pt(0.0, 180.0)))
  r_assert_rel_close(rt150_poly.area(), cap150.area(), 0.01)

  let rt150_loop = @moons2.parse_geojson_loop(cap150_gj).unwrap()
  assert_true(rt150_loop.contains_point(r_ll_pt(0.0, 0.0)))
  assert_true(!rt150_loop.contains_point(r_ll_pt(0.0, 180.0)))
  r_assert_rel_close(rt150_loop.area(), cap150.area(), 0.01)

  let api150_res = @moons2.api_cover_query(
    "{\"mode\":\"cap\",\"lat\":0,\"lng\":0,\"radius_km\":16679.26,\"max_cells\":8}",
  )
  match @json.parse(api150_res) {
    Object(m) => {
      assert_eq(m.get("ok"), Some(Json::boolean(true)))
      match m.get("geojson") {
        Some(Object(fc)) =>
          match fc.get("features") {
            Some(Array(fs)) => {
              let region_feat = fs[0]
              let rt_req = "{\"mode\":\"polygon\",\"geojson\":" +
                region_feat.stringify() +
                ",\"max_cells\":8}"
              match @json.parse(@moons2.api_cover_query(rt_req)) {
                Object(m2) => assert_eq(m2.get("ok"), Some(Json::boolean(true)))
                _ => fail("expected ok:true round-tripping 150-deg cap Feature")
              }
            }
            _ => fail("expected features")
          }
        _ => fail("expected geojson")
      }
    }
    _ => fail("expected ok response for 150-deg cap")
  }

  // R-B1b: externally pre-split holes touching +/-180 inside canonical full-world Polygon
  let presplit_world_holes = "{\"type\":\"Polygon\",\"coordinates\":[[[-180,-90],[180,-90],[180,90],[-180,90],[-180,-90]],[[175,-5],[175,5],[180,5],[180,-5],[175,-5]],[[-180,-5],[-180,5],[-175,5],[-175,-5],[-180,-5]]]}"
  let rt_presplit = @moons2.parse_geojson_polygon(presplit_world_holes).unwrap()
  assert_true(rt_presplit.contains_point(r_ll_pt(0.0, 0.0)))
  assert_true(rt_presplit.contains_point(np))
  assert_true(!rt_presplit.contains_point(r_ll_pt(0.0, 180.0)))
  assert_true(!rt_presplit.contains_point(r_ll_pt(0.0, 178.0)))
  assert_true(!rt_presplit.contains_point(r_ll_pt(0.0, -178.0)))

  // R-B1c: sphere complement with 2 antimeridian-crossing holes + 1 uncut interior hole!
  let h_anti_1 = @moons2.S2Loop::from_lat_lng_degrees([
      (-25.0, 175.0),
      (-25.0, 180.0),
      (-25.0, -175.0),
      (-15.0, -175.0),
      (-15.0, 180.0),
      (-15.0, 175.0),
    ])
    .unwrap()
    .invert()
  let h_anti_2 = @moons2.S2Loop::from_lat_lng_degrees([
      (15.0, 175.0),
      (15.0, 180.0),
      (15.0, -175.0),
      (25.0, -175.0),
      (25.0, 180.0),
      (25.0, 175.0),
    ])
    .unwrap()
    .invert()
  let h_uncut = @moons2.S2Loop::from_lat_lng_degrees([
      (-5.0, -5.0),
      (-5.0, 5.0),
      (5.0, 5.0),
      (5.0, -5.0),
    ])
    .unwrap()
    .invert()
  let multi_comp = @moons2.S2Polygon::from_oriented_rings([
    h_anti_1.vertices,
    h_anti_2.vertices,
    h_uncut.vertices,
  ]).unwrap()
  let multi_comp_gj = @moons2.polygon_to_geojson(multi_comp)
  match @json.parse(multi_comp_gj) {
    Object(f) => {
      let geom = f.get("geometry").unwrap()
      // Only the 1 uncut hole remains as an interior ring; both cut holes are carved cleanly!
      assert_eq(count_geojson_polygon_holes(geom), 1)
      assert_true(!geojson_has_full_meridian_spike(geom))
      assert_true(!geojson_geom_contains_2d(geom, 0.0, 0.0))
      assert_true(!geojson_geom_contains_2d(geom, 179.0, -20.0))
      assert_true(!geojson_geom_contains_2d(geom, -179.0, 20.0))
      assert_true(geojson_geom_contains_2d(geom, 179.0, 0.0))
    }
    _ => fail("expected Feature for multi-hole sphere complement")
  }
  let rt_multi_comp = @moons2.parse_geojson_polygon(multi_comp_gj).unwrap()
  assert_true(!rt_multi_comp.contains_point(r_ll_pt(0.0, 0.0)))
  assert_true(!rt_multi_comp.contains_point(r_ll_pt(-20.0, 180.0)))
  assert_true(!rt_multi_comp.contains_point(r_ll_pt(20.0, 180.0)))
  assert_true(rt_multi_comp.contains_point(r_ll_pt(0.0, 180.0)))
  assert_true(rt_multi_comp.contains_point(np))
  assert_true(rt_multi_comp.contains_point(sp))

  // R-B2: Large >2*pi North Polar cap (110 deg, lat >= -20) MUST NOT invert on round-trip!
  let np110 = @moons2.S2Cap::from_center_angle(
    np,
    @moons2.S1Angle::from_degrees(110.0),
  )
  let np110_gj = @moons2.cap_to_geojson(np110, segments=64)
  let np110_poly = @moons2.parse_geojson_polygon(np110_gj).unwrap()
  assert_true(np110_poly.contains_point(np))
  assert_true(np110_poly.contains_point(r_ll_pt(0.0, 0.0)))
  assert_true(!np110_poly.contains_point(sp))
  r_assert_rel_close(np110_poly.area(), np110.area(), 0.01)
  let np110_loop = @moons2.parse_geojson_loop(np110_gj).unwrap()
  assert_true(np110_loop.contains_point(np))
  assert_true(!np110_loop.contains_point(sp))
  r_assert_rel_close(np110_loop.area(), np110.area(), 0.01)
  // Large South Polar cap (110 deg, lat <= +20) also preserves South Pole ownership!
  let sp110 = @moons2.S2Cap::from_center_angle(
    sp,
    @moons2.S1Angle::from_degrees(110.0),
  )
  let sp110_poly = @moons2.parse_geojson_polygon(
    @moons2.cap_to_geojson(sp110, segments=64),
  ).unwrap()
  assert_true(sp110_poly.contains_point(sp))
  assert_true(!sp110_poly.contains_point(np))
  r_assert_rel_close(sp110_poly.area(), sp110.area(), 0.01)

  // R-M1: World bowtie MUST be rejected (never accepted as S2Loop::full())!
  let bowtie = "{\"type\":\"Polygon\",\"coordinates\":[[[-180,-90],[180,90],[180,-90],[-180,90],[-180,-90]]]}"
  match @moons2.parse_geojson_polygon(bowtie) {
    Ok(_) =>
      fail("expected world bowtie to be rejected by parse_geojson_polygon")
    Err(_) => ()
  }
  match @moons2.parse_geojson_loop(bowtie) {
    Ok(_) => fail("expected world bowtie to be rejected by parse_geojson_loop")
    Err(_) => ()
  }

  // R-M2: Polar annulus (lat >= 60 minus lat >= 80) exports as ONE simple CCW ring
  // with ZERO holes and ZERO shared +/-90 edges, and round-trips to 2 loops!
  let np_outer = @moons2.S2Loop::from_points(
    make_cap_polygon_points(np, 30.0 * @math.PI / 180.0, 48),
  ).unwrap()
  let np_inner = @moons2.S2Loop::from_points(
    make_cap_polygon_points(np, 10.0 * @math.PI / 180.0, 48),
  ).unwrap()
  let np_annulus = @moons2.S2Polygon::from_loops([np_outer, np_inner]).unwrap()
  let ann_gj = @moons2.polygon_to_geojson(np_annulus)
  match @json.parse(ann_gj) {
    Object(f) => {
      let geom = f.get("geometry").unwrap()
      assert_eq(count_geojson_polygon_holes(geom), 0)
      assert_true(geojson_geom_contains_2d(geom, 0.0, 70.0))
      assert_true(geojson_geom_contains_2d(geom, 179.0, 70.0))
      assert_true(!geojson_geom_contains_2d(geom, 0.0, 85.0))
      assert_true(!geojson_geom_contains_2d(geom, 0.0, 50.0))
      // Ensure no artificial y == 90 polar seam vertex exists on the spliced band!
      match geom {
        Object(g) =>
          match g.get("coordinates") {
            Some(Array([Array(ring0)])) =>
              for k = 0; k < ring0.length(); k = k + 1 {
                match ring0[k] {
                  Array([_, Number(lat_v, ..)]) => assert_true(lat_v < 89.9)
                  _ => ()
                }
              }
            _ => fail("expected single Polygon ring for polar annulus")
          }
        _ => fail("expected Polygon geometry")
      }
    }
    _ => fail("expected Feature for polar annulus")
  }
  let rt_ann = @moons2.parse_geojson_polygon(ann_gj).unwrap()
  assert_eq(rt_ann.num_loops(), 2)
  assert_true(rt_ann.contains_point(r_ll_pt(70.0, 0.0)))
  assert_true(rt_ann.contains_point(r_ll_pt(70.0, 180.0)))
  assert_true(!rt_ann.contains_point(np))
  assert_true(!rt_ann.contains_point(r_ll_pt(50.0, 0.0)))
  r_assert_rel_close(rt_ann.area(), np_annulus.area(), 0.01)

  // South Polar annulus (lat <= -60 minus lat <= -80) also splices cleanly and round-trips!
  let sp_outer = @moons2.S2Loop::from_points(
    make_cap_polygon_points(sp, 30.0 * @math.PI / 180.0, 48),
  ).unwrap()
  let sp_inner = @moons2.S2Loop::from_points(
    make_cap_polygon_points(sp, 10.0 * @math.PI / 180.0, 48),
  ).unwrap()
  let sp_annulus = @moons2.S2Polygon::from_loops([sp_outer, sp_inner]).unwrap()
  let sp_ann_gj = @moons2.polygon_to_geojson(sp_annulus)
  match @json.parse(sp_ann_gj) {
    Object(f) => {
      let geom = f.get("geometry").unwrap()
      assert_eq(count_geojson_polygon_holes(geom), 0)
      assert_true(geojson_geom_contains_2d(geom, 0.0, -70.0))
      assert_true(!geojson_geom_contains_2d(geom, 0.0, -85.0))
    }
    _ => fail("expected Feature for South polar annulus")
  }
  let rt_sp_ann = @moons2.parse_geojson_polygon(sp_ann_gj).unwrap()
  assert_eq(rt_sp_ann.num_loops(), 2)
  assert_true(rt_sp_ann.contains_point(r_ll_pt(-70.0, 0.0)))
  assert_true(!rt_sp_ann.contains_point(sp))
  r_assert_rel_close(rt_sp_ann.area(), sp_annulus.area(), 0.01)
}

///|
test "Regression R-B3, R-B4: wide shell hole period, grazing clip vertex, fail-fast MultiPolygon budget" {
  // R-B3a: wide >180-deg non-polar shell lng in [-10, 200] (= -10 -> 180 -> -160)
  // with cut hole [176, -176] whose first vertex starts at -176!
  let wide_shell = @moons2.S2Loop::from_lat_lng_degrees([
    (-20.0, -10.0),
    (-20.0, 80.0),
    (-20.0, 170.0),
    (-20.0, 180.0),
    (-20.0, -160.0),
    (20.0, -160.0),
    (20.0, 180.0),
    (20.0, 170.0),
    (20.0, 80.0),
    (20.0, -10.0),
  ]).unwrap()
  let cut_hole_w = @moons2.S2Loop::from_lat_lng_degrees([
      (-5.0, -176.0),
      (5.0, -176.0),
      (5.0, 180.0),
      (5.0, 176.0),
      (-5.0, 176.0),
      (-5.0, 180.0),
    ])
    .unwrap()
    .normalize()
  let wide_poly = @moons2.S2Polygon::from_loops([wide_shell, cut_hole_w]).unwrap()
  let wide_gj = @moons2.polygon_to_geojson(wide_poly)
  match @json.parse(wide_gj) {
    Object(f) => {
      let geom = f.get("geometry").unwrap()
      // Cut hole MUST be carved into both clipped shells (ZERO boundary-touching CW holes)!
      assert_eq(count_geojson_polygon_holes(geom), 0)
      assert_true(!geojson_geom_contains_2d(geom, 179.0, 0.0))
      assert_true(!geojson_geom_contains_2d(geom, -179.0, 0.0))
      assert_true(geojson_geom_contains_2d(geom, 170.0, 0.0))
      assert_true(geojson_geom_contains_2d(geom, -170.0, 0.0))
      assert_true(geojson_geom_contains_2d(geom, 178.0, 12.0))
    }
    _ => fail("expected Feature for wide shell with cut hole")
  }
  let rt_wide = @moons2.parse_geojson_polygon(wide_gj).unwrap()
  assert_true(!rt_wide.contains_point(r_ll_pt(0.0, 180.0)))
  assert_true(rt_wide.contains_point(r_ll_pt(0.0, 170.0)))
  assert_true(rt_wide.contains_point(r_ll_pt(0.0, -170.0)))
  assert_true(rt_wide.contains_point(r_ll_pt(12.0, 180.0)))

  // R-B3b: grazing vertex at (180, -5) between two cut holes [-12,-8] and [-2,+2]!
  let graze_shell = @moons2.S2Loop::from_lat_lng_degrees([
    (-16.0, 172.0),
    (-16.0, 180.0),
    (-16.0, -172.0),
    (-6.0, -172.0),
    (-5.0, 180.0),
    (-4.0, -172.0),
    (10.0, -172.0),
    (10.0, 180.0),
    (10.0, 172.0),
  ]).unwrap()
  let g_hole1 = @moons2.S2Loop::from_lat_lng_degrees([
    (-12.0, 177.0),
    (-12.0, 180.0),
    (-12.0, -177.0),
    (-8.0, -177.0),
    (-8.0, 180.0),
    (-8.0, 177.0),
  ]).unwrap()
  let g_hole2 = @moons2.S2Loop::from_lat_lng_degrees([
    (-2.0, 177.0),
    (-2.0, 180.0),
    (-2.0, -177.0),
    (2.0, -177.0),
    (2.0, 180.0),
    (2.0, 177.0),
  ]).unwrap()
  let graze_poly = @moons2.S2Polygon::from_loops([graze_shell, g_hole1, g_hole2]).unwrap()
  let graze_gj = @moons2.polygon_to_geojson(graze_poly)
  match @json.parse(graze_gj) {
    Object(f) => {
      let geom = f.get("geometry").unwrap()
      assert_eq(count_geojson_polygon_holes(geom), 0)
      assert_true(!geojson_geom_contains_2d(geom, 179.0, -10.0))
      assert_true(!geojson_geom_contains_2d(geom, -179.0, -10.0))
      assert_true(!geojson_geom_contains_2d(geom, 179.0, 0.0))
      assert_true(!geojson_geom_contains_2d(geom, -179.0, 0.0))
      assert_true(geojson_geom_contains_2d(geom, 178.0, -5.0))
    }
    _ => fail("expected Feature for grazing-vertex polygon")
  }
  let rt_graze = @moons2.parse_geojson_polygon(graze_gj).unwrap()
  assert_true(!rt_graze.contains_point(r_ll_pt(-10.0, 180.0)))
  assert_true(!rt_graze.contains_point(r_ll_pt(0.0, 180.0)))
  assert_true(rt_graze.contains_point(r_ll_pt(-5.0, 178.0)))

  // R-B4: 200 x 100-vertex MultiPolygon (= 20,000 verts > 16,384) fails fast with ResourceLimit!
  let sb = StringBuilder()
  sb.write_string("{\"type\":\"MultiPolygon\",\"coordinates\":[")
  for p = 0; p < 200; p = p + 1 {
    if p > 0 {
      sb.write_string(",")
    }
    let row = p / 20
    let col = p % 20
    let cx = -170.0 + col.to_double() * 17.0
    let cy = -60.0 + row.to_double() * 12.0
    sb.write_string("[[")
    for k = 0; k <= 100; k = k + 1 {
      if k > 0 {
        sb.write_string(",")
      }
      let ang = (k % 100).to_double() * (2.0 * @math.PI / 100.0)
      let x = cx + 0.2 * @math.cos(ang)
      let y = cy + 0.2 * @math.sin(ang)
      sb.write_string("[")
      sb.write_string(x.to_string())
      sb.write_string(",")
      sb.write_string(y.to_string())
      sb.write_string("]")
    }
    sb.write_string("]]")
  }
  sb.write_string("]}")
  let dos_mp = sb.to_string()
  assert_eq(@moons2.parse_geojson_polygon(dos_mp), Err(@moons2.ResourceLimit))
  let dos_api_req = "{\"mode\":\"polygon\",\"geojson\":" + dos_mp + "}"
  match @json.parse(@moons2.api_cover_query(dos_api_req)) {
    Object(m) => {
      assert_eq(m.get("ok"), Some(Json::boolean(false)))
      assert_eq(m.get("error_code"), Some(Json::string("ResourceLimit")))
    }
    _ =>
      fail(
        "expected ResourceLimit from api_cover_query on 200x100 MultiPolygon",
      )
  }

  // R-B4b: 600 small disjoint triangles (> MAX_POLYGON_LOOPS = 512) also fail fast!
  let sb_loops = StringBuilder()
  sb_loops.write_string("{\"type\":\"MultiPolygon\",\"coordinates\":[")
  for p = 0; p < 600; p = p + 1 {
    if p > 0 {
      sb_loops.write_string(",")
    }
    let row = p / 30
    let col = p % 30
    let x0 = -170.0 + col.to_double() * 11.0
    let y0 = -80.0 + row.to_double() * 7.5
    sb_loops.write_string("[[[")
    sb_loops.write_string(x0.to_string())
    sb_loops.write_string(",")
    sb_loops.write_string(y0.to_string())
    sb_loops.write_string("],[")
    sb_loops.write_string((x0 + 0.5).to_string())
    sb_loops.write_string(",")
    sb_loops.write_string(y0.to_string())
    sb_loops.write_string("],[")
    sb_loops.write_string(x0.to_string())
    sb_loops.write_string(",")
    sb_loops.write_string((y0 + 0.5).to_string())
    sb_loops.write_string("],[")
    sb_loops.write_string(x0.to_string())
    sb_loops.write_string(",")
    sb_loops.write_string(y0.to_string())
    sb_loops.write_string("]]]")
  }
  sb_loops.write_string("]}")
  assert_eq(
    @moons2.parse_geojson_polygon(sb_loops.to_string()),
    Err(@moons2.ResourceLimit),
  )
}

///|
test "Regression P0-1, P0-2, P0-3, P0-4, P0-5: Carbon backend GeoJSON edge cases" {
  let np = @moons2.S2Point::from_raw(0.0, 0.0, 1.0)
  let sp = @moons2.S2Point::from_raw(0.0, 0.0, -1.0)
  let sr_to_km2 = 6371.01 * 6371.01

  // P0-1: MultiPolygon of >2*pi 110-deg South Polar cap + disjoint Northern Fiji box across +/-180!
  // MUST NOT invert the 110-deg South Polar cap when dissolving the sibling Fiji seam!
  let sp110 = @moons2.S2Cap::from_center_angle(
    sp,
    @moons2.S1Angle::from_degrees(110.0),
  )
  let sp110_gj = @moons2.cap_to_geojson(sp110, segments=48)
  let sp110_coords : Json = match @json.parse(sp110_gj) {
    Object(f) =>
      match f.get("geometry") {
        Some(Object(g)) => g.get("coordinates").unwrap()
        _ => fail("expected geometry")
      }
    _ => fail("expected Feature")
  }
  let fiji_e_json = @json.parse(
    "[[[175,40],[180,40],[180,50],[175,50],[175,40]]]",
  )
  let fiji_w_json = @json.parse(
    "[[[-180,40],[-175,40],[-175,50],[-180,50],[-180,40]]]",
  )
  let mp_p01 : Map[String, Json] = Map([])
  mp_p01["type"] = Json::string("MultiPolygon")
  mp_p01["coordinates"] = Json::array([sp110_coords, fiji_e_json, fiji_w_json])
  let p01_poly = @moons2.parse_geojson_polygon(Json::object(mp_p01).stringify()).unwrap()
  assert_true(p01_poly.contains_point(sp))
  assert_true(!p01_poly.contains_point(np))
  assert_true(p01_poly.contains_point(r_ll_pt(45.0, 180.0)))
  assert_true(p01_poly.contains_point(r_ll_pt(45.0, 177.0)))
  assert_true(p01_poly.contains_point(r_ll_pt(45.0, -177.0)))
  assert_true(!p01_poly.contains_point(r_ll_pt(45.0, 0.0)))
  let expected_p01_km2 = sp110.area() * sr_to_km2 +
    @moons2.S2LatLngRect::from_degrees(40.0, 175.0, 50.0, -175.0).area() *
    sr_to_km2
  r_assert_rel_close(p01_poly.area() * sr_to_km2, expected_p01_km2, 0.01)

  // P0-2: 103 KB single-ring oscillating vertical seam DoS (2000 breakpoints x 2000 oscillations)
  // MUST fail fast with ResourceLimit (never burn O(V^2) iterations)!
  let sb_dos = StringBuilder()
  sb_dos.write_string(
    "{\"type\":\"Polygon\",\"coordinates\":[[[-180,-78],[-180,78]",
  )
  for i = 0; i < 2000; i = i + 1 {
    let y1 = 77.9 - i.to_double() * 0.075
    let y2 = y1 - 0.03
    sb_dos.write_string(",[-179.99,")
    sb_dos.write_string(y1.to_string())
    sb_dos.write_string("],[-180,")
    sb_dos.write_string(y2.to_string())
    sb_dos.write_string("]")
  }
  for x = -176; x <= 176; x = x + 8 {
    sb_dos.write_string(",[")
    sb_dos.write_string(x.to_string())
    sb_dos.write_string(",-78]")
  }
  sb_dos.write_string(",[180,-78],[180,78]")
  for x = 176; x >= -176; x = x - 8 {
    sb_dos.write_string(",[")
    sb_dos.write_string(x.to_string())
    sb_dos.write_string(",78]")
  }
  for _i = 0; _i < 2000; _i = _i + 1 {
    sb_dos.write_string(",[-180,78],[-180,-78]")
  }
  sb_dos.write_string(",[-180,-78]]]}")
  let p02_gj = sb_dos.to_string()
  assert_eq(@moons2.parse_geojson_polygon(p02_gj), Err(@moons2.ResourceLimit))

  // P0-3: Non-monotone North-Polar loop crossing +/-180 three times (no 357-deg chart tear!)
  // plus round-trip WITH an interior hole at Greenwich!
  let polar_zigzag = @moons2.S2Loop::from_lat_lng_degrees([
      (60.0, -90.0),
      (60.0, 0.0),
      (60.0, 90.0),
      (60.0, 175.0),
      (60.0, -170.0),
      (70.0, -170.0),
      (70.0, 170.0),
      (80.0, 170.0),
      (80.0, -170.0),
    ])
    .unwrap()
    .normalize()
  let zz_gj = @moons2.loop_to_geojson(polar_zigzag)
  match @json.parse(zz_gj) {
    Object(f) => {
      let geom = f.get("geometry").unwrap()
      assert_true(geojson_geom_contains_2d(geom, 0.0, 75.0))
      assert_true(geojson_geom_contains_2d(geom, 0.0, 85.0))
      assert_true(!geojson_geom_contains_2d(geom, 175.0, 75.0))
      assert_true(!geojson_geom_contains_2d(geom, -175.0, 75.0))
      assert_true(geojson_geom_contains_2d(geom, -175.0, 65.0))
    }
    _ => fail("expected Feature for non-monotone polar zigzag")
  }
  let zz_rt = @moons2.parse_geojson_polygon(zz_gj).unwrap()
  assert_true(zz_rt.contains_point(np))
  assert_true(zz_rt.contains_point(r_ll_pt(75.0, 0.0)))
  r_assert_rel_close(zz_rt.area(), polar_zigzag.area(), 0.01)

  let hole_g = @moons2.S2Loop::from_lat_lng_degrees([
    (72.0, -5.0),
    (72.0, 5.0),
    (78.0, 5.0),
    (78.0, -5.0),
  ]).unwrap()
  let zz_with_hole = @moons2.S2Polygon::from_loops([polar_zigzag, hole_g]).unwrap()
  let zz_h_gj = @moons2.polygon_to_geojson(zz_with_hole)
  let zz_h_rt = @moons2.parse_geojson_polygon(zz_h_gj).unwrap()
  assert_true(zz_h_rt.contains_point(np))
  assert_true(!zz_h_rt.contains_point(r_ll_pt(75.0, 0.0)))
  assert_true(zz_h_rt.contains_point(r_ll_pt(65.0, 0.0)))
  r_assert_rel_close(zz_h_rt.area(), zz_with_hole.area(), 0.01)

  // P0-4: Both-pole shell MINUS both-pole child hole (concentric pole-to-pole ribbons!)
  fn make_ribbon(w : Double, pole_lat : Double) -> @moons2.S2Loop {
    @moons2.S2Loop::from_lat_lng_degrees([
      (80.0, w),
      (0.0, w),
      (-80.0, w),
      (-pole_lat, 90.0),
      (-pole_lat, 180.0),
      (-pole_lat, -90.0),
      (-80.0, -w),
      (0.0, -w),
      (80.0, -w),
      (pole_lat, -90.0),
      (pole_lat, 180.0),
      (pole_lat, 90.0),
    ])
    .unwrap()
    .normalize()
  }
  let outer_rib = make_ribbon(25.0, 82.0)
  let inner_rib = make_ribbon(10.0, 86.0)
  assert_true(outer_rib.contains_point(np) && outer_rib.contains_point(sp))
  assert_true(inner_rib.contains_point(np) && inner_rib.contains_point(sp))
  let rib_diff = @moons2.S2Polygon::from_loops([outer_rib, inner_rib]).unwrap()
  let rib_gj = @moons2.polygon_to_geojson(rib_diff)
  let rib_rt = @moons2.parse_geojson_polygon(rib_gj).unwrap()
  assert_true(!rib_rt.contains_point(np))
  assert_true(!rib_rt.contains_point(sp))
  assert_true(!rib_rt.contains_point(r_ll_pt(0.0, 0.0)))
  assert_true(rib_rt.contains_point(r_ll_pt(0.0, 17.5)))
  assert_true(rib_rt.contains_point(r_ll_pt(0.0, -17.5)))
  r_assert_rel_close(rib_rt.area(), rib_diff.area(), 0.01)

  // P0-5a: Degree-4 seam pinch at (0, 180) across two touching diamonds round-trips cleanly!
  let diam_n = @moons2.S2Loop::from_lat_lng_degrees([
      (0.0, 180.0),
      (5.0, -175.0),
      (10.0, 180.0),
      (5.0, 175.0),
    ])
    .unwrap()
    .normalize()
  let diam_s = @moons2.S2Loop::from_lat_lng_degrees([
      (-10.0, 180.0),
      (-5.0, -175.0),
      (0.0, 180.0),
      (-5.0, 175.0),
    ])
    .unwrap()
    .normalize()
  let two_diams = @moons2.S2Polygon::from_loops([diam_n, diam_s]).unwrap()
  let diams_gj = @moons2.polygon_to_geojson(two_diams)
  let diams_rt = @moons2.parse_geojson_polygon(diams_gj).unwrap()
  assert_eq(diams_rt.num_loops(), 2)
  assert_true(diams_rt.contains_point(r_ll_pt(5.0, 180.0)))
  assert_true(diams_rt.contains_point(r_ll_pt(-5.0, 180.0)))
  assert_true(!diams_rt.contains_point(r_ll_pt(0.0, 175.0)))
  r_assert_rel_close(diams_rt.area(), two_diams.area(), 0.01)

  // P0-5b: Sphere complement + holes + island round-trip (both World+Hole+Island AND
  // IndentedWorld with 2 antimeridian holes + Island inside one antimeridian hole!)
  let h_anti_1 = @moons2.S2Loop::from_lat_lng_degrees([
      (-25.0, 175.0),
      (-25.0, 180.0),
      (-25.0, -175.0),
      (-15.0, -175.0),
      (-15.0, 180.0),
      (-15.0, 175.0),
    ])
    .unwrap()
    .invert()
  let h_anti_2 = @moons2.S2Loop::from_lat_lng_degrees([
      (15.0, 175.0),
      (15.0, 180.0),
      (15.0, -175.0),
      (25.0, -175.0),
      (25.0, 180.0),
      (25.0, 175.0),
    ])
    .unwrap()
    .invert()
  let island_in_h2 = @moons2.S2Loop::from_lat_lng_degrees([
    (18.0, 178.0),
    (18.0, 180.0),
    (18.0, -178.0),
    (22.0, -178.0),
    (22.0, 180.0),
    (22.0, 178.0),
  ]).unwrap()
  let comp_with_island = @moons2.S2Polygon::from_oriented_rings([
    h_anti_1.vertices,
    h_anti_2.vertices,
    island_in_h2.vertices,
  ]).unwrap()
  let cwi_gj = @moons2.polygon_to_geojson(comp_with_island)
  let cwi_rt = @moons2.parse_geojson_polygon(cwi_gj).unwrap()
  assert_true(cwi_rt.contains_point(np))
  assert_true(cwi_rt.contains_point(sp))
  assert_true(!cwi_rt.contains_point(r_ll_pt(-20.0, 180.0)))
  assert_true(!cwi_rt.contains_point(r_ll_pt(16.0, 180.0)))
  assert_true(cwi_rt.contains_point(r_ll_pt(20.0, 180.0)))
  r_assert_rel_close(cwi_rt.area(), comp_with_island.area(), 0.01)

  // World + uncut hole + island MultiPolygon also round-trips cleanly!
  let world_hole_island = "{\"type\":\"MultiPolygon\",\"coordinates\":[[[[-180,-90],[180,-90],[180,90],[-180,90],[-180,-90]],[[-10,-10],[-10,10],[10,10],[10,-10],[-10,-10]]],[[[-3,-3],[3,-3],[3,3],[-3,3],[-3,-3]]]]}"
  let whi_rt = @moons2.parse_geojson_polygon(world_hole_island).unwrap()
  assert_true(whi_rt.contains_point(np))
  assert_true(!whi_rt.contains_point(r_ll_pt(6.0, 0.0)))
  assert_true(whi_rt.contains_point(r_ll_pt(0.0, 0.0)))

  // World WITHOUT a containing hole + extra square MUST still be rejected (B13/B22)!
  let bad_world_plus_sq = "{\"type\":\"MultiPolygon\",\"coordinates\":[[[[-180,-90],[180,-90],[180,90],[-180,90],[-180,-90]]],[[[0,0],[5,0],[5,5],[0,5],[0,0]]]]}"
  assert_eq(
    @moons2.parse_geojson_polygon(bad_world_plus_sq),
    Err(@moons2.InvalidLoopNesting),
  )

  // Extra red-team stress checks:
  // (1) Interior hole grazing (0, 180) inside antimeridian shell [170E..175W]
  let graze_anti_shell = @moons2.S2Loop::from_lat_lng_degrees([
    (-10.0, 170.0),
    (-10.0, 180.0),
    (-10.0, -175.0),
    (10.0, -175.0),
    (10.0, 180.0),
    (10.0, 170.0),
  ]).unwrap()
  let hole_touch_180 = @moons2.S2Loop::from_lat_lng_degrees([
      (0.0, 175.0),
      (-5.0, 177.0),
      (0.0, 180.0),
      (5.0, 177.0),
    ])
    .unwrap()
    .normalize()
  let p_touch = @moons2.S2Polygon::from_loops([graze_anti_shell, hole_touch_180]).unwrap()
  let p_touch_rt = @moons2.parse_geojson_polygon(
    @moons2.polygon_to_geojson(p_touch),
  ).unwrap()
  r_assert_rel_close(p_touch_rt.area(), p_touch.area(), 0.01)
  assert_true(!p_touch_rt.contains_point(r_ll_pt(0.0, 177.0)))
  assert_true(p_touch_rt.contains_point(r_ll_pt(0.0, -177.0)))

  // (2) Notched 110-deg NP cap (y = +90 seam + antimeridian notch) round-trip
  let notched_np110 = "{\"type\":\"Polygon\",\"coordinates\":[[[-180,-20],[-90,-20],[0,-20],[90,-20],[180,-20],[180,-5],[175,-5],[175,5],[180,5],[180,90],[-180,90],[-180,5],[-175,5],[-175,-5],[-180,-5],[-180,-20]]]}"
  let np_notch_poly = @moons2.parse_geojson_polygon(notched_np110).unwrap()
  assert_true(np_notch_poly.contains_point(np))
  assert_true(!np_notch_poly.contains_point(sp))
  assert_true(!np_notch_poly.contains_point(r_ll_pt(0.0, 180.0)))
  let np_notch_rt = @moons2.parse_geojson_polygon(
    @moons2.polygon_to_geojson(np_notch_poly),
  ).unwrap()
  r_assert_rel_close(np_notch_rt.area(), np_notch_poly.area(), 0.01)

  // (3) 150-deg cap centered at (-59, 0) (excluded 30-deg hole near North Pole crossing +/-180)
  let cap_m59 = @moons2.S2Cap::from_center_angle(
    r_ll_pt(-59.0, 0.0),
    @moons2.S1Angle::from_degrees(150.0),
  )
  let cap_m59_rt = @moons2.parse_geojson_polygon(
    @moons2.cap_to_geojson(cap_m59, segments=64),
  ).unwrap()
  r_assert_rel_close(cap_m59_rt.area(), cap_m59.area(), 0.01)
  assert_true(cap_m59_rt.contains_point(sp))
  assert_true(cap_m59_rt.contains_point(np))
  assert_true(!cap_m59_rt.contains_point(r_ll_pt(59.0, 180.0)))
}

///|
test "Regression P1-1: >2pi non-polar stitched C-belt and <2pi cut-hole donut" {
  let np = @moons2.S2Point::from_raw(0.0, 0.0, 1.0)
  let sp = @moons2.S2Point::from_raw(0.0, 0.0, -1.0)
  let sr_to_km2 = 6371.01 * 6371.01

  // P1-1a: 356 deg x 160 deg non-polar equatorial C-belt split into two <2*pi halves!
  let cbelt_mp = "{\"type\":\"MultiPolygon\",\"coordinates\":[[[[2,-80],[180,-80],[180,80],[2,80],[2,-80]]],[[[-180,-80],[-2,-80],[-2,80],[-180,80],[-180,-80]]]]}"
  let cbelt = @moons2.parse_geojson_polygon(cbelt_mp).unwrap()
  let expected_cbelt_km2 = @moons2.S2LatLngRect::from_degrees(
      -80.0, 2.0, 80.0, -2.0,
    ).area() *
    sr_to_km2
  r_assert_rel_close(cbelt.area() * sr_to_km2, expected_cbelt_km2, 0.005)
  assert_true(cbelt.contains_point(r_ll_pt(0.0, 180.0)))
  assert_true(cbelt.contains_point(r_ll_pt(0.0, 90.0)))
  assert_true(cbelt.contains_point(r_ll_pt(0.0, -90.0)))
  assert_true(!cbelt.contains_point(r_ll_pt(0.0, 0.0)))
  assert_true(!cbelt.contains_point(np))
  assert_true(!cbelt.contains_point(sp))

  // Export -> parse round-trip preserves the >2*pi non-polar C-belt (zero inversion!)
  let cbelt_rt = @moons2.parse_geojson_polygon(
    @moons2.polygon_to_geojson(cbelt),
  ).unwrap()
  r_assert_rel_close(cbelt_rt.area(), cbelt.area(), 0.005)
  assert_true(cbelt_rt.contains_point(r_ll_pt(0.0, 180.0)))
  assert_true(!cbelt_rt.contains_point(r_ll_pt(0.0, 0.0)))
  assert_true(!cbelt_rt.contains_point(np))

  // P1-1b: >2*pi C-belt WITH an antimeridian-crossing cut hole round-trips accurately!
  let cbelt_hole = @moons2.S2Loop::from_lat_lng_degrees([
    (-10.0, 175.0),
    (-10.0, 180.0),
    (-10.0, -175.0),
    (10.0, -175.0),
    (10.0, 180.0),
    (10.0, 175.0),
  ]).unwrap()
  let cbelt_donut = @moons2.S2Polygon::from_loops([
    cbelt.loops[0].ring,
    cbelt_hole,
  ]).unwrap()
  let cbelt_donut_rt = @moons2.parse_geojson_polygon(
    @moons2.polygon_to_geojson(cbelt_donut),
  ).unwrap()
  r_assert_rel_close(cbelt_donut_rt.area(), cbelt_donut.area(), 0.005)
  assert_true(!cbelt_donut_rt.contains_point(r_ll_pt(0.0, 180.0)))
  assert_true(!cbelt_donut_rt.contains_point(r_ll_pt(0.0, 0.0)))
  assert_true(cbelt_donut_rt.contains_point(r_ll_pt(0.0, 90.0)))
  assert_true(cbelt_donut_rt.contains_point(r_ll_pt(40.0, 180.0)))

  // P1-1c: <2*pi equatorial donut across +/-180 still inverts its inner CW cut-hole cleanly!
  let small_shell = @moons2.S2Loop::from_lat_lng_degrees([
    (-15.0, 165.0),
    (-15.0, 180.0),
    (-15.0, -165.0),
    (15.0, -165.0),
    (15.0, 180.0),
    (15.0, 165.0),
  ]).unwrap()
  let small_hole = @moons2.S2Loop::from_lat_lng_degrees([
    (-5.0, 175.0),
    (-5.0, 180.0),
    (-5.0, -175.0),
    (5.0, -175.0),
    (5.0, 180.0),
    (5.0, 175.0),
  ]).unwrap()
  let small_donut = @moons2.S2Polygon::from_loops([small_shell, small_hole]).unwrap()
  let small_donut_rt = @moons2.parse_geojson_polygon(
    @moons2.polygon_to_geojson(small_donut),
  ).unwrap()
  assert_eq(small_donut_rt.num_loops(), 2)
  r_assert_rel_close(small_donut_rt.area(), small_donut.area(), 0.005)
  assert_true(!small_donut_rt.contains_point(r_ll_pt(0.0, 180.0)))
  assert_true(small_donut_rt.contains_point(r_ll_pt(10.0, 180.0)))
  assert_true(small_donut_rt.contains_point(r_ll_pt(0.0, 170.0)))
}
