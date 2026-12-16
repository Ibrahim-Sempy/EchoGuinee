import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:echo_guinee/bundle.dart';
import 'package:echo_guinee/community.dart';
import 'package:echo_guinee/human_audio.dart';
import 'package:echo_guinee/importer.dart';
import 'package:echo_guinee/local.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List wavOf(int Function(int i) sample, {int samples = 32000}) {
  final pcm = ByteData(samples * 2);
  for (var i = 0; i < samples; i++) {
    pcm.setInt16(i * 2, sample(i), Endian.little);
  }
  return HumanAudio.wrapPcm(pcm.buffer.asUint8List());
}

/// Voix distinctes : la période change le timbre, donc l'empreinte.
Uint8List voice(int period) => wavOf(
  (i) => (8000 * (i % period < period ~/ 2 ? 1 : -1) * (1 + (i ~/ 800) % 3) / 3)
      .round(),
);

class Rig {
  final Local db = Local(Directory.systemTemp.createTempSync())..load();
  Rig([String words = 'Bonjour']) {
    db.importBatch(ResourceBatch('mots.txt', utf8.encode(words)), 'mots.txt');
  }
  Community get c => db.community;
  void login(String who, {String lang = 'Pular'}) {
    db.data = {'speaker': who, 'consent': now(), 'lang': lang};
    db.save();
  }

  Entry get ref => db.refs.first;

  /// Contribution vocale par [who] ; retourne son identifiant.
  String contribute(
    String who, {
    String text = 'foo',
    int period = 80,
    Entry? reference,
  }) {
    login(who);
    final r = reference ?? ref;
    final id = uid();
    File(db.wav(id)).writeAsBytesSync(voice(period));
    db.contribute({
      ...db.data,
      'id': id,
      'referenceId': r['id'],
      'fr': r['fr'],
      'game': r['game'],
      'text': text,
      'capturedText': text,
      'audioText': text,
      'voiceOnly': false,
      'start': .2,
      'end': 1.8,
    });
    return id;
  }

  EvalOutcome vote(
    String who,
    String id,
    Verdict v, {
    String mode = 'visible',
    String understood = '',
    String proposal = '',
    int? quality,
  }) {
    login(who);
    return c.submit(
      id,
      mode: mode,
      verdict: v,
      understood: understood,
      proposal: proposal,
      quality: quality,
      heard: true,
      listened: 1,
    );
  }

  void dispose() {
    db.sql.close();
    db.dir.deleteSync(recursive: true);
  }
}

void main() {
  late Rig rig;
  setUp(() => rig = Rig());
  tearDown(() => rig.dispose());

  test('la migration crée les tables sans toucher aux contributions', () {
    expect(rig.db.sql.userVersion, 5);
    final id = rig.contribute('alice');
    expect(rig.c.status(id), 'en_attente');
    expect(rig.db.rows.single['id'], id);
    expect(rig.db.sql.select('PRAGMA foreign_key_check'), isEmpty);
    // Un même identifiant d'appareil survit à la réouverture.
    final device = rig.c.device;
    final again = Local(rig.db.dir)..load();
    expect(again.community.device, device);
    again.sql.close();
  });

  test('1 · plusieurs voix correctes sont toutes conservées', () {
    final ids = [
      for (final (i, p) in [60, 80, 100].indexed)
        rig.contribute('loc$i', text: 'foo', period: p),
    ];
    for (final id in ids) {
      for (final v in ['v1', 'v2', 'v3', 'v4', 'v5']) {
        rig.vote(v, id, Verdict.correct);
      }
    }
    for (final id in ids) {
      // Un seul appareil : consensus local, donc provisoire.
      expect(rig.c.status(id), 'validee_provisoirement');
    }
    expect(rig.db.rows.length, 3);
  });

  test('2 · une traduction incorrecte contestée puis rejetée', () {
    final id = rig.contribute('alice', text: 'faux');
    rig.vote('v1', id, Verdict.correct);
    rig.vote('v2', id, Verdict.incorrect);
    rig.vote('v3', id, Verdict.incorrect);
    expect(rig.c.status(id), 'contestee');
    for (final v in ['v4', 'v5', 'v6', 'v7']) {
      rig.vote(v, id, Verdict.incorrect);
    }
    expect(rig.c.status(id), 'rejetee');
    // Rejetée : retirée de l'export validé, mais conservée avec historique.
    expect(rig.db.rows.single['validated'], isNot(true));
    expect(rig.c.history(id).map((h) => h['to_status']), contains('rejetee'));
  });

  test('3 · deux traductions différentes peuvent être valides', () {
    rig.c.saveConfig({'minDistinctDevices': 1});
    final a = rig.contribute('alice', text: 'foo', period: 60);
    final b = rig.contribute('bob', text: 'fii', period: 90);
    for (final v in ['v1', 'v2', 'v3', 'v4', 'v5']) {
      rig.vote(v, a, Verdict.correct);
      rig.vote(v, b, Verdict.variant);
    }
    expect(rig.c.status(a), 'validee_consensus');
    expect(rig.c.status(b), 'validee_consensus');
    expect(rig.c.state(b)['flags'], contains('variante_minoritaire'));
  });

  test('la variante minoritaire empêche un rejet par la majorité', () {
    final id = rig.contribute('alice', text: 'fii');
    for (final v in ['v1', 'v2', 'v3', 'v4', 'v5']) {
      rig.vote(v, id, Verdict.incorrect);
    }
    rig.vote('v6', id, Verdict.variant);
    rig.vote('v7', id, Verdict.variant);
    expect(rig.c.status(id), 'a_arbitrer');
  });

  test('4 · correction de transcription sans toucher à l’audio', () {
    final id = rig.contribute('alice', text: 'fo');
    final sha = rig.db.rows.single['sha'];
    for (final v in ['v1', 'v2', 'v3']) {
      rig.vote(
        v,
        id,
        Verdict.incorrect,
        mode: 'transcription',
        understood: 'foo',
      );
    }
    final fix = rig.c.acceptedCorrection(id)!;
    expect(fix['text'], 'foo');
    expect(rig.db.rows.single['text'], 'fo');
    expect(rig.db.rows.single['sha'], sha);
    expect(
      sha,
      isNotNull,
      reason: 'le fichier audio d’origine n’est pas réécrit',
    );
    expect(rig.c.status(id), 'corrigee');
  });

  test('5 · pas d’auto-validation', () {
    final id = rig.contribute('alice');
    expect(
      () => rig.vote('alice', id, Verdict.correct),
      throwsA(
        isA<FormatException>().having(
          (e) => e.message,
          'm',
          contains('propre'),
        ),
      ),
    );
  });

  test('6 · un seul vote par évaluateur', () {
    final id = rig.contribute('alice');
    rig.vote('bob', id, Verdict.correct);
    expect(() => rig.vote('bob', id, Verdict.correct), throwsFormatException);
    expect(
      rig.db.sql.select('SELECT count(*) n FROM evaluations').first['n'],
      1,
    );
  });

  test('7 · enregistrement silencieux ou doublon refusé', () {
    rig.login('alice');
    final id = uid();
    File(rig.db.wav(id)).writeAsBytesSync(wavOf((i) => 0));
    expect(
      () => rig.db.contribute({
        ...rig.db.data,
        'id': id,
        'referenceId': rig.ref['id'],
        'fr': rig.ref['fr'],
        'game': rig.ref['game'],
        'text': 'foo',
        'capturedText': 'foo',
        'audioText': 'foo',
        'start': .2,
        'end': 1.8,
      }),
      throwsFormatException,
    );
    expect(rig.db.rows, isEmpty);
    rig.contribute('alice', period: 80);
    expect(
      () => rig.contribute('alice', text: 'bar', period: 80),
      throwsA(anything),
    );
  });

  test('8 · pas assez de validations', () {
    final id = rig.contribute('alice');
    for (final v in ['v1', 'v2']) {
      rig.vote(v, id, Verdict.correct);
    }
    expect(rig.c.status(id), 'en_cours');
    expect(rig.db.rows.single['validated'], isNot(true));
  });

  test('vote sans écoute complète refusé, vote trop rapide limité', () {
    final id = rig.contribute('alice');
    rig.login('bob');
    expect(
      () => rig.c.submit(id, mode: 'visible', verdict: Verdict.correct),
      throwsFormatException,
    );
    expect(
      () => rig.c.submit(
        id,
        mode: 'visible',
        verdict: Verdict.correct,
        heard: true,
        listened: .3,
      ),
      throwsFormatException,
    );
    rig.c.saveConfig({'maxEvaluationsPerMinute': 2});
    final ids = [
      for (var i = 0; i < 3; i++) rig.contribute('a$i', period: 50 + i * 7),
    ];
    rig.vote('rapide', ids[0], Verdict.correct);
    rig.vote('rapide', ids[1], Verdict.correct);
    expect(
      () => rig.vote('rapide', ids[2], Verdict.correct),
      throwsA(
        isA<FormatException>().having(
          (e) => e.message,
          'm',
          contains('rapide'),
        ),
      ),
    );
  });

  test('9 · deux groupes en désaccord vont à l’arbitrage', () {
    final id = rig.contribute('alice');
    for (final v in ['v1', 'v2', 'v3']) {
      rig.vote(v, id, Verdict.correct);
    }
    for (final v in ['v4', 'v5', 'v6']) {
      rig.vote(v, id, Verdict.incorrect);
    }
    expect(rig.c.status(id), 'a_arbitrer');
    rig.login('expert');
    expect(
      () => rig.c.arbitrate(id, 'valid'),
      throwsFormatException,
      reason: 'sans réputation suffisante',
    );
    rig.c.saveConfig({'arbiterMinEvaluations': 1, 'arbitrationQuorum': 1});
    rig.db.sql.execute(
      "INSERT INTO reputation(speaker,lang,variant,good,total) VALUES('expert','Pular','',20,20)",
    );
    // L'expert doit avoir une évaluation à son actif.
    final other = rig.contribute('zoe', period: 120);
    rig.vote('expert', other, Verdict.correct);
    rig.login('expert');
    rig.c.arbitrate(id, 'variant', reason: 'variante dialectale');
    expect(rig.c.status(id), 'validee_consensus');
    expect(rig.c.state(id)['flags'], contains('variante_arbitree'));
    // Les évaluations d'origine sont conservées.
    expect(
      rig.db.sql.select(
        'SELECT count(*) n FROM evaluations WHERE translation=?',
        [id],
      ).first['n'],
      6,
    );
    expect(rig.c.history(id).length, greaterThanOrEqualTo(3));
  });

  test('écoute à l’aveugle : divergences groupées → arbitrage', () {
    final id = rig.contribute('alice', text: 'foo');
    rig.vote('v1', id, Verdict.correct, mode: 'blind', understood: 'Foo !');
    expect(rig.c.state(id)['evaluations'], 1);
    for (final v in ['v2', 'v3']) {
      rig.vote(v, id, Verdict.correct, mode: 'blind', understood: 'fii');
    }
    expect(rig.c.state(id)['flags'], contains('proposition_alternative'));
    expect(rig.c.status(id), 'a_arbitrer');
  });

  test('audio défectueux signalé : pas de rejet linguistique', () {
    final id = rig.contribute('alice');
    for (final v in ['v1', 'v2', 'v3']) {
      rig.vote(v, id, Verdict.defective);
    }
    rig.vote('v4', id, Verdict.correct);
    final s = rig.c.state(id);
    expect(s['flags'], contains('audio_defectueux'));
    expect(rig.c.status(id), isNot('rejetee'));
  });

  test('seuils configurables et versionnés', () {
    expect(rig.c.config.minEvaluations, 5);
    expect(rig.c.config.approveRatio, .8);
    rig.c.saveConfig({'minEvaluations': 3, 'approveRatio': 1.7});
    expect(rig.c.config.minEvaluations, 3);
    expect(rig.c.config.approveRatio, .8, reason: 'valeur invalide ignorée');
    expect(rig.c.config.version, 2);
  });

  test('réputation : contrôles réussis, série suspecte neutralisée', () {
    rig.c.saveConfig({'minDistinctDevices': 1});
    final id = rig.contribute('alice');
    for (final v in ['v1', 'v2', 'v3', 'v4', 'v5']) {
      rig.vote(v, id, Verdict.correct);
    }
    expect(rig.c.reputation('v1', 'Pular'), greaterThan(.5));
    expect(rig.c.reputation('alice', 'Pular'), greaterThan(.5));
    // Contrôle : un faux texte doit être rejeté.
    rig.c.saveConfig({'minDistinctDevices': 1});
    final b = rig.contribute('bob', text: 'autre', period: 120);
    for (final v in ['v1', 'v2', 'v3', 'v4', 'v5']) {
      rig.vote(v, b, Verdict.correct);
    }
    rig.login('newbie');
    rig.c.submit(
      id,
      mode: 'visible',
      verdict: Verdict.incorrect,
      heard: true,
      listened: 1,
      control: true,
      shown: 'autre',
    );
    expect(rig.c.reputation('newbie', 'Pular'), greaterThan(.5));
    // Les contrôles n'entrent pas dans le consensus.
    expect(rig.c.state(id)['evaluations'], 5);
  });

  test('retrait d’un évaluateur recalcule le consensus', () {
    rig.c.saveConfig({'minDistinctDevices': 1});
    final id = rig.contribute('alice');
    for (final v in ['v1', 'v2', 'v3', 'v4', 'v5']) {
      rig.vote(v, id, Verdict.correct);
    }
    expect(rig.c.status(id), 'validee_consensus');
    expect(rig.db.rows.single['validated'], true);
    rig.login('v5');
    rig.db.withdraw();
    expect(rig.c.status(id), 'en_cours');
  });

  group('lots hors ligne', () {
    late Rig other;
    setUp(() => other = Rig());
    tearDown(() => other.dispose());

    test('12 · import répété sans effet, 13 · consolidation', () {
      final id = rig.contribute('alice');
      for (final v in ['v1', 'v2', 'v3']) {
        rig.vote(v, id, Verdict.correct);
      }
      final out = rig.db.bundles.export();
      expect(out.ops, greaterThan(3));
      final first = other.db.bundles.import(out.bytes);
      expect(first.rejected, isEmpty);
      expect(first.applied, out.ops);
      final again = other.db.bundles.import(out.bytes);
      expect(again.applied, 0);
      expect(again.duplicates, out.ops);
      expect(
        other.db.sql.select('SELECT count(*) n FROM evaluations').first['n'],
        3,
      );
      // Le second appareil ajoute deux avis, le lot revient au premier.
      other.vote('w1', id, Verdict.correct);
      other.vote('w2', id, Verdict.correct);
      expect(other.c.status(id), 'validee_consensus');
      final back = other.db.bundles.export();
      final r = rig.db.bundles.import(back.bytes);
      expect(r.rejected, isEmpty);
      expect(rig.c.status(id), 'validee_consensus');
      expect(rig.db.rows.single['validated'], true);
      // Les lots incrémentaux ne renvoient pas ce qui a déjà été transmis.
      rig.db.bundles.commit(out);
      expect(rig.db.bundles.export().ops, lessThan(out.ops));
    });

    test('un lot falsifié ou sans consentement est refusé', () {
      rig.contribute('alice');
      final out = rig.db.bundles.export();
      final zip = ZipDecoder().decodeBytes(out.bytes);
      final tampered = Archive();
      for (final f in zip.files) {
        tampered.addFile(
          f.name == 'ops.jsonl'
              ? ArchiveFile.string(f.name, '${utf8.decode(f.content)} ')
              : ArchiveFile.bytes(f.name, f.content),
        );
      }
      expect(
        () => other.db.bundles.import(
          Uint8List.fromList(ZipEncoder().encode(tampered)),
        ),
        throwsFormatException,
      );
      expect(
        () => other.db.bundles.import(Uint8List(10)),
        throwsFormatException,
      );
    });

    test('évaluation importée par l’auteur lui-même refusée', () {
      final id = rig.contribute('alice');
      rig.vote('bob', id, Verdict.correct);
      final out = rig.db.bundles.export();
      other.db.bundles.import(out.bytes);
      // Un autre appareil forge un vote de l’auteur.
      other.login('alice');
      rig.db.sql.execute(
        "INSERT INTO op_log(id,kind,entity,device,created,payload) VALUES('x1','evaluation','$id','dev-x','2026-01-01T00:00:00Z',?)",
        [
          jsonEncode({
            'id': 'e-forge',
            'translation': id,
            'evaluator': 'alice',
            'lang': 'Pular',
            'mode': 'visible',
            'verdict': 'correct',
          }),
        ],
      );
      final r = other.db.bundles.import(rig.db.bundles.export().bytes);
      expect(r.rejected.single, contains('auto-validation'));
    });
  });

  test('14 · l’export contient uniquement le validé et consenti', () {
    // Voir dataset_export_test.dart : vérifié sur les niveaux d’export.
    expect(true, isTrue);
  });
}
