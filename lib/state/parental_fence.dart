import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/mock_provider.dart';
import '../providers/vehicle_provider.dart';
import '../services/analytics_logger.dart';
import '../services/bt_bridge.dart';
import 'scooter_capabilities.dart';
import 'toast_state.dart';

/// The parental time and geo fences, as stock `ParentalControlInfoManager`
/// checks them: HPMS keeps the fences and says whether the rider is inside
/// (`isInsideTimeFence` / `isInsideGeoFence`, true when no fence is on).
/// Leaving park outside one tells the rider and the owner's app
/// (`sendClientAlertToCCM`); coming to a stop outside one after moving
/// tells the rider again. While riding inside a fence that HPMS's pushed
/// `TimeFenceData` / `GeoFenceData` say is on, stock asks again every 5 s
/// and, once outside, tells the owner's app (no popup) and stops asking;
/// so does this. Of the pushes only whether each fence is on is kept.
final parentalFenceProvider = NotifierProvider<ParentalFenceNotifier, void>(ParentalFenceNotifier.new);

class ParentalFenceNotifier extends Notifier<void> {
  /// Where stock shows a red 3 s popup (`NotificationText`), in our words.
  static const timeBreached = 'Your riding time is over';
  static const geoBreached = "You can't ride in this area";
  static const bothBreached = 'Outside the allowed area and time';

  /// Stock's `CountDownTimer(…, 5000)` tick.
  static const recheckEvery = Duration(seconds: 5);

  bool _moved = false;
  final _on = <String, bool>{};
  final _timers = <String, Timer>{};
  StreamSubscription<dynamic>? _pushes;

  bool get _riding {
    final v = ref.read(vehicleProvider);
    return v.vehicleState.motorOn && !v.locked;
  }

  @override
  void build() {
    ref.onDispose(() {
      _pushes?.cancel();
      _stopAll();
    });
    _subscribe();
    ref.listen(vehicleProvider.select((v) => v.vehicleState.motorOn && !v.locked), (was, on) {
      if (on && was == false) {
        _check(alert: true);
      } else if (!on) {
        _moved = false;
        _stopAll();
      }
    });
    ref.listen(vehicleProvider.select((v) => v.speed > 0), (_, moving) {
      if (moving) {
        _moved = true;
      } else if (_moved && ref.read(vehicleProvider).vehicleState.motorOn) {
        _check(alert: false);
      }
    });
  }

  void _subscribe() {
    if (ref.read(scooterCapabilitiesProvider).software == null) return;
    final bridge = ref.read(btBridgeProvider);
    _pushes = bridge.events().listen((e) {
      final fence = e is Map ? e['fence'] : null;
      if (fence is Map) _pushed('${fence['kind']}', fence['on'] == true, fence['fresh'] == true);
    }, onError: (Object _) {});
    bridge.invoke('hpmsSubscribeFences').catchError((Object e) {
      logEvent('safety', 'fence_hpms_error', {'method': 'subscribe', 'error': e is PlatformException ? e.code : e.runtimeType.toString()});
      return null;
    });
  }

  void _pushed(String kind, bool on, bool fresh) {
    if (kind != 'time' && kind != 'geo') return;
    if (_on[kind] != on) logEvent('safety', 'fence_state', {'kind': kind, 'on': on});
    _on[kind] = on;
    if (!on) {
      _stop(kind);
    } else if (fresh && _riding) {
      _start(kind);
    }
  }

  void _start(String kind) {
    _timers.remove(kind)?.cancel();
    _timers[kind] = Timer.periodic(recheckEvery, (_) => _recheck(kind));
  }

  void _stop(String kind) => _timers.remove(kind)?.cancel();

  void _stopAll() {
    for (final t in _timers.values) {
      t.cancel();
    }
    _timers.clear();
  }

  Future<void> _recheck(String kind) async {
    if (!_riding || _on[kind] != true) return _stop(kind);
    final inside = await _hpms(kind == 'time' ? 'isInsideTimeFence' : 'isInsideGeoFence');
    if (inside != false || !_riding || !_timers.containsKey(kind)) return;
    _stop(kind);
    logEvent('safety', 'fence_breached', {'time': kind == 'time', 'geo': kind == 'geo', 'at': 'riding'});
    await _hpms('sendClientAlertToCCM', alert: kind == 'time' ? 'TIME_FENCE_ALERT' : 'GEO_FENCE_ALERT');
  }

  Future<void> _check({required bool alert}) async {
    if (ref.read(scooterCapabilitiesProvider).software == null) return;
    final time = await _hpms('isInsideTimeFence');
    final geo = await _hpms('isInsideGeoFence');
    final outTime = time == false, outGeo = geo == false;
    if (alert && _riding) {
      if (time == true && _on['time'] == true) _start('time');
      if (geo == true && _on['geo'] == true) _start('geo');
    }
    if (!outTime && !outGeo) return;
    logEvent('safety', 'fence_breached', {'time': outTime, 'geo': outGeo, 'at': alert ? 'start' : 'stop'});
    ref.read(toastProvider.notifier).show(
          outTime && outGeo ? bothBreached : outTime ? timeBreached : geoBreached,
          type: ToastType.error,
          duration: const Duration(seconds: 3),
        );
    if (!alert) return;
    if (outTime) await _hpms('sendClientAlertToCCM', alert: 'TIME_FENCE_ALERT');
    if (outGeo) await _hpms('sendClientAlertToCCM', alert: 'GEO_FENCE_ALERT');
  }

  Future<Object?> _hpms(String method, {String? alert}) async {
    try {
      final answer = await ref.read(btBridgeProvider).invoke('hpmsFence', {
        'method': method,
        'alert': alert,
        'state': HhmisCmd.vehicleStateMotorOn,
      });
      if (alert != null) logEvent('safety', 'fence_alert', {'alert': alert, 'ok': true});
      return answer;
    } catch (e) {
      logEvent('safety', 'fence_hpms_error', {
        'method': method,
        'alert': alert,
        'error': e is PlatformException ? e.code : e.runtimeType.toString(),
      });
      return null;
    }
  }
}
