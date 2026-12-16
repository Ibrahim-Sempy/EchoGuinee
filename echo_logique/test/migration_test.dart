import 'dart:convert';
import 'dart:io';

import 'package:echo_guinee/local.dart';
import 'package:echo_guinee/importer.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Migration des archives sans admission dans le corpus', () {
    final dir = Directory.systemTemp.createTempSync();
    final db = Local(dir);
    addTearDown(() {
      db.sql.close();
      dir.deleteSync(recursive: true);
    });
    final meta = {'lang': 'Pular', 'consent': now(), 'speaker': uid()};
    File('${dir.path}/echo.json').writeAsStringSync(
      jsonEncode({
        ...meta,
        'rows': [
          {...meta, 'id': uid(), 'status': 'Relue'},
        ],
      }),
    );
    db.load();
    expect(db.rows.single['legacy'], true);
    expect(db.dictionary('Pular').corpus, isEmpty);
    expect(db.refs, isEmpty);
    expect(db.sql.select('PRAGMA foreign_key_check'), isEmpty);
    db.withdraw();
    expect(db.rows, isEmpty);
  });
  test('Import de profil, retrait et annulation intégrale sur doublon', () {
    final dir = Directory.systemTemp.createTempSync();
    final db = Local(dir)..load();
    addTearDown(() {
      db.sql.close();
      dir.deleteSync(recursive: true);
    });
    final profile = {
      'language': 'Pular',
      'version': '1',
      'verified': false,
      'specific': ['ɓ', 'ɗ'],
    };
    db.importBatch(
      ResourceBatch(
        'p.json',
        utf8.encode(
          jsonEncode({
            'profiles': [profile],
          }),
        ),
      ),
      'p.json',
    );
    expect(db.profile('Pular').keyboard, ['ɓ', 'ɗ']);
    expect(
      () => db.importBatch(
        ResourceBatch('r.txt', utf8.encode('ñ\nn\u0303')),
        'r.txt',
      ),
      throwsFormatException,
    );
    expect(db.sql.select('SELECT * FROM reference_texts'), isEmpty);
  });
}
