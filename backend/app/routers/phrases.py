"""Préécoute interne, sans créer de nouvelle contribution."""
import hashlib
import io
import re
import unicodedata
import wave

from fastapi import APIRouter, Depends, HTTPException, Response
from pydantic import BaseModel, Field
from sqlalchemy import select
from sqlalchemy.orm import Session

from ..db import get_db
from ..models import Language, Recording
from ..security import require_roles
from ..storage import get_storage

router = APIRouter(prefix="/review", tags=["Annotation et validation"])


class Phrase(BaseModel):
    language: str = Field(min_length=3, max_length=16)
    text: str = Field(min_length=1, max_length=512)
    french: bool = False
    mix: bool = False


def words(text, french):
    text = unicodedata.normalize("NFC", text or "").replace("’", "'")
    if french:
        text = text.casefold()
    return tuple(re.findall(r"[^\W_]+(?:['-][^\W_]+)*", text))


def plan(query, recordings):
    """Chemin complet le plus court, en privilégiant un seul locuteur."""
    tokens = words(query.text, query.french)
    if not 1 <= len(tokens) <= 64:
        return []
    groups, combined = {}, {}
    for rec in recordings:
        ann = rec.current_annotation
        if not ann or not ann.transcription:
            continue
        key = words(ann.translation_fr if query.french else ann.transcription, query.french)
        if key and key[0] in tokens and len(key) <= len(tokens):
            groups.setdefault(rec.speaker_id, {}).setdefault(key, rec)
            combined.setdefault(key, rec)

    def solve(index):
        paths = {len(tokens): []}
        for i in reversed(range(len(tokens))):
            for end in range(len(tokens), i, -1):
                rec = index.get(tokens[i:end])
                if rec and end in paths and (i not in paths or len(paths[i]) > len(paths[end])+1):
                    paths[i] = [rec, *paths[end]]
        return paths.get(0, [])

    best = min(filter(bool, map(solve, groups.values())), key=len, default=[])
    return best or (solve(combined) if query.mix else [])


def render(records):
    data = bytearray()
    cache = {}
    for rec in records:
        if rec.id not in cache:
            raw = get_storage().get(rec.storage_key)
            if hashlib.sha256(raw).hexdigest() != rec.sha256:
                raise ValueError("empreinte")
            with wave.open(io.BytesIO(raw)) as src:
                if src.getparams()[:3] != (1, 2, 16000):
                    raise ValueError("format")
                ann = rec.current_annotation
                start = ann.speech_start_s if ann.speech_start_s is not None else rec.speech_start_s
                end = ann.speech_end_s if ann.speech_end_s is not None else rec.speech_end_s
                a = round((start or 0)*16000)
                b = round(end*16000) if end is not None else src.getnframes()
                if not 0 <= a < b <= src.getnframes():
                    raise ValueError("bornes")
                src.setpos(a)
                clip = src.readframes(b-a)
                if len(clip) != 2*(b-a):
                    raise ValueError("troncature")
                cache[rec.id] = clip
        if data:
            data.extend(bytes(3200))
        data.extend(cache[rec.id])
        if len(data) > 120*32000:
            raise HTTPException(422, "Phrase trop longue.")
    out = io.BytesIO()
    with wave.open(out, "wb") as dst:
        dst.setparams((1, 2, 16000, 0, "NONE", ""))
        dst.writeframes(data)
    return out.getvalue()


@router.post("/compose", response_class=Response)
def compose(query: Phrase, user=Depends(require_roles("annotator", "validator", "admin")),
            db: Session = Depends(get_db)):
    candidates = db.scalars(select(Recording).join(Language, Recording.language_id == Language.id)
                            .where(Language.iso_code == query.language, Recording.status == "validated")
                            .order_by(Recording.code)).unique()
    records = plan(query, (r for r in candidates if r.consent.is_active and
                            "research" in (r.consent.uses or []) and r.consent.speaker_id == r.speaker_id))
    if not records:
        raise HTTPException(404, "Phrase sans couverture audio complète.")
    try:
        wav = render(records)
    except (ValueError, OSError, EOFError, wave.Error) as exc:
        raise HTTPException(409, "Prise absente ou incohérente.") from exc
    return Response(wav, media_type="audio/wav", headers={
        "Cache-Control": "private, no-store", "X-Echo-Segments": str(len(records)),
        "X-Echo-Voices": str(len({r.speaker_id for r in records}))})
