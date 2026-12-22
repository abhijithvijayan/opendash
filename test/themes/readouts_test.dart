import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/models/charge_session.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/services/trusted_clock.dart';
import 'package:opendash/state/charge_energy_state.dart';
import 'package:opendash/state/range_readout.dart';
import 'package:opendash/themes/engine/core_kit.dart';
import 'package:opendash/themes/engine/theme_api.dart';

/// What the readouts added for Apex's pages and charging face tell a theme:
/// only what core already shows, and nothing while it is unknown.
void main() {
  final now = DateTime(2026, 11, 29, 14, 0);
  ChargingView view(VehicleData v, {double kw = 2.4, bool showPercentDecimal = false}) =>
      chargingViewFor(v, ChargeEnergyState(chargingPowerKw: kw, currentKwh: 0.8),
          useMiles: false, useF: false, use24: true, now: now, showPercentDecimal: showPercentDecimal);

  const charging = VehicleData(
    isCharging: true,
    vehicleState: VehicleState.charging,
    chargingState: ChargingState.charging,
    batterySoc: 42,
    minutesTo80: 55,
    minutesToFull: 100,
    chargeStartTime: 'before 13:10',
  );

  setUp(TrustedClock.resetForTest);

  group('the precise level on the charging face', () {
    VehicleData at(int soc, double raw) => charging.copyWith(batterySoc: soc, rawBatterySoc: raw, socSeen: true, hhmisConnected: true);

    test("the scooter's precise level, cut to a tenth: 82.47 is 82 and .4", () {
      final c = view(at(82, 82.47), showPercentDecimal: true);
      expect((c.whole, c.tenth, c.shownSoc), (82, '.4', 82));
    });

    test('the decimal is off by default and does not change the whole percent', () {
      final c = view(at(82, 82.47));
      expect((c.whole, c.tenth, c.shownSoc), (null, null, 82));
    });

    test('its own whole number, which the dashboards show, may be one higher', () {
      final c = view(at(83, 82.6), showPercentDecimal: true);
      expect((c.whole, c.tenth), (82, '.6'), reason: '82.6 % on the charger, 83 % on the dash: the same level');
    });

    test('at 100, or unknown, or a percent and more apart: the whole number alone', () {
      for (final v in [at(100, 99.96), at(42, 0), at(42, 44.2), charging.copyWith(rawBatterySoc: 42.5, socSeen: false, hhmisConnected: true)]) {
        final c = view(v, showPercentDecimal: true);
        expect((c.whole, c.tenth), (null, null), reason: '${v.batterySoc} / ${v.rawBatterySoc}');
        expect(c.shownSoc, c.soc);
      }
    });
  });

  test('the lock readouts carry the opt-in charging decimal for every pack layout', () {
    const lock = LockView(
      time: '14:00',
      date: null,
      soc: 82,
      tenth: '.4',
      socSeen: false,
      level: Level.normal,
      range: null,
      rangeDim: false,
      limp: false,
      unit: 'km',
      charge: 'Charging',
      notCharging: false,
    );
    expect(lockReading(lock, 'soc').text, '82.4%');
    expect(lockReading(lock, 'value').text, '82.4');
  });

  group('the charging face', () {
    test('times to 80 % and to full, only while charging', () {
      final v = view(charging);
      expect(v.charging, isTrue);
      expect(v.to80At, '14:55');
      expect(v.fullAt, '15:40');

      final done = view(charging.copyWith(chargingState: ChargingState.complete, batterySoc: 100));
      expect(done.complete, isTrue);
      expect(done.fullAt, isNull);
      expect(done.to80At, isNull);

      final waiting = view(charging.copyWith(chargingState: ChargingState.initializing));
      expect(waiting.charging, isFalse);
      expect(waiting.fullAt, isNull);

      final unplugged = view(charging.copyWith(chargingState: ChargingState.notCharging));
      expect(unplugged.notCharging, isTrue);
      expect(unplugged.fullAt, isNull);

      final idle = view(charging.copyWith(fcChargeIdle: true));
      expect(idle.fullAt, isNull);
    });

    test('no 80 % time past 80 %, and no time HHMIS has not sent', () {
      expect(view(charging.copyWith(batterySoc: 85)).to80At, isNull);
      expect(view(charging.copyWith(batterySoc: 85)).fullAt, isNotNull);
      expect(view(charging.copyWith(minutesToFull: 0)).fullAt, isNull);
    });

    test('the rate only while charging and above 0', () {
      expect(view(charging).rateKw, '2.40');
      expect(view(charging, kw: 0).rateKw, isNull);
      expect(view(charging.copyWith(chargingState: ChargingState.initializing)).rateKw, isNull);
      expect(view(charging.copyWith(chargingState: ChargingState.complete)).rateKw, isNull);
    });

    test('the start as core has it, "before" a time when the app started mid-charge', () {
      expect(view(charging).started, 'before 13:10');
      expect(view(charging.copyWith(chargeStartTime: '')).started, isNull);
    });

    test('the limit only on a charger that stops at it', () {
      expect(view(charging.copyWith(chargeLimit: 80)).limit, isNull);
      expect(view(charging.copyWith(chargeLimit: 80, isHyperCharger: true)).limit, 80);
      expect(view(charging.copyWith(isHyperCharger: true)).charger, ChargerKind.hyper);
    });

    test('ranges by mode as core shows them: a mode the scooter lacks has none', () {
      final v = view(charging.copyWith(rangeEco: 151, rangeNormal: 120, rangeSport: 0, rangeHyper: 0));
      expect([for (final r in v.ranges) r.mode], [DriveMode.eco, DriveMode.normal]);
      expect(v.ranges.first.value, '151');
    });

    test('ranges by mode on the learned range\'s scale while it is shown', () {
      final v = chargingViewFor(charging.copyWith(rangeEco: 150, rangeNormal: 133), const ChargeEnergyState(),
          useMiles: false, useF: false, use24: true, now: now, scale: const ModeRangeScale({DriveMode.eco: 0.8, DriveMode.normal: 0.8}, approx: true));
      expect([for (final r in v.ranges) (r.value, r.approx)], [('120', true), ('105', true)]);
    });
  });

  group('the motor', () {
    test('a controller asleep (exactly 0, motor off) is unknown, not 0 °C', () {
      const off = VehicleData(vehicleState: VehicleState.parked, mcuTemp: 0, mcuTempSeen: true, motorTemp: 0);
      final m = motorViewFor(off, useF: false);
      expect(m.controller.text, isNull);
      expect(m.motor.text, isNull);
      final on = motorViewFor(off.copyWith(vehicleState: VehicleState.ready, mcuTemp: 0), useF: false);
      expect(on.controller.text, '0');
    });

    test('torque against what this scooter has reported', () {
      const v = VehicleData(torque: 29, peaks: ScooterPeaks(torque: 90));
      expect(motorViewFor(v, useF: false).torqueFraction, closeTo(29 / 90, 0.001));
    });
  });

  group('today', () {
    test('this ride and today are separate figures; no efficiency without one', () {
      const v = VehicleData(rideDistanceKm: 4.24, dailyDistance: 31.5, regenRangeKm: 2.3);
      final t = todayViewFor(v, usedKwh: 0, useMiles: false);
      expect(t.rideDistance, '4.2');
      expect(t.distance, '31.5');
      expect(t.regen, '2.3');
      expect(t.efficiency, isNull);
      expect(todayViewFor(v.copyWith(rideEfficiency: 38), usedKwh: 0, useMiles: false).efficiency, '38');
    });

    test('the rider\'s own mode only once the scooter has said it exists', () {
      const v = VehicleData(ecoDistance: 3, normalDistance: 6);
      final t = todayViewFor(v, usedKwh: 1.2, useMiles: false);
      expect([for (final m in t.modes) m.mode], [DriveMode.eco, DriveMode.normal, DriveMode.sport, DriveMode.hyper]);
      expect(t.modes[1].fraction, 1.0);
      expect(t.used, '1.20');
    });
  });

  group('the readouts PR #16 asked for', () {
    test('the speed as a number, beside the letter: reverse keeps it, stale has none', () {
      const moving = VehicleData(speed: 37, vehicleState: VehicleState.ready, hhmisConnected: true);
      expect(heroViewFor(moving, useMiles: false).speed, 37);
      final back = heroViewFor(moving.copyWith(reverse: true, speed: 4), useMiles: false);
      expect((back.text, back.speed), ('4', 4));
      final parked = heroViewFor(const VehicleData(vehicleState: VehicleState.parked, hhmisConnected: true), useMiles: false);
      expect((parked.text, parked.speed), ('P', 0));
      expect(heroViewFor(moving.copyWith(hhmisStale: true), useMiles: false).speed, isNull);
      expect(heroViewFor(const VehicleData(speed: 100, hhmisConnected: true), useMiles: true).speed, 62);
      expect(heroReading(heroViewFor(moving, useMiles: false), 'speed').text, '37');
      expect(heroReading(heroViewFor(moving.copyWith(hhmisStale: true), useMiles: false), 'speed').dim, isTrue);
    });

    // Stock writes the speed in drive, reverse and smart park alike; a rider
    // backing up saw an R where the speed was (2026-12-16).
    test('the speed stays in reverse and in smart park both ways; going back says REVERSE', () {
      const creep = VehicleData(speed: 3, vehicleState: VehicleState.riding, hhmisConnected: true, parkAssist: true);
      final forward = heroViewFor(creep, useMiles: false);
      expect((forward.kind, forward.text, forward.wordText, forward.backward), (HeroKind.speed, '3', parkAssistWord, false));
      final back = heroViewFor(creep.copyWith(reverse: true), useMiles: false);
      expect((back.kind, back.text, back.wordText, back.backward), (HeroKind.speed, '3', 'REVERSE', true));
      expect(heroReading(back, 'text').level, Level.warning);
      expect(heroReading(back, 'gear').text, '');
      final stopped = heroViewFor(
        creep.copyWith(reverse: true, speed: 0, vehicleState: VehicleState.ready, hillHoldActive: true),
        useMiles: false,
      );
      expect((stopped.text, stopped.wordText), ('0', 'REVERSE'));
      final reverse = heroViewFor(creep.copyWith(parkAssist: false, reverse: true), useMiles: false);
      expect((reverse.kind, reverse.text, reverse.backward), (HeroKind.speed, '3', true));
    });

    test('media: a phone connected, and whether the app gives a position', () {
      final none = mediaViewFor(const VehicleData());
      expect((none.connected, none.hasProgress), (false, false));
      expect(mediaReading(none, 'connected').text, 'NO PHONE');
      expect(mediaReading(none, 'connected').dim, isTrue);
      final phone = mediaViewFor(const VehicleData(btConnected: true, songTitle: 'A', mediaPosition: 30, mediaDuration: 120));
      expect((phone.connected, phone.hasProgress, phone.progress), (true, true, 0.25));
      expect(mediaReading(phone, 'connected').text, 'PHONE');
      final noPosition = mediaViewFor(const VehicleData(btConnected: true, songTitle: 'A'));
      expect(noPosition.hasProgress, isFalse);
      expect(mediaGauge(noPosition, 'progress').$1, 0);
    });

    test('charging: stale while the data stopped arriving', () {
      expect(view(charging).stale, isFalse);
      final stale = view(charging.copyWith(hhmisStale: true));
      expect(stale.stale, isTrue);
      expect(chargingReading(stale, 'stale').text, 'NO DATA');
      expect(chargingReading(stale, 'stale').level, Level.warning);
      expect(chargingReading(stale, 'soc').dim, isTrue);
      expect(chargingReading(view(charging), 'stale').text, '');
    });
  });

  test('charge history: newest first, at most five', () {
    final rows = chargeRowsFor([
      for (var i = 0; i < 7; i++)
        ChargeSessionSummary(
          energyKwh: 1.5,
          startSoc: 20,
          endSoc: 90,
          durationMinutes: 40 + i,
          peakPowerKw: 2,
          avgPowerKw: 2,
          timestamp: DateTime(2026, 11, 8).millisecondsSinceEpoch,
        ),
    ]);
    expect(rows, hasLength(5));
    expect(rows.first, const ChargeRow(date: 'Nov 08', from: 20, to: 90, kwh: '1.50', minutes: 40));
  });
}
