"""Bande-son EchoGuinée : musique originale (style mandingue + touches électroniques), voix calée sur le montage,
ducking automatique (la musique s'efface dès que la voix parle). Aucun échantillon : tout est synthétisé ici.
Usage : python bande_son.py plan2.json sortie.wav"""
import json, sys, wave
import numpy as np

SR = 48000
rng = np.random.default_rng(1958)
plan = json.load(open(sys.argv[1], encoding="utf-8"))
ORDER = ["o1", "o2", "o3", "intro", "01-langue", "02-accueil", "03-profil", "04-consentement", "05-code-retrait",
         "06-enregistrer", "08-en-cours", "09-verification", "10-envoyee", "11-hors-ligne-garde", "13-moi-ecoute",
         "16-jeux", "18-images-defilement", "19-texte-image", "25-quiz-bravo", "26-defis", "27-classement",
         "a0-annoter", "a5-valider", "a1-tableau", "a2-contributeurs", "a4-exports", "db", "outro"]
start, acc = {}, 0.0
for k in ORDER:
    start[k] = acc; acc += plan[k]
TOTAL = acc
N = int(TOTAL * SR)
T_WALK = start["01-langue"]            # le parcours commence
T_OUT = start["outro"]                 # carte finale
OFFSET = {"o1": 0.5, "outro": 0.4}


def rd(p):
    with wave.open(p) as w:
        assert w.getframerate() == SR
        return np.frombuffer(w.readframes(w.getnframes()), np.int16) / 32768


# ---------- voix ----------
voice = np.zeros(N)
for k in ORDER:
    v = rd(f"{k}.wav"); i = int((start[k] + OFFSET.get(k, 0.3)) * SR)
    voice[i:i + len(v)] += v[: N - i]
V_END = start["outro"] + 0.4 + len(rd("outro.wav")) / SR   # fin du slogan

# ---------- instruments ----------
music = {"dry": np.zeros((N, 2)), "rev": np.zeros((N, 2)), "echo": np.zeros((N, 2))}


def add(sig, t0, pan=0.0, gain=1.0, bus="rev"):
    i = int(t0 * SR)
    if i >= N or i < 0: return
    sig = sig[: N - i] * gain; a = (pan + 1) * np.pi / 4
    music[bus][i:i + len(sig), 0] += sig * np.cos(a); music[bus][i:i + len(sig), 1] += sig * np.sin(a)


def tt(d): return np.arange(int(d * SR)) / SR
def hp(x): return np.diff(x, prepend=0)
def mtof(m): return 440.0 * 2 ** ((m - 69) / 12)
def sweep(f0, f1, tau, d): t = tt(d); return 2 * np.pi * np.cumsum(f1 + (f0 - f1) * np.exp(-t / tau)) / SR


def kora(f, vel=1.0, dur=2.0):
    t = tt(dur); s = np.zeros_like(t); base = 1.4 * (220 / f) ** 0.35
    for k in range(1, 15):
        fk = f * k * (1 + 0.0003 * k * k)
        if fk > 12000: break
        s += abs(np.sin(np.pi * k * 0.17)) / k ** 1.05 * np.sin(2 * np.pi * fk * t) * np.exp(-t * (1 + 0.45 * (k - 1)) / base)
    s *= np.minimum(t / 0.002, 1); n = int(0.01 * SR)
    s[:n] += hp(rng.standard_normal(n)) * np.exp(-np.arange(n) / (0.002 * SR)) * 0.15
    return s * vel * 0.3


def balafon(f, vel=1.0):
    t = tt(0.8); s = np.zeros_like(t); sc = (440 / f) ** 0.5
    for r, a, d in ((1, 1, .32), (3.93, .32, .1), (9.1, .1, .035)):
        s += a * np.sin(2 * np.pi * f * r * t) * np.exp(-t / (d * sc))
    buzz = np.convolve(rng.standard_normal(len(t)), np.ones(30) / 30, "same")
    s += 0.28 * buzz * np.sin(2 * np.pi * f * t) * np.exp(-t / 0.1)
    n = int(0.004 * SR); s[:n] += hp(rng.standard_normal(n)) * 0.3
    return s * np.minimum(t / 0.001, 1) * vel * 0.3


def flute(f, dur, vel=1.0):
    t = tt(dur + 0.15)
    vib = 1 + 0.005 * np.sin(2 * np.pi * 5.3 * t) * np.clip((t - 0.2) / 0.3, 0, 1)
    ph = 2 * np.pi * np.cumsum(f * vib) / SR
    s = np.sin(ph) + 0.22 * np.sin(2 * ph) + 0.07 * np.sin(3 * ph)
    s += 0.09 * hp(np.convolve(rng.standard_normal(len(t)), np.ones(4) / 4, "same"))
    return s * np.clip(t / 0.07, 0, 1) * np.clip((dur + 0.15 - t) / 0.15, 0, 1) * vel * 0.2


def drum(f0, f1, decay, vel, noise=0.15):        # doundoun / sangban / kenkeni / djembé basse
    t = tt(decay * 4)
    s = np.sin(sweep(f0, f1, 0.03, decay * 4)) * np.exp(-t / decay)
    s += noise * hp(rng.standard_normal(len(t))) * np.exp(-t / 0.008)
    return s * vel


def bell(vel=1.0, f=1480):                       # cloche en fer (kenken)
    t = tt(0.4); s = sum(a * np.sin(2 * np.pi * f * r * t) * np.exp(-t / d) for r, a, d in ((1, 1, .09), (2.71, .5, .05), (5.2, .25, .02)))
    return s * vel * 0.05


def slap(vel=1.0):
    t = tt(0.2)
    return (0.5 * np.sin(2 * np.pi * 430 * t) * np.exp(-t / 0.04) + 0.6 * hp(rng.standard_normal(len(t))) * np.exp(-t / 0.02)) * vel * 0.3


def shaker(vel=1.0):
    t = tt(0.1); return hp(hp(rng.standard_normal(len(t)))) * np.minimum(t / 0.005, 1) * np.exp(-t / 0.03) * vel * 0.03


def boom(vel=1.0):                                 # frappe de bande-annonce
    t = tt(3.0); s = np.sin(sweep(120, 38, 0.06, 3.0)) * np.exp(-t / 0.7)
    s += 0.5 * np.convolve(rng.standard_normal(len(t)), np.ones(40) / 40, "same") * np.exp(-t / 0.15)
    return np.tanh(1.6 * s) * vel * 0.55


def pad(notes, dur, vel=1.0, att=0.8):
    t = tt(dur + 1.2); s = np.zeros_like(t)
    for m in notes:
        for det in (-0.003, 0, 0.003):
            f = mtof(m) * (1 + det)
            for k in range(1, 16):
                if f * k > 8000: break
                s += np.sin(2 * np.pi * f * k * t + rng.uniform(0, 6.28)) * np.exp(-k / 3.0) / k
    return s * np.clip(t / att, 0, 1) * np.clip((dur + 1.2 - t) / 1.2, 0, 1) * vel * 0.03


def sub(f, dur, vel=1.0):
    t = tt(dur); return np.sin(2 * np.pi * f * t) * np.clip(t / 0.015, 0, 1) * np.clip((dur - t) / 0.06, 0, 1) * vel * 0.3


def arp(f, vel=1.0):
    t = tt(0.4); s = sum(np.sin(2 * np.pi * f * k * t) / k for k in (1, 3, 5, 7))
    return s * np.exp(-t / 0.1) * np.minimum(t / 0.002, 1) * vel * 0.07


def riser(d, vel=1.0):
    t = tt(d); return hp(rng.standard_normal(len(t))) * (t / d) ** 3 * vel * 0.06


# ---------- 1. ouverture : bande-annonce ----------
add(pad([38, 45, 50], start["intro"] + 0.5, 1.3, att=1.5), 0.0)                 # bourdon grave
add(sub(mtof(26), start["intro"], 0.6), 0.0, 0, 1, "dry")
for k in ("o1", "o2", "o3"):                                                     # une frappe par phrase
    add(boom(1.0), start[k] + OFFSET.get(k, 0.3) - 0.05, 0)
for i, m in enumerate([62, 66, 69, 74, 78, 81, 86, 90]):                          # kora qui s'élève
    for r in range(3):
        add(kora(mtof(m), 0.35 + 0.08 * i), 1.2 + i * 0.85 + r * 0.14, -0.4 + 0.1 * i)
add(riser(start["intro"] - 5.0, 1.2), 5.0)
TI = start["intro"]                                                              # « Voici… Écho Guinée »
add(boom(1.3), TI); add(bell(1.5, 1175), TI + 0.02, 0.2)
for i, m in enumerate([50, 57, 62, 66, 69, 74, 78]):
    add(kora(mtof(m), 0.9, 2.6), TI + i * 0.03, -0.3)
add(pad([62, 66, 69], plan["intro"], 1.0), TI)

# ---------- 2. groove mandingue pendant le parcours ----------
BEAT = 0.545; STEP = BEAT / 3; BAR = 12 * STEP                                    # 110 BPM, 12/8
PROG = ["D", "G", "A", "G"]
CH = {"D": [50, 57, 62, 66, 69, 74], "G": [43, 50, 55, 59, 62, 67], "A": [45, 52, 57, 61, 64, 69]}
PADS = {"D": [62, 66, 69], "G": [59, 62, 67], "A": [61, 64, 69]}
ROOT = {"D": 38, "G": 31, "A": 33}
KORA = [0, 4, 2, 5, 1, 4, 0, 4, 3, 5, 2, 4]
RIFF = {  # mélodie originale de balafon (pas, note)
    "D": [(0, 74), (2, 78), (3, 81), (5, 78), (6, 76), (8, 74), (9, 71), (11, 74)],
    "G": [(0, 74), (2, 79), (3, 83), (5, 79), (6, 78), (8, 76), (9, 74), (11, 71)],
    "A": [(0, 76), (2, 81), (3, 85), (5, 81), (6, 78), (8, 76), (9, 73), (11, 76)],
    "G2": [(0, 74), (2, 79), (3, 83), (5, 81), (6, 79), (8, 78), (9, 76), (11, 78)]}
n_bars = int((TOTAL - T_WALK) / BAR) + 1
FINAL_BAR = int((V_END + 0.15 - T_WALK) / BAR) + 1                               # mesure de reprise après le slogan
for b in range(n_bars):
    t0 = T_WALK + b * BAR
    if t0 >= TOTAL: break
    c = PROG[b % 4]; full = b >= 12; tag = b >= FINAL_BAR
    if b == FINAL_BAR + 1:                                                       # dernière frappe, accord tenu
        add(boom(1.2), t0); add(sub(mtof(38), 2.5, 1.0), t0, 0, 1, "dry"); add(bell(1.4, 1175), t0)
        for i, m in enumerate([50, 57, 62, 66, 69, 74, 78, 81]):
            add(kora(mtof(m), 1.0, 3.0), t0 + i * 0.03, -0.3)
        for m in (74, 81, 86): add(balafon(mtof(m), 1.0), t0 + 0.01, 0.4)
        add(flute(mtof(86), 2.2, 0.9), t0, 0.1); add(pad([62, 66, 69, 74], 1.6, 1.4), t0)
        break
    add(pad(PADS[c], BAR, 0.8 + 0.4 * tag), t0)
    for s, idx in enumerate(KORA):
        add(kora(mtof(CH[c][idx]), (0.75 if s % 3 == 0 else 0.6) * rng.uniform(.9, 1.05)), t0 + s * STEP + rng.uniform(0, .005), -0.35)
    riff = RIFF["G2" if (c == "G" and b % 4 == 3) else c]
    for s, m in riff:
        if b < 2 and s % 3: continue                                             # entrée progressive
        add(balafon(mtof(m), 0.85 + 0.25 * tag), t0 + s * STEP, 0.35)
    # percussions : doundounba, sangban, kenkeni + cloches, djembé, shaker
    for s in (0, 3, 6, 9): add(bell(1.0 if s == 0 else 0.7), t0 + s * STEP, 0.5, 1, "dry")
    for s in (0, 9): add(drum(95, 62, 0.22, 0.5), t0 + s * STEP, -0.1, 1, "dry")
    for s in (4, 7): add(drum(150, 112, 0.14, 0.35), t0 + s * STEP, 0.1, 1, "dry")
    for s in (2, 5, 8, 11): add(drum(230, 185, 0.08, 0.22), t0 + s * STEP, 0.25, 1, "dry")
    if b >= 2:
        for s in range(12): add(shaker(1.0 if s % 3 == 0 else 0.55), t0 + s * STEP, 0.6 if s % 2 else 0.2, 1, "dry")
        for s in (5, 11): add(slap(0.6 + 0.3 * tag), t0 + s * STEP, -0.2, 1, "dry")
        add(sub(mtof(ROOT[c]), BAR / 2 - 0.05, 0.9), t0, 0, 1, "dry"); add(sub(mtof(ROOT[c]), BAR / 2 - 0.05, 0.7), t0 + BAR / 2, 0, 1, "dry")
    if full:
        for s in range(12):
            add(arp(mtof(CH[c][2:][s % 4] + 12), 0.8 if s % 3 == 0 else 0.5), t0 + s * STEP, 0.5 if s % 2 else -0.5, 1, "echo")
    if tag:  # la musique reprend de l'ampleur : flûte en tête
        for s, m, d in ((0, 81, 3), (3, 78, 3), (6, 81, 3), (9, 86, 3)):
            add(flute(mtof(m), d * STEP * 0.95, 1.0), t0 + s * STEP, 0.1)
    if b == FINAL_BAR - 1:
        add(riser(BAR, 1.0), t0)


# ---------- effets ----------
def fftconv(x, h):
    n = 1 << int(np.ceil(np.log2(len(x) + len(h))))
    return np.fft.irfft(np.fft.rfft(x, n) * np.fft.rfft(h, n), n)[: len(x)]


mix = np.zeros((N, 2)); irt = tt(2.6)
for ch in range(2):
    ir = rng.standard_normal(len(irt)) * np.exp(-irt / 0.6); ir = np.convolve(ir, np.ones(6) / 6, "same"); ir /= np.sqrt((ir ** 2).sum())
    e = music["echo"][:, ch]; d = int((0.41 if ch else 0.545) * SR)
    echo = np.zeros(N); echo[d:] += e[:-d] * 0.35; echo[2 * d:] += e[:-2 * d] * 0.15
    mix[:, ch] = music["dry"][:, ch] + music["rev"][:, ch] + e + echo + fftconv(music["rev"][:, ch] + echo, ir) * 0.3
mix = np.tanh(mix / np.abs(mix).max() * 1.3) / np.tanh(1.3)

# ---------- niveaux : la voix d'abord ----------
tline = np.arange(N) / SR
level = np.interp(tline, [0, T_WALK - 0.5, T_WALK + 1.0, V_END, V_END + 0.4, TOTAL], [1.25, 1.25, 0.5, 0.5, 1.6, 1.6])
hop = SR // 100                                                                 # suiveur d'enveloppe (10 ms)
fr = np.sqrt(np.add.reduceat(voice ** 2, np.arange(0, N, hop)) / hop)
speak = np.clip((20 * np.log10(fr + 1e-9) + 45) / 15, 0, 1)                      # 0 = silence, 1 = parole
sm = np.zeros_like(speak); a_att, a_rel = 1 - np.exp(-1 / 3), 1 - np.exp(-1 / 45)  # attaque 30 ms, relâche 450 ms
for i in range(len(speak)):
    p = sm[i - 1] if i else 0; sm[i] = p + (a_att if speak[i] > p else a_rel) * (speak[i] - p)
depth_db = np.where(tline < T_WALK, 7, np.where(tline > T_OUT, 8, 15))          # ouverture/fin : plus cinéma
duck = 10 ** (-np.repeat(sm, hop)[:N] * depth_db / 20)
music_out = mix * (level * duck * 1.0)[:, None]
fade = int(0.5 * SR); music_out[-fade:] *= np.linspace(1, 0, fade)[:, None] ** 2
voice_gain = 0.9 / np.abs(voice).max()
out = music_out + (voice * voice_gain)[:, None]
ab = np.abs(out); out = np.where(ab < 0.8, out, np.sign(out) * (0.8 + 0.18 * np.tanh((ab - 0.8) / 0.18)))  # limiteur doux, crête < 0,98

db = lambda x: 20 * np.log10(np.sqrt((x ** 2).mean()) + 1e-12)
mask = np.repeat(speak > 0.7, hop)[:N]
for name, m in (("ouverture", (tline < T_WALK)), ("parcours", (tline >= T_WALK) & (tline < T_OUT)), ("final", tline >= T_OUT)):
    sp = m & mask
    print(f"{name:9s} voix {db(voice[sp] * voice_gain):6.1f} dB | musique sous la voix {db(music_out[sp].mean(1)):6.1f} dB"
          f" | musique seule (pauses) {db(music_out[m & ~mask].mean(1)):6.1f} dB")
with wave.open(sys.argv[2], "wb") as w:
    w.setnchannels(2); w.setsampwidth(2); w.setframerate(SR)
    w.writeframes((np.clip(out, -1, 1) * 32767).astype("<i2").tobytes())
with wave.open(sys.argv[2].replace(".wav", "-musique.wav"), "wb") as w:
    w.setnchannels(2); w.setsampwidth(2); w.setframerate(SR)
    w.writeframes((np.clip(mix * np.interp(tline, [TOTAL - 0.5, TOTAL], [1, 0])[:, None] * 0.9, -1, 1) * 32767).astype("<i2").tobytes())
print(f"durée {TOTAL:.2f} s · parcours dès {T_WALK:.2f} s · fin du slogan {V_END:.2f} s · reprise mesure {FINAL_BAR}")
