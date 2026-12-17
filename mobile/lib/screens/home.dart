// Accueil : les six modules (Voix, Jeux, Images, Textes, Quiz, Défis) et ma progression.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../data/api.dart';
import '../data/challenges.dart';
import '../data/db.dart';
import '../data/guide.dart';
import '../data/images.dart';
import '../data/session.dart';
import '../data/sync.dart';
import '../ui/pseudonym.dart';
import '../ui/say.dart';
import '../ui/tabs.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';

// Une image + un mot par module : pas de phrase à lire. Le bouton 🔊 explique tout à voix haute.
const _modules = [
  (route: '/jeux', icon: Icons.sports_esports_rounded, title: 'Jeux', color: Color(0xFF1F8A4C)),
  (route: '/images', icon: Icons.image_rounded, title: 'Images', color: Color(0xFF7B3FA0)),
  (route: '/textes', icon: Icons.edit_note_rounded, title: 'Textes', color: Color(0xFF0B1F3B)),
  (route: '/quiz', icon: Icons.quiz_rounded, title: 'Quiz', color: Color(0xFFF57C00)),
  (route: '/defis', icon: Icons.emoji_events_rounded, title: 'Défis', color: Color(0xFFB8860B)),
  (route: '/enregistrer?mode=free', icon: Icons.record_voice_over_rounded, title: 'Libre', color: Color(0xFFC0392B)),
];

const homeGuideFr = 'Bienvenue sur EchoGuinée. Appuie sur le gros micro orange pour enregistrer ta voix dans ta langue. '
    'En dessous, les jeux, les images, les textes, le quiz et les défis. '
    'En bas, à droite, l’onglet Moi montre ton profil et toutes tes voix : tu peux les réécouter, les refaire ou les supprimer.';

/// Consignes audio de base gardées sur le téléphone dès qu'il y a du réseau.
const guideKeys = ['welcome', 'home', 'me', 'record', 'profile', 'consent', 'prompt-free'];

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
    ref.read(voiceGuideProvider).prefetch(guideKeys);
  }

  // Une vignette par image (chaque image a deux consignes : décrire, puis nommer un objet) ;
  // 'at' = position de sa première consigne dans l'écran Images.
  List<Map<String, dynamic>> _images(SessionNotifier n) {
    final seen = <Object?>{};
    final out = <Map<String, dynamic>>[];
    var k = 0;
    for (final p in n.cached('prompts.image')) {
      if (p is! Map || p['image'] is! Map) continue;
      final im = (p['image'] as Map).cast<String, dynamic>();
      if (seen.add(im['id'])) out.add({...im, 'at': k});
      k++;
    }
    return out;
  }

  // Défi du jour : 3 consignes différentes enregistrées aujourd'hui, dans sa langue (compté sur le téléphone).
  static const dailyGoal = 3;
  Widget _dailyCard(Session s) {
    final items = ref.watch(outboxProvider).value ?? const <OutboxItem>[];
    final done = dailyChallenges(items, DateTime.now(), s.consentId!, s.lang!).clamp(0, dailyGoal);
    final ok = done >= dailyGoal;
    return Semantics(
      label: 'Défi du jour : $done sur $dailyGoal',
      child: Container(
        key: const ValueKey('home-daily'),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(color: ok ? const Color(0xFFE6F4EA) : light, borderRadius: BorderRadius.circular(14)),
        child: Row(children: [
          Icon(ok ? Icons.emoji_events_rounded : Icons.local_fire_department_rounded, color: orange, size: 30),
          const SizedBox(width: 10),
          Expanded(
            child: Text(ok ? 'Défi du jour réussi !' : 'Défi du jour : $dailyGoal phrases',
                style: const TextStyle(fontWeight: FontWeight.w800, color: navy)),
          ),
          for (var i = 0; i < dailyGoal; i++)
            Padding(
              padding: const EdgeInsets.only(left: 4),
              child: Icon(i < done ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
                  color: i < done ? orange : muted, size: 26),
            ),
        ]),
      ),
    );
  }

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
                child: Row(children: [
                  Icon(Icons.cloud_off_rounded, color: muted),
                  SizedBox(width: 8),
                  Expanded(child: Text('Sans réseau : tu peux quand même enregistrer.', style: TextStyle(color: muted, fontWeight: FontWeight.w600))),
                ]),
              ),
            Row(children: [
              const SayButton(k: 'home', french: homeGuideFr, size: 60),
              const SizedBox(width: 12),
              Expanded(
                child: Semantics(
                  button: true,
                  label: 'Changer de langue',
                  child: InkWell(
                    borderRadius: BorderRadius.circular(14),
                    onTap: () => context.go('/'),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                      decoration: BoxDecoration(borderRadius: BorderRadius.circular(14), border: Border.all(color: line, width: 1.5)),
                      child: Row(children: [
                        const Icon(Icons.translate_rounded, color: navy, size: 26),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(s.langName ?? s.lang ?? '—', overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: navy)),
                        ),
                        const Icon(Icons.swap_horiz_rounded, color: orange),
                      ]),
                    ),
                  ),
                ),
              ),
            ]),
            if (progress != null) ...[const SizedBox(height: 12), _progressCard(progress!)],
            if (s.canRecord) ...[const SizedBox(height: 12), _dailyCard(s)],
            const SizedBox(height: 18),
            // Le geste central : un très gros micro, reconnaissable sans lire (le micro et son mot : un seul bouton).
            Center(
              child: Semantics(
                button: true,
                label: 'Enregistrer ma voix',
                excludeSemantics: true,
                child: InkWell(
                  key: const ValueKey('home-mic'),
                  borderRadius: BorderRadius.circular(24),
                  onTap: () => context.push('/enregistrer?mode=guided'),
                  child: Padding(
                    padding: const EdgeInsets.all(8),
                    child: Column(children: [
                      Container(
                        width: 150,
                        height: 150,
                        decoration: BoxDecoration(
                          color: orange,
                          shape: BoxShape.circle,
                          border: Border.all(color: Colors.white, width: 6),
                          boxShadow: [BoxShadow(color: navy.withValues(alpha: .18), blurRadius: 20, offset: const Offset(0, 8))],
                        ),
                        child: const Icon(Icons.mic_rounded, color: Colors.white, size: 76),
                      ),
                      const SizedBox(height: 8),
                      const Text('Enregistrer ma voix', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: navy)),
                    ]),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 22),
            Text('Que veux-tu faire ?', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 10),
            GridView.count(
              crossAxisCount: 3,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              mainAxisSpacing: 10,
              crossAxisSpacing: 10,
              childAspectRatio: .95,
              children: [
                for (final m in _modules)
                  _Module(
                    icon: m.icon,
                    title: m.title,
                    color: m.color,
                    // Quiz et Défis sont des onglets : on y bascule ; les autres modules s'ouvrent par-dessus.
                    onTap: () => tabRoutes.contains(m.route) ? context.go(m.route) : context.push(m.route),
                  ),
              ],
            ),
            if (images.isNotEmpty) ...[
              const SizedBox(height: 18),
              Row(children: [
                Expanded(child: Text('${images.length} images à décrire et à nommer', style: Theme.of(context).textTheme.titleMedium)),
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
                      onTap: () => context.push('/images?i=${images[k]['at'] ?? k}'),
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
          ],
        ),
      ),
    );
  }

  Widget _mini(IconData icon, String value, Color color) => Expanded(
        child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          Icon(icon, color: color, size: 26),
          const SizedBox(width: 4),
          Text(value, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: navy)),
        ]),
      );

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
            // Icônes + nombres : se lit sans savoir lire.
            Row(children: [
              _mini(Icons.star_rounded, '${r['level']}', orange),
              _mini(Icons.monetization_on_rounded, '${r['coins']}', const Color(0xFFB8860B)),
              _mini(Icons.military_tech_rounded, '$earned', navy),
              if (pending > 0) _mini(Icons.hourglass_top_rounded, '+$pending', muted),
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
  const _Module({required this.icon, required this.title, required this.color, required this.onTap});
  final IconData icon;
  final String title;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Card(
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            CircleAvatar(radius: 30, backgroundColor: color, child: Icon(icon, color: Colors.white, size: 32)),
            const SizedBox(height: 8),
            Text(title, style: const TextStyle(fontWeight: FontWeight.w800, color: navy, fontSize: 16)),
          ]),
        ),
      );
}
