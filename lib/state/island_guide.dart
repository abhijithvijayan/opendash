import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/analytics_logger.dart';
import '../services/prefs_service.dart';

/// The island guide's steps, in order, in OpenDash's own words. Drawn by
/// OpenDash Helper around its live island and row (`GuideMarks.kt`), in
/// two lines at most.
enum GuideStep {
  tap('Tap the island for hazard and more', 'Tap Apps for all your apps'),
  pullDown('Pull it down for all your apps', 'Or pull this row down for them',
      bottomText: 'Pull it up for all your apps', bottomNavText: 'Or pull this row up for them'),
  pullUp('Pull it up to tuck it away', 'Pull the row up to tuck it away',
      bottomText: 'Pull it down to tuck it away', bottomNavText: 'Pull the row down to tuck it away'),
  hold('Press and hold, then drag to move it', 'Press and hold the row, then drag to move it'),
  // The closing tip: the high beam key is a backup control, off until a
  // rider with a broken handlebar switch turns it on.
  nav('Dashboard and Back stay. Handlebar switch broken? See My scooter', 'Dashboard and Back stay. Handlebar switch broken? See My scooter');

  const GuideStep(this.text, this.navText, {this.bottomText, this.bottomNavText});
  final String text;

  /// The step on an island kept to the bottom edge, where the pulls are
  /// mirrored (`DashIsland._atBottom`).
  final String? bottomText;
  final String? bottomNavText;

  String textFor({required bool row, required bool bottom}) =>
      row ? (bottom ? bottomNavText : null) ?? navText : (bottom ? bottomText : null) ?? text;

  /// Over an app that is not for riding only the row is drawn (Dashboard,
  /// Back, Apps): the step as it reads there.
  final String navText;
}

final islandGuideProvider = NotifierProvider<IslandGuide, GuideStep?>(IslandGuide.new);

/// Where the rider is in the guide: the step waiting for its gesture or
/// Next, or null once done or skipped. Kept in prefs, written once per
/// step: it never grows. Whether it is shown now is the island's to say
/// (`DashIsland`): over an app, stopped, unlocked, nothing holding it.
class IslandGuide extends Notifier<GuideStep?> {
  @override
  GuideStep? build() {
    final next = PrefsService.getInt(PrefsKeys.islandGuide, 0);
    return next >= 0 && next < GuideStep.values.length ? GuideStep.values[next] : null;
  }

  void _go(int next, String how) {
    final step = state;
    if (step != null) logEvent('island', 'guide', {'step': step.name, 'how': how});
    PrefsService.setInt(PrefsKeys.islandGuide, next);
    state = next < GuideStep.values.length ? GuideStep.values[next] : null;
  }

  /// The rider did something on the island: [kind] is a gesture
  /// (`pull_down`, `pull_up`, `hold`; a pull already mirrored for an island
  /// at the bottom, so `pull_down` is away from its edge), `tap` (the row)
  /// or `dashboard`.
  void heard(String kind) {
    final step = state;
    if (step == null) return;
    final did = switch (step) {
      GuideStep.tap => kind == 'tap',
      GuideStep.pullDown => kind == 'pull_down',
      GuideStep.pullUp => kind == 'pull_up',
      GuideStep.hold => kind == 'hold',
      GuideStep.nav => kind == 'dashboard',
    };
    if (did) _go(step.index + 1, 'did');
  }

  void next() {
    final step = state;
    if (step != null) _go(step.index + 1, 'next');
  }

  void skip() {
    if (state != null) _go(GuideStep.values.length, 'skip');
  }

  void replay() {
    PrefsService.setInt(PrefsKeys.islandGuide, 0);
    state = GuideStep.values.first;
    logEvent('island', 'guide', {'step': GuideStep.values.first.name, 'how': 'replay'});
  }
}
