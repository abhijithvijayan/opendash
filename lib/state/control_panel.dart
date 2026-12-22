import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/mock_provider.dart';
import '../services/analytics_logger.dart';
import 'prompt_surface.dart';
import 'riding_lockout.dart';
import 'screen_state.dart';
import 'toast_state.dart';

final controlPanelOpenProvider =
    NotifierProvider<ControlPanelOpen, bool>(ControlPanelOpen.new);

/// Open/closed state of the slide-in quick actions panel. Closes itself on
/// every screen change so it never carries over to a screen it doesn't
/// belong on. It stays up without trustworthy vehicle data: the lockout
/// strips it down to the lights and Restart scooter, which is the way out.
class ControlPanelOpen extends Notifier<bool> {
  @override
  bool build() {
    // Between ready and riding the lockout below decides; anything else
    // (locked, charging, parked) closes it.
    ref.listen(screenStateProvider, (prev, next) {
      const moving = {ScreenState.ready, ScreenState.riding};
      if (prev != null && moving.contains(prev) && moving.contains(next)) return;
      state = false;
    });
    // Open at a stop and then ridden off: closed at the first movement, not
    // when the scooter's riding state follows. A pull on the move still
    // opens the strip, as the lockout is already on then.
    onRidingLockout(ref, () => state = false);
    return false;
  }

  void toggle() => state = !state;
  void open() => state = true;
  void close() => state = false;
}

final lockConfirmProvider =
    NotifierProvider<LockConfirm, bool>(LockConfirm.new);

/// Two-tap lock. The first tap arms for [window]; a second tap inside the
/// window locks the scooter, otherwise it disarms.
class LockConfirm extends Notifier<bool> {
  static const window = Duration(seconds: 2);
  Timer? _timer, _settle;

  @override
  bool build() {
    ref.onDispose(() {
      _timer?.cancel();
      _settle?.cancel();
    });
    ref.listen(screenStateProvider, (_, _) => cancel());
    onOwnScreenLost(ref, cancel);
    return false;
  }

  void tap() {
    if (state) {
      // A bounce or a double tap is not a second decision.
      if (_settle?.isActive ?? false) {
        uiTap('ctl-lock', {'result': 'too_soon'});
        return;
      }
      cancel();
      ref.read(lockingProvider.notifier).start();
      return;
    }
    state = true;
    _settle?.cancel();
    _settle = Timer(confirmSettle, () {});
    _timer?.cancel();
    _timer = Timer(window, cancel);
  }

  void cancel() {
    _timer?.cancel();
    _timer = null;
    if (state) state = false;
  }
}

/// How long after arming a lock key a second tap still counts as the
/// first: the touch panel bounces, and a quick double tap is one decision.
/// The field log had a confirm 190 ms after arming.
const confirmSettle = Duration(milliseconds: 400);

final shortcutLockProvider = NotifierProvider<ShortcutLock, bool>(ShortcutLock.new);

/// The dashboard's shortcut key on Lock: the first tap arms it for [window],
/// a second inside it locks through the shade's own [LockingNotifier.start],
/// with its gates. Nothing arms that could not lock now: the riding lockout,
/// a lock already under way, locked, or a standstill not proven (the shade's
/// toast).
class ShortcutLock extends Notifier<bool> {
  static const window = Duration(seconds: 3);
  static const target = 'shortcut-lock';
  Timer? _timer, _settle;

  @override
  bool build() {
    ref.onDispose(() {
      _timer?.cancel();
      _settle?.cancel();
    });
    ref.listen(screenStateProvider, (_, _) => _disarm());
    onRidingLockout(ref, _disarm);
    // Armed only while the rider can see it armed.
    onOwnScreenLost(ref, _disarm);
    return false;
  }

  void tap() {
    if (ref.read(ridingLockoutProvider) || ref.read(lockingProvider) || ref.read(vehicleProvider).locked) {
      _disarm();
      uiTap(target, {'result': 'refused'});
      return;
    }
    if (!state) {
      if (refuseUnlessStopped(ref, ref.read(vehicleProvider), 'shortcut_lock', 'Stop to lock the scooter')) {
        uiTap(target, {'result': 'refused'});
        return;
      }
      if (refuseUnlessParked(ref, ref.read(vehicleProvider), 'shortcut_lock')) {
        uiTap(target, {'result': 'refused'});
        return;
      }
      state = true;
      _settle?.cancel();
      _settle = Timer(confirmSettle, () {});
      _timer?.cancel();
      _timer = Timer(window, () {
        _timer = null;
        uiTap(target, {'result': 'expired'});
        state = false;
      });
      uiTap(target, {'result': 'armed'});
      return;
    }
    if (_settle?.isActive ?? false) {
      uiTap(target, {'result': 'too_soon'});
      return;
    }
    _disarm();
    ref.read(lockingProvider.notifier).start();
    uiTap(target, {'result': ref.read(lockingProvider) ? 'confirmed' : 'refused'});
  }

  void _disarm() {
    _timer?.cancel();
    _timer = null;
    if (state) state = false;
  }
}

final lockingProvider = NotifierProvider<LockingNotifier, bool>(LockingNotifier.new);

/// True while locking. The mock simulates [duration]; live scooters wait for
/// the lock state, ESCL failure or a bounded timeout.
class LockingNotifier extends Notifier<bool> {
  static const duration = Duration(milliseconds: 1500);
  static const liveTimeout = Duration(seconds: 20);
  Timer? _timer;
  bool _liveAttemptSeen = false;

  @override
  bool build() {
    ref.onDispose(() => _timer?.cancel());
    ref.listen(vehicleProvider.select((v) => (v.locked, v.pendingLock, v.lockFailedAtMicros)), (_, status) {
      if (!useAidlVehicle || !state) return;
      if (status.$2 != null) _liveAttemptSeen = true;
      if (status.$1 || status.$3 != null || (_liveAttemptSeen && status.$2 == null)) cancel();
    });
    ref.listen(vehicleProvider.select((v) => v.provenStopped), (_, stopped) {
      if (stopped || !state) return;
      cancel();
      final v = ref.read(vehicleProvider);
      final mayStillLock = _abandon(v.speed > 0 ? 'moving' : 'untrusted');
      if (v.speed > 0) {
        ref.read(toastProvider.notifier).show(mayStillLock ? mayStillLockMessage : 'Locking cancelled — scooter is moving', type: ToastType.warning);
      } else {
        untrustedCancel(ref, v, 'lock');
        _warnMayStillLock(mayStillLock);
      }
    });
    onOwnScreenLost(ref, () {
      if (!state) return;
      cancel();
      final mayStillLock = _abandon('own_screen');
      untrustedCancel(ref, ref.read(vehicleProvider), 'lock', ownScreen: true);
      _warnMayStillLock(mayStillLock);
    });
    return false;
  }

  static const mayStillLockMessage = 'Locking cancelled — the scooter may still lock';

  /// Spinner gone, so the lock goes too: otherwise its CTA_LOCK fallback
  /// could still follow a stop a moment later.
  bool _abandon(String reason) => ref.read(vehicleProvider.notifier).abandonLock(reason);

  void _warnMayStillLock(bool mayStillLock) {
    if (mayStillLock && ref.read(promptSurfaceVisibleProvider)) {
      ref.read(toastProvider.notifier).show(mayStillLockMessage, type: ToastType.warning);
    }
  }

  void start() {
    if (state) return;
    if (refuseUnlessStopped(ref, ref.read(vehicleProvider), 'lock', 'Stop to lock the scooter')) return;
    if (refuseUnlessParked(ref, ref.read(vehicleProvider), 'lock')) return;
    state = true;
    _timer?.cancel();
    _liveAttemptSeen = false;
    if (useAidlVehicle) {
      // The live command waits for the vehicle's state/ESCL echo. Do not
      // send it again after an animation timer; the scooter may take seconds.
      ref.read(vehicleProvider.notifier).lockScooter();
      _timer = Timer(liveTimeout, cancel);
      return;
    }
    _timer = Timer(duration, () {
      _timer = null;
      state = false;
      ref.read(vehicleProvider.notifier).lockScooter();
    });
  }

  void cancel() {
    _timer?.cancel();
    _timer = null;
    if (state) state = false;
  }
}

final leftSwitchFailureProvider =
    NotifierProvider<LeftSwitchFailure, bool>(LeftSwitchFailure.new);

/// Dev reminder that the physical left switch cluster is dead and the touch
/// panel is standing in for it. Display only.
class LeftSwitchFailure extends Notifier<bool> {
  @override
  bool build() => false;
  void set(bool on) => state = on;
}
