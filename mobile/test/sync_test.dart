// Synchronisation contre une VRAIE API EchoGuinée (jamais un faux serveur).
// Lancer une API de test puis : flutter test --dart-define=ECHO_TEST_API=http://127.0.0.1:8020
// Sans ECHO_TEST_API, ces tests sont ignorés (et le disent).
import 'dart:ffi';
import 'dart:io';
import 'dart:math';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:echoguinee/data/api.dart';
import 'package:echoguinee/data/db.dart';
import 'package:echoguinee/data/session.dart';
import 'package:echoguinee/data/sync.dart';
import 'package:echoguinee/data/wav.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/open.dart';

const apiBase = String.fromEnvironment('ECHO_TEST_API');

void main() {
  // Hors application, Windows fournit SQLite sous le nom winsqlite3.dll.
  if (Platform.isWindows) open.overrideFor(OperatingSystem.windows, () => DynamicLibrary.open('winsqlite3.dll'));

  late AppDb db;
  late Session session;
  late Directory tmp;
  final rnd = Random();

  setUpAll(() async {
    if (apiBase.isEmpty) return;
    final anon = Api(apiBase);
    final dev = await anon.send('POST', '/auth/device', {'device_label': 'test-flutter'});
    final api = Api(apiBase, token: dev['token'] as String);
    final sp = await api.send('PUT', '/me/speaker', {'gender': 'F', 'age_band': '30-49', 'region': 'Labé', 'mother_language': 'fuf'});
    final doc = await api.get('/consent/current');
    final c = await api.send('POST', '/consents', {
      'document_version': doc['version'],
      'uses': ['research', 'education'],
      'adult_confirmed': true,
      'method': 'checkbox',
      'client': 'test',
    });
    session = Session(apiBase: apiBase, lang: 'fuf', token: dev['token'] as String, speakerCode: sp['code'] as String, consentId: c['id'] as String);
  });

  setUp(() async {
    db = AppDb(NativeDatabase.memory());
    tmp = await Directory.systemTemp.createTemp('eg_sync_');
  });

  tearDown(() async {
    await db.close();
    await tmp.delete(recursive: true);
  });

  Future<String> addItem({double seconds = 3, String? id, String status = 'pending'}) async {
    id ??= '${_hex(8)}-${_hex(4)}-4${_hex(3)}-a${_hex(3)}-${_hex(12)}';
    final path = '${tmp.path}/$id.wav';
    await File(path).writeAsBytes(makeTestWav(seconds: seconds, freq: 150 + rnd.nextInt(400).toDouble()));
    await db.upsert(OutboxItemsCompanion.insert(
      id: id,
      status: status,
      metaJson: '{"id":"$id","language":"fuf","consent_id":"${session.consentId}","mode":"free","context":{"client":"test"}}',
      audioPath: Value(path),
      durationS: Value(seconds),
      label: 'test',
      createdAt: DateTime.now(),
      updatedAt: DateTime.now(),
    ));
    return id;
  }

  final skip = apiBase.isEmpty ? 'ECHO_TEST_API non défini : lancer une API de test (voir en-tête)' : null;

  test('envoi : reçu par le serveur, fichier local libéré', () async {
    final id = await addItem();
    final r = await SyncService(db, () => session).sync();
    expect(r.sent, 1);
    final item = (await db.byId(id))!;
    expect(item.status, 'sent');
    expect(item.serverCode, startsWith('E'));
    expect(item.audioPath, isNull);
    expect(File('${tmp.path}/$id.wav').existsSync(), isFalse);
  }, skip: skip);

  test('renvoi du même identifiant (réponse perdue) : pas de doublon, marqué envoyé', () async {
    final id = await addItem();
    await SyncService(db, () => session).sync();
    // Simule une réponse perdue : l'appareil croit encore devoir envoyer.
    await db.remove(id);
    await addItem(id: id);
    final r = await SyncService(db, () => session).sync();
    expect(r.sent, 1);
    expect((await db.byId(id))!.status, 'sent');
    final mine = await Api(apiBase, token: session.token).get('/me/recordings') as List;
    expect(mine.where((x) => x['id'] == id).length, 1);
  }, skip: skip);

  test('refus définitif (trop court) : affiché avec la raison, pas de réessai', () async {
    final id = await addItem(seconds: 1);
    final r = await SyncService(db, () => session).sync();
    expect(r.failed, 1);
    final item = (await db.byId(id))!;
    expect(item.status, 'failed');
    expect(item.error, isNotEmpty);
    expect((await db.toSend()).length, 0);
  }, skip: skip);

  test('serveur injoignable : reste en attente, lien signalé', () async {
    final off = Session(apiBase: 'http://127.0.0.1:9', lang: 'fuf', token: session.token, speakerCode: 'x', consentId: session.consentId);
    final id1 = await addItem();
    await addItem();
    final s = SyncService(db, () => off);
    final r = await s.sync();
    expect(r.sent, 0);
    expect(r.waiting, 2);
    expect(s.lastLink, Link.unreachable);
    expect((await db.byId(id1))!.status, 'pending');
    // Le réseau revient : tout part.
    final back = await SyncService(db, () => session).sync();
    expect(back.sent, 2);
  }, skip: skip);

  test('texte proposé : envoyé, renvoi sans doublon', () async {
    final id = '${_hex(8)}-${_hex(4)}-4${_hex(3)}-a${_hex(3)}-${_hex(12)}';
    Future<void> put() => db.upsert(OutboxItemsCompanion.insert(
          id: id,
          kind: const Value('text'),
          status: 'pending',
          metaJson: '{"id":"$id","language":"fuf","kind":"proverb","text":"Proverbe $id"}',
          label: 'proverbe',
          createdAt: DateTime.now(),
          updatedAt: DateTime.now(),
        ));
    await put();
    expect((await SyncService(db, () => session).sync()).sent, 1);
    await db.remove(id);
    await put();
    expect((await SyncService(db, () => session).sync()).sent, 1);
    expect((await db.byId(id))!.status, 'sent');
  }, skip: skip);

  test('appareil jamais inscrit : inscription automatique avant envoi', () async {
    final id = await addItem();
    var s = Session(apiBase: apiBase, lang: 'fuf');
    final svc = SyncService(db, () => s, ensureToken: () async {
      s = session; // l'inscription a fourni le jeton
      return session.token!;
    });
    expect((await svc.sync()).sent, 1);
    expect((await db.byId(id))!.status, 'sent');
  }, skip: skip);

  test('brouillon non confirmé : jamais envoyé', () async {
    final id = await addItem(status: 'draft');
    final r = await SyncService(db, () => session).sync();
    expect(r.sent, 0);
    expect((await db.byId(id))!.status, 'draft');
  }, skip: skip);
}

String _hex(int n) {
  final r = Random();
  return List.generate(n, (_) => r.nextInt(16).toRadixString(16)).join();
}
