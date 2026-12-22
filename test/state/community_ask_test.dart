import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/models/release_notes.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/services/prefs_service.dart';
import 'package:opendash/services/trusted_clock.dart';
import 'package:opendash/models/catalog_format.dart';
import 'package:opendash/state/catalog_state.dart';
import 'package:opendash/state/notices_state.dart';
import 'package:opendash/state/community_ask.dart';
import 'package:opendash/state/prompt_turn.dart';
import 'package:opendash/state/whats_new.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Notices extends NoticesNotifier {
  @override
  NoticesState build() => const NoticesState();
  void answer(String id) => state = NoticesState(seen: {...state.seen, id});
}

class _NoNotes extends WhatsNew {
  @override
  ReleaseNotes? build() => null;
}

/// The community card (owner, 2026-12-22): two days in, then every three
/// days after Not now, until "I've joined" or "Don't ask again".
void main() {
  const url = 'https://t.me/example';
  late ProviderContainer c;
  var calm = true;
  final installed = DateTime(2026, 12, 1, 10);

  ProviderContainer make() => ProviderContainer(overrides: [
        followLinksProvider.overrideWithValue({'telegram': url}),
        homeCalmProvider.overrideWith((ref) => calm),
        whatsNewPendingProvider.overrideWith(_NoNotes.new),
        noticesProvider.overrideWith(_Notices.new),
        catalogNoticesProvider.overrideWithValue(const [
          CatalogNotice(id: 'community-telegram', kind: 'info', title: 'Join', body: '', order: 0, qr: NoticeQr(url: url, caption: '')),
          CatalogNotice(id: 'other', kind: 'info', title: 'Other', body: '', order: 1),
        ]),
      ]);

  setUp(() async {
    AnalyticsLogger.instance.resetForTest();
    TrustedClock.resetForTest();
    SharedPreferences.setMockInitialValues({PrefsKeys.updateFirstTrusted: installed.millisecondsSinceEpoch});
    await PrefsService.init();
    calm = true;
    c = make();
  });
  tearDown(() {
    c.dispose();
    TrustedClock.resetForTest();
  });

  void at(DateTime t) {
    TrustedClock.wall = () => t;
    c.invalidate(communityAskWantedProvider);
  }

  test('not in the first two days; then at a calm stop, on its turn', () {
    at(installed.add(const Duration(days: 1)));
    expect(c.read(communityAskWantedProvider), isNull);
    at(installed.add(const Duration(days: 2, minutes: 1)));
    expect(c.read(communityAskWantedProvider), url);
    expect(c.read(promptWantsProvider(DashPrompt.community)), isTrue);
    calm = false;
    c.invalidate(homeCalmProvider);
    expect(c.read(communityAskWantedProvider), isNull);
  });

  test('Not now: back in three days, and again after that, as often as it takes', () {
    var now = installed.add(const Duration(days: 3));
    at(now);
    for (var i = 0; i < 6; i++) {
      c.read(communityAskProvider.notifier).later();
      at(now.add(const Duration(days: 2)));
      expect(c.read(communityAskWantedProvider), isNull, reason: 'ask $i');
      now = now.add(const Duration(days: 3, minutes: 1));
      at(now);
      expect(c.read(communityAskWantedProvider), url, reason: 'ask $i');
    }
    expect(AnalyticsLogger.instance.recent('community', 'ask').last['data'], {'answer': 'later'});
  });

  for (final (name, answer) in [('joined', 'joined'), ("Don't ask again", 'never')]) {
    test('$name: never again, after a restart too', () {
      at(installed.add(const Duration(days: 3)));
      final ask = c.read(communityAskProvider.notifier);
      answer == 'joined' ? ask.joined() : ask.never();
      expect(c.read(communityAskWantedProvider), isNull);
      c.dispose();
      c = make();
      at(installed.add(const Duration(days: 300)));
      expect(c.read(communityAskWantedProvider), isNull);
      expect(AnalyticsLogger.instance.recent('community', 'ask').single['data'], {'answer': answer});
    });
  }

  test('nothing by a clock that cannot be trusted, and nothing without a community address', () {
    at(DateTime(2020));
    expect(c.read(communityAskWantedProvider), isNull);
    c.dispose();
    c = ProviderContainer(overrides: [
      followLinksProvider.overrideWithValue(const {}),
      homeCalmProvider.overrideWith((ref) => true),
      whatsNewPendingProvider.overrideWith(_NoNotes.new),
    ]);
    at(installed.add(const Duration(days: 30)));
    expect(c.read(communityAskWantedProvider), isNull);
  });

  // The catalogue's community notice and this card asked two days apart on
  // an upgrade from 0.5.0 (emulator, 2026-12-22).
  test("answering the catalogue's community notice counts as Not now", () {
    at(installed.add(const Duration(days: 1)));
    c.read(communityAskProvider);
    (c.read(noticesProvider.notifier) as _Notices).answer('other');
    expect(AnalyticsLogger.instance.recent('community', 'ask'), isEmpty, reason: 'another notice is no answer');
    (c.read(noticesProvider.notifier) as _Notices).answer('community-telegram');
    expect(AnalyticsLogger.instance.recent('community', 'ask').single['data'], {'answer': 'notice'});
    at(installed.add(const Duration(days: 3)));
    expect(c.read(communityAskWantedProvider), isNull, reason: 'not two days after the install, three after the notice');
    at(installed.add(const Duration(days: 4, minutes: 1)));
    expect(c.read(communityAskWantedProvider), url);
  });

  test('a rider who said joined is not asked again by way of the notice', () {
    at(installed.add(const Duration(days: 3)));
    c.read(communityAskProvider.notifier).joined();
    (c.read(noticesProvider.notifier) as _Notices).answer('community-telegram');
    expect(c.read(communityAskProvider), CommunityAsk.done);
  });
}
