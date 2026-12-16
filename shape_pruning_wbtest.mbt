///|
fn grid_point(i : Int32) -> S2Point {
  S2LatLng::from_degrees(
    (i / 11 - 5).to_double() * 5.0,
    (i % 11 - 5).to_double() * 5.0,
  ).to_point()
}

///|
test "point and local area queries prune 121 shapes on one face" {
  let index = S2ShapeIndex::new().unwrap()
  for i = 0; i < 121; i = i + 1 {
    let p = grid_point(i)
    assert_eq(S2CellId::from_point(p).face(), 0)
    index.add(S2Shape::point(p)).unwrap()
  }
  let target = grid_point(60)
  let cap = S2Cap::from_center_angle(target, S1Angle::from_degrees(0.2))
  let points = index.candidate_shape_ids_for_point(target)
  let region = index.candidate_shape_ids(cap)
  assert_eq(points.length(), 1)
  assert_eq(points, [60])
  assert_eq(region.length(), 1)
  assert_eq(region, [60])
  // A much coarser query must also see finer descendants.
  assert_eq(index.candidate_shape_ids(S2Cell::from_face(0)).length(), 121)
}

///|
test "nested coverage is deduplicated at insertion and at lookup" {
  let p = S2Polygon::from_oriented_lat_lng_degrees([
    [(1.0, 1.0), (1.0, 5.0), (5.0, 5.0), (5.0, 1.0)],
  ]).unwrap()
  let index = S2ShapeIndex::new().unwrap()
  let center = S2LatLng::from_degrees(3.0, 3.0).to_point()
  index.add(S2Shape::polygon(p)).unwrap()
  index.add(S2Shape::point(center)).unwrap()
  index.add(S2Shape::polygon(p)).unwrap()
  let face = S2CellId::from_face(0)
  assert_true(index.shape_cells[0].length() > 1)
  assert_true(!index.covering_buckets.contains(face))
  assert_eq(index.descendant_buckets[face], [0, 1, 2])
  for cell in index.shape_cells[0] {
    let ids = index.covering_buckets[cell]
    assert_true(ids == [0, 2] || ids == [0, 1, 2])
  }
  assert_eq(index.candidate_shape_ids_for_point(center), [0, 1, 2])
  assert_eq(index.candidate_shape_ids(p), [0, 1, 2])
  assert_eq(index.candidate_shape_ids_for_point(grid_point(0)), [])
}
