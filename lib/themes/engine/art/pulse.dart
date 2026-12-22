import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import 'motion_art.dart';

class _Dot {
  _Dot(this.a, this.r, this.k, this.s, this.q);
  final double a, r, s, q;
  final int k;
}

class PulseArt extends MotionArt {
  PulseArt() {
    final r = math.Random(203);
    for (var k = 1; k <= 8; k++) {
      final rr = 70.0 + k * 24, count = (2 * math.pi * rr / 26).round();
      for (var i = 0; i < count; i++) {
        _dots.add(_Dot(i / count * math.pi * 2 + (k.isOdd ? math.pi / count : 0), rr, k, 1.4 + r.nextDouble() * 3.6, r.nextDouble()));
      }
    }
  }

  final _dots = <_Dot>[];
  final _ring = List<double>.filled(9, 0);
  final _lit = Paint();
  final _off = Paint();
  double _phase = 0;

  static const _r = 280.0;

  @override
  bool get ambient => true;

  @override
  void resetPhase() {
    _phase = 0;
    _ring.fillRange(0, _ring.length, 0);
  }

  // The speed's digits keep a clear field, as the mode badge does: no dots
  // within 16 px of the hero, fading in over the next 24 px.
  static final _hero = ArtLayout.hero.inflate(16);
  static const _heroR = 24.0, _heroFadeLen = 24.0;

  /// 0 inside the hero's field, 1 from [_heroFadeLen] outside it: the
  /// distance to a rounded rect.
  static double _heroFade(Offset o) {
    final hw = _hero.width / 2 - _heroR, hh = _hero.height / 2 - _heroR;
    final dx = math.max((o.dx - _hero.center.dx).abs() - hw, 0.0);
    final dy = math.max((o.dy - _hero.center.dy).abs() - hh, 0.0);
    final d = math.sqrt(dx * dx + dy * dy) - _heroR;
    return clampD(d / _heroFadeLen, 0, 1);
  }

  /// Where the art stops: 16 px over the figures, at a stop as riding.
  static const _floor = ArtLayout.figuresTop - 16;

  /// A warm light behind the speed, between the mode badge and the
  /// figures, so neither has the glow under it.
  @override
  void paintUnder(Canvas c, ArtInput a) =>
      glowSpot(c, const Offset(640, 424), _floor - 424, tint, (a.light ? .18 : .26) + .2 * (a.regen ? 0 : power) + .2 * burst);

  @override
  void paint(Canvas c, ArtInput a, double dt) {
    final ctr = ArtLayout.center;
    final dot = tint, n = speed;
    final hyper = a.palette.hyper == accent ? 1.0 : 0.0;
    final sport = a.palette.sport == accent ? 1.0 : 0.0;
    final rot = hyper * 1 + sport * .4 + (a.reverse ? -.25 : 0);
    final wave = 1 + hyper * 1.2 + sport * .4;
    final dir = a.reverse ? -1 : 1;

    // The entrance: the circle draws round, the rings light from the middle.
    final t = easeOut(a.entrance);
    strokeArc(c, ctr, _r, -math.pi / 2, math.pi * 2 * t, 2, withA(a.palette.ash, .5), fadeBelow: _floor);
    const a0 = 135 * math.pi / 180;
    final sw = 270 * math.pi / 180 * n;
    if (n > .003) strokeArc(c, ctr, _r, a0, sw, 4, dot, glow: a.light ? 0 : 14, fadeBelow: _floor);

    // At a stop the ripple runs at the mode's pace (quicker in SPORT and
    // HYPER); on the move it settles to one slow beat whatever the speed.
    _phase += dt * lerpD((1 + n * 7) * wave, .8, calm) * dir;
    final turn = ambientRate;
    for (var k = 1; k <= 8; k++) {
      _ring[k] += dt * rot * (k.isOdd ? 1 : -1) * (1 + n * 1.5) * turn;
    }
    final b = burst, swing = .45 * ambientAmp;
    // On the move the disc reads at about half its parked strength: the
    // number, not the art, is the loudest thing on screen.
    final gain = lerpD(1, .5, calm);
    for (final d in _dots) {
      final on = clampD(t * 10 - d.k, 0, 1);
      if (on <= 0) continue;
      final w = .55 + swing * math.sin(d.r * .06 - _phase * 2);
      final ang = d.a + _ring[d.k] + b * .6 * (d.k.isOdd ? 1 : -1);
      final r = d.r + b * (30 + d.k * 10) * (.5 + d.q);
      final sz = d.s * (.6 + .55 * w * (.35 + n)) * on;
      final rel = ((ang - a0) % (math.pi * 2) + math.pi * 2) % (math.pi * 2);
      final at = Offset(ctr.dx + math.cos(ang) * r, ctr.dy + math.sin(ang) * r);
      final clear = _heroFade(at) * fadeAbove(at.dy + sz, _floor);
      if (clear <= 0) continue;
      final lit = rel < sw;
      final paint = lit ? _lit : _off;
      paint.color = withA(dot, (lit ? .95 : .16 + .08 * w) * gain * clear);
      c.drawCircle(at, math.max(.3, sz), paint);
    }

    if (change < changeSpan) {
      final k = changeT;
      strokeArc(c, ctr, 60 + easeOut(k) * 360, 0, math.pi * 2, 3 * (1 - k) + .5, withA(dot, .8 * (1 - k) * changeGain), fadeBelow: _floor);
    }
  }
}
