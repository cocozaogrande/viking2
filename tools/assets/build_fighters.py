"""Builds the fighters and their gear from MakeHuman's CC0 base mesh.

Everything is one drawn-look surface: flat vertex colours, no textures. The alpha of a vertex colour
says what it is made of: 1 cloth, 0.9 hair, 0.7 skin, 0.4 metal, 0.1 eyes (see toon.gdshader).

usage: build_fighters.py <makehuman/makehuman/data> <output dir>
"""
import json
import sys

import numpy as np

from glb import Surface, write_glb
from shapes import box, grid, lathe, merge, move, rotation, shade, tube

CLOTH, HAIR, SKIN, METAL, EYE = 1.0, 0.9, 0.7, 0.4, 0.1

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
        self.stylise()
        self.body_n = self.calm_normals()

    def stylise(self):
        """Drawn proportions: larger eyes, a small nose, a jaw that tapers to the chin."""
        v, spec = self.v, self.spec
        eye, nose, mouth = self.face()
        near_head = self.w[:, ORDER.index("head")] > 0.3
        front = near_head & (v[:, 2] > self.at["head"][2] - 0.02)
        # Jaw and cheeks.
        t = np.clip((eye["L"][1] - 0.012 - v[:, 1]) / 0.085, 0, 1) * near_head
        v[:, 0] *= 1 - spec["jaw"] * t
        # Nose: narrower and flatter.
        d = np.linalg.norm((v - (nose + [0, 0.008, -0.004])) / (0.020, 0.030, 0.026), axis=1)
        k = np.exp(-d * d) * front
        v[:, 0] *= 1 - 0.34 * k
        v[:, 2] -= 0.0075 * k
        # Lips are drawn, so the mesh ones are pressed flat.
        d = np.linalg.norm((v - mouth) / (0.030, 0.013, 0.03), axis=1)
        v[:, 2] -= 0.003 * np.exp(-d * d) * front
        # Eyes, with the balls behind them.
        for s in "LR":
            c = eye[s] + [0, 0, 0.008]
            d = np.linalg.norm((v - c) / (0.030, 0.026, 0.034), axis=1)
            k = np.exp(-d * d * 0.8)[:, None] * (near_head | (d < 1))[:, None]
            v += (v - c) * k * [0.34, 0.80 * spec["eyes"], 0.0]

    def calm_normals(self):
        """Normals of the face lean toward an egg shape, which keeps the shadow edge clean."""
        n = smooth_normals(self.v, FACES["body"])
        eye, nose, _ = self.face()
        c = np.array([0, eye["L"][1] - 0.012, self.at["head"][2] + 0.01])
        egg = (self.v - c) / np.array([0.075, 0.115, 0.095]) ** 2
        egg /= np.linalg.norm(egg, axis=1)[:, None] + 1e-9
        k = 0.82 * self.w[:, ORDER.index("head")] * np.clip((self.v[:, 1] - self.at["neck"][1] - 0.03) / 0.03, 0, 1)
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
        return self.surfaces.setdefault(name, Surface(name))

    def emit(self, pos, nrm, quads, colour, kind=CLOTH, weights=None):
        weights = self.w if weights is None else weights
        src, inv = np.unique(quads, return_inverse=True)
        faces = inv.reshape(-1, 4)
        j = np.argsort(-weights[src], axis=1)[:, :4]
        x = np.take_along_axis(weights[src], j, 1)
        colour = np.asarray(colour, float)
        col = np.broadcast_to(colour, (len(pos), 3))[src]
        col = np.concatenate([col, np.full((len(src), 1), kind)], 1)
        self.surface().add(pos[src], nrm[src], np.zeros((len(src), 2)), np.concatenate([faces[:, [0, 1, 2]], faces[:, [0, 2, 3]]]), col, j, x / x.sum(1)[:, None])

    def rigid(self, part, bone, colour, kind=CLOTH, crease=50, normal=None):
        p, n, u, t = shade(part[0], part[2], part[1], crease)
        if normal is not None:
            n = normal(p, n)
        w = np.zeros((len(p), 4)); w[:, 0] = 1
        j = np.zeros((len(p), 4), int); j[:, 0] = ORDER.index(bone)
        self.surface().add(p, n, np.zeros((len(p), 2)), t, np.tile((*colour, kind), (len(p), 1)), j, w)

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

    def on_face(self, x, y, lift=0.0):
        """The point of the face seen from the front at x, y."""
        if not hasattr(self, "_front"):
            ids = np.unique(FACES["body"])
            self._front = ids[(self.body_n[ids, 2] > 0.1) & (self.v[ids, 2] > self.at["head"][2] + 0.02) & (self.v[ids, 1] > self.at["neck"][1])]
        q = self.v[self._front]
        d = ((q[:, :2] - [x, y]) ** 2).sum(1)
        near = np.argsort(d)[:6]
        w = 1 / (d[near] + 1e-7)
        return np.array([x, y, max((q[near, 2] * w).sum() / w.sum(), np.sort(q[near[:4], 2])[-2]) + lift])

    def stroke(self, points, widths, colour, lift=0.0022):
        """A line drawn on the face, like a brush would."""
        rows = []
        points = np.asarray(points, float)
        side = np.gradient(points, axis=0)
        side = np.stack([-side[:, 1], side[:, 0]], -1)
        side /= np.linalg.norm(side, axis=1)[:, None] + 1e-9
        for (x, y), s, w in zip(points, side, widths):
            rows.append([self.on_face(x + s[0] * w * k, y + s[1] * w * k, lift) for k in (-1, 0, 1)])
        part = grid(rows)
        if self.flip(part[0], part[2], 1):
            part = (part[0], part[1], part[2][:, [0, 2, 1]])
        self.rigid(part, "head", colour, EYE, 180)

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
        self.emit(v, self.body_n, body[visible], self.skin_colours(), SKIN)
        self.eyes()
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
            blend(nose + [0.043 * s, 0.0, -0.03], (0.022, 0.014, 0.05), base * [1.0, 0.86, 0.82], 0.35)
        blend(nose - [0, 0.013, 0.01], (0.013, 0.006, 0.03), base * [0.86, 0.72, 0.68], 0.6)
        under = np.clip((mouth[1] - 0.045 - p[:, 1]) / 0.02, 0, 1)[:, None] * (p[:, 2] < nose[2] - 0.035)[:, None]
        col = col * (1 - 0.22 * under)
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
        eye = {s: self.v[np.unique(FACES[f"helper-{s.lower()}-eye"])].mean(0) for s in "LR"}
        ids = np.unique(FACES["body"])
        near = ids[(np.abs(self.v[ids, 0]) < 0.02) & (np.abs(self.v[ids, 1] - eye["L"][1] + 0.045) < 0.03)]
        nose = self.v[near[np.argmax(self.v[near, 2])]]
        teeth = self.v[np.unique(FACES["helper-upper-teeth"])]
        return eye, nose, np.array([0, teeth[:, 1].min(), nose[2] - 0.012])

    def eyes(self):
        for s in "lr":
            ids = np.unique(FACES[f"helper-{s}-eye"])
            c = (self.v[ids].max(0) + self.v[ids].min(0)) / 2
            r = (self.v[ids, 0].max() - self.v[ids, 0].min()) / 2 * 0.985
            inward = -0.06 if s == "l" else 0.06
            iris = np.array(self.spec["iris"])
            # Rings meet twice at every colour border, so the borders stay sharp.
            borders = [(0.0, (0.03, 0.03, 0.05)), (0.24, (0.03, 0.03, 0.05)), (0.24, iris), (0.50, iris * 0.75), (0.50, (0.05, 0.05, 0.08)), (0.58, (0.05, 0.05, 0.08)),
                       (0.58, (0.93, 0.93, 0.92)), (0.9, (0.90, 0.90, 0.90)), (1.35, (0.62, 0.60, 0.62)), (1.9, (0.4, 0.35, 0.35))]
            a = np.linspace(0, 2 * np.pi, 20, endpoint=False)
            turn = rotation((0, 1, 0), np.degrees(inward))
            for (p0, c0), (p1, c1) in zip(borders, borders[1:]):
                if p0 == p1:
                    continue
                rows = [c + (r * np.stack([np.sin(p) * np.cos(a), np.sin(p) * np.sin(a), np.full(20, np.cos(p))], -1)) @ turn.T for p in (max(p0, 0.001), p1)]
                p, uv, t = grid(rows, close=True)
                self.rigid((p, uv, t[:, [0, 2, 1]]), "head", c1 if p0 else c0, EYE, 180)
            shine = c + r * 1.03 * np.array([0.20, 0.24, 0.95])
            self.rigid(move(lathe([(0.0022, 0), (0.0001, 0.0004)], 8, axis="z"), shine), "head", (1, 1, 1), EYE, 180)

    def features(self):
        """Brows, lash lines and mouth, drawn as strokes."""
        eye, nose, mouth = self.face()
        spec = self.spec
        ink = np.array(spec["hair"]) * 0.45
        for s, k in (("L", 1), ("R", -1)):
            e = eye[s]
            u = np.linspace(0, 1, 9)
            # Brows drop toward the nose: a fighter's frown.
            x = e[0] - k * 0.017 + k * 0.043 * u
            y = e[1] + 0.0195 + 0.0125 * u ** 0.8 - 0.010 * u ** 3
            self.stroke(np.stack([x, y], -1)[::k], (0.0058 * (1 - 0.8 * u))[::k], ink, 0.0085)
            # Upper lash line follows the ball of the eye.
            ids = np.unique(FACES[f"helper-{s.lower()}-eye"])
            r = (self.v[ids, 0].max() - self.v[ids, 0].min()) / 2
            c = (self.v[ids].max(0) + self.v[ids].min(0)) / 2
            for lower in (0, 1):
                a = np.linspace(-1.0, 1.12, 10) if not lower else np.linspace(-0.2, 0.95, 7)
                rows = []
                for i, t in enumerate(a):
                    h = (0.50 - 0.20 * t * t + 0.05 * t) if not lower else (-0.42 + 0.16 * t * t)
                    w = (0.20 if not lower else 0.05) * (0.45 + 0.55 * np.sin((i + 0.6) / len(a) * np.pi))
                    row = []
                    for q in (h, h + w):
                        d = np.array([k * t * 0.80, q, 0]); d[2] = np.sqrt(max(0.05, 1 - d[0] ** 2 - d[1] ** 2))
                        row.append(c + d * r * 1.13)
                    rows.append(row)
                part = grid(rows)
                if self.flip(part[0], part[2], 1):
                    part = (part[0], part[1], part[2][:, [0, 2, 1]])
                self.rigid(part, "head", (0.10, 0.07, 0.07), EYE, 180)
        x = np.linspace(-0.0205, 0.0205, 9)
        y = mouth[1] - 0.001 - 0.0022 * (x / 0.0205) ** 2 + 0.0008 * np.cos(x * 300)
        self.stroke(np.stack([x, y], -1), 0.0017 * (1.3 - np.abs(x) / 0.0205), (0.30, 0.13, 0.12), 0.0045)
        for k in (-1, 1):
            if spec["paint"]:
                # War paint: two bars down the cheek.
                for dx, long in ((0.0, 0.034), (0.011, 0.024)):
                    e = eye["L"]
                    pts = [(k * (e[0] + dx - 0.004 + 0.003 * t), e[1] - 0.019 - long * t) for t in np.linspace(0, 1, 6)]
                    self.stroke(pts, 0.0032 * np.array([0.8, 1, 1, 0.95, 0.8, 0.3]), spec["paint"], 0.0040)

    # ---- hair, drawn as big locks

    def lock(self, path, width, colour, bone="head", thick=0.30, taper=None, mid=None):
        path = np.asarray(path, float)
        n = len(path)
        u = np.linspace(0, 1, n)
        w = width * (np.interp(u, [0, 0.25, 0.6, 1], [0.7, 1, 0.8, 0.03]) if taper is None else taper(u))
        t = np.gradient(path, axis=0)
        t /= np.linalg.norm(t, axis=1)[:, None] + 1e-9
        mid = self.skull if mid is None else mid
        out = path - mid
        out /= np.linalg.norm(out, axis=1)[:, None] + 1e-9
        side = np.cross(t, out)
        side /= np.linalg.norm(side, axis=1)[:, None] + 1e-9
        up = np.cross(side, t)
        rows = []
        for a in np.linspace(0, 2 * np.pi, 6, endpoint=False):
            rows.append(path + side * (np.cos(a) * w)[:, None] + up * (np.sin(a) * w * thick)[:, None])
        part = grid(np.transpose(rows, (1, 0, 2)), close=True)
        p, _, tri = part
        fn = np.cross(p[tri[:, 1]] - p[tri[:, 0]], p[tri[:, 2]] - p[tri[:, 0]])
        near = np.argmin(((p[tri].mean(1)[:, None] - path[None]) ** 2).sum(-1), 1)
        if ((p[tri].mean(1) - path[near]) * fn).sum() < 0:
            part = (part[0], part[1], tri[:, [0, 2, 1]])
        self.rigid(part, bone, np.clip(colour, 0, 1), HAIR, 180)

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
        line = np.where(c[:, 2] > mid[2] + 0.03, ey + 0.052 - 0.3 * np.clip(np.abs(c[:, 0]) - 0.03, 0, 1), np.where(c[:, 2] > mid[2] - 0.015, ey + 0.004, nape))
        on = (c[:, 1] > line) & (np.abs(c[:, 0]) < 0.12) & (c[:, 1] > nape)
        style = spec["style"]
        shorn = style == "topknot"
        self.emit(p + n * 0.004, n, quads[on], np.where((p[:, 1] < ey + 0.045)[:, None] & shorn, colour * 0.55 + np.array(spec["skin"]) * 0.22, colour * 0.8))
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
                    vel += (pull - path[-1]) * 9
                vel /= np.linalg.norm(vel)
                x = path[-1] + vel * length / (steps - 1)
                l = np.linalg.norm((x - mid) / shell)
                if l < lift:
                    x = mid + (x - mid) * lift / l
                path.append(x)
            self.lock(path, width, colour * tint)

        for i in picked:
            q, d = p[i] + n[i] * 0.002, n[i]
            tint = rng.uniform(0.82, 1.16)
            front = np.clip((q[2] - mid[2]) / 0.07, 0, 1)
            if style == "topknot":
                if q[1] < ey + 0.045:
                    continue
                grow(q, knot - q, np.linalg.norm(knot - q) * 1.12, 0.017, 0.0, 7, 1.04, knot, tint)
            elif style == "swept":
                vel = d * 0.6 + np.array([1.2 * np.sign(q[0]) * (0.35 + front), 0.5 * front - 0.3, -1.5 * front - 0.3])
                grow(q, vel, spec["length"] * rng.uniform(0.8, 1.15), rng.uniform(0.022, 0.030), 0.50, 10, 1.04 + 0.05 * rng.random(), None, tint)
            else:
                vel = d * 1.1 + np.array([0.9 * np.sign(q[0]), 0.45 * front - 0.1, -1.1 * front - 0.25])
                grow(q, vel, spec["length"] * rng.uniform(0.7, 1.25), rng.uniform(0.022, 0.032), 0.36, 9, 1.05 + 0.10 * rng.random(), None, tint)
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
        if style == "swept":
            for s in (-1, 1):  # temple braids
                self.braid([(s * (0.080 + 0.012 * u), ey + 0.01 - 0.20 * u, mid[2] + 0.03 + 0.02 * u) for u in np.linspace(0, 1, 28)], 0.0095, colour * 1.05)

    def braid(self, path, radius, colour, bead=True):
        path = np.asarray(path, float) * [1, 1, 1]
        n = len(path)
        r = [radius * (1 - 0.4 * i / n) * (0.72 + 0.4 * abs(np.sin(i / n * 22))) for i in range(n)]
        self.rigid(tube(path, r, 7), "head", colour, CLOTH, 100)
        if bead:
            self.rigid(move(lathe([(0.0085, -0.008), (0.0105, -0.006), (0.0105, 0.006), (0.0085, 0.008)], 10), path[int(n * 0.86)]), "head", (0.80, 0.62, 0.30), METAL)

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
            self.lock(path, 0.016, colour * rng.uniform(0.82, 1.15), thick=0.5, mid=chin)
        for s in (-1, 1):  # moustache, then the two chin braids
            path = [self.on_face(s * (0.004 + 0.034 * u), mouth[1] + 0.0125 - 0.030 * u ** 1.6, 0.007) for u in np.linspace(0, 1, 7)]
            self.lock(path, 0.0085, colour * 1.12, thick=0.6, mid=chin)
            self.braid([(s * (0.022 + 0.012 * u), mouth[1] - 0.06 - 0.15 * u, nose[2] - 0.022 + 0.035 * np.sin(u * 2)) for u in np.linspace(0, 1, 26)], 0.0125, colour)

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
            self.surface().add(p1 - n1 * (0.004 if sign < 0 else 0), n1 * sign, np.zeros((len(p1), 2)), t1 if sign > 0 else t1[:, [0, 2, 1]], col, j, w)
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
                    for u in range(6):
                        vel = vel / np.linalg.norm(vel) + np.array([0, -0.34, 0])
                        path.append(path[-1] + vel / np.linalg.norm(vel) * long * rng.uniform(0.8, 1.2) / 6)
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
    "kari": dict(height=1.79, targets={"macrodetails/caucasian-male-young": 1.0, MALE + "averagemuscle-averageweight": 0.75, MALE + "maxmuscle-averageweight": 0.25}, seed=11, jaw=0.17, eyes=1.0,
                 skin=(0.90, 0.69, 0.57), hair=(0.25, 0.19, 0.20), iris=(0.85, 0.55, 0.16), paint=(0.10, 0.33, 0.52), ink=None, tunic=(0.80, 0.74, 0.62), trim=(0.82, 0.52, 0.18), vest=(0.45, 0.31, 0.23),
                 trousers=(0.28, 0.29, 0.34), wraps=(0.66, 0.60, 0.50), shoes=(0.30, 0.18, 0.12), bracers=(0.40, 0.23, 0.15), belt=(0.44, 0.22, 0.12), tunic_hem=0.24, baggy=0.030, beard=0, sleeves=True,
                 cloak=(0.17, 0.37, 0.46), cloak_hem=-0.12, ragged=0.10, cowl=True, mantle=None, style="topknot", length=0.1, gap=0.019),
    "eirik": dict(height=1.83, targets={"macrodetails/caucasian-male-young": 1.0, MALE + "maxmuscle-averageweight": 0.5, MALE + "averagemuscle-averageweight": 0.5}, seed=7, jaw=0.11, eyes=0.85,
                  skin=(0.92, 0.72, 0.60), hair=(0.82, 0.66, 0.42), iris=(0.22, 0.50, 0.78), paint=None, ink=None, tunic=(0.20, 0.31, 0.50), trim=(0.85, 0.72, 0.42), vest=(0.45, 0.47, 0.52),
                  trousers=(0.34, 0.27, 0.22), wraps=(0.62, 0.55, 0.42), shoes=(0.27, 0.17, 0.11), bracers=(0.45, 0.28, 0.16), belt=(0.36, 0.19, 0.10), tunic_hem=0.17, baggy=0.014, beard=0, sleeves=True,
                  cloak=(0.62, 0.56, 0.46), cloak_hem=0.02, ragged=0.0, cowl=False, mantle=(0.70, 0.66, 0.60), style="swept", length=0.20, gap=0.028),
    "torvald": dict(height=1.94, targets={"macrodetails/caucasian-male-young": 0.8, "macrodetails/caucasian-male-old": 0.2, MALE + "maxmuscle-maxweight": 0.12, MALE + "maxmuscle-averageweight": 0.88}, seed=3, jaw=0.02, eyes=0.5,
                    skin=(0.84, 0.60, 0.48), hair=(0.58, 0.25, 0.14), iris=(0.35, 0.60, 0.40), paint=None, ink=(0.16, 0.24, 0.32), tunic=(0.50, 0.12, 0.11), trim=(0.20, 0.15, 0.14), vest=(0.38, 0.29, 0.24),
                    trousers=(0.33, 0.29, 0.28), wraps=(0.48, 0.38, 0.28), shoes=(0.22, 0.13, 0.09), bracers=(0.34, 0.20, 0.13), belt=(0.26, 0.14, 0.09), tunic_hem=0.12, baggy=0.012, beard=0.085, sleeves=False,
                    cloak=(0.32, 0.27, 0.27), cloak_hem=0.06, ragged=0.05, cowl=False, mantle=(0.36, 0.27, 0.23), style="wild", length=0.21, gap=0.028),
}



def weld(s):
    """Merges equal vertices, which the crease splitting leaves behind."""
    cols = [np.concatenate(getattr(s, k)) for k in ("pos", "nrm", "uv", "col", "joints", "weights")]
    key = np.concatenate([np.round(cols[0] * 20000), np.round(cols[1] * 24), np.round(cols[2] * 1000), np.round(cols[3] * 255), cols[4], np.round(cols[5] * 60)], 1).astype(np.int32)
    _, first, inv = np.unique(key, axis=0, return_index=True, return_inverse=True)
    for k, c in zip(("pos", "nrm", "uv", "col", "joints", "weights"), cols):
        setattr(s, k, [c[first]])
    tri = inv.reshape(-1)[np.concatenate(s.idx)].reshape(-1, 3)
    tri = tri[(tri[:, 0] != tri[:, 1]) & (tri[:, 1] != tri[:, 2]) & (tri[:, 0] != tri[:, 2])]
    s.idx, s.count = [tri.reshape(-1).astype(np.uint32)], len(first)


meta = {}
for name, spec in SPECS.items():
    f = Fighter(spec)
    f.build()
    for surface in f.surfaces.values():
        weld(surface)
    write_glb(f"{OUT}/{name}.glb", [("body", list(f.surfaces.values()))], f.bones)
    meta[name] = {"bones": {n: np.round(p, 5).tolist() for n, _, p in f.bones},
                  "grip": {s: {k: np.round(x, 5).tolist() for k, x in g.items()} for s, g in f.grip.items()}}
    print(name, {k: (s.count, sum(len(i) for i in s.idx) // 3) for k, s in f.surfaces.items()})
gear()
json.dump(meta, open(f"{OUT}/fighters.json", "w"), indent=1)
