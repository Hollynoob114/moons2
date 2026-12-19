"""Recompute the anomalous S2 Java area from the source arcs, with mpmath 1.3.0."""

import json
from pathlib import Path
from mpmath import mp

mp.dps = 75


def point(pair):
    lng, lat = [mp.radians(mp.mpf(str(v))) for v in pair]
    return mp.cos(lng) * mp.cos(lat), mp.sin(lng) * mp.cos(lat), mp.sin(lat)


def cross(a, b):
    return (a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2],
            a[0] * b[1] - a[1] * b[0])


def chord(a, b):
    return mp.norm([x - y for x, y in zip(a, b)])


def angle(a, b):
    return mp.atan2(mp.norm(cross(a, b)), mp.fdot(a, b))


def on_arc(a, b, p):
    return abs(angle(a, p) + angle(p, b) - angle(a, b)) < mp.mpf("1e-65")


def area(vertices):
    a = vertices[0]
    return 2 * mp.fsum(mp.atan2(mp.fdot(a, cross(b, c)),
                               1 + mp.fdot(a, b) + mp.fdot(b, c) + mp.fdot(c, a))
                       for b, c in zip(vertices[1:-1], vertices[2:]))


def verify():
    path = Path(__file__).with_name("intersection-reference.jsonl")
    left, right, areas, loops = json.loads(path.read_text(encoding="ascii").splitlines()[18])
    assert len(left) == len(right) == len(loops) == 1
    a = list(map(point, left[0]))
    b = list(map(point, right[0]))
    candidates = a[:-1] + b[:-1]
    for u, v in zip(a, a[1:]):
        for x, y in zip(b, b[1:]):
            axis = cross(cross(u, v), cross(x, y))
            for sign in (-1, 1):
                p = tuple(sign * n / mp.norm(axis) for n in axis)
                if on_arc(u, v, p) and on_arc(x, y, p):
                    candidates.append(p)
    # Java supplies the cyclic order only. Each coordinate is recomputed
    # from the decimal input vertices or the two original great circles.
    exported = list(map(point, loops[0][1]))
    vertices = [min(candidates, key=lambda q: chord(p, q)) for p in exported]
    assert len(set(vertices)) == len(vertices) == 16
    assert max(map(chord, vertices, exported)) < mp.mpf("1e-14")
    result = area(vertices)
    assert abs(result - mp.mpf("0.00377084261212925504449134419602840406167862")) < mp.mpf("1e-44")
    assert abs(result - area(exported)) < mp.mpf("1e-16")
    assert abs(result - areas[2]) > mp.mpf("1e-11")
    print("Case 19, 75-digit area:", mp.nstr(result, 60))
    print("Java getArea():", areas[2])


if __name__ == "__main__":
    verify()
