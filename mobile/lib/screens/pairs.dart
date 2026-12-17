// Jeu des paires : retrouver deux fois la même image, sans rien lire.
// Moteur : data/challenges.dart (Pairs). Une fois une paire trouvée, on peut dire le nom de l'objet
// dans sa langue : c'est une vraie contribution (consigne « nommer l'objet » de l'image).
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../data/challenges.dart';
import '../data/images.dart';
import '../data/session.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';

class PairsScreen extends ConsumerStatefulWidget {
  const PairsScreen({super.key});

  @override
  ConsumerState<PairsScreen> createState() => _PairsScreenState();
}

class _PairsScreenState extends ConsumerState<PairsScreen> {
  Map<int, Map<String, dynamic>> images = {}; // id de l'image -> image
  Map<int, int> namePrompt = {}; // id de l'image -> consigne « Comment dit-on … ? »
  Pairs<int>? game;
  int size = 3;
  bool duo = false;
  Timer? _hide;

  @override
  void initState() {
    super.initState();
    final n = ref.read(sessionProvider.notifier);
    _read(n);
    n.prefetchCatalog().then((_) {
      if (mounted) setState(() => _read(n));
    });
  }

  void _read(SessionNotifier n) {
    final imgs = <int, Map<String, dynamic>>{};
    final names = <int, int>{};
    for (final p in n.cached('prompts.image')) {
      if (p is! Map || p['image'] is! Map) continue;
      final im = (p['image'] as Map).cast<String, dynamic>();
      final id = im['id'] as int;
      imgs[id] = im;
      if (p['params'] is Map && (p['params'] as Map)['objet_fr'] != null) names[id] = p['id'] as int;
    }
    images = imgs;
    namePrompt = names;
    if (game == null && images.length >= 3) _deal();
  }

  void _deal() {
    _hide?.cancel();
    size = size.clamp(3, images.length >= 6 ? 6 : (images.length >= 4 ? 4 : 3));
    if (game == null || game!.duo != duo) game = Pairs<int>(images.keys, duo: duo); // même partie : le record est gardé
    game!.deal(size);
  }

  @override
  void dispose() {
    _hide?.cancel();
    super.dispose();
  }

  void _tap(int k) {
    final g = game!;
    if (g.second != null) return;
    setState(() => g.flip(k));
    if (g.second != null) {
      _hide = Timer(const Duration(milliseconds: 900), () {
        if (mounted) setState(g.hideMismatch);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(sessionProvider);
    final g = game;
    return Scaffold(
      appBar: AppBar(title: const Text('Jeu des paires')),
      body: g == null
          ? const Padding(padding: EdgeInsets.all(20), child: Notice('Chargement des images… (connexion nécessaire la première fois)'))
          : ListView(padding: const EdgeInsets.all(16), children: [
              Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
                for (final n in const [3, 4, 6])
                  if (n <= images.length)
                    ChoiceChip(
                      label: Text('$n paires'),
                      selected: size == n,
                      selectedColor: orange,
                      labelStyle: TextStyle(color: size == n ? Colors.white : navy, fontWeight: FontWeight.w700),
                      onSelected: (_) => setState(() {
                        size = n;
                        _deal();
                      }),
                    ),
                FilterChip(
                  avatar: const Icon(Icons.people_alt_rounded, size: 18),
                  label: const Text('À deux'),
                  selected: duo,
                  onSelected: (v) => setState(() {
                    duo = v;
                    _deal();
                  }),
                ),
              ]),
              const SizedBox(height: 10),
              _status(g),
              const SizedBox(height: 10),
              GridView.count(
                crossAxisCount: g.cards.length > 8 ? 4 : 3,
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                mainAxisSpacing: 8,
                crossAxisSpacing: 8,
                children: [for (var k = 0; k < g.cards.length; k++) _card(s, g, k)],
              ),
              if (g.won) ...[const SizedBox(height: 16), _won(g)],
            ]),
    );
  }

  Widget _status(Pairs<int> g) {
    if (g.duo) {
      final sc = g.scores;
      return Row(children: [
        for (final p in const [0, 1])
          Expanded(
            child: Container(
              margin: EdgeInsets.only(right: p == 0 ? 6 : 0, left: p == 1 ? 6 : 0),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: g.player == p && !g.won ? orange : light,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text('Joueur ${p + 1} : ${sc[p]}',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontWeight: FontWeight.w800, color: g.player == p && !g.won ? Colors.white : navy)),
            ),
          ),
      ]);
    }
    return Text('Coups : ${g.moves}${g.record != null ? '  ·  Record : ${g.record}' : ''}',
        style: const TextStyle(fontWeight: FontWeight.w800, color: navy));
  }

  Widget _card(Session s, Pairs<int> g, int k) {
    final shown = g.visible(k);
    final im = images[g.cards[k]]!;
    return Semantics(
      button: !shown,
      label: shown ? 'Image : ${im['concept'] ?? ''}' : 'Carte cachée ${k + 1}',
      child: GestureDetector(
        key: ValueKey('pair-$k'),
        onTap: shown ? null : () => _tap(k),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          decoration: BoxDecoration(
            color: shown ? Colors.white : navy,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: shown ? orange : navy, width: 2),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: shown
                ? ExcludeSemantics(child: PromptImage(key: ValueKey('pair-img-$k-${im['id']}'), api: s.api(), image: im))
                : const Center(child: Icon(Icons.question_mark_rounded, color: orange, size: 36)),
          ),
        ),
      ),
    );
  }

  Widget _won(Pairs<int> g) {
    final found = g.cards.toSet().toList();
    final sc = g.scores;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (g.duo)
            Text(sc[0] == sc[1] ? 'Égalité !' : 'Bravo, joueur ${sc[0] > sc[1] ? 1 : 2} !',
                textAlign: TextAlign.center, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: navy))
          else
            Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              for (var i = 0; i < 3; i++)
                Icon(i < g.stars ? Icons.star_rounded : Icons.star_border_rounded, color: orange, size: 44),
            ]),
          const SizedBox(height: 10),
          const Text('Dis maintenant le nom d’un objet trouvé, dans ta langue :',
              style: TextStyle(fontWeight: FontWeight.w700, color: navy)),
          const SizedBox(height: 8),
          SizedBox(
            height: 92,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: found.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (context, i) {
                final id = found[i];
                final pid = namePrompt[id];
                return Semantics(
                  button: true,
                  label: 'Dire le nom : ${images[id]!['concept'] ?? ''}',
                  child: GestureDetector(
                    onTap: pid == null ? null : () => context.push('/enregistrer?mode=image&prompt=$pid'),
                    child: Stack(children: [
                      Container(
                        width: 92,
                        decoration: BoxDecoration(borderRadius: BorderRadius.circular(10), border: Border.all(color: line)),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(9),
                          child: ExcludeSemantics(child: PromptImage(key: ValueKey('won-$id'), api: ref.read(sessionProvider).api(), image: images[id]!)),
                        ),
                      ),
                      const Positioned(
                        right: 4,
                        bottom: 4,
                        child: CircleAvatar(radius: 14, backgroundColor: orange, child: Icon(Icons.mic_rounded, color: Colors.white, size: 16)),
                      ),
                    ]),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: () => setState(_deal),
            icon: const Icon(Icons.replay_rounded),
            label: const Text('Rejouer'),
          ),
        ]),
      ),
    );
  }
}
