///|
fn path_near(actual : Double, expected : Double) -> Bool {
  (actual - expected).abs() <= 2.0e-13
}

///|
fn path_degrees(lat : Double, lng : Double) -> @moons2.S2Point {
  @moons2.S2LatLng::from_degrees(lat, lng).to_point()
}

///|
fn path_box(
  west : Double,
  east : Double,
  south : Double,
  north : Double,
) -> @moons2.S2Loop {
  @moons2.S2Loop::from_lat_lng_degrees([
    (south, west),
    (south, east),
    (north, east),
    (north, west),
  ]).unwrap()
}

///|
test "polyline owns its vertices and converts to a shape with original edge indices" {
  let pts = [path_degrees(0, 0), path_degrees(0, 0), path_degrees(0, 30)]
  let line = @moons2.S2Polyline::from_points(pts).unwrap()
  pts[0] = path_degrees(45, 90)
  assert_eq(line.num_vertices(), 3)
  assert_eq(line.vertex(0), path_degrees(0, 0))
  let shape = line.to_shape()
  assert_eq(shape.num_edges(), 2)
  assert_eq(shape.edge(1), (line.vertex(1), line.vertex(2)))
  assert_true(path_near(line.length_radians(), @math.PI / 6.0))
  assert_true(path_near(line.length_km() / 6371.01, @math.PI / 6.0))
  let point = path_degrees(15, 12)
  let p = line.project(point).unwrap().unwrap()
  let index = @moons2.S2ShapeIndex::from_shapes([shape]).unwrap()
  let nearest = @moons2.S2ClosestEdgeQuery::new(index)
    .find_closest(point)
    .unwrap()
  assert_eq(nearest[0].edge_id(), p.edge_id)
  assert_eq(p.edge_id, 1)
  assert_true(path_near(nearest[0].distance_radians(), p.distance_radians))
}

///|
test "empty, single, repeated, seam and polar points" {
  let q = path_degrees(30, 50)
  let empty = @moons2.S2Polyline::from_points([]).unwrap()
  assert_eq(empty.length_radians(), 0.0)
  assert_eq(empty.interpolate(0.4), None)
  assert_eq(empty.project(q), Ok(None))
  let one = @moons2.S2Polyline::from_points([q]).unwrap()
  assert_eq(one.project(q).unwrap().unwrap().edge_id, -1)
  assert_eq(one.interpolate(0.9), Some(q))
  for
    pairs in [
      [(89.0, -180.0), (89.0, 180.0)],
      [(90.0, 160.0), (90.0, -70.0)],
      [(0.0, 0.0), (0.0, 0.0), (0.0, 0.0)],
    ] {
    let path = @moons2.S2Polyline::from_lat_lng_degrees(pairs).unwrap()
    let hit = path.project(q).unwrap().unwrap()
    assert_eq(path.length_radians(), 0.0)
    assert_eq(hit.t_edge, 0.0)
    assert_eq(hit.t_line, 0.0)
    assert_eq(hit.edge_id, 0)
    assert_eq(path.interpolate(1.0), Some(path.vertex(0)))
    assert_eq(
      path.clip(@moons2.S2Polygon::from_loop(@moons2.S2Loop::full())).unwrap(),
      [],
    )
  }
}

///|
test "antipodal and malformed inputs fail while a nearly antipodal meridian is stable" {
  for pair in [[(10.0, -42.0), (-10.0, 138.0)], [(90.0, 48.0), (-90.0, 49.0)]] {
    assert_true(
      @moons2.S2Polyline::from_lat_lng_degrees(pair)
      is Err(@moons2.AntipodalEdge(0)),
    )
  }
  assert_true(
    @moons2.S2Polyline::from_lat_lng_degrees([(91.0, 0.0)])
    is Err(@moons2.InvalidCoordinates),
  )
  let bad = @moons2.S2Point::from_raw(0.0, 0.0, 2.0)
  assert_true(
    @moons2.S2Polyline::from_points([bad]) is Err(@moons2.NonUnitVector),
  )
  let line = @moons2.S2Polyline::from_lat_lng_degrees([
    (0.0, 90.0),
    (-0.0000001, -90.0),
  ]).unwrap()
  assert_true(line.project(bad) is Err(@moons2.NonUnitVector))
  assert_true(
    line.project(@moons2.S2Point::from_raw(@double.not_a_number, 0.0, 0.0))
    is Err(@moons2.NonFiniteValue),
  )
  assert_eq(line.interpolate(@double.not_a_number), None)
  assert_true(
    line.interpolate(0.5).unwrap().angle(path_degrees(-89.99999995, 90)) <
    1.0e-14,
  )
  let q = path_degrees(-70, 90)
  assert_true(line.project(q).unwrap().unwrap().point.angle(q) < 1.0e-14)
}

///|
test "projection uses the bounded arc and resolves repeated, retraced and normal ties" {
  let line = @moons2.S2Polyline::from_lat_lng_degrees([
    (0, 0),
    (0, 0),
    (0, 20),
    (0, 0),
  ]).unwrap()
  let start = line.project(path_degrees(0, -5)).unwrap().unwrap()
  assert_eq(start.edge_id, 0)
  assert_eq(start.t_line, 0.0)
  let turn = line.project(path_degrees(0, 30)).unwrap().unwrap()
  assert_eq(turn.edge_id, 1)
  assert_eq(turn.t_edge, 1.0)
  assert_eq(turn.t_line, 0.5)
  let foot = line.project(path_degrees(5, 10)).unwrap().unwrap()
  assert_eq(foot.edge_id, 1)
  assert_true(path_near(foot.t_edge, 0.5))
  assert_true(path_near(foot.t_line, 0.25))
  let normal = line.project(path_degrees(90, 75)).unwrap().unwrap()
  assert_eq(normal.edge_id, 0)
  assert_eq(normal.t_edge, 0.0)
  let opposite = @moons2.S2Polyline::from_lat_lng_degrees([(0, -40), (0, 40)]).unwrap()
  let far = opposite
    .project(@moons2.S2Point::from_raw(-1, 0, 0))
    .unwrap()
    .unwrap()
  assert_eq(far.t_edge, 0.0)
  assert_true(path_near(far.distance_radians, @math.PI * 140.0 / 180.0))
}

///|
test "perpendicular through a shared vertex keeps the incoming edge across longitudes" {
  for i = 1; i < 179; i = i + 1 {
    let lng = i.to_double()
    let path = @moons2.S2Polyline::from_lat_lng_degrees([
      (0, lng - 1.0),
      (0, lng),
      (0, lng + 1.0),
    ]).unwrap()
    for lat in [1.0, 5.0, 31.0, 88.0] {
      let p = path.project(path_degrees(lat, lng)).unwrap().unwrap()
      assert_eq(p.edge_id, 0)
      assert_true(path_near(p.t_edge, 1.0))
    }
  }
  let a = @moons2.S2Point::from_raw(1, 0, 0)
  let b = @moons2.S2Point::from_raw(1, 1.0e-100, 0)
  let path = @moons2.S2Polyline::from_points([a, a, b]).unwrap()
  let p = path.project(b).unwrap().unwrap()
  assert_eq(p.edge_id, 1)
  assert_eq(p.distance_radians, 0.0)
  assert_eq(p.t_edge, 1.0)
}

///|
test "unequal edge lengths, reverse fractions, and interpolation through the antimeridian" {
  let a = @moons2.S2Polyline::from_lat_lng_degrees([
    (0, 173),
    (0, 179),
    (0, -179),
  ]).unwrap()
  let b = @moons2.S2Polyline::from_lat_lng_degrees([
    (0, -179),
    (0, 179),
    (0, 173),
  ]).unwrap()
  assert_eq(a.interpolate(-5.0), Some(a.vertex(0)))
  assert_eq(a.interpolate(2.0), Some(a.vertex(2)))
  let q = path_degrees(1, 180)
  let fwd = a.project(q).unwrap().unwrap()
  let rev = b.project(q).unwrap().unwrap()
  assert_eq(fwd.edge_id, 1)
  assert_true(path_near(fwd.t_edge, 0.5))
  assert_true(path_near(fwd.t_line, 0.875))
  assert_true(path_near(fwd.t_line + rev.t_line, 1.0))
  assert_true(path_near(fwd.distance_radians, @math.PI / 180.0))
  assert_true(a.interpolate(fwd.t_line).unwrap().angle(rev.point) < 1.0e-14)
  for i = 0; i <= 100; i = i + 1 {
    let t = i.to_double() / 100.0
    let p = a.interpolate(t).unwrap()
    assert_true(p.angle(b.interpolate(1.0 - t).unwrap()) < 1.0e-14)
    assert_true(path_near(a.project(p).unwrap().unwrap().t_line, t))
  }
}

///|
test "clipping preserves route order, interior vertices and holes on reversal" {
  let polygon = @moons2.S2Polygon::from_loops([
    path_box(-5, 5, -3, 3),
    path_box(-1, 1, -1, 1),
  ]).unwrap()
  let path = @moons2.S2Polyline::from_lat_lng_degrees([
    (0, -10),
    (0, -3),
    (0, -3),
    (0, 0),
    (0, 10),
  ]).unwrap()
  let clips = path.clip(polygon).unwrap()
  assert_eq(clips.length(), 2)
  assert_eq(clips[0].points.length(), 4)
  assert_eq(clips[0].points[1], path.vertex(1))
  assert_eq(clips[0].points[2], path.vertex(2))
  assert_true(path_near(clips[0].t_start, 0.25))
  assert_true(path_near(clips[0].t_end, 0.45))
  assert_true(path_near(clips[1].t_start, 0.55))
  assert_true(path_near(clips[1].t_end, 0.75))
  let back = @moons2.S2Polyline::from_lat_lng_degrees([(0, 10), (0, -10)])
    .unwrap()
    .clip(polygon)
    .unwrap()
  assert_true(back[0].points[1].angle(clips[1].points[0]) < 1.0e-14)
  assert_true(back[1].points[0].angle(clips[0].points[3]) < 1.0e-14)
  assert_true(path_near(back[0].t_end + clips[1].t_start, 1.0))
  assert_eq(path.clip(@moons2.S2Polygon::empty()), Ok([]))
}

///|
test "shared shell and hole edges, outside tangencies and excluded internal contacts" {
  let path = @moons2.S2Polyline::from_lat_lng_degrees([(0, -10), (0, 10)]).unwrap()
  let outer = path_box(-5, 5, -4, 4)
  let edge = path_box(-2, 2, 0, 1)
  let triangle = @moons2.S2Loop::from_lat_lng_degrees([(0, 0), (1, 1), (1, -1)]).unwrap()
  let shell = @moons2.S2Polygon::from_loop(edge)
  assert_eq(path.clip(shell).unwrap().length(), 1)
  assert_eq(path.clip(shell, closed=false), Ok([]))
  let hole = @moons2.S2Polygon::from_loops([outer, edge]).unwrap()
  assert_eq(path.clip(hole).unwrap().length(), 1)
  let open = path.clip(hole, closed=false).unwrap()
  assert_eq(open.length(), 2)
  assert_true(path_near(open[0].t_end, 0.4))
  assert_true(path_near(open[1].t_start, 0.6))
  assert_eq(path.clip(@moons2.S2Polygon::from_loop(triangle)), Ok([]))
  let punctured = @moons2.S2Polygon::from_loops([outer, triangle]).unwrap()
  let parts = path.clip(punctured, closed=false).unwrap()
  assert_eq(parts.length(), 2)
  assert_eq(parts[0].t_end, parts[1].t_start)
  assert_eq(path.clip(punctured).unwrap().length(), 1)
}

///|
test "polar and wrapped geofences use spherical edges" {
  let wrapped = @moons2.S2Polygon::from_loop(path_box(179, -179, -2, 2))
  let path = @moons2.S2Polyline::from_lat_lng_degrees([(0, 178), (0, -178)]).unwrap()
  let clips = path.clip(wrapped).unwrap()
  assert_eq(clips.length(), 1)
  assert_true(path_near(clips[0].t_start, 0.25))
  assert_true(path_near(clips[0].t_end, 0.75))
  let cap = @moons2.S2Loop::from_lat_lng_degrees([
    (80, -135),
    (80, -45),
    (80, 45),
    (80, 135),
  ]).unwrap()
  let route = @moons2.S2Polyline::from_lat_lng_degrees([(70, 0), (70, 180)]).unwrap()
  let polar = route.clip(@moons2.S2Polygon::from_loop(cap)).unwrap()
  assert_eq(polar.length(), 1)
  assert_true(path_near(polar[0].t_start + polar[0].t_end, 1.0))
  assert_true(polar[0].points[0].z > path_degrees(82, 0).z)
  assert_true(
    route.interpolate(0.5).unwrap().angle(path_degrees(90, 0)) < 1.0e-14,
  )
}

///|
test "polyline JSON rejects open rings, exterior holes, non-numbers and adjacent antipodes" {
  for
    req in [
      (
        #|{"coordinates":[[0,0],[180,0]]}
      ),
      (
        #|{"coordinates":[[0,0]],"point":["0",0]}
      ),
      (
        #|{"coordinates":[],"clip_polygon":[[[0,0],[20,0],[20,20],[0,20]]]}
      ),
      (
        #|{"coordinates":[],"clip_polygon":[[[0,0],[20,0],[20,20],[0,0]],[[30,0],[31,0],[31,1],[30,0]]]}
      ),
      (
        #|{"coordinates":[],"clip_polygon":[[[0,0],[10,10],[0,10],[10,0],[0,0]]]}
      ),
      (
        #|{"coordinates":[],"boundary":"semi_open"}
      ),
    ] {
    let result = @moons2.api_polyline_query(req)
    assert_true(result.contains("\"error_code\":\"InvalidInput\""))
    assert_false(result.contains("\"clips\""))
  }
  let valid = @moons2.api_polyline_query(
    (
      #|{"coordinates":[[179,0],[-179,0]],"point":[180,1],"interpolate":0.5,"clip_polygon":[[[179,-1],[-179,-1],[-179,1],[179,1],[179,-1]]]}
    ),
  )
  assert_true(valid.contains("\"ok\":true"))
  assert_true(valid.contains("\"clips\":[{"))
  assert_true(valid.contains("\"edge_id\":0"))
}
