import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:opendash/main.dart';
import 'package:opendash/screens/apps/navigation_picker.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/services/mock_platform_service.dart';
import 'package:opendash/services/platform_provider.dart';
import 'package:opendash/state/apps_state.dart';
import 'package:opendash/state/catalog_state.dart';
import 'package:opendash/state/stock_navigation.dart';
import 'package:opendash/state/theme_state.dart';
import 'package:opendash/theme/dash_theme.dart';
import 'package:opendash/theme/tokens.dart';
import 'package:opendash/theme/typography.dart';

import '../../conformance/support.dart' show loadDashFonts;
import '../../state/stock_navigation_test.dart' show FakeNavBridge;

/// Ola Maps' tile on Apps, and the picker it opens, in the light and the
/// dark; a running route skips the picker.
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
      expect(find.descendant(of: k('apps-tile-$stockNavigationId'), matching: find.text('Ola Maps')), findsOneWidget);
      expect(find.descendant(of: k('apps-tile-$stockNavigationId'), matching: k('ola-maps-icon')), findsOneWidget);

      await tester.tap(k('apps-tile-$stockNavigationId'));
      await settle(tester);
      expect(k('navigation-picker'), findsOneWidget);
      expect(tester.widget<Text>(k('navigation-picker-name')).data, 'Ola Maps');
      final open = tester.getRect(k('navigation-open'));
      for (final s in NavScreen.values) {
        final r = tester.getRect(k('navigation-pick-${s.name}'));
        expect(open.bottom, lessThanOrEqualTo(r.top), reason: 'Open comes first');
        expect(open.width * open.height, greaterThan(r.width * r.height), reason: 'and is the largest');
      }
      for (final s in NavScreen.values) {
        final box = tester.getSize(k('navigation-pick-${s.name}'));
        expect(box.height, greaterThanOrEqualTo(DashTouch.min), reason: s.name);
        expect(box.width, greaterThanOrEqualTo(DashTouch.min), reason: s.name);
        expect(find.text(s.label), findsOneWidget);
      }

      final card = tester.getRect(k('navigation-picker'));
      final rows = {for (final s in NavScreen.values) tester.getRect(k('navigation-pick-${s.name}')).top};
      expect(rows, hasLength(2), reason: 'six screens: two rows of three');
      for (final s in NavScreen.values) {
        expect(card.contains(tester.getRect(k('navigation-pick-${s.name}')).bottomRight - const Offset(1, 1)), isTrue, reason: s.name);
      }
      expect(find.descendant(of: k('navigation-open'), matching: find.text('Open Ola Maps')), findsOneWidget);
      final close = tester.getSize(k('navigation-picker-cancel'));
      expect(close.height, greaterThanOrEqualTo(DashTouch.min));
      expect(close.width, greaterThanOrEqualTo(DashTouch.min));
      for (final t in tester.widgetList<Text>(find.descendant(of: k('navigation-picker'), matching: find.byType(Text)))) {
        expect(t.style!.fontSize, greaterThanOrEqualTo(DashType.floor), reason: t.data);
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
    final first = tester.getRect(k('navigation-pick-search'));
    expect(tester.getRect(k('navigation-pick-chargers')).width, moreOrLessEquals(first.width), reason: 'one size of tile');
    expect(tester.takeException(), isNull);
    await tester.tap(k('navigation-picker-cancel'));
    await settle(tester);
    expect(k('navigation-picker'), findsNothing);
    expect(bridge.calls, isEmpty);
  });

  test('the grid never leaves one screen alone on a row it could share', () {
    expect([for (var n = 1; n <= 6; n++) NavigationPicker.columnsFor(n)], [1, 2, 3, 2, 3, 3]);
  });

  testWidgets('not installed: no tile', (tester) async {
    await openApps(tester, support: const NavSupport.absent('not_installed'));
    expect(k('apps-tile-$stockNavigationId'), findsNothing);
  });

  testWidgets("the picker's Open opens the app where it was: no screen asked for", (tester) async {
    final (_, bridge) = await openApps(tester);
    await tester.tap(k('apps-tile-$stockNavigationId'));
    await settle(tester);
    await tester.tap(k('navigation-open'));
    await tester.pump(const Duration(seconds: 3));
    await settle(tester);
    expect(k('navigation-picker'), findsNothing);
    expect(bridge.calls, contains('bind'));
    expect(bridge.calls.where((x) => x.startsWith('open:')), isEmpty);
  });

  testWidgets('a route running: the tile brings it back, no picker', (tester) async {
    final (c, bridge) = await openApps(tester);
    c.read(stockNavigationProvider.notifier);
    bridge.emit('state', const {'state': 'TBT_STARTED'});
    await tester.tap(k('apps-tile-$stockNavigationId'));
    await settle(tester);
    expect(k('navigation-picker'), findsNothing);
    await tester.pump(const Duration(seconds: 3));
    await settle(tester);
    expect(bridge.calls.where((x) => x.startsWith('open:')), isEmpty);
  });
}
