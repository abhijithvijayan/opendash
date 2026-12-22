import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/state/theme_state.dart';
import 'package:opendash/themes/engine/core_kit.dart';
import 'package:opendash/themes/engine/theme_api.dart';

import '../conformance/support.dart';

Iterable<Layer> _layers(Layer l) sync* {
  yield l;
  if (l is ContainerLayer) {
    for (var c = l.firstChild; c != null; c = c.nextSibling) {
      yield* _layers(c);
    }
  }
}

/// Core's keys stand back at 35 % while they cannot be used. A key a theme stands on core's
/// solid background blends its colours toward it instead of fading through
/// an Opacity: on Impeller that layer was an offscreen pass per key on every
/// frame of a ride (Apex's four keys, 0.4.0). The pixels must not change.
void main() {
  setUpAll(loadDashFonts);

  Future<Uint8List> shot(WidgetTester tester, DashTheme palette, {required bool onGround}) async {
    final key = GlobalKey();
    await tester.pumpWidget(ProviderScope(
      child: Consumer(builder: (context, ref, _) {
        final p = ref.watch(uiThemeProvider);
        final kit = CoreKit(p);
        // The label in the fill's colour: the test's Skia raster thickens a
        // glyph's edges by the text colour's lightness, so a label drawn in
        // the blended colour differs at its edges by up to 14/255 here.
        // Impeller's glyph masks do not depend on the colour.
        final style = ControlStyle(fill: p.inkLift, foreground: p.inkLift, border: p.warning, radius: 4, onGround: onGround);
        return Directionality(
          textDirection: TextDirection.ltr,
          child: Align(
            alignment: Alignment.topLeft,
            child: RepaintBoundary(
              key: key,
              child: ColoredBox(
                color: p.ink,
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    kit.settingsKey(size: const Size(170, 96), style: style),
                    const SizedBox(width: 10),
                    kit.appsKey(size: const Size(150, 96), style: style),
                  ]),
                ),
              ),
            ),
          ),
        );
      }),
    ));
    final container = ProviderScope.containerOf(tester.element(find.byType(Consumer)));
    container.read(themeProvider.notifier).setTheme(palette);
    // Locked: the keys stand back (on the move they are not drawn at all).
    container.read(vehicleProvider.notifier).setLocked(true);
    await tester.pump(const Duration(seconds: 1));
    if (onGround) {
      final dimmed = _layers(tester.binding.renderViews.single.debugLayer!).whereType<OpacityLayer>().where((l) => (l.alpha ?? 255) < 255);
      expect(dimmed, isEmpty, reason: 'a key on the ground stands back without a layer');
    } else {
      expect(_layers(tester.binding.renderViews.single.debugLayer!).whereType<OpacityLayer>().where((l) => (l.alpha ?? 255) < 255), hasLength(2));
    }
    late Uint8List out;
    await tester.runAsync(() async {
      final b = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final img = await b.toImage();
      out = (await img.toByteData(format: ui.ImageByteFormat.rawRgba))!.buffer.asUint8List();
    });
    return out;
  }

  for (final palette in [DashTheme.dark, DashTheme.light]) {
    testWidgets('${palette.name}: a dimmed key on the ground composites as the faded one did', (tester) async {
      tester.view.physicalSize = const Size(400, 120);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final blended = await shot(tester, palette, onGround: true);
      final faded = await shot(tester, palette, onGround: false);
      expect(blended.length, faded.length);
      var worst = 0;
      for (var i = 0; i < blended.length; i++) {
        final d = (blended[i] - faded[i]).abs();
        if (d > worst) worst = d;
      }
      expect(worst, lessThanOrEqualTo(2), reason: 'channel difference, out of 255: rounding only');
    });
  }
}
