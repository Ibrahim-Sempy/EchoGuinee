import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'dart:convert';
import 'db.dart';
import 'package:unorm_dart/unorm_dart.dart' as unicode;
import 'wav.dart';

// Produce a single preview, leaving the signed source files untouched.
Future<Uint8List> joinVoiceClips(
  AppDb db,
  List<Map<String, dynamic>> rows,
  String language,
  String consentId,
) async {
  final pcm = BytesBuilder(copy: false);
  final cache = <String, Uint8List>{};
  if (rows.isEmpty || rows.length > 64) {
    throw const FormatException('Choisissez de 1 à 64 extraits.');
  }
  for (final row in rows) {
    final id = row['id'] as String;
    final item = await db.byId(id);
    if (item == null || item.audioPath == null || item.status != 'pending') {
      throw const FormatException('Prise non disponible.');
    }
    final meta = jsonDecode(item.metaJson);
    if (meta['consent_id'] != consentId ||
        meta['language'] != language ||
        meta['transcription'] != row['text'] ||
        meta['_localSha256'] != row['sha']) {
      throw const FormatException('Version différente.');
    }
    final bytes = cache[id] ??= await File(item.audioPath!).readAsBytes();
    if (sha256.convert(bytes).toString() != row['sha'] ||
        row['audioText'] != row['text'] ||
        row['text'] == '' ||
        row['lang'] != language) {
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
  return wrapPcm(pcm.takeBytes());
}

Uint8List wrapPcm(Uint8List pcm) {
  final size = pcm.lengthInBytes & ~1;
  final wav = Uint8List(44 + size);
  final b = ByteData.sublistView(wav);
  void put(int offset, int value) => b.setUint32(offset, value, Endian.little);
  void short(int offset, int value) =>
      b.setUint16(offset, value, Endian.little);
  put(0, 0x46464952);
  put(4, size + 36);
  put(8, 0x45564157);
  put(12, 0x20746d66);
  put(16, 16);
  short(20, 1);
  short(22, 1);
  put(24, 16000);
  put(28, 32000);
  short(32, 2);
  short(34, 16);
  put(36, 0x61746164);
  put(40, size);
  wav.setRange(44, 44 + size, pcm);
  return wav;
}

extension LocalPhrases on AppDb {
  /// Seules les prises confirmées encore présentes sur ce téléphone sont lues.
  Future<Uint8List> composeLocal(
    String text, {
    required String language,
    required String consentId,
    bool french = false,
  }) async {
    final clips = <Map<String, dynamic>>[];
    for (final item in await toSend()) {
      if (item.status != 'pending' ||
          item.audioPath == null ||
          item.kind != 'recording') {
        continue;
      }
      final meta = jsonDecode(item.metaJson);
      final transcript = meta['transcription'];
      if (meta['language'] != language ||
          meta['consent_id'] != consentId ||
          transcript is! String ||
          transcript.trim().isEmpty ||
          meta['_localSha256'] == null) {
        continue;
      }
      clips.add({
        'id': item.id,
        'lang': language,
        'text': transcript,
        'audioText': transcript,
        'sha': meta['_localSha256'],
        'fr': meta['prompt_id'] == null ? '' : item.label,
      });
    }
    final plan = selectClips(text, clips, french: french);
    for (final row in plan) {
      final item = await byId(row['id']);
      if (item?.audioPath == null) {
        throw const FormatException('Prise indisponible.');
      }
      final signal = analyzeWav(await File(item!.audioPath!).readAsBytes());
      if (!signal.sendable) throw const FormatException('Son non conforme.');
      row['start'] = signal.speechStart ?? 0;
      row['end'] = signal.speechEnd ?? signal.duration;
    }
    return joinVoiceClips(this, plan, language, consentId);
  }
}

/// Sélectionne des extraits exacts, sans traduction ni suggestion.
List<Map<String, dynamic>> selectClips(
  String text,
  List<Map<String, dynamic>> clips, {
  bool french = false,
}) {
  String clean(String value) {
    final normalized = unicode
        .nfc(value)
        .trim()
        .replaceAll(RegExp(r'\s+'), ' ');
    return french ? normalized.toLowerCase() : normalized;
  }

  final input = clean(text);
  if (input.isEmpty || input.length > 512) return [];
  final words = input.split(' ');
  if (words.length > 64) return [];
  final byLabel = {
    for (final clip in clips) clean(clip[french ? 'fr' : 'text']): clip,
  };
  final paths = <int, List<Map<String, dynamic>>>{words.length: []};
  for (int i = words.length - 1; i >= 0; i--) {
    for (int end = words.length; end > i; end--) {
      final rest = paths[end];
      if (rest == null) continue;
      final clip = byLabel[words.sublist(i, end).join(' ')];
      if (clip != null &&
          (paths[i] == null || paths[i]!.length > rest.length + 1)) {
        paths[i] = [clip, ...rest];
      }
    }
  }
  return paths[0] ?? [];
}
