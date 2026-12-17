///|
/// Complete 64-bit unsigned Hilbert `S2CellId` implementation matching
/// Google S2 Geometry (`s2cell_id.h` / `s2cell_id.cc`) bit-for-bit.

///|
/// Number of cube faces (`6`).
pub const NUM_FACES : Int32 = 6

///|
/// Number of non-face bits in an `S2CellId` (`2 * 30 + 1 = 61`).
const POS_BITS : Int32 = 61

///|
/// `6UL << 61`: total Hilbert range across all 6 cube faces.
const WRAP_OFFSET : UInt64 = 0xc000000000000000UL

///|
/// Bitmask of valid even LSB sentinel positions (bits `0, 2, ..., 60`).
const VALID_LSB_MASK : UInt64 = 0x1555555555555555UL

///|
/// Bitmask used in `to_face_ij_orientation` to determine odd-level orientation swap.
const ODD_LEVEL_LSB_MASK : UInt64 = 0x1111111111111110UL

///|
const LOOKUP_BITS : Int32 = 4

///|
const SWAP_MASK : Int32 = 1

///|
const INVERT_MASK : Int32 = 2

///|
let k_pos_to_orientation : FixedArray[Int32] = [1, 0, 0, 3]

///|
let k_pos_to_ij : FixedArray[FixedArray[Int32]] = [
  [0, 1, 3, 2],
  [0, 2, 3, 1],
  [3, 2, 0, 1],
  [3, 1, 0, 2],
]

///|
fn init_lookup_cell(
  lookup_pos : FixedArray[Int32],
  lookup_ij : FixedArray[Int32],
  level : Int32,
  i : Int32,
  j : Int32,
  orig_orientation : Int32,
  pos : Int32,
  orientation : Int32,
) -> Unit {
  if level == LOOKUP_BITS {
    let ij = (i << LOOKUP_BITS) + j
    lookup_pos[(ij << 2) + orig_orientation] = (pos << 2) + orientation
    lookup_ij[(pos << 2) + orig_orientation] = (ij << 2) + orientation
  } else {
    let next_level = level + 1
    let i2 = i << 1
    let j2 = j << 1
    let pos2 = pos << 2
    let r = k_pos_to_ij[orientation]
    for k = 0; k < 4; k = k + 1 {
      let rk = r[k]
      init_lookup_cell(
        lookup_pos,
        lookup_ij,
        next_level,
        i2 + (rk >> 1),
        j2 + (rk & 1),
        orig_orientation,
        pos2 + k,
        orientation ^ k_pos_to_orientation[k],
      )
    }
  }
}

///|
fn build_hilbert_tables() -> (FixedArray[Int32], FixedArray[Int32]) {
  let len = 1 << (2 * LOOKUP_BITS + 2)
  let lp = FixedArray::make(len, 0)
  let li = FixedArray::make(len, 0)
  init_lookup_cell(lp, li, 0, 0, 0, 0, 0, 0)
  init_lookup_cell(lp, li, 0, 0, 0, SWAP_MASK, 0, SWAP_MASK)
  init_lookup_cell(lp, li, 0, 0, 0, INVERT_MASK, 0, INVERT_MASK)
  init_lookup_cell(
    lp,
    li,
    0,
    0,
    0,
    SWAP_MASK | INVERT_MASK,
    0,
    SWAP_MASK | INVERT_MASK,
  )
  (lp, li)
}

///|
let hilbert_tables : (FixedArray[Int32], FixedArray[Int32]) = build_hilbert_tables()

// ============================================================================
// Constructors & Special IDs
// ============================================================================

///|
/// Returns the invalid empty cell ID (`0x0000000000000000UL`, token `"X"`).
pub fn S2CellId::none() -> S2CellId {
  { value: 0UL, }
}

///|
/// Returns the sentinel ID (`0xffffffffffffffffUL`), greater than all valid IDs.
pub fn S2CellId::sentinel() -> S2CellId {
  { value: 0xffffffffffffffffUL, }
}

///|
/// Wraps a raw `UInt64` as an `S2CellId` without validation.
pub fn S2CellId::from_raw(value : UInt64) -> S2CellId {
  { value, }
}

///|
/// Returns the level-0 cell ID for cube `face` (`0..5`), or `none()` if out of range.
pub fn S2CellId::from_face(face : Int32) -> S2CellId {
  if face < 0 || face >= NUM_FACES {
    return S2CellId::none()
  }
  { value: (face.to_uint64() << POS_BITS) + S2CellId::lsb_for_level(0), }
}

///|
/// Checked constructor for a level-0 face cell (`face` in `0..5`).
pub fn S2CellId::from_face_checked(face : Int32) -> Result[S2CellId, S2Error] {
  if face < 0 || face >= NUM_FACES {
    Err(InvalidFace(face))
  } else {
    Ok(S2CellId::from_face(face))
  }
}

///|
/// Constructs a cell ID from `(face, pos, level)`.
pub fn S2CellId::from_face_pos_level(
  face : Int32,
  pos : UInt64,
  level : Int32,
) -> S2CellId {
  let raw : S2CellId = { value: (face.to_uint64() << POS_BITS) + (pos | 1UL), }
  raw.parent(level)
}

///|
/// Constructs a leaf (level-30) `S2CellId` from `(face, i, j)`.
pub fn S2CellId::from_face_ij(face : Int32, i : Int32, j : Int32) -> S2CellId {
  let lookup_pos = hilbert_tables.0
  let mut n = face.to_uint64() << (POS_BITS - 1)
  let mut bits = face & SWAP_MASK
  let mask = (1 << LOOKUP_BITS) - 1
  let mut k = 7
  while k >= 0 {
    bits = bits | (((i >> (k * LOOKUP_BITS)) & mask) << (LOOKUP_BITS + 2))
    bits = bits | (((j >> (k * LOOKUP_BITS)) & mask) << 2)
    bits = lookup_pos[bits]
    n = n | ((bits >> 2).to_uint64() << (k * 2 * LOOKUP_BITS))
    bits = bits & (SWAP_MASK | INVERT_MASK)
    k = k - 1
  }
  { value: (n << 1) | 1UL, }
}

///|
/// Constructs a leaf `S2CellId` from `(face, i, j)` where `i` or `j` may be
/// out of `[0, LIMIT_IJ - 1]`, wrapping across cube edges using LINEAR
/// projection (`2*s - 1` / `0.5*(u + 1)`) per Google S2 `FromFaceIJWrap`.
pub fn S2CellId::from_face_ij_wrap(
  face : Int32,
  i : Int32,
  j : Int32,
) -> S2CellId {
  let ci = if i < -1 { -1 } else if i > LIMIT_IJ { LIMIT_IJ } else { i }
  let cj = if j < -1 { -1 } else if j > LIMIT_IJ { LIMIT_IJ } else { j }
  let scale = inv_limit_ij
  let limit = 1.0 + DBL_EPSILON
  let half = LIMIT_IJ / 2
  let u = Double::max(
    -limit,
    Double::min(limit, scale * (2 * (ci - half) + 1).to_double()),
  )
  let v = Double::max(
    -limit,
    Double::min(limit, scale * (2 * (cj - half) + 1).to_double()),
  )
  let fuv = xyz_to_face_uv(face_uv_to_xyz(face, u, v))
  S2CellId::from_face_ij(
    fuv.face,
    st_to_ij(0.5 * (fuv.u + 1.0)),
    st_to_ij(0.5 * (fuv.v + 1.0)),
  )
}

///|
/// Dispatches to `from_face_ij` when `same_face` is `true`, otherwise
/// `from_face_ij_wrap`.
pub fn S2CellId::from_face_ij_same(
  face : Int32,
  i : Int32,
  j : Int32,
  same_face : Bool,
) -> S2CellId {
  if same_face {
    S2CellId::from_face_ij(face, i, j)
  } else {
    S2CellId::from_face_ij_wrap(face, i, j)
  }
}

///|
/// Returns the leaf (level-30) `S2CellId` containing `p`.
pub fn S2CellId::from_point(p : S2Point) -> S2CellId {
  let fuv = xyz_to_face_uv(p)
  let i = st_to_ij(uv_to_st(fuv.u))
  let j = st_to_ij(uv_to_st(fuv.v))
  S2CellId::from_face_ij(fuv.face, i, j)
}

///|
/// Returns the leaf (level-30) `S2CellId` containing `ll`.
pub fn S2CellId::from_lat_lng(ll : S2LatLng) -> S2CellId {
  S2CellId::from_point(ll.cell_direction())
}

// ============================================================================
// Token Encoding & Decoding
// ============================================================================

///|
fn nibble_to_hex_char(n : Int32) -> Char {
  match n {
    0 => '0'
    1 => '1'
    2 => '2'
    3 => '3'
    4 => '4'
    5 => '5'
    6 => '6'
    7 => '7'
    8 => '8'
    9 => '9'
    10 => 'a'
    11 => 'b'
    12 => 'c'
    13 => 'd'
    14 => 'e'
    _ => 'f'
  }
}

///|
fn hex_unit_to_nibble(cu : UInt16) -> Int32 {
  let c = cu.to_int()
  if c >= 48 && c <= 57 {
    c - 48
  } else if c >= 97 && c <= 102 {
    c - 87
  } else if c >= 65 && c <= 70 {
    c - 55
  } else {
    -1
  }
}

///|
/// Encodes this `S2CellId` as a canonical lowercase hexadecimal token with
/// trailing `'0'` digits stripped, or `"X"` for `none()`.
pub fn S2CellId::to_token(self : S2CellId) -> String {
  if self.value == 0UL {
    return "X"
  }
  let zero_nibbles = self.value.ctz() / 4
  let len = 16 - zero_nibbles
  let buf = StringBuilder::StringBuilder(capacity=len)
  for idx = 0; idx < len; idx = idx + 1 {
    let shift = (15 - idx) * 4
    let nibble = ((self.value >> shift) & 0xfUL).to_int()
    buf.write_char(nibble_to_hex_char(nibble))
  }
  buf.to_string()
}

///|
/// Lossy / C++-compatible token parser matching `S2CellId::FromToken`:
/// returns `none()` on empty, >16 char, or non-hex input; does not reject
/// invalid bit patterns such as `"ffffffffffffffff"`.
pub fn S2CellId::from_token_lossy(token : String) -> S2CellId {
  let len = token.length()
  if len == 0 || len > 16 {
    return S2CellId::none()
  }
  let mut v = 0UL
  for idx = 0; idx < len; idx = idx + 1 {
    let d = hex_unit_to_nibble(token[idx])
    if d < 0 {
      return S2CellId::none()
    }
    v = (v << 4) | d.to_uint64()
  }
  { value: v << ((16 - len) * 4), }
}

///|
/// Strict checked token parser:
/// - `"X"` -> `Ok(S2CellId::none())`
/// - 1..16 ASCII hex digits, right-padded with `'0'`s, MUST satisfy `is_valid()`
/// - rejects `""`, `"0"`, `"00"`, `"X0"`, `"g"`, >16 chars, `"ffffffffffffffff"`, `"2"`, etc.
pub fn S2CellId::from_token(token : String) -> Result[S2CellId, S2Error] {
  if token == "X" {
    return Ok(S2CellId::none())
  }
  let len = token.length()
  if len == 0 || len > 16 {
    return Err(InvalidToken(token))
  }
  let mut v = 0UL
  for idx = 0; idx < len; idx = idx + 1 {
    let d = hex_unit_to_nibble(token[idx])
    if d < 0 {
      return Err(InvalidToken(token))
    }
    v = (v << 4) | d.to_uint64()
  }
  let id : S2CellId = { value: v << ((16 - len) * 4), }
  if id.is_valid() {
    Ok(id)
  } else {
    Err(InvalidToken(token))
  }
}

// ============================================================================
// Bitwise Predicates & Accessors
// ============================================================================

///|
/// Returns the least significant set bit `id & (-id)`.
pub fn S2CellId::lsb(self : S2CellId) -> UInt64 {
  self.value & (0UL - self.value)
}

///|
/// Returns the sentinel LSB for `level` (`1UL << (2 * (30 - level))`).
pub fn S2CellId::lsb_for_level(level : Int32) -> UInt64 {
  1UL << (2 * (MAX_CELL_LEVEL - level))
}

///|
/// Returns `true` if `self` encodes a valid S2 cell (`face < 6` and even LSB bit).
pub fn S2CellId::is_valid(self : S2CellId) -> Bool {
  self.value >> POS_BITS < NUM_FACES.to_uint64() &&
  (self.lsb() & VALID_LSB_MASK) != 0UL
}

///|
/// Returns `true` if `self` is a valid level-0 face cell.
pub fn S2CellId::is_face(self : S2CellId) -> Bool {
  self.is_valid() && (self.value & (S2CellId::lsb_for_level(0) - 1UL)) == 0UL
}

///|
/// Returns `true` if `self` is a valid level-30 leaf cell.
pub fn S2CellId::is_leaf(self : S2CellId) -> Bool {
  self.is_valid() && (self.value & 1UL) != 0UL
}

///|
/// Returns the cube face index (`0..5`).
pub fn S2CellId::face(self : S2CellId) -> Int32 {
  (self.value >> POS_BITS).to_int()
}

///|
/// Returns the 61-bit position along the Hilbert curve within the face.
pub fn S2CellId::pos(self : S2CellId) -> UInt64 {
  self.value & ((1UL << POS_BITS) - 1UL)
}

///|
/// Returns the subdivision level (`0..30`) of a valid cell ID.
pub fn S2CellId::level(self : S2CellId) -> Int32 {
  MAX_CELL_LEVEL - (self.value.ctz() >> 1)
}

///|
/// Checked variant of `level()` returning `Err(InvalidCellId(_))` if invalid.
pub fn S2CellId::level_checked(self : S2CellId) -> Result[Int32, S2Error] {
  if !self.is_valid() {
    Err(InvalidCellId(self.value))
  } else {
    Ok(self.level())
  }
}

///|
/// Discrete `(i, j)` edge size `1 << (30 - level)` at `level`.
pub fn S2CellId::size_ij_for_level(level : Int32) -> Int32 {
  1 << (MAX_CELL_LEVEL - level)
}

///|
/// Discrete `(i, j)` edge size of this cell.
pub fn S2CellId::size_ij(self : S2CellId) -> Int32 {
  S2CellId::size_ij_for_level(self.level())
}

///|
/// `(s, t)` edge size at `level`.
pub fn S2CellId::size_st_for_level(level : Int32) -> Double {
  ij_to_st_min(S2CellId::size_ij_for_level(level))
}

///|
/// `(s, t)` edge size of this cell.
pub fn S2CellId::size_st(self : S2CellId) -> Double {
  S2CellId::size_st_for_level(self.level())
}

// ============================================================================
// Hierarchy, Ranges, & Hilbert Traversal
// ============================================================================

///|
/// Returns the ancestor cell at `level` (`0 <= level <= self.level()`).
pub fn S2CellId::parent(self : S2CellId, level : Int32) -> S2CellId {
  let new_lsb = S2CellId::lsb_for_level(level)
  { value: (self.value & (0UL - new_lsb)) | new_lsb, }
}

///|
/// Returns the immediate parent cell at `self.level() - 1`.
pub fn S2CellId::immediate_parent(self : S2CellId) -> S2CellId {
  let new_lsb = self.lsb() << 2
  { value: (self.value & (0UL - new_lsb)) | new_lsb, }
}

///|
/// Returns the child cell at `position` (`0..3`) for a non-leaf cell.
pub fn S2CellId::child(self : S2CellId, position : Int32) -> S2CellId {
  let b = self.lsb()
  let c = b >> 2
  { value: self.value - b + (2 * position + 1).to_uint64() * c, }
}

///|
/// Returns all 4 immediate children in Hilbert order `[0, 1, 2, 3]`.
pub fn S2CellId::children(self : S2CellId) -> Array[S2CellId] {
  [self.child(0), self.child(1), self.child(2), self.child(3)]
}

///|
/// Returns the child index (`0..3`) of this cell's ancestor at `level` (`1..30`)
/// within its parent at `level - 1`.
pub fn S2CellId::child_position(self : S2CellId, level : Int32) -> Int32 {
  ((self.value >> (2 * (MAX_CELL_LEVEL - level) + 1)) & 3UL).to_int()
}

///|
/// Returns the minimum leaf cell ID contained in this cell.
pub fn S2CellId::range_min(self : S2CellId) -> S2CellId {
  { value: self.value - (self.lsb() - 1UL), }
}

///|
/// Returns the maximum leaf cell ID contained in this cell.
pub fn S2CellId::range_max(self : S2CellId) -> S2CellId {
  { value: self.value + (self.lsb() - 1UL), }
}

///|
/// Returns the first immediate child of this cell (`child(0)`).
pub fn S2CellId::child_begin(self : S2CellId) -> S2CellId {
  let old_lsb = self.lsb()
  { value: self.value - old_lsb + (old_lsb >> 2), }
}

///|
/// Returns the first descendant of this cell at `level`.
pub fn S2CellId::child_begin_at_level(
  self : S2CellId,
  level : Int32,
) -> S2CellId {
  { value: self.value - self.lsb() + S2CellId::lsb_for_level(level), }
}

///|
/// Returns the one-past-the-end immediate child ID of this cell.
pub fn S2CellId::child_end(self : S2CellId) -> S2CellId {
  let old_lsb = self.lsb()
  { value: self.value + old_lsb + (old_lsb >> 2), }
}

///|
/// Returns the one-past-the-end descendant ID of this cell at `level`.
pub fn S2CellId::child_end_at_level(self : S2CellId, level : Int32) -> S2CellId {
  { value: self.value + self.lsb() + S2CellId::lsb_for_level(level), }
}

///|
/// Returns the first valid cell ID at `level` (on face 0).
pub fn S2CellId::begin(level : Int32) -> S2CellId {
  S2CellId::from_face(0).child_begin_at_level(level)
}

///|
/// Returns the one-past-the-end cell ID at `level` (past face 5).
pub fn S2CellId::end(level : Int32) -> S2CellId {
  S2CellId::from_face(5).child_end_at_level(level)
}

///|
/// Returns `true` if `self` contains `other` (including `self == other`).
pub fn S2CellId::contains(self : S2CellId, other : S2CellId) -> Bool {
  other.value >= self.range_min().value && other.value <= self.range_max().value
}

///|
/// Returns `true` if `self` and `other` share any leaf cell.
pub fn S2CellId::intersects(self : S2CellId, other : S2CellId) -> Bool {
  other.range_min().value <= self.range_max().value &&
  other.range_max().value >= self.range_min().value
}

///|
/// Returns the next cell ID at the same level along the Hilbert curve.
pub fn S2CellId::next(self : S2CellId) -> S2CellId {
  { value: self.value + (self.lsb() << 1), }
}

///|
/// Returns the previous cell ID at the same level along the Hilbert curve.
pub fn S2CellId::prev(self : S2CellId) -> S2CellId {
  { value: self.value - (self.lsb() << 1), }
}

///|
/// Returns the next cell ID at the same level, wrapping from face 5 back to face 0.
pub fn S2CellId::next_wrap(self : S2CellId) -> S2CellId {
  let n = self.next()
  if n.value < WRAP_OFFSET {
    n
  } else {
    { value: n.value - WRAP_OFFSET, }
  }
}

///|
/// Returns the previous cell ID at the same level, wrapping from face 0 back to face 5.
pub fn S2CellId::prev_wrap(self : S2CellId) -> S2CellId {
  let p = self.prev()
  if p.value < WRAP_OFFSET {
    p
  } else {
    { value: p.value + WRAP_OFFSET, }
  }
}

///|
/// Advances `self` by `steps` cells at the same level, clamped to `[begin(L), end(L)]`.
pub fn S2CellId::advance(self : S2CellId, steps : Int64) -> S2CellId {
  if steps == 0L {
    return self
  }
  let step_shift = 2 * (MAX_CELL_LEVEL - self.level()) + 1
  if steps < 0L {
    let min_steps = -(self.value >> step_shift).reinterpret_as_int64()
    let clamped = if steps < min_steps { min_steps } else { steps }
    { value: self.value + (clamped.reinterpret_as_uint64() << step_shift), }
  } else {
    let max_steps = ((WRAP_OFFSET + self.lsb() - self.value) >> step_shift).reinterpret_as_int64()
    let clamped = if steps > max_steps { max_steps } else { steps }
    { value: self.value + (clamped.reinterpret_as_uint64() << step_shift), }
  }
}

///|
/// Advances `self` by `steps` cells at the same level, wrapping modulo the total
/// number of cells at that level (overflow-safe for all `Int64` values).
pub fn S2CellId::advance_wrap(self : S2CellId, steps : Int64) -> S2CellId {
  if steps == 0L {
    return self
  }
  let b = self.lsb()
  let shift = 2 * (MAX_CELL_LEVEL - self.level()) + 1
  let count = WRAP_OFFSET >> shift
  let count_i64 = count.reinterpret_as_int64()
  let index = self.value >> shift
  let mut rem = steps % count_i64
  if rem < 0L {
    rem = rem + count_i64
  }
  let r = rem.reinterpret_as_uint64()
  let new_index = if index >= count - r {
    index - (count - r)
  } else {
    index + r
  }
  { value: (new_index << shift) | b, }
}

///|
/// Returns the zero-based index of `self` from `begin(self.level())`.
pub fn S2CellId::distance_from_begin(self : S2CellId) -> Int64 {
  let shift = 2 * (MAX_CELL_LEVEL - self.level()) + 1
  (self.value >> shift).reinterpret_as_int64()
}

///|
/// Returns the deepest common ancestor level of `self` and `other`, or `None`
/// if they lie on different cube faces (or either is invalid).
pub fn S2CellId::common_ancestor_level(
  self : S2CellId,
  other : S2CellId,
) -> Int32? {
  if !self.is_valid() || !other.is_valid() || self.face() != other.face() {
    return None
  }
  let m = (self.value ^ other.value).max(self.lsb()).max(other.lsb())
  let floor_log2 = 63 - m.clz()
  Some((60 - floor_log2) / 2)
}

// ============================================================================
// Face/IJ Decoding & Geometry Centers
// ============================================================================

///|
/// Decodes `(face, i, j, orientation)` via 4-bit Hilbert lookup tables.
/// Note: for non-leaf cells, `(i, j)` is a leaf near the cell center; mask with
/// `~(size_ij - 1)` (i.e. `& (-size_ij)`) for the lower-left leaf corner.
pub fn S2CellId::to_face_ij_orientation(self : S2CellId) -> FaceIJ {
  let lookup_ij = hilbert_tables.1
  let face = self.face()
  let mut bits = face & SWAP_MASK
  let mut i = 0
  let mut j = 0
  let mut k = 7
  while k >= 0 {
    let nbits = if k == 7 {
      MAX_CELL_LEVEL - 7 * LOOKUP_BITS
    } else {
      LOOKUP_BITS
    }
    let mask = (1UL << (2 * nbits)) - 1UL
    let p = ((self.value >> (k * 2 * LOOKUP_BITS + 1)) & mask).to_int()
    bits = bits + (p << 2)
    bits = lookup_ij[bits]
    i = i + (bits >> (LOOKUP_BITS + 2) << (k * LOOKUP_BITS))
    j = j + (((bits >> 2) & ((1 << LOOKUP_BITS) - 1)) << (k * LOOKUP_BITS))
    bits = bits & (SWAP_MASK | INVERT_MASK)
    k = k - 1
  }
  if (self.lsb() & ODD_LEVEL_LSB_MASK) != 0UL {
    bits = bits ^ SWAP_MASK
  }
  { face, i, j, orientation: bits, }
}

///|
/// Returns the exact `(si, ti)` center coordinates in `[0, 2^31]`.
pub fn S2CellId::get_center_si_ti(self : S2CellId) -> (UInt32, UInt32) {
  let fij = self.to_face_ij_orientation()
  let size = self.size_ij()
  let i0 = fij.i & -size
  let j0 = fij.j & -size
  let sz = size.reinterpret_as_uint()
  ((i0.reinterpret_as_uint() << 1) + sz, (j0.reinterpret_as_uint() << 1) + sz)
}

///|
/// Returns the exact `(s, t)` center coordinates in `[0, 1]^2`.
pub fn S2CellId::get_center_st(self : S2CellId) -> (Double, Double) {
  let (si, ti) = self.get_center_si_ti()
  (si_ti_to_st(si), si_ti_to_st(ti))
}

///|
/// Returns the `(u, v)` center coordinates projected from the `(s, t)` midpoint.
pub fn S2CellId::get_center_uv(self : S2CellId) -> (Double, Double) {
  let (s, t) = self.get_center_st()
  (st_to_uv(s), st_to_uv(t))
}

///|
/// Returns the unnormalized 3D vector toward this cell's center.
pub fn S2CellId::to_point_raw(self : S2CellId) -> S2Point {
  let (u, v) = self.get_center_uv()
  face_uv_to_xyz(self.face(), u, v)
}

///|
/// Returns the unit-sphere `S2Point` at this cell's center.
pub fn S2CellId::to_point(self : S2CellId) -> S2Point {
  self.to_point_raw().normalize()
}

///|
/// Returns the `S2LatLng` of this cell's center.
pub fn S2CellId::to_lat_lng(self : S2CellId) -> S2LatLng {
  S2LatLng::from_point(self.to_point_raw())
}

// ============================================================================
// Neighbors
// ============================================================================

///|
/// Returns the 4 same-level edge neighbors in canonical Google S2 order:
/// `[down (j - size), right (i + size), up (j + size), left (i - size)]`.
pub fn S2CellId::edge_neighbors(self : S2CellId) -> Array[S2CellId] {
  let level = self.level()
  let size = S2CellId::size_ij_for_level(level)
  let fij = self.to_face_ij_orientation()
  let f = fij.face
  let i = fij.i
  let j = fij.j
  [
    S2CellId::from_face_ij_same(f, i, j - size, j - size >= 0).parent(level),
    S2CellId::from_face_ij_same(f, i + size, j, i + size < LIMIT_IJ).parent(
      level,
    ),
    S2CellId::from_face_ij_same(f, i, j + size, j + size < LIMIT_IJ).parent(
      level,
    ),
    S2CellId::from_face_ij_same(f, i - size, j, i - size >= 0).parent(level),
  ]
}

///|
/// Returns the cells at `level` (`0 <= level < self.level()`) adjacent to the
/// vertex closest to this cell's center (3 cells at cube corners, 4 elsewhere).
/// Returns `[]` if `self` is invalid or `level` violates `0 <= level < self.level()`.
pub fn S2CellId::vertex_neighbors(
  self : S2CellId,
  level : Int32,
) -> Array[S2CellId] {
  if !self.is_valid() || level < 0 || level >= self.level() {
    return []
  }
  let fij = self.to_face_ij_orientation()
  let f = fij.face
  let i = fij.i
  let j = fij.j
  let halfsize = 1 << (MAX_CELL_LEVEL - (level + 1))
  let size = halfsize << 1
  let (isame, ioffset) = if (i & halfsize) != 0 {
    (i + size < LIMIT_IJ, size)
  } else {
    (i - size >= 0, -size)
  }
  let (jsame, joffset) = if (j & halfsize) != 0 {
    (j + size < LIMIT_IJ, size)
  } else {
    (j - size >= 0, -size)
  }
  let out : Array[S2CellId] = []
  out.push(self.parent(level))
  out.push(S2CellId::from_face_ij_same(f, i + ioffset, j, isame).parent(level))
  out.push(S2CellId::from_face_ij_same(f, i, j + joffset, jsame).parent(level))
  if isame || jsame {
    out.push(
      S2CellId::from_face_ij_same(f, i + ioffset, j + joffset, isame && jsame).parent(
        level,
      ),
    )
  }
  out
}

///|
/// Returns all neighbors of `self` at `nbr_level` (`nbr_level >= self.level()`),
/// sorted in ascending unsigned `S2CellId` order and deduplicated (yielding
/// 7 unique same-level neighbors at cube corners for `level >= 1`, 8 elsewhere).
pub fn S2CellId::all_neighbors(
  self : S2CellId,
  nbr_level : Int32,
) -> Array[S2CellId] {
  let my_level = self.level()
  if nbr_level < my_level || nbr_level > MAX_CELL_LEVEL {
    return []
  }
  let fij = self.to_face_ij_orientation()
  let face = fij.face
  let size = S2CellId::size_ij_for_level(my_level)
  let i = fij.i & -size
  let j = fij.j & -size
  let nbr_size = S2CellId::size_ij_for_level(nbr_level)
  let raw : Array[S2CellId] = []
  let mut k = -nbr_size
  while true {
    let same_face = if k < 0 {
      j + k >= 0
    } else if k >= size {
      j + k < LIMIT_IJ
    } else {
      raw.push(
        S2CellId::from_face_ij_same(face, i + k, j - nbr_size, j - size >= 0).parent(
          nbr_level,
        ),
      )
      raw.push(
        S2CellId::from_face_ij_same(face, i + k, j + size, j + size < LIMIT_IJ).parent(
          nbr_level,
        ),
      )
      true
    }
    raw.push(
      S2CellId::from_face_ij_same(
        face,
        i - nbr_size,
        j + k,
        same_face && i - size >= 0,
      ).parent(nbr_level),
    )
    raw.push(
      S2CellId::from_face_ij_same(
        face,
        i + size,
        j + k,
        same_face && i + size < LIMIT_IJ,
      ).parent(nbr_level),
    )
    if k >= size {
      break
    }
    k = k + nbr_size
  }
  raw.sort()
  let out : Array[S2CellId] = []
  for idx = 0; idx < raw.length(); idx = idx + 1 {
    let cur = raw[idx]
    if out.length() == 0 || out[out.length() - 1] != cur {
      out.push(cur)
    }
  }
  out
}
