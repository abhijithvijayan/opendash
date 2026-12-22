import 'package:material_ui/material_ui.dart';

import '../engine/theme_api.dart';
import 'aura_parts.dart';

/// Aura Dual's lock screen face: frosted card showing lock status,
/// large white clock, date, battery %, range, and charging state.
class AuraLockFace extends StatelessWidget {
  const AuraLockFace(this.kit, {super.key});
  final LockKit kit;

  @override
  Widget build(BuildContext context) {
    final p = kit.palette;
    final accent = p.brand ?? p.normal;
    const textWhite = Color(0xFFF3F6FA);
    const textMuted = Color(0xFFCBD5E1);

    return kit.view((context, v) {
      final socColor = v.socSeen
          ? textMuted
          : levelColor(v.level, p, v.charge != null ? p.charging : textWhite);
      final rangeColor = levelColor(v.rangeLevel, p, v.rangeDim ? textMuted : textWhite);
      final chargeColor = v.notCharging ? p.warning : p.charging;

      return AuraGlassCard(
        palette: p,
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
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 1.8,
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
                    key: const ValueKey('lock-time'),
                    style: const TextStyle(
                      color: textWhite,
                      fontSize: 128,
                      fontWeight: FontWeight.w800,
                      height: 0.95,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                if (v.date != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    v.date!.toUpperCase(),
                    key: const ValueKey('lock-date'),
                    style: const TextStyle(
                      color: textMuted,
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
                      key: const ValueKey('lock-soc'),
                      style: TextStyle(
                        color: socColor,
                        fontSize: 56,
                        fontWeight: FontWeight.w800,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    const Text(
                      '%',
                      style: TextStyle(color: textMuted, fontSize: 24, fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(width: 32),
                    Text(
                      v.range == null ? '—' : '${v.range}',
                      key: const ValueKey('lock-range'),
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
                      key: const ValueKey('lock-range-caption'),
                      style: TextStyle(
                        color: levelColor(v.rangeLevel, p, textMuted),
                        fontSize: 20,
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
                    key: const ValueKey('lock-charge-status'),
                    style: TextStyle(
                      color: chargeColor,
                      fontSize: 20,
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
