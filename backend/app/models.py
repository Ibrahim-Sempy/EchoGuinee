"""Modèle de données EchoGuinée (SQLAlchemy 2).

Principes :
- Aucune donnée nominative sur les locuteurs (pseudonyme + caractéristiques de représentativité).
- Les preuves de consentement (table consents) ne sont jamais exportées avec le corpus :
  le corpus ne contient qu'une référence opaque (consent.id).
- Une contribution n'est jamais « validée » automatiquement : il faut une validation
  humaine par une personne différente du contributeur et de l'annotateur.
"""
from __future__ import annotations

import uuid
from datetime import datetime, timezone

from sqlalchemy import (
    JSON,
    Boolean,
    CheckConstraint,
    DateTime,
    Float,
    ForeignKey,
    Integer,
    String,
    Text,
    UniqueConstraint,
    Uuid,
)
from sqlalchemy.dialects.postgresql import JSONB
from sqlalchemy.orm import Mapped, mapped_column, relationship

from .db import Base

JsonType = JSON().with_variant(JSONB(), "postgresql")


def utcnow() -> datetime:
    return datetime.now(timezone.utc)


# Rôles et statuts (gardés en texte + contraintes CHECK : lisibles en SQL et faciles à étendre)
ROLES = ("contributor", "annotator", "validator", "admin", "partner")
RECORDING_STATUSES = ("pending_annotation", "annotated", "validated", "rejected", "withdrawn")
RECORDING_MODES = ("guided", "free", "image", "game", "quiz", "tale")
CONSENT_USES = ("research", "products", "education", "public_cc_by")  # public_cc_by : publication ouverte sous CC BY 4.0, cochée à part
VALIDATION_DECISIONS = ("approve", "reject_audio", "reject_annotation")


def _check_in(column: str, values: tuple[str, ...], name: str) -> CheckConstraint:
    quoted = ", ".join(f"'{v}'" for v in values)
    return CheckConstraint(f"{column} IN ({quoted})", name=name)


# --------------------------------------------------------------------------- Langues
class Language(Base):
    __tablename__ = "languages"

    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    iso_code: Mapped[str] = mapped_column(String(8), unique=True)  # ISO 639-3 : fuf, sus, emk…
    name_fr: Mapped[str] = mapped_column(String(80))
    native_name: Mapped[str] = mapped_column(String(80))
    is_active: Mapped[bool] = mapped_column(Boolean, default=True)
    collection_enabled: Mapped[bool] = mapped_column(Boolean, default=True)
    sort_order: Mapped[int] = mapped_column(Integer, default=100)
    target_recordings: Mapped[int] = mapped_column(Integer, default=200)  # quota

    variants: Mapped[list[LanguageVariant]] = relationship(back_populates="language")


class LanguageVariant(Base):
    __tablename__ = "language_variants"
    __table_args__ = (UniqueConstraint("language_id", "code"),)

    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    language_id: Mapped[int] = mapped_column(ForeignKey("languages.id", ondelete="CASCADE"))
    code: Mapped[str] = mapped_column(String(32))
    name: Mapped[str] = mapped_column(String(80))

    language: Mapped[Language] = relationship(back_populates="variants")


class InstructionAudio(Base):
    """Consigne audio préenregistrée, par clé d'écran et par langue (ex. 'welcome', 'consent')."""

    __tablename__ = "instruction_audios"
    __table_args__ = (UniqueConstraint("key", "language_id"),)

    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    key: Mapped[str] = mapped_column(String(64))
    language_id: Mapped[int] = mapped_column(ForeignKey("languages.id", ondelete="CASCADE"))
    storage_key: Mapped[str] = mapped_column(String(255))
    transcript: Mapped[str | None] = mapped_column(Text)


# --------------------------------------------------------------------------- Utilisateurs
class User(Base):
    __tablename__ = "users"

    id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, default=uuid.uuid4)
    pseudonym: Mapped[str] = mapped_column(String(32), unique=True)
    username: Mapped[str | None] = mapped_column(String(64), unique=True)  # comptes équipe seulement
    password_hash: Mapped[str | None] = mapped_column(String(255))
    is_active: Mapped[bool] = mapped_column(Boolean, default=True)
    is_minor: Mapped[bool] = mapped_column(Boolean, default=False)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)

    roles: Mapped[list[UserRole]] = relationship(cascade="all, delete-orphan", lazy="selectin")

    @property
    def role_names(self) -> set[str]:
        return {r.role for r in self.roles}


class UserRole(Base):
    __tablename__ = "user_roles"
    __table_args__ = (_check_in("role", ROLES, "ck_user_roles_role"),)

    user_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), primary_key=True)
    role: Mapped[str] = mapped_column(String(16), primary_key=True)


class AuthToken(Base):
    """Jetons opaques (seule l'empreinte SHA-256 est stockée) : appareil, équipe ou clé partenaire."""

    __tablename__ = "auth_tokens"
    __table_args__ = (_check_in("kind", ("device", "staff", "partner"), "ck_auth_tokens_kind"),)

    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    user_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), index=True)
    token_hash: Mapped[str] = mapped_column(String(64), unique=True)
    kind: Mapped[str] = mapped_column(String(16))
    label: Mapped[str | None] = mapped_column(String(120))
    scopes: Mapped[list] = mapped_column(JsonType, default=list)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)
    expires_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    revoked_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    last_used_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))

    user: Mapped[User] = relationship()


# --------------------------------------------------------------------------- Locuteurs & consentement
class Speaker(Base):
    __tablename__ = "speakers"
    __table_args__ = (
        _check_in("gender", ("F", "M", "X"), "ck_speakers_gender"),
        _check_in("age_band", ("18-29", "30-49", "50-64", "65+"), "ck_speakers_age_band"),
    )

    id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, default=uuid.uuid4)
    code: Mapped[str] = mapped_column(String(16), unique=True)  # identifiant pseudonyme exporté
    user_id: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("users.id", ondelete="SET NULL"), unique=True)
    # Champs de représentativité : tous facultatifs. Inconnu = NULL (jamais inventé).
    gender: Mapped[str | None] = mapped_column(String(1))
    age_band: Mapped[str | None] = mapped_column(String(8))
    region: Mapped[str | None] = mapped_column(String(64))
    prefecture: Mapped[str | None] = mapped_column(String(64))
    mother_language_id: Mapped[int | None] = mapped_column(ForeignKey("languages.id"))
    variant_id: Mapped[int | None] = mapped_column(ForeignKey("language_variants.id"))
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)


class ConsentDocument(Base):
    """Texte de consentement versionné (avec audio explicatif par langue si disponible)."""

    __tablename__ = "consent_documents"

    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    version: Mapped[str] = mapped_column(String(16), unique=True)
    title: Mapped[str] = mapped_column(String(160))
    body: Mapped[str] = mapped_column(Text)
    is_current: Mapped[bool] = mapped_column(Boolean, default=False)
    published_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)


class Consent(Base):
    __tablename__ = "consents"

    id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, default=uuid.uuid4)
    speaker_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("speakers.id", ondelete="CASCADE"), index=True)
    document_id: Mapped[int] = mapped_column(ForeignKey("consent_documents.id"))
    uses: Mapped[list] = mapped_column(JsonType)  # sous-ensemble de CONSENT_USES
    adult_confirmed: Mapped[bool] = mapped_column(Boolean)
    method: Mapped[str] = mapped_column(String(16), default="checkbox")  # checkbox | oral
    granted_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)
    withdrawn_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    withdrawal_code_hash: Mapped[str] = mapped_column(String(64))
    evidence: Mapped[dict] = mapped_column(JsonType, default=dict)  # canal, version appli… (jamais exporté)

    document: Mapped[ConsentDocument] = relationship()

    @property
    def is_active(self) -> bool:
        return self.withdrawn_at is None


class WithdrawalRequest(Base):
    __tablename__ = "withdrawal_requests"

    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    consent_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("consents.id"))
    requested_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)
    processed_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    recordings_affected: Mapped[int] = mapped_column(Integer, default=0)
    channel: Mapped[str] = mapped_column(String(32), default="app")


# --------------------------------------------------------------------------- Concepts, intentions, consignes
class Intent(Base):
    __tablename__ = "intents"

    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    code: Mapped[str] = mapped_column(String(64), unique=True)  # ACHAT_PASS_INTERNET…
    domain: Mapped[str] = mapped_column(String(32))  # telecom, commerce, sante…
    label_fr: Mapped[str] = mapped_column(String(160))
    parameters: Mapped[list] = mapped_column(JsonType, default=list)  # noms de paramètres attendus


class MediaImage(Base):
    __tablename__ = "images"

    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    storage_key: Mapped[str] = mapped_column(String(255))
    concept: Mapped[str] = mapped_column(String(120))  # concept / contexte visuel commun
    alt_fr: Mapped[str] = mapped_column(String(255))
    license: Mapped[str | None] = mapped_column(String(120))


class Prompt(Base):
    """Consigne d'élicitation : phrase de référence, image, situation de jeu…

    text_ref est une référence de SENS (pas une phrase à lire en français).
    """

    __tablename__ = "prompts"
    __table_args__ = (_check_in("kind", ("sentence", "image", "free", "quiz", "game"), "ck_prompts_kind"),)

    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    kind: Mapped[str] = mapped_column(String(16))
    domain: Mapped[str] = mapped_column(String(32))
    text_ref: Mapped[str | None] = mapped_column(Text)
    text_ref_language_id: Mapped[int | None] = mapped_column(ForeignKey("languages.id"))
    intent_id: Mapped[int | None] = mapped_column(ForeignKey("intents.id"))
    params: Mapped[dict] = mapped_column(JsonType, default=dict)
    image_id: Mapped[int | None] = mapped_column(ForeignKey("images.id"))
    is_active: Mapped[bool] = mapped_column(Boolean, default=True)

    intent: Mapped[Intent | None] = relationship(lazy="joined")
    image: Mapped[MediaImage | None] = relationship(lazy="joined")


# --------------------------------------------------------------------------- Enregistrements
class Recording(Base):
    __tablename__ = "recordings"
    __table_args__ = (
        _check_in("status", RECORDING_STATUSES, "ck_recordings_status"),
        _check_in("mode", RECORDING_MODES, "ck_recordings_mode"),
        CheckConstraint("duration_s > 0", name="ck_recordings_duration"),
    )

    # Identifiant généré par le client : garantit l'idempotence de la synchronisation.
    id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True)
    code: Mapped[str] = mapped_column(String(24), unique=True)  # identifiant lisible exporté (id_son)
    speaker_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("speakers.id"), index=True)
    consent_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("consents.id"), index=True)
    contributor_user_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id"), index=True)
    language_id: Mapped[int] = mapped_column(ForeignKey("languages.id"), index=True)
    variant_id: Mapped[int | None] = mapped_column(ForeignKey("language_variants.id"))
    prompt_id: Mapped[int | None] = mapped_column(ForeignKey("prompts.id"))
    mode: Mapped[str] = mapped_column(String(16))
    context: Mapped[dict] = mapped_column(JsonType, default=dict)

    storage_key: Mapped[str] = mapped_column(String(255))
    sha256: Mapped[str] = mapped_column(String(64), unique=True)
    size_bytes: Mapped[int] = mapped_column(Integer)
    duration_s: Mapped[float] = mapped_column(Float)
    sample_rate: Mapped[int] = mapped_column(Integer)
    channels: Mapped[int] = mapped_column(Integer)
    sample_width: Mapped[int] = mapped_column(Integer)
    speech_start_s: Mapped[float | None] = mapped_column(Float)
    speech_end_s: Mapped[float | None] = mapped_column(Float)
    quality: Mapped[dict] = mapped_column(JsonType, default=dict)

    status: Mapped[str] = mapped_column(String(24), default="pending_annotation", index=True)
    client_created_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    received_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)

    language: Mapped[Language] = relationship(lazy="joined")
    speaker: Mapped[Speaker] = relationship(lazy="joined")
    consent: Mapped[Consent] = relationship(lazy="joined")
    prompt: Mapped[Prompt | None] = relationship(lazy="joined")
    annotations: Mapped[list[Annotation]] = relationship(
        back_populates="recording", order_by="Annotation.created_at", lazy="selectin"
    )

    @property
    def current_annotation(self) -> Annotation | None:
        current = [a for a in self.annotations if a.is_current]
        return current[-1] if current else None


class Annotation(Base):
    __tablename__ = "annotations"
    __table_args__ = (_check_in("source", ("contributor", "annotator"), "ck_annotations_source"),)

    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    recording_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("recordings.id", ondelete="CASCADE"), index=True)
    author_user_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id"))
    source: Mapped[str] = mapped_column(String(16))
    transcription: Mapped[str | None] = mapped_column(Text)  # dans la langue parlée
    translation_fr: Mapped[str | None] = mapped_column(Text)
    intent_id: Mapped[int | None] = mapped_column(ForeignKey("intents.id"))
    params: Mapped[dict] = mapped_column(JsonType, default=dict)
    speech_start_s: Mapped[float | None] = mapped_column(Float)
    speech_end_s: Mapped[float | None] = mapped_column(Float)
    notes: Mapped[str | None] = mapped_column(Text)
    is_current: Mapped[bool] = mapped_column(Boolean, default=True)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)

    recording: Mapped[Recording] = relationship(back_populates="annotations")
    intent: Mapped[Intent | None] = relationship(lazy="joined")


class Validation(Base):
    __tablename__ = "validations"
    __table_args__ = (
        _check_in("decision", VALIDATION_DECISIONS, "ck_validations_decision"),
        UniqueConstraint("annotation_id", "validator_user_id"),
    )

    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    recording_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("recordings.id", ondelete="CASCADE"), index=True)
    annotation_id: Mapped[int | None] = mapped_column(ForeignKey("annotations.id"))
    validator_user_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id"))
    decision: Mapped[str] = mapped_column(String(24))
    reason: Mapped[str | None] = mapped_column(Text)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)


# --------------------------------------------------------------------------- Textes
class TextContribution(Base):
    __tablename__ = "text_contributions"
    __table_args__ = (
        _check_in(
            "kind",
            ("word", "phrase", "synonym", "proverb", "spelling_variant", "translation", "expression", "image_description"),
            "ck_text_contributions_kind",
        ),
        _check_in("status", ("proposed", "validated", "rejected"), "ck_text_contributions_status"),
    )

    id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True)  # généré client (idempotence)
    user_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id"), index=True)
    language_id: Mapped[int] = mapped_column(ForeignKey("languages.id"))
    kind: Mapped[str] = mapped_column(String(24))
    text: Mapped[str] = mapped_column(Text)
    source_text: Mapped[str | None] = mapped_column(Text)
    source_language_id: Mapped[int | None] = mapped_column(ForeignKey("languages.id"))
    intent_id: Mapped[int | None] = mapped_column(ForeignKey("intents.id"))
    image_id: Mapped[int | None] = mapped_column(ForeignKey("images.id"))
    status: Mapped[str] = mapped_column(String(16), default="proposed")
    reviewed_by: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("users.id"))
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)


# --------------------------------------------------------------------------- Gamification
class RewardEvent(Base):
    """Grand livre des récompenses : 'pending' tant que la contribution n'est pas validée."""

    __tablename__ = "reward_events"
    __table_args__ = (
        _check_in("status", ("pending", "confirmed", "cancelled"), "ck_reward_events_status"),
        UniqueConstraint("user_id", "recording_id", "reason"),
    )

    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    user_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id"), index=True)
    recording_id: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("recordings.id", ondelete="SET NULL"))
    reason: Mapped[str] = mapped_column(String(32))
    xp: Mapped[int] = mapped_column(Integer, default=0)
    coins: Mapped[int] = mapped_column(Integer, default=0)
    status: Mapped[str] = mapped_column(String(16), default="pending")
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)
    settled_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))


class Referral(Base):
    """Parrainage : un filleul n'a qu'un parrain. Le parrain est récompensé une seule fois,
    quand le premier enregistrement du filleul est validé (pas à l'inscription : pas de comptes vides)."""

    __tablename__ = "referrals"

    referee_user_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), primary_key=True)
    referrer_user_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), index=True)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)
    rewarded_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))


class QuizAnswer(Base):
    """Réponses au quiz : sert au plafond quotidien de pièces, aux séries et aux statistiques de l'équipe.
    Le quiz n'alimente jamais le corpus."""

    __tablename__ = "quiz_answers"

    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    user_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), index=True)
    question_id: Mapped[str] = mapped_column(String(40), index=True)
    kind: Mapped[str] = mapped_column(String(10))  # culture | voice
    correct: Mapped[bool] = mapped_column(Boolean)
    coins: Mapped[int] = mapped_column(Integer, default=0)
    offline: Mapped[bool] = mapped_column(Boolean, default=False)
    answered_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow, index=True)


class PseudonymChange(Base):
    """Historique des pseudonymes (changement par la personne ou réinitialisation par l'équipe)."""

    __tablename__ = "pseudonym_changes"

    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    user_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), index=True)
    old: Mapped[str] = mapped_column(String(32))
    new: Mapped[str] = mapped_column(String(32))
    by_staff: Mapped[bool] = mapped_column(Boolean, default=False)
    changed_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)


# --------------------------------------------------------------------------- Exports
class CorpusExport(Base):
    __tablename__ = "corpus_exports"

    id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, default=uuid.uuid4)
    created_by: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id"))
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)
    purpose: Mapped[str] = mapped_column(String(16))
    filters: Mapped[dict] = mapped_column(JsonType, default=dict)
    record_count: Mapped[int] = mapped_column(Integer)
    excluded_count: Mapped[int] = mapped_column(Integer)
    report: Mapped[dict] = mapped_column(JsonType, default=dict)
    sha256: Mapped[str | None] = mapped_column(String(64))
    storage_key: Mapped[str | None] = mapped_column(String(255))
