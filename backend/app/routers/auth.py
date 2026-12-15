from datetime import timedelta

from fastapi import APIRouter, Depends, HTTPException
from sqlalchemy import select
from sqlalchemy.orm import Session

from .. import schemas
from ..config import get_settings
from ..db import get_db
from ..models import User, UserRole
from ..security import current_user, issue_token, verify_password
from ..services import new_pseudonym, user_out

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


@router.get("/me", response_model=schemas.UserOut)
def me(user: User = Depends(current_user), db: Session = Depends(get_db)):
    return user_out(db, user)
