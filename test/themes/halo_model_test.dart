import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/theme/typography.dart';
import 'package:opendash/theme_pack/core_data.dart';
import 'package:opendash/themes/engine/wallpaper_glass.dart';

import '../conformance/support.dart';

/// The halo the pack check assumes ([PackCore.haloOpacity]) against what
/// core draws: how far the picture right around a glyph or mark is taken
/// toward the ink, measured on rendered pixels over the ground farthest
/// from it, with [PackCore.haloModelMargin] to spare. It runs on macOS and
/// on CI's Linux, whose rasterisers draw glyphs at different weights: the
/// model has to hold on both (the scooter's Skia is the Linux kind).
void main() {
  setUpAll(loadDashFonts);

  Future<Uint8List> shot(WidgetTester tester, Widget child, Color ground) async {
    final key = GlobalKey();
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: RepaintBoundary(
            key: key,
            child: Container(
              color: ground,
              width: 240,
              height: 80,
              alignment: Alignment.center,
              child: child,
            ),
          ),
        ),
      ),
    );
    late Uint8List out;
    await tester.runAsync(() async {
      final b = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final img = await b.toImage();
      out = (await img.toByteData(format: ui.ImageByteFormat.rawRgba))!.buffer.asUint8List();
      img.dispose();
    });
    return out;
  }

  /// The 10th-percentile share of the way from [ground] to [ink] of the
  /// pixels within [band] px outside what [bare] draws, in [haloed].
  double reach(Uint8List bare, Uint8List haloed, Color ground, Color ink, {required int band}) {
    const w = 240, h = 80;
    final g = (ground.r * 255).round(), k = (ink.r * 255).round();
    bool mark(int x, int y) {
      final o = (y * w + x) * 4;
      return (bare[o] - g).abs() > 8;
    }

    final shares = <double>[];
    for (var y = band; y < h - band; y++) {
      for (var x = band; x < w - band; x++) {
        if (mark(x, y)) continue;
        var near = false;
        for (var dy = -band; dy <= band && !near; dy++) {
          for (var dx = -band; dx <= band && !near; dx++) {
            near = mark(x + dx, y + dy);
          }
        }
        if (!near) continue;
        shares.add((haloed[(y * w + x) * 4] - g) / (k - g));
      }
    }
    expect(shares, isNotEmpty);
    shares.sort();
    return shares[(shares.length * 0.1).floor()];
  }

  for (final (what, ground, ink, glyph) in [
    ('light words on a white picture', const Color(0xFFFFFFFF), const Color(0xFF0A0C10), const Color(0xFFE8EAEE)),
    ('dark words on a black picture', const Color(0xFF000000), const Color(0xFFF2F3F5), const Color(0xFF14161A)),
  ]) {
    testWidgets('a word\'s halo reaches what the check assumes: $what', (tester) async {
      Widget word(List<Shadow>? shadows) => Text(
        'Enter 82 km/h',
        style: DashText.caption(20, color: glyph).copyWith(shadows: shadows),
      );
      final bare = await shot(tester, word(null), ground);
      final haloed = await shot(tester, word(haloShadows(ink)), ground);
      // The pixels touching the glyph are what it is read against.
      final got = reach(bare, haloed, ground, ink, band: 1);
      expect(got, greaterThanOrEqualTo(PackCore.haloOpacity + PackCore.haloModelMargin), reason: 'measured $got');
    });

    testWidgets('a mark\'s halo reaches what the check assumes: $what', (tester) async {
      Widget tick(bool halo) => CustomPaint(size: const Size(200, 60), painter: _Tick(glyph, halo ? ink : null));
      final bare = await shot(tester, tick(false), ground);
      final haloed = await shot(tester, tick(true), ground);
      final got = reach(bare, haloed, ground, ink, band: 1);
      expect(got, greaterThanOrEqualTo(PackCore.haloOpacity + PackCore.haloModelMargin), reason: 'measured $got');
    });
  }
}

/// A 2 px tick, as the dial's, with its halo.
class _Tick extends CustomPainter {
  const _Tick(this.color, this.halo);
  final Color color;
  final Color? halo;

  @override
  void paint(Canvas canvas, Size size) {
    final a = Offset(size.width / 2, 10), b = Offset(size.width / 2 + 20, 50);
    if (halo case final h?) canvas.drawLine(a, b, markHalo(h, 2)..strokeCap = StrokeCap.round);
    canvas.drawLine(a, b, Paint()..color = color..strokeWidth = 2);
  }

  @override
  bool shouldRepaint(_Tick old) => false;
}
