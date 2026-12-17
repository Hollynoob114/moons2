# MoonS2 changelog

## Unreleased

These changes are available in the repository. The module and browser engines still report `0.1.0`.

### Geometry and indexing

- Improve cell, cap and covering behavior near poles, face boundaries and very small radii. Preserve angular distance near antipodes with `point_to_edge_distance_radians`. See the [geometry audit](docs/M2.md) and [offline reference cases](scripts/differential/README.md).
- Use an adaptive 3D bounding box hierarchy for nearest-edge queries, with a scan for small collections. Set `adaptive=false` to retain fixed-cell traversal. Containment and intersection still use S2 cell coverings. Compare the [measured build and query costs](docs/M2.5.md).
- Expose `find_closest_with_stats` in MoonBit and optional `include_stats` and `include_trace` fields in `shape_query`. Trace requests accept one nearest-edge query and a bounded event count. See the [contract](docs/M4B_TRACE.md) and [replay cases](docs/m4b-trace.json).

### Compatibility

- Replace external `S2Cap` struct literals with `S2Cap::from_center_chord_angle(center, radius)`. The new private field preserves tiny angular radii. To retain that precision, construct a cap with `from_center_angle` and read it with `get_radius()`.
- `S2LatLng::to_point()` maps exact poles to the polar axis. Use `S2CellId::from_lat_lng` for the original cell assignment at seams.
- The four browser exports are unchanged. A JSON request builds a single index for its batch and accepts up to 256 shapes. The [proposed polyline and polygon operations](docs/M3_API_DRAFT.md) remain unimplemented.

### Browser tools

- Keep [Studio](https://hollynoob114.github.io/moons2/) at the site root. Add a bilingual [home page](https://hollynoob114.github.io/moons2/home.html), [benchmark explorer](https://hollynoob114.github.io/moons2/benchmarks.html) and [Index Lab](https://hollynoob114.github.io/moons2/index-lab.html).
- Separate archived timing data from interactive queries. Index Lab illustrates BVH traversal. Use the trace API for actual engine events.
- Build and verify the browser engines, check all four pages and deploy the tested static files from `main` through GitHub Actions.
