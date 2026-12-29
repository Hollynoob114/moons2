"""Generate edge and corner contacts independently of Cap.may_intersect."""
import argparse
import math
import random
import shutil
import struct
import subprocess
import tempfile
from decimal import Decimal, getcontext
from pathlib import Path

from s2sphere import Cell, CellId

ROOT = Path(__file__).resolve().parents[2]
LEVELS = (0, 1, 2, 4, 9, 12, 15, 21, 25, 28, 30)
TARGETS = ("wasm-gc", "js", "wasm", "native")


def vector(point):
    return tuple(Decimal(point[i]) for i in range(3))


def dot(a, b):
    return sum(x * y for x, y in zip(a, b))


def unit(v):
    length = dot(v, v).sqrt()
    return tuple(x / length for x in v)


def above(x):
    return float(x) if Decimal(float(x)) > x else math.nextafter(float(x), math.inf)


def below(x):
    return float(x) if Decimal(float(x)) < x else math.nextafter(float(x), 0)


def contacts():
    rng = random.Random(61003)
    getcontext().prec = 80
    for trial in range(90):
        for level in LEVELS:
            leaf = CellId.from_face_ij(trial % 6, rng.randrange(1 << 30), rng.randrange(1 << 30))
            cell = Cell(leaf.parent(level))
            for k in range(4):
                a = vector(cell.get_vertex_raw(k))
                b = vector(cell.get_vertex_raw((k + 1) % 4))
                edge = vector(cell.get_edge_raw(k))
                previous = vector(cell.get_edge_raw((k + 3) % 4))
                # Each plane supports the entire cell. At a corner use the
                # sum of the two incident inward normals.
                corner = tuple(x + y for x, y in zip(previous, edge))
                fraction = Decimal(rng.choice([0.5, 0.00001, 0.01, 0.9, 0.99999999]))
                for t, plane in [(0, corner), (fraction, edge)]:
                    witness = unit(tuple((1 - t) * x + t * y for x, y in zip(a, b)))
                    offset = Decimal(rng.choice([1e-10, 1e-7, 1e-4, 0.015, 0.15, 0.6, 1, 3, 11, 10000]))
                    axis = unit(tuple(x - offset * y for x, y in zip(witness, unit(plane))))
                    # Use the exact binary64 center sent to MoonBit.
                    center = tuple(Decimal(float(x)) for x in axis)
                    direction = unit(center)
                    height = 1 - dot(direction, witness)
                    short = below(height * Decimal("0.98"))
                    side = dot(direction, unit(plane))
                    if side >= 0 or side * side <= Decimal(short) * (2 - Decimal(short)):
                        raise ValueError("Short cap must miss even the supporting plane")
                    values = (*center, above(height), below(2 - height), short)
                    bits = " ".join(struct.pack(">d", float(x)).hex() for x in values)
                    yield f"  #|{cell.id().to_token()} {bits}\n"


TEST = r'''
///|
fn decode(field : StringView) -> Double raise {
  @string.parse_uint64(field, radix=16).reinterpret_as_double()
}

///|
test "outward contact, antipodal exclusion, separated control" {
  for line in contacts.split("\n") {
    let r = line.split(" ").to_array()
    let cell = @moons2.S2Cell::from_id(@moons2.S2CellId::from_token(r[0].to_owned()).unwrap())
    let axis = @moons2.S2Point::from_raw(decode(r[1]), decode(r[2]), decode(r[3]))
    assert_true(axis.is_unit())
    let cap = @moons2.S2Cap::from_center_height_checked(axis, decode(r[4])).unwrap()
    let large = @moons2.S2Cap::from_center_height_checked(axis.neg(), decode(r[5])).unwrap()
    let short = @moons2.S2Cap::from_center_height_checked(axis, decode(r[6])).unwrap()
    if !cap.may_intersect(cell) { fail("missed contact \{line}") }
    if large.contains_cell(cell) { fail("false containment \{line}") }
    if short.may_intersect(cell) { fail("separated control \{line}") }
  }
}
'''


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--target", choices=(*TARGETS, "all"), default="wasm-gc")
    args = parser.parse_args()
    rows = list(contacts())
    if len(rows) != 7920:
        raise ValueError("Incomplete contact sweep")
    with tempfile.TemporaryDirectory(prefix="moons2-contacts-") as tmp:
        directory = Path(tmp)
        for pattern in ("moon.mod", "moon.pkg", "*.mbt"):
            for path in ROOT.glob(pattern):
                if not path.name.endswith("test.mbt"):
                    shutil.copyfile(path, directory / path.name)
        probe = directory / "probe"
        probe.mkdir()
        (probe / "moon.pkg").write_text(
            'import { "Hollynoob114/moons2", "moonbitlang/core/string" } for "test"\n',
            encoding="utf8",
        )
        (probe / "contact_test.mbt").write_text(
            "///|\nlet contacts : String =\n" + "".join(rows) + TEST, encoding="utf8"
        )
        for target in TARGETS if args.target == "all" else [args.target]:
            subprocess.run(["moon", "test", "probe", "--release", "--target", target],
                           cwd=directory, check=True)
            print(f"{target}: {len(rows)} contacts, complements and separated controls OK")


if __name__ == "__main__":
    main()
