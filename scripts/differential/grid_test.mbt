///|
/// Integer cube coordinates. A vertex is on all faces where |axis| == n.
/// No wrap, neighbor or floating-point projection code from the library.
fn cube(face : Int32, u : Int32, v : Int32, n : Int32) -> (Int32, Int32, Int32) {
  match face {
    0 => (n, u, v)
    1 => (-u, n, v)
    2 => (-u, -v, n)
    3 => (-n, -v, -u)
    4 => (v, -n, -u)
    _ => (v, u, -n)
  }
}

///|
fn axes(face : Int32, x : Int32, y : Int32, z : Int32) -> (Int32, Int32) {
  match face {
    0 => (y, z)
    1 => (-x, z)
    2 => (-x, -y)
    3 => (-z, -y)
    4 => (-z, x)
    _ => (y, x)
  }
}

///|
/// Scalar Hilbert rotations, independently of the library's lookup tables.
fn grid_id(face : Int32, i : Int32, j : Int32, level : Int32) -> UInt64 {
  let mut x = if face % 2 == 0 { i } else { j }
  let mut y = if face % 2 == 0 { j } else { i }
  let mut h = face.to_uint64()
  for k = level - 1; k >= 0; k = k - 1 {
    let rx = (x >> k) & 1
    let ry = (y >> k) & 1
    h = (h << 2) | ((3 * rx) ^ ry).to_uint64()
    if ry == 0 {
      let last = (1 << k) - 1
      let tmp = x
      x = if rx == 1 { last - y } else { y }
      y = if rx == 1 { last - tmp } else { tmp }
    }
  }
  ((h << 1) | 1UL) << (60 - 2 * level)
}

///|
let corners : ReadOnlyArray[(Int32, Int32)] = [(0, 0), (1, 0), (1, 1), (0, 1)]

///|
fn check_corner(p : @moons2.S2Point, level : Int32) -> Unit raise {
  let (x, y, z) = (p.x, p.y, p.z)
  let axis = if z.abs() >= x.abs() && z.abs() >= y.abs() {
    2
  } else if y.abs() >= x.abs() {
    1
  } else {
    0
  }
  let face = if [x, y, z][axis] < 0 { axis + 3 } else { axis }
  let (u, v) = axes(
    face,
    if x > 0 {
      1
    } else {
      -1
    },
    if y > 0 {
      1
    } else {
      -1
    },
    if z > 0 {
      1
    } else {
      -1
    },
  )
  // Even at L30 one ulp is much smaller than one grid interval.
  let n = 1 << level
  let i = if u < 0 { 0 } else { n - 1 }
  let j = if v < 0 { 0 } else { n - 1 }
  let id = @moons2.S2CellId::from_point(p).parent(level)
  assert_eq(id.value, grid_id(face, i, j, level))
  let masks : Map[UInt64, Int32] = Map([])
  for k, offset in corners {
    let a = i + offset.0
    let b = j + offset.1
    let (cx, cy, cz) = cube(face, a - n + a, b - n + b, n)
    for axis, w in [cx, cy, cz] {
      if w != n && w != -n {
        continue
      }
      let f = if w < 0 { axis + 3 } else { axis }
      let (s, t) = axes(f, cx, cy, cz)
      // Subtract before adding to keep +2^31 out of Int32 at L30.
      let r = n + (s - n) / 2
      let c = n + (t - n) / 2
      for dx in [r - 1, r] {
        for dy in [c - 1, c] {
          if dx >= 0 && dx < n && dy >= 0 && dy < n {
            let other = grid_id(f, dx, dy, level)
            if other != id.value {
              masks[other] = masks.get(other).unwrap_or(0) | (1 << k)
            }
          }
        }
      }
    }
  }
  // An edge neighbor shares two consecutive vertices. A diagonal shares one.
  let edges = id.edge_neighbors()
  assert_eq(edges.length(), 4)
  for k, neighbor in edges {
    assert_eq(masks.get(neighbor.value), Some((1 << k) | (1 << ((k + 1) % 4))))
  }
  let got = id.all_neighbors(level).map(c => c.value)
  got.sort()
  let expected = masks.keys().to_array()
  expected.sort()
  assert_eq(got, expected)
}

///|
test "integer cube incidence at all eight vertices and adjacent binary64 inputs L0-L30" {
  let scales = [0.9999999999999999, 1.0, 1.0000000000000002]
  let mut trials = 0
  for x in [-1.0, 1.0] {
    for y in [-1.0, 1.0] {
      for z in [-1.0, 1.0] {
        for a in scales {
          for b in scales {
            let p = @moons2.S2Point::from_raw(x * a, y * b, z)
            for level in 0..<31 {
              check_corner(p, level)
              trials += 1
            }
          }
        }
      }
    }
  }
  assert_eq(trials, 2232)
}
