///|
// Keep input conversion, validation, stats and printing outside timed loops.
fn measure(
  query : @moons2.S2ClosestEdgeQuery,
  points : Array[@moons2.S2Point],
  build_us : Double,
) -> Unit {
  let mut sum = 0.0
  for p in points {
    sum += query.find_closest(p, max_results=1).unwrap()[0].distance_radians()
  }
  let start = @bench.monotonic_clock_start()
  for _ in 0..<30 {
    for p in points {
      sum += query.find_closest(p, max_results=1).unwrap()[0].distance_radians()
    }
  }
  let elapsed = @bench.monotonic_clock_end(start)
  println("\{build_us} \{elapsed} \{points.length() * 30} \{sum}")
}
