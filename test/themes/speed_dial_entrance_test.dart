import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/services/prefs_service.dart';
import 'package:opendash/themes/engine/core_kit.dart';
import 'package:opendash/themes/engine/theme_api.dart';
import 'package:opendash/main.dart';
import 'package:opendash/state/active_theme.dart';
import 'package:opendash/themes/registry.dart';
import 'package:opendash/widgets/gauges/speed_dial.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../conformance/support.dart';

/// A speed dial is drawn to what this scooter has done, never a model's
/// top speed; the entrance plays when core says, and never on the move.
void main() {
  setUpAll(loadDashFonts);
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await PrefsService.init();
  });
  tearDown(PrefsService.resetForTest);

  group('the top speed is learned', () {
    test('kept, a glitch is not, and every older save still reads', () {
      var p = const ScooterPeaks().seen(dischargeLimitW: 0, regenLimitW: 0, rpm: 0, torque: 0, speedKmh: 116);
      expect(p.speedKmh, 116);
      expect(identical(p.seen(dischargeLimitW: 0, regenLimitW: 0, rpm: 0, torque: 0, speedKmh: 90), p), isTrue);
      expect(identical(p.seen(dischargeLimitW: 0, regenLimitW: 0, rpm: 0, torque: 0, speedKmh: 255), p), isTrue);
      expect(ScooterPeaks.decode(p.encode()), p);
      expect(ScooterPeaks.decode('2|12300|5200|37|58|151'),
          const ScooterPeaks(dischargeLimitW: 12300, regenLimitW: 5200, rpm: 37, torque: 58, rangeKm: 151));
    });

    test('only from a speed that can be trusted', () {
      final c = ProviderContainer();
      addTearDown(c.dispose);
      final n = c.read(vehicleProvider.notifier);
      n.state = const VehicleData(hhmisBacked: true, hhmisConnected: false, speed: 140);
      expect(c.read(vehicleProvider).peaks.speedKmh, 0, reason: 'not connected: the number proves nothing');
      n.state = const VehicleData(speed: 97);
      expect(c.read(vehicleProvider).peaks.speedKmh, 97);
    });
  });

  group('the dial', () {
    test('never under 80 km/h, rounded up to 20, in the rider\'s unit', () {
      expect(speedDialMax(0, false), 80);
      expect(speedDialMax(62, false), 80);
      expect(speedDialMax(116, false), 120);
      expect(speedDialMax(90, false), 100);
      expect(speedDialMax(116, true), 80, reason: '116 km/h is 72 mph');
    });

    test('the hero carries the needle and its scale', () {
      final c = ProviderContainer();
      addTearDown(c.dispose);
      final n = c.read(vehicleProvider.notifier);
      n.state = const VehicleData(speed: 116, vehicleState: VehicleState.ready);
      n.state = const VehicleData(speed: 60, vehicleState: VehicleState.ready);
      final h = c.read(heroViewProvider);
      expect(h.dialMax, 120);
      expect(h.dial, closeTo(0.5, 1e-9));
      expect(h.text, '60', reason: 'the number stays the scooter\'s');
    });

    testWidgets('Classic\'s dial is drawn to it too, not a fixed 120', (tester) async {
      tester.view.physicalSize = const Size(1280, 768);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(ProviderScope(
        overrides: [chosenSkinProvider.overrideWithValue(classicTheme)],
        child: const OpenDashApp(),
      ));
      final c = ProviderScope.containerOf(tester.element(find.byType(OpenDashApp)));
      await tester.pump(const Duration(seconds: 3));
      c.read(vehicleProvider.notifier).setLocked(false);
      await tester.pump(const Duration(seconds: 6));
      final n = c.read(vehicleProvider.notifier);
      expect(tester.widget<SpeedDial>(find.byType(SpeedDial)).scaleMax, 80, reason: 'nothing learned yet');
      n.state = n.state.copyWith(speed: 128, vehicleState: VehicleState.ready);
      await tester.pump(const Duration(milliseconds: 600));
      expect(c.read(vehicleProvider).peaks.speedKmh, 128);
      expect(tester.widget<SpeedDial>(find.byType(SpeedDial)).scaleMax, 140);
    });
  });

  group('the entrance', () {
    Future<(ProviderContainer, List<double>)> pumpCluster(WidgetTester tester, VehicleData start) async {
      final c = ProviderContainer();
      addTearDown(c.dispose);
      c.read(vehicleProvider.notifier).state = start;
      final seen = <double>[];
      Widget cluster() => UncontrolledProviderScope(
            container: c,
            child: EntranceHost(child: CoreKit(DashTheme.dark).entrance((context, t) {
              seen.add(t);
              return const SizedBox();
            })),
          );
      await tester.pumpWidget(cluster());
      return (c, seen);
    }

    testWidgets('plays at start standing still, and not again when the cluster is built again', (tester) async {
      final (c, seen) = await pumpCluster(tester, const VehicleData(vehicleState: VehicleState.parked));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(seen.any((t) => t > 0 && t < 1), isTrue);
      await tester.pumpAndSettle();
      expect(seen.last, 1);

      seen.clear();
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(UncontrolledProviderScope(
        container: c,
        child: EntranceHost(child: CoreKit(DashTheme.dark).entrance((context, t) {
          seen.add(t);
          return const SizedBox();
        })),
      ));
      await tester.pump(const Duration(milliseconds: 300));
      expect(seen.every((t) => t == 1), isTrue, reason: 'back from Settings is not an entrance');
    });

    testWidgets('plays at an unlock standing still', (tester) async {
      final (c, seen) = await pumpCluster(tester, const VehicleData(lockState: 4));
      await tester.pump();
      expect(seen.every((t) => t == 1), isTrue, reason: 'locked: nothing to show');
      c.read(vehicleProvider.notifier).state = const VehicleData(vehicleState: VehicleState.parked);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(seen.any((t) => t > 0 && t < 1), isTrue);
      await tester.pumpAndSettle();
    });

    testWidgets('never on the move, and cut short when the scooter moves', (tester) async {
      final (c, seen) = await pumpCluster(tester, const VehicleData(speed: 40, vehicleState: VehicleState.ready));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(seen.every((t) => t == 1), isTrue);
      await tester.pumpWidget(const SizedBox());

      final (c2, seen2) = await pumpCluster(tester, const VehicleData(vehicleState: VehicleState.ready));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(seen2.last, lessThan(1));
      c2.read(vehicleProvider.notifier).state = const VehicleData(speed: 5, vehicleState: VehicleState.ready);
      await tester.pump();
      await tester.pump();
      expect(seen2.last, 1);
      expect(c, isNotNull);
    });
  });
}
