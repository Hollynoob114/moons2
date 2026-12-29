"""Replay the bundled events against exhaustive Google S2 Java answers."""
import argparse
import hashlib
import math
import statistics
import subprocess
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
TARGETS = ("wasm-gc", "js", "wasm", "native")
TOLERANCE = 1e-12
SHA256 = {
    "shore.tsv": "2f3f8f18e4203d39fe8f173e74f419eb5f0b70acc45b4f2b15daec354c305222",
    "events.tsv": "ab248630515717c110d554f7c988bc6fe36566357689d541f1ea02f315c8d5f9",
    "java.tsv": "3c6d1446bd46ff9dd40759c1523c09c310d6f6b5e09ff08db9cd8704fd2f19ad",
}


def reference():
    for name, expected in SHA256.items():
        if hashlib.sha256((HERE / "data" / name).read_bytes()).hexdigest() != expected:
            raise ValueError(f"Fixture differs from the recorded snapshot: {name}")
    answers = {}
    for line in (HERE / "data/java.tsv").read_text(encoding="utf8").splitlines():
        event, best, second, ids = line.split("\t")
        accepted = ids.split(",")
        if (float(second) - float(best) > TOLERANCE) != (len(accepted) == 1):
            raise ValueError(f"Inconsistent reference tie for {event}")
        answers[event] = (float(best), accepted)
    if len(answers) != 1507:
        raise ValueError("Expected 1,507 distinct events")
    return answers


def check_rows(name, output, answers, *, stats=True):
    rows = output.splitlines()
    if len(rows) != len(answers):
        raise ValueError(f"{name}: got {len(rows)} rows, expected {len(answers)}")
    errors = []
    tested = []
    for event, row in zip(answers, rows):
        key, line, segment, angle, *work = row.split("\t")
        best, ids = answers[event]
        if key != event or f"{line}:{segment}" not in ids:
            raise ValueError(f"{name}: expected {event} {ids}, got {key} {line}:{segment}")
        distance = float(angle)
        error = abs(distance - best)
        if not math.isfinite(distance) or distance < 0 or error > TOLERANCE:
            raise ValueError(f"{name}: {event} expected {best} rad, got {angle}")
        errors.append(error)
        if stats:
            edges, visited, pruned = map(int, work)
            if not (0 < edges <= 4994 and visited > 0 and pruned >= 0):
                raise ValueError(f"{name}: invalid traversal counts for {event}")
            tested.append(edges)
    unique = sum(len(ids) == 1 for _, ids in answers.values())
    print(f"{name}: {len(rows)} OK ({unique} unique, {len(rows)-unique} tied), "
          f"max error {max(errors):.3g} rad")
    if tested:
        p95 = sorted(tested)[math.ceil(0.95 * len(tested)) - 1]
        print(f"  tested {sum(tested)} edges, median {statistics.median(tested)}, "
              f"p95 {p95}, max {max(tested)}")
    return sum(tested)


def verify(target, answers):
    cmd = ["moon", "run", "scripts/coast", "--target", target, "--release", "--"]
    normal = subprocess.check_output([*cmd, "--rows"], cwd=ROOT, text=True)
    faces = subprocess.check_output([*cmd, "--rows", "--faces"], cwd=ROOT, text=True)
    tested = check_rows(f"{target} L12", normal, answers)
    if normal != faces:
        raise ValueError(f"{target}: L0 and L12 results or traversal counts differ")
    summary = subprocess.check_output(cmd, cwd=ROOT, text=True)
    expected = (
        "us6000m0xj 46.56 km coastline 67 segment 27 "
        "324 of 1507 epicenters within 50 km of the mapped coastline "
        f"L12 tested {tested} of 7525958 point-edge pairs"
    )
    if summary.split() != expected.split():
        raise ValueError(f"{target}: unexpected coastline summary {summary!r}")
    sample = subprocess.check_output(
        [*cmd, "--point", "37.4933", "137.2491"], cwd=ROOT, text=True
    )
    if sample.split() != "Point 46.56 km coastline 67 segment 27".split():
        raise ValueError(f"{target}: unexpected point result {sample!r}")
    print(f"  {target} L0 matches L12 row for row, point lookup OK")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--target", choices=(*TARGETS, "all"), default="wasm-gc")
    args = parser.parse_args()
    oracle = reference()
    for backend in TARGETS if args.target == "all" else [args.target]:
        verify(backend, oracle)
