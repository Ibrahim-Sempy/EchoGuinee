// Mon profil : sans inscription ni connexion. Le profil est lié à ce téléphone (jeton d'appareil),
// pseudonyme seulement : aucun nom, aucun numéro, aucun mot de passe. Tout est facultatif et modifiable.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../data/api.dart';
import '../data/session.dart';
import '../ui/pseudonym.dart';
import '../ui/say.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';

const _genders = [
  ('F', 'Femme', Icons.woman_rounded),
  ('M', 'Homme', Icons.man_rounded),
  ('X', 'Autre', Icons.person_rounded),
  ('', 'Je préfère ne pas dire', Icons.visibility_off_rounded),
];
const profileGuideFr = 'Ici, ton profil. Pas de nom, pas de numéro, pas de mot de passe. '
    'Touche l’image qui te correspond : femme ou homme. Puis ton âge, puis ta région. Tout est facultatif. '
    'Ensuite, appuie sur le bouton orange en bas.';
const _ages = ['18-29', '30-49', '50-64', '65+'];
const _regions = ['Conakry', 'Boké', 'Kindia', 'Mamou', 'Labé', 'Faranah', 'Kankan', 'Nzérékoré', 'Hors de Guinée'];

class ProfileScreen extends ConsumerStatefulWidget {
  const ProfileScreen({super.key, this.next});
  final String? next;

  @override
  ConsumerState<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends ConsumerState<ProfileScreen> {
  String gender = '';
  String age = '';
  String region = '';
  bool busy = false;
  bool offline = false;
  String? error;
  Map<String, dynamic>? progress;
  late final bool editing = ref.read(sessionProvider).hasProfile;

  @override
  void initState() {
    super.initState();
    final n = ref.read(sessionProvider.notifier);
    _apply(n.cachedObj('speaker'));
    progress = n.cachedObj('progress');
    if (editing) _refresh();
  }

  void _apply(Map<String, dynamic>? sp) {
    if (sp == null) return;
    gender = (sp['gender'] as String?) ?? '';
    age = (sp['age_band'] as String?) ?? '';
    region = (sp['region'] as String?) ?? '';
    if (!_regions.contains(region)) region = '';
  }

  Future<void> _refresh() async {
    final n = ref.read(sessionProvider.notifier);
    try {
      final (sp, off) = await n.getOrCached('/me/speaker', 'speaker');
      final (pr, _) = await n.getOrCached('/me/progress', 'progress');
      await n.refreshPseudonym();
      if (!mounted) return;
      setState(() {
        _apply(sp);
        progress = pr ?? progress;
        offline = off;
      });
    } on ApiException {
      // fiche absente côté serveur : on garde l'affichage local
    }
  }

  Future<void> _save() async {
    setState(() {
      busy = true;
      error = null;
    });
    final n = ref.read(sessionProvider.notifier);
    final body = {
      'gender': gender.isEmpty ? null : gender,
      'age_band': age.isEmpty ? null : age,
      'region': region.isEmpty ? null : region,
      'mother_language': ref.read(sessionProvider).lang,
    };
    var kept = false; // gardé sur le téléphone, envoyé au retour du réseau
    try {
      if (ref.read(sessionProvider).pendingSpeaker) {
        await n.saveSpeakerOffline(body); // déjà en attente : on met à jour la version gardée
        kept = true;
      } else {
        try {
          await n.ensureDevice();
          final sp = (await ref.read(sessionProvider).api().send('PUT', '/me/speaker', body) as Map).cast<String, dynamic>();
          await n.cacheObj('speaker', sp);
          await n.setSpeaker(sp['code'] as String);
        } on ApiException catch (e) {
          if (e.status != 0) rethrow;
          await n.saveSpeakerOffline(body); // pas de réseau : rien n'est bloqué
          kept = true;
        }
      }
      if (!mounted) return;
      if (kept) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Fiche gardée sur le téléphone : elle sera envoyée quand le réseau revient.')));
      }
      if (editing) {
        if (!kept) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Profil enregistré.')));
        if (widget.next == null && context.canPop()) {
          context.pop();
        } else {
          context.go(widget.next ?? '/accueil');
        }
      } else {
        context.go(widget.next ?? '/consentement');
      }
    } on ApiException catch (e) {
      setState(() => error = e.message);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(sessionProvider);
    final pr = progress;
    return Scaffold(
      appBar: AppBar(title: Text(editing ? 'Mon profil' : 'Ma fiche de voix')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          if (editing) ...[
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Row(children: [
                  CircleAvatar(
                    radius: 28,
                    backgroundColor: orange,
                    child: Text((s.pseudonym ?? '?').substring(0, 1).toUpperCase(),
                        style: const TextStyle(color: Colors.white, fontSize: 24, fontWeight: FontWeight.w800)),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(s.pseudonym ?? 'Sans pseudonyme', key: const ValueKey('profil-pseudo'),
                          style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: navy)),
                      const SizedBox(height: 2),
                      Text(
                        pr == null
                            ? 'Langue : ${s.langName ?? s.lang ?? '—'}'
                            : 'Niveau ${pr['level']} · ${pr['xp']} XP · ${pr['coins']} pièces\n'
                                '${pr['validated_recordings']} voix validée${(pr['validated_recordings'] as int) > 1 ? 's' : ''} · langue : ${s.langName ?? s.lang ?? '—'}',
                        style: const TextStyle(color: muted, fontSize: 13),
                      ),
                    ]),
                  ),
                ]),
              ),
            ),
            const SizedBox(height: 8),
            const PseudonymTile(),
            if (offline) const Padding(padding: EdgeInsets.only(top: 8), child: Notice('Hors connexion : profil affiché tel qu’enregistré sur ce téléphone.')),
            sectionGap,
          ],
          Row(children: [
            const SayButton(k: 'profile', french: profileGuideFr, size: 56),
            const SizedBox(width: 12),
            const Expanded(
              child: Row(children: [
                Icon(Icons.lock_rounded, color: green, size: 28),
                SizedBox(width: 8),
                Expanded(child: Text('Pas de nom, pas de numéro, pas de mot de passe.', style: TextStyle(color: navy, fontWeight: FontWeight.w600))),
              ]),
            ),
          ]),
          sectionGap,
          Text('Je suis', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          GridView.count(
            crossAxisCount: 4,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            crossAxisSpacing: 8,
            childAspectRatio: .78,
            children: [
              for (final (v, l, icon) in _genders)
                _Pick(icon: icon, label: l, selected: gender == v, onTap: () => setState(() => gender = v)),
            ],
          ),
          sectionGap,
          Text('Mon âge', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          GridView.count(
            crossAxisCount: 4,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            crossAxisSpacing: 8,
            childAspectRatio: .9,
            children: [
              for (final a in _ages)
                _Pick(
                  big: a.replaceAll('-', '–'),
                  label: '${a.replaceAll('-', ' à ')} ans',
                  selected: age == a,
                  onTap: () => setState(() => age = age == a ? '' : a),
                ),
            ],
          ),
          const SizedBox(height: 6),
          const Row(children: [
            Icon(Icons.block_rounded, color: red, size: 20),
            SizedBox(width: 6),
            Expanded(child: Text('Moins de 18 ans : pas de voix.', style: TextStyle(color: muted, fontSize: 13))),
          ]),
          sectionGap,
          Text('Ma région', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          DropdownButtonFormField<String>(
            key: ValueKey('region-$region'),
            initialValue: region,
            items: [
              const DropdownMenuItem(value: '', child: Text('Je préfère ne pas dire')),
              for (final r in _regions) DropdownMenuItem(value: r, child: Text(r)),
            ],
            onChanged: (v) => setState(() => region = v ?? ''),
          ),
          const SizedBox(height: 22),
          if (error != null) ...[Notice(error!, error: true), const SizedBox(height: 12)],
          FilledButton.icon(
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(62), textStyle: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            onPressed: busy ? null : _save,
            icon: Icon(editing ? Icons.check_rounded : Icons.arrow_forward_rounded, size: 28),
            label: Text(busy ? 'Enregistrement…' : (editing ? 'Enregistrer mon profil' : 'Continuer')),
          ),
          if (editing) ...[
            sectionGap,
            Text('Mes données', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 6),
            Text('Code locuteur : ${s.speakerCode ?? (s.pendingSpeaker ? 'attribué au retour du réseau' : '—')}',
                style: const TextStyle(color: muted)),
            const SizedBox(height: 4),
            const Text(
              'Pour retirer ton accord et supprimer tes voix, utilise ton code de retrait dans les réglages. '
              'Garde ce code : sans compte, c’est lui qui prouve que les voix sont les tiennes.',
              style: TextStyle(color: muted, fontSize: 13),
            ),
            TextButton.icon(
              onPressed: () => context.push('/reglages'),
              icon: const Icon(Icons.settings_outlined, size: 18),
              label: const Text('Ouvrir les réglages'),
            ),
          ],
        ],
      ),
    );
  }
}

/// Choix en image : grosse icône (ou gros chiffre) + un mot. Bordure orange quand c'est choisi.
class _Pick extends StatelessWidget {
  const _Pick({this.icon, this.big, required this.label, required this.selected, required this.onTap});
  final IconData? icon;
  final String? big;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
        selected: selected,
        button: true,
        label: label,
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(
              color: selected ? orange.withValues(alpha: .1) : Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: selected ? orange : line, width: selected ? 2.5 : 1.5),
            ),
            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              if (icon != null) Icon(icon, size: 40, color: selected ? orange : navy),
              if (big != null)
                FittedBox(child: Text(big!, style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: selected ? orange : navy))),
              const SizedBox(height: 4),
              Text(label, textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 11.5, color: navy, fontWeight: FontWeight.w600)),
            ]),
          ),
        ),
      );
}
