///|
/// Snapshots of actual decisions, local to one closest-edge request. The
/// optional cell is a fixed-index address, never an XYZ tree node ID.
priv struct EdgeEvent {
  kind : String
  node_id : Int32
  lower : Double
  bound : Double
  cell : S2CellId?
  edges : Int32
  pruned : Int32
  best : (Double, Int32, Int32)?
}

///|
priv struct EdgeTrace {
  cap : Int32
  events : Array[EdgeEvent]
  mut truncated : Bool
  mut node_id : Int32
  mut lower : Double
  mut cell : S2CellId?
  mut best : (Double, Int32, Int32)?
}

///|
fn EdgeTrace::new(cap : Int32) -> EdgeTrace {
  {
    cap,
    events: [],
    truncated: false,
    node_id: -1,
    lower: 0.0,
    cell: None,
    best: None,
  }
}

///|
/// A full prefix isn't necessarily truncated. Only a real next event can
/// set this bit. Check before allocating the event or computing extra angles.
fn EdgeTrace::has_room(self : EdgeTrace) -> Bool {
  if self.events.length() < self.cap {
    true
  } else {
    self.truncated = true
    false
  }
}

///|
fn EdgeTrace::step(
  self : EdgeTrace,
  kind : String,
  node_id : Int32,
  lower : Double,
  bound : Double,
  cell~ : S2CellId? = None,
  edges~ : Int32 = -1,
  pruned~ : Int32 = 0,
) -> Unit {
  if !self.has_room() {
    return
  }
  if kind == "enter_node" || kind == "fallback_scan" {
    self.node_id = node_id
    self.lower = lower
    self.cell = cell
  }
  self.events.push({
    kind,
    node_id,
    lower,
    bound,
    cell,
    edges,
    pruned,
    best: if kind == "test_leaf" || kind == "update_best" {
      self.best
    } else {
      None
    },
  })
}

///|
/// Every accepted heap change is observable. Its worst distance controls the
/// cutoff once full. Track the *first* item independently for the UI.
fn EdgeTrace::accepted(
  self : EdgeTrace,
  item : (Double, Int32, Int32),
  bound : Double,
) -> Unit {
  if self.has_room() {
    if self.best is None || (self.best is Some(old) && item < old) {
      self.best = Some(item)
    }
    self.step("update_best", self.node_id, self.lower, bound, cell=self.cell)
  }
}

///|
/// Top-1 points defer the exact angular filter until finish(). A provisional
/// chord replacement outside that filter changes the bound but isn't a hit.
fn EdgeTrace::point_update(
  self : EdgeTrace,
  q : S2Point,
  p : S2Point,
  id : Int32,
  limit : Double,
  bound : Double,
) -> Unit {
  if self.has_room() {
    let d = point_to_edge_distance_radians(q, p, p)
    self.best = if d <= limit { Some((d, id, 0)) } else { None }
    self.step("update_best", self.node_id, self.lower, bound, cell=self.cell)
  }
}
