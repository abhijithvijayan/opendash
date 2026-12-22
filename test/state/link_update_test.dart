import 'dart:convert';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/constants.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/screens/ota/link_card.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/services/build_info.dart';
import 'package:opendash/services/mock_platform_service.dart';
import 'package:opendash/services/platform_provider.dart';
import 'package:opendash/services/platform_service.dart';
import 'package:opendash/services/prefs_service.dart';
import 'package:opendash/services/trusted_clock.dart';
import 'package:opendash/state/update_later.dart';
import 'package:opendash/state/access_state.dart';
import 'package:opendash/state/apps_state.dart';
import 'package:opendash/state/firmware_state.dart';
import 'package:opendash/state/link_state.dart';
import 'package:opendash/state/link_update.dart';
import 'package:opendash/state/ota_state.dart';
import 'package:opendash/state/passcode_gate.dart';
import 'package:opendash/state/toast_state.dart';
import 'package:opendash/widgets/overlays/update_card.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/accepted_terms.dart';

/// OpenDash Link, the engine of the over-the-air update link, found,
/// downloaded, checked and offered by OpenDash itself: installed build 3 on
/// the mock scooter, a release of build 5 unless a test says otherwise.
void main() {
  final noon = DateTime(2026, 12, 17, 12);
  const path = '/mock/apks/${PlatformService.linkUpdateFile}';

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

  List<Map<String, Object?>> log(String evt, {String cat = 'link_update'}) => [
    for (final e in AnalyticsLogger.instance.recent(cat, evt)) (e['data'] as Map).cast<String, Object?>(),
  ];

  /// The downloaded file reads as the engine, build [build], signed like
  /// OpenDash, with the release's checksum.
  void goodFile(MockPlatformService p, {int build = 5, String package = linkEnginePackage, String signer = MockPlatformService.ownSigner}) {
    p.apkInfos[path] = ApkInfo(package: package, versionCode: build, versionName: '0.5', signer: signer);
  }

  void run(
    void Function(FakeAsync async, ProviderContainer c, MockPlatformService p, LinkUpdateNotifier n, VehicleNotifier v) body, {
    void Function(MockPlatformService p)? before,
    bool wifi = false,
  }) {
    fakeAsync((async) {
      TrustedClock.wall = () => noon.add(async.elapsed);
      final p = MockPlatformService()
        ..linkBuild = 3
        ..linkInstallsTo = 5
        ..linkRelease = MockPlatformService.fakeLinkRelease(build: 5, version: '0.5');
      goodFile(p);
      before?.call(p);
      final c = ProviderContainer(overrides: [platformServiceProvider.overrideWithValue(p)]);
      for (final x in [toastProvider, appManagerProvider, accessProvider, firmwareProvider, otaProvider, linkStateProvider, linkUpdateProvider]) {
        c.listen(x, (_, _) {});
      }
      final v = c.read(vehicleProvider.notifier)
        ..setConnected(true)
        ..setVehicleState(VehicleState.parked)
        ..setLocked(false)
        ..setWifi(wifi);
      async.flushMicrotasks();
      body(async, c, p, c.read(linkUpdateProvider.notifier), v);
      async.flushMicrotasks();
      c.dispose();
    });
  }

  LinkUpdateData s(ProviderContainer c) => c.read(linkUpdateProvider);

  void passcode(FakeAsync async, ProviderContainer c) {
    expect(c.read(passcodeGateProvider).open, isTrue);
    for (final d in [1, 2, 3, 4, 5, 6]) {
      c.read(passcodeGateProvider.notifier).enterDigit(d);
    }
    async.elapse(const Duration(seconds: 2));
  }

  void toReady(FakeAsync async, LinkUpdateNotifier n) {
    n.check();
    async.flushMicrotasks();
    n.startDownload();
    async.elapse(const Duration(seconds: 2));
  }

  group('looking for a release', () {
    test('a newer release is offered, asked by its own release file, and logged', () {
      run((async, c, p, n, v) {
        expect(s(c).installed, 3);
        n.check();
        async.flushMicrotasks();
        expect(p.linkChecks, isNotEmpty);
        expect(p.checks, isEmpty, reason: "not a question about OpenDash's own release");
        expect(s(c).status, LinkUpdateStatus.available);
        expect(s(c).release!.build, 5);
        expect(s(c).wanted, isTrue);
        expect(s(c).fresh, isFalse);
        expect(log('check').single, {'ok': true, 'installed': 3, 'latest': 5, 'newer': true, 'auto': false});
        expect(log('source').single['status'], 200);
        expect(log('source').single.keys, isNot(contains('url')), reason: 'a source is logged by its place, never its address');
        // Off Wi-Fi nothing downloads by itself.
        async.elapse(const Duration(seconds: 5));
        expect(p.linkDownloads, isEmpty);
      });
    });

    test('the release that is installed is nothing to offer', () {
      run((async, c, p, n, v) {
        n.check();
        async.flushMicrotasks();
        expect(s(c).status, LinkUpdateStatus.idle);
        expect(s(c).wanted, isFalse);
        expect(s(c).bell, isFalse);
        expect(log('check').single['newer'], isFalse);
      }, before: (p) => p.linkBuild = 5);
    });

    // The owner, 2026-12-22: removed in Android's settings, and nothing
    // was offered until the link was switched off and on.
    test('an engine removed by hand is noticed and offered again by itself', () {
      run(wifi: true, (async, c, p, n, v) {
        expect(s(c).installed, 5);
        p.linkEngine = false;
        n.refreshInstalled();
        async.flushMicrotasks();
        async.elapse(const Duration(seconds: 3));
        expect(s(c).installed, -1);
        expect(log('installed').last, {'build': -1, 'gone': true});
        expect(s(c).fresh, isTrue);
        expect(s(c).status, isNot(LinkUpdateStatus.idle));
        expect(s(c).bell, isTrue);
      }, before: (p) => p.linkBuild = 5);
    });

    test('a scooter without the engine is offered the first one', () {
      run((async, c, p, n, v) {
        expect(s(c).installed, -1);
        n.check();
        async.flushMicrotasks();
        expect(s(c).status, LinkUpdateStatus.available);
        expect(s(c).fresh, isTrue);
        expect(LinkCard.engineLine(s(c))!.action, 'Download');
      }, before: (p) => p.linkEngine = false);
    });

    test('with the link off nothing is asked, downloaded or offered', () {
      run((async, c, p, n, v) {
        c.read(linkStateProvider.notifier).setEnabled(false);
        async.flushMicrotasks();
        n.check();
        async.elapse(LinkUpdateNotifier.bootDelay + const Duration(minutes: 1));
        expect(p.linkChecks, isEmpty);
        expect(s(c).status, LinkUpdateStatus.idle);
        expect(s(c).bell, isFalse);
        expect(log('check').first, {'held': 'off'});
      }, wifi: true);
    });

    test('turning the link off puts away what was offered', () {
      run((async, c, p, n, v) {
        n.check();
        async.flushMicrotasks();
        expect(s(c).bell, isTrue);
        c.read(linkStateProvider.notifier).setEnabled(false);
        async.flushMicrotasks();
        expect(s(c).status, LinkUpdateStatus.idle);
        expect(s(c).bell, isFalse);
      });
    });

    test('no source answering leaves things as they are, and says so in the log', () {
      run((async, c, p, n, v) {
        n.check();
        async.flushMicrotasks();
        expect(s(c).status, LinkUpdateStatus.idle);
        expect(s(c).checking, isFalse);
        expect(log('check').single['ok'], isFalse);
      }, before: (p) => p.linkRelease = null);
    });

    test('it looks by itself a while after start, and not while riding', () {
      run((async, c, p, n, v) {
        v.setVehicleState(VehicleState.riding);
        async.elapse(LinkUpdateNotifier.bootDelay + const Duration(seconds: 1));
        expect(p.linkChecks, isEmpty);
        expect(log('check').single, {'held': 'riding'});
        v.setVehicleState(VehicleState.parked);
        async.elapse(LinkUpdateNotifier.bootDelay + const Duration(seconds: 5));
        expect(p.linkChecks, isNotEmpty);
        // On Wi-Fi it also comes down by itself.
        expect(s(c).status, LinkUpdateStatus.ready);
      }, wifi: true);
    });

    test('off Wi-Fi with the link down it does not look by itself: nothing would answer', () {
      run((async, c, p, n, v) {
        async.elapse(LinkUpdateNotifier.bootDelay + const Duration(seconds: 5));
        expect(p.linkChecks, isEmpty);
        expect(log('check').single, {'held': 'no-wifi'});
        // The rider's Look now still tries.
        n.check();
        async.flushMicrotasks();
        expect(p.linkChecks, isNotEmpty);
        // And joining Wi-Fi looks at once.
        p.linkChecks.clear();
        v.setWifi(true);
        async.elapse(LinkUpdateNotifier.wifiSettle + const Duration(seconds: 5));
        expect(p.linkChecks, isNotEmpty);
      });
    });
  });

  group('with an OpenDash update found', () {
    test('OpenDash Link is looked for and downloaded at once, so both are ready together', () {
      run((async, c, p, n, v) {
        // Well before its own first look.
        expect(p.linkChecks, isEmpty);
        c.read(otaProvider.notifier).check();
        async.elapse(const Duration(seconds: 10));
        expect(c.read(otaProvider).release, isNotNull);
        expect(p.linkChecks, isNotEmpty);
        expect(log('check_start').single, {'because': 'opendash-update'});
        expect(s(c).status, LinkUpdateStatus.ready);
        expect(n.readyPath, path);
      }, wifi: true);
    });

    test('it looks by itself a minute after start', () {
      expect(LinkUpdateNotifier.bootDelay, lessThanOrEqualTo(const Duration(minutes: 2)));
    });

    test('the Updates line says it is looking', () {
      expect(LinkCard.engineLine(const LinkUpdateData(checking: true))!.text, contains('Looking'));
      expect(LinkCard.engineLine(const LinkUpdateData(checking: true))!.action, isNull);
    });
  });

  group('download and checks', () {
    test('on Wi-Fi it downloads by itself, is checked, and waits ready', () {
      run((async, c, p, n, v) {
        async.elapse(LinkUpdateNotifier.bootDelay + const Duration(seconds: 5));
        expect(p.linkDownloads.single, contains('opendash-link-0.5.apk'));
        expect(s(c).status, LinkUpdateStatus.ready);
        expect(n.readyPath, path);
        expect(log('download').single, containsPair('ok', true));
        expect(log('download').single, containsPair('auto', true));
        expect(log('verify').single, {'sha': true, 'pkg': true, 'build': true, 'sig': true});
        expect(s(c).bell, isTrue, reason: 'the bell stays until it is installed');
        expect(c.read(bellProvider), isTrue);
      }, wifi: true);
    });

    for (final (name, spoil, failed, text) in <(String, void Function(MockPlatformService), String, String)>[
      ('a file that is not the one the release names', (p) => p.downloadedSha = 'deadbeef', 'sha', 'does not match'),
      ('another app', (p) => p.apkInfos[path] = const ApkInfo(package: 'com.example.vpn', versionCode: 5, versionName: 'x', signer: MockPlatformService.ownSigner), 'pkg', 'not OpenDash Link'),
      ('another build than the release names', (p) => p.apkInfos[path] = const ApkInfo(package: linkEnginePackage, versionCode: 4, versionName: 'x', signer: MockPlatformService.ownSigner), 'build', 'not the version'),
      ("a file not signed with OpenDash's key", (p) => p.apkInfos[path] = const ApkInfo(package: linkEnginePackage, versionCode: 5, versionName: 'x', signer: 'bb22'), 'sig', 'not signed'),
    ]) {
      test('$name is refused and deleted', () {
        run((async, c, p, n, v) {
          toReady(async, n);
          expect(s(c).status, LinkUpdateStatus.failed);
          expect(s(c).error, contains(text));
          expect(n.readyPath, isNull);
          expect(p.deleted, contains(path));
          expect(log('verify').single[failed], isFalse);
          // Nothing reaches Android's installer.
          n.startInstall();
          async.flushMicrotasks();
          expect(p.linkInstalls, isEmpty);
          // "Try again" offers the download again.
          n.retry();
          expect(s(c).status, LinkUpdateStatus.available);
        }, before: spoil);
      });
    }

    test('a download that does not finish can be tried again', () {
      run((async, c, p, n, v) {
        toReady(async, n);
        expect(s(c).status, LinkUpdateStatus.failed);
        expect(log('download').single, containsPair('ok', false));
        p.linkDownloadPath = path;
        n.retry();
        n.startDownload();
        async.elapse(const Duration(seconds: 2));
        expect(s(c).status, LinkUpdateStatus.ready);
      }, before: (p) => p.linkDownloadPath = null);
    });
  });

  group('install', () {
    test("parked: passcode, then Android's installer; installed, the link is started again", () {
      run((async, c, p, n, v) {
        toReady(async, n);
        n.startInstall();
        expect(p.linkInstalls, isEmpty, reason: 'the passcode comes first');
        passcode(async, c);
        expect(p.linkInstalls.single, path);
        expect(s(c).installed, 5);
        expect(s(c).status, LinkUpdateStatus.idle);
        expect(s(c).bell, isFalse);
        expect(n.readyPath, isNull);
        expect(c.read(toastProvider)?.message, 'OpenDash Link 0.5 installed');
        expect(log('install_start').single, {'from': 3, 'to': 5});
        expect(log('install_result').single, {'result': 'installed', 'installed': 5, 'to': 5});
        expect(log('engine_changed', cat: 'link'), hasLength(1));
      });
    });

    test('not while riding', () {
      run((async, c, p, n, v) {
        toReady(async, n);
        v.setVehicleState(VehicleState.riding);
        async.flushMicrotasks();
        n.startInstall();
        async.flushMicrotasks();
        expect(c.read(passcodeGateProvider).open, isFalse);
        expect(p.linkInstalls, isEmpty);
        expect(log('refused'), hasLength(1));
        expect(s(c).status, LinkUpdateStatus.ready);
      });
    });

    test("a no on Android's screen leaves it ready, and the bell on", () {
      run((async, c, p, n, v) {
        toReady(async, n);
        n.startInstall();
        passcode(async, c);
        expect(p.linkInstalls, hasLength(1));
        expect(s(c).status, LinkUpdateStatus.ready);
        expect(s(c).installed, 3);
        expect(s(c).bell, isTrue);
        expect(log('install_result').single['result'], 'cancelled');
      }, before: (p) => p.linkInstallResult = 'cancelled');
    });

    test('an install Android refuses is a failure that can be tried again', () {
      run((async, c, p, n, v) {
        toReady(async, n);
        n.startInstall();
        passcode(async, c);
        expect(s(c).status, LinkUpdateStatus.failed);
        n.retry();
        expect(s(c).status, LinkUpdateStatus.available);
      }, before: (p) => p.linkInstallResult = 'failed');
    });

    test('an engine the companion installed meanwhile is noticed, and nothing is left to offer', () {
      run((async, c, p, n, v) {
        toReady(async, n);
        expect(s(c).status, LinkUpdateStatus.ready);
        p.linkBuild = 5;
        n.refreshInstalled();
        async.flushMicrotasks();
        expect(s(c).status, LinkUpdateStatus.idle);
        expect(s(c).bell, isFalse);
        expect(p.deleted, contains(path));
      });
    });
  });

  group('the card and the Updates line', () {
    test('ready: the card is due at a stop in Park until answered; Not now keeps it away for three days', () {
      run((async, c, p, n, v) {
        toReady(async, n);
        final offer = c.read(partUpdateOfferProvider.notifier);
        c.listen(partUpdateOfferProvider, (_, _) {});
        expect(s(c).status, LinkUpdateStatus.ready);
        offer.later('link', 5);
        expect(offer.answered('link', 5), isTrue);
        expect(log('card').single, {'build': 5, 'answer': 'later'});
        v.setVehicleState(VehicleState.riding);
        async.flushMicrotasks();
        expect(c.read(partUpdateOfferProvider), isEmpty);
        expect(updatePutOff(c.read(updateLaterProvider), 'link@5'), isTrue, reason: 'not at the next stop');
        async.elapse(updateLaterQuiet);
        expect(updatePutOff(c.read(updateLaterProvider), 'link@5'), isFalse);
        expect(updatePutOff(c.read(updateLaterProvider), 'link@6'), isFalse, reason: 'a newer build is asked about afresh');
      });
    });

    test('the card says what it is, for a first install and for an update', () {
      final release = OtaRelease.fromCheck(MockPlatformService.fakeLinkRelease(build: 5, version: '0.5'))!;
      final update = LinkUpdateData(status: LinkUpdateStatus.ready, release: release, installed: 3);
      final first = LinkUpdateData(status: LinkUpdateStatus.ready, release: release);
      final link = builtInParts.single;
      expect(UpdateCard.partTitle(link, update), 'OpenDash Link 0.5 is ready to install');
      expect(UpdateCard.partTitle(link, first), 'Add OpenDash Link to OpenDash?');
      expect(UpdateCard.partBody(link, first), startsWith("It fetches OpenDash's own updates where the usual route is blocked"));
      expect(UpdateCard.partBody(link, first), contains('a small app from the OpenDash project'));
      expect(UpdateCard.partBody(link, update), contains('An update'));
      expect(LinkCard.engineLine(update)!.action, 'Install');
      expect(LinkCard.engineLine(first)!.action, 'Install');
    });

    test('the Updates line follows each state', () {
      final release = OtaRelease.fromCheck(MockPlatformService.fakeLinkRelease(build: 5, version: '0.5'))!;
      LinkUpdateData at(LinkUpdateStatus st, {int installed = 3, String error = ''}) =>
          LinkUpdateData(status: st, release: release, installed: installed, error: error, progress: 40);
      expect(LinkCard.engineLine(at(LinkUpdateStatus.available))!.id, 'link-download');
      expect(LinkCard.engineLine(at(LinkUpdateStatus.downloading))!.text, contains('40%'));
      expect(LinkCard.engineLine(at(LinkUpdateStatus.downloading))!.action, isNull);
      expect(LinkCard.engineLine(at(LinkUpdateStatus.failed, error: 'The download did not finish'))!.id, 'link-retry');
      // Installed and current: nothing to say, unless the VPN permission is missing.
      const current = LinkUpdateData(installed: 5);
      expect(LinkCard.engineLine(current), isNull);
      expect(LinkCard.engineLine(current, consent: true), isNull);
      expect(LinkCard.engineLine(current, consent: false)!.id, 'link-consent');
      // No engine and no release known yet.
      expect(LinkCard.engineLine(const LinkUpdateData())!.id, 'link-check');
    });
  });

  group('with an OpenDash update', () {
    test('a ready OpenDash Link goes along in the same hand-over', () {
      run((async, c, p, n, v) {
        toReady(async, n);
        final o = c.read(otaProvider.notifier);
        o.check();
        async.flushMicrotasks();
        o.startDownload();
        async.elapse(const Duration(seconds: 5));
        expect(c.read(otaProvider).status, OtaStatus.ready);
        o.startInstall();
        passcode(async, c);
        expect(p.selfInstalls, hasLength(1));
        expect(p.selfInstallsWithLink.single, path);
        final start = [for (final e in AnalyticsLogger.instance.recent('selfupdate', 'install_start')) (e['data'] as Map)].single;
        expect(start['link'], isTrue);
      });
    });

    test('with none ready, OpenDash is updated alone', () {
      run((async, c, p, n, v) {
        final o = c.read(otaProvider.notifier);
        o.check();
        async.flushMicrotasks();
        o.startDownload();
        async.elapse(const Duration(seconds: 5));
        o.startInstall();
        passcode(async, c);
        expect(p.selfInstallsWithLink.single, isNull);
      });
    });
  });

  group('VPN consent', () {
    Map<String, Object?> config() => {
      'v': 1,
      'rotationId': 'cfg-2',
      'ttlSec': 3600,
      'transport': 'masque',
      'endpoints': ['162.159.198.1:443'],
      'params': {
        'allowedIps': ['104.16.0.0/13'],
      },
    };
    String offer() => jsonEncode({'v': 1, 'from': 'companion', 'enabled': true, 'config': config()});

    test('it is switched on for the engine before the start is sent, and logged', () {
      run((async, c, p, n, v) {
        p.linkPending = offer();
        c.read(linkStateProvider.notifier).look();
        async.flushMicrotasks();
        expect(p.granted, ['vpn']);
        expect(p.linkStarts, hasLength(1));
        expect(log('consent_grant', cat: 'link').single, {'sent': true});
      });
    });

    test('with no engine there is nothing to grant; the start is still recorded as wanted', () {
      run((async, c, p, n, v) {
        p.linkPending = offer();
        c.read(linkStateProvider.notifier).look();
        async.flushMicrotasks();
        expect(p.granted, isEmpty);
        expect(log('no_engine', cat: 'link'), hasLength(1));
        expect(c.read(linkStateProvider).up, isTrue);
      }, before: (p) => p.linkEngine = false);
    });

    test('the engine arriving later gets the consent and the start', () {
      run((async, c, p, n, v) {
        p.linkPending = offer();
        c.read(linkStateProvider.notifier).look();
        async.flushMicrotasks();
        final before = p.linkStarts.length;
        p.linkEngine = true;
        c.read(linkStateProvider.notifier).engineChanged();
        async.flushMicrotasks();
        expect(p.granted, ['vpn']);
        expect(p.linkStarts.length, before + 1);
      }, before: (p) => p.linkEngine = false);
    });

    test("the rider's Allow asks the engine for Android's own dialog", () {
      run((async, c, p, n, v) {
        c.read(linkStateProvider.notifier).askConsent();
        async.flushMicrotasks();
        expect(p.linkConsentAsks, 1);
        expect(log('consent_dialog', cat: 'link').single, {'asked': true});
      });
    });
  });
}
