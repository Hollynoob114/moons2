///|
/// Statistics for one call. A fixed node is an occupied S2 cell. Adaptive
/// leaves hold blocks (one point or at most four consecutive arcs).
#derive(Eq, Debug)
pub struct S2ClosestEdgeStats {
  mode : String
  splits : Int32
  max_leaf_blocks : Int32
  nodes_visited : Int32
  edges_tested : Int32
  subtrees_pruned : Int32
}

///|
priv struct EdgeWork {
  mut nodes : Int32
  mut edges : Int32
  mut pruned : Int32
  trace : EdgeTrace?
}

///|
fn EdgeWork::new(trace~ : EdgeTrace? = None) -> EdgeWork {
  { nodes: 0, edges: 0, pruned: 0, trace, }
}

///|
fn EdgeWork::stats(
  self : EdgeWork,
  mode : String,
  splits : Int32,
  max_leaf_blocks : Int32,
) -> S2ClosestEdgeStats {
  {
    mode,
    splits,
    max_leaf_blocks,
    nodes_visited: self.nodes,
    edges_tested: self.edges,
    subtrees_pruned: self.pruned,
  }
}

///|
priv struct EdgeBox {
  low : S2Point
  high : S2Point
}

///|
fn EdgeBox::lower(self : EdgeBox, p : S2Point) -> Double {
  let dx = if p.x < self.low.x {
    self.low.x - p.x
  } else if p.x > self.high.x {
    p.x - self.high.x
  } else {
    0.0
  }
  let dy = if p.y < self.low.y {
    self.low.y - p.y
  } else if p.y > self.high.y {
    p.y - self.high.y
  } else {
    0.0
  }
  let dz = if p.z < self.low.z {
    self.low.z - p.z
  } else if p.z > self.high.z {
    p.z - self.high.z
  } else {
    0.0
  }
  dx * dx + dy * dy + dz * dz
}

///|
/// The farthest point of a minor arc from its chord has sagitta
/// 1 - sqrt(1 - chord²/4) <= chord²/4. Pad all coordinates, including
/// at face seams. Do not use endpoint-only boxes for curved segments.
fn arc_padding(a : S2Point, b : S2Point) -> Double {
  let x = a.x - b.x
  let y = a.y - b.y
  let z = a.z - b.z
  0.25 * (x * x + y * y + z * z) + 32.0 * DBL_EPSILON
}

///|
/// Intersect a single long arc's sagitta box with its great-circle
/// coordinate extrema. For a unit plane normal n, the projection of
/// axis i into the plane has length hypot(n[j], n[k]). Near antipodes
/// the plane direction is ill-conditioned, so widen or skip this bound.
fn long_arc_box(a : S2Point, b : S2Point, box : EdgeBox) -> EdgeBox {
  let n = a.sub(b).cross(a.add(b))
  let length = n.norm()
  if length < 1.0e-7 {
    return box
  }
  let pad = 128.0 * DBL_EPSILON / length
  let x = (n.y * n.y + n.z * n.z).sqrt() / length + pad
  let y = (n.x * n.x + n.z * n.z).sqrt() / length + pad
  let z = (n.x * n.x + n.y * n.y).sqrt() / length + pad
  {
    low: {
      x: Double::max(-x, box.low.x),
      y: Double::max(-y, box.low.y),
      z: Double::max(-z, box.low.z),
    },
    high: {
      x: Double::min(x, box.high.x),
      y: Double::min(y, box.high.y),
      z: Double::min(z, box.high.z),
    },
  }
}

///|
priv struct EdgeBlock {
  bounds : EdgeBox
  id : Int32
  // None denotes a point, stored directly in bounds.low.
  vertices : Array[S2Point]?
  start : Int32
  count : Int32
  edge_id : Int32
}

///|
priv struct EdgeNode {
  bounds : EdgeBox
  begin : Int32
  end : Int32
  children : (EdgeNode, EdgeNode)?
  splits : Int32
  peak : Int32
}

///|
/// Each block occurs once. A bulk build has at most one root. Updates
/// accumulate in a short linear tail and merge runs geometrically.
priv struct EdgeForest {
  blocks : Array[EdgeBlock]
  roots : Array[EdgeNode]
  mut points_only : Bool
  mut edge_count : Int32
  mut indexed : Int32
}

///|
fn EdgeForest::new() -> EdgeForest {
  { blocks: [], roots: [], points_only: true, edge_count: 0, indexed: 0, }
}

///|
fn EdgeForest::append_path(
  self : EdgeForest,
  id : Int32,
  v : Array[S2Point],
  n : Int32,
  offset : Int32,
) -> Unit {
  if n <= 0 {
    return
  }
  self.points_only = false
  self.edge_count += n
  let mut start = 0
  while start < n {
    // Accumulate the extrema and largest padding in registers. Materialize
    // one box per block instead of allocating intermediate arc and union boxes.
    let p = v[start]
    let mut lx = p.x
    let mut ly = p.y
    let mut lz = p.z
    let mut hx = p.x
    let mut hy = p.y
    let mut hz = p.z
    let mut pad = 0.0
    let mut end = start
    while end < n && end - start < 4 {
      let b = v[(end + 1) % v.length()]
      let extra = arc_padding(v[end], b)
      // Keep long edges on their own, without replicating them into children.
      if extra >= 0.005 && end != start {
        break
      }
      pad = Double::max(pad, extra)
      lx = Double::min(lx, b.x)
      ly = Double::min(ly, b.y)
      lz = Double::min(lz, b.z)
      hx = Double::max(hx, b.x)
      hy = Double::max(hy, b.y)
      hz = Double::max(hz, b.z)
      end += 1
      if extra >= 0.005 {
        break
      }
    }
    let box : EdgeBox = {
      low: { x: lx - pad, y: ly - pad, z: lz - pad, },
      high: { x: hx + pad, y: hy + pad, z: hz + pad, },
    }
    self.blocks.push({
      bounds: if pad >= 0.005 {
        long_arc_box(p, v[end % v.length()], box)
      } else {
        box
      },
      id,
      vertices: Some(v),
      start,
      count: end - start,
      edge_id: offset + start,
    })
    start = end
  }
}

///|
fn EdgeForest::append_shape(
  self : EdgeForest,
  id : Int32,
  shape : S2Shape,
) -> Unit {
  match shape {
    PointShape(p) => {
      self.edge_count += 1
      self.blocks.push({
        bounds: { low: p, high: p, },
        id,
        vertices: None,
        start: 0,
        count: 1,
        edge_id: 0,
      })
    }
    PolylineShape(v) => self.append_path(id, v, v.length() - 1, 0)
    PolygonShape(poly) => {
      let mut offset = 0
      for loop_info in poly.loops {
        let ring = loop_info.ring
        self.append_path(id, ring.vertices, ring.num_vertices(), offset)
        offset += ring.num_vertices()
      }
    }
  }
}

///|
fn EdgeBox::center_twice(self : EdgeBox, axis : Int32) -> Double {
  match axis {
    0 => self.low.x + self.high.x
    1 => self.low.y + self.high.y
    _ => self.low.z + self.high.z
  }
}

///|
/// Midpoint partition on the widest spread of block centers. Per-depth
/// work is linear even for adversarial order. Never retry a failed split.
fn EdgeForest::build(
  self : EdgeForest,
  begin : Int32,
  end : Int32,
  depth : Int32,
) -> EdgeNode {
  let items = self.blocks
  let first = items[begin].bounds
  let mut lx = first.low.x
  let mut ly = first.low.y
  let mut lz = first.low.z
  let mut hx = first.high.x
  let mut hy = first.high.y
  let mut hz = first.high.z
  let mut ax = lx + hx
  let mut ay = ly + hy
  let mut az = lz + hz
  let mut bx = ax
  let mut by = ay
  let mut bz = az
  for i = begin + 1; i < end; i = i + 1 {
    let b = items[i].bounds
    lx = Double::min(lx, b.low.x)
    ly = Double::min(ly, b.low.y)
    lz = Double::min(lz, b.low.z)
    hx = Double::max(hx, b.high.x)
    hy = Double::max(hy, b.high.y)
    hz = Double::max(hz, b.high.z)
    let x = b.low.x + b.high.x
    let y = b.low.y + b.high.y
    let z = b.low.z + b.high.z
    ax = Double::min(ax, x)
    ay = Double::min(ay, y)
    az = Double::min(az, z)
    bx = Double::max(bx, x)
    by = Double::max(by, y)
    bz = Double::max(bz, z)
  }
  let bounds : EdgeBox = {
    low: { x: lx, y: ly, z: lz, },
    high: { x: hx, y: hy, z: hz, },
  }
  let capacity = if self.points_only { 32 } else { 6 }
  if end - begin > capacity && depth < 32 {
    let (axis, low, high) = if bx - ax >= by - ay && bx - ax >= bz - az {
      (0, ax, bx)
    } else if by - ay >= bz - az {
      (1, ay, by)
    } else {
      (2, az, bz)
    }
    if high > low {
      let pivot = (low + high) * 0.5
      let mut mid = begin
      for i = begin; i < end; i = i + 1 {
        if items[i].bounds.center_twice(axis) < pivot {
          let tmp = items[mid]
          items[mid] = items[i]
          items[i] = tmp
          mid += 1
        }
      }
      if mid > begin && mid < end {
        let left = self.build(begin, mid, depth + 1)
        let right = self.build(mid, end, depth + 1)
        return {
          bounds,
          begin,
          end,
          children: Some((left, right)),
          splits: 1 + left.splits + right.splits,
          peak: Int32::max(left.peak, right.peak),
        }
      }
    }
  }
  // A collapsed point leaf can answer top-1 from its smallest ID.
  if bounds.low == bounds.high {
    for i = begin + 1; i < end; i = i + 1 {
      if items[i].id < items[begin].id {
        let tmp = items[begin]
        items[begin] = items[i]
        items[i] = tmp
      }
    }
  }
  { bounds, begin, end, children: None, splits: 0, peak: end - begin, }
}

///|
fn EdgeForest::small(self : EdgeForest) -> Bool {
  if self.points_only {
    self.edge_count <= 32
  } else {
    self.edge_count <= 16
  }
}

///|
fn EdgeForest::seal(self : EdgeForest, batch : Bool) -> Unit {
  let end = self.blocks.length()
  let tail = if self.points_only { 32 } else { 8 }
  if self.small() || (!batch && self.indexed > 0 && end - self.indexed < tail) {
    return
  }
  let mut begin = self.indexed
  while self.roots.last() is Some(last) {
    if last.end - last.begin > 2 * (end - begin) {
      break
    }
    begin = last.begin
    ignore(self.roots.pop())
  }
  self.roots.push(self.build(begin, end, 0))
  self.indexed = end
}
