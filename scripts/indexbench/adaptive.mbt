///|
/// Full point scan with an angular tie check; raw chord remains a separate
/// baseline on the same verified fixtures. Ascending IDs win equal angles.
fn stable_scan(pts : Array[@moons2.S2Point], q : @moons2.S2Point) -> Hit {
  let mut best = 5.0
  let mut id = -1
  let mut slack = 0.0
  for i, p in pts {
    let x = q.x - p.x
    let y = q.y - p.y
    let z = q.z - p.z
    let d = x * x + y * y + z * z
    if d > best + slack {
      continue
    }
    if d >= best - slack && id >= 0 {
      if p == pts[id] ||
        @moons2.point_to_edge_distance_radians(q, p, p) >=
        @moons2.point_to_edge_distance_radians(q, pts[id], pts[id]) {
        continue
      }
    }
    best = d
    slack = if d < 1.99 { d * 1.5e-14 + 3.2e-30 } else { 3.0e-14 }
    id = i
  }
  {
    shape: id,
    edge: 0,
    rad: @moons2.point_to_edge_distance_radians(q, pts[id], pts[id]),
  }
}

///|
/// Same public edge enumeration, with a conservative squared distance
/// filter before converting competitive edges to the canonical radians.
fn filtered_scan(shapes : Array[@moons2.S2Shape], p : @moons2.S2Point) -> Hit {
  let mut threshold = 5.0
  let mut best = Hit::{ shape: -1, edge: -1, rad: 5.0, }
  for i, s in shapes {
    let n = s.num_edges()
    for j in 0..<n {
      let (a, b) = s.edge(j)
      let d = @moons2.point_to_edge_distance(p, a, b).length2
      if d > threshold {
        continue
      }
      let rad = @moons2.point_to_edge_distance_radians(p, a, b)
      if rad < best.rad {
        best = { shape: i, edge: j, rad, }
        threshold = d + 3.0e-14
      }
    }
  }
  best
}

///|
fn extended_scenario(kind : String, area : String, n : Int32) -> Unit {
  let extra = area == "hotspot" || area == "identical"
  fn centers(size : Int32, seed : Int32) -> Array[(Double, Double)] {
    let data = coordinates(size, area != "global", seed)
    if area == "identical" && size == n {
      return Array::make(size, data[0])
    }
    if area == "hotspot" {
      let wide = coordinates(size, false, seed)
      for i = 0; i < size; i = i + 5 {
        data[i] = wide[i]
      }
    }
    data
  }
  let coords = centers(n, if extra { 7219 } else { 1217 })
  let qs = centers(32, if extra { 64123 } else { 93173 }).map(c => {
    point(c.0, c.1)
  })
  let shapes = Array::makei(n, i => {
    let k = if kind == "mixed" {
      ["point", "line", "hole"][i % 3]
    } else {
      kind
    }
    make_shape(k, coords[i].0, coords[i].1)
  })
  let label = "\{kind},\{area},\{n}"
  let answers = if extra || n == 32 {
    extra_reference(label)
  } else {
    reference(label)
  }
  let expected = answers.map(t => Hit::{ shape: t.0, edge: t.1, rad: t.2, })
  fn report(
    variant : String,
    builds : Array[Double],
    diagnostics : String,
    run : (@moons2.S2Point) -> Hit,
  ) -> Unit {
    let raw_builds = builds.map(t => t.to_string()).join(" ")
    builds.sort()
    let ms = if builds.is_empty() { 0.0 } else { builds[1] }
    let key = "\{label},\{variant}"
    let evidence = []
    let (us, hits, raw, repeats) = measure(
      key,
      qs,
      expected,
      run,
      extended=true,
      evidence~,
    )
    let ids = hits.map(h => "\{h.shape}/\{h.edge}").join(" ")
    let rad = hits.map(h => h.rad.to_string()).join(" ")
    let amortized = us + 1000.0 * ms / 1024.0
    let totals = Array::makei(5, i => evidence[i + 2].to_string()).join(" ")
    println(
      "\{key},\{ms},\{us},\{amortized},\{raw_builds},\{raw},\{repeats},\{diagnostics},\{ids},\{rad},\{evidence[0]},\{evidence[1]},\{totals}",
    )
  }
  let mut edge_count = 0
  for shape in shapes {
    edge_count += shape.num_edges()
  }
  let full = "full,0,0,0,\{edge_count * 32}"
  report("scan", [], full, p => scan(shapes, p))
  if kind == "point" {
    let pts = coords.map(c => point(c.0, c.1))
    report("chord", [], full, p => chord(pts, p))
    report("optimized", [], full, p => stable_scan(pts, p))
  } else {
    report("optimized", [], full, p => filtered_scan(shapes, p))
  }
  for variant in ["fixed12", "fixed20", "adaptive"] {
    fn build() -> @moons2.S2ShapeIndex {
      if variant == "adaptive" {
        @moons2.S2ShapeIndex::from_shapes(shapes).unwrap()
      } else {
        @moons2.S2ShapeIndex::from_shapes(
          shapes,
          cell_level=if variant == "fixed12" { 12 } else { 20 },
          adaptive=false,
        ).unwrap()
      }
    }
    let mut idx = build()
    let times = []
    for _ in 0..<3 {
      let start = @bench.monotonic_clock_start()
      let index = build()
      let elapsed = @bench.monotonic_clock_end(start)
      if index.shape_count() != n {
        abort(label)
      }
      times.push(elapsed / 1000.0)
      idx = index
    }
    let query = @moons2.S2ClosestEdgeQuery::new(idx)
    // Diagnostics and their validation are outside both clocks.
    let mut nodes = 0
    let mut edges = 0
    let mut info = ""
    let check = qs.map(q => {
      let (hits, stats) = query.find_closest_with_stats(q).unwrap()
      nodes += stats.nodes_visited
      edges += stats.edges_tested
      info = "\{stats.mode},\{stats.splits},\{stats.max_leaf_blocks}"
      let h = hits[0]
      Hit::{
        shape: h.shape_id(),
        edge: h.edge_id(),
        rad: h.distance_radians(),
      }
    })
    verify(check, expected, label)
    report(variant, times, "\{info},\{nodes},\{edges}", p => {
      let h = query.find_closest(p).unwrap()[0]
      { shape: h.shape_id(), edge: h.edge_id(), rad: h.distance_radians(), }
    })
  }
}

///|
fn adaptive_matrix() -> Unit {
  println(
    "kind,distribution,shapes,method,build_ms,query_us,amortized_1024_us,build_trials_ms,query_trials_us,repeats,mode,splits,max_leaf_blocks,nodes_32,edges_32,winners,distances_rad,clock_step_us,calibration_us,batch_totals_us",
  )
  for kind in ["point", "line", "hole"] {
    for n in [100, 1000, 5000] {
      for area in ["global", "local"] {
        extended_scenario(kind, area, n)
      }
    }
  }
  extended_scenario("point", "global", 32)
  extended_scenario("point", "local", 32)
  extended_scenario("mixed", "hotspot", 5000)
  extended_scenario("point", "identical", 5000)
}
