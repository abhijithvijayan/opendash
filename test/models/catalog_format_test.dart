import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/models/catalog_bundled.g.dart';
import 'package:opendash/models/catalog_format.dart';

void main() {
  // The build starts from it: one that does not parse would stop OpenDash.
  test('parses the bundled copy', () {
    final doc = parseCatalog(kBundledCatalogJson)!;
    expect(doc.apps.map((a) => a['id']), containsAll({...kRequiredCatalogIds, ...kLegacyCatalogIds}));
  });

  test('ignores unknown fields', () {
    final doc = parseCatalog('{"schema":1,"issued":2,"x":1,"apps":[{"id":"a","zzz":true}]}');
    expect(doc, isNotNull);
    expect(doc!.issued, 2);
    expect(doc.apps.first['id'], 'a');
  });

  test('rejects a newer schema', () {
    expect(parseCatalog('{"schema":2,"issued":2,"apps":[]}'), isNull);
  });

  test('rejects a schema or issued below 1', () {
    expect(parseCatalog('{"schema":1,"issued":0,"apps":[]}'), isNull);
    expect(parseCatalog('{"schema":1,"issued":-3,"apps":[]}'), isNull);
    expect(parseCatalog('{"schema":0,"issued":2,"apps":[]}'), isNull);
    expect(parseCatalog('{"schema":1,"issued":1,"apps":[]}'), isNotNull);
  });

  test('rejects malformed', () {
    expect(parseCatalog('<html>'), isNull);
    expect(parseCatalog('{}'), isNull);
    expect(parseCatalog('{"schema":1}'), isNull);
    expect(parseCatalog('{"schema":1,"issued":2,"apps":{"id":"a"}}'), isNull);
    expect(parseCatalog('{"schema":1,"issued":2,"apps":["a"]}'), isNull);
    expect(parseCatalog('[1]'), isNull);
  });

  group('theme sources and withdrawn packs', () {
    final key = base64.encode(List.filled(32, 7));
    CatalogDoc doc(Map<String, Object?> extra) => parseCatalog(jsonEncode({'schema': 1, 'issued': 3, 'apps': [], ...extra}))!;

    test('a file without them has none; an older build\'s fields are untouched', () {
      final d = doc({});
      expect(d.themeSources, isEmpty);
      expect(d.flaggedThemeSources, isEmpty);
      expect(d.withdrawnPacks, isEmpty);
    });

    test('recommended sources: a name, an https index, a 32-byte key; the rest dropped one by one', () {
      final d = doc({
        'themeSources': [
          {'name': 'Night shop', 'url': 'https://example.org/themes/index.json', 'key': key, 'blurb': 'Dark themes'},
          {'name': 'No key', 'url': 'https://example.org/index.json'},
          {'name': 'Short key', 'url': 'https://example.org/index.json', 'key': base64.encode([1, 2, 3])},
          {'name': 'Plain http', 'url': 'http://example.org/index.json', 'key': key},
          {'name': '', 'url': 'https://example.org/index.json', 'key': key},
          'not a map',
        ],
      });
      expect(d.themeSources, hasLength(1));
      final s = d.themeSources.single;
      expect((s.name, s.url, s.key, s.blurb), ('Night shop', 'https://example.org/themes/index.json', key, 'Dark themes'));
    });

    test('flagged sources: by key or address, with a reason; remove or warn', () {
      final d = doc({
        'flaggedThemeSources': [
          {'key': key, 'reason': 'Signs packs it did not make', 'severity': 'remove'},
          {'url': 'https://bad.example/index.json', 'reason': 'Pictures riders reported'},
          {'reason': 'Neither'},
          {'key': key},
          {'url': 'https://bad.example/x', 'reason': 'Odd severity', 'severity': 'nuke'},
        ],
      });
      expect([for (final f in d.flaggedThemeSources) (f.key, f.url, f.severity)], [
        (key, null, 'remove'),
        (null, 'https://bad.example/index.json', 'warn'),
        (null, 'https://bad.example/x', 'warn'),
      ]);
    });

    test('withdrawn packs: one file by its hash, or a publisher\'s pack by space and id', () {
      final sha = 'ab' * 32;
      final d = doc({
        'withdrawnPacks': [
          {'sha256': sha, 'message': 'Unreadable at night'},
          {'space': '0123456789abcdef', 'id': 'dusk', 'maxVersion': 2, 'message': 'Fixed in 3'},
          {'space': 'local', 'id': 'neon'},
          {'sha256': 'xyz'},
          {'space': 'nope', 'id': 'dusk'},
          {'space': 'local', 'id': 'Dusk'},
          {'space': 'local', 'id': 'dusk', 'maxVersion': 0},
          {'sha256': sha, 'space': 'local', 'id': 'dusk'},
        ],
      });
      expect(d.withdrawnPacks, hasLength(3));
      CatalogWithdrawnPack? match(String sha256, String id, int version) => withdrawnMatch(d.withdrawnPacks, sha256: sha256, storedId: id, version: version);
      expect(match(sha, 'pack:local/other', 1)?.message, 'Unreadable at night');
      expect(match('cd' * 32, 'pack:0123456789abcdef/dusk', 2)?.message, 'Fixed in 3');
      expect(match('cd' * 32, 'pack:0123456789abcdef/dusk', 3), isNull, reason: 'a version past maxVersion is not withdrawn');
      expect(match('cd' * 32, 'pack:fedcba9876543210/dusk', 1), isNull, reason: 'another publisher\'s dusk');
      expect(match('cd' * 32, 'pack:local/neon', 99)?.message, '', reason: 'no maxVersion: every version');
      expect(match('cd' * 32, 'apex', 1), isNull);
    });
  });

  group('themes', () {
    test('a file without themes still reads, with none', () {
      expect(parseCatalog('{"schema":1,"issued":2,"apps":[]}')!.themes, isEmpty);
    });

    test('themes that are not a list reject the file, as apps do', () {
      expect(parseCatalog('{"schema":1,"issued":2,"apps":[],"themes":{"id":"classic"}}'), isNull);
      expect(parseCatalog('{"schema":1,"issued":2,"apps":[],"themes":"classic"}'), isNull);
    });

    test('a theme entry without a string id is dropped on its own', () {
      final doc = parseCatalog(
        '{"schema":1,"issued":2,"apps":[],"themes":[{"id":"classic","name":"Classic"},{"name":"No id"},{"id":7},"apex",{"id":"apex","zzz":1}]}',
      )!;
      expect(doc.themes.map((t) => t['id']), ['classic', 'apex']);
      expect(doc.themes.last['zzz'], 1);
    });

    test('the bundled copy lists classic stable and apex stable from 0.4.0', () {
      final themes = {for (final t in parseCatalog(kBundledCatalogJson)!.themes) t['id']: t};
      expect(isBeta(themes['classic']!), isFalse);
      expect(themes['classic']!['minOpenDash'] ?? 0, 0);
      expect(isBeta(themes['apex']!), isFalse);
      expect(themes['apex']!['minOpenDash'], 40000);
    });
  });

  group('channel', () {
    test('isBeta only for "beta"', () {
      expect(isBeta(const {'channel': 'beta'}), isTrue);
      expect(isBeta(const {'channel': 'stable'}), isFalse);
      expect(isBeta(const {}), isFalse);
      expect(isBeta(const {'channel': 'Beta'}), isFalse);
    });

    test('channelOk: absent, stable or beta; anything else is not', () {
      expect(channelOk(const {}), isTrue);
      expect(channelOk(const {'channel': 'stable'}), isTrue);
      expect(channelOk(const {'channel': 'beta'}), isTrue);
      expect(channelOk(const {'channel': 'nightly'}), isFalse);
      expect(channelOk(const {'channel': 1}), isFalse);
      expect(channelOk(const {'channel': null}), isFalse);
    });

    test('the first channel-aware build is the first catalogue build', () {
      expect(kFirstChannelBuild, 40001);
      expect(kFirstCatalogBuild, 40001);
    });
  });

  group('visibleOn', () {
    const build = 40010;
    bool on(Map<String, Object?> e, {bool beta = false, int b = build}) => visibleOn(e, beta: beta, build: b);

    // 2026-12-15: Brave retired for builds that can offer Firefox Focus,
    // kept for the ones that cannot read Mozilla's archive. A build before
    // this field never reads it, and keeps showing the entry: what is meant.
    test('beforeOpenDash: shown only to builds below it', () {
      expect(on(const {'id': 'a', 'beforeOpenDash': 59976}, b: 59975), isTrue);
      expect(on(const {'id': 'a', 'beforeOpenDash': 59976}, b: 59976), isFalse);
      expect(on(const {'id': 'a', 'beforeOpenDash': 59976}, b: 60000), isFalse);
      expect(on(const {'id': 'a', 'beforeOpenDash': 'x'}, b: 60000), isTrue, reason: 'not a number: no limit');
    });

    test('a plain entry is visible to every rider', () {
      expect(on(const {'id': 'a'}), isTrue);
      expect(on(const {'id': 'a'}, beta: true), isTrue);
    });

    for (final flag in ['hidden', 'revoked', 'withdrawn']) {
      test('$flag hides it from both channels; false does not', () {
        expect(on({'id': 'a', flag: true}), isFalse);
        expect(on({'id': 'a', flag: true}, beta: true), isFalse);
        expect(on({'id': 'a', flag: false}), isTrue);
      });
    }

    test('beta entries only for a beta rider; stable for both', () {
      const beta = {'id': 'a', 'channel': 'beta'};
      const stable = {'id': 'a', 'channel': 'stable'};
      expect(on(beta), isFalse);
      expect(on(beta, beta: true), isTrue);
      expect(on(stable), isTrue);
      expect(on(stable, beta: true), isTrue);
    });

    test('minOpenDash against the build', () {
      const e = {'id': 'a', 'minOpenDash': build};
      expect(on(e, b: build - 1), isFalse);
      expect(on(e, b: build), isTrue);
      expect(on(e, b: build + 1), isTrue);
      expect(on(const {'id': 'a'}, b: 0), isTrue, reason: 'no minimum is 0');
    });

    test('a beta entry for a newer build waits for both', () {
      const e = {'id': 'a', 'channel': 'beta', 'minOpenDash': build};
      expect(on(e, beta: true, b: build - 1), isFalse);
      expect(on(e, b: build), isFalse);
      expect(on(e, beta: true, b: build), isTrue);
    });
  });

  group('verifies an openssl signature', () {
    const dir = 'test/fixtures/catalog';
    final body = File('$dir/signed.json').readAsBytesSync();
    final sig = File('$dir/signed.json.sig').readAsStringSync();
    final key = File('$dir/test_key.pub.b64').readAsStringSync();

    test('the signed bytes verify', () async {
      expect(await verifyCatalog(body, sig, key), isTrue);
    });

    test('one byte changed does not', () async {
      final tampered = [...body];
      tampered[tampered.length ~/ 2] ^= 1;
      expect(await verifyCatalog(tampered, sig, key), isFalse);
    });

    test('garbage is false, not an exception', () async {
      expect(await verifyCatalog(body, 'not base64!!', key), isFalse);
      expect(await verifyCatalog(body, sig, 'not base64!!'), isFalse);
      expect(await verifyCatalog(body, base64.encode([1, 2, 3]), key), isFalse);
      expect(await verifyCatalog(body, sig, ''), isFalse);
    });
  });

  // Both apps decide with this which installed version is a bad one: OpenDash
  // to go back from it, the companion to say so.
  group('version holds', () {
    test('a version listed in skipVersions is held, by version and not by text', () {
      const e = {'skipVersions': ['1.100.59']};
      expect(versionHeld(e, '1.100.59'), isTrue);
      expect(versionHeld(e, 'v1.100.59'), isTrue, reason: 'a tag carries a v');
      expect(versionHeld(e, '1.100.58'), isFalse);
      expect(versionHeld(e, '1.100.590'), isFalse);
    });

    test('a pre-release label counts: 1.0.0-beta2 is not 1.0.0', () {
      expect(versionHeld(const {'skipVersions': ['1.0.0']}, '1.0.0-beta2'), isFalse);
      expect(versionHeld(const {'skipVersions': ['1.0.0-beta2']}, '1.0.0-beta2'), isTrue);
      expect(versionHeld(const {'skipVersions': ['1.0.0-beta2']}, '1.0.0'), isFalse);
      expect(versionHeld(const {'skipVersions': ['4.10-beta2']}, '4.10-Beta2'), isTrue);
    });

    test("a build name is not a label: Organic Maps' tag and its version name are the same version", () {
      expect(versionHeld(const {'skipVersions': ['2026.11.11-39-android']}, '2026.11.11-39-Web'), isTrue);
    });

    test('anything newer than maxVersion is held; maxVersion itself is not', () {
      const e = {'maxVersion': '1.99.0'};
      expect(versionHeld(e, '1.99.0'), isFalse);
      expect(versionHeld(e, '1.98.9'), isFalse);
      expect(versionHeld(e, '1.99.1'), isTrue);
      expect(versionHeld(e, '2.0'), isTrue);
      expect(versionHeld(e, '1.99.0-beta1'), isFalse, reason: 'a pre-release of it is older');
      expect(versionHeld(const {'maxVersion': '1.99.0-beta1'}, '1.99.0'), isTrue);
    });

    test('a version that is not one is not held by maxVersion: it cannot be compared', () {
      expect(versionHeld(const {'maxVersion': '1.99.0'}, 'mock'), isFalse);
      expect(versionHeld(const {'maxVersion': '1.99.0'}, ''), isFalse);
    });

    test('nothing held without the fields, or with fields of the wrong type', () {
      expect(versionHeld(const {}, '1.0'), isFalse);
      expect(versionHeld(const {'maxVersion': ''}, '9.0'), isFalse);
      expect(versionHeld(const {'skipVersions': '1.0', 'maxVersion': 1}, '1.0'), isFalse);
    });

    test('versionNewer compares numbers, then the label', () {
      expect(versionNewer('5.310.0', '5.303.0'), isTrue);
      expect(versionNewer('0.2.22', '0.2.9'), isTrue);
      expect(versionNewer('4.1.0', '4.1.0-beta2'), isTrue);
      expect(versionNewer('4.0.0', '4.1.0-beta2'), isFalse);
      expect(versionNewer('1.100.59', '1.100.59'), isFalse);
    });
  });

  test('notOlder', () {
    final doc = parseCatalog('{"schema":1,"issued":5,"apps":[]}')!;
    expect(notOlder(doc, 5), isTrue);
    expect(notOlder(doc, 6), isFalse);
  });
}
