// État du contributeur sur l'appareil (préférences locales) : serveur, langue, jeton pseudonyme,
// code locuteur, consentement actif, et caches du catalogue (langues, phrases) pour le hors-ligne.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';
import 'images.dart';

/// Adresse par défaut : --dart-define=ECHO_API=http://IP:3000 au build ; sinon l'émulateur Android
/// joint le PC via 10.0.2.2 ; sur ordinateur, la machine locale. Modifiable dans « Réglages ».
String defaultApiBase() {
  const fromBuild = String.fromEnvironment('ECHO_API');
  if (fromBuild.isNotEmpty) return fromBuild;
  if (!kIsWeb && Platform.isAndroid) return 'http://10.0.2.2:3000';
  return 'http://127.0.0.1:3000';
}

class Session {
  const Session({
    required this.apiBase,
    this.lang,
    this.langName,
    this.token,
    this.pseudonym,
    this.speakerCode,
    this.consentId,
    this.consentUses = const [],
  });

  final String apiBase;
  final String? lang;
  final String? langName;
  final String? token;
  final String? pseudonym;
  final String? speakerCode;
  final String? consentId;
  final List<String> consentUses;

  bool get hasProfile => token != null && speakerCode != null;
  bool get canRecord => lang != null && hasProfile && consentId != null;

  Api api() => Api(apiBase, token: token);
}

final prefsProvider = Provider<SharedPreferences>((ref) => throw UnimplementedError('prefs non initialisées'));

final sessionProvider = NotifierProvider<SessionNotifier, Session>(SessionNotifier.new);

class SessionNotifier extends Notifier<Session> {
  SharedPreferences get _p => ref.read(prefsProvider);

  @override
  Session build() {
    final p = ref.watch(prefsProvider);
    return Session(
      apiBase: p.getString('eg.api') ?? defaultApiBase(),
      lang: p.getString('eg.lang'),
      langName: p.getString('eg.langName'),
      token: p.getString('eg.token'),
      pseudonym: p.getString('eg.pseudonym'),
      speakerCode: p.getString('eg.speaker'),
      consentId: p.getString('eg.consent'),
      consentUses: p.getStringList('eg.consentUses') ?? const [],
    );
  }

  Future<void> _set(String key, String? value) =>
      value == null ? _p.remove(key) : _p.setString(key, value);

  Future<void> setApiBase(String base) async {
    await _set('eg.api', base.trim().replaceAll(RegExp(r'/+$'), ''));
    ref.invalidateSelf();
  }

  Future<void> setLanguage(String iso, String name) async {
    await _set('eg.lang', iso);
    await _set('eg.langName', name);
    ref.invalidateSelf();
  }

  /// Inscription anonyme de l'appareil (aucune donnée personnelle), une seule fois.
  Future<String> ensureDevice() async {
    final existing = state.token;
    if (existing != null) return existing;
    final res = await Api(state.apiBase).send('POST', '/auth/device', {'device_label': 'mobile-${Platform.operatingSystem}'});
    await _set('eg.token', res['token'] as String);
    await _set('eg.pseudonym', (res['user'] as Map)['pseudonym'] as String?);
    ref.invalidateSelf();
    return res['token'] as String;
  }

  Future<void> setSpeaker(String code) async {
    await _set('eg.speaker', code);
    ref.invalidateSelf();
  }

  Future<void> setConsent(String? id, List<String> uses) async {
    await _set('eg.consent', id);
    if (id == null) {
      await _p.remove('eg.consentUses');
    } else {
      await _p.setStringList('eg.consentUses', uses);
    }
    ref.invalidateSelf();
  }

  // ---- caches du catalogue (lecture hors ligne)
  List<dynamic> cached(String key) {
    final raw = _p.getString('eg.cache.$key');
    if (raw == null) return const [];
    try {
      return jsonDecode(raw) as List<dynamic>;
    } on FormatException {
      return const [];
    }
  }

  Future<void> cache(String key, List<dynamic> value) => _p.setString('eg.cache.$key', jsonEncode(value));

  /// Garde les phrases à dire sur l'appareil dès qu'il y a du réseau.
  Future<void> prefetchCatalog() async {
    final api = state.api();
    try {
      await cache('languages', await api.get('/languages') as List);
      for (final kind in const ['sentence', 'game', 'image']) {
        await cache('prompts.$kind', await api.get('/prompts?kind=$kind') as List);
      }
      // Images du module « Images » : gardées sur l'appareil pour le hors-ligne.
      for (final pr in cached('prompts.image')) {
        final img = pr['image'];
        if (img is Map) await ensureImage(api, img['id'] as int, img['url'] as String);
      }
    } on ApiException {
      // hors connexion : on garde les caches existants
    }
  }
}
