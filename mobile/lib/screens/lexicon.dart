// Lexique : chercher un mot en français ou dans sa langue, parmi les paires validées par un humain.
// Hors connexion : dernière version gardée sur le téléphone. Rien n'est traduit automatiquement :
// un mot absent mène à « Proposer ma traduction » (contribution texte, relue ensuite par l'équipe).
import 'dart:io';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../data/api.dart';
import '../data/lexicon.dart';
import '../data/session.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';

class LexiconScreen extends ConsumerStatefulWidget {
  const LexiconScreen({super.key});

  @override
  ConsumerState<LexiconScreen> createState() => _LexiconScreenState();
}

class _LexiconScreenState extends ConsumerState<LexiconScreen> {
  final query = TextEditingController();
  final player = AudioPlayer();
  List<Map<String, dynamic>> entries = const [];
  bool loading = true, offline = false;
  String? error, playingCode;

  @override
  void initState() {
    super.initState();
    _load();
    player.onPlayerComplete.listen((_) {
      if (mounted) setState(() => playingCode = null);
    });
  }

  @override
  void dispose() {
    query.dispose();
    player.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final s = ref.read(sessionProvider);
    final n = ref.read(sessionProvider.notifier);
    try {
      await n.ensureDevice();
      final (r, off) = await n.getOrCached('/lexicon?lang=${s.lang}', 'lexicon.${s.lang}');
      if (!mounted) return;
      setState(() {
        entries = [for (final e in (r?['entries'] as List?) ?? const []) (e as Map).cast<String, dynamic>()];
        offline = off;
        loading = false;
      });
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          error = e.message;
          loading = false;
        });
      }
    }
  }

  Future<void> _play(String code) async {
    if (playingCode == code) {
      await player.stop();
      return setState(() => playingCode = null);
    }
    try {
      final f = File(p.join((await getTemporaryDirectory()).path, 'eg_lex_$code.wav'));
      if (!f.existsSync()) await f.writeAsBytes((await ref.read(sessionProvider).api().bytes('/quiz/audio/$code')).bytes);
      await player.play(DeviceFileSource(f.path));
      if (mounted) setState(() => playingCode = code);
    } on ApiException catch (e) {
      if (mounted) setState(() => error = e.status == 0 ? 'Écoute possible seulement avec Internet.' : e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(sessionProvider);
    final found = searchLexicon(entries, query.text);
    return Scaffold(
      appBar: AppBar(title: Text('Lexique · ${s.langName ?? s.lang ?? ''}')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        TextField(
          key: const ValueKey('lexicon-search'),
          controller: query,
          onChanged: (_) => setState(() {}),
          decoration: const InputDecoration(
            prefixIcon: Icon(Icons.search_rounded),
            hintText: 'Un mot en français ou dans ta langue',
          ),
        ),
        const SizedBox(height: 8),
        const Text('Seulement des mots dits et vérifiés par des personnes. Aucune traduction automatique.',
            style: TextStyle(color: muted, fontSize: 13)),
        if (offline) ...[
          const SizedBox(height: 8),
          const Row(children: [
            Icon(Icons.cloud_off_rounded, color: muted, size: 18),
            SizedBox(width: 6),
            Expanded(child: Text('Hors connexion : dernière version gardée sur le téléphone.', style: TextStyle(color: muted))),
          ]),
        ],
        if (error != null) ...[const SizedBox(height: 8), Notice(error!)],
        const SizedBox(height: 12),
        if (loading)
          const Center(child: Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator()))
        else if (found.isEmpty)
          _empty(context)
        else
          for (final e in found) _entry(e),
      ]),
    );
  }

  Widget _empty(BuildContext context) => Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(entries.isEmpty ? 'Le lexique de cette langue est encore vide.' : 'Pas encore dans le lexique.',
                style: const TextStyle(fontWeight: FontWeight.w800, color: navy)),
            const SizedBox(height: 4),
            const Text('Il se remplit avec les voix validées. Tu peux proposer ta traduction : elle sera relue.',
                style: TextStyle(color: muted)),
            const SizedBox(height: 10),
            FilledButton.icon(
              onPressed: () => context.push('/textes?kind=translation'
                  '${query.text.trim().isEmpty ? '' : '&source=${Uri.encodeQueryComponent(query.text.trim())}'}'),
              icon: const Icon(Icons.edit_outlined),
              label: const Text('Proposer ma traduction'),
            ),
          ]),
        ),
      );

  Widget _entry(Map<String, dynamic> e) {
    final audio = [for (final c in (e['audio'] as List?) ?? const []) '$c'];
    final voices = (e['voices'] as num?)?.toInt() ?? 0;
    return Card(
      child: ListTile(
        title: Text('${e['local']}', style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: navy)),
        subtitle: Text('${e['fr']}  ·  $voices voix vérifiée${voices > 1 ? 's' : ''}'),
        trailing: audio.isEmpty
            ? null
            : IconButton(
                tooltip: 'Écouter',
                iconSize: 34,
                color: orange,
                onPressed: () => _play(audio.first),
                icon: Icon(playingCode == audio.first ? Icons.stop_circle_rounded : Icons.play_circle_fill_rounded),
              ),
      ),
    );
  }
}
