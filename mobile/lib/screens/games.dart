// Jeux : missions du quotidien. Simulation pure : aucun paiement, aucune connexion à un opérateur.
// La réponse vocale est une vraie contribution, rattachée à l'intention (ex. ACHAT_PASS_INTERNET).
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../data/session.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';

class GamesScreen extends ConsumerStatefulWidget {
  const GamesScreen({super.key});

  @override
  ConsumerState<GamesScreen> createState() => _GamesScreenState();
}

class _GamesScreenState extends ConsumerState<GamesScreen> {
  List<dynamic> prompts = const [];

  @override
  void initState() {
    super.initState();
    final n = ref.read(sessionProvider.notifier);
    prompts = n.cached('prompts.game');
    n.prefetchCatalog().then((_) {
      if (mounted) setState(() => prompts = n.cached('prompts.game'));
    });
  }

  Map<String, dynamic>? _byDomain(String d) {
    for (final p in prompts) {
      if (p['domain'] == d) return (p as Map).cast<String, dynamic>();
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final telecom = _byDomain('telecom');
    final market = _byDomain('commerce');
    return Scaffold(
      appBar: AppBar(title: const Text('Jeux'), actions: const [Padding(padding: EdgeInsets.only(right: 12), child: SyncChip())]),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          if (prompts.isEmpty) const Notice('Chargement des missions… Hors connexion, ouvre d’abord l’application une fois avec Internet.'),
          Card(
            child: InkWell(
              key: const ValueKey('games-pairs'),
              borderRadius: BorderRadius.circular(12),
              onTap: () => context.push('/paires'),
              child: const Padding(
                padding: EdgeInsets.all(16),
                child: Row(children: [
                  CircleAvatar(backgroundColor: light, child: Icon(Icons.grid_view_rounded, color: orange)),
                  SizedBox(width: 10),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('Jeu des paires', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: navy)),
                      Text('Retrouve les images, seul ou à deux, puis dis leur nom dans ta langue.', style: TextStyle(color: muted)),
                    ]),
                  ),
                  Icon(Icons.play_circle_fill_rounded, color: orange, size: 40),
                ]),
              ),
            ),
          ),
          sectionGap,
          _Mission(
            icon: Icons.smartphone,
            title: 'Mon téléphone',
            header: Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(color: navy, borderRadius: BorderRadius.circular(14)),
              child: const Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Solde virtuel', style: TextStyle(color: Color(0xFFC3CDDB), fontSize: 13)),
                Text('25 000 GNF', style: TextStyle(color: Colors.white, fontSize: 28, fontWeight: FontWeight.w800)),
                SizedBox(height: 6),
                Text('Pass disponibles : 1 Go · 2 Go · 5 Go', style: TextStyle(color: Color(0xFFC3CDDB), fontSize: 13)),
              ]),
            ),
            prompt: telecom,
            fallback: 'Demande un forfait Internet dans ta langue.',
            note: 'Simulation : aucun achat n’est effectué et EchoGuinée n’est relié à aucun opérateur. '
                'Ta phrase aide les futurs services à comprendre nos langues.',
          ),
          sectionGap,
          _Mission(icon: Icons.shopping_basket_outlined, title: 'Au marché', prompt: market, fallback: 'Demande le prix d’un kilo de riz.'),
        ],
      ),
    );
  }
}

class _Mission extends StatelessWidget {
  const _Mission({required this.icon, required this.title, required this.prompt, required this.fallback, this.header, this.note});
  final IconData icon;
  final String title, fallback;
  final Map<String, dynamic>? prompt;
  final Widget? header;
  final String? note;

  @override
  Widget build(BuildContext context) => Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              CircleAvatar(backgroundColor: light, child: Icon(icon, color: orange)),
              const SizedBox(width: 10),
              Text(title, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: navy)),
            ]),
            const SizedBox(height: 12),
            if (header != null) ...[header!, const SizedBox(height: 12)],
            Text.rich(TextSpan(children: [
              const TextSpan(text: 'Mission : ', style: TextStyle(fontWeight: FontWeight.w800)),
              TextSpan(text: (prompt?['text_ref'] as String?) ?? fallback),
            ])),
            if (prompt?['intent'] != null) ...[
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(color: light, borderRadius: BorderRadius.circular(20)),
                  child: Text('Intention : ${prompt!['intent']}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: muted)),
                ),
              ),
            ],
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: prompt == null ? null : () => context.push('/enregistrer?mode=game&prompt=${prompt!['id']}'),
              icon: const Icon(Icons.mic_rounded),
              label: const Text('Parler dans ma langue'),
            ),
            if (note != null) ...[const SizedBox(height: 8), Text(note!, style: const TextStyle(color: muted, fontSize: 13))],
          ]),
        ),
      );
}
