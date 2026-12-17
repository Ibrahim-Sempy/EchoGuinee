// Images : décrire une scène à l'oral ou par écrit. Les descriptions sont reliées au même concept visuel,
// sans être considérées comme des traductions équivalentes.
// Défilement : glisser l'image du doigt, flèches, ou toucher une vignette.
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../data/images.dart';
import '../data/session.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';

class ImagesScreen extends ConsumerStatefulWidget {
  const ImagesScreen({super.key, this.initial = 0});
  final int initial; // image ouverte au départ (depuis la bande d'images de l'accueil)

  @override
  ConsumerState<ImagesScreen> createState() => _ImagesScreenState();
}

class _ImagesScreenState extends ConsumerState<ImagesScreen> {
  List<Map<String, dynamic>> prompts = const [];
  int i = 0;
  late final pages = PageController(viewportFraction: .92, initialPage: widget.initial);
  final thumbs = ScrollController();

  @override
  void initState() {
    super.initState();
    final n = ref.read(sessionProvider.notifier);
    prompts = _read(n);
    i = prompts.isEmpty ? 0 : widget.initial.clamp(0, prompts.length - 1);
    if (i > 0) WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _onPage(i) : null);
    n.prefetchCatalog().then((_) {
      if (mounted) setState(() => prompts = _read(n));
    });
  }

  List<Map<String, dynamic>> _read(SessionNotifier n) =>
      [for (final p in n.cached('prompts.image')) if (p is Map && p['image'] is Map) p.cast<String, dynamic>()];

  @override
  void dispose() {
    pages.dispose();
    thumbs.dispose();
    super.dispose();
  }

  void _go(int k) {
    if (k < 0 || k >= prompts.length) return;
    pages.animateToPage(k, duration: const Duration(milliseconds: 280), curve: Curves.easeOut);
  }

  void _onPage(int k) {
    setState(() => i = k);
    if (thumbs.hasClients) {
      final target = (k * 84.0 - 120).clamp(0.0, thumbs.position.maxScrollExtent);
      thumbs.animateTo(target, duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(sessionProvider);
    final p = prompts.isEmpty ? null : prompts[i.clamp(0, prompts.length - 1)];
    final img = p == null ? null : (p['image'] as Map).cast<String, dynamic>();
    return Scaffold(
      appBar: AppBar(title: const Text('Images'), actions: const [Padding(padding: EdgeInsets.only(right: 12), child: SyncChip())]),
      body: p == null
          ? const Padding(padding: EdgeInsets.all(20), child: Notice('Chargement des images… (connexion nécessaire la première fois)'))
          : Column(children: [
              const SizedBox(height: 10),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Row(children: [
                  IconButton(tooltip: 'Image précédente', onPressed: i > 0 ? () => _go(i - 1) : null, icon: const Icon(Icons.chevron_left_rounded)),
                  Expanded(
                    child: Column(children: [
                      Text('Image ${i + 1} sur ${prompts.length}', style: const TextStyle(fontWeight: FontWeight.w800, color: navy)),
                      const Text('Glisse pour changer d’image', style: TextStyle(color: muted, fontSize: 12)),
                    ]),
                  ),
                  IconButton(
                      tooltip: 'Image suivante',
                      onPressed: i < prompts.length - 1 ? () => _go(i + 1) : null,
                      icon: const Icon(Icons.chevron_right_rounded)),
                ]),
              ),
              Expanded(
                child: PageView.builder(
                  key: const ValueKey('images-pages'),
                  controller: pages,
                  // glisser au doigt, au stylet ou à la souris (PC, navigateur)
                  scrollBehavior: ScrollConfiguration.of(context).copyWith(dragDevices: PointerDeviceKind.values.toSet()),
                  itemCount: prompts.length,
                  onPageChanged: _onPage,
                  itemBuilder: (context, k) => _page(s, prompts[k]),
                ),
              ),
              SizedBox(
                height: 64,
                child: ListView.separated(
                  controller: thumbs,
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  itemCount: prompts.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 8),
                  itemBuilder: (context, k) {
                    final im = (prompts[k]['image'] as Map).cast<String, dynamic>();
                    return Semantics(
                      button: true,
                      selected: k == i,
                      label: 'Image ${k + 1} : ${im['concept'] ?? ''}',
                      child: GestureDetector(
                        onTap: () => _go(k),
                        child: Container(
                          width: 76,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: k == i ? orange : line, width: k == i ? 3 : 1),
                          ),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(8),
                            child: ExcludeSemantics(child: PromptImage(key: ValueKey('thumb-${im['id']}'), api: s.api(), image: im)),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
                child: Row(children: [
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: () => context.push('/enregistrer?mode=image&prompt=${p['id']}'),
                      icon: const Icon(Icons.mic_rounded),
                      label: const Text('Répondre à l’oral'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () => context.push(_objet(p) != null
                          ? '/textes?kind=translation&source=${Uri.encodeQueryComponent(_objet(p)!)}'
                          : '/textes?kind=image_description&image=${img!['id']}'),
                      icon: const Icon(Icons.edit_outlined),
                      label: const Text('Répondre par écrit'),
                    ),
                  ),
                ]),
              ),
            ]),
    );
  }

  // Consigne « nommer un objet » : le mot français à traduire (sinon, consigne de description).
  String? _objet(Map<String, dynamic> p) => (p['params'] is Map ? (p['params'] as Map)['objet_fr'] : null) as String?;

  Widget _page(Session s, Map<String, dynamic> p) {
    final img = (p['image'] as Map).cast<String, dynamic>();
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
      child: Card(
        clipBehavior: Clip.antiAlias,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Expanded(child: PromptImage(key: ValueKey(img['id']), api: s.api(), image: img)),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(_objet(p) != null ? 'NOMME L’OBJET DANS TA LANGUE' : '${img['concept'] ?? 'Consigne'}'.toUpperCase(),
                  style: const TextStyle(color: muted, fontSize: 12, fontWeight: FontWeight.w700, letterSpacing: .5)),
              const SizedBox(height: 4),
              Text('${p['text_ref']}', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: navy)),
            ]),
          ),
        ]),
      ),
    );
  }
}
