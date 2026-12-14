import 'dart:async';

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

/// The head unit is running out of memory, and which app has it.
@immutable
class LowMemory {
  const LowMemory({required this.availableMb, required this.critical, this.culprit, this.culpritLabel, this.culpritMb});
  final int availableMb;

  /// Low enough that Android is about to kill what it can, OpenDash and the
  /// scooter's own services included.
  final bool critical;

  /// The biggest app the rider may close, when one is big enough to name.
  final String? culprit;
  final String? culpritLabel;
  final int? culpritMb;

  String get culpritUses => '$culpritLabel is using ${sizeText(culpritMb!)}';
  String get freeText => '${sizeText(availableMb)} free';

  static String sizeText(int mb) => mb >= 1000 ? '${(mb / 1024).toStringAsFixed(1)} GB' : '$mb MB';

  LowMemory withAvailable(int mb, {required bool critical}) =>
      LowMemory(availableMb: mb, critical: critical, culprit: culprit, culpritLabel: culpritLabel, culpritMb: culpritMb);
}

final lowMemoryProvider = NotifierProvider<LowMemoryNotifier, LowMemory?>(LowMemoryNotifier.new);

/// Watches the head unit's free memory (sampled every 15 s for the log,
/// `analytics_health.dart`) and, while it is low, names the app using
/// most, so the island, the dashboard and the Apps sheet can offer to close
/// it. A Gen 3 rider's own app took the head unit to 188 MB free and
/// Android killed OpenDash, its helper and the Bluetooth service, leaving a
/// blank screen until a reinstall (2026-12-13/14).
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
  static const culpritEvery = Duration(minutes: 2);

  /// An app is named only when it holds this much.
  static const nameFromMb = 150;
  static const afterClose = Duration(seconds: 3);

  @visibleForTesting
  static int? Function() readAvailable = () => switch (AnalyticsLogger.instance.context['free_ram_mb']) {
        final int mb => mb,
        _ => null,
      };

  @visibleForTesting
  static Future<HeadUnitMemory?> Function() readProcesses = () async =>
      recoveryService.executeAbsent ? null : recoveryService.readHeadUnitMemory();

  /// Set where the head unit's memory is sampled (`main.dart`); a test of
  /// this notifier sets it too.
  static bool watching = false;

  Timer? _timer;
  int _lowSamples = 0;
  int? _culpritReadAt;
  bool _reading = false;
  bool _closing = false;

  int get _now => AnalyticsLogger.instance.monoMicros;

  @override
  LowMemory? build() {
    if (watching) _timer = Timer.periodic(checkEvery, (_) => unawaited(check()));
    ref.onDispose(() => _timer?.cancel());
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
    if (s?.culprit == null || _closing) return false;
    return s!.critical || ref.read(vehicleProvider).provenStopped;
  }

  @visibleForTesting
  Future<void> check() async {
    final available = readAvailable();
    if (available == null) return;
    final s = state;
    if (available > lowMb) {
      _lowSamples = 0;
      if (s == null) return;
      if (available >= clearMb) {
        logEvent('app', 'memory_low', {'on': false, 'available_mb': available});
        _culpritReadAt = null;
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
    final at = _culpritReadAt;
    if (at == null || _now - at >= culpritEvery.inMicroseconds) await _findCulprit(first: s == null);
  }

  Future<void> _findCulprit({required bool first}) async {
    if (_reading) return;
    _reading = true;
    _culpritReadAt = _now;
    try {
      final read = await readProcesses();
      if (!ref.mounted || state == null) return;
      final byPackage = <String, int>{};
      for (final p in read?.processes ?? const <ProcessMemory>[]) {
        final pkg = p.name.split(':').first;
        byPackage[pkg] = (byPackage[pkg] ?? 0) + p.kb;
      }
      final apps = byPackage.isEmpty ? null : await ref.read(platformServiceProvider).launchableApps();
      if (!ref.mounted || state == null) return;
      final labels = {for (final a in apps ?? const []) a.package: a.label};
      final recent = ref.read(recentAppsProvider.notifier).lastRead;
      bool closable(String pkg) =>
          labels.containsKey(pkg) &&
          isPackageName(pkg) &&
          !alwaysProtected(pkg) &&
          pkg != recent?.ime &&
          !(recent?.homes.contains(pkg) ?? false);
      final ranked = byPackage.entries.where((e) => closable(e.key)).toList()..sort((a, b) => b.value.compareTo(a.value));
      final top = ranked.firstOrNull;
      final named = top != null && top.value ~/ 1024 >= nameFromMb ? top : null;
      final was = state!;
      state = LowMemory(
        availableMb: was.availableMb,
        critical: was.critical,
        culprit: named?.key,
        culpritLabel: named == null ? null : labels[named.key],
        culpritMb: named == null ? null : named.value ~/ 1024,
      );
      if (first || named?.key != was.culprit) {
        logEvent('app', 'memory_low', {
          'on': true,
          'available_mb': was.availableMb,
          'critical': was.critical,
          'culprit': named == null ? null : HeadUnitMemory.loggable(named.key),
          'culprit_mb': named == null ? null : named.value ~/ 1024,
          'read': read != null,
        });
      }
    } finally {
      _reading = false;
    }
  }

  /// The rider's Close on the warning, wherever it is shown ([from]).
  Future<void> closeCulprit({required String from}) async {
    final pkg = state?.culprit;
    if (pkg == null || !canClose) return;
    _closing = true;
    final mb = state!.culpritMb;
    final before = state!.availableMb;
    bool ok;
    try {
      ok = await ref.read(platformServiceProvider).closeApp(pkg);
    } catch (_) {
      ok = false;
    } finally {
      _closing = false;
    }
    if (!ref.mounted) return;
    logEvent('apps', 'memory_close', {'who': HeadUnitMemory.loggable(pkg), 'mb': mb, 'from': from, 'ok': ok, 'available_mb': before});
    // Read again soon: what is free once Android has taken the app's
    // memory back, and who is biggest now.
    _culpritReadAt = null;
    if (state case final s? when s.culprit == pkg) state = LowMemory(availableMb: s.availableMb, critical: s.critical);
    Timer(afterClose, () {
      if (ref.mounted) unawaited(check());
    });
  }
}
