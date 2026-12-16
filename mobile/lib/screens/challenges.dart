// Défis, en trois onglets :
//  - Défis : objectifs collectifs réels (par langue et par région, agrégés et anonymes) + ma progression et mes badges ;
//  - Classement : contributeurs par XP confirmés, pseudonymes seulement, mineurs et équipe exclus (côté serveur) ;
//  - Parrainage : mon code, mes filleuls ; le parrain est récompensé à la 1re voix validée du filleul.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../data/api.dart';
import '../data/session.dart';
import '../ui/pseudonym.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';

class ChallengesScreen extends ConsumerStatefulWidget {
  const ChallengesScreen({super.key});

  @override
  ConsumerState<ChallengesScreen> createState() => _ChallengesScreenState();
}

class _ChallengesScreenState extends ConsumerState<ChallengesScreen> {
  Map<String, dynamic>? c;
  Map<String, dynamic>? prog;
  Map<String, dynamic>? board;
  Map<String, dynamic>? referral;
  String? error, refError, refOk;
  bool offline = false;
  DateTime? offlineAt;
  bool sending = false;
  final codeCtl = TextEditingController();

  @override
  void dispose() {
    codeCtl.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final n = ref.read(sessionProvider.notifier);
    setState(() => error = null);
    // En ligne : à jour ; hors connexion : dernières données gardées sur le téléphone.
    var off = false;
    try {
      await n.ensureDevice();
    } on ApiException {
      off = true;
    }
    for (final (path, key, set) in [
      ('/community/stats', 'community', (Map<String, dynamic> m) => c = m),
      if (!off || ref.read(sessionProvider).token != null) ...[
        ('/me/progress', 'progress', (Map<String, dynamic> m) => prog = m),
        ('/leaderboard', 'leaderboard', (Map<String, dynamic> m) => board = m),
        ('/me/referral', 'referral', (Map<String, dynamic> m) => referral = m),
      ],
    ]) {
      try {
        final (r, o) = await n.getOrCached(path, key);
        off = off || o;
        if (r != null && mounted) setState(() => set(r));
      } on ApiException {
        // section facultative (serveur plus ancien, par exemple)
      }
    }
    if (!mounted) return;
    final at = n.cachedAt('community');
    setState(() {
      offline = off;
      if (off && c == null) error = 'Hors connexion : ouvre les Défis une fois avec du réseau pour les garder sur ton téléphone.';
      offlineAt = at;
    });
  }


  Future<void> _sendCode() async {
    final code = codeCtl.text.trim();
    if (code.isEmpty) return;
    setState(() {
      sending = true;
      refError = null;
      refOk = null;
    });
    try {
      final r = await ref.read(sessionProvider).api().send('POST', '/me/referral', {'code': code});
      setState(() {
        referral = (r as Map).cast<String, dynamic>();
        refOk = 'Merci ! ${referral!['sponsor']} est ton parrain.';
      });
    } on ApiException catch (e) {
      setState(() => refError = e.message);
    } finally {
      if (mounted) setState(() => sending = false);
    }
  }

  double _pct(num a, num b) => (a / (b == 0 ? 1 : b)).clamp(0, 1).toDouble();

  @override
  Widget build(BuildContext context) {
    final lang = ref.watch(sessionProvider).lang;
    final langs = (c?['languages'] as List?)?.cast<Map>() ?? const [];
    final mine = langs.where((l) => l['iso_code'] == lang).firstOrNull;
    Widget tab(List<Widget> children) => RefreshIndicator(
          onRefresh: _load,
          child: ListView(padding: const EdgeInsets.all(20), children: [
            if (error != null) ...[Notice(error!, error: true), const SizedBox(height: 10)],
            if (offline && c != null) ...[
              Notice('Hors connexion : données du ${offlineAt == null ? '—' : '${offlineAt!.day.toString().padLeft(2, '0')}/${offlineAt!.month.toString().padLeft(2, '0')} à ${offlineAt!.hour}h${offlineAt!.minute.toString().padLeft(2, '0')}'}. Tire vers le bas pour actualiser.'),
              const SizedBox(height: 10),
            ],
            if (c == null && error == null) const Center(child: Padding(padding: EdgeInsets.all(30), child: CircularProgressIndicator())),
            ...children,
          ]),
        );
    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Défis'),
          bottom: const TabBar(
            labelColor: orange,
            indicatorColor: orange,
            unselectedLabelColor: muted,
            labelStyle: TextStyle(fontWeight: FontWeight.w800),
            tabs: [
              Tab(icon: Icon(Icons.flag_outlined), text: 'Défis'),
              Tab(icon: Icon(Icons.leaderboard_outlined), text: 'Classement'),
              Tab(icon: Icon(Icons.group_add_outlined), text: 'Parrainage'),
            ],
          ),
        ),
        body: TabBarView(children: [
          tab([
            if (mine != null) _myLanguage(mine),
            if (prog != null) ...[sectionGap, _progress(prog!)],
            if (c != null) ...[sectionGap, _allLanguages(c!, langs), sectionGap, _regions(c!)],
            sectionGap,
            const Notice('Bientôt : défis des écoles, quartiers et communes. '
                'Les mineurs n’apparaissent jamais dans un classement public.'),
          ]),
          tab([if (board != null) _leaderboard(board!) else if (c != null) const Notice('Classement indisponible : mets à jour le serveur.')]),
          tab([if (referral != null) ..._referral(referral!) else if (c != null) const Notice('Parrainage indisponible : mets à jour le serveur.')]),
        ]),
      ),
    );
  }

  Widget _leaderboard(Map<String, dynamic> b) {
    final top = (b['top'] as List).cast<Map>();
    final me = b['me'] as Map?;
    final inTop = top.any((r) => r['me'] == true);
    Widget row(Map r) {
      final rank = r['rank'] as int, isMe = r['me'] == true;
      return Container(
        margin: const EdgeInsets.only(bottom: 6),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: isMe ? orange.withValues(alpha: .08) : Colors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: isMe ? orange : line, width: isMe ? 2 : 1),
        ),
        child: Row(children: [
          Container(
            width: 34,
            height: 34,
            alignment: Alignment.center,
            decoration: BoxDecoration(shape: BoxShape.circle, color: rank <= 3 ? navy : light),
            child: Text('$rank', style: TextStyle(fontWeight: FontWeight.w800, color: rank <= 3 ? Colors.white : navy)),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(isMe ? '${r['pseudonym']} (moi)' : '${r['pseudonym']}',
                style: const TextStyle(fontWeight: FontWeight.w700, color: navy, fontSize: 15)),
          ),
          Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text('${r['xp']} XP', style: const TextStyle(fontWeight: FontWeight.w800, color: navy)),
            Text('Niveau ${r['level']}', style: const TextStyle(color: muted, fontSize: 12)),
          ]),
        ]),
      );
    }

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const Text('Classement des contributeurs', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: navy)),
      Text('${b['total']} contributeur${(b['total'] as int) > 1 ? 's' : ''} classé${(b['total'] as int) > 1 ? 's' : ''} · seuls les points validés comptent',
          style: const TextStyle(color: muted, fontSize: 13)),
      const SizedBox(height: 12),
      if (top.isEmpty) const Notice('Personne n’est encore classé : le classement démarre à la première contribution validée.'),
      for (final r in top) row(r),
      if (me != null && !inTop) ...[const Center(child: Text('…', style: TextStyle(color: muted))), row(me)],
      if (me == null && b['note'] == null && top.isNotEmpty)
        const Padding(padding: EdgeInsets.only(top: 6), child: Text('Tu apparaîtras ici dès ta première contribution validée.', style: TextStyle(color: muted))),
      if (b['note'] != null) ...[const SizedBox(height: 8), Notice('${b['note']}')],
      const SizedBox(height: 12),
      const Text('Seul ton pseudonyme aléatoire est affiché : jamais ton nom, ton âge, ta région ni ta voix. '
          'Les mineurs et les comptes de l’équipe ne sont pas classés.', style: TextStyle(color: muted, fontSize: 12.5)),
    ]);
  }

  List<Widget> _referral(Map<String, dynamic> r) {
    final code = '${r['code']}';
    return [
      Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(color: navy, borderRadius: BorderRadius.circular(16)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Text('MON CODE DE PARRAINAGE', style: TextStyle(color: Color(0xFFFFB35C), fontWeight: FontWeight.w700, letterSpacing: 1, fontSize: 12)),
          const SizedBox(height: 6),
          SelectableText(code, style: const TextStyle(color: Colors.white, fontSize: 30, fontWeight: FontWeight.w800, letterSpacing: 3)),
          const SizedBox(height: 6),
          Text('Invite un proche : tu gagnes ${r['reward_xp']} XP et ${r['reward_coins']} EchoCoins quand sa première voix est validée.',
              style: const TextStyle(color: Colors.white)),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(
                  text: 'Rejoins EchoGuinée et prête ta voix à nos langues ! Mon code de parrainage : $code'));
              if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Invitation copiée : colle-la dans un message.')));
              }
            },
            icon: const Icon(Icons.copy_rounded),
            label: const Text('Copier mon invitation'),
          ),
          TextButton.icon(
            style: TextButton.styleFrom(foregroundColor: Colors.white),
            onPressed: () async {
              await showPseudonymSheet(context);
              _load();
            },
            icon: const Icon(Icons.edit_outlined, size: 18),
            label: const Text('Personnaliser mon code (= mon pseudonyme)'),
          ),
        ]),
      ),
      sectionGap,
      Row(children: [
        for (final (v, l) in [(r['invited'], 'invité(s)'), (r['confirmed'], 'voix validée(s)'), (r['xp_earned'], 'XP gagnés')]) ...[
          Expanded(
            child: Card(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 8),
                child: Column(children: [
                  Text('$v', style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: navy)),
                  Text(l, textAlign: TextAlign.center, style: const TextStyle(color: muted, fontSize: 12)),
                ]),
              ),
            ),
          ),
        ],
      ]),
      sectionGap,
      Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Text('On m’a invité', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: navy)),
            const SizedBox(height: 6),
            if (r['sponsor'] != null)
              Text('Ton parrain : ${r['sponsor']}', style: const TextStyle(fontWeight: FontWeight.w700))
            else ...[
              Text('${r['rule']}', style: const TextStyle(color: muted)),
              const SizedBox(height: 10),
              TextField(
                controller: codeCtl,
                textCapitalization: TextCapitalization.characters,
                decoration: const InputDecoration(labelText: 'Code de mon parrain', hintText: 'Ex. UAB12CD'),
              ),
              const SizedBox(height: 10),
              FilledButton(onPressed: sending ? null : _sendCode, child: const Text('Valider le code')),
            ],
            if (refError != null) ...[const SizedBox(height: 10), Notice(refError!, error: true)],
            if (refOk != null) ...[const SizedBox(height: 10), Notice(refOk!, success: true)],
          ]),
        ),
      ),
      const SizedBox(height: 12),
      const Text('Un seul parrain par personne, pas de parrainage de soi-même. La récompense arrive seulement après validation '
          'd’une vraie voix : inviter ne rapporte rien tant que personne ne contribue.', style: TextStyle(color: muted, fontSize: 12.5)),
    ];
  }

  Widget _bar(double v, {Color bg = line, double h = 8}) => ClipRRect(
        borderRadius: BorderRadius.circular(h),
        child: LinearProgressIndicator(value: v, minHeight: h, backgroundColor: bg, color: orange),
      );

  Widget _myLanguage(Map l) {
    final v = l['validated'] as int, t = l['target'] as int;
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(color: navy, borderRadius: BorderRadius.circular(16)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Text('DÉFI DE TA LANGUE', style: TextStyle(color: Color(0xFFFFB35C), fontWeight: FontWeight.w700, letterSpacing: 1, fontSize: 12)),
        const SizedBox(height: 6),
        Text('$t phrases validées en ${l['name']}', style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w800)),
        const SizedBox(height: 12),
        _bar(_pct(v, t), bg: const Color(0xFF22385A), h: 10),
        const SizedBox(height: 8),
        Row(children: [
          Text('$v validée${v > 1 ? 's' : ''}', style: const TextStyle(color: Colors.white)),
          const Spacer(),
          Text('${(_pct(v, t) * 100).round()} %', style: const TextStyle(color: Colors.white)),
        ]),
        const SizedBox(height: 14),
        FilledButton.icon(
          onPressed: () => context.push('/enregistrer?mode=guided'),
          icon: const Icon(Icons.mic_rounded),
          label: const Text('J’ajoute ma voix'),
        ),
      ]),
    );
  }

  Widget _progress(Map<String, dynamic> p) {
    final badges = (p['badges'] as List).cast<Map>();
    final xp = p['xp'] as int, next = p['next_level_xp'] as int, level = p['level'] as int, pending = p['xp_pending'] as int;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('Mon niveau', style: TextStyle(color: muted, fontSize: 13)),
              Text('Niveau $level', style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: navy)),
            ]),
            const Spacer(),
            Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Text('$xp XP', style: const TextStyle(fontWeight: FontWeight.w800, color: navy)),
              Text('${p['coins']} EchoCoins', style: const TextStyle(color: muted, fontSize: 13)),
            ]),
          ]),
          const SizedBox(height: 10),
          _bar(_pct(xp, next)),
          const SizedBox(height: 6),
          Text('${(next - xp).clamp(0, next)} XP avant le niveau ${level + 1}${pending > 0 ? ' · $pending XP en attente de validation' : ''}',
              style: const TextStyle(color: muted, fontSize: 13)),
          const SizedBox(height: 12),
          GridView.count(
            crossAxisCount: 3,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            mainAxisSpacing: 8,
            crossAxisSpacing: 8,
            childAspectRatio: .78,
            children: [
              for (final b in badges)
                Opacity(
                  opacity: b['earned'] == true ? 1 : .45,
                  child: Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(borderRadius: BorderRadius.circular(12), border: Border.all(color: line)),
                    child: Column(children: [
                      Icon(Icons.emoji_events_outlined, color: b['earned'] == true ? orange : muted, size: 28),
                      const SizedBox(height: 4),
                      Text('${b['name']}', textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5)),
                      const SizedBox(height: 2),
                      Text('${b['description']}', textAlign: TextAlign.center, maxLines: 3, overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: muted, fontSize: 11)),
                    ]),
                  ),
                ),
            ],
          ),
        ]),
      ),
    );
  }

  Widget _allLanguages(Map<String, dynamic> c, List<Map> langs) => Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Text('Toutes les langues', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: navy)),
            Text('Objectif national : ${c['total_validated']} / ${c['national_target']} phrases validées', style: const TextStyle(color: muted, fontSize: 13)),
            const SizedBox(height: 10),
            for (final l in langs.where((l) => l['open'] == true))
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 5),
                child: Row(children: [
                  SizedBox(width: 96, child: Text('${l['name']}', overflow: TextOverflow.ellipsis)),
                  Expanded(child: _bar(_pct(l['validated'] as int, l['target'] as int))),
                  SizedBox(width: 64, child: Text('${l['validated']}/${l['target']}', textAlign: TextAlign.right, style: const TextStyle(fontSize: 12))),
                ]),
              ),
          ]),
        ),
      );

  Widget _regions(Map<String, dynamic> c) {
    final regions = (c['regions'] as List).cast<Map>();
    final k = c['k_anonymity'];
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Text('Défi des régions', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: navy)),
          const SizedBox(height: 8),
          if (regions.isEmpty)
            Text('Le classement apparaîtra dès qu’une région comptera au moins $k locuteurs validés.', style: const TextStyle(color: muted)),
          for (final (i, r) in regions.indexed)
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text('${i + 1}. ${r['region']}', style: const TextStyle(fontWeight: FontWeight.w700)),
              trailing: Text('${r['validated']} phrases'),
            ),
          const SizedBox(height: 6),
          Text('Classement collectif uniquement : aucune personne n’y apparaît. Une région n’est affichée qu’à partir de $k locuteurs, '
              'pour qu’on ne puisse reconnaître personne.', style: const TextStyle(color: muted, fontSize: 12.5)),
        ]),
      ),
    );
  }
}
