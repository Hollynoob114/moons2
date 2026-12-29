///|
/// Batch spatial index and query primitives for points, polylines, and polygons.
///
/// Direct covers and strict descendants are stored separately. Only a region
/// covering a whole subtree needs its descendant list. The optional edge
/// forest accelerates closest-edge queries independently of these covers.

///|
#derive(Eq, Debug)
pub enum S2Shape {
  PointShape(S2Point)
  PolylineShape(Array[S2Point])
  PolygonShape(S2Polygon)
}

///|
#derive(Eq, Debug)
pub(all) enum S2VertexModel {
  Open
  SemiOpen
  Closed
}

///|
#derive(Eq, Debug)
pub struct S2ClosestEdgeResult {
  shape_id : Int32
  edge_id : Int32
  distance_radians : Double
}

///|
pub fn S2ClosestEdgeResult::shape_id(self : S2ClosestEdgeResult) -> Int32 {
  self.shape_id
}

///|
pub fn S2ClosestEdgeResult::edge_id(self : S2ClosestEdgeResult) -> Int32 {
  self.edge_id
}

///|
pub fn S2ClosestEdgeResult::distance_radians(
  self : S2ClosestEdgeResult,
) -> Double {
  self.distance_radians
}

///|
pub struct S2ShapeIndex {
  shapes : Array[S2Shape]
  shape_cells : Array[Array[S2CellId]]
  covering_buckets : Map[S2CellId, Array[Int32]]
  descendant_buckets : Map[S2CellId, Array[Int32]]
  cell_level : Int32
  max_cells_per_shape : Int32
  priv nearest : EdgeForest?
  // Extra point contacts are visible only to closed region queries.
  priv contacts : Map[S2CellId, Array[Array[Int32]]]
}

///|
pub fn S2Shape::point(point : S2Point) -> S2Shape {
  PointShape(point)
}

///|
pub fn S2Shape::polyline(points : Array[S2Point]) -> Result[S2Shape, S2Error] {
  checked_polyline_vertices(points).map(vertices => PolylineShape(vertices))
}

///|
fn checked_polyline_vertices(
  points : Array[S2Point],
) -> Result[Array[S2Point], S2Error] {
  let copy : Array[S2Point] = []
  for i = 0; i < points.length(); i = i + 1 {
    let p = points[i]
    if !p.is_finite() {
      return Err(NonFiniteValue)
    }
    if !p.is_unit() {
      return Err(NonUnitVector)
    }
    if i > 0 {
      let prev = points[i - 1]
      // Decimal geographic antipodes (e.g. 0 and 180 degrees) can differ
      // by a few ulps after trigonometric conversion.
      if are_exact_antipodes(prev, p) || prev.add(p).norm() <= 3.0 * DBL_EPSILON {
        return Err(AntipodalEdge(i - 1))
      }
    }
    copy.push(p)
  }
  Ok(copy)
}

///|
pub fn S2Shape::polygon(polygon : S2Polygon) -> S2Shape {
  PolygonShape(polygon)
}

///|
pub fn S2Shape::num_edges(self : S2Shape) -> Int32 {
  match self {
    PointShape(_) => 1
    PolylineShape(points) =>
      if points.length() > 1 {
        points.length() - 1
      } else {
        0
      }
    PolygonShape(polygon) => {
      let mut n = 0
      for i = 0; i < polygon.loops.length(); i = i + 1 {
        n = n + polygon.loops[i].ring.num_vertices()
      }
      n
    }
  }
}

///|
pub fn S2Shape::edge(self : S2Shape, edge_id : Int32) -> (S2Point, S2Point) {
  match self {
    PointShape(p) => (p, p)
    PolylineShape(points) => (points[edge_id], points[edge_id + 1])
    PolygonShape(polygon) => {
      let mut offset = 0
      for i = 0; i < polygon.loops.length(); i = i + 1 {
        let ring = polygon.loops[i].ring
        let n = ring.num_vertices()
        if edge_id < offset + n {
          let local_edge = edge_id - offset
          return (ring.vertex(local_edge), ring.vertex(local_edge + 1))
        }
        offset = offset + n
      }
      (S2Point::origin(), S2Point::origin())
    }
  }
}

///|
/// Unlike sign(), a coplanar triple must stay zero for boundary tests.
fn index_orientation(a : S2Point, b : S2Point, c : S2Point) -> Int32 {
  let fast = triage_sign(a, b, c)
  if fast != 0 {
    fast
  } else {
    dyadic_sign(dyadic_3x3_det(a, b, c))
  }
}

///|
/// For a coplanar triple both sub-arcs must follow the same minor arc.
fn inside_arc(p : S2Point, a : S2Point, b : S2Point) -> Bool {
  if p == a || p == b || a == b || index_orientation(a, b, p) != 0 {
    return false
  }
  let n = dyadic_cross(a, b)
  let ap = dyadic_cross(a, p)
  let pb = dyadic_cross(p, b)
  // All three normals are parallel, so any nonzero component suffices.
  let (s, t, u) = if !n.0.mant.is_zero() {
    (n.0, ap.0, pb.0)
  } else if !n.1.mant.is_zero() {
    (n.1, ap.1, pb.1)
  } else {
    (n.2, ap.2, pb.2)
  }
  let dir = dyadic_sign(s)
  dir != 0 && dyadic_sign(t) == dir && dyadic_sign(u) == dir
}

///|
fn shape_contains_point(
  shape : S2Shape,
  p : S2Point,
  model : S2VertexModel,
) -> Bool {
  match shape {
    PointShape(point) => model == Closed && point == p
    PolylineShape(points) => model == Closed && points.contains(p)
    PolygonShape(polygon) =>
      if model != SemiOpen && boundary_wedges(polygon, p).length() > 0 {
        model == Closed
      } else {
        polygon.contains_point(p)
      }
  }
}

///|
/// Each contact bucket is shared by all its ancestors. Growing a dense
/// boundary bucket adds one ID, not another ID at every level.
fn S2ShapeIndex::record_contact(
  self : S2ShapeIndex,
  other : S2CellId,
  id : Int32,
) -> Unit {
  if self.contacts.get(other) is Some(buckets) {
    buckets[0].push(id)
  } else {
    let bucket = [id]
    for level = self.cell_level; level >= 0; level = level - 1 {
      self.contacts.get_or_init(other.parent(level), () => []).push(bucket)
    }
  }
}

///|
/// No halo of neighboring buckets for interior points. Test the same UV
/// bounds as S2Cell::contains_point. At face seams use the neighboring
/// frame too, since its UV division can round differently.
fn S2ShapeIndex::point_owner(self : S2ShapeIndex, p : S2Point) -> S2CellId {
  let f = xyz_to_face_uv(p)
  let i = st_to_ij(uv_to_st(f.u))
  let j = st_to_ij(uv_to_st(f.v))
  let level = self.cell_level
  let owner = S2CellId::from_face_ij(f.face, i, j).parent(level)
  let size = S2CellId::size_ij_for_level(level)
  let ix = i & -size
  let iy = j & -size
  let eps = 5.0 / 3.0 * DBL_EPSILON
  let id = self.shapes.length()
  if f.u.abs() >= 1.0 - 8.0 * DBL_EPSILON ||
    f.v.abs() >= 1.0 - 8.0 * DBL_EPSILON {
    for other in owner.all_neighbors(level) {
      if S2Cell::from_id(other).contains_point(p) {
        self.record_contact(other, id)
      }
    }
    return owner
  }
  let dx = if f.u <= st_to_uv(ij_to_st_min(ix)) + eps {
    -size
  } else if f.u >= st_to_uv(ij_to_st_min(ix + size)) - eps {
    size
  } else {
    0
  }
  let dy = if f.v <= st_to_uv(ij_to_st_min(iy)) + eps {
    -size
  } else if f.v >= st_to_uv(ij_to_st_min(iy + size)) - eps {
    size
  } else {
    0
  }
  if dx != 0 {
    self.record_contact(
      S2CellId::from_face_ij(f.face, ix + dx, iy).parent(level),
      id,
    )
  }
  if dy != 0 {
    self.record_contact(
      S2CellId::from_face_ij(f.face, ix, iy + dy).parent(level),
      id,
    )
    if dx != 0 {
      self.record_contact(
        S2CellId::from_face_ij(f.face, ix + dx, iy + dy).parent(level),
        id,
      )
    }
  }
  owner
}

///|
fn S2ShapeIndex::shape_cell_cover(
  self : S2ShapeIndex,
  shape : S2Shape,
) -> Result[Array[S2CellId], S2Error] {
  match shape {
    PointShape(p) => {
      if !p.is_finite() {
        return Err(NonFiniteValue)
      }
      if !p.is_unit() {
        return Err(NonUnitVector)
      }
      Ok([self.point_owner(p)])
    }
    PolylineShape(_) | PolygonShape(_) => {
      if shape is PolylineShape(points) &&
        index_line_cover(points, self.cell_level, self.max_cells_per_shape)
        is Some(cover) {
        return Ok(cover)
      }
      // One shared cell budget across all segments, including disjoint
      // portions on different faces. Each refinement clips individual arcs.
      let coverer = match
        S2RegionCoverer::new(
          CovererOptions::default(
            min_level=0,
            max_level=self.cell_level,
            max_cells=self.max_cells_per_shape,
          ),
        ) {
        Ok(v) => v
        Err(e) => return Err(e)
      }
      coverer.get_covering_checked(shape)
    }
  }
}

///|
/// Build a live index. Level and cell budget always govern the S2 covers.
/// Use adaptive=false to search those same covers for closest edges too.
pub fn S2ShapeIndex::new(
  cell_level~ : Int32 = 12,
  max_cells_per_shape~ : Int32 = 32,
  adaptive~ : Bool = true,
) -> Result[S2ShapeIndex, S2Error] {
  if cell_level < 0 || cell_level > MAX_CELL_LEVEL || max_cells_per_shape < 1 {
    return Err(InvalidCovererOptions)
  }
  Ok({
    shapes: [],
    shape_cells: [],
    covering_buckets: Map([]),
    descendant_buckets: Map([]),
    contacts: Map([]),
    cell_level,
    max_cells_per_shape,
    nearest: if adaptive {
      Some(EdgeForest::new())
    } else {
      None
    },
  })
}

///|
/// Normalized covers are in Hilbert order. All descendants of an
/// ancestor are consecutive, so the previous cell tells us where to stop.
fn S2ShapeIndex::register_cover(
  self : S2ShapeIndex,
  shape_id : Int32,
  cells : Array[S2CellId],
) -> Unit {
  let mut previous = S2CellId::none()
  for cell in cells {
    self.covering_buckets
    .get_or_init(cell, () => Array(capacity=1))
    .push(shape_id)
    let shared = cell.common_ancestor_level(previous).unwrap_or(-1)
    for level = cell.level() - 1; level > shared; level = level - 1 {
      self.descendant_buckets
      .get_or_init(cell.parent(level), () => Array(capacity=1))
      .push(shape_id)
    }
    previous = cell
  }
}

///|
fn S2ShapeIndex::append_shape(
  self : S2ShapeIndex,
  shape : S2Shape,
) -> Result[Array[S2CellId], S2Error] {
  let cells = match self.shape_cell_cover(shape) {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let shape_id = self.shapes.length()
  self.shapes.push(shape)
  self.shape_cells.push(cells)
  if self.nearest is Some(tree) {
    tree.append_shape(shape_id, shape)
  }
  Ok(cells)
}

///|
pub fn S2ShapeIndex::add(
  self : S2ShapeIndex,
  shape : S2Shape,
) -> Result[Unit, S2Error] {
  let id = self.shapes.length()
  match self.append_shape(shape) {
    Err(e) => return Err(e)
    Ok(cells) => self.register_cover(id, cells)
  }
  if self.nearest is Some(tree) {
    tree.seal(false)
  }
  Ok(())
}

///|
/// Build the nearest-edge tree once after validating all shape covers.
/// Later additions are visible to existing query objects.
pub fn S2ShapeIndex::from_shapes(
  shapes : Array[S2Shape],
  cell_level~ : Int32 = 12,
  max_cells_per_shape~ : Int32 = 32,
  adaptive~ : Bool = true,
) -> Result[S2ShapeIndex, S2Error] {
  let index = match
    S2ShapeIndex::new(cell_level~, max_cells_per_shape~, adaptive~) {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  // Size the maps from the covers we actually built. A hint is bounded
  // even for a dense batch of coincident shapes or a huge caller budget.
  // Six faces at L8 already exceed the default output limit.
  let limit = if cell_level < 8 {
    NUM_FACES << (2 * cell_level)
  } else {
    DEFAULT_COVERER_MAX_OUTPUT_CELLS
  }
  let mut slots = 0
  for shape in shapes {
    match index.append_shape(shape) {
      Ok(cells) => slots = Int32::min(limit, slots + cells.length())
      Err(e) => return Err(e)
    }
  }
  let index = S2ShapeIndex::{
    ..index,
    covering_buckets: Map([], capacity=slots),
    descendant_buckets: Map(
      [],
      capacity=if cell_level == 0 { 0 } else { slots },
    ),
  }
  for id, cells in index.shape_cells {
    index.register_cover(id, cells)
  }
  if index.nearest is Some(tree) {
    tree.seal(true)
  }
  Ok(index)
}

///|
pub fn S2ShapeIndex::shape_count(self : S2ShapeIndex) -> Int32 {
  self.shapes.length()
}

///|
pub fn S2ShapeIndex::cell_level(self : S2ShapeIndex) -> Int32 {
  self.cell_level
}

///|
pub fn S2ShapeIndex::shape(self : S2ShapeIndex, shape_id : Int32) -> S2Shape? {
  if shape_id < 0 || shape_id >= self.shapes.length() {
    None
  } else {
    Some(self.shapes[shape_id])
  }
}

///|
fn collect_bucket(ids : Array[Int32]?, seen : Map[Int32, Unit]) -> Unit {
  if ids is Some(bucket) {
    for id in bucket {
      seen[id] = ()
    }
  }
}

///|
fn collect_covering_ancestors(
  index : S2ShapeIndex,
  cell : S2CellId,
  seen : Map[Int32, Unit],
  shared_level~ : Int32 = -1,
) -> Unit {
  for level = cell.level(); level > shared_level; level = level - 1 {
    collect_bucket(index.covering_buckets.get(cell.parent(level)), seen)
  }
}

///|
/// Work and allocation depend on the hits, even for a very large index.
fn seen_to_ids(seen : Map[Int32, Unit]) -> Array[Int32] {
  let out = seen.keys().to_array()
  out.sort()
  out
}

///|
pub fn S2ShapeIndex::candidate_shape_ids_for_point(
  self : S2ShapeIndex,
  point : S2Point,
) -> Array[Int32] {
  if !point.is_finite() || !point.is_unit() {
    return []
  }
  let seen : Map[Int32, Unit] = Map([])
  collect_covering_ancestors(
    self,
    S2CellId::from_point(point).parent(self.cell_level),
    seen,
  )
  seen_to_ids(seen)
}

///|
pub fn[R : S2Region] S2ShapeIndex::candidate_shape_ids(
  self : S2ShapeIndex,
  region : R,
) -> Array[Int32] {
  let seen : Map[Int32, Unit] = Map([])
  let covering = match
    S2RegionCoverer::new(
      CovererOptions::default(
        min_level=0,
        max_level=self.cell_level,
        max_cells=256,
      ),
    ) {
    Ok(coverer) =>
      match
        coverer.get_covering_checked(
          region,
          max_work=DEFAULT_COVERER_MAX_WORK,
          max_output_cells=DEFAULT_COVERER_MAX_OUTPUT_CELLS,
        ) {
        Ok(ids) => ids
        Err(_) => region.get_cell_union_bound()
      }
    Err(_) => region.get_cell_union_bound()
  }
  // The previous cell already contributed every shared ancestor.
  // Descendant and boundary contacts still belong to the current cell.
  let mut previous = S2CellId::none()
  for cell in covering {
    let shared_level = cell.common_ancestor_level(previous).unwrap_or(-1)
    collect_covering_ancestors(self, cell, seen, shared_level~)
    previous = cell
    collect_bucket(self.descendant_buckets.get(cell), seen)
    if !self.contacts.is_empty() {
      let key = if cell.level() > self.cell_level {
        cell.parent(self.cell_level)
      } else {
        cell
      }
      if self.contacts.get(key) is Some(buckets) {
        for bucket in buckets {
          collect_bucket(Some(bucket), seen)
        }
      }
    }
  }
  seen_to_ids(seen)
}

///|
pub struct S2ContainsPointQuery {
  index : S2ShapeIndex
  model : S2VertexModel
}

///|
pub fn S2ContainsPointQuery::new(
  index : S2ShapeIndex,
  model~ : S2VertexModel = SemiOpen,
) -> S2ContainsPointQuery {
  { index, model, }
}

///|
pub fn S2ContainsPointQuery::shape_ids(
  self : S2ContainsPointQuery,
  point : S2Point,
) -> Array[Int32] {
  let candidates = self.index.candidate_shape_ids_for_point(point)
  let out : Array[Int32] = []
  for i = 0; i < candidates.length(); i = i + 1 {
    let id = candidates[i]
    if shape_contains_point(self.index.shapes[id], point, self.model) {
      out.push(id)
    }
  }
  out
}

///|
pub fn S2ContainsPointQuery::contains(
  self : S2ContainsPointQuery,
  point : S2Point,
) -> Bool {
  self.shape_ids(point).length() > 0
}

///|
pub struct S2IntersectsQuery {
  index : S2ShapeIndex
}

///|
pub fn S2IntersectsQuery::new(index : S2ShapeIndex) -> S2IntersectsQuery {
  { index, }
}

///|
/// Strict interior crossings only. Symbolic perturbation of collinear
/// endpoints could promote a tangency to a proper crossing.
fn crosses_ring(a : S2Point, b : S2Point, ring : S2Loop) -> Bool {
  if ring.is_empty_or_full() || a == b {
    return false
  }
  let mut side = index_orientation(a, b, ring.vertex(0))
  for j = 0; j < ring.num_vertices(); j = j + 1 {
    let c = ring.vertex(j)
    let d = ring.vertex(j + 1)
    let next = index_orientation(a, b, d)
    if side != 0 &&
      next == -side &&
      index_orientation(c, d, a) == -side &&
      index_orientation(c, d, b) == side {
      return true
    }
    side = next
  }
  false
}

///|
/// Around p the filled sector goes counterclockwise from the outgoing
/// ray to the incoming ray. Odd-depth loops have the opposite orientation.
fn boundary_wedges(poly : S2Polygon, p : S2Point) -> Array[(S2Point, S2Point)] {
  let rays : Array[(S2Point, S2Point)] = []
  for loop_info in poly.loops {
    let ring = loop_info.ring
    for i = 0; i < ring.num_vertices(); i = i + 1 {
      let a = ring.vertex(i)
      let b = ring.vertex(i + 1)
      let prev = if p == a {
        ring.vertex(i - 1)
      } else if inside_arc(p, a, b) {
        a
      } else {
        continue
      }
      rays.push(if (loop_info.depth & 1) == 0 { (prev, b) } else { (b, prev) })
      break
    }
  }
  if rays.length() <= 1 {
    return rays
  }
  // When several loops touch, each outgoing ray starts a filled sector
  // ending at the next incoming ray, possibly from a different loop.
  let sectors : Array[(S2Point, S2Point)] = []
  for (end, start) in rays {
    let mut last = end
    for (candidate, _) in rays {
      if ordered_ccw(start, candidate, last, p) {
        last = candidate
      }
    }
    sectors.push((last, start))
  }
  sectors
}

///|
fn same_ray(p : S2Point, a : S2Point, b : S2Point) -> Bool {
  a == b ||
  (
    index_orientation(p, a, b) == 0 &&
    robust_cross_prod(p, a).dot(robust_cross_prod(p, b)) > 0.0
  )
}

///|
fn ray_enters_polygon(poly : S2Polygon, p : S2Point, toward : S2Point) -> Bool {
  let sectors = boundary_wedges(poly, p)
  if sectors.is_empty() {
    return poly.contains_point(p)
  }
  if p == toward {
    return false
  }
  for (prev, next) in sectors {
    if !same_ray(p, next, toward) &&
      !same_ray(p, prev, toward) &&
      ordered_ccw(next, toward, prev, p) {
      return true
    }
  }
  false
}

///|
fn polygon_vertex_overlaps(a : S2Polygon, b : S2Polygon, p : S2Point) -> Bool {
  let sectors = boundary_wedges(b, p)
  if sectors.is_empty() {
    return b.contains_point(p)
  }
  for (prev, next) in boundary_wedges(a, p) {
    // Use one representative per ray, even if one polygon subdivides an edge.
    fn align(v : S2Point) -> S2Point {
      if same_ray(p, prev, v) {
        prev
      } else if same_ray(p, next, v) {
        next
      } else {
        v
      }
    }
    for (u, v) in sectors {
      if wedge_intersects(prev, p, next, align(u), align(v)) {
        return true
      }
    }
  }
  false
}

///|
fn polygons_intersect(a : S2Polygon, b : S2Polygon) -> Bool {
  if a.is_empty() || b.is_empty() {
    return false
  }
  if a.is_full() || b.is_full() {
    return true
  }
  for x in a.loops {
    let r = x.ring
    for i = 0; i < r.num_vertices(); i = i + 1 {
      let p = r.vertex(i)
      if polygon_vertex_overlaps(a, b, p) {
        return true
      }
      for y in b.loops {
        if crosses_ring(p, r.vertex(i + 1), y.ring) {
          return true
        }
      }
    }
  }
  // No crossing. B may still be nested in a shell or island of A.
  for y in b.loops {
    for p in y.ring.vertices {
      if polygon_vertex_overlaps(b, a, p) {
        return true
      }
    }
  }
  false
}

///|
fn shape_intersects_polygon(shape : S2Shape, query : S2Polygon) -> Bool {
  if query.is_empty() {
    return false
  }
  match shape {
    PointShape(p) => query.contains_point(p)
    PolygonShape(polygon) => polygons_intersect(polygon, query)
    PolylineShape(points) => {
      if points.length() == 1 {
        return query.contains_point(points[0])
      }
      for i = 1; i < points.length(); i = i + 1 {
        let a = points[i - 1]
        let b = points[i]
        if ray_enters_polygon(query, a, b) || ray_enters_polygon(query, b, a) {
          return true
        }
        for info in query.loops {
          if crosses_ring(a, b, info.ring) {
            return true
          }
          // The segment can enter through a polygon vertex without a
          // proper crossing or a polyline waypoint at the contact.
          for p in info.ring.vertices {
            if inside_arc(p, a, b) &&
              (
                ray_enters_polygon(query, p, a) ||
                ray_enters_polygon(query, p, b)
              ) {
              return true
            }
          }
        }
      }
      false
    }
  }
}

///|
pub fn S2IntersectsQuery::polygon_shape_ids(
  self : S2IntersectsQuery,
  polygon : S2Polygon,
) -> Array[Int32] {
  let candidates = self.index.candidate_shape_ids(polygon)
  let out : Array[Int32] = []
  for i = 0; i < candidates.length(); i = i + 1 {
    let id = candidates[i]
    if shape_intersects_polygon(self.index.shapes[id], polygon) {
      out.push(id)
    }
  }
  out
}

///|
/// Returns conservative region candidates. Use polygon_shape_ids for the exact
/// polygon predicate.
pub fn[R : S2Region] S2IntersectsQuery::region_shape_ids(
  self : S2IntersectsQuery,
  region : R,
) -> Array[Int32] {
  self.index.candidate_shape_ids(region)
}

///|
pub struct S2ClosestEdgeQuery {
  index : S2ShapeIndex
}

///|
pub fn S2ClosestEdgeQuery::new(index : S2ShapeIndex) -> S2ClosestEdgeQuery {
  { index, }
}

///|
/// Returns the top k and the number of distinct shapes examined. The latter
/// is used by white-box tests to check pruning without timing assertions.
fn search_closest(
  index : S2ShapeIndex,
  target : S2Point,
  k : Int32,
  limit : Double,
  work~ : EdgeWork = EdgeWork::new(),
) -> (Array[S2ClosestEdgeResult], Int32) {
  // Core queues are max-heaps. The frontier's negated squared chord puts
  // the closest cell first. The result heap exposes the worst current hit.
  let frontier : @priority_queue.PriorityQueue[(Double, S2CellId)] = @priority_queue.PriorityQueue([],
  )
  let best : @priority_queue.PriorityQueue[(Double, Int32, Int32)] = @priority_queue.PriorityQueue([],
  )
  let visited : Map[Int32, Unit] = Map([])
  // Only the frontier uses squared chords. A bound rounded to 4 admits
  // every cell. The rounding allowance never enters ranking or filtering.
  fn upper_bound(distance : Double) -> Double {
    let chord = S1ChordAngle::from_s1_angle(S1Angle::from_radians(distance))
    Double::min(MAX_CHORD_LENGTH2, chord.length2 + 64.0 * DBL_EPSILON)
  }
  let mut bound = upper_bound(limit)
  fn enqueue(id : S2CellId) -> Unit {
    if index.covering_buckets.contains(id) ||
      index.descendant_buckets.contains(id) {
      let lower = S2Cell::from_id(id).get_distance_to_point(target).length2
      if lower <= bound {
        frontier.push((-lower, id))
        if work.trace is Some(t) {
          t.step("queue_child", -1, lower, bound, cell=Some(id))
        }
      } else {
        work.pruned += 1
        if work.trace is Some(t) {
          t.step("prune_node", -1, lower, bound, cell=Some(id), pruned=1)
        }
      }
    }
  }
  for face = 0; face < NUM_FACES; face = face + 1 {
    enqueue(S2CellId::from_face(face))
  }
  while frontier.pop() is Some((negative_lower, id)) {
    if -negative_lower > bound {
      // The top is already too far. The entire remaining frontier is
      // rejected here, without popping or pretending to visit those cells.
      let count = frontier.length() + 1
      work.pruned += count
      if work.trace is Some(t) {
        t.step(
          "prune_node",
          -1,
          -negative_lower,
          bound,
          cell=Some(id),
          pruned=count,
        )
      }
      break
    }
    work.nodes += 1
    if work.trace is Some(t) {
      t.step("enter_node", -1, -negative_lower, bound, cell=Some(id))
    }
    if index.covering_buckets.get(id) is Some(ids) {
      let before = work.edges
      for shape_id in ids {
        if visited.contains(shape_id) {
          continue
        }
        // A shape can span many cells. Evaluate all its edges once, so
        // later hits in other cells cannot duplicate a result.
        visited[shape_id] = ()
        let shape = index.shapes[shape_id]
        let n = shape.num_edges()
        work.edges += n
        for edge_id = 0; edge_id < n; edge_id = edge_id + 1 {
          let (a, b) = shape.edge(edge_id)
          let distance = point_to_edge_distance_radians(target, a, b)
          if distance > limit {
            continue
          }
          let item = (distance, shape_id, edge_id)
          if best.length() == k {
            if item >= best.peek().unwrap() {
              continue
            }
            ignore(best.pop())
          }
          best.push(item)
          if best.length() == k {
            bound = upper_bound(best.peek().unwrap().0)
          }
          if work.trace is Some(t) {
            t.accepted(item, bound)
          }
        }
      }
      if work.trace is Some(t) {
        t.step(
          "test_leaf",
          -1,
          -negative_lower,
          bound,
          cell=Some(id),
          edges=work.edges - before,
        )
      }
    }
    if index.descendant_buckets.contains(id) {
      for child in id.children() {
        enqueue(child)
      }
    }
  }
  let out : Array[S2ClosestEdgeResult] = []
  while best.pop() is Some((distance_radians, shape_id, edge_id)) {
    out.push({ distance_radians, shape_id, edge_id, })
  }
  out.rev_in_place()
  (out, visited.length())
}

///|
pub fn S2ClosestEdgeQuery::find_closest(
  self : S2ClosestEdgeQuery,
  target : S2Point,
  max_results~ : Int32 = 1,
  max_distance_radians~ : Double = @math.PI,
) -> Result[Array[S2ClosestEdgeResult], S2Error] {
  match
    self.find_closest_with_stats(target, max_results~, max_distance_radians~) {
    Ok((hits, _)) => Ok(hits)
    Err(e) => Err(e)
  }
}

///|
/// Run the same query and return per-call traversal counters alongside its hits.
pub fn S2ClosestEdgeQuery::find_closest_with_stats(
  self : S2ClosestEdgeQuery,
  target : S2Point,
  max_results~ : Int32 = 1,
  max_distance_radians~ : Double = @math.PI,
) -> Result[(Array[S2ClosestEdgeResult], S2ClosestEdgeStats), S2Error] {
  self.run_closest(target, max_results, max_distance_radians, None)
}

///|
fn S2ClosestEdgeQuery::run_closest(
  self : S2ClosestEdgeQuery,
  target : S2Point,
  max_results : Int32,
  max_distance_radians : Double,
  trace : EdgeTrace?,
) -> Result[(Array[S2ClosestEdgeResult], S2ClosestEdgeStats), S2Error] {
  if !target.is_finite() ||
    !target.is_unit() ||
    max_results < 1 ||
    !max_distance_radians.is_finite() ||
    max_distance_radians < 0.0 ||
    max_distance_radians > @math.PI {
    return Err(InvalidCoordinates)
  }
  let work = EdgeWork::new(trace~)
  match self.index.nearest {
    None => {
      let hits = search_closest(
          self.index,
          target,
          max_results,
          max_distance_radians,
          work~,
        ).0
      Ok((hits, work.stats("fixed", 0, 0)))
    }
    Some(tree) =>
      Ok(tree.closest(target, max_results, max_distance_radians, work))
  }
}

///|
pub impl S2Region for S2Shape with fn contains_point(self, p) {
  match self {
    PointShape(point) => point == p
    PolylineShape(_) => false
    PolygonShape(polygon) => polygon.contains_point(p)
  }
}

///|
pub impl S2Region for S2Shape with fn contains_cell(self, cell) {
  match self {
    PointShape(_) | PolylineShape(_) => false
    PolygonShape(polygon) => polygon.contains_cell(cell)
  }
}

///|
pub impl S2Region for S2Shape with fn may_intersect(self, cell) {
  match self {
    PointShape(point) => cell.contains_point(point)
    PolylineShape(points) => {
      if points.length() == 1 {
        return cell.contains_point(points[0])
      }
      for i = 1; i < points.length(); i = i + 1 {
        let a = points[i - 1]
        let b = points[i]
        if edge_intersects_padded_cell(a, b, cell) {
          return true
        }
        // Very nearly antipodal endpoints can lose the clipped interval
        // in a linear parameterization. Check the spherical distance too.
        if a.dot(b) < -0.999999 &&
          cell.get_distance_to_edge(a, b).length2 <=
          64.0 * DBL_EPSILON * DBL_EPSILON {
          return true
        }
      }
      false
    }
    PolygonShape(polygon) => polygon.may_intersect(cell)
  }
}

///|
pub impl S2Region for S2Shape with fn get_cap_bound(self) {
  match self {
    PointShape(point) => S2Cap::from_point(point)
    PolylineShape(_) => S2Region::get_rect_bound(self).get_cap_bound()
    PolygonShape(polygon) => polygon.get_cap_bound()
  }
}

///|
pub impl S2Region for S2Shape with fn get_rect_bound(self) {
  match self {
    PointShape(point) => S2LatLngRect::from_point(S2LatLng::from_point(point))
    PolylineShape(points) => {
      if points.is_empty() {
        return S2LatLngRect::empty()
      }
      let mut rect = S2LatLngRect::from_point(S2LatLng::from_point(points[0]))
      for i = 1; i < points.length(); i = i + 1 {
        if points[i - 1] != points[i] {
          rect = rect.union(geodesic_edge_rect_bound(points[i - 1], points[i]))
        }
      }
      rect.expanded_by_distance(S1Angle::from_radians(16.0 * DBL_EPSILON))
    }
    PolygonShape(polygon) => polygon.get_rect_bound()
  }
}

///|
pub impl S2Region for S2Shape with fn get_cell_union_bound(self) {
  match self {
    PointShape(point) => [S2CellId::from_point(point)]
    PolylineShape(_) => S2Region::get_cap_bound(self).get_cell_union_bound()
    PolygonShape(polygon) => polygon.get_cell_union_bound()
  }
}
