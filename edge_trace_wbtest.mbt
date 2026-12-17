///|
fn trace_point(deg : Double) -> S2Point {
  S2LatLng::from_degrees(0.0, deg).to_point()
}

///|
test "trace: decision order, late sibling exclusion and exact-cap prefix" {
  let shapes = Array::makei(33, i => S2Shape::point(trace_point(i.to_double())))
  let index = S2ShapeIndex::from_shapes(shapes).unwrap()
  let query = S2ClosestEdgeQuery::new(index)
  let q = trace_point(0)
  let expected = query.find_closest_with_stats(q).unwrap()
  let (_, stats) = expected
  assert_eq(
    (stats.mode, stats.nodes_visited, stats.subtrees_pruned),
    ("tree", 2, 1),
  )
  let trace = EdgeTrace::new(6)
  assert_eq(query.run_closest(q, 1, @math.PI, Some(trace)).unwrap(), expected)
  assert_false(trace.truncated)
  assert_eq(trace.events.map(e => e.kind), [
    "enter_node", "queue_child", "enter_node", "update_best", "test_leaf", "prune_node",
  ])
  let (a, b) = index.nearest.unwrap().roots[0].children.unwrap()
  assert_eq(trace.events[4].edges, a.end - a.begin)
  assert_eq(trace.events[4].edges, stats.edges_tested)
  let rejected = trace.events[5]
  assert_eq((rejected.node_id, rejected.lower), (2, b.bounds.lower(q)))
  assert_true(
    rejected.lower <= trace.events[0].bound && rejected.lower > rejected.bound,
  )
  for cap in [1, 3, 5] {
    let prefix = EdgeTrace::new(cap)
    assert_eq(
      query.run_closest(q, 1, @math.PI, Some(prefix)).unwrap(),
      expected,
    )
    assert_true(prefix.truncated)
    assert_eq(prefix.events.length(), cap)
    for i, event in prefix.events {
      let actual = trace.events[i]
      assert_eq(
        (event.kind, event.node_id, event.bound, event.lower),
        (actual.kind, actual.node_id, actual.bound, actual.lower),
      )
    }
  }
  let empty = EdgeTrace::new(1)
  let (none, counters) = query
    .run_closest(trace_point(-90), 1, 0, Some(empty))
    .unwrap()
  assert_eq(none, [])
  assert_eq(
    (counters.nodes_visited, counters.edges_tested, counters.subtrees_pruned),
    (0, 0, 1),
  )
  assert_eq(
    (empty.events[0].kind, empty.events[0].node_id, empty.truncated),
    ("prune_node", 0, false),
  )
}

///|
test "trace: top-k bound and nearest hit diverge, provisional point is not a hit" {
  let shapes = [0.0, 30.0, 20.0, 10.0].map(d => S2Shape::point(trace_point(d)))
  let index = S2ShapeIndex::from_shapes(shapes).unwrap()
  let query = S2ClosestEdgeQuery::new(index)
  let trace = EdgeTrace::new(5)
  let q = trace_point(0)
  let (hits, stats) = query.run_closest(q, 2, @math.PI, Some(trace)).unwrap()
  assert_eq(stats.mode, "scan")
  assert_eq(hits.map(h => h.shape_id), [0, 3])
  assert_eq(trace.events[0].edges, 4)
  assert_eq(trace.events[1].bound, 5.0)
  let last = trace.events[4]
  assert_eq(last.best, Some((0.0, 0, 0)))
  assert_eq(last.bound, edge_cutoff(hits[1].distance_radians))
  assert_true(last.bound > 0 && last.bound < trace.events[2].bound)
  let tiny = EdgeTrace::new(2)
  let (empty, _) = query
    .run_closest(trace_point(-1.0e-168), 1, 0, Some(tiny))
    .unwrap()
  assert_eq(empty, [])
  assert_eq(tiny.events[1].kind, "update_best")
  assert_eq(tiny.events[1].best, None)
}

///|
test "trace: mixed blocks and fixed frontier share public counters including pruning" {
  let shapes = Array::makei(48, i => {
    let p = i.to_double() * 3.0
    S2Shape::polyline([
      trace_point(p),
      trace_point(p + 0.2),
      trace_point(p + 0.4),
    ]).unwrap()
  })
  shapes.push(S2Shape::point(trace_point(-30)))
  for adaptive in [true, false] {
    let idx = S2ShapeIndex::from_shapes(shapes, adaptive~, cell_level=5).unwrap()
    let query = S2ClosestEdgeQuery::new(idx)
    let q = trace_point(0.2)
    let expected = query
      .find_closest_with_stats(q, max_results=3, max_distance_radians=0.6)
      .unwrap()
    let trace = EdgeTrace::new(2048)
    let (hits, stats) = query.run_closest(q, 3, 0.6, Some(trace)).unwrap()
    assert_eq((hits, stats), expected)
    assert_false(trace.truncated)
    let mut visits = 0
    let mut tested = 0
    let mut pruned = 0
    for e in trace.events {
      assert_eq(e.cell is None, adaptive)
      assert_eq(e.node_id >= 0, adaptive)
      if e.cell is Some(id) {
        assert_eq(e.lower, S2Cell::from_id(id).get_distance_to_point(q).length2)
      }
      match e.kind {
        "enter_node" => visits += 1
        "test_leaf" => tested += e.edges
        "prune_node" => {
          assert_true(e.lower > e.bound)
          pruned += if adaptive { 1 } else { e.pruned }
        }
        _ => ()
      }
    }
    assert_true(pruned > 0 && tested > 0)
    assert_eq(
      (visits, tested, pruned),
      (stats.nodes_visited, stats.edges_tested, stats.subtrees_pruned),
    )
  }
}

///|
test "trace: request limits, strict integral tokens and opt-in JSON" {
  let body =
    #|"shapes":[],"queries":[{"type":"closest_edge","coordinates":[0,0]}]}
  let base = api_shape_query("{" + body)
  assert_eq(
    api_shape_query("{\"include_stats\":false,\"include_trace\":false," + body),
    base,
  )
  for
    value in [
      "0", "2049", "1.5", "null", "false", "1.0000000000000000001", "2048.0000000000001",
      "0.99999999999999999",
    ] {
    let s = api_shape_query("{\"max_trace_events\":" + value + "," + body)
    assert_true(s.contains("\"error_code\":\"InvalidInput\""))
  }
  for value in ["1", "1.0", "20e-1", "0.002048e6", "2048"] {
    assert_eq(
      api_shape_query("{\"max_trace_events\":" + value + "," + body),
      base,
    )
  }
  let s = api_shape_query(
    "{\"include_trace\":true,\"max_trace_events\":1," + body,
  )
  assert_true(
    s.contains("\"mode\":\"scan\"") && s.contains("\"truncated\":false"),
  )
  assert_false(s.contains("\"stats\"") || s.contains("\"index_summary\""))
  assert_true(@json.parse(s) is Object(_))
  assert_eq(api_shape_query("{" + body), base)
}

///|
test "fixed face 1 keeps the positive queue lower bound through the entire bucket" {
  let index = S2ShapeIndex::from_shapes(
    [S2Shape::point(trace_point(90))],
    adaptive=false,
    cell_level=0,
  ).unwrap()
  let target = trace_point(0)
  let trace = EdgeTrace::new(4)
  let _ = S2ClosestEdgeQuery::new(index)
    .run_closest(target, 1, @math.PI, Some(trace))
    .unwrap()
  let id = S2CellId::from_face(1)
  let expected = S2Cell::from_id(id).get_distance_to_point(target).length2
  assert_true((expected - (2.0 - 2.0.sqrt())).abs() < 3.0e-16)
  assert_eq(trace.events.map(e => e.kind), [
    "queue_child", "enter_node", "update_best", "test_leaf",
  ])
  for e in trace.events {
    assert_eq(e.cell, Some(id))
    assert_eq(e.lower, expected)
  }
  assert_false(trace.truncated)
}

///|
test "tree keeps complete counts and stable local IDs even at a queue boundary" {
  let shapes = Array::makei(2048, i => {
    S2Shape::point(trace_point(i.to_double() * 0.01))
  })
  let index = S2ShapeIndex::from_shapes(shapes).unwrap()
  let root = index.nearest.unwrap().roots[0]
  // Exercise the mapping independently of the bridge's small-tree threshold.
  let query = S2ClosestEdgeQuery::new(index)
  let q = trace_point(20.47)
  let control = query.find_closest_with_stats(q).unwrap()
  let all = EdgeTrace::new(2048)
  assert_eq(query.run_closest(q, 1, @math.PI, Some(all)).unwrap(), control)
  let (full, table) = replay_nodes(root, all.events)
  assert_true(full.length() < 2 * root.splits + 1)
  for cap in [1, 2, 3, 4, 5, 6, 7, 8] {
    let t = EdgeTrace::new(cap)
    assert_eq(query.run_closest(q, 1, @math.PI, Some(t)).unwrap(), control)
    let (rows, ids) = replay_nodes(root, t.events)
    assert_eq(rows.length(), ids.length())
    assert_true(rows.length() <= 1 + 2 * ((cap + 1) / 2))
    for i, row in rows {
      let r = full[i]
      assert_eq(
        (r.parent, r.depth, r.source.begin, r.source.end),
        (row.parent, row.depth, row.source.begin, row.source.end),
      )
      if i > 0 {
        let left = rows[row.parent].left
        assert_true(left == i || left + 1 == i)
      }
    }
    for e in t.events {
      let id = ids[e.node_id]
      assert_eq(id, table[e.node_id])
      assert_eq(rows[id].source.bounds.lower(q), e.lower)
    }
  }
}

///|
test "root rejection on a large tree folds real children without truncating its one event" {
  let shapes = Array::makei(2, j => {
    let v = Array::makei(1001, i => {
      trace_point(
        if i % 2 == 1 {
          20.0
        } else {
          -20.0 - (i + 1001 * j).to_double() / 500.0
        },
      )
    })
    S2Shape::polyline(v).unwrap()
  })
  let index = S2ShapeIndex::from_shapes(shapes).unwrap()
  let trace = EdgeTrace::new(1)
  let north = S2Point::from_raw(0, 0, 1)
  let (hits, stats) = S2ClosestEdgeQuery::new(index)
    .run_closest(north, 1, 0, Some(trace))
    .unwrap()
  assert_true(2 * stats.splits + 1 > FULL_TRACE_NODES)
  assert_eq(
    (hits.length(), stats.nodes_visited, stats.subtrees_pruned),
    (0, 0, 1),
  )
  let result = render_shape_response(
    index,
    [Closest(hits, stats)],
    false,
    Some(trace),
  )
  guard @json.parse(result) is Object(obj) &&
    obj.get("queries") is Some(Array([Object(row)])) &&
    row.get("trace") is Some(Object(t)) &&
    t.get("nodes") is Some(Array([Object(n)])) else {
    fail("expected one boundary node")
  }
  assert_true(t.get("nodes_complete") is Some(False))
  assert_true(t.get("truncated") is Some(False))
  assert_true(
    t.get("node_count") is Some(Number(count, ..)) &&
    count == (2 * stats.splits + 1).to_double(),
  )
  assert_true(
    n.get("is_leaf") is Some(False) && n.get("collapsed") is Some(True),
  )
  for k in ["left_id", "right_id", "parent_id"] {
    assert_true(n.get(k) is Some(Number(-1.0, ..)))
  }
}

///|
test "trace budget depth scan handles escaped keys, duplicates and nested lookalikes" {
  let body =
    #|,"shapes":[],"queries":[]}
  for
    key in [
      "max_trace_events", "\\u006dax_trace_events", "max_trace_event\\u0073",
    ] {
    // No plain budget key here. Its presence would mask an escaped-key miss.
    let prefix = "{\"nested\":[\"\\\"\",{}],\"" + key + "\" : "
    assert_true(
      api_shape_query(
        "{\"max_trace_events\":1,\"" + key + "\":1.00000000000000001" + body,
      ).contains("InvalidInput"),
    )
    assert_true(
      api_shape_query(prefix + "1.00000000000000001" + body).contains(
        "InvalidInput",
      ),
    )
    assert_true(
      api_shape_query(prefix + "20480e-1" + body).contains("\"ok\":true"),
    )
  }
  assert_true(
    api_shape_query("{\"unused\":{\"max_trace_events\":null}" + body).contains(
      "\"ok\":true",
    ),
  )
}
