// Serial release runs. Verify answers, traversal and clock arithmetic outside
// the measured region. No latency targets. Importable for mutation testing.
import { execFileSync } from "node:child_process";
import { createHash } from "node:crypto";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { answers, centers, xyz } from "./indexbench/reference.mjs";
import { extraAnswers } from "./indexbench/extra.mjs";

const cwd = fileURLToPath(new URL("../", import.meta.url));
const targets = ["js", "wasm-gc", "native"];
const header = "kind,distribution,shapes,method,build_ms,query_us,amortized_1024_us,build_trials_ms,query_trials_us,repeats,mode,splits,max_leaf_blocks,nodes_32,edges_32,winners,distances_rad,clock_step_us,calibration_us,batch_totals_us";
const mainHeader = "target," + header + ",row_sha256";
const smallHeader = "target,area,shapes,mode,build_ms,query_us,build_trials_ms,query_trials_us,repeats,edges_32,nodes_32,splits,max_leaf_blocks,clock_step_us,calibration_us,batch_totals_us,round,row_sha256";
const oracle = new Map([...answers(), ...extraAnswers()]);
const hash = s => createHash("sha256").update(s).digest("hex");
const uint = s => /^(0|[1-9]\d*)$/.test(s) && Number.isSafeInteger(+s);
const positive = s => /^(0|[1-9]\d*)(\.\d+)?([eE][+-]?\d+)?$/.test(s) && Number.isFinite(+s) && +s > 0;

function readRows(text, expected) {
  const rows = text.replace(/\r?\n$/, "").split(/\r?\n/);
  if (rows.shift() !== expected) throw new Error("Unexpected header");
  return rows;
}

function timing(ms, us, builds, trials, reps, tick, warm, batches, indexed) {
  const totals = batches.split(" "), samples = trials.split(" ");
  // All supported clocks have at most nanosecond resolution. Require a
  // measurable interval, not a particular speed. 1e-6 us = 1 ps.
  if (!positive(tick) || +tick < 1e-6 || !positive(warm) || +warm < +tick ||
      !uint(reps) || +reps !== Math.min(2048, 1 + Math.floor(8000 / (+warm + 1))) ||
      !positive(us) || totals.length !== 5 || samples.length !== 5 ||
      !totals.every((t,i) => positive(t) && +t >= +tick &&
        positive(samples[i]) && +t / (32 * reps) === +samples[i]) ||
      samples.map(Number).sort((a,b) => a-b)[2] !== +us) return false;
  if (!indexed) return ms === "0" && builds === "";
  const b = builds.split(" ");
  return positive(ms) && b.length === 3 && b.every(x => positive(x) && 1000*x >= +tick) &&
    b.map(Number).sort((a,b) => a-b)[1] === +ms;
}

// Independent replay of the point workload. Use immutable subsets and
// explicit Cartesian minima, without MoonBit, the engine, or stored answers.
const geometry = new Map();
function pointCounts(area,n) {
  const key = area + n;
  if (geometry.has(key)) return geometry.get(key);
  const axes = [0,1,2];
  function partition(points, depth) {
    const lo = axes.map(i => Math.min(...points.map(p => p[i])));
    const hi = axes.map(i => Math.max(...points.map(p => p[i])));
    const width = axes.map(i => hi[i] - lo[i]);
    const dim = width.indexOf(Math.max(...width));
    const mid = (lo[dim]+hi[dim])/2;
    const children = points.length > (depth === 0 && n === 32 ? 16 : 32)
      ? [points.filter(p => p[dim] < mid), points.filter(p => p[dim] >= mid)]
          .map(ps => partition(ps,depth+1)) : [];
    return {lo,hi,points,children};
  }
  const root = partition(centers(1217,n,area === "local").map(xyz),0);
  let splits = 0, peak = 0, nodes = 0, edges = 0;
  function count(node) {
    if (node.children.length) splits++;
    else peak = Math.max(peak,node.points.length);
    node.children.forEach(count);
  }
  count(root);
  for (const q of centers(93173,32,area === "local").map(xyz)) {
    const distance = (lo,hi) => axes.reduce((d,i) => d + Math.max(0,lo[i]-q[i],q[i]-hi[i])**2,0);
    let best = Infinity;
    function walk(node) {
      nodes++;
      if (!node.children.length) {
        edges += node.points.length;
        for (const p of node.points) best = Math.min(best,distance(p,p));
      } else {
        const order = node.children.map(c => [distance(c.lo,c.hi),c]).sort((a,b) => a[0]-b[0]);
        for (const [d,child] of order) {
          const slack = best < 1.99 ? best*64*Number.EPSILON+64*Number.EPSILON**2 : 128*Number.EPSILON;
          if (d <= best + slack) walk(child);
        }
      }
    }
    walk(root);
  }
  const result = [splits,peak,nodes,edges].join(",");
  geometry.set(key,result);
  return result;
}

function traversal(kind, area, n, mode, fields) {
  if (!fields.every(uint)) return false;
  const [splits,peak,nodes,edges] = fields.map(Number);
  const points = kind === "point" ? n : kind === "mixed" ? Math.ceil(n/3) : 0;
  const total = points + 8*(n-points);
  const blocks = points + 2*(n-points); // two four-edge runs per fixture line or polygon
  if (edges < 32 || edges > 32*total || (points === 0 && edges%4 !== 0)) return false;
  if (mode === "full" || mode === "scan")
    return !nodes && !splits && peak === (mode === "full" ? 0 : blocks) && edges === 32*total;
  if (nodes < 32) return false;
  if (mode === "fixed")
    return !splits && !peak && nodes <= 32*n*32*31 && (area !== "identical" || edges === n*32);
  if (mode !== "tree" || splits >= blocks || peak < 1 || peak > blocks ||
      peak*(splits+1) < blocks || nodes > 32*(2*splits+1)) return false;
  if (area === "identical") return !splits && peak === n && nodes === 32 && edges === 32;
  if (kind === "point") return fields.join(",") === pointCounts(area,n);
  return splits > 0 && peak <= 6 && edges < 32*total && edges <= 4*peak*nodes;
}

function checkHash(row) {
  if (row.at(-1) !== hash(row.slice(0,-1).join(",")))
    throw new Error("Row checksum mismatch: " + row.slice(0,5).join(","));
}

// Frozen traversal fingerprint from the pre-archive trial. No timings or
// answers. Recheck independent bounds and compare all targets before this.
const traversalSHA = "4de2a8a296f633c23ad9710d3b801c9ebdf0733bcc5dea8a12e2d4dbca440ed0";

export function validate(main, small, platforms = targets) {
  const expected = new Set(), canonical = new Map(), counters = new Map();
  for (const target of platforms) {
    for (const key of oracle.keys()) {
      const methods = ["scan", "optimized", "fixed12", "fixed20", "adaptive"];
      if (key.startsWith("point,")) methods.push("chord");
      for (const m of methods) expected.add([target,key,m].join(","));
    }
  }
  let error = 0;
  const rows = readRows(main,mainHeader);
  for (const line of rows) {
    const row = line.split(",");
    const [target,kind,area,n,method,ms,us,reuse,builds,trials,reps,mode,
      splits,peak,nodes,edges,winners,distances,tick,warm,batches] = row;
    const key = [kind,area,n].join(",");
    const label = key + "," + method;
    const fail = reason => { throw new Error(target + " " + label + ": " + reason); };
    if (row.length !== 22 || !expected.delete(target + "," + label)) fail("unexpected configuration");
    const adaptive = method === "adaptive", fixed = method.startsWith("fixed");
    if (!timing(ms,us,builds,trials,reps,tick,warm,batches,adaptive || fixed) ||
        !positive(reuse) || +reuse !== +us + 1000*ms/1024) fail("invalid timing");
    const path = fixed ? "fixed" : adaptive ? (+n === 32 ? "scan" : "tree") : "full";
    const fields = [splits,peak,nodes,edges];
    if (mode !== path || !traversal(kind,area,+n,mode,fields)) fail("invalid traversal counters");
    const stats = [mode,...fields].join(",");
    if (counters.has(label) && counters.get(label) !== stats) fail("different cross-target counters");
    counters.set(label,stats);
    const ids = winners.split(" "), ds = distances.split(" ");
    if (ids.length !== 32 || ds.length !== 32) fail("missing results");
    for (const [i,[shape,edge,rad]] of oracle.get(key).entries()) {
      const diff = Math.abs(+ds[i]-rad);
      if (ids[i] !== shape + "/" + edge || !positive(ds[i]) || diff > 1e-14)
        fail("independent oracle mismatch at " + i);
      error = Math.max(error,diff);
    }
    if (method !== "chord") {
      const group = target + "," + key;
      if (canonical.has(group) && canonical.get(group) !== distances) fail("different same-target distances");
      canonical.set(group,distances);
    }
    checkHash(row);
  }
  if (expected.size) throw new Error("Missing " + expected.values().next().value);
  if (hash([...counters].map(pair => pair.join(",")).sort().join("\n")) !== traversalSHA)
    throw new Error("Traversal fingerprint mismatch");
  if (small !== undefined) validateSmall(small,platforms);
  return rows.length + " rows, " + rows.length*32 + " answers, max error " + error + " rad";
}

function validateSmall(csv,platforms) {
  const expected = new Set(), seen = new Set();
  for (const t of platforms) for (const area of ["local","global"]) for (const n of [32,100])
    for (const m of ["tree","scan"]) for (const i of [1,2,3]) expected.add([t,area,n,m,i].join(","));
  for (const line of readRows(csv,smallHeader)) {
    const row = line.split(",");
    const [t,area,n,mode,ms,us,builds,trials,reps,edges,nodes,splits,peak,tick,warm,batches,i] = row;
    const label = [t,area,n,mode,i].join(",");
    const samples = row.slice(0,-2).join(",");
    if (row.length !== 18 || !expected.delete(label) || seen.has(samples))
      throw new Error("Unexpected or duplicate ablation " + label);
    seen.add(samples);
    if (!timing(ms,us,builds,trials,reps,tick,warm,batches,true))
      throw new Error("Invalid ablation timing " + label);
    if (!traversal("point",area,+n,mode,[splits,peak,nodes,edges]))
      throw new Error("Invalid ablation traversal " + label);
    checkHash(row);
  }
  if (expected.size) throw new Error("Missing ablation " + expected.values().next().value);
}

export function combine(platforms,run) {
  const output = [mainHeader];
  for (const target of platforms) {
    for (const line of readRows(run(target),header)) {
      const record = target + "," + line;
      output.push(record + "," + hash(record));
    }
  }
  return output.join("\n");
}

// Pin the published samples separately from their per-row checksums.
// A coherent rewrite (e.g. swapping two valid batches and re-signing them)
// need not violate any clock or geometry invariant. New runs skip this step.
export function verifySnapshot(main,small) {
  const digest = s => hash(s.replace(/\r\n/g,"\n"));
  if (digest(main) !== "8cb0b48c3c414562b477721e81388a69ba1fc2ad14991a677092933eb0477f11" ||
      digest(small) !== "6abe962d37e2f9a8ae328b0d09340a841bf72502bc264edd9bb7fa58c033cd54")
    throw new Error("Archive digest mismatch");
}

if (import.meta.main) {
  if (process.argv.includes("--check-csv")) {
    const read = name => readFileSync(new URL("../docs/m25-" + name + ".csv", import.meta.url),"utf8");
    const main = read("index"), small = read("small");
    const result = validate(main,small);
    verifySnapshot(main,small);
    console.error("Verified",result,"and 72 ablations");
  } else {
    const platforms = process.argv.includes("--native") ? targets : targets.slice(0,2);
    const output = combine(platforms, target => execFileSync("moon",
      ["run","scripts/indexbench","--release","--target",target,"adaptive"],
      { cwd, encoding: "utf8", stdio: ["ignore","pipe","inherit"] }));
    console.error("Verified",validate(output,undefined,platforms));
    console.log(output);
  }
}
