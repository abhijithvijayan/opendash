import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import 'art/motion_art.dart';
import 'theme_api.dart';

/// A layout pack in miniature, from its own elements as they stand parked:
/// shapes and pictures as drawn, gauges as their tracks with a third lit,
/// readouts and labels as bars of their colour. Drawn on the ground, which
/// the card paints; [overPicture] when that is a picture, so core's plates
/// are glass over it, not blocks hiding it.
class PackPreview extends CustomPainter {
  PackPreview(
    this.p,
    this.elements,
    this.extra, {
    this.images = const {},
    this.overPicture = false,
  });
  final DashPalette p;
  final List<PackElement> elements;
  final Color? Function(DashPalette, String) extra;

  /// The pack's pictures by asset, decoded at card size; one missing is
  /// left out.
  final Map<String, ui.Image> images;
  final bool overPicture;
  final Map<String, MotionArt> _art = {};

  Color get _plate =>
      overPicture ? p.ink.withValues(alpha: 0.5) : p.inkLift;

  /// The card is the dash parked, with nothing playing or guided: one of
  /// each set of conditions that never hold together.
  static bool _shows(PackWhen w) => switch (w.kind) {
    'parked' || 'navIdle' || 'mediaNone' || 'batteryAsideOff' => true,
    'tempsAll' || 'tempsCalm' || 'shortcutNone' || 'heroSpeed' => true,
    'todayUnrated' => true,
    'mode' => w.mode == 'NORMAL',
    _ => false,
  };

  Color _c(String? name) => switch (name) {
    null => p.bone,
    'accent' || 'mode' => p.normal,
    'brand' => p.brand ?? p.normal,
    'diy' => p.diy,
    _ =>
      PaletteRole.values.asNameMap()[name]?.of(p, live: p.normal) ??
          extra(p, name) ??
          p.bone,
  };

  void _draw(Canvas canvas, List<PackElement> list, Offset at) {
    for (final e in list) {
      if (!e.whens.every(_shows)) continue;
      final r = e.rect.shift(at);
      switch (e) {
        case PackShape(:final appearance?)
            when (appearance == 'light') != p.isLight:
          break;
        case PackShape(
          shape: 'poly',
          :final fill,
          :final stroke,
          :final points,
          :final opacity,
        ):
          final paint = Paint()..color = _c(fill ?? stroke).withValues(alpha: opacity.clamp(0.0, 1.0));
          if (fill == null) {
            paint
              ..style = PaintingStyle.stroke
              ..strokeWidth = 4;
          }
          canvas.drawPath(
            Path()..addPolygon([for (final o in points) o + r.topLeft], true),
            paint,
          );
        case PackShape(
          :final shape,
          :final fill,
          :final stroke,
          :final radius,
          :final opacity,
        ):
          final paint = Paint()..color = _c(fill ?? stroke).withValues(alpha: opacity.clamp(0.0, 1.0));
          if (fill == null) {
            paint
              ..style = PaintingStyle.stroke
              ..strokeWidth = 4;
          }
          switch (shape) {
            case 'circle':
              canvas.drawOval(r, paint);
            case 'rrect':
              canvas.drawRRect(
                RRect.fromRectAndRadius(r, Radius.circular(radius)),
                paint,
              );
            default:
              canvas.drawRect(r, paint);
          }
        case PackGauge(
          kind: 'path',
          :final track,
          :final points,
          :final thickness,
        ):
          final line = Path()
            ..addPolygon([for (final o in points) o + r.topLeft], false);
          canvas.drawPath(
            line,
            Paint()
              ..color = _c(track ?? 'slate')
              ..style = PaintingStyle.stroke
              ..strokeWidth = math.max(thickness, 8),
          );
        case PackGauge(
          :final kind,
          :final track,
          :final fill,
          :final start,
          :final sweep,
          :final thickness,
        ):
          final t = Paint()..color = _c(track ?? 'slate');
          final f = Paint()..color = _c(fill);
          if (kind == 'arc') {
            final rr = math.max(
              1.0,
              math.min(r.width, r.height) / 2 - thickness / 2,
            );
            final oval = Rect.fromCircle(center: r.center, radius: rr);
            t
              ..style = PaintingStyle.stroke
              ..strokeWidth = math.max(thickness, 8);
            f
              ..style = PaintingStyle.stroke
              ..strokeWidth = math.max(thickness, 8);
            canvas.drawArc(
              oval,
              start * math.pi / 180,
              sweep * math.pi / 180,
              false,
              t,
            );
            canvas.drawArc(
              oval,
              start * math.pi / 180,
              sweep * math.pi / 180 / 3,
              false,
              f,
            );
          } else {
            canvas.drawRect(r, t);
            canvas.drawRect(
              Rect.fromLTWH(r.left, r.top, r.width / 3, r.height),
              f,
            );
          }
        case PackReadout(:final color) || PackLabel(:final color):
          canvas.drawRRect(
            RRect.fromRectAndRadius(
              Rect.fromCenter(
                center: r.center,
                width: r.width * 0.7,
                height: r.height * 0.5,
              ),
              const Radius.circular(8),
            ),
            Paint()..color = _c(color),
          );
        case PackImageElement(:final asset, :final fit, :final opacity):
          if (images[asset] case final image?) {
            paintImage(
              canvas: canvas,
              rect: r,
              image: image,
              fit: fit == 'contain' ? BoxFit.contain : BoxFit.fill,
              opacity: opacity.clamp(0.0, 1.0),
              filterQuality: FilterQuality.low,
            );
          }
        // A popup, not on the dash until it is opened.
        case PackControl(name: 'modePicker'):
          break;
        case PackControl(:final style, :final child):
          final fill = style['fill'];
          final radius = style['radius'];
          canvas.drawRRect(
            RRect.fromRectAndRadius(
              r,
              Radius.circular(radius is num ? radius.toDouble() : 16),
            ),
            Paint()..color = fill is String ? _c(fill) : _plate,
          );
          _draw(canvas, child, r.topLeft);
        case PackGroup(:final children):
          _draw(canvas, children, r.topLeft);
        case PackArt(:final name):
          _paintArt(canvas, r, name);
        case PackClassic(:final name):
          _paintClassic(canvas, r, name);
        case PackPages(:final pages) when pages.isNotEmpty:
          _draw(canvas, pages.first, r.topLeft);
        default:
      }
    }
  }

  /// A still of the theme's own motion art. The live dash gives it readouts
  /// and a ticker; a thumbnail supplies a fixed sample so those themes don't
  /// degrade to an empty black card.
  void _paintArt(Canvas canvas, Rect rect, String name) {
    if (rect.isEmpty) return;
    final input = ArtInput(
      palette: p,
      accent: p.normal,
      speed: 0.68,
      power: 0.56,
      regen: false,
      kind: HeroKind.speed,
      riding: false,
    );
    final art = _art.putIfAbsent(name, () => createArt(name)..rest(input));
    canvas.save();
    canvas.clipRect(rect);
    canvas.translate(rect.left, rect.top);
    canvas.scale(rect.width / 1280, rect.height / 768);
    art.paintUnder(canvas, input);
    art.paint(canvas, input, 0);
    canvas.restore();
  }

  /// Classic delegates these parts to core widgets on the dash. In a tiny
  /// preview, draw their shapes directly so Classic also has a visible card.
  void _paintClassic(Canvas canvas, Rect r, String name) {
    final track = Paint()..color = p.slate;
    final plate = Paint()..color = overPicture ? _plate : p.slate;
    final lit = Paint()..color = p.normal;
    final quiet = Paint()..color = p.bone;
    final radius = Radius.circular(math.min(r.width, r.height) * 0.08);
    switch (name) {
      case 'speedDial':
        final center = Offset(r.center.dx, r.top + r.height * 0.56);
        final dial = Rect.fromCircle(
          center: center,
          radius: math.min(r.width, r.height) * 0.43,
        );
        canvas.drawArc(
          dial,
          math.pi * 0.82,
          math.pi * 1.36,
          false,
          track
            ..style = PaintingStyle.stroke
            ..strokeWidth = math.max(3.0, r.shortestSide * 0.05),
        );
        canvas.drawArc(
          dial,
          math.pi * 0.82,
          math.pi * 0.76,
          false,
          lit
            ..style = PaintingStyle.stroke
            ..strokeWidth = math.max(4.0, r.shortestSide * 0.07)
            ..strokeCap = StrokeCap.round,
        );
        // The speed, so the plate a picture puts behind it reads as one.
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromCenter(
              center: center,
              width: r.width * 0.2,
              height: r.height * 0.14,
            ),
            radius,
          ),
          quiet,
        );
      case 'powerBar':
        final bar = r.deflate(r.shortestSide * 0.18);
        canvas.drawRRect(RRect.fromRectAndRadius(bar, radius), track);
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(bar.left, bar.top, bar.width * 0.58, bar.height),
            radius,
          ),
          lit,
        );
      case 'stateWordmark':
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(
              r.left + r.width * 0.12,
              r.center.dy - r.height * 0.1,
              r.width * 0.76,
              r.height * 0.2,
            ),
            radius,
          ),
          quiet,
        );
      case 'modeLadder':
        final colors = [p.eco, p.normal, p.sport, p.hyper];
        for (var i = 0; i < colors.length; i++) {
          canvas.drawCircle(
            Offset(r.center.dx, r.top + r.height * (0.18 + i * 0.22)),
            math.max(3.0, r.shortestSide * 0.1),
            Paint()..color = colors[i],
          );
        }
      case 'leftKeys':
        final gap = r.height * 0.1;
        final side = math.min(r.width, (r.height - 2 * gap) / 3);
        for (var i = 0; i < 3; i++) {
          canvas.drawRRect(
            RRect.fromRectAndRadius(
              Rect.fromLTWH(
                r.left + (r.width - side) / 2,
                r.top + i * (side + gap),
                side,
                side,
              ),
              radius,
            ),
            plate,
          );
        }
      case 'resumeProjection' || 'widgetPages' || 'tripStrip':
        final panel = r.deflate(r.shortestSide * 0.08);
        canvas.drawRRect(RRect.fromRectAndRadius(panel, radius), plate);
        final rows = name == 'tripStrip' ? 2 : 3;
        for (var i = 0; i < rows; i++) {
          final y = panel.top + panel.height * (0.24 + i * 0.25);
          canvas.drawRRect(
            RRect.fromRectAndRadius(
              Rect.fromLTWH(
                panel.left + panel.width * 0.12,
                y,
                panel.width * (i == 0 ? 0.74 : 0.54),
                math.max(2.0, panel.height * 0.08),
              ),
              radius,
            ),
            i == 0 ? lit : quiet,
          );
        }
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 1280);
    _draw(canvas, elements, Offset.zero);
    canvas.restore();
  }

  @override
  bool shouldRepaint(PackPreview old) =>
      old.p != p ||
      old.elements != elements ||
      old.images != images ||
      old.overPicture != overPicture;
}
