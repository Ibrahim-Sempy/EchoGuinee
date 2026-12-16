import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:echo_guinee/community.dart';
import 'package:echo_guinee/dataset_export.dart';
import 'package:flutter_test/flutter_test.dart';

import 'community_test.dart' show Rig;

void main() {
  late Rig rig;
  setUp(() {
    rig = Rig();
    rig.c.saveConfig({'minDistinctDevices': 1});
  });
  tearDown(() => rig.dispose());

  String read(Archive z, String n) =>
      utf8.decode(z.findFile('echo_guinee_corpus/$n')!.content);

  test('14 · niveaux d’export : seulement le validé et consenti', () {
    final good = rig.contribute('alice', text: 'foo', period: 60);
    final bad = rig.contribute('bob', text: 'faux', period: 90);
    final wait = rig.contribute('carl', text: 'bar', period: 120);
    for (final v in ['v1', 'v2', 'v3', 'v4', 'v5']) {
      rig.vote(v, good, Verdict.correct, mode: 'blind', understood: 'foo');
    }
    for (final v in ['v1', 'v2', 'v3', 'v4', 'v5', 'v6', 'v7']) {
      rig.vote(v, bad, Verdict.incorrect);
    }
    rig.vote('v1', wait, Verdict.correct);
    expect(rig.c.status(good), 'validee_consensus');
    expect(rig.c.status(bad), 'rejetee');
    expect(rig.c.status(wait), 'en_cours');

    final validated = ZipDecoder().decodeBytes(
      rig.db.exportCorpus(const ExportOptions(ExportLevel.validated)),
    );
    final lines = read(validated, 'donnees.csv').trim().split('\r\n');
    expect(lines.length, 2);
    expect(lines[1], contains(good));
    expect(
      validated.findFile('echo_guinee_corpus/audios/$good.wav'),
      isNotNull,
    );
    expect(validated.findFile('echo_guinee_corpus/audios/$bad.wav'), isNull);
    for (final n in [
      'translations.csv',
      'transcriptions.csv',
      'validations.csv',
      'corrections.csv',
      'variants.csv',
      'metadata.json',
      'README.md',
      'LICENSE.txt',
    ]) {
      expect(validated.findFile('echo_guinee_corpus/$n'), isNotNull, reason: n);
    }
    expect(read(validated, 'validations.csv'), isNot(contains('v1"')));
    expect(
      jsonDecode(
        read(validated, 'metadata.json'),
      )['consensus_config']['minEvaluations'],
      5,
    );

    final pending = ZipDecoder().decodeBytes(
      rig.db.exportCorpus(const ExportOptions(ExportLevel.pending)),
    );
    expect(read(pending, 'donnees.csv'), contains(wait));
    expect(read(pending, 'donnees.csv'), isNot(contains(good)));
    final contested = ZipDecoder().decodeBytes(
      rig.db.exportCorpus(const ExportOptions(ExportLevel.contested)),
    );
    expect(read(contested, 'donnees.csv'), contains(bad));
    final all = ZipDecoder().decodeBytes(
      rig.db.exportCorpus(const ExportOptions(ExportLevel.research)),
    );
    expect(read(all, 'donnees.csv').trim().split('\r\n').length, 4);
    expect(
      () => rig.db.exportCorpus(
        const ExportOptions(ExportLevel.validated, lang: 'Soussou'),
      ),
      throwsFormatException,
    );
    expect(
      () => rig.db.exportCorpus(
        const ExportOptions(ExportLevel.validated, minConfidence: .99),
      ),
      throwsFormatException,
    );
    // Retrait du consentement de l'auteur : plus rien à exporter.
    rig.login('alice');
    rig.db.withdraw();
    expect(
      () => rig.db.exportCorpus(const ExportOptions(ExportLevel.validated)),
      throwsFormatException,
    );
  });
}
