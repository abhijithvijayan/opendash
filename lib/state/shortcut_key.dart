import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/app_catalog.dart';
import '../services/analytics_logger.dart';
import '../services/build_info.dart';
import '../services/prefs_service.dart';
import '../themes/registry.dart';
import 'active_theme.dart';
import 'apps_state.dart';
import 'catalog_state.dart';
import 'ota_state.dart';

const shortcutNone = 'none';

/// Not an app: the key locks the scooter on a second tap ([ShortcutLock]).
const shortcutLock = 'lock';

/// The apps the dashboard's shortcut key may open: what is opened with one
/// tap and nothing more (no passcode, nothing built in), and what Apps would
/// show this rider ([CatalogApp.shownWith]), the apps for the ride first.
List<CatalogApp> shortcutChoicesFor(List<CatalogApp> catalog, Map<String, AppStatus> status, {required bool beta}) => [
      for (final ride in [true, false])
        for (final a in catalog)
          if (a.usableWhileRiding == ride &&
              !a.passcode &&
              !a.systemApp &&
              !a.comingSoon &&
              a.shownWith(status[a.id], build: BuildInfo.number ?? 0, beta: beta))
            a,
    ];

/// [shortcutChoicesFor] the catalogue in use and what is installed.
final shortcutChoicesProvider = Provider<List<CatalogApp>>(
    (ref) => shortcutChoicesFor(ref.watch(catalogProvider), ref.watch(appManagerProvider), beta: ref.watch(betaChannelProvider)));

final shortcutChoiceProvider = NotifierProvider<ShortcutChoice, String?>(ShortcutChoice.new);

/// What the rider chose in Settings → General: an app id, [shortcutLock],
/// [shortcutNone], or null while never chosen.
class ShortcutChoice extends Notifier<String?> {
  @override
  String? build() {
    final stored = PrefsService.getString(PrefsKeys.shortcutKey, '');
    return stored.isEmpty ? null : stored;
  }

  void choose(String id) {
    logSettingsChange('shortcutKey', state, id);
    state = id;
    PrefsService.setString(PrefsKeys.shortcutKey, id);
  }
}

/// The app on the shortcut key; null when the key is Lock or none.
/// Held back until the apps have been looked at once: before that every app
/// reads as not installed, and an app from outside the catalogue is not
/// offered at all. An app that is no longer offered leaves no key, never
/// Lock in its place.
final shortcutAppProvider = Provider<CatalogApp?>((ref) {
  final chosen = ref.watch(shortcutChoiceProvider);
  if (chosen == null || chosen == shortcutNone || chosen == shortcutLock) return null;
  final choices = ref.watch(shortcutChoicesProvider);
  if (!ref.watch(appsScannedProvider)) return null;
  return choices.where((a) => a.id == chosen).firstOrNull;
});

/// Never chosen (nothing stored), the key is Lock (2026-12-07, the owner's call: the one key
/// every rider has a use for, with nothing to install); Classic shows none,
/// its dash stays as riders know it and the key is one choice away in
/// Settings → General.
final shortcutIsLockProvider = Provider<bool>((ref) {
  final chosen = ref.watch(shortcutChoiceProvider);
  if (chosen != null) return chosen == shortcutLock;
  return ref.watch(activeSkinProvider.select((t) => t.id)) != classicTheme.id;
});

/// The way back to an app is on the shortcut key when that key is the app's
/// own and the theme draws it: the Apps key and the "Back to" chip then stay
/// as they are, rather than a second key naming the same app (2026-12-05,
/// Apex showed Android Auto twice side by side).
final wayBackOnShortcutProvider = Provider<bool>((ref) {
  final resume = ref.watch(projectionResumeProvider);
  final shortcut = ref.watch(shortcutAppProvider);
  return resume != null && shortcut != null && resume.id == shortcut.id && (ref.watch(activeSkinProvider.select((t) => t.tour?.shortcutKey)) ?? false);
});
