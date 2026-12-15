# 1. Audit du prototype HTML (`EchoGuinee_Prototype_Interactif.html`)

Audit réalisé le 15/12/2026 sur le fichier de 101 lignes (3 scripts superposés) et sur la maquette
`EchoGuinée _ Parcours vocal et tableau de bord.png`.

## Ce qui fonctionne réellement

| Fonction | Réalité | Commentaire |
|---|---|---|
| Accès micro + `MediaRecorder` | ✅ réel | Nécessite HTTPS ou localhost |
| Conversion WAV 16 kHz mono 16 bits | ✅ réel | Décodage + `OfflineAudioContext` : bonne approche, **reprise** dans `web/lib/recorder.ts` |
| Mesure de durée et bornes de parole | ✅ réel | Seuil d'énergie adaptatif, **repris** côté client et côté serveur |
| Stockage IndexedDB | ✅ réel | Base `echoguinee_local_v2` |
| Export ZIP (WAV + CSV) | ✅ réel | ZIP écrit à la main (CRC32), fonctionnel |
| Validation « croisée » | ⚠️ simulée | Identité du validateur = champ texte libre : n'importe qui tape un autre nom |
| Consentement | ⚠️ partiel | Cases à cocher locales, code de retrait affiché par `alert()`, aucune trace serveur |
| Quiz, Jeux, Classements, Défis, DataHub | ❌ simulés | Chiffres fictifs (600 audios, 480 validés, 6 800/10 000…), `fakeAudio()` |
| Synchronisation serveur | ❌ absente | « Aucun serveur » (affiché honnêtement dans le pied de page) |
| API partenaire | ❌ illustrative | URL `GET /api/v1/intents/...` sans serveur |

## Forces à conserver
- Honnêteté des mentions (« simulation », « données fictives ») : **principe conservé**.
- Parcours inclusif : pas d'obligation d'écrire, réponse vocale, images.
- Intentions télécom (ACHAT_PASS_INTERNET, CONSULTATION_SOLDE…) : **reprises** comme référentiel.
- Notion de majorité obligatoire et de protection des mineurs.

## Erreurs techniques
1. **Trois couches de monkey-patching** : `render`, `go`, `capture`, `startVoice`, `submitVoice`, `exportCorpus` sont redéfinis 2 à 3 fois. L'ordre d'exécution détermine le comportement : impossible à maintenir ou tester.
2. `S.contributions` mélange contributions fictives et réelles (`filter(x=>x.blob)` partout).
3. Identifiants `E + Date.now()` puis `E + device + séquence localStorage` : collision possible entre appareils (seq locale), et deux schémas d'ID coexistent.
4. La durée est contrôlée deux fois avec deux sources (chronomètre puis WAV) — la première (`R.elapsed`) est fausse si le traitement est lent.
5. CSV exporté en deux schémas différents selon la couche qui s'exécute ; colonne `âge` accentuée.
6. `langIso` calculé pour 3 langues seulement : toute autre langue exporte une valeur vide **sans signalement**.
7. Le formulaire de consentement de la page d'enregistrement est forcé à `checked=true` par la 3ᵉ couche (`startVoice` surchargé) : le consentement affiché n'est pas celui réellement donné.
8. Pas de gestion de l'erreur `QuotaExceededError` d'IndexedDB ; pas de `navigator.storage.persist()`.

## Faiblesses de sécurité / conformité
- **XSS** : la majorité des gabarits injectent des valeurs via `innerHTML` sans échappement (seule la 2ᵉ couche utilise `safeText`). Les handlers `onclick="..."` construits par concaténation de chaînes sont fragiles.
- **Code de retrait** stocké en clair dans `localStorage` à côté des audios : quiconque a le téléphone peut tout effacer, et le code n'a aucune valeur de preuve.
- **Preuves de consentement exportées** dans le corpus (`id_consentement` + absence de séparation des preuves).
- **Auto-validation possible** : la seule règle est « identifiant ≠ appareil », contournable en tapant n'importe quoi.
- Données personnelles (genre, âge, région) stockées en clair dans `localStorage`, sans expiration.

## Décisions
- Le prototype est **conservé tel quel** comme référence (pas supprimé) ; il n'est plus la base de code.
- Les fonctions réelles (enregistrement, WAV, bornes, IndexedDB, export) sont **réécrites proprement** dans la nouvelle application web, avec les garanties côté serveur.
- Les modules simulés avec chiffres fictifs (Quiz, Défis, Classements) ne sont **pas recopiés** : ils sont affichés comme « En préparation » plutôt que de présenter une simulation comme une fonctionnalité. Ils relèvent de l'étape 5.
- Le « DataHub » devient le **tableau de bord réel** (`/equipe`) alimenté par la base de données.

## Corrections réellement bloquantes pour le hackathon (toutes traitées dans la tranche 1)
1. Un serveur qui reçoit, vérifie et conserve les audios → **FastAPI + PostgreSQL/SQLite + stockage S3/local**.
2. Un consentement traçable côté serveur, séparé du corpus, avec retrait effectif → **tables `consents`, `withdrawal_requests`**.
3. Une validation par une personne authentifiée, différente du contributeur et de l'annotateur → **règle appliquée côté serveur**.
4. Une vérification réelle du WAV côté serveur (pas de confiance au client) → **`app/audio.py`**.
5. Un export unique, configurable, avec contrôle de conformité → **`app/export.py` + `export_schema.json`**.
6. Une sauvegarde locale + synchronisation sans doublon → **`web/lib/outbox.ts` + idempotence par UUID client**.
