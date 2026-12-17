// Premier lancement SANS RÉSEAU, dans l'application compilée (vrais plugins), puis retour du réseau :
// langue, fiche de voix, consentement et enregistrement se font hors connexion ; l'envoi automatique
// (minuterie de 30 s, aucune action de la personne) transmet ensuite fiche, accord et voix au serveur.
//   flutter test integration_test/hors_ligne_test.dart -d windows --dart-define=ECHO_TEST_API=http://127.0.0.1:8020
import 'dart:async';
import 'dart:io';

import 'package:echoguinee/app.dart';
import 'package:echoguinee/data/api.dart';
import 'package:echoguinee/data/captions.dart';
import 'package:echoguinee/data/recorder.dart';
import 'package:echoguinee/data/session.dart';
import 'package:echoguinee/data/sync.dart';
import 'package:echoguinee/data/wav.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const apiBase = String.fromEnvironment('ECHO_TEST_API');

class _Recorder implements VoiceRecorder {
  String? _path;
  final _levels = StreamController<double>.broadcast();
  @override
  Future<String?> start(String path) async {
    _path = path;
    return null;
  }

  @override
  Stream<double> levels() => _levels.stream;
  @override
  Future<String?> stop() async {
    await File(_path!).writeAsBytes(makeTestWav(seconds: 3.4, freq: 180 + DateTime.now().microsecondsSinceEpoch % 1000000 / 1000, amplitude: .3));
    return _path;
  }

  @override
  Future<void> dispose() async => _levels.close();
}

class _NoCaptions implements Captioner {
  @override
  Future<bool> init() async => false;
  @override
  Future<bool> start(String locale, void Function(String) onText, void Function(String) onError) async => false;
  @override
  Future<String> stop() async => '';
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('premier lancement sans réseau, puis envoi automatique au retour du réseau', (tester) async {
    expect(apiBase, isNotEmpty, reason: 'ECHO_TEST_API requis');
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);

    final prefs = await SharedPreferences.getInstance();
    await prefs.clear();
    await prefs.setString('eg.api', 'http://127.0.0.1:9'); // aucun serveur joignable
    final container = ProviderContainer(overrides: [
      prefsProvider.overrideWithValue(prefs),
      recorderFactoryProvider.overrideWithValue(_Recorder.new),
      captionsFactoryProvider.overrideWithValue(_NoCaptions.new),
    ]);
    addTearDown(container.dispose);
    final db = container.read(dbProvider);
    await db.delete(db.outboxItems).go();
    // Comme main.dart : catalogue embarqué, puis envoi automatique.
    await container.read(sessionProvider.notifier).installOfflineCatalog(await rootBundle.loadString('assets/offline/catalogue.json'));
    container.read(syncProvider).startAuto();

    await tester.pumpWidget(UncontrolledProviderScope(container: container, child: const EchoApp()));

    Future<void> waitFor(Finder f, {int seconds = 20}) async {
      final end = DateTime.now().add(Duration(seconds: seconds));
      while (DateTime.now().isBefore(end)) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
        await tester.pump(const Duration(milliseconds: 100));
        if (f.evaluate().isNotEmpty) return;
      }
      fail('Introuvable après $seconds s : $f');
    }

    Future<void> tap(Finder f) async {
      if (f.evaluate().isEmpty) await tester.scrollUntilVisible(f, 300, scrollable: find.byType(Scrollable).hitTestable().first);
      await tester.ensureVisible(f.first);
      await tester.pump();
      await tester.tap(f.first);
      await tester.pump(const Duration(milliseconds: 200));
    }

    // 1. Langue : liste embarquée dans l'application
    await waitFor(find.text('Pular'));
    await tap(find.text('Pular'));
    await tap(find.text('Continuer'));
    await waitFor(find.text('Enregistrer ma voix'));

    // 2. Fiche de voix gardée sur le téléphone
    await tap(find.text('Enregistrer ma voix'));
    await waitFor(find.text('Ma fiche de voix'));
    await tap(find.text('Femme'));
    await tap(find.text('30 à 49 ans'));
    await tap(find.text('Continuer'));

    // 3. Consentement : texte embarqué, accord gardé, code de retrait créé sur le téléphone
    await waitFor(find.textContaining('Pourquoi ?'));
    await tap(find.text('Je participe volontairement.'));
    await tap(find.text('J’ai 18 ans ou plus.'));
    await tap(find.text('Recherche sur les langues guinéennes'));
    await tap(find.text('Accepter et continuer'));
    await waitFor(find.text('Merci ! Garde ce code secret.'));
    expect(find.textContaining('ton accord est gardé sur ce téléphone'), findsOneWidget);
    final code = prefs.getString('eg.pending.consent')!;
    expect(container.read(sessionProvider).pendingSetup, isTrue);
    await tap(find.text('J’ai noté mon code, continuer'));

    // 4. Enregistrement guidé : phrases embarquées, voix gardée sur le téléphone
    await waitFor(find.textContaining('Phrase 1 sur'));
    await tap(find.byIcon(Icons.mic_rounded));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 600)));
    await tester.pump(const Duration(milliseconds: 100));
    await tap(find.byIcon(Icons.stop_rounded));
    await waitFor(find.text('Envoyer ma contribution'));
    await tap(find.text('Envoyer ma contribution'));
    await waitFor(find.text('Enregistrée sur ton téléphone'));
    expect(prefs.getString('eg.token'), isNull, reason: 'aucune inscription possible sans réseau');

    // 5. Retour du réseau : AUCUN envoi manuel ; la minuterie automatique fait tout
    await container.read(sessionProvider.notifier).setApiBase(apiBase);
    await waitFor(find.text('Tout est envoyé'), seconds: 60);
    final s = container.read(sessionProvider);
    expect(s.pendingSetup, isFalse);
    expect(s.speakerCode, matches(RegExp(r'^L\d{4}$')));
    final api = Api(apiBase, token: prefs.getString('eg.token'));
    final consents = (await tester.runAsync(() => api.get('/me/consents')) as List).cast<Map>();
    expect(consents.single['id'], s.consentId);
    expect(code, contains(s.consentId!));
    final voices = (await tester.runAsync(() => api.get('/me/recordings')) as List).cast<Map>();
    expect(voices.single['code'], matches(RegExp(r'^E\d{6}$')));
    expect(voices.single['prompt_id'], isNotNull, reason: 'phrase du catalogue embarqué retrouvée par le serveur');
  });
}
