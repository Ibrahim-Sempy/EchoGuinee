import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';

import 'community.dart';
import 'local.dart';

const ccUrl = 'https://creativecommons.org/licenses/by/4.0/';
const researchTerms =
    'Recherche linguistique uniquement. Aucune redistribution publique, utilisation commerciale ou identification des personnes autorisée.';
const ccNotice =
    'Je suis titulaire des droits. J’autorise la diffusion publique sous CC BY 4.0, y compris la copie, les adaptations et les usages commerciaux avec attribution à mon pseudonyme et indication des modifications. Cette licence est irrévocable pour les copies déjà diffusées si ses conditions sont respectées. Ma voix peut être reconnaissable. Les droits liés à la vie privée restent distincts.';

class CcChoice extends StatelessWidget {
  final bool selected;
  final ValueChanged<bool> change;
  const CcChoice(this.selected, this.change, {super.key});
  @override
  Widget build(BuildContext context) => ExpansionTile(
    title: Text(
      selected
          ? 'CC BY 4.0 acceptée pour cette prise'
          : 'Diffusion publique facultative',
    ),
    children: [
      const Text(
        'Par défaut, cette contribution reste réservée à la recherche.',
      ),
      const Text(ccNotice),
      const SelectableText(ccUrl),
      CheckboxListTile(
        value: selected,
        onChanged: (v) => change(v == true),
        title: const Text(
          'J’accepte CC BY 4.0 pour ma voix et mon texte de cette contribution uniquement.',
        ),
      ),
    ],
  );
}

String? imageFormat(Uint8List bytes) {
  if (bytes.length < 12) return null;
  if (bytes[0] == 137 &&
      ascii.decode(bytes.sublist(1, 4), allowInvalid: true) == 'PNG') {
    return 'png';
  }
  if (bytes[0] == 255 && bytes[1] == 216 && bytes[2] == 255) return 'jpg';
  if (String.fromCharCodes(bytes.take(4)) == 'RIFF' &&
      String.fromCharCodes(bytes.sublist(8, 12)) == 'WEBP') {
    return 'webp';
  }
  return null;
}

// Decode and re-encode to strip EXIF, GPS and original file names.
Future<Uint8List> cleanPhoto(Uint8List input) async {
  if (input.length > 12 * 1024 * 1024 || imageFormat(input) == null) {
    throw const FormatException('Photo incompatible.');
  }
  final buffer = await ui.ImmutableBuffer.fromUint8List(input);
  try {
    final desc = await ui.ImageDescriptor.encoded(buffer);
    try {
      if (desc.width * desc.height > 50000000) {
        throw const FormatException('Photo trop grande.');
      }
      final scale = 800 / (desc.width > desc.height ? desc.width : desc.height);
      final codec = await desc.instantiateCodec(
        targetWidth: scale < 1
            ? (desc.width * scale).round().clamp(1, 800)
            : null,
      );
      try {
        final frame = await codec.getNextFrame();
        try {
          final data = await frame.image.toByteData(
            format: ui.ImageByteFormat.png,
          );
          if (data == null) throw const FormatException('Photo illisible.');
          return Uint8List.sublistView(data);
        } finally {
          frame.image.dispose();
        }
      } finally {
        codec.dispose();
      }
    } finally {
      desc.dispose();
    }
  } finally {
    buffer.dispose();
  }
}

extension PersonalImages on Local {
  void attachPhoto(
    String id,
    Uint8List png, {
    required bool researchConsent,
    required bool ccBy,
  }) {
    final r = readRow(id);
    if (r == null ||
        r['speaker'] != data['speaker'] ||
        r['consent'] == null ||
        r['consent'] != data['consent'] ||
        !researchConsent ||
        imageFormat(png) != 'png' ||
        png.length > 3000000) {
      throw const FormatException('Vérifie le profil, l’accord et la photo.');
    }
    final hash = sha256.convert(png).toString(),
        date = now(),
        license = ccBy ? 'CC BY 4.0' : 'research';
    transaction(() {
      sql.execute(
        "INSERT INTO contribution_images VALUES(?,'personal',?,?,?,?)",
        [id, png, hash, license, date],
      );
      sql.execute(
        "INSERT INTO op_log(id,kind,entity,device,created,payload) VALUES(?,'photo',?,?,?,?)",
        [
          uid(),
          id,
          community.device,
          date,
          jsonEncode({
            'id': id,
            'sha': hash,
            'license': license,
            'agreed': date,
          }),
        ],
      );
    });
  }
}

class PersonalPhoto extends StatefulWidget {
  final Local db;
  final String id;
  const PersonalPhoto(this.db, this.id, {super.key});
  @override
  State<PersonalPhoto> createState() => _PersonalPhotoState();
}

class _PersonalPhotoState extends State<PersonalPhoto> {
  bool busy = false;
  Future<void> select() async {
    setState(() => busy = true);
    try {
      final file = await openFile(
        acceptedTypeGroups: const [
          XTypeGroup(
            label: 'Photo',
            extensions: ['jpg', 'jpeg', 'png', 'webp'],
            mimeTypes: ['image/jpeg', 'image/png', 'image/webp'],
          ),
        ],
      );
      if (file == null || !mounted) return;
      if (await file.length() > 12 * 1024 * 1024) {
        throw const FormatException('Photo trop grande.');
      }
      final png = await cleanPhoto(await file.readAsBytes());
      if (!mounted) return;
      var cc = false;
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, update) => AlertDialog(
            title: const Text('Joindre cette photo ?'),
            scrollable: true,
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Image.memory(png, height: 150),
                const Text(
                  'Je suis l’auteur de cette photo sans personne identifiable ni donnée privée. J’autorise sa conservation avec cette contribution et son partage dans les lots et exports de recherche.',
                ),
                CheckboxListTile(
                  value: cc,
                  onChanged: (v) => update(() => cc = v == true),
                  title: const Text(
                    'Aussi diffuser cette photo sous CC BY 4.0 (facultatif)',
                  ),
                  subtitle: const Text('$ccNotice\n$ccUrl'),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Annuler'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Accepter et joindre'),
              ),
            ],
          ),
        ),
      );
      if (ok == true && mounted) {
        widget.db.attachPhoto(widget.id, png, researchConsent: true, ccBy: cc);
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Photo non ajoutée. Vérifie le fichier et ton profil.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final photos = widget.db.sql.select(
      "SELECT bytes,license FROM contribution_images WHERE contribution=? AND kind='personal'",
      [widget.id],
    );
    if (photos.isEmpty) {
      return OutlinedButton.icon(
        onPressed: busy ? null : select,
        icon: const Icon(Icons.add_photo_alternate_outlined),
        label: const Text('Joindre ma photo'),
      );
    }
    return Column(
      children: [
        Image.memory(
          photos.first['bytes'],
          height: 160,
          semanticLabel: 'Photo jointe',
        ),
        Text(
          photos.first['license'] == 'research'
              ? 'Photo réservée à la recherche'
              : 'Photo sous CC BY 4.0',
        ),
      ],
    );
  }
}

typedef CorpusImage = ({
  Uint8List bytes,
  String kind,
  String hash,
  String rights,
  String? agreed,
});

extension CorpusImages on Local {
  Iterable<CorpusImage> imagesFor(Entry row) sync* {
    if (row['remote'] != true) {
      final found = sql.select(
        'SELECT r.image,r.source,c.body FROM reference_texts r LEFT JOIN reference_credits c ON c.external=r.external WHERE r.id=? AND r.image IS NOT NULL',
        [row['referenceId']],
      );
      if (found.isNotEmpty) {
        final r = found.first;
        final bytes = r['image'] as Uint8List;
        if (imageFormat(bytes) != null) {
          final credit = (r['source'] as String).startsWith('ECHO GUINÉE · ')
              ? r['body']
              : null;
          yield (
            bytes: bytes,
            kind: 'reference',
            hash: sha256.convert(bytes).toString(),
            rights:
                credit as String? ??
                'Référence importée, droits à vérifier avant diffusion.',
            agreed: null,
          );
        }
      }
    }
    for (final item in sql.select(
      'SELECT * FROM contribution_images WHERE contribution=?',
      [row['id']],
    )) {
      final bytes = item['bytes'] as Uint8List;
      if (sha256.convert(bytes).toString() != item['sha'] ||
          imageFormat(bytes) == null) {
        throw const FormatException('Image altérée.');
      }
      yield (
        bytes: bytes,
        kind: item['kind'] as String,
        hash: item['sha'] as String,
        rights: item['license'] as String,
        agreed: item['agreed'] as String?,
      );
    }
  }
}
