import 'dart:io';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:echo_guinee/local.dart';
import 'package:echo_guinee/importer.dart';

void main() {
  test('NFC sans perte et phonèmes inconnus', () {
    const raw = '  ɓ ɗ ƴ ŋ ɲ ɛ ɔ n\u0303  ';
    final profile = LanguageProfile({});
    expect(profile.normalize(raw), 'ɓ ɗ ƴ ŋ ɲ ɛ ɔ ñ');
    expect(profile.analyze(raw)['ipa'], isNull);
    expect(profile.analyze(raw)['phoneticStatus'], 'Incomplète');
  });
  test('Import atomique, conservation, validation et retrait', () {
    final dir = Directory.systemTemp.createTempSync();
    final db = Local(dir)..load();
    addTearDown(() {
      db.sql.close();
      dir.deleteSync(recursive: true);
    });
    const raw = '  ɓ ɗ ƴ ŋ ɲ ɛ ɔ ñ  ';
    final batch = ResourceBatch('input.csv', utf8.encode('fr,id\r\n"$raw",1'));
    db.importBatch(batch, 'input.csv');
    expect(db.refs.single['fr'], raw);
    expect(() => db.importBatch(batch, 'input.csv'), throwsFormatException);
    expect(db.refs.length, 1);
    db.data = {'speaker': uid(), 'consent': now(), 'lang': 'Pular'};
    db.save();
    db.contribute({
      ...db.data,
      'id': uid(),
      'referenceId': db.refs.single['id'],
      'fr': raw,
      'game': 2,
      'text': raw,
    });
    expect(db.dictionary('Pular').lookup(raw), isEmpty);
    expect(
      () => db.review(db.rows.single, raw, approve: true, phonetics: false),
      throwsFormatException,
    );
    final first = db.data;
    db.data = {'speaker': uid(), 'consent': now(), 'lang': 'Pular'};
    db.save();
    db.review(db.rows.single, raw, approve: true, phonetics: false);
    final reopened = Local(dir)..load();
    expect(reopened.dictionary('Pular').lookup(raw).single['text'], raw);
    expect(reopened.dictionary('Pular').lookup(raw, voice: true), isEmpty);
    expect(() => db.export(db.rows), throwsFormatException);
    reopened.sql.close();
    db.data = first;
    db.withdraw();
    expect(db.rows, isEmpty);
    expect(db.pending, 0);
  });
}
