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
