// Sous-titres en direct pendant l'enregistrement, avec la reconnaissance vocale du téléphone.
// Honnêteté : les téléphones reconnaissent le français (et d'autres grandes langues), PAS encore le pular,
// le soussou, le maninka, le kissi, le guerzé ou le toma : c'est ce que le corpus EchoGuinée permettra.
// Le texte reconnu n'est jamais envoyé sans action de la personne (bouton « Copier dans ma transcription »).
// Confidentialité : le service du téléphone (souvent Google) peut traiter le son sur ses serveurs ;
// l'activation demande donc un accord explicite, mémorisé sur l'appareil.
// Sécurité : sur certains Android, le micro ne peut pas servir à deux à la fois. Si l'enregistrement
// revient muet alors que des mots ont été reconnus, l'écran d'enregistrement coupe les sous-titres.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:speech_to_text/speech_recognition_error.dart';
import 'package:speech_to_text/speech_recognition_result.dart';
import 'package:speech_to_text/speech_to_text.dart';

const captionLangs = [('fr_FR', 'Français'), ('en_US', 'Anglais')];
const defaultCaptionLang = 'fr_FR'; // le français par défaut

class CaptionPrefs {
  static const _ok = 'eg.captionOk', _lang = 'eg.captionLang';
  static Future<(bool, String)> load() async {
    final p = await SharedPreferences.getInstance();
    return (p.getBool(_ok) ?? false, p.getString(_lang) ?? defaultCaptionLang);
  }

  static Future<void> setEnabled(bool v) async => (await SharedPreferences.getInstance()).setBool(_ok, v);
  static Future<void> setLang(String v) async => (await SharedPreferences.getInstance()).setString(_lang, v);
}

/// Sous-titreur (remplaçable dans les tests).
abstract class Captioner {
  /// Vrai si le téléphone dispose d'une reconnaissance vocale.
  Future<bool> init();

  /// Démarre l'écoute ; renvoie false si indisponible.
  Future<bool> start(String locale, void Function(String text) onText, void Function(String message) onError);

  /// Arrête et renvoie tout le texte reconnu.
  Future<String> stop();
}

final captionsFactoryProvider = Provider<Captioner Function()>((ref) => LiveCaptions.new);

class LiveCaptions implements Captioner {
  final SpeechToText _stt = SpeechToText();
  bool _ready = false, _running = false;
  String _locale = defaultCaptionLang, _committed = '', _current = '';
  void Function(String text)? _onText;
  void Function(String message)? _onError;

  String get text => '$_committed $_current'.trim();

  @override
  Future<bool> init() async {
    if (_ready) return true;
    try {
      _ready = await _stt.initialize(onStatus: _status, onError: _error);
    } catch (_) {
      _ready = false; // plateforme sans reconnaissance vocale
    }
    return _ready;
  }

  @override
  Future<bool> start(String locale, void Function(String text) onText, void Function(String message) onError) async {
    if (!await init()) return false;
    _locale = locale;
    _committed = '';
    _current = '';
    _onText = onText;
    _onError = onError;
    _running = true;
    await _listen();
    return true;
  }

  Future<void> _listen() async {
    try {
      await _stt.listen(
        onResult: _result,
        listenOptions: SpeechListenOptions(
          localeId: _locale,
          listenFor: const Duration(seconds: 25),
          pauseFor: const Duration(seconds: 8),
          partialResults: true,
          listenMode: ListenMode.dictation,
          cancelOnError: false,
        ),
      );
    } catch (_) {
      _onError?.call('Sous-titres interrompus (l’enregistrement continue).');
    }
  }

  void _result(SpeechRecognitionResult r) {
    _current = r.recognizedWords;
    if (r.finalResult) _commit();
    _onText?.call(text);
  }

  void _commit() {
    if (_current.isNotEmpty) _committed = '$_committed $_current'.trim();
    _current = '';
  }

  void _status(String s) {
    // Le service s'arrête après un silence : on relance tant que l'enregistrement continue.
    if (_running && (s == 'done' || s == 'notListening')) {
      _commit();
      Future<void>.delayed(const Duration(milliseconds: 250), () {
        if (_running && !_stt.isListening) _listen();
      });
    }
  }

  void _error(SpeechRecognitionError e) {
    if (!_running) return;
    const quiet = {'error_no_match', 'error_speech_timeout', 'error_client'};
    if (quiet.contains(e.errorMsg)) return;
    _onError?.call(e.errorMsg == 'error_network' || e.errorMsg == 'error_network_timeout'
        ? 'Sous-titres indisponibles sans Internet (l’enregistrement continue normalement).'
        : e.errorMsg == 'error_audio' || e.errorMsg == 'error_recognizer_busy'
            ? 'Le micro est déjà utilisé : sous-titres en pause (l’enregistrement continue).'
            : 'Sous-titres interrompus (l’enregistrement continue).');
  }

  @override
  Future<String> stop() async {
    _running = false;
    try {
      await _stt.stop();
    } catch (_) {
      // déjà arrêté
    }
    _commit();
    return _committed;
  }
}
