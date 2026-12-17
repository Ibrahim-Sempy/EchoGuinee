from fastapi import APIRouter, Depends, HTTPException, Query, Response
from sqlalchemy import func, select
from sqlalchemy.orm import Session, selectinload

from .. import schemas
from ..db import get_db
from ..models import ConsentDocument, InstructionAudio, Intent, Language, MediaImage, Prompt, Recording, User
from ..security import current_user
from ..storage import get_storage

router = APIRouter(tags=["Catalogue"])


@router.get("/languages", response_model=list[schemas.LanguageOut],
            summary="Langues actives (configurables en base, sans modifier le code)")
def languages(db: Session = Depends(get_db)):
    return db.scalars(
        select(Language).where(Language.is_active.is_(True)).options(selectinload(Language.variants))
        .order_by(Language.sort_order, Language.name_fr)
    ).all()


@router.get("/intents", response_model=list[schemas.IntentOut])
def intents(domain: str | None = None, db: Session = Depends(get_db)):
    q = select(Intent).order_by(Intent.domain, Intent.code)
    if domain:
        q = q.where(Intent.domain == domain)
    return db.scalars(q).all()


def prompt_out(p: Prompt) -> schemas.PromptOut:
    img = None
    if p.image:
        img = schemas.ImageOut(id=p.image.id, concept=p.image.concept, alt_fr=p.image.alt_fr,
                               url=f"/api/v1/images/{p.image.id}")
    return schemas.PromptOut(id=p.id, kind=p.kind, domain=p.domain, text_ref=p.text_ref,
                             intent=p.intent.code if p.intent else None, params=p.params or {}, image=img)


@router.get("/prompts", response_model=list[schemas.PromptOut], summary="Consignes d'élicitation")
def prompts(kind: str | None = None, domain: str | None = None, limit: int = Query(50, le=200),
            db: Session = Depends(get_db)):
    order = (Prompt.image_id, Prompt.id) if kind == "image" else (Prompt.id,)  # image : décrire puis nommer l'objet
    q = select(Prompt).where(Prompt.is_active.is_(True)).order_by(*order).limit(limit)
    if kind:
        q = q.where(Prompt.kind == kind)
    if domain:
        q = q.where(Prompt.domain == domain)
    return [prompt_out(p) for p in db.scalars(q).unique()]


@router.get("/prompts/coverage", summary="Couverture des consignes dans une langue : voix distinctes, et les miennes")
def prompts_coverage(lang: str, user: User = Depends(current_user), db: Session = Depends(get_db)):
    """Sert à proposer d'abord les phrases qui ont le moins de voix (jeu de données équilibré).
    Compte les locuteurs distincts des prises non rejetées et non retirées."""
    language = db.scalar(select(Language).where(Language.iso_code == lang))
    if not language:
        raise HTTPException(404, "Langue inconnue.")
    live = (Recording.language_id == language.id, Recording.prompt_id.is_not(None),
            Recording.status.not_in(("rejected", "withdrawn")))
    voices = db.execute(select(Recording.prompt_id, func.count(func.distinct(Recording.speaker_id)))
                        .where(*live).group_by(Recording.prompt_id)).all()
    mine = db.scalars(select(Recording.prompt_id).where(*live, Recording.contributor_user_id == user.id).distinct()).all()
    return {"voices": {str(pid): n for pid, n in voices}, "mine": sorted(mine)}


@router.get("/images/{image_id}", response_class=Response, summary="Image d'élicitation")
def image(image_id: int, db: Session = Depends(get_db)):
    img = db.get(MediaImage, image_id)
    if not img:
        raise HTTPException(404, "Image introuvable.")
    data = get_storage().get(img.storage_key)
    media = "image/svg+xml" if img.storage_key.endswith(".svg") else "image/jpeg"
    return Response(data, media_type=media, headers={"Cache-Control": "public, max-age=86400"})


@router.get("/consent/current", response_model=schemas.ConsentDocumentOut)
def consent_current(db: Session = Depends(get_db)):
    doc = db.scalar(select(ConsentDocument).where(ConsentDocument.is_current.is_(True)))
    if not doc:
        raise HTTPException(503, "Aucun texte de consentement publié.")
    return doc


@router.get("/instructions/{key}", summary="Consigne audio préenregistrée dans une langue")
def instruction(key: str, lang: str, db: Session = Depends(get_db)):
    row = db.scalar(
        select(InstructionAudio).join(Language).where(InstructionAudio.key == key, Language.iso_code == lang)
    )
    if not row:
        raise HTTPException(404, "Pas encore de consigne audio pour cette langue.")
    return Response(get_storage().get(row.storage_key), media_type="audio/wav",
                    headers={"Cache-Control": "public, max-age=86400"})
