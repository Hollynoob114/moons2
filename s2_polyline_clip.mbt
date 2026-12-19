///|
/// A connected positive-length part of a path. The endpoints of an open
/// component are its limits. Parameters refer to the original path.
#derive(Eq, Debug)
pub struct S2PolylineClip {
  points : Array[S2Point]
  t_start : Double
  t_end : Double
}

///|
/// The clipping work cap counts both boundary scans and point-in-polygon
/// scans. A highly oscillating input can be expensive even with few edges.
const CLIP_SCAN_LIMIT : Int32 = 1048576

///|
const CLIP_CUT_LIMIT : Int32 = 4096

///|
const CLIP_OUTPUT_LIMIT : Int32 = 8192

///|
priv struct ClipCut {
  offset : Double
  point : S2Point
  boundary : Bool
}

///|
/// Degree conversion rounds points on a common meridian independently.
/// Test plane incidence within eight unit-vector epsilons, then check the
/// *short* arc. A contact on the opposite arc must not produce a cut.
fn arc_contact(p : S2Point, a : S2Point, b : S2Point, normal : S2Point) -> Bool {
  if p == a || p == b {
    return true
  }
  normal.dot(p).abs() <= 8.0 * DBL_EPSILON && projection_inside(p, a, b, normal)
}

///|
fn path_cut(p : S2Point, a : S2Point, b : S2Point, length : Double) -> ClipCut {
  let offset = if p == a {
    0.0
  } else if p == b {
    length
  } else {
    Double::min(length, arc_length(a, p))
  }
  { offset, point: p, boundary: true, }
}

///|
/// All contacts (including both ends of a coincident subarc) and proper
/// crossings partition the edge into intervals with constant membership.
fn edge_cuts(
  a : S2Point,
  b : S2Point,
  length : Double,
  polygon : S2Polygon,
  remaining : Int32,
) -> Result[(Array[ClipCut], Array[(Double, Double)]), S2Error] {
  let normal = robust_cross_prod(a, b).normalize()
  let cuts : Array[ClipCut] = []
  let spans : Array[(Double, Double)] = []
  let mut start_on = false
  let mut end_on = false
  for loop_entry in polygon.loops {
    let ring = loop_entry.ring
    for i = 0; i < ring.num_vertices(); i = i + 1 {
      let c = ring.vertex(i)
      let d = ring.vertex(i + 1)
      let edge_normal = robust_cross_prod(c, d).normalize()
      let c_on = arc_contact(c, a, b, normal)
      let d_on = arc_contact(d, a, b, normal)
      let a_on = arc_contact(a, c, d, edge_normal)
      let b_on = arc_contact(b, c, d, edge_normal)
      start_on = start_on || a_on
      end_on = end_on || b_on
      if c_on || d_on || a_on || b_on {
        // Emit each boundary vertex once, as the start of its outgoing edge.
        let mut low = if a_on { 0.0 } else { length }
        let mut high = if b_on { length } else { 0.0 }
        if c_on {
          let cut = path_cut(c, a, b, length)
          if cut.offset > 0.0 && cut.offset < length {
            cuts.push(cut)
          }
          low = Double::min(low, cut.offset)
          high = Double::max(high, cut.offset)
        }
        if d_on {
          let cut = path_cut(d, a, b, length)
          low = Double::min(low, cut.offset)
          high = Double::max(high, cut.offset)
        }
        if high > low {
          spans.push((low, high))
        }
      } else if crossing_sign(a, b, c, d) > 0 {
        let cut = path_cut(get_intersection(a, b, c, d), a, b, length)
        if cut.offset == 0.0 {
          start_on = true
        } else if cut.offset == length {
          end_on = true
        } else {
          cuts.push(cut)
        }
      }
      if cuts.length() > remaining {
        return Err(ResourceLimit)
      }
    }
  }
  cuts.push({ offset: 0.0, point: a, boundary: start_on, })
  cuts.push({ offset: length, point: b, boundary: end_on, })
  cuts.sort_by((x, y) => x.offset.compare(y.offset))
  spans.sort()
  Ok((cuts, spans))
}

///|
priv struct ClipBuilder {
  clips : Array[S2PolylineClip]
  mut current : Array[S2Point]
  mut start : Double
  mut end : Double
  mut output : Int32
  mut repeated : Int32
}

///|
fn ClipBuilder::finish(self : ClipBuilder) -> Unit {
  if !self.current.is_empty() {
    self.clips.push({
      points: self.current,
      t_start: self.start,
      t_end: self.end,
    })
    self.current = []
  }
  self.repeated = 0
}

///|
/// Closed by default. With closed=false, remove shared boundary arcs
/// and separate components meeting only at an excluded boundary point.
/// Accepts validated S2Polygon values. Limits fail the whole operation.
pub fn S2Polyline::clip(
  self : S2Polyline,
  polygon : S2Polygon,
  closed~ : Bool = true,
) -> Result[Array[S2PolylineClip], S2Error] {
  if self.length_radians() == 0.0 || polygon.is_empty() {
    return Ok([])
  }
  let edges = S2Shape::polygon(polygon).num_edges()
  let mut scans = CLIP_SCAN_LIMIT
  let mut remaining = CLIP_CUT_LIMIT
  let builder : ClipBuilder = {
    clips: [],
    current: [],
    start: 0.0,
    end: 0.0,
    output: 0,
    repeated: 0,
  }
  for i = 0; i + 1 < self.points.length(); i = i + 1 {
    let a = self.points[i]
    let b = self.points[i + 1]
    let length = arc_length(a, b)
    if length == 0.0 {
      if !builder.current.is_empty() {
        builder.repeated += 1
      }
      continue
    }
    if scans < edges {
      return Err(ResourceLimit)
    }
    scans -= edges
    let (cuts, spans) = match edge_cuts(a, b, length, polygon, remaining) {
      Err(e) => return Err(e)
      Ok(result) => result
    }
    remaining -= cuts.length() - 2
    let mut span = 0
    for j = 1; j < cuts.length(); j = j + 1 {
      let left = cuts[j - 1]
      let right = cuts[j]
      if right.offset <= left.offset {
        continue
      }
      while span < spans.length() && spans[span].1 <= left.offset {
        span += 1
      }
      let on_edge = span < spans.length() &&
        spans[span].0 <= left.offset &&
        right.offset <= spans[span].1
      let keep = if on_edge {
        closed
      } else {
        if scans < edges {
          return Err(ResourceLimit)
        }
        scans -= edges
        let mid = point_along_arc(
          a,
          b,
          (left.offset + right.offset) * 0.5,
          length,
        )
        polygon.contains_point(mid)
      }
      if !keep || (!closed && left.boundary) {
        builder.finish()
      }
      if keep {
        let extra = if builder.current.is_empty() {
          2
        } else {
          1 + builder.repeated
        }
        if extra > CLIP_OUTPUT_LIMIT - builder.output {
          return Err(ResourceLimit)
        }
        builder.output += extra
        if builder.current.is_empty() {
          builder.start = self.fraction_at(i, left.offset / length)
          builder.current.push(left.point)
        } else {
          for k = 0; k < builder.repeated; k = k + 1 {
            builder.current.push(a)
          }
          builder.repeated = 0
        }
        builder.current.push(right.point)
        builder.end = self.fraction_at(i, right.offset / length)
      }
    }
  }
  builder.finish()
  Ok(builder.clips)
}
