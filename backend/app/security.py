"""Authentification par jetons opaques et contrôle des rôles."""
from __future__ import annotations

import base64
import hashlib
import hmac
import secrets
from datetime import datetime, timedelta, timezone

from fastapi import Depends, Header, HTTPException, status
from sqlalchemy import select
from sqlalchemy.orm import Session

from .db import get_db
from .models import AuthToken, User

_SCRYPT = {"n": 2**14, "r": 8, "p": 1, "dklen": 32}


def hash_password(password: str) -> str:
    salt = secrets.token_bytes(16)
    dk = hashlib.scrypt(password.encode(), salt=salt, **_SCRYPT)
    return "scrypt$" + base64.b64encode(salt).decode() + "$" + base64.b64encode(dk).decode()


def verify_password(password: str, stored: str | None) -> bool:
    if not stored or not stored.startswith("scrypt$"):
        return False
    _, salt_b64, dk_b64 = stored.split("$")
    dk = hashlib.scrypt(password.encode(), salt=base64.b64decode(salt_b64), **_SCRYPT)
    return hmac.compare_digest(dk, base64.b64decode(dk_b64))


def sha256_hex(value: str) -> str:
    return hashlib.sha256(value.encode()).hexdigest()


def new_secret(prefix: str) -> str:
    return f"{prefix}_{secrets.token_urlsafe(32)}"


def issue_token(
    db: Session, user: User, kind: str, ttl: timedelta | None, label: str | None = None, scopes: list | None = None
) -> str:
    raw = new_secret({"device": "egd", "staff": "egs", "partner": "egp"}[kind])
    db.add(
        AuthToken(
            user_id=user.id,
            token_hash=sha256_hex(raw),
            kind=kind,
            label=label,
            scopes=scopes or [],
            expires_at=(datetime.now(timezone.utc) + ttl) if ttl else None,
        )
    )
    return raw


def _as_aware(dt: datetime | None) -> datetime | None:
    if dt is not None and dt.tzinfo is None:  # SQLite renvoie des datetimes naïfs
        return dt.replace(tzinfo=timezone.utc)
    return dt


def _resolve(db: Session, raw: str | None, kinds: tuple[str, ...]) -> tuple[User, AuthToken]:
    unauthorized = HTTPException(status.HTTP_401_UNAUTHORIZED, "Authentification requise ou jeton invalide.")
    if not raw:
        raise unauthorized
    tok = db.scalar(select(AuthToken).where(AuthToken.token_hash == sha256_hex(raw)))
    if not tok or tok.kind not in kinds or tok.revoked_at is not None:
        raise unauthorized
    exp = _as_aware(tok.expires_at)
    if exp and exp < datetime.now(timezone.utc):
        raise unauthorized
    user = tok.user
    if not user.is_active:
        raise unauthorized
    tok.last_used_at = datetime.now(timezone.utc)
    db.commit()
    return user, tok


def current_user(
    authorization: str | None = Header(default=None), db: Session = Depends(get_db)
) -> User:
    raw = authorization[7:] if authorization and authorization.lower().startswith("bearer ") else None
    user, _ = _resolve(db, raw, ("device", "staff"))
    return user


def require_roles(*roles: str):
    def checker(user: User = Depends(current_user)) -> User:
        if "admin" in user.role_names or user.role_names.intersection(roles):
            return user
        raise HTTPException(status.HTTP_403_FORBIDDEN, "Rôle insuffisant pour cette action.")

    return checker


def partner_client(
    x_api_key: str | None = Header(default=None, alias="X-API-Key"), db: Session = Depends(get_db)
) -> tuple[User, AuthToken]:
    return _resolve(db, x_api_key, ("partner",))
