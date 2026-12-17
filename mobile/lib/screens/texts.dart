// Textes : mots, phrases, proverbes, variantes, traductions. Statut « proposé » jusqu'à relecture
// par une autre personne. Enregistré d'abord sur l'appareil, puis envoyé (même boîte d'envoi que les voix).
import 'dart:convert';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:uuid/uuid.dart';

import '../data/db.dart';
import '../data/session.dart';
import '../data/sync.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';

const _kinds = [
  ('word', 'Un mot'),
  ('phrase', 'Une phrase'),
  ('proverb', 'Un proverbe'),
  ('expression', 'Une expression'),
  ('synonym', 'Un synonyme'),
  ('spelling_variant', 'Une autre écriture'),
  ('translation', 'Une traduction'),
  ('image_description', 'Description d’image'),
];

class TextsScreen extends ConsumerStatefulWidget {
  const TextsScreen({super.key, this.kind, this.imageId, this.sourceText});
  final String? kind;
  final String? sourceText; // mot français à traduire (objet d'une image)
  final int? imageId;

  @override
  ConsumerState<TextsScreen> createState() => _TextsScreenState();
}

class _TextsScreenState extends ConsumerState<TextsScreen> {
  late String kind = widget.kind ?? 'word';
  final text = TextEditingController();
  late final source = TextEditingController(text: widget.sourceText ?? '');
  String? msg;
  bool ok = true;
  bool busy = false;

  @override
  void dispose() {
    text.dispose();
    source.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final t = text.text.trim();
    if (t.isEmpty) return;
    setState(() => busy = true);
    final s = ref.read(sessionProvider);
    final id = const Uuid().v4();
    final meta = {
      'id': id,
      'language': s.lang,
      'kind': kind,
      'text': t,
      'source_text': kind == 'translation' && source.text.trim().isNotEmpty ? source.text.trim() : null,
      'source_language': null, // langue d'origine non déclarée : on n'invente pas
      'image_id': widget.imageId,
    };
    await ref.read(dbProvider).upsert(OutboxItemsCompanion.insert(
          id: id,
          kind: const Value('text'),
          status: 'pending',
          metaJson: jsonEncode(meta),
          label: t.length > 60 ? '${t.substring(0, 60)}…' : t,
          createdAt: DateTime.now(),
          updatedAt: DateTime.now(),
        ));
    final r = await ref.read(syncProvider).sync();
    final after = await ref.read(dbProvider).byId(id);
    if (!mounted) return;
    setState(() {
      busy = false;
      text.clear();
      source.clear();
      ok = after?.status != 'failed';
      msg = after?.status == 'sent'
          ? 'Merci ! Proposition envoyée pour relecture.'
          : after?.status == 'failed'
              ? 'Refusé : ${after?.error ?? r.lastError ?? ''}'
              : 'Enregistrée sur ton téléphone, envoi automatique dès que possible.';
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(sessionProvider);
    final kinds = _kinds.where((k) => k.$1 != 'image_description' || widget.imageId != null);
    return Scaffold(
      appBar: AppBar(title: const Text('Textes'), actions: [
        IconButton(
          key: const ValueKey('texts-lexicon'),
          tooltip: 'Lexique : chercher un mot',
          onPressed: () => context.push('/lexique'),
          icon: const Icon(Icons.menu_book_rounded),
        ),
        const Padding(padding: EdgeInsets.only(right: 12), child: SyncChip()),
      ]),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Text('Propose un contenu en ${s.langName ?? s.lang}. Il sera relu par d’autres locuteurs avant d’être validé.',
              style: const TextStyle(color: muted)),
          sectionGap,
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final (k, l) in kinds)
              ChoiceChip(
                label: Text(l),
                selected: kind == k,
                onSelected: (_) => setState(() => kind = k),
                labelStyle: TextStyle(color: kind == k ? Colors.white : navy, fontWeight: FontWeight.w600),
              ),
          ]),
          sectionGap,
          if (kind == 'translation') ...[
            TextField(
              controller: source,
              maxLength: 2000,
              maxLines: 3,
              decoration: const InputDecoration(labelText: 'Texte d’origine (en français ou dans une autre langue)', alignLabelWithHint: true),
            ),
            const SizedBox(height: 8),
          ],
          TextField(
            controller: text,
            maxLength: 2000,
            maxLines: 4,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(labelText: 'Dans ma langue (${s.langName ?? s.lang})', alignLabelWithHint: true),
          ),
          if (msg != null) ...[const SizedBox(height: 8), Notice(msg!, error: !ok, success: ok && msg!.startsWith('Merci'))],
          const SizedBox(height: 12),
          FilledButton(onPressed: text.text.trim().isEmpty || busy ? null : _submit, child: Text(busy ? 'Envoi…' : 'Proposer')),
          const SizedBox(height: 10),
          const Text('Le français n’est qu’une langue de référence possible : tu peux aussi traduire entre deux langues guinéennes.',
              style: TextStyle(color: muted, fontSize: 13)),
        ],
      ),
    );
  }
}
