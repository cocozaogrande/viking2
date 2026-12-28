"""Hard-surface builders. Each returns (pos, nrm, uv, tri) with flat or smoothed normals."""
import numpy as np


def shade(pos, tri, uv, crease=50):
    """Splits vertices where faces meet at more than `crease` degrees."""
    pos, uv, tri = np.asarray(pos, float), np.asarray(uv, float), np.asarray(tri, int)
    fn = np.cross(pos[tri[:, 1]] - pos[tri[:, 0]], pos[tri[:, 2]] - pos[tri[:, 0]])
    ln = np.linalg.norm(fn, axis=1)
    tri, fn, ln = tri[ln > 1e-12], fn[ln > 1e-12], ln[ln > 1e-12]
    unit = fn / ln[:, None]
    _, weld = np.unique(np.round(pos, 5), axis=0, return_inverse=True)
    weld = weld.reshape(-1)
    around = {}
    for f, t in enumerate(tri):
        for v in t:
            around.setdefault(weld[v], []).append(f)
    lim = np.cos(np.radians(crease))
    P, N, U = [], [], []
    for f, t in enumerate(tri):
        for v in t:
            fs = np.array(around[weld[v]])
            n = fn[fs][unit[fs] @ unit[f] > lim].sum(0)
            P.append(pos[v]); N.append(n / (np.linalg.norm(n) + 1e-12)); U.append(uv[v])
    return np.array(P), np.array(N), np.array(U), np.arange(len(P)).reshape(-1, 3)


def grid(rows, uv_scale=(1, 1), close=False, caps=False):
    """rows: list of rings with equal point counts, joined into a surface."""
    rows = np.asarray(rows, float)
    r, c, _ = rows.shape
    if close:
        rows = np.concatenate([rows, rows[:, :1]], 1)
        c += 1
    pos = rows.reshape(-1, 3)
    uv = np.stack(np.meshgrid(np.linspace(0, uv_scale[0], c), np.linspace(0, uv_scale[1], r)), -1).reshape(-1, 2)
    tri = []
    for i in range(r - 1):
        for j in range(c - 1):
            a, b, d, e = i * c + j, i * c + j + 1, (i + 1) * c + j, (i + 1) * c + j + 1
            tri += [(a, b, d), (b, e, d)]
    if caps:
        for i, flip in ((0, True), (r - 1, False)):
            k = len(pos)
            pos = np.concatenate([pos, rows[i].mean(0)[None]])
            uv = np.concatenate([uv, [[0.5, 0.5]]])
            for j in range(c - 1):
                t = (i * c + j, i * c + j + 1, k)
                tri.append((t[1], t[0], t[2]) if flip else t)
    return pos, uv, np.array(tri)


def lathe(profile, sides=32, uv_scale=(1, 1), axis="y"):
    """profile: [(radius, height)] from bottom to top, outside facing out."""
    a = np.linspace(0, 2 * np.pi, sides, endpoint=False)
    rows = [np.stack([r * np.sin(a), np.full(sides, h), r * np.cos(a)], -1) for r, h in profile]
    pos, uv, tri = grid(rows, uv_scale, close=True)
    if axis == "z":
        pos = np.stack([pos[:, 0], -pos[:, 2], pos[:, 1]], -1)
    return pos, uv, tri


def tube(path, radius, sides=10, uv_scale=(1, 1)):
    path = np.asarray(path, float)
    radius = np.broadcast_to(np.asarray(radius, float), (len(path),))
    t = np.gradient(path, axis=0)
    t /= np.linalg.norm(t, axis=1)[:, None] + 1e-9
    ref = np.array([0, 0, 1.0]) if abs(t[0][2]) < 0.9 else np.array([1.0, 0, 0])
    rows, x = [], np.cross(ref, t[0])
    for p, d, r in zip(path, t, radius):
        x = x - d * (x @ d)  # carry the frame along, so it never flips
        x /= np.linalg.norm(x)
        y = np.cross(d, x)
        a = np.linspace(0, 2 * np.pi, sides, endpoint=False)
        rows.append(p + r * (np.cos(a)[:, None] * x + np.sin(a)[:, None] * y))
    return grid(rows, uv_scale, close=True, caps=True)


def box(size, center=(0, 0, 0), uv_scale=1.0):
    s, c = np.asarray(size, float) / 2, np.asarray(center, float)
    pos, uv, tri = [], [], []
    for ax in range(3):
        for sg in (-1, 1):
            u, v = (ax + 1) % 3, (ax + 2) % 3
            k = len(pos)
            for a, b in ((-1, -1), (1, -1), (1, 1), (-1, 1)):
                p = np.zeros(3)
                p[ax], p[u], p[v] = sg * s[ax], a * s[u], b * s[v]
                pos.append(p + c)
                uv.append([(a + 1) * s[u] * uv_scale, (b + 1) * s[v] * uv_scale])
            tri += [(k, k + 1, k + 2), (k, k + 2, k + 3)] if sg > 0 else [(k, k + 2, k + 1), (k, k + 3, k + 2)]
    return np.array(pos), np.array(uv), np.array(tri)


def merge(*parts):
    pos, uv, tri, n = [], [], [], 0
    for p, u, t in parts:
        pos.append(p); uv.append(u); tri.append(np.asarray(t) + n)
        n += len(p)
    return np.concatenate(pos), np.concatenate(uv), np.concatenate(tri)


def move(part, offset=(0, 0, 0), scale=(1, 1, 1), rot=None):
    p, u, t = part
    p = p * np.asarray(scale, float)
    if rot is not None:
        p = p @ np.asarray(rot, float).T
    return p + np.asarray(offset, float), u, t


def rotation(axis, deg):
    x, y, z = np.asarray(axis, float) / np.linalg.norm(axis)
    c, s = np.cos(np.radians(deg)), np.sin(np.radians(deg))
    C = 1 - c
    return np.array([[c + x * x * C, x * y * C - z * s, x * z * C + y * s],
                     [y * x * C + z * s, c + y * y * C, y * z * C - x * s],
                     [z * x * C - y * s, z * y * C + x * s, c + z * z * C]])
