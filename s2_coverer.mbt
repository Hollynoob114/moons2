///|
/// Google S2 best-first `S2RegionCoverer` matching `s2region_coverer.h` /
/// `s2region_coverer.cc`, plus great-circle geodesic polyline corridor covering.
///
/// Uses Google S2's exact heap priority:
///   `shift = 2 * level_mod`
///   `priority = -((((cell.level << shift) + num_children) << shift) + num_terminals)`
/// with deterministic tie-breaking on ascending unsigned `S2CellId`, and exact
/// refine rule:
///   `interior || cell.level < min_level || num_children == 1 || result + queue + num_children <= max_cells`.

///|
/// Validated best-first S2 region coverer configured by `CovererOptions`.
#derive(Eq, Debug)
pub struct S2RegionCoverer {
  options : CovererOptions
}

///|
/// Creates a validated `S2RegionCoverer`, rejecting invalid level ranges,
/// `level_mod` outside `{1, 2, 3}`, or `max_cells < 1`.
pub fn S2RegionCoverer::new(
  options : CovererOptions,
) -> Result[S2RegionCoverer, S2Error] {
  if options.min_level < 0 ||
    options.max_level > MAX_CELL_LEVEL ||
    options.min_level > options.max_level ||
    options.level_mod < 1 ||
    options.level_mod > 3 ||
    options.max_cells < 1 {
    Err(InvalidCovererOptions)
  } else {
    Ok({ options, })
  }
}

///|
/// Returns a coverer with default Google S2 options (`0..30`, `level_mod = 1`, `max_cells = 8`).
pub fn S2RegionCoverer::default() -> S2RegionCoverer {
  { options: CovererOptions::default(), }
}

///|
/// Returns the validated `CovererOptions` of this coverer.
pub fn S2RegionCoverer::options(self : S2RegionCoverer) -> CovererOptions {
  self.options
}

///|
/// Returns the largest valid level `<= max_level` congruent to `min_level (mod level_mod)`.
pub fn S2RegionCoverer::true_max_level(self : S2RegionCoverer) -> Int32 {
  let o = self.options
  o.max_level - (o.max_level - o.min_level) % o.level_mod
}

// ============================================================================
// Candidate Tree & Deterministic Binary Max-Heap
// ============================================================================

///|
priv struct CovererCandidate {
  cell : S2Cell
  is_terminal : Bool
  children : Array[CovererCandidate]
}

///|
priv struct QueueEntry {
  priority : Int32
  candidate : CovererCandidate
}

///|
/// Returns `true` if `a` should be popped before `b`:
/// higher priority first; ties broken deterministically by ascending `S2CellId`.
fn queue_entry_higher(a : QueueEntry, b : QueueEntry) -> Bool {
  if a.priority != b.priority {
    a.priority > b.priority
  } else {
    a.candidate.cell.id < b.candidate.cell.id
  }
}

///|
priv struct CandidateHeap {
  data : Array[QueueEntry]
}

///|
fn CandidateHeap::new() -> CandidateHeap {
  { data: [], }
}

///|
fn CandidateHeap::length(self : CandidateHeap) -> Int32 {
  self.data.length()
}

///|
fn CandidateHeap::is_empty(self : CandidateHeap) -> Bool {
  self.data.length() == 0
}

///|
fn CandidateHeap::push(self : CandidateHeap, entry : QueueEntry) -> Unit {
  self.data.push(entry)
  let mut idx = self.data.length() - 1
  while idx > 0 {
    let parent = (idx - 1) >> 1
    if queue_entry_higher(self.data[idx], self.data[parent]) {
      let tmp = self.data[parent]
      self.data[parent] = self.data[idx]
      self.data[idx] = tmp
      idx = parent
    } else {
      break
    }
  }
}

///|
fn CandidateHeap::pop(self : CandidateHeap) -> QueueEntry {
  let top = self.data[0]
  let last_idx = self.data.length() - 1
  let last = self.data.pop().unwrap()
  if last_idx > 0 {
    self.data[0] = last
    let n = self.data.length()
    let mut idx = 0
    while true {
      let left = (idx << 1) + 1
      let right = left + 1
      let mut best = idx
      if left < n && queue_entry_higher(self.data[left], self.data[best]) {
        best = left
      }
      if right < n && queue_entry_higher(self.data[right], self.data[best]) {
        best = right
      }
      if best == idx {
        break
      }
      let tmp = self.data[idx]
      self.data[idx] = self.data[best]
      self.data[best] = tmp
      idx = best
    }
  }
  top
}

// ============================================================================
// Core Best-First Covering Engine
// ============================================================================

///|
fn[R : S2Region] make_candidate(
  region : R,
  cell : S2Cell,
  min_level : Int32,
  true_max_level : Int32,
  interior : Bool,
) -> CovererCandidate? {
  if !region.may_intersect(cell) {
    return None
  }
  let mut is_terminal = false
  if cell.level >= min_level {
    if interior {
      if region.contains_cell(cell) {
        is_terminal = true
      } else if cell.level >= true_max_level {
        return None
      }
    } else if cell.level >= true_max_level || region.contains_cell(cell) {
      is_terminal = true
    }
  }
  Some({ cell, is_terminal, children: [], })
}

///|
fn[R : S2Region] expand_candidate_children(
  region : R,
  candidate : CovererCandidate,
  cell : S2Cell,
  num_levels : Int32,
  min_level : Int32,
  true_max_level : Int32,
  interior : Bool,
) -> Int32 {
  let rem = num_levels - 1
  let child_cells = cell.children()
  let mut num_terminals = 0
  for i = 0; i < child_cells.length(); i = i + 1 {
    let child_cell = child_cells[i]
    if rem > 0 {
      if region.may_intersect(child_cell) {
        num_terminals = num_terminals +
          expand_candidate_children(
            region, candidate, child_cell, rem, min_level, true_max_level, interior,
          )
      }
    } else {
      match
        make_candidate(region, child_cell, min_level, true_max_level, interior) {
        Some(child_cand) => {
          candidate.children.push(child_cand)
          if child_cand.is_terminal {
            num_terminals = num_terminals + 1
          }
        }
        None => ()
      }
    }
  }
  num_terminals
}

///|
fn[R : S2Region] add_candidate(
  region : R,
  candidate : CovererCandidate,
  min_level : Int32,
  true_max_level : Int32,
  level_mod : Int32,
  max_cells : Int32,
  interior : Bool,
  pq : CandidateHeap,
  result : Array[S2CellId],
) -> Unit {
  if candidate.is_terminal {
    if !interior || result.length() < max_cells {
      result.push(candidate.cell.id)
    }
    return
  }
  let num_levels = if candidate.cell.level < min_level { 1 } else { level_mod }
  let num_terminals = expand_candidate_children(
    region,
    candidate,
    candidate.cell,
    num_levels,
    min_level,
    true_max_level,
    interior,
  )
  let num_children = candidate.children.length()
  if num_children == 0 {
    return
  }
  if !interior &&
    num_terminals == 1 << (2 * num_levels) &&
    candidate.cell.level >= min_level {
    // All 4^num_levels children are terminal; emit the parent cell directly.
    result.push(candidate.cell.id)
    return
  }
  let shift = 2 * level_mod
  let priority = -((((candidate.cell.level << shift) + num_children) << shift) +
    num_terminals)
  pq.push({ priority, candidate, })
}

///|
fn[R : S2Region] S2RegionCoverer::get_covering_internal(
  self : S2RegionCoverer,
  region : R,
  interior : Bool,
) -> Array[S2CellId] {
  let min_level = self.options.min_level
  let level_mod = self.options.level_mod
  let max_cells = self.options.max_cells
  let true_max_level = self.true_max_level()
  let pq = CandidateHeap::new()
  let result : Array[S2CellId] = []
  // Seed initial candidates (up to 4 vertex-neighbor cells if max_cells >= 4 and cap is small).
  let mut seeded = false
  if max_cells >= 4 {
    let cap = region.get_cap_bound()
    if cap.is_empty() {
      return []
    }
    if !cap.is_full() {
      let mut level = max_level_for_min_width(2.0 * cap.radius.radians())
      let limit = if true_max_level < MAX_CELL_LEVEL - 1 {
        true_max_level
      } else {
        MAX_CELL_LEVEL - 1
      }
      if level > limit {
        level = limit
      }
      if level_mod > 1 && level > min_level {
        level = level - (level - min_level) % level_mod
      }
      if level > 0 {
        let base = S2CellId::from_point(cap.center).vertex_neighbors(level)
        base.sort()
        for i = 0; i < base.length(); i = i + 1 {
          match
            make_candidate(
              region,
              S2Cell::from_id(base[i]),
              min_level,
              true_max_level,
              interior,
            ) {
            Some(cand) =>
              add_candidate(
                region, cand, min_level, true_max_level, level_mod, max_cells, interior,
                pq, result,
              )
            None => ()
          }
        }
        seeded = true
      }
    }
  }
  if !seeded {
    for face = 0; face < NUM_FACES; face = face + 1 {
      match
        make_candidate(
          region,
          S2Cell::from_face(face),
          min_level,
          true_max_level,
          interior,
        ) {
        Some(cand) =>
          add_candidate(
            region, cand, min_level, true_max_level, level_mod, max_cells, interior,
            pq, result,
          )
        None => ()
      }
    }
  }
  // Best-first refinement loop.
  while !pq.is_empty() && (!interior || result.length() < max_cells) {
    let entry = pq.pop()
    let cand = entry.candidate
    let num_children = cand.children.length()
    let should_refine = interior ||
      cand.cell.level < min_level ||
      num_children == 1 ||
      result.length() + pq.length() + num_children <= max_cells
    if should_refine {
      for i = 0; i < num_children; i = i + 1 {
        if !interior || result.length() < max_cells {
          add_candidate(
            region,
            cand.children[i],
            min_level,
            true_max_level,
            level_mod,
            max_cells,
            interior,
            pq,
            result,
          )
        }
      }
    } else {
      result.push(cand.cell.id)
    }
  }
  if result.length() == 0 {
    return []
  }
  // Normalize to merge 4-sibling groups, then denormalize to strictly restore
  // min_level and level_mod constraints without erasing them.
  let normalized = S2CellUnion::from_ids(result)
  if min_level > 0 || level_mod > 1 {
    normalized.denormalize(min_level, level_mod)
  } else {
    normalized.cells
  }
}

///|
/// Computes a constrained exterior covering of `region` as sorted non-overlapping
/// `S2CellId`s strictly honoring `min_level`, `max_level`, `level_mod`, and `max_cells`.
pub fn[R : S2Region] S2RegionCoverer::get_covering(
  self : S2RegionCoverer,
  region : R,
) -> Array[S2CellId] {
  self.get_covering_internal(region, false)
}

///|
/// Computes a constrained interior covering of `region`: every returned cell
/// is strictly contained within `region` (`region.contains_cell(cell) == true`)
/// and honors `min_level`, `max_level`, `level_mod`, and `max_cells`.
pub fn[R : S2Region] S2RegionCoverer::get_interior_covering(
  self : S2RegionCoverer,
  region : R,
) -> Array[S2CellId] {
  self.get_covering_internal(region, true)
}

///|
/// Computes a fast coarse covering of `region` starting from `get_cell_union_bound()`
/// and canonicalizing to respect `min_level`, `max_level`, and `level_mod`.
pub fn[R : S2Region] S2RegionCoverer::get_fast_covering(
  self : S2RegionCoverer,
  region : R,
) -> Array[S2CellId] {
  let bound = region.get_cell_union_bound()
  if bound.length() == 0 {
    return []
  }
  let true_max = self.true_max_level()
  let adjusted : Array[S2CellId] = []
  for i = 0; i < bound.length(); i = i + 1 {
    let id = bound[i]
    if id.level() > true_max {
      adjusted.push(id.parent(true_max))
    } else {
      adjusted.push(id)
    }
  }
  let normalized = S2CellUnion::from_ids(adjusted)
  let min_level = self.options.min_level
  let level_mod = self.options.level_mod
  if min_level > 0 || level_mod > 1 {
    normalized.denormalize(min_level, level_mod)
  } else {
    normalized.cells
  }
}

///|
/// Computes a normalized exterior `S2CellUnion` covering `region`.
pub fn[R : S2Region] S2RegionCoverer::get_cell_union(
  self : S2RegionCoverer,
  region : R,
) -> S2CellUnion {
  S2CellUnion::from_ids(self.get_covering(region))
}

///|
/// Computes a normalized interior `S2CellUnion` strictly contained in `region`.
pub fn[R : S2Region] S2RegionCoverer::get_interior_cell_union(
  self : S2RegionCoverer,
  region : R,
) -> S2CellUnion {
  S2CellUnion::from_ids(self.get_interior_covering(region))
}

// ============================================================================
// Geodesic Polyline Corridor Region & Typed Convenience Helpers
// ============================================================================

///|
/// Internal `S2Region` representing all unit-sphere points within angular
/// distance `radius` of a geodesic polyline `points[0] -> ... -> points[n-1]`.
priv struct S2PolylineCorridor {
  points : Array[S2Point]
  radius : S1ChordAngle
}

///|
fn S2PolylineCorridor::new(
  points : Array[S2Point],
  radius : S1Angle,
) -> S2PolylineCorridor {
  let pts : Array[S2Point] = []
  for i = 0; i < points.length(); i = i + 1 {
    let p = points[i]
    if p.is_finite() && p.norm2() > 0.0 {
      pts.push(if p.is_unit() { p } else { p.normalize() })
    }
  }
  let chord = if radius.radians < 0.0 {
    S1ChordAngle::negative()
  } else if radius.radians >= @math.PI {
    S1ChordAngle::straight()
  } else {
    S1ChordAngle::from_s1_angle(radius)
  }
  { points: pts, radius: chord, }
}

///|
impl S2Region for S2PolylineCorridor with fn contains_point(self, p) {
  let n = self.points.length()
  if n == 0 || self.radius.is_negative() {
    return false
  }
  if n == 1 {
    return S1ChordAngle::between_points(p, self.points[0]).length2 <=
      self.radius.length2
  }
  for i = 0; i < n - 1; i = i + 1 {
    if point_to_edge_distance(p, self.points[i], self.points[i + 1]).length2 <=
      self.radius.length2 {
      return true
    }
  }
  false
}

///|
impl S2Region for S2PolylineCorridor with fn contains_cell(self, cell) {
  let n = self.points.length()
  if n == 0 || self.radius.is_negative() {
    return false
  }
  if n == 1 {
    return S2Cap::from_center_chord_angle(self.points[0], self.radius).contains_cell(
      cell,
    )
  }
  if self.radius.length2 >= 2.0 {
    for i = 0; i < n; i = i + 1 {
      if S2Cap::from_center_chord_angle(self.points[i], self.radius).contains_cell(
          cell,
        ) {
        return true
      }
    }
    return false
  }
  // For radius < pi/2, each single-segment geodesic capsule is spherically convex,
  // so a convex cell is contained if all 4 vertices lie inside the same segment capsule.
  let v0 = cell.get_vertex(0)
  let v1 = cell.get_vertex(1)
  let v2 = cell.get_vertex(2)
  let v3 = cell.get_vertex(3)
  let r2 = self.radius.length2
  for i = 0; i < n - 1; i = i + 1 {
    let a = self.points[i]
    let b = self.points[i + 1]
    if point_to_edge_distance(v0, a, b).length2 <= r2 &&
      point_to_edge_distance(v1, a, b).length2 <= r2 &&
      point_to_edge_distance(v2, a, b).length2 <= r2 &&
      point_to_edge_distance(v3, a, b).length2 <= r2 {
      return true
    }
  }
  false
}

///|
impl S2Region for S2PolylineCorridor with fn may_intersect(self, cell) {
  let n = self.points.length()
  if n == 0 || self.radius.is_negative() {
    return false
  }
  if n == 1 {
    return S2Cap::from_center_chord_angle(self.points[0], self.radius).may_intersect(
      cell,
    )
  }
  let r2 = self.radius.length2
  for i = 0; i < n - 1; i = i + 1 {
    if cell.get_distance_to_edge(self.points[i], self.points[i + 1]).length2 <=
      r2 {
      return true
    }
  }
  false
}

///|
impl S2Region for S2PolylineCorridor with fn get_rect_bound(self) {
  let n = self.points.length()
  if n == 0 || self.radius.is_negative() {
    return S2LatLngRect::empty()
  }
  if n == 1 {
    return S2Cap::from_center_chord_angle(self.points[0], self.radius).get_rect_bound()
  }
  let mut bound = S2LatLngRect::empty()
  for i = 0; i < n - 1; i = i + 1 {
    bound = bound.union(
      geodesic_edge_rect_bound(self.points[i], self.points[i + 1]),
    )
  }
  bound.expanded_by_distance(self.radius.to_angle())
}

///|
impl S2Region for S2PolylineCorridor with fn get_cap_bound(self) {
  S2Region::get_rect_bound(self).get_cap_bound()
}

///|
impl S2Region for S2PolylineCorridor with fn get_cell_union_bound(self) {
  S2Region::get_cap_bound(self).get_cell_union_bound()
}

///|
/// Convenience covering helper for an `S2Cap`.
pub fn S2RegionCoverer::cover_cap(
  self : S2RegionCoverer,
  cap : S2Cap,
  interior~ : Bool = false,
) -> Array[S2CellId] {
  self.get_covering_internal(cap, interior)
}

///|
/// Convenience covering helper for an `S2LatLngRect`.
pub fn S2RegionCoverer::cover_rect(
  self : S2RegionCoverer,
  rect : S2LatLngRect,
  interior~ : Bool = false,
) -> Array[S2CellId] {
  self.get_covering_internal(rect, interior)
}

///|
/// Convenience covering helper for an `S2Loop`.
pub fn S2RegionCoverer::cover_loop(
  self : S2RegionCoverer,
  ring : S2Loop,
  interior~ : Bool = false,
) -> Array[S2CellId] {
  self.get_covering_internal(ring, interior)
}

///|
/// Convenience covering helper for an `S2Polygon`.
pub fn S2RegionCoverer::cover_polygon(
  self : S2RegionCoverer,
  polygon : S2Polygon,
  interior~ : Bool = false,
) -> Array[S2CellId] {
  self.get_covering_internal(polygon, interior)
}

///|
/// Convenience covering helper for a great-circle polyline corridor buffered by
/// angular `radius` (e.g., trans-oceanic flight or shipping routes).
pub fn S2RegionCoverer::cover_polyline(
  self : S2RegionCoverer,
  points : Array[S2Point],
  radius : S1Angle,
  interior~ : Bool = false,
) -> Array[S2CellId] {
  let corridor = S2PolylineCorridor::new(points, radius)
  self.get_covering_internal(corridor, interior)
}
