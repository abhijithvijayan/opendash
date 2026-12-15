import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/vehicle_data.dart';
import '../providers/mock_provider.dart';
import 'rider_state.dart';
import 'riding_lockout.dart';

enum ScreenState { booting, locked, parked, ready, riding, charging, sleep }

class SessionState {
  const SessionState({required this.booted, required this.asleep});
  final bool booted;
  final bool asleep;

  SessionState copyWith({bool? booted, bool? asleep}) =>
      SessionState(booted: booted ?? this.booted, asleep: asleep ?? this.asleep);
}

final sessionProvider =
    NotifierProvider<SessionNotifier, SessionState>(SessionNotifier.new);

/// App-level state that is not vehicle data: whether the first HHMIS
/// handshake has completed, and whether the screen is asleep.
class SessionNotifier extends Notifier<SessionState> {
  /// Waiting out `VehicleNotifier.firstLockSettle` before the lock screen.
  Timer? _settle;

  @override
  SessionState build() {
    ref.onDispose(() => _settle?.cancel());
    void booted() {
      _settle?.cancel();
      _settle = null;
      if (!state.booted) state = state.copyWith(booted: true);
    }

    ref.listen(vehicleProvider.select((v) => v.hhmisConnected), (_, connected) {
      if (connected && !state.booted) {
        final settle = ref.read(vehicleProvider.notifier).firstLockSettle;
        if (!ref.read(vehicleProvider).locked || settle == Duration.zero) {
          booted();
        } else {
          _settle ??= Timer(settle, booted);
        }
      }
    });
    ref.listen(vehicleProvider.select((v) => v.locked), (_, locked) {
      if (!locked && _settle != null) booted();
    });
    return SessionState(
      booted: ref.read(vehicleProvider).hhmisConnected,
      asleep: false,
    );
  }

  void sleep() => state = state.copyWith(asleep: true);

  void wake() => state = state.copyWith(asleep: false);

  void reboot() {
    state = const SessionState(booted: false, asleep: false);
    ref.read(vehicleProvider.notifier).simulateBoot();
  }

  /// Dev: a boot where HHMIS never answers.
  void simulateAidlTimeout() {
    state = const SessionState(booted: false, asleep: false);
    ref.read(vehicleProvider.notifier).dropConnection();
  }
}

final screenStateProvider = Provider<ScreenState>((ref) {
  final session = ref.watch(sessionProvider);
  // Watched first, so it hears every unlock.
  final riderHold = ref.watch(riderProvider);
  if (!session.booted) return ScreenState.booting;
  if (session.asleep) return ScreenState.sleep;
  final (charging, locked, vehicleState, parkAssist) = ref.watch(
    vehicleProvider.select((v) => (v.isCharging, v.locked, v.vehicleState, v.parkAssist)),
  );
  // Locked wins over charging: a scooter plugged in and locked still
  // needs the passcode keypad to be reachable. Observed on the scooter
  // when a lock-while-charging left the rider stuck on the charging screen
  // with no visible unlock path.
  // Held a moment after an unlock while the rider is told apart, so the
  // dash never shows in another rider's settings.
  if (locked || riderHold) return ScreenState.locked;
  if (charging) return ScreenState.charging;
  // Riding as the lockout says, so a creeping scooter's 0-1-0 km/h does not
  // flip the dashboard between ready and riding every second.
  // Smart park creeps in nudges of 1-3 km/h a second or two apart, longer
  // than the lockout's settle: it flipped the dash 54 times in two minutes
  // on a Gen 3. The lockout still gates touch.
  if (parkAssist) return ScreenState.ready;
  return switch (vehicleState) {
    VehicleState.riding => ref.watch(ridingLockoutProvider) ? ScreenState.riding : ScreenState.ready,
    VehicleState.ready => ScreenState.ready,
    _ => ScreenState.parked,
  };
});
