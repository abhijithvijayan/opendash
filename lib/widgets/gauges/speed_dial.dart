import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../../state/format_settings.dart';
import '../../theme/dash_theme.dart';
import '../../theme/typography.dart';
import '../../theme/tokens.dart';
import '../../themes/engine/wallpaper_glass.dart'
    show ShapedGlass, haloShadows, pillRadius;
import 'arc_paint.dart';

const _startAngle = 150.0;
const _sweepAngle = 240.0;

/// What stands in the middle of the dial in place of the speed, where the
/// speed says nothing: a 0 reads the same parked (throttle dead), held on a
/// slope and ready to go.
enum DialMark {
  /// Parked: the throttle does nothing.
  park('P'),

  /// Reverse. The scooter moves, so the speed stays, small, underneath.
  reverse('R'),

  /// Stopped and held by hill hold, throttle live.
  hillHold('H');

  const DialMark(this.letter);
  final String letter;
}

/// 680x560. Dial centre at (340, 340), radius 280. The opening at the bottom
/// is left free for the power bar.
class SpeedDial extends StatefulWidget {
  const SpeedDial({
    super.key,
    required this.speed,
    required this.accent,
    this.glow = 1.0,
    this.theme = DashTheme.dark,
    this.wallpaper = false,
    this.useMiles = false,
    this.stale = false,
    this.mark,
    this.cruiseSet,
    required this.scaleMax,
    this.arcGlass = 0,
    this.tickGlass = 0,
    this.numeralGlass = 0,
    this.arcHalo = true,
    this.tickHalo = true,
    this.numeralHalo = true,
  });

  final int speed;
  final Color accent;
  final double glow;
  final DashTheme theme;
  final bool wallpaper;

  /// Numeral and scale in mph; [speed] stays km/h.
  final bool useMiles;

  /// The vehicle stopped reporting: a frozen number would read as live.
  final bool stale;

  /// A letter in place of the number; null shows the speed.
  final DialMark? mark;

  /// The speed cruise control is holding, in km/h, marked on the arc while
  /// it is active: above or below it is read at a glance, and the number
  /// stays the speed.
  final int? cruiseSet;

  /// The top of the scale in the rider's unit, from what the scooter has
  /// reported (`speedDialMax`), never a model's number.
  final int scaleMax;

  /// [scaleMax] in km/h, the unit every angle is worked out in.
  double get scaleKmh => useMiles ? scaleMax * kmPerMile : scaleMax.toDouble();

  /// Over a picture, the glass the check found the arc (`dial-arc`), the
  /// ticks (`dial-ticks`) and the numerals (`dial-numerals`) need where
  /// their halo alone does not hold them; 0: none.
  final double arcGlass, tickGlass, numeralGlass;

  /// The halo alone holds the arc, the ticks, the numerals over this
  /// picture: no glass under them.
  final bool arcHalo, tickHalo, numeralHalo;

  static const size = Size(680, 560);
  static const center = Offset(340, 340);
  static const radius = 280.0;

  @override
  State<SpeedDial> createState() => _SpeedDialState();
}

class _SpeedDialState extends State<SpeedDial>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 420),
  );

  @override
  void didUpdateWidget(SpeedDial old) {
    super.didUpdateWidget(old);
    if (old.accent != widget.accent) _pulse.forward(from: 0);
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  /// The dial's glass for the scale it is drawn for ([dialGlass]).
  ({Path band, Path ticks, Path plates})? _glass;
  (int, bool)? _glassFor;

  ({Path band, Path ticks, Path plates}) _glassPaths() {
    final key = (widget.scaleMax, widget.useMiles);
    if (_glassFor == key) return _glass!;
    _glassFor = key;
    return _glass = dialGlass(widget.scaleMax, useMiles: widget.useMiles);
  }

  @override
  Widget build(BuildContext context) {
    double need(double glass, bool halo) => widget.wallpaper && !halo ? glass : 0.0;
    final parts = [
      (need(widget.arcGlass, widget.arcHalo), 'band'),
      (need(widget.tickGlass, widget.tickHalo), 'ticks'),
      (need(widget.numeralGlass, widget.numeralHalo), 'plates'),
    ];
    final glass = parts.any((p) => p.$1 > 0) ? _glassPaths() : null;
    return SizedBox.fromSize(
      size: SpeedDial.size,
      child: Stack(
        children: [
          if (glass != null)
            for (final (strength, part) in parts)
              if (strength > 0)
                Positioned.fill(
                  child: RepaintBoundary(
                    child: ShapedGlass(
                      tint: widget.theme.ink,
                      strength: strength,
                      path: switch (part) {
                        'band' => glass.band,
                        'ticks' => glass.ticks,
                        _ => glass.plates,
                      },
                    ),
                  ),
                ),
          Positioned.fill(child: _dial()),
        ],
      ),
    );
  }

  Widget _dial() {
    return SizedBox.fromSize(
      size: SpeedDial.size,
      child: TweenAnimationBuilder<Color?>(
        tween: ColorTween(end: widget.accent),
        duration: DashMotion.slow,
        curve: Curves.easeOut,
        builder: (context, accent, _) {
          return TweenAnimationBuilder<double>(
            tween: Tween(end: widget.speed.toDouble()),
            duration: DashMotion.gauge,
            curve: Curves.easeOutCubic,
            builder: (context, speed, _) {
              return Stack(
                children: [
                  // No frosted disc over a wallpaper: its live blur re-ran on
                  // every speed step on the head unit's GPU and greyed the
                  // middle of the rider's photo. The dial draws the measured
                  // glass of 'dial-arc' and 'dial-numerals' itself, hugging
                  // what it draws; the ground draws the 'speed' region's
                  // under the speed.
                  RepaintBoundary(
                    child: CustomPaint(
                      size: SpeedDial.size,
                      painter: _TrackPainter(
                        widget.theme,
                        widget.useMiles,
                        widget.cruiseSet,
                        widget.scaleMax,
                        widget.wallpaper,
                      ),
                    ),
                  ),
                  AnimatedBuilder(
                    animation: _pulse,
                    builder: (context, _) {
                      final pulse =
                          1 +
                          (1 - _pulse.value) * (_pulse.isAnimating ? 1.2 : 0);
                      return CustomPaint(
                        size: SpeedDial.size,
                        painter: _FillPainter(
                          speed,
                          accent!,
                          widget.glow * pulse * widget.theme.glowScale,
                          widget.theme,
                          widget.scaleKmh,
                        ),
                      );
                    },
                  ),
                  Positioned(
                    left: 0,
                    right: 0,
                    top: SpeedDial.center.dy - 128,
                    child: _centre(speed, accent!),
                  ),
                ],
              );
            },
          );
        },
      ),
    );
  }
}

double _angleFor(double value, double maxKmh) =>
    deg(_startAngle + value / maxKmh * _sweepAngle);

extension on _SpeedDialState {
  /// The number, or the letter for [SpeedDial.mark]. No fade between the
  /// two: moving off, the speed has to be there at once.
  Widget _centre(double speed, Color accent) {
    final theme = widget.theme;
    final mark = widget.stale ? null : widget.mark;
    final shown = toDisplayDistance(speed.round(), widget.useMiles);
    final unit = speedUnit(widget.useMiles);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (mark == null)
          Text(
            widget.stale ? '—' : '$shown',
            key: const ValueKey('speed-numeral'),
            // Green while cruise holds the speed: the arc keeps the drive
            // mode's colour, which has to stay readable on a ride.
            style: DashText.speed.copyWith(
              color: widget.stale
                  ? theme.ash
                  : widget.cruiseSet != null
                  ? theme.eco
                  : theme.bone,
              shadows: widget.wallpaper
                  ? [
                      Shadow(
                        color: theme.ink.withValues(alpha: 0.9),
                        blurRadius: 6,
                        offset: const Offset(0, 2),
                      ),
                    ]
                  : null,
            ),
            textAlign: TextAlign.center,
          )
        else
          Text(
            mark.letter,
            key: ValueKey('dial-mark-${mark.name}'),
            style: DashText.speed.copyWith(
              color: switch (mark) {
                DialMark.park => theme.ash,
                DialMark.reverse => theme.warning,
                DialMark.hillHold => accent,
              },
              shadows: widget.wallpaper
                  ? [
                      Shadow(
                        color: theme.ink.withValues(alpha: 0.9),
                        blurRadius: 6,
                        offset: const Offset(0, 2),
                      ),
                    ]
                  : null,
            ),
            textAlign: TextAlign.center,
          ),
        const SizedBox(height: 2),
        // A unit under a letter that is not a speed would be wrong; the
        // line keeps its height so nothing moves when the number returns.
        Text(
          switch (mark) {
            null => unit,
            DialMark.reverse => '$shown $unit',
            _ => ' ',
          },
          key: const ValueKey('speed-unit'),
          style:
              // Bone, not the caption grey: over the dial's glow the grey
              // read 3.45:1.
              DashText.caption(22, color: theme.bone).copyWith(
                shadows: widget.wallpaper
                    ? [
                        Shadow(
                          color: theme.ink.withValues(alpha: 0.9),
                          blurRadius: 4,
                        ),
                      ]
                    : null,
              ),
        ),
      ],
    );
  }
}

/// The radius at which every numeral's *inner* edge (the edge facing the
/// dial centre) sits, so the gap from the tick is the same for all of them.
/// Placing their centres at one radius instead looked uneven: a wide "100"
/// or "120" on the side had its half-width eat the gap (tight), while a
/// narrow "0" at the bottom had a big one. The major tick ends at
/// `radius + 26`, so this is a ~6px gap.
const numeralInnerRadius = SpeedDial.radius + 32;

/// Where the rightmost numeral's right edge may reach: the widget pages'
/// content starts at dial-x 716, and the 28 px between is held by
/// `test/conformance/dashboard_layout_test.dart`.
const numeralMaxRight = 700.0;

/// Centre for a numeral of [textSize], placed so its box edge toward the
/// dial centre lands on [numeralInnerRadius] whatever the angle or digit
/// count. The box's reach along the outward radial is its half-width times
/// |cos| plus its half-height times |sin|.
Offset scaleNumeralCenter(double value, Size textSize, {double maxKmh = 120}) {
  final a = _angleFor(value, maxKmh);
  final inset =
      (textSize.width / 2) * math.cos(a).abs() +
      (textSize.height / 2) * math.sin(a).abs();
  return onArc(SpeedDial.center, numeralInnerRadius + inset, a);
}

/// The glass a dial of [scaleMax] draws over a picture where a halo alone
/// does not hold, in its own box: a thin band under the arc's line, a
/// sliver under each tick, a pill under the ink of each numeral.
({Path band, Path ticks, Path plates}) dialGlass(int scaleMax, {bool useMiles = false}) {
  const c = SpeedDial.center, r = SpeedDial.radius;
  final maxKmh = useMiles ? scaleMax * kmPerMile : scaleMax.toDouble();
  final rad = math.pi / 180;
  // The arc's 12 px stroke, and 2 past each edge.
  const inner = r - 8, outer = r + 8, over = 2.0;
  final band = Path()
    ..addArc(Rect.fromCircle(center: c, radius: outer), (_startAngle - over) * rad, (_sweepAngle + 2 * over) * rad)
    ..arcTo(Rect.fromCircle(center: c, radius: inner), (_startAngle + _sweepAngle + over) * rad, -(_sweepAngle + 2 * over) * rad, false)
    ..close();
  final ticks = Path();
  for (var v = 0; v <= scaleMax; v += 5) {
    final a = _angleFor(useMiles ? v * kmPerMile : v.toDouble(), maxKmh);
    final major = v % (useMiles ? 10 : 20) == 0;
    final from = onArc(c, r + (major ? 10 : 12) - 3, a), to = onArc(c, r + (major ? 26 : 18) + 3, a);
    final across = Offset(-math.sin(a), math.cos(a)) * 4;
    ticks.addPolygon([from + across, to + across, to - across, from - across], true);
  }
  var plates = Path();
  for (var v = 0; v <= scaleMax; v += useMiles ? 10 : 20) {
    final kmh = useMiles ? v * kmPerMile : v.toDouble();
    final tp = TextPainter(
      text: TextSpan(text: '$v', style: DashText.scale),
      textDirection: TextDirection.ltr,
    )..layout();
    final box = (scaleNumeralCenter(kmh, tp.size, maxKmh: maxKmh) -
            Offset(tp.width / 2, tp.height / 2)) &
        tp.size;
    tp.dispose();
    // The line's ink, as a plate fitted to text measures it.
    final ink = Rect.fromLTRB(box.left, box.top + 0.16 * box.height, box.right, box.bottom - 0.08 * box.height);
    plates = Path.combine(
      PathOperation.union,
      plates,
      Path()..addRRect(RRect.fromRectAndRadius(ink.inflate(5), const Radius.circular(pillRadius))),
    );
  }
  // In the dial's own box: Classic's keys start where it ends.
  final box = Path()..addRect(Offset.zero & SpeedDial.size);
  return (
    band: Path.combine(PathOperation.intersect, band, box),
    ticks: Path.combine(PathOperation.intersect, ticks, box),
    plates: Path.combine(PathOperation.intersect, plates, box),
  );
}

class _TrackPainter extends CustomPainter {
  const _TrackPainter(
    this.theme,
    this.useMiles,
    this.cruiseSet,
    this.scaleMax,
    this.wallpaper,
  );
  final DashTheme theme;
  final bool useMiles;
  final int? cruiseSet;
  final int scaleMax;
  final bool wallpaper;

  @override
  void paint(Canvas canvas, Size size) {
    const c = SpeedDial.center;
    const r = SpeedDial.radius;

    if (!wallpaper) {
      canvas.drawCircle(
        c,
        r,
        Paint()
          ..shader = RadialGradient(
            colors: [theme.inkLift, theme.ink],
            stops: const [0.2, 1.0],
          ).createShader(Rect.fromCircle(center: c, radius: r)),
      );
    }

    final maxKmh = useMiles ? scaleMax * kmPerMile : scaleMax.toDouble();
    // Over a picture, a halo in the ink under the arc's channel and each
    // tick, tight to them: the photo stays, the marks stand off it.
    if (wallpaper) {
      final halo = Paint()
        ..style = PaintingStyle.stroke
        ..color = theme.ink.withValues(alpha: 0.85)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2);
      canvas.drawArc(
        Rect.fromCircle(center: c, radius: r),
        deg(_startAngle),
        deg(_sweepAngle),
        false,
        halo..strokeWidth = 22,
      );
      halo
        ..strokeWidth = 8
        ..strokeCap = StrokeCap.round;
      for (var i = 0; i <= scaleMax ~/ 5; i++) {
        final v = i * 5;
        final a = _angleFor(useMiles ? v * kmPerMile : v.toDouble(), maxKmh);
        final isMajor = v % (useMiles ? 10 : 20) == 0;
        canvas.drawLine(
          onArc(c, r + (isMajor ? 10 : 12), a),
          onArc(c, r + (isMajor ? 26 : 18), a),
          halo,
        );
      }
    }

    canvas.drawArc(
      Rect.fromCircle(center: c, radius: r),
      deg(_startAngle),
      deg(_sweepAngle),
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = theme.slate,
    );

    final minor = Paint()
      ..color = theme.slate
      ..strokeWidth = 1.5;
    final major = Paint()
      ..color = theme.ash
      ..strokeWidth = 2;
    final ticks = scaleMax ~/ 5;
    for (var i = 0; i <= ticks; i++) {
      final v = i * 5;
      final kmh = useMiles ? v * kmPerMile : v.toDouble();
      final a = _angleFor(kmh, maxKmh);
      final isMajor = v % (useMiles ? 10 : 20) == 0;
      final inner = onArc(c, r + (isMajor ? 10 : 12), a);
      final outer = onArc(c, r + (isMajor ? 26 : 18), a);
      canvas.drawLine(inner, outer, isMajor ? major : minor);
      if (isMajor) {
        final tp = TextPainter(
          text: TextSpan(
            text: '$v',
            style: DashText.scale.copyWith(
              color: theme.ash,
              shadows: wallpaper ? haloShadows(theme.ink) : null,
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        final p = scaleNumeralCenter(kmh, tp.size, maxKmh: maxKmh);
        tp.paint(canvas, p - Offset(tp.width / 2, tp.height / 2));
      }
    }

    final set = cruiseSet;
    if (set != null) {
      // A wedge inside the arc, pointing at the set speed. White, since the
      // arc is green while cruise is active; a wedge and nothing across the
      // arc, so it is never taken for the needle, which is a line across it.
      final a = _angleFor(set.clamp(0, maxKmh).toDouble(), maxKmh);
      final tip = onArc(c, r - 18, a);
      final back = onArc(c, r - 54, a);
      final across = Offset(-math.sin(a), math.cos(a)) * 17;
      final wedge = Path()
        ..moveTo(tip.dx, tip.dy)
        ..lineTo(back.dx + across.dx, back.dy + across.dy)
        ..lineTo(back.dx - across.dx, back.dy - across.dy)
        ..close();
      // Inside the scale's glass, on the picture itself: an ink edge keeps
      // it apart from a ground as light as the wedge.
      if (wallpaper) {
        canvas.drawPath(
          wedge,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 4
            ..strokeJoin = StrokeJoin.round
            ..color = theme.ink,
        );
      }
      canvas.drawPath(wedge, Paint()..color = theme.bone);
    }
  }

  @override
  bool shouldRepaint(_TrackPainter old) =>
      old.theme != theme ||
      old.useMiles != useMiles ||
      old.cruiseSet != cruiseSet ||
      old.scaleMax != scaleMax ||
      old.wallpaper != wallpaper;
}

// Built once per (accent, glow) rather than every speed frame.
Shader? _glowShader;
Color? _glowAccent;
double? _glowAlpha;

Shader _innerGlow(Color accent, double alpha, Rect rect) {
  if (_glowShader == null || _glowAccent != accent || _glowAlpha != alpha) {
    _glowAccent = accent;
    _glowAlpha = alpha;
    _glowShader = RadialGradient(
      colors: [
        accent.withValues(alpha: 0.0),
        accent.withValues(alpha: alpha),
      ],
      stops: const [0.6, 1.0],
    ).createShader(rect);
  }
  return _glowShader!;
}

class _FillPainter extends CustomPainter {
  _FillPainter(this.speed, this.accent, this.glow, this.theme, this.maxKmh);
  final double speed;
  final Color accent;
  final double glow;
  final DashTheme theme;
  final double maxKmh;

  @override
  void paint(Canvas canvas, Size size) {
    const c = SpeedDial.center;
    const r = SpeedDial.radius;
    final rect = Rect.fromCircle(center: c, radius: r);
    final sweep = deg(speed.clamp(0, maxKmh) / maxKmh * _sweepAngle);

    canvas.drawCircle(
      c,
      r - 8,
      Paint()..shader = _innerGlow(accent, 0.05 * glow, rect),
    );

    drawGlowArc(canvas, rect, deg(_startAngle), sweep, accent, 12, glow: glow);

    final a = _angleFor(speed.clamp(0, maxKmh), maxKmh);
    canvas.drawLine(
      onArc(c, r - 14, a),
      onArc(c, r + 14, a),
      Paint()
        ..color = theme.bone
        ..strokeWidth = 3
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(_FillPainter old) =>
      old.speed != speed ||
      old.accent != accent ||
      old.glow != glow ||
      old.theme != theme ||
      old.maxKmh != maxKmh;
}
