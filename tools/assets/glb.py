"""Minimal GLB writer: skinned or static meshes, one primitive per material."""
import json
import struct

import numpy as np


class Surface:
    def __init__(self, material):
        self.material = material
        self.pos, self.nrm, self.uv, self.col, self.joints, self.weights, self.idx = [], [], [], [], [], [], []
        self.targets, self.mor = [], []  # morph target names, and per vertex offsets shaped (n, targets, 3)
        self.count = 0

    def add(self, pos, nrm, uv, idx, col=None, joints=None, weights=None, morph=None):
        pos = np.asarray(pos, np.float32)
        n = len(pos)
        self.pos.append(pos)
        self.nrm.append(np.asarray(nrm, np.float32))
        self.uv.append(np.asarray(uv, np.float32))
        self.col.append(np.ones((n, 4), np.float32) if col is None else np.asarray(col, np.float32))
        self.joints.append(np.zeros((n, 4), np.uint8) if joints is None else np.asarray(joints, np.uint8))
        if weights is None:
            weights = np.tile(np.array([1, 0, 0, 0], np.float32), (n, 1))
        self.weights.append(np.asarray(weights, np.float32))
        self.idx.append(np.asarray(idx, np.uint32).reshape(-1) + self.count)
        if self.targets:
            self.mor.append(np.asarray([(morph or {}).get(t, np.zeros((n, 3))) for t in self.targets], np.float32).transpose(1, 0, 2))
        self.count += n


def write_glb(path, nodes, bones=None):
    """nodes: [(name, [Surface])]. bones: [(name, parent index, world position)] with identity rotations."""
    blob, views, accessors, materials, names = bytearray(), [], [], [], {}

    def accessor(a, ctype, kind, target=None, bounds=False):
        while len(blob) % 4:
            blob.append(0)
        views.append({"buffer": 0, "byteOffset": len(blob), "byteLength": a.nbytes, **({"target": target} if target else {})})
        blob.extend(a.tobytes())
        acc = {"bufferView": len(views) - 1, "componentType": ctype, "count": len(a), "type": kind}
        if bounds:
            acc["min"], acc["max"] = a.min(0).tolist(), a.max(0).tolist()
        accessors.append(acc)
        return len(accessors) - 1

    def material(name):
        if name not in names:
            names[name] = len(materials)
            materials.append({"name": name, "pbrMetallicRoughness": {"metallicFactor": 0, "roughnessFactor": 0.8}})
        return names[name]

    doc = {"asset": {"version": "2.0", "generator": "skjaldborg build_fighters"}, "scene": 0, "nodes": [], "meshes": []}
    roots = []
    if bones:
        for i, (name, parent, p) in enumerate(bones):
            base = np.zeros(3) if parent < 0 else np.array(bones[parent][2])
            kids = [k for k, b in enumerate(bones) if b[1] == i]
            doc["nodes"].append({"name": name, "translation": (np.array(p) - base).tolist(), **({"children": kids} if kids else {})})
        roots.append(0)
        inv = np.tile(np.eye(4, dtype=np.float32), (len(bones), 1, 1))
        for i, b in enumerate(bones):
            inv[i, 3, :3] = -np.array(b[2])
        ibm = accessor(inv.reshape(len(bones), 16), 5126, "MAT4")
        doc["skins"] = [{"joints": list(range(len(bones))), "inverseBindMatrices": ibm, "skeleton": 0}]
    for name, surfaces in nodes:
        prims, targets = [], []
        for s in surfaces:
            if not s.count:
                continue
            attrs = {
                "POSITION": accessor(np.concatenate(s.pos), 5126, "VEC3", 34962, True),
                "NORMAL": accessor(np.concatenate(s.nrm), 5126, "VEC3", 34962),
                "TEXCOORD_0": accessor(np.concatenate(s.uv), 5126, "VEC2", 34962),
                "COLOR_0": accessor(np.concatenate(s.col), 5126, "VEC4", 34962),
            }
            if bones:
                attrs["JOINTS_0"] = accessor(np.concatenate(s.joints), 5121, "VEC4", 34962)
                attrs["WEIGHTS_0"] = accessor(np.concatenate(s.weights), 5126, "VEC4", 34962)
            prim = {"attributes": attrs, "indices": accessor(np.concatenate(s.idx), 5125, "SCALAR", 34963), "material": material(s.material)}
            if s.targets:
                targets, mor = s.targets, np.concatenate(s.mor)
                prim["targets"] = [{"POSITION": accessor(np.ascontiguousarray(mor[:, k]), 5126, "VEC3", 34962, True)} for k in range(len(targets))]
            prims.append(prim)
        doc["meshes"].append({"name": name, "primitives": prims, **({"weights": [0.0] * len(targets), "extras": {"targetNames": targets}} if targets else {})})
        node = {"name": name, "mesh": len(doc["meshes"]) - 1}
        if bones:
            node["skin"] = 0
        roots.append(len(doc["nodes"]))
        doc["nodes"].append(node)
    doc["scenes"] = [{"nodes": roots}]
    doc["materials"], doc["accessors"], doc["bufferViews"] = materials, accessors, views
    doc["buffers"] = [{"byteLength": len(blob)}]
    text = json.dumps(doc, separators=(",", ":")).encode()
    text += b" " * (-len(text) % 4)
    blob.extend(b"\0" * (-len(blob) % 4))
    with open(path, "wb") as f:
        f.write(struct.pack("<III", 0x46546C67, 2, 12 + 8 + len(text) + 8 + len(blob)))
        f.write(struct.pack("<II", len(text), 0x4E4F534A) + text)
        f.write(struct.pack("<II", len(blob), 0x004E4942) + blob)
