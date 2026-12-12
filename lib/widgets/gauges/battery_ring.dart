import 'dart:math' as math;
import 'package:flutter/widgets.dart';

import '../../theme/dash_theme.dart';
import '../../theme/typography.dart';
import '../../theme/tokens.dart';
import 'arc_paint.dart';

const _startAngle = 120.0;
const _sweepAngle = 300.0;

class BatteryRing extends StatelessWidget {
  const BatteryRing({
    super.key,
    required this.soc,
    this.tenth,
    required this.accent,
    this.diameter = 260,
    this.stroke = 8,
    this.glow = 1.0,
    this.valueStyle,
    this.unitStyle,
    this.theme = DashTheme.dark,
    this.glowAnimation,
    this.glowOf,
    this.stale = false,
    this.halo,
  });

  /// Over a picture: a halo in this colour, the palette's ink, under the
  /// ring and its figure.
  final Color? halo;

  /// Null while the vehicle has not reported it: empty ring and '—'.
  final int? soc;

  /// ".4" beside the number in its style; only the percent sign uses the
  /// unit style.
  final String? tenth;
  final Color accent;
  final double diameter;
  final double stroke;
  final double glow;
  final TextStyle? valueStyle;
  final TextStyle? unitStyle;
  final DashTheme theme;

  /// Optional driver for a breathing glow: the painter listens to
  /// [glowAnimation] and reads [glowOf] each repaint, so the numeral and
  /// the rest of the widget tree never rebuild per frame.
  final Listenable? glowAnimation;
  final double Function()? glowOf;

  /// [soc] is the last one seen, not a live reading: drawn dimmed.
  final bool stale;

  @override
  Widget build(BuildContext context) {
    final soc = this.soc;
    // Keep the figure inside the ring's inner edge at its full height, not
    // only on its middle row: a wide "81.3%" touched the arc at its corners
    // (owner, 2026-12-13). The painter's centre line is diameter / 2 -
    // 2 * stroke; half a stroke inside that and 16 px to spare (the track's
    // glow) is the inner radius, and the digits stand about 0.76 of the size.
    final inner = diameter / 2 - 2.5 * stroke - 16;
    final half = (valueStyle ?? DashText.soc).fontSize! * 0.38;
    final valueWidth = inner <= half
        ? 0.0
        : 2 * math.sqrt(inner * inner - half * half);
    final fill = soc == null
        ? theme.slate
        : stale
        ? theme.ash
        : soc < 10
            ? theme.critical
            : soc <= 20
                ? theme.warning
                : accent;
    return SizedBox(
      width: diameter,
      height: diameter,
      child: TweenAnimationBuilder<Color?>(
        tween: ColorTween(end: fill),
        duration: DashMotion.slow,
        builder: (context, color, _) => TweenAnimationBuilder<double>(
          tween: Tween(end: (soc ?? 0).toDouble()),
          duration: DashMotion.value,
          curve: Curves.easeInOutCubic,
          builder: (context, value, _) {
            return Stack(
              children: [
                RepaintBoundary(
                  child: CustomPaint(
                    size: Size.square(diameter),
                    painter: _RingPainter(
                      value,
                      color!,
                      stroke,
                      glow * theme.glowScale,
                      theme.slate,
                      glowOf: glowOf == null ? null : () => glowOf!() * theme.glowScale,
                      repaint: glowAnimation,
                      halo: halo,
                    ),
                  ),
                ),
                Center(
                  child: SizedBox(
                    key: const ValueKey('battery-ring-value-lane'),
                    width: valueWidth,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Row(
                        key: const ValueKey('battery-ring-value'),
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.baseline,
                        textBaseline: TextBaseline.alphabetic,
                        children: [
                          Text(
                            // With a tenth beside it the whole steps at once:
                            // a tween's midpoint read "84.0" between 84.9 and 85.0.
                            soc == null
                                ? '—'
                                : tenth != null
                                ? '$soc'
                                : value.round().toString(),
                            style: (valueStyle ?? DashText.soc).copyWith(
                              color: stale ? theme.ash : theme.bone,
                            ),
                          ),
                          if (soc != null && tenth != null)
                            Text(
                              tenth!,
                              style: (valueStyle ?? DashText.soc).copyWith(
                                color: stale ? theme.ash : theme.bone,
                              ),
                            ),
                          const SizedBox(width: 2),
                          Text(
                            '%',
                            style: (unitStyle ?? DashText.socUnit).copyWith(
                              color: theme.ash,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter(this.soc, this.color, this.stroke, this.glow, this.track, {this.glowOf, this.halo, super.repaint});
  final Color? halo;
  final double soc;
  final Color color;
  final double stroke;
  final double glow;
  final Color track;
  final double Function()? glowOf;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.width / 2 - stroke * 2;
    final rect = Rect.fromCircle(center: c, radius: r);
    if (halo case final h?) {
      canvas.drawArc(
        rect,
        deg(_startAngle),
        deg(_sweepAngle),
        false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = stroke + 8
          ..color = h.withValues(alpha: 0.8)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.5),
      );
    }
    canvas.drawArc(
      rect,
      deg(_startAngle),
      deg(_sweepAngle),
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = track,
    );
    drawGlowArc(
      canvas,
      rect,
      deg(_startAngle),
      deg(soc.clamp(0, 100) / 100 * _sweepAngle),
      color,
      stroke,
      glow: glowOf?.call() ?? glow,
    );
  }

  @override
  bool shouldRepaint(_RingPainter old) =>
      old.soc != soc || old.color != color || old.glow != glow || old.stroke != stroke || old.track != track || old.halo != halo;
}
