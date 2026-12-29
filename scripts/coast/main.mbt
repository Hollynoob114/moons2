///|
fn point(lat : StringView, lng : StringView) -> @moons2.S2Point raise {
  let coords = @moons2.S2LatLng::from_degrees(
    @string.parse_double(lat),
    @string.parse_double(lng),
  )
  guard coords.is_valid() else { fail("Invalid latitude or longitude") }
  coords.to_point()
}

///|
fn coastlines() -> Array[@moons2.S2Shape] raise {
  let lines : Array[Array[@moons2.S2Point]] = []
  for line in shore_tsv.trim_end().split("\n") {
    let row = line.split("\t").to_array()
    let id = @string.parse_int(row[0])
    if id == lines.length() {
      lines.push([])
    }
    lines[id].push(point(row[1], row[2]))
  }
  lines.map(vertices => @moons2.S2Shape::polyline(vertices).unwrap())
}

///|
fn epicenters() -> Array[(String, @moons2.S2Point)] raise {
  let events = []
  for line in events_tsv.trim_end().split("\n") {
    let row = line.split("\t").to_array()
    events.push((row[0].to_owned(), point(row[1], row[2])))
  }
  events
}

///|
fn report(name : String, result : @moons2.S2ClosestEdgeResult) -> Unit {
  let meters = result.distance_radians() * @moons2.EARTH_RADIUS_METERS
  let km = (meters / 10.0).round() / 100.0
  println(
    "\{name}  \{km} km  coastline \{result.shape_id()}  segment \{result.edge_id()}",
  )
}

///|
/// Count region candidates separately from the timed nearest-edge queries.
fn report_candidates(
  index : @moons2.S2ShapeIndex,
  events : Array[(String, @moons2.S2Point)],
) -> Unit {
  let radius = @moons2.S1Angle::from_radians(
    50000.0 / @moons2.EARTH_RADIUS_METERS,
  )
  for (id, p) in events {
    let cap = @moons2.S2Cap::from_center_angle(p, radius)
    let lines = index.candidate_shape_ids(cap).map(i => i.to_string()).join(",")
    println("\{id}\t\{lines}")
  }
}

///|
fn main {
  let args = @env.args()
  let level = if args.contains("--faces") { 0 } else { 12 }
  let budget = if args.contains("--compact") { 8 } else { 32 }
  let shapes = try! coastlines()
  let events = if args.contains("--point") { [] } else { try! epicenters() }
  let start = @bench.monotonic_clock_start()
  let index = @moons2.S2ShapeIndex::from_shapes(
    shapes,
    cell_level=level,
    max_cells_per_shape=budget,
  ).unwrap()
  let query = @moons2.S2ClosestEdgeQuery::new(index)
  let build_us = @bench.monotonic_clock_end(start)
  if args.contains("--candidates") {
    report_candidates(index, events)
    return
  }
  if args.search("--point") is Some(i) {
    guard i + 2 < args.length() else { abort("Usage: --point LAT LNG") }
    let p = try! point(args[i + 1], args[i + 2])
    report("Point", query.find_closest(p, max_results=1).unwrap()[0])
    return
  }
  if args.contains("--bench") {
    measure(query, events.map(event => event.1), build_us)
    return
  }
  let rows = args.contains("--rows")
  let mut nearby = 0
  let mut tested = 0
  for i, event in events {
    let (id, p) = event
    let (results, stats) = query
      .find_closest_with_stats(p, max_results=1)
      .unwrap()
    let hit = results[0]
    let distance = hit.distance_radians()
    if rows {
      println(
        "\{id}\t\{hit.shape_id()}\t\{hit.edge_id()}\t\{distance}\t\{stats.edges_tested}\t\{stats.nodes_visited}\t\{stats.subtrees_pruned}",
      )
      continue
    }
    if i == 0 {
      report(id, hit)
    }
    if distance * @moons2.EARTH_RADIUS_METERS <= 50000.0 {
      nearby += 1
    }
    tested += stats.edges_tested
  }
  if !rows {
    let edges = shapes.fold(init=0, (n, shape) => n + shape.num_edges())
    println(
      "\{nearby} of \{events.length()} epicenters within 50 km of the mapped coastline",
    )
    println(
      "L\{level} tested \{tested} of \{events.length() * edges} point-edge pairs",
    )
  }
}
