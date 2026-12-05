import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../engine/theme_api.dart';

abstract final class PandaLayout {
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

/// Renders the bundled Panda bamboo-night wallpaper with a cinematic radial
/// vignette so the glowing bamboo-green dials and white typography pop.
class PandaBackgroundLayer extends StatelessWidget {
  const PandaBackgroundLayer({
    super.key,
    required this.palette,
    this.forLockScreen = false,
  });

  final DashPalette palette;
  final bool forLockScreen;

  @override
  Widget build(BuildContext context) {
    final asset = forLockScreen
        ? 'assets/themes/panda/panda_lock_bg.jpg'
        : 'assets/themes/panda/panda_dash_bg.jpg';

    return Stack(
      fit: StackFit.expand,
      children: [
        Image.asset(
          asset,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => ColoredBox(color: palette.ink),
        ),
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: RadialGradient(
              center: Alignment.center,
              radius: 1.05,
              colors: [
                const Color(0xFF040806).withValues(alpha: 0.14),
                const Color(0xFF040806).withValues(alpha: 0.42),
                const Color(0xFF030605).withValues(alpha: 0.65),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// Lush frosted emerald-obsidian glass card with subtle glowing border.
class PandaCard extends StatelessWidget {
  const PandaCard({
    super.key,
    required this.palette,
    required this.child,
    this.radius = 28.0,
    this.padding = const EdgeInsets.all(16),
    this.borderColor,
    this.glowColor,
  });

  final DashPalette palette;
  final Widget child;
  final double radius;
  final EdgeInsetsGeometry padding;
  final Color? borderColor;
  final Color? glowColor;

  @override
  Widget build(BuildContext context) {
    final border = borderColor ?? const Color(0xFF4ADE80).withValues(alpha: 0.45);
    final glow = glowColor ?? const Color(0xFF22C55E).withValues(alpha: 0.16);

    return Container(
      padding: padding,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            const Color(0xFF0F1914).withValues(alpha: 0.78),
            const Color(0xFF070C0A).withValues(alpha: 0.84),
          ],
        ),
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: border, width: 1.6),
        boxShadow: [
          BoxShadow(color: glow, blurRadius: 24, spreadRadius: 1),
          BoxShadow(color: const Color(0xFF000000).withValues(alpha: 0.45), blurRadius: 16, offset: const Offset(0, 8)),
        ],
      ),
      child: child,
    );
  }
}

/// Left Dial: Glowing Panda-eared circular Speedometer with inner ear accents,
/// bamboo tick ring, and glowing arc tip.
class PandaSpeedDial extends StatelessWidget {
  const PandaSpeedDial({super.key, required this.kit});
  final ClusterKit kit;

  @override
  Widget build(BuildContext context) {
    return kit.look((context, p, accent) {
      return kit.hero((context, h) {
        final isStale = h.stale;
        const textWhite = Color(0xFFF8FAFC);
        const textMuted = Color(0xFFCBD5CE);
        final mainColor = isStale ? textMuted : textWhite;

        return Stack(
          alignment: Alignment.center,
          clipBehavior: Clip.none,
          children: [
            CustomPaint(
              size: const Size(PandaLayout.dialSize, PandaLayout.dialSize),
              painter: _PandaEarDialPainter(
                fraction: isStale ? 0.0 : h.dial.clamp(0.0, 1.0),
                activeColor: accent,
                secondaryColor: const Color(0xFF4ADE80),
                earColor: const Color(0xFF101915),
                innerEarColor: const Color(0xFFF9A8D4).withValues(alpha: 0.28),
                trackColor: const Color(0xFF1F2D27),
              ),
            ),
            Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (h.wordText != null && h.wordText!.isNotEmpty)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
                    margin: const EdgeInsets.only(bottom: 8),
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: 0.20),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: accent.withValues(alpha: 0.55)),
                    ),
                    child: Text(
                      h.wordText!.toUpperCase(),
                      style: TextStyle(
                        color: accent,
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 1.4,
                      ),
                    ),
                  ),
                Text(
                  h.text,
                  key: const ValueKey('panda-hero'),
                  style: TextStyle(
                    color: mainColor,
                    fontSize: 104,
                    fontWeight: FontWeight.w800,
                    height: 0.92,
                    fontFeatures: const [FontFeature.tabularFigures()],
                    shadows: [
                      Shadow(color: accent.withValues(alpha: 0.35), blurRadius: 22),
                    ],
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  h.unit,
                  style: const TextStyle(
                    color: textMuted,
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.6,
                  ),
                ),
              ],
            ),
          ],
        );
      });
    });
  }
}

/// Right Dial: Glowing Panda-eared circular Battery & Range dial.
class PandaBatteryDial extends StatelessWidget {
  const PandaBatteryDial({super.key, required this.kit});
  final ClusterKit kit;

  @override
  Widget build(BuildContext context) {
    final p = kit.palette;
    const textWhite = Color(0xFFF8FAFC);
    const textMuted = Color(0xFFCBD5CE);

    return kit.battery((context, b) {
      final soc = b.soc;
      final fraction = soc == null ? 0.0 : (soc / 100.0).clamp(0.0, 1.0);
      final ringColor = switch (b.level) {
        Level.critical => p.critical,
        Level.warning => p.warning,
        Level.normal => b.charging ? p.charging : const Color(0xFF4ADE80),
      };

      return Stack(
        alignment: Alignment.center,
        clipBehavior: Clip.none,
        children: [
          CustomPaint(
            size: const Size(PandaLayout.dialSize, PandaLayout.dialSize),
            painter: _PandaEarDialPainter(
              fraction: fraction,
              activeColor: ringColor,
              secondaryColor: const Color(0xFF2DD4BF),
              earColor: const Color(0xFF101915),
              innerEarColor: const Color(0xFF4ADE80).withValues(alpha: 0.25),
              trackColor: const Color(0xFF1F2D27),
            ),
          ),
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    b.charging ? Icons.bolt_rounded : Icons.eco_rounded,
                    size: 18,
                    color: ringColor,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    b.charging ? 'CHARGING' : 'BAMBOO CELL',
                    style: const TextStyle(
                      color: textMuted,
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.2,
                    ),
                  ),
                ],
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
                      color: b.seen ? textMuted : textWhite,
                      fontSize: 86,
                      fontWeight: FontWeight.w800,
                      height: 0.94,
                      fontFeatures: const [FontFeature.tabularFigures()],
                      shadows: [
                        Shadow(color: ringColor.withValues(alpha: 0.35), blurRadius: 20),
                      ],
                    ),
                  ),
                  Text(
                    '%',
                    style: TextStyle(
                      color: ringColor,
                      fontSize: 30,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              kit.range((context, r) {
                final val = r.value == null ? '—' : '${r.approx ? '~' : ''}${r.value}';
                final rColor = r.limp ? p.critical : (r.seen ? textMuted : textWhite);
                return Text(
                  '$val ${r.unit} • ${r.word}',
                  style: TextStyle(color: rColor, fontSize: 20, fontWeight: FontWeight.w700),
                );
              }),
              const SizedBox(height: 6),
              kit.power((context, pw) {
                final kwColor = pw.regen ? const Color(0xFF4ADE80) : (pw.limited ? p.warning : textMuted);
                return Text(
                  '${pw.regen ? 'REGEN ' : ''}${pw.kw.toStringAsFixed(1)} kW',
                  style: TextStyle(color: kwColor, fontSize: 20, fontWeight: FontWeight.w700),
                );
              }),
            ],
          ),
        ],
      );
    });
  }
}

/// Center Bridge: Expressive Vector Panda Mascot + Glowing Mode Pill + Stats.
class PandaCenterBridge extends StatelessWidget {
  const PandaCenterBridge({super.key, required this.kit});
  final ClusterKit kit;

  @override
  Widget build(BuildContext context) {
    final p = kit.palette;
    const textWhite = Color(0xFFF8FAFC);
    const textMuted = Color(0xFFCBD5CE);

    return PandaCard(
      palette: p,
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
                gradient: LinearGradient(
                  colors: [
                    modeColor.withValues(alpha: pickerOpen ? 0.36 : 0.24),
                    modeColor.withValues(alpha: 0.08),
                  ],
                ),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: modeColor.withValues(alpha: 0.85), width: 1.6),
                boxShadow: [
                  BoxShadow(color: modeColor.withValues(alpha: 0.25), blurRadius: 16),
                ],
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const CustomPaint(
                    size: Size(34, 30),
                    painter: PandaFacePainter(),
                  ),
                  const SizedBox(width: 12),
                  Text(
                    m.label.toUpperCase(),
                    style: const TextStyle(
                      color: textWhite,
                      fontSize: 22,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 1.8,
                    ),
                  ),
                ],
              ),
            );
          }),
          kit.ride((context, r) {
            return Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: BoxDecoration(
                color: const Color(0xFF14201A).withValues(alpha: 0.65),
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: const Color(0xFF4ADE80).withValues(alpha: 0.20)),
              ),
              child: Column(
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
                              style: const TextStyle(color: textWhite, fontSize: 20, fontWeight: FontWeight.w800),
                            ),
                            if (atStop) ...[
                              const SizedBox(width: 6),
                              const Icon(Icons.refresh_rounded, size: 18, color: Color(0xFF4ADE80)),
                            ],
                          ],
                        ),
                      ],
                    );
                  }),
                  Divider(color: const Color(0xFF4ADE80).withValues(alpha: 0.16), height: 18),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text('ODO', style: TextStyle(color: textMuted, fontSize: 20, fontWeight: FontWeight.w700)),
                      Text(
                        r.odo == null ? '—' : '${r.odo} ${r.distanceUnit}',
                        style: TextStyle(
                          color: r.odoSeen ? textMuted : textWhite,
                          fontSize: 20,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            );
          }),
          kit.clock((context, time) {
            return Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(Icons.nights_stay_rounded, size: 16, color: Color(0xFF4ADE80)),
                const SizedBox(width: 8),
                Text(
                  time,
                  style: const TextStyle(
                    color: textWhite,
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            );
          }),
        ],
      ),
    );
  }
}

/// Top Bamboo-Joint Glowing Power & Regen Bar.
class PandaPowerBar extends StatelessWidget {
  const PandaPowerBar({super.key, required this.kit});
  final ClusterKit kit;

  @override
  Widget build(BuildContext context) {
    const textMuted = Color(0xFFCBD5CE);
    return kit.alertShift((context, shift) {
      return AnimatedOpacity(
        opacity: shift > 0 ? 0.0 : 1.0,
        duration: const Duration(milliseconds: 150),
        child: kit.look((context, p, accent) {
          return PandaCard(
            palette: p,
            radius: 18,
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 6),
            borderColor: accent.withValues(alpha: 0.45),
            glowColor: accent.withValues(alpha: 0.14),
            child: kit.power((context, pw) {
              final frac = pw.fraction.abs().clamp(0.0, 1.0);
              final barColor = pw.regen ? const Color(0xFF4ADE80) : accent;
              const segments = 22;
              final lit = (frac * segments).ceil();
              return Row(
                children: [
                  Text(
                    pw.regen ? 'REGEN' : 'BAMBOO PWR',
                    style: const TextStyle(color: textMuted, fontSize: 20, fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Row(
                      children: [
                        for (var i = 0; i < segments; i++) ...[
                          Expanded(
                            child: Container(
                              height: 13,
                              decoration: BoxDecoration(
                                gradient: i < lit
                                    ? LinearGradient(
                                        colors: [barColor, Color.lerp(barColor, const Color(0xFFFFFFFF), 0.35)!],
                                      )
                                    : null,
                                color: i < lit ? null : const Color(0xFF1F2D27),
                                borderRadius: BorderRadius.circular(5),
                                boxShadow: i < lit
                                    ? [BoxShadow(color: barColor.withValues(alpha: 0.45), blurRadius: 8)]
                                    : null,
                              ),
                            ),
                          ),
                          if (i < segments - 1) const SizedBox(width: 4),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: 14),
                  Text(
                    '${pw.kw.toStringAsFixed(1)} kW',
                    style: TextStyle(
                      color: barColor,
                      fontSize: 20,
                      fontWeight: FontWeight.w800,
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

/// Bottom Dock: Media Player + Shortcut + Trunk + Apps.
class PandaBottomBar extends StatelessWidget {
  const PandaBottomBar({super.key, required this.kit});
  final ClusterKit kit;

  @override
  Widget build(BuildContext context) {
    const textWhite = Color(0xFFF8FAFC);
    const textMuted = Color(0xFFCBD5CE);

    return kit.look((context, p, accent) {
      final ctrlStyle = ControlStyle(
        fill: const Color(0xFF17241E),
        foreground: textWhite,
        radius: 16,
        border: const Color(0xFF4ADE80).withValues(alpha: 0.40),
        labelSize: 20,
      );
      const primaryStyle = ControlStyle(
        fill: Color(0xFF4ADE80),
        foreground: Color(0xFF06120B),
        radius: 16,
        labelSize: 20,
      );

      return PandaCard(
        palette: p,
        radius: 26,
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
        child: Row(
          children: [
            Expanded(
              child: kit.media((context, m) {
                return Row(
                  children: [
                    Container(
                      width: 46,
                      height: 46,
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          colors: [Color(0xFF22C55E), Color(0xFF10B981)],
                        ),
                        borderRadius: BorderRadius.circular(14),
                        boxShadow: [
                          BoxShadow(color: const Color(0xFF4ADE80).withValues(alpha: 0.35), blurRadius: 12),
                        ],
                      ),
                      child: Icon(
                        m.hasTrack ? Icons.music_note_rounded : Icons.headphones_rounded,
                        color: const Color(0xFF05110A),
                        size: 26,
                      ),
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
                            style: const TextStyle(color: textWhite, fontSize: 20, fontWeight: FontWeight.w800),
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
            const SizedBox(width: 18),
            kit.shortcutKey(
              (context, key) => key == null
                  ? const SizedBox.shrink()
                  : Padding(padding: const EdgeInsets.only(right: 12), child: key),
              size: const Size(140, 56),
              style: ctrlStyle,
            ),
            kit.trunkKey(size: const Size(124, 56), style: ctrlStyle),
            const SizedBox(width: 12),
            kit.appsKey(size: const Size(124, 56), style: primaryStyle),
          ],
        ),
      );
    });
  }
}

class _PandaEarDialPainter extends CustomPainter {
  _PandaEarDialPainter({
    required this.fraction,
    required this.activeColor,
    required this.secondaryColor,
    required this.earColor,
    required this.innerEarColor,
    required this.trackColor,
  });

  final double fraction;
  final Color activeColor;
  final Color secondaryColor;
  final Color earColor;
  final Color innerEarColor;
  final Color trackColor;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = (size.shortestSide / 2) - 24;

    // Outer ambient glow
    final ambientGlow = Paint()
      ..color = activeColor.withValues(alpha: 0.22)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 24);
    canvas.drawCircle(center, radius + 8, ambientGlow);

    // Cute rounded Panda ears with soft inner-ear tint
    final earPaint = Paint()..color = earColor;
    final innerEarPaint = Paint()..color = innerEarColor;
    final earBorder = Paint()
      ..color = activeColor.withValues(alpha: 0.65)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;

    final leftEar = Offset(center.dx - radius * 0.68, center.dy - radius * 0.68);
    final rightEar = Offset(center.dx + radius * 0.68, center.dy - radius * 0.68);
    for (final ear in [leftEar, rightEar]) {
      canvas.drawCircle(ear, 40, earPaint);
      canvas.drawCircle(ear, 21, innerEarPaint);
      canvas.drawCircle(ear, 40, earBorder);
    }

    // Translucent dark Panda face backing with subtle rim
    final facePaint = Paint()..color = const Color(0xFF0A120E).withValues(alpha: 0.80);
    final faceBorder = Paint()
      ..color = activeColor.withValues(alpha: 0.35)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    canvas.drawCircle(center, radius + 12, facePaint);
    canvas.drawCircle(center, radius + 12, faceBorder);

    // Track & tick marks
    const startAngle = 0.75 * math.pi;
    const sweepAngle = 1.5 * math.pi;
    final arcRadius = radius - 6;

    final tickPaint = Paint()
      ..color = const Color(0xFF94A39B).withValues(alpha: 0.38)
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;

    const tickCount = 24;
    for (var i = 0; i <= tickCount; i++) {
      final t = i / tickCount;
      final angle = startAngle + sweepAngle * t;
      final outer = arcRadius - 14;
      final inner = i % 4 == 0 ? outer - 11 : outer - 5;
      canvas.drawLine(
        Offset(center.dx + math.cos(angle) * inner, center.dy + math.sin(angle) * inner),
        Offset(center.dx + math.cos(angle) * outer, center.dy + math.sin(angle) * outer),
        tickPaint,
      );
    }

    final trackPaint = Paint()
      ..color = trackColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 14
      ..strokeCap = StrokeCap.round;

    canvas.drawArc(
      Rect.fromCircle(center: center, radius: arcRadius),
      startAngle,
      sweepAngle,
      false,
      trackPaint,
    );

    if (fraction > 0) {
      final f = fraction.clamp(0.0, 1.0);
      final sweep = sweepAngle * f;
      final glowArc = Paint()
        ..color = activeColor.withValues(alpha: 0.45)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 18
        ..strokeCap = StrokeCap.round
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 10);

      final activePaint = Paint()
        ..shader = SweepGradient(
          startAngle: startAngle,
          endAngle: startAngle + sweepAngle,
          colors: [secondaryColor, activeColor],
          tileMode: TileMode.clamp,
        ).createShader(Rect.fromCircle(center: center, radius: arcRadius))
        ..style = PaintingStyle.stroke
        ..strokeWidth = 14
        ..strokeCap = StrokeCap.round;

      canvas.drawArc(Rect.fromCircle(center: center, radius: arcRadius), startAngle, sweep, false, glowArc);
      canvas.drawArc(Rect.fromCircle(center: center, radius: arcRadius), startAngle, sweep, false, activePaint);

      // Glowing tip dot at end of arc
      final tipAngle = startAngle + sweep;
      final tip = Offset(
        center.dx + math.cos(tipAngle) * arcRadius,
        center.dy + math.sin(tipAngle) * arcRadius,
      );
      canvas.drawCircle(tip, 10, Paint()..color = activeColor.withValues(alpha: 0.5)..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8));
      canvas.drawCircle(tip, 6, Paint()..color = const Color(0xFFFFFFFF));
    }
  }

  @override
  bool shouldRepaint(_PandaEarDialPainter old) =>
      old.fraction != fraction ||
      old.activeColor != activeColor ||
      old.secondaryColor != secondaryColor ||
      old.earColor != earColor ||
      old.trackColor != trackColor;
}

/// Expressive Vector Panda Face with rosy cheeks, sparkling eyes, and bamboo leaf.
class PandaFacePainter extends CustomPainter {
  const PandaFacePainter();

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final black = Paint()..color = const Color(0xFF0E1512);
    final white = Paint()..color = const Color(0xFFF8FAFC);
    final cheek = Paint()..color = const Color(0xFFF472B6).withValues(alpha: 0.55);
    final leaf = Paint()..color = const Color(0xFF4ADE80);

    // Ears
    canvas.drawCircle(Offset(w * 0.21, h * 0.23), w * 0.16, black);
    canvas.drawCircle(Offset(w * 0.79, h * 0.23), w * 0.16, black);
    // Bamboo leaf accent near right ear
    canvas.save();
    canvas.translate(w * 0.86, h * 0.14);
    canvas.rotate(0.5);
    canvas.drawOval(Rect.fromCenter(center: Offset.zero, width: w * 0.20, height: h * 0.10), leaf);
    canvas.restore();
    // Head
    canvas.drawOval(Rect.fromLTWH(w * 0.11, h * 0.16, w * 0.78, h * 0.76), white);
    // Eye patches
    canvas.drawOval(Rect.fromLTWH(w * 0.23, h * 0.39, w * 0.19, h * 0.23), black);
    canvas.drawOval(Rect.fromLTWH(w * 0.58, h * 0.39, w * 0.19, h * 0.23), black);
    // Sparkling eyes
    canvas.drawCircle(Offset(w * 0.33, h * 0.48), w * 0.04, white);
    canvas.drawCircle(Offset(w * 0.67, h * 0.48), w * 0.04, white);
    // Rosy cheeks
    canvas.drawOval(Rect.fromLTWH(w * 0.17, h * 0.62, w * 0.12, h * 0.08), cheek);
    canvas.drawOval(Rect.fromLTWH(w * 0.71, h * 0.62, w * 0.12, h * 0.08), cheek);
    // Cute nose
    canvas.drawOval(Rect.fromLTWH(w * 0.43, h * 0.64, w * 0.14, h * 0.09), black);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// Settings -> Display preview card (190x114 proportions).
class PandaPreview extends CustomPainter {
  const PandaPreview(this.p);
  final DashPalette p;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 190.0);

    final earPaint = Paint()..color = p.slate;
    final ringPaint = Paint()
      ..color = p.slate
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4;
    final activePaint = Paint()
      ..color = p.eco
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round;

    for (final cx in [42.0, 148.0]) {
      canvas.drawCircle(Offset(cx - 17, 35), 8, earPaint);
      canvas.drawCircle(Offset(cx + 17, 35), 8, earPaint);
      canvas.drawCircle(Offset(cx, 52), 23, ringPaint);
      canvas.drawArc(
        Rect.fromCircle(center: Offset(cx, 52), radius: 23),
        0.75 * math.pi,
        1.15 * math.pi,
        false,
        activePaint,
      );
    }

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
  bool shouldRepaint(PandaPreview old) => old.p != p;
}
