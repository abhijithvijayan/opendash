import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/main.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/screens/charging/charging_screen.dart';
import 'package:opendash/screens/locked/locked_screen.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/state/active_theme.dart';
import 'package:opendash/state/crash_recovery.dart';
import 'package:opendash/state/error_state.dart';
import 'package:opendash/themes/engine/theme_api.dart';
import 'package:opendash/widgets/gauges/speed_dial.dart';

/// Every place a theme's own code runs, and so every place it can throw.
enum Where {
  clusterBuild,
  clusterDeep,
  clusterPaint,
  clusterReadout,
  lockFace,
  lockFaceDeep,
  lockFacePaint,
  chargingFace,
  chargingFaceDeep,
  chargingFacePaint,
}

extension on Where {
  bool get onLock => name.startsWith('lock');
  bool get onCharging => name.startsWith('charging');
}

/// A theme that throws in exactly one place, [where].
class _Broken extends DashSkin {
  const _Broken(this.where);
  final Where where;

  @override
  String get id => 'broken';
  @override
  String get name => 'Broken';
  @override
  List<PaletteSpec> get palettes => const [PaletteSpec('dark', DashTheme.dark)];
  @override
  List<ProtectedRegion> get protectedRegions => const [];

  @override
  Widget buildCluster(ClusterKit kit) => switch (where) {
        Where.clusterBuild => throw StateError('broken at once'),
        Where.clusterDeep => const _Boom(),
        Where.clusterPaint => const _BadPaint(),
        Where.clusterReadout => kit.hero((_, _) => throw StateError('broken in a readout')),
        _ => kit.classic.speedDial(),
      };

  @override
  Widget? buildChargingFace(ClusterKit kit) => switch (where) {
        Where.chargingFace => throw StateError('broken at once'),
        Where.chargingFaceDeep => const _Boom(),
        Where.chargingFacePaint => const _BadPaint(),
        _ => null,
      };

  @override
  Widget? buildLockFace(LockKit kit) => switch (where) {
        Where.lockFace => throw StateError('broken at once'),
        Where.lockFaceDeep => const _Boom(),
        Where.lockFacePaint => const _BadPaint(),
        _ => null,
      };
}

class _Boom extends StatelessWidget {
  const _Boom();
  @override
  Widget build(BuildContext context) => throw StateError('broken a level down');
}

class _BadPaint extends StatelessWidget {
  const _BadPaint();
  @override
  Widget build(BuildContext context) => const CustomPaint(size: Size(200, 200), painter: _Thrower());
}

class _Thrower extends CustomPainter {
  const _Thrower();
  @override
  void paint(Canvas canvas, Size size) => throw StateError('broken while painting');
  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

void main() {
  setUp(() {
    AnalyticsLogger.instance.resetForTest();
    ThemeFailure.sourceOf = (_) => 'fallback_test.dart';
  });
  tearDown(() => ThemeFailure.sourceOf = themeSource);

  for (final where in Where.values) {
    testWidgets('a theme that throws (${where.name}) hands over to Classic, and is not a crash', (tester) async {
      tester.view.physicalSize = const Size(1280, 768);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final previous = FlutterError.onError;
      late ProviderContainer c;
      FlutterError.onError = (d) {
        if (!claimThemeFailure(c, d.exception, d.stack)) previous!(d);
      };
      await tester.pumpWidget(ProviderScope(
        overrides: [chosenSkinProvider.overrideWithValue(_Broken(where))],
        child: const OpenDashApp(),
      ));
      c = ProviderScope.containerOf(tester.element(find.byType(OpenDashApp)));
      await tester.pump(const Duration(seconds: 3));
      if (!where.onLock) c.read(vehicleProvider.notifier).setLocked(false);
      if (where.onCharging) c.read(vehicleProvider.notifier).setCharging(true);
      await tester.pump(const Duration(seconds: 6));
      await tester.pump(const Duration(seconds: 1));
      // A face fading in is first painted a frame late, and so first throws
      // a frame late: one more to hand over.
      await tester.pump(const Duration(milliseconds: 100));
      FlutterError.onError = previous;

      expect(c.read(themeFailureProvider), 'broken');
      expect(c.read(activeSkinProvider).id, 'classic');
      expect(c.read(crashRecoveryProvider).consecutiveCrashes, 0);
      expect(find.byType(_Boom), findsNothing);
      expect(find.byType(_BadPaint), findsNothing);
      if (where.onLock) {
        expect(find.byType(LockedScreen), findsOneWidget);
      } else if (where.onCharging) {
        expect(find.byType(ChargingScreen), findsOneWidget);
      } else {
        // Classic's dial is on screen: the rider has a speedometer.
        expect(find.byType(SpeedDial), findsOneWidget);
      }
      expect(AnalyticsLogger.instance.recent('theme', 'failed').single['data'], {'theme': 'broken', 'error': 'StateError'});
      // Told once, though a toast at boot may be gone by now.
      expect(AnalyticsLogger.instance.recent('ui', 'toast').map((e) => (e['data'] as Map)['message']), ['Broken failed; showing Classic']);
    });
  }

  group('an error from a timer or a future, outside any frame', () {
    late ProviderContainer c;
    late FlutterExceptionHandler? flutterBefore;
    late ErrorCallback? platformBefore;

    setUp(() {
      // Blamed by the path a real theme lives under.
      ThemeFailure.sourceOf = themeSource;
      flutterBefore = FlutterError.onError;
      platformBefore = PlatformDispatcher.instance.onError;
      c = ProviderContainer(overrides: [chosenSkinProvider.overrideWithValue(const _Broken(Where.clusterBuild))]);
      installErrorHandlers(c);
    });
    tearDown(() {
      FlutterError.onError = flutterBefore;
      PlatformDispatcher.instance.onError = platformBefore;
      c.dispose();
    });

    StackTrace through(String path) => StackTrace.fromString('#0      tick ($path:10:3)\n#1      _rootRun (dart:async/zone.dart:1399:13)');

    test("in the theme's own code hands over to Classic, and is not a crash", () async {
      PlatformDispatcher.instance.onError!(StateError('timer'), through('package:opendash/themes/broken/broken_theme.dart'));
      await Future<void>.delayed(Duration.zero);

      expect(c.read(themeFailureProvider), 'broken');
      expect(c.read(activeSkinProvider).id, 'classic');
      expect(c.read(appErrorProvider), isNull);
      expect(c.read(crashRecoveryProvider).consecutiveCrashes, 0);
    });

    test("anywhere else is still core's error", () async {
      PlatformDispatcher.instance.onError!(StateError('timer'), through('package:opendash/state/media_state.dart'));
      await Future<void>.delayed(Duration.zero);

      expect(c.read(themeFailureProvider), isNull);
      expect(c.read(appErrorProvider), 'timer');
      expect(c.read(crashRecoveryProvider).consecutiveCrashes, 1);
    });
  });
}
