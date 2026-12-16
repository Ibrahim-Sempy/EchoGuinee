# Moteur linguistique

## Fonctions actives

- La boîte d’envoi mobile calcule une empreinte SHA-256 à la sauvegarde d’une prise. L’envoi contrôle les octets, l’identifiant et le consentement actif. Une ancienne prise sans empreinte reste compatible. Le champ local est retiré avant transmission.
- Le ZIP existant contient aussi `traductions.jsonl`. Chaque ligne relie les colonnes officielles, la langue, la transcription locale, la version d’annotation et l’empreinte du WAV. Les filtres d’usage et de validation de l’export s’appliquent.
- Les annotateurs, validateurs et administrateurs peuvent appeler `POST /api/v1/review/compose` avec leur jeton et un corps JSON tel que `{"language":"fuf","text":"texte à rechercher","french":true,"mix":false}`. Le serveur retourne un WAV temporaire issu de prises validées avec consentement actif pour la recherche. Une couverture incomplète donne une erreur 404. La limite est de 64 mots et deux minutes. La composition suit l’ordre saisi sans corriger la grammaire. Les montages ne sont pas enregistrés dans le corpus.

## Services Dart disponibles sans changement des écrans

- `lib/data/linguistics.dart` contient la normalisation NFC, le découpage en mots et phrases, les suggestions, les règles phonétiques vérifiées et la recherche de traductions validées. Les règles doivent être fournies par langue.
- `AppDb.composeLocal` dans `lib/data/phrases.dart` assemble les segments disponibles dans la file locale pour une langue et un consentement. Le téléphone conserve la politique existante de suppression après envoi. La préécoute locale ne remplace pas une revue humaine.
- `Pairs` et `dailyChallenges` dans `lib/data/challenges.dart` fournissent les règles solo et duo ainsi que le décompte des références personnelles distinctes. Les scores locaux ne modifient pas les XP du serveur.

La branche ne modifie ni le site ni les écrans Flutter. Les services Dart supplémentaires nécessitent un appel depuis un futur parcours si l’équipe souhaite les rendre visibles. Les consignes restent gérées par le système de dépôt et de cache du projet. Le studio local de validation des consignes et la base SQLite de l’autre application ne sont pas transférés.
