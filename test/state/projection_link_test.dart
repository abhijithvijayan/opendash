import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/models/battery_health.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/state/format_settings.dart';
import 'package:opendash/state/projection_link.dart';
import 'package:opendash/state/projection_nav.dart';
import 'package:opendash/state/toast_state.dart';
import 'package:opendash/widgets/overlays/nav_bar.dart' show TurnKind;

class FakeProjectionBridge implements ProjectionBridge {
  void Function(String, Map<Object?, Object?>)? handler;
  final sent = <Map<String, Object>>[];
  List<Map<Object?, Object?>> linked = const [];

  void emit(String method, Map<Object?, Object?> args) => handler!(method, args);

  @override
  set onEvent(void Function(String method, Map<Object?, Object?> args)? h) => handler = h;

  @override
  void sendVehicle(Map<String, Object> snapshot) => sent.add(snapshot);

  @override
  Future<List<Map<Object?, Object?>>> clients() async => linked;
}

const _unlearned = TrueRange(stockRangeKm: 120, trueRangeKm: 120, confidencePercent: 0, kmPerPercent: 0, ridesUsed: 0);
const _learned = TrueRange(stockRangeKm: 120, trueRangeKm: 95, confidencePercent: 40, kmPerPercent: 1.2, ridesUsed: 6);

const _live = VehicleData(hhmisConnected: true, batterySoc: 80, range: 120);

void main() {
  setUp(() => AnalyticsLogger.instance.resetForTest());

  group('the lock the projection apps are told', () {
    void told(void Function(FakeAsync async, VehicleNotifier v, bool? Function() locked) body) => fakeAsync((async) {
          final c = ProviderContainer(overrides: [projectionBridgeProvider.overrideWithValue(FakeProjectionBridge())]);
          c.listen(projectionLinkProvider, (_, _) {});
          body(async, c.read(vehicleProvider.notifier), () => c.read(projectionLockedProvider));
          c.dispose();
        });

    test('is unknown until the scooter speaks, then only a lock that holds, and an unlock at once', () {
      told((async, v, locked) {
        v.setConnected(false);
        async.elapse(const Duration(seconds: 10));
        expect(locked(), isNull);
        v
          ..setConnected(true)
          ..setLocked(false);
        async.flushMicrotasks();
        expect(locked(), isFalse);
        v.setLocked(true);
        async.elapse(const Duration(seconds: 4));
        expect(locked(), isFalse);
        async.elapse(const Duration(seconds: 1));
        expect(locked(), isTrue);
        v.setLocked(false);
        async.flushMicrotasks();
        expect(locked(), isFalse);
      });
    });

    test('a restart that reads LOCK for its first seconds never says locked', () {
      told((async, v, locked) {
        final heard = <bool?>[];
        v
          ..setConnected(true)
          ..setLocked(true);
        for (var ms = 0; ms < 3200; ms += 100) {
          async.elapse(const Duration(milliseconds: 100));
          heard.add(locked());
        }
        v.setLocked(false);
        async.elapse(const Duration(seconds: 10));
        expect(heard, everyElement(isNull));
        expect(locked(), isFalse);
      });
    });

    test('a scooter that goes quiet right after locking is still locked', () {
      told((async, v, locked) {
        v
          ..setConnected(true)
          ..setLocked(false);
        async.flushMicrotasks();
        v.setLocked(true);
        async.elapse(const Duration(seconds: 1));
        v.setConnected(false);
        async.elapse(const Duration(seconds: 10));
        expect(locked(), isTrue);
      });
    });

    test('the phone is held at once at a lock, kept so while the scooter is quiet, and let in at the unlock', () {
      fakeAsync((async) {
        final c = ProviderContainer(overrides: [projectionBridgeProvider.overrideWithValue(FakeProjectionBridge())]);
        c.listen(projectionSnapshotProvider, (_, _) {});
        Object? held() => c.read(projectionSnapshotProvider)[ProjectionKeys.phoneHeld];
        final v = c.read(vehicleProvider.notifier)..setConnected(true)..setLocked(false);
        async.flushMicrotasks();
        expect(held(), isFalse);
        v.debugSetBtLock(true);
        async.flushMicrotasks();
        expect(held(), isTrue, reason: 'the Bluetooth lock is what lets the phone go');
        expect(c.read(projectionLockedProvider), isFalse, reason: 'a running session waits');
        v.setConnected(false);
        async.flushMicrotasks();
        expect(held(), isTrue);
        v
          ..setConnected(true)
          ..debugSetBtLock(false);
        async.flushMicrotasks();
        expect(held(), isFalse);
        c.dispose();
      });
    });

    test('goes in the snapshot only once known', () {
      expect(projectionSnapshot(_live, range: _unlearned, riding: false, night: false).containsKey(ProjectionKeys.locked), isFalse);
      expect(projectionSnapshot(_live, range: _unlearned, riding: false, night: false, locked: true)[ProjectionKeys.locked], isTrue);
    });
  });

  group('snapshot', () {
    test('range is True Range once learned, else the scooter\'s, absent while neither is known', () {
      expect(projectionSnapshot(_live, range: _unlearned, riding: false, night: false)[ProjectionKeys.rangeKm], 120.0);
      expect(projectionSnapshot(_live, range: _learned, riding: false, night: false)[ProjectionKeys.rangeKm], 95.0);
      final unknown = _live.copyWith(rangeSeen: false);
      expect(projectionSnapshot(unknown, range: _unlearned, riding: false, night: false).containsKey(ProjectionKeys.rangeKm), isFalse);
    });

    test('speed is the dash reading until the over-read is learned, true speed after, absent while untrusted', () {
      final riding = _live.copyWith(speed: 55, vehicleState: VehicleState.riding);
      Object? speed(VehicleData v, double overRead) =>
          projectionSnapshot(v, range: _unlearned, riding: true, night: false, overRead: overRead)[ProjectionKeys.speedKmh];
      expect(speed(riding, 0), 55.0, reason: 'baseline: the speedometer reading the island shows');
      expect(speed(riding, 1.10), 50.0);
      expect(speed(riding.copyWith(hhmisStale: true), 1.10), isNull);
    });

    test('capacity is absent until the scooter\'s own figures give it, never a model number', () {
      Map<String, Object> s(VehicleData v) => projectionSnapshot(v, range: _unlearned, riding: false, night: false);
      expect(s(_live).containsKey(ProjectionKeys.capacityWh), isFalse, reason: 'no Wh/km yet');
      expect(s(_live).containsKey(ProjectionKeys.whPerKm), isFalse);
      // 40 Wh/km x 120 km at 80 % = 6000 Wh.
      final known = _live.copyWith(rideEfficiency: 40);
      expect(s(known)[ProjectionKeys.capacityWh], 6000);
      expect(s(known)[ProjectionKeys.whPerKm], 40.0);
      expect(s(known.copyWith(batterySoc: 15)).containsKey(ProjectionKeys.capacityWh), isFalse, reason: 'too little charge to say');
      expect(s(known.copyWith(vehicleType: 3)).containsKey(ProjectionKeys.capacityWh), isTrue);
      expect(s(_live.copyWith(vehicleType: 3)).containsKey(ProjectionKeys.capacityWh), isFalse, reason: 'a known model is no capacity');
    });

    test('riding is the lockout, night the dark style, nothing about the scooter while it is not heard', () {
      final s = projectionSnapshot(_live, range: _unlearned, riding: true, night: true);
      expect(s[ProjectionKeys.riding], true);
      expect(s[ProjectionKeys.night], true);
      expect(s[ProjectionKeys.make], 'Ola');
      expect(s[ProjectionKeys.batteryPct], 80);
      expect(s[ProjectionKeys.gear], ProjectionKeys.gearPark);
      expect(s.containsKey(ProjectionKeys.model), isFalse, reason: 'model not reported');
      final day = projectionSnapshot(_live, range: _unlearned, riding: false, night: false);
      expect(day[ProjectionKeys.riding], false);
      expect(day[ProjectionKeys.night], false);

      const dark = VehicleData(socSeen: false, rangeSeen: false);
      final cold = projectionSnapshot(dark, range: _unlearned, riding: true, night: false);
      expect(cold.keys.toSet(), {ProjectionKeys.riding, ProjectionKeys.night, ProjectionKeys.make});
    });

    test('gear, model and low battery from the scooter', () {
      Map<String, Object> s(VehicleData v) => projectionSnapshot(v, range: _unlearned, riding: false, night: false);
      expect(s(_live.copyWith(vehicleState: VehicleState.riding))[ProjectionKeys.gear], ProjectionKeys.gearDrive);
      expect(s(_live.copyWith(vehicleState: VehicleState.riding, reverse: true))[ProjectionKeys.gear], ProjectionKeys.gearReverse);
      expect(s(_live.copyWith(vehicleType: 3))[ProjectionKeys.model], 'S1 Pro');
      expect(s(_live.copyWith(vehicleType: 99)).containsKey(ProjectionKeys.model), isFalse);
      expect(s(_live)[ProjectionKeys.lowBattery], false);
      expect(s(_live.copyWith(batterySoc: 8))[ProjectionKeys.lowBattery], true);
    });
  });

  group('gate', () {
    Map<String, Object> snap(double speed, {bool riding = true}) => {ProjectionKeys.speedKmh: speed, ProjectionKeys.riding: riding};

    test('speed alone at most twice a second, anything else at once', () {
      final g = SnapshotGate();
      expect(g.offer(snap(10), Duration.zero), isNotNull);
      expect(g.offer(snap(10), const Duration(milliseconds: 100)), isNull);
      expect(g.retryIn, isNull, reason: 'nothing changed');
      expect(g.offer(snap(11), const Duration(milliseconds: 200)), isNull);
      expect(g.retryIn, const Duration(milliseconds: 300));
      expect(g.offer(snap(12, riding: false), const Duration(milliseconds: 250)), isNotNull, reason: 'not only the speed');
      expect(g.offer(snap(13, riding: false), const Duration(milliseconds: 750)), isNotNull);
      g.reset();
      expect(g.offer(snap(13, riding: false), const Duration(milliseconds: 760)), isNotNull, reason: 'a new app gets it');
    });
  });

  group('link', () {
    late FakeProjectionBridge bridge;
    ProviderContainer make() {
      bridge = FakeProjectionBridge();
      final c = ProviderContainer(overrides: [projectionBridgeProvider.overrideWithValue(bridge)]);
      c.listen(projectionLinkProvider, (_, _) {});
      return c;
    }

    test('sends while an app is linked, speed throttled, stops when it goes', () {
      fakeAsync((async) {
        ProjectionLink.elapsed = () => async.elapsed;
        addTearDown(() => ProjectionLink.elapsed = null);
        final c = make();
        c.read(vehicleProvider.notifier).setConnected(true);
        async.flushMicrotasks();
        expect(bridge.sent, isEmpty, reason: 'nobody linked');
        bridge.emit('hello', {'app': 'android_auto', 'version': 1, 'build': 3});
        expect(bridge.sent, hasLength(1));
        expect(AnalyticsLogger.instance.recent('projection', 'hello').single['data'], containsPair('app', 'android_auto'));
        final v = c.read(vehicleProvider.notifier);
        v.setSpeed(20);
        async.flushMicrotasks();
        final afterRide = bridge.sent.length;
        async.elapse(const Duration(milliseconds: 600));
        v.setSpeed(21);
        async.flushMicrotasks();
        v.setSpeed(22);
        async.flushMicrotasks();
        v.setSpeed(23);
        async.flushMicrotasks();
        expect(bridge.sent.length, afterRide + 1, reason: 'the first speed of the window goes, the rest wait');
        async.elapse(const Duration(milliseconds: 600));
        expect(bridge.sent.length, afterRide + 2);
        expect(bridge.sent.last[ProjectionKeys.speedKmh], 23.0, reason: 'the latest goes after the wait');

        bridge.emit('gone', {'app': 'android_auto', 'why': 'died'});
        final n = bridge.sent.length;
        v.setSpeed(40);
        async.elapse(const Duration(seconds: 2));
        expect(bridge.sent.length, n);
        c.dispose();
      });
    });

    test('logs no road, instruction or place', () {
      final c = make();
      bridge.emit('hello', {'app': 'carplay', 'version': 1, 'build': 1});
      bridge.emit('session', {'app': 'carplay', 'session': 'projecting'});
      bridge.emit('nav', {'app': 'carplay', 'maneuver': 'left', 'instruction': 'Turn left onto Secret Street', 'road': 'Secret Street', 'turn_m': 300});
      bridge.emit('navEnd', {'app': 'carplay'});
      final log = AnalyticsLogger.instance.recent('projection').toString();
      expect(log, isNot(contains('Secret')));
      expect(AnalyticsLogger.instance.recent('projection', 'nav_start'), hasLength(1));
      expect(AnalyticsLogger.instance.recent('projection', 'nav_end'), hasLength(1));
      expect(AnalyticsLogger.instance.recent('projection', 'session'), hasLength(1));
      c.dispose();
    });
  });

  group('nav source', () {
    late FakeProjectionBridge bridge;
    late ProviderContainer c;
    setUp(() {
      bridge = FakeProjectionBridge();
      c = ProviderContainer(overrides: [projectionBridgeProvider.overrideWithValue(bridge)]);
      c.listen(projectionLinkProvider, (_, _) {});
      c.listen(dashNavProvider, (_, _) {});
    });
    tearDown(() => c.dispose());

    void link({String session = 'projecting'}) {
      bridge.emit('hello', {'app': 'android_auto', 'version': 1, 'build': 1});
      bridge.emit('session', {'app': 'android_auto', 'session': session});
      bridge.emit('nav', {
        'app': 'android_auto',
        'maneuver': 'slight_right',
        'instruction': 'Keep right',
        'turn_m': 420,
        'remaining_m': 7600,
        'remaining_s': 1380,
      });
    }

    test('projection guidance shows while projecting, with its structured turn and the bar\'s units', () {
      link();
      final n = c.read(dashNavProvider);
      expect(n.source, NavSource.projection);
      expect(n.kind, TurnKind.slightRight);
      expect(n.instruction, 'Keep right');
      expect(n.distance, '400 m');
      expect(n.total, '7.6 km');
      expect(n.time, '23 min');
    });

    test('Ola Maps\' own guidance wins', () {
      link();
      c.read(vehicleProvider.notifier).setNavActive(true);
      expect(c.read(dashNavProvider).source, NavSource.olaMaps);
      expect(c.read(dashNavProvider).kind, isNull);
      c.read(vehicleProvider.notifier).setNavActive(false);
      expect(c.read(dashNavProvider).source, NavSource.projection);
    });

    test('not shown before projecting; cleared on the phone\'s end, idle and unbind', () {
      link(session: 'connecting');
      expect(c.read(dashNavProvider).active, isFalse);
      bridge.emit('session', {'app': 'android_auto', 'session': 'projecting'});
      expect(c.read(dashNavProvider).active, isTrue);
      bridge.emit('navEnd', {'app': 'android_auto'});
      expect(c.read(dashNavProvider).active, isFalse);
      expect(c.read(projectionNavProvider).guidance, isNull);

      link();
      bridge.emit('session', {'app': 'android_auto', 'session': 'idle'});
      expect(c.read(projectionNavProvider).guidance, isNull);

      link();
      bridge.emit('gone', {'app': 'android_auto', 'why': 'unbound'});
      expect(c.read(dashNavProvider).active, isFalse);
      expect(c.read(projectionNavProvider).guidance, isNull);
    });

    test('a short grace after the session stops projecting', () {
      fakeAsync((async) {
        link();
        bridge.emit('session', {'app': 'android_auto', 'session': 'connecting'});
        expect(c.read(dashNavProvider).active, isTrue);
        async.elapse(ProjectionNavNotifier.grace + const Duration(seconds: 1));
        expect(c.read(dashNavProvider).active, isFalse);
        bridge.emit('session', {'app': 'android_auto', 'session': 'projecting'});
        expect(c.read(dashNavProvider).active, isTrue);
      });
    });

    test('closing it hides guidance for this trip, through the phone ending and restarting it', () {
      fakeAsync((async) {
        link();
        c.read(projectionNavProvider.notifier).dismiss();
        expect(c.read(dashNavProvider).active, isFalse);
        expect(c.read(toastProvider)?.message, ProjectionNavNotifier.hiddenForTripText);
        bridge.emit('nav', {'app': 'android_auto', 'maneuver': 'left', 'turn_m': 100});
        expect(c.read(dashNavProvider).active, isFalse);
        // The owner's ride of 2026-12-24: CarPlay ended and restarted its
        // glance mid-route, and the closed bar came back.
        bridge.emit('navEnd', {'app': 'android_auto'});
        async.elapse(const Duration(seconds: 6));
        bridge.emit('nav', {'app': 'android_auto', 'maneuver': 'left', 'turn_m': 100});
        bridge.emit('navEnd', {'app': 'android_auto'});
        async.elapse(ProjectionNavNotifier.sameTrip - const Duration(seconds: 1));
        bridge.emit('nav', {'app': 'android_auto', 'maneuver': 'left', 'turn_m': 100});
        expect(c.read(dashNavProvider).active, isFalse, reason: 'the same trip');
        expect(AnalyticsLogger.instance.recent('projection', 'nav_start').last['data'], containsPair('hidden', true));
        // A pause longer than a trip's: a new one shows.
        bridge.emit('navEnd', {'app': 'android_auto'});
        async.elapse(ProjectionNavNotifier.sameTrip + const Duration(seconds: 1));
        bridge.emit('nav', {'app': 'android_auto', 'maneuver': 'left', 'road': 'Ring Road', 'turn_m': 100});
        expect(c.read(dashNavProvider).active, isTrue);
        expect(c.read(dashNavProvider).instruction, 'Turn left onto Ring Road');
      });
    });

    test('a new phone session shows guidance again after a close', () {
      fakeAsync((async) {
        link();
        c.read(projectionNavProvider.notifier).dismiss();
        bridge.emit('session', {'app': 'android_auto', 'session': 'idle'});
        async.elapse(const Duration(seconds: 10));
        link();
        expect(c.read(dashNavProvider).active, isTrue);
        c.read(projectionNavProvider.notifier).dismiss();
        bridge.emit('gone', {'app': 'android_auto', 'why': 'unbound'});
        link();
        expect(c.read(dashNavProvider).active, isTrue);
      });
    });

    test('guidance from an app that never said hello is ignored', () {
      bridge.emit('nav', {'app': 'stranger', 'maneuver': 'left', 'turn_m': 100});
      expect(c.read(projectionNavProvider).guidance, isNull);
    });
  });

  test('distances in the rider\'s unit', () {
    expect(formatNavDistance(40, useMiles: false), '40 m');
    expect(formatNavDistance(1499, useMiles: false), '1.5 km');
    expect(formatNavDistance(12400, useMiles: false), '12 km');
    expect(formatNavDistance(100, useMiles: true), '350 ft');
    expect(formatNavDistance((1.5 * kmPerMile * 1000).round(), useMiles: true), '1.5 mi');
    expect(formatNavDuration(20), '<1 min');
    expect(formatNavDuration(3900), '1 h 5 min');
  });
}
