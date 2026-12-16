import 'linguistics.dart';

/// Un segment traduit : source, cible choisie, autres variantes collectées.
class Piece {
  final String source;
  final String? target;
  final List<String> alternatives;
  const Piece(this.source, this.target, [this.alternatives = const []]);
  bool get found => target != null;
  bool get ambiguous => alternatives.length > 1;
}

class Translation {
  final List<Piece> pieces;
  const Translation(this.pieces);

  /// Mots absents du lexique collecté. Rien n'est jamais inventé.
  List<String> get missing => [
    for (final p in pieces)
      if (!p.found) p.source,
  ];
  bool get complete => pieces.isNotEmpty && missing.isEmpty;

  /// Phrase de sortie, seulement si tous les mots sont connus.
  String? get text => complete ? pieces.map((p) => p.target).join(' ') : null;

  /// Aperçu, avec « … » à la place des mots manquants.
  String get preview => pieces.map((p) => p.target ?? '…').join(' ');
}

/// Traduction mot à mot à partir des paires déjà collectées et validées.
/// Ni grammaire ni devinette : un mot inconnu reste signalé comme manquant.
class Lexicon {
  final LanguageProfile profile;
  final Map<String, Map<String, int>> _toLocal = {};
  final Map<String, Map<String, int>> _toFrench = {};
  int _longestFr = 1, _longestLocal = 1;

  Lexicon(Iterable<Entry> rows, String language, this.profile) {
    for (final r in rows) {
      if (r['lang'] != language ||
          r['validated'] != true ||
          r['legacy'] == true) {
        continue;
      }
      final fr = r['fr'], local = r['text'];
      if (fr is! String || local is! String || fr.isEmpty || local.isEmpty) {
        continue;
      }
      final fk = _frKey(fr), lk = _localKey(local);
      if (fk.isEmpty || lk.isEmpty) continue;
      final a = (_toLocal[fk] ??= {});
      a[keyOf(local)] = (a[keyOf(local)] ?? 0) + 1;
      final b = (_toFrench[lk] ??= {});
      b[keyOf(fr)] = (b[keyOf(fr)] ?? 0) + 1;
      _longestFr = _max(_longestFr, fk.split(' ').length);
      _longestLocal = _max(_longestLocal, lk.split(' ').length);
    }
  }

  static int _max(int a, int b) => a > b ? a : b;
  static final _fr = LanguageProfile({});
  String _frKey(String s) => _fr.words(frenchKey(s)).join(' ');
  String _localKey(String s) =>
      profile.words(profile.canonical(s)).join(' ').toLowerCase();

  int get size => _toLocal.length;

  List<String> _ranked(Map<String, int> m) =>
      (m.keys.toList()..sort((a, b) => m[b]!.compareTo(m[a]!)));

  Translation _run(
    List<String> tokens,
    Map<String, Map<String, int>> index,
    int longest,
    String Function(String) key,
  ) {
    final pieces = <Piece>[];
    for (int i = 0; i < tokens.length;) {
      var size = i + longest < tokens.length ? longest : tokens.length - i;
      for (; size >= 1; size--) {
        final part = tokens.sublist(i, i + size).join(' ');
        final hit = index[key(part)];
        if (hit != null) {
          final all = _ranked(hit);
          pieces.add(Piece(part, all.first, all));
          break;
        }
        if (size == 1) pieces.add(Piece(part, null));
      }
      i += size < 1 ? 1 : size;
    }
    return Translation(pieces);
  }

  /// Phrase française → langue locale.
  Translation toLocal(String french) =>
      _run(_fr.words(french), _toLocal, _longestFr, _frKey);

  /// Phrase locale → français (le sens retrouvé).
  Translation toFrench(String local) => _run(
    profile.words(profile.normalize(local)),
    _toFrench,
    _longestLocal,
    _localKey,
  );

  /// Français → local → français : montre le sens que retrouvera le lecteur
  /// et si l'aller-retour est fidèle.
  ({Translation local, Translation back, bool faithful}) roundTrip(
    String french,
  ) {
    final local = toLocal(french);
    final back = local.complete ? toFrench(local.text!) : const Translation([]);
    final faithful =
        back.complete &&
        _frKey(back.text!) == _fr.words(frenchKey(french)).join(' ');
    return (local: local, back: back, faithful: faithful);
  }
}
