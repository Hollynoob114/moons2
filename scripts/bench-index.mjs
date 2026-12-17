// One release process per target, run serially. Redirect stdout to save CSV.
import { execFileSync } from "node:child_process";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { answers } from "./indexbench/reference.mjs";

const cwd = fileURLToPath(new URL("../", import.meta.url));
const targets = ["js", "wasm-gc"];
if (process.argv.includes("--native")) targets.push("native");
const header = "kind,distribution,shapes,level,build_ms,index_us,scan_us,chord_us,max_points_per_bucket,winners,distances_rad";
const csv = ["target," + header];
const oracle = answers();
const saved = process.argv.includes("--check-csv")
  ? readFileSync(new URL("../docs/m2-index.csv", import.meta.url), "utf8").trim().split(/\r?\n/)
  : null;
if (saved && (saved.shift() !== csv[0] || saved.length !== targets.length * 36))
  throw new Error("Unexpected saved CSV header or row count");

function rowsFor(target) {
  if (saved) {
    const prefix = target + ",";
    return saved.filter(line => line.startsWith(prefix)).map(line => line.slice(prefix.length));
  }
  const lines = execFileSync("moon", ["run", "scripts/indexbench", "--release", "--target", target], {
    cwd, encoding: "utf8", stdio: ["ignore", "pipe", "inherit"],
  }).trim().split(/\r?\n/);
  if (lines.shift() !== header) throw new Error("Unexpected header on " + target);
  return lines;
}

for (const target of targets) {
  const lines = rowsFor(target);
  let maxError = 0;
  const missing = new Set();
  for (const kind of ["point", "line", "hole"])
    for (const area of ["global", "local"])
      for (const n of [100, 1000, 5000])
        for (const level of [12, 20]) missing.add([kind, area, n, level].join(","));
  for (const line of lines) {
    const row = line.split(",");
    const key = row.slice(0, 4).join(",");
    const scenario = row.slice(0, 3).join(",");
    const point = row[0] === "point";
    const positive = x => Number.isFinite(+x) && +x > 0;
    if (row.length !== 11 || !missing.delete(key) || !row.slice(4, 7).every(positive) ||
        (point ? !positive(row[7]) || !positive(row[8]) : row[7] || row[8]) ||
        !/^\d+\/\d+( \d+\/\d+){31}$/.test(row[9])) {
      throw new Error("Invalid row on " + target + ": " + line);
    }
    const ids = row[9].split(" "), distances = row[10].split(" ");
    if (distances.length !== 32) throw new Error("Missing distances: " + key);
    for (const [q, [shape, edge, rad]] of oracle.get(scenario).entries()) {
      const error = Math.abs(+distances[q] - rad);
      if (ids[q] !== shape + "/" + edge || !positive(distances[q]) || error > 1e-14)
        throw new Error(`${target} ${key} q=${q}: got ${ids[q]}/${distances[q]}, expected ${shape}/${edge}/${rad}`);
      maxError = Math.max(maxError, error);
    }
    csv.push(target + "," + line);
  }
  if (missing.size) throw new Error("Missing " + [...missing].join(" / "));
  console.error(`${target} verified ${lines.length} configurations, ${lines.length * 32} queries, max error ${maxError} rad`);
}
if (!saved) console.log(csv.join("\n"));
