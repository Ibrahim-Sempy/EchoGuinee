// Quiz, deux types de questions :
//  - Écoute : une vraie voix validée dans ma langue (consentement « éducation » accepté), retrouver son sens ;
//  - Nos langues : questions de culture sur les langues de Guinée, toujours disponibles.
// Le quiz ne rapporte pas de points : ce n'est pas une donnée du corpus.
import 'dart:io';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../data/api.dart';
import '../data/session.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';

class QuizScreen extends ConsumerStatefulWidget {
  const QuizScreen({super.key});

  @override
  ConsumerState<QuizScreen> createState() => _QuizScreenState();
}

class _QuizScreenState extends ConsumerState<QuizScreen> {
  String kind = 'auto'; // auto | voice | culture
  Map<String, dynamic>? q;
  Map<String, dynamic>? result;
  String? choice;
  String? error;
  int ok = 0, total = 0;
  int voicePool = 0;
  final seen = <String>[];
  bool playing = false, loadingAudio = false, loading = false;
  final player = AudioPlayer();
  File? audioFile;

  @override
  void initState() {
    super.initState();
    player.onPlayerComplete.listen((_) {
      if (mounted) setState(() => playing = false);
    });
    _next();
  }

  @override
  void dispose() {
    player.dispose();
    _dropAudio();
    super.dispose();
  }

  void _dropAudio() {
    try {
      audioFile?.deleteSync();
    } on FileSystemException {
      // déjà supprimé
    }
    audioFile = null;
  }

  Future<void> _next() async {
    await player.stop();
    _dropAudio();
    setState(() {
      result = null;
      choice = null;
      error = null;
      playing = false;
      loading = true;
    });
    final lang = ref.read(sessionProvider).lang;
    if (lang == null) return setState(() => error = 'Choisis d’abord ta langue.');
    try {
      await ref.read(sessionProvider.notifier).ensureDevice();
      final r = await ref.read(sessionProvider).api().get('/quiz/next?lang=$lang&kind=$kind&seen=${Uri.encodeComponent(seen.join(','))}');
      final m = (r as Map).cast<String, dynamic>();
      if (m['type'] == 'culture' && m['question_id'] != null) {
        seen.add(m['question_id'] as String);
        if (seen.length > 30) seen.removeAt(0);
      }
      if (mounted) {
        setState(() {
          q = m;
          voicePool = (m['voice_pool_size'] as int?) ?? 0;
        });
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => error = e.status == 0 ? 'Connexion nécessaire pour le quiz. ${e.message}' : e.message);
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  void _setKind(String k) {
    if (k == kind) return;
    setState(() => kind = k);
    _next();
  }

  Future<void> _play() async {
    final url = q?['audio_url'] as String?;
    if (url == null) return;
    if (playing) {
      await player.stop();
      return setState(() => playing = false);
    }
    try {
      if (audioFile == null) {
        setState(() => loadingAudio = true);
        final r = await ref.read(sessionProvider).api().bytes(url);
        final f = File(p.join((await getTemporaryDirectory()).path, 'eg_quiz_${q!['question_id']}.wav'));
        await f.writeAsBytes(r.bytes);
        audioFile = f;
      }
      await player.play(DeviceFileSource(audioFile!.path));
      if (mounted) setState(() => playing = true);
    } on ApiException catch (e) {
      if (mounted) setState(() => error = e.message);
    } catch (e) {
      if (mounted) setState(() => error = 'Lecture impossible sur cet appareil : $e');
    } finally {
      if (mounted) setState(() => loadingAudio = false);
    }
  }

  Future<void> _answer(String opt) async {
    if (result != null) return;
    setState(() => choice = opt);
    try {
      final r = await ref.read(sessionProvider).api().send('POST', '/quiz/answer', {'question_id': q!['question_id'], 'choice': opt});
      final m = (r as Map).cast<String, dynamic>();
      setState(() {
        result = m;
        total++;
        if (m['correct'] == true) ok++;
      });
    } on ApiException catch (e) {
      setState(() {
        choice = null;
        error = e.message;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final available = q?['available'] == true;
    return Scaffold(
      appBar: AppBar(title: const Text('Quiz')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          _kindSelector(),
          sectionGap,
          if (error != null) ...[Notice(error!, error: true), const SizedBox(height: 10)],
          if (q == null && error == null) const Center(child: Padding(padding: EdgeInsets.all(30), child: CircularProgressIndicator())),
          if (q == null && error != null) OutlinedButton(onPressed: _next, child: const Text('Réessayer')),
          if (available) ..._question(),
          if (q != null && !available && !loading) ..._empty(),
        ],
      ),
    );
  }

  Widget _kindSelector() => Wrap(spacing: 8, runSpacing: 8, children: [
        for (final (k, l, icon) in [
          ('auto', 'Tout', Icons.shuffle),
          if (voicePool > 0) ('voice', 'Écoute', Icons.headphones),
          ('culture', 'Nos langues', Icons.public),
        ])
          ChoiceChip(
            avatar: Icon(icon, size: 18, color: kind == k ? Colors.white : navy),
            label: Text(l),
            selected: kind == k,
            showCheckmark: false,
            onSelected: loading ? null : (_) => _setKind(k),
            labelStyle: TextStyle(color: kind == k ? Colors.white : navy, fontWeight: FontWeight.w700),
          ),
      ]);

  // Jamais d'écran vide : aucune question disponible (serveur ancien, ou pas encore de voix validée).
  List<Widget> _empty() => [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Icon(Icons.hourglass_empty_rounded, color: orange, size: 32),
              const SizedBox(height: 8),
              Text(
                kind == 'voice' ? 'Pas encore de voix validée dans ta langue.' : 'Aucune question reçue du serveur.',
                style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: navy),
              ),
              const SizedBox(height: 6),
              Text(
                kind == 'voice'
                    ? 'Les questions « Écoute » arrivent dès que des enregistrements sont relus et validés. En attendant, essaie « Nos langues ».'
                    : 'Le serveur ne propose pas encore de questions « Nos langues » (il doit être mis à jour et redémarré). Réessaie dans un instant.',
                style: const TextStyle(color: muted),
              ),
            ]),
          ),
        ),
        sectionGap,
        if (kind != 'culture') FilledButton.icon(onPressed: () => _setKind('culture'), icon: const Icon(Icons.public), label: const Text('Questions « Nos langues »')),
        const SizedBox(height: 8),
        OutlinedButton(onPressed: loading ? null : _next, child: const Text('Réessayer')),
      ];

  List<Widget> _question() {
    final culture = q!['type'] == 'culture';
    final options = (q!['options'] as List).cast<String>();
    final pool = q!['pool_size'] as int;
    return [
      Row(children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(20), border: Border.all(color: line)),
          child: Text(culture ? 'Nos langues' : 'Écoute · $pool voix validée${pool > 1 ? 's' : ''}',
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
        ),
        const Spacer(),
        Text('Score : $ok / $total', style: const TextStyle(fontWeight: FontWeight.w800, color: navy)),
      ]),
      sectionGap,
      Card(
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: culture
              ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Text('Question de culture', style: TextStyle(color: muted, fontSize: 13, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 6),
                  Text('${q!['question']}', style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: navy)),
                ])
              : Column(children: [
                  const Text('Écoute cette voix. Que veut dire cette personne ?', textAlign: TextAlign.center, style: TextStyle(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 14),
                  Semantics(
                    button: true,
                    label: 'Écouter la voix',
                    child: InkWell(
                      customBorder: const CircleBorder(),
                      onTap: loadingAudio ? null : _play,
                      child: Container(
                        width: 92,
                        height: 92,
                        decoration: const BoxDecoration(color: orange, shape: BoxShape.circle),
                        child: loadingAudio
                            ? const Padding(padding: EdgeInsets.all(30), child: CircularProgressIndicator(color: Colors.white, strokeWidth: 3))
                            : Icon(playing ? Icons.volume_up_rounded : Icons.play_arrow_rounded, color: Colors.white, size: 44),
                      ),
                    ),
                  ),
                ]),
        ),
      ),
      sectionGap,
      for (final (i, o) in options.indexed) ...[_option(o, i), const SizedBox(height: 8)],
      if (result != null) ...[
        Notice(
          [
            result!['correct'] == true ? 'Bravo !' : 'Pas tout à fait. Réponse : ${result!['answer']}.',
            if (result!['transcription'] != null) 'Dans la langue : ${result!['transcription']}',
            if (result!['explanation'] != null) '${result!['explanation']}',
          ].join(' '),
          success: result!['correct'] == true,
        ),
        const SizedBox(height: 12),
        FilledButton(onPressed: loading ? null : _next, child: const Text('Question suivante')),
        if (!culture) ...[
          const SizedBox(height: 10),
          OutlinedButton.icon(
            onPressed: () => context.push('/enregistrer?mode=guided'),
            icon: const Icon(Icons.mic_rounded),
            label: const Text('Le dire à ma façon'),
          ),
        ],
      ],
      const SizedBox(height: 12),
      Text(
        culture
            ? 'Questions « Nos langues » rédigées par l’équipe EchoGuinée. Le quiz ne rapporte pas de points.'
            : 'Vraie voix relue et validée. Le quiz ne rapporte pas de points : seules les contributions validées en rapportent.',
        textAlign: TextAlign.center,
        style: const TextStyle(color: muted, fontSize: 13),
      ),
    ];
  }

  Widget _option(String o, int i) {
    final good = result != null && o == result!['answer'];
    final bad = result != null && o == choice && result!['correct'] != true;
    final color = good ? green : bad ? red : line;
    return Semantics(
      selected: choice == o,
      button: true,
      child: InkWell(
        key: ValueKey('quiz-option-$i'),
        borderRadius: BorderRadius.circular(14),
        onTap: result == null ? () => _answer(o) : null,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          decoration: BoxDecoration(
            color: good ? green.withValues(alpha: .08) : bad ? red.withValues(alpha: .08) : Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: color, width: good || bad ? 2 : 1),
          ),
          child: Row(children: [
            Expanded(child: Text(o, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: navy))),
            if (good) const Icon(Icons.check_circle, color: green),
            if (bad) const Icon(Icons.cancel, color: red),
          ]),
        ),
      ),
    );
  }
}
