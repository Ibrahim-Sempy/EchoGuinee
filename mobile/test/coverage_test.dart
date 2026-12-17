import 'package:flutter_test/flutter_test.dart';
import 'package:echoguinee/data/coverage.dart';

void main() {
  test('Phrases : d’abord celles que je n’ai pas dites, puis les moins couvertes, ordre stable', () {
    final ids = [1, 2, 3, 4, 5];
    final voices = {1: 4, 2: 0, 3: 2, 4: 0, 5: 9};
    expect(prioritizeByVoices(ids, (x) => x, voices, {2}), [4, 3, 1, 5, 2]);
    expect(prioritizeByVoices(ids, (x) => x, const {}, const {}), ids); // sans données : ordre d'origine
  });

  test('Réponse du serveur lue sans erreur, même vide (hors connexion)', () {
    final (v, mine) = readCoverage({'voices': {'7': 3}, 'mine': [7]});
    expect(v, {7: 3});
    expect(mine, {7});
    final (v2, m2) = readCoverage(null);
    expect(v2, isEmpty);
    expect(m2, isEmpty);
  });
}
