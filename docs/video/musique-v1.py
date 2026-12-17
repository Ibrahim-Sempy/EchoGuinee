"""Musique originale EchoGuinée : kora, balafon, flûte, percussions légères, touches électroniques.
Tout est synthétisé ici (aucun échantillon). 100 BPM, mesure ternaire 12/8, ré majeur, 58,2 s."""
import sys, wave
import numpy as np

SR = 44100
BEAT = 0.6                      # 100 BPM
STEP = BEAT / 3                 # croche de triolet
BAR = 4 * BEAT                  # 2,4 s
TOTAL = float(sys.argv[2]) if len(sys.argv) > 2 else 58.2
N = int(TOTAL * SR) + SR
rng = np.random.default_rng(2026)

L = np.zeros(N); R = np.zeros(N)
busses = {}                     # pistes pour le mixage (réverbe)


def mtof(m): return 440.0 * 2 ** ((m - 69) / 12)


def add(sig, t0, pan=0.0, gain=1.0, bus='dry'):
    i = int(t0 * SR)
    if i >= N: return
    sig = sig[: N - i] * gain
    a = (pan + 1) * np.pi / 4
    if bus not in busses: busses[bus] = [np.zeros(N), np.zeros(N)]
    busses[bus][0][i:i + len(sig)] += sig * np.cos(a)
    busses[bus][1][i:i + len(sig)] += sig * np.sin(a)


def tt(d): return np.arange(int(d * SR)) / SR


def highpass(x):                # dérivée : coupe les graves du bruit
    return np.diff(x, prepend=0)


# ---------- instruments ----------
def kora(f, vel=1.0, dur=2.2):
    t = tt(dur); s = np.zeros_like(t)
    base = 1.5 * (220 / f) ** 0.35
    for k in range(1, 15):
        fk = f * k * (1 + 0.0003 * k * k)
        if fk > 12000: break
        amp = abs(np.sin(np.pi * k * 0.17)) / k ** 1.05
        s += amp * np.sin(2 * np.pi * fk * t) * np.exp(-t * (1 + 0.45 * (k - 1)) / base)
    s *= np.minimum(t / 0.002, 1)
    n = int(0.01 * SR); s[:n] += highpass(rng.standard_normal(n)) * np.exp(-np.arange(n) / (0.002 * SR)) * 0.15
    return s * vel * 0.32


def balafon(f, vel=1.0):
    t = tt(0.9); s = np.zeros_like(t); sc = (440 / f) ** 0.5
    for r, a, d in ((1, 1, .38), (3.93, .32, .11), (9.1, .1, .04)):
        s += a * np.sin(2 * np.pi * f * r * t) * np.exp(-t / (d * sc))
    buzz = rng.standard_normal(len(t)); buzz = np.convolve(buzz, np.ones(30) / 30, 'same')
    s += 0.25 * buzz * np.sin(2 * np.pi * f * t) * np.exp(-t / 0.12)       # résonateur à membrane
    n = int(0.004 * SR); s[:n] += highpass(rng.standard_normal(n)) * 0.3     # coup de mailloche
    return s * np.minimum(t / 0.001, 1) * vel * 0.3


def flute(f, dur, vel=1.0):
    t = tt(dur + 0.15)
    vib = 1 + 0.0045 * np.sin(2 * np.pi * 5.2 * t) * np.clip((t - 0.25) / 0.3, 0, 1)
    ph = 2 * np.pi * np.cumsum(f * vib) / SR
    s = np.sin(ph) + 0.22 * np.sin(2 * ph) + 0.07 * np.sin(3 * ph)
    breath = highpass(np.convolve(rng.standard_normal(len(t)), np.ones(4) / 4, 'same'))
    env = np.clip(t / 0.09, 0, 1) * np.clip((dur + 0.15 - t) / 0.15, 0, 1) * (0.9 + 0.1 * np.clip(t / dur, 0, 1))
    return (s + 0.09 * breath) * env * vel * 0.2


def djembe(kind, vel=1.0):
    t = tt(0.5)
    if kind == 'basse':
        f = 62 + 40 * np.exp(-t / 0.03); s = np.sin(2 * np.pi * np.cumsum(f) / SR) * np.exp(-t / 0.2)
    elif kind == 'ton':
        s = (np.sin(2 * np.pi * 230 * t) + .4 * np.sin(2 * np.pi * 345 * t)) * np.exp(-t / 0.09)
        s += 0.2 * highpass(rng.standard_normal(len(t))) * np.exp(-t / 0.01)
    else:  # claqué
        s = 0.5 * np.sin(2 * np.pi * 420 * t) * np.exp(-t / 0.05) + 0.5 * highpass(rng.standard_normal(len(t))) * np.exp(-t / 0.025)
    return s * vel * 0.35


def shaker(vel=1.0):
    t = tt(0.12)
    return highpass(highpass(rng.standard_normal(len(t)))) * np.minimum(t / 0.006, 1) * np.exp(-t / 0.035) * vel * 0.035


def kick(vel=1.0):
    t = tt(0.45); f = 45 + 70 * np.exp(-t / 0.04)
    return np.sin(2 * np.pi * np.cumsum(f) / SR) * np.exp(-t / 0.22) * vel * 0.4


def pad(notes, dur, vel=1.0):
    t = tt(dur + 1.2); s = np.zeros_like(t)
    for m in notes:
        for det in (-0.0025, 0, 0.0025):
            f = mtof(m) * (1 + det)
            for k in range(1, 18):
                if f * k > 9000: break
                s += np.sin(2 * np.pi * f * k * t + rng.uniform(0, 6.28)) * np.exp(-k / 3.2) / k
    env = np.clip(t / 0.8, 0, 1) * np.clip((dur + 1.2 - t) / 1.2, 0, 1)
    return s * env * vel * 0.035


def sub(f, dur, vel=1.0):
    t = tt(dur)
    return np.sin(2 * np.pi * f * t) * np.clip(t / 0.02, 0, 1) * np.clip((dur - t) / 0.08, 0, 1) * vel * 0.28


def arp(f, vel=1.0):
    t = tt(0.5); s = sum(np.sin(2 * np.pi * f * k * t) / k for k in (1, 3, 5, 7))
    return s * np.exp(-t / 0.12) * np.minimum(t / 0.002, 1) * vel * 0.08


def bell(f, dur=3.0, vel=1.0):
    t = tt(dur)
    s = np.sin(2 * np.pi * f * t) + 0.4 * np.sin(2 * np.pi * f * 2.76 * t) * np.exp(-t / 0.4)
    return s * np.exp(-t / 1.1) * np.minimum(t / 0.003, 1) * vel * 0.12


# ---------- écriture ----------
CH = {  # ré majeur : I – V – vi – IV
    'D': [50, 57, 62, 66, 69, 74], 'A': [45, 52, 57, 61, 64, 69],
    'Bm': [47, 54, 59, 62, 66, 71], 'G': [43, 50, 55, 59, 62, 67]}
PADS = {'D': [62, 66, 69], 'A': [61, 64, 69], 'Bm': [62, 66, 71], 'G': [59, 62, 67]}
ROOT = {'D': 38, 'A': 33, 'Bm': 35, 'G': 31}
PROG = ['D', 'A', 'Bm', 'G']
KORA_PAT = [0, 4, 2, 5, 1, 4, 0, 4, 3, 5, 2, 4]
BALA_HI = {'D': [74, 78, 81], 'A': [76, 81, 73], 'Bm': [78, 74, 83], 'G': [74, 79, 83]}
LAST = 23                       # mesure finale (55,2 s)

MELODIE = {  # mesure: [(pas, note, durée en pas)]
    8: [(0, 69, 3), (3, 74, 3), (6, 78, 6)], 9: [(0, 76, 6), (6, 73, 3), (9, 69, 3)],
    10: [(0, 71, 3), (3, 74, 3), (6, 78, 4), (10, 76, 2)], 11: [(0, 74, 9), (9, 71, 3)],
    12: [(0, 69, 3), (3, 74, 3), (6, 78, 3), (9, 81, 3)], 13: [(0, 81, 4), (4, 76, 2), (6, 78, 3), (9, 76, 3)],
    14: [(0, 74, 6), (6, 71, 6)], 15: [(0, 74, 3), (3, 76, 9)],
    18: [(0, 69, 3), (3, 74, 3), (6, 78, 6)], 19: [(0, 76, 6), (6, 73, 3), (9, 69, 3)],
    20: [(0, 71, 3), (3, 74, 3), (6, 78, 6)], 21: [(0, 79, 6), (6, 78, 3), (9, 76, 3)],
    22: [(0, 74, 3), (3, 76, 3), (6, 78, 3), (9, 81, 3)],   # motif montant ré–mi–fa#–la → ré aigu
}
DJ = {0: 'basse', 2: 'ton', 3: 'ton', 5: 'claque', 6: 'basse', 8: 'ton', 9: 'ton', 11: 'claque'}

for b in range(LAST):
    t0 = b * BAR; c = PROG[b % 4]; prog = b / LAST
    full = b >= 16
    # tapis : de plus en plus présent
    add(pad(PADS[c], BAR, vel=0.5 + 0.5 * min(b / 8, 1)), t0, 0, 1, 'rev')
    # kora : ostinato kumbengo (doux dans l'intro)
    for s, idx in enumerate(KORA_PAT):
        if b < 2 and s % 2: continue
        v = (0.55 if b < 4 else 0.8) * (1.15 if s % 3 == 0 else 0.9) * rng.uniform(.9, 1.05)
        add(kora(mtof(CH[c][idx]), v), t0 + s * STEP + rng.uniform(0, .006), -0.35, 1, 'rev')
    if b >= 4:  # balafon en contretemps
        for j, s in enumerate((2, 5, 8, 11)):
            add(balafon(mtof(BALA_HI[c][j % 3]), 0.7 if not full else 0.9), t0 + s * STEP, 0.4, 1, 'rev')
        if full:
            add(balafon(mtof(BALA_HI[c][0] - 12), 0.6), t0, 0.3, 1, 'rev')
        for s in range(12):
            add(shaker(1.0 if s % 3 == 0 else 0.55), t0 + s * STEP, 0.6 if s % 2 else 0.2)
    if b >= 8:  # percussions + basse
        for s, k in DJ.items():
            add(djembe(k, 0.75 if full else 0.6), t0 + s * STEP, -0.1)
        add(sub(mtof(ROOT[c]), BAR / 2 - 0.05), t0); add(sub(mtof(ROOT[c]), BAR / 2 - 0.05, 0.8), t0 + BAR / 2)
    if full:    # touches électroniques
        add(kick(0.8), t0); add(kick(0.6), t0 + BAR / 2)
        for s in range(12):
            m = CH[c][2:][s % 4] + 12
            add(arp(mtof(m), 0.8 if s % 3 == 0 else 0.5), t0 + s * STEP, 0.5 if s % 2 else -0.5, 1, 'echo')
    for s, m, d in MELODIE.get(b, []):
        add(flute(mtof(m), d * STEP * 0.98, 0.85), t0 + s * STEP, 0.1, 1, 'rev')
    if b == LAST - 1:  # montée avant la fin
        t = tt(BAR); add(highpass(rng.standard_normal(len(t))) * (t / BAR) ** 3 * 0.05, t0, 0, 1, 'rev')

# accord final : note positive qui reste
tf = LAST * BAR
for i, m in enumerate([50, 57, 62, 66, 69, 74, 78]):
    add(kora(mtof(m), 0.9, dur=3.2), tf + i * 0.035, -0.3, 1, 'rev')
add(balafon(mtof(74), 1.0), tf, 0.4, 1, 'rev'); add(balafon(mtof(81), .8), tf + .1, 0.4, 1, 'rev')
add(flute(mtof(86), 2.4, 0.8), tf, 0.1, 1, 'rev')
add(pad(PADS['D'], 1.5, 1.0), tf, 0, 1, 'rev')
add(sub(mtof(38), 2.5), tf); add(kick(0.9), tf); add(djembe('basse', .9), tf)
add(bell(mtof(86)), tf + 0.05, -0.2, 1, 'rev'); add(bell(mtof(93), vel=.7), tf + 0.2, 0.3, 1, 'rev')


# ---------- effets & mastering ----------
def fftconv(x, h):
    n = 1 << int(np.ceil(np.log2(len(x) + len(h))))
    return np.fft.irfft(np.fft.rfft(x, n) * np.fft.rfft(h, n), n)[: len(x)]


ir_t = tt(2.4)
for side in range(2):
    ir = rng.standard_normal(len(ir_t)) * np.exp(-ir_t / 0.55)
    ir = np.convolve(ir, np.ones(6) / 6, 'same'); ir /= np.sqrt((ir ** 2).sum())
    busses.setdefault('rev', [np.zeros(N), np.zeros(N)])
    busses.setdefault('echo', [np.zeros(N), np.zeros(N)])
    dry = busses['dry'][side] + busses['rev'][side] + busses['echo'][side]
    e = busses['echo'][side]; d = int((0.4 if side else 0.6) * SR)
    echo = np.zeros(N); echo[d:] += e[:-d] * 0.35; echo[2 * d:] += e[:-2 * d] * 0.15
    wet = fftconv(busses['rev'][side] + echo, ir) * 0.28
    (L if side == 0 else R)[:] = dry + echo + wet

out = np.stack([L, R], 1)[: int(TOTAL * SR)]
fi = int(0.4 * SR); out[:fi] *= np.linspace(0, 1, fi)[:, None]
fo = int(0.9 * SR); out[-fo:] *= np.linspace(1, 0, fo)[:, None] ** 2
out = np.tanh(out / np.abs(out).max() * 1.2) / np.tanh(1.2) * 0.89
with wave.open(sys.argv[1], 'wb') as w:
    w.setnchannels(2); w.setsampwidth(2); w.setframerate(SR)
    w.writeframes((out * 32767).astype('<i2').tobytes())
print('écrit', sys.argv[1], f'{len(out) / SR:.1f} s')
