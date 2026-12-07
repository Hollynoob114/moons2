# MoonS2 (`hollynoob114/moons2`)

<p>
  <strong>English</strong> | <a href="./README_ZH.md">简体中文</a>
</p>

**Pure-MoonBit clean-room implementation of Google S2 Spherical Geometry — 64-bit Hilbert cell indexing on `S²`, exact dyadic + Simulation-of-Simplicity spherical predicates, priority-queue `S2RegionCoverer`, RFC 7946 GeoJSON I/O, and a live 164 KiB WebAssembly GC 3D Globe Studio.**

![MoonS2 3D Globe Studio — Observatory Night (Arctic North Pole S2Cap Covering)](./docs/studio-en.png)

---

## Why MoonS2?

Planar GIS libraries break at the poles, tear across the `±180°` International Date Line, and distort area across latitudes. Google S2 projects the unit sphere `S²` onto six cube faces and indexes every point hierarchically along a single 64-bit space-filling Hilbert curve.

**MoonS2** brings the full S2 geometry kernel to **MoonBit 1.0** with **zero external dependencies** (standard `moonbitlang/core` only), compiling warning-free across `wasm-gc`, `js`, `wasm`, and `native`:

1. **64-Bit Hilbert `S2CellId` Indexing (`UInt64`)**: 3-bit cube face (`0..5`) + up to 60-bit Hilbert curve position (`L0..L30`, down to sub-cm² leaf cells) + sentinel LSB, accelerated by 4-bit Hilbert lookup tables, canonical hex tokens (`to_token` / checked `from_token`), overflow-safe wrap iteration (`advance_wrap`), and cross-face `edge_neighbors` / `vertex_neighbors` / `all_neighbors` (7 neighbors at the 8 cube corners, 8 elsewhere).
2. **Exact Quadratic Cube Projection & Cell Metrics**: `st_to_uv` (`(1/3)·(4s² - 1)` for `s ≥ 0.5`, `(1/3)·(1 - 4(1 - s)²)` for `s < 0.5`), inverse `uv_to_st`, right-handed orthonormal 6-face frames, exact/approximate/average area and edge metrics, and chord-distance queries (`S1ChordAngle`, trig-free `sin²` / `cos` / `add` / `sub`).
3. **3-Stage Exact Spherical Predicates**: Fast floating-point triage (`3.6548 · DBL_EPSILON`), exact arbitrary-precision dyadic `BigInt` 3×3 determinant, and deterministic 13-term **Simulation of Simplicity (SoS)** tie-breaking — plus `robust_cross_prod`, `crossing_sign`, `get_intersection`, and hybrid L'Huilier + Girard spherical triangle area (`area` / `signed_area`).
4. **Antimeridian-Safe & Pole-Aware Spatial Regions (`S2Region`)**:
   - `S2Cap`: spherical disks including `r² ≥ 2` huge caps with antipodal exclusion
   - `S2LatLngRect`: wraps cleanly across `±180°` (`lo > hi` on `S1Interval`)
   - `S2Loop` & `S2Polygon`: checked construction rejecting duplicates, antipodal edges, and self-intersections; `S2Point::origin()` parity containment handling polar loops and nested shell/hole/island hierarchies
   - `S2CellUnion`: canonical `normalize` (sort + discard contained + recursive 4-sibling parent merge `(a ^ b ^ c) == d`) and exact `union` / `intersection` / `difference`
5. **Best-First `S2RegionCoverer` & RFC 7946 GeoJSON**: Exact Google S2 priority-queue coverer supporting `min_level`, `max_level`, `level_mod`, `max_cells`, `get_covering`, `get_interior_covering`, and geodesic `cover_polyline` corridor covering — plus antimeridian-splitting GeoJSON export/parsing and single-round-trip JSON APIs (`api_inspect_point`, `api_cover_query`).
6. **Cartographic Observatory 3D Globe Studio (`web/`)**: Offline-first high-DPI HTML5 Canvas 3D Orthographic Globe + antimeridian-safe 2D Equirectangular Map powered live by `web/engine/moons2.wasm` (`WASM-GC`), featuring 3 switchable cartographic sheets (**Observatory Night**, **Atlantis Cyanotype**, **Atlas Parchment**), 6 curated S2 presets, animated Hilbert curve, 6-face cube boundary overlay, 64-bit `S2CellId` binary bit inspector, instant `EN / 中文` switch, and one-click RFC 7946 GeoJSON export.

---

## Architecture

| File / Package | Responsibility | Key Algorithms & Guarantees |
| :--- | :--- | :--- |
| `types.mbt` | Core type contracts & `S2Region` trait | `S1Angle`, `S1ChordAngle`, `R1Interval`, `S1Interval`, `S2Point`, `S2LatLng`, `S2CellId`, `S2Cell`, `S2Cap`, `S2LatLngRect`, `S2Loop`, `S2Polygon`, `S2CellUnion`, `CovererOptions`, `S2Error` |
| `s1.mbt` | 1D angular & circular interval math | Trig-free `S1ChordAngle`, exact `S1Interval` antimeridian wrapping (`[-π, +π]` full, `[+π, -π]` empty) |
| `s2_point.mbt`, `s2_latlng.mbt` | Unit-sphere & geodetic coordinates | Subnormal/overflow-safe `normalize`, exact Haversine `get_distance`, IEEE `[-π, +π]` normalization |
| `s2_proj.mbt` | Quadratic cube-sphere projection | `st_to_uv` / `uv_to_st`, 6-face frames (`face_uv_to_xyz`, `get_u_norm`, `get_v_norm`), official S2 level metrics |
| `s2_cell_id.mbt`, `s2_cell.mbt` | 64-bit Hilbert index & cell geometry | 4-bit lookup tables, strict `from_token`, cross-face `all_neighbors` (7 at cube corners), exact face-basis distances |
| `s2_predicates.mbt` | Exact spherical predicates | 3-stage triage → dyadic `BigInt` 3×3 det → 13-term SoS, `robust_cross_prod`, `crossing_sign`, L'Huilier + Girard area |
| `s2_cap.mbt`, `s2_rect.mbt` | Caps & antimeridian rectangles | `r² ≥ 2` antipodal cap exclusion, exact spherical rectangle area `Δλ · |sin φ₂ - sin φ₁|` |
| `s2_loop.mbt`, `s2_polygon.mbt` | Spherical loops & nested polygons | `S2Point::origin()` parity containment, self-intersection rejection, nested shell/hole/island forest |
| `s2_cell_union.mbt`, `s2_coverer.mbt` | Cell unions & priority-queue coverer | Recursive 4-sibling merge, best-first S2 priority heap, interior & corridor covering |
| `s2_geojson.mbt`, `s2_api.mbt` | RFC 7946 GeoJSON & Studio JSON API | Antimeridian-splitting GeoJSON I/O, `api_inspect_point`, `api_cover_query` with live `containment_verified` |
| `bridge/` | Foreign library (`wasm-gc` / `js`) | `#export_name` bindings using `use-js-builtin-string`, compiling to `web/engine/moons2.wasm` (`164.4 KiB`) |
| `cmd/main/` | Runnable CLI showcase | Demonstrates tokens, 7-neighbor cube corners, Fiji `±180°` covering, Beijing cap, and GeoJSON export |
| `web/` | **MoonS2 3D Globe Studio** | Zero-CDN offline 3D/2D canvas observatory, 3 sheets, 64-bit bit inspector, instant `EN / 中文`, GeoJSON export |

---

## WASM-GC Benchmarks

Measured via `node scripts/bench.mjs` on **Node v24.19.0 / AMD Ryzen 9 7940H** against `web/engine/moons2.wasm` (**164.4 KiB** / 168,313 bytes release WASM-GC binary, 30 global V8 JIT warmups + 12 per-case warmups + 41 timed samples, including full JSON + GeoJSON serialization across the `js-string` bridge):

| Workload | Median | P95 | Output & Verification | Cover Ratio |
| :--- | :---: | :---: | :--- | :---: |
| `inspect_point` (Googleplex L15 + neighbors) | `0.026 ms` | `0.029 ms` | `token=808fba024` (`F4`, `L15`) | n/a |
| `S2Cap` Beijing 80 km (`max_cells=16`) | `0.156 ms` | `0.298 ms` | `13 cells` / `verified=true` | `1.68×` |
| `S2Cap` Googleplex 10 km (`max_cells=16`) | `0.187 ms` | `0.385 ms` | `16 cells` / `verified=true` | `1.61×` |
| `S2LatLngRect` Fiji `±180°` (`max_cells=16`) | `0.175 ms` | `0.328 ms` | `16 cells` / `verified=true` | `1.39×` |
| `S2Cap` Arctic North Pole 1350 km (`max_cells=24`) | `0.231 ms` | `0.502 ms` | `21 cells` / `verified=true` | `1.47×` |
| Great-Circle Route Beijing to SF (`240 km` corridor) | `0.291 ms` | `0.554 ms` | `24 cells` / `verified=true` | `2.14×` |
| `S2Polygon` Ring Harbor with hole (`max_cells=24`) | `0.698 ms` | `0.899 ms` | `18 cells` / `verified=true` | `1.73×` |

All workloads finish well under `1 ms` (over 18× faster than a `16.7 ms` 60 Hz frame budget).

---

## Quick Start

### MoonBit Library Usage

```moonbit check
///|
test "readme quickstart" {
  // 1. Index a point into a 64-bit Hilbert S2CellId and inspect its neighbors
  let googleplex = @moons2.S2LatLng::from_degrees(37.4220, -122.0841)
  let cell_l15 = @moons2.S2CellId::from_lat_lng(googleplex).parent(15)
  assert_eq(cell_l15.to_token(), "808fba024")
  assert_eq(cell_l15.all_neighbors(15).length(), 8)

  // 2. Cover an antimeridian-crossing Fiji rectangle (176.2E to 177.8W)
  let fiji = @moons2.S2LatLngRect::from_degrees(-20.5, 176.2, -15.2, -177.8)
  let coverer = match
    @moons2.S2RegionCoverer::new(
      @moons2.CovererOptions::default(min_level=4, max_level=12, max_cells=16),
    ) {
    Ok(c) => c
    Err(_) => @moons2.S2RegionCoverer::default()
  }
  let covered_ids = coverer.cover_rect(fiji)
  let union = @moons2.S2CellUnion::from_ids(covered_ids)
  assert_true(union.contains_point(fiji.center().to_point()))
  assert_true(
    @moons2.cells_to_geojson(covered_ids).contains("FeatureCollection"),
  )
}
```

### Build, Test & Run the 3D Globe Studio

```bash
# Type-check all targets with zero warnings
moon check --deny-warn --target all
moon fmt --check

# Run the full test suite across WASM-GC, JS, WASM, and Native
moon test --target wasm-gc --release
moon test --target js --release
moon test --target wasm --release
moon test --target native --release

# Run the CLI showcase
moon run cmd/main --target wasm-gc

# Build web/engine/moons2.wasm & web/engine/moons2.js and launch Studio
./scripts/build-web.sh        # Windows: .\scripts\build-web.ps1
node scripts/serve-web.mjs    # Open http://127.0.0.1:4174/

# Run WASM-GC benchmarks and browser end-to-end smoke test
node scripts/bench.mjs
node scripts/smoke-studio.mjs
```

---

## Attribution & License

MoonS2 is an original, clean-room pure-MoonBit implementation inspired by the published algorithms, cube-projection geometry, and spatial indexing design of **Google S2 Geometry** (`https://github.com/google/s2geometry`, Apache License 2.0). No upstream C++, Go, Java, or Rust source code was copied or wrapped via FFI.

Licensed under the **Apache License 2.0** — see [LICENSE](./LICENSE).
