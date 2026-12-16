// Barre d'onglets : Accueil · Quiz · [Enregistrer] · Défis · Moi (mon profil et mes voix).
// « Enregistrer » est une action (le geste central de l'application) : elle ouvre l'écran d'enregistrement
// par-dessus les onglets, avec un retour.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../data/sync.dart';
import 'theme.dart';

const tabRoutes = ['/accueil', '/quiz', '', '/defis', '/moi'];

class TabsScaffold extends ConsumerWidget {
  const TabsScaffold({super.key, required this.location, required this.child});
  final String location;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final index = tabRoutes.indexWhere((r) => r.isNotEmpty && location.startsWith(r));
    final items = ref.watch(outboxProvider).value ?? const [];
    final waiting = items.where((i) => i.status == 'pending' || i.status == 'sending' || i.status == 'failed').length;
    return Scaffold(
      body: child,
      bottomNavigationBar: NavigationBarTheme(
        data: NavigationBarThemeData(
          backgroundColor: Colors.white,
          indicatorColor: orange.withValues(alpha: .14),
          labelTextStyle: WidgetStateProperty.resolveWith(
            (s) => TextStyle(fontSize: 12, fontWeight: s.contains(WidgetState.selected) ? FontWeight.w800 : FontWeight.w600,
                color: s.contains(WidgetState.selected) ? navy : muted),
          ),
          iconTheme: WidgetStateProperty.resolveWith((s) => IconThemeData(color: s.contains(WidgetState.selected) ? orange : muted)),
        ),
        child: NavigationBar(
          selectedIndex: index < 0 ? 0 : index,
          height: 76,
          onDestinationSelected: (i) {
            if (i == 2) {
              context.push('/enregistrer?mode=guided');
            } else {
              context.go(tabRoutes[i]);
            }
          },
          destinations: [
            const NavigationDestination(icon: Icon(Icons.home_outlined, size: 28), selectedIcon: Icon(Icons.home, size: 28), label: 'Accueil'),
            const NavigationDestination(icon: Icon(Icons.quiz_outlined, size: 28), selectedIcon: Icon(Icons.quiz, size: 28), label: 'Quiz'),
            NavigationDestination(
              icon: Container(
                width: 52,
                height: 52,
                decoration: const BoxDecoration(color: orange, shape: BoxShape.circle),
                child: const Icon(Icons.mic_rounded, color: Colors.white, size: 30),
              ),
              label: 'Enregistrer',
              tooltip: 'Enregistrer ma voix',
            ),
            const NavigationDestination(icon: Icon(Icons.emoji_events_outlined, size: 28), selectedIcon: Icon(Icons.emoji_events, size: 28), label: 'Défis'),
            NavigationDestination(
              icon: Badge(isLabelVisible: waiting > 0, label: Text('$waiting'), child: const Icon(Icons.person_outline_rounded, size: 28)),
              selectedIcon: Badge(isLabelVisible: waiting > 0, label: Text('$waiting'), child: const Icon(Icons.person_rounded, size: 28)),
              label: 'Moi',
              tooltip: 'Mon profil et mes voix',
            ),
          ],
        ),
      ),
    );
  }
}
