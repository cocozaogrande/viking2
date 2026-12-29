"""Builds the fighters and their gear from MakeHuman's CC0 base mesh.

Everything is one drawn-look surface: flat vertex colours, no textures. The alpha of a vertex colour
says what it is made of: 1 cloth, 0.9 hair, 0.7 skin, 0.6 shading drawn on skin, 0.4 metal, 0.1 eyes (see toon.gdshader).

usage: build_fighters.py <makehuman/makehuman/data> <output dir>
"""
import json
import sys

import fast_simplification
import numpy as np
from scipy.spatial import cKDTree

from glb import Surface, write_glb
from shapes import box, grid, lathe, merge, move, rotation, shade, tube

CLOTH, HAIR, SKIN, DECAL, METAL, EYE = 1.0, 0.9, 0.7, 0.6, 0.4, 0.1
MORPHS = ["blink", "anger", "pain", "shout"]

SRC, OUT = sys.argv[1], sys.argv[2]

# name, parent, joint that gives the head position
BONES = [("hips", None, "spine05____head"), ("spine", "hips", "spine04____head"), ("chest", "spine", "spine02____head"),
         ("neck", "chest", "neck01____head"), ("head", "neck", "head____head")]
for s in "LR":
    BONES += [(f"clavicle.{s}", "chest", f"clavicle.{s}____head"), (f"upperarm.{s}", f"clavicle.{s}", f"upperarm01.{s}____head"),
              (f"forearm.{s}", f"upperarm.{s}", f"lowerarm01.{s}____head"), (f"hand.{s}", f"forearm.{s}", f"wrist.{s}____head"),
              (f"thigh.{s}", "hips", f"upperleg01.{s}____head"), (f"shin.{s}", f"thigh.{s}", f"lowerleg01.{s}____head"),
              (f"foot.{s}", f"shin.{s}", f"foot.{s}____head"), (f"toe.{s}", f"foot.{s}", f"toe2-1.{s}____head")]
CLOAK = ["cloak1", "cloak2", "cloak3"]  # a hanging chain, moved by springs in the game
ORDER = [b[0] for b in BONES] + CLOAK


def owner(bone):
    base, _, side = bone.partition(".")
    side = "." + side if side else ""
    table = [("root", "hips"), ("pelvis", "hips"), ("spine05", "spine"), ("spine04", "spine"), ("spine", "chest"),
             ("breast", "chest"), ("neck", "neck"), ("clavicle", "clavicle"), ("shoulder", "clavicle"),
             ("upperarm", "upperarm"), ("lowerarm", "forearm"), ("wrist", "hand"), ("finger", "hand"),
             ("metacarpal", "hand"), ("upperleg", "thigh"), ("lowerleg", "shin"), ("foot", "foot"), ("toe", "toe")]
    for prefix, target in table:
        if base.startswith(prefix):
            return target if target in ("hips", "spine", "chest", "neck") else target + side
    return "head"


def load_base():
    verts, faces, group = [], {}, None
    for line in open(f"{SRC}/3dobjs/base.obj"):
        p = line.split()
        if not p:
            continue
        if p[0] == "v":
            verts.append([float(x) for x in p[1:4]])
        elif p[0] == "g":
            group = p[1]
        elif p[0] == "f":
            faces.setdefault(group, []).append([int(x.split("/")[0]) - 1 for x in p[1:5]])
    return np.array(verts), {k: np.array(v) for k, v in faces.items()}


def apply_target(verts, name, amount):
    for line in open(f"{SRC}/targets/{name}.target"):
        p = line.split()
        if len(p) == 4 and p[0] != "#":
            verts[int(p[0])] += amount * np.array([float(x) for x in p[1:]])


BASE, FACES = load_base()
RIG = json.load(open(f"{SRC}/rigs/default.mhskel"))
RAW_WEIGHTS = json.load(open(f"{SRC}/rigs/default_weights.mhw"))["weights"]


def smooth_normals(pos, quads):
    n = np.zeros_like(pos)
    fn = np.cross(pos[quads[:, 2]] - pos[quads[:, 0]], pos[quads[:, 3]] - pos[quads[:, 1]])
    for k in range(4):
        np.add.at(n, quads[:, k], fn)
    return n / (np.linalg.norm(n, axis=1)[:, None] + 1e-12)


def drape(p):
    """Where each point sits in the rest pose. The shader draws folds and hatching along it."""
    return np.stack([p[:, 0] + 0.7 * p[:, 2], p[:, 1]], 1)


class Fighter:
    def __init__(self, spec):
        self.spec = spec
        v = BASE.copy()
        for name, amount in spec["targets"].items():
            apply_target(v, name, amount)
        body = np.unique(FACES["body"])
        scale = spec["height"] / (v[body, 1].max() - v[body, 1].min())
        floor = v[body, 1].min()
        self.v = (v - [0, floor, 0]) * scale
        self.k = scale * 10  # size relative to the unscaled mesh, for offsets given in metres
        self.joint = lambda j: self.v[RIG["joints"][j]].mean(0)
        self.make_weights()
        self.curl_fingers()
        self.bones = [(n, -1 if p is None else ORDER.index(p), self.joint(j)) for n, p, j in BONES]
        self.at = {n: p for n, _, p in self.bones}
        neck, knee = self.at["neck"], self.at["shin.L"]
        for i, name in enumerate(CLOAK):
            y = neck[1] - 0.05 - (neck[1] - 0.05 - knee[1]) * i / 3
            self.bones.append((name, ORDER.index("chest") if i == 0 else ORDER.index(CLOAK[i - 1]), np.array([0, y, neck[2] - 0.10 - 0.03 * i])))
        self.surfaces = {}
        self.skull = self.found = None
        self.stylise()
        self.body_n = self.calm_normals()

    def stylise(self):
        """Drawn proportions: larger eyes, a small nose, a jaw that tapers to the chin."""
        v, spec = self.v, self.spec
        eye, nose, mouth = self.face()
        near_head = self.w[:, ORDER.index("head")] > 0.3
        front = near_head & (v[:, 2] > self.at["head"][2] - 0.02)
        # A shorter middle face.
        low = np.clip((eye["L"][1] - 0.01 - v[:, 1]) / 0.02, 0, 1) * self.w[:, ORDER.index("head")]
        v[:, 1] += (eye["L"][1] - 0.01 - v[:, 1]) * spec["middle"] * low
        eye, nose, mouth = self.face()
        # Jaw and cheeks.
        t = np.clip((eye["L"][1] - 0.012 - v[:, 1]) / 0.085, 0, 1) * near_head
        v[:, 0] *= 1 - spec["jaw"] * t
        # Nose: narrower, with a clean tip.
        d = np.linalg.norm((v - (nose + [0, 0.008, -0.004])) / (0.022, 0.030, 0.026), axis=1)
        v[:, 0] *= 1 - spec["nose"] * np.exp(-d * d) * front
        # Lips are drawn, so the mesh ones are pressed flat.
        d = np.linalg.norm((v - mouth) / (0.030, 0.013, 0.03), axis=1)
        v[:, 2] -= 0.003 * np.exp(-d * d) * front
        # Eyes and mouth are drawn, so their openings close into a smooth, slightly sunken surface.
        body = np.unique(FACES["body"])
        self.closed = np.zeros(len(v), bool)
        for c, size, sink in ((eye["L"], (0.024, 0.019), 0.0015), (eye["R"], (0.024, 0.019), 0.0015), (mouth, (0.027, 0.012), 0.0002)):
            q = v[body]
            r = np.hypot((q[:, 0] - c[0]) / size[0], (q[:, 1] - c[1]) / size[1])
            fore = q[:, 2] > c[2] - 0.022
            lips = c is mouth
            rim = q[fore & (r > 1.0) & (r < (1.35 if lips else 1.5)) & (q[:, 2] > c[2] - (0.016 if lips else 0.004))]
            f = lambda a: np.stack([np.ones(len(a)), a[:, 0] - c[0], a[:, 1] - c[1], (a[:, 0] - c[0]) ** 2, (a[:, 1] - c[1]) ** 2 * (not lips)], 1)
            fit = np.linalg.lstsq(f(rim), rim[:, 2], rcond=None)[0]
            near = fore & (r < 1.25)
            inside, t = body[near], np.clip((1.25 - r[near]) / 0.35, 0, 1)
            v[inside, 2] = v[inside, 2] * (1 - t) + (f(v[inside]) @ fit - sink) * t
            self.closed[inside] = True
        self.found = (eye, nose, mouth)

    def egg(self, p):
        """Normals of a smooth head shape."""
        c = np.array([0, self.at["head"][1] + 0.075, self.at["head"][2] + 0.01]) if self.skull is None else np.array([0, self.skull[1] - 0.04, self.at["head"][2] + 0.01])
        n = (p - c) / np.array([0.075, 0.115, 0.095]) ** 2
        return n / (np.linalg.norm(n, axis=1)[:, None] + 1e-9)

    def calm_normals(self):
        """Normals of the face lean toward an egg shape, which keeps the shadow edge clean."""
        n = smooth_normals(self.v, FACES["body"])
        eye, nose, _ = self.face()
        self.skull = np.array([0, eye["L"][1] + 0.028, self.at["head"][2] + 0.012])
        egg = self.egg(self.v)
        k = 0.82 * self.w[:, ORDER.index("head")] * np.clip((self.v[:, 1] - self.at["neck"][1] - 0.03) / 0.03, 0, 1)
        d = np.linalg.norm((self.v - nose) / (0.020, 0.030, 0.026), axis=1)
        k *= 1 - 0.45 * np.exp(-d * d)
        n = n * (1 - k[:, None]) + egg * k[:, None]
        return n / (np.linalg.norm(n, axis=1)[:, None] + 1e-9)

    def make_weights(self):
        w = np.zeros((len(self.v), len(ORDER)))
        self.fine = {}
        for bone, pairs in RAW_WEIGHTS.items():
            idx, val = np.array([p[0] for p in pairs], int), np.array([p[1] for p in pairs])
            w[idx, ORDER.index(owner(bone))] += val
            if bone.startswith("finger"):
                self.fine[bone] = (idx, val)
        w[w.sum(1) == 0, 0] = 1
        self.w = w / w.sum(1)[:, None]

    def curl_fingers(self):
        self.grip = {}
        for s in "LR":
            J = lambda n: self.joint(f"{n}.{s}____head")
            wrist, index, little = J("wrist"), J("finger2-1"), J("finger5-1")
            palm = np.cross(index - wrist, little - wrist)
            palm /= np.linalg.norm(palm)
            tips = np.mean([self.joint(f"finger{i}-3.{s}____tail") - J(f"finger{i}-1") for i in (2, 3, 4)], 0)
            if palm @ (J("finger1-3") - (index + little) / 2) < 0:
                palm = -palm  # the thumb rests on the palm side
            moved, total = np.zeros_like(self.v), np.zeros(len(self.v))
            for f in range(1, 6):
                heads = [J(f"finger{f}-{k}") for k in (1, 2, 3)]
                along = self.joint(f"finger{f}-3.{s}____tail") - heads[0]
                along /= np.linalg.norm(along)
                if f == 1:
                    across = np.cross(along, (index + little) / 2 + palm * 0.03 * self.k - heads[0])
                    angles = (12, 32, 38)
                else:
                    across, angles = np.cross(along, palm), (62, 82, 52)
                across /= np.linalg.norm(across)
                m, o = np.eye(3), np.zeros(3)  # accumulated transform: x -> m x + o
                for k in range(3):
                    r = rotation(across, angles[k])
                    pivot = m @ heads[k] + o
                    m2 = r @ m
                    o2 = r @ (o - pivot) + pivot
                    m, o = m2, o2
                    idx, val = self.fine[f"finger{f}-{k + 1}.{s}"]
                    moved[idx] += val[:, None] * (self.v[idx] @ m.T + o)
                    total[idx] += val
            keep = 1 - np.clip(total, 0, 1)
            self.v = np.where(total[:, None] > 0, moved + keep[:, None] * self.v, self.v)
            knuckles = (index + little) / 2
            axis = index - little
            axis /= np.linalg.norm(axis)
            self.grip[s] = {"offset": knuckles + palm * 0.036 * self.k - self.joint(f"wrist.{s}____head"), "axis": axis,
                            "palm": palm, "along": tips / np.linalg.norm(tips)}

    # ---- output helpers

    def surface(self, name="toon"):
        if name not in self.surfaces:
            self.surfaces[name] = Surface("toon")
            if name == "face":
                self.surfaces[name].targets = MORPHS
        return self.surfaces[name]

    def jaw(self, p):
        """How far each point drops when the mouth opens wide."""
        mouth = self.face()[2]
        t = np.clip((mouth[1] + 0.001 - p[:, 1]) / 0.012, 0, 1) * np.clip((p[:, 2] - self.at["head"][2] + 0.005) / 0.05, 0, 1)
        return (t * t * (3 - 2 * t))[:, None] * np.array([0, -0.0135, -0.004])

    def emit(self, pos, nrm, quads, colour, kind=CLOTH, weights=None, surface="toon"):
        weights = self.w if weights is None else weights
        src, inv = np.unique(quads, return_inverse=True)
        faces = inv.reshape(-1, 4)
        j = np.argsort(-weights[src], axis=1)[:, :4]
        x = np.take_along_axis(weights[src], j, 1)
        colour = np.asarray(colour, float)
        col = np.broadcast_to(colour, (len(pos), 3))[src]
        col = np.concatenate([col, np.full((len(src), 1), kind)], 1)
        morph = {"shout": self.jaw(pos[src]) * weights[src][:, [ORDER.index("head")]]} if surface == "face" else None
        tri = np.concatenate([faces[:, [0, 1, 2]], faces[:, [0, 2, 3]]])
        cols = [pos[src], nrm[src], drape(pos[src]), col, j, x / x.sum(1)[:, None]]
        if surface == "toon" and len(tri) > 200:
            # Fewer triangles; each new corner takes everything but its place from the nearest old one.
            slim, tri = fast_simplification.simplify(cols[0].astype(np.float32), tri.astype(np.int32), 1 - self.spec.get("keep", 0.36), agg=3)
            near = cKDTree(cols[0]).query(slim)[1]
            cols = [slim.astype(float)] + [k[near] for k in cols[1:]]
        self.surface(surface).add(cols[0], cols[1], cols[2], tri, cols[3], cols[4], cols[5], morph)

    def rigid(self, part, bone, colour, kind=CLOTH, crease=50, normal=None, jaw=False):
        p, n, u, t = shade(part[0], part[2], part[1], crease)
        if normal is not None:
            n = normal(p, n)
        w = np.zeros((len(p), 4)); w[:, 0] = 1
        j = np.zeros((len(p), 4), int); j[:, 0] = ORDER.index(bone)
        self.surface("face" if jaw else "toon").add(p, n, drape(p), t, np.tile((*colour, kind), (len(p), 1)), j, w, {"shout": self.jaw(p)} if jaw else None)

    def cloth(self, group, keep, offset, colour, stretch=None):
        """A shell over part of the body. colour: one colour, or a function of the vertex positions."""
        quads = FACES[group]
        pos = self.v.copy() if stretch is None else stretch(self.v.copy())
        n = smooth_normals(pos, quads)
        quads = quads[keep(pos[quads].mean(1), quads)]
        off = offset(pos) if callable(offset) else np.full(len(pos), offset)
        shell = pos + n * off[:, None]
        self.emit(shell, smooth_normals(shell, quads), quads, colour(shell) if callable(colour) else colour)

    def region(self, quads, *bones):
        ids = [ORDER.index(b) for b in bones]
        return self.w[quads][:, :, ids].sum(2).mean(1)

    def front(self, open_=False):
        """Triangles of the front of the head, for casting drawings onto them."""
        key = "_open" if open_ else "_closed"
        if not hasattr(self, key):
            q = FACES["body"]
            q = q[(self.w[q][:, :, ORDER.index("head")].min(1) > 0.4) & (self.v[q][:, :, 2].min(1) > self.at["head"][2] + 0.005)]
            v = self.v + (self.jaw(self.v) if open_ else 0)
            t = v[np.concatenate([q[:, [0, 1, 2]], q[:, [0, 2, 3]]])]
            n = np.cross(t[:, 1] - t[:, 0], t[:, 2] - t[:, 0])[:, 2]
            setattr(self, key, (t[n > 4e-7], n[n > 4e-7]))
        return getattr(self, key)

    def cast(self, xy, lift=0.0, open_=False):
        """The points of the face seen from the front at each x, y, raised a little."""
        t, area = self.front(open_)
        xy = np.asarray(xy, float).reshape(-1, 2)
        cross = lambda a, b: a[..., 0] * b[..., 1] - a[..., 1] * b[..., 0]
        p = xy[:, None]
        u = cross(t[None, :, 1, :2] - p, t[None, :, 2, :2] - p) / area
        w = cross(t[None, :, 2, :2] - p, t[None, :, 0, :2] - p) / area
        k = 1 - u - w
        z = np.where((u > -1e-3) & (w > -1e-3) & (k > -1e-3), u * t[None, :, 0, 2] + w * t[None, :, 1, 2] + k * t[None, :, 2, 2], -9).max(1)
        lost = z < -1
        if lost.any():
            flat = t.reshape(-1, 3)
            z[lost] = flat[np.argmin(((flat[None, :, :2] - xy[lost][:, None]) ** 2).sum(-1), 1), 2]
        return np.stack([xy[:, 0], xy[:, 1], z + lift], 1)

    def level(self, xy, lift=0.0, open_=False):
        """Like cast, on a smooth sheet through the points: for the mouth, which must not follow every bump."""
        q = self.cast(xy, 0.0, open_)
        x, y = q[:, 0] / 0.02, (q[:, 1] - self.found[2][1]) / 0.02
        terms = np.stack([np.ones(len(q)), y, x * x], 1)
        keep = np.abs(q[:, 2] - np.median(q[:, 2])) < 0.006
        fit = np.linalg.lstsq(terms[keep], q[keep, 2], rcond=None)[0] if np.ptp(y) > 0.1 else np.append(np.linalg.lstsq(terms[keep][:, [0, 2]], q[keep, 2], rcond=None)[0], 0)[[0, 2, 1]]
        sheet = terms @ fit
        q[:, 2] = sheet + np.clip(np.quantile(q[keep, 2] - sheet[keep], 0.9), 0, 0.002) + lift
        return q

    def on_face(self, x, y, lift=0.0):
        return self.cast([[x, y]], lift)[0]

    def decal(self, rows, colour, lift=0.0010, kind=EYE, morphs=None, lift_open=None, level=False):
        """Paint on the face. rows: a grid of x, y. morphs: name -> function that moves those points."""
        rows = np.asarray(rows, float)
        a, b = rows.shape[:2]
        xy = rows.reshape(-1, 2)
        cast = self.level if level else self.cast
        pos = cast(xy, lift)
        i = np.arange(a * b).reshape(a, b)
        q = np.stack([i[:-1, :-1], i[1:, :-1], i[1:, 1:], i[:-1, 1:]], -1).reshape(-1, 4)
        tri = np.concatenate([q[:, [0, 1, 2]], q[:, [0, 2, 3]]])
        e = pos[tri]
        if np.cross(e[:, 1] - e[:, 0], e[:, 2] - e[:, 0])[:, 2].sum() < 0:
            tri = tri[:, [0, 2, 1]]
        morph = {}
        for name, move_ in (morphs or {}).items():
            morph[name] = cast(move_(xy.copy()), lift if lift_open is None or name == "anger" else lift_open, name == "shout") - pos
        n = len(pos)
        w = np.zeros((n, 4)); w[:, 0] = 1
        j = np.zeros((n, 4), int); j[:, 0] = ORDER.index("head")
        colour = np.asarray(colour, float)
        col = np.concatenate([np.broadcast_to(colour, (n, 3)), np.full((n, 1), kind)], 1)
        self.surface("face").add(pos, self.egg(pos), np.zeros((n, 2)), tri, col, j, w, morph)

    def stroke(self, points, widths, colour, lift=0.0010, kind=EYE, morphs=None):
        """A line drawn on the face, like a brush would."""
        points, widths = np.asarray(points, float), np.asarray(widths, float)
        u, uu = np.linspace(0, 1, len(points)), np.linspace(0, 1, 22)
        points = np.stack([np.interp(uu, u, points[:, k]) for k in (0, 1)], 1)
        widths = np.interp(uu, np.linspace(0, 1, len(widths)), widths)
        side = np.gradient(points, axis=0)
        side = np.stack([-side[:, 1], side[:, 0]], -1)
        side /= np.linalg.norm(side, axis=1)[:, None] + 1e-9
        self.decal([points + side * (widths * k)[:, None] for k in (-1, -0.33, 0.33, 1)], colour, lift, kind, morphs)

    @staticmethod
    def flip(pos, tri, front):
        n = np.cross(pos[tri[:, 1]] - pos[tri[:, 0]], pos[tri[:, 2]] - pos[tri[:, 0]]).sum(0)
        return n[2] * front < 0

    # ---- parts

    def build(self):
        spec, at, v = self.spec, self.at, self.v
        body = FACES["body"]
        c = v[body].mean(1)
        low = self.region
        arms = ("forearm.L", "forearm.R", "hand.L", "hand.R")
        upper = ("upperarm.L", "upperarm.R", *arms)
        hip, knee, ankle, neck = at["hips"][1], at["shin.L"][1], at["foot.L"][1], at["neck"][1]
        visible = (c[:, 1] > neck - 0.05) & (np.abs(c[:, 0]) < 0.13) | (low(body, "hand.L", "hand.R") > 0.35)
        if not spec["sleeves"]:
            visible |= low(body, *upper) > 0.3
        head = self.region(body, "head") > 0.5
        # Closing the eyes and mouth leaves folded faces that look inward; the outline pass would paint them black.
        q = v[body]
        turn = lambda a, b, d: np.cross(q[:, b] - q[:, a], q[:, d] - q[:, a])[:, 2]
        visible &= ~(self.closed[body].any(1) & ((turn(0, 1, 2) <= 1e-9) | (turn(0, 2, 3) <= 1e-9)))
        self.emit(v, self.body_n, body[visible & ~head], self.skin_colours(), SKIN)
        self.emit(v, self.body_n, body[visible & head], self.skin_colours(), SKIN, surface="face")
        self.features()

        def pull(q):
            ids = np.unique(FACES["helper-skirt"])
            t = np.clip((hip - q[ids, 1]) / 0.6, 0, 1)
            q[ids, 0] *= 1 - 0.10 * t
            q[ids, 2] = at["hips"][2] + (q[ids, 2] - at["hips"][2]) * (1 - 0.03 * t)
            a = np.arctan2(q[ids, 0], q[ids, 2] - at["hips"][2])
            fold = 0.018 * t * np.sin(a * 11)
            q[ids, 0] += np.sin(a) * fold
            q[ids, 2] += np.cos(a) * fold
            return q

        dark = lambda col, k=0.72: np.array(col) * k
        hem = knee + spec["tunic_hem"]
        puff = lambda p: np.where(p[:, 1] > hem + 0.03, -0.012, 0.014 + spec["baggy"] * np.exp(-((p[:, 1] - knee - 0.055) / 0.055) ** 2))
        leg = lambda ce, q: (ce[:, 1] < hip + 0.06) & (ce[:, 1] > knee - 0.035) & (low(q, *arms) < 0.3)
        self.cloth("helper-tights", leg, puff, spec["trousers"])

        self.cloth("helper-tights", lambda ce, q: (ce[:, 1] <= knee) & (ce[:, 1] > ankle + 0.02), 0.013, spec["wraps"])
        self.cloth("helper-tights", lambda ce, q: ce[:, 1] <= ankle + 0.075, lambda p: 0.018 + 0.008 * (p[:, 1] < 0.03),
                   lambda p: np.where((p[:, 1] < 0.022)[:, None], dark(spec["shoes"], 0.5), spec["shoes"]))
        limit = (low, ("hand.L", "hand.R"), 0.35) if spec["sleeves"] else (low, upper, 0.45)
        top = lambda ce, q: (ce[:, 1] > hip) & (ce[:, 1] < neck + 0.008) & (limit[0](q, *limit[1]) < limit[2])
        self.cloth("helper-tights", top, 0.013, spec["tunic"])
        self.cloth("helper-skirt", lambda ce, q: ce[:, 1] > hem + 0.045, 0.016, spec["tunic"], pull)
        self.cloth("helper-skirt", lambda ce, q: (ce[:, 1] > hem) & (ce[:, 1] <= hem + 0.045), 0.019, spec["trim"], pull)
        if spec["vest"]:
            vest = lambda ce, q: (ce[:, 1] > at["spine"][1] - 0.02) & (ce[:, 1] < neck - 0.02) & (low(q, *upper) < 0.12)

            self.cloth("helper-tights", vest, 0.024, spec["vest"])
        guard = lambda ce, q: (low(q, "forearm.L", "forearm.R") > 0.6) & (low(q, "hand.L", "hand.R") < 0.12)
        self.cloth("helper-tights", guard, 0.021, spec["bracers"])
        self.belt()
        self.strap()
        self.cloak()
        self.hair()
        if spec["beard"]:
            self.beard()

    def skin_colours(self):
        eye, nose, mouth = self.face()
        p, base = self.v, np.array(self.spec["skin"])
        col = np.tile(base, (len(p), 1))

        def blend(centre, radius, colour, amount):
            nonlocal col
            d = np.linalg.norm((p - centre) / radius, axis=1)
            t = (amount * np.exp(-d * d * 1.6))[:, None]
            col = col * (1 - t) + np.array(colour) * t

        for s in (-1, 1):
            blend(nose + [0.043 * s, 0.006, -0.03], (0.024, 0.014, 0.05), base * [1.0, 0.90, 0.87], 0.35)
        under = np.clip((mouth[1] - 0.045 - p[:, 1]) / 0.02, 0, 1)[:, None] * (p[:, 2] < nose[2] - 0.035)[:, None]
        col = col * (1 - 0.22 * under)
        if self.spec.get("stubble"):
            jaw = np.clip((nose[1] - 0.012 - p[:, 1] - 0.0 + 0.45 * np.clip(np.abs(p[:, 0]) - 0.03, 0, 1)) / 0.012, 0, 1) * np.clip((p[:, 1] - self.at["neck"][1] - 0.035) / 0.03, 0, 1)
            jaw *= np.clip((p[:, 2] - self.at["head"][2] - 0.012) / 0.03, 0, 1) * np.clip(np.linalg.norm((p - mouth) / (0.030, 0.011, 0.06), axis=1) - 0.6, 0, 1)
            col = col * (1 - self.spec["stubble"] * jaw[:, None] * [0.85, 0.90, 0.88])
        if self.spec["ink"]:
            ink = np.array(self.spec["ink"])
            for s in "LR":
                a, b = self.at[f"upperarm.{s}"], self.at[f"forearm.{s}"]
                t = ((p - a) @ (b - a)) / ((b - a) @ (b - a))
                arm = self.w[:, ORDER.index(f"upperarm.{s}")] > 0.4
                on = arm & ((np.abs(t - 0.45) < 0.05) | (np.abs(t - 0.62) < 0.025) | (np.abs(t - 0.78) < 0.05))
                col[on] = ink
        return np.clip(col, 0, 1)

    def face(self):
        """Landmarks: eyes from the helper spheres, nose tip as the foremost point of the head."""
        if self.found:
            return self.found
        eye = {s: self.v[np.unique(FACES[f"helper-{s.lower()}-eye"])].mean(0) for s in "LR"}
        ids = np.unique(FACES["body"])
        near = ids[(np.abs(self.v[ids, 0]) < 0.02) & (np.abs(self.v[ids, 1] - eye["L"][1] + 0.045) < 0.03)]
        nose = self.v[near[np.argmax(self.v[near, 2])]]
        teeth = self.v[np.unique(FACES["helper-upper-teeth"])]
        return eye, nose, np.array([0, teeth[:, 1].min(), nose[2] - 0.012])

    def features(self):
        """Eyes, brows, nose shading and mouth, all drawn on, each with its moves for the four expressions."""
        eye, nose, mouth = self.face()
        spec, look = self.spec, self.spec["look"]
        ink = (0.09, 0.06, 0.07)
        skin = np.array(spec["skin"])
        brow_ink = np.array(spec["hair"]) * spec["brow_shade"]
        hw, up, down, tilt = look["wide"], look["up"], look["down"], look["tilt"]
        smooth = lambda t: np.clip(t, 0, 1) ** 2 * (3 - 2 * np.clip(t, 0, 1))
        for k in (1, -1):
            cx, cy = k * abs(eye["L"][0]) * look["apart"], eye["L"][1] - 0.001

            # In eye space u runs from the inner corner (-1) to the outer one (1).
            def top(u):
                return cy + up * (1 - np.abs(u + 0.12) ** 2.3 / (1 + 0.29 * np.sign(u))) + tilt * u

            def low(u):
                return cy - down * np.sqrt(np.clip(1 - (0.94 * (u - 0.10)) ** 2, 0, 1)) + tilt * u

            U = lambda q: (q[:, 0] - cx) * k / hw

            def shut(q, amount):
                u = np.clip(U(q), -1.3, 1.3)
                floor = low(np.clip(u, -1, 1)) + 0.0022
                q[:, 1] = q[:, 1] + (floor - q[:, 1]) * amount * (1 - 0.13 * (q[:, 1] > top(np.clip(u, -1, 1)) - 0.0002))
                return q

            def angry(q):
                u = np.clip(U(q), -1.3, 1.3)
                over = np.clip((q[:, 1] - cy) / up, 0, 1.4)
                q[:, 1] -= over * up * (0.36 - 0.26 * u) * 0.75
                return q

            lids = {"blink": lambda q: shut(q, 0.97), "pain": lambda q: shut(q, 0.74), "anger": angry}
            u = np.linspace(-1, 1, 19)
            across = np.linspace(0, 1, 7)
            fill = lambda a, b: [np.stack([cx + k * u * hw, a + (b - a) * t], 1) for t in across]
            lo, hi = low(u), np.maximum(top(u), low(u) + 0.0002)
            self.decal(fill(lo, hi), (0.90, 0.89, 0.88), 0.0008, EYE, lids)
            self.decal(fill(hi - (hi - lo) * 0.24, hi), (0.58, 0.55, 0.60), 0.0011, EYE, lids)  # shadow of the lid
            iris = np.array(spec["iris"])
            ix, iy, ir = cx - k * 0.0006, cy + (up - down) * 0.42, look["iris"]
            a = np.linspace(0, 2 * np.pi, 25)

            def disc(r, dx=0.0, dy=0.0, clip=True, inner=0.0):
                rows = []
                for f in (inner, (inner + 1) / 2, 1.0):
                    q = np.stack([ix + dx + np.cos(a) * r * f * 0.92, iy + dy + np.sin(a) * r * f], 1)
                    if clip:
                        w = np.clip(U(q), -1, 1)
                        q[:, 1] = np.clip(q[:, 1], low(w), np.maximum(top(w), low(w)))
                    rows.append(q)
                return rows
            self.decal(disc(ir), iris * 0.36, 0.0014, EYE, lids)
            self.decal(disc(ir * 0.84), iris, 0.0017, EYE, lids)
            self.decal([np.stack([q[:, 0], np.maximum(q[:, 1], iy + ir * 0.10)], 1) for q in disc(ir * 0.84)], iris * 0.58, 0.0020, EYE, lids)
            self.decal(disc(ir * 0.40), (0.03, 0.03, 0.05), 0.0023, EYE, lids)
            self.decal(disc(ir * 0.24, 0.0021, ir * 0.40), (1, 1, 1), 0.0028, EYE, lids)
            self.decal(disc(ir * 0.12, -0.0021, -ir * 0.42), (0.85, 0.88, 0.92), 0.0028, EYE, lids)
            # Lashes: heavy above, growing toward the outer corner, a hint below.
            w = np.linspace(-1.02, 1.16, 22)
            line = np.stack([cx + k * w * hw, np.where(w <= 1, top(np.clip(w, -1, 1)), top(1.0) + (w - 1) * 0.012)], 1)
            self.stroke(line[::k], (look["lash"] * (0.42 + 0.58 * smooth((w + 1.0) / 1.1)) * np.where(w > 1, np.clip((1.17 - w) / 0.17, 0.05, 1), 1))[::k], ink, 0.0026, EYE, lids)
            w = np.linspace(-0.15, 0.95, 10)
            self.stroke(np.stack([cx + k * w * hw, low(w) - 0.0003], 1)[::k], (0.00055 * np.sin(np.linspace(0.3, 2.9, 10)))[::k], skin * [0.50, 0.32, 0.30], 0.0016, EYE, lids)
            w = np.linspace(-0.7, 1.02, 12)  # fold of the upper lid
            self.stroke(np.stack([cx + k * w * hw, top(w) + 0.0036 - 0.0006 * w], 1)[::k], (0.0006 * np.sin(np.linspace(0.25, 2.9, 12)))[::k], skin * [0.62, 0.45, 0.42], 0.0012, EYE, lids)

            # Brow: a thick wedge, heavy near the nose.
            t = np.linspace(0, 1, 13)
            bx = cx + k * (-hw * 1.10 + hw * 2.42 * t)
            by = cy + up + look["gap"] + look["arch"] * np.sin(np.clip(t / 0.72, 0, 1.39) * np.pi / 2) - 0.0040 * smooth((t - 0.70) / 0.30)

            def brow(dy_in, dy_out, dx):
                def go(q):
                    f = np.clip(((q[:, 0] - cx) * k / hw + 1.1) / 2.42, 0, 1)
                    q[:, 1] += dy_in * (1 - f) ** 1.2 + dy_out * f
                    q[:, 0] -= k * dx * (1 - f)
                    return q
                return go
            self.stroke(np.stack([bx, by], 1)[::k], (look["brow"] * (0.80 + 0.35 * np.sin(t * np.pi * 0.8)) * np.clip((1.03 - t) / 0.55, 0.06, 1) * np.clip((t + 0.12) / 0.2, 0.5, 1))[::k], brow_ink, 0.0022, EYE,
                        {"anger": brow(-0.0072, 0.0012, 0.0026), "pain": brow(0.0030, -0.0052, 0.0022), "shout": brow(-0.0010, 0.0018, 0.0)})
            # The frown lines between the brows only show when angry or hurt.
            fx, fy = k * 0.0052, cy + up + look["gap"] - 0.002
            flat = np.stack([np.full(6, fx), np.linspace(fy - 0.001, fy + 0.006, 6)], 1)
            thin = lambda amount: (lambda q: np.stack([fx + (q[:, 0] - fx) * amount, q[:, 1]], 1))
            self.stroke(flat[::k], [0.00005] * 6, skin * [0.62, 0.42, 0.40], 0.0014, EYE, {"anger": thin(6), "pain": thin(5)})

        # Nose: one shaded side, the wings and the shadow below the tip.
        shade_ = skin * [0.90, 0.85, 0.85]
        t = np.linspace(0, 1, 9)
        y0, y1 = eye["L"][1] + 0.004, nose[1] - 0.003
        edge = 0.0068 - 0.0030 * np.sin(t * np.pi * 0.8) + 0.0048 * smooth((t - 0.6) / 0.4) * look["nose"]
        self.decal([np.stack([-(edge * (1 - f) + (edge - 0.0016 - 0.0022 * smooth((t - 0.5) / 0.5)) * f), y0 + (y1 - y0) * t], 1) for f in (0, 0.5, 1)], shade_, 0.0007, DECAL)
        w = np.linspace(-1, 1, 13)
        half = 0.0098 * look["nose"]
        self.decal([np.stack([w * half * (1 - 0.25 * f), nose[1] - 0.0048 - 0.0040 * f * np.sqrt(np.clip(1 - w * w, 0, 1)) + 0.0022 * w * w], 1) for f in (0, 0.5, 1)], shade_ * 0.92, 0.0008, DECAL)
        for k in (1, -1):
            self.stroke([(k * half * x, nose[1] + y) for x, y in ((0.34, -0.0062), (0.62, -0.0050), (0.86, -0.0046))][::k], [0.0005, 0.0011, 0.0004], skin * [0.36, 0.20, 0.20], 0.0014)
            self.stroke([(k * half * x, nose[1] + y) for x, y in ((1.00, -0.0040), (1.14, -0.0008), (1.02, 0.0030))][::k], [0.0004, 0.0007, 0.0002], skin * [0.56, 0.38, 0.36], 0.0012)

        # Mouth: a closed line that opens into a dark hollow with teeth.
        half, my = look["mouth"], mouth[1] - 0.001
        f = np.linspace(0, 1, 9)
        w = np.linspace(-1, 1, 21)
        bow = lambda w: my + look["smirk"] * w - 0.0012 * w * w + 0.0003 * np.cos(w * 7)
        thick = 0.00075 * (1.15 - np.abs(w) ** 3)
        rows = [np.stack([w * half, bow(w) + thick * (1 - 2 * a)], 1) for a in f]

        def gape(high, deep, narrow, start=0.0, stop=1.0):
            def go(q):
                m = np.clip(q[:, 0] / half, -1, 1)
                a = np.tile(np.repeat(f, 21), 1) * (stop - start) + start
                arch = np.sqrt(np.clip(1 - np.abs(m) ** 2.6, 0, 1))
                hi, lo = my + high * arch, my - deep * arch - 0.001
                return np.stack([q[:, 0] * narrow, hi + (lo - hi) * a], 1)
            return go
        glum = lambda q: np.stack([q[:, 0] * 1.04, q[:, 1] - 0.0034 * (q[:, 0] / half) ** 2 + 0.0008], 1)
        self.decal(rows, (0.20, 0.07, 0.08), 0.0016, EYE, {"shout": gape(0.0035, 0.0185, 0.92), "pain": gape(0.0026, 0.0046, 1.06), "anger": glum}, level=True)
        for lift, colour, a, b, squeeze in ((0.0034, (0.92, 0.90, 0.86), 0.07, 0.30, 0.86), (0.0030, (0.66, 0.26, 0.26), 0.62, 0.97, 0.66)):
            hidden = [np.stack([w * half * squeeze, bow(w) + 0.0001 * (1 - 2 * x)], 1) for x in f]
            clench = gape(0.0024, 0.0042, 1.05, 0.12, 0.88) if a < 0.5 else (lambda q: q)
            self.decal(hidden, colour, 0.0010, EYE, {"shout": (lambda go: lambda q: go(q))(gape(0.0035, 0.0185, 0.92, a, b)), "pain": clench, "anger": glum}, lift, level=True)
        drop = lambda q: q + self.jaw(np.column_stack([q, np.full(len(q), nose[2] - 0.012)]))[:, :2] - [0, 0.0035]
        x = np.linspace(-0.5, 0.5, 9) * half
        self.stroke(np.stack([x, my - 0.0080 - 0.0008 * np.cos(x / half * 3)], 1), 0.0013 * np.cos(x / half * 2.8), shade_, 0.0009, DECAL, {"shout": drop})
        self.marks(eye, nose, mouth, skin)

    def marks(self, eye, nose, mouth, skin):
        """What sets each face apart."""
        kind, ey, ex = self.spec["mark"], eye["L"][1], abs(eye["L"][0])
        scar = skin * [0.86, 0.70, 0.67]
        if kind == "band":  # war paint: a brushed band over the nose and cheekbones
            t = np.linspace(-1, 1, 27)
            y = ey - 0.0215 + 0.0035 * t * t
            half = 0.0042 * np.clip((1.02 - np.abs(t)) / 0.25, 0.12, 1) * (1 + 0.10 * np.sin(t * 23))
            self.decal([np.stack([t * (ex + 0.0165), y + half * a], 1) for a in (-1, -0.3, 0.3, 1)], self.spec["paint"], 0.0022, DECAL)
        elif kind == "nick":  # an old cut on the cheekbone
            self.stroke([(-ex - 0.010, ey - 0.020), (-ex + 0.006, ey - 0.027)], [0.0003, 0.0009, 0.0003], scar, 0.0011, DECAL)
        elif kind == "scar":  # a blade went from brow to cheek
            self.stroke([(-ex + 0.004, ey + 0.028), (-ex - 0.001, ey + 0.012)], [0.0004, 0.0013, 0.0010], scar, 0.0030, DECAL)
            self.stroke([(-ex - 0.003, ey - 0.011), (-ex - 0.007, ey - 0.032)], [0.0012, 0.0014, 0.0003], scar, 0.0011, DECAL)
            for k in (1, -1):  # weathered eyes
                for a in (0.002, -0.004):
                    self.stroke([(k * (ex + 0.021), ey + a), (k * (ex + 0.027), ey + a * 2.1)][::k], [0.0002, 0.0006, 0.0002], skin * [0.66, 0.48, 0.44], 0.0011, DECAL)

    # ---- hair, drawn as big locks

    def lock(self, path, width, colour, bone="head", thick=0.30, taper=None, mid=None, jaw=False):
        path = np.asarray(path, float)
        n = len(path)
        u = np.linspace(0, 1, n)
        w = width * (np.interp(u, [0, 0.12, 0.32, 0.62, 1], [0.30, 0.85, 1, 0.78, 0.03]) if taper is None else taper(u))
        t = np.gradient(path, axis=0)
        t /= np.linalg.norm(t, axis=1)[:, None] + 1e-9
        mid = self.skull if mid is None else mid
        out = path - mid
        out /= np.linalg.norm(out, axis=1)[:, None] + 1e-9
        side = np.cross(t, out)
        side /= np.linalg.norm(side, axis=1)[:, None] + 1e-9
        up = np.cross(side, t)
        rows = []
        for a in np.linspace(0, 2 * np.pi, 4, endpoint=False):
            rows.append(path + side * (np.cos(a) * w)[:, None] + up * (np.sin(a) * w * thick)[:, None])
        part = grid(np.transpose(rows, (1, 0, 2)), close=True)
        p, _, tri = part
        q = p[tri] - p.mean(0)
        if np.einsum("ij,ij->", q[:, 0], np.cross(q[:, 1], q[:, 2])) < 0:  # inside out
            part = (part[0], part[1], tri[:, [0, 2, 1]])

        def soft(q, n):  # the lit edge follows the head, not every facet
            o = q - mid
            m = n * 0.45 + 0.55 * o / (np.linalg.norm(o, axis=1)[:, None] + 1e-9)
            return m / (np.linalg.norm(m, axis=1)[:, None] + 1e-9)
        self.rigid(part, bone, np.clip(colour, 0, 1), HAIR, 180, soft, jaw)

    def hair(self):
        eye, nose, mouth = self.face()
        spec, p, n = self.spec, self.v, self.body_n
        colour = np.array(spec["hair"])
        ey = eye["L"][1]
        head = self.at["head"]
        self.skull = mid = np.array([0, ey + 0.028, head[2] + 0.012])
        quads = FACES["body"]
        c = p[quads].mean(1)
        nape = self.at["neck"][1] + 0.05
        style = spec["style"]
        shorn = style == "topknot"

        def line(q):  # the hairline: high on the brow, above the ear, down to the nape
            brow = ey + 0.054 - 0.30 * np.clip(np.abs(q[:, 0]) - 0.03, 0, 1)
            return np.where(q[:, 2] - mid[2] > 0.045, brow, np.interp(q[:, 2] - mid[2], [-0.050, -0.022, 0.022, 0.045], [nape, ey + 0.004, ey + 0.006, ey + 0.036]))
        inside = p[:, 1] > line(p)
        on = inside[quads].any(1) & (np.abs(c[:, 0]) < 0.12) & (c[:, 1] > nape - 0.01) & (self.region(quads, "head", "neck") > 0.9) & (np.abs(c[:, 0]) < 0.082 * self.k)
        cap = p.copy()
        cap[:, 1] = np.where(inside, p[:, 1], np.minimum(line(p), p[:, 1] + 0.016))  # the edge snaps onto the line
        side_cut = colour * 0.62 + np.array(spec["skin"]) * 0.16
        cap_colour = np.where(((p[:, 1] < ey + 0.047) & (p[:, 2] < mid[2] + 0.05))[:, None] & shorn, side_cut, colour * 0.92)
        self.emit(cap + n * 0.0028, n, quads[on], cap_colour, HAIR)
        on = inside[quads].all(1) & on
        roots = np.unique(quads[on])
        rng = np.random.default_rng(spec["seed"])
        picked = []
        for i in rng.permutation(roots):
            if all(np.linalg.norm(p[i] - p[k]) > spec["gap"] for k in picked):
                picked.append(i)
        shell = np.array([0.080, 0.112, 0.100]) * self.k
        knot = mid + np.array([0, 0.082, -0.075]) * self.k

        def grow(q, vel, length, width, fall, steps=9, lift=1.02, pull=None, tint=1.0):
            path = [q]
            for k in range(1, steps):
                u = k / (steps - 1)
                vel = vel / (np.linalg.norm(vel) + 1e-9) + np.array([0, -fall * (0.4 + u), 0])
                if pull is not None:
                    vel += (pull - path[-1]) * (9 if style == "topknot" else 4.5)
                vel /= np.linalg.norm(vel)
                x = path[-1] + vel * length / (steps - 1)
                l = np.linalg.norm((x - mid) / shell)
                if l < lift:
                    x = mid + (x - mid) * lift / l
                path.append(x)
            self.lock(path, width, colour * tint)

        for i in picked:
            if style != "topknot" and p[i][2] > mid[2] + 0.055 and p[i][1] < ey + 0.085:
                continue  # combed separately below
            q, d = p[i] - n[i] * 0.004, n[i]
            tint = rng.uniform(0.82, 1.16)
            front = np.clip((q[2] - mid[2]) / 0.07, 0, 1)
            if style == "topknot":
                if q[1] < ey + 0.045:
                    continue
                grow(q, knot - q, np.linalg.norm(knot - q) * 1.12, 0.0125, 0.0, 7, 1.035 + 0.035 * rng.random(), knot, tint)
            elif style == "combed":
                # Combed back from the brow, close to the skull, ends lifting a little at the nape.
                low_ = np.clip((ey + 0.03 - q[1]) / 0.06, 0, 1)
                vel = d * 0.22 + np.array([0.10 * np.sign(q[0]), 0.25 * front - 0.35 * (1 - front), -1.0])
                grow(q, vel, spec["length"] * (1.05 - 0.55 * low_) * rng.uniform(0.75, 1.15), rng.uniform(0.010, 0.0155), 0.20, 7, 1.02 + 0.075 * rng.random(), None, tint)
            else:
                vel = d * (0.9 - 0.45 * front) + np.array([0.9 * np.tanh(q[0] * 45), 0.6 * front - 0.1, -1.7 * front - 0.25])
                grow(q, vel, spec["length"] * rng.uniform(0.7, 1.25), rng.uniform(0.021, 0.029), 0.36, 7, 1.05 + 0.10 * rng.random(), None, tint)
        if style == "combed":
            for row, (count, dy, width) in enumerate(((15, 0.0, 0.0075), (13, 0.010, 0.0090), (11, 0.022, 0.0105))):
                for x in np.linspace(-0.057, 0.057, count) + rng.uniform(-0.002, 0.002, count):
                    q = np.array([x, ey + 0.051 + dy - 0.30 * max(0, abs(x) - 0.03), 0]); q[2] = self.on_face(q[0], q[1], -0.002)[2]
                    rise = 0.75 - 6.0 * max(0, abs(x) - 0.02)
                    behind = mid + np.array([1.5 * x, -0.045 + 0.02 * row, -0.150])
                    grow(q, np.array([5.0 * x + rng.uniform(-0.12, 0.12), rise, -0.30 - 0.25 * row]), 0.20 * rng.uniform(0.8, 1.1), width, 0.0, 9, 1.05 + 0.02 * row + 0.05 * rng.random(), behind, rng.uniform(0.80, 1.16))
            # A few loose strands that will not stay back.
            for x0, sway, long, wide in ((-0.034, -0.75, 0.120, 0.0042), (-0.022, -0.35, 0.095, 0.0034), (0.012, 0.55, 0.080, 0.0032), (0.030, 0.55, 0.128, 0.0046), (0.044, 1.1, 0.100, 0.0034)):
                q = np.array([x0, ey + 0.058, 0]); q[2] = self.on_face(q[0], q[1], 0.002)[2]
                vel, path = np.array([sway * 0.5, 0.9, 0.75]), [q]
                for u in np.linspace(0, 1, 10)[1:]:
                    vel = vel / np.linalg.norm(vel) + np.array([sway * 0.16 * (1 - 1.7 * u), -0.55, -0.12])
                    x = path[-1] + vel / np.linalg.norm(vel) * long / 9
                    path.append(np.array([x[0], x[1], max(x[2], self.on_face(x[0], x[1], 0.008)[2])]))
                self.lock(path, wide, colour * rng.uniform(1.0, 1.15))
        elif style != "topknot":  # fine strands combed back from the brow, over the flat front of the cap
            for row, (count, dy, width) in enumerate(((13, 0.0, 0.0085), (11, 0.012, 0.011), (9, 0.026, 0.013))):
                for x in np.linspace(-0.056, 0.056, count) + rng.uniform(-0.002, 0.002, count):
                    q = np.array([x, ey + 0.051 + dy - 0.30 * max(0, abs(x) - 0.03), 0]); q[2] = self.on_face(q[0], q[1], -0.002)[2]
                    away = np.tanh(x * 40)
                    grow(q, np.array([0.9 * away, 1.0, 0.10 - 0.25 * row]), spec["length"] * rng.uniform(0.75, 1.0), width, 0.34, 8, 1.05 + 0.03 * row + 0.03 * rng.random(), None, rng.uniform(0.84, 1.16))
        if style == "topknot":
            band = move(tube([(0, 0, 0), (0, 0.022, -0.012)], 0.017, 10), knot + [0, 0.0, -0.004])
            self.rigid(band, "head", spec["trim"], CLOTH, 80)
            for k in range(11):  # the tail bursts out of the band
                a = k / 11 * 2 * np.pi + rng.uniform(-0.2, 0.2)
                vel = np.array([0.55 * np.cos(a), 0.75 + 0.35 * np.sin(a), -0.75])
                path, x = [knot + [0, 0.012, -0.008]], knot + np.array([0, 0.012, -0.008])
                for u in np.linspace(0, 1, 8)[1:]:
                    vel = vel / np.linalg.norm(vel) + np.array([0, -0.38 * u - 0.05, -0.10])
                    x = x + vel / np.linalg.norm(vel) * rng.uniform(0.9, 1.1) * 0.145 / 7
                    path.append(x)
                self.lock(path, 0.021, colour * rng.uniform(0.85, 1.2), mid=knot)
            for x0, sway, long in ((-0.030, -0.5, 0.115), (-0.012, -0.9, 0.080), (0.016, 0.9, 0.098), (0.034, 0.5, 0.125)):  # forelocks
                q = np.array([x0, ey + 0.062, 0]); q[2] = self.on_face(q[0], q[1], 0.002)[2]
                vel, path = np.array([sway * 0.7, 0.55, 0.9]), [q]
                for u in np.linspace(0, 1, 9)[1:]:
                    vel = vel / np.linalg.norm(vel) + np.array([sway * 0.10, -0.62, -0.16])
                    x = path[-1] + vel / np.linalg.norm(vel) * long / 8
                    path.append(np.array([x[0], x[1], max(x[2], self.on_face(x[0], x[1], 0.007)[2])]))
                self.lock(path, 0.0125, colour * rng.uniform(0.95, 1.15))
    def braid(self, path, radius, colour, bead=True, jaw=False):
        path = np.asarray(path, float) * [1, 1, 1]
        n = len(path)
        r = [radius * (1 - 0.4 * i / n) * (0.72 + 0.4 * abs(np.sin(i / n * 22))) for i in range(n)]
        self.rigid(tube(path, r, 7), "head", colour, HAIR, 100, jaw=jaw)
        if bead:
            self.rigid(move(lathe([(0.0085, -0.008), (0.0105, -0.006), (0.0105, 0.006), (0.0085, 0.008)], 10), path[int(n * 0.86)]), "head", (0.80, 0.62, 0.30), METAL, jaw=jaw)

    def beard(self):
        eye, nose, mouth = self.face()
        p, n, spec = self.v, self.body_n, self.spec
        colour = np.array(spec["hair"])
        rng = np.random.default_rng(5)
        ids = np.unique(FACES["body"])
        q = p[ids]
        jaw = self.at["neck"][1] + 0.03
        cheek = np.abs(q[:, 0]) * 0.55 + nose[1] - 0.045
        zone = (q[:, 1] > jaw) & (q[:, 1] < np.minimum(cheek, mouth[1] + 0.013)) & (q[:, 2] > self.at["head"][2] + 0.018) & (np.abs(q[:, 0]) < 0.085)
        zone &= np.linalg.norm((q - mouth) / (0.024, 0.0085, 0.05), axis=1) > 1
        picked = []
        for i in rng.permutation(ids[zone]):
            if all(np.linalg.norm(p[i] - p[k]) > 0.0125 for k in picked):
                picked.append(i)
        chin = np.array([0, mouth[1] - 0.02, self.at["head"][2] + 0.05])
        for i in picked:
            centre = np.exp(-(p[i][0] / 0.045) ** 2)
            size = spec["beard"] * (0.45 + 0.75 * centre) * rng.uniform(0.85, 1.15)
            vel, path = n[i] * 0.9 + np.array([0, -0.5, 0.0]), [p[i]]
            for u in range(6):
                vel = vel / np.linalg.norm(vel) + np.array([-0.16 * np.sign(p[i][0]) * min(1, abs(p[i][0]) * 25), -0.42, 0.02])
                path.append(path[-1] + vel / np.linalg.norm(vel) * size / 6)
            self.lock(path, 0.016, colour * rng.uniform(0.82, 1.15), thick=0.5, mid=chin, jaw=True)
        for s in (-1, 1):  # moustache, then the two chin braids
            path = [self.on_face(s * (0.004 + 0.034 * u), mouth[1] + 0.0125 - 0.030 * u ** 1.6, 0.007) for u in np.linspace(0, 1, 7)]
            self.lock(path, 0.0085, colour * 1.12, thick=0.6, mid=chin)
            self.braid([(s * (0.022 + 0.012 * u), mouth[1] - 0.06 - 0.15 * u, nose[2] - 0.022 + 0.035 * np.sin(u * 2)) for u in np.linspace(0, 1, 26)], 0.0125, colour, jaw=True)

    # ---- clothes that hang

    def strap(self):
        """Baldric across the chest: the torso surface between two slanted planes."""
        at = self.at
        a, b = at["upperarm.R"] + [0.03, 0.02, 0], np.array([at["thigh.L"][0] + 0.05, at["spine"][1], 0])
        d = (b - a)[:2] / np.linalg.norm((b - a)[:2])
        n = np.array([-d[1], d[0]])
        y1, y0 = at["neck"][1] - 0.03, at["spine"][1]
        ids = np.unique(FACES["helper-tights"])
        torso = ids[(self.v[ids, 1] < y1 + 0.05) & (self.v[ids, 1] > y0 - 0.05) & (self.w[ids][:, [ORDER.index(x) for x in ("chest", "spine", "clavicle.L", "clavicle.R")]].sum(1) > 0.55)]
        up = 0.012 if self.spec["vest"] else 0.0
        for front in (1, -1):
            rows = []
            for t in np.linspace(0, 1, 14):
                mid = a[:2] + (b - a)[:2] * t
                row = []
                for w, lift in ((-0.026, 0.012), (-0.024, 0.026), (0.024, 0.026), (0.026, 0.012)):
                    q = mid + n * w
                    side = torso[self.v[torso, 2] * front > self.at["chest"][2] * front]
                    near = side[np.argsort(((self.v[side, :2] - q) ** 2).sum(1))[:5]]
                    row.append([q[0], q[1], self.v[near, 2].mean() + front * (lift + up)])
                rows.append(row if front > 0 else row[::-1])
            pos, uv, tri = grid(rows)
            self.rigid((pos, uv, tri[:, [0, 2, 1]] if self.flip(pos, tri, front) else tri), "chest", self.spec["belt"])

    def cloak(self):
        """An open cloak from the shoulders down, on its own bones, with a cowl or a fur collar."""
        at, spec = self.at, self.spec
        neck, sh = at["neck"], abs(at["upperarm.L"][0])
        end = at["shin.L"][1] + spec["cloak_hem"]
        cols, rows_n = 37, 16
        ang = np.linspace(-1, 1, cols)
        y0 = neck[1] + 0.012
        rng = np.random.default_rng(spec["seed"])
        torn = np.interp(np.arange(cols), np.arange(0, cols, 2), rng.uniform(0, spec["ragged"], (cols + 1) // 2))
        rows = []
        for t in np.linspace(0, 1, rows_n):
            over = min(1.0, t / 0.16)
            drop = max(0.0, (t - 0.16) / 0.84)
            rx = 0.085 + (sh + 0.05 - 0.085) * np.sin(over * np.pi / 2) + 0.07 * drop
            rz = 0.085 + 0.085 * np.sin(over * np.pi / 2) + 0.08 * drop
            y = y0 - 0.085 * over ** 2 - (y0 - 0.085 - end + torn) * drop
            a = ang * (2.55 - 0.92 * min(1.0, t / 0.3) - 0.10 * drop)
            fold = 1 + (0.10 * np.sin(ang * 19) + 0.035 * np.sin(ang * 41 + 1)) * drop ** 0.7
            rows.append(np.stack([rx * np.sin(a) * fold, np.broadcast_to(y, cols), neck[2] - 0.005 - 0.03 * over - rz * np.cos(a) * fold], -1))
        outer, uv, tri = grid(rows)
        if self.flip(outer, tri, -1):
            tri = tri[:, [0, 2, 1]]
        p1, n1, _, t1 = shade(outer, tri, uv, 100)
        heads = [self.bones[ORDER.index(c)][2][1] for c in CLOAK]
        knots = [neck[1] + 0.1, heads[0] - 0.12, heads[1] - 0.12, heads[2] - 0.14]
        w = np.zeros((len(p1), 4)); j = np.tile([ORDER.index("chest")] + [ORDER.index(c) for c in CLOAK], (len(p1), 1))
        for i in range(4):
            up = 1.0 if i == 0 else np.clip((knots[i - 1] - p1[:, 1]) / (knots[i - 1] - knots[i]), 0, 1)
            dn = 1.0 if i == 3 else np.clip((p1[:, 1] - knots[i + 1]) / (knots[i] - knots[i + 1]), 0, 1)
            w[:, i] = np.minimum(up, dn)
        w /= w.sum(1)[:, None]
        for sign, k in ((1, 1.0), (-1, 0.55)):
            col = np.tile([*(np.array(spec["cloak"]) * k), CLOTH], (len(p1), 1))
            col[p1[:, 1] < end + spec["ragged"] + 0.05, :3] = np.array(spec["cloak"]) * k * 0.74
            self.surface().add(p1 - n1 * (0.004 if sign < 0 else 0), n1 * sign, drape(p1), t1 if sign > 0 else t1[:, [0, 2, 1]], col, j, w)
        a = np.linspace(0, 2 * np.pi, 30, endpoint=False)
        if spec["cowl"]:
            # A hood pushed back: rolls of cloth around the neck, deep behind it.
            rows = []
            for f, (r, y, sag) in enumerate(((0.060, 0.030, 0.00), (0.082, 0.062, 0.00), (0.112, 0.058, 0.01), (0.135, 0.026, 0.02), (0.158, 0.022, 0.03), (0.182, -0.018, 0.045), (0.176, -0.058, 0.05))):
                back = 0.5 - 0.5 * np.cos(a)
                wob = 1 + 0.035 * np.sin(a * 5 + f * 1.3) + 0.02 * np.sin(a * 9 + f)
                rows.append(np.stack([(r + 0.010 * f) * 0.98 * np.sin(a) * wob, neck[1] + y - 0.030 * (1 - back) - sag * back + 0.008 * np.sin(a * 5 + f * 2), neck[2] + 0.012 + (r * 0.80 + 0.045 * back * (f > 2)) * np.cos(a) * wob], -1))
            part = grid(rows, close=True)
            if np.cross(part[0][part[2][:, 1]] - part[0][part[2][:, 0]], part[0][part[2][:, 2]] - part[0][part[2][:, 0]])[len(part[2]) // 2 - 30:len(part[2]) // 2 + 30, 1].sum() < 0:
                part = (part[0], part[1], part[2][:, [0, 2, 1]])
            self.rigid(part, "chest", np.array(spec["cloak"]) * 1.10, CLOTH, 180)
        if spec["mantle"]:
            rng = np.random.default_rng(2)
            for ring, (r, y, long) in enumerate(((0.70, -0.005, 0.10), (0.50, 0.018, 0.09), (0.32, 0.035, 0.075))):
                count = 34 - ring * 7
                for k in range(count):
                    b = (k + 0.5 * (ring % 2)) / count * 2 * np.pi
                    if ring < 2 and abs(b - np.pi) > 2.75:
                        continue  # open at the throat
                    d = np.array([np.sin(b), 0, np.cos(b)])
                    q = np.array([0, neck[1] + y, neck[2] - 0.01]) + d * [(sh + 0.05) * r + 0.03, 0, 0.13 * r + 0.055]
                    vel, path = d + [0, 0.35, 0], [q]
                    for u in range(4):
                        vel = vel / np.linalg.norm(vel) + np.array([0, -0.40, 0])
                        path.append(path[-1] + vel / np.linalg.norm(vel) * long * rng.uniform(0.8, 1.2) / 4)
                    self.lock(path, 0.024, np.array(spec["mantle"]) * rng.uniform(0.72, 1.15), "chest", 0.5, mid=np.array([0, neck[1] - 0.15, neck[2]]))
        self.rigid(move(lathe([(0.026, 0), (0.026, 0.006), (0.018, 0.011), (0.001, 0.013)], 14, axis="z"), (-0.10, neck[1] - 0.055, neck[2] + 0.125)), "chest", (0.85, 0.64, 0.30), METAL)

    def belt(self):
        y0 = self.at["spine"][1] - 0.01
        tights = np.unique(FACES["helper-tights"])
        ring = tights[(np.abs(self.v[tights, 1] - y0) < 0.05) & (self.w[tights][:, [ORDER.index("spine"), ORDER.index("hips"), ORDER.index("chest")]].sum(1) > 0.8)]
        rx, z0, z1 = np.abs(self.v[ring, 0]).max(), self.v[ring, 2].min(), self.v[ring, 2].max()
        cz, rz = (z0 + z1) / 2, (z1 - z0) / 2
        a = np.linspace(0, 2 * np.pi, 32, endpoint=False)
        ringed = lambda e, y: np.stack([(rx + e) * np.sin(a), np.full(32, y), cz + (rz + e) * np.cos(a)], -1)
        self.rigid(grid([ringed(0.02, y0 - 0.030), ringed(0.043, y0 - 0.028), ringed(0.043, y0 + 0.028), ringed(0.02, y0 + 0.030)], close=True), "spine", self.spec["belt"])
        front = cz + rz + 0.047
        self.rigid(move(box((0.064, 0.060, 0.01)), (0, y0, front)), "spine", (0.85, 0.64, 0.30), METAL)
        self.rigid(move(box((0.030, 0.2, 0.008)), (0.035, y0 - 0.11, front - 0.006)), "hips", self.spec["belt"])
        self.rigid(move(box((0.25, 0.034, 0.018)), (0.02, y0 - 0.055, front + 0.004), rot=rotation((0, 0, 1), -8)), "hips", (0.24, 0.13, 0.09))
        self.rigid(move(tube([(-0.21, 0, 0), (-0.12, 0, 0)], 0.012), (0.02, y0 - 0.055, front + 0.004), rot=rotation((0, 0, 1), -8)), "hips", (0.75, 0.62, 0.45))


def gear():
    """Weapons sit with the main grip at the origin and point along +Y; the cutting edge faces +Z."""
    nodes = []

    def node(name, parts):
        by = {}
        for material, part, colour, crease in parts:
            p, n, u, t = shade(part[0], part[2], part[1], crease)
            kind = {"steel": METAL, "iron": METAL}.get(material, CLOTH)
            name_ = material if material == "shield_paint" else "toon"
            by.setdefault(name_, Surface(name_)).add(p, n, u, t, np.tile((*colour, kind), (len(p), 1)))
        nodes.append((name, list(by.values())))

    rows = []
    for y, w, d in [(0.055, 0.027, 0.0032), (0.3, 0.026, 0.0030), (0.6, 0.022, 0.0026), (0.76, 0.0175, 0.0022), (0.82, 0.010, 0.0018), (0.846, 0.0008, 0.0006)]:
        f = d * 0.45 if y < 0.65 else d
        rows.append([(0, y, w), (d * 0.8, y, w * 0.62), (d, y, w * 0.4), (f, y, 0), (d, y, -w * 0.4), (d * 0.8, y, -w * 0.62), (0, y, -w),
                     (-d * 0.8, y, -w * 0.62), (-d, y, -w * 0.4), (-f, y, 0), (-d, y, w * 0.4), (-d * 0.8, y, w * 0.62)])
    blade = grid(rows, (0.3, 2), close=True)
    guard = move(tube([(0, 0, -0.058), (0, 0.002, -0.03), (0, 0, 0), (0, 0.002, 0.03), (0, 0, 0.058)], [0.008, 0.011, 0.012, 0.011, 0.008]), (0, 0.052, 0))
    pommel = merge(move(tube([(0, 0, -0.034), (0, 0, 0.034)], [0.008, 0.008]), (0, -0.052, 0)),
                   move(lathe([(0.002, -0.024), (0.012, -0.018), (0.016, -0.006), (0.014, 0.004)], 16), (0, -0.056, 0), (0.75, 1, 1.6)))
    grip = tube([(0, -0.05, 0), (0, -0.02, 0), (0, 0.02, 0), (0, 0.045, 0)], [0.0125, 0.0145, 0.0145, 0.013], 10, (1, 8))
    node("sword", [("steel", blade, (0.86, 0.88, 0.92), 18), ("iron", guard, (0.78, 0.6, 0.34), 60), ("iron", pommel, (0.78, 0.6, 0.34), 60), ("leather", grip, (0.33, 0.18, 0.1), 60)])

    haft = tube([(0, y, 0.004 * np.sin(y * 4)) for y in np.linspace(-0.55, 1.12, 16)], [0.0165 + 0.003 * (i < 2) for i in range(16)], 10, (0.4, 6))
    # Broad thin head: outline in the Y-Z plane, thickness along X.
    edge = [(0.155 * np.cos(a) + 0.045, 0.165 * np.sin(a)) for a in np.linspace(-1.12, 1.12, 13)]
    rows = []
    for (z, y) in edge:
        k = y / 0.165
        neck_y, neck_z = 0.036 * k, 0.012
        mid_y, mid_z = lambda t: neck_y + (y - neck_y) * t ** 1.7, lambda t: neck_z + (z - neck_z) * t
        ring = []
        for t, th in ((0, 0.014), (0.35, 0.007), (0.8, 0.0045), (0.93, 0.003), (1, 0.0004)):
            ring.append((th, mid_y(t), mid_z(t)))
        ring += [(-a, b, c) for a, b, c in ring[::-1]]
        rows.append(ring)
    head = move(grid(rows, (1, 1)), (0, 1.05, 0))
    socket = move(tube([(0, -0.045, 0), (0, 0.045, 0)], 0.0245, 12), (0, 1.05, 0))
    poll = move(box((0.026, 0.05, 0.026)), (0, 1.05, -0.026))
    inlay = [("iron", move(box((0.0135, 0.004, 0.05)), (0, 1.05 + o, 0.055)), (0.85, 0.7, 0.42), 30) for o in (-0.012, 0.0, 0.012)]
    wrap = [("leather", move(tube([(0, -0.1, 0), (0, 0.1, 0)], 0.0195, 10, (1, 10)), (0, y, 0)), (0.3, 0.17, 0.1), 60) for y in (-0.3, 0.12)]
    node("dane_axe", [("wood", haft, (0.62, 0.44, 0.27), 60), ("steel", head, (0.82, 0.84, 0.88), 25), ("iron", socket, (0.6, 0.6, 0.63), 60), ("iron", poll, (0.6, 0.6, 0.63), 30), *inlay, *wrap])

    def leaf(at, long, wide):
        """A leaf-shaped spear head with a raised middle."""
        rows = []
        for t, w in ((0, 0.012), (0.12, 0.016), (0.3, wide), (0.55, wide * 0.8), (0.8, wide * 0.42), (1, 0.0006)):
            d = 0.009 * (1 - t) + 0.0006
            rows.append([(0, at + long * t, w), (d, at + long * t, 0), (0, at + long * t, -w), (-d, at + long * t, 0)])
        return grid(rows, close=True)

    red = (0.62, 0.13, 0.12)
    shaft = tube([(0, y, 0.003 * np.sin(y * 5)) for y in np.linspace(-0.80, 0.90, 12)], 0.0155, 8)
    tails = [("cloth", tube([(0.012 * k, 0.80, 0.014), (0.022 * k, 0.74, 0.034), (0.030 * k, 0.66, 0.030)], [0.010, 0.013, 0.002], 5), red, 100) for k in (-1, 1)]
    node("spear", [("wood", shaft, (0.42, 0.27, 0.17), 60), ("steel", leaf(0.88, 0.27, 0.034), (0.86, 0.88, 0.92), 20), ("iron", move(tube([(0, -0.03, 0), (0, 0.04, 0)], 0.021, 10), (0, 0.87, 0)), (0.78, 0.6, 0.34), 60),
                   ("iron", move(tube([(0, -0.03, 0), (0, 0.03, 0)], 0.020, 8), (0, -0.80, 0)), (0.78, 0.6, 0.34), 60), ("cloth", move(tube([(0, -0.09, 0), (0, 0.09, 0)], 0.0195, 8), (0, 0, 0)), red, 60),
                   ("cloth", move(tube([(0, -0.05, 0), (0, 0.05, 0)], 0.0205, 8), (0, 0.79, 0)), red, 60), *tails])
    node("javelin", [("wood", tube([(0, -0.72, 0), (0, 0.62, 0)], 0.0125, 7), (0.52, 0.36, 0.22), 60), ("steel", leaf(0.60, 0.20, 0.026), (0.86, 0.88, 0.92), 20),
                     ("cloth", move(tube([(0, -0.06, 0), (0, 0.06, 0)], 0.0165, 7), (0, 0, 0)), (0.80, 0.74, 0.62), 60)])

    R = 0.43
    dome = lambda r: 0.035 * (1 - (r / R) ** 2)
    face = lathe([(r, dome(r) + 0.006) for r in np.linspace(R, 0.0, 10)], 48, axis="z")
    p = face[0]
    face = (p, 0.5 + np.stack([p[:, 0], -p[:, 1]], -1) / (2 * R), face[2])
    back = lathe([(r, dome(r) - 0.004) for r in np.linspace(0.0, R, 6)], 48, axis="z")
    p = back[0]
    back = (p, 0.5 + p[:, :2] / (2 * R), back[2])
    a = np.linspace(0, 2 * np.pi, 49)
    rim = tube(np.stack([R * np.cos(a), R * np.sin(a), np.full(49, 0.001)], -1), 0.0095, 8, (1, 30))
    boss = lathe([(0.105, 0.036), (0.1, 0.042), (0.078, 0.044), (0.072, 0.06), (0.055, 0.088), (0.028, 0.104), (0.001, 0.108)], 32, axis="z")
    rivets = [move(lathe([(0.008, 0), (0.006, 0.005), (0.001, 0.0065)], 8, axis="z"), (0.09 * np.cos(t), 0.09 * np.sin(t), 0.042)) for t in np.linspace(0, 2 * np.pi, 8, endpoint=False)]
    clamps = [move(box((0.03, 0.022, 0.026)), (R * np.cos(t), R * np.sin(t), 0.002), rot=rotation((0, 0, 1), np.degrees(t))) for t in np.linspace(0, 2 * np.pi, 12, endpoint=False)]
    bar = move(box((0.62, 0.035, 0.02)), (0, 0, -0.005))
    node("shield", [("shield_paint", face, (1, 1, 1), 60), ("wood", back, (0.5, 0.36, 0.23), 60), ("leather", rim, (0.45, 0.28, 0.16), 60), ("iron", boss, (0.72, 0.73, 0.76), 50),
                    ("iron", merge(*rivets), (0.75, 0.6, 0.36), 50), ("iron", merge(*clamps), (0.55, 0.55, 0.57), 30), ("wood", bar, (0.45, 0.32, 0.2), 30)])
    write_glb(f"{OUT}/gear.glb", nodes)


MALE = "macrodetails/universal-male-young-"
SPECS = {
    # The lead: a quick young spear fighter, dark hair tied up, sea-blue cloak, painted cheeks.
    "kari": dict(middle=0.08, height=1.79, targets={"macrodetails/caucasian-male-young": 1.0, MALE + "averagemuscle-averageweight": 0.75, MALE + "maxmuscle-averageweight": 0.25}, seed=11, jaw=0.10, nose=0.30, mark="band", brow_shade=0.42, look=dict(wide=0.0172, up=0.0072, down=0.0048, tilt=0.0014, apart=1.02, iris=0.0066, lash=0.00165, gap=0.0052, arch=0.0054, brow=0.0031, nose=0.92, mouth=0.0175, smirk=0.0006),
                 skin=(0.92, 0.77, 0.68), hair=(0.34, 0.27, 0.30), iris=(0.66, 0.45, 0.22), paint=(0.16, 0.36, 0.50), ink=None, tunic=(0.70, 0.65, 0.55), trim=(0.62, 0.40, 0.20), vest=(0.45, 0.31, 0.23),
                 trousers=(0.28, 0.29, 0.34), wraps=(0.66, 0.60, 0.50), shoes=(0.30, 0.18, 0.12), bracers=(0.40, 0.23, 0.15), belt=(0.44, 0.22, 0.12), tunic_hem=0.24, baggy=0.030, beard=0, sleeves=True,
                 cloak=(0.22, 0.34, 0.40), cloak_hem=-0.12, ragged=0.10, cowl=True, mantle=None, style="topknot", length=0.1, gap=0.019),
    # A weathered young shield fighter: ash-blond hair combed back, stubble, undyed wool and leather.
    "eirik": dict(middle=0.02, stubble=0.10, height=1.83, targets={"macrodetails/caucasian-male-young": 1.0, MALE + "maxmuscle-averageweight": 0.45, MALE + "averagemuscle-averageweight": 0.55}, seed=7, jaw=0.05, nose=0.22, mark="nick", brow_shade=0.52, look=dict(wide=0.0162, up=0.0060, down=0.0040, tilt=0.0005, apart=1.02, iris=0.0058, lash=0.00150, gap=0.0046, arch=0.0034, brow=0.0032, nose=1.08, mouth=0.0195, smirk=0.0),
                  skin=(0.88, 0.75, 0.67), hair=(0.76, 0.63, 0.42), iris=(0.40, 0.44, 0.46), paint=None, ink=None, tunic=(0.33, 0.37, 0.42), trim=(0.60, 0.50, 0.34), vest=(0.37, 0.28, 0.21),
                  trousers=(0.30, 0.27, 0.25), wraps=(0.52, 0.46, 0.37), shoes=(0.24, 0.16, 0.11), bracers=(0.36, 0.23, 0.15), belt=(0.29, 0.17, 0.10), tunic_hem=0.17, baggy=0.020, beard=0, sleeves=True,
                  cloak=(0.47, 0.41, 0.33), cloak_hem=-0.02, ragged=0.07, cowl=True, mantle=None, style="combed", length=0.17, gap=0.0165),
    "torvald": dict(middle=0.05, height=1.94, targets={"macrodetails/caucasian-male-young": 0.8, "macrodetails/caucasian-male-old": 0.2, MALE + "maxmuscle-maxweight": 0.12, MALE + "maxmuscle-averageweight": 0.88}, seed=3, jaw=0.0, nose=0.12, mark="scar", brow_shade=0.55, look=dict(wide=0.0160, up=0.0060, down=0.0046, tilt=0.0004, apart=1.02, iris=0.0060, lash=0.00150, gap=0.0044, arch=0.0040, brow=0.0038, nose=1.30, mouth=0.0200, smirk=0.0),
                    skin=(0.87, 0.69, 0.59), hair=(0.57, 0.37, 0.26), iris=(0.35, 0.60, 0.40), paint=None, ink=(0.16, 0.24, 0.32), tunic=(0.43, 0.17, 0.14), trim=(0.20, 0.15, 0.14), vest=(0.38, 0.29, 0.24),
                    trousers=(0.33, 0.29, 0.28), wraps=(0.48, 0.38, 0.28), shoes=(0.22, 0.13, 0.09), bracers=(0.34, 0.20, 0.13), belt=(0.26, 0.14, 0.09), tunic_hem=0.12, baggy=0.012, beard=0.085, sleeves=False,
                    cloak=(0.32, 0.27, 0.27), cloak_hem=0.06, ragged=0.05, cowl=False, mantle=(0.36, 0.27, 0.23), style="wild", length=0.20, gap=0.024),
}



def weld(s):
    """Merges equal vertices, which the crease splitting leaves behind."""
    cols = [np.concatenate(getattr(s, k)) for k in ("pos", "nrm", "uv", "col", "joints", "weights")]
    if s.targets:
        s.mor = [np.concatenate(s.mor)]
    extra = [np.round(s.mor[0].reshape(len(cols[0]), -1) * 20000)] if s.targets else []
    key = np.concatenate([*extra, np.round(cols[0] * 20000), np.round(cols[1] * 24), np.round(cols[2] * 1000), np.round(cols[3] * 255), cols[4], np.round(cols[5] * 60)], 1).astype(np.int32)
    _, first, inv = np.unique(key, axis=0, return_index=True, return_inverse=True)
    for k, c in zip(("pos", "nrm", "uv", "col", "joints", "weights"), cols):
        setattr(s, k, [c[first]])
    if s.targets:
        s.mor = [s.mor[0][first]]
    tri = inv.reshape(-1)[np.concatenate(s.idx)].reshape(-1, 3)
    tri = tri[(tri[:, 0] != tri[:, 1]) & (tri[:, 1] != tri[:, 2]) & (tri[:, 0] != tri[:, 2])]
    s.idx, s.count = [tri.reshape(-1).astype(np.uint32)], len(first)


meta = {}
for name, spec in SPECS.items():
    f = Fighter(spec)
    f.build()
    for surface in f.surfaces.values():
        weld(surface)
    write_glb(f"{OUT}/{name}.glb", [("body", [f.surfaces["toon"]]), ("face", [f.surfaces["face"]])], f.bones)
    meta[name] = {"bones": {n: np.round(p, 5).tolist() for n, _, p in f.bones},
                  "grip": {s: {k: np.round(x, 5).tolist() for k, x in g.items()} for s, g in f.grip.items()}}
    print(name, {k: (s.count, sum(len(i) for i in s.idx) // 3) for k, s in f.surfaces.items()})
gear()
json.dump(meta, open(f"{OUT}/fighters.json", "w"), indent=1)
