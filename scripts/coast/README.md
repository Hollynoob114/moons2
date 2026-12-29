# Earthquake epicenters and the nearest coastline

[中文示例](../../README_ZH.md#震中与海岸线) · [MoonBit source](main.mbt) · [Native timings](#native-timings) · [Data sources](#data-sources)

How many of the 2024 magnitude 5+ events in the USGS snapshot lie within
50 km of the coastline drawn on a small-scale world map? **324 of 1,507.**
The threshold applies to surface distance from the epicenter to the simplified
Natural Earth linework. Event depth and the location of individual beaches
are outside this calculation.

Run from the repository root with MoonBit `1.0.0-rc3+59b6157b9`. The build
embeds two local TSVs so the example runs offline, including on WASM-GC.

```sh
moon run scripts/coast --target wasm-gc --release
moon run scripts/coast --target wasm-gc --release -- --point 37.4933 137.2491
```

```text
us6000m0xj  46.56 km  coastline 67  segment 27
324 of 1507 epicenters within 50 km of the mapped coastline
L12 tested 20307 of 7525958 point-edge pairs
```

Use `--point LAT LNG` for your own coordinates in degrees. The first event
above projects onto segment 27 of line 67. IDs are zero-based. Segment `k`
joins vertices `k` and `k + 1` by the shorter great-circle arc.
The example multiplies angular distance by `EARTH_RADIUS_METERS` (6,371,010)
and applies the 50 km threshold before rounding the display.

For a different dataset, pass each ordered list of `S2Point` vertices to
`S2Shape::polyline`. Build `S2ShapeIndex::from_shapes` once, keep the mapping
from input order to your feature IDs and reuse `S2ClosestEdgeQuery::new(index)`
for the whole batch. `find_closest_with_stats` returns a hit and traversal
counters. The [library example](../../README.md#moonbit-library-usage) uses
three adjacent segments from line 67.

## Verification

```sh
python -B scripts/coast/verify.py --target all
python -B scripts/coast/benchmark.py --check-csv scripts/coast/native-0.1.2.csv
```

Both checks use the Python 3.10+ standard library. Running all four targets
also requires Node.js and a native C toolchain. Omit `--target all` for WASM-GC
only. The [checker](verify.py) verifies input hashes, ordered event IDs,
the nearest segment, its distance, the batch summary and individual lookup.
It compares L12 and L0 outputs line by line, including search counters.

[Google S2 Java 2.0.0](https://github.com/google/s2-geometry-library-java)
evaluated all 1,507 × 4,994 = 7,525,958 point-edge pairs using
`S2EdgeUtil.getDistance`. The [reference](data/java.tsv) stores the event ID,
minimum and second distance in radians and **every** `line:segment` within
`1e-12 rad` of the minimum. For 617 events only one segment qualifies. For
890, two segments share the minimum. A returned ID must belong to the
accepted set even in a tie. Its distance must agree within `1e-12 rad`.

| Local run | Accepted IDs | Maximum absolute angular error | Edges tested |
| --- | ---: | ---: | ---: |
| MoonS2 L12 and L0, each of WASM-GC, JS, WASM, Native | 1,507/1,507 | 2.22e-16 rad | 20,307 |
| Go S2, Native | 1,507/1,507 | 2.86e-16 rad | — |

MoonS2 tested 0.270% of the exhaustive point-edge pairs, with median 12,
95th percentile 35 and maximum 52 edges per query. These counts measure
work inside the search. The following measurements include elapsed time.

## Native timings

Measured 2026-12-29 on Windows 11 x64, Ryzen 9 7940H, MoonS2 0.1.2,
MoonBit `1.0.0-rc3+59b6157b9` Native release, MSVC 19.44.35229,
Go 1.27.5 (`GOMAXPROCS=1`) and
[Go S2 `060cd74ed0c3`](https://github.com/golang/geo/commit/060cd74ed0c3).
Each entry is the median of 12 runs, followed by the full range.

| Configuration | Index and query object (ms) | Warm mean per query (µs) |
| --- | ---: | ---: |
| MoonS2 default L12 | 261.62 [215.72, 325.24] | 9.00 [7.25, 15.19] |
| MoonS2 L0 | 10.71 [7.47, 22.79] | 8.12 [7.54, 15.52] |
| Go S2 | 3.59 [2.61, 4.78] | 8.78 [6.84, 10.03] |

For a nearest-edge-only index, `cell_level=0` reduced MoonS2's median build
time by **95.9%** here. The default adaptive search uses a separate 3D
bounding-box tree. Region containment and intersection queries also use
cell covers, where a coarser level can increase candidate counts. Go S2
had the lowest build time. Warm times overlap and L0 was faster than Go
in 5 of the 12 paired rounds. [All 36 observations](native-0.1.2.csv)

To measure locally, install Go 1.27.5 and allow the first run to fetch the
[pinned Go module](go/go.mod). Use a new destination for each measurement.

```sh
python -B scripts/coast/benchmark.py --output _build/my-coast.csv
```

The [driver](benchmark.py) checks all three result sets before timing. It
launches a fresh process per observation and cycles through all six launch
orders twice. Both [MoonBit](measure.mbt) and [Go](go/main.go) time index
construction after coordinate conversion. Each warms up for 1,507 top-1
queries, then times 30 passes (45,210 queries). The checksum includes the
warm-up. Parsing, process startup, output and reference checks run outside
the timers. CI checks the archived schedule, counts and sums independently
of runner speed.

## Data sources

The 2026-12-29 snapshot uses UTF-8, LF, tab separators and no header.
The checkout includes all inputs for verification. The USGS catalog can be
revised after retrieval.

- [Natural Earth 1:110m Coastline](https://www.naturalearthdata.com/downloads/110m-physical-vectors/110m-coastline/).
  [Pinned GeoJSON](https://raw.githubusercontent.com/nvkelso/natural-earth-vector/ca96624a56bd078437bca8184e78163e5039ad19/geojson/ne_110m_coastline.geojson)
  SHA-256 `851f581ff5ffb844deed8ae1a9ce22e3c4bb3d74fa342cadb5d8e39b41ae7c3c`.
  [shore.tsv](data/shore.tsv) preserves all 134 LineStrings and 5,128 vertices
  in source order, writing the feature index, latitude and longitude.
  [Natural Earth terms](https://www.naturalearthdata.com/about/terms-of-use/)
- Credit: U.S. Geological Survey. [USGS Earthquake Catalog query](https://earthquake.usgs.gov/fdsnws/event/1/query?format=csv&starttime=2024-01-01&endtime=2025-01-01&minmagnitude=5&orderby=time-asc)
  SHA-256 `92acf2cf5f2893b14cdf13395478ecdfcc80e651c0ef1115ffb1de4bc028a2d3`.
  [events.tsv](data/events.tsv) retains `id`, `latitude` and `longitude` in
  chronological order as returned. The extraction writes coordinates using
  Python's decimal rendering of binary64 values.
  [USGS credits](https://www.usgs.gov/information-policies-and-instructions/copyrights-and-credits)

To regenerate the exhaustive answers, use the [Java 8 jars](../differential/README.md#spherical-polylines)
in a temporary directory `DEPS`. The recorded run used Java 8u461. Use `;` as
the classpath separator on Windows. Last-digit formatting may vary by JDK.

```sh
javac -cp "$DEPS/*" -d "$DEPS" scripts/coast/CoastReference.java
java -cp "$DEPS:$DEPS/*" CoastReference "$DEPS/java.tsv"
git diff --no-index scripts/coast/data/java.tsv "$DEPS/java.tsv"
```
