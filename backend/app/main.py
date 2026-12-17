from contextlib import asynccontextmanager

from pathlib import Path

from fastapi import FastAPI
from fastapi.responses import FileResponse
from fastapi.middleware.cors import CORSMiddleware

from .config import get_settings
from .db import Base, SessionLocal, engine
from .services import renumber_official_codes
from .routers import admin, auth, catalog, community, contributions, manage, partner, phrases, review


@asynccontextmanager
async def lifespan(app: FastAPI):
    if get_settings().env in ("dev", "test"):
        Base.metadata.create_all(engine)  # en production : migrations SQL (backend/migrations)
    with SessionLocal() as db:  # identifiants au format officiel (E100041, L1007) pour les données plus anciennes
        renumber_official_codes(db)
    yield


def create_app() -> FastAPI:
    s = get_settings()
    app = FastAPI(
        title=s.app_name,
        version="0.1.0",
        description='<img src="/api/v1/logo.png" alt="Logo EchoGuinée" width="300">\n\n'
        "EchoGuinée — Nos langues. Nos voix. Notre avenir.\n\n"
        "Infrastructure de collecte, d'annotation, de validation et d'export de données linguistiques "
        "en langues guinéennes. Aucun modèle d'IA n'est entraîné ici.",
        lifespan=lifespan,
        # Documentation sous /api/v1 : accessible via le proxy du site web, sans exposer de port.
        docs_url="/api/v1/docs",
        redoc_url="/api/v1/redoc",
        openapi_url="/api/v1/openapi.json",
    )
    app.add_middleware(
        CORSMiddleware,
        allow_origins=s.cors_origins,
        allow_methods=["GET", "POST", "PUT", "PATCH", "DELETE"],
        allow_headers=["Authorization", "Content-Type", "X-API-Key"],
    )
    for r in (auth.router, catalog.router, contributions.router, review.router, community.router,
              admin.router, manage.router, phrases.router, partner.router):
        app.include_router(r, prefix="/api/v1")

    logo = Path(__file__).parent / "static" / "logo-echoguinee.png"

    @app.get("/api/v1/logo.png", include_in_schema=False)
    def docs_logo():
        """Logo affiché en tête de la documentation de l'API."""
        return FileResponse(logo, media_type="image/png")

    @app.get("/health", tags=["Système"])
    def health():
        return {"status": "ok"}

    return app


app = create_app()
