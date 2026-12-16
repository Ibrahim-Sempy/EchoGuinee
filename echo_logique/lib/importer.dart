import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:csv/csv.dart';
import 'package:xml/xml.dart';

import 'linguistics.dart';
import 'acoustics.dart';

const kinds = ['mot', 'scene', 'expression', 'phrase'];

class ResourceBatch {
  final refs = <Entry>[], profiles = <Entry>[];
  final voices = <String, Uint8List>{};
  final images = <String, Uint8List>{};
  int remaining = 32 * 1024 * 1024;
  Never bad(String message) => throw FormatException(message);
  ResourceBatch(String name, Uint8List bytes) {
    if (bytes.length > remaining) bad('Limite de 32 Mio dépassée.');
    _read(name, bytes);
    if (refs.isEmpty && profiles.isEmpty) bad('Aucune ressource reconnue.');
    for (final r in refs) {
      if (r['audio_fr'] != null &&
          (!voices.containsKey(r['audio_fr']) || r['fr'] == '')) {
        bad('WAV français ou référence manquante.');
      }
      if (r['image'] != null && !images.containsKey(r['image'])) {
        bad('Image absente de l’archive.');
      }
    }
  }
  void _read(String name, Uint8List bytes, {bool nested = false}) {
    final ext = name.split('.').last.toLowerCase();
    if (ext == 'zip' || ext == 'xlsx') {
      if (nested && ext == 'zip') bad('Archive imbriquée interdite.');
      final archive = ZipDecoder().decodeBytes(bytes, verify: true);
      if (archive.length > 512) bad('Trop de fichiers.');
      final contents = <String, Uint8List>{};
      for (final f in archive.files.where((f) => f.isFile)) {
        if (f.name.contains('..') ||
            f.name.contains('\\') ||
            f.name.startsWith('/') ||
            contents.containsKey(f.name) ||
            f.isSymbolicLink) {
          bad('Chemin ZIP invalide.');
        }
        remaining -= f.size;
        if (remaining < 0) bad('Archive décompressée trop grande.');
        contents[f.name] = f.content;
      }
      if (ext == 'xlsx') {
        _sheet(contents);
        return;
      }
      for (final e in contents.entries) {
        _read(e.key, e.value, nested: true);
      }
      return;
    }
    if (nested && ext == 'wav') {
      Signal.read(bytes);
      voices[name] = bytes;
      return;
    }
    if (nested && ['jpg', 'jpeg', 'png'].contains(ext)) {
      if (bytes.length < 8 ||
          (ext == 'png'
              ? bytes[0] != 137 || ascii.decode(bytes.sublist(1, 4)) != 'PNG'
              : bytes[0] != 255 || bytes[1] != 216)) {
        bad('Image invalide.');
      }
      images[name] = bytes;
      return;
    }
    final text = utf8.decode(bytes);
    if (text.contains('\u0000')) bad('Encodage UTF-8 requis.');
    switch (ext) {
      case 'txt':
        for (final line in const LineSplitter().convert(text)) {
          if (line.trim().isNotEmpty) _ref({'fr': line});
        }
      case 'csv':
        _table(const CsvDecoder().convert(text));
      case 'json':
        final doc = jsonDecode(text);
        if (doc is! List && doc is! Map) bad('Objet JSON ou liste attendue.');
        for (final ref in doc is List ? doc : doc['references'] ?? []) {
          _ref(Entry.from(ref));
        }
        if (doc is Map) {
          for (final p in doc['profiles'] ?? []) {
            LanguageProfile.check(p);
            profiles.add(p);
          }
        }
      default:
        bad('Format non accepté : $ext');
    }
  }

  void _ref(Entry r) {
    final visual = r['image'] is String && r['image'].trim().isNotEmpty;
    if (visual && r['fr'] == null) r['fr'] = '';
    if (r['fr'] is! String ||
        (!visual && r['fr'].trim().isEmpty) ||
        r['fr'].length > 4096) {
      bad('Référence française absente ou trop longue.');
    }
    final kind = visual ? 'scene' : r['type'] ?? 'expression';
    if (kind == 'scene' && !visual) {
      bad('Une scène nécessite un visuel importé.');
    }
    if (!kinds.contains(kind)) bad('Type inconnu.');
    final external = r['id']?.toString();
    refs.add({
      'fr': r['fr'],
      'audio_fr': r['audio_fr'] == '' ? null : r['audio_fr'],
      'external': external == '' ? null : external,
      'game': kinds.indexOf(kind),
      'image': r['image'] == '' ? null : r['image'],
    });
  }

  void _table(List<List<dynamic>> rows) {
    if (rows.length < 2) bad('Tableau vide.');
    final header = rows.first.map((e) => e.toString().trim()).toList();
    if ((!header.contains('fr') && !header.contains('image')) ||
        header.toSet().length != header.length ||
        header.any(
          (h) => !['id', 'fr', 'type', 'image', 'audio_fr'].contains(h),
        )) {
      bad('Colonnes attendues : fr, id, type, image, audio_fr.');
    }
    for (final cells in rows.skip(1)) {
      if (cells.length != header.length) bad('Ligne de longueur incorrecte.');
      _ref(Map.fromIterables(header, cells));
    }
  }

  void _sheet(Map<String, Uint8List> files) {
    XmlDocument xml(String path) {
      final s = utf8.decode(files[path] ?? bad('Feuille Excel absente.'));
      if (s.contains('<!DOCTYPE')) bad('Déclaration XML interdite.');
      return XmlDocument.parse(s);
    }

    String strings(XmlElement e) =>
        e.findAllElements('t').map((t) => t.innerText).join();
    const shared = 'xl/sharedStrings.xml';
    final pool = files.containsKey(shared)
        ? xml(shared).findAllElements('si').map(strings).toList()
        : <String>[];
    final sheets = files.keys.where(
      (k) => RegExp(r'^xl/worksheets/sheet\d+\.xml$').hasMatch(k),
    );
    if (sheets.length != 1) bad('Une seule feuille XLSX est requise.');
    final rows = <List<String>>[];
    for (final row in xml(sheets.single).findAllElements('row')) {
      final cells = <String>[];
      for (final c in row.findElements('c')) {
        if (c.findElements('f').isNotEmpty) {
          bad('Les formules Excel ne sont pas acceptées.');
        }
        final col = (c.getAttribute('r') ?? '').replaceAll(RegExp('[0-9]'), '');
        if (!RegExp('^[A-E]\$').hasMatch(col)) bad('Colonne Excel inattendue.');
        final index = col.codeUnitAt(0) - 65;
        while (cells.length <= index) {
          cells.add('');
        }
        final value = c.getElement('v')?.innerText ?? '';
        cells[index] = switch (c.getAttribute('t')) {
          's' => pool[int.parse(value)],
          'inlineStr' => strings(c),
          _ => value,
        };
      }
      if (cells.isNotEmpty) {
        while (rows.isNotEmpty && cells.length < rows.first.length) {
          cells.add('');
        }
        rows.add(cells);
      }
    }
    _table(rows);
  }
}
