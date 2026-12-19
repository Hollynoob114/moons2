///|
fn intersection_box(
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
  ])
  .unwrap()
  .normalize()
}

///|
fn intersection_point(lat : Double, lng : Double) -> @moons2.S2Point {
  @moons2.S2LatLng::from_degrees(lat, lng).to_point()
}

///|
fn intersection_wedge(west : Double, east : Double) -> @moons2.S2Polygon {
  @moons2.S2Polygon::from_loop(
    @moons2.S2Loop::from_lat_lng_degrees([(0, west), (0, east), (90, west)]).unwrap(),
  )
}

///|
test "intersection of equatorial sectors has analytic area, shared arcs and a pole" {
  let a = intersection_wedge(0, 90)
  let b = intersection_wedge(40, 130)
  let hit = a.intersection(b).unwrap()
  assert_eq(hit.num_loops(), 1)
  assert_eq(hit.loops[0].ring.num_vertices(), 3)
  assert_true((hit.area() - @math.PI * 50.0 / 180.0).abs() < 2.0e-14)
  assert_true(hit.contains_point(intersection_point(59, 50)))
  assert_false(hit.contains_point(intersection_point(60, 110)))
  assert_eq(b.intersection(a), Ok(hit))
  assert_eq(hit.intersection(hit), Ok(hit))
  assert_true(
    (a.intersection(a).unwrap().area() - @math.PI / 2.0).abs() < 2.0e-14,
  )
}

///|
test "area intersection omits isolated contacts, shared meridians and empty inputs" {
  let a = @moons2.S2Polygon::from_loop(intersection_box(-10, 0, -5, 5))
  for
    b in [
      @moons2.S2Polygon::empty(),
      @moons2.S2Polygon::from_loop(intersection_box(30, 32, -3, 3)),
      @moons2.S2Polygon::from_loop(intersection_box(0, 7, -3, 3)),
      @moons2.S2Polygon::from_loop(intersection_box(0, 7, -5, 5)),
      @moons2.S2Polygon::from_loop(intersection_box(0, 7, 5, 6)),
    ] {
    assert_eq(a.intersection(b), Ok(@moons2.S2Polygon::empty()))
    assert_eq(b.intersection(a), Ok(@moons2.S2Polygon::empty()))
  }
  let west = @moons2.S2Polygon::from_loop(intersection_box(178, 180, -2, 2))
  let east = @moons2.S2Polygon::from_loop(intersection_box(-180, -178, -2, 2))
  assert_true(west.intersection(east).unwrap().is_empty())
  let alternate = @moons2.S2Polygon::from_loop(
    intersection_box(178, -180, -2, 2),
  )
  let seam = west.intersection(alternate).unwrap()
  assert_true((seam.area() - west.area()).abs() < 1.0e-14)
  assert_eq(seam.loops[0].ring.num_vertices(), 4)
  assert_eq(seam, alternate.intersection(west).unwrap())
  let broken : @moons2.S2Polygon = {
    loops: [{ ring: west.loops[0].ring, depth: 0, parent_index: Some(7), }],
  }
  assert_true(west.intersection(broken) is Err(@moons2.InvalidLoopNesting))
}

///|
test "intersection is closed under containment and preserves hole ownership" {
  let outer = intersection_box(-20, 20, -20, 20)
  let hole = intersection_box(-2, 2, -3, 3)
  let a = @moons2.S2Polygon::from_loops([outer, hole]).unwrap()
  let nested = @moons2.S2Polygon::from_loop(intersection_box(-10, 10, -10, 10))
  let result = a.intersection(nested).unwrap()
  assert_eq(result.num_loops(), 2)
  assert_eq(result.loops[1].depth, 1)
  assert_eq(result.loops[1].parent_index, Some(0))
  assert_true((result.area() - (nested.area() - hole.area())).abs() < 2.0e-14)
  assert_true(result.contains_point(intersection_point(6, 0)))
  assert_false(result.contains_point(intersection_point(0, 0)))
  let interior_hole = @moons2.S2Polygon::from_loop(hole)
  assert_true(a.intersection(interior_hole).unwrap().is_empty())
  let notch = a
    .intersection(
      @moons2.S2Polygon::from_loop(intersection_box(-10, 0, -10, 10)),
    )
    .unwrap()
  assert_eq(notch.num_loops(), 1)
  assert_eq(notch.loops[0].ring.num_vertices(), 8)
  assert_false(notch.contains_point(intersection_point(0, -1)))
}

///|
test "an intersected stripe can split into two shells and be intersected again" {
  let frame = @moons2.S2Polygon::from_loops([
    intersection_box(-10, 10, -10, 10),
    intersection_box(-3, 3, -5, 5),
  ]).unwrap()
  let stripe = @moons2.S2Polygon::from_loop(intersection_box(-8, 8, -1, 1))
  let parts = frame.intersection(stripe).unwrap()
  assert_eq(parts.num_loops(), 2)
  for entry in parts.loops {
    assert_eq(entry.depth, 0)
    assert_eq(entry.parent_index, None)
  }
  assert_eq(parts, stripe.intersection(frame).unwrap())
  assert_true(parts.contains_point(intersection_point(0, -5)))
  assert_true(parts.contains_point(intersection_point(0, 5)))
  assert_false(parts.contains_point(intersection_point(0, 0)))
  let east = @moons2.S2Polygon::from_loop(intersection_box(1, 9, -4, 4))
  let half = parts.intersection(east).unwrap()
  assert_eq(half.num_loops(), 1)
  assert_true((2.0 * half.area() - parts.area()).abs() < 1.0e-14)
}

///|
test "nonconvex clipping separates positive faces that touch only at a vertex" {
  let v = @moons2.S2Loop::from_lat_lng_degrees([
    (-6, -10),
    (-6, 10),
    (6, 10),
    (0, 0),
    (6, -10),
  ]).unwrap()
  let a = @moons2.S2Polygon::from_loop(v)
  let b = @moons2.S2Polygon::from_loop(intersection_box(-12, 12, 0, 8))
  let hit = a.intersection(b).unwrap()
  assert_eq(hit.num_loops(), 2)
  assert_eq(hit, b.intersection(a).unwrap())
  for component in hit.loops {
    assert_eq(component.ring.num_vertices(), 3)
    assert_eq(component.depth, 0)
  }
  assert_true(hit.contains_point(intersection_point(1, -8)))
  assert_true(hit.contains_point(intersection_point(1, 8)))
  assert_false(hit.contains_point(intersection_point(1, 0)))
}

///|
test "wrapped and polar intersections agree with interior probes" {
  let ocean = @moons2.S2Polygon::from_loops([
    intersection_box(169, -169, -13, 13),
    intersection_box(178, -178, -3, 3),
  ]).unwrap()
  let zone = @moons2.S2Polygon::from_loop(intersection_box(174, -174, -6, 6))
  let result = ocean.intersection(zone).unwrap()
  assert_eq(result.num_loops(), 2)
  for lng in [176.0, -176.0] {
    assert_true(result.contains_point(intersection_point(0, lng)))
  }
  assert_false(result.contains_point(intersection_point(0, 180)))
  assert_false(result.contains_point(intersection_point(0, 0)))
  let cap = @moons2.S2Polygon::from_loop(
    @moons2.S2Loop::from_lat_lng_degrees([
      (75, -135),
      (75, -45),
      (75, 45),
      (75, 135),
    ]).unwrap(),
  )
  let other = @moons2.S2Polygon::from_loop(
    @moons2.S2Loop::from_lat_lng_degrees([
      (75, -90),
      (75, 0),
      (75, 90),
      (75, 180),
    ]).unwrap(),
  )
  let pole = cap.intersection(other).unwrap()
  assert_true(pole.contains_point(intersection_point(90, 0)))
  assert_true(pole.area() < cap.area())
  assert_eq(pole.loops[0].ring.num_vertices(), 8)
  for i = 0; i < 36; i = i + 1 {
    for j = 0; j < 19; j = j + 1 {
      let p = intersection_point(
        70.25 + j.to_double(),
        10.0 * i.to_double() - 179.125,
      )
      assert_eq(
        pole.contains_point(p),
        cap.contains_point(p) && other.contains_point(p),
      )
    }
  }
}

///|
test "intersections reject invalid shape state, complements, and excessive work" {
  let valid = @moons2.S2Polygon::from_loop(intersection_box(-5, 5, -5, 5))
  let invalid : @moons2.S2Polygon = {
    loops: [{ ring: valid.loops[0].ring, depth: 1, parent_index: None, }],
  }
  assert_true(valid.intersection(invalid) is Err(@moons2.InvalidLoopNesting))
  assert_true(
    valid.intersection(@moons2.S2Polygon::from_loop(@moons2.S2Loop::full()))
    is Err(_),
  )
  assert_true(
    valid.intersection(
      @moons2.S2Polygon::from_loop(valid.loops[0].ring.invert()),
    )
    is Err(_),
  )
  let big : @moons2.S2Polygon = { loops: Array::make(130, valid.loops[0]), }
  assert_true(valid.intersection(big) is Err(@moons2.ResourceLimit))
}

///|
test "polygon_boolean distinguishes unsupported operations, invalid rings and empty intersection" {
  let unsupported = @moons2.api_polygon_boolean(
    (
      #|{"operation":"union","a":[],"b":[]}
    ),
  )
  assert_true(unsupported.contains("\"UnsupportedOperation\""))
  let invalid = @moons2.api_polygon_boolean(
    (
      #|{"operation":"intersection","a":[],"b":[[[0,0],[1,0],[0,1]]]}
    ),
  )
  assert_true(invalid.contains("\"InvalidInput\""))
  let empty = @moons2.api_polygon_boolean(
    (
      #|{"operation":"intersection","a":[],"b":[[[0,0],[1,0],[0,1],[0,0]]]}
    ),
  )
  assert_true(empty.contains("\"polygons\":[]"))
  assert_true(empty.contains("\"geometry\":null"))
  let pole = @moons2.api_polygon_boolean(
    (
      #|{"operation":"intersection","a":[[[160,0],[-160,0],[0,90],[160,0]]],"b":[[[160,0],[-160,0],[120,90],[160,0]]]}
    ),
  )
  assert_true(pole.contains("\"MultiPolygon\""))
}
