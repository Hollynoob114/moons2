///|
/// Hierarchically nested spherical polygon (`S2Polygon`) supporting multiple
/// disjoint shells, holes, and nested islands per Google S2 Geometry (`s2polygon.cc`).
///
/// Each stored `NestedLoop` holds a normalized loop (`depth % 2 == 0` for shells,
/// `depth % 2 == 1` for holes) together with its enclosing `parent_index`.

// ============================================================================
// Constructors
// ============================================================================

///|
/// Returns the empty polygon containing no loops.
pub fn S2Polygon::empty() -> S2Polygon {
  { loops: [], }
}

///|
/// Constructs an `S2Polygon` from a single `S2Loop` (`empty()` if loop is empty).
pub fn S2Polygon::from_loop(ring : S2Loop) -> S2Polygon {
  if ring.is_empty() {
    { loops: [], }
  } else {
    { loops: [{ ring, depth: 0, parent_index: None, }], }
  }
}

///|
/// Builds a validated nested `S2Polygon` from a list of non-crossing loops
/// (each representing a normalized boundary region). Computes each loop's
/// nesting `depth` (even = shell, odd = hole) and enclosing `parent_index`,
/// rejecting crossing, duplicate, or partially overlapping loops with
/// `Err(InvalidLoopNesting)`.
pub fn S2Polygon::from_loops(
  loops : Array[S2Loop],
) -> Result[S2Polygon, S2Error] {
  let active : Array[S2Loop] = []
  for i = 0; i < loops.length(); i = i + 1 {
    if !loops[i].is_empty() {
      active.push(loops[i])
    }
  }
  let m = active.length()
  if m == 0 {
    return Ok(S2Polygon::empty())
  }
  // Build containment matrix and validate pairwise nesting/disjointness.
  let contains_mat : Array[Array[Bool]] = []
  for i = 0; i < m; i = i + 1 {
    contains_mat.push(Array::make(m, false))
  }
  for i = 0; i < m; i = i + 1 {
    for j = i + 1; j < m; j = j + 1 {
      let a = active[i]
      let b = active[j]
      let a_in_b = b.contains_loop(a)
      let b_in_a = a.contains_loop(b)
      if a_in_b && b_in_a {
        // Duplicate/equal boundaries are invalid in S2Polygon.
        return Err(InvalidLoopNesting)
      }
      if a_in_b {
        contains_mat[j][i] = true
      } else if b_in_a {
        contains_mat[i][j] = true
      } else if a.intersects_loop(b) {
        // Crossing or partially overlapping loops.
        return Err(InvalidLoopNesting)
      }
    }
  }
  // Compute depth (number of strict enclosing ancestors) for every loop.
  let depths : Array[Int32] = Array::make(m, 0)
  for i = 0; i < m; i = i + 1 {
    let mut d = 0
    for p = 0; p < m; p = p + 1 {
      if p != i && contains_mat[p][i] {
        d = d + 1
      }
    }
    depths[i] = d
  }
  // Verify every loop with depth > 0 has a unique immediate parent at depth - 1.
  let raw_parents : Array[Int32?] = Array::make(m, None)
  for i = 0; i < m; i = i + 1 {
    if depths[i] > 0 {
      let target_depth = depths[i] - 1
      let mut found : Int32? = None
      for p = 0; p < m; p = p + 1 {
        if p != i && contains_mat[p][i] && depths[p] == target_depth {
          match found {
            None => found = Some(p)
            Some(_) => return Err(InvalidLoopNesting)
          }
        }
      }
      match found {
        None => return Err(InvalidLoopNesting)
        Some(p) => raw_parents[i] = Some(p)
      }
    }
  }
  // Order loops by ascending depth (stable on input order) so parents always precede children.
  let order : Array[Int32] = []
  let mut max_depth = 0
  for i = 0; i < m; i = i + 1 {
    if depths[i] > max_depth {
      max_depth = depths[i]
    }
  }
  for d = 0; d <= max_depth; d = d + 1 {
    for i = 0; i < m; i = i + 1 {
      if depths[i] == d {
        order.push(i)
      }
    }
  }
  let new_index : Array[Int32] = Array::make(m, 0)
  for pos = 0; pos < m; pos = pos + 1 {
    new_index[order[pos]] = pos
  }
  let nested : Array[NestedLoop] = []
  for pos = 0; pos < m; pos = pos + 1 {
    let orig = order[pos]
    let parent_index : Int32? = match raw_parents[orig] {
      None => None
      Some(p) => Some(new_index[p])
    }
    nested.push({ ring: active[orig], depth: depths[orig], parent_index, })
  }
  Ok({ loops: nested, })
}

///|
/// Constructs a nested `S2Polygon` from oriented rings following the standard
/// RFC 7946 / Google S2 oriented-ring convention:
/// - CCW rings (`area <= 2*pi`) represent shells (even depth: outer shells, islands)
/// - CW rings (`area > 2*pi`) represent holes (odd depth)
/// Validates that every ring's orientation matches its resulting nesting depth.
pub fn S2Polygon::from_oriented_rings(
  rings : Array[Array[S2Point]],
) -> Result[S2Polygon, S2Error] {
  let n = rings.length()
  if n == 0 {
    return Ok(S2Polygon::empty())
  }
  let norm_loops : Array[S2Loop] = []
  let was_cw : Array[Bool] = []
  for i = 0; i < n; i = i + 1 {
    let raw = match S2Loop::from_points(rings[i]) {
      Ok(l) => l
      Err(e) => return Err(e)
    }
    let is_cw = !raw.is_normalized()
    was_cw.push(is_cw)
    norm_loops.push(if is_cw { raw.invert() } else { raw })
  }
  let poly = match S2Polygon::from_loops(norm_loops) {
    Ok(p) => p
    Err(e) => return Err(e)
  }
  // Verify each ring's orientation matches its depth parity (even=CCW shell, odd=CW hole).
  for i = 0; i < poly.loops.length(); i = i + 1 {
    let nl = poly.loops[i]
    // Find matching normalized loop in input to check its original orientation.
    let mut matched_cw = false
    for j = 0; j < norm_loops.length(); j = j + 1 {
      if norm_loops[j] == nl.ring {
        matched_cw = was_cw[j]
        break
      }
    }
    let expect_cw = (nl.depth & 1) == 1
    if matched_cw != expect_cw {
      return Err(InvalidLoopNesting)
    }
  }
  Ok(poly)
}

///|
/// Convenience constructor converting oriented `(lat_deg, lng_deg)` rings
/// (CCW outer shells, CW holes, CCW islands) into a validated `S2Polygon`.
pub fn S2Polygon::from_oriented_lat_lng_degrees(
  rings : Array[Array[(Double, Double)]],
) -> Result[S2Polygon, S2Error] {
  let pt_rings : Array[Array[S2Point]] = []
  for r = 0; r < rings.length(); r = r + 1 {
    let ring = rings[r]
    if ring.length() < 3 {
      return Err(InvalidCoordinates)
    }
    let pts : Array[S2Point] = []
    for i = 0; i < ring.length(); i = i + 1 {
      let (lat, lng) = ring[i]
      if !lat.is_finite() || !lng.is_finite() {
        return Err(NonFiniteValue)
      }
      if lat < -90.0 || lat > 90.0 {
        return Err(InvalidCoordinates)
      }
      pts.push(S2LatLng::from_degrees(lat, lng).to_point())
    }
    pt_rings.push(pts)
  }
  S2Polygon::from_oriented_rings(pt_rings)
}

// ============================================================================
// Accessors, Area, Centroid & Containment
// ============================================================================

///|
/// Returns the number of nested loops in this polygon.
pub fn S2Polygon::num_loops(self : S2Polygon) -> Int32 {
  self.loops.length()
}

///|
/// Returns `true` if this polygon has no loops.
pub fn S2Polygon::is_empty(self : S2Polygon) -> Bool {
  self.loops.length() == 0
}

///|
/// Returns the exact spherical area in steradians via alternating shell/hole sum.
pub fn S2Polygon::area(self : S2Polygon) -> Double {
  let mut total = 0.0
  for i = 0; i < self.loops.length(); i = i + 1 {
    let nl = self.loops[i]
    let a = nl.ring.area()
    if (nl.depth & 1) == 0 {
      total = total + a
    } else {
      total = total - a
    }
  }
  Double::max(0.0, total)
}

///|
/// Returns the true area-weighted 3D centroid via alternating shell/hole sum.
pub fn S2Polygon::centroid(self : S2Polygon) -> S2Point {
  let mut cx = 0.0
  let mut cy = 0.0
  let mut cz = 0.0
  for i = 0; i < self.loops.length(); i = i + 1 {
    let nl = self.loops[i]
    let c = nl.ring.centroid()
    if (nl.depth & 1) == 0 {
      cx = cx + c.x
      cy = cy + c.y
      cz = cz + c.z
    } else {
      cx = cx - c.x
      cy = cy - c.y
      cz = cz - c.z
    }
  }
  { x: cx, y: cy, z: cz, }
}

///|
/// Exact point containment via XOR parity across all nested loops.
pub fn S2Polygon::contains_point(self : S2Polygon, p : S2Point) -> Bool {
  let mut inside = false
  for i = 0; i < self.loops.length(); i = i + 1 {
    if self.loops[i].ring.contains_point(p) {
      inside = !inside
    }
  }
  inside
}

// ============================================================================
// Bounds & S2Cell Predicates
// ============================================================================

///|
/// Returns a conservative `S2LatLngRect` bounding all top-level shells.
pub fn S2Polygon::get_rect_bound(self : S2Polygon) -> S2LatLngRect {
  let mut bound = S2LatLngRect::empty()
  for i = 0; i < self.loops.length(); i = i + 1 {
    let nl = self.loops[i]
    if nl.depth == 0 {
      bound = bound.union(nl.ring.get_rect_bound())
    }
  }
  bound
}

///|
/// Returns a tight conservative `S2Cap` bounding this polygon.
pub fn S2Polygon::get_cap_bound(self : S2Polygon) -> S2Cap {
  if self.is_empty() {
    return S2Cap::empty()
  }
  let rect_cap = self.get_rect_bound().get_cap_bound()
  let mut union_cap = S2Cap::empty()
  for i = 0; i < self.loops.length(); i = i + 1 {
    let nl = self.loops[i]
    if nl.depth == 0 {
      union_cap = union_cap.union(nl.ring.get_cap_bound())
    }
  }
  if union_cap.height() < rect_cap.height() {
    union_cap
  } else {
    rect_cap
  }
}

///|
/// Returns `true` if `self` completely contains `cell` (accounting for holes and islands).
pub fn S2Polygon::contains_cell(self : S2Polygon, cell : S2Cell) -> Bool {
  if self.is_empty() {
    return false
  }
  if !self.contains_point(cell.get_center()) {
    return false
  }
  // Cell is contained iff some even-depth shell contains it AND none of that
  // shell's direct child holes may intersect the cell.
  let n = self.loops.length()
  for i = 0; i < n; i = i + 1 {
    let nl = self.loops[i]
    if (nl.depth & 1) == 0 && nl.ring.contains_cell(cell) {
      let mut blocked_by_hole = false
      for j = i + 1; j < n; j = j + 1 {
        let child = self.loops[j]
        match child.parent_index {
          Some(p) if p == i =>
            if child.ring.may_intersect(cell) {
              blocked_by_hole = true
              break
            }
          _ => ()
        }
      }
      if !blocked_by_hole {
        return true
      }
    }
  }
  false
}

///|
/// Returns `true` if `self` may intersect `cell` (prunes cells strictly inside holes
/// unless a deeper nested island intersects them).
pub fn S2Polygon::may_intersect(self : S2Polygon, cell : S2Cell) -> Bool {
  if self.is_empty() {
    return false
  }
  let n = self.loops.length()
  for i = 0; i < n; i = i + 1 {
    let nl = self.loops[i]
    if (nl.depth & 1) == 0 && nl.ring.may_intersect(cell) {
      let mut completely_in_hole = false
      for j = i + 1; j < n; j = j + 1 {
        let child = self.loops[j]
        match child.parent_index {
          Some(p) if p == i =>
            if child.ring.contains_cell(cell) {
              completely_in_hole = true
              break
            }
          _ => ()
        }
      }
      if !completely_in_hole {
        return true
      }
    }
  }
  false
}

///|
/// Returns a small covering of `S2CellId`s via `get_cap_bound().get_cell_union_bound()`.
pub fn S2Polygon::get_cell_union_bound(self : S2Polygon) -> Array[S2CellId] {
  self.get_cap_bound().get_cell_union_bound()
}

// ============================================================================
// S2Region Implementation
// ============================================================================

///|
pub impl S2Region for S2Polygon with fn contains_point(self, p) {
  self.contains_point(p)
}

///|
pub impl S2Region for S2Polygon with fn contains_cell(self, cell) {
  self.contains_cell(cell)
}

///|
pub impl S2Region for S2Polygon with fn may_intersect(self, cell) {
  self.may_intersect(cell)
}

///|
pub impl S2Region for S2Polygon with fn get_cap_bound(self) {
  self.get_cap_bound()
}

///|
pub impl S2Region for S2Polygon with fn get_rect_bound(self) {
  self.get_rect_bound()
}

///|
pub impl S2Region for S2Polygon with fn get_cell_union_bound(self) {
  self.get_cell_union_bound()
}
