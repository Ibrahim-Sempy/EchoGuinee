// Consentement éclairé, granulaire (usages au choix) et traçable (version du texte, code de retrait).
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:uuid/uuid.dart';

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

/// Publication ouverte sous CC BY 4.0 : toujours une case à part, jamais cochée d'avance.
const publicUse = 'public_cc_by';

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

  bool offline = false; // accord gardé sur le téléphone, envoyé au retour du réseau

  Future<void> _load() async {
    setState(() => error = null);
    final n = ref.read(sessionProvider.notifier);
    try {
      final d = (await ref.read(sessionProvider).api().get('/consent/current') as Map).cast<String, dynamic>();
      await n.cacheObj('consent.doc', d);
      if (mounted) setState(() => doc = d);
    } on ApiException catch (e) {
      // Hors connexion : le texte gardé sur le téléphone (embarqué dans l'application ou déjà reçu).
      final kept = n.cachedObj('consent.doc');
      if (mounted) setState(() => kept != null ? doc = kept : error = 'Texte du consentement indisponible. ${e.message}');
    }
  }

  /// Code de retrait créé sur le téléphone (même format que le serveur), pour fonctionner sans réseau.
  static String _newCode() {
    final r = Random.secure();
    return List.generate(3, (_) => r.nextInt(10000).toString().padLeft(4, '0')).join('-');
  }

  Future<void> _accept() async {
    setState(() {
      busy = true;
      error = null;
    });
    final n = ref.read(sessionProvider.notifier);
    // Identifiant et code créés ici : le même accord peut être envoyé maintenant ou plus tard, sans doublon.
    final body = <String, dynamic>{
      'id': const Uuid().v4(),
      'document_version': doc!['version'],
      'uses': uses.toList(),
      'adult_confirmed': adult,
      'method': 'checkbox',
      'client': 'mobile',
      'withdrawal_code': _newCode(),
      'client_granted_at': DateTime.now().toUtc().toIso8601String(),
    };
    try {
      if (ref.read(sessionProvider).pendingSpeaker) throw ApiException(0, 'fiche pas encore envoyée');
      final c = await ref.read(sessionProvider).api().send('POST', '/consents', body);
      await n.setConsent(c['id'] as String, (c['uses'] as List).cast<String>());
      setState(() => withdrawalCode = body['withdrawal_code'] as String);
    } on ApiException catch (e) {
      if (e.status == 0) {
        await n.saveConsentOffline({...body, 'given_offline': true});
        setState(() {
          offline = true;
          withdrawalCode = body['withdrawal_code'] as String;
        });
        return;
      }
      setState(() => error = e.message);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (withdrawalCode != null) return _codeView(context);
    // Au moins un usage de base ; la publication ouverte (CC BY 4.0) ne suffit pas seule et reste facultative.
    final can = doc != null && voluntary && adult && uses.any((u) => u != publicUse) && !busy;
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
            const SizedBox(height: 8),
            Text('Publication ouverte (facultatif)', style: Theme.of(context).textTheme.titleMedium),
            _check('J’accepte que mes voix validées soient publiées pour tout le monde, sous licence CC BY 4.0.',
                uses.contains(publicUse), (v) => setState(() => v ? uses.add(publicUse) : uses.remove(publicUse))),
            const Text('Sans cette case, ta voix n’est jamais redistribuée publiquement. Une copie publiée ne peut plus être rappelée.',
                style: TextStyle(color: muted, fontSize: 13)),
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
          if (offline) ...[
            const SizedBox(height: 8),
            const Notice('Sans réseau : ton accord est gardé sur ce téléphone. Il sera envoyé tout seul quand le réseau revient, '
                'avec tes enregistrements.'),
          ],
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
