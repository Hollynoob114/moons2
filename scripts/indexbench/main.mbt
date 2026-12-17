///|
/// One result per query. All scan modes break ties by shape then edge ID.
priv struct Hit {
  shape : Int32
  edge : Int32
  rad : Double
}

///|
fn scan(shapes : Array[@moons2.S2Shape], p : @moons2.S2Point) -> Hit {
  let mut best = 5.0
  let mut shape = -1
  let mut edge = -1
  for i, s in shapes {
    let n = s.num_edges()
    for j in 0..<n {
      let (a, b) = s.edge(j)
      let d = @moons2.point_to_edge_distance_radians(p, a, b)
      if d < best {
        best = d
        shape = i
        edge = j
      }
    }
  }
  { shape, edge, rad: best, }
}

///|
/// Specialized point baseline. Do not compute acos or convert every candidate.
fn chord(points : Array[@moons2.S2Point], p : @moons2.S2Point) -> Hit {
  let mut best = 5.0
  let mut shape = -1
  for i, q in points {
    let x = q.x - p.x
    let y = q.y - p.y
    let z = q.z - p.z
    let d = x * x + y * y + z * z
    if d < best {
      best = d
      shape = i
    }
  }
  { shape, edge: 0, rad: @moons2.S1ChordAngle::from_length2(best).radians(), }
}

///|
fn coordinates(
  n : Int32,
  clustered : Bool,
  seed : Int32,
) -> Array[(Double, Double)] {
  // Park-Miller, using Int64 to avoid target-specific overflow.
  let mut state = seed.to_int64()
  fn draw() -> Double {
    state = state * 48271L % 2147483647L
    state.to_double() / 2147483647.0
  }
  Array::makei(n, _ => {
    let u = draw()
    let v = draw()
    if clustered {
      (23.123 + (u - 0.5) * 0.0009, 113.321 + (v - 0.5) * 0.00098)
    } else {
      (@math.asin(2.0 * u - 1.0) * 180.0 / @math.PI, v * 360.0 - 180.0)
    }
  })
}

///|
fn point(lat : Double, lng : Double) -> @moons2.S2Point {
  @moons2.S2LatLng::from_degrees(lat, lng).to_point()
}

///|
fn make_shape(kind : String, lat : Double, lng : Double) -> @moons2.S2Shape {
  let r = 0.000008
  fn at(x : Double, y : Double) -> @moons2.S2Point {
    point(lat + y * r, lng + x * r)
  }
  if kind == "point" {
    return @moons2.S2Shape::point(at(0, 0))
  }
  if kind == "line" {
    return @moons2.S2Shape::polyline(
      Array::makei(9, i => {
        at(i.to_double() / 4 - 1, if i % 2 == 0 { -0.5 } else { 0.5 })
      }),
    ).unwrap()
  }
  fn square(d : Double) -> @moons2.S2Loop {
    @moons2.S2Loop::from_points([at(-d, -d), at(d, -d), at(d, d), at(-d, d)]).unwrap()
  }
  @moons2.S2Shape::polygon(
    @moons2.S2Polygon::from_loops([square(1), square(0.4)]).unwrap(),
  )
}

///|
fn verify(actual : Array[Hit], expected : Array[Hit], name : String) -> Unit {
  if expected.length() != 32 || actual.is_empty() || actual.length() % 32 != 0 {
    abort("incomplete query batch: " + name)
  }
  for i, hit in actual {
    let want = expected[i % expected.length()]
    if hit.shape != want.shape ||
      hit.edge != want.edge ||
      !((hit.rad - want.rad).abs() <= 1.0e-14) {
      abort(
        "\{name} q=\{i} got \{hit.shape}/\{hit.edge}/\{hit.rad} expected \{want.shape}/\{want.edge}/\{want.rad}",
      )
    }
  }
}

///|
fn measure(
  name : String,
  qs : Array[@moons2.S2Point],
  expected : Array[Hit],
  run : (@moons2.S2Point) -> Hit,
  extended~ : Bool = false,
  evidence~ : Array[Double] = [],
) -> (Double, Array[Hit], String, Int32) {
  // Retain the M2 calibration in legacy mode. Use longer samples for M2.5.
  if extended {
    for _ in 0..<4 {
      verify(qs.map(run), expected, name)
    }
  }
  verify(qs.map(run), expected, name)
  let start = @bench.monotonic_clock_start()
  let warm = qs.map(run)
  let us = @bench.monotonic_clock_end(start)
  verify(warm, expected, name)
  let repeats = if extended {
    (8000.0 / (us + 1.0)).to_int().clamp(min=0, max=2047) + 1
  } else {
    (2000.0 / (us + 1.0)).to_int().clamp(min=0, max=255) + 1
  }
  if extended {
    // Minimum observed positive clock step, sampled off the timed path.
    let mut tick = 1.0e+100
    let t0 = @bench.monotonic_clock_start()
    let mut prev = 0.0
    for _ in 0..<256 {
      let now = @bench.monotonic_clock_end(t0)
      if now > prev {
        tick = Double::min(tick, now - prev)
      }
      prev = now
    }
    if tick == 1.0e+100 {
      abort("unresolved clock")
    }
    evidence.push(tick)
    evidence.push(us)
  }
  let times = []
  let results = Array::make(repeats * qs.length(), warm[0])
  for _ in 0..<5 {
    let t = @bench.monotonic_clock_start()
    for r in 0..<repeats {
      for i, q in qs {
        results[r * qs.length() + i] = run(q)
      }
    }
    let elapsed = @bench.monotonic_clock_end(t)
    if extended {
      evidence.push(elapsed)
    }
    verify(results, expected, name)
    times.push(elapsed / results.length().to_double())
  }
  let raw = times.map(t => t.to_string()).join(" ")
  times.sort()
  (times[2], warm, raw, repeats)
}

///|
fn scenario(n : Int32, clustered : Bool, kind : String) -> Unit {
  let coords = coordinates(n, clustered, 1217)
  let shapes = coords.map(c => make_shape(kind, c.0, c.1))
  let qs = coordinates(32, clustered, 93173).map(c => point(c.0, c.1))
  let region = if clustered { "local" } else { "global" }
  let label = "\{kind},\{region},\{n}"
  // Frozen independent results, including endpoint ties, for every path.
  let expected = reference(label).map(t => Hit::{
    shape: t.0,
    edge: t.1,
    rad: t.2,
  })
  let (direct, _, _, _) = measure(label + " scan", qs, expected, p => {
    scan(shapes, p)
  })
  let pts = coords.map(c => point(c.0, c.1))
  let optimized = if kind == "point" {
    measure(label + " chord", qs, expected, p => chord(pts, p)).0.to_string()
  } else {
    ""
  }
  for level in [12, 20] {
    let mut peak = 0
    if kind == "point" {
      let counts : Map[@moons2.S2CellId, Int32] = Map([])
      for p in pts {
        let key = @moons2.S2CellId::from_point(p).parent(level)
        let count = counts.get(key).unwrap_or(0) + 1
        counts[key] = count
        peak = Int32::max(peak, count)
      }
    }
    let key = "\{label},\{level}"
    fn build_index() -> @moons2.S2ShapeIndex {
      @moons2.S2ShapeIndex::from_shapes(
        shapes,
        cell_level=level,
        adaptive=false,
      ).unwrap()
    }
    let mut index = build_index()
    let times = []
    for _ in 0..<3 {
      let start = @bench.monotonic_clock_start()
      let next = build_index()
      let elapsed = @bench.monotonic_clock_end(start)
      if next.shape_count() != n {
        abort(key)
      }
      times.push(elapsed / 1000.0)
      index = next
    }
    times.sort()
    let build = times[1]
    let query = @moons2.S2ClosestEdgeQuery::new(index)
    let (indexed, hits, _, _) = measure(key, qs, expected, p => {
      let h = query.find_closest(p).unwrap()[0]
      { shape: h.shape_id(), edge: h.edge_id(), rad: h.distance_radians(), }
    })
    let winners = hits.map(h => "\{h.shape}/\{h.edge}").join(" ")
    let distances = hits.map(h => h.rad.to_string()).join(" ")
    let occupancy = if kind == "point" { peak.to_string() } else { "" }
    println(
      "\{key},\{build},\{indexed},\{direct},\{optimized},\{occupancy},\{winners},\{distances}",
    )
  }
}

///|
fn main {
  if @env.args().contains("adaptive") {
    adaptive_matrix()
    return
  }
  println(
    "kind,distribution,shapes,level,build_ms,index_us,scan_us,chord_us,max_points_per_bucket,winners,distances_rad",
  )
  for kind in ["point", "line", "hole"] {
    for n in [100, 1000, 5000] {
      for clustered in [false, true] {
        scenario(n, clustered, kind)
      }
    }
  }
}
