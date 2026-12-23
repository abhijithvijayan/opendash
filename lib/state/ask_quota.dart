import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/analytics_logger.dart';
import '../services/prefs_service.dart';
import '../services/trusted_clock.dart';
import 'prompt_turn.dart';

/// The prompts that ask something the rider never has to answer: to look
/// at new themes, to join the community, to rate a theme. Each has its own
/// rhythm; together they could come one after another at three stops of
/// one day (owner, 2026-12-23). So at most one of them a day, by the
/// scooter's own trusted day. Prompts the rider needs (an update, a flagged
/// app, the terms, a theme withdrawn) are never held by this.
const askPrompts = {DashPrompt.galleryOffer, DashPrompt.community, DashPrompt.themeRating};

/// Which ask had the screen last, and on which day (days since 1970 of the
/// scooter's own calendar); one write a day at most (eMMC rule).
final askQuotaProvider = NotifierProvider<AskQuota, ({int day, String prompt})>(AskQuota.new);

class AskQuota extends Notifier<({int day, String prompt})> {
  @override
  ({int day, String prompt}) build() => (
    day: PrefsService.getInt(PrefsKeys.askDay, -1),
    prompt: PrefsService.getString(PrefsKeys.askPrompt, ''),
  );

  static int today() {
    final t = TrustedClock.now();
    return DateTime.utc(t.year, t.month, t.day).millisecondsSinceEpoch ~/ Duration.millisecondsPerDay;
  }

  /// [p] came up: today's ask is had.
  void shown(DashPrompt p) {
    if (!askPrompts.contains(p) || !TrustedClock.trusted) return;
    final day = today();
    if (state.day == day && state.prompt == p.name) return;
    PrefsService.setInt(PrefsKeys.askDay, day);
    PrefsService.setString(PrefsKeys.askPrompt, p.name);
    logEvent('prompt', 'ask_day', {'prompt': p.name});
    state = (day: day, prompt: p.name);
  }

  /// Whether [p] may ask today: no other ask has had the screen today. The
  /// one that came up keeps its day, so an answer later in the day is not
  /// taken from it.
  bool allows(DashPrompt p) => !askPrompts.contains(p) || !TrustedClock.trusted || state.day != today() || state.prompt == p.name;
}
