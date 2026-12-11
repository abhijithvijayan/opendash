import 'dart:math' as math;

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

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
    final soc = charge.hasTelemetry ? charge.soc?.clamp(0, 100) : null;
    final fraction = (soc ?? 0) / 100;
    final motion =
        !MediaQuery.disableAnimationsOf(context) &&
        !MediaQuery.reduceMotionOf(context);
    final active = charge.charging && !charge.complete && charge.hasTelemetry;
    return Stack(
      key: const ValueKey('wild-charge-art'),
      clipBehavior: Clip.none,
      children: [
        Positioned.fill(
          child: _ChargingBotany(
            fraction: fraction,
            motion: motion,
            palette: palette,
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
                soc == null ? '—' : '${charge.shownSoc}${charge.tenth ?? ''}%',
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
    final status = charge.hasTelemetry ? charge.status : 'Charge status unavailable';
    final color = !charge.hasTelemetry || charge.notCharging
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
            if (charge.notCharging && charge.hasTelemetry)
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
                  charge.hasTelemetry ? value ?? '—' : '—',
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
    required this.palette,
    required this.vine,
    required this.particle,
  });

  final double fraction;
  final bool motion;
  final DashPalette palette;
  final Widget vine, particle;

  // The local positions correspond to actual points on the winding stems.
  // Buds hang down in screen space while shoots fan out from the ring.
  static const _ornaments = [
    _VineOrnament('broad', 0, 0.19, Size(70, 73), -91),
    _VineOrnament('buds', 0, 0.36, Size(24, 42), 167, front: true),
    _VineOrnament('curl', 0, 0.55, Size(34, 42), -74, front: true),
    _VineOrnament('paired', 0, 0.83, Size(68, 56), -68),
    _VineOrnament('tropical', 0, 0.92, Size(51, 45), -133),
    _VineOrnament('buds', 1, 0.12, Size(24, 36), 172),
    _VineOrnament('sprout', 1, 0.35, Size(35, 43), -28, front: true),
    _VineOrnament('tropical', 1, 0.68, Size(71, 57), -37),
    _VineOrnament('buds', 1, 0.83, Size(25, 35), 183, front: true),
    _VineOrnament('curl', 2, 0.15, Size(34, 40), 21),
    _VineOrnament('broad', 2, 0.29, Size(50, 47), 113),
    _VineOrnament('paired', 2, 0.48, Size(70, 62), 51),
    _VineOrnament('sprout', 2, 0.67, Size(36, 49), 42, front: true),
    _VineOrnament('buds', 2, 0.79, Size(24, 37), 165, front: true),
    _VineOrnament('broad', 3, 0.21, Size(67, 63), 74),
    _VineOrnament('tropical', 3, 0.41, Size(47, 42), 212),
    _VineOrnament('sprout', 3, 0.51, Size(32, 43), 88, front: true),
    _VineOrnament('paired', 3, 0.80, Size(50, 51), 105),
  ];

  static const _birdContact = 0.022;
  static const _monkeyContact = 0.352;

  @override
  Widget build(BuildContext context) => Stack(
    clipBehavior: Clip.none,
    children: [
      Positioned.fromRect(
        rect: const Rect.fromLTWH(74, 431, 442, 170),
        child: _BotanicalArt(
          'woven-branch',
          key: const ValueKey('wild-charge-wood'),
        ),
      ),
      Positioned.fill(child: _weave(front: false)),
      for (final leaf in _ornaments)
        if (!leaf.front) _ornament(leaf),
      Positioned.fill(
        child: RepaintBoundary(
          child: CustomPaint(
            key: const ValueKey('wild-charge-track'),
            painter: _VineTrack(palette),
          ),
        ),
      ),
      Positioned.fill(child: vine),
      Positioned.fill(child: particle),
      Positioned.fill(child: _weave(front: true)),
      for (final leaf in _ornaments)
        if (leaf.front) _ornament(leaf),
      _sprite(
        id: 'tiger',
        name: 'scene-tiger',
        position: _Vine.point(1) + const Offset(-48, -43),
        size: const Size(172, 229),
        pin: const Alignment(-0.16, -0.96),
        visible: fraction >= 0.90,
        artworkClip: _tigerSilhouette,
      ),
      _sprite(
        id: 'foreground-monstera',
        name: 'leaf-monstera',
        position: const Offset(438, 574),
        size: const Size(69, 66),
        pin: Alignment.bottomCenter,
        turn: _radians(-38),
        visible: fraction >= 0.90,
      ),
      _sprite(
        id: 'kingfisher',
        name: 'scene-kingfisher',
        position: _Vine.point(_birdContact),
        size: const Size(122, 157),
        // The closed hooks are woven into the painted leaf stems.
        pin: const Alignment(0.27, 0.35),
        turn: _radians(-6),
        visible: fraction >= 0.20,
      ),
      _sprite(
        id: 'monkey',
        name: 'scene-monkey',
        position: _Vine.point(_monkeyContact, 2),
        size: const Size(183, 123),
        // The planted back foot anchors the cutout. The wrists already
        // rise diagonally in the artwork, so the head stays upright.
        pin: const Alignment(0.22, 0.44),
        turn: _radians(4),
        visible: fraction >= 0.40,
        artworkClip: _monkeySilhouette,
      ),
    ],
  );

  Widget _weave({required bool front}) => RepaintBoundary(
    child: CustomPaint(painter: _VineWeave(palette, front: front)),
  );

  Widget _ornament(_VineOrnament leaf) {
    final stem = _VineWeave.runs[leaf.run].point(leaf.along);
    const root = Alignment.bottomCenter;
    return Positioned.fromRect(
      rect: (stem - root.alongSize(leaf.size)) & leaf.size,
      child: Transform.rotate(
        alignment: root,
        angle: _radians(leaf.turn),
        child: _BotanicalArt('woven-${leaf.name}'),
      ),
    );
  }

  // Trim background leaves out of the existing cutouts. The coordinates
  // follow the animal outlines in the source artwork's unit rectangle.
  static Path _monkeySilhouette() => Path()
    ..moveTo(0.52, 0)
    ..cubicTo(0.455, 0.06, 0.448, 0.197, 0.406, 0.263)
    ..cubicTo(0.351, 0.339, 0.321, 0.435, 0.291, 0.537)
    ..lineTo(0.20, 0.44)
    ..lineTo(0, 0.44)
    ..lineTo(0, 1)
    ..lineTo(1, 1)
    ..lineTo(1, 0)
    ..close();

  static Path _tigerSilhouette() => Path()
    ..lineTo(1, 0)
    ..lineTo(1, 0.25)
    ..lineTo(0.868, 0.25)
    ..cubicTo(0.888, 0.367, 0.885, 0.502, 0.905, 0.594)
    ..cubicTo(0.928, 0.67, 0.971, 0.724, 0.976, 0.795)
    ..lineTo(1, 0.795)
    ..lineTo(1, 1)
    ..lineTo(0, 1)
    ..close();

  Widget _sprite({
    required String id,
    required String name,
    required Offset position,
    required Size size,
    required bool visible,
    Alignment pin = Alignment.center,
    double turn = 0,
    Path Function()? artworkClip,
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
          artworkClip: artworkClip,
        ),
      ),
    );
  }
}

class _ArtworkClipper extends CustomClipper<Path> {
  const _ArtworkClipper(this.silhouette);

  final Path Function() silhouette;

  @override
  Path getClip(Size size) => silhouette().transform(
    Matrix4.diagonal3Values(size.width, size.height, 1).storage,
  );

  @override
  bool shouldReclip(_ArtworkClipper oldClipper) =>
      oldClipper.silhouette != silhouette;
}

double _radians(double degrees) => degrees * math.pi / 180;

class _VineOrnament {
  const _VineOrnament(
    this.name,
    this.run,
    this.along,
    this.size,
    this.turn, {
    this.front = false,
  });

  final String name;
  final int run;
  final double along, turn;
  final Size size;
  final bool front;
}

class _BotanicalArt extends StatelessWidget {
  const _BotanicalArt(this.name, {super.key});

  final String name;

  @override
  Widget build(BuildContext context) => Image.asset(
    'assets/themes/wild/charging/$name.webp',
    fit: BoxFit.contain,
    alignment: Alignment.bottomCenter,
    excludeFromSemantics: true,
  );
}

class _ChargeSprite extends StatelessWidget {
  const _ChargeSprite({
    required this.name,
    required this.id,
    required this.visible,
    required this.motion,
    required this.anchor,
    this.artworkClip,
  });

  final String name;
  final String id;
  final bool visible, motion;
  final Alignment anchor;
  final Path Function()? artworkClip;

  @override
  Widget build(BuildContext context) {
    final duration = motion ? const Duration(milliseconds: 360) : Duration.zero;
    final clip = artworkClip;
    final image = _BotanicalArt(name);
    return IgnorePointer(
      child: AnimatedOpacity(
        key: ValueKey('wild-charge-sprite-$id'),
        opacity: visible ? 1 : 0,
        duration: duration,
        curve: Curves.easeOut,
        child: AnimatedScale(
          scale: visible ? 1 : 0.87,
          alignment: anchor,
          duration: duration,
          curve: Curves.easeOutCubic,
          child: clip == null
              ? image
              : ClipPath(clipper: _ArtworkClipper(clip), child: image),
        ),
      ),
    );
  }
}

abstract final class _Vine {
  static const center = Offset(295, 318);
  static const radius = 237.0;
  static const stroke = 18.0;
  static const start = 5 * math.pi / 6;
  static const sweep = 4 * math.pi / 3;
  static final circle = Rect.fromCircle(center: center, radius: radius);

  static double angle(double fraction) => start + sweep * fraction;

  static Offset point(double fraction, [double radial = 0]) =>
      atAngle(angle(fraction), radial);

  static Offset atAngle(double angle, [double radial = 0]) =>
      center + Offset(math.cos(angle), math.sin(angle)) * (radius + radial);

  static Paint tube(double width, Color body, Color edge, Color highlight) {
    final outside = radius + width / 2;
    final inside = (radius - width / 2) / outside;
    return Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..strokeCap = StrokeCap.round
      ..shader = RadialGradient(
        colors: [edge, body, highlight, edge],
        stops: [
          inside,
          inside + (1 - inside) * 0.32,
          inside + (1 - inside) * 0.62,
          1,
        ],
      ).createShader(Rect.fromCircle(center: center, radius: outside));
  }
}

class _VineRun {
  const _VineRun(this.start, this.end, this.crossings, this.reach, this.width);

  final double start, end, reach, width;
  final int crossings;

  Offset point(double along) {
    final taper = math.sin(math.pi * along);
    final spread = reach * (0.40 + 0.60 * math.sqrt(taper)) + 2.5 * taper;
    final radial = spread * math.cos(along * crossings * math.pi);
    final travel = along + 0.026 * math.sin(along * 4 * math.pi);
    return _Vine.point(start + (end - start) * travel, radial);
  }
}

class _VineWeave extends CustomPainter {
  const _VineWeave(this.palette, {required this.front});

  final DashPalette palette;
  final bool front;

  static const runs = [
    _VineRun(0, 0.28, 5, 12, 3.8),
    _VineRun(0.245, 0.54, 6, 12, 3.3),
    _VineRun(0.505, 0.76, 5, 11, 3.1),
    _VineRun(0.725, 1, 5, 12, 3.6),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final green = Color.lerp(palette.eco, palette.brand, 0.40)!;
    final leaf = Color.lerp(green, const Color(0xFF7D8E40), 0.48)!;
    final edge = Color.lerp(leaf, palette.ink, palette.isLight ? 0.26 : 0.62)!;
    final body = Color.lerp(leaf, edge, front ? 0.35 : 0.48)!;
    final gleam = Color.lerp(body, palette.charging, 0.30)!;
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    for (final run in runs) {
      // One half-turn is behind the charging stem and the next is in front.
      for (
        var crossing = front ? 0 : 1;
        crossing < run.crossings;
        crossing += 2
      ) {
        final start = run.point(crossing / run.crossings);
        final strand = Path()..moveTo(start.dx, start.dy);
        const samples = 18;
        for (var step = 1; step <= samples; step++) {
          final point = run.point((crossing + step / samples) / run.crossings);
          strand.lineTo(point.dx, point.dy);
        }
        canvas.drawPath(
          strand,
          stroke
            ..color = edge
            ..strokeWidth = run.width + 1.3,
        );
        canvas.drawPath(
          strand,
          stroke
            ..color = body
            ..strokeWidth = run.width,
        );
        canvas.drawPath(
          strand.shift(const Offset(-0.45, -0.55)),
          stroke
            ..color = gleam
            ..strokeWidth = 0.85,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_VineWeave old) =>
      old.palette != palette || old.front != front;
}

class _VineTrack extends CustomPainter {
  const _VineTrack(this.palette);
  final DashPalette palette;

  @override
  void paint(Canvas canvas, Size size) {
    final muted = Color.lerp(palette.slate, palette.ink, 0.20)!;
    canvas.drawArc(
      _Vine.circle,
      _Vine.start,
      _Vine.sweep,
      false,
      _Vine.tube(
        12,
        muted,
        Color.lerp(muted, palette.ink, 0.27)!,
        Color.lerp(muted, palette.bone, 0.17)!,
      ),
    );
  }

  @override
  bool shouldRepaint(_VineTrack old) => old.palette != palette;
}

class _VinePainter extends CustomPainter {
  const _VinePainter(this.fraction, this.palette);

  final double fraction;
  final DashPalette palette;

  @override
  void paint(Canvas canvas, Size size) {
    if (fraction <= 0) return;
    final eco = HSLColor.fromColor(palette.eco);
    final green = eco
        .withHue(eco.hue - 17)
        .withSaturation(eco.saturation * (palette.isLight ? 0.86 : 0.73))
        .withLightness(eco.lightness * (palette.isLight ? 1.04 : 0.80))
        .toColor();
    canvas.drawArc(
      _Vine.circle,
      _Vine.start,
      _Vine.sweep * fraction,
      false,
      _Vine.tube(
        _Vine.stroke,
        green,
        Color.lerp(green, const Color(0xFF000000), 0.21)!,
        Color.lerp(green, palette.charging, 0.23)!,
      ),
    );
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
