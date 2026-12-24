import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/models/app_catalog.dart';
import 'package:opendash/screens/apps/app_icons.dart';

// appCatalog here is the frozen copy every test runs against
// (test/fixtures/catalog/bundled.json, set in flutter_test_config.dart), so
// what these pin is that copy, not catalog/catalog.json: changing the app list
// fails none of them. The real file's rules are test/catalog/.
void main() {
  group('App catalog', () {
    test('catalog has entries', () {
      expect(appCatalog, isNotEmpty);
    });

    test('no duplicate ids', () {
      final ids = appCatalog.map((a) => a.id).toList();
      expect(ids.toSet().length, ids.length);
    });

    test('no duplicate packages among non-coming-soon entries', () {
      final packages = appCatalog.where((a) => !a.comingSoon).map((a) => a.package).toList();
      expect(packages.toSet().length, packages.length);
    });

    test('non-coming-soon entries have a package', () {
      for (final app in appCatalog.where((a) => !a.comingSoon)) {
        expect(app.package, isNotEmpty, reason: '${app.id} package');
        if (app.systemApp) continue;
        expect(app.releaseUrl, isNotEmpty, reason: '${app.id} releaseUrl');
        expect(app.license, isNotEmpty, reason: '${app.id} license');
      }
    });

    test('every downloadable entry is pinned to its developer\'s signing certificate', () {
      final downloadable = appCatalog.where((a) => a.downloadable).toList();
      expect(downloadable.map((a) => a.id), ['android-auto', 'carplay', 'brave', 'browser', 'maps', 'newpipe', 'weather', 'localsend', 'file-manager', 'terminal', 'ota-shield']);
      for (final app in downloadable) {
        expect(app.pinned, isTrue, reason: app.id);
        expect(app.signer, matches(RegExp(r'^[0-9a-f]{64}$')), reason: '${app.id}: lower-case hex, as Android reports it');
        // The two release hosts Kotlin knows the API of (`releasesApi`).
        expect(app.releaseUrl, matches(RegExp(r'^https://(github\.com|codeberg\.org)/[^/]+/[^/]+/releases$')), reason: app.id);
      }
      // One key per developer.
      expect(downloadable.map((a) => a.signer).toSet(), hasLength(downloadable.length));
      // The empty-input digest was the mock's placeholder; it must never be a pin.
      expect(downloadable.map((a) => a.signer), isNot(contains('e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855')));
    });

    test('only phone projection stays up on the move; the file manager and the shell are behind the passcode', () {
      expect(appCatalog.where((a) => a.projection).map((a) => a.id), ['android-auto', 'carplay']);
      expect(appCatalog.firstWhere((a) => a.id == 'file-manager').passcode, isTrue);
      expect(appCatalog.firstWhere((a) => a.id == 'terminal').passcode, isTrue);
    });

    test('a hidden entry is offered to nobody new, but stays for a rider who has it', () {
      final hidden = appCatalog.firstWhere((a) => a.id == 'ota-shield');
      expect(hidden.shownWith(null, build: 0, beta: false), isFalse);
      expect(hidden.shownWith(AppStatus.notInstalled, build: 0, beta: false), isFalse);
      for (final s in AppStatus.values.where((s) => s != AppStatus.notInstalled)) {
        expect(hidden.shownWith(s, build: 0, beta: false), isTrue, reason: s.name);
      }
      expect(appCatalog.where((a) => a.hidden).map((a) => a.id), ['ota-shield']);
    });

    final weather = appCatalog.firstWhere((a) => a.id == 'weather');
    for (final (what, entry) in [
      ('hidden', {...weather.toJson(), 'hidden': true}),
      ('too new', {...weather.toJson(), 'minOpenDash': 999999}),
      ('revoked', {...weather.toJson(), 'revoked': true}),
    ]) {
      test('$what app shows only when installed', () {
        final app = CatalogApp.fromJson(entry);
        expect(app.shownWith(null, build: 500, beta: false), isFalse);
        expect(app.shownWith(AppStatus.notInstalled, build: 500, beta: false), isFalse);
        for (final s in AppStatus.values.where((s) => s != AppStatus.notInstalled)) {
          expect(app.shownWith(s, build: 500, beta: false), isTrue, reason: s.name);
        }
      });
    }

    test('an app for a newer OpenDash shows once the build is new enough', () {
      final app = CatalogApp.fromJson({...weather.toJson(), 'minOpenDash': 600});
      expect(app.shownWith(null, build: 599, beta: false), isFalse);
      expect(app.shownWith(null, build: 600, beta: false), isTrue);
      expect(weather.shownWith(null, build: 0, beta: false), isTrue);
    });

    test('a beta app is for beta riders; one that is installed stays for everyone', () {
      final beta = CatalogApp.fromJson({...weather.toJson(), 'channel': 'beta', 'minOpenDash': 40001});
      expect(beta.shownWith(null, build: 40001, beta: false), isFalse);
      expect(beta.shownWith(AppStatus.notInstalled, build: 40001, beta: false), isFalse);
      expect(beta.shownWith(null, build: 40001, beta: true), isTrue);
      expect(beta.shownWith(null, build: 40000, beta: true), isFalse);
      for (final s in AppStatus.values.where((s) => s != AppStatus.notInstalled)) {
        expect(beta.shownWith(s, build: 40001, beta: false), isTrue, reason: s.name);
      }
    });

    test('the rider is told where an app comes from', () {
      expect(appCatalog.firstWhere((a) => a.id == 'ota-shield').source, 'Codeberg');
      expect(appCatalog.firstWhere((a) => a.id == 'terminal').source, 'GitHub');
    });

    test('an entry that names its asset names an APK, as a pattern that survives a new version', () {
      for (final app in appCatalog) {
        for (final pattern in [app.asset, ...app.abiAssets.values].where((p) => p.isNotEmpty)) {
          expect(pattern, endsWith(r'\.apk'), reason: app.id);
          expect(() => RegExp(pattern), returnsNormally, reason: app.id);
        }
      }
      bool takes(String pattern, String name) => RegExp('^$pattern\$').hasMatch(name);
      final newpipe = appCatalog.firstWhere((a) => a.id == 'newpipe');
      expect(takes(newpipe.asset, 'NewPipe_v0.29.3.apk'), isTrue);
      expect(takes(newpipe.asset, 'NewPipe_v0.30.0.apk'), isTrue);
      expect(takes(newpipe.asset, 'NewPipe_v0.29.3_apksigner31.apk'), isFalse);
    });

    test('a head unit gets the build for its processor, and the one that runs anywhere otherwise', () {
      bool takes(String pattern, String name) => RegExp('^$pattern\$').hasMatch(name);
      final termux = appCatalog.firstWhere((a) => a.id == 'terminal');
      const universal = 'termux-app_v0.118.3+github-debug_universal.apk';
      const arm64 = 'termux-app_v0.118.3+github-debug_arm64-v8a.apk';
      expect(takes(termux.assetFor(const []), universal), isTrue);
      expect(takes(termux.assetFor(const ['armeabi-v7a', 'armeabi']), universal), isTrue);
      expect(takes(termux.assetFor(const ['arm64-v8a', 'armeabi-v7a', 'armeabi']), arm64), isTrue);
      expect(takes(termux.assetFor(const ['arm64-v8a']), universal), isFalse);
    });

    test('pinned needs a whole certificate digest', () {
      CatalogApp app(String signer) =>
          CatalogApp(id: 'x', name: 'X', package: 'x', description: '', releaseUrl: '', license: '', signer: signer);
      expect(app('a' * 64).pinned, isTrue);
      expect(app('').pinned, isFalse);
      expect(app('abc123').pinned, isFalse);
    });

    test('no version and no file is written into the catalog', () {
      // What is trusted is the signer; which release is newest is GitHub's
      // to say. A version here would need a new OpenDash for every release.
      for (final app in appCatalog) {
        expect(app.releaseUrl, isNot(contains('/download/')), reason: app.id);
        expect(app.releaseUrl, isNot(contains('/tag/')), reason: app.id);
      }
    });

    test('system apps are part of the image and have nothing to download', () {
      final stock = appCatalog.firstWhere((a) => a.id == 'stock-dashboard');
      expect(stock.systemApp, isTrue);
      expect(stock.releaseUrl, isEmpty);
      expect(appCatalog.where((a) => a.systemApp && a.comingSoon), isEmpty);
    });

    test('no placeholder tiles: everything in Apps can be installed or opened', () {
      expect(appCatalog.where((a) => a.comingSoon), isEmpty);
    });

    test('catalog has expected apps', () {
      final ids = appCatalog.map((a) => a.id).toSet();
      expect(ids, containsAll(['android-auto', 'carplay', 'brave', 'browser', 'maps', 'newpipe', 'file-manager', 'terminal', 'stock-dashboard']));
    });
  });

  group('release channel', () {
    CatalogApp app(String id) => appCatalog.firstWhere((a) => a.id == id);
    Release r(String version, {String? title, bool pre = false, String? asset = 'x.apk'}) =>
        Release(version: version, title: title ?? version, prerelease: pre, asset: asset);

    test("an unflagged beta is passed over for the stable release (Headunit Revived's 4.10-beta2)", () {
      final picked = app('android-auto').offered([r('4.10-beta2'), r('4.1.0-beta1'), r('4.0.0'), r('4.0.0-beta2')]);
      expect(picked?.version, '4.0.0');
    });

    test('a flagged pre-release is passed over', () {
      expect(app('terminal').offered([r('0.119.0', pre: true), r('0.118.3')])?.version, '0.118.3');
    });

    test("DiPlay publishes only previews: the newest one is what it offers", () {
      expect(app('carplay').offered([r('0.2.22', pre: true), r('0.2.21', pre: true)])?.version, '0.2.22');
    });

    test('Brave: only a release titled Release, never its nightly or beta, and not one GitHub flags', () {
      final picked = app('brave').offered([
        r('1.102.48', title: 'Nightly v1.102.48 (Chromium 159.0.8154.34)'),
        r('1.101.58', title: 'Beta v1.101.58 (Chromium 159.0.8154.34)', pre: true),
        r('1.100.60', title: 'Release v1.100.60 (Chromium 158.0.8127.92)', pre: true, asset: null),
        r('1.100.59', title: 'Release v1.100.59 (Chromium 158.0.8127.92)'),
      ]);
      expect(picked?.version, '1.100.59');
    });

    test('a release without the APK is passed over, and with none on the channel nothing is offered', () {
      expect(app('browser').offered([r('5.306.0', asset: null), r('5.305.0')])?.version, '5.305.0');
      expect(app('android-auto').offered([r('4.10-beta2'), r('4.1.0-alpha')]), isNull);
    });

    test("Organic Maps' build name is not a pre-release label", () {
      expect(app('maps').offered([r('2026.11.11-39-android')])?.version, '2026.11.11-39-android');
    });

    CatalogApp holding(String id, Map<String, Object?> holds) => CatalogApp.fromJson({...app(id).toJson(), ...holds});

    test('a version in skipVersions is passed over for the next one down', () {
      final browser = holding('browser', {'skipVersions': ['5.306.0', 'v5.305.0']});
      expect(browser.offered([r('5.306.0'), r('5.305.0'), r('5.304.1')])?.version, '5.304.1');
      expect(browser.offered([r('5.307.0'), r('5.306.0')])?.version, '5.307.0', reason: 'a fixed release after it is offered');
    });

    test('nothing newer than maxVersion is offered', () {
      final browser = holding('browser', {'maxVersion': '5.305.0'});
      expect(browser.offered([r('5.307.0'), r('5.306.0'), r('5.305.0'), r('5.304.0')])?.version, '5.305.0');
    });

    test('a skipped release keeps its pre-release apart: skipping 0.2.22 leaves 0.2.22-beta alone', () {
      final carplay = holding('carplay', {'skipVersions': ['0.2.22']});
      expect(carplay.offered([r('0.2.22', pre: true), r('0.2.22-beta1', pre: true)])?.version, '0.2.22-beta1');
    });

    test('with every release held, nothing is offered', () {
      final browser = holding('browser', {'skipVersions': ['5.306.0'], 'maxVersion': '5.300.0'});
      expect(browser.offered([r('5.306.0'), r('5.305.0')]), isNull);
    });

    test('holds read from the file and back; of the wrong type the entry is refused', () {
      final browser = holding('browser', {'skipVersions': ['5.306.0'], 'maxVersion': '5.305.0'});
      expect(browser.skipVersions, ['5.306.0']);
      expect(browser.maxVersion, '5.305.0');
      expect(CatalogApp.fromJson(browser.toJson()).toJson(), browser.toJson());
      expect(app('browser').skipVersions, isEmpty);
      expect(app('browser').maxVersion, '');
      expect(() => holding('browser', {'skipVersions': [5]}), throwsA(anything));
      expect(() => holding('browser', {'skipVersions': '5.306.0'}), throwsA(anything));
      expect(() => holding('browser', {'maxVersion': 5}), throwsA(anything));
    });

    test('holds: whether an installed version is a bad one', () {
      final browser = holding('browser', {'skipVersions': ['5.306.0'], 'maxVersion': '5.400.0'});
      expect(browser.holds('5.306.0'), isTrue);
      expect(browser.holds('5.401.0'), isTrue);
      expect(browser.holds('5.305.0'), isFalse);
      expect(app('browser').holds('5.306.0'), isFalse);
    });
  });


  group('the catalogue file', () {
    CatalogApp app(String id) => appCatalog.firstWhere((a) => a.id == id);

    test('json matches the old constants', () {
      final brave = app('brave');
      expect(brave.abiAssets['arm64-v8a'], r'Bravearm64Universal\.apk');
      expect(brave.releaseTitle, r'^Release v');
      expect(brave.releasesToSearch, 100);
      expect(brave.recommended, isTrue);
      expect(app('ota-shield').hidden, isTrue);
      expect(app('maps').usableWhileRiding, isTrue);
      // The system apps are Dart constants, last, as before.
      expect(appCatalog.map((a) => a.id).skip(appCatalog.length - 2),
          [CatalogApp.androidSettingsId, CatalogApp.stockDashboardId]);
    });

    test('round trip', () {
      for (final a in appCatalog) {
        expect(CatalogApp.fromJson(a.toJson()).toJson(), a.toJson(), reason: a.id);
      }
    });

    // A fetched entry that would throw on first use is refused while it is
    // read, so the catalogue drops it alone (`mergeCatalog`).
    test('an entry whose patterns or ABI builds do not read is refused when read', () {
      final ok = app('brave').toJson();
      for (final (what, bad) in [
        ('an ABI build that is not a name', {...ok, 'abiAssets': {'arm64-v8a': 7}}),
        ('an asset pattern that does not compile', {...ok, 'asset': 'Brave(\\.apk'}),
        ('an ABI pattern that does not compile', {...ok, 'abiAssets': {'arm64-v8a': '[arm'}}),
        ('a title pattern that does not compile', {...ok, 'releaseTitle': '^Release (v'}),
      ]) {
        expect(() => CatalogApp.fromJson(bad), throwsA(anything), reason: what);
      }
      expect(CatalogApp.fromJson(ok).abiAssets, {'arm64-v8a': r'Bravearm64Universal\.apk'});
    });

    test('channel: stable by default, beta kept, anything else refused when read', () {
      final ok = app('brave').toJson()..remove('channel');
      expect(CatalogApp.fromJson(ok).channel, 'stable');
      expect(CatalogApp.fromJson({...ok, 'channel': 'beta'}).channel, 'beta');
      expect(CatalogApp.fromJson({...ok, 'channel': 'beta'}).toJson()['channel'], 'beta');
      expect(() => CatalogApp.fromJson({...ok, 'channel': 'nightly'}), throwsA(anything));
      expect(() => CatalogApp.fromJson({...ok, 'channel': 1}), throwsA(anything));
    });

    test('omitted fields take the constructor defaults', () {
      const url = 'https://github.com/x/x/releases';
      final a = CatalogApp.fromJson({'id': 'x', 'name': 'X', 'package': 'x', 'description': '', 'releaseUrl': url, 'license': ''});
      const b = CatalogApp(id: 'x', name: 'X', package: 'x', description: '', releaseUrl: url, license: '');
      expect(a.toJson(), b.toJson());
      expect(a.releasesToSearch, 15);
      expect(a.requiresPhone, isNull);
      expect(a.channel, 'stable');
    });

    group('replacedBy', () {
      const url = 'https://github.com/x/x/releases';
      final old = <String, Object?>{'id': 'old', 'name': 'Old', 'package': 'o.o', 'description': 'd', 'releaseUrl': url, 'license': 'MIT', 'signer': 'ab' * 32};
      final fresh = <String, Object?>{'id': 'new', 'name': 'New', 'package': 'n.n', 'description': 'd', 'releaseUrl': url, 'license': 'MIT', 'signer': 'cd' * 32};

      test('absent is none, and left out of the file', () {
        final a = CatalogApp.fromJson(old);
        expect(a.replacedBy, isEmpty);
        expect(a.toJson().containsKey('replacedBy'), isFalse);
      });

      test('read, and kept through the file and back', () {
        final a = CatalogApp.fromJson({...old, 'replacedBy': 'new', 'hidden': true});
        expect(a.replacedBy, 'new');
        expect(a.toJson()['replacedBy'], 'new');
        expect(CatalogApp.fromJson(a.toJson()).replacedBy, 'new');
        expect(CatalogApp.fromJson(a.toJson()).toJson(), a.toJson());
      });

      test('of the wrong type the entry is refused, as any field', () {
        expect(() => CatalogApp.fromJson({...old, 'replacedBy': 3}), throwsA(anything));
      });

      test('the replacement is the entry it names, while OpenDash installs it and has not withdrawn it', () {
        final a = CatalogApp.fromJson({...old, 'replacedBy': 'new'});
        final n = CatalogApp.fromJson(fresh);
        expect(replacementOf(a, [a, n]), same(n));
        expect(replacementOf(a, [a]), isNull, reason: 'not in the catalogue');
        expect(replacementOf(a, [a, CatalogApp.fromJson({...fresh, 'revoked': true})]), isNull);
        expect(replacementOf(CatalogApp.fromJson({...old, 'replacedBy': 'old'}), [a]), isNull, reason: 'not itself');
        expect(replacementOf(CatalogApp.fromJson(old), [a, n]), isNull);
        final outside = CatalogApp.fromJson({...fresh}..remove('releaseUrl'));
        expect(replacementOf(a, [a, outside]), isNull, reason: 'nothing OpenDash can install');
      });

      test('a build before the field reads the entry all the same: an unknown field is ignored', () {
        // What 0.6.3 (18fb7ac4) does: _fromJson reads the fields it knows.
        final a = CatalogApp.fromJson({...old, 'replacedBy': 'new', 'somethingLater': {'x': 1}, 'hidden': true});
        expect(a.hidden, isTrue);
        expect(a.shownWith(AppStatus.installed, build: 60300, beta: false), isTrue);
        expect(a.shownWith(AppStatus.notInstalled, build: 60300, beta: false), isFalse);
      });
    });

    group('howTo', () {
      final outside = <String, Object?>{
        'id': 'own-maps',
        'name': 'Maps',
        'package': 'org.example.maps',
        'description': 'd',
        'signer': 'ab' * 32,
        'usableWhileRiding': true,
      };

      test('an https guide is kept, through the file and back', () {
        final a = CatalogApp.fromJson({...outside, 'howTo': 'https://t.me/opendash_official/18/52'});
        expect(a.howTo, 'https://t.me/opendash_official/18/52');
        expect(CatalogApp.fromJson(a.toJson()).howTo, a.howTo);
        expect(a.offersHowTo(build: 1, beta: false), isTrue);
      });

      test('anything but an https address reads as none', () {
        for (final url in ['http://t.me/x/1', 'tg://resolve?domain=x', 'javascript:alert(1)', 'https://', '']) {
          final a = CatalogApp.fromJson({...outside, 'howTo': url});
          expect(a.howTo, isEmpty, reason: url);
          expect(a.offersHowTo(build: 1, beta: false), isFalse, reason: url);
          expect(a.toJson().containsKey('howTo'), isFalse, reason: url);
        }
        expect(() => CatalogApp.fromJson({...outside, 'howTo': 1}), throwsA(anything));
      });

      test('only for an outside app, and as visible as the entry is', () {
        const url = 'https://t.me/x/1';
        final installable = CatalogApp.fromJson({...app('maps').toJson(), 'howTo': url});
        expect(installable.offersHowTo(build: 1, beta: true), isFalse, reason: 'it has an install of its own');
        expect(CatalogApp.fromJson({...outside, 'howTo': url, 'hidden': true}).offersHowTo(build: 1, beta: true), isFalse);
        expect(CatalogApp.fromJson({...outside, 'howTo': url, 'revoked': true}).offersHowTo(build: 1, beta: true), isFalse);
        expect(CatalogApp.fromJson({...outside, 'howTo': url, 'channel': 'beta'}).offersHowTo(build: 1, beta: false), isFalse);
        expect(CatalogApp.fromJson({...outside, 'howTo': url, 'minOpenDash': 9}).offersHowTo(build: 1, beta: true), isFalse);
      });
    });

    testWidgets('unknown id gets the letter tile', (tester) async {
      final zed = CatalogApp.fromJson({
        'id': 'zzz',
        'name': 'Zed',
        'package': 'z.z',
        'description': 'A test app',
        'releaseUrl': 'https://github.com/z/z/releases',
        'license': 'MIT',
      });
      await tester.pumpWidget(Directionality(
        textDirection: TextDirection.ltr,
        child: AppIcon(app: zed, color: const Color(0xFFFFFFFF)),
      ));
      expect(find.text('Z'), findsOneWidget);
    });

    testWidgets('icon names the glyph for an id the painter does not know', (tester) async {
      final twin = CatalogApp.fromJson({...app('maps').toJson(), 'id': 'maps-2', 'name': 'Other', 'icon': 'maps'});
      await tester.pumpWidget(Directionality(
        textDirection: TextDirection.ltr,
        child: AppIcon(app: twin, color: const Color(0xFFFFFFFF)),
      ));
      expect(find.text('O'), findsNothing);
    });
  });

  test('every tile is in the part of Apps that says what it may do', () {
    for (final a in appCatalog) {
      if (a.id == CatalogApp.stockDashboardId) {
        expect(a.section, isNull, reason: 'a link of its own');
      } else if (a.usableWhileRiding) {
        expect(a.section, AppSection.ride, reason: a.id);
      } else if (a.passcode) {
        expect(a.section, AppSection.advanced, reason: '${a.id}: Advanced says each one asks for the passcode');
      } else {
        expect(a.section, AppSection.parked, reason: a.id);
      }
      expect(a.description, isNotEmpty, reason: '${a.id}: shown on its tile');
    }
    expect(appCatalog.where((a) => a.recommended).map((a) => a.id), ['brave']);
  });
}
