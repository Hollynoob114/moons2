///|
/// Bound the pair scan, split graph and loop validation independently.
/// Count vertices before splitting, excluding repeated closing positions.
const INTERSECTION_INPUT_LIMIT : Int32 = 512

///|
const INTERSECTION_SPLIT_LIMIT : Int32 = 4096

///|
const INTERSECTION_OUTPUT_LIMIT : Int32 = 1024

///|
priv struct OverlayArc {
  start : S2Point
  end : S2Point
  normal : S2Point
  cuts : Array[(Double, S2Point)]
}

///|
priv struct OverlayPiece {
  start : S2Point
  end : S2Point
  from_a : Bool
  mut shared : Bool
  mut opposite : Bool
}

///|
/// Orient each arc so that the polygon interior is on its left, including
/// holes. The two operands retain separate lists until after subdivision.
fn overlay_arcs(polygon : S2Polygon) -> Array[OverlayArc] {
  let edges : Array[OverlayArc] = []
  for loop_entry in polygon.loops {
    let ring = loop_entry.ring
    for i = 0; i < ring.num_vertices(); i = i + 1 {
      let (a, b) = if (loop_entry.depth & 1) == 0 {
        (ring.vertex(i), ring.vertex(i + 1))
      } else {
        (ring.vertex(i + 1), ring.vertex(i))
      }
      edges.push({
        start: a,
        end: b,
        normal: robust_cross_prod(a, b).normalize(),
        cuts: [],
      })
    }
  }
  edges
}

///|
fn OverlayArc::cut(self : OverlayArc, p : S2Point) -> Unit {
  if p != self.start && p != self.end {
    self.cuts.push((arc_length(self.start, p), p))
  }
}

///|
/// Copy the very same point to both arcs at a crossing. At a T junction
/// use the existing vertex. For collinear arcs insert *both* endpoints
/// of the overlap so that shared pieces have identical endpoint keys.
fn split_overlay(
  a : Array[OverlayArc],
  b : Array[OverlayArc],
) -> Result[Unit, S2Error] {
  let mut remaining = INTERSECTION_SPLIT_LIMIT
  for x in a {
    for y in b {
      let before = x.cuts.length() + y.cuts.length()
      let mut contact = false
      if arc_contact(y.start, x.start, x.end, x.normal) {
        x.cut(y.start)
        contact = true
      }
      if arc_contact(y.end, x.start, x.end, x.normal) {
        x.cut(y.end)
        contact = true
      }
      if arc_contact(x.start, y.start, y.end, y.normal) {
        y.cut(x.start)
        contact = true
      }
      if arc_contact(x.end, y.start, y.end, y.normal) {
        y.cut(x.end)
        contact = true
      }
      if !contact && crossing_sign(x.start, x.end, y.start, y.end) > 0 {
        let p = get_intersection(x.start, x.end, y.start, y.end)
        x.cut(p)
        y.cut(p)
      }
      remaining -= x.cuts.length() + y.cuts.length() - before
      if remaining < 0 {
        return Err(ResourceLimit)
      }
    }
  }
  Ok(())
}

///|
/// Once split, a short arc is determined by its unordered endpoints.
/// The directions disambiguate a genuine shared boundary from contact
/// between polygons on opposite sides of the arc.
fn overlay_pieces(
  a : Array[OverlayArc],
  b : Array[OverlayArc],
) -> Result[Array[OverlayPiece], S2Error] {
  let pieces : Map[
    ((UInt64, UInt64, UInt64), (UInt64, UInt64, UInt64)),
    OverlayPiece,
  ] = Map([])
  for side, edges in [a, b] {
    for edge in edges {
      let length = arc_length(edge.start, edge.end)
      edge.cuts.push((length, edge.end))
      edge.cuts.sort_by((u, v) => u.0.compare(v.0))
      let mut start = edge.start
      let mut distance = 0.0
      for pair in edge.cuts {
        let (offset, end) = pair
        if start == end {
          continue
        }
        if offset <= distance || offset > length {
          return Err(InvalidLoopNesting)
        }
        let key = undirected_edge_key(start, end)
        match pieces.get(key) {
          None =>
            pieces[key] = {
              start,
              end,
              from_a: side == 0,
              shared: false,
              opposite: false,
            }
          Some(p) => {
            if p.shared || p.from_a == (side == 0) {
              return Err(InvalidLoopNesting)
            }
            p.shared = true
            p.opposite = p.start != start
          }
        }
        start = end
        distance = offset
      }
    }
  }
  Ok(pieces.values().to_array())
}

///|
fn overlay_ring_order(a : S2Loop, b : S2Loop) -> Int32 {
  for i = 0; i < Int32::min(a.num_vertices(), b.num_vertices()); i = i + 1 {
    let cmp = a.vertex(i).lex_compare(b.vertex(i))
    if cmp != 0 {
      return cmp
    }
  }
  a.num_vertices().compare(b.num_vertices())
}

///|
/// Preserve orientation while choosing a unique first vertex.
fn overlay_ring_points(
  ring : S2Loop,
  reverse~ : Bool = false,
) -> Array[S2Point] {
  let n = ring.num_vertices()
  let mut first = 0
  for i = 1; i < n; i = i + 1 {
    if ring.vertex(i).lex_compare(ring.vertex(first)) < 0 {
      first = i
    }
  }
  Array::makei(n, i => ring.vertex(if reverse { first - i } else { first + i }))
}

///|
/// A graph of directed edges with balanced vertices can contain several
/// face cycles meeting at a vertex. Split repeated vertices into simple
/// cycles, then verify that each winding agrees with its nesting depth.
fn overlay_polygon(
  pieces : Array[OverlayPiece],
  a : S2Polygon,
  b : S2Polygon,
) -> Result[S2Polygon, S2Error] {
  let next : Map[(UInt64, UInt64, UInt64), Array[S2Point]] = Map([])
  let points : Map[(UInt64, UInt64, UInt64), S2Point] = Map([])
  let balance : Map[(UInt64, UInt64, UInt64), Int32] = Map([])
  let mut retained = 0
  for piece in pieces {
    let x = piece.start
    let y = piece.end
    if piece.shared {
      if piece.opposite {
        continue
      }
    } else {
      let other = if piece.from_a { b } else { a }
      let length = arc_length(x, y)
      let mid = point_along_arc(x, y, length * 0.5, length)
      if !other.contains_point(mid) {
        continue
      }
    }
    retained += 1
    if retained > INTERSECTION_OUTPUT_LIMIT {
      return Err(ResourceLimit)
    }
    let u = point_bit_key(x)
    let v = point_bit_key(y)
    next.get_or_init(u, () => []).push(y)
    points[u] = x
    balance[u] = balance.get_or_default(u, 0) + 1
    balance[v] = balance.get_or_default(v, 0) - 1
  }
  if retained == 0 {
    return Ok(S2Polygon::empty())
  }
  for value in balance.values() {
    if value != 0 {
      return Err(InvalidLoopNesting)
    }
  }
  let keys = next.keys().to_array()
  keys.sort()
  for children in next.values() {
    children.sort_by((x, y) => x.lex_compare(y))
  }
  let cycles = match
    trace_simple_cycles(next, points, keys, INTERSECTION_OUTPUT_LIMIT) {
    Err(e) => return Err(e)
    Ok(v) => v
  }
  let ordered : Array[S2Loop] = []
  let mut count = 0
  for ring in cycles {
    count += ring.num_vertices()
    let rotated = match S2Loop::from_points(overlay_ring_points(ring)) {
      Err(e) => return Err(e)
      Ok(v) => v
    }
    ordered.push(rotated)
  }
  if count != retained {
    return Err(InvalidLoopNesting)
  }
  ordered.sort_by(overlay_ring_order)
  let normalized : Array[S2Loop] = []
  let holes : Array[Bool] = []
  for ring in ordered {
    let hole = !ring.is_normalized()
    let small = if hole { ring.invert() } else { ring }
    if small.area() <= 0.0 {
      return Err(InvalidLoopNesting)
    }
    normalized.push(small)
    holes.push(hole)
  }
  let (nested, order) = match
    build_nested_hierarchy(
      normalized,
      MAX_POLYGON_LOOPS,
      INTERSECTION_OUTPUT_LIMIT,
    ) {
    Err(e) => return Err(e)
    Ok(result) => result
  }
  for i, entry in nested {
    if holes[order[i]] != ((entry.depth & 1) != 0) {
      return Err(InvalidLoopNesting)
    }
  }
  Ok({ loops: nested, })
}

///|
/// Reconstruct rings from coordinates to check publicly constructible
/// values before trusting loop depths or cached containment flags.
fn intersection_operand(polygon : S2Polygon) -> Result[S2Polygon, S2Error] {
  if polygon.num_loops() > MAX_POLYGON_LOOPS {
    return Err(ResourceLimit)
  }
  let mut remaining = INTERSECTION_INPUT_LIMIT
  for entry in polygon.loops {
    if entry.ring.num_vertices() > remaining {
      return Err(ResourceLimit)
    }
    remaining -= entry.ring.num_vertices()
  }
  let loops : Array[S2Loop] = []
  for entry in polygon.loops {
    let ring = match S2Loop::from_points(entry.ring.vertices) {
      Err(e) => return Err(e)
      Ok(v) => v
    }
    let area = ring.area()
    if area <= 0.0 ||
      area >= 2.0 * @math.PI - 16.0 * DBL_EPSILON ||
      ring.kind != entry.ring.kind ||
      ring.origin_inside != entry.ring.origin_inside {
      return Err(InvalidLoopNesting)
    }
    for i, p in ring.vertices {
      if p.add(ring.vertex(i + 1)).norm() <= 3.0 * DBL_EPSILON {
        return Err(AntipodalEdge(i))
      }
    }
    loops.push(ring)
  }
  let (nested, order) = match
    build_nested_hierarchy(loops, MAX_POLYGON_LOOPS, INTERSECTION_INPUT_LIMIT) {
    Err(e) => return Err(e)
    Ok(v) => v
  }
  for i, idx in order {
    let parent = nested[i].parent_index.map(p => order[p])
    if nested[i].depth != polygon.loops[idx].depth ||
      parent != polygon.loops[idx].parent_index {
      return Err(InvalidLoopNesting)
    }
  }
  Ok({ loops: nested, })
}

///|
fn intersect_regions(
  a : S2Polygon,
  b : S2Polygon,
) -> Result[S2Polygon, S2Error] {
  if a.is_empty() || b.is_empty() {
    return Ok(S2Polygon::empty())
  }
  let left = overlay_arcs(a)
  let right = overlay_arcs(b)
  match split_overlay(left, right) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  let pieces = match overlay_pieces(left, right) {
    Err(e) => return Err(e)
    Ok(v) => v
  }
  let result = match overlay_polygon(pieces, a, b) {
    Err(e) => return Err(e)
    Ok(v) => v
  }
  if !result.is_empty() {
    let area = result.area()
    let smaller = Double::min(a.area(), b.area())
    if !area.is_finite() || area <= 0.0 || area > smaller + 64.0 * DBL_EPSILON {
      return Err(InvalidLoopNesting)
    }
  }
  Ok(result)
}

///|
/// Area intersection of two small-side spherical polygons. Shared arcs
/// and vertices alone contribute no faces. Supports multiple shells and
/// holes. Full-sphere and hemisphere loops have no implicit complement.
pub fn S2Polygon::intersection(
  self : S2Polygon,
  other : S2Polygon,
) -> Result[S2Polygon, S2Error] {
  let a = match intersection_operand(self) {
    Err(e) => return Err(e)
    Ok(v) => v
  }
  let b = match intersection_operand(other) {
    Err(e) => return Err(e)
    Ok(v) => v
  }
  intersect_regions(a, b)
}
