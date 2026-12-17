// Measure the shipped ABI end-to-end. For isolated serialization, compile
// a disposable copy that pauses immediately before render_shape_response.
// It must produce the identical byte string for each case before timing.
import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { cpus, tmpdir } from "node:os";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { copyFileSync, mkdirSync, mkdtempSync, readFileSync, readdirSync, rmSync, writeFileSync } from "node:fs";
import { createHash } from "node:crypto";
import { skewRequest } from "./trace-cases.mjs";

const root = fileURLToPath(new URL("../", import.meta.url));
const base = resolve(tmpdir());
const dir = mkdtempSync(join(base, "moons2-trace-"));
const samples = Number(process.env.TRACE_SAMPLES || 60);
assert(Number.isInteger(samples) && samples >= 10);

function probeSource() {
  for (const f of readdirSync(root)) {
    if (["moon.mod", "moon.pkg"].includes(f) || (f.endsWith(".mbt") && !f.endsWith("test.mbt")))
      copyFileSync(join(root, f), join(dir, f));
  }
  mkdirSync(join(dir, "bridge"));
  for (const f of ["moon.pkg", "bridge.mbt"])
    copyFileSync(join(root, "bridge", f), join(dir, "bridge", f));
  const path = join(dir, "s2_api.mbt");
  const src = readFileSync(path, "utf8");
  const call = "render_shape_response(index, answers, include_stats, trace)";
  assert.equal(src.split(call).length, 2, "update probe for changed rendering boundary");
  writeFileSync(path, src.replace(call, 'probe.render = () => ' + call + '\n  ""') + `
  ///|
  priv struct Probe { mut render : () -> String }
  ///|
  let probe : Probe = { render: () => "" }
  ///|
  pub fn render_probe() -> String { (probe.render)() }
  `);
  const bridge = join(dir, "bridge/bridge.mbt");
  writeFileSync(bridge, readFileSync(bridge, "utf8") + `
  ///|
  #export_name("render_probe")
  pub fn render_probe() -> String { @moons2.render_probe() }
  `);
}

async function engine(path) {
  if (path.endsWith(".js")) return import(pathToFileURL(path).href);
  return (await WebAssembly.instantiate(readFileSync(path), {}, {
    builtins: ["js-string"], importedStringConstants: "_"
  })).instance.exports;
}

const points = f => Array.from({length:256}, (_,i) => ({type:"point", coordinates:f(i)}));
const dense = points(i => [113.32 + (i%16)*1e-6, 23.12 + (i>>4)*1e-6]);
const ring = points(i => [i*360/256-180,0]);
const crossing = (start, n, span) => ({type:"polyline", coordinates:
  Array.from({length:n+1}, (_,i) => [i%2 ? span : -span*(1+(i+start)/12000), 0])});
const mixed = [...dense.slice(0,128), ...Array.from({length:128},(_,i)=>crossing(i*4,4,0.02))];
const lines = Array.from({length:256},(_,i)=>crossing(i*4,4,15));
const stress = [crossing(0,4000,20), crossing(4001,4000,20)];
const cases = [
  ["dense",dense,[113.320005,23.120005],1],
  ["pole-k128",ring,[0,90],128],
  ["fixed",ring,[0,90],3,512,false],
  ["mixed",mixed,[0,0],3],
  ["lines",lines,[0,0],3],
  ["cap8",lines,[0,0],3,8],
  ["edges8000",stress,[0,0],3],
  ["cap2048",stress,[0,0],3,2048],
].map(([name,shapes,coordinates,max_results,max_trace_events=512,adaptive=true]) =>
  [name,{shapes,queries:[{type:"closest_edge",coordinates,max_results}],
    include_stats:true,include_trace:true,max_trace_events,adaptive}]);
const half=skewRequest();
half.shapes=half.shapes.slice(0,128);
cases.push(["skew128lines",half],["skew1",skewRequest(1)],["skew-k3",skewRequest()],
  ["skew2048",skewRequest(2048)],["skew-k128",skewRequest(512,128)]);
function measure(fn, n) {
  const ms = [];
  let total = 0;
  for (let i=0; i<n; ++i) {
    const start = performance.now();
    const s = fn();
    // Also touch the returned string to account for deferred concatenation.
    if (s.length) total += s.charCodeAt(s.length >> 1);
    ms.push(performance.now()-start);
    total += s.length;
  }
  assert(Number.isSafeInteger(total));
  ms.sort((a,b)=>a-b);
  return [0.5,0.95,0.99].map(q=>Number(ms[Math.ceil(q*n)-1].toFixed(4)));
}
try {
  probeSource();
  console.log(JSON.stringify({node:process.version,cpu:cpus()[0].model,platform:process.platform,
    samples,units:"ms",quantiles:["p50","p95","p99"]}));
  for (const target of ["js","wasm-gc"]) {
    execFileSync("moon", ["build","--target",target,"--release"], {cwd:dir,stdio:["ignore","ignore","inherit"]});
    const ext = target === "js" ? "js" : "wasm";
    const path = join(root, "web/engine/moons2."+ext);
    const abi = await engine(path);
    const probe = await engine(join(dir,"_build",target,"release/build/bridge/bridge."+ext));
    console.log(JSON.stringify({target,version:abi.version(),sha256:createHash("sha256").update(readFileSync(path)).digest("hex")}));
    for (const [name,input] of cases) {
      const {shapes,queries:[{max_results}],max_trace_events}=input;
      const request = JSON.stringify(input);
      const full = () => abi.shape_query(request);
      const prepare = () => probe.shape_query(request);
      const render = () => probe.render_probe();
      const expected = full();
      assert.equal(prepare(), "");
      assert.equal(render(), expected);
      const {ok,index_summary,queries} = JSON.parse(expected);
      assert(ok);
      const {stats,trace,results} = queries[0];
      assert.equal(results.length,max_results);
      if (name==="edges8000" || name==="cap2048") {
        assert.equal(stats.edges_tested,8000);
        assert(trace.truncated && trace.events.length===max_trace_events);
      }
      if (name.startsWith("skew")) {
        assert.equal(stats.edges_tested,shapes.length===128?3968:7935);
        assert.equal(stats.subtrees_pruned,0);
        assert.equal(trace.node_count,stats.nodes_visited);
        assert(!trace.nodes_complete && trace.truncated && trace.events.length===max_trace_events);
        assert(trace.nodes.length<=1+2*Math.ceil(max_trace_events/2));
      }
      for(let i=0;i<12;++i){prepare();render();full();}
      const data={target,name,shapes:shapes.length,edges:index_summary.total_edges,
        totalNodes:index_summary.node_count,nodes:trace.nodes.length,events:trace.events.length,truncated:trace.truncated,
        bytes:Buffer.byteLength(expected),tested:stats.edges_tested,pruned:stats.subtrees_pruned};
      data.prepare = measure(prepare,samples);
      data.render = measure(render,samples);
      data.full = measure(full,samples);
      assert.equal(render(),expected);
      assert.equal(full(),expected);
      console.log(JSON.stringify(data));
    }
  }
} finally {
  if (dirname(dir)===base && dir.startsWith(join(base,"moons2-trace-")))
    rmSync(dir,{recursive:true,force:true});
}
