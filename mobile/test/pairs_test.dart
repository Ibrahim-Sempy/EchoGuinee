import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:echoguinee/data/challenges.dart';

void main() {
  test('Jeu des paires en solo : partie parfaite = 3 étoiles, record gardé après « Rejouer »', () {
    final g = Pairs<int>(List.generate(16, (i) => i), random: Random(1));
    g.deal(4);
    expect(g.cards.length, 8);
    // Joue parfaitement : retourne chaque carte puis sa jumelle
    for (final v in g.cards.toSet()) {
      final a = g.cards.indexOf(v), b = g.cards.lastIndexOf(v);
      g.flip(a);
      g.flip(b);
    }
    expect(g.won, isTrue);
    expect(g.stars, 3);
    expect(g.record, 4);
    g.deal(4);
    expect(g.won, isFalse);
    expect(g.record, 4); // même partie : record conservé
  });

  test('Erreur : la carte se recache, et à deux le tour passe', () {
    final g = Pairs<int>([1, 2, 3], duo: true, random: Random(2));
    final a = 0, b = g.cards.indexWhere((c) => c != g.cards[0]);
    g.flip(a);
    g.flip(b);
    expect(g.second, b);
    g.hideMismatch();
    expect(g.visible(a), isFalse);
    expect(g.player, 1);
  });
}
