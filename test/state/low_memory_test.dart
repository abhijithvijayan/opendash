import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/services/head_unit_memory.dart';
import 'package:opendash/services/mock_platform_service.dart';
import 'package:opendash/services/platform_provider.dart';
import 'package:opendash/services/platform_service.dart';
import 'package:opendash/state/low_memory.dart';

/// The head unit running out of memory: a Gen 3 rider's own app took it to
/// 188 MB free and Android killed OpenDash, its helper and the Bluetooth
/// service (2026-12-13/14). Warned before that, with the app named and a
/// way to close it.
void main() {
  late int? available;
  late HeadUnitMemory? processes;
  late int reads;

  setUp(() {
    AnalyticsLogger.instance.resetForTest();
    available = 900;
    processes = null;
    reads = 0;
    LowMemoryNotifier.watching = true;
    addTearDown(() => LowMemoryNotifier.watching = false);
    LowMemoryNotifier.readAvailable = () => available;
    LowMemoryNotifier.readProcesses = () async {
      reads++;
      return processes;
    };
  });

  HeadUnitMemory hog({int intraMb = 1100}) => HeadUnitMemory(processes: [
        ProcessMemory('app.intra', intraMb * 1024),
        ProcessMemory('in.abhijithvijayan.opendash', 400 * 1024),
        ProcessMemory('com.android.systemui', 300 * 1024),
        ProcessMemory('app.intra:worker', 100 * 1024),
        ProcessMemory('org.videolan.vlc', 90 * 1024),
      ]);

  void run(void Function(FakeAsync async, ProviderContainer c, MockPlatformService p) body, {bool stopped = true}) {
    fakeAsync((async) {
      AnalyticsLogger.instance.monoOverride = () => async.elapsed.inMicroseconds;
      addTearDown(() => AnalyticsLogger.instance.monoOverride = null);
      final p = MockPlatformService()
        ..addLaunchable(const InstalledApp(package: 'app.intra', label: 'Intra'))
        ..addLaunchable(const InstalledApp(package: 'org.videolan.vlc', label: 'VLC'));
      final c = ProviderContainer(overrides: [platformServiceProvider.overrideWithValue(p)]);
      c.listen(lowMemoryProvider, (_, _) {});
      final v = c.read(vehicleProvider.notifier)
        ..setConnected(true)
        ..setVehicleState(stopped ? VehicleState.parked : VehicleState.riding);
      if (!stopped) v.setSpeed(30);
      async.flushMicrotasks();
      body(async, c, p);
      c.dispose();
    });
  }

  test('plenty free: nothing, and nothing read', () {
    run((async, c, p) {
      async.elapse(LowMemoryNotifier.checkEvery * 4);
      expect(c.read(lowMemoryProvider), isNull);
      expect(reads, 0);
    });
  });

  test('low for two samples: the biggest app that may be closed is named, its processes summed', () {
    run((async, c, p) {
      processes = hog();
      available = 200;
      async.elapse(LowMemoryNotifier.checkEvery);
      expect(c.read(lowMemoryProvider), isNull, reason: 'one sample is a moment');
      async.elapse(LowMemoryNotifier.checkEvery);
      final low = c.read(lowMemoryProvider)!;
      expect(low.availableMb, 200);
      expect(low.critical, isFalse);
      expect(low.culprit, 'app.intra');
      expect(low.culpritLabel, 'Intra');
      expect(low.culpritMb, 1200);
      final e = AnalyticsLogger.instance.recent('app', 'memory_low').single['data']! as Map;
      expect(e['culprit'], 'app', reason: "a rider's app is not named in the log");
      expect(e['culprit_mb'], 1200);
    });
  });

  test('no app big enough, or none that may be closed: the warning names none', () {
    run((async, c, p) {
      processes = HeadUnitMemory(processes: [ProcessMemory('in.abhijithvijayan.opendash', 900 * 1024), ProcessMemory('org.videolan.vlc', 90 * 1024)]);
      available = 200;
      async.elapse(LowMemoryNotifier.checkEvery * 2);
      expect(c.read(lowMemoryProvider)!.culprit, isNull);
    });
  });

  test('without the diagnostics shell (Gen 2) it still warns, naming nothing', () {
    run((async, c, p) {
      processes = null;
      available = 140;
      async.elapse(LowMemoryNotifier.checkEvery * 2);
      final low = c.read(lowMemoryProvider)!;
      expect(low.culprit, isNull);
      expect(low.critical, isTrue);
    });
  });

  test('the process list is read at most every two minutes while low', () {
    run((async, c, p) {
      processes = hog();
      available = 200;
      async.elapse(LowMemoryNotifier.checkEvery * 6);
      expect(reads, 1);
      async.elapse(LowMemoryNotifier.culpritEvery);
      expect(reads, 2);
    });
  });

  test('it clears only once memory is well back', () {
    run((async, c, p) {
      processes = hog();
      available = 200;
      async.elapse(LowMemoryNotifier.checkEvery * 2);
      available = 280;
      async.elapse(LowMemoryNotifier.checkEvery);
      expect(c.read(lowMemoryProvider), isNotNull);
      available = LowMemoryNotifier.clearMb;
      async.elapse(LowMemoryNotifier.checkEvery);
      expect(c.read(lowMemoryProvider), isNull);
    });
  });

  group('Close', () {
    test('stopped: allowed, closes that app and reads again', () {
      run((async, c, p) {
        processes = hog();
        available = 200;
        async.elapse(LowMemoryNotifier.checkEvery * 2);
        final n = c.read(lowMemoryProvider.notifier);
        expect(n.canClose, isTrue);
        n.closeCulprit(from: 'island');
        async.flushMicrotasks();
        expect(p.closed, ['app.intra']);
        processes = HeadUnitMemory(processes: [ProcessMemory('org.videolan.vlc', 90 * 1024)]);
        available = 1400;
        async.elapse(LowMemoryNotifier.afterClose);
        expect(c.read(lowMemoryProvider), isNull);
        final e = AnalyticsLogger.instance.recent('apps', 'memory_close').single['data']! as Map;
        expect(e, containsPair('who', 'app'));
        expect(e, containsPair('from', 'island'));
      });
    });

    test('riding: shown, but Close waits for a stop', () {
      run(stopped: false, (async, c, p) {
        processes = hog();
        available = 200;
        async.elapse(LowMemoryNotifier.checkEvery * 2);
        final n = c.read(lowMemoryProvider.notifier);
        expect(c.read(lowMemoryProvider)!.culprit, 'app.intra');
        expect(n.canClose, isFalse);
        n.closeCulprit(from: 'island');
        async.flushMicrotasks();
        expect(p.closed, isEmpty);
      });
    });

    test('riding but critically low: Close is allowed, before Android kills the dashboard itself', () {
      run(stopped: false, (async, c, p) {
        processes = hog();
        available = LowMemoryNotifier.criticalMb;
        async.elapse(LowMemoryNotifier.checkEvery * 2);
        expect(c.read(lowMemoryProvider.notifier).canClose, isTrue);
      });
    });
  });
}
