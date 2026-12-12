import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/themes/engine/core_kit.dart';
import 'package:opendash/themes/engine/theme_api.dart';
import 'package:opendash/themes/engine/wallpaper_glass.dart';

Future<Uint8List> _png() async {
  final rec = ui.PictureRecorder();
  final c = Canvas(rec);
  c.drawRect(const Rect.fromLTWH(0, 0, 64, 40), Paint()..color = const Color(0xFF3366CC));
  c.drawRect(const Rect.fromLTWH(32, 0, 32, 40), Paint()..color = const Color(0xFFCC6633));
  final image = await rec.endRecording().toImage(64, 40);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return data!.buffer.asUint8List();
}

Widget _screen(Widget child) => ProviderScope(
  child: Directionality(
    textDirection: TextDirection.ltr,
    child: Center(child: SizedBox(width: 1280, height: 768, child: child)),
  ),
);

const _plate = Positioned(
  left: 100,
  top: 600,
  width: 300,
  height: 80,
  child: WallpaperGlass(tint: Color(0xFF000000), strength: 0.5),
);

void main() {
  testWidgets('over a picture ground in a scope the glass draws the ground\'s '
      'blurred copy, never a live blur', (tester) async {
    final bytes = (await tester.runAsync(_png))!;
    await tester.pumpWidget(
      _screen(
        GlassScope(
          child: Stack(
            children: [
              Positioned.fill(
                child: BackgroundLayer(
                  ImageBackground(
                    '',
                    bytes: bytes,
                    scrims: const [ScrimRegion(Rect.fromLTWH(10, 10, 100, 50), 0.4)],
                  ),
                ),
              ),
              _plate,
            ],
          ),
        ),
      ),
    );
    expect(find.byType(BackdropFilter), findsNothing);
    final scope = tester.state(find.byType(GlassScope));
    // The copy is made off the frame; wait for it to be published.
    for (var i = 0; i < 50; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump();
      if ((scope as dynamic).blurred.value != null) break;
    }
    final ui.Image? copy = (scope as dynamic).blurred.value;
    expect(copy, isNotNull);
    expect(copy!.width, (1280 * GlassScope.copyScale).round());
    expect(find.byType(BackdropFilter), findsNothing);
    expect(tester.takeException(), isNull);

    // The ground gone, its copy is taken back.
    await tester.pumpWidget(_screen(const GlassScope(child: Stack(children: [_plate]))));
    expect((tester.state(find.byType(GlassScope)) as dynamic).blurred.value, isNull);
    expect(find.byType(BackdropFilter), findsNothing);
  });

  testWidgets('outside a scope (a preview tile) the glass still blurs', (tester) async {
    await tester.pumpWidget(_screen(const Stack(children: [_plate])));
    expect(find.byType(BackdropFilter), findsOneWidget);
  });
}
