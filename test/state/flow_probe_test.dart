import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/constants.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/services/mock_platform_service.dart';
import 'package:opendash/services/platform_provider.dart';
import 'package:opendash/services/prefs_service.dart';
import 'package:opendash/services/trusted_clock.dart';
import 'package:opendash/state/flow_probe.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// What gets through on the scooter's mobile data: measured with the scooter
/// parked and off Wi-Fi, once a day, from OpenDash's own update sources only.
void main() {
  final noon = DateTime(2026, 12, 19, 12);

  setUp(() async {
    AnalyticsLogger.instance.resetForTest();
    SharedPreferences.setMockInitialValues({});
    await PrefsService.init();
    TrustedClock.resetForTest();
  });
  tearDown(() {
    PrefsService.resetForTest();
    TrustedClock.resetForTest();
  });

  void run(void Function(FakeAsync async, ProviderContainer c, MockPlatformService p) body, {bool wifi = false, VehicleState state = VehicleState.parked}) {
    fakeAsync((async) {
      TrustedClock.wall = () => noon.add(async.elapsed);
      final p = MockPlatformService()
        ..flowProbeAnswer = [
          {'src': 'gh', 'end': 'tls', 'status': 0, 'bytes': 0, 'ms': 12000},
          {'src': 'mirror', 'end': 'stall', 'status': 206, 'bytes': 6000, 'ms': 12400},
          {'src': 'pages', 'end': 'eof', 'status': 200, 'bytes': 41000, 'ms': 900},
        ];
      final c = ProviderContainer(overrides: [platformServiceProvider.overrideWithValue(p), vehicleProvider.overrideWith(_Scooter.new)]);
      c.read(vehicleProvider.notifier)
        ..setConnected(true)
        ..setVehicleState(state)
        ..setWifi(wifi);
      c.listen(flowProbeProvider, (_, _) {});
      async.flushMicrotasks();
      body(async, c, p);
      async.flushMicrotasks();
      c.dispose();
    });
  }

  Map<String, Object?>? logged() {
    final e = AnalyticsLogger.instance.recent('net', 'flow_probe');
    return e.isEmpty ? null : (e.last['data'] as Map).cast<String, Object?>();
  }

  test('off Wi-Fi for a minute and a half, parked: each source is measured once and the lot is logged', () {
    run((async, c, p) {
      async.elapse(const Duration(seconds: 60));
      expect(p.flowProbes, isEmpty, reason: 'a scooter leaving its Wi-Fi has a moment of neither');
      async.elapse(const Duration(seconds: 40));
      final (names, urls, cap) = p.flowProbes.single;
      expect(names, ['gh', 'mirror', 'pages']);
      expect(cap, 256 * 1024);
      expect(logged(), containsPair('gh', 'tls:0'));
      expect(logged(), containsPair('mirror', 'stall:6000'));
      expect(logged(), containsPair('pages', 'eof:41000'));
      // Not again that day, whatever the Wi-Fi does.
      c.read(vehicleProvider.notifier).setWifi(true);
      async.elapse(const Duration(minutes: 5));
      c.read(vehicleProvider.notifier).setWifi(false);
      async.elapse(const Duration(hours: 2));
      expect(p.flowProbes, hasLength(1));
      // The next day it is.
      c.read(vehicleProvider.notifier).setWifi(true);
      async.elapse(const Duration(hours: 23));
      c.read(vehicleProvider.notifier).setWifi(false);
      async.elapse(const Duration(minutes: 2));
      expect(p.flowProbes, hasLength(2));
    });
  });

  test("only OpenDash's own update sources are asked: GitHub, the mirror, the signed list", () {
    final t = FlowProbe.targets();
    expect([for (final x in t) Uri.parse(x.$2).host], [
      'github.com',
      Uri.parse(kMirrorBase).host,
      'abhijithvijayan.github.io',
    ]);
    for (final x in t) {
      expect(x.$2, startsWith('https://'));
    }
    expect(t[0].$2, contains('/releases/download/v$appVersion/opendash-$appVersion.apk'));
  });

  test('never on Wi-Fi, and never while riding', () {
    run((async, c, p) {
      async.elapse(const Duration(minutes: 10));
      expect(p.flowProbes, isEmpty);
    }, wifi: true);
    run((async, c, p) {
      async.elapse(const Duration(minutes: 10));
      expect(p.flowProbes, isEmpty);
    }, state: VehicleState.riding);
  });

  test('Wi-Fi back before the wait is over: nothing is measured', () {
    run((async, c, p) {
      async.elapse(const Duration(seconds: 60));
      c.read(vehicleProvider.notifier).setWifi(true);
      async.elapse(const Duration(minutes: 5));
      expect(p.flowProbes, isEmpty);
    });
  });

  test('not on mobile data alone after all (the platform says so): the day is not used up', () {
    run((async, c, p) {
      p.flowProbeAnswer = null;
      async.elapse(const Duration(minutes: 2));
      expect(p.flowProbes, hasLength(1));
      expect(logged(), isNull);
      expect(PrefsService.getInt(PrefsKeys.flowProbeAt, 0), 0);
    });
  });

  test('nothing while the clock cannot be trusted', () {
    fakeAsync((async) {
      TrustedClock.debugSetLastGood(DateTime(2026, 12, 19, 10));
      TrustedClock.wall = () => DateTime(2024, 3, 1);
      final p = MockPlatformService()..flowProbeAnswer = const [];
      final c = ProviderContainer(overrides: [platformServiceProvider.overrideWithValue(p), vehicleProvider.overrideWith(_Scooter.new)]);
      c.read(vehicleProvider.notifier)
        ..setConnected(true)
        ..setVehicleState(VehicleState.parked)
        ..setWifi(false);
      c.listen(flowProbeProvider, (_, _) {});
      async.elapse(const Duration(minutes: 5));
      expect(p.flowProbes, isEmpty);
      c.dispose();
    });
  });
}

/// A real scooter: the stock service is behind the readings.
class _Scooter extends VehicleNotifier {
  @override
  VehicleData build() => super.build().copyWith(hhmisBacked: true);
}
