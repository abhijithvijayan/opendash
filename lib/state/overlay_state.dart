
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'apps_state.dart';
import 'crash_recovery.dart';
import 'media_state.dart';
import 'ota_state.dart';
import 'riding_lockout.dart';
import 'settings_state.dart';

/// Title of the topmost full-screen overlay, or null on the dashboard.
/// Children of settings win over settings itself, which stays mounted
/// underneath them.
final overlayTitleProvider = Provider<String?>((ref) {
  if (ref.watch(themeLibraryOpenProvider)) return 'Themes';
  if (ref.watch(licensesScreenOpenProvider)) return 'Licenses';
  if (ref.watch(touchTestOpenProvider)) return 'Touch test';
  if (ref.watch(otaScreenOpenProvider)) return 'Updates';
  if (ref.watch(btScreenOpenProvider)) return 'Bluetooth Devices';
  if (ref.watch(diagnosticsOpenProvider)) return 'Diagnostics';
  if (ref.watch(appLauncherOpenProvider)) return 'Apps';
  if (ref.watch(settingsScreenOpenProvider)) return 'Settings';
  return null;
});

/// A moving scooter keeps the full status bar (turn signals, beams) and its
/// warnings, so the toolbar only stands in while stopped. Every overlay
/// closes on the lockout; an OTA install is the one that outlives it.
final overlayToolbarVisibleProvider = Provider<bool>((ref) =>
    ref.watch(overlayTitleProvider) != null &&
    !ref.watch(ridingLockoutProvider));

/// Closes whatever the toolbar is titled for. An OTA install refuses to
/// close, which is why the result says whether anything happened.
bool closeTopOverlay(WidgetRef ref) {
  if (ref.read(themeLibraryOpenProvider)) {
    ref.read(themeLibraryOpenProvider.notifier).close();
  } else if (ref.read(licensesScreenOpenProvider)) {
    ref.read(licensesScreenOpenProvider.notifier).close();
  } else if (ref.read(touchTestOpenProvider)) {
    ref.read(touchTestOpenProvider.notifier).close();
  } else if (ref.read(otaScreenOpenProvider)) {
    if (ref.read(otaProvider).status == OtaStatus.installing) return false;
    ref.read(otaScreenOpenProvider.notifier).close();
  } else if (ref.read(btScreenOpenProvider)) {
    ref.read(btScreenOpenProvider.notifier).close();
  } else if (ref.read(diagnosticsOpenProvider)) {
    ref.read(diagnosticsOpenProvider.notifier).close();
  } else if (ref.read(appLauncherOpenProvider)) {
    ref.read(appLauncherOpenProvider.notifier).close();
  } else if (ref.read(settingsScreenOpenProvider)) {
    ref.read(settingsScreenOpenProvider.notifier).close();
  } else {
    return false;
  }
  return true;
}
