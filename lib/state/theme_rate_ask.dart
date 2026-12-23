import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/analytics_logger.dart';
import '../services/prefs_service.dart';
import '../services/trusted_clock.dart';
import 'active_theme.dart';
import 'prompt_turn.dart';
import 'theme_ratings.dart';
import 'theme_trial.dart';
import 'toast_state.dart';
import 'whats_new.dart';

/// What the rate-this-theme card remembers (`PrefsKeys.themeRateAsk`).
class ThemeRateAskData {
  const ThemeRateAskData({this.never = const {}, this.lastAt = 0, this.days = const {}, this.snoozed = const {}});

  /// Don't ask again: these themes, for good. Only the theme it was asked
  /// about; another theme the rider keeps is still asked about (owner,
  /// 2026-12-23).
  final Set<String> never;

  /// When the card was last answered, any theme: one ask in
  /// [ThemeRateAsk.between] at most.
  final int lastAt;

  /// Per theme, the days it was on screen at a calm stop: how many, and the
  /// last (`yyyy-mm-dd`, the scooter's own day).
  final Map<String, ({int count, String last})> days;

  /// Per theme, Not now until this moment.
  final Map<String, int> snoozed;

  ThemeRateAskData copyWith({Set<String>? never, int? lastAt, Map<String, ({int count, String last})>? days, Map<String, int>? snoozed}) =>
      ThemeRateAskData(never: never ?? this.never, lastAt: lastAt ?? this.lastAt, days: days ?? this.days, snoozed: snoozed ?? this.snoozed);

  String toJson() => jsonEncode({
    'never': never.toList(),
    'lastAt': lastAt,
    'days': {for (final e in days.entries) e.key: {'count': e.value.count, 'last': e.value.last}},
    'snoozed': snoozed,
  });

  static ThemeRateAskData read(String raw) {
    try {
      final j = jsonDecode(raw);
      if (j is! Map) return const ThemeRateAskData();
      final days = <String, ({int count, String last})>{};
      if (j['days'] case final Map d) {
        for (final e in d.entries) {
          if (e.key case final String id) {
            if (e.value case {'count': final int count, 'last': final String last}) days[id] = (count: count, last: last);
          }
        }
      }
      final snoozed = <String, int>{};
      if (j['snoozed'] case final Map s) {
        for (final e in s.entries) {
          if (e.key is String && e.value is int) snoozed[e.key as String] = e.value as int;
        }
      }
      return ThemeRateAskData(never: {if (j['never'] case final List n) ...n.whereType<String>()}, lastAt: j['lastAt'] is int ? j['lastAt'] as int : 0, days: days, snoozed: snoozed);
    } on FormatException {
      return const ThemeRateAskData();
    }
  }
}

/// The card that asks a rider to rate the theme they keep (owner,
/// 2026-12-23): once it has been on screen at a calm stop in Park on
/// [usedDays] different days, if the ratings server takes a vote for it and
/// the rider has not given one. Not now asks about that theme again after
/// [again]; Don't ask again ends it for that theme; a vote, here or in
/// Customise, ends it for that theme. At most one ask in [between].
final themeRateAskProvider = NotifierProvider<ThemeRateAsk, ThemeRateAskData>(ThemeRateAsk.new);

class ThemeRateAsk extends Notifier<ThemeRateAskData> {
  static const usedDays = 3;
  static const again = Duration(days: 14);
  static const between = Duration(days: 2);

  /// Whether this build can rate at all ([themeRatingsEnabled]: a build
  /// without the usage address cannot); tests stand in for a release.
  @visibleForTesting
  static bool Function() enabled = () => themeRatingsEnabled;

  @override
  ThemeRateAskData build() {
    // A day counts once the theme has been on screen at a calm stop: the
    // rider has looked at it, not only kept it. One write a theme a day.
    ref.listen(homeCalmProvider, (_, calm) {
      if (calm) _countToday();
    });
    unawaited(Future<void>.microtask(() {
      if (ref.mounted && ref.read(homeCalmProvider)) _countToday();
    }));
    return ThemeRateAskData.read(PrefsService.getString(PrefsKeys.themeRateAsk, '{}'));
  }

  static String _day(DateTime t) => '${t.year.toString().padLeft(4, '0')}-${t.month.toString().padLeft(2, '0')}-${t.day.toString().padLeft(2, '0')}';

  void _countToday() {
    if (!TrustedClock.trusted || ref.read(themeTrialProvider) != null) return;
    final now = state;
    final id = ratingIdOf(ref.read(storedThemeIdProvider));
    if (now.never.contains(id)) return;
    final today = _day(TrustedClock.now());
    final seen = now.days[id];
    if (seen?.last == today) return;
    _save(now.copyWith(days: {...now.days, id: (count: (seen?.count ?? 0) + 1, last: today)}));
  }

  void later(String id) {
    if (!TrustedClock.trusted) return;
    final at = TrustedClock.now();
    _answer('later', state.copyWith(lastAt: at.millisecondsSinceEpoch, snoozed: {...state.snoozed, id: at.add(again).millisecondsSinceEpoch}));
  }

  void never(String id) {
    final at = TrustedClock.trusted ? TrustedClock.now().millisecondsSinceEpoch : state.lastAt;
    _answer('never', state.copyWith(lastAt: at, never: {...state.never, id}));
  }

  /// The rider gave [stars] on the card. The card closes at once: the vote
  /// takes a few seconds (its proof of work and the network), and the rider
  /// should not wait on it (owner, 2026-12-23). How it went is a toast. A
  /// vote that did not go through asks again after [between], not [again].
  Future<void> rate(String id, int stars) async {
    if (!TrustedClock.trusted) return;
    final at = TrustedClock.now().millisecondsSinceEpoch;
    _answer('rated', state.copyWith(lastAt: at));
    final error = await ref.read(themeRatingsProvider.notifier).rate(id, stars);
    if (!ref.mounted) return;
    final toast = ref.read(toastProvider.notifier);
    if (error == null) {
      toast.show('Thanks for rating this theme', type: ToastType.success);
      return;
    }
    toast.show("Rating not sent. Try again in Themes", type: ToastType.warning);
  }

  void _answer(String answer, ThemeRateAskData data) {
    logEvent('theme_rating', 'ask', {'answer': answer});
    _save(data);
  }

  void _save(ThemeRateAskData data) {
    PrefsService.setString(PrefsKeys.themeRateAsk, data.toJson());
    state = data;
  }
}

/// The kept theme's id on the card, when it would come up now: never during
/// a trial, never by a clock that cannot be trusted, and after the notes of
/// a new build.
final themeRateAskWantedProvider = Provider<String?>((ref) {
  final ask = ref.watch(themeRateAskProvider);
  if (!TrustedClock.trusted || ref.watch(themeTrialProvider) != null) return null;
  final id = ratingIdOf(ref.watch(storedThemeIdProvider));
  if (ask.never.contains(id)) return null;
  final ratings = ref.watch(themeRatingsProvider);
  if (!ThemeRateAsk.enabled() || !ratings.rated.contains(id) || ratings.votes.containsKey(id)) return null;
  if ((ask.days[id]?.count ?? 0) < ThemeRateAsk.usedDays) return null;
  final now = TrustedClock.now().millisecondsSinceEpoch;
  if (now < (ask.snoozed[id] ?? 0) || now < ask.lastAt + ThemeRateAsk.between.inMilliseconds) return null;
  if (!ref.watch(homeCalmProvider) || ref.watch(whatsNewPendingProvider) != null) return null;
  return id;
});

/// [themeRateAskWantedProvider] on its turn (`promptTurnProvider`).
final themeRateAskShownProvider = Provider<String?>(
  (ref) => ref.watch(promptTurnProvider) == DashPrompt.themeRating ? ref.watch(themeRateAskWantedProvider) : null,
);
