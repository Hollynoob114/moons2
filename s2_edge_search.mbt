///|
/// Rounding slack only for exclusion. Use relative padding in the acute
/// point-only case. Allow also for the squared radial difference of
/// accepted unit vectors (at most about (5ε)²) in close_direction_angle.
/// In particular, never clamp a pruning threshold to 4: raw squared distances
/// of accepted unit vectors can be slightly larger than 4.
fn point_slack(d : Double) -> Double {
  if d < 1.99 {
    d * (64.0 * DBL_EPSILON) + 64.0 * DBL_EPSILON * DBL_EPSILON
  } else {
    128.0 * DBL_EPSILON
  }
}

///|
fn edge_cutoff(rad : Double) -> Double {
  if rad >= @math.PI {
    return 5.0
  }
  let d = S1ChordAngle::from_s1_angle(S1Angle::from_radians(rad)).length2
  // Pad the length before squaring. A constant added to a squared chord
  // would put a roughly one-metre floor on pruning in dense point clouds.
  if d < 1.99 {
    let padded = d.sqrt() + 128.0 * DBL_EPSILON
    padded * padded
  } else {
    d + 128.0 * DBL_EPSILON
  }
}

///|
priv struct PointBest {
  mut id : Int32
  mut p : S2Point
  mut chord : Double
  mut bound : Double
}

///|
/// Fast top-1 scan for both short arrays and reached leaves. For indistinguishable
/// chords compare the same angles returned by the API, including atan2 near pi.
fn PointBest::scan(
  self : PointBest,
  blocks : Array[EdgeBlock],
  begin : Int32,
  end : Int32,
  q : S2Point,
  trace : EdgeTrace?,
  limit : Double,
) -> Unit {
  let mut bound = self.bound
  for i = begin; i < end; i = i + 1 {
    let b = blocks[i]
    let p = b.bounds.low
    let x = p.x - q.x
    let y = p.y - q.y
    let z = p.z - q.z
    let d = x * x + y * y + z * z
    if d > bound {
      continue
    }
    if self.id >= 0 && d >= self.chord - point_slack(self.chord) {
      if p == self.p && b.id >= self.id {
        continue
      }
      let old = point_to_edge_distance_radians(q, self.p, self.p)
      let now = point_to_edge_distance_radians(q, p, p)
      if now > old || (now == old && b.id >= self.id) {
        continue
      }
    }
    self.chord = d
    self.id = b.id
    self.p = p
    bound = d + point_slack(d)
    if trace is Some(t) {
      t.point_update(q, p, b.id, limit, bound)
    }
  }
  self.bound = bound
}

///|
fn PointBest::finish(
  self : PointBest,
  q : S2Point,
  limit : Double,
) -> Array[S2ClosestEdgeResult] {
  if self.id >= 0 {
    let d = point_to_edge_distance_radians(q, self.p, self.p)
    if d <= limit {
      return [{ shape_id: self.id, edge_id: 0, distance_radians: d, }]
    }
  }
  []
}

///|
priv struct EdgeBest {
  heap : @priority_queue.PriorityQueue[(Double, Int32, Int32)]
  k : Int32
  limit : Double
  mut bound : Double
}

///|
fn EdgeBest::offer(
  self : EdgeBest,
  d : Double,
  shape_id : Int32,
  edge_id : Int32,
  trace : EdgeTrace?,
) -> Unit {
  if d > self.limit {
    return
  }
  let item = (d, shape_id, edge_id)
  if self.heap.length() == self.k {
    if item >= self.heap.peek().unwrap() {
      return
    }
    ignore(self.heap.pop())
  }
  self.heap.push(item)
  if self.heap.length() == self.k {
    self.bound = edge_cutoff(self.heap.peek().unwrap().0)
  }
  if trace is Some(t) {
    t.accepted(item, self.bound)
  }
}

///|
fn EdgeBest::scan(
  self : EdgeBest,
  blocks : Array[EdgeBlock],
  begin : Int32,
  end : Int32,
  q : S2Point,
  work : EdgeWork,
  linear : Bool,
) -> Unit {
  for i = begin; i < end; i = i + 1 {
    let block = blocks[i]
    if !linear && block.bounds.lower(q) > self.bound {
      continue
    }
    work.edges += block.count
    match block.vertices {
      None => {
        let p = block.bounds.low
        self.offer(
          point_to_edge_distance_radians(q, p, p),
          block.id,
          0,
          work.trace,
        )
      }
      Some(v) =>
        for j = 0; j < block.count; j = j + 1 {
          let a = v[block.start + j]
          let b = v[(block.start + j + 1) % v.length()]
          self.offer(
            point_to_edge_distance_radians(q, a, b),
            block.id,
            block.edge_id + j,
            work.trace,
          )
        }
    }
  }
}

///|
/// Visit the nearer child first. Re-check the sibling *after* the first
/// descent, including equality to retain lower IDs at the kth distance.
fn EdgeForest::closest(
  self : EdgeForest,
  q : S2Point,
  k : Int32,
  limit : Double,
  work : EdgeWork,
) -> (Array[S2ClosestEdgeResult], S2ClosestEdgeStats) {
  let fast = self.points_only && k == 1
  let linear = self.small() || k >= self.edge_count
  let initial = edge_cutoff(limit)
  let point : PointBest = { id: -1, p: q, chord: 5.0, bound: initial, }
  if linear && work.trace is Some(t) {
    t.step("fallback_scan", -1, 0.0, initial, edges=self.edge_count)
  }
  if fast && linear {
    work.edges = self.blocks.length()
    point.scan(self.blocks, 0, work.edges, q, work.trace, limit)
    return (point.finish(q, limit), work.stats("scan", 0, work.edges))
  }
  let best : EdgeBest = {
    heap: @priority_queue.PriorityQueue([]),
    k,
    limit,
    bound: initial,
  }
  fn bound() -> Double {
    if fast {
      point.bound
    } else {
      best.bound
    }
  }
  fn scan(begin : Int32, end : Int32) -> Unit {
    if fast {
      work.edges += end - begin
      point.scan(self.blocks, begin, end, q, work.trace, limit)
    } else {
      best.scan(self.blocks, begin, end, q, work, linear)
    }
  }
  fn prune(id : Int32, lower : Double) -> Unit {
    work.pruned += 1
    if work.trace is Some(t) {
      t.step("prune_node", id, lower, bound())
    }
  }
  // Preorder offsets use existing split counts. No lookup table, copying
  // or per-query renumbering of the tree is necessary.
  fn visit(node : EdgeNode, id : Int32, lower : Double, root : Bool) -> Unit {
    work.nodes += 1
    if work.trace is Some(t) {
      let cutoff = bound()
      if !root {
        t.step("queue_child", id, lower, cutoff)
      }
      t.step("enter_node", id, lower, cutoff)
    }
    match node.children {
      None => {
        let before = work.edges
        // Arc boxes always include positive padding. A zero-volume
        // singleton box denotes coincident points even in a mixed tree.
        if k == 1 && node.bounds.low == node.bounds.high {
          scan(node.begin, node.begin + 1)
        } else {
          scan(node.begin, node.end)
        }
        if work.trace is Some(t) {
          t.step("test_leaf", id, lower, bound(), edges=work.edges - before)
        }
      }
      Some((a, b)) => {
        let da = a.bounds.lower(q)
        let db = b.bounds.lower(q)
        let right = id + 2 + 2 * a.splits
        if da <= db {
          if da <= bound() {
            visit(a, id + 1, da, false)
          } else {
            prune(id + 1, da)
          }
          if db <= bound() {
            visit(b, right, db, false)
          } else {
            prune(right, db)
          }
        } else {
          if db <= bound() {
            visit(b, right, db, false)
          } else {
            prune(right, db)
          }
          if da <= bound() {
            visit(a, id + 1, da, false)
          } else {
            prune(id + 1, da)
          }
        }
      }
    }
  }
  let mut splits = 0
  let mut peak = self.blocks.length() - self.indexed
  for i, root in self.roots {
    peak = Int32::max(peak, root.peak)
    if !linear {
      let lower = root.bounds.lower(q)
      if lower <= bound() {
        visit(root, 2 * splits + i, lower, true)
      } else {
        prune(2 * splits + i, lower)
      }
    }
    splits += root.splits
  }
  if !linear && self.indexed < self.blocks.length() && work.trace is Some(t) {
    t.step("fallback_scan", -1, 0.0, bound())
  }
  scan(if linear { 0 } else { self.indexed }, self.blocks.length())
  let hits = if fast {
    point.finish(q, limit)
  } else {
    let hits : Array[S2ClosestEdgeResult] = []
    while best.heap.pop() is Some((distance_radians, shape_id, edge_id)) {
      hits.push({ distance_radians, shape_id, edge_id, })
    }
    hits.rev_in_place()
    hits
  }
  (hits, work.stats(if linear { "scan" } else { "tree" }, splits, peak))
}
