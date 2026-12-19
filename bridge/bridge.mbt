///|
/// Exported JS ESM & WASM-GC bridge for the MoonS2 interactive 3D Globe Studio.

///|
#export_name("version")
pub fn version() -> String {
  @moons2.version()
}

///|
#export_name("inspect_point")
pub fn inspect_point(lat : Double, lng : Double, level : Int32) -> String {
  @moons2.api_inspect_point(lat, lng, level)
}

///|
#export_name("cover_query")
pub fn cover_query(req_json : String) -> String {
  @moons2.api_cover_query(req_json)
}

///|
/// Batch shape-index query endpoint used by CLI and Studio integrations.
#export_name("shape_query")
pub fn shape_query(req_json : String) -> String {
  @moons2.api_shape_query(req_json)
}

///|
#export_name("polyline_query")
pub fn polyline_query(req_json : String) -> String {
  @moons2.api_polyline_query(req_json)
}

///|
#export_name("polygon_boolean")
pub fn polygon_boolean(req_json : String) -> String {
  @moons2.api_polygon_boolean(req_json)
}
