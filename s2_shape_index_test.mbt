///|
fn shape_test_point(lat : Double, lng : Double) -> @moons2.S2Point {
  @moons2.S2LatLng::from_degrees(lat, lng).to_point()
}

///|
test "@moons2.S2ShapeIndex point containment and deterministic candidates" {
  let polygon = @moons2.S2Polygon::from_oriented_lat_lng_degrees([
    [(0.0, 0.0), (0.0, 10.0), (10.0, 10.0), (10.0, 0.0)],
  ]).unwrap()
  let point = @moons2.S2Shape::point(shape_test_point(5.0, 5.0))
  let polygon_shape = @moons2.S2Shape::polygon(polygon)
  let index = @moons2.S2ShapeIndex::from_shapes(
    [point, polygon_shape],
    cell_level=8,
    max_cells_per_shape=16,
  ).unwrap()
  assert_eq(index.shape_count(), 2)
  let query = @moons2.S2ContainsPointQuery::new(index)
  assert_eq(query.shape_ids(shape_test_point(5.0, 5.0)), [1])
  assert_true(query.contains(shape_test_point(5.0, 5.0)))
  assert_eq(query.shape_ids(shape_test_point(-5.0, 5.0)), [])
}

///|
test "@moons2.S2ShapeIndex polygon intersection and closest edge" {
  let polygon = @moons2.S2Polygon::from_oriented_lat_lng_degrees([
    [(0.0, 0.0), (0.0, 10.0), (10.0, 10.0), (10.0, 0.0)],
  ]).unwrap()
  let crossing = @moons2.S2Shape::polyline([
    shape_test_point(5.0, -5.0),
    shape_test_point(5.0, 15.0),
  ]).unwrap()
  let outside = @moons2.S2Shape::point(shape_test_point(-20.0, 30.0))
  let index = @moons2.S2ShapeIndex::from_shapes(
    [@moons2.S2Shape::polygon(polygon), crossing, outside],
    cell_level=8,
    max_cells_per_shape=16,
  ).unwrap()
  let intersects = @moons2.S2IntersectsQuery::new(index)
  assert_eq(intersects.polygon_shape_ids(polygon), [0, 1])
  let closest = @moons2.S2ClosestEdgeQuery::new(index)
  let results = closest
    .find_closest(shape_test_point(5.0, 5.0), max_results=3)
    .unwrap()
  assert_eq(results.length(), 3)
  assert_true(results[0].distance_radians() <= results[1].distance_radians())
  assert_true(results[1].distance_radians() <= results[2].distance_radians())
  assert_eq(results[0].shape_id(), 1)
}

///|
test "@moons2.S2ShapeIndex rejects invalid configuration and polyline points" {
  match @moons2.S2ShapeIndex::new(cell_level=-1) {
    Err(@moons2.InvalidCovererOptions) => ()
    _ => fail("unexpected result")
  }
  let non_unit = @moons2.S2Point::from_raw(2.0, 0.0, 0.0)
  match @moons2.S2Shape::polyline([non_unit]) {
    Err(@moons2.NonUnitVector) => ()
    _ => fail("unexpected result")
  }
}

///|
test "antipodal point, degenerate and distant edges retain exact cutoff and tie order" {
  let q = shape_test_point(0.0, 0.0)
  let anti = shape_test_point(0.0, 180.0)
  let far = shape_test_point(0.0, 179.9999999)
  let near = shape_test_point(0.0, 179.9999995)
  let limit = 3.14159264922647
  let d = q.angle(near)
  assert_true((d - 3.141592644863147).abs() < 1.0e-15)
  assert_true(d < limit && limit < q.angle(far))
  // One representable step below the returned angle must exclude it.
  let below = (d.reinterpret_as_uint64() - 1UL).reinterpret_as_double()
  for (a, b) in [(near, near), (near, far), (far, near), (anti, near)] {
    assert_eq(@moons2.point_to_edge_distance_radians(q, a, b), d)
  }
  let shapes = [
    @moons2.S2Shape::point(anti),
    @moons2.S2Shape::point(near),
    @moons2.S2Shape::polyline([anti, far, near, far]).unwrap(),
    @moons2.S2Shape::polyline([near, near]).unwrap(),
    @moons2.S2Shape::point(shape_test_point(0.0, -179.9999995)),
  ]
  for level in [0, 12, 20, 30] {
    let index = @moons2.S2ShapeIndex::from_shapes(shapes, cell_level=level).unwrap()
    let query = @moons2.S2ClosestEdgeQuery::new(index)
    let winner = query.find_closest(q).unwrap()[0]
    assert_eq(
      (winner.shape_id(), winner.edge_id(), winner.distance_radians()),
      (1, 0, d),
    )
    let ties = [(1, 0), (2, 1), (2, 2), (3, 0), (4, 0)]
    for cutoff in [limit, d] {
      let hits = query
        .find_closest(q, max_results=7, max_distance_radians=cutoff)
        .unwrap()
      assert_eq(hits.map(h => (h.shape_id(), h.edge_id())), ties)
      assert_true(hits.all(h => h.distance_radians() == d))
    }
    assert_eq(query.find_closest(q, max_distance_radians=below).unwrap(), [])
    let all = query.find_closest(q, max_results=7).unwrap()
    assert_eq(
      all.map(h => (h.shape_id(), h.edge_id())),
      ties + [(2, 0), (0, 0)],
    )
    assert_eq(all[5].distance_radians(), q.angle(far))
    assert_eq(all[6].distance_radians(), q.angle(anti))
    assert_true(query.find_closest(q, max_distance_radians=3.15) is Err(_))
  }
}
