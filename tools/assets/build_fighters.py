"""Builds the fighters and their gear from MakeHuman's CC0 base mesh.

usage: build_fighters.py <makehuman/makehuman/data> <output dir>
"""
import json
import sys

import numpy as np

from glb import Surface, write_glb
from shapes import box, grid, lathe, merge, move, rotation, shade, tube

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
        self.body_n = smooth_normals(self.v, FACES["body"])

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

    def surface(self, name):
        return self.surfaces.setdefault(name, Surface(name))

    def top4(self, w):
        j = np.argsort(-w, axis=1)[:, :4]
        x = np.take_along_axis(w, j, 1)
        return j, x / x.sum(1)[:, None]

    def emit(self, material, pos, nrm, quads, uv=None, col=None, weights=None, corner_uv=None):
        """corner_uv (faces, 4, 2) splits every face corner; uv is per vertex."""
        weights = self.w if weights is None else weights
        if corner_uv is not None:
            flat = quads.reshape(-1)
            key = np.concatenate([flat[:, None], np.round(corner_uv.reshape(-1, 2) * 4096)], 1)
            uniq, first, inv = np.unique(key, axis=0, return_index=True, return_inverse=True)
            src, uvs, faces = flat[first], corner_uv.reshape(-1, 2)[first], inv.reshape(-1, 4)
        else:
            src, inv = np.unique(quads, return_inverse=True)
            faces, uvs = inv.reshape(-1, 4), uv[src]
        j, x = self.top4(weights[src])
        tri = np.concatenate([faces[:, [0, 1, 2]], faces[:, [0, 2, 3]]])
        self.surface(material).add(pos[src], nrm[src], uvs, tri, None if col is None else col[src], j, x)

    def rigid(self, material, part, bone, color=(1, 1, 1, 1), crease=50):
        p, n, u, t = shade(part[0], part[2], part[1], crease)
        w = np.zeros((len(p), 4)); w[:, 0] = 1
        j = np.zeros((len(p), 4), int); j[:, 0] = ORDER.index(bone)
        self.surface(material).add(p, n, u, t, np.tile(color, (len(p), 1)), j, w)

    def limb_uv(self, quads, pos):
        """Cylindrical mapping in metres around the nearest limb, unwrapped per face."""
        out = np.zeros((len(quads), 4, 2))
        centre = pos[quads].mean(1)
        arm = self.w[quads][:, :, [i for i, b in enumerate(ORDER) if "arm" in b or "hand" in b]].sum((1, 2)) > 2
        leg = (self.w[quads][:, :, [i for i, b in enumerate(ORDER) if "thigh" in b or "shin" in b or "foot" in b]].sum((1, 2)) > 2) & ~arm
        for kind in ("arm", "leg", "torso"):
            for s in ("L", "R"):
                side = (centre[:, 0] > 0) == (s == "L")
                sel = {"arm": arm & side, "leg": leg & side, "torso": ~arm & ~leg & side}[kind]
                if not sel.any():
                    continue
                a = {"arm": self.at[f"upperarm.{s}"], "leg": self.at[f"thigh.{s}"], "torso": np.array([0, self.at["chest"][1], self.at["chest"][2]])}[kind]
                b = {"arm": self.at[f"hand.{s}"], "leg": self.at[f"foot.{s}"], "torso": np.array([0, self.at["hips"][1], self.at["chest"][2]])}[kind]
                r = {"arm": 0.055, "leg": 0.08, "torso": 0.17}[kind]
                d = (b - a) / np.linalg.norm(b - a)
                x = np.cross(d, [0, 0, 1.0]); x /= np.linalg.norm(x)
                y = np.cross(d, x)
                q = pos[quads[sel]] - a
                ang = np.arctan2(q @ y, q @ x)
                ref = ang[:, :1]
                ang = ref + (ang - ref + np.pi) % (2 * np.pi) - np.pi
                out[sel, :, 0], out[sel, :, 1] = ang * r, q @ d
        return out

    def cloth(self, material, group, keep, offset, color, stretch=None, colour_fn=None):
        quads = FACES[group]
        pos = self.v.copy()
        if stretch is not None:
            pos = stretch(pos)
        n = smooth_normals(pos, quads)
        quads = quads[keep(pos[quads].mean(1), quads)]
        off = offset(pos) if callable(offset) else offset
        shell = pos + n * (np.asarray(off).reshape(-1, 1) if np.ndim(off) else off)
        col = np.tile(np.array([*color, 1.0]), (len(pos), 1))
        if colour_fn is not None:
            col[:, :3] = colour_fn(shell, col[:, :3])
        self.emit(material, shell, n, quads, col=col, corner_uv=self.limb_uv(quads, shell))
        return shell, n, quads

    def region(self, quads, *bones):
        ids = [ORDER.index(b) for b in bones]
        return self.w[quads][:, :, ids].sum(2).mean(1)

    # ---- parts

    def build(self):
        spec, at, v = self.spec, self.at, self.v
        head, chin = at["head"], self.v[np.unique(FACES["body"])]
        arms = [f"{b}.{s}" for b in ("forearm", "hand") for s in "LR"]
        body = FACES["body"]
        c = v[body].mean(1)
        neckline = at["neck"][1] - 0.035
        hands = self.region(body, "hand.L", "hand.R") > 0.35
        visible = (c[:, 1] > neckline) & (np.abs(c[:, 0]) < 0.13) | hands
        if not spec["sleeves"]:
            visible |= self.region(body, "upperarm.L", "upperarm.R", "forearm.L", "forearm.R", "hand.L", "hand.R") > 0.3
        self.emit("skin", v, self.body_n, body[visible], col=self.skin_colours(), corner_uv=self.skin_uv(body[visible]))
        self.eyes()

        hip, knee, ankle = at["hips"][1], at["shin.L"][1], at["foot.L"][1]
        self.skirt_centre = np.array([0, 0, at["hips"][2]])

        def pull(amount):
            def f(p):
                q = p.copy()
                ids = np.unique(FACES["helper-skirt"])
                t = np.clip((hip - q[ids, 1]) / 0.6, 0, 1)
                q[ids, 0] *= 1 - amount * t
                q[ids, 2] = at["hips"][2] + (q[ids, 2] - at["hips"][2]) * (1 - amount * 0.35 * t)
                return q
            return f

        def trim(lo, colour, width=0.035):
            def f(p, base):
                near = np.clip(1 - np.abs(p[:, 1] - lo - width * 0.5) / (width * 0.5), 0, 1)[:, None] > 0
                return np.where(near, colour, base)
            return f

        # Trousers, leg wraps, shoes.
        leg = lambda ce, q: (ce[:, 1] < hip + 0.06) & (ce[:, 1] > knee - 0.03) & (self.region(q, *arms) < 0.3)
        hem = knee + spec["tunic_hem"]
        self.cloth("wool", "helper-tights", leg, lambda p: np.where(p[:, 1] > hem + 0.01, -0.012, 0.012), spec["trousers"])
        self.cloth("wraps", "helper-tights", lambda ce, q: (ce[:, 1] <= knee + 0.0) & (ce[:, 1] > ankle + 0.02), 0.014, spec["wraps"])
        self.cloth("leather", "helper-tights", lambda ce, q: ce[:, 1] <= ankle + 0.05, lambda p: 0.018 + 0.01 * (p[:, 1] < 0.03), spec["shoes"])
        # Tunic, with sleeves or cut off at the shoulder.
        low = self.region
        upper = ("upperarm.L", "upperarm.R", "forearm.L", "forearm.R", "hand.L", "hand.R")
        if spec["sleeves"]:
            top = lambda ce, q: (ce[:, 1] > hip) & (ce[:, 1] < at["neck"][1] + 0.008) & (low(q, "hand.L", "hand.R") < 0.35)
        else:
            top = lambda ce, q: (ce[:, 1] > hip) & (ce[:, 1] < at["neck"][1] + 0.008) & (low(q, *upper) < 0.45)
        self.cloth("wool", "helper-tights", top, 0.013, spec["tunic"])
        self.cloth("wool", "helper-skirt", lambda ce, q: ce[:, 1] > hem, 0.016, spec["tunic"], pull(0.12), trim(hem, spec["trim"], 0.05))
        guard = lambda ce, q: (low(q, "forearm.L", "forearm.R") > 0.6) & (low(q, "hand.L", "hand.R") < 0.12)
        self.cloth("wraps", "helper-tights", guard, 0.02, spec["bracers"])
        self.belt()
        self.strap()
        self.cloak()
        self.beard()
        self.hair()

    def strap(self):
        """Baldric across the chest: the torso surface between two slanted planes."""
        at = self.at
        a, b = at["upperarm.R"] + [0.03, 0.02, 0], np.array([at["thigh.L"][0] + 0.05, at["spine"][1], 0])
        d = (b - a)[:2] / np.linalg.norm((b - a)[:2])
        n = np.array([-d[1], d[0]])
        y1, y0 = at["neck"][1] - 0.03, at["spine"][1]
        ids = np.unique(FACES["helper-tights"])
        torso = ids[(self.v[ids, 1] < y1 + 0.05) & (self.v[ids, 1] > y0 - 0.05) & (self.w[ids][:, [ORDER.index(x) for x in ("chest", "spine", "clavicle.L", "clavicle.R")]].sum(1) > 0.55)]
        for front in (1, -1):
            rows = []
            for t in np.linspace(0, 1, 18):
                mid = a[:2] + (b - a)[:2] * t
                row = []
                for w, lift in ((-0.026, 0.012), (-0.024, 0.024), (0.024, 0.024), (0.026, 0.012)):
                    q = mid + n * w
                    side = torso[self.v[torso, 2] * front > self.at["chest"][2] * front]
                    near = side[np.argsort(((self.v[side, :2] - q) ** 2).sum(1))[:5]]
                    row.append([q[0], q[1], self.v[near, 2].mean() + front * lift])
                rows.append(row if front > 0 else row[::-1])
            pos, uv, tri = grid(rows, (0.3, 3))
            self.rigid("leather", (pos, uv, tri[:, [0, 2, 1]] if self.flip(pos, tri, front) else tri), "chest", (*self.spec["belt"], 1))

    @staticmethod
    def flip(pos, tri, front):
        n = np.cross(pos[tri[:, 1]] - pos[tri[:, 0]], pos[tri[:, 2]] - pos[tri[:, 0]]).sum(0)
        return n[2] * front < 0

    def cloak(self):
        """An open cloak from the shoulders to the knee, weighted to its own bones."""
        at, spec = self.at, self.spec
        neck, sh = at["neck"], abs(at["upperarm.L"][0])
        knee = at["shin.L"][1] + spec["cloak_hem"]
        cols, rows_n = 33, 22
        ang = np.linspace(-1, 1, cols)
        y0 = neck[1] + 0.012
        rows, blend = [], []
        for t in np.linspace(0, 1, rows_n):
            # Collar -> over the shoulders -> hanging sheet.
            over = min(1.0, t / 0.16)
            drop = max(0.0, (t - 0.16) / 0.84)
            rx = 0.085 + (sh + 0.045 - 0.085) * np.sin(over * np.pi / 2) + 0.05 * drop
            rz = 0.085 + 0.085 * np.sin(over * np.pi / 2) + 0.06 * drop
            y = y0 - 0.085 * over ** 2 - (y0 - 0.085 - knee) * drop
            open_ = 2.55 - 1.0 * min(1.0, t / 0.3) - 0.12 * drop  # radians either side of the back
            a = ang * open_
            fold = 1 + (0.06 * np.sin(ang * 21) + 0.03 * np.sin(ang * 37 + 1)) * drop ** 0.6
            wave = 0.02 * np.sin(ang * 9 + 2) * drop
            rows.append(np.stack([rx * np.sin(a) * fold, np.full(cols, y) + wave, neck[2] - 0.005 - 0.03 * over - rz * np.cos(a) * fold], -1))
            blend.append(np.full(cols, y))
        outer, uv, tri = grid(rows, (6, 6))
        if self.flip(outer, tri, -1):
            tri = tri[:, [0, 2, 1]]
        inner_tri = tri[:, [0, 2, 1]]
        p1, n1, u1, t1 = shade(outer, tri, uv, 80)
        p2, n2, u2, t2 = shade(outer - np.array([0, 0, 0]), inner_tri, uv, 80)
        for p, n, u, t, k in ((p1, n1, u1, t1, 1.0), (p2 - 0.004 * n1.mean(0), n2, u2, t2, 0.55)):
            heads = [at["neck"][1] - 0.06] + [self.bones[ORDER.index(c)][2][1] - 0.02 for c in CLOAK]
            w = np.zeros((len(p), 4)); j = np.tile([ORDER.index("chest")] + [ORDER.index(c) for c in CLOAK], (len(p), 1))
            knots = [neck[1] + 0.1, heads[1] - 0.10, heads[2] - 0.10, heads[3] - 0.12]
            for i in range(4):
                up = 1.0 if i == 0 else np.clip((knots[i - 1] - p[:, 1]) / (knots[i - 1] - knots[i]), 0, 1)
                dn = 1.0 if i == 3 else np.clip((p[:, 1] - knots[i + 1]) / (knots[i] - knots[i + 1]), 0, 1)
                w[:, i] = np.minimum(up, dn)
            w /= w.sum(1)[:, None]
            edge = p[:, 1] < knee + 0.045
            col = np.tile([*(np.array(spec["cloak"]) * k), 1.0], (len(p), 1))
            col[edge, :3] = np.array(spec["trim"]) * k
            self.surface("cloak").add(p, n, u, t, col, j, w)
        # Round brooch on the right shoulder.
        self.rigid("iron", move(lathe([(0.026, 0), (0.026, 0.006), (0.018, 0.011), (0.001, 0.013)], 16, axis="z"), (-0.095, neck[1] - 0.055, neck[2] + 0.115)), "chest", (0.85, 0.66, 0.36, 1))
        if spec["mantle"]:
            keep = lambda ce, q: (ce[:, 1] > at["upperarm.L"][1] - 0.02) & (ce[:, 1] < at["neck"][1] + 0.03) & (self.region(q, "upperarm.L", "upperarm.R", "forearm.L", "forearm.R") < 0.3)
            self.fur("fur", "helper-tights", keep, 0.03, 0.05, 7, spec["mantle"], droop=0.03)

    def hair(self):
        """A close cap over the scalp and layered locks combed back from the brow."""
        eye, nose, mouth = self.face()
        spec, p, n = self.spec, self.v, self.body_n
        head = self.at["head"]
        ids = np.unique(FACES["body"])
        scalp_y = eye["L"][1] + 0.052
        mid = np.array([0, eye["L"][1] + 0.03, head[2] + 0.012])
        line = lambda q: np.where(q[:, 2] > mid[2] + 0.03, scalp_y + 0.004 - 0.25 * np.clip(np.abs(q[:, 0]) - 0.03, 0, 1), np.where(q[:, 2] > mid[2] - 0.012, eye["L"][1] + 0.012, self.at["neck"][1] + 0.055))
        quads = FACES["body"]
        c = p[quads].mean(1)
        on = (c[:, 1] > line(c)) & (np.abs(c[:, 0]) < 0.12) & (c[:, 1] > self.at["neck"][1] + 0.05)
        colour = np.array(spec["hair"])
        shell = p + n * 0.006
        self.emit("lock", shell, n, quads[on], col=np.tile([*(colour * 0.62), 1.0], (len(p), 1)), corner_uv=self.skin_uv(quads[on]))
        roots = np.unique(quads[on])
        rng = np.random.default_rng(7)
        picked = []
        for i in rng.permutation(roots):
            if all(np.linalg.norm(p[i] - p[k]) > spec["lock_gap"] for k in picked):
                picked.append(i)
        for i in picked:
            q, d = p[i] + n[i] * 0.003, n[i]
            top = np.clip((q[1] - eye["L"][1]) / 0.1, 0, 1)
            front = np.clip((q[2] - mid[2] + 0.01) / 0.07, 0, 1)
            length = spec["hair_length"] * rng.uniform(0.7, 1.15) * (0.7 + 0.5 * top + 0.35 * front)
            width = rng.uniform(0.0065, 0.0105)
            steps = 9
            # Brow hair is combed up and back, the rest falls.
            vel = d * 0.4 + np.array([0.25 * np.sign(q[0]) * (1 - front) + 5 * q[0] * front + rng.normal(0, 0.14), 0.55 * front - 0.7 * (1 - top), -1.3 * front - 0.35])
            path = [q]
            for k in range(1, steps):
                u = k / (steps - 1)
                fall = 0.16 + 0.55 * u * u if front > 0.3 else 0.45
                vel = vel / np.linalg.norm(vel) + np.array([rng.normal(0, 0.09) + 0.10 * np.sign(q[0]) * front, -fall, -0.10 * front + 0.05 * u])
                vel /= np.linalg.norm(vel)
                x = path[-1] + vel * length / (steps - 1)
                rel = (x - mid) / np.array([0.079, 0.108, 0.098]) / self.k
                l = np.linalg.norm(rel)
                lift = 1.0 + 0.07 * top * rng.uniform(0.3, 1.2)
                if l < lift:
                    x = mid + (x - mid) * lift / l
                path.append(x)
            shape = [0.6, 1.0, 1.1, 1.1, 1.0, 0.85, 0.65, 0.4, 0.05]
            part = tube(path, [width * x for x in shape], 4, (0.5, 3))
            self.rigid("lock", part, "head", (*np.clip(colour * rng.uniform(0.6, 1.2), 0, 1), 1), 120)

    def skin_uv(self, quads):
        p = self.v[quads]
        centre = np.array([0, 0, self.at["head"][2]])
        ang = np.arctan2(p[..., 0] - centre[0], p[..., 2] - centre[2])
        ang = ang[:, :1] + (ang - ang[:, :1] + np.pi) % (2 * np.pi) - np.pi
        return np.stack([ang * 0.1, p[..., 1]], -1) * 4

    def face(self):
        """Landmarks: eyes from the helper spheres, nose tip as the foremost point of the head."""
        eye = {s: self.v[np.unique(FACES[f"helper-{s.lower()}-eye"])].mean(0) for s in "LR"}
        ids = np.unique(FACES["body"])
        near = ids[(np.abs(self.v[ids, 0]) < 0.02) & (np.abs(self.v[ids, 1] - eye["L"][1] + 0.045) < 0.03)]
        nose = self.v[near[np.argmax(self.v[near, 2])]]
        teeth = self.v[np.unique(FACES["helper-upper-teeth"])]
        mouth = np.array([0, teeth[:, 1].min(), nose[2] - 0.012])
        return eye, nose, mouth

    def skin_colours(self):
        eye, nose, mouth = self.face()
        p, base = self.v, np.array(self.spec["skin"])
        col = np.tile(base, (len(p), 1))

        def blend(centre, radius, colour, amount):
            nonlocal col
            d = np.linalg.norm((p - centre) / radius, axis=1)
            t = (amount * np.exp(-d * d * 1.6))[:, None]
            col = col * (1 - t) + np.array(colour) * t

        blend(mouth, (0.03, 0.011, 0.03), (0.50, 0.22, 0.18), 0.85)
        blend(nose, (0.022, 0.022, 0.03), base * [1.05, 0.78, 0.72], 0.6)
        for s in (-1, 1):
            blend(nose + [0.045 * s, -0.005, -0.03], (0.03, 0.028, 0.04), base * [1.05, 0.78, 0.72], 0.6)
            e = eye["L" if s > 0 else "R"]
            blend(e + [0, 0, 0.012], (0.024, 0.017, 0.02), base * [0.62, 0.5, 0.48], 0.75)
            blend(e + [0, 0.024, 0.012], (0.03, 0.007, 0.03), np.array(self.spec["hair"]) * 0.8, 0.95)
        lower = np.clip((mouth[1] + 0.02 - p[:, 1]) / 0.05, 0, 1) * (p[:, 1] > self.at["neck"][1] + 0.02) * (p[:, 2] > self.at["head"][2])
        stubble = 0.42 if self.spec["beard"] < 0.01 else 0.7
        col = col * (1 - stubble * lower[:, None]) + np.array(self.spec["hair"]) * 0.75 * stubble * lower[:, None]
        hand = self.w[:, [ORDER.index("hand.L"), ORDER.index("hand.R")]].sum(1) > 0.5
        col[hand] *= [0.95, 0.86, 0.82]
        return np.concatenate([np.clip(col, 0, 1), np.ones((len(p), 1))], 1)

    def eyes(self):
        for s in "lr":
            ids = np.unique(FACES[f"helper-{s}-eye"])
            c = (self.v[ids].max(0) + self.v[ids].min(0)) / 2
            r = (self.v[ids, 0].max() - self.v[ids, 0].min()) / 2 * 0.98
            rows = []
            for polar in np.linspace(0.001, np.pi * 0.62, 12):
                a = np.linspace(0, 2 * np.pi, 20, endpoint=False)
                rows.append(c + r * np.stack([np.sin(polar) * np.cos(a), np.sin(polar) * np.sin(a), np.full(20, np.cos(polar))], -1))
            p, uv, t = grid(rows, close=True)
            q = (p - c) / r
            uv = 0.5 + q[:, :2] * 0.5
            self.rigid("eye", (p, uv, t[:, [0, 2, 1]]), "head", crease=180)

    def belt(self):
        y0 = self.at["spine"][1] - 0.01
        tights = np.unique(FACES["helper-tights"])
        ring = tights[(np.abs(self.v[tights, 1] - y0) < 0.05) & (self.w[tights][:, [ORDER.index("spine"), ORDER.index("hips"), ORDER.index("chest")]].sum(1) > 0.8)]
        rx, z0, z1 = np.abs(self.v[ring, 0]).max(), self.v[ring, 2].min(), self.v[ring, 2].max()
        cz, rz = (z0 + z1) / 2, (z1 - z0) / 2
        a = np.linspace(0, 2 * np.pi, 48, endpoint=False)
        ringed = lambda e, y: np.stack([(rx + e) * np.sin(a), np.full(48, y), cz + (rz + e) * np.cos(a)], -1)
        part = grid([ringed(0.02, y0 - 0.026), ringed(0.041, y0 - 0.024), ringed(0.041, y0 + 0.024), ringed(0.02, y0 + 0.026)], (8, 0.5), close=True)
        self.rigid("leather", part, "spine", (*self.spec["belt"], 1))
        front = cz + rz + 0.045
        self.rigid("iron", move(box((0.06, 0.056, 0.01)), (0, y0, front)), "spine", (0.8, 0.66, 0.4, 1))
        self.rigid("leather", move(box((0.026, 0.2, 0.008)), (0.035, y0 - 0.11, front - 0.006)), "hips", (*self.spec["belt"], 1))
        # Seax sheathed across the front.
        sheath = move(box((0.27, 0.036, 0.018)), (0.02, y0 - 0.055, front + 0.004), rot=rotation((0, 0, 1), -8))
        self.rigid("leather", sheath, "hips", (0.3, 0.17, 0.09, 1))
        self.rigid("wood", move(tube([(-0.21, 0, 0), (-0.12, 0, 0)], 0.012), (0.02, y0 - 0.055, front + 0.004), rot=rotation((0, 0, 1), -8)), "hips", (0.75, 0.62, 0.45, 1))

    def fur(self, material, group, keep, base, length, layers, colour, droop=0.0, mask=None, normals=None, uv_scale=1.0):
        quads = FACES[group]
        n = smooth_normals(self.v, quads) if normals is None else normals
        quads = quads[keep(self.v[quads].mean(1), quads)]
        uv = self.limb_uv(quads, self.v) if group != "body" else self.skin_uv(quads) / 4
        m = np.ones(len(self.v)) if mask is None else mask
        for i in range(layers):
            t = i / (layers - 1)
            p = self.v + n * (base + length * t)[..., None] if np.ndim(base) else self.v + n * (base + length * t * m[:, None])
            p = p + np.array([0, -1, 0]) * (droop * t * t * m)[:, None]
            col = np.zeros((len(self.v), 4))
            col[:, :3] = np.array(colour) * (0.5 + 0.5 * t)
            col[:, 3] = np.clip(1 - t * 0.9, 0.05, 1) * (m > 0.02)
            self.emit(material, p, n, quads, col=col, corner_uv=uv * uv_scale)

    def beard(self):
        eye, nose, mouth = self.face()
        p = self.v
        jaw = self.at["neck"][1] + 0.035
        ear = self.at["head"][2] + 0.012
        t = lambda x, a, b: np.clip((x - a) / (b - a), 0, 1)
        m = t(p[:, 1], jaw, jaw + 0.03) * t(-p[:, 1], -(nose[1] - 0.012), -(nose[1] - 0.026)) * t(p[:, 2], ear, ear + 0.03)
        cheek = np.abs(p[:, 0]) * 0.55 + (nose[1] - 0.05)  # beard line rises toward the ears
        side = np.abs(p[:, 0]) > 0.032
        m *= np.where(side, t(-p[:, 1], -cheek - 0.02, -cheek + 0.004), 1)
        lips = np.linalg.norm((p - mouth) / (0.027, 0.0095, 0.05), axis=1)
        m *= t(lips, 0.9, 1.35)
        long = self.spec["beard"]
        chin = np.exp(-(((p[:, 0]) / 0.045) ** 2)) * t(-p[:, 1], -mouth[1] - 0.005, -mouth[1] + 0.03)
        m = m * (0.4 + 0.6 * chin)
        keep = lambda ce, q: (m[q].mean(1) > 0.05) & (np.abs(ce[:, 0]) < 0.12)
        if long > 0.01:
            ids = np.unique(FACES["body"][keep(p[FACES["body"]].mean(1), FACES["body"])])
            rng, picked = np.random.default_rng(3), []
            for i in rng.permutation(ids):
                if m[i] > 0.12 and all(np.linalg.norm(p[i] - p[k]) > 0.0062 for k in picked):
                    picked.append(i)
            for i in picked:
                size = long * (0.45 + 1.3 * m[i]) * rng.uniform(0.75, 1.2)
                path, vel = [p[i]], self.body_n[i] * 0.6 + np.array([rng.normal(0, 0.15), -0.7, 0])
                for k in range(5):
                    vel = vel / np.linalg.norm(vel) + np.array([-0.25 * np.sign(p[i][0]) * min(1, abs(p[i][0]) * 30), -0.35, 0.06])
                    path.append(path[-1] + vel / np.linalg.norm(vel) * size / 5)
                self.rigid("lock", tube(path, [0.0032, 0.0048, 0.0046, 0.0038, 0.0024, 0.0003], 4), "head", (*np.clip(np.array(self.spec["hair"]) * rng.uniform(0.6, 1.15), 0, 1), 1), 120)
        if self.spec["braids"]:
            tip = self.at["neck"][1] + 0.02
            for s in (-1, 1):
                pts, rad = [], []
                for i in range(40):
                    u = i / 39
                    pts.append([s * (0.03 - 0.008 * u) + 0.006 * np.sin(u * 40), mouth[1] - 0.055 - 0.17 * u, nose[2] - 0.03 + 0.03 * np.sin(u * 2) + 0.004 * np.cos(u * 40)])
                    rad.append(0.0125 * (1 - 0.45 * u) * (0.75 + 0.35 * abs(np.sin(u * 20))))
                self.rigid("lock", tube(pts, rad, 8, (1, 6)), "head", (*self.spec["hair"], 1), 80)
                self.rigid("iron", move(lathe([(0.0085, 0), (0.0105, 0.002), (0.0105, 0.016), (0.0085, 0.018)], 12), pts[33]), "head", (0.85, 0.68, 0.38, 1))


def gear():
    """Weapons sit with the main grip at the origin and point along +Y; the cutting edge faces +Z."""
    nodes = []

    def node(name, parts):
        by = {}
        for material, part, colour, crease in parts:
            p, n, u, t = shade(part[0], part[2], part[1], crease)
            by.setdefault(material, Surface(material)).add(p, n, u, t, np.tile((*colour, 1), (len(p), 1)))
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
OLD = "macrodetails/universal-male-old-"
SPECS = {
    "eirik": dict(height=1.80, targets={"macrodetails/caucasian-male-young": 1.0, MALE + "maxmuscle-averageweight": 0.45, MALE + "averagemuscle-averageweight": 0.55},
                  skin=(0.84, 0.64, 0.54), hair=(0.60, 0.42, 0.23), tunic=(0.25, 0.33, 0.38), trim=(0.62, 0.50, 0.30), trousers=(0.33, 0.29, 0.24), wraps=(0.50, 0.45, 0.36),
                  shoes=(0.27, 0.17, 0.10), bracers=(0.46, 0.38, 0.28), belt=(0.32, 0.18, 0.10), tunic_hem=0.17, beard=0.006, braids=False, sleeves=True,
                  cloak=(0.36, 0.30, 0.24), cloak_hem=0.04, mantle=None, hair_length=0.13, lock_gap=0.0092),
    "torvald": dict(height=1.90, targets={"macrodetails/caucasian-male-young": 0.75, "macrodetails/caucasian-male-old": 0.25, MALE + "maxmuscle-maxweight": 0.12, MALE + "maxmuscle-averageweight": 0.88},
                    skin=(0.78, 0.56, 0.46), hair=(0.46, 0.20, 0.09), tunic=(0.42, 0.14, 0.10), trim=(0.24, 0.19, 0.14), trousers=(0.22, 0.20, 0.19), wraps=(0.38, 0.32, 0.25),
                    shoes=(0.20, 0.12, 0.08), bracers=(0.30, 0.20, 0.13), belt=(0.22, 0.13, 0.08), tunic_hem=0.12, beard=0.05, braids=True, sleeves=False,
                    cloak=(0.22, 0.20, 0.19), cloak_hem=0.10, mantle=(0.80, 0.66, 0.52), hair_length=0.20, lock_gap=0.0098),
}

meta = {}
for name, spec in SPECS.items():
    f = Fighter(spec)
    f.build()
    write_glb(f"{OUT}/{name}.glb", [("body", list(f.surfaces.values()))], f.bones)
    meta[name] = {"bones": {n: np.round(p, 5).tolist() for n, _, p in f.bones},
                  "grip": {s: {k: np.round(x, 5).tolist() for k, x in g.items()} for s, g in f.grip.items()}}
    print(name, sum(s.count for s in f.surfaces.values()), "verts", {k: sum(len(i) for i in s.idx) // 3 for k, s in f.surfaces.items()})
gear()
json.dump(meta, open(f"{OUT}/fighters.json", "w"), indent=1)
