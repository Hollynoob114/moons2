///|
/// Google S2 best-first `S2RegionCoverer` matching `s2region_coverer.h` /
/// `s2region_coverer.cc`, plus sound great-circle geodesic polyline corridor covering.
///
/// Uses Google S2's exact heap priority:
///   `shift = 2 * level_mod`
///   `priority = -((((cell.level << shift) + num_children) << shift) + num_terminals)`
/// with deterministic tie-breaking on ascending unsigned `S2CellId`, exact refine
/// rule, canonical fast-covering ancestor merging, and independent work/output
/// resource budgets returning `Err(ResourceLimit)`.

///|
/// Default maximum candidate-visit work budget for checked covering operations.
pub const DEFAULT_COVERER_MAX_WORK : Int32 = 200000

///|
/// Default maximum output cell budget for checked covering operations.
pub const DEFAULT_COVERER_MAX_OUTPUT_CELLS : Int32 = 100000

///|
/// Default maximum waypoints allowed in a polyline corridor.
pub const MAX_POLYLINE_POINTS : Int32 = 4096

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
// Core Best-First Covering Engine (With Independent Work & Output Budgets)
// ============================================================================

///|
priv struct CovererBudget {
  mut work : Int32
  max_work : Int32
  max_output_cells : Int32
}

///|
fn CovererBudget::charge(self : CovererBudget) -> Result[Unit, S2Error] {
  self.work = self.work + 1
  if self.work > self.max_work {
    Err(ResourceLimit)
  } else {
    Ok(())
  }
}

///|
fn[R : S2Region] make_candidate(
  region : R,
  cell : S2Cell,
  min_level : Int32,
  true_max_level : Int32,
  interior : Bool,
  budget : CovererBudget,
) -> Result[CovererCandidate?, S2Error] {
  match budget.charge() {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  if !region.may_intersect(cell) {
    return Ok(None)
  }
  let mut is_terminal = false
  if cell.level >= min_level {
    if interior {
      if region.contains_cell(cell) {
        is_terminal = true
      } else if cell.level >= true_max_level {
        return Ok(None)
      }
    } else if cell.level >= true_max_level || region.contains_cell(cell) {
      is_terminal = true
    }
  }
  Ok(Some({ cell, is_terminal, children: [], }))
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
  budget : CovererBudget,
) -> Result[Int32, S2Error] {
  let rem = num_levels - 1
  let child_cells = cell.children()
  let mut num_terminals = 0
  for i = 0; i < child_cells.length(); i = i + 1 {
    let child_cell = child_cells[i]
    if rem > 0 {
      match budget.charge() {
        Err(e) => return Err(e)
        Ok(_) => ()
      }
      if region.may_intersect(child_cell) {
        let sub = match
          expand_candidate_children(
            region, candidate, child_cell, rem, min_level, true_max_level, interior,
            budget,
          ) {
          Ok(k) => k
          Err(e) => return Err(e)
        }
        num_terminals = num_terminals + sub
      }
    } else {
      let opt = match
        make_candidate(
          region, child_cell, min_level, true_max_level, interior, budget,
        ) {
        Ok(c) => c
        Err(e) => return Err(e)
      }
      match opt {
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
  Ok(num_terminals)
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
  budget : CovererBudget,
) -> Result[Unit, S2Error] {
  if candidate.is_terminal {
    if !interior || result.length() < max_cells {
      if result.length() >= budget.max_output_cells {
        return Err(ResourceLimit)
      }
      result.push(candidate.cell.id)
    }
    return Ok(())
  }
  let num_levels = if candidate.cell.level < min_level { 1 } else { level_mod }
  let num_terminals = match
    expand_candidate_children(
      region,
      candidate,
      candidate.cell,
      num_levels,
      min_level,
      true_max_level,
      interior,
      budget,
    ) {
    Ok(k) => k
    Err(e) => return Err(e)
  }
  let num_children = candidate.children.length()
  if num_children == 0 {
    return Ok(())
  }
  if !interior &&
    num_terminals == 1 << (2 * num_levels) &&
    candidate.cell.level >= min_level {
    if result.length() >= budget.max_output_cells {
      return Err(ResourceLimit)
    }
    result.push(candidate.cell.id)
    return Ok(())
  }
  if pq.length() >= budget.max_work {
    return Err(ResourceLimit)
  }
  let shift = 2 * level_mod
  let priority = -((((candidate.cell.level << shift) + num_children) << shift) +
    num_terminals)
  pq.push({ priority, candidate, })
  Ok(())
}

///|
fn[R : S2Region] S2RegionCoverer::get_covering_internal_checked(
  self : S2RegionCoverer,
  region : R,
  interior : Bool,
  max_work : Int32,
  max_output_cells : Int32,
) -> Result[Array[S2CellId], S2Error] {
  if max_work < 1 || max_output_cells < 1 {
    return Err(ResourceLimit)
  }
  let min_level = self.options.min_level
  let level_mod = self.options.level_mod
  let max_cells = self.options.max_cells
  let true_max_level = self.true_max_level()
  let pq = CandidateHeap::new()
  let result : Array[S2CellId] = []
  let budget : CovererBudget = { work: 0, max_work, max_output_cells, }
  let mut seeded = false
  if max_cells >= 4 {
    let cap = region.get_cap_bound()
    if cap.is_empty() {
      return Ok([])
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
          let opt = match
            make_candidate(
              region,
              S2Cell::from_id(base[i]),
              min_level,
              true_max_level,
              interior,
              budget,
            ) {
            Ok(c) => c
            Err(e) => return Err(e)
          }
          match opt {
            Some(cand) =>
              match
                add_candidate(
                  region, cand, min_level, true_max_level, level_mod, max_cells,
                  interior, pq, result, budget,
                ) {
                Ok(_) => ()
                Err(e) => return Err(e)
              }
            None => ()
          }
        }
        seeded = true
      }
    }
  }
  if !seeded {
    for face = 0; face < NUM_FACES; face = face + 1 {
      let opt = match
        make_candidate(
          region,
          S2Cell::from_face(face),
          min_level,
          true_max_level,
          interior,
          budget,
        ) {
        Ok(c) => c
        Err(e) => return Err(e)
      }
      match opt {
        Some(cand) =>
          match
            add_candidate(
              region, cand, min_level, true_max_level, level_mod, max_cells, interior,
              pq, result, budget,
            ) {
            Ok(_) => ()
            Err(e) => return Err(e)
          }
        None => ()
      }
    }
  }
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
          match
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
              budget,
            ) {
            Ok(_) => ()
            Err(e) => return Err(e)
          }
        }
      }
    } else {
      if result.length() >= budget.max_output_cells {
        return Err(ResourceLimit)
      }
      result.push(cand.cell.id)
    }
  }
  if result.length() == 0 {
    return Ok([])
  }
  let normalized = S2CellUnion::from_ids(result)
  if min_level > 0 || level_mod > 1 {
    normalized.denormalize_checked(
      min_level,
      level_mod,
      max_cells=max_output_cells,
    )
  } else {
    if normalized.cells.length() > max_output_cells {
      return Err(ResourceLimit)
    }
    Ok(normalized.cells)
  }
}

///|
/// Checked exterior covering returning `Err(ResourceLimit)` if candidate visits
/// exceed `max_work` or output cells exceed `max_output_cells`.
///
/// Matches Google S2 soft `max_cells` semantics: `min_level`, `level_mod`, and
/// the number of intersected cube faces take precedence over `max_cells`.
pub fn[R : S2Region] S2RegionCoverer::get_covering_checked(
  self : S2RegionCoverer,
  region : R,
  max_work~ : Int32 = DEFAULT_COVERER_MAX_WORK,
  max_output_cells~ : Int32 = DEFAULT_COVERER_MAX_OUTPUT_CELLS,
) -> Result[Array[S2CellId], S2Error] {
  self.get_covering_internal_checked(region, false, max_work, max_output_cells)
}

///|
/// Checked interior covering returning `Err(ResourceLimit)` if `max_work` or
/// `max_output_cells` is exceeded. Every returned cell satisfies
/// `region.contains_cell(cell) == true` and `len <= max_cells`.
pub fn[R : S2Region] S2RegionCoverer::get_interior_covering_checked(
  self : S2RegionCoverer,
  region : R,
  max_work~ : Int32 = DEFAULT_COVERER_MAX_WORK,
  max_output_cells~ : Int32 = DEFAULT_COVERER_MAX_OUTPUT_CELLS,
) -> Result[Array[S2CellId], S2Error] {
  self.get_covering_internal_checked(region, true, max_work, max_output_cells)
}

///|
/// Computes a constrained exterior covering of `region` as sorted non-overlapping
/// `S2CellId`s. Enforces `min_level`, `max_level`, and `level_mod`; `max_cells`
/// is a soft target (min-level and face count constraints take precedence,
/// matching Google S2 `S2RegionCoverer`). For explicit resource-limit errors,
/// use `get_covering_checked`.
pub fn[R : S2Region] S2RegionCoverer::get_covering(
  self : S2RegionCoverer,
  region : R,
) -> Array[S2CellId] {
  match self.get_covering_checked(region) {
    Ok(ids) => ids
    Err(_) => []
  }
}

///|
/// Computes a constrained interior covering of `region`: every returned cell
/// is strictly contained within `region` (`region.contains_cell(cell) == true`)
/// and honors `min_level`, `max_level`, `level_mod`, and `max_cells`.
pub fn[R : S2Region] S2RegionCoverer::get_interior_covering(
  self : S2RegionCoverer,
  region : R,
) -> Array[S2CellId] {
  match self.get_interior_covering_checked(region) {
    Ok(ids) => ids
    Err(_) => []
  }
}

///|
/// Canonicalizes a covering per Google S2 `S2RegionCoverer::CanonicalizeCovering`:
/// 1. Rounds every cell UP to a legal ancestor level (`<= true_max` and congruent
///    to `min_level (mod level_mod)` whenever `level > min_level`).
/// 2. Normalizes and restores `min_level` (budget-checked).
/// 3. While `cells.length() > max_cells`, merges the adjacent pair having the
///    deepest legal common ancestor `>= min_level`, replacing the entire covered
///    range by that ancestor until budget is met or no legal merge exists.
fn canonicalize_covering_checked(
  raw : Array[S2CellId],
  opts : CovererOptions,
  max_output_cells : Int32,
) -> Result[Array[S2CellId], S2Error] {
  if raw.length() == 0 {
    return Ok([])
  }
  let min_level = opts.min_level
  let level_mod = opts.level_mod
  let max_cells = opts.max_cells
  let true_max = opts.max_level - (opts.max_level - min_level) % level_mod
  // Step 1: round each cell UP to a legal ancestor level (never subdividing off-lattice!).
  let rounded : Array[S2CellId] = []
  for i = 0; i < raw.length(); i = i + 1 {
    let id = raw[i]
    if !id.is_valid() {
      continue
    }
    let mut lvl = id.level()
    if lvl > true_max {
      lvl = true_max
    }
    if level_mod > 1 && lvl > min_level {
      lvl = lvl - (lvl - min_level) % level_mod
    }
    if lvl < id.level() {
      rounded.push(id.parent(lvl))
    } else {
      rounded.push(id)
    }
  }
  // Step 2: normalize and restore min_level / level_mod constraints.
  let normalized = S2CellUnion::from_ids(rounded)
  let mut cells = if min_level > 0 || level_mod > 1 {
    match
      normalized.denormalize_checked(
        min_level,
        level_mod,
        max_cells=max_output_cells,
      ) {
      Ok(arr) => arr
      Err(e) => return Err(e)
    }
  } else {
    if normalized.cells.length() > max_output_cells {
      return Err(ResourceLimit)
    }
    normalized.cells
  }
  // Step 3: iteratively merge the best adjacent pair to its deepest legal common
  // ancestor while over max_cells.
  while cells.length() > max_cells {
    let mut best_level = -1
    let mut best_idx = -1
    for i = 0; i + 1 < cells.length(); i = i + 1 {
      match cells[i].common_ancestor_level(cells[i + 1]) {
        None => ()
        Some(raw_ca) => {
          let mut ca = raw_ca
          if level_mod > 1 && ca > min_level {
            ca = ca - (ca - min_level) % level_mod
          }
          if ca >= min_level && ca > best_level {
            best_level = ca
            best_idx = i
          }
        }
      }
    }
    if best_idx < 0 {
      break
    }
    let ancestor = cells[best_idx].parent(best_level)
    let next_cells : Array[S2CellId] = []
    let mut inserted = false
    for i = 0; i < cells.length(); i = i + 1 {
      if ancestor.contains(cells[i]) {
        if !inserted {
          next_cells.push(ancestor)
          inserted = true
        }
      } else {
        next_cells.push(cells[i])
      }
    }
    // Check if any newly formed 4-sibling group can legally merge without breaking constraints.
    let re_norm = S2CellUnion::from_ids(next_cells)
    let cand = if min_level > 0 || level_mod > 1 {
      match
        re_norm.denormalize_checked(
          min_level,
          level_mod,
          max_cells=max_output_cells,
        ) {
        Ok(arr) => arr
        Err(e) => return Err(e)
      }
    } else {
      re_norm.cells
    }
    if cand.length() < cells.length() {
      cells = cand
    } else if next_cells.length() < cells.length() {
      cells = next_cells
    } else {
      break
    }
  }
  Ok(cells)
}

///|
/// Checked fast covering starting from `get_cell_union_bound()`, rounding up to
/// legal ancestors, and merging adjacent pairs toward `max_cells`.
pub fn[R : S2Region] S2RegionCoverer::get_fast_covering_checked(
  self : S2RegionCoverer,
  region : R,
  max_output_cells~ : Int32 = DEFAULT_COVERER_MAX_OUTPUT_CELLS,
) -> Result[Array[S2CellId], S2Error] {
  canonicalize_covering_checked(
    region.get_cell_union_bound(),
    self.options,
    max_output_cells,
  )
}

///|
/// Computes a fast coarse covering of `region` starting from `get_cell_union_bound()`,
/// rounding up to legal ancestors, and merging adjacent pairs toward `max_cells`.
pub fn[R : S2Region] S2RegionCoverer::get_fast_covering(
  self : S2RegionCoverer,
  region : R,
) -> Array[S2CellId] {
  match self.get_fast_covering_checked(region) {
    Ok(ids) => ids
    Err(_) => []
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
fn[R : S2Region] S2RegionCoverer::get_covering_internal(
  self : S2RegionCoverer,
  region : R,
  interior : Bool,
) -> Array[S2CellId] {
  match
    self.get_covering_internal_checked(
      region,
      interior,
      DEFAULT_COVERER_MAX_WORK,
      DEFAULT_COVERER_MAX_OUTPUT_CELLS,
    ) {
    Ok(ids) => ids
    Err(_) => []
  }
}

///|
fn S2PolylineCorridor::new(
  points : Array[S2Point],
  radius : S1Angle,
) -> S2PolylineCorridor {
  match S2PolylineCorridor::new_checked(points, radius) {
    Ok(c) => c
    Err(_) => { points: [], radius: S1ChordAngle::negative(), }
  }
}

///|
/// Checked constructor for `S2PolylineCorridor`: validates finite non-zero
/// waypoints, non-negative finite width, waypoint count limit, collapses
/// consecutive identical waypoints, and rejects antipodal adjacent segments.
fn S2PolylineCorridor::new_checked(
  points : Array[S2Point],
  radius : S1Angle,
) -> Result[S2PolylineCorridor, S2Error] {
  if !radius.radians.is_finite() {
    return Err(NonFiniteValue)
  }
  if radius.radians < 0.0 {
    return Err(InvalidCoordinates)
  }
  if points.length() > MAX_POLYLINE_POINTS {
    return Err(ResourceLimit)
  }
  let pts : Array[S2Point] = []
  for i = 0; i < points.length(); i = i + 1 {
    let raw = points[i]
    let p = match cap_validate_center(raw) {
      Ok(u) => u
      Err(e) => return Err(e)
    }
    if pts.length() > 0 {
      let prev = pts[pts.length() - 1]
      if prev == p {
        continue
      }
      if are_exact_antipodes(prev, p) {
        return Err(AntipodalEdge(i - 1))
      }
    }
    pts.push(p)
  }
  let chord = if radius.radians >= @math.PI {
    S1ChordAngle::straight()
  } else {
    S1ChordAngle::from_s1_angle(radius)
  }
  Ok({ points: pts, radius: chord, })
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
/// Sound conservative `contains_cell` for a non-convex spherical corridor (B1):
/// - Zero-width corridor has empty 2D interior -> immediately `false`.
/// - Endpoint-cap sufficient check: `cap(waypoint, radius).contains_cell(cell)`.
/// - Triangle-inequality cell-cap check: if `outward(dist(cell_cap.center, seg) + cell_cap.radius) <= radius`,
///   every point in `cell` is mathematically guaranteed to lie inside the corridor.
impl S2Region for S2PolylineCorridor with fn contains_cell(self, cell) {
  let n = self.points.length()
  if n == 0 || self.radius.length2 <= 0.0 {
    return false
  }
  if self.radius.length2 >= MAX_CHORD_LENGTH2 {
    return true
  }
  if n == 1 {
    return S2Cap::from_center_chord_angle(self.points[0], self.radius).contains_cell(
      cell,
    )
  }
  // Sufficient test 1: cell completely inside any waypoint cap.
  for i = 0; i < n; i = i + 1 {
    if S2Cap::from_center_chord_angle(self.points[i], self.radius).contains_cell(
        cell,
      ) {
      return true
    }
  }
  // Sufficient test 2: certified cell bounding cap lies entirely within `radius` of a segment.
  let cell_cap = cell.get_cap_bound()
  let rho = cell_cap.radius.radians()
  let rho_hi = rho + 8.0 * DBL_EPSILON * (1.0 + rho)
  let r_rad = self.radius.radians()
  let r_lo = Double::max(0.0, r_rad - 4.0 * DBL_EPSILON * (1.0 + r_rad))
  if rho_hi > r_lo {
    return false
  }
  for i = 0; i < n - 1; i = i + 1 {
    let d = point_to_edge_distance(
      cell_cap.center,
      self.points[i],
      self.points[i + 1],
    ).radians()
    let d_hi = d + 8.0 * DBL_EPSILON * (1.0 + d)
    if d_hi + rho_hi <= r_lo {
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
  match
    self.get_covering_internal_checked(
      cap,
      interior,
      DEFAULT_COVERER_MAX_WORK,
      DEFAULT_COVERER_MAX_OUTPUT_CELLS,
    ) {
    Ok(ids) => ids
    Err(_) => []
  }
}

///|
/// Convenience covering helper for an `S2LatLngRect`.
pub fn S2RegionCoverer::cover_rect(
  self : S2RegionCoverer,
  rect : S2LatLngRect,
  interior~ : Bool = false,
) -> Array[S2CellId] {
  match
    self.get_covering_internal_checked(
      rect,
      interior,
      DEFAULT_COVERER_MAX_WORK,
      DEFAULT_COVERER_MAX_OUTPUT_CELLS,
    ) {
    Ok(ids) => ids
    Err(_) => []
  }
}

///|
/// Convenience covering helper for an `S2Loop`.
pub fn S2RegionCoverer::cover_loop(
  self : S2RegionCoverer,
  ring : S2Loop,
  interior~ : Bool = false,
) -> Array[S2CellId] {
  match
    self.get_covering_internal_checked(
      ring,
      interior,
      DEFAULT_COVERER_MAX_WORK,
      DEFAULT_COVERER_MAX_OUTPUT_CELLS,
    ) {
    Ok(ids) => ids
    Err(_) => []
  }
}

///|
/// Convenience covering helper for an `S2Polygon`.
pub fn S2RegionCoverer::cover_polygon(
  self : S2RegionCoverer,
  polygon : S2Polygon,
  interior~ : Bool = false,
) -> Array[S2CellId] {
  match
    self.get_covering_internal_checked(
      polygon,
      interior,
      DEFAULT_COVERER_MAX_WORK,
      DEFAULT_COVERER_MAX_OUTPUT_CELLS,
    ) {
    Ok(ids) => ids
    Err(_) => []
  }
}

///|
/// Checked covering helper for a great-circle polyline corridor buffered by
/// angular `radius`. Validates waypoints/width, rejects antipodal segments,
/// short-circuits empty-interior zero-width corridors to `Ok([])`, and enforces
/// work and output budgets (`Err(ResourceLimit)`).
pub fn S2RegionCoverer::cover_polyline_checked(
  self : S2RegionCoverer,
  points : Array[S2Point],
  radius : S1Angle,
  interior~ : Bool = false,
  max_work~ : Int32 = DEFAULT_COVERER_MAX_WORK,
  max_output_cells~ : Int32 = DEFAULT_COVERER_MAX_OUTPUT_CELLS,
) -> Result[Array[S2CellId], S2Error] {
  let corridor = match S2PolylineCorridor::new_checked(points, radius) {
    Ok(c) => c
    Err(e) => return Err(e)
  }
  if corridor.points.length() == 0 {
    return Ok([])
  }
  // Short-circuit zero-width finite-polyline interior covering to empty (B17).
  if interior && corridor.radius.length2 <= 0.0 {
    return Ok([])
  }
  self.get_covering_internal_checked(
    corridor, interior, max_work, max_output_cells,
  )
}

///|
/// Convenience covering helper for a great-circle polyline corridor buffered by
/// angular `radius`. For strict waypoint/budget validation, use `cover_polyline_checked`.
pub fn S2RegionCoverer::cover_polyline(
  self : S2RegionCoverer,
  points : Array[S2Point],
  radius : S1Angle,
  interior~ : Bool = false,
) -> Array[S2CellId] {
  match self.cover_polyline_checked(points, radius, interior~) {
    Ok(ids) => ids
    Err(_) => []
  }
}

///|
/// Internal helper exposing heap pop order for whitebox/regression verification
/// of exact Google S2 priority-queue ordering and ascending `S2CellId` tie-break.
pub fn debug_sort_coverer_priorities(
  entries : Array[(Int32, Int32, Int32, S2CellId)],
  level_mod : Int32,
) -> Array[S2CellId] {
  let shift = 2 * level_mod
  let heap = CandidateHeap::new()
  for i = 0; i < entries.length(); i = i + 1 {
    let (lvl, n_children, n_terms, id) = entries[i]
    let prio = -((((lvl << shift) + n_children) << shift) + n_terms)
    let cand : CovererCandidate = {
      cell: S2Cell::from_id(id),
      is_terminal: false,
      children: [],
    }
    heap.push({ priority: prio, candidate: cand, })
  }
  let out : Array[S2CellId] = []
  while !heap.is_empty() {
    out.push(heap.pop().candidate.cell.id)
  }
  out
}
