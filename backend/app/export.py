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

SCHEMA_PATH = Path(__file__).with_name("export_schema.json")


def load_schema() -> dict:
    return json.loads(SCHEMA_PATH.read_text(encoding="utf-8"))


def _fmt(value) -> str:
    if value is None:
        return ""
    if isinstance(value, float):
        return f"{value:.3f}"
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
        "consent.id": str(rec.consent_id),
    }
    if source not in table:
        raise KeyError(f"Source inconnue dans export_schema.json : {source}")
    return table[source]


@dataclass
class ExportResult:
    rows: list[dict] = field(default_factory=list)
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


def build_export(db: Session, purpose: str, languages: list[str] | None = None, load_audio: bool = True) -> ExportResult:
    s = get_settings()
    schema = load_schema()
    audio_dir = schema["audio_dir"]
    required = set(schema["required"])
    storage = get_storage()
    res = ExportResult()

    q = select(Recording).where(Recording.status == "validated").order_by(Recording.received_at)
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
        row = {c["name"]: _fmt(_value(c["source"], rec, variant, audio_dir)) for c in schema["columns"]}
        missing = sorted(k for k in required if k in row and not row[k].strip())
        if missing:
            reasons.append("champs obligatoires vides : " + ", ".join(missing))
        if reasons:
            res.excluded.append({"id_son": rec.code, "raisons": reasons})
            continue
        res.rows.append(row)
        res.included.append(rec)
        if load_audio and data is not None:
            res.audio[f"{audio_dir}/{rec.code}.wav"] = data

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
    writer = csv.DictWriter(csv_buf, fieldnames=columns, lineterminator="\n")
    writer.writeheader()
    writer.writerows(res.rows)

    readme = (
        "# Corpus EchoGuinée\n\n"
        f"Usage autorisé : {purpose}\n"
        f"Enregistrements : {len(res.rows)} (validés par un humain distinct du contributeur et de l'annotateur)\n"
        "Format audio : WAV PCM 16 bits, 16 kHz, mono, une phrase par fichier, 2 à 20 s.\n"
        "Un champ vide signifie « information non déclarée » : aucune valeur n'est inventée.\n"
        "Les preuves de consentement ne figurent pas dans cette archive ; id_consentement est une référence opaque.\n"
        "Les voix sont potentiellement identifiantes : ne pas redistribuer hors du cadre autorisé.\n"
    )
    out = io.BytesIO()
    with zipfile.ZipFile(out, "w") as z:
        z.writestr(schema["csv_filename"], csv_buf.getvalue().encode("utf-8"), compress_type=zipfile.ZIP_DEFLATED)
        z.writestr("README.md", readme, compress_type=zipfile.ZIP_DEFLATED)
        z.writestr("rapport_conformite.json", json.dumps(res.report, ensure_ascii=False, indent=2),
                   compress_type=zipfile.ZIP_DEFLATED)
        for name, data in res.audio.items():
            z.writestr(name, data, compress_type=zipfile.ZIP_STORED)
    return out.getvalue()
