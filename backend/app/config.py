"""Configuration centralisée (variables d'environnement préfixées ECHO_)."""
from functools import lru_cache
from pathlib import Path

from pydantic_settings import BaseSettings, SettingsConfigDict

BASE_DIR = Path(__file__).resolve().parent.parent


class Settings(BaseSettings):
    model_config = SettingsConfigDict(env_prefix="ECHO_", env_file=".env", extra="ignore")

    app_name: str = "EchoGuinée API"
    env: str = "dev"
    # PostgreSQL en production : postgresql+psycopg://user:pass@host:5432/echoguinee
    # SQLite accepté uniquement pour le développement local et les tests.
    database_url: str = f"sqlite:///{(BASE_DIR / 'data' / 'echoguinee.db').as_posix()}"

    # Stockage multimédia : "local" (dossier) ou "s3" (compatible S3 : MinIO, AWS, Scaleway…)
    storage_backend: str = "local"
    storage_dir: str = str(BASE_DIR / "data" / "media")
    s3_endpoint_url: str | None = None
    s3_bucket: str = "echoguinee-media"
    s3_access_key: str | None = None
    s3_secret_key: str | None = None
    s3_region: str = "us-east-1"

    cors_origins: list[str] = ["http://localhost:3000", "http://127.0.0.1:3000"]

    # Exigences du corpus
    audio_sample_rate: int = 16000
    audio_channels: int = 1
    audio_sample_width: int = 2  # 16 bits PCM
    audio_min_s: float = 2.0
    audio_max_s: float = 20.0
    max_upload_bytes: int = 2 * 1024 * 1024  # 20 s * 32 kB/s = 640 kB ; marge large

    token_ttl_hours_staff: int = 12
    token_ttl_days_device: int = 365

    # Récompenses (confirmées uniquement après validation)
    reward_xp_validated: int = 20
    reward_coins_validated: int = 10

    # Compte administrateur initial (créé par le seed si absent)
    bootstrap_admin_username: str = "admin"
    bootstrap_admin_password: str | None = None


@lru_cache
def get_settings() -> Settings:
    return Settings()
