// Réglages : adresse du serveur (démo sur le Wi-Fi local), identité pseudonyme, retrait du consentement.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../data/api.dart';
import '../data/session.dart';
import '../data/sync.dart';
import '../ui/pseudonym.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  late final TextEditingController server = TextEditingController(text: ref.read(sessionProvider).apiBase);
  final code = TextEditingController();
  String? serverMsg;
  bool serverOk = false;
  String? withdrawMsg;
  bool withdrawErr = false;

  @override
  void dispose() {
    server.dispose();
    code.dispose();
    super.dispose();
  }

  Future<void> _test() async {
    final base = server.text.trim();
    setState(() => serverMsg = 'Test en cours…');
    try {
      final langs = await Api(base).get('/languages') as List;
      await ref.read(sessionProvider.notifier).setApiBase(base);
      setState(() {
        serverOk = true;
        serverMsg = 'Serveur joint : ${langs.length} langues. Adresse enregistrée.';
      });
      ref.read(syncProvider).sync();
    } on ApiException catch (e) {
      setState(() {
        serverOk = false;
        serverMsg = 'Échec : ${e.message}';
      });
    } on FormatException {
      setState(() {
        serverOk = false;
        serverMsg = 'Adresse invalide. Exemple : http://192.168.1.10:3000';
      });
    }
  }

  Future<void> _withdraw() async {
    final s = ref.read(sessionProvider);
    final id = s.consentId;
    if (id == null) return;
    setState(() => withdrawMsg = null);
    try {
      final r = await s.api().send('POST', '/consents/$id/withdraw', {'withdrawal_code': code.text.trim()});
      // Les enregistrements de ce consentement encore sur le téléphone sont supprimés aussi.
      final db = ref.read(dbProvider);
      for (final i in await db.select(db.outboxItems).get()) {
        final meta = jsonDecode(i.metaJson) as Map<String, dynamic>;
        if (meta['consent_id'] == id && i.status != 'sent') {
          if (i.audioPath != null) {
            try {
              await File(i.audioPath!).delete();
            } on FileSystemException {
              // déjà supprimé
            }
          }
          await db.remove(i.id);
        }
      }
      await ref.read(sessionProvider.notifier).setConsent(null, const []);
      setState(() {
        withdrawErr = false;
        withdrawMsg = 'Accord retiré. ${r['recordings_withdrawn'] ?? 0} enregistrement(s) supprimé(s) du serveur.';
        code.clear();
      });
    } on ApiException catch (e) {
      setState(() {
        withdrawErr = true;
        withdrawMsg = e.message;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(sessionProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Réglages')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Text('Serveur EchoGuinée', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 6),
          const Text('Pour une démonstration sur le Wi-Fi local : l’adresse du PC qui fait tourner EchoGuinée, port 3000.',
              style: TextStyle(color: muted, fontSize: 13)),
          const SizedBox(height: 8),
          TextField(
            controller: server,
            keyboardType: TextInputType.url,
            autocorrect: false,
            decoration: const InputDecoration(hintText: 'http://192.168.1.10:3000'),
          ),
          const SizedBox(height: 8),
          OutlinedButton(onPressed: _test, child: const Text('Tester et enregistrer')),
          if (serverMsg != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(serverMsg!, style: TextStyle(color: serverOk ? green : (serverMsg!.startsWith('Échec') ? red : muted))),
            ),
          const Divider(height: 36),
          Text('Mon identité sur EchoGuinée', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 6),
          const PseudonymTile(),
          Card(
            child: ListTile(
              leading: const Icon(Icons.badge_outlined, color: navy),
              title: const Text('Mon profil', style: TextStyle(fontWeight: FontWeight.w800)),
              subtitle: const Text('Genre, âge, région : sans compte ni mot de passe'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => context.push('/profil'),
            ),
          ),
          const SizedBox(height: 6),
          Text('Code locuteur : ${s.speakerCode ?? (s.pendingSpeaker ? 'attribué au retour du réseau' : '—')}'),
          const Divider(height: 36),
          Text('Mon accord', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 6),
          if (s.consentId == null) const Text('Aucun accord actif sur ce téléphone.', style: TextStyle(color: muted)),
          if (s.consentId != null) ...[
            Text('Usages acceptés : ${s.consentUses.join(', ')}'),
            const SizedBox(height: 10),
            TextField(
              controller: code,
              autocorrect: false,
              decoration: const InputDecoration(labelText: 'Code de retrait'),
            ),
            const SizedBox(height: 8),
            OutlinedButton(
              style: OutlinedButton.styleFrom(foregroundColor: red, side: const BorderSide(color: red)),
              onPressed: _withdraw,
              child: const Text('Retirer mon accord et supprimer mes voix'),
            ),
          ],
          if (withdrawMsg != null) ...[const SizedBox(height: 10), Notice(withdrawMsg!, error: withdrawErr)],
        ],
      ),
    );
  }
}
