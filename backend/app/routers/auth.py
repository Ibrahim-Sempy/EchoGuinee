from datetime import datetime, timedelta, timezone

from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel, Field
from sqlalchemy import select
from sqlalchemy.orm import Session

from .. import schemas
from ..config import get_settings
from ..db import get_db
from ..models import AuthToken, PseudonymChange, User, UserRole
from ..security import current_user, hash_password, issue_token, verify_password
from ..services import check_pseudonym, new_pseudonym, user_out

router = APIRouter(prefix="/auth", tags=["Authentification"])


@router.post("/device", response_model=schemas.TokenOut, status_code=201,
             summary="Inscription anonyme d'un appareil contributeur (aucune donnée personnelle)")
def register_device(body: schemas.DeviceRegisterIn, db: Session = Depends(get_db)):
    user = User(pseudonym=new_pseudonym("U", db, User, User.pseudonym))
    user.roles.append(UserRole(role="contributor"))
    db.add(user)
    db.flush()
    token = issue_token(db, user, "device", timedelta(days=get_settings().token_ttl_days_device),
                        label=body.device_label)
    db.commit()
    return schemas.TokenOut(token=token, user=user_out(db, user))


@router.post("/login", response_model=schemas.TokenOut, summary="Connexion des comptes équipe")
def login(body: schemas.LoginIn, db: Session = Depends(get_db)):
    user = db.scalar(select(User).where(User.username == body.username))
    if not user or not user.is_active or not verify_password(body.password, user.password_hash):
        raise HTTPException(401, "Identifiant ou mot de passe incorrect.")
    token = issue_token(db, user, "staff", timedelta(hours=get_settings().token_ttl_hours_staff))
    db.commit()
    return schemas.TokenOut(token=token, user=user_out(db, user))


class PasswordChangeIn(BaseModel):
    current_password: str = Field(min_length=1, max_length=128)
    new_password: str = Field(min_length=10, max_length=128)


@router.put("/me/password", response_model=schemas.TokenOut,
            summary="Équipe : changer mon mot de passe (les autres sessions sont fermées)")
def change_password(body: PasswordChangeIn, user: User = Depends(current_user), db: Session = Depends(get_db)):
    if not user.username:
        raise HTTPException(403, "Les contributeurs n'ont pas de mot de passe : leur profil est lié à l'appareil.")
    if not verify_password(body.current_password, user.password_hash):
        raise HTTPException(400, "Mot de passe actuel incorrect.")
    if body.new_password == body.current_password:
        raise HTTPException(400, "Le nouveau mot de passe doit être différent de l'actuel.")
    user.password_hash = hash_password(body.new_password)
    now = datetime.now(timezone.utc)
    for tok in db.scalars(select(AuthToken).where(AuthToken.user_id == user.id, AuthToken.kind == "staff",
                                                   AuthToken.revoked_at.is_(None))):
        tok.revoked_at = now
    token = issue_token(db, user, "staff", timedelta(hours=get_settings().token_ttl_hours_staff))
    db.commit()
    return schemas.TokenOut(token=token, user=user_out(db, user))


@router.get("/me", response_model=schemas.UserOut)
def me(user: User = Depends(current_user), db: Session = Depends(get_db)):
    return user_out(db, user)


class PseudonymIn(BaseModel):
    pseudonym: str = Field(min_length=1, max_length=40)


PSEUDO_CHANGES_PER_DAY = 3


@router.put("/me/pseudonym", response_model=schemas.UserOut,
            summary="Changer mon pseudonyme (pas mon vrai nom : il apparaît dans le classement)")
def change_pseudonym(body: PseudonymIn, user: User = Depends(current_user), db: Session = Depends(get_db)):
    if user.username:
        raise HTTPException(403, "Les comptes de l'équipe gardent leur pseudonyme technique.")
    value = check_pseudonym(db, user.id, body.pseudonym)
    if value == user.pseudonym:
        return user_out(db, user)
    since = datetime.now(timezone.utc) - timedelta(days=1)
    recent = db.scalars(select(PseudonymChange).where(PseudonymChange.user_id == user.id,
                                                      PseudonymChange.by_staff.is_(False),
                                                      PseudonymChange.changed_at >= since)).all()
    if len(recent) >= PSEUDO_CHANGES_PER_DAY:
        raise HTTPException(429, "Tu as déjà changé de pseudonyme plusieurs fois aujourd'hui. Réessaie demain.")
    db.add(PseudonymChange(user_id=user.id, old=user.pseudonym, new=value, by_staff=False))
    user.pseudonym = value
    db.commit()
    return user_out(db, user)
