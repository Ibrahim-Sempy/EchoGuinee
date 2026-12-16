import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'local.dart';

/// Only compare pronunciations for the selected French sense and language.
List<Entry> translationsFor(Local db, Entry ref) => db.rows
    .where(
      (r) =>
          ref['active'] == 1 &&
          r['referenceId'] == ref['id'] &&
          r['fr'] == ref['fr'] &&
          r['lang'] == db.data['lang'] &&
          r['legacy'] != true &&
          (r['text'] as String? ?? '').trim().isNotEmpty &&
          (r['validated'] == true || r['speaker'] == db.data['speaker']),
    )
    .toList();

bool _usableTake(Local db, Entry r) =>
    r['sha'] != null &&
    r['audioText'] == r['text'] &&
    (r['audioValidated'] == true ||
        (r['speaker'] == db.data['speaker'] && r['voiceChecked'] == true));

typedef _Sample = ({String path, String hash, String key});

List<_Sample> _samples(
  Local db,
  Iterable<Entry> rows,
  String Function(Entry) key,
) => [
  for (final r in rows.toList().reversed)
    if (_usableTake(db, r))
      (path: db.wav(r['id']), hash: r['sha'] as String, key: key(r)),
];

/// Text of the closest verified take for this reference, or null when unsure.
Future<String?> suggestVoice(Local db, Entry ref, Uint8List wav) {
  final samples = _samples(
    db,
    translationsFor(db, ref),
    (r) => '${r['text']}\u0000${r['variant'] ?? r['id']}',
  );
  if (samples.isEmpty) return Future.value();
  return Isolate.run(() => _match(wav, samples))
      .then((hit) => hit?.substring(0, hit.indexOf('\u0000')));
}

/// A voice heard without a chosen reference: local text and its French
/// meaning, found among all active references of the current language.
/// Only a suggestion, never a validation. Close pronunciation variants
/// (other tone/meaning) are never merged: ambiguity returns null.
Future<({String text, String fr, String referenceId})?> identifyVoice(
  Local db,
  Uint8List wav,
) async {
  final refs = {
    for (final r in db.refs)
      if (r['active'] == 1) r['id']: r,
  };
  final rows = [
    for (final r in db.rows)
      if (refs.containsKey(r['referenceId']) &&
          r['fr'] == refs[r['referenceId']]!['fr'] &&
          r['lang'] == db.data['lang'] &&
          r['legacy'] != true &&
          (r['text'] as String? ?? '').trim().isNotEmpty &&
          (r['validated'] == true || r['speaker'] == db.data['speaker']))
        r,
  ];
  final samples = _samples(
    db,
    rows,
    (r) =>
        '${r['referenceId']}\u0000${r['text']}\u0000${r['variant'] ?? r['id']}',
  );
  if (samples.isEmpty) return null;
  final hit = await Isolate.run(() => _match(wav, samples));
  if (hit == null) return null;
  final parts = hit.split('\u0000');
  final id = parts[0];
  return (text: parts[1], fr: refs[id]!['fr'] as String, referenceId: id);
}

String? _match(Uint8List wav, List<_Sample> samples) {
  return _rank(_features(wav), samples);
}

String? _rank(List<List<double>> query, List<_Sample> samples) {
  if (query.isEmpty) return null;
  final scores = <String, double>{};
  for (final s in samples) {
    try {
      final bytes = File(s.path).readAsBytesSync();
      if (sha256.convert(bytes).toString() != s.hash) continue;
      final frames = _features(bytes);
      if (frames.isEmpty) continue;
      final score = _distance(query, frames);
      scores[s.key] = min(scores[s.key] ?? double.infinity, score);
    } on FileSystemException {
      continue;
    } on FormatException {
      continue;
    }
  }
  final ranked = scores.entries.toList()
    ..sort((a, b) => a.value.compareTo(b.value));
  // Conservative heuristic, never an automatic validation.
  if (ranked.isEmpty ||
      ranked.first.value > .14 ||
      ranked.length > 1 && ranked[1].value - ranked.first.value < .035) {
    return null;
  }
  return ranked.first.key;
}

// Normalized spectral envelopes from the app's 16 kHz PCM captures.
// Sample up to 64 windows across the detected speech interval.
List<List<double>> _features(Uint8List wav, {(int, int)? range}) {
  final signal = Signal.read(wav);
  final data = ByteData.sublistView(wav);
  if (data.getUint32(36, Endian.little) != 0x61746164) return [];
  final from = range == null
      ? (signal.bounds.start * 16000).round()
      : range.$1 * 160;
  final end =
      (range == null ? (signal.bounds.end * 16000).floor() : range.$2 * 160) -
      320;
  if (end <= from || end + 320 > (wav.length - 44) ~/ 2) return [];
  final frames = <List<double>>[];
  final factors = [
    for (int i = 0; i < 48; i++) 2 * cos(2 * pi * 100 * pow(1.09, i) / 16000),
  ];
  final window = [
    for (int i = 0; i < 320; i++) .5 - .5 * cos(2 * pi * i / 319),
  ];
  for (int k = 0; k < 64; k++) {
    final offset = from + (end - from) * k ~/ 63;
    final x = [
      for (int i = 0; i < 320; i++)
        data.getInt16(44 + 2 * (offset + i), Endian.little) * window[i] / 32768,
    ];
    final bands = List.filled(16, 0.0);
    for (int j = 0; j < factors.length; j++) {
      double a = 0, b = 0;
      for (final v in x) {
        final y = v + factors[j] * a - b;
        b = a;
        a = y;
      }
      bands[j ~/ 3] += max(0.0, a * a + b * b - factors[j] * a * b);
    }
    final total = bands.reduce((a, b) => a + b);
    if (total < .01) continue;
    final values = bands.map((v) => log(1 + 100 * v / total)).toList();
    final norm = sqrt(values.fold<double>(0, (s, v) => s + v * v));
    frames.add(values.map((v) => v / norm).toList());
  }
  return frames.length < 5 ? [] : frames;
}

// Dynamic time warping accommodates differences in pronunciation speed.
double _distance(List<List<double>> a, List<List<double>> b) {
  var prev = List.filled(b.length + 1, double.infinity)..[0] = 0;
  for (final x in a) {
    final next = List.filled(b.length + 1, double.infinity);
    for (int j = 1; j <= b.length; j++) {
      double dot = 0;
      for (int i = 0; i < x.length; i++) {
        dot += x[i] * b[j - 1][i];
      }
      next[j] = 1 - dot + min(prev[j - 1], .03 + min(prev[j], next[j - 1]));
    }
    prev = next;
  }
  return prev.last / max(a.length, b.length);
}

/// Spectral similarity only. Never interpreted as identity or a vote.
Future<double> compareRecordings(
  String pathA,
  String shaA,
  String pathB,
  String shaB,
) => Isolate.run(() {
  List<List<double>> read(String path, String hash) {
    final bytes = File(path).readAsBytesSync();
    if (sha256.convert(bytes).toString() != hash) {
      throw const FormatException('Prise modifiée.');
    }
    final frames = _features(bytes);
    if (frames.isEmpty) throw const FormatException('Signal trop faible.');
    return frames;
  }

  return (1 - _distance(read(pathA, shaA), read(pathB, shaB)))
      .clamp(0.0, 1.0)
      .toDouble();
});

/// For prompted phrases only, recognize separate words using the local
/// vocabulary. Never fill a gap by copying a translation from the prompt.
Future<String?> recognizePrompt(Local db, Entry ref, Uint8List wav) async {
  final profile = db.profile(db.data['lang']);
  final tokens = profile.words(frenchKey(ref['fr']));
  if (tokens.length < 2 || tokens.length > 12) {
    return suggestVoice(db, ref, wav);
  }
  final active = {
    for (final e in db.refs)
      if (e['active'] == 1) e['id']: e['fr'],
  };
  final groups = <String, List<_Sample>>{};
  for (final row in db.rows) {
    if (row['lang'] != db.data['lang'] ||
        row['legacy'] == true ||
        row['fr'] is! String ||
        active[row['referenceId']] != row['fr'] ||
        row['text'] == '' ||
        (row['validated'] != true && row['speaker'] != db.data['speaker']) ||
        !_usableTake(db, row)) {
      continue;
    }
    final word = frenchKey(row['fr']);
    if (!tokens.contains(word)) continue;
    (groups[word] ??= []).add((
      path: db.wav(row['id']),
      hash: row['sha'],
      key: '${row['text']}\u0000${row['variant'] ?? row['id']}',
    ));
  }
  if (tokens.any((t) => !groups.containsKey(t))) {
    return suggestVoice(db, ref, wav);
  }
  final phrase = await Isolate.run(() {
    final peaks = Signal.read(wav).peaks;
    final ranges = <(int, int)>[];
    var first = -1, last = -1;
    for (int i = 0; i < peaks.length; i++) {
      if (peaks[i] < .025) continue;
      if (last >= 0 && i - last >= 30) {
        ranges.add((first, last + 1));
        first = -1;
      }
      if (first < 0) first = i;
      last = i;
    }
    if (first >= 0) ranges.add((first, last + 1));
    if (ranges.length != tokens.length) return null;
    final words = <String>[];
    for (final (i, range) in ranges.indexed) {
      if (range.$2 - range.$1 < 12) return null;
      final frames = _features(wav, range: range);
      final match = _rank(frames, groups[tokens[i]]!);
      if (match == null) return null;
      words.add(match.split('\u0000').first);
    }
    return words.join(' ');
  });
  if (phrase != null) return phrase;
  return suggestVoice(db, ref, wav);
}
