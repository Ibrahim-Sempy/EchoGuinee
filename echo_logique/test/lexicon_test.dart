import 'package:echo_guinee/lexicon.dart';
import 'package:echo_guinee/linguistics.dart';
import 'package:flutter_test/flutter_test.dart';

Entry row(String fr, String text, {bool validated = true}) => {
  'lang': 'Pular',
  'fr': fr,
  'text': text,
  'validated': validated,
};

void main() {
  final lex = Lexicon(
    [
      row('je', 'mi'),
      row('mange', 'nyaamii'),
      row('le riz', 'maaro'),
      row('eau', 'ndiyam'),
      row('eau', 'ndiyam'),
      row('boire', 'yarugo'),
      row('manger', 'nyaamugo'),
      row('brouillon', 'xxx', validated: false),
    ],
    'Pular',
    LanguageProfile({}),
  );

  test('français vers local, avec expression de deux mots', () {
    final t = lex.toLocal('Je mange le riz');
    expect(t.complete, true);
    expect(t.text, 'mi nyaamii maaro');
  });

  test('local vers français', () {
    expect(lex.toFrench('mi nyaamii maaro').text, 'je mange le riz');
  });

  test('mot inconnu : rien n’est inventé', () {
    final t = lex.toLocal('je mange du pain');
    expect(t.complete, false);
    expect(t.text, isNull);
    expect(t.missing, ['du', 'pain']);
    expect(t.preview, 'mi nyaamii … …');
  });

  test('non validé exclu', () {
    expect(lex.toLocal('brouillon').complete, false);
  });

  test('aller-retour fidèle', () {
    final r = lex.roundTrip('je mange le riz');
    expect(r.faithful, true);
    expect(r.back.text, 'je mange le riz');
    expect(lex.roundTrip('je bois').faithful, false);
  });

  test('plusieurs sens : variante la plus fréquente, autres signalées', () {
    final l = Lexicon(
      [row('eau', 'ndiyam'), row('pluie', 'ndiyam'), row('eau', 'ndiyam')],
      'Pular',
      LanguageProfile({}),
    );
    final p = l.toFrench('ndiyam').pieces.single;
    expect(p.target, 'eau');
    expect(p.ambiguous, true);
  });
}
