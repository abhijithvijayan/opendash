import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import 'motion_art.dart';

class RibbonArt extends MotionArt {
  double _phase = 0;

  @override
  bool get ambient => true;

  @override
  void resetPhase() {
    _phase = 0;
  }

  @override
  double get veil => .8;

  // The floor sits at the art's floor, clear of the figures; the arch keeps
  // its height.
  static const _base = Offset(640, artFloor - 4);
  static const _strands = 5;

  Offset _at(double theta, int k, double sway) {
    final rx = 552.0 - k * 9 + sway * math.sin(theta * 3 + _phase + k) * 6;
    final ry = 388.0 - k * 12 + sway * math.cos(theta * 2 - _phase * 1.3 + k * .7) * 8;
    final ripple = change < changeSpan ? math.sin(theta * 10 - changeT * 19.6) * 10 * (1 - changeT) * changeGain : 0.0;
    return Offset(_base.dx + math.cos(theta) * (rx + ripple), _base.dy - math.sin(theta) * (ry + ripple));
  }

  Path _strand(int k, double from, double to, double sway) {
    const steps = 72;
    final path = Path();
    for (var i = 0; i <= steps; i++) {
      final th = from + (to - from) * i / steps;
      final o = _at(th, k, sway);
      i == 0 ? path.moveTo(o.dx, o.dy) : path.lineTo(o.dx, o.dy);
    }
    return path;
  }

  /// The glow at the head, faded out as it passes over the mode badge, the
  /// battery or the range.
  @override
  void paintUnder(Canvas c, ArtInput a) {
    final head = _at(math.pi - math.pi * math.max(.02, speed), 0, 1);
    var away = clampD(((head - clearField.center).distance - 250) / 80, 0, 1);
    for (final r in readoutFields.take(2)) {
      away = math.min(away, clampD(((head - r.center).distance - 160) / 80, 0, 1));
    }
    glowSpot(c, head, 90 + 40 * power, tint, (a.light ? .22 : .35) * away);
  }

  @override
  void paint(Canvas c, ArtInput a, double dt) {
    final p = a.palette, n = speed;
    final sway = (.6 + (a.regen ? 0 : power) * 2) * ambientAmp;
    _phase += dt * (.6 + n * 2.4) * ambientRate;
    final draw = easeOut(a.entrance);
    final end = math.pi - math.pi * draw;
    final head = math.pi - math.pi * n;

    // The floor and the faint strands.
    c.drawLine(Offset(_base.dx - 600, _base.dy), Offset(_base.dx + 600, _base.dy), Paint()..color = withA(p.ash, .25));
    for (var k = 0; k < _strands; k++) {
      c.drawPath(
        _strand(k, math.pi, end, sway),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2
          ..color = withA(tint, .22 - k * .02),
      );
    }
    // The lit run, thickest at the head.
    if (n > .005) {
      for (var k = 0; k < _strands; k++) {
        final glow = !a.light && k == 0;
        final path = _strand(k, math.pi, math.max(head, end), sway);
        if (glow) {
          // A halo of two wide translucent strokes, no blur.
          for (final (w, al) in [(13.0, .10), (7.0, .18)]) {
            c.drawPath(
              path,
              Paint()
                ..style = PaintingStyle.stroke
                ..strokeCap = StrokeCap.round
                ..strokeWidth = w
                ..color = withA(tint, al),
            );
          }
        }
        c.drawPath(
          path,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeCap = StrokeCap.round
            ..strokeWidth = k == 0 ? 3 : 1.6
            ..color = withA(tint, k == 0 ? 1 : .7 - k * .1),
        );
      }
      final h = _at(head, 0, sway);
      c.drawCircle(h, 5, Paint()..color = withA(p.isLight ? tint : const Color(0xFFFFFFFF), .95));
    }
  }
}
