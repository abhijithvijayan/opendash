import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/providers/hhmis_mapping.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/providers/stock_profile.dart';
import 'package:opendash/providers/vehicle_provider.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/state/scooter_capabilities.dart';

import '../helpers/stock.dart';

/// Gen 3's brake-by-wire strength (7.1.30 `ACTION_BBWSTRENGTH_SELECTED` ->
/// `REGEN_BBW_UPDATE` -> HVSM `setBrakeByWireData`, a write to the motor
/// controller): the second thing OpenDash writes there, after the DIY ride
/// mode (owner decision 2026-12-06). It goes out only where the stock
/// dashboard sends it: software that has the command and a profile that
/// knows its values, the scooter in PARK, unlocked and provably standing.
class _Scooter {
  _Scooter(this.async, {String software = 'gen3-moveos5-7.1.30', int state = 3}) {
    AnalyticsLogger.instance.monoOverride = () => async.elapsed.inMicroseconds;
    container = ProviderContainer(overrides: [
      vehicleProvider.overrideWith(() => AidlVehicleNotifier(
            identity: stockIdentity(software),
            events: events.stream,
            invoke: (method, args) async {
              if (args is Map && args['cmd'] == 'REGEN_BBW_UPDATE') sent.add(args['value'] as int);
              return true;
            },
          )),
    ]);
    notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': state, 'INT_VEHICLE_ESCL_STATUS': 1, 'INT_VEHICLE_SPEED': 0});
    notifier.allowUnchecked();
    notifier.onEvent(const {'INT_BBW_REGEN': 2});
    stream(const Duration(seconds: 8));
  }

  final FakeAsync async;
  final events = StreamController<dynamic>();
  final sent = <int>[];
  late final ProviderContainer container;

  AidlVehicleNotifier get notifier => container.read(vehicleProvider.notifier) as AidlVehicleNotifier;
  VehicleData get state => container.read(vehicleProvider);

  void stream(Duration d, {int speed = 0}) {
    for (var t = Duration.zero; t < d; t += const Duration(milliseconds: 500)) {
      notifier.onEvent({'INT_VEHICLE_SPEED': speed});
      async.elapse(const Duration(milliseconds: 500));
    }
  }

  Future<bool?> pick(int strength) {
    final f = notifier.setBrakeByWire(strength);
    async.flushMicrotasks();
    return f;
  }

  T result<T>(Future<T> f) {
    late T out;
    f.then((v) => out = v);
    async.flushMicrotasks();
    return out;
  }
}

void main() {
  setUp(AnalyticsLogger.instance.resetForTest);
  tearDown(() => AnalyticsLogger.instance.monoOverride = null);

  test('the scooter reports its strength and what each step gains', () {
    var v = applyHhmisUpdate(const VehicleData(), {'INT_BBW_REGEN': 1, 'INT_BBW_LOW_REGEN': 6, 'INT_BBW_MEDIUM_REGEN': 11, 'INT_BBW_HIGH_REGEN': 17});
    expect(v.bbwStrength, 1);
    expect(v.bbwGains, (low: 6, medium: 11, high: 17));
    expect(const VehicleData().bbwGains, (low: 5, medium: 10, high: 15), reason: "stock's defaults");
    v = applyHhmisUpdate(v, {'INT_BBW_REGEN': 9});
    expect(v.bbwStrength, 1, reason: 'BBWRange has four values');
  });

  test('only 7.1.30 has it: by the command, and the profile that knows its values', () {
    expect(const Service7Profile().brakeByWireLevels, 4);
    expect(const MoveOs5Profile().brakeByWireLevels, 0);
    expect(const StockProfile().brakeByWireLevels, 0);
    expect(const Service7Profile().brakeByWireCommand, 'REGEN_BBW_UPDATE');
    expect(const MoveOs5Profile().brakeByWireCommand, isNull);
    for (final (name, has) in [('gen3-moveos5-7.1.30', true), ('gen1-moveos5-5.0.2', false), ('gen2-moveos5-5.0.4', false), ('gen1-moveos4-4.6.14', false)]) {
      expect(ScooterCapabilities(software: stockIdentity(name)).brakeByWire, has, reason: name);
    }
    expect(const ScooterCapabilities().brakeByWire, isFalse, reason: 'not while the software is unknown');
  });

  test('a pick goes out by name and takes the scooter\'s answer', () => fakeAsync((async) {
    final s = _Scooter(async);
    final f = s.pick(0);
    expect(s.sent, [0]);
    s.notifier.onEvent({'BOOL_BBW_RESPONSE': true});
    expect(s.result(f), isTrue);
    expect(s.state.bbwStrength, 0, reason: 'HHMIS keeps it without echoing INT_BBW_REGEN');
    expect(AnalyticsLogger.instance.recent('brake_by_wire', 'set').single['data'], {'strength': 0, 'answer': true});
  }));

  test('a refusal keeps the strength the scooter had; silence is no answer', () => fakeAsync((async) {
    final s = _Scooter(async);
    final refused = s.pick(3);
    s.notifier.onEvent({'BOOL_BBW_RESPONSE': false});
    expect(s.result(refused), isFalse);
    expect(s.state.bbwStrength, 2);
    final silent = s.pick(1);
    s.async.elapse(AidlVehicleNotifier.brakeByWireAnswerWithin);
    expect(s.result(silent), isNull);
    expect(s.state.bbwStrength, 2);
  }));

  test('nothing goes out off PARK, moving, locked, on other software or outside the four values', () => fakeAsync((async) {
    final ready = _Scooter(async, state: 4);
    expect(ready.result(ready.pick(0)), isFalse, reason: 'stock offers it in PARK only');
    final moving = _Scooter(async);
    moving.stream(const Duration(seconds: 2), speed: 12);
    expect(moving.result(moving.pick(0)), isFalse);
    final gen1 = _Scooter(async, software: 'gen1-moveos5-5.0.2');
    expect(gen1.result(gen1.pick(0)), isFalse);
    final odd = _Scooter(async);
    expect(odd.result(odd.pick(4)), isFalse);
    expect(odd.result(odd.pick(-1)), isFalse);
    final locked = _Scooter(async, state: 0);
    expect(locked.result(locked.pick(0)), isFalse);
    for (final s in [ready, moving, gen1, odd, locked]) {
      expect(s.sent, isEmpty);
    }
  }));
}
