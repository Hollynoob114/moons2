///|
test "face 1 must remain a possible intersection near its edge" {
  let center = @moons2.S2Point::new(6.0, 3.0, 0.0).unwrap()
  let p = @moons2.S2Point::new(1.0, 1.0, 0.0).unwrap()
  // Exact threshold 1 - 3/sqrt(10) is below this representable height.
  let cap = @moons2.S2Cap::from_center_height_checked(
    center, 0.051316701949486204,
  ).unwrap()
  let face = @moons2.S2Cell::from_face(1)
  assert_true(face.contains_point(p))
  assert_true(cap.interior_contains_point(p))
  assert_true(cap.may_intersect(face))
}

///|
test "a default exterior cover must retain the interior point's assigned leaf" {
  let center = @moons2.S2Point::new(6.0, 3.0, 0.0).unwrap()
  let p = @moons2.S2Point::new(1.0, 1.0, 0.0).unwrap()
  let cap = @moons2.S2Cap::from_center_height_checked(
    center, 0.051316701949486204,
  ).unwrap()
  let id = @moons2.S2CellId::from_point(p)
  let cells = @moons2.S2RegionCoverer::default().cover_cap(cap)
  assert_true(cap.contains_point(p))
  assert_true(@moons2.S2CellUnion::from_ids(cells).contains_id(id))
}

///|
fn check_face_contact(
  major : Int32,
  minor : Int32,
  a : Double,
  b : Double,
) -> Unit raise {
  let v = [0.0, 0.0, 0.0]
  let q = [0.0, 0.0, 0.0]
  v[major] = 6.0 * a
  v[minor] = 3.0 * b
  q[major] = a
  q[minor] = b
  let center = @moons2.S2Point::new(v[0], v[1], v[2]).unwrap()
  let point = @moons2.S2Point::new(q[0], q[1], q[2]).unwrap()
  let leaf = @moons2.S2CellId::from_point(point)
  // Pick the leaf on the far side of the seam independently of the tie break.
  q[minor] *= 1.0 + 1.0e-12
  let far = @moons2.S2CellId::from_point(
    @moons2.S2Point::new(q[0], q[1], q[2]).unwrap(),
  )
  let face = @moons2.S2Cell::from_id(far.parent(0))
  assert_eq(face.face, if b > 0.0 { minor } else { minor + 3 })
  let short = @moons2.S2Cap::from_center_height_checked(center, 0.051).unwrap()
  assert_false(short.may_intersect(face))
  // The lower neighbor can still pass the rounded point predicate.
  let height = 0.051316701949486204.reinterpret_as_uint64()
  for bits in [height - 1UL, height, height + 1UL] {
    let cap = @moons2.S2Cap::from_center_height_checked(
      center,
      bits.reinterpret_as_double(),
    ).unwrap()
    if bits < height && !cap.contains_point(point) {
      continue
    }
    for level in [0, 12, 20, 30] {
      let cell = @moons2.S2Cell::from_id(far.parent(level))
      assert_true(cell.contains_point(point))
      assert_true(cap.may_intersect(cell))
      let options = @moons2.CovererOptions::default(max_level=level)
      let ids = @moons2.S2RegionCoverer::new(options).unwrap().cover_cap(cap)
      assert_true(@moons2.S2CellUnion::from_ids(ids).contains_id(leaf))
    }
  }
}

///|
test "all 24 oriented face contacts survive pruning across cover depths" {
  for (major, minor) in [(0, 1), (0, 2), (1, 0), (1, 2), (2, 0), (2, 1)] {
    for a in [-1.0, 1.0] {
      for b in [-1.0, 1.0] {
        check_face_contact(major, minor, a, b)
      }
    }
  }
}

///|
test "a cap reaching just one corner can intersect a face" {
  // The closest direction on face 1 is (1, 1, 1). The height is the first
  // binary64 above 1 - 9/sqrt(99), with both projections outside the edges.
  let center = @moons2.S2Point::new(4.0, 1.0, 4.0).unwrap()
  let cap = @moons2.S2Cap::from_center_height_checked(
    center, 0.09546596626670914,
  ).unwrap()
  let face = @moons2.S2Cell::from_face(1)
  assert_true(cap.may_intersect(face))
  let short = @moons2.S2Cap::from_center_height_checked(center, 0.09546).unwrap()
  assert_false(short.may_intersect(face))
}

///|
test "a large cap containing the vertices can still exclude part of an edge" {
  // Height just below 1 + 36/sqrt(1972) leaves a sliver near (1, 1, 0)
  // uncovered. Its antipodal complementary cap must survive the edge test.
  let center = @moons2.S2Point::new(-31.0, -5.0, 0.0).unwrap()
  let cap = @moons2.S2Cap::from_center_height_checked(center, 1.810679228399881).unwrap()
  let face = @moons2.S2Cell::from_face(1)
  for k in 0..<4 {
    assert_true(cap.contains_point(face.get_vertex(k)))
  }
  assert_true(cap.complement().may_intersect(face))
  assert_false(cap.contains_cell(face))
  let larger = @moons2.S2Cap::from_center_height_checked(center, 1.811).unwrap()
  assert_true(larger.contains_cell(face))
}

///|
test "interior covering keeps a corner cut out by the complementary cap" {
  // The height is just below 1 + 7/sqrt(57). The farthest vertex of face 1
  // points along (1, 1, 1), where the rounded long chord can lose the cut.
  let center = @moons2.S2Point::new(-3.0, -1.0, -3.0).unwrap()
  let cap = @moons2.S2Cap::from_center_height_checked(
    center, 1.9271726499455306,
  ).unwrap()
  let face = @moons2.S2Cell::from_face(1)
  assert_true(cap.complement().may_intersect(face))
  assert_false(cap.contains_cell(face))
  let ids = @moons2.S2RegionCoverer::default().cover_cap(cap, interior=true)
  assert_false(@moons2.S2CellUnion::from_ids(ids).contains_id(face.id))
  let larger = @moons2.S2Cap::from_center_height_checked(center, 1.928).unwrap()
  assert_true(larger.contains_cell(face))
}

///|
test "roundoff allowance keeps disjoint leaf cells out of tiny caps" {
  let leaf = @moons2.S2Cell::from_point(
    @moons2.S2Point::new(1.0, 0.0, 0.0).unwrap(),
  )
  let next = @moons2.S2Cell::from_id(leaf.id.next())
  for height in [0.0, 1.0e-28] {
    let cap = @moons2.S2Cap::from_center_height_checked(
      leaf.get_center(),
      height,
    ).unwrap()
    assert_true(cap.may_intersect(leaf))
    assert_false(cap.may_intersect(next))
  }
}
