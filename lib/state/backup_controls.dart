import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/analytics_logger.dart';
import '../services/prefs_service.dart';

/// An on-screen stand-in for a handlebar switch that has stopped working.
/// Each one drives the lamp with the scooter's own light commands, which
/// the handlebar switch knows nothing about, so the two can disagree: off
/// until the rider turns it on, and best turned off once the switch is
/// repaired.
enum BackupControl {
  highBeam('High beam key', "For a broken beam switch: adds a high beam key to the island and the quick controls. The switch does not know about the key, so the two can disagree");

  const BackupControl(this.label, this.caption);
  final String label;
  final String caption;
}

final backupControlsProvider = NotifierProvider<BackupControls, Set<BackupControl>>(BackupControls.new);

final handlebarLockCheckProvider = NotifierProvider<HandlebarLockCheck, bool>(HandlebarLockCheck.new);

/// Whether OpenDash says the handlebar did not lock: the lock screen's line
/// and Lock handlebar, and the "Handlebars not locked" banner. On by
/// default; a rider whose handlebar lock is broken (and has to be replaced
/// anyway) turns it off, as every lock would say so. Locking itself sends
/// the same either way. The scooter's, not a rider's.
class HandlebarLockCheck extends Notifier<bool> {
  @override
  bool build() => PrefsService.getBool(PrefsKeys.handlebarLockCheck, true);

  void set(bool on) {
    if (state == on) return;
    logSettingsChange('handlebarLockCheck', state, on);
    state = on;
    PrefsService.setBool(PrefsKeys.handlebarLockCheck, on);
  }
}

/// Settings → My scooter → Backup controls: which ones are on. The scooter's,
/// not a rider's (a broken switch is broken for everyone), kept as a list
/// of names. Off for everyone until turned on, existing installs too.
class BackupControls extends Notifier<Set<BackupControl>> {
  /// What a new container starts with in a test of the keys themselves.
  @visibleForTesting
  static Set<BackupControl>? debugInitial;

  @override
  Set<BackupControl> build() {
    if (debugInitial case final d?) return {...d};
    final names = PrefsService.getString(PrefsKeys.backupControls, '').split(',');
    return {
      for (final c in BackupControl.values)
        if (names.contains(c.name)) c,
    };
  }

  bool isOn(BackupControl c) => state.contains(c);

  void set(BackupControl c, bool on) {
    if (state.contains(c) == on) return;
    logSettingsChange('backup_${c.name}', !on, on);
    state = {...state.where((x) => x != c), if (on) c};
    PrefsService.setString(PrefsKeys.backupControls, [for (final x in BackupControl.values) if (state.contains(x)) x.name].join(','));
  }
}
