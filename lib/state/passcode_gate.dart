import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/mock_provider.dart';
import 'passcode_state.dart';
import 'prompt_surface.dart';
import 'riding_lockout.dart';
import '../services/analytics_logger.dart';

class PasscodeGateState {
  const PasscodeGateState({
    this.open = false,
    this.purpose = '',
    this.enteredDigits = const [],
    this.failures = 0,
    this.failed = false,
    this.lockoutEndTime,
  });

  final bool open;

  /// What the rider is confirming, shown as the overlay title.
  final String purpose;
  final List<int> enteredDigits;

  /// Counts failed attempts so the UI can replay the shake on every one.
  final int failures;
  final bool failed;
  final DateTime? lockoutEndTime;

  bool get lockedOut => lockoutEndTime != null;

  Duration lockoutRemaining(DateTime now) {
    final end = lockoutEndTime;
    if (end == null) return Duration.zero;
    final left = end.difference(now);
    if (left.isNegative) return Duration.zero;
    return left > PasscodeGate.lockoutDuration ? PasscodeGate.lockoutDuration : left;
  }

  PasscodeGateState copyWith({
    bool? open,
    String? purpose,
    List<int>? enteredDigits,
    int? failures,
    bool? failed,
    DateTime? Function()? lockoutEndTime,
  }) =>
      PasscodeGateState(
        open: open ?? this.open,
        purpose: purpose ?? this.purpose,
        enteredDigits: enteredDigits ?? this.enteredDigits,
        failures: failures ?? this.failures,
        failed: failed ?? this.failed,
        lockoutEndTime: lockoutEndTime != null ? lockoutEndTime() : this.lockoutEndTime,
      );
}

final passcodeGateProvider = NotifierProvider<PasscodeGate, PasscodeGateState>(PasscodeGate.new);

/// Passcode confirmation for sensitive actions (OTA install, side stand
/// bypass, service mode). The caller hands over a callback that runs once
/// the right code is entered; cancel, riding, a speed that can no longer be
/// trusted and the scooter locking all drop it. It never opens over the lock
/// screen, whose own keypad it would cover.
class PasscodeGate extends Notifier<PasscodeGateState> {
  static const length = PasscodeNotifier.length;
  static const maxAttempts = VehicleNotifier.maxPasscodeAttempts;
  /// Local only: the gate's verify-only challenge never spends an HPMS
  /// attempt, so HPMS's 5-minute window does not apply here.
  static const lockoutDuration = Duration(seconds: 30);
  static const clearDelay = PasscodeNotifier.clearDelay;

  /// After the right code, the next gates pass without asking for this
  /// long, counted from that entry and not extended by use. A rider typing
  /// the code for every Settings page in a row, in public, gives it away
  /// more than once (2026-11-30). Locking or moving ends it.
  static const grace = Duration(minutes: 2);

  VoidCallback? _onSuccess;
  bool _allowUnknown = false;
  int _attempts = maxAttempts;
  Timer? _clearTimer;
  Timer? _lockoutTimer;
  Timer? _graceTimer;
  Timer? _unseenTimer;

  /// A gate asked for while OpenDash's screen is not in front (an app
  /// opened from the island over another app) that is still not seen by
  /// then is dropped: riders found a stale PIN screen for that app when
  /// they next came back to the dashboard (rider report, 2026-12-12). Long
  /// enough for the dashboard brought forward for it to arrive.
  static const unseenFor = Duration(seconds: 3);

  int get attemptsRemaining => _attempts;

  @override
  PasscodeGateState build() {
    ref.onDispose(() {
      _clearTimer?.cancel();
      _lockoutTimer?.cancel();
      _graceTimer?.cancel();
      _unseenTimer?.cancel();
    });
    ref.listen(vehicleProvider.select((v) => v.speed > 0), (_, riding) {
      if (!riding) return;
      _endGrace();
      _cancel('state_change');
    });
    onRidingLockout(ref, () {
      _endGrace();
      if (!_allowUnknown) _cancel('state_change');
    });
    onLock(ref, () {
      _endGrace();
      _cancel('locked');
    });
    // A success hands over before the action runs, so an action that opens
    // another app does not cancel its own gate.
    onOwnScreenLost(ref, () {
      if (!state.open) return;
      untrustedCancel(ref, ref.read(vehicleProvider), 'passcode_gate', ownScreen: true);
      _cancel(noPromptSurfaceReason);
    });
    return const PasscodeGateState();
  }

  /// [allowUnknown] keeps the gate up without trustworthy vehicle data: the
  /// restart that fixes a dead HHMIS link starts here.
  void request({required String purpose, required VoidCallback onSuccess, bool allowUnknown = false}) {
    final v = ref.read(vehicleProvider);
    if (v.speed > 0 || v.locked || (!allowUnknown && ref.read(ridingLockoutProvider))) return;
    if (_graceTimer != null && !state.open) {
      logEvent('modal', 'passcode_grace', {'name': 'lock_passcode_gate', 'reason': purpose});
      onSuccess();
      return;
    }
    _clearTimer?.cancel();
    _onSuccess = onSuccess;
    _allowUnknown = allowUnknown;
    if (!state.open) logModalShow('lock_passcode_gate', reason: purpose);
    state = PasscodeGateState(open: true, purpose: purpose, lockoutEndTime: state.lockoutEndTime);
    _unseenTimer?.cancel();
    if (!ref.read(ownScreenVisibleProvider)) {
      _unseenTimer = Timer(unseenFor, () {
        if (!ref.mounted || !state.open || ref.read(ownScreenVisibleProvider)) return;
        _cancel(noPromptSurfaceReason);
      });
    }
  }

  void enterDigit(int digit) {
    if (!state.open || state.lockedOut) {
      logEvent('ui', 'keypad_ignored', {'screen': 'gate', 'reason': state.lockedOut ? 'locked_out' : 'closed'});
      return;
    }
    if (state.failed) {
      _clearTimer?.cancel();
      state = state.copyWith(enteredDigits: const [], failed: false);
    }
    if (state.enteredDigits.length >= length) {
      logEvent('ui', 'keypad_ignored', {'screen': 'gate', 'reason': 'waiting_for_answer'});
      return;
    }
    final digits = [...state.enteredDigits, digit];
    uiTap('passcode-digit', {'screen': 'gate', 'count': digits.length});
    state = state.copyWith(enteredDigits: digits);
    if (digits.length == length) _verify();
  }

  void deleteDigit() {
    if (state.enteredDigits.isEmpty || state.failed) return;
    state = state.copyWith(enteredDigits: state.enteredDigits.sublist(0, state.enteredDigits.length - 1));
  }

  void clearEntry() {
    if (state.enteredDigits.isEmpty || state.failed) return;
    uiTap('passcode-clear', {'screen': 'gate', 'count': state.enteredDigits.length});
    state = state.copyWith(enteredDigits: const []);
  }

  void cancel() => _cancel('user');

  void _cancel(String reason) {
    _clearTimer?.cancel();
    _onSuccess = null;
    if (!state.open) return;
    logModalDismiss('lock_passcode_gate', reason: reason);
    state = state.copyWith(open: false, purpose: '', enteredDigits: const [], failed: false);
  }

  void _verify() {
    final pin = state.enteredDigits.join();
    final result = ref.read(vehicleProvider.notifier).checkPasscode(pin);
    if (result is Future<bool?>) {
      result.then(_applyResult);
    } else {
      _applyResult(result);
    }
  }

  void _applyResult(bool? ok) {
    if (!state.open || state.enteredDigits.length < length) return;
    // Null is 'no answer'. Don't spend an attempt,
    // just wipe the digits so the rider can try again.
    if (ok == null) {
      state = state.copyWith(enteredDigits: const [], failed: false);
      return;
    }
    if (ok) {
      _attempts = maxAttempts;
      final done = _onSuccess;
      _onSuccess = null;
      logModalDismiss('lock_passcode_gate', reason: 'success');
      state = const PasscodeGateState();
      _graceTimer?.cancel();
      _graceTimer = Timer(grace, () => _graceTimer = null);
      done?.call();
      return;
    }
    _attempts -= 1;
    logEvent('modal', 'passcode_failed', {'name': 'lock_passcode_gate', 'attempts_left': _attempts});
    state = state.copyWith(failed: true, failures: state.failures + 1);
    if (_attempts <= 0) {
      _startLockout();
      return;
    }
    _clearTimer?.cancel();
    _clearTimer = Timer(clearDelay, () {
      if (state.failed) state = state.copyWith(enteredDigits: const [], failed: false);
    });
  }

  void _endGrace() {
    _graceTimer?.cancel();
    _graceTimer = null;
  }

  void _startLockout() {
    _lockoutTimer?.cancel();
    state = state.copyWith(
      enteredDigits: const [],
      failed: false,
      lockoutEndTime: () => DateTime.now().add(lockoutDuration),
    );
    _lockoutTimer = Timer(lockoutDuration, () {
      _lockoutTimer = null;
      _attempts = maxAttempts;
      state = state.copyWith(lockoutEndTime: () => null);
    });
  }
}
