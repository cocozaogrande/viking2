"""Packs the pictures of scenes/bake.gd into game textures. usage: pack_bake.py <picture dir> <tex dir> <arena>

The cube faces become a backdrop of two halves, 4096 x 1024 each. Rows run from 90 degrees up to 8 degrees below the horizon and
are packed toward the horizon; the sky shader undoes the same formula."""
import sys

import numpy as np
from PIL import Image

src, out, arena = sys.argv[1:4]
face = {k: np.asarray(Image.open(f"{src}/{k}.png").convert("RGB")).astype(np.float32) for k in ("px", "nx", "pz", "nz", "py", "ny")}
N = face["px"].shape[0]
# direction, up, as given to look_at; right is direction x up
AXES = {"px": ((1, 0, 0), (0, 1, 0)), "nx": ((-1, 0, 0), (0, 1, 0)), "pz": ((0, 0, 1), (0, 1, 0)), "nz": ((0, 0, -1), (0, 1, 0)),
        "py": ((0, 1, 0), (0, 0, 1)), "ny": ((0, -1, 0), (0, 0, -1))}
W, H = 4096, 1024
row = (np.arange(H) + 0.5) / H
up = np.radians((1 - row) ** (1 / 0.7) * 98 - 8)[:, None]
for half in range(2):
    turn = (((np.arange(W) + 0.5) - 4) / 4088 + half) / 2
    a = ((turn - 0.5) * 2 * np.pi)[None, :]
    d = np.stack(np.broadcast_arrays(np.sin(a) * np.cos(up), np.sin(up), np.cos(a) * np.cos(up)), -1)
    img = np.zeros((H, W, 3), np.float32)
    best = np.argmax(np.stack([d @ np.array(AXES[k][0], float) for k in AXES]), 0)
    for i, k in enumerate(AXES):
        m = best == i
        if not m.any():
            continue
        f, u = (np.array(x, float) for x in AXES[k])
        q = d[m]
        z = q @ f
        x = np.clip((q @ np.cross(f, u) / z * 0.5 + 0.5) * N - 0.5, 0, N - 1.001)
        y = np.clip((0.5 - q @ u / z * 0.5) * N - 0.5, 0, N - 1.001)
        x0, y0 = x.astype(int), y.astype(int)
        fx, fy = (x - x0)[:, None], (y - y0)[:, None]
        p = face[k]
        img[m] = (p[y0, x0] * (1 - fx) + p[y0, x0 + 1] * fx) * (1 - fy) + (p[y0 + 1, x0] * (1 - fx) + p[y0 + 1, x0 + 1] * fx) * fy
    Image.fromarray(np.clip(img + 0.5, 0, 255).astype(np.uint8)).save(f"{out}/{arena}_backdrop_{half}.png")
for k in ("near", "wide"):
    Image.open(f"{src}/{k}.png").convert("RGB").resize((2048, 2048), Image.BOX).save(f"{out}/{arena}_field_{k}.png")
