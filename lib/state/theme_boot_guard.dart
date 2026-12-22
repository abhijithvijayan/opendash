import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/analytics_logger.dart';
import '../services/prefs_service.dart';
import '../themes/registry.dart';
import 'active_theme.dart';
import 'screen_state.dart';
import 'theme_choice.dart';
import 'toast_state.dart';
import 'pack_inbox.dart' show logThemeId;

/// The kept theme across boots. `ThemeFailure` catches what a theme throws,
/// for one session; this catches what throws nothing (a hang, a kill, a
/// power cut mid-start) and a theme that fails every session. A boot counts
/// against the kept theme until it has been on screen for [stableAfter]
/// without failing, or the screen has gone to sleep with it up; after
/// [limit] boots like that in a row, the next one starts on Classic. A dash
/// that froze on it and never came back (the Android watchdog, `hung`)
/// counts as well, however long it had run, and is not cleared by a good
/// session: [limit] of those and it is set aside too.
class ThemeBootGuard {
  static const limit = 2;
  static const stableAfter = Duration(seconds: 30);

  /// Before the container is built, so nothing has read the choice yet.
  static void atBoot({String? hung, bool themeHandoffPending = false}) {
    final choice = ThemeChoice.load();
    if (choice.theme == classicTheme.id) {
      PrefsService.remove(PrefsKeys.themeStrikes);
      PrefsService.remove(PrefsKeys.themeHangs);
      return;
    }
    // A gallery theme whose pack is not yet restored draws as Classic; that
    // safe fallback must not count as a failed boot of the saved theme.
    if (themeById(choice.theme).id != choice.theme) return;
    final boots = _count(PrefsKeys.themeStrikes, choice.theme);
    var hangs = _count(PrefsKeys.themeHangs, choice.theme);
    if (hung == choice.theme) {
      hangs++;
      logEvent('theme', 'hang_counted', {
        'theme': logThemeId(choice.theme),
        'hangs': hangs,
      });
    }
    if (hangs >= limit || (!themeHandoffPending && boots >= limit)) {
      choice.switchTo(classicTheme.id).save();
      PrefsService.remove(PrefsKeys.themeStrikes);
      PrefsService.remove(PrefsKeys.themeHangs);
      PrefsService.setString(PrefsKeys.themeSetAside, choice.theme);
      logEvent('theme', 'set_aside', {
        'theme': logThemeId(choice.theme),
        if (!themeHandoffPending && boots >= limit)
          'boots': boots
        else
          'hangs': hangs,
      });
      return;
    }
    if (hangs > 0) {
      PrefsService.setString(PrefsKeys.themeHangs, '${choice.theme}:$hangs');
    }
    if (themeHandoffPending) return;
    PrefsService.setString(
      PrefsKeys.themeStrikes,
      '${choice.theme}:${boots + 1}',
    );
  }

  /// A `<themeId>:<n>` count, 0 when it is another theme's.
  static int _count(String key, String themeId) {
    final raw = PrefsService.getString(key, '');
    final at = raw.lastIndexOf(':');
    if (at < 0 || raw.substring(0, at) != themeId) return 0;
    return int.tryParse(raw.substring(at + 1)) ?? 0;
  }

  static void _stable(String themeId) {
    if (_count(PrefsKeys.themeStrikes, themeId) > 0) {
      PrefsService.remove(PrefsKeys.themeStrikes);
    }
  }
}

/// Read once per container: tells the rider about a theme set aside at boot,
/// and clears the count once the kept theme has proved itself this session.
final themeBootGuardProvider = Provider<void>((ref) {
  final setAside = PrefsService.getString(PrefsKeys.themeSetAside, '');
  if (setAside.isNotEmpty) {
    final name = themeById(setAside).name;
    // After the build, when providers may change; a container gone by then
    // (a Retry) leaves the notice for the next one.
    Future.microtask(() {
      if (!ref.mounted) return;
      PrefsService.remove(PrefsKeys.themeSetAside);
      ref
          .read(toastProvider.notifier)
          .show(
            '$name stopped working; back on Classic',
            type: ToastType.warning,
            duration: const Duration(seconds: 8),
          );
    });
  }

  Timer? timer;
  void watch() {
    timer?.cancel();
    final active = ref.read(activeSkinProvider).id;
    if (active == classicTheme.id || ref.read(themeFailureProvider) != null) {
      return;
    }
    if (ref.read(sessionProvider).asleep) return ThemeBootGuard._stable(active);
    timer = Timer(
      ThemeBootGuard.stableAfter,
      () => ThemeBootGuard._stable(active),
    );
  }

  ref.listen(activeSkinProvider, (_, _) => watch());
  ref.listen(themeFailureProvider, (_, _) => watch());
  ref.listen(sessionProvider.select((s) => s.asleep), (_, _) => watch());
  ref.onDispose(() => timer?.cancel());
  watch();
});
