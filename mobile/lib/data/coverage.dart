// Couverture des voix (porté de echo_logique/lib/voice_coverage.dart, branche logique-echo) :
// proposer d'abord les phrases que je n'ai pas encore dites, puis celles qui ont le moins de voix
// distinctes. Le jeu de données reste ainsi équilibré entre les phrases de référence.
import 'dart:convert';

import 'db.dart';

/// Ordre stable : d'abord mes phrases pas encore dites, puis par nombre de voix croissant, puis ordre d'origine.
List<T> prioritizeByVoices<T>(List<T> prompts, int Function(T) idOf, Map<int, int> voices, Set<int> mine) {
  final indexed = [for (final (i, p) in prompts.indexed) (i: i, p: p, mine: mine.contains(idOf(p)), n: voices[idOf(p)] ?? 0)];
  indexed.sort((a, b) {
    if (a.mine != b.mine) return a.mine ? 1 : -1;
    final c = a.n.compareTo(b.n);
    return c != 0 ? c : a.i.compareTo(b.i);
  });
  return [for (final e in indexed) e.p];
}

/// Consignes déjà enregistrées sur ce téléphone dans cette langue (même hors connexion, même pas encore envoyées).
Set<int> localPromptIds(Iterable<OutboxItem> items, String lang) => {
      for (final it in items)
        if (it.kind == 'recording')
          if (jsonDecode(it.metaJson) case {'language': final String l, 'prompt_id': final int id} when l == lang) id,
    };

/// Lit la réponse de /prompts/coverage : ({id: voix}, {mes ids}).
(Map<int, int>, Set<int>) readCoverage(Map<String, dynamic>? r) => (
      {for (final e in ((r?['voices'] as Map?) ?? const {}).entries) int.parse('${e.key}'): (e.value as num).toInt()},
      {for (final id in ((r?['mine'] as List?) ?? const [])) (id as num).toInt()},
    );
