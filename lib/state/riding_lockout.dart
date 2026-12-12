import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/vehicle_data.dart';
import '../providers/mock_provider.dart';
import '../services/analytics_logger.dart';
import 'prompt_surface.dart';
import 'toast_state.dart';

const untrustedDataMessage = 'Vehicle data not reliable';

/// True while the scooter is moving or can't be shown to be stopped.
/// Anything that needs eyes off the road (settings, pairing, text entry,
/// lock, trunk, reverse) hides behind this. Commands go by the raw speed
/// (`VehicleData.provenStopped`), not by this.
///
/// Above 1 km/h ([engageSpeed] or more) engages it at once, as the stock
/// dashboard disables touch above 1 km/h; 1 km/h after [settle] of it
/// without a stop; a stop releases it after [settle] at zero. A scooter pushed or creeping reports 0, 1, 2 km/h in turn, and a
/// lockout that followed each reading flipped the whole dashboard every
/// second, closed the quick controls and dropped pulls mid-gesture
/// (2026-11-30, seven flips in 20 s). Data that stops being trustworthy
/// (stale, disconnected, speed and rpm disagreeing) engages it after
/// [grace], so an HHMIS hiccup does not throw the rider out of a screen.
final ridingLockoutProvider = NotifierProvider<RidingLockout, bool>(RidingLockout.new);

class RidingLockout extends Notifier<bool> {
  static const grace = Duration(seconds: 2);
  static const settleOnScooter = Duration(milliseconds: 1500);

  /// [settleOnScooter]; zero in tests (`test/flutter_test_config.dart`),
  /// where a lockout that follows each speed at once is what most screens'
  /// tests mean. `riding_lockout_settle_test.dart` holds the real one.
  static Duration settle = settleOnScooter;
  static const engageSpeed = 2;
  Timer? _grace;
  Timer? _engage;
  Timer? _release;

  @override
  bool build() {
    ref.onDispose(() {
      _grace?.cancel();
      _engage?.cancel();
      _release?.cancel();
    });
    ref.listen(
      vehicleProvider.select((v) => (v.speed >= engageSpeed, v.speed > 0, v.speedTrusted, v.hhmisConnected)),
      (_, _) => _update(),
    );
    return ref.read(vehicleProvider).speed > 0 || _unknown;
  }

  bool get _unknown => !ref.read(vehicleProvider).speedTrusted;

  void _update() {
    final speed = ref.read(vehicleProvider).speed;
    if (speed > 0) {
      _grace?.cancel();
      _grace = null;
      _release?.cancel();
      _release = null;
      if (state) return;
      if (speed >= engageSpeed || settle == Duration.zero) {
        _engage?.cancel();
        _engage = null;
        state = true;
        return;
      }
      _engage ??= Timer(settle, () {
        _engage = null;
        if (ref.read(vehicleProvider).speed > 0) state = true;
      });
      return;
    }
    _engage?.cancel();
    _engage = null;
    if (_unknown) {
      _release?.cancel();
      _release = null;
      if (state) return;
      _grace ??= Timer(grace, () {
        _grace = null;
        state = true;
      });
      return;
    }
    _grace?.cancel();
    _grace = null;
    if (!state) return;
    if (settle == Duration.zero) {
      state = false;
      return;
    }
    _release ??= Timer(settle, () {
      _release = null;
      if (ref.read(vehicleProvider).speed == 0 && !_unknown) state = false;
    });
  }
}

final lockHeldProvider = NotifierProvider<LockHeld, bool>(LockHeld.new);

/// `AidlVehicleNotifier.lockHeld`, for what cannot read that notifier
/// (the notifier itself, through [refuseUnlessStopped]).
class LockHeld extends Notifier<bool> {
  @override
  bool build() => false;

  void set(bool held) {
    if (state != held) state = held;
  }
}

/// For an action that is only safe at a standstill: true (with a toast) when
/// [v] does not prove one. Nothing is done with no surface showing
/// ([promptSurfaceVisibleProvider]): a callback that lands behind another
/// app is not the rider's tap.
///
/// While a LOCK is held back ([lockHeldProvider]) the scooter may really be
/// locked though it reads unlocked and stopped: refused too.
/// A lock goes only in Park (or while charging, which is parked): stopped is
/// not enough. On 2026-12-06 the shade's LOCK, confirmed in READY at 0 km/h,
/// sent the app's lock frame and then CTA_LOCK with the motor live.
bool lockStateAllowed(VehicleData v) => v.vehicleState == VehicleState.parked || v.vehicleState == VehicleState.charging;

bool refuseUnlessParked(
  Ref ref,
  VehicleData v,
  String flow, {
  String message = 'Switch to Park to lock the scooter',
}) {
  if (lockStateAllowed(v)) return false;
  logEvent('safety', 'not_parked_refused', {'flow': flow, 'state': v.vehicleState.name});
  if (ref.read(promptSurfaceVisibleProvider) || islandTapInHand) {
    ref.read(toastProvider.notifier).show(message, type: ToastType.warning);
  }
  return true;
}

/// What the riding settings (regen, brake by wire, the DIY mode, every
/// scooter setting under Riding and Safety) are changed in: Park (or on
/// charge), proven stopped. At a stop with the motor on, a regen change
/// cut the throttle and let it back with a lurch (rider report,
/// 2026-12-12): never with the motor live.
const parkForRidingSettings = 'Switch to Park to change riding settings';

bool refuseUnlessParkedForSettings(Ref ref, VehicleData v, String flow) =>
    refuseUnlessStopped(ref, v, flow, 'Stop to change riding settings') ||
    refuseUnlessParked(ref, v, flow, message: parkForRidingSettings);

bool refuseUnlessStopped(Ref ref, VehicleData v, String flow, String movingMessage) {
  final seen = ref.read(promptSurfaceVisibleProvider) || islandTapInHand;
  if (ref.read(lockHeldProvider)) {
    logEvent('safety', 'held_lock_refused', {'flow': flow});
    if (seen) ref.read(toastProvider.notifier).show(untrustedDataMessage, type: ToastType.warning);
    return true;
  }
  if (seen && v.provenStopped) return false;
  final reason = v.speed > 0
      ? null
      : seen
          ? v.speedUntrustedReason
          : noPromptSurfaceReason;
  if (reason != null) logEvent('safety', 'untrusted_refused', {'flow': flow, 'reason': reason});
  if (seen) {
    ref.read(toastProvider.notifier).show(reason == null ? movingMessage : untrustedDataMessage, type: ToastType.warning);
  }
  return true;
}

/// A pending or counting-down action was dropped because the data behind it
/// stopped being trustworthy, or because no surface is left to show it on
/// (reason `background`; no toast, there is nowhere to read it). [ownScreen]
/// is for the prompts the island cannot host.
void untrustedCancel(Ref ref, VehicleData v, String flow, {bool ownScreen = false}) {
  final seen = ref.read(ownScreen ? ownScreenVisibleProvider : promptSurfaceVisibleProvider);
  logEvent('safety', 'untrusted_cancel', {
    'flow': flow,
    'reason': seen ? v.speedUntrustedReason ?? 'unknown' : noPromptSurfaceReason,
  });
  if (seen) ref.read(toastProvider.notifier).show(untrustedDataMessage, type: ToastType.warning);
}

/// Runs [fn] each time the lockout engages: what closes an eyes-off-road
/// screen. A notifier that sets its own state notifies at once, so unlike a
/// derived provider this cannot land after a later open().
void onRidingLockout(Ref ref, void Function() fn) {
  ref.listen(ridingLockoutProvider, (_, on) {
    if (on) fn();
  });
}

/// Runs [fn] each time the scooter locks: what closes a screen, dialog or
/// prompt, and drops what it was waiting to do. The lock screen is the top of
/// everything the rider can open; a passcode prompt once stayed up through an
/// idle lock and took the lock screen's key presses (2026-11-28).
void onLock(Ref ref, void Function() fn) {
  ref.listen(vehicleProvider.select((v) => v.locked), (_, locked) {
    if (locked) fn();
  });
}

/// True where nothing of OpenDash's own may open: riding (or unknown), or
/// with the lock screen up.
bool ridingOrLocked(Ref ref) => ref.read(ridingLockoutProvider) || ref.read(vehicleProvider).locked;
