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

  testWidgets('the relay above the screens holds the copy of a scope\'s ground, '
      'and is no scope to a ground outside one', (tester) async {
    final bytes = (await tester.runAsync(_png))!;
    final ground = Positioned.fill(child: BackgroundLayer(ImageBackground('', bytes: bytes)));
    dynamic relay() => tester.state(find.byType(GlassScope).first);
    Future<void> settle() async {
      for (var i = 0; i < 20; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump();
      }
    }

    // A preview tile's picture, under the relay but in no scope: no copy.
    await tester.pumpWidget(_screen(GlassScope.relay(child: Stack(children: [ground, _plate]))));
    await settle();
    expect(relay().blurred.value, isNull);
    expect(find.byType(BackdropFilter), findsOneWidget);

    await tester.pumpWidget(_screen(GlassScope.relay(child: GlassScope(child: Stack(children: [ground, _plate])))));
    await settle();
    final ui.Image? copy = relay().blurred.value;
    expect(copy, isNotNull);
    expect(identical(copy, (tester.state(find.byType(GlassScope).last) as dynamic).blurred.value), isTrue,
        reason: 'one copy per picture');

    await tester.pumpWidget(_screen(const GlassScope.relay(child: GlassScope(child: Stack(children: [_plate])))));
    await tester.pump();
    expect(relay().blurred.value, isNull, reason: 'taken back with the ground');
  });

  testWidgets('a region\'s plate fits the text it backs, and a region with no text has none', (tester) async {
    final bytes = (await tester.runAsync(_png))!;
    const odo = Rect.fromLTWH(72, 680, 290, 64);
    const empty = Rect.fromLTWH(820, 680, 396, 64);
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
                    scrims: const [ScrimRegion(odo, 0.5), ScrimRegion(empty, 0.5)],
                  ),
                ),
              ),
              // A short reading at the left of a slot sized for the longest.
              const Positioned(
                left: 72,
                top: 690,
                child: Text('12 km', style: TextStyle(fontSize: 28)),
              ),
            ],
          ),
        ),
      ),
    );
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 300));
    }
    final plate = tester.getRect(find.byKey(const ValueKey('scrim-0')));
    final text = tester.getRect(find.text('12 km'));
    expect(plate.width, lessThan(odo.width), reason: 'not the whole slot');
    expect(plate.inflate(0.5).contains(text.topLeft) && plate.inflate(0.5).contains(text.bottomRight), isTrue,
        reason: 'the text stays on its plate');
    expect(find.byKey(const ValueKey('scrim-1')), findsNothing, reason: 'nothing to back');
  });

  testWidgets('outside a scope (a preview tile) the glass still blurs', (tester) async {
    await tester.pumpWidget(_screen(const Stack(children: [_plate])));
    expect(find.byType(BackdropFilter), findsOneWidget);
  });

  // Classic charging over a picture: the Trunk key draws its own glass, and
  // the screen's per-text plates gave it a second one inside it.
  testWidgets('text on its own glass is left out of the plates for bare text', (tester) async {
    await tester.pumpWidget(_screen(const Stack(children: [
      Positioned(left: 40, top: 40, child: Text('bare', style: TextStyle(fontSize: 20))),
      Positioned(
        left: 40,
        top: 400,
        width: 200,
        height: 80,
        child: WallpaperGlass(tint: Color(0xFF000000), strength: 0.5, child: Text('own', style: TextStyle(fontSize: 20))),
      ),
    ])));
    final root = tester.renderObject<RenderBox>(find.byType(Stack));
    expect(drawnText(root, root), hasLength(2));
    final skipped = drawnText(root, root, skipGlass: true);
    expect(skipped, hasLength(1));
    expect(skipped.single.top, lessThan(100));
  });
}
