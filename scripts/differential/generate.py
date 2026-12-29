"""Offline reference generator. Never reads MoonS2, its binaries or its output."""
import argparse
import math
import random
import struct
from decimal import Decimal, localcontext
from functools import cache
from pathlib import Path

import s2sphere as s

if s.__version__ != "0.2.5":
    raise RuntimeError("requires s2sphere==0.2.5")


def point(lat, lng):
    return s.LatLng.from_degrees(lat, lng).to_point()


def bits(x):
    return struct.pack(">d", x).hex()


def cells():
    # Interleave level draws with coordinates to preserve the frozen RNG sequence.
    rng = random.Random(1217)
    samples = [(rng.uniform(-89.99, 89.99), rng.uniform(-180, 180), rng.randrange(31))
               for _ in range(2200)]
    samples.extend((lat, lng, level)
                   for lat in (-90, -89.999, -45, 0, 45, 89.999, 90)
                   for lng in (-180, -179.999, -135, -90, -45, 0, 45, 90, 135, 179.999, 180)
                   for level in (0, 1, 7, 15, 23, 30))
    for lat, lng, level in samples:
        p = point(lat, lng)
        cell = s.CellId.from_point(p).parent(level)
        # Permit only the two incident faces of a mathematical tie. Resolve
        # the other side independently by moving the other component 1 ulp
        # past the larger one. The fixed XYZ itself has just one legal ID.
        alternate = "-"
        a, b, _ = sorted(range(3), key=lambda i: -abs(p[i]))
        if abs(abs(p[a]) - abs(p[b])) <= 2**-52:
            if cell.face() % 3 == b:
                a, b = b, a
            q = list(p)
            q[b] = math.copysign(math.nextafter(abs(p[a]), math.inf), p[b])
            other = s.CellId.from_point(s.Point(*q)).parent(level)
            if other.face() != cell.face():
                alternate = other.to_token()
        edges = [n.to_token() for n in cell.get_edge_neighbors()]
        neighbors = sorted({n.to_token() for n in cell.get_all_neighbors(level)})
        yield [bits(lat), bits(lng), level, *map(bits, p), cell.to_token(), alternate,
               *edges, *neighbors]


@cache
def sincos(degrees):
    # Start at the binary64 radian value supplied to sin/cos, including
    # the rounding of the degree conversion. No host libm trigonometry.
    angle = Decimal.from_float(degrees * (math.pi / 180.0))
    with localcontext() as context:
        context.prec = 100
        square = -angle * angle
        sine = term_s = angle
        cosine = term_c = Decimal(1)
        for n in range(2, 102, 2):
            term_s *= square / (n * (n + 1))
            term_c *= square / ((n - 1) * n)
            sine += term_s
            cosine += term_c
        return float(sine), float(cosine)


def seams():
    # Include the full degrees grid above, both signs of every cube corner,
    # and adjacent binary64 inputs. A blanket snap to 45 degrees must fail.
    def around(values, limit):
        for value in values:
            yield value
            if value and value > -limit:
                yield math.nextafter(value, -math.inf)
            if value and value < limit:
                yield math.nextafter(value, math.inf)

    corner = 35.264389682754654
    lats = (-90, -89.999, -45, -corner, 0, corner, 45, 89.999, 90)
    lngs = (-180, -179.999, -135, -90, -45, 0, 45, 90, 135, 179.999, 179.999999999, 180)
    for lat in around(lats, 90):
        sin_lat, cos_lat = sincos(lat)
        for lng in around(lngs, 180):
            sin_lng, cos_lng = sincos(lng)
            p = s.Point(cos_lng * cos_lat, sin_lng * cos_lat, sin_lat)
            yield [bits(lat), bits(lng), s.CellId.from_point(p).to_token()]


def rect(lat, lng):
    return [(lat, lng), (lat, -lng), (-lat, -lng), (-lat, lng)]


def polygons():
    # Google S2 v0.12.0 s2polygon_test.cc:2135-2167, inner loop first.
    yield polygon([rect(3, 1), rect(4, 2)],
                  [(0, -4.7, 0), (6, -3, 0), (0, 1.7, 1), (-3.3, -1.3, 1), (0, .1, 0)])
    # In a gnomonic chart geodesics are straight segments. Integer chart
    # coordinates make containment exact and independent of spherical winding.
    for lat, lng in [(0, 179.99), (89.95, 70), (-89.95, -170), (35, 135), (-12, 31)]:
        c = point(lat, lng)
        east = s.Point(0, 0, 1).cross_prod(c).normalize()
        north = c.cross_prod(east)

        def ll(x, y):
            p = c + east * (x / 100) + north * (y / 100)
            pos = s.LatLng.from_point(p)
            return pos.lat().degrees, pos.lng().degrees

        for scale in (1, 3, 8):
            def box(r):
                return [ll(x*r*scale, y*r*scale) for x, y in [(1, 1), (-1, 1), (-1, -1), (1, -1)]]

            probes = [(*ll(x*scale, y*scale), int(2 < max(abs(x), abs(y)) < 7))
                      for x in (-8, -6, -1, 0, 4) for y in (-5, 0, 1, 9)]
            row = polygon([box(7), box(2)], probes)
            # Independent solid angle of a centered rectangle at distance 1.
            def omega(r):
                t = (r*scale/100)**2
                return 4 * math.atan2(t, math.sqrt(1 + 2*t))

            assert abs(row[0] - (omega(7) - omega(2))) < 1e-14
            yield row


def polygon(rings, probes):
    areas = []
    for ring in rings:
        a, b, c, d = [point(*ll) for ll in ring]
        areas.append(s.area(a, b, c) + s.area(a, c, d))
    queries = [(lat, lng, inside, s.CellId.from_point(point(lat, lng)).to_token())
               for lat, lng, inside in probes]
    return [abs(areas[0] - areas[1]), *(v for ring in rings for ll in ring for v in ll),
            *(v for query in queries for v in query)]


def caps():
    # Exhaustive independent intersection and containment oracle at all
    # allowed levels. No upstream choice of cover is recorded.
    for lat, lng, radius in [(89.9, 12, 13), (-88, 90, 19), (1, 179.8, 9),
                             (0, 45, 6), (35.264, 135, 12), (23, 113, 22)]:
        cap = s.Cap.from_axis_angle(point(lat, lng), s.Angle.from_degrees(radius))
        # Force excess roots at min_level, including a max_level which
        # cannot itself be emitted on the allowed 2,4 level sequence.
        for lo, hi, step, budget in [(0, 5, 1, 12), (1, 5, 2, 20), (2, 5, 3, 32),
                                     (2, 5, 2, 1), (3, 5, 1, 2)]:
            hits, inside = [], []

            def visit(cid):
                cell = s.Cell(cid)
                if not cap.may_intersect(cell):
                    return
                if cid.level() >= lo and (cid.level()-lo) % step == 0 and cap.contains(cell):
                    inside.append(cid.to_token())
                if cid.level() == hi:
                    hits.append(cid.to_token())
                else:
                    for child in cid.children():
                        visit(child)

            for face in range(6):
                visit(s.CellId.from_face_pos_level(face, 0, 0))
            assert hits and (inside or budget <= 2)
            if budget <= 2:
                # Each occupied root requires at least one exterior cell.
                roots = {s.CellId.from_token(t).parent(lo).id() for t in hits}
                assert len(roots) > budget
            yield [lat, lng, radius, lo, hi, step, budget, len(hits), *hits, *inside]


def generate():
    lines = ["// Generated by generate.py with s2sphere 0.2.5. Do not edit."]
    for group in (cells, polygons, caps, seams):
        lines.extend(["", "///|", f"let {group.__name__}_data : String ="])
        lines.extend("  #|" + " ".join(map(str, row)) for row in group())
    return ("\n".join(lines) + "\n").encode("ascii")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true")
    path = Path(__file__).with_name("vectors_test.mbt")
    data = generate()
    if parser.parse_args().check:
        if path.read_bytes() != data:
            raise SystemExit("fixture mismatch")
    else:
        path.write_bytes(data)
    print(f"{len(data)} bytes: {path.name}")
