import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../engine/theme_api.dart';
import 'wild_parts.dart';
import 'wild_progress.dart';

class WildTorque extends StatelessWidget {
  const WildTorque(this.kit, {super.key});

  final ClusterKit kit;

  @override
  Widget build(BuildContext context) => kit.hero(
    (context, hero) => kit.motor((context, motor) {
      final value = hero.speed == null ? null : motor.torque;
      return _Meter(
        id: 'torque',
        label: 'TORQUE',
        value: value == null ? null : '$value Nm',
        fraction: value == null ? null : motor.torqueFraction,
        palette: kit.palette,
        accent: kit.palette.brand ?? kit.palette.bone,
      );
    }),
  );
}

class WildPower extends StatelessWidget {
  const WildPower(this.kit, {super.key});

  final ClusterKit kit;

  @override
  Widget build(BuildContext context) => kit.hero(
    (context, hero) => kit.power((context, power) {
      final reading = hero.speed == null ? null : power.kw;
      final regen = reading != null && power.fraction < 0;
      final palette = kit.palette;
      return _Meter(
        id: 'power',
        label: regen
            ? 'REGEN'
            : power.limited
            ? 'POWER LIMITED'
            : 'POWER',
        value: reading == null ? null : '${reading.toStringAsFixed(1)} kW',
        fraction: reading == null ? null : (power.fraction + 1) / 2,
        neutral: 0.5,
        palette: palette,
        accent: regen
            ? palette.normal
            : power.limited
            ? palette.warning
            : palette.brand ?? palette.bone,
      );
    }),
  );
}

class _Meter extends StatelessWidget {
  const _Meter({
    required this.id,
    required this.label,
    required this.value,
    required this.fraction,
    required this.palette,
    required this.accent,
    this.neutral,
  });

  final String id;
  final String label;
  final String? value;
  final double? fraction;
  final DashPalette palette;
  final Color accent;
  final double? neutral;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: double.infinity,
    child: Column(
      key: ValueKey('wild-$id'),
      mainAxisSize: MainAxisSize.min,
      children: [
        CustomPaint(
          key: ValueKey('wild-$id-dial'),
          size: const Size(114, 63),
          painter: _Dial(fraction, accent, palette.slate, neutral),
        ),
        Text(
          value ?? '—',
          key: ValueKey('wild-value-$label'),
          style: wildText(39, palette.bone, weight: FontWeight.w800),
        ),
        const SizedBox(height: 6),
        WildProgress(
          key: ValueKey('wild-$id-progress'),
          fraction: fraction,
          fill: accent,
          track: palette.slate,
          neutral: neutral,
          label: label,
          value: value ?? 'Unavailable',
        ),
        Text(label, style: wildText(21, palette.ash)),
      ],
    ),
  );
}

class _Dial extends CustomPainter {
  const _Dial(this.fraction, this.accent, this.track, this.neutral);

  final double? fraction;
  final Color accent;
  final Color track;
  final double? neutral;

  @override
  void paint(Canvas canvas, Size size) {
    final pivot = Offset(size.width / 2, size.height - 4);
    const radius = 48.0;
    final arc = Rect.fromCircle(center: pivot, radius: radius);
    final pen = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round
      ..color = track;
    canvas.drawArc(arc, math.pi, math.pi, false, pen);

    Offset onDial(double angle, double distance) =>
        pivot + Offset(math.cos(angle), math.sin(angle)) * distance;

    final start = math.pi * (1 + (neutral ?? 0));
    if (neutral != null) {
      canvas.drawLine(
        onDial(start, radius - 6),
        onDial(start, radius + 4),
        pen,
      );
    }
    if (fraction case final reading?) {
      final angle = math.pi * (1 + reading);
      pen.color = accent.withValues(alpha: 0.44);
      canvas.drawArc(
        arc,
        math.min(start, angle),
        (angle - start).abs(),
        false,
        pen,
      );
      canvas.drawLine(pivot, onDial(angle, radius - 8), pen);
      canvas.drawCircle(pivot, 4, Paint()..color = pen.color);
    }
  }

  @override
  bool shouldRepaint(_Dial old) =>
      old.fraction != fraction ||
      old.accent != accent ||
      old.track != track ||
      old.neutral != neutral;
}
