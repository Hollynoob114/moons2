///|
/// Canonical normalized union of S2 cells (`S2CellUnion`) matching Google S2
/// Geometry (`s2cell_union.h` / `s2cell_union.cc`).
///
/// A valid `S2CellUnion` is sorted in ascending unsigned `UInt64` order and
/// contains no overlapping/duplicate cells; a normalized union additionally
/// merges any complete set of 4 sibling children into their parent (never
/// merging the 6 level-0 face cells).

///|
/// Default cell budget for `S2CellUnion::denormalize_checked`.
pub const DEFAULT_MAX_DENORMALIZE_CELLS : Int32 = 100000

///|
/// Binary search returning the first index `i` in `[0, arr.length()]` such that
/// `arr[i] >= target` (unsigned `S2CellId` order).
fn cell_id_lower_bound(arr : Array[S2CellId], target : S2CellId) -> Int32 {
  let mut lo = 0
  let mut hi = arr.length()
  while lo < hi {
    let mid = lo + ((hi - lo) >> 1)
    if arr[mid] < target {
      lo = mid + 1
    } else {
      hi = mid
    }
  }
  lo
}

///|
/// Verifies that `ids` contains only valid `S2CellId`s in strictly ascending
/// non-overlapping order (precondition for `O(log N)` binary search & area sums).
fn is_valid_sorted_disjoint(ids : Array[S2CellId]) -> Bool {
  for i = 0; i < ids.length(); i = i + 1 {
    if !ids[i].is_valid() {
      return false
    }
    if i > 0 {
      if !(ids[i - 1] < ids[i]) || ids[i - 1].intersects(ids[i]) {
        return false
      }
    }
  }
  true
}

// ============================================================================
// Constructors & Normalization
// ============================================================================

///|
/// Returns the empty `S2CellUnion`.
pub fn S2CellUnion::empty() -> S2CellUnion {
  { cells: [], }
}

///|
/// Copies `ids` and returns a canonically normalized `S2CellUnion`.
pub fn S2CellUnion::from_ids(ids : Array[S2CellId]) -> S2CellUnion {
  let copy : Array[S2CellId] = []
  for i = 0; i < ids.length(); i = i + 1 {
    copy.push(ids[i])
  }
  { cells: copy, }.normalize()
}

///|
/// Checked verbatim constructor preserving unmerged sibling cells ONLY when
/// every cell is valid and the array is strictly sorted and non-overlapping.
/// Rejects invalid IDs (`InvalidCellId`) or unsorted/overlapping sets (`InvalidCoordinates`).
pub fn S2CellUnion::from_ids_verbatim(
  ids : Array[S2CellId],
) -> Result[S2CellUnion, S2Error] {
  let copy : Array[S2CellId] = []
  for i = 0; i < ids.length(); i = i + 1 {
    let id = ids[i]
    if !id.is_valid() {
      return Err(InvalidCellId(id.value))
    }
    if i > 0 && (!(ids[i - 1] < id) || ids[i - 1].intersects(id)) {
      return Err(InvalidCoordinates)
    }
    copy.push(id)
  }
  Ok({ cells: copy, })
}

///|
/// Copies `ids` verbatim when they already satisfy the valid, strictly sorted,
/// non-overlapping union invariant (without merging 4 siblings); otherwise
/// normalizes so `O(log N)` membership queries and area sums remain exact.
pub fn S2CellUnion::from_ids_raw(ids : Array[S2CellId]) -> S2CellUnion {
  let copy : Array[S2CellId] = []
  for i = 0; i < ids.length(); i = i + 1 {
    copy.push(ids[i])
  }
  if is_valid_sorted_disjoint(copy) {
    { cells: copy, }
  } else {
    { cells: copy, }.normalize()
  }
}

///|
/// Strictly parses an array of S2 cell tokens into a normalized `S2CellUnion`.
/// Rejects any invalid token (including `"X"` / `none()` and sentinel IDs).
pub fn S2CellUnion::from_tokens(
  tokens : Array[String],
) -> Result[S2CellUnion, S2Error] {
  let ids : Array[S2CellId] = []
  for i = 0; i < tokens.length(); i = i + 1 {
    let tok = tokens[i]
    match S2CellId::from_token(tok) {
      Err(e) => return Err(e)
      Ok(id) =>
        if !id.is_valid() {
          return Err(InvalidToken(tok))
        } else {
          ids.push(id)
        }
    }
  }
  Ok(S2CellUnion::from_ids(ids))
}

///|
/// Converts the cells in this union to their canonical Google S2 hex tokens.
pub fn S2CellUnion::to_tokens(self : S2CellUnion) -> Array[String] {
  let out : Array[String] = []
  for i = 0; i < self.cells.length(); i = i + 1 {
    out.push(self.cells[i].to_token())
  }
  out
}

///|
/// Returns the canonical normalized `S2CellUnion`:
/// 1. Sorts valid `S2CellId`s in ascending unsigned order.
/// 2. Discards any cell contained by an already-emitted cell (or pops earlier
///    cells contained by a larger parent cell).
/// 3. Recursively merges complete 4-sibling groups into their immediate parent
///    using `(a ^ b ^ c) == d && !d.is_face()` and sibling mask verification.
pub fn S2CellUnion::normalize(self : S2CellUnion) -> S2CellUnion {
  let sorted : Array[S2CellId] = []
  for i = 0; i < self.cells.length(); i = i + 1 {
    let id = self.cells[i]
    if id.is_valid() {
      sorted.push(id)
    }
  }
  sorted.sort()
  let out : Array[S2CellId] = []
  for i = 0; i < sorted.length(); i = i + 1 {
    let mut cur = sorted[i]
    if out.length() > 0 && out[out.length() - 1].contains(cur) {
      continue
    }
    while out.length() > 0 && cur.contains(out[out.length() - 1]) {
      let _ = out.pop()
    }
    while out.length() >= 3 {
      let n = out.length()
      let a = out[n - 3].value
      let b = out[n - 2].value
      let c = out[n - 1].value
      let d = cur.value
      if (a ^ b ^ c) != d || cur.is_face() {
        break
      }
      let m = cur.lsb() << 1
      let mask = (m + (m << 1)).lnot()
      let id_masked = d & mask
      if (a & mask) != id_masked ||
        (b & mask) != id_masked ||
        (c & mask) != id_masked {
        break
      }
      let _ = out.pop()
      let _ = out.pop()
      let _ = out.pop()
      cur = cur.immediate_parent()
    }
    out.push(cur)
  }
  { cells: out, }
}

///|
/// Checked denormalizer enforcing `min_level in [0, 30]`, `level_mod in {1, 2, 3}`,
/// valid cell IDs, and preflight saturating descendant-count budgeting against
/// `max_cells` before allocating (`Err(ResourceLimit)` if exceeded).
///
/// Note: when `level_mod > 1` and a cell's level exceeds the largest congruent
/// level `<= 30`, its target level legitimately caps at `MAX_CELL_LEVEL` (30)
/// matching Google S2 `S2CellUnion::Denormalize`.
pub fn S2CellUnion::denormalize_checked(
  self : S2CellUnion,
  min_level : Int32,
  level_mod : Int32,
  max_cells~ : Int32 = DEFAULT_MAX_DENORMALIZE_CELLS,
) -> Result[Array[S2CellId], S2Error] {
  if min_level < 0 || min_level > MAX_CELL_LEVEL {
    return Err(InvalidLevel(min_level))
  }
  if level_mod < 1 || level_mod > 3 || max_cells < 0 {
    return Err(InvalidCovererOptions)
  }
  let target_levels : Array[Int32] = []
  let limit64 = max_cells.to_int64()
  let mut total64 : Int64 = 0L
  for i = 0; i < self.cells.length(); i = i + 1 {
    let id = self.cells[i]
    if !id.is_valid() {
      return Err(InvalidCellId(id.value))
    }
    let level = id.level()
    let mut new_level = if level > min_level { level } else { min_level }
    if level_mod > 1 {
      let rem = (new_level - min_level) % level_mod
      if rem != 0 {
        new_level = new_level + (level_mod - rem)
      }
      if new_level > MAX_CELL_LEVEL {
        new_level = MAX_CELL_LEVEL
      }
    }
    target_levels.push(new_level)
    let delta = new_level - level
    if delta <= 0 {
      total64 = total64 + 1L
    } else if delta > 15 {
      // 4^16 exceeds 32-bit cell budgets immediately without shifting overflow.
      return Err(ResourceLimit)
    } else {
      let sub = 1L << (2 * delta)
      total64 = total64 + sub
    }
    if total64 > limit64 {
      return Err(ResourceLimit)
    }
  }
  let out : Array[S2CellId] = []
  for i = 0; i < self.cells.length(); i = i + 1 {
    let id = self.cells[i]
    let level = id.level()
    let new_level = target_levels[i]
    if new_level <= level {
      out.push(id)
    } else {
      let mut cur = id.child_begin_at_level(new_level)
      let end = id.child_end_at_level(new_level)
      while cur != end {
        out.push(cur)
        cur = cur.next()
      }
    }
  }
  Ok(out)
}

///|
/// Subdivides cells so every output cell satisfies `level >= min_level` and
/// `(level - min_level) % level_mod == 0` (clamped at `MAX_CELL_LEVEL`).
/// For untrusted or large-span calls, prefer `denormalize_checked`.
pub fn S2CellUnion::denormalize(
  self : S2CellUnion,
  min_level : Int32,
  level_mod : Int32,
) -> Array[S2CellId] {
  let clamped_min = if min_level < 0 {
    0
  } else if min_level > MAX_CELL_LEVEL {
    MAX_CELL_LEVEL
  } else {
    min_level
  }
  let lm = if level_mod < 1 { 1 } else if level_mod > 3 { 3 } else { level_mod }
  match self.denormalize_checked(clamped_min, lm) {
    Ok(arr) => arr
    Err(_) => []
  }
}

// ============================================================================
// Accessors & Membership Queries
// ============================================================================

///|
/// Returns the number of cells in this union.
pub fn S2CellUnion::num_cells(self : S2CellUnion) -> Int32 {
  self.cells.length()
}

///|
/// Returns `true` if this union contains no cells.
pub fn S2CellUnion::is_empty(self : S2CellUnion) -> Bool {
  self.cells.length() == 0
}

///|
/// Returns `true` if `self` contains `id` (`O(log N)` binary search).
pub fn S2CellUnion::contains_id(self : S2CellUnion, id : S2CellId) -> Bool {
  if !id.is_valid() || self.cells.length() == 0 {
    return false
  }
  let i = cell_id_lower_bound(self.cells, id)
  if i < self.cells.length() && self.cells[i].range_min() <= id {
    return true
  }
  i > 0 && self.cells[i - 1].range_max() >= id
}

///|
/// Returns `true` if `self` contains unit point `p`.
pub fn S2CellUnion::contains_point(self : S2CellUnion, p : S2Point) -> Bool {
  self.contains_id(S2CellId::from_point(p))
}

///|
/// Returns `true` if `self` intersects `id` (`O(log N)` binary search).
pub fn S2CellUnion::intersects_id(self : S2CellUnion, id : S2CellId) -> Bool {
  if !id.is_valid() || self.cells.length() == 0 {
    return false
  }
  let i = cell_id_lower_bound(self.cells, id)
  if i < self.cells.length() && self.cells[i].range_min() <= id.range_max() {
    return true
  }
  i > 0 && self.cells[i - 1].range_max() >= id.range_min()
}

///|
/// Returns `true` if `self` contains every cell in `other`.
pub fn S2CellUnion::contains_union(
  self : S2CellUnion,
  other : S2CellUnion,
) -> Bool {
  for i = 0; i < other.cells.length(); i = i + 1 {
    if !self.contains_id(other.cells[i]) {
      return false
    }
  }
  true
}

///|
/// Returns `true` if `self` and `other` share any point/cell.
pub fn S2CellUnion::intersects_union(
  self : S2CellUnion,
  other : S2CellUnion,
) -> Bool {
  for i = 0; i < other.cells.length(); i = i + 1 {
    if self.intersects_id(other.cells[i]) {
      return true
    }
  }
  false
}

// ============================================================================
// Boolean Set Operations
// ============================================================================

///|
/// Returns the normalized union `self ∪ other`.
pub fn S2CellUnion::union(
  self : S2CellUnion,
  other : S2CellUnion,
) -> S2CellUnion {
  let merged : Array[S2CellId] = []
  for i = 0; i < self.cells.length(); i = i + 1 {
    merged.push(self.cells[i])
  }
  for i = 0; i < other.cells.length(); i = i + 1 {
    merged.push(other.cells[i])
  }
  { cells: merged, }.normalize()
}

///|
/// Returns the normalized intersection of `self` with a single cell `id`.
pub fn S2CellUnion::intersection_with_id(
  self : S2CellUnion,
  id : S2CellId,
) -> S2CellUnion {
  if !id.is_valid() || self.cells.length() == 0 {
    return S2CellUnion::empty()
  }
  if self.contains_id(id) {
    return { cells: [id], }
  }
  let rmin = id.range_min()
  let rmax = id.range_max()
  let mut i = cell_id_lower_bound(self.cells, rmin)
  let out : Array[S2CellId] = []
  while i < self.cells.length() && self.cells[i] <= rmax {
    out.push(self.cells[i])
    i = i + 1
  }
  { cells: out, }
}

///|
/// Returns the normalized intersection `self ∩ other` via linear merge.
pub fn S2CellUnion::intersection(
  self : S2CellUnion,
  other : S2CellUnion,
) -> S2CellUnion {
  let a = self.cells
  let b = other.cells
  let out : Array[S2CellId] = []
  let mut i = 0
  let mut j = 0
  while i < a.length() && j < b.length() {
    let imin = a[i].range_min()
    let jmin = b[j].range_min()
    if imin > jmin {
      if a[i] <= b[j].range_max() {
        out.push(a[i])
        i = i + 1
      } else {
        let mut next_j = cell_id_lower_bound(b, imin)
        if next_j > 0 && b[next_j - 1].range_max() >= imin {
          next_j = next_j - 1
        }
        j = if next_j > j { next_j } else { j + 1 }
      }
    } else if jmin > imin {
      if b[j] <= a[i].range_max() {
        out.push(b[j])
        j = j + 1
      } else {
        let mut next_i = cell_id_lower_bound(a, jmin)
        if next_i > 0 && a[next_i - 1].range_max() >= jmin {
          next_i = next_i - 1
        }
        i = if next_i > i { next_i } else { i + 1 }
      }
    } else if a[i] < b[j] {
      out.push(a[i])
      i = i + 1
    } else if b[j] < a[i] {
      out.push(b[j])
      j = j + 1
    } else {
      out.push(a[i])
      i = i + 1
      j = j + 1
    }
  }
  { cells: out, }.normalize()
}

///|
fn get_difference_internal(
  cell_id : S2CellId,
  other : S2CellUnion,
  out : Array[S2CellId],
) -> Unit {
  if !other.intersects_id(cell_id) {
    out.push(cell_id)
  } else if !other.contains_id(cell_id) {
    let mut child = cell_id.child_begin()
    let end = cell_id.child_end()
    while child != end {
      get_difference_internal(child, other, out)
      child = child.next()
    }
  }
}

///|
/// Returns the normalized set difference `self \ other`.
pub fn S2CellUnion::difference(
  self : S2CellUnion,
  other : S2CellUnion,
) -> S2CellUnion {
  if self.is_empty() {
    return S2CellUnion::empty()
  }
  if other.is_empty() {
    return S2CellUnion::from_ids(self.cells)
  }
  let out : Array[S2CellId] = []
  for i = 0; i < self.cells.length(); i = i + 1 {
    get_difference_internal(self.cells[i], other, out)
  }
  { cells: out, }.normalize()
}

// ============================================================================
// Area, Bounds & S2Region Implementation
// ============================================================================

///|
/// Returns the exact total spherical area in steradians across all cells.
pub fn S2CellUnion::exact_area(self : S2CellUnion) -> Double {
  let mut total = 0.0
  for i = 0; i < self.cells.length(); i = i + 1 {
    total = total + S2Cell::from_id(self.cells[i]).exact_area()
  }
  total
}

///|
/// Returns the fast approximate total spherical area in steradians.
pub fn S2CellUnion::approx_area(self : S2CellUnion) -> Double {
  let mut total = 0.0
  for i = 0; i < self.cells.length(); i = i + 1 {
    total = total + S2Cell::from_id(self.cells[i]).approx_area()
  }
  total
}

///|
/// Returns the level-average total spherical area in steradians.
pub fn S2CellUnion::average_area(self : S2CellUnion) -> Double {
  let mut total = 0.0
  for i = 0; i < self.cells.length(); i = i + 1 {
    total = total + S2Cell::from_id(self.cells[i]).average_area()
  }
  total
}

///|
/// Returns a conservative `S2LatLngRect` bounding all cells in this union.
pub fn S2CellUnion::get_rect_bound(self : S2CellUnion) -> S2LatLngRect {
  let mut bound = S2LatLngRect::empty()
  for i = 0; i < self.cells.length(); i = i + 1 {
    bound = bound.union(S2Cell::from_id(self.cells[i]).get_rect_bound())
  }
  bound
}

///|
/// Returns a tight conservative `S2Cap` bounding all cells in this union
/// matching Google S2 `S2CellUnion::GetCapBound`.
pub fn S2CellUnion::get_cap_bound(self : S2CellUnion) -> S2Cap {
  if self.is_empty() {
    return S2Cap::empty()
  }
  let mut cx = 0.0
  let mut cy = 0.0
  let mut cz = 0.0
  for i = 0; i < self.cells.length(); i = i + 1 {
    let id = self.cells[i]
    let area = avg_area(id.level())
    let pt = id.to_point()
    cx = cx + area * pt.x
    cy = cy + area * pt.y
    cz = cz + area * pt.z
  }
  let raw_center : S2Point = { x: cx, y: cy, z: cz, }
  let center = if raw_center.norm2() == 0.0 {
    { x: 1.0, y: 0.0, z: 0.0, }
  } else {
    raw_center.normalize()
  }
  let mut cap = S2Cap::from_point(center)
  for i = 0; i < self.cells.length(); i = i + 1 {
    cap = cap.add_cap(S2Cell::from_id(self.cells[i]).get_cap_bound())
  }
  cap
}

///|
/// Returns `true` if `self` completely contains `cell`.
pub fn S2CellUnion::contains_cell(self : S2CellUnion, cell : S2Cell) -> Bool {
  self.contains_id(cell.id)
}

///|
/// Returns `true` if `self` intersects `cell`.
pub fn S2CellUnion::may_intersect(self : S2CellUnion, cell : S2Cell) -> Bool {
  self.intersects_id(cell.id)
}

///|
/// Returns a tight covering of at most 6 `S2CellId`s containing `self`.
/// Small unions (`<= 6` cells) return their exact cell IDs; larger unions use
/// `get_cap_bound().get_cell_union_bound()`, tightened to the unique touched
/// cube faces whenever the cap bound falls back to all 6 faces.
pub fn S2CellUnion::get_cell_union_bound(self : S2CellUnion) -> Array[S2CellId] {
  if self.cells.length() <= 6 {
    let out : Array[S2CellId] = []
    for i = 0; i < self.cells.length(); i = i + 1 {
      out.push(self.cells[i])
    }
    return out
  }
  let cap_cells = self.get_cap_bound().get_cell_union_bound()
  if cap_cells.length() < 6 {
    return cap_cells
  }
  let face_seen = Array::make(6, false)
  for i = 0; i < self.cells.length(); i = i + 1 {
    let f = self.cells[i].face()
    if f >= 0 && f < 6 {
      face_seen[f] = true
    }
  }
  let faces : Array[S2CellId] = []
  for f = 0; f < 6; f = f + 1 {
    if face_seen[f] {
      faces.push(S2CellId::from_face(f))
    }
  }
  faces
}

///|
pub impl S2Region for S2CellUnion with fn contains_point(self, p) {
  self.contains_point(p)
}

///|
pub impl S2Region for S2CellUnion with fn contains_cell(self, cell) {
  self.contains_cell(cell)
}

///|
pub impl S2Region for S2CellUnion with fn may_intersect(self, cell) {
  self.may_intersect(cell)
}

///|
pub impl S2Region for S2CellUnion with fn get_cap_bound(self) {
  self.get_cap_bound()
}

///|
pub impl S2Region for S2CellUnion with fn get_rect_bound(self) {
  self.get_rect_bound()
}

///|
pub impl S2Region for S2CellUnion with fn get_cell_union_bound(self) {
  self.get_cell_union_bound()
}
