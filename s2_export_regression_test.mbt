///|
fn audit_export_geometry(token : String) -> Json raise {
  let id = @moons2.S2CellId::from_token(token).unwrap()
  let text = @moons2.cell_to_geojson_feature(@moons2.S2Cell::from_id(id))
  match @json.parse(text) {
    Object(feature) =>
      match feature.get("geometry") {
        Some(Object(_) as geom) => geom
        _ => fail("expected a geometry for \{token}")
      }
    _ => fail("expected a Feature for \{token}")
  }
}

///|
/// Use the test suite's planar reader. A pole on a vertex does not make
/// an entire hemisphere part of the cell.
test "north-pole export keeps 5ac local to its longitude quadrant" {
  let geom = audit_export_geometry("5ac")
  assert_true(geojson_geom_contains_2d(geom, 135.0, 82.86275189869654))
  assert_false(geojson_geom_contains_2d(geom, 0.0, 10.0))
  assert_false(geojson_geom_contains_2d(geom, -135.0, 82.86275189869654))
}

///|
test "south-pole export retains the true centers near the seam" {
  for
    (token, lat) in [("a555", -89.14942183052574), ("a5554", -89.5763359200013)] {
    let geom = audit_export_geometry(token)
    assert_true(geojson_geom_contains_2d(geom, -135.0, lat))
    assert_false(geojson_geom_contains_2d(geom, 0.0, -10.0))
  }
}

///|
fn audit_quad(token : String) -> Array[Json] raise {
  let geom = audit_export_geometry(token)
  match geom {
    Object(g) =>
      match (g.get("type"), g.get("coordinates")) {
        (Some(String("Polygon")), Some(Array([Array(ring)]))) => {
          assert_eq(ring.length(), 5)
          assert_eq(ring[0], ring[4])
          ring
        }
        _ => fail("expected a single quadrilateral for \{token}")
      }
    _ => fail("expected a Polygon")
  }
}

///|
test "small level 27 cell is not exported as null" {
  let ring = audit_quad("2800000000761d4")
  assert_true(geojson_ring_contains_2d(ring, 90.00000028, -44.99990637))
}

///|
fn audit_pair(coord : Json) -> (Double, Double) raise {
  match coord {
    Array([Number(x, ..), Number(y, ..)]) => (x, y)
    _ => fail("expected a pair")
  }
}

///|
/// A convex cell away from the seam should turn left at all four vertices.
/// Local differences avoid subtracting products of nearly equal coordinates.
test "level 27 ring is counterclockwise away from the origin" {
  let ring = audit_quad("7fdf5f62077e29c")
  for i in 0..<4 {
    let (x, y) = audit_pair(ring[i])
    let (u, v) = audit_pair(ring[(i + 1) % 4])
    let (a, b) = audit_pair(ring[(i + 2) % 4])
    assert_true((u - x) * (b - y) > (v - y) * (a - x))
  }
}
