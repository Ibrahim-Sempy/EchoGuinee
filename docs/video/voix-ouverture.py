# Nouvelles voix : ouverture « bande-annonce », phrase base de données, slogan final.
import asyncio, subprocess, sys, wave, json
import edge_tts

FF = sys.argv[1]
TRIM = "silenceremove=start_periods=1:start_threshold=-45dB,areverse,silenceremove=start_periods=1:start_threshold=-45dB,areverse"
# Voix de bande-annonce : plus grave, plus lente, compressée, légère saturation et un peu d'espace.
TRAILER = (TRIM + ",highpass=f=75,equalizer=f=170:t=q:w=1:g=4,equalizer=f=2800:t=q:w=1.4:g=3,"
           "acompressor=threshold=-22dB:ratio=4:attack=4:release=140:makeup=5,asoftclip=type=tanh:threshold=0.85")
LINES = [  # clé, texte, voix, débit, hauteur, filtres
    ("o1", "Chaque langue porte une mémoire.", "fr-FR-DeniseNeural", "-6%", "-14Hz", TRAILER),
    ("o2", "Chaque voix porte un peuple.", "fr-FR-DeniseNeural", "-6%", "-14Hz", TRAILER),
    ("o3", "Demain, l'intelligence artificielle devra les entendre.", "fr-FR-DeniseNeural", "-4%", "-14Hz", TRAILER),
    ("intro", "Voici… Écho Guinée.", "fr-FR-DeniseNeural", "-12%", "-16Hz", TRAILER),
    ("db", "Données : SQLite, puis PostgreSQL.", "fr-FR-DeniseNeural", "+14%", "+0Hz", TRIM),
    ("outro", "Nos langues. Nos voix. Notre avenir.", "fr-FR-DeniseNeural", "-8%", "-14Hz", TRAILER),
]


async def main():
    d = json.load(open("durees.json", encoding="utf-8"))
    for key, text, voice, rate, pitch, af in LINES:
        await edge_tts.Communicate(text, voice, rate=rate, pitch=pitch).save(f"{key}.mp3")
        subprocess.run([FF, "-loglevel", "error", "-y", "-i", f"{key}.mp3", "-af", af, "-ar", "48000", "-ac", "1", f"{key}.wav"], check=True)
        with wave.open(f"{key}.wav") as w:
            d[key] = w.getnframes() / w.getframerate()
        print(f"{key:6s} {d[key]:.2f} s  {text}")
    json.dump(d, open("durees.json", "w"), indent=1)

asyncio.run(main())
