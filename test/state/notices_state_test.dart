import 'dart:convert';
import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/models/catalog_format.dart';
import 'package:opendash/providers/stock_profile.dart';
import 'package:opendash/models/scooter_model.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/services/mock_platform_service.dart';
import 'package:opendash/services/platform_provider.dart';
import 'package:opendash/services/prefs_service.dart';
import 'package:opendash/services/rider_prefs.dart';
import 'package:opendash/services/trusted_clock.dart';
import 'package:opendash/state/catalog_state.dart';
import 'package:opendash/state/notices_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  CatalogNotice notice(Map<String, Object?> extra, {int order = 0}) =>
      readNotice({'id': 'n$order', 'kind': 'info', 'title': 'T', 'body': 'B', ...extra}, order).notice!;

  bool applies(
    CatalogNotice n, {
    String version = '0.6.0',
    bool beta = false,
    String generation = '1',
    int? moveOs = 4,
    DateTime? now,
  }) =>
      noticeApplies(n, version: version, beta: beta, generation: generation, moveOs: moveOs, now: now ?? DateTime(2026, 12, 15, 12));

  group('targeting', () {
    test('no targeting: everyone, whatever the clock', () {
      final n = notice({});
      expect(applies(n), isTrue);
      expect(noticeApplies(n, version: '0.1.0', beta: true, generation: '', moveOs: null, now: null), isTrue);
    });

    test('OpenDash versions, both ends inclusive, a beta before its release', () {
      final n = notice({'minVersion': '0.6.0', 'maxVersion': '0.6.2'});
      expect(applies(n, version: '0.6.0'), isTrue);
      expect(applies(n, version: '0.6.2'), isTrue);
      expect(applies(n, version: '0.6.3'), isFalse);
      expect(applies(n, version: '0.6.0-beta.4'), isFalse);
      expect(applies(notice({'maxVersion': '0.6.0'}), version: '0.6.0-beta.4'), isTrue);
    });

    test('untilVersion stops once OpenDash is at fixedIn', () {
      final n = notice({'repeat': 'untilVersion', 'fixedIn': '0.6.1', 'kind': 'update'});
      expect(applies(n, version: '0.6.0'), isTrue);
      expect(applies(n, version: '0.6.1-beta.1'), isTrue);
      expect(applies(n, version: '0.6.1'), isFalse);
      expect(applies(n, version: '0.7.0'), isFalse);
    });

    test('channels', () {
      expect(applies(notice({'channels': ['beta']}), beta: false), isFalse);
      expect(applies(notice({'channels': ['beta']}), beta: true), isTrue);
      expect(applies(notice({'channels': ['stable']}), beta: false), isTrue);
    });

    test('generation and MoveOS; an unknown scooter is not aimed at', () {
      final n = notice({'generations': [3], 'moveos': [5]});
      expect(applies(n, generation: '3', moveOs: 5), isTrue);
      expect(applies(n, generation: '1', moveOs: 5), isFalse);
      expect(applies(n, generation: '3', moveOs: 4), isFalse);
      expect(applies(n, generation: '', moveOs: 5), isFalse);
      expect(applies(n, generation: '3', moveOs: null), isFalse);
    });

    test('dates: from its first moment through the last day; never on a clock that cannot be trusted', () {
      final n = notice({'from': '2026-12-10', 'until': '2026-12-20'});
      expect(applies(n, now: DateTime(2026, 12, 9, 23, 59)), isFalse);
      expect(applies(n, now: DateTime(2026, 12, 10)), isTrue);
      expect(applies(n, now: DateTime(2026, 12, 20, 23, 59)), isTrue);
      expect(applies(n, now: DateTime(2026, 12, 21)), isFalse);
      expect(noticeApplies(n, version: '0.6.0', beta: false, generation: '1', moveOs: 4, now: null), isFalse);
    });
  });

  group('show and ifFlagged', () {
    test('an OpenDash before show (0.6.0-beta.5, beta.6) still keeps a phone notice off its dash, by minVersion', () {
      // Such a build ignores `show`: only the targeting it knows decides.
      final n = notice({'show': 'phone', 'minVersion': kFirstNoticeShowVersion});
      expect(applies(n, version: '0.6.0-beta.5'), isFalse);
      expect(applies(n, version: '0.6.0-beta.6'), isFalse);
      expect(noticeAuthorProblems([{'id': 'p', 'kind': 'info', 'title': 'T', 'body': 'B', 'show': 'phone'}]), isNotEmpty,
          reason: 'one without it is refused before publishing');
    });

    test('ifFlagged: only with the app here, and never while unknown or while its own prompt has it', () {
      final n = notice({'ifFlagged': 's1mods', 'minVersion': kFirstNoticeShowVersion});
      expect(flaggedNoticeApplies(n, null), isFalse);
      expect(flaggedNoticeApplies(n, {}), isFalse);
      expect(flaggedNoticeApplies(n, {'s1mods'}), isTrue);
      expect(flaggedNoticeApplies(n, {'s1mods'}, pending: {'s1mods'}), isFalse);
      expect(flaggedNoticeApplies(n, {'s1mods'}, answered: {'s1mods'}), isFalse);
      expect(flaggedNoticeApplies(notice({}), null), isTrue, reason: 'one without ifFlagged is not about an app');
    });

    test('only the handled once notices shown on both surfaces go to the companion', () {
      final all = [
        notice({'show': 'both'}, order: 1),
        notice({}, order: 2),
        notice({'show': 'both', 'repeat': 'untilVersion', 'fixedIn': '9.0.0', 'kind': 'update'}, order: 3),
        notice({'show': 'phone', 'minVersion': '0.7.0'}, order: 4),
      ];
      expect(handledForPhone(all, {'n1', 'n2', 'n3', 'n4', 'other'}), ['n1']);
    });

    test('the companion\'s file: only well-formed ids, v1 only', () {
      expect(companionHandledIds('{"v":1,"handled":["a-1","Bad",2,"b.2"]}'), ['a-1', 'b.2']);
      expect(companionHandledIds('{"v":2,"handled":["a"]}'), isEmpty);
      expect(companionHandledIds('nope'), isEmpty);
      expect(companionHandledIds(jsonEncode({'v': 1, 'handled': List.generate(500, (i) => 'n$i')})), hasLength(NoticesNotifier.keep));
    });
  });

  group('queue', () {
    final all = [
      notice({'kind': 'info'}, order: 0),
      notice({'kind': 'support'}, order: 1),
      notice({'kind': 'critical'}, order: 2),
      notice({'kind': 'warning'}, order: 3),
      notice({'kind': 'update'}, order: 4),
      notice({'kind': 'critical'}, order: 5),
    ];

    test('critical, update, warning, support, info; the newest first within a kind', () {
      expect(noticeQueue(all, applies: (_) => true).map((n) => n.id), ['n5', 'n2', 'n4', 'n3', 'n1', 'n0']);
    });

    test('a once notice answered is gone for good; one put away this stop waits', () {
      final again = notice({'kind': 'update', 'repeat': 'untilVersion', 'fixedIn': '9.0.0'}, order: 9);
      expect(noticeQueue([...all, again], applies: (_) => true, seen: {'n5', 'n9'}, away: {'n2'}).map((n) => n.id),
          ['n9', 'n4', 'n3', 'n1', 'n0'],
          reason: 'n9 repeats: its id being seen does not hold it');
    });

    test('only those that apply', () {
      expect(noticeQueue(all, applies: (n) => n.kind == 'info').map((n) => n.id), ['n0']);
    });
  });

  test('MoveOS as a rider names it: 4.6.x is 4, 5.0.x is 5, a Gen 3\'s 7.x is 5', () {
    StockIdentity id(String v) => StockIdentity(version: v, source: StockIdentity.sourceRead);
    expect(StockProfile.of(id('4.6.14')).moveOs, 4);
    expect(StockProfile.of(id('5.0.2')).moveOs, 5);
    expect(StockProfile.of(id('7.1.30')).moveOs, 5);
  });

  test('answered notices are the head unit\'s, not the rider\'s', () {
    expect(RiderPrefs.device, contains(PrefsKeys.noticesSeen));
    expect(RiderPrefs.perRider, isNot(contains(PrefsKeys.noticesSeen)));
  });

  group('with the catalogue', () {
    const dir = 'test/fixtures/catalog';
    String fx(String name) => File('$dir/$name').readAsStringSync();

    setUp(() async {
      AnalyticsLogger.instance.resetForTest();
      SharedPreferences.setMockInitialValues({});
      await PrefsService.init();
      TrustedClock.resetForTest();
    });
    tearDown(PrefsService.resetForTest);

    test('a signed copy with notices and links: they are read; a bad notice is logged by id and reason, never its text', () {
      fakeAsync((async) {
        final doc = jsonDecode(fx('notices.json')) as Map<String, Object?>;
        (doc['notices'] as List).add({'id': 'bad-one', 'kind': 'info', 'title': 'Secret words', 'body': '<b>x</b>'});
        final json = jsonEncode(doc);
        final p = MockPlatformService();
        final c = ProviderContainer(overrides: [
          platformServiceProvider.overrideWithValue(p),
          bundledCatalogProvider.overrideWithValue(json),
        ]);
        c.listen(catalogProvider, (_, _) {});
        async.flushMicrotasks();
        expect(c.read(catalogNoticesProvider).map((n) => n.id),
            ['shutdown-2027', 'lock-bug-0.6.0', 'gen3-cruise', 'donate-2026', 'beta-channel']);
        expect(c.read(followLinksProvider), kDefaultFollowLinks);
        final dropped = AnalyticsLogger.instance.recent('notices', 'dropped');
        expect(dropped, hasLength(1));
        expect(dropped.single['data'], {'id': 'bad-one', 'reason': 'markup'});
        c.read(catalogNoticesProvider);
        expect(AnalyticsLogger.instance.recent('notices', 'dropped'), hasLength(1), reason: 'once per copy');
        c.dispose();
      });
    });

    test('a fetched copy with notices is taken only with its signature; links from it replace the build\'s', () {
      fakeAsync((async) {
        final p = MockPlatformService();
        final doc = jsonDecode(fx('notices.json')) as Map<String, Object?>;
        p.fetchAnswers[kCatalogUrl] = (status: 200, etag: '"n"', body: fx('notices.json'));
        p.fetchAnswers['$kCatalogUrl.sig'] = (status: 200, etag: null, body: fx('notices.json.sig'));
        final c = ProviderContainer(overrides: [
          platformServiceProvider.overrideWithValue(p),
          catalogPublicKeyProvider.overrideWithValue(fx('test_key.pub.b64').trim()),
        ]);
        c.listen(catalogProvider, (_, _) {});
        async.flushMicrotasks();
        expect(c.read(catalogNoticesProvider), hasLength((doc['notices'] as List).length));
        c.dispose();
      });
    });

    test('a notice changed after signing turns the whole copy away', () {
      fakeAsync((async) {
        final forged = fx('notices.json').replaceFirst('Help keep OpenDash going', 'Send money here now');
        final p2 = MockPlatformService();
        p2.fetchAnswers[kCatalogUrl] = (status: 200, etag: '"f"', body: forged);
        p2.fetchAnswers['$kCatalogUrl.sig'] = (status: 200, etag: null, body: fx('notices.json.sig'));
        final c2 = ProviderContainer(overrides: [
          platformServiceProvider.overrideWithValue(p2),
          catalogPublicKeyProvider.overrideWithValue(fx('test_key.pub.b64').trim()),
        ]);
        c2.listen(catalogProvider, (_, _) {});
        async.flushMicrotasks();
        expect(c2.read(catalogNoticesProvider), isEmpty, reason: 'the frozen bundled copy has none');
        expect(AnalyticsLogger.instance.recent('catalog', 'rejected').last['data'], containsPair('reason', 'signature'));
        c2.dispose();
      });
    });

    test('links the catalogue names win over the build\'s; none named keeps the build\'s', () {
      fakeAsync((async) {
        final doc = jsonDecode(fx('notices.json')) as Map<String, Object?>;
        doc['links'] = {'youtube': 'https://www.youtube.com/@Other', 'instagram': 'ftp://nope'};
        final c = ProviderContainer(overrides: [
          platformServiceProvider.overrideWithValue(MockPlatformService()),
          bundledCatalogProvider.overrideWithValue(jsonEncode(doc)),
        ]);
        c.listen(catalogProvider, (_, _) {});
        async.flushMicrotasks();
        expect(c.read(followLinksProvider), {'youtube': 'https://www.youtube.com/@Other'});
        c.dispose();
      });
    });
  });
}
