import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/mock_provider.dart';
import '../services/analytics_logger.dart';
import '../services/platform_provider.dart';
import '../themes/registry.dart';
import 'active_theme.dart';
import 'companion_setup.dart';
import 'ota_state.dart';
import 'pack_inbox.dart';
import 'riding_lockout.dart';
import 'settings_state.dart' show autoDarkModeProvider;
import 'theme_states.dart';
import 'theme_state.dart' show autoThemeProvider;
import 'theme_trial.dart';

final themeHandoffProvider = NotifierProvider<ThemeHandoff, void>(ThemeHandoff.new);

/// The theme the rider picked in the companion phone app while installing:
/// `companion/theme-pending.json`, `{"v":1,"theme":<id>,"from":"companion"}`.
/// Kept as if picked in Settings → Display, then removed.
///
/// The phone writes it while OpenDash is stopped, just before starting it,
/// or, on a first install (no folder to write into yet), just after. So a
/// theme the rider keeps on the scooter during this run was chosen after
/// the phone's pick, and wins (Classic put in by a withdrawal is not the
/// rider's pick). Times are not compared: the head unit's clock boots at the
/// firmware date, and a push keeps the phone's file time.
///
/// Read as soon as it is there, applied only while not riding and unlocked;
/// otherwise at the next such moment.
class ThemeHandoff extends Notifier<void> {
  static const lookEvery = Duration(seconds: 5);
  static const lookFor = Duration(minutes: 3);

  Timer? _timer;
  bool _riderChose = false;
  bool _applying = false;
  bool _busy = false;
  bool _applyQueued = false;

  /// Read from the inbox and waiting for a stop: a whole layout is never
  /// swapped on the move.
  String? _pending;

  @override
  void build() {
    ref.onDispose(() => _timer?.cancel());
    ref.listen(storedThemeIdProvider, (was, now) {
      if (_applying) return;
      // Classic put in place of a theme taken off is the catalogue's doing.
      final withdrawn = now == classicTheme.id && was != null && (ref.read(themeStatesProvider)[was]?.takenOff ?? false);
      if (!withdrawn) _riderChose = true;
    });
    ref.listen(ridingLockoutProvider, (_, _) => _queueApply());
    ref.listen(vehicleProvider.select((v) => v.locked), (_, _) => _queueApply());
    _timer = Timer.periodic(lookEvery, (t) {
      if (t.tick * lookEvery.inSeconds > lookFor.inSeconds) return t.cancel();
      unawaited(look());
    });
    Future.microtask(look);
  }

  Future<void> look() async {
    if (!ref.mounted) return;
    if (_busy) return;
    _busy = true;
    try {
      // A channel sent with the theme is taken first: a beta theme sent
      // with the beta channel would otherwise be refused as off it.
      await ref.read(otaProvider.notifier).takeChannel();
      if (!ref.mounted) return;
      // Packs and pictures the companion sent wait for a stop themselves.
      unawaited(ref.read(packInboxProvider.notifier).look());
      final platform = ref.read(platformServiceProvider);
      final raw = await platform.companionThemePending();
      if (raw == null || !ref.mounted) return;
      await platform.companionThemePendingClear();
      if (!ref.mounted) return;
      _take(raw);
      ref.read(companionSetupProvider.notifier).took('theme');
    } catch (_) {
      // Left for the next look, or the next start.
    } finally {
      _busy = false;
    }
  }

  void _take(String raw) {
    final theme = companionThemeId(raw);
    if (theme == null) return _log(null, false, 'unreadable');
    if (!themeRegistry.any((t) => t.id == theme)) return _log(theme, false, 'unknown_theme');
    // The phone writes one theme per install: once one is read, nothing
    // more is looked for.
    _timer?.cancel();
    _pending = theme;
    if (_held) {
      logEvent('theme', 'handoff_held', {'theme': theme});
      return;
    }
    _apply();
  }

  void _log(String? theme, bool applied, String reason) =>
      logEvent('theme', 'handoff', {'theme': theme, 'applied': applied, 'reason': reason});

  bool get _held => ref.read(ridingLockoutProvider) || ref.read(vehicleProvider).locked;

  /// Just after, never inside a listener, as `ThemeWithdrawal._queueCheck`.
  void _queueApply() {
    if (_pending == null || _applyQueued) return;
    _applyQueued = true;
    scheduleMicrotask(() {
      _applyQueued = false;
      if (ref.mounted && _pending != null && !_held) _apply();
    });
  }

  void _apply() {
    final theme = _pending;
    if (theme == null) return;
    _pending = null;
    // One naming the rider's own theme changes nothing, so it is never
    // refused, even withdrawn: that switch is the withdrawal's.
    final refusal = theme == ref.read(storedThemeIdProvider) ? null : ref.read(themeRefusalProvider(theme));
    if (refusal != null) {
      logEvent('theme', 'refused', {'theme': theme, 'reason': refusal});
      return _log(theme, false, refusal);
    }
    if (_riderChose) return _log(theme, false, 'rider_chose');
    // A rider who already keeps a theme of their own (one an update carried
    // over, or one they picked) is asked, not overruled: the phone's pick
    // can be a stale one. It is a trial they keep with a tap.
    final kept = ref.read(storedThemeIdProvider);
    if (kept != classicThemeId && kept != theme) {
      final tried = ref
          .read(themeTrialProvider.notifier)
          .start(theme, source: 'companion');
      return _log(theme, false, tried ? 'trial' : 'kept_own');
    }
    ref.read(themeTrialProvider.notifier).revert('companion');
    _applying = true;
    try {
      keepTheme(ref, theme);
      if (ref.read(autoDarkModeProvider).enabled) ref.read(autoThemeProvider.notifier).reassert();
    } finally {
      _applying = false;
    }
    _log(theme, true, 'kept');
  }
}

/// The theme id in the companion's `theme-pending.json`
/// (`{"v":1,"theme":<id>}`), or null for anything else.
String? companionThemeId(String raw) {
  Object? json;
  try {
    json = jsonDecode(raw);
  } on FormatException {
    return null;
  }
  return json is Map && json['v'] == 1 && json['theme'] is String ? json['theme'] as String : null;
}
