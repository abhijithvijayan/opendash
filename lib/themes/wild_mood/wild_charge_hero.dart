import 'dart:math' as math;

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../../theme/tokens.dart' show DashTouch;
import '../engine/theme_api.dart';
import 'wild_parts.dart';

class WildChargeHero extends StatelessWidget {
  const WildChargeHero(this.kit, this.charge, {super.key});

  final ClusterKit kit;
  final ChargingView charge;

  // The dashboard canvas scales this design rectangle with both side widgets.
  static const bounds = Rect.fromLTWH(345, 32, 590, 590);

  @override
  Widget build(BuildContext context) {
    final palette = kit.palette;
    final soc = charge.stale ? null : charge.soc?.clamp(0, 100);
    final fraction = (soc ?? 0) / 100;
    final motion =
        !MediaQuery.disableAnimationsOf(context) &&
        !MediaQuery.reduceMotionOf(context);
    final active = charge.charging && !charge.complete && !charge.stale;
    return Stack(
      key: const ValueKey('wild-charge-art'),
      clipBehavior: Clip.none,
      children: [
        Positioned.fill(
          child: RepaintBoundary(
            child: CustomPaint(
              key: const ValueKey('wild-charge-track'),
              painter: _VineTrack(palette.slate),
            ),
          ),
        ),
        Positioned.fill(
          child: _ChargingBotany(
            fraction: fraction,
            motion: motion,
            vine: RepaintBoundary(
              child: CustomPaint(
                key: const ValueKey('wild-charge-vine'),
                painter: _VinePainter(fraction, palette),
              ),
            ),
            particle: _ChargingParticle(
              fraction: fraction,
              lit: active && fraction > 0,
              motion: motion,
              palette: palette,
            ),
          ),
        ),
        Positioned(
          top: 157,
          left: 110,
          right: 110,
          height: 125,
          child: Center(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                soc == null ? '—' : '$soc%',
                key: const ValueKey('wild-charge-soc'),
                style: wildText(
                  130,
                  palette.bone,
                  weight: FontWeight.w800,
                ).copyWith(height: 0.88),
              ),
            ),
          ),
        ),
        Positioned(top: 265, left: 85, right: 85, child: _status(palette)),
        Positioned(
          top: 336,
          left: 145,
          right: 145,
          height: 2,
          child: _divider(palette),
        ),
        Positioned(
          top: 355,
          left: 124,
          right: 124,
          height: 60,
          child: Row(
            children: [
              _milestone(
                palette,
                soc != null && soc >= 80 ? 'Reached' : charge.to80At,
                soc != null && soc >= 80 ? '80%' : '80% at',
                '80',
              ),
              SizedBox(width: 2, height: 52, child: _divider(palette)),
              _milestone(
                palette,
                soc == 100 ? 'Reached' : charge.fullAt,
                soc == 100 ? '100%' : '100% at',
                '100',
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _status(DashPalette palette) {
    final status = charge.stale ? 'Charge status unavailable' : charge.status;
    final color = charge.stale || charge.notCharging
        ? palette.warning
        : palette.charging;
    return kit.chargeLimitKey(
      SizedBox(
        height: DashTouch.min,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  status,
                  key: const ValueKey('wild-charge-label'),
                  maxLines: 1,
                  style: wildText(35, color, weight: FontWeight.w700),
                ),
              ),
            ),
            if (charge.notCharging && !charge.stale)
              Text(
                'Check charger connection',
                style: wildText(20, palette.ash),
              ),
          ],
        ),
      ),
    );
  }

  Widget _divider(DashPalette palette) => DecoratedBox(
    decoration: BoxDecoration(
      color: palette.slate,
      borderRadius: BorderRadius.circular(1),
    ),
  );

  Widget _milestone(
    DashPalette palette,
    String? value,
    String label,
    String id,
  ) => Expanded(
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          SizedBox(
            height: 32,
            child: Center(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  charge.stale ? '—' : value ?? '—',
                  key: ValueKey('wild-charge-eta-$id'),
                  maxLines: 1,
                  style: wildText(28, palette.bone, weight: FontWeight.w700),
                ),
              ),
            ),
          ),
          const SizedBox(height: 3),
          Text(label, style: wildText(20, palette.ash)),
        ],
      ),
    ),
  );
}

class _ChargingBotany extends StatelessWidget {
  const _ChargingBotany({
    required this.fraction,
    required this.motion,
    required this.vine,
    required this.particle,
  });

  final double fraction;
  final bool motion;
  final Widget vine, particle;

  // A cluster's anchor is also its reveal threshold. Rotations tip the
  // cutouts relative to the vine's outward normal at that position.
  static const _arcLeaves = [
    // Kingfisher perch.
    _ArcLeaf(
      'perch',
      0.018,
      74,
      64,
      49,
      pin: Alignment(0.17, 0.98),
      behind: true,
    ),
    _ArcLeaf(
      'pointed',
      0.064,
      16,
      50,
      69,
      pin: Alignment(-0.12, 1),
      behind: true,
    ),
    _ArcLeaf('layered', 0.097, 58, 54, 21, pin: Alignment(0.32, 0.99)),
    // The smaller shoots give the left-hand slope some breathing room.
    _ArcLeaf(
      'paired',
      0.179,
      35,
      24,
      31,
      pin: Alignment(-0.04, 1),
      behind: true,
    ),
    _ArcLeaf('emerging', 0.196, 8, 26, 57, pin: Alignment(-0.20, 1)),
    _ArcLeaf(
      'oval',
      0.268,
      36,
      43,
      -19,
      pin: Alignment(-0.68, 1),
      behind: true,
    ),
    // Stems beyond the monkey's hands, with nothing beneath the seat.
    _ArcLeaf(
      'sprig',
      0.435,
      63,
      43,
      -16,
      pin: Alignment(0.05, 1),
      behind: true,
    ),
    _ArcLeaf('emerging', 0.481, 8, 27, 10, pin: Alignment(-0.20, 1)),
    _ArcLeaf('paired', 0.565, 33, 23, 150, pin: Alignment(-0.04, 1)),
    _ArcLeaf(
      'pointed',
      0.601,
      15,
      48,
      36,
      pin: Alignment(-0.12, 1),
      behind: true,
    ),
    // Layered crown and lighter foliage approaching the right endpoint.
    _ArcLeaf('fan', 0.652, 71, 60, -17, pin: Alignment(0.03, 1), behind: true),
    _ArcLeaf('branching', 0.691, 50, 51, 16, pin: Alignment(0.07, 1)),
    _ArcLeaf(
      'curved',
      0.795,
      30,
      41,
      18,
      pin: Alignment(0.45, 1),
      behind: true,
    ),
    _ArcLeaf('oval', 0.893, 21, 25, -27, pin: Alignment(-0.68, 1)),
    _ArcLeaf(
      'emerging',
      0.962,
      8,
      29,
      -20,
      pin: Alignment(-0.20, 1),
      behind: true,
    ),
  ];

  // The fallen leaves trace the open section in three wildlife stages,
  // with some radial variation and overlap where they meet the tiger.
  static const _fallen = [
    _FallenLeaf('oval', 140, -2, Size(23, 28), -56, 0, 0.81),
    _FallenLeaf('paired', 133, -12, Size(27, 19), -63, 0, 0.66),
    _FallenLeaf('curved', 127, -2, Size(22, 31), -59, 0.45, 0.79),
    _FallenLeaf('pointed', 119, -13, Size(10, 31), -65, 0.45, 0.62),
    _FallenLeaf('oval', 111, -6, Size(25, 30), -52, 0.45, 0.83),
    _FallenLeaf('curved', 103, -7, Size(23, 32), -77, 0.45, 0.74),
    _FallenLeaf('paired', 96, -2, Size(34, 24), 79, 0.90, 0.79),
    _FallenLeaf('oval', 89, 2, Size(25, 30), 59, 0.90, 0.64),
    _FallenLeaf('pointed', 83, 9, Size(13, 38), 60, 0.90, 0.91),
    _FallenLeaf('curved', 78, 0, Size(26, 36), 68, 0.90, 0.86),
    _FallenLeaf('paired', 73, 8, Size(40, 28), 63, 0.90, 0.80),
    _FallenLeaf('fan', 68, 13, Size(43, 36), 48, 0.90, 0.96),
    _FallenLeaf('oval', 62, 7, Size(33, 39), 39, 0.90, 0.93),
  ];

  static const _birdContact = 0.018;
  static const _monkeyContact = 0.378;

  @override
  Widget build(BuildContext context) => Stack(
    clipBehavior: Clip.none,
    children: [
      for (final (index, leaf) in _arcLeaves.indexed)
        if (leaf.behind) _growing(index, leaf),
      for (final (index, leaf) in _fallen.indexed)
        _sprite(
          id: 'fallen-$index',
          name: 'leaf-${leaf.name}',
          position: _Vine.atAngle(_radians(leaf.angle), leaf.radial),
          size: leaf.size,
          visible: fraction > 0 && fraction >= leaf.stage,
          turn: _radians(leaf.turn),
          strength: leaf.strength,
        ),
      // Behind the tiger's shoulder, separate from the foreground cutout.
      _sprite(
        name: 'leaf-monstera-cluster',
        position: _Vine.atAngle(_radians(50), 38) + const Offset(12, 17),
        size: const Size(76, 72),
        pin: Alignment.bottomCenter,
        turn: _radians(-13),
        visible: fraction >= 0.90,
      ),
      Positioned.fill(child: vine),
      for (final (index, leaf) in _arcLeaves.indexed)
        if (!leaf.behind) _growing(index, leaf),
      Positioned.fill(child: particle),
      _sprite(
        name: 'kingfisher',
        position: _Vine.point(_birdContact),
        size: const Size(91, 112),
        // Midpoint between the two hooks of the claws.
        pin: const Alignment(-0.13, 0.41),
        turn: _Vine.angle(_birdContact) - _radians(162),
        visible: fraction > 0,
      ),
      _sprite(
        name: 'monkey',
        position: _Vine.point(_monkeyContact, 3.5),
        size: const Size(172, 115),
        // Between the planted foot and wrist, on the arc's tangent.
        pin: const Alignment(0.43, 0.87),
        turn: _Vine.angle(_monkeyContact) + math.pi / 2,
        visible: fraction >= 0.45,
      ),
      _sprite(
        name: 'tiger',
        position: _Vine.point(1) + const Offset(9, 11),
        size: const Size(219, 154),
        pin: const Alignment(0.38, -0.88),
        visible: fraction >= 0.90,
      ),
      _sprite(
        name: 'leaf-monstera',
        position: _Vine.atAngle(_radians(60), 24) + const Offset(26, 20),
        size: const Size(57, 58),
        pin: const Alignment(-0.22, 0.98),
        turn: _radians(-43),
        visible: fraction >= 0.90,
      ),
    ],
  );

  Widget _growing(int index, _ArcLeaf leaf) => _sprite(
    id: 'leaf-$index',
    name: leaf.name == 'sprig' ? 'leaves' : 'leaf-${leaf.name}',
    position: _Vine.point(leaf.progress, -2),
    size: Size(leaf.width, leaf.height),
    pin: leaf.pin,
    turn: _Vine.angle(leaf.progress) + math.pi / 2 + _radians(leaf.turn),
    visible: fraction >= leaf.progress,
  );

  Widget _sprite({
    String? id,
    required String name,
    required Offset position,
    required Size size,
    required bool visible,
    Alignment pin = Alignment.center,
    double turn = 0,
    double strength = 1,
  }) {
    // The pin describes a point on the artwork, such as toes or a stem,
    // so entrance scaling and rotation keep that point on the vine.
    return Positioned.fromRect(
      rect: (position - pin.alongSize(size)) & size,
      child: Transform.rotate(
        angle: turn,
        alignment: pin,
        child: _ChargeSprite(
          name: name,
          id: id,
          visible: visible,
          motion: motion,
          anchor: pin,
          strength: strength,
        ),
      ),
    );
  }
}

double _radians(double degrees) => degrees * math.pi / 180;

class _ArcLeaf {
  const _ArcLeaf(
    this.name,
    this.progress,
    this.width,
    this.height,
    this.turn, {
    this.pin = Alignment.bottomCenter,
    this.behind = false,
  });

  final String name;
  final double progress, width, height, turn;
  final Alignment pin;
  final bool behind;
}

class _FallenLeaf {
  const _FallenLeaf(
    this.name,
    this.angle,
    this.radial,
    this.size,
    this.turn,
    this.stage,
    this.strength,
  );

  final String name;
  final Size size;
  final double angle, radial, turn, stage, strength;
}

class _ChargeSprite extends StatelessWidget {
  const _ChargeSprite({
    required this.name,
    this.id,
    required this.visible,
    required this.motion,
    required this.anchor,
    required this.strength,
  });

  final String name;
  final String? id;
  final bool visible, motion;
  final Alignment anchor;
  final double strength;

  @override
  Widget build(BuildContext context) {
    final duration = motion ? const Duration(milliseconds: 360) : Duration.zero;
    return IgnorePointer(
      child: AnimatedOpacity(
        key: ValueKey('wild-charge-sprite-${id ?? name}'),
        opacity: visible ? strength : 0,
        duration: duration,
        curve: Curves.easeOut,
        child: AnimatedScale(
          scale: visible ? 1 : 0.87,
          alignment: anchor,
          duration: duration,
          curve: Curves.easeOutCubic,
          child: Image.asset(
            'assets/themes/wild/charging/$name.webp',
            fit: BoxFit.contain,
            excludeFromSemantics: true,
          ),
        ),
      ),
    );
  }
}

abstract final class _Vine {
  static const center = Offset(295, 318);
  static const radius = 237.0;
  static const stroke = 15.0;
  static const start = 5 * math.pi / 6;
  static const sweep = 4 * math.pi / 3;
  static final circle = Rect.fromCircle(center: center, radius: radius);

  static double angle(double fraction) => start + sweep * fraction;

  static Offset point(double fraction, [double radial = 0]) =>
      atAngle(angle(fraction), radial);

  static Offset atAngle(double angle, [double radial = 0]) =>
      center + Offset(math.cos(angle), math.sin(angle)) * (radius + radial);
}

class _VineTrack extends CustomPainter {
  const _VineTrack(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawArc(
      _Vine.circle,
      _Vine.start,
      _Vine.sweep,
      false,
      Paint()
        ..color = color.withValues(alpha: 0.8)
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = 6,
    );
  }

  @override
  bool shouldRepaint(_VineTrack old) => old.color != color;
}

class _VinePainter extends CustomPainter {
  const _VinePainter(this.fraction, this.palette);

  final double fraction;
  final DashPalette palette;

  @override
  void paint(Canvas canvas, Size size) {
    if (fraction <= 0) return;
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    final eco = HSLColor.fromColor(palette.eco);
    final green = eco
        .withHue(eco.hue - 13)
        .withSaturation(eco.saturation * 0.93)
        .withLightness(eco.lightness * (palette.isLight ? 0.94 : 0.80))
        .toColor();
    p
      ..strokeWidth = _Vine.stroke
      ..shader = SweepGradient(
        transform: const GradientRotation(_Vine.start),
        endAngle: _Vine.sweep,
        colors: [
          Color.lerp(green, palette.ink, 0.12)!,
          Color.lerp(green, palette.brand ?? palette.charging, 0.10)!,
          green,
        ],
      ).createShader(_Vine.circle);
    canvas.drawArc(_Vine.circle, _Vine.start, _Vine.sweep * fraction, false, p);
  }

  @override
  bool shouldRepaint(_VinePainter old) =>
      old.fraction != fraction || old.palette != palette;
}

class _ChargingParticle extends StatefulWidget {
  const _ChargingParticle({
    required this.fraction,
    required this.lit,
    required this.motion,
    required this.palette,
  });

  final double fraction;
  final bool lit, motion;
  final DashPalette palette;

  @override
  State<_ChargingParticle> createState() => _ChargingParticleState();
}

class _ChargingParticleState extends State<_ChargingParticle>
    with SingleTickerProviderStateMixin {
  final _position = ValueNotifier<double>(0);
  late final Ticker _ticker = createTicker(_tick);
  Duration? _lastFrame;
  double _phase = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncTicker();
  }

  @override
  void didUpdateWidget(_ChargingParticle old) {
    super.didUpdateWidget(old);
    if (old.fraction != widget.fraction) {
      // Preserve the distance already travelled. Only clamp when a lower
      // reading moves the end of the active arc behind the particle.
      final end = widget.fraction;
      final reverse = _phase >= old.fraction;
      _position.value = _position.value.clamp(0.0, end);
      if (end > 0) {
        final t = math.acos(1 - 2 * _position.value / end) / math.pi;
        _phase = end * (reverse ? 2 - t : t);
      } else {
        _phase = 0;
      }
    }
    _syncTicker();
  }

  void _syncTicker() {
    if (widget.lit && widget.motion && TickerMode.of(context)) {
      if (!_ticker.isActive) {
        _lastFrame = null;
        _ticker.start();
      }
    } else {
      _ticker.stop();
      if (!widget.motion) {
        _position.value = 0;
        _phase = 0;
      }
    }
  }

  void _tick(Duration elapsed) {
    final previous = _lastFrame ?? elapsed;
    _lastFrame = elapsed;
    final end = widget.fraction;
    if (end <= 0) return;
    // The phase is measured in full arcs. A full one-way sweep is 3 s;
    // shorter ranges take proportionally less time. Cosine gives both
    // endpoints zero velocity and avoids a discontinuity on reversal.
    _phase =
        (_phase + (elapsed - previous).inMicroseconds / 3000000) % (2 * end);
    _position.value = end * (1 - math.cos(math.pi * _phase / end)) / 2;
  }

  @override
  void dispose() {
    _ticker.dispose();
    _position.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.lit) return const SizedBox.shrink();
    return RepaintBoundary(
      child: CustomPaint(
        key: const ValueKey('wild-charge-particle'),
        painter: _ParticlePainter(_position, widget.palette),
        willChange: widget.motion,
      ),
    );
  }
}

class _ParticlePainter extends CustomPainter {
  _ParticlePainter(this.position, this.palette) : super(repaint: position);

  final ValueNotifier<double> position;
  final DashPalette palette;

  @override
  void paint(Canvas canvas, Size size) {
    final center = _Vine.point(position.value);
    final lime = HSLColor.fromColor(palette.eco)
        .withHue(88)
        .withSaturation(0.90)
        .withLightness(palette.isLight ? 0.52 : 0.62)
        .toColor();
    const glow = 21.0;
    canvas.drawCircle(
      center,
      glow,
      Paint()
        ..shader = RadialGradient(
          colors: [
            lime.withValues(alpha: palette.isLight ? 0.45 : 0.62),
            lime.withValues(alpha: 0),
          ],
        ).createShader(Rect.fromCircle(center: center, radius: glow)),
    );
    canvas.drawCircle(center, 9, Paint()..color = lime);
    canvas.drawCircle(
      center,
      5,
      Paint()..color = Color.lerp(lime, const Color(0xFFFFFFFF), 0.70)!,
    );
  }

  @override
  bool shouldRepaint(_ParticlePainter old) =>
      old.position != position || old.palette != palette;
}
