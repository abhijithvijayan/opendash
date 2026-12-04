import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/custom_background.dart';
import '../engine/theme_api.dart';

/// Layout constants on OpenDash's 1280x768 design canvas.
abstract final class AuraLayout {
  static const double margin = 36.0;
  static const double powerBarTop = 84.0;
  static const double powerBarHeight = 36.0;

  static const double dialSize = 372.0;
  static const double dialTop = 148.0;
  static const double leftDialLeft = 48.0;
  static const double rightDialLeft = 860.0;

  static const double bridgeLeft = 448.0;
  static const double bridgeWidth = 384.0;
  static const double bridgeTop = 184.0;
  static const double bridgeHeight = 300.0;

  static const double bottomBarTop = 556.0;
  static const double bottomBarHeight = 112.0;
  static const double bottomBarWidth = 1184.0;
}

/// When a custom background image is active, switches Aura's own dials,
/// cards, and lock clock to crisp white text over dark translucent glass so
/// the wallpaper stays vivid in both Light and Dark modes.
DashPalette effectiveAuraPalette(
  DashPalette p,
  CustomBackgroundState bg, {
  bool forLockScreen = false,
}) {
  final hasImg = forLockScreen ? (bg.effectiveLockImagePath != null) : bg.hasImage;
  if (!hasImg) return p;

  final adaptive = forLockScreen ? bg.effectiveLockAdaptive : bg.adaptive;
  return DashPalette(
    name: p.name,
    ink: p.ink,
    inkLift: const Color(0xFF090E17),
    bone: const Color(0xFFF3F6FA),
    ash: const Color(0xFFCBD5E1),
    slate: const Color(0xFF334155),
    eco: p.eco,
    normal: p.normal,
    sport: p.sport,
    hyper: p.hyper,
    charging: p.charging,
    parked: p.parked,
    critical: p.critical,
    warning: p.warning,
    brand: adaptive?.accent ?? p.brand,
  );
}

/// Renders the rider's custom background image (with adaptive scrim) when
/// configured, or falls back to a subtle radial gradient on the palette's ink.
class AuraBackgroundLayer extends ConsumerWidget {
  const AuraBackgroundLayer({
    super.key,
    required this.palette,
    this.forLockScreen = false,
  });

  final DashPalette palette;
  final bool forLockScreen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bg = ref.watch(customBackgroundProvider);
    final path = forLockScreen ? bg.effectiveLockImagePath : bg.imagePath;
    final presetBytes = CustomBackgroundNotifier.presetBytesFor(path);
    final isUrl = path != null &&
        (path.startsWith('http://') || path.startsWith('https://') || path.startsWith('data:image/'));
    final isLocalFile = !kIsWeb && path != null && path.isNotEmpty && !isUrl && presetBytes == null && File(path).existsSync();

    if (presetBytes == null && !isUrl && !isLocalFile) {
      return Container(
        decoration: BoxDecoration(
          gradient: RadialGradient(
            center: const Alignment(0, -0.15),
            radius: 1.15,
            colors: [palette.inkLift, palette.ink],
          ),
        ),
      );
    }

    final adaptive = forLockScreen ? bg.effectiveLockAdaptive : bg.adaptive;
    final tintBase = adaptive?.scrimTint ?? const Color(0xFF070A10);
    final overlayColor = tintBase.withValues(
      alpha: (bg.scrimOpacity * 0.32).clamp(0.12, 0.40),
    );

    final Widget imageWidget = presetBytes != null
        ? Image.memory(
            presetBytes,
            fit: BoxFit.cover,
            gaplessPlayback: true,
            errorBuilder: (_, _, _) => ColoredBox(color: palette.ink),
          )
        : isUrl
            ? Image.network(
                path,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => ColoredBox(color: palette.ink),
              )
            : Image.file(
                File(path!),
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => ColoredBox(color: palette.ink),
              );

    return Stack(
      fit: StackFit.expand,
      children: [
        imageWidget,
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                overlayColor,
                overlayColor.withValues(alpha: (overlayColor.a * 0.7).clamp(0.1, 0.5)),
                overlayColor,
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// Translucent scrim card that adapts its tint and border to the active
/// background image so gauges and text always remain legible.
class AuraGlassCard extends ConsumerWidget {
  const AuraGlassCard({
    super.key,
    required this.palette,
    required this.child,
    this.radius = 24.0,
    this.padding = const EdgeInsets.all(16),
    this.borderColor,
    this.forLockScreen = false,
    this.matchPalettePolarity = false,
  });

  final DashPalette palette;
  final Widget child;
  final double radius;
  final EdgeInsetsGeometry padding;
  final Color? borderColor;
  final bool forLockScreen;
  final bool matchPalettePolarity;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bg = ref.watch(customBackgroundProvider);
    final adaptive = forLockScreen ? bg.effectiveLockAdaptive : bg.adaptive;
    final hasImg = forLockScreen ? (bg.effectiveLockImagePath != null) : bg.hasImage;
    final darkGlass = adaptive != null
        ? Color.lerp(const Color(0xFF090E17), adaptive.accent, 0.12)!
        : const Color(0xFF090E17);
    final baseSurface = hasImg
        ? (matchPalettePolarity ? palette.inkLift : darkGlass)
        : palette.inkLift;
    final alpha = hasImg
        ? (matchPalettePolarity ? 0.86 : (bg.scrimOpacity * 0.82).clamp(0.35, 0.85))
        : 0.92;
    final effectiveBorder = borderColor ??
        ((hasImg && adaptive != null) ? adaptive.accent.withValues(alpha: 0.50) : palette.slate);

    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: baseSurface.withValues(alpha: alpha),
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: effectiveBorder.withValues(alpha: 0.85), width: 1.5),
      ),
      child: child,
    );
  }
}

/// Left Dial: Circular Speedometer with drive-mode accent arc.
class AuraSpeedDial extends ConsumerWidget {
  const AuraSpeedDial({super.key, required this.kit});
  final ClusterKit kit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bg = ref.watch(customBackgroundProvider);
    return kit.look((context, baseP, accent) {
      final p = effectiveAuraPalette(baseP, bg);
      return AuraGlassCard(
        palette: p,
        radius: AuraLayout.dialSize / 2,
        padding: EdgeInsets.zero,
        borderColor: accent.withValues(alpha: 0.45),
        child: kit.hero((context, h) {
          final isStale = h.stale;
          final mainColor = isStale ? p.ash : p.bone;
          return Stack(
            alignment: Alignment.center,
            children: [
              CustomPaint(
                size: const Size(AuraLayout.dialSize, AuraLayout.dialSize),
                painter: _DialArcPainter(
                  fraction: isStale ? 0.0 : h.dial.clamp(0.0, 1.0),
                  activeColor: accent,
                  trackColor: p.slate,
                  tickColor: p.ash.withValues(alpha: 0.55),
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
                        color: accent.withValues(alpha: 0.18),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        h.wordText!.toUpperCase(),
                        style: TextStyle(
                          color: accent,
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 1.4,
                        ),
                      ),
                    ),
                  Text(
                    h.text,
                    style: TextStyle(
                      color: mainColor,
                      fontSize: 108,
                      fontWeight: FontWeight.w800,
                      height: 0.95,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    h.unit,
                    style: TextStyle(
                      color: p.ash,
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
class AuraBatteryDial extends ConsumerWidget {
  const AuraBatteryDial({super.key, required this.kit});
  final ClusterKit kit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = effectiveAuraPalette(kit.palette, ref.watch(customBackgroundProvider));
    return kit.battery((context, b) {
      final soc = b.soc;
      final fraction = soc == null ? 0.0 : (soc / 100.0).clamp(0.0, 1.0);
      final ringColor = switch (b.level) {
        Level.critical => p.critical,
        Level.warning => p.warning,
        Level.normal => b.charging ? p.charging : p.eco,
      };
      final textColor = b.seen ? p.ash : p.bone;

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
                trackColor: p.slate,
                tickColor: p.ash.withValues(alpha: 0.4),
              ),
            ),
            Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  b.charging ? 'CHARGING' : 'BATTERY',
                  style: TextStyle(
                    color: p.ash,
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.5,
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
                        fontSize: 84,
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
                const SizedBox(height: 8),
                kit.range((context, r) {
                  final val = r.value == null ? '—' : '${r.approx ? '~' : ''}${r.value}';
                  final rColor = r.limp ? p.critical : (r.seen ? p.ash : p.bone);
                  return Text(
                    '$val ${r.unit}  •  ${r.word}',
                    style: TextStyle(
                      color: rColor,
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                    ),
                  );
                }),
                const SizedBox(height: 6),
                kit.power((context, pw) {
                  final kwColor = pw.regen ? p.eco : (pw.limited ? p.warning : p.ash);
                  final prefix = pw.regen ? 'REGEN ' : '';
                  return Text(
                    '$prefix${pw.kw.toStringAsFixed(1)} kW${pw.limited ? ' (LIM)' : ''}',
                    style: TextStyle(
                      color: kwColor,
                      fontSize: 15,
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
class AuraCenterBridge extends ConsumerWidget {
  const AuraCenterBridge({super.key, required this.kit});
  final ClusterKit kit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = effectiveAuraPalette(kit.palette, ref.watch(customBackgroundProvider));
    return AuraGlassCard(
      palette: p,
      radius: 24,
      padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 20),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          kit.modeBadge((context, m, pickerOpen) {
            final modeColor = m.colorIn(p);
            return Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 16),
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
                    style: TextStyle(
                      color: p.bone,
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
                      Text('TRIP', style: TextStyle(color: p.ash, fontSize: 14, fontWeight: FontWeight.w700)),
                      Row(
                        children: [
                          Text(
                            '${r.trip} ${r.distanceUnit}',
                            style: TextStyle(color: p.bone, fontSize: 20, fontWeight: FontWeight.w700),
                          ),
                          if (atStop) ...[
                            const SizedBox(width: 6),
                            Icon(Icons.refresh_rounded, size: 16, color: p.ash),
                          ],
                        ],
                      ),
                    ],
                  );
                }),
                const SizedBox(height: 12),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text('ODO', style: TextStyle(color: p.ash, fontSize: 14, fontWeight: FontWeight.w700)),
                    Text(
                      r.odo == null ? '—' : '${r.odo} ${r.distanceUnit}',
                      style: TextStyle(
                        color: r.odoSeen ? p.ash : p.bone,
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
              style: TextStyle(
                color: p.ash,
                fontSize: 18,
                fontWeight: FontWeight.w600,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            );
          }),
        ],
      ),
    );
  }
}

/// Top full-width Power / Regen bar that fades out when an alert banner appears.
class AuraPowerBar extends ConsumerWidget {
  const AuraPowerBar({super.key, required this.kit});
  final ClusterKit kit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bg = ref.watch(customBackgroundProvider);
    return kit.alertShift((context, shift) {
      return AnimatedOpacity(
        opacity: shift > 0 ? 0.0 : 1.0,
        duration: const Duration(milliseconds: 150),
        child: kit.look((context, baseP, accent) {
          final p = effectiveAuraPalette(baseP, bg);
          return AuraGlassCard(
            palette: p,
            radius: 14,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: kit.power((context, pw) {
              final frac = pw.fraction.clamp(-1.0, 1.0);
              final barColor = pw.regen ? p.eco : accent;
              return Row(
                children: [
                  Text(
                    pw.regen ? 'REGEN' : 'POWER',
                    style: TextStyle(color: p.ash, fontSize: 13, fontWeight: FontWeight.w700, letterSpacing: 1.2),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child: LinearProgressIndicator(
                        value: frac.abs(),
                        minHeight: 10,
                        backgroundColor: p.slate,
                        valueColor: AlwaysStoppedAnimation<Color>(barColor),
                      ),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Text(
                    '${pw.kw.toStringAsFixed(1)} kW',
                    style: TextStyle(
                      color: barColor,
                      fontSize: 15,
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
class AuraBottomBar extends ConsumerWidget {
  const AuraBottomBar({super.key, required this.kit});
  final ClusterKit kit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bg = ref.watch(customBackgroundProvider);
    return kit.look((context, baseP, accent) {
      final p = effectiveAuraPalette(baseP, bg);
      final ctrlStyle = ControlStyle(
        fill: p.slate.withValues(alpha: 0.65),
        foreground: p.bone,
        radius: 14,
        border: p.ash.withValues(alpha: 0.25),
        labelSize: 16,
      );
      final primaryStyle = ControlStyle(
        fill: accent,
        foreground: p.ink,
        radius: 14,
        labelSize: 16,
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
                            style: TextStyle(color: p.bone, fontSize: 18, fontWeight: FontWeight.w700),
                          ),
                          if (m.subtitle.isNotEmpty)
                            Text(
                              m.subtitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(color: p.ash, fontSize: 14),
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
              (context, key) => key == null ? const SizedBox.shrink() : Padding(
                padding: const EdgeInsets.only(right: 12),
                child: key,
              ),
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

    // Left dial preview
    const leftCenter = Offset(42, 52);
    canvas.drawCircle(leftCenter, 24, ringPaint);
    canvas.drawArc(
      Rect.fromCircle(center: leftCenter, radius: 24),
      0.75 * math.pi,
      1.0 * math.pi,
      false,
      activePaint,
    );

    // Right dial preview
    const rightCenter = Offset(148, 52);
    canvas.drawCircle(rightCenter, 24, ringPaint);
    canvas.drawArc(
      Rect.fromCircle(center: rightCenter, radius: 24),
      0.75 * math.pi,
      1.15 * math.pi,
      false,
      activePaint..color = p.eco,
    );

    // Center bridge & bottom bar pills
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
