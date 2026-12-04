import 'package:material_ui/material_ui.dart';

import '../engine/theme_api.dart';
import 'panda_parts.dart';

/// Panda Dash lock screen face: glowing emerald-obsidian frosted card with
/// expressive Panda mascot badge, glowing clock, date, battery progress bar,
/// range, and charging status.
class PandaLockFace extends StatelessWidget {
  const PandaLockFace(this.kit, {super.key});
  final LockKit kit;

  @override
  Widget build(BuildContext context) {
    final p = kit.palette;
    const textWhite = Color(0xFFF8FAFC);
    const textMuted = Color(0xFFCBD5CE);
    const bambooGreen = Color(0xFF4ADE80);

    return kit.view((context, v) {
      final socColor = v.socSeen
          ? textMuted
          : levelColor(v.level, p, v.charge != null ? p.charging : bambooGreen);
      final rangeColor = levelColor(v.rangeLevel, p, v.rangeDim ? textMuted : textWhite);
      final chargeColor = v.notCharging ? p.warning : p.charging;
      final socFrac = v.soc == null ? 0.0 : (v.soc! / 100.0).clamp(0.0, 1.0);

      return PandaCard(
        palette: p,
        radius: 28,
        padding: const EdgeInsets.all(28),
        borderColor: bambooGreen.withValues(alpha: 0.50),
        glowColor: bambooGreen.withValues(alpha: 0.18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Row(
              children: [
                CustomPaint(size: Size(36, 32), painter: PandaFacePainter()),
                SizedBox(width: 12),
                Text(
                  'PANDA LOCKED',
                  style: TextStyle(
                    color: bambooGreen,
                    fontSize: 20,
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
                    key: const ValueKey('lock-time'),
                    style: TextStyle(
                      color: textWhite,
                      fontSize: 132,
                      fontWeight: FontWeight.w800,
                      height: 0.94,
                      fontFeatures: const [FontFeature.tabularFigures()],
                      shadows: [
                        Shadow(color: bambooGreen.withValues(alpha: 0.30), blurRadius: 24),
                      ],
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
                      fontWeight: FontWeight.w700,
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
                const SizedBox(height: 10),
                ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: LinearProgressIndicator(
                    value: socFrac,
                    minHeight: 8,
                    backgroundColor: const Color(0xFF1F2D27),
                    valueColor: AlwaysStoppedAnimation<Color>(socColor),
                  ),
                ),
                if (v.charge != null) ...[
                  const SizedBox(height: 10),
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
