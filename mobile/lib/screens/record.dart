// Écran central : écouter la consigne, enregistrer une phrase (2 à 20 s), vérifier, envoyer.
// L'enregistrement est écrit dans la base locale dès l'arrêt du micro : il survit à une coupure.
// Sans voix détectée (silence, bruit seul), rien n'est gardé : on efface et on fait recommencer.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:audioplayers/audioplayers.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../data/api.dart';
import '../data/captions.dart';
import '../data/coverage.dart';
import '../data/db.dart';
import '../data/guide.dart';
import '../data/images.dart';
import '../data/recorder.dart';
import '../data/session.dart';
import '../data/sync.dart';
import '../data/wav.dart';
import '../ui/say.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';

enum Phase { idle, recording, processing, review, saved }

const recordGuideFr = 'Écoute d’abord la phrase avec le bouton haut-parleur orange. '
    'Puis appuie sur le gros micro, dis-la dans ta langue, avec tes mots, et appuie encore pour arrêter. '
    'Ensuite, réécoute-toi et appuie sur Envoyer.';
const freeGuideFr = 'Dis une phrase de ton choix dans ta langue. Une seule phrase, sans nom ni information personnelle.';

class RecordScreen extends ConsumerStatefulWidget {
  const RecordScreen({super.key, this.mode = 'guided', this.promptId, this.replaces});
  final String mode; // guided | free | game | image
  final int? promptId; // consigne précise (mission de jeu, image choisie)
  final String? replaces; // « Refaire » depuis l'onglet Moi : identifiant de la voix à remplacer

  @override
  ConsumerState<RecordScreen> createState() => _RecordScreenState();
}

class _RecordScreenState extends ConsumerState<RecordScreen> {
  Phase phase = Phase.idle;
  List<dynamic> prompts = const [];
  int idx = 0;
  VoiceRecorder? rec;
  StreamSubscription<double>? levelSub;
  Timer? ticker;
  DateTime? startedAt;
  double elapsed = 0;
  double lastLevel = 0;
  List<double> levels = List.filled(32, 0.08);
  String? draftId;
  String? wavPath;
  WavAnalysis? analysis;
  String? error;
  String? sendState; // sent | queued | failed
  final transcription = TextEditingController();
  final player = AudioPlayer();
  bool playing = false;
  int retries = 0; // essais sans voix d'affilée
  late String? replacing = widget.replaces; // seulement pour le premier envoi
  // Sous-titres en direct (français par défaut) : affichage seulement, jamais envoyés sans action.
  Captioner? captions;
  bool capOn = false, capSupported = true, capRunning = false;
  String capLang = defaultCaptionLang, capText = '', heard = '';
  String? capError;

  /// Tous les modes sauf « libre » s'appuient sur une consigne.
  bool get guided => widget.mode != 'free';
  String get kind => const {'guided': 'sentence', 'game': 'game', 'image': 'image'}[widget.mode] ?? 'sentence';
  List<dynamic> _filter(List<dynamic> list) =>
      widget.promptId == null ? list : list.where((x) => x['id'] == widget.promptId).toList();
  Map<String, dynamic>? get prompt =>
      guided && prompts.isNotEmpty ? (prompts[idx % prompts.length] as Map).cast<String, dynamic>() : null;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _checkPrerequisites());
    CaptionPrefs.load().then((v) {
      if (mounted) {
        setState(() {
          capOn = v.$1;
          capLang = v.$2;
        });
      }
    });
    player.onPlayerComplete.listen((_) {
      if (mounted) setState(() => playing = false);
    });
  }

  void _checkPrerequisites() {
    final s = ref.read(sessionProvider);
    final here = '/enregistrer?mode=${widget.mode}${widget.promptId != null ? '&prompt=${widget.promptId}' : ''}'
        '${widget.replaces != null ? '&replace=${widget.replaces}' : ''}';
    final consent = '/consentement?next=${Uri.encodeComponent(here)}';
    if (s.lang == null) return context.go('/');
    if (!s.hasProfile) return context.go('/profil?next=${Uri.encodeComponent(consent)}');
    if (s.consentId == null) return context.go(consent);
    final n = ref.read(sessionProvider.notifier);
    setState(() => prompts = _filter(n.cached('prompts.$kind')));
    if (guided) {
      n.prefetchCatalog().then((_) async {
        if (!mounted) return;
        setState(() => prompts = _filter(n.cached('prompts.$kind')));
        await _orderByCoverage();
        if (!mounted) return;
        // Les phrases dites à voix haute dans la langue, gardées pour le hors-ligne.
        ref.read(voiceGuideProvider).prefetch([for (final x in prompts.take(40)) 'prompt-${x['id']}']);
      });
    }
  }

  /// Phrases guidées : d'abord celles que je n'ai pas dites, puis les moins couvertes (voix distinctes).
  /// Hors connexion : dernière couverture connue + mes prises gardées sur le téléphone.
  Map<int, int> voices = const {};
  Future<void> _orderByCoverage() async {
    if (widget.promptId != null || kind != 'sentence') return;
    final s = ref.read(sessionProvider);
    final n = ref.read(sessionProvider.notifier);
    Map<String, dynamic>? r;
    try {
      (r, _) = await n.getOrCached('/prompts/coverage?lang=${s.lang}', 'coverage.${s.lang}');
    } on ApiException {
      r = null; // serveur en erreur : on garde l'ordre d'origine
    }
    final (v, mine) = readCoverage(r);
    final local = localPromptIds(await ref.read(dbProvider).watchAll().first, s.lang!);
    if (!mounted) return;
    setState(() {
      voices = v;
      prompts = prioritizeByVoices(prompts, (x) => (x as Map)['id'] as int, v, {...mine, ...local});
      idx = 0;
    });
  }

  @override
  void dispose() {
    ticker?.cancel();
    levelSub?.cancel();
    rec?.dispose();
    captions?.stop();
    player.dispose();
    transcription.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    await ref.read(voiceGuideProvider).stop(); // le micro ne doit pas enregistrer la consigne
    setState(() => error = null);
    final dir = Directory(p.join((await getApplicationDocumentsDirectory()).path, 'echoguinee_audio'));
    await dir.create(recursive: true);
    final id = const Uuid().v4();
    final path = p.join(dir.path, '$id.wav');
    final r = ref.read(recorderFactoryProvider)();
    String? err;
    try {
      err = await r.start(path);
    } catch (e) {
      err = 'Impossible de démarrer le micro : $e';
    }
    if (err != null) {
      await r.dispose();
      if (mounted) setState(() => error = err);
      return;
    }
    rec = r;
    draftId = id;
    startedAt = DateTime.now();
    levelSub = r.levels().listen((l) => lastLevel = l);
    ticker = Timer.periodic(const Duration(milliseconds: 100), (_) {
      final t = DateTime.now().difference(startedAt!).inMilliseconds / 1000;
      if (!mounted) return;
      setState(() {
        elapsed = t;
        levels = [...levels.skip(1), (lastLevel * 1.6).clamp(0.08, 1.0)];
      });
      if (t >= maxSeconds) _stop(); // arrêt automatique à 20 s
    });
    setState(() {
      phase = Phase.recording;
      elapsed = 0;
      capText = '';
      capError = null;
      heard = '';
    });
    if (capOn) {
      // Après le micro de l'enregistrement : la voix reste la priorité.
      final c = captions ??= ref.read(captionsFactoryProvider)();
      capRunning = await c.start(capLang, (t) {
        if (mounted) setState(() => capText = t);
      }, (m) {
        if (mounted) setState(() => capError = m);
      });
      if (!capRunning && mounted) {
        setState(() {
          capSupported = false;
          capError = 'Sous-titres indisponibles sur ce téléphone (l’enregistrement continue).';
        });
      }
    }
  }

  Future<void> _enableCaptions() async {
    final ok = await (captions ??= ref.read(captionsFactoryProvider)()).init();
    await CaptionPrefs.setEnabled(ok);
    if (!mounted) return;
    setState(() {
      capSupported = ok;
      capOn = ok;
      capError = ok ? null : 'Ce téléphone n’a pas de reconnaissance vocale disponible.';
    });
  }

  Future<void> _stop() async {
    final r = rec;
    if (r == null) return;
    rec = null;
    ticker?.cancel();
    await levelSub?.cancel();
    setState(() => phase = Phase.processing);
    try {
      final path = await r.stop();
      await r.dispose();
      final said = capRunning ? await captions!.stop() : '';
      capRunning = false;
      if (path == null) throw const FileSystemException('aucun fichier produit');
      final a = analyzeWav(await File(path).readAsBytes());
      if (!a.voiceOk && said.isNotEmpty) {
        // Des mots ont été reconnus mais l'enregistrement est muet : ce téléphone ne partage pas le micro.
        // On coupe les sous-titres pour protéger la collecte de voix.
        await CaptionPrefs.setEnabled(false);
        try {
          await File(path).delete();
        } on FileSystemException {
          // déjà supprimé
        }
        setState(() {
          capOn = false;
          error = 'Ton téléphone ne peut pas écrire et enregistrer en même temps : les sous-titres sont coupés pour garder ta voix. '
              'Rien n’a été gardé : appuie sur le micro et recommence.';
          levels = List.filled(32, 0.08);
          elapsed = 0;
          draftId = null;
          phase = Phase.idle;
        });
        return;
      }
      heard = said;
      if (!a.voiceOk || !a.durationOk || !a.formatOk) {
        // Rien n'est gardé : sans voix (ou trop court/long), on efface et on invite à recommencer.
        try {
          await File(path).delete();
        } on FileSystemException {
          // déjà supprimé
        }
        HapticFeedback.mediumImpact();
        setState(() {
          retries++;
          error = !a.voiceOk
              ? (retries > 1
                  ? 'Toujours pas de voix… Parle plus fort, près du téléphone, puis appuie sur le micro. (Rien n’a été enregistré.)'
                  : 'On n’a pas entendu ta voix. Rien n’a été enregistré : appuie sur le micro et parle à nouveau.')
              : !a.durationOk
                  ? 'Enregistrement de ${frNum(a.duration)} s : il faut entre 2 et 20 secondes. Rien n’a été gardé, recommence.'
                  : 'Format audio inattendu (${a.sampleRate} Hz). Rien n’a été gardé, recommence.';
          levels = List.filled(32, 0.08);
          elapsed = 0;
          draftId = null;
          phase = Phase.idle;
        });
        return;
      }
      retries = 0;
      final s = ref.read(sessionProvider);
      final pr = prompt;
      final meta = {
        'id': draftId,
        'language': s.lang,
        'consent_id': s.consentId,
        'mode': widget.mode,
        'prompt_id': pr?['id'],
        // Texte affiché : le serveur retrouve la consigne même si son numéro diffère (catalogue embarqué).
        'prompt_text': pr?['text_ref'],
        'context': {'intent': pr?['intent'], 'domain': pr?['domain'], 'client': 'mobile'},
        'client_created_at': DateTime.now().toUtc().toIso8601String(),
        if (replacing != null) 'replaces': replacing,
      };
      // Sauvegarde immédiate sur l'appareil (brouillon).
      await ref.read(dbProvider).upsert(OutboxItemsCompanion.insert(
            id: draftId!,
            status: 'draft',
            metaJson: jsonEncode(meta),
            audioPath: Value(path),
            durationS: Value(a.duration),
            label: (pr?['text_ref'] as String?) ?? 'Enregistrement libre',
            createdAt: DateTime.now(),
            updatedAt: DateTime.now(),
          ));
      setState(() {
        wavPath = path;
        analysis = a;
        phase = Phase.review;
      });
    } catch (e) {
      setState(() {
        error = 'Impossible de préparer le fichier audio : $e';
        phase = Phase.idle;
      });
    }
  }

  Future<void> _togglePlay() async {
    if (playing) {
      await player.stop();
      setState(() => playing = false);
    } else {
      await player.play(DeviceFileSource(wavPath!));
      setState(() => playing = true);
    }
  }

  Future<void> _send() async {
    final db = ref.read(dbProvider);
    final item = await db.byId(draftId!);
    if (item == null) return setState(() => error = 'Brouillon introuvable sur l’appareil.');
    final meta = jsonDecode(item.metaJson) as Map<String, dynamic>;
    final t = transcription.text.trim();
    meta['transcription'] = t.isEmpty ? null : t;
    await player.stop();
    await db.patch(item.id, OutboxItemsCompanion(status: const Value('pending'), metaJson: Value(jsonEncode(meta))));
    setState(() {
      replacing = null;
      phase = Phase.saved;
      sendState = null;
      playing = false;
    });
    await ref.read(syncProvider).sync();
    final after = await db.byId(item.id);
    if (!mounted) return;
    setState(() {
      sendState = after?.status == 'sent' ? 'sent' : after?.status == 'failed' ? 'failed' : 'queued';
      error = after?.status == 'failed' ? after?.error : null;
    });
  }

  Future<void> _discard() async {
    await player.stop();
    if (draftId != null) await ref.read(dbProvider).remove(draftId!);
    if (wavPath != null) {
      try {
        await File(wavPath!).delete();
      } on FileSystemException {
        // déjà supprimé
      }
    }
    _reset(next: false);
  }

  void _reset({required bool next}) => setState(() {
        draftId = null;
        wavPath = null;
        analysis = null;
        sendState = null;
        error = null;
        playing = false;
        transcription.clear();
        levels = List.filled(32, 0.08);
        elapsed = 0;
        if (next && prompts.isNotEmpty) idx = (idx + 1) % prompts.length;
        phase = Phase.idle;
      });

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(sessionProvider);
    return Scaffold(
      appBar: AppBar(
        title: Text(const {'guided': 'Enregistrement', 'game': 'Mission', 'image': 'Décris l’image'}[widget.mode] ?? 'Parler librement'),
        actions: const [
          SyncChip(),
          Padding(padding: EdgeInsets.symmetric(horizontal: 10), child: SayButton(k: 'record', french: recordGuideFr, size: 40)),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          if (guided && prompts.length > 1 && phase != Phase.saved)
            Text('Phrase ${idx % prompts.length + 1} sur ${prompts.length}'
                '${prompt != null && voices.isNotEmpty ? ' · ${voices[prompt!['id']] ?? 0} voix déjà' : ''}',
                style: const TextStyle(color: muted, fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          if (phase == Phase.idle || phase == Phase.recording || phase == Phase.processing) ..._recordView(s),
          if (phase == Phase.review && analysis != null) ..._reviewView(s),
          if (phase == Phase.saved) ..._savedView(),
        ],
      ),
    );
  }

  List<Widget> _recordView(Session s) {
    final pr = prompt;
    final blocked = guided && pr == null;
    return [
      if (pr?['image'] is Map) ...[
        PromptImage(key: ValueKey('img-${(pr!['image'] as Map)['id']}'), api: s.api(), image: (pr['image'] as Map).cast<String, dynamic>()),
        const SizedBox(height: 12),
      ],
      if (pr != null)
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(children: [
              // La phrase à dire, à voix haute : indispensable pour qui ne lit pas.
              SayButton(
                key: ValueKey('sayp-${pr['id']}'),
                k: 'prompt-${pr['id']}',
                french: widget.mode == 'image' ? '${pr['text_ref']}' : 'Dis dans ta langue, avec tes mots : ${pr['text_ref']}',
                size: 64,
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(
                    widget.mode == 'game' ? 'Mission : dis-le dans ta langue' : widget.mode == 'image' ? 'Consigne' : 'Dis-le dans ta langue',
                    style: const TextStyle(color: muted, fontSize: 13, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 4),
                  Text(widget.mode == 'image' ? '${pr['text_ref']}' : '« ${pr['text_ref']} »',
                      style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: navy)),
                ]),
              ),
            ]),
          ),
        ),
      if (!guided)
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(children: [
              const SayButton(k: 'prompt-free', french: freeGuideFr, size: 64),
              const SizedBox(width: 14),
              Expanded(
                child: Row(children: [
                  const Icon(Icons.record_voice_over_rounded, color: navy, size: 30),
                  const SizedBox(width: 8),
                  Expanded(child: Text(s.langName ?? s.lang ?? '', style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: navy))),
                ]),
              ),
            ]),
          ),
        ),
      if (blocked) const Notice('Chargement des phrases… Hors connexion, ouvre d’abord l’application une fois avec Internet.'),
      const SizedBox(height: 22),
      LevelBars(phase == Phase.recording ? levels : List.filled(32, 0.08), color: phase == Phase.recording ? orange : line),
      const SizedBox(height: 22),
      Center(
        child: Semantics(
          button: true,
          label: phase == Phase.recording ? 'Arrêter l’enregistrement' : 'Commencer l’enregistrement',
          child: GestureDetector(
            onTap: phase == Phase.processing || blocked ? null : (phase == Phase.recording ? _stop : _start),
            child: Container(
              width: 132,
              height: 132,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: blocked ? line : (phase == Phase.recording ? red : orange),
                border: Border.all(color: Colors.white, width: 6),
                boxShadow: [BoxShadow(color: navy.withValues(alpha: .15), blurRadius: 18, offset: const Offset(0, 6))],
              ),
              child: Icon(phase == Phase.recording ? Icons.stop_rounded : Icons.mic_rounded, size: 64, color: Colors.white),
            ),
          ),
        ),
      ),
      const SizedBox(height: 14),
      Center(
        child: Text('${fmtSeconds(elapsed)} / ${fmtSeconds(maxSeconds)}',
            style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: navy, fontFeatures: [FontFeature.tabularFigures()])),
      ),
      const SizedBox(height: 4),
      Center(
        child: Text(
          phase == Phase.recording ? 'Parle maintenant… appuie pour arrêter.' : phase == Phase.processing ? 'Préparation du fichier…' : 'Appuie pour enregistrer',
          style: const TextStyle(color: muted),
        ),
      ),
      if (error != null) ...[const SizedBox(height: 14), Notice(error!, error: true)],
      const SizedBox(height: 14),
      _captionsCard(),
    ];
  }

  Widget _captionsCard() {
    final recording = phase == Phase.recording;
    return Card(
      key: const ValueKey('captions'),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            const Expanded(child: Text('Sous-titres en direct', style: TextStyle(fontWeight: FontWeight.w800, color: navy))),
            if (capOn && capSupported) ...[
              DropdownButton<String>(
                value: capLang,
                underline: const SizedBox.shrink(),
                onChanged: recording
                    ? null
                    : (v) {
                        if (v == null) return;
                        setState(() => capLang = v);
                        CaptionPrefs.setLang(v);
                      },
                items: [for (final (v, l) in captionLangs) DropdownMenuItem(value: v, child: Text(v == defaultCaptionLang ? '$l (par défaut)' : l))],
              ),
              IconButton(
                tooltip: 'Désactiver les sous-titres',
                onPressed: recording
                    ? null
                    : () {
                        CaptionPrefs.setEnabled(false);
                        setState(() => capOn = false);
                      },
                icon: const Icon(Icons.subtitles_off_outlined),
              ),
            ],
          ]),
          if (!capOn) ...[
            const Text(
              'Tes mots s’écrivent ici (français). Le son peut passer par le service du téléphone (souvent Google) : '
              'c’est pourquoi il faut ton accord.',
              style: TextStyle(color: muted, fontSize: 13),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              key: const ValueKey('captions-on'),
              onPressed: recording ? null : _enableCaptions,
              icon: const Icon(Icons.subtitles_outlined),
              label: const Text('Activer les sous-titres en français'),
            ),
          ] else
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Text(
                capText.isNotEmpty ? capText : (recording ? 'J’écoute…' : 'Appuie sur le micro et parle : tes mots s’écriront ici.'),
                key: const ValueKey('captions-text'),
                style: TextStyle(fontSize: capText.isNotEmpty ? 20 : 14, fontWeight: capText.isNotEmpty ? FontWeight.w800 : FontWeight.w400,
                    color: capText.isNotEmpty ? navy : muted),
              ),
            ),
          if (capError != null) Text(capError!, style: const TextStyle(color: orange, fontSize: 13)),
          if (capOn) ...[
            const SizedBox(height: 4),
            const Text('Nos langues ne sont pas encore reconnues : vos voix vont le permettre.', style: TextStyle(color: muted, fontSize: 12)),
          ],
        ]),
      ),
    );
  }

  List<Widget> _reviewView(Session s) {
    final a = analysis!;
    final ok = a.sendable;
    Widget item(bool good, String text) => ListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          leading: Icon(good ? Icons.check_circle : Icons.cancel, color: good ? green : red),
          title: Text(text),
        );
    return [
      Icon(ok ? Icons.check_circle_outline : Icons.headphones, size: 52, color: ok ? green : orange),
      Text('Écoute ton enregistrement', textAlign: TextAlign.center, style: Theme.of(context).textTheme.headlineSmall),
      sectionGap,
      Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(children: [
            IconButton.filled(
              onPressed: _togglePlay,
              iconSize: 40,
              style: IconButton.styleFrom(backgroundColor: navy, fixedSize: const Size(68, 68)),
              icon: Icon(playing ? Icons.stop_rounded : Icons.play_arrow_rounded),
              tooltip: playing ? 'Arrêter' : 'Écouter',
            ),
            const SizedBox(width: 10),
            Expanded(child: LevelBars(a.bars, height: 40)),
            const SizedBox(width: 10),
            Text(fmtSeconds(a.duration), style: const TextStyle(fontWeight: FontWeight.w700)),
          ]),
        ),
      ),
      const SizedBox(height: 6),
      item(a.durationOk, 'Durée : ${frNum(a.duration)} secondes${a.durationOk ? '' : ' (entre 2 et 20 s)'}'),
      item(a.voiceOk, a.voiceOk ? 'Voix détectée' : 'Voix trop faible ou absente'),
      item(a.loudOk, a.loudOk ? 'Pas de saturation' : 'Son saturé : éloigne un peu le téléphone'),
      if (!a.formatOk) item(false, 'Format reçu : ${a.sampleRate} Hz, ${a.channels} canal(aux) — 16 kHz mono attendu'),
      item(true, 'Langue : ${s.langName ?? s.lang}'),
      if (error != null) ...[Notice(error!, error: true), const SizedBox(height: 10)],
      const SizedBox(height: 8),
      FilledButton.icon(
        style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(64), textStyle: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
        onPressed: ok ? _send : null,
        icon: const Icon(Icons.send_rounded, size: 28),
        label: const Text('Envoyer ma contribution'),
      ),
      const SizedBox(height: 10),
      OutlinedButton.icon(
        style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(56)),
        onPressed: _discard,
        icon: const Icon(Icons.replay_rounded, size: 26),
        label: const Text('Refaire'),
      ),
      const SizedBox(height: 18),
      if (heard.isNotEmpty)
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Ce que le téléphone a compris (${captionLangs.firstWhere((x) => x.$1 == capLang, orElse: () => (capLang, capLang)).$2}, automatique)',
                  style: const TextStyle(color: muted, fontSize: 13)),
              const SizedBox(height: 4),
              Text(heard, key: const ValueKey('heard'), style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: navy)),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: () {
                  setState(() => transcription.text = heard);
                  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Copié dans ta transcription : vérifie-la avant d’envoyer.')));
                },
                icon: const Icon(Icons.content_copy, size: 18),
                label: const Text('Copier dans ma transcription'),
              ),
              const Text('Utile seulement si tu as parlé dans cette langue. Rien n’est envoyé sans ton accord.', style: TextStyle(color: muted, fontSize: 12)),
            ]),
          ),
        ),
      ExpansionTile(
        key: ValueKey('transcription-${transcription.text.isNotEmpty}'),
        initiallyExpanded: transcription.text.isNotEmpty,
        tilePadding: EdgeInsets.zero,
        title: const Text('Je sais écrire ma langue (facultatif)', style: TextStyle(fontWeight: FontWeight.w700)),
        children: [
          TextField(
            controller: transcription,
            maxLength: 2000,
            maxLines: 3,
            decoration: const InputDecoration(hintText: 'Écris exactement ce que tu as dit'),
          ),
          const Text('Une autre personne vérifiera ton texte. Ce n’est pas obligatoire.', style: TextStyle(color: muted, fontSize: 13)),
        ],
      ),
    ];
  }

  List<Widget> _savedView() {
    final failed = sendState == 'failed';
    final title = switch (sendState) {
      'sent' => 'Merci ! Contribution envoyée.',
      'failed' => 'Envoi refusé',
      'queued' => 'Enregistrée sur ton téléphone',
      _ => 'Envoi en cours…',
    };
    final text = switch (sendState) {
      'sent' => 'Elle sera vérifiée. Tu la retrouves dans l’onglet « Moi ».',
      'failed' => error ?? 'Le serveur a refusé ce fichier.',
      'queued' => 'Elle partira toute seule dès qu’il y aura du réseau.',
      _ => '',
    };
    return [
      const SizedBox(height: 20),
      if (sendState == null) const Center(child: CircularProgressIndicator()),
      if (sendState != null)
        Icon(
          failed ? Icons.cancel_outlined : sendState == 'queued' ? Icons.schedule : Icons.check_circle_outline,
          size: 72,
          color: failed ? red : sendState == 'queued' ? orange : green,
        ),
      const SizedBox(height: 10),
      Text(title, textAlign: TextAlign.center, style: Theme.of(context).textTheme.headlineSmall),
      const SizedBox(height: 8),
      Text(text, textAlign: TextAlign.center, style: const TextStyle(color: muted)),
      const SizedBox(height: 24),
      if (sendState != null) ...[
        FilledButton.icon(
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(64), textStyle: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
          onPressed: () => _reset(next: true),
          icon: const Icon(Icons.arrow_forward_rounded, size: 28),
          label: Text(guided && prompts.length > 1 ? 'Phrase suivante' : 'Enregistrer une autre phrase'),
        ),
        const SizedBox(height: 10),
        Row(children: [
          Expanded(
            child: OutlinedButton.icon(
              style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(56)),
              onPressed: () => context.go('/accueil'),
              icon: const Icon(Icons.home_rounded),
              label: const Text('Accueil'),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: OutlinedButton.icon(
              style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(56)),
              onPressed: () => context.go('/moi'),
              icon: const Icon(Icons.person_rounded),
              label: const Text('Mes voix'),
            ),
          ),
        ]),
      ],
    ];
  }
}
