import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/app_catalog.dart';
import '../providers/mock_provider.dart';
import '../services/analytics_logger.dart';
import '../services/prefs_service.dart';
import '../services/trusted_clock.dart';
import 'apps_state.dart';
import 'hints.dart' show dayOf;
import 'outside_apps.dart';
import 'prompt_turn.dart';
import 'remove_apps.dart';
import 'riding_lockout.dart';
import 'screen_state.dart';
import 'toast_state.dart';

/// What the rider last answered for one flagged id: the [day] of the last
/// answer, and the [kept] day and flag [print] of a "Keep it" (days are UTC
/// days since 1970, -1 while the clock was not trusted).
typedef FlagAnswer = ({int day, int? kept, String? print});

/// What a "Keep it" was said to: the flag's id, its severity and its
/// reason. A catalogue that changes either asks the rider once more.
String flagPrint(WarnedApp w) {
  var h = 0x811c9dc5;
  for (final b in utf8.encode(w.reason)) {
    h = ((h ^ b) * 0x01000193) & 0xffffffff;
  }
  return '${w.id}|${w.severity}|${h.toRadixString(16)}';
}

/// The installed apps the catalogue flags that the removal card is owed
/// for now, for a rider who may never open Apps. OpenDash informs and
/// makes removal easy, never forces it:
/// - `warn`: at most once a day by a trusted clock (once a run while it
///   is not trusted); after "Keep it", never again for that flag.
/// - `remove`: at every ride session (the next calm park after an
///   unlock), with a line in the strip at unlock; after "Keep it", again
///   [keepRemoveDays] days later.
/// A kept flag whose severity or reason changes is asked about once more.
/// Whatever the answer, or a Cancel in Android's dialog, nothing more
/// comes up in that session. Only apps Android can remove are asked about.
final flaggedPromptProvider = NotifierProvider<FlaggedPrompt, List<WarnedApp>>(FlaggedPrompt.new);

class FlaggedPrompt extends Notifier<List<WarnedApp>> {
  /// The most ids [PrefsKeys.flaggedAnswered] keeps; the oldest go first.
  static const cap = 16;
  static const keepRemoveDays = 30;

  /// Answered since the last unlock.
  final _session = <String>{};

  /// Answered since OpenDash started.
  final _run = <String>{};
  bool _told = false;
  Map<String, FlagAnswer> _answers = const {};

  @override
  List<WarnedApp> build() {
    _answers = _read();
    ref.listen(outsideAppsProvider, _changed);
    ref.listen(screenStateProvider, (_, s) {
      if (s == ScreenState.parked) _update();
    });
    ref.listen(vehicleProvider.select((v) => v.locked), (was, locked) {
      if (was != true || locked) return;
      _session.clear();
      _told = false;
      _tell();
      _update();
    });
    return _due(ref.read(outsideAppsProvider).warned);
  }

  static Map<String, FlagAnswer> _read() {
    try {
      final m = jsonDecode(PrefsService.getString(PrefsKeys.flaggedAnswered, '{}'));
      if (m is Map) {
        return {
          for (final e in m.entries)
            if (e.key is String && e.value is Map && (e.value as Map)['d'] is int)
              e.key as String: (
                day: (e.value as Map)['d'] as int,
                kept: (e.value as Map)['k'] is int ? (e.value as Map)['k'] as int : null,
                print: (e.value as Map)['p'] is String ? (e.value as Map)['p'] as String : null,
              ),
        };
      }
    } on FormatException {
      // A store that does not read has nothing answered.
    }
    return {};
  }

  void _save() {
    final kept = (_answers.entries.toList()..sort((a, b) => b.value.day.compareTo(a.value.day))).take(cap);
    _answers = {for (final e in kept) e.key: e.value};
    unawaited(PrefsService.setString(
      PrefsKeys.flaggedAnswered,
      jsonEncode({
        for (final MapEntry(key: id, value: a) in _answers.entries) id: {'d': a.day, 'k': ?a.kept, 'p': ?a.print},
      }),
    ));
  }

  static int? get _today => TrustedClock.trusted ? dayOf(TrustedClock.wall()) : null;

  /// The rider's "Keep it" for [w] still holds.
  bool _kept(WarnedApp w) {
    final a = _answers[w.id];
    final kept = a?.kept;
    if (a == null || kept == null || a.print != flagPrint(w)) return false;
    if (w.severity != 'remove') return true;
    final today = _today;
    // Not re-asked while the clock cannot say how long ago it was.
    if (today == null) return true;
    if (kept < 0) return _run.contains(w.id);
    return today - kept < keepRemoveDays;
  }

  bool _owed(WarnedApp w) {
    if (!removable(w.app) || _session.contains(w.id) || _kept(w)) return false;
    if (w.severity == 'remove') return true;
    final today = _today;
    if (today == null) return !_run.contains(w.id);
    final day = _answers[w.id]?.day;
    if (day == null) return true;
    // Answered while the clock was not trusted: not again in that run.
    if (day < 0) return !_run.contains(w.id);
    return day < today;
  }

  List<WarnedApp> _due(List<WarnedApp> warned) => [for (final w in warned) if (_owed(w)) w];

  /// A new list each time, so [flaggedPromptAnsweredProvider] hears a new
  /// session or a new day.
  void _update() => state = _due(ref.read(outsideAppsProvider).warned);

  /// The flagged ids the rider answered in this period: this session, today
  /// by a trusted clock (this run while it is not trusted), or kept.
  Set<String> get answered {
    final today = _today;
    return {
      ..._session,
      for (final w in ref.read(outsideAppsProvider).warned)
        if (_kept(w)) w.id,
      for (final MapEntry(key: id, value: a) in _answers.entries)
        if (today == null || a.day < 0 ? _run.contains(id) : a.day == today) id,
    };
  }

  void _changed(OutsideApps? was, OutsideApps now) {
    final installed = {for (final a in ref.read(outsideAppsProvider.notifier).installed) a.package};
    final stillFlagged = {for (final w in now.warned) w.id};
    final gone = [
      for (final w in was?.warned ?? const <WarnedApp>[])
        if (!installed.contains(w.app.package)) w,
    ];
    for (final w in gone) {
      logEvent('flagged', 'removed', {'id': w.id});
      if (!stillFlagged.contains(w.id)) {
        _answers = {..._answers}..remove(w.id);
        _session.remove(w.id);
        _run.remove(w.id);
      }
    }
    if (gone.isNotEmpty) {
      _save();
      ref.read(toastProvider.notifier).show(
            gone.length == 1 ? '${gone.single.name} removed' : '${gone.length} flagged apps removed',
            type: ToastType.success,
            logAs: 'flagged removed: ${gone.map((w) => w.id).toSet().join(',')}',
          );
    }
    if (!ref.read(vehicleProvider).locked && !ref.read(ridingLockoutProvider)) _tell();
    _update();
  }

  /// Once a session, at unlock: the `remove` apps still on the scooter
  /// that the rider has not answered (kept, or put off this session).
  void _tell() {
    if (_told) return;
    final must = [
      for (final w in ref.read(outsideAppsProvider).warned)
        if (w.severity == 'remove' && removable(w.app) && !_session.contains(w.id) && !_kept(w)) w,
    ];
    if (must.isEmpty) return;
    _told = true;
    ref.read(toastProvider.notifier).show(
          must.length == 1 ? '${must.single.name} should be removed' : '${must.length} flagged apps should be removed',
          type: ToastType.warning,
          logAs: 'flagged should be removed: ${must.map((w) => w.id).toSet().join(',')}',
        );
  }

  /// The card is on screen with [apps].
  void shown(List<WarnedApp> apps) {
    final ids = apps.map((w) => w.id).toSet().toList()..sort();
    logEvent('flagged', 'shown', {
      'id': ids.first,
      if (ids.length > 1) 'ids': ids,
      'count': apps.length,
      'severity': apps.any((w) => w.severity == 'remove') ? 'remove' : 'warn',
    });
  }

  List<WarnedApp> _answer(String action, {bool keep = false}) {
    final apps = state;
    if (apps.isEmpty) return apps;
    final ids = {for (final w in apps) w.id};
    logEvent('flagged', 'action', {'action': action, 'id': (ids.toList()..sort()).first, 'count': apps.length});
    final day = _today ?? -1;
    _session.addAll(ids);
    _run.addAll(ids);
    _answers = {
      ..._answers,
      for (final w in apps)
        w.id: keep ? (day: day, kept: day, print: flagPrint(w)) : (day: day, kept: _answers[w.id]?.kept, print: _answers[w.id]?.print),
    };
    _save();
    state = const [];
    return apps;
  }

  /// One app: Android's uninstall dialog for it, as Apps' Remove opens it.
  void remove() {
    if (state.length != 1) return review();
    final apps = _answer('remove');
    unawaited(ref.read(removeAppsProvider.notifier).removeOne(apps.single.app.package));
  }

  void notNow() => _answer('not_now');

  /// The rider relies on it: asked again only as [FlaggedPrompt] says. It
  /// stays listed in Apps → Warnings, marked kept.
  void keep() {
    final apps = _answer('keep', keep: true);
    final kept = ref.read(keptAppsProvider.notifier);
    for (final w in apps) {
      kept.keep(w);
    }
  }

  /// Apps, on its warnings.
  void review() {
    _answer('review');
    ref.read(appLauncherOpenProvider.notifier).open();
    ref.read(appsSectionProvider.notifier).set(AppSection.warned);
  }
}

/// The flagged ids whose removal card is owed or on screen (not kept, not
/// answered this period), for a notice about the same app to stand aside.
final flaggedPromptPendingProvider = Provider<Set<String>>((ref) => {for (final w in ref.watch(flaggedPromptProvider)) w.id});

/// The flagged ids the rider answered (Remove, Not now, Review, Keep it) in
/// this period, kept ones included ([FlaggedPrompt.answered]).
final flaggedPromptAnsweredProvider = Provider<Set<String>>((ref) {
  ref.watch(flaggedPromptProvider);
  ref.watch(outsideAppsProvider);
  return ref.read(flaggedPromptProvider.notifier).answered;
});

/// [flaggedPromptProvider] where the card may come up: home, calm, on its
/// turn (`promptTurnProvider`).
final flaggedCardShownProvider = Provider<List<WarnedApp>?>((ref) {
  if (ref.watch(promptTurnProvider) != DashPrompt.flaggedApp) return null;
  final apps = ref.watch(flaggedPromptProvider);
  return apps.isEmpty ? null : apps;
});
