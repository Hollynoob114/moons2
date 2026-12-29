# MoonS2

**English** · [简体中文](https://github.com/Hollynoob114/moons2/blob/HEAD/README_ZH.md) · [Quick start](#quick-start) · [Coastline case study](#epicenters-and-coastlines) · [Reproduce locally](#reproduce-locally) · [Mooncakes](https://mooncakes.io/docs/Hollynoob114/moons2) · [Changelog](https://github.com/Hollynoob114/moons2/blob/HEAD/CHANGELOG.md)

**Spherical geometry and spatial indexing in pure MoonBit.** MoonS2 implements a subset of Google S2. Clip routes across the date line, intersect polygons with holes or [find the nearest of 4,994 coastline segments to an epicenter](#epicenters-and-coastlines).

## Highlights

- **Four targets** pass [140/140 tests](https://github.com/Hollynoob114/moons2/actions/workflows/ci.yml) each on `moonc 1.0.0-rc3`. WASM-GC, JS, WASM and Native build with zero third-party dependencies.
- **Stable Cell IDs** across all four targets. [736 degree inputs at cube seams and adjacent values](https://github.com/Hollynoob114/moons2/blob/HEAD/scripts/differential/README.md#what-a-row-means) each require one exact L30 token. The tests also cover 2,662 `s2sphere` cases and 2,232 integer-grid checks at cube corners.
- **Exact orientation** uses a floating-point filter → exact dyadic `BigInt` 3×3 determinant → 13-term Simulation of Simplicity (SoS).
- **Route length, projection and clipping** with [`S2Polyline`](#spherical-polylines). [128 Google S2 Java 2.0.0 cases](https://github.com/Hollynoob114/moons2/blob/HEAD/scripts/differential/README.md#spherical-polylines) plus 3,000 seeded reversal checks per engine (JS and WASM-GC).
- **Polygons with holes** via [`S2Polygon::intersection`](#polygon-intersection). Across [177 Google S2 Java cases](https://github.com/Hollynoob114/moons2/blob/HEAD/scripts/differential/README.md#polygon-intersection) the max absolute area error was about `1.11e-15 sr` with [case 19 recomputed at 75 digits](https://github.com/Hollynoob114/moons2/blob/HEAD/scripts/differential/README.md#case-19-area-discrepancy).
- **Nearest-edge search** uses an adaptive 3D BVH with [live event replay](#inspect-a-nearest-edge-search). All [1,507 epicenters](#epicenters-and-coastlines) passed exhaustive Java checks. The [2026-12-17 archive](https://github.com/Hollynoob114/moons2/blob/HEAD/docs/M2.5.md) has 357 rows and 11,424 independently checked answers, with max angular error ≈ `8.47e-16 rad`.

**WASM-GC demos** · [Run all five pages offline](#reproduce-locally) · [Overview](https://hollynoob114.github.io/moons2/home.html?lang=en) · [Geometry Lab](https://hollynoob114.github.io/moons2/geometry-lab.html?lang=en&tool=intersection) · [Index Lab](https://hollynoob114.github.io/moons2/index-lab.html?lang=en&scene=bvh) · [Studio](https://hollynoob114.github.io/moons2/?lang=en) · [Benchmarks](https://hollynoob114.github.io/moons2/benchmarks.html?lang=en)

![Geometry Lab showing the same satellite swath on the globe, a close-up of its exclusion zone and the two parts of the exported GeoJSON](https://raw.githubusercontent.com/Hollynoob114/moons2/HEAD/docs/geometry-lab-en.png)

[Try the ±180° Holed Swath](https://hollynoob114.github.io/moons2/geometry-lab.html?lang=en&tool=intersection). The three views above were captured separately for the same intersection. One region with a hole retains **67.48%** of the swath (`0.029409 sr`). The probe at 180° lies in the hole. GeoJSON splits the region into two pieces at the date line.

## Quick Start

### Install and run

Run this command in an existing MoonBit project. The module name is case-sensitive, including the owner `Hollynoob114`.

```sh
moon add Hollynoob114/moons2@0.1.3
```

To run the examples from source, use MoonBit `1.0.0-rc3+59b6157b9` to match CI.

```sh
git clone https://github.com/Hollynoob114/moons2.git
cd moons2
moon run cmd/main --target wasm-gc
moon run examples/route --target wasm-gc
moon run examples/intersection --target wasm-gc
```

### Epicenters and coastlines

How many 2024 earthquakes of magnitude 5 or greater had epicenters within 50 km of the mapped coast? **324 of 1,507** in the USGS snapshot. MoonS2 searches 4,994 great-circle segments from Natural Earth's 1:110m coastline. The distances describe this simplified map at world scale.

```sh
moon run scripts/coast --target wasm-gc --release
moon run scripts/coast --target wasm-gc --release -- --point 37.4933 137.2491
```

The first event, `us6000m0xj`, is **46.56 km** from segment 27 of coastline 67. Replace the two numbers with any latitude and longitude in degrees. The checkout includes the data for offline use.

Across all four targets, the search tested **20,307 of 7,525,958** possible point-edge pairs. Google S2 Java exhaustively checked the same geometry. All 1,507 segment IDs matched an accepted answer, including 890 ties. Maximum absolute distance error was `2.55e-16 rad`. [Source data, independent answers and verification](https://github.com/Hollynoob114/moons2/blob/HEAD/scripts/coast/README.md)

| Native release on Ryzen 9 7940H | Median build | Warm time per query | 50 km region candidates |
| --- | ---: | ---: | ---: |
| MoonS2 L12, 32 cells per shape (default) | 6.30 ms | 5.08 µs | 711 |
| MoonS2 L12, 8 cells per shape (`--compact`) | 2.99 ms | 5.60 µs | 1,169 |
| MoonS2 L0 (`--faces`) | 0.87 ms | 5.70 µs | 39,167 |
| Go S2 | 3.14 ms | 7.74 µs | — |

Default build time fell from 261.62 ms in 0.1.2 to 6.30 ms in 0.1.3 on the same machine. With `max_cells_per_shape=8`, L12 built faster than Go S2 in 17 of 24 paired rounds. Their timing ranges overlap. [Windows x64, rc3 and Go 1.27.5 protocol and raw timings](https://github.com/Hollynoob114/moons2/blob/HEAD/scripts/coast/README.md#native-timings)

Use `cell_level=0` for a nearest-edge-only index. All three MoonS2 settings produced identical top-1 rows on each target. For region queries, the last column counts candidate coastlines across 1,507 caps. All configurations retained all 332 event/coastline pairs within 50 km. The default leaves the fewest candidates to check.

### MoonBit Library Usage

Add these test imports to the calling package’s `moon.pkg`. Save either or both tests below as `quickstart_test.mbt` and run `moon test quickstart_test.mbt --target wasm-gc` in that directory.

```text
import {
  "Hollynoob114/moons2",
  "moonbitlang/core/json",
} for "test"
```

Take segments 26 through 28 from coastline 67. Segment 27 has local ID 1 in this three-segment sample. Coordinates use `(latitude, longitude)` in degrees.

```mbt check
///|
test "nearest coastline to USGS event us6000m0xj" {
  let vertices = [
    (35.527134, 135.677538),
    (37.304984, 136.723831),
    (36.827391, 137.390612),
    (37.827485, 138.857602),
  ].map(p => @moons2.S2LatLng::from_degrees(p.0, p.1).to_point())
  let coast = @moons2.S2Shape::polyline(vertices).unwrap()
  let index = @moons2.S2ShapeIndex::from_shapes([coast], cell_level=0).unwrap()
  let query = @moons2.S2ClosestEdgeQuery::new(index)
  let p = @moons2.S2LatLng::from_degrees(37.4933, 137.2491).to_point()
  let hit = query.find_closest(p, max_results=1).unwrap()[0]
  let km = hit.distance_radians() * @moons2.EARTH_RADIUS_METERS / 1000.0
  assert_eq(hit.edge_id(), 1)
  assert_true((km - 46.56).abs() < 0.005)
}
```

### Cell tokens and a date-line crossing

```mbt check
///|
test "readme quickstart" {
  // 1. Encode a point into a 64-bit Hilbert S2CellId, decode round-trip, and check neighbors
  let googleplex = @moons2.S2LatLng::from_degrees(37.4220, -122.0841)
  let cell_l15 = @moons2.S2CellId::from_lat_lng(googleplex).parent(15)
  let token = cell_l15.to_token()
  assert_eq(token, "808fba024")
  assert_eq(@moons2.S2CellId::from_token(token), Ok(cell_l15))
  assert_eq(cell_l15.all_neighbors(15).length(), 8)
  let corner_l10 = @moons2.S2CellId::from_face_ij(0, 0, 0).parent(10)
  assert_eq(corner_l10.all_neighbors(10).length(), 7)

  // 2. Cover an antimeridian-crossing Fiji rectangle (176.2E to 177.8W) and parse GeoJSON
  let fiji = @moons2.S2LatLngRect::from_degrees(-20.5, 176.2, -15.2, -177.8)
  let coverer = match
    @moons2.S2RegionCoverer::new(
      @moons2.CovererOptions::default(min_level=4, max_level=12, max_cells=16),
    ) {
    Ok(c) => c
    Err(_) => abort("invalid coverer options")
  }
  let covered_ids = coverer.cover_rect(fiji)
  let union = @moons2.S2CellUnion::from_ids(covered_ids)
  assert_true(
    union.contains_point(
      @moons2.S2LatLng::from_degrees(-18.0, 178.0).to_point(),
    ),
  )
  assert_true(
    union.contains_point(
      @moons2.S2LatLng::from_degrees(-18.0, -179.0).to_point(),
    ),
  )
  let parsed = @json.parse(@moons2.cells_to_geojson(covered_ids))
  match parsed {
    Object(map) => {
      assert_eq(map.get("type"), Some(Json::string("FeatureCollection")))
      match map.get("features") {
        Some(Array(features)) =>
          assert_eq(features.length(), covered_ids.length())
        _ => abort("GeoJSON missing features array")
      }
    }
    _ => abort("GeoJSON root must be an object")
  }
}
```

In [Studio](https://hollynoob114.github.io/moons2/?lang=en), inspect a cell's Hilbert token and neighbors or export a covering to GeoJSON. Try **Fiji** to follow cells across ±180°.

![Studio displaying an S2Cap covering around the North Pole](https://raw.githubusercontent.com/Hollynoob114/moons2/HEAD/docs/studio-en.png)

### Spherical polylines

`S2Polyline` measures a route, interpolates a position by cumulative arc length, projects a point onto the nearest segment and clips the route against a polygon with holes. Run `moon run examples/route --target wasm-gc` for an equatorial route from 174° E to 174° W. Its two monitored sections total 667.17 km out of 1,334.34 km.

MoonBit takes `(latitude, longitude)` pairs in degrees with `S2Polyline::from_lat_lng_degrees`. The [`polyline_query` bridge](https://github.com/Hollynoob114/moons2/blob/HEAD/docs/M3_API_DRAFT.md#polyline_query) uses `[longitude, latitude]`. Both the route and the clipping rings follow short great-circle arcs. Use `closed=false` in MoonBit or `"boundary":"open"` in JSON to omit coincident boundary segments.

### Polygon intersection

Use `a.intersection(b)` in MoonBit or [`polygon_boolean`](https://github.com/Hollynoob114/moons2/blob/HEAD/docs/M3_API_DRAFT.md#polygon_boolean) with `"operation":"intersection"` in JS and WASM-GC. The result contains positive-area faces, including disconnected components and holes. Touching only at an edge or vertex gives an empty polygon. The JSON response includes spherical rings, areas in steradians and a GeoJSON feature for mapping. Union, difference and symmetric difference are pending.

Run `moon run examples/intersection --target wasm-gc` to clip a synthetic satellite swath to a reporting area with a central exclusion. In [Geometry Lab](https://hollynoob114.github.io/moons2/geometry-lab.html?lang=en&tool=intersection), keep the default intersection and try all three equatorial probes. Both 178° E and 178° W fall inside. The point at 180° falls in the hole.

Run `node scripts/check-intersection-bridge.mjs` to compare 1,239 vertices across 204 oriented loops, including 36 holes. The check also swaps the inputs and reverses the winding of the input rings.

### Batch shape queries

Build an `S2ShapeIndex` once with `from_shapes`, or call `api_shape_query` (`shape_query` on the web bridge) with `shapes` and `queries` arrays. Each request builds one index. Shape IDs follow input order starting at 0. Use `[longitude, latitude]` in degrees and close polygon rings by repeating the first position.

- `contains_point` checks direct covers on the point’s ancestor chain. The default `semi_open` model assigns a shared polygon boundary to one side. `open` excludes polygon boundaries. `closed` includes them, point shapes and polyline vertices. Points strictly between polyline vertices do not count. Non-finite or non-unit MoonBit query vectors return no IDs.
- `intersects_polygon` also checks descendants of each query cell. Exact tests account for holes and islands. A polygon entirely inside a hole misses, as do polygons that only touch at a vertex or along an edge.
- `closest_edge` visits the nearer subtree first and tightens the cutoff after finding `max_results` edges. Ties sort by shape ID, then edge ID. Polyline segments follow geodesics. Consecutive antipodes are invalid.

A JSON batch allows 256 shapes and 256 queries, with at most 8,192 positions and 8,000 edges across both arrays. Input counts include closing positions. The limits also apply after polygon edges are subdivided. Each polyline may contain up to 4,096 positions. Over-budget requests return `ResourceLimit`.

Try **Run index demo** on any of the six presets. The crosshair is inside two polygons. The dashed polygon intersects all four shapes, and the highlighted line is the nearest edge. The readout shows its distance in kilometers. Click again to clear the overlay.

### Inspect a nearest-edge search

[Open Index Lab and select Global Uniform first](https://hollynoob114.github.io/moons2/index-lab.html?lang=en&scene=bvh). Set **256** points, **Adaptive** and **Unit Sphere**. Select the last of 22 events. Node N1's lower bound on squared chord distance (`0.5751`) exceeds the best value so far (`0.0941`), so the search skips that subtree.

![Index Lab showing the 3D bounding boxes, the winning point and the final prune_node event](https://raw.githubusercontent.com/Hollynoob114/moons2/HEAD/docs/index-lab-en.png)

The query visits **4 nodes**, tests **11 edges** and prunes **3 subtrees**. Both adaptive and fixed L12 searches return point `#55`. The [event stream](https://github.com/Hollynoob114/moons2/blob/HEAD/docs/M4B_TRACE.md) comes from this query. The archived timings use a separate 5,000-point benchmark.

Set `include_stats: true` for index and search counters. For a single `closest_edge` query, set `include_trace: true` to record traversal events. Both options are off by default. The event limit is 512 by default and accepts 1–2,048 via `max_trace_events`. Check `trace.truncated` for a partial event list and `trace.nodes_complete` for a partial tree. Read final hits from `results`.

The [three replay cases](https://github.com/Hollynoob114/moons2/blob/HEAD/docs/m4b-trace.json) cover a tree, fixed cells and a scan. In the first case the engine tests 4 of 28 edges and prunes one subtree. Run `node scripts/check-adaptive-bridge.mjs` to replay all three on both browser engines.

## Adaptive closest edges

`S2ShapeIndex::new` and `from_shapes` build the nearest-edge structure by default.
The S2 cell level (default 12) and per-shape budget (32) still govern containment,
intersection and candidate covers. Nearest queries use a separate 3D bounding
box tree with one entry per point or short run of edges. Up to 32 points or
16 mixed edges use a scan. Set `adaptive=false` (JSON `"adaptive": false`)
to use M2 cell traversal, even with an explicit level.

```mbt check
///|
test "reuse an adaptive index" {
  let p = @moons2.S2LatLng::from_degrees(23.123, 113.321).to_point()
  let shapes = Array::makei(256, i => {
    let lng = 113.321 + i.to_double() * 0.000001
    @moons2.S2Shape::point(
      @moons2.S2LatLng::from_degrees(23.123, lng).to_point(),
    )
  })
  let index = @moons2.S2ShapeIndex::from_shapes(shapes).unwrap()
  let query = @moons2.S2ClosestEdgeQuery::new(index)
  let (hits, stats) = query.find_closest_with_stats(p).unwrap()
  assert_eq(hits[0].shape_id(), 0)
  assert_true(stats.splits > 0)
  index.add(@moons2.S2Shape::point(p)).unwrap()
  let pair = query.find_closest(p, max_results=2).unwrap()
  assert_eq(pair.map(h => h.shape_id()), [0, 256])
}
```

In the [reproducible benchmark](https://github.com/Hollynoob114/moons2/blob/HEAD/docs/M2.5.md), the 5,000 local points
occupied one L12 bucket. Adaptive top-1 examined 30.84 points per query on
average. JS took 1.221 µs versus 10.977 µs for a specialized chord scan.
Building took 8.917 ms. A 100-point scan still won on both JS and WASM-GC.
Run `node scripts/bench-adaptive.mjs` or add `--check-csv` to verify the
[recorded trials](https://github.com/Hollynoob114/moons2/blob/HEAD/docs/m25-index.csv) including Native.

For the same local points a second run took 0.402 µs per query. The first
run stays in the archive. Reuse matters, especially on Native. With 1,024
queries the local point index cost 7.824 µs per query including the build,
against 4.348 µs for the chord scan. Run `node scripts/test-adaptive-archive.mjs`
to check that the validator rejects corrupted records.

### Numerical boundaries

On all four targets, `(0°, 45°)` gives L12 token `17fffff`. The next larger representable longitude, `45.00000000000001°`, gives `3d55555`. Since 0.1.3 the projection uses correctly rounded sine and cosine from `moonbitlang/core` for the same binary64 angles. Exact XYZ ties retain S2’s axis order (`z`, then `y`, then `x`). For example, `(1, 1, 0)` selects the y face. [Reproduce the boundary checks](https://github.com/Hollynoob114/moons2/blob/HEAD/scripts/differential/README.md#what-a-row-means)

When reading a stored key from an older release, use `S2CellId::from_token`. Recomputing from coordinates at a seam can change the key. For geometry, `S2LatLng::to_point()` maps latitude exactly ±π/2 to the polar axis.

A cap centered along `(6, 3, 0)` with height `0.051316701949486204` reaches the seam at `(1, 1, 0)`. Version 0.1.2 keeps possible edge and corner contacts during exterior covering and checks the complementary cap before accepting an interior cell. [Regression tests and 7,920 generated contacts](https://github.com/Hollynoob114/moons2/blob/HEAD/scripts/differential/README.md#cap-contacts)

For a tiny angular cap, use `S2Cap::from_center_angle` and `get_radius()`. A private field preserves a positive radius even when its square underflows. Use `S2Cap::from_center_chord_angle(center, radius)` for chord inputs. Both public fields remain readable. Run `python -B scripts/audit-adaptive.py` to check that the tests catch injected faults.

## M2 library audit

The [geometry audit](https://github.com/Hollynoob114/moons2/blob/HEAD/docs/M2.md) and [raw results](https://github.com/Hollynoob114/moons2/blob/HEAD/docs/m2-index.csv) separate
index construction from repeated queries. Run `node scripts/bench-index.mjs`
offline for 72 JS and WASM-GC configurations. Each query checks both IDs and
the angular distance against [independent answers](https://github.com/Hollynoob114/moons2/blob/HEAD/scripts/indexbench/reference.mjs).
Use `--check-csv` to verify the saved results. The [geometry tests](https://github.com/Hollynoob114/moons2/blob/HEAD/scripts/differential/README.md)
also cover cube corners, polygon holes, exterior gaps and cap canonicalization.

For distances near antipodes, use `point_to_edge_distance_radians` or
`S2ClosestEdgeQuery::find_closest`. Both preserve angular precision when a
squared chord rounds to 4. The JSON and library queries include hits exactly
at the limit in [0, π] and break ties by shape ID, then edge ID.
A closed cell can receive the same boundary point as its neighbor.
Point lookup keeps its single owning bucket. For extremely small distances
use the angular API as squared chord lengths can underflow.

## WASM-GC bridge measurements

Archived run of `node scripts/bench.mjs` on Node v24.19.0, AMD Ryzen 9 7940H, MoonBit `1.0.0-rc1+3c0520448`. The [engine](https://github.com/Hollynoob114/moons2/blob/HEAD/docs/M4B_TRACE.md) used for these measurements was 304,171 bytes (297.0 KiB, SHA-256 prefix `f125292e9b406a6f`). Each case has 41 timed samples after warmup. Times include the engine call and JSON serialization. Validation, browser parsing and rendering run outside the timed call.

| Workload | Median | P95 | Max | Output & Verification Evidence | Cover Ratio |
| :--- | :---: | :---: | :---: | :--- | :---: |
| `inspect_point` (Googleplex L15 + neighbors) | `0.016 ms` | `0.033 ms` | `0.118 ms` | `token=808fba024` (`F4`, `L15`) | n/a |
| `S2Cap` Beijing 80 km (`max_cells=16`) | `0.508 ms` | `1.129 ms` | `2.729 ms` | `13 cells` / `sound_exterior=true` | `1.68×` |
| `S2Cap` Googleplex 10 km (`max_cells=16`) | `0.571 ms` | `0.912 ms` | `0.985 ms` | `16 cells` / `sound_exterior=true` | `1.61×` |
| `S2LatLngRect` Fiji `±180°` (`max_cells=16`) | `0.346 ms` | `0.615 ms` | `0.859 ms` | `16 cells` / `sound_exterior=true` | `1.39×` |
| `S2Cap` Arctic North Pole 1350 km (`max_cells=24`) | `1.096 ms` | `1.952 ms` | `2.230 ms` | `21 cells` / `sound_exterior=true` | `1.47×` |
| Route Beijing to SF (`240 km` half-width, `max_cells=24`) | `0.905 ms` | `1.692 ms` | `2.095 ms` | `24 cells` / `sound_exterior=true` | `2.14×` |
| `S2Polygon` Ring Harbor with hole (`max_cells=24`) | `0.692 ms` | `1.080 ms` | `1.322 ms` | `18 cells` / `sound_exterior=true` | `1.73×` |
| `S2Cap` Zero-Radius Point Cap (nullable ratio check) | `0.066 ms` | `0.141 ms` | `0.206 ms` | `4 cells` / `sound_exterior=true` | n/a |

## Reproduce locally

For build and pull request guidance, see [Contributing](https://github.com/Hollynoob114/moons2/blob/HEAD/CONTRIBUTING.md).

Use MoonBit `1.0.0-rc3+59b6157b9` and Node 24.19.0. Native builds also need a C toolchain. From the repository root, run `node scripts/serve-web.mjs` to try the checked-in browser engines at [localhost](http://127.0.0.1:4174/). To rebuild on Windows, replace the shell build step with `.\scripts\build-web.ps1`.

All five pages run offline without a backend or CDN. Four run MoonBit locally using WASM-GC or the JavaScript fallback. [Benchmarks](https://hollynoob114.github.io/moons2/benchmarks.html?lang=en) separates build and query times for 357 archived rows and 72 small-set trials from 2026-12-17.

The repository runs 140 tests per target, including the three README examples. The Mooncakes archive contains 134 tests. The six additional tests live in `scripts/differential/`. The coastline and timing checks use the Python 3.10+ standard library. The browser tests start their own servers.

```sh
moon check --deny-warn --target all
moon fmt --check
moon build --target all --release
moon test --target wasm-gc --release
moon test --target js --release
moon test --target wasm --release
moon test --target native --release
python -B scripts/coast/verify.py --target all
python -B scripts/coast/benchmark.py --check-csv scripts/coast/native-0.1.3.csv
moon run cmd/main --target wasm-gc

sh scripts/build-web.sh
moon run examples/route --target wasm-gc
node scripts/check-adaptive-bridge.mjs
node scripts/check-polyline-bridge.mjs
moon run examples/intersection --target wasm-gc
node scripts/check-intersection-bridge.mjs
node scripts/bench-index.mjs --check-csv
node scripts/bench-adaptive.mjs --check-csv
node scripts/test-adaptive-archive.mjs
node scripts/bench.mjs

npm install --no-save playwright@1.65.2
npx --no-install playwright install chromium
node scripts/smoke-studio.mjs
node scripts/test-web-suite.mjs
```

## Architecture

| File / Package | Responsibility | Key Algorithms & Guarantees |
| :--- | :--- | :--- |
| `types.mbt` | Core type contracts & `S2Region` trait | `S1Angle`, `S1ChordAngle`, `R1Interval`, `S1Interval`, `S2Point`, `S2LatLng`, `S2CellId`, `S2Cell`, `S2Cap`, `S2LatLngRect`, `S2Loop`, `S2Polygon`, `S2CellUnion`, `CovererOptions`, `S2Error` |
| `s1.mbt` | 1D angular & circular interval math | Trig-free `S1ChordAngle`, exact `S1Interval` antimeridian wrapping (`[-π, +π]` full, `[+π, -π]` empty) |
| `s2_point.mbt`, `s2_latlng.mbt` | Unit-sphere & geodetic coordinates | Subnormal/overflow-safe `normalize`, floating-point Haversine `get_distance`, IEEE `[-π, +π]` normalization |
| `s2_proj.mbt` | Quadratic cube-sphere projection | `st_to_uv` / `uv_to_st`, 6-face frames (`face_uv_to_xyz`, `get_u_norm`, `get_v_norm`), quadratic S2 level metrics |
| `s2_cell_id.mbt`, `s2_cell.mbt` | 64-bit Hilbert index & cell geometry | 4-bit lookup tables, strict `from_token`, deduplicated same-level `all_neighbors`, face-basis cell distances |
| `s2_predicates.mbt` | Exact spherical predicates | 3-stage triage → dyadic `BigInt` 3×3 det → 13-term SoS, `robust_cross_prod`, `crossing_sign`, L'Huilier + Girard area |
| `s2_cap.mbt`, `s2_rect.mbt` | Caps & antimeridian rectangles | `r² ≥ 2` antipodal cap checks, stable spherical rect area `Δλ · abs(sin φ₂ - sin φ₁)` (`Δλ` in radians) |
| `s2_loop.mbt`, `s2_polygon.mbt` | Spherical loops & nested polygons | `S2Point::origin()` parity, error-padded UV cell checks, nested shell/hole/island forest |
| `s2_cell_union.mbt`, `s2_coverer.mbt` | Cell unions & priority-queue coverer | 4-sibling parent merge, best-first S2 priority heap, budgeted exterior/interior/corridor covering |
| `s2_intersection.mbt`, `s2_intersection_api.mbt` | Polygon intersection | Split short arcs into directed pieces, assemble face boundaries and return `polygon_boolean` results |
| `s2_polyline.mbt`, `s2_polyline_clip.mbt`, `s2_polyline_api.mbt` | Spherical paths | Length, interpolation, projection, clipping and `api_polyline_query` |
| `s2_geojson.mbt`, `s2_api.mbt` | RFC 7946 GeoJSON & Studio JSON API | Antimeridian & polar GeoJSON I/O, strict `api_inspect_point`, `api_cover_query`, and batch `api_shape_query` with sound verification evidence |
| `s2_shape_index.mbt`, `s2_line_cover.mbt`, `s2_edge_tree.mbt`, `s2_edge_search.mbt`, `s2_edge_trace.mbt`, `s2_shape_response.mbt` | Batch spatial index and queries | Stable shape IDs for point, polyline, polygon, containment, intersection, and closest-edge queries |
| `bridge/` | Foreign library (`wasm-gc` / `js`) | `#export_name` bindings (`use-js-builtin-string`), staged & ABI-verified into `web/engine/moons2.{wasm,js}` (`347.7 KiB` WASM) |
| `cmd/main/` | Runnable CLI showcase | Demonstrates token encode & checked decode, verified 7-neighbor corner, Fiji `±180°` covering, Beijing cap, and GeoJSON |
| `web/` | **MoonS2 3D Globe Studio** | Zero-CDN offline 3D/2D canvas observatory, 3 sheets, 64-bit bit inspector, instant `EN / 中文`, validated GeoJSON export |

## Attribution & License

MoonS2's MoonBit source code is an original, clean-room pure-MoonBit implementation inspired by the published algorithms, cube-projection geometry, and spatial indexing design of **Google S2 Geometry** (`https://github.com/google/s2geometry`, Apache License 2.0). No upstream C++, Go, Java, or Rust source code was copied into MoonS2's own `.mbt` sources or wrapped via FFI.

The prebuilt web-engine distribution artifacts (`web/engine/moons2.js` and `web/engine/moons2.wasm`) are compiled with the MoonBit toolchain and statically bundle runtime and standard-library components from `moonbitlang/core` (Apache License 2.0), including Go-derived numeric parsing (`internal/strconv`) and big-integer (`bigint`) components (BSD-3-Clause) as well as fdlibm, V8, musl, FreeBSD msun, and Ryū components. Complete upstream copyright notices, license conditions, and disclaimers are preserved in [NOTICE](./NOTICE), [web/engine/THIRD_PARTY_LICENSES.txt](https://github.com/Hollynoob114/moons2/blob/HEAD/web/engine/THIRD_PARTY_LICENSES.txt), and the header of `web/engine/moons2.js`.

Licensed under the **Apache License 2.0** — see [LICENSE](./LICENSE) and [NOTICE](./NOTICE).
