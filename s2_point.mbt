///|
/// 3D point / unit-sphere vector operations (`S2Point`) matching Google S2 Geometry.

///|
/// Constructs a raw `S2Point` without normalizing or validating components.
pub fn S2Point::from_raw(x : Double, y : Double, z : Double) -> S2Point {
  { x, y, z, }
}

///|
/// Smallest positive normal binary64 (`2^-1022`).
let min_normal_double : Double = @math.scalbn(1.0, -1022)

///|
/// Normalizes a finite non-zero 3D vector without overflow or subnormal norm2 loss,
/// using the exact Google S2 `1.0 / norm` scaling on the ordinary fast path.
fn normalize_finite(x : Double, y : Double, z : Double) -> S2Point {
  let n2 = x * x + y * y + z * z
  if n2.is_finite() && n2 >= min_normal_double {
    let inv = 1.0 / n2.sqrt()
    { x: x * inv, y: y * inv, z: z * inv, }
  } else {
    let scale = Double::max(x.abs(), Double::max(y.abs(), z.abs()))
    if scale == 0.0 {
      { x, y, z, }
    } else {
      let sx = x / scale
      let sy = y / scale
      let sz = z / scale
      let inv = 1.0 / (sx * sx + sy * sy + sz * sz).sqrt()
      { x: sx * inv, y: sy * inv, z: sz * inv, }
    }
  }
}

///|
/// Checked constructor validating finite coordinates and non-zero length,
/// returning a unit-length `S2Point` on `S^2`.
pub fn S2Point::new(
  x : Double,
  y : Double,
  z : Double,
) -> Result[S2Point, S2Error] {
  if !x.is_finite() || !y.is_finite() || !z.is_finite() {
    return Err(NonFiniteValue)
  }
  if x == 0.0 && y == 0.0 && z == 0.0 {
    return Err(ZeroVector)
  }
  Ok(normalize_finite(x, y, z))
}

///|
/// Canonical Google S2 reference origin (`S2::Origin()`), chosen to avoid
/// lying on any S2 cell boundary or common geodesic.
pub fn S2Point::origin() -> S2Point {
  {
    x: -0.0099994664350250197,
    y: 0.0025924542609324121,
    z: 0.99994664350250195,
  }
}

///|
/// Returns `true` if all three coordinates are finite.
pub fn S2Point::is_finite(self : S2Point) -> Bool {
  self.x.is_finite() && self.y.is_finite() && self.z.is_finite()
}

///|
/// Returns the squared Euclidean norm `x^2 + y^2 + z^2`.
pub fn S2Point::norm2(self : S2Point) -> Double {
  self.x * self.x + self.y * self.y + self.z * self.z
}

///|
/// Returns the Euclidean norm `sqrt(x^2 + y^2 + z^2)`.
pub fn S2Point::norm(self : S2Point) -> Double {
  let n2 = self.norm2()
  if n2 < 1.0e-300 {
    let m = Double::max(self.x.abs(), Double::max(self.y.abs(), self.z.abs()))
    if m > 0.0 {
      let x = self.x / m
      let y = self.y / m
      let z = self.z / m
      return m * (x * x + y * y + z * z).sqrt()
    }
  }
  n2.sqrt()
}

///|
/// Returns `true` if this vector has unit length within Google S2's tolerance
/// (`|norm2 - 1| <= 5 * DBL_EPSILON`).
pub fn S2Point::is_unit(self : S2Point) -> Bool {
  (self.norm2() - 1.0).abs() <= 5.0 * DBL_EPSILON
}

///|
/// Returns a unit vector in the direction of `self` (or `self` if zero or non-finite).
pub fn S2Point::normalize(self : S2Point) -> S2Point {
  if !self.is_finite() || (self.x == 0.0 && self.y == 0.0 && self.z == 0.0) {
    self
  } else {
    normalize_finite(self.x, self.y, self.z)
  }
}

///|
/// Returns the Euclidean dot product `self · other`.
pub fn S2Point::dot(self : S2Point, other : S2Point) -> Double {
  self.x * other.x + self.y * other.y + self.z * other.z
}

///|
/// Returns the 3D cross product `self × other`.
pub fn S2Point::cross(self : S2Point, other : S2Point) -> S2Point {
  {
    x: self.y * other.z - self.z * other.y,
    y: self.z * other.x - self.x * other.z,
    z: self.x * other.y - self.y * other.x,
  }
}

///|
/// Returns `self + other`.
pub fn S2Point::add(self : S2Point, other : S2Point) -> S2Point {
  { x: self.x + other.x, y: self.y + other.y, z: self.z + other.z, }
}

///|
/// Returns `self - other`.
pub fn S2Point::sub(self : S2Point, other : S2Point) -> S2Point {
  { x: self.x - other.x, y: self.y - other.y, z: self.z - other.z, }
}

///|
/// Returns `self * s`.
pub fn S2Point::mul(self : S2Point, s : Double) -> S2Point {
  { x: self.x * s, y: self.y * s, z: self.z * s, }
}

///|
/// Returns `-self`.
pub fn S2Point::neg(self : S2Point) -> S2Point {
  { x: -self.x, y: -self.y, z: -self.z, }
}

///|
/// Returns componentwise absolute values.
pub fn S2Point::abs(self : S2Point) -> S2Point {
  { x: self.x.abs(), y: self.y.abs(), z: self.z.abs(), }
}

///|
/// Returns coordinate by axis index (`0 -> x`, `1 -> y`, `2 -> z`).
pub fn S2Point::component(self : S2Point, axis : Int32) -> Double {
  match axis {
    0 => self.x
    1 => self.y
    _ => self.z
  }
}

///|
/// Returns the index (`0`, `1`, or `2`) of the largest absolute component,
/// breaking ties in favor of `z > y > x` matching Google S2.
pub fn S2Point::largest_abs_component(self : S2Point) -> Int32 {
  let ax = self.x.abs()
  let ay = self.y.abs()
  let az = self.z.abs()
  if ax > ay {
    if ax > az {
      0
    } else {
      2
    }
  } else if ay > az {
    1
  } else {
    2
  }
}

///|
/// Returns the angle in radians between two non-zero vectors in `[0, pi]`.
pub fn S2Point::angle(self : S2Point, other : S2Point) -> Double {
  @math.atan2(self.cross(other).norm(), self.dot(other))
}

///|
/// Returns the spherical angular distance between two points as an `S1Angle`.
pub fn S2Point::distance(self : S2Point, other : S2Point) -> S1Angle {
  S1Angle::from_radians(self.angle(other))
}

///|
/// Returns a deterministic unit vector orthogonal to `self`, matching Google S2
/// `S2::Ortho(a)` so Simulation-of-Simplicity and vertex-crossing reference
/// directions are bit-compatible.
pub fn S2Point::ortho(self : S2Point) -> S2Point {
  let k = (self.largest_abs_component() + 2) % 3
  let tx = if k == 0 { 1.0 } else { 0.012 }
  let ty = if k == 1 { 1.0 } else { 0.0053 }
  let tz = if k == 2 { 1.0 } else { 0.00457 }
  self.cross({ x: tx, y: ty, z: tz, }).normalize()
}

///|
/// Returns `true` if the angle between `self` and `other` is at most `max_error` radians.
pub fn S2Point::approx_equals(
  self : S2Point,
  other : S2Point,
  max_error~ : Double = 1.0e-15,
) -> Bool {
  self.angle(other) <= max_error
}

///|
/// Lexicographic ordering `(x, y, z)` returning `-1`, `0`, or `+1`.
pub fn S2Point::lex_compare(self : S2Point, other : S2Point) -> Int32 {
  if self.x < other.x {
    -1
  } else if self.x > other.x {
    1
  } else if self.y < other.y {
    -1
  } else if self.y > other.y {
    1
  } else if self.z < other.z {
    -1
  } else if self.z > other.z {
    1
  } else {
    0
  }
}

///|
pub impl Add for S2Point with fn add(self, other) {
  self.add(other)
}

///|
pub impl Sub for S2Point with fn sub(self, other) {
  self.sub(other)
}

///|
pub impl Neg for S2Point with fn neg(self) {
  self.neg()
}
