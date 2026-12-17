# Intégration de la logique Echo Guinée (branche `logique-echo`)

Projet principal : **EchoGuinée** (`mobile/` Flutter + Drift, `backend/` FastAPI, `web/` Next.js).
Projet source : **`echo_logique/`** sur la branche `logique-echo` (logique Dart sans interface, stockage sqlite3).
Le projet source **n'a pas été modifié**. Chaque logique retenue a été **portée** dans l'architecture
d'EchoGuinée (Drift côté mobile, FastAPI côté serveur), avec des tests.

## 1. Cartographie des fonctionnalités

| Besoin | EchoGuinée (avant) | echo_logique | Décision |
|---|---|---|---|
| Collecte et enregistrement audio | `screens/record.dart`, `data/recorder.dart` | `human_audio.dart`, `mission.dart` | Gardé tel quel (doublon) |
| Contrôle qualité audio | `data/wav.dart` + `backend/app/audio.py` | `acoustics.dart` | Gardé ; saturation ajoutée à l'export |
| Écoute, réécoute, refaire, supprimer | onglet « Moi » | `phrase_audio.dart` | Gardé |
| Langues locales | serveur + cache | `linguistics.dart` (`LanguageProfile`) | Gardé ; normalisation portée pour le lexique |
| Voix ↔ texte local ↔ français | annotation (transcription, sens) + référence | `lexicon.dart`, `voice_match.dart` | Lexique porté (paires validées seulement) |
| Traduire et composer | — | `Dictionary.compose`, `phrases.dart` | **Non porté** (voir § 4) |
| Mots et phrases de référence | consignes (`prompts`) | `seed.dart` (dictionnaire en fichiers) | Gardé ; objets à nommer ajoutés |
| Images | 16 scènes, décrire + nommer | `media_rights.dart` (photos perso) | Gardé ; photos perso non portées |
| Validation | humaine, côté équipe (web) | vote communautaire local (`community.dart`, `consensus.dart`) | **Non porté** (voir § 4) |
| Comparaison des enregistrements | empreinte SHA-256 (doublon exact) | quasi-doublons, `voice_match.dart` | Quasi-doublons portés à l'export |
| Couverture des voix | — | `voice_coverage.dart` | **Porté** |
| Quiz, jeux, défis | quiz, missions, défis, paires, défi du jour | `challenges.dart` | Déjà intégré (commit 4bcfb60) |
| Consentement | document versionné, usages, code de retrait | `media_rights.dart` (`CcChoice`) | **CC BY 4.0 explicite porté** |
| Export | ZIP au format officiel, contrôles | `dataset_export.dart`, `export_checks.dart`, `datasheet.dart` | **Découpes, quasi-doublons, fiche portés** |
| Paramètres | `screens/settings.dart` | `community.saveConfig` | Gardé |
| Synchronisation différée | file Drift + reprise automatique, idempotente | `sync.dart`, `bundle.dart` (lots entre téléphones) | Gardé ; lots entre téléphones non portés |
| Import de ressources | pages équipe (phrases, langues) | `importer.dart` (CSV, XLSX, ZIP) | Non porté |

## 2. Ce qui a été intégré

### Licence CC BY 4.0 sur accord explicite
- Nouvel usage `public_cc_by`, **case à part, jamais cochée d'avance** (mobile `screens/consent.dart`, web `app/consentement/page.tsx`).
  Il faut toujours au moins un usage de base ; la publication ouverte seule ne suffit pas.
- Document de consentement **1.1** (nouveau texte). Les accords donnés sur la 1.0 ne sont **jamais transformés** :
  ils n'autorisent pas la publication.
- Export « Publication ouverte » : seules les voix dont la personne a coché la case. Colonne `licence` dans
  `metadonnees.csv` (« CC BY 4.0 » ou « usage restreint »), licence dans `README.md` et `datasheet.md`.

### Qualité du jeu de données à l'export (`backend/app/dataset_quality.py`)
- **Découpes par locuteur** `train / validation / test` : une voix n'est jamais dans deux découpes. Même règle
  et même empreinte que `export_checks.dart` (80/10/10 dès 10 locuteurs ; 3 à 9 : dernier en test ; moins de 3 : tout en train).
  Fichiers `splits/*.csv` + colonne `decoupe`.
- **Quasi-doublons écartés** : même durée, même enveloppe d'amplitude (règle d'origine) **et** même hauteur
  (passages par zéro, ajouté : deux sons purs de hauteurs différentes avaient la même enveloppe).
- **Saturation** : prise écartée au-delà de 0,5 % d'échantillons saturés.
- **Fiche de données** `datasheet.md` + `stats.json` : répartition par découpe, langue, domaine, mot/phrase,
  voix distinctes par référence, contrôles, limites, prises écartées.
- Colonne `type_texte` (mot / phrase).

### Couverture des voix
- Serveur : `GET /api/v1/prompts/coverage?lang=` → voix distinctes par consigne et mes consignes déjà dites.
- Mobile : `data/coverage.dart` (`prioritizeByVoices`, règle de `voice_coverage.dart`). En mode guidé,
  d'abord les phrases que je n'ai pas dites, puis les moins couvertes. Hors connexion : dernière couverture
  connue + mes prises gardées sur le téléphone. L'écran affiche « N voix déjà ».

### Lexique (voix ↔ texte local ↔ français)
- Serveur : `GET /api/v1/lexicon?lang=` → paires **validées par une autre personne**, consentement actif
  couvrant l'éducation (même règle que le quiz), voix distinctes, jusqu'à 3 extraits à écouter.
- Mobile : écran `screens/lexicon.dart` (Textes → icône livre), recherche en français ou dans la langue
  (normalisation de `linguistics.dart` : NFC, espaces, apostrophes, minuscules), gardé hors connexion.
  Mot absent : **« Proposer ma traduction »** (contribution texte relue ensuite). Aucune traduction fabriquée.

### Hors connexion dès le premier lancement
Avant : sans réseau, un téléphone neuf restait bloqué au choix de la langue, à la fiche de voix et au
consentement (tout venait du serveur). Une fois ces étapes faites en ligne, l'enregistrement hors ligne marchait.
Maintenant :
- **Catalogue embarqué** `mobile/assets/offline/catalogue.json` (langues, phrases guidées, missions, texte du
  consentement 1.1), installé seulement si rien n'a encore été reçu ; le serveur le remplace dès qu'il répond.
- **Fiche de voix** gardée sur le téléphone si le serveur est injoignable.
- **Consentement** : identifiant et code de retrait créés sur le téléphone (même format que le serveur), accord
  gardé et marqué « donné hors connexion ». Le serveur l'accepte plus tard, sans doublon (même identifiant).
- **Envoi automatique** (au démarrage, toutes les 30 s, au retour du réseau) : inscription, fiche, accord, PUIS
  voix et textes. Tant que l'accord n'est pas reçu, les voix attendent (jamais refusées).
- **Phrase retrouvée par son texte** si son numéro diffère sur le serveur ; sinon voix sans consigne, jamais
  rattachée à une autre phrase.
- Test de bout en bout `mobile/integration_test/hors_ligne_test.dart` : premier lancement sans serveur,
  puis retour du réseau sans aucune action manuelle.

Encore en ligne au premier lancement : images (fichiers non embarqués), quiz, lexique, défis, classement.

## 3. Fichiers

Créés : `backend/app/dataset_quality.py`, `mobile/assets/offline/catalogue.json`, `mobile/integration_test/hors_ligne_test.dart`, `mobile/lib/data/coverage.dart`, `mobile/lib/data/lexicon.dart`,
`mobile/lib/screens/lexicon.dart`, `mobile/test/coverage_test.dart`, `mobile/test/lexicon_test.dart`, ce document.

Modifiés : `backend/app/export.py`, `backend/app/export_schema.json`, `backend/app/models.py`,
`backend/app/schemas.py`, `backend/app/seed.py`, `backend/app/routers/catalog.py`,
`backend/app/routers/community.py`, `backend/tests/test_flow.py`, `backend/tests/test_enrichment.py`,
`mobile/lib/app.dart`, `mobile/lib/screens/consent.dart`, `mobile/lib/screens/record.dart`,
`mobile/lib/screens/texts.dart`, `mobile/lib/screens/profile.dart`, `mobile/lib/screens/settings.dart`, `mobile/lib/data/session.dart`, `mobile/lib/data/sync.dart`, `mobile/lib/main.dart`, `mobile/pubspec.yaml` (dossier d'assets), `mobile/integration_test/parcours_test.dart`, `backend/app/routers/contributions.py`, `web/app/consentement/page.tsx`, `web/app/equipe/exports/page.tsx`.

Dépendances ajoutées : **aucune** (`unorm_dart` et `crypto` étaient déjà là depuis la fusion de `moteur-echo`).

## 4. Non intégré, et pourquoi

- **Vote communautaire local** (`community.dart`, `consensus.dart`) : réputation, score de Wilson, votes
  stockés sur chaque téléphone. EchoGuinée valide côté serveur, par une personne de l'équipe distincte du
  contributeur et de l'annotateur. Les deux modèles se contredisent ; le porter demande une décision d'équipe.
- **Lots entre téléphones** (`bundle.dart`) : échange de fichiers ZIP de contributions et d'évaluations entre
  appareils. Hors périmètre du serveur central actuel.
- **« Traduire et composer »** (`Dictionary.compose`, `selectClips`) : assemble des traductions mot à mot.
  Une phrase recomposée n'est pas une traduction vérifiée ; le lexique ne montre donc que des paires validées.
- **Rapprochement de voix** (`voice_match.dart`, `recognizePrompt`) : devine la consigne dite par comparaison
  acoustique. Correspondance incertaine : non utilisée pour remplir des données.
- **Reconnaissance vocale** : aucun moteur compatible n'est intégré ; rien n'est simulé.
- **Dictionnaire de départ** (`seed.dart`) : les fichiers `assets/dictionary/` ne sont pas dans la branche.
- **Photos personnelles avec licence** (`media_rights.dart`) et **import CSV/XLSX/ZIP** (`importer.dart`).

## 5. Tests

| Commande | Où | Résultat |
|---|---|---|
| `pytest` (backend) | local, base SQLite jetable | voir le rapport de la session |
| `flutter analyze` | local | aucun problème |
| `flutter test` | local, sans serveur ni appareil | voir le rapport de la session |
| `flutter test integration_test -d windows` | Windows + API jetable (port libre) | voir le rapport de la session |

Tests ajoutés : licence CC BY (accord explicite, jamais déduit), quasi-doublon écarté, découpes par locuteur,
fiche de données, couverture des voix (serveur et tri mobile), lexique (paires validées seulement, recherche,
mot absent sans résultat inventé).

## 6. Limites restantes

- La couverture compte les voix non rejetées (pas seulement validées) pour réagir vite ; un locuteur est un pseudonyme.
- Les téléphones ayant déjà accepté la version 1.0 ne voient pas la case CC BY tant qu'ils ne refont pas un consentement.
- L'écoute dans le lexique demande Internet (le texte, lui, reste disponible hors connexion).
- La détection de quasi-doublons compare chaque prise aux prises déjà retenues : coût quadratique, acceptable
  pour quelques milliers de prises par export.
