// Consentement éclairé, granulaire (usages au choix) et traçable (version du texte, code de retrait).
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../data/api.dart';
import '../data/session.dart';
import '../ui/say.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';

const _uses = [
  ('research', 'Recherche sur les langues guinéennes'),
  ('products', 'Création de services numériques dans nos langues (ex. commandes vocales)'),
  ('education', 'Éducation et apprentissage des langues'),
];

class ConsentScreen extends ConsumerStatefulWidget {
  const ConsentScreen({super.key, this.next});
  final String? next;

  @override
  ConsumerState<ConsentScreen> createState() => _ConsentScreenState();
}

class _ConsentScreenState extends ConsumerState<ConsentScreen> {
  Map<String, dynamic>? doc;
  String? error;
  bool voluntary = false, adult = false, busy = false;
  final uses = <String>{};
  String? withdrawalCode;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => error = null);
    try {
      final d = await ref.read(sessionProvider).api().get('/consent/current');
      if (mounted) setState(() => doc = (d as Map).cast<String, dynamic>());
    } on ApiException catch (e) {
      if (mounted) setState(() => error = 'Connexion nécessaire pour lire le consentement. ${e.message}');
    }
  }

  Future<void> _accept() async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final c = await ref.read(sessionProvider).api().send('POST', '/consents', {
        'document_version': doc!['version'],
        'uses': uses.toList(),
        'adult_confirmed': adult,
        'method': 'checkbox',
        'client': 'mobile',
      });
      await ref.read(sessionProvider.notifier).setConsent(c['id'] as String, (c['uses'] as List).cast<String>());
      setState(() => withdrawalCode = c['withdrawal_code'] as String?);
    } on ApiException catch (e) {
      setState(() => error = e.message);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (withdrawalCode != null) return _codeView(context);
    final can = doc != null && voluntary && adult && uses.isNotEmpty && !busy;
    return Scaffold(
      appBar: AppBar(title: const Text('Ton accord')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          if (error != null) ...[Notice(error!, error: true), const SizedBox(height: 10)],
          if (doc == null && error == null) const Center(child: CircularProgressIndicator()),
          if (doc == null && error != null) OutlinedButton(onPressed: _load, child: const Text('Réessayer')),
          if (doc != null) ...[
            Row(children: [
              // Tout le texte de l'accord, lu à voix haute : on ne demande pas d'accepter ce qu'on ne peut pas lire.
              SayButton(
                k: 'consent',
                french: '${doc!['title']}. ${doc!['body']} '
                    'Pour accepter, coche : je participe volontairement, et : j’ai 18 ans ou plus. '
                    'Puis choisis à quoi ta voix peut servir, et appuie sur Accepter. Tu peux retirer ton accord quand tu veux.',
                size: 60,
                label: 'Écouter',
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(doc!['title'] as String, style: Theme.of(context).textTheme.titleMedium),
                  Text('Version ${doc!['version']}', style: const TextStyle(color: muted, fontSize: 13)),
                ]),
              ),
            ]),
            const SizedBox(height: 10),
            Card(
              child: Padding(padding: const EdgeInsets.all(14), child: Text(doc!['body'] as String)),
            ),
            sectionGap,
            _check('Je participe volontairement.', voluntary, (v) => setState(() => voluntary = v)),
            _check('J’ai 18 ans ou plus.', adult, (v) => setState(() => adult = v)),
            const SizedBox(height: 8),
            Text('Ma voix peut servir à :', style: Theme.of(context).textTheme.titleMedium),
            for (final (k, l) in _uses)
              _check(l, uses.contains(k), (v) => setState(() => v ? uses.add(k) : uses.remove(k))),
            const SizedBox(height: 6),
            const Text('Tu peux retirer ton accord à tout moment avec ton code de retrait : tes enregistrements seront alors supprimés.',
                style: TextStyle(color: muted, fontSize: 13)),
            const SizedBox(height: 18),
            navyButton(onPressed: can ? _accept : null, child: Text(busy ? 'Enregistrement…' : 'Accepter et continuer')),
            const SizedBox(height: 10),
            OutlinedButton(onPressed: () => context.go('/accueil'), child: const Text('Refuser')),
          ],
        ],
      ),
    );
  }

  Widget _check(String label, bool value, ValueChanged<bool> onChanged) => CheckboxListTile(
        value: value,
        onChanged: (v) => onChanged(v ?? false),
        title: Text(label),
        controlAffinity: ListTileControlAffinity.leading,
        contentPadding: EdgeInsets.zero,
        activeColor: navy,
      );

  Widget _codeView(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Accord enregistré'), automaticallyImplyLeading: false),
        body: ListView(padding: const EdgeInsets.all(20), children: [
          const Icon(Icons.verified_user_outlined, color: green, size: 64),
          const SizedBox(height: 10),
          Text('Merci ! Garde ce code secret.', textAlign: TextAlign.center, style: Theme.of(context).textTheme.headlineSmall),
          const SizedBox(height: 8),
          const Text('Il te permet de retirer ton accord. Il ne sera plus affiché : fais-le noter par un proche ou prends une photo de l’écran.',
              textAlign: TextAlign.center, style: TextStyle(color: muted)),
          const SizedBox(height: 10),
          // Le code épelé à voix haute, pour qui ne lit pas.
          Center(
            child: SayButton(
              k: 'consent-code',
              french: 'Ton code secret est : ${withdrawalCode!.split('').where((c) => c.trim().isNotEmpty && c != '-').join(', ')}.',
              size: 60,
              label: 'Écouter le code',
            ),
          ),
          const SizedBox(height: 18),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: SelectableText(withdrawalCode!, textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800, letterSpacing: 2, color: navy)),
            ),
          ),
          const SizedBox(height: 10),
          OutlinedButton.icon(
            onPressed: () => Clipboard.setData(ClipboardData(text: withdrawalCode!)),
            icon: const Icon(Icons.copy),
            label: const Text('Copier le code'),
          ),
          const SizedBox(height: 10),
          FilledButton(onPressed: () => context.go(widget.next ?? '/enregistrer'), child: const Text('J’ai noté mon code, continuer')),
        ]),
      );
}
