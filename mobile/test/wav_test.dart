import 'dart:math' as math;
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

  group('micro ouvert sans voix : refusé', () {
    Uint8List pcm(List<double> xs) {
      final d = ByteData(xs.length * 2);
      for (var i = 0; i < xs.length; i++) {
        d.setInt16(i * 2, (xs[i] * 32767).round().clamp(-32768, 32767), Endian.little);
      }
      final base = makeTestWav(seconds: xs.length / 16000);
      final out = Uint8List.fromList(base);
      out.setRange(44, 44 + xs.length * 2, d.buffer.asUint8List());
      return out;
    }

    List<double> noise(int n, double level, int seed) {
      final r = math.Random(seed);
      return List.generate(n, (_) => (r.nextDouble() * 2 - 1) * level);
    }

    test('silence, souffle, ventilateur, clic', () {
      expect(analyzeWav(pcm(List.filled(48000, 0))).voiceOk, isFalse);
      expect(analyzeWav(pcm(noise(48000, 0.006, 1))).voiceOk, isFalse);
      expect(analyzeWav(pcm(noise(48000, 0.08, 2))).voiceOk, isFalse);
      final click = [...noise(24000, 0.003, 3), for (var i = 0; i < 1600; i++) i.isEven ? 0.6 : -0.6, ...noise(22400, 0.003, 4)];
      expect(analyzeWav(pcm(click)).voiceOk, isFalse);
    });

    test('parole avec des pauses sur un fond calme : acceptée', () {
      final room = noise(48000, 0.004, 5);
      final xs = List.generate(48000, (i) {
        final t = i / 16000;
        final word = [0.5, 1.2, 1.9].any((a) => t >= a && t < a + 0.4);
        return room[i] + (word ? 0.25 * math.sin(2 * math.pi * 180 * t) * math.sin(math.pi * ((t * 2.5) % 1)) : 0);
      });
      final a = analyzeWav(pcm(xs));
      expect(a.voiceOk, isTrue);
      expect(a.speechStart, inInclusiveRange(0.4, 0.6));
    });
  });
}
