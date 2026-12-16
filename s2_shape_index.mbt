///|
/// Batch spatial index and query primitives for points, polylines, and polygons.
///
/// Direct covers and strict descendants are stored separately. Only a region
/// covering a whole subtree needs its descendant list.

///|
#derive(Eq, Debug)
pub enum S2Shape {
  PointShape(S2Point)
  PolylineShape(Array[S2Point])
  PolygonShape(S2Polygon)
}

///|
#derive(Eq, Debug)
pub enum S2VertexModel {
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
}

///|
pub fn S2Shape::point(point : S2Point) -> S2Shape {
  PointShape(point)
}

///|
pub fn S2Shape::polyline(points : Array[S2Point]) -> Result[S2Shape, S2Error] {
  if points.length() == 0 {
    return Ok(PolylineShape([]))
  }
  let copy : Array[S2Point] = []
  for i = 0; i < points.length(); i = i + 1 {
    let p = points[i]
    if !p.is_finite() {
      return Err(NonFiniteValue)
    }
    if !p.is_unit() {
      return Err(NonUnitVector)
    }
    copy.push(p)
  }
  Ok(PolylineShape(copy))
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
fn shape_boundary_contains_point(shape : S2Shape, p : S2Point) -> Bool {
  let n = shape.num_edges()
  for i = 0; i < n; i = i + 1 {
    let (a, b) = shape.edge(i)
    if point_to_edge_distance(p, a, b).length2 <= 16.0 * DBL_EPSILON {
      return true
    }
  }
  false
}

///|
fn shape_contains_point(
  shape : S2Shape,
  p : S2Point,
  model : S2VertexModel,
) -> Bool {
  match shape {
    PointShape(point) => model == Closed && point == p
    PolylineShape(_) => false
    PolygonShape(polygon) =>
      if model == Open && shape_boundary_contains_point(shape, p) {
        false
      } else if model == Closed && shape_boundary_contains_point(shape, p) {
        true
      } else {
        polygon.contains_point(p)
      }
  }
}

///|
fn shape_cell_cover(
  shape : S2Shape,
  cell_level : Int32,
  max_cells : Int32,
) -> Result[Array[S2CellId], S2Error] {
  match shape {
    PointShape(p) => Ok([S2CellId::from_point(p).parent(cell_level)])
    PolylineShape(points) =>
      if points.length() == 0 {
        Ok([])
      } else {
        let out : Array[S2CellId] = []
        for face = 0; face < NUM_FACES; face = face + 1 {
          out.push(S2CellId::from_face(face))
        }
        Ok(out)
      }
    PolygonShape(polygon) => {
      let coverer = match
        S2RegionCoverer::new(
          CovererOptions::default(min_level=0, max_level=cell_level, max_cells~),
        ) {
        Ok(v) => v
        Err(e) => return Err(e)
      }
      coverer.get_covering_checked(
        polygon,
        max_work=DEFAULT_COVERER_MAX_WORK,
        max_output_cells=DEFAULT_COVERER_MAX_OUTPUT_CELLS,
      )
    }
  }
}

///|
pub fn S2ShapeIndex::new(
  cell_level~ : Int32 = 12,
  max_cells_per_shape~ : Int32 = 32,
) -> Result[S2ShapeIndex, S2Error] {
  if cell_level < 0 || cell_level > MAX_CELL_LEVEL || max_cells_per_shape < 1 {
    return Err(InvalidCovererOptions)
  }
  Ok({
    shapes: [],
    shape_cells: [],
    covering_buckets: Map([]),
    descendant_buckets: Map([]),
    cell_level,
    max_cells_per_shape,
  })
}

///|
/// Insertions are sequential, so the only possible duplicate is the last ID.
/// Returning false also lets a second branch stop at a shared ancestor.
fn register_shape_id(
  buckets : Map[S2CellId, Array[Int32]],
  cell : S2CellId,
  id : Int32,
) -> Bool {
  let ids = buckets.get_or_init(cell, () => [])
  if ids.last() == Some(id) {
    return false
  }
  ids.push(id)
  true
}

///|
pub fn S2ShapeIndex::add(
  self : S2ShapeIndex,
  shape : S2Shape,
) -> Result[Unit, S2Error] {
  let cells = match
    shape_cell_cover(shape, self.cell_level, self.max_cells_per_shape) {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let shape_id = self.shapes.length()
  self.shapes.push(shape)
  self.shape_cells.push(cells)
  for cell in cells {
    ignore(register_shape_id(self.covering_buckets, cell, shape_id))
    for level = cell.level() - 1; level >= 0; level = level - 1 {
      if !register_shape_id(
          self.descendant_buckets,
          cell.parent(level),
          shape_id,
        ) {
        break
      }
    }
  }
  Ok(())
}

///|
pub fn S2ShapeIndex::from_shapes(
  shapes : Array[S2Shape],
  cell_level~ : Int32 = 12,
  max_cells_per_shape~ : Int32 = 32,
) -> Result[S2ShapeIndex, S2Error] {
  let index = match S2ShapeIndex::new(cell_level~, max_cells_per_shape~) {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  for i = 0; i < shapes.length(); i = i + 1 {
    match index.add(shapes[i]) {
      Ok(_) => ()
      Err(e) => return Err(e)
    }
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
) -> Unit {
  for level = cell.level(); level >= 0; level = level - 1 {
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
  for i = 0; i < covering.length(); i = i + 1 {
    let cell = covering[i]
    collect_covering_ancestors(self, cell, seen)
    collect_bucket(self.descendant_buckets.get(cell), seen)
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
fn shape_intersects_polygon(shape : S2Shape, query : S2Polygon) -> Bool {
  match shape {
    PointShape(p) => query.contains_point(p)
    PolylineShape(points) => {
      for i = 0; i < points.length(); i = i + 1 {
        if query.contains_point(points[i]) {
          return true
        }
      }
      for i = 0; i + 1 < points.length(); i = i + 1 {
        let (a, b) = (points[i], points[i + 1])
        for j = 0; j < query.loops.length(); j = j + 1 {
          let ring = query.loops[j].ring
          for k = 0; k < ring.num_vertices(); k = k + 1 {
            let c = ring.vertex(k)
            let d = ring.vertex(k + 1)
            if crossing_sign(a, b, c, d) > 0 {
              return true
            }
          }
        }
      }
      false
    }
    PolygonShape(polygon) => {
      for i = 0; i < polygon.loops.length(); i = i + 1 {
        let a = polygon.loops[i].ring
        if a.is_empty_or_full() {
          if a.is_full() {
            return !query.is_empty()
          }
          continue
        }
        if query.contains_point(a.vertex(0)) {
          return true
        }
        for j = 0; j < query.loops.length(); j = j + 1 {
          let b = query.loops[j].ring
          if b.is_empty_or_full() {
            if b.is_full() {
              return !polygon.is_empty()
            }
            continue
          }
          if a.intersects_loop(b) {
            return true
          }
          if polygon.contains_point(b.vertex(0)) {
            return true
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
fn closest_result_precedes(
  a : S2ClosestEdgeResult,
  b : S2ClosestEdgeResult,
) -> Bool {
  if a.distance_radians != b.distance_radians {
    a.distance_radians < b.distance_radians
  } else if a.shape_id != b.shape_id {
    a.shape_id < b.shape_id
  } else {
    a.edge_id < b.edge_id
  }
}

///|
pub fn S2ClosestEdgeQuery::find_closest(
  self : S2ClosestEdgeQuery,
  target : S2Point,
  max_results~ : Int32 = 1,
  max_distance_radians~ : Double = @math.PI,
) -> Result[Array[S2ClosestEdgeResult], S2Error] {
  if !target.is_finite() ||
    !target.is_unit() ||
    max_results < 1 ||
    !max_distance_radians.is_finite() ||
    max_distance_radians < 0.0 {
    return Err(InvalidCoordinates)
  }
  let out : Array[S2ClosestEdgeResult] = []
  let candidate_ids = if max_distance_radians < @math.PI {
    let region = S2Cap::from_center_angle(
      target,
      S1Angle::from_radians(max_distance_radians),
    )
    self.index.candidate_shape_ids(region)
  } else {
    let all : Array[Int32] = []
    for i = 0; i < self.index.shapes.length(); i = i + 1 {
      all.push(i)
    }
    all
  }
  for i = 0; i < candidate_ids.length(); i = i + 1 {
    let shape_id = candidate_ids[i]
    let shape = self.index.shapes[shape_id]
    for edge_id = 0; edge_id < shape.num_edges(); edge_id = edge_id + 1 {
      let (a, b) = shape.edge(edge_id)
      let d = point_to_edge_distance(target, a, b).radians()
      if d > max_distance_radians {
        continue
      }
      let item = { shape_id, edge_id, distance_radians: d, }
      let mut pos = 0
      while pos < out.length() && !closest_result_precedes(item, out[pos]) {
        pos = pos + 1
      }
      if pos < max_results {
        out.insert(pos, item)
        if out.length() > max_results {
          ignore(out.pop())
        }
      }
    }
  }
  Ok(out)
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
    PointShape(point) => cell.contains_point(point)
    PolylineShape(_) => false
    PolygonShape(polygon) => polygon.contains_cell(cell)
  }
}

///|
pub impl S2Region for S2Shape with fn may_intersect(self, cell) {
  match self {
    PointShape(point) => cell.contains_point(point)
    PolylineShape(points) => points.length() > 0
    PolygonShape(polygon) => polygon.may_intersect(cell)
  }
}

///|
pub impl S2Region for S2Shape with fn get_cap_bound(self) {
  match self {
    PointShape(point) => S2Cap::from_point(point)
    PolylineShape(points) =>
      if points.length() == 0 {
        S2Cap::empty()
      } else {
        S2Cap::full()
      }
    PolygonShape(polygon) => polygon.get_cap_bound()
  }
}

///|
pub impl S2Region for S2Shape with fn get_rect_bound(self) {
  match self {
    PointShape(point) => S2LatLngRect::from_point(S2LatLng::from_point(point))
    PolylineShape(points) =>
      if points.length() == 0 {
        S2LatLngRect::empty()
      } else {
        S2LatLngRect::full()
      }
    PolygonShape(polygon) => polygon.get_rect_bound()
  }
}

///|
pub impl S2Region for S2Shape with fn get_cell_union_bound(self) {
  match self {
    PointShape(point) => [S2CellId::from_point(point)]
    PolylineShape(points) =>
      if points.length() == 0 {
        []
      } else {
        [
          S2CellId::from_face(0),
          S2CellId::from_face(1),
          S2CellId::from_face(2),
          S2CellId::from_face(3),
          S2CellId::from_face(4),
          S2CellId::from_face(5),
        ]
      }
    PolygonShape(polygon) => polygon.get_cell_union_bound()
  }
}
