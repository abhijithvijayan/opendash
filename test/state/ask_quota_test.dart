import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/services/analytics_logger.dart';
import 'package:opendash/services/prefs_service.dart';
import 'package:opendash/services/trusted_clock.dart';
import 'package:opendash/state/ask_quota.dart';
import 'package:opendash/state/prompt_turn.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// One optional ask a day (owner, 2026-12-23): the gallery offer, the
/// community card and the rating card share it; needed prompts never wait.
void main() {
  late ProviderContainer c;
  setUp(() async {
    AnalyticsLogger.instance.resetForTest();
    TrustedClock.resetForTest();
    TrustedClock.wall = () => DateTime(2026, 12, 23, 9);
    SharedPreferences.setMockInitialValues({});
    await PrefsService.init();
    c = ProviderContainer();
  });
  tearDown(() {
    c.dispose();
    TrustedClock.resetForTest();
  });

  test('after one ask has come up, the others wait for the next day', () {
    final q = c.read(askQuotaProvider.notifier);
    expect(q.allows(DashPrompt.community), isTrue);
    q.shown(DashPrompt.community);
    expect(q.allows(DashPrompt.community), isTrue, reason: 'the one up keeps its day');
    expect(q.allows(DashPrompt.themeRating), isFalse);
    expect(q.allows(DashPrompt.galleryOffer), isFalse);
    TrustedClock.wall = () => DateTime(2026, 12, 24, 8);
    expect(q.allows(DashPrompt.themeRating), isTrue);
  });

  test('prompts the rider needs are never held, and the day survives a restart', () {
    final q = c.read(askQuotaProvider.notifier);
    q.shown(DashPrompt.themeRating);
    for (final p in DashPrompt.values.where((p) => !askPrompts.contains(p))) {
      expect(q.allows(p), isTrue, reason: '$p');
    }
    q.shown(DashPrompt.update);
    c.invalidate(askQuotaProvider);
    expect(c.read(askQuotaProvider), (day: AskQuota.today(), prompt: 'themeRating'));
    expect(AnalyticsLogger.instance.recent('prompt', 'ask_day'), hasLength(1));
  });
}
