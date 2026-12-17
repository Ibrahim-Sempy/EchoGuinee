"""Qualité du jeu de données à l'export : découpes par locuteur, quasi-doublons, fiche de données.

Porté de la logique Echo Guinée (echo_logique/lib/export_checks.dart et datasheet.dart, branche
logique-echo), avec les mêmes règles et les mêmes seuils, pour que les deux outils donnent les mêmes
découpes pour les mêmes locuteurs.
"""
from __future__ import annotations

import hashlib
import io
import json
import re
import sys
import wave
from array import array
from collections import defaultdict

NEAR_DUPLICATE_DISTANCE = 0.02  # écart moyen d'enveloppe en dessous duquel deux prises sont « la même »
NEAR_DUPLICATE_DURATION_S = 0.05
NEAR_DUPLICATE_ZCR = 0.5  # écart moyen de passages par zéro (par trame de 10 ms) : distingue deux hauteurs de voix
MAX_CLIPPING_RATIO = 0.005  # au-delà de 0,5 % d'échantillons saturés, la prise est écartée
SPLITS = ("train", "validation", "test")


def speaker_hash(speaker: str) -> str:
    """Identifiant stable et non réversible d'un locuteur (même formule que l'app Echo Guinée)."""
    return hashlib.sha256(f"echo-guinee-speaker:{speaker}".encode()).hexdigest()[:12]


def assign_splits(speakers) -> dict[str, str]:
    """Découpes train / validation / test PAR locuteur : une voix n'est jamais dans deux découpes.

    - 10 locuteurs ou plus : hash stable, environ 80 % / 10 % / 10 % ;
    - 3 à 9 : triés par hash, le dernier en test, l'avant-dernier en validation ;
    - 1 ou 2 : tout en train (aucune évaluation honnête possible).
    """
    ordered = sorted(set(speakers), key=speaker_hash)
    if len(ordered) < 3:
        return {s: "train" for s in ordered}
    if len(ordered) < 10:
        last = len(ordered) - 1
        return {s: "test" if i == last else "validation" if i == last - 1 else "train" for i, s in enumerate(ordered)}
    out = {}
    for s in ordered:
        n = int(speaker_hash(s)[:8], 16) % 100
        out[s] = "train" if n < 80 else "validation" if n < 90 else "test"
    return out


def text_type(fr: str) -> str:
    """« phrase » si au moins 3 mots ou une ponctuation finale, sinon « mot »."""
    t = (fr or "").strip()
    return "phrase" if len(t.split()) >= 3 or re.search(r"[.?!…]$", t) else "mot"


def envelope(wav_bytes: bytes, bins: int = 100) -> tuple[list[float], float, list[float]] | None:
    """Enveloppe normalisée (pics par trames de 10 ms), durée et passages par zéro par trame ;
    None si le fichier est illisible. Le second critère s'ajoute à la règle d'origine : deux sons de même
    durée et de même intensité mais de hauteur différente ne sont pas des doublons."""
    try:
        with wave.open(io.BytesIO(wav_bytes)) as w:
            rate, width, ch = w.getframerate(), w.getsampwidth(), w.getnchannels()
            raw = w.readframes(w.getnframes())
    except (wave.Error, EOFError):
        return None
    if width != 2 or ch != 1 or not raw:
        return None
    a = array("h")
    a.frombytes(raw[: len(raw) // 2 * 2])
    if sys.byteorder == "big":
        a.byteswap()
    step = max(1, rate // 100)
    starts = range(0, len(a) - step + 1, step)
    peaks = [max((abs(x) for x in a[i : i + step]), default=0) / 32768 for i in starts]
    if not peaks:
        return None
    zcr = [sum(1 for j in range(i + 1, i + step) if (a[j - 1] < 0) != (a[j] < 0)) for i in starts]
    top = max(peaks) or 1.0
    pick = [i * len(peaks) // bins for i in range(bins)]
    return [peaks[k] / top for k in pick], len(a) / rate, [float(zcr[k]) for k in pick]


def near_duplicate_of(env, kept: dict) -> str | None:
    """Renvoie l'id_son d'une prise déjà retenue presque identique (même durée, même enveloppe, même hauteur)."""
    e, d, z = env
    for other_id, (oe, od, oz) in kept.items():
        if (abs(od - d) < NEAR_DUPLICATE_DURATION_S
                and sum(abs(x - y) for x, y in zip(e, oe)) / len(e) < NEAR_DUPLICATE_DISTANCE
                and sum(abs(x - y) for x, y in zip(z, oz)) / len(z) < NEAR_DUPLICATE_ZCR):
            return other_id
    return None


def build_stats(takes: list[dict], excluded: list[dict], generated_at: str) -> dict:
    """takes : {id_son, langue, locuteur, decoupe, type_texte, domaine, phrase_fr, duree_s}."""
    def group(key):
        out, voices = {}, defaultdict(set)
        for t in takes:
            k = str(key(t) or "non renseigné")
            g = out.setdefault(k, {"prises": 0, "secondes": 0.0})
            g["prises"] += 1
            g["secondes"] = round(g["secondes"] + (t["duree_s"] or 0), 2)
            voices[k].add(speaker_hash(t["locuteur"]))
        for k in out:
            out[k]["locuteurs"] = len(voices[k])
        return dict(sorted(out.items()))

    refs = defaultdict(lambda: {"prises": 0, "voix": set()})
    for t in takes:
        r = refs[(t["langue"], t["phrase_fr"], t["type_texte"])]
        r["prises"] += 1
        r["voix"].add(speaker_hash(t["locuteur"]))
    return {
        "date": generated_at,
        "prises": len(takes),
        "locuteurs": len({t["locuteur"] for t in takes}),
        "secondes": round(sum(t["duree_s"] or 0 for t in takes), 2),
        "par_decoupe": group(lambda t: t["decoupe"]),
        "par_langue": group(lambda t: t["langue"]),
        "par_domaine": group(lambda t: t["domaine"]),
        "par_type": group(lambda t: t["type_texte"]),
        "par_reference": [
            {"langue": lang, "phrase_fr": fr, "type": typ, "prises": r["prises"], "voix_distinctes": len(r["voix"])}
            for (lang, fr, typ), r in sorted(refs.items(), key=lambda kv: (kv[0][0] or "", kv[0][1] or ""))
        ],
        "prises_exclues": len(excluded),
    }


def datasheet(stats: dict, excluded: list[dict], purpose: str, licence: str) -> str:
    def table(title, g):
        rows = "".join(f"| {k} | {v['prises']} | {v['locuteurs']} | {v['secondes']} |\n" for k, v in g.items())
        return f"\n### {title}\n\n| Groupe | Prises | Locuteurs | Durée (s) |\n|---|---|---|---|\n{rows}"

    refs = "".join(
        f"| {r['langue']} | {str(r['phrase_fr'] or '').replace('|', '/')} | {r['type']} | {r['prises']} | {r['voix_distinctes']} |\n"
        for r in stats["par_reference"])
    reasons = "\n".join(f"- {e['id_son']} : {' ; '.join(e['raisons'])}" for e in excluded) or "Aucune."
    return f"""# Fiche de données — EchoGuinée

- Date d'export : {stats['date']}
- Usage autorisé : {purpose} · Licence : {licence}
- Prises : {stats['prises']} · Locuteurs : {stats['locuteurs']} · Durée : {stats['secondes']:.1f} s
- Prises écartées par les contrôles : {stats['prises_exclues']} (détail plus bas et dans rapport_conformite.json)

## Découpes (splits/)

Découpes par locuteur : une même voix n'apparaît jamais dans deux découpes. Avec 10 locuteurs ou plus,
l'affectation vient d'un hash stable du locuteur (environ 80 % / 10 % / 10 %). Avec 3 à 9 locuteurs, le
dernier locuteur (trié par hash) va en test et l'avant-dernier en validation. Avec moins de 3 locuteurs,
tout est en train : aucune évaluation fiable n'est possible.
{table('Par découpe', stats['par_decoupe'])}{table('Par langue', stats['par_langue'])}{table('Par domaine', stats['par_domaine'])}{table('Mots isolés / phrases', stats['par_type'])}
## Prises et voix distinctes par référence

| Langue | Texte français | Type | Prises | Voix distinctes |
|---|---|---|---|---|
{refs}
## Contrôles appliqués

Consentement actif couvrant l'usage, empreinte SHA-256 intacte, WAV 16 kHz mono 16 bits de 2 à 20 s,
voix détectée, saturation sous {MAX_CLIPPING_RATIO:.1%}, pas de doublon exact ni de quasi-doublon
(même durée à {NEAR_DUPLICATE_DURATION_S} s près, même enveloppe et même hauteur), identifiants au format officiel.

## Limites connues

- Aucune vérification automatique de la langue réellement parlée : les contrôles portent sur le signal.
- Genre, âge et région sont déclarés par les contributeurs ; un champ vide signifie « non déclaré ».
- Un autre pseudonyme ne prouve pas une autre personne.
- Peu d'heures par langue : adapté à des commandes et mots isolés, ou à l'ajustement d'un modèle existant.

## Prises écartées

{reasons}
"""


def stats_json(stats: dict) -> str:
    return json.dumps(stats, ensure_ascii=False, indent=2)
