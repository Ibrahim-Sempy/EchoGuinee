// Quiz, deux types de questions :
//  - Écoute : une vraie voix validée dans ma langue (consentement « éducation » accepté), retrouver son sens ;
//  - Nos langues : questions de culture sur les langues de Guinée, toujours disponibles.
// Bonne réponse : « Waouh ! » + pièces (plafonnées par jour côté serveur) ; ratée : on en rit gentiment.
// Les pièces ne donnent pas d'XP : le classement reste fondé sur les voix validées.
// Hors connexion : questions « Nos langues » gardées sur le téléphone, réponses envoyées au retour du réseau.
import 'dart:io';
import 'dart:math';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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
  int? wallet;
  int streak = 0;
  bool offline = false;
  final seen = <String>[];
  final rnd = Random();
  final scroll = ScrollController();
  bool fx = false;
  int fxId = 0;
  bool playing = false, loadingAudio = false, loading = false;
  final player = AudioPlayer();
  File? audioFile;

  @override
  void initState() {
    super.initState();
    // Le score est gardé sur le téléphone : il ne repart pas de zéro à chaque ouverture du quiz.
    final prefs = ref.read(prefsProvider);
    ok = prefs.getInt('quiz_ok') ?? 0;
    total = prefs.getInt('quiz_total') ?? 0;
    player.onPlayerComplete.listen((_) {
      if (mounted) setState(() => playing = false);
    });
    _next();
  }

  @override
  void dispose() {
    player.dispose();
    scroll.dispose();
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
      fx = false;
      playing = false;
      loading = true;
    });
    final lang = ref.read(sessionProvider).lang;
    if (lang == null) {
      return setState(() => error = 'Choisis d’abord ta langue.');
    }
    final n = ref.read(sessionProvider.notifier);
    try {
      await n.ensureDevice();
      final r = await ref
          .read(sessionProvider)
          .api()
          .get(
            '/quiz/next?lang=$lang&kind=$kind&seen=${Uri.encodeComponent(seen.join(','))}',
          );
      final m = (r as Map).cast<String, dynamic>();
      offline = false;
      _syncWallet();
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
      if (e.status != 0) {
        if (mounted) setState(() => error = e.message);
      } else {
        final local = _localQuestion();
        if (mounted) {
          setState(() {
            offline = true;
            if (local == null) {
              error =
                  'Hors connexion. Ouvre le quiz une fois avec du réseau pour garder les questions sur ton téléphone.';
            } else {
              q = local;
            }
          });
        }
      }
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  /// Envoie les réponses jouées hors connexion, puis met à jour le porte-monnaie.
  Future<void> _syncWallet() async {
    final n = ref.read(sessionProvider.notifier);
    final got = await n.flushQuiz();
    n.prefetchQuiz();
    try {
      final r = (await ref.read(sessionProvider).api().get('/quiz/me') as Map)
          .cast<String, dynamic>();
      if (mounted) setState(() => wallet = r['wallet'] as int?);
      if (got > 0 && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Réponses hors connexion envoyées : +$got pièces !'),
          ),
        );
      }
    } on ApiException {
      // serveur plus ancien ou réseau coupé
    }
  }

  Map<String, dynamic>? _pack() =>
      ref.read(sessionProvider.notifier).cachedObj('quiz.pack');

  /// Question « Nos langues » tirée des questions gardées sur le téléphone.
  Map<String, dynamic>? _localQuestion() {
    final qs = ((_pack()?['questions'] as List?) ?? const []).cast<Map>();
    if (qs.isEmpty) return null;
    var pool = qs.where((x) => !seen.contains(x['question_id'])).toList();
    if (pool.isEmpty) {
      seen.clear();
      pool = qs;
    }
    final item = pool[rnd.nextInt(pool.length)].cast<String, dynamic>();
    seen.add(item['question_id'] as String);
    final options = [
      item['answer'] as String,
      ...(item['distractors'] as List).cast<String>(),
    ]..shuffle(rnd);
    return {
      'available': true,
      'type': 'culture',
      'pool_size': qs.length,
      'voice_pool_size': 0,
      'local': true,
      'question_id': item['question_id'],
      'question': item['question'],
      'options': options,
    };
  }

  Map<String, dynamic>? _localCheck(String qid, String opt) {
    final item = ((_pack()?['questions'] as List?) ?? const [])
        .cast<Map>()
        .where((x) => x['question_id'] == qid)
        .firstOrNull;
    if (item == null) return null;
    final ok = opt == item['answer'];
    final per = (_pack()?['coins_per_answer'] as int?) ?? 2;
    return {
      'correct': ok,
      'answer': item['answer'],
      'explanation': item['explanation'],
      'coins': 0,
      'pending_coins': ok ? per : 0,
    };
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
        final f = File(
          p.join(
            (await getTemporaryDirectory()).path,
            'eg_quiz_${q!['question_id']}.wav',
          ),
        );
        await f.writeAsBytes(r.bytes);
        audioFile = f;
      }
      await player.play(DeviceFileSource(audioFile!.path));
      if (mounted) setState(() => playing = true);
    } on ApiException catch (e) {
      if (mounted) setState(() => error = e.message);
    } catch (e) {
      if (mounted) {
        setState(() => error = 'Lecture impossible sur cet appareil : $e');
      }
    } finally {
      if (mounted) setState(() => loadingAudio = false);
    }
  }

  Future<void> _answer(String opt) async {
    if (result != null) return;
    setState(() => choice = opt);
    final qid = q!['question_id'] as String;
    Map<String, dynamic>? m;
    if (q!['local'] != true) {
      try {
        m =
            (await ref.read(sessionProvider).api().send(
                      'POST',
                      '/quiz/answer',
                      {'question_id': qid, 'choice': opt},
                    )
                    as Map)
                .cast<String, dynamic>();
      } on ApiException catch (e) {
        if (e.status != 0) {
          return setState(() {
            choice = null;
            error = e.message;
          });
        }
      }
    }
    if (m == null) {
      // Hors connexion : correction sur le téléphone, réponse gardée pour gagner les pièces plus tard.
      m = _localCheck(qid, opt);
      if (m == null) {
        return setState(() {
          choice = null;
          error =
              'Connexion perdue : impossible de corriger cette question d’écoute.';
        });
      }
      await ref.read(sessionProvider.notifier).queueQuiz(qid, opt);
      offline = true;
    }
    final win = m['correct'] == true;
    win ? HapticFeedback.mediumImpact() : HapticFeedback.heavyImpact();
    setState(() {
      result = m;
      total++;
      if (win) ok++;
      streak = (m!['streak'] as int?) ?? (win ? streak + 1 : 0);
      if (m['wallet'] != null) wallet = m['wallet'] as int;
      fx = true;
    });
    final prefs = ref.read(prefsProvider);
    await prefs.setInt('quiz_ok', ok);
    await prefs.setInt('quiz_total', total);
    final id = ++fxId;
    Future<void>.delayed(const Duration(milliseconds: 2200), () {
      if (mounted && id == fxId) setState(() => fx = false);
    });
    // Le détail (bonne réponse, explication) est juste en dessous : on y descend.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (scroll.hasClients) {
        scroll.animateTo(
          scroll.position.maxScrollExtent,
          duration: const Duration(milliseconds: 400),
          curve: Curves.easeOut,
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final available = q?['available'] == true;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Quiz'),
        // Score, pièces et série toujours visibles, même quand la page défile.
        actions: [
          if (streak >= 2) ...[
            Text(
              '🔥 $streak',
              key: const ValueKey('quiz-streak'),
              style: const TextStyle(
                fontWeight: FontWeight.w800,
                color: orange,
              ),
            ),
            const SizedBox(width: 10),
          ],
          if (wallet != null) ...[
            const Icon(
              Icons.monetization_on_rounded,
              color: Color(0xFFF2B705),
              size: 20,
            ),
            Text(
              ' $wallet',
              key: const ValueKey('quiz-wallet'),
              style: const TextStyle(fontWeight: FontWeight.w800, color: navy),
            ),
            const SizedBox(width: 10),
          ],
          Text(
            'Score : $ok / $total',
            style: const TextStyle(fontWeight: FontWeight.w800, color: navy),
          ),
          const SizedBox(width: 16),
        ],
      ),
      body: Stack(
        children: [
          ListView(
            controller: scroll,
            padding: const EdgeInsets.all(20),
            children: [
              _kindSelector(),
              sectionGap,
              if (error != null) ...[
                Notice(error!, error: true),
                const SizedBox(height: 10),
              ],
              if (q == null && error == null)
                const Center(
                  child: Padding(
                    padding: EdgeInsets.all(30),
                    child: CircularProgressIndicator(),
                  ),
                ),
              if (q == null && error != null)
                OutlinedButton(
                  onPressed: _next,
                  child: const Text('Réessayer'),
                ),
              if (available) ..._question(),
              if (q != null && !available && !loading) ..._empty(),
            ],
          ),
          // Le « Waouh ! » (ou le rire) s'affiche par-dessus l'écran ~2 s, sans bloquer les boutons.
          if (fx && result != null)
            Positioned.fill(
              child: IgnorePointer(
                child: TweenAnimationBuilder<double>(
                  tween: Tween(begin: 0, end: 1),
                  duration: const Duration(milliseconds: 200),
                  builder: (_, t, child) => Opacity(opacity: t, child: child),
                  child: Container(
                    color: Colors.black.withValues(alpha: .35),
                    alignment: Alignment.center,
                    padding: const EdgeInsets.all(28),
                    child: _Celebration(
                      key: const ValueKey('quiz-fx'),
                      result: result!,
                      streak: streak,
                      seed: total,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _kindSelector() => Wrap(
    spacing: 8,
    runSpacing: 8,
    children: [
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
          labelStyle: TextStyle(
            color: kind == k ? Colors.white : navy,
            fontWeight: FontWeight.w700,
          ),
        ),
    ],
  );

  // Jamais d'écran vide : aucune question disponible (serveur ancien, ou pas encore de voix validée).
  List<Widget> _empty() => [
    Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Icon(Icons.hourglass_empty_rounded, color: orange, size: 32),
            const SizedBox(height: 8),
            Text(
              kind == 'voice'
                  ? 'Pas encore de voix validée dans ta langue.'
                  : 'Aucune question reçue du serveur.',
              style: const TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w800,
                color: navy,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              kind == 'voice'
                  ? 'Les questions « Écoute » arrivent dès que des enregistrements sont relus et validés. En attendant, essaie « Nos langues ».'
                  : 'Le serveur ne propose pas encore de questions « Nos langues » (il doit être mis à jour et redémarré). Réessaie dans un instant.',
              style: const TextStyle(color: muted),
            ),
          ],
        ),
      ),
    ),
    sectionGap,
    if (kind != 'culture')
      FilledButton.icon(
        onPressed: () => _setKind('culture'),
        icon: const Icon(Icons.public),
        label: const Text('Questions « Nos langues »'),
      ),
    const SizedBox(height: 8),
    OutlinedButton(
      onPressed: loading ? null : _next,
      child: const Text('Réessayer'),
    ),
  ];

  List<Widget> _question() {
    final culture = q!['type'] == 'culture';
    final options = (q!['options'] as List).cast<String>();
    final pool = q!['pool_size'] as int;
    return [
      Row(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: line),
            ),
            child: Text(
              culture
                  ? 'Nos langues'
                  : 'Écoute · $pool voix validée${pool > 1 ? 's' : ''}',
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
      if (offline) ...[
        const SizedBox(height: 8),
        const Notice(
          'Hors connexion : questions gardées sur ton téléphone. Tes pièces arrivent au retour du réseau.',
        ),
      ],
      sectionGap,
      Card(
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: culture
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Question de culture',
                      style: TextStyle(
                        color: muted,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '${q!['question']}',
                      style: const TextStyle(
                        fontSize: 19,
                        fontWeight: FontWeight.w800,
                        color: navy,
                      ),
                    ),
                  ],
                )
              : Column(
                  children: [
                    const Text(
                      'Écoute cette voix. Que veut dire cette personne ?',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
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
                          decoration: const BoxDecoration(
                            color: orange,
                            shape: BoxShape.circle,
                          ),
                          child: loadingAudio
                              ? const Padding(
                                  padding: EdgeInsets.all(30),
                                  child: CircularProgressIndicator(
                                    color: Colors.white,
                                    strokeWidth: 3,
                                  ),
                                )
                              : Icon(
                                  playing
                                      ? Icons.volume_up_rounded
                                      : Icons.play_arrow_rounded,
                                  color: Colors.white,
                                  size: 44,
                                ),
                        ),
                      ),
                    ),
                  ],
                ),
        ),
      ),
      sectionGap,
      for (final (i, o) in options.indexed) ...[
        _option(o, i),
        const SizedBox(height: 8),
      ],
      if (result != null) ...[
        _Celebration(
          key: ValueKey(
            'quiz-${result!['correct'] == true ? 'win' : 'miss'}-$total',
          ),
          result: result!,
          streak: streak,
          seed: total,
        ),
        const SizedBox(height: 10),
        Notice(
          [
            result!['correct'] == true
                ? 'Bonne réponse : ${_dot(result!['answer'])}'
                : 'La bonne réponse était : ${_dot(result!['answer'])}',
            if (result!['transcription'] != null)
              'Dans la langue : ${result!['transcription']}',
            if (result!['explanation'] != null) '${result!['explanation']}',
          ].join(' '),
          success: result!['correct'] == true,
        ),
        const SizedBox(height: 12),
        FilledButton(
          onPressed: loading ? null : _next,
          child: const Text('Question suivante'),
        ),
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
            ? 'Questions « Nos langues » rédigées par l’équipe EchoGuinée. Les pièces du quiz sont plafonnées par jour et ne comptent pas dans le classement.'
            : 'Vraie voix relue et validée. Les pièces du quiz ne comptent pas dans le classement : seules les voix validées rapportent des XP.',
        textAlign: TextAlign.center,
        style: const TextStyle(color: muted, fontSize: 13),
      ),
    ];
  }

  Widget _option(String o, int i) {
    final good = result != null && o == result!['answer'];
    final bad = result != null && o == choice && result!['correct'] != true;
    final color = good
        ? green
        : bad
        ? red
        : line;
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
            color: good
                ? green.withValues(alpha: .08)
                : bad
                ? red.withValues(alpha: .08)
                : Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: color, width: good || bad ? 2 : 1),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  o,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: navy,
                  ),
                ),
              ),
              if (good) const Icon(Icons.check_circle, color: green),
              if (bad) const Icon(Icons.cancel, color: red),
            ],
          ),
        ),
      ),
    );
  }
}

/// « Waouh ! » + pièces qui sautent, ou rire gentil qui secoue l'écran.
class _Celebration extends StatelessWidget {
  const _Celebration({
    super.key,
    required this.result,
    required this.streak,
    required this.seed,
  });
  final Map<String, dynamic> result;
  final int streak, seed;

  static const wins = [
    'Waouh !',
    'Bravo, champion !',
    'Incroyable !',
    'Tu gères !',
    'Excellent !',
    'Trop fort !',
  ];
  static const misses = [
    'Hihi, raté !',
    'Ha ha ! Même le griot se trompe parfois.',
    'Oups ! Presque…',
    'Raté ! On rigole, mais tu vas l’avoir.',
    'Ha ha, pas cette fois !',
  ];

  @override
  Widget build(BuildContext context) {
    final win = result['correct'] == true;
    final coins = (result['coins'] as int?) ?? 0;
    final pending = (result['pending_coins'] as int?) ?? 0;
    final bonus = (result['bonus'] as int?) ?? 0;
    final title = win ? wins[seed % wins.length] : misses[seed % misses.length];
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 900),
      curve: Curves.linear,
      builder: (context, t, child) {
        // Victoire : rebond ; défaite : secousse qui s'amortit.
        final scale = win ? 0.6 + 0.4 * Curves.elasticOut.transform(t) : 1.0;
        final shake = win ? 0.0 : sin(t * pi * 8) * 10 * (1 - t);
        return Transform.translate(
          offset: Offset(shake, 0),
          child: Transform.scale(scale: scale, child: child),
        );
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
        decoration: BoxDecoration(
          color: win ? navy : Colors.white,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: win ? navy : orange, width: 2),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(win ? '🤩' : '😂', style: const TextStyle(fontSize: 52)),
            const SizedBox(height: 4),
            Text(
              title,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 26,
                fontWeight: FontWeight.w900,
                color: win ? Colors.white : navy,
              ),
            ),
            const SizedBox(height: 8),
            if (win && coins > 0)
              _Coins(
                count: coins,
                label: bonus > 0
                    ? '+$coins pièces (dont +$bonus bonus de série 🔥)'
                    : '+$coins pièces',
              ),
            if (win && pending > 0)
              _Coins(
                count: pending,
                label: '+$pending pièces dès le retour du réseau',
              ),
            if (win && coins == 0 && pending == 0)
              Text(
                '${result['no_coins_reason'] ?? 'Bravo !'}',
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white70),
              ),
            if (win && streak >= 2)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  'Série de $streak bonnes réponses 🔥',
                  style: const TextStyle(
                    color: Color(0xFFFFB35C),
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            if (!win)
              const Text(
                'Pas grave : retente ta chance !',
                style: TextStyle(color: muted),
              ),
          ],
        ),
      ),
    );
  }
}

class _Coins extends StatelessWidget {
  const _Coins({required this.count, required this.label});
  final int count;
  final String label;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      SizedBox(
        height: 40,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            for (var i = 0; i < count.clamp(1, 6); i++)
              TweenAnimationBuilder<double>(
                tween: Tween(begin: 0, end: 1),
                duration: Duration(milliseconds: 500 + 120 * i),
                curve: Curves.easeOutBack,
                builder: (_, t, child) => Transform.translate(
                  offset: Offset(0, 24 * (1 - t)),
                  child: Opacity(opacity: t.clamp(0, 1), child: child),
                ),
                child: const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 2),
                  child: Icon(
                    Icons.monetization_on_rounded,
                    color: Color(0xFFF2B705),
                    size: 32,
                  ),
                ),
              ),
          ],
        ),
      ),
      Text(
        label,
        key: const ValueKey('quiz-coins'),
        textAlign: TextAlign.center,
        style: const TextStyle(
          color: Colors.white,
          fontWeight: FontWeight.w800,
          fontSize: 16,
        ),
      ),
    ],
  );
}


/// Ajoute un point final seulement si la réponse n'a pas déjà sa ponctuation.
String _dot(Object? s) {
  final t = '$s'.trim();
  return RegExp(r'[.!?…]$').hasMatch(t) ? t : '$t.';
}
