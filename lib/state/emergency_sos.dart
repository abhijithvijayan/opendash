import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/vehicle_data.dart';
import '../providers/mock_provider.dart';
import '../services/analytics_logger.dart';
import '../services/bt_bridge.dart';
import 'prompt_surface.dart';
import 'safety_screen.dart';
import 'scooter_capabilities.dart';
import 'toast_state.dart';

/// MoveOS 5's Emergency SOS, as stock `VehicleInfoManager.handleAccidentScreen`
/// runs it: when the rider's setting is on in HPMS (`getEmergencySOSSetting`),
/// an accident counts down 10 s; at the end it asks for help, as the
/// "Get help" button does, and alerts the emergency contacts through HPMS
/// (`sendSOSToContacts`). "I'm safe" during the countdown tells them the
/// rider is safe (`sendMarkAsSafeToContacts(true)`); after it, it marks the
/// rider safe without a message (`false`). `ACCIDENT_EMERGENCY_WINDOW`
/// stops the countdown. 4.6.14 has none of it.
///
/// The countdown only runs while the accident screen is on OpenDash's own
/// screen, the one surface it is drawn on.
class EmergencySos {
  const EmergencySos({this.secondsLeft});

  /// The countdown to the alert; null when none is running.
  final int? secondsLeft;
}

final emergencySosProvider = NotifierProvider<EmergencySosNotifier, EmergencySos>(EmergencySosNotifier.new);

class EmergencySosNotifier extends Notifier<EmergencySos> {
  /// Stock `SOSTimer(10000, 1000)`.
  static const countdownSeconds = 10;

  /// Where stock shows `NotificationText.EMERGENCY_CONTACT_SOS_ALERT` /
  /// `_SAFE_ALERT`, in our words.
  static const sosAlerted = 'Your emergency contact has your live location';
  static const safeAlerted = "Told your emergency contacts you're safe";
  static const sosFailed = 'Contacts not alerted. Call $emergencyNumber if urgent';

  Timer? _tick;
  int _accident = 0;
  bool _on = false;
  bool _contactsTold = false;

  @override
  EmergencySos build() {
    final safety = ref.read(safetyScreenProvider.notifier);
    safety.onReply = (safe, told) => answered(safe: safe, after: told);
    ref.onDispose(() {
      _tick?.cancel();
      safety.onReply = null;
    });
    ref.listen(vehicleProvider.select((v) => (v.accidentDetected, v.accidentEmergencyWindow)), _onAccident);
    ref.listen(ownScreenVisibleProvider, (_, _) => _schedule());
    ref.listen(safetyScreenProvider.select((s) => s.screen == SafetyScreen.accident), (_, _) => _schedule());
    final v = ref.read(vehicleProvider);
    if (v.accidentDetected) {
      Future.microtask(() async {
        if (!ref.mounted) return;
        await _onAccident(null, (true, v.accidentEmergencyWindow));
      });
    }
    return const EmergencySos();
  }

  bool get _visible =>
      ref.read(ownScreenVisibleProvider) && ref.read(safetyScreenProvider).screen == SafetyScreen.accident;

  Future<void> _onAccident((bool, bool)? prev, (bool, bool) next) async {
    if (!ref.mounted) return;
    final (accident, window) = next;
    final (wasAccident, wasWindow) = prev ?? (false, false);
    if (!accident) {
      _accident++;
      _stop('closed');
      _on = false;
      _contactsTold = false;
      return;
    }
    if (window && !wasWindow) _stop('emergency_window');
    if (wasAccident || !ref.read(scooterCapabilitiesProvider).emergencySos) return;
    final accidentId = ++_accident;
    final on = await _hpms('getEmergencySOSSetting') == true;
    if (!ref.mounted) return;
    final v = ref.read(vehicleProvider);
    if (accidentId != _accident || !v.accidentDetected) return;
    _on = on;
    logEvent('safety', 'sos_setting', {'on': on});
    if (on && !v.accidentEmergencyWindow) {
      state = const EmergencySos(secondsLeft: countdownSeconds);
      logEvent('safety', 'sos_countdown', {'event': 'start', 'visible': _visible});
      _schedule();
    }
  }

  void _schedule() {
    final running = state.secondsLeft != null;
    if (running && _visible) {
      _tick ??= Timer.periodic(const Duration(seconds: 1), (_) => _onTick());
    } else if (_tick != null) {
      _tick!.cancel();
      _tick = null;
      if (running) logEvent('safety', 'sos_countdown', {'event': 'paused', 'left': state.secondsLeft});
    }
  }

  void _onTick() {
    final left = (state.secondsLeft ?? 0) - 1;
    if (left > 0) {
      state = EmergencySos(secondsLeft: left);
      return;
    }
    _stop('expired');
    ref.read(safetyScreenProvider.notifier).reply(safe: false);
  }

  void _stop(String reason) {
    _tick?.cancel();
    _tick = null;
    if (state.secondsLeft == null) return;
    logEvent('safety', 'sos_countdown', {'event': reason, 'left': state.secondsLeft});
    state = const EmergencySos();
  }

  /// The rider's answer on the accident screen, or the countdown's end
  /// ([SafetyScreenNotifier.reply]). The contacts hear once per accident.
  /// Its toast waits for [after], the vehicle's own.
  Future<void> answered({required bool safe, Future<void>? after}) async {
    final counting = state.secondsLeft != null;
    _stop(safe ? 'safe' : 'help');
    if (!_on || _contactsTold) return;
    _contactsTold = true;
    final toasts = ref.read(toastProvider.notifier);
    if (safe) {
      final ok = await _hpms('sendMarkAsSafeToContacts', notify: counting);
      await after;
      if (ok == true && counting) toasts.show(safeAlerted, type: ToastType.success);
      return;
    }
    final ok = await _hpms('sendSOSToContacts');
    await after;
    if (ok == true) {
      toasts.show(sosAlerted, type: ToastType.success, duration: const Duration(seconds: 6));
    } else {
      toasts.show(sosFailed, type: ToastType.warning, duration: const Duration(seconds: 8));
    }
  }

  /// Contacts, location and HPMS's reply text never reach here or the log.
  Future<Object?> _hpms(String method, {bool notify = false}) async {
    Object? answer;
    String? error;
    try {
      answer = await ref.read(btBridgeProvider).invoke('hpmsSos', {'method': method, 'notify': notify});
    } catch (e) {
      error = e is PlatformException ? e.code : e.runtimeType.toString();
    }
    logEvent('safety', 'sos_hpms', {
      'method': method,
      if (method == 'sendMarkAsSafeToContacts') 'notify': notify,
      'answer': answer is bool ? answer : null,
      'error': error,
    });
    return answer;
  }
}
