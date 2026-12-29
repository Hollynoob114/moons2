"""Measure native index construction and warmed top-1 queries, or audit a saved CSV."""
import argparse
import csv
import itertools
import json
import math
import os
import statistics
import subprocess
import tempfile
from pathlib import Path

from verify import HERE, INDEX_ARGS, ROOT, check_rows, reference

LEGACY_MODES = ("MoonS2-L12", "MoonS2-L0", "Go-S2")
MODES = (*INDEX_ARGS, "Go-S2")
HEADER = ["round", "position", "mode", "build_us", "batch_us", "queries", "checksum"]


def schedule(modes):
    # Balance every launch position. The 0.1.2 archive used six orders twice.
    orders = list(itertools.permutations(modes))
    if modes == LEGACY_MODES:
        orders *= 2
    for block, order in enumerate(orders, start=1):
        for position, mode in enumerate(order, start=1):
            yield str(block), str(position), mode


def measure(answers, temp):
    build = subprocess.check_output(
        ["moon", "build", "scripts/coast", "--release", "--target", "native", "--output-json"],
        cwd=ROOT, encoding="utf8",
    )
    artifacts = [json.loads(line) for line in build.splitlines()]
    moon, = [item["path"] for item in artifacts if item.get("$message_type") == "artifact"
             and item["package"] == "Hollynoob114/moons2/scripts/coast"]
    go = temp / ("coast-go.exe" if os.name == "nt" else "coast-go")
    subprocess.run(["go", "build", "-mod=readonly", "-o", go, "."], cwd=HERE / "go", check=True)
    commands = {name: [moon, *flags] for name, flags in INDEX_ARGS.items()}
    commands["Go-S2"] = [go]
    env = dict(os.environ, GOMAXPROCS="1")
    for mode, cmd in commands.items():
        output = subprocess.check_output([*cmd, "--rows"], cwd=HERE, env=env, text=True)
        check_rows(mode, output, answers, stats=mode != "Go-S2")
    records = []
    for block, position, mode in schedule(MODES):
        output = subprocess.check_output(
            [*commands[mode], "--bench"], cwd=HERE, env=env, text=True
        )
        records.append([block, position, mode, *output.split()])
    return records


def summarize(records, answers, modes=MODES):
    # One warm-up pass and 30 timed passes contribute to the checksum.
    expected = 31 * math.fsum(distance for distance, _ in answers.values())
    for row, slot in zip(records, schedule(modes), strict=True):
        block, position, mode, build, batch, count, checksum = row
        if (block, position, mode) != slot or int(count) != 30 * len(answers):
            raise ValueError(f"Unexpected schedule or query count at {slot}")
        if not all(math.isfinite(float(x)) and float(x) > 0 for x in [build, batch, checksum]):
            raise ValueError(f"Invalid clock or checksum at {slot}")
        if abs(float(checksum) - expected) > 1e-7:
            raise ValueError(f"Wrong distance sum at {slot}")
    for mode in modes:
        sample = [row for row in records if row[2] == mode]
        build = [float(r[3]) / 1000 for r in sample]
        warm = [float(r[4]) / int(r[5]) for r in sample]
        for values, unit in [(build, "ms/build"), (warm, "us/query")]:
            print(f"{mode} {unit}: median {statistics.median(values):.4f} "
                  f"[{min(values):.4f}, {max(values):.4f}]")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    options = parser.add_mutually_exclusive_group(required=True)
    options.add_argument("--output", type=Path, help="Run the benchmark and create a new CSV")
    options.add_argument("--check-csv", type=Path, help="Check archived samples without running Go")
    args = parser.parse_args()
    answers = reference()
    if args.check_csv:
        with args.check_csv.open(encoding="utf8", newline="") as f:
            rows = csv.reader(f)
            if next(rows, None) != HEADER:
                raise ValueError("Incorrect CSV header")
            records = list(rows)
            modes = LEGACY_MODES if {r[2] for r in records} == set(LEGACY_MODES) else MODES
            summarize(records, answers, modes)
        return
    if args.output.exists():
        parser.error("Choose a new output file to preserve previous measurements")
    with tempfile.TemporaryDirectory() as tmp:
        records = measure(answers, Path(tmp))
    summarize(records, answers)
    with args.output.open("x", encoding="utf8", newline="") as f:
        csv.writer(f, lineterminator="\n").writerows([HEADER, *records])


if __name__ == "__main__":
    main()
