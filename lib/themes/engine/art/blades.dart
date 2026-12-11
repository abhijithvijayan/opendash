import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import 'motion_art.dart';

class BladesArt extends MotionArt {
  double _sheen = 0, _strobe = 0;

  @override
  bool get ambient => true;

  @override
  void resetPhase() {
    _sheen = _strobe = 0;
  }

  @override
  double get veil => .82;

  static const _n = 9;
  static const _dial = 196.0;

  /// The left bank, inner blade first, around the dial's middle.
  static List<List<Offset>> _geom(double lean) {
    final out = <List<Offset>>[];
    final yc = ArtLayout.center.dy;
    var x = ArtLayout.center.dx - _dial - 24;
    for (var i = 0; i < _n; i++) {
      final d = i / (_n - 1), h = 90 + 140 * d, w = 30 + 40 * d, gap = 10 + 8 * d;
      final x1 = x, x0 = x - w, yt = yc - h / 2, yb = yc + h / 2, l2 = h * lean;
      out.add([Offset(x0, yt), Offset(x1, yt + h * .05), Offset(x1 + l2, yb), Offset(x0 + l2, yb - h * .03)]);
      x = x0 - gap;
    }
    return out;
  }

  @override
  void paint(Canvas c, ArtInput a, double dt) {
    final p = a.palette, ctr = ArtLayout.center, n = speed;
    final hyper = p.hyper == accent ? 1.0 : 0.0, sport = p.sport == accent ? 1.0 : 0.0;
    final lean = .22 + sport * .08 + hyper * .15 + (a.regen ? 0 : power) * .08;
    final blades = _geom(lean);
    final edge = p.bone;
    _sheen += dt * (.4 + n * 3) * (1 + sport * .7 + hyper * 1.8) * ambientRate;
    _strobe += dt * 6 * hyper;
    // HYPER's white strobe is for a stop only.
    final strobe = hyper * (1 - calm);
    final sheenA = .18 * ambientAmp;

    var lit = n * _n;
    final t = a.entrance;
    if (t < 1) lit = math.max(lit * t, _n * math.sin(math.pi * math.min(1, t * 1.25)));
    final flipping = change < changeSpan;
    // The flip runs over 1.2 s at a stop and 0.6 s on the move.
    final pace = changeSpan / 1.2;

    void blade(List<Offset> pts, int i, bool refl) {
      final j = a.reverse ? _n - 1 - i : i;
      final on = j < lit, part = clampD(lit - j, 0, 1);
      var col = accent;
      var scx = 1.0, flash = 0.0;
      if (flipping) {
        final f = clampD((change - i * .06 * pace) / (.42 * pace), 0, 1);
        scx = math.cos(math.pi * f).abs();
        col = f < .5 ? previous : accent;
        flash = math.sin(math.pi * f) * changeGain;
      }
      // The outer blades lie behind the battery and the range: quieter.
      final quiet = i >= 4 ? .5 : 1.0;
      final bx = (pts[0].dx + pts[2].dx) / 2;
      final pp = [for (final o in pts) Offset(bx + (o.dx - bx) * math.max(.04, scx), o.dy)];
      final sh = math.exp(-math.pow(i - (_sheen % 13) + 2, 2) / 1.6);
      final st = strobe > 0 ? math.exp(-math.pow(i - (_strobe % 14) + 2, 2) / .8) : 0.0;
      final a1 = (on ? .5 * part + .08 : .07) * quiet, a2 = (on ? .12 * part + .02 : .02) * quiet;
      final shape = polyPath(pp);
      c.drawPath(
        shape,
        Paint()..shader = ui.Gradient.linear(pp[0], pp[2], [withA(col, a1 + sh * sheenA * quiet + flash * .4), withA(col, a2 + flash * .1)]),
      );
      if (st * strobe > .02) c.drawPath(shape, Paint()..color = withA(const Color(0xFFFFFFFF), st * strobe * .4 * quiet));
      c.drawLine(
        pp[0],
        pp[3],
        Paint()
          ..strokeWidth = on ? 2.6 : 1.6
          ..color = withA(col, (on ? .6 + .4 * part : .3 + flash * .6) * quiet),
      );
      c.drawPath(
        Path()
          ..moveTo(pp[0].dx, pp[0].dy)
          ..lineTo(pp[1].dx, pp[1].dy)
          ..lineTo(pp[2].dx, pp[2].dy),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1
          ..color = withA(edge, (on ? .25 : .1) * quiet),
      );
    }

    void bank(bool refl) {
      for (var i = _n - 1; i >= 0; i--) {
        blade(blades[i], i, refl);
        blade([for (final o in blades[i]) Offset(1280 - o.dx, o.dy)], i, refl);
      }
    }

    // The reflection, faint, in the floor under the banks.
    final floor = ctr.dy + 120;
    c.save();
    c.clipRect(Rect.fromLTRB(0, floor, 1280, math.min(floor + 70, artFloor)));
    c.translate(0, floor * 2);
    c.scale(1, -1);
    bank(true);
    c.restore();
    c.drawRect(
      Rect.fromLTWH(0, floor, 1280, 1.5),
      Paint()..shader = ui.Gradient.linear(Offset.zero, const Offset(1280, 0), [withA(edge, 0), withA(edge, .22), withA(edge, 0)], [0, .5, 1]),
    );
    bank(false);

    if (flipping) {
      final k = changeT;
      strokeArc(c, ctr, _dial + easeOut(k * 1.33) * 480, 0, math.pi * 2, 4 * (1 - k) + .5, withA(accent, .7 * (1 - k) * changeGain), fadeBelow: artFloor);
    }
    final bk = easeOut(t);
    strokeArc(c, ctr, _dial, -math.pi / 2, math.pi * 2 * bk, 2, withA(tint, .8));
    strokeArc(c, ctr, _dial - 14, 0, math.pi * 2, 1, withA(edge, .14));
    // Power along the dial's foot.
    final pw = a.regen ? 0.0 : power;
    strokeArc(c, ctr, _dial - 14, math.pi / 2 + .9, -1.8, 2, withA(edge, .12));
    if (pw > .005) strokeArc(c, ctr, _dial - 14, math.pi / 2 + .9, -1.8 * pw, 3, tint);
  }
}
