"""Builds the arena scenery: longhall, longship, stones, fence, torches and small clutter.

usage: build_props.py <output dir>
"""
import sys

import numpy as np

from glb import Surface, write_glb
from shapes import box, grid, lathe, merge, move, rotation, shade, tube

OUT = sys.argv[1]
rng = np.random.default_rng(872)
nodes = []
Y, X, Z = (0, 1, 0), (1, 0, 0), (0, 0, 1)


def node(name, parts):
    by = {}
    for material, part, colour, crease in parts:
        p, n, u, t = shade(part[0], part[2], part[1], crease)
        by.setdefault(material, Surface(material)).add(p, n, u, t, np.tile((*colour, 1), (len(p), 1)))
    nodes.append((name, list(by.values())))


def beam(a, b, w, uv=1.0):
    a, b = np.asarray(a, float), np.asarray(b, float)
    d = b - a
    ln = np.linalg.norm(d)
    d /= ln
    ref = np.array([0, 1.0, 0]) if abs(d[1]) < 0.9 else np.array([1.0, 0, 0])
    x = np.cross(ref, d); x /= np.linalg.norm(x)
    rot = np.stack([x, np.cross(d, x), d], -1)
    return move(box((w, w, ln), uv_scale=uv), (a + b) / 2, rot=rot)


def longhall():
    parts = []
    L, W, H, R = 22.0, 7.0, 2.3, 6.2
    wood, dark = (0.85, 0.8, 0.75), (0.5, 0.42, 0.36)
    for s in (-1, 1):  # bowed long walls
        zs = np.linspace(-L / 2, L / 2, 9)
        bow = W / 2 * (1 - 0.12 * (zs / (L / 2)) ** 2)
        wall = [[(s * (b + 0.0), y, z) for z, b in zip(zs, bow)] for y in (-0.6, H)]
        p, uv, t = grid(wall, (7, 1.0))
        parts.append(("planks", (p, uv, t if s < 0 else t[:, ::-1]), wood, 30))
        for z, b in zip(zs, bow):
            parts.append(("wood", beam((s * (b + 0.1), -0.5, z), (s * (b + 0.1), H + 0.2, z), 0.26), dark, 30))
            parts.append(("wood", beam((s * (b + 1.5), -0.6, z), (s * (b + 0.1), H - 0.4, z), 0.18), dark, 30))
        rows = []
        for u in np.linspace(0, 1, 7):
            y = R + (H - 0.55 - R) * u - 0.45 * np.sin(u * np.pi)
            rows.append([(s * ((b + 0.95) * u), y + 0.5 * (abs(z) / (L / 2)) ** 2 * (1 - u), z * 1.05) for z, b in zip(zs, bow)])
        p, uv, t = grid(rows, (9, 2.6))
        t = t if s > 0 else t[:, ::-1]
        parts.append(("thatch", (p, uv, t[:, ::-1]), (1, 1, 1), 50))
        under = p - [0, 0.25, 0]
        parts.append(("thatch", (under, uv, t), (0.35, 0.32, 0.3), 50))
    for s in (-1, 1):  # gables with crossed boards
        z, b = s * L / 2, W / 2 * 0.88
        tri = np.array([(-b, -0.6, z), (b, -0.6, z), (b, H, z), (0, R + 0.2, z), (-b, H, z)])
        t = np.array([(0, 1, 2), (0, 2, 4), (4, 2, 3)])
        uv = tri[:, :2] * 0.3
        parts.append(("planks", (tri, uv, t if s > 0 else t[:, ::-1]), wood, 30))
        e = z * 1.06
        for q in (-1, 1):
            parts.append(("wood", beam((q * (b + 1.0), H - 0.75, e), (-q * 0.7, R + 1.35, e), 0.2), dark, 30))
            head = [(-q * 0.7, R + 1.35, e), (-q * 1.0, R + 1.8, e), (-q * 1.4, R + 1.95, e), (-q * 1.75, R + 1.75, e), (-q * 1.95, R + 1.45, e)]
            parts.append(("wood", tube(head, [0.13, 0.16, 0.17, 0.12, 0.04], 6), dark, 60))
    z = L / 2 + 0.03
    parts.append(("wood", move(box((1.5, 2.1, 0.12)), (0, 0.75, z)), (0.42, 0.3, 0.2), 30))
    for x in (-0.86, 0.86):
        parts.append(("wood", move(box((0.24, 2.5, 0.24)), (x, 0.85, z + 0.04)), dark, 30))
    parts.append(("wood", move(box((2.2, 0.3, 0.28)), (0, 2.05, z + 0.04)), dark, 30))
    parts.append(("glow", move(box((0.6, 0.35, 0.02)), (0, 3.6, z + 0.02)), (1, 0.55, 0.2), 30))
    node("longhall", parts)


def longship():
    parts = []
    L, B = 19.0, 2.35
    stations = np.linspace(-1, 1, 25)

    def section(u, inset=0.0):
        taper = (1 - abs(u) ** 2.6) ** 0.8
        half = max(0.05, B * taper) - inset
        keel = 0.0 + 1.5 * abs(u) ** 3.2
        gun = 1.15 + 1.9 * abs(u) ** 3
        a = np.linspace(-1, 1, 11)
        return [(half * np.sign(q) * abs(q) ** 0.55, keel + inset + (gun - keel - inset) * abs(q) ** 2.1, u * L / 2) for q in a]

    outer = [section(u) for u in stations]
    p, uv, t = grid(outer, (2.0, 7))
    parts.append(("planks", (p, uv[:, ::-1], t[:, ::-1]), (0.62, 0.5, 0.4), 40))
    p, uv, t = grid([section(u, 0.05) for u in stations], (2.0, 7))
    parts.append(("planks", (p, uv[:, ::-1], t), (0.42, 0.36, 0.3), 40))
    for side in (0, -1):
        parts.append(("wood", tube([o[side] for o in outer], 0.07, 6, (1, 20)), (0.55, 0.4, 0.28), 60))
    for s in (-1, 1):  # curled stems
        u = np.linspace(0, 1, 14)
        path = [(0, 2.6 + 2.3 * v - 0.25 * np.sin(v * 5), s * (L / 2 - 0.2 + 0.8 * np.sin(v * 2.2) - 0.9 * max(0, v - 0.75) * 4)) for v in u]
        parts.append(("wood", tube(path, 0.17 - 0.1 * u, 8, (1, 6)), (0.45, 0.31, 0.2), 60))
    for i, z in enumerate(np.linspace(-5.6, 5.6, 9)):
        parts.append(("wood", move(box((B * 1.7, 0.06, 0.3)), (0, 0.75, z)), (0.6, 0.48, 0.36), 30))
        for s in (-1, 1):
            u = z / (L / 2)
            half = B * (1 - abs(u) ** 2.6) ** 0.8
            disc = lathe([(0.44, 0), (0.43, 0.03), (0.12, 0.06), (0.11, 0.12), (0.01, 0.16)], 20, axis="z")
            disc = move(disc, (s * (half + 0.06), 1.12 + 1.9 * abs(u) ** 3, z), rot=rotation(Y, 90 * s))
            colour = (0.55, 0.13, 0.09) if (i + (s > 0)) % 2 else (0.72, 0.58, 0.26)
            parts.append(("wood", disc, colour, 40))
    parts.append(("wood", tube([(0, 0.2, 0.3), (0, 9.2, 0.3)], [0.15, 0.09], 8, (1, 8)), (0.55, 0.42, 0.3), 60))
    parts.append(("wood", tube([(-4.0, 7.9, 0.45), (4.0, 7.9, 0.45)], 0.09, 8, (1, 8)), (0.5, 0.38, 0.27), 60))
    sail = []
    for v in np.linspace(0, 1, 5):  # furled sail
        sail.append([(-3.7 + 7.4 * v, 7.72 - 0.12 * np.sin(v * np.pi * 6) - 0.05, 0.45)])
    x = np.linspace(-3.7, 3.7, 30)
    parts.append(("cloth", tube(np.stack([x, 7.68 - 0.06 * np.abs(np.sin(x * 2.4)), np.full(30, 0.45)], -1), 0.2 + 0.05 * np.abs(np.sin(x * 2.4)), 8, (1, 8)), (0.78, 0.7, 0.56), 60))
    for s in (-1, 1):
        parts.append(("wood", tube([(0, 9.0, 0.3), (0, 2.6, s * L / 2 * 0.93)], 0.016, 4), (0.4, 0.33, 0.24), 60))
        parts.append(("wood", tube([(0, 8.6, 0.3), (s * B, 1.2, -1.0)], 0.016, 4), (0.4, 0.33, 0.24), 60))
    node("longship", parts)


def rock(name, size, seed, runes=False):
    r = np.random.default_rng(seed)
    dirs = r.normal(size=(9, 3)); dirs /= np.linalg.norm(dirs, axis=1)[:, None]
    cut = r.uniform(0.55, 0.95, 9)
    rows = []
    for a in np.linspace(0.02, np.pi - 0.02, 15):
        ring = []
        for b in np.linspace(0, 2 * np.pi, 22, endpoint=False):
            d = np.array([np.sin(a) * np.sin(b), -np.cos(a), np.sin(a) * np.cos(b)])
            m = 1.0
            for q, c in zip(dirs, cut):
                k = d @ q
                if k * m > c:
                    m = c / k
            ring.append(d * m * (1 + 0.05 * np.sin(d @ dirs[0] * 9) + 0.04 * np.sin(d @ dirs[1] * 17)) * size)
        rows.append(ring)
    node(name, [("rock", grid(rows, (2 * max(size), 1 * max(size)), close=True), (1, 1, 1), 38)])


def runestone():
    prof = [(0.62, 0), (0.66, 0.5), (0.62, 1.2), (0.52, 1.8), (0.3, 2.25), (0.04, 2.4)]
    rows = []
    for w, y in prof:
        ring = []
        for a in np.linspace(0, 2 * np.pi, 16, endpoint=False):
            c, s = np.cos(a), np.sin(a)
            ring.append((w * np.sign(s) * abs(s) ** 0.6 + 0.05 * y, y - 0.2, 0.16 * np.sign(c) * abs(c) ** 0.6 * (0.6 + 0.4 * w / 0.66)))
        rows.append(ring)
    parts = [("rock", grid(rows, (3, 2), close=True, caps=True), (0.95, 0.95, 1), 45)]
    # Serpent band with rune staves, picked out in red ochre.
    path = [(0.05 + 0.42 * np.sin(u * 5.4) * (1 - 0.35 * u), 0.25 + 1.55 * u, 0.158 - 0.02 * u) for u in np.linspace(0, 1, 50)]
    parts.append(("wood", tube(path, 0.03 * np.linspace(1, 0.45, 50), 6), (0.50, 0.13, 0.08), 60))
    for i in range(2, 48, 3):
        p = np.array(path[i])
        parts.append(("wood", move(box((0.014, 0.085, 0.02)), p + [0.075, 0.03, 0], rot=rotation(Z, rng.uniform(-25, 25))), (0.50, 0.13, 0.08), 30))
    node("runestone", parts)


def fence():
    """Hazel poles and rope around the duelling ground."""
    parts, n, radius = [], 24, 12.45
    tops = []
    for i in range(n):
        a = 2 * np.pi * i / n
        base = np.array([radius * np.sin(a), 0, radius * np.cos(a)])
        lean = rng.normal(0, 0.05, 3) * [1, 0, 1]
        h = 0.95 + rng.uniform(-0.05, 0.08)
        pts = [base - [0, 0.2, 0], base + lean * 0.5 + [0, h * 0.5, 0], base + lean + [0, h, 0]]
        parts.append(("bark", tube(pts, [0.045, 0.04, 0.034], 7, (0.6, 1.4)), (1.1, 1, 0.9), 60))
        tops.append(base + lean + [0, h - 0.12, 0])
    for i in range(n):
        a, b = tops[i], tops[(i + 1) % n]
        for drop, sag in ((0, 0.14), (0.38, 0.1)):
            pts = [a + (b - a) * u - [0, drop + sag * 4 * u * (1 - u), 0] for u in np.linspace(0, 1, 9)]
            parts.append(("rope", tube(pts, 0.013, 5, (0.3, 26)), (0.75, 0.64, 0.45), 80))
    node("fence", parts)


def clutter():
    parts = [("wood", tube([(0, -0.3, 0), (0, 1.75, 0)], [0.06, 0.045], 8, (1, 4)), (0.42, 0.32, 0.24), 60)]
    ring = lambda y, r: tube([(r * np.sin(a), y, r * np.cos(a)) for a in np.linspace(0, 2 * np.pi, 17)], 0.012, 5)
    parts += [("iron", ring(1.75, 0.1), (0.4, 0.38, 0.38), 60), ("iron", ring(2.0, 0.17), (0.4, 0.38, 0.38), 60)]
    for a in np.linspace(0, 2 * np.pi, 6, endpoint=False):
        parts.append(("iron", tube([(0.09 * np.sin(a), 1.72, 0.09 * np.cos(a)), (0.17 * np.sin(a), 2.03, 0.17 * np.cos(a))], 0.01, 5), (0.4, 0.38, 0.38), 60))
    for i in range(7):
        a = i * 0.9
        parts.append(("bark", tube([(0.08 * np.sin(a), 1.76, 0.08 * np.cos(a)), (0.06 * np.sin(a + 2), 2.02, 0.06 * np.cos(a + 2))], 0.026, 6), (0.5, 0.4, 0.35), 60))
    node("torch", parts)

    parts = [("wood", tube([(0, -0.4, 0), (0, 5.2, 0)], [0.06, 0.04], 8, (1, 10)), (0.5, 0.38, 0.28), 60), ("wood", tube([(-0.1, 4.9, 0), (1.35, 4.9, 0)], 0.025, 6), (0.5, 0.38, 0.28), 60),
             ("iron", move(lathe([(0.03, 0), (0.05, 0.05), (0.015, 0.25), (0.001, 0.38)], 8), (0, 5.2, 0)), (0.7, 0.7, 0.72), 30)]
    node("banner_pole", parts)

    parts = [("wood", beam((-1.1, -0.2, 0), (-1.1, 1.15, 0), 0.1), (0.5, 0.4, 0.3), 30), ("wood", beam((1.1, -0.2, 0), (1.1, 1.15, 0), 0.1), (0.5, 0.4, 0.3), 30),
             ("wood", beam((-1.25, 1.05, 0), (1.25, 1.05, 0), 0.08), (0.55, 0.42, 0.3), 30)]
    for i, x in enumerate(np.linspace(-0.95, 0.95, 6)):
        top = (x + rng.uniform(-0.05, 0.05), 2.15 + rng.uniform(-0.1, 0.15), -0.12)
        parts.append(("wood", tube([(x, 0, 0.35), top], 0.016, 6, (0.3, 5)), (0.66, 0.5, 0.34), 60))
        tip = lathe([(0.017, 0), (0.02, 0.06), (0.012, 0.09), (0.034, 0.16), (0.001, 0.38)], 8)
        parts.append(("iron", move(tip, top, (1, 1, 0.35)), (0.8, 0.8, 0.83), 30))
    node("spear_rack", parts)

    parts = [("planks", lathe([(0.27, 0), (0.33, 0.22), (0.35, 0.42), (0.33, 0.62), (0.27, 0.84), (0.25, 0.84), (0.25, 0.8), (0.01, 0.8)], 18, (4, 1)), (0.85, 0.72, 0.58), 35)]
    for y, r in ((0.1, 0.305), (0.27, 0.342), (0.57, 0.342), (0.74, 0.305)):
        parts.append(("iron", lathe([(r, y - 0.025), (r + 0.012, y - 0.02), (r + 0.012, y + 0.02), (r, y + 0.025)], 18), (0.42, 0.4, 0.4), 35))
    node("barrel", parts)


longhall(); longship(); runestone(); fence(); clutter()
rock("rock_a", np.array([1.0, 0.8, 1.2]), 3)
rock("rock_b", np.array([1.3, 0.6, 0.9]), 11)
rock("rock_c", np.array([0.8, 1.3, 0.8]), 23)
write_glb(f"{OUT}/props.glb", nodes)
print({n: sum(s.count for s in ss) for n, ss in nodes})
