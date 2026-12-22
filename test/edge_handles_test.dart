// The dash's edge handles (owner, 2026-12-06): a pill a little in from the
// edge, as on a phone, and the whole band behind it pullable.

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/main.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/state/active_theme.dart';
import 'package:opendash/state/apps_state.dart';
import 'package:opendash/state/control_panel.dart';
import 'package:opendash/state/theme_state.dart';
import 'package:opendash/themes/engine/theme_api.dart';
import 'package:opendash/themes/registry.dart';
import 'package:opendash/widgets/controls/edge_handle.dart';

import 'conformance/palette_contrast_test.dart' show contrast, palettes;
import 'themes/host_test_themes.dart';

Finder k(String key) => find.byKey(ValueKey(key));

Future<ProviderContainer> boot(WidgetTester tester, {DashSkin? theme}) async {
  tester.view.physicalSize = const Size(1280, 768);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ProviderScope(overrides: [chosenSkinProvider.overrideWithValue(theme ?? classicTheme)], child: const OpenDashApp()));
  final c = ProviderScope.containerOf(tester.element(find.byType(OpenDashApp)));
  await tester.pump(const Duration(seconds: 3));
  c.read(vehicleProvider.notifier).setLocked(false);
  await tester.pump(const Duration(seconds: 6));
  c.read(vehicleProvider.notifier).setVehicleState(VehicleState.parked);
  await settle(tester);
  return c;
}

Future<void> settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 600));
}

/// Drawn, as opposed to faded out.
bool shown(WidgetTester tester, String key) {
  if (k(key).evaluate().isEmpty) return false;
  final fades = find.ancestor(of: k(key), matching: find.byType(AnimatedOpacity));
  return fades.evaluate().every((e) => (e.widget as AnimatedOpacity).opacity > 0);
}

void main() {
  setUp(() => AnalyticsLogger.instance.resetForTest());

  test('the handle passes 3:1 against the ground of every palette, light and dark', () {
    for (final (:id, :palette) in palettes) {
      expect(contrast(EdgeHandle.colorFor(light: palette.isLight), palette.ink), greaterThanOrEqualTo(3.0), reason: id);
    }
  });

  group('the bottom edge into Apps', () {
    testWidgets('a 120 x 6 pill 6 px up from the bottom edge, in the palette\'s light or dark grey', (tester) async {
      final c = await boot(tester);
      expect(shown(tester, 'apps-handle'), isTrue);
      final r = tester.getRect(k('apps-handle'));
      expect(r.size, const Size(120, 6));
      expect(r.bottom, 768 - 6);
      expect(r.center.dx, 640);
      expect(tester.widget<EdgeHandle>(k('apps-handle')).light, c.read(uiThemeProvider).isLight);
    });

    testWidgets('a stroke up from anywhere in the band opens Apps, not only from the pill', (tester) async {
      final c = await boot(tester);
      final band = tester.getRect(k('apps-swipe-zone'));
      expect(band.bottom, 768);
      expect(band.height, greaterThanOrEqualTo(72));
      // Far left of the pill and near the band's top.
      await tester.dragFrom(Offset(160, band.top + 6), const Offset(0, -160));
      await settle(tester);
      expect(c.read(appLauncherOpenProvider), isTrue);
    });

    testWidgets('gives way to the media bar, whose times reach under it, and the swipe still works', (tester) async {
      final c = await boot(tester);
      c.read(vehicleProvider.notifier).setMediaPlaying(true);
      await settle(tester);
      expect(c.read(vehicleProvider).mediaVisible, isTrue);
      expect(shown(tester, 'apps-handle'), isFalse);
      final band = tester.getRect(k('apps-swipe-zone'));
      await tester.dragFrom(Offset(160, band.top + 6), const Offset(0, -160));
      await settle(tester);
      expect(c.read(appLauncherOpenProvider), isTrue);
    });

    testWidgets('not shown while riding, as Apps refuses the swipe then', (tester) async {
      final c = await boot(tester);
      c.read(vehicleProvider.notifier)
        ..setVehicleState(VehicleState.ready)
        ..setSpeed(30);
      await settle(tester);
      expect(shown(tester, 'apps-handle'), isFalse);
    });
  });

  group('the top edge into the quick controls', () {
    testWidgets('a matching pill 6 px down from the top edge', (tester) async {
      final c = await boot(tester);
      expect(shown(tester, 'pull-handle'), isTrue);
      final r = tester.getRect(k('pull-handle'));
      expect(r.size, const Size(120, 6));
      expect(r.top, 6);
      expect(r.center.dx, 640);
      expect(tester.widget<EdgeHandle>(k('pull-handle')).light, c.read(uiThemeProvider).isLight);
    });

    testWidgets('a pull down from anywhere in the band opens them, not only from the pill', (tester) async {
      final c = await boot(tester);
      await tester.dragFrom(const Offset(240, 60), const Offset(0, 160));
      await settle(tester);
      expect(c.read(controlPanelOpenProvider), isTrue);
      expect(shown(tester, 'pull-handle'), isFalse, reason: 'nothing left to pull while they are out');
    });

    testWidgets('kept while riding, where the pull still opens the strip', (tester) async {
      final c = await boot(tester);
      c.read(vehicleProvider.notifier)
        ..setVehicleState(VehicleState.ready)
        ..setSpeed(30);
      await settle(tester);
      expect(shown(tester, 'pull-handle'), isTrue);
    });

    testWidgets('over the right half for a theme that pulls from the top right', (tester) async {
      await boot(tester, theme: const TopRightPullTheme());
      expect(tester.getRect(k('pull-handle')).center.dx, 960);
    });

    testWidgets('none where the quick controls come from the right edge', (tester) async {
      await boot(tester, theme: const RightEdgeTheme());
      expect(shown(tester, 'pull-handle'), isFalse);
    });
  });
}
