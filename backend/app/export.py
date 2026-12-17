"""Export du corpus WAV + CSV avec contrôle de conformité préalable.

Seuls les enregistrements validés, dont le consentement est actif et couvre l'usage demandé,
et dont le fichier audio est intact et conforme, sont exportés. Les preuves de consentement
ne sont jamais incluses : seule une référence opaque (id_consentement) figure dans le CSV.
"""
from __future__ import annotations

import csv
import hashlib
import io
import json
import re
import zipfile
from dataclasses import dataclass, field
from datetime import datetime, timezone
from pathlib import Path

from sqlalchemy import select
from sqlalchemy.orm import Session

from .audio import AudioError, inspect_wav
from .config import get_settings
from .models import Language, LanguageVariant, Recording
from .storage import get_storage
from .xlsx import write_xlsx
from . import dataset_quality as dq

SCHEMA_PATH = Path(__file__).with_name("export_schema.json")
PUBLIC_USE = "public_cc_by"  # usage « publication ouverte » : seule la licence CC BY 4.0 autorise la redistribution


def load_schema() -> dict:
    return json.loads(SCHEMA_PATH.read_text(encoding="utf-8"))


def _fmt(value, decimals: int = 3) -> str:
    if value is None:
        return ""
    if isinstance(value, float):
        return f"{value:.{decimals}f}"
    if isinstance(value, dict):
        return json.dumps(value, ensure_ascii=False, sort_keys=True) if value else ""
    if isinstance(value, datetime):
        return value.astimezone(timezone.utc).isoformat() if value.tzinfo else value.isoformat() + "Z"
    return str(value)


def _value(source: str, rec: Recording, variant: LanguageVariant | None, audio_dir: str):
    ann = rec.current_annotation
    sp = rec.speaker
    table = {
        "recording.code": rec.code,
        "recording.file": f"{audio_dir}/{rec.code}.wav",
        "recording.duration_s": rec.duration_s,
        "recording.mode": rec.mode,
        "recording.status": rec.status,
        "recording.received_at": rec.received_at,
        "language.iso": rec.language.iso_code,
        "variant.code": variant.code if variant else None,
        "annotation.transcription": ann.transcription if ann else None,
        "annotation.translation_fr": ann.translation_fr if ann else None,
        "annotation.speech_start_s": ann.speech_start_s if ann else rec.speech_start_s,
        "annotation.speech_end_s": ann.speech_end_s if ann else rec.speech_end_s,
        "annotation.intent": ann.intent.code if ann and ann.intent else None,
        "annotation.params": ann.params if ann else None,
        "speaker.code": sp.code,
        "speaker.gender": sp.gender,
        "speaker.age_band": sp.age_band,
        "speaker.region": sp.region,
        "prompt.domain": rec.prompt.domain if rec.prompt else None,
        # Phrase de référence en français lue par la personne (mode guidé uniquement : c'est bien ce qu'elle a dit).
        "prompt.sentence_fr": (rec.prompt.text_ref if rec.prompt and rec.prompt.kind == "sentence"
                               else (rec.prompt.params or {}).get("objet_fr") if rec.prompt and rec.prompt.kind == "image"
                               else None),
        "consent.id": str(rec.consent_id),
        # Licence : CC BY 4.0 uniquement si la personne l'a explicitement accepté (jamais déduit d'un ancien accord).
        "consent.licence": "CC BY 4.0" if PUBLIC_USE in (rec.consent.uses or []) else "usage restreint",
        # Calculés après le contrôle de toutes les prises (découpes par locuteur, type de texte)
        "computed.decoupe": None,
        "computed.type_texte": None,
    }
    if source not in table:
        raise KeyError(f"Source inconnue dans export_schema.json : {source}")
    return table[source]


def _format_errors(columns: list[dict], row: dict) -> list[str]:
    """Contrôle du format officiel, colonne par colonne (pattern ou liste de valeurs permises du schéma)."""
    bad = []
    for c in columns:
        v = row.get(c["name"], "")
        if "pattern" in c and v and not re.fullmatch(c["pattern"], v):
            bad.append(f"{c['name']} = « {v} »")
        elif "allowed" in c and v not in c["allowed"]:
            bad.append(f"{c['name']} = « {v} »")
    return bad


def _cell(col: dict, rec: Recording, variant: LanguageVariant | None, audio_dir: str) -> str:
    value = _value(col["source"], rec, variant, audio_dir)
    if (value is None or (isinstance(value, str) and not value.strip())) and col.get("fallback"):
        value = _value(col["fallback"], rec, variant, audio_dir)
    if "map" in col and value is not None:
        value = col["map"].get(str(value), value)
    return _fmt(value, col.get("decimals", 3))


@dataclass
class ExportResult:
    rows: list[dict] = field(default_factory=list)
    extra_rows: list[dict] = field(default_factory=list)
    included: list[Recording] = field(default_factory=list)
    excluded: list[dict] = field(default_factory=list)
    errors: list[str] = field(default_factory=list)
    audio: dict[str, bytes] = field(default_factory=dict)

    @property
    def report(self) -> dict:
        return {
            "generated_at": datetime.now(timezone.utc).isoformat(),
            "included": len(self.included),
            "excluded": len(self.excluded),
            "excluded_details": self.excluded,
            "blocking_errors": self.errors,
            "conforme": not self.errors and len(self.included) > 0,
        }


def build_export(db: Session, purpose: str, languages: list[str] | None = None, load_audio: bool = True,
                 include_review: bool = False) -> ExportResult:
    """Validés seulement par défaut ; include_review ajoute les sons annotés pas encore validés (statut « à revoir »)."""
    s = get_settings()
    schema = load_schema()
    audio_dir = schema["audio_dir"]
    required = set(schema["required"])
    storage = get_storage()
    res = ExportResult()
    kept: dict = {}  # enveloppes des prises retenues (détection des quasi-doublons)

    statuses = ("validated", "annotated") if include_review else ("validated",)
    q = select(Recording).where(Recording.status.in_(statuses)).order_by(Recording.received_at)
    if languages:
        q = q.join(Language, Recording.language_id == Language.id).where(Language.iso_code.in_(languages))

    for rec in db.scalars(q).unique():
        reasons: list[str] = []
        if not rec.consent.is_active:
            reasons.append("consentement retiré")
        elif purpose not in (rec.consent.uses or []):
            reasons.append(f"usage « {purpose} » non autorisé par le consentement")
        data = None
        if not reasons:
            if not storage.exists(rec.storage_key):
                reasons.append("fichier audio manquant")
            else:
                data = storage.get(rec.storage_key)
                if hashlib.sha256(data).hexdigest() != rec.sha256:
                    reasons.append("empreinte SHA-256 différente (fichier altéré)")
                else:
                    try:
                        inspect_wav(data, expected_rate=s.audio_sample_rate, expected_channels=s.audio_channels,
                                    expected_width=s.audio_sample_width, min_s=s.audio_min_s, max_s=s.audio_max_s)
                    except AudioError as exc:
                        reasons.append(f"audio non conforme : {exc}")
        variant = db.get(LanguageVariant, rec.variant_id) if rec.variant_id else None
        row = {c["name"]: _cell(c, rec, variant, audio_dir) for c in schema["columns"]}
        missing = sorted(k for k in required if k in row and not row[k].strip())
        if missing:
            reasons.append("champs obligatoires vides : " + ", ".join(missing))
        clip = (rec.quality or {}).get("clipping_ratio") or 0
        if not reasons and clip > dq.MAX_CLIPPING_RATIO:
            reasons.append(f"saturation ({clip:.2%} des échantillons)")
        env = dq.envelope(data) if data is not None and not reasons else None
        twin = dq.near_duplicate_of(env, kept) if env else None
        if twin:
            reasons.append(f"quasi-doublon de {twin}")
        bad = _format_errors(schema["columns"], row)
        if bad:
            reasons.append("hors format officiel : " + ", ".join(bad))
        if not missing and row.get("debut_s") and row.get("fin_s") and float(row["fin_s"]) <= float(row["debut_s"]):
            reasons.append("fin_s doit être après debut_s")
        if reasons:
            res.excluded.append({"id_son": rec.code, "raisons": reasons})
            continue
        res.rows.append(row)
        res.extra_rows.append({c["name"]: _cell(c, rec, variant, audio_dir) for c in schema.get("extra_columns", [])})
        res.included.append(rec)
        if env:
            kept[rec.code] = env
        if load_audio and data is not None:
            res.audio[f"{audio_dir}/{rec.code}.wav"] = data

    # Découpes par locuteur et type de texte (mot isolé / phrase)
    splits = dq.assign_splits(r["locuteur"] for r in res.rows)
    for row, extra in zip(res.rows, res.extra_rows):
        extra["decoupe"] = splits[row["locuteur"]]
        extra["type_texte"] = dq.text_type(row["phrase_fr"])
    ids = [r.code for r in res.included]
    if len(ids) != len(set(ids)):
        res.errors.append("identifiants id_son en double")
    if not res.included:
        res.errors.append("aucun enregistrement exportable")
    return res


def write_zip(res: ExportResult, purpose: str) -> bytes:
    schema = load_schema()
    columns = [c["name"] for c in schema["columns"]]
    csv_buf = io.StringIO()
    # CSV standard (RFC 4180) : séparateur virgule, point décimal, fins de ligne CRLF, UTF-8 avec BOM pour
    # qu'Excel affiche correctement les accents (âge, région, validé).
    writer = csv.DictWriter(csv_buf, fieldnames=columns, lineterminator="\r\n")
    writer.writeheader()
    writer.writerows(res.rows)

    extra_cols = [c["name"] for c in schema.get("extra_columns", [])]
    extra_buf = io.StringIO()
    if extra_cols:
        w2 = csv.DictWriter(extra_buf, fieldnames=extra_cols, lineterminator="\r\n")
        w2.writeheader()
        w2.writerows(res.extra_rows)
    review = sum(1 for r in res.rows if r.get("statut") == "à revoir")
    public = purpose == PUBLIC_USE
    licence = "CC BY 4.0 (attribution : contributeurs et contributrices EchoGuinée)" if public else "usage restreint, non redistribuable"
    generated_at = datetime.now(timezone.utc).isoformat()
    takes = [{**row, "langue": ex.get("langue"), "domaine": ex.get("domaine"), "decoupe": ex.get("decoupe"),
              "type_texte": ex.get("type_texte"), "duree_s": rec.duration_s}
             for row, ex, rec in zip(res.rows, res.extra_rows, res.included, strict=True)]
    stats = dq.build_stats(takes, res.excluded, generated_at)

    readme = (
        "# Corpus EchoGuinée\n\n"
        f"Usage autorisé : {purpose}\n"
        f"Licence : {licence}\n"
        f"Enregistrements : {len(res.rows)} dont {len(res.rows) - review} « validé » (vérifiés par un humain distinct "
        f"du contributeur et de l'annotateur) et {review} « à revoir » (annotés, pas encore validés)\n"
        "donnees.csv : une ligne par son, colonnes du schéma officiel (id_son, fichier, phrase_fr, debut_s, fin_s, "
        "locuteur, genre, âge, région, statut).\n"
        "debut_s / fin_s : début et fin de la parole dans le fichier, en secondes (les silences sont ignorés).\n"
        "genre : F ou H (vide si non déclaré) ; âge : tranches 18–29, 30–49, 50+.\n"
        "Encodage : UTF-8 (avec BOM), séparateur virgule, point décimal.\n"
        "id_son : E suivi de 6 chiffres (E100041) ; fichier : audios/<id_son>.wav ; locuteur : L suivi de 4 chiffres (L1007).\n"
        "statut : « validé » ou « à revoir ».\n"
        "donnees.xlsx / metadonnees.xlsx : les mêmes tableaux, pour les ouvrir directement dans Excel.\n"
        "metadonnees.csv : informations complémentaires (langue, transcription, durée, intention…) reliées par id_son.\n"
        "Format audio : WAV PCM 16 bits, 16 kHz, mono, une phrase par fichier, 2 à 20 s.\n"
        "Un champ vide signifie « information non déclarée » : aucune valeur n'est inventée.\n"
        "Les preuves de consentement ne figurent pas dans cette archive ; id_consentement est une référence opaque.\n"
        "splits/train.csv, validation.csv, test.csv : découpes par locuteur (une voix n'est jamais dans deux découpes).\n"
        "datasheet.md et stats.json : fiche de données (contenu, répartition, contrôles, limites).\n"
        + ("Redistribution autorisée sous CC BY 4.0 : chaque personne a coché explicitement la publication ouverte.\n"
           if public else
           "Les voix sont potentiellement identifiantes : ne pas redistribuer hors du cadre autorisé.\n")
    )
    out = io.BytesIO()
    with zipfile.ZipFile(out, "w") as z:
        z.writestr(schema["csv_filename"], csv_buf.getvalue().encode("utf-8-sig"), compress_type=zipfile.ZIP_DEFLATED)
        z.writestr(schema["xlsx_filename"], write_xlsx(columns, res.rows, "donnees", numeric={"debut_s": 2, "fin_s": 2}))
        if extra_cols:
            z.writestr(schema["extra_csv_filename"], extra_buf.getvalue().encode("utf-8-sig"), compress_type=zipfile.ZIP_DEFLATED)
            z.writestr(schema["extra_xlsx_filename"], write_xlsx(extra_cols, res.extra_rows, "metadonnees", numeric={"duree_s": 3}))
        translations = (
            json.dumps({**row, **extra, "sha256": rec.sha256,
                        "annotation_id": rec.current_annotation.id},
                       ensure_ascii=False)
            for row, extra, rec in zip(res.rows, res.extra_rows, res.included, strict=True)
            if rec.current_annotation
        )
        z.writestr("traductions.jsonl", "\n".join(translations) + "\n",
                   compress_type=zipfile.ZIP_DEFLATED)
        z.writestr("README.md", readme, compress_type=zipfile.ZIP_DEFLATED)
        for split in dq.SPLITS:
            buf = io.StringIO()
            w3 = csv.writer(buf, lineterminator="\r\n")
            w3.writerow(["id_son", "fichier"])
            w3.writerows([r["id_son"], r["fichier"]] for r, ex in zip(res.rows, res.extra_rows) if ex.get("decoupe") == split)
            z.writestr(f"splits/{split}.csv", buf.getvalue().encode("utf-8-sig"), compress_type=zipfile.ZIP_DEFLATED)
        z.writestr("datasheet.md", dq.datasheet(stats, res.excluded, purpose, licence), compress_type=zipfile.ZIP_DEFLATED)
        z.writestr("stats.json", dq.stats_json(stats), compress_type=zipfile.ZIP_DEFLATED)
        z.writestr("rapport_conformite.json", json.dumps(res.report, ensure_ascii=False, indent=2),
                   compress_type=zipfile.ZIP_DEFLATED)
        for name, data in res.audio.items():
            z.writestr(name, data, compress_type=zipfile.ZIP_STORED)
    return out.getvalue()
