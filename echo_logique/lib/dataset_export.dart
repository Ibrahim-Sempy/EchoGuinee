import 'media_rights.dart';

import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';

import 'community.dart';
import 'datasheet.dart';
import 'export_checks.dart';
import 'local.dart';

/// Niveaux d'export. `reviewed` (relecture par un autre profil) reste servi par
/// l'export historique `Local.export`.
enum ExportLevel {
  publicCc('Public CC BY 4.0 · accords explicites locaux et validés'),
  validated('Corpus validé (consensus)'),
  high('Corpus haute confiance'),
  pending('En attente de validation'),
  contested('Corpus contesté'),
  research('Recherche complet (tous les accords)');

  final String label;
  const ExportLevel(this.label);
}

class ExportOptions {
  final ExportLevel level;
  final String? lang, variant;
  final double minConfidence, minAcoustic;
  const ExportOptions(
    this.level, {
    this.lang,
    this.variant,
    this.minConfidence = 0,
    this.minAcoustic = 0,
  });
}

const _license = '''$researchTerms
Ce lot de travail ne constitue pas un export public. Les images ont des conditions individuelles détaillées dans images.csv. Les droits préexistants des tiers restent inchangés.
Pour publier, utiliser uniquement le lot dédié aux accords CC BY 4.0.
''';

extension DatasetExport on Local {
  Uint8List exportCorpus(ExportOptions o) {
    final c = community;
    final statuses = switch (o.level) {
      ExportLevel.validated || ExportLevel.publicCc => approvedStatuses,
      ExportLevel.high => {'haute_confiance'},
      ExportLevel.pending => {
        'nouvelle',
        'en_attente',
        'en_cours',
        'validee_provisoirement',
      },
      ExportLevel.contested => {
        'contestee',
        'a_arbitrer',
        'rejetee',
        'corrigee',
      },
      ExportLevel.research => statusLabels.keys.toSet(),
    };
    final items = <Entry>[];
    final audio = <String, Uint8List>{};
    final excluded = <Exclusion>[];
    final pool = <Entry>[
      for (final r in rows)
        if (r['legacy'] != true) r,
      for (final r in sql.select('SELECT body FROM remote_contributions'))
        (jsonDecode(r['body']) as Entry)..['remote'] = true,
    ];
    for (final r in pool) {
      final id = '${r['id']}';
      if (r['consent'] == null) continue;
      if (o.level == ExportLevel.publicCc &&
          (r['remote'] == true ||
              r['ccByAt'] == null ||
              r['ccProof'] != licenseProof(r) ||
              r['audioText'] != r['text'] ||
              r['audioValidated'] != true ||
              !refs.any(
                (e) =>
                    e['id'] == r['referenceId'] &&
                    e['source'].startsWith('ECHO GUINÉE · '),
              ))) {
        continue;
      }
      if (r['remote'] != true &&
          sql.select('SELECT 1 FROM consents WHERE speaker=? AND agreed=?', [
            r['speaker'],
            r['consent'],
          ]).isEmpty) {
        continue; // consentement retiré
      }
      final s = c.state(id);
      if (!statuses.contains(s['status'])) continue;
      if (o.lang != null && r['lang'] != o.lang) continue;
      if (o.variant != null && '${r['variant'] ?? ''}' != o.variant) continue;
      if (((s['confidence'] ?? 0) as num) < o.minConfidence) continue;
      if (((s['acoustic'] ?? 0) as num) < o.minAcoustic) continue;
      if (approvedLevel(o.level) && (r['text'] == '' || r['sha'] == null)) {
        continue;
      }
      if (r['sha'] != null) {
        final f = c.audioFile(id);
        if (!f.existsSync()) {
          excluded.add(Exclusion(id, 'fichier audio introuvable'));
          continue;
        }
        final bytes = f.readAsBytesSync();
        if (sha256.convert(bytes).toString() != r['sha']) {
          excluded.add(Exclusion(id, 'empreinte audio différente'));
          continue;
        }
        audio[id] = bytes;
      }
      items.add({...r, '_state': s});
    }
    if (approvedLevel(o.level)) {
      final bad = auditTakes({
        for (final i in items)
          if (audio.containsKey(i['id'])) '${i['id']}': audio['${i['id']}']!,
      });
      excluded.addAll(bad);
      final drop = bad.map((e) => e.id).toSet();
      items.removeWhere((i) => drop.contains(i['id']));
    }
    if (items.isEmpty) {
      throw FormatException(
        excluded.isEmpty
            ? 'Aucune contribution à ce niveau pour ces filtres.'
            : 'Tout est exclu : ${excluded.first.reason}.',
      );
    }
    final splits = assignSplits(items.map((r) => '${r['speaker']}'));
    String cell(dynamic x) {
      var v = x?.toString() ?? '';
      if (RegExp(r'^\s*[=+@-]').hasMatch(v)) v = "'$v";
      return '"${v.replaceAll('"', '""')}"';
    }

    String csv(List<String> head, Iterable<List<dynamic>> lines) =>
        '${head.join(',')}\r\n${lines.map((l) => '${l.map(cell).join(',')}\r\n').join()}';

    final zip = Archive();
    const root = 'echo_guinee_corpus';
    if (o.level == ExportLevel.publicCc) {
      final lines = <List<dynamic>>[];
      final owners = <String>{};
      for (final r in items) {
        final id = r['id'] as String;
        final author = 'Écho Guinée · ${speakerHash(r['speaker'])}';
        owners.add(author);
        final path = 'audios/$id.wav';
        zip.addFile(ArchiveFile.bytes('$root/$path', audio[id]!));
        final photo = imagesFor(r)
            .where(
              (i) =>
                  i.kind == 'personal' &&
                  i.rights == 'CC BY 4.0' &&
                  i.agreed != null,
            )
            .firstOrNull;
        final file = photo == null ? '' : 'images/$id.png';
        if (photo != null) {
          zip.addFile(ArchiveFile.bytes('$root/$file', photo.bytes));
        }
        lines.add([
          id,
          r['lang'],
          r['fr'],
          r['text'],
          path,
          file,
          author,
          'CC BY 4.0',
          ccUrl,
        ]);
      }
      zip.addFile(
        ArchiveFile.string(
          '$root/donnees.csv',
          csv([
            'id',
            'langue',
            'reference_fr',
            'texte_original',
            'audio',
            'photo',
            'attribution',
            'licence',
            'url',
          ], lines),
        ),
      );
      zip.addFile(
        ArchiveFile.string(
          '$root/LICENSE.txt',
          '''CC BY 4.0 · Attribution 4.0 International
$ccUrl
Voix, textes originaux et photos personnelles expressément autorisés.
Créditer chaque auteur selon donnees.csv, conserver le lien de licence et indiquer les modifications.
Les photos ont été redimensionnées et converties en PNG sans métadonnées.
Les libellés de référence identifient les défis. Aucun droit sur des éléments tiers ou sur la vie privée n’est accordé.
${owners.join('\n')}
''',
        ),
      );
      final result = ZipEncoder().encode(zip);
      sql.execute('INSERT INTO dataset_exports VALUES(?,?,?)', [
        uid(),
        now(),
        jsonEncode({
          'level': o.level.name,
          'ids': items.map((r) => r['id']).toList(),
        }),
      ]);
      return Uint8List.fromList(result);
    }
    final main = <List<dynamic>>[],
        translations = <List<dynamic>>[],
        transcriptions = <List<dynamic>>[],
        variants = <List<dynamic>>[],
        corrections = <List<dynamic>>[],
        validations = <List<dynamic>>[];
    final images = <String, Uint8List>{};
    final imageRows = <List<dynamic>>[];
    final comparisons = <List<dynamic>>[];
    final included = items.map((r) => r['id']).toSet();
    for (final v in sql.select('SELECT * FROM voice_comparisons')) {
      if (included.contains(v['a']) && included.contains(v['b'])) {
        comparisons.add([
          v['a'],
          v['b'],
          speakerHash(v['reviewer']),
          v['answer'],
          v['score'],
        ]);
      }
    }
    for (final r in items) {
      final id = '${r['id']}';
      final s = r['_state'] as Entry;
      final hash = speakerHash('${r['speaker']}');
      final fix = s['correction'] is Map ? s['correction'] as Entry : null;
      final fixedTranscript = fix?['kind'] == 'transcription'
          ? fix!['text']
          : null;
      final fixedTranslation = fix?['kind'] == 'translation'
          ? fix!['text']
          : null;
      if (audio.containsKey(id)) {
        zip.addFile(ArchiveFile.bytes('$root/audios/$id.wav', audio[id]!));
      }
      final pending = s['status'];
      final paths = <String, String>{};
      for (final image in imagesFor(r)) {
        final path = 'images/${image.hash}.${imageFormat(image.bytes)}';
        images[path] = image.bytes;
        paths[image.kind] = path;
        imageRows.add([
          id,
          path,
          image.kind,
          r['remote'] == true ? 'autre appareil' : 'local',
          image.hash,
          image.rights,
          image.agreed,
          hash,
        ]);
      }
      main.add([
        id,
        audio.containsKey(id) ? 'audios/$id.wav' : '',
        r['referenceId'],
        r['fr'],
        r['lang'],
        r['variant'],
        r['text'],
        fixedTranscript ??
            (statusLabels.containsKey(pending) &&
                    approvedStatuses.contains(pending)
                ? r['text']
                : ''),
        r['start'],
        r['end'],
        r['duration'],
        'wav-pcm16',
        16000,
        hash,
        r['gender'],
        r['age'],
        r['region'],
        s['status'],
        s['confidence'],
        s['acoustic'],
        s['approvals'] ?? 0,
        s['disputes'] ?? 0,
        splits['${r['speaker']}'],
        'adulte_recherche',
        1,
        r['remote'] == true ? 'importée' : syncState(id),
        paths['reference'],
        paths['personal'],
      ]);
      translations.add([
        id,
        r['referenceId'],
        r['lang'],
        r['variant'],
        r['fr'],
        r['text'],
        fixedTranslation ?? '',
        s['status'],
      ]);
      transcriptions.add([
        id,
        r['text'],
        fixedTranscript ?? '',
        r['transcript'] ?? '',
      ]);
      variants.add([
        r['referenceId'],
        r['lang'],
        r['variant'],
        id,
        r['text'],
        hash,
      ]);
      for (final k in sql.select(
        'SELECT * FROM corrections WHERE translation=?',
        [id],
      )) {
        corrections.add([
          k['id'],
          id,
          k['kind'],
          k['original'],
          k['proposed'],
          speakerHash(k['author']),
          fix != null && comparable(fix['text']) == comparable(k['proposed'])
              ? 1
              : 0,
        ]);
      }
      for (final e in sql.select(
        'SELECT * FROM evaluations WHERE translation=? AND control=0',
        [id],
      )) {
        final b = jsonDecode(e['body']) as Entry;
        validations.add([
          e['id'],
          id,
          speakerHash(e['evaluator']),
          e['mode'],
          e['verdict'],
          b['quality'],
          b['variant'],
          speakerHash(e['device']),
          e['created'],
        ]);
      }
    }
    for (final e in images.entries) {
      zip.addFile(ArchiveFile.bytes('$root/${e.key}', e.value));
    }
    void put(String name, String body) =>
        zip.addFile(ArchiveFile.string('$root/$name', body));
    put(
      'images.csv',
      csv([
        'id_son',
        'fichier',
        'type',
        'origine',
        'sha256',
        'droits_credits',
        'accord_photo',
        'contributeur_hash',
      ], imageRows),
    );
    put(
      'comparaisons.csv',
      csv([
        'prise_a',
        'prise_b',
        'evaluateur_hash',
        'avis',
        'similarite_acoustique',
      ], comparisons),
    );
    put(
      'donnees.csv',
      csv([
        'id_son',
        'fichier',
        'concept_id',
        'phrase_fr',
        'langue',
        'variante',
        'texte_local',
        'transcription_validee',
        'debut_s',
        'fin_s',
        'duree_s',
        'format_audio',
        'frequence_hz',
        'locuteur_hash',
        'genre',
        'age',
        'region',
        'statut',
        'confiance',
        'qualite_acoustique',
        'validations',
        'contestations',
        'split',
        'consentement',
        'version_donnee',
        'synchro',
        'image_reference',
        'photo_personnelle',
      ], main),
    );
    put(
      'translations.csv',
      csv([
        'id_son',
        'concept_id',
        'langue',
        'variante',
        'texte_source',
        'traduction_proposee',
        'traduction_corrigee',
        'statut',
      ], translations),
    );
    put(
      'transcriptions.csv',
      csv([
        'id_son',
        'transcription_originale',
        'transcription_validee',
        'correction_proposee',
      ], transcriptions),
    );
    put(
      'validations.csv',
      csv([
        'id_evaluation',
        'id_son',
        'evaluateur_hash',
        'mode',
        'verdict',
        'qualite_1_a_3',
        'variante_signalee',
        'appareil_hash',
        'date',
      ], validations),
    );
    put(
      'corrections.csv',
      csv([
        'id_correction',
        'id_son',
        'type',
        'original',
        'propose',
        'auteur_hash',
        'acceptee',
      ], corrections),
    );
    put(
      'variants.csv',
      csv([
        'concept_id',
        'langue',
        'variante',
        'id_son',
        'texte_local',
        'locuteur_hash',
      ], variants),
    );
    put(
      'rapport_exclusions.csv',
      csv(
        ['id_son', 'raison'],
        [
          for (final e in excluded) [e.id, e.reason],
        ],
      ),
    );
    final statusCount = <String, int>{};
    for (final i in items) {
      final k = '${(i['_state'] as Entry)['status']}';
      statusCount[k] = (statusCount[k] ?? 0) + 1;
    }
    final cfg = c.config;
    put(
      'metadata.json',
      const JsonEncoder.withIndent('  ').convert({
        'dataset': 'echo_guinee',
        'format_version': 1,
        'app_version': appVersion,
        'created': now(),
        'level': o.level.name,
        'filters': {
          'lang': o.lang,
          'variant': o.variant,
          'min_confidence': o.minConfidence,
          'min_acoustic': o.minAcoustic,
        },
        'contributions': items.length,
        'audio_files': items.where((e) => audio.containsKey(e['id'])).length,
        'image_files': images.length,
        'distinct_speakers': {
          for (final i in items) speakerHash('${i['speaker']}'),
        }.length,
        'status_counts': statusCount,
        'excluded': excluded.length,
        'consensus_config': cfg.toJson(),
        'splits':
            'par locuteur (hash), sans fuite entre train, validation et test',
        'scores': 'indicateurs de confiance, pas des preuves d’exactitude',
        'audio': {'format': 'WAV PCM 16 bits mono', 'sample_rate_hz': 16000},
      }),
    );
    put('README.md', _readme(o, items.length, statusCount));
    put('LICENSE.txt', _license);
    final bytes = ZipEncoder().encode(zip);
    sql.execute('INSERT INTO dataset_exports VALUES(?,?,?)', [
      uid(),
      now(),
      jsonEncode({
        'level': o.level.name,
        'enriched': false,
        'ids': items.map((r) => r['id']).toList(),
      }),
    ]);
    return Uint8List.fromList(bytes);
  }
}

bool approvedLevel(ExportLevel l) =>
    l == ExportLevel.publicCc ||
    l == ExportLevel.validated ||
    l == ExportLevel.high;

String _readme(ExportOptions o, int n, Map<String, int> statuses) =>
    '''# Echo Guinée — jeu de données (${o.level.label})

$n contributions. Répartition des statuts : ${jsonEncode(statuses)}.

## Fichiers
- `donnees.csv` : une ligne par enregistrement ou texte, avec statut, confiance et découpe.
- `translations.csv`, `transcriptions.csv`, `corrections.csv` : versions et corrections. Le texte d'origine et l'audio ne sont jamais modifiés ; une correction acceptée s'ajoute.
- `validations.csv` : avis indépendants (identifiants pseudonymisés).
- `variants.csv` : toutes les variantes et voix conservées pour un même concept.
- `images.csv` associe les visuels et leurs crédits aux prises locales et reçues. `comparaisons.csv` contient les avis par paire et les indices acoustiques.
- `audios/`, `images/` : fichiers référencés par `donnees.csv`.
- `rapport_exclusions.csv`, `metadata.json`, `LICENSE.txt`.

## Précautions
- Plusieurs voix et plusieurs traductions peuvent être valides pour un même concept : ne pas ne garder que la « majorité ».
- Les scores de confiance et de qualité acoustique sont des indicateurs, pas des preuves.
- Les colonnes `split` séparent les locuteurs entre entraînement, validation et test.
- Les niveaux en attente ou contestés ne doivent pas servir à entraîner un modèle sans contrôle.
''';
