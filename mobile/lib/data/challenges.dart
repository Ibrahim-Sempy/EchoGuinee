import 'dart:convert';
import 'dart:math';
import 'db.dart';

/// Progression locale, distincte des XP attribués par le serveur.
int dailyChallenges(
  Iterable<OutboxItem> items,
  DateTime day,
  String consentId,
  String language,
) {
  final ids = <Object>{};
  for (final item in items) {
    if (!const {'pending', 'sending', 'sent'}.contains(item.status)) continue;
    final date = item.createdAt.toLocal();
    if (date.year != day.year ||
        date.month != day.month ||
        date.day != day.day) {
      continue;
    }
    final meta = jsonDecode(item.metaJson);
    if (meta['language'] == language &&
        meta['consent_id'] == consentId &&
        meta['prompt_id'] != null) {
      ids.add(meta['prompt_id']);
    }
  }
  return ids.length;
}

/// Moteur du jeu de paires. L'appelant décide de la durée de révélation.
class Pairs<T extends Object> {
  Pairs(Iterable<T> pictures, {this.duo = false, Random? random})
    : _pictures = pictures.toSet().toList(),
      _random = random ?? Random() {
    deal(3);
  }
  final bool duo;
  final List<T> _pictures;
  final Random _random;
  late List<T> cards;
  final _found = <T>{};
  final _scores = [0, 0];
  final _best = <int, int>{};
  int? first, second;
  int moves = 0, player = 0;
  List<int> get scores => List.unmodifiable(_scores);
  bool get won => _found.length * 2 == cards.length;
  int? get record => _best[cards.length ~/ 2];
  int get stars => !won || duo
      ? 0
      : moves == _found.length
      ? 3
      : moves <= cards.length
      ? 2
      : 1;
  void deal(int count) {
    if (!const {3, 4, 6}.contains(count) || count > _pictures.length) {
      throw ArgumentError.value(count);
    }
    final subset = (_pictures..shuffle(_random)).take(count);
    cards = List.unmodifiable([...subset, ...subset]..shuffle(_random));
    first = second = null;
    moves = player = 0;
    _found.clear();
    _scores.fillRange(0, 2, 0);
  }

  bool visible(int index) =>
      first == index || second == index || _found.contains(cards[index]);
  void flip(int index) {
    if (second != null || visible(index)) return;
    if (first == null) {
      first = index;
      return;
    }
    moves++;
    if (cards[first!] != cards[index]) {
      second = index;
      return;
    }
    _found.add(cards[index]);
    first = null;
    _scores[player]++;
    if (won && !duo) _best[_found.length] = min(moves, record ?? moves);
  }

  void hideMismatch() {
    if (second == null) return;
    first = second = null;
    if (duo) player = 1 - player;
  }
}
