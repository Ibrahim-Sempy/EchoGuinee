# EchoGuinée — application mobile (Flutter)

« Nos langues. Nos voix. Notre avenir. »

Application **contributeur** avec les six modules :

| Module | Contenu | Hors connexion |
|---|---|---|
| **Voix** | phrases guidées ou libres, WAV PCM 16 kHz mono, 2 à 20 s, vérification avant envoi | ✅ |
| **Jeux** | missions « Mon téléphone » (simulation, aucun achat) et « Au marché », rattachées à une intention | ✅ |
| **Images** | 16 scènes à décrire à l'oral ou par écrit ; glisser du doigt, flèches ou vignettes ; bande d'images sur l'accueil (images gardées sur l'appareil) | ✅ |
| **Textes** | mot, phrase, proverbe, expression, synonyme, autre écriture, traduction, description d'image | ✅ |
| **Quiz** | « Nos langues » + « Écoute » (vraie voix validée, usage « éducation »). Bonne réponse : « Waouh ! » + pièces (série 🔥, plafond/jour) ; ratée : rire gentil. | « Nos langues » hors connexion (pièces créditées au retour du réseau) |
| **Défis** | 3 onglets : Défis (ma langue, toutes les langues, régions ≥ 3 locuteurs, niveau, badges) · Classement (pseudonymes, adultes seulement) · Parrainage (mon code, code de mon parrain) | connexion requise |

Navigation par onglets : Accueil · Quiz · **Enregistrer** (bouton central) · Défis · Envois.

Pseudonyme modifiable (Accueil ✏️, Réglages, Défis → Parrainage) : il sert de code de parrainage. Hors connexion, l'accueil et les Défis montrent les dernières données reçues.
Plus : fiche locuteur pseudonyme, consentement granulaire avec code de retrait (et retrait depuis les réglages),
« Mes contributions ». L'espace équipe (annotation, validation, export) reste sur le web.

Stack : Flutter 3.38 · Riverpod 3 · GoRouter · Drift (SQLite) · `record` (micro) · `audioplayers`.
Même API que le web (`/api/v1`).

## Fonctionnement hors connexion

- Voix et textes passent par la même boîte d'envoi locale. Un texte proposé avant toute inscription
  déclenche l'inscription anonyme de l'appareil au moment de l'envoi.
- Chaque enregistrement est écrit dans la base locale (Drift) **dès l'arrêt du micro** (brouillon), puis passe
  « en attente » quand la personne le confirme.
- Envoi automatique au démarrage, au retour du réseau et toutes les 30 s. L'identifiant client (UUID) rend
  l'envoi **idempotent** : un renvoi après une réponse perdue ne crée pas de doublon.
- Un refus définitif du serveur (ex. trop court) est affiché avec sa raison, sans réessai en boucle.
- Après réception par le serveur, le fichier local est supprimé (l'original est conservé côté serveur).
- L'indicateur en haut à droite reflète l'état **réel** du lien avec le serveur, pas seulement le Wi-Fi.

## Lancer

```powershell
cd mobile
flutter pub get
dart run build_runner build --delete-conflicting-outputs   # code Drift (lib/data/db.g.dart)
flutter run -d windows                                      # ou un téléphone Android branché
```

### Sur un téléphone Android (démo sur le Wi-Fi local)

1. Une fois : `flutter doctor --android-licenses` (à accepter **par toi**).
2. Sur le PC : `cd web; npm run build; npm run start` (port 3000, ouvert sur le réseau local) et l'API (port 8010).
3. Construire en indiquant l'adresse du PC :
   `flutter build apk --release --dart-define=ECHO_API=http://<IP-du-PC>:3000`
   (APK : `build\app\outputs\flutter-apk\app-release.apk`), ou `flutter run` avec le téléphone branché.
4. L'adresse peut aussi être changée dans l'application : ⚙ Réglages → « Tester et enregistrer ».

> L'APK de démonstration autorise le http en clair (`usesCleartextTraffic`) pour le Wi-Fi local.
> En production : API en HTTPS et retrait de cette ligne dans `android/app/src/main/AndroidManifest.xml`.

## Tests

```powershell
flutter test                                    # analyse WAV (les tests de synchro sont ignorés sans API)
# Synchronisation et parcours complet contre une VRAIE API de test (jamais la base de démo) :
flutter test --dart-define=ECHO_TEST_API=http://127.0.0.1:8020
flutter test integration_test -d windows --dart-define=ECHO_TEST_API=http://127.0.0.1:8020
```

Le test d'intégration lance l'application compilée (vrais plugins SQLite, préférences, réseau, lecteur) et
parcourt : langue → profil → consentement → code de retrait → enregistrement → vérification → envoi →
envoi hors connexion gardé sur l'appareil → renvoi automatique → « Mes contributions » → les six modules
(mission Jeux, image SVG + réponse orale et écrite, texte hors connexion, quiz « Nos langues », puis quiz d'écoute réussi après
annotation et validation par de vrais comptes équipe, défis avec badge obtenu). Seul le micro y est
remplacé par un générateur de WAV 16 kHz (la machine de test n'a pas forcément de micro).

## Notes de version

- `drift` est épinglé en 2.31 et `path_provider_foundation` en 2.5.1 : versions compatibles avec le SDK
  Dart 3.10 de Flutter 3.38 (les plus récentes cassent la génération de code). À relever avec Flutter.
- Non vérifié à ce jour : enregistrement avec le **vrai micro** d'un téléphone (aucun appareil branché),
  build iOS (impossible sous Windows).
