import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/analytics_logger.dart';

enum CalibrationPhase { idle, waiting, done, failed, noAnswer, stopped }

final calibrationProvider = NotifierProvider<HillHoldCalibration, CalibrationPhase>(HillHoldCalibration.new);

/// The hill-hold (IMU) calibration the rider asked for, from the request to
/// its answer (`BOOL_USER_CALIBRATION_STATUS`, from the VCU's
/// USER_CALIBRATION_SUCCESS / _FAIL). Stock only logs the answer and closes
/// its calibration screens at any vehicle state change; here a state change
/// stops the wait, and an answer counts only while it is waited for.
class HillHoldCalibration extends Notifier<CalibrationPhase> {
  static const answerWithin = Duration(seconds: 30);
  Timer? _timeout;

  @override
  CalibrationPhase build() {
    ref.onDispose(() => _timeout?.cancel());
    return CalibrationPhase.idle;
  }

  void asked() {
    _timeout?.cancel();
    state = CalibrationPhase.waiting;
    _timeout = Timer(answerWithin, () => _end(CalibrationPhase.noAnswer));
  }

  /// The vehicle state moved (`RidingSettingsNotifier` watches it: this
  /// provider cannot, as the vehicle notifier reads it).
  void vehicleStateChanged() {
    if (state == CalibrationPhase.waiting) _end(CalibrationPhase.stopped);
  }

  /// True when the rider was waiting for it.
  bool answered(bool ok) {
    if (state != CalibrationPhase.waiting) return false;
    _end(ok ? CalibrationPhase.done : CalibrationPhase.failed);
    return true;
  }

  void dismiss() {
    if (state != CalibrationPhase.waiting) state = CalibrationPhase.idle;
  }

  void _end(CalibrationPhase phase) {
    _timeout?.cancel();
    _timeout = null;
    if (phase != CalibrationPhase.done && phase != CalibrationPhase.failed) {
      logEvent('hhmis', 'hill_hold_calibration', {'ended': phase.name});
    }
    state = phase;
  }
}
