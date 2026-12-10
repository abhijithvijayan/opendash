import 'package:flutter/widgets.dart';

const wildSpectrum = LinearGradient(
  colors: [
    Color(0xFF398A53),
    Color(0xFF81BA53),
    Color(0xFFE8C248),
    Color(0xFFF28546),
    Color(0xFFD74E52),
    Color(0xFF9C579F),
    Color(0xFF8C3C55),
  ],
  stops: [0, 0.1, 0.2, 0.3, 0.4, 0.6, 1],
);

/// The same track and cursor for media, meters and air quality.
class WildProgress extends StatelessWidget {
  const WildProgress({
    super.key,
    required this.fraction,
    required this.fill,
    required this.track,
    required this.label,
    required this.value,
    this.gradient,
    this.neutral,
  });

  final double? fraction;
  final Color fill;
  final Color track;
  final String label;
  final String value;
  final Gradient? gradient;

  /// A center-zero track fills from this position toward the cursor.
  final double? neutral;

  @override
  Widget build(BuildContext context) => Semantics(
    label: label,
    value: value,
    child: CustomPaint(
      size: const Size(224, 20),
      painter: _ProgressTrack(fraction, fill, track, gradient, neutral),
    ),
  );
}

class _ProgressTrack extends CustomPainter {
  const _ProgressTrack(
    this.fraction,
    this.fill,
    this.track,
    this.gradient,
    this.neutral,
  );

  final double? fraction;
  final Color fill;
  final Color track;
  final Gradient? gradient;
  final double? neutral;

  @override
  void paint(Canvas canvas, Size size) {
    final y = size.height / 2;
    final shader = gradient?.createShader(Offset.zero & size);

    void segment(double from, double to, Color color) {
      if (to <= from) return;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTRB(from, y - 4, to, y + 4),
          const Radius.circular(4),
        ),
        Paint()
          ..color = color
          ..shader = shader,
      );
    }

    void cursor(double x, double height, Color color) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(center: Offset(x, y), width: 3.5, height: height),
          const Radius.circular(2),
        ),
        Paint()..color = color,
      );
    }

    double xFor(double position) => 2 + (size.width - 4) * position;
    final midpoint = neutral == null ? null : xFor(neutral!);
    final position = fraction;
    if (position == null) {
      segment(0, size.width, track);
      if (midpoint != null) cursor(midpoint, 14, track);
      return;
    }

    final x = xFor(position);
    segment(0, x - 6, midpoint == null ? fill : track);
    if (x + 6 < size.width - 8) {
      segment(x + 6, size.width, track);
    }
    if (midpoint != null) {
      if (x < midpoint) {
        segment(x + 6, midpoint, fill);
      } else {
        segment(midpoint, x - 6, fill);
      }
      cursor(midpoint, 14, track);
    }
    cursor(x, 18, fill);
  }

  @override
  bool shouldRepaint(_ProgressTrack old) =>
      fraction != old.fraction ||
      fill != old.fill ||
      track != old.track ||
      gradient != old.gradient ||
      neutral != old.neutral;
}
