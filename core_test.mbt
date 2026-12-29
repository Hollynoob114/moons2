///|
/// Comprehensive blackbox verification test suite for MoonS2 core math, 64-bit
/// Hilbert S2CellId, quadratic projection, S2Cell geometry, and exact spherical
/// predicates. Verifies all 31+ golden vectors and invariants from
/// PHASE0_VERIFIED_SPEC.md.

///|
fn assert_close(actual : Double, expected : Double, tol : Double) -> Unit raise {
  let diff = (actual - expected).abs()
  if !(diff <= tol) {
    fail(
      "assert_close failed: actual=\{actual}, expected=\{expected}, diff=\{diff}, tol=\{tol}",
    )
  }
}

///|
fn assert_rel_close(
  actual : Double,
  expected : Double,
  rel_tol : Double,
) -> Unit raise {
  let diff = (actual - expected).abs()
  let denom = Double::max(1.0e-300, expected.abs())
  if !(diff <= rel_tol * denom) {
    fail(
      "assert_rel_close failed: actual=\{actual}, expected=\{expected}, rel=\{diff / denom}, tol=\{rel_tol}",
    )
  }
}

///|
fn tokens_of(ids : Array[@moons2.S2CellId]) -> Array[String] {
  let out : Array[String] = []
  for i = 0; i < ids.length(); i = i + 1 {
    out.push(ids[i].to_token())
  }
  out
}

///|
fn verify_cell_vector(
  leaf : @moons2.S2CellId,
  level : Int32,
  expected_id : UInt64,
  expected_token : String,
  expected_face : Int32,
  expected_edge_nbrs : Array[String],
  expected_area : Double,
) -> Unit raise {
  let id = leaf.parent(level)
  assert_true(id.is_valid())
  assert_eq(id.value, expected_id)
  assert_eq(Hash::hash(id), Hash::hash(expected_id))
  assert_eq(id.to_token(), expected_token)
  assert_eq(id.face(), expected_face)
  assert_eq(id.level(), level)
  assert_eq(@moons2.S2CellId::from_token(expected_token), Ok(id))
  assert_eq(tokens_of(id.edge_neighbors()), expected_edge_nbrs)
  let cell = @moons2.S2Cell::from_id(id)
  assert_eq(cell.face, expected_face)
  assert_eq(cell.level, level)
  assert_rel_close(cell.exact_area(), expected_area, 1.0e-12)
}

// ============================================================================
// 1. All 31 Golden Lat/Lng & Corner Cell Vectors (PHASE0_VERIFIED_SPEC 5.2 A)
// ============================================================================

///|
test "cube face ownership is stable through degrees, points, cells and JSON" {
  for
    (lat, lng, token) in [
      (0.0, 44.99999999999999, "17ffffffffffffff"),
      (0.0, 45.0, "17ffffffffffffff"),
      (0.0, 45.00000000000001, "3d55555555555555"),
      (45.0, 0.0, "12aaaaaaaaaaaaab"),
      (35.264389682754654, 45.0, "4000000000000001"),
      (0.0, -135.0, "9d55555555555555"),
      (0.0, 135.0, "32aaaaaaaaaaaaab"),
      (0.0, -180.0, "7000000000000001"),
      (0.0, 180.0, "6fffffffffffffff"),
    ] {
    let ll = @moons2.S2LatLng::from_degrees(lat, lng)
    let expected = @moons2.S2CellId::from_token(token).unwrap()
    assert_eq(@moons2.S2CellId::from_lat_lng(ll), expected)
    assert_eq(@moons2.S2CellId::from_point(ll.to_point()), expected)
    assert_eq(@moons2.S2Cell::from_lat_lng(ll).id, expected)
    match @json.parse(@moons2.api_inspect_point(lat, lng, 12)) {
      Object(m) =>
        assert_eq(
          m.get("token"),
          Some(Json::string(expected.parent(12).to_token())),
        )
      _ => fail("expected a cell inspection result")
    }
  }
  // An exact XYZ tie still belongs to the y face.
  let raw = @moons2.S2Point::from_raw(1.0, 1.0, 0.0)
  assert_eq(@moons2.S2CellId::from_point(raw).parent(12).to_token(), "3d55555")
}

///|
test "golden vectors: Googleplex (37.4219999, -122.0840575)" {
  let leaf = @moons2.S2CellId::from_lat_lng(
    @moons2.S2LatLng::from_degrees(37.4219999, -122.0840575),
  )
  verify_cell_vector(
    leaf,
    0,
    0x9000000000000000UL,
    "9",
    4,
    ["7", "b", "1", "5"],
    2.0943951023931948,
  )
  verify_cell_vector(
    leaf,
    1,
    0x8400000000000000UL,
    "84",
    4,
    ["7c", "9c", "8c", "54"],
    0.5235987755982987,
  )
  verify_cell_vector(
    leaf,
    10,
    0x808fbb0000000000UL,
    "808fbb",
    4,
    ["808fa5", "808fb1", "808fb9", "808fbd"],
    1.6864394849965096e-06,
  )
  verify_cell_vector(
    leaf,
    15,
    0x808fba0240000000UL,
    "808fba024",
    4,
    ["808fba03c", "808fba01c", "808fb9f8c", "808fba02c"],
    1.6489326372799388e-09,
  )
  verify_cell_vector(
    leaf,
    30,
    0x808fba02798e1a27UL,
    "808fba02798e1a27",
    4,
    [
      "808fba02798e1a21", "808fba02798e1a25", "808fba02798e1a29", "808fba02798e1989",
    ],
    1.5356731903623188e-18,
  )
}

///|
test "golden vectors: Beijing (39.9042, 116.4074)" {
  let leaf = @moons2.S2CellId::from_lat_lng(
    @moons2.S2LatLng::from_degrees(39.9042, 116.4074),
  )
  verify_cell_vector(
    leaf,
    0,
    0x3000000000000000UL,
    "3",
    1,
    ["b", "7", "5", "1"],
    2.0943951023931948,
  )
  verify_cell_vector(
    leaf,
    1,
    0x3400000000000000UL,
    "34",
    1,
    ["2c", "64", "5c", "3c"],
    0.5235987755982987,
  )
  verify_cell_vector(
    leaf,
    10,
    0x35f0530000000000UL,
    "35f053",
    1,
    ["35f04d", "35f1ad", "35f055", "35f051"],
    1.6906137563322837e-06,
  )
  verify_cell_vector(
    leaf,
    15,
    0x35f052b9c0000000UL,
    "35f052b9c",
    1,
    ["35f052ba4", "35f052b74", "35f052b84", "35f052b94"],
    1.6520242107360658e-09,
  )
  verify_cell_vector(
    leaf,
    30,
    0x35f052b9d91e0311UL,
    "35f052b9d91e0311",
    1,
    [
      "35f052b9d91e0317", "35f052b9d91e031b", "35f052b9d91e030f", "35f052b9d91e0313",
    ],
    1.5385445913559397e-18,
  )
}

///|
test "golden vectors: Poles and Prime Meridian" {
  let np = @moons2.S2CellId::from_lat_lng(
    @moons2.S2LatLng::from_degrees(90.0, 0.0),
  )
  verify_cell_vector(
    np,
    0,
    0x5000000000000000UL,
    "5",
    2,
    ["3", "7", "9", "1"],
    2.0943951023931948,
  )
  verify_cell_vector(
    np,
    10,
    0x5000010000000000UL,
    "500001",
    2,
    ["5aaaab", "500007", "500003", "4fffff"],
    1.6987311072866425e-06,
  )
  verify_cell_vector(
    np,
    30,
    0x5000000000000001UL,
    "5000000000000001",
    2,
    [
      "5aaaaaaaaaaaaaab", "5000000000000007", "5000000000000003", "4fffffffffffffff",
    ],
    1.5419764230904951e-18,
  )
  let sp = @moons2.S2CellId::from_lat_lng(
    @moons2.S2LatLng::from_degrees(-90.0, 0.0),
  )
  verify_cell_vector(
    sp,
    0,
    0xb000000000000000UL,
    "b",
    5,
    ["7", "3", "1", "9"],
    2.0943951023931948,
  )
  verify_cell_vector(
    sp,
    10,
    0xb000010000000000UL,
    "b00001",
    5,
    ["afffff", "b00003", "b00007", "baaaab"],
    1.6987311072866425e-06,
  )
  verify_cell_vector(
    sp,
    30,
    0xb000000000000001UL,
    "b000000000000001",
    5,
    [
      "afffffffffffffff", "b000000000000003", "b000000000000007", "baaaaaaaaaaaaaab",
    ],
    1.5419764230904951e-18,
  )
  let pm = @moons2.S2CellId::from_lat_lng(
    @moons2.S2LatLng::from_degrees(0.0, 0.0),
  )
  verify_cell_vector(
    pm,
    0,
    0x1000000000000000UL,
    "1",
    0,
    ["b", "3", "5", "9"],
    2.0943951023931948,
  )
  verify_cell_vector(
    pm,
    10,
    0x1000010000000000UL,
    "100001",
    0,
    ["1aaaab", "100007", "100003", "0fffff"],
    1.6987311072866438e-06,
  )
  verify_cell_vector(
    pm,
    30,
    0x1000000000000001UL,
    "1000000000000001",
    0,
    [
      "1aaaaaaaaaaaaaab", "1000000000000007", "1000000000000003", "0fffffffffffffff",
    ],
    1.5419764230904951e-18,
  )
}

///|
test "golden vectors: Antimeridian +/-180 and Cube Corners" {
  let ap = @moons2.S2CellId::from_lat_lng(
    @moons2.S2LatLng::from_degrees(0.0, 180.0),
  )
  verify_cell_vector(
    ap,
    0,
    0x7000000000000000UL,
    "7",
    3,
    ["3", "b", "9", "5"],
    2.0943951023931948,
  )
  verify_cell_vector(
    ap,
    10,
    0x6fffff0000000000UL,
    "6fffff",
    3,
    ["6ffff9", "6ffffd", "700001", "655555"],
    1.6987311072866421e-06,
  )
  verify_cell_vector(
    ap,
    30,
    0x6fffffffffffffffUL,
    "6fffffffffffffff",
    3,
    [
      "6ffffffffffffff9", "6ffffffffffffffd", "7000000000000001", "6555555555555555",
    ],
    1.5419764230904951e-18,
  )
  let am = @moons2.S2CellId::from_lat_lng(
    @moons2.S2LatLng::from_degrees(0.0, -180.0),
  )
  verify_cell_vector(
    am,
    0,
    0x7000000000000000UL,
    "7",
    3,
    ["3", "b", "9", "5"],
    2.0943951023931948,
  )
  verify_cell_vector(
    am,
    10,
    0x7000010000000000UL,
    "700001",
    3,
    ["6fffff", "700003", "700007", "7aaaab"],
    1.6987311072866438e-06,
  )
  verify_cell_vector(
    am,
    30,
    0x7000000000000001UL,
    "7000000000000001",
    3,
    [
      "6fffffffffffffff", "7000000000000003", "7000000000000007", "7aaaaaaaaaaaaaab",
    ],
    1.5419764230904951e-18,
  )
  let pos_corner = @moons2.S2CellId::from_point(
    @moons2.S2Point::from_raw(1.0, 1.0, 1.0).normalize(),
  )
  verify_cell_vector(
    pos_corner,
    0,
    0x5000000000000000UL,
    "5",
    2,
    ["3", "7", "9", "1"],
    2.0943951023931948,
  )
  verify_cell_vector(
    pos_corner,
    1,
    0x4400000000000000UL,
    "44",
    2,
    ["3c", "5c", "4c", "14"],
    0.5235987755982987,
  )
  verify_cell_vector(
    pos_corner,
    30,
    0x4000000000000001UL,
    "4000000000000001",
    2,
    [
      "3fffffffffffffff", "4000000000000003", "4000000000000007", "1555555555555555",
    ],
    1.1870140226035127e-18,
  )
  let neg_corner = @moons2.S2CellId::from_point(
    @moons2.S2Point::from_raw(-1.0, -1.0, -1.0).normalize(),
  )
  verify_cell_vector(
    neg_corner,
    0,
    0xb000000000000000UL,
    "b",
    5,
    ["7", "3", "1", "9"],
    2.0943951023931948,
  )
  verify_cell_vector(
    neg_corner,
    1,
    0xa400000000000000UL,
    "a4",
    5,
    ["74", "ac", "bc", "9c"],
    0.5235987755982987,
  )
  verify_cell_vector(
    neg_corner,
    30,
    0xa000000000000001UL,
    "a000000000000001",
    5,
    [
      "7555555555555555", "a000000000000007", "a000000000000003", "9fffffffffffffff",
    ],
    1.1870140226035127e-18,
  )
}

// ============================================================================
// 2. Cube Corner 7-Neighbor Property, Cross-Face Boundaries & Child Area Sum
// ============================================================================

///|
test "cube corners 7-neighbor property, boundary L10, and child area conservation" {
  // Face 0..5 exact area sum == 4*pi
  let mut total_l0_area = 0.0
  for f = 0; f < 6; f = f + 1 {
    let cell = @moons2.S2Cell::from_face(f)
    assert_rel_close(cell.exact_area(), 4.0 * @math.PI / 6.0, 1.0e-13)
    total_l0_area = total_l0_area + cell.exact_area()
  }
  assert_close(total_l0_area, 4.0 * @math.PI, 1.0e-13)

  // Cube corner L1 ("04"): 7 unique neighbors
  let c_l1 = @moons2.S2CellId::from_raw(0x0400000000000000UL)
  assert_eq(c_l1.to_token(), "04")
  let nbrs_l1 = tokens_of(c_l1.all_neighbors(1))
  assert_eq(nbrs_l1.length(), 7)
  assert_eq(nbrs_l1, ["0c", "14", "1c", "8c", "94", "b4", "bc"])

  // Cube corner L10 ("000001"): 7 unique neighbors + exact edge_neighbors + area
  let c_l10 = @moons2.S2CellId::from_raw(0x0000010000000000UL)
  assert_eq(c_l10.to_token(), "000001")
  assert_eq(tokens_of(c_l10.edge_neighbors()), [
    "bfffff", "000003", "000007", "955555",
  ])
  let nbrs_l10 = tokens_of(c_l10.all_neighbors(10))
  assert_eq(nbrs_l10.length(), 7)
  assert_eq(nbrs_l10, [
    "000003", "000005", "000007", "955553", "955555", "bffff9", "bfffff",
  ])
  assert_rel_close(
    @moons2.S2Cell::from_id(c_l10).exact_area(),
    1.3072609290400996e-06,
    1.0e-12,
  )

  // Face-boundary L10 ("17ffff") crossing onto face 1 ("3d5555")
  let b_l10 = @moons2.S2CellId::from_raw(0x17ffff0000000000UL)
  assert_eq(b_l10.to_token(), "17ffff")
  assert_eq(tokens_of(b_l10.edge_neighbors()), [
    "180001", "3d5555", "17fffd", "17fff9",
  ])
  assert_rel_close(
    @moons2.S2Cell::from_id(b_l10).exact_area(),
    1.2017725200658256e-06,
    1.0e-12,
  )

  // Center L10 ("100001") child-sum area conservation
  let center_l10 = @moons2.S2Cell::from_id(
    @moons2.S2CellId::from_raw(0x1000010000000000UL),
  )
  let children = center_l10.children()
  assert_eq(children.length(), 4)
  let mut child_sum = 0.0
  for k = 0; k < 4; k = k + 1 {
    assert_eq(children[k], @moons2.S2Cell::from_id(center_l10.id.child(k)))
    child_sum = child_sum + children[k].exact_area()
  }
  assert_close(center_l10.exact_area(), child_sum, 1.0e-19)
}

// ============================================================================
// 3. Exhaustive L0..L3 Neighbor Symmetry, Corner Count & Area Conservation
// ============================================================================

///|
test "exhaustive L0..L3 neighbor symmetry, 24 cube corners/level, subdivision & total area" {
  for level = 0; level <= 3; level = level + 1 {
    let mut cur = @moons2.S2CellId::begin(level)
    let end = @moons2.S2CellId::end(level)
    let mut count = 0
    let mut corner_count = 0
    let mut level_area = 0.0
    while cur != end {
      assert_true(cur.is_valid())
      assert_eq(cur.level(), level)
      assert_eq(@moons2.S2CellId::from_token(cur.to_token()), Ok(cur))
      let edge_nbrs = cur.edge_neighbors()
      assert_eq(edge_nbrs.length(), 4)
      for k = 0; k < 4; k = k + 1 {
        let nb = edge_nbrs[k]
        assert_true(nb.is_valid())
        assert_eq(nb.level(), level)
        let back = nb.edge_neighbors()
        let mut found = false
        for m = 0; m < 4; m = m + 1 {
          if back[m] == cur {
            found = true
          }
        }
        assert_true(found)
      }
      let all_nbrs = cur.all_neighbors(level)
      for k = 1; k < all_nbrs.length(); k = k + 1 {
        assert_true(all_nbrs[k - 1].value < all_nbrs[k].value)
      }
      if level == 0 {
        assert_eq(all_nbrs.length(), 4)
      } else if all_nbrs.length() == 7 {
        corner_count = corner_count + 1
      } else {
        assert_eq(all_nbrs.length(), 8)
      }
      let cell = @moons2.S2Cell::from_id(cur)
      let a = cell.exact_area()
      level_area = level_area + a
      if level <= 2 {
        let kids = cell.children()
        let mut kid_sum = 0.0
        for k = 0; k < 4; k = k + 1 {
          assert_eq(kids[k], @moons2.S2Cell::from_id(cur.child(k)))
          kid_sum = kid_sum + kids[k].exact_area()
        }
        assert_close(a, kid_sum, 1.0e-13)
      }
      count = count + 1
      cur = cur.next()
    }
    let expected_count = 6 * (1 << (2 * level))
    assert_eq(count, expected_count)
    if level >= 1 {
      assert_eq(corner_count, 24)
    }
    assert_close(level_area, 4.0 * @math.PI, 1.0e-12)
  }
}

///|
test "Hilbert 1000 deterministic leaf round-trips across all 6 faces" {
  let mut state = 0x9e3779b97f4a7c15UL
  for n = 0; n < 1000; n = n + 1 {
    state = state * 6364136223846793005UL + 1442695040888963407UL
    let face = ((state >> 60) % 6UL).to_int()
    let i = ((state >> 30) & 0x3fffffffUL).to_int()
    let j = (state & 0x3fffffffUL).to_int()
    let id = @moons2.S2CellId::from_face_ij(face, i, j)
    assert_true(id.is_valid())
    assert_true(id.is_leaf())
    assert_eq(id.level(), 30)
    let fij = id.to_face_ij_orientation()
    assert_eq(fij.face, face)
    assert_eq(fij.i, i)
    assert_eq(fij.j, j)
    for lvl = 1; lvl <= 30; lvl = lvl + 5 {
      let p = id.parent(lvl)
      assert_true(p.contains(id))
      assert_true(p.intersects(id))
      let pos = id.child_position(lvl)
      assert_eq(p.immediate_parent().child(pos), p)
    }
  }
}

// ============================================================================
// 4. Strict Token Validation, Traversal, Wrap, Common Ancestor & Vertex Nbrs
// ============================================================================

///|
test "strict from_token rejections and special IDs" {
  assert_false(@moons2.S2CellId::none().is_valid())
  assert_false(@moons2.S2CellId::none().is_face())
  assert_false(@moons2.S2CellId::none().is_leaf())
  assert_eq(@moons2.S2CellId::none().to_token(), "X")
  assert_eq(@moons2.S2CellId::from_token("X"), Ok(@moons2.S2CellId::none()))
  assert_false(@moons2.S2CellId::sentinel().is_valid())
  assert_false(@moons2.S2CellId::sentinel().is_leaf())
  assert_eq(@moons2.S2CellId::sentinel().to_token(), "ffffffffffffffff")
  assert_eq(
    @moons2.S2CellId::from_token_lossy("ffffffffffffffff"),
    @moons2.S2CellId::sentinel(),
  )
  let bad_tokens = [
    "", "0", "00", "X0", "g", "fffffffffffffffff", "ffffffffffffffff", "2",
  ]
  for k = 0; k < bad_tokens.length(); k = k + 1 {
    let tok = bad_tokens[k]
    assert_eq(@moons2.S2CellId::from_token(tok), Err(@moons2.InvalidToken(tok)))
  }
  let face_tokens = ["1", "3", "5", "7", "9", "b"]
  for f = 0; f < 6; f = f + 1 {
    let id = @moons2.S2CellId::from_face(f)
    assert_true(id.is_face())
    assert_eq(id.to_token(), face_tokens[f])
    assert_eq(@moons2.S2CellId::from_token(face_tokens[f]), Ok(id))
  }
}

///|
test "Hilbert next/prev/wrap/advance_wrap, common_ancestor_level & vertex_neighbors" {
  let f0 = @moons2.S2CellId::from_face(0)
  let f5 = @moons2.S2CellId::from_face(5)
  assert_eq(f5.next_wrap(), f0)
  assert_eq(f0.prev_wrap(), f5)
  assert_eq(f0.advance_wrap(6L), f0)
  assert_eq(f0.advance_wrap(-6L), f0)
  assert_eq(f0.advance_wrap(-1L), f5)
  assert_eq(f0.advance_wrap(7L), @moons2.S2CellId::from_face(1))
  assert_eq(f0.advance(100L), @moons2.S2CellId::end(0))
  assert_eq(f5.advance(-100L), @moons2.S2CellId::begin(0))
  assert_eq(f5.distance_from_begin(), 5L)
  let leaf0 = @moons2.S2CellId::begin(30)
  assert_eq(leaf0.advance_wrap(1L), leaf0.next_wrap())
  assert_eq(leaf0.advance_wrap(-1L), leaf0.prev_wrap())
  // Exact INT64_MIN / INT64_MAX wrap checks (audit finding #18)
  let int64_min = -9223372036854775807L - 1L
  let int64_max = 9223372036854775807L
  assert_eq(leaf0.advance_wrap(int64_min).value, 0x8000000000000001UL)
  assert_eq(leaf0.advance_wrap(int64_max).value, 0x3fffffffffffffffUL)
  assert_eq(f0.advance_wrap(int64_min), @moons2.S2CellId::from_face(4))
  assert_eq(f0.advance_wrap(int64_max), @moons2.S2CellId::from_face(1))
  let back = leaf0.advance_wrap(int64_max).advance_wrap(-int64_max)
  assert_eq(back, leaf0)
  assert_eq(f0.common_ancestor_level(f5), None)
  assert_eq(f0.common_ancestor_level(f0), Some(0))
  let c0 = f0.child(0)
  let c1 = f0.child(1)
  assert_eq(c0.common_ancestor_level(c1), Some(0))
  assert_eq(c0.child(0).common_ancestor_level(c0.child(3)), Some(1))
  assert_eq(leaf0.common_ancestor_level(leaf0), Some(30))
  // Exact vertex_neighbors sets and precondition enforcement (audit findings #18, #19)
  assert_eq(f0.vertex_neighbors(0).length(), 0)
  assert_eq(f0.vertex_neighbors(5).length(), 0)
  assert_eq(c0.vertex_neighbors(1).length(), 0)
  let corner_leaf = @moons2.S2CellId::from_face_ij(0, 0, 0)
  let vn_corner_1 = corner_leaf.vertex_neighbors(1)
  vn_corner_1.sort()
  assert_eq(tokens_of(vn_corner_1), ["04", "94", "bc"])
  let vn_corner_10 = corner_leaf.vertex_neighbors(10)
  vn_corner_10.sort()
  assert_eq(tokens_of(vn_corner_10), ["000001", "955555", "bfffff"])
  let mid_leaf = @moons2.S2CellId::from_face_ij(0, 1 << 29, 1 << 29)
  let vn_mid_1 = mid_leaf.vertex_neighbors(1)
  vn_mid_1.sort()
  assert_eq(tokens_of(vn_mid_1), ["04", "0c", "14", "1c"])
  let vn_mid_10 = mid_leaf.vertex_neighbors(10)
  vn_mid_10.sort()
  assert_eq(tokens_of(vn_mid_10), ["055555", "0fffff", "100001", "1aaaab"])
  assert_eq(corner_leaf.vertex_neighbors(30).length(), 0)
  // Finer-level all_neighbors (nbr_level > self.level()) across seams & corners
  let f0_l1_nbrs = f0.all_neighbors(1)
  // Face 0 at L1 has 4 edges * 2 cells/edge = 8 cells on adjacent faces (no corners on face 0's perimeter)
  assert_eq(f0_l1_nbrs.length(), 8)
  for k = 1; k < f0_l1_nbrs.length(); k = k + 1 {
    assert_true(f0_l1_nbrs[k - 1].value < f0_l1_nbrs[k].value)
    assert_eq(f0_l1_nbrs[k].level(), 1)
    assert_true(f0_l1_nbrs[k].face() != 0)
  }
  // Cube corner L1 "04" at nbr_level=2: 2+2+2+2 edge cells + 3 non-corner diagonals = 11 unique cells
  let c04_l2_nbrs = c0.all_neighbors(2)
  assert_eq(c04_l2_nbrs.length(), 11)
  for k = 1; k < c04_l2_nbrs.length(); k = k + 1 {
    assert_true(c04_l2_nbrs[k - 1].value < c04_l2_nbrs[k].value)
    assert_eq(c04_l2_nbrs[k].level(), 2)
    assert_false(c0.contains(c04_l2_nbrs[k]))
  }
}

// ============================================================================
// 5. Exact Spherical Predicates, Dyadic Determinant, SoS, Crossings & Area
// ============================================================================

///|
test "spherical triangle areas: octant, narrow skinny & long skinny Girard fallback" {
  let x = @moons2.S2Point::from_raw(1.0, 0.0, 0.0)
  let y = @moons2.S2Point::from_raw(0.0, 1.0, 0.0)
  let z = @moons2.S2Point::from_raw(0.0, 0.0, 1.0)
  assert_close(@moons2.area(x, y, z), @math.PI / 2.0, 1.0e-15)
  assert_close(@moons2.signed_area(x, y, z), @math.PI / 2.0, 1.0e-15)
  assert_close(@moons2.signed_area(x, z, y), -@math.PI / 2.0, 1.0e-15)

  // Skinny triangle golden vector from PHASE0_VERIFIED_SPEC 5.2 B #6
  let p0 = @moons2.S2Point::from_raw(1.0, 0.0, 0.0)
  let p1 = @moons2.S2Point::from_raw(1.0, @math.scalbn(1.0, -20), 0.0).normalize()
  let p2 = @moons2.S2Point::from_raw(
    1.0,
    @math.scalbn(1.0, -21),
    @math.scalbn(1.0, -40),
  ).normalize()
  assert_rel_close(@moons2.area(p0, p1, p2), 4.3370733796608386e-19, 1.0e-3)

  // Long skinny triangle hitting Girard fallback (s >= 3e-4, tiny dmin);
  // Girard's formula subtracts angles near pi, giving <= 2*DBL_EPSILON (~4.44e-16) abs error.
  let q0 = @moons2.S2Point::from_raw(1.0, 0.0, 0.0)
  let q1 = @moons2.S2Point::from_raw(0.0, 1.0, 0.0)
  let q2 = @moons2.S2Point::from_raw(1.0, 1.0, 1.0e-12).normalize()
  let expected_long = (2.0 - 2.0.sqrt()) * 1.0e-12
  assert_close(@moons2.area(q0, q1, q2), expected_long, 1.0e-15)
}

///|
test "coplanar SoS sign invariance & exact dyadic cancellation determinant" {
  // Golden vector PHASE0_VERIFIED_SPEC 5.2 B #7: explicit upstream sign +1 for (X, Y, -X)
  let a = @moons2.S2Point::from_raw(1.0, 0.0, 0.0)
  let b = @moons2.S2Point::from_raw(0.0, 1.0, 0.0)
  let c = @moons2.S2Point::from_raw(-1.0, 0.0, 0.0)
  assert_eq(@moons2.sign(a, b, c), 1)
  assert_eq(@moons2.sign(b, c, a), 1)
  assert_eq(@moons2.sign(c, a, b), 1)
  assert_eq(@moons2.sign(b, a, c), -1)
  assert_eq(@moons2.sign(a, c, b), -1)
  assert_eq(@moons2.sign(c, b, a), -1)
  assert_eq(@moons2.sign(a, a, b), 0)
  assert_eq(@moons2.sign(a, b, b), 0)
  assert_eq(@moons2.sign(a, b, a), 0)

  // Deeper SoS cascade fixtures (terms 2, 3, 5, 6, 8) with explicit upstream signs:
  // Term 2: (b x c).y on sorted (-1,0,0) < (0,0,1) < (1,0,0) -> (0,0,1) x (1,0,0) = (0,+1,0) => +1
  assert_eq(
    @moons2.sign(
      @moons2.S2Point::from_raw(-1.0, 0.0, 0.0),
      @moons2.S2Point::from_raw(0.0, 0.0, 1.0),
      @moons2.S2Point::from_raw(1.0, 0.0, 0.0),
    ),
    1,
  )
  // Term 3: (b x c).x on sorted (0,-1,0) < (0,0,1) < (0,1,0) -> (0,0,1) x (0,1,0) = (-1,0,0) => -1
  assert_eq(
    @moons2.sign(
      @moons2.S2Point::from_raw(0.0, -1.0, 0.0),
      @moons2.S2Point::from_raw(0.0, 0.0, 1.0),
      @moons2.S2Point::from_raw(0.0, 1.0, 0.0),
    ),
    -1,
  )
  // Term 5: c.x on proportional (-3,-3,-3) < (1,1,1) < (2,2,2) => +1
  assert_eq(
    @moons2.sign(
      @moons2.S2Point::from_raw(-3.0, -3.0, -3.0),
      @moons2.S2Point::from_raw(1.0, 1.0, 1.0),
      @moons2.S2Point::from_raw(2.0, 2.0, 2.0),
    ),
    1,
  )
  // Term 6: -c.y on (0,-1,0) < (0,1,0) < (0,2,0) => -1
  assert_eq(
    @moons2.sign(
      @moons2.S2Point::from_raw(0.0, -1.0, 0.0),
      @moons2.S2Point::from_raw(0.0, 1.0, 0.0),
      @moons2.S2Point::from_raw(0.0, 2.0, 0.0),
    ),
    -1,
  )
  // Term 8: c.z on (0,0,-1) < (0,0,1) < (0,0,2) => +1
  assert_eq(
    @moons2.sign(
      @moons2.S2Point::from_raw(0.0, 0.0, -1.0),
      @moons2.S2Point::from_raw(0.0, 0.0, 1.0),
      @moons2.S2Point::from_raw(0.0, 0.0, 2.0),
    ),
    1,
  )

  // Deep cancellation (>106 bits) where double-double fails, exact dyadic BigInt succeeds
  let eps40 = @math.scalbn(1.0, -40)
  let eps52 = @math.scalbn(1.0, -52)
  let p0 = @moons2.S2Point::from_raw(1.0, 0.0, 0.0)
  let p1 = @moons2.S2Point::from_raw(0.0, 1.0 + eps40, 1.0 + eps40 + eps52)
  let p2 = @moons2.S2Point::from_raw(0.0, 1.0 + eps40 - eps52, 1.0 + eps40)
  assert_eq(@moons2.sign(p0, p1, p2), 1)
  assert_eq(@moons2.sign(p0, p2, p1), -1)

  // Mixed huge exponent + subnormal exact determinant
  let sub = @math.scalbn(1.0, -1074)
  let huge = @math.scalbn(1.0, 500)
  assert_eq(
    @moons2.sign(
      @moons2.S2Point::from_raw(huge, 0.0, 0.0),
      @moons2.S2Point::from_raw(0.0, sub, 0.0),
      @moons2.S2Point::from_raw(0.0, 0.0, sub),
    ),
    1,
  )
  assert_eq(
    @moons2.sign(
      @moons2.S2Point::from_raw(huge, 0.0, 0.0),
      @moons2.S2Point::from_raw(0.0, 0.0, sub),
      @moons2.S2Point::from_raw(0.0, sub, 0.0),
    ),
    -1,
  )

  // Non-finite rejection in both sign and expensive_sign (audit finding #12)
  let inf_p = @moons2.S2Point::from_raw(@double.infinity, 0.0, 0.0)
  let nan_p = @moons2.S2Point::from_raw(@double.not_a_number, 0.0, 0.0)
  let z_axis = @moons2.S2Point::from_raw(0.0, 0.0, 1.0)
  assert_eq(@moons2.expensive_sign(inf_p, b, z_axis), 0)
  assert_eq(@moons2.expensive_sign(nan_p, b, z_axis), 0)
  assert_eq(@moons2.sign(inf_p, b, z_axis), 0)
}

///|
test "robust_cross_prod, crossing_sign, vertex_crossing, get_intersection & turn_angle" {
  let x = @moons2.S2Point::from_raw(1.0, 0.0, 0.0)
  let y = @moons2.S2Point::from_raw(0.0, 1.0, 0.0)
  let z = @moons2.S2Point::from_raw(0.0, 0.0, 1.0)

  // CRITICAL sign check: robust_cross_prod(x, y) aligns with +z (NOT -z!)
  let rxy = @moons2.robust_cross_prod(x, y).normalize()
  assert_close(rxy.dot(z), 1.0, 1.0e-15)

  // Tiny angle accuracy
  let near_x = @moons2.S2Point::from_raw(1.0, @math.scalbn(1.0, -30), 0.0).normalize()
  let r_tiny = @moons2.robust_cross_prod(x, near_x).normalize()
  assert_close(r_tiny.dot(z), 1.0, 1.0e-15)

  // Equal points -> ortho
  let r_eq = @moons2.robust_cross_prod(x, x)
  assert_close(r_eq.dot(x), 0.0, 1.0e-15)
  assert_true(r_eq.norm() > 0.99)

  // Antipodal points -> normalizable, exact orientation & antisymmetric (audit findings #4, #16)
  let r_anti_1 = @moons2.robust_cross_prod(x, x.neg())
  let r_anti_2 = @moons2.robust_cross_prod(x.neg(), x)
  assert_true(r_anti_1.norm2() > 0.0)
  assert_close(r_anti_1.dot(x), 0.0, 1.0e-15)
  assert_eq(r_anti_1.normalize(), y.neg())
  assert_eq(r_anti_1, r_anti_2.neg())
  // Near-axis unit antipodes with t = 2^-600 (audit finding #4 counterexample)
  let tiny_t = @math.scalbn(1.0, -600)
  let na_a = @moons2.S2Point::from_raw(-tiny_t, 0.0, -1.0)
  let na_b = @moons2.S2Point::from_raw(tiny_t, 0.0, 1.0)
  let r_na_1 = @moons2.robust_cross_prod(na_a, na_b)
  let r_na_2 = @moons2.robust_cross_prod(na_b, na_a)
  assert_true(r_na_1.norm2() > 0.0)
  assert_eq(r_na_1.normalize(), y)
  assert_eq(r_na_1, r_na_2.neg())

  // Proper edge crossing & intersection
  let a0 = @moons2.S2Point::from_raw(-1.0, 0.0, 1.0).normalize()
  let a1 = @moons2.S2Point::from_raw(1.0, 0.0, 1.0).normalize()
  let b0 = @moons2.S2Point::from_raw(0.0, -1.0, 1.0).normalize()
  let b1 = @moons2.S2Point::from_raw(0.0, 1.0, 1.0).normalize()
  assert_eq(@moons2.crossing_sign(a0, a1, b0, b1), 1)
  assert_eq(@moons2.classify_crossing(a0, a1, b0, b1), @moons2.ProperCrossing)
  assert_true(@moons2.edge_or_vertex_crossing(a0, a1, b0, b1))
  let inter = @moons2.get_intersection(a0, a1, b0, b1)
  assert_true(inter.approx_equals(z, max_error=1.0e-15))
  let inter_rev = @moons2.get_intersection(a1, a0, b1, b0)
  assert_true(inter_rev.approx_equals(z, max_error=1.0e-15))

  // Antipodal edges must NOT cross
  assert_eq(@moons2.crossing_sign(a0, a1, b0.neg(), b1.neg()), -1)
  assert_eq(
    @moons2.classify_crossing(a0, a1, b0.neg(), b1.neg()),
    @moons2.Disjoint,
  )

  // Shared vertex classification
  assert_eq(@moons2.crossing_sign(a0, z, z, b1), 0)
  assert_eq(@moons2.classify_crossing(a0, z, z, b1), @moons2.SharedVertex)

  // angle_contains_vertex tiling invariant: exactly 1 of 4 quadrants contains z
  let dirs = [
    @moons2.S2Point::from_raw(1.0, 0.0, 0.0),
    @moons2.S2Point::from_raw(0.0, 1.0, 0.0),
    @moons2.S2Point::from_raw(-1.0, 0.0, 0.0),
    @moons2.S2Point::from_raw(0.0, -1.0, 0.0),
  ]
  let mut contained_count = 0
  for k = 0; k < 4; k = k + 1 {
    if @moons2.angle_contains_vertex(dirs[(k + 1) & 3], z, dirs[k]) {
      contained_count = contained_count + 1
    }
  }
  assert_eq(contained_count, 1)

  // turn_angle checks
  assert_close(@moons2.turn_angle(x, y, x.neg()), 0.0, 1.0e-15)
  assert_close(@moons2.turn_angle(x, y, z), @math.PI / 2.0, 1.0e-15)
  assert_close(@moons2.turn_angle(x, y, z.neg()), -@math.PI / 2.0, 1.0e-15)
  assert_close(@moons2.turn_angle(x, y, x), -@math.PI, 1.0e-15)
}

// ============================================================================
// 6. S1Angle, S1ChordAngle, R1Interval, S1Interval, S2Point, S2LatLng & Metrics
// ============================================================================

///|
test "S1Angle and S1ChordAngle golden vectors (Googleplex 10km)" {
  let a = @moons2.S1Angle::from_radians(10000.0 / @moons2.EARTH_RADIUS_METERS)
  assert_rel_close(a.radians(), 0.0015696098420815538, 1.0e-12)
  let ca = @moons2.S1ChordAngle::from_s1_angle(a)
  assert_rel_close(ca.length2, 2.4636745505514236e-06, 1.0e-12)
  assert_rel_close(ca.to_angle().radians(), a.radians(), 1.0e-12)
  let gplex = @moons2.S2LatLng::from_degrees(37.4219999, -122.0840575).to_point()
  let caltrain = @moons2.S2LatLng::from_degrees(37.3943, -122.0760).to_point()
  let ferry = @moons2.S2LatLng::from_degrees(37.7955, -122.3937).to_point()
  let d_cal = @moons2.S1ChordAngle::between_points(gplex, caltrain)
  let d_ferry = @moons2.S1ChordAngle::between_points(gplex, ferry)
  assert_rel_close(d_cal.length2, 2.4620650447642872e-07, 1.0e-10)
  assert_rel_close(d_ferry.length2, 6.0823454561693567e-05, 1.0e-10)
  assert_true(d_cal < ca)
  assert_true(d_ferry > ca)
  assert_true(@moons2.S1ChordAngle::zero().is_valid())
  assert_true(@moons2.S1ChordAngle::right().is_valid())
  assert_true(@moons2.S1ChordAngle::straight().is_valid())
  assert_true(@moons2.S1ChordAngle::negative().is_valid())
  assert_true(@moons2.S1ChordAngle::negative().is_negative())
  assert_true(@moons2.S1ChordAngle::negative().is_special())
  assert_true(@moons2.S1ChordAngle::infinity().is_valid())
  assert_true(@moons2.S1ChordAngle::infinity().is_special())
  let invalid_ca : @moons2.S1ChordAngle = { length2: 5.0, }
  assert_false(invalid_ca.is_valid())
  assert_close(@moons2.S1ChordAngle::right().sin2(), 1.0, 1.0e-15)
  assert_close(@moons2.S1ChordAngle::right().cos(), 0.0, 1.0e-15)
  assert_close(@moons2.S1ChordAngle::right().sin(), 1.0, 1.0e-15)
  let sum_chord = @moons2.S1ChordAngle::right() + @moons2.S1ChordAngle::right()
  assert_close(sum_chord.length2, 4.0, 1.0e-15)
  let exp_chord = @moons2.S1ChordAngle::from_s1_angle(
    @moons2.S1Angle::from_degrees(30.0),
  ).expanded(@moons2.S1Angle::from_degrees(15.0).radians())
  assert_close(exp_chord.degrees(), 45.0, 1.0e-12)
  assert_close(
    @moons2.S1Angle::from_degrees(540.0).normalize().degrees(),
    180.0,
    1.0e-12,
  )
  assert_close(
    @moons2.S1Angle::from_degrees(-180.0).normalize().degrees(),
    180.0,
    1.0e-12,
  )
  assert_close(
    @moons2.S1Angle::from_degrees(-270.0).normalize().degrees(),
    90.0,
    1.0e-12,
  )
}

///|
test "R1Interval and S1Interval wrapping antimeridian" {
  let r_empty = @moons2.R1Interval::empty()
  assert_true(r_empty.is_empty())
  let r1 = @moons2.R1Interval::from_point_pair(3.0, 1.0)
  assert_eq(r1, @moons2.R1Interval::new(1.0, 3.0))
  assert_close(r1.center(), 2.0, 1.0e-15)
  assert_close(r1.length(), 2.0, 1.0e-15)
  assert_true(r1.contains_point(2.0))
  assert_true(r1.interior_contains_point(2.0))
  assert_false(r1.interior_contains_point(1.0))
  assert_close(r1.clamp_point(5.0), 3.0, 1.0e-15)
  assert_eq(
    r1.union(@moons2.R1Interval::new(2.0, 5.0)),
    @moons2.R1Interval::new(1.0, 5.0),
  )
  assert_eq(
    r1.intersection(@moons2.R1Interval::new(2.0, 5.0)),
    @moons2.R1Interval::new(2.0, 3.0),
  )

  // Antimeridian wrapping S1Interval [170 deg, -170 deg]
  let lo = @moons2.S1Angle::from_degrees(170.0).radians()
  let hi = @moons2.S1Angle::from_degrees(-170.0).radians()
  let anti = @moons2.S1Interval::new(lo, hi)
  assert_true(anti.is_inverted())
  assert_false(anti.is_empty())
  assert_false(anti.is_full())
  assert_close(
    anti.length(),
    @moons2.S1Angle::from_degrees(20.0).radians(),
    1.0e-14,
  )
  assert_true(
    anti.contains_point(@moons2.S1Angle::from_degrees(179.0).radians()),
  )
  assert_true(
    anti.contains_point(@moons2.S1Angle::from_degrees(-179.0).radians()),
  )
  assert_true(
    anti.contains_point(@moons2.S1Angle::from_degrees(180.0).radians()),
  )
  assert_true(
    anti.contains_point(@moons2.S1Angle::from_degrees(-180.0).radians()),
  )
  assert_false(anti.contains_point(0.0))
  assert_close(anti.center().abs(), @math.PI, 1.0e-14)
  assert_eq(
    @moons2.S1Interval::empty().complement(),
    @moons2.S1Interval::full(),
  )
  assert_eq(
    @moons2.S1Interval::full().complement(),
    @moons2.S1Interval::empty(),
  )
  assert_close(
    anti.get_directed_hausdorff_distance(
      @moons2.S1Interval::from_point(@math.PI),
    ),
    @moons2.S1Angle::from_degrees(10.0).radians(),
    1.0e-14,
  )
}

///|
test "S2Point, S2LatLng, 6-face frames, quadratic projection & metrics" {
  assert_eq(@moons2.S2Point::new(0.0, 0.0, 0.0), Err(@moons2.ZeroVector))
  assert_eq(
    @moons2.S2Point::new(@double.not_a_number, 0.0, 1.0),
    Err(@moons2.NonFiniteValue),
  )
  assert_true(@moons2.S2Point::origin().is_unit())
  let bj = @moons2.S2LatLng::from_degrees(39.9042, 116.4074)
  let sf = @moons2.S2LatLng::from_degrees(37.7749, -122.4194)
  assert_close(
    bj.get_distance(sf).radians(),
    bj.to_point().distance(sf.to_point()).radians(),
    1.0e-13,
  )
  assert_true(
    @moons2.S2LatLng::from_point(bj.to_point()).approx_equals(
      bj,
      max_error=1.0e-14,
    ),
  )
  for f = 0; f < 6; f = f + 1 {
    let u = @moons2.get_u_axis(f)
    let v = @moons2.get_v_axis(f)
    let w = @moons2.get_norm(f)
    assert_eq(u.cross(v), w)
    assert_close(u.dot(v), 0.0, 1.0e-15)
    assert_close(u.dot(w), 0.0, 1.0e-15)
    assert_close(v.dot(w), 0.0, 1.0e-15)
    let p = @moons2.face_uv_to_xyz(f, 0.3, -0.7)
    let uvw = @moons2.face_xyz_to_uvw(f, p)
    assert_close(uvw.x, 0.3, 1.0e-15)
    assert_close(uvw.y, -0.7, 1.0e-15)
    assert_close(uvw.z, 1.0, 1.0e-15)
  }
  let samples = [0.0, 0.125, 0.25, 0.5, 0.75, 0.875, 1.0]
  for k = 0; k < samples.length(); k = k + 1 {
    let s = samples[k]
    assert_close(@moons2.uv_to_st(@moons2.st_to_uv(s)), s, 1.0e-15)
  }
  for lvl = 0; lvl <= 30; lvl = lvl + 5 {
    assert_true(@moons2.min_area(lvl) < @moons2.avg_area(lvl))
    assert_true(@moons2.avg_area(lvl) < @moons2.max_area(lvl))
    assert_true(@moons2.min_width(lvl) < @moons2.avg_width(lvl))
    assert_true(@moons2.avg_width(lvl) < @moons2.max_width(lvl))
    assert_true(@moons2.min_edge(lvl) < @moons2.avg_edge(lvl))
    assert_true(@moons2.avg_edge(lvl) < @moons2.max_edge(lvl))
    assert_true(@moons2.min_diag(lvl) < @moons2.avg_diag(lvl))
    assert_true(@moons2.avg_diag(lvl) < @moons2.max_diag(lvl))
    assert_true(@moons2.min_angle_span(lvl) < @moons2.avg_angle_span(lvl))
    assert_true(@moons2.avg_angle_span(lvl) < @moons2.max_angle_span(lvl))
    let e = @moons2.avg_edge(lvl)
    assert_eq(@moons2.max_level_for_edge(e), lvl)
    assert_eq(@moons2.min_level_for_edge(e), lvl)
  }
}

// ============================================================================
// 7. S2Cell Bounds & Exact Face-Basis (u, v, w) Distances
// ============================================================================

///|
test "S2Cell bounds (cap, rect incl. poles & antimeridian) and exact distances" {
  let test_tokens = [
    "1", "3", "5", "7", "9", "b", "808fbb", "35f053", "500001", "b00001", "6fffff",
    "700001", "000001", "808fba02798e1a27", "0800000000000007",
  ]
  for idx = 0; idx < test_tokens.length(); idx = idx + 1 {
    let id = match @moons2.S2CellId::from_token(test_tokens[idx]) {
      Ok(v) => v
      Err(_) => fail("valid token failed")
    }
    let cell = @moons2.S2Cell::from_id(id)
    let cap = cell.get_cap_bound()
    let rect = cell.get_rect_bound()
    let center = cell.get_center()
    assert_true(cell.contains_point(center))
    assert_true(
      @moons2.S1ChordAngle::between_points(cap.center, center).length2 <=
      cap.radius.length2,
    )
    let center_ll = @moons2.S2LatLng::from_point(center)
    assert_true(rect.lat.contains_point(center_ll.lat.radians))
    assert_true(rect.lng.contains_point(center_ll.lng.radians))
    for k = 0; k < 4; k = k + 1 {
      let v = cell.get_vertex(k)
      // Exact vertex containment in bounding cap with zero fudge (audit finding #17)
      assert_true(
        @moons2.S1ChordAngle::between_points(cap.center, v).length2 <=
        cap.radius.length2,
      )
      let vll = @moons2.S2LatLng::from_point(v)
      assert_true(rect.lat.contains_point(vll.lat.radians))
      assert_true(rect.lng.contains_point(vll.lng.radians))
      // Edge midpoint also contained in cell, cap, and rect
      let mid = v.add(cell.get_vertex((k + 1) & 3)).normalize()
      assert_true(cell.contains_point(mid))
      assert_true(
        @moons2.S1ChordAngle::between_points(cap.center, mid).length2 <=
        cap.radius.length2,
      )
    }
    assert_eq(cell.get_distance_to_point(center), @moons2.S1ChordAngle::zero())
    assert_true(cell.get_boundary_distance_to_point(center).length2 > 0.0)
    let nbrs = id.edge_neighbors()
    for k = 0; k < 4; k = k + 1 {
      assert_close(
        cell.get_distance_to_cell(@moons2.S2Cell::from_id(nbrs[k])).length2,
        0.0,
        1.0e-28,
      )
    }
  }
  let f0 = @moons2.S2Cell::from_face(0)
  let c0 = @moons2.S2Point::from_raw(1.0, 0.0, 0.0)
  assert_close(
    f0.get_boundary_distance_to_point(c0).radians(),
    @math.PI / 4.0,
    1.0e-14,
  )
  let anti_dist = f0.get_distance_to_point(
    @moons2.S2Point::from_raw(-1.0, 0.0, 0.0),
  )
  assert_close(anti_dist.radians(), @math.acos(-1.0 / 3.0.sqrt()), 1.0e-14)
  let edge_proj_dist = f0.get_distance_to_point(
    @moons2.S2Point::from_raw(0.0, 1.0, 0.0),
  )
  assert_close(edge_proj_dist.radians(), @math.PI / 4.0, 1.0e-14)
  let f3 = @moons2.S2Cell::from_face(3)
  assert_close(
    f0.get_distance_to_cell(f3).radians(),
    @math.acos(1.0 / 3.0),
    1.0e-14,
  )
  let e_cross_a = @moons2.S2Point::from_raw(0.0, 1.0, 0.0)
  let e_cross_b = @moons2.S2Point::from_raw(1.0, 0.0, 0.0)
  assert_eq(
    f0.get_distance_to_edge(e_cross_a, e_cross_b),
    @moons2.S1ChordAngle::zero(),
  )
  let e_far_a = @moons2.S2Point::from_raw(-1.0, 0.1, 0.0).normalize()
  let e_far_b = @moons2.S2Point::from_raw(-1.0, -0.1, 0.0).normalize()
  assert_true(f0.get_distance_to_edge(e_far_a, e_far_b).length2 > 1.0)
}

///|
test "additional invariants: from_face_pos_level, approx_area, inward edges, vertex_crossing XOR & S2Region" {
  // from_face_pos_level round-trip across levels and faces
  let ids = [
    @moons2.S2CellId::from_face(0),
    @moons2.S2CellId::from_face(5),
    @moons2.S2CellId::from_raw(0x808fbb0000000000UL),
    @moons2.S2CellId::from_raw(0x35f052b9d91e0311UL),
  ]
  for k = 0; k < ids.length(); k = k + 1 {
    let id = ids[k]
    assert_eq(
      @moons2.S2CellId::from_face_pos_level(id.face(), id.pos(), id.level()),
      id,
    )
  }

  // approx_area accuracy & inward edge normals
  let cell_l10 = @moons2.S2Cell::from_id(
    @moons2.S2CellId::from_raw(0x808fbb0000000000UL),
  )
  assert_rel_close(cell_l10.approx_area(), cell_l10.exact_area(), 0.01)
  let cell_l0 = @moons2.S2Cell::from_face(0)
  assert_eq(cell_l0.approx_area(), cell_l0.average_area())
  let center = cell_l10.get_center()
  for k = 0; k < 4; k = k + 1 {
    let e = cell_l10.get_edge(k)
    assert_true(e.is_unit())
    // Inward edge normal has positive dot product with cell center
    assert_true(e.dot(center) > 0.0)
    // Edge normal is orthogonal to the two endpoints of edge k
    assert_close(e.dot(cell_l10.get_vertex(k)), 0.0, 1.0e-14)
    assert_close(e.dot(cell_l10.get_vertex((k + 1) & 3)), 0.0, 1.0e-14)
  }

  // vertex_crossing XOR consistency with angle_contains_vertex (crucial for S2Loop!)
  let v0 = @moons2.S2Point::from_raw(0.0, -1.0, 0.0)
  let v1 = @moons2.S2Point::from_raw(0.0, 0.0, 1.0)
  let v2 = @moons2.S2Point::from_raw(1.0, 0.0, 0.0)
  let outside_origin = @moons2.S2Point::from_raw(1.0, -1.0, 0.2).normalize()
  let xor_cross = @moons2.vertex_crossing(outside_origin, v1, v0, v1) !=
    @moons2.vertex_crossing(outside_origin, v1, v1, v2)
  assert_eq(xor_cross, @moons2.angle_contains_vertex(v0, v1, v2))

  // sign_checked rejects non-finite and zero vectors
  assert_eq(
    @moons2.sign_checked(@moons2.S2Point::from_raw(0.0, 0.0, 0.0), v1, v2),
    Err(@moons2.ZeroVector),
  )
  assert_eq(
    @moons2.sign_checked(
      @moons2.S2Point::from_raw(@double.not_a_number, 0.0, 1.0),
      v1,
      v2,
    ),
    Err(@moons2.NonFiniteValue),
  )

  // S2Region trait dispatch on S2Cell
  let region : &@moons2.S2Region = cell_l10
  assert_true(region.contains_point(center))
  assert_true(region.contains_cell(cell_l10))
  assert_true(region.may_intersect(cell_l10))
  assert_eq(region.get_cell_union_bound(), [cell_l10.id])
}

///|
test "audit regressions: P0 blockers #1-#4 (get_u_norm, S1Interval sentinels, S2Cell::contains_point, antipodal cross)" {
  // Finding #1: Google S2 GetUNorm points in -u direction (u*W - U) for all 6 faces
  assert_eq(
    @moons2.get_u_norm(0, 0.0),
    @moons2.S2Point::from_raw(0.0, -1.0, 0.0),
  )
  for f = 0; f < 6; f = f + 1 {
    let u_axis = @moons2.get_u_axis(f)
    let w_axis = @moons2.get_norm(f)
    let expected = w_axis.mul(0.25).sub(u_axis)
    assert_eq(@moons2.get_u_norm(f, 0.25), expected)
    // Verify S2Cell::get_edge_raw remains strictly inward-pointing for all 4 edges
    let cell = @moons2.S2Cell::from_face(f)
    let center = cell.get_center()
    for k = 0; k < 4; k = k + 1 {
      assert_true(cell.get_edge_raw(k).dot(center) > 0.0)
    }
  }

  // Finding #2: S1Interval sentinels use exact endpoint equality, avoiding rounded subtraction
  let p = @math.PI
  let delta = @math.scalbn(1.0, -51)
  let q = -p + delta
  let i_int = @moons2.S1Interval::new(p, q)
  assert_false(i_int.is_empty())
  assert_false(i_int.is_full())
  assert_true(i_int.is_inverted())
  assert_true(i_int.contains_point(p))
  assert_close(i_int.length(), delta, 1.0e-30)
  let j_int = @moons2.S1Interval::new(q, p)
  assert_false(j_int.is_full())
  assert_false(j_int.is_empty())
  assert_false(j_int.interior_contains_point(q))
  // 2*pi - 2^-51 rounds to 2*pi in binary64 (half-ULP tie to even), whereas 2*pi - 2^-50 is strictly < 2*pi
  assert_true(j_int.length() <= 2.0 * @math.PI)
  let j_int_2 = @moons2.S1Interval::new(-p + @math.scalbn(1.0, -50), p)
  assert_false(j_int_2.is_full())
  assert_true(j_int_2.length() < 2.0 * @math.PI)

  // Finding #3: S2Cell::from_point(p).contains_point(p) invariant on exact 1-ULP boundary witness
  let witness_p = @moons2.S2Point::from_raw(1.0, -0.9999999975164732, 0.0)
  let witness_cell = @moons2.S2Cell::from_point(witness_p)
  assert_eq(witness_cell.id.to_token(), "0800000000000007")
  assert_true(witness_cell.contains_point(witness_p))
  // Also test normalized version
  let witness_unit = witness_p.normalize()
  assert_true(
    @moons2.S2Cell::from_point(witness_unit).contains_point(witness_unit),
  )
}

///|
test "audit regressions: P1 majors #5-#14 and P2 #16" {
  // Finding #5: point_to_edge_distance full accuracy near 90 deg
  let t30 = @math.scalbn(1.0, -30)
  let e_a = @moons2.S2Point::from_raw(1.0, 0.0, 0.0)
  let e_b = @moons2.S2Point::from_raw(0.0, 1.0, 0.0)
  let near_pole = @moons2.S2Point::from_raw(t30, t30, 1.0).normalize()
  let d_near90 = @moons2.point_to_edge_distance(near_pole, e_a, e_b)
  assert_close(d_near90.length2, 1.999999997365822, 1.0e-13)

  // Finding #6: subnormal & huge vector normalization in S2Point::new and S2Point::normalize
  let sub1 = @math.scalbn(1.0, -537)
  let sub2 = @math.scalbn(1.0, -538)
  match @moons2.S2Point::new(sub1, sub2, 0.0) {
    Ok(u) => {
      assert_true(u.is_unit())
      assert_close(u.x, 0.8944271909999159, 1.0e-15)
      assert_close(u.y, 0.4472135954999579, 1.0e-15)
    }
    Err(_) => fail("subnormal S2Point::new should succeed")
  }
  assert_eq(
    @moons2.S2Point::from_raw(1.0e308, 0.0, 0.0).normalize(),
    @moons2.S2Point::from_raw(1.0, 0.0, 0.0),
  )
  assert_eq(
    @moons2.S2Point::from_raw(@math.scalbn(1.0, -600), 0.0, 0.0).normalize(),
    @moons2.S2Point::from_raw(1.0, 0.0, 0.0),
  )

  // Finding #7: exact S1ChordAngle::get_s2_point_constructor_max_error
  assert_close(
    @moons2.S1ChordAngle::right().get_s2_point_constructor_max_error(),
    1.9984014443252826e-15,
    1.0e-28,
  )
  assert_close(
    @moons2.S1ChordAngle::zero().get_s2_point_constructor_max_error(),
    16.0 * @moons2.DBL_EPSILON * @moons2.DBL_EPSILON,
    1.0e-40,
  )

  // Finding #8: R1Interval equality treats all empty intervals as equal
  assert_eq(@moons2.R1Interval::new(2.0, 1.0), @moons2.R1Interval::empty())
  let disjoint_inter = @moons2.R1Interval::new(0.0, 1.0).intersection(
    @moons2.R1Interval::new(3.0, 4.0),
  )
  assert_eq(disjoint_inter, @moons2.R1Interval::empty())

  // Finding #9 & #10: S2LatLng::normalized non-finite -> invalid, IEEE remainder nearest-even preserving -pi
  let inf_ll = @moons2.S2LatLng::from_radians(@double.infinity, 0.0).normalized()
  assert_false(inf_ll.is_valid())
  assert_eq(inf_ll, @moons2.S2LatLng::invalid())
  let nan_ll = @moons2.S2LatLng::from_radians(0.0, @double.not_a_number).normalized()
  assert_false(nan_ll.is_valid())
  let neg_pi_ll = @moons2.S2LatLng::from_radians(0.0, -@math.PI).normalized()
  assert_eq(neg_pi_ll.lng.radians, -@math.PI)
  assert_eq(
    @moons2.S2CellId::from_lat_lng(neg_pi_ll).to_token(),
    "7000000000000001",
  )
  // Nearest-even tie checks on odd multiples of PI
  assert_eq(
    @moons2.S2LatLng::from_radians(0.0, 3.0 * @math.PI).normalized().lng.radians,
    -@math.PI,
  )
  assert_eq(
    @moons2.S2LatLng::from_radians(0.0, -3.0 * @math.PI).normalized().lng.radians,
    @math.PI,
  )
  assert_eq(
    @moons2.S2LatLng::from_radians(0.0, 5.0 * @math.PI).normalized().lng.radians,
    @math.PI,
  )
  assert_eq(
    @moons2.S2LatLng::from_radians(0.0, -5.0 * @math.PI).normalized().lng.radians,
    -@math.PI,
  )

  // Finding #11: S2LatLng::from_point signed zero canonicalization
  let p_pos_zero = @moons2.S2Point::from_raw(-1.0, 0.0, 0.0)
  let p_neg_zero = @moons2.S2Point::from_raw(-1.0, -0.0, 0.0)
  assert_eq(p_pos_zero, p_neg_zero)
  assert_eq(
    @moons2.S2LatLng::from_point(p_pos_zero),
    @moons2.S2LatLng::from_point(p_neg_zero),
  )
  assert_eq(@moons2.S2LatLng::from_point(p_neg_zero).lng.radians, @math.PI)
  assert_eq(
    @moons2.S2LatLng::from_point(@moons2.S2Point::from_raw(-0.0, -0.0, 1.0)).lng.radians,
    0.0,
  )

  // Finding #13: S2Point::is_unit strict 5*DBL_EPSILON threshold
  let not_unit = @moons2.S2Point::from_raw(
    1.0 + @math.scalbn(1.0, -47),
    0.0,
    0.0,
  )
  assert_false(not_unit.is_unit())

  // Finding #14: S2LatLng::get_distance exact upstream Haversine parity
  let d_qtr = @moons2.S2LatLng::from_radians(0.0, 0.0).get_distance(
    @moons2.S2LatLng::from_radians(0.0, @math.PI / 2.0),
  )
  assert_close(d_qtr.radians(), 1.5707963267948963, 1.0e-15)

  // Finding #16: vertex_crossing reversed identical edge (a == d && b == c) returns true
  assert_true(@moons2.vertex_crossing(e_a, e_b, e_b, e_a))
}
