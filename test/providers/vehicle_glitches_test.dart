import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/providers/vehicle_provider.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/services/prefs_service.dart';
import 'package:opendash/state/toast_state.dart';
import '../helpers/stock.dart';

class _Harness {
  _Harness({String software = 'gen1-moveos4-4.6.14'}) {
    container = ProviderContainer(overrides: [
      vehicleProvider.overrideWith(() => AidlVehicleNotifier(
            identity: stockIdentity(software),
            events: events.stream,
            invoke: (method, args) async {
              if (args is Map && args['cmd'] == HhmisCmd.touchStatus) return true;
              if (args is Map && args['cmd'] == HhmisCmd.projectLoaded) return true;
              calls.add('$method $args');
              return connected;
            },
          )),
    ]);
    container.listen(toastProvider, (_, _) {});
    container.listen(vehicleProvider, (_, v) => modes.add(v.driveMode));
  }

  final events = StreamController<dynamic>();
  final calls = <String>[];
  final modes = <DriveMode>[];
  var connected = true;
  late final ProviderContainer container;

  AidlVehicleNotifier get notifier => container.read(vehicleProvider.notifier) as AidlVehicleNotifier;
  VehicleData get state => container.read(vehicleProvider);
  String? get toast => container.read(toastProvider)?.message;

  void dispose() {
    container.dispose();
    events.close();
  }
}

void main() {
  List<Map<String, Object?>> events(String cat, String evt) => AnalyticsLogger.instance.recent(cat, evt);
  Map<Object?, Object?> data(Map<String, Object?> e) => e['data']! as Map<Object?, Object?>;

  void onFakeClock(void Function(FakeAsync async, _Harness h) body, {String software = 'gen1-moveos4-4.6.14'}) {
    fakeAsync((async) {
      AnalyticsLogger.instance.resetForTest();
      PrefsService.resetForTest();
      AnalyticsLogger.instance.monoOverride = () => async.elapsed.inMicroseconds;
      final h = _Harness(software: software);
      body(async, h);
      h.dispose();
    });
  }

  /// Unlocked, parked, stopped, last ridden in [mode].
  void parkedAfter(_Harness h, FakeAsync async, String mode) {
    h.notifier.onEvent({
      '_connected': true,
      'INT_VEHICLE_STATE': 3,
      'INT_VEHICLE_ESCL_STATUS': 1,
      'INT_VEHICLE_SPEED': 0,
      'INT_VEHICLE_MOTOR_RPM': 0,
      'STR_VEHICLE_DRIVE_MODE': mode,
    });
    h.notifier.onEvent({'STR_VEHICLE_DRIVE_MODE': 'PARKED'});
    async.elapse(const Duration(seconds: 5));
    h.modes.clear();
  }

  // The 2026-11-30 and 2026-12-01 CAN logs (Gen 1, 4.6.14): every READY
  // starts in Normal, and each Sport or Hyper after it came 0.2-0.7 s after
  // a press of the handlebar mode button (0x6AD bit 0). Held for 2 s, the
  // Normal showed a Sport the scooter was not in, then jumped.
  group('the mode at READY', () {
    test('the NORMAL the scooter reports at READY is shown at once', () {
      onFakeClock((async, h) {
        parkedAfter(h, async, 'SPORT');
        h.notifier.onEvent({'INT_VEHICLE_STATE': 4, 'STR_VEHICLE_DRIVE_MODE': 'NORMAL'});
        expect(h.state.driveMode, DriveMode.normal);
        async.elapse(const Duration(seconds: 3));
        expect(h.modes, everyElement(DriveMode.normal), reason: 'no Sport held, so no jump to Normal later');
      });
    });

    test('back to PARK before the rider presses the mode button: Normal, and it stays', () {
      onFakeClock((async, h) {
        parkedAfter(h, async, 'SPORT');
        h.notifier.onEvent({'INT_VEHICLE_STATE': 4, 'STR_VEHICLE_DRIVE_MODE': 'NORMAL'});
        async.elapse(const Duration(milliseconds: 800));
        h.notifier.onEvent({'INT_VEHICLE_STATE': 3, 'STR_VEHICLE_DRIVE_MODE': 'PARKED'});
        async.elapse(const Duration(seconds: 3));
        h.notifier.onEvent({'INT_VEHICLE_STATE': 4, 'STR_VEHICLE_DRIVE_MODE': 'NORMAL'});
        async.elapse(const Duration(milliseconds: 500));
        h.notifier.onEvent({'STR_VEHICLE_DRIVE_MODE': 'SPORT'});
        expect(h.modes.toSet().toList(), [DriveMode.normal, DriveMode.sport],
            reason: '2026-12-01 10:16:22: shown Sport, then Normal 2 s later while parked, then Sport');
      });
    });
  });

  group('the side stand alert', () {
    bool standAlert(_Harness h) => h.state.alerts.any((a) => a.kind == AlertKind.sideStand);

    void ready(_Harness h, {int speed = 0, int rpm = 0}) => h.notifier.onEvent({
          '_connected': true,
          'INT_VEHICLE_STATE': 4,
          'INT_VEHICLE_ESCL_STATUS': 1,
          'INT_VEHICLE_SPEED': speed,
          'INT_VEHICLE_MOTOR_RPM': rpm,
        });

    test('a stand reading just before PARK never paints (2026-11-30 12:09:42, 24 ms)', () {
      onFakeClock((async, h) {
        ready(h);
        h.notifier.onEvent({'BOOL_SIDE_STAND_ICON_STATUS': true});
        expect(standAlert(h), isFalse);
        async.elapse(const Duration(milliseconds: 24));
        h.notifier.onEvent({'INT_VEHICLE_STATE': 3});
        async.elapse(const Duration(seconds: 1));
        expect(standAlert(h), isFalse);
        expect(h.state.sideStandAlertHeld, isFalse);
        expect(events('safety', 'stand_alert_skipped'), hasLength(1));
      });
    });

    test('at 1 km/h (14:09:10) the same', () {
      onFakeClock((async, h) {
        ready(h, speed: 1, rpm: 0);
        h.notifier.onEvent({'BOOL_SIDE_STAND_ICON_STATUS': true});
        expect(standAlert(h), isFalse);
        async.elapse(const Duration(milliseconds: 23));
        h.notifier.onEvent({'INT_VEHICLE_STATE': 3});
        expect(standAlert(h), isFalse);
      });
    });

    test('a stand that stays down with no PARK shows after the grace', () {
      onFakeClock((async, h) {
        ready(h);
        h.notifier.onEvent({'BOOL_SIDE_STAND_ICON_STATUS': true});
        async.elapse(AidlVehicleNotifier.standAlertGrace);
        expect(standAlert(h), isTrue);
        expect(events('safety', 'stand_alert_skipped'), isEmpty);
      });
    });

    test('shows at once at real speed', () {
      onFakeClock((async, h) {
        ready(h, speed: 20, rpm: 6);
        h.notifier.onEvent({'BOOL_SIDE_STAND_ICON_STATUS': true});
        expect(standAlert(h), isTrue);
      });
    });

    test('shows at once when the speed is not trusted', () {
      onFakeClock((async, h) {
        ready(h, speed: 0, rpm: 30);
        expect(h.state.speedTrusted, isFalse);
        h.notifier.onEvent({'BOOL_SIDE_STAND_ICON_STATUS': true});
        expect(standAlert(h), isTrue);
      });
    });

    test('moving off during the grace shows it at once', () {
      onFakeClock((async, h) {
        ready(h);
        h.notifier.onEvent({'BOOL_SIDE_STAND_ICON_STATUS': true});
        expect(standAlert(h), isFalse);
        async.elapse(const Duration(milliseconds: 100));
        h.notifier.onEvent({'INT_VEHICLE_SPEED': 8, 'INT_VEHICLE_MOTOR_RPM': 2});
        expect(standAlert(h), isTrue);
      });
    });
  });

  group('brightness before the stock service is bound', () {
    test('is held, then the current value goes once at the bind', () {
      onFakeClock((async, h) {
        h.notifier.setBrightness(68, persist: false);
        h.notifier.setBrightness(70, persist: false);
        async.flushMicrotasks();
        expect(h.calls.where((c) => c.startsWith('setBrightness')), isEmpty,
            reason: 'every start sent one 0.5 s in that failed, 4-13 s before the bind');
        h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 0});
        async.flushMicrotasks();
        expect(h.calls.where((c) => c.startsWith('setBrightness')), ['setBrightness {value: 70, persist: false}']);
        h.notifier.onEvent({'INT_VEHICLE_STATE': 2});
        async.flushMicrotasks();
        expect(h.calls.where((c) => c.startsWith('setBrightness')), hasLength(1), reason: 'once');
        h.notifier.setBrightness(40);
        async.flushMicrotasks();
        expect(h.calls.last, 'setBrightness {value: 40, persist: true}');
      });
    });

    test('a level the rider set to keep is still kept', () {
      onFakeClock((async, h) {
        h.notifier.setBrightness(50);
        h.notifier.setBrightness(52, persist: false);
        h.notifier.onEvent({'_connected': true});
        async.flushMicrotasks();
        expect(h.calls.where((c) => c.startsWith('setBrightness')), ['setBrightness {value: 52, persist: true}']);
      });
    });
  });

  group('charging at plug-in', () {
    void plugIn(_Harness h) {
      h.notifier.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 3, 'INT_VEHICLE_ESCL_STATUS': 1});
      h.notifier.onEvent({'INT_CHARGE_STATUS': 1});
      h.notifier.onEvent({'INT_VEHICLE_STATE': 6});
    }

    test('an 84 ms "not charging" just after plug-in is not shown (2026-11-30 14:57:54.944)', () {
      onFakeClock((async, h) {
        final seen = <ChargingState>[];
        h.container.listen(vehicleProvider.select((v) => v.chargingState), (_, s) => seen.add(s));
        plugIn(h);
        async.elapse(const Duration(milliseconds: 2026));
        h.notifier.onEvent({'INT_HMI_STATUSBAR_STATUS': 3});
        h.notifier.onEvent({'FLOAT_VEHICLE_ACCEL_Y': 0.1});
        expect(h.state.chargingState, ChargingState.charging);
        async.elapse(const Duration(milliseconds: 84));
        h.notifier.onEvent({'INT_HMI_STATUSBAR_STATUS': 0});
        async.elapse(const Duration(seconds: 3));
        expect(seen, isNot(contains(ChargingState.notCharging)));
        expect(h.state.chargingState, ChargingState.charging);
        expect(events('hhmis', 'charge_settle').map(data).single, containsPair('outcome', 'skipped'));
      });
    });

    test('a "not charging" that lasts is shown after the hold', () {
      onFakeClock((async, h) {
        plugIn(h);
        async.elapse(const Duration(seconds: 2));
        h.notifier.onEvent({'INT_HMI_STATUSBAR_STATUS': 3});
        expect(h.state.chargingState, ChargingState.charging);
        async.elapse(AidlVehicleNotifier.chargeSettleHold);
        expect(h.state.chargingState, ChargingState.notCharging);
        expect(h.state.chargeSubstate, ChargeSubstate.notCharging);
      });
    });

    test('after the first seconds it is shown at once', () {
      onFakeClock((async, h) {
        plugIn(h);
        async.elapse(AidlVehicleNotifier.chargeSettleWindow);
        h.notifier.onEvent({'INT_HMI_STATUSBAR_STATUS': 3});
        expect(h.state.chargingState, ChargingState.notCharging);
      });
    });

    test('unplugging during the hold drops it', () {
      onFakeClock((async, h) {
        plugIn(h);
        async.elapse(const Duration(seconds: 1));
        h.notifier.onEvent({'INT_HMI_STATUSBAR_STATUS': 3});
        h.notifier.onEvent({'INT_CHARGE_STATUS': 0, 'INT_VEHICLE_STATE': 3});
        async.elapse(const Duration(seconds: 2));
        expect(h.state.isCharging, isFalse);
        expect(h.state.chargingState, ChargingState.normal);
      });
    });
  });

  group('a boot that does not open', () {
    void parked(_Harness h) => h.notifier.onEvent({
          '_connected': true,
          'INT_VEHICLE_STATE': 3,
          'INT_VEHICLE_ESCL_STATUS': 1,
          'INT_VEHICLE_SPEED': 0,
          'INT_VEHICLE_MOTOR_RPM': 0,
          'INT_VEHICLE_TRUNK_STATUS': 3,
        });

    test('says so after 3 s (2026-11-30 13:45:37), sending nothing more', () {
      onFakeClock((async, h) {
        parked(h);
        h.notifier.openTrunk();
        async.flushMicrotasks();
        expect(h.toast, 'Opening trunk');
        async.elapse(AidlVehicleNotifier.trunkOpenWithin);
        expect(h.toast, "The boot didn't open. Try again");
        expect(h.calls.where((c) => c.contains('VOID_UNLOCK_SEAT')), hasLength(1));
        expect(events('hhmis', 'trunk_not_opened'), hasLength(1));
      });
    });

    test('a boot that opens in 1.5 s says nothing more', () {
      onFakeClock((async, h) {
        parked(h);
        h.notifier.openTrunk();
        async.elapse(const Duration(milliseconds: 1500));
        h.notifier.onEvent({'INT_VEHICLE_TRUNK_STATUS': 2});
        async.elapse(const Duration(seconds: 5));
        expect(h.toast, isNot("The boot didn't open. Try again"));
        expect(events('hhmis', 'trunk_not_opened'), isEmpty);
      });
    });
  });
}
