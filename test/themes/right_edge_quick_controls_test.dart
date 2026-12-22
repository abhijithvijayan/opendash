// The edge panel with the quick shade's cards and brightness
// (`HostChoices.shade` with `QuickControlsPull.rightEdge`, Classic's until
// its quick controls moved to the top; run on a test-only theme): at a stop
// a column of Wi-Fi, Bluetooth and Updates and a brightness slider with
// AUTO beside the round keys; on the move the panel as it was.

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/main.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/services/mock_platform_service.dart';
import 'package:opendash/services/platform_provider.dart';
import 'package:opendash/state/active_theme.dart';
import 'package:opendash/state/apps_state.dart';
import 'package:opendash/state/auto_brightness.dart';
import 'package:opendash/state/control_panel.dart';
import 'package:opendash/state/media_state.dart';
import 'package:opendash/state/ota_state.dart';
import 'package:opendash/state/riding_lockout.dart';
import 'package:opendash/state/riding_settings.dart';
import 'package:opendash/state/settings_state.dart';

import '../conformance/support.dart';
import 'host_test_themes.dart';
import 'package:opendash/state/backup_controls.dart';

class _HeldLockout extends RidingLockout {
  @override
  bool build() => false;
  void hold(bool on) => state = on;
}

Future<ProviderContainer> boot(WidgetTester tester, {bool holdLockout = false, MockPlatformService? platform}) async {
  tester.view.physicalSize = const Size(1280, 768);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ProviderScope(overrides: [
    chosenSkinProvider.overrideWithValue(const RightEdgeTheme()),
    if (holdLockout) ridingLockoutProvider.overrideWith(_HeldLockout.new),
    if (platform != null) platformServiceProvider.overrideWithValue(platform),
  ], child: const OpenDashApp()));
  final c = ProviderScope.containerOf(tester.element(find.byType(OpenDashApp)));
  await tester.pump(const Duration(seconds: 3));
  c.read(vehicleProvider.notifier).setLocked(false);
  await tester.pump(const Duration(seconds: 6));
  c.read(vehicleProvider.notifier).setVehicleState(VehicleState.ready);
  await settle(tester);
  return c;
}

Future<void> settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 600));
}

Future<void> open(WidgetTester tester) async {
  await tester.tap(k('ctl-handle'));
  await settle(tester);
}

void ride(ProviderContainer c, int speed) {
  c.read(vehicleProvider.notifier)
    ..setVehicleState(VehicleState.ready)
    ..setSideStand(false)
    ..setSpeed(speed);
}

Finder k(String key) => find.byKey(ValueKey(key));
String text(String key) => (k(key).evaluate().single.widget as Text).data!;

const cards = ['shade-wifi', 'shade-bt', 'shade-updates'];
const stopOnly = [...cards, 'shade-brightness-slider', 'shade-auto', 'ctl-stop'];

void main() {
  // These tests are about the beam key, a backup control that is off by default.
  setUp(() => BackupControls.debugInitial = {BackupControl.highBeam});
  tearDown(() => BackupControls.debugInitial = null);
  setUpAll(loadDashFonts);
  setUp(AnalyticsLogger.instance.resetForTest);

  group('at a stop', () {
    testWidgets("the edge panel keeps its round keys where they were and adds the cards and brightness beside them", (tester) async {
      final c = await boot(tester);
      c.read(vehicleProvider.notifier).setLowBeam(true);
      await settle(tester);
      await open(tester);
      expect(c.read(controlPanelOpenProvider), isTrue);
      for (final key in [...stopOnly, 'ctl-hazard', 'ctl-beam', 'ctl-brightness', 'ctl-settings']) {
        expect(k(key).hitTestable(), findsOneWidget, reason: key);
      }
      // Waits for park, as before.
      expect(k('ctl-restart'), findsOneWidget);
      // Not the top shade: no clock, no Apps or Settings cards, no blur.
      for (final key in ['quick-shade', 'shade-apps', 'shade-settings', 'shade-clock']) {
        expect(k(key), findsNothing, reason: key);
      }
      expect(find.byType(BackdropFilter), findsNothing);
      // The keys keep the right edge; the new column is to their left.
      final keys = tester.getRect(k('ctl-hazard'));
      expect(keys.right, greaterThan(1280 - 232));
      expect(tester.getRect(k('ctl-stop')).right, lessThanOrEqualTo(keys.left));
      expect(tester.getRect(k('ctl-stop')).top, greaterThanOrEqualTo(72));
      // Round keys and round-cornered cards, as Classic draws them.
      for (final key in cards) {
        expect(tester.getSize(k(key)).height, greaterThanOrEqualTo(80), reason: key);
      }
    });

    testWidgets("the cards open core's screens and close the panel", (tester) async {
      final c = await boot(tester);
      for (final (key, screen) in [('shade-bt', btScreenOpenProvider), ('shade-updates', otaScreenOpenProvider)]) {
        await open(tester);
        await tester.tap(k(key));
        await settle(tester);
        expect(c.read(screen), isTrue, reason: key);
        expect(c.read(controlPanelOpenProvider), isFalse, reason: key);
        c.read(btScreenOpenProvider.notifier).close();
        c.read(otaScreenOpenProvider.notifier).close();
        await settle(tester);
      }
      expect(AnalyticsLogger.instance.recent('ui', 'tap').map((e) => (e['data'] as Map)['target']), containsAll(['shade-bt', 'shade-updates']));
    });

    testWidgets("Wi-Fi is Android's panel, a long press Settings → Connectivity", (tester) async {
      final platform = MockPlatformService();
      final c = await boot(tester, platform: platform);
      await open(tester);
      await tester.tap(k('shade-wifi'));
      await settle(tester);
      expect(platform.systemPages, ['wifi']);
      expect(c.read(controlPanelOpenProvider), isFalse);
      await tester.pump(const Duration(seconds: 1));
      c.read(outsideAppProvider.notifier).set(null);
      await open(tester);
      await tester.longPress(k('shade-wifi'));
      await settle(tester);
      expect(c.read(settingsScreenOpenProvider), isTrue);
      expect(c.read(settingsSectionProvider), SettingsSection.connectivity);
    });

    testWidgets("brightness: the slider is core's level, AUTO the auto-brightness feature with Settings' caption", (tester) async {
      final c = await boot(tester);
      c.read(ridingSettingsProvider.notifier).setFeature(RidingFeature.autoBrightness, false);
      c.read(brightnessProvider.notifier).set(50);
      await open(tester);
      final slider = tester.getRect(k('shade-brightness-slider'));
      expect(slider.height, greaterThanOrEqualTo(80));
      await tester.tapAt(Offset(slider.right - 16, slider.center.dy));
      await settle(tester);
      expect(c.read(brightnessProvider), greaterThan(80));
      expect(text('shade-brightness-value'), '${c.read(brightnessProvider)}%');

      await tester.tap(k('shade-auto'));
      await settle(tester);
      expect(c.read(ridingSettingsProvider).isOn(RidingFeature.autoBrightness), isTrue);
      expect(AnalyticsLogger.instance.recent('ui', 'toggle').map((e) => (e['data'] as Map)['target']), contains('shade-auto'));
      expect(
        text('shade-brightness-caption'),
        autoBrightnessCaption(on: true, level: c.read(brightnessProvider)),
      );
      // The round key says so too.
      expect(find.descendant(of: k('ctl-brightness'), matching: find.text('AUTO')), findsOneWidget);
      final before = c.read(brightnessProvider);
      await tester.tapAt(Offset(slider.left + 16, slider.center.dy));
      await settle(tester);
      expect(c.read(brightnessProvider), before);

      await tester.tap(k('shade-auto'));
      await settle(tester);
      expect(c.read(ridingSettingsProvider).isOn(RidingFeature.autoBrightness), isFalse);
      expect(k('shade-brightness-slider'), findsOneWidget);
    });

    testWidgets('no word in the panel under 20 px', (tester) async {
      final c = await boot(tester);
      c.read(vehicleProvider.notifier).setLowBeam(true);
      await open(tester);
      expect(k('ctl-stop'), findsOneWidget);
      final small = [
        for (final t in tester.widgetList<Text>(find.descendant(of: k('ctl-stop'), matching: find.byType(Text))))
          if ((t.style?.fontSize ?? 0) < 20) t.data,
      ];
      expect(small, isEmpty);
    });

    testWidgets('under an alert banner the column drops under it and every target keeps its floor', (tester) async {
      final c = await boot(tester);
      c.read(vehicleProvider.notifier)
        ..setFault(true)
        ..setFaultCode('P0A1F');
      await settle(tester);
      await open(tester);
      final banner = tester.getRect(k('alert-banner'));
      expect(tester.getRect(k('ctl-stop')).top, greaterThanOrEqualTo(banner.bottom - 1));
      expect(tester.getRect(k('ctl-stop')).bottom, lessThanOrEqualTo(768 - 72 + 0.5));
      for (final key in [...cards, 'shade-brightness-slider', 'shade-auto']) {
        final r = tester.getRect(k(key));
        expect(r.height, greaterThanOrEqualTo(80), reason: key);
        expect(r.width, greaterThanOrEqualTo(80), reason: key);
      }
      expect(k('alert-banner').hitTestable(), findsOneWidget);
    });

    testWidgets('on the charging screen too, beside its keys', (tester) async {
      final c = await boot(tester);
      c.read(vehicleProvider.notifier).setCharging(true);
      await settle(tester);
      await open(tester);
      for (final key in [...stopOnly, 'ctl-settings']) {
        expect(k(key).hitTestable(), findsOneWidget, reason: key);
      }
      expect(k('ctl-hazard'), findsNothing);
    });

    testWidgets('closes at a lock, and is not over the lock screen', (tester) async {
      final c = await boot(tester);
      await open(tester);
      c.read(vehicleProvider.notifier).setLocked(true);
      await tester.pump(const Duration(seconds: 6));
      expect(c.read(controlPanelOpenProvider), isFalse);
      c.read(controlPanelOpenProvider.notifier).open();
      await settle(tester);
      for (final key in stopOnly) {
        expect(k(key).hitTestable(), findsNothing, reason: key);
      }
    });
  });

  group('on the move', () {
    testWidgets('only hazard, beam and a brightness step, in the panel as it was', (tester) async {
      final c = await boot(tester);
      c.read(vehicleProvider.notifier).setLowBeam(true);
      ride(c, 42);
      await settle(tester);
      await open(tester);
      for (final key in ['ctl-hazard', 'ctl-beam', 'ctl-brightness']) {
        expect(k(key).hitTestable(), findsOneWidget, reason: key);
      }
      for (final key in [...stopOnly, 'ctl-settings', 'ctl-restart']) {
        expect(k(key), findsNothing, reason: key);
      }
      expect(tester.getSize(k('ctl-surface')).width, 232);
      await tester.tap(k('ctl-brightness'));
      await settle(tester);
      expect(AnalyticsLogger.instance.recent('ui', 'tap').map((e) => (e['data'] as Map)['target']), contains('ctl-brightness'));
    });

    testWidgets('the moment the lockout starts the cards are gone, and a tap where one was opens nothing', (tester) async {
      final c = await boot(tester, holdLockout: true);
      await open(tester);
      final bt = tester.getCenter(k('shade-bt'));
      (c.read(ridingLockoutProvider.notifier) as _HeldLockout).hold(true);
      await settle(tester);
      for (final key in stopOnly) {
        expect(k(key), findsNothing, reason: key);
      }
      await tester.tapAt(bt);
      await settle(tester);
      expect(c.read(btScreenOpenProvider), isFalse);
      expect(c.read(settingsScreenOpenProvider), isFalse);
    });
  });

}
