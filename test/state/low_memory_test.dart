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
      expect(low.apps.map((a) => (a.package, a.label, a.mb)), [('app.intra', 'Intra', 1200)], reason: 'VLC at 90 MB is too small to name');
      expect(low.appsLine, 'Intra is using 1.2 GB');
      expect(low.closeLabel, 'Close Intra');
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
      expect(c.read(lowMemoryProvider)!.apps, isEmpty);
    });
  });

  // The owner, 2026-12-15: two apps each holding a lot, and only one named.
  test('every app worth closing is named, most first', () {
    run((async, c, p) {
      p.addLaunchable(const InstalledApp(package: 'org.chromium.chrome', label: 'Chrome'));
      p.addLaunchable(const InstalledApp(package: 'com.spotify.music', label: 'Spotify'));
      processes = HeadUnitMemory(processes: [
        ProcessMemory('app.intra', 1100 * 1024),
        ProcessMemory('org.chromium.chrome', 600 * 1024),
        ProcessMemory('org.chromium.chrome:sandboxed_process0', 100 * 1024),
        ProcessMemory('com.spotify.music', 160 * 1024),
        ProcessMemory('org.videolan.vlc', 149 * 1024),
        ProcessMemory('in.abhijithvijayan.opendash', 900 * 1024),
      ]);
      available = 200;
      async.elapse(LowMemoryNotifier.checkEvery * 2);
      final low = c.read(lowMemoryProvider)!;
      expect(low.apps.map((a) => a.package), ['app.intra', 'org.chromium.chrome', 'com.spotify.music']);
      expect(low.appsLine, 'Intra, Chrome and 1 more');
      expect(low.closeLabel, 'Close 3 apps');
      final e = AnalyticsLogger.instance.recent('app', 'memory_low').single['data']! as Map;
      expect(e['apps'], 3);
      expect(e.toString(), isNot(contains('Chrome')));
    });
  });

  test('two apps: both named with their sizes, and Close both', () {
    const two = LowMemory(availableMb: 200, critical: false, apps: [MemoryHog('a.b', 'Calendar', 1200), MemoryHog('c.d', 'Chrome', 600)]);
    expect(two.appsLine, 'Calendar 1.2 GB, Chrome 600 MB');
    expect(two.closeLabel, 'Close both');
    expect(two.dashDetail, 'Calendar 1.2 GB, Chrome 600 MB. Close them in Apps');
    const one = LowMemory(availableMb: 200, critical: false, apps: [MemoryHog('a.b', 'Breezy Weather Pro', 1200)]);
    expect(one.dashDetail, 'Breezy Weather Pro is using 1.2 GB. Close it in Apps');
    expect(one.closeLabel, 'Close Breezy Weathe…');
  });

  test('without the diagnostics shell (Gen 2) it still warns, naming nothing', () {
    run((async, c, p) {
      processes = null;
      available = 140;
      async.elapse(LowMemoryNotifier.checkEvery * 2);
      final low = c.read(lowMemoryProvider)!;
      expect(low.apps, isEmpty);
      expect(low.critical, isTrue);
    });
  });

  test('the process list is read at most every two minutes while low', () {
    run((async, c, p) {
      processes = hog();
      available = 200;
      async.elapse(LowMemoryNotifier.checkEvery * 6);
      expect(reads, 1);
      async.elapse(LowMemoryNotifier.appsEvery);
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
    test('stopped: allowed, closes every named app in one tap and reads memory at once', () {
      run((async, c, p) {
        p.addLaunchable(const InstalledApp(package: 'org.chromium.chrome', label: 'Chrome'));
        processes = HeadUnitMemory(processes: [...hog().processes, ProcessMemory('org.chromium.chrome', 600 * 1024)]);
        available = 200;
        async.elapse(LowMemoryNotifier.checkEvery * 2);
        final n = c.read(lowMemoryProvider.notifier);
        expect(n.canClose, isTrue);
        processes = HeadUnitMemory(processes: [ProcessMemory('org.videolan.vlc', 90 * 1024)]);
        available = 1400;
        n.closeApps(from: 'island');
        async.flushMicrotasks();
        expect(p.closed, ['app.intra', 'org.chromium.chrome']);
        expect(c.read(lowMemoryProvider), isNull, reason: 'read at once, not at the next 15 s sample');
        expect(c.read(freeMemoryProvider), 1400);
        final e = AnalyticsLogger.instance.recent('apps', 'memory_close').single['data']! as Map;
        expect(e, containsPair('count', 2));
        expect(e, containsPair('closed', 2));
        expect(e, containsPair('from', 'island'));
        expect(e.toString(), isNot(contains('intra')));
      });
    });

    test('Android takes the memory back a moment later: read again after it', () {
      run((async, c, p) {
        processes = hog();
        available = 200;
        async.elapse(LowMemoryNotifier.checkEvery * 2);
        c.read(lowMemoryProvider.notifier).closeApps(from: 'apps');
        async.flushMicrotasks();
        expect(c.read(lowMemoryProvider), isNotNull, reason: 'still low at the close itself');
        available = 1300;
        processes = HeadUnitMemory(processes: const []);
        async.elapse(LowMemoryNotifier.afterClose);
        expect(c.read(lowMemoryProvider), isNull);
        expect(c.read(freeMemoryProvider), 1300);
      });
    });

    test('riding: shown, but Close waits for a stop', () {
      run(stopped: false, (async, c, p) {
        processes = hog();
        available = 200;
        async.elapse(LowMemoryNotifier.checkEvery * 2);
        final n = c.read(lowMemoryProvider.notifier);
        expect(c.read(lowMemoryProvider)!.apps.single.package, 'app.intra');
        expect(n.canClose, isFalse);
        n.closeApps(from: 'island');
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
