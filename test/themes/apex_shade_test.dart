// Apex's pull-down shade and volume meter, from hrishiuttekar's Apex port
// (test/screens/apex_screen_test.dart on feat/apex-layout), rewritten
// against the engine: the shade and the meter are core's, Apex chooses them.

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/state/passcode_gate.dart';
import 'package:opendash/state/theme_state.dart';
import 'package:opendash/main.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/state/active_theme.dart';
import 'package:opendash/state/apps_state.dart';
import 'package:opendash/state/control_panel.dart';
import 'package:opendash/state/media_state.dart';
import 'package:opendash/state/ota_state.dart';
import 'package:opendash/state/auto_brightness.dart';
import 'package:opendash/services/mock_platform_service.dart';
import 'package:opendash/services/platform_provider.dart';
import 'package:opendash/state/riding_lockout.dart';
import 'package:opendash/state/riding_settings.dart';
import 'package:opendash/state/settings_state.dart';
import 'package:opendash/themes/registry.dart';
import 'package:opendash/themes/engine/theme_api.dart';

import '../conformance/support.dart';

import 'package:opendash/state/backup_controls.dart';

import 'host_test_themes.dart';
import '../helpers/apex.dart';

/// The lockout, held where a test puts it: the shade's gates can be seen
/// with the scooter still on the dashboard's stopped screen.
class _HeldLockout extends RidingLockout {
  @override
  bool build() => false;
  void hold(bool on) => state = on;
}

Future<ProviderContainer> boot(
  WidgetTester tester, {
  DashSkin? theme,
  bool holdLockout = false,
  MockPlatformService? platform,
}) async {
  theme ??= const ApexTopShadeTheme();
  tester.view.physicalSize = const Size(1280, 768);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        chosenSkinProvider.overrideWithValue(theme),
        if (holdLockout) ridingLockoutProvider.overrideWith(_HeldLockout.new),
        if (platform != null)
          platformServiceProvider.overrideWithValue(platform),
      ],
      child: const OpenDashApp(),
    ),
  );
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

Future<void> pull(WidgetTester tester) async {
  await tester.flingFrom(const Offset(640, 20), const Offset(0, 120), 1000);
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

/// Five, in this order (2026-12-06: seven clipped their titles). The
/// hotspot is always there: its card is how a rider turns it on.
const cards = [
  'shade-wifi',
  'shade-hotspot',
  'shade-bt',
  'shade-appearance',
  'shade-updates',
];

void main() {
  // These tests are about the beam key, a backup control that is off by default.
  setUp(() => BackupControls.debugInitial = {BackupControl.highBeam});
  tearDown(() => BackupControls.debugInitial = null);
  setUpAll(loadDashFonts);
  setUp(AnalyticsLogger.instance.resetForTest);

  group('the shade at a stop', () {
    testWidgets(
      'a pull down from the top opens it: clock, keys, cards and brightness, over a scrim, never a blur',
      (tester) async {
        final c = await boot(tester);
        c.read(vehicleProvider.notifier).setLowBeam(true);
        await pull(tester);
        expect(c.read(controlPanelOpenProvider), isTrue);
        expect(k('quick-shade'), findsOneWidget);
        for (final key in [
          ...cards,
          'ctl-hazard',
          'ctl-beam',
          'ctl-restart',
          'shade-clock',
          'shade-brightness-slider',
          'shade-auto',
        ]) {
          expect(k(key).hitTestable(), findsOneWidget, reason: key);
        }
        // The richer brightness control takes the step key's place; Apps and
        // Settings are the theme's own keys, never a second copy here.
        expect(k('ctl-brightness'), findsNothing);
        expect(k('ctl-settings'), findsNothing);
        expect(k('shade-apps'), findsNothing);
        expect(k('shade-settings'), findsNothing);
        final xs = [for (final id in cards) tester.getRect(k(id)).left];
        expect([...xs]..sort(), xs, reason: 'cards in order: $cards');
        expect(k('ctl-scrim'), findsOneWidget);
        expect(find.byType(BackdropFilter), findsNothing);
        expect(find.byType(ImageFiltered), findsNothing);
        // Under the status strip, which stays in view.
        expect(tester.getRect(k('quick-shade')).top, greaterThanOrEqualTo(72));
      },
    );

    testWidgets('a tap on the scrim and a swipe up put it away', (
      tester,
    ) async {
      final c = await boot(tester);
      await pull(tester);
      await tester.tapAt(
        Offset(640, tester.getRect(k('quick-shade')).bottom + 40),
      );
      await settle(tester);
      expect(c.read(controlPanelOpenProvider), isFalse);
      expect(k('quick-shade'), findsNothing);
      await pull(tester);
      final shade = tester.getRect(k('quick-shade'));
      await tester.flingFrom(
        shade.bottomCenter - const Offset(0, 8),
        const Offset(0, -160),
        1000,
      );
      await settle(tester);
      expect(c.read(controlPanelOpenProvider), isFalse);
    });

    testWidgets("the cards open core's screens and leave the shade", (
      tester,
    ) async {
      final c = await boot(tester);
      for (final (key, open) in [
        ('shade-bt', btScreenOpenProvider),
        ('shade-updates', otaScreenOpenProvider),
      ]) {
        await pull(tester);
        await tester.tap(k(key));
        await settle(tester);
        expect(c.read(open), isTrue, reason: key);
        expect(c.read(controlPanelOpenProvider), isFalse, reason: key);
        closeAllOverlays(c);
        await settle(tester);
      }
    });

    testWidgets(
      'the appearance key steps auto, light, dark, auto, and the shade stays open',
      (tester) async {
        final c = await boot(tester);
        await pull(tester);
        expect(c.read(appearanceProvider), Appearance.auto);
        expect(text('shade-appearance-title'), 'APPEARANCE');
        expect(text('shade-appearance-status'), 'Auto · light now');
        for (final next in [
          Appearance.light,
          Appearance.dark,
          Appearance.auto,
        ]) {
          await tester.tap(k('shade-appearance'));
          await settle(tester);
          expect(c.read(appearanceProvider), next);
          expect(
            c.read(controlPanelOpenProvider),
            isTrue,
            reason: 'the rider sees what they got',
          );
          expect(text('shade-appearance-title'), 'APPEARANCE');
          expect(
            text('shade-appearance-status'),
            next == Appearance.auto ? 'Auto · light now' : next.label,
          );
        }
        expect(
          c.read(themeProvider).isLight,
          isTrue,
          reason: 'auto at noon in the tests',
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      "Wi-Fi goes to Android's Wi-Fi panel as the status strip does",
      (tester) async {
        final platform = MockPlatformService();
        final c = await boot(tester, platform: platform);
        await pull(tester);
        await tester.tap(k('shade-wifi'));
        await settle(tester);
        expect(c.read(controlPanelOpenProvider), isFalse);
        expect(platform.systemPages, ['wifi']);
        expect(
          AnalyticsLogger.instance.recent('apps', 'system_page').last['data'],
          containsPair('from', 'quick_shade'),
        );
        // A long press: Settings → Connectivity.
        await tester.pump(const Duration(seconds: 1));
        c.read(outsideAppProvider.notifier).set(null);
        await pull(tester);
        await tester.longPress(k('shade-wifi'));
        await settle(tester);
        expect(c.read(settingsScreenOpenProvider), isTrue);
        expect(c.read(settingsSectionProvider), SettingsSection.connectivity);
      },
    );

    testWidgets(
      'hazard and beam are the quick keys, with their rules; restart is the passcode path',
      (tester) async {
        final c = await boot(tester);
        c.read(vehicleProvider.notifier).setLowBeam(true);
        await pull(tester);
        await tester.tap(k('ctl-hazard'));
        await settle(tester);
        expect(c.read(vehicleProvider).hazard, isTrue);
        expect(text('ctl-beam-label'), 'LOW');
        await tester.tap(k('ctl-beam'));
        await settle(tester);
        expect(c.read(vehicleProvider).highBeam, isTrue);
        expect(text('ctl-beam-label'), 'HIGH');
        // With the lamp off and no smart headlight the key stays, and moves
        // nothing, as on the edge panel.
        c.read(vehicleProvider.notifier)
          ..setHighBeam(false)
          ..setLowBeam(false);
        await settle(tester);
        expect(text('ctl-beam-label'), 'OFF');
        await tester.tap(k('ctl-beam'), warnIfMissed: false);
        await settle(tester);
        expect(c.read(vehicleProvider).highBeam, isFalse);
        // Restart waits for park, as on the edge panel, then asks the passcode.
        final restart = tester.widget<AnimatedOpacity>(
          find.descendant(
            of: k('ctl-restart'),
            matching: find.byType(AnimatedOpacity),
          ),
        );
        expect(restart.opacity, lessThan(1));
        c.read(vehicleProvider.notifier).setVehicleState(VehicleState.parked);
        await settle(tester);
        await pull(tester);
        await tester.tap(k('ctl-restart'));
        await settle(tester);
        expect(c.read(controlPanelOpenProvider), isFalse);
        expect(c.read(passcodeGateProvider).open, isTrue);
      },
    );

    testWidgets(
      "brightness: the slider is core's level, AUTO is the auto-brightness feature, with its caption",
      (tester) async {
        final c = await boot(tester);
        c
            .read(ridingSettingsProvider.notifier)
            .setFeature(RidingFeature.autoBrightness, false);
        c.read(brightnessProvider.notifier).set(50);
        await pull(tester);
        final slider = tester.getRect(k('shade-brightness-slider'));
        await tester.tapAt(Offset(slider.right - 20, slider.center.dy));
        await settle(tester);
        expect(c.read(brightnessProvider), greaterThan(80));
        expect(
          text('shade-brightness-value'),
          '${c.read(brightnessProvider)}%',
        );

        await tester.tap(k('shade-auto'));
        await settle(tester);
        expect(
          c.read(ridingSettingsProvider).isOn(RidingFeature.autoBrightness),
          isTrue,
        );
        // Settings → Display's words for what auto brightness is doing.
        expect(
          text('shade-brightness-caption'),
          autoBrightnessCaption(on: true, level: c.read(brightnessProvider)),
        );
        // The level is auto's now: the slider does not take it.
        final before = c.read(brightnessProvider);
        await tester.tapAt(Offset(slider.left + 20, slider.center.dy));
        await settle(tester);
        expect(c.read(brightnessProvider), before);

        await tester.tap(k('shade-auto'));
        await settle(tester);
        expect(
          c.read(ridingSettingsProvider).isOn(RidingFeature.autoBrightness),
          isFalse,
        );
      },
    );

    testWidgets('no word on it under 20 px', (tester) async {
      final c = await boot(tester);
      c.read(vehicleProvider.notifier).setLowBeam(true);
      await pull(tester);
      final small = [
        for (final t in tester.widgetList<Text>(
          find.descendant(of: k('quick-shade'), matching: find.byType(Text)),
        ))
          if ((t.style?.fontSize ?? 0) < 20) t.data,
      ];
      expect(small, isEmpty);
    });

    testWidgets('closes at a lock, and is not over the lock screen', (
      tester,
    ) async {
      final c = await boot(tester);
      await pull(tester);
      c.read(vehicleProvider.notifier).setLocked(true);
      await tester.pump(const Duration(seconds: 6));
      expect(c.read(controlPanelOpenProvider), isFalse);
      expect(k('quick-shade'), findsNothing);
      c.read(controlPanelOpenProvider.notifier).open();
      await settle(tester);
      expect(k('quick-shade'), findsNothing);
    });

    testWidgets('an alert banner and a safety screen stay above it', (
      tester,
    ) async {
      final c = await boot(tester);
      c.read(vehicleProvider.notifier)
        ..setFault(true)
        ..setFaultCode('P0A1F');
      await settle(tester);
      await pull(tester);
      expect(k('quick-shade'), findsOneWidget);
      final banner = tester.getRect(k('alert-banner'));
      expect(
        tester.getRect(k('quick-shade')).top,
        greaterThanOrEqualTo(banner.bottom - 1),
      );
      expect(k('alert-banner').hitTestable(), findsOneWidget);
      c.read(vehicleProvider.notifier).setAccident(true);
      await settle(tester);
      expect(k('shade-wifi').hitTestable(), findsNothing);
    });
  });

  group('the shade on the move', () {
    testWidgets(
      'setting off closes it; a pull then drops a compact row of safe controls',
      (tester) async {
        final c = await boot(tester);
        c.read(vehicleProvider.notifier).setLowBeam(true);
        await pull(tester);
        ride(c, 42);
        await settle(tester);
        expect(c.read(controlPanelOpenProvider), isFalse);
        await pull(tester);
        expect(k('quick-shade-strip'), findsOneWidget);
        expect(k('quick-shade'), findsNothing);
        for (final key in ['ctl-hazard', 'ctl-beam', 'ctl-brightness']) {
          expect(k(key).hitTestable(), findsOneWidget, reason: key);
        }
        for (final key in [
          ...cards,
          'ctl-restart',
          'ctl-settings',
          'shade-brightness-slider',
          'shade-auto',
        ]) {
          expect(k(key), findsNothing, reason: key);
        }
        final strip = tester.getRect(k('quick-shade-strip'));
        final leftMargin = tester.getRect(k('ctl-hazard')).left - strip.left;
        final rightMargin =
            strip.right - tester.getRect(k('ctl-brightness')).right;
        expect(leftMargin, closeTo(rightMargin, 0.5));
        expect(strip.height, lessThan(160));
        await tester.tap(k('ctl-hazard'));
        await settle(tester);
        expect(c.read(vehicleProvider).hazard, isTrue);
        await tester.tap(k('ctl-brightness'));
        await settle(tester);
        expect(
          AnalyticsLogger.instance
              .recent('ui', 'tap')
              .map((e) => (e['data'] as Map)['target']),
          contains('ctl-brightness'),
        );
      },
    );

    testWidgets(
      'open at a stop, it closes the moment the lockout starts, before the riding state follows; nothing it showed opens',
      (tester) async {
        final c = await boot(tester, holdLockout: true);
        await pull(tester);
        expect(k('shade-bt'), findsOneWidget);
        final bt = tester.getCenter(k('shade-bt'));
        (c.read(ridingLockoutProvider.notifier) as _HeldLockout).hold(true);
        await settle(tester);
        expect(c.read(controlPanelOpenProvider), isFalse);
        expect(k('quick-shade-strip'), findsNothing);
        for (final key in cards) {
          expect(k(key), findsNothing, reason: key);
        }
        await tester.tapAt(bt);
        await settle(tester);
        expect(c.read(btScreenOpenProvider), isFalse);
        expect(c.read(settingsScreenOpenProvider), isFalse);
      },
    );
  });

  group('volume', () {
    testWidgets(
      "Apex shows core's volume as the meter beside the hero, and a tap on it sets the level",
      (tester) async {
        final c = await boot(tester, theme: apexTheme);
        c.read(vehicleProvider.notifier).setMediaPlaying(true);
        await settle(tester);
        await tester.tap(k('volume-key'));
        await settle(tester);
        expect(c.read(volumeOverlayProvider), isTrue);
        expect(k('volume-meter'), findsOneWidget);
        expect(k('volume-popup'), findsNothing);
        final meter = tester.getRect(k('volume-meter'));
        expect(meter.topLeft, apexTheme.host.volume.at);
        expect(
          meter.left,
          greaterThanOrEqualTo(640),
          reason: 'right of the hero',
        );
        expect(
          meter.right,
          lessThanOrEqualTo(ApexLayout.right),
          reason: 'left of the badge',
        );
        expect(
          meter.bottom,
          lessThanOrEqualTo(ApexLayout.heroTop + 190),
          reason: 'above the caption',
        );
        final track = tester.getRect(k('volume-meter-track'));
        expect(track.height, greaterThanOrEqualTo(80));
        expect(track.width, greaterThanOrEqualTo(80));
        await tester.tapAt(Offset(track.center.dx, track.top + 2));
        await tester.pump();
        expect(c.read(vehicleProvider).volume, greaterThanOrEqualTo(95));
        await tester.tapAt(Offset(track.center.dx, track.bottom - 2));
        await tester.pump();
        expect(c.read(vehicleProvider).volume, lessThanOrEqualTo(5));
        expect(text('volume-meter-level'), '${c.read(vehicleProvider).volume}');
      },
    );

    testWidgets("on the move it is only to look at, as core's popup is", (
      tester,
    ) async {
      final c = await boot(tester, theme: apexTheme);
      ride(c, 30);
      await settle(tester);
      await tester.tap(k('volume-key'));
      await settle(tester);
      expect(c.read(volumeOverlayProvider), isFalse);
      c.read(vehicleProvider.notifier).setVolume(40);
      c.read(volumeOverlayProvider.notifier).flash();
      await settle(tester);
      expect(k('volume-meter'), findsOneWidget);
      await tester.tapAt(
        tester.getRect(k('volume-meter-track')).topCenter + const Offset(0, 2),
      );
      await tester.pump();
      expect(c.read(vehicleProvider).volume, 40);
    });

    testWidgets("on a full-screen page it is core's popup", (tester) async {
      final c = await boot(tester, theme: apexTheme);
      c.read(settingsScreenOpenProvider.notifier).open();
      await settle(tester);
      c.read(volumeOverlayProvider.notifier).open();
      await settle(tester);
      expect(k('volume-popup'), findsOneWidget);
      expect(k('volume-meter'), findsNothing);
    });

    testWidgets('Classic keeps its popup', (tester) async {
      final c = await boot(tester, theme: classicTheme);
      c.read(volumeOverlayProvider.notifier).open();
      await settle(tester);
      expect(k('volume-popup'), findsOneWidget);
      expect(k('volume-meter'), findsNothing);
    });
  });
}

void closeAllOverlays(ProviderContainer c) {
  c.read(btScreenOpenProvider.notifier).close();
  c.read(otaScreenOpenProvider.notifier).close();
  c.read(appLauncherOpenProvider.notifier).close();
  c.read(settingsScreenOpenProvider.notifier).close();
}
