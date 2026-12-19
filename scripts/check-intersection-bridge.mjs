// Exercise polygon_boolean on the actual release artifacts without the UI.
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import * as js from "../web/engine/moons2.js";

const fixtures = readFileSync(new URL("./differential/intersection-reference.jsonl", import.meta.url), "utf8")
  .trimEnd().split("\n").map(row => JSON.parse(row));
assert.equal(fixtures.length, 177);
const { instance } = await WebAssembly.instantiate(
  readFileSync(new URL("../web/engine/moons2.wasm", import.meta.url)), {},
  { builtins: ["js-string"], importedStringConstants: "_" }
);

const rad = Math.PI / 180;
function xyz([lng, lat]) {
  const c = Math.cos(lat * rad);
  return [c * Math.cos(lng * rad), c * Math.sin(lng * rad), Math.sin(lat * rad)];
}
function chord(p, q) {
  const a = xyz(p), b = xyz(q);
  return Math.hypot(a[0] - b[0], a[1] - b[1], a[2] - b[2]);
}
function sameRing(points, expected) {
  return points.length === expected.length && points.some((p, start) =>
    chord(p, expected[0]) <= 2e-13 &&
    expected.every((q, j) => chord(q, points[(start + j) % points.length]) <= 2e-13));
}
function validPosition(p) {
  return p.length === 2 && p.every(Number.isFinite) && Math.abs(p[0]) <= 180 && Math.abs(p[1]) <= 90;
}
function chartPolygons(result) {
  assert.equal(result.geojson.type, "Feature");
  const g = result.geojson.geometry;
  if (!result.polygons.length) {
    assert.equal(g, null);
    return [];
  }
  assert.ok(g && ["Polygon", "MultiPolygon"].includes(g.type));
  return g.type === "Polygon" ? [g.coordinates] : g.coordinates;
}
function checkChart(result, label) {
  const polys = chartPolygons(result);
  assert.ok(polys.length >= result.polygons.length, label);
  for (const poly of polys) {
    assert.ok(poly.length, label);
    for (const [index, ring] of poly.entries()) {
      assert.ok(ring.length >= 4 && ring.every(validPosition), label);
      assert.deepEqual(ring[0], ring.at(-1), label);
      const [u, v] = ring[0];
      let twiceArea = 0;
      for (let i = 1; i < ring.length; ++i) {
        const [a, b] = ring[i-1], [c, d] = ring[i];
        twiceArea += (a-u)*(d-v) - (b-v)*(c-u);
        // A polar chart closure can run along the full map edge.
        assert.ok(Math.abs(c-a) <= 180 + 1e-10 || (Math.abs(b) === 90 && b === d), label);
      }
      assert.ok(index === 0 ? twiceArea > 0 : twiceArea < 0, label);
    }
  }
}
function inChart(result, x, y) {
  return chartPolygons(result).some(poly => {
    let inside = false;
    for (const ring of poly) {
      for (let i = 1; i < ring.length; ++i) {
        const [a, b] = ring[i - 1], [c, d] = ring[i];
        if ((b > y) !== (d > y) && x < a + (c - a) * (y - b) / (d - b)) inside = !inside;
      }
    }
    return inside;
  });
}

function checkFixtures(name, run) {
  let vertices = 0, loops = 0, holes = 0, maxError = 0;
  for (const [i, [a, b, areas, reference]] of fixtures.entries()) {
    const label = name + " intersection case " + (i + 1);
    const r = run(a,b);
    assert.equal(r.ok, true, label + " " + r.error);
    const expected = [...areas];
    if (i === 18) {
      // Pin the original Java value. Independently triangulating its
      // own 16 returned vertices disagrees with getArea(). See the
      // 75-digit source-arc reconstruction in check-intersection-area.py.
      assert.equal(areas[2], 0.0037708426014048477);
      assert.equal(reference[0][1].length, 16);
      expected[2] = 0.003770842612129255;
    }
    const actual = [r.area_a_sr, r.area_b_sr, r.area_sr];
    const error = Math.max(...actual.map((v, j) => Math.abs(v - expected[j])));
    assert.ok(error <= 2e-13, label + " area error " + error);
    maxError = Math.max(maxError, error);
    assert.equal(r.delta_a_sr, r.area_sr - r.area_a_sr, label);
    assert.ok(r.area_sr >= 0 && r.area_sr <= Math.min(r.area_a_sr, r.area_b_sr) + 2e-13, label);
    assert.equal(r.geojson.properties.area_sr, r.area_sr, label);
    const remaining = [...reference];
    for (const polygon of r.polygons) {
      assert.ok(polygon.length, label);
      for (const [index, ring] of polygon.entries()) {
        const depth = index === 0 ? 0 : 1;
        assert.ok(ring.length >= 4 && ring.every(validPosition), label);
        assert.deepEqual(ring.at(-1), ring[0], label);
        const match = remaining.findIndex(([d, ref]) => depth === d && sameRing(ring.slice(0, -1), ref));
        assert.ok(match >= 0, label + " ring, orientation or depth");
        remaining.splice(match, 1);
        vertices += ring.length - 1;
        loops++;
        holes += depth;
      }
    }
    assert.equal(remaining.length, 0, label);
    const swapped = run(b, a);
    assert.deepEqual(swapped.polygons, r.polygons, label + " swapped inputs");
    assert.equal(swapped.area_sr, r.area_sr, label);
    assert.deepEqual(swapped.geojson, r.geojson, label);
    const flipped = run(a.map(ring => ring.toReversed()), b.map(ring => ring.toReversed()));
    assert.deepEqual(flipped.polygons, r.polygons, label + " reversed winding");
    checkChart(r, label);
  }
  assert.deepEqual([vertices, loops, holes], [1239, 204, 36]);
  console.log(name, fixtures.length, "intersections,", vertices, "vertices,", loops,
    "loops,", holes, "holes, max area error", maxError, "sr (case 19 independently recomputed)");
}

const box = (w, e, s, n) => [[w,s],[e,s],[e,n],[w,n],[w,s]];
const cap = lat => [[-135,lat],[-45,lat],[45,lat],[135,lat],[-135,lat]];
function comb(n) {
 const top=[[0,-1],[2*n,-1],[2*n,0]];
 for(let i=n-1;i>=0;i--) top.push([2*i+1.5,0],[2*i+1.5,2*n],[2*i+.5,2*n],[2*i+.5,0]);
 top.push([0,0],[0,-1]);
 const ring=top.map(([x,y])=>[(x-n)*0.1,(y-n)*0.1])
 return [[ring],[ring.map(([x,y])=>[y,x])]];
}

function checkBoundaries(name, run) {
  const octant = [[[0,0],[90,0],[0,90],[0,0]]];
  const same = run(octant, [[[0,0],[90,0],[-120,90],[0,0]]]);
  assert.ok(Math.abs(same.area_sr - Math.PI / 2) < 2e-14);
  assert.equal(same.polygons[0][0].length, 4);
  const shell = box(-10,10,-10,10);
  const hole = box(-2,2,-2,2);
  for (const b of [[], [box(10,15,-2,2)], [box(10,15,10,15)], [box(40,50,30,40)], [hole]]) {
    const r = run([shell,hole], b);
    assert.equal(r.area_sr, 0);
    assert.deepEqual(r.polygons, []);
    assert.equal(r.geojson.geometry, null);
  }
  const split = run([shell,hole], [box(-8,8,-1,1)]);
  assert.equal(split.polygons.length, 2);
  assert.equal(split.geojson.geometry.type, "MultiPolygon");
  assert.ok(inChart(split,-5,0) && inChart(split,5,0) && !inChart(split,0,0));
  const shared = run([box(0,10,0,10)], [[[0,0],[5,0],[10,0],[10,5],[10,10],[0,10],[0,0]]]);
  assert.equal(shared.polygons[0][0].length, 7);
  assert.ok(Math.abs(shared.delta_a_sr) < 2e-14);
  const seam = run([box(169,-169,-13,13),box(178,-178,-3,3)], [box(174,-174,-6,6)]);
  assert.equal(seam.polygons[0].length, 2);
  assert.equal(seam.geojson.geometry.type, "MultiPolygon");
  for (const sign of [-1,1]) {
    assert.ok(inChart(seam, sign*176, 0) && !inChart(seam, sign*179, 0));
    const wedge = [[[160,0],[-160,0],[35,90*sign],[160,0]]];
    const pole = run(wedge,wedge);
    checkChart(pole, "polar boundary");
    assert.equal(pole.geojson.geometry.type, "MultiPolygon");
    assert.ok(inChart(pole,175,89*sign) && inChart(pole,-175,89*sign) && !inChart(pole,0,89*sign));
    const annulus = run([cap(70*sign),cap(85*sign)], [cap(75*sign)]);
    assert.equal(annulus.polygons[0].length, 2);
    assert.ok(!inChart(annulus,70,89*sign) && inChart(annulus,44,80*sign));
  }
  for (let i = 0; i < 1000; i++) {
    const w = (i % 300) - 150, s = (i % 140) - 70, z = i < 500 ? 1e-7 : 1e-6;
    const a = [box(w,w+z,s,s+z)];
    const r = run(a,a);
    assert.ok(r.area_sr > 0 && r.geojson.geometry.coordinates[0].length === 5, name + " small ring " + i);
    checkChart(r, "small chart ring " + i);
  }
  const tinyHole = [box(-5,5,-5,5), box(2,2+1e-10,2,2+1e-10)];
  const tooSmall = run(tinyHole, tinyHole);
  assert.equal(tooSmall.error_code, "TopologyError");
  assert.ok(!("polygons" in tooSmall) && !("geojson" in tooSmall));
  const grid = run(...comb(16));
  assert.equal(grid.polygons.length, 256);
  checkChart(grid, "256 components");
}

function checkErrors(engine, run) {
  const raw = value => JSON.parse(engine.polygon_boolean(value));
  const query = data => raw(JSON.stringify(data));
  for (const operation of ["union", "difference", "symmetric_difference", "invalid"]) {
    assert.equal(query({operation,a:[],b:[]}).error_code, "UnsupportedOperation");
  }
  for (const text of ["{", "{}", "42", '{"operation":"intersection","a":[]}']) {
    assert.equal(raw(text).error_code, "InvalidInput");
  }
  const shell = box(-5,5,-5,5);
  for (const b of [
    null, [shell.slice(0,-1)], [shell,box(4,7,1,2)], [shell,box(6,8,2,4)],
    [shell,box(-3,3,-3,3),box(-1,1,-1,1)], [shell,box(0,5,-1,1)],
    [[[0,0],[180,0],[0,10],[0,0]]], [[[0,0],[120,0],[-120,0],[0,0]]],
    [[[0,0],[1,1],[0,1],[1,0],[0,0]]], [[[0,0],[0,0],[1,1],[0,0]]],
    [[[0,0],[181,0],[1,1],[0,0]]], [[[0,0],[1,0],[1,-91],[0,0]]],
  ]) {
    const r = run([],b);
    assert.equal(r.error_code, "InvalidInput", JSON.stringify(b));
    assert.ok(!("polygons" in r));
  }
  for (const r of [run(...comb(17)), run(...comb(24)), run([Array(513).fill([0,0])],[]),
                   raw("[".repeat(33) + "]".repeat(33)), raw(" ".repeat(2097153))]) {
    assert.equal(r.error_code, "ResourceLimit");
    assert.ok(!("polygons" in r) && !("area_sr" in r));
  }
}

for (const [name, engine] of [["JS", js], ["WASM-GC", instance.exports]]) {
  const run = (a,b) => JSON.parse(engine.polygon_boolean(JSON.stringify({operation:"intersection",a,b})));
  checkFixtures(name, run);
  checkBoundaries(name, run);
  checkErrors(engine, run);
  console.log(name, "contacts, polar and seam charts, 1000 small rings, 256 components and budgets passed");
}
