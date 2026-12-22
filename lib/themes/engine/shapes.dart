import 'package:flutter/widgets.dart';

/// A closed polygon through [points], each corner rounded by [radius].
Path smoothPolygon(List<Offset> points, double radius) {
  final path = Path();
  final n = points.length;
  for (var i = 0; i < n; i++) {
    final prev = points[(i - 1 + n) % n], at = points[i], next = points[(i + 1) % n];
    final toPrev = prev - at, toNext = next - at;
    final r = [radius, toPrev.distance / 2, toNext.distance / 2].reduce((a, b) => a < b ? a : b);
    final from = at + toPrev / toPrev.distance * r;
    final to = at + toNext / toNext.distance * r;
    if (i == 0) {
      path.moveTo(from.dx, from.dy);
    } else {
      path.lineTo(from.dx, from.dy);
    }
    path.quadraticBezierTo(at.dx, at.dy, to.dx, to.dy);
  }
  return path..close();
}

/// A parallelogram leaning right in [size], its top edge set in by [lean] of
/// its height.
Path slantPath(Size size, {double lean = 0.29, double radius = 6}) {
  final l = (size.height * lean).clamp(0.0, size.width * 0.45);
  return smoothPolygon([Offset(l, 0), Offset(size.width, 0), Offset(size.width - l, size.height), Offset(0, size.height)], radius);
}

class SlantPainter extends CustomPainter {
  const SlantPainter(this.color, {this.lean = 0.29, this.radius = 6});
  final Color color;
  final double lean, radius;

  @override
  void paint(Canvas canvas, Size size) => canvas.drawPath(slantPath(size, lean: lean, radius: radius), Paint()..color = color);

  @override
  bool shouldRepaint(SlantPainter old) => old.color != color || old.lean != lean || old.radius != radius;
}
