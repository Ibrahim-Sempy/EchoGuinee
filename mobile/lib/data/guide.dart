// Guide vocal : pour un public qui ne lit pas, chaque écran clé a un bouton « écouter ».
// 1. Consigne audio enregistrée par l'équipe dans la langue choisie (gardée sur le téléphone pour le hors-ligne).
// 2. Sinon, lecture à voix haute du texte français par la synthèse vocale du téléphone (Android).
// 3. Sinon, rien : on ne fait pas semblant (le bouton le montre).
import 'dart:async';
import 'dart:io';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import 'api.dart';
import 'session.dart';

/// D'où vient ce qu'on a entendu.
enum GuideSource { recorded, french, none }

abstract class VoiceGuide {
  /// Clé de la consigne en cours de lecture (null : silence).
  ValueListenable<String?> get current;

  /// Joue la consigne [key] ; [french] est lu à voix haute si elle n'existe pas encore dans la langue.
  Future<GuideSource> say(String key, String french);
  Future<void> stop();

  /// Garde sur le téléphone les consignes enregistrées (pour les écouter sans réseau).
  Future<void> prefetch(Iterable<String> keys);
}

final voiceGuideProvider = Provider<VoiceGuide>((ref) {
  final g = AudioVoiceGuide(() => ref.read(sessionProvider));
  ref.onDispose(g.dispose);
  return g;
});

class AudioVoiceGuide implements VoiceGuide {
  AudioVoiceGuide(this.session);
  final Session Function() session;
  final _current = ValueNotifier<String?>(null);
  final _player = AudioPlayer();
  static const _tts = MethodChannel('echoguinee/tts');
  int _turn = 0;
  Completer<void>? _playing;

  @override
  ValueListenable<String?> get current => _current;

  Future<Directory> _dir(String lang) async {
    final d = Directory('${(await getApplicationSupportDirectory()).path}/consignes/$lang');
    if (!d.existsSync()) d.createSync(recursive: true);
    return d;
  }

  /// Fichier local de la consigne, téléchargé si besoin. null : pas (encore) enregistrée dans cette langue.
  Future<File?> _file(String key, {bool refresh = false}) async {
    final s = session();
    final lang = s.lang;
    if (lang == null) return null;
    final d = await _dir(lang);
    final f = File('${d.path}/$key.wav');
    final none = File('${d.path}/$key.none'); // « pas encore enregistrée » : on revérifie au bout d'un jour
    final fresh = DateTime.now().subtract(const Duration(days: 1));
    if (!refresh) {
      if (f.existsSync() && f.lastModifiedSync().isAfter(fresh)) return f;
      if (none.existsSync() && none.lastModifiedSync().isAfter(fresh)) return f.existsSync() ? f : null;
    }
    try {
      final r = await s.api().bytes('/instructions/${Uri.encodeComponent(key)}?lang=${Uri.encodeComponent(lang)}');
      await f.writeAsBytes(r.bytes, flush: true);
      if (none.existsSync()) none.deleteSync();
      return f;
    } on ApiException catch (e) {
      if (e.status == 404) {
        if (f.existsSync()) f.deleteSync();
        none.writeAsStringSync('');
        return null;
      }
      return f.existsSync() ? f : null; // hors connexion : la dernière version gardée
    }
  }

  @override
  Future<GuideSource> say(String key, String french) async {
    await stop();
    final turn = ++_turn;
    _current.value = key;
    try {
      final f = await _file(key);
      if (turn != _turn) return GuideSource.none;
      if (f != null) {
        final done = _playing = Completer<void>();
        final sub = _player.onPlayerComplete.listen((_) => done.isCompleted ? null : done.complete());
        try {
          await _player.play(DeviceFileSource(f.path));
          await done.future;
        } finally {
          await sub.cancel();
        }
        return GuideSource.recorded;
      }
      final r = await _tts.invokeMethod<String>('speak', {'text': french, 'lang': 'fr-FR'});
      return r == 'done' || r == 'stopped' ? GuideSource.french : GuideSource.none;
    } on MissingPluginException {
      return GuideSource.none; // pas de synthèse vocale sur cette plateforme
    } on PlatformException {
      return GuideSource.none;
    } finally {
      if (turn == _turn) _current.value = null;
    }
  }

  @override
  Future<void> stop() async {
    _turn++;
    _current.value = null;
    final p = _playing;
    if (p != null && !p.isCompleted) p.complete();
    await _player.stop();
    try {
      await _tts.invokeMethod('stop');
    } on MissingPluginException {
      // pas de synthèse vocale ici
    } on PlatformException {
      // idem
    }
  }

  @override
  Future<void> prefetch(Iterable<String> keys) async {
    for (final k in keys) {
      try {
        await _file(k);
      } catch (_) {
        return; // réseau absent : on réessaiera plus tard
      }
    }
  }

  void dispose() {
    _player.dispose();
    _current.dispose();
  }
}
