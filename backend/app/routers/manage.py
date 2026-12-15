"""Administration du référentiel : équipe, clés partenaires, langues, consignes audio, consignes d'élicitation."""
from __future__ import annotations

import uuid
from datetime import datetime, timezone

from fastapi import APIRouter, Depends, File, Form, HTTPException, UploadFile
from pydantic import BaseModel, Field
from sqlalchemy import func, select
from sqlalchemy.orm import Session

from ..audio import AudioError, inspect_wav
from ..db import get_db
from ..models import (
    ROLES,
    AuthToken,
    InstructionAudio,
    Intent,
    Language,
    Prompt,
    Recording,
    User,
    UserRole,
    Validation,
    Annotation,
)
from ..security import hash_password, require_roles
from ..storage import get_storage

router = APIRouter(prefix="/admin", tags=["Administration du référentiel"])
admin_only = require_roles("admin")


def _now() -> datetime:
    return datetime.now(timezone.utc)


# ------------------------------------------------------------------ Équipe
class StaffPatch(BaseModel):
    is_active: bool | None = None
    roles: list[str] | None = None
    password: str | None = Field(default=None, min_length=10, max_length=128)


def _staff_row(db: Session, u: User) -> dict:
    annotations = db.scalar(select(func.count()).select_from(Annotation).where(
        Annotation.author_user_id == u.id, Annotation.source == "annotator"))
    validations = db.scalar(select(func.count()).select_from(Validation).where(Validation.validator_user_id == u.id))
    return {"id": str(u.id), "username": u.username, "pseudonym": u.pseudonym, "roles": sorted(u.role_names),
            "is_active": u.is_active, "created_at": u.created_at,
            "annotations": annotations or 0, "validations": validations or 0}


@router.get("/staff", summary="Comptes équipe et leur activité")
def list_staff(user: User = Depends(admin_only), db: Session = Depends(get_db)):
    return [_staff_row(db, u) for u in db.scalars(select(User).where(User.username.is_not(None)).order_by(User.username))]


@router.patch("/staff/{user_id}", summary="Modifier rôles, statut ou mot de passe d'un compte équipe")
def patch_staff(user_id: uuid.UUID, body: StaffPatch, user: User = Depends(admin_only), db: Session = Depends(get_db)):
    u = db.get(User, user_id)
    if not u or not u.username:
        raise HTTPException(404, "Compte introuvable.")
    if u.id == user.id and (body.is_active is False or (body.roles is not None and "admin" not in body.roles)):
        raise HTTPException(409, "Tu ne peux pas te retirer toi-même l'accès administrateur.")
    if body.roles is not None:
        roles = set(body.roles)
        if not roles or not roles <= set(ROLES) - {"partner", "contributor"}:
            raise HTTPException(422, "Rôles autorisés : annotator, validator, admin.")
        u.roles = [UserRole(role=r) for r in sorted(roles)]
    if body.is_active is not None:
        u.is_active = body.is_active
        if not body.is_active:  # coupe immédiatement les sessions ouvertes
            for t in db.scalars(select(AuthToken).where(AuthToken.user_id == u.id, AuthToken.revoked_at.is_(None))):
                t.revoked_at = _now()
    if body.password:
        u.password_hash = hash_password(body.password)
    db.commit()
    return _staff_row(db, u)


# ------------------------------------------------------------------ Clés partenaires
@router.get("/partner-keys", summary="Clés API partenaires (sans la valeur secrète)")
def list_partner_keys(user: User = Depends(admin_only), db: Session = Depends(get_db)):
    rows = db.scalars(select(AuthToken).where(AuthToken.kind == "partner").order_by(AuthToken.created_at.desc()))
    return [{"id": t.id, "label": t.label, "scopes": t.scopes, "created_at": t.created_at,
             "last_used_at": t.last_used_at, "revoked_at": t.revoked_at} for t in rows]


@router.delete("/partner-keys/{token_id}", summary="Révoquer une clé partenaire")
def revoke_partner_key(token_id: int, user: User = Depends(admin_only), db: Session = Depends(get_db)):
    t = db.get(AuthToken, token_id)
    if not t or t.kind != "partner":
        raise HTTPException(404, "Clé introuvable.")
    t.revoked_at = t.revoked_at or _now()
    db.commit()
    return {"id": t.id, "revoked_at": t.revoked_at}


# ------------------------------------------------------------------ Langues
class LanguageIn(BaseModel):
    iso_code: str = Field(pattern=r"^[a-z]{3}$")
    name_fr: str = Field(min_length=2, max_length=80)
    native_name: str = Field(min_length=2, max_length=80)
    collection_enabled: bool = False
    target_recordings: int = Field(default=200, ge=1, le=1_000_000)
    sort_order: int = 100


class LanguagePatch(BaseModel):
    name_fr: str | None = Field(default=None, min_length=2, max_length=80)
    native_name: str | None = Field(default=None, min_length=2, max_length=80)
    is_active: bool | None = None
    collection_enabled: bool | None = None
    target_recordings: int | None = Field(default=None, ge=1, le=1_000_000)
    sort_order: int | None = None


def _lang_row(db: Session, l: Language) -> dict:
    keys = sorted(db.scalars(select(InstructionAudio.key).where(InstructionAudio.language_id == l.id)))
    recs = db.scalar(select(func.count()).select_from(Recording).where(Recording.language_id == l.id))
    return {"id": l.id, "iso_code": l.iso_code, "name_fr": l.name_fr, "native_name": l.native_name,
            "is_active": l.is_active, "collection_enabled": l.collection_enabled,
            "target_recordings": l.target_recordings, "sort_order": l.sort_order,
            "instruction_keys": keys, "recordings": recs or 0}


@router.get("/languages", summary="Toutes les langues (y compris inactives)")
def list_languages(user: User = Depends(admin_only), db: Session = Depends(get_db)):
    return [_lang_row(db, l) for l in db.scalars(select(Language).order_by(Language.sort_order, Language.name_fr))]


@router.post("/languages", status_code=201, summary="Ajouter une langue (sans modifier le code)")
def create_language(body: LanguageIn, user: User = Depends(admin_only), db: Session = Depends(get_db)):
    if db.scalar(select(Language).where(Language.iso_code == body.iso_code)):
        raise HTTPException(409, "Ce code ISO existe déjà.")
    l = Language(**body.model_dump())
    db.add(l)
    db.commit()
    return _lang_row(db, l)


@router.patch("/languages/{lang_id}", summary="Ouvrir/fermer la collecte, quota, noms")
def patch_language(lang_id: int, body: LanguagePatch, user: User = Depends(admin_only), db: Session = Depends(get_db)):
    l = db.get(Language, lang_id)
    if not l:
        raise HTTPException(404, "Langue introuvable.")
    for k, v in body.model_dump(exclude_none=True).items():
        setattr(l, k, v)
    db.commit()
    return _lang_row(db, l)


# ------------------------------------------------------------------ Consignes audio préenregistrées
@router.post("/instructions", status_code=201, summary="Déposer une consigne audio (WAV 16 kHz mono) pour un écran et une langue")
async def upload_instruction(
    key: str = Form(..., pattern=r"^[a-z0-9-]{2,64}$"),
    language: str = Form(...),
    transcript: str | None = Form(default=None),
    audio: UploadFile = File(...),
    user: User = Depends(admin_only),
    db: Session = Depends(get_db),
):
    lang = db.scalar(select(Language).where(Language.iso_code == language))
    if not lang:
        raise HTTPException(422, "Langue inconnue.")
    data = await audio.read(8 * 1024 * 1024 + 1)
    if len(data) > 8 * 1024 * 1024:
        raise HTTPException(413, "Fichier trop volumineux.")
    try:
        rep = inspect_wav(data, min_s=0.5, max_s=120)
    except AudioError as exc:
        raise HTTPException(422, str(exc)) from exc
    storage_key = f"instructions/{lang.iso_code}/{key}.wav"
    get_storage().put(storage_key, data, "audio/wav")
    row = db.scalar(select(InstructionAudio).where(InstructionAudio.key == key, InstructionAudio.language_id == lang.id))
    if not row:
        row = InstructionAudio(key=key, language_id=lang.id, storage_key=storage_key)
        db.add(row)
    row.storage_key, row.transcript = storage_key, transcript
    db.commit()
    return {"key": key, "language": lang.iso_code, "duration_s": rep.duration_s}


@router.delete("/instructions/{language}/{key}", summary="Supprimer une consigne audio")
def delete_instruction(language: str, key: str, user: User = Depends(admin_only), db: Session = Depends(get_db)):
    row = db.scalar(select(InstructionAudio).join(Language).where(InstructionAudio.key == key, Language.iso_code == language))
    if not row:
        raise HTTPException(404, "Consigne introuvable.")
    get_storage().delete(row.storage_key)
    db.delete(row)
    db.commit()
    return {"deleted": True}


# ------------------------------------------------------------------ Consignes d'élicitation
class PromptIn(BaseModel):
    kind: str = Field(pattern=r"^(sentence|game|image|free|quiz)$")
    domain: str = Field(min_length=2, max_length=32)
    text_ref: str = Field(min_length=2, max_length=500)
    intent: str | None = None
    params: dict = Field(default_factory=dict)


def _prompt_row(db: Session, p: Prompt) -> dict:
    n = db.scalar(select(func.count()).select_from(Recording).where(Recording.prompt_id == p.id))
    return {"id": p.id, "kind": p.kind, "domain": p.domain, "text_ref": p.text_ref,
            "intent": p.intent.code if p.intent else None, "params": p.params or {}, "is_active": p.is_active,
            "image_id": p.image_id, "recordings": n or 0}


@router.get("/prompts", summary="Toutes les consignes, avec le nombre d'enregistrements")
def list_prompts(user: User = Depends(admin_only), db: Session = Depends(get_db)):
    return [_prompt_row(db, p) for p in db.scalars(select(Prompt).order_by(Prompt.id)).unique()]


@router.post("/prompts", status_code=201, summary="Créer une consigne")
def create_prompt(body: PromptIn, user: User = Depends(admin_only), db: Session = Depends(get_db)):
    intent = None
    if body.intent:
        intent = db.scalar(select(Intent).where(Intent.code == body.intent))
        if not intent:
            raise HTTPException(422, "Intention inconnue.")
        unknown = set(body.params) - set(intent.parameters or [])
        if unknown:
            raise HTTPException(422, f"Paramètres non prévus pour {intent.code} : {', '.join(sorted(unknown))}")
    p = Prompt(kind=body.kind, domain=body.domain, text_ref=body.text_ref.strip(),
               intent_id=intent.id if intent else None, params=body.params)
    db.add(p)
    db.commit()
    db.refresh(p)
    return _prompt_row(db, p)


class PromptPatch(BaseModel):
    is_active: bool


@router.patch("/prompts/{prompt_id}", summary="Activer / désactiver une consigne (jamais supprimée : traçabilité)")
def patch_prompt(prompt_id: int, body: PromptPatch, user: User = Depends(admin_only), db: Session = Depends(get_db)):
    p = db.get(Prompt, prompt_id)
    if not p:
        raise HTTPException(404, "Consigne introuvable.")
    p.is_active = body.is_active
    db.commit()
    return _prompt_row(db, p)
