// Lecture et contrôle d'un fichier WAV sur l'appareil, avec les mêmes seuils que le serveur
// (backend/app/audio.py) : PCM 16 bits, 16 kHz, mono, 2 à 20 s, voix détectée, saturation ≤ 1 %.
import 'dart:math' as math;
import 'dart:typed_data';

const double minSeconds = 2;
const double maxSeconds = 20;

// Détection de voix : mêmes règles que le serveur (backend/app/audio.py, voiced_seconds).
// Une trame de 20 ms « porte de la voix » si elle dépasse nettement le bruit de fond (10e centile)
// et un plancher absolu ; il en faut au moins 0,3 s. Silence, souffle, clic ou ventilateur : refusés.
const double voiceFloor = 0.015, noiseRatio = 2.5, minVoicedSeconds = 0.3;

double voicedSeconds(List<double> levels, double frameS) {
  if (levels.isEmpty) return 0;
  final sorted = [...levels]..sort();
  final noise = sorted[(0.1 * (sorted.length - 1)).floor()];
  final thr = math.max(voiceFloor, noise * noiseRatio);
  return levels.where((l) => l >= thr).length * frameS;
}

class WavFormatError implements Exception {
  WavFormatError(this.message);
  final String message;
  @override
  String toString() => message;
}

class WavAnalysis {
  WavAnalysis({
    required this.sampleRate,
    required this.channels,
    required this.bitsPerSample,
    required this.duration,
    required this.peak,
    required this.clippingRatio,
    required this.speechStart,
    required this.speechEnd,
    required this.bars,
  });

  final int sampleRate;
  final int channels;
  final int bitsPerSample;
  final double duration;
  final double peak;
  final double clippingRatio;
  final double? speechStart;
  final double? speechEnd;
  final List<double> bars;

  bool get formatOk => sampleRate == 16000 && channels == 1 && bitsPerSample == 16;
  bool get durationOk => duration >= minSeconds && duration <= maxSeconds + 0.2;
  bool get voiceOk => speechStart != null && peak >= 0.02;
  bool get loudOk => clippingRatio <= 0.01;
  bool get sendable => formatOk && durationOk && voiceOk;
}

/// Analyse un WAV PCM. Parcourt les blocs RIFF (certains appareils ajoutent des blocs « LIST »).
WavAnalysis analyzeWav(Uint8List bytes, {int nBars = 40}) {
  if (bytes.length < 44) throw WavFormatError('Fichier audio vide ou incomplet.');
  final v = ByteData.sublistView(bytes);
  String tag(int o) => String.fromCharCodes(bytes.sublist(o, o + 4));
  if (tag(0) != 'RIFF' || tag(8) != 'WAVE') throw WavFormatError("Ce n'est pas un fichier WAV.");

  int? rate, channels, bits, format, dataOffset, dataLength;
  var o = 12;
  while (o + 8 <= bytes.length) {
    final id = tag(o);
    var size = v.getUint32(o + 4, Endian.little);
    final body = o + 8;
    if (id == 'fmt ') {
      format = v.getUint16(body, Endian.little);
      channels = v.getUint16(body + 2, Endian.little);
      rate = v.getUint32(body + 4, Endian.little);
      bits = v.getUint16(body + 14, Endian.little);
    } else if (id == 'data') {
      // Enregistrement interrompu : la taille peut être absente (0 ou 0xFFFFFFFF) → on prend la fin du fichier.
      if (size == 0 || body + size > bytes.length) size = bytes.length - body;
      dataOffset = body;
      dataLength = size;
      break;
    }
    o = body + size + (size.isOdd ? 1 : 0);
  }
  if (rate == null || channels == null || bits == null || dataOffset == null || dataLength == null) {
    throw WavFormatError('En-tête WAV incomplet.');
  }
  // 1 = PCM ; 0xFFFE = « extensible » (PCM aussi sur ce type d'appareil).
  if (format != 1 && format != 0xFFFE) throw WavFormatError('Le WAV doit être en PCM non compressé.');
  if (bits != 16) throw WavFormatError('Le WAV doit être en 16 bits (reçu : $bits bits).');

  final frameCount = dataLength ~/ (2 * channels);
  final frame = math.max(1, (rate * 0.02).round()); // fenêtres de 20 ms
  final levels = <double>[];
  var peak = 0.0;
  var clipped = 0;
  for (var x = 0; x < frameCount; x += frame) {
    var sum = 0.0;
    var c = 0;
    for (var k = x; k < math.min(frameCount, x + frame); k++) {
      final s = v.getInt16(dataOffset + k * 2 * channels, Endian.little) / 32768.0; // 1er canal
      sum += s * s;
      c++;
      final a = s.abs();
      if (a > peak) peak = a;
      if (a >= 0.998) clipped++; // même seuil que le serveur (|v| ≥ 32700)
    }
    levels.add(math.sqrt(sum / math.max(c, 1)));
  }
  final top = levels.isEmpty ? 0.0 : levels.reduce(math.max);
  final hasVoice = voicedSeconds(levels, frame / rate) >= minVoicedSeconds;
  final thr = math.max(0.01, top * 0.12);
  final first = hasVoice ? levels.indexWhere((l) => l >= thr) : -1;
  final last = hasVoice ? levels.lastIndexWhere((l) => l >= thr) : -1;
  final duration = frameCount / rate;
  final per = math.max(1, levels.length ~/ nBars);
  final bars = <double>[];
  for (var i = 0; i < levels.length && bars.length < nBars; i += per) {
    final chunk = levels.sublist(i, math.min(levels.length, i + per));
    bars.add(top == 0 ? 0 : chunk.reduce(math.max) / top);
  }
  return WavAnalysis(
    sampleRate: rate,
    channels: channels,
    bitsPerSample: bits,
    duration: duration,
    peak: peak,
    clippingRatio: frameCount == 0 ? 0 : clipped / frameCount,
    speechStart: first < 0 ? null : math.max(0, first * 0.02 - 0.06),
    speechEnd: last < 0 ? null : math.min(duration, (last + 1) * 0.02 + 0.06),
    bars: bars,
  );
}

/// Fabrique un WAV 16 kHz mono 16 bits (tests et démonstration de la chaîne d'envoi).
Uint8List makeTestWav({double seconds = 3, double freq = 220, double amplitude = 0.3, double silence = 0.3}) {
  const rate = 16000;
  final n = (seconds * rate).round();
  final data = ByteData(n * 2);
  for (var i = 0; i < n; i++) {
    final t = i / rate;
    final on = t >= silence && t <= seconds - silence;
    final s = on ? amplitude * math.sin(2 * math.pi * freq * t) : 0.0;
    data.setInt16(i * 2, (s * 32767).round().clamp(-32768, 32767), Endian.little); // écrêtage, comme un vrai micro
  }
  final h = ByteData(44);
  void str(int o, String s) {
    for (var i = 0; i < 4; i++) {
      h.setUint8(o + i, s.codeUnitAt(i));
    }
  }

  str(0, 'RIFF');
  h.setUint32(4, 36 + n * 2, Endian.little);
  str(8, 'WAVE');
  str(12, 'fmt ');
  h.setUint32(16, 16, Endian.little);
  h.setUint16(20, 1, Endian.little);
  h.setUint16(22, 1, Endian.little);
  h.setUint32(24, rate, Endian.little);
  h.setUint32(28, rate * 2, Endian.little);
  h.setUint16(32, 2, Endian.little);
  h.setUint16(34, 16, Endian.little);
  str(36, 'data');
  h.setUint32(40, n * 2, Endian.little);
  return Uint8List.fromList([...h.buffer.asUint8List(), ...data.buffer.asUint8List()]);
}
