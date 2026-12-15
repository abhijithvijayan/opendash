/// Detects a cruise-control press that fails to engage, so the dash can tell
/// the rider why nothing happened. The press and engagement come from CAN
/// (`LiveInputs`); cruise itself is owned by the VCU, which OpenDash cannot
/// command. Timestamp-based, no timers: the caller runs [onUpdate] on each
/// vehicle update.
class CruiseWatch {
  static const armWindowMs = 1500;
  static const cooldownMs = 5000;

  bool _prevPressed = false;
  int? _pendingSinceMs;
  int _lastToastMs = -cooldownMs;

  /// Returns a toast message when a press has gone [armWindowMs] without
  /// engaging (and the cooldown has passed), otherwise null.
  ///
  /// [otherUse]: the press is not asking for cruise. On MoveOS 5 the same
  /// button held (with the brake) is smart park or reverse, and cruise
  /// cannot hold a standstill anyway; a Gen 3 log had the toast after every
  /// smart park on and off.
  String? onUpdate({
    required bool pressed,
    required bool engaged,
    int? availability,
    bool otherUse = false,
    required int nowMs,
  }) {
    if (otherUse) {
      _pendingSinceMs = null;
      _prevPressed = pressed;
      return null;
    }
    // While cruise is active a press means "turn it off" — never a failure.
    if (engaged) {
      _pendingSinceMs = null;
      _prevPressed = pressed;
      return null;
    }
    if (pressed && !_prevPressed) _pendingSinceMs = nowMs;
    _prevPressed = pressed;

    final since = _pendingSinceMs;
    if (since != null && nowMs - since >= armWindowMs) {
      _pendingSinceMs = null;
      if (nowMs - _lastToastMs >= cooldownMs) {
        _lastToastMs = nowMs;
        return _message(availability);
      }
    }
    return null;
  }

  /// The stock service's own refusal (`INT_VEHICLE_CRUISE_MODE_STATUS` 2 or
  /// 3): its reason, within the same cooldown, and the press it answers is
  /// settled.
  String? onRefused(int availability, {required int nowMs}) {
    _pendingSinceMs = null;
    if (nowMs - _lastToastMs < cooldownMs) return null;
    _lastToastMs = nowMs;
    return _message(availability);
  }

  String _message(int? availability) => switch (availability) {
        2 => 'Cruise not available in this mode',
        3 => 'Cruise: speed out of range',
        _ => "Cruise can't turn on",
      };
}
