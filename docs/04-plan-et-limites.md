# 4. Plan d'implémentation et limites connues

## État au 15/12/2026 (tranche 1 livrée)

| Élément | État | Vérifié par |
|---|---|---|
| API FastAPI : auth, catalogue, locuteur, consentement, retrait | ✅ | pytest |
| Envoi audio + vérification WAV serveur + idempotence | ✅ | pytest + test de fumée réel |
| Annotation, validation indépendante, récompenses | ✅ | pytest + test de fumée réel |
| Export WAV + CSV + contrôle de conformité, **au schéma officiel** (§ 4.3 : `id_son, fichier, phrase_fr, debut_s, fin_s, locuteur, genre, âge, région, statut`) ; identifiants `E100041` / `L1007` (anciens identifiants renumérotés une fois au démarrage) ; UTF-8 avec BOM + copie `donnees.xlsx` pour Excel ; compléments dans `metadonnees.csv` ; option « à revoir » | ✅ | pytest (en-tête exact, E + 6 chiffres, L + 4 chiffres, BOM, xlsx, F/H, 30–49, validé / à revoir, 2 décimales, renumérotation idempotente) |
| Quiz : pièces (2 par bonne réponse, +3 par série de 3, plafond 30/jour, sans XP), « Waouh ! » / rire en cas d'erreur, jouable hors connexion (réponses envoyées au retour du réseau) | ✅ API + mobile + web | pytest + parcours Windows |
| Pseudonyme modifiable (3–20 caractères, unique, mots interdits, 3 changements/jour) ; réinitialisation par l'équipe | ✅ API + mobile + web | pytest + parcours Windows |
| Admin : Contributeurs (pseudonymes, points, modération) et Quiz & pièces (statistiques) | ✅ | pytest + tsc |
| Hors connexion (mobile) : voix, textes, quiz « Nos langues », Défis/progression (dernières données gardées) | ✅ | parcours Windows (serveur coupé) |
| API partenaire (intentions télécom) | ✅ (démonstration) | pytest + test de fumée réel |
| Web : accueil/langue, profil, consentement, enregistrement, vérification, envoi | ✅ | Chrome avec micro simulé (pas encore sur un vrai téléphone) |
| Web : file hors ligne IndexedDB + resynchronisation | ✅ | Chrome (mode hors ligne simulé, par la session de test parallèle) |
| Web : jeux (téléphone, marché), images, textes | ✅ compilé | idem |
| Web : tableau de bord, annotation, validation, exports | ✅ compilé | idem |
| Quiz sur voix validées (consentement « éducation » uniquement) | ✅ | pytest + Chrome |
| Défis : objectif par langue, classement des régions (k-anonymat ≥ 3 locuteurs), niveau, XP, EchoCoins, 6 badges | ✅ | pytest + Chrome |
| Relecture des textes proposés (validateur ≠ auteur, +5 XP à l'auteur) | ✅ | pytest + Chrome |
| Admin : langues (ajout, ouverture, quota), consignes audio enregistrées dans le navigateur | ✅ | pytest + Chrome (micro simulé) |
| Admin : phrases à faire dire (intention + paramètres contrôlés), activation | ✅ | pytest + Chrome |
| Admin : équipe (rôles, désactivation qui coupe les sessions), clés partenaires (création, révocation) | ✅ | pytest + Chrome |
| Classement des contributeurs (pseudonymes aléatoires, XP confirmés seulement, mineurs et équipe exclus) | ✅ API + mobile + web | pytest + parcours Windows + Chrome |
| Parrainage (code = pseudonyme, 1 parrain max, pas de parrainage de soi ni croisé, parrain récompensé 50 XP à la 1re voix validée du filleul) | ✅ API + mobile + web (contributeur et tableau de bord équipe) | pytest + parcours Windows + Chrome |
| 16 scènes illustrées (SVG maison, CC BY 4.0) à décrire, carrousel glissable + vignettes | ✅ | parcours Windows |
| Défis des écoles / quartiers / communes | ⏳ étape suivante | — |
| Application Flutter (contributeur) | ✅ onglets + six modules (Voix, Jeux, Images, Textes, Quiz « Nos langues » + écoute, Défis), profil, consentement + retrait, boîte d'envoi Drift hors ligne (voix et textes), synchro idempotente, mes contributions. Testé : 13 tests + parcours complet des six modules dans l'app Windows contre l'API. **Non testé : vrai micro sur téléphone** | `mobile/` |
| PostgreSQL + MinIO via Docker | ⚙️ configuré, **non exécuté** (Docker non démarré sur la machine) | — |

## Priorités jusqu'à la livraison (16/12/2026 12h00)
1. **[P0] Test manuel sur téléphone** : ouvrir l'app en HTTPS (ex. `npx next dev --experimental-https` ou tunnel) et faire 3 enregistrements réels par langue pilote.
2. ✅ Schéma CSV officiel appliqué (`backend/app/export_schema.json`). Points à confirmer avec les organisateurs : tirets des tranches d'âge (« 30–49 » comme dans le document), tranche « 18–29 » (absente de l'exemple), genre « X » exporté vide, id_son au format `E` + 10 caractères.
3. **[P0] Enregistrer les consignes audio** en pular, soussou, maninka : *Espace équipe → Langues & consignes audio*, bouton « Enregistrer » sur chaque ligne (15 consignes par langue).
4. [P1] Faire relire le texte de consentement (juriste / comité) et sa version orale.
5. [P1] Collecte pilote + annotation/validation par au moins 2 personnes distinctes → premier export conforme.
6. [P2] Démo partenaire télécom (`/api/v1/partner/v1/intents/ACHAT_PASS_INTERNET/expressions?lang=fuf`).

**Quiz « Nos langues »** (`backend/app/quiz_culture.py`) : 16 questions de culture rédigées par l'équipe technique
(régions, noms des langues, N'Ko, ajami). À **faire relire par un linguiste** avant diffusion large. Elles ne sont pas
des données du corpus et ne rapportent aucun point. Le quiz d'écoute (vraies voix validées) s'y ajoute automatiquement.

## Après le hackathon
- **Étape 5** : Quiz (audios de référence validés uniquement), Défis par territoire, badges, classements (sans mineurs identifiables), parrainage, anti-fraude (plafonds journaliers, détection de doublons acoustiques).
- **Flutter** : espace équipe (annotation/validation) ; `workmanager` pour la synchro quand l'app est fermée (aujourd'hui : au démarrage, au retour du réseau, toutes les 30 s app ouverte) ; stockage du jeton dans le trousseau sécurisé.
- **Contes longs** : mode `tale` déjà prévu dans le modèle ; ajouter un enregistrement > 20 s stocké à part puis segmenté en phrases avant d'entrer dans le corpus.
- **Mineurs** : table d'autorisation parentale + parcours dédié ; aujourd'hui la collecte vocale est **bloquée** (`is_minor`, majorité obligatoire).
- Migrations versionnées avec Alembic (aujourd'hui : SQL généré depuis les modèles).
- Limitation de débit (rate limiting) sur `/auth/device` et `/recordings`, journal d'audit des actions admin.

## Limites connues (honnêtes)
- La première utilisation exige une connexion (inscription anonyme + consentement serveur).
- **Public peu ou pas alphabétisé** : l'interface reste en français écrit (aucune traduction inventée), mais tout se fait sans lire. Gros boutons, une image et un mot par module, choix en pictogrammes (femme/homme, âges en chiffres), état des voix en couleur et en icône. Un bouton 🔊 sur les écrans clés (choix de la langue, accueil, profil, accord, enregistrement, phrase à dire, onglet « Moi », code de retrait épelé) joue la **consigne enregistrée par l'équipe dans la langue** (page admin « Langues & consignes audio », gardée sur le téléphone pour le hors-ligne). Sinon il **lit le texte en français** avec la synthèse vocale du téléphone (Android) ou du navigateur, et le signale (pastille « FR »). Sinon il affiche un haut-parleur barré. Tant que l'équipe n'a pas enregistré les consignes en pular, soussou, maninka, kissi, guerzé et toma, une personne qui ne comprend pas le français parlé reste dépendante d'un proche : **c'est la prochaine action prioritaire**. La lecture en français a été vérifiée dans Chrome (synthèse simulée) ; sur Android elle passe par un petit code natif, compilé mais **à écouter sur un vrai téléphone**.
- **Onglet « Moi »** : profil et toutes ses voix (celles encore sur le téléphone et celles reçues). Chacune s'écoute, se refait ou se supprime. « Refaire » remplace l'ancienne version sur le serveur seulement quand la nouvelle est bien reçue. « Supprimer » efface l'audio du serveur (la ligne reste, marquée retirée, pour la traçabilité) et annule les points en attente. Les exports déjà livrés à un partenaire ne peuvent pas être rappelés automatiquement. Supprimer une voix déjà reçue demande du réseau.
- Sur iOS Safari, `MediaRecorder` produit du `audio/mp4` : la conversion WAV fonctionne en théorie (décodage Web Audio), **non testée** sur appareil iOS.
- Le stockage S3 est implémenté mais non testé (aucun service S3 disponible ici) ; le stockage local est testé.
- Le comptage « locuteurs » du tableau de bord compte les fiches pseudonymes : une personne qui change de téléphone compte deux fois.
- Les images SVG ne sont créées que par le seed (contenu maîtrisé) ; tout futur téléversement d'images devra être assaini (risque XSS des SVG).
- `ffprobe` n'est pas installé sur cette machine : la contre-vérification FFmpeg n'a pas été exercée (elle est incluse dans l'image Docker).
- **Sous-titres en direct** (mobile et web) : ils utilisent la reconnaissance vocale du téléphone ou du navigateur, en **français par défaut** (anglais au choix). Aucune reconnaissance n'existe encore pour le pular, le soussou, le maninka, le kissi, le guerzé ou le toma : c'est ce que le corpus permettra. Le service (souvent Google) peut traiter le son sur Internet : activation sur accord explicite, texte jamais envoyé sans action de la personne. Testé avec une reconnaissance simulée (parcours Windows, Chrome) ; **à vérifier sur un vrai téléphone Android**, où le micro ne peut pas toujours servir à deux : si l'enregistrement revient muet alors que des mots ont été reconnus, l'application coupe les sous-titres pour protéger la collecte de voix.
- **Détection de voix** : seuil sur le bruit de fond et durée minimale de parole (0,3 s). Réglée sur des signaux synthétiques (silence, souffle, ventilateur, clic, parole avec pauses) ; à confirmer avec de vrais enregistrements dans des lieux bruyants (marché, rue).
