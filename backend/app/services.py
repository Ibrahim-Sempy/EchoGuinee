"""Règles métier partagées par les routes."""
from __future__ import annotations

import re as _re
import secrets
import unicodedata as _ud
from datetime import datetime, timezone

from fastapi import HTTPException
from sqlalchemy import func, select
from sqlalchemy.orm import Session

from . import schemas
from .config import get_settings
from .models import (
    Annotation,
    Intent,
    Language,
    LanguageVariant,
    Recording,
    RewardEvent,
    Speaker,
    User,
)


def now() -> datetime:
    return datetime.now(timezone.utc)


def new_pseudonym(prefix: str, db: Session, model, column) -> str:
    alphabet = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"
    for _ in range(20):
        candidate = prefix + "".join(secrets.choice(alphabet) for _ in range(6))
        if not db.scalar(select(model).where(column == candidate)):
            return candidate
    raise RuntimeError("Impossible de générer un pseudonyme unique.")


# Identifiants au format officiel du hackathon (chapitre 4.3) : E100041 pour un son, L1007 pour un locuteur.
OFFICIAL_CODES = {"E": (100001, 6), "L": (1001, 4)}


def official_code_pattern(prefix: str) -> str:
    return rf"^{prefix}\d{{{OFFICIAL_CODES[prefix][1]}}}$"


def next_official_code(db: Session, column, prefix: str) -> str:
    """Prochain numéro libre : le plus grand identifiant déjà au format + 1 (E100001, E100002…)."""
    first, width = OFFICIAL_CODES[prefix]
    taken = db.scalars(select(column).where(column.like(prefix + "_" * width))).all()
    nums = [int(c[1:]) for c in taken if c[1:].isdigit()]
    return f"{prefix}{max(nums, default=first - 1) + 1:0{width}d}"


def renumber_official_codes(db: Session) -> dict[str, int]:
    """Migration idempotente : donne un identifiant officiel aux sons et locuteurs qui n'en ont pas encore,
    dans l'ordre d'arrivée. Les identifiants déjà conformes ne changent jamais."""
    changed = {}
    for model, column, order, prefix in ((Recording, Recording.code, Recording.received_at, "E"),
                                         (Speaker, Speaker.code, Speaker.created_at, "L")):
        pattern = _re.compile(official_code_pattern(prefix))
        todo = [x for x in db.scalars(select(model).order_by(order)).unique().all() if not pattern.match(x.code or "")]
        for x in todo:
            x.code = next_official_code(db, column, prefix)
            db.flush()
        changed[prefix] = len(todo)
    db.commit()
    return changed


def language_by_iso(db: Session, iso: str | None, *, required: bool = True) -> Language | None:
    if not iso:
        if required:
            raise HTTPException(422, "Langue obligatoire.")
        return None
    lang = db.scalar(select(Language).where(Language.iso_code == iso, Language.is_active.is_(True)))
    if not lang and required:
        raise HTTPException(422, f"Langue inconnue ou inactive : {iso}")
    return lang


def variant_by_code(db: Session, lang: Language, code: str | None) -> LanguageVariant | None:
    if not code:
        return None
    v = db.scalar(select(LanguageVariant).where(LanguageVariant.language_id == lang.id, LanguageVariant.code == code))
    if not v:
        raise HTTPException(422, f"Variante inconnue pour {lang.iso_code} : {code}")
    return v


def intent_by_code(db: Session, code: str | None) -> Intent | None:
    if not code:
        return None
    it = db.scalar(select(Intent).where(Intent.code == code))
    if not it:
        raise HTTPException(422, f"Intention inconnue : {code}")
    return it


def speaker_of(db: Session, user: User) -> Speaker | None:
    return db.scalar(select(Speaker).where(Speaker.user_id == user.id))


PSEUDO_RE = _re.compile(r"^[A-Za-z0-9_\-]{3,20}$")
# Mots refusés (insultes courantes, rôles de l'équipe) : liste courte, complétée par la modération de l'équipe.
PSEUDO_BANNED = ("admin", "valid", "annot", "echoguinee", "moderat", "connard", "salope", "encule",
                 "merde", "batard", "fdp", "couille", "nazi", "hitler")


def check_pseudonym(db: Session, user_id, raw: str) -> str:
    """Pseudonyme choisi : 3 à 20 caractères (lettres sans accent, chiffres, _ et -), unique, sans insulte.
    Les accents sont retirés pour qu'un code de parrainage reste facile à taper."""
    value = _ud.normalize("NFKD", raw.strip()).encode("ascii", "ignore").decode()
    value = value.replace(" ", "_")
    if not PSEUDO_RE.match(value):
        raise HTTPException(422, "Pseudonyme : 3 à 20 caractères, lettres, chiffres, _ ou - (sans espace).")
    low = value.lower()
    if any(b in low for b in PSEUDO_BANNED):
        raise HTTPException(422, "Ce pseudonyme n'est pas autorisé. Choisis-en un autre.")
    taken = db.scalar(select(User).where(func.lower(User.pseudonym) == low, User.id != user_id))
    if taken:
        raise HTTPException(409, "Ce pseudonyme est déjà pris.")
    return value


def user_out(db: Session, user: User) -> schemas.UserOut:
    return schemas.UserOut(
        id=user.id,
        pseudonym=user.pseudonym,
        username=user.username,
        roles=sorted(user.role_names),
        has_speaker_profile=speaker_of(db, user) is not None,
    )


def annotation_out(a: Annotation | None) -> schemas.AnnotationOut | None:
    if a is None:
        return None
    return schemas.AnnotationOut(
        id=a.id,
        source=a.source,
        transcription=a.transcription,
        translation_fr=a.translation_fr,
        intent=a.intent.code if a.intent else None,
        params=a.params or {},
        speech_start_s=a.speech_start_s,
        speech_end_s=a.speech_end_s,
        notes=a.notes,
        created_at=a.created_at,
    )


def recording_out(r: Recording, duplicate: bool = False) -> schemas.RecordingOut:
    prompt = r.prompt
    return schemas.RecordingOut(
        id=r.id,
        code=r.code,
        language=r.language.iso_code,
        mode=r.mode,
        status=r.status,
        duration_s=r.duration_s,
        speech_start_s=r.speech_start_s,
        speech_end_s=r.speech_end_s,
        prompt_id=prompt.id if prompt else None,
        prompt_text=prompt.text_ref if prompt else None,
        intent=(prompt.intent.code if prompt and prompt.intent else None),
        quality=r.quality or {},
        received_at=r.received_at,
        annotation=annotation_out(r.current_annotation),
        duplicate=duplicate,
    )


def add_pending_reward(db: Session, user_id, recording_id, reason: str = "recording_validated") -> None:
    s = get_settings()
    exists = db.scalar(
        select(RewardEvent).where(
            RewardEvent.user_id == user_id, RewardEvent.recording_id == recording_id, RewardEvent.reason == reason
        )
    )
    if not exists:
        db.add(RewardEvent(user_id=user_id, recording_id=recording_id, reason=reason,
                           xp=s.reward_xp_validated, coins=s.reward_coins_validated))


def settle_rewards(db: Session, recording_id, status: str) -> None:
    for ev in db.scalars(select(RewardEvent).where(RewardEvent.recording_id == recording_id,
                                                   RewardEvent.status == "pending")):
        ev.status = status
        ev.settled_at = now()


REFERRAL_XP, REFERRAL_COINS = 50, 5


def reward_referral(db: Session, referee_id, recording_id) -> None:
    """Récompense le parrain à la première validation d'un enregistrement du filleul."""
    from .models import Referral

    ref = db.get(Referral, referee_id)
    if ref is None or ref.rewarded_at is not None:
        return
    ref.rewarded_at = now()
    db.add(RewardEvent(user_id=ref.referrer_user_id, recording_id=recording_id, reason="referral",
                       status="confirmed", xp=REFERRAL_XP, coins=REFERRAL_COINS, settled_at=now()))


def level_for(xp: int) -> int:
    # Paliers simples : 100 XP pour le niveau 2, puis +150 XP par niveau.
    if xp < 100:
        return 1
    return 2 + (xp - 100) // 150
