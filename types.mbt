///|
/// MoonS2 — Pure-MoonBit clean-room implementation of Google S2 Geometry.
///
/// Shared public type definitions, error contract, and `S2Region` trait.
/// Locked in alignment with the Phase 0 Google S2 specification.

///|
/// Library semantic version.
pub fn version() -> String {
  "0.1.4"
}

///|
/// A 1D angle represented in radians.
#derive(Eq, Compare, Debug)
pub(all) struct S1Angle {
  radians : Double
}

///|
/// A chord angle between two unit-sphere points represented by its squared
/// Euclidean chord length (`length2` in `[0, 4]` for ordinary angles, `< 0`
/// for negative/empty, and `4` for straight/full).
#derive(Eq, Compare, Debug)
pub(all) struct S1ChordAngle {
  length2 : Double
}

///|
/// A closed interval `[lo, hi]` on the real line (empty when `lo > hi`).
#derive(Debug)
pub(all) struct R1Interval {
  lo : Double
  hi : Double
}

///|
/// A closed interval `[lo, hi]` on the unit circle `S^1` in `[-pi, +pi]`.
/// Wraps across the antimeridian `+/-pi` when `lo > hi`, with canonical full
/// `[-pi, +pi]` and empty `[+pi, -pi]`.
#derive(Eq, Debug)
pub(all) struct S1Interval {
  lo : Double
  hi : Double
}

///|
/// A 3D point on (or direction vector in) `R^3`; geometric operations treat
/// normalized instances as points on the unit sphere `S^2`.
#valtype
#derive(Eq, Debug)
pub(all) struct S2Point {
  x : Double
  y : Double
  z : Double
}

///|
/// A point on the unit sphere expressed in latitude/longitude angles.
#derive(Eq, Debug)
pub(all) struct S2LatLng {
  lat : S1Angle
  lng : S1Angle
}

///|
/// A 64-bit unsigned S2 Hilbert cell identifier:
/// 3-bit cube face (`0..5`) + up to 60-bit Hilbert curve position + sentinel LSB.
/// Uses canonical unsigned `UInt64` ordering and hashing.
#valtype
#derive(Eq, Compare, Debug)
pub(all) struct S2CellId {
  value : UInt64
}

///|
/// Reuse the scalar hash for map lookups without allocating a Hasher per cell.
pub impl Hash for S2CellId with fn hash(self) {
  self.value.hash()
}

///|
pub impl Hash for S2CellId with fn hash_combine(self, hasher) {
  Hash::hash_combine(self.value, hasher)
}

///|
/// Axis-aligned `(u, v)` rectangle on a single S2 cube face in `[-1, 1]^2`.
#derive(Eq, Debug)
pub(all) struct UVRect {
  u : R1Interval
  v : R1Interval
}

///|
/// Cube face index (`0..5`) with projected `(u, v)` coordinates.
#derive(Eq, Debug)
pub(all) struct FaceUV {
  face : Int32
  u : Double
  v : Double
}

///|
/// Cube face index (`0..5`), discrete leaf coordinates `(i, j)` in `[0, 2^30 - 1]`,
/// and Hilbert orientation bits (`0..3`).
#derive(Eq, Debug)
pub(all) struct FaceIJ {
  face : Int32
  i : Int32
  j : Int32
  orientation : Int32
}

///|
/// Cached geometric representation of a valid S2 cell for fast queries and
/// region covering (`face`, `level`, `orientation`, and `uv` bounds cached).
#derive(Eq, Debug)
pub(all) struct S2Cell {
  id : S2CellId
  face : Int32
  level : Int32
  orientation : Int32
  uv : UVRect
}

///|
/// A spherical cap defined by a unit-sphere `center` and chord-angle `radius`.
#derive(Eq, Debug)
pub(all) struct S2Cap {
  center : S2Point
  radius : S1ChordAngle
  // The squared chord alone loses the radius for subnormal squares.
  priv tiny_radians : Double
}

///|
/// A latitude-longitude rectangle on the sphere supporting antimeridian wrapping.
#derive(Eq, Debug)
pub(all) struct S2LatLngRect {
  lat : R1Interval
  lng : S1Interval
}

///|
/// Discriminator for empty, full, or vertex-defined spherical loops.
#derive(Eq, Debug)
pub(all) enum LoopKind {
  EmptyLoop
  FullLoop
  VertexLoop
}

///|
/// A simple spherical loop bounded by geodesic edges, storing `origin_inside`
/// for pole-aware parity containment via `S2Point::origin()`.
#derive(Eq, Debug)
pub(all) struct S2Loop {
  kind : LoopKind
  vertices : Array[S2Point]
  origin_inside : Bool
}

///|
/// A loop together with its nesting depth (even = shell, odd = hole) and
/// optional enclosing parent loop index inside an `S2Polygon`.
#derive(Eq, Debug)
pub(all) struct NestedLoop {
  ring : S2Loop
  depth : Int32
  parent_index : Int32?
}

///|
/// A spherical polygon composed of hierarchically nested shells and holes.
#derive(Eq, Debug)
pub(all) struct S2Polygon {
  loops : Array[NestedLoop]
}

///|
/// A normalized, sorted, non-overlapping union of `S2CellId`s.
#derive(Eq, Debug)
pub(all) struct S2CellUnion {
  cells : Array[S2CellId]
}

///|
/// Configuration options for `S2RegionCoverer`.
#derive(Eq, Debug)
pub(all) struct CovererOptions {
  min_level : Int32
  max_level : Int32
  level_mod : Int32
  max_cells : Int32
}

///|
/// Default `S2RegionCoverer` options matching Google S2 defaults
/// (`min_level = 0`, `max_level = 30`, `level_mod = 1`, `max_cells = 8`).
pub fn CovererOptions::default(
  min_level~ : Int32 = 0,
  max_level~ : Int32 = 30,
  level_mod~ : Int32 = 1,
  max_cells~ : Int32 = 8,
) -> CovererOptions {
  { min_level, max_level, level_mod, max_cells, }
}

///|
pub impl Default for CovererOptions with fn default() -> CovererOptions {
  CovererOptions::default()
}

///|
/// Classification of two geodesic edges `(a, b)` and `(c, d)`.
#derive(Eq, Debug)
pub(all) enum CrossingResult {
  Disjoint
  SharedVertex
  ProperCrossing
}

///|
/// Typed error returned by checked MoonS2 constructors, parsers, and operations.
#derive(Eq, Debug)
pub(all) enum S2Error {
  InvalidCellId(UInt64)
  InvalidToken(String)
  InvalidFace(Int32)
  InvalidLevel(Int32)
  InvalidCoordinates
  NonFiniteValue
  ZeroVector
  NonUnitVector
  DuplicateVertex(Int32)
  AntipodalEdge(Int32)
  SelfIntersection(Int32, Int32)
  InvalidLoopNesting
  InvalidCovererOptions
  ResourceLimit
}

///|
/// Common spatial region interface implemented by S2 regions (`S2Cap`,
/// `S2LatLngRect`, `S2Cell`, `S2CellUnion`, `S2Loop`, `S2Polygon`) and consumed
/// by `S2RegionCoverer`.
pub(open) trait S2Region {
  fn contains_point(Self, S2Point) -> Bool
  fn contains_cell(Self, S2Cell) -> Bool
  fn may_intersect(Self, S2Cell) -> Bool
  fn get_cap_bound(Self) -> S2Cap
  fn get_rect_bound(Self) -> S2LatLngRect
  fn get_cell_union_bound(Self) -> Array[S2CellId]
}
