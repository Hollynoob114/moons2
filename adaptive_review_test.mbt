///|
test "exact arc zero stays ahead of distinct positive heights and degenerate points" {
  let x = @moons2.S2Point::from_raw(1, 0, 0)
  let y = @moons2.S2Point::from_raw(0, 1, 0)
  let line = @moons2.S2Shape::polyline([x, y]).unwrap()
  for i in 1..<90 {
    let p = shape_test_point(0, i.to_double())
    assert_eq(@moons2.point_to_edge_distance(p, x, y).length2, 0.0)
    assert_eq(@moons2.point_to_edge_distance_radians(p, y, x), 0.0)
    for h in [1.0e-17, -1.0e-17, 1.0e-170] {
      let above = @moons2.S2Point::from_raw(p.x, p.y, h)
      assert_eq(@moons2.point_to_edge_distance_radians(above, x, y), h.abs())
      assert_true(@moons2.point_to_edge_distance(above, x, y).length2 > 0)
    }
  }
  let p = shape_test_point(0, 3)
  let displaced = shape_test_point(1.0e-15, 3)
  let tiny = @moons2.S2Point::from_raw(1, 1.0e-170, 0)
  assert_eq(x.angle(tiny), 1.0e-170)
  assert_true(@moons2.S1ChordAngle::between_points(x, tiny).length2 > 0)
  for adaptive in [true, false] {
    let idx = @moons2.S2ShapeIndex::new(adaptive~).unwrap()
    let query = @moons2.S2ClosestEdgeQuery::new(idx)
    idx.add(line).unwrap()
    idx.add(@moons2.S2Shape::point(displaced)).unwrap()
    idx.add(@moons2.S2Shape::point(tiny)).unwrap()
    idx.add(@moons2.S2Shape::polyline([tiny, tiny]).unwrap()).unwrap()
    idx.add(@moons2.S2Shape::point(x)).unwrap()
    for round in 0..<2 {
      let top = query.find_closest(p, max_results=2).unwrap()
      assert_eq(top.map(h => h.shape_id()), [0, 1])
      assert_eq(top[0].distance_radians(), 0.0)
      assert_true(top[1].distance_radians() > 0)
      assert_eq(
        query.find_closest(p, max_distance_radians=0).unwrap().length(),
        1,
      )
      for
        (limit, ids) in [
          (0.0, [0, 4]),
          (
            (1.0e-170.reinterpret_as_uint64() - 1UL).reinterpret_as_double(),
            [0, 4],
          ),
          (1.0e-170, [0, 4, 2, 3]),
        ] {
        assert_eq(
          query
          .find_closest(x, max_results=8, max_distance_radians=limit)
          .unwrap()
          .map(h => h.shape_id()),
          ids,
        )
      }
      if round == 0 {
        for i in 0..<80 {
          idx
          .add(@moons2.S2Shape::point(shape_test_point(50, i.to_double())))
          .unwrap()
        }
      }
    }
  }
  // Exact inclined plane y=z. The next representable offset is not on it.
  let b = @moons2.S2Point::new(0, 1, 1).unwrap()
  let mid = @moons2.S2Point::new(1, 1, 1).unwrap()
  let shifted = @moons2.S2Point::from_raw(
    mid.x,
    mid.y,
    (mid.z.reinterpret_as_uint64() + 1UL).reinterpret_as_double(),
  )
  assert_eq(@moons2.point_to_edge_distance_radians(mid, x, b), 0.0)
  assert_true(@moons2.point_to_edge_distance_radians(shifted, x, b) > 0)
  assert_true(@moons2.point_to_edge_distance_radians(mid.neg(), x, b) > 1)
}

///|
test "right angles are inclusive exactly across leaves, degenerate and ordinary arcs" {
  let q = @moons2.S2Point::from_raw(0, 0, 1)
  let a = shape_test_point(0, 0)
  let b = shape_test_point(0, 46.5)
  let right = @math.PI / 2.0
  let prev = (right.reinterpret_as_uint64() - 1UL).reinterpret_as_double()
  let next = (right.reinterpret_as_uint64() + 1UL).reinterpret_as_double()
  for adaptive in [true, false] {
    let idx = @moons2.S2ShapeIndex::new(adaptive~).unwrap()
    let query = @moons2.S2ClosestEdgeQuery::new(idx)
    idx.add(@moons2.S2Shape::point(a)).unwrap()
    idx.add(@moons2.S2Shape::point(b)).unwrap()
    for stage in 0..<3 {
      let ids = if stage == 2 { [0, 1, 102, 102] } else { [0, 1] }
      assert_eq(query.find_closest(q).unwrap()[0].shape_id(), 0)
      assert_eq(
        query.find_closest(q, max_results=5, max_distance_radians=prev).unwrap(),
        [],
      )
      for limit in [right, next] {
        let h = query
          .find_closest(q, max_results=5, max_distance_radians=limit)
          .unwrap()
        assert_eq(h.map(r => r.shape_id()), ids)
        assert_true(h.all(r => r.distance_radians() == right))
      }
      if stage == 0 {
        for i in 0..<100 {
          idx
          .add(@moons2.S2Shape::point(shape_test_point(-35, i.to_double())))
          .unwrap()
        }
      } else if stage == 1 {
        idx.add(@moons2.S2Shape::polyline([a, a, b]).unwrap()).unwrap()
      }
    }
  }
}

///|
test "closed cell contacts at face seams corners and descendants do not widen point lookup" {
  let points = []
  for f in 0..<6 {
    let face = @moons2.S2Cell::from_face(f)
    for k in 0..<4 {
      points.push(face.get_vertex(k))
      points.push(
        face.get_vertex(k).add(face.get_vertex((k + 1) % 4)).normalize(),
      )
    }
    points.push(face.get_center())
  }
  // Unequal UV offsets exercise both directions of non-central grid lines.
  for i in 0..<18 {
    let p = shape_test_point(-76 + 9 * i.to_double(), -170 + 19 * i.to_double())
    let cell = @moons2.S2Cell::from_id(
      @moons2.S2CellId::from_point(p).parent([3, 12, 30][i % 3]),
    )
    points.push(cell.get_vertex(i % 4))
  }
  for level in [0, 1, 12, 30] {
    let index = @moons2.S2ShapeIndex::new(
      cell_level=level,
      max_cells_per_shape=1,
    ).unwrap()
    let region = @moons2.S2IntersectsQuery::new(index)
    let closed = @moons2.S2ContainsPointQuery::new(index, model=Closed)
    for p in points {
      index.add(@moons2.S2Shape::point(p)).unwrap()
    }
    for i, p in points {
      let owner = @moons2.S2CellId::from_point(p)
      let primary = index.candidate_shape_ids_for_point(p)
      assert_true(primary.contains(i))
      for id in primary {
        assert_eq(
          @moons2.S2CellId::from_point(points[id]).parent(level),
          owner.parent(level),
        )
      }
      assert_true(closed.shape_ids(p).contains(i))
      for l in [0, 1, 3, 8, 12, 30] {
        let key = owner.parent(l)
        let cells = key.all_neighbors(l)
        cells.push(key)
        for other in cells {
          let cell = @moons2.S2Cell::from_id(other)
          if cell.contains_point(p) {
            let hits = region.region_shape_ids(cell)
            assert_true(hits.contains(i))
            for j in 1..<hits.length() {
              assert_true(hits[j] > hits[j - 1])
            }
          }
        }
      }
    }
  }
}

///|
test "far great circles and mixed coincident leaves prune without losing IDs" {
  let target = shape_test_point(60, 0)
  let shapes = Array::makei(1200, i => {
    let r = 75.0 - i.to_double() / 1200.0
    @moons2.S2Shape::polyline([shape_test_point(0, -r), shape_test_point(0, r)]).unwrap()
  })
  shapes.push(@moons2.S2Shape::point(target))
  let index = @moons2.S2ShapeIndex::from_shapes(shapes).unwrap()
  let q = @moons2.S2ClosestEdgeQuery::new(index)
  let (nearest, stats) = q.find_closest_with_stats(target).unwrap()
  assert_eq(nearest[0].shape_id(), 1200)
  assert_true(stats.edges_tested < 10 && stats.nodes_visited < 32)
  let ties = q
    .find_closest(shape_test_point(0, 3), max_results=4, max_distance_radians=0)
    .unwrap()
  assert_eq(ties.map(h => h.shape_id()), [0, 1, 2, 3])
  let points = Array::make(5000, @moons2.S2Shape::point(target))
  let stream = @moons2.S2ShapeIndex::from_shapes(points).unwrap()
  let live = @moons2.S2ClosestEdgeQuery::new(stream)
  for i in 0..<10 {
    stream.add(shapes[i]).unwrap()
    points.push(shapes[i])
    for
      query in [
        live,
        @moons2.S2ClosestEdgeQuery::new(
          @moons2.S2ShapeIndex::from_shapes(points).unwrap(),
        ),
      ] {
      let (h, s) = query.find_closest_with_stats(target).unwrap()
      assert_eq((h[0].shape_id(), s.edges_tested), (0, 1))
      assert_eq(
        query
        .find_closest(target, max_results=5, max_distance_radians=0)
        .unwrap()
        .map(r => r.shape_id()),
        [0, 1, 2, 3, 4],
      )
    }
  }
}

///|
test "coordinate poles retain right angles and closed candidates stay local" {
  let idx = @moons2.S2ShapeIndex::new().unwrap()
  let a = shape_test_point(0, 0)
  let b = shape_test_point(0, 46.5)
  for lat in [90.0, -90.0] {
    let q = shape_test_point(lat, 0)
    assert_eq(@moons2.point_to_edge_distance_radians(q, a, a), @math.PI / 2)
    assert_eq(@moons2.point_to_edge_distance_radians(q, b, b), @math.PI / 2)
  }
  let region = @moons2.S2IntersectsQuery::new(idx)
  for i in 0..<5000 {
    idx
    .add(
      @moons2.S2Shape::point(shape_test_point(0, 160.0 + i.to_double() * 0.001)),
    )
    .unwrap()
  }
  idx.add(@moons2.S2Shape::point(a)).unwrap()
  for child in @moons2.S2CellId::from_point(a).parent(1).all_neighbors(1) {
    let c = @moons2.S2Cell::from_id(child)
    if c.contains_point(a) {
      assert_eq(region.region_shape_ids(c), [5000])
    }
  }
}
