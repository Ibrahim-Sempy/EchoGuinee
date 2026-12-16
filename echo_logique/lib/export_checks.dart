import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'acoustics.dart';

/// Seuils des contrôles automatiques avant export.
class ExportConfig {
  final double minSeconds, maxSeconds, minSpeechSeconds;
  final double maxSilentRatio, maxClippedRatio, nearDuplicateDistance;
  const ExportConfig({
    this.minSeconds = 2,
    this.maxSeconds = 20,
    this.minSpeechSeconds = .3,
    this.maxSilentRatio = .9,
    this.maxClippedRatio = .005,
    this.nearDuplicateDistance = .02,
  });
}

class Exclusion {
  final String id, reason;
  const Exclusion(this.id, this.reason);
}

/// Contrôle chaque prise (id -> octets WAV). Retourne les prises exclues avec
/// la raison. La première prise (ordre d'insertion) d'un doublon est conservée.
List<Exclusion> auditTakes(
  Map<String, Uint8List> audio, {
  ExportConfig config = const ExportConfig(),
}) {
  final out = <Exclusion>[];
  final shas = <String, String>{};
  final envelopes = <String, List<double>>{};
  final durations = <String, double>{};
  audio.forEach((id, bytes) {
    final sha = sha256.convert(bytes).toString();
    final twin = shas[sha];
    if (twin != null) {
      out.add(Exclusion(id, 'doublon exact de $twin'));
      return;
    }
    final Signal s;
    try {
      s = Signal.read(bytes);
    } on FormatException catch (e) {
      out.add(Exclusion(id, 'audio illisible (${e.message})'));
      return;
    }
    if (s.duration < config.minSeconds) {
      out.add(Exclusion(id, 'trop court (${s.duration.toStringAsFixed(1)} s)'));
      return;
    }
    if (s.duration > config.maxSeconds) {
      out.add(Exclusion(id, 'trop long (${s.duration.toStringAsFixed(1)} s)'));
      return;
    }
    final frames = s.peaks.length;
    final silent = s.silentFrames / frames;
    if (silent > config.maxSilentRatio ||
        s.bounds.end - s.bounds.start < config.minSpeechSeconds) {
      out.add(
        Exclusion(
          id,
          'silence excessif (${(silent * 100).round()} % de silence)',
        ),
      );
      return;
    }
    final clipped = s.clipped / (frames * 160);
    if (clipped > config.maxClippedRatio) {
      out.add(
        Exclusion(
          id,
          'saturation (${(clipped * 100).toStringAsFixed(2)} % des échantillons)',
        ),
      );
      return;
    }
    final env = _envelope(s.peaks);
    for (final e in envelopes.entries) {
      if ((durations[e.key]! - s.duration).abs() < .05 &&
          _distance(e.value, env) < config.nearDuplicateDistance) {
        out.add(Exclusion(id, 'quasi-doublon de ${e.key}'));
        return;
      }
    }
    shas[sha] = id;
    envelopes[id] = env;
    durations[id] = s.duration;
  });
  return out;
}

List<double> _envelope(List<double> peaks, [int bins = 100]) {
  final top = peaks.reduce(max);
  return [
    for (var i = 0; i < bins; i++)
      peaks[i * peaks.length ~/ bins] / (top == 0 ? 1 : top),
  ];
}

double _distance(List<double> a, List<double> b) {
  var sum = 0.0;
  for (var i = 0; i < a.length; i++) {
    sum += (a[i] - b[i]).abs();
  }
  return sum / a.length;
}

/// Identifiant stable et non réversible d'un locuteur.
String speakerHash(String speaker) => sha256
    .convert('echo-guinee-speaker:$speaker'.codeUnits)
    .toString()
    .substring(0, 12);

/// Découpes train/validation/test PAR locuteur (jamais deux découpes pour une
/// même voix), déterministes. Comportement :
/// - 10 locuteurs ou plus : hash stable du locuteur, 80 % / 10 % / 10 %.
/// - 3 à 9 locuteurs : locuteurs triés par hash ; le dernier va en test, l'avant-dernier
///   en validation, les autres en train.
/// - 1 ou 2 locuteurs : tout en train (aucune évaluation honnête possible).
Map<String, String> assignSplits(Iterable<String> speakers) {
  final list = speakers.toSet().toList()
    ..sort((a, b) => speakerHash(a).compareTo(speakerHash(b)));
  final out = <String, String>{};
  if (list.length < 3) {
    for (final s in list) {
      out[s] = 'train';
    }
  } else if (list.length < 10) {
    for (var i = 0; i < list.length; i++) {
      out[list[i]] = i == list.length - 1
          ? 'test'
          : i == list.length - 2
          ? 'validation'
          : 'train';
    }
  } else {
    for (final s in list) {
      final n = int.parse(speakerHash(s).substring(0, 8), radix: 16) % 100;
      out[s] = n < 80
          ? 'train'
          : n < 90
          ? 'validation'
          : 'test';
    }
  }
  return out;
}

/// « phrase » si au moins 3 mots ou ponctuation finale, sinon « mot ».
String textType(String fr) {
  final t = fr.trim();
  final words = t.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).length;
  return words >= 3 || RegExp(r'[.?!…]$').hasMatch(t) ? 'phrase' : 'mot';
}
