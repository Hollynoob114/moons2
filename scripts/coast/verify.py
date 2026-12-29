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
INDEX_ARGS = {
    "MoonS2-L12": [],
    "MoonS2-L12-8": ["--compact"],
    "MoonS2-L0": ["--faces"],
}
TOLERANCE = 1e-12
SHA256 = {
    "shore.tsv": "2f3f8f18e4203d39fe8f173e74f419eb5f0b70acc45b4f2b15daec354c305222",
    "events.tsv": "ab248630515717c110d554f7c988bc6fe36566357689d541f1ea02f315c8d5f9",
    "java.tsv": "3c6d1446bd46ff9dd40759c1523c09c310d6f6b5e09ff08db9cd8704fd2f19ad",
    "nearby.tsv": "2175a134760e3b6c9bf0e52cc51eecadd9a0af7e92282fa5551680a74303dcb1",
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


def nearby_lines(answers):
    nearby = {}
    for row in (HERE / "data/nearby.tsv").read_text(encoding="utf8").splitlines():
        event, ids = row.split("\t")
        nearby[event] = set(map(int, ids.split(",")))
    if len(nearby) != 324 or sum(map(len, nearby.values())) != 332:
        raise ValueError("Incomplete 50 km reference")
    for key, (distance, _) in answers.items():
        if (distance * 6371010 <= 50000) != (key in nearby):
            raise ValueError(f"Inconsistent reference distance for {key}")
    return nearby


def check_candidates(name, output, answers, nearby):
    total = 0
    for event, row in zip(answers, output.splitlines(), strict=True):
        key, field = row.split("\t")
        ids = list(map(int, field.split(","))) if field else []
        if key != event or ids != sorted(set(ids)) or any(i not in range(134) for i in ids):
            raise ValueError(f"{name}: invalid candidate row {row}")
        missing = nearby.get(event, set()).difference(ids)
        if missing:
            raise ValueError(f"{name}: missed coastlines {missing} within 50 km of {event}")
        total += len(ids)
    print(f"  {name}: {total} region candidates, all 332 event/coastline pairs retained")


def verify(target, answers):
    cmd = ["moon", "run", "scripts/coast", "--target", target, "--release", "--"]
    normal = subprocess.check_output([*cmd, "--rows"], cwd=ROOT, text=True)
    tested = check_rows(f"{target} L12", normal, answers)
    nearby = nearby_lines(answers)
    for name, flags in INDEX_ARGS.items():
        if flags:
            rows = subprocess.check_output([*cmd, "--rows", *flags], cwd=ROOT, text=True)
            if normal != rows:
                raise ValueError(f"{target} {name}: results or traversal counts differ from L12")
        regions = subprocess.check_output([*cmd, "--candidates", *flags], cwd=ROOT, text=True)
        check_candidates(f"{target} {name}", regions, answers, nearby)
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
    print(f"  {target}: all three top-1 runs agree row for row, point lookup OK")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--target", choices=(*TARGETS, "all"), default="wasm-gc")
    args = parser.parse_args()
    oracle = reference()
    for backend in TARGETS if args.target == "all" else [args.target]:
        verify(backend, oracle)
