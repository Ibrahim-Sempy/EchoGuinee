import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:echo_guinee/export_checks.dart';
import 'package:echo_guinee/human_audio.dart';
import 'package:echo_guinee/importer.dart';
import 'package:echo_guinee/local.dart';
import 'package:echo_guinee/mission.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List wavOf(int Function(int i) sample, {int samples = 32000}) {
  final pcm = ByteData(samples * 2);
  for (var i = 0; i < samples; i++) {
    pcm.setInt16(i * 2, sample(i), Endian.little);
  }
  return HumanAudio.wrapPcm(pcm.buffer.asUint8List());
}

int tone(int i) =>
    (8000 * (i % 80 < 40 ? 1 : -1) * (1 + (i ~/ 800) % 3) / 3).round();

void main() {
  test('silence, saturation, doublons exacts et quasi-doublons', () {
    final good = wavOf(tone);
    final quiet = wavOf((i) => i < 3000 ? tone(i) : 0, samples: 64000);
    final clipped = wavOf((i) => i < 16000 && i % 100 < 3 ? 32767 : tone(i));
    final near = wavOf((i) => (tone(i) * 1.01).round());
    final other = wavOf((i) => i < 16000 ? tone(i) : (tone(i) ~/ 8));
    final out = auditTakes({
      'a': good,
      'b': Uint8List.fromList(good),
      'c': quiet,
      'd': clipped,
      'e': near,
      'f': other,
    });
    final why = {for (final e in out) e.id: e.reason};
    expect(why['b'], contains('doublon exact'));
    expect(why['c'], contains('silence'));
    expect(why['d'], contains('saturation'));
    expect(why['e'], contains('quasi-doublon'));
    expect(why.containsKey('a'), isFalse);
    expect(why.containsKey('f'), isFalse);
  });

  test('découpes par locuteur sans fuite et déterministes', () {
    final people = [for (var i = 0; i < 60; i++) 'loc$i'];
    final a = assignSplits(people);
    expect(assignSplits(people.reversed), a);
    expect(a.values.toSet(), {'train', 'validation', 'test'});
    expect(a.values.where((v) => v == 'train').length, greaterThan(35));
    final few = assignSplits(['x', 'y', 'z', 'w']);
    expect(few.values.where((v) => v == 'test').length, 1);
    expect(few.values.where((v) => v == 'validation').length, 1);
    expect(assignSplits(['x', 'y']).values.toSet(), {'train'});
    expect(textType('Marché'), 'mot');
    expect(textType('Je vais au marché'), 'phrase');
    expect(speakerHash('alice'), isNot(contains('alice')));
  });

  group('ZIP', () {
    late Local db;
    late Uint8List bytes;
    void login(String s) {
      db.data = {'speaker': s, 'consent': now(), 'lang': 'Pular'};
      db.save();
    }

    setUp(() {
      db = Local(Directory.systemTemp.createTempSync())..load();
      login('alice');
      db.importBatch(
        ResourceBatch('mots.txt', utf8.encode('Marché')),
        'mots.txt',
      );
      bytes = wavOf(tone);
    });
    tearDown(() {
      db.sql.close();
      db.dir.deleteSync(recursive: true);
    });

    test('fiche, découpes, rapport; retrait exclut le locuteur', () async {
      final m = Mission(db, db.refs.single, initial: 'texte');
      m.move(Stage.prepare);
      m.move(Stage.recording);
      m.captured(bytes);
      m.state['heard'] = true;
      m.move(Stage.quality);
      m.move(Stage.links);
      m.check('meaning', true);
      m.check('voiceChecked', true);
      m.move(Stage.confirm);
      await m.commit();
      m.dispose();
      await Future<void>.delayed(Duration.zero);
      login('bob');
      db.review(
        db.rows.single,
        'texte',
        approve: true,
        phonetics: false,
        start: .2,
        end: 1.8,
      );
      final zip = ZipDecoder().decodeBytes(db.export(db.rows));
      String read(String n) =>
          utf8.decode(zip.findFile('echo_guinee_corpus/$n')!.content);
      expect(read('donnees.csv').split('\r\n').first.split(',').length, 10);
      expect(read('datasheet.md'), contains('copies déjà exportées'));
      expect(read('datasheet.md'), isNot(contains('alice')));
      final stats = jsonDecode(read('stats.json'));
      expect(stats['prises'], 1);
      expect(stats['par_mot_reference'].single['voix_distinctes'], 1);
      final line = jsonDecode(read('traductions.jsonl'));
      expect(line['type'], 'mot');
      expect(line['split'], 'train');
      expect(read('splits/train.csv').trim().split('\r\n').length, 2);
      expect(read('splits/test.csv').trim().split('\r\n').length, 1);
      expect(read('rapport_exclusions.csv').trim(), 'id_son,raison');
      // retrait de alice : plus aucune prise exportable.
      login('alice');
      db.withdraw();
      expect(() => db.export(db.rows), throwsFormatException);
    });
  });
}
