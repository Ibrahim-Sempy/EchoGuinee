// Recherche dans le lexique (paires texte local ↔ français validées par un humain).
// Normalisation portée de echo_logique/lib/linguistics.dart (branche logique-echo) : NFC, espaces,
// apostrophes, minuscules. Aucune traduction n'est fabriquée : on ne renvoie que des paires existantes.
import 'package:unorm_dart/unorm_dart.dart' as unicode;

String lexKey(String text) =>
    unicode.nfc(text).replaceAll('’', "'").trim().replaceAll(RegExp(r'\s+'), ' ').toLowerCase();

/// Classement : égalité exacte, puis début du texte, puis début d'un mot, puis contenu ; en français ou en langue locale.
List<Map<String, dynamic>> searchLexicon(List<Map<String, dynamic>> entries, String query) {
  final q = lexKey(query);
  if (q.isEmpty) return entries;
  int rank(Map<String, dynamic> e) {
    var best = 99;
    for (final f in [lexKey('${e['fr']}'), lexKey('${e['local']}')]) {
      final r = f == q
          ? 0
          : f.startsWith(q)
              ? 1
              : f.split(' ').any((w) => w.startsWith(q))
                  ? 2
                  : f.contains(q)
                      ? 3
                      : 99;
      if (r < best) best = r;
    }
    return best;
  }

  final scored = [for (final (i, e) in entries.indexed) (i: i, e: e, r: rank(e))]..removeWhere((x) => x.r == 99);
  scored.sort((a, b) => a.r != b.r ? a.r.compareTo(b.r) : a.i.compareTo(b.i));
  return [for (final x in scored) x.e];
}
