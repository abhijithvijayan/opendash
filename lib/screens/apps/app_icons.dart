import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../../models/app_catalog.dart';

class AppIcon extends StatelessWidget {
  const AppIcon({super.key, required this.app, required this.color, this.size = 64});
  final CatalogApp app;
  final Color color;
  final double size;

  /// The ids drawn below; [CatalogApp.icon] may name one of them.
  static const glyphs = {
    'android-auto',
    'carplay',
    CatalogApp.androidSettingsId,
    'brave',
    'browser',
    'maps',
    'map',
    'newpipe',
    'weather',
    'localsend',
    'file-manager',
    'terminal',
    'ota-shield',
    CatalogApp.stockDashboardId,
  };

  @override
  Widget build(BuildContext context) {
    final glyph = app.icon.isEmpty ? app.id : app.icon;
    if (glyphs.contains(glyph)) {
      return CustomPaint(size: Size.square(size), painter: _AppIconPainter(glyph, color));
    }
    // An app added to the catalogue after this build: its first letter in
    // a rounded square, drawn in the same stroke as the glyphs.
    return SizedBox.square(
      dimension: size,
      child: Padding(
        padding: EdgeInsets.all(size * 0.12),
        child: DecoratedBox(
          decoration: BoxDecoration(
            border: Border.all(color: color, width: size * 0.06),
            borderRadius: BorderRadius.circular(size * 0.18),
          ),
          child: Center(
            child: Text(
              app.name.isEmpty ? '?' : app.name.characters.first.toUpperCase(),
              style: TextStyle(color: color, fontSize: size * 0.4, fontWeight: FontWeight.w600, height: 1),
            ),
          ),
        ),
      ),
    );
  }
}

/// Apps' Get more apps tile: three squares of a grid and a plus for the
/// fourth, in the glyphs' stroke.
class StoreMoreIcon extends StatelessWidget {
  const StoreMoreIcon({super.key, required this.color, this.size = 64});
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) => CustomPaint(size: Size.square(size), painter: _AppIconPainter(_getMore, color));
}

const _getMore = 'opendash:get-more';

class _AppIconPainter extends CustomPainter {
  _AppIconPainter(this.appId, this.color);
  final String appId;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = w * 0.06
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final fill = Paint()..color = color;

    switch (appId) {
      case 'android-auto':
        final c = Offset(w * 0.42, h * 0.5);
        canvas.drawCircle(c, w * 0.3, stroke);
        canvas.drawCircle(c, w * 0.08, fill);
        for (final a in [0.0, 2.094, 4.189]) {
          canvas.drawLine(c, Offset(c.dx + w * 0.3 * math.cos(a - 1.571), c.dy + w * 0.3 * math.sin(a - 1.571)), stroke);
        }
        canvas.drawRRect(
          RRect.fromRectAndRadius(Rect.fromLTWH(w * 0.7, h * 0.3, w * 0.22, h * 0.42), Radius.circular(w * 0.04)),
          stroke,
        );
      case 'carplay':
        // Steering wheel outline with phone screen inside.
        final cx = w * 0.5, cy = h * 0.5;
        canvas.drawCircle(Offset(cx, cy), w * 0.36, stroke);
        canvas.drawCircle(Offset(cx, cy), w * 0.1, stroke);
        // Spokes at 8, 4, and 6 o'clock.
        for (final angle in [-2.356, -0.785, 1.571]) {
          final inner = w * 0.1;
          final outer = w * 0.36;
          canvas.drawLine(
            Offset(cx + inner * math.cos(angle), cy + inner * math.sin(angle)),
            Offset(cx + outer * math.cos(angle), cy + outer * math.sin(angle)),
            stroke,
          );
        }
      case 'android-settings':
        // A gear: eight teeth around a ring.
        final c = Offset(w * 0.5, h * 0.5);
        final teeth = Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = w * 0.13
          ..strokeCap = StrokeCap.butt;
        for (var i = 0; i < 8; i++) {
          final a = i * math.pi / 4;
          canvas.drawLine(
            Offset(c.dx + w * 0.27 * math.cos(a), c.dy + w * 0.27 * math.sin(a)),
            Offset(c.dx + w * 0.4 * math.cos(a), c.dy + w * 0.4 * math.sin(a)),
            teeth,
          );
        }
        canvas.drawCircle(c, w * 0.26, stroke);
        canvas.drawCircle(c, w * 0.09, stroke);
      case 'brave':
      case 'browser':
        // A globe: outline, equator and one meridian.
        final c = Offset(w * 0.5, h * 0.5);
        canvas.drawCircle(c, w * 0.38, stroke);
        canvas.drawLine(Offset(w * 0.12, h * 0.5), Offset(w * 0.88, h * 0.5), stroke);
        canvas.drawOval(Rect.fromCenter(center: c, width: w * 0.34, height: w * 0.76), stroke);
      case 'maps':
        // A map pin.
        final pin = Path()
          ..moveTo(w * 0.5, h * 0.92)
          ..cubicTo(w * 0.2, h * 0.6, w * 0.18, h * 0.45, w * 0.18, h * 0.38)
          ..arcToPoint(Offset(w * 0.82, h * 0.38), radius: Radius.circular(w * 0.32))
          ..cubicTo(w * 0.82, h * 0.45, w * 0.8, h * 0.6, w * 0.5, h * 0.92)
          ..close();
        canvas.drawPath(pin, stroke);
        canvas.drawCircle(Offset(w * 0.5, h * 0.38), w * 0.1, stroke);
      case 'map':
        // A folded paper map, three panels: no pin, so it is nobody's mark.
        final fold = Path()
          ..moveTo(w * 0.12, h * 0.26)
          ..lineTo(w * 0.37, h * 0.16)
          ..lineTo(w * 0.63, h * 0.26)
          ..lineTo(w * 0.88, h * 0.16)
          ..lineTo(w * 0.88, h * 0.74)
          ..lineTo(w * 0.63, h * 0.84)
          ..lineTo(w * 0.37, h * 0.74)
          ..lineTo(w * 0.12, h * 0.84)
          ..close();
        canvas.drawPath(fold, stroke);
        canvas.drawLine(Offset(w * 0.37, h * 0.16), Offset(w * 0.37, h * 0.74), stroke);
        canvas.drawLine(Offset(w * 0.63, h * 0.26), Offset(w * 0.63, h * 0.84), stroke);
      case 'newpipe':
        // A screen with a play triangle.
        canvas.drawRRect(
          RRect.fromRectAndRadius(Rect.fromLTWH(w * 0.1, h * 0.2, w * 0.8, h * 0.6), Radius.circular(w * 0.1)),
          stroke,
        );
        canvas.drawPath(
          Path()
            ..moveTo(w * 0.42, h * 0.36)
            ..lineTo(w * 0.64, h * 0.5)
            ..lineTo(w * 0.42, h * 0.64)
            ..close(),
          fill,
        );
      case 'weather':
        // A sun behind a cloud, the cloud cut out of it in a layer of its
        // own (clearing straight onto the canvas would clear the tile).
        canvas.saveLayer(Offset.zero & size, Paint());
        final sun = Offset(w * 0.38, h * 0.36);
        canvas.drawCircle(sun, w * 0.13, stroke);
        for (var i = 0; i < 5; i++) {
          final a = math.pi * (0.75 + i * 0.25);
          canvas.drawLine(sun + Offset(math.cos(a), math.sin(a)) * w * 0.2, sun + Offset(math.cos(a), math.sin(a)) * w * 0.27, stroke);
        }
        final cloud = Path()
          ..moveTo(w * 0.3, h * 0.78)
          ..lineTo(w * 0.78, h * 0.78)
          ..arcToPoint(Offset(w * 0.74, h * 0.56), radius: Radius.circular(w * 0.11), clockwise: false)
          ..arcToPoint(Offset(w * 0.4, h * 0.56), radius: Radius.circular(w * 0.18), clockwise: false)
          ..arcToPoint(Offset(w * 0.3, h * 0.78), radius: Radius.circular(w * 0.11), clockwise: false)
          ..close();
        canvas.drawPath(cloud, Paint()..color = const Color(0x00000000)..blendMode = BlendMode.clear);
        canvas.drawPath(cloud, stroke);
        canvas.restore();
      case 'localsend':
        // A phone, and an arrow out of it.
        canvas.drawRRect(
          RRect.fromRectAndRadius(Rect.fromLTWH(w * 0.12, h * 0.14, w * 0.36, h * 0.72), Radius.circular(w * 0.07)),
          stroke,
        );
        canvas.drawLine(Offset(w * 0.56, h * 0.5), Offset(w * 0.9, h * 0.5), stroke);
        canvas.drawPath(
          Path()
            ..moveTo(w * 0.76, h * 0.36)
            ..lineTo(w * 0.9, h * 0.5)
            ..lineTo(w * 0.76, h * 0.64),
          stroke,
        );
      case 'file-manager':
        final folder = Path()
          ..moveTo(w * 0.1, h * 0.28)
          ..lineTo(w * 0.38, h * 0.28)
          ..lineTo(w * 0.46, h * 0.38)
          ..lineTo(w * 0.9, h * 0.38)
          ..lineTo(w * 0.9, h * 0.78)
          ..lineTo(w * 0.1, h * 0.78)
          ..close();
        canvas.drawPath(folder, stroke);
      case 'terminal':
        canvas.drawRRect(
          RRect.fromRectAndRadius(Rect.fromLTWH(w * 0.08, h * 0.18, w * 0.84, h * 0.64), Radius.circular(w * 0.06)),
          stroke,
        );
        final prompt = Path()
          ..moveTo(w * 0.24, h * 0.38)
          ..lineTo(w * 0.38, h * 0.5)
          ..lineTo(w * 0.24, h * 0.62);
        canvas.drawPath(prompt, stroke);
        canvas.drawLine(Offset(w * 0.46, h * 0.62), Offset(w * 0.66, h * 0.62), stroke);
      case 'ota-shield':
        final shield = Path()
          ..moveTo(w * 0.5, h * 0.1)
          ..lineTo(w * 0.84, h * 0.24)
          ..cubicTo(w * 0.84, h * 0.58, w * 0.7, h * 0.78, w * 0.5, h * 0.9)
          ..cubicTo(w * 0.3, h * 0.78, w * 0.16, h * 0.58, w * 0.16, h * 0.24)
          ..close();
        canvas.drawPath(shield, stroke);
        final arrow = Path()
          ..moveTo(w * 0.5, h * 0.66)
          ..lineTo(w * 0.5, h * 0.32)
          ..moveTo(w * 0.38, h * 0.44)
          ..lineTo(w * 0.5, h * 0.32)
          ..lineTo(w * 0.62, h * 0.44);
        canvas.drawPath(arrow, stroke);
        canvas.drawLine(Offset(w * 0.34, h * 0.66), Offset(w * 0.66, h * 0.36), stroke);
      case _getMore:
        final r = Radius.circular(w * 0.06);
        for (final (x, y) in [(0.14, 0.14), (0.56, 0.14), (0.14, 0.56)]) {
          canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(w * x, h * y, w * 0.3, h * 0.3), r), stroke);
        }
        canvas.drawLine(Offset(w * 0.71, h * 0.58), Offset(w * 0.71, h * 0.84), stroke);
        canvas.drawLine(Offset(w * 0.58, h * 0.71), Offset(w * 0.84, h * 0.71), stroke);
      case CatalogApp.stockDashboardId:
        final house = Path()
          ..moveTo(w * 0.12, h * 0.5)
          ..lineTo(w * 0.5, h * 0.16)
          ..lineTo(w * 0.88, h * 0.5)
          ..moveTo(w * 0.22, h * 0.42)
          ..lineTo(w * 0.22, h * 0.84)
          ..lineTo(w * 0.78, h * 0.84)
          ..lineTo(w * 0.78, h * 0.42);
        canvas.drawPath(house, stroke);
        canvas.drawRRect(
          RRect.fromRectAndRadius(Rect.fromLTWH(w * 0.42, h * 0.6, w * 0.16, h * 0.24), Radius.circular(w * 0.03)),
          stroke,
        );
    }
  }

  @override
  bool shouldRepaint(_AppIconPainter old) => old.appId != appId || old.color != color;
}
