///|
fn binary64(field : StringView) -> Double raise {
  @string.parse_uint64(field, radix=16).reinterpret_as_double()
}

///|
test "upstream cells: XYZ, edge order and unique same-level neighborhood" {
  let mut count = 0
  let mut seams = 0
  for line in cells_data.split("\n") {
    let row = line.split(" ").to_array()
    let level = @string.parse_int(row[2])
    let p = @moons2.S2Point::from_raw(
      binary64(row[3]),
      binary64(row[4]),
      binary64(row[5]),
    )
    let id = @moons2.S2CellId::from_point(p).parent(level)
    if id.to_token() != row[6].to_owned() {
      fail("XYZ row \{count}: \{line}, got \{id.to_token()}")
    }
    let edges = id.edge_neighbors()
    assert_eq(edges.length(), 4)
    for i, edge in edges {
      assert_eq(edge.to_token(), row[8 + i].to_owned())
    }
    if edges.any(n => n.face() != id.face()) {
      seams += 1
    }
    let all = id.all_neighbors(level).map(n => n.to_token())
    all.sort()
    assert_eq(all.length(), row.length() - 12)
    for i, token in all {
      assert_eq(token, row[12 + i].to_owned())
    }
    count += 1
  }
  assert_eq(count, 2662)
  assert_true(seams > 0)
  println("M2 XYZ: \{count} checked, \{seams} with cross-face edges")
}

///|
test "upstream degrees: any difference from frozen XYZ must be a bracketed face tie" {
  let mut changed = 0
  let mut count = 0
  for line in cells_data.split("\n") {
    let row = line.split(" ").to_array()
    let ll = @moons2.S2LatLng::from_degrees(binary64(row[0]), binary64(row[1]))
    let p = @moons2.S2Point::from_raw(
      binary64(row[3]),
      binary64(row[4]),
      binary64(row[5]),
    )
    assert_true(ll.to_point().sub(p).norm() <= 2.0e-15)
    let leaf = @moons2.S2CellId::from_lat_lng(ll)
    assert_eq(leaf, @moons2.S2CellId::from_point(ll.to_point()))
    let id = leaf.parent(@string.parse_int(row[2]))
    if id.to_token() != row[6].to_owned() {
      if id.to_token() != row[7].to_owned() || count < 2200 {
        fail("degrees row \{count}: \{line}, got \{id.to_token()}")
      }
      changed += 1
    }
    count += 1
  }
  assert_eq(count, 2662)
  assert_eq(changed, 72)
}

///|
test "rounded degree projection: one exact leaf per seam and adjacent input" {
  let mut count = 0
  for line in seams_data.split("\n") {
    let row = line.split(" ").to_array()
    let ll = @moons2.S2LatLng::from_degrees(binary64(row[0]), binary64(row[1]))
    let expected = @moons2.S2CellId::from_token(row[2].to_owned()).unwrap()
    let leaf = @moons2.S2CellId::from_lat_lng(ll)
    if leaf != expected {
      fail("seam row \{count}: \{line}, got \{leaf.to_token()}")
    }
    assert_eq(@moons2.S2CellId::from_point(ll.to_point()), expected)
    count += 1
  }
  assert_eq(count, 736)
}

///|
test "Google S2 nested rectangles and gnomonic holes, steradians and parity" {
  let mut probes = 0
  let mut exterior_cells = 0
  let mut interior_cells = 0
  let mut gaps = 0
  let coverer = @moons2.S2RegionCoverer::new(
    @moons2.CovererOptions::default(max_level=10, max_cells=24),
  ).unwrap()
  for line in polygons_data.split("\n") {
    let row = line.split(" ").to_array()
    let rings = []
    let rectangles = []
    for r in 0..<2 {
      let vertices = []
      for j in 0..<4 {
        let i = 1 + r * 8 + 2 * j
        vertices.push(
          (@string.parse_double(row[i]), @string.parse_double(row[i + 1])),
        )
      }
      rings.push(@moons2.S2Loop::from_lat_lng_degrees(vertices).unwrap())
      rectangles.push(
        quad(
          vertices.map(v => @moons2.S2LatLng::from_degrees(v.0, v.1).to_point()),
        ),
      )
    }
    let poly = @moons2.S2Polygon::from_loops(rings).unwrap()
    let area = @string.parse_double(row[0])
    if !((poly.area() - area).abs() <= 2.0e-14) {
      fail("area \{poly.area()} vs \{area}: \{line}")
    }
    let outer = coverer.cover_polygon(poly)
    let inner = coverer.cover_polygon(poly, interior=true)
    // Google fixture lists the hole first. Derive nesting geometrically.
    let (shell, hole) = if encloses(rectangles[0], rectangles[1]) {
      (rectangles[0], rectangles[1])
    } else {
      (rectangles[1], rectangles[0])
    }
    assert_true(encloses(shell, hole))
    gaps += check_rect_cover(outer, shell, hole, false)
    ignore(check_rect_cover(inner, shell, hole, true))
    exterior_cells += outer.length()
    interior_cells += inner.length()
    for i = 17; i < row.length(); i = i + 4 {
      let p = @moons2.S2LatLng::from_degrees(
        @string.parse_double(row[i]),
        @string.parse_double(row[i + 1]),
      ).to_point()
      let inside = row[i + 2] == "1"
      let leaf = @moons2.S2CellId::from_token(row[i + 3].to_owned()).unwrap()
      if poly.contains_point(p) != inside ||
        (inside && !outer.any(id => id.contains(leaf))) ||
        (!inside && inner.any(id => id.contains(leaf))) {
        fail("probe \{i}: \{line}")
      }
      probes += 1
    }
  }
  assert_eq(probes, 305)
  assert_true(gaps > 0)
  println(
    "M2 rectangles: \{probes} probes, \{exterior_cells} exterior, \{interior_cells} interior, \{gaps} complement",
  )
}

///|
test "cap covers: all intersecting finest cells, interior subset, legal levels" {
  let mut count = 0
  let mut interiors = 0
  let mut excess = 0
  let mut off_step_excess = 0
  let mut total_hits = 0
  let mut total_allowed = 0
  for line in caps_data.split("\n") {
    let row = line.split(" ").to_array()
    let center = @moons2.S2LatLng::from_degrees(
      @string.parse_double(row[0]),
      @string.parse_double(row[1]),
    ).to_point()
    let cap = @moons2.S2Cap::from_center_angle(
      center,
      @moons2.S1Angle::from_degrees(@string.parse_double(row[2])),
    )
    let lo = @string.parse_int(row[3])
    let hi = @string.parse_int(row[4])
    let step = @string.parse_int(row[5])
    let budget = @string.parse_int(row[6])
    let split = 8 + @string.parse_int(row[7])
    let coverer = @moons2.S2RegionCoverer::new(
      @moons2.CovererOptions::default(
        min_level=lo,
        max_level=hi,
        level_mod=step,
        max_cells=budget,
      ),
    ).unwrap()
    let allowed : Map[String, Bool] = Map([])
    let hits = []
    for i in 8..<split {
      hits.push(@moons2.S2CellId::from_token(row[i].to_owned()).unwrap())
    }
    for i in split..<row.length() {
      allowed[row[i].to_owned()] = true
    }
    total_hits += hits.length()
    total_allowed += allowed.length()
    for interior in [false, true] {
      let ids = coverer.cover_cap(cap, interior~)
      check_canonical(ids, lo, hi, step, budget, interior)
      for id in ids {
        if interior {
          assert_true(allowed.contains(id.to_token()))
          interiors += 1
        } else {
          assert_true(hits.any(leaf => id.contains(leaf)))
        }
      }
      if ids.length() > budget {
        excess += 1
        if (hi - lo) % step != 0 {
          off_step_excess += 1
        }
      }
      if !interior {
        for leaf in hits {
          if !ids.any(id => id.contains(leaf)) {
            fail("cap \{count} missing \{leaf.to_token()}")
          }
        }
      }
    }
    count += 1
  }
  assert_eq(count, 30)
  assert_true(excess > 0 && off_step_excess > 0)
  // Empty interior is legal for a particular budget. Exercise this branch
  // non-vacuously somewhere in the corpus.
  assert_true(interiors > 0)
  println(
    "M2 cap: \{total_hits} hits, \{total_allowed} allowed, \{interiors} interior, \{excess} excess (\{off_step_excess} off-step)",
  )
}

///|
fn check_canonical(
  ids : Array[@moons2.S2CellId],
  lo : Int32,
  hi : Int32,
  step : Int32,
  budget : Int32,
  interior : Bool,
) -> Unit raise {
  let siblings : Map[@moons2.S2CellId, Int32] = Map([])
  for i, id in ids {
    let level = id.level()
    assert_true(
      id.is_valid() && level >= lo && level <= hi && (level - lo) % step == 0,
    )
    if i > 0 {
      assert_true(ids[i - 1] < id && !ids[i - 1].intersects(id))
    }
    // A reducible subtree always has a deepest complete sibling group.
    if level >= lo + step {
      let parent = id.parent(level - step)
      let count = siblings.get(parent).unwrap_or(0) + 1
      if count == 1 << (2 * step) {
        fail("mergeable cover at \{parent.to_token()}, level_mod=\{step}")
      }
      siblings[parent] = count
    }
  }
  // min_level outranks max_cells. Excess cells need distinct roots at lo.
  if ids.length() > budget {
    assert_false(interior)
    for i in 1..<ids.length() {
      assert_true(ids[i - 1].parent(lo) != ids[i].parent(lo))
    }
  }
}
