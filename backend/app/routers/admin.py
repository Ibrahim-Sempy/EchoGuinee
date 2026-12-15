import hashlib
import uuid

from fastapi import APIRouter, Depends, HTTPException, Query, Response
from sqlalchemy import func, select
from sqlalchemy.orm import Session

from .. import schemas
from ..db import get_db
from ..export import build_export, write_zip
from ..models import CorpusExport, Language, Recording, Referral, Speaker, TextContribution, User, UserRole
from ..security import hash_password, issue_token, require_roles
from ..services import new_pseudonym, recording_out
from ..storage import get_storage

router = APIRouter(prefix="/admin", tags=["Administration"])
admin_only = require_roles("admin")


@router.get("/community", summary="Classement (top 10) et parrainages, vue équipe")
def community(user: User = Depends(require_roles("admin")), db: Session = Depends(get_db)):
    from .community import _ranked
    from ..services import level_for

    ranked = _ranked(db)
    refs = db.scalars(select(Referral)).all()
    sponsors = {r.referrer_user_id for r in refs}
    return {
        "ranked": len(ranked),
        "top": [{"rank": i + 1, "pseudonym": p, "xp": x, "level": level_for(x)} for i, (_, p, x) in enumerate(ranked[:10])],
        "referrals": len(refs),
        "referrals_confirmed": sum(1 for r in refs if r.rewarded_at is not None),
        "sponsors": len(sponsors),
    }


@router.get("/stats", summary="Indicateurs du tableau de bord")
def stats(user: User = Depends(require_roles("annotator", "validator")), db: Session = Depends(get_db)):
    by_status = dict(db.execute(select(Recording.status, func.count()).group_by(Recording.status)).all())
    total = sum(v for k, v in by_status.items() if k != "withdrawn")
    per_lang = []
    for lang in db.scalars(select(Language).where(Language.is_active.is_(True)).order_by(Language.sort_order)):
        rows = dict(db.execute(select(Recording.status, func.count()).where(Recording.language_id == lang.id)
                               .group_by(Recording.status)).all())
        per_lang.append({"iso_code": lang.iso_code, "name": lang.native_name,
                         "collected": sum(v for k, v in rows.items() if k != "withdrawn"),
                         "validated": rows.get("validated", 0), "target": lang.target_recordings})
    speakers = db.scalar(select(func.count(func.distinct(Recording.speaker_id))).where(Recording.status != "withdrawn"))
    hours = db.scalar(select(func.coalesce(func.sum(Recording.duration_s), 0)).where(Recording.status == "validated"))
    return {
        "recordings": total,
        "speakers": speakers or 0,
        "validated": by_status.get("validated", 0),
        "pending_annotation": by_status.get("pending_annotation", 0),
        "annotated": by_status.get("annotated", 0),
        "rejected": by_status.get("rejected", 0),
        "withdrawn": by_status.get("withdrawn", 0),
        "validated_minutes": round(float(hours) / 60, 2),
        "languages_active": sum(1 for p in per_lang if p["collected"] > 0),
        "texts_proposed": db.scalar(select(func.count()).select_from(TextContribution).where(TextContribution.status == "proposed")) or 0,
        "texts_validated": db.scalar(select(func.count()).select_from(TextContribution).where(TextContribution.status == "validated")) or 0,
        "per_language": per_lang,
    }


@router.get("/recordings", response_model=list[schemas.RecordingOut], summary="Contributions récentes")
def recent(status: str | None = None, limit: int = Query(50, le=200),
           user: User = Depends(require_roles("annotator", "validator")), db: Session = Depends(get_db)):
    q = select(Recording).order_by(Recording.received_at.desc()).limit(limit)
    if status:
        q = q.where(Recording.status == status)
    return [recording_out(r) for r in db.scalars(q).unique()]


@router.post("/staff", response_model=schemas.UserOut, status_code=201, summary="Créer un compte équipe")
def create_staff(body: schemas.StaffCreateIn, user: User = Depends(admin_only), db: Session = Depends(get_db)):
    if db.scalar(select(User).where(User.username == body.username)):
        raise HTTPException(409, "Identifiant déjà utilisé.")
    if "partner" in body.roles:
        raise HTTPException(422, "Les partenaires reçoivent une clé API, pas un compte équipe.")
    u = User(pseudonym=new_pseudonym("S", db, User, User.pseudonym), username=body.username,
             password_hash=hash_password(body.password))
    u.roles = [UserRole(role=r) for r in sorted(set(body.roles))]
    db.add(u)
    db.commit()
    return schemas.UserOut(id=u.id, pseudonym=u.pseudonym, username=u.username, roles=sorted(u.role_names))


@router.post("/partner-keys", status_code=201, summary="Émettre une clé API partenaire (affichée une seule fois)")
def partner_key(body: schemas.PartnerKeyIn, user: User = Depends(admin_only), db: Session = Depends(get_db)):
    p = User(pseudonym=new_pseudonym("P", db, User, User.pseudonym))
    p.roles = [UserRole(role="partner")]
    db.add(p)
    db.flush()
    key = issue_token(db, p, "partner", None, label=body.label, scopes=body.scopes)
    db.commit()
    return {"partner_id": str(p.id), "label": body.label, "api_key": key, "scopes": body.scopes}


# ------------------------------------------------------------------ Exports
@router.post("/exports/check", summary="Contrôle de conformité (sans générer l'archive)")
def export_check(body: schemas.ExportIn, user: User = Depends(admin_only), db: Session = Depends(get_db)):
    return build_export(db, body.purpose, body.languages, load_audio=False).report


@router.post("/exports", summary="Générer l'archive WAV + CSV (refusée si non conforme)")
def export_create(body: schemas.ExportIn, user: User = Depends(admin_only), db: Session = Depends(get_db)):
    res = build_export(db, body.purpose, body.languages, load_audio=True)
    if res.errors:
        raise HTTPException(409, {"message": "Export non conforme.", "report": res.report})
    blob = write_zip(res, body.purpose)
    exp = CorpusExport(created_by=user.id, purpose=body.purpose, filters={"languages": body.languages},
                       record_count=len(res.included), excluded_count=len(res.excluded), report=res.report,
                       sha256=hashlib.sha256(blob).hexdigest())
    exp.storage_key = f"exports/{exp.id}.zip"
    get_storage().put(exp.storage_key, blob, "application/zip")
    db.add(exp)
    db.commit()
    return {"id": str(exp.id), "record_count": exp.record_count, "excluded_count": exp.excluded_count,
            "sha256": exp.sha256, "report": res.report}


@router.get("/exports", summary="Historique des exports")
def export_list(user: User = Depends(admin_only), db: Session = Depends(get_db)):
    return [{"id": str(e.id), "created_at": e.created_at, "purpose": e.purpose, "record_count": e.record_count,
             "excluded_count": e.excluded_count, "sha256": e.sha256}
            for e in db.scalars(select(CorpusExport).order_by(CorpusExport.created_at.desc()))]


@router.get("/exports/{export_id}/download", response_class=Response)
def export_download(export_id: uuid.UUID, user: User = Depends(admin_only), db: Session = Depends(get_db)):
    e = db.get(CorpusExport, export_id)
    if not e or not e.storage_key:
        raise HTTPException(404, "Export introuvable.")
    return Response(get_storage().get(e.storage_key), media_type="application/zip",
                    headers={"Content-Disposition": f'attachment; filename="EchoGuinee_corpus_{e.created_at:%Y%m%d_%H%M}.zip"'})


@router.get("/speakers/count")
def speakers_count(user: User = Depends(admin_only), db: Session = Depends(get_db)):
    return {"speakers": db.scalar(select(func.count()).select_from(Speaker))}
