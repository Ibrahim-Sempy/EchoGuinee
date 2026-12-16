import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:audio_session/audio_session.dart';
import 'package:crypto/crypto.dart';
import 'package:just_audio/just_audio.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:record/record.dart';

/// Single owner of microphone and playback across all routes.
class HumanAudio {
  HumanAudio._();
  static final shared = HumanAudio._();
  Process? _linux;
  AudioPlayer? _player;
  AudioRecorder? _mic;
  StreamSubscription? _capture, _interruptions;
  final _pcm = BytesBuilder(copy: false);
  int generation = 0;
  bool recording = false;
  Future<void> stopPlayback() async {
    generation++;
    if (!recording) {
      _linux?.kill();
      _linux = null;
    }
    final old = _player;
    _player = null;
    await old?.dispose();
  }

  Future<bool> play(File file, String expected) async {
    if (recording) return false;
    final token = generation + 1;
    await stopPlayback();
    if (token != generation || recording) return false;
    if (sha256.convert(await file.readAsBytes()).toString() != expected) {
      throw const FormatException('Fichier différent de la prise attendue.');
    }
    if (token != generation) return false;
    if (Platform.isLinux) {
      final p = await Process.start('aplay', ['-q', file.path]);
      if (token != generation) {
        p.kill();
        return false;
      }
      _linux = p;
      final code = await p.exitCode;
      if (token != generation) return false;
      _linux = null;
      if (code != 0) throw const FormatException('Lecture indisponible.');
      return true;
    }
    final a = _player = AudioPlayer();
    await a.setFilePath(file.path);
    if (token != generation) return false;
    await a.play();
    return token == generation &&
        a.processingState == ProcessingState.completed;
  }

  Future<void> start(
    void Function(double, double) sample,
    void Function() interrupted,
  ) async {
    if (recording) throw const FormatException('Micro déjà utilisé.');
    recording = true;
    _pcm.clear();
    try {
      final oldProcess = _linux;
      _linux = null;
      oldProcess?.kill();
      await stopPlayback();
      late Stream<List<int>> stream;
      if (Platform.isLinux) {
        final p = _linux = await Process.start('arecord', [
          '-q',
          '-t',
          'raw',
          '-f',
          'S16_LE',
          '-c',
          '1',
          '-r',
          '16000',
        ]);
        stream = p.stdout;
      } else {
        if (Platform.isAndroid &&
            !await Permission.microphone.request().isGranted) {
          throw const FormatException(
            'Autorisez le micro dans les réglages, puis réessayez.',
          );
        }
        final mic = _mic = AudioRecorder();
        if (!await mic.hasPermission()) {
          throw const FormatException(
            'Accès au micro refusé. Vérifiez les réglages.',
          );
        }
        final session = await AudioSession.instance;
        await session.configure(const AudioSessionConfiguration.speech());
        _interruptions = session.interruptionEventStream.listen((e) {
          if (e.begin && recording) interrupted();
        });
        stream = await mic.startStream(
          const RecordConfig(
            encoder: AudioEncoder.pcm16bits,
            sampleRate: 16000,
            numChannels: 1,
          ),
        );
      }
      _capture = stream.listen(
        (chunk) {
          if (!recording || chunk.isEmpty) return;
          final bytes = Uint8List.fromList(
            chunk.take(min(640000 - _pcm.length, chunk.length)).toList(),
          );
          _pcm.add(bytes);
          final b = ByteData.sublistView(bytes);
          var peak = 0;
          for (int i = 0; i + 1 < bytes.length; i += 2) {
            peak = max(peak, b.getInt16(i, Endian.little).abs());
          }
          sample(peak / 32768, _pcm.length / 32000);
        },
        onError: (_) {
          if (recording) interrupted();
        },
        onDone: () {
          if (recording) interrupted();
        },
      );
    } catch (_) {
      await finish();
      rethrow;
    }
  }

  Future<Uint8List> finish() async {
    recording = false;
    await _interruptions?.cancel();
    _interruptions = null;
    await _capture?.cancel();
    _capture = null;
    _linux?.kill(ProcessSignal.sigint);
    _linux = null;
    final mic = _mic;
    _mic = null;
    try {
      await mic?.stop();
    } finally {
      await mic?.dispose();
    }
    final pcm = _pcm.takeBytes();
    return wrapPcm(pcm);
  }

  static Uint8List wrapPcm(Uint8List pcm) {
    final size = pcm.lengthInBytes & ~1;
    final wav = Uint8List(44 + size);
    final b = ByteData.sublistView(wav);
    void put(int offset, int value) =>
        b.setUint32(offset, value, Endian.little);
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
}
