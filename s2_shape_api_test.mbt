///|
test "batch shape JSON API returns stable IDs and query results" {
  let request = "{" +
    "\"cell_level\":8," +
    "\"shapes\":[" +
    "{\"type\":\"point\",\"coordinates\":[5.0,5.0]}," +
    "{\"type\":\"polyline\",\"coordinates\":[[-5.0,5.0],[15.0,5.0]]}," +
    "{\"type\":\"polygon\",\"coordinates\":[[[0.0,0.0],[10.0,0.0],[10.0,10.0],[0.0,10.0],[0.0,0.0]]]}" +
    "]," +
    "\"queries\":[" +
    "{\"type\":\"contains_point\",\"coordinates\":[5.0,5.0],\"model\":\"closed\"}," +
    "{\"type\":\"intersects_polygon\",\"coordinates\":[[[2.0,2.0],[8.0,2.0],[8.0,8.0],[2.0,8.0],[2.0,2.0]]]}," +
    "{\"type\":\"closest_edge\",\"coordinates\":[5.0,5.0],\"max_results\":2}" +
    "]}"
  let response = @moons2.api_shape_query(request)
  assert_true(response.contains("\"ok\":true"))
  assert_true(response.contains("\"shape_count\":3"))
  assert_true(response.contains("\"shape_ids\":[0,2]"))
  assert_true(response.contains("\"type\":\"closest_edge\""))
}

///|
test "batch shape JSON API rejects malformed and oversized input" {
  let malformed = @moons2.api_shape_query("{\"shapes\":{}}")
  assert_true(malformed.contains("\"ok\":false"))
  let invalid_query = @moons2.api_shape_query(
    "{\"shapes\":[],\"queries\":[{\"type\":\"contains_point\",\"coordinates\":[181,0]}]}",
  )
  assert_true(invalid_query.contains("\"ok\":false"))
}

///|
test "closest_edge JSON retains the nearer antipodal point with and without a limit" {
  for level in [12, 20, 30] {
    let request =
      $|{"cell_level":\{level},"shapes":[
      $|{"type":"point","coordinates":[180,0]},
      $|{"type":"point","coordinates":[179.9999995,0]}],"queries":[
      $|{"type":"closest_edge","coordinates":[0,0]},
      $|{"type":"closest_edge","coordinates":[0,0],"max_distance_radians":3.14159264922647}]}
    let response = @moons2.api_shape_query(request)
    let expected = shape_test_point(0.0, 0.0).angle(
      shape_test_point(0.0, 179.9999995),
    )
    match @json.parse(response) {
      { "ok": true, "queries": Array(queries), .. } => {
        assert_eq(queries.length(), 2)
        for item in queries {
          match item {
            {
              "results": [
                {
                  "shape_id": 1,
                  "edge_id": 0,
                  "distance_radians": Number(d, ..),
                  ..
                },
              ],
              ..
            } => assert_eq(d, expected)
            _ => fail(response)
          }
        }
      }
      _ => fail(response)
    }
  }
}
