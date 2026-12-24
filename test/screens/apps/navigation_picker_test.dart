import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:opendash/main.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/services/mock_platform_service.dart';
import 'package:opendash/services/platform_provider.dart';
import 'package:opendash/state/apps_state.dart';
import 'package:opendash/state/catalog_state.dart';
import 'package:opendash/state/stock_navigation.dart';
import 'package:opendash/state/theme_state.dart';
import 'package:opendash/theme/dash_theme.dart';
import 'package:opendash/theme/tokens.dart';

import '../../conformance/support.dart' show loadDashFonts;
import '../../state/stock_navigation_test.dart' show FakeNavBridge;

/// The navigation app's tile on Apps under Android's own name, and the
/// picker it opens, in the light and the dark.
void main() {
  setUpAll(loadDashFonts);

  Finder k(String id) => find.byKey(ValueKey(id));

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
  }

  Future<(ProviderContainer, FakeNavBridge)> openApps(WidgetTester tester, {NavSupport? support, bool light = false}) async {
    final bridge = FakeNavBridge();
    if (support != null) bridge.support = support;
    final platform = MockPlatformService()..setInstalled('nav.example');
    await tester.pumpWidget(ProviderScope(
      overrides: [
        platformServiceProvider.overrideWithValue(platform),
        catalogPublicKeyProvider.overrideWithValue(''),
        stockNavigationBridgeProvider.overrideWithValue(bridge),
      ],
      child: const OpenDashApp(),
    ));
    await tester.pump();
    final c = ProviderScope.containerOf(tester.element(find.byType(OpenDashApp)));
    await tester.pump(const Duration(seconds: 2));
    c.read(vehicleProvider.notifier).setLocked(false);
    c.read(themeProvider.notifier).setTheme(light ? DashTheme.light : DashTheme.midnight, toast: false);
    await settle(tester);
    c.read(appLauncherOpenProvider.notifier).open();
    await settle(tester);
    return (c, bridge);
  }

  for (final light in [false, true]) {
    testWidgets('the tile opens the picker; a pick opens that screen (${light ? 'light' : 'dark'})', (tester) async {
      final (c, bridge) = await openApps(tester, light: light);
      expect(c.read(activePaletteProvider).isLight, light);
      expect(k('apps-tile-$stockNavigationId'), findsOneWidget);
      expect(find.descendant(of: k('apps-tile-$stockNavigationId'), matching: find.text('Maps App')), findsOneWidget);

      await tester.tap(k('apps-tile-$stockNavigationId'));
      await settle(tester);
      expect(k('navigation-picker'), findsOneWidget);
      expect(tester.widget<Text>(k('navigation-picker-name')).data, 'Maps App');
      for (final s in NavScreen.values) {
        final box = tester.getSize(k('navigation-pick-${s.name}'));
        expect(box.height, greaterThanOrEqualTo(DashTouch.min), reason: s.name);
        expect(box.width, greaterThanOrEqualTo(DashTouch.min), reason: s.name);
        expect(find.text(s.label), findsOneWidget);
      }

      await tester.tap(k('navigation-pick-freeRide'));
      await tester.pump(const Duration(seconds: 3));
      await settle(tester);
      expect(k('navigation-picker'), findsNothing);
      expect(bridge.calls, contains('open:FREE_ROAM'));
    });
  }

  testWidgets('only the screens the software has; Cancel opens nothing', (tester) async {
    final (_, bridge) = await openApps(tester,
        support: const NavSupport(
          installed: true,
          label: 'Maps App',
          package: 'nav.example',
          launchable: true,
          ok: true,
          screens: [NavScreen.search, NavScreen.saved, NavScreen.recents, NavScreen.received, NavScreen.chargers],
        ));
    await tester.tap(k('apps-tile-$stockNavigationId'));
    await settle(tester);
    expect(k('navigation-pick-freeRide'), findsNothing);
    expect(k('navigation-pick-chargers'), findsOneWidget);
    await tester.tap(k('navigation-picker-cancel'));
    await settle(tester);
    expect(k('navigation-picker'), findsNothing);
    expect(bridge.calls, isEmpty);
  });

  testWidgets('not installed: no tile', (tester) async {
    await openApps(tester, support: const NavSupport.absent('not_installed'));
    expect(k('apps-tile-$stockNavigationId'), findsNothing);
  });
}
