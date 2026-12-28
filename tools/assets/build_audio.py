"""Synthesises every sound and the music. Needs ffmpeg for the Ogg encoding.

usage: build_audio.py <output dir>
"""
import os
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor

import numpy as np

OUT, SR = sys.argv[1], 32000
os.makedirs(OUT, exist_ok=True)
rng = np.random.default_rng(1066)
jobs = []


def t_(sec):
    return np.arange(int(sec * SR)) / SR


def white(n):
    return rng.standard_normal(n)


def band(x, lo, hi, order=2):
    f = np.fft.rfftfreq(len(x), 1 / SR)
    g = 1 / np.sqrt(1 + (f / hi) ** (2 * order)) * (1 / np.sqrt(1 + (lo / np.maximum(f, 1e-3)) ** (2 * order)))
    return np.fft.irfft(np.fft.rfft(x) * g, len(x))


def room(x, sec=0.5, mix=0.2, tone=2500, seed=1):
    r = np.random.default_rng(seed)
    t = t_(sec)
    ir = band(r.standard_normal(len(t)), 150, tone) * np.exp(-t * 6 / sec)
    ir /= np.sqrt((ir ** 2).sum())
    n = len(x) + len(ir)
    wet = np.fft.irfft(np.fft.rfft(x, n) * np.fft.rfft(ir, n), n)
    return np.concatenate([x, np.zeros(len(ir))]) * (1 - mix) + wet * mix


def save(name, x, peak=0.85, loop=False):
    x = np.tanh(x / (np.abs(x).max() + 1e-9) * 1.25)
    x = x / np.abs(x).max() * peak
    if not loop:
        n = min(len(x) // 3, int(0.02 * SR))
        x[-n:] *= np.linspace(1, 0, n)

    def encode():
        cmd = ["ffmpeg", "-v", "error", "-y", "-f", "s16le", "-ar", str(SR), "-ac", "1", "-i", "-", "-c:a", "libvorbis", "-q:a", "3", f"{OUT}/{name}.ogg"]
        subprocess.run(cmd, input=(x * 32767).astype(np.int16).tobytes(), check=True)

    jobs.append(encode)


def modes(freqs, decays, amps, sec):
    t = t_(sec)
    return sum(a * np.sin(2 * np.pi * f * t + rng.uniform(0, 6)) * np.exp(-t * d) for f, d, a in zip(freqs, decays, amps))


def thud(freq, sec, drop=0.5, decay=16):
    t = t_(sec)
    return np.sin(2 * np.pi * np.cumsum(freq * (drop + (1 - drop) * np.exp(-t * 28))) / SR) * np.exp(-t * decay)


def burst(sec, lo, hi, decay):
    t = t_(sec)
    return band(white(len(t)), lo, hi) * np.exp(-t * decay)


def add(*parts):
    n = max(len(p) for p in parts)
    return sum(np.pad(p, (0, n - len(p))) for p in parts)


def delay(x, sec):
    return np.concatenate([np.zeros(int(sec * SR)), x])


def norm(x):
    return x / (np.abs(x).max() + 1e-9)


def whoosh(sec, lo, hi, peak=0.55):
    t = t_(sec) / sec
    env = np.exp(-((t - peak) / 0.17) ** 2)
    out = np.zeros(len(t))
    steps = 6
    for i in range(steps):
        f = lo * (hi / lo) ** (i / (steps - 1))
        out += band(white(len(t)), f * 0.8, f * 1.3) * np.exp(-((t - (0.25 + 0.5 * i / steps)) / 0.16) ** 2)
    return out * env


for i in range(3):
    save(f"whoosh_light_{i}", whoosh(0.26 + 0.03 * i, 500, 2600 + 300 * i), 0.5)
    save(f"whoosh_heavy_{i}", whoosh(0.44 + 0.04 * i, 160, 1100 + 150 * i), 0.7)
    save(f"hit_mail_{i}", room(add(norm(thud(120 + 9 * i, 0.3)), 0.7 * norm(burst(0.2, 300, 1800, 34)),
                                   0.35 * norm(modes(rng.uniform(2300, 6200, 16), rng.uniform(26, 60, 16), rng.uniform(0.3, 1, 16), 0.25)),
                                   0.25 * delay(norm(burst(0.14, 3500, 9000, 40)), 0.012)), 0.35, 0.12))
    save(f"hit_flesh_{i}", room(add(norm(thud(95 + 8 * i, 0.32)), 0.9 * norm(burst(0.16, 180, 900, 30)), 0.4 * delay(norm(burst(0.13, 900, 3200, 38)), 0.018)), 0.35, 0.1))
    knock = modes(np.array([182, 263, 395, 612, 940]) * (1 + 0.05 * i), [22, 26, 34, 48, 66], [1, 0.8, 0.6, 0.45, 0.3], 0.35)
    save(f"block_shield_{i}", room(add(norm(knock), 0.6 * norm(burst(0.1, 400, 3000, 60)), 0.18 * norm(modes([1380, 2210, 3340], [18, 22, 30], [1, 0.7, 0.4], 0.3))), 0.4, 0.16))
    clank = modes(np.array([410, 760, 1290, 2140, 3180]) * (1 + 0.04 * i), [26, 30, 26, 24, 30], [1, 0.8, 0.5, 0.5, 0.3], 0.35)
    save(f"block_haft_{i}", room(add(norm(clank), 0.5 * norm(burst(0.08, 700, 4000, 70))), 0.4, 0.16))
    ring = modes(np.array([1180, 1915, 2790, 3950, 5230, 6890]) * (1 + 0.03 * i), [5, 6, 7.5, 9, 12, 15], [0.7, 1, 0.9, 0.7, 0.5, 0.35], 1.1)
    save(f"parry_{i}", room(add(norm(ring), 0.5 * norm(burst(0.05, 1500, 9000, 110)), 0.5 * norm(thud(210, 0.12))), 0.7, 0.22, 6000))
for i in range(4):
    save(f"step_{i}", add(norm(thud(78 + 6 * i, 0.14, decay=34)), 0.55 * norm(burst(0.13, 250 + 60 * i, 1500, 36)), 0.3 * delay(norm(burst(0.1, 900, 3600, 40)), 0.03)), 0.4)
save("posture_break", room(add(norm(modes([310, 520, 860, 1430, 2500], [16, 20, 24, 30, 40], [1, 0.9, 0.8, 0.6, 0.4], 0.4)), 0.8 * norm(burst(0.09, 500, 7000, 55)), 1.2 * delay(norm(thud(62, 1.1, 0.6, 4.2)), 0.03)), 0.9, 0.22))
crack = add(*[0.8 ** i * delay(norm(burst(0.07, 500, 5000, 60)), 0.03 * i + rng.uniform(0, 0.02)) for i in range(9)])
save("shield_break", room(add(norm(crack), norm(modes([150, 240, 390, 700], [12, 15, 19, 26], [1, 0.8, 0.6, 0.4], 0.5)), 0.7 * norm(thud(80, 0.4))), 0.6, 0.2))
save("body_fall", room(add(norm(thud(58, 0.5, decay=11)), 0.6 * norm(burst(0.35, 100, 700, 14)), 0.35 * delay(norm(modes(rng.uniform(2200, 5600, 14), rng.uniform(18, 40, 14), rng.uniform(0.3, 1, 14), 0.3)), 0.04)), 0.4, 0.12))
save("execution", room(add(norm(thud(70, 0.6, decay=9)), 0.9 * norm(burst(0.3, 200, 1400, 16)), 0.5 * delay(norm(burst(0.3, 1200, 5000, 16)), 0.03), 0.8 * delay(norm(thud(48, 1.3, 0.7, 3.2)), 0.04)), 1.0, 0.24))
heart = add(norm(thud(56, 0.2, decay=24)), 0.7 * delay(norm(thud(50, 0.2, decay=24)), 0.17))
save("heartbeat", heart, 0.8)


def voice(f0, f1, sec, vowel, rough=0.3, breath=0.25, attack=0.03, release=0.12):
    """PLACEHOLDER voices: a pulse train through vowel resonances."""
    t = t_(sec)
    wob = band(white(len(t)), 2, 28)
    pitch = np.interp(t / sec, [0, 0.25, 1], [f0 * 0.85, f0, f1]) * (1 + rough * 0.09 * wob / np.abs(wob).max())
    ph = np.cumsum(pitch) / SR
    src = (ph % 1) ** 3 * 2 - 0.5 + rough * 0.7 * ((ph * 0.5) % 1) ** 4
    src = src - src.mean() + breath * white(len(t)) * 0.5
    out = sum(a * band(src, f * 0.88, f * 1.12, 2) for f, a in vowel)
    env = np.minimum(1, t / attack) * np.minimum(1, (sec - t) / release)
    return out * env


AH = [(720, 1.0), (1180, 0.75), (2500, 0.3), (3400, 0.15)]
UH = [(520, 1.0), (980, 0.55), (2350, 0.2)]
OH = [(480, 1.0), (820, 0.7), (2400, 0.18)]
for who, f in (("eirik", 128), ("torvald", 96), ("kari", 142)):
    for i in range(3):
        save(f"effort_{who}_{i}", room(voice(f * (1.1 + 0.08 * i), f * 0.8, 0.24 + 0.04 * i, AH if i != 1 else UH, 0.5, 0.4), 0.3, 0.12), 0.5)
        save(f"pain_{who}_{i}", room(voice(f * (1.45 + 0.1 * i), f * 0.85, 0.3 + 0.05 * i, UH if i != 2 else AH, 0.8, 0.35, 0.012, 0.18), 0.3, 0.12), 0.55)
    save(f"roar_{who}", room(voice(f * 1.5, f * 1.15, 1.35, AH, 1.4, 0.5, 0.09, 0.45), 1.0, 0.25), 0.8)
    save(f"death_{who}", room(voice(f * 1.35, f * 0.55, 0.95, OH, 1.0, 0.5, 0.02, 0.5), 0.6, 0.18), 0.6)
save("bark", room(voice(150, 105, 0.24, AH, 1.0, 0.3, 0.01, 0.1), 0.5, 0.2), 0.75)
t = t_(1.3)
save("breath", band(white(len(t)), 500, 2300) * (np.exp(-((t - 0.3) / 0.16) ** 2) + 0.75 * np.exp(-((t - 0.9) / 0.2) ** 2)), 0.35)


def horn(f, sec):
    t = t_(sec)
    pitch = f * (1 - 0.06 * np.exp(-t * 9)) * (1 + 0.004 * np.sin(2 * np.pi * 5 * t))
    ph = 2 * np.pi * np.cumsum(pitch) / SR
    env = np.minimum(1, t / 0.12) * np.minimum(1, (sec - t) / 0.4)
    bright = np.minimum(1, t / 0.5)
    return sum(np.sin(ph * k) / k ** (1.7 - 0.55 * bright) for k in range(1, 12)) * env + 0.03 * band(white(len(t)), 300, 2000) * env


save("horn", room(add(norm(horn(110, 1.9)), 0.5 * norm(horn(165, 1.9))), 1.8, 0.35), 0.75)
save("ui_move", norm(modes([640, 1010], [60, 80], [1, 0.4], 0.09)), 0.25)
save("ui_ok", add(norm(modes([420, 690, 1120], [22, 28, 40], [1, 0.6, 0.3], 0.25)), 0.5 * norm(thud(140, 0.1))), 0.4)
save("ui_back", norm(modes([330, 500], [32, 44], [1, 0.4], 0.16)), 0.3)


def seamless(x, fade=1.0):
    n = int(fade * SR)
    k = np.sqrt(np.linspace(0, 1, n))
    out = x[:-n].copy()
    out[:n] = out[:n] * k + x[-n:] * k[::-1]
    return out


t = t_(15)
gust = 0.55 + 0.45 * band(white(len(t)), 0.05, 0.35) / 0.012
gust = np.clip(gust / np.abs(gust).max() + 0.35, 0.12, 1.4)
save("wind", seamless(band(white(len(t)), 120, 620) * gust + 0.25 * band(white(len(t)), 700, 1500) * gust ** 2, 2), 0.5, loop=True)
t = t_(8)
fire = 0.5 * norm(band(white(len(t)), 60, 420))
for _ in range(110):
    p, s = rng.uniform(0, 7.8), burst(0.03, 1200, 7000, rng.uniform(110, 260))
    i = int(p * SR)
    n = min(len(s), len(fire) - i)
    fire[i:i + n] += norm(s)[:n] * rng.uniform(0.1, 0.6)
save("fire", seamless(fire, 1), 0.5, loop=True)

# ---- Music: D dorian drone, frame drums and a tagelharpa-like bowed string. All layers share length.
BPM, BARS = 92, 16
beat = 60 / BPM
total = int(BARS * 4 * beat * SR)


def lay(buf, x, at, gain):
    i = int(at * SR) % total
    idx = (np.arange(len(x)) + i) % total  # tails wrap, so loops are seamless
    np.add.at(buf, idx, x * gain)


def drum(f, sec=0.9, skin=0.35):
    return room(add(norm(thud(f, sec, 0.65, 7)), skin * norm(burst(0.09, 200, 1600, 45))), 0.7, 0.25)


def bowed(f, sec, bright=1.0):
    t = t_(sec)
    vib = 1 + 0.005 * np.sin(2 * np.pi * 5.2 * t + rng.uniform(0, 6)) * np.minimum(1, t / 0.4)
    ph = 2 * np.pi * np.cumsum(f * vib) / SR
    x = sum(np.sin(ph * k + k) / k ** (1.25 / bright) * (1.6 if 4 <= k <= 7 else 1) for k in range(1, 18) if f * k < 7000)
    grit = band(white(len(t)), 900, 3500)
    return (norm(x) + 0.05 * norm(grit)) * np.minimum(1, t / 0.09) * np.minimum(1, (sec - t) / 0.16)


D = 73.42
scale = {"D": 0, "E": 2, "F": 3, "G": 5, "A": 7, "B": 9, "C": 10, "d": 12, "e": 14, "f": 15}
hz = lambda n, octave=2: D * 2 ** (scale[n] / 12) * octave

drone = np.zeros(total)
tt = np.arange(total) / SR
loop_hz = lambda f: round(f * total / SR) * SR / total
for f, a in ((D, 1), (D * 1.5, 0.55), (D * 2, 0.5), (D * 3, 0.18), (D * 4, 0.1)):
    for det in (-0.35, 0.35):
        drone += a * np.sin(2 * np.pi * loop_hz(f + det) * tt) * (0.8 + 0.2 * np.sin(2 * np.pi * loop_hz(0.11 * a + 0.05) * tt))
calm = 0.5 * norm(drone)
melody = [("A", 0, 3), ("G", 3, 1), ("F", 4, 2), ("E", 6, 2), ("D", 8, 5), ("F", 16, 2), ("G", 18, 2), ("A", 20, 3), ("C", 23, 1), ("A", 24, 6),
          ("d", 32, 3), ("C", 35, 1), ("A", 36, 2), ("G", 38, 2), ("A", 40, 5), ("G", 48, 2), ("F", 50, 2), ("E", 52, 3), ("C", 55, 1), ("D", 56, 7)]
for n, at, ln in melody:
    lay(calm, room(bowed(hz(n), ln * beat * 1.04, 0.8), 1.6, 0.4), at * beat, 0.26)
for bar in range(BARS):
    lay(calm, drum(56, 1.2, 0.12), bar * 4 * beat, 0.45)
    if bar % 2:
        lay(calm, drum(62, 0.9, 0.12), (bar * 4 + 2.5) * beat, 0.25)
save("music_calm", calm, 0.7, loop=True)

war = 0.22 * norm(drone)
low, mid, stick = drum(52, 1.0, 0.3), drum(84, 0.6, 0.5), room(add(norm(modes([380, 610, 990], [50, 60, 80], [1, 0.6, 0.3], 0.12))), 0.3, 0.2)
for bar in range(BARS):
    b = bar * 4
    for k in (0, 1.5, 2, 3.5):
        lay(war, low, (b + k) * beat, 0.62 if k in (0, 2) else 0.42)
    for k in (1, 2.5, 3):
        lay(war, mid, (b + k) * beat, 0.34)
    for k in np.arange(0, 4, 0.5):
        lay(war, stick, (b + k) * beat, 0.07 if k % 1 else 0.1)
    if bar % 4 == 3:
        for k in np.arange(2, 4, 0.25):
            lay(war, mid, (b + k) * beat, 0.16 + 0.08 * (k - 2))
riff = ["D", "D", "F", "D", "G", "F", "D", "C"]
for bar in range(BARS):
    root = ["D", "D", "F", "C"][(bar // 2) % 4]
    for i, n in enumerate(riff):
        m = n if root == "D" else {"D": root, "F": "G" if root == "F" else "E", "G": "A", "C": "A"}[n]
        lay(war, bowed(hz(m, 1), beat * 0.42, 1.0), (bar * 4 + i * 0.5) * beat, 0.12 if i % 2 else 0.17)
for n, at, ln in melody:
    if at >= 16:
        lay(war, room(bowed(hz(n), ln * beat, 1.1), 1.0, 0.3), at * beat, 0.16)
        lay(war, room(bowed(hz(n) * 1.5, ln * beat, 0.9), 1.0, 0.3), at * beat, 0.07)
save("music_war", war, 0.8, loop=True)

with ThreadPoolExecutor(4) as pool:
    list(pool.map(lambda f: f(), jobs))
print(len(jobs), "sounds")
