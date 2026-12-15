import 'dart:convert';
import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/constants.dart';
import 'package:opendash/models/app_catalog.dart';
import 'package:opendash/models/catalog_format.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/services/mock_platform_service.dart';
import 'package:opendash/services/platform_provider.dart';
import 'package:opendash/services/prefs_service.dart';
import 'package:opendash/state/catalog_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The catalogue fetched from GitHub Pages, against files in
/// `test/fixtures/catalog/` signed with the throwaway key beside them.
void main() {
  const dir = 'test/fixtures/catalog';
  String fx(String name) => File('$dir/$name').readAsStringSync();
  final key = fx('test_key.pub.b64').trim();
  const sigUrl = '$kCatalogUrl.sig';
  final bundled = parseCatalog(CatalogStore.bundledJson)!;
  final bundledIds = [
    ...bundled.apps.map((a) => a['id']),
    CatalogApp.androidSettingsId,
    CatalogApp.stockDashboardId,
  ];

  final mirrorCatalog = '${kMirrorBase.substring(0, kMirrorBase.length - 3)}/catalog/v1/catalog.json';

  setUp(() async {
    AnalyticsLogger.instance.resetForTest();
    SharedPreferences.setMockInitialValues({});
    await PrefsService.init();
  });
  tearDown(() {
    PrefsService.resetForTest();
    CatalogStore.set(mergeCatalog(bundled, bundled));
  });

  List<Map<String, Object?>> log(String evt) => [
    for (final e in AnalyticsLogger.instance.recent('catalog', evt))
      (e['data'] as Map).cast<String, Object?>(),
  ];
  List<String> ids() => [for (final a in appCatalog) a.id];

  void serve(MockPlatformService p, String name, {String? sig}) {
    p.fetchAnswers[kCatalogUrl] = (status: 200, etag: '"$name"', body: fx('$name.json'));
    p.fetchAnswers[sigUrl] = (status: 200, etag: null, body: fx('${sig ?? name}.json.sig'));
  }

  void cache(String name) {
    PrefsService.setString(PrefsKeys.catalogJson, fx('$name.json'));
    PrefsService.setString(PrefsKeys.catalogSig, fx('$name.json.sig'));
  }

  void run(
    void Function(FakeAsync async, ProviderContainer c, MockPlatformService p) body, {
    void Function(MockPlatformService p)? before,
    String? publicKey,
    String? bundledJson,
  }) {
    fakeAsync((async) {
      final p = MockPlatformService();
      before?.call(p);
      final c = ProviderContainer(
        overrides: [
          platformServiceProvider.overrideWithValue(p),
          catalogPublicKeyProvider.overrideWithValue(publicKey ?? key),
          if (bundledJson != null) bundledCatalogProvider.overrideWithValue(bundledJson),
        ],
      );
      c.listen(catalogProvider, (_, _) {});
      async.flushMicrotasks();
      body(async, c, p);
      async.flushMicrotasks();
      c.dispose();
    });
  }

  test('starts from the bundled copy with no cache', () {
    run((async, c, p) {
      expect(ids(), bundledIds);
      expect([for (final a in c.read(catalogProvider)) a.id], bundledIds);
    });
  });

  test('a valid cached copy is used at start', () {
    cache('v2');
    run((async, c, p) {
      expect(ids(), contains('zzz'));
      expect(ids(), isNot(contains('newpipe')));
    });
  });

  test('valid newer copy replaces it', () {
    run(before: (p) => serve(p, 'v2'), (async, c, p) {
      expect(p.fetched, [kCatalogUrl, sigUrl]);
      expect(ids(), contains('zzz'));
      expect(ids(), isNot(contains('newpipe')));
      expect(ids().sublist(ids().length - 2), [CatalogApp.androidSettingsId, CatalogApp.stockDashboardId]);
      expect(c.read(catalogProvider), same(appCatalog));
      expect(PrefsService.getString(PrefsKeys.catalogJson, ''), fx('v2.json'));
      expect(PrefsService.getString(PrefsKeys.catalogSig, ''), fx('v2.json.sig'));
      expect(PrefsService.getString(PrefsKeys.catalogEtag, ''), '"v2"');
      expect(log('loaded').single, {'issued': 2});
    });
  });

  test('an entry that did not change stays the same object', () {
    run((async, c, p) {
      final maps = appCatalog.singleWhere((a) => a.id == 'maps');
      serve(p, 'v2');
      c.read(catalogProvider.notifier).refresh();
      async.flushMicrotasks();
      expect(ids(), contains('zzz'));
      expect(appCatalog.singleWhere((a) => a.id == 'maps'), same(maps));
    });
  });

  test('captive portal page is rejected', () {
    run(
      before: (p) {
        p.fetchAnswers[kCatalogUrl] = (status: 200, etag: null, body: '<html><body>Log in to Wi-Fi</body></html>');
        p.fetchAnswers[sigUrl] = (status: 200, etag: null, body: '<html></html>');
      },
      (async, c, p) {
        expect(ids(), bundledIds);
        expect(log('rejected').single, containsPair('reason', 'parse'));
        expect(PrefsService.has(PrefsKeys.catalogJson), isFalse);
      },
    );
  });

  test('mismatched signature is rejected', () {
    run(before: (p) => serve(p, 'v2', sig: 'v3'), (async, c, p) {
      expect(ids(), bundledIds);
      expect(log('rejected').single, containsPair('reason', 'signature'));
      expect(PrefsService.has(PrefsKeys.catalogJson), isFalse);
    });
  });

  test('older copy is rejected', () {
    cache('v3');
    run(before: (p) => serve(p, 'v2'), (async, c, p) {
      expect(ids(), isNot(contains('zzz')));
      expect(log('rejected').single, {'issued': 2, 'reason': 'older'});
      expect(PrefsService.getString(PrefsKeys.catalogJson, ''), fx('v3.json'));
      expect(PrefsService.getString(PrefsKeys.catalogSig, ''), fx('v3.json.sig'));
    });
  });

  // v2's apps (zzz, no newpipe) as a build that carries issued 5.
  String bundled5() => jsonEncode({...jsonDecode(fx('v2.json')) as Map<String, Object?>, 'issued': 5});

  test('a tampered cache is not used', () {
    cache('v2');
    PrefsService.setString(PrefsKeys.catalogSig, fx('v3.json.sig'));
    run((async, c, p) {
      expect(ids(), bundledIds);
    });
  });

  // A new key in a new build: the file on Pages is the same bytes, only its
  // signature changed, so asking with the old ETag would get a 304.
  test('a kept copy that no longer verifies is fetched again in full', () {
    cache('v2');
    PrefsService.setString(PrefsKeys.catalogSig, fx('v3.json.sig'));
    PrefsService.setString(PrefsKeys.catalogEtag, '"v2"');
    run(before: (p) => serve(p, 'v2'), (async, c, p) {
      expect(p.fetched, [kCatalogUrl, sigUrl]);
      expect(log('unchanged'), isEmpty);
      expect(log('loaded').single, {'issued': 2});
      expect(ids(), contains('zzz'));
      expect(PrefsService.getString(PrefsKeys.catalogSig, ''), fx('v2.json.sig'));
    });
  });

  test('newer bundled copy beats older cache', () {
    cache('v3');
    run(bundledJson: bundled5(), (async, c, p) {
      expect(ids(), contains('zzz'));
      expect(ids(), isNot(contains('newpipe')), reason: 'the signed cache, issued 3, is older');
    });
  });

  test('a cache that does not parse is not used', () {
    cache('v0');
    run((async, c, p) {
      expect(ids(), bundledIds);
    });
  });

  test('fetched copy older than bundled is rejected', () {
    run(bundledJson: bundled5(), before: (p) => serve(p, 'v4'), (async, c, p) {
      expect(log('rejected').single, {'issued': 4, 'reason': 'older'});
      expect(ids(), isNot(contains('newpipe')));
      expect(PrefsService.has(PrefsKeys.catalogJson), isFalse);
    });
  });

  test('304 keeps everything', () {
    run(before: (p) => serve(p, 'v2'), (async, c, p) {
      final before = appCatalog;
      c.read(catalogProvider.notifier).refresh();
      async.flushMicrotasks();
      expect(p.fetched, [kCatalogUrl, sigUrl, kCatalogUrl], reason: 'no signature fetched for a 304');
      expect(log('unchanged').single, {'issued': 2});
      expect(appCatalog, same(before));
      expect(PrefsService.getString(PrefsKeys.catalogJson, ''), fx('v2.json'));
    });
  });

  test('looks again every six hours', () {
    run(before: (p) => serve(p, 'v2'), (async, c, p) {
      expect(p.fetched, [kCatalogUrl, sigUrl]);
      async.elapse(CatalogNotifier.refreshEvery - const Duration(minutes: 1));
      expect(p.fetched, hasLength(2));
      async.elapse(const Duration(minutes: 2));
      expect(p.fetched, hasLength(3));
    });
  });

  // A revocation should reach a dashboard that missed one look well before
  // the next six-hourly one.
  test('a look that gets no answer is tried once more after fifteen minutes, and no more', () {
    run((async, c, p) {
      // GitHub Pages, then the mirror beside the build's own mirror source.
      expect(p.fetched, [kCatalogUrl, mirrorCatalog]);
      async.elapse(CatalogNotifier.retryAfter - const Duration(minutes: 1));
      expect(p.fetched, hasLength(2));
      async.elapse(const Duration(minutes: 2));
      expect(p.fetched, hasLength(4), reason: 'the retry');
      async.elapse(CatalogNotifier.refreshEvery - CatalogNotifier.retryAfter - const Duration(minutes: 2));
      expect(p.fetched, hasLength(4), reason: 'a failed retry waits for the next look');
      expect([for (final e in log('rejected')) e['reason']], ['unreachable', 'unreachable']);
    });
  });

  test('a signature from another copy of the file is tried again, and the right one taken', () {
    run(before: (p) => serve(p, 'v2', sig: 'v3'), (async, c, p) {
      expect(log('rejected').single, containsPair('reason', 'signature'));
      serve(p, 'v2');
      async.elapse(CatalogNotifier.retryAfter + const Duration(seconds: 1));
      expect(log('loaded').single, {'issued': 2});
      expect(ids(), contains('zzz'));
    });
  });

  test('a Wi-Fi login page in its place is tried again', () {
    run(
      before: (p) {
        p.fetchAnswers[kCatalogUrl] = (status: 200, etag: null, body: '<html>Log in to Wi-Fi</html>');
        p.fetchAnswers[sigUrl] = (status: 200, etag: null, body: '<html></html>');
      },
      (async, c, p) {
        serve(p, 'v2');
        async.elapse(CatalogNotifier.retryAfter + const Duration(seconds: 1));
        expect(log('loaded').single, {'issued': 2});
      },
    );
  });

  test('an older copy is an answer: not tried again before the next look', () {
    cache('v3');
    run(before: (p) => serve(p, 'v2'), (async, c, p) {
      expect(log('rejected').single, containsPair('reason', 'older'));
      async.elapse(const Duration(hours: 1));
      expect(p.fetched, hasLength(2));
    });
  });

  test('joining Wi-Fi looks again once the link settles, once for a link that drops and comes back', () {
    run(before: (p) => serve(p, 'v2'), (async, c, p) {
      final v = c.read(vehicleProvider.notifier);
      expect(p.fetched, hasLength(2));
      v.setWifi(false);
      v.setWifi(true);
      async.elapse(CatalogNotifier.wifiSettle - const Duration(seconds: 1));
      v.setWifi(false);
      v.setWifi(true);
      async.elapse(CatalogNotifier.wifiSettle - const Duration(seconds: 1));
      expect(p.fetched, hasLength(2), reason: 'the link is still settling');
      async.elapse(const Duration(seconds: 2));
      expect(p.fetched, hasLength(3));
      expect(log('unchanged').single, {'issued': 2});
    });
  });

  test('required ids can be hidden, not deleted', () {
    CatalogDoc without(String id) => CatalogDoc(schema: 1, issued: 2, apps: [for (final e in bundled.apps) if (e['id'] != id) e]);
    final maps = mergeCatalog(without('maps'), bundled).singleWhere((a) => a.id == 'maps');
    expect(maps.hidden, isTrue);
    // No longer read by id since OTA Shield's retirement (2026-12-15).
    expect(mergeCatalog(without('ota-shield'), bundled).map((a) => a.id), isNot(contains('ota-shield')));
  });

  test('an app a rider has stays when the catalogue drops it, hidden; the catalogue wins where it has the app', () {
    final weather = appCatalog.singleWhere((a) => a.id == 'weather');
    final browser = appCatalog.singleWhere((a) => a.id == 'browser');
    final oldBrowser = {...browser.toJson(), 'description': 'an old description'};
    run(
      before: (p) {
        PrefsService.setString('${PrefsKeys.appEntry}.weather', jsonEncode(weather.toJson()));
        PrefsService.setString('${PrefsKeys.appEntry}.browser', jsonEncode(oldBrowser));
        PrefsService.setString('${PrefsKeys.appEntry}.broken', '{"id": "broken"}');
        serve(p, 'no_weather');
      },
      (async, c, p) {
        expect(log('loaded').single, {'issued': 5});
        final kept = appCatalog.singleWhere((a) => a.id == 'weather');
        expect(kept.hidden, isTrue);
        expect(kept.package, weather.package);
        expect(appCatalog.singleWhere((a) => a.id == 'browser').description, browser.description);
        expect(ids(), isNot(contains('broken')));
      },
    );
  });

  test('mergeCatalog appends what it is given to remember after the catalogue, hidden', () {
    final doc = parseCatalog(fx('no_weather.json'))!;
    final weather = appCatalog.singleWhere((a) => a.id == 'weather');
    final browser = appCatalog.singleWhere((a) => a.id == 'browser');
    final merged = mergeCatalog(doc, bundled, remembered: [weather, CatalogApp.fromJson({...browser.toJson(), 'name': 'Old'})]);
    expect(merged.last.id, 'weather');
    expect(merged.last.hidden, isTrue);
    expect(merged.where((a) => a.id == 'browser').single.name, browser.name);
  });

  test('system apps and unreadable entries in a fetched copy are dropped', () {
    run(before: (p) => serve(p, 'odd'), (async, c, p) {
      expect(log('loaded').single, {'issued': 2});
      expect(ids(), bundledIds);
      expect(appCatalog.singleWhere((a) => a.id == CatalogApp.androidSettingsId), same(androidSettingsApp));
    });
  });

  test('an entry that would fail later, at a download, is dropped while the catalogue is read', () {
    final weather = appCatalog.singleWhere((a) => a.id == 'weather').toJson();
    final doc = CatalogDoc(schema: 1, issued: 2, apps: [
      {...weather, 'id': 'bad-abi', 'package': 'p.abi', 'abiAssets': {'arm64-v8a': 7}},
      {...weather, 'id': 'bad-title', 'package': 'p.title', 'releaseTitle': '(v'},
      weather,
    ]);
    final merged = [for (final a in mergeCatalog(doc, bundled)) a.id];
    expect(merged, isNot(contains('bad-abi')));
    expect(merged, isNot(contains('bad-title')));
    expect(merged, contains('weather'));
    expect([for (final e in log('dropped')) e['id']], ['bad-abi', 'bad-title']);
  });

  test('an entry on a channel this build does not know is dropped alone', () {
    final weather = appCatalog.singleWhere((a) => a.id == 'weather').toJson();
    final doc = CatalogDoc(schema: 1, issued: 2, apps: [
      {...weather, 'id': 'odd-channel', 'package': 'p.odd', 'channel': 'nightly'},
      {...weather, 'id': 'beta-app', 'package': 'p.beta', 'channel': 'beta'},
      weather,
    ]);
    final merged = [for (final a in mergeCatalog(doc, bundled)) a.id];
    expect(merged, isNot(contains('odd-channel')));
    expect(merged, containsAll(['beta-app', 'weather']));
    expect([for (final e in log('dropped')) e['id']], ['odd-channel']);
  });

  test('unreachable', () {
    run((async, c, p) {
      expect(ids(), bundledIds);
      expect(log('rejected').single, containsPair('reason', 'unreachable'));
      expect(PrefsService.has(PrefsKeys.catalogJson), isFalse);
      expect(PrefsService.has(PrefsKeys.catalogEtag), isFalse);
    });
  });

  test('no key: nothing is fetched', () {
    run(publicKey: '', before: (p) => serve(p, 'v2'), (async, c, p) {
      expect(p.fetched, isEmpty);
      expect(ids(), bundledIds);
      expect(log('rejected').single, containsPair('reason', 'no-key'));
    });
  });

  // Boot reads the kept copy before anything can verify it
  // (`ThemeWithdrawal.atBoot`): only bytes marked here, on a run that did.
  group('a copy that verifies is marked for the next boot', () {
    test('the kept copy, at start', () {
      cache('v2');
      run((async, c, p) {
        expect(PrefsService.getString(PrefsKeys.catalogVerified, ''), catalogDigest(fx('v2.json')));
      });
    });

    test('a fetched copy', () {
      run(before: (p) => serve(p, 'v2'), (async, c, p) {
        expect(PrefsService.getString(PrefsKeys.catalogVerified, ''), catalogDigest(fx('v2.json')));
      });
    });

    test('a kept copy that no longer verifies loses its mark', () {
      cache('v2');
      PrefsService.setString(PrefsKeys.catalogSig, fx('v3.json.sig'));
      PrefsService.setString(PrefsKeys.catalogVerified, catalogDigest(fx('v2.json')));
      run((async, c, p) {
        expect(PrefsService.has(PrefsKeys.catalogVerified), isFalse);
      });
    });

    test('the digest is of the exact bytes', () {
      expect(catalogDigest('{}'), isNot(catalogDigest('{} ')));
      expect(catalogDigest('{}'), catalogDigest('{}'));
    });
  });

  group('the catalogue from the mirror', () {
    test('mirror is beside each /gh source: the build\'s first, then the catalogue\'s, pins kept', () {
      expect(mirrorCatalog, 'https://opendash-releases.abhijithvijayan.workers.dev/catalog/v1/catalog.json');
      final pin = 'ab' * 32;
      final got = catalogSources(
        [UpdateSource('https://203.0.113.5/gh/', certSha256: pin), UpdateSource(kGitHubApi), UpdateSource(kMirrorBase)],
        builtInUpdateSources(),
      );
      expect(got, <UpdateSource>[
        UpdateSource(kCatalogUrl),
        UpdateSource(mirrorCatalog),
        UpdateSource('https://203.0.113.5/catalog/v1/catalog.json', certSha256: pin),
      ]);
    });

    test('GitHub Pages not answering: the mirror\'s signed copy is taken, logged by its place', () {
      run(
        before: (p) {
          p.fetchAnswers[mirrorCatalog] = (status: 200, etag: '"m"', body: fx('v2.json'));
          p.fetchAnswers['$mirrorCatalog.sig'] = (status: 200, etag: null, body: fx('v2.json.sig'));
        },
        (async, c, p) {
          expect(ids(), contains('zzz'));
          expect(log('loaded').single, {'issued': 2, 'source': 1});
          expect(PrefsService.has(PrefsKeys.catalogEtag), isFalse, reason: "a mirror's ETag is not GitHub's");
          expect(AnalyticsLogger.instance.recent('catalog', 'loaded').toString(), isNot(contains('workers.dev')));
        },
      );
    });

    test('a mirror copy with another signature is refused as any other', () {
      run(
        before: (p) {
          p.fetchAnswers[mirrorCatalog] = (status: 200, etag: null, body: fx('v2.json'));
          p.fetchAnswers['$mirrorCatalog.sig'] = (status: 200, etag: null, body: fx('v3.json.sig'));
        },
        (async, c, p) {
          expect(ids(), bundledIds);
          expect(log('rejected').first, containsPair('reason', 'signature'));
          expect(log('rejected').first, containsPair('source', 1));
        },
      );
    });

    test('the pinned address source the catalogue names is asked with its pin', () {
      final pin = 'cd' * 32;
      run(
        bundledJson: () {
          final doc = jsonDecode(CatalogStore.bundledJson) as Map<String, Object?>;
          return jsonEncode({...doc, 'updateSources': [{'url': 'https://203.0.113.5/gh', 'certSha256': pin}]});
        }(),
        (async, c, p) {
          // The bundled copy is not a verified one: its list is not used for the catalogue.
          expect(p.fetched, [kCatalogUrl, mirrorCatalog]);
        },
      );
    });

    test('UPDATE_IP_SOURCE: a third built-in source, pinned; anything else is absent', () {
      final pin = 'ef' * 32;
      expect(builtInUpdateSources(ipSource: '{"url":"https://198.51.100.7/gh","certSha256":"$pin"}'), <UpdateSource>[
        UpdateSource(kGitHubApi),
        UpdateSource(kMirrorBase),
        UpdateSource('https://198.51.100.7/gh', certSha256: pin),
      ]);
      for (final bad in ['', 'nope', '{"url":"https://198.51.100.7/gh"}', '{"url":"http://198.51.100.7/gh","certSha256":"$pin"}']) {
        expect(builtInUpdateSources(ipSource: bad), hasLength(2), reason: bad);
      }
    });

    test('UPDATE_IP_SOURCE: a JSON array carries several pinned mirrors; unpinned entries are dropped', () {
      final a = 'aa' * 32, b = 'bb' * 32;
      expect(
        builtInUpdateSources(
          ipSource: '[{"url":"https://198.51.100.7/gh","certSha256":"$a"},'
              '{"url":"https://203.0.113.9/gh","certSha256":"$b"}]',
        ),
        <UpdateSource>[
          UpdateSource(kGitHubApi),
          UpdateSource(kMirrorBase),
          UpdateSource('https://198.51.100.7/gh', certSha256: a),
          UpdateSource('https://203.0.113.9/gh', certSha256: b),
        ],
      );
      // a named (unpinned) entry in the array is not trusted as a bare-IP source
      expect(
        builtInUpdateSources(
          ipSource: '[{"url":"https://198.51.100.7/gh","certSha256":"$a"},'
              '{"url":"https://example.com/gh"}]',
        ),
        <UpdateSource>[
          UpdateSource(kGitHubApi),
          UpdateSource(kMirrorBase),
          UpdateSource('https://198.51.100.7/gh', certSha256: a),
        ],
      );
      // an array with nothing usable falls back to just the named sources
      expect(builtInUpdateSources(ipSource: '[{"url":"https://198.51.100.7/gh"}]'), hasLength(2));
      expect(builtInUpdateSources(ipSource: '[]'), hasLength(2));
    });
  });

  group('update sources', () {
    String withSources(Object? sources) {
      final doc = jsonDecode(CatalogStore.bundledJson) as Map<String, Object?>;
      return jsonEncode({...doc, 'updateSources': ?sources});
    }

    final builtIn = (list: <UpdateSource>[UpdateSource(kGitHubApi), UpdateSource(kMirrorBase)], catalog: false);
    void sources(ProviderContainer c, ({List<UpdateSource> list, bool catalog}) want) {
      final got = c.read(updateSourcesProvider);
      expect(got.list, want.list);
      expect(got.catalog, want.catalog);
    }
    final pin = 'AB' * 32;

    test('none named: the build\'s own, GitHub then the mirror, neither pinned', () {
      run((async, c, p) {
        sources(c, builtIn);
        expect(kUpdateSources, [kGitHubApi, kMirrorBase]);
      });
    });

    test('named, every one https: they replace the build\'s list, in their order', () {
      run(bundledJson: withSources(['https://mirror.example.org/gh/', 'https://api.github.com']), (async, c, p) {
        sources(c, (list: <UpdateSource>[UpdateSource('https://mirror.example.org/gh/'), UpdateSource(kGitHubApi)], catalog: true));
      });
    });

    test('a source pinned to its certificate, by address, v4 or v6', () {
      run(
        bundledJson: withSources([
          {'url': 'https://203.0.113.5/gh', 'certSha256': pin},
          {'url': 'https://[2001:db8::5]:8443/gh/', 'certSha256': pin},
          kGitHubApi,
        ]),
        (async, c, p) {
          sources(c, (
            list: <UpdateSource>[
              UpdateSource('https://203.0.113.5/gh', certSha256: pin.toLowerCase()),
              UpdateSource('https://[2001:db8::5]:8443/gh/', certSha256: pin.toLowerCase()),
              UpdateSource(kGitHubApi),
            ],
            catalog: true,
          ));
        },
      );
    });

    for (final bad in <Object?>[
      <String>[],
      ['https://ok.example.org', 'http://plain.example.org'],
      ['https://ok.example.org', 7],
      ['https://user@ok.example.org'],
      'https://ok.example.org',
      [{'url': 'http://203.0.113.5/gh', 'certSha256': 'ab' * 32}],
      [{'url': 'https://203.0.113.5/gh', 'certSha256': 'ab' * 31}],
      [{'url': 'https://203.0.113.5/gh', 'certSha256': 'zz' * 32}],
      [{'url': 'https://203.0.113.5/gh', 'extra': 1}],
      ['https://ok.example.org', {'certSha256': 'ab' * 32}],
    ]) {
      test('$bad changes nothing', () {
        run(bundledJson: withSources(bad), (async, c, p) {
          sources(c, builtIn);
        });
      });
    }
  });
}
