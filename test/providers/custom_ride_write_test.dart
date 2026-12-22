import 'dart:async';
import 'dart:convert';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/providers/stock_profile.dart';
import 'package:opendash/providers/vehicle_provider.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/services/bt_bridge.dart';

import '../helpers/stock.dart';

class _Profile extends BtBridge {
  final writes = <String>[];
  var ok = true;

  @override
  Stream<dynamic> events() => const Stream.empty();

  @override
  Future<Object?> invoke(String method, [Object? args]) async {
    if (method == 'profileType') return 'OWNER';
    writes.add('$method $args');
    return ok;
  }
}

/// A MoveOS 5 scooter, unlocked and standing, with a custom mode set up.
class _Scooter {
  _Scooter(this.async, {required String software, int type = 3, bool sendOk = true}) {
    AnalyticsLogger.instance.monoOverride = () => async.elapsed.inMicroseconds;
    container = ProviderContainer(overrides: [
      btBridgeProvider.overrideWithValue(profile),
      vehicleProvider.overrideWith(() => AidlVehicleNotifier(
            identity: stockIdentity(software),
            events: events.stream,
            invoke: (method, args) async {
              if (args is Map && args['cmd'] == 'CUSTOM_RIDE_DATA') sent.add(jsonDecode(args['value'] as String) as Map<String, dynamic>);
              if (args is Map && args['cmd'] == 'CUSTOM_RIDE_MODE_NAME') names.add(args['value'] as String);
              return sendOk;
            },
          )),
    ]);
    notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 3, 'INT_VEHICLE_ESCL_STATUS': 1, 'INT_VEHICLE_SPEED': 0, 'INT_PROFILE_VEHICLE_TYPE': type});
    // After the model is known: a scooter of another model is asked about again.
    notifier.allowUnchecked();
    notifier.onEvent(const {
      'CUSTOM_RIDE_MODE': 1,
      'DEFAULT_RIDE_MODE': 0,
      'CUSTOM_RIDE_SPEED': 100,
      'CUSTOM_RIDE_POWER_TORQUE': 80,
      'CUSTOM_RIDE_THROTTLE_SENSITIVITY': 2,
      'CUSTOM_RIDE_REGEN_INTENSITY': 3,
    });
    stream(const Duration(seconds: 8));
    sent.clear();
  }

  final FakeAsync async;
  final events = StreamController<dynamic>();
  final profile = _Profile();
  final sent = <Map<String, dynamic>>[];
  final names = <String>[];
  late final ProviderContainer container;

  AidlVehicleNotifier get notifier => container.read(vehicleProvider.notifier) as AidlVehicleNotifier;
  CustomRideMode get mode => container.read(vehicleProvider).customRide;

  /// The scooter streams all the time; a quiet bridge is stale.
  void stream(Duration d) {
    for (var t = Duration.zero; t < d; t += const Duration(milliseconds: 500)) {
      notifier.onEvent({'INT_VEHICLE_SPEED': 0});
      async.elapse(const Duration(milliseconds: 500));
    }
  }

  T wait<T>(Future<T> f) {
    late T out;
    f.then((v) => out = v);
    async.flushMicrotasks();
    return out;
  }
}

void main() {
  setUp(AnalyticsLogger.instance.resetForTest);
  tearDown(() => AnalyticsLogger.instance.monoOverride = null);

  const gen1 = 'gen1-moveos5-5.0.2', gen3 = 'gen3-moveos5-7.1.30';

  group('the limits are the stock dashboard\'s, by software and model', () {
    test('5.0.2: an S1 Pro tops out at 115, and at 60 on the lowest power', () {
      final l = const MoveOs5Profile().customRideLimits(3)!;
      expect(l.maxTopSpeed(100), 115);
      expect(l.maxTopSpeed(30), 60);
      expect(const MoveOs5Profile().customRideLimits(6)!.maxTopSpeed(100), 120);
      expect(const MoveOs5Profile().customRideLimits(1)!.maxTopSpeed(100), 95);
      expect(const MoveOs5Profile().customRideLimits(5)!.maxTopSpeed(100), 90);
    });

    test('7.1.30: the Pro tables end lower, and Gen 3 has its own', () {
      expect(const Service7Profile().customRideLimits(3)!.maxTopSpeed(30), 50);
      expect(const Service7Profile().customRideLimits(24)!.maxTopSpeed(100), 115);
      expect(const Service7Profile().customRideLimits(25)!.maxTopSpeed(100), 125);
      expect(const Service7Profile().customRideLimits(26)!.maxTopSpeed(100), 125);
      expect(const Service7Profile().customRideLimits(1)!.maxTopSpeed(100), 95);
    });

    test('a model the dashboard has no table for gets no editor; MoveOS 4 has no mode at all', () {
      for (final type in [null, 0, 4, 7, 9, 16, 24]) {
        expect(const MoveOs5Profile().customRideLimits(type), isNull, reason: '$type');
      }
      expect(const Service7Profile().customRideLimits(20), isNull);
      expect(const StockProfile().customRideLimits(3), isNull);
      expect(const StockProfile().customRideCommand, isNull);
    });

    test('only a pair the dashboard could send: tens of power, fives of speed, 40 up to the cap', () {
      final l = const MoveOs5Profile().customRideLimits(3)!;
      expect(l.allows(power: 80, topSpeed: 100), isTrue);
      expect(l.allows(power: 80, topSpeed: 105), isFalse, reason: 'over the cap for 80 %');
      expect(l.allows(power: 85, topSpeed: 60), isFalse, reason: 'no such power');
      expect(l.allows(power: 80, topSpeed: 87), isFalse, reason: 'not a five: no motor limit exists for it');
      expect(l.allows(power: 80, topSpeed: 35), isFalse, reason: 'under the stock scale');
      expect(l.allows(power: 30, topSpeed: 40), isTrue);
      expect(l.allows(power: 30, topSpeed: 45), isTrue);
    });
  });

  group('DIY mode on and off', () {
    test('the state goes to the vehicle unsaved, then the switch to the profile', () {
      fakeAsync((async) {
        final s = _Scooter(async, software: gen1);
        expect(s.wait(s.notifier.setCustomRideEnabled(false)), isTrue);
        expect(s.sent.single, {
          'diyRideModeToggle': 'true',
          'topSpeed': '100',
          'powerTorque': '80',
          'throttleSensitivity': '2',
          'regenIntensity': '3',
          'enableCustomRideMode': '0',
          'defaultCustomRideMode': '0',
        });
        expect(s.profile.writes, ['profileUpdateInt {cmd: INT_CUSTOM_RIDE_MODE, value: 0}']);
        expect(s.mode.enabled, isFalse, reason: 'the service echoes it only at the next unlock');
      });
    });

    test('a profile that did not take it is said, since the next unlock brings the old switch back', () {
      fakeAsync((async) {
        final s = _Scooter(async, software: gen1)..profile.ok = false;
        expect(s.wait(s.notifier.setCustomRideEnabled(false)), isFalse);
        expect(s.sent, hasLength(1));
      });
    });

    test('nothing goes while locked, moving, or on software without the mode', () {
      fakeAsync((async) {
        final s = _Scooter(async, software: gen1);
        s.notifier.onEvent({'INT_VEHICLE_SPEED': 12, 'INT_VEHICLE_STATE': 5});
        async.flushMicrotasks();
        expect(s.wait(s.notifier.setCustomRideEnabled(false)), isFalse);
        expect(s.sent, isEmpty);
        expect(s.profile.writes, isEmpty);

        final old = _Scooter(async, software: 'gen1-moveos4-4.6.14');
        expect(old.wait(old.notifier.setCustomRideEnabled(false)), isFalse);
        expect(old.sent, isEmpty);
        expect(old.profile.writes, isEmpty);
      });
    });
  });

  group('start in this mode', () {
    test('7.1.30 sends the choice and keeps it in the profile', () {
      fakeAsync((async) {
        final s = _Scooter(async, software: gen3, type: 25);
        expect(s.wait(s.notifier.setCustomRideDefault(true)), isTrue);
        expect(s.sent.single['defaultCustomRideMode'], '1');
        expect(s.sent.single['diyRideModeToggle'], 'true');
        expect(s.profile.writes, ['profileUpdateInt {cmd: INT_DEFAULT_RIDE_MODE, value: 1}']);
      });
    });

    // The 5.0.2 dashboard writes a literal 0 there, whatever its toggle says.
    test('5.0.2 never sends a 1: not from the switch, not from a profile that holds one', () {
      fakeAsync((async) {
        final s = _Scooter(async, software: gen1);
        expect(s.notifier.customRideSendsDefault, isFalse);
        expect(s.wait(s.notifier.setCustomRideDefault(true)), isFalse);
        expect(s.sent, isEmpty);
        expect(s.profile.writes, isEmpty);
        s.notifier.onEvent({'DEFAULT_RIDE_MODE': 1});
        expect(s.wait(s.notifier.setCustomRideEnabled(true)), isTrue);
        expect(s.sent.single['defaultCustomRideMode'], '0');
      });
    });
  });

  group('saving the values', () {
    test('a save is the answered write, and reports what the scooter said', () {
      fakeAsync((async) {
        final s = _Scooter(async, software: gen1);
        bool? result;
        var done = false;
        s.notifier.saveCustomRide(topSpeedKmh: 90, powerPercent: 70, throttle: 1, regen: 2).then((r) {
          result = r;
          done = true;
        });
        async.flushMicrotasks();
        expect(s.sent.single, {
          'diyRideModeToggle': 'false',
          'topSpeed': '90',
          'powerTorque': '70',
          'throttleSensitivity': '1',
          'regenIntensity': '2',
          'enableCustomRideMode': '1',
          'defaultCustomRideMode': '0',
        });
        expect(done, isFalse, reason: 'waits for the answer');
        expect(s.profile.writes, isEmpty, reason: 'the service keeps the four values itself');
        s.notifier.onEvent({'CUSTOM_RIDE_SPEED': 90, 'CUSTOM_RIDE_POWER_TORQUE': 70, 'BOOL_CUSTOM_RIDE_MODE_RESPONSE': true});
        async.flushMicrotasks();
        expect(result, isTrue);
        expect(s.mode.topSpeedKmh, 90);
      });
    });

    // 2026-11-28, Gen 1 on 5.0.2: the scooter said yes 8.9 s after the save.
    test('an answer that takes nine seconds is still the answer', () {
      fakeAsync((async) {
        final s = _Scooter(async, software: gen1);
        bool? result = false;
        var done = false;
        s.notifier.saveCustomRide(topSpeedKmh: 60, powerPercent: 70, throttle: 2, regen: 1).then((r) {
          result = r;
          done = true;
        });
        s.stream(const Duration(seconds: 9));
        expect(done, isFalse);
        s.notifier.onEvent({'CUSTOM_RIDE_POWER_TORQUE': 70, 'BOOL_CUSTOM_RIDE_MODE_RESPONSE': true});
        async.flushMicrotasks();
        expect(result, isTrue);
      });
    });

    test('a refusal is a refusal, and silence is said to be silence', () {
      fakeAsync((async) {
        final s = _Scooter(async, software: gen1);
        bool? refused = true;
        s.notifier.saveCustomRide(topSpeedKmh: 90, powerPercent: 70, throttle: 1, regen: 2).then((r) => refused = r);
        async.flushMicrotasks();
        s.notifier.onEvent({'BOOL_CUSTOM_RIDE_MODE_RESPONSE': false});
        async.flushMicrotasks();
        expect(refused, isFalse);

        bool? silent = true;
        s.notifier.saveCustomRide(topSpeedKmh: 85, powerPercent: 70, throttle: 1, regen: 2).then((r) => silent = r);
        s.stream(AidlVehicleNotifier.customRideAnswerWithin + const Duration(seconds: 1));
        expect(silent, isNull);
      });
    });

    test('nothing the stock dashboard could not send ever goes out', () {
      fakeAsync((async) {
        final s = _Scooter(async, software: gen1);
        for (final (speed, power, throttle, regen) in [
          (120, 100, 2, 3), // over this model's cap
          (105, 80, 2, 3), // over the cap for 80 %
          (87, 80, 2, 3), // not a five
          (35, 80, 2, 3), // under the stock scale
          (90, 75, 2, 3), // no such power
          (90, 70, 3, 3), // a throttle curve of zeroes
          (90, 70, -1, 3),
          (90, 70, 2, 4),
        ]) {
          expect(
            s.wait(s.notifier.saveCustomRide(topSpeedKmh: speed, powerPercent: power, throttle: throttle, regen: regen)),
            isFalse,
            reason: '$speed km/h, $power %, throttle $throttle, regen $regen',
          );
        }
        expect(s.sent, isEmpty);

        final noTable = _Scooter(async, software: gen1, type: 9);
        expect(noTable.notifier.customRideLimits, isNull);
        expect(noTable.wait(noTable.notifier.saveCustomRide(topSpeedKmh: 60, powerPercent: 50, throttle: 1, regen: 2)), isFalse);
        expect(noTable.sent, isEmpty);
      });
    });
  });

  group('the name, as the stock dashboard takes it', () {
    test('up to 8 characters with a letter in them, never a stock mode\'s name', () {
      for (final ok in ['TOUR', 'MY MODE', 'R2D2', 'commute', 'ABCDEFGH']) {
        expect(CustomRideMode.nameProblem(ok), isNull, reason: ok);
      }
      for (final bad in ['', '   ', '1234', 'ABCDEFGHI', 'Sport', 'ECO', 'normal', 'HYPER', 'coast', 'Eco Max', 'A-B']) {
        expect(CustomRideMode.nameProblem(bad), isNotNull, reason: bad);
      }
    });

    test('a rename goes to the vehicle service and the profile, in capitals', () {
      fakeAsync((async) {
        final s = _Scooter(async, software: gen1);
        expect(s.wait(s.notifier.renameCustomRide(' tour ')), isTrue);
        expect(s.names, ['TOUR']);
        expect(s.profile.writes, contains('profileUpdateString {cmd: STR_CUSTOM_RIDE_MODE_NAME, value: TOUR}'));
        expect(s.mode.label, 'TOUR');
        expect(AnalyticsLogger.instance.recent('custom_ride', 'rename').single['data'], {'length': 4, 'saved': true});
      });
    });

    test('a name stock refuses, or a moving scooter, sends nothing', () {
      fakeAsync((async) {
        final s = _Scooter(async, software: gen3, type: 25);
        expect(s.wait(s.notifier.renameCustomRide('sport')), isFalse);
        s.notifier.onEvent({'INT_VEHICLE_STATE': 4, 'INT_VEHICLE_SPEED': 20});
        expect(s.wait(s.notifier.renameCustomRide('TOUR')), isFalse);
        expect(s.names, isEmpty);
        expect(s.profile.writes.where((w) => w.startsWith('profileUpdateString')), isEmpty);
      });
    });

    test('MoveOS 4 has no such command', () {
      fakeAsync((async) {
        final s = _Scooter(async, software: 'gen1-moveos4-4.6.14');
        expect(s.wait(s.notifier.renameCustomRide('TOUR')), isFalse);
        expect(s.names, isEmpty);
      });
    });
  });
}
