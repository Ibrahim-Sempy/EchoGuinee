import 'media_rights.dart';

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';

import 'community.dart';
import 'local.dart';

const bundleFormat = 'echo-guinee-bundle';
const bundleLimit = 64 * 1024 * 1024;

class BundleExport {
  final Uint8List bytes;
  final int ops, upTo;
  const BundleExport(this.bytes, this.ops, this.upTo);
}

class BundleReport {
  int applied = 0, duplicates = 0, ownOps = 0;
  final rejected = <String>[];
  @override
  String toString() =>
      '$applied appliquées · $duplicates déjà connues · ${rejected.length} refusées';
}

/// Lots de contributions et d'évaluations échangés sans Internet (fichier
/// partagé, clé USB, messagerie). Chaque opération porte un identifiant global :
/// importer deux fois le même lot ne change rien.
class Bundles {
  final Local db;
  Bundles(this.db);
  Community get c => db.community;

  /// Opérations locales postérieures au curseur du pair [peer].
  /// Les consentements sont vérifiés : une contribution sans accord n'est
  /// jamais emballée. Appeler [commit] après un partage réussi.
  BundleExport export({String peer = 'fichier'}) {
    final cursor =
        db.sql
            .select('SELECT last_seq FROM sync_cursors WHERE peer=?', [peer])
            .map((r) => r['last_seq'] as int)
            .firstOrNull ??
        0;
    final rows = db.sql.select(
      'SELECT * FROM op_log WHERE seq>? ORDER BY seq',
      [cursor],
    );
    final archive = Archive();
    final attached = <String>{};
    final lines = <String>[];
    var last = cursor;
    for (final r in rows) {
      last = r['seq'] as int;
      final payload = jsonDecode(r['payload']);
      if (r['kind'] == 'photo' || r['kind'] == 'contribution') {
        final source = db.readRow(r['entity']);
        if (source == null || source['consent'] == null) continue;
        final kind = r['kind'] == 'photo' ? 'personal' : 'reference';
        final image = db
            .imagesFor(source)
            .where((i) => i.kind == kind)
            .firstOrNull;
        if (image != null) {
          payload['imageHash'] = image.hash;
          payload['imageRights'] = image.rights;
          if (attached.add(image.hash)) {
            archive.addFile(
              ArchiveFile.bytes('images/${image.hash}', image.bytes),
            );
          }
        } else if (kind == 'personal') {
          continue;
        }
      }
      if (r['kind'] == 'contribution') {
        final row = payload as Entry;
        if (row['consent'] == null || row['legacy'] == true) continue;
        if (row['sha'] != null) {
          final f = File(db.wav(row['id']));
          if (!f.existsSync()) continue;
          final bytes = f.readAsBytesSync();
          if (sha256.convert(bytes).toString() != row['sha']) continue;
          archive.addFile(ArchiveFile.bytes('audio/${row['id']}.wav', bytes));
        }
      }
      lines.add(
        jsonEncode({
          'id': r['id'],
          'kind': r['kind'],
          'entity': r['entity'],
          'device': r['device'],
          'created': r['created'],
          'payload': payload,
        }),
      );
    }
    final ops = lines.join('\n');
    archive
      ..addFile(ArchiveFile.string('ops.jsonl', ops))
      ..addFile(
        ArchiveFile.string(
          'manifest.json',
          jsonEncode({
            'format': bundleFormat,
            'version': 1,
            'device': c.device,
            'created': now(),
            'ops': lines.length,
            'sha256': sha256.convert(utf8.encode(ops)).toString(),
          }),
        ),
      );
    return BundleExport(
      Uint8List.fromList(ZipEncoder().encode(archive)),
      lines.length,
      last,
    );
  }

  void commit(BundleExport e, {String peer = 'fichier'}) => db.sql.execute(
    'INSERT OR REPLACE INTO sync_cursors VALUES(?,?)',
    [peer, e.upTo],
  );

  /// Importe un lot. Tout ce qui est invalide est refusé individuellement ;
  /// un lot corrompu ou falsifié est refusé en entier.
  BundleReport import(Uint8List bytes) {
    if (bytes.length > bundleLimit) {
      throw const FormatException('Lot trop volumineux.');
    }
    final Archive zip;
    try {
      zip = ZipDecoder().decodeBytes(bytes);
    } catch (_) {
      throw const FormatException('Lot illisible.');
    }
    if (zip.files.fold<int>(0, (n, f) => n + f.size) > bundleLimit) {
      throw const FormatException('Lot trop volumineux une fois décompressé.');
    }
    final manifestFile = zip.findFile('manifest.json');
    final opsFile = zip.findFile('ops.jsonl');
    if (manifestFile == null || opsFile == null) {
      throw const FormatException('Ce fichier n’est pas un lot Echo Guinée.');
    }
    final manifest = jsonDecode(utf8.decode(manifestFile.content));
    final opsText = utf8.decode(opsFile.content);
    if (manifest is! Map ||
        manifest['format'] != bundleFormat ||
        manifest['version'] != 1 ||
        manifest['sha256'] != sha256.convert(utf8.encode(opsText)).toString()) {
      throw const FormatException('Lot modifié ou incompatible.');
    }
    final report = BundleReport();
    final written = <File>[];
    final touched = <String>{};
    try {
      db.transaction(() {
        for (final line in opsText.split('\n').where((l) => l.isNotEmpty)) {
          final Map op;
          try {
            op = jsonDecode(line);
          } catch (_) {
            report.rejected.add('ligne illisible');
            continue;
          }
          try {
            _apply(op, zip, report, written, touched);
          } on FormatException catch (e) {
            report.rejected.add('${op['id']}: ${e.message}');
          }
        }
        for (final id in touched) {
          c.recompute(id);
        }
      });
    } catch (_) {
      for (final f in written) {
        if (f.existsSync()) f.deleteSync();
      }
      rethrow;
    }
    c.finishImport();
    db.refresh();
    return report;
  }

  void _apply(
    Map op,
    Archive zip,
    BundleReport report,
    List<File> written,
    Set<String> touched,
  ) {
    final id = op['id'], kind = op['kind'], device = op['device'];
    final payload = op['payload'];
    if (id is! String ||
        kind is! String ||
        device is! String ||
        payload is! Map) {
      throw const FormatException('opération incomplète');
    }
    if (device == c.device) {
      report.ownOps++;
      return;
    }
    if (db.sql.select('SELECT 1 FROM applied_ops WHERE id=?', [
      id,
    ]).isNotEmpty) {
      report.duplicates++;
      return;
    }
    final p = Entry.from(payload);
    switch (kind) {
      case 'photo':
        final tr = p['id'];
        if (tr is! String ||
            db.sql.select(
              'SELECT 1 FROM remote_contributions WHERE id=? AND device=?',
              [tr, device],
            ).isEmpty ||
            p['sha'] != p['imageHash'] ||
            p['license'] != p['imageRights'] ||
            !{'CC BY 4.0', 'research'}.contains(p['license']) ||
            DateTime.tryParse('${p['agreed']}') == null) {
          throw const FormatException('Photo sans origine ou accord valide.');
        }
        final photo = _readImage(p, zip);
        if (photo == null || imageFormat(photo) != 'png') {
          throw const FormatException('Photo absente.');
        }
        db.sql.execute(
          "INSERT OR IGNORE INTO contribution_images VALUES(?,'personal',?,?,?,?)",
          [tr, photo, p['sha'], p['license'], p['agreed']],
        );
      case 'contribution':
        final reference = _readImage(p, zip);
        if (!_contribution(p, zip, written, device)) {
          report.duplicates++;
          _mark(id, device);
          return;
        }
        if (reference != null) {
          db.sql.execute(
            "INSERT INTO contribution_images VALUES(?,'reference',?,?,?,NULL)",
            [p['id'], reference, p['imageHash'], p['imageRights']],
          );
        }
        touched.add(p['id']);
      case 'evaluation':
        if (!_evaluation(p, device)) {
          report.duplicates++;
          _mark(id, device);
          return;
        }
        touched.add(p['translation']);
      case 'arbitration':
        final arbiter = p['arbiter'], tr = p['translation'];
        if (arbiter is! String ||
            tr is! String ||
            !{'valid', 'invalid', 'variant'}.contains(p['decision']) ||
            p['lang'] is! String) {
          throw const FormatException('arbitrage invalide');
        }
        final row = c.contribution(tr);
        if (row != null && row['speaker'] == arbiter) {
          throw const FormatException('auto-arbitrage');
        }
        db.sql.execute(
          'INSERT OR IGNORE INTO arbitrations VALUES(?,?,?,?,?,?,?,?)',
          [
            p['id'] ?? id,
            tr,
            arbiter,
            p['lang'],
            p['decision'],
            p['reason'] ?? '',
            device,
            p['created'] ?? now(),
          ],
        );
        touched.add(tr);
      case 'withdraw-contribution':
        final tr = p['id'];
        if (tr is! String) throw const FormatException('retrait invalide');
        db.sql.execute("INSERT OR IGNORE INTO applied_ops VALUES(?,?,?)", [
          'tomb:$tr',
          device,
          now(),
        ]);
        for (final t in [
          'remote_contributions WHERE id',
          'evaluations WHERE translation',
          'arbitrations WHERE translation',
          'corrections WHERE translation',
          'consensus_state WHERE translation',
        ]) {
          db.sql.execute('DELETE FROM $t=?', [tr]);
        }
        final f = File('${db.dir.path}/remote/$tr.wav');
        if (f.existsSync()) f.deleteSync();
      case 'withdraw-evaluator':
        final who = p['evaluator'];
        if (who is! String) throw const FormatException('retrait invalide');
        touched.addAll(c.purge(who, log: false));
      default:
        throw FormatException('type inconnu ($kind)');
    }
    _mark(id, device);
    report.applied++;
  }

  void _mark(String id, String device) => db.sql.execute(
    'INSERT OR IGNORE INTO applied_ops VALUES(?,?,?)',
    [id, device, now()],
  );

  bool _contribution(Entry p, Archive zip, List<File> written, String device) {
    final id = p['id'];
    if (id is! String || !RegExp(r'^[\w-]+$').hasMatch(id)) {
      throw const FormatException('identifiant invalide');
    }
    if (p['consent'] == null || p['legacy'] == true) {
      throw const FormatException('contribution sans consentement');
    }
    if (!languages.containsKey(p['lang']) || p['speaker'] is! String) {
      throw const FormatException('contribution incomplète');
    }
    if (db.sql.select('SELECT 1 FROM applied_ops WHERE id=?', [
          'tomb:$id',
        ]).isNotEmpty ||
        db.readRow(id) != null ||
        db.sql.select('SELECT 1 FROM remote_contributions WHERE id=?', [
          id,
        ]).isNotEmpty) {
      return false;
    }
    final sha = p['sha'];
    if (sha != null) {
      final file = zip.findFile('audio/$id.wav');
      if (file == null) throw const FormatException('audio absent du lot');
      final audio = Uint8List.fromList(file.content);
      if (sha256.convert(audio).toString() != sha) {
        throw const FormatException('empreinte audio différente');
      }
      try {
        Signal.read(audio);
      } on FormatException {
        throw const FormatException('audio inexploitable');
      }
      if (db.sql.select('SELECT 1 FROM audio_recordings WHERE sha=?', [
            sha,
          ]).isNotEmpty ||
          db.sql.select('SELECT 1 FROM remote_contributions WHERE sha=?', [
            sha,
          ]).isNotEmpty) {
        throw const FormatException('enregistrement déjà présent (doublon)');
      }
      final out = File('${db.dir.path}/remote/$id.wav');
      out.parent.createSync(recursive: true);
      out.writeAsBytesSync(audio);
      written.add(out);
    }
    final keep = {
      for (final k in [
        'id',
        'lang',
        'fr',
        'text',
        'speaker',
        'consent',
        'referenceId',
        'sha',
        'duration',
        'quality',
        'variant',
        'created',
        'game',
        'voiceOnly',
        'start',
        'end',
        'translationId',
        'region',
        'gender',
        'age',
      ])
        if (p[k] != null) k: p[k],
      'device': device,
    };
    db.sql.execute('INSERT INTO remote_contributions VALUES(?,?,?,?,?,?)', [
      id,
      device,
      p['lang'],
      jsonEncode(keep),
      sha,
      now(),
    ]);
    db.sql.execute(
      'INSERT OR IGNORE INTO consensus_state VALUES(?,?,?,?,?,?)',
      [
        id,
        'en_attente',
        0.0,
        null,
        jsonEncode({'status': 'en_attente', 'reason': 'Importée'}),
        now(),
      ],
    );
    return true;
  }

  bool _evaluation(Entry p, String device) {
    final id = p['id'], tr = p['translation'], who = p['evaluator'];
    if (id is! String ||
        tr is! String ||
        who is! String ||
        p['lang'] is! String ||
        !modeFactor.containsKey(p['mode']) ||
        !Verdict.values.any((v) => v.name == p['verdict'])) {
      throw const FormatException('évaluation invalide');
    }
    final row = c.contribution(tr);
    if (row != null && row['speaker'] == who) {
      throw const FormatException('auto-validation refusée');
    }
    final existing = db.sql.select(
      'SELECT id,created FROM evaluations WHERE translation=? AND evaluator=?',
      [tr, who],
    );
    final created = '${p['created'] ?? now()}';
    if (existing.isNotEmpty) {
      // Un seul vote par évaluateur : le plus ancien l'emporte.
      if (existing.first['id'] == id ||
          '${existing.first['created']}'.compareTo(created) <= 0) {
        return false;
      }
      db.sql.execute('DELETE FROM evaluations WHERE id=?', [
        existing.first['id'],
      ]);
      db.sql.execute('DELETE FROM corrections WHERE evaluation=?', [
        existing.first['id'],
      ]);
    }
    final body = p['body'] is Map ? Entry.from(p['body']) : <String, dynamic>{};
    db.sql.execute('INSERT INTO evaluations VALUES(?,?,?,?,?,?,?,?,?,?,?)', [
      id,
      tr,
      who,
      p['lang'],
      device,
      p['mode'],
      p['verdict'],
      p['control'] == true ? 1 : 0,
      1,
      created,
      jsonEncode(body),
    ]);
    final proposal = '${body['proposal'] ?? ''}';
    if (p['control'] != true &&
        proposal.isNotEmpty &&
        row != null &&
        !sameText(proposal, '${row['text']}')) {
      db.sql.execute(
        'INSERT OR IGNORE INTO corrections VALUES(?,?,?,?,?,?,?,?)',
        [
          uid(),
          tr,
          p['mode'] == 'blind' || p['mode'] == 'transcription'
              ? 'transcription'
              : 'translation',
          row['text'],
          proposal,
          who,
          id,
          created,
        ],
      );
    }
    return true;
  }
}

extension BundleAccess on Local {
  Bundles get bundles => Bundles(this);
}

Uint8List? _readImage(Entry p, Archive zip) {
  final hash = p['imageHash'];
  if (hash == null) return null;
  if (hash is! String ||
      !RegExp(r'^[a-f0-9]{64}$').hasMatch(hash) ||
      p['imageRights'] is! String) {
    throw const FormatException('Métadonnées image incorrectes.');
  }
  final file = zip.findFile('images/$hash');
  if (file == null || file.size > 12582912) {
    throw const FormatException('Fichier image absent ou trop grand.');
  }
  final bytes = Uint8List.fromList(file.content);
  if (imageFormat(bytes) == null || sha256.convert(bytes).toString() != hash) {
    throw const FormatException('Image invalide.');
  }
  return bytes;
}
