// Parcours complet dans l'application compilée (vrais plugins : SQLite, préférences, réseau, lecteur),
// contre une VRAIE API de test. Seul le micro est remplacé par un générateur de WAV 16 kHz (machine sans micro).
//   flutter test integration_test -d windows --dart-define=ECHO_TEST_API=http://127.0.0.1:8020 --dart-define=SHOTS_DIR=C:/chemin
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:echoguinee/app.dart';
import 'package:echoguinee/data/api.dart';
import 'package:echoguinee/data/captions.dart';
import 'package:echoguinee/data/recorder.dart';
import 'package:echoguinee/data/session.dart';
import 'package:echoguinee/data/sync.dart';
import 'package:echoguinee/data/wav.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const apiBase = String.fromEnvironment('ECHO_TEST_API');
const shotsDir = String.fromEnvironment('SHOTS_DIR');
// Pseudonyme montré dans les captures (vidéo de démo) ; vide = pseudonyme automatique.
const demoPseudo = String.fromEnvironment('DEMO_PSEUDO');

/// Faux sous-titreur : « entend » bonjour, comme le ferait le téléphone en français.
class FakeCaptioner implements Captioner {
  static String? lastLocale;
  @override
  Future<bool> init() async => true;
  @override
  Future<bool> start(String locale, void Function(String) onText, void Function(String) onError) async {
    lastLocale = locale;
    Timer(const Duration(milliseconds: 300), () => onText('bon'));
    Timer(const Duration(milliseconds: 700), () => onText('bonjour'));
    return true;
  }

  @override
  Future<String> stop() async => 'bonjour';
}

class TestWavRecorder implements VoiceRecorder {
  static bool silentNext = false; // simule un micro ouvert sans parler
  String? _path;
  final _levels = StreamController<double>.broadcast();
  Timer? _t;

  @override
  Future<String?> start(String path) async {
    _path = path;
    var i = 0;
    _t = Timer.periodic(const Duration(milliseconds: 100), (_) => _levels.add(0.2 + 0.5 * ((i++ % 7) / 7)));
    return null;
  }

  @override
  Stream<double> levels() => _levels.stream;

  @override
  Future<String?> stop() async {
    _t?.cancel();
    final now = DateTime.now();
    final freq = 150 + now.millisecond + now.microsecond / 1000; // son unique : le serveur refuse un fichier déjà soumis
    final silent = silentNext;
    silentNext = false;
    await File(_path!).writeAsBytes(makeTestWav(seconds: 3.4, freq: freq, amplitude: silent ? 0 : 0.3));
    return _path;
  }

  @override
  Future<void> dispose() async => _levels.close();
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('parcours contributeur complet, en ligne puis hors connexion', (tester) async {
    expect(apiBase, isNotEmpty, reason: 'ECHO_TEST_API requis');
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);

    final prefs = await SharedPreferences.getInstance();
    await prefs.clear();
    await prefs.setString('eg.api', apiBase);
    final container = ProviderContainer(overrides: [
      prefsProvider.overrideWithValue(prefs),
      recorderFactoryProvider.overrideWithValue(TestWavRecorder.new),
      captionsFactoryProvider.overrideWithValue(FakeCaptioner.new),
    ]);
    addTearDown(container.dispose);
    final db = container.read(dbProvider);
    await db.delete(db.outboxItems).go();

    final shotKey = GlobalKey();
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: RepaintBoundary(key: shotKey, child: const EchoApp()),
    ));

    var n = 0;
    Future<void> shot(String name) async {
      if (shotsDir.isEmpty) return;
      // Capture propre : on ferme les bandeaux de notification (« Pseudonyme enregistré »…).
      for (final m in tester.stateList<ScaffoldMessengerState>(find.byType(ScaffoldMessenger))) {
        m.removeCurrentSnackBar();
      }
      await tester.pump(const Duration(milliseconds: 300));
      await tester.runAsync(() async {
        final b = shotKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final img = await b.toImage(pixelRatio: 2);
        final png = await img.toByteData(format: ui.ImageByteFormat.png);
        await File('$shotsDir/${(++n).toString().padLeft(2, '0')}-$name.png').writeAsBytes(png!.buffer.asUint8List());
      });
    }

    Future<void> waitFor(Finder f, {int seconds = 20}) async {
      final end = DateTime.now().add(Duration(seconds: seconds));
      while (DateTime.now().isBefore(end)) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
        await tester.pump(const Duration(milliseconds: 100));
        if (f.evaluate().isNotEmpty) return;
      }
      fail('Introuvable après $seconds s : $f');
    }

    // Score affiché « Score : bonnes / total » (gardé sur le téléphone d'une ouverture du quiz à l'autre).
    (int, int) score() {
      final t = tester.widgetList<Text>(find.textContaining('Score : ')).first.data!;
      final m = RegExp(r'Score : (\d+) / (\d+)').firstMatch(t)!;
      return (int.parse(m.group(1)!), int.parse(m.group(2)!));
    }

    Future<void> tap(Finder f) async {
      // Élément pas encore construit (plus bas dans une liste) : on fait défiler, comme le ferait la personne.
      if (f.evaluate().isEmpty) await tester.scrollUntilVisible(f, 300, scrollable: find.byType(Scrollable).hitTestable().first);
      await tester.ensureVisible(f.first);
      await tester.pump();
      await tester.tap(f.first);
      await tester.pump(const Duration(milliseconds: 200));
    }

    // 1. Langue
    await waitFor(find.text('Pular'));
    await shot('langue');
    await tap(find.text('Pular'));
    await tap(find.text('Continuer'));
    await waitFor(find.text('Enregistrer ma voix'));
    await shot('accueil');

    // 2. Enregistrer → profil → consentement (redirections)
    await tap(find.text('Enregistrer ma voix'));
    await waitFor(find.text('Ma fiche de voix'));
    await tap(find.text('Femme'));
    await tap(find.text('30 à 49 ans'));
    await shot('profil');
    await tap(find.text('Continuer'));
    await waitFor(find.text('Ton accord'));
    await waitFor(find.textContaining('Pourquoi ?'));
    await tap(find.text('Je participe volontairement.'));
    await tap(find.text('J’ai 18 ans ou plus.'));
    await tap(find.text('Recherche sur les langues guinéennes'));
    await tap(find.text('Éducation et apprentissage des langues'));
    await shot('consentement');
    await tap(find.text('Accepter et continuer'));
    await waitFor(find.text('Merci ! Garde ce code secret.'));
    await shot('code-retrait');
    await tap(find.text('J’ai noté mon code, continuer'));
    if (demoPseudo.isNotEmpty) {
      await tester.runAsync(() => container.read(sessionProvider.notifier).setPseudonym(demoPseudo));
    }

    // 3. Enregistrement guidé, en ligne
    await waitFor(find.textContaining('Phrase 1 sur'));
    await shot('enregistrer');
    // 🔊 La phrase à dire, à voix haute. Ici (Windows, aucune consigne enregistrée, pas de synthèse vocale) :
    // le bouton doit le montrer honnêtement (haut-parleur barré) au lieu de faire semblant.
    final sayPrompt = find.byWidgetPredicate((w) => w.key is ValueKey && '${(w.key as ValueKey).value}'.startsWith('say-prompt-'));
    expect(sayPrompt, findsOneWidget);
    await tap(sayPrompt);
    await waitFor(find.descendant(of: sayPrompt, matching: find.byIcon(Icons.volume_off_rounded)));
    Future<void> recordOnce({int ms = 1500}) async {
      await tap(find.byIcon(Icons.mic_rounded));
      await waitFor(find.text('Parle maintenant… appuie pour arrêter.'));
      await tester.runAsync(() => Future<void>.delayed(Duration(milliseconds: ms)));
      await tester.pump(const Duration(milliseconds: 100));
    }

    // 3a. Micro ouvert sans parler : rien n'est gardé, on demande de recommencer.
    final before = (await db.select(db.outboxItems).get()).length;
    TestWavRecorder.silentNext = true;
    await recordOnce(ms: 600);
    await tap(find.byIcon(Icons.stop_rounded));
    await waitFor(find.textContaining('On n’a pas entendu ta voix'));
    expect((await db.select(db.outboxItems).get()).length, before, reason: 'aucun brouillon gardé sans voix');
    await shot('sans-voix');

    // 3b. Sous-titres activés, mais téléphone qui ne partage pas le micro : sous-titres coupés, voix protégée.
    await tap(find.byKey(const ValueKey('captions-on')));
    await waitFor(find.byKey(const ValueKey('captions-text')));
    TestWavRecorder.silentNext = true;
    await recordOnce(ms: 900);
    await tap(find.byIcon(Icons.stop_rounded));
    await waitFor(find.textContaining('ne peut pas écrire et enregistrer en même temps'));
    expect(find.byKey(const ValueKey('captions-on')), findsOneWidget, reason: 'sous-titres coupés');

    // 3c. Sous-titres en direct (français par défaut) : « bonjour » s'écrit pendant que l'on parle.
    await tap(find.byKey(const ValueKey('captions-on')));
    await waitFor(find.byKey(const ValueKey('captions-text')));
    await recordOnce();
    expect(FakeCaptioner.lastLocale, 'fr_FR');
    await waitFor(find.text('bonjour'));
    await shot('en-cours');
    await tap(find.byIcon(Icons.stop_rounded));
    await waitFor(find.text('Écoute ton enregistrement'));
    expect(find.text('Voix détectée'), findsOneWidget);
    expect(find.byKey(const ValueKey('heard')), findsOneWidget);
    await tap(find.text('Copier dans ma transcription'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.widgetWithText(TextField, 'bonjour'), findsOneWidget);
    await shot('verification');
    // La suite du parcours suppose une voix sans transcription : on vide le champ (le texte reste un choix de la personne).
    await tester.enterText(find.widgetWithText(TextField, 'bonjour'), '');
    await tester.pump();
    await tap(find.text('Envoyer ma contribution'));
    await waitFor(find.text('Merci ! Contribution envoyée.'));
    await shot('envoyee');

    // 4. Hors connexion : serveur injoignable
    await container.read(sessionProvider.notifier).setApiBase('http://127.0.0.1:9');
    await tap(find.text('Phrase suivante'));
    await waitFor(find.textContaining('Phrase 2 sur'));
    await tap(find.byIcon(Icons.mic_rounded));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 600)));
    await tap(find.byIcon(Icons.stop_rounded));
    await waitFor(find.text('Envoyer ma contribution'));
    await tap(find.text('Envoyer ma contribution'));
    await waitFor(find.text('Enregistrée sur ton téléphone'));
    await waitFor(find.text('1 en attente'));
    await shot('hors-ligne-garde');

    // 5. Retour du réseau : envoi automatique
    await container.read(sessionProvider.notifier).setApiBase(apiBase);
    await container.read(syncProvider).sync();
    await waitFor(find.text('Tout est envoyé'));

    // 5b. Onglet « Moi » : mon profil et mes voix (▶ écouter, 🔁 refaire, 🗑 supprimer)
    await tap(find.text('Mes voix'));
    await waitFor(find.byKey(const ValueKey('me-name')));
    await waitFor(find.text('En vérification'));
    expect(find.text('En vérification'), findsNWidgets(2));
    await shot('moi');
    Finder keyed(String prefix) =>
        find.byWidgetPredicate((w) => w.key is ValueKey && '${(w.key as ValueKey).value}'.startsWith(prefix));
    final device0 = Api(apiBase, token: prefs.getString('eg.token'));
    final voices0 = (await tester.runAsync(() => device0.get('/me/recordings')) as List).cast<Map>();
    expect(voices0.length, 2);
    // ▶ réécouter la plus récente (téléchargée depuis le serveur)
    await tap(find.byKey(ValueKey('play-${voices0[0]['id']}')));
    await waitFor(find.descendant(of: find.byKey(ValueKey('play-${voices0[0]['id']}')), matching: find.byIcon(Icons.stop_rounded)));
    await shot('moi-ecoute');
    await tap(find.byKey(ValueKey('play-${voices0[0]['id']}')));
    // 🗑 supprimer la plus récente : confirmation, puis effacée du serveur
    await tap(find.byKey(ValueKey('delete-${voices0[0]['id']}')));
    await waitFor(find.byKey(const ValueKey('delete-confirm')));
    await shot('moi-supprimer');
    await tap(find.byKey(const ValueKey('delete-confirm')));
    await waitFor(find.textContaining('Voix supprimée'));
    expect(find.text('En vérification'), findsOneWidget);
    // 🔁 refaire la première : nouvel enregistrement de la même phrase, qui remplace l'ancien sur le serveur
    await tap(find.byKey(ValueKey('redo-${voices0[1]['id']}')));
    await waitFor(find.byIcon(Icons.mic_rounded));
    expect(find.textContaining(voices0[1]['prompt_text'] as String), findsOneWidget);
    await tap(find.byIcon(Icons.mic_rounded));
    await waitFor(find.text('Parle maintenant… appuie pour arrêter.'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 1200)));
    await tap(find.byIcon(Icons.stop_rounded));
    await waitFor(find.text('Envoyer ma contribution'));
    await tap(find.text('Envoyer ma contribution'));
    await waitFor(find.text('Merci ! Contribution envoyée.'));
    final voices1 = (await tester.runAsync(() => device0.get('/me/recordings')) as List).cast<Map>();
    expect(voices1.length, 1, reason: 'l’ancienne version est remplacée, la supprimée a disparu');
    expect(voices1[0]['id'], isNot(voices0[1]['id']));
    expect(voices1[0]['prompt_id'], voices0[1]['prompt_id']);
    await tap(find.text('Mes voix'));
    await waitFor(find.byKey(ValueKey('voice-${voices1[0]['id']}')));
    expect(keyed('voice-').evaluate().length, 1);

    final router = container.read(routerProvider);
    Future<void> home() async {
      router.go('/accueil');
      // l'accueil peut être resté défilé vers le bas (bande d'images) : on remonte jusqu'aux modules
      await waitFor(find.byWidgetPredicate((w) => w.runtimeType.toString() == 'HomeScreen'));
      await tester.scrollUntilVisible(find.text('Que veux-tu faire ?'), -300, scrollable: find.byType(Scrollable).hitTestable().first);
    }

    // 6. Accueil : les six modules
    await home();
    await shot('accueil-modules');
    for (final m in ['Jeux', 'Images', 'Textes', 'Quiz', 'Défis', 'Libre']) {
      expect(find.text(m), findsWidgets, reason: 'module $m');
    }
    // Barre d'onglets : le bouton central ouvre l'enregistrement par-dessus les onglets.
    for (final t in ['Accueil', 'Enregistrer', 'Moi']) {
      expect(find.text(t), findsWidgets, reason: 'onglet $t');
    }
    await tap(find.byTooltip('Enregistrer ma voix'));
    await waitFor(find.textContaining('Phrase '));
    await home();

    // 7. Jeux : mission téléphone → vraie contribution rattachée à l'intention
    await tap(find.text('Jeux'));
    await waitFor(find.text('Mon téléphone'));
    await waitFor(find.textContaining('Intention :'));
    await shot('jeux');
    await tap(find.text('Parler dans ma langue'));
    await waitFor(find.text('Mission : dis-le dans ta langue'));
    await tap(find.byIcon(Icons.mic_rounded));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 600)));
    await tap(find.byIcon(Icons.stop_rounded));
    await waitFor(find.text('Envoyer ma contribution'));
    await tap(find.text('Envoyer ma contribution'));
    await waitFor(find.text('Merci ! Contribution envoyée.'));

    // 8. Images : image affichée (SVG gardé sur l'appareil), réponse orale puis écrite
    await home();
    await tap(find.text('Images'));
    await waitFor(find.text('Répondre à l’oral'));
    await waitFor(find.byWidgetPredicate((w) => w.runtimeType.toString() == 'SvgPicture'));
    await shot('images');
    // Défilement : glisser l'image du doigt, puis toucher une vignette
    expect(find.textContaining('Image 1 sur '), findsOneWidget);
    final swipe = await tester.startGesture(tester.getCenter(find.byKey(const ValueKey('images-pages'))));
    for (var k = 0; k < 12; k++) {
      await swipe.moveBy(const Offset(-30, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await swipe.up();
    await waitFor(find.textContaining('Image 2 sur '));
    await tap(find.byTooltip('Image suivante'));
    await waitFor(find.textContaining('Image 3 sur '));
    await shot('images-defilement');
    await tap(find.text('Répondre à l’oral'));
    await waitFor(find.text('Décris l’image'));
    await waitFor(find.byWidgetPredicate((w) => w.runtimeType.toString() == 'SvgPicture'));
    await tap(find.byIcon(Icons.mic_rounded));
    // Pendant l'enregistrement (rafraîchi 10 fois/s), l'image doit rester affichée sans se recharger.
    var flicker = 0;
    for (var k = 0; k < 20; k++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump(const Duration(milliseconds: 50));
      final svg = find.byWidgetPredicate((w) => w.runtimeType.toString() == 'SvgPicture').evaluate().isNotEmpty;
      if (!svg || find.byType(CircularProgressIndicator).evaluate().isNotEmpty) flicker++;
    }
    debugPrint('Image pendant l’enregistrement : $flicker clignotement(s) sur 20 images');
    expect(flicker, 0, reason: 'l’image ne doit pas clignoter pendant l’enregistrement');
    await tap(find.byIcon(Icons.stop_rounded));
    await waitFor(find.text('Envoyer ma contribution'));
    await tap(find.text('Envoyer ma contribution'));
    await waitFor(find.text('Merci ! Contribution envoyée.'));
    router.go('/images');
    await waitFor(find.text('Répondre par écrit'));
    await tap(find.text('Répondre par écrit'));
    await waitFor(find.text('Description d’image'));
    await tester.enterText(find.byType(TextField), 'Debbo no soodde mbaalu e luumo');
    await tester.pump();
    await tap(find.text('Proposer'));
    await waitFor(find.text('Merci ! Proposition envoyée pour relecture.'));
    await shot('texte-image');

    // 9. Textes hors connexion : gardé puis envoyé
    await container.read(sessionProvider.notifier).setApiBase('http://127.0.0.1:9');
    await home();
    await tap(find.text('Textes'));
    await waitFor(find.text('Un proverbe'));
    await tap(find.text('Un proverbe'));
    await tester.enterText(find.byType(TextField), 'Proverbe de test');
    await tester.pump();
    await tap(find.text('Proposer'));
    await waitFor(find.text('Enregistrée sur ton téléphone, envoi automatique dès que possible.'));
    await waitFor(find.text('1 en attente'));
    await shot('texte-hors-ligne');
    // Quiz « Nos langues » hors connexion : questions gardées sur le téléphone, réponse envoyée plus tard
    router.go('/quiz');
    await waitFor(find.textContaining('Hors connexion : questions gardées'));
    await tap(find.byKey(const ValueKey('quiz-option-0')));
    await waitFor(find.byWidgetPredicate((w) => w.key is ValueKey && RegExp(r'^quiz-(win|miss)-').hasMatch('${(w.key as ValueKey).value}')));
    await shot('quiz-hors-ligne');
    expect(container.read(sessionProvider.notifier).pendingQuiz().length, 1);
    await container.read(sessionProvider.notifier).setApiBase(apiBase);
    await container.read(syncProvider).sync();
    await home();
    await waitFor(find.text('Tout est envoyé'));
    // Retour du réseau : la réponse du quiz jouée hors connexion est envoyée
    await tester.runAsync(() => container.read(sessionProvider.notifier).flushQuiz());
    expect(container.read(sessionProvider.notifier).pendingQuiz(), isEmpty);

    // Pseudonyme personnalisé (Réglages), refusé s'il est invalide
    router.push('/reglages');
    await waitFor(find.text('Modifier'));
    await tap(find.text('Modifier'));
    await waitFor(find.byKey(const ValueKey('pseudo-field')));
    final field = find.byKey(const ValueKey('pseudo-field'));
    await tester.enterText(field, 'ab');
    await tester.pump();
    await tap(find.text('Enregistrer'));
    await waitFor(find.textContaining('3 à 20 caractères, lettres'));
    await tester.tap(field);
    await tester.pump();
    final suffix = DateTime.now().millisecondsSinceEpoch % 100000; // unique d'un essai à l'autre
    // Vidéo de démo : on garde le pseudonyme choisi d'un bout à l'autre du parcours.
    final typed = demoPseudo.isNotEmpty ? demoPseudo.replaceAll('_', ' ') : 'Testeur Kéïta $suffix';
    final expected = demoPseudo.isNotEmpty ? demoPseudo : 'Testeur_Keita_$suffix';
    await tester.enterText(field, typed);
    await tester.pump(const Duration(milliseconds: 200));
    expect(tester.widget<TextField>(field).controller!.text, typed);
    await tap(find.text('Enregistrer'));
    await waitFor(find.text(expected));
    await shot('pseudonyme');
    expect(prefs.getString('eg.pseudonym'), expected);

    // 10. Quiz : rien tant qu'aucune voix n'est validée
    await home();
    await tap(find.text('Quiz').first);
    await waitFor(find.text('Question de culture'));
    expect(find.textContaining('bientôt'), findsNothing);
    expect(find.text('Écoute'), findsNothing, reason: 'pas d’onglet Écoute sans voix validée');
    await shot('quiz-nos-langues');
    final before1 = score();
    await tap(find.byKey(const ValueKey('quiz-option-0')));
    await waitFor(find.byWidgetPredicate((w) => w.key is ValueKey && '${(w.key as ValueKey).value}'.startsWith('quiz-') &&
        ('${(w.key as ValueKey).value}'.contains('-win-') || '${(w.key as ValueKey).value}'.contains('-miss-'))));
    await shot('quiz-nos-langues-reponse');
    expect(score().$2, before1.$2 + 1); // une réponse comptée, juste ou non (le score continue)
    await tap(find.text('Question suivante'));
    await waitFor(find.text('Question de culture'));

    // L'équipe (vrais comptes de l'API de test) annote puis valide la 1re phrase.
    final device = Api(apiBase, token: prefs.getString('eg.token'));
    final mine = (await device.get('/me/recordings') as List).cast<Map>();
    // 1re phrase réellement enregistrée (l'ordre des phrases suit la couverture des voix, il peut varier).
    final first = mine.lastWhere((r) => (r['prompt_text'] as String?)?.isNotEmpty ?? false);
    final answer = first['prompt_text'] as String;
    final admin = await Api(apiBase).send('POST', '/auth/login', {'username': 'admin', 'password': 'test-admin-pass'});
    final adminApi = Api(apiBase, token: admin['token'] as String);
    await adminApi.send('POST', '/admin/staff', {'username': 'valideur1', 'password': 'valideur-pass-1', 'roles': ['validator']});
    await adminApi.send('POST', '/recordings/${first['id']}/annotations',
        {'transcription': 'Mi yiɗi soodde pass internet 2 Go', 'translation_fr': answer});
    final val = await Api(apiBase).send('POST', '/auth/login', {'username': 'valideur1', 'password': 'valideur-pass-1'});
    await Api(apiBase, token: val['token'] as String).send('POST', '/recordings/${first['id']}/validations', {'decision': 'approve'});

    router.go('/defis');
    await waitFor(find.text('Défis'));
    router.go('/quiz');
    await waitFor(find.text('Écoute'));
    await tap(find.text('Écoute'));
    await waitFor(find.text('Écoute cette voix. Que veut dire cette personne ?'));
    await tap(find.byIcon(Icons.play_arrow_rounded));
    await waitFor(find.byWidgetPredicate((w) =>
        (w is Icon && w.icon == Icons.volume_up_rounded) || (w is Text && (w.data ?? '').startsWith('Lecture impossible'))));
    final playedOk = find.byIcon(Icons.volume_up_rounded).evaluate().isNotEmpty;
    debugPrint('Lecture audio du quiz : ${playedOk ? 'OK' : 'refusée par le lecteur de cette machine'}');
    final before2 = score();
    await tap(find.text(answer));
    await waitFor(find.byKey(const ValueKey('quiz-coins')));
    expect(score(), (before2.$1 + 1, before2.$2 + 1));
    await shot('quiz-bravo');

    // 11. Défis : objectif de la langue, niveau, badge « Première voix » obtenu
    router.go('/defis');
    await waitFor(find.text('DÉFI DE TA LANGUE'));
    await waitFor(find.text('Première voix'));
    await shot('defis');
    final badge = tester.widget<Opacity>(find.ancestor(of: find.text('Première voix'), matching: find.byType(Opacity)).first);
    expect(badge.opacity, 1, reason: 'badge Première voix obtenu après validation');

    // 12. Classement : je suis classé sous mon pseudonyme (le valideur de l'équipe ne l'est pas)
    await tap(find.text('Classement'));
    await waitFor(find.textContaining('(moi)'));
    expect(find.textContaining('valideur'), findsNothing);
    await shot('classement');

    // 13. Parrainage : mon code ; un proche l'utilise ; je ne peux plus prendre de parrain (voix déjà validée)
    await tap(find.text('Parrainage'));
    await waitFor(find.text('MON CODE DE PARRAINAGE'));
    final myCode = prefs.getString('eg.pseudonym')!;
    expect(find.text(myCode), findsOneWidget);
    final friend = await Api(apiBase).send('POST', '/auth/device', {});
    await Api(apiBase, token: friend['token'] as String).send('POST', '/me/referral', {'code': myCode});
    final other = await Api(apiBase).send('POST', '/auth/device', {});
    final otherCode = (await Api(apiBase, token: other['token'] as String).get('/me/referral') as Map)['code'] as String;
    await tester.enterText(find.byType(TextField), otherCode);
    await tester.pump();
    await tap(find.text('Valider le code'));
    await waitFor(find.text('Le parrainage se fait avant ta première contribution validée.'));
    await shot('parrainage');
  });
}
