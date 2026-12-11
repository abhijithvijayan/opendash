import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/constants.dart';
import 'package:opendash/main.dart';
import 'package:opendash/models/app_catalog.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/services/mock_platform_service.dart';
import 'package:opendash/services/platform_provider.dart';
import 'package:opendash/state/active_theme.dart';
import 'package:opendash/state/apps_state.dart';
import 'package:opendash/state/crash_recovery.dart';
import 'package:opendash/state/error_state.dart';
import 'package:opendash/state/screen_state.dart';
import 'package:opendash/state/settings_state.dart';
import 'package:opendash/state/shortcut_key.dart';
import 'package:opendash/state/toast_state.dart';
import 'package:opendash/theme/typography.dart';
import 'package:opendash/themes/engine/theme_api.dart';
import 'package:opendash/themes/registry.dart';

import 'conformance/support.dart';
import 'helpers/apex.dart';

Finder k(String key) => find.byKey(ValueKey(key));

Future<void> settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 600));
}

/// The rider chose Maps for the key; held whatever the installs do, as the
/// stored choice is on the scooter.
class _OnMaps extends ShortcutChoice {
  @override
  String? build() => 'maps';
}

Future<ProviderContainer> boot(WidgetTester tester, DashSkin theme, MockPlatformService platform, {bool unlock = true, bool onMaps = false}) async {
  tester.view.physicalSize = const Size(1280, 768);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ProviderScope(
    overrides: [
      chosenSkinProvider.overrideWithValue(theme),
      platformServiceProvider.overrideWithValue(platform),
      if (onMaps) shortcutChoiceProvider.overrideWith(_OnMaps.new),
    ],
    child: const OpenDashApp(),
  ));
  final c = ProviderScope.containerOf(tester.element(find.byType(OpenDashApp)));
  await tester.pump(const Duration(seconds: 3));
  if (unlock) {
    c.read(vehicleProvider.notifier).setLocked(false);
    await tester.pump(const Duration(seconds: 6));
  }
  return c;
}

void ride(ProviderContainer c, int speed) {
  c.read(vehicleProvider.notifier)
    ..setVehicleState(VehicleState.ready)
    ..setSideStand(false)
    ..setSpeed(speed);
}

String? toast(ProviderContainer c) => c.read(toastProvider)?.message;

void main() {
  setUpAll(loadDashFonts);
  setUp(() {
    AnalyticsLogger.instance.resetForTest();
    StockMissing.resetForTest();
  });

  group('Apex shortcut key on Maps', () {
    testWidgets('Maps not installed: GET MAPS, whole, and at a stop Apps opens on its tile', (tester) async {
      final platform = MockPlatformService();
      final c = await boot(tester, apexTheme, platform, onMaps: true);
      c.read(vehicleProvider.notifier).setVehicleState(VehicleState.parked);
      await settle(tester);
      final label = find.descendant(of: k('shortcut-key'), matching: find.text('GET MAPS'));
      expect(label, findsOneWidget);
      expect(tester.renderObject<RenderParagraph>(label).didExceedMaxLines, isFalse);
      expect(tester.widget<Text>(label).style!.fontSize, greaterThanOrEqualTo(DashType.ridingLabel));
      await tester.tap(k('shortcut-key'));
      await settle(tester);
      expect(platform.launched, isEmpty);
      expect(toast(c), isNull);
      expect(c.read(appLauncherOpenProvider), isTrue);
      expect(k('app-focus-maps'), findsOneWidget);
    });

    testWidgets('Maps failed to download: RETRY MAPS, and its tile says why with Retry until one works', (tester) async {
      final platform = MockPlatformService()..releasesFailure = 'rate_limited';
      final c = await boot(tester, apexTheme, platform, onMaps: true);
      c.read(vehicleProvider.notifier).setVehicleState(VehicleState.parked);
      final maps = appCatalog.firstWhere((a) => a.id == 'maps');
      c.read(appManagerProvider.notifier).install(maps);
      await tester.pump(const Duration(seconds: 2));
      await settle(tester);
      final label = find.descendant(of: k('shortcut-key'), matching: find.text('RETRY MAPS'));
      expect(label, findsOneWidget);
      expect(tester.renderObject<RenderParagraph>(label).didExceedMaxLines, isFalse);

      await tester.tap(k('shortcut-key'));
      await settle(tester);
      expect(k('app-focus-maps'), findsOneWidget);
      expect(find.descendant(of: k('app-maps'), matching: find.text('GitHub is busy right now. Try again in an hour.')), findsOneWidget);
      expect(k('app-retry-maps'), findsOneWidget);

      platform.releasesFailure = null;
      final before = platform.downloads;
      await tester.tap(k('app-retry-maps'));
      await settle(tester);
      expect(k('app-failed-maps'), findsNothing, reason: 'cleared as the new attempt starts');
      await tester.pump(const Duration(seconds: 2));
      await settle(tester);
      expect(platform.downloads, before + 1);
      expect(c.read(appFailuresProvider), isEmpty);
      expect(k('app-retry-maps'), findsNothing);
      await tester.pump(const Duration(seconds: 3));
    });

    // 2026-12-07: "No internet. Connect to Wi-Fi and try a…" in the
    // two-column row. Every reason reads whole, at the type floor.
    testWidgets('every download failure reason reads whole on its tile', (tester) async {
      final platform = MockPlatformService();
      final c = await boot(tester, apexTheme, platform);
      c.read(vehicleProvider.notifier).setVehicleState(VehicleState.parked);
      c.read(appLauncherOpenProvider.notifier).open();
      await settle(tester);
      await tester.tap(k('apps-group-store'));
      await settle(tester);
      for (final reason in ['offline', 'rate_limited', 'timeout', 'not_found', 'no_space', 'verify', 'other']) {
        for (final mobileData in [false, true]) {
          final text = downloadFailureText(reason, mobileData: mobileData);
          c.read(appFailuresProvider.notifier).set('maps', text);
          await settle(tester);
          final line = k('app-failed-maps');
          expect(line, findsOneWidget, reason: reason);
          expect(tester.getRect(k('app-maps')).width, lessThan(700), reason: 'the two-column row');
          expect(tester.renderObject<RenderParagraph>(line).didExceedMaxLines, isFalse, reason: text);
          expect(tester.widget<Text>(line).style!.fontSize, greaterThanOrEqualTo(DashType.floor));
          expect(k('app-retry-maps'), findsOneWidget);
        }
      }
    });

    testWidgets('Maps not installed, on the move: Apps stays shut, no failed launch', (tester) async {
      final platform = MockPlatformService();
      final c = await boot(tester, apexTheme, platform, onMaps: true);
      ride(c, 30);
      await settle(tester);
      await tester.tap(k('shortcut-key'));
      await settle(tester);
      expect(c.read(appLauncherOpenProvider), isFalse);
      expect(platform.launched, isEmpty);
      expect(toast(c), "Maps isn't installed. Get it from Apps when stopped");
    });

    testWidgets('Maps installed: MAPS, live on the move as the catalog says', (tester) async {
      final platform = MockPlatformService()..setInstalled('app.organicmaps.web');
      final c = await boot(tester, apexTheme, platform, onMaps: true);
      await c.read(appManagerProvider.notifier).refresh();
      ride(c, 30);
      await settle(tester);
      expect(find.descendant(of: k('shortcut-key'), matching: find.text('MAPS')), findsOneWidget);
      expect(keyStrength(tester, k('shortcut-key')), 1);
      await tester.tap(k('shortcut-key'));
      await settle(tester);
      expect(c.read(mockAppProvider)?.id, 'maps');
    });

    testWidgets('installed again: the key follows on the way back to the dashboard', (tester) async {
      final platform = MockPlatformService();
      final c = await boot(tester, apexTheme, platform, onMaps: true);
      await settle(tester);
      expect(find.text('GET MAPS'), findsOneWidget);
      platform.setInstalled('app.organicmaps.web');
      await c.read(appManagerProvider.notifier).onResume();
      await settle(tester);
      expect(find.text('GET MAPS'), findsNothing);
      expect(find.descendant(of: k('shortcut-key'), matching: find.text('MAPS')), findsOneWidget);
    });
  });

  for (final theme in themeRegistry) {
    group('${theme.id}: the stock dashboard turned off', () {
      MockPlatformService off() => MockPlatformService()..appStates[stockDashboardPackage] = 'disabled';
      const reason = 'The stock dashboard is turned off on this scooter';

      testWidgets('lock screen: no way out to it, the reason instead', (tester) async {
        final c = await boot(tester, theme, off(), unlock: false);
        c.read(vehicleProvider.notifier).setConnected(false);
        await settle(tester);
        expect(k('lock-stock'), findsNothing);
        expect(find.descendant(of: k('lock-stock-missing'), matching: find.text(reason), matchRoot: true), findsOneWidget);
      });

      testWidgets('error card: no Launch Stock Dashboard, the reason, Retry still there', (tester) async {
        final c = await boot(tester, theme, off());
        c.read(appErrorProvider.notifier).report(Exception('boom'));
        await settle(tester);
        expect(k('error-stock'), findsNothing);
        expect(find.descendant(of: k('error-stock-missing'), matching: find.text(reason), matchRoot: true), findsOneWidget);
        await tester.tap(k('error-retry'));
        await settle(tester);
        expect(k('error-overlay'), findsNothing);
      });

      testWidgets('Safe Mode: no Stock Dashboard, and Retry still leaves', (tester) async {
        final c = await boot(tester, theme, off());
        c.read(crashRecoveryProvider.notifier).enterSafeMode();
        await settle(tester);
        expect(k('safe-stock'), findsNothing);
        expect(find.descendant(of: k('safe-stock-missing'), matching: find.text(reason), matchRoot: true), findsOneWidget);
        await tester.tap(k('safe-retry'));
        await settle(tester);
        expect(c.read(crashRecoveryProvider).safeMode, isFalse);
      });

      testWidgets('boot timeout: no Launch Stock Dashboard, the reason', (tester) async {
        final c = await boot(tester, theme, off());
        c.read(sessionProvider.notifier).simulateAidlTimeout();
        await settle(tester);
        await tester.pump(const Duration(seconds: 30));
        await settle(tester);
        expect(k('boot-options'), findsOneWidget);
        expect(k('boot-stock'), findsNothing);
        expect(find.descendant(of: k('boot-stock-missing'), matching: find.text(reason), matchRoot: true), findsOneWidget);
      });

      testWidgets('Apps: no Stock Dashboard tile', (tester) async {
        final c = await boot(tester, theme, off());
        c.read(vehicleProvider.notifier).setVehicleState(VehicleState.parked);
        c.read(appLauncherOpenProvider.notifier).open();
        await settle(tester);
        expect(k('apps-tile-stock-dashboard'), findsNothing);
        await tester.tap(k('apps-group-store'));
        await settle(tester);
        expect(k('app-maps'), findsOneWidget);
      });

      testWidgets('Recovery: open and restart are off with the reason, stop still runs', (tester) async {
        final platform = off();
        final c = await boot(tester, theme, platform);
        c.read(settingsScreenOpenProvider.notifier).open();
        for (final (id, page) in [('open-stock', SettingsSection.developer), ('restart-stock', SettingsSection.help)]) {
          c.read(settingsSectionProvider.notifier).set(page);
          await settle(tester);
          await tester.ensureVisible(k('recovery-card-$id'));
          await settle(tester);
          expect(find.descendant(of: k('recovery-card-$id'), matching: find.text(reason)), findsOneWidget, reason: id);
          await tester.tap(k('recovery-$id'), warnIfMissed: false);
          await settle(tester);
        }
        expect(platform.launched, isEmpty);
        expect(toast(c), isNot(contains('Could not')));
        c.read(settingsSectionProvider.notifier).set(SettingsSection.developer);
        await settle(tester);
        expect(find.descendant(of: k('recovery-card-stop-stock'), matching: find.text(reason)), findsNothing);
      });
    });
  }

  testWidgets('present: every way to it is offered as before', (tester) async {
    final c = await boot(tester, themeRegistry.first, MockPlatformService());
    c.read(crashRecoveryProvider.notifier).enterSafeMode();
    await settle(tester);
    expect(k('safe-stock'), findsOneWidget);
    expect(k('safe-stock-missing'), findsNothing);
  });
}
