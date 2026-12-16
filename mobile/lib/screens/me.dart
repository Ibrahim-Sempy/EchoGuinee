// Onglet « Moi » : mon profil et mes voix. Pensé pour qui ne lit pas : grosses icônes, couleurs,
// un bouton 🔊 qui explique l'écran, et pour chaque voix trois gestes : ▶ écouter, 🔁 refaire, 🗑 supprimer.
// Les voix encore sur le téléphone (pas envoyées) et celles reçues par le serveur sont dans la même liste.
import 'dart:convert';
import 'dart:io';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../data/api.dart';
import '../data/db.dart';
import '../data/guide.dart';
import '../data/session.dart';
import '../data/sync.dart';
import '../ui/say.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';

const meGuideFr = 'Ici, c’est toi. En haut, ton profil : appuie sur le crayon pour le changer. '
    'En dessous, toutes tes voix. Appuie sur le bouton bleu pour réécouter. '
    'Le bouton orange, avec les deux flèches, sert à refaire. La poubelle rouge sert à supprimer.';

/// Une ligne de la liste : voix sur le téléphone (local) ou reçue par EchoGuinée (serveur).
class _Voice {
  _Voice.local(OutboxItem this.item)
      : id = item.id,
        text = item.label,
        duration = item.durationS,
        status = item.status,
        server = null;
  _Voice.server(Map<String, dynamic> this.server)
      : id = server['id'] as String,
        text = (server['prompt_text'] as String?) ?? '',
        duration = (server['duration_s'] as num).toDouble(),
        status = server['status'] as String,
        item = null;

  final String id;
  final String text;
  final double duration;
  final String status;
  final OutboxItem? item;
  final Map<String, dynamic>? server;
  bool get isLocal => item != null;
}

class MeScreen extends ConsumerStatefulWidget {
  const MeScreen({super.key});

  @override
  ConsumerState<MeScreen> createState() => _MeScreenState();
}

class _MeScreenState extends ConsumerState<MeScreen> {
  List<Map<String, dynamic>>? server;
  bool offline = false;
  Map<String, dynamic>? progress;
  final player = AudioPlayer();
  String? playingId;
  String? loadingId;
  String? message;
  bool messageError = false;

  @override
  void initState() {
    super.initState();
    player.onPlayerComplete.listen((_) {
      if (mounted) setState(() => playingId = null);
    });
    final n = ref.read(sessionProvider.notifier);
    progress = n.cachedObj('progress');
    server = [for (final r in n.cached('myRecordings')) if (r is Map) r.cast<String, dynamic>()];
    _load();
  }

  @override
  void dispose() {
    player.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final s = ref.read(sessionProvider);
    if (s.token == null) return setState(() => server = const []);
    final n = ref.read(sessionProvider.notifier);
    try {
      final list = [for (final r in await s.api().get('/me/recordings') as List) (r as Map).cast<String, dynamic>()];
      await n.cache('myRecordings', list);
      final (p, _) = await n.getOrCached('/me/progress', 'progress');
      if (mounted) {
        setState(() {
          server = list;
          progress = p;
          offline = false;
        });
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => offline = e.status == 0);
    }
  }

  Future<void> _refresh() async {
    await ref.read(syncProvider).sync();
    await _load();
  }

  void _say(String text, {bool error = false}) => setState(() {
        message = text;
        messageError = error;
      });

  // ---- ▶ écouter
  Future<void> _play(_Voice v) async {
    await ref.read(voiceGuideProvider).stop();
    if (playingId == v.id) {
      await player.stop();
      return setState(() => playingId = null);
    }
    await player.stop();
    String? path = v.item?.audioPath;
    if (!v.isLocal) {
      setState(() => loadingId = v.id);
      try {
        final f = File('${Directory.systemTemp.path}/eg-ecoute-${v.id}.wav');
        if (!f.existsSync()) {
          final r = await ref.read(sessionProvider).api().bytes('/recordings/${v.id}/audio');
          await f.writeAsBytes(r.bytes, flush: true);
        }
        path = f.path;
      } on ApiException catch (e) {
        if (mounted) _say(e.status == 0 ? 'Pas de réseau : cette voix est sur le serveur. Réessaie avec Internet.' : e.message, error: true);
      } finally {
        if (mounted) setState(() => loadingId = null);
      }
    }
    if (path == null || !File(path).existsSync() || !mounted) return;
    await player.play(DeviceFileSource(path));
    setState(() => playingId = v.id);
  }

  // ---- 🔁 refaire
  Future<void> _redo(_Voice v) async {
    await player.stop();
    setState(() => playingId = null);
    final meta = v.isLocal ? _metaOf(v.item!) : v.server!;
    final mode = meta['mode'] as String? ?? 'guided';
    final prompt = meta['prompt_id'];
    final q = <String>[
      'mode=${const ['free', 'game', 'image'].contains(mode) ? mode : 'guided'}',
      if (prompt != null) 'prompt=$prompt',
      // Une voix déjà reçue est remplacée côté serveur seulement quand la nouvelle est bien arrivée.
      if (!v.isLocal) 'replace=${v.id}',
    ];
    if (v.isLocal) await _removeLocal(v.item!);
    if (!mounted) return;
    await context.push('/enregistrer?${q.join('&')}');
    if (mounted) await _load();
  }

  Map<String, dynamic> _metaOf(OutboxItem i) {
    try {
      return (jsonDecode(i.metaJson) as Map).cast<String, dynamic>();
    } on FormatException {
      return const {};
    }
  }

  // ---- 🗑 supprimer
  Future<void> _delete(_Voice v) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.delete_forever_rounded, color: red, size: 56),
        title: const Text('Supprimer cette voix ?', textAlign: TextAlign.center),
        content: v.text.isEmpty ? null : Text('« ${v.text} »', textAlign: TextAlign.center, style: const TextStyle(color: muted)),
        actionsAlignment: MainAxisAlignment.center,
        actions: [
          OutlinedButton.icon(
            key: const ValueKey('delete-cancel'),
            onPressed: () => Navigator.pop(ctx, false),
            icon: const Icon(Icons.close_rounded),
            label: const Text('Garder'),
          ),
          FilledButton.icon(
            key: const ValueKey('delete-confirm'),
            style: FilledButton.styleFrom(backgroundColor: red),
            onPressed: () => Navigator.pop(ctx, true),
            icon: const Icon(Icons.delete_rounded),
            label: const Text('Supprimer'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    if (playingId == v.id) await player.stop();
    if (v.isLocal) {
      await _removeLocal(v.item!);
      return _say('Voix supprimée du téléphone.');
    }
    try {
      await ref.read(sessionProvider).api().send('DELETE', '/me/recordings/${v.id}', null);
      final f = File('${Directory.systemTemp.path}/eg-ecoute-${v.id}.wav');
      if (f.existsSync()) f.deleteSync();
      setState(() => server = [...?server]..removeWhere((r) => r['id'] == v.id));
      await ref.read(sessionProvider.notifier).cache('myRecordings', server!);
      _say('Voix supprimée. Elle est effacée du serveur.');
    } on ApiException catch (e) {
      _say(e.status == 0 ? 'Pas de réseau : la suppression se fera avec Internet. Réessaie plus tard.' : e.message, error: true);
    }
  }

  Future<void> _removeLocal(OutboxItem i) async {
    final path = i.audioPath;
    await ref.read(dbProvider).remove(i.id);
    if (path != null) {
      try {
        await File(path).delete();
      } on FileSystemException {
        // déjà supprimé
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    // Une voix vient d'arriver sur le serveur (envoi automatique, « Refaire »…) : on met la liste à jour.
    ref.listen(outboxProvider, (prev, next) {
      int sent(AsyncValue<List<OutboxItem>>? v) => v?.value?.where((i) => i.status == 'sent').length ?? -1;
      if (sent(prev) != -1 && sent(prev) != sent(next)) _load();
    });
    final s = ref.watch(sessionProvider);
    final local = (ref.watch(outboxProvider).value ?? const <OutboxItem>[])
        .where((i) => i.kind == 'recording' && i.status != 'sent' && i.status != 'draft')
        .map(_Voice.local);
    final voices = [...local, ...?server?.map(_Voice.server)];
    final waiting = local.where((v) => v.status != 'failed').length;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Moi'),
        actions: [
          IconButton(tooltip: 'Réglages', onPressed: () => context.push('/reglages'), icon: const Icon(Icons.settings_outlined)),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _refresh,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          children: [
            _profileCard(s),
            const SizedBox(height: 18),
            Row(children: [
              const Icon(Icons.graphic_eq_rounded, color: orange, size: 28),
              const SizedBox(width: 8),
              Expanded(child: Text('Mes voix · ${voices.length}', style: Theme.of(context).textTheme.titleLarge)),
              if (waiting > 0)
                IconButton.filledTonal(
                  tooltip: 'Envoyer maintenant',
                  onPressed: _refresh,
                  icon: Badge(label: Text('$waiting'), child: const Icon(Icons.cloud_upload_rounded)),
                ),
            ]),
            if (offline)
              const Padding(
                padding: EdgeInsets.only(top: 6),
                child: Row(children: [
                  Icon(Icons.cloud_off_rounded, color: muted, size: 20),
                  SizedBox(width: 6),
                  Text('Sans réseau', style: TextStyle(color: muted, fontWeight: FontWeight.w600)),
                ]),
              ),
            if (message != null) ...[const SizedBox(height: 8), Notice(message!, error: messageError, success: !messageError)],
            const SizedBox(height: 10),
            if (server == null) const Center(child: Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator())),
            if (server != null && voices.isEmpty) _empty(),
            for (final v in voices) _voiceCard(v),
          ],
        ),
      ),
    );
  }

  Widget _profileCard(Session s) {
    final sp = ref.read(sessionProvider.notifier).cachedObj('speaker');
    final name = s.pseudonym ?? 'Moi';
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(children: [
          Row(children: [
            CircleAvatar(
              radius: 34,
              backgroundColor: navy,
              child: Text(name.characters.first.toUpperCase(), style: const TextStyle(color: Colors.white, fontSize: 30, fontWeight: FontWeight.w800)),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(name, key: const ValueKey('me-name'), overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: navy)),
                const SizedBox(height: 4),
                Wrap(spacing: 8, runSpacing: 4, children: [
                  _chip(Icons.translate_rounded, s.langName ?? s.lang ?? '—'),
                  if (sp?['gender'] == 'F') _chip(Icons.woman_rounded, ''),
                  if (sp?['gender'] == 'M') _chip(Icons.man_rounded, ''),
                  if (sp?['region'] != null) _chip(Icons.place_rounded, '${sp!['region']}'),
                ]),
              ]),
            ),
            SayButton(k: 'me', french: meGuideFr, size: 52),
          ]),
          const SizedBox(height: 14),
          Row(children: [
            _stat(Icons.star_rounded, '${progress?['level'] ?? 1}', 'Niveau'),
            _stat(Icons.monetization_on_rounded, '${progress?['coins'] ?? 0}', 'Pièces'),
            _stat(Icons.verified_rounded, '${server?.where((r) => r['status'] == 'validated').length ?? 0}', 'Validées', color: green),
          ]),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              key: const ValueKey('me-edit'),
              onPressed: () => context.push(s.hasProfile ? '/profil' : '/profil?next=/moi'),
              icon: const Icon(Icons.edit_rounded),
              label: const Text('Mon profil'),
            ),
          ),
        ]),
      ),
    );
  }

  Widget _chip(IconData icon, String text) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(color: const Color(0xFFF2F5F8), borderRadius: BorderRadius.circular(20)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 18, color: navy),
          if (text.isNotEmpty) ...[const SizedBox(width: 4), Text(text, style: const TextStyle(color: navy, fontWeight: FontWeight.w600))],
        ]),
      );

  Widget _stat(IconData icon, String value, String label, {Color color = orange}) => Expanded(
        child: Column(children: [
          Icon(icon, color: color, size: 30),
          Text(value, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: navy)),
          Text(label, style: const TextStyle(color: muted, fontSize: 12)),
        ]),
      );

  Widget _empty() => Card(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(children: [
            const Icon(Icons.mic_none_rounded, size: 56, color: line),
            const SizedBox(height: 10),
            FilledButton.icon(
              onPressed: () async {
                await context.push('/enregistrer?mode=guided');
                if (mounted) await _load();
              },
              icon: const Icon(Icons.mic_rounded),
              label: const Text('Enregistrer'),
            ),
          ]),
        ),
      );

  /// Statut en image + un mot : couleur et icône suffisent à comprendre.
  (IconData, Color, String) _status(String st) => switch (st) {
        'pending' || 'sending' => (Icons.cloud_upload_rounded, orange, 'Sur le téléphone'),
        'failed' => (Icons.error_rounded, red, 'Refusée'),
        'validated' => (Icons.verified_rounded, green, 'Validée'),
        'rejected' => (Icons.cancel_rounded, red, 'Refusée'),
        _ => (Icons.hourglass_top_rounded, orange, 'En vérification'),
      };

  Widget _voiceCard(_Voice v) {
    final (icon, color, word) = _status(v.status);
    final on = playingId == v.id;
    final busy = v.status == 'sending';
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Card(
        key: ValueKey('voice-${v.id}'),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(children: [
            Row(children: [
              Semantics(
                button: true,
                label: on ? 'Arrêter' : 'Écouter',
                child: InkWell(
                  key: ValueKey('play-${v.id}'),
                  customBorder: const CircleBorder(),
                  onTap: loadingId == null ? () => _play(v) : null,
                  child: Container(
                    width: 60,
                    height: 60,
                    decoration: BoxDecoration(color: on ? orange : navy, shape: BoxShape.circle),
                    child: loadingId == v.id
                        ? const Padding(padding: EdgeInsets.all(18), child: CircularProgressIndicator(color: Colors.white, strokeWidth: 3))
                        : Icon(on ? Icons.stop_rounded : Icons.play_arrow_rounded, color: Colors.white, size: 36),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    Icon(icon, color: color, size: 22),
                    const SizedBox(width: 6),
                    Flexible(child: Text(word, style: TextStyle(color: color, fontWeight: FontWeight.w800))),
                    const SizedBox(width: 8),
                    Text(fmtSeconds(v.duration), style: const TextStyle(color: muted, fontWeight: FontWeight.w600)),
                  ]),
                  if (v.text.isNotEmpty)
                    Text(v.text, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: navy, fontSize: 14)),
                ]),
              ),
            ]),
            const SizedBox(height: 10),
            Row(children: [
              Expanded(
                child: OutlinedButton.icon(
                  key: ValueKey('redo-${v.id}'),
                  onPressed: busy ? null : () => _redo(v),
                  style: OutlinedButton.styleFrom(foregroundColor: orange, side: const BorderSide(color: orange, width: 1.5)),
                  icon: const Icon(Icons.replay_rounded),
                  label: const Text('Refaire'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton.icon(
                  key: ValueKey('delete-${v.id}'),
                  onPressed: busy ? null : () => _delete(v),
                  style: OutlinedButton.styleFrom(foregroundColor: red, side: const BorderSide(color: red, width: 1.5)),
                  icon: const Icon(Icons.delete_outline_rounded),
                  label: const Text('Supprimer'),
                ),
              ),
            ]),
          ]),
        ),
      ),
    );
  }
}
