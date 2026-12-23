import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/models/release_notes.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/services/prefs_service.dart';
import 'package:opendash/services/trusted_clock.dart';
import 'package:opendash/state/active_theme.dart';
import 'package:opendash/state/gallery_state.dart' show galleryPackSpace;
import 'package:opendash/state/prompt_turn.dart';
import 'package:opendash/state/theme_rate_ask.dart';
import 'package:opendash/state/theme_ratings.dart';
import 'package:opendash/state/whats_new.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _NoNotes extends WhatsNew {
  @override
  ReleaseNotes? build() => null;
}

class _Ratings extends ThemeRatingsNotifier {
  @override
  ThemeRatingsState build() => const ThemeRatingsState(rated: {'paper', 'apex'});
  void vote(String id, int stars) => state = state.copyWith(votes: {...state.votes, id: stars});
}

class _Stored extends StoredThemeId {
  @override
  String build() => 'pack:$galleryPackSpace/paper';
}

/// The rate-this-theme card (owner, 2026-12-23): after three days of use,
/// at a calm stop, until rated, Not now (14 days) or Don't ask again.
void main() {
  late ProviderContainer c;
  var calm = true;
  final start = DateTime(2026, 12, 23, 9);

  setUp(() async {
    AnalyticsLogger.instance.resetForTest();
    TrustedClock.resetForTest();
    ThemeRateAsk.enabled = () => true;
    SharedPreferences.setMockInitialValues({});
    await PrefsService.init();
    calm = true;
    c = ProviderContainer(overrides: [
      homeCalmProvider.overrideWith((ref) => calm),
      whatsNewPendingProvider.overrideWith(_NoNotes.new),
      themeRatingsProvider.overrideWith(_Ratings.new),
      storedThemeIdProvider.overrideWith(_Stored.new),
    ]);
  });
  tearDown(() {
    c.dispose();
    TrustedClock.resetForTest();
    ThemeRateAsk.enabled = () => themeRatingsEnabled;
  });

  /// A calm stop on [day] days after [start].
  Future<void> stopOn(int day) async {
    TrustedClock.wall = () => start.add(Duration(days: day));
    calm = false;
    c.invalidate(homeCalmProvider);
    c.read(themeRateAskProvider);
    await Future<void>.delayed(Duration.zero);
    calm = true;
    c.invalidate(homeCalmProvider);
    c.read(homeCalmProvider);
    await Future<void>.delayed(Duration.zero);
    c.invalidate(themeRateAskWantedProvider);
  }

  test('only after the theme was on screen on three different days, rated under its gallery id', () async {
    await stopOn(0);
    await stopOn(0);
    await stopOn(1);
    expect(c.read(themeRateAskWantedProvider), isNull, reason: 'two days so far');
    await stopOn(2);
    expect(c.read(themeRateAskWantedProvider), 'paper');
    expect(c.read(promptWantsProvider(DashPrompt.themeRating)), isTrue);
    calm = false;
    c.invalidate(homeCalmProvider);
    expect(c.read(themeRateAskWantedProvider), isNull, reason: 'only at a calm stop');
  });

  test('a theme the rider has rated is never asked about', () async {
    for (var d = 0; d < 3; d++) {
      await stopOn(d);
    }
    (c.read(themeRatingsProvider.notifier) as _Ratings).vote('paper', 4);
    expect(c.read(themeRateAskWantedProvider), isNull);
  });

  test('Not now: that theme again in 14 days, and nothing else asks for two', () async {
    for (var d = 0; d < 3; d++) {
      await stopOn(d);
    }
    c.read(themeRateAskProvider.notifier).later('paper');
    await stopOn(15);
    expect(c.read(themeRateAskWantedProvider), isNull, reason: 'thirteen days after Not now');
    await stopOn(17);
    expect(c.read(themeRateAskWantedProvider), 'paper');
    expect(AnalyticsLogger.instance.recent('theme_rating', 'ask').single['data'], {'answer': 'later'});
  });

  test("Don't ask again ends it, kept across a restart", () async {
    for (var d = 0; d < 3; d++) {
      await stopOn(d);
    }
    c.read(themeRateAskProvider.notifier).never();
    await stopOn(40);
    expect(c.read(themeRateAskWantedProvider), isNull);
    c.invalidate(themeRateAskProvider);
    expect(c.read(themeRateAskProvider).never, isTrue);
  });

  test('nothing is counted or asked by a clock that cannot be trusted, nor in a build that cannot rate', () async {
    for (var d = 0; d < 3; d++) {
      await stopOn(d);
    }
    ThemeRateAsk.enabled = () => false;
    c.invalidate(themeRateAskWantedProvider);
    expect(c.read(themeRateAskWantedProvider), isNull);
    ThemeRateAsk.enabled = () => true;
    // A clock a day behind the last good reading is not trusted.
    TrustedClock.debugSetLastGood(start.add(const Duration(days: 10)));
    c.invalidate(themeRateAskWantedProvider);
    expect(c.read(themeRateAskWantedProvider), isNull);
  });
}
