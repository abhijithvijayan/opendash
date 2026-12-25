import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/mock_provider.dart';
import '../providers/stock_profile.dart';
import '../services/analytics_logger.dart';
import '../services/firmware_block.dart';
import '../services/prefs_service.dart';
import '../services/recovery_service.dart';
import '../services/services_config_file.dart';
import 'drive_lte_state.dart';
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
  /// scooter is moving or not connected yet. Done as soon as that ends.
  waiting,

  /// The file is not one OpenDash understands: left alone.
  unreadable,

  /// This scooter's diagnostics service runs no commands, or did not answer.
  unavailable,

  /// Commands were sent and the read-back did not show the result.
  failed,
}

/// Ola's ten-a-second snapshots (`ServicesConfig.snapshots`), as the file in
/// force has them.
enum SnapshotWrites {
  /// Not read yet, or not readable.
  unknown,

  /// This scooter's file has no such switch, or not one that can be set.
  absent,

  /// On, as Ola ships it.
  on,

  /// On again in the file, but Ola's service still runs without them: back
  /// from the head unit's next restart.
  onRestart,

  /// Changed in the file, and Ola's service is being restarted to read it.
  applying,

  /// Off in the file, but Ola's service still runs on what it read before:
  /// off from the head unit's next restart.
  restart,

  /// Off.
  off,
}

@immutable
class FirmwareBlockView {
  const FirmwareBlockView({required this.on, required this.status, this.locked = false, this.cutWrites = true, this.snapshots = SnapshotWrites.unknown});
  final bool on;
  final FirmwareBlockStatus status;

  /// Blocked and locked against Ola's rewrite; false where the head unit
  /// cannot lock (the hourly check then puts a rewrite right).
  final bool locked;

  /// The rider's "Reduce data aggregator writes", on by default.
  final bool cutWrites;
  final SnapshotWrites snapshots;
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

  /// A service that did not answer (not up yet at a boot) is asked again
  /// this often, [answerTries] times, then at the hourly check.
  static const answerAfter = Duration(minutes: 1);
  static const answerTries = 5;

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

  /// Changes at every boot of the head unit; null where it cannot be read.
  @visibleForTesting
  static String? Function() bootId = readBootId;

  static String? readBootId() {
    try {
      return File('/proc/sys/kernel/random/boot_id').readAsStringSync().trim();
    } catch (_) {
      return null;
    }
  }

  /// Set on the head unit (`main.dart`); a test of this notifier sets it.
  /// Elsewhere it never reaches for a diagnostics service by itself.
  static bool watching = false;

  Timer? _timer;
  Timer? _answerTimer;
  int _unanswered = 0;
  bool _busy = false;

  /// The edit for mobile data did not read back right on a copy that is
  /// already blocked: not tried again until the next start, and the block
  /// is left exactly as it was.
  bool _lteGaveUp = false;

  /// The same for the snapshots: the edit is made again without them, so
  /// they never cost the block or mobile data.
  bool _snapshotsGaveUp = false;

  /// A blocked copy still to be given the mobile-data or the snapshots
  /// setting, held until the scooter stops.
  bool _extraPending = false;

  SnapshotWrites _snapshots = SnapshotWrites.unknown;

  /// A switch was moved while a check ran: checked once more after it.
  String? _again;

  static bool get _cutWrites => !PrefsService.getBool(PrefsKeys.snapshotsLeave, false);

  @override
  FirmwareBlockView build() {
    final initial = FirmwareBlockView(on: !PrefsService.getBool(PrefsKeys.firmwareBlockOff, false), status: FirmwareBlockStatus.unknown, cutWrites: _cutWrites);
    if (!watching) return initial;
    _timer = Timer.periodic(checkEvery, (_) => unawaited(check(from: 'hourly')));
    ref.onDispose(() {
      _timer?.cancel();
      _answerTimer?.cancel();
    });
    // Once the software is known: its paths come from it.
    final software = ref.read(vehicleProvider.notifier).software;
    void known() {
      if (software.value != null) unawaited(check(from: 'start'));
    }

    software.addListener(known);
    ref.onDispose(() => software.removeListener(known));
    // Ola's update events, against the block: what it says when one is
    // offered, and a download that starts while it should hold is a breach.
    ref.listen(firmwareProvider.select((f) => f.notice?.kind), (_, kind) {
      if (kind == null) return;
      final s = state;
      logEvent('firmware', 'block_seen', {'kind': kind, 'on': s.on, 'status': s.status.name, 'locked': s.locked});
      if (s.on && s.status == FirmwareBlockStatus.blocked && kind == 'download_status') {
        logEvent('firmware', 'block_breach', {'kind': kind, 'locked': s.locked});
        unawaited(check(from: 'breach'));
      }
    });
    // The start check is always held: the software is known before the
    // service is bound, and the lockout holds until its speed is trusted.
    // Left to the hourly check, a scooter used for less than an hour at a
    // time would never get the block.
    ref.listen(ridingLockoutProvider, (_, locked) {
      if (!locked) _heldOver();
    });
    ref.listen(firmwareProvider.select((f) => f.installing || f.notice?.kind == 'download_status'), (_, busy) {
      if (!busy) _heldOver();
    });
    if (software.value != null) Future.microtask(() => check(from: 'start'));
    return initial;
  }

  /// What held a check is over. Only a held one: a service that runs no
  /// commands is not asked again at every stop.
  void _heldOver() {
    if (state.status == FirmwareBlockStatus.waiting || _extraPending) unawaited(check(from: 'held'));
  }

  /// The rider's switch, after the passcode (the screen asks it).
  Future<void> setOn(bool on, {required String from}) async {
    if (on) {
      await PrefsService.remove(PrefsKeys.firmwareBlockOff);
    } else {
      await PrefsService.setBool(PrefsKeys.firmwareBlockOff, true);
    }
    if (!ref.mounted) return;
    state = FirmwareBlockView(on: on, status: state.status, cutWrites: state.cutWrites, snapshots: state.snapshots);
    logEvent('firmware', 'block_switch', {'on': on, 'from': from});
    await check(from: 'switch');
  }

  /// The rider's "Reduce data aggregator writes", with the block or without.
  Future<void> setCutWrites(bool on, {required String from}) async {
    if (on) {
      await PrefsService.remove(PrefsKeys.snapshotsLeave);
    } else {
      await PrefsService.setBool(PrefsKeys.snapshotsLeave, true);
    }
    if (!ref.mounted) return;
    _snapshotsGaveUp = false;
    _applyGaveUp = false;
    state = FirmwareBlockView(on: state.on, status: state.status, locked: state.locked, cutWrites: on, snapshots: state.snapshots);
    logEvent('storage', 'cut_writes_switch', {'on': on, 'from': from});
    await check(from: 'writes_switch');
  }

  Future<void> check({required String from}) async {
    final software = ref.read(vehicleProvider.notifier).software.value;
    if (software == null) return;
    if (_busy) {
      if (from.endsWith('switch')) _again = from;
      return;
    }
    _busy = true;
    try {
      await _check(StockProfile.of(software).somServiceConfigPaths, from);
      if (ref.mounted) await _applySnapshots();
    } finally {
      _busy = false;
    }
    final again = _again;
    _again = null;
    if (again != null && ref.mounted) await check(from: again);
  }

  /// Ola's aggregator is given this long to be back, asked every [backEvery].
  static const backWithin = Duration(seconds: 20);
  static const backEvery = Duration(seconds: 2);

  /// Restarting it did not work: left to the head unit's next boot, not
  /// tried at every check.
  bool _applyGaveUp = false;

  Future<int?> _aggregatorPid() async =>
      int.tryParse(((await runner(const [FirmwareBlock.aggregatorPid], name: 'aggregator_pid', stopOnFail: false))?.first ?? '').trim());

  /// Has Ola's aggregator read the switch now, not at the next boot: stopped
  /// once, in Park, and seen to be back. The rider is asked nothing.
  Future<void> _applySnapshots() async {
    if (!_restartOwed || _applyGaveUp || (_snapshots != SnapshotWrites.restart && _snapshots != SnapshotWrites.onRestart)) return;
    final owed = _snapshots;
    bool held() => updateInProgress(ref) || ref.read(ridingLockoutProvider);
    void show(SnapshotWrites s) {
      _snapshots = s;
      if (ref.mounted) _set(state.status, locked: state.locked);
    }

    void log(String result, [Map<String, Object?> more = const {}]) =>
        logEvent('storage', 'snapshots_apply', {'result': result, 'to': owed == SnapshotWrites.onRestart, ...more});
    final was = await _aggregatorPid();
    if (!ref.mounted) return;
    if (held()) {
      _extraPending = true;
      return;
    }
    if (was == null || was < 2) {
      _applyGaveUp = true;
      return log('not_found');
    }
    show(SnapshotWrites.applying);
    final stopped = await runner([FirmwareBlock.stopAggregator(was)], name: 'aggregator_stop');
    if (!ref.mounted) return;
    int? now;
    if (stopped != null && !stopped.contains(null)) {
      for (final start in [false, true]) {
        if (start) await runner(const [FirmwareBlock.startAggregator], name: 'aggregator_start');
        for (var waited = Duration.zero; waited < backWithin; waited += backEvery) {
          await Future<void>.delayed(backEvery);
          if (!ref.mounted) return;
          final pid = await _aggregatorPid();
          if (!ref.mounted) return;
          if (pid != null && pid != was) {
            now = pid;
            break;
          }
          // Still the old one: it did not stop, and is not started twice.
          if (pid == was && waited > backEvery) break;
        }
        if (now != null || await _aggregatorPid() == was) break;
        if (!ref.mounted) return;
      }
    }
    if (!ref.mounted) return;
    if (now == null) {
      _applyGaveUp = true;
      log('failed', {'stopped': stopped != null && !stopped.contains(null)});
      return show(owed);
    }
    await PrefsService.remove(PrefsKeys.snapshotsBoot);
    log('applied');
    show(owed == SnapshotWrites.onRestart ? SnapshotWrites.on : SnapshotWrites.off);
  }

  static bool get _restartOwed => PrefsService.getString(PrefsKeys.snapshotsBoot, '') == (bootId() ?? '-');

  void _readSnapshots(ServicesConfig? c) => _snapshots = switch (c) {
        null => SnapshotWrites.unknown,
        ServicesConfig(snapshotsEditable: false) => SnapshotWrites.absent,
        ServicesConfig(snapshots: true) => _restartOwed ? SnapshotWrites.onRestart : SnapshotWrites.on,
        _ => _restartOwed ? SnapshotWrites.restart : SnapshotWrites.off,
      };

  /// The switch in the file went from [before] to [after]. Changed twice in
  /// one boot, it is again what Ola's service runs on: no restart owed.
  Future<void> _snapshotsWritten(bool? before, bool? after) async {
    if (before == null || after == null || before == after) return;
    final owed = _restartOwed;
    final boot = bootId();
    if (owed || boot == null) {
      await PrefsService.remove(PrefsKeys.snapshotsBoot);
    } else {
      await PrefsService.setString(PrefsKeys.snapshotsBoot, boot);
    }
  }

  void _set(FirmwareBlockStatus s, {bool locked = false}) {
    if (ref.mounted) state = FirmwareBlockView(on: state.on, status: s, locked: locked, cutWrites: state.cutWrites, snapshots: _snapshots);
  }

  /// Every feature's part of the file in one pass: read, planned, and
  /// written at most once (`services_config_file.dart`).
  Future<void> _check(List<String> paths, String from) async {
    // Written by Ola in the middle of it: planned again from the new one.
    if (await _pass(paths, from) && ref.mounted) await _pass(paths, from);
  }

  /// Whether the file changed under it, with nothing done.
  Future<bool> _pass(List<String> paths, String from) async {
    final file = ServicesConfigFile(
      paths,
      run: runner,
      held: () => !ref.mounted || updateInProgress(ref) || ref.read(ridingLockoutProvider),
      madeCopy: (sha) => PrefsService.setString(PrefsKeys.snapshotsCopy, sha),
    );
    final on = state.on;
    final r = await file.read(kept: !on);
    if (!ref.mounted) return false;
    _answerTimer?.cancel();
    if (r == null) {
      // Never one that said it runs no commands.
      if (watching && !recoveryService.executeAbsent && _unanswered < answerTries) {
        _unanswered++;
        _answerTimer = Timer(answerAfter, () => unawaited(check(from: 'answer')));
      }
      _set(FirmwareBlockStatus.unavailable);
      return false;
    }
    _unanswered = 0;
    _extraPending = false;
    _readSnapshots(r.inForce);
    void log(String result, [Map<String, Object?> more = const {}]) => logEvent('firmware', 'block', {
          'result': result,
          'on': on,
          'from': from,
          'data_copy': r.data != null,
          'locked': r.locked,
          'can_lock': r.canLock,
          'snapshots': _snapshots.name,
          ...more,
        });

    final plan = ConfigPlan.of(
      r,
      ConfigWants(block: on, keepLte: !PrefsService.getBool(PrefsKeys.driveLteLeave, false), cutWrites: _cutWrites),
      copySha: PrefsService.getString(PrefsKeys.snapshotsCopy, ''),
      noLte: _lteGaveUp,
      noSnapshots: _snapshotsGaveUp,
    );
    if (plan.unreadable) {
      log('unreadable');
      _set(FirmwareBlockStatus.unreadable);
      return false;
    }
    if (plan.idle) {
      await _holds(file, r, on, from, log);
      return false;
    }

    final done = await file.apply(r, plan);
    if (!ref.mounted) return false;
    if (done.outcome == ConfigOutcome.held || done.outcome == ConfigOutcome.changed) {
      // What is in force already holds; only the rest waits.
      if (on ? r.blocked : !(r.saved || r.locked || r.blocked)) {
        _extraPending = true;
        await _holds(file, r, on, from, log);
      } else {
        log('waiting');
        _set(FirmwareBlockStatus.waiting);
      }
      return done.outcome == ConfigOutcome.changed;
    }

    final asked = plan.edits.firstOrNull, edit = done.edit;
    if (asked?.snapshotsTo != null && edit?.snapshotsTo == null) {
      _snapshotsGaveUp = true;
      log('snapshots_failed', {'at': done.at});
    }
    // Not blamed where it was the block that could not be written.
    if (asked?.lteTo != null && edit?.lteTo == null && (r.blocked || (edit?.block ?? false))) {
      _lteGaveUp = true;
      log('lte_failed', {'at': done.at});
    }
    final after = done.after ?? r;
    await _snapshotsWritten(r.inForce?.snapshots, after.inForce?.snapshots);
    if (!ref.mounted) return false;
    _readSnapshots(after.inForce);
    final more = {'now_locked': after.locked, 'was_download': r.current?.download, 'was_install': r.current?.install, 'lte': edit?.lteTo ?? '', 'snapshots_to': edit?.snapshotsTo};
    if (on) {
      if (edit?.block ?? false) {
        log(r.saved || r.absent ? 'reapplied' : 'applied', more);
      } else if (!after.blocked) {
        log('failed', {...more, 'at': done.at});
      }
      _set(after.blocked ? FirmwareBlockStatus.blocked : FirmwareBlockStatus.failed, locked: after.locked);
      // The file now says the switch-off is off for good: the connectivity
      // service is told to read it (`DriveLteNotifier`).
      if (edit?.lteTo != null && DriveLteNotifier.watching) unawaited(ref.read(driveLteProvider.notifier).check(from: 'file'));
      return false;
    }
    final released = r.saved || r.locked || (plan.ours && r.blocked);
    final off = !after.locked && !after.saved && !(released && after.blocked);
    log(!off ? 'failed' : released ? 'released' : edit != null ? 'snapshots_set' : done.outcome.name, more);
    _set(off ? FirmwareBlockStatus.off : FirmwareBlockStatus.failed);
    return false;
  }

  /// Nothing to write now: the block as it stands, locked again if its lock
  /// went.
  Future<void> _holds(ServicesConfigFile file, ConfigRead r, bool on, String from, void Function(String, [Map<String, Object?>]) log) async {
    if (!on) {
      if (from == 'start' && r.blocked) log('off_but_blocked');
      return _set(FirmwareBlockStatus.off);
    }
    if (r.locked || !r.canLock) {
      // Said at every start, so any log shows whether it holds.
      if (from == 'start' || from == 'breach' || state.status != FirmwareBlockStatus.blocked) log('ok');
      return _set(FirmwareBlockStatus.blocked, locked: r.locked);
    }
    await file.lock();
    final after = await file.read();
    if (!ref.mounted) return;
    final locked = after?.locked ?? false;
    log(locked ? 'relocked' : 'lock_failed');
    _set(FirmwareBlockStatus.blocked, locked: locked);
  }
}
