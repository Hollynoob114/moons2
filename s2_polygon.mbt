///|
/// Hierarchically nested spherical polygon (`S2Polygon`) supporting multiple
/// disjoint shells, holes, islands, and complement polygons per Google S2
/// Geometry (`s2polygon.h` / `s2polygon.cc`).
///
/// Loops are stored in Google S2 depth-first preorder with snapshotted vertex
/// arrays, `depth` (even = shell, odd = hole), and `parent_index`.

///|
/// Default maximum number of loops in a single `S2Polygon`.
pub const MAX_POLYGON_LOOPS : Int32 = 512

///|
/// Default maximum total vertices across all loops in a single `S2Polygon`.
pub const MAX_POLYGON_TOTAL_VERTICES : Int32 = 16384

///|
/// Canonical undirected edge key ordering the two endpoint bit keys so both
/// `(a, b)` and `(b, a)` map to the exact same key.
fn undirected_edge_key(
  a : S2Point,
  b : S2Point,
) -> ((UInt64, UInt64, UInt64), (UInt64, UInt64, UInt64)) {
  let ka = point_bit_key(a)
  let kb = point_bit_key(b)
  if ka <= kb {
    (ka, kb)
  } else {
    (kb, ka)
  }
}

///|
/// Emits loop indices in Google S2 DFS preorder (keeping each subtree contiguous)
/// while preserving stable sibling order.
fn emit_dfs_preorder(
  node : Int32,
  children : Array[Array[Int32]],
  order : Array[Int32],
) -> Unit {
  order.push(node)
  let kids = children[node]
  for i = 0; i < kids.length(); i = i + 1 {
    emit_dfs_preorder(kids[i], children, order)
  }
}

///|
/// Internal nesting hierarchy builder shared by `from_loops` and `from_oriented_rings`.
/// Returns `(nested_loops, orig_index_per_slot)` in DFS preorder.
fn build_nested_hierarchy(
  loops : Array[S2Loop],
  max_loops : Int32,
  max_total_vertices : Int32,
) -> Result[(Array[NestedLoop], Array[Int32]), S2Error] {
  if max_loops < 0 || max_total_vertices < 0 {
    return Err(ResourceLimit)
  }
  let active : Array[S2Loop] = []
  let active_orig_idx : Array[Int32] = []
  let mut total_verts = 0
  let mut has_full = false
  for i = 0; i < loops.length(); i = i + 1 {
    let l = loops[i]
    if !l.is_empty() {
      if active.length() >= max_loops {
        return Err(ResourceLimit)
      }
      total_verts = total_verts + l.num_vertices()
      if total_verts > max_total_vertices {
        return Err(ResourceLimit)
      }
      if l.is_full() {
        has_full = true
      }
      // Snapshot vertex arrays so external mutations cannot corrupt this polygon.
      active.push(clone_loop(l))
      active_orig_idx.push(i)
    }
  }
  let m = active.length()
  if m == 0 {
    return Ok(([], []))
  }
  // Google S2 validity: FullLoop is permitted ONLY as the sole active loop.
  if has_full && m > 1 {
    return Err(InvalidLoopNesting)
  }
  // O(total_vertices) duplicate/reversed undirected edge rejection (B13):
  // rejects shared-edge adjacent polygons, [L, L.invert()], and duplicate loops,
  // while permitting valid vertex-only contact with disjoint wedges.
  let seen_edges : Map[
    ((UInt64, UInt64, UInt64), (UInt64, UInt64, UInt64)),
    Int32,
  ] = Map([])
  for i = 0; i < m; i = i + 1 {
    let ring = active[i]
    let nv = ring.vertices.length()
    for e = 0; e < nv; e = e + 1 {
      let key = undirected_edge_key(
        ring.vertices[e],
        ring.vertices[(e + 1) % nv],
      )
      match seen_edges.get(key) {
        Some(_) => return Err(InvalidLoopNesting)
        None => seen_edges[key] = i
      }
    }
  }
  // Precompute cap bounds to cull disjoint pairwise loop comparisons.
  let caps : Array[S2Cap] = []
  for i = 0; i < m; i = i + 1 {
    caps.push(active[i].get_cap_bound())
  }
  let contains_mat : Array[Array[Bool]] = []
  for i = 0; i < m; i = i + 1 {
    contains_mat.push(Array::make(m, false))
  }
  for i = 0; i < m; i = i + 1 {
    for j = i + 1; j < m; j = j + 1 {
      if !caps[i].intersects_cap(caps[j]) {
        continue
      }
      let a = active[i]
      let b = active[j]
      let a_in_b = b.contains_loop(a)
      let b_in_a = a.contains_loop(b)
      if a_in_b && b_in_a {
        return Err(InvalidLoopNesting)
      }
      if a_in_b {
        contains_mat[j][i] = true
      } else if b_in_a {
        contains_mat[i][j] = true
      } else if a.intersects_loop(b) {
        return Err(InvalidLoopNesting)
      }
    }
  }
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
  let raw_parents : Array[Int32?] = Array::make(m, None)
  let children : Array[Array[Int32]] = []
  for i = 0; i < m; i = i + 1 {
    children.push([])
  }
  let roots : Array[Int32] = []
  for i = 0; i < m; i = i + 1 {
    if depths[i] == 0 {
      roots.push(i)
    } else {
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
        Some(p) => {
          raw_parents[i] = Some(p)
          children[p].push(i)
        }
      }
    }
  }
  // Emit DFS preorder (Google S2 S2Polygon convention: subtrees contiguous).
  let order : Array[Int32] = []
  for r = 0; r < roots.length(); r = r + 1 {
    emit_dfs_preorder(roots[r], children, order)
  }
  let new_index : Array[Int32] = Array::make(m, 0)
  for pos = 0; pos < m; pos = pos + 1 {
    new_index[order[pos]] = pos
  }
  let nested : Array[NestedLoop] = []
  let orig_map : Array[Int32] = []
  for pos = 0; pos < m; pos = pos + 1 {
    let cur = order[pos]
    let parent_index : Int32? = match raw_parents[cur] {
      None => None
      Some(p) => Some(new_index[p])
    }
    nested.push({ ring: active[cur], depth: depths[cur], parent_index, })
    orig_map.push(active_orig_idx[cur])
  }
  Ok((nested, orig_map))
}

// ============================================================================
// Constructors
// ============================================================================

///|
/// Returns the empty polygon containing no loops.
pub fn S2Polygon::empty() -> S2Polygon {
  { loops: [], }
}

///|
/// Constructs an `S2Polygon` from a single `S2Loop` (`empty()` if loop is empty),
/// snapshotting the loop's vertex array to isolate from external mutation.
pub fn S2Polygon::from_loop(ring : S2Loop) -> S2Polygon {
  if ring.is_empty() {
    { loops: [], }
  } else {
    { loops: [{ ring: clone_loop(ring), depth: 0, parent_index: None, }], }
  }
}

///|
/// Builds a validated nested `S2Polygon` with configurable resource limits.
/// Rejects crossing loops, shared/reversed edges, duplicate loops, partial
/// overlaps, and `FullLoop` paired with any other loop (`Err(InvalidLoopNesting)`).
pub fn S2Polygon::from_loops_with_limit(
  loops : Array[S2Loop],
  max_loops~ : Int32 = MAX_POLYGON_LOOPS,
  max_total_vertices~ : Int32 = MAX_POLYGON_TOTAL_VERTICES,
) -> Result[S2Polygon, S2Error] {
  match build_nested_hierarchy(loops, max_loops, max_total_vertices) {
    Ok((nested, _)) => Ok({ loops: nested, })
    Err(e) => Err(e)
  }
}

///|
/// Builds a validated nested `S2Polygon` from non-crossing loops in DFS preorder.
pub fn S2Polygon::from_loops(
  loops : Array[S2Loop],
) -> Result[S2Polygon, S2Error] {
  S2Polygon::from_loops_with_limit(loops)
}

///|
/// Constructs a nested `S2Polygon` from Google S2 oriented rings (`InitOriented`
/// semantics: interior lies to the LEFT of every input ring).
///
/// Supports both ordinary polygons (`area <= 2*pi` outer CCW shells with CW holes
/// and CCW islands) AND complement polygons (`area > 2*pi`, e.g. a lone CW
/// reversed octant of area `7*pi/2`, or the full sphere minus CW holes with CCW
/// islands), while rejecting inconsistent relative winding (`InvalidLoopNesting`).
pub fn S2Polygon::from_oriented_rings(
  rings : Array[Array[S2Point]],
) -> Result[S2Polygon, S2Error] {
  let n = rings.length()
  if n == 0 {
    return Ok(S2Polygon::empty())
  }
  if n > MAX_POLYGON_LOOPS {
    return Err(ResourceLimit)
  }
  let raw_loops : Array[S2Loop] = []
  let norm_loops : Array[S2Loop] = []
  let was_cw : Array[Bool] = []
  let mut total_verts = 0
  for i = 0; i < n; i = i + 1 {
    total_verts = total_verts + rings[i].length()
    if total_verts > MAX_POLYGON_TOTAL_VERTICES {
      return Err(ResourceLimit)
    }
    let raw = match S2Loop::from_points(rings[i]) {
      Ok(l) => l
      Err(e) => return Err(e)
    }
    let is_cw = !raw.is_normalized()
    raw_loops.push(raw)
    was_cw.push(is_cw)
    norm_loops.push(if is_cw { raw.invert() } else { raw })
  }
  let (nested, orig_map) = match
    build_nested_hierarchy(
      norm_loops,
      MAX_POLYGON_LOOPS,
      MAX_POLYGON_TOTAL_VERTICES,
    ) {
    Ok(res) => res
    Err(e) => return Err(e)
  }
  if nested.length() == 0 {
    return Ok(S2Polygon::empty())
  }
  // Determine root orientation from the first depth-0 loop; all roots must agree,
  // and every child must have opposite orientation from its parent.
  let root_is_cw = was_cw[orig_map[0]]
  for i = 0; i < nested.length(); i = i + 1 {
    let nl = nested[i]
    let cur_cw = was_cw[orig_map[i]]
    let expected_cw = if (nl.depth & 1) == 0 { root_is_cw } else { !root_is_cw }
    if cur_cw != expected_cw {
      return Err(InvalidLoopNesting)
    }
  }
  if !root_is_cw {
    return Ok({ loops: nested, })
  }
  // Complement polygon (outer background is inside the polygon):
  // - Single CW ring (e.g. reversed octant, area 7*pi/2): store directly at depth 0.
  if nested.length() == 1 {
    return Ok({
      loops: [{ ring: raw_loops[orig_map[0]], depth: 0, parent_index: None, }],
    })
  }
  // - Multi-loop complement (e.g. sphere minus multiple CW holes, optionally with
  //   CCW islands inside holes): anchor under S2Loop::full() at depth 0 so XOR
  //   containment, alternating area, and hole/island cell pruning are exact.
  let out : Array[NestedLoop] = [
    { ring: S2Loop::full(), depth: 0, parent_index: None, },
  ]
  for i = 0; i < nested.length(); i = i + 1 {
    let nl = nested[i]
    let shifted_parent : Int32? = match nl.parent_index {
      None => Some(0)
      Some(p) => Some(p + 1)
    }
    out.push({
      ring: nl.ring,
      depth: nl.depth + 1,
      parent_index: shifted_parent,
    })
  }
  Ok({ loops: out, })
}

///|
/// Convenience constructor converting oriented `(lat_deg, lng_deg)` rings
/// within canonical domains `lat in [-90, 90]`, `lng in [-180, 180]` into a
/// validated `S2Polygon` following `from_oriented_rings` semantics.
pub fn S2Polygon::from_oriented_lat_lng_degrees(
  rings : Array[Array[(Double, Double)]],
) -> Result[S2Polygon, S2Error] {
  if rings.length() > MAX_POLYGON_LOOPS {
    return Err(ResourceLimit)
  }
  let pt_rings : Array[Array[S2Point]] = []
  let mut total_verts = 0
  for r = 0; r < rings.length(); r = r + 1 {
    let ring = rings[r]
    total_verts = total_verts + ring.length()
    if total_verts > MAX_POLYGON_TOTAL_VERTICES {
      return Err(ResourceLimit)
    }
    if ring.length() < 3 {
      return Err(InvalidCoordinates)
    }
    for i = 0; i < ring.length(); i = i + 1 {
      let (lat, lng) = ring[i]
      if !lat.is_finite() || !lng.is_finite() {
        return Err(NonFiniteValue)
      }
      if lat < -90.0 || lat > 90.0 || lng < -180.0 || lng > 180.0 {
        return Err(InvalidCoordinates)
      }
    }
    for i = 0; i < ring.length(); i = i + 1 {
      let (lat1, lng1) = ring[i]
      let (lat2, lng2) = ring[(i + 1) % ring.length()]
      if are_geographic_antipodes(lat1, lng1, lat2, lng2) {
        return Err(AntipodalEdge(i))
      }
    }
    let pts : Array[S2Point] = []
    for i = 0; i < ring.length(); i = i + 1 {
      let (lat, lng) = ring[i]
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
/// Returns `true` if this polygon covers the entire unit sphere.
pub fn S2Polygon::is_full(self : S2Polygon) -> Bool {
  self.loops.length() == 1 && self.loops[0].ring.is_full()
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
/// Returns the exact integrated area-weighted 3D centroid via alternating shell/hole sum.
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
/// Returns `true` if `self` is certified to completely contain closed `cell`
/// (accounting for holes, islands, and coincident boundaries via `S2Loop::contains_cell`).
pub fn S2Polygon::contains_cell(self : S2Polygon, cell : S2Cell) -> Bool {
  if self.is_empty() {
    return false
  }
  if !self.contains_point(cell.get_center()) {
    return false
  }
  // Cell is certified contained iff some even-depth shell strictly contains it
  // AND none of that shell's direct child holes may intersect the cell.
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
/// Returns `true` if `self` may intersect closed `cell`. Prunes a cell inside
/// a hole ONLY on certified `child.ring.contains_cell(cell)` (never dropping a
/// cell coincident with a hole boundary), while continuing to search deeper
/// even-depth islands inside holes.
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
