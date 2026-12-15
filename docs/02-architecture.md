# 2. Architecture

## Vue d'ensemble

```
 Téléphone / navigateur                        Serveur                         Stockage
┌────────────────────────┐   HTTPS   ┌──────────────────────────┐   ┌──────────────────────┐
│ Web Next.js (PWA)      │──────────▶│ API FastAPI (monolithe   │──▶│ PostgreSQL           │
│  IndexedDB (outbox)    │  /api/v1  │  modulaire)              │   │ (métadonnées,        │
├────────────────────────┤           │  auth · catalogue ·      │   │  consentements, …)   │
│ Mobile Flutter         │──────────▶│  contributions · revue · │──▶│ S3 compatible        │
│  Drift/SQLite (outbox) │           │  export · partenaires    │   │ (WAV, images, ZIP)   │
└────────────────────────┘           └──────────────────────────┘   └──────────────────────┘
       ▲ Partenaires (clé API, lecture seule) ── /api/v1/partner/v1/*
```

**Pas de microservices** : un seul backend modulaire (un routeur par domaine). Découpage ultérieur
possible si une charge le justifie (ex. file de traitement audio FFmpeg).

## Choix techniques et justifications
| Sujet | Choix | Pourquoi |
|---|---|---|
| Authentification contributeur | Inscription **anonyme par appareil** → jeton opaque | Aucun nom / téléphone requis ; adapté aux personnes non alphabétisées |
| Authentification équipe | Identifiant + mot de passe (scrypt) → jeton 12 h | Simple, révocable |
| Partenaires | Clé API (`X-API-Key`) avec portées | Révocable, traçable |
| Jetons | Opaques, seule l'empreinte SHA-256 est stockée | Révocation immédiate, fuite de base sans effet |
| Idempotence | UUID généré **sur l'appareil** = clé primaire | Un renvoi après coupure renvoie 200 `duplicate`, jamais de doublon |
| Anti-doublon de contenu | SHA-256 du WAV unique | Bloque le même audio envoyé deux fois sous deux ID |
| Audio | Le client produit du WAV 16 kHz mono ; le **serveur revérifie** (RIFF, PCM, fréquence, canaux, durée réelle, parole) ; `ffprobe` en contre-vérification si installé | Ne jamais faire confiance au client |
| Statuts | `pending_annotation → annotated → validated / rejected`, `withdrawn` | Simple et auditable |
| Récompenses | Grand livre `reward_events` : `pending` puis `confirmed` à la validation, `cancelled` au rejet/retrait | Qualité avant quantité, anti-fraude |
| Langues | Table `languages` (+ variantes, consignes audio par langue) | Ajout d'une langue sans modifier le code |
| Export | Colonnes définies dans `export_schema.json` | Alignement sur le schéma officiel sans toucher au code |

## Contrats d'API (préfixe `/api/v1`, documentation OpenAPI sur `/docs`)
| Méthode | Route | Rôle |
|---|---|---|
| POST | `/auth/device` | public |
| POST | `/auth/login` · GET `/auth/me` | équipe / tous |
| GET | `/languages` `/intents` `/prompts` `/images/{id}` `/consent/current` `/instructions/{key}?lang=` | public |
| PUT/GET | `/me/speaker` | contributeur |
| POST | `/consents` · GET `/me/consents` | contributeur |
| POST | `/consents/{id}/withdraw` (code de retrait) | public (code) |
| POST | `/recordings` (multipart : `metadata` JSON + `audio` WAV) | contributeur |
| GET | `/me/recordings` `/me/rewards` · `/recordings/{id}/audio` | contributeur / équipe |
| POST | `/texts` | contributeur |
| GET | `/review/queue?stage=annotation|validation&language=` | annotateur / validateur |
| POST | `/recordings/{id}/annotations` | annotateur |
| POST | `/recordings/{id}/validations` | validateur (≠ annotateur, ≠ contributeur) |
| GET | `/admin/stats` `/admin/recordings` | équipe |
| POST | `/admin/staff` `/admin/partner-keys` `/admin/exports/check` `/admin/exports` | admin |
| GET | `/admin/exports` `/admin/exports/{id}/download` | admin |
| GET/PATCH | `/admin/staff` `/admin/staff/{id}` · GET/DELETE `/admin/partner-keys/{id}` | admin |
| GET/POST/PATCH | `/admin/languages` · POST/DELETE `/admin/instructions` · GET/POST/PATCH `/admin/prompts` | admin |
| GET | `/review/texts` · POST `/texts/{id}/review` | validateur |
| GET | `/quiz/next?lang=` `/quiz/audio/{code}` · POST `/quiz/answer` | contributeur |
| GET | `/community/stats` (public, agrégé) · `/me/progress` | public / contributeur |
| GET | `/partner/v1/intents` `/partner/v1/intents/{code}/expressions?lang=` | partenaire |

## Flux de synchronisation (web, identique sur mobile)
1. Arrêt du micro → WAV créé → **écrit immédiatement** dans IndexedDB (`draft`).
2. « Envoyer » → `pending` → tentative d'envoi.
3. Succès (201 ou 200 `duplicate`) → `sent`, l'audio local est libéré.
4. Réseau coupé / 5xx / 401 / 429 → reste `pending`, nouvel essai à l'événement `online` et toutes les 30 s.
5. Refus métier (422, 403, 409) → `failed` avec le message, visible dans « Mes contributions » (jamais supprimé en silence).

**Limite connue** : la première utilisation (inscription de l'appareil, fiche locuteur, consentement) exige une connexion,
car le consentement doit être enregistré côté serveur avant toute collecte. Ensuite, l'enregistrement fonctionne hors ligne.

## Conventions
- Code et identifiants en anglais, textes d'interface et messages d'erreur en français (puis traduits/audio).
- Langues : codes ISO 639-3 (`fuf` pular, `sus` soussou, `emk` maninka, `kss`, `gkp`, `lom`).
- Dates en UTC ISO 8601. Durées en secondes (float, 3 décimales).
- Un champ inconnu reste **vide / NULL**, jamais déduit ni inventé.

## Structure des projets
```
EchoGuinee/
├── backend/                FastAPI
│   ├── app/
│   │   ├── main.py         création de l'app, CORS, routeurs
│   │   ├── config.py       variables ECHO_*
│   │   ├── db.py models.py schemas.py
│   │   ├── security.py     jetons, mots de passe, rôles
│   │   ├── audio.py        vérification WAV réelle
│   │   ├── storage.py      local / S3
│   │   ├── export.py export_schema.json
│   │   ├── services.py seed.py
│   │   └── routers/        auth, catalog, contributions, review, admin, partner
│   ├── migrations/0001_initial.sql   (généré : python -m scripts.dump_schema)
│   ├── scripts/            dump_schema.py, smoke_e2e.py
│   └── tests/              pytest (audio + parcours complet)
├── web/                    Next.js 15 + TypeScript
│   ├── app/                pages (citoyen + /equipe)
│   ├── components/         Icon, ui, StaffShell
│   └── lib/                api, session, recorder, outbox
├── mobile/                 Flutter (étape suivante — voir 04-plan.md)
├── docs/
└── docker-compose.yml      PostgreSQL + MinIO + API
```

### Structure Flutter prévue (`mobile/`)
```
lib/
  main.dart  app.dart (GoRouter)
  core/      api_client.dart (dio), theme.dart (charte), env.dart
  data/      db/ (Drift : outbox, prompts, languages), repositories/
  features/  welcome/ consent/ profile/ record/ (package `record` → WAV 16 kHz mono)
             contributions/ games/ images/ texts/
  sync/      sync_service.dart (workmanager + connectivity_plus)
```
Même contrat d'API, même logique d'outbox que le web (`web/lib/outbox.ts` sert de référence).
