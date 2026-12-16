// Accueil : les six modules (Voix, Jeux, Images, Textes, Quiz, Défis) et ma progression.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../data/api.dart';
import '../data/images.dart';
import '../data/session.dart';
import '../ui/pseudonym.dart';
import '../ui/tabs.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';

const _modules = [
  (route: '/enregistrer?mode=guided', icon: Icons.mic_rounded, title: 'Voix', text: 'Dis des phrases utiles dans ta langue.'),
  (route: '/jeux', icon: Icons.sports_esports_outlined, title: 'Jeux', text: 'Missions : téléphone, marché.'),
  (route: '/images', icon: Icons.image_outlined, title: 'Images', text: 'Décris une scène de la vie.'),
  (route: '/textes', icon: Icons.edit_note, title: 'Textes', text: 'Propose mots, proverbes, traductions.'),
  (route: '/quiz', icon: Icons.quiz_outlined, title: 'Quiz', text: 'Écoute une voix, trouve le sens.'),
  (route: '/defis', icon: Icons.emoji_events_outlined, title: 'Défis', text: 'Objectifs par langue et région, badges.'),
];

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  Map<String, dynamic>? progress;
  bool offline = false;
  List<Map<String, dynamic>> images = const [];

  @override
  void initState() {
    super.initState();
    // Garder phrases, missions et images sur l'appareil dès qu'il y a du réseau.
    final n = ref.read(sessionProvider.notifier);
    images = _images(n);
    n.prefetchCatalog().then((_) {
      if (mounted) setState(() => images = _images(n));
    });
    _loadProgress();
  }

  List<Map<String, dynamic>> _images(SessionNotifier n) =>
      [for (final p in n.cached('prompts.image')) if (p is Map && p['image'] is Map) (p['image'] as Map).cast<String, dynamic>()];

  Future<void> _loadProgress() async {
    final s = ref.read(sessionProvider);
    if (s.token == null) return;
    try {
      // En ligne : à jour ; hors connexion : dernière progression connue.
      final (r, off) = await ref.read(sessionProvider.notifier).getOrCached('/me/progress', 'progress');
      if (mounted) {
        setState(() {
          progress = r;
          offline = off;
        });
      }
      if (!off) ref.read(sessionProvider.notifier).refreshPseudonym();
    } on ApiException {
      // erreur serveur : pas de carte de progression
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(sessionProvider);
    return Scaffold(
      appBar: AppBar(
        title: Image.asset('assets/logo-echoguinee.png', height: 34),
        actions: [
          const SyncChip(),
          IconButton(tooltip: 'Mon profil', onPressed: () => context.push(ref.read(sessionProvider).hasProfile ? '/profil' : '/profil?next=/accueil'), icon: const Icon(Icons.account_circle_outlined)),
          IconButton(tooltip: 'Réglages', onPressed: () => context.push('/reglages'), icon: const Icon(Icons.settings_outlined)),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _loadProgress,
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            if (s.pseudonym != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Row(children: [
                  Expanded(
                    child: Text('Salut, ${s.pseudonym} !',
                        overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: navy)),
                  ),
                  IconButton(
                    tooltip: 'Modifier mon pseudonyme',
                    onPressed: () => showPseudonymSheet(context),
                    icon: const Icon(Icons.edit_outlined, color: orange),
                  ),
                ]),
              ),
            if (offline)
              const Padding(
                padding: EdgeInsets.only(bottom: 10),
                child: Notice('Hors connexion : tu peux enregistrer, écrire et jouer au quiz « Nos langues ». Tout part dès le retour du réseau.'),
              ),
            Card(
              child: ListTile(
                leading: const Icon(Icons.translate, color: navy),
                title: Text(s.langName ?? s.lang ?? '—', style: const TextStyle(fontWeight: FontWeight.w800)),
                subtitle: const Text('Ta langue'),
                trailing: TextButton(onPressed: () => context.go('/'), child: const Text('Changer')),
              ),
            ),
            if (progress != null) ...[const SizedBox(height: 12), _progressCard(progress!)],
            const SizedBox(height: 14),
            FilledButton.icon(
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(62), textStyle: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800)),
              onPressed: () => context.push('/enregistrer?mode=guided'),
              icon: const Icon(Icons.mic_rounded, size: 26),
              label: const Text('Enregistrer ma voix'),
            ),
            const SizedBox(height: 18),
            Text('Que veux-tu faire ?', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 10),
            GridView.count(
              crossAxisCount: 2,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              mainAxisSpacing: 10,
              crossAxisSpacing: 10,
              childAspectRatio: 1.05,
              children: [
                for (final m in _modules)
                  _Module(
                    icon: m.icon,
                    title: m.title,
                    text: m.text,
                    // Quiz et Défis sont des onglets : on y bascule ; les autres modules s'ouvrent par-dessus.
                    onTap: () => tabRoutes.contains(m.route) ? context.go(m.route) : context.push(m.route),
                  ),
              ],
            ),
            if (images.isNotEmpty) ...[
              const SizedBox(height: 18),
              Row(children: [
                Expanded(child: Text('${images.length} scènes à décrire', style: Theme.of(context).textTheme.titleMedium)),
                TextButton(onPressed: () => context.push('/images'), child: const Text('Tout voir')),
              ]),
              const SizedBox(height: 6),
              SizedBox(
                height: 104,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: images.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 10),
                  itemBuilder: (context, k) => Semantics(
                    button: true,
                    label: 'Décrire : ${images[k]['concept'] ?? ''}',
                    child: GestureDetector(
                      onTap: () => context.push('/images?i=$k'),
                      child: Container(
                        width: 140,
                        decoration: BoxDecoration(borderRadius: BorderRadius.circular(12), border: Border.all(color: line)),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(11),
                          child: ExcludeSemantics(child: PromptImage(key: ValueKey('home-img-${images[k]['id']}'), api: s.api(), image: images[k])),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
            const SizedBox(height: 14),
            OutlinedButton.icon(
              onPressed: () => context.go('/contributions'),
              icon: const Icon(Icons.inventory_2_outlined),
              label: const Text('Mes contributions'),
            ),
            const SizedBox(height: 10),
            const Text('Les points sont confirmés seulement après validation humaine de ta contribution.',
                textAlign: TextAlign.center, style: TextStyle(color: muted, fontSize: 13)),
          ],
        ),
      ),
    );
  }

  Widget _progressCard(Map<String, dynamic> r) {
    final earned = (r['badges'] as List).where((b) => b['earned'] == true).length;
    final xp = r['xp'] as int, next = r['next_level_xp'] as int, pending = r['xp_pending'] as int;
    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => context.go('/defis'),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Niveau ${r['level']} · $earned badge${earned > 1 ? 's' : ''}', style: const TextStyle(color: muted, fontSize: 13)),
                  Text('$xp XP · ${r['coins']} EchoCoins', style: const TextStyle(fontWeight: FontWeight.w800, color: navy)),
                ]),
              ),
              if (pending > 0)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(color: orange.withValues(alpha: .12), borderRadius: BorderRadius.circular(20)),
                  child: Text('+$pending XP en attente', style: const TextStyle(color: orange, fontWeight: FontWeight.w700, fontSize: 12)),
                ),
            ]),
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: LinearProgressIndicator(value: (xp / (next == 0 ? 1 : next)).clamp(0, 1).toDouble(), minHeight: 8, backgroundColor: line, color: orange),
            ),
          ]),
        ),
      ),
    );
  }
}

class _Module extends StatelessWidget {
  const _Module({required this.icon, required this.title, required this.text, required this.onTap});
  final IconData icon;
  final String title, text;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Card(
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              CircleAvatar(backgroundColor: orange.withValues(alpha: .12), child: Icon(icon, color: orange)),
              const Spacer(),
              Text(title, style: const TextStyle(fontWeight: FontWeight.w800, color: navy, fontSize: 17)),
              const SizedBox(height: 2),
              Text(text, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: muted, fontSize: 13)),
            ]),
          ),
        ),
      );
}
