///|
/// Independent distance reference. Parameterize a minor arc by rotation from
/// a towards b, clamp by the azimuth of the projected target and measure
/// angular separation by the half-angle identity. No index or chord helpers.
fn oracle_distance(
  q : @moons2.S2Point,
  a : @moons2.S2Point,
  b : @moons2.S2Point,
) -> Double {
  fn angle(x : @moons2.S2Point, y : @moons2.S2Point) -> Double {
    2.0 * @math.atan2(x.sub(y).norm(), x.add(y).norm())
  }
  if a == b {
    return angle(q, a)
  }
  let n = a.cross(b.sub(a)).normalize()
  let t = @math.atan2(q.dot(n.cross(a)), q.dot(a))
  if t > 0.0 && t < angle(a, b) {
    let foot = a.mul(@math.cos(t)).add(n.cross(a).mul(@math.sin(t)))
    return angle(q, foot)
  }
  Double::min(angle(q, a), angle(q, b))
}

///|
fn oracle_order(
  shapes : Array[@moons2.S2Shape],
  q : @moons2.S2Point,
) -> Array[(Double, Int32, Int32)] {
  let out = []
  for id, s in shapes {
    for j in 0..<s.num_edges() {
      let (a, b) = s.edge(j)
      out.push((oracle_distance(q, a, b), id, j))
    }
  }
  out.sort()
  out
}

///|
test "adaptive seeded mixed top-k agrees with independent rotating-arc reference" {
  let mut seed = 981733L
  fn draw() -> Double {
    seed = seed * 48271L % 2147483647L
    seed.to_double() / 2147483647.0
  }
  for scale in [1.0, 0.001] {
    fn center() -> (Double, Double) {
      ((draw() - 0.5) * 160.0 * scale, (draw() - 0.5) * 350.0 * scale)
    }
    let shapes = Array::makei(160, i => {
      let (lat, lng) = center()
      let a = shape_test_point(lat, lng)
      let r = scale * (0.15 + draw())
      fn ring(d : Double) -> @moons2.S2Loop {
        @moons2.S2Loop::from_lat_lng_degrees([
          (lat - d, lng - d),
          (lat - d, lng + d),
          (lat + d, lng + d),
          (lat + d, lng - d),
        ]).unwrap()
      }
      match i % 5 {
        0 =>
          @moons2.S2Shape::polygon(
            @moons2.S2Polygon::from_loops([ring(r), ring(r * 0.5)]).unwrap(),
          )
        1 =>
          @moons2.S2Shape::polyline([
            a,
            a,
            shape_test_point(lat + r, lng - r),
            shape_test_point(lat - r, lng),
          ]).unwrap()
        2 =>
          @moons2.S2Shape::polyline([
            a,
            shape_test_point(lat - r, lng + 25.0 * scale),
          ]).unwrap()
        _ => @moons2.S2Shape::point(a)
      }
    })
    shapes.push(shapes[0])
    shapes.push(shapes[1])
    let stream = @moons2.S2ShapeIndex::new().unwrap()
    let live = @moons2.S2ClosestEdgeQuery::new(stream)
    for s in shapes {
      stream.add(s).unwrap()
    }
    let batch = @moons2.S2ClosestEdgeQuery::new(
      @moons2.S2ShapeIndex::from_shapes(shapes).unwrap(),
    )
    let fixed = @moons2.S2ClosestEdgeQuery::new(
      @moons2.S2ShapeIndex::from_shapes(shapes, adaptive=false).unwrap(),
    )
    for i in 0..<40 {
      let (lat, lng) = center()
      let target = match i {
        0 => @moons2.S2Point::new(1, 1, 1).unwrap()
        1 => shape_test_point(90, 0)
        2 => shape_test_point(-90, 0)
        3 => shape_test_point(0, -180)
        4 => shape_test_point(0, 180)
        _ => shape_test_point(lat, lng)
      }
      let all = oracle_order(shapes, target)
      // A polar target can give two symmetric sides exactly the same
      // half-angle but one ULP apart in the public distance convention.
      // Check *both* the independent geometry and an exact full API sort.
      let precise = all.map(t => {
        let (a, b) = shapes[t.1].edge(t.2)
        (@moons2.point_to_edge_distance_radians(target, a, b), t.1, t.2)
      })
      precise.sort()
      let mut cut = 18
      while all[cut + 1].0 - all[cut].0 < 1.0e-10 {
        cut += 1
      }
      let threshold = (all[cut].0 + all[cut + 1].0) * 0.5
      for
        (k, lim) in [
          (1, @math.PI),
          (7, @math.PI),
          (21, threshold),
          (50, 0.02 * scale),
          (900, @math.PI),
        ] {
        let want = all.filter(e => e.0 <= lim)
        let hits = batch
          .find_closest(target, max_results=k, max_distance_radians=lim)
          .unwrap()
        assert_eq(hits.length(), Int32::min(k, want.length()))
        assert_eq(
          hits.length(),
          Int32::min(k, precise.filter(t => t.0 <= lim).length()),
        )
        for j, h in hits {
          let (d, id, e) = want[j]
          assert_eq(
            (h.distance_radians(), h.shape_id(), h.edge_id()),
            precise[j],
          )
          if (h.shape_id(), h.edge_id()) != (id, e) {
            // Only polar symmetry is ambiguous for this pinned corpus.
            assert_true(i == 1 || i == 2)
            let (a, b) = shapes[h.shape_id()].edge(h.edge_id())
            assert_true((oracle_distance(target, a, b) - d).abs() < 2.0e-14)
          }
          assert_true((h.distance_radians() - d).abs() < 2.0e-14)
        }
        assert_eq(
          live
          .find_closest(target, max_results=k, max_distance_radians=lim)
          .unwrap(),
          hits,
        )
        if i < 8 {
          assert_eq(
            fixed
            .find_closest(target, max_results=k, max_distance_radians=lim)
            .unwrap(),
            hits,
          )
        }
      }
    }
  }
}

///|
test "adaptive point leaves keep equal bounds, near ties and exact angular cutoffs" {
  let q = shape_test_point(0, 0)
  let mut state = 918771L
  fn draw() -> Double {
    state = state * 48271L % 2147483647L
    state.to_double() / 2147483647.0 - 0.5
  }
  for
    (center, spread) in [
      (0.0, 1.0e-7),
      (180.0, 1.0e-6),
      (90.0, 2.0),
      (0.0, 160.0),
    ] {
    let pts = Array::makei(411, _ => {
      shape_test_point(draw() * spread, center + draw() * spread)
    })
    let shapes = pts.map(p => @moons2.S2Shape::point(p))
    let idx = @moons2.S2ShapeIndex::from_shapes(shapes).unwrap()
    let query = @moons2.S2ClosestEdgeQuery::new(idx)
    for i in 0..<36 {
      let t = if i == 0 {
        q
      } else {
        shape_test_point(draw() * spread, draw() * spread)
      }
      let ranks = Array::makei(pts.length(), j => {
        let p = pts[j]
        let d = if t.dot(p) < 0 {
          @math.atan2(t.cross(p).norm(), t.dot(p))
        } else {
          2.0 * @math.asin(0.5 * t.sub(p).norm())
        }
        (d, j)
      })
      ranks.sort()
      for k in [1, 3, 12] {
        let d = ranks[k - 1].0
        let below = (d.reinterpret_as_uint64() - 1UL).reinterpret_as_double()
        let above = (d.reinterpret_as_uint64() + 1UL).reinterpret_as_double()
        for limit in [below, d, above] {
          let hits = query
            .find_closest(t, max_results=k, max_distance_radians=limit)
            .unwrap()
          let wanted = ranks.filter(r => r.0 <= limit)
          assert_eq(hits.length(), Int32::min(k, wanted.length()))
          for j, h in hits {
            assert_eq((h.distance_radians(), h.shape_id()), ranks[j])
            assert_true(
              (oracle_distance(t, pts[h.shape_id()], pts[h.shape_id()]) -
              ranks[j].0).abs() <
              2.0e-14,
            )
          }
        }
      }
    }
  }
  // Positive longitudes have lower IDs but the negative child is visited first.
  let shapes = Array::makei(128, i => {
    @moons2.S2Shape::point(shape_test_point(0, if i < 64 { 1.0 } else { -1.0 }))
  })
  let query = @moons2.S2ClosestEdgeQuery::new(
    @moons2.S2ShapeIndex::from_shapes(shapes).unwrap(),
  )
  assert_eq(query.find_closest(q).unwrap()[0].shape_id(), 0)
  assert_eq(
    query.find_closest(q, max_results=3).unwrap().map(h => h.shape_id()),
    [0, 1, 2],
  )
}

///|
test "adaptive point winner never ranks by rounded chord four, including scan and split paths" {
  let q = shape_test_point(0, 0)
  let near = shape_test_point(0, 179.9999995)
  let anti = shape_test_point(0, 180)
  let d = @math.atan2(near.y, near.x)
  let below = (d.reinterpret_as_uint64() - 1UL).reinterpret_as_double()
  let above = (d.reinterpret_as_uint64() + 1UL).reinterpret_as_double()
  for n in [2, 512] {
    let shapes = Array::make(n, @moons2.S2Shape::point(anti))
    shapes[n - 1] = @moons2.S2Shape::point(near)
    let idx = @moons2.S2ShapeIndex::from_shapes(shapes).unwrap()
    let query = @moons2.S2ClosestEdgeQuery::new(idx)
    for limit in [d, above, @math.PI] {
      let (got, stats) = query
        .find_closest_with_stats(q, max_distance_radians=limit)
        .unwrap()
      assert_eq(got.length(), 1)
      assert_eq((got[0].shape_id(), got[0].distance_radians()), (n - 1, d))
      assert_eq(stats.mode, if n == 2 { "scan" } else { "tree" })
      if n > 2 {
        assert_true(stats.splits > 0)
      }
    }
    assert_eq(query.find_closest(q, max_distance_radians=below).unwrap(), [])
    assert_eq(query.find_closest(q, max_distance_radians=0).unwrap(), [])
    idx.add(@moons2.S2Shape::point(shape_test_point(0, -179.9999995))).unwrap()
    assert_eq(
      query
      .find_closest(q, max_results=n + 5, max_distance_radians=d)
      .unwrap()
      .map(h => h.shape_id()),
      [n - 1, n],
    )
  }
}

///|
test "adaptive updates across split and merge boundaries retain ties and exact nonpoint cutoffs" {
  let idx = @moons2.S2ShapeIndex::new(cell_level=0, max_cells_per_shape=1).unwrap()
  let q = shape_test_point(0, 0)
  let query = @moons2.S2ClosestEdgeQuery::new(idx)
  let contains = @moons2.S2ContainsPointQuery::new(idx, model=Closed)
  assert_eq(query.find_closest(q).unwrap(), [])
  let a = shape_test_point(0, 1.0e-10)
  let d = 2.0 * @math.asin(q.sub(a).norm() * 0.5)
  let below = (d.reinterpret_as_uint64() - 1UL).reinterpret_as_double()
  let above = (d.reinterpret_as_uint64() + 1UL).reinterpret_as_double()
  idx.add(@moons2.S2Shape::point(a)).unwrap()
  for i in 1..<380 {
    let p = shape_test_point(0, (1 + i % 30).to_double())
    idx.add(@moons2.S2Shape::point(p)).unwrap()
    assert_eq(
      query.find_closest(q, max_distance_radians=d).unwrap()[0].shape_id(),
      0,
    )
    assert_eq(query.find_closest(q, max_distance_radians=below).unwrap(), [])
  }
  let invalid = @moons2.S2Point::from_raw(0, 0, 2)
  assert_eq(
    idx.add(@moons2.S2Shape::point(invalid)),
    Err(@moons2.NonUnitVector),
  )
  assert_eq(idx.shape_count(), 380)
  assert_true(query.find_closest(invalid) is Err(@moons2.InvalidCoordinates))
  assert_true(
    query.find_closest(q, max_results=0) is Err(@moons2.InvalidCoordinates),
  )
  assert_true(
    query.find_closest(q, max_distance_radians=-1.0)
    is Err(@moons2.InvalidCoordinates),
  )
  idx
  .add(@moons2.S2Shape::polyline([a, a, shape_test_point(0, 1), a]).unwrap())
  .unwrap()
  for lim in [d, above] {
    let h = query
      .find_closest(q, max_results=6, max_distance_radians=lim)
      .unwrap()
    assert_eq(h.map(r => (r.shape_id(), r.edge_id())), [
      (0, 0),
      (380, 0),
      (380, 1),
      (380, 2),
    ])
    assert_true(h.all(r => r.distance_radians() == d))
  }
  assert_eq(
    query.find_closest(q, max_results=3, max_distance_radians=below).unwrap(),
    [],
  )
  idx.add(@moons2.S2Shape::point(q)).unwrap()
  idx.add(@moons2.S2Shape::polyline([a, q, q, a]).unwrap()).unwrap()
  assert_eq(contains.shape_ids(q), [381, 382])
  let hits = query
    .find_closest(q, max_results=3, max_distance_radians=0)
    .unwrap()
  assert_eq(hits.map(r => (r.shape_id(), r.edge_id())), [
    (381, 0),
    (382, 0),
    (382, 1),
  ])
  assert_eq(query.find_closest(q, max_results=3).unwrap(), hits)
}

///|
test "adaptive JSON keeps shape and query budgets and validates the fixed switch" {
  let p = "{\"type\":\"point\",\"coordinates\":[180,0]}"
  let near = "{\"type\":\"point\",\"coordinates\":[179.9999995,0]}"
  let q = "{\"type\":\"closest_edge\",\"coordinates\":[0,0],\"max_distance_radians\":3.14159264922647}"
  fn request(n : Int32, m : Int32, attr : String) -> String {
    let shapes = Array::make(n - 1, p)
    shapes.push(near)
    @moons2.api_shape_query(
      "{" +
      attr +
      "\"shapes\":[" +
      shapes.join(",") +
      "],\"queries\":[" +
      Array::make(m, q).join(",") +
      "]}",
    )
  }
  let result = request(256, 256, "")
  assert_true(result.contains("\"shape_id\":255"))
  assert_eq(result, request(256, 256, "\"adaptive\":false,"))
  assert_eq(result, request(256, 256, "\"adaptive\":true,"))
  assert_true(request(257, 1, "").contains("ResourceLimit"))
  assert_true(request(1, 257, "").contains("ResourceLimit"))
  for
    field in [
      "\"adaptive\":1,", "\"adaptive\":null,", "\"max_cells_per_shape\":257,", "\"cell_level\":31,",
    ] {
    assert_true(request(1, 1, field).contains("\"ok\":false"))
  }
}
