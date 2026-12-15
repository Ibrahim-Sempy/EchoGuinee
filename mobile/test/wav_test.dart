import 'dart:typed_data';

import 'package:echoguinee/data/wav.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('WAV 16 kHz mono avec voix : accepté', () {
    final a = analyzeWav(makeTestWav(seconds: 3));
    expect(a.formatOk, isTrue);
    expect(a.duration, closeTo(3, 0.01));
    expect(a.voiceOk, isTrue);
    expect(a.loudOk, isTrue);
    expect(a.speechStart, closeTo(0.24, 0.05));
    expect(a.sendable, isTrue);
    expect(a.bars.length, lessThanOrEqualTo(40));
  });

  test('silence : voix absente', () {
    final a = analyzeWav(makeTestWav(seconds: 3, amplitude: 0));
    expect(a.voiceOk, isFalse);
    expect(a.sendable, isFalse);
  });

  test('trop court ou trop long : refusé', () {
    expect(analyzeWav(makeTestWav(seconds: 1.5)).durationOk, isFalse);
    expect(analyzeWav(makeTestWav(seconds: 21)).durationOk, isFalse);
    expect(analyzeWav(makeTestWav(seconds: 20)).durationOk, isTrue);
  });

  test('son saturé détecté (> 1 % des échantillons)', () {
    expect(analyzeWav(makeTestWav(seconds: 3, amplitude: 1.2)).loudOk, isFalse);
  });

  test('bloc LIST avant les données : lu correctement', () {
    final base = makeTestWav(seconds: 2.5);
    final list = Uint8List.fromList([...'LIST'.codeUnits, 4, 0, 0, 0, ...'INFO'.codeUnits]);
    final withList = Uint8List.fromList([...base.sublist(0, 36), ...list, ...base.sublist(36)]);
    final a = analyzeWav(withList);
    expect(a.duration, closeTo(2.5, 0.01));
    expect(a.sendable, isTrue);
  });

  test('fichier non WAV : erreur lisible', () {
    expect(() => analyzeWav(Uint8List.fromList(List.filled(100, 7))), throwsA(isA<WavFormatError>()));
  });
}
