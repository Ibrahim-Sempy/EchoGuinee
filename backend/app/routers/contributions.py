import hashlib
import json
import uuid

from fastapi import APIRouter, Depends, File, Form, HTTPException, Response, UploadFile
from pydantic import ValidationError
from sqlalchemy import select
from sqlalchemy.orm import Session

from .. import schemas
from ..audio import AudioError, inspect_wav
from ..config import get_settings
from ..db import get_db
from ..models import (
    Annotation,
    Consent,
    ConsentDocument,
    Prompt,
    Recording,
    RewardEvent,
    Speaker,
    TextContribution,
    User,
    WithdrawalRequest,
)
from ..security import current_user, sha256_hex
from ..services import (
    add_pending_reward,
    intent_by_code,
    language_by_iso,
    level_for,
    next_official_code,
    now,
    recording_out,
    settle_rewards,
    speaker_of,
    variant_by_code,
)
from ..storage import get_storage

router = APIRouter(tags=["Contributions"])


# ------------------------------------------------------------------ Fiche locuteur
def _speaker_out(db: Session, sp: Speaker) -> schemas.SpeakerOut:
    from ..models import Language

    lang = db.get(Language, sp.mother_language_id) if sp.mother_language_id else None
    return schemas.SpeakerOut(code=sp.code, gender=sp.gender, age_band=sp.age_band, region=sp.region,
                              prefecture=sp.prefecture, mother_language=lang.iso_code if lang else None)


@router.put("/me/speaker", response_model=schemas.SpeakerOut, summary="Créer/mettre à jour ma fiche locuteur pseudonyme")
def upsert_speaker(body: schemas.SpeakerIn, user: User = Depends(current_user), db: Session = Depends(get_db)):
    if user.is_minor:
        raise HTTPException(403, "La collecte vocale auprès de mineurs n'est pas activée.")
    sp = speaker_of(db, user)
    if not sp:
        sp = Speaker(code=next_official_code(db, Speaker.code, "L"), user_id=user.id)
        db.add(sp)
    lang = language_by_iso(db, body.mother_language, required=False)
    sp.gender, sp.age_band, sp.region, sp.prefecture = body.gender, body.age_band, body.region, body.prefecture
    sp.mother_language_id = lang.id if lang else None
    sp.variant_id = (variant_by_code(db, lang, body.variant).id if lang and body.variant else None)
    db.commit()
    return _speaker_out(db, sp)


@router.get("/me/speaker", response_model=schemas.SpeakerOut)
def get_speaker(user: User = Depends(current_user), db: Session = Depends(get_db)):
    sp = speaker_of(db, user)
    if not sp:
        raise HTTPException(404, "Aucune fiche locuteur.")
    return _speaker_out(db, sp)


# ------------------------------------------------------------------ Consentement
def _consent_out(c: Consent, code: str | None = None) -> schemas.ConsentOut:
    return schemas.ConsentOut(id=c.id, document_version=c.document.version, uses=list(c.uses),
                              granted_at=c.granted_at, withdrawn_at=c.withdrawn_at, withdrawal_code=code)


@router.post("/consents", response_model=schemas.ConsentOut, status_code=201,
             summary="Enregistrer un consentement éclairé (renvoie un code de retrait, une seule fois)")
def give_consent(body: schemas.ConsentIn, response: Response, user: User = Depends(current_user),
                 db: Session = Depends(get_db)):
    if user.is_minor:
        raise HTTPException(403, "La collecte vocale auprès de mineurs n'est pas activée.")
    if not body.adult_confirmed:
        raise HTTPException(422, "La collecte vocale est réservée aux personnes majeures dans cette version.")
    sp = speaker_of(db, user)
    if not sp:
        raise HTTPException(409, "Crée d'abord ta fiche locuteur.")
    if body.id is not None and (same := db.get(Consent, body.id)):
        if same.speaker_id != sp.id:
            raise HTTPException(409, "Identifiant de consentement déjà utilisé.")
        response.status_code = 200  # renvoi après coupure réseau : pas de doublon
        return _consent_out(same, body.withdrawal_code)
    doc = db.scalar(select(ConsentDocument).where(ConsentDocument.version == body.document_version))
    # Hors connexion, la personne a lu la version embarquée dans l'application : elle reste valable pour cet
    # accord même si une version plus récente a été publiée entre-temps (jamais pour un nouvel accord en ligne).
    if not doc or (not doc.is_current and not body.given_offline):
        raise HTTPException(409, "Ce texte de consentement n'est plus en vigueur : relis la version actuelle.")
    if "public_cc_by" in body.uses and doc.version < "1.1":
        raise HTTPException(422, "La publication ouverte n'existe pas dans cette version du consentement.")
    code = body.withdrawal_code or "-".join(f"{int.from_bytes(uuid.uuid4().bytes[:3], 'big') % 10000:04d}" for _ in range(3))
    evidence = {"client": body.client, "user": user.pseudonym, "document_version": doc.version}
    if body.given_offline:
        evidence |= {"given_offline": True, "client_granted_at": body.client_granted_at.isoformat() if body.client_granted_at else None}
    c = Consent(id=body.id or uuid.uuid4(), speaker_id=sp.id, document_id=doc.id, uses=sorted(set(body.uses)),
                adult_confirmed=True, method=body.method, withdrawal_code_hash=sha256_hex(code), evidence=evidence)
    db.add(c)
    db.commit()
    db.refresh(c)
    return _consent_out(c, code)


@router.get("/me/consents", response_model=list[schemas.ConsentOut])
def my_consents(user: User = Depends(current_user), db: Session = Depends(get_db)):
    sp = speaker_of(db, user)
    if not sp:
        return []
    return [_consent_out(c) for c in db.scalars(select(Consent).where(Consent.speaker_id == sp.id)
                                                .order_by(Consent.granted_at.desc()))]


@router.post("/consents/{consent_id}/withdraw", response_model=schemas.WithdrawOut,
             summary="Retirer un consentement avec le code privé (supprime les audios du serveur)")
def withdraw(consent_id: uuid.UUID, body: schemas.WithdrawIn, db: Session = Depends(get_db)):
    c = db.get(Consent, consent_id)
    if not c or sha256_hex(body.withdrawal_code.strip()) != c.withdrawal_code_hash:
        raise HTTPException(403, "Consentement introuvable ou code incorrect.")
    if c.withdrawn_at is None:
        c.withdrawn_at = now()
    storage = get_storage()
    recs = db.scalars(select(Recording).where(Recording.consent_id == c.id,
                                              Recording.status != "withdrawn")).all()
    for r in recs:
        _erase(db, r, storage)
    db.add(WithdrawalRequest(consent_id=c.id, processed_at=now(), recordings_affected=len(recs)))
    db.commit()
    return schemas.WithdrawOut(consent_id=c.id, recordings_withdrawn=len(recs))


# ------------------------------------------------------------------ Enregistrements
def _erase(db: Session, r: Recording, storage=None) -> None:
    """Supprime l'audio du serveur et le texte associé ; la ligne reste (statut « withdrawn ») pour la traçabilité."""
    (storage or get_storage()).delete(r.storage_key)
    r.status = "withdrawn"
    for a in r.annotations:
        a.transcription = a.translation_fr = a.notes = None
        a.is_current = False
    settle_rewards(db, r.id, "cancelled")


def _own_recording(db: Session, user: User, rec_id) -> Recording:
    rec = db.get(Recording, rec_id)
    if not rec or rec.status == "withdrawn" or rec.contributor_user_id != user.id:
        raise HTTPException(404, "Enregistrement introuvable.")
    return rec


@router.post("/recordings", response_model=schemas.RecordingOut, status_code=201,
             summary="Téléverser un enregistrement (idempotent sur l'identifiant client)")
async def upload_recording(
    response: Response,
    metadata: str = Form(..., description="JSON conforme à RecordingMeta"),
    audio: UploadFile = File(..., description="WAV PCM 16 bits, 16 kHz, mono, 2 à 20 s"),
    user: User = Depends(current_user),
    db: Session = Depends(get_db),
):
    s = get_settings()
    try:
        meta = schemas.RecordingMeta.model_validate(json.loads(metadata))
    except (json.JSONDecodeError, ValidationError) as exc:
        raise HTTPException(422, f"Métadonnées invalides : {exc}") from exc

    existing = db.get(Recording, meta.id)
    if existing:
        if existing.contributor_user_id != user.id:
            raise HTTPException(409, "Identifiant déjà utilisé.")
        response.status_code = 200  # renvoi après coupure réseau : pas de doublon
        return recording_out(existing, duplicate=True)

    if user.is_minor:
        raise HTTPException(403, "La collecte vocale auprès de mineurs n'est pas activée.")
    sp = speaker_of(db, user)
    if not sp:
        raise HTTPException(409, "Fiche locuteur manquante.")
    consent = db.get(Consent, meta.consent_id)
    if not consent or consent.speaker_id != sp.id:
        raise HTTPException(403, "Consentement invalide pour ce locuteur.")
    if not consent.is_active:
        raise HTTPException(403, "Consentement retiré : la collecte est impossible.")
    lang = language_by_iso(db, meta.language)
    if not lang.collection_enabled:
        raise HTTPException(422, "La collecte n'est pas encore ouverte pour cette langue.")
    variant = variant_by_code(db, lang, meta.variant)
    prompt = db.get(Prompt, meta.prompt_id) if meta.prompt_id else None
    if meta.prompt_text and (not prompt or prompt.text_ref != meta.prompt_text):
        # Consigne venant du catalogue embarqué : on la retrouve par son texte ; sinon, voix sans consigne
        # (jamais rattachée à une autre phrase que celle réellement affichée).
        prompt = db.scalar(select(Prompt).where(Prompt.text_ref == meta.prompt_text).order_by(Prompt.id).limit(1))
    elif meta.prompt_id and not prompt:
        raise HTTPException(422, "Consigne inconnue.")
    old = None
    if meta.replaces:
        old = db.get(Recording, meta.replaces)
        if old and old.contributor_user_id != user.id:
            raise HTTPException(403, "On ne peut remplacer que ses propres enregistrements.")

    data = await audio.read(s.max_upload_bytes + 1)
    if len(data) > s.max_upload_bytes:
        raise HTTPException(413, "Fichier trop volumineux.")
    try:
        rep = inspect_wav(data, expected_rate=s.audio_sample_rate, expected_channels=s.audio_channels,
                          expected_width=s.audio_sample_width, min_s=s.audio_min_s, max_s=s.audio_max_s)
    except AudioError as exc:
        raise HTTPException(422, str(exc)) from exc

    digest = hashlib.sha256(data).hexdigest()
    if db.scalar(select(Recording.id).where(Recording.sha256 == digest)):
        raise HTTPException(409, "Ce fichier audio a déjà été soumis.")

    code = next_official_code(db, Recording.code, "E")  # format officiel : E100041
    key = f"recordings/{lang.iso_code}/{meta.id}.wav"
    get_storage().put(key, data, "audio/wav")

    rec = Recording(
        id=meta.id, code=code, speaker_id=sp.id, consent_id=consent.id, contributor_user_id=user.id,
        language_id=lang.id, variant_id=variant.id if variant else None, prompt_id=prompt.id if prompt else None,
        mode=meta.mode, context=meta.context, storage_key=key, sha256=digest, size_bytes=len(data),
        duration_s=rep.duration_s, sample_rate=rep.sample_rate, channels=rep.channels,
        sample_width=rep.sample_width, speech_start_s=rep.speech_start_s, speech_end_s=rep.speech_end_s,
        quality=rep.quality, client_created_at=meta.client_created_at, status="pending_annotation",
    )
    db.add(rec)
    db.flush()
    if meta.transcription and meta.transcription.strip():
        db.add(Annotation(
            recording_id=rec.id, author_user_id=user.id, source="contributor",
            transcription=meta.transcription.strip(),
            translation_fr=(meta.translation_fr or "").strip() or None,
            intent_id=prompt.intent_id if prompt else None, params=(prompt.params if prompt else {}) or {},
            speech_start_s=rep.speech_start_s, speech_end_s=rep.speech_end_s,
        ))
        rec.status = "annotated"
    add_pending_reward(db, user.id, rec.id)
    if old is not None and old.status != "withdrawn":
        _erase(db, old)  # « Refaire » : l'ancienne version disparaît une fois la nouvelle bien reçue
    db.commit()
    db.refresh(rec)
    return recording_out(rec)


@router.get("/me/recordings", response_model=list[schemas.RecordingOut], summary="Mes contributions vocales (hors supprimées)")
def my_recordings(user: User = Depends(current_user), db: Session = Depends(get_db)):
    recs = db.scalars(select(Recording).where(Recording.contributor_user_id == user.id, Recording.status != "withdrawn")
                      .order_by(Recording.received_at.desc())).unique().all()
    return [recording_out(r) for r in recs]


@router.delete("/me/recordings/{rec_id}", summary="Supprimer un de mes enregistrements (audio effacé du serveur)")
def delete_my_recording(rec_id: uuid.UUID, user: User = Depends(current_user), db: Session = Depends(get_db)):
    rec = _own_recording(db, user, rec_id)
    _erase(db, rec)
    db.commit()
    return {"deleted": True, "code": rec.code}


@router.get("/recordings/{rec_id}/audio", response_class=Response, summary="Écouter un enregistrement")
def recording_audio(rec_id: uuid.UUID, user: User = Depends(current_user), db: Session = Depends(get_db)):
    rec = db.get(Recording, rec_id)
    if not rec or rec.status == "withdrawn":
        raise HTTPException(404, "Enregistrement introuvable.")
    staff = user.role_names.intersection({"annotator", "validator", "admin"})
    if rec.contributor_user_id != user.id and not staff:
        raise HTTPException(403, "Accès refusé.")
    return Response(get_storage().get(rec.storage_key), media_type="audio/wav",
                    headers={"Cache-Control": "private, no-store"})


# ------------------------------------------------------------------ Textes
@router.post("/texts", response_model=schemas.TextOut, status_code=201,
             summary="Proposer un mot, une phrase, un proverbe, une traduction… (statut « proposé »)")
def propose_text(body: schemas.TextIn, response: Response, user: User = Depends(current_user),
                 db: Session = Depends(get_db)):
    existing = db.get(TextContribution, body.id)
    if existing:
        if existing.user_id != user.id:
            raise HTTPException(409, "Identifiant déjà utilisé.")
        response.status_code = 200
        t = existing
    else:
        lang = language_by_iso(db, body.language)
        src = language_by_iso(db, body.source_language, required=False)
        intent = intent_by_code(db, body.intent)
        t = TextContribution(id=body.id, user_id=user.id, language_id=lang.id, kind=body.kind, text=body.text.strip(),
                             source_text=body.source_text, source_language_id=src.id if src else None,
                             intent_id=intent.id if intent else None, image_id=body.image_id)
        db.add(t)
        db.commit()
    from ..models import Language

    return schemas.TextOut(id=t.id, language=db.get(Language, t.language_id).iso_code, kind=t.kind, text=t.text,
                           status=t.status, created_at=t.created_at)


# ------------------------------------------------------------------ Récompenses
@router.get("/me/rewards", response_model=schemas.RewardSummary)
def my_rewards(user: User = Depends(current_user), db: Session = Depends(get_db)):
    evs = db.scalars(select(RewardEvent).where(RewardEvent.user_id == user.id)).all()
    xp_c = sum(e.xp for e in evs if e.status == "confirmed")
    return schemas.RewardSummary(
        xp_confirmed=xp_c,
        coins_confirmed=sum(e.coins for e in evs if e.status == "confirmed"),
        xp_pending=sum(e.xp for e in evs if e.status == "pending"),
        coins_pending=sum(e.coins for e in evs if e.status == "pending"),
        level=level_for(xp_c),
    )
