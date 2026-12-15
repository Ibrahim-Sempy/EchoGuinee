// Fiche locuteur pseudonyme : aucune donnée d'identité (ni nom, ni téléphone). Tout est facultatif.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../data/api.dart';
import '../data/session.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';

const _genders = [('F', 'Femme'), ('M', 'Homme'), ('X', 'Autre'), ('', 'Je préfère ne pas dire')];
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
  String? error;

  Future<void> _save() async {
    setState(() {
      busy = true;
      error = null;
    });
    final n = ref.read(sessionProvider.notifier);
    try {
      await n.ensureDevice();
      final s = ref.read(sessionProvider);
      final sp = await s.api().send('PUT', '/me/speaker', {
        'gender': gender.isEmpty ? null : gender,
        'age_band': age.isEmpty ? null : age,
        'region': region.isEmpty ? null : region,
        'mother_language': s.lang,
      });
      await n.setSpeaker(sp['code'] as String);
      if (mounted) context.go(widget.next ?? '/consentement');
    } on ApiException catch (e) {
      setState(() => error = e.status == 0 ? 'Il faut une connexion pour créer ta fiche (une seule fois). ${e.message}' : e.message);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Ma fiche de voix')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          const Notice('Pas de nom, pas de numéro : tu restes anonyme. Ces informations aident seulement à avoir des voix variées.',
              icon: Icons.lock_outline),
          sectionGap,
          Text('Je suis', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final (v, l) in _genders)
              ChoiceChip(label: Text(l), selected: gender == v, onSelected: (_) => setState(() => gender = v),
                  labelStyle: TextStyle(color: gender == v ? Colors.white : navy, fontWeight: FontWeight.w600)),
          ]),
          sectionGap,
          Text('Mon âge', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final a in _ages)
              ChoiceChip(label: Text('${a.replaceAll('-', ' à ')} ans'), selected: age == a,
                  onSelected: (_) => setState(() => age = age == a ? '' : a),
                  labelStyle: TextStyle(color: age == a ? Colors.white : navy, fontWeight: FontWeight.w600)),
          ]),
          const SizedBox(height: 6),
          const Text('La collecte de voix est réservée aux personnes de 18 ans ou plus.', style: TextStyle(color: muted, fontSize: 13)),
          sectionGap,
          Text('Ma région', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          DropdownButtonFormField<String>(
            initialValue: region,
            items: [
              const DropdownMenuItem(value: '', child: Text('Je préfère ne pas dire')),
              for (final r in _regions) DropdownMenuItem(value: r, child: Text(r)),
            ],
            onChanged: (v) => setState(() => region = v ?? ''),
          ),
          const SizedBox(height: 22),
          if (error != null) ...[Notice(error!, error: true), const SizedBox(height: 12)],
          FilledButton(onPressed: busy ? null : _save, child: Text(busy ? 'Enregistrement…' : 'Continuer')),
        ],
      ),
    );
  }
}
