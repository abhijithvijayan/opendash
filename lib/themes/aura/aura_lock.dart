import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../state/custom_background.dart';
import '../engine/theme_api.dart';
import 'aura_parts.dart';

/// Aura Dual's lock screen face: frosted adaptive card showing lock status,
/// large clock, date, battery %, range, and charging state over the custom
/// lock screen background image.
class AuraLockFace extends ConsumerWidget {
  const AuraLockFace(this.kit, {super.key});
  final LockKit kit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = effectiveAuraPalette(
      kit.palette,
      ref.watch(customBackgroundProvider),
      forLockScreen: true,
    );
    final accent = p.brand ?? p.normal;

    return kit.view((context, v) {
      final socColor = v.socSeen
          ? p.ash
          : levelColor(v.level, p, v.charge != null ? p.charging : p.bone);
      final rangeColor = levelColor(v.rangeLevel, p, v.rangeDim ? p.ash : p.bone);
      final chargeColor = v.notCharging ? p.warning : p.charging;

      return AuraGlassCard(
        palette: p,
        forLockScreen: true,
        radius: 28,
        padding: const EdgeInsets.all(28),
        borderColor: accent.withValues(alpha: 0.4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Row(
              children: [
                Icon(Icons.lock_rounded, size: 22, color: accent),
                const SizedBox(width: 8),
                Text(
                  'LOCKED',
                  style: TextStyle(
                    color: accent,
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 2.0,
                  ),
                ),
              ],
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    v.time,
                    style: TextStyle(
                      color: p.bone,
                      fontSize: 132,
                      fontWeight: FontWeight.w800,
                      height: 0.95,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                if (v.date != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    v.date!.toUpperCase(),
                    style: TextStyle(
                      color: p.ash,
                      fontSize: 22,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 1.6,
                    ),
                  ),
                ],
              ],
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    Text(
                      v.soc == null ? '—' : '${v.soc}',
                      style: TextStyle(
                        color: socColor,
                        fontSize: 56,
                        fontWeight: FontWeight.w800,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    Text(
                      '%',
                      style: TextStyle(color: p.ash, fontSize: 24, fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(width: 32),
                    Text(
                      v.range == null ? '—' : '${v.range}',
                      style: TextStyle(
                        color: rangeColor,
                        fontSize: 56,
                        fontWeight: FontWeight.w800,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      '${v.unit} ${v.limp ? 'LIMP' : 'RANGE'}',
                      style: TextStyle(
                        color: levelColor(v.rangeLevel, p, p.ash),
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.2,
                      ),
                    ),
                  ],
                ),
                if (v.charge != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    v.charge!,
                    style: TextStyle(
                      color: chargeColor,
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ],
            ),
          ],
        ),
      );
    });
  }
}
