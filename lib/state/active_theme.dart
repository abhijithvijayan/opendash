import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'dev_theme_preview.dart';
import '../services/analytics_logger.dart';
import '../themes/engine/theme_api.dart';
import '../themes/registry.dart';
import 'theme_choice.dart';
import 'theme_states.dart' show installedThemesProvider;
import 'theme_trial.dart';
import 'toast_state.dart';
import 'pack_inbox.dart' show logThemeId;

/// The theme the rider has kept (`ThemeChoice.theme`).
final storedThemeIdProvider = NotifierProvider<StoredThemeId, String>(StoredThemeId.new);

class StoredThemeId extends Notifier<String> {
  @override
  String build() => ThemeChoice.load().theme;

  void set(String id) => state = id;
}

/// The theme meant to be on screen: one on trial, else the kept one.
final chosenSkinProvider = Provider<DashSkin>((ref) {
  if (kDebugMode) {
    final preview = ref.watch(devThemePreviewProvider).theme;
    if (preview != null) return preview;
  }
  // An official gallery theme replaces the same public id when installed.
  ref.watch(installedThemesProvider);
  final trial = ref.watch(themeTrialProvider);
  return themeById(trial?.to ?? ref.watch(storedThemeIdProvider));
});

/// The theme on screen: the chosen one, unless it failed this session.
final activeSkinProvider = Provider<DashSkin>((ref) {
  final chosen = ref.watch(chosenSkinProvider);
  return ref.watch(themeFailureProvider) == chosen.id ? classicTheme : chosen;
});

final themeFailureProvider = NotifierProvider<ThemeFailure, String?>(ThemeFailure.new);

/// A theme that throws while building or painting is set aside for the rest
/// of the session: the rider gets Classic, told once, and the error is
/// logged. The stored choice is kept; the failure may be a one-off. Classic
/// itself is never set aside: it is the dash as it has always been.
class ThemeFailure extends Notifier<String?> {
  @override
  String? build() => null;

  /// Where a theme's own code lives, as it appears in a stack trace.
  @visibleForTesting
  static String Function(DashSkin) sourceOf = themeSource;

  void fail(DashSkin theme, Object error) {
    if (theme.id == classicTheme.id || state == theme.id) return;
    state = theme.id;
    logEvent('theme', 'failed', {'theme': logThemeId(theme.id), 'error': error.runtimeType.toString()});
    ref.read(toastProvider.notifier).show('${theme.name} failed; showing Classic', type: ToastType.warning);
  }
}

String themeSource(DashSkin t) => '/themes/${themeFolder(t)}/';

/// True when [stack] runs through the active theme's own code: that error is
/// the theme's, and Classic takes over instead of the error screen.
bool claimThemeFailure(ProviderContainer container, Object error, StackTrace? stack) {
  final theme = container.read(activeSkinProvider);
  if (theme.id == classicTheme.id || stack == null || !stack.toString().contains(ThemeFailure.sourceOf(theme))) return false;
  // Reported mid-build or mid-paint, when providers may not change.
  Future.microtask(() => container.read(themeFailureProvider.notifier).fail(theme, error));
  return true;
}
