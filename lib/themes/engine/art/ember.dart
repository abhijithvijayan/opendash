import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import 'motion_art.dart';

class EmberArt extends MotionArt {
  double _road = 0, _hills = 0;

  // Between the battery and the range (x 96..376, 904..1184), 24 px clear
  // of each with the ticks: the rim plus 11 px gap and 14 px tick reaches
  // x 400..880, and y 552 below, 16 px over the figures. Tall enough to
  // frame the speed's three digits, and its top under the mode badge's
  // clear field so the rim is never notched.
  static const _w = 430.0, _h = 242.0;
  static const _ctr = Offset(640, 405);

  /// The road shows from under the unit's line, fading in over 24 px, so
  /// no lane mark runs through PARKED or KM/H.
  static const _roadFrom = ArtLayout.unitTop + 32;
  static const _ticks = 180;

  @override
  bool get ambient => true;

  @override
  void resetPhase() {
    _road = _hills = 0;
  }

  Path _capsule(Offset c, double w, double h) =>
      Path()..addRRect(RRect.fromRectAndRadius(Rect.fromCenter(center: c, width: w, height: h), Radius.circular(h / 2)));

  /// The point [s] (0..1) along the capsule's edge, clockwise from the left
  /// end's middle, and the outward normal.
  (Offset, Offset) _edge(Offset c, double w, double h, double s) {
    final r = h / 2, a = (w - h) / 2, len = 4 * a + 2 * math.pi * r;
    var d = (s % 1) * len;
    // Left half circle, from its middle up to the top.
    if (d < math.pi * r / 2) {
      final an = math.pi + d / r;
      return (Offset(c.dx - a + math.cos(an) * r, c.dy + math.sin(an) * r), Offset(math.cos(an), math.sin(an)));
    }
    d -= math.pi * r / 2;
    if (d < 2 * a) return (Offset(c.dx - a + d, c.dy - r), const Offset(0, -1));
    d -= 2 * a;
    if (d < math.pi * r) {
      final an = -math.pi / 2 + d / r;
      return (Offset(c.dx + a + math.cos(an) * r, c.dy + math.sin(an) * r), Offset(math.cos(an), math.sin(an)));
    }
    d -= math.pi * r;
    if (d < 2 * a) return (Offset(c.dx + a - d, c.dy + r), const Offset(0, 1));
    d -= 2 * a;
    final an = math.pi / 2 + d / r;
    return (Offset(c.dx - a + math.cos(an) * r, c.dy + math.sin(an) * r), Offset(math.cos(an), math.sin(an)));
  }

  @override
  void paint(Canvas c, ArtInput a, double dt) {
    final p = a.palette, n = speed, ctr = _ctr;
    final dir = a.reverse ? -1.0 : 1.0;
    _road += dt * (.2 + n * 3.2) * ambientRate * dir;
    _hills += dt * (.01 + n * .12) * ambientRate * dir;
    final shape = _capsule(ctr, _w, _h);
    final horizon = ctr.dy + 40;
    final top = ctr.dy - _h / 2, bottom = ctr.dy + _h / 2;

    c.save();
    c.clipPath(shape);
    // The sky: the colour rising from the horizon, a new mode washing up.
    final wash = change < changeSpan ? easeOut(changeT) : 1.0;
    final skyA = ((a.light ? .16 : .26) + .1 * (a.regen ? 0 : power)) * easeOut(a.entrance);
    c.drawRect(Rect.fromLTRB(0, top, 1280, horizon), Paint()..shader = linearV(top, horizon, [withA(previous, 0), withA(previous, skyA)]));
    if (wash < 1) {
      final y = horizon - (horizon - top) * wash;
      c.drawRect(Rect.fromLTRB(0, y, 1280, horizon), Paint()..shader = linearV(y, horizon, [withA(accent, 0), withA(accent, skyA)]));
    } else {
      c.drawRect(Rect.fromLTRB(0, top, 1280, horizon), Paint()..shader = linearV(top, horizon, [withA(accent, 0), withA(accent, skyA)]));
    }
    // The sun on the horizon.
    glowSpot(c, Offset(ctr.dx, horizon), 120, tint, a.light ? .25 : .4);
    // Hills, two ranges drifting at their own pace.
    for (final (depth, alpha) in [(0.5, a.light ? .10 : .22), (1.0, a.light ? .16 : .38)]) {
      final hills = Path()..moveTo(0, horizon);
      for (var x = 0.0; x <= 1280; x += 16) {
        final t = x / 1280 * 6 + _hills * depth * 6;
        final y = horizon - (10 + 14 * depth) * (1 + math.sin(t) * .6 + math.sin(t * 2.3 + 1) * .4) * .7;
        hills.lineTo(x, y);
      }
      hills
        ..lineTo(1280, horizon)
        ..close();
      c.drawPath(hills, Paint()..color = withA(p.isLight ? p.bone : const Color(0xFF000000), alpha));
    }
    c.drawLine(Offset(ctr.dx - _w / 2, horizon), Offset(ctr.dx + _w / 2, horizon), Paint()..color = withA(tint, .6));
    // The road, running to the horizon.
    final vp = Offset(ctr.dx, horizon);
    final edgeP = Paint()
      ..strokeWidth = 1.4
      ..shader = linearV(_roadFrom, _roadFrom + 24, [withA(tint, 0), withA(tint, .45)]);
    c.drawLine(vp, Offset(ctr.dx - 130, bottom), edgeP);
    c.drawLine(vp, Offset(ctr.dx + 130, bottom), edgeP);
    final dashColor = p.isLight ? p.bone : const Color(0xFFFFFFFF);
    final dashA = lerpD(.5, .3, calm);
    final dash = Paint();
    for (var i = 0; i < 6; i++) {
      final z = ((i + _road) % 6) / 6;
      final z2 = math.min(1.0, z + .07);
      final y0 = horizon + (bottom - horizon) * z * z, y1 = horizon + (bottom - horizon) * z2 * z2;
      final w0 = 1 + 5 * z;
      final show = 1 - fadeAbove(y0, _roadFrom + 24);
      if (show <= 0) continue;
      dash.color = withA(dashColor, dashA * show);
      c.drawRect(Rect.fromLTRB(ctr.dx - w0 / 2, y0, ctr.dx + w0 / 2, y1), dash);
    }
    c.restore();

    // The rim and its ticks: lit with the speed, clockwise from the left.
    // The entrance: the ticks draw round the rim.
    final bk = easeOut(a.entrance);
    c.drawPath(
      shape,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = withA(tint, .5),
    );
    final lit = Paint()
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round
      ..color = tint;
    final off = Paint()
      ..strokeWidth = 2
      ..color = withA(tint, .2);
    for (var i = 0; i < _ticks; i++) {
      final s = i / _ticks;
      if (s > bk) break;
      final (o, nrm) = _edge(ctr, _w + 22, _h + 22, s);
      final on = s < n * .5;
      final len = on ? 14.0 : 8.0;
      c.drawLine(o, o + nrm * len, on ? lit : off);
    }
  }
}
