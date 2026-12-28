"""Shapes the land around the arena: ridges carved by simulated rain, with a baked normal and shade map.

usage: build_landscape.py <assets dir>
Writes landscape.bin (512 x 512 heights, uint16, 0 = -8 m, 65535 = 232 m, covering 880 m) and tex/land_n.png
(red and green: slope along x and z, blue: open sky seen from the ground).
"""
import sys

import numpy as np
from PIL import Image

OUT = sys.argv[1]
N, SPAN, LOW, HIGH = 512, 880.0, -8.0, 232.0
SUN = np.array([0.80, -0.54]) / 0.965
rng = np.random.default_rng(1013)


def smooth(a, b, x):
    t = np.clip((x - a) / (b - a), 0, 1)
    return t * t * (3 - 2 * t)


def value_noise(x, z, seed):
    r = np.random.default_rng(seed).random((256, 256))
    xi, zi = np.floor(x).astype(int), np.floor(z).astype(int)
    fx, fz = x - xi, z - zi
    fx, fz = fx ** 3 * (fx * (fx * 6 - 15) + 10), fz ** 3 * (fz * (fz * 6 - 15) + 10)
    g = lambda a, b: r[(zi + b) % 256, (xi + a) % 256]
    return ((g(0, 0) * (1 - fx) + g(1, 0) * fx) * (1 - fz) + (g(0, 1) * (1 - fx) + g(1, 1) * fx) * fz) * 2 - 1


def fbm(x, z, seed, octaves=6, ridged=False, gain=0.5):
    out, amp, total, weight = 0, 1.0, 0, 1.0
    for o in range(octaves):
        c, s = np.cos(o * 0.9), np.sin(o * 0.9)
        n = value_noise((x * c - z * s) * 2 ** o + 17 * o, (x * s + z * c) * 2 ** o + 31 * o, seed + o)
        if ridged:
            n = (1 - np.abs(n)) ** 2 * weight
            weight = np.clip(n * 1.6, 0, 1)
        out, total, amp = out + n * amp, total + amp, amp * gain
    return out / total


def sample(h, x, z):
    x, z = np.clip(x, 0, N - 1.001), np.clip(z, 0, N - 1.001)
    i, j = x.astype(int), z.astype(int)
    fx, fz = x - i, z - j
    a, b, c, d = h[j, i], h[j, i + 1], h[j + 1, i], h[j + 1, i + 1]
    return a * (1 - fx) * (1 - fz) + b * fx * (1 - fz) + c * (1 - fx) * fz + d * fx * fz, (b - a) * (1 - fz) + (d - c) * fz, (c - a) * (1 - fx) + (d - b) * fx


axis = (np.arange(N) / (N - 1) - 0.5) * SPAN
X, Z = np.meshgrid(axis, axis)
R = np.hypot(X, Z)
wx, wz = fbm(X / 130, Z / 130, 1, 4) * 38, fbm(X / 130, Z / 130, 40, 4) * 38
ridges = fbm((X + wx) / 175 + 9, (Z + wz) / 175, 80, 7, ridged=True, gain=0.48)
hills = fbm((X + wx * 0.4) / 60, (Z + wz * 0.4) / 60, 120, 5)
massif = 0.55 + 0.75 * smooth(-0.35, 0.45, fbm(X / 260 + 3, Z / 260, 160, 3))
rise = smooth(75, 330, R)
H = (hills * 4.5 + 1.8) * smooth(20, 62, R) + rise ** 1.35 * massif * (22 + 235 * ridges ** 1.25)

# Rain: drops run downhill, pick up soil where they are fast and lay it down where they slow.
cell = SPAN / (N - 1)
g = H / cell
wild = smooth(48, 110, R)
for batch in range(26):
    n = 9000
    x, z = rng.uniform(1, N - 2, n), rng.uniform(1, N - 2, n)
    dx = dz = np.zeros(n)
    speed, water, load = np.ones(n), np.ones(n), np.zeros(n)
    for step in range(46):
        h0, gx, gz = sample(g, x, z)
        dx, dz = dx * 0.35 - gx * 0.65, dz * 0.35 - gz * 0.65
        l = np.hypot(dx, dz) + 1e-9
        dx, dz = dx / l, dz / l
        nx, nz = np.clip(x + dx, 1, N - 2), np.clip(z + dz, 1, N - 2)
        drop = sample(g, nx, nz)[0] - h0
        room = np.maximum(-drop, 0.01) * speed * water * 3.0
        lay = np.where(drop > 0, np.minimum(drop, load), np.where(load > room, (load - room) * 0.3, -np.minimum((room - load) * 0.28, np.maximum(-drop, 0))))
        i, j = x.astype(int), z.astype(int)
        fx, fz = x - i, z - j
        amount = lay * wild[j, i]
        change = np.zeros_like(g)
        for a, b, w in ((0, 0, (1 - fx) * (1 - fz)), (1, 0, fx * (1 - fz)), (0, 1, (1 - fx) * fz), (1, 1, fx * fz)):
            np.add.at(change, (j + b, i + a), amount * w)
        g = g + np.clip(change, -0.16, 0.16)
        load = load - lay
        speed = np.sqrt(np.maximum(speed ** 2 - drop * 0.6, 0.01)).clip(0, 4)
        water = water * 0.97
        x, z = nx, nz
    # Loose rock slides until it rests at its angle.
    for _ in range(3):
        for ax in (0, 1):
            for way in (1, -1):
                d = g - np.roll(g, way, ax)
                move = np.maximum(d - 1.25, 0) * 0.22 * wild
                g = g - move + np.roll(move, -way, ax)
H = g * cell

toward = X * SUN[0] + Z * SUN[1]
across = np.abs(X * SUN[1] - Z * SUN[0])
bank = 12 * fbm(X / 40, Z / 40, 200, 4)
shore = smooth(30, 48, toward + bank * 0.5) * (1 - smooth(52, 128, across - toward * 0.22 + bank))
H = H * (1 - shore) - 5.0 * shore
H *= smooth(17, 24, R)
np.clip((H - LOW) / (HIGH - LOW) * 65535 + 0.5, 0, 65535).astype("<u2").tofile(f"{OUT}/landscape.bin")

# Finer relief than the mesh can hold goes into the normal map.
M = 1024
fine = np.linspace(0, N - 1, M)
FX, FZ = np.meshgrid(fine, fine)
big = sample(H, FX, FZ)[0]
wxz = (np.linspace(0, 1, M) - 0.5) * SPAN
GX, GZ = np.meshgrid(wxz, wxz)
far = smooth(40, 120, np.hypot(GX, GZ))
steep = smooth(0.35, 1.1, np.hypot(*np.gradient(big, SPAN / M)))
big = big + far * (fbm(GX / 16, GZ / 16, 300, 5, ridged=True) - 0.4) * (1.5 + 6.5 * steep)
gz, gx = np.gradient(big, SPAN / M)


def blur(a, r):
    k = np.exp(-np.linspace(-2, 2, 2 * r + 1) ** 2); k /= k.sum()
    a = np.apply_along_axis(lambda v: np.convolve(np.pad(v, r, "edge"), k, "valid"), 0, a)
    return np.apply_along_axis(lambda v: np.convolve(np.pad(v, r, "edge"), k, "valid"), 1, a)


shade = 1.0
for r, k in ((3, 0.10), (10, 0.035), (28, 0.013)):
    shade = shade - np.clip((blur(big, r) - big) * k, -0.12, 0.38)
length = np.sqrt(gx ** 2 + gz ** 2 + 1)
img = np.stack([-gx / length * 0.5 + 0.5, -gz / length * 0.5 + 0.5, np.clip(shade, 0, 1)], -1)
Image.fromarray((np.clip(img, 0, 1) * 255 + 0.5).astype(np.uint8)).save(f"{OUT}/tex/land_n.png", optimize=True)
print("highest %.0f m" % H.max())
