# Logique Echo Guinée (sans interface)

Modules Dart de l'app Echo Guinée, sans écrans : stockage local, import des prises, qualité acoustique, consensus et validation communautaire, lots hors ligne, export de jeux de données, rapprochement de voix, synchronisation.

- `lib/` : modules de logique. `media_rights.dart` mêle un peu d'interface au nettoyage des métadonnées d'image.
- `test/` : tests qui n'utilisent aucun widget.
- `pubspec.reference.yaml` : dépendances de l'app d'origine, pour référence (sqlite3, archive, csv, crypto, record, just_audio, etc.).
- Aucun écran, aucun APK et aucune photo ne sont inclus.

Ce dossier utilise `local.dart` (sqlite3) pour le stockage, alors que `mobile/` utilise Drift. Le brancher à `mobile/` demande donc un portage de la couche de données.
