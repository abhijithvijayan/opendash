// The pull down for the quick controls and the swipe up into Apps, on the
// head unit's own scale: 1280x768 physical at 236 dpi is ~868x521 logical,
// so the canvas is drawn at 0.68 and a finger's logical speed is two thirds
// of its design speed. On 2026-11-30 the owner's pulls and swipes "didn't
// work most of the time": both waited for a fling of 200 logical px/s.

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
import 'package:opendash/state/media_state.dart';
import 'package:opendash/state/control_panel.dart';
import 'package:opendash/state/toast_state.dart';
import 'package:opendash/themes/engine/theme_api.dart';
import 'package:opendash/themes/registry.dart';

import 'conformance/support.dart';
import 'helpers/apex.dart';

const dpr = 1.475;

/// A design point on the head unit's logical screen.
Offset at(double x, double y) => Offset(x, y) / dpr;

Future<ProviderContainer> boot(WidgetTester tester, DashSkin theme) async {
  tester.view.physicalSize = const Size(1280, 768);
  tester.view.devicePixelRatio = dpr;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        chosenSkinProvider.overrideWithValue(theme),
        platformServiceProvider.overrideWithValue(MockPlatformService()),
      ],
      child: const OpenDashApp(),
    ),
  );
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

/// A drag from [from] by [by], both in design pixels, over [ms].
Future<void> drag(WidgetTester tester, Offset from, Offset by, int ms) async {
  await tester.timedDragFrom(
    at(from.dx, from.dy),
    by / dpr,
    Duration(milliseconds: ms),
  );
  await settle(tester);
}

List<Map<Object?, Object?>> attempts(String target) => [
  for (final e in AnalyticsLogger.instance.recent('ui', 'swipe_attempt'))
    if ((e['data']! as Map)['target'] == target) e['data']! as Map,
];

Finder k(String key) => find.byKey(ValueKey(key));

void main() {
  setUpAll(loadDashFonts);
  setUp(AnalyticsLogger.instance.resetForTest);

  for (final theme in [classicTheme]) {
    group('${theme.id}: the pull down', () {
      testWidgets('a slow, deliberate pull from the strip opens the controls', (
        tester,
      ) async {
        final c = await boot(tester, theme);
        // 110 px over 1.4 s: 79 design px/s, 53 logical. No fling.
        await drag(tester, const Offset(640, 30), const Offset(0, 110), 1400);
        expect(c.read(controlPanelOpenProvider), isTrue);
        expect(
          AnalyticsLogger.instance.recent('ui', 'swipe').last['data'],
          containsPair('target', 'ctl-pull'),
        );
        expect(attempts('ctl-pull'), isEmpty);
      });

      testWidgets('a quick flick opens them too, short as it is', (
        tester,
      ) async {
        final c = await boot(tester, theme);
        await drag(tester, const Offset(400, 30), const Offset(0, 60), 90);
        expect(c.read(controlPanelOpenProvider), isTrue);
      });

      testWidgets('a pull that starts just under the strip opens them', (
        tester,
      ) async {
        final c = await boot(tester, theme);
        await drag(tester, const Offset(640, 100), const Offset(0, 120), 1000);
        expect(c.read(controlPanelOpenProvider), isTrue);
      });

      testWidgets(
        'a short slow drag does not open, and is logged as a try in design pixels',
        (tester) async {
          final c = await boot(tester, theme);
          await drag(tester, const Offset(640, 30), const Offset(0, 60), 1000);
          expect(c.read(controlPanelOpenProvider), isFalse);
          final a = attempts('ctl-pull').single;
          expect(a['dy'] as int, closeTo(60, 2));
          expect(a['ms'] as int, closeTo(1000, 20));
          expect(a['px_per_s'] as int, closeTo(60, 3));
          expect(
            AnalyticsLogger.instance
                .recent('ui', 'swipe')
                .where((e) => (e['data']! as Map)['target'] == 'ctl-pull'),
            isEmpty,
          );
        },
      );

      testWidgets(
        'the strip\'s cells, and what lies under it, still take their taps',
        (tester) async {
          final c = await boot(tester, theme);
          await tester.tap(k('status-bt'));
          await settle(tester);
          expect(c.read(btScreenOpenProvider), isTrue);
          expect(c.read(controlPanelOpenProvider), isFalse);
          c.read(btScreenOpenProvider.notifier).close();
          await settle(tester);
          if (theme.host.telltales == TelltaleAnchor.belowStatus) {
            c.read(vehicleProvider.notifier).setHillHold(true);
            await settle(tester);
            await tester.tap(k('tt-hillHold'));
            await tester.pump();
            expect(
              c.read(toastProvider),
              isNotNull,
              reason: 'a tell-tale under the pull band names itself',
            );
            expect(c.read(controlPanelOpenProvider), isFalse);
          }
          expect(attempts('ctl-pull'), isEmpty, reason: 'a tap is not a try');
        },
      );
    });
  }

  group('apex: the swipe up into Apps', () {
    testWidgets('a slow, deliberate swipe up from the bottom edge opens Apps', (
      tester,
    ) async {
      final c = await boot(tester, apexTheme);
      await drag(tester, const Offset(640, 740), const Offset(0, -120), 1500);
      expect(c.read(appLauncherOpenProvider), isTrue);
      expect(attempts('apps-swipe-up'), isEmpty);
    });

    testWidgets(
      'a quick flick opens it, a short slow drag does not and is logged',
      (tester) async {
        final c = await boot(tester, apexTheme);
        await drag(tester, const Offset(640, 740), const Offset(0, -50), 1000);
        expect(c.read(appLauncherOpenProvider), isFalse);
        final a = attempts('apps-swipe-up').single;
        expect(a['dy'] as int, closeTo(-50, 2));
        expect(a['px_per_s'] as int, closeTo(50, 3));
        await drag(tester, const Offset(640, 740), const Offset(0, -60), 90);
        expect(c.read(appLauncherOpenProvider), isTrue);
      },
    );

    testWidgets('a stroke Android cancels is logged, and opens nothing', (
      tester,
    ) async {
      final c = await boot(tester, apexTheme);
      final g = await tester.startGesture(at(640, 740));
      await tester.pump(const Duration(milliseconds: 100));
      await g.moveBy(const Offset(0, -60) / dpr);
      await tester.pump(const Duration(milliseconds: 100));
      await g.cancel();
      await settle(tester);
      expect(c.read(appLauncherOpenProvider), isFalse);
      expect(attempts('apps-swipe-up').single['cancelled'], isTrue);
    });

    testWidgets('refused on the move, with the Apps key\'s words', (
      tester,
    ) async {
      final c = await boot(tester, apexTheme);
      c.read(vehicleProvider.notifier)
        ..setVehicleState(VehicleState.ready)
        ..setSideStand(false)
        ..setSpeed(30);
      await settle(tester);
      await drag(tester, const Offset(640, 740), const Offset(0, -120), 600);
      expect(c.read(appLauncherOpenProvider), isFalse);
      expect(
        c.read(toastProvider)?.message,
        'Apps open when the scooter is stopped',
      );
      expect(
        AnalyticsLogger.instance.recent('ui', 'swipe').last['data'],
        containsPair('opened', false),
      );
    });
  });

  // The swipes that put them away waited for a fling too.
  for (final theme in [classicTheme]) {
    group('${theme.id}: the swipe up that closes the controls', () {
      Future<ProviderContainer> opened(
        WidgetTester tester, {
        bool riding = false,
      }) async {
        final c = await boot(tester, theme);
        if (riding) {
          c.read(vehicleProvider.notifier)
            ..setVehicleState(VehicleState.ready)
            ..setSideStand(false)
            ..setSpeed(30);
          await settle(tester);
        }
        c.read(controlPanelOpenProvider.notifier).open();
        await settle(tester);
        AnalyticsLogger.instance.resetForTest();
        return c;
      }

      testWidgets(
        'a slow, long drag up on the scrim closes them, logged as the pull is',
        (tester) async {
          final c = await opened(tester);
          await drag(
            tester,
            const Offset(640, 700),
            const Offset(0, -120),
            1400,
          );
          expect(c.read(controlPanelOpenProvider), isFalse);
          expect(AnalyticsLogger.instance.recent('ui', 'swipe').last['data'], {
            'target': 'ctl-swipe-close',
          });
          expect(attempts('ctl-swipe-close'), isEmpty);
        },
      );

      testWidgets('on the move, a slow drag up on the strip itself closes it', (
        tester,
      ) async {
        final c = await opened(tester, riding: true);
        final strip = tester.getRect(k('quick-shade-strip'));
        await drag(tester, strip.center * dpr, const Offset(0, -110), 1400);
        expect(c.read(controlPanelOpenProvider), isFalse);
      });

      testWidgets(
        'a short slow drag up leaves them open and is logged; a key still takes its tap',
        (tester) async {
          final c = await opened(tester);
          await drag(
            tester,
            const Offset(640, 700),
            const Offset(0, -50),
            1000,
          );
          expect(c.read(controlPanelOpenProvider), isTrue);
          final a = attempts('ctl-swipe-close').single;
          expect(a['dy'] as int, closeTo(-50, 2));
          expect(a['px_per_s'] as int, closeTo(50, 3));
          await tester.tap(k('ctl-hazard'));
          await settle(tester);
          expect(c.read(vehicleProvider).hazard, isTrue);
          expect(c.read(controlPanelOpenProvider), isTrue);
        },
      );
    });
  }

  group('apex: the swipe down that puts Apps away', () {
    Future<ProviderContainer> opened(WidgetTester tester) async {
      final c = await boot(tester, apexTheme);
      c.read(appLauncherOpenProvider.notifier).open();
      await settle(tester);
      AnalyticsLogger.instance.resetForTest();
      return c;
    }

    testWidgets('a slow, long drag down closes it', (tester) async {
      final c = await opened(tester);
      await drag(
        tester,
        tester.getCenter(k('apps-group-all')) * dpr,
        const Offset(0, 120),
        1400,
      );
      expect(c.read(appLauncherOpenProvider), isFalse);
      expect(AnalyticsLogger.instance.recent('ui', 'swipe').last['data'], {
        'target': 'apps-swipe-down',
      });
    });

    testWidgets('a short slow drag down leaves it open and is logged', (
      tester,
    ) async {
      final c = await opened(tester);
      await drag(
        tester,
        tester.getCenter(k('apps-group-all')) * dpr,
        const Offset(0, 50),
        1000,
      );
      expect(c.read(appLauncherOpenProvider), isTrue);
      final a = attempts('apps-swipe-down').single;
      expect(a['dy'] as int, closeTo(50, 2));
      expect(a['px_per_s'] as int, closeTo(50, 3));
    });
  });
}
