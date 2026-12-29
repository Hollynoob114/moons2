///|
fn dense_sample(i : Int32) -> S2Point {
  S2LatLng::from_degrees(
    23.123 + (i / 100).to_double() * 0.000001,
    113.321 + (i % 100).to_double() * 0.000001,
  ).to_point()
}

///|
priv struct NestedQuery {
  idx : S2ShapeIndex
  query : S2ClosestEdgeQuery
  p : S2Point
  mut calls : Int32
}

///|
impl S2Region for NestedQuery with fn contains_point(self, p) {
  self.p == p
}

///|
impl S2Region for NestedQuery with fn contains_cell(_self, _cell) {
  false
}

///|
impl S2Region for NestedQuery with fn may_intersect(self, cell) {
  // Execute other queries while an outer region enumeration is in progress.
  let nearest = self.query.find_closest(self.p).unwrap()
  let inner = self.idx.candidate_shape_ids(S2Shape::point(self.p))
  if nearest[0].shape_id != 60 || inner != [60] {
    abort("nested query state")
  }
  self.calls += 1
  cell.contains_point(self.p)
}

///|
impl S2Region for NestedQuery with fn get_cap_bound(self) {
  S2Cap::from_point(self.p)
}

///|
impl S2Region for NestedQuery with fn get_rect_bound(self) {
  S2LatLngRect::from_point(S2LatLng::from_point(self.p))
}

///|
impl S2Region for NestedQuery with fn get_cell_union_bound(self) {
  [S2CellId::from_face(S2CellId::from_point(self.p).face())]
}

///|
test "adaptive nested region lookup uses call-local state after rejected updates" {
  let idx = S2ShapeIndex::new().unwrap()
  let query = S2ClosestEdgeQuery::new(idx)
  let p = grid_point(60)
  let region : NestedQuery = { idx, query, p, calls: 0, }
  for i in 0..<121 {
    idx.add(S2Shape::point(grid_point(i))).unwrap()
  }
  let (hits, stats) = query.find_closest_with_stats(p).unwrap()
  hits.clear()
  let invalid = S2Point::from_raw(@double.infinity, 0, 1)
  assert_eq(idx.add(S2Shape::point(invalid)), Err(NonFiniteValue))
  assert_eq(idx.candidate_shape_ids_for_point(invalid), [])
  assert_eq(
    query.find_closest(p, max_distance_radians=@double.infinity),
    Err(InvalidCoordinates),
  )
  assert_eq(idx.candidate_shape_ids(region), [60])
  assert_true(region.calls > 0)
  let (again, counters) = query.find_closest_with_stats(p).unwrap()
  assert_eq(again[0].shape_id, 60)
  assert_eq(stats, counters)
}

///|
test "adaptive load splits one fixed bucket, bounds work and keeps every ID" {
  let shapes = Array::makei(5000, i => S2Shape::point(dense_sample(i)))
  let index = S2ShapeIndex::from_shapes(shapes).unwrap()
  let fixed = S2ShapeIndex::from_shapes(shapes, adaptive=false).unwrap()
  let tree = index.nearest.unwrap()
  assert_eq(index.cell_level(), 12)
  assert_eq(index.covering_buckets.length(), 1)
  assert_eq(tree.roots.length(), 1)
  assert_eq(tree.blocks.length(), 5000)
  let ids = tree.blocks.map(b => b.id)
  ids.sort()
  assert_eq(ids, Array::makei(5000, i => i))
  let query = S2ClosestEdgeQuery::new(index)
  let old = S2ClosestEdgeQuery::new(fixed)
  for i in [0, 1, 32, 2500, 3210, 4999] {
    let p = dense_sample(i)
    let (hits, s) = query.find_closest_with_stats(p).unwrap()
    assert_eq(s.mode, "tree")
    assert_true(s.splits > 0 && s.max_leaf_blocks <= 32)
    assert_true(s.nodes_visited > 0 && s.edges_tested < 500)
    assert_eq((hits[0].shape_id, hits[0].distance_radians), (i, 0.0))
    let (reference, f) = old.find_closest_with_stats(p).unwrap()
    assert_eq(f.mode, "fixed")
    assert_eq(f.edges_tested, 5000)
    assert_eq(hits, reference)
  }
  let (_, stats) = query
    .find_closest_with_stats(dense_sample(0), max_results=5001)
    .unwrap()
  assert_eq((stats.mode, stats.edges_tested), ("scan", 5000))
}

///|
test "adaptive repeated inserts stop on identical centers and bounded depth under skew" {
  let index = S2ShapeIndex::new().unwrap()
  let q = grid_point(60)
  let live = S2ClosestEdgeQuery::new(index)
  for i in 0..<16384 {
    index.add(S2Shape::point(q)).unwrap()
    if i == 31 || i == 32 || i % 257 == 0 {
      let (h, stats) = live.find_closest_with_stats(q).unwrap()
      assert_eq(h[0].shape_id, 0)
      assert_eq(stats.splits, 0)
      assert_true(stats.edges_tested <= 64)
    }
  }
  let tree = index.nearest.unwrap()
  assert_true(tree.roots.length() <= 16)
  assert_eq(tree.blocks.length(), 16384)
  assert_eq(live.find_closest(q, max_results=5).unwrap().map(h => h.shape_id), [
    0, 1, 2, 3, 4,
  ])
  let mut y = 0.5
  for _ in 0..<128 {
    index.add(S2Shape::point(S2Point::new(1, y, 0).unwrap())).unwrap()
    y = y * 0.5
  }
  let rebuilt = S2ShapeIndex::from_shapes(index.shapes).unwrap()
  fn check(n : EdgeNode, depth : Int32) -> Unit raise {
    assert_true(depth <= 32)
    if n.children is Some((a, b)) {
      assert_eq((a.begin, a.end, b.end), (n.begin, b.begin, n.end))
      assert_true(a.begin < a.end && b.begin < b.end)
      check(a, depth + 1)
      check(b, depth + 1)
    }
  }
  let root = rebuilt.nearest.unwrap().roots[0]
  check(root, 0)
  assert_eq(root.splits, 32)
  assert_eq(
    live.find_closest(q, max_results=9).unwrap(),
    S2ClosestEdgeQuery::new(rebuilt).find_closest(q, max_results=9).unwrap(),
  )
}

///|
test "adaptive long arc boxes contain curved interiors and do not multiply edge storage" {
  // The 17th edge is over the small-set threshold, but five short blocks
  // would fit in an update tail. Even streaming builds must have a root.
  let short = S2ShapeIndex::new().unwrap()
  let live = S2ClosestEdgeQuery::new(short)
  short.add(S2Shape::polyline(Array::makei(17, dense_sample)).unwrap()).unwrap()
  let (_, before) = live.find_closest_with_stats(dense_sample(0)).unwrap()
  assert_eq((before.mode, before.edges_tested), ("scan", 16))
  short
  .add(S2Shape::polyline([dense_sample(16), dense_sample(17)]).unwrap())
  .unwrap()
  let (now, after) = live.find_closest_with_stats(dense_sample(17)).unwrap()
  assert_eq((after.mode, after.nodes_visited, now[0].shape_id), ("tree", 1, 1))
  let q = S2Point::from_raw(1, 0, 0)
  let line = S2Shape::polyline([
    S2LatLng::from_degrees(0, -80).to_point(),
    S2LatLng::from_degrees(0, 80).to_point(),
    S2LatLng::from_degrees(0, -100.0000005).to_point(),
    S2LatLng::from_degrees(86, 180).to_point(),
    S2LatLng::from_degrees(86, 0).to_point(),
  ]).unwrap()
  let shapes = Array::makei(150, i => S2Shape::point(dense_sample(i)))
  shapes.push(line)
  let index = S2ShapeIndex::from_shapes(
    shapes,
    cell_level=7,
    max_cells_per_shape=8,
  ).unwrap()
  let tree = index.nearest.unwrap()
  let mut total = 0
  for block in tree.blocks {
    total += block.count
    if block.id != 150 {
      continue
    }
    for j in 0..<block.count {
      let (a, b) = line.edge(block.edge_id + j)
      for m in 0..<41 {
        let p = a
          .mul((40 - m).to_double())
          .add(b.mul(m.to_double()))
          .normalize()
        assert_eq(block.bounds.lower(p), 0.0)
        assert_true(index.candidate_shape_ids_for_point(p).contains(150))
      }
    }
  }
  assert_eq(total, 154)
  assert_true(tree.blocks.length() <= 154)
  let hits = S2ClosestEdgeQuery::new(index)
    .find_closest(q, max_distance_radians=0)
    .unwrap()
  assert_eq((hits[0].shape_id, hits[0].edge_id), (150, 0))
}

///|
test "adaptive mixed query objects see added holes, vertices and both ancestor directions" {
  let idx = S2ShapeIndex::new(cell_level=10, max_cells_per_shape=12).unwrap()
  let live = S2IntersectsQuery::new(idx)
  let closed = S2ContainsPointQuery::new(idx, model=Closed)
  let opened = S2ContainsPointQuery::new(idx, model=Open)
  let near = S2ClosestEdgeQuery::new(idx)
  fn ring(d : Double) -> S2Loop {
    S2Loop::from_lat_lng_degrees([(-d, -d), (-d, d), (d, d), (d, -d)]).unwrap()
  }
  let hole = ring(2)
  let donut = S2Polygon::from_loops([ring(6), hole]).unwrap()
  let inner = S2Polygon::from_loop(ring(1))
  let vertex = hole.vertex(0)
  let center = grid_point(60)
  for i in 0..<150 {
    idx.add(S2Shape::point(dense_sample(i))).unwrap()
  }
  assert_eq(live.polygon_shape_ids(donut), [])
  idx.add(S2Shape::polygon(donut)).unwrap()
  idx.add(S2Shape::point(center)).unwrap()
  idx.add(S2Shape::polyline([vertex, center, vertex]).unwrap()).unwrap()
  idx.add(S2Shape::polygon(donut)).unwrap()
  assert_eq(closed.shape_ids(vertex), [150, 152, 153])
  assert_eq(opened.shape_ids(vertex), [])
  assert_eq(closed.shape_ids(center), [151, 152])
  assert_eq(live.polygon_shape_ids(inner), [151, 152])
  assert_eq(live.polygon_shape_ids(donut), [150, 153])
  assert_eq(
    near
    .find_closest(vertex, max_results=6, max_distance_radians=0)
    .unwrap()
    .map(h => h.shape_id),
    [150, 150, 152, 152, 153, 153],
  )
  for id in 0..<idx.shape_count() {
    let cells = idx.shape_cells[id]
    assert_true(cells.length() <= 12 && cells.all(c => c.level() <= 10))
  }
  for region in [donut, inner, S2Polygon::from_loop(S2Loop::full())] {
    let candidates = idx.candidate_shape_ids(region)
    let wanted = []
    for id, s in idx.shapes {
      if shape_intersects_polygon(s, region) {
        assert_true(candidates.contains(id))
        wanted.push(id)
      }
    }
    assert_eq(live.polygon_shape_ids(region), wanted)
  }
}

///|
test "indexed line covers match checked best-first refinement, including ties" {
  for face in 0..<NUM_FACES {
    fn point(u : Double, v : Double) -> S2Point {
      face_uv_to_xyz(face, u, v).normalize()
    }
    let corner = point(1, 1)
    let center = point(0, 0)
    for
      path in [
        [corner, corner],
        [point(1, -1), corner, point(-1, 1)],
        [point(1.0 + 1.0e-15, -0.5), point(1.0 - 1.0e-15, 0.75)],
        [point(-0.75, 0), center, point(0.75, 0)],
        [point(0.25, 0.3), point(2, -1), point(0.25, 0.31), point(-2, 2)],
        [center, face_uv_to_xyz((face + 1) % 6, 0, 0), center.neg()],
      ] {
      let shape = S2Shape::polyline(path).unwrap()
      for level in [0, 1, 5, 12, 30] {
        for budget in [1, 3, 4, 7, 16, 32] {
          let coverer = S2RegionCoverer::new(
            CovererOptions::default(max_level=level, max_cells=budget),
          ).unwrap()
          let reference = coverer.get_covering_checked(shape).unwrap()
          assert_eq(index_line_cover(path, level, budget), Some(reference))
        }
      }
    }
  }
}

///|
test "batch and live indexes post each id exactly once at every strict ancestor" {
  let p = S2Point::from_raw(1, 0, 0)
  let line = S2Shape::polyline([
    p,
    S2Point::from_raw(0, 1, 0),
    S2Point::from_raw(0, 0, 1),
    p,
  ]).unwrap()
  let near = S2Shape::polyline([p, S2Point::new(-1, 1.0e-10, 0).unwrap()]).unwrap()
  let shapes = [line, S2Shape::point(p), near, line]
  for level in [0, 12, 30] {
    let batch = S2ShapeIndex::from_shapes(shapes, cell_level=level).unwrap()
    let live = S2ShapeIndex::from_shapes([], cell_level=level, adaptive=false).unwrap()
    for shape in shapes {
      live.add(shape).unwrap()
    }
    let direct : Map[S2CellId, Array[Int32]] = Map([])
    let ancestors : Map[S2CellId, Array[Int32]] = Map([])
    for id, cover in batch.shape_cells {
      for cell in cover {
        direct.get_or_init(cell, () => []).push(id)
        for depth in 0..<cell.level() {
          let bucket = ancestors.get_or_init(cell.parent(depth), () => [])
          if !bucket.contains(id) {
            bucket.push(id)
          }
        }
      }
    }
    for index in [batch, live] {
      assert_eq(index.shape_cells, batch.shape_cells)
      assert_true(index.covering_buckets == direct)
      assert_true(index.descendant_buckets == ancestors)
      assert_eq(index.candidate_shape_ids_for_point(p), [0, 1, 2, 3])
    }
  }
}

///|
test "single and multiple vertex corridors respect tiny and right radii" {
  let a = S2Point::from_raw(1, 0, 0)
  let b = S2Point::from_raw(0, 1, 0)
  let r = 2.0e-170
  for pts in [[a], [a, b]] {
    let tiny = S2PolylineCorridor::new_checked(pts, S1Angle::from_radians(r)).unwrap()
    for h in [0.0, r / 2, r, 2 * r] {
      assert_eq(
        S2Region::contains_point(tiny, S2Point::from_raw(1, 0, h)),
        h <= r,
      )
    }
    let half = S2PolylineCorridor::new_checked(
      pts,
      S1Angle::from_radians(@math.PI / 2),
    ).unwrap()
    for h in [-r, 0.0, r] {
      assert_eq(
        S2Region::contains_point(half, S2Point::from_raw(h, h, 1)),
        h >= 0,
      )
    }
  }
}
