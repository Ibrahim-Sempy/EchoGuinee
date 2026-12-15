"""Relecture des textes, quiz sur données validées, défis collectifs et badges."""
from __future__ import annotations

import random
import uuid
from datetime import datetime, timezone

from fastapi import APIRouter, Depends, HTTPException, Query, Response
from pydantic import BaseModel, Field
from sqlalchemy import func, select
from sqlalchemy.orm import Session

from .. import quiz_culture
from ..db import get_db
from ..models import Language, Prompt, Recording, Referral, RewardEvent, Speaker, TextContribution, User
from ..security import current_user, require_roles
from ..services import REFERRAL_COINS, REFERRAL_XP, level_for
from ..storage import get_storage

router = APIRouter(tags=["Communauté"])

# Seuil d'anonymat : une région n'apparaît dans un classement que si elle compte au moins K locuteurs.
K_ANONYMITY = 3
TEXT_REWARD = {"xp": 5, "coins": 2}


# ------------------------------------------------------------------ Relecture des textes
class TextReviewIn(BaseModel):
    decision: str = Field(pattern=r"^(validated|rejected)$")


@router.get("/review/texts", summary="Textes proposés à relire (hors des miens)")
def text_queue(language: str | None = None, limit: int = Query(50, le=200),
               user: User = Depends(require_roles("validator")), db: Session = Depends(get_db)):
    q = (select(TextContribution, Language).join(Language, TextContribution.language_id == Language.id)
         .where(TextContribution.status == "proposed", TextContribution.user_id != user.id)
         .order_by(TextContribution.created_at).limit(limit))
    if language:
        q = q.where(Language.iso_code == language)
    return [{"id": str(t.id), "language": l.iso_code, "language_name": l.native_name, "kind": t.kind, "text": t.text,
             "source_text": t.source_text, "image_id": t.image_id, "created_at": t.created_at}
            for t, l in db.execute(q).all()]


@router.post("/texts/{text_id}/review", summary="Valider ou rejeter une proposition de texte")
def review_text(text_id: uuid.UUID, body: TextReviewIn,
                user: User = Depends(require_roles("validator")), db: Session = Depends(get_db)):
    t = db.get(TextContribution, text_id)
    if not t:
        raise HTTPException(404, "Proposition introuvable.")
    if t.user_id == user.id:
        raise HTTPException(403, "Tu ne peux pas relire ta propre proposition.")
    if t.status != "proposed":
        raise HTTPException(409, "Proposition déjà relue.")
    t.status, t.reviewed_by = body.decision, user.id
    if body.decision == "validated":
        db.add(RewardEvent(user_id=t.user_id, recording_id=None, reason="text_validated", status="confirmed",
                           settled_at=datetime.now(timezone.utc), **TEXT_REWARD))
    db.commit()
    return {"id": str(t.id), "status": t.status}


# ------------------------------------------------------------------ Quiz
def _quiz_pool(db: Session, lang: Language) -> list[Recording]:
    """Voix validées, dont le consentement actif autorise l'usage « éducation », avec un sens connu."""
    recs = db.scalars(select(Recording).where(Recording.language_id == lang.id, Recording.status == "validated")).unique()
    out = []
    for r in recs:
        a = r.current_annotation
        if a and a.translation_fr and r.consent.is_active and "education" in (r.consent.uses or []):
            out.append(r)
    return out


@router.get("/quiz/next", summary="Question de quiz : écoute (voix validées) ou « Nos langues » (culture)")
def quiz_next(lang: str, kind: str = Query("auto", pattern=r"^(auto|voice|culture)$"),
              seen: str = Query("", max_length=2000, description="question_id déjà posés, séparés par des virgules"),
              user: User = Depends(current_user), db: Session = Depends(get_db)):
    language = db.scalar(select(Language).where(Language.iso_code == lang))
    if not language:
        raise HTTPException(404, "Langue inconnue.")
    pool = _quiz_pool(db, language)
    if kind == "voice" and not pool:
        return {"available": False, "type": "voice", "pool_size": 0, "voice_pool_size": 0}
    # « auto » : une question d'écoute sur deux quand des voix validées existent, sinon « Nos langues ».
    if pool and (kind == "voice" or (kind == "auto" and random.random() < 0.5)):
        rec = random.choice(pool)
        answer = rec.current_annotation.translation_fr.strip()
        distractors = {p.text_ref.strip() for p in db.scalars(select(Prompt).where(Prompt.kind == "sentence")).unique()
                       if p.text_ref} | {r.current_annotation.translation_fr.strip() for r in pool}
        distractors.discard(answer)
        options = random.sample(sorted(distractors), k=min(3, len(distractors))) + [answer]
        random.shuffle(options)
        return {"available": True, "type": "voice", "pool_size": len(pool), "voice_pool_size": len(pool),
                "question_id": rec.code, "audio_url": f"/api/v1/quiz/audio/{rec.code}", "options": options}

    already = {x for x in seen.split(",") if x}
    candidates = [i for i in range(len(quiz_culture.QUESTIONS)) if quiz_culture.question_id(i) not in already]
    if not candidates:  # tout a été posé : on recommence
        candidates = list(range(len(quiz_culture.QUESTIONS)))
    i = random.choice(candidates)
    item = quiz_culture.QUESTIONS[i]
    options = [item["a"], *item["d"]]
    random.shuffle(options)
    return {"available": True, "type": "culture", "pool_size": len(quiz_culture.QUESTIONS),
            "voice_pool_size": len(pool), "question_id": quiz_culture.question_id(i),
            "question": item["q"], "audio_url": None, "options": options}


class QuizAnswerIn(BaseModel):
    question_id: str
    choice: str


@router.post("/quiz/answer", summary="Vérifier une réponse de quiz (aucune récompense : ce n'est pas une donnée)")
def quiz_answer(body: QuizAnswerIn, user: User = Depends(current_user), db: Session = Depends(get_db)):
    item = quiz_culture.by_id(body.question_id)
    if item:
        return {"correct": body.choice.strip() == item["a"], "answer": item["a"], "transcription": None,
                "explanation": item["e"]}
    rec = db.scalar(select(Recording).where(Recording.code == body.question_id))
    if not rec or rec.status != "validated" or not rec.current_annotation:
        raise HTTPException(404, "Question introuvable.")
    answer = (rec.current_annotation.translation_fr or "").strip()
    return {"correct": body.choice.strip() == answer, "answer": answer,
            "transcription": rec.current_annotation.transcription, "explanation": None}


@router.get("/quiz/audio/{code}", response_class=Response, summary="Audio d'une question de quiz")
def quiz_audio(code: str, user: User = Depends(current_user), db: Session = Depends(get_db)):
    rec = db.scalar(select(Recording).where(Recording.code == code))
    if (not rec or rec.status != "validated" or not rec.consent.is_active
            or "education" not in (rec.consent.uses or [])):
        raise HTTPException(404, "Audio indisponible.")
    return Response(get_storage().get(rec.storage_key), media_type="audio/wav", headers={"Cache-Control": "private, no-store"})


# ------------------------------------------------------------------ Défis collectifs
@router.get("/community/stats", summary="Progression collective par langue et par région (agrégée, anonyme)")
def community_stats(db: Session = Depends(get_db)):
    langs = []
    for l in db.scalars(select(Language).where(Language.is_active.is_(True)).order_by(Language.sort_order)):
        validated = db.scalar(select(func.count()).select_from(Recording).where(
            Recording.language_id == l.id, Recording.status == "validated")) or 0
        langs.append({"iso_code": l.iso_code, "name": l.native_name, "validated": validated,
                      "target": l.target_recordings, "open": l.collection_enabled})
    rows = db.execute(
        select(Speaker.region, func.count(func.distinct(Speaker.id)), func.count(Recording.id))
        .join(Recording, Recording.speaker_id == Speaker.id)
        .where(Recording.status == "validated", Speaker.region.is_not(None))
        .group_by(Speaker.region)
    ).all()
    regions = sorted(({"region": r, "validated": n} for r, speakers, n in rows if speakers >= K_ANONYMITY),
                     key=lambda x: -x["validated"])
    hidden = sum(1 for _, speakers, _ in rows if speakers < K_ANONYMITY)
    total = sum(x["validated"] for x in langs)
    return {"total_validated": total, "national_target": sum(x["target"] for x in langs if x["open"]),
            "languages": langs, "regions": regions, "regions_hidden": hidden, "k_anonymity": K_ANONYMITY}


BADGES = [
    ("premiere_voix", "Première voix", "Une première phrase validée"),
    ("dix_voix", "Dix voix", "10 phrases validées"),
    ("cinquante_voix", "Gardien de la langue", "50 phrases validées"),
    ("telecom", "Mission téléphone", "Une phrase télécom validée"),
    ("plume", "Plume", "Un texte validé"),
    ("polyglotte", "Polyglotte", "Des phrases validées dans 2 langues"),
]


@router.get("/me/progress", summary="Mon niveau, mes points et mes badges")
def my_progress(user: User = Depends(current_user), db: Session = Depends(get_db)):
    evs = db.scalars(select(RewardEvent).where(RewardEvent.user_id == user.id)).all()
    xp = sum(e.xp for e in evs if e.status == "confirmed")
    coins = sum(e.coins for e in evs if e.status == "confirmed")
    validated = db.scalars(select(Recording).where(Recording.contributor_user_id == user.id,
                                                   Recording.status == "validated")).unique().all()
    texts_ok = db.scalar(select(func.count()).select_from(TextContribution).where(
        TextContribution.user_id == user.id, TextContribution.status == "validated")) or 0
    n = len(validated)
    earned = {
        "premiere_voix": n >= 1, "dix_voix": n >= 10, "cinquante_voix": n >= 50,
        "telecom": any(r.prompt and r.prompt.domain == "telecom" for r in validated),
        "plume": texts_ok >= 1, "polyglotte": len({r.language_id for r in validated}) >= 2,
    }
    level = level_for(xp)
    next_level_xp = 100 if level == 1 else 100 + (level - 1) * 150
    return {
        "level": level, "xp": xp, "coins": coins, "next_level_xp": next_level_xp,
        "xp_pending": sum(e.xp for e in evs if e.status == "pending"),
        "validated_recordings": n, "validated_texts": texts_ok,
        "badges": [{"code": c, "name": nm, "description": d, "earned": earned[c]} for c, nm, d in BADGES],
    }


# --------------------------------------------------------------------------- Classement
LEADERBOARD_SIZE = 20


def _ranked(db: Session) -> list[tuple[uuid.UUID, str, int]]:
    """Contributeurs classés par XP confirmés. Exclus : mineurs, comptes équipe, comptes désactivés.
    Seul le pseudonyme aléatoire est montré (aucun nom, âge, lieu ni langue)."""
    xp = func.sum(RewardEvent.xp)
    rows = db.execute(
        select(User.id, User.pseudonym, xp)
        .join(RewardEvent, RewardEvent.user_id == User.id)
        .where(RewardEvent.status == "confirmed", User.is_minor.is_(False), User.username.is_(None),
               User.is_active.is_(True))
        .group_by(User.id, User.pseudonym)
        .having(xp > 0)
        .order_by(xp.desc(), User.pseudonym)
    ).all()
    return [(uid, pseudo, int(total)) for uid, pseudo, total in rows]


@router.get("/leaderboard", summary="Classement des contributeurs (pseudonymes, adultes seulement, XP confirmés)")
def leaderboard(user: User = Depends(current_user), db: Session = Depends(get_db)):
    ranked = _ranked(db)
    top = [{"rank": i + 1, "pseudonym": p, "xp": x, "level": level_for(x), "me": uid == user.id}
           for i, (uid, p, x) in enumerate(ranked[:LEADERBOARD_SIZE])]
    mine = next(({"rank": i + 1, "pseudonym": p, "xp": x, "level": level_for(x), "me": True}
                 for i, (uid, p, x) in enumerate(ranked) if uid == user.id), None)
    note = None
    if user.is_minor:
        note = "Pour protéger les mineurs, ton pseudonyme n'apparaît pas dans le classement public."
    elif user.username:
        note = "Les comptes de l'équipe ne sont pas classés."
    return {"top": top, "me": mine, "total": len(ranked), "note": note}


# --------------------------------------------------------------------------- Parrainage
class ReferralIn(BaseModel):
    code: str = Field(min_length=3, max_length=32)


def _referral_status(db: Session, user: User) -> dict:
    invited = db.scalars(select(Referral).where(Referral.referrer_user_id == user.id)).all()
    confirmed = sum(1 for r in invited if r.rewarded_at is not None)
    mine = db.get(Referral, user.id)
    sponsor = db.get(User, mine.referrer_user_id).pseudonym if mine else None
    return {
        "code": user.pseudonym, "invited": len(invited), "confirmed": confirmed,
        "xp_earned": confirmed * REFERRAL_XP, "coins_earned": confirmed * REFERRAL_COINS,
        "reward_xp": REFERRAL_XP, "reward_coins": REFERRAL_COINS, "sponsor": sponsor,
        "rule": f"Ton parrain gagne {REFERRAL_XP} XP quand ton premier enregistrement est validé.",
    }


@router.get("/me/referral", summary="Mon code de parrainage et mes filleuls")
def my_referral(user: User = Depends(current_user), db: Session = Depends(get_db)):
    return _referral_status(db, user)


@router.post("/me/referral", summary="Saisir le code de mon parrain (une seule fois)")
def set_referral(body: ReferralIn, user: User = Depends(current_user), db: Session = Depends(get_db)):
    code = body.code.strip().upper()
    if db.get(Referral, user.id):
        raise HTTPException(409, "Tu as déjà un parrain.")
    sponsor = db.scalar(select(User).where(User.pseudonym == code))
    if sponsor is None or sponsor.username is not None or not sponsor.is_active:
        raise HTTPException(404, "Code de parrainage inconnu.")
    if sponsor.id == user.id:
        raise HTTPException(422, "Tu ne peux pas être ton propre parrain.")
    if db.get(Referral, sponsor.id) and db.get(Referral, sponsor.id).referrer_user_id == user.id:
        raise HTTPException(422, "Parrainage croisé impossible : tu es déjà le parrain de cette personne.")
    if db.scalar(select(func.count()).select_from(Recording).where(
            Recording.contributor_user_id == user.id, Recording.status == "validated")):
        raise HTTPException(409, "Le parrainage se fait avant ta première contribution validée.")
    db.add(Referral(referee_user_id=user.id, referrer_user_id=sponsor.id))
    db.commit()
    return _referral_status(db, user)
