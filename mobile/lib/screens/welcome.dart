// Choix de la langue (premier écran). Liste tirée de l'API, gardée sur l'appareil pour le hors-ligne.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../data/api.dart';
import '../data/session.dart';
import '../ui/say.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';

const welcomeGuideFr = 'Bienvenue sur EchoGuinée. Nos langues, nos voix, notre avenir. '
    'Touche le nom de ta langue, puis appuie sur le bouton orange en bas.';

class WelcomeScreen extends ConsumerStatefulWidget {
  const WelcomeScreen({super.key});

  @override
  ConsumerState<WelcomeScreen> createState() => _WelcomeScreenState();
}

class _WelcomeScreenState extends ConsumerState<WelcomeScreen> {
  List<dynamic> languages = const [];
  String? selected;
  String? error;
  bool loading = true;

  @override
  void initState() {
    super.initState();
    final n = ref.read(sessionProvider.notifier);
    languages = n.cached('languages');
    selected = ref.read(sessionProvider).lang;
    _load();
  }

  Future<void> _load() async {
    setState(() {
      loading = true;
      error = null;
    });
    final n = ref.read(sessionProvider.notifier);
    try {
      final list = await ref.read(sessionProvider).api().get('/languages') as List;
      await n.cache('languages', list);
      if (mounted) setState(() => languages = list);
    } on ApiException catch (e) {
      if (mounted && languages.isEmpty) setState(() => error = '${e.message} Vérifie l’adresse du serveur dans les réglages.');
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final open = languages.where((l) => l['collection_enabled'] == true).toList();
    final soon = languages.where((l) => l['collection_enabled'] != true).toList();
    return Scaffold(
      backgroundColor: Colors.white,
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 24, 20, 24),
          children: [
            Row(children: [
              Expanded(child: Image.asset('assets/logo-echoguinee.png', height: 52, alignment: Alignment.centerLeft)),
              IconButton(tooltip: 'Réglages', onPressed: () => context.push('/reglages'), icon: const Icon(Icons.settings_outlined, color: navy)),
            ]),
            const SizedBox(height: 6),
            const Text('Nos langues. Nos voix. Notre avenir.', style: TextStyle(color: orange, fontWeight: FontWeight.w700)),
            const SizedBox(height: 26),
            Row(children: [
              const SayButton(k: 'welcome', french: welcomeGuideFr, size: 60),
              const SizedBox(width: 14),
              Expanded(child: Text('Choisis ta langue', style: Theme.of(context).textTheme.headlineSmall)),
            ]),
            const SizedBox(height: 18),
            if (loading && languages.isEmpty) const Center(child: Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator())),
            if (error != null) ...[
              Notice(error!, error: true),
              const SizedBox(height: 10),
              OutlinedButton(onPressed: _load, child: const Text('Réessayer')),
            ],
            for (final l in open)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: _LangTile(
                  name: l['native_name'] as String,
                  sub: l['name_fr'] as String,
                  selected: selected == l['iso_code'],
                  onTap: () => setState(() => selected = l['iso_code'] as String),
                ),
              ),
            if (soon.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text('Bientôt : ${soon.map((l) => l['name_fr']).join(', ')}', style: const TextStyle(color: muted)),
            ],
            const SizedBox(height: 22),
            FilledButton(
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(62), textStyle: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
              onPressed: selected == null
                  ? null
                  : () async {
                      final l = open.firstWhere((x) => x['iso_code'] == selected);
                      await ref.read(sessionProvider.notifier).setLanguage(l['iso_code'] as String, l['native_name'] as String);
                      if (context.mounted) context.go('/accueil');
                    },
              child: const Text('Continuer'),
            ),
          ],
        ),
      ),
    );
  }
}

class _LangTile extends StatelessWidget {
  const _LangTile({required this.name, required this.sub, required this.selected, required this.onTap});
  final String name, sub;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
        selected: selected,
        button: true,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(14),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
            decoration: BoxDecoration(
              color: selected ? navy : Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: selected ? navy : line, width: 1.5),
            ),
            child: Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(name, style: TextStyle(fontSize: 21, fontWeight: FontWeight.w800, color: selected ? Colors.white : navy)),
                  Text(sub, style: TextStyle(color: selected ? Colors.white70 : muted)),
                ]),
              ),
              Icon(selected ? Icons.check_circle_rounded : Icons.radio_button_off, color: selected ? orange : muted, size: 32),
            ]),
          ),
        ),
      );
}
