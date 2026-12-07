///|
/// Google S2 Quadratic Cube-Face Projection, 6-Face Orthonormal Frames,
/// and Official Quadratic Cell Metrics (`s2coords` + `s2metrics`).

///|
/// Maximum S2 cell subdivision level (`30`).
pub const MAX_CELL_LEVEL : Int32 = 30

///|
/// Discrete grid resolution along each cube face axis (`2^30 = 1073741824`).
pub const LIMIT_IJ : Int32 = 1073741824

///|
/// Maximum `(si, ti)` coordinate (`2^31 = 2147483648`).
pub const MAX_SI_TI : UInt32 = 2147483648U

///|
/// Exact scaling `2^-30` for `ij_to_st_min`.
let inv_limit_ij : Double = 1.0 / 1073741824.0

///|
/// Exact scaling `2^-31` for `si_ti_to_st`.
let inv_max_si_ti : Double = 1.0 / 2147483648.0

// ============================================================================
// Quadratic Projection & Discrete Coordinates
// ============================================================================

///|
/// Converts face `(s, t)` coordinate in `[0, 1]` to cube `(u, v)` in `[-1, 1]`
/// using the exact Google S2 quadratic projection evaluation order.
pub fn st_to_uv(s : Double) -> Double {
  if s >= 0.5 {
    1.0 / 3.0 * (4.0 * s * s - 1.0)
  } else {
    1.0 / 3.0 * (1.0 - 4.0 * (1.0 - s) * (1.0 - s))
  }
}

///|
/// Converts cube `(u, v)` coordinate in `[-1, 1]` to face `(s, t)` in `[0, 1]`
/// using the exact Google S2 quadratic inverse projection evaluation order.
pub fn uv_to_st(u : Double) -> Double {
  if u >= 0.0 {
    0.5 * (1.0 + 3.0 * u).sqrt()
  } else {
    1.0 - 0.5 * (1.0 - 3.0 * u).sqrt()
  }
}

///|
/// Converts a discrete `(si, ti)` coordinate in `[0, 2^31]` to `(s, t)` in `[0, 1]`.
pub fn si_ti_to_st(si : UInt32) -> Double {
  si.to_double() * inv_max_si_ti
}

///|
/// Converts `(s, t)` in `[0, 1]` to the nearest `(si, ti)` in `[0, 2^31]`.
pub fn st_to_si_ti(s : Double) -> UInt32 {
  let v = @math.floor(2147483648.0 * s + 0.5)
  if v <= 0.0 {
    0U
  } else if v >= 2147483648.0 {
    MAX_SI_TI
  } else {
    v.to_uint()
  }
}

///|
/// Converts `(s, t)` in `[0, 1]` to leaf index `(i, j)` in `[0, 2^30 - 1]`.
pub fn st_to_ij(s : Double) -> Int32 {
  let v = @math.floor(1073741824.0 * s)
  if v <= 0.0 {
    0
  } else if v >= 1073741823.0 {
    LIMIT_IJ - 1
  } else {
    v.to_int()
  }
}

///|
/// Converts discrete leaf coordinate `i` in `[0, 2^30]` to the lower bound `s`.
pub fn ij_to_st_min(i : Int32) -> Double {
  i.to_double() * inv_limit_ij
}

// ============================================================================
// 6-Face Orthonormal Frames
// ============================================================================

///|
/// Maps `(face, u, v)` on the unit cube to an unnormalized 3D vector in `R^3`.
pub fn face_uv_to_xyz(face : Int32, u : Double, v : Double) -> S2Point {
  match face {
    0 => { x: 1.0, y: u, z: v, }
    1 => { x: -u, y: 1.0, z: v, }
    2 => { x: -u, y: -v, z: 1.0, }
    3 => { x: -1.0, y: -v, z: -u, }
    4 => { x: v, y: -1.0, z: -u, }
    _ => { x: v, y: u, z: -1.0, }
  }
}

///|
/// Projects a point `p` known to lie in the positive half-space of `face`
/// onto `(u, v)`.
pub fn valid_face_xyz_to_uv(face : Int32, p : S2Point) -> (Double, Double) {
  match face {
    0 => (p.y / p.x, p.z / p.x)
    1 => (-p.x / p.y, p.z / p.y)
    2 => (-p.x / p.z, -p.y / p.z)
    3 => (p.z / p.x, p.y / p.x)
    4 => (p.z / p.y, -p.x / p.y)
    _ => (-p.y / p.z, -p.x / p.z)
  }
}

///|
/// Returns the dominant cube face (`0..5`) containing point `p`.
pub fn get_face(p : S2Point) -> Int32 {
  let axis = p.largest_abs_component()
  if p.component(axis) < 0.0 {
    axis + 3
  } else {
    axis
  }
}

///|
/// Projects a 3D point `p` onto its dominant cube face and returns `FaceUV`.
pub fn xyz_to_face_uv(p : S2Point) -> FaceUV {
  let face = get_face(p)
  let (u, v) = valid_face_xyz_to_uv(face, p)
  { face, u, v, }
}

///|
/// Projects `p` onto the given `face` if `p` lies in the open positive
/// half-space of that face; otherwise returns `None`.
pub fn face_xyz_to_uv(face : Int32, p : S2Point) -> (Double, Double)? {
  if face < 3 {
    if p.component(face) <= 0.0 {
      return None
    }
  } else if p.component(face - 3) >= 0.0 {
    return None
  }
  Some(valid_face_xyz_to_uv(face, p))
}

///|
/// Transforms `p` from world `(x, y, z)` coordinates into the right-handed
/// orthonormal `(u, v, w)` basis of `face` (`p = u*U + v*V + w*W`).
pub fn face_xyz_to_uvw(face : Int32, p : S2Point) -> S2Point {
  match face {
    0 => { x: p.y, y: p.z, z: p.x, }
    1 => { x: -p.x, y: p.z, z: p.y, }
    2 => { x: -p.x, y: -p.y, z: p.z, }
    3 => { x: -p.z, y: -p.y, z: -p.x, }
    4 => { x: -p.z, y: p.x, z: -p.y, }
    _ => { x: p.y, y: p.x, z: -p.z, }
  }
}

///|
/// Returns the right-handed normal to the plane of constant `u` on `face`,
/// pointing in the `-u` direction (`u * W - U`), matching Google S2 `S2::GetUNorm`.
pub fn get_u_norm(face : Int32, u : Double) -> S2Point {
  match face {
    0 => { x: u, y: -1.0, z: 0.0, }
    1 => { x: 1.0, y: u, z: 0.0, }
    2 => { x: 1.0, y: 0.0, z: u, }
    3 => { x: -u, y: 0.0, z: 1.0, }
    4 => { x: 0.0, y: -u, z: 1.0, }
    _ => { x: 0.0, y: -1.0, z: -u, }
  }
}

///|
/// Returns the right-handed normal to the plane of constant `v` on `face`,
/// pointing in the `+v` direction (`V - v * W`).
pub fn get_v_norm(face : Int32, v : Double) -> S2Point {
  match face {
    0 => { x: -v, y: 0.0, z: 1.0, }
    1 => { x: 0.0, y: -v, z: 1.0, }
    2 => { x: 0.0, y: -1.0, z: -v, }
    3 => { x: v, y: -1.0, z: 0.0, }
    4 => { x: 1.0, y: v, z: 0.0, }
    _ => { x: 1.0, y: 0.0, z: v, }
  }
}

///|
/// Returns the unit `+u` axis vector `U` of `face`.
pub fn get_u_axis(face : Int32) -> S2Point {
  match face {
    0 => { x: 0.0, y: 1.0, z: 0.0, }
    1 => { x: -1.0, y: 0.0, z: 0.0, }
    2 => { x: -1.0, y: 0.0, z: 0.0, }
    3 => { x: 0.0, y: 0.0, z: -1.0, }
    4 => { x: 0.0, y: 0.0, z: -1.0, }
    _ => { x: 0.0, y: 1.0, z: 0.0, }
  }
}

///|
/// Returns the unit `+v` axis vector `V` of `face`.
pub fn get_v_axis(face : Int32) -> S2Point {
  match face {
    0 => { x: 0.0, y: 0.0, z: 1.0, }
    1 => { x: 0.0, y: 0.0, z: 1.0, }
    2 => { x: 0.0, y: -1.0, z: 0.0, }
    3 => { x: 0.0, y: -1.0, z: 0.0, }
    4 => { x: 1.0, y: 0.0, z: 0.0, }
    _ => { x: 1.0, y: 0.0, z: 0.0, }
  }
}

///|
/// Returns the outward unit normal `W = U × V` of `face`.
pub fn get_norm(face : Int32) -> S2Point {
  match face {
    0 => { x: 1.0, y: 0.0, z: 0.0, }
    1 => { x: 0.0, y: 1.0, z: 0.0, }
    2 => { x: 0.0, y: 0.0, z: 1.0, }
    3 => { x: -1.0, y: 0.0, z: 0.0, }
    4 => { x: 0.0, y: -1.0, z: 0.0, }
    _ => { x: 0.0, y: 0.0, z: -1.0, }
  }
}

// ============================================================================
// Official Google S2 Quadratic Projection Cell Metrics
// ============================================================================

///|
let min_area_deriv : Double = 8.0 * m_sqrt2 / 9.0

///|
let avg_area_deriv : Double = 4.0 * @math.PI / 6.0

///|
const MAX_AREA_DERIV : Double = 2.635799256963161491

///|
let min_width_deriv : Double = 2.0 * m_sqrt2 / 3.0

///|
const AVG_WIDTH_DERIV : Double = 1.434523672886099389

///|
const MAX_WIDTH_DERIV : Double = 1.704897179199218452

///|
let min_edge_deriv : Double = 2.0 * m_sqrt2 / 3.0

///|
const AVG_EDGE_DERIV : Double = 1.459213746386106062

///|
const MAX_EDGE_DERIV : Double = 1.704897179199218452

///|
let min_diag_deriv : Double = 8.0 * m_sqrt2 / 9.0

///|
const AVG_DIAG_DERIV : Double = 2.060422738998471683

///|
const MAX_DIAG_DERIV : Double = 2.438654594434021032

///|
let min_angle_span_deriv : Double = 4.0 / 3.0

///|
let avg_angle_span_deriv : Double = @math.PI / 2.0

///|
const MAX_ANGLE_SPAN_DERIV : Double = 1.704897179199218452

///|
/// Returns the IEEE-754 binary exponent `e` such that `x = m * 2^e` with
/// `0.5 <= m < 1.0` for positive finite `x` (matching C `frexp`).
fn frexp_exponent(x : Double) -> Int32 {
  let bits = x.reinterpret_as_uint64()
  let raw_exp = ((bits >> 52) & 0x7ffUL).to_int()
  if raw_exp != 0 {
    raw_exp - 1022
  } else {
    // Subnormal: scale up by 2^54 to normalize.
    let scaled = @math.scalbn(x, 54)
    let sbits = scaled.reinterpret_as_uint64()
    ((sbits >> 52) & 0x7ffUL).to_int() - 1022 - 54
  }
}

///|
fn metric_min_level(deriv : Double, dim : Int32, value : Double) -> Int32 {
  if value.is_pos_inf() {
    return 0
  }
  if !(value > 0.0) {
    return MAX_CELL_LEVEL
  }
  let exp = frexp_exponent(value / deriv)
  let level = -((exp - 1) >> (dim - 1))
  if level < 0 {
    0
  } else if level > MAX_CELL_LEVEL {
    MAX_CELL_LEVEL
  } else {
    level
  }
}

///|
fn metric_max_level(deriv : Double, dim : Int32, value : Double) -> Int32 {
  if value.is_pos_inf() {
    return 0
  }
  if !(value > 0.0) {
    return MAX_CELL_LEVEL
  }
  let exp = frexp_exponent(deriv / value)
  let level = (exp - 1) >> (dim - 1)
  if level < 0 {
    0
  } else if level > MAX_CELL_LEVEL {
    MAX_CELL_LEVEL
  } else {
    level
  }
}

///|
/// Average cell area in steradians at `level` (`(4*pi/6) * 4^-level`).
pub fn avg_area(level : Int32) -> Double {
  @math.scalbn(avg_area_deriv, -2 * level)
}

///|
/// Minimum cell area in steradians at `level` (`(8*sqrt(2)/9) * 4^-level`).
pub fn min_area(level : Int32) -> Double {
  @math.scalbn(min_area_deriv, -2 * level)
}

///|
/// Maximum cell area in steradians at `level`.
pub fn max_area(level : Int32) -> Double {
  @math.scalbn(MAX_AREA_DERIV, -2 * level)
}

///|
/// Average cell width in radians at `level`.
pub fn avg_width(level : Int32) -> Double {
  @math.scalbn(AVG_WIDTH_DERIV, -level)
}

///|
/// Minimum cell width in radians at `level`.
pub fn min_width(level : Int32) -> Double {
  @math.scalbn(min_width_deriv, -level)
}

///|
/// Maximum cell width in radians at `level`.
pub fn max_width(level : Int32) -> Double {
  @math.scalbn(MAX_WIDTH_DERIV, -level)
}

///|
/// Average cell edge length in radians at `level`.
pub fn avg_edge(level : Int32) -> Double {
  @math.scalbn(AVG_EDGE_DERIV, -level)
}

///|
/// Minimum cell edge length in radians at `level`.
pub fn min_edge(level : Int32) -> Double {
  @math.scalbn(min_edge_deriv, -level)
}

///|
/// Maximum cell edge length in radians at `level`.
pub fn max_edge(level : Int32) -> Double {
  @math.scalbn(MAX_EDGE_DERIV, -level)
}

///|
/// Average cell diagonal length in radians at `level`.
pub fn avg_diag(level : Int32) -> Double {
  @math.scalbn(AVG_DIAG_DERIV, -level)
}

///|
/// Minimum cell diagonal length in radians at `level`.
pub fn min_diag(level : Int32) -> Double {
  @math.scalbn(min_diag_deriv, -level)
}

///|
/// Maximum cell diagonal length in radians at `level`.
pub fn max_diag(level : Int32) -> Double {
  @math.scalbn(MAX_DIAG_DERIV, -level)
}

///|
/// Average cell angle span in radians at `level`.
pub fn avg_angle_span(level : Int32) -> Double {
  @math.scalbn(avg_angle_span_deriv, -level)
}

///|
/// Minimum cell angle span in radians at `level`.
pub fn min_angle_span(level : Int32) -> Double {
  @math.scalbn(min_angle_span_deriv, -level)
}

///|
/// Maximum cell angle span in radians at `level`.
pub fn max_angle_span(level : Int32) -> Double {
  @math.scalbn(MAX_ANGLE_SPAN_DERIV, -level)
}

///|
/// Maximum level `L` in `[0, 30]` such that `avg_edge(L) >= edge` (or `0` if none).
pub fn max_level_for_edge(edge : Double) -> Int32 {
  metric_max_level(AVG_EDGE_DERIV, 1, edge)
}

///|
/// Minimum level `L` in `[0, 30]` such that `avg_edge(L) <= edge` (or `30` if none).
pub fn min_level_for_edge(edge : Double) -> Int32 {
  metric_min_level(AVG_EDGE_DERIV, 1, edge)
}

///|
/// Level `L` in `[0, 30]` whose `avg_edge(L)` is closest to `edge` in log space.
pub fn closest_level_for_edge(edge : Double) -> Int32 {
  metric_min_level(AVG_EDGE_DERIV, 1, m_sqrt2 * edge)
}

///|
/// Maximum level `L` in `[0, 30]` such that `min_width(L) >= width` (used by S2RegionCoverer).
pub fn max_level_for_min_width(width : Double) -> Int32 {
  metric_max_level(min_width_deriv, 1, width)
}

///|
/// Maximum level `L` in `[0, 30]` such that `avg_area(L) >= area`.
pub fn max_level_for_area(area : Double) -> Int32 {
  metric_max_level(avg_area_deriv, 2, area)
}

///|
/// Minimum level `L` in `[0, 30]` such that `avg_area(L) <= area`.
pub fn min_level_for_area(area : Double) -> Int32 {
  metric_min_level(avg_area_deriv, 2, area)
}
