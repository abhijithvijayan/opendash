import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/models/app_catalog.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/services/mock_platform_service.dart';
import 'package:opendash/services/platform_provider.dart';
import 'package:opendash/state/apps_state.dart';
import 'package:opendash/state/screen_state.dart';
import 'package:opendash/state/settings_state.dart';
import 'package:opendash/state/toast_state.dart';

/// A download that failed says why, on the app's tile until the next try.
void main() {
  late ProviderContainer c;
  late MockPlatformService platform;
  final app = appCatalog.firstWhere((a) => a.id == 'android-auto');

  void setUp_({bool wifi = true}) {
    AnalyticsLogger.instance.resetForTest();
    platform = MockPlatformService();
    c = ProviderContainer(overrides: [platformServiceProvider.overrideWithValue(platform)]);
    addTearDown(c.dispose);
    for (final p in [sessionProvider, toastProvider, appManagerProvider, appFailuresProvider, appLauncherOpenProvider, settingsScreenOpenProvider]) {
      c.listen(p, (_, _) {});
    }
    c.read(vehicleProvider.notifier).setConnected(true);
    c.read(vehicleProvider.notifier).setLocked(false);
    c.read(vehicleProvider.notifier).setWifi(wifi);
  }

  Map<Object?, Object?> refused() => AnalyticsLogger.instance.recent('apps', 'install_refused').last['data']! as Map<Object?, Object?>;
  String? tile() => c.read(appFailuresProvider)[app.id];

  void install(FakeAsync async) {
    c.read(appManagerProvider.notifier).install(app);
    async.elapse(const Duration(seconds: 2));
  }

  test('each reason has its own words', () {
    const texts = {
      'offline': 'No internet. Connect to Wi-Fi and try again.',
      'rate_limited': 'GitHub is busy right now. Try again in an hour.',
      'not_found': 'This app has no download for your scooter right now.',
      'no_space': 'Not enough space on the scooter for this app.',
      'verify': "The file didn't check out, so it wasn't installed.",
      'http_502': 'Download failed. Try again.',
      'other': 'Download failed. Try again.',
    };
    texts.forEach((reason, text) => expect(downloadFailureText(reason, mobileData: false), text, reason: reason));
    expect(downloadFailureText('timeout', mobileData: true), 'The download timed out on mobile data. Try again, or on Wi-Fi.');
    expect(downloadFailureText('timeout', mobileData: false), 'The download timed out. Try again.');
  });

  for (final reason in ['offline', 'rate_limited', 'not_found', 'timeout', 'http_500']) {
    test('a lookup that failed as $reason: nothing downloaded, the tile keeps why', () {
      fakeAsync((async) {
        setUp_();
        platform.releasesFailure = reason;
        install(async);
        expect(platform.downloads, 0);
        expect(c.read(appManagerProvider)[app.id], AppStatus.notInstalled);
        expect(tile(), downloadFailureText(reason, mobileData: false));
        expect(c.read(toastProvider)!.message, 'Android Auto: ${tile()}');
        expect(refused()['reason'], reason);
        expect(refused()['step'], 'release');
        expect(refused()['wifi'], isTrue);
      });
    });
  }

  for (final reason in ['offline', 'timeout', 'http_403', 'no_space']) {
    test('a download that failed as $reason: the tile keeps why', () {
      fakeAsync((async) {
        setUp_();
        platform.downloadFailure = reason;
        install(async);
        // Tried again from the mirror, except for a full disk.
        expect(platform.downloads, reason == 'no_space' ? 1 : 2);
        expect(platform.installs, 0);
        expect(c.read(appManagerProvider)[app.id], AppStatus.notInstalled);
        expect(tile(), downloadFailureText(reason, mobileData: false));
        expect(refused()['reason'], reason);
        expect(refused()['step'], 'download');
      });
    });
  }

  test('GitHub at its hourly limit tells the rider to wait, not to check the connection', () {
    fakeAsync((async) {
      setUp_();
      platform.releasesFailure = 'rate_limited';
      install(async);
      expect(tile(), 'GitHub is busy right now. Try again in an hour.');
    });
  });

  test('a timeout on mobile data points to Wi-Fi', () {
    fakeAsync((async) {
      setUp_(wifi: false);
      platform.releasesFailure = 'timeout';
      install(async);
      expect(tile(), 'The download timed out on mobile data. Try again, or on Wi-Fi.');
      expect(refused()['wifi'], isFalse);
    });
  });

  test('a file that did not check out is verify', () {
    fakeAsync((async) {
      setUp_();
      platform.signerOverride = 'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855';
      install(async);
      expect(platform.installs, 0);
      expect(tile(), "The file didn't check out, so it wasn't installed.");
      expect(refused()['reason'], 'verify');
      expect(refused()['step'], 'signer');
    });
  });

  group('free space', () {
    test('too little for the APK and the installer\'s copy: no_space before a byte is fetched', () {
      fakeAsync((async) {
        setUp_();
        platform.releaseLists[app.releaseUrl] = [
          const Release(version: '4.1.0', title: '4.1.0', prerelease: false, asset: 'a.apk', size: 60000000),
        ];
        platform.freeBytes = 2 * 60000000 + downloadSpaceMargin - 1;
        install(async);
        expect(platform.downloads, 0, reason: 'refused before the download is called');
        expect(tile(), 'Not enough space on the scooter for this app.');
        expect(refused()['reason'], 'no_space');

        platform.freeBytes = 2 * 60000000 + downloadSpaceMargin;
        install(async);
        expect(platform.downloads, 1);
        expect(tile(), isNull);
      });
    });

    test('a size GitHub did not give needs 100 MB free', () {
      fakeAsync((async) {
        setUp_();
        platform.freeBytes = downloadSpaceUnknownSize - 1;
        install(async);
        expect(platform.downloads, 0);
        expect(refused()['reason'], 'no_space');
      });
    });

    test('free space that cannot be read does not stop a download', () {
      fakeAsync((async) {
        setUp_();
        platform.freeBytes = null;
        install(async);
        expect(platform.downloads, 1);
        expect(tile(), isNull);
      });
    });
  });

  test('a new attempt clears the failure; Retry that works installs and leaves none', () {
    fakeAsync((async) {
      setUp_();
      platform.releasesFailure = 'offline';
      install(async);
      expect(tile(), isNotNull);

      platform.releasesFailure = null;
      c.read(appManagerProvider.notifier).install(app);
      expect(tile(), isNull, reason: 'cleared as the new attempt starts');
      async.elapse(const Duration(seconds: 2));
      expect(platform.downloads, 1);
      expect(platform.installs, 1);
      expect(tile(), isNull);
    });
  });

  test('the failure is not kept past this run', () {
    fakeAsync((async) {
      setUp_();
      platform.releasesFailure = 'offline';
      install(async);
      expect(tile(), isNotNull);
      final next = ProviderContainer(overrides: [platformServiceProvider.overrideWithValue(platform)]);
      addTearDown(next.dispose);
      expect(next.read(appFailuresProvider), isEmpty);
    });
  });
}
