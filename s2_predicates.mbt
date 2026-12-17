///|
/// Exact robust spherical geometry predicates and measurements matching
/// Google S2 Geometry (`s2predicates`, `s2edge_crossings`, `s2measures`).
///
/// Uses a certified triage filter followed by exact dyadic-integer (`BigInt`)
/// 3x3 determinant evaluation and Google S2's 13-term Simulation of Simplicity
/// (SoS) cascade when the exact determinant is zero.

///|
/// Triage error threshold for unit-sphere `det(a, b, c)`: `3.6548 * DBL_EPSILON`.
let k_triage_error : Double = 3.6548 * DBL_EPSILON

///|
/// Squared norm threshold for fast `robust_cross_prod`:
/// `K = (32 * sqrt(3) * 2^-53) / (6 - (1 + 2 * sqrt(3)))`.
let k_robust_cross_prod_error_sq : Double = {
  let e = 0.5 * DBL_EPSILON
  let sqrt3 = 3.0.sqrt()
  let k = 32.0 * sqrt3 * e / (6.0 - (1.0 + 2.0 * sqrt3))
  k * k
}

// ============================================================================
// Exact Dyadic Rational Arithmetic (x = mant * 2^exp)
// ============================================================================

///|
priv struct Dyadic {
  mant : @bigint.BigInt
  exp : Int32
}

///|
let bigint_zero : @bigint.BigInt = @bigint.BigInt::from_int(0)

///|
fn dyadic_zero() -> Dyadic {
  { mant: bigint_zero, exp: 0, }
}

///|
/// Decomposes any finite IEEE-754 binary64 `Double` into its exact value
/// `mant * 2^exp` without rounding. Non-finite inputs return zero.
fn dyadic_from_double(x : Double) -> Dyadic {
  let bits = x.reinterpret_as_uint64()
  let sign = bits >> 63 != 0UL
  let raw_exp = ((bits >> 52) & 0x7ffUL).to_int()
  let frac = bits & 0x000fffffffffffffUL
  if raw_exp == 0x7ff || (raw_exp == 0 && frac == 0UL) {
    return dyadic_zero()
  }
  let (sig, base_exp) = if raw_exp == 0 {
    (frac, -1074)
  } else {
    (frac | 0x0010000000000000UL, raw_exp - 1075)
  }
  let tz = sig.ctz()
  let m_u64 = sig >> tz
  let m = @bigint.BigInt::from_uint64(m_u64)
  let signed_m = if sign { -m } else { m }
  { mant: signed_m, exp: base_exp + tz, }
}

///|
fn dyadic_mul(a : Dyadic, b : Dyadic) -> Dyadic {
  if a.mant.is_zero() || b.mant.is_zero() {
    dyadic_zero()
  } else {
    { mant: a.mant * b.mant, exp: a.exp + b.exp, }
  }
}

///|
fn dyadic_add(a : Dyadic, b : Dyadic) -> Dyadic {
  if a.mant.is_zero() {
    return b
  }
  if b.mant.is_zero() {
    return a
  }
  if a.exp == b.exp {
    { mant: a.mant + b.mant, exp: a.exp, }
  } else if a.exp > b.exp {
    { mant: (a.mant << (a.exp - b.exp)) + b.mant, exp: b.exp, }
  } else {
    { mant: a.mant + (b.mant << (b.exp - a.exp)), exp: a.exp, }
  }
}

///|
fn dyadic_sub(a : Dyadic, b : Dyadic) -> Dyadic {
  dyadic_add(a, { mant: -b.mant, exp: b.exp, })
}

///|
fn dyadic_sign(d : Dyadic) -> Int32 {
  let c = d.mant.compare_int(0)
  if c > 0 {
    1
  } else if c < 0 {
    -1
  } else {
    0
  }
}

///|
fn double_sign(x : Double) -> Int32 {
  if x > 0.0 {
    1
  } else if x < 0.0 {
    -1
  } else {
    0
  }
}

///|
/// Exact sign of `a * d - b * c`.
fn dyadic_2x2_det_sign(a : Double, b : Double, c : Double, d : Double) -> Int32 {
  let ad = dyadic_mul(dyadic_from_double(a), dyadic_from_double(d))
  let bc = dyadic_mul(dyadic_from_double(b), dyadic_from_double(c))
  dyadic_sign(dyadic_sub(ad, bc))
}

///|
fn dyadic_cross(a : S2Point, b : S2Point) -> (Dyadic, Dyadic, Dyadic) {
  let ax = dyadic_from_double(a.x)
  let ay = dyadic_from_double(a.y)
  let az = dyadic_from_double(a.z)
  let bx = dyadic_from_double(b.x)
  let by = dyadic_from_double(b.y)
  let bz = dyadic_from_double(b.z)
  let cx = dyadic_sub(dyadic_mul(ay, bz), dyadic_mul(az, by))
  let cy = dyadic_sub(dyadic_mul(az, bx), dyadic_mul(ax, bz))
  let cz = dyadic_sub(dyadic_mul(ax, by), dyadic_mul(ay, bx))
  (cx, cy, cz)
}

///|
fn dyadic_cross_dyadic(
  a : (Dyadic, Dyadic, Dyadic),
  b : (Dyadic, Dyadic, Dyadic),
) -> (Dyadic, Dyadic, Dyadic) {
  let cx = dyadic_sub(dyadic_mul(a.1, b.2), dyadic_mul(a.2, b.1))
  let cy = dyadic_sub(dyadic_mul(a.2, b.0), dyadic_mul(a.0, b.2))
  let cz = dyadic_sub(dyadic_mul(a.0, b.1), dyadic_mul(a.1, b.0))
  (cx, cy, cz)
}

///|
/// Exact 3x3 determinant `dot(a, cross(b, c))` == `dot(cross(a, b), c)`.
fn dyadic_3x3_det(a : S2Point, b : S2Point, c : S2Point) -> Dyadic {
  dyadic_dot_point(dyadic_cross(b, c), a)
}

///|
fn dyadic_dot_point(v : (Dyadic, Dyadic, Dyadic), a : S2Point) -> Dyadic {
  let tx = dyadic_mul(dyadic_from_double(a.x), v.0)
  let ty = dyadic_mul(dyadic_from_double(a.y), v.1)
  let tz = dyadic_mul(dyadic_from_double(a.z), v.2)
  dyadic_add(dyadic_add(tx, ty), tz)
}

///|
fn dyadic_to_scaled_double(d : Dyadic, max_msb : Int32) -> Double {
  if d.mant.is_zero() {
    return 0.0
  }
  let neg = d.mant.compare_int(0) < 0
  let abs_m = d.mant.abs()
  let bl = abs_m.bit_length()
  let shift = d.exp - max_msb
  if bl + shift < -1075 {
    return 0.0
  }
  let mag = if bl > 60 {
    let drop = bl - 60
    let hi = abs_m >> drop
    @math.scalbn(hi.to_double(), shift + drop)
  } else {
    @math.scalbn(abs_m.to_double(), shift)
  }
  if neg {
    -mag
  } else {
    mag
  }
}

///|
/// Exponent of the largest component, or zero for an all-zero vector.
fn dyadic_vec_scale(v : (Dyadic, Dyadic, Dyadic)) -> Int32 {
  let mut has_msb = false
  let mut max_msb = 0
  if !v.0.mant.is_zero() {
    max_msb = v.0.mant.abs().bit_length() + v.0.exp
    has_msb = true
  }
  if !v.1.mant.is_zero() {
    let m1 = v.1.mant.abs().bit_length() + v.1.exp
    if !has_msb || m1 > max_msb {
      max_msb = m1
      has_msb = true
    }
  }
  if !v.2.mant.is_zero() {
    let m2 = v.2.mant.abs().bit_length() + v.2.exp
    if !has_msb || m2 > max_msb {
      max_msb = m2
    }
  }
  max_msb
}

///|
/// Rescale a nonzero vector to put its largest magnitude in [0.5, 1].
fn dyadic_vec_to_s2point(v : (Dyadic, Dyadic, Dyadic)) -> S2Point {
  let max_msb = dyadic_vec_scale(v)
  {
    x: dyadic_to_scaled_double(v.0, max_msb),
    y: dyadic_to_scaled_double(v.1, max_msb),
    z: dyadic_to_scaled_double(v.2, max_msb),
  }
}

// ============================================================================
// Orientation Predicate: sign / triage_sign / expensive_sign / sos_sign
// ============================================================================

///|
/// Fast floating-point triage orientation test for unit-sphere points.
/// Returns `+1` (CCW), `-1` (CW), or `0` (indeterminate — call `expensive_sign`).
pub fn triage_sign(a : S2Point, b : S2Point, c : S2Point) -> Int32 {
  let det = a.cross(b).dot(c)
  if det > k_triage_error {
    1
  } else if det < -k_triage_error {
    -1
  } else {
    0
  }
}

///|
/// Google S2's exact 13-term Simulation of Simplicity (SoS) symbolic
/// perturbation tie-breaker. Must be invoked ONLY when the exact 3x3
/// determinant of three distinct points `(a, b, c)` is zero.
fn sos_sign(a : S2Point, b : S2Point, c : S2Point) -> Int32 {
  let mut p0 = a
  let mut p1 = b
  let mut p2 = c
  let mut parity = 1
  if p1.lex_compare(p0) < 0 {
    let tmp = p0
    p0 = p1
    p1 = tmp
    parity = -parity
  }
  if p2.lex_compare(p1) < 0 {
    let tmp = p1
    p1 = p2
    p2 = tmp
    parity = -parity
    if p1.lex_compare(p0) < 0 {
      let tmp2 = p0
      p0 = p1
      p1 = tmp2
      parity = -parity
    }
  }
  // Exact 13-term cascade on sorted p0 < p1 < p2:
  // 1. (p1 x p2).z = p1.x*p2.y - p1.y*p2.x
  let s1 = dyadic_2x2_det_sign(p1.x, p1.y, p2.x, p2.y)
  if s1 != 0 {
    return parity * s1
  }
  // 2. (p1 x p2).y = p1.z*p2.x - p1.x*p2.z
  let s2 = dyadic_2x2_det_sign(p1.z, p1.x, p2.z, p2.x)
  if s2 != 0 {
    return parity * s2
  }
  // 3. (p1 x p2).x = p1.y*p2.z - p1.z*p2.y
  let s3 = dyadic_2x2_det_sign(p1.y, p1.z, p2.y, p2.z)
  if s3 != 0 {
    return parity * s3
  }
  // 4. p2.x*p0.y - p2.y*p0.x
  let s4 = dyadic_2x2_det_sign(p2.x, p2.y, p0.x, p0.y)
  if s4 != 0 {
    return parity * s4
  }
  // 5. p2.x
  let s5 = double_sign(p2.x)
  if s5 != 0 {
    return parity * s5
  }
  // 6. -p2.y
  let s6 = -double_sign(p2.y)
  if s6 != 0 {
    return parity * s6
  }
  // 7. p2.z*p0.x - p2.x*p0.z
  let s7 = dyadic_2x2_det_sign(p2.z, p2.x, p0.z, p0.x)
  if s7 != 0 {
    return parity * s7
  }
  // 8. p2.z
  let s8 = double_sign(p2.z)
  if s8 != 0 {
    return parity * s8
  }
  // 9. p0.x*p1.y - p0.y*p1.x
  let s9 = dyadic_2x2_det_sign(p0.x, p0.y, p1.x, p1.y)
  if s9 != 0 {
    return parity * s9
  }
  // 10. -p1.x
  let s10 = -double_sign(p1.x)
  if s10 != 0 {
    return parity * s10
  }
  // 11. p1.y
  let s11 = double_sign(p1.y)
  if s11 != 0 {
    return parity * s11
  }
  // 12. p0.x
  let s12 = double_sign(p0.x)
  if s12 != 0 {
    return parity * s12
  }
  // 13. +1
  parity
}

///|
/// Exact orientation test using arbitrary-precision dyadic 3x3 determinant
/// followed by Simulation of Simplicity (SoS) if exact determinant is zero.
/// Returns `0` if any input is non-finite or any two input points are equal.
pub fn expensive_sign(a : S2Point, b : S2Point, c : S2Point) -> Int32 {
  if !a.is_finite() || !b.is_finite() || !c.is_finite() {
    return 0
  }
  if a == b || b == c || c == a {
    return 0
  }
  let exact = dyadic_sign(dyadic_3x3_det(a, b, c))
  if exact != 0 {
    exact
  } else {
    sos_sign(a, b, c)
  }
}

///|
/// Exact robust spherical orientation predicate `sign(a, b, c)`:
/// returns `+1` if `(a, b, c)` is CCW, `-1` if CW, and `0` iff two points are equal.
/// Guaranteed exact for all finite IEEE-754 inputs, never returning a wrong sign.
pub fn sign(a : S2Point, b : S2Point, c : S2Point) -> Int32 {
  if !a.is_finite() || !b.is_finite() || !c.is_finite() {
    return 0
  }
  if a == b || b == c || c == a {
    return 0
  }
  if a.norm2() <= 1.0001 && b.norm2() <= 1.0001 && c.norm2() <= 1.0001 {
    let t = triage_sign(a, b, c)
    if t != 0 {
      return t
    }
  }
  expensive_sign(a, b, c)
}

///|
/// Checked variant of `sign(a, b, c)` rejecting non-finite or zero vectors.
pub fn sign_checked(
  a : S2Point,
  b : S2Point,
  c : S2Point,
) -> Result[Int32, S2Error] {
  if !a.is_finite() || !b.is_finite() || !c.is_finite() {
    return Err(NonFiniteValue)
  }
  if (a.x == 0.0 && a.y == 0.0 && a.z == 0.0) ||
    (b.x == 0.0 && b.y == 0.0 && b.z == 0.0) ||
    (c.x == 0.0 && c.y == 0.0 && c.z == 0.0) {
    return Err(ZeroVector)
  }
  Ok(sign(a, b, c))
}

///|
/// Returns `true` if `a, b, c` appear in counterclockwise order around `o`
/// (with `a == b` and `b == c` returning `true`, and `a == c && b != a` returning `false`).
pub fn ordered_ccw(a : S2Point, b : S2Point, c : S2Point, o : S2Point) -> Bool {
  let mut sum = 0
  if sign(b, o, a) >= 0 {
    sum = sum + 1
  }
  if sign(c, o, b) >= 0 {
    sum = sum + 1
  }
  if sign(a, o, c) > 0 {
    sum = sum + 1
  }
  sum >= 2
}

// ============================================================================
// Robust Cross Product
// ============================================================================

///|
let k_min_normalizable : Double = @math.scalbn(1.0, -242)

///|
let k_max_normalizable : Double = @math.scalbn(1.0, 242)

///|
/// Rescales a non-zero vector so `norm2()` cannot underflow or overflow,
/// dividing directly by the largest component (avoiding `1/m` overflow).
fn ensure_normalizable(p : S2Point) -> S2Point {
  let m = Double::max(p.x.abs(), Double::max(p.y.abs(), p.z.abs()))
  if m == 0.0 {
    p
  } else if m < k_min_normalizable || m > k_max_normalizable {
    { x: p.x / m, y: p.y / m, z: p.z / m, }
  } else {
    p
  }
}

///|
/// Computes a numerically accurate vector in the direction of `a × b`
/// matching Google S2 `S2::RobustCrossProd` (requires finite inputs `a`, `b`):
/// - fast path `(a - b) × (a + b) = 2*(a × b)` when norm2 exceeds certified bound
/// - exact dyadic cross product fallback rescaled by an exact power of 2
/// - `a.ortho()` when `a == b`, and normalizable SoS-consistent symbolic normal when antipodal/collinear.
pub fn robust_cross_prod(a : S2Point, b : S2Point) -> S2Point {
  if !a.is_finite() || !b.is_finite() {
    return { x: 0.0, y: 0.0, z: 0.0, }
  }
  if a == b {
    return a.ortho()
  }
  let r = a.sub(b).cross(a.add(b))
  if a.norm2() <= 1.0001 &&
    b.norm2() <= 1.0001 &&
    r.norm2() >= k_robust_cross_prod_error_sq {
    return r
  }
  let exact = dyadic_cross(a, b)
  if !exact.0.mant.is_zero() ||
    !exact.1.mant.is_zero() ||
    !exact.2.mant.is_zero() {
    return dyadic_vec_to_s2point(exact)
  }
  // Distinct proportional/antipodal points: normalizable symbolic cross product consistent with SoS.
  let (hi, parity) = if a.lex_compare(b) < 0 { (b, 1.0) } else { (a, -1.0) }
  let sym : S2Point = if hi.x != 0.0 || hi.y != 0.0 {
    { x: -hi.y, y: hi.x, z: 0.0, }
  } else if hi.z != 0.0 {
    { x: hi.z, y: 0.0, z: 0.0, }
  } else {
    { x: 0.0, y: 0.0, z: 1.0, }
  }
  ensure_normalizable(sym).mul(parity)
}

// ============================================================================
// Edge Crossings & Intersections
// ============================================================================

///|
/// Tests whether geodesic edges `(a, b)` and `(c, d)` cross:
/// - `+1`: proper interior crossing
/// - `0`: shared endpoint
/// - `-1`: disjoint (or degenerate edge with no shared endpoint)
pub fn crossing_sign(
  a : S2Point,
  b : S2Point,
  c : S2Point,
  d : S2Point,
) -> Int32 {
  if a == c || a == d || b == c || b == d {
    return 0
  }
  if a == b || c == d {
    return -1
  }
  let s = -sign(a, b, c)
  if s == 0 {
    return -1
  }
  if sign(a, b, d) == s && -sign(c, d, b) == s && sign(c, d, a) == s {
    1
  } else {
    -1
  }
}

///|
/// Typed classification wrapper around `crossing_sign`.
pub fn classify_crossing(
  a : S2Point,
  b : S2Point,
  c : S2Point,
  d : S2Point,
) -> CrossingResult {
  let cs = crossing_sign(a, b, c, d)
  if cs > 0 {
    ProperCrossing
  } else if cs == 0 {
    SharedVertex
  } else {
    Disjoint
  }
}

///|
/// Returns `true` if the angle `ABC` (with interior to the left of `A->B` and `B->C`)
/// contains its vertex `B` under Google S2's consistent `RefDir(B) = B.ortho()` convention.
pub fn angle_contains_vertex(a : S2Point, b : S2Point, c : S2Point) -> Bool {
  !ordered_ccw(b.ortho(), c, a, b)
}

///|
/// Resolves shared-vertex edge crossings consistently with `angle_contains_vertex`
/// using `RefDir(v) = v.ortho()` per Google S2 `S2::VertexCrossing`.
pub fn vertex_crossing(
  a : S2Point,
  b : S2Point,
  c : S2Point,
  d : S2Point,
) -> Bool {
  if a == b || c == d {
    return false
  }
  if a == c {
    return b == d || ordered_ccw(a.ortho(), d, b, a)
  }
  if b == d {
    return ordered_ccw(b.ortho(), c, a, b)
  }
  if a == d {
    return b == c || ordered_ccw(a.ortho(), c, b, a)
  }
  if b == c {
    return ordered_ccw(b.ortho(), d, a, b)
  }
  false
}

///|
/// Returns `true` if edges `(a, b)` and `(c, d)` cross either strictly in their
/// interiors (`crossing_sign > 0`) or consistently at a shared vertex.
pub fn edge_or_vertex_crossing(
  a : S2Point,
  b : S2Point,
  c : S2Point,
  d : S2Point,
) -> Bool {
  let cs = crossing_sign(a, b, c, d)
  cs > 0 || (cs == 0 && vertex_crossing(a, b, c, d))
}

///|
/// Computes the unit-sphere intersection point of two properly crossing edges
/// `(a0, a1)` and `(b0, b1)` (precondition: `crossing_sign(a0, a1, b0, b1) > 0`),
/// using exact dyadic cross products `X = (a0 × a1) × (b0 × b1)` with collinear
/// SoS endpoint fallback.
pub fn get_intersection(
  a0 : S2Point,
  a1 : S2Point,
  b0 : S2Point,
  b1 : S2Point,
) -> S2Point {
  let ca = dyadic_cross(a0, a1)
  let cb = dyadic_cross(b0, b1)
  let x = dyadic_cross_dyadic(ca, cb)
  if !x.0.mant.is_zero() || !x.1.mant.is_zero() || !x.2.mant.is_zero() {
    let dir = dyadic_vec_to_s2point(x).normalize()
    if sign(a0, a1, b1) < 0 {
      dir.neg()
    } else {
      dir
    }
  } else {
    // Collinear SoS crossing: choose lexicographically smallest endpoint lying on both edges.
    let na = robust_cross_prod(a0, a1)
    let nb = robust_cross_prod(b0, b1)
    let mut best : S2Point? = None
    let candidates = [
      (a0, ordered_ccw(b0, a0, b1, nb)),
      (a1, ordered_ccw(b0, a1, b1, nb)),
      (b0, ordered_ccw(a0, b0, a1, na)),
      (b1, ordered_ccw(a0, b1, a1, na)),
    ]
    for idx = 0; idx < candidates.length(); idx = idx + 1 {
      let (pt, ok) = candidates[idx]
      if ok {
        match best {
          None => best = Some(pt)
          Some(cur) => if pt.lex_compare(cur) < 0 { best = Some(pt) }
        }
      }
    }
    match best {
      Some(p) => p
      None => a0
    }
  }
}

// ============================================================================
// Spherical Triangle Area & Turn Angle
// ============================================================================

///|
fn stable_angle(u : S2Point, v : S2Point) -> Double {
  2.0 * @math.atan2(u.sub(v).norm(), u.add(v).norm())
}

///|
/// Computes the unsigned spherical area in steradians of triangle `(a, b, c)`
/// on the unit sphere using Google S2's hybrid L'Huilier + Girard skinny-triangle
/// formula (`s2measures.cc`).
pub fn area(a : S2Point, b : S2Point, c : S2Point) -> Double {
  let sa = stable_angle(b, c)
  let sb = stable_angle(c, a)
  let sc = stable_angle(a, b)
  let s = 0.5 * (sa + sb + sc)
  if s >= 3.0e-4 {
    let s2 = s * s
    let dmin = s - Double::max(sa, Double::max(sb, sc))
    if dmin < 1.0e-2 * s * s2 * s2 {
      let ab = robust_cross_prod(a, b)
      let bc = robust_cross_prod(b, c)
      let ac = robust_cross_prod(a, c)
      let girard = Double::max(0.0, ab.angle(ac) - ab.angle(bc) + bc.angle(ac))
      if dmin < s * (0.1 * (girard + 5.0e-15)) {
        return girard
      }
    }
  }
  let prod = @math.tan(0.5 * s) *
    @math.tan(0.5 * (s - sa)) *
    @math.tan(0.5 * (s - sb)) *
    @math.tan(0.5 * (s - sc))
  4.0 * @math.atan(Double::max(0.0, prod).sqrt())
}

///|
/// Computes the signed spherical area of triangle `(a, b, c)`: positive if CCW,
/// negative if CW, `0.0` if degenerate.
pub fn signed_area(a : S2Point, b : S2Point, c : S2Point) -> Double {
  sign(a, b, c).to_double() * area(a, b, c)
}

///|
/// Returns the exterior turning angle at vertex `b` from edge `a->b` to `b->c`
/// in `[-pi, +pi]` (positive for CCW left turn, negative for CW right turn).
pub fn turn_angle(a : S2Point, b : S2Point, c : S2Point) -> Double {
  let angle = robust_cross_prod(b, a).angle(robust_cross_prod(c, b))
  if sign(a, b, c) > 0 {
    angle
  } else {
    -angle
  }
}
