import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/mock_provider.dart';
import '../services/analytics_logger.dart';
import '../services/prefs_service.dart';
import '../themes/engine/theme_api.dart';
import '../themes/registry.dart';
import 'active_theme.dart';
import 'pack_inbox.dart' show logThemeId, packStoreProvider;
import 'pack_registry.dart';
import 'safety_screen.dart';
import 'theme_choice.dart';
import 'theme_offer.dart';
import 'gallery_state.dart' show openThemeListAtGallery;
import 'settings_state.dart';
import 'theme_state.dart';
import 'theme_states.dart';
import 'toast_state.dart';

/// A theme on screen for a few seconds before the rider keeps it. Nothing
/// is stored until Keep; no answer, setting off, locking or a safety screen
/// puts the kept theme back at once, so nobody rides away in a layout they
/// did not choose.
class ThemeTrial {
  const ThemeTrial({
    required this.from,
    required this.to,
    required this.secondsLeft,
    this.source = '',
  });
  final String from;
  final String to;
  final int secondsLeft;

  /// Where it was started (`picker`, `gallery`, `card`, `whats_new`): a
  /// skipped library preview returns to Themes when it came from there.
  final String source;
}

final themeTrialProvider = NotifierProvider<ThemeTrialNotifier, ThemeTrial?>(
  ThemeTrialNotifier.new,
);

class ThemeTrialNotifier extends Notifier<ThemeTrial?> {
  // 15 s was too short to look round the dash, open the shade and check a page.
  static const length = 30;
  Timer? _tick;

  /// How long a trial waits for a speed that is no longer vouched for,
  /// reading zero, to be proven again before it counts as moving.
  static const unsureFor = Duration(seconds: 2);
  Timer? _unsure;

  /// The theme a trial ended on the move gave back to, until the next stop.
  String? _endedMoving;

  @override
  ThemeTrial? build() {
    ref.onDispose(() {
      _tick?.cancel();
      _unsure?.cancel();
    });
    ref.listen(vehicleProvider.select((v) => v.provenStopped), (_, stopped) {
      if (!stopped) {
        // A speed above zero is the rider setting off: back at once. A
        // speed that only stopped being vouched for (the scooter's data
        // quiet for a moment) is given [unsureFor] to come back: four
        // trials in six ended within 25 ms of starting, standing still, when
        // an install held the dashboard past the stale limit (the owner's
        // log, 2026-12-22).
        if (ref.read(vehicleProvider).speed > 0) {
          _unsure?.cancel();
          _unsure = null;
          revert('moving');
        } else if (state != null) {
          _unsure ??= Timer(unsureFor, () {
            _unsure = null;
            if (!ref.read(vehicleProvider).provenStopped) revert('moving');
          });
        }
        return;
      }
      _unsure?.cancel();
      _unsure = null;
      if (_endedMoving case final from?) {
        // Ended as the rider set off, with no time to read why: said at the
        // next stop.
        _endedMoving = null;
        ref.read(toastProvider.notifier).show('Theme trial ended: ${themeById(from).name} is back');
      }
    });
    ref.listen(vehicleProvider.select((v) => v.locked), (_, locked) {
      if (locked) revert('locked');
    });
    ref.listen(safetyScreenProvider.select((s) => s.screen), (_, s) {
      if (s != null) revert('safety_screen');
    });
    return null;
  }

  /// Puts [themeId] on screen for [length] seconds. Refused unless the
  /// scooter is unlocked and proven stopped, and for a theme the rider may
  /// not pick (withdrawn, or off their channel).
  bool start(String themeId, {required String source}) {
    final v = ref.read(vehicleProvider);
    final current = ref.read(storedThemeIdProvider);
    if (themeId == (state?.to ?? current)) return false;
    final refusal = ref.read(themeRefusalProvider(themeId));
    if (refusal != null) {
      logEvent('theme', 'refused', {
        'theme': logThemeId(themeId),
        'reason': refusal,
      });
      return false;
    }
    if (v.locked || !v.provenStopped) {
      logEvent('theme', 'trial', {
        'theme': logThemeId(themeId),
        'source': source,
        'allowed': false,
      });
      ref.read(toastProvider.notifier).show('Stop to try a theme');
      return false;
    }
    _tick?.cancel();
    _endedMoving = null;
    state = ThemeTrial(
      from: current,
      to: themeId,
      secondsLeft: length,
      source: source,
    );
    logEvent('theme', 'trial', {
      'theme': logThemeId(themeId),
      'from': logThemeId(current),
      'source': source,
    });
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      final s = state;
      if (s == null) return;
      if (s.secondsLeft <= 1) {
        revert('timeout');
      } else {
        state = ThemeTrial(
          from: s.from,
          to: s.to,
          secondsLeft: s.secondsLeft - 1,
          source: s.source,
        );
      }
    });
    return true;
  }

  /// The theme on trial becomes the rider's, with the palettes it had when
  /// last kept, or its defaults.
  void keep() {
    final s = state;
    if (s == null) return;
    _tick?.cancel();
    // A staged update: the new version takes the installed one's place.
    final to = PackRegistry.stagedFor(s.to) == null
        ? s.to
        : _promote() ?? s.from;
    keepTheme(ref, to);
    logEvent('theme', 'kept', {
      'theme': logThemeId(to),
      'from': logThemeId(s.from),
      if (to != s.to) 'update': true,
    });
    state = null;
    ref.read(themeGuideProvider.notifier).afterKeep(s.from, to);
  }

  /// The staged update made the installed pack; its id, or null when it
  /// could not be.
  String? _promote() {
    final store = ref.read(packStoreProvider);
    final e = store?.promote();
    stagedThemes.clear();
    if (store == null || e == null) return null;
    final theme = PackRegistry.load(store, e);
    if (theme == null) return null;
    PackRegistry.add(theme);
    ref.read(installedThemesProvider.notifier).changed();
    logEvent('theme', 'pack_updated', {
      'id': logThemeId(e.storedId),
      'version': e.version,
    });
    return e.storedId;
  }

  /// The rider's Go back: restore the kept theme and return to Themes when
  /// the preview came from its picker or gallery.
  void goBack() => revert('go_back');

  void revert(String reason) {
    final s = state;
    if (s == null) return;
    _tick?.cancel();
    logEvent('theme', 'reverted', {
      'theme': logThemeId(s.to),
      'reason': reason,
    });
    state = null;
    _endedMoving = reason == 'moving' ? s.from : null;
    // A staged update gone back from: its files go, the installed one stays.
    if (PackRegistry.stagedFor(s.to) != null) {
      ref.read(packStoreProvider)?.discard();
      stagedThemes.clear();
    }
    if (reason == 'go_back' || reason == 'timeout') {
      // Back where the trial was picked: the gallery's on Get themes.
      if (s.source == 'gallery') {
        openThemeListAtGallery(ref);
      } else if (s.source == 'picker') {
        openThemeList(ref);
      }
    }
  }
}

/// Stores [themeId] as the rider's theme and puts its palette on screen:
/// its day palette while a light one is up, so a theme kept at noon is not
/// dark until the next sunrise.
void keepTheme(Ref ref, String themeId) {
  final current = ThemeChoice.load();
  var next = current.switchTo(themeId);
  final side = current.shownPalette.isLight ? next.day : next.night;
  if (side != null) next = next.copyWith(palette: side);
  next.save();
  // Only what the rider could pick here: a beta theme a stable rider never
  // saw is still new to them once they join beta, or once it is stable.
  final seen = {
    ...PrefsService.getString(
      PrefsKeys.themeSeen,
      '',
    ).split(',').where((s) => s.isNotEmpty),
    for (final t in ref.read(selectableThemesProvider)) t.id,
    themeId,
  };
  PrefsService.setString(PrefsKeys.themeSeen, seen.join(','));
  // Picked again: should it be taken off again, the rider is told again.
  final told = PrefsService.getString(
    PrefsKeys.themeWithdrawnShown,
    '',
  ).split(',').where((s) => s.isNotEmpty).toList();
  if (told.remove(themeId)) {
    PrefsService.setString(PrefsKeys.themeWithdrawnShown, told.join(','));
  }
  ref.read(storedThemeIdProvider.notifier).set(themeId);
  ref.read(themeProvider.notifier).show(next.shownPalette);
  // Under Auto the side is the sun's, not the last theme's: a theme kept
  // after one with only a dark style was dark at noon.
  if (ref.read(autoDarkModeProvider).enabled) {
    ref.read(autoThemeProvider.notifier).reassert();
  }
}

/// The host choices that moved between two themes, for the guide after Keep.
List<HostChange> hostChanges(String from, String to) =>
    themeById(to).host.changesFrom(themeById(from).host);
