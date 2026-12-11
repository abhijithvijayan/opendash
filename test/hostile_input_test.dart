import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/models/catalog_format.dart';
import 'package:opendash/models/ota_shield.dart';
import 'package:opendash/services/analytics_health.dart';
import 'package:opendash/services/head_unit_memory.dart';
import 'package:opendash/services/storage_wear.dart';
import 'package:opendash/state/notices_state.dart';
import 'package:opendash/state/ota_state.dart';
import 'package:opendash/state/tech_pack.dart';
import 'package:opendash/state/terms.dart';
import 'package:opendash/state/theme_handoff.dart';
import 'package:opendash/state/usage_ping.dart';
import 'package:opendash/state/pack_inbox.dart';
import 'package:opendash/theme_pack/pack_format.dart';

/// Everything OpenDash reads from a file or a local reply that someone else
/// could have written: the companion inbox (any adb shell), the stock config
/// files (root), the kernel's files and the diagnostics service's answers.
/// Each parser gets the same damaged input and must answer "unreadable" (or
/// read what it can) without throwing, in bounded time.
final corpus = <String, String>{
  'empty': '',
  'whitespace': ' \n\t ',
  'null': 'null',
  'number': '42',
  'huge number': '1${'0' * 400}',
  'string': '"text"',
  'list': '[1, "a", null, {}]',
  'empty map': '{}',
  'truncated': '{"v":1,"build":12,"sha256":"abc',
  'bom': '﻿{"v":1}',
  'invalid utf-8 as text': String.fromCharCodes([0xC3, 0x28, 0xFF, 0xFE]),
  'control chars': '\u0000\u0001{"v":1}\u0000',
  'deep nesting': '${'[' * 5000}${']' * 5000}',
  'deep maps': '${'{"a":' * 2000}1${'}' * 2000}',
  'duplicate keys': '{"v":1,"v":2,"v":"1"}',
  'wrong types': jsonEncode({
    'v': '1',
    'build': '12',
    'sha256': 12,
    'apk': ['x'],
    'beta': 'yes',
    'theme': 3,
    'terms': '2',
    'handled': 'news',
    'body': {'ping': 1},
    'week': 2026,
    'running': 'true',
    'service': 'x',
    'offers': {'a': 1},
    'features': 'x',
    'tech_pack_features': {'feature': 1},
  }),
  'right keys, extreme values': jsonEncode({
    'v': 1,
    'build': -1,
    'sha256': 'a' * 100000,
    'apk': '../../../../data/data/x',
    'beta': true,
    'theme': 'x' * 100000,
    'terms': 9007199254740991,
    'handled': List.generate(100000, (i) => 'id-$i'),
    'notes': String.fromCharCode(0x202E) * 1000,
  }),
  'big': 'x' * (4 * 1024 * 1024),
  'lines of junk': List.generate(20000, (i) => '$i: -1 kB\tVmRSS:\t\t\u0000').join('\n'),
  'proc-like': 'write_bytes: 18446744073709551616\n/proc/x/io:write_bytes: -5\n/proc/1/io:write_bytes:\n',
};

void main() {
  void survives(String name, Object? Function(String) parse) {
    group(name, () {
      for (final MapEntry(key: label, value: text) in corpus.entries) {
        test(label, () {
          final watch = Stopwatch()..start();
          expect(() => parse(text), returnsNormally);
          expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
        });
      }
    });
  }

  Object? decoded(String text) {
    try {
      return jsonDecode(text);
    } on FormatException {
      return null;
    }
  }

  // The companion inbox.
  survives('release.json', OtaNotifier.incomingRelease);
  survives('channel-pending.json', companionChannelBeta);
  survives('theme-pending.json', companionThemeId);
  survives('a theme pack', (text) => parsePack(utf8.encode(text)));
  survives('theme-pack-pending.json', readPackPending);
  survives('own-picture-pending.json', readOwnPicturePending);
  survives('terms-pending.json', companionTermsVersion);
  survives('notices-pending.json', companionHandledIds);
  survives('usage-pending.json', (t) => stagedUsagePing(decoded(t)));

  // The stock config files.
  for (final list in ['tech_pack_features', 'features']) {
    survives('tech_pack_config.json ($list)', (t) => TechPack.parse(t, list: list, source: 'file'));
  }
  survives('som_application_config.json', SomConfig.tpmsAllowed);

  // The kernel's files and the diagnostics service's answers.
  survives('/proc/self/smaps', AnalyticsHealthSampler.summarizeSmaps);
  survives('/proc/<pid>/io', StorageWear.ioWriteBytes);
  survives('ps + /proc/*/io', HeadUnitWrites.parse);
  survives('dumpsys meminfo', HeadUnitMemory.parse);

  // OTA Shield's port and service, as the platform hands them over.
  survives('OTA Shield report', (t) {
    final v = decoded(t);
    return OtaShieldReport.fromMap(v is Map ? v : {'running': true, 'offers': v, 'service': v});
  });

  // The catalogue is signed, but its parser still must not throw.
  survives('catalog', parseCatalog);
  for (final key in ['themeSources', 'flaggedThemeSources', 'withdrawnPacks']) {
    survives('catalog $key', (t) => parseCatalog('{"schema": 1, "issued": 1, "apps": [], "$key": $t}'));
    survives('catalog $key, one entry', (t) => parseCatalog('{"schema": 1, "issued": 1, "apps": [], "$key": [$t, {"sha256": $t, "space": $t, "id": $t, "url": $t, "key": $t, "name": $t, "reason": $t}]}'));
  }

  test('an OTA Shield report with every field of the wrong type', () {
    final r = OtaShieldReport.fromMap({
      'running': true,
      'blocked': 'x',
      'inBytes': double.infinity,
      'offerCount': [1],
      'offers': [
        {'at': 'x', 'upgrades': 'y'},
        {'upgrades': [{'size': 'big', 'component': 1}, 'z']},
        7,
      ],
      'service': {'step': 1, 'activated': 'yes', 'activation': {'phase': 2, 'error': {}}},
    });
    expect(r.running, isTrue);
    expect(r.blocked, isNull);
    expect(r.inBytes, isNull);
    expect(r.offers, hasLength(2));
    expect(r.offers.last.upgrades.single.bytes, 0);
    expect(r.service?.step, isNull);
    expect(r.service?.activated, isFalse);
  });

  group('the inbox readers take nothing from a damaged file', () {
    for (final MapEntry(key: label, value: text) in corpus.entries) {
      if (label == 'right keys, extreme values') continue;
      test(label, () {
        expect(OtaNotifier.incomingRelease(text), isNull);
        expect(companionChannelBeta(text), isNull);
        expect(companionThemeId(text), isNull);
        expect(companionTermsVersion(text), isNull);
        expect(companionHandledIds(text), isEmpty);
        expect(stagedUsagePing(decoded(text)), isNull);
      });
    }
  });

  test('extreme but well-typed values are bounded', () {
    final text = corpus['right keys, extreme values']!;
    expect(companionHandledIds(text).length, lessThanOrEqualTo(NoticesNotifier.keep));
    expect(stagedUsagePing(decoded(text)), isNull);
  });
}
