// Exercise the packaged engines, independently of the Studio UI.
import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import { skewRequest, fixedLowerRequest } from "./trace-cases.mjs";
import { readFileSync, writeFileSync } from "node:fs";
import { resolve } from "node:path";
import { pathToFileURL } from "node:url";
import * as js from "../web/engine/moons2.js";

const { instance } = await WebAssembly.instantiate(
  readFileSync(new URL("../web/engine/moons2.wasm", import.meta.url)), {},
  { builtins: ["js-string"], importedStringConstants: "_" }
);
for (const [target, engine] of [["js", js], ["wasm-gc", instance.exports]]) {
  for (const [lat, lng, token] of [
    [0, 44.99999999999999, "17fffff"],
    [0, 45, "17fffff"],
    [0, 45.00000000000001, "3d55555"],
    [35.264389682754654, 45, "4000001"],
  ]) {
    const cell = JSON.parse(engine.inspect_point(lat, lng, 12));
    assert.equal(cell.token, token, target + " cell at " + lat + ", " + lng);
  }
  const near = 179.9999995;
  const shapes = Array.from({length: 256}, (_, i) => ({
    type: "point", coordinates: [i < 255 ? 180 : near, 0]
  }));
  const q = { type: "closest_edge", coordinates: [0,0], max_distance_radians: 3.14159264922647 };
  const queries = Array(256).fill(q);
  const run = opts => JSON.parse(engine.shape_query(JSON.stringify({shapes,queries,...opts})));
  const result = run({});
  assert.equal(result.ok, true);
  assert.equal(result.cell_level, 12);
  assert.equal(result.queries.length, 256);
  for (const {results} of result.queries) {
    assert.equal(results.length, 1);
    assert.equal(results[0].shape_id, 255);
    assert.equal(results[0].edge_id, 0);
    assert.ok(Math.abs(results[0].distance_radians - near * Math.PI / 180) < 1e-15);
  }
  assert.deepEqual(run({adaptive:false}), result);
  assert.deepEqual(run({adaptive:true}), result);
  assert.equal(run({shapes:[...shapes,shapes[0]]}).error_code, "ResourceLimit");
  assert.equal(run({queries:[...queries,q]}).error_code, "ResourceLimit");
  assert.equal(run({adaptive:1}).ok, false);
  assert.equal(run({max_cells_per_shape:0}).ok, false);
  const point = coordinates => ({type:"point", coordinates});
  const arc = {type:"polyline", coordinates:[[0,0],[90,0]]};
  const right = Math.PI / 2;
  const next = (x,step) => {
    const f = new Float64Array([x]);
    new BigUint64Array(f.buffer)[0] += BigInt(step);
    return f[0];
  };
  for (const adaptive of [false,true]) {
    function hits(shapes, coordinates, limit) {
      const v = run({adaptive, shapes, queries:[{
        type:"closest_edge", coordinates, max_results:5, max_distance_radians:limit
      }]});
      assert.equal(v.ok,true,JSON.stringify(v));
      return v.queries[0].results.map(r => [r.shape_id,r.edge_id,r.distance_radians]);
    }
    const above = [3,1e-15];
    assert.deepEqual(hits([arc,point(above)],[3,0],0),[[0,0,0]]);
    assert.deepEqual(hits([arc],above,0),[]);
    assert.ok(hits([arc],above,Math.PI)[0][2] > 0);
    const p = [1e-168,0];
    const tiny = [point(p),point([0,0]),{type:"polyline",coordinates:[p,p]}];
    assert.deepEqual(hits(tiny,[0,0],0),[[1,0,0]]);
    const d = hits(tiny,[0,0],1)[1][2];
    assert.ok(d > 1e-171 && d < 1e-169);
    const start = [0.06,0], inside = [next(0.06,1),0];
    // One step below 0.06 degrees can convert to the very same XYZ.
    const outside = [next(0.06,-2),0];
    const directed = {type:"polyline", coordinates:[start,[90,0],start]};
    const mixed = [directed,point(inside),...Array(64).fill(point([-60,52]))];
    assert.deepEqual(hits(mixed,inside,0),[[0,0,0],[0,1,0],[1,0,0]]);
    assert.deepEqual(hits([directed],outside,0),[]);
    const endDist = hits([point(start)],outside,1)[0][2];
    assert.ok(endDist > 0);
    const x = [3e-322,0];
    const inclined = [{type:"polyline", coordinates:[[0,0],[45,25]]},point(x)];
    assert.deepEqual(hits(inclined,x,0),[[1,0,0]]);
    assert.deepEqual(hits(inclined,x,Number.MIN_VALUE),[[1,0,0],[0,0,Number.MIN_VALUE]]);
    for (const step of [-1,0,1]) {
      const xy = [point([0,0]),point([46.5,0])];
      const limit = next(right,step);
      for (const pole of [[0,90],[137,-90]]) {
        const tied = [[0,0,right],[1,0,right]];
        assert.deepEqual(hits(xy,pole,limit),step<0 ? [] : tied);
        assert.deepEqual(hits([...xy,arc],pole,limit),step<0 ? [] : [...tied,[2,0,right]]);
      }
      assert.equal(hits(tiny,[0,0],next(d,step)).length,step<0 ? 1 : 3);
      assert.deepEqual(hits([directed],outside,next(endDist,step)),
        step<0 ? [] : [[0,0,endDist],[0,1,endDist]]);
    }
  }
  console.log(target, "verified directed endpoints, subnormal distances, right-angle ULPs, antipodes, fixed parity and 256/257 limits");
  await verifyDiagnostics(target, engine);
}

function verifyReplay({index_summary:index, queries:[{results,stats,trace}]}, coords) {
  const {events,nodes,mode,truncated} = trace;
  assert.equal(mode,stats.mode);
  assert.equal(stats.splits,index.splits);
  assert.equal(stats.max_leaf_blocks,index.max_leaf_blocks);
  if(mode==="tree") {
    assert.equal(trace.node_count,index.node_count);
    assert.equal(trace.nodes_complete,nodes.length===index.node_count,"nodes_complete must match actual node coverage");
    assert.equal(index.node_count,2*index.splits+1);
    assert(nodes.length<=index.node_count);
    if(index.node_count<=511) assert(trace.nodes_complete);
    else assert(nodes.length<=1+2*Math.ceil(events.length/2));
  } else assert.equal(nodes.length,0);
  assert(stats.edges_tested<=index.total_edges);
  const kinds = new Set(["enter_node","queue_child","test_leaf","update_best","prune_node","fallback_scan"]);
  const lng = coords[0]*Math.PI/180, lat = coords[1]*Math.PI/180;
  const xyz = [Math.cos(lng)*Math.cos(lat),Math.sin(lng)*Math.cos(lat),Math.sin(lat)];
  const lower = b => xyz.reduce((d,x,j) => d+Math.max(b[j]-x,0,x-b[j+3])**2,0);
  let cursor=0, peak=0;
  const reachable=new Set();
  function walk(id,parent,depth) {
    assert(Number.isInteger(id) && id>=0 && id<nodes.length && !reachable.has(id));
    reachable.add(id);
    const n=nodes[id], b=n.bbox_xyz;
    if(index.node_count<=511) assert.equal(id,cursor++);
    assert.equal(n.node_id,id);
    assert.equal(n.parent_id,parent);
    assert.equal(n.depth,depth);
    assert(depth<=32 && n.block_count>0);
    assert.equal(b.length,6);
    assert(b.every(Number.isFinite));
    for(let j=0;j<3;j++) assert(b[j]<=b[j+3]);
    assert.equal(typeof n.is_leaf,"boolean");
    if(n.collapsed===true) {
      assert(!n.is_leaf && !trace.nodes_complete,"collapsed boundary must be a real internal node");
      assert.deepEqual([n.left_id,n.right_id],[-1,-1]);
    } else if(n.is_leaf) {
      assert.deepEqual([n.left_id,n.right_id],[-1,-1]);
      peak=Math.max(peak,n.block_count);
    } else {
      const a=walk(n.left_id,id,depth+1), c=walk(n.right_id,id,depth+1);
      assert.equal(n.block_count,a.block_count+c.block_count);
      for(let j=0;j<6;j++) assert.equal(b[j],(j<3?Math.min:Math.max)(a.bbox_xyz[j],c.bbox_xyz[j]));
    }
    return n;
  }
  if(mode==="tree") {
    walk(0,-1,0);
    assert.equal(reachable.size,nodes.length);
    if(trace.nodes_complete) assert.equal(peak,index.max_leaf_blocks);
    else assert(peak<=index.max_leaf_blocks && nodes.some(n=>n.collapsed));
  }
  let entered=0, edges=0, pruned=0, winner;
  const visited = new Set(), skipped = new Set();
  const queued=new Map();
  let active, activeLower, nextChild=1;
  for(const [i,e] of events.entries()) {
    assert.equal(e.seq,i);
    assert(kinds.has(e.kind));
    for(const k of ["lower_bound_chord2","best_chord2"])
      assert(Number.isFinite(e[k]) && e[k]>=0 && e[k]<=5);
    if(mode==="tree") {
      const n=nodes[e.node_id];
      assert(n && e.kind!=="fallback_scan");
      assert(Math.abs(e.lower_bound_chord2-lower(n.bbox_xyz))<4e-15);
      if(e.kind==="queue_child") {
        assert(visited.has(n.parent_id));
        if(i+1<events.length) {
          assert.equal(events[i+1].kind,"enter_node");
          assert.equal(events[i+1].node_id,e.node_id);
        }
      }
      if(e.kind==="enter_node") {
        assert(!n.collapsed);
        if(index.node_count>511 && !n.is_leaf) {
          assert.deepEqual([n.left_id,n.right_id],[nextChild,nextChild+1]);
          nextChild+=2;
        }
        if(n.parent_id!==-1) assert.equal(events[i-1].kind,"queue_child");
        assert(!visited.has(e.node_id) && !skipped.has(e.node_id));
        visited.add(e.node_id);
      }
      if(e.kind==="test_leaf" || e.kind==="update_best") assert(n.is_leaf && visited.has(e.node_id));
      if(e.kind==="prune_node") {
        if(n.parent_id!==-1) assert(visited.has(n.parent_id));
        assert(!visited.has(e.node_id) && !skipped.has(e.node_id));
        skipped.add(e.node_id);
      }
    } else {
      assert.equal(e.node_id,-1);
      if(mode==="fixed") {
        const token=e.cell_token;
        assert.match(token,/^[0-9a-f]+$/);
        if(e.kind==="queue_child") {
          assert(!queued.has(token));
          queued.set(token,e.lower_bound_chord2);
        } else if(e.kind==="enter_node") {
          assert.equal(e.lower_bound_chord2,queued.get(token),"fixed dequeue bound");
          active=token;
          activeLower=e.lower_bound_chord2;
          queued.delete(token);
        } else if(e.kind==="prune_node") {
          if(queued.has(token)) {
            assert.equal(e.lower_bound_chord2,queued.get(token));
            assert.equal(e.pruned_count,queued.size);
            queued.clear();
          } else assert.equal(e.pruned_count,1);
        } else {
          assert.equal(token,active);
          assert.equal(e.lower_bound_chord2,activeLower);
        }
      }
    }
    if(e.kind==="prune_node") {
      assert(e.lower_bound_chord2>e.best_chord2);
      pruned+=e.pruned_count??1;
    }
    if(e.kind==="enter_node" || e.kind==="queue_child") assert(e.lower_bound_chord2<=e.best_chord2);
    if(e.kind==="enter_node") entered++;
    if(e.kind==="test_leaf" || e.kind==="fallback_scan") {
      assert(Number.isInteger(e.edges_tested) && e.edges_tested>=0);
      edges+=e.edges_tested;
    }
    if("best_shape_id" in e) {
      assert(Number.isFinite(e.best_distance_radians) && e.best_distance_radians>=0 && e.best_distance_radians<=Math.PI);
      assert(e.best_edge_id>=0 && e.best_shape_id>=0);
      winner={shape_id:e.best_shape_id,edge_id:e.best_edge_id,distance_radians:e.best_distance_radians};
    }
  }
  if(mode==="tree" && index.node_count>511) assert.equal(nextChild,nodes.length);
  if(!truncated) {
    assert.equal(queued.size,0);
    assert.deepEqual([entered,edges,pruned],[stats.nodes_visited,stats.edges_tested,stats.subtrees_pruned]);
    assert.deepEqual(winner,results[0]);
    if(mode==="tree") for(const n of nodes) if(n.parent_id===-1 || visited.has(n.parent_id))
      assert(visited.has(n.node_id) || skipped.has(n.node_id));
  }
}

// The event stream is immutable across caps. Node rows only change when a
// previously folded pair is exposed. Even unvisited siblings retain their IDs.
function checkPrefix(shorter,longer) {
  const a=shorter.queries[0].trace,b=longer.queries[0].trace;
  assert.deepEqual(shorter,{...longer,queries:[{...longer.queries[0],trace:a}]});
  assert.deepEqual(a.events,b.events.slice(0,a.events.length));
  assert.equal(a.truncated,a.events.length<b.events.length || b.truncated);
  assert.equal(a.node_count,b.node_count);
  assert(a.nodes.length<=b.nodes.length);
  for(const n of a.nodes) {
    const other=b.nodes[n.node_id];
    assert.deepEqual(n,n.collapsed?{...other,left_id:-1,right_id:-1,collapsed:true}:other);
  }
}

// Compare against the pre-repair engine's entire preorder tree, independently
// mapping local IDs by child position. Never infer the path from the winner.
function checkOriginalTree(current,previous) {
  const a=current.queries[0].trace,b=previous.queries[0].trace;
  assert.deepEqual(current,{...previous,queries:[{...previous.queries[0],trace:a}]});
  assert.equal(a.node_count,b.nodes.length);
  assert.equal(a.truncated,b.truncated);
  const ids=[];
  function compare(local,full) {
    const n=a.nodes[local],source=b.nodes[full];
    ids[local]=full;
    const {collapsed,...row}=n;
    assert.deepEqual(row,{...source,node_id:local,parent_id:n.parent_id,left_id:n.left_id,right_id:n.right_id});
    if(!n.is_leaf && !collapsed) {
      compare(n.left_id,source.left_id);
      compare(n.right_id,source.right_id);
    }
  }
  compare(0,0);
  assert.deepEqual(a.events.map(e=>({...e,node_id:ids[e.node_id]})),b.events);
}

async function loadSnapshot(dir,target) {
  return !dir ? null : target==="js"
    ? await import(pathToFileURL(resolve(dir,"moons2.js")).href)
    : (await WebAssembly.instantiate(readFileSync(resolve(dir,"moons2.wasm")), {},
      {builtins:["js-string"], importedStringConstants:"_"})).instance.exports;
}

async function verifyDiagnostics(target, engine) {
  const old=await loadSnapshot(process.env.MOONS2_BASELINE_DIR,target);
  const candidate=await loadSnapshot(process.env.MOONS2_CANDIDATE_DIR,target);
  const point = (x,y=0) => ({type:"point",coordinates:[x,y]});
  const line = coordinates => ({type:"polyline",coordinates});
  const q = (coordinates=[0,0],max_results=1,max_distance_radians=Math.PI) =>
    ({type:"closest_edge",coordinates,max_results,max_distance_radians});
  const req = (shapes,query=q(),adaptive=true) => ({adaptive,shapes,queries:[query]});
  const both = {include_stats:true,include_trace:true};
  const call = data => engine.shape_query(typeof data==="string"?data:JSON.stringify(data));
  const parse = data => JSON.parse(call(data));
  const single=parse(fixedLowerRequest).queries[0].trace.events;
  assert.deepEqual(single.map(e=>e.kind),["queue_child","enter_node","update_best","test_leaf"]);
  for(const e of single) {
    assert.equal(e.cell_token,"3");
    assert(Math.abs(e.lower_bound_chord2-(2-Math.SQRT2))<3e-16,"fixed face 1 must retain its positive lower bound");
    assert.equal(e.lower_bound_chord2,single[0].lower_bound_chord2);
  }
  let compared=0;
  function baseline(data) {
    const input = typeof data==="string"?data:JSON.stringify(data);
    const expected = old?old.shape_query(input):call(input);
    assert.equal(call(input),expected);
    if(candidate) assert.equal(candidate.shape_query(input),expected);
    if(typeof data==="object" && data!==null && !Array.isArray(data)) {
      for(const opts of [{include_stats:false,include_trace:false},{max_trace_events:1},
        {include_stats:false,include_trace:false,max_trace_events:2048}])
        assert.equal(call({...data,...opts}),expected);
    }
    compared++;
    return JSON.parse(expected);
  }
  function matrix(data,mode) {
    const plain=baseline(data);
    assert.equal(plain.ok,true);
    const traced=parse({...data,...both});
    const stats=parse({...data,include_stats:true,include_trace:false});
    const trace=parse({...data,include_trace:true,include_stats:false});
    const [row]=traced.queries;
    assert.equal(row.stats.mode,mode);
    assert.deepEqual(trace,{...plain,queries:[{...plain.queries[0],trace:row.trace}]});
    assert.deepEqual(stats,{...plain,index_summary:traced.index_summary,
      queries:[{...plain.queries[0],stats:row.stats}]});
    assert.deepEqual(row.results,plain.queries[0].results);
    assert.equal(trace.index_summary,undefined);
    assert.equal(trace.queries[0].stats,undefined);
    assert.equal(stats.queries[0].trace,undefined);
    verifyReplay(traced,data.queries[0].coordinates);
    assert.deepEqual(parse(data),plain);
    return traced;
  }
  const cloud=Array.from({length:256},(_,i)=>point((i-128)*0.25,0));
  const small = req([point(0),point(30),point(20),point(10)],q([0,0],2));
  const scan=matrix(small,"scan").queries[0];
  const updates=scan.trace.events.filter(e=>e.kind==="update_best");
  assert.deepEqual(updates.map(e=>e.best_shape_id),[0,0,0,0]);
  assert.equal(updates[0].best_chord2,5);
  assert(updates.at(-1).best_chord2>0 && updates.at(-1).best_chord2<updates[1].best_chord2);
  const fixed = {...req([point(0),point(90),point(180)],q(),false),cell_level:0};
  const f=matrix(fixed,"fixed").queries[0];
  assert.equal(f.stats.subtrees_pruned,2);
  assert.equal(f.trace.events.at(-1).pruned_count,2);
  matrix(req(cloud,q([0,0],3,0.01),false),"fixed");
  for(const n of [0,1,2,16,31,32,33,256]) {
    const data=req(cloud.slice(0,n));
    const v=matrix(data,n<=32?"scan":"tree");
    assert.equal(v.index_summary.total_edges,n);
    if(n<=32) assert.equal(v.queries[0].trace.events[0].kind,"fallback_scan");
  }
  matrix(req([],q(),false),"fixed");
  const fullScan=matrix(req(cloud.slice(0,33),q([0,0],33)),"scan");
  assert.equal(fullScan.index_summary.mode,"tree");
  assert.equal(fullScan.queries[0].stats.nodes_visited,0);
  const collapsed=matrix(req(Array(256).fill(point(0))),"tree");
  assert.equal(collapsed.index_summary.node_count,1);
  assert.equal(collapsed.queries[0].stats.edges_tested,1);
  const miss=matrix(req(cloud,q([180,0],1,0.001)),"tree").queries[0];
  assert.deepEqual(miss.results,[]);
  assert.deepEqual(miss.trace.events.map(e=>e.kind),["prune_node"]);
  const data=req(cloud,q([7.5,0],4,0.2));
  const tree=matrix(data,"tree");
  assert(tree.queries[0].stats.subtrees_pruned>0);
  const complete=tree.queries[0].trace;
  assert(!complete.truncated);
  for(const cap of [1,2,complete.events.length-1,complete.events.length,2048]) {
    const cut=parse({...data,...both,max_trace_events:cap});
    assert.deepEqual(cut,{...tree,queries:[{...tree.queries[0],trace:{...complete,
      truncated:cap<complete.events.length,events:complete.events.slice(0,cap)}}]});
  }
  const route = line(Array.from({length:29},(_,i)=>[i,0]));
  const road=req([route],q([0,0],2));
  const bv=matrix(road,"tree");
  const bbox=bv.queries[0].trace.nodes[0].bbox_xyz;
  const pad=Math.sin(Math.PI/360)**2+32*Number.EPSILON;
  assert(Math.abs(bbox[5]-pad)<1e-17 && bbox[2]===-bbox[5] && bbox[3]>1);
  assert.equal(bv.queries[0].trace.nodes[0].block_count,7);
  const mixed=[line([[0,0],[90,0]]),...cloud.slice(0,64),point(3,1e-15)];
  for(const adaptive of [true,false]) {
    const mode=adaptive?"tree":"fixed";
    matrix(req(mixed,q([3,0],5,0),adaptive),mode);
    const tiny=matrix(req([point(1e-168),...cloud.slice(0,40)],q(),adaptive),mode);
    assert(tiny.queries[0].results[0].distance_radians>0);
    const arc=line([[0,0],[45,25]]);
    const sub=matrix(req([arc,point(3e-322)],q([3e-322,0],2,Number.MIN_VALUE),adaptive),adaptive?"scan":"fixed");
    assert.equal(sub.queries[0].results[1].distance_radians,Number.MIN_VALUE);
    const anti=matrix(req([point(179.9999995),...Array(40).fill(point(180))],
      q([0,0],1,3.14159264922647),adaptive),mode);
    assert.equal(anti.queries[0].results[0].shape_id,0);
  }
  const ring=[[[0,0],[1,0],[1,1],[0,1],[0,0]]];
  const batch={shapes:[{type:"polygon",coordinates:ring},...cloud.slice(0,36)],queries:[
    {type:"contains_point",coordinates:[0.5,0.5]},q(),{type:"intersects_polygon",coordinates:ring},q([0,0],128)]};
  const base=baseline(batch);
  const augmented=parse({...batch,include_stats:true});
  assert.deepEqual(augmented.queries.map(r=>r.stats?.mode),[undefined,"tree",undefined,"scan"]);
  assert.deepEqual(augmented.queries.map(({stats,...r})=>r),base.queries);
  assert(augmented.index_summary.total_edges>=40);
  assert.equal(parse({include_stats:true,shapes:[],queries:[]}).index_summary.total_edges,0);
  for(const queries of [[],[q(),q()],Array(257).fill(q()),[null],[{}],[batch.queries[0]],[batch.queries[2]],null,undefined])
    assert.equal(parse({shapes:[],queries,include_trace:true}).error_code,"InvalidInput");
  assert.equal(parse({cell_level:-1,shapes:[],queries:[],include_trace:true}).error_code,"InvalidInput");
  for(const key of ["include_stats","include_trace","max_trace_events"]) {
    const bad=key==="max_trace_events"?[0,-1,2049,0.5,1.5,true,false,"5"]:[0,1,"true","false"];
    for(const value of [...bad,null,{},[]]) {
      const failure=parse({...small,[key]:value});
      assert.equal(failure.ok,false);
      assert.equal(failure.error_code,"InvalidInput");
    }
  }
  for(const val of ["1e999","2048.0000000000001","0.9999999999999999999","1.0000000000000001"])
    assert.equal(parse('{"max_trace_\\u0065vents":'+val+',"queries":[],"shapes":[]}').error_code,"InvalidInput");
  for(const bad of ["{",null,[],{},{shapes:[],queries:[null]},req([point(181)]),
    req([line([[0,0],[180,0]])]),req([],q([0,0],129)),req([],q([0,0],1,-1)),{...small,adaptive:1},
    {...small,shapes:[...cloud,point(0)]},{...small,queries:Array(257).fill(q())}])
    assert.equal(baseline(bad).ok,false);
  assert.equal(parse({...req([...cloud,point(0)]),...both}).error_code,"ResourceLimit");
  const longLine=(start,n)=>line(Array.from({length:n+1},(_,i)=>[i%2?20:-20*(1+(i+start)/12000),0]));
  const limit=req([longLine(0,4000),longLine(4001,4000)],q([0,0],3));
  const normal=baseline(limit);
  assert(normal.ok);
  const max=parse({...limit,...both,max_trace_events:2048});
  assert.equal(max.index_summary.total_edges,8000);
  assert.equal(max.queries[0].stats.edges_tested,8000);
  assert.equal(max.queries[0].stats.subtrees_pruned,0);
  assert.deepEqual(max.queries[0].results,normal.queries[0].results);
  verifyReplay(max,[0,0]);
  const more=max.queries[0].trace;
  assert(more.truncated && more.events.length===2048 && more.node_count>2048);
  const def=parse({...limit,...both});
  verifyReplay(def,[0,0]);
  assert.equal(def.queries[0].trace.events.length,512);
  checkPrefix(def,max);
  if(candidate) checkOriginalTree(def,JSON.parse(candidate.shape_query(JSON.stringify({...limit,...both}))));
  // Exercise both sides of the table threshold. The 513-node tree can also
  // finish expansion: its numbering must not switch back to preorder then.
  for(const [edges,count] of [[1024,511],[1536,513]]) {
    const path=line(Array.from({length:edges+1},(_,i)=>[i%2?15:-15*(1+i/12000),0]));
    const input={...req([path]),...both};
    const short=parse({...input,max_trace_events:1});
    const middle=parse(input);
    const end=parse({...input,max_trace_events:2048});
    for(const response of [short,middle,end]) verifyReplay(response,[0,0]);
    assert.equal(short.index_summary.node_count,count);
    assert.equal(short.queries[0].trace.nodes.length,count===511?511:3);
    assert.equal(short.queries[0].trace.nodes_complete,count===511);
    assert(end.queries[0].trace.nodes_complete && !end.queries[0].trace.truncated);
    checkPrefix(short,middle);
    checkPrefix(middle,end);
    if(candidate) checkOriginalTree(end,JSON.parse(candidate.shape_query(JSON.stringify({...input,max_trace_events:2048}))));
  }
  // The polylines and query point use all 8,192 positions.
  const skew=skewRequest();
  assert.equal(createHash("sha256").update(JSON.stringify(skew)).digest("hex"),
    "a65568e297aab4f36e86ddce7f63ece198a838854b72da92340dea1770c3c007");
  const plainSkew=baseline(req(skew.shapes,skew.queries[0]));
  let prior;
  for(const cap of [1,2,3,511,512,513,2048]) {
    const input={...skew,max_trace_events:cap};
    const raw=call(input), response=JSON.parse(raw);
    verifyReplay(response,[0,0]);
    const {stats,trace,results}=response.queries[0];
    assert.deepEqual(results,plainSkew.queries[0].results);
    assert.equal(stats.edges_tested,7935);
    assert.equal(stats.subtrees_pruned,0);
    assert.equal(stats.nodes_visited,12721);
    assert.equal(trace.node_count,12721);
    assert(trace.truncated && !trace.nodes_complete && trace.events.length===cap);
    if(cap<=512) assert(Buffer.byteLength(raw)<256*1024);
    if(prior) checkPrefix(prior,response);
    if(candidate) checkOriginalTree(response,JSON.parse(candidate.shape_query(JSON.stringify(input))));
    if(cap===512) {
      const onlyTrace=parse({...input,include_stats:false});
      assert.deepEqual(onlyTrace.queries[0],{type:"closest_edge",results,trace});
      assert(!("index_summary" in onlyTrace));
      assert.deepEqual(parse({...input,include_trace:false}).queries[0].stats,stats);
    }
    prior=response;
  }
  // The event stream can be complete even when most of the BVH is folded.
  for(const addPole of [false,true]) {
    const shapes=addPole?[...skew.shapes.slice(0,-1),point(0,90)]:skew.shapes;
    const pole=req(shapes,q([0,90],1,0));
    const hit=baseline(pole);
    const input={...pole,...both,max_trace_events:addPole?512:1};
    const response=parse(input);
    verifyReplay(response,[0,90]);
    const {results,trace,stats}=response.queries[0];
    assert.deepEqual(results,hit.queries[0].results);
    assert(!trace.nodes_complete && !trace.truncated);
    assert(stats.nodes_visited<32 && stats.subtrees_pruned>0);
    if(addPole) {
      assert.equal(results[0].shape_id,255);
      assert(stats.nodes_visited>=2 && stats.edges_tested===1);
    } else {
      assert.deepEqual(results,[]);
      assert.equal(trace.nodes.length,1);
      assert(trace.nodes[0].collapsed && !trace.nodes[0].is_leaf);
      assert.deepEqual(trace.events.map(e=>e.kind),["prune_node"]);
    }
    if(candidate) checkOriginalTree(response,JSON.parse(candidate.shape_query(JSON.stringify(input))));
    assert.deepEqual(parse({...input,max_trace_events:2048}),response);
  }
  const extra=[...limit.shapes,point(1)];
  assert.equal(baseline(req(extra)).error_code,"ResourceLimit");
  assert.equal(parse({...req(extra),...both}).error_code,"ResourceLimit");
  const vertices=Array(192).fill(line([[0,0]]));
  assert.equal(parse({...req([...limit.shapes,...vertices]),...both}).error_code,"ResourceLimit");
  const boundary=req([...limit.shapes,...vertices.slice(0,189)]);
  assert.equal(parse({...boundary,...both}).index_summary.total_edges,8000); // 8192 positions including target
  assert.equal(parse({...req([...limit.shapes,...vertices.slice(0,190)]),...both}).error_code,"ResourceLimit");
  assert.equal(parse({...req([longLine(0,4096)]),...both}).error_code,"ResourceLimit");
  assert.equal(parse({...data,include_stats:true,queries:Array(256).fill(q())}).queries.length,256);
  // Repeatable differential cases. Change both the query and shape mix while
  // alternating short prefixes, no trace and complete traces on one instance.
  let seed=0x4b2026;
  const random=()=>((seed=(Math.imul(seed,1664525)+1013904223)>>>0)/4294967296);
  for(let i=0;i<48;i++) {
    const coord=()=>[random()*360-180,random()*180-90];
    const shapes=Array.from({length:10+i},()=>point(...coord()));
    if(i%3===0) shapes.push(line([coord(),coord(),coord()]));
    const sample=req(shapes,q(coord(),[1,1,2,8][i%4],[Math.PI,0.3,1.8][i%3]),i%5!==0);
    const original=baseline(sample);
    assert(original.ok);
    const rich=parse({...sample,...both,max_trace_events:i%2?2048:2});
    assert.deepEqual(rich.queries[0].results,original.queries[0].results);
    verifyReplay(rich,sample.queries[0].coordinates);
    assert.deepEqual(parse(sample),original);
  }
  assert.deepEqual(parse({...data,...both}),tree);
  const path=new URL("../docs/m4b-trace.json",import.meta.url);
  if(process.argv.includes("--write-fixture") && target==="js") {
    const cases=[road,fixed,small].map(r=>({request:{...r,...both},response:parse({...r,...both})}));
    writeFileSync(path,JSON.stringify({version:engine.version(),cases})+"\n");
  }
  const fixture=JSON.parse(readFileSync(path,"utf8"));
  assert.equal(fixture.version,engine.version());
  assert.equal(fixture.cases.length,3);
  for(const {request,response} of fixture.cases) assert.deepEqual(parse(request),response);
  console.log(target,"trace, fixed bounds, 7935 skew / 8000 edges and 2048-event prefix verified;",compared,
    old?"baseline responses compared byte-for-byte":"baseline cases (set MOONS2_BASELINE_DIR for prior engine)");
  if(candidate) console.log(target,"candidate full trees and event streams matched after ID mapping");
}
