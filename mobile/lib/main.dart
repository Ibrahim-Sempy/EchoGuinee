// EchoGuinée — application mobile contributeur. « Nos langues. Nos voix. Notre avenir. »
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app.dart';
import 'data/session.dart';
import 'data/sync.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final prefs = await SharedPreferences.getInstance();
  final container = ProviderContainer(overrides: [prefsProvider.overrideWithValue(prefs)]);
  // Hors connexion dès le premier lancement : langues, phrases et consentement embarqués.
  await container.read(sessionProvider.notifier).installOfflineCatalog(await rootBundle.loadString('assets/offline/catalogue.json'));
  // Envoi automatique : au démarrage, au retour du réseau et toutes les 30 s.
  container.read(syncProvider).startAuto();
  runApp(UncontrolledProviderScope(container: container, child: const EchoApp()));
}
