import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart' as drift;
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/legacy.dart';

import 'local.dart';

class MissionStore extends drift.GeneratedDatabase {
  final Local db;
  MissionStore(this.db)
    : super(
        NativeDatabase.opened(
          db.sql,
          closeUnderlyingOnClose: false,
          enableMigrations: false,
        ),
      );
  @override
  int get schemaVersion => 4;
  @override
  Iterable<drift.TableInfo> get allTables => const [];
  Future<void> persist(Entry d) => customStatement(
    'INSERT OR REPLACE INTO drafts VALUES(?,?,?,?,?,?)',
    [d['id'], d['speaker'], d['lang'], d['referenceId'], jsonEncode(d), now()],
  );
  Future<void> confirm(Entry row) async {
    await transaction(() async {
      db.contribute(row, inTransaction: true);
      await customStatement('DELETE FROM drafts WHERE id=?', [row['id']]);
    });
    db.refresh();
  }
}

enum Stage {
  discovery,
  writing,
  textCheck,
  prepare,
  recording,
  replay,
  quality,
  links,
  confirm,
  reward,
}

final missionProvider = ChangeNotifierProvider<Mission>(
  (ref) => throw StateError('Session absente'),
);

class Mission extends ChangeNotifier {
  final Local db;
  final Entry source;
  final Entry state;
  final MissionStore store;
  bool closed = false, saving = false;
  String? warning;
  Future<void> writes = Future.value();
  Mission(
    this.db,
    this.source, {
    Entry? draft,
    String? initial,
    String? previous,
    bool vocal = false,
    bool compose = false,
    bool photoMode = false,
  }) : store = MissionStore(db),
       state = draft == null
           ? {
               ...db.data,
               'id': uid(),
               'referenceId': source['id'],
               'external': source['external'],
               'game': source['game'],
               'photoMode': photoMode,
               'fr': source['fr'],
               'text': initial ?? '',
               'voiceOnly': vocal,
               if (compose) 'compose': true,
               'stage': initial != null && initial.trim().isNotEmpty
                   ? Stage.textCheck.name
                   : initial == null
                   ? Stage.discovery.name
                   : Stage.writing.name,
               'created': now(),
               'previous': ?previous,
             }
           : Entry.of(draft) {
    if (state['speaker'] != db.data['speaker'] ||
        state['lang'] != db.data['lang'] ||
        state['referenceId'] != source['id'] ||
        source['fr'] != state['fr']) {
      throw StateError('Session incompatible');
    }
    if (stage == Stage.recording) state['stage'] = Stage.prepare.name;
    if (hasAudio) {
      try {
        signal = readSignal();
      } catch (_) {
        clearAudio();
        state['stage'] = Stage.prepare.name;
        warning = 'Prise manquante ou altérée. Enregistrez à nouveau.';
      }
    }
  }
  Stage get stage => Stage.values.byName(state['stage']);
  String get id => state['id'];
  String get text => state['text'];
  String get lang => state['lang'];
  bool get vocal => state['voiceOnly'] == true;
  bool get hasAudio => state['captureHash'] != null;
  bool get photoMode => state['photoMode'] == true || source['game'] == 1;
  bool get visual => source['visual'] == 1;
  bool get hasFrench => source['fr'] != '';
  File get file => File(db.wav(id));
  Signal? signal;
  Signal readSignal() {
    final bytes = file.readAsBytesSync();
    if (sha256.convert(bytes).toString() != state['captureHash']) {
      throw const FormatException('Prise modifiée.');
    }
    return Signal.read(bytes);
  }

  void clearAudio() {
    for (final k in [
      'ccByAt',
      'transcribedAfterCapture',
      'pendingTranscript',
      'capturedText',
      'captureHash',
      'heard',
      'qualityChecked',
      'voiceChecked',
      'audioText',
      'start',
      'end',
      'quality',
      'duration',
      'variant',
    ]) {
      state.remove(k);
    }
    signal = null;
  }

  void checkpoint() {
    if (closed || stage == Stage.reward || saving || stage == Stage.discovery) {
      return;
    }
    final copy = Entry.of(state)..remove('sync');
    writes = writes.then((_) => store.persist(copy)).catchError((Object e) {
      warning = 'Brouillon non enregistré. Libérez de l’espace puis réessayez.';
      if (!closed) notifyListeners();
    });
  }

  void changed() {
    checkpoint();
    if (!closed) notifyListeners();
  }

  void edit(String value) {
    if (stage != Stage.writing || value == text) return;
    if (hasAudio) {
      clearAudio();
      if (file.existsSync()) file.deleteSync();
      warning = 'Texte modifié. Faites une nouvelle prise pour ce texte.';
    }
    state.remove('ccByAt');
    state['text'] = value;
    for (final k in [
      'confirmedText',
      'meaning',
      'imageChecked',
      'voiceChecked',
      'heard',
    ]) {
      state.remove(k);
    }
    state['voiceOnly'] = false;
    changed();
  }

  /// Prononciation/ton/sens : identifiant de la variante dont cette prise est
  /// la même (choisi à l'écoute par le locuteur), ou null pour une variante
  /// propre. Jamais déduit automatiquement.
  void setVariant(String? sameAs) {
    if (!hasAudio ||
        saving ||
        (stage != Stage.replay &&
            stage != Stage.quality &&
            stage != Stage.links)) {
      return;
    }
    if (sameAs == null) {
      state.remove('variant');
    } else {
      state['variant'] = sameAs;
    }
    changed();
  }

  void attachTranscript(String value) {
    if (!vocal ||
        stage != Stage.replay ||
        !hasAudio ||
        state['heard'] != true ||
        value.trim().isEmpty ||
        saving) {
      throw StateError('Réécoutez la prise avant de confirmer le texte.');
    }
    final transcript = nfc(value.trim());
    state.remove('pendingTranscript');
    state.addAll({
      'text': transcript,
      'confirmedText': transcript,
      'capturedText': transcript,
      'transcribedAfterCapture': true,
      'voiceOnly': false,
    });
    changed();
  }

  void check(String key, bool value) {
    if (stage != Stage.links) return;
    if (key == 'voiceChecked' && state['heard'] != true) return;
    state[key] = value;
    if (key == 'voiceChecked' && value) {
      state['audioText'] = vocal ? null : text;
    }
    changed();
  }

  bool get linked =>
      (!hasFrench || state['meaning'] == true) &&
      (!visual || state['imageChecked'] == true) &&
      (!hasAudio ||
          (state['voiceChecked'] == true &&
              state['heard'] == true &&
              state['qualityChecked'] == true &&
              (vocal ||
                  (state['audioText'] == text &&
                      state['capturedText'] == text)))) &&
      (vocal
          ? hasAudio
          : text.trim().isNotEmpty && text == state['confirmedText']);
  void move(Stage target) {
    final allowed = switch (stage) {
      Stage.discovery => {Stage.writing, Stage.prepare},
      Stage.writing => {Stage.discovery, Stage.textCheck, Stage.prepare},
      Stage.textCheck => {
        Stage.writing,
        Stage.prepare,
        Stage.links,
        Stage.replay,
      },
      Stage.prepare => {
        Stage.recording,
        Stage.writing,
        Stage.discovery,
        Stage.textCheck,
        Stage.replay,
      },
      Stage.recording => {Stage.replay, Stage.prepare},
      Stage.replay => {Stage.prepare, Stage.quality},
      Stage.quality => {Stage.prepare, Stage.replay, Stage.links},
      Stage.links => {
        Stage.writing,
        Stage.prepare,
        Stage.quality,
        Stage.textCheck,
        Stage.confirm,
      },
      Stage.confirm => {Stage.links},
      Stage.reward => <Stage>{},
    };
    if (!allowed.contains(target) || saving) {
      throw StateError('Transition interdite');
    }
    if (target == Stage.textCheck && text.trim().isEmpty) {
      throw const FormatException(
        'Écrivez votre réponse ou choisissez le parcours vocal.',
      );
    }
    if (stage == Stage.textCheck && target != Stage.writing) {
      state['confirmedText'] = text;
      state['voiceOnly'] = false;
    }
    if (target == Stage.prepare &&
        (stage == Stage.writing || stage == Stage.discovery)) {
      state['voiceOnly'] = true;
      state.remove('confirmedText');
      state.remove('meaning');
      state.remove('imageChecked');
      state.remove('voiceChecked');
    }
    if (target == Stage.prepare && stage == Stage.links && !hasAudio) {
      state.remove('voiceChecked');
    }
    if (target == Stage.recording && !vocal && state['confirmedText'] != text) {
      throw StateError('Texte non confirmé');
    }
    if (target == Stage.replay && !hasAudio) {
      throw StateError('Prise manquante');
    }
    if (target == Stage.quality && state['heard'] != true) {
      throw const FormatException('Écoutez la prise en entier.');
    }
    if (target == Stage.links && stage == Stage.quality) {
      state['qualityChecked'] = true;
    }
    if (target == Stage.confirm && !linked) {
      throw const FormatException(
        'Vérifiez chaque correspondance avant de continuer.',
      );
    }
    state['stage'] = target.name;
    changed();
  }

  void captured(Uint8List bytes) {
    if (stage != Stage.recording) throw StateError('Capture hors session');
    final s = Signal.read(bytes);
    final temp = File('${file.path}.tmp');
    temp.writeAsBytesSync(bytes, flush: true);
    temp.renameSync(file.path);
    clearAudio();
    warning = null;
    signal = s;
    state.addAll({
      'captureHash': sha256.convert(bytes).toString(),
      'start': s.bounds.start,
      'end': s.bounds.end,
      'duration': s.duration,
      'quality': s.metrics,
      'capturedText': vocal ? null : text,
    });
    if (vocal) {
      state.remove('meaning');
      state.remove('imageChecked');
    }
    move(Stage.replay);
  }

  Future<void> commit() async {
    if (saving || stage != Stage.confirm || !linked) {
      throw const FormatException('Vérification incomplète.');
    }
    saving = true;
    notifyListeners();
    try {
      await writes;
      final row = Entry.of(state)
        ..remove('stage')
        ..remove('compose')
        ..remove('pendingTranscript');
      if (hasAudio && (!linked || state['captureHash'] == null)) {
        throw const FormatException('Revérifiez la prise.');
      }
      if (vocal) {
        row['text'] = '';
        row.remove('capturedText');
      }
      row['personal'] = now();
      row['points'] =
          db.rows.any(
            (r) =>
                r['referenceId'] == source['id'] &&
                r['lang'] == lang &&
                r['speaker'] == state['speaker'],
          )
          ? 0
          : 1;
      await store.confirm(row);
      state['stage'] = Stage.reward.name;
    } finally {
      saving = false;
      if (!closed) notifyListeners();
    }
  }

  @override
  void dispose() {
    closed = true;
    writes = writes.whenComplete(store.close);
    super.dispose();
  }
}
