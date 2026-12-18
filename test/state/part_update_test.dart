import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/constants.dart';
import 'package:opendash/models/catalog_format.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/services/build_info.dart';
import 'package:opendash/services/mock_platform_service.dart';
import 'package:opendash/services/platform_provider.dart';
import 'package:opendash/services/platform_service.dart';
import 'package:opendash/services/prefs_service.dart';
import 'package:opendash/services/trusted_clock.dart';
import 'package:opendash/state/access_state.dart';
import 'package:opendash/state/apps_state.dart';
import 'package:opendash/state/firmware_state.dart';
import 'package:opendash/state/link_state.dart';
import 'package:opendash/state/ota_state.dart';
import 'package:opendash/state/part_update.dart';
import 'package:opendash/state/passcode_gate.dart';
import 'package:opendash/state/toast_state.dart';
import 'package:opendash/widgets/overlays/update_card.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/accepted_terms.dart';

/// The parts of OpenDash that are apps of their own, as the catalogue names
/// them: which ones a dashboard looks after, and that one it has no code of
/// its own for is still found, checked, offered and installed.
void main() {
  final noon = DateTime(2026, 12, 18, 12);
  const own = MockPlatformService.ownSigner;

  CatalogPart aux({
    String id = 'aux',
    String package = '$ownPackage.aux',
    String signer = own,
    int minOpenDash = 0,
    String? needs,
    bool withdrawn = false,
  }) => CatalogPart(
    id: id,
    name: 'OpenDash Aux',
    package: package,
    releasesRepo: 'abhijithvijayan/opendash-aux-releases',
    releaseFile: 'aux-release.json',
    signer: signer,
    minOpenDash: minOpenDash,
    needs: needs,
    why: 'It keeps the scooter in step with OpenDash.',
    withdrawn: withdrawn,
  );

  group('which parts a dashboard looks after', () {
    List<String> ids(List<CatalogPart> listed, {int? build = 100}) =>
        [for (final p in partsFor(builtIn: builtInParts, listed: listed, build: build)) p.id];

    test('with no catalogue entry, the one it carries: OpenDash Link', () {
      final parts = partsFor(builtIn: builtInParts, listed: const [], build: 100);
      expect(parts.single.id, 'link');
      expect(parts.single.package, linkEnginePackage);
      expect(parts.single.releasesRepo, linkReleasesRepo);
      expect(parts.single.needs, 'link');
    });

    test("the catalogue's entry for the same id replaces it: its releases, its lowest build, its withdrawal", () {
      final listed = CatalogPart(
        id: 'link',
        name: 'OpenDash Link',
        package: linkEnginePackage,
        releasesRepo: 'someone/elsewhere',
        releaseFile: 'link-release.json',
        signer: own,
        needs: 'link',
        withdrawn: true,
      );
      final part = partsFor(builtIn: builtInParts, listed: [listed], build: 100).single;
      expect(part.releasesRepo, 'someone/elsewhere');
      expect(part.withdrawn, isTrue);
    });

    test('but cannot move it to another package', () {
      final moved = CatalogPart(
        id: 'link',
        name: 'OpenDash Link',
        package: 'com.example.vpn',
        releasesRepo: 'someone/elsewhere',
        releaseFile: 'link-release.json',
        signer: own,
      );
      final part = partsFor(builtIn: builtInParts, listed: [moved], build: 100).single;
      expect(part.package, linkEnginePackage);
      expect(part.releasesRepo, linkReleasesRepo);
    });

    test('a part it has never heard of is looked after too', () {
      expect(ids([aux()]), ['link', 'aux']);
    });

    test("only OpenDash's own: an entry for a package outside OpenDash's is not a part", () {
      expect(ids([aux(package: 'com.example.app')]), ['link']);
      expect(ids([aux(package: '${ownPackage}x.aux')]), ['link']);
    });

    test('one that asks for a newer OpenDash is left for that OpenDash', () {
      expect(ids([aux(minOpenDash: 101)]), ['link']);
      expect(ids([aux(minOpenDash: 100)]), ['link', 'aux']);
    });

    test('one that belongs to a feature this build does not know is left alone', () {
      expect(ids([aux(needs: 'telemetry')]), ['link']);
      expect(ids([aux(needs: 'link')]), ['link', 'aux']);
    });

    test('a second entry for a package already looked after is dropped', () {
      expect(ids([aux(), aux(id: 'aux2')]), ['link', 'aux']);
      expect(ids([aux(id: 'other', package: linkEnginePackage)]), ['link']);
    });
  });

  group('a part the dashboard has no code of its own for', () {
    const path = '/mock/apks/opendash-part-aux.apk';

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
      for (final e in AnalyticsLogger.instance.recent('part_update', evt)) (e['data'] as Map).cast<String, Object?>(),
    ];

    void run(
      void Function(FakeAsync async, ProviderContainer c, MockPlatformService p, PartUpdateNotifier n) body, {
      CatalogPart? part,
      void Function(MockPlatformService p)? before,
    }) {
      fakeAsync((async) {
        TrustedClock.wall = () => noon.add(async.elapsed);
        final p = MockPlatformService()
          ..linkBuild = 1
          ..partReleases['aux-release.json'] = MockPlatformService.fakeLinkRelease(build: 4, version: '1.4')
          ..apkInfos[path] = const ApkInfo(package: '$ownPackage.aux', versionCode: 4, versionName: '1.4', signer: own);
        before?.call(p);
        final c = ProviderContainer(overrides: [
          platformServiceProvider.overrideWithValue(p),
          partsProvider.overrideWithValue([...builtInParts, part ?? aux()]),
        ]);
        c.listen(toastProvider, (_, _) {});
        c.listen(appManagerProvider, (_, _) {});
        c.listen(accessProvider, (_, _) {});
        c.listen(firmwareProvider, (_, _) {});
        c.listen(otaProvider, (_, _) {});
        c.listen(linkStateProvider, (_, _) {});
        c.listen(partsWatchProvider, (_, _) {});
        c.read(vehicleProvider.notifier)
          ..setConnected(true)
          ..setVehicleState(VehicleState.parked)
          ..setLocked(false)
          ..setWifi(true);
        async.flushMicrotasks();
        body(async, c, p, c.read(partUpdateProvider('aux').notifier));
        async.flushMicrotasks();
        c.dispose();
      });
    }

    PartUpdateData s(ProviderContainer c) => c.read(partUpdateProvider('aux'));
    final afterStart = PartUpdateNotifier.bootDelay + const Duration(seconds: 5);

    test('is found by its own release file, downloaded on Wi-Fi, checked and ready', () {
      run((async, c, p, n) {
        async.elapse(afterStart);
        expect(p.partChecks, contains('aux-release.json'));
        expect(p.partDownloads, ['aux']);
        expect(s(c).status, PartUpdateStatus.ready);
        expect(log('verify').single, {'part': 'aux', 'sha': true, 'pkg': true, 'build': true, 'sig': true, 'listed': true});
        expect(log('check').single['part'], 'aux');
        // The bell and the home card take it up, with its own name and reason.
        expect(c.read(partsBellProvider), isTrue);
        expect(UpdateCard.partTitle(aux(), s(c)), 'OpenDash Aux 1.4 is ready to install');
        expect(UpdateCard.partBody(aux(), s(c)), contains('keeps the scooter in step'));
      });
    });

    test("is installed through Android's installer, as its own package, after the passcode", () {
      run((async, c, p, n) {
        async.elapse(afterStart);
        n.startInstall();
        expect(p.partInstalls, isEmpty);
        for (final d in [1, 2, 3, 4, 5, 6]) {
          c.read(passcodeGateProvider.notifier).enterDigit(d);
        }
        async.elapse(const Duration(seconds: 2));
        expect(p.partInstalls.single, (path, '$ownPackage.aux'));
        expect(s(c).installed, 4);
        expect(s(c).status, PartUpdateStatus.idle);
        expect(c.read(toastProvider)?.message, 'OpenDash Aux 1.4 installed');
        expect(log('install_result').single, {'part': 'aux', 'result': 'installed', 'installed': 4, 'to': 4});
      });
    });

    test('goes along with an OpenDash update, by package', () {
      run((async, c, p, n) {
        async.elapse(afterStart);
        final o = c.read(otaProvider.notifier);
        o.check();
        async.flushMicrotasks();
        o.startDownload();
        async.elapse(const Duration(seconds: 5));
        o.startInstall();
        for (final d in [1, 2, 3, 4, 5, 6]) {
          c.read(passcodeGateProvider.notifier).enterDigit(d);
        }
        async.elapse(const Duration(seconds: 2));
        expect(p.selfInstallsWithParts.single, {'$ownPackage.aux': path});
      });
    });

    test("is refused when it is not signed with OpenDash's own key", () {
      run((async, c, p, n) {
        async.elapse(afterStart);
        expect(s(c).status, PartUpdateStatus.failed);
        expect(log('verify').single['sig'], isFalse);
        expect(p.deleted, contains(path));
      }, before: (p) => p.apkInfos[path] = const ApkInfo(package: '$ownPackage.aux', versionCode: 4, versionName: '1.4', signer: 'bb22'));
    });

    test('is refused when the list names another signing key: the list cannot vouch for one', () {
      run((async, c, p, n) {
        async.elapse(afterStart);
        expect(s(c).status, PartUpdateStatus.failed);
        expect(s(c).error, contains('another signing key'));
        expect(log('verify').single['listed'], isFalse);
      }, part: aux(signer: 'c' * 64));
    });

    test('is refused when the file is another package', () {
      run((async, c, p, n) {
        async.elapse(afterStart);
        expect(s(c).status, PartUpdateStatus.failed);
        expect(log('verify').single['pkg'], isFalse);
      }, before: (p) => p.apkInfos[path] = const ApkInfo(package: linkEnginePackage, versionCode: 4, versionName: '1.4', signer: own));
    });

    test('withdrawn: nothing is looked for, downloaded or offered', () {
      run((async, c, p, n) {
        async.elapse(afterStart);
        expect(p.partChecks, isEmpty);
        expect(p.partDownloads, isEmpty);
        expect(s(c).bell, isFalse);
      }, part: aux(withdrawn: true));
    });

    test('one that belongs to over-the-air updates follows that switch', () {
      run((async, c, p, n) {
        c.read(linkStateProvider.notifier).setEnabled(false);
        async.elapse(afterStart);
        expect(p.partChecks, isEmpty);
        c.read(linkStateProvider.notifier).setEnabled(true);
        async.elapse(const Duration(seconds: 5));
        expect(p.partChecks, contains('aux-release.json'));
      }, part: aux(needs: 'link'));
    });

    test('it keeps its own file, apart from OpenDash Link and from OpenDash', () {
      expect(PlatformService.partFile('aux'), 'opendash-part-aux.apk');
      expect(PlatformService.partFile('link'), PlatformService.linkUpdateFile);
      expect(PlatformService.partFile('aux'), isNot(PlatformService.selfUpdateFile));
    });
  });
}
