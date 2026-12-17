import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'data/session.dart';
import 'screens/challenges.dart';
import 'screens/consent.dart';
import 'screens/games.dart';
import 'screens/home.dart';
import 'screens/pairs.dart';
import 'screens/images.dart';
import 'screens/lexicon.dart';
import 'screens/me.dart';
import 'screens/profile.dart';
import 'screens/quiz.dart';
import 'screens/record.dart';
import 'screens/settings.dart';
import 'screens/texts.dart';
import 'screens/welcome.dart';
import 'ui/tabs.dart';
import 'ui/theme.dart';

final routerProvider = Provider<GoRouter>((ref) {
  final start = ref.read(sessionProvider).lang == null ? '/' : '/accueil';
  return GoRouter(
    initialLocation: start,
    routes: [
      GoRoute(path: '/', builder: (_, _) => const WelcomeScreen()),
      // Onglets : les écrans « carrefour ». Les parcours (enregistrer, jeux…) s'ouvrent par-dessus.
      ShellRoute(
        builder: (_, st, child) => TabsScaffold(location: st.uri.path, child: child),
        routes: [
          GoRoute(path: '/accueil', pageBuilder: (_, _) => const NoTransitionPage(child: HomeScreen())),
          GoRoute(path: '/quiz', pageBuilder: (_, _) => const NoTransitionPage(child: QuizScreen())),
          GoRoute(path: '/defis', pageBuilder: (_, _) => const NoTransitionPage(child: ChallengesScreen())),
          GoRoute(path: '/moi', pageBuilder: (_, _) => const NoTransitionPage(child: MeScreen())),
        ],
      ),
      // Ancienne adresse de « Mes contributions » : tout est maintenant dans l'onglet « Moi ».
      GoRoute(path: '/contributions', redirect: (_, _) => '/moi'),
      GoRoute(path: '/profil', builder: (_, st) => ProfileScreen(next: st.uri.queryParameters['next'])),
      GoRoute(path: '/consentement', builder: (_, st) => ConsentScreen(next: st.uri.queryParameters['next'])),
      GoRoute(
        path: '/enregistrer',
        builder: (_, st) {
          final m = st.uri.queryParameters['mode'];
          return RecordScreen(
            key: ValueKey(st.uri.toString()),
            mode: const ['free', 'game', 'image'].contains(m) ? m! : 'guided',
            promptId: int.tryParse(st.uri.queryParameters['prompt'] ?? ''),
            replaces: st.uri.queryParameters['replace'],
          );
        },
      ),
      GoRoute(path: '/jeux', builder: (_, _) => const GamesScreen()),
      GoRoute(path: '/paires', builder: (_, _) => const PairsScreen()),
      GoRoute(path: '/lexique', builder: (_, _) => const LexiconScreen()),
      GoRoute(path: '/images', builder: (_, st) => ImagesScreen(initial: int.tryParse(st.uri.queryParameters['i'] ?? '') ?? 0)),
      GoRoute(
        path: '/textes',
        builder: (_, st) => TextsScreen(
          kind: st.uri.queryParameters['kind'],
          imageId: int.tryParse(st.uri.queryParameters['image'] ?? ''),
          sourceText: st.uri.queryParameters['source'],
        ),
      ),
      GoRoute(path: '/reglages', builder: (_, _) => const SettingsScreen()),
    ],
  );
});

class EchoApp extends ConsumerWidget {
  const EchoApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => MaterialApp.router(
        title: 'EchoGuinée',
        debugShowCheckedModeBanner: false,
        theme: buildTheme(),
        routerConfig: ref.watch(routerProvider),
      );
}
