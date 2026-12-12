import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/analytics_logger.dart';
import '../services/prefs_service.dart';
import 'passcode_gate.dart';

/// Whether opening a protected app (one the catalogue marks with a
/// passcode: Files, Terminal, OTA Shield) or one of Android's own pages
/// asks for the passcode first. On by default; a rider who switches
/// between apps often (an app developer) may turn it off. Turning it
/// either way asks for the passcode itself.
final appsPasscodeProvider = NotifierProvider<AppsPasscode, bool>(AppsPasscode.new);

class AppsPasscode extends Notifier<bool> {
  @override
  bool build() => PrefsService.getBool(PrefsKeys.appsPasscode, true);

  /// Asks for the passcode, then sets [on].
  void request(bool on) {
    if (on == state) return;
    ref.read(passcodeGateProvider.notifier).request(
      purpose: on
          ? 'Enter passcode to ask for it when opening apps'
          : 'Enter passcode to open apps without it',
      onSuccess: () {
        logSettingsChange('appsPasscode', state, on);
        state = on;
        PrefsService.setBool(PrefsKeys.appsPasscode, on);
      },
    );
  }
}
