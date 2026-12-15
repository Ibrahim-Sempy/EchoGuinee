import uuid
from typing import Literal

from fastapi import APIRouter, Depends, HTTPException, Query
from sqlalchemy import select
from sqlalchemy.orm import Session

from .. import schemas
from ..db import get_db
from ..models import Annotation, Language, Recording, User, Validation
from ..security import require_roles
from ..services import intent_by_code, recording_out, reward_referral, settle_rewards

router = APIRouter(tags=["Annotation et validation"])


@router.get("/review/summary", summary="Où en est la chaîne annotation → validation, et pourquoi ma file peut être vide")
def summary(user: User = Depends(require_roles("annotator", "validator")), db: Session = Depends(get_db)):
    to_annotate = mine = for_me = 0
    for r in db.scalars(select(Recording).where(Recording.status.in_(("pending_annotation", "annotated")))).unique():
        if r.status == "pending_annotation":
            to_annotate += 1
        elif r.contributor_user_id == user.id or (r.current_annotation and r.current_annotation.author_user_id == user.id):
            mine += 1  # règle des quatre yeux : quelqu'un d'autre doit valider
        else:
            for_me += 1
    return {"to_annotate": to_annotate, "to_validate_for_me": for_me, "blocked_own_work": mine}


@router.get("/review/queue", response_model=list[schemas.RecordingOut],
            summary="File de travail (annotation ou validation), hors de mes propres contributions")
def queue(
    stage: Literal["annotation", "validation"],
    language: str | None = None,
    limit: int = Query(30, le=100),
    user: User = Depends(require_roles("annotator", "validator")),
    db: Session = Depends(get_db),
):
    status = "pending_annotation" if stage == "annotation" else "annotated"
    q = (select(Recording).where(Recording.status == status, Recording.contributor_user_id != user.id)
         .order_by(Recording.received_at).limit(limit * 3))
    if language:
        q = q.join(Language, Recording.language_id == Language.id).where(Language.iso_code == language)
    out = []
    for r in db.scalars(q).unique():
        if stage == "validation":
            a = r.current_annotation
            if not a or a.author_user_id == user.id:
                continue  # on ne valide jamais sa propre annotation
        out.append(recording_out(r))
        if len(out) >= limit:
            break
    return out


@router.post("/recordings/{rec_id}/annotations", response_model=schemas.RecordingOut, status_code=201,
             summary="Annoter : transcription, traduction, intention, bornes de parole")
def annotate(rec_id: uuid.UUID, body: schemas.AnnotationIn,
             user: User = Depends(require_roles("annotator")), db: Session = Depends(get_db)):
    rec = db.get(Recording, rec_id)
    if not rec or rec.status in ("withdrawn",):
        raise HTTPException(404, "Enregistrement introuvable.")
    if rec.status == "validated":
        raise HTTPException(409, "Enregistrement déjà validé.")
    if rec.status == "rejected":
        raise HTTPException(409, "Enregistrement rejeté (qualité audio).")
    if body.speech_start_s is not None and body.speech_end_s is not None:
        if not (0 <= body.speech_start_s < body.speech_end_s <= rec.duration_s + 0.01):
            raise HTTPException(422, "Bornes de parole incohérentes avec la durée audio.")
    intent = intent_by_code(db, body.intent)
    for a in rec.annotations:
        a.is_current = False
    db.add(Annotation(
        recording_id=rec.id, author_user_id=user.id, source="annotator", transcription=body.transcription.strip(),
        translation_fr=(body.translation_fr or "").strip() or None, intent_id=intent.id if intent else None,
        params=body.params, speech_start_s=body.speech_start_s if body.speech_start_s is not None else rec.speech_start_s,
        speech_end_s=body.speech_end_s if body.speech_end_s is not None else rec.speech_end_s, notes=body.notes,
    ))
    rec.status = "annotated"
    db.commit()
    db.refresh(rec)
    return recording_out(rec)


@router.post("/recordings/{rec_id}/validations", response_model=schemas.RecordingOut,
             summary="Valider ou rejeter (jamais sa propre annotation ni sa propre voix)")
def validate(rec_id: uuid.UUID, body: schemas.ValidationIn,
             user: User = Depends(require_roles("validator")), db: Session = Depends(get_db)):
    rec = db.get(Recording, rec_id)
    if not rec or rec.status == "withdrawn":
        raise HTTPException(404, "Enregistrement introuvable.")
    if rec.status != "annotated":
        raise HTTPException(409, "Seuls les enregistrements annotés peuvent être validés.")
    ann = rec.current_annotation
    if ann is None:
        raise HTTPException(409, "Aucune annotation courante.")
    if ann.author_user_id == user.id:
        raise HTTPException(403, "Tu ne peux pas valider ta propre annotation.")
    if rec.contributor_user_id == user.id:
        raise HTTPException(403, "Tu ne peux pas valider ta propre contribution.")
    if body.decision != "approve" and not (body.reason or "").strip():
        raise HTTPException(422, "Le motif de rejet est obligatoire.")

    db.add(Validation(recording_id=rec.id, annotation_id=ann.id, validator_user_id=user.id,
                      decision=body.decision, reason=body.reason))
    if body.decision == "approve":
        rec.status = "validated"
        settle_rewards(db, rec.id, "confirmed")
        reward_referral(db, rec.contributor_user_id, rec.id)
    elif body.decision == "reject_audio":
        rec.status = "rejected"
        settle_rewards(db, rec.id, "cancelled")
    else:  # annotation à reprendre
        ann.is_current = False
        rec.status = "pending_annotation"
    db.commit()
    db.refresh(rec)
    return recording_out(rec)
