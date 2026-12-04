import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../engine/theme_api.dart';

/// Layout constants on OpenDash's 1280x768 design canvas.
abstract final class AuraLayout {
  static const double powerBarTop = 84.0;
  static const double powerBarHeight = 40.0;

  static const double dialSize = 352.0;
  static const double dialTop = 176.0;
  static const double leftDialLeft = 48.0;
  static const double rightDialLeft = 880.0;

  static const double bridgeLeft = 448.0;
  static const double bridgeWidth = 384.0;
  static const double bridgeTop = 196.0;
  static const double bridgeHeight = 304.0;

  static const double bottomBarTop = 552.0;
  static const double bottomBarHeight = 112.0;
  static const double bottomBarWidth = 1184.0;
}

/// Translucent frosted glass card with crisp border so gauges and white text
/// stay legible over any custom background image.
class AuraGlassCard extends StatelessWidget {
  const AuraGlassCard({
    super.key,
    required this.palette,
    required this.child,
    this.radius = 24.0,
    this.padding = const EdgeInsets.all(16),
    this.borderColor,
  });

  final DashPalette palette;
  final Widget child;
  final double radius;
  final EdgeInsetsGeometry padding;
  final Color? borderColor;

  @override
  Widget build(BuildContext context) {
    final accent = palette.brand ?? palette.normal;
    final baseSurface = Color.lerp(const Color(0xFF090E17), accent, 0.10)!;
    final effectiveBorder = borderColor ?? accent.withValues(alpha: 0.45);

    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: baseSurface.withValues(alpha: 0.78),
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: effectiveBorder, width: 1.5),
      ),
      child: child,
    );
  }
}

/// Left Dial: Circular Speedometer with drive-mode accent arc.
class AuraSpeedDial extends StatelessWidget {
  const AuraSpeedDial({super.key, required this.kit});
  final ClusterKit kit;

  @override
  Widget build(BuildContext context) {
    const textWhite = Color(0xFFF3F6FA);
    const textMuted = Color(0xFFCBD5E1);

    return kit.look((context, p, accent) {
      return AuraGlassCard(
        palette: p,
        radius: AuraLayout.dialSize / 2,
        padding: EdgeInsets.zero,
        borderColor: accent.withValues(alpha: 0.50),
        child: kit.hero((context, h) {
          final isStale = h.stale;
          final mainColor = isStale ? textMuted : textWhite;
          return Stack(
            alignment: Alignment.center,
            children: [
              CustomPaint(
                size: const Size(AuraLayout.dialSize, AuraLayout.dialSize),
                painter: _DialArcPainter(
                  fraction: isStale ? 0.0 : h.dial.clamp(0.0, 1.0),
                  activeColor: accent,
                  trackColor: const Color(0xFF283548),
                  tickColor: textMuted.withValues(alpha: 0.45),
                ),
              ),
              Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (h.wordText != null && h.wordText!.isNotEmpty)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                      margin: const EdgeInsets.only(bottom: 6),
                      decoration: BoxDecoration(
                        color: accent.withValues(alpha: 0.22),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        h.wordText!.toUpperCase(),
                        style: TextStyle(
                          color: accent,
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 1.2,
                        ),
                      ),
                    ),
                  Text(
                    h.text,
                    key: const ValueKey('aura-hero'),
                    style: TextStyle(
                      color: mainColor,
                      fontSize: 102,
                      fontWeight: FontWeight.w800,
                      height: 0.95,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    h.unit,
                    style: const TextStyle(
                      color: textMuted,
                      fontSize: 20,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 1.2,
                    ),
                  ),
                ],
              ),
            ],
          );
        }),
      );
    });
  }
}

/// Right Dial: Circular Battery SOC %, Range, and live kW / Regen readout.
class AuraBatteryDial extends StatelessWidget {
  const AuraBatteryDial({super.key, required this.kit});
  final ClusterKit kit;

  @override
  Widget build(BuildContext context) {
    final p = kit.palette;
    const textWhite = Color(0xFFF3F6FA);
    const textMuted = Color(0xFFCBD5E1);

    return kit.battery((context, b) {
      final soc = b.soc;
      final fraction = soc == null ? 0.0 : (soc / 100.0).clamp(0.0, 1.0);
      final ringColor = switch (b.level) {
        Level.critical => p.critical,
        Level.warning => p.warning,
        Level.normal => b.charging ? p.charging : p.eco,
      };
      final textColor = b.seen ? textMuted : textWhite;

      return AuraGlassCard(
        palette: p,
        radius: AuraLayout.dialSize / 2,
        padding: EdgeInsets.zero,
        borderColor: ringColor.withValues(alpha: 0.45),
        child: Stack(
          alignment: Alignment.center,
          children: [
            CustomPaint(
              size: const Size(AuraLayout.dialSize, AuraLayout.dialSize),
              painter: _DialArcPainter(
                fraction: fraction,
                activeColor: ringColor,
                trackColor: const Color(0xFF283548),
                tickColor: textMuted.withValues(alpha: 0.4),
              ),
            ),
            Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  b.charging ? 'CHARGING' : 'BATTERY',
                  style: const TextStyle(
                    color: textMuted,
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.4,
                  ),
                ),
                const SizedBox(height: 4),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    Text(
                      soc == null ? '—' : '$soc',
                      style: TextStyle(
                        color: textColor,
                        fontSize: 80,
                        fontWeight: FontWeight.w800,
                        height: 0.95,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    Text(
                      '%',
                      style: TextStyle(
                        color: ringColor,
                        fontSize: 28,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                kit.range((context, r) {
                  final val = r.value == null ? '—' : '${r.approx ? '~' : ''}${r.value}';
                  final rColor = r.limp ? p.critical : (r.seen ? textMuted : textWhite);
                  return Text(
                    '$val ${r.unit} • ${r.word}',
                    style: TextStyle(
                      color: rColor,
                      fontSize: 20,
                      fontWeight: FontWeight.w600,
                    ),
                  );
                }),
                const SizedBox(height: 4),
                kit.power((context, pw) {
                  final kwColor = pw.regen ? p.eco : (pw.limited ? p.warning : textMuted);
                  final prefix = pw.regen ? 'REGEN ' : '';
                  return Text(
                    '$prefix${pw.kw.toStringAsFixed(1)} kW${pw.limited ? ' (LIM)' : ''}',
                    style: TextStyle(
                      color: kwColor,
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                    ),
                  );
                }),
              ],
            ),
          ],
        ),
      );
    });
  }
}

/// Center Bridge: Drive Mode picker badge + Trip & Odometer stats.
class AuraCenterBridge extends StatelessWidget {
  const AuraCenterBridge({super.key, required this.kit});
  final ClusterKit kit;

  @override
  Widget build(BuildContext context) {
    final p = kit.palette;
    const textWhite = Color(0xFFF3F6FA);
    const textMuted = Color(0xFFCBD5E1);

    return AuraGlassCard(
      palette: p,
      radius: 24,
      padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 18),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          kit.modeBadge((context, m, pickerOpen) {
            final modeColor = m.colorIn(p);
            return Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 16),
              decoration: BoxDecoration(
                color: modeColor.withValues(alpha: pickerOpen ? 0.28 : 0.16),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: modeColor, width: 1.5),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Container(
                    width: 10,
                    height: 10,
                    decoration: BoxDecoration(color: modeColor, shape: BoxShape.circle),
                  ),
                  const SizedBox(width: 10),
                  Text(
                    m.label.toUpperCase(),
                    style: const TextStyle(
                      color: textWhite,
                      fontSize: 22,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 1.6,
                    ),
                  ),
                ],
              ),
            );
          }),
          kit.ride((context, r) {
            return Column(
              children: [
                kit.tripReset((context, atStop) {
                  return Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text('TRIP', style: TextStyle(color: textMuted, fontSize: 20, fontWeight: FontWeight.w700)),
                      Row(
                        children: [
                          Text(
                            '${r.trip} ${r.distanceUnit}',
                            style: const TextStyle(color: textWhite, fontSize: 20, fontWeight: FontWeight.w700),
                          ),
                          if (atStop) ...[
                            const SizedBox(width: 6),
                            const Icon(Icons.refresh_rounded, size: 18, color: textMuted),
                          ],
                        ],
                      ),
                    ],
                  );
                }),
                const SizedBox(height: 10),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text('ODO', style: TextStyle(color: textMuted, fontSize: 20, fontWeight: FontWeight.w700)),
                    Text(
                      r.odo == null ? '—' : '${r.odo} ${r.distanceUnit}',
                      style: TextStyle(
                        color: r.odoSeen ? textMuted : textWhite,
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ],
            );
          }),
          kit.clock((context, time) {
            return Text(
              time,
              style: const TextStyle(
                color: textMuted,
                fontSize: 20,
                fontWeight: FontWeight.w600,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            );
          }),
        ],
      ),
    );
  }
}

/// Top full-width Power / Regen bar that fades out when an alert banner appears.
class AuraPowerBar extends StatelessWidget {
  const AuraPowerBar({super.key, required this.kit});
  final ClusterKit kit;

  @override
  Widget build(BuildContext context) {
    const textMuted = Color(0xFFCBD5E1);
    return kit.alertShift((context, shift) {
      return AnimatedOpacity(
        opacity: shift > 0 ? 0.0 : 1.0,
        duration: const Duration(milliseconds: 150),
        child: kit.look((context, p, accent) {
          return AuraGlassCard(
            palette: p,
            radius: 14,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            child: kit.power((context, pw) {
              final frac = pw.fraction.clamp(-1.0, 1.0);
              final barColor = pw.regen ? p.eco : accent;
              return Row(
                children: [
                  Text(
                    pw.regen ? 'REGEN' : 'POWER',
                    style: const TextStyle(color: textMuted, fontSize: 20, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child: LinearProgressIndicator(
                        value: frac.abs(),
                        minHeight: 10,
                        backgroundColor: const Color(0xFF283548),
                        valueColor: AlwaysStoppedAnimation<Color>(barColor),
                      ),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Text(
                    '${pw.kw.toStringAsFixed(1)} kW',
                    style: TextStyle(
                      color: barColor,
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              );
            }),
          );
        }),
      );
    });
  }
}

/// Bottom Feature-Rich Bar: Media Player + Quick Shortcuts + Apps + Trunk.
class AuraBottomBar extends StatelessWidget {
  const AuraBottomBar({super.key, required this.kit});
  final ClusterKit kit;

  @override
  Widget build(BuildContext context) {
    const textWhite = Color(0xFFF3F6FA);
    const textMuted = Color(0xFFCBD5E1);

    return kit.look((context, p, accent) {
      final ctrlStyle = ControlStyle(
        fill: const Color(0xFF1E293B),
        foreground: textWhite,
        radius: 14,
        border: textMuted.withValues(alpha: 0.30),
        labelSize: 20,
      );
      final primaryStyle = ControlStyle(
        fill: accent,
        foreground: const Color(0xFF060A10),
        radius: 14,
        labelSize: 20,
      );

      return AuraGlassCard(
        palette: p,
        radius: 22,
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
        child: Row(
          children: [
            Expanded(
              child: kit.media((context, m) {
                return Row(
                  children: [
                    Icon(
                      m.hasTrack ? Icons.music_note_rounded : Icons.headphones_rounded,
                      color: accent,
                      size: 28,
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            m.hasTrack ? m.title : 'No Media Playing',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: textWhite, fontSize: 20, fontWeight: FontWeight.w700),
                          ),
                          if (m.subtitle.isNotEmpty)
                            Text(
                              m.subtitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: textMuted, fontSize: 20),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    kit.mediaTransport(keySize: 52, style: ctrlStyle, primary: primaryStyle),
                  ],
                );
              }),
            ),
            const SizedBox(width: 20),
            kit.shortcutKey(
              (context, key) => key == null
                  ? const SizedBox.shrink()
                  : Padding(
                      padding: const EdgeInsets.only(right: 12),
                      child: key,
                    ),
              size: const Size(144, 56),
              style: ctrlStyle,
            ),
            kit.trunkKey(size: const Size(128, 56), style: ctrlStyle),
            const SizedBox(width: 12),
            kit.appsKey(size: const Size(128, 56), style: primaryStyle),
          ],
        ),
      );
    });
  }
}

class _DialArcPainter extends CustomPainter {
  _DialArcPainter({
    required this.fraction,
    required this.activeColor,
    required this.trackColor,
    required this.tickColor,
  });

  final double fraction;
  final Color activeColor;
  final Color trackColor;
  final Color tickColor;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = (size.shortestSide / 2) - 22;
    const startAngle = 0.75 * math.pi;
    const sweepAngle = 1.5 * math.pi;

    final trackPaint = Paint()
      ..color = trackColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 14
      ..strokeCap = StrokeCap.round;

    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      startAngle,
      sweepAngle,
      false,
      trackPaint,
    );

    if (fraction > 0) {
      final activePaint = Paint()
        ..color = activeColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 14
        ..strokeCap = StrokeCap.round;

      canvas.drawArc(
        Rect.fromCircle(center: center, radius: radius),
        startAngle,
        sweepAngle * fraction.clamp(0.0, 1.0),
        false,
        activePaint,
      );
    }

    final tickPaint = Paint()
      ..color = tickColor
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;

    const tickCount = 24;
    for (var i = 0; i <= tickCount; i++) {
      final t = i / tickCount;
      final angle = startAngle + sweepAngle * t;
      final outer = radius - 14;
      final inner = i % 4 == 0 ? outer - 12 : outer - 6;
      canvas.drawLine(
        Offset(center.dx + math.cos(angle) * inner, center.dy + math.sin(angle) * inner),
        Offset(center.dx + math.cos(angle) * outer, center.dy + math.sin(angle) * outer),
        tickPaint,
      );
    }
  }

  @override
  bool shouldRepaint(_DialArcPainter old) =>
      old.fraction != fraction ||
      old.activeColor != activeColor ||
      old.trackColor != trackColor ||
      old.tickColor != tickColor;
}

/// Settings -> Display preview card (190x114 proportions).
class AuraPreview extends CustomPainter {
  const AuraPreview(this.p);
  final DashPalette p;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 190.0);

    final ringPaint = Paint()
      ..color = p.slate
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4;
    final activePaint = Paint()
      ..color = p.brand ?? p.sport
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round;

    const leftCenter = Offset(42, 52);
    canvas.drawCircle(leftCenter, 24, ringPaint);
    canvas.drawArc(
      Rect.fromCircle(center: leftCenter, radius: 24),
      0.75 * math.pi,
      1.0 * math.pi,
      false,
      activePaint,
    );

    const rightCenter = Offset(148, 52);
    canvas.drawCircle(rightCenter, 24, ringPaint);
    canvas.drawArc(
      Rect.fromCircle(center: rightCenter, radius: 24),
      0.75 * math.pi,
      1.15 * math.pi,
      false,
      activePaint..color = p.eco,
    );

    final cardPaint = Paint()..color = p.inkLift;
    canvas.drawRRect(
      RRect.fromRectAndRadius(const Rect.fromLTWH(74, 34, 42, 36), const Radius.circular(6)),
      cardPaint,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(const Rect.fromLTWH(16, 86, 158, 16), const Radius.circular(5)),
      cardPaint,
    );

    canvas.restore();
  }

  @override
  bool shouldRepaint(AuraPreview old) => old.p != p;
}
