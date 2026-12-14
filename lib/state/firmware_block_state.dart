import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/mock_provider.dart';
import '../providers/stock_profile.dart';
import '../services/analytics_logger.dart';
import '../services/firmware_block.dart';
import '../services/prefs_service.dart';
import '../services/recovery_service.dart';
import 'firmware_state.dart';
import 'riding_lockout.dart';

enum FirmwareBlockStatus {
  /// Not read yet (the scooter's software not known yet, or not asked).
  unknown,

  /// Both thresholds at 101 in the copy HOTA reads, and locked.
  blocked,

  /// Turned off by the rider, and the file as Ola left it.
  off,

  /// Wanted, but held: Ola's update is downloading or installing, or the
  /// scooter is moving. Done at the next check.
  waiting,

  /// The file is not one OpenDash understands: left alone.
  unreadable,

  /// This scooter's diagnostics service runs no commands.
  unavailable,

  /// Commands were sent and the read-back did not show the result.
  failed,
}

@immutable
class FirmwareBlockView {
  const FirmwareBlockView({required this.on, required this.status});
  final bool on;
  final FirmwareBlockStatus status;
}

final firmwareBlockProvider = NotifierProvider<FirmwareBlockNotifier, FirmwareBlockView>(FirmwareBlockNotifier.new);

/// OpenDash keeps Ola's firmware updates off the scooter by itself, on by
/// default (the owner, 2026-12-15: an update can take the scooter back from
/// OpenDash for good). It never installs or manages Ola's updates; the
/// notice of one waiting and the hand-over to the stock dashboard stay
/// (`firmware_state.dart`), and the rider turns the block off behind the
/// passcode first.
///
/// Read at start and every [checkEvery]: a copy Ola's cloud has rewritten
/// (possible only if the lock went) is blocked again, keeping its new
/// settings and the first original.
class FirmwareBlockNotifier extends Notifier<FirmwareBlockView> {
  static const checkEvery = Duration(hours: 1);

  /// Sends the commands; the answers, null for one that failed. Tests run a
  /// fake head unit.
  @visibleForTesting
  static Future<List<String?>?> Function(List<String> commands, {required String name, bool stopOnFail}) runner = recoveryRunner;

  static Future<List<String?>?> recoveryRunner(List<String> commands, {required String name, bool stopOnFail = true}) =>
      recoveryService.runFirmwareBlock(commands, name: name, stopOnFail: stopOnFail);

  /// Ola's update is downloading or installing: nothing is written then.
  @visibleForTesting
  static bool Function(Ref ref) updateInProgress = firmwareBusy;

  static bool firmwareBusy(Ref ref) {
    final f = ref.read(firmwareProvider);
    return f.installing || f.notice?.kind == 'download_status';
  }

  /// Set on the head unit (`main.dart`); a test of this notifier sets it.
  /// Elsewhere it never reaches for a diagnostics service by itself.
  static bool watching = false;

  Timer? _timer;
  bool _busy = false;

  @override
  FirmwareBlockView build() {
    final initial = FirmwareBlockView(on: !PrefsService.getBool(PrefsKeys.firmwareBlockOff, false), status: FirmwareBlockStatus.unknown);
    if (!watching) return initial;
    _timer = Timer.periodic(checkEvery, (_) => unawaited(check(from: 'hourly')));
    ref.onDispose(() => _timer?.cancel());
    // Once the software is known: its paths come from it.
    final software = ref.read(vehicleProvider.notifier).software;
    void known() {
      if (software.value != null) unawaited(check(from: 'start'));
    }

    software.addListener(known);
    ref.onDispose(() => software.removeListener(known));
    if (software.value != null) Future.microtask(() => check(from: 'start'));
    return initial;
  }

  /// The rider's switch, after the passcode (the screen asks it).
  Future<void> setOn(bool on, {required String from}) async {
    if (on) {
      await PrefsService.remove(PrefsKeys.firmwareBlockOff);
    } else {
      await PrefsService.setBool(PrefsKeys.firmwareBlockOff, true);
    }
    if (!ref.mounted) return;
    state = FirmwareBlockView(on: on, status: state.status);
    logEvent('firmware', 'block_switch', {'on': on, 'from': from});
    await check(from: 'switch');
  }

  Future<void> check({required String from}) async {
    final software = ref.read(vehicleProvider.notifier).software.value;
    if (software == null || _busy) return;
    _busy = true;
    try {
      await _check(StockProfile.of(software).somServiceConfigPaths, from);
    } finally {
      _busy = false;
    }
  }

  void _set(FirmwareBlockStatus s) {
    if (ref.mounted) state = FirmwareBlockView(on: state.on, status: s);
  }

  Future<void> _check(List<String> paths, String from) async {
    final read = await runner(FirmwareBlock.readCommands(paths), name: 'firmware_block_read', stopOnFail: false);
    if (!ref.mounted) return;
    if (read == null) return _set(FirmwareBlockStatus.unavailable);
    final data = read[0], vendor = read[1];
    final locked = (read[2] ?? '').split(' ').first.contains('i');
    final saved = read[3] != null, absent = read[4] != null;
    final on = state.on;
    final current = data == null ? null : ServicesConfig.parse(data);
    void log(String result, [Map<String, Object?> more = const {}]) => logEvent('firmware', 'block', {
          'result': result,
          'on': on,
          'from': from,
          'data_copy': data != null,
          'locked': locked,
          ...more,
        });

    if (on) {
      if (current != null && current.blocked && locked) {
        _set(FirmwareBlockStatus.blocked);
        return;
      }
      final source = data ?? vendor;
      final blocked = source == null ? null : ServicesConfig.blockedText(source);
      if (blocked == null) {
        log('unreadable');
        return _set(FirmwareBlockStatus.unreadable);
      }
      if (updateInProgress(ref) || ref.read(ridingLockoutProvider)) {
        log('waiting');
        return _set(FirmwareBlockStatus.waiting);
      }
      // Kept before: this is a re-block (the lock went and the copy changed).
      final again = saved || absent;
      await runner(
        FirmwareBlock.blockCommands(paths, dataExists: data != null, saved: again, blocked: blocked),
        name: 'firmware_block',
      );
      if (!ref.mounted) return;
      final ok = await _verify(paths, blocked: true);
      log(ok ? (again ? 'reapplied' : 'applied') : 'failed', {'was_download': current?.download, 'was_install': current?.install});
      return _set(ok ? FirmwareBlockStatus.blocked : FirmwareBlockStatus.failed);
    }

    if (!saved && !absent && !locked) return _set(FirmwareBlockStatus.off);
    if (updateInProgress(ref) || ref.read(ridingLockoutProvider)) {
      log('waiting');
      return _set(FirmwareBlockStatus.waiting);
    }
    await runner(FirmwareBlock.releaseCommands(paths, saved: saved, absent: absent), name: 'firmware_block_release');
    if (!ref.mounted) return;
    final ok = await _verify(paths, blocked: false);
    log(ok ? 'released' : 'failed');
    _set(ok ? FirmwareBlockStatus.off : FirmwareBlockStatus.failed);
  }

  /// Read back: blocked and locked, or nothing of OpenDash's left.
  Future<bool> _verify(List<String> paths, {required bool blocked}) async {
    final read = await runner(FirmwareBlock.readCommands(paths), name: 'firmware_block_read', stopOnFail: false);
    if (read == null) return false;
    final locked = (read[2] ?? '').split(' ').first.contains('i');
    if (blocked) return read[0] != null && (ServicesConfig.parse(read[0]!)?.blocked ?? false) && locked;
    return !locked && read[3] == null && read[4] == null;
  }
}
