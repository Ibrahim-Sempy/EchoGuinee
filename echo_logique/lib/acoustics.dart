import 'dart:math';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

class Signal {
  final List<double> peaks;
  final double duration;
  final RangeValues bounds;
  final double energy;
  final int silentFrames, clipped;
  Signal(
    this.peaks,
    this.duration,
    this.bounds,
    this.energy,
    this.silentFrames,
    this.clipped,
  );
  Map<String, dynamic> get metrics => {
    'energy': energy,
    'silentSeconds': silentFrames / 100,
    'clippedSamples': clipped,
    'probableSpeech': true,
  };
  factory Signal.read(Uint8List bytes) {
    final b = ByteData.sublistView(bytes);
    int u(int i) => b.getUint32(i, Endian.little);
    int s(int i) => b.getUint16(i, Endian.little);
    if (bytes.length < 44 ||
        u(0) != 0x46464952 ||
        u(8) != 0x45564157 ||
        u(4) + 8 != bytes.length) {
      throw const FormatException('Fichier WAV incomplet.');
    }
    var valid = false;
    for (int i = 12; i + 8 <= bytes.length;) {
      final len = u(i + 4), offset = i + 8;
      if (offset + len > bytes.length) {
        throw const FormatException('Bloc WAV tronqué.');
      }
      if (u(i) == 0x20746d66 && len >= 16) {
        valid =
            s(offset) == 1 &&
            s(offset + 2) == 1 &&
            u(offset + 4) == 16000 &&
            s(offset + 14) == 16;
      }
      if (u(i) == 0x61746164 && valid) {
        final end = min(offset + len, bytes.length);
        if (len.isOdd || len > 640000) {
          throw const FormatException('Longueur WAV invalide.');
        }
        var sum = 0.0, clipped = 0;
        final peaks = <double>[];
        for (int j = offset; j + 320 <= end; j += 320) {
          var peak = 0;
          for (int k = j; k < j + 320; k += 2) {
            final x = b.getInt16(k, Endian.little).abs();
            peak = max(peak, x);
            sum += (x / 32768) * (x / 32768);
            if (x >= 32767) clipped++;
          }
          peaks.add(peak / 32768);
        }
        if (peaks.length < 200 || peaks.length > 2000) {
          throw const FormatException('Parlez pendant 2 à 20 secondes.');
        }
        final sorted = peaks.toList()..sort();
        final threshold = max(.025, sorted[sorted.length ~/ 10] * 2.5);
        bool voiced(double x) => x > threshold;
        if (peaks.where(voiced).length < 12) {
          throw const FormatException(
            'Voix trop faible ou bruit continu. Réessayez.',
          );
        }
        return Signal(
          peaks,
          peaks.length / 100,
          RangeValues(
            peaks.indexWhere(voiced) / 100,
            (peaks.lastIndexWhere(voiced) + 1) / 100,
          ),
          sum / (peaks.length * 160),
          peaks.where((v) => v <= threshold).length,
          clipped,
        );
      }
      i = offset + len + len % 2;
    }
    throw const FormatException('WAV mono 16 kHz PCM 16 bits requis.');
  }
}
