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
    this.pendingSpeaker = false,
    this.pendingConsent = false,
  });

  final String apiBase;
  final String? lang;
  final String? langName;
  final String? token;
  final String? pseudonym;
  final String? speakerCode;
  final String? consentId;
  final List<String> consentUses;

  /// Fiche de voix ou accord donnés hors connexion, pas encore envoyés au serveur.
  final bool pendingSpeaker, pendingConsent;
  bool get pendingSetup => pendingSpeaker || pendingConsent;

  bool get hasProfile => (token != null && speakerCode != null) || pendingSpeaker;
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
      pendingSpeaker: p.containsKey('eg.pending.speaker'),
      pendingConsent: p.containsKey('eg.pending.consent'),
    );
  }

  // ---- premier lancement sans réseau : fiche et accord gardés sur le téléphone, envoyés plus tard
  Future<void> saveSpeakerOffline(Map<String, dynamic> body) async {
    await _p.setString('eg.pending.speaker', jsonEncode(body));
    await cacheObj('speaker', body);
    ref.invalidateSelf();
  }

  Future<void> saveConsentOffline(Map<String, dynamic> body) async {
    await _p.setString('eg.pending.consent', jsonEncode(body));
    await setConsent(body['id'] as String, (body['uses'] as List).cast<String>());
  }

  /// Envoie ce qui a été fait hors connexion (inscription, fiche, accord), dans l'ordre.
  /// Lève ApiException(0) tant que le serveur est injoignable ; renvoie true quand tout est envoyé.
  Future<bool> completeSetup() async {
    if (!state.pendingSetup) return true;
    await ensureDevice();
    final speaker = _p.getString('eg.pending.speaker');
    if (speaker != null) {
      final sp = (await state.api().send('PUT', '/me/speaker', jsonDecode(speaker)) as Map).cast<String, dynamic>();
      await cacheObj('speaker', sp);
      await _set('eg.speaker', sp['code'] as String);
      await _p.remove('eg.pending.speaker');
      ref.invalidateSelf();
    }
    final consent = _p.getString('eg.pending.consent');
    if (consent != null) {
      await state.api().send('POST', '/consents', jsonDecode(consent)); // idempotent : même identifiant
      await _p.remove('eg.pending.consent');
      ref.invalidateSelf();
    }
    return true;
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

  /// Dernière réponse connue d'un écran (Défis, progression…) pour l'afficher hors connexion.
  Map<String, dynamic>? cachedObj(String key) {
    final raw = _p.getString('eg.obj.$key');
    if (raw == null) return null;
    try {
      return (jsonDecode(raw) as Map).cast<String, dynamic>();
    } on FormatException {
      return null;
    }
  }

  DateTime? cachedAt(String key) => DateTime.tryParse(_p.getString('eg.objAt.$key') ?? '');

  Future<void> cacheObj(String key, Map<String, dynamic> value) async {
    await _p.setString('eg.obj.$key', jsonEncode(value));
    await _p.setString('eg.objAt.$key', DateTime.now().toIso8601String());
  }

  /// GET en ligne, sinon dernière réponse gardée. Renvoie (données, horsLigne).
  Future<(Map<String, dynamic>?, bool)> getOrCached(String path, String key) async {
    try {
      final r = (await state.api().get(path) as Map).cast<String, dynamic>();
      await cacheObj(key, r);
      return (r, false);
    } on ApiException catch (e) {
      if (e.status != 0) rethrow;
      return (cachedObj(key), true);
    }
  }

  // ---- pseudonyme
  Future<void> setPseudonym(String value) async {
    await ensureDevice();
    final r = await state.api().send('PUT', '/auth/me/pseudonym', {'pseudonym': value});
    await _set('eg.pseudonym', (r as Map)['pseudonym'] as String?);
    ref.invalidateSelf();
  }

  Future<void> refreshPseudonym() async {
    if (state.token == null) return;
    try {
      final r = await state.api().get('/auth/me');
      final v = (r as Map)['pseudonym'] as String?;
      if (v != null && v != state.pseudonym) {
        await _set('eg.pseudonym', v);
        ref.invalidateSelf();
      }
    } on ApiException {
      // hors connexion
    }
  }

  // ---- quiz hors connexion : questions gardées + réponses en attente d'envoi
  List<Map<String, dynamic>> pendingQuiz() =>
      [for (final x in (jsonDecode(_p.getString('eg.quiz.pending') ?? '[]') as List)) (x as Map).cast<String, dynamic>()];

  Future<void> queueQuiz(String questionId, String choice) async {
    final l = pendingQuiz()..add({'question_id': questionId, 'choice': choice, 'offline': true});
    await _p.setString('eg.quiz.pending', jsonEncode(l.length > 200 ? l.sublist(l.length - 200) : l));
  }

  /// Envoie les réponses jouées hors connexion ; renvoie les pièces gagnées.
  Future<int> flushQuiz() async {
    final l = pendingQuiz();
    if (l.isEmpty || state.token == null) return 0;
    var coins = 0, sent = 0;
    try {
      for (final a in l) {
        try {
          final r = await state.api().send('POST', '/quiz/answer', a);
          coins += ((r as Map)['coins'] as int?) ?? 0;
        } on ApiException catch (e) {
          if (e.status == 0) rethrow; // plus de réseau : on garde le reste
        }
        sent++;
      }
    } on ApiException {
      // hors connexion
    }
    await _p.setString('eg.quiz.pending', jsonEncode(l.sublist(sent)));
    return coins;
  }

  Future<void> prefetchQuiz() async {
    if (state.token == null) return;
    try {
      await cacheObj('quiz.pack', (await state.api().get('/quiz/pack') as Map).cast<String, dynamic>());
    } on ApiException {
      // hors connexion
    }
  }

  /// Catalogue embarqué dans l'application (langues, phrases, missions, texte du consentement) :
  /// installé seulement là où rien n'a encore été reçu du serveur. Le serveur le remplace dès qu'il répond.
  Future<void> installOfflineCatalog(String json) async {
    final cat = (jsonDecode(json) as Map).cast<String, dynamic>();
    for (final key in const ['languages', 'prompts.sentence', 'prompts.game']) {
      if (cached(key).isEmpty && cat[key] is List) await cache(key, cat[key] as List);
    }
    if (cachedObj('consent.doc') == null && cat['consent'] is Map) {
      await cacheObj('consent.doc', (cat['consent'] as Map).cast<String, dynamic>());
    }
  }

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
      await prefetchQuiz();
      await flushQuiz();
    } on ApiException {
      // hors connexion : on garde les caches existants
    }
  }
}
