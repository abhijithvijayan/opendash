import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderOrFamily;

import '../providers/mock_provider.dart';
import '../services/analytics_logger.dart';
import '../services/bt_bridge.dart';
import '../services/prefs_service.dart';
import '../services/rider_prefs.dart';
import 'active_theme.dart';
import 'auto_brightness.dart';
import 'format_settings.dart';
import 'greeting_state.dart';
import 'hints.dart';
import 'island_guide.dart';
import 'riding_lockout.dart';
import 'riding_settings.dart';
import 'settings_state.dart';
import 'shortcut_key.dart';
import 'sound_settings.dart';
import 'temp_readout.dart';
import 'theme_offer.dart';
import 'theme_state.dart';
import 'toast_state.dart';
import 'trip_readout.dart';
import 'widget_panel_state.dart' show clusterPagePreferencesProvider;

/// True while the dash waits on the lock screen for the rider who just
/// unlocked to be known (`screenStateProvider`).
final riderProvider = NotifierProvider<RiderNotifier, bool>(RiderNotifier.new);

/// Puts the settings of the rider HPMS says unlocked on screen
/// (`RiderPrefs`). At each unlock the dash stays on the lock screen until
/// HPMS answers, at most [holdMax], and for [settle] more when the rider
/// changed, so the dash never shows in another rider's theme. Locked, or
/// with no rider known, the last rider's settings stay.
class RiderNotifier extends Notifier<bool> {
  static const holdMax = Duration(milliseconds: 1500);
  static const settle = UiThemeNotifier.duration;

  int _seq = 0;
  Timer? _hold;
  bool _greetDue = false;

  @override
  bool build() {
    ref.onDispose(() => _hold?.cancel());
    if (!useAidlVehicle) return false;
    ref.listen(vehicleProvider.select((v) => v.locked), (was, locked) {
      if (locked) {
        _seq++;
        _greetDue = false;
        _release();
      } else if (was == true) {
        _greetDue = true;
        _check(hold: true, why: 'unlock');
      }
    });
    // At each bind, locked or not: HPMS's current rider is the last one
    // (or the one riding after a restart), and the first read of HPMS's
    // numbers is disk work best not left to the first unlock's hold. A
    // profile that loads after the unlock is asked about again. Neither
    // holds a dash already on screen.
    ref.listen(vehicleProvider.select((v) => v.hhmisConnected), (was, connected) {
      if (connected && was != true) _check(hold: false, why: 'bind');
    });
    ref.listen(vehicleProvider.select((v) => v.profileUserName), (_, _) {
      if (!ref.read(vehicleProvider).locked && _hold == null) _check(hold: false, why: 'profile');
    });
    return false;
  }

  void _release() {
    _hold?.cancel();
    _hold = null;
    if (state) state = false;
  }

  Future<void> _check({required bool hold, required String why}) async {
    final seq = ++_seq;
    final started = AnalyticsLogger.instance.monoMicros;
    if (hold) {
      _hold?.cancel();
      _hold = Timer(holdMax, () {
        logEvent('rider', 'hold_timeout', {});
        _release();
      });
      state = true;
    }
    Object? answer;
    String? error;
    try {
      answer = await ref.read(btBridgeProvider).invoke('riderIdentity');
    } catch (e) {
      error = e is PlatformException ? (e.message ?? e.code) : e.runtimeType.toString();
    }
    if (!ref.mounted || seq != _seq) return;
    final map = answer is Map ? answer : const {};
    final key = map['key'], type = map['type'], name = map['name'];
    final storedOwner = PrefsService.getString(PrefsKeys.riderOwner, '');
    final decided = RiderPrefs.resolve(
      key: key is String ? key : null,
      type: type is String ? type : null,
      owner: storedOwner.isEmpty ? null : storedOwner,
    );
    var changed = false;
    if (decided != null) {
      final owner = decided.owner;
      if (owner != null && owner != storedOwner) await PrefsService.recordOwner(owner);
      if (decided.namespace != PrefsService.rider) {
        await PrefsService.useRider(decided.namespace);
        changed = true;
        if (ref.mounted) _reload();
      }
    }
    logEvent('rider', 'check', {
      'why': why,
      'owner': decided == null ? null : decided.namespace == decided.owner,
      'changed': changed,
      'took_ms': (AnalyticsLogger.instance.monoMicros - started) ~/ 1000,
      'error': ?error,
    });
    if (_greetDue && ref.mounted && !ref.read(vehicleProvider).locked) {
      _greetDue = false;
      final owner = decided == null || decided.namespace == decided.owner;
      ref.read(greetingProvider.notifier).greet(
            rider: decided?.namespace,
            name: owner ? null : (name is String ? name : ''),
          );
    }
    if (!ref.mounted || seq != _seq || !hold || _hold == null) return;
    if (!changed) return _release();
    _hold?.cancel();
    _hold = Timer(settle, _release);
  }

  /// Settings → My scooter → Reset my dashboard settings: the rider in use back to the
  /// app's defaults (`PrefsService.resetRider`), never the owner's. Sends
  /// nothing to the scooter.
  Future<void> resetToDefaults() async {
    if (ref.read(ridingLockoutProvider)) return;
    final owner = PrefsService.getString(PrefsKeys.riderOwner, '');
    await PrefsService.resetRider();
    logEvent('rider', 'reset', {'owner': owner.isNotEmpty && PrefsService.rider == owner});
    if (!ref.mounted) return;
    _reload();
    ref.read(toastProvider.notifier).show('Your dashboard settings are reset');
  }

  /// Every notifier that reads a per-rider key when it is built.
  void _reload() {
    for (final p in <ProviderOrFamily>[
      themeProvider,
      storedThemeIdProvider,
      dayNightStylesProvider,
      autoDarkModeProvider,
      autoThemeProvider,
      brightnessProvider,
      autoBrightnessProvider,
      soundSettingsProvider,
      ridingSettingsProvider,
      use24HourProvider,
      dateOrderProvider,
      useMilesProvider,
      useFahrenheitProvider,
      shortcutChoiceProvider,
      tempsAllProvider,
      tripShowsRideProvider,
      clusterPagePreferencesProvider,
      islandGuideProvider,
      hintsOnProvider,
      welcomeTourProvider,
    ]) {
      ref.invalidate(p);
    }
    ref.read(riderEpochProvider.notifier).bump();
    // The level the scooter replayed for this rider before they were known
    // went into the last rider's store.
    final level = ref.read(vehicleProvider).vehicleBrightness;
    if (level != null) ref.read(brightnessProvider.notifier).mirror(level);
  }
}

/// Counts each change of the settings on screen, for a notifier that
/// [RiderNotifier] cannot invalidate because it hangs off the rider's hold
/// (`hintsProvider`, through the screen state).
final riderEpochProvider = NotifierProvider<RiderEpoch, int>(RiderEpoch.new);

class RiderEpoch extends Notifier<int> {
  @override
  int build() => 0;

  void bump() => state++;
}

/// The "Reset my dashboard settings" confirm is up. Closed by a lock
/// or a ride; confirming re-checks the stop.
final riderResetPromptProvider = NotifierProvider<RiderResetPrompt, bool>(RiderResetPrompt.new);

class RiderResetPrompt extends Notifier<bool> {
  @override
  bool build() {
    ref.listen(ridingLockoutProvider, (_, riding) {
      if (riding) state = false;
    });
    ref.listen(vehicleProvider.select((v) => v.locked), (_, locked) {
      if (locked) state = false;
    });
    return false;
  }

  void ask() {
    if (ref.read(ridingLockoutProvider)) return;
    state = true;
  }

  void cancel() => state = false;

  Future<void> confirm() async {
    if (!state) return;
    state = false;
    await ref.read(riderProvider.notifier).resetToDefaults();
  }
}
