from __future__ import annotations

import uuid
from datetime import datetime
from typing import Literal

from pydantic import BaseModel, ConfigDict, Field

Role = Literal["contributor", "annotator", "validator", "admin", "partner"]
Use = Literal["research", "products", "education", "public_cc_by"]


class ORM(BaseModel):
    model_config = ConfigDict(from_attributes=True)


# ---------------------------------------------------------------- Auth
class DeviceRegisterIn(BaseModel):
    device_label: str | None = Field(default=None, max_length=120)


class LoginIn(BaseModel):
    username: str
    password: str


class UserOut(BaseModel):
    id: uuid.UUID
    pseudonym: str
    username: str | None
    roles: list[str]
    has_speaker_profile: bool = False


class TokenOut(BaseModel):
    token: str
    user: UserOut


# ---------------------------------------------------------------- Catalogue
class VariantOut(ORM):
    id: int
    code: str
    name: str


class LanguageOut(ORM):
    id: int
    iso_code: str
    name_fr: str
    native_name: str
    collection_enabled: bool
    variants: list[VariantOut]


class IntentOut(ORM):
    id: int
    code: str
    domain: str
    label_fr: str
    parameters: list


class ImageOut(ORM):
    id: int
    concept: str
    alt_fr: str
    url: str


class PromptOut(BaseModel):
    id: int
    kind: str
    domain: str
    text_ref: str | None
    intent: str | None
    params: dict
    image: ImageOut | None


class ConsentDocumentOut(ORM):
    id: int
    version: str
    title: str
    body: str


# ---------------------------------------------------------------- Locuteur & consentement
class SpeakerIn(BaseModel):
    gender: Literal["F", "M", "X"] | None = None
    age_band: Literal["18-29", "30-49", "50-64", "65+"] | None = None
    region: str | None = Field(default=None, max_length=64)
    prefecture: str | None = Field(default=None, max_length=64)
    mother_language: str | None = None  # code ISO
    variant: str | None = None


class SpeakerOut(BaseModel):
    code: str
    gender: str | None
    age_band: str | None
    region: str | None
    prefecture: str | None
    mother_language: str | None


class ConsentIn(BaseModel):
    document_version: str
    uses: list[Use] = Field(min_length=1)
    adult_confirmed: bool
    method: Literal["checkbox", "oral"] = "checkbox"
    client: str | None = Field(default=None, max_length=120)
    # Accord donné HORS CONNEXION : identifiant et code de retrait créés sur le téléphone, envoyés à la
    # synchronisation (idempotent : renvoyer le même accord ne crée pas de doublon).
    id: uuid.UUID | None = None
    withdrawal_code: str | None = Field(default=None, pattern=r"^\d{4}-\d{4}-\d{4}$")
    given_offline: bool = False
    client_granted_at: datetime | None = None


class ConsentOut(BaseModel):
    id: uuid.UUID
    document_version: str
    uses: list[str]
    granted_at: datetime
    withdrawn_at: datetime | None
    withdrawal_code: str | None = None  # renvoyé une seule fois, à la création


class WithdrawIn(BaseModel):
    withdrawal_code: str


class WithdrawOut(BaseModel):
    consent_id: uuid.UUID
    recordings_withdrawn: int


# ---------------------------------------------------------------- Enregistrements
class RecordingMeta(BaseModel):
    id: uuid.UUID
    language: str
    variant: str | None = None
    consent_id: uuid.UUID
    mode: Literal["guided", "free", "image", "game", "quiz", "tale"] = "guided"
    prompt_id: int | None = None
    # Texte de la consigne affichée (catalogue embarqué hors connexion) : sert à retrouver la consigne si
    # son numéro diffère sur ce serveur.
    prompt_text: str | None = Field(default=None, max_length=1000)
    context: dict = Field(default_factory=dict)
    client_created_at: datetime | None = None
    transcription: str | None = Field(default=None, max_length=2000)
    translation_fr: str | None = Field(default=None, max_length=2000)
    # « Refaire » : ce nouvel enregistrement remplace un des miens (l'ancien est supprimé du serveur).
    replaces: uuid.UUID | None = None


class AnnotationOut(BaseModel):
    id: int
    source: str
    transcription: str | None
    translation_fr: str | None
    intent: str | None
    params: dict
    speech_start_s: float | None
    speech_end_s: float | None
    notes: str | None
    created_at: datetime


class RecordingOut(BaseModel):
    id: uuid.UUID
    code: str
    language: str
    mode: str
    status: str
    duration_s: float
    speech_start_s: float | None
    speech_end_s: float | None
    prompt_id: int | None = None
    prompt_text: str | None
    intent: str | None
    quality: dict
    received_at: datetime
    annotation: AnnotationOut | None = None
    duplicate: bool = False


class AnnotationIn(BaseModel):
    transcription: str = Field(min_length=1, max_length=2000)
    translation_fr: str | None = Field(default=None, max_length=2000)
    intent: str | None = None
    params: dict = Field(default_factory=dict)
    speech_start_s: float | None = Field(default=None, ge=0)
    speech_end_s: float | None = Field(default=None, ge=0)
    notes: str | None = Field(default=None, max_length=2000)


class ValidationIn(BaseModel):
    decision: Literal["approve", "reject_audio", "reject_annotation"]
    reason: str | None = Field(default=None, max_length=1000)


# ---------------------------------------------------------------- Textes
class TextIn(BaseModel):
    id: uuid.UUID
    language: str
    kind: Literal["word", "phrase", "synonym", "proverb", "spelling_variant", "translation", "expression",
                  "image_description"]
    text: str = Field(min_length=1, max_length=2000)
    source_text: str | None = Field(default=None, max_length=2000)
    source_language: str | None = None
    intent: str | None = None
    image_id: int | None = None


class TextOut(BaseModel):
    id: uuid.UUID
    language: str
    kind: str
    text: str
    status: str
    created_at: datetime


# ---------------------------------------------------------------- Admin / export
class StaffCreateIn(BaseModel):
    username: str = Field(min_length=3, max_length=64)
    password: str = Field(min_length=10, max_length=128)
    roles: list[Role] = Field(min_length=1)


class PartnerKeyIn(BaseModel):
    label: str = Field(min_length=2, max_length=120)
    scopes: list[str] = Field(default_factory=lambda: ["intents:read"])


class ExportIn(BaseModel):
    purpose: Use = "research"
    languages: list[str] | None = None
    include_audio: bool = True
    include_review: bool = False  # ajouter les sons annotés non encore validés (statut « à revoir »)


class RewardSummary(BaseModel):
    xp_confirmed: int
    coins_confirmed: int
    xp_pending: int
    coins_pending: int
    level: int
