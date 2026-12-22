import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/providers/vehicle_provider.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/services/prefs_service.dart';

import '../helpers/stock.dart';

class _Harness {
  _Harness({String build = 'gen1-moveos4-4.6.14', this.answer = 'always_allow'}) {
    container = ProviderContainer(overrides: [
      vehicleProvider.overrideWith(() => AidlVehicleNotifier(
            identity: stockIdentity(build),
            events: events.stream,
            invoke: (method, args) async {
              if (method == 'hyperChargePaymentStatus') {
                asked++;
                return pending == null ? answer : await pending!.future;
              }
              if (method == 'sendHyperChargerDueStatus') dues.add(args! as int);
              if (method == 'sendHyperChargeLimitTrigger') limitAlerts.add(args! as int);
              if (args is Map && args['cmd'] == HhmisCmd.stopCharge) stops++;
              return true;
            },
          )),
    ]);
  }

  final events = StreamController<dynamic>();
  String? answer;
  Completer<String?>? pending;
  var asked = 0;
  var stops = 0;
  final dues = <int>[];
  final limitAlerts = <int>[];
  late final ProviderContainer container;

  AidlVehicleNotifier get notifier => container.read(vehicleProvider.notifier) as AidlVehicleNotifier;

  void send(Map<String, Object?> batch, FakeAsync async) {
    notifier.onEvent({'_connected': true, ...batch});
    async.flushMicrotasks();
  }

  void status(int s, FakeAsync async) => send({'INT_BOOST_HYPER_CHARGE_STATUS': s}, async);

  void dispose() {
    container.dispose();
    events.close();
  }
}

List<Map<String, Object?>> _events(String evt) => AnalyticsLogger.instance.recent('hpms', evt);

void _run(void Function(FakeAsync async) body) => fakeAsync(body);

void main() {
  setUp(() {
    AnalyticsLogger.instance.resetForTest();
    PrefsService.resetForTest();
  });

  test('a hyper or boost charger asks the profile service, and an allowed session is told paid', () {
    _run((async) {
      for (final allowed in ['always_allow', 'always_allow_PrivateBC', 'true2_showFTUX', 'true2_hideFTUX', 'offline_true']) {
        final h = _Harness(answer: allowed);
        h.status(2, async);
        expect(h.asked, 1, reason: allowed);
        expect(h.dues, [2], reason: allowed);
        h.dispose();
      }
    });
  });

  test('a blocked answer on an unlocked scooter: DUES_PENDING, then nothing 1.1 s later, as stock', () {
    _run((async) {
      for (final blocked in ['offline_false', 'false', 'something private']) {
        final h = _Harness(answer: blocked);
        h.send({'_unlocked': true}, async);
        h.status(1, async);
        expect(h.dues, [1], reason: blocked);
        async.elapse(AidlVehicleNotifier.duesPendingFor);
        expect(h.dues, [1, 0], reason: blocked);
        h.dispose();
      }
      expect(_events('payment_answer').map((e) => (e['data']! as Map)['answer']).toList(), ['offline_false', 'other', 'other']);
    });
  });

  test('no answer at all says nothing', () {
    _run((async) {
      final h = _Harness(answer: null);
      h.send({'_unlocked': true}, async);
      h.status(2, async);
      async.elapse(const Duration(seconds: 2));
      expect(h.dues, isEmpty);
      h.dispose();
    });
  });

  test('a blocked answer on a locked scooter waits for the unlock, if still charging', () {
    _run((async) {
      final h = _Harness(answer: 'offline_false');
      h.send({'INT_VEHICLE_STATE': 0}, async);
      h.status(2, async);
      expect(h.dues, isEmpty);
      h.send({'_unlocked': true}, async);
      expect(h.dues, [1]);
      async.elapse(AidlVehicleNotifier.duesPendingFor);
      expect(h.dues, [1, 0]);
      h.send({'_unlocked': true}, async);
      expect(h.dues, [1, 0], reason: 'once');
      h.dispose();
    });
  });

  test('4.6.14 clears the status on the fourth report of no paid charger, at boot and after a session', () {
    _run((async) {
      final h = _Harness();
      for (var i = 0; i < 3; i++) {
        h.status(0, async);
      }
      expect(h.dues, isEmpty);
      h.status(0, async);
      expect(h.dues, [0], reason: 'boot');
      h.status(0, async);
      h.status(2, async);
      h.status(2, async);
      expect(h.asked, 1);
      for (var i = 0; i < 3; i++) {
        h.status(0, async);
      }
      expect(h.dues, [0, 2]);
      h.status(0, async);
      expect(h.dues, [0, 2, 0]);
      h.dispose();
    });
  });

  test('MoveOS 5 clears it on every such report until it settles, and asks at its ordinary charger (3)', () {
    _run((async) {
      final h = _Harness(build: 'gen1-moveos5-5.0.2');
      for (var i = 0; i < 5; i++) {
        h.status(0, async);
      }
      expect(h.dues, [0, 0, 0, 0]);
      h.status(3, async);
      expect(h.asked, 1);
      expect(h.dues, [0, 0, 0, 0, 2]);
      h.dispose();
    });
  });

  test('an answer that comes after the session was cleared is not sent', () {
    _run((async) {
      final h = _Harness(build: 'gen1-moveos5-5.0.2')..pending = Completer<String?>();
      h.status(2, async);
      h.status(0, async);
      h.pending!.complete('always_allow');
      async.flushMicrotasks();
      expect(h.dues, [0]);
      h.dispose();
    });
  });

  test('4.6.14 at the charge limit: Ola is told, the charge stops, DUES_PENDING then nothing', () {
    _run((async) {
      final h = _Harness();
      h.send({'_unlocked': true, 'INT_VEHICLE_STATE': 6, 'INT_BATTERY_SOC': 78}, async);
      h.notifier.setChargeLimit(80);
      h.status(2, async);
      async.elapse(const Duration(seconds: 1));
      h.send({'INT_BATTERY_SOC': 80}, async);
      expect(h.limitAlerts, [80]);
      expect(h.stops, 1);
      expect(h.dues, [2, 1]);
      async.elapse(AidlVehicleNotifier.duesPendingFor);
      expect(h.dues, [2, 1, 0]);
      h.dispose();
    });
  });

  test('on the rider\'s own charger the limit is told to Ola and nothing stops', () {
    _run((async) {
      final h = _Harness(answer: 'always_allow_PrivateBC');
      h.send({'_unlocked': true, 'INT_VEHICLE_STATE': 6, 'INT_BATTERY_SOC': 78}, async);
      h.notifier.setChargeLimit(80);
      h.status(2, async);
      async.elapse(const Duration(seconds: 1));
      h.send({'INT_BATTERY_SOC': 80}, async);
      expect(h.limitAlerts, [80]);
      expect(h.stops, 0);
      expect(h.dues, [2]);
      h.dispose();
    });
  });

  test('MoveOS 5 acts only at a full pack with the limit at 100, once, as its dashboard does', () {
    _run((async) {
      final h = _Harness(build: 'gen1-moveos5-5.0.2');
      h.send({'_unlocked': true, 'INT_VEHICLE_STATE': 6, 'INT_BATTERY_SOC': 78}, async);
      h.notifier.setChargeLimit(80);
      h.status(2, async);
      async.elapse(const Duration(seconds: 1));
      h.send({'INT_BATTERY_SOC': 80}, async);
      expect(h.limitAlerts, isEmpty);
      expect(h.stops, 0);
      h.notifier.setChargeLimit(100);
      h.send({'INT_BATTERY_SOC': 100}, async);
      expect(h.limitAlerts, [100]);
      expect(h.stops, 1);
      expect(h.dues, [2, 1]);
      h.send({'INT_BATTERY_SOC': 99}, async);
      h.send({'INT_BATTERY_SOC': 100}, async);
      expect(h.stops, 1);
      h.dispose();
    });
  });
}
