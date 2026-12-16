// Base locale de l'appareil (Drift / SQLite) : la « boîte d'envoi » des contributions.
// Chaque enregistrement est écrit ici AVANT toute tentative d'envoi : rien n'est perdu si le réseau
// coupe ou si l'application se ferme. L'identifiant (UUID client) rend l'envoi idempotent côté serveur.
import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';

part 'db.g.dart';

/// Statuts : draft (enregistré, pas encore confirmé par la personne), pending (à envoyer),
/// sending, sent (reçu par le serveur), failed (refusé définitivement par le serveur, avec la raison).
class OutboxItems extends Table {
  TextColumn get id => text()();
  TextColumn get kind => text().withDefault(const Constant('recording'))();
  TextColumn get status => text()();
  TextColumn get metaJson => text()();
  TextColumn get audioPath => text().nullable()();
  RealColumn get durationS => real().withDefault(const Constant(0))();
  TextColumn get label => text()();
  IntColumn get attempts => integer().withDefault(const Constant(0))();
  TextColumn get error => text().nullable()();
  TextColumn get serverCode => text().nullable()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};
}

@DriftDatabase(tables: [OutboxItems])
class AppDb extends _$AppDb {
  AppDb([QueryExecutor? executor]) : super(executor ?? driftDatabase(name: 'echoguinee'));

  @override
  int get schemaVersion => 1;

  Stream<List<OutboxItem>> watchAll() =>
      (select(outboxItems)..orderBy([(t) => OrderingTerm.desc(t.createdAt)])).watch();

  Future<List<OutboxItem>> toSend() => (select(outboxItems)
        ..where((t) => t.status.isIn(const ['pending', 'sending']))
        ..orderBy([(t) => OrderingTerm.asc(t.createdAt)]))
      .get();

  Future<OutboxItem?> byId(String id) =>
      (select(outboxItems)..where((t) => t.id.equals(id))).getSingleOrNull();

  Future<void> upsert(OutboxItemsCompanion row) async {
    final path = row.audioPath.value;
    if (path != null && row.metaJson.present && await File(path).exists()) {
      final meta = jsonDecode(row.metaJson.value) as Map<String, dynamic>;
      meta['_localSha256'] = (await sha256.bind(File(path).openRead()).first).toString();
      row = row.copyWith(metaJson: Value(jsonEncode(meta)));
    }
    await into(outboxItems).insertOnConflictUpdate(row);
  }

  Future<void> patch(String id, OutboxItemsCompanion changes) =>
      (update(outboxItems)..where((t) => t.id.equals(id)))
          .write(changes.copyWith(updatedAt: Value(DateTime.now())));

  Future<void> remove(String id) => (delete(outboxItems)..where((t) => t.id.equals(id))).go();
}
