import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/mock_provider.dart';
import '../services/analytics_logger.dart';
import '../services/head_unit_memory.dart';
import '../services/platform_provider.dart';
import '../services/protected_packages.dart';
import '../services/recovery_service.dart';
import 'memory_guard.dart';
import 'recent_apps.dart';

/// An app the rider may close that holds a lot of memory.
@immutable
class MemoryHog {
  const MemoryHog(this.package, this.label, this.mb);
  final String package;
  final String label;
  final int mb;
}

/// The head unit is running out of memory, and which apps have it.
@immutable
class LowMemory {
  const LowMemory({required this.availableMb, required this.critical, this.apps = const []});
  final int availableMb;

  /// Low enough that Android is about to kill what it can, OpenDash and the
  /// scooter's own services included.
  final bool critical;

  /// Every app the rider may close holding [LowMemoryNotifier.nameFromMb]
  /// or more, most first.
  final List<MemoryHog> apps;

  /// "Calendar is using 1.2 GB"; "Calendar 1.2 GB, Chrome 600 MB";
  /// "Calendar, Chrome and 1 more".
  String get appsLine => switch (apps.length) {
        0 => freeText,
        1 => '${apps[0].label} is using ${sizeText(apps[0].mb)}',
        2 => '${apps[0].label} ${sizeText(apps[0].mb)}, ${apps[1].label} ${sizeText(apps[1].mb)}',
        _ => '${apps[0].label}, ${apps[1].label} and ${apps.length - 2} more',
      };

  /// The one button that closes them all.
  String get closeLabel => switch (apps.length) {
        1 => 'Close ${short(apps[0].label)}',
        2 => 'Close both',
        _ => 'Close ${apps.length} apps',
      };

  /// What the dashboard says under "Memory low".
  String get dashDetail => apps.isEmpty ? freeText : '$appsLine. Close ${apps.length == 1 ? 'it' : 'them'} in Apps';

  String get freeText => '${sizeText(availableMb)} free';

  static String sizeText(int mb) => mb >= 1000 ? '${(mb / 1024).toStringAsFixed(1)} GB' : '$mb MB';

  static String short(String label) => label.length > 14 ? '${label.substring(0, 13)}…' : label;

  LowMemory withAvailable(int mb, {required bool critical}) => LowMemory(availableMb: mb, critical: critical, apps: apps);
}

/// The head unit's free memory in MB as last read, for the Apps sheet;
/// read again at once after any Close (`recent_apps.dart`, [LowMemoryNotifier]).
final freeMemoryProvider = NotifierProvider<FreeMemory, int?>(FreeMemory.new);

class FreeMemory extends Notifier<int?> {
  Timer? _again;

  @override
  int? build() {
    ref.onDispose(() => _again?.cancel());
    return LowMemoryNotifier.readAvailable();
  }

  /// Read now, and again once Android has taken a closed app's memory back.
  void refresh() {
    state = LowMemoryNotifier.readAvailable() ?? state;
    _again?.cancel();
    _again = Timer(LowMemoryNotifier.afterClose, () => state = LowMemoryNotifier.readAvailable() ?? state);
  }

  void set(int mb) => state = mb;
}

final lowMemoryProvider = NotifierProvider<LowMemoryNotifier, LowMemory?>(LowMemoryNotifier.new);

/// Watches the head unit's free memory and, while it is low, names the apps
/// using most, so the island, the dashboard and the Apps sheet can offer to
/// close them in one tap. A Gen 3 rider's own app took the head unit to
/// 188 MB free and Android killed OpenDash, its helper and the Bluetooth
/// service, leaving a blank screen until a reinstall (2026-12-13/14).
///
/// Close is the rider's, never automatic: at a stop, or on the move only
/// when memory is critical (Android is about to kill the dashboard itself).
class LowMemoryNotifier extends Notifier<LowMemory?> {
  static const checkEvery = Duration(seconds: 15);
  static const lowMb = MemoryGuard.pressureAvailableMb;
  static const criticalMb = 150;

  /// Back above this before the warning goes: a few MB either side of
  /// [lowMb] must not make it flicker.
  static const clearMb = 350;

  /// The per-process read walks every process (a few seconds of root
  /// `dumpsys meminfo`): not more often than this while low.
  static const appsEvery = Duration(minutes: 2);

  /// An app is named only when it holds this much.
  static const nameFromMb = 150;

  /// After a close, when memory is read again: Android has taken the app's
  /// memory back by then.
  static const afterClose = Duration(seconds: 2);

  /// The kernel's own figure, read when asked (a few hundred bytes): after
  /// a close the 15 s sample would be stale.
  @visibleForTesting
  static int? Function() readAvailable = () {
    try {
      final f = File('/proc/meminfo');
      if (!f.existsSync()) return null;
      for (final line in f.readAsLinesSync()) {
        if (!line.startsWith('MemAvailable:')) continue;
        final kb = int.tryParse(line.split(RegExp(r'\s+'))[1]);
        if (kb == null) return null;
        final mb = kb ~/ 1024;
        AnalyticsLogger.instance.context['free_ram_mb'] = mb;
        return mb;
      }
    } catch (_) {}
    return null;
  };

  @visibleForTesting
  static Future<HeadUnitMemory?> Function() readProcesses = () async =>
      recoveryService.executeAbsent ? null : recoveryService.readHeadUnitMemory();

  /// Set where the head unit's memory is sampled (`main.dart`); a test of
  /// this notifier sets it too.
  static bool watching = false;

  Timer? _timer;
  Timer? _again;
  int _lowSamples = 0;
  int? _appsReadAt;
  bool _reading = false;
  bool _closing = false;

  int get _now => AnalyticsLogger.instance.monoMicros;

  @override
  LowMemory? build() {
    if (watching) _timer = Timer.periodic(checkEvery, (_) => unawaited(check()));
    ref.onDispose(() {
      _timer?.cancel();
      _again?.cancel();
    });
    return null;
  }

  /// The dev panel's low-memory demo, and tests: the warning as if read.
  void simulate(LowMemory? low) {
    _timer?.cancel();
    state = low;
  }

  /// Close is offered: an app is named, and the scooter is stopped or the
  /// memory critical.
  bool get canClose {
    final s = state;
    if (s == null || s.apps.isEmpty || _closing) return false;
    return s.critical || ref.read(vehicleProvider).provenStopped;
  }

  @visibleForTesting
  Future<void> check() async {
    final available = readAvailable();
    if (available == null) return;
    ref.read(freeMemoryProvider.notifier).set(available);
    final s = state;
    if (available > lowMb) {
      _lowSamples = 0;
      if (s == null) return;
      if (available >= clearMb) {
        logEvent('app', 'memory_low', {'on': false, 'available_mb': available});
        _appsReadAt = null;
        state = null;
      } else {
        state = s.withAvailable(available, critical: false);
      }
      return;
    }
    _lowSamples++;
    if (s == null && _lowSamples < 2) return;
    final critical = available <= criticalMb;
    state = (s ?? LowMemory(availableMb: available, critical: critical)).withAvailable(available, critical: critical);
    final at = _appsReadAt;
    if (at == null || _now - at >= appsEvery.inMicroseconds) await _findApps(first: s == null);
  }

  Future<void> _findApps({required bool first}) async {
    if (_reading) return;
    _reading = true;
    _appsReadAt = _now;
    try {
      final read = await readProcesses();
      if (!ref.mounted || state == null) return;
      final byPackage = <String, int>{};
      for (final p in read?.processes ?? const <ProcessMemory>[]) {
        final pkg = p.name.split(':').first;
        byPackage[pkg] = (byPackage[pkg] ?? 0) + p.kb;
      }
      final launchable = byPackage.isEmpty ? null : await ref.read(platformServiceProvider).launchableApps();
      if (!ref.mounted || state == null) return;
      final labels = {for (final a in launchable ?? const []) a.package: a.label};
      final recent = ref.read(recentAppsProvider.notifier).lastRead;
      bool closable(String pkg) =>
          labels.containsKey(pkg) &&
          isPackageName(pkg) &&
          !alwaysProtected(pkg) &&
          pkg != recent?.ime &&
          !(recent?.homes.contains(pkg) ?? false);
      final apps = [
        for (final e in byPackage.entries)
          if (closable(e.key) && e.value ~/ 1024 >= nameFromMb) MemoryHog(e.key, labels[e.key]!, e.value ~/ 1024),
      ]..sort((a, b) => b.mb.compareTo(a.mb));
      final was = state!;
      state = LowMemory(availableMb: was.availableMb, critical: was.critical, apps: apps);
      final changed = apps.map((a) => a.package).join(',') != was.apps.map((a) => a.package).join(',');
      if (first || changed) {
        logEvent('app', 'memory_low', {
          'on': true,
          'available_mb': was.availableMb,
          'critical': was.critical,
          'apps': apps.length,
          'culprit': apps.isEmpty ? null : HeadUnitMemory.loggable(apps.first.package),
          'culprit_mb': apps.isEmpty ? null : apps.first.mb,
          'mb': [for (final a in apps) a.mb],
          'read': read != null,
        });
      }
    } finally {
      _reading = false;
    }
  }

  /// The rider's Close on the warning, wherever it is shown ([from]): every
  /// app it names, in one tap.
  Future<void> closeApps({required String from}) async {
    final apps = state?.apps ?? const <MemoryHog>[];
    if (apps.isEmpty || !canClose) return;
    _closing = true;
    final before = state!.availableMb;
    var closed = 0;
    try {
      for (final a in apps) {
        try {
          if (await ref.read(platformServiceProvider).closeApp(a.package)) closed++;
        } catch (_) {}
      }
    } finally {
      _closing = false;
    }
    if (!ref.mounted) return;
    logEvent('apps', 'memory_close', {
      'count': apps.length,
      'closed': closed,
      'mb': [for (final a in apps) a.mb],
      'from': from,
      'available_mb': before,
    });
    // What it said is done; who is biggest now is read with the memory.
    _appsReadAt = null;
    if (state case final s?) state = LowMemory(availableMb: s.availableMb, critical: s.critical);
    await check();
    if (!ref.mounted) return;
    _again?.cancel();
    _again = Timer(afterClose, () => unawaited(check()));
  }
}
