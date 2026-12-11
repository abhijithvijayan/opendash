import 'dart:convert';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/models/battery_diagnostics.dart';
import 'package:opendash/models/battery_health.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/providers/battery_diagnostics_provider.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/services/prefs_service.dart';
import 'package:opendash/state/rider_state.dart';
import 'package:opendash/services/ride_tracker.dart';
import 'package:opendash/state/battery_health_state.dart';
import 'package:opendash/state/range_readout.dart';
import 'package:opendash/state/riding_settings.dart';
import 'package:opendash/state/screen_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Vehicle extends VehicleNotifier {
  void put(VehicleData Function(VehicleData v) f) => state = f(state);
}

void main() {
  void withHealth(void Function(FakeAsync async, ProviderContainer c, VehicleNotifier v) body) {
    fakeAsync((async) {
      final c = ProviderContainer();
      c.listen(batteryHealthProvider, (_, _) {});
      c.listen(vehicleProvider, (_, _) {});
      c.listen(batteryDiagnosticsProvider, (_, _) {});
      c.listen(ridingSettingsProvider, (_, _) {});
      final v = c.read(vehicleProvider.notifier);
      async.elapse(const Duration(milliseconds: 100));
      body(async, c, v);
      c.dispose();
    });
  }

  group('seed segments', () {
    test('notifier starts with 8 mock segments', () {
      withHealth((async, c, v) {
        final s = c.read(batteryHealthProvider);
        expect(s.segments.length, 8);
      });
    });

    test('seed segments have valid km/percent ratios', () {
      withHealth((async, c, v) {
        for (final seg in c.read(batteryHealthProvider).segments) {
          expect(seg.kmPerPercent, greaterThan(0), reason: 'mode ${seg.driveMode}');
          expect(seg.socUsed, greaterThan(0));
          expect(seg.distanceKm, greaterThan(0));
        }
      });
    });
  });

  group('range estimation', () {
    RideSegment seg(double km, double soc, int mode, double? stock, {int at = 0}) => RideSegment(
          startSoc: 90,
          endSoc: 90 - soc,
          startOdometer: 0,
          endOdometer: km.round(),
          driveMode: mode,
          avgTempC: 30,
          timestamp: at,
          distanceM: (km * 1000).round(),
          stockKmPerPercent: stock,
        );

    // A Gen 3 rider's log, 2026-11-28: the scooter's own range at 100 % was
    // Eco 217, Normal 173, Sport 151, Hyper 120, and after these five
    // segments OpenDash showed about 155 in every mode and 150 in Eco.
    final riders = [
      seg(3.58, 1.8, 7, 1.20, at: 1),
      seg(5.3, 3.1, 2, 1.73, at: 2),
      seg(1.26, 1.0, 6, 2.17, at: 3),
      seg(1.05, 0.6, 2, 1.73, at: 4),
      seg(1.2, 0.8, 2, 1.73, at: 5),
    ];
    const scooterAtFull = {DriveMode.eco: 217, DriveMode.normal: 173, DriveMode.sport: 151, DriveMode.hyper: 120};

    test('the mock seeds are enough riding for a learned range', () {
      withHealth((async, c, v) {
        final result = c.read(batteryHealthProvider.notifier).estimateRange(currentSoc: 80, rawSoc: 79.3, stockRange: 100);
        expect(result.trueRangeKm, inInclusiveRange(70, 130));
        expect(result.trueRangeKm, (100 * result.ratio).round());
        expect(result.confidencePercent, 100);
        expect(result.kmPerPercent, closeTo(result.trueRangeKm / 79.3, 1e-9));
        expect(result.ridesUsed, 8);
        expect(result.stockRangeKm, 100);
      });
    });

    test('five short segments do not replace the scooter\'s figure', () {
      withHealth((async, c, v) {
        final n = c.read(batteryHealthProvider.notifier)..seedSegments(riders);
        final r = n.estimateRange(currentSoc: 100, rawSoc: 100, stockRange: 173);
        expect(r.evidenceKm, closeTo(12.39, 0.01));
        expect(r.evidenceSoc, closeTo(7.3, 0.01));
        expect(r.confidencePercent, lessThan(TrueRange.replacesStockAt));
        expect((r.ridesUsed, r.trueRangeKm, r.kmPerPercent), (5, 173, 0));
        expect(r.ratio, inInclusiveRange(0.7, 1.3), reason: 'still reported, for the log');
        final shown = rangeReadout(known: true, limp: false, trueRangeOn: true, trueRange: r);
        expect(shown, const RangeReadout(km: 173, kind: RangeKind.stock));
      });
    });

    test('the learned figure keeps the scooter\'s order: Eco > Normal > Sport > Hyper', () {
      withHealth((async, c, v) {
        // The same five segments, four times over: past the evidence floor.
        final n = c.read(batteryHealthProvider.notifier)
          ..seedSegments([for (var i = 0; i < 4; i++) ...riders]);
        final byMode = {
          for (final MapEntry(key: mode, value: km) in scooterAtFull.entries)
            mode: n.estimateRange(currentSoc: 100, rawSoc: 100, stockRange: km, mode: driveModeIndex(mode)),
        };
        expect(byMode[DriveMode.eco]!.confidencePercent, greaterThanOrEqualTo(TrueRange.replacesStockAt));
        final km = [for (final m in DriveMode.values) byMode[m]!.trueRangeKm];
        expect(km[0] > km[1] && km[1] > km[2] && km[2] > km[3], isTrue, reason: '$km');
      });
    });

    test('the learned figure is the scooter\'s range times the achieved / predicted ratio', () {
      withHealth((async, c, v) {
        // 0.9 km/% achieved where the scooter predicted 1.0.
        final n = c.read(batteryHealthProvider.notifier)
          ..seedSegments([seg(13.5, 15, 2, 1.0, at: 1), seg(9, 10, 3, 1.0, at: 2)]);
        final r = n.estimateRange(currentSoc: 50, rawSoc: 50, stockRange: 80);
        expect(r.ratio, closeTo(0.9, 1e-9));
        expect(r.trueRangeKm, 72);
        expect(r.kmPerPercent, closeTo(72 / 50, 1e-9));
        expect((r.evidenceKm, r.evidenceSoc), (22.5, 25.0));
      });
    });

    test('one wild segment cannot move the figure past the band', () {
      withHealth((async, c, v) {
        final n = c.read(batteryHealthProvider.notifier);
        n.seedSegments([seg(30, 10, 2, 1.0)]);
        expect(n.estimateRange(currentSoc: 50, rawSoc: 50, stockRange: 100).trueRangeKm, 130);
        n.seedSegments([seg(30, 100, 2, 1.0)]);
        expect(n.estimateRange(currentSoc: 50, rawSoc: 50, stockRange: 100).trueRangeKm, 70);
      });
    });

    test('confidence is the riding behind the figure: 30 at the floor, whichever of km and % is short', () {
      withHealth((async, c, v) {
        final n = c.read(batteryHealthProvider.notifier);
        int conf(double km, double soc) {
          n.seedSegments([seg(km, soc, 2, km / soc)]);
          return n.estimateRange(currentSoc: 50, rawSoc: 50, stockRange: 100).confidencePercent;
        }

        expect(conf(BatteryHealthNotifier.minEvidenceKm, BatteryHealthNotifier.minEvidenceSoc), 30);
        expect(conf(19.9, 30), 29);
        expect(conf(60, 9.9), 29);
        expect(conf(40, 20), 60);
        expect(conf(200, 90), 100);
      });
    });

    // Riders updating from a build that did not record the scooter's
    // prediction: their segments say nothing about the ratio.
    test('segments stored without the scooter\'s prediction are not used, and nothing is invented', () {
      withHealth((async, c, v) {
        final n = c.read(batteryHealthProvider.notifier)
          ..seedSegments([for (var i = 0; i < 8; i++) seg(20, 15, 2, null, at: i)]);
        final r = n.estimateRange(currentSoc: 80, rawSoc: 80, stockRange: 95);
        expect((r.trueRangeKm, r.confidencePercent, r.ridesUsed, r.kmPerPercent, r.ratio), (95, 0, 0, 0, 1));
      });
    });
  });

  // The owner's Gen 1, 2026-12-06: seven rides from 100 % to 53 %, 38 km.
  // The scooter predicted 0.96-1.25 km/% while they were ridden; Hyper rode
  // at 0.87-1.05 of that and Sport at 0.51-0.78.
  group('a ratio per mode, and the riding figure while parked', () {
    RideSegment seg(double km, int? mode, double stock, double ratio, int at) => RideSegment(
          startSoc: 90,
          endSoc: 90 - km / (stock * ratio),
          startOdometer: 0,
          endOdometer: km.round(),
          driveMode: mode,
          avgTempC: 30,
          timestamp: at,
          distanceM: (km * 1000).round(),
          stockKmPerPercent: stock,
        );
    final owner = [
      seg(5, 7, 1.00, 0.99, 1),
      seg(6, 3, 1.15, 0.69, 2),
      seg(6, 7, 1.05, 1.05, 3),
      seg(5, 3, 1.20, 0.51, 4),
      seg(6, 3, 1.20, 0.78, 5),
      seg(5, 7, 1.10, 0.87, 6),
      seg(5, 3, 1.25, 0.70, 7),
    ];

    test('Sport reads what Sport rides, Hyper stays near the scooter\'s', () {
      withHealth((async, c, v) {
        final n = c.read(batteryHealthProvider.notifier)..seedSegments(owner);
        // At 54 % the scooter said about 68 in Sport while riding; the one
        // blended ratio made that 54, and about 44 km was left.
        final blended = n.estimateRange(currentSoc: 54, rawSoc: 54, stockRange: 68);
        final sport = n.estimateRange(currentSoc: 54, rawSoc: 54, stockRange: 68, mode: 3);
        expect(blended.trueRangeKm, inInclusiveRange(53, 56), reason: 'the reading the rider saw');
        // 51: the 0.51 ride counts as 0.7, the band's floor, so 48 is the
        // nearest any estimate here could come.
        expect(sport.trueRangeKm, inInclusiveRange(44 * 0.85, 44 * 1.16));
        expect(sport.ratio, closeTo(sport.modeRatios[3]!, 1e-12));
        expect(sport.ratio, lessThan(blended.ratio));
        final hyper = n.estimateRange(currentSoc: 54, rawSoc: 54, stockRange: 60, mode: 7);
        expect(hyper.trueRangeKm / 60, inInclusiveRange(0.85, 1.0));
        expect(hyper.trueRangeKm, greaterThan(blended.trueRangeKm * 60 ~/ 68));
        // A mode never ridden takes the overall ratio.
        expect(n.estimateRange(currentSoc: 54, rawSoc: 54, stockRange: 80, mode: 6).ratio, closeTo(blended.ratio, 1e-12));
      });
    });

    test('a mode never reads more than one the scooter rates longer-range, on screen or in the list', () {
      withHealth((async, c, v) {
        // Hyper ridden at 1.3 of the scooter, Sport at 0.7; the scooter
        // rates Sport 80 and Hyper 70.
        final n = c.read(batteryHealthProvider.notifier)
          ..seedSegments([
            for (var i = 0; i < 6; i++) seg(10, i.isEven ? 7 : 3, 1.0, i.isEven ? 1.3 : 0.7, i),
          ]);
        const vcu = {6: 110, 2: 95, 3: 80, 7: 70};
        TrueRange at(int mode, {Map<int, double> basis = const {}}) =>
            n.estimateRange(currentSoc: 60, rawSoc: 60, stockRange: vcu[mode]!, mode: mode, modeStockKm: vcu, modeBasis: basis);
        final unordered = n.estimateRange(currentSoc: 60, rawSoc: 60, stockRange: 70, mode: 7);
        final sport = at(3);
        final hyper = at(7);
        expect(unordered.trueRangeKm, greaterThan(sport.trueRangeKm), reason: 'what the guard is for');
        expect(hyper.trueRangeKm, lessThanOrEqualTo(sport.trueRangeKm));
        expect(sport.trueRangeKm, lessThanOrEqualTo(at(2).trueRangeKm));
        for (final shownIn in [sport, hyper]) {
          final readout = rangeReadout(known: true, limp: false, trueRangeOn: true, trueRange: shownIn);
          final list = modeRangeScale(readout, trueRange: shownIn, peeking: false, mode: driveModeFromIndex(shownIn == sport ? 3 : 7))!;
          final hyperRow = list.shown(DriveMode.hyper, 70, false);
          final sportRow = list.shown(DriveMode.sport, 80, false);
          expect(hyperRow, lessThanOrEqualTo(sportRow));
          expect(shownIn == sport ? sportRow : hyperRow, shownIn.trueRangeKm, reason: 'the row of the mode in use is the figure above it');
        }
        // Parked, from each mode's riding km per %: the same order.
        final parked = at(7, basis: {3: 80 / 60, 7: 70 / 60});
        expect(parked.modeKm[7]!, lessThanOrEqualTo(parked.modeKm[3]!));
        expect(parked.trueRangeKm, parked.modeKm[7]);
        // The order is the scooter's: rated the other way, Hyper may lead.
        final flipped = n.estimateRange(
            currentSoc: 60, rawSoc: 60, stockRange: 80, mode: 7, modeStockKm: const {6: 110, 2: 95, 3: 70, 7: 80});
        expect(flipped.trueRangeKm, greaterThan(flipped.modeKm[3]!));
      });
    });

    test('segments without a mode count towards the overall ratio only', () {
      withHealth((async, c, v) {
        final n = c.read(batteryHealthProvider.notifier)
          ..seedSegments([for (final s in owner) seg(s.distanceKm, null, s.stockKmPerPercent!, s.rangeRatio!, s.timestamp)]);
        final all = n.estimateRange(currentSoc: 54, rawSoc: 54, stockRange: 68);
        final sport = n.estimateRange(currentSoc: 54, rawSoc: 54, stockRange: 68, mode: 3);
        expect(sport.ratio, closeTo(all.ratio, 1e-12));
        expect(sport.confidencePercent, all.confidencePercent);
      });
    });

    test('short Normal rides, as a second rider\'s: the figure is the one before', () {
      withHealth((async, c, v) {
        // 0.5-2 km segments at 0.68-1.43 of the scooter, settling near 1.05.
        const ratios = [0.68, 1.43, 1.1, 0.9, 1.2, 1.0, 1.3, 0.85, 1.05, 1.15, 0.95, 1.1, 1.0, 1.25, 0.9, 1.05, 1.1, 0.98];
        final n = c.read(batteryHealthProvider.notifier)
          ..seedSegments([
            for (var i = 0; i < ratios.length; i++) seg(0.5 + (i % 4) * 0.5, i == 5 || i == 11 ? 6 : 2, 1.6, ratios[i], i),
          ]);
        final before = n.estimateRange(currentSoc: 70, rawSoc: 70, stockRange: 112);
        final now = n.estimateRange(currentSoc: 70, rawSoc: 70, stockRange: 112, mode: 2);
        expect(before.confidencePercent, greaterThanOrEqualTo(TrueRange.replacesStockAt));
        expect((now.trueRangeKm - before.trueRangeKm).abs(), lessThanOrEqualTo(1));
        // Their scooter's figure hardly moves on parking: neither does ours.
        final parked = n.estimateRange(currentSoc: 70, rawSoc: 70, stockRange: 113, mode: 2, basisKmPerPercent: 112 / 70);
        expect((parked.trueRangeKm - now.trueRangeKm).abs(), lessThanOrEqualTo(1));
      });
    });

    test('below the evidence floor the basis is not used: the scooter\'s figure stands', () {
      withHealth((async, c, v) {
        final n = c.read(batteryHealthProvider.notifier)..seedSegments([owner.first]);
        final r = n.estimateRange(currentSoc: 82, rawSoc: 82, stockRange: 113, mode: 7, basisKmPerPercent: 80 / 82);
        expect((r.trueRangeKm, r.basisKmPerPercent), (113, null));
      });
    });

    // At 82 % the scooter said 80 riding and 113 parked; the learned
    // figure read 60 riding and 85-91 a minute after parking.
    test('parking does not move the figure: the riding km per % stands in for the parked one', () async {
      SharedPreferences.setMockInitialValues({});
      await PrefsService.init();
      fakeAsync((async) {
        final c = ProviderContainer(overrides: [vehicleProvider.overrideWith(_Vehicle.new)]);
        c.listen(batteryHealthProvider, (_, _) {});
        c.listen(trueRangeProvider, (_, _) {});
        c.listen(screenStateProvider, (_, _) {});
        final v = c.read(vehicleProvider.notifier) as _Vehicle;
        v.setConnected(true);
        v.setLocked(false);
        c.read(batteryHealthProvider.notifier).seedSegments(owner);
        v.setDriveMode(DriveMode.sport);
        v.setSpeed(30);
        v.put((s) => s.copyWith(batterySoc: 82, rawBatterySoc: 82, range: 80));
        async.elapse(const Duration(seconds: 6));
        expect(c.read(screenStateProvider), ScreenState.riding);
        final riding = c.read(trueRangeProvider);
        expect(riding.basisKmPerPercent, isNull);
        expect(riding.trueRangeKm, (80 * riding.ratio).round());

        v.setSpeed(0);
        v.setVehicleState(VehicleState.parked);
        v.put((s) => s.copyWith(range: 113));
        async.elapse(const Duration(seconds: 6));
        expect(c.read(screenStateProvider), ScreenState.parked);
        final parked = c.read(trueRangeProvider);
        expect(parked.stockRangeKm, 113);
        expect(parked.basisKmPerPercent, closeTo(80 / 82, 1e-9));
        expect((parked.trueRangeKm - riding.trueRangeKm).abs(), lessThanOrEqualTo(2));
        // The scale of the per-mode list agrees with it.
        final scale = modeRangeScale(c.read(rangeReadoutProvider),
            trueRange: parked, peeking: false, mode: DriveMode.sport, basis: c.read(batteryHealthProvider).rangeBasis, soc: 82)!;
        expect(scale.shown(DriveMode.sport, 113, false), c.read(rangeReadoutProvider).shownKm);

        // The basis is one number per mode, kept across a restart once a
        // ride ends.
        c.read(rideActiveProvider.notifier).set(true);
        c.read(rideActiveProvider.notifier).set(false);
        final stored = jsonDecode(PrefsService.getString(PrefsKeys.rangeBasis, '{}')) as Map;
        expect(stored, {'3': closeTo(80 / 82, 1e-9)});
        final c2 = ProviderContainer();
        expect(c2.read(batteryHealthProvider).rangeBasis, {3: closeTo(80 / 82, 1e-9)});
        c2.dispose();
        c.dispose();
      });
      PrefsService.resetForTest();
    });
  });

  // The learned range once forgot every ride at each app restart.
  group('segment persistence', () {
    setUp(AnalyticsLogger.instance.resetForTest);
    tearDown(PrefsService.resetForTest);

    RideSegment seg(int i) => RideSegment(
          startSoc: 90,
          endSoc: 80,
          startOdometer: i * 10,
          endOdometer: i * 10 + 8,
          driveMode: 2,
          avgTempC: 30,
          timestamp: i,
        );
    String stored(int n) => jsonEncode([for (var i = 0; i < n; i++) seg(i).toJson()]);

    void withStored(void Function(FakeAsync async, ProviderContainer c, _Vehicle v) body) {
      fakeAsync((async) {
        final c = ProviderContainer(overrides: [vehicleProvider.overrideWith(_Vehicle.new)]);
        c.listen(batteryHealthProvider, (_, _) {});
        c.listen(vehicleProvider, (_, _) {});
        final v = c.read(vehicleProvider.notifier) as _Vehicle;
        v.setConnected(true);
        v.setLocked(false);
        final tracker = RideTracker(c)..start();
        async.elapse(const Duration(milliseconds: 100));
        body(async, c, v);
        tracker.stop();
        c.dispose();
      });
    }

    // 36 km/h is 10 m/s: the ride starts after 10 s and ends 30 s after
    // the motor goes off.
    void ride(FakeAsync async, _Vehicle v, {required int km, required int socUsed}) {
      v.setBattery(80);
      v.setVehicleState(VehicleState.ready);
      v.setSpeed(36);
      async.elapse(const Duration(seconds: 12));
      v.put((s) => s.copyWith(odometer: s.odometer + km));
      v.setBattery(80 - socUsed);
      v.setSpeed(0);
      v.setVehicleState(VehicleState.parked);
      async.elapse(const Duration(seconds: 31));
    }

    test('another rider unlocking brings their own rides', () async {
      SharedPreferences.setMockInitialValues({
        PrefsKeys.riderOwner: 'aa',
        PrefsKeys.ridersKnown: 'aa,bb',
        PrefsKeys.riderLast: 'aa',
        'rider.aa.${PrefsKeys.rideSegments}': stored(2),
        'rider.bb.${PrefsKeys.rideSegments}': stored(5),
      });
      await PrefsService.init();
      final c = ProviderContainer();
      addTearDown(c.dispose);
      c.listen(batteryHealthProvider, (_, _) {});
      expect(c.read(batteryHealthProvider).segments.length, 2);
      await PrefsService.useRider('bb');
      c.read(riderEpochProvider.notifier).bump();
      expect(c.read(batteryHealthProvider).segments.length, 5);
    });

    test('a finished ride is written to prefs and read back by a new notifier', () async {
      SharedPreferences.setMockInitialValues({'rideSegments': stored(2)});
      await PrefsService.init();
      withStored((async, c, v) {
        expect(c.read(batteryHealthProvider).segments.length, 2, reason: 'stored rides replace the mock seeds');
        expect(AnalyticsLogger.instance.recent('range', 'segments_loaded').single['data'], {'count': 2});
        ride(async, v, km: 6, socUsed: 5);
        final segments = c.read(batteryHealthProvider).segments;
        expect(segments.length, 3);
        expect(segments.last.distanceKm, 6);
        expect(segments.last.socUsed, closeTo(5, 1e-9));
        final saved = AnalyticsLogger.instance.recent('range', 'segment_saved').single['data'] as Map;
        expect(saved['km'], 6);
        expect(saved['count'], 3);
        // What the scooter predicted while it was ridden: 112 km at 80 %
        // (a little under 80 in the raw SOC the segment is measured in).
        expect(segments.last.stockKmPerPercent, closeTo(1.4, 0.02));
        expect(saved['stock_km_pct'], closeTo(1.4, 0.02));
        expect(saved['ratio'], closeTo(1.2 / 1.4, 0.02));
      });
      final raw = PrefsService.getString(PrefsKeys.rideSegments, '');
      expect((jsonDecode(raw) as List).length, 3);
      final c2 = ProviderContainer();
      final again = c2.read(batteryHealthProvider).segments;
      expect(again.length, 3);
      expect(again.last.distanceKm, 6);
      expect(again.last.kmPerPercent, closeTo(1.2, 1e-9));
      expect(again.last.stockKmPerPercent, closeTo(1.4, 0.02));
      // The two rides an earlier build stored carry no prediction: kept in
      // the history, not counted, and the scooter's figure stands.
      expect(again.first.stockKmPerPercent, isNull);
      final r = c2.read(batteryHealthProvider.notifier).estimateRange(currentSoc: 75, rawSoc: 75, stockRange: 105);
      expect((r.ridesUsed, r.evidenceKm, r.trueRangeKm), (1, 6.0, 105));
      expect(r.confidencePercent, lessThan(TrueRange.replacesStockAt));
      c2.dispose();
    });

    test('a ride too short to count is not stored', () async {
      SharedPreferences.setMockInitialValues({'rideSegments': stored(2)});
      await PrefsService.init();
      withStored((async, c, v) {
        ride(async, v, km: 0, socUsed: 5);
        expect(c.read(batteryHealthProvider).segments.length, 2);
      });
      final raw = PrefsService.getString(PrefsKeys.rideSegments, '');
      expect((jsonDecode(raw) as List).length, 2);
    });

    test('with the CAN odometer, a ride under a kilometre counts, to the metre', () async {
      SharedPreferences.setMockInitialValues({'rideSegments': stored(2)});
      await PrefsService.init();
      withStored((async, c, v) {
        v.put((s) => s.copyWith(odometerM: 33101528));
        v.setBattery(80);
        v.setVehicleState(VehicleState.ready);
        v.setSpeed(36);
        async.elapse(const Duration(seconds: 12));
        v.put((s) => s.copyWith(odometerM: 33101528 + 740));
        v.setBattery(79);
        v.setSpeed(0);
        v.setVehicleState(VehicleState.parked);
        async.elapse(const Duration(seconds: 31));
        final segments = c.read(batteryHealthProvider).segments;
        expect(segments.length, 3, reason: 'the whole-km odometer did not move; the metres did');
        expect(segments.last.distanceM, 740);
        expect(segments.last.distanceKm, closeTo(0.74, 1e-9));
        expect(segments.last.kmPerPercent, closeTo(0.74, 1e-9));
        final saved = AnalyticsLogger.instance.recent('range', 'segment_saved').single['data'] as Map;
        expect(saved['measured'], isTrue);
      });
      final raw = PrefsService.getString(PrefsKeys.rideSegments, '');
      final last = (jsonDecode(raw) as List).last as Map;
      expect(last['distanceM'], 740);
    });

    test('a measured ride under the minimum is not stored', () async {
      SharedPreferences.setMockInitialValues({'rideSegments': stored(2)});
      await PrefsService.init();
      withStored((async, c, v) {
        v.put((s) => s.copyWith(odometerM: 1000000));
        v.setBattery(80);
        v.setVehicleState(VehicleState.ready);
        v.setSpeed(36);
        async.elapse(const Duration(seconds: 12));
        v.put((s) => s.copyWith(odometerM: 1000000 + 300));
        v.setBattery(79);
        v.setSpeed(0);
        v.setVehicleState(VehicleState.parked);
        async.elapse(const Duration(seconds: 31));
        expect(c.read(batteryHealthProvider).segments.length, 2);
      });
    });

    test('the stored list is capped at maxSegments, newest kept', () async {
      SharedPreferences.setMockInitialValues({'rideSegments': stored(BatteryHealthNotifier.maxSegments + 5)});
      await PrefsService.init();
      withStored((async, c, v) {
        final loaded = c.read(batteryHealthProvider).segments;
        expect(loaded.length, BatteryHealthNotifier.maxSegments);
        expect(loaded.first.timestamp, 5);
        ride(async, v, km: 6, socUsed: 5);
        expect(c.read(batteryHealthProvider).segments.length, BatteryHealthNotifier.maxSegments);
      });
      final raw = PrefsService.getString(PrefsKeys.rideSegments, '');
      final list = jsonDecode(raw) as List;
      expect(list.length, BatteryHealthNotifier.maxSegments);
      expect((list.first as Map)['timestamp'], 6);
    });

    // A logged ride (23 min, 11.24 km, 56.9 -> 41.5 %):
    // seconds from its start, speed, state, raw SOC, odometer at each change
    // of moving / state. The build on the scooter stored 7 + 1 + 3 km.
    const ride3 = <(int, int, VehicleState, double, int)>[
      (9, 0, VehicleState.ready, 56.89, 33179),
      (12, 3, VehicleState.riding, 56.87, 33179),
      (15, 0, VehicleState.ready, 56.86, 33179),
      (24, 3, VehicleState.riding, 56.83, 33179),
      (47, 0, VehicleState.ready, 56.75, 33179),
      (70, 30, VehicleState.riding, 56.74, 33179),
      (792, 0, VehicleState.ready, 48.90, 33186),
      (794, 30, VehicleState.riding, 48.90, 33186),
      (885, 0, VehicleState.ready, 47.50, 33187),
      (893, 1, VehicleState.riding, 47.50, 33187),
      (895, 0, VehicleState.ready, 47.50, 33187),
      (898, 1, VehicleState.riding, 47.49, 33187),
      (899, 0, VehicleState.ready, 47.49, 33187),
      (900, 1, VehicleState.riding, 47.49, 33187),
      (909, 0, VehicleState.ready, 47.46, 33187),
      (913, 1, VehicleState.riding, 47.45, 33187),
      (917, 0, VehicleState.ready, 47.44, 33187),
      (922, 2, VehicleState.riding, 47.43, 33187),
      (925, 0, VehicleState.ready, 47.39, 33187),
      (936, 3, VehicleState.riding, 47.33, 33187),
      (951, 0, VehicleState.ready, 47.10, 33187),
      (962, 7, VehicleState.riding, 47.02, 33187),
      (969, 0, VehicleState.ready, 46.88, 33187),
      (979, 30, VehicleState.riding, 46.82, 33187),
      (1333, 0, VehicleState.ready, 41.73, 33190),
      (1335, 0, VehicleState.parked, 41.72, 33190),
      (1363, 1, VehicleState.riding, 41.71, 33190),
      (1373, 0, VehicleState.ready, 41.56, 33190),
      (1375, 0, VehicleState.parked, 41.56, 33190),
      (1387, 3, VehicleState.riding, 41.55, 33190),
      (1389, 0, VehicleState.parked, 41.54, 33190),
    ];

    test('a stop-and-go ride is one segment, not one per junction', () async {
      SharedPreferences.setMockInitialValues({'rideSegments': stored(2)});
      await PrefsService.init();
      withStored((async, c, v) {
        v.put((s) => s.copyWith(odometer: 33179, rawBatterySoc: 56.9, batterySoc: 56, driveMode: DriveMode.sport));
        var at = 0;
        for (final (t, speed, vs, soc, odo) in ride3) {
          async.elapse(Duration(seconds: t - at));
          at = t;
          v.put((s) => s.copyWith(speed: speed, vehicleState: vs, rawBatterySoc: soc, batterySoc: soc.floor(), odometer: odo));
          expect(c.read(batteryHealthProvider).segments.length, 2, reason: 'no segment mid-ride (t=$t)');
        }
        async.elapse(const Duration(seconds: 12));
        v.setLocked(true);
        async.flushMicrotasks();
        final segments = c.read(batteryHealthProvider).segments;
        expect(segments.length, 3);
        expect(segments.last.startOdometer, 33179);
        expect(segments.last.distanceKm, 11);
        expect(segments.last.socUsed, closeTo(56.74 - 41.54, 0.2));
        expect(segments.last.driveMode, driveModeIndex(DriveMode.sport));
        expect(AnalyticsLogger.instance.recent('range', 'segment_saved').length, 1);
        expect(AnalyticsLogger.instance.recent('ride', 'end').length, 1);
      });
    });

    test('a segment takes the mode most of the ride was ridden in', () async {
      SharedPreferences.setMockInitialValues({'rideSegments': stored(2)});
      await PrefsService.init();
      withStored((async, c, v) {
        v.put((s) => s.copyWith(rawBatterySoc: 80, vehicleState: VehicleState.riding, speed: 36, driveMode: DriveMode.hyper));
        async.elapse(const Duration(seconds: 60));
        v.put((s) => s.copyWith(driveMode: DriveMode.normal));
        async.elapse(const Duration(seconds: 15));
        v.put((s) => s.copyWith(rawBatterySoc: 75, odometer: s.odometer + 4, speed: 0, vehicleState: VehicleState.parked));
        async.elapse(const Duration(seconds: 31));
        expect(c.read(batteryHealthProvider).segments.last.driveMode, driveModeIndex(DriveMode.hyper));
      });
    });

    // What an earlier build left in prefs after a day of rides.
    test('pieces of one ride already in prefs are joined on load; separate rides are kept', () async {
      const t = 1794500000;
      RideSegment piece(double s0, double s1, int o0, int o1, int at) => RideSegment(
          startSoc: s0, endSoc: s1, startOdometer: o0, endOdometer: o1, driveMode: 3, avgTempC: 37, timestamp: t + at);
      final split = [
        piece(84.98, 64.7, 33165, 33174, 0),
        piece(64.0, 57.0, 33174, 33179, 2546),
        piece(56.7, 48.9, 33179, 33186, 3467),
        piece(48.9, 47.5, 33186, 33187, 3559),
        piece(46.8, 41.7, 33187, 33190, 4008),
      ];
      SharedPreferences.setMockInitialValues({'rideSegments': jsonEncode([for (final s in split) s.toJson()])});
      await PrefsService.init();
      final c = ProviderContainer();
      final loaded = c.read(batteryHealthProvider).segments;
      expect([for (final s in loaded) s.distanceKm], [9, 5, 11]);
      expect(loaded.last.startSoc, 56.7);
      expect(loaded.last.endSoc, 41.7);
      expect(loaded.last.timestamp, t + 4008);
      expect(AnalyticsLogger.instance.recent('range', 'segments_merged').single['data'], {'from': 5, 'to': 3});
      expect(BatteryHealthNotifier.mergeSplitSegments(loaded).length, 3, reason: 'idempotent');
      c.dispose();
    });

    test('joined pieces keep the scooter\'s prediction only when every piece had one', () {
      RideSegment piece(double s0, double s1, int o0, int o1, double? stock) => RideSegment(
          startSoc: s0, endSoc: s1, startOdometer: o0, endOdometer: o1, driveMode: 3, avgTempC: 37, timestamp: 0, stockKmPerPercent: stock);
      final both = BatteryHealthNotifier.mergeSplitSegments([piece(60, 50, 100, 106, 1.0), piece(50, 45, 106, 108, 2.0)]);
      expect(both.single.stockKmPerPercent, closeTo(1.25, 1e-9), reason: 'by distance: 6 km at 1.0, 2 km at 2.0');
      final one = BatteryHealthNotifier.mergeSplitSegments([piece(60, 50, 100, 106, null), piece(50, 45, 106, 108, 2.0)]);
      expect(one.single.stockKmPerPercent, isNull);
    });

    test('a charge or a gap in the odometer between segments is never joined over', () {
      RideSegment piece(double s0, double s1, int o0, int o1, int at) => RideSegment(
          startSoc: s0, endSoc: s1, startOdometer: o0, endOdometer: o1, driveMode: 3, avgTempC: 37, timestamp: at);
      expect(BatteryHealthNotifier.mergeSplitSegments([piece(60, 50, 100, 108, 0), piece(55, 45, 108, 116, 300)]).length, 2);
      expect(BatteryHealthNotifier.mergeSplitSegments([piece(60, 50, 100, 108, 0), piece(50, 45, 111, 116, 300)]).length, 2);
      expect(BatteryHealthNotifier.mergeSplitSegments([piece(60, 50, 100, 108, 0), piece(50, 45, 108, 116, 601)]).length, 2);
      expect(BatteryHealthNotifier.mergeSplitSegments([piece(60, 50, 100, 108, 0), piece(50, 45, 108, 116, 600)]).length, 1);
    });

    test('the estimate weights a segment by its distance', () {
      withStored((async, c, v) {
        final n = c.read(batteryHealthProvider.notifier);
        n.seedSegments([
          const RideSegment(startSoc: 90, endSoc: 70, startOdometer: 0, endOdometer: 20, driveMode: 2, avgTempC: 30, timestamp: 1, stockKmPerPercent: 1),
          const RideSegment(startSoc: 70, endSoc: 50, startOdometer: 20, endOdometer: 40, driveMode: 2, avgTempC: 30, timestamp: 2, stockKmPerPercent: 1),
          const RideSegment(startSoc: 50, endSoc: 49.5, startOdometer: 40, endOdometer: 41, driveMode: 2, avgTempC: 30, timestamp: 3, stockKmPerPercent: 1),
        ]);
        final r = n.estimateRange(currentSoc: 50, rawSoc: 50, stockRange: 70);
        expect(r.ratio, closeTo(1.0, 0.05), reason: 'the 1 km / 0.5 % segment (2 km/%) barely moves it');
        expect(r.confidencePercent, 61);
      });
    });

    test('corrupt or wrong-shaped stored data starts from the seeds, without throwing', () async {
      for (final bad in ['{"not": "a list"}', 'not json', '[{"startSoc": "ninety"}]', '[1, 2]']) {
        SharedPreferences.setMockInitialValues({'rideSegments': bad});
        await PrefsService.init();
        final c = ProviderContainer();
        expect(c.read(batteryHealthProvider).segments.length, 8, reason: bad);
        c.dispose();
      }
    });
  });

  group('trueRangeProvider', () {
    test('computes from vehicle + health state', () {
      withHealth((async, c, v) {
        c.listen(trueRangeProvider, (_, _) {});
        async.elapse(const Duration(seconds: 1));
        final tr = c.read(trueRangeProvider);
        expect(tr.stockRangeKm, c.read(vehicleProvider).range);
        expect(tr.ridesUsed, 8);
        expect(tr.confidencePercent, 100);
      });
    });
  });

  // MoveOS 5 keeps driveMode at the last stock mode while the custom one is
  // ridden; the scooter's range for it arrives on its own key.
  test('in the custom mode the correction is applied to the scooter\'s range for that mode', () {
    fakeAsync((async) {
      final c = ProviderContainer(overrides: [vehicleProvider.overrideWith(_Vehicle.new)]);
      c.listen(trueRangeProvider, (_, _) {});
      final v = c.read(vehicleProvider.notifier) as _Vehicle;
      v.put((s) => s.copyWith(range: 120, customRide: s.customRide.copyWith(rangeKm: 170)));
      expect(c.read(trueRangeProvider).stockRangeKm, 120);
      v.put((s) => s.copyWith(customRideActive: true));
      final tr = c.read(trueRangeProvider);
      expect(tr.stockRangeKm, 170);
      expect(tr.trueRangeKm, (170 * tr.ratio).round());
      expect(scooterRangeKm(const VehicleData(range: 120, customRideActive: true)), 120,
          reason: 'until the scooter has sent a range for the custom mode');
      c.dispose();
    });
  });

  group('cell warning detection', () {
    test('no warning with the cells together, at any charge', () {
      withHealth((async, c, v) {
        async.elapse(BatteryHealthNotifier.sampleInterval * 4);
        expect(c.read(cellWarningProvider), isNull);
        // Low charge alone is not a weak cell: there is no voltage rule,
        // and near empty, where any pack's cells pull apart, none is judged.
        v.setBattery(8);
        async.elapse(BatteryHealthNotifier.sampleInterval * 4);
        expect(c.read(cellWarningProvider), isNull);
      });
    });

    // A Gen 1 test pack rests 240 to 320 mV apart all day. A
    // warning for that would never go away; one on a voltage came and went
    // with the throttle. What is warned about is the weak cell giving way
    // under load, while it does.
    test('a pack that rests uneven is not a status-bar warning; the weak cell giving way under load is, and it goes again', () {
      withHealth((async, c, v) {
        const sample = BatteryHealthNotifier.sampleInterval;
        final diag = c.read(batteryDiagnosticsProvider.notifier);
        diag.setDegradedCells(true);
        async.elapse(sample * (BatteryHealthNotifier.cellSettleReadings + 2));
        final rest = c.read(cellWarningProvider)!;
        expect(rest.severity, CellWarningSeverity.advisory, reason: 'a standing fact, for the battery page');
        expect(rest.weakCellIndex, 3);

        // Gentle riding: the gap barely moves.
        v.setVehicleState(VehicleState.riding);
        v.setSpeed(30);
        v.setPower(2);
        async.elapse(sample * 3);
        expect(c.read(cellWarningProvider)!.severity, CellWarningSeverity.advisory);

        // Hard acceleration: the weak cell falls away.
        v.setPower(8);
        async.elapse(sample * 2);
        final strained = c.read(cellWarningProvider)!;
        expect(strained.severity, CellWarningSeverity.warning);
        expect(strained.spreadMv - rest.spreadMv, greaterThanOrEqualTo(BatteryHealthNotifier.strainExtraMv));
        expect(strained.message, contains('sagging under load'));

        // Easing off: it holds for a few samples, so it does not blink
        // with the throttle, and then goes.
        v.setPower(2);
        async.elapse(sample * (BatteryHealthNotifier.strainHoldReadings - 1));
        expect(c.read(cellWarningProvider)!.severity, CellWarningSeverity.warning);
        async.elapse(sample * 3);
        expect(c.read(cellWarningProvider)!.severity, CellWarningSeverity.advisory);

        final levels = [for (final e in AnalyticsLogger.instance.recent('battery', 'cell_warning')) (e['data'] as Map)['level']];
        expect(levels, ['advisory', 'warning', 'advisory']);
        v.setPower(0);
        v.setSpeed(0);
      });
    });

    test('a healthy pack under the same load: nothing', () {
      withHealth((async, c, v) {
        async.elapse(BatteryHealthNotifier.sampleInterval * 4);
        v.setVehicleState(VehicleState.riding);
        v.setSpeed(60);
        v.setPower(8);
        async.elapse(BatteryHealthNotifier.sampleInterval * 4);
        expect(c.read(cellWarningProvider), isNull);
        v.setPower(0);
        v.setSpeed(0);
      });
    });
  });

  group('the battery at its own limit', () {
    // The most this battery has offered: 12.3 kW (full).
    VehicleData at({required double kw, required int limitW, int peakW = 12300}) => const VehicleData()
        .copyWith(power: kw, dischargePowerLimitW: limitW, batterySoc: 55, peaks: ScooterPeaks(dischargeLimitW: peakW));
    bool alert(VehicleData v) => v.batteryAtLimit;

    test('shown on the power readout, never as a banner: it comes and goes with the throttle', () {
      expect(at(kw: 5.0, limitW: 7600).alerts, isEmpty);
    });

    test('limited when the battery has cut its limit and the draw reaches it, whatever the cell voltages', () {
      // `power` is on the display scale (pack kW x 0.708); the limit is pack watts.
      expect(alert(at(kw: 5.0, limitW: 7600)), isTrue, reason: '7.06 kW at the pack, 93 % of a limit at 62 % of its best');
      expect(alert(at(kw: 5.0, limitW: 5400)), isTrue, reason: 'past the limit');
      expect(alert(at(kw: 5.0, limitW: 8000)), isFalse, reason: '88 % of it');
    });

    test('nothing for a hard pull against a limit that is still near its best', () {
      expect(alert(at(kw: 6.35, limitW: 9867)), isFalse, reason: 'at 56 %: 91 % of a limit at 80 % of its best');
      expect(alert(at(kw: 7.7, limitW: 11979)), isFalse, reason: 'full battery, full throttle');
      expect(alert(at(kw: 5.0, limitW: 7600, peakW: 0)), isFalse, reason: 'no best yet to compare with');
    });

    test('not without a limit from the battery, and not on a trickle', () {
      expect(alert(at(kw: 6.0, limitW: 0)), isFalse, reason: 'no reading (locked, or no CAN stream)');
      expect(alert(at(kw: 0.5, limitW: 500)), isFalse, reason: 'under 1 kW shown');
      expect(alert(at(kw: -2.0, limitW: 1000)), isFalse, reason: 'regenerating');
    });
  });

  group('seedSegments', () {
    test('replaces segments with the given list', () {
      withHealth((async, c, v) {
        final notifier = c.read(batteryHealthProvider.notifier);
        notifier.seedSegments([
          const RideSegment(startSoc: 95, endSoc: 85, startOdometer: 0, endOdometer: 8000, driveMode: 2, avgTempC: 30, timestamp: 100),
        ]);
        expect(c.read(batteryHealthProvider).segments.length, 1);
      });
    });

    test('empty seed gives zero segments', () {
      withHealth((async, c, v) {
        final notifier = c.read(batteryHealthProvider.notifier);
        notifier.seedSegments([]);
        expect(c.read(batteryHealthProvider).segments, isEmpty);
      });
    });
  });

  group('predictedRange toggle', () {
    test('trueRangeProvider still computes when toggle is off', () {
      withHealth((async, c, v) {
        c.listen(trueRangeProvider, (_, _) {});
        c.read(ridingSettingsProvider.notifier).forceFeature(RidingFeature.predictedRange, false);
        async.elapse(const Duration(seconds: 1));
        final tr = c.read(trueRangeProvider);
        expect(tr.ridesUsed, 8, reason: 'data collection continues regardless of toggle');
        expect(tr.confidencePercent, 100);
        expect(c.read(ridingSettingsProvider).isOn(RidingFeature.predictedRange), isFalse);
      });
    });

    test('predictedRange defaults to true', () {
      withHealth((async, c, v) {
        expect(c.read(ridingSettingsProvider).isOn(RidingFeature.predictedRange), isTrue);
      });
    });
  });

  test('health snapshots store the pack voltage, not the bus voltage', () {
    fakeAsync((async) {
      final c = ProviderContainer(overrides: [batteryDiagnosticsProvider.overrideWith(_FixedDiagnostics.new)]);
      c.listen(batteryHealthProvider, (_, _) {});
      c.read(vehicleProvider.notifier).setSpeed(30);
      async.elapse(BatteryHealthNotifier.sampleInterval);
      expect(c.read(batteryHealthProvider).snapshots.last.packVoltage, 54.5);
      c.dispose();
    });
  });

  // Cell frames arrive every ~15 s; min/max/spread from a few
  // cells is not a reading of the pack.
  test('no health snapshot until every cell has reported', () {
    fakeAsync((async) {
      final c = ProviderContainer(overrides: [
        batteryDiagnosticsProvider.overrideWith(() => _FixedDiagnostics(cellsSeen: 4)),
      ]);
      c.listen(batteryHealthProvider, (_, _) {});
      c.read(vehicleProvider.notifier).setSpeed(30);
      async.elapse(BatteryHealthNotifier.sampleInterval * 3);
      expect(c.read(batteryHealthProvider).snapshots, isEmpty);
      c.dispose();
    });
  });
}

class _FixedDiagnostics extends BatteryDiagnosticsNotifier {
  _FixedDiagnostics({this.cellsSeen = 14});
  final int cellsSeen;

  @override
  BatteryDiagnostics build() => BatteryDiagnostics.compute(
        cellVoltages: [for (var i = 0; i < 14; i++) i < cellsSeen ? 3.9 : 0],
        temps: const [],
        busVoltage: 25.2,
        packVoltage: 54.5,
        batteryCurrent: 3,
      );
}
