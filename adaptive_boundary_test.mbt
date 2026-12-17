///|
fn step_up(d : Double) -> Double {
  (d.reinterpret_as_uint64() + 1UL).reinterpret_as_double()
}

///|
fn step_down(d : Double) -> Double {
  (d.reinterpret_as_uint64() - 1UL).reinterpret_as_double()
}

///|
test "one ULP either side of a directed arc endpoint in four coordinate frames" {
  // x is fixed. Increasing y moves forward in x,y, and in the tilted
  // plane y=z if z increases with it. No computed normal is needed.
  for i in 0..<4 {
    fn rotate(x : Double, y : Double, z : Double) -> @moons2.S2Point {
      match i {
        0 => @moons2.S2Point::from_raw(x, y, z)
        1 => @moons2.S2Point::from_raw(z, -x, y)
        2 => @moons2.S2Point::from_raw(-y, z, x)
        _ => @moons2.S2Point::from_raw(y, x, -z)
      }
    }
    for tilted in [false, true] {
      let y = if tilted { 0.5.sqrt() * 0.8 } else { 0.8 }
      fn plane(x : Double, t : Double) -> @moons2.S2Point {
        rotate(x, t, if tilted { t } else { 0 })
      }
      let a = plane(0.6, y)
      let b = plane(0, if tilted { 0.5.sqrt() } else { 1 })
      let inner = plane(0.6, step_up(y))
      let outer = plane(0.6, step_down(y))
      let above = rotate(0.6, step_up(y), if tilted { y } else { 1.0e-170 })
      for (start, end) in [(a, b), (b, a)] {
        assert_eq(
          @moons2.point_to_edge_distance(inner, start, end).length2,
          0.0,
        )
        assert_eq(
          @moons2.point_to_edge_distance_radians(inner, start, end),
          0.0,
        )
        let d = @moons2.point_to_edge_distance_radians(outer, start, end)
        assert_true(d > 0.0)
        assert_eq(d, @moons2.point_to_edge_distance_radians(outer, a, a))
        assert_true(
          @moons2.point_to_edge_distance_radians(above, start, end) > 0,
        )
      }
    }
  }
}

///|
test "directed projection survives JSON rounding, reversal, add and top-k" {
  let a = shape_test_point(0, 0.06)
  let b = shape_test_point(0, 90)
  let x = shape_test_point(0, step_up(0.06))
  assert_true(x.x == a.x && x.y > a.y)
  for adaptive in [true, false] {
    let index = @moons2.S2ShapeIndex::new(adaptive~).unwrap()
    let live = @moons2.S2ClosestEdgeQuery::new(index)
    index.add(@moons2.S2Shape::polyline([a, b, a]).unwrap()).unwrap()
    for stage in 0..<2 {
      let (hits, stats) = live
        .find_closest_with_stats(x, max_results=3, max_distance_radians=0)
        .unwrap()
      let ids = hits.map(r => (r.shape_id(), r.edge_id()))
      assert_eq(
        ids,
        if stage == 0 {
          [(0, 0), (0, 1)]
        } else {
          [(0, 0), (0, 1), (1, 0)]
        },
      )
      assert_eq(live.find_closest(x).unwrap()[0].shape_id(), 0)
      if stage == 0 {
        index.add(@moons2.S2Shape::point(x)).unwrap()
        for _ in 0..<96 {
          index.add(@moons2.S2Shape::point(shape_test_point(52, -60))).unwrap()
        }
      } else if adaptive {
        assert_eq(stats.mode, "tree")
        assert_true(stats.edges_tested < 10)
      }
    }
  }
  let json = @moons2.api_shape_query(
    (
      #|{"shapes":[{"type":"polyline","coordinates":[[0.06,0],[90,0]]}],"queries":[{"type":"closest_edge","coordinates":[0.060000000000000005,0],"max_distance_radians":0}]}
    ),
  )
  assert_true(json.contains("\"shape_id\":0"))
}

///|
test "subnormal tilted heights keep sign, order and inclusive cutoffs" {
  let u = 1UL.reinterpret_as_double()
  let a = @moons2.S2Point::from_raw(1, 0, 0)
  let q = @moons2.S2Point::from_raw(1, u, 0)
  for
    b in [
      @moons2.S2Point::from_raw(0.6, 0.64, 0.48),
      @moons2.S2Point::from_raw(0.8, 0.5, 0.11.sqrt()),
    ] {
    // The height is h times 0.6 or sqrt(0.11/0.36), respectively.
    for (h, want) in [(u, u), (3 * u, 2 * u), (5 * u, 3 * u)] {
      let p = @moons2.S2Point::from_raw(1, h, 0)
      assert_eq(@moons2.point_to_edge_distance_radians(p, a, b), want)
      assert_eq(@moons2.point_to_edge_distance_radians(p, b, a), want)
      assert_true(@moons2.point_to_edge_distance(p, a, b).length2 > 0)
    }
    for adaptive in [true, false] {
      let index = @moons2.S2ShapeIndex::new(adaptive~).unwrap()
      let query = @moons2.S2ClosestEdgeQuery::new(index)
      index.add(@moons2.S2Shape::polyline([a, b, a]).unwrap()).unwrap()
      index.add(@moons2.S2Shape::point(q)).unwrap()
      for _ in 0..<50 {
        index.add(@moons2.S2Shape::point(b)).unwrap()
      }
      for limit in [0.0, u, step_up(u)] {
        let r = query
          .find_closest(q, max_results=4, max_distance_radians=limit)
          .unwrap()
        assert_eq(
          r.map(h => h.shape_id()),
          if limit == 0 {
            [1]
          } else {
            [1, 0, 0]
          },
        )
      }
    }
  }
}

///|
test "radial error cannot prune a closer direction in a pure point leaf" {
  let q = @moons2.S2Point::from_raw(0.6, 0.8, 0)
  let x = step_up(0.6)
  let y = step_up(0.8)
  // Exact tangent displacements are proportional to 0.8, 0.6 and 0.2.
  let pts = [
    @moons2.S2Point::from_raw(x, 0.8, 0),
    @moons2.S2Point::from_raw(0.6, y, 0),
    @moons2.S2Point::from_raw(x, y, 0),
  ]
  for adaptive in [true, false] {
    let index = @moons2.S2ShapeIndex::from_shapes(
      pts.map(@moons2.S2Shape::point),
      adaptive~,
    ).unwrap()
    let query = @moons2.S2ClosestEdgeQuery::new(index)
    for stage in 0..<2 {
      let r = query.find_closest(q, max_results=3).unwrap()
      assert_eq(r.map(h => h.shape_id()), [2, 1, 0])
      let d = r[0].distance_radians()
      assert_true(d > 2.22e-17 && d < 2.23e-17)
      for lim in [step_down(d), d, step_up(d)] {
        let hits = query.find_closest(q, max_distance_radians=lim).unwrap()
        assert_eq(hits.map(h => h.shape_id()), if lim < d { [] } else { [2] })
      }
      if stage == 0 {
        for _ in 0..<96 {
          index.add(@moons2.S2Shape::point(shape_test_point(60, 90))).unwrap()
        }
      }
    }
  }
}

///|
test "exact coordinate poles, adjacent representable latitude and cell ownership" {
  let right = @math.PI / 2
  let equator = shape_test_point(0, 180)
  for sign in [1.0, -1.0] {
    let axis = @moons2.S2Point::from_raw(0, 0, sign)
    for lon in [0.0, 46.5, 90.0, -90.0, 180.0, -180.0] {
      let ll = @moons2.S2LatLng::from_degrees(sign * 90, lon)
      assert_eq(ll.to_point(), axis)
      assert_eq(
        @moons2.point_to_edge_distance_radians(ll.to_point(), equator, equator),
        right,
      )
      let theta = ll.lng_radians()
      let t = @math.cos(right)
      let raw = @moons2.S2Point::from_raw(
        t * @math.cos(theta),
        t * @math.sin(theta),
        sign,
      )
      assert_eq(
        @moons2.S2CellId::from_lat_lng(ll),
        @moons2.S2CellId::from_point(raw),
      )
      let near = @moons2.S2LatLng::from_radians(sign * step_down(right), theta)
      assert_true(near.to_point() != axis && ll.get_distance(near).radians > 0)
      let nearby = @moons2.S2LatLng::from_degrees(sign * step_down(90.0), lon)
      assert_true(nearby.to_point() != axis)
      assert_eq(
        @moons2.S2CellId::from_lat_lng(nearby),
        @moons2.S2CellId::from_point(nearby.to_point()),
      )
    }
    let close = @moons2.S2LatLng::from_radians(sign * step_down(right), 0).to_point()
    assert_true(
      @moons2.point_to_edge_distance_radians(close, equator, equator) > right,
    )
  }
}

///|
test "underflow cannot reorder the endpoints of a short edge" {
  let u = 1UL.reinterpret_as_double()
  for h in [u, 1.0e-170] {
    let a = @moons2.S2Point::from_raw(1, h, 0)
    let b = @moons2.S2Point::from_raw(1, 2 * h, 0)
    for y in [0.0, 3 * h] {
      let q = @moons2.S2Point::from_raw(1, y, 0)
      let want = if y == 0 { h } else { y - 2 * h }
      assert_eq(@moons2.point_to_edge_distance_radians(q, a, b), want)
      assert_eq(@moons2.point_to_edge_distance_radians(q, b, a), want)
    }
  }
}

///|
test "closed hemisphere uses the exact side, including cancellation" {
  let right = @math.PI / 2
  for sign in [-1.0, 1.0] {
    let axis = @moons2.S2Point::from_raw(0, 0, sign)
    let cap = @moons2.S2Cap::from_center_angle(
      axis,
      @moons2.S1Angle::from_radians(right),
    )
    for d in [-5.0e-15, 0.0, 5.0e-15] {
      let p = shape_test_point(sign * d, 0)
      let one = @moons2.S2Cap::from_point(p)
      assert_eq(cap.contains_point(p), d >= 0)
      assert_eq(cap.complement().contains_point(p), d <= 0)
      assert_eq(cap.interior_contains_point(p), d > 0)
      assert_eq(cap.contains_cap(one), d >= 0)
      assert_eq(cap.intersects_cap(one), d >= 0)
      assert_eq(one.intersects_cap(cap), d >= 0)
      assert_eq(cap.interior_intersects_cap(one), d > 0)
      assert_true(cap.add_point(p).contains_point(p))
      assert_true(cap.add_cap(one).contains_point(p))
    }
    for r in [step_down(right), right, step_up(right)] {
      let c = @moons2.S2Cap::from_center_angle(
        axis,
        @moons2.S1Angle::from_radians(r),
      )
      assert_eq(c.contains_point(shape_test_point(0, 46.5)), r >= right)
    }
  }
  let y = 0.9999499987499375
  let a = @moons2.S2Point::from_raw(0.01, y, 0)
  let cap = @moons2.S2Cap::from_center_angle(
    a,
    @moons2.S1Angle::from_radians(right),
  )
  // Exact dot = 0.01 * (y - t), even when both products round identically.
  for t in [step_down(y), y, step_up(y)] {
    let p = @moons2.S2Point::from_raw(-t, 0.01, 0)
    assert_eq(cap.contains_point(p), t <= y)
    assert_eq(cap.interior_contains_point(p), t < y)
    assert_true(cap.add_point(p).contains_point(p))
  }
}

///|
test "tiny cap retains the angular radius for containment and expansion" {
  let center = @moons2.S2Point::from_raw(1, 0, 0)
  let zero = @moons2.S2Cap::from_point(center)
  // r + nextUp(r) is halfway between 2r and nextUp(2r). A containing
  // cap must round up even though nearest-even would round down.
  let r = @math.scalbn(1.0, -565)
  let p = @moons2.S2Point::from_raw(1, step_up(r), 0)
  let other = @moons2.S2Cap::from_center_angle(
    p,
    @moons2.S1Angle::from_radians(r),
  )
  assert_eq(zero.add_cap(other).get_radius().radians, step_up(2 * r))
  assert_true(
    !zero.expanded(@moons2.S1Angle::from_radians(2 * r)).contains_cap(other),
  )
  for r in [1UL.reinterpret_as_double(), 2.0e-170, 1.0e-155] {
    let angle = @moons2.S1Angle::from_radians(r)
    let cap = @moons2.S2Cap::from_center_angle_checked(center, angle).unwrap()
    assert_eq(cap.get_radius().radians, r)
    assert_true(cap.contains_cap(cap))
    assert_true(!zero.contains_cap(cap))
    assert_eq(zero.expanded(angle).get_radius().radians, r)
    for h in [0.0, r / 2, step_down(r), r, step_up(r), 2 * r] {
      let p = @moons2.S2Point::from_raw(1, h, 0)
      let other = @moons2.S2Cap::from_point(p)
      assert_eq(zero.contains_point(p), h == 0)
      assert_eq(cap.contains_point(p), h <= r)
      assert_eq(cap.interior_contains_point(p), h < r)
      assert_eq(cap.contains_cap(other), h <= r)
      assert_eq(cap.intersects_cap(other), h <= r)
      assert_eq(other.intersects_cap(cap), h <= r)
      assert_true(cap.add_point(p).contains_point(p))
      let near = @moons2.S2Cap::from_center_angle(p, angle)
      assert_eq(cap.intersects_cap(near), h <= 2 * r)
      assert_eq(cap.interior_intersects_cap(near), h < 2 * r)
      assert_true(cap.add_cap(near).contains_cap(near))
      let both = cap.union(near)
      assert_true(both.contains_cap(cap) && both.contains_cap(near))
    }
  }
}

///|
test "tiny caps just inside and outside a hemisphere" {
  let hemi = @moons2.S2Cap::from_center_angle(
    @moons2.S2Point::from_raw(0, 0, 1),
    @moons2.S1Angle::from_radians(@math.PI / 2),
  )
  let r = 2.0e-170
  for h in [-step_up(r), -r, -step_down(r), 0.0, step_down(r), r, step_up(r)] {
    let tiny = @moons2.S2Cap::from_center_angle(
      @moons2.S2Point::from_raw(1, 0, h),
      @moons2.S1Angle::from_radians(r),
    )
    assert_eq(hemi.contains_cap(tiny), h >= r)
    assert_eq(hemi.intersects_cap(tiny), h >= -r)
    assert_eq(tiny.intersects_cap(hemi), h >= -r)
    assert_eq(hemi.interior_intersects_cap(tiny), h > -r)
    assert_eq(tiny.interior_intersects_cap(hemi), h > -r)
  }
}
