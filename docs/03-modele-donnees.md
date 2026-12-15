# 3. Modèle de données

Source de vérité : `backend/app/models.py`. Migration PostgreSQL générée : `backend/migrations/0001_initial.sql`
(19 tables, contraintes CHECK, clés étrangères, unicités).

## MCD simplifié

```
LANGUAGE 1─n LANGUAGE_VARIANT          INTENT 1─n PROMPT n─1 IMAGE
   │ 1                                    │
   │ n                                    │ n
INSTRUCTION_AUDIO                      ANNOTATION n─1 RECORDING
                                                        │
USER 1─n USER_ROLE                                      │ n─1 SPEAKER 1─n CONSENT 1─n WITHDRAWAL_REQUEST
USER 1─n AUTH_TOKEN                                     │ n─1 CONSENT
USER 1─0..1 SPEAKER                                     │ n─1 LANGUAGE / PROMPT
USER 1─n RECORDING (contributeur)                       │ 1─n VALIDATION n─1 USER (validateur)
USER 1─n REWARD_EVENT n─0..1 RECORDING                  │ 1─n ANNOTATION n─1 USER (auteur)
USER 1─n TEXT_CONTRIBUTION                CONSENT_DOCUMENT 1─n CONSENT
USER 1─n CORPUS_EXPORT
```

## Tables essentielles

| Table | Rôle | Points clés |
|---|---|---|
| `languages`, `language_variants` | Référentiel ISO 639-3 | `collection_enabled`, `target_recordings` (quota) |
| `instruction_audios` | Consignes audio préenregistrées par écran et par langue | permet de ne pas imposer le français |
| `users`, `user_roles`, `auth_tokens` | Comptes et rôles | contributeur anonyme (pseudonyme `U…`), équipe, partenaire ; jetons hachés |
| `speakers` | Locuteur pseudonyme `L…` | genre / âge / région **facultatifs**, NULL si inconnu |
| `consent_documents` | Texte versionné | un seul `is_current` |
| `consents` | Preuve de consentement | usages (`research`, `products`, `education`), majorité, code de retrait haché, `evidence` — **jamais exporté** |
| `withdrawal_requests` | Journal des retraits | nombre d'enregistrements retirés |
| `intents` | Intentions (ACHAT_PASS_INTERNET…) | domaine, paramètres attendus |
| `prompts` | Consignes d'élicitation | phrase de **sens** (pas à lire), image, jeu ; intention + paramètres |
| `images` | Contextes visuels | `concept` commun : plusieurs descriptions ≠ traductions |
| `recordings` | Un fichier = une phrase | UUID client, `code` lisible, SHA-256 unique, durée **mesurée**, bornes de parole, qualité, statut |
| `annotations` | Transcription, sens FR, intention, paramètres, bornes | historisées (`is_current`) ; source contributeur ou annotateur |
| `validations` | Décision humaine | `approve` / `reject_audio` / `reject_annotation` ; unicité (annotation, validateur) |
| `text_contributions` | Mots, proverbes, traductions… | statut `proposed` par défaut |
| `reward_events` | XP et EchoCoins | `pending` → `confirmed` après validation |
| `corpus_exports` | Historique des exports | rapport de conformité, empreinte SHA-256 de l'archive |

## Règles d'intégrité appliquées
- Un enregistrement exige : fiche locuteur, consentement **actif du même locuteur**, langue ouverte à la collecte, WAV conforme.
- Validation interdite si validateur = auteur de l'annotation **ou** = contributeur (contrôle serveur, testé).
- Rejet sans motif refusé.
- Retrait : fichiers supprimés du stockage, textes d'annotation effacés, statut `withdrawn`, récompenses annulées, export et API partenaire excluent automatiquement.
- Export : uniquement `validated` + consentement actif couvrant l'usage + fichier présent, empreinte identique, WAV revérifié, champs obligatoires non vides.

## Prévu (étape 5) — non encore créé
`schools`, `territories` (région → préfecture → sous-préfecture → commune → quartier), `challenges`,
`challenge_participations`, `badges`, `user_badges`, `referrals`, `guardian_authorizations` (mineurs), `quiz_items`.
