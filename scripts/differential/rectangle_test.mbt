///|
/// These fixtures are strictly nested convex quadrilaterals. The four
/// inward great-circle half-spaces suffice for containment. A separating
/// side of either polygon certifies disjointness without winding tests.
priv struct Quad {
  vertices : Array[@moons2.S2Point]
  normals : Array[@moons2.S2Point]
}

///|
fn quad(vertices : Array[@moons2.S2Point]) -> Quad {
  let normals = Array::makei(4, i => {
    vertices[i].cross(vertices[(i + 1) % 4]).normalize()
  })
  { vertices, normals, }
}

///|
fn encloses(a : Quad, b : Quad) -> Bool {
  a.normals.all(n => b.vertices.all(v => n.dot(v) > 1.0e-13))
}

///|
fn separated(a : Quad, b : Quad) -> Bool {
  a.normals.any(n => b.vertices.all(v => n.dot(v) < -1.0e-13)) ||
  b.normals.any(n => a.vertices.all(v => n.dot(v) < -1.0e-13))
}

///|
/// Quadratic projection at grid corners, scaled by 3*n^2. Coordinates
/// are exact integers at the tested levels (0 through 10).
fn grid_quad(face : Int32, i : Int32, j : Int32, level : Int32) -> Quad {
  let n = 1 << level
  fn project(k : Int32) -> Int32 {
    let t = 2 * k - n
    t * (2 * n + t.abs())
  }
  let vertices = []
  for (dx, dy) in corners {
    let (x, y, z) = cube(face, project(i + dx), project(j + dy), 3 * n * n)
    vertices.push(
      @moons2.S2Point::from_raw(x.to_double(), y.to_double(), z.to_double()).normalize(),
    )
  }
  quad(vertices)
}

///|
/// Partition all six faces by the returned ID intervals. This checks every
/// emitted cell and the entire exterior complement, including gaps between
/// the frozen probes. No S2Cell or region predicate decides the geometry.
fn check_rect_cover(
  ids : Array[@moons2.S2CellId],
  shell : Quad,
  hole : Quad,
  interior : Bool,
) -> Int32 raise {
  check_canonical(ids, 0, 10, 1, 24, interior)
  assert_false(ids.is_empty())
  let mut used = 0
  let mut gaps = 0
  fn visit(face : Int32, i : Int32, j : Int32, level : Int32) -> Unit raise {
    let value = grid_id(face, i, j, level)
    let radius = 1UL << (60 - 2 * level)
    let covered = ids.any(id => id.value == value)
    if !covered {
      if ids.any(id => value - radius < id.value && id.value < value + radius) {
        assert_true(level < 10)
        for (dx, dy) in corners {
          visit(face, 2 * i + dx, 2 * j + dy, level + 1)
        }
        return
      }
      if interior {
        return
      }
      gaps += 1
    } else {
      used += 1
    }
    let cell = grid_quad(face, i, j, level)
    let id : @moons2.S2CellId = { value, }
    if interior {
      if !encloses(shell, cell) || !separated(hole, cell) {
        fail("interior outside shell or touching hole: \{id.to_token()}")
      }
    } else if covered {
      if separated(shell, cell) || encloses(hole, cell) {
        fail("exterior cell misses polygon: \{id.to_token()}")
      }
    } else if !separated(shell, cell) && !encloses(hole, cell) {
      fail("uncovered shell in \{id.to_token()}")
    }
  }
  for face in 0..<6 {
    visit(face, 0, 0, 0)
  }
  assert_eq(used, ids.length())
  gaps
}
