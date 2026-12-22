import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/providers/vehicle_provider.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/services/bt_bridge.dart';
import 'package:opendash/state/emergency_sos.dart';
import 'package:opendash/state/prompt_surface.dart';
import 'package:opendash/state/safety_screen.dart';
import 'package:opendash/state/screen_state.dart';
import 'package:opendash/state/toast_state.dart';
import '../helpers/stock.dart';

class _Hpms extends BtBridge {
  _Hpms({required this.sosOn});
  bool sosOn;
  bool answer = true;
  final calls = <String>[];

  @override
  Future<Object?> invoke(String method, [Object? args]) async {
    if (method != 'hpmsSos') return null;
    final m = args! as Map;
    calls.add(m['method'] == 'sendMarkAsSafeToContacts' ? '${m['method']} ${m['notify']}' : '${m['method']}');
    return m['method'] == 'getEmergencySOSSetting' ? sosOn : answer;
  }
}

class _Rig {
  _Rig({bool sosOn = true, String software = 'gen1-moveos5-5.0.2'}) : hpms = _Hpms(sosOn: sosOn) {
    container = ProviderContainer(overrides: [
      btBridgeProvider.overrideWithValue(hpms),
      vehicleProvider.overrideWith(() => AidlVehicleNotifier(
            identity: stockIdentity(software),
            events: events.stream,
            invoke: (method, args) async {
              if (args is Map && method == 'sendVoidCmd' && args['cmd'] != HhmisCmd.projectLoaded) voids.add(args['cmd'] as String);
              return true;
            },
          )),
    ]);
    for (final p in [sessionProvider, toastProvider, safetyScreenProvider, emergencySosProvider]) {
      container.listen(p, (_, _) {});
    }
    vehicle.onEvent({'_connected': true});
  }

  final _Hpms hpms;
  final events = StreamController<dynamic>();
  final voids = <String>[];
  late final ProviderContainer container;

  AidlVehicleNotifier get vehicle => container.read(vehicleProvider.notifier) as AidlVehicleNotifier;
  int? get left => container.read(emergencySosProvider).secondsLeft;
  String? get toast => container.read(toastProvider)?.message;

  void accident(FakeAsync async, [int command = 152]) {
    vehicle.onEvent({'INT_VEHICLE_STATE': 4, 'INT_VEHICLE_COMMAND': command});
    async.elapse(const Duration(milliseconds: 250));
  }

  void dispose() {
    container.dispose();
    events.close();
  }
}

void main() {
  setUp(AnalyticsLogger.instance.resetForTest);

  void rig(void Function(FakeAsync async, _Rig r) body, {bool sosOn = true, String software = 'gen1-moveos5-5.0.2'}) {
    fakeAsync((async) {
      final r = _Rig(sosOn: sosOn, software: software);
      body(async, r);
      r.dispose();
      async.flushTimers();
    });
  }

  test('SOS on: 10 s after an accident, help goes to the scooter and the contacts', () {
    rig((async, r) {
      r.accident(async);
      expect(r.hpms.calls, ['getEmergencySOSSetting']);
      expect(r.left, 10);
      async.elapse(const Duration(seconds: 9));
      expect(r.left, 1);
      expect(r.voids, isEmpty);
      async.elapse(const Duration(seconds: 1));
      async.flushMicrotasks();
      expect(r.left, isNull);
      expect(r.voids, [HhmisCmd.accidentNeedHelp]);
      expect(r.hpms.calls, ['getEmergencySOSSetting', 'sendSOSToContacts']);
      expect(r.toast, EmergencySosNotifier.sosAlerted);
      expect(AnalyticsLogger.instance.recent('safety', 'sos_countdown').last['data'], {'event': 'expired', 'left': 1});
    });
  });

  test("I'm safe during the countdown stops it and tells the contacts", () {
    rig((async, r) {
      r.accident(async);
      async.elapse(const Duration(seconds: 3));
      r.container.read(safetyScreenProvider.notifier).reply(safe: true);
      async.flushMicrotasks();
      expect(r.left, isNull);
      expect(r.voids, [HhmisCmd.accidentIAmSafe]);
      expect(r.hpms.calls, ['getEmergencySOSSetting', 'sendMarkAsSafeToContacts true']);
      expect(r.toast, EmergencySosNotifier.safeAlerted);
      async.elapse(const Duration(seconds: 20));
      expect(r.voids, [HhmisCmd.accidentIAmSafe], reason: 'nothing more once answered');
    });
  });

  test('the countdown waits while OpenDash is not on screen', () {
    rig((async, r) {
      r.accident(async);
      async.elapse(const Duration(seconds: 4));
      r.container.read(promptSurfaceVisibleProvider.notifier).screenShown(false);
      async.elapse(const Duration(seconds: 30));
      expect(r.left, 6);
      expect(r.voids, isEmpty);
      r.container.read(promptSurfaceVisibleProvider.notifier).screenShown(true);
      async.elapse(const Duration(seconds: 6));
      async.flushMicrotasks();
      expect(r.voids, [HhmisCmd.accidentNeedHelp]);
    });
  });

  test('ACCIDENT_EMERGENCY_WINDOW stops the countdown, as stock; Get help still alerts', () {
    rig((async, r) {
      r.accident(async);
      async.elapse(const Duration(seconds: 2));
      r.vehicle.onEvent({'INT_VEHICLE_COMMAND': 186});
      async.flushMicrotasks();
      expect(r.left, isNull);
      async.elapse(const Duration(seconds: 20));
      expect(r.voids, isEmpty);
      r.container.read(safetyScreenProvider.notifier).reply(safe: false);
      async.flushMicrotasks();
      expect(r.hpms.calls.last, 'sendSOSToContacts');
    });
  });

  test("SOS off: no countdown and the contacts are not told", () {
    rig((async, r) {
      r.accident(async);
      expect(r.left, isNull);
      async.elapse(const Duration(seconds: 20));
      expect(r.voids, isEmpty);
      r.container.read(safetyScreenProvider.notifier).reply(safe: false);
      async.flushMicrotasks();
      expect(r.hpms.calls, ['getEmergencySOSSetting']);
    }, sosOn: false);
  });

  test('a failed alert says so', () {
    rig((async, r) {
      r.hpms.answer = false;
      r.accident(async);
      async.elapse(const Duration(seconds: 10));
      async.flushMicrotasks();
      expect(r.toast, EmergencySosNotifier.sosFailed);
    });
  });

  test('MoveOS 4 is unchanged: HPMS is never asked', () {
    rig((async, r) {
      r.vehicle.onEvent({'BOOL_ACCIDENT_SEVERITY_STAT': true});
      async.elapse(const Duration(seconds: 20));
      r.container.read(safetyScreenProvider.notifier).reply(safe: false);
      async.flushMicrotasks();
      expect(r.hpms.calls, isEmpty);
      expect(r.left, isNull);
    }, software: 'gen1-moveos4-4.6.14');
  });
}
