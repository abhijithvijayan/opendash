import 'dart:async';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/release_notes.dart';
import '../providers/mock_provider.dart';
import '../services/analytics_logger.dart';
import '../services/prefs_service.dart';
import '../services/trusted_clock.dart';
import '../themes/engine/theme_api.dart';
import 'active_theme.dart';
import 'prompt_surface.dart';
import 'prompt_turn.dart';
import 'rider_state.dart';
import 'riding_lockout.dart';
import 'screen_state.dart';
import 'terms.dart';
import 'theme_offer.dart';
import 'whats_new.dart';

/// A gesture nobody is shown on screen, told once in a one-line tip at a
/// calm stop (UX audit 2026-12-06, §2.3). The Brightness key's hold is not
/// here: every shipped theme's quick shade has a slider in its place.
enum Hint {
  quickControls,
  widgetPages,
  appsSheet,
  shadeHold,
  alertSwipe;

  /// [skin] has the gesture.
  bool applies(DashSkin skin) => switch (this) {
        Hint.widgetPages => skin.tour?.panel != null,
        Hint.appsSheet => skin.host.appsEntry.contains(AppsEntry.swipeUp),
        Hint.quickControls || Hint.shadeHold || Hint.alertSwipe => true,
      };

  /// The tip: the gesture first, then what it gives.
  String text(DashSkin skin) {
    final h = skin.host;
    return switch (this) {
      Hint.quickControls => switch (h.quickControls) {
          QuickControlsPull.topPull => h.shade != null ? 'Pull down from the top for Wi-Fi, Bluetooth and brightness.' : 'Pull down from the top for the quick controls.',
          QuickControlsPull.topRightPull => 'Pull down on the right of the top bar for the quick controls.',
          QuickControlsPull.rightEdge => 'Swipe in from the right edge for the quick controls.',
        },
      Hint.widgetPages => _widgetPageHint(skin.tour!.panel!),
      Hint.appsSheet => 'Swipe up from the bottom edge for your apps.',
      Hint.shadeHold => 'Hold the Wi-Fi icon to open Wi-Fi settings.',
      Hint.alertSwipe => 'Two warnings or more? Swipe the warning bar to see each.',
    };
  }

  /// Where "Show me" goes; null leaves the tip without one.
  ShowMe? showMe(DashSkin skin) => switch (this) {
        Hint.quickControls => skin.host.quickControls == QuickControlsPull.rightEdge ? null : ShowMe.quickControls,
        Hint.widgetPages => skin.tour?.panel?.trip == null ? null : ShowMe.tripPage,
        Hint.appsSheet => ShowMe.apps,
        Hint.shadeHold || Hint.alertSwipe => null,
      };
}

String _widgetPageHint(PanelPages panel) {
  final detailed = 'Swipe ${panel.place} for ${_and(panel.names)}.';
  return detailed.length <= 64
      ? detailed
      : 'Swipe ${panel.place} to switch widgets.';
}

String _and(List<String> names) =>
    names.length < 2 ? names.join() : '${names.sublist(0, names.length - 1).join(', ')} and ${names.last}';

/// What is stored about the tips, and the one on screen. Every field is a
/// small int that never grows (the eMMC rule).
class HintBook {
  const HintBook({this.on, this.used = 0, this.shown = 0, this.day = -1, this.unlocks = 0, this.parks = 0});

  /// The tip on screen.
  final Hint? on;

  /// One bit per [Hint]: its gesture was used.
  final int used;

  /// Two bits per [Hint]: times shown.
  final int shown;

  /// The trusted day of the last tip; -1 when the clock was not trusted.
  final int day;

  /// Unlocks since the last tip, up to [Hints.unlockSpacing].
  final int unlocks;

  /// Calm stops in PARK, up to [Hints.parksFirst].
  final int parks;

  bool isUsed(Hint h) => used & (1 << h.index) != 0;
  int timesShown(Hint h) => (shown >> (2 * h.index)) & 3;

  HintBook copy({Hint? Function()? on, int? used, int? shown, int? day, int? unlocks, int? parks}) => HintBook(
        on: on == null ? this.on : on(),
        used: used ?? this.used,
        shown: shown ?? this.shown,
        day: day ?? this.day,
        unlocks: unlocks ?? this.unlocks,
        parks: parks ?? this.parks,
      );
}

/// Days since 1970 of [t]'s own calendar day.
int dayOf(DateTime t) => DateTime.utc(t.year, t.month, t.day).millisecondsSinceEpoch ~/ Duration.millisecondsPerDay;

/// The next tip [skin] may get by what is stored, or null: one not used,
/// shown fewer than [Hints.cap] times, after [Hints.parksFirst] calm stops,
/// at most one a day by a trusted clock, or [Hints.unlockSpacing] unlocks
/// apart while the clock cannot be trusted.
Hint? nextHint(HintBook b, DashSkin skin, {required bool trusted, required int today}) {
  if (b.parks < Hints.parksFirst) return null;
  if (b.shown != 0) {
    if (trusted && b.day >= 0) {
      if (today == b.day) return null;
    } else if (b.unlocks < Hints.unlockSpacing) {
      return null;
    }
  }
  for (final h in Hint.values) {
    if (!b.isUsed(h) && b.timesShown(h) < Hints.cap && h.applies(skin)) return h;
  }
  return null;
}

/// Settings → General → Guides → Tips.
final hintsOnProvider = NotifierProvider<HintsOn, bool>(HintsOn.new);

class HintsOn extends Notifier<bool> {
  @override
  bool build() => PrefsService.getBool(PrefsKeys.hintsOn, true);

  void set(bool on) {
    if (on == state) return;
    PrefsService.setBool(PrefsKeys.hintsOn, on);
    state = on;
    if (!on) ref.read(hintsProvider.notifier).close('off');
  }
}

final hintsProvider = NotifierProvider<Hints, HintBook>(Hints.new);

class Hints extends Notifier<HintBook> {
  static const cap = 2;
  static const parksFirst = 3;
  static const unlockSpacing = 3;
  static const showFor = Duration(seconds: 10);

  /// This stop's calm moment is counted.
  bool _parkCounted = false;

  @override
  HintBook build() {
    ref.watch(riderEpochProvider);
    ref.listen(screenStateProvider, (_, now) {
      if (now == ScreenState.parked) return;
      _parkCounted = false;
      close('away');
    });
    ref.listen(homeCalmProvider, (_, calm) {
      if (!calm || _parkCounted) return;
      _parkCounted = true;
      if (state.parks < parksFirst) {
        PrefsService.setInt(PrefsKeys.hintsParks, state.parks + 1);
        // After this frame: the providers that read the book are rebuilding
        // in it, and a second rebuild trips Riverpod's debug check (2026-12-07).
        scheduleMicrotask(() {
          if (ref.mounted) state = state.copy(parks: state.parks + 1);
        });
      }
    });
    ref.listen(vehicleProvider.select((v) => v.locked), (was, locked) {
      if (was != true || locked || state.shown == 0 || state.unlocks >= unlockSpacing) return;
      PrefsService.setInt(PrefsKeys.hintsUnlocks, state.unlocks + 1);
      scheduleMicrotask(() {
        if (ref.mounted) state = state.copy(unlocks: state.unlocks + 1);
      });
    });
    return HintBook(
      used: PrefsService.getInt(PrefsKeys.hintsUsed, 0),
      shown: PrefsService.getInt(PrefsKeys.hintsShown, 0),
      day: PrefsService.getInt(PrefsKeys.hintsDay, -1),
      unlocks: PrefsService.getInt(PrefsKeys.hintsUnlocks, 0),
      parks: PrefsService.getInt(PrefsKeys.hintsParks, 0),
    );
  }

  /// Put on screen: counted as shown now, whatever closes it.
  void show(Hint h) {
    if (state.on != null) return;
    final trusted = TrustedClock.trusted;
    final shown = state.shown + (state.timesShown(h) < 3 ? 1 << (2 * h.index) : 0);
    final day = trusted ? dayOf(TrustedClock.wall()) : -1;
    PrefsService.setInt(PrefsKeys.hintsShown, shown);
    PrefsService.setInt(PrefsKeys.hintsDay, day);
    PrefsService.setInt(PrefsKeys.hintsUnlocks, 0);
    state = state.copy(on: () => h, shown: shown, day: day, unlocks: 0);
    logEvent('hint', 'shown', {'hint': h.name, 'times': state.timesShown(h), 'trusted': trusted, 'theme': ref.read(activeSkinProvider).id});
  }

  /// Gone by the ✕ ('tap'), its time ('timeout'), a touch elsewhere
  /// ('touch'), leaving PARK ('away') or the Tips switch ('off').
  void close(String via) {
    final h = state.on;
    if (h == null) return;
    logEvent('hint', 'closed', {'hint': h.name, 'via': via});
    state = state.copy(on: () => null);
  }

  void showMe() {
    final h = state.on;
    if (h == null) return;
    logEvent('hint', 'show_me', {'hint': h.name});
    state = state.copy(on: () => null);
    runShowMe(ref, h.showMe(ref.read(activeSkinProvider)));
  }

  /// On screen without being counted, for the layout tests.
  @visibleForTesting
  void showForTest(Hint h) => state = state.copy(on: () => h);

  /// The rider used [h]'s gesture: never told it again. One write, once.
  void used(Hint h) {
    if (state.isUsed(h)) return;
    final used = state.used | (1 << h.index);
    PrefsService.setInt(PrefsKeys.hintsUsed, used);
    state = state.copy(used: used);
    logEvent('hint', 'used', {'hint': h.name, 'told': state.timesShown(h)});
  }
}

/// Whether another prompt had the screen in this stop in PARK: then the
/// stop has had its say, and no tip follows. Told by [HintChip], which
/// hears the turn; listening here would make every prompt's gate live from
/// start (a theme withdrawn while locked was then applied under the keypad).
final stopPromptedProvider = NotifierProvider<StopPrompted, bool>(StopPrompted.new);

class StopPrompted extends Notifier<bool> {
  @override
  bool build() {
    ref.listen(screenStateProvider, (was, now) {
      if (now == ScreenState.parked && was != ScreenState.parked) state = false;
    });
    return false;
  }

  /// The turn moved to [p].
  void turn(DashPrompt? p) {
    if (p != null && p != DashPrompt.hint && ref.read(screenStateProvider) == ScreenState.parked && !state) state = true;
  }
}

/// The tip due by what is stored and the rider's choices: the Tips switch
/// on, the terms and the set-up done, the welcome tour seen. Decided again
/// at every change of screen, so a new day is seen at the next stop.
final hintDueProvider = Provider<Hint?>((ref) {
  ref.watch(screenStateProvider);
  final book = ref.watch(hintsProvider);
  if (!ref.watch(hintsOnProvider) || ref.watch(welcomeTourProvider) || ref.watch(termsPendingProvider)) return null;
  if (!PrefsService.getBool(PrefsKeys.accessWelcomed, false)) return null;
  return nextHint(book, ref.watch(activeSkinProvider), trusted: TrustedClock.trusted, today: dayOf(TrustedClock.wall()));
});

/// A tip would be up now: in PARK only, the dash calm, on a surface the
/// rider sees, and nothing else asked for in this stop.
final hintWantedProvider = Provider<Hint?>((ref) {
  final calm = ref.watch(screenStateProvider) == ScreenState.parked &&
      ref.watch(homeCalmProvider) &&
      ref.watch(promptSurfaceVisibleProvider) &&
      ref.watch(ownScreenVisibleProvider) &&
      !ref.watch(ridingLockoutProvider);
  if (!calm) return null;
  final on = ref.watch(hintsProvider.select((b) => b.on));
  if (on != null) return on;
  if (ref.watch(stopPromptedProvider)) return null;
  return ref.watch(hintDueProvider);
});

/// [hintWantedProvider] on its turn, the last of all.
final hintShownProvider = Provider<Hint?>((ref) => ref.watch(promptTurnProvider) == DashPrompt.hint ? ref.watch(hintWantedProvider) : null);

/// For the gesture call sites.
void hintUsed(WidgetRef ref, Hint h) => ref.read(hintsProvider.notifier).used(h);

/// Help → Gestures & shortcuts: where things are on [skin] ([tourFor]),
/// then every swipe, tap and hold core gives it (UX audit 2026-12-06, §2.2).
/// [beamKey]: the beam key is on in Settings → My scooter → Backup controls.
List<String> gesturesFor(DashSkin skin, {bool beamKey = false}) {
  final h = skin.host;
  final shadeSlider = h.shade != null && h.quickControls == QuickControlsPull.topPull;
  return [
    for (final l in tourFor(skin)) l.text,
    h.quickControls == QuickControlsPull.rightEdge
        ? 'Swipe the quick controls back to the right: close them'
        : 'Swipe the quick controls back up: close them',
    if (h.appsEntry.contains(AppsEntry.swipeUp)) 'Swipe Apps down: close it',
    'Hold the Wi-Fi icon: Wi-Fi settings',
    "Hold the hotspot icon or card: Android's hotspot page, for its name and password",
    if (!shadeSlider) 'Hold the brightness key: Settings → Display',
    if (beamKey) 'Hold the beam key while smart headlight is paused: turn it back on',
    'Tap the trip: this ride or the whole trip',
    'Tap a warning light: what it means',
    'Two warnings or more: swipe the warning bar, or tap its "1 of 2"',
    'Hold an app in Apps: remove it',
  ];
}
