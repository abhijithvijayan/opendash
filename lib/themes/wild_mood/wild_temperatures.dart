import 'package:flutter/widgets.dart';

import '../engine/theme_api.dart';
import 'wild_parts.dart';
import 'wild_readout_pair.dart';

class WildTemperatures extends StatelessWidget {
  const WildTemperatures(this.kit, {super.key});

  final ClusterKit kit;

  @override
  Widget build(BuildContext context) => kit.temps((context, temperatures, _) {
    final palette = kit.palette;
    WildReadoutRow row(_TemperatureKind kind, TempView temperature) {
      final label = kind.name.toUpperCase();
      return WildReadoutRow(
        label: label,
        value: wildTemp(temperature.text, temperatures.unit),
        palette: palette,
        iconKey: ValueKey('wild-temperature-icon-$label'),
        icon: (ink, tint) =>
            CustomPaint(painter: _TemperatureIcon(kind, ink, tint)),
        level: temperature.level,
      );
    }

    return WildReadoutPair(
      width: 232,
      first: row(_TemperatureKind.motor, temperatures.motor),
      second: row(_TemperatureKind.battery, temperatures.pack),
      palette: palette,
      readoutsKey: const ValueKey('wild-temperatures'),
      dividerKey: const ValueKey('wild-temperature-divider'),
      dividerFraction: 0.88,
    );
  });
}

enum _TemperatureKind { motor, battery }

class _TemperatureIcon extends CustomPainter {
  const _TemperatureIcon(this.kind, this.ink, this.tint);

  final _TemperatureKind kind;
  final Color ink;
  final Color tint;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = ink;
    canvas.save();
    canvas.scale(size.width / 40, size.height / 40);
    switch (kind) {
      case _TemperatureKind.motor:
        _motor(canvas, paint);
      case _TemperatureKind.battery:
        _battery(canvas, paint);
    }
    canvas.restore();
  }

  void _motor(Canvas canvas, Paint paint) {
    // Motor end bell, finned housing, output shaft and mounting feet.
    canvas.drawPath(
      Path()
        ..moveTo(8, 11)
        ..quadraticBezierTo(2, 12, 2, 18)
        ..lineTo(2, 24)
        ..quadraticBezierTo(2, 30, 8, 30)
        ..close(),
      paint,
    );
    canvas.drawRRect(RRect.fromLTRBXY(9.5, 10, 31, 31, 3, 3), paint);
    canvas.drawRRect(RRect.fromLTRBXY(32.5, 15, 35, 26, 1, 1), paint);
    canvas.drawRRect(RRect.fromLTRBXY(36, 18, 39, 23, 1, 1), paint);
    canvas.drawRRect(RRect.fromLTRBXY(10, 30, 16, 35, 1, 1), paint);
    canvas.drawRRect(RRect.fromLTRBXY(24.5, 30, 30.5, 35, 1, 1), paint);

    canvas.drawCircle(
      const Offset(20, 7),
      2.7,
      Paint()
        ..color = ink
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.7,
    );
    final fin = Paint()
      ..color = tint
      ..strokeWidth = 1.6
      ..strokeCap = StrokeCap.round;
    for (final y in [14.5, 18.5, 22.5, 26.5]) {
      canvas.drawLine(Offset(13, y), Offset(27, y), fin);
    }
  }

  void _battery(Canvas canvas, Paint paint) {
    canvas.drawRRect(
      RRect.fromLTRBXY(2.5, 10, 33, 30, 4, 4),
      Paint()
        ..color = ink
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.1,
    );
    canvas.drawRRect(RRect.fromLTRBXY(35, 15.5, 39, 24.5, 2, 2), paint);
    canvas.drawPath(
      Path()
        ..moveTo(20, 12.8)
        ..lineTo(13.2, 21.5)
        ..lineTo(18, 21.5)
        ..lineTo(16.3, 27.2)
        ..lineTo(23, 18.3)
        ..lineTo(18.5, 18.3)
        ..close(),
      paint,
    );
  }

  @override
  bool shouldRepaint(_TemperatureIcon old) =>
      old.kind != kind || old.ink != ink || old.tint != tint;
}
