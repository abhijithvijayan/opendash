import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/providers/vehicle_provider.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/services/bt_bridge.dart';
import 'package:opendash/state/parental_fence.dart';
import 'package:opendash/state/toast_state.dart';
import '../helpers/stock.dart';

class _Hpms extends BtBridge {
  bool time = true;
  bool geo = true;
  final calls = <String>[];
  var subscribed = 0;
  final pushes = StreamController<dynamic>.broadcast();

  void push(String kind, bool on, {bool fresh = false}) => pushes.add({
        'fence': {'kind': kind, 'on': on, 'fresh': fresh},
      });

  @override
  Stream<dynamic> events() => pushes.stream;

  @override
  Future<Object?> invoke(String method, [Object? args]) async {
    if (method == 'hpmsSubscribeFences') subscribed++;
    if (method != 'hpmsFence') return null;
    final m = args! as Map;
    calls.add(m['alert'] == null ? '${m['method']}' : '${m['method']} ${m['alert']} ${m['state']}');
    return switch (m['method']) {
      'isInsideTimeFence' => time,
      'isInsideGeoFence' => geo,
      _ => null,
    };
  }
}

void main() {
  setUp(AnalyticsLogger.instance.resetForTest);

  void rig(void Function(FakeAsync async, AidlVehicleNotifier v, _Hpms hpms, ProviderContainer c) body) {
    fakeAsync((async) {
      final hpms = _Hpms();
      final events = StreamController<dynamic>();
      final c = ProviderContainer(overrides: [
        btBridgeProvider.overrideWithValue(hpms),
        vehicleProvider.overrideWith(() => AidlVehicleNotifier(
              identity: stockIdentity('gen1-moveos5-5.0.2'),
              events: events.stream,
              invoke: (_, _) async => true,
            )),
      ]);
      c.listen(parentalFenceProvider, (_, _) {});
      c.listen(toastProvider, (_, _) {});
      final v = c.read(vehicleProvider.notifier) as AidlVehicleNotifier;
      v.onEvent({'_connected': true, 'INT_VEHICLE_STATE': 3, '_unlocked': true});
      async.flushMicrotasks();
      body(async, v, hpms, c);
      c.dispose();
      events.close();
      hpms.pushes.close();
      async.flushTimers();
    });
  }

  test('leaving park outside the time fence tells the rider and the owner', () {
    rig((async, v, hpms, c) {
      hpms.time = false;
      v.onEvent({'INT_VEHICLE_STATE': 4});
      async.flushMicrotasks();
      expect(hpms.calls, ['isInsideTimeFence', 'isInsideGeoFence', 'sendClientAlertToCCM TIME_FENCE_ALERT 4']);
      expect(c.read(toastProvider)?.message, ParentalFenceNotifier.timeBreached);
    });
  });

  test('inside both: nothing is said or sent', () {
    rig((async, v, hpms, c) {
      v.onEvent({'INT_VEHICLE_STATE': 4});
      async.flushMicrotasks();
      expect(hpms.calls, ['isInsideTimeFence', 'isInsideGeoFence']);
      expect(c.read(toastProvider), isNull);
    });
  });

  test('stopping outside the geo fence after moving says so, without a second alert', () {
    rig((async, v, hpms, c) {
      v.onEvent({'INT_VEHICLE_STATE': 4});
      async.flushMicrotasks();
      hpms.calls.clear();
      hpms.geo = false;
      v.onEvent({'INT_VEHICLE_SPEED': 20});
      async.flushMicrotasks();
      v.onEvent({'INT_VEHICLE_SPEED': 0});
      async.flushMicrotasks();
      expect(hpms.calls, ['isInsideTimeFence', 'isInsideGeoFence']);
      expect(c.read(toastProvider)?.message, ParentalFenceNotifier.geoBreached);
    });
  });

  group('stock\'s re-check every 5 s while riding, only with a fence on', () {
    test('subscribes once to HPMS\'s fence pushes', () {
      rig((async, v, hpms, c) {
        expect(hpms.subscribed, 1);
      });
    });

    test('a fence on: leaving it mid-ride tells the owner once, with no popup', () {
      rig((async, v, hpms, c) {
        hpms.push('time', true);
        async.flushMicrotasks();
        v.onEvent({'INT_VEHICLE_STATE': 4});
        async.flushMicrotasks();
        hpms.calls.clear();
        async.elapse(const Duration(seconds: 5));
        expect(hpms.calls, ['isInsideTimeFence'], reason: 'only the fence that is on');
        hpms.time = false;
        async.elapse(const Duration(seconds: 5));
        expect(hpms.calls.last, 'sendClientAlertToCCM TIME_FENCE_ALERT 4');
        expect(c.read(toastProvider), isNull);
        hpms.calls.clear();
        async.elapse(const Duration(seconds: 20));
        expect(hpms.calls, isEmpty, reason: 'stock cancels its timer after the alert');
        expect(AnalyticsLogger.instance.recent('safety', 'fence_state').single['data'], {'kind': 'time', 'on': true});
      });
    });

    test('no fence on: nothing is asked while riding', () {
      rig((async, v, hpms, c) {
        v.onEvent({'INT_VEHICLE_STATE': 4});
        async.flushMicrotasks();
        hpms.calls.clear();
        async.elapse(const Duration(seconds: 30));
        expect(hpms.calls, isEmpty);
      });
    });

    test('a fresh push while riding starts it; parking stops it', () {
      rig((async, v, hpms, c) {
        v.onEvent({'INT_VEHICLE_STATE': 4});
        async.flushMicrotasks();
        hpms.calls.clear();
        hpms.push('geo', true, fresh: true);
        async.flushMicrotasks();
        async.elapse(const Duration(seconds: 5));
        expect(hpms.calls, ['isInsideGeoFence']);
        v.onEvent({'INT_VEHICLE_STATE': 3});
        async.flushMicrotasks();
        hpms.calls.clear();
        async.elapse(const Duration(seconds: 20));
        expect(hpms.calls, isEmpty);
      });
    });

    test('a fence switched off mid-ride stops its re-check', () {
      rig((async, v, hpms, c) {
        hpms.push('time', true);
        async.flushMicrotasks();
        v.onEvent({'INT_VEHICLE_STATE': 4});
        async.flushMicrotasks();
        hpms.push('time', false);
        async.flushMicrotasks();
        hpms.calls.clear();
        async.elapse(const Duration(seconds: 20));
        expect(hpms.calls, isEmpty);
      });
    });
  });
}
