import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/mock_provider.dart';
import '../providers/stock_profile.dart';
import '../services/analytics_logger.dart';
import '../services/drive_lte.dart';
import '../services/prefs_service.dart';
import '../services/recovery_service.dart';
import 'firmware_block_state.dart';
import 'riding_lockout.dart';

enum DriveLteStatus {
  /// Not read yet.
  unknown,

  /// Mobile data stays on while riding: Ola's switch-off is not latched.
  clear,

  /// Latched, and held until the scooter stops.
  waiting,

  /// Latched, and the rider has told OpenDash to leave it.
  left,

  /// Latched, but the service's file would change more than the flag if it
  /// were read again (`DriveLte.unsafe`): left alone.
  unsafe,

  /// The broadcast was sent and the service still says latched.
  failed,

  /// The diagnostics service runs no commands, did not answer, or the
  /// service's settings cannot be read on this scooter.
  unavailable,
}

@immutable
class DriveLteView {
  const DriveLteView({required this.on, required this.status, this.held = false});

  /// The rider's "Keep mobile data while riding", on by default.
  final bool on;
  final DriveLteStatus status;

  /// The service holds "FEATURE_OFF": a dip no longer latches it.
  final bool held;
}

final driveLteProvider = NotifierProvider<DriveLteNotifier, DriveLteView>(DriveLteNotifier.new);

/// Keeps mobile data on while riding: clears Ola's drive-mode switch-off
/// (`DriveLte`) whenever one low-voltage dip has latched it, at start,
/// every [checkEvery] and when the scooter stops (a dip comes while riding,
/// and the switch-off only acts at the next DRIVE). Writes no file; nothing
/// is sent while the scooter may be moving.
class DriveLteNotifier extends Notifier<DriveLteView> {
  static const checkEvery = Duration(hours: 1);

  /// A stop is checked only if the last check is this old: a ride of short
  /// hops does not read the head unit at every light.
  static const stopEvery = Duration(minutes: 2);

  /// The service saves the value it read on the broadcast; read back after.
  static const settle = Duration(seconds: 2);

  @visibleForTesting
  static Future<List<String?>?> Function(List<String> commands, {required String name, bool stopOnFail}) runner = recoveryRunner;

  static Future<List<String?>?> recoveryRunner(List<String> commands, {required String name, bool stopOnFail = true}) =>
      recoveryService.runFirmwareBlock(commands, name: name, stopOnFail: stopOnFail);

  /// Set on the head unit (`main.dart`).
  static bool watching = false;

  Timer? _timer;
  bool _busy = false;
  Timer? _recent;

  /// The service was told once to take "FEATURE_OFF" from the file while it
  /// was not latched: not told again this run if it did not save it.
  bool _settled = false;

  @override
  DriveLteView build() {
    final initial = DriveLteView(on: !PrefsService.getBool(PrefsKeys.driveLteLeave, false), status: DriveLteStatus.unknown);
    if (!watching) return initial;
    _timer = Timer.periodic(checkEvery, (_) => unawaited(check(from: 'hourly')));
    ref.onDispose(() {
      _timer?.cancel();
      _recent?.cancel();
    });
    final software = ref.read(vehicleProvider.notifier).software;
    void known() {
      if (software.value != null) unawaited(check(from: 'start'));
    }

    software.addListener(known);
    ref.onDispose(() => software.removeListener(known));
    ref.listen(ridingLockoutProvider, (_, locked) {
      if (locked) return;
      if (state.status == DriveLteStatus.waiting || state.status == DriveLteStatus.failed || !(_recent?.isActive ?? false)) {
        unawaited(check(from: 'stop'));
      }
    });
    if (software.value != null) Future.microtask(() => check(from: 'start'));
    return initial;
  }

  Future<void> setOn(bool on, {required String from}) async {
    if (on) {
      await PrefsService.remove(PrefsKeys.driveLteLeave);
    } else {
      await PrefsService.setBool(PrefsKeys.driveLteLeave, true);
    }
    if (!ref.mounted) return;
    state = DriveLteView(on: on, status: state.status, held: state.held);
    logEvent('connectivity', 'drive_lte_switch', {'on': on, 'from': from});
    _settled = false;
    // The file is the firmware block's: it sets or puts back the flag, and
    // checks this again once it has. Where it writes nothing, this does.
    if (FirmwareBlockNotifier.watching) unawaited(ref.read(firmwareBlockProvider.notifier).check(from: 'lte_switch'));
    await check(from: 'switch');
  }

  Future<void> check({required String from}) async {
    final software = ref.read(vehicleProvider.notifier).software.value;
    if (software == null || _busy) return;
    _busy = true;
    _recent?.cancel();
    _recent = Timer(stopEvery, () {});
    try {
      await _check(StockProfile.of(software).somServiceConfigPaths, from);
    } finally {
      _busy = false;
    }
  }

  void _set(DriveLteStatus s, {bool held = false}) {
    if (ref.mounted) state = DriveLteView(on: state.on, status: s, held: held);
    // For the weekly count: that it was found on this week, and whether it
    // went back off. 'fixed' stands over an earlier 'stuck', never under.
    final week = switch (s) {
      DriveLteStatus.unsafe || DriveLteStatus.failed || DriveLteStatus.left => 'stuck',
      _ => null,
    };
    if (week != null && PrefsService.getString(PrefsKeys.driveLteWeek, '') != 'fixed') {
      unawaited(PrefsService.setString(PrefsKeys.driveLteWeek, week));
    }
  }

  Future<void> _check(List<String> paths, String from) async {
    final read = await runner(DriveLte.readCommands(paths), name: 'drive_lte_read', stopOnFail: false);
    if (!ref.mounted) return;
    void log(String result, [Map<String, Object?> more = const {}]) =>
        logEvent('connectivity', 'drive_lte', {'result': result, 'from': from, 'on': state.on, ...more});
    if (read == null || read.first == null) {
      if (from == 'start') log('unavailable', {'prefs_read': read != null});
      return _set(DriveLteStatus.unavailable);
    }
    final flag = DriveLte.flagOf(read.first);
    final config = DriveLte.connectivity(read.length > 1 ? read[1] : null, read.length > 2 ? read[2] : null);
    // The firmware block's edit has set the file to "FEATURE_OFF"
    // (`firmware_block_state.dart`): the service is told once to take it,
    // latched or not, and a dip then never latches it again.
    // And the other way once the rider turns this off and the block has put
    // Ola's "FALSE" back in the file: the service takes that, and is as
    // stock again.
    final fileFlag = config?['Drive_Mode_LTE_Disable'];
    final take = !_settled &&
        (state.on ? flag == DriveLteFlag.armed && fileFlag == 'FEATURE_OFF' : flag == DriveLteFlag.featureOff && fileFlag == 'FALSE') &&
        DriveLte.unsafe(config) == null &&
        !ref.read(ridingLockoutProvider);
    if (flag != DriveLteFlag.latched && !take) {
      if (from == 'start' || state.status != DriveLteStatus.clear) log('clear', {'flag': flag.name});
      return _set(DriveLteStatus.clear, held: flag == DriveLteFlag.featureOff);
    }
    if (!state.on && !take) {
      if (from == 'start' || state.status != DriveLteStatus.left) log('left');
      return _set(DriveLteStatus.left);
    }
    final why = DriveLte.unsafe(config);
    if (why != null) {
      if (state.status != DriveLteStatus.unsafe) log('unsafe', {'why': why});
      return _set(DriveLteStatus.unsafe);
    }
    if (ref.read(ridingLockoutProvider)) {
      if (state.status != DriveLteStatus.waiting) log('waiting');
      return _set(DriveLteStatus.waiting);
    }
    if (take) _settled = true;
    final sent = await runner(const [DriveLte.clearCommand], name: 'drive_lte_clear');
    if (!ref.mounted) return;
    await Future<void>.delayed(settle);
    if (!ref.mounted) return;
    final after = await runner([DriveLte.readCommands(paths).first], name: 'drive_lte_read', stopOnFail: false);
    if (!ref.mounted) return;
    final now = DriveLte.flagOf(after?.first);
    final ok = after?.first != null && now != DriveLteFlag.latched;
    log(ok ? (take ? 'settled' : 'cleared') : 'failed', {'sent': sent != null && !sent.contains(null), 'flag': now.name});
    if (ok && !take) unawaited(PrefsService.setString(PrefsKeys.driveLteWeek, 'fixed'));
    _set(ok ? DriveLteStatus.clear : DriveLteStatus.failed, held: now == DriveLteFlag.featureOff);
  }
}
