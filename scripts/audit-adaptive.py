"""Reproduce threshold comparisons or mutation tests in a disposable module."""
import csv
import hashlib
import io
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def copy_sources(dst):
    for base in [Path("."), Path("scripts/indexbench")]:
        (dst / base).mkdir(exist_ok=True, parents=True)
        for pattern in ("moon.mod", "moon.pkg", "*.mbt"):
            for path in (ROOT / base).glob(pattern):
                shutil.copyfile(path, dst / base / path.name)


def edit(path, old, new):
    source = path.read_text(encoding="utf-8")
    if source.count(old) != 1:
        raise ValueError(f"ambiguous mutation in {path.name}: {old}")
    path.write_text(source.replace(old, new), encoding="utf-8", newline="\n")


def small(dst):
    driver = dst / "scripts/indexbench/adaptive.mbt"
    text = driver.read_text(encoding="utf-8")
    start = text.index('  for kind in ["point", "line", "hole"]')
    driver.write_text(text[:start] + """
  for _ in 0..<3 {
    for n in [32, 100] {
      extended_scenario("point", "global", n)
      extended_scenario("point", "local", n)
    }
  }
}
""", encoding="utf-8")
    edit(driver, '["fixed12", "fixed20", "adaptive"]', '["adaptive"]')
    writer = csv.writer(sys.stdout, lineterminator="\n")
    fields = ["distribution", "shapes", "mode", "build_ms", "query_us", "build_trials_ms",
              "query_trials_us", "repeats", "edges_32", "nodes_32", "splits", "max_leaf_blocks",
              "clock_step_us", "calibration_us", "batch_totals_us"]
    writer.writerow(["target", "area", *fields[1:], "round", "row_sha256"])
    for target in ["js", "wasm-gc"] + (["native"] if "--native" in sys.argv else []):
        tree = dst / "s2_edge_tree.mbt"
        for mode in ["scan", "tree"]:
            shutil.copyfile(ROOT / tree.name, tree)
            if mode == "scan":
                edit(tree, "self.edge_count <= 32", "self.edge_count <= 128")
            else:
                edit(tree, "self.edge_count <= 32", "self.edge_count <= 0")
                edit(tree, "if self.points_only { 32 } else { 6 }",
                     "if self.points_only { if end-begin == 32 && depth == 0 { 16 } else { 32 } } else { 6 }")
            data = subprocess.check_output(["moon", "run", "scripts/indexbench",
                                            "--release", "--target", target, "adaptive"],
                                           cwd=dst, encoding="utf-8")
            rows = [r for r in csv.DictReader(io.StringIO(data)) if r["method"] == "adaptive"]
            if len(rows) != 12 or any(row["mode"] != mode for row in rows):
                raise ValueError("wrong threshold path")
            for i, row in enumerate(rows):
                values = [target, *(row[k] for k in fields), str(i // 4 + 1)]
                writer.writerow([*values, hashlib.sha256(",".join(values).encode()).hexdigest()])


def mutations(dst):
    search, tree = "s2_edge_search.mbt", "s2_edge_tree.mbt"
    black, white = "adaptive_test.mbt", "adaptive_wbtest.mbt"
    review = "adaptive_review_test.mbt"
    boundary = "adaptive_boundary_test.mbt"
    cases = [
        ("projection-side", boundary, "s2_cell.mbt", [
            ("left > err || inward_projection(a, b, x)", "left > 0.0")]),
        ("lost-height", boundary, "s2_cell.mbt", [
            ("@math.scalbn(ratio, de - ne))", "@math.scalbn(ratio, de - ne)) * 0.0")]),
        ("short-edge", boundary, "s2_cell.mbt", [
            ("Double::max(da, db) < 1024.0", "Double::max(da, db) < 0.0")]),
        ("point-slack", boundary, search, [
            ("+ 64.0 * DBL_EPSILON * DBL_EPSILON", "+ 1.0e-300")]),
        ("raw-pole", boundary, "s2_latlng.mbt", [
            ("== m_pi_2 && self.lng.radians.is_finite()", "== 10.0 && self.lng.radians.is_finite()")]),
        ("closed-hemisphere", boundary, "s2_cap.mbt", [
            ("if r2 == 2.0 {", "if r2 == 9.0 {")]),
        ("tiny-radius", boundary, "s2_cap.mbt", [
            ("self.tiny_radians > 0.0", "self.tiny_radians > 1.0")]),
        ("rounded-expansion", boundary, "s2_cap.mbt", [
            ("Double::min(a, b) > sum - Double::max(a, b)", "sum < 0.0")]),
        ("corridor-side", white, "s2_coverer.mbt", [
            ("if self.radius.length2 == 2.0 {", "if self.radius.length2 == 9.0 {")]),
        ("closed-contact", review, "s2_shape_index.mbt", [
            ("if !self.contacts.is_empty() {", "if self.contacts.is_empty() {")]),
        ("loose-long", review, tree, [("if length < 1.0e-7 {", "if length < 10.0 {")]),
        ("mixed-leaf", review, search, [("if k == 1 && node.bounds.low", "if fast && node.bounds.low")]),
        ("tiny", review, "s1.mbt", [("if d == 0.0 && x != y {", "if d < 0.0 && x != y {")]),
        ("false-zero", review, "s2_cell.mbt", [("if h == 0.0 {", "if h < 1.0e-15 {")]),
        ("exclusive-mixed", review, search, [("if d > self.limit {", "if d >= self.limit {")]),
        ("half-pad", white, tree, [("0.25 * (x * x", "0.125 * (x * x")]),
        ("skip-collapsed-id", white, tree, [("if items[i].id < items[begin].id {",
                                             "if items[i].id > items[begin].id {")]),
        ("skip-last-tail", black, search, [("else { self.indexed }, self.blocks.length())",
                                            "else { self.indexed + 1 }, self.blocks.length())")]),
        ("descendants", white, "s2_shape_index.mbt", [
            ("collect_bucket(self.descendant_buckets.get(cell), seen)", "collect_bucket(None, seen)")]),
        ("ancestor-gap", white, "s2_shape_index.mbt", [
            ("level > shared;", "level > shared + 1;")]),
        ("line-budget", white, "s2_line_cover.mbt", [
            ("extra / (n - 1)", "extra / n")]),
        ("line-seam", white, "s2_line_cover.mbt", [
            ("if east { u - pad } else { u + pad }", "if east { u + pad } else { u - pad }")]),
        ("tail", black, search, [
            ("else { self.indexed }, self.blocks.length())", "else { self.indexed }, if linear { self.blocks.length() } else { self.indexed })")]),
        ("sagitta", white, tree, [("pad = Double::max(pad, extra)", "pad = Double::max(pad, 0.0)")]),
        ("prune", black, search, [("if da <= db {\n          if da <= bound()", "if da <= db {\n          if da < 0.0")]),
        ("tie", black, search, [
            ("let item = (d, shape_id, edge_id)", "let item = (d, -shape_id, edge_id)"),
            ("hits.push({ distance_radians, shape_id, edge_id, })", "hits.push({ distance_radians, shape_id: -shape_id, edge_id, })")]),
        ("exclusive", black, search, [("if d <= limit {", "if d < limit {")]),
        ("chord-four", black, search, [("if now > old ||", "if d >= self.chord || now > old ||")]),
        ("fallback", white, tree, [("self.edge_count <= 32", "self.edge_count <= 10000")]),
    ]
    def test(name):
        return subprocess.run(["moon", "test", name, "--target", "js", "--release"],
                              text=True, encoding="utf-8", errors="replace", cwd=dst,
                              stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    for suite in [black, white, review, boundary]:
        clean = test(suite)
        if clean.returncode or "failed: 0" not in clean.stdout:
            raise RuntimeError(clean.stdout[:1500])
    for label, suite, file, changes in cases:
        for old, new in changes:
            edit(dst / file, old, new)
        result = test(suite)
        shutil.copyfile(ROOT / file, dst / file)
        failed = re.findall(r"test (adaptive[^:]+\.mbt:\d+) .*?failed: (.*)", result.stdout)
        if not result.returncode or not failed or not re.search(r"failed: [1-9]", result.stdout):
            raise RuntimeError(label + ": " + result.stdout[:1500])
        print(label, len(failed), failed[0][0], failed[0][1][:145])


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="moons2-audit-") as temp:
        directory = Path(temp)
        copy_sources(directory)
        if sys.argv[1:] in (["--small"], ["--small", "--native"]):
            small(directory)
        elif sys.argv[1:] == []:
            mutations(directory)
        else:
            raise SystemExit("usage: audit-adaptive.py [--small [--native]]")
