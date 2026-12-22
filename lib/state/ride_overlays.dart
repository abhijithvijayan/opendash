import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/app_catalog.dart';
import '../models/vehicle_data.dart';
import '../providers/mock_provider.dart';
import '../services/analytics_logger.dart';
import '../services/diagnostics_methods.dart';
import '../services/prefs_service.dart';
import '../services/protected_packages.dart';
import '../services/recovery_service.dart';
import 'apps_state.dart';
import 'outside_apps.dart';
import 'riding_lockout.dart';
import 'scooter_capabilities.dart';

final rideOverlaysProvider = NotifierProvider<RideOverlays, Set<String>>(RideOverlays.new);

/// An app that is not for riding is returned from on moving off, but a
/// window it floats over other apps (a video app's popup player) is no
/// activity: Android says OpenDash is in front, nothing is returned from,
/// and the video played over the speedometer, taking touches, for a whole
/// ride (owner's Gen 1, 2026-12-22).
///
/// So while the riding lockout holds, Android's draw-over-apps switch of
/// every such app is set to `ignore`, which hides its windows without
/// stopping the app (its sound plays on), and to `allow` again in Park.
/// The state is the packages hidden now, kept in prefs so a restart
/// mid-ride still gives them back. Who is allowed is read at start and
/// when the rider comes back from an app (the switch is granted on one of
/// Android's pages, never with the dashboard in front), so moving off
/// sends at once and a scooter with no such app sends nothing.
class RideOverlays extends Notifier<Set<String>> {
  @visibleForTesting
  static Future<List<String>?> Function() reader = recoveryReader;
  @visibleForTesting
  static Future<bool> Function(String pkg, {required bool shown}) setter = recoverySetter;

  static Future<List<String>?> recoveryReader() => recoveryService.readOverlayAllowed();
  static Future<bool> recoverySetter(String pkg, {required bool shown}) => recoveryService.setOverlayShown(pkg, shown: shown);

  /// Set on the head unit (`main.dart`).
  static bool watching = false;

  Set<String> _allowed = {};
  bool _busy = false;
  bool _again = false;

  @override
  Set<String> build() {
    final hidden = PrefsService.getString(PrefsKeys.rideOverlaysHidden, '').split(',').where(isPackageName).toSet();
    if (!watching) return hidden;
    ref.listen(ridingLockoutProvider, (_, _) => unawaited(_sync()));
    ref.listen(vehicleProvider.select((v) => v.vehicleState), (_, _) => unawaited(_sync()));
    ref.listen(outsideAppsProvider, (_, _) => unawaited(_sync()));
    ref.listen(outsideAppProvider, (was, now) {
      if (was != null && now == null) unawaited(read(from: 'return'));
    });
    Future.microtask(() => read(from: 'start'));
    return hidden;
  }

  Future<void> read({required String from}) async {
    if (!ref.mounted) return;
    if (ref.read(scooterCapabilitiesProvider).diagnostics(DiagMethod.execute)) {
      final allowed = await reader();
      if (!ref.mounted) return;
      if (allowed != null) {
        _allowed = allowed.toSet();
        logEvent('apps', 'overlays_read', {'allowed': allowed.length, 'not_for_riding': _notForRiding().length, 'from': from});
      }
    }
    await _sync();
  }

  /// The rider's own apps among [_allowed] that Apps would return from on
  /// moving off. Never OpenDash's parts (the island is such a window), the
  /// scooter's software or Android's.
  Set<String> _notForRiding() {
    final mine = {
      for (final a in ref.read(outsideAppsProvider.notifier).installed)
        if (!a.system) a.package,
    };
    final ride = {for (final a in appCatalog) if (a.usableWhileRiding) a.package};
    return {
      for (final p in _allowed)
        if (mine.contains(p) && !ride.contains(p) && !alwaysProtected(p) && !isStockPackage(p)) p,
    };
  }

  bool get _parked {
    final vs = ref.read(vehicleProvider).vehicleState;
    return !ref.read(ridingLockoutProvider) && (vs == VehicleState.parked || vs == VehicleState.charging);
  }

  Future<void> _sync() async {
    if (_busy) {
      _again = true;
      return;
    }
    _busy = true;
    try {
      do {
        _again = false;
        if (!ref.read(scooterCapabilitiesProvider).diagnostics(DiagMethod.execute)) return;
        if (ref.read(ridingLockoutProvider)) {
          await _set(_notForRiding().difference(state), shown: false);
        } else if (_parked) {
          await _set({...state}, shown: true);
        }
      } while (_again && ref.mounted);
    } finally {
      _busy = false;
    }
  }

  Future<void> _set(Set<String> packages, {required bool shown}) async {
    if (packages.isEmpty) return;
    var done = 0;
    for (final p in packages) {
      if (!await setter(p, shown: shown)) continue;
      if (!ref.mounted) return;
      done++;
      state = shown ? ({...state}..remove(p)) : {...state, p};
      if (shown) _allowed.add(p);
      // Each as it goes: OpenDash killed between two still knows both.
      unawaited(PrefsService.setString(PrefsKeys.rideOverlaysHidden, state.join(',')));
    }
    if (!ref.mounted) return;
    logEvent('apps', shown ? 'overlays_restored' : 'overlays_hidden', {'count': done, 'failed': packages.length - done});
  }
}
