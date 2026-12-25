import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' show sha256;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/mock_provider.dart';
import '../providers/stock_profile.dart';
import '../services/analytics_logger.dart';
import '../services/firmware_block.dart';
import '../services/prefs_service.dart';
import '../services/recovery_service.dart';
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

  /// The rider's "Cut Ola's background writes", on by default.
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

  /// The rider's "Cut Ola's background writes", with the block or without.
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

  Future<void> _check(List<String> paths, String from) async {
    final read = await runner(FirmwareBlock.readCommands(paths), name: 'firmware_block_read', stopOnFail: false);
    if (!ref.mounted) return;
    _answerTimer?.cancel();
    if (read == null) {
      // Never one that said it runs no commands.
      if (watching && !recoveryService.executeAbsent && _unanswered < answerTries) {
        _unanswered++;
        _answerTimer = Timer(answerAfter, () => unawaited(check(from: 'answer')));
      }
      return _set(FirmwareBlockStatus.unavailable);
    }
    _unanswered = 0;
    final data = read[0], vendor = read[1];
    // No answer to lsattr at all: this head unit cannot read the lock, so
    // it cannot set it either.
    final canLock = read[2] != null || data == null;
    final locked = (read[2] ?? '').split(' ').first.contains('i');
    final saved = read[3] != null, absent = read[4] != null;
    final on = state.on;
    final current = data == null ? null : ServicesConfig.parse(data);
    _readSnapshots(current ?? (vendor == null || data != null ? null : ServicesConfig.parse(vendor)));
    void log(String result, [Map<String, Object?> more = const {}]) => logEvent('firmware', 'block', {
          'result': result,
          'on': on,
          'from': from,
          'data_copy': data != null,
          'locked': locked,
          'can_lock': canLock,
          'snapshots': _snapshots.name,
          ...more,
        });
    bool held() => updateInProgress(ref) || ref.read(ridingLockoutProvider);

    if (on) {
      // Mobile data kept while riding (`drive_lte_state.dart`) is written
      // here, in the block's own edit and under its lock: the same file,
      // changed once. Wanted unless the rider turned that off.
      final keepLte = !PrefsService.getBool(PrefsKeys.driveLteLeave, false);
      final source = data ?? vendor;
      final from0 = source == null ? null : ServicesConfig.parse(source);
      // Turned off after OpenDash set it: Ola's own value goes back, unless
      // the factory copy itself says "FEATURE_OFF" (then it was never ours).
      final vendorFlag = vendor == null ? null : ServicesConfig.parse(vendor)?.lteFlag;
      final String? lteTo = _lteGaveUp || from0 == null || !from0.lteEditable
          ? null
          : keepLte
              ? (from0.lteFlag == ServicesConfig.lteOff ? null : ServicesConfig.lteOff)
              : (from0.lteFlag == ServicesConfig.lteOff && vendorFlag != ServicesConfig.lteOff ? ServicesConfig.lteStock : null);
      final lte = lteTo != null;
      // The aggregator's snapshots, in the same edit: off unless the rider
      // turned that off, and then on again unless Ola's own copy has them off.
      final vendorSnapshots = vendor == null ? null : ServicesConfig.parse(vendor)?.snapshots;
      final bool? snapshotsTo = _snapshotsGaveUp || from0 == null || !from0.snapshotsEditable
          ? null
          : _cutWrites
              ? (from0.snapshots! ? false : null)
              : (!from0.snapshots! && vendorSnapshots != false ? true : null);
      final extra = lte || snapshotsTo != null;
      _extraPending = extra && current != null && current.blocked && held();
      if (current != null && current.blocked && (!extra || _extraPending)) {
        if (locked || !canLock) {
          // Said at every start, so any log shows whether it holds.
          if (from == 'start' || from == 'breach' || state.status != FirmwareBlockStatus.blocked) log('ok');
          return _set(FirmwareBlockStatus.blocked, locked: locked);
        }
        // Blocked but the lock went: lock it again, nothing rewritten.
        await runner([FirmwareBlock.lockCommand(paths)], name: 'firmware_block_lock', stopOnFail: false);
        if (!ref.mounted) return;
        final relocked = await _verify(paths, blocked: true);
        log(relocked.ok ? 'relocked' : 'lock_failed');
        return _set(FirmwareBlockStatus.blocked, locked: relocked.locked);
      }
      if (source == null || from0 == null) {
        log('unreadable');
        return _set(FirmwareBlockStatus.unreadable);
      }
      if (held()) {
        log('waiting');
        return _set(FirmwareBlockStatus.waiting);
      }
      // Kept before: this is a re-block (the copy changed after the block).
      final again = saved || absent;
      // The copy is made and read back first: Ola's file is untouched, and
      // still locked if it was, until a right one is there to replace it.
      final edit = await runner(FirmwareBlock.editCommands(paths, dataExists: data != null, saved: again, lteTo: lteTo, snapshotsTo: snapshotsTo), name: 'firmware_block_edit');
      if (!ref.mounted) return;
      final made = edit != null && !edit.contains(null);
      final edited = !made ? null : (await runner([FirmwareBlock.readEditedCommand(paths)], name: 'firmware_block_edited'))?.first;
      if (!ref.mounted) return;
      if (edited == null || !ServicesConfig.onlyBlocked(source, edited, lteTo: lteTo, snapshotsTo: snapshotsTo)) {
        await runner([FirmwareBlock.dropEditedCommand(paths)], name: 'firmware_block_drop', stopOnFail: false);
        if (!ref.mounted) return;
        if (snapshotsTo != null) {
          _snapshotsGaveUp = true;
          log('snapshots_failed', {'at': edited == null ? 'edit' : 'edited'});
          return _check(paths, from);
        }
        if (lte && current != null && current.blocked) {
          // Only the mobile-data part was new, and it did not take: the
          // block that holds is not unlocked or failed over it.
          _lteGaveUp = true;
          log('lte_failed', {'at': edited == null ? 'edit' : 'edited'});
          return _set(FirmwareBlockStatus.blocked, locked: locked);
        }
        // beta.27 to beta.29 locked Ola's own values when their write failed.
        if (locked) await runner([FirmwareBlock.unlockCommand(paths)], name: 'firmware_block_unlock', stopOnFail: false);
        if (!ref.mounted) return;
        log('failed', {'at': edited == null ? 'edit' : 'edited', 'was_download': current?.download, 'was_install': current?.install});
        return _set(FirmwareBlockStatus.failed);
      }
      // The edit took a moment: a ride or an update may have begun in it.
      if (held()) {
        await runner([FirmwareBlock.dropEditedCommand(paths)], name: 'firmware_block_drop', stopOnFail: false);
        if (!ref.mounted) return;
        if (current != null && current.blocked) {
          // Blocked already; only the mobile-data or snapshots part waits.
          _extraPending = true;
          return _set(FirmwareBlockStatus.blocked, locked: locked);
        }
        log('waiting');
        return _set(FirmwareBlockStatus.waiting);
      }
      if (data != null) await runner([FirmwareBlock.unlockCommand(paths)], name: 'firmware_block_unlock', stopOnFail: false);
      if (!ref.mounted) return;
      await runner(FirmwareBlock.swapCommands(paths), name: 'firmware_block');
      if (!ref.mounted) return;
      // Locked only once it reads as blocked: a lock on Ola's own values
      // protects nothing and keeps the file from being put right.
      var v = await _verify(paths, blocked: true);
      if (!ref.mounted) return;
      if (v.ok) {
        await runner([FirmwareBlock.lockCommand(paths)], name: 'firmware_block_lock', stopOnFail: false);
        if (!ref.mounted) return;
        v = await _verify(paths, blocked: true);
      }
      await _snapshotsWritten(from0.snapshots, v.config?.snapshots);
      if (!ref.mounted) return;
      _readSnapshots(v.config);
      log(v.ok ? (again ? 'reapplied' : 'applied') : 'failed', {'now_locked': v.locked, 'was_download': current?.download, 'was_install': current?.install, 'lte': lteTo ?? '', 'snapshots_to': snapshotsTo});
      _set(v.ok ? FirmwareBlockStatus.blocked : FirmwareBlockStatus.failed, locked: v.locked);
      // The file now says the switch-off is off for good: the connectivity
      // service is told to read it (`DriveLteNotifier`).
      if (v.ok && lte && DriveLteNotifier.watching && ref.mounted) unawaited(ref.read(driveLteProvider.notifier).check(from: 'file'));
      return;
    }

    // Nothing of the block's left. The mark alone may be of the copy
    // [_cutWithoutBlock] made.
    if (!saved && !locked && (!absent || current == null || !current.blocked)) {
      if (from == 'start' && current != null && current.blocked) log('off_but_blocked');
      return _cutWithoutBlock(paths, data: data, vendor: vendor, mine: absent, held: held, log: log);
    }
    if (held()) {
      log('waiting');
      return _set(FirmwareBlockStatus.waiting);
    }
    await runner([FirmwareBlock.unlockCommand(paths)], name: 'firmware_block_unlock', stopOnFail: false);
    if (!ref.mounted) return;
    await runner(FirmwareBlock.releaseCommands(paths, saved: saved, absent: absent), name: 'firmware_block_release');
    if (!ref.mounted) return;
    final v = await _verify(paths, blocked: false);
    final factory = vendor == null ? null : ServicesConfig.parse(vendor);
    await _snapshotsWritten((current ?? factory)?.snapshots, (v.config ?? factory)?.snapshots);
    if (!ref.mounted) return;
    _readSnapshots(v.config ?? factory);
    log(v.ok ? 'released' : 'failed');
    if (v.ok) return _check(paths, from);
    _set(FirmwareBlockStatus.failed);
  }

  static String _sha(String text) => sha256.convert(utf8.encode(text)).toString();

  /// The snapshots switch alone, for a rider who takes Ola's updates: the
  /// thresholds stay Ola's and nothing is locked, so Ola can rewrite the
  /// file, and the hourly check sets the switch again. Where there was only
  /// the factory copy, the one made here ([mine]) would hide what an update
  /// of Ola's brings in it: made again from the new one.
  Future<void> _cutWithoutBlock(List<String> paths,
      {required String? data,
      required String? vendor,
      required bool mine,
      required bool Function() held,
      required void Function(String, [Map<String, Object?>]) log}) async {
    void off([ServicesConfig? c]) {
      if (c != null) _readSnapshots(c);
      _set(FirmwareBlockStatus.off);
    }

    _extraPending = false;
    final factory = vendor == null ? null : ServicesConfig.parse(vendor);
    final current = data == null ? null : ServicesConfig.parse(data);
    final before = (data == null ? factory : current)?.snapshots;
    if (mine && data != null && _sha(data) != PrefsService.getString(PrefsKeys.snapshotsCopy, '')) {
      await runner([FirmwareBlock.unmarkCommand(paths)], name: 'firmware_block_unmark', stopOnFail: false);
      if (!ref.mounted) return;
      mine = false;
    }
    final copied = mine && data != null;
    final stale = copied && factory != null && !ServicesConfig.onlyBlocked(vendor!, data, snapshotsTo: current?.snapshots, block: false);
    if (copied && (!_cutWrites || (stale && !(factory.snapshotsEditable && factory.snapshots!)))) {
      if (held()) {
        _extraPending = true;
        return off();
      }
      await runner(FirmwareBlock.releaseCommands(paths, saved: false, absent: true), name: 'firmware_block_release');
      if (!ref.mounted) return;
      final v = await _verify(paths, blocked: false);
      if (!ref.mounted) return;
      final now = v.config ?? factory;
      await _snapshotsWritten(before, now?.snapshots);
      if (!ref.mounted) return;
      log(v.ok ? 'copy_removed' : 'copy_failed');
      return off(now);
    }
    final fromFactory = data == null || stale;
    final source = fromFactory ? vendor : data;
    final c = fromFactory ? factory : current;
    final bool? to = _snapshotsGaveUp || source == null || c == null || !c.snapshotsEditable
        ? null
        : _cutWrites
            ? (c.snapshots! ? false : null)
            : (!c.snapshots! && factory?.snapshots != false ? true : null);
    if (to == null) return off();
    if (held()) {
      _extraPending = true;
      return off();
    }
    final edit = await runner(FirmwareBlock.editCommands(paths, dataExists: !fromFactory, saved: mine, snapshotsTo: to, block: false), name: 'firmware_block_edit');
    if (!ref.mounted) return;
    final made = edit != null && !edit.contains(null);
    final edited = !made ? null : (await runner([FirmwareBlock.readEditedCommand(paths)], name: 'firmware_block_edited'))?.first;
    if (!ref.mounted) return;
    final right = edited != null && ServicesConfig.onlyBlocked(source!, edited, snapshotsTo: to, block: false);
    // The edit took a moment: a ride or an update may have begun in it.
    if (!right || held()) {
      await runner([FirmwareBlock.dropEditedCommand(paths), if (data == null) FirmwareBlock.unmarkCommand(paths)], name: 'firmware_block_drop', stopOnFail: false);
      if (!ref.mounted) return;
      if (right) {
        _extraPending = true;
      } else {
        _snapshotsGaveUp = true;
        log('snapshots_failed', {'at': edited == null ? 'edit' : 'edited'});
      }
      return off();
    }
    // Before it is in force: a copy this does not name would be taken for Ola's.
    if (fromFactory) await PrefsService.setString(PrefsKeys.snapshotsCopy, _sha(edited));
    if (!ref.mounted) return;
    await runner(FirmwareBlock.swapCommands(paths), name: 'firmware_block');
    if (!ref.mounted) return;
    final now = (await _verify(paths, blocked: false)).config;
    if (!ref.mounted) return;
    await _snapshotsWritten(before, now?.snapshots);
    if (!ref.mounted) return;
    if (now?.snapshots != to) _snapshotsGaveUp = true;
    log(now?.snapshots == to ? 'snapshots_set' : 'snapshots_failed', {'snapshots_to': to, 'from_factory': fromFactory});
    off(now);
  }

  /// Read back. Blocked: both numbers at 101 (locked or not, which
  /// [locked] says). Off: no lock and nothing of OpenDash's left.
  Future<({bool ok, bool locked, ServicesConfig? config})> _verify(List<String> paths, {required bool blocked}) async {
    final read = await runner(FirmwareBlock.readCommands(paths), name: 'firmware_block_read', stopOnFail: false);
    if (read == null) return (ok: false, locked: false, config: null);
    final locked = (read[2] ?? '').split(' ').first.contains('i');
    final config = read[0] == null ? null : ServicesConfig.parse(read[0]!);
    if (blocked) return (ok: config?.blocked ?? false, locked: locked, config: config);
    return (ok: !locked && read[3] == null && read[4] == null, locked: locked, config: config);
  }
}
