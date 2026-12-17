// Exercise semantic checks even if a bad generator re-signs every changed row.
import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import { readFileSync } from "node:fs";
import { validate, verifySnapshot } from "./bench-adaptive.mjs";

const [main,small] = ["index","small"].map(name =>
  readFileSync(new URL("../docs/m25-" + name + ".csv",import.meta.url),"utf8"));
console.log("Clean:",validate(main,small));
verifySnapshot(main,small);
let count = 0;
function reject(name,re,isSmall,mutate) {
  const rows = (isSmall ? small : main).trimEnd().split(/\r?\n/);
  const fields = rows[0].split(",");
  mutate(rows,fields);
  const csv = rows.join("\n");
  assert.throws(() => validate(isSmall ? main : csv,isSmall ? csv : small),re,name);
  count++;
}
function change(name,match,patch,re,isSmall=false,sign=true) {
  reject(name,re,isSmall,(rows,keys) => {
    let changed = 0;
    rows.forEach((line,i) => {
      if (!match.test(line)) return;
      const values = line.split(",");
      for (const [field,edit] of Object.entries(patch)) {
        const j = keys.indexOf(field);
        assert.ok(j >= 0,field);
        values[j] = typeof edit === "function" ? edit(values[j]) : edit;
      }
      if (sign) values[values.length-1] =
        createHash("sha256").update(values.slice(0,-1).join(",")).digest("hex");
      rows[i] = values.join(",");
      assert.notEqual(rows[i],line,name);
      changed++;
    });
    assert.ok(changed,name);
  });
}
const a = /^native,point,global,100,adaptive,/;
const b = /^js,global,32,tree,/;
const scan = /^native,point,global,100,scan,/;
const inc = s => String(+s + 1);
for (const key of ["splits","max_leaf_blocks","edges_32","nodes_32"]) {
  change(key,a,{[key]:inc},/traversal/);
  change("small "+key,b,{[key]:inc},/ablation traversal/,true);
}
for (const key of ["splits","nodes_32"])
  change("large "+key,a,{[key]:"999999999"},/traversal/);
change("impossible splits",a,{splits:"100"},/traversal/);
change("identical adaptive",/^native,point,identical,5000,adaptive,/, {nodes_32:"33"},/traversal/);
change("one platform",/^native,line,local,100,adaptive,/,{nodes_32:inc},/cross-target/);
change("all platforms",/^[^,]+,hole,global,100,adaptive,/,{edges_32:s=>String(+s+4)},/fingerprint/);
change("same bad point stats",/^[^,]+,point,local,5000,adaptive,/,{nodes_32:inc},/traversal/);
change("wrong variant",a,{method:"fast"},/configuration/);
change("wrong target",b,{target:"wasm"},/ablation/,true);
change("round",b,{round:"4"},/ablation/,true);
change("small count",b,{edges_32:"1"},/ablation traversal/,true);
change("small repeats",b,{repeats:"2049"},/ablation timing/,true);
change("small batches",b,{batch_totals_us:s=>s.split(" ").reverse().join(" ")},/ablation timing/,true);
change("mode",a,{mode:"scan"},/traversal/);
change("count",a,{shapes:"99"},/configuration/);
change("repeats",a,{repeats:inc},/timing/);
change("calibration",a,{calibration_us:"8000"},/timing/);
change("zero tick",a,{clock_step_us:"0"},/timing/);
change("NaN",a,{query_us:"NaN"},/timing/);
change("reuse",a,{amortized_1024_us:inc},/timing/);
change("build",a,{build_ms:inc},/timing/);
change("subnormal times",scan,{query_us:"1e-300",amortized_1024_us:"1e-300",
  query_trials_us:Array(5).fill("1e-300").join(" "),batch_totals_us:Array(5).fill("1e-297").join(" "),
  clock_step_us:"1e-301"},/timing/);
change("winner",a,{winners:s=>s.replace(/^\d+/,"999")},/oracle/);
change("distance",a,{distances_rad:s=>s.replace(/^\S+/,"3")},/oracle/);
change("checksum",a,{row_sha256:"0"},/checksum/,false,false);
for (const flag of [false,true]) {
  reject("missing",/Missing/,flag,rows=>rows.pop());
  reject("duplicate",/unexpected|duplicate/i,flag,rows=>rows.push(rows[1]));
  reject("header",/header/,flag,rows=>rows[0]+=",extra");
  const lines = (flag ? small : main).split("\n");
  [lines[1],lines[2]] = [lines[2],lines[1]];
  const edited = lines.join("\n");
  assert.throws(() => verifySnapshot(flag ? main : edited,flag ? edited : small),/digest/);
  count++;
}
console.log("Rejected",count,"archive mutations");
