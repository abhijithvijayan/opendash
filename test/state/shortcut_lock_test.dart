import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/services/mock_platform_service.dart';
import 'package:opendash/services/platform_provider.dart';
import 'package:opendash/state/control_panel.dart';
import 'package:opendash/state/riding_lockout.dart';
import 'package:opendash/state/toast_state.dart';

/// The mock with HHMIS as the declared source, so the data can go stale.
class _Live extends VehicleNotifier {
  int locks = 0;

  @override
  VehicleData build() => super.build().copyWith(hhmisBacked: true, hhmisConnected: true);

  void stale(bool on) => state = state.copyWith(hhmisStale: on);

  @override
  void lockScooter() => locks++;
}

void main() {
  setUp(AnalyticsLogger.instance.resetForTest);

  void live(void Function(FakeAsync async, ProviderContainer c, _Live v) body) {
    fakeAsync((async) {
      final v = _Live();
      final c = ProviderContainer(overrides: [
        vehicleProvider.overrideWith(() => v),
        platformServiceProvider.overrideWithValue(MockPlatformService()),
      ]);
      c.listen(toastProvider, (_, _) {});
      c.listen(ridingLockoutProvider, (_, _) {});
      c.listen(lockingProvider, (_, _) {});
      c.listen(shortcutLockProvider, (_, _) {});
      v.setLocked(false);
      v.setVehicleState(VehicleState.parked);
      body(async, c, v);
      c.dispose();
    });
  }

  List<Object?> results() => [
        for (final e in AnalyticsLogger.instance.recent('ui', 'tap'))
          if ((e['data'] as Map)['target'] == ShortcutLock.target) (e['data'] as Map)['result'],
      ];
  String? toast(ProviderContainer c) => c.read(toastProvider)?.message;

  test('two taps inside the window lock once, through the shade\'s lock', () {
    live((async, c, v) {
      final lock = c.read(shortcutLockProvider.notifier);
      lock.tap();
      expect(c.read(shortcutLockProvider), isTrue);
      expect(c.read(lockingProvider), isFalse, reason: 'the first tap only arms');
      async.elapse(const Duration(seconds: 2));
      lock.tap();
      expect(c.read(shortcutLockProvider), isFalse);
      expect(c.read(lockingProvider), isTrue);
      async.elapse(const Duration(seconds: 5));
      expect(v.locks, 1);
      expect(results(), ['armed', 'confirmed']);
    });
  });

  test('a bounce or a quick double tap does not lock: the second tap must come after the settle', () {
    live((async, c, v) {
      final lock = c.read(shortcutLockProvider.notifier);
      lock.tap();
      // The field log's double tap: 190 ms after arming.
      async.elapse(const Duration(milliseconds: 190));
      lock.tap();
      expect(c.read(lockingProvider), isFalse);
      expect(c.read(shortcutLockProvider), isTrue, reason: 'still armed for a real second tap');
      async.elapse(confirmSettle);
      lock.tap();
      expect(c.read(lockingProvider), isTrue);
      async.elapse(const Duration(seconds: 5));
      expect(v.locks, 1);
      expect(results(), ['armed', 'too_soon', 'confirmed']);
    });
  });

  test('one tap disarms after 3 s; the next tap arms again, it does not lock', () {
    live((async, c, v) {
      final lock = c.read(shortcutLockProvider.notifier);
      lock.tap();
      async.elapse(const Duration(milliseconds: 2900));
      expect(c.read(shortcutLockProvider), isTrue);
      async.elapse(const Duration(milliseconds: 200));
      expect(c.read(shortcutLockProvider), isFalse);
      lock.tap();
      expect(c.read(lockingProvider), isFalse);
      async.elapse(const Duration(seconds: 5));
      expect(v.locks, 0);
      expect(results(), ['armed', 'expired', 'armed', 'expired']);
    });
  });

  test('not proven stopped: refused with the shade\'s message, nothing armed or sent', () {
    live((async, c, v) {
      v.stale(true);
      c.read(shortcutLockProvider.notifier).tap();
      expect(c.read(shortcutLockProvider), isFalse);
      expect(toast(c), untrustedDataMessage);
      async.elapse(const Duration(seconds: 5));
      expect(v.locks, 0);
      expect(results(), ['refused']);
    });
  });

  test('riding: refused, and an armed key disarms the moment the ride starts', () {
    live((async, c, v) {
      final lock = c.read(shortcutLockProvider.notifier);
      lock.tap();
      expect(c.read(shortcutLockProvider), isTrue);
      v.setVehicleState(VehicleState.ready);
      v.setSideStand(false);
      v.setSpeed(20);
      async.flushMicrotasks();
      expect(c.read(ridingLockoutProvider), isTrue);
      expect(c.read(shortcutLockProvider), isFalse);
      lock.tap();
      lock.tap();
      expect(c.read(shortcutLockProvider), isFalse);
      async.elapse(const Duration(seconds: 5));
      expect(v.locks, 0);
      expect(results(), ['armed', 'refused', 'refused']);
    });
  });

  test('stopped but the data went stale while armed: the confirming tap is refused by the lock\'s own gate', () {
    live((async, c, v) {
      final lock = c.read(shortcutLockProvider.notifier);
      lock.tap();
      v.stale(true);
      async.elapse(confirmSettle);
      lock.tap();
      expect(c.read(lockingProvider), isFalse);
      expect(toast(c), untrustedDataMessage);
      async.elapse(const Duration(seconds: 5));
      expect(v.locks, 0);
      expect(results(), ['armed', 'refused']);
    });
  });

  test('a lock already under way: refused, not sent twice', () {
    live((async, c, v) {
      c.read(lockingProvider.notifier).start();
      c.read(shortcutLockProvider.notifier).tap();
      expect(c.read(shortcutLockProvider), isFalse);
      async.elapse(const Duration(seconds: 5));
      expect(v.locks, 1);
      expect(results(), ['refused']);
    });
  });

  test('READY at a standstill is not Park: neither the key nor the shade locks (2026-12-06 log)', () {
    live((async, c, v) {
      v.setVehicleState(VehicleState.ready);
      v.setSpeed(0);
      async.elapse(const Duration(seconds: 3));
      final lock = c.read(shortcutLockProvider.notifier);
      lock.tap();
      expect(c.read(shortcutLockProvider), isFalse, reason: 'it does not arm');
      expect(results().last, 'refused');
      expect(toast(c), 'Switch to Park to lock the scooter');
      c.read(lockingProvider.notifier).start();
      expect(c.read(lockingProvider), isFalse);
      expect(v.locks, 0);
      v.setVehicleState(VehicleState.parked);
      async.elapse(const Duration(seconds: 3));
      c.read(lockingProvider.notifier).start();
      expect(c.read(lockingProvider), isTrue);
      async.elapse(const Duration(seconds: 5));
      expect(v.locks, 1, reason: 'in Park it locks as before');
    });
  });
}
