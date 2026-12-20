import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/models/scooter_model.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/providers/vehicle_provider.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/services/drive_lte.dart';
import 'package:opendash/services/prefs_service.dart';
import 'package:opendash/state/drive_lte_state.dart';
import 'package:opendash/state/riding_lockout.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/drive_lte_test.dart' show prefs;
import '../support/accepted_terms.dart';

const gen1 = '/data/ola/config/som_service_config.json', gen1Vendor = '/vendor/etc/config/som_service_config.json';
const gen3 = '/data/vendor/ola/config/som_service_config.json', gen3Vendor = '/vendor/etc/ola/config/som_service_config.json';

String config(String flag, {bool cfun = false}) =>
    '{"config-name": "ola-service", "connectivity_service": {"Drive_Mode_LTE_Disable": "$flag", "Activate_CFUN0_From_Cloud": $cfun, '
    '"JioBands_dBGain": "no_action", "Band3_Action": "no_action"}}';

/// The head unit as the connectivity service runs it: the broadcast saves
/// the flag of the file it reads (`OTAConfigDataBroadcast.onReceive`).
class FakeService {
  final files = <String, String>{};
  final sent = <String>[];
  String dataPath = gen1, vendorPath = gen1Vendor;
  bool deaf = false;

  String? run(String cmd) {
    sent.add(cmd);
    if (cmd.startsWith('cat ')) return files[cmd.substring(4)];
    if (cmd == DriveLte.clearCommand) {
      final c = DriveLte.connectivity(files[dataPath], files[vendorPath]);
      final flag = c?['Drive_Mode_LTE_Disable'];
      if (!deaf && flag is String) files[DriveLte.prefsPath] = prefs(flag);
      return 'Broadcast completed: result=0';
    }
    return null;
  }

  bool get broadcast => sent.contains(DriveLte.clearCommand);
}

void main() {
  late FakeService hu;
  setUp(() async {
    AnalyticsLogger.instance.resetForTest();
    SharedPreferences.setMockInitialValues({...acceptedTerms});
    await PrefsService.init();
    hu = FakeService();
    DriveLteNotifier.watching = true;
    DriveLteNotifier.runner = (cmds, {required name, stopOnFail = true}) async => [for (final c in cmds) hu.run(c)];
  });
  tearDown(() {
    DriveLteNotifier.runner = DriveLteNotifier.recoveryRunner;
    DriveLteNotifier.watching = false;
    PrefsService.resetForTest();
  });

  void run(void Function(FakeAsync async, ProviderContainer c) body, {String service = '4.6.14', VehicleState vs = VehicleState.parked}) {
    fakeAsync((async) {
      final c = ProviderContainer();
      c.listen(driveLteProvider, (_, _) {});
      c.read(vehicleProvider.notifier)
        ..setConnected(true)
        ..setVehicleState(vs);
      c.read(vehicleProvider.notifier).software.value = StockIdentity(version: service, source: 'read');
      async.flushMicrotasks();
      async.elapse(DriveLteNotifier.settle);
      body(async, c);
      c.dispose();
    });
  }

  /// A real scooter's stream, so the riding lockout is the head unit's.
  void scooter(void Function(FakeAsync async, ProviderContainer c, void Function(Map<String, Object?>) send) body) {
    RidingLockout.settle = RidingLockout.settleOnScooter;
    addTearDown(() => RidingLockout.settle = Duration.zero);
    fakeAsync((async) {
      final events = StreamController<dynamic>(sync: true);
      final c = ProviderContainer(overrides: [
        vehicleProvider.overrideWith(() => AidlVehicleNotifier(events: events.stream, invoke: (_, _) async => null)),
      ]);
      c.listen(driveLteProvider, (_, _) {});
      events.add({'_contract': {'version': '4.6.14', 'source': 'read', 'checked': true}});
      async.flushMicrotasks();
      body(async, c, events.add);
      c.dispose();
    });
  }

  void ride(FakeAsync async, void Function(Map<String, Object?>) send, Duration d) {
    send({'_connected': true, 'INT_VEHICLE_STATE': 4, 'INT_VEHICLE_SPEED': 30});
    for (var i = 0; i < d.inSeconds; i++) {
      async.elapse(const Duration(seconds: 1));
      send({'INT_VEHICLE_SPEED': 30 + i % 2});
    }
  }

  void stop(FakeAsync async, void Function(Map<String, Object?>) send) {
    send({'INT_VEHICLE_SPEED': 0, 'INT_VEHICLE_STATE': 0});
    async.elapse(const Duration(seconds: 5));
  }

  Map<String, Object?> last() => AnalyticsLogger.instance.recent('connectivity', 'drive_lte').last['data'] as Map<String, Object?>;

  test('latched after a dip: cleared at start by the service re-reading its file, which is never written', () {
    hu.files[DriveLte.prefsPath] = prefs('TRUE');
    hu.files[gen1] = config('FALSE');
    run((async, c) {
      expect(hu.broadcast, isTrue);
      expect(DriveLte.flagOf(hu.files[DriveLte.prefsPath]), DriveLteFlag.armed);
      expect(c.read(driveLteProvider).status, DriveLteStatus.clear);
      expect(last(), containsPair('result', 'cleared'));
      expect(PrefsService.getString(PrefsKeys.driveLteWeek, ''), 'fixed', reason: 'for the weekly count');
      expect(hu.files[gen1], config('FALSE'));
      expect(hu.sent.where((s) => !s.startsWith('cat ') && s != DriveLte.clearCommand), isEmpty);
    });
  });

  test("the file says FEATURE_OFF (the firmware block's edit) and the service is not latched: told once, and it keeps it", () {
    hu.files[DriveLte.prefsPath] = prefs('FALSE');
    hu.files[gen1] = config('FEATURE_OFF');
    run((async, c) {
      expect(hu.broadcast, isTrue);
      expect(DriveLte.flagOf(hu.files[DriveLte.prefsPath]), DriveLteFlag.featureOff);
      expect(c.read(driveLteProvider).status, DriveLteStatus.clear);
      expect(last(), containsPair('result', 'settled'));
      hu.sent.clear();
      c.read(driveLteProvider.notifier).check(from: 'test');
      async.flushMicrotasks();
      expect(hu.broadcast, isFalse, reason: 'FEATURE_OFF is kept: nothing more to send');
    });
  });

  test("turned off, and the file back at Ola's FALSE: the service is told once, and is as stock again", () async {
    await PrefsService.setBool(PrefsKeys.driveLteLeave, true);
    hu.files[DriveLte.prefsPath] = prefs('FEATURE_OFF');
    hu.files[gen1] = config('FALSE');
    run((async, c) {
      expect(hu.sent.where((s) => s == DriveLte.clearCommand), hasLength(1));
      expect(DriveLte.flagOf(hu.files[DriveLte.prefsPath]), DriveLteFlag.armed);
      expect(c.read(driveLteProvider).on, isFalse);
    });
  });

  test('a service that does not take it is not told again and again', () {
    hu.files[DriveLte.prefsPath] = prefs('FALSE');
    hu.files[gen1] = config('FEATURE_OFF');
    hu.deaf = true;
    run((async, c) {
      expect(hu.sent.where((s) => s == DriveLte.clearCommand), hasLength(1));
      expect(c.read(driveLteProvider).status, DriveLteStatus.clear);
      c.read(driveLteProvider.notifier).check(from: 'test');
      async.flushMicrotasks();
      async.elapse(DriveLteNotifier.settle);
      expect(hu.sent.where((s) => s == DriveLte.clearCommand), hasLength(1));
    });
  });

  test('Gen 3: the /data/vendor copy, else the factory one under /vendor/etc/ola', () {
    hu
      ..dataPath = gen3
      ..vendorPath = gen3Vendor;
    hu.files[DriveLte.prefsPath] = prefs('TRUE');
    hu.files[gen3Vendor] = config('FALSE');
    run(service: '7.1.30', (async, c) {
      expect(hu.sent, contains('cat $gen3'));
      expect(c.read(driveLteProvider).status, DriveLteStatus.clear);
      expect(DriveLte.flagOf(hu.files[DriveLte.prefsPath]), DriveLteFlag.armed);
    });
  });

  test('not latched: only read', () {
    hu.files[DriveLte.prefsPath] = prefs('FALSE');
    hu.files[gen1] = config('FALSE');
    run((async, c) {
      expect(hu.broadcast, isFalse);
      expect(c.read(driveLteProvider).status, DriveLteStatus.clear);
      expect(last(), containsPair('flag', 'armed'));
    });
  });

  test('the file would turn the modem off for ten minutes: left alone, and said why', () {
    hu.files[DriveLte.prefsPath] = prefs('TRUE');
    hu.files[gen1] = config('FALSE', cfun: true);
    run((async, c) {
      expect(hu.broadcast, isFalse);
      expect(c.read(driveLteProvider).status, DriveLteStatus.unsafe);
      expect(last(), containsPair('why', 'cfun_cloud'));
    });
  });

  test('the file itself says latched: the broadcast would save it again, so not sent', () {
    hu.files[DriveLte.prefsPath] = prefs('TRUE');
    hu.files[gen1] = config('TRUE');
    run((async, c) {
      expect(hu.broadcast, isFalse);
      expect(c.read(driveLteProvider).status, DriveLteStatus.unsafe);
    });
  });

  test('found on the move: nothing sent until the scooter stops, then at once', () {
    hu.files[DriveLte.prefsPath] = prefs('TRUE');
    hu.files[gen1] = config('FALSE');
    scooter((async, c, send) {
      ride(async, send, const Duration(seconds: 60));
      expect(hu.broadcast, isFalse);
      expect(c.read(driveLteProvider).status, DriveLteStatus.waiting);
      stop(async, send);
      expect(hu.broadcast, isTrue);
      expect(c.read(driveLteProvider).status, DriveLteStatus.clear);
    });
  });

  test('a dip on a ride after the start check: cleared at the stop that follows', () {
    hu.files[DriveLte.prefsPath] = prefs('FALSE');
    hu.files[gen1] = config('FALSE');
    scooter((async, c, send) {
      send({'_connected': true, 'INT_VEHICLE_STATE': 0, 'INT_VEHICLE_SPEED': 0});
      async.elapse(const Duration(seconds: 5));
      expect(c.read(driveLteProvider).status, DriveLteStatus.clear);
      ride(async, send, const Duration(minutes: 3));
      hu.files[DriveLte.prefsPath] = prefs('TRUE');
      stop(async, send);
      expect(hu.broadcast, isTrue);
      expect(DriveLte.flagOf(hu.files[DriveLte.prefsPath]), DriveLteFlag.armed);
    });
  });

  test('short hops: the head unit is not read again at every stop', () {
    hu.files[DriveLte.prefsPath] = prefs('FALSE');
    hu.files[gen1] = config('FALSE');
    scooter((async, c, send) {
      send({'_connected': true, 'INT_VEHICLE_STATE': 0, 'INT_VEHICLE_SPEED': 0});
      async.elapse(const Duration(seconds: 5));
      final reads = hu.sent.length;
      ride(async, send, const Duration(seconds: 20));
      stop(async, send);
      expect(hu.sent, hasLength(reads));
    });
  });

  test('the rider turned it off: latched is left as Ola set it', () {
    SharedPreferences.setMockInitialValues({...acceptedTerms, PrefsKeys.driveLteLeave: true});
    hu.files[DriveLte.prefsPath] = prefs('TRUE');
    hu.files[gen1] = config('FALSE');
    fakeAsync((async) {
      PrefsService.init();
      async.flushMicrotasks();
    });
    run((async, c) {
      expect(c.read(driveLteProvider).on, isFalse);
      expect(hu.broadcast, isFalse);
      expect(c.read(driveLteProvider).status, DriveLteStatus.left);
      c.read(driveLteProvider.notifier).setOn(true, from: 'test');
      async.elapse(const Duration(seconds: 5));
      expect(hu.broadcast, isTrue);
      expect(c.read(driveLteProvider).status, DriveLteStatus.clear);
      expect(PrefsService.getBool(PrefsKeys.driveLteLeave, false), isFalse);
    });
  });

  test('the service did not take it: failed, tried again at the next stop', () {
    hu
      ..deaf = true
      ..files[DriveLte.prefsPath] = prefs('TRUE')
      ..files[gen1] = config('FALSE');
    scooter((async, c, send) {
      send({'_connected': true, 'INT_VEHICLE_STATE': 0, 'INT_VEHICLE_SPEED': 0});
      async.elapse(const Duration(seconds: 5));
      expect(c.read(driveLteProvider).status, DriveLteStatus.failed);
      hu.deaf = false;
      ride(async, send, const Duration(seconds: 20));
      stop(async, send);
      expect(c.read(driveLteProvider).status, DriveLteStatus.clear);
    });
  });

  test("settings that cannot be read: unavailable, nothing sent", () {
    hu.files[gen1] = config('FALSE');
    run((async, c) {
      expect(hu.broadcast, isFalse);
      expect(c.read(driveLteProvider).status, DriveLteStatus.unavailable);
    });
  });
}
