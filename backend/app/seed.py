"""Données de référence : langues, intentions, consignes, texte de consentement, comptes.

Usage :
    python -m app.seed            # référentiels + compte admin (mot de passe affiché une fois)
    python -m app.seed --demo     # + comptes annotateur/validateur de démonstration
Idempotent : peut être relancé sans créer de doublons.
"""
from __future__ import annotations

import secrets
import sys

from sqlalchemy import select
from sqlalchemy.orm import Session

from .config import get_settings
from .db import Base, SessionLocal, engine
from .models import ConsentDocument, Intent, Language, LanguageVariant, MediaImage, Prompt, User, UserRole
from .security import hash_password
from .scenes import SCENES

# Un objet bien visible par image, à nommer dans sa langue : donne des paires mot français ↔ voix.
OBJETS = {
    "images/marche.svg": "le riz", "images/telephone.svg": "le téléphone", "images/ecole.svg": "le tableau",
    "images/sante.svg": "le médicament", "images/gare.svg": "le minibus", "images/cuisine.svg": "la marmite",
    "images/champ.svg": "la houe", "images/peche.svg": "la pirogue", "images/pluie.svg": "le parapluie",
    "images/football.svg": "le ballon", "images/repas.svg": "le plat", "images/puits.svg": "le bidon",
    "images/kiosque.svg": "le crédit téléphonique", "images/moto.svg": "la moto", "images/couture.svg": "la machine à coudre",
    "images/fete.svg": "le djembé",
}
from .storage import get_storage

# (iso, nom FR, nom natif, collecte ouverte, ordre)
LANGUAGES = [
    ("fuf", "Pular", "Pular", True, 1),
    ("sus", "Soussou", "Sosoxui", True, 2),
    ("emk", "Maninka", "Maninkakan", True, 3),
    ("kss", "Kissi", "Kissi", False, 4),
    ("gkp", "Guerzé (Kpèlè)", "Kpɛlɛ", True, 5),
    ("lom", "Toma (Loma)", "Lörmàà", False, 6),
]

INTENTS = [
    ("ACHAT_PASS_INTERNET", "telecom", "Acheter un forfait Internet", ["volume", "montant", "duree"]),
    ("CONSULTATION_SOLDE", "telecom", "Consulter son solde", []),
    ("ACHAT_CREDIT", "telecom", "Acheter du crédit de communication", ["montant"]),
    ("TRANSFERT_ARGENT", "telecom", "Envoyer de l'argent", ["montant", "destinataire"]),
    ("DEMANDER_PRIX", "commerce", "Demander le prix d'un produit", ["objet", "quantite"]),
    ("SALUTATION", "quotidien", "Saluer quelqu'un", []),
    ("DEMANDER_CHEMIN", "transport", "Demander son chemin", ["destination"]),
    ("SIGNALER_SYMPTOME", "sante", "Décrire un symptôme", ["symptome"]),
]

# Références de SENS (pas des phrases à lire en français).
PROMPTS = [
    ("sentence", "telecom", "Je veux acheter un pass Internet de 2 Go.", "ACHAT_PASS_INTERNET", {"volume": "2Go"}),
    ("sentence", "telecom", "Je veux consulter mon solde.", "CONSULTATION_SOLDE", {}),
    ("sentence", "telecom", "Je veux acheter du crédit de 5 000 francs.", "ACHAT_CREDIT", {"montant": "5000"}),
    ("sentence", "telecom", "Envoie 10 000 francs à mon frère.", "TRANSFERT_ARGENT",
     {"montant": "10000", "destinataire": "frère"}),
    ("sentence", "commerce", "Combien coûte le kilo de riz ?", "DEMANDER_PRIX", {"objet": "riz", "quantite": "1kg"}),
    ("sentence", "quotidien", "Bonjour, comment allez-vous ?", "SALUTATION", {}),
    ("sentence", "transport", "Où se trouve la gare routière ?", "DEMANDER_CHEMIN", {"destination": "gare routière"}),
    ("sentence", "sante", "J'ai de la fièvre depuis hier.", "SIGNALER_SYMPTOME", {"symptome": "fièvre"}),
    ("game", "telecom", "Tu veux un forfait Internet de 5 000 francs : demande-le dans ta langue.",
     "ACHAT_PASS_INTERNET", {"montant": "5000"}),
    ("game", "commerce", "Au marché, demande le prix d'un kilo de riz.", "DEMANDER_PRIX",
     {"objet": "riz", "quantite": "1kg"}),
]

CONSENT_V1 = """Pourquoi ? EchoGuinée constitue un patrimoine de données en langues guinéennes (voix, textes) \
pour que les services numériques puissent un jour comprendre nos langues. EchoGuinée n'entraîne pas \
d'intelligence artificielle et n'exécute aucune transaction.

Ce que nous enregistrons : ta voix (une phrase par fichier), ta langue, et, si tu le souhaites, ton genre, \
ta tranche d'âge et ta région. Jamais ton nom ni ton numéro de téléphone.

Ta voix peut permettre de te reconnaître. Elle est stockée de façon protégée et n'est partagée qu'après \
validation, uniquement pour les usages que tu choisis.

Tu peux refuser sans aucune conséquence, et retirer ton accord à tout moment avec ton code de retrait : \
tes enregistrements sont alors supprimés de nos serveurs. Les copies déjà transmises à des partenaires \
avant le retrait ne peuvent pas être rappelées automatiquement ; elles sont signalées comme retirées.

La collecte vocale est réservée aux personnes de 18 ans et plus dans cette version."""

# Version 1.1 : ajoute la publication ouverte (CC BY 4.0), à cocher à part. Les accords donnés sur la
# version 1.0 ne l'autorisent jamais : ils ne sont pas transformés.
CONSENT_V1_1 = CONSENT_V1 + """

Publication ouverte (facultatif, à cocher à part) : si tu l'acceptes, tes enregistrements validés peuvent \
être publiés pour tout le monde sous la licence Creative Commons CC BY 4.0 (réutilisation libre en citant \
« contributeurs et contributrices EchoGuinée »). Une copie publiée ne peut plus être rappelée ; ton retrait \
arrête les publications suivantes. Sans cette case, ta voix n'est jamais redistribuée publiquement."""

IMAGE_MARKET = """<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 640 400" role="img" aria-label="Scène de marché">
<rect width="640" height="400" fill="#F2F5F8"/><rect x="0" y="300" width="640" height="100" fill="#E3E8EE"/>
<path d="M80 150 L320 90 L560 150 Z" fill="#F57C00"/><rect x="110" y="150" width="420" height="20" fill="#0B1F3B"/>
<rect x="130" y="170" width="12" height="130" fill="#0B1F3B"/><rect x="498" y="170" width="12" height="130" fill="#0B1F3B"/>
<rect x="150" y="240" width="340" height="60" rx="6" fill="#C9D3DE"/>
<ellipse cx="200" cy="232" rx="38" ry="16" fill="#E7C07A"/><text x="200" y="237" font-size="14" text-anchor="middle" fill="#0B1F3B">riz</text>
<circle cx="290" cy="226" r="16" fill="#D64B2A"/><circle cx="316" cy="228" r="16" fill="#D64B2A"/><circle cx="302" cy="210" r="16" fill="#D64B2A"/>
<ellipse cx="400" cy="226" rx="26" ry="18" fill="#F2A33A"/><ellipse cx="440" cy="230" rx="22" ry="16" fill="#7BA84A"/>
<circle cx="580" cy="230" r="22" fill="#0B1F3B"/><rect x="560" y="252" width="40" height="70" rx="12" fill="#0B1F3B"/>
</svg>"""

IMAGE_PHONE = """<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 640 400" role="img" aria-label="Personne utilisant un téléphone">
<rect width="640" height="400" fill="#F2F5F8"/><circle cx="250" cy="130" r="50" fill="#0B1F3B"/>
<rect x="190" y="190" width="120" height="180" rx="40" fill="#0B1F3B"/>
<rect x="340" y="110" width="120" height="220" rx="18" fill="#0B1F3B"/><rect x="352" y="130" width="96" height="170" rx="6" fill="#FFFFFF"/>
<rect x="364" y="150" width="72" height="14" rx="4" fill="#F57C00"/><rect x="364" y="176" width="56" height="10" rx="3" fill="#C9D3DE"/>
<rect x="364" y="196" width="64" height="10" rx="3" fill="#C9D3DE"/><rect x="364" y="250" width="72" height="30" rx="8" fill="#F57C00"/>
<path d="M300 230 Q330 220 345 200" stroke="#0B1F3B" stroke-width="22" fill="none" stroke-linecap="round"/>
</svg>"""


def _ensure_image(db: Session, key: str, concept: str, alt: str, svg: str) -> MediaImage:
    img = db.scalar(select(MediaImage).where(MediaImage.storage_key == key))
    get_storage().put(key, svg.encode("utf-8"), "image/svg+xml")
    if not img:
        img = MediaImage(storage_key=key, concept=concept, alt_fr=alt, license="CC BY 4.0 — EchoGuinée")
        db.add(img)
        db.flush()
    return img


def _ensure_staff(db: Session, username: str, password: str, roles: list[str]) -> bool:
    if db.scalar(select(User).where(User.username == username)):
        return False
    u = User(pseudonym="S" + secrets.token_hex(3).upper(), username=username, password_hash=hash_password(password))
    u.roles = [UserRole(role=r) for r in roles]
    db.add(u)
    return True


def run(demo: bool = False) -> dict[str, str]:
    Base.metadata.create_all(engine)
    created: dict[str, str] = {}
    with SessionLocal() as db:
        langs = {}
        for iso, fr, native, open_, order in LANGUAGES:
            lang = db.scalar(select(Language).where(Language.iso_code == iso))
            if not lang:
                lang = Language(iso_code=iso, name_fr=fr, native_name=native, collection_enabled=open_, sort_order=order)
                db.add(lang)
                db.flush()
            elif iso == "gkp" and lang.name_fr == "Kpèlè":
                # Mise à niveau unique des bases créées avant : le guerzé est
                # ouvert à la collecte. Un choix ultérieur de l'admin est respecté.
                lang.name_fr, lang.collection_enabled = fr, open_
            langs[iso] = lang
        if not db.scalar(select(LanguageVariant).where(LanguageVariant.code == "fuuta-jallon")):
            db.add(LanguageVariant(language_id=langs["fuf"].id, code="fuuta-jallon", name="Pular du Fouta-Djalon"))

        intents = {}
        for code, domain, label, params in INTENTS:
            it = db.scalar(select(Intent).where(Intent.code == code))
            if not it:
                it = Intent(code=code, domain=domain, label_fr=label, parameters=params)
                db.add(it)
                db.flush()
            intents[code] = it

        fr_none = None  # la langue de la référence de sens est le français, mais ce n'est pas une langue de collecte
        for kind, domain, text, intent, params in PROMPTS:
            if not db.scalar(select(Prompt).where(Prompt.text_ref == text)):
                db.add(Prompt(kind=kind, domain=domain, text_ref=text, text_ref_language_id=fr_none,
                              intent_id=intents[intent].id, params=params))
        market = _ensure_image(db, "images/marche.svg", "marché", "Étal de marché : riz, tomates, fruits", IMAGE_MARKET)
        phone = _ensure_image(db, "images/telephone.svg", "téléphone", "Une personne consulte son téléphone", IMAGE_PHONE)
        scenes = [(market, "Décris ce que tu vois au marché.", "quotidien", "images/marche.svg"),
                  (phone, "Décris ce que fait cette personne.", "quotidien", "images/telephone.svg")]
        # Scènes supplémentaires du quotidien (app/scenes.py)
        for key, concept, alt, text, domain, svg in SCENES:
            scenes.append((_ensure_image(db, key, concept, alt, svg), text, domain, key))
        for img, text, domain, key in scenes:
            if not db.scalar(select(Prompt).where(Prompt.image_id == img.id, Prompt.text_ref == text)):
                db.add(Prompt(kind="image", domain=domain, text_ref=text, image_id=img.id, params={}))
            # Juste après la description : nommer un objet de l'image (traduction d'un mot français)
            objet = OBJETS.get(key)
            name = f"Comment dit-on « {objet} » dans ta langue ?" if objet else None
            if name and not db.scalar(select(Prompt).where(Prompt.image_id == img.id, Prompt.text_ref == name)):
                db.add(Prompt(kind="image", domain=domain, text_ref=name, image_id=img.id, params={"objet_fr": objet}))

        if not db.scalar(select(ConsentDocument).where(ConsentDocument.version == "1.0")):
            db.add(ConsentDocument(version="1.0", title="Ta voix, tes droits", body=CONSENT_V1, is_current=False))
        if not db.scalar(select(ConsentDocument).where(ConsentDocument.version == "1.1")):
            for old in db.scalars(select(ConsentDocument).where(ConsentDocument.is_current.is_(True))):
                old.is_current = False
            db.add(ConsentDocument(version="1.1", title="Ta voix, tes droits", body=CONSENT_V1_1, is_current=True))

        s = get_settings()
        admin_pw = s.bootstrap_admin_password or secrets.token_urlsafe(12)
        if _ensure_staff(db, s.bootstrap_admin_username, admin_pw, ["admin", "annotator", "validator"]):
            created[s.bootstrap_admin_username] = admin_pw
        if demo:
            for name, roles in (("annotateur", ["annotator"]), ("validateur", ["validator"])):
                pw = secrets.token_urlsafe(9)
                if _ensure_staff(db, name, pw, roles):
                    created[name] = pw
        db.commit()
    return created


if __name__ == "__main__":
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(encoding="utf-8")  # console Windows
    accounts = run(demo="--demo" in sys.argv)
    print("Référentiels EchoGuinée en place.")
    for user, pw in accounts.items():
        print(f"  Compte créé : {user} / {pw}   (notez-le, il ne sera plus affiché)")
    if accounts and "--demo" in sys.argv:
        # Démonstration locale uniquement : fichier hors dépôt (backend/data est ignoré par git).
        from datetime import datetime
        from pathlib import Path

        out = Path(__file__).resolve().parent.parent / "data" / "COMPTES_DEMO.txt"
        out.parent.mkdir(parents=True, exist_ok=True)
        lines = [f"Comptes de démonstration LOCAUX (créés le {datetime.now():%d/%m/%Y à %H:%M})"]
        lines += [f"{u} / {p}" for u, p in accounts.items()]
        lines.append("Ne pas utiliser en production. Ancienne base : data/archive-*.")
        out.write_text("\n".join(lines) + "\n", encoding="utf-8")
        print(f"  Mots de passe enregistrés dans {out}")
