import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import 'local.dart';

class SyncClient {
  static const endpoint = String.fromEnvironment('ECHO_SYNC_URL');
  static bool get configured =>
      Uri.tryParse(endpoint)?.scheme == 'https' &&
      Uri.parse(endpoint).host.isNotEmpty;
  final Local db;
  SyncClient(this.db);
  bool busy = false;
  HttpClient? _client;
  void stop() => _client?.close(force: true);
  Future<void> flush() async {
    if (!configured || busy) return;
    busy = true;
    final client = _client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 8);
    try {
      final jobs = db.sql.select(
        'SELECT id,translation,queued FROM sync_queue UNION ALL SELECT id,NULL,NULL FROM withdrawals',
      );
      for (final job in jobs) {
        try {
          final deletion = job['translation'] == null;
          final id = job['translation'] ?? job['id'];
          final row = db.rows.where((r) => r['id'] == id).firstOrNull;
          if (deletion) {
            if (db.sql.select(
              'SELECT 1 FROM withdrawals WHERE id=? AND endpoint=?',
              [id, endpoint],
            ).isEmpty) {
              continue;
            }
          } else if (row == null ||
              row['speaker'] != db.data['speaker'] ||
              db.data['sync'] != endpoint ||
              row['consent'] != db.data['consent'] ||
              row['legacy'] == true) {
            continue;
          }
          final event = deletion ? 'delete-$id' : job['id'] as String;
          final payload = <String, dynamic>{
            'event': event,
            'id': id,
            'operation': deletion ? 'delete' : 'upsert',
          };
          if (!deletion) {
            payload['record'] = row;
            if (row!['sha'] != null) {
              final bytes = File(db.wav(id)).readAsBytesSync();
              if (sha256.convert(bytes).toString() != row['sha']) continue;
              payload['wav'] = base64Encode(bytes);
            }
          }
          final req = await client.postUrl(Uri.parse(endpoint));
          req.followRedirects = false;
          if (!deletion) {
            final live = db.sql.select('SELECT 1 FROM sync_queue WHERE id=?', [
              event,
            ]);
            if (live.isEmpty ||
                db.data['sync'] != endpoint ||
                db.data['speaker'] != row!['speaker']) {
              req.abort();
              break;
            }
            db.sql.execute('INSERT OR IGNORE INTO sent VALUES(?,?)', [
              id,
              endpoint,
            ]);
          }
          req.headers.contentType = ContentType.json;
          req.headers.set('Idempotency-Key', event);
          req.add(utf8.encode(jsonEncode(payload)));
          final res = await req.close().timeout(const Duration(seconds: 15));
          if (res.statusCode != 200 && res.statusCode != 201) {
            await res.drain<void>().timeout(const Duration(seconds: 10));
            if (res.statusCode == 400 ||
                res.statusCode == 413 ||
                res.statusCode == 422) {
              continue;
            }
            break;
          }
          final reply = jsonDecode(
            await res
                .transform(utf8.decoder)
                .join()
                .timeout(const Duration(seconds: 10)),
          );
          if (reply is! Map || reply['ack'] != event) continue;
          if (deletion) {
            db.sql.execute('DELETE FROM withdrawals WHERE id=?', [id]);
          } else {
            db.sql.execute('DELETE FROM sync_queue WHERE id=?', [event]);
          }
        } on FileSystemException {
          continue;
        } on FormatException {
          continue;
        }
      }
    } on Exception {
      // L’absence d’accusé de réception conserve le travail dans la file durable.
    } finally {
      client.close(force: true);
      busy = false;
    }
  }
}
