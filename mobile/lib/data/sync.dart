// Synchronisation de la boîte d'envoi : idempotente (UUID client), réessai automatique
// au retour du réseau, toutes les 30 s et au démarrage. Un refus définitif du serveur est
// affiché avec sa raison, jamais réessayé en boucle.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'api.dart';
import 'db.dart';
import 'session.dart';

class SyncResult {
  int sent = 0, failed = 0, waiting = 0;
  String? lastError;
}

/// Dernier état connu du lien avec le serveur (pour un indicateur honnête).
enum Link { unknown, ok, unreachable }

class SyncService {
  SyncService(this.db, this.session, {this.ensureToken, this.prepare});

  final AppDb db;
  final Session Function() session;

  /// Inscription anonyme de l'appareil si besoin (texte proposé hors connexion avant toute inscription).
  final Future<String> Function()? ensureToken;

  /// Envoie d'abord la fiche et l'accord donnés hors connexion (sinon les voix seraient refusées).
  final Future<bool> Function()? prepare;
  Future<SyncResult>? _running;
  final _link = StreamController<Link>.broadcast();
  Link lastLink = Link.unknown;
  Stream<Link> get link => _link.stream;

  void _setLink(Link l) {
    lastLink = l;
    _link.add(l);
  }

  Future<SyncResult> sync() => _running ??= _run().whenComplete(() => _running = null);

  Future<SyncResult> _run() async {
    final r = SyncResult();
    var s = session();
    if (s.pendingSetup && prepare != null) {
      try {
        await prepare!();
        s = session();
        _setLink(Link.ok);
      } on ApiException catch (e) {
        if (e.status == 0) _setLink(Link.unreachable);
        r.lastError = e.message;
      }
    }
    final items = await db.toSend();
    if (items.isEmpty) return r;
    if (s.pendingSetup) {
      r.waiting = items.length; // fiche ou accord pas encore reçus par le serveur : les voix attendent
      return r;
    }
    if (s.token == null && ensureToken != null) {
      try {
        await ensureToken!();
        s = session();
      } on ApiException catch (e) {
        if (e.status == 0) _setLink(Link.unreachable);
      }
    }
    if (s.token == null) {
      r.waiting = items.length;
      return r;
    }
    final api = s.api();
    for (final item in items) {
      await db.patch(item.id, OutboxItemsCompanion(status: const Value('sending'), attempts: Value(item.attempts + 1)));
      try {
        if (item.kind == 'text') {
          await api.send('POST', '/texts', jsonDecode(item.metaJson));
          await db.patch(item.id, const OutboxItemsCompanion(status: Value('sent'), error: Value(null)));
          r.sent++;
          _setLink(Link.ok);
          continue;
        }
        final path = item.audioPath;
        if (path == null || !File(path).existsSync()) {
          throw ApiException(422, 'Fichier audio introuvable sur l’appareil.');
        }
        final meta = jsonDecode(item.metaJson) as Map<String, dynamic>;
        final expected = meta.remove('_localSha256');
        if (meta['id'] != item.id || meta['consent_id'] != s.consentId || s.consentId == null) {
          throw ApiException(422, 'Prise ou consentement différent de la session active.');
        }
        final bytes = await File(path).readAsBytes();
        if (expected != null && sha256.convert(bytes).toString() != expected) {
          throw ApiException(422, 'La prise a changé. Enregistrez une nouvelle réponse.');
        }
        if (session().token != s.token || session().consentId != s.consentId) break;
        final res = await api.uploadRecording(meta, path, verifiedBytes: bytes);
        await db.patch(item.id, OutboxItemsCompanion(
          status: const Value('sent'),
          serverCode: Value(res['code'] as String?),
          error: const Value(null),
          audioPath: const Value(null),
        ));
        // L'original est désormais conservé par le serveur : on libère la place sur le téléphone.
        try {
          File(path).deleteSync();
        } on FileSystemException {
          // déjà supprimé
        }
        r.sent++;
        _setLink(Link.ok);
      } on FileSystemException {
        await db.patch(item.id, const OutboxItemsCompanion(status: Value('failed'), error: Value('Prise illisible.')));
        r.failed++;
      } on ApiException catch (e) {
        if (e.definitive) {
          await db.patch(item.id, OutboxItemsCompanion(status: const Value('failed'), error: Value(e.message)));
          r.failed++;
          _setLink(Link.ok);
        } else {
          await db.patch(item.id, OutboxItemsCompanion(status: const Value('pending'), error: Value(e.message)));
          r.waiting++;
          if (e.status == 0) _setLink(Link.unreachable);
        }
        r.lastError = e.message;
        if (e.status == 0) {
          // Serveur injoignable : inutile d'essayer les suivants maintenant.
          final rest = items.skipWhile((i) => i.id != item.id).skip(1).length;
          r.waiting += rest;
          break;
        }
      }
    }
    return r;
  }

  Timer? _timer;
  StreamSubscription<List<ConnectivityResult>>? _net;

  void startAuto() {
    unawaited(sync().catchError((_) => SyncResult()));
    _timer = Timer.periodic(const Duration(seconds: 30), (_) => unawaited(sync().catchError((_) => SyncResult())));
    _net = Connectivity().onConnectivityChanged.listen((r) {
      if (!r.contains(ConnectivityResult.none)) unawaited(sync().catchError((_) => SyncResult()));
    });
  }

  void dispose() {
    _timer?.cancel();
    _net?.cancel();
    _link.close();
  }
}

final dbProvider = Provider<AppDb>((ref) {
  final db = AppDb();
  ref.onDispose(db.close);
  return db;
});

final syncProvider = Provider<SyncService>((ref) {
  final s = SyncService(
    ref.watch(dbProvider),
    () => ref.read(sessionProvider),
    ensureToken: () => ref.read(sessionProvider.notifier).ensureDevice(),
    prepare: () => ref.read(sessionProvider.notifier).completeSetup(),
  );
  ref.onDispose(s.dispose);
  return s;
});

final outboxProvider = StreamProvider<List<OutboxItem>>((ref) => ref.watch(dbProvider).watchAll());

final linkProvider = StreamProvider<Link>((ref) async* {
  final s = ref.watch(syncProvider);
  yield s.lastLink;
  yield* s.link;
});
