///|
fn index_box(lo : Double, hi : Double) -> @moons2.S2Loop {
  @moons2.S2Loop::from_lat_lng_degrees([(lo, lo), (lo, hi), (hi, hi), (hi, lo)]).unwrap()
}

///|
fn index_polygon(ring : @moons2.S2Loop) -> @moons2.S2Polygon {
  @moons2.S2Polygon::from_loop(ring)
}

///|
test "hole interior, hole boundary, crossing, island and complement in both orders" {
  let outer = index_box(-12.0, 12.0)
  let hole = index_box(-8.0, 8.0)
  let donut = @moons2.S2Polygon::from_loops([outer, hole]).unwrap()
  let nested = @moons2.S2Polygon::from_loops([outer, hole, index_box(-2.0, 2.0)]).unwrap()
  let inner = index_polygon(index_box(-1.0, 1.0))
  let through = index_polygon(index_box(6.0, 10.0))
  let complement = index_polygon(outer.invert())
  let cases = [
    (donut, inner, false),
    (donut, index_polygon(hole), false),
    (donut, through, true),
    (donut, complement, false),
    (nested, inner, true),
    (nested, index_polygon(hole), true),
    (nested, nested, true),
  ]
  for (first, second, hit) in cases {
    for (a, b) in [(first, second), (second, first)] {
      for level in [0, 12] {
        let idx = @moons2.S2ShapeIndex::from_shapes(
          [@moons2.S2Shape::polygon(a)],
          cell_level=level,
        ).unwrap()
        if level == 0 {
          assert_eq(idx.candidate_shape_ids(b), [0])
        }
        let q = @moons2.S2IntersectsQuery::new(idx)
        assert_eq(q.polygon_shape_ids(b), if hit { [0] } else { [] })
      }
    }
  }
}

///|
test "shared vertices distinguish holes, disjoint wedges and overlapping wedges" {
  let donut = @moons2.S2Polygon::from_loops([
    index_box(-10.0, 10.0),
    index_box(0.0, 6.0),
  ]).unwrap()
  let inner = @moons2.S2Polygon::from_oriented_lat_lng_degrees([
    [(0.0, 0.0), (1.0, 3.0), (3.0, 1.0)],
  ]).unwrap()
  let outer = @moons2.S2Polygon::from_oriented_lat_lng_degrees([
    [(0.0, 0.0), (-1.0, -3.0), (-3.0, -1.0)],
  ]).unwrap()
  let idx = @moons2.S2ShapeIndex::from_shapes(
    [
      @moons2.S2Shape::polygon(donut),
      @moons2.S2Shape::polygon(inner),
      @moons2.S2Shape::polygon(outer),
    ],
    cell_level=0,
  ).unwrap()
  let q = @moons2.S2IntersectsQuery::new(idx)
  assert_eq(q.polygon_shape_ids(inner), [1])
  assert_eq(q.polygon_shape_ids(outer), [0, 2])
}

///|
test "line crossing two vertices enters interior, a tangent and a coincident edge do not" {
  let west = shape_test_point(0.0, -5.0)
  let east = shape_test_point(0.0, 5.0)
  let diamond = @moons2.S2Polygon::from_oriented_lat_lng_degrees([
    [(0.0, -5.0), (-5.0, 0.0), (0.0, 5.0), (5.0, 0.0)],
  ]).unwrap()
  let idx = @moons2.S2ShapeIndex::from_shapes([
    @moons2.S2Shape::polyline([west, east]).unwrap(),
    @moons2.S2Shape::polyline([
      shape_test_point(0.0, -7.0),
      west,
      east,
      shape_test_point(0.0, 7.0),
    ]).unwrap(),
    @moons2.S2Shape::polyline([
      shape_test_point(-2.0, -5.0),
      west,
      shape_test_point(2.0, -5.0),
    ]).unwrap(),
    @moons2.S2Shape::polyline([west, shape_test_point(5.0, 0.0)]).unwrap(),
    @moons2.S2Shape::polyline([
      shape_test_point(0.0, -7.0),
      shape_test_point(0.0, 7.0),
    ]).unwrap(),
    @moons2.S2Shape::polyline([]).unwrap(),
    @moons2.S2Shape::polygon(@moons2.S2Polygon::empty()),
    @moons2.S2Shape::polygon(index_polygon(@moons2.S2Loop::full())),
  ]).unwrap()
  let q = @moons2.S2IntersectsQuery::new(idx)
  assert_eq(q.polygon_shape_ids(diamond), [0, 1, 4, 7])
  assert_eq(q.polygon_shape_ids(@moons2.S2Polygon::empty()), [])
  assert_eq(q.polygon_shape_ids(index_polygon(@moons2.S2Loop::full())), [
    0, 1, 2, 3, 4, 7,
  ])
}

///|
test "vertex models, exact edge interiors, nearby points and invalid vectors" {
  let v = shape_test_point(0.0, 0.0)
  let p = index_polygon(index_box(0.0, 4.0))
  let idx = @moons2.S2ShapeIndex::from_shapes([
    @moons2.S2Shape::polygon(p),
    @moons2.S2Shape::polygon(index_polygon(index_box(0.0, 4.0).invert())),
    @moons2.S2Shape::point(v),
    @moons2.S2Shape::polyline([v, shape_test_point(0.0, 4.0)]).unwrap(),
  ]).unwrap()
  let open = @moons2.S2ContainsPointQuery::new(idx, model=@moons2.Open)
  let semi = @moons2.S2ContainsPointQuery::new(idx)
  let closed = @moons2.S2ContainsPointQuery::new(idx, model=@moons2.Closed)
  assert_eq(open.shape_ids(v), [])
  assert_eq(semi.shape_ids(v).length(), 1)
  assert_eq(closed.shape_ids(v), [0, 1, 2, 3])
  let mid = shape_test_point(0.0, 2.0)
  assert_eq(closed.shape_ids(mid), [0, 1])
  assert_eq(open.shape_ids(mid), [])
  assert_eq(semi.shape_ids(mid).length(), 1)
  assert_eq(open.shape_ids(shape_test_point(0.00000001, 2.0)), [0])
  assert_eq(closed.shape_ids(shape_test_point(-0.00000001, 2.0)), [1])
  for bad in [0.0, 2.0, @double.not_a_number, @double.infinity] {
    let invalid = @moons2.S2Point::from_raw(bad, 0.0, 0.0)
    assert_eq(closed.shape_ids(invalid), [])
    assert_true(!semi.contains(invalid))
  }
}

///|
test "line through two semi-open excluded vertices still overlaps" {
  let p = @moons2.S2Polygon::from_oriented_lat_lng_degrees([
    [(0.0, -5.0), (-5.0, 0.0), (0.0, 5.0), (5.0, 0.0)],
  ]).unwrap()
  let a = shape_test_point(-5.0, 0.0)
  let b = shape_test_point(5.0, 0.0)
  assert_true(!p.contains_point(a) && !p.contains_point(b))
  let idx = @moons2.S2ShapeIndex::from_shapes([
    @moons2.S2Shape::polyline([a, b]).unwrap(),
    @moons2.S2Shape::polyline([
      shape_test_point(-7.0, 0.0),
      a,
      b,
      shape_test_point(7.0, 0.0),
    ]).unwrap(),
    @moons2.S2Shape::polyline([
      shape_test_point(-7.0, 0.0),
      shape_test_point(7.0, 0.0),
    ]).unwrap(),
  ]).unwrap()
  assert_eq(@moons2.S2IntersectsQuery::new(idx).polygon_shape_ids(p), [0, 1, 2])
}

///|
test "shared edge with a split at a non-vertex has no common interior" {
  let north = index_polygon(index_box(0.0, 4.0))
  let south = @moons2.S2Polygon::from_oriented_lat_lng_degrees([
    [(0.0, 3.0), (0.0, 2.0), (0.0, 1.0), (-2.0, 2.0)],
  ]).unwrap()
  let idx = @moons2.S2ShapeIndex::from_shapes([
    @moons2.S2Shape::polygon(north),
    @moons2.S2Shape::polygon(south),
  ]).unwrap()
  let query = @moons2.S2IntersectsQuery::new(idx)
  assert_eq(query.polygon_shape_ids(north), [0])
  assert_eq(query.polygon_shape_ids(south), [1])
}

///|
test "closed JSON vertex queries recognize date-line and pole aliases" {
  for
    (a, b) in [
      ("[180,5]", "[-180,5]"),
      ("[40,90]", "[-110,90]"),
      ("[90,-90]", "[30,-90]"),
    ] {
    let response = @moons2.api_shape_query(
      "{\"shapes\":[{\"type\":\"point\",\"coordinates\":" +
      a +
      "},{\"type\":\"polyline\",\"coordinates\":[" +
      a +
      ",[20,30]]}],\"queries\":[{\"type\":\"contains_point\",\"coordinates\":" +
      b +
      ",\"model\":\"closed\"},{\"type\":\"closest_edge\",\"coordinates\":" +
      b +
      "}]}",
    )
    assert_true(response.contains("\"shape_ids\":[0,1]"))
    assert_true(response.contains("\"distance_radians\":0}"))
  }
}
