import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/providers/hhmis_mapping.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/services/prefs_service.dart';
import 'package:opendash/state/settings_state.dart' show tripResetProvider;
import 'package:opendash/state/trip_readout.dart';
import 'package:opendash/themes/registry.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../conformance/support.dart';

// A tap on the trip shows this ride and back, kept; only the mark beside
// the trip resets it, at a stop (owner, 2026-12-05).

/// Each theme's label for the trip meter and for this ride.
const labels = {
  'classic': ('trip', 'this ride'),
  'apex': ('TRIP KM', 'THIS RIDE KM'),
  'pulse': ('TRIP', 'THIS RIDE'),
  'cockpit': ('TRIP', 'THIS RIDE'),
};

String shownUnder(WidgetTester tester, String key) => [
      for (final e in find.descendant(of: find.byKey(ValueKey(key)), matching: find.byType(RichText)).evaluate())
        (e.widget as RichText).text.toPlainText(),
    ].join(' | ');

void main() {
  setUpAll(loadDashFonts);
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await PrefsService.init();
    AnalyticsLogger.instance.resetForTest();
  });
  tearDown(PrefsService.resetForTest);

  group('the rider\'s choice', () {
    test('a tap shows this ride and the next the trip; kept across a restart, logged', () {
      final c = ProviderContainer();
      addTearDown(c.dispose);
      expect(c.read(tripViewProvider).ride, isFalse);
      c.read(tripShowsRideProvider.notifier).toggle();
      expect(c.read(tripViewProvider).ride, isTrue);
      expect(PrefsService.getBool(PrefsKeys.tripShowsRide, false), isTrue);

      final restarted = ProviderContainer();
      addTearDown(restarted.dispose);
      expect(restarted.read(tripShowsRideProvider), isTrue);
      restarted.read(tripShowsRideProvider.notifier).toggle();
      expect(restarted.read(tripShowsRideProvider), isFalse);
      expect(PrefsService.getBool(PrefsKeys.tripShowsRide, true), isFalse);
      expect([for (final e in AnalyticsLogger.instance.recent('ui', 'tap')) e['data']], [
        {'target': 'trip-key', 'shows': 'ride'},
        {'target': 'trip-key', 'shows': 'trip'},
      ]);
    });

    test('this ride is a dash until the scooter has sent it, never a false 0', () {
      final c = ProviderContainer();
      addTearDown(c.dispose);
      final v = c.read(vehicleProvider.notifier);
      v.state = v.state.copyWith(hhmisConnected: true, rideDistanceKm: 0, rideDistanceSeen: false, tripMeter: 0);
      expect(c.read(tripViewProvider).value, '0.0', reason: 'the trip meter is not this ride');
      c.read(tripShowsRideProvider.notifier).toggle();
      expect(c.read(tripViewProvider).value, isNull);
      expect(c.read(tripViewProvider).text, '—');

      v.state = applyHhmisUpdate(v.state, {'STR_VEHICLE_DISTANCE_COVERED_BY_INDIVIDUAL_USER': '0'});
      expect(v.state.rideDistanceSeen, isTrue);
      expect(c.read(tripViewProvider).value, '0.0', reason: 'a 0 the scooter sent is a ride just begun');

      v.state = applyHhmisUpdate(v.state, {'STR_VEHICLE_DISTANCE_COVERED_BY_INDIVIDUAL_USER': '999999'});
      expect(c.read(tripViewProvider).value, '1000.0');

      v.state = v.state.copyWith(hhmisStale: true);
      expect(c.read(tripViewProvider).value, isNull, reason: 'stale is not live');
    });
  });

  for (final id in labels.keys) {
    final theme = themeRegistry.firstWhere((t) => t.id == id);
    final (tripLabel, rideLabel) = labels[id]!;

    testWidgets('$id: a tap on the trip shows this ride and back; only the mark resets, at a stop, on the trip', (tester) async {
      final d = await Dash.boot(tester, profiles.first, theme: theme);
      d.vehicle.setVehicleState(VehicleState.ready);
      d.vehicle.state = d.vehicle.state.copyWith(tripMeter: 128.4, rideDistanceKm: 4.24);
      await d.settle();

      expect(shownUnder(tester, 'trip-key'), allOf(contains(tripLabel), contains('128.4')));
      expect(shownUnder(tester, 'trip-key'), isNot(contains(rideLabel)));
      final key = d.rect('trip-key')!, reset = d.rect('trip-reset')!;
      expect(key.overlaps(reset.deflate(0.5)), isFalse, reason: 'the toggle $key and the reset $reset share no glass');
      for (final r in [key, reset]) {
        expect(r.width, greaterThanOrEqualTo(80 - 1));
        expect(r.height, greaterThanOrEqualTo(64 - 1));
      }

      await tester.tap(find.byKey(const ValueKey('trip-key')));
      await d.settle();
      expect(d.container.read(tripResetProvider), isFalse, reason: 'a tap on the value never opens the reset');
      expect(shownUnder(tester, 'trip-key'), allOf(contains(rideLabel), contains('4.2')));
      expect(d.rect('trip-reset'), isNull, reason: 'this ride has no reset');

      await tester.tap(find.byKey(const ValueKey('trip-key')));
      await d.settle();
      expect(shownUnder(tester, 'trip-key'), contains(tripLabel));
      await tester.tap(find.byKey(const ValueKey('trip-reset')));
      await d.settle();
      expect(d.container.read(tripResetProvider), isTrue);
      d.container.read(tripResetProvider.notifier).cancel();
      await d.settle();

      d.vehicle
        ..setSideStand(false)
        ..setSpeed(40);
      await d.settle();
      expect(d.rect('trip-reset'), isNull, reason: 'no reset on the move');
      await tester.tap(find.byKey(const ValueKey('trip-key')));
      await d.settle();
      expect(shownUnder(tester, 'trip-key'), contains(rideLabel), reason: 'a readout switch works on the move');
      expect(d.container.read(tripResetProvider), isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('$id: this ride is there after a restart, a dash until it comes', (tester) async {
      await PrefsService.setBool(PrefsKeys.tripShowsRide, true);
      final d = await Dash.boot(tester, profiles.last, theme: theme);
      d.vehicle.setVehicleState(VehicleState.ready);
      d.vehicle.state = d.vehicle.state.copyWith(rideDistanceSeen: false, tripMeter: 128.4);
      await d.settle();
      expect(shownUnder(tester, 'trip-key'), allOf(contains(rideLabel), contains('—')));
      expect(shownUnder(tester, 'trip-key'), isNot(contains('0.0')));
      expect(d.rect('trip-reset'), isNull);
    });
  }
}
