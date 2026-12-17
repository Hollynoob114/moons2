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

///|
test "compact geodesic line covers prune distant lines even on the same face" {
  let index = S2ShapeIndex::new(cell_level=10, max_cells_per_shape=16).unwrap()
  for i = 0; i < 121; i = i + 1 {
    let p = grid_point(i)
    let q = p.add(p.ortho().mul(0.002)).normalize()
    let line = S2Shape::polyline([p, q]).unwrap()
    index.add(line).unwrap()
    let mid = p.add(q).normalize()
    assert_true(S2Region::get_cap_bound(line).contains_point(mid))
    assert_true(S2Region::get_rect_bound(line).contains_point(mid))
    assert_true(!S2Region::get_cap_bound(line).is_full())
    assert_true(!S2Region::get_rect_bound(line).is_full())
    assert_true(!S2Region::may_intersect(line, S2Cell::from_face(4)))
    assert_true(S2Region::get_cell_union_bound(line).length() <= 4)
    assert_true(index.shape_cells[i].length() <= 16)
    assert_true(index.candidate_shape_ids_for_point(mid).contains(i))
  }
  assert_eq(index.candidate_shape_ids_for_point(grid_point(60)), [60])
  let cap = S2Cap::from_center_angle(grid_point(60), S1Angle::from_degrees(0.3))
  assert_eq(index.candidate_shape_ids(cap), [60])
}

///|
test "polyline endpoints and interior samples survive cell seams and the dateline" {
  for
    path in [
      [(0.0, 44.0), (0.0, 46.0), (2.0, 46.0)],
      [(10.0, 179.5), (10.0, -179.5)],
      [(85.0, 0.0), (85.0, 180.0)],
      [(0.0, -42.0), (0.0, 42.0)],
      [(20.0, 50.0), (20.0, 50.0)],
      [(30.0, 45.0)],
    ] {
    let points = path.map(pair => {
      S2LatLng::from_degrees(pair.0, pair.1).to_point()
    })
    let line = S2Shape::polyline(points).unwrap()
    let idx = S2ShapeIndex::from_shapes([line], cell_level=14).unwrap()
    assert_true(idx.shape_cells[0].length() > 0)
    for p in points {
      assert_eq(idx.candidate_shape_ids_for_point(p), [0])
    }
    for j = 1; j < points.length(); j = j + 1 {
      for k = 1; k < 100; k = k + 1 {
        let p = points[j - 1]
          .mul((100 - k).to_double())
          .add(points[j].mul(k.to_double()))
          .normalize()
        assert_eq(idx.candidate_shape_ids_for_point(p), [0])
      }
    }
  }
}

///|
test "antipodes rejected before indexing, nearly antipodal lines allowed" {
  let x = grid_point(60)
  for anti in [x.neg(), S2LatLng::from_degrees(0.0, 180.0).to_point()] {
    assert_eq(
      S2Shape::polyline([grid_point(1), x, anti]),
      Err(AntipodalEdge(1)),
    )
  }
  let near = S2Point::new(-1.0, 5.0e-15, 0.0).unwrap()
  let idx = S2ShapeIndex::from_shapes([S2Shape::polyline([x, near]).unwrap()]).unwrap()
  assert_eq(
    idx.candidate_shape_ids_for_point(S2Point::from_raw(0.0, 1.0, 0.0)),
    [0],
  )
  assert_eq(
    idx.add(S2Shape::point(S2Point::from_raw(0.0, 0.0, 0.0))),
    Err(NonUnitVector),
  )
  assert_eq(idx.shape_count(), 1)
}

///|
test "unbounded nearest uses the occupied tree, shrinks k and skips distant shapes" {
  let idx = S2ShapeIndex::new().unwrap()
  for i = 0; i < 121; i = i + 1 {
    let p = grid_point(i)
    idx.add(S2Shape::point(p)).unwrap()
    idx
    .add(
      S2Shape::polyline([p, p.add(p.ortho().mul(0.001)).normalize()]).unwrap(),
    )
    .unwrap()
  }
  let (hits, visited) = search_closest(idx, grid_point(60), 2, @math.PI)
  assert_eq(hits.map(r => r.shape_id), [120, 121])
  assert_eq(visited, 2)
  let (none, accessed) = search_closest(idx, grid_point(60).neg(), 2, 0.01)
  assert_eq(none, [])
  assert_eq(accessed, 0)
}

///|
test "closest agrees with an exhaustive edge sort for mixed levels, ties and inclusive limits" {
  let shapes : Array[S2Shape] = []
  for i = 0; i < 90; i = i + 1 {
    let p = S2LatLng::from_degrees(
      (i * 47 % 175 - 87).to_double(),
      (i * 103 % 360 - 180).to_double(),
    ).to_point()
    shapes.push(S2Shape::point(p))
    if i % 5 == 0 {
      shapes.push(
        S2Shape::polyline([p, grid_point(i), grid_point(i + 1)]).unwrap(),
      )
    }
  }
  let zero = grid_point(60)
  shapes.push(S2Shape::point(zero))
  shapes.push(S2Shape::point(zero))
  shapes.push(
    S2Shape::polygon(
      S2Polygon::from_oriented_lat_lng_degrees([
        [(-6.0, 175.0), (-6.0, -175.0), (6.0, -175.0), (6.0, 175.0)],
        [(-1.0, 179.0), (1.0, 179.0), (1.0, -179.0), (-1.0, -179.0)],
      ]).unwrap(),
    ),
  )
  shapes.push(S2Shape::polygon(S2Polygon::empty()))
  shapes.push(S2Shape::polygon(S2Polygon::from_loop(S2Loop::full())))
  for level in [0, 9, 30] {
    let idx = S2ShapeIndex::from_shapes(
      shapes,
      cell_level=level,
      max_cells_per_shape=12,
    ).unwrap()
    let query = S2ClosestEdgeQuery::new(idx)
    for i = 0; i < 20; i = i + 1 {
      let target = match i {
        0 => zero
        1 => zero.neg()
        2 => S2Point::from_raw(0.0, 0.0, 1.0)
        3 => S2Point::new(1.0, 1.0, 1.0).unwrap()
        4 => S2LatLng::from_degrees(0.0, 179.9).to_point()
        _ =>
          S2LatLng::from_degrees(
            (i * 61 % 177 - 88).to_double(),
            (i * 83 % 360 - 180).to_double(),
          ).to_point()
      }
      let brute : Array[(Double, Int32, Int32)] = []
      for id, shape in shapes {
        for edge = 0; edge < shape.num_edges(); edge = edge + 1 {
          let (a, b) = shape.edge(edge)
          let chord = point_to_edge_distance(target, a, b)
          // For obtuse distances the chord loses precision. Recompute both
          // endpoint angles independently of the indexed query.
          let distance = if chord.length2 > 2.0 {
            Double::min(target.angle(a), target.angle(b))
          } else {
            chord.radians()
          }
          brute.push((distance, id, edge))
        }
      }
      brute.sort()
      for
        (k, limit) in [
          (1, @math.PI),
          (9, @math.PI),
          (4, 0.0),
          (5, brute[2].0),
          (200, 0.6),
          (200, @math.PI),
        ] {
        let got = query
          .find_closest(target, max_results=k, max_distance_radians=limit)
          .unwrap()
        let expected = brute.filter(entry => entry.0 <= limit)
        assert_eq(got.length(), Int32::min(k, expected.length()))
        for j, r in got {
          assert_eq((r.distance_radians, r.shape_id, r.edge_id), expected[j])
        }
      }
    }
  }
}
