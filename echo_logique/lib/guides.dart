import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'local.dart';
import 'human_audio.dart';

enum Cue {
  language(
    'Nom de la langue',
    'Dites le nom de votre langue puis invitez à la choisir.',
  ),
  consent(
    'Avant de jouer',
    'Réservé aux adultes. Les voix et textes servent à la recherche sous un pseudonyme. Ils restent ici sauf partage autorisé. Dans Moi, on peut effacer les données locales. Cochez et acceptez si vous êtes d’accord, sinon refusez.',
  ),
  speak(
    'Parler',
    'Dites le mot dans votre langue. Touchez le micro, parlez deux à vingt secondes, puis touchez le carré.',
  ),
  photo(
    'Décrire une image',
    'Regardez la photo. Touchez le micro, décrivez la photo dans votre langue puis touchez le carré.',
  ),
  write(
    'Écrire',
    'Écrivez la traduction. Touchez le micro pour la prononcer ou la flèche pour continuer.',
  ),
  read(
    'Lire la traduction',
    'Touchez le micro et prononcez exactement le texte. Le crayon permet de corriger.',
  ),
  listen(
    'Réécouter',
    'Touchez le triangle et écoutez votre voix jusqu’à la fin. La flèche ronde permet de refaire la prise.',
  ),
  review(
    'Vérifier',
    'Vérifiez le sens, la photo ou le texte affiché et la clarté du son si vous avez parlé. Si tout correspond, la coche enregistre votre réponse sur ce téléphone.',
  ),
  compose(
    'Composer',
    'Choisissez un mot pour le traduire et ajouter votre voix. Touchez les mots enregistrés dans l’ordre puis le triangle pour écouter la phrase.',
  ),
  success(
    'Féliciter',
    'Bravo ! La réponse est enregistrée. Touchez la flèche pour continuer.',
  );

  const Cue(this.title, this.script);
  final String title, script;
}

extension Guides on Local {
  List<Entry> guideList(String lang) => sql
      .select(
        'SELECT id,lang,cue,author,reviewer,sha FROM voice_guides WHERE lang=? ORDER BY rowid DESC',
        [lang],
      )
      .map((r) => Entry.of(r))
      .toList();
  Entry? activeGuide(String lang, Cue cue) => sql.select(
    'SELECT id,sha FROM voice_guides WHERE lang=? AND cue=? AND reviewer IS NOT NULL ORDER BY rowid DESC LIMIT 1',
    [lang, cue.name],
  ).firstOrNull;
  String saveGuide(Cue cue, Uint8List bytes, {required bool agreed}) {
    if (!agreed || data['consent'] == null) {
      throw const FormatException('Accord requis.');
    }
    Signal.read(bytes);
    final id = uid();
    sql.execute(
      'INSERT INTO voice_guides(id,lang,cue,author,agreed,sha,bytes) VALUES(?,?,?,?,?,?,?)',
      [
        id,
        data['lang'],
        cue.name,
        data['speaker'],
        now(),
        sha256.convert(bytes).toString(),
        bytes,
      ],
    );
    return id;
  }

  Uint8List guideBytes(String id) {
    final row = sql.select('SELECT bytes,sha FROM voice_guides WHERE id=?', [
      id,
    ]).single;
    final bytes = row['bytes'] as Uint8List;
    if (sha256.convert(bytes).toString() != row['sha']) {
      throw const FormatException('Prise modifiée.');
    }
    return bytes;
  }

  void approveGuide(String id, String heardHash) {
    if (data['consent'] == null) throw const FormatException('Profil requis.');
    final bytes = guideBytes(id);
    if (sha256.convert(bytes).toString() != heardHash) {
      throw const FormatException('Réécoutez la prise.');
    }
    sql.execute(
      'UPDATE voice_guides SET reviewer=?, reviewed=? WHERE id=? AND author<>? AND lang=? AND reviewer IS NULL',
      [data['speaker'], now(), id, data['speaker'], data['lang']],
    );
    if (sql.updatedRows != 1) {
      throw const FormatException(
        'Un autre profil doit vérifier cette consigne.',
      );
    }
  }

  void deleteGuide(String id) => sql.execute(
    'DELETE FROM voice_guides WHERE id=? AND author=?',
    [id, data['speaker']],
  );
}

Future<bool> listenBytes(Uint8List bytes) async {
  final player = HumanAudio.shared;
  final token = player.generation;
  final dir = await Directory.systemTemp.createTemp('echo-guide-');
  try {
    final file = await File('${dir.path}/guide.wav').writeAsBytes(bytes);
    if (player.generation != token) return false;
    return await player.play(file, sha256.convert(bytes).toString());
  } finally {
    await dir.delete(recursive: true);
  }
}
