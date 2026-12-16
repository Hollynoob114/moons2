///|
fn budget_batch(n : Int32, vertices : Int32, query : String) -> String {
  let pts = Array::make(vertices, "[0,0]").join(",")
  let item = "{\"type\":\"polyline\",\"coordinates\":[" + pts + "]}"
  "{\"cell_level\":0,\"shapes\":[" +
  Array::make(n, item).join(",") +
  "],\"queries\":[" +
  query +
  "]}"
}

///|
test "shape API budgets the entire batch before geometry or covering work" {
  let point = "{\"type\":\"contains_point\",\"coordinates\":[0,0]}"
  let polygon = "{\"type\":\"intersects_polygon\",\"coordinates\":[[[0,0],[1,0],[1,1],[0,0]]]}"
  for
    request in [
      budget_batch(257, 1, ""),
      budget_batch(256, 33, ""),
      budget_batch(256, 32, point),
      budget_batch(2, 4002, ""),
      budget_batch(2, 4001, polygon),
      budget_batch(0, 0, Array::make(257, point).join(",")),
    ] {
    let result = @moons2.api_shape_query(request)
    assert_true(result.contains("\"ok\":false"))
    assert_true(result.contains("\"error_code\":\"ResourceLimit\""))
    assert_true(!result.contains("\"queries\":"))
  }
  for request in [budget_batch(256, 32, ""), budget_batch(2, 4001, point)] {
    assert_true(@moons2.api_shape_query(request).contains("\"ok\":true"))
  }
}

///|
test "shape API rejects geographic antipodes and ignores no malformed coordinates" {
  for
    points in [
      "[[23,45],[-157,-45]]", "[[90,90],[-17,-90]]", "[[0,0],[180,0]]", "[[0,0],null]",
    ] {
    let response = @moons2.api_shape_query(
      "{\"shapes\":[{\"type\":\"polyline\",\"coordinates\":" +
      points +
      "}],\"queries\":[]}",
    )
    assert_true(response.contains("\"ok\":false"))
    assert_true(response.contains("shape[0]"))
  }
}

///|
test "shape API accounts for chart edges subdivided during polygon parsing" {
  // The raw input fits exactly (7996 line edges and 4 chart edges).
  // At 40 and 50 degrees latitude the parallels need additional geodesics.
  let coords = "[[[0,40],[60,40],[60,50],[0,50],[0,40]]]"
  let query = "{\"type\":\"intersects_polygon\",\"coordinates\":" + coords + "}"
  let result = @moons2.api_shape_query(budget_batch(2, 3999, query))
  assert_true(result.contains("\"error_code\":\"ResourceLimit\""))
  assert_true(
    @moons2.api_shape_query(budget_batch(0, 0, query)).contains("\"ok\":true"),
  )
  let polygon = "{\"type\":\"polygon\",\"coordinates\":" + coords + "}"
  let batch = "{\"shapes\":[" +
    Array::make(128, polygon).join(",") +
    "],\"queries\":[]}"
  assert_true(
    @moons2.api_shape_query(batch).contains("\"error_code\":\"ResourceLimit\""),
  )
}
