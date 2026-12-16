import 'package:echoguinee/data/challenges.dart';
import 'dart:io';
import 'dart:convert';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:echoguinee/data/db.dart';

import 'package:echoguinee/data/phrases.dart';
import 'package:echoguinee/data/wav.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Paires en duo et passage de tour', () {
    final g = Pairs([1, 2, 3], duo: true);
    g.flip(0);
    g.flip(g.cards.indexWhere((e) => e != g.cards.first));
    g.hideMismatch();
    expect(g.player, 1);
    for (final item in g.cards.toSet()) {
      g.flip(g.cards.indexOf(item));
      g.flip(g.cards.lastIndexOf(item));
    }
    expect(g.won, isTrue);
    expect(g.scores, [0, 3]);
  });
  test('Prise entière, accents et couverture complète', () {
    final clips = [
      {'text': 'a'},
      {'text': 'ñ'},
      {'text': 'a ñ'},
    ];
    expect(selectClips('a n\u0303', clips), [clips.last]);
    expect(selectClips('a c', clips), isEmpty);
  });
  test('Préécoute locale, répétition, consentement et intégrité', () async {
    final dir = Directory.systemTemp.createTempSync();
    final db = AppDb(NativeDatabase.memory());
    addTearDown(() async {
      await db.close();
      dir.deleteSync(recursive: true);
    });
    final file = File('${dir.path}/a.wav')
      ..writeAsBytesSync(makeTestWav(seconds: 3, freq: 220));
    await db.upsert(
      OutboxItemsCompanion.insert(
        id: 'a',
        status: 'pending',
        metaJson: jsonEncode({
          'id': 'a',
          'language': 'fuf',
          'consent_id': 'ok',
          'transcription': 'mot',
        }),
        audioPath: Value(file.path),
        label: 'mot',
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      ),
    );
    Future<List<int>> preview(String consent) =>
        db.composeLocal('mot mot', language: 'fuf', consentId: consent);
    expect(ascii.decode((await preview('ok')).take(4).toList()), 'RIFF');
    await expectLater(preview('autre'), throwsFormatException);
    file.writeAsBytesSync(makeTestWav(seconds: 3, freq: 330));
    await expectLater(preview('ok'), throwsFormatException);
  });
}
