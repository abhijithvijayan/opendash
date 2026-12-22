import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/constants.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/services/build_info.dart';
import 'package:opendash/services/mock_platform_service.dart';
import 'package:opendash/services/platform_provider.dart';
import 'package:opendash/services/prefs_service.dart';
import 'package:opendash/services/trusted_clock.dart';
import 'package:opendash/models/catalog_format.dart';
import 'package:opendash/state/update_hint.dart';
import 'package:opendash/widgets/overlays/update_card.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// On mobile data an update cannot arrive, but a version number can: the
/// scooter learns a newer OpenDash exists and asks its rider for Wi-Fi.
void main() {
  final noon = DateTime(2026, 12, 20, 12);

  setUp(() async {
    AnalyticsLogger.instance.resetForTest();
    SharedPreferences.setMockInitialValues({});
    await PrefsService.init();
    TrustedClock.resetForTest();
    BuildInfo.number = 59985;
  });
  tearDown(() {
    PrefsService.resetForTest();
    TrustedClock.resetForTest();
    BuildInfo.number = null;
  });

  void run(void Function(FakeAsync async, ProviderContainer c, MockPlatformService p) body, {String? answer = '{"version":"0.6.0-beta.36","build":59986}', bool wifi = false}) {
    fakeAsync((async) {
      TrustedClock.wall = () => noon.add(async.elapsed);
      final p = MockPlatformService()..smallGetAnswer = answer;
      final c = ProviderContainer(overrides: [platformServiceProvider.overrideWithValue(p), vehicleProvider.overrideWith(_Scooter.new)]);
      c.read(vehicleProvider.notifier)
        ..setConnected(true)
        ..setVehicleState(VehicleState.parked)
        ..setWifi(wifi);
      c.listen(updateHintProvider, (_, _) {});
      async.flushMicrotasks();
      body(async, c, p);
      async.flushMicrotasks();
      c.dispose();
    });
  }

  test('off Wi-Fi for a minute: the mirror is asked for the newest release in a few bytes, and a newer one is known', () {
    run((async, c, p) {
      async.elapse(const Duration(seconds: 30));
      expect(p.smallGets, isEmpty);
      async.elapse(const Duration(seconds: 40));
      expect(p.smallGets.single, '$kMirrorBase/newest/$releasesRepo');
      expect(c.read(updateHintProvider), '0.6.0-beta.36');
      expect(UpdateNudgeCard.hintTitle('0.6.0-beta.36'), 'OpenDash 0.6.0-beta.36 is out');
      expect(UpdateNudgeCard.hintBody, contains('Wi-Fi'));
      // Wi-Fi joined: the real check takes over, the hint is gone.
      c.read(vehicleProvider.notifier).setWifi(true);
      async.flushMicrotasks();
      expect(c.read(updateHintProvider), isNull);
      // Off Wi-Fi again within six hours: not asked again.
      c.read(vehicleProvider.notifier).setWifi(false);
      async.elapse(const Duration(hours: 1));
      expect(p.smallGets, hasLength(1));
      c.read(vehicleProvider.notifier).setWifi(true);
      async.elapse(const Duration(hours: 6));
      c.read(vehicleProvider.notifier).setWifi(false);
      async.elapse(const Duration(minutes: 2));
      expect(p.smallGets, hasLength(2));
    });
  });

  test('the same build, or an older one, is no news', () {
    run((async, c, p) {
      async.elapse(const Duration(minutes: 2));
      expect(p.smallGets, hasLength(1));
      expect(c.read(updateHintProvider), isNull);
    }, answer: '{"version":"0.6.0-beta.35","build":59985}');
  });

  test('no answer: nothing is known, and it is asked again at the next stop off Wi-Fi', () {
    run((async, c, p) {
      async.elapse(const Duration(minutes: 2));
      expect(c.read(updateHintProvider), isNull);
      c.read(vehicleProvider.notifier).setWifi(true);
      async.flushMicrotasks();
      c.read(vehicleProvider.notifier).setWifi(false);
      async.elapse(const Duration(minutes: 2));
      expect(p.smallGets, hasLength(2));
    }, answer: null);
  });

  test('never on Wi-Fi: the usual check does that', () {
    run((async, c, p) {
      async.elapse(const Duration(minutes: 10));
      expect(p.smallGets, isEmpty);
    }, wifi: true);
  });

  test('only an answer of the right shape says anything', () {
    expect(UpdateHint.newer('{"version":"0.6.0","build":60000}', 59985), '0.6.0');
    expect(UpdateHint.newer('{"version":"0.6.0","build":59985}', 59985), isNull);
    expect(UpdateHint.newer('{"version":"<b>x</b>","build":60000}', 59985), isNull);
    expect(UpdateHint.newer('{"version":"0.6.0","build":"60000"}', 59985), isNull);
    expect(UpdateHint.newer('not found', 59985), isNull);
    expect(UpdateHint.newer('[1]', 59985), isNull);
    expect(UpdateHint.newer(null, 59985), isNull);
    expect(UpdateHint.url(beta: true), endsWith('/newest/$releasesRepo?beta=1'));
  });
  // Read for a takedown, 2026-12-22: the hint knew one address.
  test('the hint asks every mirror among the update sources, so the catalogue can move it', () {
    const other = 'https://releases.example.org/gh';
    expect(UpdateHint.urls(const [UpdateSource(kGitHubApi), UpdateSource(other), UpdateSource('https://203.0.113.7/gh', certSha256: 'ab')], beta: true), [
      '$other/newest/$releasesRepo?beta=1',
    ], reason: 'not GitHub, which has no such answer, nor a pinned address, which a plain request cannot check');
    expect(UpdateHint.urls(const [UpdateSource(kGitHubApi)], beta: false), [UpdateHint.url(beta: false)], reason: 'none named: the build\'s own');
  });
}

class _Scooter extends VehicleNotifier {
  @override
  VehicleData build() => super.build().copyWith(hhmisBacked: true);
}
