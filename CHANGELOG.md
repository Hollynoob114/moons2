# MoonS2 changelog

## 0.1.4

- Use the `UInt64` hash directly for `S2CellId` map keys. Region queries now skip ancestors already checked for the previous cell. [Index changes](https://github.com/Hollynoob114/moons2/commit/5f2a2a8cf69a9d237b3dfdb3887a92e632a6e0a9) · [Coastline measurements](https://github.com/Hollynoob114/moons2/blob/HEAD/scripts/coast/README.md#native-timings)

## 0.1.3

- Use correctly rounded sine and cosine when converting latitude and longitude to a cell. All four targets now select `17fffff` at (0°, 45°) on L12. Recomputing an old seam key from coordinates can select a different cell. Decode saved tokens with `S2CellId::from_token`. [736 exact boundary cases](https://github.com/Hollynoob114/moons2/blob/HEAD/scripts/differential/README.md#what-a-row-means)
- Speed up eager polyline indexing by carrying clipped chord intervals into child cells and registering only new ancestors in Hilbert order. Default L12 construction in the coastline example fell from 261.62 ms to 6.30 ms across two runs on the same machine. [Implementation](https://github.com/Hollynoob114/moons2/blob/HEAD/s2_line_cover.mbt)
- Add a compact L12 configuration to the coastline benchmark. All three MoonS2 configurations retain all 332 event/coastline pairs within 50 km in an independent Google S2 Java scan. [Native timings and verification](https://github.com/Hollynoob114/moons2/blob/HEAD/scripts/coast/README.md#native-timings)

## 0.1.2

- Fix a missed cell at a cap's first contact with an edge or corner. Check the complementary cap before admitting a cell to an interior covering. [Fix 2dda415](https://github.com/Hollynoob114/moons2/commit/2dda415d680e77395274f1ee1ed0686d4748772b) · [Regression cases and 7,920 generated contacts](https://github.com/Hollynoob114/moons2/blob/HEAD/scripts/differential/README.md#cap-contacts)
- Add an offline nearest-coastline example for 1,507 USGS epicenters, with individual point lookup, Google S2 Java answers and four-target verification. [Run the example](https://github.com/Hollynoob114/moons2/blob/HEAD/scripts/coast/README.md)
- Compare native L12 and L0 index construction and warmed queries with Go S2 on the same 4,994 edges. [Measurements and reproduction steps](https://github.com/Hollynoob114/moons2/blob/HEAD/scripts/coast/README.md#native-timings)

## 0.1.1

- Build and test all four targets with MoonBit `1.0.0-rc3+59b6157b9`. An opaque `S2Polyline` keeps its vertices and prefix lengths private and resolves warning 0102.
- Rebuild the WASM-GC and JavaScript engines with rc3, refresh the bundled notices and verify the three recorded search traces against both engines.
- Document the reference checks and show the antimeridian intersection and a live nearest-edge search in Geometry Lab and Index Lab.

## 0.1.0

Use the case-sensitive module name `Hollynoob114/moons2` for installation and imports.

### Geometry and indexing

- Add `S2Polygon::intersection` and the [`polygon_boolean` intersection operation](docs/M3_API_DRAFT.md#polygon_boolean). The [observation example](examples/intersection/main.mbt) clips a swath to a zone with a hole at the antimeridian.
- Preserve meridians at boundary poles in GeoJSON and avoid cancellation in the chart orientation test for small rings.
- Add `S2Polyline` and [`polyline_query`](docs/M3_API_DRAFT.md#polyline_query) for arc length, interpolation, closest-point projection and clipping against spherical polygons with holes. Run the [antimeridian example](examples/route/main.mbt) or check the [Google S2 Java cases](scripts/differential/README.md).

- Improve cell, cap and covering behavior near poles, face boundaries and very small radii. Preserve angular distance near antipodes with `point_to_edge_distance_radians`. See the [geometry audit](docs/M2.md) and [offline reference cases](scripts/differential/README.md).
- Use an adaptive 3D bounding box hierarchy for nearest-edge queries, with a scan for small collections. Set `adaptive=false` to retain fixed-cell traversal. Containment and intersection still use S2 cell coverings. Compare the [measured build and query costs](docs/M2.5.md).
- Expose `find_closest_with_stats` in MoonBit and optional `include_stats` and `include_trace` fields in `shape_query`. Trace requests accept one nearest-edge query and a bounded event count. See the [contract](docs/M4B_TRACE.md) and [replay cases](docs/m4b-trace.json).

### Compatibility

- Replace external `S2Cap` struct literals with `S2Cap::from_center_chord_angle(center, radius)`. The new private field preserves tiny angular radii. To retain that precision, construct a cap with `from_center_angle` and read it with `get_radius()`.
- `S2LatLng::to_point()` maps exact poles to the polar axis. Use `S2CellId::from_lat_lng` for the original cell assignment at seams.
- The `polyline_query` and `polygon_boolean` exports are additive. The four earlier exports keep their signatures. `shape_query` still builds a single index for its batch of up to 256 shapes. `polygon_boolean` returns `UnsupportedOperation` for union, difference and symmetric difference.

### Browser tools

- Keep [Studio](https://hollynoob114.github.io/moons2/) at the site root. Add a bilingual [home page](https://hollynoob114.github.io/moons2/home.html), [benchmark explorer](https://hollynoob114.github.io/moons2/benchmarks.html) and [Index Lab](https://hollynoob114.github.io/moons2/index-lab.html).
- Replay recorded traversal events in Index Lab and compare them with fixed-index and exhaustive queries.
- Inspect route clipping and spherical intersections in [Geometry Lab](https://hollynoob114.github.io/moons2/geometry-lab.html).
- Test polar cells, empty high-level exports and ring orientation directly on serialized GeoJSON.
- Build and verify the browser engines, check all five pages and deploy the tested static files from `main` through GitHub Actions.
