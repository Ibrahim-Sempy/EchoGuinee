import 'package:flutter_test/flutter_test.dart';
import 'package:echoguinee/data/lexicon.dart';

void main() {
  final entries = [
    {'local': 'Malo', 'fr': 'le riz'},
    {'local': 'Ndiyam', 'fr': 'l’eau'},
    {'local': 'Malo kure', 'fr': 'riz cuit'},
  ];

  test('Recherche en français ou en langue locale, exact d’abord', () {
    expect(searchLexicon(entries, 'malo').map((e) => e['fr']), ['le riz', 'riz cuit']);
    expect(searchLexicon(entries, "L'EAU").single['local'], 'Ndiyam'); // apostrophe et majuscules
    expect(searchLexicon(entries, 'riz').first['fr'], 'riz cuit'); // début de texte avant « contient »
  });

  test('Mot absent : aucun résultat inventé', () {
    expect(searchLexicon(entries, 'mangue'), isEmpty);
  });
}
