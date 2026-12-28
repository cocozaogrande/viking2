"""Draws every texture procedurally, so all of them are our own work.

usage: build_textures.py <output dir>
"""
import os
import sys

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

OUT = sys.argv[1]
os.makedirs(OUT, exist_ok=True)
rng = np.random.default_rng(793)


def noise(n, power=2.0, low=1, high=None, stretch=(1, 1)):
    """Seamless fractal noise in 0..1 from a shaped random spectrum."""
    fy, fx = np.meshgrid(np.fft.fftfreq(n) * n * stretch[1], np.fft.fftfreq(n) * n * stretch[0], indexing="ij")
    f = np.hypot(fx, fy)
    amp = np.where(f >= low, 1 / np.maximum(f, 1) ** (power / 2), 0)
    if high:
        amp = np.where(f <= high, amp, 0)
    img = np.fft.ifft2(np.fft.fft2(rng.standard_normal((n, n))) * amp).real
    lo, hi = np.percentile(img, [0.5, 99.5])
    return np.clip((img - lo) / (hi - lo), 0, 1)


def normal(h, strength):
    dx = (np.roll(h, -1, 1) - np.roll(h, 1, 1)) * strength
    dy = (np.roll(h, -1, 0) - np.roll(h, 1, 0)) * strength
    n = np.stack([-dx, dy, np.ones_like(h)], -1)
    return n / np.linalg.norm(n, axis=-1, keepdims=True) * 0.5 + 0.5


def mix(a, b, t):
    return np.asarray(a) * (1 - t[..., None]) + np.asarray(b) * t[..., None]


def step(x, a, b):
    t = np.clip((x - a) / (b - a), 0, 1)
    return t * t * (3 - 2 * t)


def save(name, img):
    img = np.asarray(img)
    Image.fromarray((np.clip(img, 0, 1) * 255 + 0.5).astype(np.uint8)).save(f"{OUT}/{name}.png", optimize=True)


def coords(n):
    v, u = np.meshgrid((np.arange(n) + 0.5) / n, (np.arange(n) + 0.5) / n, indexing="ij")
    return u, v


def mail(n=512, cells=8):
    u, v = coords(n)
    h, shade = np.zeros((n, n)), np.zeros((n, n))
    for row in range(-1, cells * 2 + 1):
        for lean in (0,):
            y = (row + 0.5) / (cells * 2)
            x = u * cells - (row % 2) * 0.5
            dx = (x - np.round(x)) / cells
            dy = v - y
            dy -= np.round(dy)
            r = np.hypot(dx, dy * 1.05)
            ring = 0.43 / cells
            wire = 0.105 / cells
            prof = np.clip(1 - ((r - ring) / wire) ** 2, 0, 1) ** 0.5
            # Each ring passes over its lower neighbours and under the upper ones.
            level = prof * (0.6 + 0.4 * np.clip(dy * cells * 2 * (1 if row % 2 else -1) + 0.5, 0, 1))
            h = np.maximum(h, level)
    shade = 0.10 + 0.9 * h ** 0.8
    tint = 0.85 + 0.3 * noise(n, 2.2, 2)
    rust = step(noise(n, 2.4, 2), 0.68, 0.95) * 0.35
    a = shade[..., None] * tint[..., None] * np.array([0.60, 0.61, 0.64])
    save("mail_a", mix(a, a * [1.05, 0.72, 0.5], rust))
    save("mail_n", normal(h, 3.2))


def wool(n=512, threads=64):
    u, v = coords(n)
    d = (u + v) * threads
    twill = 0.5 + 0.5 * np.sin(d * 2 * np.pi)
    cross = 0.5 + 0.5 * np.sin((u - v) * threads * 2 * np.pi * 2)
    fuzz = noise(n, 0.8, 8)
    h = twill * 0.6 + cross * 0.15 + fuzz * 0.45
    stain = noise(n, 2.4, 1)
    a = 0.62 + 0.25 * h + 0.28 * (stain - 0.5)
    save("wool_a", np.repeat(a[..., None], 3, -1))
    save("wool_n", normal(h, 1.6))
    bands = (v * 6 + 0.35 * np.sin(u * 2 * np.pi)) % 1
    edge = step(bands, 0.0, 0.16) * 1.0
    herring = 0.5 + 0.5 * np.sin((np.abs((u * 24) % 1 - 0.5) * 2 + v * 48) * 2 * np.pi)
    h = edge * (0.7 + 0.3 * bands) + herring * 0.12 + fuzz * 0.12
    save("wraps_a", np.repeat((0.35 + 0.5 * h + 0.2 * (stain - 0.5))[..., None], 3, -1))
    save("wraps_n", normal(h, 3.5))


def leather(n=512):
    cell = noise(n, 0.9, 10, 90)
    crease = np.abs(noise(n, 2.0, 3) - 0.5) * 2
    h = 0.5 * cell + 0.5 * step(crease, 0.0, 0.12)
    wear = noise(n, 2.2, 2)
    save("leather_a", np.repeat((0.5 + 0.28 * h + 0.35 * (wear - 0.45))[..., None], 3, -1))
    save("leather_n", normal(h, 2.2))


def wood(n=512):
    grain = noise(n, 1.7, 2, stretch=(1, 14))
    fine = noise(n, 1.0, 10, stretch=(1, 20))
    u, _ = coords(n)
    rings = 0.5 + 0.5 * np.sin((u * 9 + grain * 2.2) * 2 * np.pi)
    h = 0.55 * rings + 0.45 * fine
    save("wood_a", np.repeat((0.52 + 0.36 * h + 0.2 * (grain - 0.5))[..., None], 3, -1))
    save("wood_n", normal(h, 1.5))
    # Weathered horizontal planks for buildings, five per tile.
    _, v = coords(n)
    k = np.floor(v * 5)
    local = v * 5 - k
    tone = np.array([0.82, 1.0, 0.9, 1.08, 0.94])[k.astype(int)]
    g = np.stack([np.roll(grain.T, int(i) * 97, 1) for i in range(5)])[k.astype(int), np.arange(n)[:, None], np.arange(n)[None]]
    gap = step(local, 0, 0.05) * step(1 - local, 0, 0.05)
    h = gap * (0.7 + 0.3 * g)
    a = (0.35 + 0.65 * g) * tone * (0.25 + 0.75 * gap)
    save("planks_a", mix(a[..., None] * np.array([0.50, 0.40, 0.31]), a[..., None] * np.array([0.47, 0.47, 0.45]), step(noise(n, 2.2, 2), 0.4, 0.8)))
    save("planks_n", normal(h, 4))
    ridge = np.abs(noise(n, 1.8, 2, stretch=(5, 1)) - 0.5) * 2
    h = step(ridge, 0.0, 0.5) * 0.8 + 0.2 * fine
    save("bark_a", mix([0.13, 0.10, 0.08], [0.38, 0.29, 0.23], h))
    save("bark_n", normal(h, 5))


def metal(n=512):
    dents = noise(n, 1.2, 6, 26)
    pits = step(noise(n, 1.1, 20), 0.72, 0.95)
    h = dents * 0.7 - pits * 0.3
    rust = step(noise(n, 2.2, 2) + 0.15 * pits, 0.6, 1.0)
    a = np.repeat((0.72 + 0.26 * dents)[..., None], 3, -1)
    save("iron_a", mix(a, a * [0.62, 0.42, 0.3], rust * 0.6))
    save("iron_n", normal(h, 1.8))
    u, v = coords(n)
    twist = 0.5 + 0.5 * np.sin((np.abs((u * 2) % 1 - 0.5) * 6 + v * 26 + noise(n, 2, 2) * 1.4) * 2 * np.pi)
    scratch = noise(n, 0.7, 12, stretch=(1, 26))
    save("steel_a", np.repeat((0.80 + 0.10 * twist + 0.12 * (scratch - 0.5))[..., None], 3, -1))
    save("steel_n", normal(scratch, 0.35))


def shield(name, field, second, line, style, n=768):
    s = 2
    big = n * s
    img = Image.new("RGB", (big, big), tuple(int(c * 255) for c in field))
    d = ImageDraw.Draw(img)
    c, R = big / 2, big / 2
    rgb = lambda x: tuple(int(v * 255) for v in x)
    if style == "swirl":
        for k in range(6):
            a0 = k * np.pi / 3
            pts = [(c, c)]
            for t in np.linspace(0, 1, 40):
                a = a0 + t * 1.15
                pts.append((c + R * t * np.cos(a), c + R * t * np.sin(a)))
            for t in np.linspace(1, 0, 40):
                a = a0 + np.pi / 6 + t * 1.15
                pts.append((c + R * t * np.cos(a), c + R * t * np.sin(a)))
            d.polygon(pts, fill=rgb(second))
            d.line(pts + pts[:1], fill=rgb(line), width=9 * s)
    else:
        for k in range(4):
            if k % 2 == 0:
                d.pieslice([0, 0, big, big], k * 90, k * 90 + 90, fill=rgb(second))
        for a in np.arange(4) * np.pi / 2:
            d.line([(c, c), (c + R * np.cos(a), c + R * np.sin(a))], fill=rgb(line), width=22 * s)
        d.ellipse([c - R * 0.62, c - R * 0.62, c + R * 0.62, c + R * 0.62], outline=rgb(line), width=12 * s)
    d.ellipse([R * 0.045, R * 0.045, big - R * 0.045, big - R * 0.045], outline=rgb(line), width=14 * s)
    a = np.asarray(img.resize((n, n), Image.LANCZOS), float) / 255
    u, _ = coords(n)
    k = np.floor(u * 7).astype(int)
    local = u * 7 - k
    grain = np.array(Image.fromarray((noise(512, 1.6, 2, stretch=(1, 16)) * 255).astype(np.uint8)).resize((n, n))) / 255
    gap = step(local, 0, 0.035) * step(1 - local, 0, 0.035)
    chips = step(np.array(Image.fromarray((noise(512, 1.3, 4) * 255).astype(np.uint8)).resize((n, n))) / 255 * 0.8 + grain * 0.35, 0.72, 0.86)
    bare = mix([0.36, 0.25, 0.16], [0.58, 0.44, 0.30], grain)
    a = a * (0.72 + 0.4 * grain)[..., None] * (0.92 + 0.12 * ((k * 37 % 7) / 7))[..., None]
    a = a * (1 - chips[..., None]) + bare * chips[..., None]
    for _ in range(26):  # blade scars
        x, y, ang, ln = rng.uniform(0.15, 0.85), rng.uniform(0.15, 0.85), rng.uniform(0, np.pi), rng.uniform(0.03, 0.12)
        uu, vv = coords(n)
        along, across = (uu - x) * np.cos(ang) + (vv - y) * np.sin(ang), -(uu - x) * np.sin(ang) + (vv - y) * np.cos(ang)
        cut = np.clip(1 - np.abs(across) * 420, 0, 1) * (np.abs(along) < ln)
        a = a * (1 - 0.7 * cut[..., None]) + np.array([0.62, 0.49, 0.34]) * 0.7 * cut[..., None]
    save(name, a * (0.3 + 0.7 * gap)[..., None])
    save("shield_n", normal(gap * 0.8 + grain * 0.25 - chips * 0.15, 3))


def eye(n=256):
    u, v = coords(n)
    x, y = (u - 0.5) * 2, (v - 0.5) * 2
    r, a = np.hypot(x, y), np.arctan2(y, x)
    veins = np.clip(noise(n, 1.4, 6) - 0.62, 0, 1) * 1.1
    img = mix([0.90, 0.87, 0.84], [0.80, 0.45, 0.40], np.clip(veins * step(r, 0.45, 0.9) * 1.4, 0, 1))
    streak = 0.5 + 0.5 * np.sin(a * 37 + 3 * np.sin(a * 11)) * 0.6
    iris = mix([0.18, 0.30, 0.42], [0.50, 0.66, 0.74], np.clip(streak * 0.7 + step(r, 0.36, 0.16) * 0.4, 0, 1))
    iris *= (1 - 0.65 * step(r, 0.31, 0.40))[..., None]
    img = mix(img, iris, 1 - step(r, 0.38, 0.41))
    img = mix(img, np.zeros(3) + 0.02, 1 - step(r, 0.14, 0.17))
    save("eye", img)


def strands(n=256):
    """Threshold map for shell fur and hair: each strand is a dot that thins toward the tip."""
    out = np.zeros((n, n))
    u, v = coords(n)
    pts = rng.random((1500, 3))
    for x, y, h in pts:
        dx, dy = u - x, v - y
        dx -= np.round(dx)
        dy -= np.round(dy)
        near = np.hypot(dx * 1.25, dy * 0.6) * n
        if h > 0:
            out = np.maximum(out, np.clip(1 - near / 3.0, 0, 1) * (0.55 + 0.45 * h))
    save("strands", np.stack([out, noise(n, 1.2, 4), noise(n, 1.8, 2)], -1))


def ground(n=1024):
    big, mid, fine = noise(n, 2.4, 1), noise(n, 1.6, 6), noise(n, 0.7, 30)
    blades = noise(n, 0.9, 20, stretch=(1, 3)) * 0.5 + noise(n, 0.9, 20, stretch=(3, 1)) * 0.5
    h = blades * 0.7 + mid * 0.3
    g = mix([0.10, 0.115, 0.045], [0.30, 0.31, 0.14], h)
    g = mix(g, [0.40, 0.35, 0.19], step(big, 0.52, 0.85) * (0.35 + 0.5 * blades))
    save("grass_a", g)
    save("grass_n", normal(h, 3))
    stones = np.zeros((n, n))
    u, v = coords(n)
    for x, y, r in np.column_stack([rng.random((420, 2)), rng.uniform(0.0015, 0.007, 420) * rng.choice([1, 1, 1, 1.7], 420)]):
        dx, dy = u - x, v - y
        dx -= np.round(dx); dy -= np.round(dy)
        stones = np.maximum(stones, np.clip(1 - (dx ** 2 + (dy * 1.3) ** 2) / r ** 2, 0, 1) ** 0.5)
    prints = np.clip(noise(n, 1.8, 5, 40) * 1.3 - 0.2, 0, 1)
    h = prints * 0.6 + fine * 0.18 + stones * 0.5
    m = mix([0.115, 0.082, 0.055], [0.30, 0.225, 0.155], np.clip(prints * 0.75 + fine * 0.3, 0, 1))
    m = mix(m, mix([0.15, 0.135, 0.12], [0.33, 0.30, 0.26], fine), step(stones, 0.1, 0.4))
    straw = noise(n, 0.5, 40, stretch=(1, 7)) * 0.5 + noise(n, 0.5, 40, stretch=(7, 1)) * 0.5
    m = mix(m, [0.40, 0.32, 0.19], step(straw, 0.66, 0.8) * step(big, 0.35, 0.7) * 0.6)
    save("mud_a", m)
    save("mud_n", normal(h, 5))
    save("splat", np.stack([noise(512, 2.0, 2), noise(512, 1.5, 4), noise(512, 1.2, 10)], -1))
    ridged = 1 - np.abs(noise(n, 1.9, 2) - 0.5) * 2
    layers = 0.5 + 0.5 * np.sin((v * 7 + noise(n, 2.2, 1) * 2.4) * 2 * np.pi)
    h = ridged ** 2 * 0.6 + layers * 0.25 + fine * 0.15
    r = mix([0.15, 0.15, 0.155], [0.46, 0.45, 0.43], h)
    r = mix(r, [0.22, 0.24, 0.11], step(mid, 0.62, 0.8) * 0.7)
    save("rock_a", r)
    save("rock_n", normal(h, 6))


def stone(n=1024):
    """Grey gneiss: split blocks, veins and lichen."""
    u, v = coords(n)
    warp = (noise(n, 2.2, 2) - 0.5) * 0.10
    warp2 = (noise(n, 2.2, 2) - 0.5) * 0.10
    crack, facet = np.ones((n, n)), np.zeros((n, n))
    for count, weight, width in ((16, 1.0, 0.020), (70, 0.55, 0.010)):
        near, second, level = np.full((n, n), 9.0), np.full((n, n), 9.0), np.zeros((n, n))
        for x, y, lift in rng.random((count, 3)):
            dx, dy = u + warp - x, v + warp2 - y
            dx -= np.round(dx); dy -= np.round(dy)
            d = np.hypot(dx * 0.75, dy * 1.3)
            first = d < near
            second = np.where(first, near, np.minimum(second, d))
            level, near = np.where(first, lift, level), np.where(first, d, near)
        crack = np.minimum(crack, 1 - weight * (1 - step(second - near, 0, width)))
        facet += level * weight
    fine, mid, big = noise(n, 0.8, 24), noise(n, 1.4, 6), noise(n, 2.2, 2)
    h = facet * 0.30 + crack * 0.35 + mid * 0.25 + fine * 0.14
    c = mix([0.20, 0.205, 0.215], [0.47, 0.47, 0.465], np.clip(fine * 0.45 + mid * 0.35 + facet * 0.18, 0, 1))
    c = mix(c, [0.36, 0.30, 0.24], step(big, 0.6, 0.85) * 0.5)
    c = mix(c, [0.58, 0.58, 0.50], step(noise(n, 1.1, 14), 0.74, 0.8) * step(mid, 0.4, 0.6) * 0.6)
    save("stone_a", c * (0.35 + 0.65 * crack)[..., None])
    save("stone_n", normal(h, 7))


def needles(d, a, b, size, width, dark, light, density=1.0):
    """A twig from a to b with needles on both sides."""
    a, b = np.array(a, float), np.array(b, float)
    ln = np.linalg.norm(b - a)
    ang = np.arctan2(*(b - a)[::-1])
    for f in np.linspace(0, 1, max(3, int(ln / 3 * density))):
        p = a + (b - a) * f
        for q in (-1, 1):
            t = ang + q * rng.uniform(0.45, 1.0)
            l = size * rng.uniform(0.6, 1.2) * (1 - 0.45 * f)
            c = np.array(dark) + (np.array(light) - np.array(dark)) * rng.random() ** 1.5
            d.line([tuple(p), (p[0] + l * np.cos(t), p[1] + l * np.sin(t))], fill=(*c.astype(int).tolist(), 255), width=width)


def foliage(n=512):
    dark, light = (17, 29, 18), (66, 84, 44)
    # One bough seen from above: stem at the left edge, tip at the right.
    img = Image.new("RGBA", (n, n // 2), (32, 46, 27, 0))
    d = ImageDraw.Draw(img)
    mid = n / 4
    for k in range(30):
        f = 0.04 + 0.92 * k / 30
        ln = n * 0.27 * (1 - f) ** 0.62 * (0.35 + 0.65 * min(1, f * 5)) * rng.uniform(0.75, 1.15)
        for s in (-1, 1):
            a = (n * f, mid)
            b = (n * f + ln * 0.75, mid + s * ln * 0.82)
            d.line([a, b], fill=(46, 36, 25, 255), width=3)
            needles(d, a, b, 17, 2, dark, light)
    needles(d, (0, mid), (n * 0.99, mid), 20, 2, dark, light)
    d.line([(0, mid), (n * 0.94, mid)], fill=(50, 38, 26, 255), width=5)
    img.save(f"{OUT}/bough.png", optimize=True)
    # A whole spruce from the side, for the distance.
    img = Image.new("RGBA", (n, n * 2), (30, 43, 27, 0))
    d = ImageDraw.Draw(img)
    d.polygon([(n / 2 - 11, 2 * n), (n / 2 + 11, 2 * n), (n / 2, 20)], fill=(46, 35, 26, 255))
    y = 2 * n * 0.965
    while y > 26:
        t = 1 - y / (2 * n)
        reach = n * 0.46 * (1 - t) ** 0.82 + 6
        for s in rng.permutation([-1, 1, -0.55, 0.5, 0.15]):
            ln = reach * abs(s) * rng.uniform(0.62, 1.1)
            sag = 0.34 - 0.45 * t
            x = n / 2
            tip = (x + np.sign(s) * ln, y + ln * sag + 6)
            shade = 0.55 + 0.45 * rng.random()
            needles(d, (x, y), tip, 21 * (1 - 0.55 * t), 3, np.array(dark) * shade, np.array(light) * shade, 0.8)
            for f in np.linspace(0.3, 0.95, 5):  # hanging twigs
                px, py = x + (tip[0] - x) * f, y + (tip[1] - y) * f
                needles(d, (px, py), (px + np.sign(s) * 5, py + 26 * (1 - 0.6 * t)), 9, 2, np.array(dark) * shade, np.array(light) * shade, 0.6)
        y -= 10 + 9 * (1 - t) * rng.uniform(0.7, 1.3)
    img.resize((n // 2, n), Image.LANCZOS).save(f"{OUT}/pine.png", optimize=True)
    # A wide clump of grass with dry blades and seed heads.
    img = Image.new("RGBA", (n, n // 2), (84, 84, 44, 0))
    d = ImageDraw.Draw(img)
    for i in range(170):
        x, dry = rng.uniform(26, n - 26), rng.random() < 0.38
        edge = min(1, min(x, n - x) / 110)
        lean, ht = rng.normal(0, 38), rng.uniform(0.3, 0.98) * n / 2 * (0.5 + 0.5 * edge)
        c = np.array((150, 126, 70) if dry else (78, 88, 38)) * rng.uniform(0.6, 1.3)
        pts = [(x + lean * t ** 2.2, n / 2 - ht * t + 0.0 * t) for t in np.linspace(0, 1, 9)]
        for k in range(8):
            f = np.clip(c * (0.45 + 0.65 * k / 8), 0, 255).astype(int).tolist()
            d.line([pts[k], pts[k + 1]], fill=(*f, 255), width=max(1, int(6 * (1 - k / 9))))
        if dry and ht > 130:
            px, py = pts[-1]
            for k in range(6):
                d.ellipse([px - 3, py + k * 5 - 3, px + 3, py + k * 5 + 4], fill=(*np.clip(c * 1.1, 0, 255).astype(int).tolist(), 255))
    img.save(f"{OUT}/tuft.png", optimize=True)


def sprites(n=256):
    u, v = coords(n)
    x, y = (u - 0.5) * 2, (v - 0.5) * 2
    r = np.hypot(x, y)
    puff = np.clip(1 - r, 0, 1) ** 1.2 * (0.45 + 0.75 * noise(n, 2.0, 2))
    save("smoke", np.concatenate([np.ones((n, n, 3)), np.clip(puff, 0, 1)[..., None]], -1))
    spark = np.clip(1 - np.abs(x) * 9, 0, 1) * np.clip(1 - np.abs(y), 0, 1) ** 0.7
    save("spark", np.concatenate([np.ones((n, n, 3)), spark[..., None]], -1))
    glow = np.clip(1 - r, 0, 1) ** 2.4
    save("glow", np.concatenate([np.ones((n, n, 3)), glow[..., None]], -1))
    chip = ((np.abs(x) * 2.2 + np.abs(y) * 0.8 + 0.3 * noise(n, 1.5, 3)) < 0.75).astype(float)
    save("chip", np.concatenate([np.ones((n, n, 3)), chip[..., None]], -1))
    w1, w2 = noise(512, 2.2, 3, 60), noise(512, 1.8, 6, 90)
    save("water_n", normal(w1 * 0.6 + w2 * 0.4, 7))
    straw = noise(512, 0.9, 8, stretch=(1, 18))
    _, vv = coords(512)
    layer = (vv * 4) % 1
    save("thatch_a", mix([0.13, 0.11, 0.075], [0.45, 0.39, 0.26], straw * (0.45 + 0.55 * layer)))
    save("thatch_n", normal(straw * 0.7 + layer * 0.6, 4))
    save("skin_n", normal(noise(512, 0.6, 40) * 0.6 + noise(512, 1.6, 8) * 0.4, 0.9))


mail(); wool(); leather(); wood(); metal(); eye(); strands(); ground(); foliage(); sprites(); stone()
shield("shield_eirik", (0.62, 0.50, 0.24), (0.11, 0.20, 0.33), (0.86, 0.80, 0.66), "swirl")
shield("shield_torvald", (0.10, 0.09, 0.09), (0.46, 0.09, 0.07), (0.80, 0.72, 0.56), "quarter")
print(len(os.listdir(OUT)), "textures")
