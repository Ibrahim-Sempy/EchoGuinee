// Images d'élicitation gardées sur l'appareil (module Images utilisable hors connexion).
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'api.dart';

Future<Directory> _dir() async {
  final d = Directory(p.join((await getApplicationSupportDirectory()).path, 'images'));
  await d.create(recursive: true);
  return d;
}

Future<File?> _local(int id) async {
  final d = await _dir();
  for (final ext in const ['svg', 'jpg', 'png']) {
    final f = File(p.join(d.path, '$id.$ext'));
    if (f.existsSync()) return f;
  }
  return null;
}

/// Télécharge l'image si elle n'est pas déjà sur l'appareil. Renvoie le fichier local.
Future<File?> ensureImage(Api api, int id, String url) async {
  final have = await _local(id);
  if (have != null) return have;
  try {
    final r = await api.bytes(url);
    final ext = r.contentType.contains('svg') ? 'svg' : r.contentType.contains('png') ? 'png' : 'jpg';
    final f = File(p.join((await _dir()).path, '$id.$ext'));
    await f.writeAsBytes(r.bytes);
    return f;
  } on ApiException {
    return null;
  }
}

/// Image d'une consigne. Chargée UNE seule fois (et gardée) : l'écran d'enregistrement se redessine
/// 10 fois par seconde, l'image ne doit ni se recharger ni clignoter.
class PromptImage extends StatefulWidget {
  const PromptImage({super.key, required this.api, required this.image});
  final Api api;
  final Map<String, dynamic> image; // {id, concept, alt_fr, url}

  @override
  State<PromptImage> createState() => _PromptImageState();
}

class _PromptImageState extends State<PromptImage> {
  late Future<File?> _file;
  Widget? _picture; // rendu gardé une fois le fichier prêt

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(PromptImage old) {
    super.didUpdateWidget(old);
    if (old.image['id'] != widget.image['id']) _load();
  }

  void _load() {
    _picture = null;
    _file = ensureImage(widget.api, widget.image['id'] as int, widget.image['url'] as String);
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
        child: FutureBuilder<File?>(
          future: _file,
          builder: (context, snap) {
            final alt = widget.image['alt_fr'] as String?;
            Widget child;
            if (snap.connectionState != ConnectionState.done) {
              child = const SizedBox(height: 200, child: Center(child: CircularProgressIndicator()));
            } else if (snap.data == null) {
              child = SizedBox(height: 160, child: Center(child: Text('Image indisponible hors connexion.\n${alt ?? ''}', textAlign: TextAlign.center)));
            } else {
              final f = snap.data!;
              child = _picture ??= f.path.endsWith('.svg')
                  ? SvgPicture.file(f, fit: BoxFit.contain, semanticsLabel: alt)
                  : Image.file(f, fit: BoxFit.contain, semanticLabel: alt, gaplessPlayback: true);
            }
            return ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: Container(color: Colors.white, width: double.infinity, child: child),
            );
          },
        ),
      );
}
