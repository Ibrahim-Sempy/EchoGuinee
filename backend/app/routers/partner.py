"""API partenaire : accès en lecture aux expressions validées, par intention et par langue.

N'expose que des enregistrements validés dont le consentement actif autorise l'usage
« products » (développement de services numériques). Aucune donnée de locuteur n'est exposée.
"""
from fastapi import APIRouter, Depends, HTTPException, Query
from sqlalchemy import select
from sqlalchemy.orm import Session

from ..db import get_db
from ..models import Intent, Language, Recording
from ..security import partner_client

router = APIRouter(prefix="/partner/v1", tags=["API partenaire"])


def _scope(client, scope: str):
    _, tok = client
    if scope not in (tok.scopes or []):
        raise HTTPException(403, f"Portée « {scope} » non accordée à cette clé.")


@router.get("/intents", summary="Intentions disponibles et volume d'expressions validées")
def intents(domain: str | None = None, client=Depends(partner_client), db: Session = Depends(get_db)):
    _scope(client, "intents:read")
    q = select(Intent).order_by(Intent.code)
    if domain:
        q = q.where(Intent.domain == domain)
    return [{"code": i.code, "domain": i.domain, "label_fr": i.label_fr, "parameters": i.parameters}
            for i in db.scalars(q)]


@router.get("/intents/{code}/expressions", summary="Expressions validées pour une intention (ex. ACHAT_PASS_INTERNET)")
def expressions(code: str, lang: str = Query(..., description="Code ISO 639-3 : fuf, sus, emk…"),
                limit: int = Query(50, le=500), client=Depends(partner_client), db: Session = Depends(get_db)):
    _scope(client, "intents:read")
    intent = db.scalar(select(Intent).where(Intent.code == code))
    if not intent:
        raise HTTPException(404, "Intention inconnue.")
    language = db.scalar(select(Language).where(Language.iso_code == lang))
    if not language:
        raise HTTPException(404, "Langue inconnue.")
    recs = db.scalars(select(Recording).where(Recording.status == "validated",
                                              Recording.language_id == language.id)
                      .order_by(Recording.received_at)).unique()
    out = []
    for r in recs:
        a = r.current_annotation
        if not a or a.intent_id != intent.id:
            continue
        if not r.consent.is_active or "products" not in (r.consent.uses or []):
            continue
        out.append({"expression_id": r.code, "language": lang, "text": a.transcription,
                    "meaning_fr": a.translation_fr, "params": a.params or {}, "duration_s": r.duration_s})
        if len(out) >= limit:
            break
    return {"intent": intent.code, "language": lang, "count": len(out), "expressions": out,
            "notice": "Données linguistiques uniquement. EchoGuinée n'exécute aucune transaction."}
