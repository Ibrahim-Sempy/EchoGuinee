import 'dart:convert';
import 'dart:io';

import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:uuid/uuid.dart';
import 'package:crypto/crypto.dart';

import 'linguistics.dart';
import 'importer.dart';
import 'acoustics.dart';
import 'export_checks.dart';
import 'datasheet.dart';
import 'community.dart';
export 'linguistics.dart';
export 'acoustics.dart';

const languages = {
  'Pular': 'Labé, Mamou',
  'Soussou': 'Conakry, Kindia, Boké',
  'Maninka': 'Kankan, Siguiri, Faranah',
  'Kissi': 'Guinée forestière',
  'Kpèlè': 'Nzérékoré, Lola',
  'Loma': 'Macenta, Beyla',
  'Bassari': '',
  'Baga': '',
  'Koniagui': '',
  'Landouma': '',
  'Nalou': '',
};
String uid() => const Uuid().v4();
String now() => DateTime.now().toUtc().toIso8601String();

class Local {
  final Directory dir;
  Local(this.dir);
  late final Database sql = sqlite3.open('${dir.path}/echo.sqlite');
  Entry data = {};
  final rows = <Entry>[], refs = <Entry>[];
  String wav(String id) {
    if (!RegExp(r'^[\w-]+$').hasMatch(id)) {
      throw const FormatException('Identifiant audio invalide.');
    }
    return '${dir.path}/$id.wav';
  }

  void transaction(void Function() work) {
    sql.execute('BEGIN IMMEDIATE');
    try {
      work();
      sql.execute('COMMIT');
    } catch (_) {
      sql.execute('ROLLBACK');
      rethrow;
    }
  }

  void load() {
    sql.execute('PRAGMA foreign_keys=ON; PRAGMA secure_delete=ON;');
    final old = File('${dir.path}/echo.json');
    if (sql.userVersion == 0) {
      transaction(() {
        sql.execute('''
 CREATE TABLE settings(id INTEGER PRIMARY KEY, body TEXT NOT NULL);
 CREATE TABLE languages(id TEXT PRIMARY KEY,name TEXT NOT NULL UNIQUE);
 CREATE TABLE language_profiles(id TEXT PRIMARY KEY,lang TEXT REFERENCES languages(name),version TEXT,body TEXT,UNIQUE(lang,version));
 CREATE TABLE reference_texts(id TEXT PRIMARY KEY,external TEXT UNIQUE,fr TEXT NOT NULL UNIQUE,game INTEGER CHECK(game BETWEEN 0 AND 3),image BLOB,source TEXT NOT NULL,active INTEGER DEFAULT 1);
 CREATE TABLE speaker_profiles(id TEXT PRIMARY KEY,alias TEXT UNIQUE,body TEXT);
 CREATE TABLE consents(id TEXT PRIMARY KEY,speaker TEXT REFERENCES speaker_profiles(alias) ON DELETE CASCADE,agreed TEXT NOT NULL,UNIQUE(speaker,agreed));
 CREATE TABLE local_translations(id TEXT PRIMARY KEY,referenceId TEXT REFERENCES reference_texts(id),lang TEXT REFERENCES languages(name),speaker TEXT,consent TEXT,body TEXT NOT NULL,FOREIGN KEY(speaker,consent) REFERENCES consents(speaker,agreed) ON DELETE CASCADE);
 CREATE TABLE audio_recordings(id TEXT PRIMARY KEY,translation TEXT UNIQUE REFERENCES local_translations(id) ON DELETE CASCADE,sha TEXT UNIQUE NOT NULL);
 CREATE TABLE collection_requests(id TEXT PRIMARY KEY,lang TEXT REFERENCES languages(name),referenceId TEXT REFERENCES reference_texts(id),query TEXT,UNIQUE(lang,referenceId,query));
 CREATE TABLE sync_queue(id TEXT PRIMARY KEY,translation TEXT UNIQUE REFERENCES local_translations(id) ON DELETE CASCADE,queued TEXT);
 CREATE TABLE dataset_exports(id TEXT PRIMARY KEY,created TEXT,body TEXT);
 ''');
        for (final name in languages.keys) {
          sql.execute('INSERT INTO languages VALUES(?,?)', [uid(), name]);
        }
        for (final t in [
          'orthographic_variants',
          'phonetic_rules',
          'text_versions',
          'phonetic_transcriptions',
          'human_transcriptions',
          'validations',
          'audio_segments',
          'quality_checks',
        ]) {
          final parent = switch (t) {
            'orthographic_variants' || 'phonetic_rules' => 'language_profiles',
            'audio_segments' || 'quality_checks' => 'audio_recordings',
            _ => 'local_translations',
          };
          sql.execute(
            'CREATE TABLE $t(id TEXT PRIMARY KEY,parent TEXT NOT NULL REFERENCES $parent(id) ON DELETE CASCADE,body TEXT NOT NULL)',
          );
        }
        if (old.existsSync()) {
          data = jsonDecode(old.readAsStringSync());
          for (final r in data.remove('rows') ?? []) {
            r['legacy'] = true;
            r['status'] = 'Archive';
            rows.add(r);
          }
          save();
          for (final r in rows) {
            sql.execute(
              'INSERT INTO local_translations VALUES(?,NULL,?,?,?,?)',
              [r['id'], r['lang'], r['speaker'], r['consent'], jsonEncode(r)],
            );
          }
        }
        sql.userVersion = 1;
      });
      if (old.existsSync()) old.deleteSync();
    }
    if (sql.userVersion == 1) {
      transaction(() {
        sql.execute('''CREATE TABLE sent(id TEXT PRIMARY KEY REFERENCES local_translations(id) ON DELETE CASCADE,endpoint TEXT NOT NULL);
 CREATE TABLE withdrawals(id TEXT PRIMARY KEY,endpoint TEXT NOT NULL);
 CREATE TRIGGER queue_withdrawal BEFORE DELETE ON local_translations BEGIN
 INSERT OR REPLACE INTO withdrawals SELECT id,endpoint FROM sent WHERE id=OLD.id;
 END;''');
        sql.userVersion = 2;
      });
    }
    if (sql.userVersion == 2) {
      sql.execute('PRAGMA foreign_keys=OFF');
      try {
        transaction(() {
          sql.execute('''
 CREATE TABLE next_refs(id TEXT PRIMARY KEY,external TEXT UNIQUE,fr TEXT NOT NULL,game INTEGER CHECK(game BETWEEN 0 AND 3),image BLOB,source TEXT NOT NULL,active INTEGER DEFAULT 1);
 INSERT INTO next_refs SELECT * FROM reference_texts;
 DROP TABLE reference_texts;
 ALTER TABLE next_refs RENAME TO reference_texts;
 CREATE UNIQUE INDEX official_text ON reference_texts(fr) WHERE fr<>'';
 CREATE TABLE drafts(id TEXT PRIMARY KEY,speaker TEXT NOT NULL REFERENCES speaker_profiles(alias) ON DELETE CASCADE,lang TEXT NOT NULL REFERENCES languages(name),referenceId TEXT NOT NULL REFERENCES reference_texts(id),body TEXT NOT NULL,updated TEXT NOT NULL);
 ''');
          if (sql.select('PRAGMA foreign_key_check').isNotEmpty) {
            throw StateError('Migration interrompue');
          }
          sql.userVersion = 3;
        });
      } finally {
        sql.execute('PRAGMA foreign_keys=ON');
      }
    }
    if (sql.userVersion == 3) {
      transaction(() {
        sql.execute(
          'CREATE TABLE reference_voices(referenceId TEXT PRIMARY KEY REFERENCES reference_texts(id) ON DELETE CASCADE,sha TEXT NOT NULL,bytes BLOB NOT NULL)',
        );
        sql.userVersion = 4;
      });
    }
    if (sql.userVersion == 4) {
      transaction(() {
        sql.execute(communitySchema);
        sql.userVersion = 5;
      });
    }
    if (sql.userVersion != 5) throw StateError('Version de base inconnue');
    sql.execute('''CREATE TABLE IF NOT EXISTS voice_guides(
      id TEXT PRIMARY KEY,lang TEXT NOT NULL REFERENCES languages(name),cue TEXT NOT NULL,
      author TEXT NOT NULL REFERENCES speaker_profiles(alias) ON DELETE CASCADE,
      agreed TEXT NOT NULL,sha TEXT NOT NULL,bytes BLOB NOT NULL,
      reviewer TEXT REFERENCES speaker_profiles(alias) ON DELETE SET NULL,reviewed TEXT,
      CHECK(reviewer IS NULL OR author<>reviewer))''');
    sql.execute('''
      CREATE INDEX IF NOT EXISTS queue_local_lang ON local_translations(lang,speaker);
      CREATE INDEX IF NOT EXISTS queue_remote_lang ON remote_contributions(lang);
      CREATE INDEX IF NOT EXISTS queue_votes ON evaluations(translation,control,evaluator);
      CREATE TABLE IF NOT EXISTS voice_comparisons(
        a TEXT,b TEXT, reviewer TEXT, answer TEXT, score REAL, created TEXT,
        PRIMARY KEY(a,b,reviewer));
      CREATE TABLE IF NOT EXISTS contribution_images(
        contribution TEXT,kind TEXT,bytes BLOB,sha TEXT,license TEXT,agreed TEXT,
        PRIMARY KEY(contribution,kind));
      CREATE TABLE IF NOT EXISTS reference_credits(external TEXT PRIMARY KEY, body TEXT);
      CREATE TRIGGER IF NOT EXISTS remove_local_extras AFTER DELETE ON local_translations BEGIN
        DELETE FROM op_log WHERE entity=OLD.id AND kind IN ('contribution','photo');
        DELETE FROM contribution_images WHERE contribution=OLD.id;
        DELETE FROM voice_comparisons WHERE a=OLD.id OR b=OLD.id;
      END;
      CREATE TRIGGER IF NOT EXISTS remove_remote_extras AFTER DELETE ON remote_contributions BEGIN
        DELETE FROM contribution_images WHERE contribution=OLD.id;
        DELETE FROM voice_comparisons WHERE a=OLD.id OR b=OLD.id;
      END;
    ''');
    final settings = sql.select('SELECT body FROM settings');
    data = settings.isEmpty ? {} : jsonDecode(settings.first['body']);
    refresh();
  }

  void refresh() {
    refs
      ..clear()
      ..addAll(
        sql
            .select(
              'SELECT id,external,fr,game,source,active,image IS NOT NULL AS visual,EXISTS(SELECT 1 FROM reference_voices v WHERE v.referenceId=reference_texts.id) AS spoken FROM reference_texts',
            )
            .map(Entry.from),
      );
    rows
      ..clear()
      ..addAll(
        sql
            .select('SELECT body FROM local_translations')
            .map((r) => jsonDecode(r['body']) as Entry),
      );
  }

  void save() {
    if (data['consent'] != null) {
      sql.execute(
        'INSERT INTO speaker_profiles VALUES(?,?,?) ON CONFLICT(alias) DO UPDATE SET body=excluded.body',
        [uid(), data['speaker'], jsonEncode(data)],
      );
      sql.execute('INSERT OR IGNORE INTO consents VALUES(?,?,?)', [
        uid(),
        data['speaker'],
        data['consent'],
      ]);
    }
    sql.execute('INSERT OR REPLACE INTO settings VALUES(1,?)', [
      jsonEncode(data),
    ]);
  }

  List<Entry> get speakers => sql
      .select('SELECT body FROM speaker_profiles')
      .map((r) => jsonDecode(r['body']) as Entry)
      .toList();
  List<Entry> available(int game) => refs
      .where(
        (r) =>
            (game == 1 ? r['visual'] == 1 : r['game'] == game) &&
            r['active'] == 1,
      )
      .toList();
  Uint8List? image(String id) =>
      sql.select('SELECT image FROM reference_texts WHERE id=?', [
            id,
          ]).first['image']
          as Uint8List?;
  void activate(String id, bool value) {
    sql.execute('UPDATE reference_texts SET active=? WHERE id=?', [
      value ? 1 : 0,
      id,
    ]);
    refresh();
  }

  void discardDraft(String id) {
    if (sql.select('SELECT id FROM drafts WHERE speaker=? AND id=?', [
      data['speaker'],
      id,
    ]).isEmpty) {
      return;
    }
    sql.execute('DELETE FROM drafts WHERE id=?', [id]);
    final f = File(wav(id));
    if (f.existsSync() && readRow(id) == null) f.deleteSync();
  }

  void remove(Entry row) {
    sql.execute('DELETE FROM local_translations WHERE id=?', [row['id']]);
    rows.remove(row);
    final f = File(wav(row['id']));
    if (f.existsSync()) f.deleteSync();
  }

  void withdraw() {
    final who = data['speaker'];
    final files = sql
        .select(
          'SELECT id FROM drafts WHERE speaker=? UNION SELECT id FROM local_translations WHERE speaker=?',
          [who, who],
        )
        .map((r) => File(wav(r['id'])))
        .toList();
    var affected = <String>{};
    transaction(() {
      affected = community.purge('$who');
      for (final record in rows.where((r) => r['speaker'] != who)) {
        final copy = Entry.of(record);
        final id = copy['id'];
        var changed = false;
        if (copy['transcriber'] == who) {
          copy.remove('transcriber');
          changed = true;
        }
        if (copy['review']?['reviewer'] == who) {
          copy['review'] = Entry.of(copy['review'])..remove('reviewer');
          changed = true;
        }
        for (final table in [
          'validations',
          'human_transcriptions',
          'text_versions',
        ]) {
          for (final item in sql.select(
            'SELECT id,body FROM $table WHERE parent=?',
            [id],
          )) {
            final audit = jsonDecode(item['body']);
            if (audit is Map && audit['reviewer'] == who) {
              audit.remove('reviewer');
              sql.execute('UPDATE $table SET body=? WHERE id=?', [
                jsonEncode(audit),
                item['id'],
              ]);
              changed = true;
            }
          }
        }
        if (changed) {
          sql.execute('UPDATE local_translations SET body=? WHERE id=?', [
            jsonEncode(copy),
            id,
          ]);
          sql.execute('INSERT OR REPLACE INTO sync_queue VALUES(?,?,?)', [
            uid(),
            id,
            now(),
          ]);
        }
      }
      sql.execute('DELETE FROM speaker_profiles WHERE alias=?', [who]);
      sql.execute('DELETE FROM settings');
    });
    data.clear();
    refresh();
    community.afterWithdraw(affected);
    for (final f in files) {
      if (f.existsSync()) f.deleteSync();
    }
  }

  void detail(String table, String parent, Object value) => sql.execute(
    'INSERT INTO $table VALUES(?,?,?)',
    [uid(), parent, jsonEncode(value)],
  );
  LanguageProfile profile(String lang) {
    final result = sql.select(
      'SELECT body FROM language_profiles WHERE lang=? ORDER BY rowid DESC LIMIT 1',
      [lang],
    );
    return LanguageProfile(
      result.isEmpty ? {} : jsonDecode(result.first['body']),
    );
  }

  void importBatch(ResourceBatch batch, String source) {
    final keys = refs.map((r) => nfc(r['fr'])).toSet();
    transaction(() {
      for (final r in batch.refs) {
        if ((r['fr'] != '' && !keys.add(nfc(r['fr']))) ||
            sql.select(
              'SELECT 1 FROM reference_texts WHERE (fr=? AND length(fr)>0) OR external=?',
              [r['fr'], r['external']],
            ).isNotEmpty) {
          throw const FormatException(
            'Doublon de texte ou d’identifiant. Import annulé.',
          );
        }
        final refId = uid();
        sql.execute(
          'INSERT INTO reference_texts(id,external,fr,game,image,source) VALUES(?,?,?,?,?,?)',
          [
            refId,
            r['external'],
            r['fr'],
            r['game'],
            batch.images[r['image']],
            source,
          ],
        );
        final clip = batch.voices[r['audio_fr']];
        if (clip != null) {
          sql.execute('INSERT INTO reference_voices VALUES(?,?,?)', [
            refId,
            sha256.convert(clip).toString(),
            clip,
          ]);
        }
      }
      for (final p in batch.profiles) {
        if (!languages.containsKey(p['language'])) {
          throw const FormatException('Langue de profil inconnue.');
        }
        final id = uid();
        sql.execute('INSERT INTO language_profiles VALUES(?,?,?,?)', [
          id,
          p['language'],
          p['version'],
          jsonEncode(p),
        ]);
        for (final field in ['orthography', 'g2p', 'exceptions']) {
          if (p[field] != null) {
            detail(
              field == 'orthography'
                  ? 'orthographic_variants'
                  : 'phonetic_rules',
              id,
              {field: p[field]},
            );
          }
        }
      }
    });
    refresh();
  }

  List<Entry> get missions => sql
      .select('SELECT * FROM collection_requests WHERE lang=?', [data['lang']])
      .map(Entry.from)
      .toList();
  void request(String ref, String query) => sql.execute(
    'INSERT OR IGNORE INTO collection_requests VALUES(?,?,?,?)',
    [uid(), data['lang'], ref, query],
  );
  int get pending =>
      sql.select(
            'SELECT count(*) AS n FROM sync_queue q JOIN local_translations t ON t.id=q.translation WHERE t.speaker=? AND t.consent=?',
            [data['speaker'], data['consent']],
          ).first['n']
          as int;
  Dictionary dictionary(String lang) => Dictionary(rows, lang, profile(lang));
  List<Entry> get drafts => sql
      .select(
        'SELECT body FROM drafts WHERE speaker=? AND lang=? ORDER BY updated DESC',
        [data['speaker'], data['lang']],
      )
      .map((r) => jsonDecode(r['body']) as Entry)
      .toList();
  String syncState(String id) {
    if (sql.select('SELECT 1 FROM sync_queue WHERE translation=?', [
      id,
    ]).isNotEmpty) {
      return 'En attente';
    }
    if (sql.select('SELECT 1 FROM sent WHERE id=?', [id]).isNotEmpty) {
      return 'Terminée';
    }
    return 'Non planifiée';
  }

  Entry? readRow(String id) {
    final result = sql.select(
      'SELECT body FROM local_translations WHERE id=?',
      [id],
    );
    return result.isEmpty ? null : jsonDecode(result.first['body']);
  }

  List<String> issues(Entry r) {
    final id = r['id'];
    final problems = <String>[];
    final ref = sql.select(
      'SELECT fr,image IS NOT NULL AS visual FROM reference_texts WHERE id=?',
      [r['referenceId']],
    );
    if (ref.isEmpty || ref.first['fr'] != r['fr']) {
      problems.add('Référence manquante ou différente');
    }
    if (r['fr'] == '') problems.add('Légende française absente');
    final audio = sql.select(
      'SELECT sha FROM audio_recordings WHERE translation=?',
      [id],
    );
    if (audio.isEmpty && r['sha'] == null) {
      problems.add('Traduction sans voix');
    } else {
      final f = File(wav(id));
      if (!f.existsSync()) {
        problems.add('Fichier audio introuvable');
      } else if (audio.isEmpty ||
          audio.first['sha'] != r['sha'] ||
          sha256.convert(f.readAsBytesSync()).toString() != r['sha']) {
        problems.add('Fichier différent de la prise confirmée');
      }
      if (r['text'] == '') problems.add('Transcription humaine nécessaire');
      if (r['audioText'] != null && r['audioText'] != r['text']) {
        problems.add('Voix liée à une version précédente');
      }
    }
    if (r['validated'] != true) {
      problems.add('Validation communautaire manquante');
    }
    return problems;
  }

  void contribute(Entry row, {bool inTransaction = false}) {
    final id = row['id'] as String;
    if (row['legacy'] == true ||
        row['speaker'] != data['speaker'] ||
        row['consent'] == null ||
        row['consent'] != data['consent'] ||
        !available(
          row['game'],
        ).any((r) => r['id'] == row['referenceId'] && r['fr'] == row['fr']) ||
        (row['text'].trim().isEmpty &&
            (row['voiceOnly'] != true || row['end'] == null))) {
      throw const FormatException('Référence ou accord invalide.');
    }
    if (row['end'] != null &&
        row['voiceOnly'] != true &&
        (row['capturedText'] != row['text'] ||
            row['audioText'] != row['text'])) {
      throw const FormatException('Enregistrez le texte affiché.');
    }
    if (row['previous'] != null) {
      final parent = readRow(row['previous']);
      if (parent == null ||
          parent['lang'] != row['lang'] ||
          parent['referenceId'] != row['referenceId']) {
        throw const FormatException(
          'La contribution initiale ne correspond pas à cette activité.',
        );
      }
    }
    if (row['voiceOnly'] == true) row['text'] = '';
    row.remove('sync');
    row.remove('sha');
    row['translationId'] = const Uuid().v5(
      row['referenceId'],
      jsonEncode([row['lang'], row['text']]),
    );
    row.addAll(profile(row['lang']).analyze(row['text']));
    row.addAll({
      'validated': false,
      'audioValidated': false,
      'status': row['voiceOnly'] == true ? 'À transcrire' : 'En attente',
    });
    void write() {
      if (row['end'] != null) {
        final bytes = File(wav(id)).readAsBytesSync();
        if (row['captureHash'] != null &&
            row['captureHash'] != sha256.convert(bytes).toString()) {
          throw const FormatException('La prise a changé. Réécoutez-la.');
        }
        final signal = Signal.read(bytes);
        row['quality'] = signal.metrics;
        row['sha'] = sha256.convert(bytes).toString();
        row['duration'] = signal.duration;
        if (row['start'] < 0 ||
            row['start'] >= row['end'] ||
            row['end'] > signal.duration) {
          throw const FormatException('Bornes invalides.');
        }
      }
      row.remove('ccProof');
      final agreed = DateTime.tryParse('${row['ccByAt']}');
      final base = DateTime.tryParse('${row['consent']}');
      if (agreed != null &&
          base != null &&
          !agreed.isBefore(base) &&
          !agreed.isAfter(DateTime.now())) {
        row['ccProof'] = licenseProof(row);
      } else {
        row.remove('ccByAt');
      }
      sql.execute('INSERT INTO local_translations VALUES(?,?,?,?,?,?)', [
        id,
        row['referenceId'],
        row['lang'],
        row['speaker'],
        row['consent'],
        jsonEncode(row),
      ]);
      detail('text_versions', id, {
        'raw': row['text'],
        'normalized': row['normalized'],
      });
      detail('phonetic_transcriptions', id, {
        'ipa': row['ipa'],
        'version': row['ruleVersion'],
        'status': row['phoneticStatus'],
      });
      if (row['sha'] != null) {
        final audio = uid();
        sql.execute('INSERT INTO audio_recordings VALUES(?,?,?)', [
          audio,
          id,
          row['sha'],
        ]);
        detail('audio_segments', audio, [row['start'], row['end']]);
        detail('quality_checks', audio, row['quality']);
      }
      sql.execute('INSERT INTO sync_queue VALUES(?,?,?)', [uid(), id, now()]);
      community.onContribute(row);
    }

    if (inTransaction) {
      write();
    } else {
      transaction(write);
      refresh();
    }
  }

  void review(
    Entry source,
    String transcript, {
    required bool approve,
    required bool phonetics,
    double? start,
    double? end,
  }) {
    final id = source['id'];
    final row = Entry.of(rows.singleWhere((r) => r['id'] == id));
    if (row['legacy'] == true ||
        data['consent'] == null ||
        transcript.trim().isEmpty) {
      throw const FormatException('Relecture impossible.');
    }
    if (row['validated'] == true && row['speaker'] == data['speaker']) {
      throw const FormatException(
        'Seul un autre profil peut modifier la validation.',
      );
    }
    final audio = row['sha'] != null;
    if (approve && row['speaker'] == data['speaker']) {
      throw const FormatException(
        'Un autre profil doit valider cette contribution.',
      );
    }
    final transcribing = row['voiceOnly'] == true && row['text'] == '';
    if (transcribing && approve) {
      throw const FormatException('Transcrivez avant de valider.');
    }
    if (approve && row['transcriber'] == data['speaker']) {
      throw const FormatException(
        'Un autre profil doit vérifier la transcription.',
      );
    }
    if (approve &&
        !refs.any(
          (r) => r['id'] == row['referenceId'] && r['fr'] == row['fr'],
        )) {
      throw const FormatException('La référence ne correspond plus.');
    }
    if (approve && transcript != row['text']) {
      throw const FormatException(
        'Le texte diffère. Conservez la correction et créez une nouvelle contribution.',
      );
    }
    if (audio &&
        (start == null ||
            end == null ||
            start < 0 ||
            end <= start ||
            end > row['duration'] ||
            sha256.convert(File(wav(id)).readAsBytesSync()).toString() !=
                row['sha'])) {
      throw const FormatException('Audio ou bornes invalides.');
    }
    if (transcribing) {
      row.addAll({
        'text': transcript,
        'transcriber': data['speaker'],
        'translationId': const Uuid().v5(
          row['referenceId'],
          jsonEncode([row['lang'], transcript]),
        ),
        ...profile(row['lang']).analyze(transcript),
      });
    }
    final audit = {
      'reviewer': data['speaker'],
      'at': now(),
      'approved': approve,
      'phonetics': phonetics,
      'transcript': transcript,
    };
    row.addAll({
      'transcript': transcript,
      'validated': approve,
      'audioValidated': approve && audio,
      'review': audit,
      'status': approve
          ? 'Validée'
          : transcribing
          ? 'Transcrite'
          : 'À revoir',
      if (approve && audio) 'audioText': transcript,
      if (audio) ...{'start': start, 'end': end},
    });
    transaction(() {
      sql.execute('UPDATE local_translations SET body=? WHERE id=?', [
        jsonEncode(row),
        id,
      ]);
      if (transcribing) {
        detail('text_versions', id, {
          'raw': transcript,
          'normalized': row['normalized'],
        });
        detail('phonetic_transcriptions', id, {
          'ipa': row['ipa'],
          'version': row['ruleVersion'],
        });
      }
      detail('validations', id, audit);
      detail(audio ? 'human_transcriptions' : 'text_versions', id, audit);
      if (audio) {
        detail(
          'audio_segments',
          sql.select('SELECT id FROM audio_recordings WHERE translation=?', [
                id,
              ]).first['id']
              as String,
          [start, end],
        );
      }
      if (approve && audio) {
        sql.execute(
          'DELETE FROM collection_requests WHERE lang=? AND referenceId=? AND query IN (?,?)',
          [row['lang'], row['referenceId'], row['text'], ''],
        );
      }
      sql.execute('INSERT OR REPLACE INTO sync_queue VALUES(?,?,?)', [
        uid(),
        id,
        now(),
      ]);
    });
    refresh();
  }

  bool eligible(Entry r) =>
      r['audioValidated'] == true &&
      r['validated'] == true &&
      r['consent'] != null &&
      r['referenceId'] != null &&
      r['text'] != '' &&
      r['fr'] != '' &&
      r['audioText'] == r['text'] &&
      r['legacy'] != true;

  /// Prises exclues lors du dernier export (avec la raison).
  List<Exclusion> lastExcluded = [];
  Uint8List export(List records, {bool enriched = false}) {
    final zip = Archive();
    String cell(dynamic x) {
      var value = x?.toString() ?? '';
      if (RegExp(r'^\s*[=+@-]').hasMatch(value)) value = "'$value";
      return '"${value.replaceAll('"', '""')}"';
    }

    final candidates = <Entry>[];
    final audio = <String, Uint8List>{};
    for (final id in records.map((r) => r['id']).toSet()) {
      final result = sql.select(
        'SELECT body FROM local_translations WHERE id=?',
        [id],
      );
      if (result.isEmpty) continue;
      final r = jsonDecode(result.first['body']) as Entry;
      if (!eligible(r)) continue;
      // Retrait de consentement : le profil et son accord doivent exister.
      if (sql.select('SELECT 1 FROM consents WHERE speaker=? AND agreed=?', [
        r['speaker'],
        r['consent'],
      ]).isEmpty) {
        continue;
      }
      if (issues(r).isNotEmpty) {
        throw const FormatException(
          'Contribution incohérente. Vérifiez sa fiche.',
        );
      }
      final bytes = File(wav(id)).readAsBytesSync();
      if (sha256.convert(bytes).toString() != r['sha']) {
        throw const FormatException('Intégrité audio incorrecte.');
      }
      candidates.add(r);
      audio[id] = bytes;
    }
    final excluded = auditTakes(audio);
    lastExcluded = excluded;
    final dropped = excluded.map((e) => e.id).toSet();
    final kept = candidates.where((r) => !dropped.contains(r['id'])).toList();
    if (kept.isEmpty) {
      throw FormatException(
        excluded.isEmpty
            ? 'Aucune voix validée.'
            : 'Toutes les prises sont exclues : ${excluded.first.reason}.',
      );
    }
    final splits = assignSplits(kept.map((r) => '${r['speaker']}'));
    final csv = StringBuffer(
      'id_son,fichier,phrase_fr,debut_s,fin_s,locuteur,genre,âge,région,statut\r\n',
    );
    final splitCsv = {
      for (final k in ['train', 'validation', 'test'])
        k: StringBuffer(
          'id_son,fichier,phrase_fr,texte_local,langue,locuteur_hash,type,duree_s\r\n',
        ),
    };
    final entries = <Entry>[];
    for (final r in kept) {
      final id = r['id'];
      final path = 'audios/$id.wav';
      if (!enriched) {
        zip.addFile(ArchiveFile.bytes('echo_guinee_corpus/$path', audio[id]!));
      }
      final split = splits['${r['speaker']}']!;
      final type = textType('${r['fr']}');
      final hash = speakerHash('${r['speaker']}');
      csv.write(
        '${[id, path, r['fr'], r['start'], r['end'], r['speaker'], r['gender'], r['age'], r['region'], r['status']].map(cell).join(',')}\r\n',
      );
      splitCsv[split]!.write(
        '${[id, path, r['fr'], r['text'], r['lang'], hash, type, r['duration']].map(cell).join(',')}\r\n',
      );
      entries.add({
        ...r,
        'fichier': path,
        'type': type,
        'split': split,
        'locuteur_hash': hash,
        'audioId': sql.select(
          'SELECT id FROM audio_recordings WHERE translation=?',
          [id],
        ).first['id'],
        'versions': sql
            .select('SELECT body FROM text_versions WHERE parent=?', [id])
            .map((v) => jsonDecode(v['body']))
            .toList(),
        'validationHistory': sql
            .select('SELECT body FROM validations WHERE parent=?', [id])
            .map((v) => jsonDecode(v['body']))
            .toList(),
      });
    }
    final stats = buildStats(entries, excluded);
    final report = StringBuffer('id_son,raison\r\n');
    for (final e in excluded) {
      report.write('${[e.id, e.reason].map(cell).join(',')}\r\n');
    }
    for (final k in splitCsv.keys) {
      zip.addFile(
        ArchiveFile.string(
          'echo_guinee_corpus/splits/$k.csv',
          splitCsv[k].toString(),
        ),
      );
    }
    final bytes = enriched
        ? utf8.encode(entries.map(jsonEncode).join('\n'))
        : ZipEncoder().encode(
            zip
              ..addFile(
                ArchiveFile.string(
                  'echo_guinee_corpus/traductions.jsonl',
                  entries
                      .map(
                        (r) => jsonEncode({
                          for (final key in [
                            'id',
                            'fichier',
                            'lang',
                            'fr',
                            'text',
                            'translationId',
                            'sha',
                            'type',
                            'split',
                            'locuteur_hash',
                            'variant',
                          ])
                            key: r[key],
                        }),
                      )
                      .join('\n'),
                ),
              )
              ..addFile(
                ArchiveFile.string(
                  'echo_guinee_corpus/donnees.csv',
                  csv.toString(),
                ),
              )
              ..addFile(
                ArchiveFile.string(
                  'echo_guinee_corpus/datasheet.md',
                  buildDatasheet(stats, excluded),
                ),
              )
              ..addFile(
                ArchiveFile.string(
                  'echo_guinee_corpus/stats.json',
                  statsJson(stats),
                ),
              )
              ..addFile(
                ArchiveFile.string(
                  'echo_guinee_corpus/rapport_exclusions.csv',
                  report.toString(),
                ),
              ),
          );
    sql.execute('INSERT INTO dataset_exports VALUES(?,?,?)', [
      uid(),
      now(),
      jsonEncode({
        'enriched': enriched,
        'ids': entries.map((r) => r['id']).toList(),
      }),
    ]);
    return Uint8List.fromList(bytes);
  }
}

int dailyProgress(Local db, DateTime today) {
  final seen = <String>{};
  for (final row in db.rows) {
    if (row['speaker'] != db.data['speaker'] ||
        row['lang'] != db.data['lang'] ||
        row['legacy'] == true) {
      continue;
    }
    final day = DateTime.tryParse(row['personal'] ?? '')?.toLocal();
    if (day != null &&
        day.year == today.year &&
        day.month == today.month &&
        day.day == today.day &&
        row['referenceId'] is String) {
      seen.add(row['referenceId']);
    }
  }
  return seen.length;
}

String licenseProof(Entry r) => sha256
    .convert(
      utf8.encode(
        jsonEncode([
          'CC-BY-4.0-v1',
          r['id'],
          r['speaker'],
          r['consent'],
          r['ccByAt'],
          r['lang'],
          r['fr'],
          r['text'],
          r['sha'],
        ]),
      ),
    )
    .toString();
