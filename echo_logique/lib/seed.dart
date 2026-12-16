import 'dart:convert';

import 'package:flutter/services.dart';

import 'local.dart';
import 'mission.dart';

Future<void> installDictionary(Local db) async {
  final entries = (jsonDecode(
    await rootBundle.loadString('assets/dictionary/references.json'),
  ) as List).cast<Entry>();
  final bundled = (await AssetManifest.loadFromAssetBundle(rootBundle))
      .listAssets()
      .toSet();
  final credits = jsonDecode(
    await rootBundle.loadString('assets/dictionary/image_credits.json'),
  ) as Entry;
  final store = MissionStore(db);
  try {
    await store.transaction(() async {
      for (final credit in credits.entries) {
        await store.customStatement(
          'INSERT OR REPLACE INTO reference_credits VALUES(?,?)',
          [credit.key, jsonEncode(credit.value)],
        );
      }
      for (final entry in entries) {
        final fr = entry['texte_fr'],
            external = entry['id'],
            kind = entry['type'];
        final game = switch (kind) {
          'phrase' => 3,
          'salutation' || 'expression' => 2,
          _ => 0,
        };
        final path = entry['image'];
        final image = path == null || !bundled.contains(path)
            ? null
            : Uint8List.sublistView(await rootBundle.load(path));
        final existing = db.sql.select(
          "SELECT id,fr,external,source FROM reference_texts WHERE external=? OR lower(replace(fr,'’',char(39)))=lower(?)",
          [external, fr],
        );
        final category = entry['categorie'];
        // La catégorie est stockée dans `source` : aucune migration de schéma.
        final source =
            'ECHO GUINÉE · $kind${category == null ? '' : ' · $category'}';
        if (existing.isEmpty) {
          await store.customStatement(
            'INSERT INTO reference_texts(id,external,fr,game,image,source) VALUES(?,?,?,?,?,?)',
            [uid(), external, fr, game, image, source],
          );
        } else if (existing.length == 1) {
          final old = existing.single;
          // Keep imported captions, identifiers, photos and all human links intact.
          if (old['fr'] == fr &&
              old['external'] == external &&
              old['source'].startsWith('ECHO GUINÉE · ')) {
            await store.customStatement(
              'UPDATE reference_texts SET image=?,source=?,game=? WHERE id=? AND (image IS NOT ? OR source<>? OR game<>?)',
              [image, source, game, old['id'], image, source, game],
            );
          } else if (frenchKey(old['fr']) == frenchKey(fr)) {
            await store.customStatement(
              'UPDATE reference_texts SET image=coalesce(image,?),external=coalesce(external,?) WHERE id=?',
              [image, external, old['id']],
            );
          }
        }
      }
    });
    db.refresh();
  } finally {
    await store.close();
  }
}
