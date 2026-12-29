# Offline geometry reference data

## Spherical polylines

Run `node scripts/check-polyline-bridge.mjs` from the repository root. The
[128 frozen cases](polyline-reference.jsonl) use [Google S2 Java 2.0.0](https://github.com/google/s2-geometry-library-java)
(Apache-2.0). The generator uses the public `S2Polyline` methods and
`S2Polygon.intersectWithPolyline`. No Java code or dependencies are included
in the MoonBit library or browser engines.

Each line contains `[input, expected]`. Input consists of vertices, a query
point, an interpolation fraction and closed rings. Expected fields are
length, interpolation, projection, distance, edge index, edge fraction,
route fraction and a list of `[vertices, start, end]` clips. The generator
covers 64 regional routes through a shell with a hole, 32 global routes and
16 pairs of antimeridian and polar routes. The 189 resulting fragments are
checked in order. Counts and indices must match exactly. Unit-sphere chord
errors, radian errors and fraction errors must be at most `2e-13`.

Coincident arcs, tangencies, repeated vertices and empty paths use MoonS2
semantics. They have separate tests. The 3,000 seeded route reversals per
engine check a symmetry property and do not add to the reference count.

To regenerate, use a Java 8 JDK with these Maven Central jars in a temporary
classpath directory under `$DEPS` (set the variable to its absolute path).

- `com.google.geometry:s2-geometry:2.0.0`
- `com.google.guava:guava:25.1-jre`
- `com.google.code.findbugs:jsr305:3.0.2`

```sh
javac -cp "$DEPS/*" -d "$DEPS" scripts/differential/PolylineReference.java
java -cp "$DEPS:$DEPS/*" PolylineReference > "$DEPS/polyline-reference.jsonl"
cmp "$DEPS/polyline-reference.jsonl" scripts/differential/polyline-reference.jsonl
```

Use `;` as the classpath separator on Windows. The checked-in file used
Java 8u461 on Windows x64. Last-digit formatting can vary with the JDK.

## Polygon intersection

Run `node scripts/check-intersection-bridge.mjs`. The same Maven dependencies
as the polyline generator are sufficient for [IntersectionReference.java](IntersectionReference.java).

```sh
javac -cp "$DEPS/*" -d "$DEPS" scripts/differential/IntersectionReference.java
java -cp "$DEPS:$DEPS/*" IntersectionReference > "$DEPS/intersection-reference.jsonl"
cmp "$DEPS/intersection-reference.jsonl" scripts/differential/intersection-reference.jsonl
```

The [177 cases](intersection-reference.jsonl) contain two input ring arrays,
three areas (left, right, intersection) and a list of oriented output loops
from Google S2 Java 2.0.0 `S2Polygon.initToIntersection`. Each reference loop
consists of its depth and its vertices without a repeated closing coordinate.
The first 144 cases use seeded angular offsets, including concave rings,
holes, both poles and the antimeridian. The remaining cases exercise split
components, two separate holes and a hole across the antimeridian.

The test matches 1,239 vertices across 204 loops, including 36 holes.
It allows cyclic rotation of a ring, checks direction and depth, and requires
the same spherical ring sequence after swapping operands or reversing input
winding. Absolute area error in steradians and vertex chord error are capped
at `2e-13`. The boundary, tiny-ring, chart and resource tests are separate
from this external count.

### Case 19 area discrepancy

The raw Java result is retained unmodified. For case 19, `getArea()` returns
`0.0037708426014048477` sr. Triangulating its own 16 exported vertices gives
`0.003770842612129249` sr. The independent [75-digit calculation](check-intersection-area.py)
uses the original decimal inputs and enumerates both intersections of the
great circles for every pair of edges. It keeps directions lying on both
short arcs. The reference supplies the cyclic order. Each vertex must match
a recomputed candidate to within `1e-14` in chord distance.

The resulting area is `0.003770842612129255` sr. The check pins the Java
value and uses the recomputed area for this one field. All original vertex
and topology checks still apply. To repeat the extra calculation in an
isolated Python environment, install `mpmath==1.3.0` and run
`python -B scripts/differential/check-intersection-area.py`. The normal
Node checks and the MoonBit module have no dependency on Python or Java.

## Cap contacts

The [public regression tests](../../cap_contact_test.mbt) cover all 24 directed
face crossings and check the assigned leaf as well as cells on the far side
of each seam. In [0.1.1](https://github.com/Hollynoob114/moons2/blob/v0.1.1/s2_cap.mbt)
the direction `(6, 3, 0)` and height `0.051316701949486204` lost face 1.
The exact threshold at `(1, 1, 0)` is `1 - 3/sqrt(10)`. Squaring the rounded
plane distance gave `0.20000000000000004` against `0.2`, pruning a face
containing a point the cap accepted. Version 0.1.2 bounds uncertainty before
squaring and retests corners with the short chord of a large cap's complement.

```sh
moon test cap_contact_test.mbt --target wasm-gc --release
python -B scripts/differential/check-cap-contacts.py --target all
```

The optional [sweep](check-cap-contacts.py) uses the [rebuild environment](#rebuild).
It draws cell planes and raw vertices from `s2sphere` and computes its own
contact heights at 80 decimal digits. The 7,920 witnesses use 90 cell draws
at each of 11 levels, with one vertex and one edge point per side. The center
coordinates are rounded to binary64 before the high-precision calculation.
Each witness requires three outcomes.

- An upward-rounded height must retain the cell for exterior covering.
- A downward-rounded antipodal height must reject full containment.
- A shorter cap that misses a supporting plane must reject the cell.

CI runs the sweep on WASM-GC and the public regressions on all four targets.
The sweep generates a temporary MoonBit module and leaves the frozen vectors intact.

## M2 offline reference corpus

Run `moon test scripts/differential --target wasm-gc --release` from the
repository root, or use the normal full suite on each target. The generated
MoonBit test data is checked in. Neither Python nor the network is used by
the tests. The module contains no runtime dependencies on these tools.

## Rebuild

Use CPython 3.13.9 on Windows x64 with
[s2sphere 0.2.5](https://pypi.org/project/s2sphere/0.2.5/) and future 1.0.0
in an isolated environment. With those wheels already available, all commands
can run offline.

```sh
python -m pip install --no-index --find-links /path/to/wheels s2sphere==0.2.5 future==1.0.0
python -B scripts/differential/generate.py --check
# Only to intentionally regenerate the checked-in file
python -B scripts/differential/generate.py
```

The generator never imports or runs MoonS2. Reference data has LF endings.
The checked-in file SHA-256 is
`be1d2a20b66ae84ea576c0ef7ca361d6841ef28fd2e27a38e0c199b354d17599`.
The original cells, polygons and caps still form the byte-identical prefix
with SHA-256 `e9384cacf022b852555b23b5b5fcdc1c8750939d15ee8fc864e78529b6223e81`.
Changing Python's math library can change the last bits. Investigate a failed
byte comparison before accepting a regenerated file. The frozen data uses
binary64 hex for the five cell input scalars to eliminate decimal parser drift.

## What a row means

* **Cells** — latitude, longitude, level, x, y, z, token, possible alternate
  token or `-`, four ordered edge tokens, then sorted unique all-neighbor
  tokens. Seed 1217 interleaves 2,200 uniform degree pairs and levels.
  The next 462 rows sample a 7 × 11 × 6 grid, including the poles,
  ±180° and face seams. Each of the 2,662 rows counts once. The oracle uses
  s2sphere's point projection, parent and neighbor functions. Given the
  frozen XYZ there is zero token tolerance, including at ties. This also
  fixes the cell whose neighbors are checked. For the degree path the
  Euclidean XYZ residual must be at most 2e-15. Only grid rows where the two
  dominant absolute components differ by at most 2^-52 may additionally
  select the incident face obtained by moving the other component one
  binary64 step past the largest. No arbitrary adjacent-cell tolerance.
  At (45°, 0°), level 0, the frozen x and z are both
  `3fe6a09e667f3bcd` and give token `5`. The rounded degree projection gives
  token `1`. Exactly 72 rows differ from the frozen XYZ projection on each
  target. The seam fixture below requires the specific leaf for each
  degree pair in this grid.
* **Degree seams** — 23 latitudes × 32 longitudes give 736 exact L30
  tokens, including both signs of the cube corners, the antimeridian,
  the poles and the adjacent representable degrees on either side of 45°.
  The generator converts degrees to binary64 radians first, evaluates
  sine and cosine by Taylor series at 100 decimal digits, then rounds
  each to binary64 before multiplying coordinates. `s2sphere` converts
  those XYZ values to a leaf. Both `from_lat_lng(ll)` and
  `from_point(ll.to_point())` must equal that one leaf on all four targets.
  At latitude zero, longitude 45° gives L12 `17fffff` and the next larger
  binary64 longitude gives `3d55555`. An exact XYZ tie `(1, 1, 0)` also gives
  `3d55555`. The packaged JS and WASM-GC bridges check these degree
  transitions through `inspect_point`.
* **Cube corners** — [integer grid tests](grid_test.mbt) independently
  rotate and encode Hilbert coordinates. At each of the four vertices
  enumerate incident face grids. Two consecutive shared vertices identify
  the ordered edge neighbor. Union the vertex sets for all neighbors.
  The eight signed corners, three binary64 magnitudes around 1 for each
  of x and y and 31 levels give 2,232 checks. At (1,1,1) L30, cell
  `4000000000000001` has seven neighbors. s2sphere 0.2.5 incorrectly adds
  `3ffffffffffffff7`. See the [upstream projection clamp](https://github.com/google/s2geometry/blob/v0.12.0/src/s2/s2cell_id.cc#L440-L456).
  Use the grid for high-level corner neighbors when expanding the corpus.
* **Polygons** — area in steradians, two four-vertex rings as latitude and
  longitude pairs, then repeated (latitude, longitude, membership, leaf token).
  The first case transcribes the two rectangles and five labeled points from
  [Google S2 v0.12.0, s2polygon_test.cc, lines 2130–2167](https://github.com/google/s2geometry/blob/v0.12.0/src/s2/s2polygon_test.cc#L2130-L2167)
  (Google, Apache-2.0). The hole comes first. For 15 more cases, the inverse
  gnomonic chart projects centered squares to great-circle polygons. On the
  chart the integer condition `2 < max(abs(x),abs(y)) < 7` gives exact
  membership. No probe lies on a boundary. Both polar regions and the
  antimeridian are included. Independent s2sphere triangle areas are summed
  per convex ring and subtracted. The centered chart cases also require
  agreement within 1e-14 sr with the rectangular solid angle
  `4 atan2(t², sqrt(1+2t²))` per square of half-width t at unit distance,
  differenced for the hole. MoonS2 must match within 2e-14 sr absolute.
  All 305 classifications are exact. The independent leaf tokens also
  test exterior and interior polygon covers at the probes.
  [Cell-level checks](rectangle_test.mbt) independently partition the six
  faces using Hilbert intervals, reconstruct quadrilateral vertices on an
  integer grid and test inward half-spaces. Every exterior gap must be
  separated from the shell or contained in the hole. Interior cells must
  be inside the shell and separated from the hole. Exterior cells cannot
  lie wholly in the hole or be separated from the shell. Positive proofs
  of separation and strict containment require a dot-product margin above
  1e-13 for these fixtures. They each admit nonempty interior covers.
* **Caps** — center latitude and longitude, angular radius in degrees,
  minimum level, maximum level, level step, budget, hit count H, then H
  intersecting finest-level tokens followed by the allowable interior
  tokens at all permitted levels. Starting from six faces, the generator
  prunes subtrees with s2sphere `Cap.may_intersect` and tests `Cap.contains`.
  The exterior union must cover every finest-level hit and each output
  cell must contain a hit. Every interior cell must belong to the allowed
  set. Both outputs must be valid, sorted, disjoint and respect the level
  constraints. For excess exterior cells, distinct minimum-level ancestors
  are required. Reject every group of `4^level_mod` siblings whose common
  parent is on the allowed level sequence. See [IsCanonical](https://github.com/google/s2geometry/blob/v0.12.0/src/s2/s2region_coverer.h#L210-L224).
  In addition to the original 18 cases, six caps each get two budgets
  (min 2, max 5, step 2, budget 1 and min 3, max 5, step 1, budget 2).
  Both require excess exterior cells. In the first case L4 is the last
  allowed level and L5 hits still constrain the union. No exact covering
  list, interior count or optimization heuristic is pinned.

Google S2's published classifications are static fixtures. Its C++ library
was not executed locally. The analytic chart argument
applies to the constructed squares. The cap check exhausts level 5 with
subtree pruning. The cell-level polygon argument is restricted to the
strictly nested convex fixtures. It does not cover arbitrary concave rings.
