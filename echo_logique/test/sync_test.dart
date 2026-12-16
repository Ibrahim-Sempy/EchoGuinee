// Lancer avec le serveur de test (il est démarré par le test lui-même) :
//   tools/sync_test_server/gen_cert.sh
//   flutter test test/sync_test.dart --dart-define=ECHO_SYNC_URL=https://127.0.0.1:18443/
// Sans cette définition, les tests sont ignorés (l'endpoint est une constante de compilation).
import 'dart:convert';
import 'dart:io';

import 'package:echo_guinee/importer.dart';
import 'package:echo_guinee/local.dart';
import 'package:echo_guinee/sync.dart';
import 'package:flutter_test/flutter_test.dart';

const port = 18443;
final tools = '${Directory.current.path}/tools/sync_test_server';

Future<Process> startServer(
  String data, [
  List<String> extra = const [],
]) async {
  final p = await Process.start('python3', [
    '$tools/server.py',
    '--host',
    '127.0.0.1',
    '--port',
    '$port',
    '--data',
    data,
    '--quiet',
    ...extra,
  ]);
  await p.stdout.transform(utf8.decoder).first; // bannière = prêt
  return p;
}

Local newDb(Directory dir) {
  final db = Local(dir)..load();
  db.importBatch(
    ResourceBatch('i.csv', utf8.encode('fr,id\r\n"bonjour",1')),
    'i.csv',
  );
  db.data = {
    'speaker': uid(),
    'consent': now(),
    'lang': 'Pular',
    'sync': SyncClient.endpoint,
  };
  db.save();
  db.contribute({
    ...db.data,
    'id': uid(),
    'referenceId': db.refs.single['id'],
    'fr': 'bonjour',
    'game': 2,
    'text': 'jam waali',
  });
  return db;
}

int count(String data, String ext) {
  final d = Directory('$data/records');
  return !d.existsSync()
      ? 0
      : d.listSync(recursive: true).where((f) => f.path.endsWith(ext)).length;
}

void main() {
  final skip = SyncClient.configured
      ? null
      : 'ECHO_SYNC_URL https non défini (--dart-define)';
  late Directory dir;
  late Process server;
  setUp(() {
    // Confiance au certificat de test UNIQUEMENT dans ce processus de test.
    SecurityContext.defaultContext.setTrustedCertificates('$tools/cert.pem');
    dir = Directory.systemTemp.createTempSync();
  });
  tearDown(() {
    server.kill();
    dir.deleteSync(recursive: true);
  });

  test('envoi, ack, puis retrait = delete côté serveur', () async {
    final data = '${dir.path}/srv';
    server = await startServer(data);
    final db = newDb(Directory('${dir.path}/app')..createSync());
    expect(db.pending, 1);
    await SyncClient(db).flush();
    expect(db.pending, 0);
    expect(count(data, '.json'), 1);
    db.withdraw();
    expect(db.sql.select('SELECT 1 FROM withdrawals'), isNotEmpty);
    await SyncClient(db).flush();
    expect(db.sql.select('SELECT 1 FROM withdrawals'), isEmpty);
    expect(count(data, '.json'), 0);
  }, skip: skip);

  test('422 : la tâche reste en attente', () async {
    server = await startServer('${dir.path}/srv', ['--error', '422']);
    final db = newDb(Directory('${dir.path}/app')..createSync());
    await SyncClient(db).flush();
    expect(db.pending, 1);
  }, skip: skip);

  test('500 : la tâche reste en attente, puis repart', () async {
    server = await startServer('${dir.path}/srv', ['--error', '500']);
    final db = newDb(Directory('${dir.path}/app')..createSync());
    await SyncClient(db).flush();
    expect(db.pending, 1);
    server.kill();
    await server.exitCode;
    server = await startServer('${dir.path}/srv');
    await SyncClient(db).flush();
    expect(db.pending, 0);
  }, skip: skip);
}
