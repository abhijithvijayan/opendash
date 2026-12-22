import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/services/mock_platform_service.dart';
import 'package:opendash/services/platform_provider.dart';
import 'package:opendash/state/crash_recovery.dart';
import 'package:opendash/state/memory_guard.dart';
import 'package:opendash/state/prompt_surface.dart';
import 'package:opendash/state/toast_state.dart';

class _Vehicle extends VehicleNotifier {
  @override
  VehicleData build() => const VehicleData(vehicleState: VehicleState.parked, lockState: 4, hhmisConnected: true);

  void put(VehicleData Function(VehicleData v) f) => state = f(state);
}

const _mb = 1 << 20;

void main() {
  late int rssMb;
  setUp(() {
    AnalyticsLogger.instance.resetForTest();
    rssMb = 200;
    MemoryGuard.readRss = () => rssMb * _mb;
  });

  void run(void Function(FakeAsync async, ProviderContainer c, _Vehicle v, MockPlatformService p) body) {
    fakeAsync((async) {
      AnalyticsLogger.instance.monoOverride = () => async.elapsed.inMicroseconds;
      final platform = MockPlatformService();
      final c = ProviderContainer(overrides: [
        vehicleProvider.overrideWith(_Vehicle.new),
        platformServiceProvider.overrideWithValue(platform),
      ]);
      c.listen(memoryGuardProvider, (_, _) {});
      c.listen(toastProvider, (_, _) {});
      body(async, c, c.read(vehicleProvider.notifier) as _Vehicle, platform);
      c.dispose();
      AnalyticsLogger.instance.monoOverride = null;
    });
  }

  List<Object?> outcomes(String evt) => [for (final e in AnalyticsLogger.instance.recent('app', evt)) e['data']];

  test('normal memory never restarts', () {
    run((async, c, v, p) {
      async.elapse(const Duration(hours: 2));
      expect(p.selfRestarts, isEmpty);
    });
  });

  test('over the ceiling while asleep and locked: restarts at once, after it has stayed over', () {
    run((async, c, v, p) {
      v.put((d) => d.copyWith(scooterAsleep: true));
      rssMb = 900;
      async.elapse(MemoryGuard.sustained - const Duration(seconds: 30));
      expect(p.selfRestarts, isEmpty, reason: 'not over for long enough yet');
      async.elapse(MemoryGuard.checkEvery * 2);
      expect(p.selfRestarts, [900]);
      expect((outcomes('memory_restart').single as Map)['how'], 'asleep');
      expect(c.read(memoryGuardProvider), isNull, reason: 'no countdown on a dark screen');
    });
  });

  test('a short spike is not a restart', () {
    run((async, c, v, p) {
      v.put((d) => d.copyWith(scooterAsleep: true));
      rssMb = 900;
      async.elapse(const Duration(minutes: 1));
      rssMb = 250;
      async.elapse(const Duration(minutes: 10));
      expect(p.selfRestarts, isEmpty);
    });
  });

  test('never while unlocked or moving', () {
    run((async, c, v, p) {
      rssMb = 900;
      v.put((d) => d.copyWith(lockState: 0, speed: 0));
      async.elapse(const Duration(minutes: 10));
      v.put((d) => d.copyWith(lockState: 4, speed: 12, scooterAsleep: true));
      async.elapse(const Duration(minutes: 10));
      expect(p.selfRestarts, isEmpty);
    });
  });

  test('never while the stop is not proven; the next proof of a stop lets it go', () {
    run((async, c, v, p) {
      v.put((d) => d.copyWith(scooterAsleep: true, hhmisBacked: true, hhmisSilent: true));
      expect(c.read(vehicleProvider).provenStopped, isFalse);
      rssMb = 900;
      async.elapse(const Duration(minutes: 10));
      expect(p.selfRestarts, isEmpty, reason: 'a frozen 0 is not a stop');
      v.put((d) => d.copyWith(hhmisSilent: false));
      async.flushMicrotasks();
      expect(p.selfRestarts, [900], reason: 'the asleep scooter\'s data proves the stop for a moment');
    });
  });

  test('screen on: a countdown with the reason and the memory, then the restart', () {
    run((async, c, v, p) {
      rssMb = 820;
      async.elapse(MemoryGuard.sustained + MemoryGuard.checkEvery);
      final notice = c.read(memoryGuardProvider);
      expect(notice, isNotNull);
      expect(notice!.message, contains('820 MB'));
      expect(notice.message, contains('free memory'));
      expect(notice.secondsLeft, MemoryGuard.countdown);
      async.elapse(const Duration(seconds: 5));
      expect(c.read(memoryGuardProvider)!.secondsLeft, MemoryGuard.countdown - 5);
      expect(p.selfRestarts, isEmpty);
      async.elapse(const Duration(seconds: MemoryGuard.countdown));
      expect(p.selfRestarts, [820]);
      expect((outcomes('memory_restart').single as Map)['how'], 'countdown');
    });
  });

  test('a touch during the countdown puts it off', () {
    run((async, c, v, p) {
      rssMb = 820;
      async.elapse(MemoryGuard.sustained + MemoryGuard.checkEvery);
      expect(c.read(memoryGuardProvider), isNotNull);
      c.read(memoryGuardProvider.notifier).touched();
      async.elapse(const Duration(seconds: 1));
      expect(c.read(memoryGuardProvider), isNull);
      expect((outcomes('memory_restart_put_off').single as Map)['why'], 'touch');
      async.elapse(MemoryGuard.idleFor - const Duration(seconds: 30));
      expect(p.selfRestarts, isEmpty, reason: 'waits for the screen to be left alone again');
    });
  });

  test('screen on and recently touched: waits, no countdown', () {
    run((async, c, v, p) {
      rssMb = 820;
      for (var i = 0; i < 20; i++) {
        async.elapse(const Duration(seconds: 30));
        c.read(memoryGuardProvider.notifier).touched();
      }
      expect(c.read(memoryGuardProvider), isNull);
      expect(p.selfRestarts, isEmpty);
    });
  });

  test('another app in front with the screen on: no restart', () {
    run((async, c, v, p) {
      rssMb = 820;
      c.read(promptSurfaceVisibleProvider.notifier).screenShown(false);
      async.elapse(const Duration(minutes: 20));
      expect(p.selfRestarts, isEmpty);
    });
  });

  test('head unit short of memory lowers the bar', () {
    run((async, c, v, p) {
      v.put((d) => d.copyWith(scooterAsleep: true));
      rssMb = 450;
      async.elapse(const Duration(minutes: 10));
      expect(p.selfRestarts, isEmpty, reason: '450 MB alone is not over');
      AnalyticsLogger.instance.context['free_ram_mb'] = 180;
      async.elapse(MemoryGuard.sustained + MemoryGuard.checkEvery * 2);
      expect(p.selfRestarts, [450]);
      AnalyticsLogger.instance.context.remove('free_ram_mb');
    });
  });

  test('after a restart the next start says why, once', () {
    run((async, c, v, p) {
      p.memoryRestart = (rssMb: 912, agoS: [40]);
      c.read(memoryGuardProvider.notifier).reportLastRestart();
      async.flushMicrotasks();
      expect(c.read(toastProvider)?.message, 'Restarted to free memory (was using 912 MB)');
      expect((outcomes('memory_restart_done').single as Map)['was_mb'], 912);
      c.read(memoryGuardProvider.notifier).reportLastRestart();
      async.flushMicrotasks();
      expect(outcomes('memory_restart_done'), hasLength(1));
    });
  });

  test('the third memory restart within six hours opens Safe Mode with the reason', () {
    run((async, c, v, p) {
      c.listen(crashRecoveryProvider, (_, _) {});
      p.memoryRestart = (rssMb: 870, agoS: [30, 2 * 3600, 5 * 3600]);
      c.read(memoryGuardProvider.notifier).reportLastRestart();
      async.flushMicrotasks();
      final r = c.read(crashRecoveryProvider);
      expect(r.safeMode, isTrue);
      expect(r.why, contains('restarted itself 3 times in 6 hours'));
      expect(r.why, contains('870 MB'));
      expect(outcomes('memory_restart_loop'), hasLength(1));
      expect(c.read(toastProvider), isNull, reason: 'Safe Mode says it, not a toast');
    });
  });

  test('restarts spread wider than the window are not a loop', () {
    run((async, c, v, p) {
      c.listen(crashRecoveryProvider, (_, _) {});
      p.memoryRestart = (rssMb: 870, agoS: [30, 7 * 3600, 20 * 3600]);
      c.read(memoryGuardProvider.notifier).reportLastRestart();
      async.flushMicrotasks();
      expect(c.read(crashRecoveryProvider).safeMode, isFalse);
      expect(c.read(toastProvider)?.message, contains('870 MB'));
    });
  });
}
