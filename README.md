# MoonS2 (`hollynoob114/moons2`)

<p>
  <strong>English</strong> | <a href="./README_ZH.md">简体中文</a>
</p>

**Pure-MoonBit clean-room implementation of core Google S2 spherical geometry — 64-bit Hilbert cell indexing on `S²`, three-stage dyadic + Simulation-of-Simplicity spherical predicates, priority-queue `S2RegionCoverer`, RFC 7946 GeoJSON I/O, and a live 269.9 KiB WebAssembly GC 3D Globe Studio.**

![MoonS2 3D Globe Studio — Observatory Night (Arctic North Pole S2Cap Covering)](./docs/studio-en.png)

---

## Why MoonS2?

Planar map projections distort area, angles, or boundary continuity near the poles and along the `±180°` antimeridian seam. Google S2 projects the unit sphere `S²` onto six cube faces and indexes spherical cells hierarchically along a single 64-bit Hilbert space-filling curve.

**MoonS2** implements this core spherical geometry stack in **MoonBit 1.0** with **zero external third-party dependencies** (`moonbitlang/core` only), compiling warning-free across `wasm-gc`, `js`, `wasm`, and `native`:

1. **64-Bit Hilbert `S2CellId` Indexing (`UInt64`)**: 3-bit cube face (`0..5`) + up to 60-bit Hilbert curve position (`L0..L30`, down to sub-cm² leaf cells) + sentinel LSB, accelerated by 4-bit lookup tables, canonical hex tokens (`to_token` / checked `from_token`), overflow-safe wrap iteration (`advance_wrap`), and cross-face neighbor queries (`edge_neighbors`, `vertex_neighbors`, and deduplicated, sorted same-level `all_neighbors` — returning 4 distinct neighbors for level-0 faces, 7 distinct same-level neighbors for level 1..30 cells incident to the 8 cube corners, and 8 elsewhere).
2. **Quadratic Cube Projection & Cell Metrics**: `st_to_uv` (`(1/3)·(4s² - 1)` for `s ≥ 0.5`, `(1/3)·(1 - 4(1 - s)²)` for `s < 0.5`), inverse `uv_to_st`, right-handed orthonormal 6-face frames, exact/approximate/average area and edge metrics, and trig-free squared chord distances (`S1ChordAngle`).
3. **3-Stage Exact Spherical Predicates**: Fast floating-point triage (`3.6548 · DBL_EPSILON`), exact arbitrary-precision dyadic `BigInt` 3×3 determinant, and deterministic 13-term **Simulation of Simplicity (SoS)** tie-breaking — plus `robust_cross_prod`, `crossing_sign`, `get_intersection`, and hybrid L'Huilier + Girard spherical triangle area (`area` / `signed_area`).
4. **Antimeridian-Safe & Pole-Aware Spatial Regions (`S2Region`)**:
   - `S2Cap`: spherical caps parameterized by center and squared Euclidean chord length `r²` (`r² = 2` is a hemisphere), including `r² ≥ 2` huge caps with antipodal complement checks
   - `S2LatLngRect`: wraps cleanly across the `±180°` antimeridian (`lo > hi` on `S1Interval`) with cancellation-free polar area and centroid formulas
   - `S2Loop` & `S2Polygon`: checked construction rejecting duplicates, antipodal edges, shared/reversed edges, and self-intersections; `S2Point::origin()` parity containment for polar loops and nested shell/hole/island hierarchies
   - `S2CellUnion`: canonical `normalize` (sorting, discarding contained descendants, and recursively merging any four distinct same-level children sharing a common parent) plus `union`, `intersection`, `difference`, and budgeted `denormalize_checked`
5. **Best-First `S2RegionCoverer` & RFC 7946 GeoJSON**: Priority-queue spherical region coverer supporting `min_level`, `max_level`, `level_mod`, `max_cells`, `get_covering_checked`, `get_interior_covering_checked`, `get_fast_covering`, and geodesic `cover_polyline` corridor covering (honoring `min_level` precedence and explicit work/output budgets) — plus antimeridian-cutting, polar-aware RFC 7946 GeoJSON I/O and single-round-trip JSON APIs (`api_inspect_point`, `api_cover_query` with sound exterior/interior verification reporting) and batch `S2ShapeIndex` queries (`api_shape_query` for containment, polygon intersection, and closest edge).
6. **Cartographic Observatory 3D Globe Studio (`web/`)**: Offline-first high-DPI HTML5 Canvas 3D Orthographic Globe + antimeridian-safe 2D Equirectangular Map powered live by `web/engine/moons2.wasm` (`WASM-GC` with honest `MoonBit JS` fallback), featuring 3 cartographic sheets (**Observatory Night**, **Atlantis Cyanotype**, **Atlas Parchment**), 6 curated S2 presets, cover-cell center paths in unsigned S2 ID order (solid on contiguous S2 ranges, dashed across gaps), all 12 cube-face edges, 64-bit `S2CellId` binary bit inspector, instant `EN / 中文` toggle, and validated RFC 7946 GeoJSON export.

---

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
| `s2_geojson.mbt`, `s2_api.mbt` | RFC 7946 GeoJSON & Studio JSON API | Antimeridian & polar GeoJSON I/O, strict `api_inspect_point`, `api_cover_query`, and batch `api_shape_query` with sound verification evidence |
| `s2_shape_index.mbt` | Batch spatial index and queries | Stable shape IDs for point, polyline, polygon, containment, intersection, and closest-edge queries |
| `bridge/` | Foreign library (`wasm-gc` / `js`) | `#export_name` bindings (`use-js-builtin-string`), staged & ABI-verified into `web/engine/moons2.{wasm,js}` (`269.9 KiB` WASM) |
| `cmd/main/` | Runnable CLI showcase | Demonstrates token encode & checked decode, verified 7-neighbor corner, Fiji `±180°` covering, Beijing cap, and GeoJSON |
| `web/` | **MoonS2 3D Globe Studio** | Zero-CDN offline 3D/2D canvas observatory, 3 sheets, 64-bit bit inspector, instant `EN / 中文`, validated GeoJSON export |

---

## WASM-GC Benchmarks

Measured via `node scripts/bench.mjs` on **Node v24.19.0 / AMD Ryzen 9 7940H** with **MoonBit `1.0.0-rc1+3c0520448`** against `web/engine/moons2.wasm` (**269.9 KiB** / 276,423 bytes, `sha256:f05cc7342e4ae55c`, 30 global V8 JIT warmups + 12 per-case warmups + 41 timed samples, every recorded response validated for schema and determinism outside its timed interval). Timings measure the full WASM-GC engine call plus JSON/GeoJSON serialization across the `js-string` bridge (excluding browser JS parsing and Canvas rendering):

| Workload | Median | P95 | Max | Output & Verification Evidence | Cover Ratio |
| :--- | :---: | :---: | :---: | :--- | :---: |
| `inspect_point` (Googleplex L15 + neighbors) | `0.010 ms` | `0.020 ms` | `0.206 ms` | `token=808fba024` (`F4`, `L15`) | n/a |
| `S2Cap` Beijing 80 km (`max_cells=16`) | `0.268 ms` | `0.466 ms` | `0.551 ms` | `13 cells` / `sound_exterior=true` | `1.68×` |
| `S2Cap` Googleplex 10 km (`max_cells=16`) | `0.278 ms` | `0.465 ms` | `0.541 ms` | `16 cells` / `sound_exterior=true` | `1.61×` |
| `S2LatLngRect` Fiji `±180°` (`max_cells=16`) | `0.199 ms` | `0.414 ms` | `0.469 ms` | `16 cells` / `sound_exterior=true` | `1.39×` |
| `S2Cap` Arctic North Pole 1350 km (`max_cells=24`) | `0.617 ms` | `0.953 ms` | `1.446 ms` | `21 cells` / `sound_exterior=true` | `1.47×` |
| Route Beijing to SF (`240 km` half-width, `max_cells=24`) | `0.574 ms` | `0.953 ms` | `1.306 ms` | `24 cells` / `sound_exterior=true` | `2.14×` |
| `S2Polygon` Ring Harbor with hole (`max_cells=24`) | `0.377 ms` | `0.681 ms` | `0.770 ms` | `18 cells` / `sound_exterior=true` | `1.73×` |
| `S2Cap` Zero-Radius Point Cap (nullable ratio check) | `0.053 ms` | `0.066 ms` | `0.303 ms` | `4 cells` / `sound_exterior=true` | n/a |

Observed bridge medians span `0.010 ms` to `0.617 ms` (P95 `0.020 ms` to `0.953 ms`) across these 8 workloads.

---

## Quick Start

### MoonBit Library Usage

Add `"hollynoob114/moons2"` (and `"moonbitlang/core/json"` if parsing GeoJSON output) to your package's `moon.pkg` imports:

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

### Batch shape queries

Build an `S2ShapeIndex` once with `from_shapes`, or call `api_shape_query` (`shape_query` on the web bridge) with `shapes` and `queries` arrays. Each request builds one index. Shape IDs follow input order starting at 0. Use `[longitude, latitude]` in degrees and close polygon rings by repeating the first position.

- `contains_point` checks direct covers on the point’s ancestor chain. The default `semi_open` model assigns a shared polygon boundary to one side. `open` excludes polygon boundaries. `closed` includes them, point shapes and polyline vertices. Points strictly between polyline vertices do not count. Non-finite or non-unit MoonBit query vectors return no IDs.
- `intersects_polygon` also checks descendants of each query cell. Exact tests account for holes and islands. A polygon entirely inside a hole misses, as do polygons that only touch at a vertex or along an edge.
- `closest_edge` visits occupied cells in order of minimum possible distance and tightens the cutoff after finding `max_results` edges. Ties sort by shape ID, then edge ID. Polyline segments follow geodesics. Consecutive antipodes are invalid.

A JSON batch allows 256 shapes and 256 queries, with at most 8,192 positions and 8,000 edges across both arrays. Input counts include closing positions. The limits also apply after polygon edges are subdivided. Each polyline may contain up to 4,096 positions. Over-budget requests return `ResourceLimit`.

Try **Run index demo** on any of the six presets. The crosshair is inside two polygons. The dashed polygon intersects all four shapes, and the highlighted line is the nearest edge. The readout shows its distance in kilometers. Click again to clear the overlay.

### Build, Test, Benchmark & Studio Commands

```bash
# 1. Type-check and format-check all targets with zero warnings
moon check --deny-warn --target all
moon fmt --check

# 2. Run all 65 tests, including the README.mbt.md doctest
# core_test.mbt, regions_test.mbt, coverer_wbtest.mbt, s2_shape_index_test.mbt,
# s2_shape_api_test.mbt, shape_pruning_wbtest.mbt, shape_intersection_test.mbt, shape_budget_test.mbt
moon test --target wasm-gc --release
moon test --target js --release
moon test --target wasm --release
moon test --target native --release

# 3. Run the CLI showcase
moon run cmd/main --target wasm-gc

# 4. Build and ABI-verify web/engine/moons2.wasm & web/engine/moons2.js
sh scripts/build-web.sh        # Windows: .\scripts\build-web.ps1

# 5. Run WASM-GC benchmarks (standalone)
node scripts/bench.mjs

# 6. Run the self-hosted browser end-to-end smoke test (owns its own ephemeral server)
npm install --no-save playwright@1.65.2
npx --no-install playwright install chromium
# If Playwright Chromium fails to launch, the script tries CHROME_PATH, then installed Chrome or Edge.
node scripts/smoke-studio.mjs

# 7. Launch interactive Studio in the foreground (open http://127.0.0.1:4174/)
node scripts/serve-web.mjs
```

---

## Attribution & License

MoonS2's MoonBit source code is an original, clean-room pure-MoonBit implementation inspired by the published algorithms, cube-projection geometry, and spatial indexing design of **Google S2 Geometry** (`https://github.com/google/s2geometry`, Apache License 2.0). No upstream C++, Go, Java, or Rust source code was copied into MoonS2's own `.mbt` sources or wrapped via FFI.

The prebuilt web-engine distribution artifacts (`web/engine/moons2.js` and `web/engine/moons2.wasm`) are compiled with the MoonBit toolchain and statically bundle runtime and standard-library components from `moonbitlang/core` (Apache License 2.0), including Go-derived numeric parsing (`internal/strconv`) and big-integer (`bigint`) components (BSD-3-Clause) as well as fdlibm, V8, musl, FreeBSD msun, and Ryū components. Complete upstream copyright notices, license conditions, and disclaimers are preserved in [NOTICE](./NOTICE), [web/engine/THIRD_PARTY_LICENSES.txt](./web/engine/THIRD_PARTY_LICENSES.txt), and the header of `web/engine/moons2.js`.

Licensed under the **Apache License 2.0** — see [LICENSE](./LICENSE) and [NOTICE](./NOTICE).
