import 'dart:convert';

import 'export_checks.dart';

const appVersion = '1.0.0+1';

/// Statistiques d'export. Entrées : prises retenues (avec 'split', 'type',
/// 'duration', 'lang', 'speaker', 'game', 'fr') et prises exclues.
Map<String, dynamic> buildStats(
  List<Map<String, dynamic>> takes,
  List<Exclusion> excluded, {
  DateTime? at,
}) {
  Map<String, dynamic> group(String Function(Map<String, dynamic>) key) {
    final out = <String, Map<String, dynamic>>{};
    final voices = <String, Set<String>>{};
    for (final t in takes) {
      final k = key(t);
      final g = out.putIfAbsent(k, () => {'prises': 0, 'secondes': 0.0});
      g['prises'] = g['prises'] + 1;
      g['secondes'] =
          ((g['secondes'] + (t['duration'] ?? 0)) * 100).round() / 100;
      voices.putIfAbsent(k, () => {}).add(speakerHash('${t['speaker']}'));
    }
    for (final k in out.keys) {
      out[k]!['locuteurs'] = voices[k]!.length;
    }
    return out;
  }

  final words = <String, Map<String, dynamic>>{};
  for (final t in takes) {
    final k = '${t['lang']}|${t['fr']}';
    final w = words.putIfAbsent(
      k,
      () => {
        'langue': t['lang'],
        'fr': t['fr'],
        'type': t['type'],
        'prises': 0,
        '_v': <String>{},
        '_var': <String, Set<String>>{},
      },
    );
    w['prises'] = w['prises'] + 1;
    (w['_v'] as Set<String>).add(speakerHash('${t['speaker']}'));
    if (t['variant'] != null) {
      (w['_var'] as Map<String, Set<String>>)
          .putIfAbsent('${t['variant']}', () => {})
          .add(speakerHash('${t['speaker']}'));
    }
  }
  final perWord = [
    for (final w in words.values)
      {
        'langue': w['langue'],
        'fr': w['fr'],
        'type': w['type'],
        'prises': w['prises'],
        'voix_distinctes': (w['_v'] as Set<String>).length,
        'variantes': {
          for (final e in (w['_var'] as Map<String, Set<String>>).entries)
            _anon(e.key): e.value.length,
        },
      },
  ];
  return {
    'version_app': appVersion,
    'date': (at ?? DateTime.now()).toUtc().toIso8601String(),
    'prises': takes.length,
    'locuteurs': takes.map((t) => '${t['speaker']}').toSet().length,
    'secondes': takes.fold<double>(0, (n, t) => n + (t['duration'] ?? 0)),
    'par_langue': group((t) => '${t['lang']}'),
    'par_categorie': group((t) => 'jeu_${t['game']}'),
    'par_decoupe': group((t) => '${t['split']}'),
    'par_type': group((t) => '${t['type']}'),
    'par_mot_reference': perWord,
    'consentements': takes
        .map((t) => '${t['speaker']}|${t['consent']}')
        .toSet()
        .length,
    'prises_exclues': excluded.length,
  };
}

String buildDatasheet(Map<String, dynamic> stats, List<Exclusion> excluded) {
  String table(String title, Map g) {
    final b = StringBuffer(
      '\n### $title\n\n| Groupe | Prises | Locuteurs | Durée (s) |\n|---|---|---|---|\n',
    );
    g.forEach(
      (k, v) => b.writeln(
        '| $k | ${v['prises']} | ${v['locuteurs']} | ${v['secondes']} |',
      ),
    );
    return b.toString();
  }

  final words = (stats['par_mot_reference'] as List)
      .map(
        (w) =>
            '| ${w['langue']} | ${w['fr'].toString().replaceAll('|', '/')} | ${w['type']} | ${w['prises']} | ${w['voix_distinctes']} |',
      )
      .join('\n');
  final reasons = excluded.isEmpty
      ? 'Aucune.'
      : excluded.map((e) => '- ${e.id} : ${e.reason}').join('\n');
  return '''# Fiche de données — Echo Guinée

- Version de l'application : ${stats['version_app']}
- Date d'export : ${stats['date']}
- Prises : ${stats['prises']} · Locuteurs : ${stats['locuteurs']} · Durée : ${(stats['secondes'] as num).toStringAsFixed(1)} s
- Prises exclues par les contrôles : ${stats['prises_exclues']} (voir rapport_exclusions.csv)

## Contenu du ZIP

- audios/*.wav : mono, 16 kHz, PCM 16 bits.
- donnees.csv : dix colonnes (id_son, fichier, phrase_fr, debut_s, fin_s, locuteur, genre, âge, région, statut).
- traductions.jsonl : une ligne par prise, avec type (mot/phrase), split et locuteur_hash.
- splits/train.csv, validation.csv, test.csv : découpes par locuteur.
- stats.json, datasheet.md, rapport_exclusions.csv.

## Découpes

Découpes par locuteur : une même voix n'apparaît jamais dans deux découpes. Avec 10 locuteurs ou plus, l'affectation vient d'un hash stable du locuteur (environ 80 % / 10 % / 10 %). Avec 3 à 9 locuteurs, le dernier locuteur (trié par hash) va en test, l'avant-dernier en validation. Avec moins de 3 locuteurs, tout est en train : aucune évaluation fiable n'est possible.
${table('Par découpe', stats['par_decoupe'])}${table('Par langue', stats['par_langue'])}${table('Par catégorie (jeu)', stats['par_categorie'])}${table('Mots isolés / phrases', stats['par_type'])}
## Prises et voix distinctes par mot de référence

| Langue | Texte français | Type | Prises | Voix distinctes |
|---|---|---|---|---|
$words

## Consentement et usages

- Chaque prise provient d'un locuteur ayant donné son consentement (adulte, 18 ans ou plus) ; ${stats['consentements']} consentement(s) concerné(s).
- Usage prévu : recherche et entraînement de modèles de reconnaissance vocale pour les langues de Guinée. Tout autre usage (identification de personnes, usage commercial hors accord) n'est pas autorisé.
- Les locuteurs sont pseudonymisés (alias local et hash stable). Aucun nom, téléphone ou position n'est exporté.
- Retrait du consentement : aucune prise d'un locuteur ayant retiré son consentement n'est exportée. Les copies déjà exportées ne peuvent pas être rappelées.

## Limites connues

- Aucune vérification automatique de la langue réellement parlée : les contrôles portent sur le signal (durée, silence, saturation, doublons).
- La transcription locale est auto-déclarée par le contributeur puis confirmée par un autre profil ; un autre pseudonyme ne prouve pas une autre personne.
- Pas d'orthographe standard imposée ni d'accord inter-relecteurs mesuré.
- Peu d'heures par langue : adapté à des commandes et mots isolés ou à l'ajustement d'un modèle existant, pas à un entraînement complet.
- Métadonnées de locuteur (genre, âge, région) déclarées.

## Prises exclues

$reasons
''';
}

String statsJson(Map<String, dynamic> stats) =>
    const JsonEncoder.withIndent('  ').convert(stats);

String _anon(String v) => speakerHash('variant:$v');
