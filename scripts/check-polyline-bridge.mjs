// Check the public JS and WASM-GC exports against a frozen Google S2 Java corpus.
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import * as js from "../web/engine/moons2.js";

const fixtures = readFileSync(new URL("./differential/polyline-reference.jsonl", import.meta.url), "utf8")
  .trimEnd().split("\n").map(line => JSON.parse(line));
assert.equal(fixtures.length, 128);
const { instance } = await WebAssembly.instantiate(
  readFileSync(new URL("../web/engine/moons2.wasm", import.meta.url)), {},
  { builtins: ["js-string"], importedStringConstants: "_" }
);

const radians = Math.PI / 180;
function xyz([lng, lat]) {
  const c = Math.cos(lat * radians);
  return [c * Math.cos(lng * radians), c * Math.sin(lng * radians), Math.sin(lat * radians)];
}
function near(value, reference, context) {
  assert.ok(Number.isFinite(value) && Math.abs(value - reference) <= 2e-13,
    context + ": " + value + " vs " + reference);
}
function position(actual, expected, context) {
  assert.equal(actual.length, 2, context);
  assert.ok(actual.every(Number.isFinite) && Math.abs(actual[0]) <= 180 && Math.abs(actual[1]) <= 90, context);
  // Unit-sphere chords treat -180 and +180 as the same meridian.
  const target = xyz(expected);
  near(Math.hypot(...xyz(actual).map((v, i) => v - target[i])), 0, context);
}

// Reversing a nondegenerate route preserves its footprint and reverses
// the order of the fragments. Use the same paths on both engines.
function checkReversals(query, name) {
  let seed = 71;
  const random = () => (seed = (1664525 * seed + 1013904223) >>> 0) / 4294967296;
  const point = () => [random() * 360 - 180, random() * 180 - 90];
  const clip_polygon = [
    [[159,-50],[-159,-50],[-159,50],[159,50],[159,-50]],
    [[175,-35],[-175,-35],[-175,35],[175,35],[175,-35]],
  ];
  for (let i = 0; i < 3000; i++) {
    const coordinates = Array.from({length: 2 + i % 6}, point);
    const input = {coordinates, point: point(), clip_polygon};
    const a = query(input);
    const b = query({...input, coordinates: coordinates.toReversed()});
    const label = name + " reversal " + i;
    assert.ok(a.ok && b.ok, label);
    near(a.length_radians, b.length_radians, label);
    near(a.nearest.distance_radians, b.nearest.distance_radians, label);
    near(a.nearest.t_line, 1 - b.nearest.t_line, label);
    position(a.nearest.coordinates, b.nearest.coordinates, label);
    assert.equal(a.clips.length, b.clips.length, label);
    for (const [j, c] of a.clips.entries()) {
      const reversed = b.clips.at(-1 - j);
      assert.ok(c.t_start < c.t_end, label);
      near(c.t_start, 1 - reversed.t_end, label);
      near(c.t_end, 1 - reversed.t_start, label);
      assert.equal(c.coordinates.length, reversed.coordinates.length, label);
      for (const [k, p] of c.coordinates.entries()) position(p, reversed.coordinates.at(-1 - k), label);
    }
  }
}

for (const [name, engine] of [["JS", js], ["WASM-GC", instance.exports]]) {
  const query = input => JSON.parse(engine.polyline_query(JSON.stringify(input)));
  let fragments = 0;
  for (const [i, [input, expected]] of fixtures.entries()) {
    const [coordinates, point, interpolate, clip_polygon] = input;
    const [length, sample, projected, distance, edge, local, along, parts] = expected;
    const label = name + " reference " + (i + 1);
    const result = query({coordinates, point, interpolate, clip_polygon});
    assert.equal(result.ok, true, label);
    near(result.length_radians, length, label + " length");
    near(result.length_km / 6371.01, length, label + " km");
    position(result.interpolated, sample, label + " interpolation");
    position(result.nearest.coordinates, projected, label + " projection");
    near(result.nearest.distance_radians, distance, label + " distance");
    assert.equal(result.nearest.edge_id, edge, label + " edge");
    near(result.nearest.t_edge, local, label + " local fraction");
    near(result.nearest.t_line, along, label + " path fraction");
    assert.equal(result.clips.length, parts.length, label + " fragments");
    let end = 0;
    for (const [j, [points, startT, endT]] of parts.entries()) {
      const clip = result.clips[j];
      assert.ok(end <= clip.t_start && clip.t_start < clip.t_end && clip.t_end <= 1, label);
      end = clip.t_end;
      near(clip.t_start, startT, label + " start");
      near(clip.t_end, endT, label + " end");
      assert.equal(clip.coordinates.length, points.length, label + " vertices");
      for (const [k, p] of points.entries()) position(clip.coordinates[k], p, label + " vertex " + k);
      fragments++;
    }
  }
  // Degenerate inputs and open edges have MoonS2-specific semantics.
  const shell = [[-4,-3],[4,-3],[4,3],[-4,3],[-4,-3]];
  const hole = [[-1,0],[1,0],[1,1],[-1,1],[-1,0]];
  const coordinates = [[-4,0],[4,0]];
  const input = {coordinates, clip_polygon: [shell, hole]};
  assert.equal(query(input).clips.length, 1);
  const open = query({...input, boundary: "open"}).clips;
  assert.equal(open.length, 2);
  near(open[0].t_end, 3 / 8, name);
  near(open[1].t_start, 5 / 8, name);
  const empty = query({coordinates: [], point: [0,0], interpolate: 0.5, clip_polygon: []});
  assert.deepEqual(empty, {ok: true, length_radians: 0, length_km: 0, nearest: null, interpolated: null, clips: []});
  assert.deepEqual(query({coordinates: []}), {ok: true, length_radians: 0, length_km: 0});
  const invalid = [
    {coordinates: [[0,0],[180,0]]}, {coordinates: [[0,90],[1,-90]]},
    {coordinates: [[181,0]]}, {coordinates: [[1,2,3]]}, {coordinates: null},
    {coordinates, point: null}, {coordinates, boundary: "semi_open"}, {coordinates, interpolate: "1"},
    {coordinates, clip_polygon: [shell.slice(0,-1)]}, {coordinates, clip_polygon: [hole, shell]},
    {coordinates, clip_polygon: [shell, [[0,0],[1,0],[1,5],[0,0]]]},
    {coordinates, clip_polygon: [shell, hole, hole]},
    {coordinates, clip_polygon: [[[0,0],[2,2],[2,0],[0,2],[0,0]]]},
  ];
  for (const bad of invalid) assert.equal(query(bad).error_code, "InvalidInput", JSON.stringify(bad));
  for (const bad of ["{", '{"coordinates":[[1e999,0]]}', '{"coordinates":[],"interpolate":1e999}']) {
    assert.equal(JSON.parse(engine.polyline_query(bad)).error_code, "InvalidInput");
  }
  const zigzag = Array.from({length: 3000}, (_, i) => [i % 2 ? -6 : 6, 0]);
  // Each interior tangent splits two kept intervals under the open model.
  const tangent = [[0,0],[1,1],[-1,1],[0,0]];
  const ring = Array.from({length: 130}, (_, i) => [
    10 * Math.cos(2 * Math.PI * i / 130), 10 * Math.sin(2 * Math.PI * i / 130),
  ]);
  ring.push(ring[0]);
  const overflow = [
    // The line misses the entire polygon. Work is bounded even without cuts.
    {coordinates: Array.from({length: 4096}, (_, i) => [i % 2 ? -3 : 3, 18]), clip_polygon: [ring]},
    {coordinates: Array(4097).fill([0,0])},
    {coordinates, clip_polygon: [Array(513).fill([0,0])]},
    {coordinates: zigzag, clip_polygon: [shell]},
    {coordinates: zigzag.map(([x]) => [x/2,0]), clip_polygon: [shell, tangent], boundary: "open"},
  ];
  for (const bad of overflow) {
    const result = query(bad);
    assert.equal(result.ok, false);
    assert.equal(result.error_code, "ResourceLimit");
    assert.ok(!("clips" in result));
  }
  checkReversals(query, name);
  console.log(name + ": " + fixtures.length + " reference paths, " + fragments
    + " fragments, 3000 reversals, boundary, validation and budget checks passed");
}
