import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/constants.dart' show appVersion;
import 'package:opendash/models/app_catalog.dart';
import 'package:opendash/models/catalog_format.dart';
import 'package:opendash/screens/apps/app_icons.dart';
import 'package:opendash/state/notices_state.dart' show noticeApplies;
import 'package:opendash/themes/registry.dart';

/// catalog/catalog.json as it is now: what the App list workflow signs and
/// publishes. Only rules a change has to keep, never which apps are in it,
/// so adding, hiding or changing an app passes. Every other test runs
/// against a frozen copy (test/fixtures/catalog/bundled.json).
void main() {
  final json = File('catalog/catalog.json').readAsStringSync();
  final doc = parseCatalog(json);
  final entries = doc?.apps ?? const <Map<String, Object?>>[];
  final registered = {for (final t in themeRegistry) t.id};
  String id(Map<String, Object?> e) => '${e['id']}';

  test('parses as a catalogue this build reads', () {
    expect(doc, isNotNull);
  });

  test('every entry reads, its patterns included', () {
    for (final e in entries) {
      expect(() => CatalogApp.fromJson(e), returnsNormally, reason: id(e));
    }
  });

  test('ids and packages are each used once', () {
    final ids = entries.map(id).toList();
    final packages = entries.map((e) => e['package']).toList();
    expect(ids.toSet(), hasLength(ids.length));
    expect(packages.toSet(), hasLength(packages.length));
  });

  test('the apps the code reads by id, and those of the last build that carried the list, are all there', () {
    final ids = entries.map(id).toSet();
    expect(ids, containsAll(kRequiredCatalogIds), reason: 'these may be hidden, not removed');
    expect(ids, containsAll(kLegacyCatalogIds), reason: 'these may be hidden, not removed');
  });

  test('no system app: only the build adds those', () {
    for (final e in entries) {
      expect(e['systemApp'], isNot(true), reason: id(e));
      expect(id(e), isNot(anyOf(CatalogApp.androidSettingsId, CatalogApp.stockDashboardId)));
    }
  });

  test('every app is pinned to a signing certificate and released where OpenDash can look', () {
    for (final app in entries.map(CatalogApp.fromJson)) {
      expect(app.signer, matches(RegExp(r'^[0-9a-f]{64}$')), reason: '${app.id}: lower-case hex, as Android reports it');
      // The empty-input digest was the mock's placeholder; never a pin.
      expect(app.signer, isNot('e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855'), reason: app.id);
      expect(app.description, isNotEmpty, reason: '${app.id}: shown on its tile');
      // An outside app is listed, not installed: nothing to fetch.
      if (app.outside) continue;
      // The two release hosts Kotlin knows the API of (`releasesApi`).
      // GitHub, Codeberg, or Mozilla's archive (MozillaArchive.kt), which
      // only a build that reads it may be offered.
      expect(app.releaseUrl, matches(RegExp(r'^https://((github\.com|codeberg\.org)/[^/]+/[^/]+|archive\.mozilla\.org/pub/[a-z-]+)/releases$')), reason: app.id);
      if (app.releaseUrl.startsWith('https://archive.mozilla.org/')) {
        expect(app.minOpenDash, greaterThanOrEqualTo(59976), reason: '${app.id}: older builds cannot read the archive');
      }
      expect(app.license, isNotEmpty, reason: app.id);
    }
  });

  test("every part reads, is OpenDash's own package, and is pinned to OpenDash's release key", () {
    final raw = (jsonDecode(json) as Map)['parts'] as List? ?? const [];
    expect(doc!.parts.length, raw.length, reason: 'an entry that does not read is dropped: fix it, do not ship it');
    expect(doc.parts.map((p) => p.id), contains('link'));
    for (final part in doc.parts) {
      expect(part.package, startsWith('in.abhijithvijayan.opendash.'), reason: part.id);
      expect(part.signer, '25f012a33b86ab2365b480b594998a131fa8e0edc3768c9e258440f98d4ba7ee', reason: '${part.id}: the dashboard installs only what is signed like itself');
      expect(part.name, isNotEmpty);
      // A part is never an app in Apps.
      expect(entries.any((e) => e['package'] == part.package), isFalse, reason: part.id);
    }
  });

  test('outside apps keep their rules', () {
    expect(outsideProblems(doc!), isEmpty);
  });

  test('Google Maps: the community guide while it is not installed, under a map that is not Google\'s', () {
    final maps = entries.map(CatalogApp.fromJson).singleWhere((a) => a.id == 'google-maps');
    expect(maps.outside, isTrue);
    expect(maps.howTo, 'https://t.me/opendash_official/18/52');
    expect(maps.icon, 'map');
    expect(maps.offersHowTo(build: 1 << 30, beta: false), isTrue);
    expect(maps.shownWith(AppStatus.notInstalled, build: 1 << 30, beta: false), isFalse, reason: 'no install tile');
  });

  test('Waze is rideable but is not offered by the store', () {
    final waze = entries.map(CatalogApp.fromJson).singleWhere((a) => a.id == 'waze');
    expect(waze.package, 'com.waze');
    expect(waze.signer, '03637f6c5d8f604e6fdb79a6ffbfa578de4e318f8da22fc6106665247f8807d7');
    expect(waze.outside, isTrue);
    expect(waze.downloadable, isFalse);
    expect(waze.usableWhileRiding, isTrue);
    expect(waze.recommended, isFalse);
    expect(waze.shownWith(AppStatus.notInstalled, build: 1 << 30, beta: true), isFalse);
    expect(waze.shownWith(AppStatus.installed, build: 1 << 30, beta: true), isTrue);
  });

  // The owner's scooter, 2026-12-21: Store offered Brave on 0.6.0-beta.39.
  // 2026-12-24: hidden and replaced, as its retirement went unseen.
  test('Brave is offered to no build, and stays shown where it is installed', () {
    final brave = entries.map(CatalogApp.fromJson).singleWhere((a) => a.id == 'brave');
    expect(brave.beforeOpenDash, 59976);
    expect(brave.shownWith(AppStatus.notInstalled, build: 59975, beta: true), isFalse);
    expect(brave.shownWith(AppStatus.notInstalled, build: 59989, beta: true), isFalse);
    expect(brave.shownWith(AppStatus.installed, build: 59989, beta: true), isTrue);
    expect(CatalogApp.fromJson(brave.toJson()).beforeOpenDash, 59976);
    expect(brave.replacedBy, 'firefox-focus');
  });

  test('a replaced entry is hidden (what a build before replacedBy reads), names a replacement that is offered, and says so in words', () {
    final apps = entries.map(CatalogApp.fromJson).toList();
    final replaced = apps.where((a) => a.replacedBy.isNotEmpty).toList();
    expect(replaced.map((a) => a.id), containsAll(['android-auto', 'carplay', 'brave']));
    for (final old in replaced) {
      expect(old.hidden, isTrue, reason: '${old.id}: hidden is how a build before replacedBy stops offering it');
      expect(old.revoked, isFalse, reason: '${old.id}: replaced, not withdrawn: a rider who keeps it keeps its updates');
      final replacement = replacementOf(old, apps);
      expect(replacement, isNotNull, reason: '${old.id}: names ${old.replacedBy}, which must be an app OpenDash installs');
      expect(replacement!.hidden || replacement.replacedBy.isNotEmpty, isFalse, reason: '${old.id}: its replacement is offered');
      expect(replacement.projection, old.projection, reason: '${old.id}: takes its place in the same part of Apps');
      // The words are all a build before the field shows of it.
      final name = replacement.appName.isEmpty ? replacement.name : replacement.appName;
      expect(old.description, startsWith('Replaced by $name'), reason: old.id);
      // Two tiles of one name, beside its replacement, on any build.
      expect(old.name, isNot(replacement.name), reason: old.id);
    }
  });

  test("OpenDash's own projection apps take Headunit Revived's and DiPlay's place, signed with OpenDash's key", () {
    final apps = {for (final a in entries.map(CatalogApp.fromJson)) a.id: a};
    for (final (id, old, package) in [
      ('openauto', 'android-auto', 'in.abhijithvijayan.opendash.auto'),
      ('openplay', 'carplay', 'in.abhijithvijayan.opendash.play'),
    ]) {
      final app = apps[id]!;
      expect(app.package, package);
      expect(app.signer, '25f012a33b86ab2365b480b594998a131fa8e0edc3768c9e258440f98d4ba7ee');
      expect(app.projection, isTrue);
      expect(app.recommended, isTrue);
      expect(app.minOpenDash, 0, reason: 'any OpenDash can install and open it');
      expect(app.shownWith(AppStatus.notInstalled, build: kFirstCatalogBuild, beta: false), isTrue);
      expect(app.icon, apps[old]!.id, reason: 'the glyph its tile had');
      expect(apps[old]!.replacedBy, id);
      expect(RegExp('^${app.asset}\$').hasMatch('${id == 'openauto' ? 'opendash-auto' : 'opendash-play'}-1.2.0.apk'), isTrue);
    }
  });

  group('the outside app rules catch', () {
    final app = <String, Object?>{
      'id': 'own-maps',
      'name': 'Maps',
      'package': 'org.example.maps',
      'description': 'd',
      'signer': 'ab' * 32,
      'usableWhileRiding': true,
    };
    List<String> check(Map<String, Object?> e) => outsideProblems(CatalogDoc(schema: 1, issued: 1, apps: [e]));

    test('nothing in a good entry, or in one OpenDash installs', () {
      expect(check(app), isEmpty);
      expect(check({...app, 'releaseUrl': 'https://github.com/a/b/releases', 'license': 'MIT'}), isEmpty);
    });

    test('an entry without its developer\'s key, which this build drops', () {
      expect(check({...app}..remove('signer')), isNotEmpty);
      expect(() => CatalogApp.fromJson({...app}..remove('signer')), throwsFormatException);
    });

    test('a field only an install reads', () {
      for (final field in ['asset', 'abiAssets', 'releaseTitle', 'previews', 'skipVersions', 'maxVersion', 'license', 'comingSoon']) {
        expect(check({...app, field: field == 'abiAssets' ? {'arm64-v8a': 'x'} : 'x'}), isNotEmpty, reason: field);
      }
    });

    test('a howTo that is not https, or on an app OpenDash installs', () {
      expect(check({...app, 'howTo': 'https://t.me/x/1'}), isEmpty);
      expect(check({...app, 'howTo': 'http://t.me/x/1'}), isNotEmpty);
      expect(check({...app, 'howTo': 1}), isNotEmpty);
      expect(check({...app, 'releaseUrl': 'https://github.com/a/b/releases', 'license': 'MIT', 'howTo': 'https://t.me/x/1'}), isNotEmpty);
    });

    test('a build before outside apps drops the entry, not the list', () {
      // What 0.6.0 reads: releaseUrl and license required.
      expect(() => (app['releaseUrl'] as String?)!, throwsA(isA<TypeError>()));
      final read = CatalogApp.fromJson(app);
      expect(read.outside, isTrue);
      expect(read.downloadable, isFalse);
      expect(read.shownWith(AppStatus.notInstalled, build: 1 << 30, beta: true), isFalse, reason: 'nothing to offer');
      expect(read.shownWith(AppStatus.installed, build: 1 << 30, beta: true), isTrue);
    });
  });

  test('asset patterns name an APK', () {
    for (final app in entries.map(CatalogApp.fromJson)) {
      for (final pattern in [app.asset, ...app.abiAssets.values].where((p) => p.isNotEmpty)) {
        expect(pattern, endsWith(r'\.apk'), reason: app.id);
      }
    }
  });

  test('an icon names a glyph the painter draws', () {
    for (final app in entries.map(CatalogApp.fromJson)) {
      if (app.icon.isNotEmpty) expect(AppIcon.glyphs, contains(app.icon), reason: app.id);
    }
  });

  test('the build carries this list, under a raised issued if it changed', () {
    // The same as CI's `catalog_embed.dart --check`, here so a local run
    // says it too: a change left under the old number loses to the copy
    // riders hold (2026-12-01: the new beta themes, read as stable).
    final r = Process.runSync('dart', ['run', 'tool/catalog_embed.dart', '--check']);
    expect(r.exitCode, 0, reason: '${r.stderr}');
  });

  test('every flagged entry is shown in full, matches by something, and never matches an app OpenDash offers', () {
    final raw = (jsonDecode(json) as Map)['flagged'] as List? ?? const [];
    expect(doc!.flagged.length, raw.length, reason: 'an entry without id, name or reason is dropped');
    for (final f in doc.flagged) {
      final keys = f['signers'], names = f['packages'], prefixes = f['packagePrefixes'];
      expect([keys, names, prefixes].any((l) => l is List && l.isNotEmpty), isTrue, reason: id(f));
      expect(f['severity'], anyOf(isNull, 'warn', 'remove'), reason: '${id(f)}: severity is warn or remove (a build reads any other word as warn)');
      if (keys is List) {
        for (final k in keys) {
          expect(k, matches(RegExp(r'^[0-9a-f]{64}$')), reason: '${id(f)}: a certificate SHA-256, lowercase hex');
        }
      }
    }
    // A revoked entry is offered to nobody and not updated: a retired app
    // (OTA Shield, 2026-12-15) keeps its entry and is flagged for removal.
    for (final e in entries) {
      final signer = e['signer'] is String ? [e['signer'] as String] : null;
      expect(flaggedFor(doc.flagged, '${e['package']}', signer), e['revoked'] == true ? isNotNull : isNull, reason: id(e));
    }
  });

  group('flaggedFor', () {
    final flagged = <Map<String, Object?>>[
      {'id': 'x', 'name': 'X', 'reason': 'r', 'signers': ['ab' * 32], 'packagePrefixes': ['com.x.'], 'packages': ['org.y']},
    ];
    test('by certificate, whatever the package', () => expect(flaggedFor(flagged, 'any.name', ['AB' * 32])?['id'], 'x'));
    test('by package prefix or name', () {
      expect(flaggedFor(flagged, 'com.x.home', null)?['id'], 'x');
      expect(flaggedFor(flagged, 'org.y', null)?['id'], 'x');
    });
    test('nothing else', () {
      expect(flaggedFor(flagged, 'com.xy', ['cd' * 32]), isNull);
      expect(flaggedFor(const [], 'com.x.home', null), isNull);
    });
    test('severity: remove, else warn', () {
      expect(flagSeverity({'severity': 'remove'}), 'remove');
      expect(flagSeverity({'severity': 'warn'}), 'warn');
      expect(flagSeverity({}), 'warn');
      expect(flagSeverity({'severity': 'urgent'}), 'warn', reason: 'an unknown word is warn');
      expect(flagSeverity({'severity': 2}), 'warn');
    });
    test('an entry without a name or reason is dropped when read', () {
      final d = parseCatalog('{"schema":1,"issued":1,"apps":[],"flagged":[{"id":"a"},{"id":"b","name":"B","reason":"r"},3]}');
      expect(d!.flagged.map((f) => f['id']), ['b']);
      expect(parseCatalog('{"schema":1,"issued":1,"apps":[],"flagged":"no"}')!.flagged, isEmpty);
    });
  });

  test('notices: a list, and every one reads (the dashboard drops a bad one in silence; publishing it is refused here)', () {
    final raw = (jsonDecode(json) as Map)['notices'];
    expect(raw, isA<List>(), reason: '"notices": [] when there are none');
    final read = readNotices(doc!.notices);
    expect(read.dropped, isEmpty, reason: 'id, reason: ${read.dropped}');
    expect(read.ignored, isEmpty, reason: 'a part left off (id, part): ${read.ignored}');
  });

  test('notices an older OpenDash cannot read right carry the minVersion that keeps it off', () {
    expect(noticeAuthorProblems(doc!.notices), isEmpty);
  });

  test("a notice about an unofficial copy reaches that copy's dash or the phones beside it, never an OpenDash dash", () {
    final copies = readNotices(doc!.notices).notices.where((n) => n.id.startsWith('unofficial-')).toList();
    bool onDash(CatalogNotice n, String version) =>
        n.onDash && noticeApplies(n, version: version, beta: false, generation: '1', moveOs: 4, now: DateTime(2027));
    for (final n in copies) {
      for (final v in [appVersion, '0.6.0-beta.7', '0.6.3', '0.7.0-beta.1', '1.0.0']) {
        expect(onDash(n, v), isFalse, reason: '${n.id} on OpenDash $v');
      }
      // The companion judges a `both` notice by the dash's Android build: a
      // copy built without one is 1, every OpenDash release far above 100.
      if (n.onPhone) expect(n.maxVersion, '0.0.1', reason: n.id);
    }
    expect(copies.where((n) => onDash(n, '1.0.0-beta.0')).map((n) => n.id), ['unofficial-ritdash-1-0-0-beta-0']);
  });

  test('the companion installed on the scooter is warned about, as the phone app it is', () {
    final f = flaggedFor(doc!.flagged, 'in.abhijithvijayan.opendash.companion', null);
    expect(f?['id'], 'companion-on-scooter');
    expect(flaggedFor(doc.flagged, 'in.abhijithvijayan.opendash', null), isNull);
    expect(flaggedFor(doc.flagged, 'in.abhijithvijayan.opendash.helper', null), isNull);
  });

  test('links: only the names a build shows or follows, each an https address', () {
    final raw = (jsonDecode(json) as Map)['links'];
    if (raw == null) return;
    expect(raw, isA<Map>());
    for (final MapEntry(:key, :value) in (raw as Map).entries) {
      expect([...kFollowLinkNames, ...kPageLinkNames], contains(key), reason: 'a build knows only $kFollowLinkNames and $kPageLinkNames');
      expect(value is String && httpsAddress(value), isTrue, reason: '$key: an https address');
    }
  });

  test('channels and themes keep their rules', () {
    expect(channelProblems(doc!, registered), isEmpty);
  });

  test('version holds keep their rules', () {
    expect(holdProblems(doc!), isEmpty);
  });

  group('the version hold rules catch', () {
    const app = {'id': 'a', 'name': 'A', 'package': 'a'};
    List<String> check(Map<String, Object?> holds) => holdProblems(CatalogDoc(schema: 1, issued: 1, apps: [{...app, ...holds}]));

    test('nothing in a good entry', () {
      expect(check({}), isEmpty);
      expect(check({'skipVersions': ['1.100.59', '1.100.60-beta1'], 'maxVersion': '1.101.0'}), isEmpty);
    });

    test('a value that is not a version', () {
      expect(check({'skipVersions': ['latest']}), isNotEmpty);
      expect(check({'skipVersions': ['']}), isNotEmpty);
      expect(check({'maxVersion': 'next'}), isNotEmpty);
    });

    test('a value of the wrong type', () {
      expect(check({'skipVersions': '1.100.59'}), isNotEmpty);
      expect(check({'skipVersions': [1]}), isNotEmpty);
      expect(check({'maxVersion': 1}), isNotEmpty);
    });

    test('a version skipped twice, also when written differently', () {
      expect(check({'skipVersions': ['1.100.59', '1.100.59']}), isNotEmpty);
      expect(check({'skipVersions': ['1.100.59', 'v1.100.59']}), isNotEmpty);
    });

    test('maxVersion that is itself skipped', () {
      expect(check({'skipVersions': ['1.99.0'], 'maxVersion': '1.99.0'}), isNotEmpty);
      expect(check({'skipVersions': ['1.99.0-beta1'], 'maxVersion': '1.99.0'}), isEmpty);
    });
  });

  group('the channel and theme rules catch', () {
    const classic = {'id': 'classic', 'name': 'Classic'};
    const apex = {'id': 'apex', 'name': 'Apex', 'minOpenDash': 40000};
    const app = {'id': 'a', 'name': 'A', 'package': 'a'};
    List<String> check({List<Map<String, Object?>> apps = const [app], List<Map<String, Object?>> themes = const [classic, apex]}) =>
        channelProblems(CatalogDoc(schema: 1, issued: 1, apps: apps, themes: themes), const {'classic', 'apex'});

    test('nothing in a good file', () {
      expect(check(), isEmpty);
      expect(check(apps: [{...app, 'channel': 'beta', 'minOpenDash': kFirstChannelBuild}]), isEmpty);
      expect(check(themes: [classic, apex, {'id': 'next', 'name': 'Next', 'channel': 'beta', 'minOpenDash': 40100}]), isEmpty);
      expect(check(themes: [classic, {...apex, 'withdrawn': true, 'message': 'Apex is being fixed.'}]), isEmpty);
    });

    test('a beta app an old build would show', () {
      expect(check(apps: [{...app, 'channel': 'beta'}]), isNotEmpty);
      expect(check(apps: [{...app, 'channel': 'beta', 'minOpenDash': 0}]), isNotEmpty);
      expect(check(apps: [{...app, 'channel': 'beta', 'minOpenDash': kFirstChannelBuild - 1}]), isNotEmpty);
    });

    test('a beta theme an old build would show', () {
      expect(check(themes: [classic, {...apex, 'channel': 'beta'}]), isNotEmpty);
    });

    test('a channel no build knows', () {
      expect(check(apps: [{...app, 'channel': 'nightly'}]), isNotEmpty);
      expect(check(themes: [classic, {...apex, 'channel': 'nightly'}]), isNotEmpty);
    });

    test('classic set to beta, withdrawn or given a minimum', () {
      expect(check(themes: [{...classic, 'channel': 'beta', 'minOpenDash': kFirstChannelBuild}, apex]), isNotEmpty);
      expect(check(themes: [{...classic, 'withdrawn': true}, apex]), isNotEmpty);
      expect(check(themes: [{...classic, 'minOpenDash': 1}, apex]), isNotEmpty);
    });

    test('a registered theme left out', () {
      expect(check(themes: [classic]), isNotEmpty);
      expect(check(themes: [apex]), isNotEmpty);
    });

    test('a theme from a newer build that older builds would show', () {
      expect(check(themes: [classic, apex, {'id': 'next', 'name': 'Next'}]), isNotEmpty);
    });

    test('a theme listed twice', () {
      expect(check(themes: [classic, apex, apex]), isNotEmpty);
    });

    test('a theme field of the wrong type', () {
      expect(check(themes: [classic, {...apex, 'name': 3}]), isNotEmpty);
      expect(check(themes: [classic, {...apex, 'withdrawn': 'yes'}]), isNotEmpty);
      expect(check(themes: [classic, {...apex, 'minOpenDash': '40000'}]), isNotEmpty);
      expect(check(themes: [classic, {...apex, 'message': 1}]), isNotEmpty);
      expect(check(themes: [classic, {...apex, 'blurb': false}]), isNotEmpty);
    });
  });
}

/// What breaks the channel and theme rules in [doc], for a build whose
/// themes are [registered]; empty when nothing does.
List<String> channelProblems(CatalogDoc doc, Set<String> registered) {
  final problems = <String>[];
  for (final (kind, entries) in [('app', doc.apps), ('theme', doc.themes)]) {
    for (final e in entries) {
      final id = '$kind ${e['id']}';
      if (!channelOk(e)) problems.add('$id: channel is "stable" or "beta"');
      // A build before channels ignores `channel` and would show it to
      // everyone; its minimum is what keeps it from them.
      if (isBeta(e) && ((e['minOpenDash'] as int?) ?? 0) < kFirstChannelBuild) {
        problems.add('$id: beta needs minOpenDash >= $kFirstChannelBuild');
      }
    }
  }
  final ids = <String>{};
  for (final t in doc.themes) {
    final id = t['id']! as String;
    if (!ids.add(id)) problems.add('theme $id: listed twice');
    if (t['name'] is! String || (t['name']! as String).isEmpty) problems.add('theme $id: needs a name');
    for (final (field, ok) in [
      ('blurb', t['blurb'] == null || t['blurb'] is String),
      ('message', t['message'] == null || t['message'] is String),
      ('withdrawn', t['withdrawn'] == null || t['withdrawn'] is bool),
      ('minOpenDash', t['minOpenDash'] == null || t['minOpenDash'] is int),
    ]) {
      if (!ok) problems.add('theme $id: $field of the wrong type');
    }
    // A theme this build lacks is from a newer one; an older build must
    // not offer it.
    if (!registered.contains(id) && ((t['minOpenDash'] as int?) ?? 0) <= 0) {
      problems.add('theme $id: not in this build, so it needs a minOpenDash');
    }
  }
  final classic = doc.themes.where((t) => t['id'] == 'classic').firstOrNull;
  // Classic is the fallback every other theme returns to.
  if (classic != null &&
      (isBeta(classic) || classic['withdrawn'] == true || ((classic['minOpenDash'] as int?) ?? 0) != 0)) {
    problems.add('theme classic: stable, never withdrawn, minOpenDash 0');
  }
  for (final id in registered.difference(ids)) {
    problems.add('theme $id: in themeRegistry, missing from themes');
  }
  return problems;
}

/// What breaks the outside app rules in [doc]; empty when nothing does. An
/// entry without a `releaseUrl` is one OpenDash lists and never installs
/// (`CatalogApp.outside`): it needs its developer's key, which is all that
/// tells the copy it means from any other under the name, and carries
/// nothing that only an install reads.
List<String> outsideProblems(CatalogDoc doc) {
  const installOnly = ['asset', 'abiAssets', 'releaseTitle', 'previews', 'skipVersions', 'maxVersion', 'license', 'comingSoon'];
  final problems = <String>[];
  for (final e in doc.apps) {
    final id = 'app ${e['id']}';
    final howTo = e['howTo'];
    if (howTo != null) {
      if (e.containsKey('releaseUrl')) problems.add('$id: howTo is for an outside app; OpenDash installs this one');
      if (howTo is! String || !howTo.startsWith('https://')) problems.add('$id: howTo is an https address');
    }
    if (e.containsKey('releaseUrl')) continue;
    final signer = e['signer'];
    if (signer is! String || !RegExp(r'^[0-9a-f]{64}$').hasMatch(signer)) problems.add('$id: an outside app needs its signer');
    for (final field in installOnly) {
      if (e.containsKey(field)) problems.add('$id: $field means nothing without a releaseUrl');
    }
  }
  return problems;
}

/// What breaks the version hold rules (`skipVersions`, `maxVersion`) in
/// [doc]; empty when nothing does. A value that is not a version would hold
/// nothing, and one held twice over is a slip in the edit.
List<String> holdProblems(CatalogDoc doc) {
  final problems = <String>[];
  bool isVersion(Object? v) => v is String && versionParts(v).numbers.isNotEmpty;
  for (final e in doc.apps) {
    final id = 'app ${e['id']}';
    final skip = e['skipVersions'], max = e['maxVersion'];
    if (skip != null && (skip is! List || !skip.every(isVersion))) problems.add('$id: skipVersions is a list of versions');
    if (max != null && !isVersion(max)) problems.add('$id: maxVersion is a version');
    final versions = [if (skip is List) ...skip.whereType<String>()];
    for (var i = 0; i < versions.length; i++) {
      if (versions.skip(i + 1).any((v) => versionSame(v, versions[i]))) problems.add('$id: ${versions[i]} skipped twice');
    }
    if (max is String && versions.any((v) => versionSame(v, max))) problems.add('$id: maxVersion $max is itself skipped');
  }
  return problems;
}
