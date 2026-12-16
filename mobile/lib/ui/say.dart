// Gros bouton « écouter » : la consigne de l'écran (ou la phrase à dire) jouée à voix haute.
// Repère visuel unique dans toute l'application : rond orange avec un haut-parleur.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/guide.dart';
import 'theme.dart';

class SayButton extends ConsumerStatefulWidget {
  const SayButton({super.key, required this.k, required this.french, this.size = 56, this.label});

  /// Clé de la consigne audio (mêmes clés que la page admin « Langues & consignes audio »).
  final String k;

  /// Texte lu en français quand la consigne n'est pas encore enregistrée dans la langue.
  final String french;
  final double size;

  /// Petit mot sous le bouton (facultatif).
  final String? label;

  @override
  ConsumerState<SayButton> createState() => _SayButtonState();
}

class _SayButtonState extends ConsumerState<SayButton> {
  GuideSource? last;
  late final VoiceGuide guide = ref.read(voiceGuideProvider);

  @override
  void dispose() {
    if (guide.current.value == widget.k) guide.stop();
    super.dispose();
  }

  Future<void> _tap() async {
    if (guide.current.value == widget.k) return guide.stop();
    final r = await guide.say(widget.k, widget.french);
    if (mounted) setState(() => last = r);
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<String?>(
        valueListenable: guide.current,
        builder: (context, cur, _) {
          final on = cur == widget.k;
          final mute = last == GuideSource.none && !on;
          final button = Semantics(
            button: true,
            label: on ? 'Arrêter la lecture' : 'Écouter la consigne',
            child: Material(
              color: mute ? line : (on ? navy : orange),
              shape: const CircleBorder(),
              elevation: on ? 0 : 2,
              child: InkWell(
                key: ValueKey('say-${widget.k}'),
                customBorder: const CircleBorder(),
                onTap: _tap,
                child: SizedBox(
                  width: widget.size,
                  height: widget.size,
                  child: Stack(alignment: Alignment.center, children: [
                    Icon(on ? Icons.stop_rounded : (mute ? Icons.volume_off_rounded : Icons.volume_up_rounded),
                        color: Colors.white, size: widget.size * .52),
                    // Lu en français (pas encore de consigne enregistrée dans la langue) : on le montre.
                    if (last == GuideSource.french && !on)
                      Positioned(
                        right: 0,
                        bottom: 0,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                          decoration: BoxDecoration(color: navy, borderRadius: BorderRadius.circular(6)),
                          child: const Text('FR', style: TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w800)),
                        ),
                      ),
                  ]),
                ),
              ),
            ),
          );
          if (widget.label == null) return button;
          return Column(mainAxisSize: MainAxisSize.min, children: [
            button,
            const SizedBox(height: 4),
            Text(widget.label!, style: const TextStyle(color: muted, fontSize: 12, fontWeight: FontWeight.w700)),
          ]);
        },
      );
}
