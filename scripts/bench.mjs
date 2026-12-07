// MoonS2 WASM-GC benchmark harness (Node.js v22+ with js-string builtins).
// Usage: node scripts/bench.mjs [repo-root]

import { readFileSync, statSync } from "node:fs";
import path from "node:path";
import { cpus } from "node:os";
import { performance } from "node:perf_hooks";
import { fileURLToPath } from "node:url";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const root = process.argv[2] ? path.resolve(process.argv[2]) : path.resolve(__dirname, "..");
const wasmPath = path.join(root, "web", "engine", "moons2.wasm");

const wasmBytes = readFileSync(wasmPath);
const wasmSize = statSync(wasmPath).size;
const { instance } = await WebAssembly.instantiate(
  wasmBytes,
  {},
  { builtins: ["js-string"], importedStringConstants: "_" }
);
const exp = instance.exports;

const workloads = [
  {
    name: "inspect_point (Googleplex L15 + neighbors)",
    run: () => exp.inspect_point(37.422, -122.0841, 15),
  },
  {
    name: "S2Cap Beijing 80 km (max_cells=16)",
    req: JSON.stringify({
      mode: "cap",
      lat: 39.9042,
      lng: 116.4074,
      radius_km: 80,
      min_level: 6,
      max_level: 14,
      max_cells: 16,
      interior: false,
    }),
  },
  {
    name: "S2Cap Googleplex 10 km (max_cells=16)",
    req: JSON.stringify({
      mode: "cap",
      lat: 37.422,
      lng: -122.0841,
      radius_km: 10,
      min_level: 8,
      max_level: 16,
      max_cells: 16,
      interior: false,
    }),
  },
  {
    name: "S2LatLngRect Fiji +/-180 deg (max_cells=16)",
    req: JSON.stringify({
      mode: "rect",
      sw_lat: -20.5,
      sw_lng: 176.2,
      ne_lat: -15.2,
      ne_lng: -177.8,
      min_level: 4,
      max_level: 12,
      max_cells: 16,
      interior: false,
    }),
  },
  {
    name: "S2Cap Arctic North Pole 1350 km (max_cells=24)",
    req: JSON.stringify({
      mode: "cap",
      lat: 90.0,
      lng: 0.0,
      radius_km: 1350,
      min_level: 2,
      max_level: 10,
      max_cells: 24,
      interior: false,
    }),
  },
  {
    name: "Route Beijing to SF 240 km corridor (max_cells=24)",
    req: JSON.stringify({
      mode: "route",
      a_lat: 39.9042,
      a_lng: 116.4074,
      b_lat: 37.7749,
      b_lng: -122.4194,
      corridor_km: 240,
      min_level: 3,
      max_level: 10,
      max_cells: 24,
      interior: false,
    }),
  },
  {
    name: "S2Polygon Ring Harbor with hole (max_cells=24)",
    req: JSON.stringify({
      mode: "polygon",
      rings: [
        [
          [24.5, 118.0],
          [23.8, 129.5],
          [33.2, 132.0],
          [35.4, 121.0],
          [29.8, 117.2],
        ],
        [
          [27.4, 122.2],
          [31.2, 122.8],
          [30.6, 127.6],
          [26.8, 126.8],
        ],
      ],
      lng_first: false,
      min_level: 4,
      max_level: 12,
      max_cells: 24,
      interior: false,
    }),
  },
];

// Global V8 WASM-GC tier-up warmup so row 1 does not pay cold JIT overhead.
for (let i = 0; i < 30; i++) {
  for (const w of workloads) {
    if (w.run) w.run();
    else exp.cover_query(w.req);
  }
}

console.log(
  `MoonS2 v${exp.version()} | Node ${process.version} | CPU ${cpus()[0].model.trim()} | moons2.wasm ${(wasmSize / 1024).toFixed(1)} KiB (${wasmSize} B)`
);
console.log(
  "Workload | Median (ms) | P95 (ms) | Cells / Verified | Cover Ratio"
);
console.log(
  "---------|-------------|----------|------------------|------------"
);

const SAMPLES = 41;
for (const w of workloads) {
  const fn = w.run ? w.run : () => exp.cover_query(w.req);
  for (let i = 0; i < 12; i++) fn();

  const times = [];
  let lastRaw = "";
  for (let i = 0; i < SAMPLES; i++) {
    const t0 = performance.now();
    lastRaw = fn();
    times.push(performance.now() - t0);
  }
  times.sort((a, b) => a - b);
  const median = times[Math.floor(SAMPLES / 2)];
  const p95 = times[Math.floor(SAMPLES * 0.95)];
  const parsed = JSON.parse(lastRaw);
  if (!parsed.ok) {
    throw new Error(`Benchmark failed for ${w.name}: ${parsed.error}`);
  }
  const detail = w.run
    ? `token=${parsed.token} (L${parsed.level})`
    : `${parsed.cell_count} / verified=${parsed.containment_verified}`;
  const ratio = w.run ? "n/a" : `${parsed.cover_ratio.toFixed(2)}x`;
  console.log(
    `${w.name} | ${median.toFixed(3)} | ${p95.toFixed(3)} | ${detail} | ${ratio}`
  );
}
