import 'package:unorm_dart/unorm_dart.dart' as unicode;

typedef Entry = Map<String, dynamic>;
String nfc(String text) => unicode.nfc(text);
String keyOf(String text) => nfc(text).trim().replaceAll(RegExp(r'\s+'), ' ');
String frenchKey(String text) => keyOf(text).replaceAll("’", "'").toLowerCase();
const missingVoice = "Cette prononciation n'est pas encore disponible.";

class LanguageProfile {
  final Entry config;
  LanguageProfile(this.config);
  static const lists = [
    'alphabet',
    'specific',
    'vowels',
    'consonants',
    'digraphs',
    'variants',
  ];
  static const maps = ['normalization', 'orthography', 'exceptions', 'g2p'];
  static void check(Entry p) {
    void fail() => throw const FormatException(
      'Structure du profil linguistique invalide.',
    );
    for (final k in ['language', 'version']) {
      if (p[k] is! String || p[k].trim().isEmpty) fail();
    }
    for (final k in lists) {
      if (p[k] != null &&
          (p[k] is! List || p[k].any((x) => x is! String || x.isEmpty))) {
        fail();
      }
    }
    for (final k in maps) {
      if (p[k] != null &&
          (p[k] is! Map ||
              p[k].entries.any(
                (x) =>
                    x.key.trim().isEmpty ||
                    x.value is! String ||
                    x.value.trim().isEmpty,
              ))) {
        fail();
      }
    }
    if (p['verified'] != null && p['verified'] is! bool) fail();
    for (final k in ['wordSeparators', 'sentenceEnds']) {
      if (p[k] != null && p[k] is! String) fail();
    }
  }

  bool get verified => config['verified'] == true;
  Map<String, String> rules(String field) => verified
      ? {
          for (final e in (config[field] as Map? ?? {}).entries)
            nfc(e.key): nfc(e.value),
        }
      : {};
  List<String> get keyboard => {
    for (final field in ['specific', 'alphabet', 'digraphs'])
      ...List<String>.from(config[field] ?? []),
  }.toList();
  String _convert(
    String s,
    Map<String, String> mappings, {
    void Function(String)? unknown,
  }) {
    if (mappings.isEmpty && unknown == null) return s;
    final keys = mappings.keys.toList()
      ..sort((a, b) => b.length.compareTo(a.length));
    final out = StringBuffer();
    for (int i = 0; i < s.length;) {
      final match = keys.where((k) => s.startsWith(k, i)).firstOrNull;
      if (match != null) {
        out.write(mappings[match]);
        i += match.length;
        continue;
      }
      final char = String.fromCharCode(s.substring(i).runes.first);
      unknown?.call(char);
      out.write(char);
      i += char.length;
    }
    return out.toString();
  }

  String normalize(String text) =>
      keyOf(_convert(keyOf(text), rules('normalization')));
  String canonical(String text) {
    final value = normalize(text);
    final map = rules('orthography');
    return map[value] ??
        value.replaceAllMapped(
          RegExp(r'[\p{L}\p{M}\p{N}]+', unicode: true),
          (m) => map[m[0]] ?? m[0]!,
        );
  }

  List<String> words(String s) {
    final separators = verified ? config['wordSeparators'] ?? '' : '';
    for (final c in separators.runes) {
      s = s.replaceAll(String.fromCharCode(c), ' ');
    }
    return RegExp(
      r"[\p{L}\p{M}\p{N}]+(?:[’'\-][\p{L}\p{M}\p{N}]+)*",
      unicode: true,
    ).allMatches(s).map((m) => m[0]!).toList();
  }

  List<String> sentences(String s) {
    final ends = verified ? config['sentenceEnds'] ?? '.!?' : '.!?';
    final results = <String>[];
    var start = 0;
    for (int i = 0; i < s.length; i++) {
      if (ends.contains(s[i]) || i == s.length - 1) {
        final part = s.substring(start, i + 1).trim();
        if (part.isNotEmpty) results.add(part);
        start = i + 1;
      }
    }
    return results;
  }

  Entry analyze(String text) {
    final normalized = normalize(text);
    final tokens = words(normalized);
    final exceptions = rules('exceptions'), g2p = rules('g2p');
    final unknown = <String>{};
    final phones = [
      for (final token in tokens)
        exceptions[token] ?? _convert(token, g2p, unknown: unknown.add),
    ];
    final complete = verified && tokens.isNotEmpty && unknown.isEmpty;
    return {
      'normalized': normalized,
      'words': tokens,
      'sentences': sentences(normalized),
      'ipa': complete ? phones.join(' ') : null,
      'unknown': unknown.toList(),
      'ruleVersion': config['version'],
      'phoneticStatus': complete ? 'Règles vérifiées' : 'Incomplète',
    };
  }
}

class Dictionary {
  final List<Entry> corpus;
  final LanguageProfile profile;
  Dictionary(Iterable<Entry> entries, String language, this.profile)
    : corpus = entries
          .where(
            (r) =>
                r['lang'] == language &&
                r['validated'] == true &&
                !(r['legacy'] == true),
          )
          .toList();
  List<Entry> lookup(String query, {bool voice = false}) {
    final q = keyOf(query);
    if (q.isEmpty) return [];
    final canonical = profile.canonical(q);
    int score(Entry r) {
      final local = r['text'] as String;
      final exact = keyOf(local) == q;
      final variant = profile.canonical(local) == canonical;
      if (voice) {
        return r['audioValidated'] == true && (exact || variant)
            ? (exact ? 0 : 1)
            : 99;
      }
      if (exact || frenchKey(r['fr']) == frenchKey(q)) return 0;
      if (variant) return 1;
      if (r['ipa'] != null && r['ipa'] == q) return 2;
      if (r['transcript'] != null && keyOf(r['transcript']) == q) return 3;
      return 99;
    }

    final hits = corpus.where((r) => score(r) < 99).toList();
    hits.sort((a, b) => score(a).compareTo(score(b)));
    return hits;
  }

  List<({String segment, List<Entry> voices})> segments(
    String text, {
    bool french = false,
  }) {
    String normalize(String s) => french ? frenchKey(s) : profile.canonical(s);
    final tokens = french
        ? LanguageProfile({}).words(text)
        : profile.words(profile.normalize(text));
    final index = <String, List<Entry>>{};
    var longest = 1;
    for (final r in corpus) {
      if (r['audioValidated'] != true) continue;
      final key = normalize(r[french ? 'fr' : 'text']);
      (index[key] ??= []).add(r);
      final size = key.split(' ').length;
      if (size > longest) longest = size;
    }
    final parts = <({String segment, List<Entry> voices})>[];
    for (int i = 0; i < tokens.length;) {
      var end = i + longest < tokens.length ? i + longest : tokens.length;
      late String part;
      late List<Entry> hits;
      do {
        part = tokens.sublist(i, end).join(' ');
        hits = index[normalize(part)] ?? [];
        if (hits.isNotEmpty || end == i + 1) break;
        end--;
      } while (true);
      parts.add((segment: part, voices: hits));
      i = end;
    }
    return parts;
  }
}

/// Indices de recherche uniquement. Aucun rapprochement ne vaut traduction.
extension Suggestions on Dictionary {
  List<String> similar(String query) {
    final q = keyOf(query).runes.toList();
    if (q.length < 3 || q.length > 80) return [];
    Set<int> pairs(List<int> s) => {
      for (int i = 1; i < s.length; i++) (s[i - 1] << 21) + s[i],
    };
    final grams = pairs(q);
    final candidates = <String, int>{};
    for (final r in corpus) {
      final raw = r['text'] as String;
      if (candidates.containsKey(raw)) continue;
      final target = keyOf(raw).runes.toList();
      if ((target.length - q.length).abs() > 2 ||
          pairs(target).intersection(grams).isEmpty) {
        continue;
      }
      var prev = List.generate(q.length + 1, (i) => i);
      for (final code in target) {
        final next = [prev.first + 1];
        for (int j = 0; j < q.length; j++) {
          final edit = prev[j] + (q[j] == code ? 0 : 1);
          final insert = next.last + 1, delete = prev[j + 1] + 1;
          final other = insert < delete ? insert : delete;
          next.add(edit < other ? edit : other);
        }
        prev = next;
      }
      if (prev.last > 0 && prev.last <= (q.length < 7 ? 1 : 2)) {
        candidates[raw] = prev.last;
      }
    }
    final ordered = candidates.keys.toList()
      ..sort((a, b) => candidates[a]!.compareTo(candidates[b]!));
    return ordered.take(4).toList();
  }
}

// Find a complete path for a single speaker, including shorter alternatives
// when a longer expression would leave an uncovered suffix.
extension Composition on Dictionary {
  List<Entry> compose(String input, {required bool french}) => planPhrase(
    input,
    profile,
    corpus.where((r) => r['audioValidated'] == true),
    french: french,
  );
}

List<Entry> planPhrase(
  String input,
  LanguageProfile profile,
  Iterable<Entry> recordings, {
  required bool french,
  bool mix = false,
  bool requireAudio = true,
}) {
  final tokens = french
      ? LanguageProfile({}).words(input)
      : profile.words(profile.normalize(input));
  if (tokens.isEmpty) return [];
  String key(String s) {
    final normalized = french ? frenchKey(s) : profile.canonical(s);
    return (french ? LanguageProfile({}) : profile).words(normalized).join(' ');
  }

  final bySpeaker = <String, Map<String, Entry>>{};
  for (final row in recordings) {
    if (row['speaker'] == null ||
        (requireAudio && row['audioText'] != row['text']) ||
        row['text'] == '') {
      continue;
    }
    (bySpeaker[mix ? 'all' : row['speaker']] ??= {})[key(
          row[french ? 'fr' : 'text'],
        )] =
        row;
  }
  List<Entry>? best;
  for (final index in bySpeaker.values) {
    final paths = <int, List<Entry>>{tokens.length: []};
    final lengths = index.keys.map((s) => s.split(' ').length).toSet();
    for (int i = tokens.length - 1; i >= 0; i--) {
      for (final size in lengths) {
        final suffix = paths[i + size];
        if (suffix == null) continue;
        final hit = index[key(tokens.sublist(i, i + size).join(' '))];
        if (hit != null &&
            (paths[i] == null || paths[i]!.length > suffix.length + 1)) {
          paths[i] = [hit, ...suffix];
        }
      }
    }
    final path = paths[0];
    if (path != null && (best == null || best.length > path.length)) {
      best = path;
    }
  }
  return best ?? [];
}
