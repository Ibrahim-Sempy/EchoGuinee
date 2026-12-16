// Pseudonyme : affiché dans le classement et utilisé comme code de parrainage. Jamais le vrai nom.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/api.dart';
import '../data/session.dart';
import 'theme.dart';
import 'widgets.dart';

Future<void> showPseudonymSheet(BuildContext context) => showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => const _PseudonymSheet(),
    );

class _PseudonymSheet extends ConsumerStatefulWidget {
  const _PseudonymSheet();

  @override
  ConsumerState<_PseudonymSheet> createState() => _PseudonymSheetState();
}

class _PseudonymSheetState extends ConsumerState<_PseudonymSheet> {
  late final ctl = TextEditingController(text: ref.read(sessionProvider).pseudonym ?? '');
  String? error;
  bool saving = false;

  @override
  void dispose() {
    ctl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() {
      saving = true;
      error = null;
    });
    try {
      await ref.read(sessionProvider.notifier).setPseudonym(ctl.text);
      if (!mounted) return;
      Navigator.of(context).pop();
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Pseudonyme enregistré : ${ref.read(sessionProvider).pseudonym}')));
    } on ApiException catch (e) {
      setState(() => error = e.status == 0 ? 'Connexion nécessaire pour changer de pseudonyme.' : e.message);
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => Padding(
        padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.of(context).viewInsets.bottom),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Text('Mon pseudonyme', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: navy)),
          const SizedBox(height: 6),
          const Text('Il apparaît dans le classement et sert de code de parrainage. N’utilise pas ton vrai nom.',
              style: TextStyle(color: muted)),
          const SizedBox(height: 14),
          TextField(
            key: const ValueKey('pseudo-field'),
            controller: ctl,
            autofocus: true,
            maxLength: 20,
            autocorrect: false,
            decoration: const InputDecoration(labelText: 'Nouveau pseudonyme', hintText: 'Ex. Lion_de_Kankan'),
            onSubmitted: (_) => saving ? null : _save(),
          ),
          const Text('3 à 20 caractères : lettres, chiffres, _ ou -. Les accents et espaces sont adaptés automatiquement.',
              style: TextStyle(color: muted, fontSize: 12.5)),
          if (error != null) ...[const SizedBox(height: 10), Notice(error!, error: true)],
          const SizedBox(height: 14),
          FilledButton(onPressed: saving ? null : _save, child: Text(saving ? 'Enregistrement…' : 'Enregistrer')),
        ]),
      );
}

/// Ligne « Mon pseudonyme » avec bouton Modifier.
class PseudonymTile extends ConsumerWidget {
  const PseudonymTile({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(sessionProvider).pseudonym;
    return Card(
      child: ListTile(
        leading: const CircleAvatar(backgroundColor: orange, child: Icon(Icons.person_rounded, color: Colors.white)),
        title: Text(p ?? 'Pas encore de pseudonyme', style: const TextStyle(fontWeight: FontWeight.w800)),
        subtitle: const Text('Mon pseudonyme'),
        trailing: TextButton.icon(
          onPressed: () => showPseudonymSheet(context),
          icon: const Icon(Icons.edit_outlined, size: 18),
          label: const Text('Modifier'),
        ),
      ),
    );
  }
}
