// « Mes contributions » : ce qui est sur le téléphone (boîte d'envoi) + ce que le serveur a reçu.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../data/api.dart';
import '../data/db.dart';
import '../data/session.dart';
import '../data/sync.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';

class ContributionsScreen extends ConsumerStatefulWidget {
  const ContributionsScreen({super.key});

  @override
  ConsumerState<ContributionsScreen> createState() => _ContributionsScreenState();
}

class _ContributionsScreenState extends ConsumerState<ContributionsScreen> {
  List<dynamic>? server;
  Map<String, dynamic>? rewards;
  String? serverError;
  bool syncing = false;
  String? syncMsg;

  @override
  void initState() {
    super.initState();
    _loadServer();
  }

  Future<void> _loadServer() async {
    final s = ref.read(sessionProvider);
    if (s.token == null) return setState(() => server = const []);
    try {
      final api = s.api();
      final list = await api.get('/me/recordings') as List;
      final rw = await api.get('/me/rewards') as Map;
      if (mounted) {
        setState(() {
          server = list;
          rewards = rw.cast<String, dynamic>();
          serverError = null;
        });
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => serverError = e.message);
    }
  }

  Future<void> _syncNow() async {
    setState(() {
      syncing = true;
      syncMsg = null;
    });
    final r = await ref.read(syncProvider).sync();
    await _loadServer();
    if (!mounted) return;
    setState(() {
      syncing = false;
      syncMsg = r.sent + r.failed + r.waiting == 0
          ? 'Rien à envoyer.'
          : '${r.sent} envoyée(s), ${r.waiting} en attente, ${r.failed} refusée(s).${r.lastError != null && r.waiting > 0 ? ' (${r.lastError})' : ''}';
    });
  }

  Future<void> _delete(OutboxItem i) async {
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
    final local = (ref.watch(outboxProvider).value ?? const <OutboxItem>[]).where((i) => i.status != 'sent').toList();
    return Scaffold(
      appBar: AppBar(
        title: const Text('Mes contributions'),
        actions: [IconButton(tooltip: 'Réglages', onPressed: () => context.push('/reglages'), icon: const Icon(Icons.settings_outlined))],
      ),
      body: RefreshIndicator(
        onRefresh: _syncNow,
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            if (rewards != null) _rewardsCard(rewards!),
            if (rewards != null) sectionGap,
            Row(children: [
              Expanded(child: Text('Sur ce téléphone', style: Theme.of(context).textTheme.titleMedium)),
              TextButton.icon(onPressed: syncing ? null : _syncNow, icon: const Icon(Icons.sync), label: const Text('Envoyer')),
            ]),
            if (syncMsg != null) Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(syncMsg!, style: const TextStyle(color: muted))),
            if (local.isEmpty) const Text('Rien en attente : tout a été envoyé.', style: TextStyle(color: muted)),
            for (final i in local)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Card(
                  child: ListTile(
                    title: Text(i.label, maxLines: 2, overflow: TextOverflow.ellipsis),
                    subtitle: Text([
                      i.kind == 'text' ? 'Texte' : '${frNum(i.durationS)} s',
                      switch (i.status) {
                        'draft' => 'Brouillon (pas encore envoyé)',
                        'pending' || 'sending' => 'En attente d’envoi',
                        'failed' => 'Refusé : ${i.error ?? ''}',
                        _ => i.status,
                      },
                    ].join(' · ')),
                    leading: Icon(
                      i.status == 'failed' ? Icons.error_outline : i.status == 'draft' ? Icons.edit_note : Icons.schedule,
                      color: i.status == 'failed' ? red : orange,
                    ),
                    trailing: i.status == 'failed' || i.status == 'draft'
                        ? IconButton(tooltip: 'Supprimer de ce téléphone', icon: const Icon(Icons.delete_outline), onPressed: () => _delete(i))
                        : null,
                  ),
                ),
              ),
            sectionGap,
            Text('Reçues par EchoGuinée', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            if (serverError != null) Notice('Liste indisponible pour l’instant : $serverError'),
            if (server == null && serverError == null) const Center(child: CircularProgressIndicator()),
            if (server != null && server!.isEmpty) const Text('Aucune contribution reçue pour l’instant.', style: TextStyle(color: muted)),
            for (final r in server ?? const [])
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Card(
                  child: ListTile(
                    title: Text((r['prompt_text'] as String?) ?? 'Enregistrement libre', maxLines: 2, overflow: TextOverflow.ellipsis),
                    subtitle: Text('${r['code']} · ${frNum((r['duration_s'] as num).toDouble())} s'),
                    trailing: _statusChip(r['status'] as String),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _statusChip(String status) {
    final color = switch (status) { 'validated' => green, 'rejected' || 'withdrawn' => red, _ => orange };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(color: color.withValues(alpha: .1), borderRadius: BorderRadius.circular(20)),
      child: Text(statusLabel[status] ?? status, style: TextStyle(color: color, fontWeight: FontWeight.w700, fontSize: 12)),
    );
  }

  Widget _rewardsCard(Map<String, dynamic> r) => Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(children: [
            _stat('Niveau', '${r['level']}'),
            _stat('Points', '${r['xp_confirmed']}'),
            _stat('En attente', '${r['xp_pending']}'),
          ]),
        ),
      );

  Widget _stat(String label, String value) => Expanded(
        child: Column(children: [
          Text(value, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: navy)),
          Text(label, style: const TextStyle(color: muted, fontSize: 13)),
        ]),
      );
}
