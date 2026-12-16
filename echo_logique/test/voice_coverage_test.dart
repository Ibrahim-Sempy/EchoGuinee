import 'dart:convert';
import 'dart:io';

import 'package:echo_guinee/importer.dart';
import 'package:echo_guinee/local.dart';
import 'package:echo_guinee/voice_coverage.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Local db;
  setUp(() {
    db = Local(Directory.systemTemp.createTempSync())..load();
    db.data = {'speaker': 'A', 'lang': 'Pular', 'consent': now()};
    db.save();
    db.importBatch(
      ResourceBatch('mots.txt', utf8.encode('Eau\nFeu')),
      'mots.txt',
    );
  });
  tearDown(() {
    db.sql.close();
    db.dir.deleteSync(recursive: true);
  });
  Entry take(String ref, String who, {bool legacy = false, bool ok = true}) => {
    'id': uid(),
    'referenceId': ref,
    'lang': 'Pular',
    'speaker': who,
    'sha': 'x',
    'audioValidated': ok,
    if (legacy) 'legacy': true,
  };
  test('un locuteur compte une fois, legacy et non validé exclus', () {
    final a = db.refs.first['id'] as String;
    db.rows
      ..add(take(a, 'A')..['variant'] = 'v')
      ..add(take(a, 'A')..['variant'] = 'v')
      ..add(take(a, 'B')..['variant'] = 'v')
      ..add(take(a, 'C', legacy: true)..['variant'] = 'v')
      ..add(take(a, 'D', ok: false)..['variant'] = 'v');
    expect(voiceCount(db, a), 2);
    expect(voiceSpeakers(db, a), {'A', 'B'});
  });
  test('priorisation: moins de voix et sans prise de ce profil d abord', () {
    final a = db.refs[0], b = db.refs[1];
    db.rows
      ..add(take(a['id'], 'B'))
      ..add(take(a['id'], 'C'));
    expect(prioritizeByVoices(db, [a, b]).first, b);
    db.rows.add(take(b['id'], 'A'));
    expect(nextVoiceTarget(db, [a, b]), a);
    db.rows.add(take(a['id'], 'A'));
    expect(nextVoiceTarget(db, [a, b]), isNull);
  });
  test('couverture par variante de ton/sens, jamais fusionnée sans choix', () {
    final a = db.refs.first['id'] as String;
    db.rows
      ..add(take(a, 'B')..['variant'] = 'v1')
      ..add(take(a, 'C')..['variant'] = 'v1')
      ..add(take(a, 'D')); // sans choix : variante propre
    final c = variantCounts(db, a);
    expect(c['v1'], 2);
    expect(c.length, 2);
    expect(voiceCount(db, a), 1);
    expect(variantSamples(db, a).length, 2);
    expect(needsMyVoice(db, a, null, 'v1'), isTrue);
    expect(needsMyVoice(db, a), isTrue);
  });
}
