# EchoGuinée — *Nos langues. Nos voix. Notre avenir.*

Plateforme participative de **collecte, d'annotation, de validation et d'export** de données linguistiques
en langues guinéennes. EchoGuinée **n'entraîne aucun modèle d'IA** et **n'exécute aucune transaction** :
elle constitue un patrimoine de données fiable, exploitable par des services tiers.

| Dossier | Contenu |
|---|---|
| `backend/` | API Python FastAPI (PostgreSQL ou SQLite en dev, stockage local ou S3) |
| `web/` | Application Next.js : parcours citoyen + espace équipe (installable sur téléphone) |
| `mobile/` | Application Flutter contributeur : six modules, hors ligne d'abord (voir `mobile/README.md`) |
| `docs/` | Audit, architecture, modèle de données, plan et limites |
| `EchoGuinee_Prototype_Interactif.html` | Prototype d'origine, conservé comme référence |

## Démarrage rapide (Windows, développement)

Prérequis : Python 3.12+, Node.js 20+.

```powershell
# 1. API
cd backend
python -m venv .venv
.venv\Scripts\python -m pip install -r requirements.txt
.venv\Scripts\python -m app.seed --demo        # affiche les mots de passe admin / annotateur / validateur
.venv\Scripts\python -m uvicorn app.main:app --port 8010
# Documentation OpenAPI : http://localhost:3000/api/v1/docs (via le site) ou http://127.0.0.1:8010/api/v1/docs
```

```powershell
# 2. Web (autre terminal)
cd web
npm install
# (le site appelle l API sur le port 8010 par défaut ; autre port : $env:ECHO_API_URL="http://127.0.0.1:XXXX" avant le build)
npm run build; npm run start                    # http://localhost:3000
```

> Le micro n'est autorisé par les navigateurs qu'en **HTTPS** ou sur **localhost**.

### Sur un téléphone (même Wi-Fi) — application installable

```powershell
cd web
npm run build; npm run start      # site sur le port 3000
npm run https-lan                 # autre terminal : relais HTTPS sur le port 3443 (certificat auto-signé, dossier web/certs)
```

Sur le téléphone : ouvrir `https://<IP du PC>:3443` (l'IP s'affiche au lancement), accepter l'avertissement de
certificat, puis menu du navigateur → « Ajouter à l'écran d'accueil ». Si Windows demande l'accès réseau pour Node,
n'autoriser que les **réseaux privés**.

Hors connexion : après une première ouverture en ligne, l'application s'ouvre sans réseau, les phrases sont gardées
sur l'appareil, l'enregistrement est stocké dans le téléphone (IndexedDB) et envoyé automatiquement au retour du réseau.
L'API et les pages équipe ne sont jamais mises en cache.

## Tests

```powershell
cd backend
.venv\Scripts\python -m pytest -q                # 18 tests : audio, parcours complet, administration, quiz, textes
# Test de fumée contre les serveurs lancés (crée de vraies données de démonstration) :
.venv\Scripts\python -m scripts.smoke_e2e --base http://127.0.0.1:3000 --admin admin:MDP --annotator annotateur:MDP --validator validateur:MDP
```

## Production (PostgreSQL + MinIO)

```bash
docker compose up -d --build
docker compose exec api python -m app.seed
```
Le schéma est créé par `backend/migrations/0001_initial.sql` (régénérer avec `python -m scripts.dump_schema`).

## Parcours de démonstration (hackathon)
1. `http://localhost:3000` → choisir **Pular** → Commencer.
2. **Enregistrer ma voix** → profil (facultatif) → consentement (noter le code de retrait).
3. Écouter « l'idée à dire » → appuyer sur le micro → parler → réécouter → Envoyer.
4. **Jeux → Mon téléphone** : demander un pass Internet dans sa langue (intention `ACHAT_PASS_INTERNET`, simulation).
5. Espace équipe (`/equipe/connexion`) : *annotateur* transcrit → *validateur* (autre personne) valide.
6. *admin* → **Exports** : contrôle de conformité puis archive ZIP au schéma officiel : `donnees.csv` (`id_son, fichier, phrase_fr, debut_s, fin_s, locuteur, genre, âge, région, statut`, identifiants `E100041` / `L1007`, UTF-8 avec BOM) + `donnees.xlsx` (même tableau, pour Excel) + `audios/*.wav` + `metadonnees.csv`. Chaque ligne est contrôlée au format officiel ; une ligne hors format est exclue avec sa raison.
7. API partenaire : `POST /api/v1/admin/partner-keys` puis
   `GET /api/v1/partner/v1/intents/ACHAT_PASS_INTERNET/expressions?lang=fuf` avec l'en-tête `X-API-Key`.

## À faire avant livraison
- Faire confirmer par les organisateurs les détails du schéma CSV (tirets des tranches d'âge, genre « X »).
- Enregistrer les consignes audio dans les langues pilotes.
- Voir `docs/04-plan-et-limites.md`.
