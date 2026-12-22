import 'dart:convert';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/constants.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/services/build_info.dart';
import 'package:opendash/services/mock_platform_service.dart';
import 'package:opendash/services/platform_service.dart';
import 'package:opendash/services/platform_provider.dart';
import 'package:opendash/services/prefs_service.dart';
import 'package:opendash/services/trusted_clock.dart';
import 'package:opendash/state/access_state.dart';
import 'package:opendash/state/apps_state.dart';
import 'package:opendash/state/catalog_state.dart';
import 'package:opendash/models/catalog_format.dart';
import 'package:opendash/state/firmware_state.dart';
import 'package:opendash/state/helper_status.dart';
import 'package:opendash/state/ota_state.dart';
import 'package:opendash/state/passcode_gate.dart';
import 'package:opendash/state/presence_hold.dart';
import 'package:opendash/state/prompt_surface.dart';
import 'package:opendash/state/screen_state.dart';
import 'package:opendash/state/toast_state.dart';
import 'package:opendash/state/usage_ping.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/accepted_terms.dart';

/// OpenDash updating itself, against the mock platform's fake release
/// source: installed build 100, a release of build 120 unless a test says
/// otherwise.
void main() {
  final noon = DateTime(2026, 11, 16, 12);

  setUp(() async {
    AnalyticsLogger.instance.resetForTest();
    SharedPreferences.setMockInitialValues({...acceptedTerms});
    await PrefsService.init();
    TrustedClock.resetForTest();
    BuildInfo.number = 100;
  });
  tearDown(() {
    PrefsService.resetForTest();
    TrustedClock.resetForTest();
    BuildInfo.number = null;
  });

  List<Map<String, Object?>> log(String evt) => [
    for (final e in AnalyticsLogger.instance.recent('selfupdate', evt))
      (e['data'] as Map).cast<String, Object?>(),
  ];

  void run(
    void Function(
      FakeAsync async,
      ProviderContainer c,
      MockPlatformService p,
      OtaNotifier o,
      VehicleNotifier v,
    )
    body, {
    void Function(MockPlatformService p)? before,
    // Off Wi-Fi unless a test says so: on Wi-Fi a release found starts
    // downloading by itself (`autoDownloadHeld`, its own group below).
    bool wifi = false,
    List<Override> overrides = const [],
  }) {
    fakeAsync((async) {
      TrustedClock.wall = () => noon.add(async.elapsed);
      final p = MockPlatformService();
      before?.call(p);
      final c = ProviderContainer(
        overrides: [platformServiceProvider.overrideWithValue(p), ...overrides],
      );
      for (final x in [
        sessionProvider,
        toastProvider,
        appManagerProvider,
        accessProvider,
        firmwareProvider,
        otaProvider,
      ]) {
        c.listen(x, (_, _) {});
      }
      final v = c.read(vehicleProvider.notifier)
        ..setConnected(true)
        ..setVehicleState(VehicleState.parked)
        ..setLocked(false)
        ..setWifi(wifi);
      async.flushMicrotasks();
      body(async, c, p, c.read(otaProvider.notifier), v);
      async.flushMicrotasks();
      c.dispose();
    });
  }

  OtaData s(ProviderContainer c) => c.read(otaProvider);

  /// The release out is the build installed: nothing waits, so the
  /// twenty-hour rule holds.
  void noNewer(MockPlatformService p) => p.release = MockPlatformService.fakeRelease(build: 100);
  String? toast(ProviderContainer c) => c.read(toastProvider)?.message;

  void toReady(FakeAsync async, OtaNotifier o) {
    o.check();
    async.flushMicrotasks();
    o.startDownload();
    async.elapse(const Duration(seconds: 5));
  }

  void passcode(FakeAsync async, ProviderContainer c) {
    expect(c.read(passcodeGateProvider).open, isTrue);
    for (final d in [1, 2, 3, 4, 5, 6]) {
      c.read(passcodeGateProvider.notifier).enterDigit(d);
    }
    async.elapse(const Duration(seconds: 2));
  }

  group('the release check', () {
    test('automatic: not before ten minutes, then once, with no toast', () {
      run((async, c, p, o, v) {
        async.elapse(OtaNotifier.bootDelay - const Duration(seconds: 1));
        expect(p.checks, isEmpty);
        async.elapse(const Duration(seconds: 2));
        expect(p.checks, hasLength(1));
        expect(s(c).status, OtaStatus.available);
        expect(s(c).release!.build, 120);
        expect(toast(c), isNull, reason: 'no popup, no toast');
        expect(log('check').single, {
          'ok': true,
          'status': 200,
          'newer': true,
          'auto': true,
          'beta': false,
          'source': 0,
          'sources': 'builtin',
        });
        expect(log('available').single, {'version': '0.2.0', 'build': 120});
      });
    });

    test('automatic: with nothing newer, not again within twenty hours', () {
      run(before: noNewer, (async, c, p, o, v) {
        async.elapse(OtaNotifier.bootDelay + const Duration(seconds: 1));
        expect(p.checks, hasLength(1));
        expect(s(c).status, OtaStatus.upToDate);
        expect(log('check').single, {
          'ok': true,
          'status': 200,
          'newer': false,
          'auto': true,
          'beta': false,
          'source': 0,
          'sources': 'builtin',
        });
        async.elapse(const Duration(hours: 19));
        expect(p.checks, hasLength(1), reason: 'not within twenty hours');
        expect(log('check').last, containsPair('held', 'recent'));
        expect(
          log('check').where((e) => e['held'] == 'recent'),
          hasLength(1),
          reason: 'said once, not every hour',
        );
        async.elapse(const Duration(hours: 2));
        expect(
          p.checks,
          hasLength(2),
          reason: 'a dashboard that keeps running still looks again',
        );
      });
    });

    // 2026-11-25: the owner's dashboard ran from one update to the next
    // release without a restart and never saw it.
    test('automatic: a failed check is tried again within the hour, not at the next start', () {
      run((async, c, p, o, v) {
        p.checkStatus = 0;
        async.elapse(OtaNotifier.bootDelay + const Duration(seconds: 1));
        expect(p.checks, hasLength(2), reason: 'GitHub, then the mirror');
        p.checkStatus = 200;
        async.elapse(OtaNotifier.autoEvery);
        expect(p.checks, hasLength(3));
        expect(s(c).status, OtaStatus.available);
        expect(toast(c), isNull);
      });
    });

    test('automatic: joining Wi-Fi looks again within a minute, still under the twenty-hour rule', () {
      run((async, c, p, o, v) {
        v.setWifi(false);
        p.checkStatus = 0;
        async.elapse(OtaNotifier.bootDelay + const Duration(seconds: 1));
        expect(p.checks, hasLength(2), reason: 'on mobile data, no answer from either source');
        p.checkStatus = 200;
        v.setWifi(true);
        async.elapse(OtaNotifier.wifiSettle - const Duration(seconds: 1));
        expect(p.checks, hasLength(2));
        async.elapse(const Duration(seconds: 2));
        expect(p.checks, hasLength(3));
        expect(s(c).status, OtaStatus.downloading, reason: 'found on Wi-Fi: it downloads by itself');
        async.elapse(const Duration(seconds: 5));
        v.setWifi(false);
        v.setWifi(true);
        async.elapse(const Duration(minutes: 5));
        expect(p.checks, hasLength(3), reason: 'answered a minute ago');
      });
    });

    test('automatic: joining Wi-Fi sends nothing while riding or with "Only when I ask"', () {
      run((async, c, p, o, v) {
        o.setAuto(false);
        v.setWifi(false);
        v.setWifi(true);
        async.elapse(const Duration(minutes: 5));
        expect(p.checks, isEmpty);
        o.setAuto(true);
        v.setVehicleState(VehicleState.riding);
        v.setWifi(false);
        v.setWifi(true);
        async.elapse(const Duration(minutes: 1));
        expect(p.checks, isEmpty);
      });
    });

    test('automatic: "Check now" restarts the twenty hours', () {
      run(before: noNewer, (async, c, p, o, v) {
        async.elapse(OtaNotifier.bootDelay + const Duration(seconds: 1));
        async.elapse(const Duration(hours: 10));
        o.check();
        async.flushMicrotasks();
        expect(p.checks, hasLength(2));
        async.elapse(const Duration(hours: 19));
        expect(p.checks, hasLength(2));
        async.elapse(const Duration(hours: 2));
        expect(p.checks, hasLength(3));
      });
    });

    test('automatic: not within twenty hours of the last answered check', () {
      run(before: noNewer, (async, c, p, o, v) {
        async.elapse(OtaNotifier.bootDelay + const Duration(seconds: 1));
        expect(p.checks, hasLength(1));
      });
      // The next start, an hour later by the clock: held. A day later: asked.
      for (final (later, asked) in [
        (const Duration(hours: 1), 0),
        (const Duration(hours: 21), 1),
      ]) {
        fakeAsync((async) {
          TrustedClock.wall = () => noon.add(later).add(async.elapsed);
          final p = MockPlatformService();
          noNewer(p);
          final c = ProviderContainer(
            overrides: [platformServiceProvider.overrideWithValue(p)],
          );
          c.listen(otaProvider, (_, _) {});
          c.read(vehicleProvider.notifier).setLocked(false);
          async.elapse(OtaNotifier.bootDelay + const Duration(seconds: 1));
          expect(p.checks, hasLength(asked), reason: '$later');
          c.dispose();
        });
      }
    });

    test('an untrusted clock sends nothing, automatic or asked', () {
      run((async, c, p, o, v) {
        final firmware = DateTime(2024, 9, 3);
        TrustedClock.resetForTest();
        TrustedClock.configure(
          firmwareBuildMs: firmware.millisecondsSinceEpoch,
          elapsedRealtimeMs: 40000,
        );
        TrustedClock.wall = () => firmware.add(const Duration(seconds: 35));
        async.elapse(OtaNotifier.bootDelay + const Duration(seconds: 1));
        o.check();
        async.flushMicrotasks();
        expect(p.checks, isEmpty);
        expect(log('check').every((e) => e['held'] == 'clock'), isTrue);
        async.elapse(const Duration(seconds: 10));
      });
    });

    // The automatic check once went out six minutes into a ride, at a
    // standstill.
    test(
      'never during a ride, a stop at a light included; it waits for the park',
      () {
        run(before: noNewer, (async, c, p, o, v) {
          v.setVehicleState(VehicleState.riding);
          v.setSpeed(30);
          async.elapse(OtaNotifier.bootDelay + const Duration(seconds: 1));
          v.setSpeed(0);
          async.elapse(OtaNotifier.bootDelay * 3);
          expect(p.checks, isEmpty, reason: 'stopped, but not parked');
          expect(
            log('check').single,
            containsPair('held', 'riding'),
            reason: 'said once, not every ten minutes',
          );
          v.setVehicleState(VehicleState.parked);
          async.elapse(OtaNotifier.bootDelay + const Duration(seconds: 30));
          expect(p.checks, hasLength(1));
          async.elapse(const Duration(hours: 3));
          expect(p.checks, hasLength(1));
        });
      },
    );

    test('nothing is Wi-Fi only: the check and the download go out on mobile data too', () {
      run((async, c, p, o, v) {
        v.setWifi(false);
        async.elapse(OtaNotifier.bootDelay + const Duration(seconds: 1));
        expect(p.checks, hasLength(1));
        expect(log('check').single, containsPair('ok', true));
        o.startDownload();
        expect(s(c).status, OtaStatus.downloading);
        async.elapse(const Duration(seconds: 5));
        expect(s(c).status, OtaStatus.ready);
      });
    });

    // The scooter idle-locks with Updates open often (27 times in two
    // riders' logs): the screen closes, the download does not stop.
    test('a lock closes the Updates screen and leaves a running download alone', () {
      run((async, c, p, o, v) {
        async.elapse(OtaNotifier.bootDelay + const Duration(seconds: 1));
        c.read(otaScreenOpenProvider.notifier).open();
        o.startDownload();
        expect(s(c).status, OtaStatus.downloading);
        v.setLocked(true);
        async.flushMicrotasks();
        expect(c.read(otaScreenOpenProvider), isFalse);
        expect(s(c).status, OtaStatus.downloading);
        async.elapse(const Duration(seconds: 5));
        expect(s(c).status, OtaStatus.ready);
      });
    });

    test('"Only when I ask": no automatic check; "Check now" still asks', () {
      run((async, c, p, o, v) {
        o.setAuto(false);
        async.elapse(const Duration(hours: 1));
        expect(p.checks, isEmpty);
        o.check();
        async.flushMicrotasks();
        expect(p.checks, hasLength(1));
        expect(toast(c), 'OpenDash 0.2.0 is available');
        async.elapse(const Duration(seconds: 10));
      });
    });

    for (final status in [0, 403, 429, 500, 404]) {
      test(
        'a failure ($status) is silent, logged, and tried again once an hour',
        () {
          run(before: (p) => p.checkStatus = status, (async, c, p, o, v) {
            async.elapse(OtaNotifier.bootDelay + const Duration(seconds: 1));
            expect(s(c).status, OtaStatus.upToDate);
            expect(toast(c), isNull);
            expect(log('check').single, {
              'ok': false,
              'status': status,
              'newer': false,
              'auto': true,
              'beta': false,
              'source': null,
              'sources': 'builtin',
            });
            expect(p.checkBases, kUpdateSources, reason: 'every source in turn');
            expect(s(c).checkedAtMs, isNull, reason: 'not an answered check');
            async.elapse(const Duration(hours: 5));
            expect(p.checks, hasLength(12), reason: 'once an hour, not more');
            expect(toast(c), isNull);
          });
        },
      );
    }

    test('bad release facts: nothing is offered', () {
      run(
        before: (p) => p.release = {
          ...MockPlatformService.fakeRelease(),
          'release': '{not json',
        },
        (async, c, p, o, v) {
          o.check();
          async.flushMicrotasks();
          expect(s(c).status, OtaStatus.upToDate);
          expect(log('check').single, containsPair('newer', false));
          async.elapse(const Duration(seconds: 10));
        },
      );
    });

    test('newer means a higher build that may install over this one', () {
      for (final (build, minBuild, newer) in [
        (120, 0, true),
        (100, 0, false),
        (90, 0, false),
        (120, 100, true),
        (120, 101, false),
      ]) {
        run(
          before: (p) => p.release = MockPlatformService.fakeRelease(
            build: build,
            minBuild: minBuild,
          ),
          (async, c, p, o, v) {
            o.check();
            async.flushMicrotasks();
            expect(
              s(c).status,
              newer ? OtaStatus.available : OtaStatus.upToDate,
              reason: 'build $build, min $minBuild',
            );
            async.elapse(const Duration(seconds: 10));
          },
        );
      }
    });

    test('the answer is remembered: "not modified" keeps the release that was found', () {
      run((async, c, p, o, v) {
        o.check();
        async.flushMicrotasks();
        expect(jsonDecode(PrefsService.getString(PrefsKeys.updateEtags, '{}')), {kGitHubApi: 'W/"mock"'});
        p.checkStatus = 304;
        o.check();
        async.flushMicrotasks();
        expect(p.checks.last, 'W/"mock"', reason: 'the ETag goes back');
        expect(s(c).status, OtaStatus.available);
        async.elapse(const Duration(seconds: 10));
      });
    });

    // A release held back by its minimum build stayed hidden behind "not
    // modified" after the rider reached that build another way.
    test('an answer read by another build is asked for anew, without its ETag', () {
      run((async, c, p, o, v) {
        o.check();
        async.flushMicrotasks();
        expect(p.checks.last, '');
        PrefsService.setInt(PrefsKeys.updateCheckedBuild, 99);
        o.check();
        async.flushMicrotasks();
        expect(p.checks.last, '', reason: 'the build changed: no ETag goes back');
        o.check();
        async.flushMicrotasks();
        expect(p.checks.last, 'W/"mock"', reason: 'the same build again: it does');
        async.elapse(const Duration(seconds: 10));
      });
    });
  });

  group('the notice', () {
    test('the bell stays until the release is installed or skipped; seeing it is not enough', () {
      run((async, c, p, o, v) {
        c.listen(bellProvider, (_, _) {});
        o.check();
        async.flushMicrotasks();
        expect(c.read(bellProvider), isTrue);
        c.read(otaScreenOpenProvider.notifier).open();
        expect(c.read(bellProvider), isTrue, reason: 'still not installed');
        c.read(otaScreenOpenProvider.notifier).close();
        expect(c.read(bellProvider), isTrue);
        o.skip();
        expect(c.read(bellProvider), isFalse, reason: 'skipped');
        expect(s(c).offered, isFalse);

        p.release = MockPlatformService.fakeRelease(
          build: 130,
          version: '0.3.0',
        );
        o.check();
        async.flushMicrotasks();
        expect(s(c).offered, isTrue);
        expect(
          c.read(bellProvider),
          isTrue,
          reason: 'a newer one than the skipped',
        );
        async.elapse(const Duration(seconds: 10));
      });
    });
  });

  group('download and verify', () {
    test('downloaded, checked on all four counts, ready', () {
      run((async, c, p, o, v) {
        toReady(async, o);
        expect(s(c).status, OtaStatus.ready);
        expect(log('download').single, containsPair('ok', true));
        expect(log('verify').single, {
          'sha': true,
          'pkg': true,
          'build': true,
          'sig': true,
        });
        expect(p.deleted, isEmpty);
      });
    });

    test('cancel stops it and nothing is kept', () {
      run((async, c, p, o, v) {
        o.check();
        async.flushMicrotasks();
        o.startDownload();
        async.elapse(const Duration(seconds: 1));
        expect(s(c).status, OtaStatus.downloading);
        o.cancelDownload();
        expect(s(c).status, OtaStatus.available);
        async.elapse(const Duration(seconds: 5));
        expect(s(c).status, OtaStatus.available);
        expect(p.deleted, [MockPlatformService.updatePath]);
        expect(log('verify'), isEmpty);
      });
    });

    test('a failed download says so and is not installed', () {
      run(before: (p) => p.downloadFails = true, (async, c, p, o, v) {
        toReady(async, o);
        expect(s(c).status, OtaStatus.failed);
        expect(log('download').single, containsPair('ok', false));
        o.retry();
        expect(s(c).status, OtaStatus.available);
      });
    });

    for (final (name, break_, field)
        in <(String, void Function(MockPlatformService), String)>[
          ('a different checksum', (p) => p.downloadedSha = 'beef', 'sha'),
          (
            'another package',
            (p) => p.downloadedPackage = 'com.example.other',
            'pkg',
          ),
          (
            'another build than the release names',
            (p) => p.downloadedBuild = 121,
            'build',
          ),
          (
            'a build that is not newer',
            (p) {
              p.release = MockPlatformService.fakeRelease(build: 120);
              p.downloadedBuild = 100;
            },
            'build',
          ),
          (
            'another signing certificate',
            (p) => p.downloadedSigner = 'bb22',
            'sig',
          ),
        ]) {
      test('$name: the file is deleted and nothing is installed', () {
        run(before: break_, (async, c, p, o, v) {
          toReady(async, o);
          expect(s(c).status, OtaStatus.failed);
          expect(s(c).error, isNotEmpty);
          expect(log('verify').single[field], isFalse);
          expect(p.deleted, [MockPlatformService.updatePath]);
          o.startInstall();
          async.elapse(const Duration(seconds: 2));
          expect(p.selfInstalls, isEmpty);
          expect(c.read(passcodeGateProvider).open, isFalse);
        });
      });
    }
  });

  group('install', () {
    test(
      'parked: passcode, then Android\'s installer, with the record written',
      () {
        run((async, c, p, o, v) {
          toReady(async, o);
          o.startInstall();
          expect(p.selfInstalls, isEmpty, reason: 'the passcode comes first');
          passcode(async, c);
          expect(p.selfInstalls.single, (MockPlatformService.updatePath, 120));
          expect(s(c).status, OtaStatus.installing);
          expect(log('install_start').single, {'from': 100, 'to': 120, 'helper': false, 'link': false});
          expect(p.selfInstallsWithHelper.single, isFalse, reason: 'no helper installed: offered, not brought along');
          expect(p.record, {'from': 100, 'to': 120, 'starts': 0});
          // Nothing closes the screen while Android has it.
          c.read(otaScreenOpenProvider.notifier).open();
          c.read(otaScreenOpenProvider.notifier).close();
          expect(c.read(otaScreenOpenProvider), isTrue);
        });
      },
    );

    for (final (installed, refused, expected) in [(-1, false, false), (6, false, true), (6, true, false)]) {
      test('helper installed $installed, switched off for good $refused: it goes with the update $expected', () {
        if (refused) PrefsService.setBool(PrefsKeys.helperRefused, true);
        run((async, c, p, o, v) {
          c.read(helperStatusProvider.notifier).report({'installed': installed, 'bundled': 7});
          toReady(async, o);
          o.startInstall();
          passcode(async, c);
          expect(p.selfInstallsWithHelper.single, expected);
          expect(log('install_start').single['helper'], expected);
        });
      });
    }

    test('while Android\'s installer has the update the rider counts as present for the idle lock', () {
      run((async, c, p, o, v) {
        toReady(async, o);
        o.startInstall();
        expect(c.read(presenceHoldProvider), isEmpty);
        passcode(async, c);
        expect(c.read(presenceHoldProvider), {'self_update'});
        p.record = {...p.record, 'status': OtaNotifier.installerAborted};
        async.elapse(OtaNotifier.answerEvery + const Duration(seconds: 1));
        expect(s(c).status, OtaStatus.ready);
        expect(c.read(presenceHoldProvider), isEmpty);
      });
    });

    test('"Install apps" is asked for first when it is off, and required', () {
      run(before: (p) => p.installAllowed = false, (async, c, p, o, v) {
        c.read(accessProvider.notifier).done();
        toReady(async, o);
        o.startInstall();
        passcode(async, c);
        expect(p.selfInstalls, isEmpty);
        final request = c.read(accessProvider).request!;
        expect(request.required, {Access.install});
        c.read(accessProvider.notifier).done();
        expect(p.selfInstalls, isEmpty, reason: 'not without it');
        async.elapse(const Duration(seconds: 5));
      });
    });

    for (final (name, make, reason)
        in <
          (String, void Function(ProviderContainer, VehicleNotifier), String)
        >[
          ('locked', (c, v) => v.setLocked(true), 'locked'),
          (
            'out of Park',
            (c, v) => v.setVehicleState(VehicleState.ready),
            'not_parked',
          ),
          ('on a call', (c, v) => v.setCallActive(true), 'call'),
          (
            'behind another app',
            (c, v) => c
                .read(promptSurfaceVisibleProvider.notifier)
                .screenShown(false),
            'background',
          ),
        ]) {
      test('refused while $name', () {
        run((async, c, p, o, v) {
          toReady(async, o);
          make(c, v);
          async.elapse(const Duration(seconds: 1));
          expect(o.installRefusal(), reason);
          o.startInstall();
          async.elapse(const Duration(seconds: 2));
          expect(c.read(passcodeGateProvider).open, isFalse);
          expect(p.selfInstalls, isEmpty);
          expect(log('refused').last, {'reason': reason});
          async.elapse(const Duration(seconds: 10));
        });
      });
    }

    test('refused while moving', () {
      run((async, c, p, o, v) {
        toReady(async, o);
        v.setVehicleState(VehicleState.riding);
        v.setSpeed(12);
        async.elapse(const Duration(seconds: 1));
        o.startInstall();
        expect(p.selfInstalls, isEmpty);
        expect(log('refused').last['reason'], anyOf('moving', 'riding'));
        async.elapse(const Duration(seconds: 30));
      });
    });

    test('setting off while the passcode is typed stops the hand-over', () {
      run((async, c, p, o, v) {
        toReady(async, o);
        o.startInstall();
        v.setVehicleState(VehicleState.ready);
        passcode(async, c);
        expect(p.selfInstalls, isEmpty);
        expect(log('refused').last, {'reason': 'not_parked'});
        async.elapse(const Duration(seconds: 10));
      });
    });

    test('Android refuses the file: said, the record cleared, the running build untouched', () {
      run(before: (p) => p.installError = 'IOException', (async, c, p, o, v) {
        toReady(async, o);
        o.startInstall();
        passcode(async, c);
        expect(s(c).status, OtaStatus.failed);
        expect(log('install_result').single, {
          'status': 'refused',
          'message': 'IOException',
        });
        expect(p.record['to'], 0);
      });
    });

    test(
      'cancelled on Android\'s confirmation: back to "ready", and it says so',
      () {
        run((async, c, p, o, v) {
          toReady(async, o);
          o.startInstall();
          passcode(async, c);
          final screen = c.read(promptSurfaceVisibleProvider.notifier);
          screen.screenShown(false);
          p.record = {
            ...p.record,
            'status': OtaNotifier.installerAborted,
            'message': 'User rejected',
          };
          screen.screenShown(true);
          async.elapse(const Duration(seconds: 1));
          expect(s(c).status, OtaStatus.ready);
          expect(log('install_result').single, {
            'status': 3,
            'message': 'User rejected',
          });
          expect(p.record['to'], 0);
          expect(toast(c), 'Update not installed');
          async.elapse(const Duration(seconds: 10));
        });
      },
    );

    test('an installer that fails before its confirmation ever shows is still heard', () {
      run((async, c, p, o, v) {
        toReady(async, o);
        o.startInstall();
        passcode(async, c);
        expect(s(c).status, OtaStatus.installing);
        p.record = {
          ...p.record,
          'status': 1,
          'message': 'confirm: ActivityNotFoundException',
        };
        async.elapse(OtaNotifier.answerEvery + const Duration(seconds: 1));
        expect(s(c).status, OtaStatus.failed);
        expect(log('install_result').single['status'], 1);
        c.read(otaScreenOpenProvider.notifier).close();
        async.elapse(const Duration(seconds: 10));
      });
    });

    test('any other installer failure: failed, with the reason logged', () {
      run((async, c, p, o, v) {
        toReady(async, o);
        o.startInstall();
        passcode(async, c);
        final screen = c.read(promptSurfaceVisibleProvider.notifier);
        screen.screenShown(false);
        p.record = {
          ...p.record,
          'status': 4,
          'message': 'INSTALL_FAILED_INVALID_APK',
        };
        screen.screenShown(true);
        async.elapse(const Duration(seconds: 1));
        expect(s(c).status, OtaStatus.failed);
        expect(log('install_result').single['status'], 4);
      });
    });
  });

  group('coming back', () {
    test('the new build is running: confirmed after ten stable seconds, the record cleared, a toast', () {
      run(
        before: (p) {
          p.installedBuild = 120;
          p.record = {'from': 100, 'to': 120, 'starts': 1};
        },
        (async, c, p, o, v) {
          expect(s(c).pendingBuild, 120);
          async.elapse(OtaNotifier.confirmAfter - const Duration(seconds: 1));
          expect(log('confirmed'), isEmpty);
          expect(p.record['to'], 120);
          async.elapse(const Duration(seconds: 2));
          expect(log('confirmed').single, {
            'from': 100,
            'to': 120,
            'starts': 1,
          });
          expect(p.record['to'], 0);
          expect(s(c).pendingBuild, 0);
          expect(toast(c), startsWith('Updated to OpenDash'));
          async.elapse(const Duration(seconds: 10));
        },
      );
    });

    test(
      'the old build is still running: not replaced, the record cleared',
      () {
        run(before: (p) => p.record = {'from': 100, 'to': 120, 'starts': 0}, (
          async,
          c,
          p,
          o,
          v,
        ) {
          expect(log('install_result').single, {
            'status': 'not_replaced',
            'message': null,
          });
          expect(p.record['to'], 0);
          expect(s(c).pendingBuild, 0);
          expect(log('confirmed'), isEmpty);
        });
      },
    );

    test('several starts before a stable one are reported', () {
      run(
        before: (p) {
          p.installedBuild = 120;
          p.record = {'from': 100, 'to': 120, 'starts': 3};
        },
        (async, c, p, o, v) {
          expect(log('unconfirmed').single, {'starts': 3});
          async.elapse(OtaNotifier.confirmAfter + const Duration(seconds: 1));
          expect(log('confirmed').single['starts'], 3);
          async.elapse(const Duration(seconds: 10));
        },
      );
    });

    test(
      'a start after the stock-dashboard fallback is folded into the log',
      () {
        run(
          before: (p) {
            p.installedBuild = 120;
            p.record = {
              'from': 100,
              'to': 120,
              'starts': 5,
              'fallback_log': '\n1794837397000 4',
            };
          },
          (async, c, p, o, v) {
            expect(log('fallback_stock').single, {'starts': 5});
            async.elapse(const Duration(seconds: 30));
          },
        );
      },
    );

    test('with nothing pending, nothing is logged', () {
      run((async, c, p, o, v) {
        async.elapse(const Duration(seconds: 30));
        expect(
          log('confirmed') + log('install_result') + log('unconfirmed'),
          isEmpty,
        );
      });
    });

    test('a release found before, that this build now is, is forgotten', () {
      run((async, c, p, o, v) {
        o.check();
        async.flushMicrotasks();
        expect(s(c).status, OtaStatus.available);
        async.elapse(const Duration(seconds: 10));
      });
      BuildInfo.number = 120;
      run(before: (p) => p.installedBuild = 120, (async, c, p, o, v) {
        expect(s(c).status, OtaStatus.upToDate);
        expect(s(c).release, isNull);
      });
    });
  });

  group('riderNotes', () {
    test('the marked part, without the markers or the rest', () {
      expect(riderNotes('<!-- app -->\r\n- One\r\n- Two\r\n<!-- /app -->\r\n\n---\n## Detail\n- More'), '• One\n• Two');
      expect(riderNotes('<!--app-->A<!--  /app  -->B'), 'A');
      expect(riderNotes('Summary.\n- One\n<!-- /app -->\n## Detail'), 'Summary.\n• One');
    });

    test('without markers, nothing: GitHub\'s generated notes are not for riders', () {
      const generated = "## What's Changed\n* fix(x): a thing by @someone in https://github.com/o/r/pull/1\n\n"
          '**Full Changelog**: https://github.com/o/r/compare/v0.4.0...v0.5.0-beta.1';
      expect(riderNotes(generated), '', reason: 'shown as raw markdown on 2026-12-01');
      expect(riderNotes('Plain notes.\n<!-- for us -->\n- a'), '');
      expect(riderNotes(''), '');
    });

    test('markdown in the marked part reads as plain text', () {
      expect(
        riderNotes('<!-- app -->\n## New\n\n* **Hotspot** key: see [the guide](https://x.invalid)\n- `Memory` tab\n\n---\n<!-- /app -->'),
        'New\n\n• Hotspot key: see the guide\n• Memory tab',
      );
      expect(riderNotes('<!-- app -->NEW  Low battery: tap Got it.\n\nFIXED  Island.<!-- /app -->'),
          'NEW  Low battery: tap Got it.\n\nFIXED  Island.', reason: 'plain text passes as it is');
    });

    test('capped', () {
      final long = 'x' * (riderNotesCap + 500);
      expect(riderNotes('<!-- app -->$long<!-- /app -->'), hasLength(riderNotesCap));
    });

    test('a GitHub check keeps only the marked part', () {
      final r = OtaRelease.fromCheck({
        'release': jsonEncode({'version': '0.4.0', 'build': 40000, 'sha256': 'c0ffee'}),
        'apk_url': 'https://example.invalid/a.apk',
        'notes': 'Summary.\n<!-- app -->Short.<!-- /app -->\n## Long',
      });
      expect(r!.notes, 'Short.');
    });
  });

  group('sent from the phone', () {
    String copyOf(int build) => MockPlatformService.incomingCopyPathFor(build);
    const copy = '/cache/apks/opendash-incoming-130.apk';
    String sent({
      int build = 130,
      String sha = 'c0ffee',
      String version = '0.3.0',
      bool manual = false,
      String notes = '<!-- app -->Sent from the phone.<!-- /app -->\n## What\'s Changed',
    }) => jsonEncode({
      'version': version,
      'build': build,
      'apk': 'opendash-$version.apk',
      'sha256': sha,
      'notes': notes,
      'published': '2026-11-30',
      if (manual) 'manual': true,
    });
    void stage(
      MockPlatformService p, {
      int build = 130,
      String sha = 'c0ffee',
      String signer = MockPlatformService.ownSigner,
      bool manual = false,
      String version = '0.3.0',
      String notes = '<!-- app -->Sent from the phone.<!-- /app -->\n## What\'s Changed',
    }) {
      p.incoming = sent(
        build: build,
        sha: sha,
        manual: manual,
        version: version,
        notes: notes,
      );
      p.apkInfos[copyOf(build)] = ApkInfo(
        package: MockPlatformService.ownPackage,
        versionCode: build,
        versionName: version,
        signer: signer,
      );
    }

    Map<String, Object?> published(MockPlatformService p) =>
        (jsonDecode(p.published.last) as Map).cast<String, Object?>();

    test('tells the phone whether it may send updates by itself', () {
      run((async, c, p, o, v) {
        // This file leaves the app: exactly these keys, and no others.
        final first = published(p);
        final usage = first.remove('usage') as Map;
        // Not secret: the phone derives the pair's rating id from it and
        // its own secret.
        expect(first.remove('ratingKey'), matches(RegExp(r'^[0-9a-f]{64}$')));
        expect(first, {
          'v': 1,
          'auto': true,
          'installed': 100,
          'skipped': 0,
          'beta': false,
          'themeReceipts': 1,
          'themeRatings': 2,
          'localPacks': <String, Object?>{},
        });
        expect(usage.keys.toSet(), {'enabled', 'counted', 'url', 'payload', 'wcode_week'});
        expect(usage, containsPair('enabled', true));
        expect(usage, containsPair('counted', false));
        expect(usage, containsPair('url', usagePingUrl));
        expect((usage['payload'] as Map).keys.toSet(), {
          'v',
          'week',
          'new',
          'app',
          'build',
          'gen',
          'model',
          'moveos',
          'stock',
          'android',
          'theme',
          'upd_src',
          'wcode',
          ...hardwareKeys,
          ...storageKeys,
          ...protectionKeys,
        });
        o.setAuto(false);
        expect(published(p)['auto'], false);
        o.check();
        async.flushMicrotasks();
        o.skip();
        expect(published(p)['skipped'], 120);
        async.elapse(const Duration(seconds: 10));
      });
    });

    test('tells the phone the install is counted as soon as it is', () {
      run((async, c, p, o, v) {
        expect((published(p)['usage'] as Map)['counted'], isFalse);
        final before = p.published.length;
        c.read(usageCountedProvider.notifier).mark();
        async.flushMicrotasks();
        expect(p.published, hasLength(before + 1));
        expect((published(p)['usage'] as Map)['counted'], isTrue);
        async.elapse(const Duration(seconds: 10));
      });
    });

    test('the phone sends the whole text; the screen shows its marked part', () {
      run(
        before: (p) => stage(p, notes: '<!-- app -->\nShort.\n<!-- /app -->\n\n## Long\n\n- detail'),
        (async, c, p, o, v) {
          expect(s(c).release!.notes, 'Short.');
          async.elapse(const Duration(seconds: 10));
        },
      );
    });

    test(
      'a good update from the phone is ready to install, marked as sent from it, with no toast: its card says it',
      () {
        run(before: (p) => stage(p), (async, c, p, o, v) {
          expect(s(c).status, OtaStatus.ready);
          expect(s(c).release!.build, 130);
          expect(s(c).release!.notes, 'Sent from the phone.');
          expect(s(c).bell, isTrue);
          expect(s(c).fromPhone, isTrue);
          expect(toast(c), isNull);
          expect(p.incomingCleared, 0, reason: 'kept until it is installed');
          async.elapse(OtaNotifier.incomingEvery * 3);
          expect(
            p.incomingCopies,
            1,
            reason: 'not copied again while it is ready',
          );
          expect(
            log('incoming').where((e) => e['result'] == 'ready'),
            hasLength(1),
          );
        });
      },
    );

    test('survives a restart, still from the phone', () {
      run(before: (p) => stage(p), (async, c, p, o, v) {
        expect(s(c).status, OtaStatus.ready);
        async.elapse(const Duration(seconds: 10));
      });
      run(before: (p) => stage(p), (async, c, p, o, v) {
        expect(s(c).status, OtaStatus.ready);
        expect(s(c).fromPhone, isTrue);
      });
    });

    test('one this dashboard downloads itself is not from the phone', () {
      run((async, c, p, o, v) {
        toReady(async, o);
        expect(s(c).status, OtaStatus.ready);
        expect(s(c).fromPhone, isFalse);
      });
    });

    test('a bad push leaves the update state alone', () {
      for (final bad in [
        (sha: 'deadbeef', signer: MockPlatformService.ownSigner),
        (sha: 'c0ffee', signer: 'zz99'),
      ]) {
        run((async, c, p, o, v) {
          o.check();
          async.flushMicrotasks();
          expect(s(c).status, OtaStatus.available);
          stage(p, sha: bad.sha, signer: bad.signer);
          async.elapse(OtaNotifier.incomingEvery + const Duration(seconds: 1));
          expect(s(c).status, OtaStatus.available);
          expect(s(c).release!.build, 120);
          expect(p.incomingCleared, 1);
          expect(p.deleted, contains(copy));
          expect(log('incoming').last['result'], 'rejected');
          expect(toast(c), isNull);
        });
      }
    });

    test('no release file, nothing happens', () {
      run((async, c, p, o, v) {
        async.elapse(OtaNotifier.incomingEvery + const Duration(seconds: 1));
        expect(p.incomingCopies, 0);
        expect(p.incomingCleared, 0);
        expect(s(c).status, OtaStatus.upToDate);
      });
    });

    test('an update that is not newer than this build is cleared', () {
      run(before: (p) => stage(p, build: 100), (async, c, p, o, v) {
        expect(p.incomingCleared, 1);
        expect(p.incomingCopies, 0);
        expect(s(c).status, OtaStatus.upToDate);
        expect(log('incoming').single['result'], 'obsolete');
      });
    });

    test('no pickup while downloading', () {
      run((async, c, p, o, v) {
        o.check();
        async.flushMicrotasks();
        o.startDownload();
        stage(p);
        o.checkIncoming();
        async.flushMicrotasks();
        expect(p.incomingCopies, 0);
        expect(s(c).status, OtaStatus.downloading);
        async.elapse(const Duration(seconds: 5));
      });
    });

    test('sending a version skipped on the dashboard by hand un-skips it', () {
      run((async, c, p, o, v) {
        o.check();
        async.flushMicrotasks();
        o.skip();
        stage(p, build: 120, manual: true);
        async.elapse(OtaNotifier.incomingEvery + const Duration(seconds: 1));
        expect(s(c).status, OtaStatus.ready);
        expect(s(c).skippedBuild, 0);
        expect(s(c).offered, isTrue);
      });
    });

    test(
      'a version skipped on the dashboard and sent by itself stays skipped',
      () {
        run((async, c, p, o, v) {
          o.check();
          async.flushMicrotasks();
          o.skip();
          stage(p, build: 120);
          async.elapse(OtaNotifier.incomingEvery + const Duration(seconds: 1));
          expect(s(c).status, OtaStatus.available);
          expect(s(c).skippedBuild, 120);
          expect(p.incomingCleared, 1);
        });
      },
    );

    test(
      'a newer update from the phone that fails leaves the ready one intact',
      () {
        run(before: (p) => stage(p), (async, c, p, o, v) {
          expect(s(c).status, OtaStatus.ready);
          stage(p, build: 140, sha: 'deadbeef');
          async.elapse(OtaNotifier.incomingEvery + const Duration(seconds: 1));
          expect(s(c).status, OtaStatus.ready);
          expect(s(c).release!.build, 130);
          expect(
            p.deleted,
            isNot(contains(copyOf(130))),
            reason: 'the ready file is not the one thrown away',
          );
          expect(p.deleted, contains(copyOf(140)));
        });
      },
    );

    test(
      'a newer update from the phone that passes replaces the ready one',
      () {
        run(before: (p) => stage(p), (async, c, p, o, v) {
          stage(p, build: 140, version: '0.4.0');
          async.elapse(OtaNotifier.incomingEvery + const Duration(seconds: 1));
          expect(s(c).status, OtaStatus.ready);
          expect(s(c).release!.build, 140);
          expect(p.deleted, contains(copyOf(130)));
          o.startInstall();
          passcode(async, c);
          expect(p.selfInstalls.last.$1, copyOf(140));
        });
      },
    );

    test(
      'an older update from the phone does not push out a newer release',
      () {
        run((async, c, p, o, v) {
          p.release = MockPlatformService.fakeRelease(
            build: 150,
            version: '0.5.0',
          );
          o.check();
          async.flushMicrotasks();
          stage(p, build: 130);
          async.elapse(OtaNotifier.incomingEvery + const Duration(seconds: 1));
          expect(s(c).status, OtaStatus.available);
          expect(s(c).release!.build, 150);
          expect(p.incomingCopies, 0);
          expect(p.incomingCleared, 1);
        });
      },
    );

    test('after Android refused it, the same update is not copied in again and again', () {
      run(before: (p) => stage(p), (async, c, p, o, v) {
        p.installError = 'refused';
        o.startInstall();
        passcode(async, c);
        expect(s(c).status, OtaStatus.failed);
        async.elapse(OtaNotifier.incomingEvery * 4);
        expect(p.incomingCopies, 1);
        expect(s(c).status, OtaStatus.failed);
      });
    });
  });

  group('the beta channel', () {
    Map<String, Object?> rel(String version, int build, {bool pre = false, int minBuild = 0}) =>
        MockPlatformService.fakeRelease(version: version, build: build, prerelease: pre, minBuild: minBuild);
    OtaRelease r(String version, int build, {bool pre = false, int minBuild = 0}) => OtaRelease(
          version: version,
          build: build,
          sha256: 'c0ffee',
          apkUrl: 'https://example.invalid/$version.apk',
          minBuild: minBuild,
          prerelease: pre,
        );
    List<Map<String, Object?>> channelLog() => [
          for (final e in AnalyticsLogger.instance.recent('selfupdate', 'channel'))
            (e['data'] as Map).cast<String, Object?>(),
        ];
    List<Map<String, Object?>> handoffLog() => [
          for (final e in AnalyticsLogger.instance.recent('selfupdate', 'channel_handoff'))
            (e['data'] as Map).cast<String, Object?>(),
        ];

    test('stable takes only full releases; beta the newest build of all', () {
      final all = [r('0.4.0-beta.2', 132, pre: true), r('0.3.0', 120), r('0.4.0-beta.1', 131, pre: true)];
      expect(OtaNotifier.newest(all, beta: false, installed: 100)?.version, '0.3.0');
      expect(OtaNotifier.newest(all, beta: true, installed: 100)?.version, '0.4.0-beta.2');
      // A stable newer than every beta reaches a beta rider too.
      final later = [r('0.4.0', 140), r('0.4.0-beta.2', 132, pre: true)];
      expect(OtaNotifier.newest(later, beta: true, installed: 132)?.version, '0.4.0');
      // Nothing at or below the installed build, and min_build holds.
      expect(OtaNotifier.newest(all, beta: true, installed: 132), isNull);
      expect(OtaNotifier.newest([r('0.4.0-beta.3', 133, pre: true, minBuild: 132)], beta: true, installed: 131), isNull);
      expect(OtaNotifier.newest(all, beta: false, installed: 120), isNull);
    });

    test('off by default: the check asks for full releases and a pre-release is never offered', () {
      run(before: (p) => p.release = rel('0.4.0-beta.1', 130, pre: true), (async, c, p, o, v) {
        expect(s(c).beta, isFalse);
        o.check();
        async.flushMicrotasks();
        expect(p.checkBeta.single, isFalse);
        expect(s(c).status, OtaStatus.upToDate);
        async.elapse(const Duration(seconds: 10));
      });
    });

    test('on: remembered, logged, and the check offers the newest of betas and stables', () {
      run(
        before: (p) => p.releases = [rel('0.4.0-beta.1', 130, pre: true), rel('0.3.0', 120)],
        (async, c, p, o, v) {
          o.check();
          async.flushMicrotasks();
          expect(s(c).release!.build, 120);
          o.setBeta(true);
          expect(s(c).beta, isTrue);
          expect(PrefsService.getBool(PrefsKeys.updateBeta, false), isTrue);
          expect(channelLog().single, {'beta': true, 'from': 'settings'});
          expect(PrefsService.getString(PrefsKeys.updateEtags, ''), '', reason: 'the other list answered that ETag');
          o.check();
          async.flushMicrotasks();
          expect(p.checkBeta.last, isTrue);
          expect(p.checks.last, isEmpty);
          expect(s(c).status, OtaStatus.available);
          expect(s(c).release!.version, '0.4.0-beta.1');
          expect(s(c).release!.prerelease, isTrue);
          expect(log('check').last, containsPair('beta', true));
          expect(log('available').last, {'version': '0.4.0-beta.1', 'build': 130});
          async.elapse(const Duration(seconds: 10));
        },
      );
    });

    // 2026-12-14: a rider went beta.5 -> beta.6 -> beta.7 ... while newer
    // betas were out. An offer was kept up to 20 h, and after installing it
    // the twenty-hour rule still counted from the check the old build made.
    group('staying on the newest', () {
      List<Map<String, Object?>> top(int newest, {Set<int> unread = const {}}) => [
            for (var n = newest; n > newest - 5; n--)
              {
                ...rel('0.6.0-beta.$n', 59950 + n, pre: true),
                if (unread.contains(n)) ...{'release': null, 'release_failed': true},
              },
          ];
      final checkedAt = noon.subtract(const Duration(hours: 2)).millisecondsSinceEpoch;

      test('a newly installed build looks at the next automatic check, not 20 h after the old build looked', () {
        PrefsService.setBool(PrefsKeys.updateBeta, true);
        PrefsService.setInt(PrefsKeys.updateCheckedAt, checkedAt);
        PrefsService.setInt(PrefsKeys.updateCheckedBuild, 59955);
        run(
          before: (p) => p
            ..installedBuild = 59956
            ..releases = top(12),
          (async, c, p, o, v) {
            async.elapse(OtaNotifier.bootDelay + const Duration(seconds: 1));
            expect(p.checks, hasLength(1));
            expect(s(c).release!.version, '0.6.0-beta.12');
            expect(PrefsService.getInt(PrefsKeys.updateCheckedBuild, 0), 59956);
          },
        );
      });

      test('a build that never recorded which build looked (one before this rule) looks too', () {
        PrefsService.setBool(PrefsKeys.updateBeta, true);
        PrefsService.setInt(PrefsKeys.updateCheckedAt, checkedAt);
        run(
          before: (p) => p
            ..installedBuild = 59956
            ..releases = top(12),
          (async, c, p, o, v) {
            async.elapse(OtaNotifier.bootDelay + const Duration(seconds: 1));
            expect(p.checks, hasLength(1));
          },
        );
      });

      test('the same build that looked lately waits for the twenty-hour rule', () {
        PrefsService.setBool(PrefsKeys.updateBeta, true);
        PrefsService.setInt(PrefsKeys.updateCheckedAt, checkedAt);
        PrefsService.setInt(PrefsKeys.updateCheckedBuild, 59956);
        run(
          before: (p) => p
            ..installedBuild = 59956
            ..releases = top(12),
          (async, c, p, o, v) {
            async.elapse(OtaNotifier.bootDelay + const Duration(seconds: 1));
            expect(p.checks, isEmpty);
            expect(log('check').last, containsPair('held', 'recent'));
          },
        );
      });

      test('while an update waits, each hourly look asks, so a newer release replaces it', () {
        PrefsService.setBool(PrefsKeys.updateBeta, true);
        run(
          before: (p) => p
            ..installedBuild = 59955
            ..releases = top(6),
          (async, c, p, o, v) {
            async.elapse(OtaNotifier.bootDelay + const Duration(seconds: 1));
            expect(s(c).release!.version, '0.6.0-beta.6');
            p.releases = top(9);
            async.elapse(OtaNotifier.autoEvery);
            expect(p.checks, hasLength(2));
            expect(s(c).release!.version, '0.6.0-beta.9');
            expect(p.checks.last, 'W/"mock-list"', reason: 'asked with the ETag: a "not modified" costs GitHub nothing');
          },
        );
      });

      test('with nothing waiting, the hourly look keeps to the twenty-hour rule', () {
        PrefsService.setBool(PrefsKeys.updateBeta, true);
        run(
          before: (p) => p
            ..installedBuild = 59960
            ..releases = top(10),
          (async, c, p, o, v) {
            async.elapse(OtaNotifier.bootDelay + const Duration(seconds: 1));
            expect(s(c).status, OtaStatus.upToDate);
            async.elapse(OtaNotifier.autoEvery * 5);
            expect(p.checks, hasLength(1));
          },
        );
      });

      test('a newer release that cannot be read: a waiting older offer moves up to the newest read, and the next look asks again', () {
        PrefsService.setBool(PrefsKeys.updateBeta, true);
        run(
          before: (p) => p
            ..installedBuild = 59955
            ..releases = top(6),
          (async, c, p, o, v) {
            async.elapse(OtaNotifier.bootDelay + const Duration(seconds: 1));
            expect(s(c).release!.version, '0.6.0-beta.6');
            final at = s(c).checkedAtMs;
            p.releases = top(22, unread: {22});
            o.check();
            async.flushMicrotasks();
            expect(s(c).release!.version, '0.6.0-beta.21', reason: 'never kept at beta.6 while beta.21 reads');
            expect(log('incomplete').last, {'unread': '0.6.0-beta.22', 'beta': true});
            expect(s(c).checkedAtMs, at, reason: 'an incomplete answer is not a check the twenty-hour rule counts');
            p.releases = top(22);
            async.elapse(OtaNotifier.autoEvery);
            expect(s(c).release!.version, '0.6.0-beta.22');
            async.elapse(const Duration(seconds: 10));
          },
        );
      });

      test('with nothing offered, a look that could not read the newest offers nothing and asks again within the hour', () {
        PrefsService.setBool(PrefsKeys.updateBeta, true);
        run(
          before: (p) => p
            ..installedBuild = 59955
            ..releases = top(22, unread: {22}),
          (async, c, p, o, v) {
            async.elapse(OtaNotifier.bootDelay + const Duration(seconds: 1));
            expect(s(c).status, OtaStatus.upToDate);
            p.releases = top(22);
            async.elapse(OtaNotifier.autoEvery);
            expect(p.checks, hasLength(2));
            expect(s(c).release!.version, '0.6.0-beta.22');
          },
        );
      });
    });

    // 2026-12-01 on the owner's scooter: beta.3's facts timed out, beta.2 was
    // offered, the ETag of that answer was kept and a "not modified" held it.
    test('a newer release whose facts could not be read: nothing older is offered, and the ETag is not kept', () {
      PrefsService.setBool(PrefsKeys.updateBeta, true);
      run(
        before: (p) => p
          ..installedBuild = 901
          ..releases = [
            {...rel('0.9.0-beta.3', 903, pre: true), 'release': null, 'release_failed': true},
            rel('0.9.0-beta.2', 902, pre: true),
          ],
        (async, c, p, o, v) {
          o.check();
          async.flushMicrotasks();
          expect(s(c).status, OtaStatus.upToDate, reason: 'beta.2 is not offered in beta.3\'s place');
          expect(PrefsService.getString(PrefsKeys.updateEtags, ''), '', reason: 'the next check reads everything again');
          expect(log('incomplete').single, {'unread': '0.9.0-beta.3', 'beta': true});
          expect(toast(c), "Couldn't read OpenDash 0.9.0-beta.3. Try again soon");
          p.releases = [rel('0.9.0-beta.3', 903, pre: true), rel('0.9.0-beta.2', 902, pre: true)];
          o.check();
          async.flushMicrotasks();
          expect(s(c).release!.version, '0.9.0-beta.3');
          async.elapse(const Duration(seconds: 10));
        },
      );
    });

    test('an unreadable release older than what was read changes nothing', () {
      PrefsService.setBool(PrefsKeys.updateBeta, true);
      run(
        before: (p) => p
          ..installedBuild = 901
          ..releases = [
            rel('0.9.0-beta.3', 903, pre: true),
            {...rel('0.9.0-beta.2', 902, pre: true), 'release': null, 'release_failed': true},
          ],
        (async, c, p, o, v) {
          o.check();
          async.flushMicrotasks();
          expect(s(c).release!.version, '0.9.0-beta.3');
          expect(log('incomplete'), isEmpty);
          async.elapse(const Duration(seconds: 10));
        },
      );
    });

    test('a skipped release is not announced again by a check that finds nothing newer', () {
      PrefsService.setBool(PrefsKeys.updateBeta, true);
      run(
        before: (p) => p
          ..installedBuild = 901
          ..releases = [rel('0.9.0-beta.2', 902, pre: true)],
        (async, c, p, o, v) {
          o.check();
          async.flushMicrotasks();
          expect(toast(c), 'OpenDash 0.9.0-beta.2 is available');
          o.skip();
          p.checkStatus = 304;
          o.check();
          async.flushMicrotasks();
          expect(toast(c), 'Nothing newer than the skipped 0.9.0-beta.2');
          async.elapse(const Duration(seconds: 10));
        },
      );
    });

    test('a beta rider still gets a stable that is newer than their beta', () {
      PrefsService.setBool(PrefsKeys.updateBeta, true);
      run(
        before: (p) => p
          ..installedBuild = 131
          ..releases = [rel('0.4.0', 140), rel('0.4.0-beta.2', 132, pre: true), rel('0.4.0-beta.1', 131, pre: true)],
        (async, c, p, o, v) {
          expect(s(c).beta, isTrue);
          o.check();
          async.flushMicrotasks();
          expect(s(c).release!.version, '0.4.0');
          async.elapse(const Duration(seconds: 10));
        },
      );
    });

    test('switching off on a beta never downgrades: a lower stable is not offered, a higher one is', () {
      PrefsService.setBool(PrefsKeys.updateBeta, true);
      run(
        before: (p) {
          p.installedBuild = 131;
          p.releases = [rel('0.4.0-beta.2', 132, pre: true), rel('0.3.0', 120)];
          p.release = rel('0.3.0', 120);
        },
        (async, c, p, o, v) {
          o.check();
          async.flushMicrotasks();
          expect(s(c).release!.version, '0.4.0-beta.2');
          o.setBeta(false);
          expect(s(c).status, OtaStatus.upToDate, reason: 'the beta that was offered is not offered off the channel');
          expect(s(c).release, isNull);
          expect(PrefsService.getString(PrefsKeys.updateFound, 'null'), 'null');
          expect(channelLog().last, {'beta': false, 'from': 'settings'});
          o.check();
          async.flushMicrotasks();
          expect(p.checkBeta.last, isFalse);
          expect(s(c).status, OtaStatus.upToDate, reason: '0.3.0 is below the beta that runs');
          p.release = rel('0.4.0', 140);
          o.check();
          async.flushMicrotasks();
          expect(s(c).release!.version, '0.4.0');
          async.elapse(const Duration(seconds: 10));
        },
      );
    });

    test('a beta found earlier is dropped at start when the channel is off', () {
      PrefsService.setString(PrefsKeys.updateFound, jsonEncode(r('0.4.0-beta.1', 130, pre: true).toJson()));
      run((async, c, p, o, v) {
        expect(s(c).release, isNull);
        expect(s(c).status, OtaStatus.upToDate);
      });
      expect(PrefsService.getString(PrefsKeys.updateFound, 'null'), 'null');
      PrefsService.setString(PrefsKeys.updateFound, jsonEncode(r('0.4.0-beta.1', 130, pre: true).toJson()));
      PrefsService.setBool(PrefsKeys.updateBeta, true);
      run((async, c, p, o, v) {
        expect(s(c).release!.prerelease, isTrue);
        expect(s(c).status, OtaStatus.available);
      });
    });

    test('the phone is told the channel', () {
      run((async, c, p, o, v) {
        expect(jsonDecode(p.published.last)['beta'], isFalse);
        o.setBeta(true);
        async.flushMicrotasks();
        expect(jsonDecode(p.published.last)['beta'], isTrue);
      });
    });

    group('picked in the companion', () {
      String pending(bool beta) => jsonEncode({'v': 1, 'beta': beta, 'from': 'companion'});

      test('applied at start, then removed', () {
        run(before: (p) => p.channelPending = pending(true), (async, c, p, o, v) {
          expect(s(c).beta, isTrue);
          expect(PrefsService.getBool(PrefsKeys.updateBeta, false), isTrue);
          expect(p.channelPending, isNull);
          expect(p.channelPendingCleared, 1);
          expect(channelLog().single, {'beta': true, 'from': 'companion'});
          expect(handoffLog().single, {'beta': true, 'applied': true, 'reason': 'kept'});
          expect(toast(c), 'Your phone turned on beta updates');
        });
      });

      test('back to stable from the phone says nothing', () {
        run(before: (p) {
          PrefsService.setBool(PrefsKeys.updateBeta, true);
          p.channelPending = pending(false);
        }, (async, c, p, o, v) {
          expect(s(c).beta, isFalse);
          expect(toast(c), isNull);
        });
      });

      test('found on a later look too', () {
        run((async, c, p, o, v) {
          p.channelPending = pending(true);
          async.elapse(OtaNotifier.incomingEvery);
          expect(s(c).beta, isTrue);
          expect(p.channelPendingCleared, 1);
        });
      });

      test('ignored when the rider changed the switch on the scooter in this run', () {
        run((async, c, p, o, v) {
          o.setBeta(true);
          p.channelPending = pending(false);
          async.elapse(OtaNotifier.incomingEvery);
          expect(s(c).beta, isTrue);
          expect(p.channelPendingCleared, 1);
          expect(handoffLog().single, {'beta': false, 'applied': false, 'reason': 'rider_chose'});
        });
      });

      for (final raw in ['{bad', '{"v":2,"beta":true}', '{"v":1,"beta":"yes"}']) {
        test('unreadable ($raw): removed, nothing changed', () {
          run(before: (p) => p.channelPending = raw, (async, c, p, o, v) {
            expect(s(c).beta, isFalse);
            expect(p.channelPendingCleared, 1);
            expect(handoffLog().single, {'beta': null, 'applied': false, 'reason': 'unreadable'});
            expect(channelLog(), isEmpty);
          });
        });
      }

      test('the same channel: nothing to change, still removed', () {
        run(before: (p) => p.channelPending = pending(false), (async, c, p, o, v) {
          expect(p.channelPendingCleared, 1);
          expect(channelLog(), isEmpty);
          expect(handoffLog().single, {'beta': false, 'applied': true, 'reason': 'kept'});
        });
      });
    });
  });

  group('update sources', () {
    test('GitHub refuses: the mirror answers, is logged by its place, and is asked first next time', () {
      run(before: (p) => p.baseStatus[kGitHubApi] = 403, (async, c, p, o, v) {
        o.check();
        async.flushMicrotasks();
        expect(p.checkBases, [kGitHubApi, kMirrorBase]);
        expect(s(c).status, OtaStatus.available);
        expect(log('check').single, containsPair('source', 1));
        expect(log('check').single, containsPair('sources', 'builtin'));
        expect(AnalyticsLogger.instance.recent('selfupdate', 'check').toString(), isNot(contains('workers.dev')), reason: 'the index, never the address');
        expect(jsonDecode(PrefsService.getString(PrefsKeys.updateEtags, '{}')), {kMirrorBase: 'W/"mock"'});
        p.baseStatus.clear();
        o.check();
        async.flushMicrotasks();
        expect(p.checkBases.sublist(2), [kMirrorBase], reason: 'the last that answered goes first, and answers');
        expect(p.checks.last, 'W/"mock"', reason: "the mirror's own ETag");
        async.elapse(const Duration(seconds: 10));
      });
    });

    // A rider's log on mobile data said only that every source failed: not
    // that the mirror was asked, nor what stopped it (2026-12-16).
    test('each source asked is logged with how far it got, by kind and never by address', () {
      run(
        before: (p) => p
          ..baseStatus[kGitHubApi] = 0
          ..checkFailure = {
            'error': 'SocketTimeoutException',
            'trace': <Object?, Object?>{'stage': 'body', 'bytes': 16384, 'took_ms': 12480},
          },
        (async, c, p, o, v) {
          o.check();
          async.flushMicrotasks();
          final asked = log('source');
          expect(asked, hasLength(2));
          expect(asked.first, containsPair('source', 'gh'));
          expect(asked.first, containsPair('status', 0));
          expect(asked.first, containsPair('error', 'SocketTimeoutException'));
          expect((asked.first['stage'], asked.first['bytes'], asked.first['took_ms']), ('body', 16384, 12480));
          expect(asked.last, containsPair('source', 'mirror1'));
          expect(asked.last, containsPair('status', 200));
          expect('$asked', isNot(anyOf(contains('http'), contains('workers.dev'))));
          async.elapse(const Duration(seconds: 10));
        },
      );
    });

    test('a changed list forgets which one answered last', () {
      PrefsService.setString(PrefsKeys.updateSource, jsonEncode({'list': 'another list', 'last': kMirrorBase}));
      run((async, c, p, o, v) {
        o.check();
        async.flushMicrotasks();
        expect(p.checkBases, [kGitHubApi]);
        async.elapse(const Duration(seconds: 10));
      });
    });

    test('OpenDash.sourceOrder: the last that answered, then the rest as listed', () {
      const a = UpdateSource('https://a'), b = UpdateSource('https://b'), x = UpdateSource('https://x', certSha256: 'ff');
      expect(OtaNotifier.sourceOrder([a, b, x], null), [a, b, x]);
      expect(OtaNotifier.sourceOrder([a, b, x], 'https://x'), [x, a, b]);
      expect(OtaNotifier.sourceOrder([a, b, x], 'https://gone'), [a, b, x]);
    });

    test('OpenDash.sourceOrder: off Wi-Fi the pinned bare-IP sources lead', () {
      const a = UpdateSource('https://a'), b = UpdateSource('https://b');
      const x = UpdateSource('https://x', certSha256: 'ff');
      const y = UpdateSource('https://y', certSha256: 'ee');
      // pinned (x) floats ahead of the named hosts, order otherwise kept
      expect(OtaNotifier.sourceOrder([a, b, x], null, preferPinned: true), [x, a, b]);
      expect(OtaNotifier.sourceOrder([a, x, b, y], null, preferPinned: true), [x, y, a, b]);
      // a last-good named host is NOT floated on mobile data (it stalls there)
      expect(OtaNotifier.sourceOrder([a, b, x], 'https://a', preferPinned: true), [x, a, b]);
      // a last-good pinned host still leads among the pinned ones
      expect(OtaNotifier.sourceOrder([a, x, y], 'https://y', preferPinned: true), [y, x, a]);
      // no pinned source: unchanged from the Wi-Fi order
      expect(OtaNotifier.sourceOrder([a, b], 'https://b', preferPinned: true), [b, a]);
    });

    // The owner's scooter, 2026-12-21: with the update link up on mobile
    // data GitHub answered in half a second, after every check had first
    // waited 12 s on the bare-IP source.
    test('off Wi-Fi the pinned source leads only on bare mobile data, not under the update link', () {
      final pin = 'ab' * 32;
      final sources = (list: <UpdateSource>[const UpdateSource('https://named/gh'), UpdateSource('https://203.0.113.5/gh', certSha256: pin)], catalog: true);
      run(overrides: [updateSourcesProvider.overrideWithValue(sources)], before: (p) => p.linkIsCarrying = true, (async, c, p, o, v) {
        o.check();
        async.flushMicrotasks();
        expect(p.checkBases.first, 'https://named/gh');
      });
      run(overrides: [updateSourcesProvider.overrideWithValue(sources)], (async, c, p, o, v) {
        o.check();
        async.flushMicrotasks();
        expect(p.checkBases.first, 'https://203.0.113.5/gh');
      });
    });

    test('a pinned source from the catalogue: its pin goes with the check and with the download', () {
      final pin = 'ab' * 32;
      run(
        overrides: [
          updateSourcesProvider.overrideWithValue((list: <UpdateSource>[UpdateSource('https://203.0.113.5/gh', certSha256: pin)], catalog: true)),
        ],
        (async, c, p, o, v) {
          o.check();
          async.flushMicrotasks();
          expect(p.checkBases, ['https://203.0.113.5/gh']);
          expect(p.checkCerts, [pin]);
          expect(s(c).release!.cert, pin);
          expect(log('check').single, containsPair('sources', 'catalog'));
          o.startDownload();
          async.elapse(const Duration(seconds: 5));
          expect(p.downloadCerts, [pin]);
          expect(s(c).status, OtaStatus.ready);
        },
      );
    });
  });

  group('downloading by itself', () {
    test('on Wi-Fi, parked: a release found downloads by itself and is ready as from a tap', () {
      run(wifi: true, (async, c, p, o, v) {
        async.elapse(OtaNotifier.bootDelay + const Duration(seconds: 1));
        expect(s(c).status, OtaStatus.downloading);
        expect(s(c).background, isTrue);
        expect(log('auto_download').single, {'build': 120, 'retry': false});
        async.elapse(const Duration(seconds: 5));
        expect(s(c).status, OtaStatus.ready);
        expect(s(c).fromPhone, isFalse);
        expect(log('download').single, containsPair('auto', true));
        expect(toast(c), isNull);
      });
    });

    test('never on mobile data: it waits for Wi-Fi, then goes', () {
      run((async, c, p, o, v) {
        async.elapse(OtaNotifier.bootDelay + const Duration(seconds: 1));
        expect(s(c).status, OtaStatus.available);
        expect(o.autoDownloadHeld(), 'no_wifi');
        async.elapse(const Duration(hours: 3));
        expect(s(c).status, OtaStatus.available);
        v.setWifi(true);
        async.elapse(OtaNotifier.wifiSettle + const Duration(seconds: 1));
        expect(s(c).status, OtaStatus.downloading);
        async.elapse(const Duration(seconds: 5));
        expect(s(c).status, OtaStatus.ready);
      });
    });

    // The owner, 2026-12-22: the link exists to bring updates to a
    // scooter on its SIM.
    test('away from Wi-Fi it downloads by itself over the update link, and never on bare mobile data', () {
      run((async, c, p, o, v) {
        o.check();
        async.flushMicrotasks();
        expect(s(c).status, OtaStatus.available);
        expect(o.autoDownloadHeld(), 'no_wifi');
        p.linkIsCarrying = true;
        o.check();
        async.flushMicrotasks();
        expect(s(c).status, OtaStatus.downloading);
        expect(s(c).background, isTrue);
        async.elapse(const Duration(seconds: 10));
      });
    });

    test('not while riding, not with "Only when I ask", not a skipped release', () {
      run((async, c, p, o, v) {
        o.check();
        async.flushMicrotasks();
        v.setWifi(true);
        v.setVehicleState(VehicleState.riding);
        expect(o.autoDownloadHeld(), 'riding');
        v.setVehicleState(VehicleState.parked);
        o.setAuto(false);
        expect(o.autoDownloadHeld(), 'manual');
        o.setAuto(true);
        o.skip();
        expect(o.autoDownloadHeld(), 'none');
        async.elapse(const Duration(seconds: 10));
      });
    });

    test('a failed download is tried again at an automatic look, at most once an hour', () {
      run(wifi: true, before: (p) => p.downloadFails = true, (async, c, p, o, v) {
        async.elapse(OtaNotifier.bootDelay + const Duration(seconds: 5));
        expect(s(c).status, OtaStatus.failed);
        v.setWifi(false);
        v.setWifi(true);
        async.elapse(OtaNotifier.wifiSettle + const Duration(seconds: 1));
        expect(log('auto_download'), hasLength(1), reason: 'not within the hour');
        p.downloadFails = false;
        async.elapse(OtaNotifier.autoEvery);
        expect(log('auto_download').last, {'build': 120, 'retry': true});
        async.elapse(const Duration(seconds: 5));
        expect(s(c).status, OtaStatus.ready);
      });
    });

    test('Wi-Fi going stops it; it starts again on the next Wi-Fi', () {
      run(wifi: true, (async, c, p, o, v) {
        async.elapse(OtaNotifier.bootDelay + const Duration(seconds: 1));
        expect(s(c).status, OtaStatus.downloading);
        v.setWifi(false);
        expect(s(c).status, OtaStatus.available);
        expect(log('auto_download').last, {'build': 120, 'stopped': 'wifi'});
        async.elapse(const Duration(seconds: 5));
        expect(s(c).status, OtaStatus.available, reason: 'the stopped download is not taken');
        v.setWifi(true);
        async.elapse(OtaNotifier.wifiSettle + const Duration(seconds: 6));
        expect(s(c).status, OtaStatus.ready);
      });
    });

    test('a download the rider tapped goes on over mobile data, as before', () {
      run((async, c, p, o, v) {
        o.check();
        async.flushMicrotasks();
        v.setWifi(true);
        o.startDownload();
        v.setWifi(false);
        async.elapse(const Duration(seconds: 5));
        expect(s(c).status, OtaStatus.ready);
        expect(s(c).background, isFalse);
      });
    });

    test('the rider\'s Cancel holds it for this run; Download still works', () {
      run(wifi: true, (async, c, p, o, v) {
        async.elapse(OtaNotifier.bootDelay + const Duration(seconds: 1));
        o.cancelDownload();
        expect(o.autoDownloadHeld(), 'cancelled');
        async.elapse(const Duration(hours: 2));
        expect(s(c).status, OtaStatus.available);
        o.startDownload();
        async.elapse(const Duration(seconds: 5));
        expect(s(c).status, OtaStatus.ready);
      });
    });
  });

  group('a phone on the local network', () {
    String release({int build = 130, String sha = 'c0ffee'}) =>
        jsonEncode({'version': '0.3.0', 'build': build, 'apk': 'opendash-0.3.0.apk', 'sha256': sha, 'notes': '', 'published': '2026-12-07'});
    Map<String, Object?> offer({int build = 130, String sha = 'c0ffee', int size = 24000000, int v = 1, String? body}) =>
        {'host': '192.168.1.20', 'port': 8080, 'v': v, 'build': build, 'sha': sha, 'size': size, 'release': body ?? release(build: build)};
    void apk(MockPlatformService p, {int build = 130, String signer = MockPlatformService.ownSigner}) =>
        p.apkInfos[MockPlatformService.incomingCopyPathFor(build)] =
            ApkInfo(package: MockPlatformService.ownPackage, versionCode: build, versionName: '0.3.0', signer: signer);

    test('looks only while automatic updates are on, not riding, and on Wi-Fi or the hotspot', () {
      run((async, c, p, o, v) {
        expect(p.lanBrowse.lastOrNull ?? false, isFalse, reason: 'mobile data: nothing to look on');
        p.lanBrowse.clear();
        v.setHotspot(true);
        expect(p.lanBrowse, [true]);
        v.setHotspot(false);
        v.setWifi(true);
        expect(p.lanBrowse, [true, false, true]);
        v.setVehicleState(VehicleState.riding);
        expect(p.lanBrowse.last, isFalse);
        v.setVehicleState(VehicleState.parked);
        expect(p.lanBrowse.last, isTrue);
        o.setAuto(false);
        expect(p.lanBrowse.last, isFalse);
        expect(log('lan_browse').last, {'on': false});
      });
    });

    test('a newer build offered: fetched, checked as one from the inbox, ready from the phone; the host never logged', () {
      run(wifi: true, before: (p) {
        p.lanOffers = [offer()];
        apk(p);
      }, (async, c, p, o, v) {
        async.elapse(const Duration(seconds: 1));
        expect(p.lanFetches, [('192.168.1.20', 8080, 130)]);
        expect(s(c).status, OtaStatus.ready);
        expect(s(c).fromPhone, isTrue);
        expect(s(c).release!.build, 130);
        expect(log('lan').single, {'result': 'ready', 'build': 130});
        expect(AnalyticsLogger.instance.recent('selfupdate', 'lan').toString(), isNot(contains('192.168')));
        async.elapse(OtaNotifier.incomingEvery * 3);
        expect(p.lanFetches, hasLength(1), reason: 'ready at that build: nothing more to fetch');
      });
    });

    test('one signed by another key is deleted, and not fetched again within the hour', () {
      run(wifi: true, before: (p) {
        p.lanOffers = [offer()];
        apk(p, signer: 'bb22');
      }, (async, c, p, o, v) {
        async.elapse(const Duration(seconds: 1));
        expect(s(c).status, OtaStatus.upToDate);
        expect(log('lan').single, containsPair('result', 'rejected'));
        expect(log('lan').single, containsPair('sig', false));
        expect(p.deleted, [MockPlatformService.incomingCopyPathFor(130)]);
        async.elapse(const Duration(minutes: 30));
        expect(p.lanFetches, hasLength(1));
        async.elapse(const Duration(minutes: 31));
        expect(p.lanFetches, hasLength(2));
      });
    });

    test('a release file that is not what the record said is deleted', () {
      run(wifi: true, before: (p) {
        p.lanOffers = [offer(body: release(sha: 'deadbeef'))];
        apk(p);
      }, (async, c, p, o, v) {
        async.elapse(const Duration(seconds: 1));
        expect(log('lan').single, {'result': 'mismatch', 'build': 130});
        expect(p.deleted, [MockPlatformService.incomingCopyPathFor(130)]);
        expect(s(c).status, OtaStatus.upToDate);
      });
    });

    test('what is not fetched', () {
      run((async, c, p, o, v) {
        expect(o.lanFetchHeld(offer()), isNull);
        expect(o.lanFetchHeld(offer(v: 2)), 'unreadable');
        expect(o.lanFetchHeld({...offer(), 'build': '130'}), 'unreadable');
        expect(o.lanFetchHeld(offer(build: 100)), 'obsolete');
        expect(o.lanFetchHeld(offer(size: OtaNotifier.lanMaxBytes + 1)), 'size');
        expect(o.lanFetchHeld(offer(size: 0)), 'size');
        o.check();
        async.flushMicrotasks();
        expect(o.lanFetchHeld(offer(build: 110)), 'older', reason: 'build 120 is found here');
        o.skip();
        expect(o.lanFetchHeld(offer(build: 120)), 'skipped');
        async.elapse(const Duration(seconds: 10));
      });
    });

    test('nothing while a download runs', () {
      run(wifi: true, before: (p) => apk(p), (async, c, p, o, v) {
        async.elapse(OtaNotifier.bootDelay + const Duration(seconds: 1));
        expect(s(c).status, OtaStatus.downloading);
        expect(o.lanFetchHeld(offer()), 'busy');
        async.elapse(const Duration(seconds: 10));
      });
    });
  });
}
