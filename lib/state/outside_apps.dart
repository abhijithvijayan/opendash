import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/app_catalog.dart';
import '../models/catalog_format.dart';
import '../providers/mock_provider.dart';
import '../services/analytics_logger.dart';
import '../services/platform_provider.dart';
import '../services/platform_service.dart';
import '../services/prefs_service.dart';
import 'apps_state.dart';
import 'catalog_state.dart';
import 'passcode_gate.dart';
import 'prompt_surface.dart';
import 'riding_lockout.dart';

/// An installed app the catalogue warns about (`flagged`), with the entry's
/// [id], [name] and [reason]. The log names it by [id] only.
/// [leavesChanged]: the entry's sentence on what removing the app does not
/// undo (a setting it changed on the scooter), when it has one.
/// [severity]: `warn` or `remove` (`flagSeverity`).
class WarnedApp {
  const WarnedApp({required this.app, required this.id, required this.name, required this.reason, this.leavesChanged, this.severity = 'warn'});
  final InstalledApp app;
  final String id;
  final String name;
  final String reason;
  final String? leavesChanged;
  final String severity;
}

/// The launchable apps on the head unit that Apps has no tile for: those
/// the catalogue warns about, and every other one it does not list.
class OutsideApps {
  const OutsideApps({this.warned = const [], this.other = const []});
  final List<WarnedApp> warned;
  final List<InstalledApp> other;
}

/// Stock software, never an app of the rider's: the scooter maker's and its
/// modem's packages.
bool isStockPackage(String package) =>
    package == 'com.android.hmiserverapp' ||
    package.startsWith('com.olaelectric.') ||
    package.startsWith('com.ola.') ||
    package.startsWith('com.quectel.');

/// Sorts [installed] for Apps. A [flagged] match comes first, whatever else
/// is true of the app, so a mod cannot hide behind a system flag or a
/// catalogue name. Then the system's and the stock software's are left
/// out, and so is every app with a tile of its own in [catalog], except an
/// outside entry's package that its developer did not sign: that copy is
/// just another app.
OutsideApps sortOutside(
  List<InstalledApp> installed, {
  required List<CatalogApp> catalog,
  required List<Map<String, Object?>> flagged,
}) {
  final byPackage = {for (final a in catalog) a.package: a};
  final warned = <WarnedApp>[];
  final other = <InstalledApp>[];
  for (final app in installed) {
    final flag = flaggedFor(flagged, app.package, app.signers);
    if (flag != null) {
      final leaves = flag['leavesChanged'];
      warned.add(WarnedApp(
        app: app,
        id: flag['id']! as String,
        name: flag['name']! as String,
        reason: flag['reason']! as String,
        leavesChanged: leaves is String && leaves.trim().isNotEmpty ? leaves.trim() : null,
        severity: flagSeverity(flag),
      ));
      continue;
    }
    if (app.system || isStockPackage(app.package)) continue;
    final listed = byPackage[app.package];
    if (listed != null && !(listed.outside && !app.signers.contains(listed.signer))) continue;
    other.add(app);
  }
  int byLabel(InstalledApp a, InstalledApp b) => a.label.toLowerCase().compareTo(b.label.toLowerCase());
  other.sort(byLabel);
  warned.sort((a, b) => byLabel(a.app, b.app));
  return OutsideApps(warned: warned, other: other);
}

final outsideAppsProvider = NotifierProvider<OutsideAppsNotifier, OutsideApps>(OutsideAppsNotifier.new);

/// What [sortOutside] makes of the head unit's apps: read at start, when
/// Apps opens, when the catalogue changes, when Android says an app came
/// or went, and when OpenDash is back in front while Apps is open (from
/// Android's uninstall dialog).
class OutsideAppsNotifier extends Notifier<OutsideApps> {
  List<InstalledApp>? _installed;

  /// Every launchable app as Android last listed it.
  List<InstalledApp> get installed => _installed ?? const [];

  /// Android has listed the apps at least once: [state] says what is there.
  bool get listed => _installed != null;
  Set<String>? _warnedIds;
  bool _reading = false;

  @override
  OutsideApps build() {
    ref.listen(catalogProvider, (_, _) => _sort());
    ref.listen(appLauncherOpenProvider, (_, open) {
      if (open) unawaited(refresh());
    });
    ref.listen(ownScreenVisibleProvider, (_, shown) {
      if (shown && ref.read(appLauncherOpenProvider)) unawaited(refresh());
    });
    final changes = ref.read(platformServiceProvider).packageChanges.listen((_) => unawaited(refresh()));
    ref.onDispose(changes.cancel);
    Future.microtask(refresh);
    return const OutsideApps();
  }

  /// One read at a time; one asked for during it runs after it, as the
  /// first may have been answered before an uninstall went through.
  Future<void> refresh() async {
    if (!ref.mounted) return;
    if (_reading) {
      _again = true;
      return;
    }
    _reading = true;
    try {
      do {
        _again = false;
        final list = await ref.read(platformServiceProvider).launchableApps();
        if (!ref.mounted) return;
        if (list != null) {
          _installed = list;
          _sort();
        }
      } while (_again);
    } finally {
      _reading = false;
    }
  }

  bool _again = false;

  void _sort() {
    final installed = _installed;
    if (installed == null) return;
    final sorted = sortOutside(installed, catalog: appCatalog, flagged: ref.read(catalogProvider.notifier).flagged);
    final ids = {for (final w in sorted.warned) w.id};
    final before = _warnedIds;
    // By the catalogue's id alone: never an app's package or name.
    if (before == null) {
      logEvent('apps', 'outside', {'flagged': ids.toList()..sort(), 'other': sorted.other.length});
    } else {
      final found = ids.difference(before), gone = before.difference(ids);
      if (found.isNotEmpty) logEvent('apps', 'flagged_detected', {'ids': found.toList()..sort()});
      for (final id in gone) {
        logEvent('apps', 'flagged_removed', {'id': id});
      }
    }
    _warnedIds = ids;
    state = sorted;
  }

}

final keptAppsProvider = NotifierProvider<KeptApps, Map<String, String>>(KeptApps.new);

/// The apps the catalogue warns about that the rider chose to keep (Keep,
/// or Cancel in Android's dialog), by package, with the catalogue's reason
/// as it read then. Such an app is still marked, but not asked about again
/// until that reason changes. Kept on the head unit, for every rider.
class KeptApps extends Notifier<Map<String, String>> {
  @override
  Map<String, String> build() {
    try {
      final m = jsonDecode(PrefsService.getString(PrefsKeys.appsKept, '{}'));
      if (m is Map) {
        return {
          for (final e in m.entries)
            if (e.key is String && e.value is String) e.key as String: e.value as String,
        };
      }
    } on FormatException {
      // A store that does not read keeps nothing.
    }
    return const {};
  }

  bool kept(WarnedApp w) => state[w.app.package] == w.reason;

  void keep(WarnedApp w) {
    if (kept(w)) return;
    state = {...state, w.app.package: w.reason};
    _save();
  }

  void forget(String package) {
    if (!state.containsKey(package)) return;
    state = {...state}..remove(package);
    _save();
  }

  void _save() => unawaited(PrefsService.setString(PrefsKeys.appsKept, jsonEncode(state)));
}

/// The warning before an app the catalogue warns about is opened: its [app]
/// and the seconds [left] before "Open anyway" can be pressed.
@immutable
class WarnedOpen {
  const WarnedOpen(this.app, this.left);
  final WarnedApp app;
  final int left;
  bool get ready => left <= 0;
}

final warnedOpenProvider = NotifierProvider<WarnedOpenNotifier, WarnedOpen?>(WarnedOpenNotifier.new);

/// Opening an app the catalogue warns about: at a proven stop, behind the
/// passcode, then a full-screen warning whose "Open anyway" waits [hold]
/// seconds, counted only while OpenDash's own screen is up and the scooter
/// is proven stopped. Riding, locking or closing Apps ends it.
class WarnedOpenNotifier extends Notifier<WarnedOpen?> {
  static const hold = 10;
  static const _modal = 'flagged_open';
  Timer? _tick;

  @override
  WarnedOpen? build() {
    ref.onDispose(() => _tick?.cancel());
    ref.listen(ridingLockoutProvider, (_, riding) {
      if (riding) cancel('riding');
    });
    ref.listen(vehicleProvider.select((v) => v.locked), (_, locked) {
      if (locked) cancel('locked');
    });
    ref.listen(appLauncherOpenProvider, (_, open) {
      if (!open) cancel('closed');
    });
    return null;
  }

  bool _refused() => refuseUnlessStopped(ref, ref.read(vehicleProvider), _modal, 'Stop to open apps');

  void ask(WarnedApp app) {
    uiTap('flagged-open', {'id': app.id});
    if (_refused()) return;
    ref.read(passcodeGateProvider.notifier).request(
          purpose: 'Enter passcode to open an app OpenDash warns about',
          onSuccess: () {
            if (!ref.mounted || _refused()) return;
            logModalShow(_modal, reason: app.id);
            _tick?.cancel();
            state = WarnedOpen(app, hold);
            _tick = Timer.periodic(const Duration(seconds: 1), (_) => _count());
          },
        );
  }

  void _count() {
    final s = state;
    if (s == null || s.ready) return;
    if (!ref.read(ownScreenVisibleProvider) || ref.read(ridingLockoutProvider) || !ref.read(vehicleProvider).provenStopped) return;
    state = WarnedOpen(s.app, s.left - 1);
    if (s.left - 1 <= 0) _tick?.cancel();
  }

  Future<void> open() async {
    final s = state;
    if (s == null || !s.ready || _refused()) return;
    uiModalButton(_modal, 'open_anyway');
    _close('open_anyway');
    logEvent('apps', 'flagged_opened', {'id': s.app.id});
    await ref.read(appManagerProvider.notifier).launchOutside(s.app.app, id: 'flagged-${s.app.id}', warned: true);
  }

  void cancel(String reason) {
    if (state == null) return;
    if (reason == 'cancel') uiModalButton(_modal, 'cancel');
    _close(reason);
  }

  void _close(String reason) {
    _tick?.cancel();
    logModalDismiss(_modal, reason: reason, extra: {'id': state?.app.id});
    state = null;
  }
}

/// `persist.ola.security.scootermode` as read now: `cust` as the scooter
/// left the factory, `serv` (service) or `mfg` (factory) once something
/// switched it. Read again each time Diagnostics shows it; OpenDash never
/// writes it, since putting it back also closes the network adb the
/// companion app uses.
final scooterModeProvider = FutureProvider.autoDispose<String>((ref) async {
  final mode = await ref.read(platformServiceProvider).scooterMode();
  if (mode != _modeLogged) {
    _modeLogged = mode;
    logEvent('apps', 'scooter_mode', {'mode': mode.isEmpty ? null : mode});
  }
  return mode;
});

String? _modeLogged;

/// A mode a mod (or a workshop) leaves the head unit in: not `cust`.
bool scooterModeOpened(String mode) => mode == 'serv' || mode == 'mfg';
