import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../data/sync.dart';
import 'theme.dart';

/// Indicateur d'envoi : nombre en attente + état réel du lien avec le serveur (pas seulement « Wi-Fi activé »).
class SyncChip extends ConsumerWidget {
  const SyncChip({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final items = ref.watch(outboxProvider).value ?? const [];
    final waiting = items.where((i) => i.status == 'pending' || i.status == 'sending').length;
    final failed = items.where((i) => i.status == 'failed').length;
    final link = ref.watch(linkProvider).value ?? Link.unknown;
    final down = link == Link.unreachable;
    final label = waiting > 0
        ? '$waiting en attente'
        : failed > 0
            ? '$failed refusé${failed > 1 ? 's' : ''}'
            : (down ? 'Hors connexion' : 'Tout est envoyé');
    final color = failed > 0 ? red : (waiting > 0 || down ? orange : green);
    return Semantics(
      label: '${down ? 'Serveur injoignable' : 'Serveur joignable'}, $label',
      button: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: () => context.go('/contributions'),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(20), border: Border.all(color: color.withValues(alpha: .5))),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(down ? Icons.cloud_off_outlined : Icons.cloud_done_outlined, size: 18, color: color),
            const SizedBox(width: 6),
            Text(label, style: TextStyle(color: color, fontWeight: FontWeight.w700, fontSize: 13)),
          ]),
        ),
      ),
    );
  }
}

class Notice extends StatelessWidget {
  const Notice(this.text, {super.key, this.error = false, this.success = false, this.icon});
  final String text;
  final bool error;
  final bool success;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final c = error ? red : success ? green : orange;
    final bg = error ? const Color(0xFFFDECEA) : success ? const Color(0xFFE8F5EC) : const Color(0xFFFFF4E5);
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(12), border: Border.all(color: c.withValues(alpha: .35))),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(icon ?? (error ? Icons.error_outline : success ? Icons.check_circle_outline : Icons.info_outline), color: c, size: 22),
        const SizedBox(width: 10),
        Expanded(child: Text(text, style: const TextStyle(color: navy))),
      ]),
    );
  }
}

/// Barres de niveau sonore (enregistrement en cours ou forme d'onde du fichier).
class LevelBars extends StatelessWidget {
  const LevelBars(this.levels, {super.key, this.color = navy, this.height = 64});
  final List<double> levels;
  final Color color;
  final double height;

  @override
  Widget build(BuildContext context) => SizedBox(
        height: height,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            for (final l in levels)
              Expanded(
                child: Container(
                  margin: const EdgeInsets.symmetric(horizontal: 1.5),
                  height: (height * l.clamp(0.08, 1.0)).toDouble(),
                  decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(3)),
                ),
              ),
          ],
        ),
      );
}

String fmtSeconds(double s) {
  final t = s.floor();
  return '${(t ~/ 60).toString().padLeft(2, '0')}:${(t % 60).toString().padLeft(2, '0')}';
}

String frNum(double v, [int digits = 1]) => v.toStringAsFixed(digits).replaceAll('.', ',');

const sectionGap = SizedBox(height: 14);
