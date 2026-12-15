// Accès au micro. L'application utilise toujours MicRecorder (paquet `record`, WAV PCM 16 kHz mono).
// L'interface permet aux tests automatisés d'injecter un enregistreur qui écrit un WAV de test.
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:record/record.dart';

abstract class VoiceRecorder {
  /// Démarre l'enregistrement dans [path]. Renvoie un message d'erreur lisible, ou null si tout va bien.
  Future<String?> start(String path);

  /// Niveau sonore courant (0 à 1).
  Stream<double> levels();

  /// Arrête et renvoie le chemin du fichier WAV écrit.
  Future<String?> stop();

  Future<void> dispose();
}

class MicRecorder implements VoiceRecorder {
  final _r = AudioRecorder();

  @override
  Future<String?> start(String path) async {
    if (!await _r.hasPermission()) {
      return 'Accès au micro refusé. Autorise le micro pour EchoGuinée dans les réglages du téléphone.';
    }
    if (!await _r.isEncoderSupported(AudioEncoder.wav)) {
      return 'Ce téléphone ne sait pas enregistrer en WAV.';
    }
    await _r.start(
      const RecordConfig(
        encoder: AudioEncoder.wav,
        sampleRate: 16000,
        numChannels: 1,
        // Son brut : pas de traitement qui déformerait la voix dans le corpus.
        autoGain: false,
        echoCancel: false,
        noiseSuppress: false,
      ),
      path: path,
    );
    return null;
  }

  @override
  Stream<double> levels() => _r
      .onAmplitudeChanged(const Duration(milliseconds: 100))
      .map((a) => a.current.isFinite ? math.pow(10, a.current / 20).toDouble().clamp(0.0, 1.0) : 0.0);

  @override
  Future<String?> stop() => _r.stop();

  @override
  Future<void> dispose() => _r.dispose();
}

final recorderFactoryProvider = Provider<VoiceRecorder Function()>((ref) => MicRecorder.new);
