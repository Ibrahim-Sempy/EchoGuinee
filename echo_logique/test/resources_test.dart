import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:echo_guinee/importer.dart';
import 'package:echo_guinee/local.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List pack(String name, String content) => Uint8List.fromList(
  ZipEncoder().encode(Archive()..addFile(ArchiveFile.string(name, content))),
);
void main() {
  const chars = 'ɓ ɗ ƴ ŋ ɲ ɛ ɔ ñ';
  test('Lecture stricte des formats et conservation Unicode', () {
    final docs = {
      'a.json': utf8.encode(
        jsonEncode({
          'references': [
            {'fr': chars},
          ],
        }),
      ),
      'a.txt': utf8.encode(chars),
      'a.zip': pack('a.txt', chars),
      'a.xlsx': pack(
        'xl/worksheets/sheet1.xml',
        '<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetData><row><c r="A1" t="inlineStr"><is><t>fr</t></is></c></row><row><c r="A2" t="inlineStr"><is><t>$chars</t></is></c></row></sheetData></worksheet>',
      ),
    };
    for (final e in docs.entries) {
      expect(ResourceBatch(e.key, e.value).refs.single['fr'], chars);
    }
    expect(
      () => ResourceBatch('a.txt', Uint8List.fromList([255])),
      throwsFormatException,
    );
    expect(
      () => ResourceBatch('a.zip', pack('../a.txt', chars)),
      throwsFormatException,
    );
    expect(
      () => ResourceBatch('a.csv', utf8.encode('id\n1')),
      throwsFormatException,
    );
  });
  test('Profil non vérifié, règles absentes et protection du WAV', () {
    final profile = LanguageProfile({'verified': false});
    expect(profile.analyze('ɓ')['ipa'], isNull);
    expect(LanguageProfile({'verified': true}).analyze('ɓ')['ipa'], isNull);
    expect(() => Signal.read(Uint8List(0)), throwsFormatException);
  });
}
