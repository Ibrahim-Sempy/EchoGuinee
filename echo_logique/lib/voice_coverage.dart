import 'local.dart';

/// Nombre de voix distinctes visées par mot de référence.
int voiceTarget = 5;

bool _usableVoice(Entry r) =>
    r['legacy'] != true &&
    r['sha'] != null &&
    r['speaker'] != null &&
    (r['audioValidated'] == true || r['voiceChecked'] == true);

/// Variante de prononciation (ton, sens) d'une prise. Une prise sans choix
/// explicite du locuteur forme sa propre variante : on ne fusionne jamais
/// deux prononciations sans confirmation. Aucune détection automatique.
String variantOf(Entry r) =>
    '${r['variant'] ?? r['id'] ?? identityHashCode(r)}';

Iterable<Entry> _usable(Local db, String referenceId, String? lang) {
  final l = lang ?? db.data['lang'];
  return db.rows.where(
    (r) => r['referenceId'] == referenceId && r['lang'] == l && _usableVoice(r),
  );
}

/// Locuteurs distincts d'une variante (ou de toutes si [variant] est null).
Set<String> voiceSpeakers(
  Local db,
  String referenceId, [
  String? lang,
  String? variant,
]) => {
  for (final r in _usable(db, referenceId, lang))
    if (variant == null || variantOf(r) == variant) r['speaker'] as String,
};

/// Nombre de voix distinctes par variante confirmée.
Map<String, int> variantCounts(Local db, String referenceId, [String? lang]) {
  final by = <String, Set<String>>{};
  for (final r in _usable(db, referenceId, lang)) {
    by.putIfAbsent(variantOf(r), () => {}).add(r['speaker'] as String);
  }
  return {for (final e in by.entries) e.key: e.value.length};
}

/// Voix de la variante la moins couverte (0 sans prise).
int voiceCount(Local db, String referenceId, [String? lang]) {
  final c = variantCounts(db, referenceId, lang).values;
  return c.isEmpty ? 0 : c.reduce((a, b) => a < b ? a : b);
}

/// Ce locuteur n'a pas de prise sur ce mot (ou sur cette variante).
bool needsMyVoice(
  Local db,
  String referenceId, [
  String? lang,
  String? variant,
]) {
  final l = lang ?? db.data['lang'];
  return !db.rows.any(
    (r) =>
        r['referenceId'] == referenceId &&
        r['lang'] == l &&
        r['speaker'] == db.data['speaker'] &&
        r['legacy'] != true &&
        r['sha'] != null &&
        (variant == null || variantOf(r) == variant),
  );
}

/// Une prise par variante d'autres locuteurs, pour « même prononciation ? ».
List<Entry> variantSamples(Local db, String referenceId) {
  final seen = <String>{};
  return [
    for (final r in _usable(db, referenceId, null))
      if (r['speaker'] != db.data['speaker'] && seen.add(variantOf(r))) r,
  ];
}

/// Mots classés : d'abord ceux où ce profil n'a pas encore de prise, puis
/// par nombre de voix distinctes croissant (stable). Les mots déjà
/// enregistrés par ce profil passent en dernier, jamais proposés en premier.
List<Entry> prioritizeByVoices(Local db, Iterable<Entry> refs) {
  final indexed = [
    for (final (i, r) in refs.indexed)
      (
        i: i,
        r: r,
        mine: !needsMyVoice(db, r['id']),
        n: voiceCount(db, r['id']),
      ),
  ];
  indexed.sort((a, b) {
    if (a.mine != b.mine) return a.mine ? 1 : -1;
    final c = a.n.compareTo(b.n);
    return c != 0 ? c : a.i.compareTo(b.i);
  });
  return [for (final e in indexed) e.r];
}

/// Prochain mot à proposer : le moins couvert que ce profil n'a pas encore dit.
Entry? nextVoiceTarget(Local db, Iterable<Entry> refs, {String? exclude}) =>
    prioritizeByVoices(
      db,
      refs,
    ).where((r) => r['id'] != exclude && needsMyVoice(db, r['id'])).firstOrNull;
