import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/constants.dart';
import 'package:opendash/models/app_catalog.dart';
import 'package:opendash/models/catalog_format.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/services/platform_service.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/services/mock_platform_service.dart';
import 'package:opendash/services/platform_provider.dart';
import 'package:opendash/services/prefs_service.dart';
import 'package:opendash/state/apps_state.dart';
import 'package:opendash/state/catalog_state.dart';
import 'package:opendash/state/passcode_gate.dart';
import 'package:opendash/state/presence_hold.dart';
import 'package:opendash/state/prompt_surface.dart';
import 'package:opendash/state/screen_state.dart';
import 'package:opendash/state/settings_state.dart';
import 'package:opendash/state/toast_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late ProviderContainer c;
  late MockPlatformService mockPlatform;

  /// [launchable]: the apps these tests open are installed.
  void setUp_({bool launchable = false, String catalogKey = '', String? bundledJson}) {
    mockPlatform = MockPlatformService();
    if (launchable) {
      for (final a in appCatalog.where((a) => a.downloadable)) {
        mockPlatform.setInstalled(a.package);
      }
    }
    c = ProviderContainer(
      overrides: [
        platformServiceProvider.overrideWithValue(mockPlatform),
        catalogPublicKeyProvider.overrideWithValue(catalogKey),
        if (bundledJson != null) bundledCatalogProvider.overrideWithValue(bundledJson),
      ],
    );
    for (final p in [
      sessionProvider, toastProvider, appManagerProvider, mockAppProvider,
      appLauncherOpenProvider, settingsScreenOpenProvider,
    ]) {
      c.listen(p, (_, _) {});
    }
    c.read(vehicleProvider.notifier).setConnected(true);
    c.read(vehicleProvider.notifier).setLocked(false);
  }

  tearDown(() => c.dispose());

  final autoApp = appCatalog.firstWhere((a) => a.id == 'android-auto');
  // The catalog has no placeholder tile any more; the handling stays.
  final comingSoonApp = const CatalogApp(
    id: 'not-yet',
    name: 'Not Yet',
    package: '',
    description: '',
    releaseUrl: '',
    license: '',
    comingSoon: true,
  );

  group('AppManagerNotifier', () {
    test('initial state has every downloadable app as notInstalled and system apps installed', () {
      setUp_();
      final statuses = c.read(appManagerProvider);
      for (final app in appCatalog) {
        expect(statuses[app.id], app.systemApp ? AppStatus.installed : AppStatus.notInstalled, reason: app.id);
      }
    });

    test('an app a fetched catalogue adds gets a status', () {
      const dir = 'test/fixtures/catalog';
      String fx(String name) => File('$dir/$name').readAsStringSync();
      final bundled = parseCatalog(CatalogStore.bundledJson)!;
      addTearDown(() => CatalogStore.set(mergeCatalog(bundled, bundled)));
      fakeAsync((async) {
        setUp_(catalogKey: fx('test_key.pub.b64').trim());
        async.elapse(const Duration(milliseconds: 100));
        expect(c.read(appManagerProvider), isNot(contains('zzz')));
        mockPlatform.fetchAnswers[kCatalogUrl] = (status: 200, etag: null, body: fx('offered.json'));
        mockPlatform.fetchAnswers['$kCatalogUrl.sig'] = (status: 200, etag: null, body: fx('offered.json.sig'));
        c.read(catalogProvider.notifier).refresh();
        async.elapse(const Duration(milliseconds: 100));
        expect(appCatalog.map((a) => a.id), contains('zzz'));
        expect(c.read(appManagerProvider)['zzz'], AppStatus.notInstalled);
      });
    });

    test('refresh keeps system apps installed without asking the platform', () {
      fakeAsync((async) {
        setUp_();
        c.read(appManagerProvider.notifier).refresh();
        async.elapse(const Duration(milliseconds: 100));
        expect(c.read(appManagerProvider)['stock-dashboard'], AppStatus.installed);
      });
    });

    test('refresh detects installed apps', () {
      fakeAsync((async) {
        setUp_();
        mockPlatform.setInstalled(autoApp.package);
        c.read(appManagerProvider.notifier).refresh();
        async.elapse(const Duration(milliseconds: 100));
        expect(c.read(appManagerProvider)[autoApp.id], AppStatus.installed);
      });
    });

    test('a download counts up to 99 % while it runs, when GitHub gave the size, and is gone once it ends', () {
      fakeAsync((async) {
        setUp_();
        c.listen(appDownloadProgressProvider, (_, _) {});
        mockPlatform.releaseLists[autoApp.releaseUrl] = const [
          Release(version: '2.0', title: '2.0', prerelease: false, asset: 'mock.apk', size: 20000000),
        ];
        mockPlatform.downloadBytes['${autoApp.id}.apk'] = 5000000;
        c.read(appManagerProvider.notifier).install(autoApp);
        async.elapse(const Duration(milliseconds: 600));
        expect(c.read(appManagerProvider)[autoApp.id], AppStatus.downloading);
        expect(c.read(appDownloadProgressProvider)[autoApp.id], 0.25);
        async.elapse(const Duration(seconds: 5));
        expect(c.read(appDownloadProgressProvider), isNot(contains(autoApp.id)));
      });
    });

    test('every byte written still reads 99 %: not done before the file is checked', () {
      fakeAsync((async) {
        setUp_();
        c.listen(appDownloadProgressProvider, (_, _) {});
        mockPlatform.releaseLists[autoApp.releaseUrl] = const [
          Release(version: '2.0', title: '2.0', prerelease: false, asset: 'mock.apk', size: 20000000),
        ];
        mockPlatform.downloadBytes['${autoApp.id}.apk'] = 20000000;
        c.read(appManagerProvider.notifier).install(autoApp);
        async.elapse(const Duration(milliseconds: 600));
        expect(c.read(appDownloadProgressProvider)[autoApp.id], 0.99);
        async.elapse(const Duration(seconds: 5));
      });
    });

    test('no size from GitHub: no share, only Downloading', () {
      fakeAsync((async) {
        setUp_();
        c.listen(appDownloadProgressProvider, (_, _) {});
        c.read(appManagerProvider.notifier).install(autoApp);
        async.elapse(const Duration(milliseconds: 600));
        expect(c.read(appManagerProvider)[autoApp.id], AppStatus.downloading);
        expect(c.read(appDownloadProgressProvider), isEmpty);
        async.elapse(const Duration(seconds: 5));
      });
    });

    test('install flow: downloading -> installing; installed only once the package manager says so', () {
      fakeAsync((async) {
        setUp_();
        final toasts = <String>[];
        c.listen(toastProvider, (_, t) {
          if (t != null) toasts.add(t.message);
        });
        final states = <AppStatus>[];
        c.listen(appManagerProvider, (_, s) {
          final status = s[autoApp.id];
          if (status != null && (states.isEmpty || states.last != status)) {
            states.add(status);
          }
        });
        c.read(appManagerProvider.notifier).install(autoApp);
        async.elapse(const Duration(seconds: 5));
        expect(c.read(appManagerProvider)[autoApp.id], AppStatus.installing, reason: 'the installer is up; not an install yet');
        c.read(appManagerProvider.notifier).onResume();
        async.flushMicrotasks();
        expect(states, containsAllInOrder([AppStatus.queued, AppStatus.downloading, AppStatus.installing, AppStatus.ready]),
            reason: 'back from the installer without installing');
      });
    });

    test('while the installer waits on the rider, the rider counts as present for the idle lock', () {
      fakeAsync((async) {
        setUp_();
        final n = c.read(appManagerProvider.notifier);
        n.install(autoApp);
        async.elapse(const Duration(seconds: 5));
        expect(c.read(presenceHoldProvider), contains('install'));
        n.onResume();
        async.flushMicrotasks();
        expect(c.read(presenceHoldProvider), isEmpty);
      });
    });

    test('OpenDash only inactive because it opened an app: the rider is present until it is back', () {
      fakeAsync((async) {
        setUp_(launchable: true);
        final n = c.read(appManagerProvider.notifier);
        n.onInactive();
        expect(c.read(presenceHoldProvider), isEmpty, reason: 'nothing of ours in front: a system dialog, the shade');
        n.launch(autoApp);
        async.flushMicrotasks();
        n.onInactive();
        expect(c.read(presenceHoldProvider), {'launched'});
        n.onResume();
        async.flushMicrotasks();
        expect(c.read(presenceHoldProvider), isEmpty);
      });
    });

    // 2026-11-30: LocalSend's installer closed after 3.0 s and 1.7 s, the
    // tile went back to "Ready to install" and nothing was said.
    group('back from the installer', () {
      List<Map<Object?, Object?>> results() => [
            for (final e in AnalyticsLogger.instance.recent('apps', 'install_result')) e['data']! as Map,
          ];

      test('not installed: logged, and the rider is told calmly', () {
        fakeAsync((async) {
          AnalyticsLogger.instance.resetForTest();
          AnalyticsLogger.instance.monoOverride = () => async.elapsed.inMicroseconds;
          addTearDown(() => AnalyticsLogger.instance.monoOverride = null);
          setUp_();
          final n = c.read(appManagerProvider.notifier);
          n.install(autoApp);
          async.elapse(const Duration(seconds: 5));
          async.elapse(const Duration(seconds: 3));
          n.onResume();
          async.flushMicrotasks();
          expect(c.read(appManagerProvider)[autoApp.id], AppStatus.ready);
          expect(c.read(toastProvider)!.message, "Android Auto wasn't installed. Try again from Apps");
          expect(c.read(toastProvider)!.type, ToastType.info);
          final r = results().single;
          expect(r['id'], autoApp.id);
          expect(r['installed'], isFalse);
          expect(r['held_ms'], greaterThanOrEqualTo(3000));
        });
      });

      test('installed: logged, and the toast says so', () {
        fakeAsync((async) {
          AnalyticsLogger.instance.resetForTest();
          setUp_();
          final n = c.read(appManagerProvider.notifier);
          n.install(autoApp);
          async.elapse(const Duration(seconds: 5));
          mockPlatform.setInstalled(autoApp.package);
          n.onResume();
          async.flushMicrotasks();
          expect(c.read(toastProvider)!.message, 'Android Auto installed');
          expect(results().single, containsPair('installed', true));
        });
      });

      test('an install asked for while another installer was up opens next, and is logged as the queue going on', () {
        fakeAsync((async) {
          AnalyticsLogger.instance.resetForTest();
          setUp_();
          final weather = appCatalog.firstWhere((a) => a.id == 'weather');
          final localsend = appCatalog.firstWhere((a) => a.id == 'localsend');
          final n = c.read(appManagerProvider.notifier);
          n.install(weather);
          n.install(localsend);
          async.elapse(const Duration(seconds: 10));
          expect(mockPlatform.installs, 1);
          expect(c.read(appManagerProvider)[localsend.id], AppStatus.ready);
          mockPlatform.setInstalled(weather.package);
          n.onResume();
          async.elapse(const Duration(seconds: 1));
          expect(mockPlatform.installs, 2);
          expect(
            [for (final e in AnalyticsLogger.instance.recent('apps', 'install_next')) e['data']],
            [
              {'id': localsend.id, 'queued': true},
            ],
          );
          n.onResume();
          async.flushMicrotasks();
          expect(mockPlatform.installs, 2, reason: 'once: after that only the rider\'s tap opens it');
        });
      });
    });

    group('a catalogue that changes mid-install', () {
      final weather = appCatalog.firstWhere((a) => a.id == 'weather');
      final localsend = appCatalog.firstWhere((a) => a.id == 'localsend');
      final before = appCatalog;
      tearDown(() => CatalogStore.set([for (final a in before.where((a) => a.downloadable)) a]));
      void catalogue(List<CatalogApp> Function(List<CatalogApp> apps) change) =>
          CatalogStore.set(change([for (final a in appCatalog.where((a) => a.downloadable)) a]));

      test('an app dropped while it waited for its installer is let go, and the next one is still offered', () {
        fakeAsync((async) {
          setUp_();
          final n = c.read(appManagerProvider.notifier);
          final maps = appCatalog.firstWhere((a) => a.id == 'maps');
          n.install(weather);
          n.install(localsend);
          n.install(maps);
          async.elapse(const Duration(seconds: 20));
          expect(mockPlatform.installs, 1);
          catalogue((apps) => [for (final a in apps) if (a.id != localsend.id) a]);
          mockPlatform.setInstalled(weather.package);
          n.onResume();
          async.elapse(const Duration(seconds: 1));
          expect(c.read(appManagerProvider), isNot(contains(localsend.id)));
          expect(mockPlatform.deleted, contains('/mock/cache/apks/${localsend.id}.apk'));
          expect(mockPlatform.installs, 2, reason: 'Maps, next in line');
          expect(c.read(appManagerProvider)[maps.id], AppStatus.installing);
        });
      });

      test('an app dropped while its installer was up: the rider is no longer held present for it', () {
        fakeAsync((async) {
          AnalyticsLogger.instance.resetForTest();
          setUp_();
          final n = c.read(appManagerProvider.notifier);
          n.install(weather);
          async.elapse(const Duration(seconds: 5));
          expect(c.read(presenceHoldProvider), contains('install'));
          catalogue((apps) => [for (final a in apps) if (a.id != weather.id) a]);
          n.onResume();
          async.flushMicrotasks();
          expect(c.read(presenceHoldProvider), isEmpty);
          expect(c.read(appManagerProvider), isNot(contains(weather.id)));
          expect(AnalyticsLogger.instance.recent('apps', 'dropped').single['data'], {'id': weather.id});
        });
      });

      test('an app withdrawn while it downloaded never reaches the installer, and its file goes', () {
        fakeAsync((async) {
          setUp_();
          final toasts = <String>[];
          c.listen(toastProvider, (_, t) {
            if (t != null) toasts.add(t.message);
          });
          final n = c.read(appManagerProvider.notifier);
          n.install(weather);
          async.flushMicrotasks();
          expect(c.read(appManagerProvider)[weather.id], AppStatus.downloading);
          catalogue((apps) => [for (final a in apps) a.id == weather.id ? CatalogApp.fromJson({...a.toJson(), 'revoked': true}) : a]);
          async.elapse(const Duration(seconds: 5));
          expect(mockPlatform.installs, 0);
          expect(c.read(appManagerProvider)[weather.id], AppStatus.notInstalled);
          expect(mockPlatform.deleted, ['/mock/cache/apks/${weather.id}.apk']);
          expect(toasts.last, 'Weather can no longer be trusted. Not installing');
        });
      });

      test('an app withdrawn while it waited its turn is not offered when the queue goes on', () {
        fakeAsync((async) {
          setUp_();
          final n = c.read(appManagerProvider.notifier);
          n.install(weather);
          n.install(localsend);
          async.elapse(const Duration(seconds: 20));
          expect(c.read(appManagerProvider)[localsend.id], AppStatus.ready);
          catalogue((apps) => [for (final a in apps) a.id == localsend.id ? CatalogApp.fromJson({...a.toJson(), 'revoked': true}) : a]);
          mockPlatform.setInstalled(weather.package);
          n.onResume();
          async.elapse(const Duration(seconds: 1));
          expect(mockPlatform.installs, 1);
          expect(c.read(appManagerProvider)[localsend.id], AppStatus.notInstalled);
          expect(mockPlatform.deleted, contains('/mock/cache/apks/${localsend.id}.apk'));
        });
      });
    });

    test('a download is deleted once the app is in, and kept while the installer was backed out of', () {
      fakeAsync((async) {
        setUp_();
        final n = c.read(appManagerProvider.notifier);
        n.install(autoApp);
        async.elapse(const Duration(seconds: 5));
        n.onResume();
        async.flushMicrotasks();
        expect(mockPlatform.deleted, isEmpty, reason: 'the tile offers the same file again');
        n.install(autoApp);
        async.elapse(const Duration(seconds: 2));
        mockPlatform.setInstalled(autoApp.package);
        n.onResume();
        async.flushMicrotasks();
        expect(c.read(appManagerProvider)[autoApp.id], AppStatus.installed);
        expect(mockPlatform.deleted, ['/mock/cache/apks/${autoApp.id}.apk']);
      });
    });

    test('a download that is refused is deleted', () {
      fakeAsync((async) {
        setUp_();
        mockPlatform.signerOverride = 'ff';
        c.read(appManagerProvider.notifier).install(autoApp);
        async.elapse(const Duration(seconds: 5));
        expect(c.read(appManagerProvider)[autoApp.id], AppStatus.notInstalled);
        expect(mockPlatform.deleted, ['/mock/cache/apks/${autoApp.id}.apk']);
      });
    });

    test('reopening Apps mid-download keeps the download status; a second tap is ignored', () {
      fakeAsync((async) {
        setUp_();
        final n = c.read(appManagerProvider.notifier);
        n.install(autoApp);
        async.flushMicrotasks();
        expect(c.read(appManagerProvider)[autoApp.id], AppStatus.downloading);
        n.refresh();
        async.flushMicrotasks();
        expect(c.read(appManagerProvider)[autoApp.id], AppStatus.downloading);
        n.install(autoApp);
        async.elapse(const Duration(seconds: 5));
        expect(mockPlatform.downloads, 1, reason: 'one download, not two into the same file');
      });
    });

    test('a download that finishes while riding is kept, and the installer waits for a tap', () {
      fakeAsync((async) {
        setUp_();
        final v = c.read(vehicleProvider.notifier);
        final n = c.read(appManagerProvider.notifier);
        n.install(autoApp);
        v.setSpeed(30);
        async.elapse(const Duration(seconds: 2));
        expect(c.read(appManagerProvider)[autoApp.id], AppStatus.ready);
        expect(c.read(toastProvider)!.message, 'Android Auto is downloaded. Tap Install when parked');
        expect(mockPlatform.installs, 0);
        v.setSpeed(0);
        async.elapse(const Duration(seconds: 30));
        expect(mockPlatform.installs, 0, reason: 'stopping (a traffic light) does not put the installer on the screen');
        n.install(autoApp);
        async.elapse(const Duration(seconds: 3));
        expect(mockPlatform.installs, 1);
        expect(mockPlatform.downloads, 1, reason: 'the same file');
      });
    });

    test('several installs download one at a time, in order; each installer waits for the one before', () {
      fakeAsync((async) {
        setUp_();
        final n = c.read(appManagerProvider.notifier);
        final three = [for (final id in ['browser', 'maps', 'newpipe']) appCatalog.firstWhere((a) => a.id == id)];
        for (final app in three) {
          n.install(app);
        }
        async.flushMicrotasks();
        expect([for (final a in three) c.read(appManagerProvider)[a.id]],
            [AppStatus.downloading, AppStatus.queued, AppStatus.queued]);
        async.elapse(const Duration(seconds: 1));
        expect(mockPlatform.installs, 1, reason: 'the first one finished and the scooter is parked');
        expect(c.read(appManagerProvider)[three[1].id], AppStatus.downloading);
        async.elapse(const Duration(seconds: 10));
        expect(mockPlatform.downloads, 3);
        expect(mockPlatform.installs, 1, reason: 'one installer at a time');
        expect([for (final a in three.skip(1)) c.read(appManagerProvider)[a.id]], [AppStatus.ready, AppStatus.ready]);
        expect(c.read(toastProvider)?.message ?? '', isNot(contains('when parked')),
            reason: 'parked already: they are next in line behind the installer that is up');

        mockPlatform.setInstalled(three[0].package);
        n.onResume();
        async.elapse(const Duration(seconds: 2));
        expect(mockPlatform.installs, 2, reason: 'back from the first installer: the next one is offered');
        mockPlatform.setInstalled(three[1].package);
        n.onResume();
        async.elapse(const Duration(seconds: 2));
        expect(mockPlatform.installs, 3);
      });
    });

    test('Cancel takes a queued app out of the line and stops a download; neither says it failed', () {
      fakeAsync((async) {
        setUp_();
        AnalyticsLogger.instance.resetForTest();
        final n = c.read(appManagerProvider.notifier);
        final browser = appCatalog.firstWhere((a) => a.id == 'browser');
        final maps = appCatalog.firstWhere((a) => a.id == 'maps');
        n.install(autoApp);
        n.install(browser);
        n.install(maps);
        async.flushMicrotasks();
        n.cancel(browser);
        expect(c.read(appManagerProvider)[browser.id], AppStatus.notInstalled);
        n.cancel(autoApp);
        expect(c.read(appManagerProvider)[autoApp.id], AppStatus.notInstalled);
        async.elapse(const Duration(seconds: 5));
        expect(mockPlatform.installs, 1, reason: 'only Maps was left');
        expect(c.read(appManagerProvider)[maps.id], AppStatus.installing);
        expect([c.read(appManagerProvider)[autoApp.id], c.read(appManagerProvider)[browser.id]],
            [AppStatus.notInstalled, AppStatus.notInstalled]);
        expect(AnalyticsLogger.instance.recent('apps', 'install_refused'), isEmpty);
        expect(AnalyticsLogger.instance.recent('apps', 'download_cancelled'), hasLength(2));

        // Cancelled, then wanted after all.
        n.install(browser);
        async.elapse(const Duration(seconds: 5));
        expect(c.read(appManagerProvider)[browser.id], AppStatus.ready, reason: 'downloaded; the Maps installer is still up');
      });
    });

    test('any app left from the island or by setting off keeps a way back on the dashboard; a lock ends it', () {
      fakeAsync((async) {
        setUp_();
        final v = c.read(vehicleProvider.notifier);
        final n = c.read(appManagerProvider.notifier);
        final browser = appCatalog.firstWhere((a) => a.id == 'browser');
        mockPlatform.setInstalled(browser.package);
        c.listen(projectionResumeProvider, (_, _) {});
        n.launch(browser);
        async.elapse(const Duration(seconds: 1));
        expect(c.read(projectionResumeProvider), isNull);
        n.returnFromIsland();
        expect(c.read(projectionResumeProvider), browser);
        v.setVehicleState(VehicleState.ready);
        v.setVehicleState(VehicleState.parked);
        expect(c.read(projectionResumeProvider), browser, reason: 'it is an app for when parked');
        n.resumeProjection();
        async.elapse(const Duration(seconds: 1));
        expect(c.read(projectionResumeProvider), isNull, reason: 'back in the app');
        v.setSpeed(20);
        async.elapse(const Duration(seconds: 3));
        expect(c.read(projectionResumeProvider), browser, reason: 'setting off took the rider out of it');
        v.setSpeed(0);
        v.setLocked(true);
        expect(c.read(projectionResumeProvider), isNull);
      });
    });

    test('Android settings pages and the stock dashboard leave no way-back button', () {
      fakeAsync((async) {
        setUp_();
        final n = c.read(appManagerProvider.notifier);
        c.listen(projectionResumeProvider, (_, _) {});
        n.install(autoApp);
        async.elapse(const Duration(seconds: 3));
        expect(c.read(outsideAppProvider)?.id, 'system-installer');
        n.returnFromIsland();
        expect(c.read(projectionResumeProvider), isNull);
      });
    });

    test('a failed download does not hold up the ones queued behind it', () {
      fakeAsync((async) {
        setUp_();
        final n = c.read(appManagerProvider.notifier);
        final browser = appCatalog.firstWhere((a) => a.id == 'browser');
        mockPlatform.releasesUnreachable = true;
        n.install(autoApp);
        async.flushMicrotasks();
        mockPlatform.releasesUnreachable = false;
        n.install(browser);
        async.elapse(const Duration(seconds: 5));
        expect(c.read(appManagerProvider)[autoApp.id], AppStatus.notInstalled);
        expect(c.read(appManagerProvider)[browser.id], AppStatus.installing);
      });
    });

    test('setting off with the installer up brings the dashboard back; the file is kept', () {
      fakeAsync((async) {
        setUp_();
        final v = c.read(vehicleProvider.notifier);
        final n = c.read(appManagerProvider.notifier);
        n.install(autoApp);
        async.elapse(const Duration(seconds: 3));
        expect(c.read(outsideAppProvider)?.id, 'system-installer');
        v.setSpeed(20);
        async.elapse(const Duration(seconds: 3));
        expect(mockPlatform.broughtToFront, 1);
        n.onResume();
        async.elapse(const Duration(seconds: 2));
        expect(c.read(appManagerProvider)[autoApp.id], AppStatus.ready);
        expect(mockPlatform.installs, 1, reason: 'not offered again by itself while moving');
        // Android finished the install behind the dashboard.
        mockPlatform.setInstalled(autoApp.package);
        async.elapse(const Duration(seconds: 25));
        expect(c.read(appManagerProvider)[autoApp.id], AppStatus.installed);
      });
    });

    test('back from the installer with the app installed: the button flips without reopening Apps', () {
      fakeAsync((async) {
        setUp_();
        final n = c.read(appManagerProvider.notifier);
        n.install(autoApp);
        async.elapse(const Duration(seconds: 3));
        mockPlatform.setInstalled(autoApp.package);
        n.onResume();
        async.flushMicrotasks();
        expect(c.read(appManagerProvider)[autoApp.id], AppStatus.installed);
      });
    });

    test('"Install unknown apps" detour: opens the setting, then installs the same file on return', () {
      fakeAsync((async) {
        setUp_();
        mockPlatform.installAllowed = false;
        final n = c.read(appManagerProvider.notifier);
        n.install(autoApp);
        async.elapse(const Duration(seconds: 3));
        expect(mockPlatform.permissionScreens, 1);
        expect(c.read(outsideAppProvider)?.id, 'system-install-permission', reason: 'the way back from the permission screen');
        expect(mockPlatform.installs, 0);
        expect(c.read(appManagerProvider)[autoApp.id], AppStatus.ready);
        mockPlatform.installAllowed = true;
        n.onResume();
        async.elapse(const Duration(seconds: 2));
        expect(mockPlatform.installs, 1);
        expect(mockPlatform.downloads, 1, reason: 'no second download');
      });
    });

    // Install from the Apps sheet over an app took the rider to the dash,
    // and the installer came up there (owner, 2026-12-12).
    group('an install asked for over another app', () {
      final weather = appCatalog.firstWhere((a) => a.id == 'weather');

      void inWeather(FakeAsync async) {
        setUp_();
        c.listen(ownScreenVisibleProvider, (_, _) {});
        mockPlatform.setInstalled(weather.package);
        c.read(appManagerProvider.notifier).launch(weather);
        async.flushMicrotasks();
        c.read(promptSurfaceVisibleProvider.notifier).screenShown(false);
        async.flushMicrotasks();
        expect(c.read(outsideAppProvider)?.id, weather.id);
      }

      test('opens its installer over that app, and is read once the app is back in front', () {
        fakeAsync((async) {
          AnalyticsLogger.instance.resetForTest();
          inWeather(async);
          final n = c.read(appManagerProvider.notifier);
          n.install(autoApp, overApp: true);
          async.elapse(const Duration(seconds: 3));
          expect(mockPlatform.installs, 1);
          expect(mockPlatform.broughtToFront, 0, reason: 'the dashboard stays where it is');
          expect(c.read(outsideAppProvider)?.id, 'system-installer');
          expect(AnalyticsLogger.instance.recent('apps', 'installer_over').single['data'], {'id': autoApp.id, 'over': weather.id});
          // Installed, the installer goes and Weather is in front again.
          mockPlatform.setInstalled(autoApp.package);
          mockPlatform.frontPackage = weather.package;
          async.elapse(AppManagerNotifier.frontEvery * 3);
          expect(c.read(appManagerProvider)[autoApp.id], AppStatus.installed);
          expect(c.read(outsideAppProvider)?.id, weather.id, reason: 'the island is the app\'s again');
          expect(AnalyticsLogger.instance.recent('apps', 'install_result').single['data'], containsPair('installed', true));
          expect(c.read(presenceHoldProvider), isNot(contains('install')));
        });
      });

      test('asked for from the dash, it still waits for the dash', () {
        fakeAsync((async) {
          inWeather(async);
          c.read(appManagerProvider.notifier).install(autoApp);
          async.elapse(const Duration(seconds: 3));
          expect(mockPlatform.installs, 0);
          expect(c.read(appManagerProvider)[autoApp.id], AppStatus.ready);
        });
      });

      test('the rider gone to another app by the time it downloaded: it waits', () {
        fakeAsync((async) {
          inWeather(async);
          final n = c.read(appManagerProvider.notifier);
          mockPlatform.setInstalled(autoApp.package);
          final other = appCatalog.firstWhere((a) => a.downloadable && a.id != weather.id && a.id != autoApp.id);
          mockPlatform.setInstalled(other.package);
          n.install(appCatalog.firstWhere((a) => a.id == 'carplay'), overApp: true);
          n.launch(other);
          async.elapse(const Duration(seconds: 3));
          expect(mockPlatform.installs, 0);
        });
      });
    });

    test('a second Install tap after a cancelled installer reuses the download', () {
      fakeAsync((async) {
        setUp_();
        final n = c.read(appManagerProvider.notifier);
        n.install(autoApp);
        async.elapse(const Duration(seconds: 3));
        n.onResume();
        async.flushMicrotasks();
        n.install(autoApp);
        async.elapse(const Duration(seconds: 3));
        expect(mockPlatform.downloads, 1);
        expect(mockPlatform.installs, 2);
      });
    });

    group('the way back (no Back / Home on the head unit)', () {
      final settingsApp = appCatalog.firstWhere((a) => a.id == 'android-settings');

      test('opening an app hands it to the island, not the pill; coming back clears it', () {
        fakeAsync((async) {
          setUp_(launchable: true);
          final n = c.read(appManagerProvider.notifier);
          n.launch(autoApp);
          async.flushMicrotasks();
          expect(c.read(mockAppProvider), autoApp);
          expect(c.read(outsideAppProvider), autoApp);
          n.onResume();
          async.flushMicrotasks();
          expect(c.read(outsideAppProvider), isNull);
        });
      });

      test('no overlay permission: asks for it first, opens the app on return', () {
        fakeAsync((async) {
          setUp_(launchable: true);
          mockPlatform.overlayAllowed = false;
          final n = c.read(appManagerProvider.notifier);
          n.launch(autoApp);
          async.flushMicrotasks();
          expect(mockPlatform.overlayScreens, 1);
          expect(c.read(mockAppProvider), isNull, reason: 'not opened without a way back');
          mockPlatform.overlayAllowed = true;
          n.onResume();
          async.flushMicrotasks();
          expect(c.read(mockAppProvider), autoApp);
          expect(c.read(outsideAppProvider), autoApp);
        });
      });

      test('still refused on return: the app stays closed', () {
        fakeAsync((async) {
          setUp_(launchable: true);
          mockPlatform.overlayAllowed = false;
          final n = c.read(appManagerProvider.notifier);
          n.launch(autoApp);
          async.flushMicrotasks();
          n.onResume();
          async.flushMicrotasks();
          expect(c.read(mockAppProvider), isNull);
        });
      });

      test('Android Settings needs the passcode', () {
        fakeAsync((async) {
          setUp_(launchable: true);
          c.listen(passcodeGateProvider, (_, _) {});
          c.read(appManagerProvider.notifier).launch(settingsApp);
          async.flushMicrotasks();
          expect(c.read(passcodeGateProvider).open, isTrue);
          expect(c.read(mockAppProvider), isNull);
          for (final d in [1, 2, 3, 4, 5, 6]) {
            c.read(passcodeGateProvider.notifier).enterDigit(d);
          }
          async.elapse(const Duration(seconds: 1));
          expect(c.read(mockAppProvider), settingsApp);
        });
      });

      test('a red alert brings the dashboard back from Android Auto, once per alert, and offers the way back', () {
        fakeAsync((async) {
          setUp_(launchable: true);
          final n = c.read(appManagerProvider.notifier);
          final v = c.read(vehicleProvider.notifier);
          c.listen(projectionResumeProvider, (_, _) {});
          v.setVehicleState(VehicleState.riding);
          v.setSpeed(30);
          n.launch(autoApp);
          async.flushMicrotasks();
          v.setBattery(8);
          async.flushMicrotasks();
          expect(mockPlatform.broughtToFront, 0, reason: 'low battery is a warning, not an emergency');
          v.setSideStand(true);
          async.flushMicrotasks();
          expect(mockPlatform.broughtToFront, 1);
          expect(c.read(projectionResumeProvider), autoApp);
          v.setSpeed(29);
          async.flushMicrotasks();
          expect(mockPlatform.broughtToFront, 1, reason: 'the same alert does not pull again');

          n.resumeProjection();
          async.flushMicrotasks();
          expect(c.read(mockAppProvider), autoApp, reason: 'back to navigation while riding');
          expect(c.read(projectionResumeProvider), isNull);
          v.setFault(true);
          async.flushMicrotasks();
          expect(mockPlatform.broughtToFront, 2, reason: 'a new red alert does');
        });
      });

      test('the way back clears when the ride is over', () {
        fakeAsync((async) {
          setUp_(launchable: true);
          c.listen(projectionResumeProvider, (_, _) {});
          final v = c.read(vehicleProvider.notifier);
          v.setVehicleState(VehicleState.riding);
          c.read(projectionResumeProvider.notifier).offer(autoApp);
          v.setSpeed(0);
          v.setVehicleState(VehicleState.parked);
          async.flushMicrotasks();
          expect(c.read(projectionResumeProvider), isNull);
        });
      });

      test('moving off brings the dashboard back, except from phone projection', () {
        fakeAsync((async) {
          setUp_(launchable: true);
          c.listen(passcodeGateProvider, (_, _) {});
          final n = c.read(appManagerProvider.notifier);
          final v = c.read(vehicleProvider.notifier);
          n.launch(autoApp);
          async.flushMicrotasks();
          v.setSpeed(20);
          async.flushMicrotasks();
          expect(mockPlatform.broughtToFront, 0, reason: 'Android Auto is for riding');
          v.setSpeed(0);
          n.onResume();
          async.flushMicrotasks();
          n.launch(settingsApp);
          for (final d in [1, 2, 3, 4, 5, 6]) {
            c.read(passcodeGateProvider.notifier).enterDigit(d);
          }
          async.elapse(const Duration(seconds: 1));
          v.setSpeed(20);
          async.flushMicrotasks();
          expect(mockPlatform.broughtToFront, 1);
        });
      });
    });

    group('Maps is for the ride, like phone projection', () {
      final maps = appCatalog.firstWhere((a) => a.id == 'maps');
      final browser = appCatalog.firstWhere((a) => a.id == 'browser');
      List<Map> opened() => [
        for (final e in AnalyticsLogger.instance.recent('apps', 'opened')) e['data']! as Map,
      ];

      test('the catalog says which apps are for the ride: projection always, Maps, nothing else', () {
        expect(
          {for (final a in appCatalog) if (a.usableWhileRiding) a.id},
          {'android-auto', 'carplay', 'maps'},
        );
        expect(maps.projection, isFalse, reason: 'no phone behind it: no music access, no Bluetooth hand-over');
        for (final a in appCatalog) {
          if (a.projection) expect(a.usableWhileRiding, isTrue, reason: a.id);
        }
      });

      test('it opens on the move and the log says it stays; any other app is refused there', () {
        fakeAsync((async) {
          setUp_(launchable: true);
          AnalyticsLogger.instance.resetForTest();
          final n = c.read(appManagerProvider.notifier);
          final v = c.read(vehicleProvider.notifier);
          v.setVehicleState(VehicleState.riding);
          v.setSpeed(30);
          n.launch(browser);
          async.flushMicrotasks();
          expect(c.read(mockAppProvider), isNull);
          expect(c.read(toastProvider)?.message, 'Stop to open Browser');
          n.launch(maps);
          async.flushMicrotasks();
          expect(c.read(mockAppProvider), maps);
          expect(c.read(outsideAppProvider), maps);
          expect(opened().single, {'id': 'maps', 'auto_return': false});
          expect(AnalyticsLogger.instance.recent('apps', 'auto_return'), isEmpty);
          expect(mockPlatform.broughtToFront, 0);
        });
      });

      test('the log says an app that is not for the ride will be brought back', () {
        fakeAsync((async) {
          setUp_(launchable: true);
          AnalyticsLogger.instance.resetForTest();
          c.read(appManagerProvider.notifier).launch(browser);
          async.flushMicrotasks();
          expect(opened().single, {'id': 'browser', 'auto_return': true});
        });
      });

      test('"Back to Maps" reopens it while moving', () {
        fakeAsync((async) {
          setUp_(launchable: true);
          final n = c.read(appManagerProvider.notifier);
          final v = c.read(vehicleProvider.notifier);
          c.listen(projectionResumeProvider, (_, _) {});
          n.launch(maps);
          async.flushMicrotasks();
          v.setVehicleState(VehicleState.riding);
          v.setSpeed(30);
          async.elapse(const Duration(seconds: 3));
          expect(mockPlatform.broughtToFront, 0, reason: 'setting off leaves navigation in front');
          n.returnFromIsland();
          n.onResume();
          async.flushMicrotasks();
          expect(c.read(projectionResumeProvider), maps);
          expect(c.read(mockAppProvider), isNull);
          n.resumeProjection();
          async.flushMicrotasks();
          expect(c.read(mockAppProvider), maps, reason: 'the launch was refused: "Stop to open Maps"');
          expect(c.read(outsideAppProvider), maps);
          expect(c.read(projectionResumeProvider), isNull);
        });
      });

      test('a red alert brings the dashboard back from Maps as from Android Auto, once per alert', () {
        fakeAsync((async) {
          setUp_(launchable: true);
          final n = c.read(appManagerProvider.notifier);
          final v = c.read(vehicleProvider.notifier);
          c.listen(projectionResumeProvider, (_, _) {});
          v.setVehicleState(VehicleState.riding);
          v.setSpeed(30);
          n.launch(maps);
          async.flushMicrotasks();
          v.setBattery(8);
          async.flushMicrotasks();
          expect(mockPlatform.broughtToFront, 0, reason: 'low battery is a warning, not an emergency');
          v.setSideStand(true);
          async.flushMicrotasks();
          expect(mockPlatform.broughtToFront, 1);
          expect(c.read(projectionResumeProvider), maps);
          v.setSpeed(29);
          async.flushMicrotasks();
          expect(mockPlatform.broughtToFront, 1, reason: 'the same alert does not pull again');
          n.resumeProjection();
          async.flushMicrotasks();
          expect(c.read(mockAppProvider), maps, reason: 'back to navigation while riding');
          v.setFault(true);
          async.flushMicrotasks();
          expect(mockPlatform.broughtToFront, 2, reason: 'a new red alert does');
        });
      });

      test('parking keeps the way back to Maps, where it ends the one to phone projection', () {
        fakeAsync((async) {
          setUp_(launchable: true);
          c.listen(projectionResumeProvider, (_, _) {});
          final v = c.read(vehicleProvider.notifier);
          v.setVehicleState(VehicleState.riding);
          c.read(projectionResumeProvider.notifier).offer(maps);
          v.setSpeed(0);
          v.setVehicleState(VehicleState.parked);
          async.flushMicrotasks();
          expect(c.read(projectionResumeProvider), maps);
          v.setLocked(true);
          expect(c.read(projectionResumeProvider), isNull);
        });
      });
    });

    // A rider let the scooter lock with an app open and woke it to that app:
    // no lock screen, no island, no helper row (rider report, 2026-12-12).
    group('locked with an app in front', () {
      void covered() {
        c.listen(ownScreenVisibleProvider, (_, _) {});
        c.read(promptSurfaceVisibleProvider.notifier).screenShown(false);
      }

      test('any app Android names in front brings the lock screen back, once per app', () {
        fakeAsync((async) {
          setUp_();
          covered();
          async.flushMicrotasks();
          c.read(vehicleProvider.notifier).setLocked(true);
          async.flushMicrotasks();
          expect(mockPlatform.broughtToFront, 0, reason: 'no app opened from Apps: nothing for the lock to see');
          // The screen wakes with the app still in front.
          mockPlatform.frontPackage = 'org.example.notes';
          async.elapse(AppManagerNotifier.frontEvery * 3);
          expect(mockPlatform.broughtToFront, 1);
          expect(AnalyticsLogger.instance.recent('apps', 'lock_return').last['data'], {'id': 'other', 'via': 'front'});
          async.elapse(AppManagerNotifier.frontEvery * 5);
          expect(mockPlatform.broughtToFront, 1, reason: 'not again while the dash has not come back');
          // The dash came back; the same app is started over it again.
          c.read(promptSurfaceVisibleProvider.notifier).screenShown(true);
          async.flushMicrotasks();
          c.read(promptSurfaceVisibleProvider.notifier).screenShown(false);
          async.elapse(AppManagerNotifier.frontEvery * 3);
          expect(mockPlatform.broughtToFront, 2);
        });
      });

      test('the stock dashboard and the shade are left alone', () {
        fakeAsync((async) {
          setUp_();
          covered();
          c.read(vehicleProvider.notifier).setLocked(true);
          for (final p in ['com.android.systemui', stockDashboardPackage]) {
            mockPlatform.frontPackage = p;
            async.elapse(AppManagerNotifier.frontEvery * 3);
          }
          expect(mockPlatform.broughtToFront, 0);
        });
      });

      test('unlocked, an app in front stays', () {
        fakeAsync((async) {
          setUp_();
          covered();
          mockPlatform.frontPackage = 'org.example.notes';
          async.elapse(AppManagerNotifier.frontEvery * 3);
          expect(mockPlatform.broughtToFront, 0);
        });
      });
    });

    // The PIN for an app opened from the island over another app was asked
    // behind that app, and waited there (rider report, 2026-12-12).
    test('a passcode asked for where nobody sees it is dropped', () {
      fakeAsync((async) {
        setUp_();
        c.listen(ownScreenVisibleProvider, (_, _) {});
        c.listen(passcodeGateProvider, (_, _) {});
        c.read(promptSurfaceVisibleProvider.notifier).screenShown(false);
        async.flushMicrotasks();
        c.read(passcodeGateProvider.notifier).request(purpose: 'Enter passcode to open Files', onSuccess: () {});
        expect(c.read(passcodeGateProvider).open, isTrue);
        async.elapse(PasscodeGate.unseenFor);
        expect(c.read(passcodeGateProvider).open, isFalse);
        // Brought forward in time, it stays.
        c.read(passcodeGateProvider.notifier).request(purpose: 'Enter passcode to open Files', onSuccess: () {});
        c.read(promptSurfaceVisibleProvider.notifier).screenShown(true);
        async.elapse(PasscodeGate.unseenFor);
        expect(c.read(passcodeGateProvider).open, isTrue);
      });
    });

    test('install of coming-soon app is a no-op', () {
      fakeAsync((async) {
        setUp_();
        c.read(appManagerProvider.notifier).install(comingSoonApp);
        async.elapse(const Duration(seconds: 2));
        expect(c.read(appManagerProvider)[comingSoonApp.id], isNull, reason: 'never downloading or installing');
        expect(mockPlatform.downloads, 0);
      });
    });

    group('installs are held to the developer\'s signing key', () {
      Map<Object?, Object?> verify() =>
          AnalyticsLogger.instance.recent('apps', 'install_verify').single['data']! as Map<Object?, Object?>;
      Map<Object?, Object?> refused() =>
          AnalyticsLogger.instance.recent('apps', 'install_refused').single['data']! as Map<Object?, Object?>;

      test('the newest release is fetched, checked, and handed to the installer', () {
        fakeAsync((async) {
          setUp_();
          AnalyticsLogger.instance.resetForTest();
          mockPlatform.latest[autoApp.releaseUrl] = (version: '4.1.0', asset: 'headunit-4.1.0.apk');
          c.read(appManagerProvider.notifier).install(autoApp);
          async.elapse(const Duration(seconds: 2));
          expect(mockPlatform.downloadedVersions, ['4.1.0'], reason: 'no version is written into the catalog');
          expect(mockPlatform.installs, 1);
          expect(verify(), {'id': 'android-auto', 'version': '4.1.0', 'package': true, 'signer': true});
        });
      });

      test('a download signed by someone else is not installed, and is not kept', () {
        fakeAsync((async) {
          setUp_();
          AnalyticsLogger.instance.resetForTest();
          mockPlatform.signerOverride = 'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855';
          c.read(appManagerProvider.notifier).install(autoApp);
          async.elapse(const Duration(seconds: 2));
          expect(mockPlatform.installs, 0);
          expect(c.read(appManagerProvider)[autoApp.id], AppStatus.notInstalled);
          expect(c.read(toastProvider)!.type, ToastType.error);
          expect(c.read(toastProvider)!.message, "Android Auto: The file didn't check out, so it wasn't installed.");
          expect(verify()['signer'], isFalse);
          expect(refused()['reason'], 'verify');
          expect(refused()['step'], 'signer');

          // The bad file is not kept: the next tap downloads again.
          mockPlatform.signerOverride = null;
          c.read(appManagerProvider.notifier).install(autoApp);
          async.elapse(const Duration(seconds: 2));
          expect(mockPlatform.downloads, 2);
          expect(mockPlatform.installs, 1);
        });
      });

      test('a download that is another package is not installed', () {
        fakeAsync((async) {
          setUp_();
          AnalyticsLogger.instance.resetForTest();
          mockPlatform.apkInfos['/mock/cache/apks/android-auto.apk'] =
              ApkInfo(package: 'com.example.other', versionCode: 1, versionName: '1', signer: autoApp.signer);
          c.read(appManagerProvider.notifier).install(autoApp);
          async.elapse(const Duration(seconds: 2));
          expect(mockPlatform.installs, 0);
          expect(refused()['step'], 'package');
        });
      });

      test('a file that is not an APK is not installed', () {
        fakeAsync((async) {
          setUp_();
          AnalyticsLogger.instance.resetForTest();
          mockPlatform.apkUnreadable = true;
          c.read(appManagerProvider.notifier).install(autoApp);
          async.elapse(const Duration(seconds: 2));
          expect(mockPlatform.installs, 0);
          expect(c.read(appManagerProvider)[autoApp.id], AppStatus.notInstalled);
          expect(refused()['step'], 'unreadable');
        });
      });

      test('with GitHub out of reach nothing is downloaded', () {
        fakeAsync((async) {
          setUp_();
          AnalyticsLogger.instance.resetForTest();
          mockPlatform.releasesUnreachable = true;
          c.read(appManagerProvider.notifier).install(autoApp);
          async.elapse(const Duration(seconds: 2));
          expect(mockPlatform.downloads, 0);
          expect(c.read(appManagerProvider)[autoApp.id], AppStatus.notInstalled);
          expect(refused()['step'], 'release');
          final net = AnalyticsLogger.instance.recent('net', 'check').single['data'] as Map;
          expect(net['auto'], isTrue, reason: 'the log did not say which DNS servers had been asked');
          expect((net['networks'] as List).single['dns'], isNotEmpty);
          c.read(appManagerProvider.notifier).install(autoApp);
          async.elapse(const Duration(seconds: 2));
          expect(AnalyticsLogger.instance.recent('net', 'check'), hasLength(1), reason: 'at most once a minute');
        });
      });

      test('a GitHub that never answers is given up on, and nothing is downloaded', () {
        fakeAsync((async) {
          final platform = _SilentGitHubPlatform();
          final c2 = ProviderContainer(overrides: [platformServiceProvider.overrideWithValue(platform)]);
          addTearDown(c2.dispose);
          for (final p in [sessionProvider, toastProvider, appManagerProvider]) {
            c2.listen(p, (_, _) {});
          }
          c2.read(vehicleProvider.notifier).setLocked(false);
          c2.read(appManagerProvider.notifier).install(autoApp);
          async.elapse(AppManagerNotifier.releaseAnswerWithin + const Duration(seconds: 1));
          expect(c2.read(appManagerProvider)[autoApp.id], AppStatus.downloading, reason: 'the mirror is asked after GitHub');
          expect(platform.releasesVia, [null, kMirrorBase]);
          async.elapse(AppManagerNotifier.mirrorAnswerWithin);
          expect(c2.read(appManagerProvider)[autoApp.id], AppStatus.notInstalled);
          expect(c2.read(toastProvider)!.message, contains('Android Auto: '));
          expect((AnalyticsLogger.instance.recent('apps', 'install_refused').last['data']! as Map)['reason'], 'timeout');
          expect(platform.downloads, 0);
          setUp_();
        });
      });

      test('an entry with no signing key is refused before anything is downloaded', () {
        fakeAsync((async) {
          setUp_();
          AnalyticsLogger.instance.resetForTest();
          const unpinned = CatalogApp(
            id: 'unpinned',
            name: 'Unpinned',
            package: 'com.example.unpinned',
            description: '',
            releaseUrl: 'https://github.com/example/unpinned/releases',
            license: 'MIT',
          );
          expect(unpinned.pinned, isFalse);
          c.read(appManagerProvider.notifier).install(unpinned);
          async.elapse(const Duration(seconds: 2));
          expect(mockPlatform.downloads, 0);
          expect(mockPlatform.installs, 0);
          expect(c.read(toastProvider)!.type, ToastType.warning);
          expect(c.read(toastProvider)!.message, contains('unverified'));
          expect(refused()['reason'], 'unpinned');
        });
      });
    });

    group('hidden, revoked and removed apps stay with riders who have them', () {
      const dir = 'test/fixtures/catalog';
      String fx(String name) => File('$dir/$name').readAsStringSync();
      final bundled = parseCatalog(CatalogStore.bundledJson)!;
      final weather = appCatalog.firstWhere((a) => a.id == 'weather');
      final browser = appCatalog.firstWhere((a) => a.id == 'browser');

      setUp(() async {
        AnalyticsLogger.instance.resetForTest();
        SharedPreferences.setMockInitialValues({});
        await PrefsService.init();
      });
      tearDown(() {
        PrefsService.resetForTest();
        CatalogStore.set(mergeCatalog(bundled, bundled));
      });

      test('deleted entry survives restart for an installed app', () {
        fakeAsync((async) {
          setUp_();
          mockPlatform.setInstalled(weather.package);
          c.read(appManagerProvider.notifier).refresh();
          async.elapse(const Duration(milliseconds: 100));
          expect(PrefsService.getString('${PrefsKeys.appEntry}.weather', ''), jsonEncode(weather.toJson()));
          expect(PrefsService.has('${PrefsKeys.appEntry}.browser'), isFalse, reason: 'only what is installed');
          c.dispose();

          // A new start, where the fetched catalogue no longer has it.
          AnalyticsLogger.instance.monoOverride = () => async.elapsed.inMicroseconds;
          setUp_(catalogKey: fx('test_key.pub.b64').trim());
          mockPlatform.setInstalled(weather.package);
          mockPlatform.fetchAnswers[kCatalogUrl] = (status: 200, etag: null, body: fx('no_weather.json'));
          mockPlatform.fetchAnswers['$kCatalogUrl.sig'] = (status: 200, etag: null, body: fx('no_weather.json.sig'));
          async.elapse(const Duration(seconds: 1));
          final kept = appCatalog.firstWhere((a) => a.id == 'weather');
          expect(kept.hidden, isTrue);
          expect(kept.shownWith(c.read(appManagerProvider)['weather'], build: 0, beta: false), isTrue);

          mockPlatform.releasesAsked.clear();
          async.elapse(const Duration(minutes: 31));
          c.read(appManagerProvider.notifier).refresh();
          async.elapse(const Duration(seconds: 1));
          expect(mockPlatform.releasesAsked, contains(weather.releaseUrl));
        });
      });

      test('revoked: no update check, no install', () {
        final doc = jsonDecode(CatalogStore.bundledJson) as Map<String, Object?>;
        final revokedJson = jsonEncode({
          ...doc,
          'apps': [
            for (final e in (doc['apps']! as List).cast<Map<String, Object?>>())
              e['id'] == 'weather' ? {...e, 'revoked': true} : e,
          ],
        });
        CatalogStore.set(mergeCatalog(parseCatalog(revokedJson)!, bundled));
        fakeAsync((async) {
          setUp_(bundledJson: revokedJson);
          mockPlatform
            ..setInstalled(weather.package)
            ..setInstalled(browser.package);
          c.read(appManagerProvider.notifier).refresh();
          async.elapse(const Duration(seconds: 1));
          expect(appCatalog.firstWhere((a) => a.id == 'weather').revoked, isTrue);
          expect(mockPlatform.releasesAsked, contains(browser.releaseUrl), reason: 'the others are checked');
          expect(mockPlatform.releasesAsked, isNot(contains(weather.releaseUrl)));

          mockPlatform.setInstalled(weather.package, installed: false);
          c.read(appManagerProvider.notifier).refresh();
          async.elapse(const Duration(seconds: 1));
          c.read(appManagerProvider.notifier).install(appCatalog.firstWhere((a) => a.id == 'weather'));
          async.elapse(const Duration(seconds: 2));
          expect(mockPlatform.downloads, 0);
          expect(mockPlatform.releasesAsked, isNot(contains(weather.releaseUrl)));
          final refused = AnalyticsLogger.instance.recent('apps', 'refused').single['data']! as Map;
          expect(refused, {'id': 'weather', 'reason': 'revoked'});
        });
      });

      test('a revoked app is never opened: its Apps tile is shown instead', () {
        final revoked = CatalogApp.fromJson({...weather.toJson(), 'revoked': true});
        fakeAsync((async) {
          setUp_();
          mockPlatform.setInstalled(weather.package);
          c.read(vehicleProvider.notifier).setVehicleState(VehicleState.parked);
          c.read(appManagerProvider.notifier).refresh();
          async.elapse(const Duration(seconds: 1));
          CatalogStore.set([for (final a in appCatalog.where((a) => a.downloadable)) a.id == 'weather' ? revoked : a]);
          // An older copy of the entry, as the island or a way back holds it.
          c.read(appManagerProvider.notifier).launch(weather);
          async.elapse(const Duration(seconds: 1));
          expect(mockPlatform.launched, isEmpty);
          expect(c.read(mockAppProvider), isNull);
          expect(c.read(outsideAppProvider), isNull);
          expect((AnalyticsLogger.instance.recent('apps', 'refused').single['data']! as Map), {'id': 'weather', 'reason': 'revoked'});
          expect(c.read(appLauncherOpenProvider), isTrue);
          expect(c.read(appsFocusProvider), 'weather');
        });
      });

      test('a revoked app is not updated, even with an update found before', () {
        fakeAsync((async) {
          setUp_();
          mockPlatform
            ..setInstalled(weather.package)
            ..installedInfos[weather.package] =
                ApkInfo(package: weather.package, versionCode: 1, versionName: '1.0.0', signer: weather.signer)
            ..latest[weather.releaseUrl] = (version: '2.0.0', asset: 'breezy-weather-v2.0.0_standard.apk');
          c.read(vehicleProvider.notifier).setVehicleState(VehicleState.parked);
          c.read(appManagerProvider.notifier).refresh();
          async.elapse(const Duration(seconds: 1));
          expect(c.read(appManagerProvider)['weather'], AppStatus.updateAvailable);

          final revoked = CatalogApp.fromJson({...weather.toJson(), 'revoked': true});
          CatalogStore.set([for (final a in appCatalog.where((a) => a.downloadable)) a.id == 'weather' ? revoked : a]);
          c.read(appManagerProvider.notifier).update(revoked);
          async.elapse(const Duration(seconds: 2));
          expect(mockPlatform.downloads, 0);
          expect((AnalyticsLogger.instance.recent('apps', 'refused').single['data']! as Map)['reason'], 'revoked');
        });
      });
    });

    test('download failure resets to notInstalled and toasts error', () {
      fakeAsync((async) {
        setUp_();
        final failPlatform = _FailDownloadPlatform();
        final c2 = ProviderContainer(
          overrides: [platformServiceProvider.overrideWithValue(failPlatform)],
        );
        for (final p in [sessionProvider, toastProvider, appManagerProvider, mockAppProvider, appLauncherOpenProvider, settingsScreenOpenProvider]) {
          c2.listen(p, (_, _) {});
        }
        c2.read(vehicleProvider.notifier).setConnected(true);
        c2.read(vehicleProvider.notifier).setLocked(false);

        c2.read(appManagerProvider.notifier).install(autoApp);
        async.elapse(const Duration(seconds: 2));
        expect(c2.read(appManagerProvider)[autoApp.id], AppStatus.notInstalled);
        expect(c2.read(toastProvider)!.message, 'Android Auto: Download failed. Try again.');
        expect(c2.read(toastProvider)!.type, ToastType.error);
        c2.dispose();
      });
    });

    test('install failure resets to notInstalled and toasts error', () {
      fakeAsync((async) {
        setUp_();
        final failPlatform = _FailInstallPlatform();
        final c2 = ProviderContainer(
          overrides: [platformServiceProvider.overrideWithValue(failPlatform)],
        );
        for (final p in [sessionProvider, toastProvider, appManagerProvider, mockAppProvider, appLauncherOpenProvider, settingsScreenOpenProvider]) {
          c2.listen(p, (_, _) {});
        }
        c2.read(vehicleProvider.notifier).setConnected(true);
        c2.read(vehicleProvider.notifier).setLocked(false);

        c2.read(appManagerProvider.notifier).install(autoApp);
        async.elapse(const Duration(seconds: 2));
        expect(c2.read(appManagerProvider)[autoApp.id], AppStatus.notInstalled);
        expect(c2.read(toastProvider)!.message, 'Android Auto: installation failed');
        c2.dispose();
      });
    });

    test('launch coming-soon app shows toast', () {
      fakeAsync((async) {
        setUp_();
        c.read(appManagerProvider.notifier).launch(comingSoonApp);
        async.elapse(const Duration(milliseconds: 100));
        expect(c.read(toastProvider)!.message, 'Coming soon');
      });
    });

    test('mock launch shows placeholder and closes launcher', () {
      fakeAsync((async) {
        setUp_(launchable: true);
        c.read(appLauncherOpenProvider.notifier).open();
        expect(c.read(appLauncherOpenProvider), isTrue);
        c.read(appManagerProvider.notifier).launch(autoApp);
        async.elapse(const Duration(milliseconds: 100));
        expect(c.read(mockAppProvider)?.id, autoApp.id);
        expect(c.read(appLauncherOpenProvider), isFalse);
      });
    });
  });

  group('a catalogue app when GitHub refuses (2026-12-22)', () {
    final square = appCatalog.firstWhere((a) => a.id == 'weather');
    List<Map<Object?, Object?>> events(String evt) =>
        [for (final e in AnalyticsLogger.instance.recent('apps', evt)) e['data']! as Map<Object?, Object?>];

    test('the order: GitHub, then each mirror as OpenDash\'s own updates ask them', () {
      const ip = UpdateSource('https://203.0.113.5/gh', certSha256: 'ab');
      final list = [const UpdateSource(kGitHubApi), const UpdateSource(kMirrorBase), ip];
      final url = square.releaseUrl;
      expect(appReleaseSources(url, list), [null, const UpdateSource(kMirrorBase), ip]);
      expect(appReleaseSources(url, list, bareMobile: true), [ip, null, const UpdateSource(kMirrorBase)],
          reason: 'on bare mobile data the pinned address leads, as for OpenDash\'s own updates');
      expect(appReleaseSources(url, [const UpdateSource(kMirrorBase)]), [null, const UpdateSource(kMirrorBase)],
          reason: 'GitHub itself is asked first even where the catalogue lists only mirrors');
      expect(appReleaseSources('https://codeberg.org/pitzel/ota-shield/releases', list), [null]);
      expect(appReleaseSources('https://archive.mozilla.org/pub/focus/releases', list), [null]);
    });

    test('rate limited: the mirror lists it, the file comes from there, the rider hears nothing of GitHub', () {
      fakeAsync((async) {
        AnalyticsLogger.instance.resetForTest();
        setUp_();
        mockPlatform.releasesFailure = 'rate_limited';
        mockPlatform.answeringMirrors.add(kMirrorBase);
        c.read(appManagerProvider.notifier).install(square);
        async.elapse(const Duration(seconds: 5));
        expect(mockPlatform.releasesVia, [null, kMirrorBase]);
        expect(mockPlatform.downloadedVia, [kMirrorBase]);
        expect(mockPlatform.installs, 1);
        expect(c.read(appFailuresProvider)[square.id], isNull);
        expect(events('release_source'), [
          {'id': 'weather', 'source': 'gh', 'ok': false, 'reason': 'rate_limited'},
          {'id': 'weather', 'source': 'mirror1', 'ok': true},
        ]);
        expect(events('download_source').single, {'id': 'weather', 'source': 'mirror1', 'ok': true});
      });
    });

    test('GitHub gone (an empty list for its 404) is no answer while a mirror still has the project', () {
      fakeAsync((async) {
        AnalyticsLogger.instance.resetForTest();
        setUp_();
        var asked = 0;
        mockPlatform.releaseLists[square.releaseUrl] = const [];
        mockPlatform.onReleases = () {
          if (asked++ == 1) mockPlatform.releaseLists.remove(square.releaseUrl);
        };
        c.read(appManagerProvider.notifier).install(square);
        async.elapse(const Duration(seconds: 5));
        expect(mockPlatform.releasesVia, [null, kMirrorBase]);
        expect(events('release_source').first, {'id': 'weather', 'source': 'gh', 'ok': false, 'reason': 'empty'});
        expect(mockPlatform.installs, 1);
      });
    });

    test('every source refusing: only then is the rider told, with GitHub\'s reason', () {
      fakeAsync((async) {
        AnalyticsLogger.instance.resetForTest();
        setUp_();
        mockPlatform.releasesFailure = 'rate_limited';
        c.read(appManagerProvider.notifier).install(square);
        async.elapse(const Duration(seconds: 5));
        expect(mockPlatform.releasesVia, [null, kMirrorBase]);
        expect(mockPlatform.downloads, 0);
        expect(c.read(appFailuresProvider)[square.id], 'GitHub is busy right now. Try again in an hour.');
      });
    });

    test('GitHub listed it but its file failed: the file comes from the mirror', () {
      fakeAsync((async) {
        AnalyticsLogger.instance.resetForTest();
        setUp_();
        mockPlatform.downloadFailure = 'http_403';
        mockPlatform.answeringMirrors.add(kMirrorBase);
        c.read(appManagerProvider.notifier).install(square);
        async.elapse(const Duration(seconds: 5));
        expect(mockPlatform.downloadedVia, [null, kMirrorBase]);
        expect(mockPlatform.installs, 1);
        expect(events('download_source'), [
          {'id': 'weather', 'source': 'gh', 'ok': false, 'reason': 'http_403'},
          {'id': 'weather', 'source': 'mirror1', 'ok': true},
        ]);
      });
    });

    test('a full disk is not tried again elsewhere', () {
      fakeAsync((async) {
        setUp_();
        mockPlatform.downloadFailure = 'no_space';
        c.read(appManagerProvider.notifier).install(square);
        async.elapse(const Duration(seconds: 5));
        expect(mockPlatform.downloadedVia, [null]);
      });
    });

    test('a project not on GitHub has no mirror', () {
      fakeAsync((async) {
        AnalyticsLogger.instance.resetForTest();
        setUp_();
        mockPlatform.releasesFailure = 'rate_limited';
        c.read(appManagerProvider.notifier).install(appCatalog.firstWhere((a) => !a.releaseUrl.startsWith('https://github.com/') && a.downloadable));
        async.elapse(const Duration(seconds: 5));
        expect(mockPlatform.releasesVia, [null]);
        expect(events('release_source'), isEmpty);
      });
    });
  });
}

class _FailDownloadPlatform extends MockPlatformService {
  @override
  Future<String?> downloadFile(String url, String filename, {String version = '', String asset = '', String? base, String? cert}) async => null;
}

class _SilentGitHubPlatform extends MockPlatformService {
  @override
  Future<List<Release>?> appReleases(String url, {String asset = '', int count = 15, String? base, String? cert}) {
    releasesVia.add(base);
    return Completer<List<Release>?>().future;
  }
}

class _FailInstallPlatform extends MockPlatformService {
  @override
  Future<bool> installApk(String filePath) async => false;
}
