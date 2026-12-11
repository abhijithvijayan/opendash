import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import 'motion_art.dart';

class TerrainArt extends MotionArt {
  double _travel = 0;

  @override
  bool get ambient => true;

  @override
  void resetPhase() {
    _travel = 0;
  }

  @override
  double get veil => .8;

  static const _lines = 15;
  // The nearest ridge's body ends at the art's floor; the farthest lies
  // under the battery's and the range's captions, not through them.
  static const _bottom = artFloor - 12, _top = _bottom - 120;

  double _height(double x, double row, double t) {
    final u = x / 1280;
    // Peaks gather toward the middle, as in a range seen head on.
    final env = .15 + .85 * math.exp(-math.pow((u - .5) / .36, 2));
    final k = row * 1.9 + t;
    final h = math.sin(u * 7 + k) + math.sin(u * 13 - k * .8) * .6 + math.sin(u * 29 + k * .5) * .3 + math.sin(u * 67 - k * 1.1) * .12;
    // Sharp peaks over flat valleys.
    return env * math.pow(clampD((h + .3) / 2.2, 0, 1), 2.2).toDouble();
  }

  @override
  void paint(Canvas c, ArtInput a, double dt) {
    final p = a.palette, n = speed;
    _travel += dt * (.15 + n * 2.2) * ambientRate * (a.reverse ? -1 : 1);
    final lift = .7 + (a.regen ? 0 : power) * .8 + burst * .6;
    final bk = easeOut(a.entrance);
    final fill = Paint()..color = p.ink;
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.round;
    final step = (_bottom - _top) / (_lines - 1);
    for (var i = 0; i < _lines; i++) {
      final near = i / (_lines - 1);
      final y0 = _top + i * step;
      final amp = (36 + 104 * near) * lift * bk;
      final path = Path()..moveTo(0, y0);
      for (var x = 0.0; x <= 1280; x += 10) {
        path.lineTo(x, y0 - amp * _height(x, i.toDouble(), _travel));
      }
      // Hide the ridges behind with the ground's colour.
      final foot = math.min(y0 + step, artFloor);
      final body = Path.from(path)
        ..lineTo(1280, foot)
        ..lineTo(0, foot)
        ..close();
      c.drawPath(body, fill);
      final coloured = near > .45;
      stroke
        ..strokeWidth = coloured ? 1.8 : 1.2
        ..color = coloured ? withA(tint, .45 + .55 * near) : withA(p.ash, .35 + .4 * near);
      c.drawPath(path, stroke);
    }
  }
}
