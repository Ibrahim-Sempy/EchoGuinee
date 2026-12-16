import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'consensus.dart';
import 'local.dart';

export 'consensus.dart';

/// Migration non destructive v4 → v5. Les tables de contribution existantes
/// ne sont pas modifiées. Les évaluations n'ont pas de clé étrangère vers
/// local_translations : elles peuvent concerner une contribution importée d'un
/// autre appareil (remote_contributions) ou arriver avant elle.
const communitySchema = '''
CREATE TABLE engine_meta(key TEXT PRIMARY KEY,value TEXT NOT NULL);
INSERT INTO engine_meta VALUES('device',lower(hex(randomblob(16))));
CREATE TABLE evaluations(id TEXT PRIMARY KEY,translation TEXT NOT NULL,evaluator TEXT NOT NULL,lang TEXT NOT NULL,device TEXT NOT NULL,mode TEXT NOT NULL,verdict TEXT NOT NULL,control INTEGER NOT NULL DEFAULT 0,consolidated INTEGER NOT NULL DEFAULT 0,created TEXT NOT NULL,body TEXT NOT NULL,UNIQUE(translation,evaluator));
CREATE INDEX evaluations_translation ON evaluations(translation);
CREATE TABLE consensus_state(translation TEXT PRIMARY KEY,status TEXT NOT NULL,confidence REAL,acoustic REAL,body TEXT NOT NULL,updated TEXT NOT NULL);
CREATE TABLE decision_log(id TEXT PRIMARY KEY,translation TEXT NOT NULL,at TEXT NOT NULL,from_status TEXT,to_status TEXT NOT NULL,config_version INTEGER,reason TEXT);
CREATE INDEX decision_translation ON decision_log(translation);
CREATE TABLE arbitrations(id TEXT PRIMARY KEY,translation TEXT NOT NULL,arbiter TEXT NOT NULL,lang TEXT NOT NULL,decision TEXT NOT NULL,reason TEXT,device TEXT NOT NULL,created TEXT NOT NULL,UNIQUE(translation,arbiter));
CREATE TABLE corrections(id TEXT PRIMARY KEY,translation TEXT NOT NULL,kind TEXT NOT NULL,original TEXT,proposed TEXT NOT NULL,author TEXT NOT NULL,evaluation TEXT,created TEXT NOT NULL,UNIQUE(translation,author,kind));
CREATE TABLE reputation(speaker TEXT NOT NULL,lang TEXT NOT NULL,variant TEXT NOT NULL DEFAULT '',good REAL NOT NULL DEFAULT 0,total REAL NOT NULL DEFAULT 0,controls INTEGER NOT NULL DEFAULT 0,controls_ok INTEGER NOT NULL DEFAULT 0,PRIMARY KEY(speaker,lang,variant));
CREATE TABLE reputation_applied(key TEXT PRIMARY KEY);
CREATE TABLE validation_points(id TEXT PRIMARY KEY,speaker TEXT NOT NULL,lang TEXT NOT NULL,evaluation TEXT UNIQUE,points INTEGER NOT NULL,day TEXT NOT NULL);
CREATE TABLE op_log(seq INTEGER PRIMARY KEY AUTOINCREMENT,id TEXT UNIQUE NOT NULL,kind TEXT NOT NULL,entity TEXT NOT NULL,device TEXT NOT NULL,created TEXT NOT NULL,payload TEXT NOT NULL,acked INTEGER NOT NULL DEFAULT 0);
CREATE TABLE applied_ops(id TEXT PRIMARY KEY,device TEXT NOT NULL,at TEXT NOT NULL);
CREATE TABLE remote_contributions(id TEXT PRIMARY KEY,device TEXT NOT NULL,lang TEXT NOT NULL,body TEXT NOT NULL,sha TEXT,imported TEXT NOT NULL);
CREATE TABLE sync_cursors(peer TEXT PRIMARY KEY,last_seq INTEGER NOT NULL);
CREATE TRIGGER contribution_withdrawn AFTER DELETE ON local_translations BEGIN
 DELETE FROM evaluations WHERE translation=OLD.id;
 DELETE FROM consensus_state WHERE translation=OLD.id;
 DELETE FROM arbitrations WHERE translation=OLD.id;
 DELETE FROM corrections WHERE translation=OLD.id;
 INSERT INTO op_log(id,kind,entity,device,created,payload) VALUES(lower(hex(randomblob(16))),'withdraw-contribution',OLD.id,(SELECT value FROM engine_meta WHERE key='device'),strftime('%Y-%m-%dT%H:%M:%fZ','now'),json_object('id',OLD.id));
END;
''';

/// Poids relatif de chaque mode : une écoute à l'aveugle est plus
/// indépendante qu'un avis donné avec la traduction sous les yeux.
const modeFactor = {
  'blind': 1.0,
  'transcription': 1.0,
  'visible': .8,
  'pronunciation': .8,
  'context': .8,
  'compare': .8,
  'acoustic': .0,
};

/// Points de base par mode (la qualité prime sur la quantité).
const modePoints = {
  'blind': 3,
  'transcription': 3,
  'visible': 2,
  'pronunciation': 2,
  'context': 2,
  'compare': 2,
  'acoustic': 1,
};

class Candidate {
  final String id;
  final bool remote, control;
  final Entry row;
  final int evaluations;
  final String status;

  /// Texte à montrer à l'évaluateur (traduction réelle ou, pour un contrôle,
  /// une fausse traduction connue).
  final String shown;
  const Candidate(
    this.id,
    this.row,
    this.evaluations,
    this.status, {
    this.remote = false,
    this.control = false,
    this.shown = '',
  });
  bool get hasAudio => row['sha'] != null;
}

class EvalOutcome {
  final String status;
  final int points;
  final String? feedback;
  const EvalOutcome(this.status, this.points, [this.feedback]);
}

class Standing {
  final int points, level, evaluations;
  final double reputation;
  const Standing(this.points, this.level, this.evaluations, this.reputation);
}

final _instances = Expando<Community>();

extension CommunityAccess on Local {
  Community get community => _instances[this] ??= Community(this);
}

class Community {
  final Local db;
  Community(this.db);
  bool _dirty = false;

  String get me => db.data['speaker'] as String;
  String get device => db.sql
      .select("SELECT value FROM engine_meta WHERE key='device'")
      .first['value'];

  ConsensusConfig get config {
    final r = db.sql.select("SELECT value FROM engine_meta WHERE key='config'");
    return r.isEmpty
        ? const ConsensusConfig()
        : ConsensusConfig.fromJson(jsonDecode(r.first['value']));
  }

  /// Enregistre de nouveaux seuils (versionnés) et recalcule les statuts.
  void saveConfig(Map<String, dynamic> changes) {
    final current = config;
    final next = current.copyWith({...changes, 'version': current.version + 1});
    db.transaction(() {
      db.sql.execute("INSERT OR REPLACE INTO engine_meta VALUES('config',?)", [
        jsonEncode(next.toJson()),
      ]);
      for (final row in db.sql.select(
        'SELECT DISTINCT translation FROM evaluations',
      )) {
        recompute(row['translation']);
      }
    });
    _flush();
  }

  // ---------------------------------------------------------------- lecture

  Entry? contribution(String id) {
    final local = db.readRow(id);
    if (local != null) return local;
    final r = db.sql.select(
      'SELECT body FROM remote_contributions WHERE id=?',
      [id],
    );
    if (r.isEmpty) return null;
    return (jsonDecode(r.first['body']) as Entry)..['remote'] = true;
  }

  File audioFile(String id) => db.readRow(id) != null
      ? File(db.wav(id))
      : File('${db.dir.path}/remote/$id.wav');

  String variantOf(Entry row) => '${row['variant'] ?? ''}';

  String status(String id) {
    final r = db.sql.select(
      'SELECT status FROM consensus_state WHERE translation=?',
      [id],
    );
    return r.isEmpty ? 'nouvelle' : r.first['status'];
  }

  Entry state(String id) {
    final r = db.sql.select(
      'SELECT * FROM consensus_state WHERE translation=?',
      [id],
    );
    if (r.isEmpty) return {'status': 'nouvelle', 'confidence': 0.0};
    return {...Entry.from(r.first), ...jsonDecode(r.first['body']) as Entry};
  }

  List<Entry> history(String id) => db.sql
      .select('SELECT * FROM decision_log WHERE translation=? ORDER BY at', [
        id,
      ])
      .map(Entry.from)
      .toList();

  double reputation(String speaker, String lang, [String variant = '']) {
    double score(String v, {int minTotal = 0}) {
      final r = db.sql.select(
        'SELECT good,total FROM reputation WHERE speaker=? AND lang=? AND variant=?',
        [speaker, lang, v],
      );
      if (r.isEmpty || (r.first['total'] as num) < minTotal) return -1;
      return ((r.first['good'] as num) + 2) / ((r.first['total'] as num) + 4);
    }

    if (variant.isNotEmpty) {
      final v = score(variant, minTotal: 3);
      if (v >= 0) return v;
    }
    final base = score('');
    return base < 0 ? .5 : base;
  }

  int evaluationCount(String speaker) =>
      db.sql.select(
            'SELECT count(*) n FROM evaluations WHERE evaluator=? AND control=0',
            [speaker],
          ).first['n']
          as int;

  /// Série d'avis identiques : indice d'un vote machinal.
  bool suspicious(String speaker) {
    final n = config.suspiciousStreak;
    final r = db.sql.select(
      'SELECT verdict FROM evaluations WHERE evaluator=? AND control=0 ORDER BY created DESC LIMIT ?',
      [speaker, n],
    );
    return r.length >= n && r.map((x) => x['verdict']).toSet().length == 1;
  }

  Standing standing(String speaker, String lang) {
    final pts =
        db.sql.select(
              'SELECT coalesce(sum(points),0) n FROM validation_points WHERE speaker=?',
              [speaker],
            ).first['n']
            as int;
    return Standing(
      pts,
      sqrt(pts / 5).floor(),
      evaluationCount(speaker),
      reputation(speaker, lang),
    );
  }

  // ------------------------------------------------------------------ file

  bool _evaluatedByMe(String id) => db.sql.select(
    'SELECT 1 FROM evaluations WHERE translation=? AND evaluator=?',
    [id, me],
  ).isNotEmpty;

  // Filter and order in SQLite, then decode just the requested candidates.
  List<Candidate> _pool({String kind = 'queue', String? mode, int limit = -1}) {
    final filter = switch (kind) {
      'arbitration' => "status IN ('contestee','a_arbitrer') AND NOT EXISTS (SELECT 1 FROM arbitrations a WHERE a.translation=p.id AND a.arbiter=?2)",
      'control' => "status IN ('validee_consensus','haute_confiance') AND txt<>'' AND mine=0",
      _ => "status NOT IN ('validee_consensus','haute_confiance','rejetee') AND mine=0 AND (txt<>'' OR voiced)",
    };
    final mission = switch (mode) {
      null => '1',
      'visible' || 'context' => "txt<>''",
      _ => 'voiced',
    };
    final data = db.sql.select(
      """
      WITH sources AS (
        SELECT id,body,0 AS remote FROM local_translations
        WHERE lang=?1 AND speaker<>?2 AND consent IS NOT NULL
        UNION ALL SELECT id,body,1 FROM remote_contributions WHERE lang=?1
      ), votes AS (
        SELECT translation, sum(control=0) AS n, max(evaluator=?2) AS mine
        FROM evaluations GROUP BY translation
      ), p AS (
        SELECT x.id,x.body,x.remote,coalesce(v.n,0) AS n,coalesce(v.mine,0) AS mine,
          coalesce(s.status,'nouvelle') AS status,
          json_extract(x.body,'\$.text') AS txt,
          json_extract(x.body,'\$.sha') IS NOT NULL AS voiced
        FROM sources x LEFT JOIN votes v ON v.translation=x.id
        LEFT JOIN consensus_state s ON s.translation=x.id
        WHERE json_extract(x.body,'\$.speaker')<>?2 AND json_extract(x.body,'\$.consent') IS NOT NULL
          AND coalesce(json_extract(x.body,'\$.legacy'),0)=0
      )
      SELECT * FROM p WHERE $filter AND $mission
      ORDER BY n, json_extract(body,'\$.created'),id LIMIT ?3
    """,
      [db.data['lang'], me, limit],
    );
    return [
      for (final r in data)
        Candidate(
          r['id'],
          jsonDecode(r['body']),
          r['n'],
          r['status'],
          remote: r['remote'] == 1,
          shown: r['txt'] ?? '',
        ),
    ];
  }

  List<Candidate> queue({int limit = 30, String? mode}) =>
      _pool(limit: max(0, limit), mode: mode);
  List<Candidate> arbitrationQueue() => _pool(kind: 'arbitration');

  /// Exercice de contrôle : une prise déjà solidement validée, présentée soit
  /// avec sa vraie traduction, soit avec une traduction connue pour être
  /// fausse. L'utilisateur ne voit aucune différence.
  Candidate? control() {
    final trusted = _pool(kind: 'control');
    if (trusted.isEmpty) return null;
    final seed = evaluationCount(me);
    final pick = trusted[seed % trusted.length];
    final others = trusted
        .where((c) => !sameText('${c.row['text']}', '${pick.row['text']}'))
        .toList();
    final wrong = seed.isOdd && others.isNotEmpty;
    return Candidate(
      pick.id,
      pick.row,
      pick.evaluations,
      pick.status,
      remote: pick.remote,
      control: true,
      shown: wrong
          ? '${others[seed % others.length].row['text']}'
          : '${pick.row['text']}',
    );
  }

  /// Prochaine contribution : un exercice de contrôle toutes les cinq
  /// évaluations lorsque c'est possible.
  Candidate? next({String mode = 'visible'}) {
    if ((mode == 'visible' || mode == 'blind') &&
        (evaluationCount(me) + 1) % 5 == 0) {
      final c = control();
      if (c != null && (mode == 'visible' || c.hasAudio)) return c;
    }
    final q = queue(limit: 1, mode: mode);
    return q.isEmpty ? null : q.first;
  }

  /// Une mission d'écoute exige un audio ; « vrai ou faux » exige un texte.
  bool fits(Candidate c, String mode) => switch (mode) {
    'visible' || 'context' => c.row['text'] != '',
    _ => c.hasAudio,
  };

  // ------------------------------------------------------------ évaluation

  EvalOutcome submit(
    String id, {
    required String mode,
    Verdict? verdict,
    String understood = '',
    String proposal = '',
    String? variant,
    int? quality,
    bool heard = false,
    double listened = 0,
    bool control = false,
    String shown = '',
  }) {
    final cfg = config;
    if (db.data['consent'] == null) {
      throw const FormatException('Un accord adulte est nécessaire.');
    }
    final row = contribution(id);
    if (row == null) throw const FormatException('Contribution introuvable.');
    if (row['speaker'] == me) {
      throw const FormatException(
        'Vous ne pouvez pas valider votre propre contribution.',
      );
    }
    if (row['lang'] != db.data['lang']) {
      throw FormatException('Choisissez ${row['lang']} pour évaluer.');
    }
    if (row['consent'] == null || row['legacy'] == true) {
      throw const FormatException('Contribution non évaluable.');
    }
    if (_evaluatedByMe(id)) {
      throw const FormatException('Vous avez déjà évalué cette contribution.');
    }
    if (!modeFactor.containsKey(mode)) {
      throw const FormatException('Mode de validation inconnu.');
    }
    if (row['sha'] != null && (!heard || listened < cfg.minListenRatio)) {
      throw const FormatException(
        'Écoutez la voix en entier avant de répondre.',
      );
    }
    final since = DateTime.now()
        .toUtc()
        .subtract(const Duration(minutes: 1))
        .toIso8601String();
    if ((db.sql.select(
              'SELECT count(*) n FROM evaluations WHERE evaluator=? AND created>?',
              [me, since],
            ).first['n']
            as int) >=
        cfg.maxEvaluationsPerMinute) {
      throw const FormatException('Trop rapide. Prenez le temps d’écouter.');
    }
    final truth = '${row['text']}';
    final linguistic = {
      Verdict.correct,
      Verdict.incorrect,
      Verdict.variant,
      Verdict.contextual,
    };
    var v = verdict;
    var proposed = proposal.trim();
    switch (mode) {
      case 'blind' || 'transcription':
        final heardText = understood.trim();
        if (v == null || linguistic.contains(v) || v == Verdict.divergent) {
          if (heardText.isEmpty) {
            throw const FormatException('Écrivez ce que vous comprenez.');
          }
          if (truth.isEmpty) {
            // Pas de texte de référence : la saisie est une transcription.
            v = Verdict.unknown;
            proposed = heardText;
          } else if (sameText(heardText, truth)) {
            v = Verdict.correct;
          } else {
            v = mode == 'blind' ? Verdict.divergent : Verdict.incorrect;
            proposed = heardText;
          }
        }
      case 'acoustic':
        if (quality == null || quality < 1 || quality > 3) {
          throw const FormatException('Choisissez la clarté du son.');
        }
        v = quality == 1 && verdict == Verdict.defective
            ? Verdict.defective
            : Verdict.unknown;
      default:
        if (v == null) throw const FormatException('Choisissez une réponse.');
        if (v == Verdict.divergent) v = Verdict.incorrect;
    }
    final finalVerdict = v;

    String? feedback;
    var passed = true;
    if (control) {
      final mustAgree = sameText(shown, truth);
      final agrees = {Verdict.correct, Verdict.variant, Verdict.contextual};
      passed = switch (mode) {
        'blind' => finalVerdict == Verdict.correct,
        _ =>
          finalVerdict == Verdict.unknown ||
              (mustAgree
                  ? agrees.contains(finalVerdict)
                  : finalVerdict == Verdict.incorrect),
      };
      feedback = passed ? 'Bien joué !' : 'Écoutez encore plus attentivement.';
    }
    final evalId = uid();
    final createdAt = now();
    final body = {
      'understood': understood.trim(),
      'proposal': proposed,
      'variant': variant,
      'quality': quality,
      'listened': listened,
      'shown': control ? shown : null,
      'control': control,
      'passed': control ? passed : null,
    };
    late int points;
    db.transaction(() {
      db.sql.execute('INSERT INTO evaluations VALUES(?,?,?,?,?,?,?,?,?,?,?)', [
        evalId,
        id,
        me,
        row['lang'],
        device,
        mode,
        finalVerdict.name,
        control ? 1 : 0,
        0,
        createdAt,
        jsonEncode(body),
      ]);
      _afterEvaluation(evalId, id, row, mode, finalVerdict, proposed, control);
      _op('evaluation', id, {
        'id': evalId,
        'translation': id,
        'evaluator': me,
        'lang': row['lang'],
        'device': device,
        'mode': mode,
        'verdict': finalVerdict.name,
        'control': control,
        'created': createdAt,
        'body': body,
      });
      if (control) _control(me, '${row['lang']}', passed);
      points = _award(evalId, mode, finalVerdict, control, passed, understood);
      if (!control) recompute(id);
    });
    _flush();
    return EvalOutcome(status(id), points, feedback);
  }

  void _afterEvaluation(
    String evalId,
    String id,
    Entry row,
    String mode,
    Verdict v,
    String proposal,
    bool control,
  ) {
    if (control || proposal.isEmpty || sameText(proposal, '${row['text']}')) {
      return;
    }
    final kind = mode == 'blind' || mode == 'transcription'
        ? 'transcription'
        : 'translation';
    db.sql.execute(
      'INSERT OR IGNORE INTO corrections VALUES(?,?,?,?,?,?,?,?)',
      [uid(), id, kind, row['text'], proposal, me, evalId, now()],
    );
  }

  int _award(
    String evalId,
    String mode,
    Verdict v,
    bool control,
    bool passed,
    String understood,
  ) {
    var pts = control ? (passed ? 3 : 0) : (modePoints[mode] ?? 0);
    if (!control && v == Verdict.unknown && mode != 'acoustic') pts = 1;
    if ((mode == 'blind') && !control && understood.trim().isEmpty) pts = 1;
    if (suspicious(me)) pts = 0;
    final day = now().substring(0, 10);
    final used =
        db.sql.select(
              'SELECT coalesce(sum(points),0) n FROM validation_points WHERE speaker=? AND day=?',
              [me, day],
            ).first['n']
            as int;
    pts = min(pts, max(0, config.dailyPointCap - used));
    db.sql.execute('INSERT INTO validation_points VALUES(?,?,?,?,?,?)', [
      uid(),
      me,
      db.data['lang'],
      evalId,
      pts,
      day,
    ]);
    return pts;
  }

  void _control(String who, String lang, bool ok) {
    db.sql.execute(
      'INSERT OR IGNORE INTO reputation(speaker,lang,variant) VALUES(?,?,?)',
      [who, lang, ''],
    );
    db.sql.execute(
      'UPDATE reputation SET good=good+?,total=total+3,controls=controls+1,controls_ok=controls_ok+? WHERE speaker=? AND lang=? AND variant=?',
      [ok ? 3 : 0, ok ? 1 : 0, who, lang, ''],
    );
  }

  // ------------------------------------------------------------- arbitrage

  bool canArbitrate(String speaker, String lang) =>
      reputation(speaker, lang) >= config.arbiterMinReputation &&
      evaluationCount(speaker) >= config.arbiterMinEvaluations;

  /// [decision] : `valid`, `invalid` ou `variant`. L'arbitrage ne supprime
  /// aucune évaluation : il s'ajoute à l'historique.
  void arbitrate(String id, String decision, {String reason = ''}) {
    if (!{'valid', 'invalid', 'variant'}.contains(decision)) {
      throw const FormatException('Décision inconnue.');
    }
    final row = contribution(id);
    if (row == null) throw const FormatException('Contribution introuvable.');
    if (row['speaker'] == me) {
      throw const FormatException(
        'Vous ne pouvez pas arbitrer votre contribution.',
      );
    }
    if (row['lang'] != db.data['lang']) {
      throw FormatException('Choisissez ${row['lang']} pour arbitrer.');
    }
    if (!canArbitrate(me, '${row['lang']}')) {
      throw const FormatException(
        'L’arbitrage demande plus d’expérience dans cette langue.',
      );
    }
    if (!{'contestee', 'a_arbitrer'}.contains(status(id))) {
      throw const FormatException(
        'Cette contribution n’attend pas d’arbitrage.',
      );
    }
    if (db.sql.select(
      'SELECT 1 FROM arbitrations WHERE translation=? AND arbiter=?',
      [id, me],
    ).isNotEmpty) {
      throw const FormatException('Vous avez déjà arbitré cette contribution.');
    }
    final arbId = uid();
    final at = now();
    db.transaction(() {
      db.sql.execute('INSERT INTO arbitrations VALUES(?,?,?,?,?,?,?,?)', [
        arbId,
        id,
        me,
        row['lang'],
        decision,
        reason,
        device,
        at,
      ]);
      _op('arbitration', id, {
        'id': arbId,
        'translation': id,
        'arbiter': me,
        'lang': row['lang'],
        'decision': decision,
        'reason': reason,
        'device': device,
        'created': at,
      });
      db.sql.execute('INSERT INTO validation_points VALUES(?,?,?,?,?,?)', [
        uid(),
        me,
        row['lang'],
        arbId,
        4,
        at.substring(0, 10),
      ]);
      recompute(id);
    });
    _flush();
  }

  String? _arbitration(String id) {
    final rows = db.sql.select(
      'SELECT arbiter,lang,decision FROM arbitrations WHERE translation=?',
      [id],
    );
    if (rows.length < config.arbitrationQuorum) return null;
    final weights = <String, double>{};
    var total = 0.0;
    for (final r in rows) {
      final w = max(.1, reputation(r['arbiter'], r['lang']));
      weights[r['decision']] = (weights[r['decision']] ?? 0) + w;
      total += w;
    }
    final top = weights.entries.reduce((a, b) => a.value >= b.value ? a : b);
    return top.value / total > .5 ? top.key : null;
  }

  // ------------------------------------------------------------- recalcul

  List<Vote> votes(String id, String lang, String variant) {
    final cfg = config;
    final out = <Vote>[];
    final author = contribution(id)?['speaker'];
    for (final r in db.sql.select(
      'SELECT * FROM evaluations WHERE translation=? AND control=0',
      [id],
    )) {
      if (r['evaluator'] == author) continue;
      final body = jsonDecode(r['body']) as Entry;
      final verdict = Verdict.values.byName(r['verdict']);
      var w =
          cfg.weightFor(reputation(r['evaluator'], lang, variant)) *
          (modeFactor[r['mode']] ?? 1);
      if (suspicious(r['evaluator'])) w = min(w, cfg.suspectWeight);
      out.add(
        Vote(
          id: r['id'],
          evaluator: r['evaluator'],
          device: r['device'],
          mode: r['mode'],
          verdict: verdict,
          // Un avis purement acoustique ne porte pas de poids linguistique.
          weight: r['mode'] == 'acoustic' ? 0 : w,
          understood: body['understood'],
          proposal: body['proposal'],
          variant: body['variant'],
          quality: body['quality'],
          consolidated: r['consolidated'] == 1,
        ),
      );
    }
    return out;
  }

  double? autoAcoustic(Entry row) {
    final q = row['quality'];
    final d = row['duration'];
    if (q is! Map || d is! num || d <= 0) return null;
    var s = 1.0;
    s -= min(.5, ((q['silentSeconds'] ?? 0) / d) * .6);
    s -= min(.3, ((q['clippedSamples'] ?? 0) / (d * 16000)) * 100);
    if ((q['energy'] ?? 1) < .0005) s -= .3;
    return s.clamp(0, 1).toDouble();
  }

  /// Correction acceptée : proposée de façon indépendante par au moins
  /// `correctionSupport` évaluateurs distincts. L'audio et le texte d'origine
  /// restent inchangés.
  Entry? acceptedCorrection(String id) {
    final groups = <String, Entry>{};
    for (final r in db.sql.select(
      'SELECT kind,proposed,author FROM corrections WHERE translation=?',
      [id],
    )) {
      final key = '${r['kind']}|${comparable(r['proposed'])}';
      final g = groups.putIfAbsent(
        key,
        () => {'kind': r['kind'], 'text': r['proposed'], 'authors': <String>{}},
      );
      (g['authors'] as Set<String>).add(r['author']);
    }
    Entry? best;
    for (final g in groups.values) {
      final n = (g['authors'] as Set).length;
      if (n >= config.correctionSupport &&
          (best == null || n > (best['support'] as int))) {
        best = {'kind': g['kind'], 'text': g['text'], 'support': n};
      }
    }
    return best;
  }

  Assessment recompute(String id) {
    final row = contribution(id);
    final cfg = config;
    if (row == null) {
      return assess(votes: const [], config: cfg);
    }
    final lang = '${row['lang']}';
    final correction = acceptedCorrection(id);
    final a = assess(
      votes: votes(id, lang, variantOf(row)),
      config: cfg,
      autoAcoustic: autoAcoustic(row),
      arbitration: _arbitration(id),
      corrected: correction != null,
    );
    final previous = db.sql.select(
      'SELECT status FROM consensus_state WHERE translation=?',
      [id],
    );
    final before = previous.isEmpty ? null : previous.first['status'];
    db.sql.execute(
      'INSERT OR REPLACE INTO consensus_state VALUES(?,?,?,?,?,?)',
      [
        id,
        a.status,
        a.confidence,
        a.acoustic,
        jsonEncode({...a.toJson(), 'correction': correction}),
        now(),
      ],
    );
    if (before != a.status) {
      db.sql.execute('INSERT INTO decision_log VALUES(?,?,?,?,?,?,?)', [
        uid(),
        id,
        now(),
        before,
        a.status,
        cfg.version,
        a.reason,
      ]);
    }
    _gate(id, a);
    if (finalStatuses.contains(a.status)) _reputation(id, row, a);
    return a;
  }

  void recomputeAll([Iterable<String>? ids]) {
    final all =
        ids ??
        db.sql
            .select('SELECT DISTINCT translation FROM evaluations')
            .map((r) => r['translation'] as String)
            .toList();
    db.transaction(() {
      for (final id in all) {
        recompute(id);
      }
    });
    _flush();
  }

  /// La validation communautaire pilote l'éligibilité à l'export, sans jamais
  /// abaisser une relecture existante tant qu'aucune contestation n'existe.
  void _gate(String id, Assessment a) {
    final row = db.readRow(id);
    if (row == null || row['legacy'] == true) return;
    final next = Entry.of(row);
    if (approvedStatuses.contains(a.status) && row['text'] != '') {
      next['validated'] = true;
      next['audioValidated'] = row['sha'] != null;
      if (row['sha'] != null) next['audioText'] = row['text'];
      next['status'] = 'Validée';
    } else if (disputedStatuses.contains(a.status)) {
      next['validated'] = false;
      next['audioValidated'] = false;
      next['status'] = statusLabels[a.status];
    } else {
      return;
    }
    if (jsonEncode(next) == jsonEncode(row)) return;
    db.sql.execute('UPDATE local_translations SET body=? WHERE id=?', [
      jsonEncode(next),
      id,
    ]);
    _dirty = true;
  }

  void _reputation(String id, Entry row, Assessment a) {
    final arbitrated = _arbitration(id) != null;
    final outcome = a.status == 'rejetee' ? 'invalid' : 'valid';
    final lang = '${row['lang']}', variant = variantOf(row);
    void bump(String who, double good, double total, [String v = '']) {
      db.sql.execute(
        'INSERT OR IGNORE INTO reputation(speaker,lang,variant) VALUES(?,?,?)',
        [who, lang, v],
      );
      db.sql.execute(
        'UPDATE reputation SET good=good+?,total=total+? WHERE speaker=? AND lang=? AND variant=?',
        [good, total, who, lang, v],
      );
    }

    bool once(String key) {
      if (db.sql.select('SELECT 1 FROM reputation_applied WHERE key=?', [
        key,
      ]).isNotEmpty) {
        return false;
      }
      db.sql.execute('INSERT INTO reputation_applied VALUES(?)', [key]);
      return true;
    }

    if (once('author:$id:$outcome')) {
      final who = '${row['speaker']}';
      outcome == 'valid' ? bump(who, 2, 2) : bump(who, 0, 1);
      if (variant.isNotEmpty) {
        outcome == 'valid'
            ? bump(who, 2, 2, variant)
            : bump(who, 0, 1, variant);
      }
    }
    for (final r in db.sql.select(
      'SELECT id,evaluator,verdict,mode FROM evaluations WHERE translation=? AND control=0',
      [id],
    )) {
      final v = Verdict.values.byName(r['verdict']);
      if (!{
        Verdict.correct,
        Verdict.variant,
        Verdict.contextual,
        Verdict.incorrect,
        Verdict.divergent,
      }.contains(v)) {
        continue;
      }
      if (!once('eval:${r['id']}:$outcome')) continue;
      final agrees = outcome == 'valid'
          ? v != Verdict.incorrect && v != Verdict.divergent
          : v == Verdict.incorrect || v == Verdict.divergent;
      // Voter comme la majorité vaut peu ; l'indépendance (aveugle) et
      // l'arbitrage valent davantage. Une variante n'est jamais pénalisée.
      final stake = arbitrated ? 1.0 : (r['mode'] == 'blind' ? 1.5 : .5);
      if (agrees) {
        bump(r['evaluator'], stake, stake);
      } else if (v != Verdict.variant) {
        bump(r['evaluator'], 0, arbitrated ? 1.0 : .5);
      }
    }
  }

  // ------------------------------------------------------------ retrait

  /// Retire toute trace évaluative d'un profil et retourne les contributions
  /// à recalculer. À appeler dans la transaction de retrait.
  Set<String> purge(String who, {bool log = true}) {
    final affected = <String>{
      for (final r in db.sql.select(
        'SELECT translation FROM evaluations WHERE evaluator=? UNION SELECT translation FROM arbitrations WHERE arbiter=? UNION SELECT translation FROM corrections WHERE author=?',
        [who, who, who],
      ))
        r['translation'] as String,
    };
    for (final t in [
      'voice_comparisons WHERE reviewer',
      'evaluations WHERE evaluator',
      'arbitrations WHERE arbiter',
      'corrections WHERE author',
      'reputation WHERE speaker',
      'validation_points WHERE speaker',
    ]) {
      db.sql.execute('DELETE FROM $t=?', [who]);
    }
    db.sql.execute(
      "DELETE FROM op_log WHERE acked=0 AND kind IN ('evaluation','arbitration') AND (json_extract(payload,'\$.evaluator')=? OR json_extract(payload,'\$.arbiter')=?)",
      [who, who],
    );
    if (log) _op('withdraw-evaluator', who, {'evaluator': who});
    return affected;
  }

  void afterWithdraw(Set<String> affected) {
    db.transaction(() {
      for (final id in affected) {
        if (contribution(id) != null) recompute(id);
      }
    });
    _flush();
  }

  // ------------------------------------------------------------- journal

  void onContribute(Entry row) {
    final id = '${row['id']}';
    db.sql.execute(
      'INSERT OR IGNORE INTO consensus_state VALUES(?,?,?,?,?,?)',
      [
        id,
        'en_attente',
        0.0,
        autoAcoustic(row),
        jsonEncode({'status': 'en_attente', 'reason': 'Aucune évaluation'}),
        now(),
      ],
    );
    db.sql.execute('INSERT INTO decision_log VALUES(?,?,?,?,?,?,?)', [
      uid(),
      id,
      now(),
      'nouvelle',
      'en_attente',
      config.version,
      'Contrôles techniques réussis',
    ]);
    _op('contribution', id, {...row, 'device': device});
  }

  /// Ajoute une opération idempotente à la file persistante.
  void _op(String kind, String entity, Map<String, dynamic> payload) {
    db.sql.execute(
      'INSERT INTO op_log(id,kind,entity,device,created,payload) VALUES(?,?,?,?,?,?)',
      [uid(), kind, entity, device, now(), jsonEncode(payload)],
    );
  }

  int get pendingOps =>
      db.sql.select('SELECT count(*) n FROM op_log WHERE acked=0').first['n']
          as int;

  void _flush() {
    if (_dirty) {
      _dirty = false;
      db.refresh();
    }
  }

  /// Utilisé par l'import de lots.
  void finishImport() => _flush();
  void markDirty() => _dirty = true;
}
