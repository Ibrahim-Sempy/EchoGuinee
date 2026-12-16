import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'human_audio.dart';
import 'local.dart';

// Produce a single preview, leaving the signed source files untouched.
Future<Uint8List> joinVoiceClips(Local db, List<Entry> rows) async {
  final pcm = BytesBuilder(copy: false);
  final cache = <String, Uint8List>{};
  if (rows.isEmpty || rows.length > 64) {
    throw const FormatException('Choisissez de 1 à 64 extraits.');
  }
  for (final row in rows) {
    final id = row['id'] as String;
    final bytes = cache[id] ??= await File(db.wav(id)).readAsBytes();
    if (sha256.convert(bytes).toString() != row['sha'] ||
        row['audioText'] != row['text'] ||
        row['text'] == '' ||
        row['lang'] != db.data['lang']) {
      throw const FormatException('Cette prise ne correspond plus au texte.');
    }
    final data = ByteData.sublistView(bytes);
    int word(int i) => data.getUint32(i, Endian.little);
    int short(int i) => data.getUint16(i, Endian.little);
    if (bytes.length < 44 ||
        word(0) != 0x46464952 ||
        word(8) != 0x45564157 ||
        word(4) + 8 != bytes.length) {
      throw const FormatException('WAV incomplet.');
    }
    bool valid = false, added = false;
    for (int i = 12; i + 8 <= bytes.length;) {
      final size = word(i + 4), start = i + 8;
      if (start + size > bytes.length) {
        throw const FormatException('Audio tronqué.');
      }
      if (word(i) == 0x20746d66 && size >= 16) {
        valid =
            short(start) == 1 &&
            short(start + 2) == 1 &&
            word(start + 4) == 16000 &&
            short(start + 14) == 16;
      }
      if (valid && word(i) == 0x61746164) {
        final from = ((row['start'] as num) * 16000).round() * 2;
        final to = ((row['end'] as num) * 16000).round() * 2;
        if (from < 0 || to <= from || to > size || size.isOdd) {
          throw const FormatException('Limites de la prise incorrectes.');
        }
        if (pcm.length + to - from > 32000 * 120) {
          throw const FormatException('La phrase dépasse deux minutes.');
        }
        if (pcm.isNotEmpty) pcm.add(Uint8List(3200));
        pcm.add(Uint8List.sublistView(bytes, start + from, start + to));
        added = true;
        break;
      }
      i = start + size + size % 2;
    }
    if (!added) throw const FormatException('Format audio incompatible.');
  }
  return HumanAudio.wrapPcm(pcm.takeBytes());
}

Future<void> playPhrase(Local db, List<Entry> rows) async {
  final audio = HumanAudio.shared;
  final token = audio.generation + 1;
  await audio.stopPlayback();
  if (token != audio.generation) return;
  final bytes = await joinVoiceClips(db, rows);
  if (token != audio.generation) return;
  final dir = await Directory.systemTemp.createTemp('echo-preview-');
  try {
    final file = await File('${dir.path}/phrase.wav').writeAsBytes(bytes);
    if (token == audio.generation) {
      await audio.play(file, sha256.convert(bytes).toString());
    }
  } finally {
    await dir.delete(recursive: true);
  }
}
