import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/services/prefs_service.dart';
import 'package:opendash/services/trusted_clock.dart';
import 'package:opendash/state/ota_state.dart';
import 'package:opendash/state/screen_state.dart';
import 'package:opendash/state/update_offer.dart';
import 'package:opendash/state/whats_new.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Ota extends OtaNotifier {
  _Ota(this.data);
  final OtaData data;
  @override
  OtaData build() => data;
}

// The owner, 2026-12-22: the link brought the news of an update to a
// scooter on its SIM, and the only sign was the bell.
void main() {
  final release = OtaRelease(version: '0.6.0', build: 60000, sha256: 'c0ffee', apkUrl: '', size: 47003774);

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    PrefsService.resetForTest();
    await PrefsService.init();
    TrustedClock.wall = () => DateTime(2026, 12, 22, 14);
  });
  tearDown(TrustedClock.resetForTest);

  ProviderContainer boot(OtaData ota, {ScreenState screen = ScreenState.parked, bool calm = true, bool wifi = false}) {
    final c = ProviderContainer(overrides: [
      otaProvider.overrideWith(() => _Ota(ota)),
      screenStateProvider.overrideWithValue(screen),
      homeCalmProvider.overrideWithValue(calm),
    ]);
    addTearDown(c.dispose);
    c.read(vehicleProvider.notifier).setWifi(wifi);
    return c;
  }

  test('found and not fetched, away from Wi-Fi, parked and calm: the release is offered', () {
    final c = boot(OtaData(status: OtaStatus.available, release: release));
    expect(c.read(updateAvailableCardProvider)?.build, 60000);
  });

  test('not on Wi-Fi (it downloads by itself there), not on the move, not once fetched, not a skipped one', () {
    expect(boot(OtaData(status: OtaStatus.available, release: release), wifi: true).read(updateAvailableCardProvider), isNull);
    expect(boot(OtaData(status: OtaStatus.available, release: release), screen: ScreenState.riding).read(updateAvailableCardProvider), isNull);
    expect(boot(OtaData(status: OtaStatus.available, release: release), calm: false).read(updateAvailableCardProvider), isNull);
    expect(boot(OtaData(status: OtaStatus.ready, release: release)).read(updateAvailableCardProvider), isNull);
    expect(boot(OtaData(status: OtaStatus.downloading, release: release)).read(updateAvailableCardProvider), isNull);
    expect(boot(OtaData(status: OtaStatus.available, release: release, skippedBuild: 60000)).read(updateAvailableCardProvider), isNull);
  });

  test('answered, it stays away for three days, then comes back', () {
    final c = boot(OtaData(status: OtaStatus.available, release: release));
    c.read(updateNudgeProvider.notifier).answeredForAvailable('later', 60000);
    expect(c.read(updateAvailableCardProvider), isNull);
    TrustedClock.wall = () => DateTime(2026, 12, 25, 15);
    c.invalidate(updateAvailableCardProvider);
    expect(c.read(updateAvailableCardProvider)?.build, 60000);
  });

  test('a release found in full is offered by this card, not by the one that says it cannot arrive', () {
    final c = boot(OtaData(status: OtaStatus.available, release: release));
    expect(c.read(updateHintCardProvider), isNull);
  });

  test('the size is said in megabytes, or left out when the release does not say it', () {
    expect(updateSizeLead(47003774), '47 MB. ');
    expect(updateSizeLead(0), '');
  });
}
